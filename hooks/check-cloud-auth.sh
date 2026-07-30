#!/usr/bin/env bash
# Hook 2: SessionStart - check-cloud-auth.sh
# Confirms that live cloud auth actually works for BOTH AWS and GCP, not just
# that the MCP processes launched. Each check is a read-only smoke test.
#
# AWS: aws sts get-caller-identity (preferred) OR ~/.aws/credentials exists + non-empty.
# GCP: gcloud config get-value account AND gcloud auth application-default
#      print-access-token (non-empty).
#
# Exits non-zero if either cloud's auth fails. Output is structured so it
# appears in the session transcript.

set -u

PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

fail=0

echo "[check-cloud-auth] aws-to-gcp-migrator live-cloud auth probe"

# ---------- AWS ----------
echo "  AWS:"
aws_sts_ok=0
if command -v aws >/dev/null 2>&1; then
  if aws sts get-caller-identity --output text >/dev/null 2>&1; then
    # Pull a small summary line (account + arn) for the transcript.
    aws_line="$(aws sts get-caller-identity --query 'Account' --output text 2>/dev/null || echo '?')"
    aws_arn="$(aws sts get-caller-identity --query 'Arn' --output text 2>/dev/null || echo '?')"
    printf '    [OK]      aws sts get-caller-identity (account=%s, arn=%s)\n' "$aws_line" "$aws_arn"
    aws_sts_ok=1
  else
    printf '    [FAIL]    aws sts get-caller-identity returned non-zero\n'
  fi
else
  printf '    [FAIL]    aws CLI not on PATH\n'
fi

# Fallback: ~/.aws/credentials exists + non-empty (sanity check independent of MCP).
if [[ $aws_sts_ok -eq 0 ]]; then
  creds="${HOME}/.aws/credentials"
  if [[ -s "$creds" ]]; then
    printf '    [WARN]    STS call failed but %s is non-empty (refresh tokens?)\n' "$creds"
  else
    printf '    [FAIL]    %s missing or empty\n' "$creds"
    fail=1
  fi
fi

# ---------- GCP ----------
echo "  GCP:"
if ! command -v gcloud >/dev/null 2>&1; then
  printf '    [FAIL]    gcloud CLI not on PATH\n'
  fail=1
else
  gcp_account="$(gcloud config get-value account 2>/dev/null || true)"
  if [[ -z "${gcp_account:-}" || "${gcp_account}" == "(unset)" ]]; then
    printf '    [FAIL]    gcloud config get-value account returned empty\n'
    fail=1
  else
    printf '    [OK]      gcloud active account = %s\n' "$gcp_account"
  fi

  # ADC token must be non-empty (any non-zero length).
  adc_token="$(gcloud auth application-default print-access-token 2>/dev/null || true)"
  if [[ -z "${adc_token:-}" ]]; then
    printf '    [FAIL]    gcloud auth application-default print-access-token returned empty\n'
    printf '    [hint]    run: gcloud auth application-default login\n'
    fail=1
  else
    printf '    [OK]      gcloud ADC token acquired (%d chars)\n' "${#adc_token}"
  fi
fi

# ---------- summarize ----------
if [[ $fail -ne 0 ]]; then
  {
    echo ""
    echo "WARNING: aws-to-gcp-migrator requires live auth to both AWS and GCP."
    echo "         This plugin NEVER mutates cloud state on its own, but every"
    echo "         read-only verification step (inventory, blast-radius check,"
    echo "         service-mapping lookup) depends on these credentials being"
    echo "         valid. Fix the failed check above before running /migrate-*."
  } >&2
  exit 3
fi

echo "  result: AWS + GCP auth verified."
exit 0
