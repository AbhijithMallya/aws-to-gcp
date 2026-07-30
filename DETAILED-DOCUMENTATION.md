# aws-to-gcp-migrator — Detailed Documentation

This document is the canonical reference for every component of the `aws-to-gcp-migrator` plugin. It is intended for both humans and AI agents that need to extend, debug, or operate the plugin.

For the user-facing README, see [README.md](./README.md). For the glossary and open questions, see [`/CONTEXT.md`](../CONTEXT.md).

---

## 1. Purpose and scope

A semi-autonomous **AWS → GCP codebase migrator** for Claude Code. The plugin walks a target repository, identifies every AWS touchpoint, verifies which of those touchpoints map to real, currently-existing AWS resources, scores blast radius and risk per file, proposes code and IaC rewrites, and gates every change behind an explicit human approval before it is staged or committed.

**Hard guarantees (non-negotiable):**

1. The plugin **never** mutates AWS or GCP cloud state. Provisioning is a human action performed outside Claude Code.
2. The plugin **never** commits code or IaC without the user typing an explicit `approve` / `yes` / `lgtm` after the diff summary.
3. The plugin **never** promotes a static-only finding to `confirmed-live` without a successful AWS read API call.
4. The plugin **never** runs `terraform apply` or any deploy verb.
5. **One AWS service per `/migrate-service` invocation.** Multi-service migration is sequenced across multiple invocations by the orchestrator.

---

## 2. Layered architecture

```
┌──────────────────────────────────────────────────────────────────────┐
│ User                                                                │
│   /migrate-init, /migrate-scan, /migrate-service, /migrate-apply,  │
│   /migrate-verify, /migrate-status                                  │
└──────────────────────────────────────────────────────────────────────┘
                                │
                                ▼
┌──────────────────────────────────────────────────────────────────────┐
│ Orchestration layer                                                 │
│   migration-orchestrator-agent  (read-only cloud, dispatches agents) │
│   6 slash commands                                                 │
└──────────────────────────────────────────────────────────────────────┘
                                │
                                ▼
┌──────────────────────────────────────────────────────────────────────┐
│ Specialist agents (7)                                               │
│   inventory-agent          (static walker, no cloud)                │
│   cloud-verification-agent (read-only AWS MCP)                      │
│   impact-agent             (blast-radius, risk)                     │
│   code-migration-agent     (SDK rewrites, Pyright-first)            │
│   iac-migration-agent      (Terraform/CDK conversion)               │
│   verification-agent       (post-edit safety run)                   │
│   migration-orchestrator-agent  (dynamic-workflow planner)          │
└──────────────────────────────────────────────────────────────────────┘
                                │
                                ▼
┌──────────────────────────────────────────────────────────────────────┐
│ Skills (4 — reference data, loaded by agents)                       │
│   aws-gcp-service-mapping, terraform-cdk-conversion,                │
│   migration-safety-checklist, repowise-qartez-usage                 │
└──────────────────────────────────────────────────────────────────────┘
                                │
                                ▼
┌──────────────────────────────────────────────────────────────────────┐
│ Tool layer                                                          │
│   Repowise (Python-graph)  •  Qartez (Rust semantic code graph)    │
│   Pyright LSP (Python symbol resolution, mandatory)                 │
│   aws-mcp (AWS APIs)  •  gcloud-mcp (GCP APIs)                     │
│   storage-mcp (GCS bucket/object)                                   │
└──────────────────────────────────────────────────────────────────────┘
                                │
                                ▼
┌──────────────────────────────────────────────────────────────────────┐
│ Cloud credentials                                                   │
│   ~/.aws/credentials (or AWS_PROFILE / AWS env)                     │
│   gcloud auth + ADC                                                 │
└──────────────────────────────────────────────────────────────────────┘
```

---

## 3. MCP servers (`.mcp.json`)

Five MCP servers are wired at plugin load time. All five are required for full functionality; `aws-dev-toolkit` (separate plugin) is optional.

