#!/usr/bin/env bash

# ── Resolve a python that RUNS (Windows) ─────────────────────────────────────
# On Windows `python3` is a Microsoft Store App Execution Alias: a real file on
# PATH that satisfies every existence probe, exits 49 and produces nothing. A
# test that shells out to it does not fail for its own reason — it fails, or
# worse reports a CONTROL as inconclusive, for an environmental one.
PYBIN=""
for _cand in python3 python "py -3"; do
  if $_cand -c 'import sys' >/dev/null 2>&1; then PYBIN="$_cand"; break; fi
done
if [ -z "$PYBIN" ]; then
  echo "SKIP: no working Python found (tried python3, python, py -3)" >&2
  exit 0
fi
if ! $PYBIN -c 'import fcntl' >/dev/null 2>&1; then
  echo "SKIP: no fcntl (POSIX-only lock path)" >&2
  exit 0
fi

# tests/rc-reconnect.test.sh
#
# Guards hooks/claude-identity/rc-reconnect + _watch.py's account-change trigger.
#
# WHAT THIS IS PROTECTING
# -----------------------
# Changing the active Anthropic account can drop Remote Control across every live
# session. Nothing errors — the sessions keep running, their argv still says
# `--remote-control`, and they simply stop being reachable. The operator finds
# out by trying. So the failure this guards is a SILENT one, which is exactly the
# kind a test has to hold, because nothing else will report it.
#
# Two properties are load-bearing and neither is visible by reading the diff:
#
#   1. REFUSE WITH NO LIVE SURFACE. The spawn-inbox directory persists forever
#      once created, so its existence proves nothing. A request written with no
#      fulfiller running is not dead-lettered — it sits unclaimed, and nothing
#      watches for unclaimed. Writing N files nobody reads looks exactly like
#      success, which is why it must be refused rather than attempted.
#
#   2. EXACTLY ONE FAN-OUT PER CHANGE. The statusLine kick and the scheduled run
#      can both observe the same account change, and near a cap the kick tightens
#      to seconds. Without a lock, each observer reads the old state, decides the
#      account changed, and fans out — one reconnect storm per change.
#
# THE CONTROL IS THE POINT.
# The concurrency case ships with an UNLOCKED control that must produce more than
# one fan-out. Without it, a passing locked run proves nothing: it is satisfied
# just as well by a race that never occurred. The control removes the lock and
# slows `os.read`, which opens the window at precisely the
# point the lock was protecting — between reading the previous account and
# writing the new one. The two variants then differ in one thing only.

set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/hooks/claude-identity/rc-reconnect"
WATCH="$ROOT/hooks/claude-identity/_watch.py"

pass=0; fail=0
ok()  { echo "  PASS  $1"; pass=$(( pass + 1 )); }
bad() { echo "  FAIL  $1"; fail=$(( fail + 1 )); }
chk() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 -- expected '$3', got '$2'"; fi; }

FIX="$(mktemp -d 2>/dev/null || echo "${TMPDIR:-/tmp}/aios-rc.$$")"
mkdir -p "$FIX"
cleanup() { rm -rf "$FIX"; }
trap cleanup EXIT

export CLAUDE_CONFIG_DIR="$FIX/cfg"
export AIOS_HOME="$FIX/aios"
export AIOS_QUOTA_NOTIFY=0
# The settle hold (15 s after a drop in real use) and the 30 s confirmation are timing for
# live sessions; here they are set short so each case is fast, and 5f tests the hold itself.
export AIOS_RC_SETTLE=0 AIOS_RC_CONFIRM_SECS=3   # the watcher must never raise a real desktop notification from a test
# The cases below re-run the script over the same names on purpose; the 5-minute record of
# what was sent (5g) would make every later case a no-op. 5g turns it on for itself.
export AIOS_RC_RESEND_SECS=0
mkdir -p "$CLAUDE_CONFIG_DIR/sessions" "$AIOS_HOME/spawn-inbox" "$AIOS_HOME/surfaces"

