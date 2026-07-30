# `aws_dynamodb_table` → `google_firestore_database` OR `google_bigtable_instance` + `google_bigtable_table`

This conversion has a non-trivial cost: **Firestore and Bigtable are NOT 1:1 with DynamoDB**. Pick by access pattern — see `dynamodb-firestore-bigtable.md` in the service-mapping skill.

## Firestore approach

```hcl
# Before (AWS)
resource "aws_dynamodb_table" "example" {
  name           = "example"
  billing_mode   = "PAY_PER_REQUEST"
  hash_key       = "id"

  attribute {
    name = "id"
    type = "S"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  stream_enabled   = true
  stream_view_type = "NEW_AND_OLD_IMAGES"
}

# After (Google)
resource "google_firestore_database" "example" {
  project          = var.project_id
  name             = "example"
  location_id      = "nam5"  # multi-region; or use a regional location
  type             = "FIRESTORE_NATIVE"
  concurrency_mode = "OPTIMISTIC"

  delete_protection_state = "DELETE_PROTECTION_ENABLED"
}
```

Firestore documents and collections are NOT declared in Terraform. They are managed in code via the client SDK.

If you need indexes declared in Terraform, use a custom Terraform resource — the Google provider exposes `google_firestore_index` only via the `terraform-provider-google-beta` provider or direct config files. Most teams **deploy composite indexes via `firestore.indexes.json` files** rather than Terraform.

## Bigtable approach

```hcl
# Before (AWS)
resource "aws_dynamodb_table" "example" {
  name             = "example"
  billing_mode     = "PAY_PER_REQUEST"
  hash_key         = "id"
  range_key        = "ts"
  attribute {
    name = "id"
    type = "S"
  }
  attribute {
    name = "ts"
    type = "N"
  }
}

# After (Google)
resource "google_bigtable_instance" "example" {
  name          = "example"
  project       = var.project_id
  instance_type = "PRODUCTION"
  cluster {
    cluster_id   = "example-cluster"
    zone         = var.zone
    num_nodes    = 3
    storage_type = "SSD"
  }
}

resource "google_bigtable_table" "example" {
  name          = "example"
  instance_name = google_bigtable_instance.example.name
  column_family {
    family = "cf"
  }
}
```

## Field mapping (DynamoDB → Firestore)

| `aws_dynamodb_table` | `google_firestore_database` | Notes |
| --- | --- | --- |
| `name` | `name` | — |
| `region` (topology) | `location_id` | Firestore locations differ from AWS regions. |
| `hash_key` + `range_key` | document ID design | Firestore documents are shallow; "composite keys" are typically composite ID strings (`user_id__order_id`). |
| `attribute` definitions | none — Firestore is schemaless | — |
| `local_secondary_index` | composite index (requires `firestore.indexes.json` deploy) | Created out-of-Terraform. |
| `global_secondary_index` | collection-group query with composite index | Same caveat. |
| `billing_mode` | pricing tier (Standard or Enterprise) | Firestore has no per-request setting. |
| `ttl` (attribute name) | TTL Policy document, declared via separate deployment | Deploy out-of-Terraform. |
| `point_in_time_recovery` | PITR enabled on database (`pitr_enabled`) | Boolean. |
| `stream_specification` | Firestore listener / Cloud Function trigger | Different infra. |

## Field mapping (DynamoDB → Bigtable)

| `aws_dynamodb_table` | `google_bigtable_instance` / `_table` | Notes |
| --- | --- | --- |
| `name` | `name` (on both resources) | — |
| `hash_key` (`id`) | row-key column | Row key is single; partition via design |
| `range_key` (`ts`) | row-key prefix/suffix | Same key, designed into row key |
| `billing_mode = PROVISIONED` | `num_nodes` + storage | Per-instance. |
| `billing_mode = PAY_PER_REQUEST` | auto-scaling cluster | Closest fit. |
| TTL | cell timestamp + cell TTL | Schema-side concern |
| DynamoDB Streams | Bigtable Change Streams | Different infra. |

## State import — Firestore

```bash
terraform import 'google_firestore_database.example' projects/<project>/databases/<name>
```

## State import — Bigtable

```bash
terraform import 'google_bigtable_instance.example' projects/<project>/instances/<name>
terraform import 'google_bigtable_table.example' projects/<project>/instances/<instance>/tables/<table>
```

## Common gotchas

1. **Firestore and DynamoDB do not agree on consistency semantics**. DynamoDB reads can be `ConsistentRead=true`. Firestore reads are strongly consistent for `get()` on a document; collection queries are snapshot-consistent at the time of the query.
2. **GSIs become composite indexes** in Firestore. A code reading via GSI in DynamoDB WILL break in Firestore until the index is created and queries are rewritten.
3. **DynamoDB TransactWriteItems** has Firestore `runTransaction` analog. Bigtable is single-row atomic only.
4. **IoT-style workloads** (high-throughput single-key reads, time-series) prefer Bigtable. Don't pick Firestore for them.
5. **Firestore Native vs Datastore mode**: Native is the modern mode. Datastore mode is preserved for legacy `google-datastore` clients.
