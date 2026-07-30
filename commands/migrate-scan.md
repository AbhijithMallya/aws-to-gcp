---
description: Scan a repo for AWS usage and produce a migration impact report. Always safe to re-run.
argument-hint: "[<repo>]"
allowed-tools: Agent, Read, Grep, Glob, mcp__plugin_aws-to-gcp-migrator_repowise__*, mcp__plugin_aws-to-gcp-migrator_qartez__*, mcp__plugin_aws-to-gcp-migrator_aws-mcp__*
model: sonnet
---

You are running `/migrate-scan`. Do not edit any files. Produce a report only.

## Setup

1. Resolve the target repo. Default to the current working directory; if the user passed an argument, use that path instead.
2. Verify the report path is `.claude/migration-scan-report.md`. Create `.claude/` if missing.
3. If a previous report exists, preserve it as `.claude/migration-scan-report.md.bak` and start fresh.

## Pipeline

Run the three agents in order. Pass each agent the resolved repo path and the report path.

### Step 1 — inventory-agent
Invoke the `inventory-agent` subagent. It must enumerate every AWS service touchpoint in the repo (code, IaC, config, docs). Output is a structured list keyed by AWS service.

### Step 2 — cloud-verification-agent
Invoke the `cloud-verification-agent` subagent with the inventory. For each item, attempt live confirmation via read-only AWS APIs (Cloud Control, Config, Resource Explorer). Label each finding either `confirmed-live` or `static-only — pending live confirmation` per spec §1.

### Step 3 — impact-agent
Invoke the `impact-agent` subagent with the verified inventory. Estimate blast radius, coupling, effort, and risk per service. Preserve the `confirmed-live` / `static-only` labels on every finding.

## Compose the report

Write `.claude/migration-scan-report.md` with these sections:
- Summary (counts of `confirmed-live` vs `static-only`)
- Per-service findings (labelled, with file:line refs)
- Impact assessment (blast radius, coupling, risk)
- Recommended migration order

Do not propose code changes. Do not invoke the migration agents. Do not commit anything.

## Constraints

- Read-only: no Write, no Edit, no `git` mutations.
- Never call a mutating cloud API.
- If a step fails, record the failure in the report and continue with remaining steps.
