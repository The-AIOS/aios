# Why these rules

> The stories and measurements behind [`CLAUDE.md`](../CLAUDE.md). That file is loaded by every session, so it keeps each rule with its reason in one line; this page keeps what happened to earn it. **Read the matching section here before you change, shorten or drop a rule.** Nothing on this page is a rule of its own: where the two seem to differ, `CLAUDE.md` wins.

The sections carry the same names as in `CLAUDE.md`. A section that isn't here had no story to move.

## Identity & Greeting

**Why the first thing a session does is load context.** It is the only moment when what the operator and Claude built together either reaches this session or doesn't. Every `/close-session` and `/close-day` writes into `observed/`; a session that starts without reading it gets none of that, and its output looks just as fluent. That is why the measure is whether what was read fits the task: you can check that, and you can't check "was the answer good" in the same way.

**Why through `uv`, and never `python3`.** On Windows, `python3` is an alias for the Microsoft Store: it prints an installer notice and runs nothing. The floor would print nothing, which looks the same as a floor that ran. `/today` already used `uv`, so it wasn't a new dependency.

**Why the cache has its own folder.** A sandboxed shell may write only to the vault and `$TMPDIR`, while `uv` insists on `~/.cache/uv`, so it stops before running anything and the floor is silent again. `$TMPDIR` looked like the answer and wasn't: macOS deletes files there after about three unread days but keeps the folders, so `uv` trusts a half-deleted cache and fails without a word. Measured once: 249 of 312 cached packages were broken. `.aios-run/` is writable from the sandbox and ignored by git.

**Why the cache is a flag.** `uv` also takes its cache from `UV_CACHE_DIR`, set in front of the command. But Claude Code asks for approval of any command that starts with an assignment, even inside the sandbox. The same command with `--cache-dir` runs with no question.

**Why the floor reads the newest entries by date.** `declared/` is rewritten in place, so it has no newest end; `observed/` accumulates, so it does. Measured over nine observed files, the last entry in the file was the newest in only 5 of the 8 that carry dates. Taking the end of the file hands a session entries that are weeks old and calls them recent. Five entries per file is also a bound that never goes stale: at ten times the entries it reads the same amount, and the headings still list all of them.

**Why a rule library is read by its index.** `antifragile.md` opens by saying to read its index first. An entry from four months ago binds as hard as one from this week, so "newest" is the wrong way to choose. The floor recognises such a file by the shape of its heading, never by its name.

**Why folders are globbed and never listed.** The framework ships five declared files and nine observed ones, and operators rename them, add their own and write them in their own language. A floor that named four observed files missed 103 entry titles on one live vault and found none on a vault whose files had been renamed. A floor that finds nothing looks like one that ran.

**Why `INTENT.md` is in the floor.** It says what a session may *do*, not what it should sound like. The mechanical worker is the one with the least context and the one most likely to commit, push, send or delete.

**Why "will a human read this as theirs" is the question for `declared/`.** Workers asked for a Slack message, a release note and a repo description opened `declared/` once in three, though all three texts would be read as the operator's. The usual misreading is "was I asked to imitate them". If you skip `observed/`, the work is visibly missing something. If you skip `declared/`, it comes back fluent, correct and not theirs, and nothing looks wrong.

**Why reading everything isn't the best option.** A worker sent to read it all for a two-sentence task spent 38 tool calls and never wrote the two sentences. It is right when the whole context is cheaper than deciding what to skip, or when the context is the thing being worked on.

**Why no size is written into the rule.** A constant in a rule about something that grows works, then stops working, and nobody is told. Sizes are worked out when asked for (`hooks/context/context-rungs.py`). And the decision never depends on which session is running, because that would leave every spawned worker with less for good, including the ones whose job is to sound like the operator.

## Spawning Sessions

**Why agents never call `spawn`.** In auto mode, the permission check reads it as launching an autonomous agent and denies it with a red dot and no prompt. The path it would fall back to types keystrokes, and those leak. Leaving the sandbox doesn't help, because the check is what stops it, not the sandbox. How you can tell it went wrong: *"tool use was rejected"*, or a `spawn` that opens no terminal.

**Why the inbox folder proves nothing.** It stays forever once created. Someone who closed the App still has the folder and nothing to read it, so a request sits there unclaimed: not a dead letter, just waiting. Nothing says so at the time; `/today` and `/close-day` list it once it is five minutes old. A surface's own file can outlive it as well: one was found three weeks dead beside a live one. Hence the check on the process id.

**Why a `spawn` names its surface.** A `send` or a `kill` that reaches the wrong surface corrects itself, because the session exists somewhere. A `spawn` can't: nothing exists yet, and it opens wherever the race ends.

