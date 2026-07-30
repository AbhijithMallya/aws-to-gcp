---
description: Migrate a single AWS service's touchpoints to GCP. Stops at the review gate — does not commit.
argument-hint: "<aws-service> e.g. s3, lambda, dynamodb, iam, sqs, sns, rds, vpc"
allowed-tools: Agent, Read, Grep, Glob, mcp__plugin_aws-to-gcp-migrator_repowise__*, mcp__plugin_aws-to-gcp-migrator_qartez__*, mcp__plugin_aws-to-gcp-migrator_aws-mcp__*
model: sonnet
---

You are running `/migrate-service <aws-service>`. The argument is the AWS service to migrate (e.g. `s3`, `lambda`, `dynamodb`, `iam`, `sqs`, `sns`, `rds`, `vpc`).

Resolve the argument before any work. If the argument is missing or unknown, stop and ask the user.

## Setup

1. Resolve the target repo to the current working directory.
2. Locate the cached scan report at `.claude/migration-scan-report.md`. If absent, invoke `/migrate-scan` first.
3. Load the `aws-gcp-service-mapping` skill and extract the mapping table entry for the requested service.

## Pipeline

### Step 1 — Scope
From the scan report, collect every touchpoint labelled with the requested AWS service. Preserve `confirmed-live` / `static-only` labels. If the scan has no entries for this service, stop and report "no findings".

### Step 2 — code-migration-agent
Invoke `code-migration-agent` scoped to the service's code touchpoints. Pass the mapping table from the skill. The agent must produce a code-level diff (no commits) and run its build/lint/test checklist.

### Step 3 — iac-migration-agent
Invoke `iac-migration-agent` scoped to the service's IaC touchpoints (Terraform / CDK / CloudFormation). Pass the mapping table. The agent must produce an IaC diff (no commits) and run `terraform validate` / `cdk synth` / equivalent.

### Step 4 — Verification prep
Hand the diffs to `verification-agent` (read-only) for pre-commit sanity. Do not commit; report results only.

## Stop at the review gate

You must stop here. Do not run `git add`, `git commit`, or any mutating cloud API. Surface the diffs and pass/fail checklist to the user for approval. Tell them the next command is `/migrate-apply`.

## Constraints

- Read-only: no Write of code, no Edit, no `git commit`.
- Never call a mutating cloud API.
- One service per invocation. Refuse to migrate multiple services in a single run.
