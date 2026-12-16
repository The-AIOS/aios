#!/usr/bin/env bash

# ── Resolve a python that RUNS (Windows) ─────────────────────────────────────
# On Windows `python3` is a Microsoft Store App Execution Alias: a real file on
# PATH that satisfies every existence probe, exits 49 and produces nothing. A
# test that shells out to it does not fail for its own reason — it fails, or
# worse reports a CONTROL as inconclusive, for an environmental one. Same probe
# hooks/claude-identity/claude-identity.sh and mcps/setup.sh already use.
# $PYBIN is used UNQUOTED so `py -3` word-splits.
PYBIN=""
for _cand in python3 python "py -3"; do
  if $_cand -c 'import sys' >/dev/null 2>&1; then PYBIN="$_cand"; break; fi
done
if [ -z "$PYBIN" ]; then
  echo "SKIP: no working Python found (tried python3, python, py -3)" >&2
  exit 0
fi

# ─────────────────────────────────────────────────────────────────────────────
# connect.sh — the Google connector's one-command setup
#
# The thing worth asserting is the DERIVATION, not the happy path. Before this
# script, the set of Google APIs an operator had to enable was written down in
# three places — connector.json's `--permissions`, the setup doc's numbered
# list, and the oauth template's `scopes` array — and all three had drifted
# apart: the doc told you to enable a Chat API nothing requested, and the
# template's scopes omitted Gmail, contacts and forms entirely.
#
# Nobody noticed because the failure is late and misleading. A scope whose API
# is off consents fine, exposes the tool, and returns `403 SERVICE_DISABLED` at
# the first call, which reads like an auth problem. So this suite asserts the
# property that makes that impossible: exactly ONE list exists, every permission
# group resolves through it, and an unmapped group STOPS the script instead of
# quietly producing a half-enabled project.
#
# The gcloud stub is what makes the rest testable — every mutating path is
# exercised without a Google account, and the stub records its calls so
# `--dry-run` can be proven to mutate nothing rather than assumed to.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; return 0; }

SCRIPT="mcps/google-workspace-mcp/connect.sh"
MANIFEST="mcps/google-workspace-mcp/connector.json"
TMP="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$TMP"' EXIT

[ -f "$SCRIPT" ] || { printf '  FAIL  %s does not exist\n' "$SCRIPT"; exit 1; }

# ── a gcloud that records instead of calling Google ──────────────────────────
mk_gcloud(){ # $1 = bin dir · $2 = "authed"|"anon" · $3 = existing project ids (may be empty)
  mkdir -p "$1"
  cat > "$1/gcloud" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\$GCLOUD_LOG"
case "\$1 \$2" in
  "auth list")      [ "$2" = authed ] && printf 'operator@%s\n' "\$STUB_DOMAIN" ;;
  "projects list")  printf '%s\n' "$3" ;;
  "projects create") exit 0 ;;
  "services enable") exit 0 ;;
  "services list")  printf '%s\n' "\$STUB_ENABLED" ;;
  "projects describe") printf '%s\n' "\${STUB_PARENT:-}" ;;
esac
exit 0
STUB
  chmod +x "$1/gcloud"
}

run(){ # run connect.sh with a controlled PATH; echoes output, sets RC
  local bin="$1"; shift
  OUTPUT="$(PATH="$bin:$PATH" bash "$SCRIPT" "$@" 2>&1)"; RC=$?
}

echo "── 1. the API set derives from connector.json, and covers every group ──"
PERM_GROUPS="$($PYBIN -c '
import json,sys
a=json.load(open(sys.argv[1]))["register"]["args"]
print("\n".join(x.split(":")[0] for x in a[a.index("--permissions")+1:] if not x.startswith("-")))' "$MANIFEST")"
NGROUPS="$(printf '%s\n' "$PERM_GROUPS" | grep -c .)"
APIS="$(bash "$SCRIPT" --print-apis 2>&1)"; RC=$?
NAPIS="$(printf '%s\n' "$APIS" | grep -c .)"
if [ "$RC" -ne 0 ]; then
  no "--print-apis failed" "$APIS"
elif [ "$NGROUPS" -lt 5 ]; then
  no "only $NGROUPS permission groups parsed — the manifest probe is broken, not the manifest"
elif [ "$NAPIS" -eq "$NGROUPS" ]; then
  ok "$NGROUPS permission groups → $NAPIS APIs, one each"
else
  no "$NGROUPS groups produced $NAPIS APIs" "$APIS"
fi

# every API is a plausible service name, and the list has no duplicates
BAD="$(printf '%s\n' "$APIS" | grep -vE '^[a-z0-9-]+\.googleapis\.com$' | grep . || true)"
[ -z "$BAD" ] && ok "every derived entry is an API service name" || no "not API service names: $BAD"
DUPES="$(printf '%s\n' "$APIS" | sort | uniq -d | grep . || true)"
[ -z "$DUPES" ] && ok "no duplicate APIs" || no "duplicated: $DUPES"

echo "── 2. CONTROL — an unmapped permission group must STOP the script ──"
# This is the assertion the whole design rests on. If a new service can be added
# to the manifest and silently produce a project missing its API, the derivation
# buys nothing. Inject a bogus group and require a hard failure that NAMES it.
FIXDIR="$TMP/fixture"; mkdir -p "$FIXDIR"
cp "$SCRIPT" "$FIXDIR/connect.sh"
$PYBIN - "$MANIFEST" "$FIXDIR/connector.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
args = d["register"]["args"]
args.insert(args.index("--permissions") + 1, "quantumdrive:full")
json.dump(d, open(sys.argv[2], "w"), indent=2)
PY
if grep -q 'quantumdrive' "$FIXDIR/connector.json"; then
  ok "injection assertion: the fixture really contains the unmapped group"
  OUT="$(bash "$FIXDIR/connect.sh" --print-apis 2>&1)"; RC=$?
  if [ "$RC" -eq 0 ]; then
    no "an unmapped group produced a SUCCESSFUL API list" "$OUT"
  elif printf '%s' "$OUT" | grep 'quantumdrive' >/dev/null; then
    ok "unmapped group fails loudly and names the group"
  else
    no "it failed, but without naming the offending group" "$OUT"
  fi
