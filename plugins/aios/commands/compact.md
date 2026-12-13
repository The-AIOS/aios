---
tags:
  - aios
  - command
  - monthly
description: Compact the logs of the month two back — digest + zip snapshots and role logs
allowed-tools: mcp__obsidian__*, Bash(cd ~/aios && git:*), Bash(zip:*), Bash(rm:*), Bash(ls:*), Bash(mkdir:*), Read
argument-hint: "[YYYY-MM] (optional — defaults to the month two back, the newest one allowed)"
---

# /compact — Monthly Log Compaction

You are compacting a past month's log files, by default the month two back, to keep the vault clean over time.

## When to use

First of the month, to digest + archive the snapshots and role logs of the month two back: on 1 April, February's. The previous month stays as it is for one more month. Frees up working memory while preserving the historical layer.


## How it works

Individual snapshot and role-log files accumulate daily. This command:
1. Creates a **human-readable digest** (`.md`) summarizing the month's changes
2. **Zips** the individual files into an archive
3. **Removes** the individual files, keeping only the digest + zip

## Steps

> **Before executing:** Read `USER.md` → `## Command personalizations` → `### /compact` for any user overrides. Apply them to the steps below.

1. **Determine target month**: If an argument is provided (e.g. `2026-02`), use that. Otherwise, default to the month two back (any day in April: February), the newest month step 2 allows (#477).
2. **Check eligibility**: Only compact a month two or more months back. Never compact the current month or previous month (they're the rolling window for `/trace` and `/drift`).
3. **Compact observed snapshots**:
   a. List all files in `00 - notes/logs/observed-snapshots/{target-month}/`
   b. If no files exist, skip this section
   c. Read each snapshot file — extract the key changes (what was updated, what patterns emerged, what shifted)
   d. Write `00 - notes/logs/observed-snapshots/{target-month}/{target-month}-observed-digest.md` with:
      ```
      ---
      tags:
        - log
        - digest
        - observed
      created: "{today}"
      period: "{target-month}"
      type: monthly-digest
      ---
      # Observed Context Digest — {target-month}

      > Compacted from {N} snapshot files on {today}.

      ## Summary of changes

      {For each observed file that had snapshots this month, summarize the arc:}

      ### profile.md
      - {Key changes this month}

      ### patterns.md
      - {New patterns identified, patterns refined}

      ### growth.md
      - {Growth moments, avoidance patterns noted}

      {etc. for each file that had changes}

      ## Timeline
      {Chronological list of snapshot dates and what changed}
      - {YYYY-MM-DD}: {which files were snapshotted, brief note}
      ```
   e. Zip all individual snapshot files (NOT the digest): `cd vault/00\ -\ notes/logs/observed-snapshots/{target-month} && zip {target-month}-snapshots.zip *.md -x '*-digest.md' && rm` the individual files (keep digest + zip)

3.5. **Bound `antifragile.md` (size-gated — this check runs EVERY invocation, independent of the target month).**
   `antifragile.md` is the one observed file that grows unbounded (the "never delete, supersede" rule) AND is read at *every* session start — so it gets a standing size bound. Unlike the log compaction above, this operates on the **live current file** and is gated by **size, not age**.
   a. Measure `vault/00 - notes/context/observed/antifragile.md` — **and measure the quantity that actually reaches a session, which is no longer the file.** `antifragile.md` is a **rule library**: the context floor emits its meta-pattern index and every entry title, and **none of its bodies**. So the per-session cost is **index + titles**, scaling with entry *count* and *title length* — not with file size and not with how verbose the bodies are. Verified on a live vault with a control: every one of the file's entry titles appeared in the floor and **zero** of its newest bodies did, while the newest bodies of the accumulating observed files all did.
      - **Session bound (the one that matters): ≤ ~120 entries**, and keep titles short — that is what the index carries. Entries: the **structural probe** below, never a bare heading count.
      - **File bound: ≤ ~250k bytes**, a disk-and-diff guard rather than a context one. A file over it is unwieldy to edit, review and snapshot; it is not, by itself, costing sessions anything.
      - Within both → skip. **Do not simply raise a number when one trips** — ask first which quantity it measures, because that is the defect this gate already had once: it bounded ~45k tokens of file on the premise that the file is "read every session", and that premise expired when the floor started emitting rule libraries as index-plus-titles. Measured then: ~180 KB on disk, ~7% of it reaching a session.

      ```bash
      # entry probe — count, highest and duplicate numbers in one pass; entries live OUTSIDE the meta-pattern index
      A="${A:-vault/00 - notes/context/observed/antifragile.md}"
      body(){ awk '/^## Meta-patterns/{s=1;next} /^## /{s=0} !s' "$A"; }
      n=$(body | grep -c '^### [0-9]\{1,\}\. ')
      hi=$(body | grep -o '^### [0-9]\{1,\}\.' | tr -dc '0-9\n' | sort -n | tail -1)
      dup=$(body | grep -o '^### [0-9]\{1,\}\.' | sort | uniq -d | wc -l | tr -d ' ')
      echo "entries=$n highest=$hi duplicated=$dup"
      ```

      **The invariant: `duplicated == 0` — and `entries ≤ highest`.** A **gap** (`entries < highest`) is legal and expected: removal leaves one, and the rules below call that correct because entry numbers are identity. A **duplicate** is not — any `duplicated > 0` means structural damage, most likely a stale copy of the file glued in by a bad edit (the silent-duplication class) — the pass MUST stop and diff the copies before compacting, because tombstoning against a doubled file can destroy the one copy carrying the newest content. _(Why the old quick-read is retired: a bare `grep -c '^### [0-9]'` counts a numbered meta-pattern index and date-prefixed headings as entries — a real vault measured **207** against **107 distinct** while carrying a complete duplicate of itself, and the inflated count **concealed** exactly the damage a measurement exists to expose.)_

      **Also measure the meta-pattern index separately and REPORT it.** (`## Meta-patterns` → the next `## ` heading; same `wc -c` ÷ 3.7 — the boundary is the section, never a heading shape, because the index may be numbered or lettered, and it is the same boundary the context floor uses.) **For a rule library the floor emits that whole section plus every entry title, and no entry bodies** — so the index is paid on every session start, which makes its size worth surfacing even though the bounds above gate on entries and bytes. It tells you **which lever to reach for** — index large relative to the file → TIER 0 (relocate); file large with a small index → TIER 1/2/3 (condense). Reported, not enforced. _(Raised 2026-08-18 by an operator who measured 64.7k whole-file against a 4.86k index: the whole-file gate fired, the pass reclaimed ~11% because those entries were already condensed, and the index — the part a vault actually pays on every read — had no bound anywhere.)_
   b. If over: **snapshot first** — `~/aios/hooks/vault/aios-snapshot "vault/00 - notes/context/observed/antifragile.md"`, never a hand-rolled `cp` (CLAUDE.md § Session End: the destination is keyed by day and filename with no writer in it, so two passes archiving the same file the same day collide and `cp` reports success). The snapshot IS the archive — no separate `-archive.md` file; `/trace` reads snapshots + git history.
   c. Then compact the LIVE file in **three tiers** — never silent-delete on inference:
      - **TIER 0 — RELOCATE, and try this BEFORE condensing (added 2026-08-11):** a long argument living inside the meta-pattern index is paid in full every time the index is read, while the same prose in its own numbered entry is paid only when something points at it. **This was once hedged and the hedge is now obsolete, in the lever's favour.** It used to read *"under canonical's § Session Start — which reads every observed file in full — the index is not privileged"*; canonical no longer reads observed files in full, and for a rule library the floor emits **the index and the titles and nothing else**. So relocating prose out of the index is not merely shrinking the part most likely to be re-read — it is shrinking **the only part that is read at all**, which makes this an unconditional per-session saving. The lever is right either way; the justification had assumed a reading model canonical does not ship. Moving one such block out and leaving a two-line pointer measured **~1,570 tokens reclaimed in a single edit** — against **12.6% for condensing 24 of 50 entries**, because mature entries are dense rather than padded. Relocation is the lever that pays; condensation is largely spent after its first pass. ⚠️ **If the relocated block contains a live open decision, the pointer must carry that decision verbatim** — otherwise you have moved a decision into a file nobody opens, which is worse than the tokens you saved. _(Measured and reported by an operator, 2026-08-08, from a real compaction pass.)_
      - **TIER 1 — AUTO-tombstone (safe, mechanical):** entries **explicitly marked** graduated/merged/superseded (carrying `→ Graduated to CLAUDE.md`, `→ Merged into #N`, or `superseded by #N`). The file itself declares these redundant. **Tombstone, don't delete** — collapse the body but keep the number, title, marker and Category tag, so the meta-pattern index and every external `#N` reference still resolve. **Entry numbers are identity — never renumber.**
      - **TIER 2 — CONDENSE (an editorial lever, NOT a session-cost lever):** **it frees roughly zero per-session tokens**, because bodies are not what a session loads (see 3.5a). Measured: condensing the four largest entries of a live file freed ~2% of the file and nothing a session pays for. Condense for readability and for the disk bound — never as the way to reduce what the file costs a session; reach for TIER 0 and the entry count for that. rewrite verbose entries into tight **what-broke / why / fix** triplets (~6-9 lines). Preserve verbatim: every entry number, all exact commands, flags, paths, hashes, and cross-references (`#N`, `[[wikilinks]]`, meta-pattern letters). Once entries are already terse, removal frees almost nothing either. Condensing is an editorial pass, not a deletion, so the wisdom survives at a fraction of the cost.
      - **TIER 3 — SURFACE for confirmation (judgment — never auto):** entries that *look* stale (resolved/shipped, old, low-recurrence) but carry **no explicit marker**. List them with the reason and **ask the operator to confirm** before removing each. NEVER auto-delete an unmarked entry on inference — a wrong cut loses real wisdom, and on a teammate's vault Claude can't see what's still load-bearing for them.
      - **Keep** the meta-pattern index in full, every **active/recent** lesson (last ~90 days or still-recurring), and any entry the operator didn't confirm.
      - **Before writing, verify:** entry-number set unchanged, meta-pattern index intact, no dangling `#N`, and a grep for the load-bearing commands/hashes still hits. Cheap, and it's what makes the pass reversible-in-practice as well as in-git.
   d. Report: entries tombstoned (with their marker), entries condensed, entries surfaced-for-confirmation (+ operator's decision), entries kept, before/after size in BOTH tokens and entries. Every change is reversible — the 3.5b snapshot + git preserve the full pre-compaction file.

4. **Compact role logs**:
   a. List all files in `00 - notes/logs/role-logs/{target-month}/`
   b. If no files exist, skip this section
   c. Read each role log — group activities by pillar
   d. Write `00 - notes/logs/role-logs/{target-month}/{target-month}-role-digest.md` with:
      ```
      ---
      tags:
        - log
        - digest
        - role
      created: "{today}"
      period: "{target-month}"
      type: monthly-digest
      ---
      # Role Activity Digest — {target-month}

      > Compacted from {N} role log files on {today}.

      ## By pillar

      ### {Pillar 1}
      - {Summarized contributions this month}

      ### {Pillar 2}
      - {Summarized contributions this month}

      {etc.}

      ## Other work
      - {Non-pillar activities worth noting}
      ```
   e. Zip individual role log files: `zip {target-month}-role-logs.zip *.md -x '*-digest.md'` then remove the originals

5. **Report**: Show what was compacted:
   - Observed snapshots: {N} files → digest + zip
   - Role logs: {N} files → digest + zip
   - Space saved estimate

6. **Commit and push** the paths this command wrote or removed, never a vault-wide sweep (#343): `cd ~/aios && ~/aios/hooks/vault/aios-commit -m "Compact {target-month} logs" -- "vault/…" …`, naming, quoted, only what this run touched: `"vault/00 - notes/logs/observed-snapshots/{target-month}"` if step 3 compacted it, `"vault/00 - notes/logs/role-logs/{target-month}"` if step 4 did, and, if step 3.5 changed `antifragile.md`, `"vault/00 - notes/context/observed/antifragile.md"` plus the snapshot `aios-snapshot` printed (it lands in the **current** month's snapshot folder). Name no folder a skipped step never created: one path that does not exist stops the whole commit.

## End state

After compaction, an older month folder looks like:
```
logs/observed-snapshots/2026-01/
├── 2026-01-observed-digest.md    ← readable summary
└── 2026-01-snapshots.zip         ← raw files preserved

logs/role-logs/2026-01/
├── 2026-01-role-digest.md
└── 2026-01-role-logs.zip
```

## Output

- Digests at `vault/00 - notes/logs/observed-snapshots/{YYYY-MM}/{YYYY-MM}-observed-digest.md` and `vault/00 - notes/logs/role-logs/{YYYY-MM}/{YYYY-MM}-role-digest.md`
- Original files zipped beside each digest, in the same folder
- Cleared `observed-snapshots/{YYYY-MM}/` + `role-logs/{YYYY-MM}/` (only after successful zip + digest write)
- Close-session: "Compacted {month}: {N} snapshots archived, {N} role logs digested, working memory freed."

## Rules

- **Never compact current or previous month** — those files are the rolling window for `/trace` and `/drift`
- **Always create the digest BEFORE zipping** — the digest is the human-readable record
- **Always zip BEFORE deleting** — never delete without archiving
- **Digest quality matters** — don't just list files. Summarize the arc: what changed, what patterns emerged, what growth happened
- **If a month has < 3 files**, skip compaction — not worth it yet
- **Antifragile (Step 3.5) is size-gated, not month-gated** — it runs every invocation and operates on the LIVE `antifragile.md` (the only compaction touching a current file, not a dated log). Always snapshot before compacting it; **"never delete" → "never delete without a snapshot."** Keep the meta-pattern index + active recent lessons. **Tombstone only entries the file explicitly marks** (graduated/merged/superseded), **condense verbose entries** for readability and the disk bound (not for session cost — bodies are not loaded), and **surface unmarked stale candidates for the operator to confirm** — never auto-delete on inference (a wrong cut loses real wisdom, and Claude can't see what's load-bearing on a teammate's vault).
- **Entry numbers are identity — never renumber.** They're cited from USER.md, other commands, project notes and daily notes; removal leaves a gap (correct), renumbering silently breaks every external pointer.
- If the digest or zip already exists for the target month, warn and skip (don't double-compact)
- Use [[wiki-links]] for all project names, context files, and ventures mentioned.
