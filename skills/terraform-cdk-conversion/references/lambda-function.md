# `aws_lambda_function` → `google_cloud_run_service` (preferred) OR `google_cloudfunctions_function`

## Pick before writing

| Lambda style | Pick |
| --- | --- |
| Container image (.ecr) | Cloud Run |
| Zip / inline Python | Cloud Functions (2nd gen) |
| Heavy CPU (>2 vCPU / >2 GB sustained) | Cloud Run |
| HTTP-typed integration | Cloud Run (better HTTP semantics) |
| Cron / scheduled | Cloud Run + Cloud Scheduler |
| Multiple event-source mappings | Cloud Run + multiple Eventarc triggers (one per source) |

## Container-based (Cloud Run) — minimal

```hcl
# Before (AWS)
resource "aws_lambda_function" "example" {
  function_name = "example"
  role          = aws_iam_role.example.arn
  handler       = "main.handler"
  runtime       = "python3.11"
  filename      = "function.zip"
  environment {
    variables = { KEY = "value" }
  }
  tracing_config {
    mode = "Active"
  }
}

# After (Google)
resource "google_cloud_run_service" "example" {
  name     = "example"
  project  = var.project_id
  location = var.region

  template {
    spec {
      containers {
        image = "us-docker.pkg.dev/cloudrun/container/hello:latest"
        env {
          name  = "KEY"
          value = "value"
        }
      }
      service_account_name = google_service_account.example.email
    }
    metadata {
      annotations = {
        "run.googleapis.com/tracing" = "CloudTrace"
      }
    }
  }
  traffic {
    percent         = 100
    latest_revision = true
  }
}
```

## Zip-based (Cloud Functions 2nd gen) — minimal

```hcl
resource "google_cloudfunctions_function" "example" {
  name        = "example"
  project     = var.project_id
  region      = var.region
  runtime     = "python311"
  entry_point = "main"

  source_archive_bucket = google_storage_bucket.code.name
  source_archive_object = "function.zip"

  https_trigger {}

  service_account_email = google_service_account.example.email

  environment_variables = { KEY = "value" }
}
```

## Field mapping (Lambda → Cloud Run)

| `aws_lambda_function` | `google_cloud_run_service` |
| --- | --- |
| `function_name` | `name` |
| `role` (IAM role ARN) | `template.spec.service_account_name` |
| `handler` | container `command` / `args` OR `entry_point` for functions |
| `runtime` | container base image (buildpack handles detection) |
| `filename` (zip) | container image |
| `memory_size` | `template.spec.containers.resources.limits.memory` |
| `timeout` | `template.spec.timeout_seconds` |
| `environment.variables` | `template.spec.containers.<container>.env` |
| `vpc_config.subnet_ids` | `template.spec.containers.<container>.env` for VPC connector: `vpc-access-connector` via `template.metadata.annotations` |
| `layers` | container image layer |
| `code_signing_config` | supply chain (binary auth) on the deployment |
| `tracing_config.mode = "Active"` | `template.metadata.annotations["run.googleapis.com/tracing"]` = `"CloudTrace"` |
| `reserved_concurrent_executions` | `metadata.annotations["autoscaling.knative.dev/maxScale"]` |
| `ephemeral_storage` | `template.spec.containers.<container>.resources.limits.ephemeral-storage` |
| `event_source_mapping` | separate `google_eventarc_trigger` resource |

## Field mapping (Lambda → Cloud Functions)

| `aws_lambda_function` | `google_cloudfunctions_function` |
| --- | --- |
| `handler` | `entry_point` |
| `runtime` | `runtime` (must use the Google-supported runtime — `python311`, `nodejs20`, etc., NOT `python3.11`) |
| `environment.variables` | `environment_variables` |
| `memory_size` | `available_memory_mb` |
| `timeout` | `timeout` (seconds; max 3600 for HTTP, 540 for event) |
| `role` | `service_account_email` |
| `filename` | `source_archive_object` + `source_archive_bucket` |
| `tracing_config` | set via `source_provenance` is not a thing — instead, on HTTP trigger set `service_account_email` and use Cloud Trace integration |

## Event-source mapping migration

Lambda event sources like S3 → Lambda → bridge to GCS → Eventarc → Cloud Run. Each pattern is different — see `lambda-cloudrun-cloudfunctions.md` in the service-mapping skill.

## Import — Cloud Run

```bash
terraform import 'google_cloud_run_service.example' projects/<project>/locations/<region>/services/<name>
```

For Cloud Functions:

```bash
terraform import 'google_cloudfunctions_function.example' projects/<project>/locations/<region>/functions/<name>
```

## Common gotchas

1. **Runtime naming**: `python3.11` ≠ `python311` between Lambda and Cloud Functions.
2. **Cloud Run requests `containers.image`; Cloud Functions requires a storage archive**. Pick before generating the resource.
3. **IAM permissions**: Lambda run role vs Cloud Run SA. Resources downstream must trust the SA's email.
4. **Cold start**: Cloud Run default cold-start ~10s; min-instances=1 removes it but bills 24/7.
5. **Env var name conventions**: Cloud Run accepts env names matching POSIX (`[a-zA-Z_][a-zA-Z0-9_]*`); AWS accepts almost anything.