else
  no "fixture injection did not take — this check proves nothing"
fi

echo "── 3. one list, and it lives in the script's mapping only ──"
# Extract api_for()'s line range and require every API-service literal in the
# file to sit inside it. A second hardcoded list anywhere else is the drift this
# change removes, so it fails the build rather than waiting to be noticed.
START="$(grep -n '^api_for()' "$SCRIPT" | head -1 | cut -d: -f1)"
END="$(awk -v s="$START" 'NR>s && /^}/ {print NR; exit}' "$SCRIPT")"
if [ -n "$START" ] && [ -n "$END" ]; then
  OUTSIDE="$(grep -nE '[a-z0-9-]+\.googleapis\.com' "$SCRIPT" \
    | awk -F: -v s="$START" -v e="$END" '$1 < s || $1 > e' | grep . || true)"
  [ -z "$OUTSIDE" ] \
    && ok "every API literal is inside api_for() (lines $START-$END)" \
    || no "API name written outside the mapping:" "$OUTSIDE"
else
  no "could not locate api_for() — the structural check cannot run"
fi

# and the docs must not restate it either — they defer to --print-apis
DOCDRIFT=""
for d in mcps/google-workspace-mcp/personal-account-setup.md mcps/google-workspace-mcp/README.md; do
  [ -f "$d" ] || continue
  grep -qE '^[^h]*[a-z0-9-]+\.googleapis\.com' "$d" && DOCDRIFT="$DOCDRIFT $d"
done
[ -z "$DOCDRIFT" ] \
  && ok "setup docs restate no API list" \
  || no "a doc hardcodes API names again:$DOCDRIFT" "point at --print-apis instead"
grep -q -- '--print-apis' mcps/google-workspace-mcp/personal-account-setup.md \
  && ok "the setup doc points at --print-apis" \
  || no "personal-account-setup.md does not reference --print-apis"

# The copy in SETUP.md was PROSE, not a literal -- "the core seven (Drive, Docs,
# Sheets, Slides, Calendar, Tasks, Gmail) plus People API for contacts ... and Chat
# API if you add chat" -- so a check for `*.googleapis.com` would have missed it
# entirely, which is how it drifted to naming an API nothing requests. Catch the
# shape instead: a line that says "API" and names three or more of the services is
# an enumeration of the list, wherever it lives.
#
# A line that names the services WITHOUT saying "API" is a value statement ("enables
# Calendar, Tasks, Drive ...") and is fine -- it tells an operator what they get, it
# does not send them to go and enable things.
ENUM="$($PYBIN tests/fixtures/google-connect-enum-scan.py)"
[ -z "$ENUM" ] \
  && ok "no doc enumerates the APIs to enable in prose either" \
  || no "a doc re-enumerates the API list:" "$ENUM"


# CONTROLS for that scanner. A drift detector with no controls is the thing it is
# meant to prevent: it would report "clean" just as convincingly if it were broken,
# and it very nearly was -- the first version fired on an unrelated SETUP.md note
# about USER.md Sources, and an earlier one MISSED the copy whose service names sat
# in a blockquote on the following line. So each historical copy is replayed as a
# fixture and must still be caught, and the coincidence must stay silent.
CTL="$TMP/enumctl"; mkdir -p "$CTL"
cp tests/fixtures/google-connect-enum-scan.py "$CTL/scan.py"
ctl(){ # $1 label · $2 expect(catch|silent) · stdin = the fixture
  rm -f "$CTL/SETUP.md"; cat > "$CTL/SETUP.md"
  R="$(cd "$CTL" && $PYBIN scan.py)"
  if [ "$2" = catch ]; then
    [ -n "$R" ] && ok "scanner control: $1 → caught" || no "scanner control: $1 → MISSED" "the detector cannot see a copy it is supposed to catch"
  else
    [ -z "$R" ] && ok "scanner control: $1 → silent" || no "scanner control: $1 → false positive" "$R"
  fi
}
ctl "prose copy (the SETUP.md one)" catch <<'FIX'
so your Cloud project needs the matching nine APIs enabled — the core seven (Drive, Docs, Sheets, Slides, Calendar, Tasks, Gmail) plus People API for `contacts` and Forms API for `forms`.
FIX
ctl "list on the line AFTER the instruction" catch <<'FIX'
**2. Enable APIs** — APIs & Services → **Library** → enable each (search → Enable).
> **Drive · Docs · Sheets · Slides · Calendar · Tasks · Gmail** — the core seven
FIX
ctl "service→API mapping (the TROUBLESHOOTING one)" catch <<'FIX'
2. **Enable the matching Google API** for each service you added — People for `contacts`,
   Forms for `forms`, Google Chat for `chat`, Apps Script for `appscript`, Custom Search for
   `search`.
FIX
ctl "unrelated prose using both words far apart" silent <<'FIX'
**What Claude asks you** (only if needed):
- Your Google email (for Calendar/Tasks/Drive)
- **Which Google Tasks list to read.** Without it the Tasks source is enabled but never queried — `/aios:today` will have no tasks. Get the ID from the Tasks API (`tasklists.list`).
FIX

