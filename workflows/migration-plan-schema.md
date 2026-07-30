# migration-plan.json schema

The orchestrator writes `.claude/migration-plan.json` BEFORE any code is touched. This file is the human-readable contract for the migration order.

This schema is the source of truth; `migration-orchestrator-agent.md` writes JSON matching this shape exactly.

## Top-level shape

```json
{
  "schema-version": 1,
  "generated-at": "2026-07-30T12:00:00Z",
  "coupling-clusters": [
    { "id": "c1", "files": ["/abs/path/infra/s3.tf", "/abs/path/src/storage/s3_client.py"], "rationale": "Qartez co-change >0.7 between these two files; they have always shipped together." }
  ],
  "steps": [
    /* Step[] — see below */
  ],
  "replan-log": []
}
```

| Field | Type | Notes |
|---|---|---|
| `schema-version` | int | Currently `1`. |
| `generated-at` | string (ISO8601) | When the orchestrator emitted this plan. |
| `coupling-clusters` | array of `{id, files[], rationale}` | Files grouped by Qartez co-change / Repowise get_context coupling. Coupled files MUST migrate together to avoid broken intermediate states. |
| `steps` | array of Step | Ordered migration steps; dispatched in dependency order. |
| `replan-log` | array of ReplanEvent | Append-only log of re-plan events. Empty in the initial plan. |

## Step object

```json
{
  "id": "s1",
  "cluster-id": "c1",
  "target-files": ["/abs/path/infra/s3.tf", "/abs/path/src/storage/s3_client.py"],
  "agent": "code-migration-agent",
  "depends-on": [],
  "blast-radius-budget": 12,
  "live-confirmation-status": "confirmed-live",
  "safety-checklist-items": ["secrets-handling", "retry-backoff"],
  "estimated-priority-score": 0.83,
  "status": "pending"
}
```

| Field | Type | Notes |
|---|---|---|
| `id` | string | Stable identifier (e.g. `s1`, `s2`). Used in `depends-on`. |
| `cluster-id` | string | Reference into `coupling-clusters[].id`. A step belongs to exactly one cluster. |
| `target-files` | string[] | Absolute paths inside the repo. |
| `agent` | string | Single agent name: `code-migration-agent` OR `iac-migration-agent`. The orchestrator dispatches `verification-agent` after every step regardless. |
| `depends-on` | string[] | Step ids that must `complete` before this step starts. Empty array for the first step. |
| `blast-radius-budget` | int | Files in this step's blast radius (from `impact-agent`). Steps exceeding the user's budget are split and the plan re-emitted. |
| `live-confirmation-status` | string | One of: `confirmed-live` / `static-only — pending live confirmation` / `static, unverified — confirmed live via AWS MCP: no` / `not-applicable`. |
| `safety-checklist-items` | string[] | Migration-safety-checklist rule names this step must satisfy (e.g. `mapping-validated`, `blast-radius-reviewed`, `behavioral-tests-written`, `iac-synth-clean`, `static-only-flagged`). |
| `estimated-priority-score` | float 0.0–1.0 | From `impact-agent`'s dossier. Weights `confirmed-live` (+0.3) over `static-only` (0.0). |
| `status` | string | Lifecycle: `pending` → `in-progress` → (`complete` \| `blocked` \| `re-plan`). |

## ReplanEvent

```json
{
  "trigger-step-id": "s5",
  "reason": "Step s5 surfaced untracked shared util (src/util/ssec.py) coupling s5 and s8.",
  "invalidated-steps": ["s8"],
  "timestamp": "2026-07-30T13:42:00Z"
}
```

| Field | Type | Notes |
|---|---|---|
| `trigger-step-id` | string | The step that surfaced the new coupling. |
| `reason` | string | What Qartez/Repowise surfaced and why the remaining plan must change. |
| `invalidated-steps` | string[] | Step ids that the re-plan will replace. |
| `timestamp` | string (ISO8601) | When the re-plan was logged. |

## Lifecycle

1. Orchestrator writes the plan with every step `status = "pending"` and an empty `replan-log`.
2. Orchestrator presents the plan as a numbered list in chat and WAITS for explicit human approval.
3. On approval, orchestrator dispatches steps in dependency order. For each step: set `status = "in-progress"`, dispatch the step's `agent`, then dispatch `verification-agent`.
4. If verification passes → `status = "complete"`. If it fails → `status = "blocked"`. If it surfaces new coupling → `status = "re-plan"`, append a ReplanEvent, rewrite the tail of the plan, re-ask the human.
5. If the human rejects the plan outright, orchestrator revises per feedback, writes a new version, re-asks. Never dispatches the rejected version.