# A session registry entry: $1 name, $2 pid, $3 status, $4 "no" = Remote Control NOT attached
# (attached entries carry bridgeSessionId, as Claude Code writes it while Remote Control is on)
mksession() {
  $PYBIN -c "
import json,sys
d={'name':sys.argv[1],'pid':int(sys.argv[2]),'status':sys.argv[3],'kind':'interactive','sessionId':'sid-'+sys.argv[1]}
if sys.argv[5] != 'no': d['bridgeSessionId']='session_'+sys.argv[1]
json.dump(d, open(sys.argv[4],'w'))
" "$1" "$2" "$3" "$CLAUDE_CONFIG_DIR/sessions/$1.json" "${4:-yes}"
}
reqs() { ls "$AIOS_HOME/spawn-inbox"/*.json 2>/dev/null | wc -l | tr -d ' '; }
clear_reqs() { rm -f "$AIOS_HOME/spawn-inbox"/*.json; }

# A pid that is alive for the whole run, and one that is certainly not.
sleep 300 & LIVE_PID=$!
DEAD_PID=$(  $PYBIN -c "print(2**22 - 7)" )

# The watcher's record of who had Remote Control before the swap, which is what a bare
# run re-attaches. Sessions in it that the registry shows DROPPED get the command.
record() { $PYBIN -c "
import json,sys; json.dump({'names':sys.argv[2:]}, open(sys.argv[1],'w'))
" "$CLAUDE_CONFIG_DIR/rc-attached.json" "$@"; }

echo "== 1. no live surface: refuse, and write NOTHING =="
mksession "alpha" "$LIVE_PID" "idle" no
record alpha
out=$("$SCRIPT" 2>&1); rc=$?
chk "exits 1" "$rc" "1"
chk "wrote no requests" "$(reqs)" "0"
case "$out" in *UNCLAIMED*) ok "names the unclaimed failure mode" ;; *) bad "does not explain why -- got: $out" ;; esac

echo "== 2. dead surface file is not a live surface =="
$PYBIN -c "
import json,sys; json.dump({'pid':int(sys.argv[1])}, open(sys.argv[2],'w'))
" "$DEAD_PID" "$AIOS_HOME/surfaces/ghost.json"
"$SCRIPT" >/dev/null 2>&1; chk "still exits 1" "$?" "1"
chk "still wrote nothing" "$(reqs)" "0"

echo "== 3. one request per recorded session that has DROPPED; none for stale or still-connected =="
$PYBIN -c "
import json,sys; json.dump({'pid':int(sys.argv[1])}, open(sys.argv[2],'w'))
" "$$" "$AIOS_HOME/surfaces/app.json"
mksession "beta"   "$LIVE_PID" "busy" no
mksession "zombie" "$DEAD_PID" "idle" no
mksession "linked" "$LIVE_PID" "idle"          # still shows Remote Control connected
record alpha beta zombie linked
out=$("$SCRIPT" 2>&1); chk "exits 0" "$?" "0"
chk "two dropped live sessions -> two requests" "$(reqs)" "2"
chk "no request for the stale registry entry" "$(ls "$AIOS_HOME/spawn-inbox"/ | grep -c zombie || true)" "0"
# THE PANEL RULE. Typed into a session that still believes it is connected,
# /remote-control opens Claude Code's Remote Control panel and the session sits
# `waiting` on "Continue". Measured live 2026-10-02: the same command typed after the
# session noticed the drop reconnected with no panel.
chk "no request for a session still connected (it would open the panel)" "$(ls "$AIOS_HOME/spawn-inbox"/ | grep -c linked || true)" "0"
case "$out" in *"linked  still shows Remote Control connected"*) ok "the left-alone session is named in the report" ;; *) bad "report does not name it -- $out" ;; esac
body=$(cat "$(ls "$AIOS_HOME/spawn-inbox"/*.json | head -1)")
case "$body" in *'"action": "send"'*|*'"action":"send"'*) ok "uses the send verb" ;; *) bad "wrong verb -- $body" ;; esac
case "$body" in *"/remote-control"*) ok "carries the slash command" ;; *) bad "missing prompt -- $body" ;; esac

# ── the defect the two assertions above CANNOT see ──────────────────────────
# Run bare, `/remote-control` re-attaches under an AUTO-GENERATED name (the
# prefix defaults to the hostname) instead of inheriting the session's launch
# `--name`. A bare fan-out therefore reconnects every session and leaves them
# mutually indistinguishable — reachable but unidentifiable, which is worse
# than disconnected because it looks like it worked.
#
# Every assertion above passes with the bare form. They check that a request
# was written and that its prompt contains the command: they measure the
# REQUEST, never the EFFECT. Found by hand against a live session, which is
# the only place the difference was visible.
for s in alpha beta; do
  hit=$(grep -l "\"name\": \"$s\"\|\"name\":\"$s\"" "$AIOS_HOME/spawn-inbox"/*.json 2>/dev/null | head -1)
  if [ -z "$hit" ]; then bad "no request addressed to $s"; continue; fi
  case "$(cat "$hit")" in
    *"/remote-control $s"*) ok "$s: prompt carries its OWN name, not the bare command" ;;
    *) bad "$s: prompt bare or naming the wrong session -- $(cat "$hit")" ;;
  esac
done

echo "== 3b. each request names the surface that HOSTS the session =="
# LIVE_PID is a child of this shell, and this shell is the "app" surface's pid.
hit=$(grep -l '"name": "alpha"' "$AIOS_HOME/spawn-inbox"/*.json | head -1)
case "$(cat "$hit")" in *'"surface": "app"'*) ok "a session under the App is routed to the App" ;; *) bad "not routed to its host -- $(cat "$hit")" ;; esac
chk "no half-written temp left in the inbox" "$(ls -a "$AIOS_HOME/spawn-inbox" | grep -c '\.tmp$' || true)" "0"

echo "== 4. --dry-run writes nothing =="
clear_reqs
"$SCRIPT" --dry-run >/dev/null 2>&1
chk "dry-run wrote nothing" "$(reqs)" "0"

echo "== 5. --skip leaves that session alone =="
clear_reqs
"$SCRIPT" --skip alpha >/dev/null 2>&1
chk "skipped one of two" "$(reqs)" "1"

echo "== 5b. a session that never had Remote Control is not exposed by a bare run =="
clear_reqs
mksession "private" "$LIVE_PID" "idle" no      # not connected, and not in the record
"$SCRIPT" >/dev/null 2>&1
chk "only the recorded sessions are re-attached" "$(reqs)" "2"
chk "no request for the never-attached session" "$(ls "$AIOS_HOME/spawn-inbox"/ | grep -c private || true)" "0"
clear_reqs; "$SCRIPT" --all >/dev/null 2>&1
chk "--all reaches every live session not connected now (and still not the connected one)" "$(reqs)" "3"
clear_reqs; "$SCRIPT" --only private,linked >/dev/null 2>&1
chk "--only still refuses a connected session" "$(reqs)" "1"
rm -f "$CLAUDE_CONFIG_DIR/sessions/private.json"

echo "== 5c. a session no surface hosts gets no surface field (any surface may take it) =="
clear_reqs
mksession "outside" 1 "idle" no
"$SCRIPT" --only outside >/dev/null 2>&1
hit=$(ls "$AIOS_HOME/spawn-inbox"/*.json 2>/dev/null | head -1)
if [ -n "$hit" ] && ! grep -q '"surface"' "$hit"; then ok "unhosted session: request carries no surface"; else bad "unhosted session -- $(cat "$hit" 2>/dev/null)"; fi
rm -f "$CLAUDE_CONFIG_DIR/sessions/outside.json"; clear_reqs

echo "== 5e. --wait-drop sends the moment a session shows the drop, and never before =="
mksession "late" "$LIVE_PID" "idle"            # connected at the start
( sleep 3; mksession "late" "$LIVE_PID" "idle" no ) &
flip=$!
t0=$(date +%s)
out=$("$SCRIPT" --only late --wait-drop 15 2>&1)
t1=$(date +%s); wait "$flip" 2>/dev/null
chk "the dropped session got exactly one request" "$(ls "$AIOS_HOME/spawn-inbox"/ | grep -c late || true)" "1"
[ $((t1 - t0)) -ge 2 ] && ok "and not before it dropped ($((t1 - t0))s)" || bad "sent after $((t1 - t0))s -- before the drop"
clear_reqs
mksession "stuck" "$LIVE_PID" "idle"           # never drops
out=$("$SCRIPT" --only stuck --wait-drop 3 2>&1)
chk "a session that never drops gets nothing" "$(reqs)" "0"
case "$out" in *"stuck  still shows Remote Control connected"*) ok "and the report names it" ;; *) bad "unnamed -- $out" ;; esac
rm -f "$CLAUDE_CONFIG_DIR/sessions/late.json" "$CLAUDE_CONFIG_DIR/sessions/stuck.json" "$CLAUDE_CONFIG_DIR/sessions/linked.json"; clear_reqs

echo "== 5f. --settle holds a dropped session before sending (typed too soon, it opens the panel) =="
# Measured live: the command typed within ~1 s of the drop opened the panel; 34 s after,
# it reconnected silently.
mksession "fresh" "$LIVE_PID" "idle" no
t0=$(date +%s)
out=$("$SCRIPT" --only fresh --settle 3 2>&1)
t1=$(date +%s)
chk "sent once" "$(ls "$AIOS_HOME/spawn-inbox"/ | grep -c fresh || true)" "1"
[ $((t1 - t0)) -ge 3 ] && ok "and only after the hold ($((t1 - t0))s)" || bad "sent after $((t1 - t0))s -- inside the hold"
clear_reqs
( sleep 1; mksession "fresh" "$LIVE_PID" "idle" ) & h=$!   # it reconnects after the send
out=$("$SCRIPT" --only fresh --settle 0 --wait-drop 5 2>&1); wait "$h"
case "$out" in *"back   fresh  reconnected"*) ok "a reconnect is confirmed in the report" ;; *) bad "no confirmation -- $out" ;; esac
mksession "fresh" "$LIVE_PID" "idle" no; clear_reqs
( sleep 1; mksession "fresh" "$LIVE_PID" "waiting" no ) & h=$!
out=$("$SCRIPT" --only fresh --settle 0 --wait-drop 5 2>&1); wait "$h"
case "$out" in *"PANEL  fresh"*) ok "a panel is reported, and nothing is pressed" ;; *) bad "panel not reported -- $out" ;; esac
rm -f "$CLAUDE_CONFIG_DIR/sessions/fresh.json"; clear_reqs

echo "== 5g. TWO RUNS AT ONCE (two account changes seconds apart): one request per session =="
# Measured live: a switch A->B and back B->A 20 s later started two fan-outs. The second
# saw sessions the first had just typed into as still dropped (they were reconnecting) and
# typed /remote-control into them again. Each case below is red without the run lock and
# the record of what was sent.
export AIOS_RC_RESEND_SECS=300
seat() { $PYBIN -c "
import json,sys; json.dump({'oauthAccount':{'emailAddress':sys.argv[1]}}, open(sys.argv[2],'w'))
" "$1" "$CLAUDE_CONFIG_DIR/.claude.json"; }
nreq() { ls "$AIOS_HOME/spawn-inbox"/ | grep -c "^rc-reconnect-$1-" || true; }
two_runs() {   # run 1, and half a second later run 2, over the same two sessions
  "$SCRIPT" --only g1,g2 --wait-drop 4 --settle 1 >"$FIX/g-run1.out" 2>&1 & r1=$!
  sleep 0.5
  "$SCRIPT" --only g1,g2 --wait-drop 4 --settle 1 >"$FIX/g-run2.out" 2>&1 & r2=$!
  wait "$r1" "$r2"
}
seat "seat-a@example.com"
rm -f "$CLAUDE_CONFIG_DIR/rc-reconnect.sent.json"; clear_reqs
mksession "g1" "$LIVE_PID" "idle" no; mksession "g2" "$LIVE_PID" "idle" no
( sleep 3; mksession "g1" "$LIVE_PID" "idle"; mksession "g2" "$LIVE_PID" "idle" ) & flip=$!   # run 1's command lands
two_runs; wait "$flip"
chk "reconnecting: g1 got one request, not one per run" "$(nreq g1)" "1"
chk "reconnecting: g2 got one request, not one per run" "$(nreq g2)" "1"

# The same race with the record OFF: only the run lock can keep it to one. The second run
# waits for the first, then reads the registry afresh and finds both reconnected.
export AIOS_RC_RESEND_SECS=0
rm -f "$CLAUDE_CONFIG_DIR/rc-reconnect.sent.json"; clear_reqs
mksession "g1" "$LIVE_PID" "idle" no; mksession "g2" "$LIVE_PID" "idle" no
( sleep 3; mksession "g1" "$LIVE_PID" "idle"; mksession "g2" "$LIVE_PID" "idle" ) & flip=$!
two_runs; wait "$flip"
chk "lock alone: g1 got one request" "$(nreq g1)" "1"
chk "lock alone: g2 got one request" "$(nreq g2)" "1"
case "$(cat "$FIX/g-run2.out")" in *"waited "*"for another rc-reconnect run"*) ok "the second run says it waited" ;; *) bad "second run did not wait -- $(cat "$FIX/g-run2.out")" ;; esac
export AIOS_RC_RESEND_SECS=300

rm -f "$CLAUDE_CONFIG_DIR/rc-reconnect.sent.json"; clear_reqs
mksession "g1" "$LIVE_PID" "idle" no; mksession "g2" "$LIVE_PID" "idle" no   # stay dropped: the surface holds the request
two_runs
chk "still dropped after run 1 sent: g1 is not sent again" "$(nreq g1)" "1"
chk "still dropped after run 1 sent: g2 is not sent again" "$(nreq g2)" "1"
case "$(cat "$FIX/g-run2.out")" in *"already  g1"*) ok "the second run names what it did not resend" ;; *) bad "second run report -- $(cat "$FIX/g-run2.out")" ;; esac

# The record must not swallow a NEW drop: after another account change the session needs
# the command again, however recent the last one was.
rm -f "$CLAUDE_CONFIG_DIR/rc-reconnect.sent.json"; clear_reqs
"$SCRIPT" --only g1 --wait-drop 2 --settle 0 >/dev/null 2>&1
clear_reqs   # delivered (a request still waiting would carry the command anyway: 5h)
seat "seat-b@example.com"
"$SCRIPT" --only g1 --wait-drop 2 --settle 0 >/dev/null 2>&1
chk "after the account changed again, g1 is sent again" "$(nreq g1)" "1"
rm -f "$CLAUDE_CONFIG_DIR/sessions/g1.json" "$CLAUDE_CONFIG_DIR/sessions/g2.json" "$CLAUDE_CONFIG_DIR/.claude.json" \
      "$CLAUDE_CONFIG_DIR/rc-reconnect.sent.json"
clear_reqs; export AIOS_RC_RESEND_SECS=0

echo "== 5h. a request already WAITING in the inbox for a session: no second one (#478) =="
# A surface holds a request for a busy session (measured: 41 minutes). Without this, any
# later run -- an account change, or the watcher's retry after a drop -- writes another.
mksession "w1" "$LIVE_PID" "idle" no; mksession "w1-x" "$LIVE_PID" "idle" no
echo '{}' > "$AIOS_HOME/spawn-inbox/rc-reconnect-w1-1796094721-86650.json.holding"
out=$("$SCRIPT" --only w1,w1-x --settle 0 2>&1)
chk "w1: nothing new written while its request waits" "$(ls "$AIOS_HOME/spawn-inbox"/ | grep -c '^rc-reconnect-w1-[0-9]*-[0-9]*\.json$' || true)" "0"
case "$out" in *"waiting  w1  "*) ok "the report names the waiting request" ;; *) bad "report -- $out" ;; esac
chk "w1-x (a name that only starts like it) is still sent" "$(ls "$AIOS_HOME/spawn-inbox"/ | grep -c '^rc-reconnect-w1-x-' || true)" "1"
rm -f "$AIOS_HOME/spawn-inbox"/rc-reconnect-w1-* "$CLAUDE_CONFIG_DIR/sessions/w1.json" "$CLAUDE_CONFIG_DIR/sessions/w1-x.json"; clear_reqs

# ── the account-change trigger ──────────────────────────────────────────────
# A stub rc-reconnect that records each invocation, so a fan-out is countable.
# Copy the WHOLE directory, not just _watch.py: it imports its sibling `_fs`,
# and a lone copy dies at import with ModuleNotFoundError. Then overwrite
# rc-reconnect with the counting stub — the point is to count invocations
# without writing real bus requests.
STUBDIR="$FIX/stub"
cp -R "$(dirname "$WATCH")" "$STUBDIR"
cat > "$STUBDIR/rc-reconnect" <<EOF
#!/usr/bin/env bash
echo "fired \$*" >> "$FIX/fired.log"
EOF
chmod +x "$STUBDIR/rc-reconnect"
# The watcher launches rc-reconnect DETACHED (it must not block the statusLine tick), so
# a count is read after the stub has had time to run. On a loaded machine that can take
# longer than any fixed sleep (#424): `fired N` waits until at least N calls are logged,
# up to 30 s, and then 1 s more so a surplus call still shows. A count that must stay 0
# is read after the 1 s alone. `fired_log` is the log once at least one call is in it.
_count() { [ -f "$FIX/fired.log" ] && wc -l < "$FIX/fired.log" | tr -d ' ' || echo 0; }
fired() {
  local want=${1:-0} i=0
  while [ "$(_count)" -lt "$want" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i+1)); done
  [ "$i" -ge 300 ] && echo "  note: waited 30 s for $want call(s) and saw $(_count): a timeout, not a wrong result" >&2
  sleep 1; _count
}
fired_log() { fired 1 >/dev/null; cat "$FIX/fired.log" 2>/dev/null; }

# The watcher reads the account from .claude.json (a swap rewrites it at that instant),
# falling back to the rate-limit cache. Write both, INSIDE the fixture's config dir: the
# watcher reads $CLAUDE_CONFIG_DIR/.claude.json first, and must never reach the real one.
set_account() {
  $PYBIN -c "
import json,sys
json.dump({'email':sys.argv[1]}, open(sys.argv[2],'w'))
json.dump({'oauthAccount':{'emailAddress':sys.argv[1]}}, open(sys.argv[3],'w'))
" "$1" "$CLAUDE_CONFIG_DIR/rate-limit-cache.json" "$CLAUDE_CONFIG_DIR/.claude.json"
}
trigger() {
  $PYBIN -c "
import importlib.util, sys
spec = importlib.util.spec_from_file_location('w', sys.argv[1])
w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
w.reconnect_if_account_changed(sys.argv[1])
" "$STUBDIR/_watch.py" 2>>"$FIX/trigger.err"
}

echo "== 5d. OFF SWITCH: with rc-reconnect.disabled the watcher does nothing at all =="
mksession "alpha" "$LIVE_PID" "idle"; mksession "beta" "$LIVE_PID" "busy"   # connected before any swap
rm -f "$FIX/fired.log" "$CLAUDE_CONFIG_DIR/rc-reconnect.state" "$CLAUDE_CONFIG_DIR/rc-attached.json"
: > "$CLAUDE_CONFIG_DIR/rc-reconnect.disabled"
set_account "off-1@example.com"; trigger
set_account "off-2@example.com"; trigger
chk "no fan-out across an account change while off" "$(fired)" "0"
[ -e "$CLAUDE_CONFIG_DIR/rc-reconnect.state" ] && bad "wrote state while off" || ok "wrote no state while off (turning it back on adopts silently)"
rm -f "$CLAUDE_CONFIG_DIR/rc-reconnect.disabled"

echo "== 6. first run ADOPTS the account, does not fan out =="
rm -f "$FIX/fired.log" "$CLAUDE_CONFIG_DIR/rc-reconnect.state"
set_account "one@example.com"
trigger
chk "no fan-out on first sight" "$(fired)" "0"
chk "state recorded" "$(cat "$CLAUDE_CONFIG_DIR/rc-reconnect.state" 2>/dev/null)" "one@example.com"

echo "== 7. same account again is not a change =="
trigger; chk "still no fan-out" "$(fired)" "0"

echo "== 8. a CHANGED account fires exactly once =="
set_account "two@example.com"
trigger; chk "fired" "$(fired 1)" "1"
case "$(fired_log)" in *"--only alpha,beta --wait-drop "*) ok "the watcher passes exactly the attached sessions, and waits for each to drop" ;; *) bad "watcher args -- $(cat "$FIX/fired.log")" ;; esac
trigger; chk "does not re-fire on the next tick" "$(fired)" "1"

echo "== 8b. a drop seen in the SAME tick as the change is still re-attached =="
# Sessions drop within seconds of a swap. The record of who had Remote Control on the
# outgoing account is what remembers them.
trigger                                             # same account: learn alpha, beta
rm -f "$FIX/fired.log"
mksession "alpha" "$LIVE_PID" "idle" no; mksession "beta" "$LIVE_PID" "busy" no
set_account "two-b@example.com"
trigger
case "$(fired_log)" in *"--only alpha,beta"*) ok "re-attached from the outgoing account's record" ;; *) bad "lost the pre-change set -- $(cat "$FIX/fired.log" 2>/dev/null)" ;; esac

echo "== 8c. a session disconnected ON PURPOSE (account unchanged) is not re-attached later =="
mksession "alpha" "$LIVE_PID" "idle"; mksession "beta" "$LIVE_PID" "busy"
trigger                                             # same account: both attached
mksession "alpha" "$LIVE_PID" "idle" no             # the operator chose "Disconnect"
trigger                                             # same account: alpha forgotten
rm -f "$FIX/fired.log"
set_account "two-c@example.com"; trigger
case "$(fired_log)" in
  *"--only beta "*) ok "only the session still attached before the swap is re-attached" ;;
  *) bad "a deliberately disconnected session would be reconnected -- $(cat "$FIX/fired.log" 2>/dev/null)" ;; esac

echo "== 8d. claude-identity.sh switch fires it at once (--rc-after-switch), and no tick repeats it =="
mksession "alpha" "$LIVE_PID" "idle"; mksession "beta" "$LIVE_PID" "busy"
trigger
rm -f "$FIX/fired.log"
set_account "two-d@example.com"
$PYBIN "$STUBDIR/_watch.py" --rc-after-switch "two-d@example.com" "$STUBDIR/claude-identity.sh" 2>>"$FIX/trigger.err"
chk "the switch path fired once" "$(fired 1)" "1"
trigger; chk "the next tick does not fire again" "$(fired)" "1"
grep -q -- '--rc-after-switch "$target"' "$ROOT/hooks/claude-identity/claude-identity.sh" \
  && ok "claude-identity.sh switch calls it right after the swap" || bad "the switch never calls --rc-after-switch"

echo "== 8e. nothing was attached: an account change sends nothing =="
mksession "alpha" "$LIVE_PID" "idle" no; mksession "beta" "$LIVE_PID" "busy" no
trigger                                             # same account: both forgotten
rm -f "$FIX/fired.log"
set_account "two-e@example.com"; trigger
chk "no fan-out when no session had Remote Control" "$(fired)" "0"
echo "== 8f. a session that EXITED leaves the record on the next tick (#478 a) =="
# The record kept every name until the next account change; rc-reconnect then counted
# them as "not in the registry", and a new session that took the name would be exposed.
mksession "alpha" "$LIVE_PID" "idle"; mksession "beta" "$LIVE_PID" "busy"
mksession "gone1" "$LIVE_PID" "idle"
trigger                                             # same account: learn alpha, beta, gone1
rm -f "$CLAUDE_CONFIG_DIR/sessions/gone1.json"      # gone1 exits
trigger                                             # same account
in_record() { $PYBIN -c "
import json,sys; print('yes' if sys.argv[2] in (json.load(open(sys.argv[1])).get('names') or {}) else 'no')
" "$CLAUDE_CONFIG_DIR/rc-attached.json" "$1"; }
chk "an exited session is dropped from the record" "$(in_record gone1)" "no"
chk "a live attached session stays" "$(in_record alpha)" "yes"
rm -f "$FIX/fired.log"
set_account "two-f@example.com"; trigger
case "$(fired_log)" in
  *gone1*) bad "the next account change still targets the exited session -- $(cat "$FIX/fired.log")" ;;
  *"--only alpha,beta "*) ok "the next account change targets only live sessions" ;;
  *) bad "unexpected targets -- $(cat "$FIX/fired.log" 2>/dev/null)" ;; esac

# ── drops WITHOUT an account change (#478 b, #475) ────────────────────────────
# The session's own transcript says why Remote Control went: Claude Code writes an
# `informational` "Remote Control disconnected — <reason>" for a drop, and the panel's
# disconnect leaves a `/remote-control` local_command whose output is "Remote Control
# disconnected." with no reason. Measured across every transcript on one machine: 587
# account changes, 40 HTTP 404, 11 server unreachable, 1 logged out; 2 deliberate.
TX="$CLAUDE_CONFIG_DIR/projects/p"; mkdir -p "$TX"
event() {   # event <name> <drop-unreach|drop-404|deliberate|logged-out|odd|attempt> <now|iso-ts>
  $PYBIN -c "
import json,sys,datetime
name, kind, ts = sys.argv[1:4]
if ts == 'now':   # as Claude Code writes it: UTC, milliseconds, Z
    ts = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.%f')[:-3] + 'Z'
D='Remote Control disconnected — '
rows={'drop-unreach':('informational', D+'could not reach the Remote Control server for about 30 minutes — run /remote-control to reconnect'),
      'drop-404':('informational', D+'Remote Control server rejected the request (HTTP 404) — run /remote-control to retry'),
      'logged-out':('informational', D+'OAuth token unavailable — run /login to restore Remote Control'),
      'odd':('informational', D+'a reason nobody has seen yet'),
      'deliberate':('local_command', '<local-command-stdout>Remote Control disconnected.</local-command-stdout>'),
      'attempt':('local_command', '<local-command-stdout></local-command-stdout>')}
st, c = rows[kind]
with open(sys.argv[4], 'a', encoding='utf-8') as f:
    f.write(json.dumps({'type':'system','subtype':st,'content':c,'timestamp':ts}, ensure_ascii=False) + '\n')
" "$1" "$2" "$3" "$TX/sid-$1.jsonl"; }
attached_then_dropped() { mksession "$1" "$LIVE_PID" "idle"; trigger; mksession "$1" "$LIVE_PID" "idle" no; }
args_of_last() { tail -1 "$FIX/fired.log" 2>/dev/null; }
rm -f "$CLAUDE_CONFIG_DIR/rc-reconnect.retry.json"
for s in alpha beta; do rm -f "$CLAUDE_CONFIG_DIR/sessions/$s.json"; done
trigger

echo "== 8g. a server-side drop is reconnected, spaced out, and given up on after 4 tries =="
attached_then_dropped "d1"; event d1 drop-unreach now
rm -f "$FIX/fired.log"; trigger
chk "the drop is reconnected on the next tick" "$(fired 1)" "1"
case "$(args_of_last)" in *"--only d1 --wait-drop "*) ok "through rc-reconnect, for that session only" ;; *) bad "args -- $(args_of_last)" ;; esac
trigger; chk "the tick after does not retry at once" "$(fired)" "1"
event d1 attempt now        # our own typed attempt: still the same drop
AIOS_RC_RETRY_DELAYS=0,0,0,0 trigger; AIOS_RC_RETRY_DELAYS=0,0,0,0 trigger; AIOS_RC_RETRY_DELAYS=0,0,0,0 trigger
chk "retried when due, up to 4 tries in all" "$(fired 4)" "4"
AIOS_RC_RETRY_DELAYS=0,0,0,0 trigger
chk "no fifth try for the same drop" "$(fired)" "4"
grep -q "Remote Control: d1 .*gave up after 4" "$CLAUDE_CONFIG_DIR/quota-watch.log" && ok "giving up is logged" || bad "no give-up line in the watcher log"
event d1 drop-404 now        # a NEW drop later
trigger; chk "a new drop starts a new round" "$(fired 5)" "5"
rm -f "$CLAUDE_CONFIG_DIR/sessions/d1.json"; trigger   # out of the way: each case below counts its own

echo "== 8h. the operator's own disconnect is never undone =="
attached_then_dropped "d2"; event d2 drop-unreach now; event d2 deliberate now
rm -f "$FIX/fired.log"; trigger
chk "deliberate (after an older drop): no reconnect" "$(fired)" "0"
chk "and it leaves the record" "$(in_record d2)" "no"

echo "== 8i. logged out, an unknown reason, or no transcript: no reconnect =="
# The log is cleared BEFORE the setup: d3's loss is read in d4's setup tick and d4's in d5's, so a
# log cleared after them would hold only d5's tick, and a revert for d3 or d4 would pass this count.
rm -f "$FIX/fired.log"
attached_then_dropped "d3"; event d3 logged-out now
attached_then_dropped "d4"; event d4 odd now
attached_then_dropped "d5"                           # no transcript at all
trigger
chk "none of the three is reconnected" "$(fired)" "0"
chk "logged out leaves the record" "$(in_record d3)" "no"
chk "an unknown reason leaves the record" "$(in_record d4)" "no"
grep -q "Remote Control: d3 lost it (logged-out" "$CLAUDE_CONFIG_DIR/quota-watch.log" \
  && ok "logged out is named as such (it is told to the operator: run /login)" || bad "logged out not recognised"

echo "== 8g2. every retry lands past rc-reconnect's 5-minute record (#474), not on its edge =="
gaps_ok=$($PYBIN -c "
import importlib.util, re, sys
spec = importlib.util.spec_from_file_location('w', sys.argv[1]); w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
resend = int(re.search(r'AIOS_RC_RESEND_SECS:-(\d+)', open(sys.argv[2]).read()).group(1))
d = w.RC_RETRY_DELAYS
print('yes' if all(b - a > resend + 30 for a, b in zip(d, d[1:])) else 'no %s vs %s' % (d, resend))
" "$WATCH" "$SCRIPT")
chk "default retry gaps exceed the resend window by a margin" "$gaps_ok" "yes"

echo "== 8i2. a loss recorded BEFORE the session was last seen connected is history =="
# A restart or resume under the same name, or a disconnect that left no record: the newest
# loss in the transcript is then an old one the session already recovered from.
attached_then_dropped "d9"; event d9 drop-unreach "2026-11-30T14:52:05.026Z"
rm -f "$FIX/fired.log"; trigger
chk "an old drop does not reconnect" "$(fired)" "0"
chk "and the session leaves the record" "$(in_record d9)" "no"
grep -q "Remote Control: d9 lost it (unknown: its last recorded loss predates" "$CLAUDE_CONFIG_DIR/quota-watch.log" \
  && ok "the log says why" || bad "no 'predates' line for d9"

echo "== 8j. a session that shows Remote Control is left alone, whatever its transcript says =="
mksession "d6" "$LIVE_PID" "idle"; event d6 drop-unreach now
rm -f "$FIX/fired.log"; trigger
chk "connected: no reconnect" "$(fired)" "0"

echo "== 8k. CONTROL: with every loss read as a drop, the deliberate one WOULD be reconnected =="
attached_then_dropped "d7"; event d7 deliberate now
rm -f "$FIX/fired.log"
$PYBIN -c "
import importlib.util, sys, datetime
spec = importlib.util.spec_from_file_location('w', sys.argv[1])
w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
now = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.000Z')
w.last_rc_event = lambda path: ('drop', now, '')   # a fresh drop, whatever the transcript says
w.reconnect_if_account_changed(sys.argv[1])
" "$STUBDIR/_watch.py" 2>>"$FIX/trigger.err"
if [ "$(fired 1)" -gt 0 ]; then ok "control: without the classification the deliberate session is reconnected"
else bad "control did not reconnect -- 8h proves nothing"; fi

echo "== 8l. the watcher's retry goes through rc-reconnect's record (#474) =="
# A real rc-reconnect this time: a session sent the command 1 minute ago for this account
# gets nothing new, however due the watcher's retry is.
REALDIR="$FIX/real"; cp -R "$(dirname "$WATCH")" "$REALDIR"
attached_then_dropped "d8"; event d8 drop-unreach now
$PYBIN -c "
import json,sys,time,hashlib
email=json.load(open(sys.argv[2]))['oauthAccount']['emailAddress']
json.dump({'d8':{'at':int(time.time())-60,'seat':hashlib.sha256(email.lower().encode()).hexdigest()[:16]}}, open(sys.argv[1],'w'))
" "$CLAUDE_CONFIG_DIR/rc-reconnect.sent.json" "$CLAUDE_CONFIG_DIR/.claude.json"
clear_reqs
AIOS_RC_RESEND_SECS=300 $PYBIN -c "
import importlib.util, sys
spec = importlib.util.spec_from_file_location('w', sys.argv[1])
w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
w.reconnect_if_account_changed(sys.argv[1])
" "$REALDIR/_watch.py" 2>>"$FIX/trigger.err"
for _ in 1 2 3 4 5 6 7 8; do grep -q "already  d8" "$CLAUDE_CONFIG_DIR/rc-reconnect.log" 2>/dev/null && break; sleep 1; done
chk "no new request for a session sent the command a minute ago" "$(ls "$AIOS_HOME/spawn-inbox"/ | grep -c '^rc-reconnect-d8-' || true)" "0"
grep -q "already  d8" "$CLAUDE_CONFIG_DIR/rc-reconnect.log" && ok "rc-reconnect reports it as already sent" || bad "no 'already' line in rc-reconnect.log"
rm -f "$CLAUDE_CONFIG_DIR/rc-reconnect.sent.json"
for s in d1 d2 d3 d4 d5 d6 d7 d8 d9; do rm -f "$CLAUDE_CONFIG_DIR/sessions/$s.json"; done
clear_reqs

mksession "alpha" "$LIVE_PID" "idle"; mksession "beta" "$LIVE_PID" "busy"
echo "== 8m. a NEW session under a dropped session's name, between two ticks (#478) =="
attached_then_dropped "r1"; event r1 drop-unreach now
rm -f "$FIX/fired.log"; trigger; chk "probe: old r1 reconnected once" "$(fired 1)" "1"
# r1 exits; a different session (new sessionId, never had Remote Control, own transcript
# with no loss in it) takes the name before the next tick sees the exit
$PYBIN -c "
import json,sys
json.dump({'name':'r1','pid':int(sys.argv[1]),'status':'idle','kind':'interactive','sessionId':'sid-r1-NEW'}, open(sys.argv[2],'w'))
" "$LIVE_PID" "$CLAUDE_CONFIG_DIR/sessions/r1.json"
echo '{"type":"user","message":{"role":"user","content":"hello"},"timestamp":"2026-12-06T19:00:00.000Z"}' > "$TX/sid-r1-NEW.jsonl"
rm -f "$FIX/fired.log"; AIOS_RC_RETRY_DELAYS=0,0,0,0 trigger
chk "probe: the NEW r1 (never attached) is NOT reconnected" "$(fired)" "0"
rm -f "$CLAUDE_CONFIG_DIR/sessions/r1.json"; trigger; clear_reqs
trigger   # learn both before the concurrency cases

echo "== 8n. several account changes within minutes: one second look, one report (#590) =="
# The real rc-reconnect. Two sessions drop with the first change and stay down; a third comes
# back. The clock is moved by backdating the two records, never by waiting five minutes.
for f in "$CLAUDE_CONFIG_DIR"/sessions/*.json; do rm -f "$f"; done
rm -f "$CLAUDE_CONFIG_DIR"/rc-reconnect.{sent,check,retry}.json "$CLAUDE_CONFIG_DIR/rc-reconnect.log"; clear_reqs
CHECK="$CLAUDE_CONFIG_DIR/rc-reconnect.check.json"
rtick() {   # one tick with the real script, then wait for the run it started to finish
  local n0 n1 i=0; n0=$(grep -c '^rc-reconnect: [0-9]* session' "$CLAUDE_CONFIG_DIR/rc-reconnect.log" 2>/dev/null || true)
  AIOS_RC_RESEND_SECS=300 $PYBIN -c "
import importlib.util, sys
spec = importlib.util.spec_from_file_location('w', sys.argv[1])
w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
w.RC_WAIT_DROP_SECS = 1; real = w._start_rc
w._start_rc = lambda *a: (print('started'), real(*a))
w.reconnect_if_account_changed(sys.argv[1])
" "$REALDIR/_watch.py" > "$FIX/rtick.out" 2>>"$FIX/trigger.err"
  grep -q started "$FIX/rtick.out" || return 0
  while [ "$i" -lt 300 ]; do n1=$(grep -c '^rc-reconnect: [0-9]* session' "$CLAUDE_CONFIG_DIR/rc-reconnect.log" 2>/dev/null || true)
    [ "${n1:-0}" -gt "${n0:-0}" ] && return 0; sleep 0.1; i=$((i+1)); done
  bad "the run a tick started did not finish in 30 s"; }
ago() { $PYBIN -c "
import json,os,sys
for p in sys.argv[2:]:
    if not os.path.exists(p): continue
    d=json.load(open(p))
    for r in d.values():
        for k in ('at','tried'):
            if k in r: r[k]-=int(sys.argv[1])
    json.dump(d,open(p,'w'))
" "$1" "$CHECK" "$CLAUDE_CONFIG_DIR/rc-reconnect.sent.json"; }
owes() { $PYBIN -c "
import json,sys,os; p=sys.argv[1]; print(' '.join(sorted(json.load(open(p)))) if os.path.exists(p) else '')" "$CHECK"; }
for s in k1 k2 k3 k4; do mksession "$s" "$LIVE_PID" "idle"; done
rtick                                                       # learn all four
for s in k1 k2 k3 k4; do mksession "$s" "$LIVE_PID" "idle" no; done
set_account "k-a@example.com"; rtick
clear_reqs; ago 40; set_account "k-b@example.com"; rtick    # nobody is back yet: still targets
chk "a second change still targets the sessions the first one dropped" "$(nreq k1)$(nreq k2)$(nreq k3)$(nreq k4)" "1111"
# The third change: the command went out for this account seconds before the session dropped again.
clear_reqs; ago 40; set_account "k-c@example.com"
$PYBIN -c "
import json,sys,time,hashlib
k=hashlib.sha256(b'k-c@example.com').hexdigest()[:16]
json.dump({n:{'at':int(time.time())-20,'seat':k} for n in ('k1','k2','k3','k4')}, open(sys.argv[1],'w'))
" "$CLAUDE_CONFIG_DIR/rc-reconnect.sent.json"
rtick
chk "the third change skips them all as already sent" "$(reqs)" "0"
mksession "k3" "$LIVE_PID" "idle"                           # k3 comes back inside the window
event k4 deliberate now                                     # k4's operator turned it off
rtick; chk "inside the window nothing is sent" "$(reqs)" "0"
chk "a session that came back, and one turned off by hand, leave the list" "$(owes)" "k1 k2"
ago 200; rtick; chk "still inside the window: nothing" "$(reqs)" "0"
ago 100; rtick
chk "the window over: each session still down gets the command once" "$(nreq k1)$(nreq k2)$(nreq k3)$(nreq k4)" "1100"
clear_reqs; rtick; ago 200; rtick; chk "and not again on later ticks" "$(reqs)" "0"
mksession "k2" "$LIVE_PID" "idle"                           # the second try brings k2 back
rtick; L0=$(grep -c 'still disconnected after a second try' "$CLAUDE_CONFIG_DIR/quota-watch.log" || true)
ago 110; rtick; ago 400; rtick; rtick
chk "one report, once" "$(( $(grep -c 'still disconnected after a second try' "$CLAUDE_CONFIG_DIR/quota-watch.log") - L0 ))" "1"
case "$(grep 'still disconnected after a second try' "$CLAUDE_CONFIG_DIR/quota-watch.log" | tail -1)" in
  *"Remote Control: k1 is still"*) ok "it names the session that stayed down" ;; *) bad "the report does not name k1" ;; esac
chk "nothing is sent after the report" "$(reqs)" "0"
chk "and the list is empty" "$(owes)" ""
# Another session under a listed name is not the one that dropped.
set_account "k-d@example.com"; mksession "k2" "$LIVE_PID" "idle" no; rtick; clear_reqs
$PYBIN -c "
import json,sys; p=sys.argv[1]; d=json.load(open(p)); d['sessionId']='sid-other'; json.dump(d,open(p,'w'))" "$CLAUDE_CONFIG_DIR/sessions/k2.json"
ago 400; rtick; chk "a new session under the name is never sent the command" "$(nreq k2)" "0"
# The watcher's window must be the script's, or the second try lands inside it and is skipped.
chk "the watcher and rc-reconnect agree on the window" \
  "$(sed -n 's/^RC_RESEND_SECS = \([0-9]*\).*/\1/p' "$WATCH")" "$(sed -n 's/.*AIOS_RC_RESEND_SECS:-\([0-9]*\)}.*/\1/p' "$SCRIPT")"
