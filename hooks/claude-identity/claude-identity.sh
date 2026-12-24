#!/usr/bin/env bash
# claude-identity.sh — multi-account Claude Code identity manager + quota autopilot.
#
# ============================================================================
# WHAT THIS IS
# ============================================================================
# One tool that handles three concerns for running Claude Code across multiple
# Anthropic accounts (e.g., a primary + an overflow to dodge the 5h/7d rate
# limits). All state is self-contained in your vault + your Claude config dir.
#
# Platforms: macOS, Linux and Windows. The credential store is detected, not
# assumed — Keychain on macOS, and on Linux/Windows the plaintext
# $CONFIG_DIR/.credentials.json that Claude Code itself writes.
#
# Windows runs under Git Bash (which Git for Windows always ships) and has its
# scheduler wired via install-quota-watch.ps1 — Task Scheduler, the sibling of the
# launchd agent and the systemd user timer. Two caveats that do not apply
# elsewhere:
#   - `chmod 600` on the credential files is a NO-OP on NTFS. The blob is
#     protected only by the ACL of your user profile, which is also exactly how
#     Claude Code itself stores it. Nothing here weakens that; nothing strengthens
#     it either. If that matters to your threat model, do not use a shared machine.
#   - Rotation is exercised by test-identity-cycle.sh against a fabricated config
#     dir on every platform, but a real two-account swap on Windows has not been
#     run against live Anthropic credentials by the author of that port.
#
# 1. Identity: save/restore/rotate between Anthropic accounts.
#    Swaps the credential blob + the oauthAccount object + userID in
#    .claude.json atomically. Never touches mcpServers or project configs.
#    Captures the outgoing identity before every swap (refresh tokens rotate).
#    Approves account moves between captured accounts of one organization in
#    the same write, so no session stops on "belongs to another account"
#    (README lesson 10).
#
# 2. Cache: read a Claude Code hook payload from stdin, extract the
#    rate_limits object + current account email, write to
#    ~/.claude/rate-limit-cache.json. The hook fires on every turn, so the
#    cache stays fresh while a session is active.
#
# 3. Watch: read the cache, decide whether to rotate accounts based on the
#    5h + 7d usage percentages vs thresholds, execute a swap if so. Designed
#    to run under launchd every few minutes.
#
# ============================================================================
# INSTALL ON A NEW MACHINE (macOS + Linux)
# ============================================================================
# All paths assume the vault is at ~/aios. Adjust if cloned elsewhere.
#
# Step 1 — shell commands `claude-whoami` and `claude-switch`.
#
#   Installed by install-wrappers.sh / install-wrappers.ps1.
#
# Step 2 — list the accounts, in rotation order. They live in ~/.aios/accounts.json,
# outside the vault (see _accounts.py). An older USER.md list is imported on first use.
#
#   claude-switch --add primary@example.com --alias work
#   claude-switch --add overflow@example.com
#
# Step 3 — capture each identity once.
#
#   claude-switch --capture
#
# SAFETY: do NOT just /login as the second account and capture. /login performs
# a server-side revoke of the previous refresh token (POST {TOKEN_URL}/revoke,
# token_type_hint: "refresh_token"), so depending on ordering it can kill an
# identity you already captured. Log the additional account into an ISOLATED
# config dir and capture from there — nothing to log out of, live credentials
# untouched:
#
#   CLAUDE_CONFIG_DIR=~/.claude-acct-2 claude    # /login as account 2, then /exit
#   CLAUDE_CONFIG_DIR=~/.claude-acct-2 claude-switch --capture
#   cp -Rp ~/.claude-acct-2/identities/<email> ~/.claude/identities/
#
# With CLAUDE_CONFIG_DIR set, Claude Code on macOS keeps that login in its OWN
# Keychain item (see keychain_service_default below), and --capture reads that
# item. The identity lands in the isolated dir's identities/, while the rotation
# reads ~/.claude/identities/ -- hence the copy.
#
# Step 4 — wire the cache writer to the statusLine command. The statusline
# is the ONLY Claude Code surface that receives rate_limits on stdin (Stop
# hook payload does not include them). We piggyback via `tee` — same stdin
# flows to our cache writer AND to the real statusline renderer, so the
# cache is always fresh during active use.
#
# Important: Claude Code runs the statusLine command directly, NOT through
# bash. Process substitution (>(...)) is bash-only — you must wrap in
# `bash -c '...'` or the statusline will come out blank.
#
#   python3 - <<'PY'
#   import json, os
#   p = os.path.expanduser("~/.claude/settings.json")
#   d = json.load(open(p, encoding="utf-8")) if os.path.exists(p) else {}
#   cmd = os.path.expanduser("~/aios/hooks/claude-identity/claude-identity.sh") + " cache"
#   existing = d.get("statusLine", {}).get("command", "") \
#              or "python3 ~/.claude/scripts/context-monitor.py"  # or your own
#   d["statusLine"] = {"type": "command",
#                      "command": f"bash -c 'tee >({cmd} > /dev/null) | {existing}'"}
#   json.dump(d, open(p, "w", encoding="utf-8"), indent=2)
#   PY
#
# Step 5 — install the safety-net scheduler.
#
# macOS (launchd):
#   cp ~/aios/hooks/claude-identity/com.aios.claude-quota-watch.plist ~/Library/LaunchAgents/
#   launchctl load ~/Library/LaunchAgents/com.aios.claude-quota-watch.plist
#
# Linux (systemd USER units — never system; the credentials are per-user):
#   mkdir -p ~/.config/systemd/user
#   cp ~/aios/hooks/claude-identity/aios-claude-quota-watch.service ~/.config/systemd/user/
#   cp ~/aios/hooks/claude-identity/aios-claude-quota-watch.timer   ~/.config/systemd/user/
#   systemctl --user daemon-reload
#   systemctl --user enable --now aios-claude-quota-watch.timer
#   python3 ~/aios/hooks/pipeline/aios-health.py write quota-watch pending --valid-for 45m   # health check
#   # headless box? `loginctl enable-linger $USER` so the timer survives logout
#
# Windows (Task Scheduler — no elevation needed):
#   pwsh -File ~/aios/hooks/claude-identity/install-quota-watch.ps1
#   pwsh -File ~/aios/hooks/claude-identity/install-quota-watch.ps1 -RunNow   # verify
#   # remove with -Uninstall. The script explains why it uses schtasks.exe rather
#   # than Register-ScheduledTask, and why the logon trigger is opt-in.
#
# Either way this is the SAFETY NET, not the detector. Real-time detection runs
# from the statusLine pipe via _cache.py, which tightens to a 3s evaluation
# interval as the account approaches its cap.
#
# Verify: `claude-whoami` works, `claude mcp list` unchanged, after a few
# minutes `$CONFIG_DIR/rate-limit-cache.json` appears and stays fresh as you use
# Claude Code. The watcher log at $CONFIG_DIR/quota-watch.log records each check.
# `claude-switch watch --threshold` prints the threshold actually in force.
#
# ============================================================================
# SUBCOMMANDS
# ============================================================================
#   whoami                 current account + next in rotation
#   list                   all configured + saved-state status
#   switch                 rotate to the next account (wraps, skips expired)
#   switch {email|alias}   jump to a specific account
#   switch --order a,b,c   reorder, showing where you would fall before and after
#   switch --enable X      put an account in rotation
#   switch --disable X     keep an account, out of rotation
#   switch --add {email}   add an account (--org UUID when two share the email)
#   switch --capture       save current identity to ~/.claude/identities/
#   switch --list          alias for `list`
#   switch --help          swap-specific usage
#   cache                  read stdin JSON, write ~/.claude/rate-limit-cache.json
#                          (statusLine-piggyback entrypoint — not Stop hook;
#                           Stop payloads don't include rate_limits)
#   watch                  read cache, swap if above thresholds
#                          (launchd entrypoint)
#   rotation               the stored rotation setting in force, as JSON
#   rotation --set 5h=N 7d=N on|off
#                          change it (N from 50 to 98); the App and Glass use this
#
# The rotation setting lives in $CONFIG_DIR/quota-rotation.json, written only by
# `rotation --set` (default: rotate at 98 in both windows, automatic rotation on).
# Environment overrides for the watcher thresholds, which win over that file:
#   CLAUDE_QUOTA_5H=98      rotate when 5h pct >= this
#   CLAUDE_QUOTA_7D=98      rotate when 7d pct >= this
#
# These are read by _watch.py, which OWNS the default — this script deliberately
# does not define one. It used to (`THRESHOLD_5H="${CLAUDE_QUOTA_5H:-98}"`), and
# that copy was never read by anything: nothing in this file consumed it, it was
# never exported, and the hot path (statusLine -> _cache.py -> _watch.py) never
# runs this script at all. An operator who edited it got silence, not an effect.
# One value, one owner. Change it with `rotation --set` (or export the env vars);
# `watch --threshold` prints what is actually in force and where it came from.
#
# Note (2026-04-23): come-home semantics removed for topology-independence.
# The watcher now does pure rotate-only: when current account hits its cap,
# advance to the next account in the list. Round-robin alternation across
# however many accounts you list.
#
# ============================================================================

