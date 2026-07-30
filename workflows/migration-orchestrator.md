# migration-orchestrator (workflow design)

This file documents the dynamic-workflow design for the `migration-orchestrator-agent`. The agent itself lives at `agents/migration-orchestrator-agent.md` (built by another subagent). Do not duplicate the agent prompt here — this is the design contract.

## Goal

Drive a multi-service AWS-to-GCP migration in an order that minimizes broken intermediate states, by reasoning over coupling signals rather than a hand-coded topological sort.

## Inputs

- Cached scan report at `.claude/migration-scan-report.md` (preferred).
- If absent, dispatch `/migrate-scan` first and wait for it to complete.
- Repowise MCP: `get_context`, `get_why` for semantic relationships.
- Qartez MCP: `qartez_cochange`, `qartez_boundaries` for coupling data.
- The `aws-gcp-service-mapping` skill for the mapping table.

## Decision logic (agent reasoning, not syntax)

1. Read the scan report. Build a service-level graph: nodes = AWS services, edges = coupling weight from Qartez.
2. Cluster coupled files. Files that always co-change (Qartez boundary low, co-change score high) migrate in the same step — never split across steps.
3. Weight `confirmed-live` findings more heavily than `static-only` when prioritizing. Live-confirmed exposure is real risk; static-only is unverified.
4. Compute step ordering by reasoning over the cluster graph: a step that produces APIs another step consumes goes later. This is fuzzy (multiple valid orderings); pick the order with the lowest estimated blast radius for the highest-risk cluster first.
5. For each step, compute blast radius: `files`, `qartez_score`, `co_change_partners`. Flag any step with `qartez_score > 0.7` as high-risk.

## Output artifact

Write `.claude/migration-plan.json` BEFORE touching any code. Schema is in `migration-plan-schema.md`. The plan includes:
- Ordered step list
- Per-step target files, agents, dependencies, blast radius, live-confirmation status, checklist
- Initial status: `pending`

## Review gate

Show the plan to the human for approval. This is the dynamic workflow's own review gate, upstream of any per-step review. Do not dispatch migration agents until the plan is approved.

## Execution

1. Dispatch `code-migration-agent` and `iac-migration-agent` per step in computed order.
2. After each step, run `verification-agent`. Update step status in the plan file.
3. If a step reveals new coupling Qartez didn't have data for (e.g. an untracked shared util), STOP. Re-plan the remaining steps from scratch rather than improvising. Write a `re_plan_event` on the affected step and log the re-plan in `.claude/migration-log.jsonl`.
4. After all steps complete, hand off to `/migrate-apply`. The orchestrator does not commit.

## Non-goals

- No hand-coded topological sort. Ordering is reasoning over fuzzy coupling signals.
- No mutating cloud APIs. Provisioning is the human's job (spec §6).
- No bypassing the per-step review gate enforced by `pre-commit-review-gate.sh`.
