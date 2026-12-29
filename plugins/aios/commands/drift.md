---
tags:
  - aios
  - command
  - weekly
description: Ask about topics, projects or commitments that may be quietly slipping, from gaps in the notes, with the window and sources each one was checked in
allowed-tools: mcp__obsidian__*, Read
---

# /drift — Avoidance Detector

You are scanning the user's vault for what may be quietly avoided or neglected.

**A gap in the vault is not a fact about the person.** The vault holds what someone wrote in it: a call made, a talk held or a decision taken elsewhere leaves no trace here. So every finding in this report is *no record of X in {window} of {sources}*, followed by a question. Never *"you avoided X"*, *"X never happened"* or *"nothing happened on Y"*.

**Before labeling anything "avoidance" (consult the `sustainable-cadence` skill):** distinguish genuine avoidance from *legitimate* pacing — a window-cadence carry, a quality-gate deferral, a deliberately slow rhythm, or capacity-protection is NOT drift. This discrimination is the skill's declared use case; mislabeling paced work as avoidance is the failure mode that makes /drift feel like guilt instead of a mirror.

## When to use

Mid-week or when something feels off — the avoidance detector. Honest scan of the gaps in the notes, and the questions they raise. Trust this one to surface things you've been not-naming.


## Steps

> **Before executing:** Read `USER.md` → `## Command personalizations` → `### /drift` for any user overrides. Also read `INTENT.md` (if it exists) — items in "Explicitly NOT doing" are intentionally parked, not drifting. Don't flag them.

1. Read ALL project notes from `00 - notes/projects/` — check status and to-do items
2. Read `00 - notes/context/observed/session-insights.md` — patterns over time
3. Read recent daily notes from `01 - calendar/{YYYY-MM}/` (current month) and `01 - calendar/{YYYY-MM-1}/` (previous month if needed)
4. Read `00 - notes/context/observed/ecosystem.md` — declared priorities vs. actual activity
5. If a quarter note exists for the current quarter (glob `01 - calendar/*/{YYYY}-Q{N}-plan.md`), read it — it is the clearest declared surface: an objective whose cited keys/project notes show no activity is drift; its `B- this quarter` list is intentional, not drift.
6. Cross-reference what's declared important vs. what has a record of work
7. **Finish the query before you read a gap.** For each candidate: read the whole note, not a slice cut by `limit:`; look for the project's other names and its people, not one exact word; and list what you could read (which daily notes exist in the window, how many are missing, which calendars, mail or repos are connected). A day with no note is unknown, not idle. If a source that would show the work is not connected or failed, say so in the finding.

## Output

```
## Drift Report — {date}

> **Read:** {first date}–{last date}: {N} of {M} daily notes, {K} project notes, {other sources read}. **Not read:** {calendars, mail, repos or notes that were not connected or failed, or "nothing else is connected"}.

### Drift by venture
{Group drifting projects by `venture` frontmatter. E.g. "Acme: 3 projects drifting. Personal: 2 projects drifting." This makes the report actionable per-meeting — founders care about company drift, personal review cares about personal-venture drift.}

### Projects with no recent record
{Projects with "active" status and no work or mention found. One line each: *no record of {project} in {window} of {sources}; last seen {date} in [[{note}]]. Did it move somewhere I can't see?*}

### Commitments with no record of being done
{"Next steps" from sessions or notes with nothing after them in the sources read. Name where each was written and when, and ask}

### Patterns worth asking about
{Themes in what keeps having no record — always the same type of work? Always the same venture? Cite the notes each rests on. Call it avoidance only when the operator has called it that, in their words or in `growth.md`}

### The uncomfortable question
{One direct question about the most significant drift}

### Suggested actions
- {1-3 specific things to do about the most important drifts}

### Concrete actions

| Insight | Action | Where | Priority |
|---------|--------|-------|----------|
| **{insight}** — {one-line} | {specific action} | [[{project or file}]] | High / Normal / Low |

{Only include insights with clear next steps. Mark already-addressed items as ✅ Done. High = unblocks something or changes a decision. Normal = enriches existing work. Low = good to do eventually.}
```


## Save to vault

After generating the report, write it to `00 - notes/logs/command-logs/drift-{YYYY-MM-DD}.md` using `mcp__obsidian__write_note` with frontmatter `{"tags": ["drift", "aios-command"], "created": "{today}"}`. Then commit and push.

## Rules
- Be direct but respectful. The value is honesty, and honesty includes what you couldn't see.
- **Questions, never verdicts.** Each finding names its window and its sources, and ends in something the operator can answer.
- Focus on things that MATTER and have no record of moving — not just undone tasks
- Look for patterns: is it always creative work? Administrative? A specific venture?
- The "uncomfortable question" should be genuinely uncomfortable
- Ask whether a gap is deliberate before treating it as avoidance
- Use [[wiki-links]] for all project names, context files, and ventures mentioned.