set -euo pipefail

# Claude Code relocates its whole config tree when CLAUDE_CONFIG_DIR is set, and
# the safe way to add a second account leans on exactly that: log the new account
# into an isolated config dir and `--capture` from there, so the live credentials
# are never touched and no logout fires (see the /login revoke note below).
CONFIG_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
# .claude.json sits BESIDE the config dir in the default layout but INSIDE it
# when relocated. With the variable set, try the relocated position first, then
# fall back. Unset, it is ~/.claude.json, the file Claude Code reads: a stray
# ~/.claude/.claude.json (left by a run with CLAUDE_CONFIG_DIR=~/.claude) is not it.
# The Python side states this rule once, in _fs.claude_json_path(); this copy
# stays in shell because the native Windows Python cannot test a Git Bash path,
# and tests/quota-config-dir.test.sh fails if the two ever answer differently.
if [ -n "${CLAUDE_CONFIG_DIR:-}" ] && [ -f "$CONFIG_DIR/.claude.json" ]; then
  CLAUDE_JSON="$CONFIG_DIR/.claude.json"
else
  CLAUDE_JSON="$HOME/.claude.json"
fi
IDENTITIES_DIR="$CONFIG_DIR/identities"
# The Keychain item. The variable read on the next line overrides it (the test suite points it at a
# throwaway service: running test-identity-cycle.sh once overwrote a live credential
# with the string `not json at all`, 2026-08-14). Empty here means "derive it the way
# Claude Code does" -- done in the credential-backend block, once a Python is found.
KEYCHAIN_SERVICE="${AIOS_KEYCHAIN_SERVICE:-}"
CACHE_FILE="$CONFIG_DIR/rate-limit-cache.json"
WATCH_LOG="$CONFIG_DIR/quota-watch.log"
SWAP_LOG="$CONFIG_DIR/swap-log.jsonl"

# NOTE: the rotation thresholds are intentionally NOT defined here — _watch.py
# owns them. See the "Environment overrides" block above.

if [ -t 1 ]; then
  BOLD=$'\033[1m'; DIM=$'\033[2m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; BLUE=$'\033[34m'; RED=$'\033[31m'; RESET=$'\033[0m'
else
  BOLD=""; DIM=""; GREEN=""; YELLOW=""; BLUE=""; RED=""; RESET=""
fi

die() { echo "${RED}error:${RESET} $*" >&2; exit 1; }


# ---- credential backend ----------------------------------------------------

# NOTE ON PLACEMENT: this probe lives INSIDE the credential-backend range on purpose.
# tests/credential-backend.test.sh extracts exactly this range with sed and sources it
# alone under `set -u`, so a $PY defined above the marker is UNBOUND in that harness —
# which broke four pre-existing assertions (round-trip, mode 600, malformed-refused,
# mtime) the moment cred_write started using $PY instead of a literal python3. Every
# other $PY consumer sits below this point, so nothing is left un-probed.
# ---- python interpreter ------------------------------------------------------
# Every helper below shells out to Python. On Windows `python3` is the Microsoft
# Store redirector stub by default: invoking it prints an "install Python" notice
# and exits non-zero. That is not a cosmetic problem here -- it is fail-closed in
# the worst place. `current_email()` dies, so `whoami`/`list`/`switch` never get
# started; and cred_write()'s pre-write blob validation is a pipeline whose
# failure trips `die`, so a swap can never complete. The tool reported itself as
# "same file layout as Linux" while nothing in it could run.
# Probe for a REAL interpreter -- the same stub check mcps/setup.sh makes (it additionally
# requires >= 3.10 for its MCP pins; this script only needs any working Python 3). $PY is used UNQUOTED so `py -3` word-splits.
PY=""
# launchd (the account watcher's safety net) starts us with PATH=/usr/bin:/bin:/usr/sbin:/sbin,
# so `python3` there is /usr/bin/python3 -- the Command Line Tools stub, which fails while the
# tools are missing or mid-update. The watcher then died every tick with "no working Python"
# although Homebrew's interpreter sat one directory away. Bare names first (the operator's own
# PATH wins), then the usual install locations by absolute path: appending them to PATH would
# not help, because the broken stub would still resolve first.
for _cand in python3 python "py -3" /opt/homebrew/bin/python3 /usr/local/bin/python3 "$HOME/.local/bin/python3"; do
  if $_cand -c 'import sys' >/dev/null 2>&1; then PY="$_cand"; break; fi
done
[ -n "$PY" ] || die "no working Python found (tried python3, python, py -3). On Windows, disable the Store aliases: Settings > Apps > Advanced app settings > App execution aliases > turn OFF python.exe and python3.exe."

# macOS stores the OAuth blob in Keychain. Linux and Windows store the SAME blob
# as a plaintext JSON file at $CONFIG_DIR/.credentials.json, mode 600 — this is
# Claude Code's own layout, not a choice made here, so libsecret/secret-tool or
# any other keyring would be storing it somewhere the app never reads.
#
# Because the blob is identical either way, every caller above and below this
# block stays platform-agnostic; only read and write differ.
case "$(uname -s)" in
  Darwin) CRED_BACKEND="keychain" ;;
  *)      CRED_BACKEND="file" ;;
esac
CRED_FILE="$CONFIG_DIR/.credentials.json"

# Claude Code names its Keychain item after the config dir. Measured against 2.1.296:
# with CLAUDE_CONFIG_DIR unset (or empty) the item is `Claude Code-credentials`; with
# it set, `Claude Code-credentials-` + the first 8 hex of sha256(the dir, NFC). When
# CLAUDE_SECURESTORAGE_CONFIG_DIR is set it replaces CLAUDE_CONFIG_DIR in that rule.
# Reading the unsuffixed item regardless is how `--capture` from an isolated config
# dir saved the ACTIVE account's credential under the new account's email, with no
# error: every switch to that account then logged in as the other one.
keychain_service_default() {
  local base="Claude Code-credentials" dir
  if [ -n "${CLAUDE_SECURESTORAGE_CONFIG_DIR+x}" ]; then
    dir="$CLAUDE_SECURESTORAGE_CONFIG_DIR"
  else
    dir="${CLAUDE_CONFIG_DIR:-}"
  fi
  if [ -z "$dir" ]; then printf '%s' "$base"; return 0; fi
  local h
  h=$($PY -c 'import hashlib,sys,unicodedata; print(hashlib.sha256(unicodedata.normalize("NFC", sys.argv[1]).encode("utf-8")).hexdigest()[:8])' "$dir") \
    && [ ${#h} -eq 8 ] || die "could not derive the Keychain item for $dir"
  printf '%s-%s' "$base" "$h"
}
if [ -z "${KEYCHAIN_SERVICE:-}" ]; then
  KEYCHAIN_SERVICE=$(keychain_service_default) || exit 1
fi

# ---- path form (Windows / Git Bash) -----------------------------------------
# Under Git Bash $HOME is a POSIX path (/c/Users/you), and the helpers below embed
# these paths in Python source handed to a NATIVE Windows interpreter, which cannot
# resolve that form. It is the SECOND fail-closed Windows bug after the `python3`
# stub: with a real interpreter found, `whoami` still died with
#   FileNotFoundError: '/c/Users/you/.claude.json'
# `cygpath -m` yields the mixed form (C:/Users/you/...) that BOTH bash and native
# Python accept, so normalising the path variables ONCE here leaves every caller
# below untouched. No-op off MSYS, and a no-op if cygpath is somehow absent (the
# script then behaves exactly as it did before this block existed).
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*)
    if command -v cygpath >/dev/null 2>&1; then
      for _v in CONFIG_DIR CLAUDE_JSON IDENTITIES_DIR CACHE_FILE WATCH_LOG SWAP_LOG CRED_FILE; do
        eval "$_v=\$(cygpath -m \"\$$_v\")"
      done
    fi
    ;;
esac

cred_source() {
  case "$CRED_BACKEND" in
    keychain) printf "Keychain '%s'" "$KEYCHAIN_SERVICE" ;;
    file)     printf '%s' "$CRED_FILE" ;;
  esac
}