for s in k1 k2 k3 k4; do rm -f "$CLAUDE_CONFIG_DIR/sessions/$s.json" "$TX/sid-$s.jsonl"; done
rm -f "$CLAUDE_CONFIG_DIR"/rc-reconnect.{sent,check,retry}.json; clear_reqs
mksession "alpha" "$LIVE_PID" "idle"; mksession "beta" "$LIVE_PID" "busy"

echo "== 9. CONCURRENCY: one change seen by 8 observers =="
N=8
rm -f "$FIX/fired.log"
$PYBIN -c "
import sys; open(sys.argv[1],'w').write('two@example.com')
" "$CLAUDE_CONFIG_DIR/rc-reconnect.state"
set_account "three@example.com"
# `wait` with no arguments waits for EVERY background job, including the
# long-lived process standing in for a live session pid — which hangs the run.
# Wait on the observers by pid, and only them.
obs=""
for _ in $(seq $N); do trigger & obs="$obs $!"; done
wait $obs
locked=$(fired 1)
chk "locked: exactly one fan-out from $N observers" "$locked" "1"

echo "== 9b. CONTROL: the same race with the lock removed MUST misbehave =="
# Patching flock to a sleeping no-op removes the lock AND opens the
# read-compare-write window at exactly the point the lock protected. If this
# control ever passes with 1, the test above is certifying a race that is no
# longer reproducible and must be re-examined before it is trusted.
rm -f "$FIX/fired.log"
$PYBIN -c "
import sys; open(sys.argv[1],'w').write('three@example.com')
" "$CLAUDE_CONFIG_DIR/rc-reconnect.state"
set_account "four@example.com"
obs=""
for _ in $(seq $N); do
  $PYBIN -c "
