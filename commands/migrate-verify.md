---
description: Run the verification agent standalone against the current diff. Useful after any edits.
allowed-tools: Agent, Bash(npm *), Bash(pnpm *), Bash(yarn *), Bash(pytest *), Bash(go test *), Bash(cargo test *), Bash(mvn *), Bash(gradle *), Bash(make *), Bash(terraform validate *), Bash(cdk synth *), Bash(tflint *), Read, mcp__plugin_aws-to-gcp-migrator_repowise__*, mcp__plugin_aws-to-gcp-migrator_qartez__*, mcp__plugin_aws-to-gcp-migrator_storage-mcp__*
model: sonnet
---

You are running `/migrate-verify`. You run the `verification-agent` standalone against the current state of the repo.

## Setup

1. Resolve the target repo to the current working directory.
2. Collect the current diff (`git diff` and `git diff --cached`). If empty, report "no changes to verify" and stop.
3. Load `.claude/migration-scan-report.md` if present, so the agent can correlate findings with the diff.

## Pipeline

Invoke the `verification-agent` subagent with the diff and the scan report. The agent must:

- Run the migration-safety checklist (see `migration-safety-checklist` skill if available).
- Execute the project's read-only checks: build, lint, unit tests, IaC validate/synth.
- For each checklist item, report `pass` / `fail` / `pending`.
- Flag any finding that is still `static-only — pending live confirmation`.

## Output

Print a single Markdown summary to the user with:
- Checklist results table
- Outstanding `static-only` items
- Any blocking failures (do not auto-fix; surface to the user)

## Constraints

- Read-only: no Write, no Edit, no `git commit`.
- Build/test/lint are allowed (Bash listed above). No provisioning.
- Do not dispatch `code-migration-agent` or `iac-migration-agent` from here.