cred_read() {
  case "$CRED_BACKEND" in
    keychain)
      security find-generic-password -s "$KEYCHAIN_SERVICE" -w 2>/dev/null || return 1
      ;;
    file)
      [ -f "$CRED_FILE" ] || return 1
      cat "$CRED_FILE" || return 1
      ;;
  esac
}

# ---- is this blob actually USABLE, not merely well-formed? ----
#
# A credential blob can be perfect JSON and completely useless: `accessToken` and
# `refreshToken` present as keys with empty-string values parse without a murmur.
# Seen in use: such a snapshot sat for two days listed as saved, and each switch to
# it restored it faithfully, with no error anywhere, down to a login screen.
#
# cred_write()'s guard asks "does this parse?", which fails toward GREEN. This asks
# "does this carry tokens?" and fails toward RED. A false red costs one run and gets
# investigated; a false green costs a logged-out account discovered days later.
#
# Deliberately NOT checked here: an expired refresh token. An operator may have a
# reason to hold a stale snapshot, and a guard that blocks on it produces false reds,
# which is how a guard gets loosened and stops catching the real thing.
blob_token_state() {
  # The classifier is _fs.blob_token_state, shared with the watcher. The blob comes in
  # on stdin, and this function adds no argv of its own that carries it.
  $PY -c 'import sys; sys.path.insert(0, sys.argv[1]); from _fs import blob_token_state; print(blob_token_state(sys.stdin.read()))' "$SELF_DIR" 2>/dev/null \
    || printf 'unparseable'
}

# The failures are not the same fault and must not read alike: "unparseable" is bytes
# that are not JSON at all, "empty:*" is perfect JSON carrying nothing usable.
state_sentence() {
  case "$1" in
    unparseable) printf 'is malformed — not valid JSON' ;;
    unreadable)  printf 'cannot be read' ;;
    empty:*)     printf 'carries no tokens (%s)' "${1#empty:}" ;;
    *)           printf 'failed validation (%s)' "$1" ;;
  esac
}

# How to renew an account you are not sitting on. Not a plain /login in this seat: see
# the SAFETY note at the top of this file on what that does to the seat's refresh token.
repair_hint() {  # repair_hint <email>
  cat <<HINT
  To renew it without touching this seat, log in from a config dir of its own:
    CLAUDE_CONFIG_DIR=~/.claude-acct-$1 claude    # /login as $1, then /exit
    CLAUDE_CONFIG_DIR=~/.claude-acct-$1 claude-switch --capture
    cp -Rp ~/.claude-acct-$1/identities/$1 "$HOME/.claude/identities/"
HINT
}

cred_write() {
  local blob="$1"
  # Validate BEFORE the write, for EVERY backend. On any path a bad blob would REPLACE
  # a working credential with garbage, and the operator would discover it as a
  # logged-out session rather than as an error from this tool.
  #
  # This guard used to live inside the `file` branch only, so on macOS a malformed blob
  # went straight into the Keychain unchecked — the exact failure its own comment
  # described, on the platform most operators are on. Found because
  # test-identity-cycle.sh asserts the refusal and FAILED on macOS (22/25) while
  # passing on the file backend it was authored against.
  printf '%s' "$blob" | $PY -c "import json,sys; json.load(sys.stdin)" 2>/dev/null \
    || die "refusing to write a malformed credential blob to $(cred_source)"
  case "$CRED_BACKEND" in
    keychain)
      security add-generic-password -U -s "$KEYCHAIN_SERVICE" -a "$USER" -w "$blob" \
        >/dev/null 2>&1 || return 1
      ;;
    file)
      local tmp="$CRED_FILE.tmp.$$"
      ( umask 077; printf '%s' "$blob" > "$tmp" ) || return 1
      chmod 600 "$tmp"
      # Atomic, and the rename bumps mtime — which is the signal a live session
      # rides to pick the new credential up. A truncate-and-write would both
      # risk a torn read and, on some filesystems, leave mtime unchanged.
      mv -f "$tmp" "$CRED_FILE" || return 1
      ;;
  esac
}

# ---- the ordered account list ----
# _accounts.py owns it. Under `set -e` a malformed list stops the caller here, with
# the reason on stderr, rather than rotating on a guess.
accounts_py() { $PY "$SELF_DIR/_accounts.py" "$@"; }
parse_accounts() { accounts_py rotation; }

# The seat's account KEY: its email, or email#organizationUuid when the list holds two
# accounts with that email (#322). Every "email" below that names an account (identities/,
# the rotation, the swap log) is this key, so a unique email reads exactly as before.
current_email() {
  [ -f "$CLAUDE_JSON" ] || die "$CLAUDE_JSON not found"
  accounts_py seat "$CLAUDE_JSON"
}

