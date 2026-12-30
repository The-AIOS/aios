---
tags:
  - aios
  - command
  - on-demand
description: Vault housekeeping — proposals to merge, archive, drop carries, refresh indexes, repair links, tidy antifragile, verify plugin cache, audit permissions
allowed-tools: mcp__obsidian__*, Read, Grep, Glob, Bash
---

# /housekeeping — Vault Housekeeping

Periodic care of the vault as it grows. Produces a review packet across **every bucket enumerated in Phase 1** — link repairs, index refresh, project merges, archival, carry cleanup, task dedup, table trim, INTENT.md drift, antifragile cleanup, permissions audit, plugin-cache verification, antifragile compact, USER.md drift, missed reports, antifragile→USER.md graduation, radar health, CLAUDE.md+USER.md health, upstream freshness, observed-context lifecycle, skill-registration verification, file placement drift + structure grammar, agent-output gate health, truth-surface drift, memory-pressure channeling, spawned-output placement, antifragile fix-verification, same-family judge, containment rung drift, headless-call tool allowlists — with proposals the user approves before anything is applied. Writes a log of what was proposed, approved, and applied.

**When to run:** monthly as a rhythm, or whenever the vault feels heavy (lots of carries, too many active projects, stale snapshots). `/today` will suggest it when triggers fire.

**Why it exists:** a growing vault accumulates structural entropy — projects drift from "active" to "dormant," carries become guilt instead of plans, tasks duplicate across project notes, index tables grow columns no one reads. The vault compounds value over time only if its structure stays legible. This is the recurring care that keeps it that way.

**Not this command's job:**
- Behavioral avoidance patterns → `/drift`
- Unwritten patterns across notes → `/emerge`
- Idea → permanent note promotion → `/graduate`
- Cross-domain bridges → `/connect`

`/housekeeping` is spatial. It reorganizes what already exists.

**`--placement` mode: a small, regular sweep for misplaced files.** `/aios:housekeeping --placement` runs Phase 0 and only **Bucket 21** (file placement, the vault grammar and the context-reach checks) and **Bucket 25** (spawned-output placement), with the same proposal packet and approval flow, and never moves anything on its own. It writes the usual log, with `- mode: placement` in its Summary. It exists because placement drift is what costs a session its context, and in a full run it sits inside a long packet that runs rarely. `/aios:today` offers it once the newest housekeeping log is 14 days old or more; a full run counts as a sweep.

## Steps

> **Before executing:** Read `USER.md` → `## Command personalizations` → `### /housekeeping` for any user overrides. Apply them to the buckets below.

### Phase 0 — First-run signal

Check if `00 - notes/logs/command-logs/housekeeping-*.md` exists. If not, this is the **first run** on this vault — expect a heavier proposal packet (accumulated entropy from all prior usage). Note this in the Summary so the user knows subsequent runs will be lighter. On first run, prioritize proposals that unblock patterns (project merges, archived-project task migration) over low-stakes mechanical fixes.

### Phase 1 — Scan (build the proposal packet)

Gather evidence across **every bucket enumerated below — no skipping, and the count is whatever Phase 1 actually contains.** (This line used to name a number. It said *23* while buckets 24-27 were shipped and live, which made three working buckets silently skippable by anyone who read the instruction literally — a restated constant is a second implementation, and this is the copy a session obeys.) "Deferred to tooling" is banned; the scanning IS the tooling. If a bucket surfaces low signal, state that explicitly with evidence ("scanned N items, 0 merge candidates found") — don't hand-wave.

> #### ⚖️ The measurement contract — governs EVERY bucket, not just Bucket 28
>
> Bucket 28 already mandates this and was, until 2026-08-11, the only bucket that did. The other buckets said "scan" and "cite specifics" — prose, not a contract — and that gap is measurable: an operator running the full sweep produced **five wrong findings in one night**, each caught only by checking the artifact instead of the signal. Reported by an operator, 2026-08-08. Three rules, and they are cheap:
>
> 1. **A finding a scanner produced is a HYPOTHESIS until an artifact confirms it.** Re-verify by a second, different means before reporting. (Real miss: a wiki-link scan read filenames only, ignored frontmatter `aliases:` and case-insensitivity, and reported 175 broken refs that all resolved.)
> 2. **Never classify a result by keyword-matching its output when an exit code exists. Read the exit code.** (Real miss: `grep -qi fail` over test output reported **five passing tests as failures** — they printed the string `0 failed`. `$?` was 0 on all ten.)
> 3. **Every bucket emits a COVERAGE line, including at zero findings** — what was scanned, what was skipped, what could not be determined. Treat UNCHECKABLE as *not a finding*, never as a pass.
>
> Rule 3 is the load-bearing one. **A bucket that reports only hits makes a silent cap indistinguishable from "everything is fine"** — which is the exact false-completeness this whole command exists to prevent. `update.md` already names this failure in prose ("never read a failed measurement as a substantive result"); housekeeping had the identical exposure and no equivalent rule.
>
> The sharpest instance is worth carrying: a check that asked *"is this fact already in the vault?"* by grepping distinctive terms scored one entry **6/6 terms found** — while the actual fact, an email address, appeared in that file **zero** times. It measured vocabulary overlap and was read as fact presence. Acting on it would have deleted three facts that exist nowhere else.

#### Bucket 1: Link repairs

1. Scan all notes for mentions of project names, context files, ventures, and people that exist as notes but aren't wiki-linked.
2. Find orphaned notes — zero incoming AND zero outgoing links.
3. Find broken wiki-links — `[[target]]` where `target.md` doesn't exist.
4. **Auto-categorize broken refs** into 4 buckets (so judgment is low-friction):
   - **Template placeholders** (`[[wiki-links]]`, `{{project-N}}`, etc.) — IGNORE silently.
   - **Forward-refs to unshipped content** (e.g., Substack post slugs `04-claude-code-for-teams` with matching draft in `substack/`) — IGNORE, will auto-resolve when the content ships.
   - **Product/entity names without dedicated notes** (e.g., `[[ProductX]]` referenced in prose but no `ProductX.md` exists) — propose **downgrade to plain text** OR **create stub**.
   - **Real orphans** (references to notes that existed under a different filename, or notes that were renamed/deleted) — propose **redirect** (using alias syntax to preserve display: `[[actual-file|display text]]`) or **leave as historical intent** if the ref lives in old daily notes/reflections recording what was considered.
5. Propose adds:
   - **Auto-apply candidates** — unambiguous additions (e.g., project name appears as plain text, single matching note exists).
   - **Orphan-connection candidates** — notes with zero incoming/outgoing links needing judgment on what to connect to.

#### Bucket 2: Index refresh

Scan every `_index.md` file in the vault. For each one:

1. List the folder's actual contents (files + subdirectories).
2. Read the index file and extract what it claims exists.
3. Compare:
   - Files in folder but NOT in index → **add**
   - Files in index but NOT in folder → **remove** (unless archived — archived stays)
   - Files in both but with wrong metadata (status, description outdated) → **update**

**Known index files:**
- `00 - notes/projects/_index.md` — project listing + snapshots
- `00 - notes/ideas/_index.md`
- `00 - notes/reflections/_index.md`
- `00 - notes/context/declared/_index.md`
- `00 - notes/context/observed/_index.md`
- `00 - notes/context/ventures/_index.md`
- `00 - notes/logs/_index.md`
- `templates/_index.md`
- `03 - export/_index.md` + subfolders
- `agents/_index.md` (canonical registry) + `agents/custom/_index.md`

Also refresh project snapshots in `00 - notes/projects/_index.md` — cross-check against each active project note's `## To-Dos`, `## Current State`, and last 7 days of daily notes. Update context paragraphs that have drifted.

#### Bucket 3: Project merges (NEW)

Compare pairs/triplets of active projects for overlap signals:

- Shared `venture` + `stakeholders` frontmatter
- Shared tags (e.g., both tagged `{venture}` + `{topic}`)
- Session notes in the last 30 days reference each other with `[[wiki-links]]` ≥ 3 times
- To-do lists contain tasks that could live in either project

