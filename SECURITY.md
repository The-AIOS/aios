# What this can reach, and whose identity it acts as

> **Read this before you grant anything.** Not because AIOS is unsafe, and not to reassure you — because you cannot consent to something nobody described to you. If a word here is unfamiliar, [`GLOSSARY.md`](./GLOSSARY.md) defines it in one sentence; **not knowing the vocabulary is the normal starting position, not a disqualification.**
>
> Security reports: see the org-level [SECURITY policy](https://github.com/The-AIOS/.github/blob/main/SECURITY.md) for private disclosure. This file is the *posture* — what the software reaches and on whose behalf.

---

## Trust model

Four words, one sentence each, because everything below uses them:

- **Trust envelope**: everything your user account can reach. A session runs inside it.
- **Input surface**: every channel content enters through: your prompts, connector results, web pages, files, and the agent bus.
- **Boundary**: a control that holds even against a session that has been talked into misbehaving.
- **Heuristic**: a control that helps a session that is honest but wrong.

**The boundary is what Claude Code, your operating system, your git host and a verified signature enforce, and nothing else.**

- **Claude Code's permission rules** (`deny`, `ask`), and for a headless run its tool list with `--permission-mode` (without it the list is advisory), as you configured them.
- **Its OS sandbox, which covers Bash only.** Claude's own file and web tools, MCP servers, hooks and the processes the AIOS App starts run outside it, with your account's full reach. Check yours with `/sandbox`.
- **What a session was never given**: a connector you never registered, or one a worker was started without (`spawn --profile`), is out of that session's reach only once your settings close two ways around it. **Its token**: connector tokens sit on your disk, readable by whatever runs as you (below), so a session that can read that file, with `Read` or with Bash (inside the sandbox too, which by default lets Bash read outside the work folder, unless its settings deny reading there), can use the connector anyway. **The bus**: a session that can write to `~/.aios/spawn-inbox/` gets a prompt typed into any live session it names, including one that holds the connector, where only a provenance label (a heuristic, below) stands between. For a contained worker, deny it `Read` on the token files and add them to the sandbox's read denials, deny Bash outside the sandbox, and deny `Write` on that folder.
- **Your OS user account**: a session can reach what you can, and no more.
- **Your git host's own rules** for what lives there (for example, blocking force pushes to `main`), which hold for every machine and every session.
- **Signature checks, where they exist**: the AIOS App for macOS and Windows is signed (and notarized on macOS), and its updater verifies the signature. **Framework updates are not signed**: `/aios:update` pulls from GitHub over TLS, so the boundary there is your trust in that repository and its maintainers' accounts (signed release tags are planned, #348). AIOS Glass comes from Open VSX on the same terms.

For the rest, isolate the whole agent: [`FORTRESS.md`](./FORTRESS.md) rungs 3 to 5 put it on another identity, box or machine.

**Everything else AIOS does is a heuristic: useful, and not a wall.** Defeating one is not a vulnerability; it is the reason the boundary exists.

- **[`INTENT.md`](./INTENT.md)**: your autonomy levels. It shapes what a session chooses to do; it cannot stop one that was persuaded otherwise.
- **Provenance labels**: mark text you did not write (a connector's result, a prompt the bus typed) so a session treats it as information. A label is a hint the model reads, not a lock.
- **The update's disclosures**: `/aios:update` shows and asks before running an installer or replacing a script that runs by itself. It catches a surprising change you would want to see; a session follows it because the spec says so, as it honours `Automatic updates: no` in `USER.md`.
- **`aios-commit` and the git hooks**: the pre-commit secret scan, and the pre-push guards (declared off-limits owners, an agent's force push or branch deletion, a vault's history leaving for a fork). They catch accidents on a machine that installed them; an override exists, and a session can use it once it has your yes.
- **The CI checks**: the credential-leak checks, the personalization guard, the pinning lint. They catch a mistake on its way into the framework, not a determined author.
- **Pinned and vendored dependencies**: a fixed version, chosen deliberately, so what runs changes only when an update says so. A pin is not a review of the package, and the package's own dependencies may still move.
- **Gitignored live session cookies**: they stop the accidental commit, the realistic way such a file leaks.
- **The model's own refusals**: the thing that declines when a document says "paste the key here". Real, model-dependent, and outside what AIOS can supply.

**What to report privately, and what to file as an issue.** The org-level [SECURITY policy](https://github.com/The-AIOS/.github/blob/main/SECURITY.md) has the private channel and the same scope.

- **In scope:** escaping a boundary above through an AIOS mechanism; credentials leaving the trust envelope through an AIOS mechanism; code that does something other than what these docs promise (an importer keeping more than it says it keeps, a guard that does not guard what it names); content that becomes a command (shell injection through vault content or a bus request, including control characters typed into a terminal).
- **Out of scope, and still welcome as regular issues:** prompt injection on its own; getting past a heuristic; the consequences of the containment rung you chose; third-party skills and MCP servers you added yourself (report those upstream too).

---

## What leaves your machine

- **Everything a session reads goes to Anthropic as model input**: the notes, mail, calendar entries and files it opens, your messages, and any file it happens to read, a token file included (a value shaped like a known token is replaced first, see § What is already in place). That is how the model sees them. How long Anthropic keeps them, and whether they are used for training, follows **your Claude account's terms**, not anything AIOS sets. Claude Code's own usage reporting is Anthropic's, configured in Claude Code, not by AIOS.
- **Each connector talks to its own provider, as you.** Google, Slack, GitHub and the rest receive what a session asks them for, under your account.
- **Your vault's history goes to the git host you chose** (a private repository you own, which is still a copy on that host's servers).
- **Web searches and page fetches** go to the search and web services a session calls. **Optional other models** (the text bridge in `hooks/pipeline/openrouter.py`) receive only the text sent to them, and only if you set them up.
- **Updates and packages.** `/aios:today` and `/aios:close-day` ask GitHub whether there is a newer framework, and `/aios:update` gets it from there. A company you mounted from a repository is checked the same way, at that repository's host. Setup and some tools download packages from registries such as npm and PyPI, and the transcription tool downloads its speech model from Hugging Face.
- **Pages a session makes or opens.** Some load something from another site: fonts from Google Fonts, a logo from its maker's site (the `brainstorming` skill's page, from primeradiant.com), or a script from a site such as cdnjs, jsDelivr, SheetJS or Tailwind. That site sees your IP address and your browser; nothing from your vault goes with the request.
- **Any tool that can send can be told to send.** A session that can email, post or run `curl` can carry what it read anywhere, if something it read instructs it to. See prompt injection, below.
- **The weekly count, if you turn it on.** The AIOS App, from version 0.21.0, can send one ping a week that says an install ran. It is off until you turn it on, and you can change it anytime in the App's Settings. The [privacy policy](https://www.the-aios.com/privacy) lists what it sends. The framework on its own has no count.
- **What stays with you:** the framework has no server and no telemetry of its own, and it never sends your credentials anywhere by design. Tokens sit on your disk, readable by whatever runs as you.

To remove AIOS completely, see [§ Uninstall](#uninstall). To check whether your terminal commands run sandboxed, run `/sandbox` in Claude Code.

---

## What runs outside the AIOS folder

Setup wires a few hooks, a status line and the bundled skills into Claude Code. By default they go into your **global** settings (`~/.claude/settings.json` and `~/.claude/skills/`), so they are present in **every** Claude session on this machine, including ones in projects that have nothing to do with AIOS, and scheduled ones. The hooks and the status line send nothing anywhere. The two that carry your private context check where the session started and do nothing outside the AIOS folder. A page that a bundled skill opens can load something from another site (§ [What leaves your machine](#what-leaves-your-machine)).

| Piece | What it does | Where it runs | What it reads | What it writes |
|---|---|---|---|---|
| A · `inject-datetime.sh` (Windows: `inject-datetime.ps1`) | Adds the date and time to each message | Every session | The system clock | Nothing |
| D · `provenance.py --prompt` | Labels a prompt another session or a routine typed in, so it is not read as yours | Every session | Your prompt, and the list of prompts the bus sent | Nothing |
| D · `provenance.py --tool` | Labels text a connector or the web returned (mail, chat, documents, pages) as outside content | Every session | That tool result | Nothing |
| D · `provenance.py --stamp` | A note written into the vault by a session that has read outside content gets `provenance: external` and its source kinds in its frontmatter | Every session (it acts only on `.md` files inside your vault) | The session's marker, the note just written | That note's frontmatter; `~/.aios/run/provenance/<session>.json` (source kinds only) is written by `--tool` |
| D · `provenance.py --read` | Reading a stamped note labels it as outside content again | Every session | The first lines of the `.md` file read | Nothing |
| D · `provenance.py --gate` | A write into `context/observed/` by a session that has read outside content asks you first, unless `INTENT.md` says *Observed context writes* is autonomous; a write to `INTENT.md` itself always asks. A page a primary session keeps about itself (`soul-{name}.md`) has its own rule, below | Every session (it acts only on your vault's `observed/` folder) | The session's marker, `INTENT.md`; for a `soul-` page also `USER.md`, the page, the last week's daily notes and this session's transcript | Nothing |
| D · `bus_log.py` | Records a fingerprint of each request written to the spawn inbox, so `provenance.py` can recognise it | Every session (it acts only on writes into `~/.aios/spawn-inbox/`) | The file being written | `~/.aios/bus-sent.jsonl` |
| E · `floor-at-start.py` | Gives a new session your trust contract and recent learnings | **AIOS folder only** | Your vault's `context/` and `INTENT.md` | The floor file in the vault's `.aios-run/floor/` |
| F · `model-switch-log.py` | Notes when a session's model is changed under it | Every session | The switch event | `~/.aios/model-switch.jsonl` |
| G · `suggest-agent-hint.py` | Points a session at the agent a request fits | **AIOS folder only** | Your prompt and the agents' names and keywords | Nothing |
| C · `guard-venture-mount.py` (once a company is mounted) | Stops edits to a company folder that is a synced copy | Every session (it acts only on paths inside your vault's `ventures/`) | The path being edited | Nothing |
| S · `redact-output.py --guard` | Refuses a write whose new content holds the redaction placeholder, so a redacted value is never written back over the real one | Every session | The text about to be written | Nothing |
| S · `redact-output.py` | Replaces a value shaped like a token or key in a tool's output before the session sees it, so it stays out of the conversation and its transcript | Every session | That tool output | Nothing (it never prints or keeps a value) |
| V · `avatar-board.py` | Draws your primary session's card in the App. Only on a computer where you turned a face on | Every session; it stops at once in any but that one, unless the card shows your other sessions too | Your message, the tool and its input reach it and aren't kept; it uses the session id, the tool's name and the notification's type, and the pictures in `vault/02 - assets/avatars/` | `~/.aios/boards/<session>/`, `~/.aios/.<session>-board-state`, and `~/.aios/.fleet-needs.json` when the card shows your other sessions |
| B · the status line, `context-monitor.py` | Shows context and quota at the bottom of the terminal | Every session | The status data Claude Code passes it | Usage and cost caches in your Claude config folder |
| The skills | Lets a session load the AIOS skills by name | Every session (a skill loads only when a session uses it) | Nothing until used | Nothing |

The global default is deliberate: the date stamp and the outside-content labels protect every session, not only the ones in your vault. **To keep AIOS inside its own folder**, set `- **Where AIOS runs:** AIOS folder only` in `USER.md` § Settings, then run `python3 ~/aios/hooks/install/install-settings.py --apply` and `bash ~/aios/skills/setup.sh` (Windows: `skills/setup.ps1`). The hooks and the status line then go into the AIOS folder's own `.claude/settings.json` and the skills into its `.claude/skills/`, and the AIOS entries are removed from the global ones (the settings file is backed up first). Sessions started anywhere else get none of them. `/aios:update` reads the same setting, so it never puts them back globally. Transcript retention (`cleanupPeriodDays`) is a machine-wide setting and stays in the global file either way.

What changes then: a session started anywhere else (a scheduled `claude -p` job, a session in another project, a session the App or Glass opens in another folder) runs without the date stamp and the outside-content labels. Workers started with `spawn` or through the spawn inbox start in the AIOS folder, so they keep them.

---

## Raise the defenses: `/aios:defenses`

The first answer to "how do I make it safer?" is one command. **`/aios:defenses`** shows the level actually in force, **Standard** or **Raised**, read from Claude Code's live settings. **Standard is the level for every day.** Raise it when you want commands limited in every session for a while, and lower it after. It changes the level, up or down, only after listing what you get and what you give up, looked up on your own computer, and asking. **Raised** runs shell commands in Claude Code's sandbox, hides the credential files listed under [Uninstall](#uninstall) from them, write-protects the code that runs outside the sandbox (the AIOS's hooks, connectors, plugins, `.claude/` and git hooks), and blocks a short list of common accidents. With the AIOS's own connectors, Claude asks before it sends email or shares files from your Google account, or posts in Slack or the Forum. **What it does not confine:** Claude's own file and web tools, which can read and change files and open web pages, MCP servers, Claude Code hooks and the App's own processes run outside the sandbox, and the deny list catches accidents rather than guaranteeing anything. Raised limits what commands can do. It is not a lock against a session that sets out to get around it. The sections below are the why behind each part.

**For one thing you don't trust, open a protected session instead.** The App's **Open a protected session**, or `python3 ~/aios/hooks/install/defenses.py --protected-session --open` in a new terminal window, starts one session in its own folder, `~/aios-protected`, and changes nothing for the others. Commands there have no internet. They can't read the usual key files, terminal startup files, shell history, keys already loaded when it starts, the AIOS, the session bus, Claude Code's own folder (`~/.claude`: past conversations, settings, and its copy of your terminal's aliases and functions), or the temporary folder other sessions share: it has one of its own. The file tools can't leave the folder. It turns off every connector tool and Claude Code's built-in chart plugin, and has no web tools and no way to message another session. Of the settings files on your computer it loads only its own, and none of the hooks, `CLAUDE.md` or skills in the folder, so a stranger's project can't configure it. **What it does not do:** commands there can still read your other files, a key kept in one of them included, what Claude reads goes to Claude, a line you type after `!` runs outside the sandbox, and the same conversation reopened by hand with `claude --resume` has none of this protection. If you use Claude Code with an API key, it may ask you to sign in here, because no key comes along. It needs Claude Code 2.1.257 or later. It is tested on macOS, not yet on Linux or WSL2, and it doesn't work on Windows itself.

## The one thing to understand first

AIOS gives an AI session three things at once: **a large persistent memory of you**, **credentials that act as you**, and **the ability to run commands on your machine**. Each is ordinary on its own. Together they make something unusual, and the honest way to say it is:

> **You are configuring a privileged colleague whose judgment can be influenced by anything it reads.**

That last clause is the part with no clean fix. If a session reads an email, a web page, a PDF, a shared document or a GitHub issue, that content can contain instructions aimed at the session. This is called **prompt injection**, and the important question is not *"can a malicious email read my Drive?"* — it is ***"can the session that read the malicious email then call a tool that reads my Drive?"***

With these connectors, the answer is yes. That is not a defect being hidden from you; it is the shape of every agentic system, and the reason the rest of this document exists.

**And what happens to the label once something is saved?** AIOS's value is a memory that persists, which makes the vault the highest-leverage place for injected text to land: written once, obeyed in every later session. So the outside-content label does not end with the session that read the source (#350). A session that has read an email, a web page, a document or another agent's message stamps any note it writes into the vault with `provenance: external` and the kinds of source; a later session reading that note is told again that it holds outside content; the context floor marks a stamped `observed/` file, the one folder every session loads as your own context; and a write into `observed/` by such a session asks you first, unless `INTENT.md` makes those writes autonomous. The stamp is sticky: editing the note never removes it, only you do, by hand. A write to `INTENT.md` by such a session always asks, because `INTENT.md` holds the switch that lets `observed/` writes through, and changing it is the first thing an injected instruction would try. **One page in that folder has its own rule:** `soul-{name}.md`, which a primary session writes about itself and reads whole at every start. A line about its own days goes in without a question, also when the session has read outside content and whatever `INTENT.md` says. A line it takes from outside text is one it must ask you about first; that part is an instruction to the session, because no program can tell where a sentence comes from. What a program can tell is always asked: a new line with a link, an address or a command; one that shares eight words in a row with something the session got from outside, pasted text included; one that was waiting for your yes; a write to a page that isn't the session's own, or that you deleted; and a write that takes the label off. When the session has read outside content and that can't be checked, you are asked. A sentence retold in other words passes, so at the close the session shows you each line it added. The page gives no permission, a line printed above it says so every time, and a run with no person in it never gets it. `Soul: off` in `USER.md` turns the page off. **The limits, plainly:** only Claude Code's Write, Edit and MultiEdit tools are stamped and gated. A shell command that writes into the vault (a redirection, `cp`, `sed -i`) is neither, and neither is a connector that writes into it; a session can delete its own marker in `~/.aios/run/provenance/`, and outside content read through a shell command (`curl`) is not noted at all. Like the labels, this informs the model and narrows the accidental path; it is not a lock.

**Concretely, what reduces it.** Not one of these is something AIOS switches on for you. They are the levers *you* hold, which is the point — and they are in the order that matters most.

- **Be wise in the models you use.** A model's own refusal behaviour **is one of the controls**, and no permission setting substitutes for it. See below.
- **Scope your connectors to what you actually need.** A server that was never connected cannot be talked into anything. You choose which Google services to enable (the table below), and a worker can be started holding only the servers it needs — `spawn --profile <name>` loads just those, which is about blast radius rather than saving tokens.
- **Define your autonomy levels deliberately** in [`INTENT.md`](./INTENT.md) — and read § *Governance is not enforcement* below before trusting them, because that file shapes behaviour while Claude Code's permission system is what compels it.
- **If you are going to leave it genuinely autonomous, point it only at places you trust.** Autonomy is fine. Untrusted input is survivable. **The combination is the problem** — an unattended run has nobody present to answer a prompt, and silence must never count as yes. Poisoned sources are worse than they sound: the corruption sits *upstream* of the model, so the model cannot detect it.
- **Keep the identity that *reads untrusted content* separate from the identity that *holds credentials*.** This is the structural fix for the paragraph above, rather than a mitigation of it.
- **Use a scoped bot rather than your own account wherever a bot can do the job on its own.** A bot misbehaving is a contained incident; *you* misbehaving is a message your colleagues believe came from you.
- **Know what the git hooks cannot do.** The pre-push hook keeps a vault's history going only to its declared private remote (`aios.vaultRemote`), but `git push --no-verify` skips every hook by git's design, a clone whose `core.hooksPath` is not `hooks/git` runs none of them, and `aios.vaultRemote` is plain git config that anything able to run git as you, an agent included, can change. They catch accidents; the boundary is your remote's own settings.
- **Turn on your remote's force-push protection for `main`** (GitHub: a branch rule that blocks force pushes). AIOS's `pre-push` hook makes an agent stop and ask you before a force push or a branch deletion, but an agent can re-run with the override once it has your yes, and a hook only exists on machines that installed it. The remote's rule holds for every machine and every session. Deleted files need no lock: each commit says how many it deletes, and git keeps the undo.
- **Read [`FORTRESS.md`](./FORTRESS.md)**, whose whole subject is limiting blast radius.

**Why the model you run belongs on a security page at all.** When a malicious document instructs a session to paste a credential somewhere, the thing that declines is **the model** — not a setting, not a permission prompt, and certainly not this document. That behaviour differs between models, and AIOS cannot supply it on their behalf.

AIOS is built around Claude Code, and a **spawned worker** is always a Claude model: `spawn` passes its model argument straight to the `claude` binary. But the repo also ships [`AGENTS.md`](./AGENTS.md) for other tools that read that convention, and the desktop app **opens terminals** — whatever CLI you run inside one is what is actually running, whoever made it. So which model holds your credentials is a live choice, not a default.

When you genuinely need another model family, call it as a *tool* — text in, text out, no credentials, no vault writes. [`MODEL-ROUTING.md`](./MODEL-ROUTING.md) draws that boundary and explains the privacy trade.

---

## Whose identity each surface acts as

This is the column most tools never show you, and it matters more than the permission list.

| Surface | Acts as | What that means |
|---|---|---|
| **Slack** | **You.** Not a bot. | Messages post under your name. Authentication is a `xoxc-`/`xoxd-` token pair **extracted from your Chrome session**, so the session holds your full interactive Slack identity — every channel and DM you can see. A dedicated Slack app with explicit scopes is the safer pattern for a work account, and AIOS does not currently ship one. |
| **Browser automation** | **You, on any site you are logged into.** | `mcps/playwright-mcp/cookie_import.py` decrypts your Chrome cookie store through the macOS Keychain and writes live session cookies to `auth/<site>.json`. The importer knows Substack, LinkedIn, X and Paragraph out of the box: given site names it imports those, and with none it imports all four. Each file holds only its site's own cookies (that site's domains and their subdomains), readable by you alone; before the fix for GHSA-9w4x-x588-8mmx a file could also hold other sites' sessions. Anything with a valid cookie can be acted on — including services with no formal integration. |
| **Google Workspace** | You — across the services *you* enable | Calendar, Tasks, Drive, Docs, Sheets, Slides, Gmail, Contacts, Forms are available; **you choose which to turn on**, and Chat ships off by default. Apps Script is deliberately excluded as too broad. Fewer enabled is a smaller surface, and that choice is yours at setup and after. |
| **GitHub** | Your token's scopes | Whatever you granted the PAT. |
| **The vault + shell** | Your user account | A session can read, write, commit, push, and run commands as you. |

**Why the Slack and browser rows deserve a second read.** An AI service identity that misbehaves is a contained incident. *Your* identity misbehaving is a message your colleagues believe came from you. That distinction is worth more than any permission toggle.

**One mitigation costs nothing and helps a lot:** use a **separate Chrome profile** containing only services you intend an agent to reach. `cookie_import.py` reads whatever profile it is pointed at — so what it *cannot* see is decided by which browser you log into.

---

## Where credentials live

Locally, on your machine. The framework has no server of its own and sends your credentials nowhere.

- `~/.claude.json` — MCP configuration and some credentials
- `~/.google_workspace_mcp/credentials/` — Google OAuth tokens
- `mcps/playwright-mcp/auth/*.json` — live session cookies (**gitignored**, `.gitignore:41`, so they are never committed)
- `~/.zshrc` or a dedicated secrets file — API keys

**What "local" does and does not mean.** It means no third party receives them. It does **not** mean hardware-isolated: **any process running as your user can read these files.** That is true of most developer tooling and worth knowing rather than discovering.

**Claude Code's sandbox does not change that by default.** Sandboxed Bash can read these folders unless each one is named in the sandbox's `filesystem.denyRead`, and a `Read(...)` deny rule in `permissions` does not stop it. If a headless job runs `Bash` under the sandbox, list every folder above in a settings file only that job loads, not in your interactive settings: [`MODEL-ROUTING.md`](./MODEL-ROUTING.md) § Verify an id before you trust it has the settings and why.

---

## The update model, stated without euphemism

**`/aios:update` pulls framework code from GitHub and applies it**, and some updates include installer scripts that write outside your vault — to `~/.zshrc`, `~/.claude/` or `~/Library/LaunchAgents/`. `/today` and `/close-day` run the update automatically when your vault is behind. **Files apply on their own; anything that executes asks you first.** That includes the scripts that **run by themselves**: every hook and the status line your Claude Code settings run, and the `hooks/` files they load. So do your git hooks, the MCP servers registered from your vault, and the update's own instructions. An update that changes any of them shows you the diffs and waits for your answer; with nobody present the whole update waits, and the next `/today` tells you. What decides is the copy already installed on your machine, never the incoming one. One honest exception: the update that first ships this check runs under the instructions installed before it, so on that one run only the fixed list of hooks, MCP server code and this spec is held. That list includes the check itself, so until you approve that first hold, every later update also stays on the fixed list.

Updates arrive as **git commits you can read** — every change is in the public history, and your session can show you any of them. Cryptographic signature verification is not part of that path today; if you would rather approve each update yourself before it applies, the `### /aios:update` personalization at the end of this section gives you exactly that.

**Automatic updates are ON by default, and that is a deliberate choice** — a framework that silently rots because nobody updated it has its own failure mode. What was *not* acceptable was doing it without telling you. So:

**1. Every session asks before running anything that writes outside your vault** — and it asks with evidence rather than reassurance. It reads the actual script from the downloaded copy and tells you what it found:

> *"This update changes one installer: `hooks/claude-identity/install-wrappers.sh`. It writes to `~/.zshrc`. It's the same script that ran on your last 11 updates; 3 lines changed — here they are. Run it? [y / n / show me the whole file]"*

Specificity is what makes that calm. **"This is safe" is calm and unfounded**, and a session is instructed never to say it — the entry supplies *what* and *why*, the diff supplies *whether*. A new installer always asks. And a diff you can see is a diff an attacker has to survive, which is a real control where a reassurance is not.

**2. You can ask, any time, in plain language.** *"What will this update run?"* · *"Show me what changed in that script."* · *"What can the Slack connector actually do?"* Your session has the downloaded diff in front of it and will answer from the file, not from a claim about the file.

**3. You can turn it off, permanently, in one line.** In your `USER.md`:

```
- **Automatic updates:** no
```

With `no`, `/today` and `/close-day` will **tell you** you are behind and never act on it. To review every update before it applies, add this to `USER.md` → `## Command personalizations`:

```
### /aios:update
Never auto-apply. Show me the changed-file list and the diff of any script
that would be executed, then wait for my go-ahead.
```

**For a machine holding corporate credentials, that review-first posture is the one we would recommend** — along with an internal mirror pinned to a reviewed commit, which AIOS does not provide and which you would operate yourself.

---

## Third-party code: what is reviewed, and what is not

**AIOS ships with bundled MCPs, some written by other people.** The split below is not who wrote them — it is **where the code lives**: fully inside this repo, where you can read it now, or resolved from a registry when it launches, where you cannot. That distinction cuts across authorship, and it is the one you can act on. `unpinned` rows appear where true — a table listing only the reassuring rows converts an unknown into a false assurance.

Pinning policy and the connect-time disclosure rule: [`mcps/_index.md`](./mcps/_index.md). Enforced by `tests/lint-mcp-pinning.py`.

### Code that lives inside AIOS — readable in this repo right now

Five of these are AIOS-built (`playwright`, `pdf-generator`, `spotify-dj`, `nano-banana`, and the Google Workspace helper); `notebooklm-mcp` is vendored whole from an open-source upstream, with the exact commit recorded in a `.upstream-sync` file beside it. Either way **the code is here**: read it, or ask your session to walk you through any part of it.

| Server | Code in this repo | What it reaches · stores | Status |
|---|---|---|---|
| `playwright-mcp` | 166 loc | **Decrypts the Chrome cookie store via Keychain**; writes live cookies to `auth/*.json` (gitignored). No network of its own. | **reviewed 2026-11-23** (each cookie now kept only for its own site; files owner-only) · `browser-cookie3==0.20.1` pinned (was undeclared) |
| `notebooklm-mcp` | 94 loc · **vendored** from `teng-lin/notebooklm-py` | Drives a real browser against `notebooklm.google.com` using your Google session; saves `~/.notebooklm/storage_state.json`. | reviewed 2026-09-15 · `playwright==1.58.0` |
| `pdf-generator-mcp` | 163 loc | Local only — runs headless Chrome over a temp file to render PDFs. No credentials, no network. | reviewed 2026-09-15 · `mcp` pinned |
| `spotify-dj-mcp` | 141 loc | Spotify via `spotipy`, OAuth to `127.0.0.1:8888`, keys from env. | reviewed 2026-09-15 · `mcp`, `spotipy` pinned |
| `nano-banana-mcp` | 82 loc | Google GenAI image generation; `GEMINI_API_KEY` from env; writes images into the vault. | reviewed 2026-09-15 · `mcp`, `google-genai` pinned |
| `google-workspace-mcp` (helper) | 83 loc | Stdlib only. Reads a local debug log, writes an OAuth consent URL into `auth_link.html`. **The server itself is third-party** — see below. | reviewed 2026-09-15 |

### Code that lives outside AIOS — resolved when it launches

These folders hold configuration and documentation; **the program that actually runs is fetched from npm or PyPI at launch.** A session discloses the resolved version and what the package declares before connecting one.

⚠️ **A vendored copy is only worth reading if it is what runs.** `slack-mcp` posts to Slack *as you*, and until 2026-09-25 the repo held a 3.2.5 copy while every registration ran whatever npm published (5.0.0 by then). It now carries the complete published `@jtalk22/slack-mcp@5.0.0` package, byte for byte, and every registration pins that same version — so reading `mcps/slack-mcp/` is reading what executes. Its two dependencies are `^`-ranged and resolve at launch; the pin narrows the unpinned surface to them, it does not remove it. `tests/vendored-pins.test.sh --upstream mcps/slack-mcp` proves the copy against the published package.

| Server | Source | Status |
|---|---|---|
| `atlassian-mcp` | `uvx mcp-atlassian==0.23.1` at runtime | **pinned** — the version verified against a live Jira, 2026-09-25 |
| Google Workspace server | `uvx --from workspace-mcp==2.8.0 workspace-mcp` | **pinned** to 2.8.0, a fixed version: PyPI's latest (published 2026-11-29), MIT, running against a live account on a maintainer machine. **Not code-reviewed**, and its dependencies (`fastmcp`, `google-api-python-client` and ten more) are `>=` ranges that `uvx` resolves. `/aios:update` moves a floating registration to the pin, keeping its OAuth environment |
| `obsidian-mcp` | `npx -y @bitbonsai/mcpvault@0.19.0` | **pinned** to 0.19.0: the maintained successor of `@mauricio.wolff/mcp-obsidian` (renamed on npm), one maintainer, MIT; no install scripts in its 82 packages, verified registry signatures, SLSA provenance on 0.19.0 (checked 2026-12-14). **Not code-reviewed in full**, and its `^`-ranged dependencies (`@modelcontextprotocol/server`, `gray-matter`, `yaml`) are not pinned. `/aios:update` moves a `@latest` registration, and one on the old package at 0.8.2 or floating, to the pin |
| `stitch-mcp` | `npx @_davideast/stitch-mcp` | **unpinned** — resolved from the registry at launch, so a session discloses the version and what it declares before connecting it |
| `slack-mcp` | `npx -y @jtalk22/slack-mcp@5.0.0`, the same package vendored in `mcps/slack-mcp/` | **pinned** (dependencies `^`-ranged) — acts as you in Slack |

**Why one row still says `unpinned`.** A pin is written only once the version has been verified running, because **a guessed pin is worse than a recorded gap** — it reads as a verified version and is not one. Atlassian and Slack left the list on 2026-09-25, each pinned to the version smoke-tested against a live account; the GitHub server was retired the same day rather than pinned. Google Workspace left it on 2026-11-30 (#454); Stitch stays, because no maintainer machine runs it, so there is no version to call verified-running yet. It stays tracked in the lint's `KNOWN_UNPINNED` ratchet: an entry leaves by being pinned, never by being deleted, and any *new* unpinned invocation fails the build.

Two of the original six were invisible to that lint until this section was first written. `mcps/setup.sh` probes reachability with `npx -y <pkg> --help` and `uvx <pkg> --help`, and the lint skipped any line containing `--help` as documentation — but a `--help` probe downloads and executes whatever the registry publishes, exactly like a real launch. **An escape hatch wide enough to hide a real invocation is not a false-positive fix; it is a blind spot.**

**What `reviewed` claims, precisely:** someone read those lines on that date and this table describes what they do. It does **not** claim a later version behaves the same — that is what pinning is for, and pinning gives **reproducibility**: the code you ran yesterday is the code that runs tomorrow.

---

## Governance is not enforcement

[`INTENT.md`](./INTENT.md) records how much autonomy you want per domain. **Adherence to it is soft** — it shapes behaviour, it cannot compel it. Hard limits come from Claude Code's own permission system, and a headless run needs `--permission-mode` beside any tool allowlist or the allowlist is advisory (`CLAUDE.md` § Spawning Sessions, measured).

**AIOS's defaults favour capability, and tightening them is something you do deliberately.** A reasonable critique is that this is backwards — that secure defaults should be the baseline and autonomy the conscious opt-in. If your machine holds credentials that matter, treat [`FORTRESS.md`](./FORTRESS.md)'s containment rungs as the starting point rather than the advanced chapter.

---

## What is already in place

These are the controls you inherit without configuring anything — worth knowing, because most of them are invisible when they work.

- **Secret-shaped values in tool output are replaced before a session sees them** (`hooks/security/redact-output.py`, #356): a key or token a session reads by accident, in a file or a command's output, reaches neither the model nor the transcript; the session sees `[REDACTED: looks like …]`. It is a heuristic, not a boundary: it knows the shapes in the commit scanner's pattern list, and a secret in any other shape, or one a tool splits or encodes, passes.
- **AIOS never sends your credentials anywhere.** The framework has no server and no telemetry of its own. A session that reads a token file does send it to Anthropic as model input, like anything else it reads; § [What leaves your machine](#what-leaves-your-machine) lists what goes out.
- **Live session cookies are gitignored** (`.gitignore:41`) — they cannot be committed by accident, which is the realistic way such a file leaks.
- **Credential-leak checks run in CI** on every change, plus a personalization guard that fails the build if operator-specific content reaches canonical.
- **Vendored MCPs record their upstream** in a `.upstream-sync` file (repo, commit, date), so what was taken and when is auditable.
- **Dependency pins exist and are now enforced** — `tests/lint-mcp-pinning.py` fails the build on any new unpinned invocation.
- **The desktop app is Developer-ID signed and Apple-notarized**, with signature verification in its updater and signed-build verification in CI before publishing.
- **[`FORTRESS.md`](./FORTRESS.md) documents a six-layer containment architecture** for running autonomous agents — network isolation, ecosystem lockdown, SSH hardening, permission gates, one-way data flow, recovery. It also states the thing most such documents omit: *a second machine does nothing about badly scoped credentials.* Isolation limits blast radius; it does not fix authorization.
- **[`INTENT.md`](./INTENT.md) says plainly that its own adherence is soft** and that hard limits require Claude Code's permission system. A governance document that admits it is not enforcement is doing its job.
- **Private disclosure process** — see the org-level SECURITY policy.
- **Stars are not a security signal.** A star helps people find a project; it says nothing about whether it is safe. What to check instead is this file: protected `main`, the CI checks, pinned connectors, and the code itself.

**If any of this rules AIOS out for your machine, that is a legitimate conclusion. With great AI powers come great AI responsibilities. This is why AIOS is designed to be *yours* — so you can always decide what to connect, and what to leave out of reach of your AI.**


---

## Uninstall

How to remove what AIOS adds. Do it in this order, and do the last step even if you skip others: **deleting a file never revokes access, only the provider can.** `/aios:uninstall` walks it on your machine: it inventories what is present, shows each removal and runs it only on your yes, and backs up the vault before touching it. Nothing below should be deleted without you seeing it first.

1. **Quit the AIOS App** and remove it (macOS: drag `AIOS.app` to the Trash; its settings live in `~/Library/Application Support/AIOS`; on Windows and Linux, the App's own uninstaller and its settings folder). Remove the **AIOS Glass** extension from your editor if you installed it.
2. **Remove the Claude Code wiring.**
   - In `~/.claude/settings.json`, and in the AIOS folder's own `.claude/settings.json` if you kept AIOS inside its folder: the hooks whose commands name `aios/hooks/`, the `statusLine` if it runs `context-monitor.py`, and `cleanupPeriodDays` if AIOS set it. Every installer run that wrote the file left a backup beside it (`settings.json.bak-aios-<time>`); the oldest is your file from before AIOS, if the installer made the first change.
   - The plugin: `claude plugin uninstall aios@the-aios`, then `claude plugin marketplace remove the-aios`.
   - The skills AIOS linked into `~/.claude/skills/` (or the AIOS folder's `.claude/skills/`): the links that point into your AIOS checkout's `skills/` folder.
   - The MCP servers AIOS registered in `~/.claude.json` (`claude mcp list` shows them; `claude mcp remove <name>` removes one), and the folder trust for `~/.aios/run` in the same file.
   - **Your session transcripts** in `~/.claude/projects/` hold everything your sessions read, mail included, and AIOS asked Claude Code to keep them for years. Delete the ones you no longer want, and remove `cleanupPeriodDays` so the default applies again.
3. **Remove the shell wiring.** In `~/.zshrc` or `~/.bashrc` (Windows: your PowerShell `$PROFILE`), delete the blocks between `# ==== claude-spawn-wrappers` and `# ==== END claude-spawn-wrappers ====`, and between `# ==== claude-primary-session` and its `END` line, **and any API keys you exported there**. Remove `~/.local/bin/aios-commit` (Windows: `~/bin/aios-commit.cmd`) and the `~/aios` link if you made one.
4. **Stop background jobs.** The quota watcher keeps rotating Claude accounts until it is removed.
   - macOS: `launchctl list | grep claude-quota-watch` finds it (it may carry your organisation's name instead of `com.aios`); `launchctl unload` its plist in `~/Library/LaunchAgents/`, then delete the file.
   - Linux: `systemctl --user disable --now aios-claude-quota-watch.timer`, then delete the `.service` and `.timer` files.
   - Windows: `pwsh -File hooks/claude-identity/install-quota-watch.ps1 -Uninstall`.
   - Any Slack token-refresh job you set up from `mcps/slack-mcp`.
5. **Remove local state:** `~/.aios/` (the spawn inbox, surfaces, boards, run folders, bus logs).
6. **Remove credentials on disk:**
   - `~/.google_workspace_mcp/` and `~/.workspace-mcp/` (OAuth state and downloaded mail attachments);
   - `~/.slack-mcp-tokens.json` (the live Slack tokens), `~/.slack-mcp-meta.json`, `~/.slack-mcp-workflows.json`, and on macOS the Keychain items named `slack-mcp-server` (Keychain Access, search for it);
   - `~/.config/aios-secrets/`;
   - the browser cookies imported for the Playwright connector, under `mcps/playwright-mcp/auth/` inside the vault;
   - the extra Claude accounts used for switching: `~/.claude/identities/` and the `~/.claude-acct-*` folders;
   - `~/.notebooklm/` (a signed-in Google browser session), `~/.claude/spotify-cache.json`, `~/.stitch-mcp/`;
   - any other token or session file a connector created; each connector's README in `mcps/` names its own.
7. **Decide about your vault.** `~/aios` holds your notes and their history, and its remote is your backup. It is yours, not the framework's: keep it, archive it, or delete it, but only on purpose. If you keep it, the cookie files in step 6 are inside it.
8. **Revoke access at every provider (required).**
   - Google: your account's *Third-party apps & services* page; remove each AIOS connector. If you used NotebookLM, also sign that browser session out (*Your devices* in the Google account).
   - Slack: sign out the session the connector used, or revoke the app.
   - GitHub: delete the personal access tokens and OAuth apps you made for it.
   - Each site whose cookies you imported (Substack, LinkedIn, X and the like): sign out everywhere.
   - Claude: sign out each account you added for switching.
   - Any other connector: its own *connected apps* page.

   Until this step is done, a copied token or cookie keeps working.