capture_current() {
  local email="$1" guard="${2:-}"
  [ -n "$email" ] || die "capture_current: no email"
  local dir="$IDENTITIES_DIR/$email"
  mkdir -p "$dir"
  chmod 700 "$IDENTITIES_DIR" "$dir"

  local blob
  blob=$(cred_read) || \
    die "could not read $(cred_source). Is this account fully logged in to Claude Code?"

  # This write replaces whatever snapshot $email already has, and a token-less
  # credential over a good snapshot destroys the only working copy while reporting
  # success. An explicit --capture refuses. A rotation goes on without saving: it is
  # leaving this account, and stopping it would strand the seat on a credential that
  # already does not work while a good account waits.
  local state; state=$(printf '%s' "$blob" | blob_token_state)
  if [ "$state" != "ok" ]; then
    [ "$guard" = guard ] || {
      echo "${YELLOW}warning:${RESET} the live credential $(state_sentence "$state"), so $email's saved identity was left as it is." >&2
      return 0
    }
    die "refusing to capture $email: the live credential in $(cred_source) $(state_sentence "$state").
  Capturing it would overwrite $dir/keychain.json -- possibly a good snapshot -- with an unusable one.
  Log in as $email (/login in Claude Code), then run: claude-switch --capture"
  fi
  # The credential must belong to the account .claude.json names (#494). A Claude Code
  # session still open on the previous account renews its token and writes it back into
  # the store, so after a swap the store can hold one account while oauthAccount names
  # another; saving it would file that account's token under $email. Compared by
  # accountUuid and organizationUuid wherever both sides carry one. An explicit --capture
  # refuses; a rotation leaves $email's saved identity as it is and goes on.
  local owner
  owner=$(printf '%s' "$blob" | $PY -c '
import json, sys
try:
    o = json.loads(sys.stdin.read())
    o = (o.get("claudeAiOauth") or o) if isinstance(o, dict) else {}
except Exception:
    o = {}   # a malformed credential was already refused above, by its token state
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = json.load(f)
    acct = (d.get("oauthAccount") if isinstance(d, dict) else None) or {}
    if not isinstance(acct, dict):
        raise ValueError
except Exception:
    print("UNREADABLE"); sys.exit(0)
print(" ".join(k for k in ("accountUuid", "organizationUuid") if o.get(k) and acct.get(k) and o.get(k) != acct.get(k)))
' "$CLAUDE_JSON")
  if [ "$owner" = UNREADABLE ]; then
    # Whose account the credential is cannot be checked: an explicit --capture does not guess.
    [ "$guard" = guard ] && die "refusing to capture $email: $CLAUDE_JSON could not be read as JSON, so the credential in $(cred_source) cannot be checked against its account. Nothing was saved."
    echo "${YELLOW}warning:${RESET} $CLAUDE_JSON could not be read as JSON, so the credential's account cannot be checked; $email's saved identity was left as it is." >&2
    return 0
  fi
  if [ -n "$owner" ]; then
    local why="the credential in $(cred_source) is not $email's: its ${owner// / and } differ(s) from the oauthAccount in $CLAUDE_JSON. A Claude Code session still open on another account renews its token and writes it back there."
    [ "$guard" = guard ] && die "refusing to capture $email: $why
  Nothing was saved. Close the sessions on the other account (or give each account its own CLAUDE_CONFIG_DIR), log in as $email, then run: claude-switch --capture"
    echo "${YELLOW}warning:${RESET} $why $email's saved identity was left as it is." >&2
    return 0
  fi
  # One email can be two accounts, one per organization (#322). A login to the other
  # organization must never replace the one saved here: it is checked against the saved
  # oauthAccount, in this config dir and in the default one (an isolated capture is
  # copied there). Both sides must name an organization for the check to apply.
  local org_clash
  org_clash=$($PY -I -c '
import json, os, sys
def org(path):
    try:
        with open(path, encoding="utf-8") as f:
            d = json.load(f)
    except (OSError, ValueError):
        return ""
    d = d.get("oauthAccount", d) if isinstance(d, dict) else {}
    return str((d if isinstance(d, dict) else {}).get("organizationUuid") or "").lower()
live = org(sys.argv[1])
for ids in dict.fromkeys(sys.argv[3:]):
    saved = org(os.path.join(ids, sys.argv[2], "oauthAccount.json"))
    if live and saved and saved != live:
        print("%s %s %s" % (saved, live, os.path.join(ids, sys.argv[2])))
        break
' "$CLAUDE_JSON" "$email" "$IDENTITIES_DIR" "$HOME/.claude/identities")
  if [ -n "$org_clash" ]; then
    local saved_org live_org clash_dir
    read -r saved_org live_org clash_dir <<< "$org_clash"
    local why="$email is saved in $clash_dir for organization $saved_org, and this login is organization $live_org."
    [ "$guard" = guard ] && die "refusing to capture $email: $why
  Nothing was saved. Two accounts with one email each need \"org\" in the account list: see 'Two accounts with one email' in hooks/claude-identity/README.md."
    echo "${YELLOW}warning:${RESET} $why $email's saved identity was left as it is." >&2
    return 0
  fi
  # An explicit --capture never saves, under this email, a credential that is already
  # saved under ANOTHER one: it means the store read is not this account's (a wrong
  # Keychain item, an override left set), and saving it would make every later switch
  # to $email log in as the other account. Compared by refresh token, else by the
  # whole blob, against this config dir's identities AND the default ones -- capturing
  # from an isolated dir, the account it could be confused with is saved in the
  # default dir. If the credential ALSO matches $email's own saved identity, this is a
  # re-capture of the same account and the other copy is the stale one: it warns and
  # goes on. Rotation captures (switch saving the outgoing seat) skip the check, so a
  # copy left by an earlier bad capture cannot stop the autopilot. An identity file
  # that exists but cannot be read stops the capture: skipping it could miss the twin.
  if [ "$guard" = guard ]; then
    local verdict
    verdict=$(printf '%s' "$blob" | $PY -c '
import json, os, sys
me, dirs = sys.argv[1].lower(), sys.argv[2:]
raw = sys.stdin.read()
def key(text):
    try:
        t = (json.loads(text).get("claudeAiOauth") or {}).get("refreshToken")
    except Exception:
        t = None
    return ("rt", t) if t else ("blob", text.strip())
k = key(raw)
own, twins = False, []
for ids in dict.fromkeys(dirs):
    if not os.path.isdir(ids):
        continue
    for name in sorted(os.listdir(ids)):
        f = os.path.join(ids, name, "keychain.json")
        try:
            with open(f, encoding="utf-8") as h:
                other = h.read()
        except FileNotFoundError:
            continue
        except OSError as e:
            sys.stderr.write("cannot read %s: %s\n" % (f, e))
            sys.exit(3)
        if key(other) != k:
            continue
        if name.lower() == me:
            own = True
        else:
            twins.append(name)
print(("same " if own else "other ") + ",".join(sorted(set(twins))) if twins else "")
' "$email" "$IDENTITIES_DIR" "$HOME/.claude/identities") \
      || die "could not compare the credential with the saved identities. Nothing was saved."
    case "$verdict" in
      "") ;;
      same\ *) echo "${YELLOW}warning:${RESET} ${verdict#same } also hold(s) $email's credential -- capture that account again." >&2 ;;
      *) die "the credential in $(cred_source) is already saved as ${verdict#other }, so it is not $email's. Nothing was saved. If $email logged in with CLAUDE_CONFIG_DIR set, capture with that same CLAUDE_CONFIG_DIR." ;;
    esac
  fi
  printf '%s' "$blob" > "$dir/keychain.json"
  chmod 600 "$dir/keychain.json"
  # Best effort: a date we could not store must not fail a capture or a swap.
  printf '%s' "$blob" | accounts_py expiry --stdin --record "$email" >/dev/null 2>&1 || true

  $PY - <<PY
import json
d = json.load(open('$CLAUDE_JSON', encoding='utf-8'))
with open('$dir/oauthAccount.json', 'w', encoding='utf-8') as f:
    json.dump(d.get('oauthAccount', {}), f, indent=2)
with open('$dir/userID.txt', 'w', encoding='utf-8') as f:
    f.write(d.get('userID', ''))
PY
  chmod 600 "$dir/oauthAccount.json" "$dir/userID.txt"

  echo "${GREEN}✓${RESET} captured identity ${BOLD}$email${RESET} → $dir"
  if [ "$IDENTITIES_DIR" != "$HOME/.claude/identities" ]; then
    echo "${DIM}The rotation reads ~/.claude/identities unless it runs with this CLAUDE_CONFIG_DIR. To add $email to it:${RESET}"
    echo "  cp -Rp \"$dir\" \"$HOME/.claude/identities/\""
  fi
}

