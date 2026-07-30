---
description: "Verify the aws-to-gcp-migrator plugin is fully set up: required binaries, MCP servers, cloud auth, file permissions, and optional cross-plugin agents. Read-only pre-flight check. Always safe to re-run."
argument-hint: ""
allowed-tools: Bash(command *), Bash(test *), Bash([ *), Bash(echo *), Bash(which *), Bash(aws *), Bash(gcloud *), Bash(stat *), Bash(chmod *), Bash(grep *), Bash(pgrep *), Bash(jq *), Bash(${CLAUDE_PLUGIN_ROOT}/*), Read, Glob, Grep, mcp__plugin_aws-to-gcp-migrator_aws-mcp__call_aws, mcp__plugin_aws-to-gcp-migrator_aws-mcp__search_documentation, mcp__plugin_aws-to-gcp-migrator_storage-mcp__list_buckets
model: sonnet
---

You are running `/migrate-init`. Read-only pre-flight check for the `aws-to-gcp-migrator` plugin. Nothing gets mutated beyond `chmod +x` on hook scripts if you ask for it.

## Resolve the plugin root

The plugin root is `${CLAUDE_PLUGIN_ROOT}`. If that env var is unset, fall back to:

```bash
echo "${CLAUDE_PLUGIN_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
```

Set `PLUGIN_ROOT=<resolved value>` and use it throughout.

## Check 1 — Required binaries on PATH

For each, run `command -v <bin>` and capture the path (or empty):

```
pyright-langserver  → HARD requirement
repowise            → HARD requirement
qartez              → HARD requirement
uvx                 → HARD requirement (used by aws-mcp proxy)
npx                 → HARD requirement (used by gcloud-mcp, storage-mcp)
gcloud              → HARD requirement (used by gcloud-mcp auth + identity)
aws                 → recommended (for direct CLI auth probes)
jq                  → recommended (the plugin's hooks use jq)
```

Mark each `PASS` (found) or `FAIL` (missing). Hard failures print a concrete install command.

### Check 1a — Auto-install missing tools

If any HARD requirement is FAIL, run `${CLAUDE_PLUGIN_ROOT}/scripts/install-deps.sh --auto` to install missing tools. The script is idempotent (already-installed tools are skipped) and handles the matrix:

- `repowise` → `pip install repowise` (PyPI)
- `qartez` → `curl -sSfL https://qartez.dev/install | sh` (official installer; ships `qartez-guard` + `qartez-setup`)
- `pyright-langserver` → `pip install pyright`
- `uv` / `uvx` → `pip install uv`
- `jq` → `brew install jq` or `apt-get install -y jq`
- `node` / `npx` → `brew install node@20` or `apt-get install -y nodejs npm`
- `aws` → `brew install awscli` or `apt-get install -y awscli`
- `gcloud` → official tarball download (non-interactive only with `--auto`)

After install, re-run Check 1. If a tool still shows FAIL after install, surface the exact error from the installer and stop. If the user passes `--no-install`, skip this check entirely and just print the install commands.

This is the only Check that performs mutations. `--dry-run` is honored by the script for safe preview.

## Check 2 — Optional binaries (soft-warn)

```
qartez-guard  → soft-warn if missing; qartez-guard is the PreToolUse blast-radius guard from the qartez toolchain. Without it, high-blast-radius edits are not gated by qartez-guard (the plugin still works; migration proceeds but without that extra layer of safety).
```

## Check 3 — Plugin structure

For each, `test -e <path>` relative to `PLUGIN_ROOT`:

```
.claude-plugin/plugin.json
.mcp.json
README.md
agents/{inventory,cloud-verification,impact,code-migration,iac-migration,verification,migration-orchestrator}-agent.md
commands/{migrate-scan,migrate-service,migrate-apply,migrate-verify,migrate-status,migrate-init}.md
hooks/hooks.json
hooks/{check-lsp-and-mcp,check-cloud-auth,pretooluse-guard-passthrough,pretooluse-cloud-mutation-guard,pretooluse-pre-commit-guard,posttooluse-migration-log,pre-commit-review-gate}.sh
scripts/migration-log-path.sh
skills/{aws-gcp-service-mapping,terraform-cdk-conversion,migration-safety-checklist,repowise-qartez-usage}/SKILL.md
workflows/{migration-orchestrator,migration-plan-schema}.md
```

Mark each `PASS` / `FAIL`.

## Check 4 — File permissions on hook + script files

For each `hooks/*.sh` and `scripts/*.sh`, `test -x <path>`. Mark each `PASS` / `FAIL` (not executable).

If any FAIL, suggest:

```bash
chmod +x ${PLUGIN_ROOT}/hooks/*.sh ${PLUGIN_ROOT}/scripts/*.sh
```

Do NOT auto-chmod. Tell the user. Re-running `/migrate-init` after chmod will turn them PASS.

## Check 5 — MCP server processes

Best-effort: `pgrep -f "<pattern>"` for each:

```
mcp-proxy-for-aws   → aws-mcp proxy
gcloud-mcp          → @google-cloud/gcloud-mcp
storage-mcp         → @google-cloud/storage-mcp
repowise.*mcp       → repowise MCP server
qartez              → qartez MCP server
```

Mark `PASS` if pgrep returns a PID, `WARN` if not (process may be lazily started on first MCP tool use).

## Check 6 — AWS auth probe

Run via the shell:

```bash
aws sts get-caller-identity --query Account --output text 2>/dev/null
```

If that returns an account ID, `PASS`. If it fails (no creds, expired, etc.), `FAIL` with remediation:

> Run `aws sso login` or set `AWS_PROFILE` / `AWS_ACCESS_KEY_ID` + `AWS_SECRET_ACCESS_KEY`. See README "Auth setup → AWS".

Also try via the AWS MCP server if `mcp__plugin_aws-to-gcp-migrator_aws-mcp__call_aws` is reachable: call it with `OperationName = "sts"`, `params = {"operation": "GetCallerIdentity"}`. If the MCP call succeeds, note it as a separate `PASS (via AWS MCP)`. If both fail, the auth is unusable.

## Check 7 — GCP auth probe

Run via the shell:

```bash
gcloud config get-value account 2>/dev/null
gcloud auth application-default print-access-token 2>/dev/null | head -c 8
```

First command: prints the active account email or `(unset)`. Second: prints first 8 chars of an access token or fails.

Mark `PASS` if both succeed (account present + token non-empty). Otherwise `FAIL` with remediation:

> Run `gcloud auth login` (interactive) or `gcloud auth application-default login` (CI). For tighter scoping, configure service-account impersonation: `gcloud config set auth/impersonate_service_account <sa>@<project>.iam.gserviceaccount.com`. See README "Auth setup → GCP".

## Check 8 — Cloud MCP live calls

Skip if Check 6 / 7 failed (auth missing). Otherwise:

- **AWS MCP**: call `mcp__plugin_aws-to-gcp-migrator_aws-mcp__call_aws` with `OperationName = "s3"`, `params = {"operation": "ListBuckets"}`. `PASS` if returns 0+ buckets (even an empty list is success — it proves the MCP can talk to AWS). `FAIL` with raw error.
- **Storage MCP**: call `mcp__plugin_aws-to-gcp-migrator_storage-mcp__list_buckets`. `PASS` if returns 0+ buckets. `FAIL` with raw error.

These prove the plugin's MCP wiring is end-to-end live, not just configured.

## Check 9 — Cross-plugin agents (optional)

Look for the on-disk marker files:

```
~/.claude/plugins/cache/claude-plugins-official/aws-dev-toolkit/*/agents/aws-explorer.md
~/.claude/plugins/cache/claude-plugins-official/aws-dev-toolkit/*/agents/iac-reviewer.md
```

`PASS` if found (the `cloud-verification-agent` and `iac-migration-agent` will be able to delegate to them). `WARN` if missing — soft dependency, plugin works without them, see README "Cross-plugin integrations".

## Check 10 — Repo state (only if invoked inside a target repo)

If `.claude/migration-scan-report.md` exists, note its age (mtime in days). Stale reports should be regenerated via `/migrate-scan`. If `.claude/migration-log.jsonl` exists, count committed services (status == "committed") vs total.

This is informational only — no FAIL.

## Check 11 — Plugin settings (`.claude/aws-to-gcp-migrator.local.md`)

Run `${CLAUDE_PLUGIN_ROOT}/scripts/read-settings.sh` (default path: `.claude/aws-to-gcp-migrator.local.md`). It returns a JSON object on stdout — either the user-supplied settings or the built-in defaults.

Print a settings summary:

```
| # | Check                                     | Status | Detail |
|---|-------------------------------------------|--------|--------|
| 11 | settings file present                     | PASS   | .claude/aws-to-gcp-migrator.local.md found |
| 11 | enabled                                   | PASS   | true |
| 11 | mode                                      | PASS   | single-service |
| 11 | blast_radius_budget                       | PASS   | 25 (within 1..500) |
| 11 | mutation_guard                            | PASS   | block-all |
| 11 | review_gate_strictness                    | PASS   | strict |
| 11 | dry_run                                   | INFO   | false |
| 11 | aws_dev_toolkit_integration               | PASS   | optional |
| 11 | denied_services                           | INFO   | (empty) |
```

Mark `WARN` if the file is missing (defaults will be used; inform the user). Mark `FAIL` if `--strict` validation fails (e.g. `mutation_guard` is not `block-all` or `soft-warn`, `blast_radius_budget` is out of range). Run with `--strict` only when the file is present.

Do not validate further — keep this check fast.

## Output format

Print a single Markdown table:

```
## /migrate-init pre-flight check

| # | Check                                  | Status | Detail |
|---|----------------------------------------|--------|--------|
| 1 | pyright-langserver on PATH             | PASS   | /usr/local/bin/pyright-langserver |
| 1 | repowise on PATH                       | PASS   | /opt/homebrew/bin/repowise |
| 1 | qartez on PATH                         | FAIL   | not found; install via `cargo install qartez` or `brew install qartez` |
...
| 4 | hooks/check-lsp-and-mcp.sh executable  | FAIL   | not executable; run `chmod +x ${PLUGIN_ROOT}/hooks/*.sh` |
| 6 | AWS auth (CLI)                         | PASS   | account 123456789012 |
| 6 | AWS auth (MCP)                         | PASS   | via aws-mcp, same account |
| 7 | GCP auth                               | PASS   | you@example.com, ADC token present |
| 8 | AWS MCP live call (s3:ListBuckets)     | PASS   | 3 buckets |
| 8 | Storage MCP live call (list_buckets)   | PASS   | 5 buckets |
| 9 | aws-dev-toolkit:aws-explorer           | PASS   | found at ~/.claude/.../aws-explorer.md |
| 9 | aws-dev-toolkit:iac-reviewer           | PASS   | found at ~/.claude/.../iac-reviewer.md |

## Summary
- PASS: N
- WARN: N (soft — plugin still works)
- FAIL: N (hard — fix before using the plugin)
- Next step: `/migrate-scan` to inventory AWS usage in the current repo
```

If any FAIL count > 0, end with an explicit "Do NOT proceed to `/migrate-scan` until FAILs are resolved" line.

## Constraints

- Read-only EXCEPT for Check 1a (auto-install of missing binaries via `install-deps.sh`) and Check 4 (suggested `chmod +x`).
- No `git` operations. No `terraform apply`. No `gcloud ... create/update/delete`.
- No edits to any file in the plugin tree or the target repo.
- If the user passes `--json` (a future flag — ignore for now), output JSON instead of Markdown. For now, always Markdown.
- If the user passes `--no-install`, skip Check 1a and only print install commands.