echo "── 3a. no doc hands the operator a hand-typed --permissions list ──"
# The SEVENTH copy of this fact was not an API list at all -- it was a
# `--permissions` list inside a `uvx` command that mcps-setup.md told the
# operator to run, and it had drifted to SIX services while the connector
# requested nine. Following it produced a server that started fine and 403'd on
# Gmail at the first call. Same class as the API list, different surface, so it
# needs its own assertion: a LIST is three or more service:level tokens on ONE
# line -- that is the shape someone copies. Individual services named in
# explanatory prose (`chat:full` is off by default, `search:full` needs a key)
# are not a list and must not fire.
SVC='(drive|sheets|slides|docs|calendar|tasks|gmail|contacts|forms|chat|search|appscript):(full|readonly|organize|drafts|send)'
perm_lists(){ # $1 = file → prints "path:line" for any line carrying >=3 tokens
  grep -nE -- "$SVC" "$1" 2>/dev/null | while IFS= read -r hit; do
    ln="${hit%%:*}"; body="${hit#*:}"
    n="$(printf '%s' "$body" | grep -oE -- "$SVC" | sort -u | grep -c .)"
    [ "$n" -ge 3 ] && printf '%s:%s(%s tokens) ' "$1" "$ln" "$n"
  done
}
HARD=""
for f in SETUP.md README.md CHEATSHEET.md TOOLS.md plugins/aios/commands/mcps-setup.md \
         mcps/google-workspace-mcp/README.md mcps/google-workspace-mcp/personal-account-setup.md \
         mcps/google-workspace-mcp/TROUBLESHOOTING.md; do
  [ -f "$f" ] || continue
  HARD="$HARD$(perm_lists "$f")"
done
[ -z "$HARD" ] \
  && ok "no hand-typed --permissions list outside connector.json" \
  || no "a doc hard-codes the permission list:" "$HARD
        connector.json is its only home; connect.sh --finish prints the registration from it"