restore_identity() {
  local email="$1"
  local dir="$IDENTITIES_DIR/$email"
  [ -d "$dir" ] || die "no saved state for $email. Run 'claude-switch --capture' while logged in as $email first."
  [ -f "$dir/keychain.json" ] || die "$dir/keychain.json missing"
  [ -f "$dir/oauthAccount.json" ] || die "$dir/oauthAccount.json missing"
  [ -f "$dir/userID.txt" ] || die "$dir/userID.txt missing"

  # Validate EVERYTHING this swap installs before touching the seat. The
  # credential goes in first and the account metadata second, so a metadata
  # file that fails to parse used to leave B's credential under A's name --
  # and the next rotation then captured that mix as A's identity.
  $PY - "$dir" "$email" <<'PYEOF' || die "saved identity for $email is malformed or incomplete — capture it again ('claude-switch --capture' while logged in as $email). Nothing was changed."
import json, os, sys
d, email = sys.argv[1], sys.argv[2]
email, _, org = email.partition("#")   # a key email#org names one organization's account (#322)
json.load(open(os.path.join(d, "keychain.json"), encoding="utf-8"))
acct = json.load(open(os.path.join(d, "oauthAccount.json"), encoding="utf-8"))
if not isinstance(acct, dict) or str(acct.get("emailAddress", "")).lower() != email.lower():
    sys.exit(1)
if org and str(acct.get("organizationUuid", "")).lower() != org.lower():
    sys.exit(1)
if not open(os.path.join(d, "userID.txt"), encoding="utf-8").read().strip():
    sys.exit(1)
PYEOF

  # Tokens, not just JSON: a snapshot whose tokens are empty strings parses fine and
  # logs you out on restore. Refuse before any write.
  local state; state=$(blob_token_state < "$dir/keychain.json")
  if [ "$state" != "ok" ]; then
    # With a swap pending, the seat is already a mix: "staying" would be false, and
    # --capture refuses until the swap is finished.
    if [ -e "$SEAT_STATE.pending" ]; then
      die "refusing to switch to $email: its saved snapshot $(state_sentence "$state").
  A previous switch is still unfinished, so the seat is inconsistent. Finish it with 'claude-switch <an account with a good snapshot>'."
    fi
    die "refusing to switch to $email: its saved snapshot $(state_sentence "$state").
  Restoring $dir/keychain.json would log you out rather than switch you. Staying on the current account.
$(repair_hint "$email")"
  fi

  # Finishing an interrupted swap? Then the live credential is not the
  # outgoing account's, so it is no rollback target, and the pending marker
  # must survive any failure here -- it is the only thing still saying the
  # seat is a mix.
  local recovering=""
  [ -e "$SEAT_STATE.pending" ] && recovering=1
  local prev_blob=""
  [ -n "$recovering" ] || prev_blob=$(cred_read) || prev_blob=""
  cp "$CLAUDE_JSON" "$CLAUDE_JSON.bak-claude-switch"

  # From here until the metadata is published the seat is inconsistent. If this
  # process dies in between (SIGKILL, power), the marker is what tells the next
  # switch not to capture the outgoing "account": it is a mix of two.
  [ -n "$recovering" ] || printf '%s %s\n' "$(current_email)" "$email" > "$SEAT_STATE.pending"

  local blob
  blob=$(cat "$dir/keychain.json")
  cred_write "$blob" || { [ -n "$recovering" ] || rm -f "$SEAT_STATE.pending"; die "credential write failed ($CRED_BACKEND: $(cred_source))"; }
  [ -z "${AIOS_TEST_CRASH_AFTER_CRED:-}" ] || kill -9 $$   # test hook: die between the two writes

  # Own temp (mkstemp) + os.replace, keeping the file's mode: a fixed temp name
  # is shared by any concurrent writer, and a torn .claude.json logs a session out.
  if ! $PY - "$CLAUDE_JSON" "$dir" <<'PYEOF'
import json, os, sys, tempfile
cj, d = sys.argv[1], sys.argv[2]
# Through the link, never over it (#462): os.replace onto a symlink replaces the LINK with a regular
# file, so a .claude.json kept in dotfiles stopped receiving changes. The temp file sits beside the target.
cj = os.path.realpath(cj)
with open(cj, encoding="utf-8") as f:
    data = json.load(f)
with open(os.path.join(d, "oauthAccount.json"), encoding="utf-8") as f:
    data["oauthAccount"] = json.load(f)
with open(os.path.join(d, "userID.txt"), encoding="utf-8") as f:
    data["userID"] = f.read().strip()
# Approve moves between captured accounts of ONE organization, in this same write.
# Claude Code remembers the account each session started on. When the seat moves to
# a pair that is not in approvedAccountMoves, the session stops on "This session
# belongs to another account" until a human answers, and every subagent call fails
# with it. That is the stall rotation exists to prevent. Within one organization the
# history stays with the same owner, so the answer is always "continue". Only pairs
# that are absent are written: an explicit false stays false. Moves across
# organizations are never approved here. AIOS_APPROVE_SAME_ORG_MOVES=0 turns this off.
if os.environ.get("AIOS_APPROVE_SAME_ORG_MOVES", "1") != "0":
    org = data["oauthAccount"].get("organizationUuid") or ""
    moves = data.get("approvedAccountMoves", {})
    if org and isinstance(moves, dict):
        root = os.path.dirname(os.path.abspath(d))
        peers = []
        for name in sorted(os.listdir(root)):
            try:
                with open(os.path.join(root, name, "oauthAccount.json"), encoding="utf-8") as f:
                    acct = json.load(f)
            except (OSError, ValueError):
                continue
            if isinstance(acct, dict) and acct.get("organizationUuid") == org and acct.get("accountUuid"):
                peers.append(acct["accountUuid"])
        for a in peers:
            for b in peers:
                if a != b:
                    moves.setdefault(f"login:{a}:{org}>login:{b}:{org}", True)
        if moves:
            data["approvedAccountMoves"] = moves
# Moves ACROSS organizations, only when the operator asked for it. Rotating between
# accounts of different organizations stops every open session on the same dialog at
# its next request, and answering it with "Copy" forks the session: a new id, no Remote
# Control, a registry name the inbox no longer finds. An operator whose captured
# accounts are all theirs can say so once: AIOS_APPROVE_CROSS_ORG_MOVES=1, or an
# `approve-cross-org-moves` file in the identities folder (a rotation fired by the
# watcher does not see the shell's environment). Same limits as above: captured
# accounts only, absent pairs only. Off by default: which organization a conversation
# continues under is a data decision.
_ids_root = os.path.dirname(os.path.abspath(d))
if (os.environ.get("AIOS_APPROVE_CROSS_ORG_MOVES") == "1"
        or os.path.isfile(os.path.join(_ids_root, "approve-cross-org-moves"))):
    moves = data.get("approvedAccountMoves", {})
    if isinstance(moves, dict):
        seats = []
        for name in sorted(os.listdir(_ids_root)):
            try:
                with open(os.path.join(_ids_root, name, "oauthAccount.json"), encoding="utf-8") as f:
                    acct = json.load(f)
            except (OSError, ValueError):
                continue
            if isinstance(acct, dict) and acct.get("accountUuid") and acct.get("organizationUuid"):
                seats.append((acct["accountUuid"], acct["organizationUuid"]))
        for a in seats:
            for b in seats:
                if a != b:
                    moves.setdefault(f"login:{a[0]}:{a[1]}>login:{b[0]}:{b[1]}", True)
        if moves:
            data["approvedAccountMoves"] = moves
mode =os.stat(cj).st_mode & 0o777
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(cj)), prefix=".claude.json.", suffix=".tmp")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
    if os.environ.get("AIOS_TEST_FAIL_BEFORE_PUBLISH"):   # test hook: fail before the write lands
        raise SystemExit(1)
    os.chmod(tmp, mode)
    os.replace(tmp, cj)
    if os.environ.get("AIOS_TEST_FAIL_AFTER_PUBLISH"):   # test hook: fail after the write landed
        raise SystemExit(1)