| Server | Command | Tools | Read-only scope |
|---|---|---|---|
| `repowise` | `repowise mcp` | `get_overview`, `get_answer`, `get_context`, `get_symbol`, `search_codebase`, `get_risk`, `get_why`, `get_dead_code`, `get_health` | n/a (pure static) |
| `qartez` | `qartez` (stdio) | `qartez_map`, `qartez_deps`, `qartez_impact`, `qartez_cochange`, `qartez_boundaries`, `qartez_test_gaps`, `qartez_find`, `qartez_outline`, `qartez_read`, `qartez_replace_symbol` (apply), `qartez_rename` (apply), `qartez_move` (apply), `qartez_hotspots`, `qartez_clone` | n/a (pure static, but ships `qartez-guard` PreToolUse hook) |
| `aws-mcp` | `uvx mcp-proxy-for-aws==1.6.0 https://aws-mcp.us-east-1.api.aws/mcp --metadata AWS_REGION=us-west-2` | `call_aws` (15k+ AWS APIs), `search_documentation`, `read_documentation`, `run_script` (sandboxed Python) | Plugin uses **read verbs only** (`get-*`, `list-*`, `describe-*`, `head-*`); mutation guarded by hook |
| `gcloud-mcp` | `npx -y @google-cloud/gcloud-mcp` | `run_gcloud_command` | Plugin uses **read-only gcloud subcommands**; mutating subcommands denied by hook |
| `storage-mcp` | `npx -y @google-cloud/storage-mcp` | 21 tools total — see below | Plugin uses **read tools only**; 9 mutating tools blocked by hook |

### storage-mcp tool surface

The `storage-mcp` server exposes 21 tools. The plugin permits 12 read tools and blocks 9 mutating tools:

**Read (12):** `list_objects`, `read_object_metadata`, `read_object_content`, `download_object`, `list_buckets`, `get_bucket_metadata`, `get_bucket_location`, `view_iam_policy`, `check_iam_permissions`, `get_metadata_table_schema`, `execute_insights_query`, `list_insights_configs`.

**Mutating (9) — all blocked by `pretooluse-cloud-mutation-guard.sh`:** `create_bucket`, `delete_bucket`, `update_bucket_labels`, `upload_object`, `write_object`, `update_object_metadata`, `copy_object`, `move_object`, `delete_object`.

### Auth chain

- **AWS:** `aws-mcp` reads from the standard AWS credential chain — `~/.aws/credentials`, `AWS_PROFILE`, `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`/`AWS_SESSION_TOKEN` env, or `aws sso login` / `aws sts assume-role` output. The MCP Server endpoint is `us-east-1`; the `--metadata AWS_REGION=us-west-2` flag controls the default `call_aws` target region — change per your account.
- **GCP:** `gcloud-mcp` and `storage-mcp` execute under the active `gcloud auth` identity. Use `gcloud auth login` (interactive) or `gcloud auth application-default login` (CI). Service-account impersonation via `gcloud config set auth/impersonate_service_account <sa>@<project>.iam.gserviceaccount.com`.

---

## 4. Skills (4)

Skills are **reference data**, not autonomous workflows. Agents load them via the `Skill` tool when they need authoritative content; skills never call MCP tools themselves.

### 4.1 `aws-gcp-service-mapping`
- **Purpose:** Reference table mapping AWS services to GCP equivalents. Loaded by every migration agent so all decisions reference the same mappings.
- **Master mapping (9 entries):** S3 ↔ GCS, SQS ↔ Pub/Sub, SNS ↔ Pub/Sub, Lambda ↔ Cloud Run (primary) / Cloud Functions, DynamoDB ↔ Firestore (document) / Bigtable (wide-column), RDS ↔ Cloud SQL / AlloyDB, IAM ↔ Cloud IAM (structurally different — never 1:1), VPC ↔ Google VPC, CloudFormation/CDK ↔ Terraform / CDKTF.
- **Hard rules:** never claim IAM is 1:1; pick Firestore vs Bigtable by access pattern; default to Cloud Run over Cloud Functions; always surface eventual-consistency differences.
- **Reference files (9):** `references/s3-gcs.md`, `references/sqs-pubsub.md`, `references/sns-pubsub.md`, `references/lambda-cloudrun-cloudfunctions.md`, `references/dynamodb-firestore-bigtable.md`, `references/rds-cloudsql.md`, `references/iam-cloud-iam.md`, `references/vpc-vpc.md`, `references/cloudformation-cdk-terraform.md`.

