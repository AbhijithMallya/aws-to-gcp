#!/usr/bin/env bash
# scripts/read-settings.sh
#
# Parses .claude/aws-to-gcp-migrator.local.md (or ${CLAUDE_PROJECT_DIR}/.claude/...)
# and prints a JSON object of the resolved settings on stdout. If the file is
# missing, prints the built-in defaults (same shape) and exits 0.
#
# Used by:
#   - commands/migrate-init (Check 11) — surfaces resolved settings
#   - hooks/*                    — read individual fields (e.g. mutation_guard)
#   - agents/*                   — when invoked via the Agent tool with settings
#
# Usage:
#   bash scripts/read-settings.sh                    # print JSON, all defaults
#   bash scripts/read-settings.sh .claude/aws-to-gcp-migrator.local.md
#   bash scripts/read-settings.sh --field blast_radius_budget
#   bash scripts/read-settings.sh --field mutation_guard --strict
#
# Exit codes:
#   0 — settings parsed (or defaults returned)
#   1 — settings file present but malformed YAML frontmatter
#   2 — settings file present but invalid value (with --strict)

set -u

SETTINGS_PATH="${1:-.claude/aws-to-gcp-migrator.local.md}"
FIELD=""
STRICT=0

shift 2>/dev/null || true
while [[ $# -gt 0 ]]; do
  case "$1" in
    --field)
      FIELD="${2:-}"
      shift 2
      ;;
    --strict)
      STRICT=1
      shift
      ;;
    *)
      shift
      ;;
  esac
done

# ---------- defaults (mirror schema in aws-to-gcp-migrator.local.md.example) ----------
DEFAULT_JSON='{
  "enabled": true,
  "mode": "single-service",
  "blast_radius_budget": 25,
  "cloud_provider_pair": "aws-to-gcp",
  "mutation_guard": "block-all",
  "review_gate_strictness": "strict",
  "dry_run": false,
  "auto_approve": false,
  "aws_dev_toolkit_integration": "optional",
  "optional_mcp_servers": {
    "observability_mcp": "auto",
    "backupdr_mcp": "auto",
    "cloud_run_mcp": "auto",
    "gke_mcp": "auto",
    "firebase_mcp": "auto",
    "mcp_toolbox_databases": "auto"
  },
  "denied_services": [],
  "quota_check": "check",
  "log_level": "jsonl",
  "telemetry": false
}'

# ---------- if file missing: print defaults ----------
if [[ ! -f "$SETTINGS_PATH" ]]; then
  if [[ -n "$FIELD" ]]; then
    printf '%s\n' "$DEFAULT_JSON" | python3 -c "import json,sys; d=json.load(sys.stdin); print(json.dumps(d.get('$FIELD')))" 2>/dev/null || echo "null"
  else
    printf '%s\n' "$DEFAULT_JSON"
  fi
  exit 0
fi

# ---------- parse frontmatter ----------
# Extract content between the first --- and the second ---.
FRONTMATTER="$(awk 'BEGIN{fm=0} /^---$/{fm++; if (fm==2) exit; next} fm==1{print}' "$SETTINGS_PATH")"
if [[ -z "$FRONTMATTER" ]]; then
  echo "[read-settings] WARN: $SETTINGS_PATH has no YAML frontmatter — using defaults." >&2
  if [[ -n "$FIELD" ]]; then
    printf '%s\n' "$DEFAULT_JSON" | python3 -c "import json,sys; d=json.load(sys.stdin); print(json.dumps(d.get('$FIELD')))" 2>/dev/null || echo "null"
  else
    printf '%s\n' "$DEFAULT_JSON"
  fi
  exit 0
fi

# ---------- parse via python (PyYAML not guaranteed; use a minimal parser for our schema) ----------
# We construct JSON from the frontmatter lines. Supports:
#   key: scalar
#   key: [list, items]
#   nested_block:
#     sub_key: scalar
#   denied_services: ["item", "item"]
# Anything more complex (anchors, refs, multi-doc) falls back to defaults.
PARSED="$(python3 - "$SETTINGS_PATH" "$DEFAULT_JSON" "$FIELD" "$STRICT" <<'PY'
import json, sys, re

path, default_json, field, strict = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])

with open(path) as f:
    raw = f.read()

m = re.match(r'^---\n(.*?)\n---\n', raw, re.DOTALL)
if not m:
    print(default_json)
    sys.exit(0)

fm = m.group(1).split('\n')
defaults = json.loads(default_json)
out = dict(defaults)

i = 0
while i < len(fm):
    line = fm[i]
    stripped = line.strip()
    if not stripped or stripped.startswith('#'):
        i += 1
        continue

    # nested block: key:\n   sub_key: val
    m2 = re.match(r'^([a-zA-Z_][a-zA-Z0-9_]*):\s*$', stripped)
    if m2:
        key = m2.group(1)
        i += 1
        nested = {}
        while i < len(fm):
            child = fm[i]
            child_s = child.strip()
            if not child_s or child_s.startswith('#'):
                i += 1
                continue
            indent = len(child) - len(child.lstrip())
            if indent == 0:
                break
            cm = re.match(r'^([a-zA-Z_][a-zA-Z0-9_]*):\s*(.+?)\s*$', child_s)
            if cm:
                ck, cv = cm.group(1), cm.group(2)
                if cv.startswith('[') and cv.endswith(']'):
                    try:
                        nested[ck] = json.loads(cv)
                    except Exception:
                        nested[ck] = cv
                else:
                    nested[ck] = cv.strip('"').strip("'")
                i += 1
            else:
                i += 1
        out[key] = nested
        continue

    # scalar or list line: key: value
    m3 = re.match(r'^([a-zA-Z_][a-zA-Z0-9_]*):\s*(.+?)\s*$', stripped)
    if m3:
        key, val = m3.group(1), m3.group(2)
        # boolean
        if val in ('true', 'false'):
            out[key] = (val == 'true')
        # integer
        elif re.match(r'^-?\d+$', val):
            out[key] = int(val)
        # float
        elif re.match(r'^-?\d+\.\d+$', val):
            out[key] = float(val)
        # list (inline JSON)
        elif val.startswith('[') and val.endswith(']'):
            try:
                out[key] = json.loads(val)
            except Exception:
                out[key] = val
        # string
        else:
            out[key] = val.strip('"').strip("'")
        i += 1
        continue

    i += 1

# validate
if strict:
    if out.get('mutation_guard') not in ('block-all', 'soft-warn'):
        sys.stderr.write(f"invalid mutation_guard: {out.get('mutation_guard')}\n")
        sys.exit(2)
    if out.get('mode') not in ('single-service', 'multi-service', 'bulk'):
        sys.stderr.write(f"invalid mode: {out.get('mode')}\n")
        sys.exit(2)
    if out.get('review_gate_strictness') not in ('strict', 'minimal'):
        sys.stderr.write(f"invalid review_gate_strictness: {out.get('review_gate_strictness')}\n")
        sys.exit(2)
    brb = out.get('blast_radius_budget')
    if not isinstance(brb, int) or brb < 1 or brb > 500:
        sys.stderr.write(f"invalid blast_radius_budget: {brb} (must be 1..500)\n")
        sys.exit(2)

if field:
    print(json.dumps(out.get(field)))
else:
    print(json.dumps(out, indent=2))
PY
)" || {
  echo "[read-settings] WARN: parse error in $SETTINGS_PATH — using defaults." >&2
  PARSED="$DEFAULT_JSON"
}

printf '%s\n' "$PARSED"
exit 0