except BaseException:
    try:
        os.unlink(tmp)
    except OSError:
        pass
    raise
PYEOF
  then
    # The child failed -- but maybe AFTER its replace landed. Judge by what is
    # on disk, never by the exit code alone: rolling the credential back under
    # published metadata would create the very mix this code exists to prevent.
    if [ "$(current_email | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$email" | tr '[:upper:]' '[:lower:]')" ]; then
      echo "${YELLOW}note: metadata update reported an error but was published; keeping the swap${RESET}" >&2
    elif [ -n "$recovering" ]; then
      die "could not update $CLAUDE_JSON while finishing an interrupted switch — the seat is still inconsistent and still marked pending. Run 'claude-switch $email' again, or /login."
    elif [ -n "$prev_blob" ] && cred_write "$prev_blob"; then
      rm -f "$SEAT_STATE.pending"
      die "could not update $CLAUDE_JSON — credential rolled back; still on the previous account"
    else
      die "could not update $CLAUDE_JSON AND could not restore the previous credential — the seat is inconsistent. Run 'claude-switch $email' to finish (a pending marker makes that safe), or /login."
    fi
  fi
  bump_generation
  rm -f "$SEAT_STATE.pending"

  echo "${GREEN}✓${RESET} switched to ${BOLD}$email${RESET}"
  echo "${DIM}backup: $CLAUDE_JSON.bak-claude-switch${RESET}"
  echo "${YELLOW}note:${RESET} any running Claude Code session still holds the previous token in memory. Restart it (or open a new terminal) to use the new identity."
}

# ---- seat lock ----
# One seat, one writer. Two `switch` runs that overlap -- two watcher ticks, the
# fallback agent and a statusLine kick, a human switch during a rotation -- both
# read the outgoing account from .claude.json, and the later one then captures
# the credential the earlier one just installed and saves it under the OUTGOING
# account's name. That account's own credential is then gone from disk, and
# nothing errors. So capture + swap run under an exclusive lock.
#
# flock() locks the open file description: bash opens fd 9, a short Python child
# locks that inherited descriptor and exits, and the lock stays held by bash's
# fd 9 until this script exits -- crash included, so there is no stale lock to
# clean up (a stale lock would silently switch rotation off). Non-blocking: a
# contender exits 75 (EX_TEMPFAIL) at once and changes nothing.
#
# On macOS the credential is a Keychain item named after the config dir (see
# keychain_service_default), so the lock lives in the default config dir and is
# named after the item it guards; on the file backend the credential is per
# config dir, and so is the lock.
SEAT_BUSY=75
# Lock, generation and pending marker share one base path. _fs.seat_state_base()
# computes the same path for the Python side.
if [ "$CRED_BACKEND" = keychain ]; then
  SEAT_STATE="$HOME/.claude/.switch-$KEYCHAIN_SERVICE"   # one Keychain item, one lock
else
  SEAT_STATE="$CONFIG_DIR/.switch"
fi

# Seat generation: +1 on every completed swap, written under the lock. A
# decision (the watcher's) or a sample (the cache's) records the generation it
# saw; if it differs when acted on, the seat moved in between -- including
# A->B->A, where the email alone would still match.
seat_generation() { local g; g=$(cat "$SEAT_STATE.gen" 2>/dev/null) || g=0; case "$g" in ''|*[!0-9]*) g=0 ;; esac; echo "$g"; }
bump_generation() {
  local next=$(( $(seat_generation) + 1 ))
  printf '%s\n' "$next" > "$SEAT_STATE.gen.$$" && mv -f "$SEAT_STATE.gen.$$" "$SEAT_STATE.gen"
}

seat_lock() {
  mkdir -p "$(dirname "$SEAT_STATE")"
  exec 9>>"$SEAT_STATE.lock"
  local rc=0
  $PY - <<'PYEOF' || rc=$?
import sys
try:
    import fcntl
except ImportError:
    sys.exit(2)          # no flock on this Python: proceed unlocked, as before
try:
    fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
except OSError:
    sys.exit(75)
PYEOF
  case "$rc" in
    0) ;;
    75) echo "${YELLOW}another account switch is in progress — nothing changed${RESET}" >&2; exit "$SEAT_BUSY" ;;
    # Only a Python WITHOUT fcntl (native Windows) runs unlocked, as before this
    # lock existed. Any other failure -- the child killed before it locked --
    # is "could not establish protection", and proceeding would be a guess.
    2) echo "${YELLOW}warning: no file locking on this platform; switching unlocked${RESET}" >&2 ;;
    *) die "could not take the seat lock (rc $rc) — nothing changed" ;;
  esac
}

# ---- subcommands ----

