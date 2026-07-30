# aws-to-gcp-migrator

A semi-autonomous AWS-to-GCP codebase migrator for Claude Code. Inventory, live-cloud verify, blast-radius-aware plan, edit code and IaC, and review-gate every change before it is applied or committed.

This plugin never provisions GCP resources. Humans run `terraform apply` separately. The plugin edits code and IaC, proposes the diff, and waits for an explicit "approve" / "yes" / "lgtm" in the conversation before anything is staged or committed.

---

## What this plugin does

- **Inventory.** Walks the repo statically with repowise + qartez and groups every AWS touchpoint by service (S3, IAM, Lambda, DynamoDB, SQS, SNS, RDS, etc.).
- **Live-cloud verify.** For each static finding, calls read-only AWS APIs (via the AWS MCP Server) to confirm the resource is real, currently-existing, in the expected account. Labels each finding `confirmed-live` or `static-only — pending live confirmation`.
- **Blast-radius-aware plan.** Uses qartez's PageRank-style dependency map and blast-radius tooling to estimate coupling, hotspot, co-change, and risk per service before any edit is proposed.
- **Edit code + IaC.** Migrates Python/boto3/SDK code to `google-cloud-*` and converts Terraform/CDK/CloudFormation from `aws_*` to `google_*` resources. Produces diffs only — no commits without approval.
- **Review-gate every change.** Every substantive change requires an explicit human "approve" / "yes" / "lgtm" typed in the conversation after the diff summary. Enforced by the pre-commit review-gate hook. This is the safest default.

---

## How it works

The plugin layers four sources of truth:

1. **Codebase-intelligence layer** — `repowise` (Python-graph: `get_overview`, `search_codebase`, `get_symbol`, etc.) and `qartez` (Rust-built semantic code graph: `qartez_map`, `qartez_find`, `qartez_read`, blast-radius, co-change, hotspot/clone). Both are static.
2. **Ground-truth cloud layer** — `aws-mcp` (reached via `mcp-proxy-for-aws`; calls AWS APIs with SigV4 from your standard credential chain), `gcloud-mcp` (general-purpose GCP via `gcloud` under your active `gcloud auth` identity), `storage-mcp` (GCS-specific bucket/object/operations). All three are read-only-by-convention — agents use read verbs only.
   - `aws-mcp`: only `get-*`, `list-*`, `describe-*`, `head-*` operations. Mutating operations blocked by `pretooluse-cloud-mutation-guard.sh`.
   - `gcloud-mcp`: only `run_gcloud_command` invocations that map to read verbs (`describe`, `get`, `list`, `show`, `view`, `cat`, `print`). Mutations blocked by `cloud-mutation-guard`.
   - `storage-mcp`: read tools only — `list_buckets`, `view_iam_policy`, `check_iam_permissions`, `get_bucket`, `get_object`, `list_objects`. The four write tools (`create_bucket`, `upload_object`, `copy_object`, `delete_object`) are explicitly blocked by `cloud-mutation-guard` and unused by any agent. `storage-mcp` is used post-migration to confirm GCS-side state matches the IaC diff (bucket naming, IAM bindings, object inventory).