### 4.2 `terraform-cdk-conversion`
- **Purpose:** Mechanical conversion patterns for Terraform AWS provider → Terraform Google provider, plus CDK-to-Terraform and CDKTF-vs-native-HCL decisions.
- **Master mapping (10 resources):** `aws_s3_bucket` → `google_storage_bucket`, `aws_iam_role` → `google_service_account` + `google_project_iam_*`, `aws_lambda_function` → `google_cloud_run_service` / `google_cloudfunctions_function`, `aws_dynamodb_table` → `google_firestore_*`, `aws_rds_instance` → `google_sql_database_instance`, `aws_sqs_queue` → `google_pubsub_topic` + `google_pubsub_subscription`, `aws_sns_topic` → `google_pubsub_topic`, `aws_vpc` → `google_compute_network`, `aws_subnet` → `google_compute_subnetwork`, `aws_security_group` → `google_compute_firewall`.
- **Hard rules:** never hand-edit `.tfstate`; never `terraform apply` against existing cloud without `terraform import` first; ARNs are gone (replace with `serviceAccount:` or `https://...`); `tags = {...}` → `labels = {...}`; IAM JSON → Cloud IAM v3 binding (no `Effect: Deny`).
- **State migration phase:** verify GCP resource exists → `terraform state rm` any stale AWS-side record → `terraform import` the existing GCP resource → `terraform plan` must show "no changes".
- **Reference files (10):** `references/s3-bucket.md`, `references/iam-role.md`, `references/lambda-function.md`, `references/dynamodb-table.md`, `references/rds-instance.md`, `references/sqs-queue.md`, `references/sns-topic.md`, `references/vpc.md`, `references/subnet.md`, `references/security-group.md`.

### 4.3 `migration-safety-checklist`
- **Purpose:** Final review gate applied before every pre-commit edit, `terraform plan`, or destructive migration step.
- **Master checklist (10 items):**
  1. **Qartez blast radius** — `qartez_impact` called and acknowledged.
  2. **Repowise risk** — `get_risk` called; HIGH risk requires human ack.
  3. **Tests** — `qartez_test_gaps` shows ≥1 linked test (or repo grep finds one).
  4. **Architectural decision** — `get_why` called; contradiction surfaced and acknowledged.
  5. **Cloud-side target live-confirmed** — `gcloud storage buckets describe` / `gcloud pubsub topics describe` / `gcloud sql instances describe` / `gcloud run services describe` etc.
  6. **Human approval** — explicit `approve|approved|yes|y|lgtm|ship it|go ahead` in transcript AFTER the diff summary.
  7. **No hand-edited `.tfstate`** — `git status` clean for `*.tfstate*`.
  8. **No CDN/DNS flip in same change** — `git diff --name-only` checked.
  9. **Idempotency** — `terraform plan -detailed-exitcode` shows no duplicate creates.
  10. **Quota/limit** — `gcloud compute project-info describe` checked.
- **Skip rules:** each item has documented skip conditions (e.g. brand-new files, pure-doc changes).
- **Failure recovery:** stop, log failed item, surface to user, recommend fix, wait for acknowledgement.

### 4.4 `repowise-qartez-usage`
- **Purpose:** Tool-selection guidance to prevent wasted calls between Repowise and Qartez.
- **Rule:** Repowise = research questions ("why", "what does this do"); Qartez = refactor questions + safety ("what will this break", apply-capable refactors).
- **Decision tree:** answer-is-an-edit → Qartez; needs real-time blast radius → Qartez; needs design history / docs → Repowise.
- **Strict Python symbol resolution order (plugin spec §2):** Pyright LSP → Qartez / Repowise → WebSearch (must disclose).

---

## 5. Agents (7)

Each agent has an explicit `tools:` allowlist in its frontmatter and a set of hard rules in its body. No agent is granted cloud-write tools.

### 5.1 `inventory-agent` (color: blue, model: sonnet)
- **Role:** Always-first static pass. Walks the repo with Repowise + Qartez, groups findings by AWS service, labels each `static-only — pending live confirmation` (default) or `confirmed-live` (only with direct static evidence).
- **Tools:** Repowise (`get_overview`, `get_answer`, `get_context`, `get_symbol`, `search_codebase`, `get_health`) + Qartez (`qartez_map`, `qartez_deps`, `qartez_find`, `qartez_outline`, `qartez_read`, `qartez_test_gaps`). **No** `Edit`, `Write`, `Bash`, or cloud MCPs.
- **Output:** `.claude/migration-scan-report.md` first section, structured per AWS service.
- **Hard rules:** read-only; never call cloud MCP; never promote `static-only` to `confirmed-live`; do not classify by GCP target (that's the service-mapping skill's job).