# CONTROLS — the exact drifted line that shipped, and the prose that must not fire.
CTL2="$TMP/permctl"; mkdir -p "$CTL2"
printf '%s\n' 'ask user to run `uvx workspace-mcp --single-user --permissions drive:full sheets:full slides:full docs:full calendar:full tasks:full`' > "$CTL2/SETUP.md"
R="$(cd "$CTL2" && grep -nE -- "$SVC" SETUP.md | while IFS= read -r h; do b="${h#*:}"; n="$(printf '%s' "$b" | grep -oE -- "$SVC" | sort -u | grep -c .)"; [ "$n" -ge 3 ] && echo hit; done)"
[ -n "$R" ] && ok "control: the drifted uvx list → caught" || no "control: the real drifted list → MISSED"
printf '%s\n' '**Google Chat is off by default.** Add `chat:full` (or `chat:readonly`) for spaces.' > "$CTL2/SETUP.md"
R="$(cd "$CTL2" && grep -nE -- "$SVC" SETUP.md | while IFS= read -r h; do b="${h#*:}"; n="$(printf '%s' "$b" | grep -oE -- "$SVC" | sort -u | grep -c .)"; [ "$n" -ge 3 ] && echo hit; done)"
[ -z "$R" ] && ok "control: prose naming one service → silent" || no "control: prose fired a false positive"

echo "── 3c. a session can drive it without parsing prose ──"
BIN="$TMP/drv"; mk_gcloud "$BIN" authed ""
export GCLOUD_LOG="$TMP/drv.log"; : > "$GCLOUD_LOG"; export STUB_DOMAIN=example.com STUB_ENABLED=""
export GOOGLE_WORKSPACE_CRED_DIR="$TMP/drvcreds"
run "$BIN" --dry-run
ID="$(printf '%s' "$OUTPUT" | sed -n 's/^AIOS_PROJECT_ID=//p')"
{ [ -n "$ID" ] && [ "$(printf '%s' "$ID" | grep -c .)" = 1 ]; } \
  && ok "one stable AIOS_PROJECT_ID= line ($ID)" \
  || no "no single machine-readable project id line" "a driver would have to parse prose"
# --dry-run must not leave state behind
[ -f "$TMP/drvcreds/.aios-project" ] && no "--dry-run recorded project state" || ok "--dry-run records no state"
# a real run records it, and --finish then needs NO arguments
export GCLOUD_LOG="$TMP/drv2.log"; : > "$GCLOUD_LOG"
run "$BIN"
[ "$(cat "$TMP/drvcreds/.aios-project" 2>/dev/null)" = "$(printf '%s' "$OUTPUT" | sed -n 's/^AIOS_PROJECT_ID=//p')" ] \
  && ok "a real run records the project id for --finish" \
  || no "project id not recorded, or disagrees with the emitted line"

echo "── 3b. the mapping covers every service the upstream supports ──"
# connector.json only requests nine today, so the other suites cannot notice a
# missing row until someone edits the manifest and the script stops. The README
# documents the full set the upstream server accepts; every one of them should
# already resolve, so adding a service stays a one-line manifest edit.
UPSTREAM_SVCS="$(sed -n 's/^Services: //p' mcps/google-workspace-mcp/README.md | tr -d '`' | tr '·' '\n' | tr -d ' ' | grep . || true)"
if [ -z "$UPSTREAM_SVCS" ]; then
  no "could not read the service list from README.md — this check proves nothing"
else
  NSVC="$(printf '%s\n' "$UPSTREAM_SVCS" | grep -c .)"
  UNMAPPED=""
  for svc in $UPSTREAM_SVCS; do
    grep -qE "^[[:space:]]*$svc\)" "$SCRIPT" || UNMAPPED="$UNMAPPED $svc"
  done
  [ -z "$UNMAPPED" ] \
    && ok "all $NSVC upstream services have a row in api_for()" \
    || no "no api_for() row for:$UNMAPPED" "adding one of these to connector.json would stop connect.sh"
fi

echo "── 4. preflight refuses cleanly ──"
# A PATH holding every tool the script needs EXCEPT gcloud. An empty PATH would
# also remove bash and python3, so the run would die for the wrong reason and the
# check would pass without ever exercising the branch it names.
NOGC="$TMP/nogcloud"; mkdir -p "$NOGC"
# `type -P` resolves ONLY a real executable on disk. `command -v` would answer
# with a bare name for a shell function -- and an interactive shell may well wrap
# `grep` in one -- producing a farm of DANGLING symlinks. The script then fails
# with "grep: command not found" and the check appears to pass for the right
# reason while actually never reaching the branch it names.
for t in bash env python3 dirname basename grep sed awk tr cat date mkdir head cut sort uniq wc ls cp chmod printf; do
  p="$(type -P "$t" 2>/dev/null)" || p=""
  [ -n "$p" ] && [ -x "$p" ] && ln -sf "$p" "$NOGC/$t"
done
for t in grep sed python3; do
  [ -x "$NOGC/$t" ] || no "harness: $NOGC/$t is not a working executable" \
    "a dangling link makes the no-gcloud check fail for the wrong reason"
done
[ -x "$NOGC/python3" ] && ok "harness: python3 reachable without gcloud" \
  || no "harness: could not stage python3 — the no-gcloud check cannot run"
BASH_BIN="$(command -v bash)"
OUTPUT="$(PATH="$NOGC" "$BASH_BIN" "$SCRIPT" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ]; then
  no "ran to completion with no gcloud on PATH"
elif printf '%s' "$OUTPUT" | grep 'gcloud is not installed' >/dev/null; then
  ok "no gcloud → clean refusal naming gcloud"
else
  no "refused, but not because of gcloud" "$OUTPUT"
fi
printf '%s' "$OUTPUT" | grep 'cloud.google.com/sdk' >/dev/null \
  && ok "and points at the installer" || no "refusal offers no way forward"

BIN="$TMP/anon"; mk_gcloud "$BIN" anon ""
export GCLOUD_LOG="$TMP/anon.log"; : > "$GCLOUD_LOG"; export STUB_DOMAIN=gmail.com STUB_ENABLED=""
run "$BIN"
if [ "$RC" -eq 0 ]; then
  no "proceeded while gcloud was unauthenticated"
elif printf '%s' "$OUTPUT" | grep 'gcloud auth login' >/dev/null; then
  ok "unauthenticated gcloud → refusal naming \`gcloud auth login\`"
else
  no "refused but never named the fix" "$OUTPUT"
fi
grep -q 'projects create' "$GCLOUD_LOG" && no "created a project despite refusing" || ok "no project created on refusal"

echo "── 4b. --dry-run refuses too, and says nothing was created ──"
# A dry run must NOT skip the preflight. Skipping it would print a confident
# plan that cannot execute -- the operator's whole reason for running --dry-run
# is to find out whether this will work on their machine. And a red refusal
# mid-setup makes anyone wonder if they are now half-configured, so both
# refusals say plainly that nothing was created.
OUTPUT="$(PATH="$NOGC" "$BASH_BIN" "$SCRIPT" --dry-run 2>&1)"; RC=$?
{ [ "$RC" -ne 0 ] && printf '%s' "$OUTPUT" | grep 'gcloud is not installed' >/dev/null; } \
  && ok "--dry-run with no gcloud → refuses, naming gcloud" \
  || no "--dry-run skipped the missing-gcloud preflight" "it would print a plan that cannot run" 
printf '%s' "$OUTPUT" | grep -i 'nothing has been created' >/dev/null \
  && ok "and says nothing was created" || no "refusal leaves the operator wondering if they are half-configured"
# the hint must be actionable for THIS platform, not a bare doc URL when a one-liner exists
if [ "$(uname -s)" = Darwin ] && command -v brew >/dev/null 2>&1; then
  printf '%s' "$OUTPUT" | grep 'brew install --cask google-cloud-sdk' >/dev/null \
    && ok "macOS + brew → the hint is the one-liner" \
    || no "on a Mac with brew the hint is still a doc URL" "$OUTPUT"
else
  printf '%s' "$OUTPUT" | grep 'cloud.google.com/sdk' >/dev/null \
    && ok "hint points at the installer for this platform" || no "no install hint at all"
fi

BIN="$TMP/anon2"; mk_gcloud "$BIN" anon ""
export GCLOUD_LOG="$TMP/anon2.log"; : > "$GCLOUD_LOG"; export STUB_DOMAIN=gmail.com STUB_ENABLED=""
run "$BIN" --dry-run
{ [ "$RC" -ne 0 ] && printf '%s' "$OUTPUT" | grep 'gcloud auth login' >/dev/null; } \
  && ok "--dry-run while logged out → refuses, naming \`gcloud auth login\`" \
  || no "--dry-run skipped the authentication preflight" "$OUTPUT"
printf '%s' "$OUTPUT" | grep -i 'nothing has been created' >/dev/null \
  && ok "and says nothing was created" || no "logged-out refusal does not reassure"
grep -qE 'projects create|services enable' "$GCLOUD_LOG" \
  && no "mutated despite refusing" || ok "no mutating call on either refusal"

echo "── 5. --dry-run mutates nothing ──"
BIN="$TMP/dry"; mk_gcloud "$BIN" authed ""
export GCLOUD_LOG="$TMP/dry.log"; : > "$GCLOUD_LOG"; export STUB_DOMAIN=gmail.com STUB_ENABLED=""
run "$BIN" --dry-run
if grep -qE 'projects create|services enable' "$GCLOUD_LOG"; then
  no "--dry-run called a mutating gcloud command" "$(cat "$GCLOUD_LOG")"
else
  ok "--dry-run issued no mutating gcloud call"
fi
printf '%s' "$OUTPUT" | grep 'would enable' >/dev/null && ok "--dry-run still reports what it would do" \
  || no "--dry-run printed no plan" "$OUTPUT"

echo "── 6. the full run enables every derived API in ONE call ──"
BIN="$TMP/run"; mk_gcloud "$BIN" authed ""
export GCLOUD_LOG="$TMP/run.log"; : > "$GCLOUD_LOG"; export STUB_DOMAIN=gmail.com STUB_ENABLED=""
run "$BIN"
ENABLE_CALLS="$(grep -c '^services enable' "$GCLOUD_LOG" || true)"
[ "$ENABLE_CALLS" = 1 ] \
  && ok "one \`services enable\` call, not $NAPIS of them" \
  || no "expected 1 enable call, saw $ENABLE_CALLS"
MISSED=""
while IFS= read -r a; do
  [ -n "$a" ] || continue
  grep -q -- "$a" "$GCLOUD_LOG" || MISSED="$MISSED $a"
done <<EOF
$APIS
EOF
[ -z "$MISSED" ] && ok "all $NAPIS APIs passed to gcloud" || no "never enabled:$MISSED"

echo "── 7. the account type decides which clicks are shown ──"
printf '%s' "$OUTPUT" | grep 'Test user' >/dev/null \
  && ok "consumer account → test-user step shown" || no "consumer account: no test-user step"
printf '%s' "$OUTPUT" | grep '7 days' >/dev/null \
  && ok "consumer account → the 7-day Testing clock is named" || no "consumer: 7-day clock not named"
BIN="$TMP/ws"; mk_gcloud "$BIN" authed ""
export GCLOUD_LOG="$TMP/ws.log"; : > "$GCLOUD_LOG"; export STUB_DOMAIN=example.com STUB_ENABLED=""
run "$BIN"
if printf '%s' "$OUTPUT" | grep 'Internal' >/dev/null; then
  ok "workspace account → Internal audience"
else
  no "workspace account was not routed to Internal" "$OUTPUT"
fi
printf '%s' "$OUTPUT" | grep '7 days' >/dev/null \
  && no "workspace account shown the 7-day clock, which cannot apply to it" \
  || ok "workspace account not warned about a trap it cannot hit"

echo "── 8. an existing project is offered, never silently duplicated ──"
BIN="$TMP/exist"; mk_gcloud "$BIN" authed "aios-workspace-260101-1234"
export GCLOUD_LOG="$TMP/exist.log"; : > "$GCLOUD_LOG"; export STUB_DOMAIN=gmail.com STUB_ENABLED=""
run "$BIN"
if grep -q 'projects create' "$GCLOUD_LOG"; then
  no "created a second project while one already existed"
elif printf '%s' "$OUTPUT" | grep 'aios-workspace-260101-1234' >/dev/null; then
  ok "existing project surfaced instead of creating another"
else
  no "neither reused nor reported the existing project" "$OUTPUT"
fi
export GCLOUD_LOG="$TMP/exist2.log"; : > "$GCLOUD_LOG"
run "$BIN" --new
grep -q 'projects create' "$GCLOUD_LOG" && ok "--new overrides and creates one" || no "--new did not create"

echo "── 9. --finish rejects the two client mistakes that fail LATE ──"
BIN="$TMP/fin"; mk_gcloud "$BIN" authed ""
export GCLOUD_LOG="$TMP/fin.log"; : > "$GCLOUD_LOG"; export STUB_DOMAIN=gmail.com STUB_ENABLED=""
export GOOGLE_WORKSPACE_CRED_DIR="$TMP/creds"
cat > "$TMP/web.json" <<'J'
{"web":{"client_id":"x.apps.googleusercontent.com","client_secret":"s","project_id":"p1"}}
J
cat > "$TMP/wrongproj.json" <<'J'
{"installed":{"client_id":"x.apps.googleusercontent.com","client_secret":"s","project_id":"other-project"}}
J
cat > "$TMP/good.json" <<'J'
{"installed":{"client_id":"x.apps.googleusercontent.com","client_secret":"s","project_id":"p1"}}
J
run "$BIN" --finish --project-id p1 --client "$TMP/web.json"
{ [ "$RC" -ne 0 ] && printf '%s' "$OUTPUT" | grep -i 'desktop' >/dev/null; } \
  && ok "a Web client is rejected, naming Desktop as the fix" \
  || no "Web client accepted (this surfaces later as redirect_uri_mismatch)" "$OUTPUT"
run "$BIN" --finish --project-id p1 --client "$TMP/wrongproj.json"
{ [ "$RC" -ne 0 ] && printf '%s' "$OUTPUT" | grep 'other-project' >/dev/null; } \
  && ok "a client from another project is rejected, naming both projects" \
  || no "wrong-project client accepted (this surfaces later as 403 org_internal)" "$OUTPUT"
run "$BIN" --finish --project-id p1 --client "$TMP/good.json"
if [ "$RC" -ne 0 ]; then
  no "a valid Desktop client for the right project was rejected" "$OUTPUT"
elif [ -f "$TMP/creds/client_secret.json" ]; then
  PERM="$(ls -l "$TMP/creds/client_secret.json" | cut -c1-10)"
  case "$PERM" in -rw-------) ok "valid client installed 0600 outside the vault" ;;
                  *) no "installed with permissions $PERM, expected -rw-------" ;; esac
