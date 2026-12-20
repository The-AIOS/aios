#!/usr/bin/env bash
# branched-session.test.sh — a session the client forked is reported, once, with its old name.
#
# After an account change the client can continue a running session as a fork: new
# session id, no Remote Control, and a registry name ending in " (Branch)" taken from
# the first message it shows. The spawn inbox addresses sessions by registry name, so
# the session drops out of reach and nothing says so. The watcher must say it.

PYBIN=""
for _cand in python3 python "py -3"; do
  if $_cand -c 'import sys' >/dev/null 2>&1; then PYBIN="$_cand"; break; fi
done
if [ -z "$PYBIN" ]; then
  echo "SKIP: no working Python found (tried python3, python, py -3)" >&2
  exit 0
fi

set -uo pipefail
export AIOS_QUOTA_NOTIFY=0
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WATCH="$ROOT/hooks/claude-identity/_watch.py"
PASS=0; FAIL=0
ok(){ printf '  ok   %s\n' "$1"; PASS=$((PASS+1)); }
no(){ printf '  FAIL %s\n     %s\n' "$1" "$2"; FAIL=$((FAIL+1)); }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/bs-XXXXXX")" || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/sessions" "$WORK/rate-limit-sessions"

# reg <file> <name> <pid> <sessionId>
reg(){ $PYBIN - "$WORK/sessions/$1.json" "$2" "$3" "$4" <<'PYEOF'
import json, sys
json.dump({"name": sys.argv[2], "pid": int(sys.argv[3]), "sessionId": sys.argv[4]}, open(sys.argv[1], "w"))
PYEOF
}
# reading <sessionId> <name> <pid>
reading(){ $PYBIN - "$WORK/rate-limit-sessions/$1.json" "$1" "$2" "$3" <<'PYEOF'
import json, sys
json.dump({"session_id": sys.argv[2], "name": sys.argv[3], "pid": sys.argv[4]}, open(sys.argv[1], "w"))
PYEOF
}
tick(){ CLAUDE_CONFIG_DIR="$WORK" $PYBIN - "$WATCH" <<'PYEOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("w", sys.argv[1])
w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
w.check_branched()
PYEOF
}
lines(){ [ -f "$WORK/quota-watch.log" ] && grep -c "BRANCHED SESSION" "$WORK/quota-watch.log" || echo 0; }

echo "branched-session: $WATCH"
LIVE=$$          # a pid that is alive for the whole test
DEAD=999999

# 1. No forked session: silent.
reg a worker-a "$LIVE" s-a
tick
[ "$(lines)" = 0 ] && ok "silent when no session is a branch" || no "silent when no session is a branch" "$(cat "$WORK/quota-watch.log")"

# 2. A live forked session whose old name a reading still holds: reported with that name.
reading s-old cos-x "$LIVE"
reg b "first words of an old message (Branch)" "$LIVE" s-new
tick
if [ "$(lines)" = 1 ] && grep "BRANCHED SESSION" "$WORK/quota-watch.log" | grep -F "/rename cos-x" >/dev/null; then
  ok "a forked session is reported with the name it had"
else no "a forked session is reported with the name it had" "$(cat "$WORK/quota-watch.log" 2>/dev/null)"; fi

# 3. The same fork on the next tick: not said again.
tick
[ "$(lines)" = 1 ] && ok "said once per forked session" || no "said once per forked session" "$(lines) lines"

# 4. A second fork with no reading to name it: reported by pid, no invented name.
rm -f "$WORK/rate-limit-sessions/s-old.json"
reg c "another message (Branch)" "$LIVE" s-new-2
tick
if [ "$(lines)" = 2 ] && tail -1 "$WORK/quota-watch.log" | grep -F "pid $LIVE" >/dev/null \
   && ! tail -1 "$WORK/quota-watch.log" | grep -F "/rename cos-x" >/dev/null; then
  ok "with no reading, reported by pid and no name is guessed"
else no "with no reading, reported by pid and no name is guessed" "$(tail -1 "$WORK/quota-watch.log")"; fi

# 5. A branch name on a DEAD pid is a closed session: never reported.
reg d "gone (Branch)" "$DEAD" s-dead
tick
[ "$(lines)" = 2 ] && ok "a dead session's branch name is ignored" || no "a dead session's branch name is ignored" "$(lines) lines"

# 6. Renamed back: its record is forgotten, so a later fork of it would be said again.
reg b cos-x "$LIVE" s-new
tick
if ! grep -F '"s-new"' "$WORK/branched-sessions.json" >/dev/null && grep -F '"s-new-2"' "$WORK/branched-sessions.json" >/dev/null; then
  ok "a session renamed back is forgotten; the still-forked one is kept"
else no "a session renamed back is forgotten; the still-forked one is kept" "$(cat "$WORK/branched-sessions.json")"; fi

# 7. The message carries no double quote (it is embedded in an osascript string).
reg e 'say "hi" there (Branch)' "$LIVE" s-quote
tick
if ! grep "BRANCHED SESSION" "$WORK/quota-watch.log" | tail -1 | grep -F '"' >/dev/null; then
  ok "no double quote reaches the notification text"
else no "no double quote reaches the notification text" "$(tail -1 "$WORK/quota-watch.log")"; fi

# 8. The name is shown whole when it fits, and marked "..." only when it was cut.
if grep "BRANCHED SESSION" "$WORK/quota-watch.log" | tail -1 | grep -F "(now: say 'hi' there (Branch))." >/dev/null; then
  ok "a name of 40 characters or fewer is shown whole, with no dots"
else no "a name of 40 characters or fewer is shown whole, with no dots" "$(tail -1 "$WORK/quota-watch.log")"; fi
reg f "a long first message that runs well past forty characters (Branch)" "$LIVE" s-long
tick
if grep "BRANCHED SESSION" "$WORK/quota-watch.log" | tail -1 | grep -F "(now: a long first message that runs well past...)." >/dev/null; then
  ok "a longer name is cut at 40 characters and marked with dots"
else no "a longer name is cut at 40 characters and marked with dots" "$(tail -1 "$WORK/quota-watch.log")"; fi

echo "  $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
