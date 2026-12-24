# claude-identity

Multi-account Claude Code identity manager + quota autopilot. One tool that:

1. **Saves, restores, and rotates** between multiple Anthropic accounts (Keychain + `~/.claude.json` identity metadata). Never touches bundled MCPs.
2. **Caches** the `rate_limits` object from Claude Code by piggybacking on the statusLine process (the only surface that receives it), written to `~/.claude/rate-limit-cache.json`. After every cache write the cache writer fires `_watch.py` in the background (rate-limited to once per 30s) for fast threshold-crossing detection.
3. **Watches** that cache from a launchd agent every 30 minutes as a safety net — fires the same `_watch.py` so sessions where the statusLine pipe is broken or absent still get rotation eventually. Crosses the threshold? Rotates accounts so an overnight agent or long-running session can keep working instead of hitting the cap.

## How it works (data flow)

```
┌───────────────────┐
│  Claude Code API  │
│    responses      │
└─────────┬─────────┘
          │ rate_limits in internal state
          ▼
┌───────────────────┐       python3 context-monitor.py (renders AND writes the cache)
│    statusLine     │──────────┬──────────────────────────┐
│  fires on every   │          │                          │
│     refresh       │          ▼                          ▼
└───────────────────┘   ┌──────────────┐         ┌──────────────────┐
                        │ _cache.py    │         │ context-monitor  │
                        │ extracts     │         │ renders visible  │
                        │ rate_limits  │         │ statusline text  │
                        │ + email      │         └──────────────────┘
                        └──────┬───────┘
                               ▼
                    ┌──────────────────────────┐    fire-and-forget
                    │ ~/.claude/               │    Popen, ≤1× per 30s
                    │ rate-limit-cache.json    │────────────────────┐
                    └──────────┬───────────────┘                    │
                               │                                    │
                               │                                    │
                               ▼                                    ▼
                    ┌──────────────────────────┐   safety-net,  ┌────────────────┐
                    │ _watch.py (launchd)      │◀──every 30min──│  fast path     │
                    │ - read cache             │                │  (statusLine   │
                    │ - if stale > 30min: skip │                │  → _cache.py)  │
                    │ - if cooldown <15min:    │                └────────────────┘
                    │     skip                 │
                    │ - apply thresholds       │
                    │ - call switch if needed  │
                    └──────────┬───────────────┘
                               │
                        ┌──────┴──────┐
                        ▼             ▼
                   ┌─────────┐   ┌────────────────┐
                   │ Keychain│   │ ~/.claude.json │
                   │  swap   │   │  identity swap │
                   └─────────┘   └────────────────┘
```

**Key property:** statusLine fires multiple times per second during active use, so the cache is effectively live. The cache writer kicks `_watch.py` in fire-and-forget mode after every cache write, rate-limited to once per 30s — sub-30s detection of a rapid burn without spawning a process per render. The 30-min launchd safety net catches sessions where the statusLine pipe is broken or absent (and avoids pinning the Mac awake during sleep — the prior 60s interval kept DarkWake cycles from completing).

---

## Setup

> **For Claude (running this section during `/aios:update`):** these are instructions for *you*, the teammate's Claude session, to walk them through setup interactively. Don't dump the whole list at the user — execute one step at a time, ask the questions inline, write the files for them, run the commands. The user's job is to answer questions and confirm; your job is to do the work. Skip steps that are already done (detect state first). **Step 6 is the last automated step** — it requires restarting Claude Code, which ends this `/aios:update` session; finish step 6, tell the user to relaunch, and let them run step 7 manually.
>
> **Hard preconditions — check both before any step runs:**
>
> 1. **macOS, Linux or Windows.** The credential store is platform-detected: Keychain on macOS, the plaintext `$CLAUDE_CONFIG_DIR/.credentials.json` that Claude Code itself writes on Linux/Windows. The scheduler follows the platform too — a launchd agent on macOS, a systemd **user** timer on Linux (`aios-claude-quota-watch.{service,timer}`), and a **Task Scheduler** task on Windows (`install-quota-watch.ps1`, no elevation needed). Windows runs the same bash logic under Git Bash, which Git for Windows always ships.
>    - **On Windows, substitute step 5** (the launchd plist step) with: `pwsh -File hooks/claude-identity/install-quota-watch.ps1`, then verify with `-RunNow` and check `~\.claude\quota-watch-task.log` (empty) plus `~\.claude\quota-watch.log` (one decision line). `-Uninstall` removes it.
>    - **Two Windows caveats to state plainly when you run this:** `chmod 600` is a no-op on NTFS — the blob is protected by the user profile's ACL, the same protection Claude Code itself relies on, so nothing is weakened but nothing is added either. And a live two-account swap has not been run on Windows against real credentials; `test-identity-cycle.sh` covers the full cycle against a fabricated config dir, and `claude-switch` always writes `.claude.json.bak-claude-switch` before touching anything, so the first real rotation is a verification step rather than a leap.
>    - If `uname -s` is none of `Darwin`, `Linux`, `MINGW*`/`MSYS*`/`CYGWIN*`, tell the user: *"This autopilot supports macOS, Linux and Windows. The scripts are in your repo but the scheduler isn't wired for your platform. Skipping setup."* Then **skip the rest of setup entirely**.
>    - **Before touching anything on any platform, run `bash hooks/claude-identity/test-identity-cycle.sh`.** It exercises capture/switch/rotate/fail-closed against a throwaway config dir in ~2s and never reads the operator's real credentials. It is the cheapest way to know the tool works here before it is trusted with a live account.
> 2. **≥ 2 Anthropic accounts.** This autopilot only brings value with multiple accounts in rotation. If step 1 (below) establishes the user has fewer than 2, **skip steps 2 through 7 entirely** — the scripts stay dormant in their repo until they configure ≥ 2 accounts with `claude-switch --add`. Don't try to run capture, plist install, or statusLine wire on a single-account user.

Paths below assume the vault is at `~/aios`. If you cloned elsewhere, either symlink `~/aios → /your/path` or substitute the full path.

### 1. Configure Anthropic accounts (interactive)

