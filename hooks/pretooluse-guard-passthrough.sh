#!/usr/bin/env bash
# Hook 3: PreToolUse (matcher: Edit|Write|MultiEdit) - guard-passthrough.sh
#
# Delegates the per-edit blast-radius guard to qartez-guard, which is invoked
# separately by the host Claude Code via its own PreToolUse configuration.
# This plugin does NOT reimplement the guard logic.
#
# Behavior:
#   - If `qartez-guard` is on PATH: no-op (exit 0 silently). qartez-guard has
#     already been wired into PreToolUse by the host.
#   - If absent: emit a warning to stderr but still ALLOW the call (soft-warning
#     semantics). The plugin does not hard-fail when qartez-guard is missing;
#     that would block legitimate work in environments without qartez.
#
# This script reads stdin (Claude Code passes JSON to PreToolUse hooks) and
# ignores it — its decision is purely about whether the external guard exists.

set -u

# Quietly consume stdin so we don't leave the pipe open / block the host.
# Hook receives JSON like: {"tool_name":"Edit","tool_input":{...},"session_id":"..."}
# We don't need any of it — but we must drain it to avoid EPIPE.
if [[ ! -t 0 ]]; then
  cat >/dev/null 2>&1 || true
fi

if command -v qartez-guard >/dev/null 2>&1; then
  # Guard is present and wired by host. Exit cleanly with no output.
  exit 0
fi

# Soft-warn. Do NOT block the edit.
{
  echo "[pretooluse-guard-passthrough] WARNING: 'qartez-guard' not found on PATH."
  echo "  The blast-radius guard for high-risk files (per qartez PageRank + impact"
  echo "  analysis) is NOT active. Install qartez to enable it:"
  echo "      cargo install qartez   # or: brew install qartez"
  echo "  The aws-to-gcp-migrator plugin assumes qartez-guard is installed and"
  echo "  will warn on every edit until it is. Allowing this edit to proceed."
} >&2

exit 0
