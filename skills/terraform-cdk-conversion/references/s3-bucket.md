# `aws_s3_bucket` → `google_storage_bucket`

## Resource block — minimal

```hcl
# Before (AWS)
resource "aws_s3_bucket" "example" {
  bucket = "my-bucket"
  tags = { Environment = "prod" }
}

# After (Google)
resource "google_storage_bucket" "example" {
  name     = "my-bucket"
  project  = var.project_id
  location = var.region
  labels   = { environment = "prod" }
}
```

## Attribute mapping

| `aws_s3_bucket` | `google_storage_bucket` |
| --- | --- |
| `bucket` | `name` |
| `tags` | `labels` |
| `region` | `location` |
| `acl` | (gone — use IAM bindings; see below) |
| `versioning.enabled` | nested `versioning { enabled = true }` block |
| `server_side_encryption_configuration` | nested `encryption` block; `default_kms_key_name` |
| `lifecycle_rule` (list, nested) | nested `lifecycle_rule` block — syntax simplified |
| `cors_rule` | nested `cors` block |
| `logging` | nested `logging` block |
| `website` | nested `website` block |
| `policy` (bucket policy JSON) | separate `google_storage_bucket_iam_policy` resource |
| `replication_configuration` | separate `google_storage_bucket_iam_member` + custom replication config (use IAM + Cloud Storage Transfer Service) |
| `force_destroy` | `force_destroy` (same) |

## Bucket policy migration (the trickiest part)

`aws_s3_bucket_policy` and inline `policy = jsonencode(...)` → `google_storage_bucket_iam_policy`.

```hcl
# Before (AWS)
resource "aws_s3_bucket_policy" "example" {
  bucket = aws_s3_bucket.example.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action   = "s3:GetObject"
      Resource = "arn:aws:s3:::my-bucket/*"
    }]
  })
}

# After (Google)
resource "google_storage_bucket_iam_policy" "example" {
  bucket = google_storage_bucket.example.name
  policy_data = jsonencode({
    bindings = [{
      role = "roles/storage.objectViewer"
      members = ["allUsers"]
    }]
  })
}
```

## Live-confirm before import

```bash
gcloud storage buckets describe gs://my-bucket --project my-project
```

If absent, `terraform apply` will create it. If present and you intend to adopt, `terraform import 'google_storage_bucket.example' my-bucket`.

## Lifecycle rule translation

AWS lifecycle rules are richer than GCS. Translate field-by-field:

- `Expiration { Days = 90 }` → `condition { age = 90 }` on a `delete` action
- `NoncurrentVersionExpiration { NoncurrentDays = 30 }` → `condition { age = 30; with_state = "ARCHIVED" }`
- `AbortIncompleteMultipartUpload { DaysAfterInitiation = 7 }` → `condition { age = 7 }` with action `abort_incomplete_multipart_upload`

## Versioning defaults

- AWS: versioning OFF by default.
- GCS: versioning OFF by default. Same. But GCS also has `enable_force_destroy` to allow destroy with versioning ON + delete noncurrent versions.

## CORS

```hcl
cors {
  origin          = ["https://example.com"]
  method          = ["GET"]
  response_header = ["Content-Type"]
  max_age_seconds = 3600
}
```

AWS CORS rules allow a wildcard `ExposeHeaders`; GCS is more restrictive — list them.

## State import

```bash
terraform import 'google_storage_bucket.example' my-bucket
```
