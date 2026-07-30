---
name: terraform-cdk-conversion
description: Use when converting Terraform AWS provider resources to Terraform Google provider resources, refactoring `aws_s3_bucket` / `aws_iam_role` / `aws_lambda_function` / `aws_dynamodb_table` / `aws_rds_instance` / `aws_sqs_queue` / `aws_sns_topic` / `aws_vpc` / `aws_subnet` / `aws_security_group` blocks to their Google analogues, or when running `terraform state mv` / `terraform import` during a cloud migration. Also use when the repo mixes CDK-for-Terraform (CDKTF) and native AWS CDK and you must choose between ports.
---

# Terraform AWS → Terraform Google Conversion

This skill covers the mechanical conversion: resource name → name, attribute renames, state migration, CDKTF vs native TF HCL.

## How to use this skill

1. Identify the resource type in question (`resource "aws_X_Y" "..."`).
2. Open the matching `references/<resource>.md` for the targeted mapping.
3. Apply attribute renames in order: identity → primary configs → IAM/policy → tags → outputs.
4. State migration is a separate phase — never edit `.tfstate` by hand.

## Master Terraform resource mapping

| AWS Terraform resource | Google Terraform resource | Reference file |
| --- | --- | --- |
| `aws_s3_bucket` | `google_storage_bucket` | `references/s3-bucket.md` |
| `aws_iam_role` | `google_service_account` + `google_project_iam_custom_role` + `google_project_iam_member` | `references/iam-role.md` |
| `aws_lambda_function` | `google_cloud_run_service` (preferred) or `google_cloudfunctions_function` | `references/lambda-function.md` |
| `aws_dynamodb_table` | `google_firestore_database` + `google_firestore_document` (per collection) | `references/dynamodb-table.md` |
| `aws_rds_instance` | `google_sql_database_instance` | `references/rds-instance.md` |
| `aws_sqs_queue` | `google_pubsub_topic` + `google_pubsub_subscription` | `references/sqs-queue.md` |
| `aws_sns_topic` | `google_pubsub_topic` | `references/sns-topic.md` |
| `aws_vpc` | `google_compute_network` | `references/vpc.md` |
| `aws_subnet` | `google_compute_subnetwork` | `references/subnet.md` |
| `aws_security_group` | `google_compute_firewall` | `references/security-group.md` |

## Standard conversion workflow

For each resource being converted, follow this order:

1. **Verify the cloud-side target exists** before writing any Terraform change. Use `storage-mcp` or `gcloud-mcp` read-only tools (e.g., `gcloud storage buckets describe`, `gcloud pubsub topics describe`) to confirm the GCP resource is provisioned. Mismatched state on `terraform apply` will create new resources, not adopt.
2. **Translate attribute names** with the per-resource reference. ARN → resource path. IAM JSON policy → Cloud IAM v3 binding syntax.
3. **Translate JSON-encoded policies**: `PolicyDocument = jsonencode(...)` blocks need a separate `google_*_iam_policy` resource (Cloud IAM v3) or are emitted via the new `google_*_iam_member` resource. **Never** try to mirror the AWS IAM JSON inline; the schemas differ.
4. **Translate ARNs**:
   - `arn:aws:iam::123456789012:role/MyRole` → `serviceAccount:my-sa@my-project.iam.gserviceaccount.com`
   - `arn:aws:s3:::bucket/key` → `https://storage.googleapis.com/bucket/key` or `bucket/key` (path style).
5. **Configure provider**:
   ```hcl
   provider "google" {
     project = var.project_id
     region  = var.region
   }
   ```
6. **State migration**: use `terraform state mv` or `terraform import`. See "State migration" below.
7. **Re-validate**: `terraform validate`, then `terraform plan` with a sandbox remote state (GCS bucket).

## Hard rules

