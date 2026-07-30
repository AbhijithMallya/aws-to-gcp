---
name: repowise-qartez-usage
description: Use when the agent needs to look up a symbol, find blast radius for a change, discover test gaps, search the codebase, or get risk/health for code being migrated. Use when picking between Repowise (research) and Qartez (mechanical refactor with safety guard). Use when an answer needs either "why does this work this way" or "what will this break" — the two services overlap enough that this skill exists to prevent wasted calls.
---

# Repowise vs Qartez — which tool to call

Repowise and Qartez answer overlapping questions. Wasted calls happen when an agent uses one when the other is better. This skill enforces a clear split.

## TL;DR rule

- **Repowise** = research questions. "Why does this work this way?" / "Show me the docs." / "Where is X used?" / "Is this code risky?"
- **Qartez** = refactor questions + safety. "What will this break?" / "Rename X to Y." / "Show me hotspots." / "Move this file." / "Are there tests?"

When the question ends in **an actual file edit**, prefer Qartez (it has apply-capable tools with preview-first semantics, plus a `qartez-guard` PreToolUse hook for high-blast-radius files).

When the question is **read-only research**, prefer Repowise.

## Decision tree

```
Is the answer a file edit (rename/move/replace)?
├── Yes → Qartez (apply-capable, preview-by-default)
└── No — answer is information?
    Does the agent need real-time blast radius (PageRank, refactoring, co-change)?
    ├── Yes → Qartez
    └── No — agent needs design history, doc context, dead code, risk level?
        └── Repowise
```

## Repowise — what each tool is for

Repowise is the documentation / history / health side. Pure static analysis on the Python-graph.

| Tool | When to call |
| --- | --- |
| `get_overview` | "What does this repo do at a high level?" / "Give me a lay of the land." |
| `get_answer` | "Ask a one-shot question about the codebase" — short-form Q&A, broader than `get_context`. |
| `get_context` | "Show me the generated docs / context for this file or symbol." Use when the user asks "what's in this module". |
| `get_symbol` | "Find the definition of a symbol." — code lookup by name with file:line and bytecode-aware resolution. |
| `search_codebase` | "Free-text search across the codebase." |
| `get_risk` | "How risky is this file to change?" — defect prediction based on churn, complexity, ownership. |
| `get_why` | "Why was this designed this way?" — architectural decision records (ADRs) and similar. |
| `get_dead_code` | "What's unused?" — dead-code detection across the Python graph. |
| `get_health` | "How healthy is this module?" — broader health metric (churn, complexity, defects over time). |

## Qartez — what each tool is for

Qartez is the semantic code graph + apply-capable refactor. Rust binary, stdio MCP. PageRank map of the repo, blast-radius impact, and apply-capable edit tools.

| Tool | When to call |
| --- | --- |
| `qartez_impact` | "What will break if I change this file?" — blast radius. **First call before any non-trivial edit.** |
| `qartez_rename` | "Rename symbol X to Y across the repo." Apply-capable with preview-first semantics. |
| `qartez_move` | "Move this file/symbol." Apply-capable. |
| `qartez_replace_symbol` | "Swap this symbol's definition." Apply-capable. |
| `qartez_hotspots` | "Where are the PageRank hotspots?" |
| `qartez_clone` | "Find clones of this block." |
| `qartez_boundary` | "Show module boundaries." |
| `qartez_test_gaps` | "Which untested branches / paths do I need to cover?" — surfaces linked tests; lack of linked tests is the gate for the safety checklist. |
| `qartez_cochange` | "What typically changes when this file changes?" |
| `qartez_find` / `qartez_read` / `qartez_outline` | "Find me code / read it / outline the structure" — low-level navigation. |

The plugin includes a `qartez-guard` PreToolUse hook that intercepts edits to high-blast-radius files. Use Qartez for the analysis because the hook depends on Qartez's response.

## Conflict — both can answer the question, which to call?

| Question | Use | Reason |
| --- | --- | --- |
| "What's the blast radius of editing `foo.py`?" | **Qartez** `qartez_impact` | Computes symbol-level PageRank-style impact with co-change and clone neighbors. |
| "Find me the definition of `bar`" | **Repowise** `get_symbol` | Symbol lookup; cheaper than Qartez. |
| "Why is this file written this way?" | **Repowise** `get_why` | Architectural decisions / ADRs. |
| "Show me the docs for module X" | **Repowise** `get_context` / `get_overview` | Generated docs. |
| "Is this file risky to touch?" | Either; default **Repowise** `get_risk` | Risk model is rich; cheaper for single-file reads. |
| "Rename X to Y across the repo" | **Qartez** `qartez_rename` | Apply-capable + preview-first. Repowise can't do this. |
| "What tests cover this function?" | **Qartez** `qartez_test_gaps` | Test-gap analysis + linked tests in one call. |
| "Co-change candidates for this file" | **Qartez** `qartez_cochange` | Repowise has a similar concept but Qartez is more precise for refactoring. |
| "Hotspots in the repo" | Either; default **Qartez** `qartez_hotspots` | Better PageRank math; Repowise has health but different model. |
| "Is X dead code?" | **Repowise** `get_dead_code` | Purpose-built; Qartez doesn't have a 1:1. |
| "Where's the test for X?" | **Qartez** `qartez_test_gaps` | One call, returns gaps + linked tests. Repowise `search_codebase` is a fallback. |
| "Symbol semantics — what does this call?" | **Qartez** `qartez_outline` | Function-call structure. Repowise `get_symbol` if it's just definition. |

## Strict Python symbol-resolution order (plugin spec §2)

When asked "where is X defined" in a Python codebase, follow this order:

1. **Pyright LSP** — type-aware, project-aware, semantic. Best for resolving references and type-hint disagreements. Use `pyright-lsp` (not part of the Repowise/Qartez pair, but the spec mandates this goes first).
2. **Qartez / Repowise** — code-graph fallback. After Pyright says something is undefined or absent, fall back.
3. **Web search (WebSearch / WebFetch)** — last resort. **Always disclose the fallback in the assistant's reply** ("Pyright and Qartez had no record; this answer was synthesized from web search and the explanation may be inaccurate."). The user can then decide whether to trust it.

Never jump steps. The user trusts the migration; failing the resolution order means the user gets false confidence.

## When NOT to call Repowise or Qartez

- **Simple file reads** — `Read` tool beats `search_codebase` for a known path.
- **Git grep / `git log`** — for change history; these tools don't help.
- **Cloud-side verification** — that's `gcloud-mcp` / `storage-mcp` / `aws-mcp`, not Repowise/Qartez.

## Wasted-call patterns to avoid

1. Calling `search_codebase` and `get_symbol` for the same lookup — start with `get_symbol`.
2. Calling both `qartez_impact` AND `qartez_cochange` for the same change — `qartez_impact` returns co-change info.
3. Calling `get_overview` before every refactor — call it once per repo, then use focused tools.
4. Calling `qartez_test_gaps` after every read — call once per file you're about to change.
5. Calling `get_why` when the user just asked "what does this file do" — that's `get_context`.

## What each server is **not** for

- **Repowise** is not a refactor tool. It cannot edit files. If the answer needs an apply, use Qartez.
- **Qartez** is not a doc engine. It doesn't return ADR / generated docs. If the answer needs prose explanation, use Repowise.
- **Neither** is a cloud tool. They don't know what's running on AWS/GCP. Use `aws-mcp`, `gcloud-mcp`, `storage-mcp`.

## Reference

- `references/qartez-repowise-quickref.md` — printable cheat sheet for the inline transcript.