3. **Python symbol resolution** — `pyright-langserver` (mandatory, hard requirement). See [Pyright-first rule](#pyright-first-rule).
4. **Review gates** — explicit human approval before any commit. See [Review gates](#review-gates).

Honest constraint: **static analysis is not live state.** Static findings are labeled `static-only` until `cloud-verification-agent` promotes them to `confirmed-live` via a successful AWS read API call. If a cloud MCP call fails, the step is flagged for manual verification rather than fabricated from static analysis alone.

---

## Prerequisites

This plugin refuses to silently degrade. The following tools must be on `PATH` before any `/migrate-*` command runs (verified by `hooks/check-lsp-and-mcp.sh` at session start).

### Required binaries

The plugin auto-installs missing required binaries via `scripts/install-deps.sh --auto`. Re-run `/migrate-init` after install. Pass `--no-install` to opt out and print commands instead.

| Tool | Why | Install |
| --- | --- | --- |
| `pyright-langserver` | **Hard requirement.** Mandatory first resort for Python symbol lookups (Pyright-first rule). The plugin refuses to silently degrade without it. | `pip install pyright` |
| `repowise` | Codebase-intelligence MCP. Pure static analysis. 9 tools. | `pip install repowise` ([repowise.dev](https://repowise.dev/)) |
| `qartez` | Semantic code graph MCP. PageRank map, blast-radius, co-change. Ships `qartez-guard` + `qartez-setup`. | `curl -sSfL https://qartez.dev/install \| sh` ([qartez.dev](https://qartez.dev/)) |
| `qartez-guard` | PreToolUse blast-radius blocking hook. **Soft-warn if absent** — migration proceeds but high-blast-radius edits are not gated. Strongly recommended. | ships with `qartez` |
| `uvx` | Runs `mcp-proxy-for-aws==1.6.0` for the AWS MCP Server. | `pip install uv` |
| `npx` | Node.js 20+. Runs `gcloud-mcp` and `storage-mcp` via `npx -y @google-cloud/gcloud-mcp` / `@google-cloud/storage-mcp`. | Install Node.js 20+ (`brew install node@20` / `apt-get install -y nodejs npm`) |
| `gcloud` | GCP CLI for `gcloud auth login` and the `gcloud-mcp` server's identity. | Official tarball (auto-installed with `--auto`) or <https://cloud.google.com/sdk/docs/install> |

### Auth setup

**AWS — standard credential chain.**

`aws-mcp` reads from your standard AWS credential chain. Any of the following work:

- `~/.aws/credentials` (with `AWS_PROFILE` set, or `[default]` populated)
- Environment variables: `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`
- Assumed role: `aws sso login` or `aws sts assume-role` and the resulting env vars

Use a **least-privilege IAM policy** scoped to read-only verbs on the services you actually inventory (`s3:Get*`, `s3:List*`, `iam:Get*`, `iam:List*`, `lambda:Get*`, `lambda:List*`, `dynamodb:Describe*`, `dynamodb:List*`, `sqs:Get*`, `sns:Get*`, `rds:Describe*`, etc.). Grant write verbs only if you have a deliberate reason.

The `aws-mcp` server is reached at `https://aws-mcp.us-east-1.api.aws/mcp` — `us-east-1` is the region of the MCP **Server** itself. Set `AWS_REGION` in `--metadata` (currently `us-west-2` in `.mcp.json`) to control the default `call_aws` target region. Change this per your account.

**GCP — gcloud auth.**

```bash
gcloud auth login                  # interactive user login
# or
gcloud auth application-default login   # for non-interactive / CI
```

Optionally, configure service-account impersonation for higher-privilege steps:

```bash
gcloud config set auth/impersonate_service_account <sa>@<project>.iam.gserviceaccount.com
```

### Optional GCP MCP servers

Install only if `/migrate-scan` inventory turns up a need:

| Server | When you need it |
| --- | --- |
| `observability-mcp` | Inventory finds Cloud Logging, Cloud Monitoring, Error Reporting, or trace pipelines |
| `backupdr-mcp` | Inventory finds backup / DR workflows (RDS snapshots, GCS retention, Velero) |
| Cloud Run MCP | Inventory finds Cloud Run services, revisions, or traffic splitting |
| GKE MCP | Inventory finds GKE clusters, node pools, or workload identity |
| Firebase MCP | Inventory finds Firebase Auth, Cloud Functions for Firebase, or Realtime Database |
| MCP Toolbox for Databases | Inventory finds AlloyDB, Spanner, or Cloud SQL with advanced query patterns |

Add them to `.mcp.json` once the inventory flags the need. Do not install them by default.

### Optional plugin integrations

| Plugin | Why | Notes |
| --- | --- | --- |
| `aws-dev-toolkit` | Provides cross-plugin agents (`aws-explorer`, `iac-reviewer`) that this plugin's agents optionally delegate to. Soft dependency — see [Cross-plugin integrations](#cross-plugin-integrations). | Install with `claude --plugin-dir /path/to/aws-dev-toolkit` or via the official marketplace. Optional but recommended. |

---

## Install

The plugin is published at **<https://github.com/AbhijithMallya/aws-to-gcp>**. Install it in **Claude Code** for the full feature set (agents, commands, hooks, skills, MCP), or in **GitHub Copilot** for code-intelligence + cloud-read MCP tools with manual orchestration.

### Claude Code

#### Option A — from a local clone (recommended for development)

```bash
git clone https://github.com/AbhijithMallya/aws-to-gcp.git
cc --plugin-dir ./aws-to-gcp
```

The plugin loads immediately. MCP servers (`.mcp.json`) launch on first tool use. Restart Claude Code if you edit `.mcp.json` or `hooks/hooks.json`.

#### Option B — global install (recommended for stable use)

```bash
git clone https://github.com/AbhijithMallya/aws-to-gcp.git ~/.claude/plugins/aws-to-gcp
```

Then restart Claude Code. Verify the plugin is loaded by running `/migrate-init` in any project.

#### Option C — from the official marketplace (when published)

```bash
# Add the marketplace (idempotent)
/plugin marketplace add AbhijithMallya/aws-to-gcp

# Install the plugin
/plugin install aws-to-gcp@aws-to-gcp
```

Restart Claude Code after install. Verify with `/migrate-init`.

### GitHub Copilot

The plugin ships **read-only code-intelligence + cloud-read MCP tools** for VS Code Copilot. Slash commands, agents, hooks, and the orchestrator are **not** available in Copilot — Copilot Chat answers inline instead.

#### Step 1 — clone the plugin

```bash
git clone https://github.com/AbhijithMallya/aws-to-gcp.git
cd aws-to-gcp
```

#### Step 2 — copy MCP config into your project

```bash
cp .vscode/mcp.json /path/to/your-project/.vscode/mcp.json
cp .github/copilot-instructions.md /path/to/your-project/.github/copilot-instructions.md
```

(If the target repo already has a `.vscode/mcp.json` or `.github/copilot-instructions.md`, merge the `mcpServers` / instruction body instead of overwriting.)

#### Step 3 — install the prerequisites

```bash
# Required CLI binaries
brew install node@20          # or: apt-get install -y nodejs npm
brew install jq               # or: apt-get install -y jq
brew install awscli           # or: apt-get install -y awscli

# Code-intelligence + symbolic graph
pip install repowise          # https://repowise.dev/

# Qartez (ships qartez + qartez-guard + qartez-setup)
curl -sSfL https://qartez.dev/install | sh
```

For the GCP side, install the [Google Cloud SDK](https://cloud.google.com/sdk/docs/install) and authenticate:

```bash
gcloud auth login
# or, for non-interactive / CI:
gcloud auth application-default login
```

#### Step 4 — verify Copilot MCP wiring

In VS Code, open Copilot Chat and ask:

> "List the MCP servers available in this workspace."

You should see five: **repowise**, **qartez**, **aws-mcp**, **gcloud-mcp**, **storage-mcp**. If any are missing, check the VS Code Output panel → "MCP Servers" for errors.

#### Step 5 — verify Copilot reads the migration context

> "How should I migrate S3 to GCS in this codebase?"

Copilot should respond using the AWS ↔ GCP service mapping from the bundled `.github/copilot-instructions.md`.

### Verifying either install

```bash
/migrate-init
```

This runs the full pre-flight check: required binaries, MCP servers, cloud auth (AWS + GCP), hook scripts, plugin settings, and optional companion plugins. Auto-installs missing binaries via `scripts/install-deps.sh --auto`. Pass `--no-install` to opt out.

### Uninstall

```bash
# Claude Code — remove the cloned directory
rm -rf ~/.claude/plugins/aws-to-gcp

# GitHub Copilot — remove the MCP config + instructions
rm /path/to/your-project/.vscode/mcp.json
rm /path/to/your-project/.github/copilot-instructions.md
```

The plugin never modifies cloud state or your git history. Uninstall is fully reversible.

---

## Hooks

---

## Hooks

| Hook | Event | Purpose |
| --- | --- | --- |
| `hooks/check-lsp-and-mcp.sh` | `SessionStart` | Probes `pyright-langserver`, `repowise`, `qartez`, `uvx`, `npx`, `gcloud`, and best-effort MCP processes (`mcp-proxy-for-aws`, `gcloud-mcp`, `storage-mcp`, `repowise mcp`, `qartez`). Exits non-zero if any required binary is missing — the plugin refuses to silently degrade. |
| `hooks/check-cloud-auth.sh` | `SessionStart` | Probes AWS (`aws sts get-caller-identity` or `~/.aws/credentials`) + GCP (`gcloud config get-value account` + ADC token). Exits non-zero if either auth is missing. |
| `hooks/pretooluse-guard-passthrough.sh` | `PreToolUse` (matched on `Edit\|Write\|MultiEdit`) | Soft-warns if `qartez-guard` is absent (high-blast-radius edits ungated). Allows the edit either way. |
| `hooks/pretooluse-cloud-mutation-guard.sh` | `PreToolUse` (matched on the 9 storage-mcp mutating tools, `aws-mcp__call_aws`, `aws-mcp__run_script`, `gcloud-mcp__run_gcloud_command`) | The enforcement backstop for "this plugin never provisions GCP resources". Inspects `OperationName` on `call_aws`, denylist verbs on `run_gcloud_command`, blocks all 9 storage-mcp mutating tools unconditionally. |
| `hooks/pretooluse-pre-commit-guard.sh` | `PreToolUse` (matched on `Bash`) | Intercepts `git commit` / `git commit-tree`. Constructs the gate payload (`checklist_path`, `diff_summary`, `transcript`) and invokes `pre-commit-review-gate.sh`. This is the safety net for ad-hoc commits outside the `/migrate-apply` flow. |
| `hooks/pre-commit-review-gate.sh` | invoked by `pretooluse-pre-commit-guard.sh` (any `git commit`) and by `/migrate-apply` (the apply path) | The actual gate. Verifies every `migration-safety-checklist` item has `pass` in `checklist.json` AND the session transcript contains an explicit human `approve`/`yes`/`lgtm`/`approved`/`go ahead` AFTER the diff-summary message. Exits non-zero on any failure. See [Review gates](#review-gates). |
| `hooks/posttooluse-migration-log.sh` | `PostToolUse` (matched on `Edit\|Write\|MultiEdit`) | Appends one JSONL line per edit/write to `.claude/migration-log.jsonl`. Independent of git history — this is the audit trail. |
| `hooks/qartez-guard` *(ships with qartez, soft-warn if absent)* | `PreToolUse` (Edit / Write) | Blocks high-blast-radius files (top-N by PageRank in-coupled) unless explicitly overridden. Soft-warn when absent — migration proceeds but is ungated. |
| `hooks/pretooluse-cloud-mutation-guard.sh` | `PreToolUse` (matched on `mcp__plugin_aws-to-gcp-migrator_aws-mcp__call_aws` / `mcp__plugin_aws-to-gcp-migrator_aws-mcp__run_script` / `mcp__plugin_aws-to-gcp-migrator_gcloud-mcp__run_gcloud_command` / `mcp__plugin_aws-to-gcp-migrator_storage-mcp__{create_bucket,delete_bucket,update_bucket_labels,upload_object,write_object,update_object_metadata,copy_object,move_object,delete_object}`) | The enforcement backstop for "this plugin never provisions GCP resources." Blocks mutating AWS API operations, mutating `gcloud` subcommands, and any `storage-mcp` write tool. Humans run those separately. |
| `hooks/pretooluse-pre-commit-guard.sh` | `PreToolUse` (matched on `Bash`) | Intercepts every `git commit` and forces the pre-commit review gate. Blocks any commit unless the migration-safety checklist passes AND the transcript contains explicit human approval text after the diff summary. This is what actually makes the review-gate model binding — without it, an agent could `git commit` outside the review workflow. |

---

## Commands

| Command | Description |
| --- | --- |
| `/migrate-init` | Pre-flight check. Auto-installs missing required binaries (repowise, qartez, pyright-langserver, gcloud, etc.) via `scripts/install-deps.sh --auto`. Probes MCP servers, cloud auth (AWS + GCP), hook scripts, settings file, optional `aws-dev-toolkit` agents. Always safe to re-run. Pass `--no-install` to skip the auto-install step. |
| `/migrate-install-plugins [--auto] [--list] [<name>...]` | Discover and install companion Claude Code plugins from the official marketplace (`aws-dev-toolkit`, `code-modernization`, `aws-transform`, `caveman`, etc.). Idempotent. |
| `/migrate-scan [<repo>]` | Run the three-stage scan (inventory → cloud-verify → impact) and write `.claude/migration-scan-report.md`. Always safe to re-run. Read-only — no edits, no commits. |
| `/migrate-service <svc>` | Migrate a single AWS service (e.g. `s3`, `lambda`, `dynamodb`, `iam`, `sqs`, `sns`, `rds`, `vpc`) to its GCP equivalent. Produces code + IaC diffs, stops at the review gate. Does not commit. |
| `/migrate-apply` | The only command allowed past the review gate into a git commit. Re-runs verification, then commits. Does **not** provision GCP resources — humans run `terraform apply` separately. |
| `/migrate-verify` | Re-run the migration-safety checklist against staged or unstaged changes without committing. Read-only. |
| `/migrate-status` | Show current migration progress from `.claude/migration-log.jsonl` — which services are committed, pending, blocked. |

---

## Skills

| Skill | Description |
| --- | --- |
| `aws-gcp-service-mapping` | Pure reference table mapping AWS services to GCP equivalents (S3↔GCS, SQS/SNS↔Pub/Sub, Lambda↔Cloud Run/Cloud Functions, IAM↔Cloud IAM, DynamoDB↔Firestore/Bigtable, RDS↔Cloud SQL, etc.). Loaded by every migration agent to pick consistent mappings instead of inventing fresh ones. |
| `terraform-cdk-conversion` | Conversion patterns for Terraform `aws_*` → `google_*`, CloudFormation/CDK → Terraform (or CDKTF), and gotchas like state import. Loaded by `iac-migration-agent`. |
| `migration-safety-checklist` | Pre-commit checklist: label preservation (`confirmed-live` vs `static-only`), blast-radius budget, secret-leak scan, IaC validate, build/lint/test, no mutating cloud APIs. Loaded by `verification-agent` and the pre-commit gate. |
| `repowise-qartez-usage` | Tool-selection guidance for the codebase-intelligence layer. Loaded by `inventory-agent` and `impact-agent` to avoid duplicating selection logic in their reasoning. |

---

## Agents

Seven agents, each with a narrow scope and an explicit tool list:

| Agent | Cloud-MCP access | Mutating cloud perms | Description |
| --- | --- | --- | --- |
| `inventory-agent` | none | none | Always-first static pass. Walks the repo with repowise + qartez, groups findings by AWS service, labels each `static-only — pending live confirmation`. Read-only. |
| `cloud-verification-agent` | `aws-mcp` (read verbs only: `get-*`, `list-*`, `describe-*`, `head-*`) | none | Second step. Promotes `static-only` findings to `confirmed-live` (or downgrades them to `static-only — resource not found in account`) via read-only AWS API calls. |
| `impact-agent` | none | none | Third step. Estimates blast radius, coupling, effort, and risk per service from qartez's dependency map. Preserves labels. |
| `code-migration-agent` | none | none | Migrates Python/boto3/SDK code to `google-cloud-*` for the scoped service. Produces a diff (no commit), runs build/lint/test. |
| `iac-migration-agent` | none | none | Migrates Terraform/CDK/CloudFormation from `aws_*` to `google_*` for the scoped service. Produces a diff (no commit), runs `terraform validate` / `cdk synth`. |
| `verification-agent` | `aws-mcp` (read verbs only) | none | Runs the `migration-safety-checklist` against the proposed diffs. Read-only sanity check before the review gate and again before `/migrate-apply`. |
| `migration-orchestrator` | `aws-mcp` (read verbs only), `gcloud-mcp` (read verbs only), `storage-mcp` (read verbs only) | **NONE** | Top-level coordinator for `/migrate-service` and `/migrate-apply`. Dispatches subagents, enforces review gates, updates `.claude/migration-log.jsonl`. Has read-only cloud access to verify state mid-flow — but never provisions. |

**None of these agents get mutating cloud permissions.** Every cloud MCP tool call is restricted to read verbs at the agent-prompt level, and the `cloud-mutation-guard` hook is the backstop.

---

## Cross-plugin integrations

This plugin can optionally delegate specific subtasks to agents in the `aws-dev-toolkit` plugin (a separate Claude Code plugin). These integrations are **soft enhancements**, not hard dependencies. The plugin works standalone using its own MCP tools (`mcp__plugin_aws-to-gcp-migrator_aws-mcp__call_aws`, etc.). When `aws-dev-toolkit` is also installed, the relevant agents optionally delegate specific subtasks to its specialized agents — but if that plugin is absent, the agents silently fall back to direct MCP calls.

| Caller in this plugin | Cross-plugin agent | Plugin required | Purpose | Soft/required |
| --- | --- | --- | --- | --- |
| `cloud-verification-agent` | `aws-dev-toolkit:aws-explorer` | `aws-dev-toolkit` | Read-only AWS environment discovery — provides a pre-built inventory baseline that the verification agent uses to decide which `call_aws` reads to make. | Soft (works without) |
| `iac-migration-agent` | `aws-dev-toolkit:iac-reviewer` | `aws-dev-toolkit` | Reviews proposed IaC diffs for correctness, security, best-practice. Findings feed into the review gate as advisory input. | Soft (works without) |

Install with `claude --plugin-dir /path/to/aws-dev-toolkit` (or via the official marketplace). To disable the delegation entirely, edit the agent's body text.

---

## Review gates

Every substantive change requires an explicit human **approve** / **yes** / **lgtm** typed in the conversation after the diff summary. This is enforced by `hooks/pre-commit-review-gate.sh` and is the safest default.

Flow:

1. `/migrate-service <svc>` produces code + IaC diffs and stops.
2. You review the diffs in the conversation. You type `approve` (or `yes` / `lgtm`) explicitly.
3. `/migrate-apply` runs `scripts/pre-commit-review-gate.sh`, re-runs the `migration-safety-checklist`, then commits.
4. **Humans run `terraform apply` / `gcloud` provisioning separately.** The plugin never does this.

If your team's culture differs — for example, you want a fully autonomous batch for trivial renames — adjust the gate by editing `hooks/pre-commit-review-gate.sh`. Do not disable it silently.

---

## Pyright-first rule

The plugin follows a strict symbol-resolution order for Python:

1. **Pyright LSP** (`pyright-langserver`) — mandatory first resort. Authoritative for symbol definitions, imports, type info, cross-module references.
2. **Qartez / Repowise** — used only when Pyright is insufficient (e.g. dynamic `importlib`, `__getattr__` shims, runtime-built call sites). They are static code-graph tools and approximate — never as authoritative as Pyright for Python.
3. **WebSearch** — last resort. **Always disclose** when used: the answer is labeled `web-search-derived` so the user knows the source.

If `pyright-langserver` is missing, the `SessionStart` hook exits non-zero and `/migrate-*` commands refuse to proceed. This is intentional — the plugin does not silently degrade to less-accurate tools.

---

## Honest constraints

- **Static analysis is not live state.** Static findings are labeled `static-only` until `cloud-verification-agent` promotes them via a successful AWS read API call.
- **Every cloud finding is labeled** either `confirmed-live` (AWS API returned a real, current resource) or `static-only — pending live confirmation` (default), or `static-only — resource not found in account` (AWS API returned `NoSuch*` / `AccessDenied` / 404 — itself signal: dead IaC, wrong account, or already-migrated).
- **If a cloud MCP call fails** (network, auth, MCP transport), the finding is labeled `static, unverified — confirmed live via AWS MCP: no`. The user must retry. The plugin never fabricates a live confirmation from static analysis alone.

---

## Out of scope

This plugin **will not**:

- Run `terraform apply` (or any `*-apply` / `deploy` / `up`).
- Mutate GCP or AWS state via MCPs. All cloud calls are restricted to read verbs at the agent level; `cloud-mutation-guard` is the backstop.
- Run `gcloud create` / `gcloud update` / `gcloud delete` (or any verb that changes state).
- Promote a `static-only` finding to `confirmed-live` without a successful AWS read API call.
- Commit code or IaC without the user typing `approve` / `yes` / `lgtm` in the conversation.
- Migrate multiple AWS services in a single `/migrate-service` invocation. One service per run.

Those actions are human responsibilities, taken after the plugin's diffs are approved.

---

## Dry run / verification

To test the plugin before going live against a real migration target:

1. Pick a fixture repo with known AWS usage (a sample app, an internal tool, an old project).
2. From the fixture repo root, run:

   ```bash
   /migrate-scan
   ```

3. Inspect `.claude/migration-scan-report.md`. For every finding, confirm the label:
   - `confirmed-live` — should match what you know is actually in your AWS account.
   - `static-only — pending live confirmation` — expected for any code reference without a live resource (tests, fixtures, dead IaC).
   - `static-only — resource not found in account` — expected for already-deleted buckets, wrong-account ARNs, etc.

4. Run `/migrate-service s3` (or any low-risk service). Review the diff. Type `lgtm`. Run `/migrate-verify` to re-run the safety checklist.
5. Only then run `/migrate-apply`.

If labels look wrong, do not proceed — fix the inventory step first.

---

## Contributing

- **Adding a new skill.** Drop a `SKILL.md` (and optional `references/`) under `skills/<skill-name>/`. Update the **Skills** table in this README.
- **Adding a new agent.** Drop `<agent-name>.md` under `agents/`. Constrain its tool list explicitly. Never grant mutating cloud tools. Update the **Agents** table.
- **Adding a new GCP MCP server.** Add it to `.mcp.json` only after `/migrate-scan` inventory flags the corresponding need (Cloud Logging → `observability-mcp`, GKE → `gke-mcp`, etc.). Do not install by default. Update **Prerequisites → Optional GCP MCP servers**.
- **Adjusting the review gate.** Edit `hooks/pre-commit-review-gate.sh`. Do not disable it without team-wide agreement.

Keep changes minimal and aligned with the spec. The plugin's value is in being conservative: every change is reviewable, every label is honest, every cloud call is read-only.

---

## Configuration

The plugin reads per-project settings from `.claude/aws-to-gcp-migrator.local.md` in the target repo. The file is optional — defaults are used when missing.

Create the file from the shipped template:

```bash
cp /path/to/aws-to-gcp-migrator/.claude/aws-to-gcp-migrator.local.md.example \
   .claude/aws-to-gcp-migrator.local.md
```

Add `.claude/*.local.md` to your target repo's `.gitignore`.

### Settings reference

| Field | Type | Default | Description |
|---|---|---|---|
| `enabled` | bool | `true` | Master switch. `false` short-circuits every command with "plugin disabled". |
| `mode` | enum | `single-service` | One of `single-service` / `multi-service` / `bulk`. Sets the orchestrator's scope preset. |
| `blast_radius_budget` | int 1..500 | `25` | Hard ceiling on `qartez_impact` files per step. Steps above this are split and the plan re-emitted. |
| `cloud_provider_pair` | enum | `aws-to-gcp` | Migration direction. Reserved for future paths. |
| `mutation_guard` | enum | `block-all` | `block-all` (every mutation hard-blocked) or `soft-warn` (warn + allow — sandbox only). |
| `review_gate_strictness` | enum | `strict` | `strict` (checklist + human approval) or `minimal` (checklist only — CI batch). |
| `dry_run` | bool | `false` | If true, every command produces diffs and reports but never writes `.claude/migration-*.jsonl` and never commits. |
| `auto_approve` | bool | `false` | If true, implicit approval after the agent's diff summary (no human prompt). Off by default. |
| `aws_dev_toolkit_integration` | enum | `optional` | `required` / `optional` / `disabled`. Controls soft-dep delegation. |
| `optional_mcp_servers.<name>` | enum | `auto` | Per-server: `auto` / `required` / `disabled`. |
| `denied_services` | list | `[]` | AWS service names the plugin refuses to migrate even if invoked. |
| `quota_check` | enum | `check` | `check` / `skip`. |
| `log_level` | enum | `jsonl` | `jsonl` / `none`. |
| `telemetry` | bool | `false` | Reserved. |

Settings are read by `scripts/read-settings.sh` and surfaced via `/migrate-init` Check 11. **Restart Claude Code after editing** the settings file — hooks cannot hot-swap.

---

## Cross-tool support

The plugin ships support for both **Claude Code** and **GitHub Copilot** (Chat + VS Code agent mode), with different surface area.

| Plugin surface | Claude Code | GitHub Copilot |
|---|---|---|
| MCP servers (`repowise`, `qartez`, `aws-mcp`, `gcloud-mcp`, `storage-mcp`) | ✅ via `.mcp.json` | ✅ via `.vscode/mcp.json` |
| Skills (4 reference docs) | ✅ via the Skill tool | ⚠️ inlined into `.github/copilot-instructions.md` |
| 7 specialist agents (inventory, cloud-verification, impact, code-migration, iac-migration, verification, orchestrator) | ✅ | ❌ — reason inline as Copilot Chat |
| 7 slash commands (`/migrate-init`, `/migrate-install-plugins`, `/migrate-scan`, `/migrate-service`, `/migrate-apply`, `/migrate-verify`, `/migrate-status`) | ✅ | ❌ — invoke MCP tools directly |
| Pre-commit / mutation-guard hooks | ✅ | ❌ — Copilot has no PreToolUse hook system |
| Per-project settings (`.claude/aws-to-gcp-migrator.local.md`) | ✅ via `scripts/read-settings.sh` | ⚠️ read raw YAML; no native integration |
| Multi-service orchestration with re-plan | ✅ via `migration-orchestrator-agent` | ❌ — do inline reasoning |

**For Copilot users:** install the plugin locally, copy `.vscode/mcp.json` and `.github/copilot-instructions.md` into your repo root. Copilot Chat will pick up the migration context, the MCP servers will provide live code intelligence + cloud reads, and the review-gate model still applies (type `approve` in the chat to confirm). Multi-service orchestration requires Claude Code or a human-run pipeline.

---

## License

MIT.