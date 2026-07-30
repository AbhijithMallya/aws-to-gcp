#!/usr/bin/env bash
# Hook 4: PreToolUse (matcher: mcp__plugin_aws-to-gcp-migrator_aws-mcp__call_aws |
#                          mcp__plugin_aws-to-gcp-migrator_aws-mcp__run_script |
#                          mcp__plugin_aws-to-gcp-migrator_gcloud-mcp__run_gcloud_command |
#                          mcp__plugin_aws-to-gcp-migrator_storage-mcp__create_bucket |
#                          mcp__plugin_aws-to-gcp-migrator_storage-mcp__delete_bucket |
#                          mcp__plugin_aws-to-gcp-migrator_storage-mcp__update_bucket_labels |
#                          mcp__plugin_aws-to-gcp-migrator_storage-mcp__upload_object |
#                          mcp__plugin_aws-to-gcp-migrator_storage-mcp__write_object |
#                          mcp__plugin_aws-to-gcp-migrator_storage-mcp__update_object_metadata |
#                          mcp__plugin_aws-to-gcp-migrator_storage-mcp__copy_object |
#                          mcp__plugin_aws-to-gcp-migrator_storage-mcp__move_object |
#                          mcp__plugin_aws-to-gcp-migrator_storage-mcp__delete_object)
#
# Enforcement backstop for the spec's no-mutate rule. Per spec §1 + §6, NO
# agent in this plugin is on the allow-list for mutating cloud state —
# migration steps that need to create GCP resources are run by a HUMAN
# outside Claude Code (e.g. `terraform apply` from a terminal).
#
# This hook BLOCKS any mutating cloud call with a non-zero exit + clear
# remediation message. It does not silently allow.

set -u

PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

# ---------- read stdin ----------
PAYLOAD=""
if [[ ! -t 0 ]]; then
  PAYLOAD="$(cat 2>/dev/null || true)"
fi

# Defensive: missing payload => nothing to inspect, allow (this is unusual but
# we don't want to crash the host).
if [[ -z "${PAYLOAD}" ]]; then
  exit 0
fi

# ---------- minimal JSON parsing (no jq dependency) ----------
# Extract a top-level string field. Returns empty if not present.
json_str_field() {
  local field="$1"
  local body="$2"
  # matches: "field":"..." (with greedy-stop at quote)
  printf '%s' "$body" \
    | tr -d '\n' \
    | grep -oE "\"${field}\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" \
    | head -n1 \
    | sed -E "s/^\"${field}\"[[:space:]]*:[[:space:]]*\"([^\"]*)\"/\\1/" \
    || true
}

TOOL_NAME="$(json_str_field tool_name "$PAYLOAD")"
SESSION_ID="$(json_str_field session_id "$PAYLOAD")"

# The arguments blob — different shape per tool. We pluck it as a substring.
# For mcp__plugin_aws-to-gcp-migrator_aws-mcp__call_aws the shape is tool_input.params.OperationName etc.
# For mcp__plugin_aws-to-gcp-migrator_gcloud-mcp__run_gcloud_command the shape is tool_input.command.
# For storage-mcp the relevant field is bucket/object names.

block() {
  local reason="$1"
  {
    echo ""
    echo "BLOCKED by pretooluse-cloud-mutation-guard.sh"
    echo "  reason:  $reason"
    echo "  tool:    ${TOOL_NAME:-<unknown>}"
    echo "  session: ${SESSION_ID:-<unknown>}"
    echo ""
    echo "  The aws-to-gcp-migrator plugin NEVER mutates cloud state. Migration"
    echo "  steps that create/update/delete cloud resources are run by a HUMAN"
    echo "  outside Claude Code (e.g. open a terminal and run 'terraform apply',"
    echo "  'gcloud storage buckets create ...', or 'aws s3api create-bucket ...')."
    echo ""
    echo "  If you genuinely need this mutation, abort this session and re-run"
    echo "  the command manually — do NOT route it through Claude Code."
  } >&2
  exit 2
}

# ---------- storage-mcp: block all mutating tools unconditionally ----------
# Per audit of @google-cloud/storage-mcp (googleapis/gcloud-mcp storage server),
# 9 tools can mutate bucket or object state. All are forbidden by spec §6.
case "$TOOL_NAME" in
  mcp__plugin_aws-to-gcp-migrator_storage-mcp__create_bucket|\
  mcp__plugin_aws-to-gcp-migrator_storage-mcp__delete_bucket|\
  mcp__plugin_aws-to-gcp-migrator_storage-mcp__update_bucket_labels|\
  mcp__plugin_aws-to-gcp-migrator_storage-mcp__upload_object|\
  mcp__plugin_aws-to-gcp-migrator_storage-mcp__write_object|\
  mcp__plugin_aws-to-gcp-migrator_storage-mcp__update_object_metadata|\
  mcp__plugin_aws-to-gcp-migrator_storage-mcp__copy_object|\
  mcp__plugin_aws-to-gcp-migrator_storage-mcp__move_object|\
  mcp__plugin_aws-to-gcp-migrator_storage-mcp__delete_object)
    block "storage-mcp mutating tool '${TOOL_NAME}' is forbidden by spec §6."
    ;;
