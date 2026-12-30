---
tags:
  - aios
  - command
  - mcps
  - setup
description: Guided MCP setup — walks you through tokens + zshrc + register + verify for every bundled MCP.
allowed-tools: >-
  Bash(bash mcps/setup.sh*), Bash(claude mcp*), Bash(source*), Bash(grep*),
  Bash(open*), Bash(curl*), Bash(uvx*),
  Bash(uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/install/connector-readiness.py),
  Read, Edit, Write, Grep
---

# /mcps-setup — Guided MCP Setup

You are walking the user through setting up the bundled MCPs in this vault. The goal: get every MCP they need working, end-to-end, without them having to figure out which tokens, which URLs, which commands. You handle all of it conversationally.

## When to use

First-time setup of the bundled MCPs, or when adding a new MCP. Walks you through tokens + zshrc + register + verify, one MCP at a time with opt-in per MCP. Always say 'want this?' — never assume the operator needs every integration.


## Guiding principles

- **One MCP at a time.** Don't dump 10 URLs on the user. Serialize.
- **Always ask "want this?" per MCP.** Every MCP section opens with an opt-in question: "Do you want [service] for [purpose]? (y/skip)". Never assume — a user may not use Atlassian, may not care about music control, may not need design tools. Respect their time; don't walk them through tokens they'll never use.
- **"Already working" means the BUNDLED version is working — not a remote equivalent.** When checking `claude mcp list`, treat an MCP as "already working" ONLY if the bundled entry (e.g., `atlassian: ~/aios/mcps/atlassian-mcp/run.sh ✓ Connected`) is shown. A `claude.ai Atlassian` entry shown as ✓ Connected does NOT count — that's the remote-hosted one we're replacing. The policy is **local over remote**: bundled authenticates independently of the Anthropic OAuth grant, survives account switches, and lives in the vault. Always proceed with setup if only the remote variant is active, and at the end instruct the user to disable it at claude.ai → Connectors.
- **Validate before trusting.** After each token, make a real API call to that service. If it fails, surface the exact error and let them retry.
- **Never echo tokens back.** When the user pastes a value, treat it as opaque. Confirm receipt by counting characters (`"token accepted — 40 chars"`), not by printing it.
- **Write the token to `~/.zshrc` atomically.** Use the marker-block pattern (see below) so re-running this command regenerates the block without duplicating vars.
- **Bundled only.** If the user has a `mcp__claude_ai_*` equivalent active for a service we've set up bundled, flag it for disable at claude.ai → Connectors at the end.

## The marker-block pattern for `~/.zshrc`

Manage all MCP env vars inside this block:

```
# === BEGIN MCP CREDENTIALS (managed by /mcps-setup) ===
export GEMINI_API_KEY="..."
export ATLASSIAN_URL="..."
export ATLASSIAN_USERNAME="..."
export ATLASSIAN_API_TOKEN="..."
export SLACK_XOXB_TOKEN="..."
export SPOTIFY_CLIENT_ID="..."
export SPOTIFY_CLIENT_SECRET="..."
export SPOTIFY_REDIRECT_URI="http://127.0.0.1:8888/callback"
export STITCH_API_KEY="..."
# === END MCP CREDENTIALS ===
```

On every run: read `~/.zshrc`, if the block exists, replace it; if not, append. **Never** scatter `export` statements across the file — always inside this block. This makes `/mcps-setup` safely re-runnable.

## Steps

### 1. Do NOT bulk-install anything

**There is no upfront install step.** Dependencies are installed per MCP, *after* the operator
says they want that one — never before. `bash mcps/setup.sh` with no arguments installs all ten
bundled MCPs: multiple Chrome-for-Testing downloads, several venvs, minutes of output in which
a long download is indistinguishable from a hang and one failure reads as a crash. A newcomer
watching that cannot tell whether setup finished, stalled or broke — and an operator who wanted
two MCPs paid for ten. Worse, it inverts this command's own premise: it asks "want this?" *after*
having already installed everything.

So the sequence is: inventory (step 2) → ask (step 3) → **install just that one** with
`bash mcps/setup.sh <name>` → auth → register → verify. `bash mcps/setup.sh --list` shows what
is available. An operator who genuinely wants everything can still run it bare, but that is
their explicit choice, not this command's default.