else
  no "accepted but wrote no credential file"
fi
printf '%s' "$OUTPUT" | grep 'claude mcp add' >/dev/null \
  && ok "--finish prints the registration command" || no "--finish printed no registration command"
# the registration it prints must come from the manifest, not a second copy
printf '%s' "$OUTPUT" | grep -- '--permissions' >/dev/null \
  && ok "the printed registration carries the manifest's permissions" \
  || no "printed registration has no --permissions — it is not manifest-derived"

echo "── 9b. --finish needs no gcloud ──"
# --finish only reads a JSON file and copies it. It used to sit behind the gcloud
# preflight, so an operator wiring a second machine to an existing project, or one
# who followed the by-hand console path, was told to install an SDK the step never
# calls. Run it on the same gcloud-less PATH section 4 built.
OUTPUT="$(PATH="$NOGC" GOOGLE_WORKSPACE_CRED_DIR="$TMP/creds-nogc" "$BASH_BIN" "$SCRIPT" \
  --finish --project-id p1 --client "$TMP/good.json" 2>&1)"; RC=$?
if [ "$RC" -ne 0 ]; then
  no "--finish refused with no gcloud on PATH" "$OUTPUT"
elif [ -f "$TMP/creds-nogc/client_secret.json" ]; then
  ok "--finish installs the client with no gcloud on PATH"