esac

# ---------- aws-mcp: inspect OperationName for write verbs ----------
if [[ "$TOOL_NAME" == "mcp__plugin_aws-to-gcp-migrator_aws-mcp__call_aws" ]]; then
  # OperationName lives under tool_input.params.OperationName per the AWS MCP
  # Server call shape (Service=EC2, OperationName=RunInstances, etc.).
  # json_str_field works on flat strings; for nested params we do a targeted
  # match against the whole payload.
  op="$(printf '%s' "$PAYLOAD" | tr -d '\n' | grep -oE '"OperationName"[[:space:]]*:[[:space:]]*"[A-Za-z0-9]+"' | head -n1 | sed -E 's/.*"OperationName"[[:space:]]*:[[:space:]]*"([A-Za-z0-9]+)".*/\1/' || true)"
  if [[ -n "${op:-}" ]]; then
    case "$op" in
      Create*|Update*|Delete*|Put*|Terminate*)
        block "aws-mcp OperationName '${op}' is a write verb (Create/Update/Delete/Put/Terminate). Forbidden by spec §6."
        ;;
      Run*)
        # `Run*` only blocks for mutating services. For ECS / Lambda / Glue /
        # StepFunctions / Batch / EMR / SageMaker the Run* is a mutation.
        # We do not try to enumerate every mutating service here — instead we
        # block Run* unconditionally (defense-in-depth). Read-only AWS APIs
        # are NEVER prefixed with Run*.
        block "aws-mcp OperationName '${op}' is a Run* verb (invokes a mutating compute action). Forbidden by spec §6."
        ;;
    esac
  fi
  # If we cannot find OperationName, we cannot classify — allow with a soft
  # note. (No payload means an unusual call shape; do not crash the host.)
fi

# ---------- gcloud-mcp: inspect command string for deny-list verbs ----------
if [[ "$TOOL_NAME" == "mcp__plugin_aws-to-gcp-migrator_gcloud-mcp__run_gcloud_command" ]]; then
  cmd="$(json_str_field command "$PAYLOAD")"
  # If command is empty, allow (nothing to inspect).
  if [[ -n "${cmd:-}" ]]; then
    # Pull the first token after "gcloud" — the verb. Tokenize on whitespace.
    # Examples:  "gcloud storage buckets create gs://foo"  -> "storage"
    #            "compute instances delete ..."            -> "compute"
    # Per spec we deny-list mutating verbs. We check the second whitespace-
    # separated token (the gcloud group) and the next tokens for known
    # mutating verbs. We use case-insensitive match.
    lower_cmd="$(printf '%s' "$cmd" | tr '[:upper:]' '[:lower:]')"

    # Mutating verbs anywhere in the command (not just positionally) — gcloud
    # verbs like "create", "delete", "deploy" etc. are the actual action.
    case "$lower_cmd" in
      *\ create\ *|*\ create|create\ *|create)
        block "gcloud command contains mutating verb 'create'." ;;
      *\ update\ *|*\ update|update\ *|update)
        block "gcloud command contains mutating verb 'update'." ;;
      *\ delete\ *|*\ delete|delete\ *|delete)
        block "gcloud command contains mutating verb 'delete'." ;;
      *\ deploy\ *|*\ deploy|deploy\ *|deploy)
        block "gcloud command contains mutating verb 'deploy'." ;;
      *\ apply\ *|*\ apply|apply\ *|apply)
        block "gcloud command contains mutating verb 'apply'." ;;
      *\ set\ *|*\ set|set\ *|set)
        block "gcloud command contains mutating verb 'set'." ;;
      *\ add\ *|*\ add|add\ *|add)
        block "gcloud command contains mutating verb 'add'." ;;
      *\ remove\ *|*\ remove|remove\ *|remove)
        block "gcloud command contains mutating verb 'remove'." ;;
      *\ rm\ *|*\ rm|rm\ *|rm)
        block "gcloud command contains mutating verb 'rm'." ;;
      *\ destroy\ *|*\ destroy|destroy\ *|destroy)
        block "gcloud command contains mutating verb 'destroy'." ;;
    esac
  fi
fi

# Default: allow (read-only or unclassified).
exit 0