### 2. Inventory: what's already bundled and working?

- `claude mcp list` → parse output carefully:
  - **BUNDLED entries** look like `atlassian: ~/aios/mcps/atlassian-mcp/run.sh - ✓ Connected` — local paths pointing into the vault
  - **REMOTE entries** look like `claude.ai Atlassian: https://mcp.atlassian.com/v1/mcp - ✓ Connected` — URLs into Anthropic-hosted or vendor-hosted services
  - Only BUNDLED ✓ counts as "already working" for this command's purposes. Remote ✓ means "still needs bundling" — treat it as NOT working.
- `source ~/.zshrc 2>/dev/null && env | grep -E "^(GEMINI_API_KEY|ATLASSIAN|SLACK_XOXB|SPOTIFY|STITCH_API_KEY)"` → which env vars are set (only show names + lengths, never values)
- Tell the user: "Bundled + working: X, Y. Need bundled setup (may have remote-hosted version currently): A, B, C. Let's walk through them — I'll ask before each if you want it."

### 3. Walk through each MCP needing setup

For each one, follow the per-MCP flow below. **Always start with the opt-in question** — "Want [service] for [purpose]? (y/skip)". If they skip, move on silently, don't pester.

**On a yes, install that MCP's dependencies first**: `bash mcps/setup.sh <name>-mcp` (e.g.
`bash mcps/setup.sh slack-mcp`). It is idempotent, it only touches that one, and it must come
before the auth and register steps — several per-MCP flows below reference a `.venv/bin/python`
that does not exist until it runs. Say what you are doing and roughly how long it takes when it
is a heavy one (NotebookLM and Playwright each download a Chromium build), so a slow install
never reads as a hang. If it fails, say so and move to the next MCP rather than stopping the
whole walkthrough — one broken optional integration must not block the rest.

If they want it:
1. Open the token URL with `open <url>` so the user lands on the right page
2. Ask: "paste the token here when ready"
3. Validate via real API call
4. Write to zshrc (inside the marker block)
5. Register with Claude Code if needed
6. Verify via `claude mcp list` — confirm the BUNDLED entry shows ✓ Connected

### 4. After all MCPs, summarize

Tell the user:
- Which MCPs are now ✓ Connected (list them)
- Which `mcp__claude_ai_*` still appear in their list — they should disable those at `claude.ai → Settings → Connectors`
- Restart instruction: "open a new terminal (or `source ~/.zshrc`) so the env vars are live in every shell"
- Offer: "want me to smoke-test each MCP with a real tool call?"

### 5. Say what still can't fully run

Last, run the readiness check and relay what it prints, in the operator's words:

```bash
uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/install/connector-readiness.py
```

Each command names the connectors it uses in its frontmatter (`connectors:` → `required` / `optional`).
The check tests every connector with `claude mcp list` from the framework root, so a server that is
registered but failing counts as not connected. It prints which commands **can't run yet** (a required
connector is missing) and which **run, but without** something (an optional one is missing), then
*"Everything else is ready."* Pass it on as is: *"/today will plan without your calendar until Google
Workspace is connected."* Never present a missing optional connector as an error.

If its first line says it could not test live, it fell back to reading registrations. Say so: a
registered connector can still fail to start. The operator can run the same check any time.

---

## Per-MCP flow (use these specs)

### PDF Generator (no auth — just install)

- **Ask first:** "Want PDF generation (markdown → branded PDF, HTML → PDF via Chrome headless)? No auth needed, works immediately. (y/skip)"
- No tokens. Just verify pandoc + Chrome are present.
- Register: `claude mcp add pdf-generator -- ~/aios/mcps/pdf-generator-mcp/.venv/bin/python ~/aios/mcps/pdf-generator-mcp/server.py`
- Validate: confirm ✓ Connected in `claude mcp list`. That's it.

### Nano Banana (Gemini image gen)

