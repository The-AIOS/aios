---
tags:
  - moc
  - aios
  - backup
  - index
created: 2026-03-02
updated: 2026-03-27
type: index
---
# Vault Commands — Index

> Source of truth for all the vault command files (this folder: `plugins/aios/commands/`). Synced to plugin marketplace + cache.
> Marketplace: `~/.claude/plugins/marketplaces/the-aios/plugins/aios/commands/`
> Cache: `~/.claude/plugins/cache/the-aios/aios/<installed-version>/commands/`

---

## Daily

| Command | What it does |
|---------|-------------|
| [[today]] | Morning plan — reads vault, writes today's daily note |
| [[close-session]] | Lightweight session capture — wins, learnings, open threads |
| [[close-day]] | Evening capture — done, learned, unresolved, observed |

## Weekly

| Command              | What it does                                      |
| -------------------- | ------------------------------------------------- |
| [[7plan]]            | Weekly strategy across all ventures               |
| [[drift]]            | Asks about the gaps in your notes: what you started and haven't come back to |
| [[weekly-learnings]] | Consolidate week's daily notes into summary       |

## Bi-weekly

| Command | What it does |
|---------|-------------|
| [[graduate]] | Promote half-formed daily ideas to permanent notes |
| [[emerge]] | Surface patterns implied by the vault but never written |

## Monthly

| Command | What it does |
|---------|-------------|
| [[compact]] | Digest + zip previous month's snapshots and role logs |

## As needed

| Command          | What it does                                                                     |
| ---------------- | -------------------------------------------------------------------------------- |
| [[ideas]]        | Grounded idea report — tools, content, connections                               |
| [[ghost]]        | Answer a question in the owner's voice                                           |
| [[challenge]]    | Steel-man your current thinking                                                  |
| [[trace]]        | Track how an idea evolved over time                                              |
| [[connect]]      | Find cross-domain bridges in the vault                                           |
| [[prospect]]     | Mine the vault for unnamed opportunities — blind multi-lens sweep, ranked argued menu |
| [[uninstall]]    | Remove AIOS from this machine: inventory, a confirmed step at a time, the vault last, the provider checklist |
| [[defenses]]     | How guarded this AIOS is, Standard or Raised, enforced by Claude Code's settings; both directions say what changes, then ask (`--status`, `--raised`, `--standard`, `--dry-run`) |
| [[card]]         | Make, change or remove a card of your own in the App's sidebar, in plain words, on top of the `boards` skill |
| [[protected]]    | The opening words of a protected session: one session for something you don't trust, with no internet, connectors or AIOS, and the usual key files hidden. The App's button or one terminal line starts it |
| [[learned]]      | Distill insights into publish-ready content                                      |
| [[housekeeping]] | Vault housekeeping — 12 buckets: link/index repair, merges + archival, carry cleanup, table trim, INTENT drift, antifragile compact, plugin-cache verify, permissions audit |
| [[role-report]]  | Quarterly role report per pillars in role-expectations.md                        |
| [[company]]      | Mount/sync company context (multi-substrate, multi-company; reads USER.md `## Companies (mounted)`). Subcommands: `--create`, `--mount`, `--sync`, `--sync-all`, `--status`, `--invite`, `--dry-run` |
| [[cold-start-interview]] | First-touch interview after you clone AIOS — walks identity, declared context, INTENT.md, bundle install choices, MCP setup, optional Anthropic plugins, first /today |
| [[update]] | Pull latest framework infrastructure from upstream and auto-apply (commands, templates, agents, skills, hooks) |
| [[mcps-setup]]   | Guided MCP setup — walks you through tokens + zshrc + register + verify |
| [[ingest]]       | Process a source (PDF, URL, doc) into the vault — extract, file, cross-reference, log |
| [[agent]]        | Load an agent's expertise into the current session (temporary hat) or list agents |
| [[collaborate]]  | Scaffold a shared Collaboration Space (collab folder + first project) on Drive/GitHub/local. Subcommands: `--add-project`, `--status`, `--dry-run`. Substrate-pluggable; pure-mirror local routers; option-2 preservation on re-mount |

---

**See also:** [[vault-routine]] · [[context/observed/_index|Observed Context]]