cmd_whoami() {
  local cur; cur=$(current_email)
  [ -n "$cur" ] || die "could not detect current account from $CLAUDE_JSON"
  local accts; accts=$(parse_accounts)
  # `grep -c .` EXITS 1 on zero matches, and under `set -e` a failing command
  # substitution in an assignment aborts the function -- so an operator with no
  # accounts yet got exit 1 and NO output at all, silently, instead of the
  # "not in rotation" branch below that was written for exactly that case.
  # `|| true` restores the intent.
  local total; total=$(printf '%s\n' "$accts" | grep -c . || true)
  local idx; idx=$(printf '%s\n' "$accts" | awk -v c="$cur" '$0==c {print NR; exit}')
  local next=""
  if [ -n "$idx" ] && [ "$total" -gt 1 ]; then
    next=$(accounts_py next "$cur" 2>/dev/null) || next=""
  fi

  echo "${BOLD}Currently:${RESET} ${GREEN}$cur${RESET}"
  # The organization tells apart two accounts with one email (#322); the list's `org` is it.
  local org; org=$($PY -I -c 'import json,sys; print((json.load(open(sys.argv[1], encoding="utf-8")).get("oauthAccount") or {}).get("organizationUuid") or "")' "$CLAUDE_JSON" 2>/dev/null) || org=""
  [ -z "$org" ] || echo "${DIM}organization $org${RESET}"
  # "Currently" is the SEAT -- what this tool swaps. A session started with a
  # token runs on another account, and would otherwise read the seat as its own.
  if [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]; then
    echo "${YELLOW}this session runs on a token, not on the seat: ${AIOS_ACCOUNT_EMAIL:-account unknown (set AIOS_ACCOUNT_EMAIL)}${RESET}"
  fi
  if [ -n "$idx" ]; then
    echo "${DIM}($idx of $total in rotation)${RESET}"
  else
    local add_args="$cur"
    case "$cur" in *#*) add_args="${cur%%#*} --org ${cur#*#} --alias <name>" ;; esac
    echo "${YELLOW}(not in rotation — 'claude-switch --capture' will save it anyway; add it with 'claude-switch --add $add_args')${RESET}"
  fi
  if [ -n "$next" ]; then
    echo "${BOLD}Next:${RESET}      ${BLUE}$next${RESET}   ${DIM}(claude-switch to rotate)${RESET}"
  fi
}

# Where a credential stands. Informs, never blocks. For the ACTIVE account it reads
# the LIVE credential, because the saved copy only moves on a swap or a capture: a
# healthy account in use for weeks would otherwise read as expired. The blob goes
# through stdin so it never appears in a process list, and only the date comes back,
# which is also stored so a later reading of availability needs no credential.
expiry_note() {  # expiry_note <email> <current-email>
  local verdict blob
  if [ "$1" = "$2" ]; then
    blob=$(cred_read) || { printf '  %s' "${DIM}(live credential unreadable — expiry unknown)${RESET}"; return 0; }
    verdict=$(printf '%s' "$blob" | accounts_py expiry --stdin --record "$1") || verdict=unknown
    blob=""
  else
    verdict=$(accounts_py expiry --email "$1") || verdict=unknown
  fi
  case "$verdict" in
    expired\ *) printf '  %s' "${YELLOW}⚠ refresh token expired ${verdict#expired }${RESET}" ;;
  esac
}

cmd_list() {
  local cur; cur=$(current_email)
  accounts_py sync-expiry "$cur"
  local table; table=$(accounts_py availability --current "$cur" --table)
  [ -n "$table" ] || die "no accounts yet. Add them with: claude-switch --add <email> [--alias <name>]"
  echo "${BOLD}Accounts:${RESET}"
  local i=1
  local email alias rotating plan reason avail
  while IFS=$'\x1f' read -r email alias rotating plan reason avail; do
    [ -n "$email" ] || continue
    local marker=" "
    [ "$email" = "$cur" ] && marker="●"
    local saved="${DIM}(not saved)${RESET}"
    # The dir alone proves nothing: the watcher's record_state creates it to
    # hold last-limits.json for accounts it has only ever SEEN. Saved means
    # restorable, and restore dies without all three files — so test for those.
    local d="$IDENTITIES_DIR/$email"
    if [ -f "$d/keychain.json" ] && [ -f "$d/oauthAccount.json" ] && [ -f "$d/userID.txt" ]; then
      # Report what the snapshot CONTAINS, so a dead one is visible here instead of
      # at the login screen it causes (#255).
      local st; st=$( { blob_token_state < "$d/keychain.json"; } 2>/dev/null ) || st=unreadable
      if [ "$st" = "ok" ]; then
        saved="${GREEN}✓ saved${RESET}"
      else
        saved="${RED}✗ BROKEN — $(state_sentence "$st"); see 'claude-switch --help' to renew it${RESET}"
      fi
    fi
    local slot="-"
    if [ "$rotating" = 1 ]; then slot="$i"; i=$(( i + 1 )); fi
    local extras=""
    [ -z "$alias" ] || extras="$extras ${DIM}alias $alias${RESET}"
    [ -z "$plan" ] || extras="$extras ${DIM}$plan${RESET}"
    [ "$rotating" = 1 ] || extras="$extras ${DIM}not in rotation${reason:+: $reason}${RESET}"
    [ -z "$avail" ] || extras="$extras ${DIM}— $avail${RESET}"
    printf "  %s %s. %-30s %s%s%s\n" "$marker" "$slot" "$email" "$saved" "$(expiry_note "$email" "$cur")" "$extras"
  done <<< "$table"
  echo ""
  echo "${DIM}● = currently active · use 'claude-switch {email|alias}' or bare 'claude-switch' to rotate${RESET}"
}