- **Ask first:** "Want image generation (Google's Gemini image models — cover art, content visuals, mockups)? Needs a Gemini API key and paid Cloud Billing (about $0.034 a picture, free tier has 0 image quota). (y/skip)"
- **Token URL:** `https://aistudio.google.com/apikey`
- **Guidance:** "Click 'Create API key'. Pick a Google Cloud project (or let Google create one). Copy the `AIza...` key. **Important:** image generation requires billing enabled on that Cloud project — go to console.cloud.google.com → your project → Billing → link a billing account. Free tier has 0 image quota. Cost is about $0.034 a picture."
- **Env var:** `GEMINI_API_KEY`
- **Validation:** `curl -s "https://generativelanguage.googleapis.com/v1beta/models?key=<token>" | jq '.models[0].name'` — should return a model name, not an error.
- **Register:** `claude mcp add nano-banana -- ~/aios/mcps/nano-banana-mcp/.venv/bin/python ~/aios/mcps/nano-banana-mcp/server.py`

### Atlassian (Jira + Confluence)

- **Ask first:** "Want Atlassian MCP (Jira tickets, Confluence pages)? Skip if your team doesn't use Atlassian. (y/skip)"
- **Token URL:** `https://id.atlassian.com/manage-profile/security/api-tokens`
- **Guidance:** "Click **Create API token with scopes** (recommended — least privilege). Name: 'Claude Code MCP'. Expires: 1 year. Select **Jira** app, scopes: `read:jira-user`, `read:jira-work`, `write:jira-work`, optionally `manage:jira-project`. If you also need Confluence, scopes: `read:confluence-content.all`, `write:confluence-content.all`. Copy the `ATATT3...` token. (A classic full-account token also works — scoped is just tighter security.)"
- **Env vars:** `ATLASSIAN_URL` (e.g., `https://yourco.atlassian.net` — **verify the exact subdomain** — yourco vs yourco + "hq" or similar can bite you), `ATLASSIAN_USERNAME` (your login email), `ATLASSIAN_API_TOKEN` (scoped or classic).
- **Common gotcha:** the `ATLASSIAN_URL` must match your workspace's actual subdomain exactly. An incorrect URL returns HTTP 401 "Client must be authenticated" — which looks like an auth failure, but is actually "workspace doesn't exist at this URL." First step when debugging 401: re-check the URL by opening it in a browser and seeing if your Atlassian home loads.
- **Validation:** `curl -s -u "<user>:<token>" "<url>/rest/api/3/myself" | jq .emailAddress` — should return their email.
- **Register via wrapper** (keeps token out of `~/.claude.json`): `claude mcp add atlassian -- ~/aios/mcps/atlassian-mcp/run.sh`

### Slack

- **Ask first:** "Want Slack MCP? Messages post AS YOU (Chrome token extraction — same experience as Slack web). Skip if you don't use Slack with your team. (y/skip)"

**Default path: Chrome token extraction.** The user posts AS THEMSELVES — messages appear from their own name in colleagues' DMs, channels, and the message-yourself thread. Same experience as using Slack web/desktop directly. No Slack app to create, no admin approval, no env vars to manage.

Guidance to the user (one message):

> 1. Make sure you're signed into Slack in **Chrome** (not the desktop app — the web version at `app.slack.com`)
> 2. Quit Chrome completely, then re-open it. Token extraction needs a fresh Chrome launch to read the keychain.
>    `osascript -e 'tell application "Google Chrome" to quit' && sleep 1 && open -a "Google Chrome"`
> 3. Run: `npx -y @jtalk22/slack-mcp@5.0.0 --refresh-tokens` — auto-extracts your `xoxc-` (token) + `xoxd-` (cookie) from Chrome, caches to `~/.slack-mcp-tokens.json`
> 4. Verify: `npx -y @jtalk22/slack-mcp@5.0.0 --status` — should print `Status: VALID`, your user name, your team

- **Env vars:** none. Tokens live in the local file, not zshrc.
- **Register:** `claude mcp add slack -- npx -y @jtalk22/slack-mcp@5.0.0`
- **Validation:** `npx -y @jtalk22/slack-mcp@5.0.0 --status` returns `VALID`. Then `claude mcp list` shows `slack: ✓ Connected`.
- **Token refresh:** if the user logs out of Slack in Chrome or rotates their Slack password, re-run step 3. One command, no new auth.
- **What the user gets:** send messages, read threads, search, list channels, manage reactions — all acting as them. Posts appear in Slack history exactly as if they typed them manually.

