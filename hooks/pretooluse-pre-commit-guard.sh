#!/usr/bin/env bash
# PreToolUse hook on Bash — intercepts `git commit` and forces the pre-commit review gate.
#
# The plugin's only path past the review gate is /migrate-apply, which composes a git
# commit. This hook ensures every git commit (anywhere, from any agent) hits the same
# gate as the dedicated migrate-apply command. Without this hook, an agent could
# `git commit` outside the review workflow and bypass the safety checklist.
#
# Behavior:
# - If the Bash command contains `git commit` → run pre-commit-review-gate.sh with
#   a minimal payload pointing at the standard checklist file location.
# - The gate verifies the migration-safety checklist status AND that the transcript
#   contains explicit human approval text. If either fails, the hook exits non-zero
#   and the PreToolUse pipeline blocks the commit.
# - All other Bash commands pass through untouched.

set -u

# Read the tool input JSON from stdin (Claude Code delivers hook input on stdin).
PAYLOAD="$(cat 2>/dev/null || true)"
if [ -z "${PAYLOAD}" ]; then
  # No payload — not a recognized Bash invocation. Allow.
  exit 0
fi

# Extract the command string. Robust against jq absence.
CMD="$(printf '%s' "${PAYLOAD}" | grep -oE '"command"[[:space:]]*:[[:space:]]*"[^"]*"' | head -n1 | sed -E 's/^"command"[[:space:]]*:[[:space:]]*"([^"]*)"/\1/')"
if [ -z "${CMD}" ]; then
  exit 0
fi

# Only intercept git commit (and git commit-tree / git commit-graph). Skip everything else.
if ! printf '%s' "${CMD}" | grep -qE '(^|[[:space:];(])(git[[:space:]]+commit\b|git[[:space:]]+commit-tree\b)'; then
  exit 0
fi

# It IS a git commit. Hand off to the actual review gate. We construct the minimal
# payload it expects (checklist_path + diff_summary anchor). The transcript scan is
# what actually proves the human approved.
PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
GATE="${PLUGIN_ROOT}/hooks/pre-commit-review-gate.sh"

if [ ! -x "${GATE}" ] && [ ! -f "${GATE}" ]; then
  # The gate script is missing — fail closed (do not allow the commit).
  printf 'pre-commit guard: review-gate script missing at %s\n' "${GATE}" >&2
  exit 2
fi

# Build the payload. The gate expects field names "checklist_path",
# "diff_summary", and "transcript" — wire format must match exactly.
# diff_summary is the actual diff-summary message string; the gate anchors the
# human-approval search to the FIRST occurrence of this string in the transcript.
# When invoked via Claude Code's PreToolUse pipeline, the host does NOT pass a
# transcript on stdin, so we leave it empty. The /migrate-apply command is
# responsible for invoking the gate directly with a populated transcript; the
# guard's auto-fire is the safety net for ad-hoc git commits outside the
# migrate-apply workflow.
PAYLOAD_JSON=$(cat <<EOF
{
  "checklist_path": ".claude/migration-checklist.json",
  "diff_summary": "MIGRATION DIFF SUMMARY",
  "transcript": ""
}
EOF
)

# Invoke the gate. Its exit code IS this hook's exit code: 0 = allow, non-zero = block.
printf '%s' "${PAYLOAD_JSON}" | bash "${GATE}"
RC=$?

if [ "${RC}" -ne 0 ]; then
  printf 'pre-commit guard: review gate blocked the commit (exit %d). See pre-commit-review-gate.sh remediation.\n' "${RC}" >&2
fi

exit "${RC}"