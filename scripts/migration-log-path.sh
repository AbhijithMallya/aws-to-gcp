#!/usr/bin/env bash
# scripts/migration-log-path.sh
# Shared helper: resolves the .claude/migration-log.jsonl path relative to the
# caller's current working directory, creates the .claude/ directory if
# missing, and prints the absolute path on stdout.
#
# Used by hooks 4 (pretooluse-cloud-mutation-guard) and 5 (posttooluse-
# migration-log). Sourced via `.` — does not modify global state beyond
# creating the .claude directory.

set -u

# Anchor on the current working directory if writable, otherwise fall back to
# $HOME/.claude (last-resort for read-only mounts).
log_root=".claude"
if [[ ! -d "$log_root" ]] && [[ ! -w "." ]]; then
  log_root="${HOME}/.claude/aws-to-gcp-migrator"
fi

if [[ ! -d "$log_root" ]]; then
  mkdir -p "$log_root" 2>/dev/null || {
    echo "[migration-log-path] WARN: could not create $log_root; falling back to /tmp" >&2
    log_root="/tmp/aws-to-gcp-migrator-claude"
    mkdir -p "$log_root" 2>/dev/null || true
  }
fi

# Print absolute path.
case "$log_root" in
  /*) abs_root="$log_root" ;;
  *)  abs_root="$(cd "$log_root" 2>/dev/null && pwd || echo "$PWD/$log_root")" ;;
esac

printf '%s/migration-log.jsonl' "$abs_root"