### 5.2 `cloud-verification-agent` (color: yellow, model: sonnet)
- **Role:** Second step. Promotes `static-only` findings to one of three labels via read-only AWS MCP calls.
- **Tools:** `aws-mcp__call_aws`, `aws-mcp__search_documentation`, `aws-mcp__read_documentation`, `aws-mcp__run_script`, `Agent`.
- **Label transitions:**
  - API returned real resource → `confirmed-live`
  - API returned `NoSuch*` / 404 / `AccessDenied` → `static-only — resource not found in account`
  - API call itself failed (network, auth, transport) → `static, unverified — confirmed live via AWS MCP: no`
- **Soft cross-plugin delegation:** optionally dispatches `aws-dev-toolkit:aws-explorer` for bulk enumeration. **Mandatory fallback disclosure** when aws-dev-toolkit is absent.
- **Hard rules:** only read verbs on `call_aws`; never block verification step on aws-dev-toolkit presence; never invent API shapes (call `search_documentation` first).

### 5.3 `impact-agent` (color: green, model: sonnet)
- **Role:** Third step. Per-file impact dossier: blast radius, risk, coupling, test coverage, dead-code status.
- **Tools:** Repowise (`get_overview`, `get_context`, `get_risk`, `get_why`, `get_dead_code`, `get_health`) + Qartez (`qartez_impact`, `qartez_cochange`, `qartez_boundaries`, `qartez_test_gaps`). **No** `Edit`, `Write`, cloud MCPs.
- **Composite priority score:** `blast-radius * 0.4 + risk * 0.3 + (live-touches ? +0.2 : 0) + (test-gap ? +0.1 : 0)` normalized 0..1.
- **Output:** per-file dossier in priority-score descending order; `## Coupled clusters` section at end.
- **Hard rules:** read-only; do not propose edits; `confirmed-live` weighted +0.3, `static-only` weighted 0.0 (caps applied by impact-agent itself per policy).

### 5.4 `code-migration-agent` (color: blue, model: sonnet)
- **Role:** Apply code edits — SDK rewrites, handler refactors, client-constructor swaps. Touches Python/JS/TS/Go/Java SDK calls; **never** `.tf` / CDK / CloudFormation.
- **Tools:** Repowise + Qartez (read + apply), AWS/GCP/storage MCPs (read-only).
- **Pyright-first rule (verbatim, non-negotiable):** for every Python signature/type touched, call Pyright LSP first; fall back to Qartez, then Repowise; only WebSearch if all three are empty, and disclose.
- **Apply tools are preview-first:** `qartez_replace_symbol` / `qartez_rename` / `qartez_move` always called with `preview=true` first; `apply=true` only after explicit approval.
- **Hard rules:** file scope strict (no IaC); cloud MCPs read-only; one cluster per invocation; `qartez-guard` is a real gate.

### 5.5 `iac-migration-agent` (color: yellow, model: sonnet)
- **Role:** Apply IaC edits — Terraform `aws_*` → `google_*`, CDK / CloudFormation / Serverless Framework rewrites.
- **Tools:** Repowise + Qartez + AWS/GCP/storage MCPs + `Bash` (for `terraform validate` / `terraform plan` / `terraform fmt -check` / `cdk synth` / `tflint`).
- **Bash scope:** `terraform validate`, `terraform plan`, `terraform fmt -check`, `terraform fmt -diff`, `terraform providers`, `terraform version`, `terraform init -backend=false`. **Never** `apply`, `destroy`, `import`, `state *`.
- **Soft cross-plugin delegation:** optionally dispatches `aws-dev-toolkit:iac-reviewer`. **Mandatory fallback disclosure** when aws-dev-toolkit is absent.
- **Hard rules:** no `terraform apply`; no `gcloud ... create/update/delete`; preview-first on Qartez apply tools; one module per invocation.

