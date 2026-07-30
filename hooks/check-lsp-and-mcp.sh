#!/usr/bin/env bash
# Hook 1: SessionStart - check-lsp-and-mcp.sh
# Verifies that required language-server binaries AND MCP server processes are
# reachable. Emits a structured checklist to stdout (so the transcript shows it)
# and exits non-zero if anything required is missing.
#
# Required: pyright-langserver, repowise, qartez, uvx, npx, gcloud
# Best-effort MCP processes: mcp-proxy-for-aws, gcloud-mcp, storage-mcp,
#                            repowise mcp, qartez

set -u  # NOTE: deliberately NOT `set -e`; we collect failures then summarize.

PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

# ---------- helpers ----------
have_cmd() {
  # Returns "ok" if command is on PATH (or "missing").
  local cmd="$1"
  if command -v "$cmd" >/dev/null 2>&1; then
    printf 'ok'
  else
    printf 'missing'
  fi
}

have_proc() {
  # Returns "ok" if a process matching the pattern is running, else "missing".
  # Best-effort; pgrep failures are treated as "missing".
  local pat="$1"
  if pgrep -f "$pat" >/dev/null 2>&1; then
    printf 'ok'
  else
    printf 'missing'
  fi
}

# ---------- required binaries ----------
declare -a REQUIRED_CMDS=(pyright-langserver repowise qartez uvx npx gcloud)
declare -a REQUIRED_STATUS=()
declare -a REQUIRED_LABEL=()

for c in "${REQUIRED_CMDS[@]}"; do
  REQUIRED_LABEL+=("$c")
  REQUIRED_STATUS+=("$(have_cmd "$c")")
done

# ---------- best-effort MCP processes ----------
declare -a MCP_PROCS=(
  "mcp-proxy-for-aws"
  "gcloud-mcp"
  "storage-mcp"
  "repowise mcp"
  "qartez"
)
declare -a MCP_STATUS=()
declare -a MCP_LABEL=()

for p in "${MCP_PROCS[@]}"; do
  MCP_LABEL+=("$p")
  MCP_STATUS+=("$(have_proc "$p")")
done

# ---------- emit checklist to stdout (visible in transcript) ----------
echo "[check-lsp-and-mcp] aws-to-gcp-migrator environment probe"
echo "  required binaries:"
fail_required=0
for i in "${!REQUIRED_LABEL[@]}"; do
  lbl="${REQUIRED_LABEL[$i]}"
  st="${REQUIRED_STATUS[$i]}"
  if [[ "$st" == "ok" ]]; then
    printf '    [OK]      %s\n' "$lbl"
  else
    printf '    [MISSING] %s\n' "$lbl"
    fail_required=$((fail_required + 1))
  fi
done

echo "  MCP server processes (best-effort):"
fail_mcp=0
for i in "${!MCP_LABEL[@]}"; do
  lbl="${MCP_LABEL[$i]}"
  st="${MCP_STATUS[$i]}"
  if [[ "$st" == "ok" ]]; then
    printf '    [OK]      %s\n' "$lbl"
  else
    printf '    [MISSING] %s\n' "$lbl"
    fail_mcp=$((fail_mcp + 1))
  fi
done

# ---------- summarize & exit ----------
total_fail=$((fail_required + fail_mcp))
if [[ $total_fail -gt 0 ]]; then
  {
    echo ""
    echo "WARNING: aws-to-gcp-migrator requires pyright-langserver, repowise,"
    echo "         qartez, and the AWS/GCP MCP servers. Missing items above."
    echo "         Agents in this plugin assume these exist; failure to provide"
    echo "         them leads to silent degradation. Install/restart them before"
    echo "         proceeding with any /migrate-* command."
    echo ""
    echo "         Required-bin fixes:"
    echo "           - pyright-langserver: pip install pyright"
    echo "           - repowise:           pip install repowise"
    echo "           - qartez:             cargo install qartez  (or brew)"
    echo "           - uvx:                pip install uv"
    echo "           - npx:                install Node.js >=18"
    echo "           - gcloud:             https://cloud.google.com/sdk/docs/install"
    echo ""
    echo "         MCP processes are launched automatically by Claude Code from"
    echo "         .mcp.json when this plugin is loaded."
  } >&2
  exit 2
fi

echo "  result: all required + MCP processes reachable."
exit 0
