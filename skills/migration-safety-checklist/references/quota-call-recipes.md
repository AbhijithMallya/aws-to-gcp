# Quota-call recipes for the safety checklist

Pre-baked commands for item 10 of the safety checklist. Pick the one that matches the resource being created.

## Compute (Cloud Run / GCE / GKE)

```bash
gcloud compute project-info describe --project=<project> --format=json
```

Look at `quotas` — fields of interest:
- `CPUS`: total vCPU per region
- `CPUS_ALL_REGIONS`: total vCPU globally
- `INSTANCES`: VM limit
- `STATIC_ADDRESSES`: external IP limit (Cloud Run sometimes bumps this)
- `IN_USE_ADDRESSES`

## Cloud SQL

```bash
gcloud sql instances list --project=<project> --format=json
gcloud beta sql operations list --project=<project> --limit=1
```

Cloud SQL has no per-quota tunables in the same way; verify that the new instance does not exceed the regional `instances` quota (default 100 per region).

## Pub/Sub

```bash
gcloud pubsub subscriptions list --project=<project>
gcloud pubsub topics list --project=<project>
```

For throughput concerns, Pub/Sub publishes per region at default 6,000 msg/s. Lift via `gcloud pubsub quotas` (currently exposed only via support request for higher tiers).

## Cloud Storage

```bash
gcloud storage buckets list --project=<project>
gcloud storage buckets describe gs://<bucket> --project=<project>
```

Per-bucket write rate is region-dependent; default 1000 obj/s; raise via support ticket.

## Networking (VPC)

```bash
gcloud compute networks list --project=<project>
gcloud compute firewall-rules list --project=<project>
```

Default quota:
- VPCs per project: 5 in some regions, 15 globally
- Firewall rules per VPC: 200 (default)
- Routes per VPC: 200 (default)

## Use the gcloud-mcp server

The plugin ships `gcloud-mcp` (run_gcloud_command). Prefer that over raw `bash`:

- Preferred: `gcloud-mcp` `run_gcloud_command` with `command_name = "gcloud"`, `args = ["compute", "project-info", "describe", "--project=..."]`
- Fallback: `mcp__plugin_aws-core_aws-mcp__run_script` only when gcloud-mcp denies the call.

All quota-check calls are read-only and safe to run.