import importlib.util, sys, fcntl, os, time
# Remove the lock, and open the window where it actually was: BETWEEN the read
# of the previous account and the write of the new one. A delay placed before
# the read (the first version of this control) serialises the observers by
# their own start times and reproduces nothing — it reported 1 and would have
# certified the locked case on the strength of a race that never ran.
fcntl.flock = lambda *a, **k: None
_read = os.read
def _slow(fd, n):
    b = _read(fd, n); time.sleep(0.25); return b
os.read = _slow
spec = importlib.util.spec_from_file_location('w', sys.argv[1])
w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
w.reconnect_if_account_changed(sys.argv[1])
" "$STUBDIR/_watch.py" 2>>"$FIX/trigger.err" &
  obs="$obs $!"
done
wait $obs
unlocked=$(fired 2)
if [ "$unlocked" -gt 1 ]; then
  ok "control: $unlocked fan-outs without the lock (race is real; the lock is what fixes it)"
else
  bad "control produced $unlocked -- the race did not reproduce, so case 9 proves nothing"
fi

echo "== 10. from Claude Code 2.1.347 the command is sent bare: the name never arrives as a prompt (#593) =="
# 2.1.347 changed `/remote-control <text>`: the text is now a MESSAGE sent to Claude, and a
# session is named by --name or /rename. Typed with the name, a session reconnected and then
# received its own name as a typed prompt, and answered it (three sightings, 17 Dec). Each
# session's version comes from its own registry entry.
clear_reqs
$PYBIN -c "
import json,sys; json.dump({'pid':int(sys.argv[1])}, open(sys.argv[2],'w'))
" "$$" "$AIOS_HOME/surfaces/app.json"
mkv() {   # $1 name, $2 version ('' = no version key); dropped (no bridgeSessionId), live, idle
  $PYBIN -c "
import json,sys
d={'name':sys.argv[1],'pid':int(sys.argv[2]),'status':'idle','kind':'interactive','sessionId':'sid-'+sys.argv[1]}
if sys.argv[3]: d['version']=sys.argv[3]
json.dump(d, open(sys.argv[4],'w'))
" "$1" "$LIVE_PID" "$2" "$CLAUDE_CONFIG_DIR/sessions/$1.json"
}
prompt_of() { $PYBIN -c "
import json,sys,glob
for f in glob.glob(sys.argv[1]+'/*.json'):
    d=json.load(open(f))
    if d.get('name')==sys.argv[2]: print(d.get('prompt')); break
" "$AIOS_HOME/spawn-inbox" "$1"; }
mkv v351 2.1.351; mkv v347 2.1.347; mkv v346 2.1.346; mkv v3x 3.0.0; mkv vnone ""; mkv vjunk "next"
record v351 v347 v346 v3x vnone vjunk
"$SCRIPT" >/dev/null 2>&1; chk "exits 0" "$?" "0"
chk "six dropped sessions -> six requests" "$(reqs)" "6"
chk "2.1.351: the command alone"                     "$(prompt_of v351)"  "/remote-control"
chk "2.1.347, the first release with the change: the command alone" "$(prompt_of v347)" "/remote-control"
chk "a later major (3.0.0): the command alone"       "$(prompt_of v3x)"   "/remote-control"
chk "2.1.346: the name, as the command still took it" "$(prompt_of v346)" "/remote-control v346"
chk "no version in the registry: the name, as before" "$(prompt_of vnone)" "/remote-control vnone"
chk "a version it cannot read: the name, as before"   "$(prompt_of vjunk)" "/remote-control vjunk"
# The effect, not the request: under 2.1.347's rule everything after the command is a message.
# So for every session on 2.1.347 or later, nothing may follow the command.
stray=$($PYBIN -c "
import json,sys,glob,re
bad=[]
for f in glob.glob(sys.argv[1]+'/*.json'):
    d=json.load(open(f)); p=d.get('prompt') or ''
    s=json.load(open(sys.argv[2]+'/'+d['name']+'.json'))
    m=re.match(r'^(\d+)\.(\d+)\.(\d+)', s.get('version') or '')
    if m and tuple(map(int,m.groups()))>=(2,1,347) and p.strip()!='/remote-control':
        bad.append(d['name']+': '+repr(p[len('/remote-control'):].strip()))
print(' '.join(bad))
" "$AIOS_HOME/spawn-inbox" "$CLAUDE_CONFIG_DIR/sessions")
chk "no session on 2.1.347+ is sent text that would arrive as a prompt" "$stray" ""
for s in v351 v347 v346 v3x vnone vjunk; do rm -f "$CLAUDE_CONFIG_DIR/sessions/$s.json"; done; clear_reqs

kill "$LIVE_PID" 2>/dev/null
echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
