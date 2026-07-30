# RDS ↔ Cloud SQL / AlloyDB

## API shape differences

| AWS RDS | Cloud SQL | AlloyDB (Postgres) |
| --- | --- | --- |
| DB Instance | Primary instance + replicas | Primary + read pool |
| Multi-AZ (HA) | HA (regional, automatic failover) | HA (regional, automatic failover) |
| Read replicas (cross-region) | Cross-region read replicas | Cross-region read replicas |
| Parameter group | Database flags | PostgreSQL params (closer to RDS) |
| Subnet group | VPC + private IP | VPC + private IP |
| Security group | VPC firewall rules + authorized networks | Same |
| Performance Insights | Query insights (Cloud SQL) / AlloyDB query insights | Same (more detailed) |
| Automated backups | Automated backups + point-in-time recovery | Same |
| Maintenance window | Maintenance window | Same |
| IAM DB auth (MySQL/Postgres) | IAM DB auth (limited engine support) | IAM DB auth via AlloyDB Auth Proxy |
| RDS Proxy (connection pool) | Cloud SQL Auth Proxy + Connection Pooling (pgbouncer) | AlloyDB has built-in connection pool |
| Engine: MySQL/Postgres/MariaDB/SQL Server/Oracle | MySQL/Postgres/SQL Server (now) | Postgres only |
| KMS encryption | CMEK + default Google-managed | Same |

## Auth model differences

- RDS IAM: instance profile attached to EC2 host or via RDS Proxy with IAM auth.
- Cloud SQL: workload identity federation OR service account for Cloud SQL Auth Proxy. Cloud SQL also supports IAM DB auth for short-lived tokens.
- Network auth: RDS security groups (stateful, allow-listed rules); GCP VPC firewall (stateful, allow-listed) + Cloud SQL requires authorized network OR private IP.

## Known gotchas

1. **Engine parity is not 1:1**. RDS supports Oracle and SQL Server (broadly). Cloud SQL supports MySQL, Postgres, and (since 2024) SQL Server. **Oracle is not available**. Plan a re-platform.
2. **Parameter group = DB flags (Cloud SQL)**. Many flags map; some AWS-specific flags (e.g. `rds.*`) have no equivalent. List the user's parameter group, check each flag, surface the gap.
3. **Multi-AZ ≠ multi-region**. RDS Multi-AZ deployments fail over within region. Cloud SQL HA is also within region. Cross-region HA needs a different design (read replicas + IP failover or third-party tools).
4. **Maintenance window semantics**: RDS requires a window; Cloud SQL has a similar window, but **some maintenance requires self-service instance recreation** — surface this.
5. **IAM database auth**: RDS offers it for MySQL 8 and Postgres 10+. Cloud SQL supports it for Postgres only (and only with the Auth Proxy or direct native token). For MySQL on Cloud SQL, use the SQL Auth Proxy with service-account JSON.
6. **Quota: storage auto-resize**: Cloud SQL has `disk_autoresize`; behavior differs from RDS storage auto-scaling — Cloud SQL alerts then grows, RDS scales automatically. Verify the user knows.
7. **Connection limits**: Cloud SQL default max connections = RAM-dependent. Postgres default settings use 90% of memory for connections. **If migrating a high-concurrency workload**, tune `max_connections` to match.
8. **Cross-region replication lag**: Cloud SQL cross-region replica lag is typically <100ms, but writeable primary with replicas-as-readable differs in failover semantics from Aurora. State this plainly.
9. **AlloyDB ≠ Postgres 1:1**. AlloyDB is a "Postgres-compatible" engine that adds columnar engine and precomputed results. Replication is **two-way (read-write)** to primary. This is NOT vanilla Postgres and may break Postgres-specific tooling that assumes vanilla behavior.

## IaC conversion

- `aws_db_instance` → `google_sql_database_instance` (Cloud SQL) or `google_alloydb_instance` (AlloyDB).
- `aws_db_subnet_group` → VPC + private service access config.
- `aws_security_group` for DB → VPC firewall rule.
- Parameter group → `database_flags` on the instance resource.
