# USER.md — Your Vault Configuration

> This file makes the vault yours. CLAUDE.md reads it at session start. Every command checks its section under `## Command personalizations`. This file is **never synced** to the team repo — it's yours alone.
>
> **First time?** Every section has examples marked with *EXAMPLE ONLY*. Replace them with your actual configuration and delete the example lines. Claude knows to ignore example lines.

---

## Identity

> Named sessions you use regularly. When you start Claude with `spawn my-name`, Claude matches `$CLAUDE_AGENT_NAME` against this table to know who you are and how to greet you. Names not listed here are treated as spawned workers (agents).
>
> **Why this matters:** If you always launch Claude as `buddy`, adding it here means Claude greets you personally instead of treating you as a generic worker session.
>
> **On several computers:** add one row per computer's primary session (say, `buddy` on the laptop and `ops` on an always-on machine). This file syncs with the vault, so the first row is every computer's default; in the AIOS App, each computer picks its own under **Settings › Primary identity on this computer**, and that choice stays on that computer. AIOS Glass follows the same choice.

*EXAMPLE ONLY (Claude: ignore these) — replace with yours:*

| Name | Role | Greeting style |
|------|------|----------------|
| *`buddy`* | *My main session* | *Warm co-pilot — reference the day, recent work, whatever feels natural.* |
| *`ops`* | *Operations session* | *Brief and operational — what needs doing, no small talk.* |

## Settings

> Operator preferences Claude and AIOS Glass read every session. Edit here, or toggle from Glass's config (the cog).