**Only fall back to Option B (bot token) if** the user explicitly wants a persistent bot identity — e.g., running the MCP on a server that has no Chrome browser, or wanting messages to clearly come from an "AI OS bot" persona rather than from themselves. Rare for vault use.

#### Option B — Bot token (advanced fallback)

Creates a dedicated Slack app. Messages post AS THE BOT, not as the user. Requires Slack workspace admin rights (or admin-approval flow) to install.

> 1. `https://api.slack.com/apps` → **Create New App** → **From scratch**
> 2. App name + workspace
> 3. **OAuth & Permissions** → **Bot Token Scopes** → add: `channels:history`, `channels:read`, `groups:history`, `groups:read`, `im:history`, `im:read`, `mpim:history`, `mpim:read`, `chat:write`, `users:read`, `users:read.email`, `reactions:read`, `reactions:write` (skip `search:read` — user-token only)
> 4. **Install to Workspace** → Allow
> 5. Copy the **Bot User OAuth Token** (`xoxb-...`)

- **Env var:** `SLACK_XOXB_TOKEN`
- **Validation:** `curl -s -H "Authorization: Bearer <token>" https://slack.com/api/auth.test | jq .team`
- **Register:** same — `claude mcp add slack -- npx -y @jtalk22/slack-mcp@5.0.0`

**Precedence when both configured:** Chrome-extracted user tokens (`~/.slack-mcp-tokens.json`) win over `SLACK_XOXB_TOKEN`. Having both is fine — Chrome tokens are used, bot token stays dormant as fallback.

### Spotify DJ (optional)

- **Ask first:** "Want Spotify DJ MCP (music playback control — play, pause, next, volume, search)? Requires Spotify Premium. (y/skip)"
- **Setup URL:** `https://developer.spotify.com/dashboard`
- **Guidance:** "Create a new app. Redirect URI must be exactly `http://127.0.0.1:8888/callback`. Enable the Web API. Copy both Client ID and Client Secret."
- **Env vars:** `SPOTIFY_CLIENT_ID`, `SPOTIFY_CLIENT_SECRET`, `SPOTIFY_REDIRECT_URI` (default `http://127.0.0.1:8888/callback`).
- **Validation:** client credentials flow — `curl -s -X POST https://accounts.spotify.com/api/token -d "grant_type=client_credentials&client_id=<id>&client_secret=<secret>"` — should return an access_token.
- **Register:** `claude mcp add spotify-dj -- ~/aios/mcps/spotify-dj-mcp/.venv/bin/python ~/aios/mcps/spotify-dj-mcp/server.py`

### Stitch (Google AI-native design → code)

- **Ask first:** "Want Stitch MCP (Google AI-native design → production HTML — generate UI screens from natural language)? (y/skip)"
- **Token URL:** `https://stitch.withgoogle.com/` → profile → **API keys** → create key
- **Guidance:** "Sign in with your Google account. Create an API key labeled 'Claude Code MCP'. Copy the `sk_stitch_...` value."
- **Env var:** `STITCH_API_KEY`
- **Validation:** stdio smoke test — the proxy logs `Connected to Stitch, discovered 12 tools` when the key is valid. A bare `npx -y @_davideast/stitch-mcp proxy </dev/null` that exits with the Google API error means the key is wrong or missing.
- **Register:** `claude mcp add stitch -- npx -y @_davideast/stitch-mcp proxy` (reads `STITCH_API_KEY` from env at launch — keep it in the marker block, not in args)
- **Bonus — seed a known design system:** by default, Stitch auto-invents a design system per project. To generate screens in a reference brand's style (Stripe, Linear, Apple, etc.), paste a pre-built `DESIGN.md` from [VoltAgent/awesome-design-md](https://github.com/VoltAgent/awesome-design-md) (69 files) into `create_design_system` → `apply_design_system` before `generate_screen_from_text`. The same files also drop into any code project root for Claude Code / Cursor — no Stitch dependency.

### Google Workspace (one-time per machine — YOU run the tooling, the operator clicks)

- **Ask first:** "Want Google Workspace (Calendar, Tasks, Drive, Docs, Sheets, Slides, Gmail, Contacts, Forms)? It's what makes `/today` and `/close-day` read your real day instead of guessing — skip only if you genuinely don't use Google. (y/skip)"
- No token to paste. OAuth browser flow.