### 5.6 `verification-agent` (color: green, model: sonnet)
- **Role:** Post-edit verification. Runs the repo's test/build/lint, re-runs `qartez_test_gaps`, checks blast-radius vs budget.
- **Tools:** Repowise + Qartez + storage-mcp (read) + gcloud-mcp (read) + `Bash`.
- **Bash scope:** test/build/lint/discovery only (`pytest`, `npm test`, `go test`, `make test`, `npm run build`, `npm run lint`, `tflint`, `checkov -d infra/`, etc.). No `terraform apply`, no deploy verbs, no `git commit`, no `git push`.
- **Output:** single Markdown report with `## Verdict`: `pass` / `pass-with-warnings` / `fail`.
- **Hard rules:** Pyright-first on Python; no application-code edits (report failures, don't fix); skipped tests are findings (not green checks).

### 5.7 `migration-orchestrator-agent` (color: blue, model: sonnet)
- **Role:** Dynamic-workflow engine for multi-service planning. Loads scan report, computes coupling clusters, emits `.claude/migration-plan.json`, waits for human approval, dispatches `code-migration-agent` / `iac-migration-agent` in dependency order, re-plans on collision.
- **Tools:** Repowise + Qartez + AWS/GCP/storage MCPs (read-only) + `Agent` + `Read` + `Write` (only for `.claude/migration-plan.json`) + `Bash`.
- **Cloud MCPs are read-only:** only read verbs on `call_aws`; only read-only `gcloud ...` subcommands; only read-only `storage-mcp` tools.
- **Hard rules:** write plan BEFORE touching code; human review gate before first dispatch; re-plan on collision (do not improvise); one plan per session (re-plan is local); use `Agent` tool, not direct edits.
- **Sole writer of `.claude/migration-log.jsonl`.** Six event types: `plan_emitted`, `plan_approved`, `step_dispatched`, `step_verified`, `replan`, `step_committed`. Append-only. `/migrate-apply` may append `step_committed` after the orchestrator's `step_verified`.

---

## 6. Commands (7)

| Command | Argument | Behavior |
|---|---|---|
| `/migrate-init` | none | Pre-flight: required binaries on PATH, MCP servers reachable, AWS + GCP auth live, hook scripts executable, plugin settings, optional aws-dev-toolkit cross-plugin agents present. Auto-installs missing binaries via `scripts/install-deps.sh --auto`. Pass `--no-install` to skip. |
| `/migrate-install-plugins` | `[--auto] [--list] [<name>...]` | Discover and install companion Claude Code plugins from the official marketplace (aws-dev-toolkit, code-modernization, aws-transform, caveman, etc.). Idempotent. |
| `/migrate-scan` | `[<repo>]` | Inventory → cloud-verify → impact. Writes `.claude/migration-scan-report.md`. Always safe to re-run. Read-only. |
| `/migrate-service <svc>` | AWS service name (e.g. `s3`, `lambda`, `dynamodb`) | One service per invocation. Code + IaC diffs, stops at review gate. Does not commit. |
| `/migrate-apply` | none | Only command allowed past the review gate to commit. Invokes `pre-commit-review-gate.sh` directly with a populated transcript, then re-runs verification, then commits. Does **not** provision GCP. |
| `/migrate-verify` | none | Run verification-agent standalone against current diff. Read-only. |
| `/migrate-status` | none | Read `.claude/migration-log.jsonl` + `.claude/migration-scan-report.md`, print progress summary. Read-only. |

---

## 7. Workflows (2)

### 7.1 `migration-orchestrator.md` (workflow design contract)
The orchestrator agent's **design contract**, not its body. Documents the dynamic-workflow reasoning: read scan report → cluster coupled files → weight `confirmed-live` higher → compute step ordering (no hand-coded topo sort) → flag `qartez_score > 0.7` as high-risk → write `.claude/migration-plan.json` → show to human → dispatch → re-plan on collision. Non-goals: no topo sort, no mutating cloud APIs, no bypassing the per-step review gate.

### 7.2 `migration-plan-schema.md` (plan schema source of truth)
JSON shape for `.claude/migration-plan.json`. Top-level: `schema-version` (int), `generated-at` (ISO8601), `coupling-clusters[]`, `steps[]`, `replan-log[]`. Step fields: `id`, `cluster-id`, `target-files[]`, `agent` (single name), `depends-on[]`, `blast-radius-budget` (int), `live-confirmation-status` (enum), `safety-checklist-items[]`, `estimated-priority-score` (0..1), `status` (`pending` → `in-progress` → `complete|blocked|re-plan`). ReplanEvent fields: `trigger-step-id`, `reason`, `invalidated-steps[]`, `timestamp`.

---

## 8. Hooks (7 scripts + `hooks.json`)

### 8.1 `hooks.json` (manifest)
- **SessionStart** (matcher `""`):
  - `check-lsp-and-mcp.sh` (timeout 30s)
  - `check-cloud-auth.sh` (timeout 60s)
- **PreToolUse**:
  - matcher `Edit|Write|MultiEdit` → `pretooluse-guard-passthrough.sh` (timeout 10s)
  - matcher `mcp__plugin_aws-to-gcp-migrator_aws-mcp__call_aws | mcp__plugin_aws-to-gcp-migrator_aws-mcp__run_script | mcp__plugin_aws-to-gcp-migrator_gcloud-mcp__run_gcloud_command | mcp__plugin_aws-to-gcp-migrator_storage-mcp__create_bucket | mcp__plugin_aws-to-gcp-migrator_storage-mcp__delete_bucket | mcp__plugin_aws-to-gcp-migrator_storage-mcp__update_bucket_labels | mcp__plugin_aws-to-gcp-migrator_storage-mcp__upload_object | mcp__plugin_aws-to-gcp-migrator_storage-mcp__write_object | mcp__plugin_aws-to-gcp-migrator_storage-mcp__update_object_metadata | mcp__plugin_aws-to-gcp-migrator_storage-mcp__copy_object | mcp__plugin_aws-to-gcp-migrator_storage-mcp__move_object | mcp__plugin_aws-to-gcp-migrator_storage-mcp__delete_object` → `pretooluse-cloud-mutation-guard.sh` (timeout 10s)
  - matcher `Bash` → `pretooluse-pre-commit-guard.sh` (timeout 10s)
- **PostToolUse**:
  - matcher `Edit|Write|MultiEdit` → `posttooluse-migration-log.sh` (timeout 10s)

### 8.2 `check-lsp-and-mcp.sh` — SessionStart environment probe
Required binaries: `pyright-langserver`, `repowise`, `qartez`, `uvx`, `npx`, `gcloud`. Best-effort MCP processes: `mcp-proxy-for-aws`, `gcloud-mcp`, `storage-mcp`, `repowise mcp`, `qartez`. Emits structured checklist to stdout, exits non-zero (code 2) if any required item is missing.

### 8.3 `check-cloud-auth.sh` — SessionStart live-auth probe
AWS: `aws sts get-caller-identity` (preferred) or `~/.aws/credentials` non-empty fallback. GCP: `gcloud config get-value account` AND non-empty `gcloud auth application-default print-access-token`. Exits non-zero (code 3) if either cloud's auth fails.

### 8.4 `pretooluse-guard-passthrough.sh` — Edit/Write/MultiEdit delegation
Consumes stdin (PreToolUse JSON), checks for `qartez-guard` on PATH. If present: silent exit 0 (host has already wired qartez-guard). If absent: soft-warn to stderr and **allow** the edit. The plugin does not hard-fail when qartez-guard is missing.

### 8.5 `pretooluse-cloud-mutation-guard.sh` — mutation blocker
Reads PreToolUse JSON payload, extracts `tool_name`. Three branches:
1. **storage-mcp mutating tools (9):** unconditional block with `block()` message.
2. **aws-mcp `call_aws`:** extracts `OperationName`, blocks if it starts with `Create*|Update*|Delete*|Put*|Terminate*|Run*` (defense-in-depth).
3. **gcloud-mcp `run_gcloud_command`:** extracts `command` string, case-insensitive match against deny-list verbs: `create`, `update`, `delete`, `deploy`, `apply`, `set`, `add`, `remove`, `rm`, `destroy`.

Default: allow. Exit code 2 on block. The hook never silently allows mutations.

### 8.6 `pretooluse-pre-commit-guard.sh` — `git commit` interceptor
Reads PreToolUse JSON, extracts `command` field. If `command` matches `git commit` / `git commit-tree`: builds minimal payload (checklist_path = `.claude/migration-checklist.json`, diff_summary_anchor = `MIGRATION DIFF SUMMARY`, transcript = empty), invokes `pre-commit-review-gate.sh` with that payload, propagates its exit code. If `pre-commit-review-gate.sh` is missing: fail closed (exit 2). All other Bash: exit 0.

### 8.7 `pre-commit-review-gate.sh` — actual gate logic (called by 8.6 and by `/migrate-apply`)
Reads stdin JSON with `checklist_path`, `diff_summary`, `transcript`. Two checks:
- **(a) Checklist pass:** parses `.claude/migration-checklist.json` as `{item-name: "pass"|"fail"}`. Discovers canonical item names from `skills/migration-safety-checklist/SKILL.md` (lines matching `- [ ]` / `- [x]`). Every canonical item must have status `pass` in checklist.json. Fail if missing or `fail`.
- **(b) Human approval AFTER diff summary:** uses awk to scan transcript line-by-line. After the first line containing `diff_summary`, looks for an approval line matching `/^(approve|yes|lgtm|approved|go ahead)$/i` (trimmed, case-insensitive). Fail if anchor not found, or no approval after.

Exits 0 on pass. Exits 4 on either failure (with explicit remediation in stderr).

### 8.8 `posttooluse-migration-log.sh` — edit/write audit trail
Reads PostToolUse JSON, extracts `tool_name`, `file_path`, `session_id`, optional `agent` (env `AWS_GCP_AGENT` or payload field). Appends one JSONL line per edit/write to `.claude/migration-log.jsonl`: `{"ts":"<iso>","tool":"...","file":"...","agent":"...","session":"..."}`. Resolves log path via `scripts/migration-log-path.sh`. Creates `.claude/` if missing. Never truncates, never crashes the host.

---

## 9. State files (lifecycle, ownership)

All state files live in `.claude/` of the target repository. The plugin never writes outside the target repo except via hook-installed log paths.

| File | Owner | Writer | Lifecycle |
|---|---|---|---|
| `.claude/migration-scan-report.md` | inventory-agent + cloud-verification-agent + impact-agent via `/migrate-scan` | `/migrate-scan` (orchestrator); preserves prior report as `.bak` | Created on first scan, overwritten on re-run with `.bak` of prior |
| `.claude/migration-plan.json` | migration-orchestrator-agent | Orchestrator (initial + re-plan); `/migrate-apply` does not write | Created when orchestrator emits plan; updated on re-plan |
| `.claude/migration-checklist.json` | verification-agent | Verification-agent (per step) and orchestrator (before apply) | Created during verification; updated per item |
| `.claude/migration-log.jsonl` | migration-orchestrator-agent (sole writer) + `posttooluse-migration-log.sh` + `/migrate-apply` | Orchestrator appends plan_emitted / plan_approved / step_dispatched / step_verified / replan / step_committed; hook appends per-edit audit line; apply appends step_committed | Append-only, never truncated |

**Note:** `posttooluse-migration-log.sh` and `migration-orchestrator-agent` both write to `.claude/migration-log.jsonl` but in **different line shapes**. The hook writes per-edit audit lines (`{ts, tool, file, agent, session}`); the orchestrator writes orchestration events. `/migrate-status` filters by event semantics. This dual-writer design is intentional: the hook captures every edit regardless of which agent issued it; the orchestrator captures plan-level state transitions.

---

## 10. Security model

### 10.1 No-mutate guarantee (three layers)
1. **Agent prompt-level:** no agent has mutating cloud verbs or storage-mcp write tools in its `tools:` allowlist. `cloud-mutation-guard.sh` is a backstop, not the primary line.
2. **Hook-level:** `pretooluse-cloud-mutation-guard.sh` inspects `OperationName` on `call_aws`, subcommand verbs on `run_gcloud_command`, and tool name on storage-mcp mutating tools.
3. **MCP server-level:** `aws-mcp` and `gcloud-mcp` have internal deny-lists for known-dangerous operations. Defense-in-depth.

### 10.2 Pyright-first rule
For every Python signature/type touched, the resolution order is:
1. **Pyright LSP** (`pyright-langserver`) — type-aware, project-aware, authoritative.
2. **Qartez / Repowise** — code-graph fallback when Pyright returns nothing.
3. **WebSearch / WebFetch** — last resort, **always disclosed** in the agent's reply.

If `pyright-langserver` is missing, the SessionStart hook exits non-zero and `/migrate-*` commands refuse to proceed. The plugin does not silently degrade.

### 10.3 Review gate
Every substantive change requires:
- (a) every `migration-safety-checklist` item `pass` in `checklist.json`, AND
- (b) explicit human `approve` / `yes` / `lgtm` / `approved` / `go ahead` typed in the conversation AFTER the diff-summary message.

Enforced by `pre-commit-review-gate.sh`, dispatched by `pretooluse-pre-commit-guard.sh` for any `git commit`, and by `/migrate-apply` for the apply path. The gate is **fail-closed** — when in doubt, refuse.

### 10.4 Blast-radius budget
The orchestrator computes a `blast-radius-budget` per step from `impact-agent`'s dossier (files × qartez_score × co_change_partners). Steps exceeding the user's budget are split and the plan re-emitted. `qartez_score > 0.7` flags a step as `high-risk` requiring explicit human review.

### 10.5 Static-only discipline
Static findings are labeled `static-only — pending live confirmation` by default. Only `cloud-verification-agent` may promote a finding, and only after a successful AWS read API call. If the AWS API call fails for transport reasons, the label becomes `static, unverified — confirmed live via AWS MCP: no`. The plugin **never** fabricates a live confirmation from static analysis alone.

---

## 11. Cross-plugin integrations (soft)

Two agents optionally delegate to specialized agents in `aws-dev-toolkit`. The plugin works standalone; the integrations are enhancements.

| Caller | Target | Purpose |
|---|---|---|
| `cloud-verification-agent` | `aws-dev-toolkit:aws-explorer` | Pre-built read-only AWS environment enumeration as a starting baseline |
| `iac-migration-agent` | `aws-dev-toolkit:iac-reviewer` | Security / best-practice review of proposed IaC diff (advisory input to the review gate) |

**Mandatory fallback disclosure:** when the target agent is unavailable (plugin not installed, agent not registered, or dispatch error), the calling agent emits an explicit disclosure line in its report before proceeding. Never skip silently.

Detection: `/migrate-init` Check 9 looks for `~/.claude/plugins/cache/claude-plugins-official/aws-dev-toolkit/*/agents/aws-explorer.md` and `iac-reviewer.md`.

---

## 12. Extension points

Adding a new component:

- **New skill.** Drop `SKILL.md` (and optional `references/`) under `skills/<skill-name>/`. Reference from agents by name. Update README §Skills table.
- **New agent.** Drop `<agent-name>.md` under `agents/`. Constrain `tools:` allowlist explicitly — never grant mutating cloud tools. Update README §Agents table.
- **New GCP MCP server.** Add to `.mcp.json` only after `/migrate-scan` inventory flags the need. Update README §Optional GCP MCP servers. Add the server's read tools to the orchestrator's `tools:` allowlist; add its mutating tools to `hooks.json` PreToolUse cloud-mutation-guard matcher and `pretooluse-cloud-mutation-guard.sh` case statement.
- **New hook.** Add to `hooks/hooks.json` with correct matcher and timeout. Wire to the relevant agent/command flow. Document in README §Hooks.
- **Adjust the review gate.** Edit `hooks/pre-commit-review-gate.sh`. Do not disable it silently — get team-wide agreement.
- **New command.** Drop `<command-name>.md` under `commands/`. Declare `allowed-tools:` precisely. Update README §Commands table.

---

## 13. Out-of-scope guarantees

The plugin **will not**:
- Run `terraform apply` (or any `*-apply` / `deploy` / `up`).
- Mutate GCP or AWS state via MCPs. All cloud calls restricted to read verbs at the agent level; `cloud-mutation-guard` is the backstop.
- Run `gcloud create` / `gcloud update` / `gcloud delete` (or any verb that changes state).
- Promote a `static-only` finding to `confirmed-live` without a successful AWS read API call.
- Commit code or IaC without the user typing `approve` / `yes` / `lgtm` / `approved` / `go ahead` in the conversation AFTER the diff summary.
- Migrate multiple AWS services in a single `/migrate-service` invocation. One service per run.
- Silently fall back when aws-dev-toolkit is absent — fallback disclosure is mandatory.
- Edit application code or IaC from the orchestrator. Orchestrator has `Write` only for `.claude/migration-plan.json`.
- Run `git push`, `git commit` (except via `/migrate-apply` past the review gate), or any version-control mutation outside the documented flow.

---

## 14. Quick reference

| Need | Tool |
|---|---|
| Inventory a repo | `/migrate-scan` |
| Verify setup | `/migrate-init` |
| Migrate one service | `/migrate-service <svc>` |
| Apply reviewed changes | `/migrate-apply` (only past review gate) |
| Re-run verification | `/migrate-verify` |
| Show progress | `/migrate-status` |
| Map AWS → GCP service | `aws-gcp-service-mapping` skill |
| Convert Terraform / CDK | `terraform-cdk-conversion` skill |
| Pre-commit checklist | `migration-safety-checklist` skill |
| Pick Repowise vs Qartez | `repowise-qartez-usage` skill |
| Manual plan emission | `migration-orchestrator-agent` (via the Agent tool) |
| Python symbol lookup | Pyright LSP first, then Qartez / Repowise, then WebSearch (disclose) |