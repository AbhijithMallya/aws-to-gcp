# Migration Safety Checklist — inline card

Print this block at the end of every "ready to commit" assistant message in this plugin. Tick only when the verification ran.

```
Migration safety checklist:
[1] Qartez impact called?         — qartez_impact(file_path, change_kind) — PASS/FAIL
[2] Repowise risk called?         — get_risk(file_path)                — PASS/FAIL
[3] qartez_test_gaps called?      — qartez_test_gaps(file_path)        — PASS/FAIL
[4] get_why called?               — get_why(symbol_or_path)            — PASS/FAIL
[5] GCP target live-confirmed?    — gcloud / storage-mcp read          — PASS/FAIL
[6] User typed explicit approve?  — transcript grep                    — PASS/FAIL
[7] No hand-edited .tfstate?      — git status state files             — PASS/FAIL
[8] DNS / cutover split from code?— git diff --name-only               — PASS/FAIL
[9] Re-apply is idempotent?       — terraform plan -detailed-exitcode  — PASS/FAIL
[10] Quota check logged?          — gcloud project-info describe       — PASS/FAIL
```

Tick the box, run the verification (don't lie), and re-state any FAIL item with the fix you intend to take.
