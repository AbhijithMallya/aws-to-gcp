# Lambda ↔ Cloud Run / Cloud Functions

## Decision matrix — pick BEFORE picking a target

| Lambda signal | Pick |
| --- | --- |
| Container image (ECR-based) | Cloud Run (first choice) |
| Zip / inline Python or Node | Cloud Functions (2nd gen) |
| Image > 4 GB | Cloud Run only |
| Cold-start bound to < 100ms | Cloud Run with min-instances=1 (always warm) |
| Event-source scheduled (CloudWatch Events) | Cloud Scheduler → Cloud Run |
| Event-source S3 PUT → Lambda | GCS → Eventarc → Cloud Run |
| Heavy CPU (>2 vCPU sustained) | Cloud Run (Lambda caps at 10 GB / 6 vCPU) |
| Multi-function workflow (Step Functions) | Cloud Workflows + Cloud Run, or Workflows + Functions |

## API shape differences

| AWS Lambda | Cloud Run | Cloud Functions (2nd gen) |
| --- | --- | --- |
| Handler (`handler(event, context)`) | Container (HTTP server) | Function source (`functions.http.request`) |
| Event payload (JSON from source) | HTTP request body | JSON event payload (HTTP trigger) |
| Async invocation (fire-and-forget) | Background via Cloud Tasks | Background via Cloud Tasks |
| Layers | Container layer in image | Buildpack runtime |
| Concurrency: reserved / provisioned | min-instances / max-instances | Concurrency per instance (HTTP) |
| Env vars | Env vars | Env vars |
| IAM role (execution) | Service account (runtime SA) | Service account |
| Versions + aliases + weighted traffic | Revisions + traffic splits | No native; deploy new fn URL |
| DLQ (SQS/SNS) | Cloud Tasks DLQ OR dead-letter via Cloud Run | Same as Cloud Run |
| Logs in CloudWatch | Logs in Cloud Logging | Same |
| X-Ray tracing | Cloud Trace | Cloud Trace |

## Auth model differences

- Lambda execution role: `arn:aws:iam::acct:role/<name>` attached to the function. Resources the function touches trust this role via policy.
- Cloud Run / Cloud Functions runtime: a **service account** is attached as the runtime identity. The SA needs IAM bindings on the resources it accesses.
- For unauthenticated public traffic: Lambda Function URL `AuthType=NONE` (or API Gateway in front). Cloud Run `--allow-unauthenticated` (warn — easy to misconfigure).
- For internal service-to-service: Cloud Run `--no-allow-unauthenticated` + Cloud IAM `roles/run.invoker` on a different SA.

## Known gotchas

1. **Cold-start vs min-instances tradeoff**: Lambda cold-starts after ~5–10 min idle. Cloud Run cold-starts after ~15 min idle. If the user runs traffic spikes, set `min-instances=1` (always-on) to flatten latency — but that bills 24/7.
2. **Request timeout**: Lambda caps at 15 min. Cloud Run defaults to 5 min, configurable up to 60 min for HTTP tasks and to 24 hours for Cloud Run jobs.
3. **Memory sizing**: Lambda memory = 128 MB – 10,240 MB, CPU scales with memory. Cloud Run memory = 128 MB – 32 GB, CPU is set to `cpu` value separately (1–8 vCPU).
4. **Statelessness**: Both are stateless. Local FS is ephemeral. `/tmp` in Lambda = up to 10 GB ephemeral disk. Cloud Run `/tmp` up to 32 GB (per memory setting).
5. **Event sources differ**: Lambda integrates with S3, SNS, SQS, DynamoDB Streams, Kinesis, EventBridge (CloudWatch Events), SQS, MSK, Kinesis. Cloud Run integrates via **Eventarc** → Pub/Sub, GCS, BigQuery, Audit Logs. If the user is migrating S3-trigger Lambdas, you must change the trigger model: GCS → Eventarc → Cloud Run.
6. **No native Step Functions analogue for Cloud Run** — Cloud Workflows is the closest. State machine conversion is non-trivial.
7. **Provisioning**: Lambda concurrency limits apply per-region per-account. Cloud Run quotas apply per-region per-project.

## IaC conversion

- `aws_lambda_function` → `google_cloud_run_service` (if container) or `google_cloudfunctions_function` (if zip source).
- `aws_lambda_event_source_mapping` → Eventarc trigger (`google_eventarc_trigger`) + the relevant Pub/Sub resource.
- `aws_iam_role` for Lambda → `google_service_account` + IAM binding on each accessed resource.