> ⚠️ **Do NOT hand the operator a shell command, and do NOT type a `--permissions` list into this file.** Both were here and both were wrong: the list that sat in this section had drifted to six services while the connector requested nine, so following it produced a working server that 403'd on Gmail at the first call. **The permission list has exactly one home — `mcps/google-workspace-mcp/connector.json`** — and `connect.sh` derives everything from it. An operator who is asked to run a script is also being asked to get its arguments right; that is the friction this flow exists to remove, and a C-level operator is the last person who should be assembling a `uvx` invocation.

**The division of labour, and it is the whole point of this section: Google exposes no API for the consent screen or the OAuth client, so a human must click roughly six times. Everything either side of those clicks is yours.**

1. **You run** `bash ~/aios/mcps/google-workspace-mcp/connect.sh`. It creates the Cloud project and enables every API the connector needs. **Read the project id from the `AIOS_PROJECT_ID=` line**, never from the surrounding prose — that line exists so you don't parse prose that is free to change.
   - No `gcloud`? It says so and stops. Offer the operator the choice rather than deciding for them: install `gcloud` (one `brew install --cask google-cloud-sdk`, then you re-run this), or walk the console by hand via `personal-account-setup.md`. Don't install a package manager or an SDK on their machine without asking.
2. **You present only the clicks** — the three deep links the script printed, already pointed at their project, plus what each screen needs. Do not paste the script's full output at them; it also talks to you. Close with: *"Download the JSON when you create the client, then tell me you're done."*
3. **The operator clicks and downloads.** Irreducible — no API exists for any of it.
4. **On "done", you run** `bash ~/aios/mcps/google-workspace-mcp/connect.sh --finish`. Both of its arguments default: the project id from the connect run, the client from the newest `client_secret_*.json` in `~/Downloads`. It refuses a Web-type client or one belonging to a different project — so if the operator created the wrong thing you find out **here**, with the fix named, instead of weeks later as `redirect_uri_mismatch` or `403 org_internal`.
   - **If its output has an `AIOS_TEST_USER_CHECK=` line, ask before you register, and wait for the answer.** It is the one click no check can see: Google offers no API to read the consent screen's test-user list, so a consumer account left off it passes every step here and fails later, after consent, as `Error 403: access_denied`, with nothing pointing back to setup. Ask once, naming the account (or *"the Google account you will sign in with"* when the line says `unknown`): *"Is {account} on the Test users list? {the audience link --finish printed}."* On no, they add it now; it takes effect at once. A Workspace account prints no such line: it uses Internal and has no list.
   - **Later, a first Gmail or Drive call that returns `403 access_denied` right after consent** almost always means this step was missed. Send the operator to the same link before anything else.
5. **You register it** with the `claude mcp add` line `--finish` prints. It is generated from the manifest, so it carries the current permission list by construction — use it verbatim rather than composing one.
   - **`claude mcp add` writes `~/.claude.json`, which a sandboxed tool call cannot touch — and it prints success anyway.** Run it un-sandboxed, then **verify by reading the file back**, not by trusting the exit code — a registration that silently did not land looks identical to one that did.

     **Read BOTH scopes, and understand why: `claude mcp add` defaults to *local* (per-directory) scope**, so the entry normally lands under `projects["<cwd>"].mcpServers`, **not** the top-level `mcpServers`. A check that reads only the top level reports `NOT REGISTERED` on a perfectly working install — measured on a live vault whose connector was running at the time — and a session acting on that answer would re-register something that already worked.

     ```bash
     python3 - <<'PY' google-workspace
     import json, os, sys
     cfg = json.load(open(os.path.expanduser("~/.claude.json")))
     name = sys.argv[1]
     at = ["user"] if name in cfg.get("mcpServers", {}) else []
     at += [p for p, v in cfg.get("projects", {}).items()
            if isinstance(v, dict) and name in v.get("mcpServers", {})]
     print(f"{name}: {' + '.join(at) if at else 'NOT REGISTERED'}")
     PY
     ```

     Registered in more than one place is worth reporting rather than celebrating: two registrations drift independently (this is how one grew Gmail and the other did not), so tell the operator and let them pick which to keep.
