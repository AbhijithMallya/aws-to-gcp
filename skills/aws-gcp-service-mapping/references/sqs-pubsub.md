# SQS ↔ Pub/Sub

## API shape differences

| AWS SQS | GCP Pub/Sub | Notes |
| --- | --- | --- |
| Queue | Topic + Subscription | One SQS queue → one Pub/Sub topic with a default subscription. Pull-based subscriber. |
| Message | Message (PubsubMessage) | Same JSON envelope concept; attributes are first-class in Pub/Sub (`message.attributes`). |
| Visibility timeout | `ackDeadline` per subscription | Default `ackDeadline` is 10s, configurable 10–600s. |
| ReceiveMessage (long poll `WaitTimeSeconds=20`) | Pull with `max_messages` + flow control | No native long-poll; client-side sleep if low traffic. |
| Dead-Letter Queue | Dead-letter topic (separate pub/sub topic) | DLT must be created separately then attached. |
| FIFO queue | Pub/Sub topic with message ordering + exactly-once delivery | Use ordering key + `enableMessageOrdering=true`; throughput lower than non-ordered. |
| Short polling (default) vs Long polling | Synchronous pull is effectively long-polled (server holds the connection ~10s) | — |
| Batch send (SendMessageBatch, max 10) | Publish with `batch` settings (max 100, configurable) | Higher batch ceiling. |
| Cost: per-message + per-request | Cost: per-publish + per-subscription throughput | Different unit economics; Pub/Sub has no per-poll cost. |

## Auth model differences

SQS uses IAM (`sqs:SendMessage`, `sqs:ReceiveMessage`) with the same SigV4 model. Pub/Sub uses IAM roles via Cloud IAM (see `iam-cloud-iam.md`) — the principal binding `roles/pubsub.publisher` and `roles/pubsub.subscriber` lives on the **topic or subscription**, not on the queue or message.

## Known gotchas

1. **Pull vs push semantics**: SQS long-poll is pull-based but with server-side wait. Pub/Sub has both **streaming pull** (best for high throughput, server holds the connection) and **synchronous pull**. Pick streaming pull for steady workloads.
2. **Redrive policy for DLQ differs**: SQS DLQ redrive is automatic on `ReceiveCount ≥ N`. Pub/Sub DLQ is configured per subscription with `deadLetterPolicy` (max attempts). After failure, **the message lands on the DLQ topic, not the original topic**.
3. **No FIFO ordering without an ordering key**. If the user is migrating an SQS FIFO queue, verify the producer can attach an `orderingKey` to every message. Without it, pub/sub still publishes but ordering is best-effort.
4. **Quota on publish**: Pub/Sub publish quota is per-region and per-project. Default is 6,000 msg/s for batch publish. SQS default is essentially unlimited; quota migration must request an increase on the GCP side.
5. **Retention**: SQS retains messages for up to 14 days (4 days default). Pub/Sub retains **on the subscription**, default 7 days, configurable to 31. Duration on the topic itself is irrelevant.
6. **Cost model is different**: SQS long-poll is free; Pub/Sub pull does not bill per poll but does bill per "byte-volume subscriber throughput". Cost migration needs a model, not a hand-wave.

## IaC conversion

`aws_sqs_queue` → `google_pubsub_topic` + `google_pubsub_subscription`. Pair creation is not implicit — both resources must be declared.
