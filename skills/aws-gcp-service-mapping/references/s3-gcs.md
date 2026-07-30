# S3 ↔ GCS (Cloud Storage)

## API shape differences

| AWS S3 | GCS | Notes |
| --- | --- | --- |
| Bucket | Bucket | Global unique name; S3 also requires unique. GCS bucket names may NOT contain "goog" or uppercase letters, and may not look like a domain. |
| Object key | Object name (blob) | GCS object names use `/` as a virtual delimiter, no folders in the data model. |
| Multipart upload | resumable upload | Both supported; GCS uses XML PUT or JSON multipart. |
| Pre-signed URL (sigv4) | Signed URL (V2 or V4) | Both work similarly; GCS signed URLs use service-account-bound signing keys, not user credentials. |
| SSE-S3 / SSE-KMS | CMEK via KMS or default Google-managed keys | Different key model — there is no S3-managed key in GCS. |
| Versioning | Bucket-level versioning + Object retention | Similar surface, different default policies. |
| Event notifications (S3 → SNS/SQS/Lambda) | Pub/Sub notifications (object metadata) | GCS publishes to a Pub/Sub topic you create. |
| `s3:GetObject` (IAM action) | `storage.objects.get` (IAM role) | Action names differ. |

## Auth model differences

- S3: IAM principal assumes the role (instance profile, OIDC) → SigV4 request → AWS evaluates IAM policy → request executes.
- GCS: Workload identity federation OR service account JSON key. The SDK auto-discovers ADC (Application Default Credentials) in GCP environments. For S3-to-GCS code, swap boto3 `client("s3", ...)` for `storage.Client()` from `google-cloud-storage`.

## Known gotchas

1. **Strong consistency**: S3 is strongly consistent post-2020 for all read-after-write. GCS is strongly consistent for object data on put, but **bucket-level IAM can lag a few seconds** after granting a new principal access. If the migration moves a hot path from public read of a new object to authenticated read, expect that lag.
2. **Bucket naming**: S3 allows uppercase, dots, dash-sequences. GCS bucket names must be lowercase, must NOT contain dots next to domain-like substrings (to avoid SSL wildcard collision), and have no "google" substrings — S3 buckets named `MyApp.GoogleBackups.Prod` will fail to create on GCS.
3. **Quota default**: S3 default per-account PUT rate is 3,500 req/s per prefix. GCS default per-bucket WRITE rate is lower (varies by region, typically ~1000 obj/s soft cap; can be raised via quota request). Plan a quota bump before large migrations.
4. **Storage classes**: S3 has `STANDARD`, `STANDARD_IA`, `ONEZONE_IA`, `GLACIER_IR`, `GLACIER`, `DEEP_ARCHIVE`. GCS has `STANDARD`, `NEARLINE`, `COLDLINE`, `ARCHIVE`. The retrieval-time & minimum-storage-day penalties are different — `GLACIER_IR` and `ARCHIVE` have nearly identical retrieval behavior but different minimum-duration fees. Show users the table before telling them "use ARCHIVE".
5. **S3 cross-region replication** vs GCS dual/turbo replication — Turbo Replication is the closest match but only within dual-regions. Multi-region is uni-directional by design.
6. **Requester Pays** flag exists in both, semantics differ slightly (S3 charges requester, GCS does not have a direct mirror on object reads but has Requester Pays on buckets).
7. **List behavior**: S3 `ListObjectsV2` returns lexicographically. GCS `list_blobs()` returns lexicographically but checks IAM on each returned name — if a principal lacks `storage.objects.list` on some subtrees they are silently omitted.

## IaC conversion

See `terraform-cdk-conversion` skill. Terraform resource mapping is `aws_s3_bucket` → `google_storage_bucket`.