else
  no "--finish exited 0 but wrote no credential file" "$OUTPUT"
fi
# and its validation still runs there -- skipping the preflight must not skip the checks
OUTPUT="$(PATH="$NOGC" GOOGLE_WORKSPACE_CRED_DIR="$TMP/creds-nogc2" "$BASH_BIN" "$SCRIPT" \
  --finish --project-id p1 --client "$TMP/web.json" 2>&1)"; RC=$?
{ [ "$RC" -ne 0 ] && printf '%s' "$OUTPUT" | grep -i 'desktop' >/dev/null; } \
  && ok "--finish without gcloud still rejects a Web client" \
  || no "--finish without gcloud accepted a Web client" "$OUTPUT"

echo "── 9d. only a project under an organization skips the test-user question ──"
# A non-Gmail address is not proof of Workspace: a personal Google account can use any
# address, and a Workspace user's project can sit outside the org. Only a project whose
# parent is an organization can use Internal, which has no test-user list.
BIN="$TMP/ws2"; mk_gcloud "$BIN" authed ""
export GCLOUD_LOG="$TMP/ws2.log"; : > "$GCLOUD_LOG"; export STUB_DOMAIN=example.com STUB_ENABLED="" STUB_PARENT=""
run "$BIN"
grep '^consumer operator@example.com$' "$GOOGLE_WORKSPACE_CRED_DIR/.aios-account" >/dev/null 2>&1 \
  && ok "a non-Gmail address with no organization parent is still asked" \
  || no "a non-Gmail address with no organization was recorded as Workspace" "$(cat "$GOOGLE_WORKSPACE_CRED_DIR/.aios-account" 2>&1)"
export STUB_PARENT=organization; : > "$GCLOUD_LOG"
run "$BIN"
grep '^workspace operator@example.com$' "$GOOGLE_WORKSPACE_CRED_DIR/.aios-account" >/dev/null 2>&1 \
  && ok "a project under an organization is recorded as Workspace" \
  || no "a project under an organization was not recorded as Workspace" "$(cat "$GOOGLE_WORKSPACE_CRED_DIR/.aios-account" 2>&1)"
unset STUB_PARENT

echo "── 9c. --finish asks about the test user it cannot check (#285) ──"
# Google offers no API to read the consent screen's test-user list, so a missed
# "add as Test user" click passes every check here and fails later, after consent,
# as an unexplained 403 access_denied. --finish cannot verify it, so it must ask:
# whenever the account is consumer, or unknown. A Workspace account (Internal) has
# no test-user list and must not be asked.
grep -E '^(consumer|workspace) [^ ]+@[^ ]+$' "$TMP/drvcreds/.aios-account" >/dev/null 2>&1 \
  && ok "the connect run records the account it set up" \
  || no "the connect run records no account, so --finish cannot name it"
mkdir -p "$TMP/creds-tu1" && printf 'consumer me@gmail.com\n' > "$TMP/creds-tu1/.aios-account"
OUTPUT="$(GOOGLE_WORKSPACE_CRED_DIR="$TMP/creds-tu1" PATH="$NOGC" "$BASH_BIN" "$SCRIPT" --finish --project-id p1 --client "$TMP/good.json" 2>&1)"
{ printf '%s' "$OUTPUT" | grep 'me@gmail.com' >/dev/null && printf '%s' "$OUTPUT" | grep 'Test users' >/dev/null \
  && printf '%s' "$OUTPUT" | grep '403' >/dev/null && printf '%s' "$OUTPUT" | grep '^AIOS_TEST_USER_CHECK=me@gmail.com$' >/dev/null; } \
  && ok "a consumer account: --finish names it, the Test users list and the 403, with a stable line" \
  || no "a consumer account: --finish does not ask about the test user" "$OUTPUT"
