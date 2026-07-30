---
description: "Print migration progress from the log: services done / in-progress / not-started, plus outstanding static-only findings."
allowed-tools: Read, Bash(jq *)
model: sonnet
---

You are running `/migrate-status`. You read `.claude/migration-log.jsonl` and print a progress summary. Nothing else.

## Steps

1. Resolve the target repo to the current working directory.
2. Read `.claude/migration-scan-report.md` to know the full set of services in scope.
3. Read `.claude/migration-log.jsonl` (one JSON object per line). If the file is missing, report "no migration activity yet" and stop.
4. Use `jq` to bucket each service:
   - `complete` — `status == "committed"`
   - `in-progress` — `status == "in-progress"` (set by orchestrator)
   - `not-started` — present in scan report but absent from log
5. For each entry, surface its `live_confirmation` value. Count items still `static-only — pending live confirmation`.

## Output

Print a single Markdown summary:

- Total services in scope
- Counts per bucket
- Table of per-service status, last commit SHA, live confirmation
- Count of outstanding `static-only` findings

## Constraints

- Read-only. No Write, no Edit, no `git`, no cloud APIs.
- Only Bash subcommands you may use are `jq` invocations.
