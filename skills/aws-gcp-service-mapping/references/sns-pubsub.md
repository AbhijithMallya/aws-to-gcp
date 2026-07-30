# SNS ↔ Pub/Sub

## API shape differences

SNS is fanout pub/sub — one topic, many subscribers. Pub/Sub is also fanout pub/sub — one topic, many subscriptions. The conceptual mapping is direct.

| AWS SNS | GCP Pub/Sub | Notes |
| --- | --- | --- |
| Topic | Topic | Same name. |
| Subscription: SQS, Lambda, HTTP, email, SMS | Subscription: push (HTTP), pull (any client) | No SMS or email subscribers in Pub/Sub — pipe through Twilio/SendGrid. |
| Message filtering (filter policy) | Message filters on subscription (`filter` field) | Both use a JSON expression. SNS syntax is different — translate. |
| FIFO topic | Message ordering on a topic + exactly-once delivery | Requires an `orderingKey`. |
| Message attributes | Message attributes (key/value string pairs, first-class) | Pub/Sub `message.attributes` works the same. |
| Raw delivery | Push with `body` only (no envelope) vs `data + attributes` | Both available, default is enveloped. |
| Kinesis Firehose subscription | BigQuery subscription OR Cloud Storage text export | Pub/Sub has first-class BigQuery + GCS subscriptions. |

## Auth model differences

Same as SQS↔Pub/Sub (above). SNS publish permission is `sns:Publish` on the topic ARN. Pub/Sub publish permission is `roles/pubsub.publisher` bound to the project or topic.

## Known gotchas

1. **SMS and email subscribers**: SNS supports both natively. Pub/Sub does not. If the original design relies on either, route via Cloud Functions → Twilio/SendGrid.
2. **Message filtering syntax differs**:
   - SNS uses `{"delivery_status": ["SUCCESS"]}` style filter policies.
   - Pub/Sub uses CEL expressions like `attributes["delivery_status"] == "SUCCESS"`.
   - Translation is mechanical but error-prone; verify each rule.
3. **Topic-ARN vs topic-ID**: SNS topic resources are addressed by ARN (`arn:aws:sns:region:acct:topic`). Pub/Sub addresses topics by project-scoped ID (`projects/<p>/topics/<t>`).
4. **Pub/Sub subscriptions are first-class resources** and must exist before publish. SNS lazily creates the subscription on first subscribe call. In IaC, declare the subscription.
5. **Cost**: SNS has a per-publish-fee plus per-delivery-fee per subscriber. Pub/Sub has flat ingestion plus per-subscription-throughput. The break-even moves; compute before sizing.

## IaC conversion

`aws_sns_topic` → `google_pubsub_topic`. `aws_sns_topic_subscription` → `google_pubsub_subscription`. Adjust filter policy syntax.