mkdir -p "$TMP/creds-tu2" && printf 'workspace me@example.com\n' > "$TMP/creds-tu2/.aios-account"
OUTPUT="$(GOOGLE_WORKSPACE_CRED_DIR="$TMP/creds-tu2" PATH="$NOGC" "$BASH_BIN" "$SCRIPT" --finish --project-id p1 --client "$TMP/good.json" 2>&1)"
printf '%s' "$OUTPUT" | grep 'AIOS_TEST_USER_CHECK' >/dev/null \
  && no "a Workspace account is asked about a test-user list it does not have" "$OUTPUT" \
  || ok "a Workspace account (Internal) is not asked about test users"
OUTPUT="$(GOOGLE_WORKSPACE_CRED_DIR="$TMP/creds-tu3" PATH="$NOGC" "$BASH_BIN" "$SCRIPT" --finish --project-id p1 --client "$TMP/good.json" 2>&1)"
printf '%s' "$OUTPUT" | grep '^AIOS_TEST_USER_CHECK=unknown$' >/dev/null \
  && ok "no recorded account (a second machine, the by-hand path): it still asks" \
  || no "no recorded account: --finish does not ask about the test user" "$OUTPUT"

echo "── 10. --verify reports missing APIs, and says what cannot be checked ──"
BIN="$TMP/ver"; mk_gcloud "$BIN" authed ""
export GCLOUD_LOG="$TMP/ver.log"; : > "$GCLOUD_LOG"; export STUB_DOMAIN=gmail.com
export STUB_ENABLED="$(printf '%s\n' "$APIS" | head -3)"
run "$BIN" --verify --project-id p1
{ [ "$RC" -ne 0 ] && printf '%s' "$OUTPUT" | grep 'gmail.googleapis.com' >/dev/null; } \
  && ok "a partially-enabled project fails and names what is missing" \
  || no "missing APIs not reported" "$OUTPUT"
printf '%s' "$OUTPUT" | grep 'gcloud services enable' >/dev/null \
  && ok "and prints the command that fixes it" || no "no remediation command"
export STUB_ENABLED="$APIS"
run "$BIN" --verify --project-id p1
{ [ "$RC" -eq 0 ] && printf '%s' "$OUTPUT" | grep "all $NAPIS APIs enabled" >/dev/null; } \
  && ok "a fully-enabled project verifies clean" || no "clean project did not verify" "$OUTPUT"
printf '%s' "$OUTPUT" | grep -i 'cannot be read back' >/dev/null \
  && ok "verify states what it CANNOT check rather than implying full coverage" \
  || no "verify implies it checked the consent screen, which no API exposes"

echo "── 10b. CRLF from python3 must not break the case match (#142) ──"
# On Windows, python3's stdout is TEXT mode: every \n it writes becomes \r\n. So
# permission_groups() hands derive_apis() `drive<CR>`, api_for()'s `case`
# compares that against a bare `drive)`, and nothing matches. The failure is
# maximally misleading rather than merely broken: EVERY group falls into
# `unmapped`, and the error then names rows api_for() plainly has — because a CR
# is invisible in terminal output, it only returns the cursor. An operator reads
# a correct mapping being reported as missing. Reported from Git Bash (#142).
#
# There is no Windows in CI, so the condition is INJECTED: a python3 shim that
# runs the real interpreter and re-terminates each output line with CRLF, which
# is exactly what text-mode translation does. It forwards the exit status,
# because permission_groups()'s whole error path rides on that status — a shim
# that swallowed it would make the control below pass for the wrong reason.
CRLF="$TMP/crlfbin"; mkdir -p "$CRLF"
REAL_PY3="$(type -P python3)"
cat > "$CRLF/python3" <<STUB
#!/usr/bin/env bash
# awk, not sed: BSD sed does not interpret \\r in a replacement, so the same line
# would inject a literal 'r' on macOS and a real CR on Linux — a harness testing
# two different things depending on the runner.
"$REAL_PY3" "\$@" | awk '{ printf "%s\\r\\n", \$0 }'
exit \${PIPESTATUS[0]}
STUB
chmod +x "$CRLF/python3"

# HARNESS ASSERTIONS. Both of them exist because a broken injector reports the
# hoped-for answer just as convincingly as a fixed script.
if PATH="$CRLF:$PATH" python3 -c 'print("drive")' 2>/dev/null | grep $'\r' >/dev/null; then
  ok "harness: the shim really emits CRLF"
else
  no "harness: the shim emits no CR" "this entire section would prove nothing"
fi
PATH="$CRLF:$PATH" python3 -c 'import sys; sys.exit("boom")' >/dev/null 2>&1
[ $? -ne 0 ] \
  && ok "harness: the shim forwards a non-zero exit status" \
  || no "harness: the shim swallows python's exit status" "permission_groups() error path would be untested"

OUT_CRLF="$(PATH="$CRLF:$PATH" bash "$SCRIPT" --print-apis 2>&1)"; RC=$?
if [ "$RC" -ne 0 ]; then
  no "--print-apis failed under a CRLF python3" "$OUT_CRLF"
elif [ "$OUT_CRLF" = "$APIS" ]; then
  ok "CRLF python3 → byte-identical to the $NAPIS APIs clean python3 derives"
else
  no "CRLF python3 derived a different list" "$OUT_CRLF"
fi
case "$OUT_CRLF" in
  *$'\r'*) no "a CR survived into the derived API list" "gcloud would be handed \`drive.googleapis.com<CR>\`" ;;
  *)       ok "no CR reaches the derived list" ;;
esac

# CONTROL — remove the strip and the same run must BREAK. Without this the two
# assertions above are satisfied by a script that never needed the fix, which is
# the vacuous-check shape: passing while the guarded thing is absent.
MUT="$TMP/nocrlf"; mkdir -p "$MUT"
cp "$MANIFEST" "$MUT/connector.json"
STRIP_LINE="g=\"\${g%\$'\r'}\""
grep -vF -- "$STRIP_LINE" "$SCRIPT" > "$MUT/connect.sh"
if grep -qF -- "$STRIP_LINE" "$MUT/connect.sh"; then
  no "mutation control did not take — the strip is still in the copy" "the control proves nothing"