**Why `resume` reads transcripts.** The session registry lists only what is running, so a closed session is never in it. "Not in the registry" must not be read as "never existed". A session that renamed itself answers to its last name.

**Why `"fallback":"spawn"` has to be asked for.** Without it, a name with no transcript would silently open a stranger in place of the session you wanted back. An unknown verb is refused for the same reason: a mistyped `"resmue"` would have done exactly that.

**Why a tab title or `pgrep` is no way to find a session.** A resumed session keeps its old title and looks dead.

**Why long prompts go through a file.** The ceiling differs between surfaces, and every one of them cuts silently.

**Why the brief names the destination.** A worker can't see the vault's conventions. Without a destination, its work ends up in its own folder or an invented one.

**Why a worker is always a Claude model.** `spawn` passes the model straight to the `claude` binary. A proxy that makes Claude Code believe it is talking to Anthropic puts third-party code in the path of every session that holds mail, files, chat and a private vault. Calling another model as a tool gives you its text and nothing else, which is also what an independent judge needs: a model can't mark down a bias it shares.

**Why `--profile` is about reach and not tokens.** A profile saves 2–4k tokens of a start of about 50k, because tool definitions load only when needed. The cost worth knowing is a different one: a server that disconnects in mid-session invalidates the whole cached prompt, and rebuilding it is paid in full.

**Why a headless run is contained by `--tools`.** `--allowedTools` adds to every allow rule in the settings that load, and each *"always allow"* clicked in daily use is one. A run meant to be granted nothing inherited broad `Read` and `Bash`. `--setting-sources` drops the local layer. Asking the agent what it can do proves nothing: it describes its schema, not its permissions.

**Why `spawn-kill` closes the whole group.** The session runs inside a loop that starts it again, so killing only claude brings it back, and closing the window leaves it running with no window. `spawn-kill` stops the loop, claude and its children, waits 5 seconds, and forces what is left.

## Context Hierarchy

**Why the vault wins over memory.** A fact kept in two places drifts, and the copy in memory is the one a session sees first. Memory is always loaded but has a limit; observed context is loaded per session but has none. So facts belong in the vault, where they are kept true, and memory keeps only how to work with it.

**Why memory is channelled before it is compacted.** Compacting alone drops entries. Past the ceiling the index loads in part and the model stops recalling whatever fell off the end, with no error. Moving each fact to its home first means nothing lasting is lost.

## Growth Mindset

**Why nobody is asked for their purpose.** Asked directly, people answer a different question: *what would a purposeful person say?* And a compass drawn from one project only names that project, which is a goal. Everything else the framework tracks completes; this is the one thing that must not, or it stops answering *what did it mean*.

## Session End

**Why there is a snapshot tool.** The archive's name is made of the day and the file, with no writer in it. Two sessions archiving the same file on the same day land on one name; `cp` exits 0 and one archive is gone. The tool compares with every copy of that day and takes the next letter under a lock (`tests/aios-snapshot.test.sh` reproduces the race).

**Why `updated:` is stamped in the same edit.** The staleness alarm reads only that field. A body edited without the stamp makes it warn about a fresh file, and it can stay silent about one that really is stale.