6. **Tell them to **start a new Claude session** (`/exit` then `claude` again, or *Close the Session* and a new tab in the AIOS App). **Only the session** — the app, the terminal window and the editor can all stay open, and sessions already running keep working.** Also tell them the first Google tool call opens a browser once for consent. MCP tools register at session start, so it is not callable until then.

**The operator's total: one `y`, about six clicks, one download, one "done". No terminal commands.** If you find yourself about to type a `bash` line into the chat for them to run, you have taken a step that belongs to you.

### NotebookLM (interactive CLI, one-time per machine)

- **Ask first:** "Want NotebookLM MCP (turn vault content, research, or links into audio overviews / podcasts)? (y/skip)"
- No token here either. Needs `notebooklm login` which opens a browser.
- After deps installed: `source ~/aios/mcps/notebooklm-mcp/.venv/bin/activate && notebooklm login`
- Registration happens here, in this flow — not as a side effect of a bulk install that no longer runs.

### Playwright (browser-auth capability — NOT a registered MCP)

> ⚠️ **Setup-only — not a registered MCP server.** Playwright is a *capability layer* (saved browser auth via Chrome cookie extraction) that Python scripts consume on demand. There is no `server.py`, no `claude mcp add` step, no `Register:` line. The setup terminates with `cookie_import.py`. Don't pattern-match against the other MCP sections above — Playwright is structurally different. Trying `claude mcp add playwright -- … server.py` will fail with "Failed to connect" because the file doesn't exist.

- **Ask first:** "Want Playwright (headless browser automation — publish posts, scrape, screenshot, test UIs, all with your saved auth)? (y/skip)"
- Uses the same extract-from-Chrome pattern as `slack-mcp` — no separate login flow, no magic links, no per-site quirks.
- **Instruct the user:** sign in to Substack, LinkedIn, and X/Twitter in Chrome (web versions). Then run:
  ```
  ~/aios/mcps/playwright-mcp/.venv/bin/python ~/aios/mcps/playwright-mcp/cookie_import.py
  ```
- First run triggers macOS Keychain prompt — tell the user to click **"Always Allow"**.
- Script writes `auth/substack.json`, `auth/linkedin.json`, `auth/x.json` (all gitignored).
- **X caveat:** cookies log you in but Twitter's bot-detection blocks heavy interaction from Playwright. For reading timeline / loading pages it works; for posting tweets, needs `pip install playwright-stealth` (install only when X auto-posting becomes needed).
- Script validates critical session cookie per site (`substack.sid`, `li_at`, `auth_token`) — will warn if missing, telling the user they may not be fully logged in.
- Adding a new site: edit `SITES` dict at top of `cookie_import.py`, add `("sitename", (["domain.com"], "session_cookie_name"))`, re-run.
- **Consumption pattern (no MCP tools):** Claude (or you) writes Python scripts that `import playwright`, load the relevant `auth/{site}.json` as `storage_state`, and drive the browser. Examples in `mcps/playwright-mcp/README.md`. Invocation is `Bash(~/aios/mcps/playwright-mcp/.venv/bin/python script.py)`, NOT a registered MCP tool. **Setup ends with `cookie_import.py`. There is no Register step.**

---

## Rules

- **Serialize the flow.** One MCP at a time. Ask, wait, validate, move on.
- **Every token gets API-validated before persisting.** No silent failures.
- **Marker-block discipline.** Re-runs of `/mcps-setup` regenerate the block atomically — they don't duplicate env exports.
- **Never print tokens back.** Say "accepted (42 chars)", never show the value.
- **Skip silently when done.** If an MCP is already ✓ Connected with its env var set, don't pester the user.
- **End with a disable prompt.** If `mcp__claude_ai_*` tools appear in the list, tell the user exactly where to disable them (claude.ai → Settings → Connectors → per Anthropic account).

## Output

No persistent file output. This command is conversational — progress is printed to the session, and the side effects are:
- `~/.zshrc` updated with marker block
- `~/.claude.json` updated via `claude mcp add` calls
- MCP servers become ✓ Connected

If anything fails, leave the user in a recoverable state: partial progress is saved, they can re-run `/mcps-setup` and it picks up where it left off.
