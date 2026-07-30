# GitHub Copilot Instructions — aws-to-gcp-migrator

This file teaches GitHub Copilot Chat the same context Claude Code gets from the plugin's `AGENTS.md` + skills + system prompts. Copilot has no equivalent for the plugin's agents, slash commands, hooks, or skill-loading mechanism — see the **Supported / unsupported matrix** at the bottom.

## What this plugin does

A semi-autonomous AWS → GCP codebase migrator. Inventory → live-cloud verify → blast-radius-aware plan → edit code + IaC → review-gate every change before commit. **Never** mutates cloud state. **Never** commits without explicit human approval typed in the conversation.

## Hard rules (apply to every Copilot suggestion)

1. **Never run `terraform apply`, `gcloud ... create/update/delete`, or any deploy verb.** Provisioning is a human action performed outside Copilot.
2. **Never write secrets, ARNs, or GCP service-account keys in suggestions.** Use placeholder names.
3. **Prefer GCP-native patterns over AWS-shaped ports.** Example: prefer Firestore data modeling over DynamoDB-shaped document schemas; prefer Cloud Run containers over Cloud Functions zip deployments unless the user explicitly asks for Functions.
4. **Use `confirmed-live` / `static-only` vocabulary** for any cloud-touching statement. Static analysis is not live state.
5. **Surface contradictions to ADRs / migration-safety-checklist items as warnings**, not silent overrides.

## Service mapping (quick reference)

| AWS | GCP (primary) | GCP (alternative) |
|---|---|---|
| S3 | Cloud Storage (GCS) | — |
| SQS | Pub/Sub topic + subscription | — |
| SNS | Pub/Sub topic + subscriptions | — |
| Lambda | Cloud Run (container) | Cloud Functions (zip) |
| DynamoDB | Firestore (document) | Bigtable (wide-column) |
| RDS | Cloud SQL | AlloyDB |
| IAM | Cloud IAM — structurally different, never 1:1 map | — |
| VPC | Google VPC | — |
| CloudFormation / CDK | Terraform | CDKTF |

When the AWS service is not in the table, say so explicitly. Do not invent a mapping. IAM is never 1:1 — recommend the explanation over the name swap.

## Terraform resource mapping

| AWS Terraform | Google Terraform |
|---|---|
| `aws_s3_bucket` | `google_storage_bucket` |
| `aws_iam_role` | `google_service_account` + `google_project_iam_custom_role` + `google_project_iam_member` |
| `aws_lambda_function` | `google_cloud_run_service` (preferred) or `google_cloudfunctions_function` |
| `aws_dynamodb_table` | `google_firestore_database` + `google_firestore_document` |
| `aws_rds_instance` | `google_sql_database_instance` |
| `aws_sqs_queue` | `google_pubsub_topic` + `google_pubsub_subscription` |
| `aws_sns_topic` | `google_pubsub_topic` |
| `aws_vpc` | `google_compute_network` |
| `aws_subnet` | `google_compute_subnetwork` |
| `aws_security_group` | `google_compute_firewall` |

Standard attribute renames: `tags` → `labels`; `arn` → `id` / `self_link`; `kms_key_id` → `kms_key_name`; `iam_role` (Lambda) → `service_account_email`. **Never** edit `.tfstate` by hand. Use `terraform state mv` / `terraform import`.

## Review gate

Before any code or IaC change is staged, the human must type one of: `approve` / `approved` / `yes` / `y` / `lgtm` / `ship it` / `go ahead` AFTER the diff summary appears in the conversation. Phrases like "looks good" or "ok" do **not** count — surface this and re-prompt.

## Style for Copilot suggestions

- Prefer `google-cloud-*` Python SDKs over raw REST. For each replacement, suggest `from google.cloud import <service>`.
- Suggest `gcloud` non-interactive subcommands only. Avoid anything that opens an interactive prompt.
- For IAM: prefer `roles/<service>.<role>` predefined roles over custom JSON policies unless the user explicitly asks.
- For Terraform: prefer `google_*_iam_member` (one binding per principal) over inline JSON policy data sources.
- For state migration: always suggest the four-step recipe (verify → `state rm` → `import` → `plan` must show "no changes").

## Quota / limit awareness

Flag quota differences proactively. GCS bucket creation rate, Pub/Sub publish rate, and Cloud SQL connection limits all differ from AWS equivalents. When a migration crosses into new quota territory (region, class, throughput), say so and suggest a quota check via `gcloud compute project-info describe --project=<project>`.

## Supported / unsupported matrix

| Plugin surface | Claude Code | GitHub Copilot |
|---|---|---|
| MCP servers (`repowise`, `qartez`, `aws-mcp`, `gcloud-mcp`, `storage-mcp`) | ✅ via `.mcp.json` | ✅ via `.vscode/mcp.json` |
| Skills (4) as invocable references | ✅ | ❌ — content inlined above |
| 7 specialist agents (inventory, cloud-verification, impact, code-migration, iac-migration, verification, orchestrator) | ✅ | ❌ — Copilot Chat answers inline |
| 6 slash commands (`/migrate-init`, `/migrate-scan`, etc.) | ✅ | ❌ — invoke MCP tools directly |
| Hooks (no-mutate guard, pre-commit gate, migration log) | ✅ | ❌ — Copilot has no PreToolUse hook system |
| Plugin settings (`.claude/aws-to-gcp-migrator.local.md`) | ✅ via `scripts/read-settings.sh` | ⚠️ Partial — read raw YAML; no Claude-Code-native integration |
| Multi-service orchestration with re-plan | ✅ via `migration-orchestrator-agent` | ❌ — Copilot has no agent dispatch; do inline reasoning |

**Practical recommendation for Copilot users:** use the MCP servers for code intelligence + live cloud reads; reason through the migration steps inline; apply edits via Copilot Edits; rely on the human review-gate model described above; defer multi-service orchestration to Claude Code or a human-run pipeline.

## Reference

- Detailed plugin docs: `aws-to-gcp-migrator/DETAILED-DOCUMENTATION.md`
- Settings template: `aws-to-gcp-migrator/.claude/aws-to-gcp-migrator.local.md.example`
- README: `aws-to-gcp-migrator/README.md`
- MCP mirror for VS Code: `aws-to-gcp-migrator/.vscode/mcp.json`