If overlap is significant, propose:
- **Merge A into B** — A becomes a section of B (e.g., if A's scope is ≤30% of B's scope)
- **Parent/child** — A is a sub-project of B (both keep their notes, but A's `venture` adds B as secondary)
- **Split concern** — A and B share a concept; extract the shared concept into a new note both reference

#### Bucket 4: Project archival (NEW)

For projects with `status: active`:

1. Check last modified date of the project note.
2. Check sessions notes — any dated entry in last 30 days?
3. Check daily notes over the last 30 days — was this project referenced or had tasks?
4. Check calendar events — any meetings tagged this project in last 30 days?

If zero activity across all four signals for 30+ days → propose archive (change `status: archived`, remove from active snapshots, add to archived table).

**Exception:** if the project frontmatter has `dormant-ok: true`, skip (some projects are intentionally long-arc).

#### Bucket 5: Carry cleanup (NEW — expands old behavior)

Scan the most recent daily note's Parking lot + Carries forward sections. For each carried item:

- **Ask for the reason first, not the count.** Before proposing escalation/park based on carry count alone, check if the carry has a `reason:` tag (e.g. `_(carried ×8, reason: strategic-deferral)_`). If it does, respect it — a ×17 tagged `strategic-deferral` is intentional prioritization, not avoidance. Only propose action when the reason is **missing** or the reason itself has gone stale (e.g. `blocked-on-partner-response` but no ping in 30+ days).
- **×6+ without a reason tag:** propose **ask user for reason** before anything else. Carry count alone is not a verdict. Present: "{task} carried ×{N} without reason. Pick: `strategic-deferral` / `blocked-on-{who}` / `needs-challenge` / `park`." Once tagged, the count stops triggering.
- **×10+ with a stale reason OR no reason after being asked:** propose **explicit park** (move to project note Ideas section, remove from carry chain). This is the last-resort escalation — only after the user has had a chance to tag.
- **Ownership reassignment:** items whose natural owner (per project stakeholders) is NOT the user → propose **reassign** (move to project note's owner-tagged tasks, optionally draft a handoff message).
- **Dedup within parking lot:** two carries with same core task name differ only in emoji/prefix → propose **collapse** to one item with the highest carry count.
- **Scheduled vs overdue:** items tagged `scheduled W{N}` where W{N} has passed → propose **either reschedule or drop**.

#### Bucket 6: Task dedup across projects (NEW)

Scan all active project notes' `## To-Dos` sections. Find tasks that appear in 2+ project notes (same core task name, ignoring tags/emojis). For each:

- Determine which project is the canonical owner (usually: the one with the stakeholder match, or the one where the task was first added).
- Propose **keep in canonical project, remove from others**.

Avoid false positives: truly independent tasks happening to share words are fine (e.g., "Follow up" in two projects = different follow-ups). Require at least 2+ significant words (excluding stop words) or high similarity.

#### Bucket 7: Index table trim (NEW)

For every dataview table in `_index.md` files:

- Scan the table's columns and the actual column values across all rows.
- If a column is **empty across all rows** → propose removal.
- If a column has **identical values across all rows** → propose removal (not informative).
- If a column was added for a feature that's no longer live → propose removal.

Only propose trim for columns that are genuinely dead weight. Don't trim columns with occasional sparse data — those might become valuable as the vault grows.

**Dataview path-validity check (rename-cascade catch).** For every `FROM "folder/path"` clause in any `_index.md` dataview block, verify the referenced folder actually exists in the vault. A `FROM` pointing at a renamed/moved folder fails *silently* — the table just renders empty, so a stale path can sit broken for weeks unnoticed (caught 2026-06-15: 17 `FROM "04 - export/…"` clauses across 5 export indexes still pointed at the old folder after it was renamed to `03 - export` — the meetings index had been silently empty for weeks). For each `FROM` whose folder is missing: propose the corrected path if an obvious rename target exists (same basename under a different parent — e.g. `04 - export` → `03 - export`), else flag it for the operator. This is the structural sibling of Bucket 19's reference-integrity layer (which catches dead *command* refs in observed context); this one catches dead *folder* refs in dataview queries. Cheap grep, high silent-failure payoff.

#### Bucket 8: INTENT.md drift + autonomy opportunity gaps (NEW)

Read `INTENT.md` and propose:

- **Staleness** — check the `Updated:` date. If > 14 days old, flag for review. Check focus pillars: are they still what's actually driving work in daily notes + weekly plans? If a pillar has gone silent for 30+ days (no tasks tagged with its emoji) → surface it.
- **Autonomy-level promotion candidates** — for each domain in `## Autonomy levels` currently set to `draft` or `ask`: scan the last 30 days of daily notes and sessions. If the user **consistently approved actions without rewrites** in that domain (e.g., every Slack-internal-reply was sent as-drafted, every project-note-update was accepted) → propose **promote level** (`draft` → `autonomous`, `ask` → `draft`). Evidence-based trust progression.
- **Autonomy-level demotion candidates** — same scan but for domains currently `autonomous`: if actions were frequently rewritten / cancelled / corrected → propose **demote level** with specific examples.
- **Venture overrides** — are there new ventures in `00 - notes/context/ventures/*/` that aren't yet in `## Venture-level overrides`? Propose **add override section** with a starter template.
- **Tradeoff rules** — are new tradeoff decisions showing up in close-day decision journals that aren't yet encoded in `## Global tradeoff rules` or venture-level tradeoff rules? Propose **add rule**.
- **Explicitly NOT doing** — for each parked item, scan daily notes + session-insights for any recent mention. If a parked item has been mentioned / revisited / worked on in the last 30 days → propose **reactivate or reaffirm** (the user either changed their mind or should confirm the park). **Also check every live roadmap** (frontmatter `type: roadmap`, `status: live`; never a copy under `logs/`, which Bucket 23 explains) for an open key whose subject matches a parked entry, using the same matching as `/aios:today`'s *INTENT.md parked items check*. Each one is work on the roadmap that `/today` will never carry: propose **un-park or kill** (un-park = remove the line from `INTENT.md`; kill = mark the key ❌ with the reason).
- **Escalation triggers** — check if any trigger in the andon-cord table has fired in the last week but didn't produce the documented response (e.g., carry ×6+ didn't force a decision). Propose **review trigger logic** or **add context for exceptions**.
- **Anti-values** — any anti-value being violated in recent patterns (per `session-insights.md` or `patterns.md`)? Surface it as a growth-edge proposal, route to `growth.md`.

**Evidence discipline:** always cite specific files / dates / counts. "Last 14 Slack-internal replies sent as-drafted, 0 rewrites" beats "Slack internal feels autonomous."

#### Bucket 9: Antifragile cleanup (NEW)

Read `00 - notes/context/observed/antifragile.md`. Audit it for structural drift — content quality is rarely the problem; structure decays as entries get appended at the bottom regardless of where they belong. Look for:

- **Numerical / chronological order broken** — entries should be readable top-to-bottom by both number and date. Surface any entries out of sequence.
- **Section interleaving** — meta-patterns and numbered entries should live in distinct sections. Surface meta-patterns that ended up inside the patterns list (or vice-versa).
- **Stale meta-patterns** — the meta-patterns section captures cross-cutting themes. Scan recent entries (last 10+) for cross-cutting patterns that were articulated INLINE ("Related to #X" notes) but never lifted up into the meta section. Propose adding them.
- **Duplicates** — literal or near-duplicate meta-pattern statements (e.g., the same "shortcut that corrupts the source of truth" appearing twice). Propose dedupe.
- **Category-tag drift** — early entries may use short tags like `[PROCESS]`, `[ARCH]`; later ones use descriptive uppercase like `[INVISIBLE RUNTIME ASSUMPTION]`. Surface inconsistency. Propose standardizing on the descriptive form (preserves nuance).
- **Calibration logs going stale** — for entries that include trajectory data (e.g., entry #19 calibration log of estimate-vs-actual), check if any ratio data has been added recently. If user has tracked velocity twice in the last 30 days but didn't log it, propose appending the data points.

**Evidence discipline:** quote the exact section, list the entry numbers out of order, name the duplicate phrasing. "Entries appear in order 1-11, then meta, then 12-13, then 16, then 14-15, then 17-28" beats "antifragile feels disordered."

**Don't propose:** content edits to entries themselves, deletions of any entry (the file's "never delete" rule is sacred), or adding new entries (those happen at the moment of failure, not during housekeeping).

#### Bucket 10: Permissions audit (NEW)

Read `~/.claude/settings.json` (global) and the project's `.claude/settings.local.json` (vault-specific). Scan for:

- **Earned auto-approves** — recent permission prompts that were approved repeatedly. Source: scan the last 7 days of `~/.claude/projects/*/sessions/*.jsonl` for `permission_request` events that resolved as `allow` or `allow_always`. If a Bash command pattern (or MCP tool) was approved 3+ times in different contexts, propose adding it to `allow`.
- **Pattern consolidation** — multiple specific entries that could collapse into one wildcard. Examples: `Bash(git log)` + `Bash(git log *)` → just `Bash(git log *)`. `Bash(npm install)` + `Bash(npm install foo)` + `Bash(npm install bar)` → `Bash(npm install *)`. Propose only when the broader pattern is no riskier than the union of specific ones.
- **Stale specifics** — extremely narrow entries that almost certainly won't recur (e.g., `Bash(rm /tmp/specific-file-xyz.txt)`, `Bash(curl https://very-specific-one-time-url)`). Propose removal.
- **Missing deny-list entries** — destructive commands the user has implicitly avoided that should be hard-denied (`Bash(rm -rf /)`, force-push to main, etc.). Propose adding to `deny` if not already there.
- **MCP-tool churn** — MCP tools in `allow` that don't correspond to currently-installed MCP servers (run `claude mcp list` to compare). Propose removal.
- **Permissions that surfaced as gaps during the period** — if any command in this housekeeping run failed with "Permission denied" and the user manually approved via `!`, surface those as candidates for `allow`.

**Format the proposal:** show diff-style — "remove X, add Y, consolidate {A, B, C} → D" — so the user can scan in seconds. Include the audit-log evidence (the timestamp + count of approvals) for each earned auto-approve.

**Don't propose:** anything in the `deny` list — those are sacred. Permissions related to writing system files outside the user's home dir. Anything that would broaden access to credential stores (Keychain, ssh-keygen private keys, gcloud auth tokens).

**Apply mode:** when the user approves, write the diff to `.claude/settings.local.json` (or wherever the existing setting lives). Never overwrite — always merge. If the file structure has been hand-tuned, preserve order and comments where possible.

#### Bucket 11: Plugin cache verification (NEW)

The `plugins/aios/commands/` repo folder is the source of truth. The runtime **cache** must stay in sync with it. A **marketplace** copy is a *second* derived location **only on a GitHub-source install**:

- `~/.claude/plugins/cache/the-aios/aios/<version>/commands/{name}.md` (the *installed* version dir — glob `the-aios/aios/*/commands/`, never a fixed version; the plugin bumps but this path must not pin a version) — **always present, runtime-authoritative.**
- `~/.claude/plugins/marketplaces/the-aios/plugins/aios/commands/{name}.md` — **only exists on a GitHub-source marketplace install.**

> **Detect the marketplace source type FIRST** (`claude plugin marketplace list`). The **primary AIOS mode is a directory-source marketplace** (`the-aios` registered as `Directory → ~/aios`) — that's what carries ventures + `custom/`; a GitHub-source clone would miss them. On a **directory-source** install the marketplace *reads `~/aios` in place*: the `marketplaces/the-aios/…` path **does not exist**, the repo folder IS the marketplace source, and there is **nothing to copy or compare** there. So: if `marketplaces/the-aios/plugins/aios/commands` is absent (directory-source), **verify the cache only and skip the marketplace check entirely** — do not report the absent marketplace dir as drift. Only when that dir exists (GitHub-source) does the marketplace comparison apply.

**Scan:** for each `plugins/aios/commands/{name}.md` in the repo, `diff` against the cache (and the marketplace **only if its dir exists**). Surface any drift:

- **Repo file present, cache file missing** (or marketplace-missing on a GitHub-source install) → command was added but never synced
- **Files differ between repo and a present derived location** → command was edited in source but not propagated
- **A present derived file has no repo counterpart** → command was deleted in source but stale copy lingers

**Auto-apply candidates** (low-stakes, deterministic):
- Repo → cache copy (always), and repo → marketplace copy **only if the marketplace dir exists**. Guard both with `[ -d ]`: `mp=~/.claude/plugins/marketplaces/the-aios/plugins/aios/commands; [ -d "$mp" ] && cp ~/aios/plugins/aios/commands/{name}.md "$mp/"` + the cache-glob equivalent. Confirm post-copy that the synced locations match (`diff -q`). On directory-source there's nothing to copy — the source is live.

**Propose-only candidates** (need user judgment):
- Plugin paths have content the repo doesn't — possible accidental delete, or in-progress refactor. Ask before removing.

**Evidence discipline:** show the actual `diff -q` output per drifted command. "`plugins/aios/commands/today.md` differs from cache" is more useful than "today is out of sync."

**Why this matters:** the plugin cache is what Claude actually reads at runtime. Drift between source and cache means edits to `plugins/aios/commands/*.md` don't take effect — silent breakage, hard to debug.

> **Sibling check:** skills have the same source-of-truth-vs-registered-location problem. **Bucket 20** verifies AIOS skills are symlinked into `~/.claude/skills` (and registers the missing ones, collision-safe).

#### Bucket 12: Antifragile compact + promotion (NEW — extends Bucket 9)

Bucket 9 (antifragile cleanup) addresses **structural drift** (ordering, interleaving, duplicate meta-patterns). This bucket addresses **growth control** — preventing antifragile.md from becoming a write-only log that nobody scans because it's too long.

**The "never delete entries" rule is sacred.** This bucket works *within* it: consolidate via promotion + annotation, not deletion. Three operations:

**Promote scalable lessons → meta-patterns.** Scan numbered entries. When 3+ entries name the same underlying pattern in different surface forms (different incidents, same root cause), propose lifting to a clearly-stated meta-pattern in the meta-patterns section. Source entries stay where they are; they get a `→ See meta-pattern: {short-name}` annotation. Evidence required: cite the entry numbers + quote the shared root-cause phrasing across them.

**Promote meta-patterns → core principles.** When a meta-pattern is confirmed by 5+ source entries AND has been stable (no contradictions) for 3+ months, propose promotion to a `## Core Principles` section at the top of the file. Top of file becomes the distilled durable insights; meta-patterns stay as evidence; entries stay as historical record. The 3-tier structure: Core Principles (top) → Meta-patterns (middle) → Numbered Entries (bottom, chronological).

**Mark obsolete entries.** When an entry references a configuration/MCP/setup/file path that no longer exists in the vault, propose annotating with a `> **Superseded {YYYY-MM-DD}:** {why — e.g., MCP renamed, file restructured, rule absorbed into core principle X}` block at the top of the entry's body. **Don't delete the entry.** If 5+ such superseded entries accumulate, propose creating an `## Archived / Superseded` section at the end of the file and moving them there for easier scanning of the active middle.

**Volume guard — use `/aios:compact`'s bound, and measure TOKENS, not entries.** Surface `antifragile.md` size in **both** tokens and entries: `wc -c ÷ 3.7 ≈ tokens` · `grep -c '^### [0-9]' = entries`. **Flag only against the bound `/aios:compact` Step 3.5 states — read it, and do NOT restate the numbers here.** Also honour any `USER.md` override of that bound, because an operator who re-aims it expects both commands to move together. If it's within bounds, say so explicitly and propose nothing.

> **Why a pointer and not a copy (2026-08-18, reported by an operator).** This line used to restate the numbers inline *while naming `compact.md` as the source of truth in the same sentence* — two homes for one bound, with a comment asserting they agreed. When the operator re-aimed the bound (which TIER 0's own measurement invites), `/aios:compact` honoured the override and this guard kept flagging the retired number: **a false 🔴 finding, an approved remediation scope, and a full worker session spent condensing a file that was inside its real bound** — with the disproof one grep away. A restated constant is a second implementation; the failure is not that it is wrong today but that nothing keeps it right tomorrow.

> **Why the threshold moved (2026-07-27).** This guard used to read *">500 lines OR >50 entries"*, which **contradicted `compact.md`** after the compaction fix re-based the bound to tokens with **condense** as the primary lever. Two specs disagreeing about one file means one of them cries wolf — and the old numbers are low enough that a file sitting *comfortably* inside `compact.md`'s bound trips the old guard on **both** criteria. A standing false alarm inside the bucket that exists to catch false alarms. **Entry count decouples from cost once entries are terse** — condensed entries are cheap, so counting them measures the wrong thing. Tokens are the cost; the entry cap is only a coarse backstop.

**If the bound IS exceeded — condense before you consider removing anything.** Hand the pass to `/aios:compact` Step 3.5 rather than improvising here, and respect its ordering: **(1) condense** verbose entries into what-broke / why / fix triplets — this is *the primary lever*, because once entries are terse, removal frees almost nothing and costs real wisdom; **(2) tombstone only entries the file itself explicitly marks** graduated / merged / superseded, keeping number + title + marker so every `#N` cross-reference and the meta-pattern index still resolve; **(3) surface anything unmarked for the operator to confirm — never act on inference.** Entry numbers are identity: never renumber. And per CLAUDE.md, *"never delete"* is operationally **"never delete without a snapshot"** — the snapshot is the precondition, not a courtesy.

**Evidence discipline:** quote the exact sentence(s) that converge across entries; cite entry numbers; for obsolete checks, name the exact missing path/MCP. "Entries #14, #22, #38 all describe 'shortcut that corrupts source-of-truth' under different categories — propose meta-pattern lift" beats "antifragile feels redundant."

**Don't propose:** deletions of any entry (preserves the historical record), content rewrites of existing entries (their original phrasing IS the evidence), promotions for fewer than 3 source entries (premature; not yet a real pattern).

#### Bucket 13: USER.md drift check (NEW)

**Skip gracefully if `USER.md` doesn't exist** — single existence check at the start. Bare-bones users running with defaults won't have one; the bucket reports `0 proposals` and moves on.

Read `USER.md` and propose updates where the file has aged into one of these debt patterns:

- **Rule overlap** — two or more rules in the same `### /command` section cover related-but-distinct behavior that would read tighter under a parent heading. Propose grouping when 2+ rules share a problem domain (e.g., three sibling rules added in one design pass → group under one bolded sub-heading).
- **Stale rule** — a rule added >60 days ago that hasn't been referenced/applied in the most recent 30 daily notes. Cross-check by grepping the rule's key signal phrase against recent dailies. Propose archive or removal.
- **Date-stamp normalization** — rules with inline phrases like *"(added YYYY-MM-DD — Q1 fix for ...)"* could collapse to a trailing `_(YYYY-MM-DD)_` suffix. Cosmetic but removes ~5 words per rule and standardizes the audit trail.
- **Section length** — any single `### /command` section that's grown >150 lines without internal bolded sub-headings is dense. Propose grouping rules under bold sub-headings (e.g., `**Carry handling**`, `**Calendar adaptation**`) without changing rule content.
- **Promotion candidate** — a USER.md rule that's stabilized over 60+ days, fires reliably, AND is generic enough (no user-specific names, paths, ventures) could move from USER.md → `commands/{name}.md` as a default rule for any user. Propose with one-line justification of why it's general-purpose now. **This is the feedback loop that lets USER.md discoveries flow back upstream into the shared template.**
- **"No overrides" stub age** — `### /command` sections that have read *"No overrides — use default behavior"* for 90+ days are stable enough to potentially remove from USER.md (the command runs the default whether or not USER.md mentions it). Propose removal of stubs older than 90 days; keep the section if the user wants the discoverability surface.
- **Schema drift between USER.md and `commands/{name}.md`** — if a command has added new behavioral hooks (new placeholders, new section headings, new rules) the matching USER.md section doesn't reference, surface the gap so the user can decide whether to override or accept the default. Compare `commands/{name}.md` against `USER.md` → `### /{name}` for each command.

**Evidence discipline:** cite specific line numbers + dates + rule names. *"Lines NNN-NNN contain three sibling rules added YYYY-MM-DD — group under one heading"* beats *"the /today section is long."*

**Don't propose:** deletions of rules without a graceful path (always offer "archive to logs/" before "delete"), or schema-drift fixes that would force-rewrite the user's USER.md (suggest the diff, let the user decide).

**Why this bucket exists:** USER.md is the personalization-of-truth surface — it's where rules live until they're stable enough to promote upstream. Without periodic audit, it accumulates the same debt patterns any long-lived config file does: overlap, staleness, length-without-structure. The promotion-candidate pattern is the most important: it's how end-user discoveries (rules that worked in your USER.md) flow back upstream into `commands/*.md` for everyone.

#### Bucket 14: Missed reports audit (NEW)

Walk `vault/03 - export/reports/` and detect period-reports that should exist but don't. **Audit-only** — delegates generation to the canonical commands (`/weekly-learnings`, `/learned`, `/role-report`). This bucket detects gaps + proposes the command invocations to fill them; it doesn't re-implement the generators.

**Detection window** (defaults):
- Weekly: last 4 closed weeks (Mon-Sun fully in the past)
- Monthly: last 2 closed months
- Quarterly / semester / year: most recent closed period of each

Older gaps are silently skipped — assume intentional cadence choice. User can always force a backfill manually by invoking the relevant command with the period argument.

**Audit checks per closed week** (W{N}):
- `01 - calendar/{YYYY-MM}/{YYYY}-W{NN}-summary.md` exists?
- `vault/03 - export/reports/weekly/Week{N}-AI-OS.html` exists?
- If either is missing AND the week has at least 3 daily notes → propose `/weekly-learnings <week-id>` (one run generates both summary.md + HTML).

**Audit checks per closed month:**
- `vault/03 - export/reports/monthly/Month{N}-AI-OS-{Month}.html` exists? → propose `/weekly-learnings month <Month>`
- `vault/03 - export/reports/role/{Month}-{Year}-role-report.html` exists? (only check if `vault/00 - notes/context/declared/role-expectations.md` exists in this vault) → propose `/role-report <Month> <Year>`
- `vault/03 - export/reports/learned/{Month}-{Year}-learned.html` exists? (only check if at least one `/learned` HTML has been generated before in this vault — proves the user uses this cadence) → propose `/learned month <Month> <Year>`

**Audit checks per closed quarter / semester / year** (most recent only):
- `Q{N}-AI-OS.html`, `H{N}-AI-OS.html`, `Year-AI-OS-{Year}.html` in `vault/03 - export/reports/weekly/` → propose `/weekly-learnings quarter` / `semester` / `year` for the missing periods.

**Skip rules (the cadence is the user's call):**
- Pre-vault-adoption periods (before earliest existing report OR earliest daily note) → out of scope. Don't propose reports for weeks/months when the vault didn't exist yet.
- Zero `/learned` reports anywhere → don't propose learned (user doesn't use this cadence).
- Zero role-reports AND no `role-expectations.md` → don't propose role.
- A week with fewer than 3 daily notes → don't propose weekly (insufficient source material; likely a travel week or intentional gap).

**Proposal table format:**

| # | Type | Period | Command | Source confirmed |
|---|------|--------|---------|------------------|
| 14.1 | Weekly | W17 (Apr 20-26) | `/weekly-learnings W17` | 5 daily notes present, no summary.md, no HTML |
| 14.2 | Weekly | W18 (Apr 27-May 3) | `/weekly-learnings W18` | 4 daily notes, no summary.md, HTML exists (secondary-machine bonus run) |
| 14.3 | Monthly | April 2026 | `/weekly-learnings month April` | 4 weekly summaries present |
| 14.4 | Role | April 2026 | `/role-report April 2026` | role-expectations.md present, 22 daily notes |

**Apply step — two modes:**

1. **Propose-only (default):** approval surfaces the command list. User runs each manually when ready. Best for selective backfill.
2. **Run sequentially:** approval chains the invocations in order — `/housekeeping` invokes each canonical command one after another in the same session, waiting for each to complete before moving on. Best for catch-up passes after travel/break weeks. Triggered by `approve-and-run` or `approve all + chain` in the approval phase.

Either mode preserves separation of concerns: `/housekeeping` audits + sequences; the canonical commands (`/weekly-learnings`, `/learned`, `/role-report`) do the actual generation.

**Evidence discipline:** *"W17 daily notes 2026-04-20 through 2026-04-26 present; no summary.md; no HTML — both can be generated in one /weekly-learnings W17 run"* beats *"April is missing reports."*

**Why this bucket exists:** reports are easy to skip — a busy Friday means `/weekly-learnings` doesn't fire; a busy end-of-month means the auto-trigger gets missed; a travel week eats the cadence. Without audit, the `export/reports/` folder becomes Swiss cheese over months. Catching gaps inside the housekeeping rhythm keeps the export surface honest.

#### Bucket 15: Antifragile → USER.md graduation candidates (NEW)

The companion to Bucket 12. Where Bucket 12 promotes structure *within* `antifragile.md` (meta-patterns → core principles section), this bucket promotes patterns *out* of `antifragile.md` into `USER.md` as behavioral rules — closing the loop between learning surface (antifragile entries) and teaching surface (USER.md rules the session reads at startup).

**The principle:** when a meta-pattern accumulates enough evidence that the failure mode is stable and predictable, the rule should graduate from observation to instruction. Antifragile is for learning; USER.md is for teaching. Each graduation reduces the chance of the same failure recurring.

**Detection (scan in this order):**

1. Parse `00 - notes/context/observed/antifragile.md` meta-patterns section. Each meta-pattern has a header (e.g., `### Q. The "I-know-better..."`) and an `- Entries: #N, #M, ...` line listing source entries.

2. For each meta-pattern, count entries + compute last-entry recency:
   - Count = total entries referenced in the `- Entries:` line
   - Recency = most-recent entry's date (parse the `(MMM DD)` or `(YYYY-MM-DD)` suffix in each entry's title)

3. **Flag a meta-pattern as graduation candidate when BOTH:**
   - Entry count ≥ 4
   - Most recent entry ≤ 30 days ago

4. **Skip meta-patterns whose description already carries a `→ Graduated to USER.md` flag** — match on that prefix, because the full line steps 3–4 below write is `→ Graduated to USER.md → ## Personal antifragile graduations → "{rule name}" on YYYY-MM-DD.`, and a literal search for `Graduated to USER.md on` never finds it, so the same pattern re-graduates on every run. One graduation per pattern; subsequent recurrences signal the rule isn't being followed, not that re-graduation is needed.

**For each flagged meta-pattern, draft a rule:**

Synthesize a ≤100-word behavioral rule from the pattern description + the source entries' system-fix sections. The rule should be:
- **Mechanical, not interpretive** — describe what to do/not do in observable terms
- **Trigger-action shape** — "When X, do Y (not Z)"
- **Cite the pattern letter + entry count** in a trailing italic line: *"Graduated from antifragile meta-pattern {letter} ({N} source entries, most recent {date})"*

**Proposal table format:**

| # | Meta-pattern | Entries | Recurrence | Proposed rule | Action |
|---|---|---|---|---|---|
| 15.1 | Q. "I-know-better-than-the-explicit-signal" | 5 (#29, #39, #43, #46, #51) | last 13 days | [draft ≤100-word rule] | [ ] graduate |
| 15.2 | T. "Recovery operation semantics" | 4 (#38, #49, #50, #53) | last 1 day | [draft] | [ ] graduate |

**Apply step (when user approves):**

1. **Check USER.md for `## Personal antifragile graduations` section.** If missing, auto-create at the bottom of USER.md (before `## Command personalizations` if present, otherwise at end) with this intro:
   ```markdown
   ## Personal antifragile graduations

   > Behavioral rules graduated from `antifragile.md` meta-patterns. Each rule emerged from ≥4 entries clustering around the same failure mode. Read at session start as part of USER.md.
   ```

2. **Append the rule to that section** with the format:
   ```markdown
   ### {short rule name}

   {rule body}

   _Graduated from antifragile meta-pattern {letter} ({N} entries, {date} recurrence)._
   ```

3. **Mark source antifragile entries with graduation flag.** For each entry referenced by the graduated meta-pattern, add this line at the top of the entry's body (right after the title, before `**What happened:**`):
   ```markdown
   > **→ Graduated to USER.md → ## Personal antifragile graduations → "{rule name}" on YYYY-MM-DD.**
   ```

4. **Annotate the meta-pattern description** with the same graduation flag inline.

5. **Snapshot `antifragile.md` before editing** with the helper, never a hand-rolled copy: `~/aios/hooks/vault/aios-snapshot "vault/00 - notes/context/observed/antifragile.md"`. It archives to `00 - notes/logs/observed-snapshots/{YYYY-MM}/{YYYY-MM-DD}-antifragile.md`, compares against every existing archive for the day under a lock, and takes the next free letter itself; `identical` on its output is success, not a skipped step (CLAUDE.md § Session End).

**Evidence discipline:** show the entry numbers, dates, and the synthesized rule text. *"Meta-pattern Q has 5 entries (most recent #51, 1 day ago) — proposed rule reads: '{exact text}'"* beats *"Q is ready to graduate."*

**Don't propose:** graduations for fewer than 4 entries (premature), graduations of patterns where the most recent entry is >30 days old (stale, may have self-resolved), or rules that aren't shippable as `≤100 words mechanical-not-interpretive` (refine the synthesis first).

**Why this bucket exists:** antifragile.md grows monotonically. Without graduation, the file becomes a write-only log: lessons captured but never encoded as instruction. The graduation step is what makes the system *actually* antifragile — each graduated rule reduces the future failure rate for its pattern. Patterns that keep recurring after graduation signal a rule defect (re-investigate the rule, don't add another entry).

#### Bucket 16: Radar Health Audit (NEW)

Detect the **"Radar-but-not-Rhythm"** drift pattern: projects that are `status: active` (so they surface on the daily Radar) but haven't actually appeared in any Rhythm block over a meaningful window. These projects collect "awareness" without execution — the operator nods at them daily but never schedules a window. Over time, this is how active drifts into not-actually-active without anyone naming it.

**The principle:** awareness without execution is drift. `/today`'s Radar→Rhythm nudge (see `plugins/aios/commands/today.md` § Radar→Rhythm nudge) catches 7-day-old gaps at the daily level. This bucket catches the *systemic* version: projects that have been Radar-only for **30+ days**, which signals either (a) the project should be honestly demoted to `status: maintenance`, or (b) the operator needs to re-commit by scheduling a window or a re-orientation session.

**Detection (scan in this order):**

1. List all `status: active` projects from `00 - notes/projects/` (read frontmatter).

2. For each, scan the last 30 daily notes (`vault/01 - calendar/{YYYY-MM}/{YYYY-MM-DD}.md`) for the project's `[[wiki-link]]` OR a task line tagged `_(project-slug)_` in any Rhythm block (Morning / Afternoon / Evening — not Radar table, not Parking lot, not Carries forward).

3. **Flag as Radar-only when:**
   - Project is `status: active`
   - Zero Rhythm-block presence in the last 30 daily notes
   - Project is NOT in watch-mode (priority text doesn't contain "watch" / "waiting" / "blocker: external" — watch-mode projects are legitimately Radar-only)

4. **Skip projects flagged within the last 14 days** by a prior `/housekeeping` run (avoid nudge fatigue — give the operator time to either schedule or demote before re-flagging).

**Proposal table format:**

| # | Project | Days Radar-only | Last priority noted | Recommended action |
|---|---|---|---|---|
| 16.1 | [[project-X]] | 42 | "{the single priority from project note}" | [ ] (a) schedule window this week · [ ] (b) demote to maintenance · [ ] (c) interview now |
| 16.2 | [[project-Y]] | 33 | "{the single priority}" | [ ] (a) schedule · [ ] (b) demote · [ ] (c) interview |

**Three response options per project:**

- **(a) Schedule window** — operator adds a calendar block this week (any window — even 30 min) to actually move the project. `/housekeeping` doesn't auto-schedule; it nudges the operator to do it.
- **(b) Demote to maintenance** — `/housekeeping` flips frontmatter `status: active` → `status: maintenance`, updates `_index.md` snapshot, removes from daily Radar. The honest move when the project genuinely doesn't deserve daily attention.
- **(c) Interview now** — trigger a mini-Radar-interview flow (operator confirms category + priority, like the 2026-05-20 full Radar cleanup). Useful when the project's status is ambiguous and a deeper re-evaluation is needed.

**Bulk-mode shortcut:** if the operator says "interview all flagged" at this bucket's review, run the mini-interview sequentially through each flagged project — same shape as the full Radar interview (category question → priority proposal → confirm). Output: updated project notes + updated `_index.md` + commit message capturing the cleanup.

**Why this bucket exists:** the Radar→Rhythm gap was identified 2026-05-20 during a full Radar interview cleanup. Without periodic re-detection, `status: active` becomes a sticky label that survives the project's actual relevance. This bucket forces a real decision — schedule, demote, or interview — instead of letting drift compound.

#### Bucket 17: CLAUDE.md + USER.md health check (NEW)

Comprehensive integrity check of the two operating files that govern every session: `CLAUDE.md` (the system's behavioral contract — universal to all operators) and `USER.md` (the operator's personalization layer). Inspired by [anthropics/claude-plugins-official → claude-md-management](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/claude-md-management) — reimplemented inline so AIOS works standalone (Anthropic plugin is additive, not required).

**The principle:** drift in CLAUDE.md or USER.md is silent and high-blast-radius. A broken wiki-link in a project note misroutes one task. A broken reference in CLAUDE.md misroutes every session for every operator on the template. This bucket catches both files' degradation before it spreads.

**Detection (scan in this order):**

**A. CLAUDE.md health (universal infra — affects every operator):**

1. **Wiki-link resolution** — for every `[[link]]` in CLAUDE.md, verify the target exists somewhere reachable (in `agents/`, `commands/`, `hooks/`, `templates/`, `vault/00 - notes/context/`, etc.). Flag broken links.
2. **Path references** — grep for hardcoded paths (`agents/...`, `agents/...`, `my-agents/...`, etc.) that may be stale post-restructure. Compare against current filesystem.
3. **Section completeness** — required sections present? `# Mandatory First Action`, `## Identity & Greeting`, `## Spawning Sessions`, `## I. Operating Principles`, `## II. Rituals`, `## III. Self-Update`, `## IV. Vault Map`, `## V. Infrastructure`, `## VI. Discipline`. Flag missing.
4. **Personal-slug leakage** — grep for patterns that look operator-specific (real operator usernames, real company slugs, real-person names) that shouldn't be in canonical infra. Flag for de-personalization.
5. **Index consistency** — `## IV. Vault Map → Index Maintenance` lists folders with `_index.md` files. Verify each listed folder actually has its `_index.md`. Flag mismatches.
6. **Command count consistency** — CLAUDE.md, README, SETUP, `commands/_index.md` may reference a command count. Recount actual commands in `commands/` and flag inconsistencies.

**B. USER.md health (operator personalization — operator-specific):**

1. **Identity table — session names match real practice** — read `## Identity` table, cross-check against recent daily notes' "Agent work" entries and session reports. If a listed identity has zero sessions in 30+ days, flag for review.
2. **Sources sections filled, not template placeholders** — verify `## Companies (mounted)`, `## Sources → Google accounts`, `## Sources → Communication`, `## Sources → Growth routines` have real values (not `{your-email}` / `{team-repo-url}` / etc).
3. **Anthropic accounts rotation** — run `bash ~/aios/hooks/claude-identity/claude-identity.sh switch --list`: it fails with the reason if `~/.aios/accounts.json` is malformed. Flag any account in rotation with an expired refresh token.
4. **Companies (mounted)** — once `/company` v2 ships: verify each row in `## Companies (mounted)` resolves to an actual venture folder + tracker file. Flag mismatches.
5. **Command personalizations consistency** — for each `### /{command}` section under `## Command personalizations`, verify the command file exists in `commands/`. Flag orphan personalizations (command was deleted but personalization remains).
6. **Growth routines source paths** — verify each routine's `Project:` wiki-link resolves to an existing project note.
7. **Excluded calendars / personal email** — verify `Excluded calendars` and personal Google account are reachable (or marked optional explicitly).
8. **Personal antifragile graduations** — if `## Personal antifragile graduations` has entries, verify each links to its source antifragile.md entry (the lineage trace).

**C. `CLAUDE.md` weight, the vault's own first, then each project's (the file every session there loads whole):**

0. **The vault's own:** `F="$HOME/aios/CLAUDE.md"`, weighed by step 2 like any other and always shown. It is a framework file that `/aios:update` replaces, so if it is over the line, say so and offer to report it to The-AIOS; never propose editing it here.
1. **Find the files — every Coding or Hybrid project gets a line, measured or not.** For each note in `vault/00 - notes/projects/` whose Current State table says `Type` Coding or Hybrid, read its `CLAUDE.md` row: an absolute path → that file; a relative path → resolved against the project's `Code` path, never against where housekeeping runs; no path → `{Code}/CLAUDE.md`. Show the resolved path in the report. Measure it whenever the file is readable on this machine, whatever mark the row carries (a ✓, no mark or an unknown one), and say so when the mark disagrees with what you found. Otherwise list the project as **"not measured"** with the reason — row ❌ or N/A, row missing, repo not cloned here, file unreadable. A project is never left out of the report silently, and "not measured" is never "healthy".
2. **Weigh each one.** `wc -c < "$F"` for bytes; `bytes × 10 / 37` for the token proxy `tests/claude-md-budget.test.sh` uses. **Flag at 50,000 bytes or more** (~13.5k tokens per session start). For a flagged file, name its five heaviest sections. Everything is counted, in bytes (`LC_ALL=C`): what comes before the first heading is its own entry, a `##` or `###` inside a fenced block (backticks or tildes, indented up to three spaces, closed only by the same fence; CRLF files too) is not a heading, and each `###` is weighed on its own rather than inside its `##` (inlined here because `tests/` is never synced to a vault):

   ```bash
   LC_ALL=C awk 'BEGIN { n = "(before the first heading)" }
        { t = $0; sub(/\r$/, "", t); sub(/^ ? ? ?/, "", t); fence = 0 }
        fc != "" && match(t, /^(`+|~+)[ \t]*$/) && substr(t, 1, 1) == fc { m = t; sub(/[ \t]*$/, "", m); if (length(m) >= fl) { fc = ""; fence = 1 } }
        fc == "" && !fence && match(t, /^(```+|~~~+)/) && !(substr(t, 1, 1) == "`" && index(substr(t, RLENGTH + 1), "`")) { fc = substr(t, 1, 1); fl = RLENGTH; fence = 1 }
        fc == "" && !fence && /^###? / { if (b) printf "%8d  %s\n", b, n; n = $0; sub(/^#+ /, "", n); sub(/\r$/, "", n); b = 0 }
        { b += length($0) + 1 }
        END { if (b) printf "%8d  %s\n", b, n }' "$F" | sort -rn | head -5
   ```

   The weight is almost always a catalogue — every endpoint, table, environment variable or design token — and a catalogue's home is `docs/*.md` behind a one-line stub, with the test that keeps the doc honest reading `docs/` instead.
3. **Propose, never move.** What is a contract and what is a catalogue is the repo owner's call; this check only makes the running total visible, which is what nobody had. A repo can sit above the line on purpose; the proposal says what it costs per session and which sections carry it, and stops there.

**Proposal table format:**

| # | File | Issue | Severity | Recommended fix |
|---|---|---|---|---|
| 17.1 | CLAUDE.md:497 | Wiki-link `[[advisory-jane-doe]]` doesn't resolve (example only, OK to leave) | low | leave |
| 17.2 | CLAUDE.md:382 | Path `agents/` is stale (post-restructure now `agents/`) | high | [ ] update path |
| 17.3 | USER.md:74 | `{operator-personal}@example.com` listed as Personal email — verify still active | low | [ ] confirm |
| 17.4 | USER.md:134 | `### /old-command` personalization has no matching `plugins/aios/commands/old-command.md` | medium | [ ] remove orphan personalization |
| 17.5 | `{repo}/CLAUDE.md` | 347 KB (~94k tokens) loaded whole by every session; its design-system section alone is 42 KB | medium | [ ] move catalogues to `docs/*.md` behind a stub |

**Severity levels:**

- **High** — broken refs, missing required sections, stale paths post-restructure. Affects session behavior.
- **Medium** — orphan personalizations, missing recent activity for listed identities. Suggests drift but not broken.
- **Low** — example-only links, unverified-but-plausible config. Informational.

**Cadence:** monthly minimum; trigger immediately after any major restructure (a folder move, a layer rename, a bulk path change).

**Why this bucket exists:** CLAUDE.md and USER.md are the two highest-blast-radius files in the system. Bucket 13 already covered USER.md drift; Bucket 17 extends to CLAUDE.md + comprehensive cross-file checks (path consistency, ref resolution, section completeness, personal-slug leakage). The 2026-05-21 leakage cleanup (`813aa68`, `679843a`) caught 11 canonical files with personal-slug refs that had silently shipped — this bucket prevents that recurrence by running the check proactively, not reactively.

#### Bucket 18: Upstream source freshness (NEW)

The framework vendors content from upstream repos in two places: **skills** (source-grouped — `skills/aios/`, `skills/superpowers/`, `skills/anthropic/`, etc.) and **MCPs** (each `mcps/<name>-mcp/` may be vendored from an upstream repo). Each vendored folder ships with a `.upstream-sync` file declaring `repo=<github-url>`, `hash=<short-sha>`, `date=<last-sync>`, and optionally `subdir=<path-within-repo>` (for monorepo subdirs) and `note=<human-context>`. This bucket walks all `.upstream-sync` files in the framework, queries each upstream for its current HEAD, and surfaces drift.

**The principle:** vendoring upstream content only adds value if we actually track its evolution. Otherwise we ship stale forks while better versions exist publicly. Bucket 18 surfaces freshness signals so operators can choose to update.

**Detection (one pass, both surfaces):**

1. **Scan for `.upstream-sync`** — `find skills mcps -name '.upstream-sync' -not -path '*/custom/*'` returns every vendored source folder.
2. **For each `.upstream-sync` found:**
   - Parse `repo=`, `hash=`, `date=`, optional `subdir=`, optional `note=`.
   - Query the upstream: `gh api "repos/<org>/<repo>/commits/HEAD" --jq '.sha'` → current upstream HEAD.
   - Compare by **prefix**, never by string equality: the manifest stores the short sha (`hash=<short-sha>`, seven characters) and the API returns the full forty, so `[ "$local" = "$upstream" ]` is false for every vendored source and reports them all `behind` forever. `if [ -z "$local" ]; then sync_status=unrecorded; else case "$upstream" in "$local"*) sync_status=current ;; *) sync_status=behind ;; esac; fi` — an empty `hash=` would otherwise be a prefix of everything and read `current`; a runtime package records `package=<name>@<version>` instead and is checked against the registry's latest version, not a commit — the vendored hash is a prefix of the upstream sha when nothing moved. (`sync_status`, not `status`: that name is read-only in zsh, the session shell, and assigning it aborts the line.)
3. **For `behind` sources** — fetch the commit list since local hash:
   ```bash
   gh api "repos/<org>/<repo>/compare/<local>...HEAD" --jq '.commits[] | .commit.message'
   ```
   Show top 5 commit messages for change summary. If a `subdir=` is set, additionally filter the diff to that path: `gh api "repos/<org>/<repo>/compare/<local>...HEAD" --jq '.files[] | select(.filename | startswith("<subdir>/")) | .filename'` — operator sees only changes relevant to the vendored subset.
4. **For each modified file in the upstream:** propose per-file actions: pull / skip / mark-divergent (we intentionally forked it).

**Proposal table format:**

| # | Source | Type | Status | Behind by | Action |
|---|---|---|---|---|---|
| 18.1 | `skills/superpowers/` | skill | 🟡 behind | 7 commits | [ ] review changes |
| 18.2 | `skills/anthropic/` | skill | 🟢 current | — | — |
| 18.3 | `mcps/atlassian-mcp/` | mcp | 🟡 behind | 23 commits since 2026-05-21 | [ ] review (may require deps + restart) |

**For approved pulls (skills):**
- Update `skills/<source>/.upstream-sync` with new hash + date
- Apply the diff via `git mv` / `Write` for each changed file
- Surface license/attribution requirements (LICENSE files in upstream — copy if changed)

**For approved pulls (MCPs — extra care vs skills):**
- MCP code changes often touch `package.json` / `pyproject.toml` — propose dependency updates alongside source updates
- After applying, **flag restart-required**: the MCP server is a long-running subprocess held in memory by Claude Code (per `feedback_settings_read_semantics.md`); operator must run `claude mcp restart <name>`, or **start a new Claude session** (`/exit` then `claude` again, or *Close the Session* and a new tab in the AIOS App). **Only the session** — the app, the terminal window and the editor can all stay open, and sessions already running keep working, for code changes to take effect
- If upstream introduces breaking changes (renamed tools, changed schemas), surface them prominently — these affect every command/agent that calls the MCP
- Update `mcps/<name>-mcp/.upstream-sync` after successful pull

**AIOS-built MCPs (no `.upstream-sync` file):**
Some MCPs are AIOS-built, not vendored — `nano-banana-mcp`, `pdf-generator-mcp`, `spotify-dj-mcp`, `playwright-mcp`. These have no upstream to track; skip them. Same for npm-proxy MCPs like `stitch-mcp` (auto-updated via npm at install time, no vendoring).

**Cadence:** monthly minimum, or weekly if you're actively pulling from a fast-moving upstream like `obra/superpowers` or `modelcontextprotocol/servers`.

**Why this bucket exists:** the 2026-05-21 skills reorg + MCP attribution sweep made source tracking durable (vendored content lives at `<layer>/<source>/<thing>/` with a `.upstream-sync` manifest). The reorg only pays off if we close the loop — staying current with upstream. Without this bucket, the source folders become museum pieces. With it, AIOS becomes an active integrator of best-in-class skills + MCPs across the ecosystem.

#### Bucket 19: Observed-context lifecycle health (NEW)

**The principle:** the observed-context lifecycle is two-layered — Tier A (patterns, preferences, business, antifragile) receives routed content from session-insights gardening; Tier B (growth, profile, ecosystem) is synthesized one layer above from Tier A + antifragile + daily notes. The forward mechanism (`/close-day`'s session-insights gardening + Tier A routing + Tier B digest) keeps both layers alive day-to-day. But silent drift can still accumulate when `/close-day` is skipped, when routing-execution gets perfunctory, or when individual operators run with older command versions. This bucket is the backstop: a periodic health check that surfaces backlog in both layers.

**Detection (three layers):**

**Tier A layer — Reinforced routing backlog:**
1. Parse `vault/00 - notes/context/observed/session-insights.md` `## Reinforced` section.
2. For each entry, extract the date stamp + `Route to:` tag (if any).
3. Compute days since the entry's date.
4. Flag as backlog if:
   - Entry has `Route to:` tag AND days_since > 7 → "stale Reinforced, route now"
   - Entry has no `Route to:` tag AND days_since > 14 → "untriaged Reinforced, needs target file decision"

**Tier A layer — hard cap enforcement (count check, not just age).** The buffer has explicit caps (CLAUDE.md: **Emerging ≤10, Reinforced ≤5**). The age checks above catch *stale* entries; this catches an *overflowing* buffer regardless of age — a buffer over cap means gardening is falling behind (insights aren't being routed/reinforced fast enough), which silently degrades the compounding. Count the `## Emerging` and `## Reinforced` entries; if either exceeds its cap, flag it (`"Emerging at {N}/10 — route or drop {N-10} before the buffer cannibalizes signal"` / `"Reinforced at {N}/5 — route the oldest to its target file"`). The fix is mechanical (route the routable, drop the resolved), same as the backlog flags above.

**Frontmatter integrity — check this BEFORE trusting any `updated:` date below.**

Scan every file in `context/declared/` and `context/observed/` for a **repeated frontmatter key**:

```bash
# Through `uv`, never `python3` — on Windows that name runs nothing and its silence reads
# like a clean result (CLAUDE.md § Identity & Greeting, step 4a). And the last line always
# prints a count: an empty glob (wrong folder, unreadable vault) must look different from
# "checked everything, found nothing".
uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" - <<'PY'
import re, glob, os
os.chdir(os.path.expanduser("~/aios/vault/00 - notes/context"))
files = sorted(glob.glob("*/*.md"))
for f in files:
    m = re.match(r'^---\n(.*?)\n---\n', open(f, encoding="utf-8", errors="replace").read(), re.S)
    if not m:
        print("NO FRONTMATTER: %s" % f); continue
    keys = re.findall(r'^([A-Za-z_][A-Za-z0-9_-]*):', m.group(1), re.M)
    dupes = sorted({k for k in keys if keys.count(k) > 1})
    if dupes: print("DUPLICATE KEY: %s -> %s" % (f, ", ".join(dupes)))
print("checked %d file(s)" % len(files))
PY
```

**Why this is checked and why the obvious check is the wrong one.** The intuition is to assert the frontmatter *parses* or is *non-empty* — and that would catch nothing, because a duplicate key does not break anything loudly. Measured: PyYAML `safe_load` accepts it and silently takes the **last** value, while a line-scanning `grep -m1` takes the **first**. So the file parses, nothing errors, and **two readers of the same file get two different answers** — which is the failure this whole command exists to surface, hiding inside the metadata rather than the prose.

The cost lands on the one alarm CLAUDE.md calls the reliable backstop: the streak-independent staleness check reads `updated:`, so a stale duplicate makes a freshly-written file report as weeks old — or, reversed, a genuinely stale one report as current. Found live on `growth.md` 2026-09-13 (`'2026-09-09'` shadowed by `2026-08-19`), by a worker that had the file open for an unrelated task.

**Propose:** name the file and the key; the operator decides which value is right. **Never auto-pick** — the two values are two different claims about when something happened, and choosing between them is not a formatting decision.

**Tier B layer — observation freshness:**
1. For each of `growth.md`, `profile.md`, `ecosystem.md`:
   - Read frontmatter `updated:` date.
   - Compute days since.
2. Flag as backlog if:
   - File >30 days stale AND `/close-day` has fired in last 7 days (forward digest should have updated; missing update suggests substance bar failing OR digest skipped)
   - File contains "Day-0 stub" markers (only frontmatter + seed text) AND vault is >30 days old → "fresh stub never written despite vault accumulating content"

**A session's own page (`soul-{name}.md`):** run `uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/context/soul-page.py check`. It lists a page over 4,000 characters, a page whose name has no row in `USER.md` § Identity, and a line with a link, an address or a command. Propose, never edit: what leaves a page is its own session's choice, and an old name's page is the operator's to keep, rename or delete. **A missing page is never reported:** deleting it is an answer.

**Reference-integrity layer — dead command / namespace refs:**

Observed-context files (especially `vault-routine.md`, which is read at *every* session start) drift silently when the framework renames a command or its plugin namespace — the operator's evolved copy keeps teaching the old token long after canonical moved on. This layer catches that class.

1. Build the **live command set** from `plugins/aios/commands/*.md` basenames (the authoritative current command list), plus the known subcommand forms (`company --sync`, etc.).
2. Scan every file under `vault/00 - notes/context/observed/*.md` (and `declared/*.md`) for command/namespace tokens: the literal dead namespace `vault-commands:` and any `aios:{cmd}` / `` `/{cmd}` `` reference whose `{cmd}` is **not** in the live set.
3. Classify each hit:
   - **Dead namespace** (`vault-commands:*`) → renamed to `aios:*` — unambiguous, propose the swap.
   - **Renamed command** (`{cmd}` absent from live set but maps to a known successor — e.g. `sovra-sync` → `company --sync`, `vault-update` → `update`) → propose the rename. Maintain the successor map inline; when unsure of the successor, flag for operator decision rather than guessing.
   - **Historical narration** (the dead token appears inside prose *describing* a past change — common in `antifragile.md`, whose "never delete, supersede" rule means old entries legitimately quote old names) → **do NOT propose a rewrite of the narration**; only flag *active instructions* (e.g. "→ invoke `Skill(vault-commands:close-session)`") that still tell a future session to call a dead token. The test: is the token an *instruction the session would act on*, or a *record of what happened*? Fix the former, leave the latter.

**Proposal table format:**

| # | Layer | File / Entry | Status | Backlog | Action |
|---|---|---|---|---|---|
| 19.1 | Tier A | `session-insights.md` → "Slide-creation as MCP edit surface" | 🟡 Reinforced + Route to: tagged | 11 days unrouted | [ ] route now (auto) |
| 19.2 | Tier A | `session-insights.md` → "Some other entry" | 🔴 Reinforced + no Route to: | 22 days untriaged | [ ] triage target file |
| 19.3 | Tier B | `growth.md` | 🟡 stale | 31 days, last close-day 1 day ago | [ ] run Tier B digest catch-up |
| 19.4 | Tier B | `ecosystem.md` | 🔴 stub | seed text only, vault 78 days old | [ ] write from accumulated business.md + daily notes |
| 19.5 | Ref | `vault-routine.md` (×19) | 🔴 dead namespace | `vault-commands:*` (renamed to `aios:*`) | [ ] swap namespace (auto) |
| 19.6 | Ref | `vault-routine.md` | 🟡 renamed command | `aios:vault-update` → `aios:update` | [ ] rename (auto) |
| 19.7 | Ref | `antifragile.md` #N | 🟡 dead ref in active instruction | `Skill(vault-commands:close-session)` | [ ] fix token only — leave the surrounding lesson |
| 19.8 | Tier A | `session-insights.md` `## Emerging` | 🔴 over cap | 13/10 entries | [ ] route routable + drop resolved to ≤10 |

**For approved Tier A routings:**
- Same logic as `/close-day`'s Tier A routing enforcement (snapshot target files, write the entries, remove from buffer, add `<!-- ROUTED -->` comment).
- Routing-execution is mechanical — substance bar already passed at Reinforced promotion.

**For approved Tier B catch-up:**
- Same logic as `/close-day`'s Tier B observation pass, run as a catch-up over the accumulated backlog rather than one day's worth.
- Snapshot all touched files, read feed-in sources, apply substance bar (timeline / uniqueness / evidence / essentiality), write autonomously.

**For approved reference fixes:**
- Snapshot the touched observed-context file first (per CLAUDE.md observed-context rules).
- Dead-namespace + renamed-command swaps are mechanical text replacements — apply them across the file.
- For active-instruction dead refs in `antifragile.md`, fix **only the token**, never the surrounding lesson (the "never delete, supersede" rule protects the lesson; the dead pointer inside it is a correctness fix, not a deletion).
- Never rewrite historical narration — a record of "we renamed X → Y" must keep quoting the old name to stay legible.

**Cadence:** weekly minimum (the forward mechanism in `/close-day` should keep both layers alive — Bucket 19 is the backstop for when daily ritual is skipped, when an old command version is in use, or when an operator wants explicit verification).

**Why this bucket exists:** observed-context drift is invisible until you measure it (a real vault was found carrying several observed files months past their thresholds at once, with Reinforced session-insights sitting unrouted beside them — none of it visible from inside a normal session). Drift is silent by construction, so the bucket measures rather than asks. 11-49 days marked "Ready to route" but never executed). The forward `/close-day` mechanism (Tier A routing enforcement + Tier B observation pass) addresses the same gap proactively, but Bucket 19 is the periodic floor-check that ensures the forward mechanism is actually firing. Without it, an operator who skips `/close-day` for a week loses both layers silently. The reference-integrity layer was added after a 2026-06-15 catch: an operator's `vault-routine.md` still taught the dead `vault-commands:*` namespace (renamed to `aios:*` weeks earlier) on every session start — canonical's seed was clean, but the operator's evolved copy never caught the rename. A renamed command or namespace is silent rot in exactly the files read at startup; this layer makes it self-surface instead of waiting for an audit.

#### Bucket 20: Skill registration verification (NEW — sibling to Bucket 11)

Bucket 11 verifies the **command** plugin cache. This bucket is its sibling for **skills**: it catches AIOS skills that are authored in the repo but never registered into the skills-dir Claude actually loads — the exact gap that made `accessibility-compliance` return *"I don't have that skill"* before `skills/setup.sh` existed.

**Source of truth:** every skill folder under `skills/<source>/<skill>/` **except** `anthropic/` and `superpowers/` (those are marketplace-provided and live in `~/.claude/skills` already — never re-register them).
**Registered location:** a symlink at `~/.claude/skills/<skill>/` pointing back into the repo (the mechanism `skills/setup.sh` creates).

**Scan:** for each AIOS-origin skill, classify:

- **Authored but unregistered** → skill exists in `skills/` but `~/.claude/skills/<name>` is absent → **not loadable**. This is the primary thing to catch.
- **Name collision** → `~/.claude/skills/<name>` exists but is *not* a symlink into this repo's `skills/` (a real dir, or a symlink to a different source) → a different skill already owns that name.
- **Dangling symlink** → `~/.claude/skills/<name>` is a symlink into `skills/` but its target no longer exists (skill was renamed/removed in the repo).

Show the actual evidence: `ls -la ~/.claude/skills/<name>` per finding — "`accessibility-compliance` authored in `skills/aios/` but no symlink in `~/.claude/skills`" beats "some skills unregistered."

**Auto-apply candidates** (low-stakes, deterministic — **zero-collision**):
- Register unregistered skills by running `bash skills/setup.sh` (`pwsh skills/setup.ps1` on Windows). It is idempotent and **collision-safe by design** — it skips any name already present in `~/.claude/skills` (including the marketplace `anthropic`/`superpowers` folders), so it can only *add* missing AIOS skills, never clobber an existing one. Confirm post-run with `ls ~/.claude/skills/<name>`.

**Propose-only candidates** (need user judgment — never auto-resolve):
- **Name collisions** → an existing different skill owns the name. `skills/setup.sh` already skips these silently; surface them so the operator can decide (rename the AIOS skill, or accept that the existing one wins). Never overwrite.
- **Dangling symlinks** → propose removal (the source is gone), but ask — could be a mid-rename state.

**Restart-required:** yes — the skills-dir is read at **session start**, so after registering, the operator must **start a new Claude session** (`/exit` then `claude` again, or *Close the Session* and a new tab in the AIOS App). **Only the session** — the app, the terminal window and the editor can all stay open, and sessions already running keep working, for the newly-linked skills to load.

**Why this matters:** a skill that isn't symlinked is invisible — agents that name it in their `## Skills` block silently get nothing, and the operator hits *"I don't have that skill."* This bucket is the periodic floor-check that every AIOS-origin skill is actually loadable, mirroring what Bucket 11 does for commands.

#### Bucket 21: File placement drift + structure grammar

Audits the vault against the **File Placement Router** (CLAUDE.md § IV) *and* the **vault grammar** (`templates/aios/vault-grammar.md`) — the router places new files semantically, the grammar governs how existing structure evolves; this bucket catches what slipped through both.

**Scan — placement (the router):**

- **Species mismatch** → a file living in a zone whose question it doesn't answer. The classic: a human-authored, compounding note inside `00/logs/` (logs is for script/system output ONLY). Test each `logs/` root file: written by a script? If no → propose move (usually `reflections/` or a project note). Also check the reverse: machine output accumulating outside `logs/`.
- **Folder-birth candidates (rule of 3)** → 3+ loose files of the same species sitting in a parent without a semantic subfolder. Evidence: list the candidate files + propose the subfolder name (plain noun, species not dates).
- **Unsanctioned bespoke rooms** → custom folders under `00 - notes/` lacking an `_index.md`. Bespoke rooms are legitimate (a family cookbook, a poetry archive) — but deliberate: propose adding the `_index.md`, never removal.
- **Source/deliverable splits** → deliverable sources (filled HTML, deck sources) living only outside the vault (`/tmp`, Downloads) or only as PDF. Propose persisting the source per the router's export rule.

**Scan — structure grammar (run the checklist at the end of `templates/aios/vault-grammar.md`):**

- **Retirement-name drift** → `archive/`, `done/`, `old/`, or date-suffixed variants where the grammar says `_archived/`. One name per concept — mixed conventions tax every future search with "which convention does *this* folder use?"
- **Archive subfolders inside record species** → a record folder (audits, ingests, books, research…) growing a retirement shelf. Records never retire (grammar § 1); propose flattening.
- **Orphaned-obligation archives** → archived notes (`status: archived`) still carrying open tasks/keys that were never re-homed to a successor surface (grammar § 4). Propose the re-home, not just the flag.
- **Alias-less renames** → notes whose git history shows a rename but whose frontmatter has no `aliases:` for the old basename, while inbound `[[old-name]]` links still exist (grammar § 5). Propose adding the alias.
- **Basename collisions** → two linked notes sharing a basename, making `[[name]]` ambiguous (grammar § 5).
- **Roadmap-layer graduation signals (grammar § 7)** → the vault may have outgrown per-note tracking. Check the four signals: project notes repeatedly flagging the line-count ladder because they carry *prioritized cross-project backlogs* (not history); the same initiative's tasks fragmented across 3+ project notes with no surface owning priority; carries bouncing between notes; cross-everything questions no file can answer. **2+ signals firing → surface the recommendation**: instantiate `templates/aios/roadmap-template.md` (one file first; family maps only when that file grows heavy), wire each participating project note's `Roadmap` row, keys per the truth-flip contract. This is the framework's existing opt-in layer — the bucket's job is noticing *when it's worth offering*, never installing it. Adoption is entirely the operator's call, and "not yet" is a fine answer that shouldn't be re-proposed for 30+ days.

**Scan — context reach (what a session can actually find).** A session finds things through the context floor (`hooks/context/context-floor.py`), the `_index.md` files and wiki-links. A file none of those reach is, for the AIOS, a file that does not exist. Each finding names the file, the proposed home and the rule behind it:

- **Unreachable files** → a note inside an indexed folder (one with an `_index.md`) that its index does not list and no other note links to. Folders without an index (`01 - calendar/`, `00 - notes/logs/`, `04 - backups/`, and any room that has not grown one) are reached by date, by tools or by search, and are not scanned. Propose a home and the index line, or a link from the note it belongs with.
- **Duplicates** → the same content, or the same topic written twice, in two places. Name the one to keep (the one the indexes and links already point at) and propose merging the other into it.
- **Context weight** → large files or binaries (PDFs, images, exports) inside the folders sessions read at start: `context/declared/`, `context/observed/`, `context/ventures/`. **Skip any venture folder synced from a company** (listed under `USER.md` → `## Companies (mounted)`): the next `/aios:company --sync` would put the file back, so propose the move in the company's own repo instead. Propose `02 - assets/` for raw inputs, `03 - export/` for deliverables, leaving a one-line pointer behind if a note relies on it.
- **Stranded operator statements** → a preference, a decision or a fact about the operator written in passing in a daily note that belongs in a context file (`preferences.md`, `working_style.md`, a project note's Decisions Log). Quote the line and propose where it belongs; never copy it without a yes.
- **Loose files** → files at a folder's top level beside an existing subfolder for their kind (a deck beside `decks/`, an invoice beside `invoices/`). Propose the move into it.

**A declined finding is not proposed again** unless the file changed since: the log's `## Declined` section lists each one with the file's date, and the next run skips it. A *deferred* finding (`## Deferred`) is proposed again.

**Propose-only — never auto-move.** Placement and structure are semantic judgment; the operator approves each move. On approval: `git mv`, update wiki-links pointing at the old path (grep first), update affected `_index.md` files — and for anything beyond a handful of files, execute via the **`vault-migrations`** skill (dry-run → inventory-verify → write), never ad-hoc.

**Why this bucket exists:** placement drift is invisible until retrieval fails — the file exists but nobody finds it because it lives where it was *born*, not where it'll be *asked for*. Caught 2026-06-04 in the reference vault: a strategy-rich conference capture filed in `logs/` next to a machine-written bridge beacon — same folder, opposite species. The grammar half was added 2026-09-06 after a reference vault's full structure pass surfaced the drift classes the router alone never catches (mixed retirement names, record-species archives, alias-less renames) — the router fires at file *birth*; these accumulate as structure *evolves*. The router + grammar are the forward mechanism; this bucket is the periodic backstop.

#### Bucket 22: Agent-output gate health (NEW — comprehension-debt sibling)

Comprehension debt (CLAUDE.md § VI) compounds when the operator trusts a gate that no longer catches what it should. This bucket is the periodic spot-check: sample agent-shipped work and verify the test/review/build that approved it actually catches the failure mode the operator cares about. **"Gates rot"** — a suite that stays green while the behavior silently broke is worse than no gate, because it manufactures false confidence. Where the `/close-session` comprehension ledger catches un-grasped *output*, this catches un-verified *gates*.

**The principle:** an unattended loop is an unattended attack surface; the defense is periodically confirming the gate still gates. The operator can't keep comprehension debt low if the thing supposedly catching agent mistakes has quietly stopped doing so.

**Detection (scan in this order):**

1. Identify project repos with autonomous / agent-driven changes in the last 30 days — commits by spawned workers, other agent sessions, or `/aios:update`, or projects whose Current State notes recent agent activity.
2. For each, sample N (default 2–3) recently-merged agent-authored changes.
3. For each sample, surface **what gate approved it** (test suite / typecheck / lint / build / human review) and pose the operator the spot-check question: *"does this gate actually catch the failure mode you care about here, or did it just pass?"*

**Permission re-audit cadence (links Bucket 10).** Bucket 10 audits permission *content*; this adds the *clock* the comprehension-debt security note calls for — surface any project whose `.claude/settings.json` permissions haven't been reviewed in **30+ days**, and propose a Bucket-10 pass on it. (A loop tested read-only that quietly gained a write permission "for convenience" is the canonical scope-creep this catches.)

**Proposal table format:**

| # | Change (agent-shipped) | Approving gate | Spot-check verdict | Action |
|---|---|---|---|---|
| 22.1 | `[[project-X]]` auth refactor (#142) | test/auth suite | 🟢 catches the real failure | — |
| 22.2 | `[[project-Y]]` webhook handler (#88) | lint + build only, no behavior test | 🔴 hollow — passes but wouldn't catch a bad payload | [ ] add a payload test to project to-dos |
| 22.3 | `[[project-Z]]` `.claude/settings.json` | — | 🟡 permissions unreviewed 47 days | [ ] run Bucket 10 on this repo |

**Propose-only — never auto-resolve.** The verification is the operator's judgment; the model can't certify a gate catches a failure mode the operator cares about. Where a gate is found hollow, propose a concrete follow-up (strengthen the test, add the missing case) routed to the project's to-dos — don't edit the test here.

**Evidence discipline:** name the change, the exact gate, and what it would miss. *"#88 merged green on lint+build but has no test asserting webhook-signature rejection — a forged payload would pass"* beats *"webhook tests look weak."*

**Why this bucket exists:** comprehension debt has a prevention axis, not just a detection axis. The `/close-session` ledger surfaces what the operator hasn't grasped; this bucket confirms the automated gates they're *trusting instead of grasping* still earn that trust. Gates that rot turn "the loop has it covered" into a false statement no one notices until production.

#### Bucket 23: Truth-surface drift (NEW — ship-time truth-flip backstop)

The ship-time truth-flip contract (CLAUDE.md § Discipline) *prevents* drift at ship time; this bucket *detects* what slipped through anyway — a session that ended before flipping, a ship performed outside any session (browser upload, a counterparty acting), a label that was already wrong. Two lanes:

**Lane 1 — project-note freshness (every operator, zero config):**
1. For each **active** project note with a `Code` path in its Current State: compare the repo's last-commit date (`git -C {path} log -1 --format=%cs`) against the note's frontmatter `updated` / file-modified date.
2. Note older than its repo's recent activity → propose: *"note may lag reality — reconcile Current State + to-dos against the last {N} commits."*
3. Inverse heuristic for Drive/non-coding projects: `status: active` but the note untouched for 21+ days → propose an honesty check (still active, or `maintenance`?).

**Lane 2 — keyed-roadmap edge cases (only if any `type: roadmap` file exists in the vault; else report "no roadmap files — lane skipped, 0 proposals"):**
- **Stale live roadmap:** status live but no key flipped in 14+ days → propose: reconcile or archive (via the retirement checklist — zero open keys).
- **Archived with open keys:** `status: archived` but non-✅/❌ key rows remain → violation; propose re-homing each open key to its project note.
- **Keys outside roadmap files:** key-definition-shaped lines (`^- [A-Z]{2,4}-\d+ ·`) in files *without* `type: roadmap` frontmatter → drift-bait; propose stamping the frontmatter or de-keying the list.
- **Cross-file key collisions:** the same key defined in two live roadmap files → propose a prefix rename in the younger file. **Read the collision's SHAPE first, because the common case is not two roadmaps.** A snapshot is a byte-for-byte copy, so every archived roadmap carries `type: roadmap` + `status: live` and answers the resolution test like the original — a vault that archives diligently shows *one* key colliding across *many* files. **The count is the tell: two files means two roadmaps; many files, all under `logs/`, means the grep was unscoped.** Re-scope (CLAUDE.md § Ship-time truth-flip, rule 1) and re-run before reporting anything. **Never propose renaming a key inside an archive** — an archive is a record, and a record may not be edited to settle a dispute it was never party to; the other wrong move is renaming the key in the *live* file to escape a conflict this bucket's own unscoped grep manufactured. Report a genuine collision only when every colliding file is a live roadmap the operator maintains. Generally: **a finding whose magnitude scales with the operator's good habits is a finding about the instrument.**

**Proposal table format:**

| # | Finding | Evidence | Action |
|---|---|---|---|
| 23.1 | `[[project-X]]` note lags its repo | note updated {date} · repo last commit {date} (+{N} commits since) | [ ] reconcile |
| 23.2 | roadmap `{file}` stale-live | no key movement in {N} days | [ ] reconcile or archive |

**Propose-only.** Flips and re-homes are the operator's call at packet review.

**Why this bucket exists:** every prevention needs its detection twin. Without this sweep, one missed flip silently re-opens the gap between what the vault says and what reality did — exactly the drift class the truth-flip contract exists to close.

#### Bucket 24: Memory-pressure channeling (NEW — cache-vs-database hygiene)

Auto-memory (`MEMORY.md` + its note files) has a hard ceiling (~25KB / 200 lines). Past ~18KB or ~150 entries, a compaction that only *trims* silently drops durable context. This bucket catches the pressure early and proposes the non-lossy fix — channel WHAT to the vault, compact the HOW (CLAUDE.md § Context Hierarchy → *Memory-pressure channeling*).

1. Measure `MEMORY.md` size + index-entry count (`wc -c` + count of index lines).
2. If **> ~18KB OR > ~150 entries** → propose a **channeling pass**, not a bare compaction:
   - Triage the index: mark each entry *WHAT* (a fact with a canonical vault home) or *HOW* (tool/process rule).
   - For each WHAT: name its authoritative vault home (an observed-context file or the project note's Current State) via the File Placement Router.
   - Then compact the HOW residue (merge dupes, drop graduated rules).

**Proposal table format:**

| # | Finding | Evidence | Action |
|---|---|---|---|
| 24.1 | `MEMORY.md` near ceiling | {KB}KB · {N} entries (ceiling ~25KB / 200) | [ ] channeling pass (channel WHAT → vault, compact HOW) |
| 24.2 | `{memory-entry}` is WHAT, not HOW | duplicates `{vault-file}` (correlated staleness) | [ ] channel to `{home}`, remove from memory |

**Propose-only.** The operator confirms which entries channel where at packet review — memory-vs-vault authority is a judgment call.

**Why this bucket exists:** a full cache is a *silent* failure mode — above the ceiling the index loads only partially and the model quietly stops "remembering" whatever fell off the end, with no error to either party. Detecting the pressure *before* it tips, and channeling durable facts to their canonical home, keeps memory a lean HOW-cache and the vault the authoritative WHAT-database.

#### Bucket 25: Spawned-output placement drift (NEW — spawn-brief destination discipline)

Spawned workers can't see the vault's placement conventions — output drifts, or lands provisionally in the `_inbox`, unless the brief routed it by type (CLAUDE.md § Spawning Sessions). This bucket empties the inbox and catches anything mis-filed — **especially an export that got dropped as if it were a reflection.**

1. **Empty the `_inbox`.** Scan `vault/00 - notes/reflections/_inbox/` (the provisional landing zone) for anything sitting there → propose its real home via the File Placement Router: **is it audience-facing? → `03 - export/{type-or-venture}/`** (the export safety net); one project's state → the project note; compounds → the best-matching `reflections/{subfolder}` (`research`, `audits`, …). Nothing should live in `_inbox` past one sweep cycle.
2. **Catch exports mis-filed as reflections.** Scan `reflections/**` for files that read as audience-facing deliverables (a deck, a client-facing report, an EPK) → propose moving to `03 - export/`. This is the specific miss the `_inbox` fallback can't prevent on its own — a worker (or a hurried brief) that filed an export into reflections.
3. **Catch output that missed the vault entirely.** Agent-produced artifacts referenced from scratch paths, `/tmp`, or worker-cwd in recent daily notes → propose relocating into their router home (or `_inbox` if genuinely unclassifiable yet).
4. **Fix the source.** Any spawn pattern that repeatedly drifts (same agent, same wrong place) → propose adding an explicit destination line to that agent's brief template, so prevention improves over time.

**Proposal table format:**

| # | Finding | Evidence | Action |
|---|---|---|---|
| 25.1 | `reflections/_inbox/{file}` awaiting filing | landed {date}, {N} days idle | [ ] route to `export/` · project note · `reflections/{sub}` |
| 25.2 | export mis-filed as a reflection | `{file}` is audience-facing, sits in `reflections/` | [ ] move to `03 - export/{type}/` |
| 25.3 | spawned output outside the vault | `{path}` referenced in {daily-note} | [ ] relocate to its router home |

**Propose-only.** Re-homes are the operator's call at packet review.

**Why this bucket exists:** the spawn-brief routing rule (§ Spawning) *prevents* drift at spawn time; this is its detection twin. The `_inbox` guarantees nothing is ever lost, but a provisional zone only works if it's actually emptied — this sweep empties it, and its export-check (step 2) is what stops an audience-facing deliverable from silently decaying in `reflections/` because a worker guessed wrong.

#### Bucket 26: Antifragile fix-verification (NEW — REPORT-ONLY, never edits)

**The gap.** Every `antifragile.md` entry states a **system fix**. Buckets 9, 12, 15 and 19 check the file's *structure*, *volume*, *promotion* and *lifecycle* — **not one of them ever checks whether the stated fix actually shipped.** An entry claiming *"system fix: X"* where X was never applied is a check that cannot fail — sitting inside the very file whose job is cataloguing checks that cannot fail. This bucket closes that loop, and only that loop.

> **HARD CONTRACT — this bucket is READ-ONLY on `antifragile.md`. It has no write path at all.** It never edits, annotates, tombstones, reorders, condenses or deletes an entry, and it never adds one. Its *entire* output is rows in the Phase-2 review packet. A finding here is **a question for the operator, never an action** — because "the fix isn't there" has three very different causes and this bucket cannot tell them apart: the fix genuinely regressed · the fix moved (renamed file, refactored path, graduated into `CLAUDE.md`) · or the entry's wording was always aspirational. Only the operator knows which.

**How to check (cheap, mechanical, bounded).** Do **not** audit all entries — sample. Take the **most recent 15 entries** plus any entry whose fix names a **path, filename, command, or hook** (those are the falsifiable ones; a fix phrased as a judgment — *"pause before asserting"* — is not mechanically checkable and is **out of scope, not a finding**). For each:

1. **Extract the claimed artifact** from the entry's `**Fix:**` / `**System fix:**` line — and extract **only an artifact the fix CLAIMS TO HAVE PRODUCED**. Three exclusions, each of which produced a false positive on the first real run (2026-07-27: **4 of 5 flags were extraction errors, 1 was a genuine regression**):
   - **A flag is NOT an artifact.** A fix can name a flag to *mandate* it or to *forbid* it — *"always pass `--foo`"* and *"never pass `--foo`"* both mention `--foo`. String presence proves neither, so a flag is **UNCHECKABLE** by construction. Do not probe it.
   - **A file the fix tells you to READ ELSEWHERE is not an artifact this fix creates.** A fix like *"inspect a plugin's manifest before installing it"* names a third-party file that the vault should never contain. Skip it — the fix produced a habit, not a file.
   - **When the fix's success condition is ABSENCE, presence is the failure — so never probe it as if present==good.** A fix that *reverted* an over-reach, deleted a stray tool, or retired a path is working precisely when the artifact it names is **gone**. If the fix line says removed / reverted / deleted / retired of the artifact it names, mark **UNCHECKABLE** and move on. Probing it inverts the verdict and reports success as failure.
2. **Verify it exists now — and resolve by BASENAME, following symlinks.** Entries name artifacts the way a human writes them mid-incident (`plugin.json`, `masters/roadmap.md`, `positioning.md`) — **not** as paths relative to any one root. So probe with `find -L {vault} {canonical} {~/.claude} -name "$(basename "$artifact")"`, plus `grep -c` for a string inside the file it names, `command -v` for a binary, `launchctl list` for a launchd job, or the settings key for a hook.
   > **Include `~/.claude/` in the roots, and exclude `antifragile.md` from the results.** Fixes routinely install machine-state there (a monitor script, a launchd plist, a settings key) — the one genuine finding on the first real run was a `~/.claude/monitors/` script that had vanished, and it was invisible until that root was added. Conversely, a match **inside `antifragile.md` itself** is the entry quoting its own artifact: self-referential, can never fail, and therefore worthless as evidence (it is what made two flag probes read PRESENT for the wrong reason).
   > ⚠️ **Two traps, both measured on a live vault 2026-07-27 — a naive probe scored a 100% false-positive rate here.** (1) A **bare filename joined to a root** misses every artifact that lives in a subdirectory: `test -e ~/aios/plugin.json` fails while `plugins/aios/.claude-plugin/plugin.json` exists. (2) **`find` does not follow symlinks without `-L`**, and `~/aios` is commonly a symlink to the vault — so an un-`-L`'d probe traverses *nothing* and every entry reads ABSENT. Every entry the first trial run flagged turned out to be a probe error rather than a regression. **If your first pass flags most of what it checks, suspect the probe, not the file** — that ratio is itself the signal.
3. **Classify** — and note the asymmetry: only the first two are findings.
   - **PRESENT** → nothing to report. Silent.
   - **ABSENT** → report as `unverified` with the exact probe that failed.
   - **UNCHECKABLE** (judgment-phrased, or the artifact lives on a machine/repo this vault can't see) → **not a finding.** Do not report it as a miss; a check that can't run is not a check that failed — conflating the two is the same unfalsifiable-check mistake this bucket exists to catch.
4. **Report** as: *"#N claims fix `{artifact}` — probe `{exact command}` returned {result}. Cause unknown: regressed / moved / aspirational? Operator confirms."* **The probe you print must be the command you actually ran, verbatim** — not a rendered template. On the first real run the report printed a `find -L … -name` string for artifacts the code had actually probed with `grep`, which made the finding unreproducible by the operator and hid *which* branch had failed. If you cannot paste the command as executed, you do not have a finding.
5. **State COVERAGE — mandatory, every run, even when there are zero findings.** This bucket **samples**; it does not audit. A packet that reports only findings lets a silent cap read as *"everything checked out"*, which is the exact false-completeness shape this bucket exists to catch (a clean result is meaningless until you know what it measured). So every run emits one line, unconditionally: *"Fix-verification: **{T}** entries in file · **{S}** sampled (recent 15 + artifact-naming) · **{P}** present · **{A}** absent · **{U}** uncheckable (judgment-phrased) · **{K}** skipped as out-of-sample."* The numbers must reconcile (`S = P + A + U`, `T = S + K`) — if they don't, the sampler is broken and that is itself the finding. **Never emit "no findings" without this line beside it.**

**Evidence discipline:** paste the **exact probe and its exact output**. *"entry #N claims `hooks/git/pre-commit` is installed; `find -L … -name pre-commit` → not found"* beats *"some fixes look stale."* If you cannot state the probe, you do not have a finding.

**Don't propose:** any edit to `antifragile.md` (this bucket has no write path — see the contract above) · re-wording an entry to match reality (*their original phrasing IS the evidence*, per Bucket 12) · marking an entry superseded on the strength of a failed probe alone (that's Bucket 12's operation, and it needs the operator's cause-determination first) · findings for judgment-phrased fixes · findings for artifacts outside this vault's visibility.

**Why this bucket exists:** the file's whole value is that its lessons are *load-bearing* — a fix that silently never shipped converts a lesson into folklore while the entry still reads as closed. It is deliberately **report-only** because the failure mode it hunts (a confident claim nobody re-verified) is the same one an over-eager auto-fixer would introduce: the safe move is to surface the doubt and let the operator resolve it. Sibling to Bucket 22 (agent-output gate health), which asks the same question of *tests* rather than of *lessons*.

#### Bucket 27: Same-family judge (NEW — REPORT-ONLY, never edits)

**The gap.** A model cannot dock points for a systematic tendency it shares. So any place a **Claude model scores Claude-authored prose** is a check that cannot fail in one specific direction — the house style common to author and judge is invisible **by construction**, and nothing about the resulting score looks wrong from the inside. This is the *instrument sharing the bias of the thing it measures*, in its quality-scoring form; its better-known sibling is a check that asserts success from its **position in a pipeline** rather than from anything about the artifact.

It runs for months without complaining, which is why it needs a periodic sweep rather than a one-time fix. Reported by an operator who found it in their own verify layer after two months of clean runs — and the same mistake sits in public: a leading creative-writing leaderboard uses a Claude model as its judge and ranks a Claude model first, while an independent benchmark judged by professional human writers on thousands of blind pairwise comparisons produces a different winner. Same question, different ruler, different answer.

> **READ-ONLY.** This bucket never rewrites a scorer. Its output is rows in the Phase-2 packet, because the fix is a design decision with a cost (crossing to another model family sends content off-machine — see [`MODEL-ROUTING.md`](../../../MODEL-ROUTING.md)) and that is the operator's call, not housekeeping's.

**How to check (cheap, mechanical, bounded).** Grep the operator's own surfaces — `hooks/custom/`, `skills/custom/`, `agents/custom/`, `plugins/custom/`, and any routine files — for a Claude invocation (`claude -p`, `claude --print`, the Agent tool, an Anthropic SDK call) that sits within ~15 lines of **scoring vocabulary**: `score`, `rate`, `grade`, `rubric`, `judge`, `evaluate`, `critique`, `/10`, `rank`, `voice_score`, `quality_gate`. Report at most **5** candidates per run, most-load-bearing first (a scorer wired into a gate that blocks publishing outranks one in a scratch script).

**The distinction that keeps this quiet — authorship, not the verb.** Most `claude -p` calls are not findings, and a bucket that flags them all gets ignored:

- **NOT a finding — reading an artifact Claude did not write.** Captioning video frames, OCR interpretation, summarising a PDF, extracting structure from a transcript. AIOS ships exactly this (`hooks/media/video-watch.py` captions frames with `claude -p`). Measurement, not self-grading.
- **NOT a finding — a deterministic scorer.** Anything that *counts* (tells per 1,000 words, paragraph bursts, line lengths, link density) has no judge to be biased. The [`voice-gate`](../../../skills/aios/voice-gate/SKILL.md) skill is this on purpose; where a countable proxy exists, counting is strictly better than judging and needs no cross-family call at all.
- **NOT a finding — factual or structural verification.** *"Does this cite a source that exists?"*, *"is this valid JSON?"*, *"does this contradict the brief?"* have answers independent of house style.
- **A FINDING — a Claude model scoring the prose quality, voice, or style of Claude-authored text**, especially when the score gates something (publishing, a commit, a promotion between buffers).

**Report as:** *"`{file}:{line}` scores Claude-authored prose with a Claude model (`{the invocation}`, scoring term `{term}` at line {n}). Same-family judge — it cannot penalise a shared tendency. Options: make it deterministic (count a proxy), or cross the family via `hooks/pipeline/openrouter.py`. Which fits?"*

**State COVERAGE, every run, even at zero findings:** *"Same-family judge: **{N}** Claude invocations scanned across **{F}** operator files · **{S}** near scoring vocabulary · **{R}** reported · **{X}** excluded as reading-not-grading."* A silent zero is indistinguishable from a sweep that never ran.

**Don't propose:** rewriting a scorer (read-only) · flagging every `claude -p` (the authorship distinction above is the whole point) · flagging canonical's own hooks, which are readers rather than graders · a cross-family call for something a counter could measure — that trades a privacy boundary for a problem a `wc` would solve.

#### Bucket 28: Containment rung drift (NEW — REPORT-ONLY, never edits)

**The gap.** [`FORTRESS.md`](../../../FORTRESS.md) § The containment ladder describes six rungs from the default install to a two-machine build. **Which rung an operator is actually on is measurable, and nothing measures it on a cadence.** Containment degrades the way it always does — a key exported into a shell rc during a debugging session and never moved back, a hook that stopped being installed after a machine rebuild, a repo that went public. None of those announce themselves, and the operator's *impression* of their own setup is exactly the thing that is wrong.

> **READ-ONLY.** This bucket never edits a shell rc, never installs a hook, never touches `~/.ssh/`, the keychain, or any system security setting. Its output is rows in the Phase-2 packet. A containment change is the operator's own hands, always — offer the exact command, let them run it.

**How to check.** Run the probe block from `FORTRESS.md` § *Which rung am I on?* verbatim — **do not re-derive it here.** That block and its reading notes are the single home for the probes; a second copy in this file would be a second implementation, and the one a session obeys is whichever it reads first. This is the same rule that had this command claiming "23 buckets" while 27 were live.

**Report the rung, plus any *regression* since the last run.** A stable rung is not a finding; a rung that went **down** is. Phrase it as evidence, never as a score:

> *"Rung 2 → rung 1 since the last check: `~/.zshrc` now exports `FOO_API_KEY` (was in `~/.config/aios-secrets/` on {date}). Moving it back is one command — want it?"*

**Two calls this bucket must make honestly:**

- **A failing low rung outranks a passing high one.** An operator with a two-machine fortress and a key in their shell rc is on rung 1. Lead with the key. Containment is the weakest link, not the priciest component.
- **Rung 5 is not a goal.** If the operator has one machine and no unattended agents, say plainly that rung 3 is the end of the useful ladder for them. A recurring nudge toward $600 of hardware is a subscription to being ignored.

**State COVERAGE, every run, even at zero findings:** *"Containment: rung **{N}** · **{P}** probes run · **{U}** could not run ({which}) · **{R}** regressions since {date}."* **A probe that could not run is excluded from the verdict and named** — a rung claimed on the strength of a probe that never executed is worse than no verdict, and five of these probes have historically failed toward a *false pass*.

**Don't propose:** editing a shell rc, installing anything, or touching security settings (read-only) · a finding for a rung the operator has deliberately declined · buying hardware · re-deriving the probes into this file.

#### Bucket 29: Headless `claude -p` without a tool allowlist (NEW — REPORT-ONLY, never edits)

**The gap.** A headless `claude -p` with no `--allowedTools` will use whatever the machine permits. Canonical's own invocations are guarded by a CI lint — but **`tests/` is Tier 0 and never reaches an operator vault**, so that lint protects canonical and does nothing for the operator's own `hooks/custom/`, `skills/custom/`, routines and scripts. This bucket is the operator-side half. (Proposed by the operator who reported the finding, who put it in *their* housekeeping first; canonical initially placed it only in CI, which was the right call for canonical and the wrong one for everyone else.)

**Why it matters more than it looks.** A published RCE against Claude Code came from a *"summarise this website"* request. The vendor's response is the load-bearing part: **auto mode is a convenience feature backed by a best-effort classifier, not a security boundary** — the real boundary is OS isolation and egress control. In a routine fleet, a headless call spawning another headless call is the normal topology, so a rogue one does not look anomalous. Any call that puts *fetched text* into a prompt — a page title, an email body, a transcript — is the shape that matters.

> **READ-ONLY.** Never edit a hook to add flags. Adding a tool restriction can break a working automation, and only the operator knows what each call legitimately needs.

**How to check.** Scan the operator's own `.py` / `.sh` under `hooks/custom/`, `skills/custom/`, `plugins/custom/`, and any routine scripts, for a statement that **invokes** `claude -p` without `--tools` **and** `--setting-sources user,project`. An invocation that relies on `--allowedTools` counts as unguarded, with or without `--permission-mode`: the allowlist is additive to every *"allow always"* rule accumulated in `.claude/settings.local.json`, so on a vault used daily it inherits broad `Read` and `Bash`. Two disciplines make this quiet rather than noisy:

- **Join line continuations and strip comments FIRST.** A first version of canonical's lint was wrong five times out of five — two hits were continuation lines whose `--allowedTools` sat on the *next* line, three were log strings that merely mention `claude -p` in prose.
- **The invocation shape is language-specific.** In shell it is a command line; in Python it is an argv list (`[claude, "-p", …]`). A bare `claude -p` inside a Python string is documentation, never a call.

**Report as:** *"`{file}:{line}` invokes `claude -p` without `--tools` + `--setting-sources user,project`. If any text in that prompt comes from outside the vault (a fetched page, an email, a transcript), it is worth containing. Three of the four obvious fixes do not work — see `MODEL-ROUTING.md` § Verify an id before you trust it."*

**Carry the three traps into the report**, because an operator who reaches for the obvious fix will pick a broken one: `--allowedTools ""` is swallowed (the flag is variadic and eats a following prompt) · `--permission-mode manual` does **not** block · `--disallowedTools` is a denylist, so `Write`, `Edit` and `Agent` survive it. The form that holds: `claude -p '<prompt>' --tools "<only what it needs>" --setting-sources user,project --strict-mcp-config --permission-mode default` (`--tools ""` when it needs none) — `--tools` because an allowlist inherits every accumulated *"allow always"* rule, `--setting-sources` to drop that local layer, and the explicit mode because a machine-level `permissions.defaultMode: "auto"` silently outranks it. A job that runs `Bash` also needs the OS sandbox denying the secrets folder.

**Then check the sandbox of the headless calls that run `Bash`** — those whose `--tools` includes `Bash`. Each should pass its own `--settings <file>`, and that file should carry:
- `sandbox.autoAllowBashIfSandboxed: false` — while it is `true` (the default) the sandbox approves every Bash command, so `--allowedTools` and `--permission-mode default` stop nothing.
- `sandbox.filesystem.denyRead` naming the secrets folder and every MCP token folder that exists on this machine (at least `~/.config/aios-secrets` and `~/.google_workspace_mcp`). A `permissions.deny` `Read(...)` rule does not count: it does not stop sandboxed `cat`.

Report as: *"`{file}:{line}` runs headless `Bash` {with no `--settings` file / with `{settings file}`, which leaves Bash auto-approved / does not deny reads of `{folder}`}. The settings, and why they go in a file only the job loads, are in `MODEL-ROUTING.md` § Verify an id before you trust it."*

**Then read the allow lists those calls inherit** — the user layer (`~/.claude/settings.json`) and the project layer (the vault's `.claude/settings.json`), both kept by `--setting-sources user,project`. Report every `Bash(...)` rule that names an interpreter or a directory of scripts with a wildcard (`Bash(python3 *)`, `Bash(bash ~/aios/hooks/:*)`, `Bash(node *)`): each lets a headless Bash job run anything under it. Report as: *"`{file}` allows `{rule}`, which every headless Bash call inherits. Two ways to close it: narrow the rule to the scripts you run (this also changes your interactive sessions, which will prompt where they didn't), or leave your settings alone and run the routine from its own folder with its own `.claude/settings.json` and `--setting-sources project`, which keeps neither your user rules nor this project's."* Name both; the choice is the operator's. Report only; never edit.

**Never report the operator's interactive sandbox settings for this** (`~/.claude/settings.json`, the vault's `.claude/settings*.json`). Auto-approve there is what keeps a sandboxed session usable, and denying a token folder there breaks tools that read it, `/today` included. An operator told their global sandbox is "missing" these would fix the wrong file and break their own sessions. Never edit any file.

**State COVERAGE, every run:** *"Headless calls: **{N}** invocations found across **{F}** operator files · **{G}** already name their tools · **{R}** reported. Headless `Bash` calls: **{B}** · **{K}** pass a `--settings` file configured as documented."*

**Don't propose:** editing a hook (read-only) · flagging a call whose prompt is entirely vault-local and fixed · flagging prose or log lines that mention `claude -p` · verifying a fix by asking the agent what tools it has — under a restrictive allowlist it still lists `Bash` and `Write`, because it is describing its **schema**, not its permissions. **Only an absent side effect is evidence.**

#### Bucket 30: Spawned workers that loaded no operator context (NEW — REPORT-ONLY, never edits)

**The gap.** `CLAUDE.md` tells a spawned worker to load context, and nothing anywhere reports when it doesn't. The failure is silent by construction: the worker still answers, still sounds right, and is simply missing whatever would have made the answer *this operator's* rather than merely correct. No error, no empty output, no tell.

**Run the shipped detector — do not re-implement it:**

```bash
uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/context/context-load-audit.py
```

**Why a hook and not a spec here.** The obvious implementation is wrong in one specific, reproducible way, and it was written that way once: a worker typically does `cd "<vault>/00 - notes/context/observed" && grep '^### ' antifragile.md …`, so matching only `context/(declared|observed)/<file>.md` misses every such read. That version reported three workers at zero who had in fact read the whole floor. **A check that under-reports is worse than none, because its clean answer gets trusted** — so the instrument is code with its own tests, and this bucket calls it.

**What it measures.** Only `tool_use` events in `~/.claude/projects/*/<sessionId>.jsonl` — never prose, never `tool_result`. A transcript mentions context paths constantly; only a tool call is evidence a file was opened. It separates **titles-only** reads (the floor) from **full** reads, because a floor degrading to nothing looks identical to a floor that is firing if you only count files.

**Compaction does not affect it.** Compaction rewrites the model's context window; the transcript on disk is append-only. Measured on a live session with 8 compaction events: all 10,241 `tool_use` records, spanning seven weeks, were still present. The audit sees what a session *did*, not what it still remembers.

**It aborts rather than reassures.** Primary sessions are the control — the names in `USER.md`'s `## Identity` table, which run the full ritual, so they must score. A vault with none declared gets an abort that says how to declare one. If none does, the detector prints `ABORT: the detector is broken, not the workers` and reports nothing else. A scan that cannot see a primary's reads cannot be trusted about a worker's.

**It also reports FIT, which is the measure that matters.** Volume is a proxy; the question worth asking is whether what a session read *fits what it was asked to do*. *"Was the answer good"* is subjective and not auditable. *"Did a worker that published in the operator's name ever read the file that says how the operator writes"* is a fact on the transcript — and it is the failure that does **not** announce itself, because the output reads fluent and correct either way. The audit names any worker that took an outward-facing action (wrote to `03 - export/`, sent mail or a message, created a doc or deck) before reading any `declared/` file, anywhere in its transcript. Not automatically wrong — judge each — but that is the shape of work that comes back *not theirs* with nothing in it looking off.

**Propose:** nothing automatic. Report the names and counts; the operator decides whether a given worker's task genuinely needed no context. The value is that the number exists and can be watched — a floor that stops firing shows up here before it shows up as work that quietly stopped sounding like them.

**Why this bucket exists.** Context loading was narrowed from "read everything" to a floor plus a sized read, on the evidence that "read everything" was not happening. A narrowing justified by a measurement has to keep being measured, or the justification expires silently.


#### Bucket 31: Context ladder shape — has the vault outgrown its own rule? (NEW — REPORT-ONLY, never edits)

**The gap this closes is the one that produced Bucket 30.** *"Read everything"* was **correct when it was written**: a small vault's entire operator context is a few thousand tokens — less than the paragraph telling a worker to skip it. It silently stopped being correct as vaults grew past six figures of tokens, and nothing ever reported the crossing. **A constant baked into a rule about a quantity that grows works, then doesn't, and nobody is told.** That is not a bug in the old rule; it is a bug in having written a volume down at all.

**Run the shipped measurement — do not eyeball the folders:**

```bash
uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/context/context-rungs.py
```

**What it reports.** The four rungs of the ladder in this vault — both `_index.md` (rung 0) · **the floor** (rung 1: every heading in both folders *plus the newest 5 `###` entries of every observed file*, which is exactly what `hooks/context/context-floor.py` writes) · all of `declared/` (rung 2) · everything (rung 3) — in words and estimated tokens, plus the `observed/`-to-`declared/` ratio, ending in a verdict.

**Watch the floor's share, not just its size.** The floor is *bounded by design* — five entries per observed file, so it does not grow as the corpus does. That means its **share** of rung 3 falls over time, which is the ladder working. What is worth surfacing is the opposite: an observed file whose newest five entries are a large fraction of the whole floor is usually a file that needs compacting, not a floor that needs widening.

**The verdict is the point, and it flips.** When everything is only a small multiple of the floor it says **read all of it** — the cut-off is a ratio, not a size, and `hooks/context/context-rungs.py` (`CHEAP_IF_UNDER`) is its one home, so read it there rather than restating it here. The ladder is not for that vault yet. Above it, it says floor at rung 1 and climb deliberately. **Same rule, opposite advice, both correct.** An operator who is told "your whole context is 7k tokens, read it" is being told something the framework could not tell them before this existed.

**It refuses rather than under-reporting.** A missing folder exits `2` naming what it could not measure, instead of totalling the folder that *is* there — because a total built from one folder reads as *small*, and small is precisely the answer that talks a session out of loading anything.

**Propose:** nothing automatic, and specifically **do not propose restructuring `declared/`** on the strength of this. That folder is Tier 2 — the operator's own words — and it is already the more densely-headed of the two (an earlier version of the loading rule claimed the opposite, asserted rather than measured, and shipped that claim into four files and a test that enforced it). What to surface instead:

- **The ratio crossed a threshold since last run** → mention it once. A vault whose `observed/` has grown to many multiples of `declared/` is one where the floor is carrying more weight; that is information, not a problem.
- **Rung 3 is still cheap** → say so plainly. Sessions on this vault should be reading everything, and the narrowed rule is costing them context they could afford.
- **`observed/` has files with very low heading density** → those are the ones the floor's titles index poorly. That *is* actionable, and it is Claude-authored content, so it is Claude's to fix at the next `/aios:compact`.

**Why report-only, and why here rather than in a session.** The shape changes on the timescale of months, so a per-session check would be noise; housekeeping's cadence is the right one. And the ladder's consumers — `CLAUDE.md` § Identity & Greeting, the `right-context` skill, both spawn wrappers — deliberately state **no volume at all**, only ratios. This bucket is where the numbers are allowed to live, because it is the only surface that recomputes them.

#### Bucket 32: Model ladder vs Anthropic's current catalog (NEW — REPORT-ONLY, never edits)

**The gap.** The ladder in `MODEL-ROUTING.md` names one model per rung, and the same ids are literals in `hooks/pipeline/resolve-tier` and both spawn wrappers. When Anthropic ships a newer model in a family, nothing in the vault changes, so every worker keeps launching on the older one and nothing reports it. It has happened: the ladder once ran a full generation behind while every session reported success.

**Measure, in this order:**

1. Read the ladder table in `MODEL-ROUTING.md` (§ The ladder) — the model per rung.
2. Read Anthropic's current models overview (`https://platform.claude.com/docs/en/about-claude/models/overview`; WebFetch is fine, it is a public page) and take the newest model in each family the ladder uses.
3. For any family where the catalog is newer than the rung, **verify the newer id actually resolves** before reporting it, with the probe in `MODEL-ROUTING.md` § Verify an id (cost and token counts, never `modelUsage`, which echoes whatever you asked for).

**Report:** *"Rung `{rung}` runs `{id}`; Anthropic's catalog lists `{newer id}` (resolves: yes/no)."* Then one line on what to do: run `/aios:update` first, because canonical may already have moved the rung; if it is already current, the ladder is behind upstream and that is worth reporting there (the `aios-feedback` agent files it). **Never edit the ladder from here.** Its literals live in four files that a test keeps in agreement, and a rung's model is a cost decision for every operator, so it moves in a canonical PR, not in one vault. **Unreachable catalog** (offline, sandboxed) → say so in one line and skip; never report "current" for a check that did not run.

#### Bucket 33: Skill load cost — the `/skill-doctor` summary (NEW — REPORT-ONLY, never edits)

**Every skill's one-line listing goes into every turn's system prompt**, used or not. Claude Code measures this itself; read its report rather than estimating:

```bash
cd ~/aios && claude -p '/skill-doctor' --tools "" --strict-mcp-config --permission-mode default --output-format json
```

It costs nothing (a local command, no model call) and prints a table per skill (source, context cost, tokens over the last 7 days, uses, last used), then counts of skills loaded but never invoked, split by owned, **claude.ai-synced** and plugin skills, then plugins not used recently. Run it from the vault so usage reflects the sessions that matter. (On some versions the interactive form has moved into `/stats`; the headless call above still prints the report.)

**Report** the three "never invoked" counts and the stale-plugin list, and name the five most expensive never-used skills by context cost. **Propose** — the operator decides each: disabling a never-used **bundled** skill in `/skills` (it stays on disk and comes back with one click), turning off a never-used **synced** skill on claude.ai (deleting the local copy does nothing; the next sync restores it), disabling a stale plugin in `/plugin`. **Never delete a skill folder**, and never touch `skills/custom/` without the operator naming it: a skill used once a quarter is still a skill they wanted.

#### Bucket 34: claude.ai-synced skills that collide with canonical (NEW — REPORT-ONLY, never edits)

**The gap.** A skill an operator added on claude.ai syncs into every Claude Code session. When it has the same name as a skill this framework ships, both load: two descriptions compete for the same requests, and which one runs is not something either author chose.

**Measure** from the same `/skill-doctor` run as Bucket 33. Take every row whose source is `claude.ai sync`, strip any `namespace:` prefix (`anthropic-skills:google-workspace` → `google-workspace`), and compare the base name against the canonical skill folders (`skills/*/<name>/SKILL.md`) and against `agents/**/<name>.md`. Compare case-insensitively, and treat `-` and `_` as the same.

**Report** each collision with both sources, plus one line saying which has the newer description if that can be read. **Propose** keeping one: usually turn the synced copy off on claude.ai when the canonical one is the maintained version, or move the operator's own version into `skills/custom/<name>/` when it holds their changes (custom overrides bundled, by design). **Zero collisions** → say *"{N} synced skills, 0 collisions"* so a clean result is distinguishable from a check that did not run.

#### Bucket 35: Discardable views — explainers and quarter notes (NEW — propose-only)

**Explainers are views, not records.** Each carries `<meta name="aios-discardable" content="true">` and an `aios-explainer-source` meta naming what it explains. **Scan** `vault/03 - export/**/*.html` for the discardable meta. **Propose deleting** each one older than 30 days (by the date in its filename, else git's last commit), listing its path and source; the source stays canonical and the explainer can be rebuilt with `/agent explainer <source>`. **Never** touch an HTML file without the meta, and keep any the operator has linked from a note (grep for its filename first). **Zero found** → say *"0 discardable explainers"*, so a clean result reads differently from a check that did not run.

**Quarter notes stay derived.** A `01 - calendar/*/{YYYY}-Q{N}-plan.md` (the `okr-coach` agent's one file per quarter) holds objectives and key results, never tasks. **Flag** any `- [ ]` in one: work belongs in project notes and the daily note, and a quarter note that grows checkboxes has become a second planning system. Propose moving each item to its project note.

#### Bucket 36: Session transcripts — keep the sessions, archive the throwaways (NEW — propose-only)

Claude Code deletes transcripts older than `cleanupPeriodDays` (default **30**) at every session start, silently, so a named session you meant to reopen with resume, or an arc you meant to learn from, is gone a month later. Setup and `/aios:update` set a long retention when the settings have none (`hooks/install/install-settings.py`, item R). Long retention keeps the throwaways too, and this bucket is where they leave on purpose.

**Run** `python3 ~/aios/hooks/security/transcript-inventory.py` (Windows: the interpreter SETUP §10's probe picks). It reads every transcript's own records and sorts them: **named** (an `agent-name` record: spawned workers, primaries, resumed sessions), **unnamed** interactive sessions, **headless** (`claude -p` and the SDK: routines, probes, test harnesses) and **temp-run** (started in a temp folder). It prints counts and sizes, the retention in force, and the **throwaway candidates**: headless and temp-folder runs older than 14 days. Named and unnamed sessions are counted, never proposed.

**Propose** archiving the candidates as one item, with the count and the size. **Only on the operator's yes**, run `python3 ~/aios/hooks/security/transcript-inventory.py --archive`: it writes them to `~/claude-archive/transcripts-<date>.tar.gz`, checks every file is in the archive at its full size, and only then deletes them. A file it cannot verify is kept, and a failed archive deletes nothing. **If retention is still Claude Code's 30 days**, say so in one line and offer `python3 ~/aios/hooks/install/install-settings.py`, which shows the change before making it. **Zero candidates** → say *"0 throwaway transcripts"*.

#### Bucket 37: Agent files vs documents — one rule for every surface (NEW — propose-only)

A file under `agents/` is an **agent** when its frontmatter `tags` include `agent` and its file name does not start with `_`. The AIOS App, Glass, the team composer and the team plan all list agents by that rule, so an agent written by hand without the tag is missing from every one of them, with no error (#418).

**Run** `python3 ~/aios/hooks/agents/list-agents.py --unclear` (Windows: the interpreter SETUP §10's probe picks). Each line is a file and what to do about it. **Propose**, per file: for one meant to be an agent, add `agent` to its `tags` (and a `description` if it has none); for a venture's reference documents (laws, glossaries, examples, templates), move them under a `reference/` subfolder, or add `agent: false` to a single one; for a file that carries the tag and is also marked as a document, remove whichever is wrong. A company-synced folder (`agents/<company>/` with a sync marker) is fixed in its source repo, never in the vault: say so and propose nothing there. Nothing changes without the operator's yes.

### Phase 2 — Present the packet

Categorize all findings into one review table:

```
## Housekeeping — {date}

### Summary
- Link repairs: {N} auto-applied, {M} proposals
- Index refresh: {N} updates
- Project merges: {N} proposals
- Project archival: {N} proposals
- Carry cleanup: {N} proposals
- Task dedup: {N} proposals
- Table trim: {N} proposals
- INTENT.md drift: {N} proposals
- Antifragile cleanup: {N} proposals (structural)
- Permissions audit: {N} proposals
- Plugin cache verify: {N} auto-applied, {M} proposals
- Antifragile compact: {N} proposals (promotions + obsolete-marks)
- USER.md drift: {N} proposals
- Missed reports: {N} proposals
- Radar health audit: {N} proposals
- CLAUDE.md + USER.md health check: {N} proposals
- Upstream source freshness: {N} sources behind, {M} sources current
- Skill registration verify: {N} auto-registered, {M} proposals (collisions/dangling)
- File placement drift + structure grammar: {N} proposals
- Agent-output gate health: {N} samples checked, {M} hollow gates / stale permission audits
- Truth-surface drift: {N} lagging notes, {M} roadmap flags
- Model ladder vs catalog: {N} rungs behind (verified ids), or "catalog unreachable"
- Skill load cost: {N} never-invoked (owned / synced / plugin), {M} stale plugins
- Synced-skill collisions: {N} synced skills, {M} collisions
- Discardable views: {N} explainers past 30 days, {M} checkboxes in quarter notes
- Session transcripts: {N} throwaway candidates ({size}), retention {days} days
- Agent files vs documents: {N} unclear files ({M} in synced company folders)

### 🟢 Auto-applied (no approval needed)
{Low-stakes mechanical fixes — link adds where unambiguous, snapshot timestamp updates, obvious [x] marks}

### 🟡 Proposals — approve per bucket or per item

#### Bucket N: {bucket name}
| # | Proposal | Why | Target | Action |
|---|----------|-----|--------|--------|
| 1 | {specific proposal} | {evidence} | [[file/project]] | [ ] approve |
| 2 | ... | ... | ... | [ ] approve |
```

### Phase 3 — Wait for approval

The user can respond three ways:

- **"approve all"** — apply every proposal
- **"approve buckets 1, 2, 5"** — apply those buckets only
- **"approve 1.1, 2.3, 5.4"** — apply individual items
- **"skip"** — apply nothing, just keep the log

Do not apply anything until the user gives explicit approval. The default is to wait.

### Phase 4 — Apply + log

For each approved proposal:

1. Execute the change (update frontmatter, move content, edit table, mark [x], etc.)
2. Commit the exact change that was made — don't expand scope.

Write a log to `00 - notes/logs/command-logs/housekeeping-{YYYY-MM-DD}.md` with:

```
# Housekeeping — {date}

## Summary
- {N} proposals across {M} buckets
- {N} auto-applied
- {N} approved + applied
- {N} declined / deferred

## Applied
{Per-bucket list of what actually happened — each entry includes the target, the change, the reason}

## Declined
- {proposal} — {file path} (file dated {YYYY-MM-DD}): {one-line reason}

## Deferred
{Proposals the user skipped — valuable to keep as a record of "we considered this and decided not to"}

## Next candidates
{If any buckets surfaced items that need more data before they can be proposed next time — e.g., "X project needs 7 more days of dormancy before archival would be safe"}
```

Commit and push:

```bash
~/aios/hooks/vault/aios-commit -C ~/aios -m "Housekeeping {date}" -- "vault/00 - notes/logs/command-logs/housekeeping-{YYYY-MM-DD}.md" {every path an applied proposal changed}
```

Name the paths: the log, plus each file this run's applied proposals touched. Not `--vault`, which commits every changed file in the vault, including other sessions' unfinished work, under "Housekeeping". That is the scope expansion step 2 above rules out.

## Rules

- **Propose, don't decide.** Except for trivially-safe fixes (unambiguous link adds, snapshot timestamp updates, obvious [x] sync), everything waits for approval.
- **Bucket 5 is the most sensitive.** A carry ×10+ that gets dropped is the user's time reclaimed — but also, rarely, a signal of real-but-hard work. Err on the side of "park explicitly" (preserved in Ideas) rather than "delete." Recoverable matters.
- **Bucket 3 + 4 (merges + archival) require user judgment.** Show evidence, don't argue — let the user decide.
- **Never skip the log.** Even if the user approves zero proposals, write the log with what was proposed and what was declined. That's the audit trail for "we considered X, decided not Y."
- **Use [[wiki-links]]** for all project names, context files, and ventures.
- **Run safely anytime.** The proposal-first design means no accidental destruction.
- Commit and push at the end: `Housekeeping {date}` in the commit message.

## Suggested cadence (from `/today` Command Discovery Engine)

| Trigger | Suggest `/housekeeping` |
|---|---|
| **15th of month** (default day-based rhythm) | "Mid-month. Time to tidy the vault." |
| **Parking-lot count > 15 carried items** | "{N} open carries. The vault is heavy." |
| **Active project count > 12** | "{N} active projects. Worth a merge/archive pass?" |
| **3+ project snapshots stale >14 days** | "3 snapshots haven't been touched in 2 weeks." |
| **`/close-day` project-hygiene fired 3+ times in a week** | "Project notes trending long. Housekeeping?" |

These are suggestions, not enforcement — the user decides when the vault feels ready.
