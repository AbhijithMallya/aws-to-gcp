# `aws_sns_topic` / `aws_sns_topic_subscription` → `google_pubsub_topic` (+ subscription per consumer)

SNS is fanout. Pub/Sub is also fanout. One topic, many subscriptions — declared explicitly. This contrasts with SQS where each worker is implicitly a subscription.

## Resource block — minimal topic

```hcl
# Before (AWS)
resource "aws_sns_topic" "example" {
  name              = "example"
  display_name      = "example-topic"
  kms_master_key_id = aws_kms_key.example.id
  tags = { Environment = "prod" }
}

# After (Google)
resource "google_pubsub_topic" "example" {
  project = var.project_id
  name    = "example"

  labels = { environment = "prod" }

  kms_key_name = google_kms_key_ring.example.id  # CMEK
}
```

Note: `kms_key_name` on Pub/Sub is **the resource name of the CMEK key**, not the key id.

## Subscription resource — many

```hcl
# Before (AWS)
resource "aws_sns_topic_subscription" "example_sqs" {
  topic_arn = aws_sns_topic.example.arn
  protocol  = "sqs"
  endpoint  = aws_sqs_queue.example.arn
  filter_policy = jsonencode({
    type = ["order"]
  })
}

# After (Google)
resource "google_pubsub_subscription" "example_sqs" {
  project = var.project_id
  name    = "example-sqs-sub"
  topic   = google_pubsub_topic.example.id

  push_config {
    push_endpoint = google_storage_bucket.example.self_link  # not a real pairing; example
  }

  filter = "attributes.type = \"order\""  # CEL syntax, not SNS filter policy syntax
}
```

For SQS-style pull subscribers, omit `push_config`:

```hcl
resource "google_pubsub_subscription" "example_pull" {
  project = var.project_id
  name    = "example-pull"
  topic   = google_pubsub_topic.example.id
  ack_deadline_seconds = 30
}
```

## Field mapping

| `aws_sns_topic` | `google_pubsub_topic` |
| --- | --- |
| `name` | `name` |
| `display_name` | (gone — labels + topic-level display not in provider) |
| `kms_master_key_id` | `kms_key_name` |
| `tags` | `labels` |
| `fifo_topic` (works with `.fifo` suffix and FIFO queues) | `enable_message_ordering = true` (separate boolean attribute, not a name suffix) |
| `content_based_deduplication` | `enable_exactly_once_delivery` (on the topic) |
| `delivery_policy` | n/a (Pub/Sub delivery is best-effort; tune via subscriber `ackDeadline`) |
| `application_success_feedback` / `application_failure_feedback` | n/a; use Cloud Monitoring on the subscription |

## Filter policy translation

AWS SNS filter policy uses JSON with field-level operators:

```json
{ "type": ["order"], "price_usd": [{ "numeric": [">=", 100] }] }
```

Pub/Sub uses CEL on the subscription:

```text
attributes["type"] = "order" AND jsonPayload.price_usd >= 100
```

Different syntax. **Translate field-by-field, not by bulk replace.**

## Endpoint translation

| `aws_sns_topic_subscription.protocol` + `endpoint` | `google_pubsub_subscription` analog |
| --- | --- |
| `sqs` | pull client OR Cloud Function in push mode (no native SQS endpoint) |
| `lambda` | Cloud Function trigger (push) |
| `http` / `https` | `push_config { push_endpoint = ... }` |
| `sms` | Cloud Function → Twilio (no native) |
| `email` | Cloud Function → SendGrid (no native) |
| `firehose` | BigQuery subscription OR `google_pubsub_subscription` with `bigquery_config` |

## State import — Topic

```bash
terraform import 'google_pubsub_topic.example' projects/<project>/topics/<name>
```

## State import — Subscription

```bash
terraform import 'google_pubsub_subscription.example' projects/<project>/subscriptions/<name>
```

## Common gotchas

1. **No native SMS/email subscribers**. If the original AWS design relies on either, build a Cloud Function endpoint.
2. **Each fanout target** becomes a subscription — many subscriptions, not many SNS topics.
3. **Subscription must exist before a publish**, even for empty subscribers, or the subscription is "stuck" — verify in the plan output.
4. **Filter syntax**: easier to get wrong than it looks. Test in Cloud Console > Pub/Sub > Subscriptions before/after migration.
5. **No native message retention duration on subscription**; it's on the topic. SQS-per-subscriber retention is gone — all subscribers consume messages at the topic's pace.