cmd_switch() {
  if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    cat <<USAGE
claude-switch — rotate or jump between Anthropic accounts.

Usage:
  claude-switch                    rotate to the next account, past expired ones
  claude-switch {email|alias}      switch to a specific account
  claude-switch --capture          save current identity to ~/.claude/identities/
  claude-switch --list             show all accounts + saved state + expiry
  claude-switch --availability     who can take you and why not, as JSON
  claude-switch --order "a,b,c"    reorder the rotation, showing where you would fall
  claude-switch --enable {account}   put an account in rotation
  claude-switch --disable {account} [--reason why]   keep it, out of rotation
  claude-switch --add {email} [--alias a] [--org uuid] [--plan p] [--disabled] [--reason why]
  claude-switch --help             this

Two accounts with one email (a company seat and a personal plan) each need --org, the
organizationUuid claude-whoami prints, and an alias: switch to them by alias.

The list lives in ${AIOS_ACCOUNTS_FILE:-~/.aios/accounts.json}. Changes are logged beside it.

First-time setup per account:
  1. Be logged into that Anthropic account in Claude Code (normal /login flow)
  2. Run: claude-switch --capture
  3. Repeat for each account in the list (claude-switch --add {email})

To renew an account whose refresh token expired, without touching the current seat, use
a config dir of its own (one per account: a /login in a dir already holding another
account can revoke that account's token):
  CLAUDE_CONFIG_DIR=~/.claude-acct-{email} claude    # /login as that account, then /exit
  CLAUDE_CONFIG_DIR=~/.claude-acct-{email} claude-switch --capture
  cp -Rp ~/.claude-acct-{email}/identities/{email} ~/.claude/identities/

To renew an account that --list shows as BROKEN, without touching the current seat, use
a config dir of its own (one per account: a /login in a dir already holding another
account can revoke that account's token):
  CLAUDE_CONFIG_DIR=~/.claude-acct-{email} claude    # /login as that account, then /exit
  CLAUDE_CONFIG_DIR=~/.claude-acct-{email} claude-switch --capture
  cp -Rp ~/.claude-acct-{email}/identities/{email} ~/.claude/identities/

Safety:
  - Swaps the credential blob ($(cred_source)) + .claude.json oauthAccount + userID
  - Always captures outgoing identity before swap (refresh tokens rotate)
  - Never touches mcpServers, project configs, or history
  - Backup written to $CLAUDE_JSON.bak-claude-switch on every swap
USAGE
    return 0
  fi

  if [ "${1:-}" = "--capture" ]; then
    seat_lock
    [ ! -e "$SEAT_STATE.pending" ] || die "a previous switch was interrupted, so the live credential may not match $CLAUDE_JSON. Finish it with 'claude-switch <email>' (or /login), then capture."
    local cur; cur=$(current_email)
    [ -n "$cur" ] || die "could not detect current account from $CLAUDE_JSON"
    capture_current "$cur" guard
    return 0
  fi

  if [ "${1:-}" = "--list" ]; then
    cmd_list
    return 0
  fi

  case "${1:-}" in
    --availability)
      local cur; cur=$(current_email 2>/dev/null) || cur=""
      accounts_py sync-expiry "$cur"
      accounts_py availability --current "$cur" --json
      return 0
      ;;
    --order|--enable|--disable|--add)
      [ -n "${2:-}" ] || die "$1 needs an argument. See: claude-switch --help"
      local verb="${1#--}" arg="$2" cur
      shift 2
      cur=$(current_email 2>/dev/null) || cur=""
      accounts_py "$verb" "$arg" --current "$cur" "$@"
      return 0
      ;;
  esac

  local target="${1:-}"
  if [ -n "$target" ]; then target=$(accounts_py resolve "$target"); fi
  seat_lock
  local cur; cur=$(current_email)
  # The watcher decides from a sample of one seat and then asks for a swap. If
  # the seat moved in between (another switch won the lock first), that decision
  # is about an account we are no longer on: refuse it rather than rotate twice.
  if [ -n "${AIOS_SWITCH_EXPECT_FROM:-}" ] && [ "$cur" != "$AIOS_SWITCH_EXPECT_FROM" ]; then
    echo "${YELLOW}seat is $cur, not $AIOS_SWITCH_EXPECT_FROM as expected — nothing changed${RESET}" >&2
    exit "$SEAT_BUSY"
  fi
  if [ -n "${AIOS_SWITCH_EXPECT_GEN:-}" ] && [ "$(seat_generation)" != "$AIOS_SWITCH_EXPECT_GEN" ]; then
    echo "${YELLOW}the seat changed since this decision (generation $AIOS_SWITCH_EXPECT_GEN → $(seat_generation)) — nothing changed${RESET}" >&2
    exit "$SEAT_BUSY"
  fi

  if [ -z "$target" ]; then
    local accts; accts=$(parse_accounts)
    local total; total=$(printf '%s\n' "$accts" | grep -c . || true)   # see cmd_whoami: exits 1 on zero
    [ "$total" -ge 1 ] || die "no accounts in rotation. Add them with: claude-switch --add <email>"
    target=$(accounts_py next "$cur")
    [ -n "$target" ] || die "no account to rotate to: none other than this one is in rotation with a valid refresh token. See: claude-switch --help"
  fi

  # "Already on" is only true of a consistent seat. With a swap pending, the
  # metadata may name $cur while the credential is another account's: install
  # the target anyway, which is what makes the two agree again.
  [ "$target" != "$cur" ] || [ -e "$SEAT_STATE.pending" ] || { echo "${YELLOW}already on $target${RESET}"; return 0; }

  if [ -e "$SEAT_STATE.pending" ]; then
    # The last swap died between its two writes: what reads as "$cur" is a mix
    # of two accounts, and capturing it would overwrite $cur's good copy.
    echo "${YELLOW}finishing an interrupted switch ($(cat "$SEAT_STATE.pending")) — not capturing the outgoing seat${RESET}" >&2
  else
    echo "${DIM}capturing outgoing identity ($cur) before swap...${RESET}"
    capture_current "$cur"
  fi

  restore_identity "$target"

  # Remote Control drops in every session when the account changes. Re-attach now,
  # not at the watcher's next tick (up to 30 min away, or the next turn anyone takes).
  # It returns at once (the re-attach runs detached) and never fails the switch.
  $PY "$SELF_DIR/_watch.py" --rc-after-switch "$target" "$SELF_DIR/claude-identity.sh" </dev/null >/dev/null 2>&1 || true

  # A manual swap is still a swap: the watcher's cooldown and its "is this
  # sample from before the last swap?" check both read swap-log.jsonl, and a
  # swap they cannot see lets a pre-swap sample decide about the new seat.
  # The watcher logs its own swaps (with reason and numbers) and says so.
  if [ -z "${AIOS_SWITCH_LOGGED:-}" ]; then
    $PY - "$CONFIG_DIR/swap-log.jsonl" "$cur" "$target" <<'PYEOF' || true
import json, sys, time
with open(sys.argv[1], "a", encoding="utf-8") as f:
    f.write(json.dumps({"ts": int(time.time()), "from": sys.argv[2], "to": sys.argv[3],
                        "action": "rotate", "reason": "manual", "rc": 0}) + "\n")
PYEOF
  fi
}

# The cache + watch logic lives in sibling .py files (stdin flows naturally
# to standalone scripts; heredocs hijacked stdin).
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"

# `cache` reads stdin (a statusline payload) and writes rate-limit-cache.json.
# Claude Code's Stop hook payload does NOT include rate_limits; only the
# statusline does. Since #292 the status line itself (context-monitor.py) writes
# the cache in its own process, so this subcommand is kept for status lines an
# operator composed themselves (`tee >(... cache) | their-own-line`).
#
# _cache.py does start the watcher, at most every 30 seconds (it rotates accounts and
# reconnects Remote Control after a /login); the launchd/scheduled task also polls it.
cmd_cache() {
  $PY "$SELF_DIR/_cache.py"
}

cmd_watch() {
  # _watch.py used to take a `primary` arg for come-home logic; come-home
  # was removed 2026-04-23 for topology-independence. Only self-path now.
  if [ "${1:-}" = "--threshold" ]; then
    # Ask the process that actually enforces it. Reading a number out of this
    # file would just recreate the second source of truth we deleted.
    $PY "$SELF_DIR/_watch.py" --threshold
    return
  fi
  $PY "$SELF_DIR/_watch.py" "$0"
}

# ---- dispatch ----
case "${1:-}" in
  whoami)  shift; cmd_whoami "$@" ;;
  list)    shift; cmd_list "$@" ;;
  switch)  shift; cmd_switch "$@" ;;
  cache)   shift; cmd_cache "$@" ;;
  watch)   shift; cmd_watch "$@" ;;
  # The stored rotation setting (#430). A subcommand of its own, not a `switch` flag: an older
  # script given an unknown `switch --flag` reads it as an account name and enters the swap path,
  # while an unknown SUBCOMMAND is refused below. The App and Glass also only send it once
  # `--availability` carries `rotation_setting`. _watch.py reads and writes; nothing here does.
  rotation) shift; exec $PY "$SELF_DIR/_watch.py" --rotation "$@" ;;
  ""|-h|--help)
    # Print the INSTALL + SUBCOMMANDS block from this file
    awk '/^# ============================/{if (++n==2 || n==4 || n==6) print; next} n>=1 && n<=6 {print}' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *)
    die "unknown subcommand: ${1}. Try: $0 --help"
    ;;
esac
