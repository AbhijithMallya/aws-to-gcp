#!/usr/bin/env bash
# Hook 6: pre-commit-review-gate.sh (NOT a native git hook — called by
# /migrate-* slash commands before they run `git commit`).
#
# Refuses to let a migration workflow proceed to commit unless BOTH:
#   (a) every item in migration-safety-checklist SKILL.md has status "pass"
#       in checklist.json (none "fail"), AND
#   (b) the human has typed an explicit "approve|yes|lgtm|approved|go ahead"
#       AFTER the diff-summary message appeared in the session transcript.
#
# Input (stdin): JSON blob with fields
#   - checklist_path: path to checklist.json (written by the orchestrator)
#   - diff_summary:   the diff-summary message string (so we can anchor
#                     the human-approval search AFTER it)
#   - transcript:     last-N transcript lines (raw, newline-separated)
#
# Exits non-zero with explicit remediation message on any failure. SAFEST
# semantics — when in doubt, refuse.

set -u

PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

# ---------- read stdin ----------
PAYLOAD=""
if [[ ! -t 0 ]]; then
  PAYLOAD="$(cat 2>/dev/null || true)"
fi

if [[ -z "${PAYLOAD:-}" ]]; then
  {
    echo "BLOCKED by pre-commit-review-gate.sh"
    echo "  reason: no stdin payload received (expected checklist_path + diff_summary + transcript)"
  } >&2
  exit 4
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

CHECKLIST_PATH="$(json_str_field checklist_path "$PAYLOAD")"
DIFF_SUMMARY="$(json_str_field diff_summary "$PAYLOAD")"

# Transcript may be large and contain literal newlines; the JSON we receive
# encodes it as \n-escaped. Replace literal backslash-n with real newlines.
TRANSCRIPT="$(printf '%s' "$PAYLOAD" \
  | tr -d '\n' \
  | grep -oE '"transcript"[[:space:]]*:[[:space:]]*".*"' \
  | head -n1 \
  | sed -E 's/^"transcript"[[:space:]]*:[[:space:]]*"//' \
  | sed -E 's/"$//' \
  | sed 's/\\n/\n/g' \
  | sed 's/\\"/"/g' || true)"

# ---------- helpers ----------
fail_gate() {
  local reason="$1"
  {
    echo ""
    echo "BLOCKED by pre-commit-review-gate.sh"
    echo "  reason: $reason"
    echo ""
    echo "  Remediation:"
    echo "    1. Re-run the orchestrator so every migration-safety-checklist"
    echo "       item is recorded in checklist.json with status 'pass'."
    echo "    2. Re-present the diff summary to the human."
    echo "    3. Wait for the human to reply with approve|yes|lgtm|approved|"
    echo "       go ahead AFTER the diff summary message."
    echo "    4. Re-invoke this gate."
  } >&2
  exit 4
}

# ---------- check (a): checklist.json must exist + every item pass ----------
if [[ -z "${CHECKLIST_PATH:-}" || ! -f "${CHECKLIST_PATH}" ]]; then
  fail_gate "checklist.json not found at '${CHECKLIST_PATH:-<unspecified>}'"
fi

# Parse checklist.json: expect a JSON object mapping item-name -> status string.
# We do not assume jq is installed. Use grep/sed.
# Schema: {"item-name": "pass" | "fail", ...}
checklist_body="$(cat "$CHECKLIST_PATH" 2>/dev/null || true)"
if [[ -z "$checklist_body" ]]; then
  fail_gate "checklist.json is empty or unreadable"
fi

# Discover the canonical checklist item names from the SKILL.md so we can
# verify the orchestrator covered them all.
SKILL_FILE="${PLUGIN_ROOT}/skills/migration-safety-checklist/SKILL.md"
if [[ ! -f "$SKILL_FILE" ]]; then
  fail_gate "migration-safety-checklist SKILL.md missing at $SKILL_FILE"
fi