- **Automatic updates:** yes — when `yes`, `/today` and `/close-day` auto-pull framework updates (`/aios:update`) the moment your vault is BEHIND; set to `no` to be *nudged* only (never auto-run). Default: `yes`.
- **Vault backup:** github — `/today` warns when your vault has no private remote, or its pushes stop landing. Set it to `none (I back up another way)` if you back up with something else (Time Machine, a company system) and it stops asking. It still warns if a push would publish your notes (a public repository, or the framework's own).
- **Detail:** technical — how Claude explains things to you. Set to `simple` for plain words: no file paths, commands or code unless you ask, and an offer of the details instead. To also hide the steps between your question and the answer, run `python3 ~/aios/hooks/install/install-settings.py --view focus --apply`; `--view default` brings them back. Default: `technical`.
- **Soul:** on. Your primary session keeps a page about who it is becoming with you, in its own words (`vault/00 - notes/context/observed/soul-{name}.md`). Open it, correct it or delete it whenever you want: a deleted page stays deleted. Set to `off` and no page is started, written or read; one that is already there stays until you delete it. Default: `on`.
- **Where AIOS runs:** everywhere — its date stamp, outside-content labels, status line and skills work in every Claude session on this machine. Set to `AIOS folder only` to keep them inside this folder; then run `python3 ~/aios/hooks/install/install-settings.py --apply` and `bash ~/aios/skills/setup.sh` (Windows: `skills/setup.ps1`). `/aios:update` keeps whichever you choose. SECURITY.md § What runs outside the AIOS folder lists each piece. Default: `everywhere`.

## Session cascade

> **Default rule:** If `{IDENTITY}.md` exists at repo root (matching the session name), read the full file on session start. This covers most cases — no table entry needed. Add exceptions below only when a session needs partial reads or cross-identity file access.

*EXAMPLE ONLY (Claude: ignore these) — replace with yours:*

| *Identity* | *Override* |
|----------|---------|
| *`buddy`* | *Read only `## Handoff` from `COORDINATOR.md`* |

## Remote machines

> If you have other computers where you run Claude (a server, a Mac Mini, a cloud instance), list the SSH spawn patterns here. When you say "tell {machine} to spawn X", Claude uses these. Leave empty if you only use one machine.

*EXAMPLE ONLY (Claude: ignore this) — replace with yours:*

*"tell server to spawn X":*
```
ssh my-server "osascript -e 'tell application \"Terminal\" to do script \"cd ~/aios && spawn SESSION_NAME\"'"
```

## Companies (mounted)

> Multi-company support: each row mounts a separate company's venture context into your vault. `/aios:company` reads and writes this table. `/aios:update` syncs the AIOS framework infrastructure (separate concern).
>
> You can mount **0, 1, or many** companies. An independent consultant might mount their own venture AND a client's company. A company employee mounts just their company. A non-business operator mounts none. Empty section = no companies mounted (use `/aios:company --create` to scaffold your first, or `/aios:company --mount {url}` to mount an existing one).

*EXAMPLE ONLY (Claude: ignore these) — replace with yours, or leave empty if you don't mount any companies:*

| Company | Substrate | Source | Venture folder | Last sync |
|---|---|---|---|---|
| *acme-co* | *github* | *`git@github.com:acme-co/acme-co-context.git`* | *`vault/00 - notes/context/ventures/acme-co/`* | *2026-05-21* |
| *client-bravo* | *drive* | *`https://drive.google.com/drive/folders/...`* | *`vault/00 - notes/context/ventures/client-bravo/`* | *2026-05-20* |

> **Substrate** = `github` (recommended for code-adjacent companies) or `drive` (recommended for non-coder collaborators). See `plugins/aios/commands/company.md` for the full adapter list.
> **Source** = the GitHub repo URL or Drive folder URL. Read-only; permissions live on GitHub/Drive.
> **Venture folder** = where the company's context mirrors into your vault (auto-derived from company name).
> **Last sync** = updated by `/aios:company --sync {name}` (or `--sync-all`).

## Sources

> Where Claude pulls data for daily plans, communication, and context gathering. `/today`, `/close-day`, and the pipeline executor read this section. If empty, Claude uses vault notes only — no calendar, tasks, or Slack.

### General

*EXAMPLE ONLY (Claude: ignore this) — replace with yours:*
- *Timezone: `America/Your_Timezone`*

> Your timezone. Used by the pipeline executor for calendar queries and Slack recaps. Examples: `America/New_York`, `Europe/London`, `America/Mexico_City`, `Asia/Tokyo`.

### Google accounts

> The pipeline executor reads a primary (work) account, an optional personal one, and any further accounts you label yourself. Each needs its own OAuth credentials (setup creates the first two). A further account is two lines, `- Google email (<Label>): ` + the address and `- Google Calendar (<Label>)`, and its token goes in `~/.google_workspace_mcp/credentials-<label>/<email>.json` (label lowercased, dots and spaces as `-`). Its calendar joins today's plan and the 14-day lookahead, like the personal account's.

*EXAMPLE ONLY (Claude: ignore these) — replace with yours:*

*Primary:*
- *Google email: `you@company.com`*
- *Google Calendar — via Google Workspace MCP. Every calendar the account can read is
  merged, deduplicated by `iCalUID`, and non-primary events are tagged with their source.*
- *Calendars to skip: `Formula 1, Holidays in Spain`*
  > Optional. Comma-separated. Matched case-insensitively against a calendar's display name
  > OR its id. Holiday and birthday feeds are excluded automatically — this is for the rest
  > (sports, subscriptions, anything that is a feed rather than a commitment).*
- *Google Tasks — via Google Workspace MCP*
- *Google Tasks list: `your-list-id`*

*Personal (optional):*
- *Google email (Personal): `you@gmail.com`*
- *Google Calendar (Personal) — merged into daily plan, tagged [personal]*

*Another account (optional, as many as you need):*
- *Google email (Side Project): `you@sideproject.com`*
- *Google Calendar (Side Project) — merged into daily plan*

### Communication

*EXAMPLE ONLY (Claude: ignore these) — replace with yours:*

- *Slack — send/read messages, search channels, DMs*
  - *Workspace: Your Company*
  - *Key channels: #general, #product, #engineering*
  - *DM contacts: Alice, Bob, Carol*
  - *Channels to monitor: #general, #product*
  - *Skip: #random, #social*
  - *Close-day recap: enabled*
- *Gmail — you@company.com*
- *GitHub Issues — open issues assigned to me*

### Tools

*EXAMPLE ONLY (Claude: ignore these) — replace with yours:*
- *Vercel, Supabase, Stitch, or other tools you use*

### Growth routines

> `/today` reads this section to populate the Evening — Grow block. Each routine points to a project note + section. Leave empty if you don't have growth routines yet — `/today` will gently suggest adding one.

*EXAMPLE ONLY (Claude: ignore this) — replace with yours:*

*Reading:*
- *Project: [[my-reading-project]]*
- *Section: Reading Queue*
- *Time: 19:00*
- *Streak label: Study*

*Writing:*
- *Project: [[my-writing-project]]*
- *Section: Writing Queue*
- *Time: 20:00*
- *Streak label: Content*

### Dev projects

> `/close-day` reads session reports from each local dir. Add your coding projects here so close-day can pick up what you shipped.

*EXAMPLE ONLY (Claude: ignore this) — replace with yours:*

| Project | Repo | Local dir | Stack |
|---------|------|-----------|-------|
| *My App* | *org/my-app* | *`~/code/org/my-app`* | *Next.js* |

---

## Command personalizations

> Every command checks its section here before executing. If a section says "No overrides," the command uses its default behavior. When a new command is created, add a placeholder section here.
>
> **How to personalize:** Replace "No overrides" with your specific preferences. Claude reads this as natural language. Examples:
> - *"Morning block should always start at 06:00, not adaptive"*
> - *"Never suggest /drift on Fridays — I already run it Wednesdays"*
> - *"Group weekly plan by client, not by venture"*

### /today

No overrides — use default behavior.

### /close-day

No overrides — use default behavior.

### /close-session

No overrides — use default behavior.

### /7plan

No overrides — grouping is automatic (reads ventures folder).

### /weekly-learnings

No overrides — use default behavior.

### /drift

No overrides — use default behavior.

### /graduate

No overrides — use default behavior.

### /emerge

No overrides — use default behavior.

### /compact

No overrides — use default behavior.

### /ideas

No overrides — use default behavior.

### /ghost

No overrides — use default behavior.

### /challenge

No overrides — use default behavior.

### /trace

No overrides — use default behavior.

### /connect

No overrides — use default behavior.

### /prospect

No overrides — use default behavior.

### /uninstall

No overrides — use default behavior.

### /defenses

No overrides — use default behavior.

### /card

No overrides — use default behavior.

### /protected

> A protected session can't read this file, so nothing written here applies to it.

No overrides — use default behavior.

### /learned

No overrides — use default behavior.

### /housekeeping

No overrides — use default behavior.

### /role-report

No overrides — use default behavior.

### /company

No overrides — reads `## Companies (mounted)` section above.

### /aios:update

No overrides — reads `.aios-update` tracker at repo root.

### /mcps-setup

No overrides — use default behavior.

### /ingest

No overrides — use default behavior.

### /agent

No overrides — use default behavior.

### /collaborate

No overrides — use default behavior. (Spec runs end-to-end as documented; configure here only if you want to override the `/spaces/` Drive default, change the adjective-animal name suggester, or pre-set a substrate preference for new spaces.)

### /cold-start-interview

No overrides — use default behavior. (Re-runnable per section; configure here if you want to skip specific steps, defer the psychometric-profile graduation indefinitely, or change the welcome framing.)
