#!/usr/bin/env bash
# Hook 5: PostToolUse (matcher: Edit|Write|MultiEdit) - migration-log.sh
# Appends a structured line to .claude/migration-log.jsonl for every
# edit/write. Independent of git history — this is the spec's audit trail.
#
# Each line:
#   {"ts":"<ISO8601>","tool":"Edit|Write|MultiEdit","file":"<path>","agent":"<if known>","session":"<id>"}
#
# Creates .claude/ if absent. Appends (never truncates). Never crashes the host.

set -u

PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

# Resolve log path via shared helper.
LOG_PATH="$(bash "${PLUGIN_ROOT}/scripts/migration-log-path.sh" 2>/dev/null || true)"
if [[ -z "${LOG_PATH:-}" ]]; then
  # Last-resort fallback — should never trigger.
  LOG_PATH="${PWD}/.claude/migration-log.jsonl"
  mkdir -p "$(dirname "$LOG_PATH")" 2>/dev/null || true
fi

# ---------- read stdin ----------
PAYLOAD=""
if [[ ! -t 0 ]]; then
  PAYLOAD="$(cat 2>/dev/null || true)"
fi

if [[ -z "${PAYLOAD:-}" ]]; then
  exit 0
fi

# ---------- minimal JSON parsing ----------
json_str_field() {
  local field="$1"
  local body="$2"
  printf '%s' "$body" \
    | tr -d '\n' \
    | grep -oE "\"${field}\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" \
    | head -n1 \
    | sed -E "s/^\"${field}\"[[:space:]]*:[[:space:]]*\"([^\"]*)\"/\\1/" \
    || true
}

TOOL_NAME="$(json_str_field tool_name "$PAYLOAD")"
SESSION_ID="$(json_str_field session_id "$PAYLOAD")"

# File path lives at tool_input.file_path (Claude Code convention).
FILE_PATH="$(json_str_field file_path "$PAYLOAD")"

# Agent name — the spec asks for it "if known". We pull it from a few places:
#   1. environment variable AWS_GCP_AGENT (set by agent launchers)
#   2. tool_input.agent (forwarded by some agent wrappers)
agent="${AWS_GCP_AGENT:-}"
if [[ -z "$agent" ]]; then
  agent="$(json_str_field agent "$PAYLOAD")"
fi

# ts in ISO8601 with seconds precision in UTC.
ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# Escape backslashes and double-quotes inside the file path so the JSON stays
# valid. Newlines would corrupt the JSONL — strip them.
escape_for_json() {
  printf '%s' "$1" \
    | sed -e 's/\\/\\\\/g' \
          -e 's/"/\\"/g' \
          -e 's/	/\\t/g' \
    | tr -d '\n\r'
}

ts_e="$(escape_for_json "$ts")"
tool_e="$(escape_for_json "$TOOL_NAME")"
file_e="$(escape_for_json "$FILE_PATH")"
agent_e="$(escape_for_json "$agent")"
session_e="$(escape_for_json "$SESSION_ID")"

# Build the JSON line. agent and session may be empty — emit empty strings.
line="$(printf '{"ts":"%s","tool":"%s","file":"%s","agent":"%s","session":"%s"}' \
        "$ts_e" "$tool_e" "$file_e" "$agent_e" "$session_e")"

# Append atomically (best-effort). Single > redirect under append-mode.
printf '%s\n' "$line" >> "$LOG_PATH" 2>/dev/null || {
  echo "[posttooluse-migration-log] WARN: could not append to $LOG_PATH" >&2
  exit 0
}

exit 0
