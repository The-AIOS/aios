---
name: orchestration-ladder
description: Choose the right orchestration primitive for delegated work — a single agent, parallel agents, or a dynamic workflow — using the agent → parallel → workflow ladder, plus the spawn-vs-subagent axis (interactive-and-independent vs. harness-tracked-and-harvested), plus which MODEL/tier the worker runs on. ALSO the reference for talking to other sessions through the AIOS spawn-inbox command bus (fulfilled by whichever surface is running — AIOS Glass or the AIOS App). Use when deciding how to delegate a task, whether to fan work out, whether you need the result back in-session, which model or tier a delegated worker should run on, when a plan starts sprouting file-sentinels and monitor loops (the tell you picked the wrong primitive), when orienting to dynamic workflows for the first time, and whenever one session must reach, message, reply to (including the one that spawned it), check on, list the live ones, hand off to, spawn or close another session (all through the spawn-inbox, never a direct `spawn` call — the auto-mode classifier gates that). The "which tool — which model — and how do sessions talk to each other?" lens.
---

# The Orchestration Ladder — which primitive runs delegated work

Delegating work is not one decision. It's two, asked in order:

1. **How much structure does the work need?** → climb the ladder: single agent → parallel agents → dynamic workflow.
2. **Do you need the result back in *this* session?** → the spawn-vs-subagent axis, orthogonal to the ladder.

Most misfires come from answering neither and reaching for whatever primitive is top-of-mind. This skill makes both explicit.

## The ladder (lowest → highest structure)

| Rung | Primitive | Reach for it when | Don't when |
|---|---|---|---|
| 1 | **Single agent** | One coherent task with one owner. A worker with isolated context does it end-to-end. | The work is really N independent tasks (→ rung 2) or a repeatable multi-stage pipeline (→ rung 3). |
| 2 | **Parallel agents** | **2+ independent tasks with no shared state and no sequential dependency.** Different subsystems, different bugs, different research angles — investigated concurrently. | Tasks share state, must run in order, or one's output feeds the next (that's a workflow, not a fan-out). |
| 3 | **Dynamic workflow** | A **multi-step pipeline** where stages have order/dependencies, you want it **repeatable and harness-orchestrated**, and the result must return to the caller. Fan-out *inside* a stage is still rung 2 — a workflow is the deterministic scaffolding around the stages. | A one-off single task (rung 1) or a flat set of independent tasks (rung 2) — a workflow there is ceremony without payoff. |

**Climb only as far as the work demands.** Start at rung 1; move up only when the work genuinely has independence (→ 2) or ordered multi-stage structure worth making repeatable (→ 3). Over-orchestrating a simple task is the same failure as under-orchestrating a complex one — the cost just shows up later.

The parallel-agents rung has its own dedicated skill for *how* to do it well (crafting isolated context per agent, one agent per problem domain): **`dispatching-parallel-agents`**. This skill is the *when*; that skill is the *how*.

## The orthogonal axis — spawn vs. subagent (do you need the result back?)

At rungs 1–2 you still choose *how* the worker runs. This is a **separate** decision from the ladder, and conflating them is the most common orchestration mistake:

