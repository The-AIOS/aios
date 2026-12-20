#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# A session launched with CLAUDE_CODE_OAUTH_TOKEN runs on the TOKEN's account,
# not on the seat (the account ~/.claude.json names, the one rotation swaps).
# Its usage numbers must never reach the seat's machinery.
#
# WHY. Every failure here is silent. A token tick in rate-limit-cache.json can
# hide the seat's cap from the watcher (or rotate the seat for a cap it does not
# have); a token sample filed under the seat corrupts the state rotation reads;
# an account observed but never captured, picked as a target, makes `switch`
# fail on every tick while a restorable alternative is never tried. None of
# these error -- the autopilot just stops protecting the operator.
#
# These run the SHIPPED scripts against a scratch config dir -- nothing touches
# the operator's own ~/.claude or Keychain.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
export AIOS_QUOTA_NOTIFY=0   # drives real watcher code: never put a quota banner on this machine's desktop
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
D=hooks/claude-identity
for f in "$D/_cache.py" "$D/_watch.py" "$D/claude-identity.sh" "$D/context-monitor.py"; do
  [ -f "$f" ] || { echo "::error::$f missing"; exit 1; }
done
D="$(cd "$D" && pwd)"

TMP=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT
SEAT=seat@example.com; TOK=other@example.com; SPARE=spare@example.com
FILES="keychain.json oauthAccount.json userID.txt"
PAYLOAD='{"rate_limits":{"five_hour":{"used_percentage":42,"resets_at":2000000000},"seven_day":{"used_percentage":7,"resets_at":2000000000}}}'

