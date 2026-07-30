# `aws_sqs_queue` → `google_pubsub_topic` + `google_pubsub_subscription`

This is a **1-to-2 conversion**. Every SQS queue becomes a Pub/Sub topic and at least one subscription.

## Resource block — minimal

```hcl
# Before (AWS)
resource "aws_sqs_queue" "example" {
  name                       = "example"
  visibility_timeout_seconds = 30
  message_retention_seconds  = 345600  # 4 days
  receive_wait_time_seconds  = 20
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = 5
  })
}

# After (Google — must create both!)
resource "google_pubsub_topic" "example" {
  project = var.project_id
  name    = "example"

  message_retention_duration = "1209600s"  # 14 days; max in Pub/Sub
}

resource "google_pubsub_subscription" "example" {
  project = var.project_id
  name    = "example-sub"
  topic   = google_pubsub_topic.example.id
  ack_deadline_seconds = 30

  dead_letter_policy {
    dead_letter_topic     = google_pubsub_topic.dlq.id
    max_delivery_attempts = 5
  }
}
```

## Field mapping

| `aws_sqs_queue` | `google_pubsub_topic` | `google_pubsub_subscription` |
| --- | --- | --- |
| `name` | `name` | `name` (suffix with `-sub`, `pull-sub`, `push-sub`) |
| `visibility_timeout_seconds` | n/a (topic doesn't track) | `ack_deadline_seconds` (10–600s) |
| `message_retention_seconds` | `message_retention_duration` (e.g. `"1209600s"`) | n/a (subscription inherits ack policy) |
| `receive_wait_time_seconds` | n/a | n/a — pull semantics different |
| `redrive_policy.dead_letter_target_arn` + `max_receive_count` | n/a | `dead_letter_policy { dead_letter_topic, max_delivery_attempts }` |
| `fifo_queue = true` | n/a | set `enable_message_ordering = true` on the topic |
| `content_based_deduplication = true` | n/a | set `enable_exactly_once_delivery = true` on the topic (if available in your provider version) |
| `tags` | `labels` | `labels` |

## Filtering (filter policies)

```hcl
resource "google_pubsub_subscription" "example_filtered" {
  project = var.project_id
  name    = "example-filtered"
  topic   = google_pubsub_topic.example.id

  filter = "attributes.type = \"order\" AND data.size > 0"
}
```

AWS filter policy JSON translates **roughly** to a Pub/Sub CEL expression, but syntax differences are subtle — verify each filter carefully.

## FIFO queue migration

SQS FIFO requires a queue name suffix `.fifo` and `FifoQueue = true`. Pub/Sub ordering is keyed by the producer-side `orderingKey`. The producer must attach an ordering key to every message. **If the existing producer doesn't, ordering is not guaranteed.**

## State import — Topic

```bash
terraform import 'google_pubsub_topic.example' projects/<project>/topics/<name>
```

## State import — Subscription

```bash
terraform import 'google_pubsub_subscription.example' projects/<project>/subscriptions/<name>
```

## Common gotchas

1. **Topic + Subscription are independent resources**. Forgetting to import both = broken state.
2. **`ack_deadline_seconds` is in seconds (10–600), not up to 12h like SQS**. Need bigger window? Use Cloud Tasks or pubsublite (deprecated path) or recreate as a service-buffer.
3. **Subscription retention** vs SQS retention: Pub/Sub retains unacknowledged messages for `message_retention_duration` on the topic (max 31 days). SQS retention caps at 14 days.
4. **Push subscribers** vs SQS: not modeled here — Pub/Sub push requires a separate push endpoint and auth (OIDC token verification).
5. **Dead letter topic must exist** before setting `dead_letter_policy`. If you reference a topic not in Terraform, declare a `data "google_pubsub_topic"` block.
