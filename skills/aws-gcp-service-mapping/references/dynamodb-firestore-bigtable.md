# DynamoDB ↔ Firestore / Bigtable

This is the highest-leverage decision in any DynamoDB migration. Wrong pick = costly rewrite.

## Decision tree

```
Is the access pattern PRIMARY KEY lookup with predictable GSIs?
├── Yes (single-digit ms reads, >10K QPS per table) → Bigtable
└── No
    Is the data document-shaped (varied fields per record, mobile/web clients)?
    ├── Yes → Firestore (Native mode)
    └── No → Cloud SQL (relational) or Firestore still (datastore mode)
```

## API shape differences

| AWS DynamoDB | Firestore (Native) | Bigtable |
| --- | --- | --- |
| Table | Collection (within DB) | Table (within instance) |
| Item (JSON-typed) | Document (typed fields) | Row (within column family) |
| Partition key | Document ID OR a field | Row key (one per row, lexicographic) |
| Sort key | Field with sort (NOT first-class) | Row key prefix |
| GSI / LSI | Composite / collection-group queries (limitations apply) | None — design row keys to avoid them |
| Streams | Listener (real-time) | Change Streams (real-time) |
| Strongly consistent reads by default? | No — `get(GetOptions.SOURCE_BACKUP)` or commit-version read | Always strongly consistent |
| TransactWrite | `runTransaction` | Single-row atomic mutation only |
| Capacity modes (provisioned / on-demand) | Pricing per read/write/document | Pay per node, hours |
| TTL | TTL via background process | TTL via cell timestamp |

## Auth model differences

- DynamoDB: IAM action `dynamodb:Query`, `dynamodb:GetItem`, `dynamodb:PutItem`. Role attached to user or service.
- Firestore: IAM roles `roles/datastore.user` (data access) + `roles/firebase.rulesAdmin` only for rules; **per-user data access rules are Firestore Security Rules**, not IAM.
- Bigtable: `roles/bigtable.user` binding on the instance, then connect via client lib with creds.

## Known gotchas

1. **DynamoDB "strongly consistent by default" vs Firestore "eventually consistent"**: DynamoDB supports `ConsistentRead=true` on query. Firestore SDK reads are strongly consistent by default (the **read consistency model differs from DynamoDB** — Firestore is consistent for `get()`, but queries return results at the time of query snapshot). If the user relies on read-your-own-write via query, confirm behavior.
2. **GSI vs collection-group query**: DynamoDB GSI can project any attribute; Firestore composite indexes must be created in advance, with field ordering and equality-then-inequality constraint. Listing unindexed query patterns will silently fail — surface this risk.
3. **Cost scale**: DynamoDB on-demand ≈ $1.25 per million write units, $0.25 per million read units. Firestore ≈ $0.18 per 100K reads, $0.18 per 100K writes. Bigtable pay-per-node. Different cost units — model before migrating.
4. **Quota/limit**: DynamoDB hard limit: 40K reads + 40K writes per second per partition (effectively). Bigtable hard limit: design-dependent, often >100K QPS per node. Firestore: 10K writes/s per single document (quota).
5. **Single-row transactions**:
   - DynamoDB `TransactWriteItems` up to 100 items in one transaction.
   - Firestore `runTransaction` blocks retry; writes within a transaction fail as a unit.
   - Bigtable single-row mutation only (use Dataflow for cross-row).
6. **Streams alignment**: DynamoDB Streams → Lambda is a common pattern. Firestore real-time listeners → trigger Cloud Function directly. Bigtable Change Streams → Dataflow.
7. **Time-to-live vs auto-delete**: Both support TTL, but the rules (timestamp field) differ — DynamoDB accepts epoch; Firestore expects a Date; Bigtable uses cell microsecond timestamp.
8. **Native mode vs Datastore mode**: Firestore Native mode (newer) recommended. Datastore mode exists for legacy compatibility. Tell the user to pick Native.

## IaC conversion

`aws_dynamodb_table` → `google_firestore_database` (with collection-group indexes declared as composite indexes in code) OR `google_bigtable_instance` + `google_bigtable_table`.

For multi-region DynamoDB global tables → Firestore multi-region (Native mode, configured at DB creation).