# Extract checklist item headings. The migration-safety-checklist SKILL.md uses
# "### 1. <item-name> — <description>" style headings (not checkboxes). We also
# accept the checkbox form ("- [ ] <item-name>") for forward-compat. We use the
# SHORT form (text before the first `—` or `:`) as the canonical key, since the
# orchestrator's checklist.json uses short keys for readability.
canon_items="$(
  {
    # Heading form: "### 1. Item name — description"
    grep -E '^###[[:space:]]+[0-9]+\.[[:space:]]+' "$SKILL_FILE" \
      | sed -E 's/^###[[:space:]]+[0-9]+\.[[:space:]]+//' \
      | sed -E 's/[[:space:]]*[—:].*$//' \
      | sed -E 's/[\`'"'"']//g' \
      | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'
    # Checkbox form: "- [ ] item name" or "- [x] item name"
    grep -E '^[[:space:]]*[-*][[:space:]]*\[[ x]\][[:space:]]+' "$SKILL_FILE" \
      | sed -E 's/^[[:space:]]*[-*][[:space:]]*\[[ x]\][[:space:]]+//' \
      | sed -E 's/[[:space:]]*[—:].*$//' \
      | sed -E 's/[\`'"'"']//g' \
      | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'
  } | sort -u || true
)"

if [[ -z "$canon_items" ]]; then
  fail_gate "could not parse any checklist items from $SKILL_FILE"
fi

# For each canonical item, the checklist.json must contain a matching entry
# with status "pass". Comparison is case-insensitive on keys (the SKILL.md
# uses Title Case, the orchestrator's checklist.json uses lowercase).
failing_items=""
while IFS= read -r item; do
  [[ -z "$item" ]] && continue
  item_lc="$(printf '%s' "$item" | tr '[:upper:]' '[:lower:]')"
  # Build a case-insensitive grep: pull every "key":"pass|fail" pair, then
  # filter to keys whose lowercase matches the canonical item's lowercase.
  status="$(printf '%s' "$checklist_body" \
    | tr -d '\n' \
    | grep -oE '"[^"]+"[[:space:]]*:[[:space:]]*"(pass|fail)"' \
    | while IFS= read -r pair; do
        key="$(printf '%s' "$pair" | sed -E 's/"([^"]+)".*/\1/' | tr '[:upper:]' '[:lower:]')"
        val="$(printf '%s' "$pair" | grep -oE '"(pass|fail)"' | head -n1 | tr -d '"')"
        if [[ "$key" == "$item_lc" ]]; then
          printf '%s\n' "$val"
          break
        fi
      done | head -n1 || true)"
  if [[ -z "$status" ]]; then
    failing_items="${failing_items}- missing status for: ${item}\n"
  elif [[ "$status" != "pass" ]]; then
    failing_items="${failing_items}- status is '${status}' for: ${item}\n"
  fi
done <<< "$canon_items"

if [[ -n "$failing_items" ]]; then
  fail_gate "checklist.json has failures:\n${failing_items}"
fi

# ---------- check (b): human approval appears AFTER diff summary ----------
if [[ -z "${DIFF_SUMMARY:-}" ]]; then
  fail_gate "diff_summary not supplied in payload (cannot anchor human-approval search)"
fi

if [[ -z "${TRANSCRIPT:-}" ]]; then
  fail_gate "transcript not supplied in payload (cannot verify human approval)"
fi

# Find the (first) line index of the diff summary, then search AFTER it for an
# approval marker from the human. We treat any line matching
# /^(approve|yes|lgtm|approved|go ahead)$/i  (case-insensitive, trimmed) as
# approval.
# Use awk to walk line-by-line and emit only matches after the anchor.
read -r -d '' AWK_SCRIPT <<'EOF' || true
BEGIN { saw_summary = 0; approved = 0; }
{
  if (saw_summary == 0) {
    # crude substring match for the diff summary in the line
    if (index($0, ENVIRON["DIFF_SUMMARY"]) > 0) {
      saw_summary = 1;
    }
    next;
  }
  # after the summary: check approval
  line = tolower($0);
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", line);
  if (line == "approve" || line == "yes" || line == "lgtm" ||
      line == "approved" || line == "go ahead") {
    approved = 1;
    print $0;
    exit;
  }
}
END {
  if (saw_summary == 0) exit 10;
  if (approved == 0) exit 11;
}
EOF

approval_line="$(DIFF_SUMMARY="$DIFF_SUMMARY" awk "$AWK_SCRIPT" <<< "$TRANSCRIPT" 2>/dev/null || true)"
rc=$?

if [[ $rc -eq 10 ]]; then
  fail_gate "diff summary message not found in transcript — was it shown to the human?"
fi
if [[ $rc -eq 11 || -z "${approval_line:-}" ]]; then
  fail_gate "no human approval (approve|yes|lgtm|approved|go ahead) found AFTER the diff summary"
fi

# ---------- gate passed ----------
echo "[pre-commit-review-gate] checklist PASS, human approval FOUND ('${approval_line}'). Proceeding."
exit 0
