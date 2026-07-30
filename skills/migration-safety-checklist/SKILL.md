---
name: migration-safety-checklist
description: Use this skill as the final review-gate run before any pre-commit edit, terraform apply, or destructive migration step in the aws-to-gcp-migrator plugin. Use when the user asks "is this safe to commit", "have we checked everything", "run the safety checklist", or when preparing a change for human approval. Use when reviewing plan output, before deleting AWS-side state, before importing resources, before any cutover, and at every human-in-the-loop checkpoint.
---

# Migration Safety Checklist

This is the **review gate** every workflow applies before committing a change. Each item maps to a concrete tool call, with PASS / FAIL semantics stated explicitly. No fuzzy "looks good"; either the tool reports the condition or the gate fails.

## How to apply this checklist

Run every item below in order. Do not skip. If any item FAILS, do not commit — report the failure, fix, then re-run from that item.

A copy-pasteable summary lives in `references/checklist-card.md` — print that into the working transcript before the agent replies to the user with a "ready to commit" message.

## Master checklist

### 1. Qartez blast radius — has been called and acknowledged?

- **PASS condition**: `qartez_impact` was called for the file(s) being changed, the response was logged, and the result was **explicitly acknowledged** (read and summarized in the transcript).
- **FAIL condition**: `qartez_impact` not called for the file, or response present but not summarized in the transcript.
- **Tool call**: `qartez_impact(file_path="<path>", change_kind="<rename|edit|delete|move>")` — replace `<path>` with the absolute path; `<change_kind>` from the list. The plugin includes a `qartez-guard` PreToolUse hook that will BLOCK the edit if the file is in a high-blast-radius set. If the hook blocks, this item automatically FAILS — fix the issue first (write a comment explaining the change, or split the change).

### 2. Repowise risk — is the file flagged as a hotspot?

- **PASS condition**: `get_risk` was called on the file; if returned risk level is **HIGH**, the change has explicit human acknowledgement in the transcript.
- **FAIL condition**: `get_risk` returns HIGH and no human acknowledgement.
- **Tool call**: `get_risk(file_path="<path>")` — if the response is missing keys or errors out, FAIL — investigate before proceeding.

### 3. Tests covering the change

