# CloudFormation / CDK ↔ Terraform / Deployment Manager

## Decision matrix

| Source | Target | When |
| --- | --- | --- |
| CloudFormation YAML/JSON | Terraform (Google provider) | The IaC layer needs to move along with the cloud |
| CloudFormation YAML/JSON | Deployment Manager (DM) | Google-native IaC, but lower community/driver support than Terraform |
| AWS CDK (TS/Python/Go/Java) | CDK for Terraform (CDKTF) | Repo is CDK and team prefers code-first abstraction |
| AWS CDK (TS/Python/Go/Java) | Pulumi | Vendor-neutral alternative, with first-class GCP support |
| CloudFormation | Migration via `cfn-to-tf` | One-shot migration with caveats — verify outputs |

## Hard rules

1. **Confirm the target language before writing anything**. CDKTF (TypeScript) vs Terraform HCL → very different migration paths. Do not assume.
2. **Prefer Terraform over Deployment Manager**. Terraform has better community, multi-cloud tooling, and the Google provider is officially supported. DM is being deprecated.
3. **Do not pretend CDKToTerraform is "cloud-portable"**. Only the framework layer migrates. The resources you actually encode (s3 vs GCS) all change.

## AWS CDK → CDK for Terraform (CDKTF)

| AWS CDK construct | CDKTF equivalent |
| --- | --- |
| `aws-cdk-lib/aws-s3.Bucket` | `@cdktf/provider-google.storage.Bucket` (different import path; `fromTerraform()` only for already-existing Terraform configs) |
| `aws-cdk-lib/aws-lambda.Function` | `@cdktf/provider-google.cloudRunService` (or `cloudfunctionsFunction`) |
| `aws-cdk-lib/aws-iam.Role` | `googleServiceAccount` + `googleProjectIamCustomRole` + `googleProjectIamMember` |
| `aws-cdk-lib/aws-sqs.Queue` | `googlePubsubTopic` + `googlePubsubSubscription` |
| App stack synthesis | `cdktf synth` produces Terraform; `cdktf plan` then `cdktf apply` |
| CfnOutput | `cdktf.TerraformOutput` |

## CloudFormation → Terraform (HCL via cfn-to-tf)

- `cfn-to-tf` is **the** one-shot tool. Caveats:
  - Custom resources (Lambda-backed) → manual port.
  - Pseudo-params (`AWS::Region`, `AWS::AccountId`) → `${data.aws_caller_identity.current.account_id}` on AWS side; on GCP side use `${data.google_project.project.number}` and `var.region`.
  - `!Ref` → `Ref: <LogicalId>` in CFN → TF attribute reference.
  - Many CloudFormation-only intrinsic functions (`!Sub`, `!Join`, `!Split`) translate cleanly via Terraform `replace()`, `format()`, `split()`.

## CloudFormation → Deployment Manager (DM)

- DM uses Jinja2 + YAML for templates.
- DM is less featureful. **Avoid unless the user insists.**

## Gotchas across all migration paths

1. **State backend**. AWS CDK / CloudFormation has no shared state file. Terraform has a `.tfstate` and demands a backend (GCS, local, Consul, etc.). Migrate state initialization is a separate step — see `terraform-cdk-conversion` skill.
2. **IAM principal migration**. CDK/Roles in CFN → Cloud IAM service account + bindings. Implicit ordering risk: assign SA first, then bind.
3. **Drift detection**. CFN detects drift on stack-managed resources. TF detects drift on plan. Same surface, different timing.
4. **Cross-stack references in CFN → Terraform modules**. CDK CFN export-import goes away; refactor to TF module composition.

## When NOT to migrate IaC

- If the user only needs the code to run against GCP and the original CFN/CDK is for team reference, port the **code** (boto3 → google-cloud) and **leave CFN in maintenance mode**. Reference the original CFN as historical state in comments.
- If the user is willing to greenfield IaC, recommend CDKTF with the Google provider from day one.

## Reference

See `terraform-cdk-conversion` skill for the full resource mapping table and state migration steps.