The list lives in **`~/.aios/accounts.json`**, outside the vault, one per machine (identities are per machine too). `hooks/claude-identity/accounts.example.json` shows the shape. Position is rotation preference, and only `email` is required. A file that fails validation stops the tool with the reason: nothing rotates on a guess.

**State to detect:** run `bash ~/aios/hooks/claude-identity/claude-identity.sh switch --list`, since `claude-switch` itself only arrives in step 3. An older install with a numbered `## Anthropic accounts` section in `USER.md` is imported on this first use, in order, with that section's text kept in the file's `history`. `USER.md` itself is never written, and once the file exists it is not read for accounts.

**If it already lists ≥ 2 accounts:** show them and ask: *"You already have {N} accounts configured: {list}. Add more, change the order, or skip this step?"* Take action accordingly. If they say skip, move to step 2.

**If it lists < 2 accounts:** ask the user, one question at a time:

1. *"Do you run multiple Anthropic accounts to manage the 5h/7d rate caps? (y/n)"*
   - **If no →** the autopilot is dormant by design without ≥ 2 accounts. Tell the user: *"OK — skipping autopilot setup. The `hooks/claude-identity/` scripts are in your repo and stay inert until you add ≥ 2 accounts with `claude-switch --add`."* Then stop the walkthrough.
   - **If yes →** continue with the next two questions.
2. *"How many accounts do you want to register for rotation? (need at least 2 for the autopilot to be useful)"* — store as N. If the user answers `1` or `0` here, treat it as the "no" branch above.
3. Loop `i` from 1 to N: *"Account {i} email, and a short name for it if you want one:"* — collect each.

**Then add them, in order:**

```bash
bash ~/aios/hooks/claude-identity/claude-identity.sh switch --add {email_1} --alias {short_name_1}
bash ~/aios/hooks/claude-identity/claude-identity.sh switch --add {email_2}
```

**The alias is optional, and worth setting** when two accounts **share a local-part** — the same person on two providers, or one Google address behind two separate Anthropic accounts — because the bare local-part then renders both identically in the statusline's `👤` chip and the `🔄 from→to` swap banner, and the usage percentages become the only way to tell them apart. It also works anywhere an account is named: `claude-switch work`. Omit it and that account keeps its local-part.

Confirm what was written: *"Added {N} accounts. Order defines rotation."*

#### Two accounts with one email

One person can have two Anthropic accounts under the same email: a seat in a company organization and a personal subscription in their own. `/login` asks which organization to use. Here the two are told apart by the organization: each entry carries `org`, the `organizationUuid` that `claude-whoami` prints while you are logged in to it, and an alias to switch by.

```json
{"email": "you@example.com", "org": "<company organizationUuid>", "alias": "work"},
{"email": "you@example.com", "org": "<personal organizationUuid>", "alias": "personal"}
```

- Such an account's key is `email#org`. Its identity is saved in `identities/you@example.com#<org>/`, and its usage, dates and swap-log rows use the same key.
- Switch by alias: `claude-switch work`, `claude-switch personal`. The bare email is refused, because it names two accounts.
- An account whose email is unique needs nothing: no `org`, the same folder and files as before.
- A capture never saves one organization's login under the other's key. A login to an organization the list does not name gets a key of its own, outside the rotation, and `claude-whoami` prints the `--add` line for it.

**If the email is already listed and captured**, give it its `org` first, then add the second account:

1. In `~/.aios/accounts.json`, add `"org": "<uuid>"` to the existing entry. The uuid is `organizationUuid` in `~/.claude/identities/you@example.com/oauthAccount.json`.
2. Rename its folder to match: `mv ~/.claude/identities/you@example.com "$HOME/.claude/identities/you@example.com#<uuid>"`.
3. `claude-switch --add you@example.com --org <other uuid> --alias personal`, then capture it as step 2 says.

Until step 1 is done, a capture of the other organization under that email is refused, so the saved one cannot be overwritten. A session launched with a token for one of the two names it with the key: `AIOS_ACCOUNT_EMAIL=you@example.com#<uuid>`.

**Changing it later** never needs an edit to a file, and each change shows where you would fall before and after it, because a reorder moves your fallback without a single error:

```bash
claude-switch --order "work,overflow,spare"        # must name every account in rotation
claude-switch --disable spare --reason "why"       # keep the identity, leave the rotation
claude-switch --enable spare
```

Every change is appended to `~/.aios/accounts-log.jsonl`.

### 2. Capture each account's identity (semi-manual — Keychain requires graphical context)

**State to detect:** for each account in the list, check whether `~/.claude/identities/{email}/keychain.json`, `oauthAccount.json` and `userID.txt` all exist — `claude-identity.sh list` marks an account `✓ saved` only then. **The directory alone is not evidence:** the watcher creates it for every account it has merely observed, so an account that has it but lacks those files still needs capturing.

**For each account already captured:** report *"✓ {email} already captured — skipping."*

**The account this session is logged in to** captures directly: `bash ~/aios/hooks/claude-identity/claude-identity.sh switch --capture`.