**Why sessions name their paths (#343).** `--vault` commits every changed vault file, so one session's message ended up on another session's unfinished work.

## Observed Context Rules

**Why the buffer has two classes.** With one rule for both, findings about the system waited for a second sighting. But a second sighting of a defect only shows that its fix never landed, so the better the system got at fixing itself, the more its findings were seen once and could never leave. Raising the cap never helped, because more sessions a day bring more findings and the rule for leaving stays the same.

**Why an entry has to name its mechanism.** An entry that changes nothing works only when someone reads it and remembers. Without the clause you can't tell a class that is already caught from one whose fix nobody wrote. It isn't a license to invent checks: the ones worth having came from incidents.

**Why condensing `antifragile.md`'s bodies saves nothing.** The floor carries its index and titles, not its bodies. On one live vault the file was about 180 KB and about 7% of it reached a session; condensing the four largest entries freed about 2% of the file and nearly nothing per session. The bound is kept in `/aios:compact` alone, because a stale copy in a file that every session loads would outrank the real one.

**Why restated files have no clock.** A specification that hasn't changed is the system working. On a clock, it raises an alarm every month exactly when things are stable, and people learn to ignore alarms. It is declared and never inferred, because a guess that silences a warning is one nobody can audit.

**Why a session's own page asks about the line and not about the session.** Nearly every primary session reads mail, chats or web pages. A question for each of those would come almost every time, and people stop reading a question they always get. The page is the session's own, so its own days need no permission. What someone else wrote does, because the page is read at every start and one planted sentence would come back every day.

**Why a map is redrawn.** `ecosystem.md` holds relationships. Adding one fact at a time never revises the ones already there, and a map that is slowly going wrong looks fine until someone relies on it. That is also why its threshold is shorter.

## Vault Map

**Why placement follows the question you'll ask later.** Notes from a conference carry a date, so they look like a log. Nobody will ever look for them by date; they will ask what was learned.

**Why the line-count thresholds live in one place.** A number repeated in a file that every session loads outranks the real one as soon as either changes.

**Why append-only logs are exempt.** Their length is the file doing its job. Flagging one every day teaches people to ignore the check.

## MCP Policy

**Why bundled servers come first.** A connector hosted by claude.ai is tied to the account that is signed in. Changing accounts, for rate limits or between work and personal, breaks it in mid-session. A bundled one signs in on its own and moves with the vault.

## Git & Commit Conventions

**Why never `git add -A`.** The operator writes in Obsidian while sessions and routines write too. Adding everything puts one writer's name on another's work.

**Why framework docs are written for a stranger.** The framework is written from inside a live vault, so references that make sense only there slip in by reflex. Each one shows something about one person and gives everybody else a pointer to nothing; a wiki-link also plants a dead link in their graph.

## Proactive Execution

**Why there are three bounds.** A draft nobody needed costs a glance. An action nobody wanted costs a retraction. And a session that knows nothing about the operator isn't anticipating, it is guessing.

**Why an arc keeps its checklist in a file.** The long session is the one that gets compacted, and compaction drops exactly that list.

## Live daily-note ledger

**Why the agents' section has two exact forms.** The surfaces read each bullet and bind it to something they can launch. A bullet that isn't a task becomes a button that shouldn't exist, and people notice. The other failure is silent: a real task with no target that can be bound is skipped, the count is one lower, and nothing says so. A note can list four tasks beside a badge of 0 with every line reading perfectly well. The most common cause was `spawn ingest` in place of `` `/aios:ingest` ``: it looks like a command, so nobody sees it as wrong.

**Why a strike needs its ✅.** The surfaces drop a mirror line that is struck, or whose task is ticked elsewhere in the note. People also strike part of a line to edit it, so a strike with live text beside it isn't read as done.

**Why a deferral is recorded at once (#341).** One said only in chat is the one case no command can catch later.

## Ship-time truth-flip

**Why `00/logs/` is left out of the search.** A snapshot is an exact copy, so a snapshot of a live roadmap says `type: roadmap` and `status: live` too. On one live vault, one key was found in 19 files: 18 were snapshots, and all 18 disagreed with the real one. Across that vault, 132 keys had more than one "live" definition, and leaving `logs/` out brought every one of them down to a single file. The more carefully a vault archives, the more wrong answers an open search returns. The reason holds beyond roadmaps: `logs/` holds records, and a record never says what is true now.

**Why the snapshot tool must not rewrite what it stores.** Changing `live` to `archived` in the copy looks tidier. But the tool recognises a file it already archived by comparing bytes, so a rewritten copy never matches, and each call that day would store one more copy of the same content.

## Deliverables land standalone

**Why not between tool calls.** On some surfaces (routines, remote sessions), text written in the middle of a turn is in Claude's context but is never shown or saved. Claude remembers writing it, and the person never saw it.

**Why paste-ready text has no blockquote (#383).** A terminal copies the `>` bar with the text.

## Named sources

**Why an absence names its window and sources (#365).** A vault only holds what someone wrote in it. A query cut by a limit, one calendar out of three, a single session's view or a misspelled field all come back empty in the same way as *"nothing happened"*. On one vault that turned into repeated false statements about the operator (*"you avoided X"*, *"nothing happened on Y"*). Naming the window and the sources lets the person see at once what wasn't looked at.

**Why a claim names its source (#392).** Fluent text sounds checked whether or not anything was. Saying *"inferred"* costs one word and tells the reader how far to trust it. The rule labels guesses; it doesn't forbid them, because a session that only repeats sources is no thinking partner.

## Time estimates

**Why no human comparison.** The estimate is what people decide with. At nine at night, someone puts off *"45 minutes"* and says yes to *"10 minutes"*, and the work takes 10.

## Comprehension debt

**Why the debt is the operator's.** Claude can read any change when it needs to. The operator is the one who has to defend it in a meeting, debug it or decide on it, and the gap stays invisible until that day. It widens as the agents get better, because trusted work gets looked at less.
