---
description: "Discover and install companion Claude Code plugins from the official marketplace. Idempotent — re-running is safe."
argument-hint: "[--auto] [--list] [<plugin-name>...]"
allowed-tools: Bash(command *), Bash(test *), Bash(echo *), Bash(which *), Bash(grep *), Bash(jq *), Bash(${CLAUDE_PLUGIN_ROOT}/*), Read, Glob, Grep
model: sonnet
---

You are running `/migrate-install-plugins`. Discover and install companion Claude Code plugins that the aws-to-gcp-migrator can delegate to or work alongside.

## Companion plugin registry

The plugin recognizes the following companions. Some are **required** (the plugin cannot do its core work without them); others are **recommended** (clear value-add); others are **optional** (use-case specific).

| Plugin | Marketplace id | Why aws-to-gcp-migrator wants it | Required? |
|---|---|---|---|
| `aws-dev-toolkit` | `aws-dev-toolkit@claude-plugins-official` | `aws-explorer` (delegated by `cloud-verification-agent`) and `iac-reviewer` (delegated by `iac-migration-agent`) | **Required for soft-dep delegation** (falls back if absent) |
| `aws-transform` | `aws-transform@claude-plugins-official` | Broader AWS migration / modernization toolkit if the codebase needs `.NET` → AWS, Java upgrade, etc. | Optional |
| `aws-core` | `aws-core@claude-plugins-official` | Core AWS reference patterns, IAM, observability, serverless | Optional |
| `code-modernization` | `code-modernization@claude-plugins-official` | Legacy-code modernization recipes, security hardening, business-rule extraction | Optional |
| `plugin-dev` | `plugin-dev@claude-plugins-official` | Useful if you're extending the plugin itself | Optional |
| `caveman` | `caveman@caveman` | Communication-style compression (helps long migration sessions) | Optional |
| `mattpocock-skills` | `mattpocock-skills@claude-plugins-official` | Engineering workflows (TDD, grilling, domain modeling) | Optional |

## Modes

`/migrate-install-plugins --list` — print the registry as a table, do not install anything.

`/migrate-install-plugins` — print status of each registered plugin: `installed` / `not-installed`. Prompt the user to pick which to install. Default recommended set: `aws-dev-toolkit` (always).

`/migrate-install-plugins --auto` — install the default recommended set non-interactively. Skips `aws-dev-toolkit` if already present.

`/migrate-install-plugins <plugin-name>...` — install only the named plugins (e.g. `/migrate-install-plugins aws-dev-toolkit code-modernization`).

## Status detection

For each plugin, check if it's already installed:

```bash
INSTALLED_PLUGINS="$(jq -r '.plugins | keys[]' ~/.claude/plugins/installed_plugins.json 2>/dev/null || true)"
```

Or probe the on-disk cache:

```bash
ls ~/.claude/plugins/cache/claude-plugins-official/aws-dev-toolkit/ 2>/dev/null
```

If the plugin is already installed, skip with status `INSTALLED ✓`.

## Install method

Use the Claude Code plugin marketplace add + install flow:

```bash
# Add the marketplace (only if not already added; idempotent)
/plugin marketplace add <marketplace-id>

# Install the plugin
/plugin install <plugin-name>@<marketplace-id>
```

Or for direct cache installation:

```bash
# Resolve the official plugins marketplace
cc --plugin-dir ~/.claude/plugins/cache/claude-plugins-official/<plugin-name>/<version>
```

If neither command is available, fall back to printing the manual instructions and the GitHub URL.

## Cross-plugin verification

After installing, re-run the agent-existence check:

```bash
test -f ~/.claude/plugins/cache/claude-plugins-official/aws-dev-toolkit/*/agents/aws-explorer.md && echo "PASS aws-explorer"
test -f ~/.claude/plugins/cache/claude-plugins-official/aws-dev-toolkit/*/agents/iac-reviewer.md && echo "PASS iac-reviewer"
```

If aws-dev-toolkit was just installed, run `/reload-plugins` so the agents are registered in the active session.

## Output

Print a Markdown table:

```
## /migrate-install-plugins result

| Plugin              | Marketplace                                       | Status        | Action |
|---------------------|---------------------------------------------------|---------------|--------|
| aws-dev-toolkit     | aws-dev-toolkit@claude-plugins-official           | INSTALLED ✓   | skipped |
| code-modernization  | code-modernization@claude-plugins-official        | INSTALLED ✓   | skipped |
| aws-transform       | aws-transform@claude-plugins-official             | NOT INSTALLED | installed; run /reload-plugins |
| caveman             | caveman@caveman                                   | NOT INSTALLED | installed; run /reload-plugins |
| plugin-dev          | plugin-dev@claude-plugins-official                | NOT INSTALLED | failed — see stderr |

## Summary
- Already installed: 2
- Newly installed: 2
- Failed: 1

Next step: `/reload-plugins` then `/migrate-init` to verify.
```

## Constraints

- This command does NOT modify cloud state. It only adds Claude Code plugins.
- Idempotent — running twice is safe.
- If a plugin install fails, surface the raw stderr and continue with the rest of the registry.
- Never disable or uninstall an existing plugin without explicit user confirmation.
- Do not modify any file in the plugin tree.