# A clean config dir whose seat is $SEAT. NO watch-tick: kick_watcher touches it
# before spawning, so its absence afterwards proves the watcher was not kicked.
fresh() {
  rm -rf "$TMP/cfg" && mkdir -p "$TMP/cfg"
  printf '{"oauthAccount":{"emailAddress":"%s"}}' "$SEAT" > "$TMP/cfg/.claude.json"
}
quiet() { date +%s > "$TMP/cfg/watch-tick"; }   # seat sessions: keep the real watcher from spawning
cache() {  # env assignments as args, then _cache.py on the payload
  printf '%s' "$PAYLOAD" | env -u CLAUDE_CODE_OAUTH_TOKEN -u AIOS_ACCOUNT_EMAIL \
    HOME="$TMP" CLAUDE_CONFIG_DIR="$TMP/cfg" "$@" python3 "$D/_cache.py"
}
field() { python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get(sys.argv[2]))' "$1" "$2" 2>/dev/null; }
capture() {  # $1 = email, $2 = file to leave out ("" = none)
  mkdir -p "$TMP/cfg/identities/$1"
  for f in $FILES; do [ "$f" = "${2:-}" ] || echo '{"claudeAiOauth":{"accessToken":"t","refreshToken":"t"}}' > "$TMP/cfg/identities/$1/$f"; done
}
# Load a shipped module from its file and print one expression over it. The
# expression is always a literal written in this file (never input), so eval is safe.
# Usage: [VAR=value ...] probe <module file> <expression over m>
PROBE='
import importlib.util, sys
spec = importlib.util.spec_from_file_location("m", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(eval(sys.argv[2]))'
probe() {
  local args=()
  while [ $# -gt 2 ]; do args+=("$1"); shift; done
  env -u CLAUDE_CODE_OAUTH_TOKEN -u AIOS_ACCOUNT_EMAIL ${args[@]+"${args[@]}"} python3 -c "$PROBE" "$1" "$2"
}

echo "-- 1. a token session with its account named: recorded under THAT account, seat untouched --"
fresh; cache CLAUDE_CODE_OAUTH_TOKEN=x AIOS_ACCOUNT_EMAIL="$TOK"
[ ! -e "$TMP/cfg/rate-limit-cache.json" ] && ok "rate-limit-cache.json not written" \
  || no "token session wrote the seat cache" "a token tick there can hide the seat's cap from the watcher"
L="$TMP/cfg/identities/$TOK/last-limits.json"
[ "$(field "$L" five_hour_pct) $(field "$L" five_hour_resets_at) $(field "$L" seven_day_pct) $(field "$L" seven_day_resets_at)" = "42 2000000000 7 2000000000" ] \
  && ok "all four limits recorded under the token's account" \
  || no "token account's last-limits.json missing or incomplete" "the watcher judges rotation targets from every one of these fields"
[ ! -e "$TMP/cfg/identities/$SEAT" ] && ok "nothing filed under the seat" \
  || no "the seat's identity dir was written" "the seat's state must only ever hold the seat's numbers"
[ ! -e "$TMP/cfg/watch-tick" ] && ok "the watcher was not kicked" \
  || no "a token tick kicked the watcher" "the watcher acts on the seat; nothing a token session reports is about the seat"

echo "-- 2. a token session WITHOUT its account named: dropped, never guessed onto the seat --"
fresh; cache CLAUDE_CODE_OAUTH_TOKEN=x
[ ! -e "$TMP/cfg/rate-limit-cache.json" ] && [ ! -e "$TMP/cfg/identities" ] && [ ! -e "$TMP/cfg/watch-tick" ] \
  && ok "nothing written anywhere, watcher not kicked" \
  || no "an unattributed token sample was written" "it would land on the seat, which is not the account that consumed it"

echo "-- 3. AIOS_ACCOUNT_EMAIL without a token is ignored: that session IS on the seat --"
fresh; quiet; cache AIOS_ACCOUNT_EMAIL="$TOK"
[ "$(field "$TMP/cfg/rate-limit-cache.json" email)" = "$SEAT" ] && ok "cache attributed to the seat" \
  || no "a stray AIOS_ACCOUNT_EMAIL re-labelled a seat session" "the seat would then never rotate"

echo "-- 4. a normal session is unchanged --"
fresh; quiet; cache
[ "$(field "$TMP/cfg/rate-limit-cache.json" email)" = "$SEAT" ] && [ "$(field "$TMP/cfg/rate-limit-cache.json" five_hour_pct)" = "42" ] \
  && ok "seat cache written as before" || no "normal session no longer writes the seat cache"

echo "-- 5. rotation only targets an account it can RESTORE --"
fresh
printf '## Anthropic accounts\n\n1. `%s`\n2. `%s`\n3. `%s`\n' "$SEAT" "$TOK" "$SPARE" > "$TMP/USER.md"
pick() { probe HOME="$TMP" CLAUDE_CONFIG_DIR="$TMP/cfg" USER_MD_PATH="$TMP/USER.md" \
  "$D/_watch.py" 'm.pick_target("seat@example.com", 98, 98)[0]'; }
mkdir -p "$TMP/cfg/identities/$TOK"
echo '{"five_hour_pct":1,"seven_day_pct":1}' > "$TMP/cfg/identities/$TOK/last-limits.json"   # observed only
capture "$SPARE"
[ "$(pick)" = "$SPARE" ] && ok "an observed-but-uncaptured account is skipped for a restorable one" \
  || no "picked '$(pick)' (want $SPARE)" "switch to an uncaptured account fails every tick and the spare is never tried"
for missing in $FILES; do
  rm -f "$TMP/cfg/identities/$TOK/keychain.json" "$TMP/cfg/identities/$TOK/oauthAccount.json" "$TMP/cfg/identities/$TOK/userID.txt"
  capture "$TOK" "$missing"
  [ "$(pick)" = "$SPARE" ] && ok "missing $missing → not a target" || no "missing $missing → picked '$(pick)'" "restore dies without it"
done
capture "$TOK"
[ "$(pick)" = "$TOK" ] && ok "once captured, list order applies again" || no "picked '$(pick)' (want $TOK)"

echo "-- 5b. with NOTHING captured yet, a capped seat declines quietly instead of alerting every tick --"
fresh
printf '## Anthropic accounts\n\n1. `%s`\n2. `%s`\n' "$SEAT" "$TOK" > "$TMP/USER2.md"
python3 -c 'import json,sys,time;json.dump({"email":"seat@example.com","captured_at":int(time.time()),"five_hour_pct":99,"seven_day_pct":1},open(sys.argv[1],"w"))' \
  "$TMP/cfg/rate-limit-cache.json"
python3 -c 'import json,sys,time;json.dump({"email":"seat@example.com","metric":"5h","pct":99,"first_sample":int(time.time())-60,"last_sample":int(time.time())-60},open(sys.argv[1],"w"))' \
  "$TMP/cfg/quota-watch.armed.json"   # past the confirmation gate: this case is about what follows it
HOME="$TMP" CLAUDE_CONFIG_DIR="$TMP/cfg" USER_MD_PATH="$TMP/USER2.md" python3 "$D/_watch.py" /nonexistent/claude-identity.sh
grep -q "no alternative account is captured yet" "$TMP/cfg/quota-watch.log" 2>/dev/null && [ ! -e "$TMP/cfg/swap-log.jsonl" ] \
  && ok "logged as 'not captured', no declined-rotation record or alert" \
  || no "an uncaptured-only pool took the capacity path" "that path notifies on every tick -- every few seconds near the cap -- for a setup step, not a capacity problem"

echo "-- 6. list marks 'saved' only what restore can use --"
fresh
lst() { HOME="$TMP" CLAUDE_CONFIG_DIR="$TMP/cfg" USER_MD_PATH="$TMP/USER.md" AIOS_KEYCHAIN_SERVICE="aios-token-test-$$" \
  bash "$D/claude-identity.sh" list 2>&1; }
capture "$SPARE"
for missing in $FILES; do
  rm -rf "$TMP/cfg/identities/$TOK"; capture "$TOK" "$missing"
  lst | grep -F "$TOK" | grep "not saved" >/dev/null && ok "missing $missing → 'not saved'" \
    || no "missing $missing reads as saved" "restore dies without it"
done
out=$(lst)
printf '%s\n' "$out" | grep -F "$SPARE" | grep "saved" >/dev/null && ! printf '%s\n' "$out" | grep -F "$SPARE" | grep "not saved" >/dev/null \
  && ok "full capture reads 'saved'" || no "full capture not shown as saved" "$out"

echo "-- 6b. whoami separates the seat from a token session --"
w=$(env -u AIOS_ACCOUNT_EMAIL HOME="$TMP" CLAUDE_CONFIG_DIR="$TMP/cfg" USER_MD_PATH="$TMP/USER.md" CLAUDE_CODE_OAUTH_TOKEN=x AIOS_ACCOUNT_EMAIL="$TOK" bash "$D/claude-identity.sh" whoami 2>&1)
printf "%s" "$w" | grep "runs on a token.*$TOK" >/dev/null && ok "whoami names the token account next to the seat" || no "whoami in a token session reads the seat as its own" "$w"

echo "-- 7. the statusline names the account actually consumed; only seat sessions see seat swaps --"
cp "$TMP/cfg/.claude.json" "$TMP/.claude.json"
chip() { probe HOME="$TMP" "$@" "$D/context-monitor.py" 'm.get_account_display()'; }
chip CLAUDE_CODE_OAUTH_TOKEN=x AIOS_ACCOUNT_EMAIL="$TOK" | grep "👤 other" >/dev/null && ok "token session shows the token's account" \
  || no "token session chip does not name the token's account"
chip CLAUDE_CODE_OAUTH_TOKEN=x | grep "token?" >/dev/null && ok "unnamed token session says so" \
  || no "unnamed token session shows the seat" "the one answer certainly wrong for it"
chip AIOS_ACCOUNT_EMAIL="$TOK" | grep "👤 seat" >/dev/null && ok "no token: chip shows the seat" \
  || no "stray AIOS_ACCOUNT_EMAIL re-labelled the chip"
mkdir -p "$TMP/.claude"
python3 -c 'import json,sys,time;json.dump({"ts":int(time.time()),"from":"seat@example.com","to":"spare@example.com"},open(sys.argv[1],"w"))' \
  "$TMP/.claude/swap-notification.json"
banner() { probe HOME="$TMP" "$@" "$D/context-monitor.py" 'm.get_swap_banner()'; }
banner | grep "🔄" >/dev/null && ok "seat session shows a recent seat swap (control)" \
  || no "seat swap banner missing" "without the control the next check proves nothing"
banner CLAUDE_CODE_OAUTH_TOKEN=x | grep "🔄" >/dev/null \
  && no "token session shows the seat-swap banner" "that session did not change account" \
  || ok "token session does not show the seat-swap banner"

echo "-- 8. one reading per session, beside the shared one (which stays exactly as it was) --"
SID=0b1e2c3d-aaaa-4bbb-8ccc-123456789abc
PAYLOAD_SID='{"session_id":"'"$SID"'","rate_limits":{"five_hour":{"used_percentage":42,"resets_at":1900000000},"seven_day":{"used_percentage":7,"resets_at":2000000000}}}'
R="$TMP/cfg/rate-limit-sessions/$SID.json"
reg() {  # a registry row for $SID, owned by a live pid (this shell)
  mkdir -p "$TMP/cfg/sessions"
  printf '{"pid":%s,"sessionId":"%s","name":"worker-one"}' "$$" "$SID" > "$TMP/cfg/sessions/$$.json"
}
fresh; quiet; reg; PAYLOAD="$PAYLOAD_SID" cache
python3 - "$TMP/cfg/rate-limit-cache.json" <<'PYEOF' && ok "the shared reading is written exactly as before" || no "the shared reading changed shape" "other readers depend on its seven keys"
import json, sys
d = json.load(open(sys.argv[1]))
want = {"email", "seat_gen", "captured_at", "five_hour_pct", "five_hour_resets_at", "seven_day_pct", "seven_day_resets_at"}
assert set(d) == want, sorted(d)
assert (d["email"], d["five_hour_pct"], d["five_hour_resets_at"], d["seven_day_pct"], d["seven_day_resets_at"]) == \
       ("seat@example.com", 42, 1900000000, 7, 2000000000), d
PYEOF
[ "$(field "$R" session_id) $(field "$R" name) $(field "$R" pid) $(field "$R" seven_day_resets_at) $(field "$R" seven_day_pct) $(field "$R" five_hour_pct)" \
  = "$SID worker-one $$ 2000000000 7 42" ] \
  && ok "the session's own reading carries its id, registry name and pid, and its limits" \
  || no "per-session reading missing or incomplete" "$(cat "$R" 2>/dev/null || echo 'no file')"
python3 -c 'import json,sys;sys.exit("email" in json.load(open(sys.argv[1])))' "$R" \
  && ok "the per-session reading names no account (the seat is not the session's account)" \
  || no "per-session reading carries an account" "it would be read as the session's account, which is the bug"

fresh; quiet; PAYLOAD="${PAYLOAD_SID%\}}"',"session_name":"renamed"}' cache
[ "$(field "$R" name) $(field "$R" pid)" = "renamed None" ] \
  && ok "no registry row: the payload's session_name is used, the pid stays empty" \
  || no "session_name / missing registry row handled wrong" "$(cat "$R" 2>/dev/null || echo 'no file')"

fresh; quiet; cache
[ -e "$TMP/cfg/rate-limit-cache.json" ] && [ ! -e "$TMP/cfg/rate-limit-sessions" ] \
  && ok "no session_id in the payload: shared reading only" \
  || no "a reading was filed without a session id" "nobody could tell which session it was"

fresh; PAYLOAD="$PAYLOAD_SID" cache CLAUDE_CODE_OAUTH_TOKEN=x AIOS_ACCOUNT_EMAIL="$TOK"
[ ! -e "$TMP/cfg/rate-limit-sessions" ] && ok "a token session files no per-session reading" \
  || no "token session wrote a per-session reading" "its numbers are its token account's, not the seat's"

fresh; quiet; : > "$TMP/cfg/rate-limit-sessions"   # a FILE where the folder goes: every write there fails
out="$(PAYLOAD="$PAYLOAD_SID" cache 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ -e "$TMP/cfg/rate-limit-cache.json" ] \
  && ok "a failing per-session write never breaks the turn or the shared reading" \
  || no "per-session write failure leaked" "rc=$rc out=$out"

echo "-- 8a. a session id that is not a plain file name files no reading, anywhere --"
for bad in '../escape' 'a/b'; do
  fresh; quiet; PAYLOAD="${PAYLOAD_SID/$SID/$bad}" cache
  [ -e "$TMP/cfg/rate-limit-cache.json" ] && [ ! -e "$TMP/cfg/rate-limit-sessions" ] && [ ! -e "$TMP/cfg/escape.json" ] \
    && ok "session id '$bad': the shared reading only, no per-session file" \
    || no "session id '$bad' wrote a reading" "$(cd "$TMP/cfg" && find . -type f | sort | tr '\n' ' ')"
done

echo "-- 8b. the reading records when the API last ANSWERED the session (from its transcript) --"
TR="$TMP/transcript.jsonl"
{ printf '{"type":"user","timestamp":"2026-12-01T10:00:00.000Z"}\n'
  printf '{"type":"assistant","timestamp":"2026-12-01T10:00:05.000Z","message":{"model":"claude-x"}}\n'
  printf '{"type":"assistant","timestamp":"2026-12-01T11:00:00.000Z","message":{"model":"<synthetic>"}}\n'
  printf '{"type":"assistant","timestamp":"2026-12-01T11:30:00.000Z","isApiErrorMessage":true,"message":{"model":"claude-x"}}\n'
  printf '{"type":"user","timestamp":"2026-12-01T12:00:00.000Z"}\n'; } > "$TR"
PAYLOAD_TR="${PAYLOAD_SID%\}}"',"transcript_path":"'"$TR"'"}'
fresh; quiet; PAYLOAD="$PAYLOAD_TR" cache
[ "$(field "$R" last_response_at)" = "$(python3 -c 'import calendar;print(calendar.timegm((2026,12,1,10,0,5,0,0,0)))')" ] \
  && ok "last_response_at is the newest real assistant entry (client-written ones skipped)" \
  || no "last_response_at wrong" "$(field "$R" last_response_at)"
python3 - "$R" <<'PYEOF'   # same transcript: the stored value is reused, not re-read
import json, sys; d = json.load(open(sys.argv[1])); d["last_response_at"] = 123; json.dump(d, open(sys.argv[1], "w"))
PYEOF
PAYLOAD="$PAYLOAD_TR" cache
[ "$(field "$R" last_response_at)" = "123" ] && ok "an unchanged transcript is not re-read" \
  || no "unchanged transcript re-read" "every render would pay for a tail read"
printf '{"type":"assistant","timestamp":"2026-12-01T13:00:00.000Z","message":{"model":"claude-x"}}\n' >> "$TR"
PAYLOAD="$PAYLOAD_TR" cache
[ "$(field "$R" last_response_at)" = "$(python3 -c 'import calendar;print(calendar.timegm((2026,12,1,13,0,0,0,0,0)))')" ] \
  && ok "a new response in the transcript moves last_response_at" \
  || no "new response not picked up" "$(field "$R" last_response_at)"
fresh; quiet; PAYLOAD="$PAYLOAD_SID" cache
[ "$(field "$R" last_response_at)" = "None" ] && ok "no transcript: last_response_at stays empty (no data, never guessed)" \
  || no "last_response_at invented without a transcript" "$(field "$R" last_response_at)"

echo "-- 9. pruning: a known dead pid goes; an EMPTY pid goes only with age --"
fresh; P="$TMP/cfg/rate-limit-sessions"; mkdir -p "$P"
DEAD=$(python3 -c 'import subprocess,sys;p=subprocess.Popen([sys.executable,"-c","0"]);p.wait();print(p.pid)')
now=$(date +%s)
mk() { printf '{"session_id":"%s","pid":%s,"captured_at":%s}' "$1" "$2" "$3" > "$P/$1.json"; }
mk alive "$$" "$now"; mk dead "$DEAD" "$now"; mk nopid-new null "$now"; mk nopid-old null $((now - 8*86400)); mk alive-old "$$" $((now - 8*86400))
probe CLAUDE_CONFIG_DIR="$TMP/cfg" "$D/_cache.py" "m.prune_session_readings('$P', force=True)" >/dev/null
left="$(cd "$P" && ls *.json | tr '\n' ' ')"
[ "$left" = "alive.json nopid-new.json " ] \
  && ok "prune keeps live and pid-less recent readings, drops dead pids and week-old ones" \
  || no "prune kept the wrong set" "left: $left"
mk dead "$DEAD" "$now"
probe CLAUDE_CONFIG_DIR="$TMP/cfg" "$D/_cache.py" "m.prune_session_readings('$P')" >/dev/null
[ -e "$P/dead.json" ] && ok "prune runs at most once an hour" \
  || no "prune ran again inside the hour" "it would list the folder on every status-line render"

echo
echo "-- $PASS passed, $FAIL failed --"
[ "$FAIL" -eq 0 ]
