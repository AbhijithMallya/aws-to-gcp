# `aws_rds_instance` / `aws_db_instance` → `google_sql_database_instance`

This is the engine-by-engine migration. Cloud SQL covers MySQL/Postgres/SQL Server (Cloud SQL Enterprise only). RDS Oracle, Aurora-MySQL, or DB2 are NOT supported; plan a re-platform for those.

## Resource block — minimal (Postgres)

```hcl
# Before (AWS)
resource "aws_db_instance" "example" {
  identifier              = "example"
  engine                  = "postgres"
  engine_version          = "15.4"
  instance_class          = "db.t3.medium"
  username                = "admin"
  password                = var.db_password
  storage_type            = "gp3"
  allocated_storage       = 100
  storage_encrypted       = true
  kms_key_id              = aws_kms_key.example.arn
  multi_az                = true
  db_subnet_group_name    = aws_db_subnet_group.example.name
  vpc_security_group_ids  = [aws_security_group.example.id]
  backup_retention_period = 14
  backup_window           = "07:00-09:00"
  maintenance_window      = "Mon:00:00-Mon:03:00"
  skip_final_snapshot     = false
  parameter_group_name    = aws_db_parameter_group.example.name
}

# After (Google)
resource "google_sql_database_instance" "example" {
  name             = "example"
  project          = var.project_id
  region           = var.region
  database_version = "POSTGRES_15"

  settings {
    tier = "db-custom-2-7680"  # 2 vCPU / 7.5 GB — closest to db.t3.medium
    availability_type = "REGIONAL"  # equivalent to multi_az=true

    disk_type         = "PD_SSD"
    disk_size         = 100
    disk_autoresize   = true

    backup_configuration {
      enabled                        = true
      start_time                     = "07:00"
      point_in_time_recovery_enabled = true
      transaction_log_retention_days = "14"
    }

    maintenance_window {
      day  = 1
      hour = 0
    }

    database_flags {
      name  = "log_min_duration_statement"
      value = "1000"
    }

    ip_configuration {
      ipv4_enabled    = false
      private_network = google_compute_network.vpc.id
    }

    user_labels = {
      environment = "prod"
    }
  }

  deletion_protection = true
}
```

## Field mapping

| `aws_db_instance` | `google_sql_database_instance` | Notes |
| --- | --- | --- |
| `identifier` | `name` | — |
| `engine` | `database_version` | e.g. `POSTGRES_15`, `MYSQL_8_0` |
| `engine_version` | suffix on `database_version` | "15.4" → `POSTGRES_15`. GCP chooses patch. |
| `instance_class` | `settings.tier` | T-shirt sizes differ — see tier table |
| `username` | `root_password` + `user` block | Two-tier credentialing |
| `password` | `root_password` (sensitive) | — |
| `allocated_storage` | `settings.disk_size` (GB) | — |
| `storage_type = "gp3"` | `settings.disk_type = "PD_SSD"` or `PD_HDD` | — |
| `storage_encrypted` (KMS) | `settings.disk_autoresize` + CMEK on instance | Use `encryption_key_name` (CMEK resource name) |
| `multi_az` | `settings.availability_type = "REGIONAL"` | "ZONAL" for single-zone |
| `subnet_group_name` | `settings.ip_configuration.private_network` | Plus private service access setup. |
| `vpc_security_group_ids` | `settings.ip_configuration` plus VPC firewall rules outside | VPC firewall is the SG analog. |
| `backup_retention_period` | `settings.backup_configuration.transaction_log_retention_days` | Cloud SQL handles retention vs transaction log differently |
| `maintenance_window` | `settings.maintenance_window { day, hour }` | Day is 1=Mon…7=Sun |
| `parameter_group_name` | `settings.database_flags { name, value }` | Inline flags |
| `performance_insights_enabled` | `settings.user_labels` + query insights via cloud console | No Terraform toggle |
| `deletion_protection` | `deletion_protection` | Boolean |
| `skip_final_snapshot` | `deletion_protection = false` and rely on default | No direct equivalent |
| `kms_key_id` | `encryption_key_name` | Resource name of CMEK key |

## Tier translation

| AWS `instance_class` | GCP `tier` (approx) |
| --- | --- |
| db.t3.micro | db-f1-micro |
| db.t3.small | db-g1-small |
| db.t3.medium | db-custom-1-3840 (1 vCPU, 3.75 GB) |
| db.t3.large | db-custom-2-7680 (2 vCPU, 7.5 GB) |
| db.r5.large | db-custom-4-15360 |
| db.r6g.xlarge | db-custom-8-30720 |

The exact mapping requires sizing — flag the user that you'll close, not match, the instance class.

## Live-confirm before import

```bash
gcloud sql instances describe <name> --project <project>
```

## State import

```bash
terraform import 'google_sql_database_instance.example' projects/<project>/instances/<name>
```

## Common gotchas

1. **No Oracle / no SQL Server Enterprise** — plan engine swap.
2. **Flag parity is not 1:1.** RDS parameter groups often have `rds.*` flags that don't exist in GCP. Spot-check every flag used in production.
3. **CMEK requires the KMS key to live in the same region as the SQL instance**, AND the Cloud SQL service agent (typically `serviceAccount:service-<project-number>@gcp-sa-cloud-sql.iam.gserviceaccount.com`) needs `roles/cloudkms.cryptoKeyEncrypterDecrypter` on the KMS key.
4. **Maintenance window**: requires instance recreation for some upgrades. Acceptable, but don't promise "no downtime".
5. **Public IP** (`ipv4_enabled = true`) requires `authorized_networks { value = "<ip>" }`. Best practice: `private_network`.
6. **`deletion_protection = true`** blocks destruction even via `terraform destroy`. Document and override with `terraform destroy -target=...` only when intentional.

## Cross-region HA

RDS Multi-AZ within region ≠ Cross-Region. For cross-region HA on Cloud SQL, set up a read replica in another region and a failover orchestrator (Datastream / Cloud SQL HA features differ from Aurora). Surface explicitly — do not let the user assume HA.
