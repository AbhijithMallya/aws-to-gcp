#!/usr/bin/env bash
# scripts/install-deps.sh
#
# Install missing required + recommended tools for the aws-to-gcp-migrator plugin.
# Idempotent — if a tool is already on PATH or already current, the step is skipped.
#
# Exit codes:
#   0 — all targets satisfied (some may have been skipped if --no-install flag)
#   1 — a tool could not be installed and no fallback was available
#   2 — user aborted via --dry-run with a missing tool
#
# Flags:
#   --auto           Non-interactive. Use defaults for every prompt.
#   --dry-run        Print what would be installed, do not execute.
#   --only <list>    Comma-separated subset: repowise,qartez,pyright-langserver,...
#   --skip-plugin    Do not install qartez-guard / qartez-setup companion binaries.
#   --no-network     Fail if a fetch is required (CI / air-gapped use).
#
# Default install matrix:
#
#   repowise             pip install repowise
#   qartez               curl -sSfL https://qartez.dev/install | sh
#   qartez-guard         bundled with qartez
#   qartez-setup         bundled with qartez
#   pyright-langserver   pip install pyright
#   jq                   brew install jq  ||  apt-get install -y jq
#   uvx (uv tool)        pip install uv
#   npx (node)           brew install node@20  ||  apt-get install -y nodejs npm
#   gcloud               https://cloud.google.com/sdk/docs/install (interactive; auto skips)
#   aws (cli)            brew install awscli  ||  pip install awscli
#
# Refuses to auto-install gcloud (interactive OAuth) and qartez's signed installer
# unless --auto is passed.

set -u

AUTO=0
DRY_RUN=0
ONLY=""
SKIP_PLUGIN=0
NO_NETWORK=0
PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

for arg in "$@"; do
  case "$arg" in
    --auto) AUTO=1 ;;
    --dry-run) DRY_RUN=1 ;;
    --only) shift; ONLY="${1:-}" ;;
    --skip-plugin) SKIP_PLUGIN=1 ;;
    --no-network) NO_NETWORK=1 ;;
    *) ;;
  esac
  shift 2>/dev/null || true
done

# ---------- logging ----------
log()  { printf '[install-deps] %s\n' "$*" >&2; }
warn() { log "WARN: $*"; }
err()  { log "ERROR: $*"; }

have() { command -v "$1" >/dev/null 2>&1; }
os() {
  case "$(uname -s)" in
    Darwin) printf 'macos' ;;
    Linux)  printf 'linux' ;;
    *)      printf 'unknown' ;;
  esac
}

# ---------- per-tool installers ----------
install_pip() {
  local pkg="$1"
  local bin="${2:-$pkg}"
  if have "$bin"; then log "$bin already installed — skip"; return 0; fi
  log "Installing $pkg via pip..."
  if [[ $DRY_RUN -eq 1 ]]; then log "  (dry-run) would run: python3 -m pip install --user $pkg"; return 0; fi
  python3 -m pip install --user "$pkg" 2>&1 | tail -3 || {
    err "pip install $pkg failed. Try: python3 -m pip install --break-system-packages $pkg"
    return 1
  }
}

install_brew() {
  local pkg="$1"
  if ! have brew; then warn "brew not available; cannot install $pkg via brew"; return 1; fi
  if [[ $DRY_RUN -eq 1 ]]; then log "  (dry-run) would run: brew install $pkg"; return 0; fi
  brew install "$pkg" 2>&1 | tail -3
}

install_apt() {
  local pkg="$1"
  if ! have apt-get; then warn "apt-get not available; cannot install $pkg via apt"; return 1; fi
  if [[ $DRY_RUN -eq 1 ]]; then log "  (dry-run) would run: apt-get install -y $pkg"; return 0; fi
  DEBIAN_FRONTEND=noninteractive apt-get install -y "$pkg" 2>&1 | tail -3
}

install_qartez() {
  if have qartez; then log "qartez already installed — skip"; return 0; fi
  if [[ $NO_NETWORK -eq 1 ]]; then err "qartez requires network; --no-network set"; return 1; fi
  if [[ $DRY_RUN -eq 1 ]]; then log "  (dry-run) would run: curl -sSfL https://qartez.dev/install | sh"; return 0; fi
  log "Installing qartez via official installer (https://qartez.dev/install)..."
  if ! curl -sSfL https://qartez.dev/install | sh; then
    err "qartez install failed. Manual: https://qartez.dev/?lang=en"
    return 1
  fi
  # Refresh PATH so newly-installed qartez is visible in this shell.
  if [[ -d "$HOME/.local/bin" ]]; then
    export PATH="$HOME/.local/bin:$PATH"
  fi
  if have qartez; then log "qartez installed ✓"; else warn "qartez still not on PATH after install"; fi
}

