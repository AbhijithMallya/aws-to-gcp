# Repowise ↔ Qartez quickref

Printable, copy-paste cheat sheet for inline use.

```
Question                                       | Tool
---------------------------------------------- | ---------------------------------
What does this repo do?                        | repowise get_overview
Free-text Q&A about the codebase               | repowise get_answer
Show me docs for module X                      | repowise get_context
Find the definition of symbol X                | repowise get_symbol (or Pyright first)
Free-text grep across the codebase             | repowise search_codebase
Why is this file designed this way?           | repowise get_why
Is this file risky to change?                  | repowise get_risk
Is this code dead/unused?                      | repowise get_dead_code
Module health score                            | repowise get_health

What will break if I edit X?                   | qartez qartez_impact  (FIRST CALL)
Rename symbol X → Y across repo                | qartez qartez_rename  (preview first)
Move file/symbol X                              | qartez qartez_move    (preview first)
Swap symbol definition                          | qartez qartez_replace_symbol (preview first)
Hotspots (PageRank)                             | qartez qartez_hotspots
Find clones of this block                       | qartez qartez_clone
Module boundaries                               | qartez qartez_boundary
Test coverage gaps + linked tests              | qartez qartez_test_gaps
Co-change candidates                            | qartez qartez_cochange
Symbol outline / call graph                     | qartez qartez_outline
```

## Tie-breaker

When both could answer, prefer Qartez for anything that ends in an apply-capable edit (it ships with `qartez-guard` hook + preview-first semantics). Prefer Repowise for research questions.

## Resolution order (Python symbol lookup)

1. Pyright LSP
2. Qartez / Repowise
3. Web search (last resort; must be disclosed)

## Anti-patterns

- Calling `search_codebase` after a `get_symbol` for the same lookup.
- Calling `qartez_impact` and `qartez_cochange` for the same change (impact returns co-change).
- Calling `get_overview` on every refactor (do it once per repo).
- Calling these tools for cloud-side verification — use `gcloud-mcp` / `storage-mcp` / `aws-mcp`.