- **PASS condition**: `qartez_test_gaps` was called and the file(s) being changed have at least one associated test (qartez reports ≥ 1 test linked, or you grep'd the repo and found one).
- **FAIL condition**: file has no associated test AND the change is not test-only (e.g. is changing a runtime behavior).
- **Tool call**: `qartez_test_gaps(file_path="<path>")` — read the response. If linked tests = 0, FAIL.

### 4. Architectural decision — does this contradict a `get_why` result?

- **PASS condition**: `get_why` was called for the module or symbol being changed. The change does NOT contradict the documented "why". If it does contradict, **the assistant has surfaced the contradiction** to the user and gotten explicit acknowledgement.
- **FAIL condition**: `get_why` not called, OR it WAS called and contradicts the change without acknowledgement.
- **Tool call**: `get_why(symbol_or_path="<symbol-or-path>")` — use a symbol like `module:foo` or a file path; both work.

### 5. Cloud-side target live-confirmed to exist?

- **PASS condition**: For every GCP-side resource being referenced or about to be `terraform import`-ed, a read-only confirmation has been logged:
  - `gcloud storage buckets describe gs://<bucket> --project <project>` (for GCS)
  - `gcloud pubsub topics describe <name>` (for Pub/Sub)
  - `gcloud sql instances describe <name>` (for Cloud SQL)
  - `gcloud run services describe <name>` (for Cloud Run)
  - etc.
- **FAIL condition**: GCP resource not yet provisioned, OR the read-only check failed.
- **Tool call**: depends on resource type. Prefer the MCP servers in priority order:
  - `storage-mcp` for GCS (`list_buckets`, view_iam_policy)
  - `gcloud-mcp` for everything else (`run_gcloud_command -- gcloud storage ...` or `-- gcloud compute ...`)
  - `aws-mcp` for confirming AWS-side teardown is OK (call `aws s3api head-bucket` etc., but only AFTER migration)

### 6. Human approval — typed "approve" / "yes" / "lgtm"?

- **PASS condition**: After the agent emits the diff summary, the **next** transcript line from the user contains an explicit word: `approve`, `approved`, `yes`, `y`, `lgtm`, `ship it`, `go ahead`. (Phrases like "looks good" or "ok" do NOT count — state this and re-prompt.)
- **FAIL condition**: No explicit approval in transcript.
- **Tool call**: N/A — this is a transcript grep. If you do this manually, you risk being wrong. **Do not skip**.

### 7. No hand-edited `.tfstate`

- **PASS condition**: For any Terraform-related change, `git diff .tfstate 2>/dev/null | head` returns **empty**. No edits to `.tfstate`, `.terraform.tfstate.backup`, or `terraform.tfstate.d/*.tfstate`.
- **FAIL condition**: Any diff against state files.
- **Tool call**: `git status -- terraform.tfstate terraform.tfstate.backup .terraform.tfstate.d/` — if anything reports as modified or untracked, FAIL. The correct path is `terraform state mv`, `terraform state rm`, or `terraform import` — never hand-edit.

### 8. No CDN flip / no DNS flip in same change

- **PASS condition**: The change set does NOT include both code-side and traffic-side changes for cutover (no Route 53 / Cloud DNS records modified in the same commit as code).
- **FAIL condition**: Bundle includes record updates alongside code changes.
- **Tool call**: `git diff --name-only HEAD~1..HEAD | grep -E '(dns|route53|records|cdn)'` — if any output AND there are code files, FAIL. (For new repos, the equivalent: the conversation mentions DNS / CDN change AND code in the same turn — pause and split.)

### 9. Idempotency — the change can be re-applied

- **PASS condition**: The change uses Terraform / IaC semantics such that re-running `terraform apply` does NOT create duplicates. Specifically: imports have already happened for adopted resources, and no `.tf` block is duplicated.
- **FAIL condition**: `terraform plan` on a re-run produces a `create` action for an already-existing resource.
- **Tool call**: `terraform plan -detailed-exitcode` and inspect the JSON output for `create` actions against resources that already exist on the cloud side.

### 10. Quota / limit check on the destination

- **PASS condition**: For migrations that **write to GCP** at non-trivial scale, a quota check is logged:
  - `gcloud compute project-info describe --project=<project>` (quotas shown for compute)
  - For storage: `gcloud storage buckets describe --all` (object count quota awareness)
  - For Pub/Sub: ack-deadline / publish-rate quota requests if needed.
- **FAIL condition**: Quota unknown and the change scales into a new region / class.
- **Tool call**: `gcloud-mcp` `run_gcloud_command -- gcloud compute project-info describe --format=json` — read the QUOTAS section.

## Item ordering rationale

Items 1–4 are static-analysis gates (cheap, read-only). Items 5–7 are state gates (state file + cloud). Items 8–10 are operational gates (idempotency, scale). Running static first lets you reject a bad change before spending tokens on a cloud read.

## When to skip items

| Item | Skip if |
| --- | --- |
| 1. qartez_impact | File is **brand-new** and has zero references — qartez_impact on a new file is fine to skip; just note it. |
| 2. get_risk | File is **brand-new**. |
| 3. test gaps | Change is **pure docs** (`*.md` change only). Still useful but FAIL becomes "investigate". |
| 4. get_why | Module has no documented decisions. Run with a fallback — query a parent module. |
| 5. cloud confirm | Change is pure-code, no AWS/GCP resource touched (rare in this plugin). |
| 6. human approval | Agent is running in non-interactive autonomous mode and the user pre-approved the broad action — but **always still ask** when uncertain. |
| 7–10 | Code-only doc/types/skill change — none apply. |

## Failure recovery pattern

For every FAIL:

1. Stop. Do not proceed to apply/commit.
2. Log which item failed and why.
3. Surface to the user as a numbered list.
4. Recommend a fix path.
5. Wait for acknowledgement before retrying.

## Printable card

See `references/checklist-card.md` for a single-line-per-item version to inline into the assistant's final message to the user.