- **Independent interactive worker** = a **new session** in its own IDE tab / Terminal window, its own Remote-Control endpoint. The launcher does **NOT** control it and does **NOT** get its result back (you poll files / git / read its surface). *How you launch one depends on WHO launches it:*
  - **You're an agent (a Claude session):** you **cannot call `spawn`** — Claude's auto-mode classifier gates it as "launch an autonomous agent" (silent red-dot), and un-sandboxing does not help because the classifier gates it, not the sandbox. **Request it through the spawn-inbox:** write `~/.aios/spawn-inbox/<name>.json` = `{"name","task","model"|"tier"?}`, and whichever surface is running fulfils it natively — **AIOS Glass** inside the IDE (`vscode.createTerminal`) or the **AIOS App**, on every platform either ships to. The verbs are the same on both; there is no surface-specific dialect. **A surface is available when one is ALIVE**, which the inbox directory does not tell you — it persists forever once created. Check `~/.aios/surfaces/*.json` for a **running pid**; no live surface → hand it to the operator (control / paste), **never blind-call `spawn` and wait.** (Full contract: CLAUDE.md → Spawning Sessions.)
  - **The operator:** a surface's **"Spawn a session"** control, or types `spawn {name} "{task}"` in a terminal — which is also the whole path on a plain clone with no surface installed.
  - **Use an independent worker for:** interactive sessions the operator drops into live (wallets, decks, symposiums), and judgment/research work the operator watches unfold (visible-spawn default — see `dispatching-parallel-agents` and the operator's preferences).

- **Background subagent (Agent tool) OR dynamic workflow** = runs **UNDER the current session**. The harness tracks it, **notifies you on completion, and returns its result directly**. (The Agent tool's `model` accepts specialist models too, so a background specialist subagent is possible.)
  - **Use for:** anything where **you must orchestrate and harvest the output yourself** — autonomous / overnight work reviewed later, fan-outs whose results you consolidate, any result that must come back inline.

### The tell you picked the wrong primitive

> If your plan needs a **file-sentinel plus a pgrep/monitor loop** to detect when a delegated session finished — **you wanted a subagent (or workflow), not a spawn.** The harness already gives you completion + result for free; rebuilding that around a `spawn` is a primitive mismatch, not a limitation of the model you spawned.

The exception the operator may set: when they're *present* and want to *watch* the work, a visible independent worker (agent → spawn-inbox, operator → control/typed) is right even though you can't harvest it. When they're *away* and delegated work to *review the output later*, a background subagent whose result you surface is right. The operator's explicit call overrides the default.

## The command bus — how sessions actually reach each other

The spawn-inbox is not spawn-only: it is a **command bus with three verbs**, and it is how one session talks to another at all. Drop a `*.json` file in `~/.aios/spawn-inbox/` (filename arbitrary but distinct; the fulfilling surface consumes and deletes it):

- **spawn** (the default — no `action` key): `{"name":"designer","task":"design the hero","tier":"<rung>"}` — `task` is the optional first prompt; `"model":"<id>"` or `"tier":"<rung>"` route the worker by cognitive load (rungs: `MODEL-ROUTING.md`). A name already live is *revealed*, not duplicated. **`"group":"<name>"`** (spawn and resume) opens the worker's tab inside the tab group with that name, matched without regard to case, and creates the group when none has it: the way a coordinator keeps its workers together, e.g. `{"name":"tester","task":"…","group":"Release"}`. It is **advisory**: a value that is not a non-empty string is ignored and logged, never dead-lettered, and a session that is already running keeps its tab where it is. Only the App has tab groups; Glass hands such a request to the App when the App is running, and otherwise starts the session without a group. It is not a contract change, so the stamp stays the same: an older surface simply ignores the field, and the worker starts outside any group.
- **send**: `{"action":"send","name":"designer","prompt":"ship it"}` — delivers a prompt into that live session's terminal. **One line, and mind the ceiling: a `prompt` over ~1024 bytes is NOT delivered as text.** Both fulfillers write it to `~/.aios/bus-payloads/<name>-<ts>.md` and type one pointer line instead — *"Read `<file>` and follow the full instructions inside it. That file IS the message… Do not act on this line alone."* **Receiving one: read the file, act on that, never on the pointer alone.** The 1024 figure selects the *mechanism*; it is **not** the true ceiling, which differs per surface and isn't always measurable from outside. Truncation is silent everywhere — an over-long prompt arrives looking complete, and a cut tail can drop exactly the constraint that mattered — so treat length as a protocol invariant: split a long brief into sequential sends, or write the payload file yourself and point at it.
- **A busy receiver gets a `send` later.** A `send` to a session mid-turn is held (`.holding` on disk) and delivered at its next idle, up to 24 h; a session that works turn after turn without idling has not read it. While a `send` waits, a newer one from the same `from` to the same session **rides it** (on a surface stamped contract 5, #266): at the next idle the oldest goes and carries the newer ones, oldest first, up to 10 parts, each under a header the surface writes, always as a payload file; the carried ones are archived as `.batched` (delivered). A send replaces an older one only by naming it: `"replaces": "<that file's name>"`, honoured only for the same sender's send to the same session (archived `.superseded`, unread). Older surfaces replace a waiting send from the same `from` either way, and `/today`'s dead-letter check lists every `.superseded` of the last day with its sender. A second request written under a `.holding` request's **same file name** overwrites it when claimed and is lost with no archive (aios-app#266). So: give each `send` its own file name (`<from>-<name>-<stamp>.json`) and make it cumulative, and when a front produces many results, keep them in a file and send a pointer to it. Check what is held before assuming a receiver knows (`grep -lE '"name": ?"<name>"' ~/.aios/spawn-inbox/*.holding`; the surface writes the JSON indented), and what is held for you before judging a sender.
- **kill**: `{"action":"kill","name":"designer"}` — closes its terminal (shell + claude + respawn loop). **Writing this request can itself need the operator's approval.** The permission check judges what a request *does*, not that it is a file: a `kill` of a live session was held for the operator's approval in the session writing it (2026-09-23), while a `resume` naming a session that never existed was not (2026-09-25; the surface dead-lettered it, as designed). So a brief that plans a kill says so, and runs where the operator can approve it; an unattended routine should not count on its kills landing. An operator who wants inbox writes to go through without asking can add a permission rule allowing writes to `~/.aios/spawn-inbox/` — their call, never a default, because it also lets a session close other sessions unasked.
- **resume**: `{"action":"resume","name":"designer","prompt":"the review came back"}` — reopens a **closed** named session with the context it already had. `spawn` gives you a fresh *something*; `resume` gives you back the same *someone*. The name resolves from the **transcripts** (`~/.claude/projects/*/*.jsonl`), never the session registry, which lists only running sessions and therefore cannot answer for the one case this verb is for; a renamed session resolves by its **last** `agent-name` record. **No transcript → dead letter naming the miss**, never a silent new spawn — opt in with `"fallback":"spawn"` (a *string*, not a boolean). **Already running → revealed and the prompt delivered**, exactly as `send` would, because resuming a live session would give one identity two processes.
- **open**: `{"action":"open","name":"<your own session>","path":"/absolute/path/note.md","line":12}` — shows the operator a file in the surface's viewer (the App's viewer pane, a Glass editor tab) as a **read-only copy** they can open to edit, without taking the screen from someone typing. `name` is who asks, not a target; `line` is optional. Only a file inside the framework folder (the vault included), never a secret by its name, a binary, an executable or a file with a second hard link; five a minute per session, and a request older than a minute is dropped. A refusal is a dead letter naming the check. Inside a surface, use this instead of `open` / `xdg-open` / `start`, which hand the file to whatever application the system picks. The whole rule: [inbox-contract-5.md](inbox-contract-5.md).
- **An unknown `action` is REFUSED.** The five known verbs are **`spawn` · `send` · `kill` · `resume` · `open`**. Omitting `action` still means spawn (the `{name, task}` form is unchanged, and `{"action":"spawn", …}` is accepted written out), but a verb that is written and misspelled is dead-lettered naming what was written rather than degrading to spawn — which used to be harmless and stopped being so the moment `resume` made the outcomes differ. Case and surrounding whitespace are not significant, so a refusal means an unknown verb rather than a formatting slip. The fulfiller stamps `~/.aios/spawn-inbox/README.md` with `aios-spawn-inbox: contract N` — **5** for this verb set; a fulfiller on **4** refuses `open`, and one on **2** handed a `resume` spawns a duplicate. The current contract is **5**. Contract 4 added three optional request fields (`from`, `effort`, `advisor`) and the queueing rules for a `send` to a busy target, specified in [inbox-contract-4.md](inbox-contract-4.md): do not rely on them unless the stamp reads 4 or more, nor on `open` unless it reads 5. Both numbers are declared once, in [inbox-contract.json](inbox-contract.json), and the current one is checked against what the App and Glass stamp. (Grep the stamp text, not `INBOX_CONTRACT`, which is a source symbol in the App and Glass repos.)

**Naming a worker.** A name does two jobs: the operator finds the session again in the resume list, and the session finds its hat (CLAUDE.md § Identity step 2). So propose it **role first**, and let the operator change it:
- `{hat-or-kind}-{subject}`: an agent's name or one of its `aliases:` first (`accountant-acme`, `deck-launch`, `review-auth`), so sessions of one kind sort together and the hat is found without guessing.
- `{project}-{subject}`, when the work belongs to one project note: the session wears that note's `Hats`. Prefer the note's name without its category prefix, or one of its `aliases:`; a multi-word project name works (`philosopher-oracle-fix`). An agent name or kind word anywhere at the start or end wins over the project, so `acme-review` wears the code reviewer, not the project's hats.
- Lowercase, at most three words, no dates. A person's name only when that person is the subject.
- **Reusing a name continues that session** (`resume` resolves the latest name), so a new effort gets a new subject. A rename keeps the first word, or the session loses its hat when it is resumed.
- Nothing fits → keep the harness's adjective-animal name.

**Addressing — the registry is the only truth.** Live sessions and their real names come from `~/.claude/sessions/*.json` (each: `name` · `pid` · `status` · `sessionId` · `cwd`). **Never `pgrep`, never a terminal tab title.** A *resumed* session keeps whatever its tab was called, so matching by process or tab name silently fails — it makes a live peer look dead, and the usual outcome is wrongly declaring a session closed. A surface resolves the target by **pid → process ancestry**, which is why messaging a long-lived coordinator works.

**Replying to whoever requested you.** A spawned worker answers its coordinator with `send` to the coordinator's registry name; the reply lands there as a new prompt. That closes the loop — real multi-turn conversation between sessions, no polling.

**A `send` reaches only sessions on the same machine.** It resolves against this machine's own registry, so a session on an always-on host cannot message a session on the laptop. Put the answer where the request came from (the pull request review, the issue, the daily note) or tell the operator; never open a connection from the host back to the main for it. Two copies of one role on two machines sign `<name>@<machine>` in commits and messages, a label rather than proof of who wrote it (`FORTRESS.md` § Two machines, one operator).

**Failure modes worth knowing** (each cost a real bug):

- Keep `prompt` on **one line** — multi-line text is typed into a terminal as multiple Enters.
- The request file vanishing means a surface **picked it up**, not that the work succeeded. To verify what a session actually did, read its transcript: `~/.claude/projects/*/<sessionId>.jsonl` (`sessionId` from its registry file) — status alone won't tell you.
- `send`/`kill` reach terminals belonging to the surface instance that consumed the request; with several IDE windows or panes open, whichever wins the race acts.
- Malformed or name-less requests are ignored (logged to the surface's own output channel or log) — a silent no-op, so check there if nothing happens.

The always-current reference lives in the inbox itself: **`~/.aios/spawn-inbox/README.md`**, written by whichever surface boots (the component that implements the dispatch is the one that documents it, so it can't drift). **Do not read the inbox directory as proof a bus exists** — it persists forever once created. A bus exists only while some `~/.aios/surfaces/*.json` names a **running pid**; with none live (a plain clone with no surface, or a surface the operator closed) there is no watcher, and a request written there is never picked up and never dead-lettered. Hand the spawn to the operator instead.

## Choosing the model for the worker (Calibrate-Don't-Choose)

Every primitive lets you pick the worker's model — a third decision, orthogonal to the ladder and the axis. Match it to the task's **cognitive load**: mechanical / deterministic work → the cheaper, faster tier; real reasoning, verification, synthesis → frontier. Default is to inherit the session model; change it deliberately, not reflexively.

| Primitive | How to set the model |
|---|---|
| **Subagent** (Agent tool) | `model` param (`opus` / `sonnet` / `haiku` / `fable`) and `effort` param, **per subagent**; `subagent_type` for a specialist. |
| **Dynamic workflow** (`agent()`) | `agent(prompt, {model, effort})` **per stage** — cheap model + low `effort` for mechanical stages (grep, transform, sweep); frontier + high/`max` effort for the verify / judge / synthesis stages. Mixing tiers within one workflow is the norm, not the exception. |
| **Spawn** (via the spawn-inbox) | `"model":"<id>"` **or** `"tier":"<rung>"` in the request JSON → the fulfilling surface passes `--model` / `--tier` to the worker. **Neither field** → the worker starts on the operator's own default model, the one a plain `claude` starts, on either surface (a `spawn` typed with no flag still starts the launcher's pinned model). (Operator-typed: `spawn --model <id>` / `spawn --tier <rung>`, plus `--effort <level>` and `--advisor <rung\|model>`.) |

**The rung names, the rung→model table, and how to verify an id resolves live in [`MODEL-ROUTING.md`](../../../MODEL-ROUTING.md) — not here.** This skill owns *which primitive* and *where the model goes* for each one; it deliberately does not name the rungs, because a second copy of that vocabulary is a second implementation of a fact that churns. (It used to name them, and went a version stale: it still offered a two-rung choice after the ladder had grown to four. A doc that does not restate a list cannot fall behind it.)

**Effort is the dial to turn first, per unit of work.** Current models reason before every reply, so a cheap stage wants low effort and a verify or synthesis stage wants high, often on the same model. Set it per subagent or per workflow stage, not once for the session.

**One more move: escalate *inside* one worker.** Everything above is the orchestrator shape: a strong model holds the loop and delegates down. The advisor is the inverse: a cheaper worker holds the loop and consults a stronger model at decision points (`spawn --advisor`, or `/advisor` in a session). Reach for it on cheaper rungs doing long work with a few hard calls in it; on the default rung, raise effort instead. When it pays, the consult instruction it needs, and why no rung defaults to one: [`MODEL-ROUTING.md`](../../../MODEL-ROUTING.md) § The advisor.

One lens across all three: *the model is a spend↔quality dial on each unit of delegated work.* Cheap where the work is mechanical, frontier where it's judgment — this is `Calibrate Don't Choose` (operating principles) applied to delegation. Don't pay frontier rates for a file sweep; don't cheap out on a synthesis or a verify pass.

## Scoping a worker's tools — the allowlist is not self-sufficient

Two levers, and they are not interchangeable. **`spawn --profile <name>`** scopes which **MCP servers** a worker loads — that is about blast radius (a file sweep should not hold live Gmail/Drive credentials) and about churn, since a server disconnecting mid-session invalidates the whole prompt prefix. **`--allowedTools`** on a headless `claude -p` scopes which **built-in tools** may run — and it is the one with a precondition.

> ⚠️ **Contain a headless worker with the tools that exist, not the ones you allow:** `claude -p '<prompt>' --tools "<only what it needs>" --setting-sources user,project --strict-mcp-config --permission-mode default`. `--allowedTools` is additive to every rule in the settings that load, including the *"allow always"* clicks accumulated in `.claude/settings.local.json` — `--tools` sets what exists and `--setting-sources user,project` drops that layer. Full measurement: `MODEL-ROUTING.md` § Verify an id before you trust it.
>
> ⚠️ **And the explicit permission mode is still required.** Measured on a machine with `permissions.defaultMode: "auto"` in `settings.json`: a `claude -p` passing an allowlist naming a nonexistent tool, plus `--strict-mcp-config`, still performed `Bash` and `Write` calls — no error, no prompt, `permission_denials: []`. **A machine-level auto mode silently outranks the flag.** Pass `--permission-mode default` (or `plan`) beside it and the same call is blocked.
>
> This is the vendor's own position arriving from the other side: auto mode is a convenience feature backed by a best-effort classifier, **not a security boundary** — so it is not only what auto mode fails to *stop*, it is what auto mode will happily *allow* over an explicit allowlist.

Three shapes that look like the fix and are not: `--allowedTools ""` is swallowed (the flag is variadic and eats a prompt that follows it, so put the prompt **first**) · `--permission-mode manual` does **not** block · `--disallowedTools` is a denylist, so `Write`, `Edit` and `Agent` survive it.

**And you cannot verify any of this by asking the worker what tools it has.** Under a restrictive allowlist it still lists `Bash` and `Write` — it is describing its *schema*, not its permissions. **Only an absent side effect is evidence:** did a file appear, did the command run. `tests/headless-allowlist.test.sh` is that check; it skips loudly rather than passing where no `claude` binary exists, and its live half (nine real `claude -p` sessions on the cheapest rung) runs only with `AIOS_LIVE_CHECKS=1`.

Matters most when a delegated prompt carries text from **outside** the vault — a fetched page, an email body, a transcript. A published RCE against Claude Code came from a *"summarise this website"* request.

## Decision flow

```dot
digraph orchestration {
  "Delegating work" [shape=oval];
  "N independent tasks, no shared state?" [shape=diamond];
  "Ordered multi-stage pipeline, want it repeatable?" [shape=diamond];
  "Need the result back in THIS session?" [shape=diamond];
  "Operator watching live / interactive?" [shape=diamond];

  "Parallel agents (rung 2)" [shape=box];
  "Dynamic workflow (rung 3)" [shape=box];
  "Single agent (rung 1)" [shape=box];
  "Independent worker (agent → spawn-inbox · operator → control/typed)" [shape=box];
  "Background subagent (harness-tracked, returns result)" [shape=box];

  "Delegating work" -> "Ordered multi-stage pipeline, want it repeatable?";
  "Ordered multi-stage pipeline, want it repeatable?" -> "Dynamic workflow (rung 3)" [label="yes"];
  "Ordered multi-stage pipeline, want it repeatable?" -> "N independent tasks, no shared state?" [label="no"];
  "N independent tasks, no shared state?" -> "Parallel agents (rung 2)" [label="yes"];
  "N independent tasks, no shared state?" -> "Single agent (rung 1)" [label="no"];

  "Single agent (rung 1)" -> "Need the result back in THIS session?";
  "Parallel agents (rung 2)" -> "Need the result back in THIS session?";
  "Need the result back in THIS session?" -> "Background subagent (harness-tracked, returns result)" [label="yes"];
  "Need the result back in THIS session?" -> "Operator watching live / interactive?" [label="no / not sure"];
  "Operator watching live / interactive?" -> "Independent worker (agent → spawn-inbox · operator → control/typed)" [label="yes"];
  "Operator watching live / interactive?" -> "Background subagent (harness-tracked, returns result)" [label="no"];
}
```

## Dynamic workflows — orientation

A **dynamic workflow** is the top rung: programmatic, multi-step orchestration the harness runs *under* your session and whose result returns to you. Reach for it when the work is a **pipeline** — stages with a defined order and dependencies (extract → analyze → cross-reference → write), especially one you'll run **more than once** and want deterministic rather than improvised each time.

Orientation notes:

- **Fan-out is a stage, not the shape.** A workflow can dispatch parallel agents *inside* a stage (rung 2 nested in rung 3), then gather them before the next stage. The workflow is the ordered scaffolding; the fan-out is one step of it.
- **Repeatability is the payoff.** If you'll do this exact pipeline once, a single coordinating session that dispatches subagents by hand is simpler. If it recurs (a weekly digest, an ingest pipeline, a multi-source research sweep), encoding it as a workflow makes it consistent and cheap to re-run.
- **The result comes back.** Like a subagent and unlike a `spawn`, a workflow reports completion and returns output to the caller — no sentinels.
- **Mind the plumbing.** Passing arguments *into* a workflow can be finicky (arguments may not thread cleanly through an external script path); when in doubt, prefer in-workflow constants or explicit parameters over relying on ambient arg-passing, and verify the workflow actually received what you sent.

## Builder ⇄ evaluator — agree what "done" means before the work starts

For any delegated work you will trust without reading every line (a spawned worker, an overnight workflow, a multi-stage build), separate the maker from the checker, and give the checker something better than the original ask to grade against.

1. **Write a `done-means` file before the builder starts.** Granular, testable acceptance criteria, one per line: *"the page loads at 375px with no horizontal scroll"*, not *"looks good on mobile"*. Vague criteria get vague critiques. For a big job, let the builder and the evaluator negotiate the file until both agree, then freeze it.
2. **The evaluator runs in its own context.** It gets the `done-means` file and the artifact, never the builder's transcript or reasoning: a critic that watched the work being argued for grades it generously. (A subagent or a workflow stage gives you this for free; a follow-up turn in the builder's own session does not.)
3. **The evaluator uses the artifact.** It opens the page, runs the command, plays the game, reads the sent email as the recipient would. Reading the diff checks what was written, not what it does.
4. **It grades against the file, criterion by criterion**, and returns pass/fail per line with the evidence. A failed line goes back to the builder as the next task.

It is cheap to tune an evaluator to be harsh; it is very hard to make a builder critical of its own work. When the score is about taste or style, the evaluator should also come from a different model family: [`MODEL-ROUTING.md`](../../../MODEL-ROUTING.md) § Judge independence.

## Anti-patterns

- **Fan-out with dependencies.** Parallel agents on tasks where B needs A's output → you'll serialize them by hand anyway. That's a workflow (or a single ordered agent), not a fan-out.
- **Spawn-then-poll.** Spawning an independent session and building a monitor loop to harvest it. Use a subagent/workflow — the harness harvests for free.
- **Agent calling `spawn` directly.** An agent that runs `spawn <name>` hits Claude's auto-mode classifier gate (silent red-dot "tool use rejected") — and even un-sandboxed, the osascript palette-drive leaks/drops keystrokes. Agents **request via the spawn-inbox** (`~/.aios/spawn-inbox/<name>.json`) or hand the spawn to the operator; blind-calling `spawn` and waiting for a terminal is the silent-failure trap that hyperfrustrated operators.
- **Reading the inbox directory as "a surface will fulfil this."** It persists forever once created, so an operator who quit their surface has the directory and no watcher — the request is never picked up *and never dead-lettered*, so nothing surfaces the miss. Availability is a **live pid** in `~/.aios/surfaces/*.json`, never a directory that exists.
- **Assuming one surface.** Glass and the App are two independent implementations of one protocol, so "it works here" is evidence about one of them. Write and reason surface-neutrally; a fix present in one and absent in the other is the expected shape of the bug.
- **A verifier that inherits the builder's context or traces.** It is not a verifier; it is the builder agreeing with itself. Give the check its own context and a `done-means` file (§ Builder ⇄ evaluator).
- **Workflow for a one-off single task.** Ceremony without payoff. Rung 1 with a subagent is enough.
- **Climbing for its own sake.** Reaching rung 3 because it feels thorough. Match the rung to the work's real structure; higher rungs cost setup and comprehension.
- **Ignoring the operator's presence.** Backgrounding work the operator wanted to watch, or spawning a visible session for work they wanted harvested silently overnight. The presence signal decides the axis.

## Relationship to other lenses

- **`dispatching-parallel-agents`** — the execution manual for rung 2 (how to craft isolated context, one agent per domain, when NOT to parallelize).
- **`leverage-points` / `team-archetypes`** — decide *where* to intervene and *with what posture*; this skill decides *with what orchestration mechanism* once you know the work.
- **`comprehension-debt`** — the more you orchestrate (especially rung 3, autonomous), the faster agent output outruns the operator's understanding. Climbing the ladder raises throughput *and* the debt; keep the gate honest.
