---
name: aws-gcp-service-mapping
description: Use when the user asks about migrating a specific AWS service to its GCP equivalent, asks "what's the GCP equivalent of X", or is reviewing an S3-to-GCS, SQS/SNS-to-Pub/Sub, Lambda-to-Cloud-Run-or-Cloud-Functions, IAM-to-Cloud-IAM, DynamoDB-to-Firestore-or-Bigtable, RDS-to-Cloud-SQL, or CloudFormation/CDK-to-Terraform conversion. Use when picking between Firestore and Bigtable, or when calling out non-1:1 mappings (IAM especially). Pure reference data — invoke before drafting migration code or IaC that references AWS services.
---

# AWS ↔ GCP Service Mapping

This skill is a reference table, not a workflow. It exists so every agent in the plugin picks consistent, known-buggy mappings instead of inventing fresh ones each session.

## How to use this skill

First, identify the AWS service in the user's question (or in the code being migrated). Then jump to the matching reference file under `references/`. Each reference file follows the same layout: API shape, auth model, gotchas, links to the IaC conversion skill.

If the AWS service is not listed below, say so explicitly — do **not** invent a mapping. Surface the gap to the user and suggest the closest analogue by category (compute, storage, messaging, etc.).

## Master mapping table

| AWS | GCP (primary) | GCP (alternative) | Reference file |
| --- | --- | --- | --- |
| S3 (object storage) | Cloud Storage (GCS) | — | `references/s3-gcs.md` |
| SQS (queue) | Pub/Sub (topic + subscription) | — | `references/sqs-pubsub.md` |
| SNS (pub/sub fanout) | Pub/Sub (topic + subscriptions) | — | `references/sns-pubsub.md` |
| Lambda (function) | Cloud Run (container) | Cloud Functions (zip) | `references/lambda-cloudrun-cloudfunctions.md` |
| DynamoDB (NoSQL key-value) | Firestore (document) | Bigtable (wide-column) | `references/dynamodb-firestore-bigtable.md` |
| RDS (managed relational) | Cloud SQL | AlloyDB | `references/rds-cloudsql.md` |
| IAM (roles, policies) | Cloud IAM — **structurally different, do not 1:1 map** | — | `references/iam-cloud-iam.md` |
| VPC (network) | VPC (Google VPC) | — | `references/vpc-vpc.md` |
| CloudFormation / CDK | Terraform (or Deployment Manager) | CDK for Terraform (CDKTF) | `references/cloudformation-cdk-terraform.md` |

## Hard rules when answering a mapping question

1. **Never claim a 1:1 mapping for IAM.** AWS IAM is identity-centric with attachable policies; Cloud IAM is policy-centric with role bindings on resources. Refer to `references/iam-cloud-iam.md` every time IAM is in scope. A user who asks "give me the GCP equivalent of my IAM role" needs an explanation, not a name swap.
2. **Pick Firestore vs Bigtable by access pattern, not by "it's a key-value store."** Firestore = document model, mobile/web clients, transactional updates. Bigtable = wide-column, time-series, analytics, >1 TB hot data.
3. **Pick Cloud Run vs Cloud Functions by packaging.** Container artifact → Cloud Run. Inline source/zip → Cloud Functions. Default to Cloud Run; Cloud Functions is the legacy choice.
4. **Always surface the quota/limit story.** AWS and GCP have very different default quotas (e.g., GCS bucket creation rate, Pub/Sub publish rate). Flag if the migration moves into different quota territory.
5. **Distinguish "API shape" from "auth model" from "operational shape".** API shape = SDK calls. Auth model = how the principal gets the credential. Operational shape = how you monitor, scale, debug.
6. **Always call out eventual-consistency differences.** S3 is strongly consistent since 2020; GCS is strongly consistent on data but bucket-level IAM can lag. DynamoDB is strongly consistent on single keys; Firestore is strongly consistent on single documents but transactional across documents requires attention. State this in the answer.

## When the user asks "what's the GCP equivalent of X" with no further context

Walk this order:

1. Confirm whether the migration is code-only (boto3 → google-cloud), IaC-only (Terraform aws_* → google_*), or both.
2. Identify the AWS service from the question or from the code in the working tree (use Repowise `search_codebase`).
3. Open the matching `references/<pair>.md`.
4. State the primary GCP target and the alternative if any.
5. Surface **only** the gotchas that are relevant to what the user is actually doing (code migration vs IaC conversion vs both).
6. Hand off to `terraform-cdk-conversion` skill if the work is IaC-heavy.

## What NOT to do

- Do not write code in this skill. It is pure reference data.
- Do not recommend AWS-only services (Cognito, API Gateway, Step Functions) and ask "what's the GCP equivalent" without exploring — Google has multiple analogues and the right pick depends on the workload. For those, write a short reasoning paragraph in chat; do not invent a new row in the table.
- Do not silently pick between Firestore and Bigtable. State the choice and why.

## Reference index

- `references/s3-gcs.md`
- `references/sqs-pubsub.md`
- `references/sns-pubsub.md`
- `references/lambda-cloudrun-cloudfunctions.md`
- `references/dynamodb-firestore-bigtable.md`
- `references/rds-cloudsql.md`
- `references/iam-cloud-iam.md`
- `references/vpc-vpc.md`
- `references/cloudformation-cdk-terraform.md`