elif [ "$(grep -c . "$MUT/connect.sh")" = "$(grep -c . "$SCRIPT")" ]; then
  no "mutation control removed no line" "STRIP_LINE no longer matches the script; re-aim it"
else
  ok "mutation control: the strip is gone from the copy"
  # First prove the copy is otherwise healthy — otherwise "it failed" could mean
  # the mutation broke parsing, and the section would credit CRLF for a syntax error.
  OUT_CLEAN="$(bash "$MUT/connect.sh" --print-apis 2>&1)"
  [ "$OUT_CLEAN" = "$APIS" ] \
    && ok "control: the stripped copy is still correct under a CLEAN python3" \
    || no "control: the stripped copy is broken regardless of CRLF" "$OUT_CLEAN"
  OUT_MUT="$(PATH="$CRLF:$PATH" bash "$MUT/connect.sh" --print-apis 2>&1)"; RCM=$?
  if [ "$RCM" -ne 0 ]; then
    ok "control: without the strip, CRLF python3 breaks the derivation"
    printf '%s' "$OUT_MUT" | grep 'no Google API is mapped' >/dev/null \
      && ok "control: and it fails exactly as #142 describes — mapped groups called unmapped" \
      || no "control: it failed, but not through the unmapped path" "$OUT_MUT"
  else
    no "control: the derivation survived CRLF WITHOUT the strip" "then 10b is vacuous: $OUT_MUT"
  fi
fi

echo "── 11. portable to the bash 3.2 that ships on macOS ──"
B32=""
grep -qE '^\s*declare -A|^\s*local -A' "$SCRIPT" && B32="$B32 associative-array"
grep -qE '\bmapfile\b|\breadarray\b'            "$SCRIPT" && B32="$B32 mapfile"
grep -qE '\$\{[A-Za-z_]+\^\^|\$\{[A-Za-z_]+,,'  "$SCRIPT" && B32="$B32 case-expansion"
[ -z "$B32" ] && ok "no bash 4+ constructs" || no "bash 4-only construct(s):$B32"

# Assigning a bash special variable is SILENT: the write is discarded and the read
# returns bash's value. This suite lost an hour to `GROUPS=` returning the caller's
# gid (20) as if it were manifest data -- and only under bash, because zsh has no
# such variable, so the same line worked when pasted into a terminal.
# Enumerated, not globbed: `BASH_[A-Z]+` also matches a perfectly ordinary
# BASH_BIN and reports it as a bug. A guard that fires on correct code gets
# switched off, which is worse than not having it.
SPECIAL='GROUPS|SECONDS|RANDOM|LINENO|PIPESTATUS|FUNCNAME|DIRSTACK|SHELLOPTS|UID|EUID|PPID|HISTCMD'
SPECIAL="$SPECIAL|BASHPID|BASHOPTS|BASH_REMATCH|BASH_SOURCE|BASH_LINENO|BASH_VERSION|BASH_VERSINFO|BASH_SUBSHELL|BASH_COMMAND|BASH_ARGC|BASH_ARGV"
for f in "$SCRIPT" "$0"; do
  HIT="$(grep -nE "^[[:space:]]*(local[[:space:]]+|export[[:space:]]+)?($SPECIAL)=" "$f" | grep . || true)"
  [ -z "$HIT" ] \
    && ok "$(basename "$f") assigns no bash special variable" \
    || no "$(basename "$f") assigns a bash special variable:" "$HIT"
done
bash -n "$SCRIPT" && ok "parses cleanly" || no "syntax error"

echo "── 12. the oauth template carries no scope list to drift ──"
TPL="mcps/google-workspace-mcp/oauth.json.template"
if [ -f "$TPL" ]; then
  $PYBIN - "$TPL" <<'PY' && ok "template has no frozen \`scopes\` array" || no "the template still ships a scope list — it is a fourth copy, and nothing reads it"
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(1 if "scopes" in d else 0)
PY
  $PYBIN -c 'import json,sys; json.load(open(sys.argv[1]))' "$TPL" \
    && ok "template is valid JSON" || no "template is not valid JSON"
  for k in client_id client_secret; do
    $PYBIN -c '
import json,sys
sys.exit(0 if sys.argv[2] in json.load(open(sys.argv[1])) else 1)' "$TPL" "$k" \
      && ok "template keeps \`$k\` (SETUP.md reads it)" || no "template lost \`$k\` — SETUP.md reads it"
  done
fi

echo "── the two docs give ONE answer on Publish app (#226) ──"
# personal-account-setup.md says publishing is what stops the 7-day expiry; TROUBLESHOOTING.md
# said never to publish. An operator following either was told the other was wrong.
GT="mcps/google-workspace-mcp/TROUBLESHOOTING.md"
GP="mcps/google-workspace-mcp/personal-account-setup.md"
grep -qi "don't click publish app\|leave publishing status as" "$GT" \
  && no "TROUBLESHOOTING.md still says never to publish" "personal-account-setup.md says publishing stops the 7-day expiry" \
  || ok "TROUBLESHOOTING.md no longer contradicts the setup guide"
grep -q "a 7-day clock" "$GT" && grep -q "^### The one trap no script can remove — a 7-day clock" "$GP" \
  && ok "TROUBLESHOOTING.md points to the setup guide's section, which exists" || no "the pointer or its target is missing"

printf '\n%d passed · %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
