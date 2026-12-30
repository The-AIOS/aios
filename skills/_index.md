---
tags: [skills, index, ai-os]
created: '2026-03-20'
updated: '2026-11-13'
---
# Skills — Source-grouped Registry

> Skills are specialized prompt files (`SKILL.md` in their own folder) that extend Claude's capabilities. Claude loads them when the task matches the skill's description.
>
> **Path pattern:** `skills/<source>/<skill-name>/SKILL.md`
>
> Skills are grouped by their upstream origin so `/aios:housekeeping` can check each source for updates, and operators can see at a glance which skills came from where.

---

## Source folders

| Folder | What | Upstream | License |
|---|---|---|---|
| [`skills/aios/`](./aios/) | AIOS-bundled skills (32) — high-signal coding/Obsidian/meta/systems after the 2026-05-21 audit. See "What got pruned" below for what was removed. | This framework | GPL-2.0-or-later |
| [`skills/anthropic/`](./anthropic/) | Anthropic's example skills (11) — skill-creator, claude-api, mcp-builder, frontend-design, theme-factory, doc-coauthoring, internal-comms, web-artifacts-builder, webapp-testing, algorithmic-art, slack-gif-creator | [anthropics/skills](https://github.com/anthropics/skills) | Apache-2.0 |
| [`skills/superpowers/`](./superpowers/) | Core software-engineering workflows (14) — TDD, debugging, code review, plans, brainstorming, worktrees, subagent dispatching Registered by `skills/setup.sh` only when no Superpowers plugin is installed (a plugin provides them otherwise). | [obra/superpowers](https://github.com/obra/superpowers) | MIT |
| [`skills/cloudflare/`](./cloudflare/) | Source-code security audit (1) — `security-audit`: reconnaissance, attack-class playbooks, an evidence bar, a coverage ledger, and validators for its findings. Wired to the `security-engineer` agent; guidance by default, a full audit only when asked | [cloudflare/security-audit-skill](https://github.com/cloudflare/security-audit-skill) | MIT |
| [`skills/custom/`](./custom/) | Your own skill extensions — survive `/aios:update` | Operator | Operator's choice |

> **Note on skills available via Anthropic's plugin route** — operators get these via Claude Code's plugin marketplace: `claude plugin install document-skills@anthropic-agent-skills` (already enabled in this framework's default `~/.claude/settings.json`):
>
> - **`docx`, `pdf`, `pptx`, `xlsx`** — *not* vendored here. Apache 2.0 since November 2026 (upstream `2c5958e`), but about 3.6 MB together; the plugin keeps them current without growing the framework.
> - **`canvas-design`** — Apache 2.0 but ships with 5.5 MB of curated fonts (81 font files for poster/design variety). Not bundled by us to keep the framework lean (would have added ~29% to repo size); operators who need it get full quality via the plugin.

---

## Anthropic (anthropics/skills)

Apache-2.0 licensed example skills from Anthropic's official repo. Covers creative work, document authoring, MCP development, and meta-skills (creating skills, building Claude API apps).

| Skill | When to use |
|-------|-------------|
| `skill-creator` | Building new skills from scratch, editing existing skills, running evals |
| `claude-api` | Building/debugging/optimizing apps that use the Claude API or Anthropic SDK |
| `mcp-builder` | Creating high-quality MCP servers in Python (FastMCP) or Node/TypeScript |
| `frontend-design` | Distinctive, production-grade frontend interfaces that avoid generic AI aesthetics |
| `theme-factory` | Apply themed colors/fonts to artifacts (slides, docs, landing pages) |
| `doc-coauthoring` | Structured workflow for co-authoring documentation with users |
| `internal-comms` | Status reports, leadership updates, FAQs, incident reports — company-standard formats |
| `web-artifacts-builder` | Elaborate multi-component claude.ai HTML artifacts (React, Tailwind, shadcn/ui) |
| `webapp-testing` | Local web app testing via Playwright — UI verification, debugging, screenshots |
| `algorithmic-art` | p5.js generative art with seeded randomness |
| `slack-gif-creator` | Animated GIFs optimized for Slack (under size limits) |

---

## Superpowers (obra/superpowers)

Core software-engineering disciplines, vendored at v7.0.2 (14 of its 15 skills; `diagnosing-superpowers` is left out on purpose — it files bug reports upstream). Many reference each other (e.g., `requesting-code-review` dispatches via `subagent-driven-development`).

> **v6 and later run a plan continuously, and upstream's own rule is to rule on ambiguities and keep going ("Rulings, not stalls") — listing every ruling in the final message.** AIOS's contract outranks that, and upstream agrees (`using-superpowers`: your CLAUDE.md and AGENTS.md take precedence). So its four stops — irreversible, security-sensitive, outward-facing, a plan too broken to follow — apply, **plus** anything the operator's `INTENT.md` marks ask or escalate: a pricing, legal, public or client-facing decision is never one of upstream's rulings. Two things it still does without asking, which an operator can gate with a permission rule if they want to: `using-git-worktrees` runs the project's dependency install (npm, pip, poetry, cargo), and `executing-plans` / `subagent-driven-development` need bash for their `scripts/`.

| Skill | When to use |
|-------|-------------|
| `brainstorming` | Before any creative work — features, components, functionality |
| `writing-plans` | Before touching code on multi-step tasks |
| `executing-plans` | Run a written plan inline, continuously, with one final review |
| `dispatching-parallel-agents` | 2+ independent concurrent tasks |
| `subagent-driven-development` | Run a plan task by task through subagents, each task reviewed, then one whole-branch review |
| `test-driven-development` | Before writing implementation code |
| `systematic-debugging` | Before proposing fixes for any bug |
| `requesting-code-review` | Before merging, after completing features |
| `receiving-code-review` | When receiving review comments |
| `finishing-a-development-branch` | When implementation is complete and tests pass |
| `verification-before-completion` | Before committing or creating PRs |
| `using-git-worktrees` | Feature isolation, parallel work |
| `using-superpowers` | Established at session start — how to find/use skills |
| `writing-skills` | Creating new skills or modifying existing ones |

---

## AIOS-bundled (this framework)

26 high-signal skills, post-2026-05-21 pruning. The bundle targets *load-bearing operator workflows* — daily reference + Obsidian power-user + meta + systems/stewardship — not generic technical reference (that's Claude's training).

**Coding & API**
- `karpathy-coding` — behavioral rules for any coding session (think before, simplicity, surgical changes)
- `architecture-patterns` — Clean / Hexagonal / DDD when designing systems
- `api-design-principles` — REST + GraphQL design
- `error-handling-patterns` — error design across languages
- `database-migration` — zero-downtime migration patterns

**Stack-specific**
- `tailwind-design-system` — Tailwind v4 system patterns

**Obsidian (vault power-user)**
- `obsidian-markdown` — wikilinks, embeds, callouts, properties
- `obsidian-bases` — `.base` files with views, filters, formulas
- `obsidian-cli` — read/write/search via CLI
- `json-canvas` — `.canvas` files with nodes/edges/groups

**Meta**
- `deep-research` — multi-source research for acting under uncertainty; maps the operator's corpus first, sweeps several angles, triangulates, and returns ranked what/why/how proposals (each with an output mode). The harness behind the strategy agents (`market-researcher`, `company-analyst`, `consultant`, `protocol-steward`)
- `suggest-agent` — suggest the one agent (hat) that fits a request, in one fixed line the AIOS App renders, and wear it or open it only on a yes; also how a session changes hat mid-task
- `orchestration-ladder` — the agent → parallel → workflow decision lens; picks the right orchestration primitive (single agent, parallel fan-out, or a deterministic workflow) for a task's shape
- `close-the-year` — guide the operator through closing their year with the 5Rs (Review, Release, Retain, Repeat, Renew), one question at a time: their memory first, then dated facts from the vault to help it, never a verdict on their year. Their AI can do its own year alongside, unseen until both have answered
- `watch-video` — actually watch/listen to a video or recording and hold it in context (routes the `transcribe.py` + `video-watch.py` hooks, which have no semantic match of their own); a quick comprehension action, **not** filing — `/aios:ingest` remains the path for turning a source into a permanent note
- `motion-lab` — make motion that renders to video or GIF (a loop, a sting, a title card, a launch or explainer film, a deck component as a clip): every frame a pure function of t, direction given as numbers (the eight-line template, easings, springs as damping ratio, beat grid), and a render → look → fix loop measured by `hooks/media/motion-render.py` + `hooks/media/motion-check.py`. Not for reading someone else's video (`watch-video`)
- `avatar` — give this computer's primary session a face: an animated portrait on a card in the AIOS App that shows what the session is doing. Three questions, the pictures and their blinks (image tool or drawn), one approval; also new looks, another computer, and removal. One example, the wren. Its tools are in `hooks/avatar/`
- `boards` — build, update and remove a sidebar card in the AIOS App: one static `index.html` per folder under `~/.aios/boards/`, an optional `board.json` (title, `valid_for` seconds), a locked-down viewer (no scripts, no network, same-folder assets only), an atomic writer, and sizing for a ~280 px column. Glass does not show boards
- `prompt-engineering-patterns` — production LLM prompting
- `financial-modeling` — a founder's bottom-up financial model as executable tooling, not training knowledge: an interview that turns how the business works into a spec, a generator that writes a live-formula workbook (five years monthly, three statements, unit economics per channel, funding and founders' value, scenarios, dashboard, waterfalls), a formula evaluator and checks that prove they can fail, a test drive, and the monthly update that re-anchors on actuals. Google Sheets by default when Workspace is connected, else .xlsx. Used by `financial-modeler`
- `infographic-builder` — turn a structured doc (ingest, role report, weekly learnings) into a self-contained HTML one-pager; brand-first theming with [VoltAgent/awesome-design-md](https://github.com/VoltAgent/awesome-design-md) as the fallback library
- `shipping-a-saas` — the build ORDER and the day-one defaults that decide whether a product is supportable later: admin view + impersonation + deterministic seed data at rung **2**, before auth and before the product (the rung everyone builds last and then spends months reading the database by hand). Plus deterministic seeds, non-sequential ids, one-command environments, integer money, PR discipline, and platform traps. Opinionated defaults, overridable in `USER.md`. Wired into `technical-cofounder`, `code-reviewer`, `security-engineer`
- `voice-gate` — grade AI-writing tells before anything ships in the operator's name: density and paragraph bursts against *their own* baseline, weighted by position (a tell in a title costs far more than one mid-paragraph). Reports, never rewrites — a banned list flattens the voice it exists to protect. Wired into `content-writer`, `email-drafter`, `report-drafter`, `deck-builder`, `proposal-writer`

**Systems & stewardship**
- `leverage-points` — Meadows' lens for *where* to intervene in a system (the systems-science backing for "fix the system, not the symptom")
- `sustainable-cadence` — operator capacity/pace as a design input; tells paced work apart from avoidance (generative complement to the anti-values)
- `commons-governance` — Ostrom's commons design principles applied to shared vaults, collab spaces, company sync, and multi-agent repos
- `team-composer` — one sentence about a project becomes a team plan in its project note (charter, standing members and crews, owners, one chief of staff who coordinates and does not build, a tier each), launched through the spawn inbox only on the operator's yes
- `team-archetypes` — Cherny's five product archetypes (Prototyper/Builder/Sweeper/Grower/Maintainer); compose a team or agent fleet by lifecycle posture matched to product stage
- `comprehension-debt` — keep the operator's understanding from falling behind what their agents ship; the defensive complement to Arc sessions (detection via `/close-session`, prevention via `/aios:housekeeping`)
- `right-context` — decide how much operator context to load at session start, and when to climb mid-task: the four-rung ladder, the escalation tells, and `hooks/context/context-rungs.py`, which measures what each rung costs *in this vault* so no file has to hardcode a volume that grows
- `vault-migrations` — the craft of restructuring a vault without losing a byte: dry-run first, inventory-verify (file/key/line accounting), wiki-link safety (aliases, redirect stubs, basename collisions), one commit per verified stage, field-tested gotchas. Pairs with `templates/aios/vault-grammar.md` (the target structure); executes `/aios:housekeeping` Bucket 21 approvals

**Compliance**
- `accessibility-compliance` — WCAG 2.2 audits
- `pci-compliance` — payment-card data handling

## What got pruned (2026-05-21)

26 skills removed in one sweep — they were either zero-value (CLI wrappers like `defuddle`), generic web content Claude already knows (`modern-javascript-patterns`, `git-advanced-workflows`, ADR docs), duplicates of upstream sources (`interaction-design`, `visual-design-foundations`, `web-component-design`, `responsive-design`, `design-system-patterns` — anthropic/frontend-design + canvas-design + theme-factory cover these), or framework-shaped knowledge better invoked through agents (`competitive-landscape`, `market-sizing-analysis`, `startup-financial-modeling`, `risk-metrics-calculation`, etc. — Porter's Five Forces and SaaS metrics are training knowledge, not opinion). Removed:

`defuddle` · `explain-code` · `web-design-guidelines` · `code-review-excellence` (superpowers covers) · `git-advanced-workflows` · `modern-javascript-patterns` · `architecture-decision-records` · `interaction-design` · `visual-design-foundations` · `design-system-patterns` · `web-component-design` · `responsive-design` · `competitive-landscape` · `market-sizing-analysis` · `startup-financial-modeling` · `startup-metrics-framework` · `risk-metrics-calculation` · `billing-automation` · `cost-optimization` · `team-composition-analysis` · `employment-contract-templates` · `sast-configuration` · `secrets-management` · `security-requirement-extraction` · `stride-analysis-patterns` · `threat-mitigation-mapping`

Their content lives in git history if anything needs to come back. 9 others (python-*, next/react-*, data-*) folded into 3 consolidated meta-skills (`python-best-practices`, `react-nextjs-patterns`, `data-presentation`) with `references/*.md` preserving deep content. Those three were removed in December 2026 for the reason the rest went: their references were word-for-word copies of generic material Claude already knows (#584).

---

## The registrar sees exactly TWO levels — a flat skill is invisible to it

`skills/setup.sh` globs **`*/*/SKILL.md`**: source folder, then skill folder. A skill placed at
`skills/<name>/SKILL.md` sits at **one** level, so it never enters the registrar's search space at
all. It is not skipped over a name collision and it does not lose a tie — **it does not exist for
the script.** Nothing is linked, and nothing is reported, because there is no iteration in which it
could have failed.

**This is worth using on purpose rather than only avoiding.** The flat position IS the
*"versioned but not loaded"* state — an archive. So:

- **A skill that must load** goes to `<source>/<name>/` (`aios/`, `custom/`, or a vendored source).
- **A skill worth keeping but not worth its description in every session** can stay flat, deliberately.
- **What must never happen** is a flat skill that something *declares* — an agent's `## Skills`
  block, or a command that names it. There the caller receives silence: the reference resolves to a
  file that is in the repo and not in the runtime, and no error distinguishes that from a skill
  that loaded and had nothing to say.

Two levels is a reasonable contract. The failure mode is that violating it is **silent in both
directions** — nothing warns the author who placed a skill flat, and nothing warns the agent whose
declared skill never arrives.

---

## Adding skills

**New AIOS-bundled skill** — drop into `skills/aios/<skill-name>/SKILL.md`, add to this index.

**Vendor a skill from a new upstream** — create `skills/<source-name>/`, copy the SKILL.md under it preserving attribution, add a new row to "Source folders" above with the upstream URL + license.

**Your own personal skill** — `skills/custom/<skill-name>/SKILL.md`. Survives `/aios:update`. Never gets overwritten.

---

## Upstream freshness

`/aios:housekeeping` includes a bucket that checks each upstream-sourced skill folder for new commits at the upstream repo. If updates exist, you get a summary of what changed and the choice to pull/cherry-pick.
