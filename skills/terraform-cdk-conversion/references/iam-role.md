# `aws_iam_role` / `aws_iam_policy` / `aws_iam_role_policy_attachment` → GCP

This is the messiest mapping in any AWS→GCP migration. AWS IAM is **identity + policy + attachment**. Cloud IAM is **identity + role definition + binding**. A `aws_iam_role` is NOT a single resource — it splits into three.

## Three resources instead of one

### AWS side

```hcl
resource "aws_iam_role" "example" {
  name = "example-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "example" {
  name = "example-policy"
  role = aws_iam_role.example.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:GetObject"]
      Resource = "arn:aws:s3:::my-bucket/*"
    }]
  })
}
```

### Google side (three resources)

```hcl
resource "google_service_account" "example" {
  account_id   = "example-sa"
  display_name = "example"
  project      = var.project_id
}

# Pre-defined role OR custom role for the policy
resource "google_project_iam_custom_role" "example" {
  role_id     = "exampleCustom"
  title       = "Example Custom Role"
  description = "Read objects from my-bucket"
  permissions = ["storage.objects.get"]
  stage       = "GA"
}

resource "google_project_iam_member" "example_sa_objects_reader" {
  project = var.project_id
  role    = google_project_iam_custom_role.example.id
  member  = "serviceAccount:${google_service_account.example.email}"
}
```

## Trust policy translation

`assume_role_policy` is the AWS notion of "who can assume this role". On GCP, the trust model is implicit via binding. To translate:

| AWS assume-role principal | Cloud IAM equivalent |
| --- | --- |
| `Service: lambda.amazonaws.com` | `serviceAccount:<sa>@<proj>.iam.gserviceaccount.com` |
| `AWS: "<arn>"` (cross-account) | `principalSet://iam.googleapis.com/projects/<num>/locations/global/workloadIdentityPools/...` (workload identity federation) |
| `Federated: "arn:aws:iam::..."` | Workload Identity Federation setup, OIDC trust |

## Field mappings

| AWS | GCP |
| --- | --- |
| `aws_iam_role.name` | `google_service_account.account_id` |
| `aws_iam_role.assume_role_policy` | implicit binding on the SA |
| `aws_iam_role_policy.policy` (JSON) | Cloud IAM v3 YAML; `permissions` list on custom role OR use pre-defined roles |
| `aws_iam_role_policy_attachment` (managed) | `google_project_iam_member` (and use `role = "roles/..."` for a pre-defined role) |
| `aws_iam_policy` (standalone) | `google_project_iam_custom_role` |

## Pre-defined roles to use instead of custom

Always check pre-defined roles FIRST. Custom roles are only for gaps. Common translations:

| AWS action set | Pre-defined GCP role |
| --- | --- |
| S3 read-only on one bucket | none perfect — `roles/storage.objectViewer` for the project, then IAM Conditions to limit bucket |
| S3 read-write on one bucket | none perfect — `roles/storage.objectUser` + Conditions |
| Lambda basic execution | `roles/run.runtimeServiceAgent` for Cloud Run invocations |
| SQS send/receive | `roles/pubsub.publisher` / `roles/pubsub.subscriber` |

## Common gotchas

1. **Custom roles can't escalate beyond pre-defined roles' permissions**. A common migration bug is writing a custom role that combines two pre-defined roles' permissions; Cloud IAM allows it, but **IAM Conditions cannot refine a role further**. Keep custom roles small.
2. **`Effect: Deny`**: not directly mapped. Use IAM Conditions (`expression`) or scope the binding away from the resource.
3. **Service account key**: avoid creating new ones. Use Workload Identity Federation if the workload runs on AWS and needs to call GCP APIs.
4. **Service account JSON key export**: do NOT do this in Terraform. Use ADC and downstream binding, not the JSON key.
5. **State import of existing SAs**: `terraform import 'google_service_account.example' projects/<project>/serviceAccounts/<email>`.

## Live-confirm before import

```bash
gcloud iam service-accounts describe <email> --project <project>
```

## Out-of-band bindings vs Terraform-managed

If existing IAM bindings are already on the resource and you adopt Terraform via `import`, the Terraform state file does NOT include them. Use `google_<resource>_iam_policy` to **set** the bindings, or `google_<resource>_iam_member` to manage each separately. **Authoritative** (`policy`) overwrites; **additive** (`member`) merges.