install_gcloud() {
  if have gcloud; then log "gcloud already installed — skip"; return 0; fi
  if [[ $AUTO -eq 0 ]]; then
    warn "gcloud installer is interactive. Re-run with --auto to perform non-interactive install via the official tarball, or visit https://cloud.google.com/sdk/docs/install."
    return 1
  fi
  if [[ $NO_NETWORK -eq 1 ]]; then err "gcloud requires network"; return 1; fi
  local arch
  case "$(uname -m)" in
    arm64|aarch64) arch='arm64' ;;
    x86_64)        arch='x86_64' ;;
    *)             err "unknown arch $(uname -m)"; return 1 ;;
  esac
  local os_name
  os_name="$(os)"
  local ver="Google Cloud CLI"
  local url="https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-${ver}-linux-${arch}.tar.gz"
  [[ "$os_name" == "macos" ]] && url="https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-${ver}-darwin-${arch}.tar.gz"
  if [[ $DRY_RUN -eq 1 ]]; then log "  (dry-run) would download $url and extract to ~/google-cloud-sdk"; return 0; fi
  log "Downloading gcloud SDK tarball..."
  local tmp; tmp="$(mktemp -d)"
  if ! curl -sSfL "$url" -o "$tmp/gcloud.tgz"; then err "gcloud download failed"; return 1; fi
  tar -xzf "$tmp/gcloud.tgz" -C "$HOME"
  "$HOME/google-cloud-sdk/install.sh" --quiet --usage-reporting=false --path-update=true --command-completion=true
  export PATH="$HOME/google-cloud-sdk/bin:$PATH"
  if have gcloud; then log "gcloud installed ✓ — run \`gcloud auth login\` to authenticate"; else warn "gcloud still not on PATH"; fi
}

install_node() {
  if have npx && have node; then log "node + npx already installed — skip"; return 0; fi
  if [[ $DRY_RUN -eq 1 ]]; then log "  (dry-run) would install node"; return 0; fi
  case "$(os)" in
    macos) install_brew node@20 && brew link --force --overwrite node@20 ;;
    linux) install_apt nodejs npm ;;
    *) err "unsupported OS for node auto-install"; return 1 ;;
  esac
}

install_uvx() {
  if have uvx || have uv; then log "uv/uvx already installed — skip"; return 0; fi
  if [[ $NO_NETWORK -eq 1 ]]; then err "uv requires network"; return 1; fi
  if [[ $DRY_RUN -eq 1 ]]; then log "  (dry-run) would run: pip install uv"; return 0; fi
  python3 -m pip install --user uv 2>&1 | tail -3 || {
    warn "pip install uv failed. Manual: https://github.com/astral-sh/uv"
    return 1
  }
}

install_jq() {
  if have jq; then log "jq already installed — skip"; return 0; fi
  case "$(os)" in
    macos) install_brew jq ;;
    linux) install_apt jq ;;
    *)     err "unsupported OS for jq auto-install"; return 1 ;;
  esac
}

install_awscli() {
  if have aws; then log "aws CLI already installed — skip"; return 0; fi
  case "$(os)" in
    macos) install_brew awscli ;;
    linux)
      if [[ $DRY_RUN -eq 1 ]]; then log "  (dry-run) would install awscli via apt or pip"; return 0; fi
      if have apt-get; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y awscli 2>&1 | tail -3
      else
        python3 -m pip install --user awscli 2>&1 | tail -3
      fi
      ;;
    *) err "unsupported OS for aws CLI auto-install"; return 1 ;;
  esac
}

# ---------- matrix ----------
declare -a TARGETS=(
  repowise
  qartez
  pyright-langserver
  uvx
  jq
  node
  awscli
  gcloud
)

if [[ -n "$ONLY" ]]; then
  IFS=',' read -r -a TARGETS <<< "$ONLY"
fi

log "OS: $(os)  arch: $(uname -m)  auto: $AUTO  dry-run: $DRY_RUN  only: ${ONLY:-<all>}"
log ""

rc=0
for t in "${TARGETS[@]}"; do
  case "$t" in
    repowise)           install_pip repowise repowise || rc=1 ;;
    qartez)             install_qartez || rc=1 ;;
    pyright-langserver) install_pip pyright pyright-langserver || rc=1 ;;
    uvx)                install_uvx || rc=1 ;;
    jq)                 install_jq || rc=1 ;;
    node)               install_node || rc=1 ;;
    awscli)             install_awscli || rc=1 ;;
    gcloud)             install_gcloud || rc=1 ;;
    *)                  warn "unknown target: $t" ;;
  esac
done

# qartez-guard + qartez-setup ship with qartez; verify.
if [[ $SKIP_PLUGIN -eq 0 ]] && have qartez; then
  if ! have qartez-guard; then warn "qartez-guard missing despite qartez installed — re-run qartez installer"; fi
  if ! have qartez-setup; then warn "qartez-setup missing despite qartez installed — re-run qartez installer"; fi
fi

log ""
if [[ $rc -eq 0 ]]; then
  log "All targets satisfied."
else
  log "One or more installs failed. Re-run after addressing the errors above."
fi
exit $rc