**For each other missing account, explain to the user (Claude can't fully automate this):**
> *"Capturing `{email}` needs a login I can't do for you, because macOS Keychain access needs a graphical context. Do it from a config dir of its own, not with `/login` in this session: a `/login` in a place already holding another account can revoke that account's token. In a new terminal:*
>
> 1. *`CLAUDE_CONFIG_DIR=~/.claude-acct-{email} claude`, then `/login` as `{email}`, then `/exit`.*
> 2. *`CLAUDE_CONFIG_DIR=~/.claude-acct-{email} ~/aios/hooks/claude-identity/claude-identity.sh switch --capture`*
> 3. *`cp -Rp ~/.claude-acct-{email}/identities/{email} ~/.claude/identities/`*
> 4. *macOS will prompt — click "Always Allow".*
>
> *Want to do this now, or skip and capture later?"*

**Start the isolated login from a new terminal, with `CLAUDE_CONFIG_DIR` set on the `claude` command itself.** Running `/login` inside a session you already have open logs in that session's config dir, not the isolated one: the main login is replaced, with no warning (seen on Claude Code 2.1.325). Check with `claude-whoami` in a normal terminal before and after.

If the user skips: tell them `claude-switch --help` has these steps. Move on.

Verify each capture with `claude-identity.sh list`. Repeat for each account.

### 3. Install shell aliases (interactive)

`install-wrappers.sh` (Windows: `install-wrappers.ps1`) installs `claude-whoami` and `claude-switch` in the managed block of your shell rc, so they update with the framework. A hand-written definition earlier in the rc file is shadowed by it and can be deleted.

**State to detect:** `type claude-switch`. **If missing:** run the installer, then tell the user: *"Open a new shell (or `source` your rc file) to load them."*

### 4. The spawn wrapper (optional — for named worker sessions)

**State to detect:** `type spawn`. The installer in step 3 also installs it. **If missing:** run that installer again.

This is optional — `claude-identity` works fine without it; you just get a Terminal.app window after a swap-respawn instead of an IDE tab.

### 5. Customize and install the launchd plist (interactive)

**State to detect:** check whether a `com.*.claude-quota-watch.plist` is already loaded:
```bash
launchctl list | grep claude-quota-watch
```

**If already loaded:** confirm with the user — *"You already have `{label}` loaded. Reload with the new code, or skip?"* If reload: `launchctl unload` then `launchctl load` from the bundled plist.

**If not loaded:** ask the user *"What org or handle for the launchd Label? (default: `me` (or your initials); otherwise pick a short identifier — your initials, your company slug, etc.)"* — store as `{org}`.

To change the org name: copy the bundled plist to `~/Library/LaunchAgents/com.{org}.claude-quota-watch.plist` and update the `<key>Label</key>` field via `Edit` (the Label must match the filename). Otherwise just `cp` the bundled plist as-is.

```bash
# (Claude runs these — substituting {org})
cp ~/aios/hooks/claude-identity/com.{org}.claude-quota-watch.plist \
   ~/Library/LaunchAgents/com.{org}.claude-quota-watch.plist
# (to set a custom org name) edit the Label inside the copied plist
launchctl load ~/Library/LaunchAgents/com.{org}.claude-quota-watch.plist
launchctl kickstart -k gui/$(id -u)/com.{org}.claude-quota-watch
```

Show the user the kickstart output — it should be quiet (silent success). Then `tail -1 ~/.claude/quota-watch.log` to confirm the agent fired one tick. (It will say `no cache yet — skip (is the Stop hook installed?)` because step 6 hasn't run yet — that's expected.)

### 6. Wire the cache writer to your statusLine — LAST automated step

**State to detect:** read `~/.claude/settings.json` and check whether `statusLine.command` already exists.

> **STOP.** Before running this, tell the user explicitly: *"This is the last step I can run for you. Wiring the statusLine requires restarting Claude Code, which ends this setup session. After I run the snippet, you'll need to: (a) close this Claude Code session, (b) launch a fresh one, (c) run the verify commands in step 7 yourself. Ready? (y/n)"*

If user is not ready: tell them they can configure manually later by pasting one of the snippets below. End setup here.

**Sub-decision — which renderer to use:**

The bundled status line also shows the session's effort level beside the model (`[Opus 5.5 · high]`, from the payload's `effort.level`; absent when the model has no effort setting) and ends with a dim `\⏎ new line · esc interrupt` (a backslash, then Enter, is a new line in every terminal).

Since v0.8.18 the bundled `context-monitor.py` **writes the usage cache itself**, in the same process: one program per refresh, which is what keeps typing from lagging on Windows. So:

- **`statusLine.command` already runs `context-monitor.py`** (setup's `install-settings.py` writes it) → **already wired; nothing to do.** Do not wrap it in `tee`: the cache is written once already, and wrapping the guarded form (`[ ! -f … ] || python3 …`) in a pipe starves it of input.
- **No statusLine →** run `python3 ~/aios/hooks/install/install-settings.py` (it shows what it will change), then the same with `--apply`. It writes the one-program status line.
- **A statusLine of your own →** show it to the user and ask: *"Want to (1) replace it with the bundled one (context %, 5h/7d, active account, git status, color-coded warnings), or (2) keep yours and add the cache writer beside it?"*
  - **(1) Replace →** the **replace snippet** below.
  - **(2) Keep →** the **keep snippet** below. It wraps theirs in a subshell, so a status line containing `||` or `&&` still receives the input.

**Replace snippet** (the bundled renderer, which also writes the cache):
```bash
python3 - <<'PY'
import json, os
p = os.path.expanduser("~/.claude/settings.json")
d = json.load(open(p, encoding="utf-8")) if os.path.exists(p) else {}
mon = os.path.expanduser("~/aios/hooks/claude-identity/context-monitor.py")
d["statusLine"] = {"type": "command", "command": f"[ ! -f {mon} ] || python3 {mon}"}
with open(p, "w", encoding="utf-8") as f:
    json.dump(d, f, indent=2)
print("statusLine wired:", d["statusLine"]["command"])
PY
```

**Keep snippet** (your renderer stays; the cache writer runs beside it):
```bash
python3 - <<'PY'
import json, os
p = os.path.expanduser("~/.claude/settings.json")
d = json.load(open(p, encoding="utf-8"))
existing = d["statusLine"]["command"]
if "context-monitor.py" in existing or "claude-identity.sh cache" in existing:
    print("already feeds the cache; nothing changed")
else:
    cache_cmd = os.path.expanduser("~/aios/hooks/claude-identity/claude-identity.sh") + " cache"
    inner = f"tee >({cache_cmd} > /dev/null) | ({existing})"
    d["statusLine"]["command"] = "bash -c '" + inner.replace("'", "'\\''") + "'"   # survives quotes in yours
    with open(p, "w", encoding="utf-8") as f:
        json.dump(d, f, indent=2)
    print("statusLine wired:", d["statusLine"]["command"])
PY
```

Then say: *"Done. statusLine is wired. Now: close this Claude Code session and relaunch. Once you're back, run step 7 manually to verify everything is healthy. Setup is complete after that."*

> **Why the keep snippet uses `bash -c`:** process substitution (`>(...)`) is a bash feature, and `sh` may not be bash. `~` is written out as an absolute path by `os.path.expanduser`, so the line works whatever the shell.

### 7. Verify (manual — runs after Claude Code relaunch)

After relaunching Claude Code, paste these into your shell:

```bash
~/aios/hooks/claude-identity/claude-identity.sh list   # all accounts saved ✓
launchctl list | grep claude-quota-watch                   # com.{org}.claude-quota-watch present
cat ~/.claude/rate-limit-cache.json                        # 5h/7d snapshot — should populate within seconds
tail -3 ~/.claude/quota-watch.log                          # 1-min cadence ticks
```

If `quota-watch.log` still says `no cache yet — skip (is the Stop hook installed?)`, the statusLine wiring (step 6) didn't take. Re-check `~/.claude/settings.json` `.statusLine.command`: it should run `context-monitor.py` (which writes the cache), or your own line inside the keep snippet's `tee >(… cache)` wrapper. Then confirm Claude Code was actually restarted (a single CTRL-D often isn't enough — the parent terminal needs a fresh `claude` invocation).

---

## Subcommands

| Command | Purpose |
|---|---|
| `claude-whoami` | Current account + next in rotation |
| `claude-switch` | Rotate to the next account in the list (wraps, skips expired) |
| `claude-switch {email\|alias}` | Jump to a specific account |
| `claude-switch --capture` | Save current identity |
| `claude-switch --list` | Show all accounts, saved state and refresh-token expiry (the active account's is read from the live credential) |
| `claude-switch --availability` | Who can take you and why not, as JSON, for a surface or a script. It does not touch the credential store, and reads only the dates. Every row also carries `rotate_at` (the watcher's thresholds), `swap_offer_at` (where the App and Glass offer the swap button: each threshold minus `SWAP_OFFER_MARGIN_PCT` in `_watch.py`, 3), `rotation_paused_until` (your pause, or `null`) and `rotation_setting` (the stored setting below, with where each value comes from), so the surfaces hold no number of their own |
| `claude-switch --order "a,b,c"` | Reorder the rotation, showing where you would fall before and after |
| `claude-switch --enable {account}` / `--disable {account} [--reason why]` | Put an account in or out of rotation, keeping its identity |
| `claude-switch --add {email} [--alias a] [--org uuid] [--plan p] [--disabled] [--reason why]` | Add an account. `--org` only when two accounts share the email (see § Two accounts with one email) |
| `claude-switch --help` | Swap-specific usage |
| `claude-identity.sh cache` | Stop-hook entrypoint (reads stdin) |
| `claude-identity.sh watch` | Launchd entrypoint (decides + swaps) |
| `claude-identity.sh watch --threshold` | The thresholds and the on/off switch in force, where each comes from, and any value ignored |
| `claude-identity.sh rotation` / `rotation --set 5h=N 7d=N on\|off` | Read (JSON) or change the stored rotation setting — see § Threshold tuning. The App and Glass edit it through this |

## Threshold tuning

Defaults trigger a swap at **98%** on either the 5h or 7d window. We use 98 (not 99 or 100) because the comparison is `>=` and Claude Code's reported usage tends to plateau at exactly 100 once you hit the limit — at which point the swap is too late, the session is already throttled. 98 swaps just before saturation. If you want earlier safety (many parallel sessions moving usage several points per reading, shared machines, teammates still learning), lower it.

**The stored setting (#430).** The thresholds and automatic rotation on or off live in `$CLAUDE_CONFIG_DIR/quota-rotation.json` (`~/.claude/quota-rotation.json` unless you set `CLAUDE_CONFIG_DIR`). The App and Glass show and edit it from their settings; from a terminal:

```bash
claude-identity.sh rotation                     # what is in force, as JSON, and where each value comes from
claude-identity.sh rotation --set 5h=90 7d=95   # rotate earlier
claude-identity.sh rotation --set off           # stop rotating automatically, until --set on
```

- **Range 50 to 98.** Above 98 the swap comes too late; below 50 a busy day burns through every account. `--set` refuses anything else and writes nothing.
- **One writer.** Only `rotation --set` writes the file (atomically, keeping the valid fields it was not asked to change; an invalid one is dropped). Giving a window, or on/off, twice in one call is refused. The App and Glass call it; neither keeps a number of its own.
- **A bad value is ignored, never honoured.** A value in the file that is not a whole number from 50 to 98 (a string, `Infinity`, `120`, `true`) is ignored field by field, even while the environment overrides that window; a file that is not valid JSON is ignored whole. Either way the window falls back to the default, and `watch --threshold`, `rotation` and `--availability` list it under `ignored` (a rejected environment override goes under `environment_ignored`: no settings screen can fix that one). Only a literal JSON `false` turns rotation off; `"false"`, `0` or `null` leave it on. A typo can make rotation late, never absent.
- **Off is not the pause.** Off lasts until you turn it back on; the pause (below) carries an end date and lapses on its own. Off stops only the decision to rotate: the reading is still recorded (the App and Glass still offer the swap button from it), Remote Control is still re-attached, and a failed adoption after a manual swap is still caught. Both can be set at once; either one stops the automatic swap, and `--availability` reports them separately (`rotation_setting.enabled`, `rotation_paused_until`).

**The environment still wins.** `CLAUDE_QUOTA_5H` / `CLAUDE_QUOTA_7D`, if set and valid (1-100, their old range), override the file per window, so a machine that already set them behaves as before. Set them in the plist (an `<key>EnvironmentVariables</key>` block) or your shell for manual testing:

```bash
export CLAUDE_QUOTA_5H=98       # rotate when 5h pct >= this
export CLAUDE_QUOTA_7D=98       # rotate when 7d pct >= this
```

The source a reader reports for an environment value is the reader's own environment. A variable set only in the launchd plist is in force for the launchd tick but invisible to `rotation` run from a terminal or from the App, which then reports the file's value. Prefer the stored setting: it is the one place every runner reads.

**One reading does not rotate.** The watcher needs the same account over a threshold on two different samples, at least 30 seconds apart. A session that predates a swap can report the previous account's numbers under the new account's name for a while, and one such reading used to be enough to rotate. A lone spike is dropped after 2 minutes of normal readings. If high and low readings keep alternating, because two sessions disagree, it rotates after 5 minutes: the stale one may be either, and a needless swap costs less than riding a real cap. Highs more than 2 minutes apart, with lows between them, cannot be told from repeated spikes and do not rotate. A launchd or systemd tick alone cannot confirm: it runs every 30 minutes, past the 5 minutes an arming stays valid. That is fine, because usage only grows while a session runs, and a running session evaluates far more often.

## Rotation behavior — topology-independent

The watcher does **pure rotate-only**: when the current account hits its cap threshold, advance to the first account in the list, in order, that is not the active one, is captured, has an unexpired refresh token, and has capacity. Round-robin alternation. Works for any number of accounts (1, 2, N) and any number of machines (1, 2, N).

No "primary" / "come-home" semantics. Earlier versions returned to a preferred account when the current one fell below a lower threshold, but that logic assumed a specific user topology (≥2 accounts + a designated "home" account) that doesn't generalize. Removed 2026-04-23 after the come-home fired during active work with zero material benefit.

**If you want to force a specific account** (e.g., machine A back to `primary@example.com` so machine B can use `secondary@example.com` exclusively): run `claude-identity.sh switch primary@example.com` manually. That's the escape hatch.

### Pausing the autopilot temporarily

`switch` above is the *spatial* escape hatch — force one account. This is the **temporal** one: suspend rotation entirely for a while, without uninstalling the launchd agent or editing thresholds.

Write a future expiry into `$CLAUDE_CONFIG_DIR/quota-watch.paused` (`~/.claude/quota-watch.paused` unless you set `CLAUDE_CONFIG_DIR`). Either form is accepted:

```bash
# epoch seconds — pause two hours (macOS)
date -v+2H +%s > ~/.claude/quota-watch.paused
# epoch seconds — pause two hours (Linux)
date -d '+2 hours' +%s > ~/.claude/quota-watch.paused
# or ISO-8601 with an offset
echo '2026-09-09T18:00:00-06:00' > ~/.claude/quota-watch.paused
```

While it holds a future timestamp the watcher logs `PAUSED by operator until …` and returns immediately — **no rotation and no adoption check.** Resume early by deleting the file.

**It cannot be forgotten into permanence, and that is the point.** An expired *or malformed* marker is **ignored** — so a typo, a stale pause from last week, or an empty file all fail toward the autopilot running rather than toward it silently staying off. A capability that can quietly disable your quota protection forever is worse than not having it. The watcher never deletes the file: it is yours, and a read-then-delete could remove a new pause you wrote in between. An *empty* marker a few seconds old is a pause still being written (`date +%s > file` truncates first), so that tick is skipped.

**Why a file rather than an environment variable:** the hot path runs from the statusLine pipe, whose environment the operator does not control. A file under the config dir is the one channel both the launchd agent and the statusLine kick can read.

**Cross-machine coordination is not solved here.** If two machines share an account pool, both can end up on the same account and compete for its caps. Future work: a shared state file over git / iCloud that both watchers read to coordinate. Until then, the manual escape hatch is the only lever.

### Sessions launched with a token

A session started with `CLAUDE_CODE_OAUTH_TOKEN` runs on **that token's account**, not on the one logged in to this machine (the *seat* — what `~/.claude.json` names and what rotation swaps). Its usage numbers therefore describe a different account, and treating them as the seat's would either rotate the seat for a cap it does not have or hide the one it does.

So a token session is kept out of the seat's machinery entirely:

- **It never writes `rate-limit-cache.json` and never triggers the watcher.** That file is the seat's telemetry and every session on the machine overwrites it.
- **Its numbers go to its own account's `identities/{email}/last-limits.json`** — which is exactly what the watcher reads when it judges that account as a rotation target. For that it needs to know the account: **export `AIOS_ACCOUNT_EMAIL` next to the token** when you launch the session. Without it the numbers are dropped, never guessed onto the seat.
- **The statusline chip shows the token's account** (or `👤 token?` when `AIOS_ACCOUNT_EMAIL` is missing), and the seat-swap banner is not shown there, since that session did not change account.

```bash
CLAUDE_CODE_OAUTH_TOKEN="$(cat ~/.config/secrets/other-account.token)" \
AIOS_ACCOUNT_EMAIL=other@example.com \
  claude
```

Usage reaches AIOS only through the statusline, so this covers sessions that render one. A run that renders no statusline reports nothing, for the token's account or the seat's.

`AIOS_ACCOUNT_EMAIL` without a token is ignored: the session is on the seat, and it is the seat that must rotate.

The watcher also only ever rotates to an account it can **restore** (all three captured files present), so an account seen only through a token session is never picked as a target until you capture it.

### One switch at a time, and only on current numbers

Several things can ask for a swap at once: every open session's statusLine kicks the watcher, the fallback agent runs on its own schedule, and you can run `claude-switch` by hand. Without coordination, two overlapping switches both read the outgoing account, and the later one saves the credential the earlier one just installed **under the outgoing account's name**. That account's own credential is then gone from disk, and nothing reports it.

- **`switch` and `--capture` hold an exclusive lock** for the whole capture-and-swap. A second one exits **75** at once and changes nothing. It is an OS file lock (`flock`), released when the last process holding it exits — the switch itself or a helper it started — so a crash never leaves a stale lock. On macOS it is `~/.claude/.switch-<keychain item>.lock` (one Keychain item per user, whatever `CLAUDE_CONFIG_DIR` says); on the file backend, `$CLAUDE_CONFIG_DIR/.switch.lock`. On a Python without `fcntl` (native Windows) the switch warns and runs unlocked, as it did before.
- **Every completed swap bumps a seat generation** (`.switch-*.gen` / `.switch.gen`, beside the lock). The watcher passes the generation its decision was made on; if the seat changed since — even back to the same account — the switch is refused with 75. A 75 or an `already on` is not a swap: no swap-log row, no notification, no cooldown.
- **A swap validates everything before touching the seat**, and restores the previous credential if the account metadata cannot be written. If it dies between the two writes, a pending marker (`.switch-*.pending`) makes the next switch finish the job **without capturing the half-written seat** as the outgoing account, and `--capture` refuses until then.
- **The watcher only acts on a sample of the current seat.** A sample written under another generation, naming another account, older than the last logged swap, or taken when `.claude.json` was unreadable is skipped with a logged reason. Inside the cooldown nothing is recorded.
- **Manual `claude-switch` runs are logged to `swap-log.jsonl`** (`"reason": "manual"`), so the cooldown sees them too.
- **The cache, per-account limits, the rotation alert and the swap banner marker are written whole or not at all**, each writer through its own temp file (`_fs.py`).

**What this cannot establish.** The statusLine payload does not say which account served the request its numbers came from. The generation catches every swap that lands while a sample is being written; it cannot tell whether a session is still showing numbers from its last reply *before* a swap. The cooldown is what covers that window — nothing is recorded or acted on inside it.

## Files written

| Path | Purpose | Perms |
|---|---|---|
| `~/.claude/identities/{email}/keychain.json` | Full `Claude Code-credentials` blob. `{email}` is `email#org` for two accounts with one email | 600 |
| `~/.claude/identities/{email}/oauthAccount.json` | Account metadata | 600 |
| `~/.claude/identities/{email}/userID.txt` | 64-char user ID | 600 |
| `~/.claude/identities/{email}/last-limits.json` | Last observed limits for that account — from the watcher, or from a token session | 600 |
| `~/.claude/rate-limit-cache.json` | Latest quota snapshot from Stop hook | 600 |
| `~/.claude/rate-limit-sessions/{session_id}.json` | Each session's own last reading: name and pid when the session registry knows them, the 5h and 7d percentages and reset times, and when the API last answered the session (from its transcript). No account field: the account `.claude.json` names is not necessarily the one that session draws from. Pruned at most hourly: a known dead pid, or older than a week | 600 |
| `~/.claude/rotation-alert.json` | The last adoption warning: the sessions answered after the rotation that still report the previous account, how many have no data, and how they were judged. Removed once none does | 600 |
| `~/.claude/quota-watch.armed.json` | The first reading over threshold, waiting for the second that confirms it | 600 |
| `~/.aios/accounts.json` | The account list: order, alias, plan, in or out of rotation | 600 |
| `~/.aios/accounts-state.json` | Each account's weekly renewal date and refresh-token expiry. Dates only | 600 |
| `~/.aios/accounts-log.jsonl` | Append-only log of every change to it (import, order, enable, disable, add) | 644 |
| `~/.claude/quota-rotation-warning.json` | The last warning about the next fallback, so it notifies once per change | 600 |
| `~/.claude/quota-watch.log` | Watcher's per-tick decision log | 644 |
| `~/.claude/swap-log.jsonl` | Append-only log of every swap, automatic or manual | 644 |
| `.switch-*.{lock,gen,pending}` (in `~/.claude/` on macOS, `$CLAUDE_CONFIG_DIR/.switch.*` elsewhere) | Switch lock, seat generation, interrupted-swap marker | 644 |
| `~/.claude/quota-rotation.json` | The stored rotation setting: thresholds and on/off. Written only by `claude-identity.sh rotation --set` | 600 |
| `~/.claude/quota-watch.paused` | **Operator-written** — future expiry that suspends rotation; ignored once past, never deleted by the watcher | 644 |
| `~/.claude/rc-reconnect.lock` | Held by `rc-reconnect` for its whole run, so a second account change waits for the first re-attach instead of typing into the same sessions (#474) | 600 |
| `~/.claude/rc-reconnect.sent.json` | Which sessions were sent `/remote-control` in the last 5 minutes, and for which account (a hash, not the address), so none is sent it twice for one drop (#474) | 600 |
| `~/.claude/rc-reconnect.retry.json` | Sessions that lost Remote Control to a server-side drop (not an account change): tries so far and when the drop was seen, so a reconnect is retried at +0, +6, +15 and +60 min and then given up on with one notification. The operator's own disconnect, a logged-out session, an unknown reason and a loss older than the last time the session was seen connected are not reconnected (#478, #475) | 600 |
| `~/.claude/rc-reconnect.check.json` | Sessions the last account change reconnected and the watcher has not seen back yet. One still without Remote Control when its 5 minutes in `rc-reconnect.sent.json` end is sent the command once more; still down 5 minutes after that, it is reported once, by name, and dropped from the list (#590) | 600 |
| `~/.claude.json.bak-claude-switch` | Rollback snapshot of last swap | 644 |

None of these should ever be committed — `~/.claude/` and `~/.aios/` are outside the vault by design.

**The next fallback is checked on every tick.** If it has an expired refresh token, or has not been captured while others have, `~/.aios/health/quota-watch.json` reads `warn` and you get one notification, without waiting for a rotation to need it. A rotation skips that account in any case. A malformed list reads `fail`, also with one notification. So does a list that goes missing on a machine that had one: it is not re-imported from `USER.md`, whose section may be older than the list.

**How to read an account's availability.** Every number has a date. On its **weekly renewal date** an account's usage goes back to 0%, so 98% read before that date says nothing after it, and `--list` and `--availability` report 0% with the date it renewed. Until then, a number over the threshold means **capped until the renewal**. An **expired refresh token** wins over all of that, because it ends at a login screen whatever the usage is. Renewal dates are stored per account in `~/.aios/accounts-state.json`, recorded while the account is active, and projected 7 days at a time after that, since a weekly window resets on its date whether or not the account was used. Refresh-token dates come from the saved copy for an account not in use, and from the live credential for the active one on `--list` and `--capture`, because the active account's saved copy can be weeks old.

## Troubleshooting

**`no cache yet — skip (is the Stop hook installed?)`** in quota-watch.log
→ The Stop hook isn't firing. Verify it's in `~/.claude/settings.json`, then start a new Claude session — only the session, not the AIOS app or the terminal window.

**`cache stale (Ns) — no active session; skip`**
→ Cache is older than 30 min; no Claude session has fired a Stop hook recently. Expected during long idle periods.

**`ADOPTION FAILED` after a rotation**
→ Read the line before acting on it. With per-session readings it names only sessions the API answered **after** the rotation whose numbers still carry the previous account's weekly reset (`stale_sessions` in `~/.claude/rotation-alert.json`); restart or resume only those. `python3 adoption-table.py` lists every open session with its verdict (adopted, lagging, no data). *No data* means the session has made no request since the rotation: its status line keeps repeating the numbers of its last response, which says nothing about the account it would use next. If the warning says it was *judged by percentage*, the two accounts could not be told apart by their weekly reset, and the names are less certain. A warning that speaks of the *shared reading* comes from a machine with no per-session readings yet: it cannot say which session, or whether any is really on the previous account (lesson 4).

**A session stops on "This session belongs to another account" after a swap**
→ The seat moved to an account pair Claude Code has not approved (lesson 10). Every `switch` now approves the pairs between your captured accounts of one organization, so this does not recur inside one organization. A dialog that is already open stays open until answered: pick **Continue, and don't ask again**. A move across organizations still asks, on purpose.

**After a swap a session shows a name ending in "(Branch)" and stops receiving inbox messages**
→ Someone answered that dialog with **Copy to the new account**. The copy is a new session: new session id, no Remote Control, and a registry name taken from the first message it shows instead of the name it had. The spawn inbox addresses sessions by registry name, so nothing sent to the old name arrives. The watcher reports it once per session (a `BRANCHED SESSION` line in `quota-watch.log` and a notification) with the name the same process had before. Type `/rename <that name>` in its tab, then `/remote-control`.

**You rotate across organizations on purpose and nobody is there to answer the dialog**
→ `switch` approves moves inside one organization only (lesson 10), so with accounts in different organizations every open session stops on the dialog at its next request after each rotation. If every captured account is yours and the move is intended, say so once: create an empty `approve-cross-org-moves` file in the identities folder (or set `AIOS_APPROVE_CROSS_ORG_MOVES=1`; the file also covers rotations the watcher fires). From the next `switch` on, the pairs between all captured accounts are approved, under the same limits: captured accounts only, absent pairs only, an explicit `false` stays `false`. Observed on one macOS deployment (Claude Code 2.1.337, five accounts in five organizations): with no pair approved, a rotation forked six of about 25 open sessions; with the pairs approved and Claude Code's own `CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG=1` also set, the next rotation forked none of 28 and stopped none. The two were applied together, so that run does not show which one was enough. It is off by default: which organization a conversation continues under is a data decision.

**Keychain prompts every run, even after "Always Allow"**
→ Keychain Access > `Claude Code-credentials` > right-click > Access Control. Ensure the `security` binary is listed, or loosen to "Allow all applications".

## Why this exists

Anthropic rate limits are per-account (5h rolling + 7d rolling). Running a single account means hitting the cap and pausing for hours. With two accounts and this tool, the current one rotates to the other automatically when you're near the cap — you (or any long-running agent) keep working. Bundled MCPs (Google Workspace, Slack, GitHub, etc. at `mcps/*`) are never disturbed because the swap only touches the `claudeAiOauth` portion of the Keychain + identity metadata in `~/.claude.json`, not the MCP server registrations.

## Lessons learned the hard way

Hard-won findings from the first implementation pass. Documented here so teammates don't rediscover them.

### 1. Hooks do NOT receive `rate_limits`

We initially wired this as a `Stop` hook assuming hook input would include the same `rate_limits` object the statusline sees. It doesn't. Empirically observed Stop hook payload keys (2026-04-21):
```
session_id, transcript_path, cwd, permission_mode,
hook_event_name, stop_hook_active, last_assistant_message
```
No `rate_limits`. Likely the same for `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Notification`, etc. — hooks are designed for message/tool metadata, not session rate state. If you're building ANYTHING that needs `rate_limits`, you MUST piggyback on the statusLine (the only Claude Code surface that gets it).

### 2. Write `$HOME` or an absolute path, not `~`, in command strings

Claude Code runs `hooks` and `statusLine` commands through a POSIX shell (`sh` on macOS and Linux, Git Bash on Windows): that is why the bundled forms can use `$HOME` and the `[ ! -f FILE ] || CMD` missing-file guard. A `~` is still the fragile choice, because it expands only at the start of a word and not inside quotes. Use `$HOME/...` or an absolute path; on Windows, the absolute path `install-settings.py` writes.

### 3. The shell is `sh`, not necessarily `bash`

Bash-only features such as process substitution (`>(...)`) and arrays need an explicit `bash -c '...'` wrapper, which is why the keep snippet in step 6 uses one. If your own status line comes out blank, check for bash-only syntax outside such a wrapper.

### 4. Whether a running session adopts a swapped credential is the client's behaviour: check it, don't assume it

> **This entry said the opposite until 2026-08-12, and that is the lesson.** It read *"The running session keeps its token in memory"* and built three conclusions on it. The belief was corrected in the `2026-05-28` CHANGELOG entry — which explicitly records this README being fixed — but the fix never landed here. So the doc kept teaching the false version for two and a half months while the changelog claimed it had been corrected, and two code files went on citing it. **A correction that isn't propagated is not a correction**; it is a second source of truth that disagrees with the first.
>
> **And then it over-corrected.** It went on to say the mechanism was "the client's, not the platform's", from one measurement on one platform with one credential store. On macOS that does not hold as written. What follows separates what was measured, what was only read in the client's code, and what nobody knows yet.

**Measured — Linux, Claude Code 2.1.223, credentials in a file.** When `claude-switch` runs mid-session, the running session picks the new credential up on its **next API request**: no restart, no waiting for a ~1h token refresh. The client `stat()`s the credential file *on the request path* and purges its in-memory token caches when the mtime changes, before the not-expired early return. It is not a background watcher: bumping the file's mtime 40 times at 1s intervals produced re-reads **only at the 3 request boundaries** (#15).

**Read in the client's code, not measured — macOS, Claude Code 2.1.337.** On macOS the store is the Keychain, and `switch` writes only the Keychain item; there is no credential file whose date could change. The code has two paths:
- When the credential file does not exist, the client's check discards the tokens it holds in memory and re-reads the Keychain (behind a cache of about 30 seconds). If the token changed, it takes the new one. So on this path no file date is needed, and a session can move by itself.
- In another mode the client keeps a handle to a credential store of its own and compares that file's version (device, inode, size, modification time). While the version is unchanged and its token is still usable, it does not re-read anything. A rotation that writes only the Keychain would not reach a session in this mode until its token stops working.

**Observed on one macOS deployment, Claude Code 2.1.337.** After rotations, the shared reading (`rate-limit-cache.json`) alternated between the two accounts for up to an hour, and the old adoption check reported failures. Per-session readings then showed that every session the API answered after a rotation was on the new account. The previous account's numbers came from sessions that had made no request since the rotation: a status line repeats its last response's numbers on every refresh, and the shared reading mixed them in with no way to tell. So the old check gave false positives on stale readings. That is one deployment on one day; it does not show that every session always moves.

**Not known:** whether either path, or which, is what moved the sessions above; how often the re-read check runs; where the second mode's file lives. Do not build on any of these until one is measured.

**What the watcher does about it.** It neither assumes adoption nor judges it from the shared reading. Each session files its own usage reading (`rate-limit-sessions/`) with the time the API last answered it. After a rotation the check looks only at sessions answered after it, and names any whose numbers still carry the previous account's weekly reset time. Sessions with no response since the rotation are *no data*, not lagging. `python3 adoption-table.py` (read-only) prints the same verdict for every open session.

**Implications:**
- **Where the client adopts on the next request, the current session stops burning the exhausted account mid-task**, which is the point of the autopilot. The per-session check exists so that this is verified on every rotation instead of assumed, by either side.
- **Restart only what the warning names, if it names anything.** Restarting every open session costs every session its context, and an idle session's stale numbers are not evidence that it needs one.
- **`_resume.py` no longer has a token-related job.** It is kept, and still reachable via `CLAUDE_AUTOSWAP_RESPAWN=1`, but it is now a hard restart on rotation and nothing more. Its docstring says so at the top; do not reason from the paragraph beneath.
- **The 15-min cooldown stays, on a different justification.** It was originally defended as a token-in-memory guard, which is not the general case (see above). It survives because the *cache* — not the token — lags: for a short window after a swap, `rate-limit-cache.json` can still report the previous account's percentages against the new `oauthAccount` email, and acting on that reading would ping-pong. The guard is against stale telemetry, not stale credentials. It is deliberately unchanged at `COOLDOWN_SECS = 900` rather than shortened on inference — shortening it wants its own measurement.

**What the swap latency actually depends on** is therefore not adoption but *evaluation*: the threshold has to be checked before the cap is crossed. `_cache.py` ticks the watcher every `WATCH_TICK_SECS = 30` with headroom, tightening to `WATCH_TICK_SECS_HOT = 3` above `HOT_ZONE_PCT = 85`, because parallel subagents can cross a cap inside a 30-second blind window.

### 5. Tee-based statusLine piggyback is the cleanest pattern

For anyone building other "observe the statusline payload as a side effect" features, the `bash -c 'tee >(your-sidecar) | your-real-statusline'` pattern is the right tool. The sidecar process runs concurrently with the visible statusline renderer, both see the same stdin, neither interferes with the other. Keep the sidecar fast (<100ms) since statusLine fires aggressively during typing. Ours writes a ~200-byte JSON file and exits.

### 6. Reload plist after edits

`launchctl load` reads the plist ONCE. If you edit `StartInterval` or the command, you must `launchctl unload` then `launchctl load` again — reloading the file isn't enough. Use `launchctl kickstart -k gui/$(id -u)/com.{org}.claude-quota-watch` to force one immediate tick after reload for quick validation.

### 7. A limit the watcher does not read still stops you

The watcher evaluates exactly two windows, 5h and 7d, against its thresholds. The Usage panel can show more, such as a separate weekly limit for one model. That limit can run out with no rotation and no warning: the first signal is a rejected request, while the log keeps saying "ok, no swap". If you lean on such a model, watch that number yourself.

### 8. Right after a swap, a reading may belong to the previous account

For a few minutes after a rotation, a live session can report the OLD account's `rate_limits`, and they get filed under the NEW account's name. The tell is the **reset time**, which does not move with usage: if it matches the account you just left, the number is not this account's. Read it again a tick later before deciding anything from it. A high percentage is also not proof of a cap when its reset has already passed.

### 9. The destination depends on where you are standing

"The first account in the list is where you fall" is only true until you are on it. The target is the first account that is not the active one and can take you, so a reorder has to be read from the seat you are on, and an order that is right only because some account is capped until a known hour stops being right at that hour, silently. That is why `--order` prints the fallback before and after instead of leaving it to be worked out.

### 10. A session belongs to the account it started on

Measured on Claude Code 2.1.339: each session records the account it began on (a `session-owner` line in its transcript). When the seat moves to another account, the session's next request checks the pair against `approvedAccountMoves` in `~/.claude.json`, keyed `login:<accountUuid>:<orgUuid>>login:<accountUuid>:<orgUuid>`. A pair that is not there opens "This session belongs to another account" (Exit, Change login, Copy to the new account, or Continue and don't ask again), and nothing is sent until someone answers. The dialog stays open even after the seat moves back. Meanwhile every background subagent's request fails with `invalid_request` and the same sentence, so its work is lost, not paused.

That defeats rotation, whose whole point is that nobody is there to answer. So `switch` approves the pairs itself, in the same write that installs the new account, under three limits:

- **One organization only.** Within an organization the history stays with the same owner, so the answer is always "continue". A move across organizations is a data decision, and it still asks.
- **Captured accounts only.** The pairs come from `identities/*/oauthAccount.json`, which you made with `--capture`.
- **Absent pairs only.** A pair set to `false` stays `false`. `AIOS_APPROVE_SAME_ORG_MOVES=0` in the environment turns the approvals off.

Moves across organizations are approved only on request: an `approve-cross-org-moves` file in the identities folder, or `AIOS_APPROVE_CROSS_ORG_MOVES=1`.