- **Never hand-edit `.tfstate`.** Use `terraform state mv`, `terraform import`, `terraform state rm`. Hand-editing state corrupts serial numbers and causes silent drift.
- **Never run `terraform apply` against an existing cloud without `terraform import` first.** A new `.tf` block against existing GCP resources will create orphans (resources you control in code vs. resources GCP shows you don't).
- **ARNs are gone.** Replace every `aws_*` ARN reference with either a `google_*_iam_*` binding or a GCP resource path (`https://...`, `projects/.../locations/...`). A grep for `arn:` after conversion should return zero hits.
- **Tags vs Labels**: AWS `tags = { ... }` → GCP `labels = { ... }`. Some resources take both. State both explicitly when converting IAM-role-style resources.
- **IAM policy JSON**: AWS IAM policy is JSON with `Action`, `Resource`, `Effect`. Cloud IAM v3 binding does not carry `Effect: Deny` (deny is enforced via role bindings + Conditions). Migrate deny statements to either Conditions or pre-defined roles covering a narrower scope.

## State migration (mandatory phase)

Use this section whenever the GCP resources already exist (the typical case for migrations) and Terraform is being adopted after-the-fact.

```bash
# 1. Verify GCP resource exists
gcloud storage buckets describe gs://my-bucket --project my-project

# 2. Remove any pre-existing terraform-managed record that points at AWS-side resource
# (only relevant for split stacks)
terraform state rm 'aws_s3_bucket.foo'

# 3. Import the existing GCP resource under the new Terraform resource address
terraform import 'google_storage_bucket.foo' projects/my-project/buckets/my-bucket

# 4. Verify
terraform plan  # must show "no changes"
```

Critical caveats:

- `terraform import` does not bring in **all** attributes — only the resource ID. Run `terraform plan` after import and acknowledge the diff it generates (typically block-level settings are still "unknown" until they surface in state).
- For complex resources (databases, IAM bindings), import only the parent and use `null_resource` patterns or refresh the state in a second pass.
- Never `terraform state rm` a resource that's still live in the cloud unless you intend to delete it. If the intent is to "stop managing but keep alive", use `removed` blocks in Terraform 1.5+ or document as out-of-band manual.

## CDK-for-Terraform vs native Terraform HCL considerations

When the repo mixes both, surface the choice explicitly:

| Aspect | Native Terraform (.tf, HCL) | CDK for Terraform (CDKTF) |
| --- | --- | --- |
| Source language | HCL | TypeScript / Python / Go / Java |
| State file | YAML/JSON | JSON (CDKTF synth produces it) |
| Apply command | `terraform apply` | `cdktf apply` |
| Iteration over blocks | `for_each`, `count`, `dynamic` | Language-native loops (better IDE support) |
| Refactoring type-safe? | No | Yes — same language as the rest of the codebase |

When converting from AWS CDK (TypeScript) to CDKTF (TypeScript), the **construct → resource** migration is mechanical but the **import pattern** is different — CDKTF imports via `TerraformImport` block or via standard `TerraformResource.addOverride` after a manual import.

When converting from CDK to native HCL, drop the abstraction entirely — write HCL directly.

Decision: choose native HCL unless the codebase already has CDKTF infrastructure or the team wants to keep code-first patterns.

## Common attribute renames

| Attribute on AWS resources | On Google resources |
| --- | --- |
| `tags = { ... }` | `labels = { ... }` |
| `name` | mostly `name` (some resources use `bucket`, `database_version` etc.) |
| `arn` | gone — use `id` or `self_link` |
| `kms_key_id` | `kms_key_name` (different reference path) |
| `vpc_security_group_ids` | no direct mapping — use `network_tags` + firewall rules |
| `iam_role` (Lambda) | `service_account_email` |
| `depends_on` | same |

## Reference index

- `references/s3-bucket.md`
- `references/iam-role.md`
- `references/lambda-function.md`
- `references/dynamodb-table.md`
- `references/rds-instance.md`
- `references/sqs-queue.md`
- `references/sns-topic.md`
- `references/vpc.md`
- `references/subnet.md`
- `references/security-group.md`
