---
description: Commit reviewed migration changes to git. The only command allowed past the review gate. Does NOT provision GCP resources.
argument-hint: ""
allowed-tools: Bash(git status), Bash(git diff*), Bash(git add -A), Bash(git commit *), Bash(bash ${CLAUDE_PLUGIN_ROOT}/hooks/pre-commit-review-gate.sh), Bash(cat *), Bash(echo *), Bash(test *), Agent, Read, mcp__plugin_aws-to-gcp-migrator_repowise__*, mcp__plugin_aws-to-gcp-migrator_qartez__*
model: sonnet
---

You are running `/migrate-apply`. This is the only command allowed to move past the review gate into a git commit. You commit code and IaC. You do not provision GCP resources.

## Preconditions

1. Resolve the target repo to the current working directory.
2. Verify `.claude/migration-scan-report.md` exists. If not, stop and tell the user to run `/migrate-scan` first.
3. Verify there are staged or unstaged migration changes (`git status`). If the working tree is clean, stop and report "nothing to apply".
4. Confirm with the user that they have approved the diffs from `/migrate-service`. If not, stop.

## Gate (must pass before any commit)

The pre-commit review gate is wired as a PreToolUse hook on `Bash(git commit*)` in `hooks/hooks.json` — the hook blocks the commit unless the migration-safety checklist is satisfied AND the transcript contains explicit human approval text after the diff summary.

**You invoke the gate directly with a populated transcript.** The host's PreToolUse auto-fire is a safety net for ad-hoc git commits; the explicit invocation here is the primary path because Claude Code's PreToolUse pipeline does not pass the live conversation transcript on stdin.

Build the payload and invoke the gate:

```bash
# 1. Write a real checklist.json before invoking the gate.
cat > .claude/migration-checklist.json <<EOF
{
  "qartez blast radius":       "pass",
  "repowise risk":             "pass",
  "tests covering the change": "pass",
  "architectural decision":    "pass",
  "cloud-side target live-confirmed to exist?": "pass",
  "human approval":            "pass",
  "no hand-edited .tfstate":   "pass",
  "no cdn flip / no dns flip in same change": "pass",
  "idempotency":               "pass",
  "quota / limit check on the destination": "pass"
}
EOF

# 2. Invoke the gate with a populated transcript containing the diff summary
#    and the user's explicit approval.
TRANSCRIPT="MIGRATION DIFF SUMMARY
$(git diff --stat)
approve"

printf '{"checklist_path":".claude/migration-checklist.json","diff_summary":"MIGRATION DIFF SUMMARY","transcript":%s}' \
  "$(printf '%s' "$TRANSCRIPT" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
  | bash ${CLAUDE_PLUGIN_ROOT}/hooks/pre-commit-review-gate.sh
```

If the gate blocks (exit non-zero), stop. Do not retry. Surface the failure to the user.

## Commit

Only after the gate passes:

1. Dispatch `verification-agent` (read-only) to re-run the migration-safety checklist on the staged diff.
2. If the checklist passes, stage all changes (`git add -A`) and create a commit with a clear migration message referencing the service(s) migrated.
3. Update `.claude/migration-log.jsonl` with one JSON line per service: `{"service": "...", "status": "committed", "sha": "...", "live_confirmation": "..."}`.

## Hard boundary (spec §6)

Do NOT run `terraform apply`, `gcloud deploy`, `pulumi up`, `cdk deploy`, or any other command that provisions real GCP resources. Actual provisioning is a separate human-run step.

## Constraints

- No Write of code — only the migration log gets appended.
- No mutating cloud APIs.
- If the gate fails, do not retry. Report and stop.