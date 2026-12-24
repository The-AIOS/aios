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

# adoption-detector.test.sh — catch a rotation the live session never picked up.
#
# This guards the one premise the autopilot cannot enforce. Rotating the
# credential is our code; a RUNNING session adopting it is Claude Code's own
# behaviour, not a contract we control, and not the same on every platform or
# for every session (hooks/claude-identity/README.md, lesson 4).
#
# When a session does not pick it up, the failure is MUTE: the swap succeeds,
# the log says "rotated", and that session keeps burning the capped account until
# it hits the exact wall the autopilot exists to prevent. Nothing would go red.
#
# Scenarios 1-8 cover the shared reading: we only rotate to an account with real
# capacity, so the reported percentage MUST fall after a successful swap; still
# high minutes later is reported, though the shared reading cannot say whose it
# is or how old. Scenarios 9-18 cover the per-session readings, which can.
#
# Scenario 4 is the one that keeps this honest in the other direction — a cache
# older than the swap must NOT raise, or the detector fires on every rotation
# before the first post-swap reading even exists.

set -uo pipefail
export AIOS_QUOTA_NOTIFY=0   # drives real watcher code: never put a quota banner on this machine's desktop
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WATCH="$ROOT/hooks/claude-identity/_watch.py"
PASS=0; FAIL=0
ok(){ printf '  ok   %s\n' "$1"; PASS=$((PASS+1)); }
no(){ printf '  FAIL %s\n     %s\n' "$1" "$2"; FAIL=$((FAIL+1)); }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ad-XXXXXX")" || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$WORK"' EXIT

# swap_at <secs_ago> <pct_before>   — seed a successful rotation in the log
swap_at(){
  $PYBIN - "$WORK/swap-log.jsonl" "$1" "$2" <<'PYEOF'
import json, sys, time
json_row = {"ts": int(time.time()) - int(sys.argv[2]), "action": "rotate", "rc": 0,
            "from": "old@example.com", "five_hour_pct": float(sys.argv[3])}
open(sys.argv[1], "w").write(json.dumps(json_row) + "\n")
PYEOF
}

# run_check <cache_age_secs_ago> <pct_now>
run_check(){
  rm -f "$WORK/rotation-alert.json"
  # PATH without notify-send/osascript so the probe cannot pop a real toast.
  CLAUDE_CONFIG_DIR="$WORK" PATH="/nonexistent" /usr/bin/python3 - "$WATCH" "$1" "$2" <<'PYEOF'
import importlib.util, sys, time
spec = importlib.util.spec_from_file_location("w", sys.argv[1])
w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
cache = {"captured_at": time.time() - float(sys.argv[2]),
         "five_hour_pct": float(sys.argv[3]), "email": "new@example.com"}
w.check_adoption(cache)
PYEOF
}

alert_exists(){ [ -f "$WORK/rotation-alert.json" ]; }

echo "adoption-detector: $WATCH"

# 1. Inside the grace period: too early to judge, must stay quiet.
swap_at 30 99
run_check 5 99
if ! alert_exists; then ok "silent inside the grace period"; else
  no "silent inside the grace period" "alerted before the session could react"; fi

# 2. Past grace, usage fell -> adopted, no alert.
swap_at 300 99
run_check 5 20
if ! alert_exists; then ok "no alert when usage fell after the swap"; else
  no "no alert when usage fell after the swap" "false positive on a healthy rotation"; fi

# 3. Past grace, usage still high -> the session never adopted.
swap_at 300 99
run_check 5 99
if alert_exists && grep -q "still .*shared reading\|shared reading is still" "$WORK/rotation-alert.json"; then
  ok "alerts when usage did not fall after the swap"
else
  no "alerts when usage did not fall after the swap" \
     "$( [ -f "$WORK/rotation-alert.json" ] && cat "$WORK/rotation-alert.json" || echo 'no alert file')"; fi

# 4. A cache OLDER than the swap is the pre-swap photo — judging on it would
#    fire on every single rotation before the first fresh reading exists.
swap_at 300 99
run_check 600 99
if ! alert_exists; then ok "ignores a cache older than the swap"; else
  no "ignores a cache older than the swap" "judged on the pre-swap reading"; fi

# 5. Past the window entirely: stop looking rather than alert forever.
swap_at 5000 99
run_check 5 99
if ! alert_exists; then ok "stops looking past the observation window"; else
  no "stops looking past the observation window" "still alerting hours later"; fi

# 6. A recovered rotation must CLEAR a previous alert, not leave a stale one
#    that trains the operator to ignore the file.
swap_at 300 99
run_check 5 99
alert_exists || no "setup for clear-on-recovery" "expected an alert first"
swap_at 300 99
run_check 5 10
if ! alert_exists; then ok "clears a previous alert once a rotation lands"; else
  no "clears a previous alert once a rotation lands" "stale alert survives recovery"; fi

# 7. A `declined` row is not a rotation and must never be judged for adoption.
$PYBIN - "$WORK/swap-log.jsonl" <<'PYEOF'
import json, sys, time
open(sys.argv[1], "w").write(json.dumps(
    {"ts": int(time.time()) - 300, "action": "declined", "rc": None,
     "five_hour_pct": 99}) + "\n")
PYEOF
run_check 5 99
if ! alert_exists; then ok "a declined rotation is never judged for adoption"; else
  no "a declined rotation is never judged for adoption" "nothing was swapped"; fi

# 8. The alert must survive a missing notifier — on Linux `osascript` does not
#    exist, and the original code swallowed that, dropping every notification.
if grep -q 'notify-send' "$WATCH" && grep -q 'sys.platform == "darwin"' "$WATCH"; then
  ok "notify picks a notifier per platform instead of assuming osascript"
else
  no "notify picks a notifier per platform instead of assuming osascript" \
     "off macOS every notification is silently dropped"; fi

# ── per session: WHICH sessions stayed on the old account ───────────────────
# With one reading per session (rate-limit-sessions/, written by _cache.py) the
# detector names the sessions still on the previous account, recognised by that
# account's weekly reset time. A session with no reading since the swap is "no
# data", never "lagging".
OLD_RESET=2000000000; NEW_RESET=2000300000
S="$WORK/rate-limit-sessions"

# swap7 <secs_ago> [old_reset|""]  — a 7d-triggered rotation, old account's reset on the row
swap7(){
  $PYBIN - "$WORK/swap-log.jsonl" "$1" "${2-}" <<'PYEOF'
import json, sys, time
row = {"ts": int(time.time()) - int(sys.argv[2]), "action": "rotate", "rc": 0,
       "from": "old@example.com", "reason": "7d at 98% (>= 98%)",
       "five_hour_pct": 10, "seven_day_pct": 98}
if sys.argv[3]:
    row["seven_day_resets_at"] = int(sys.argv[3])
open(sys.argv[1], "w").write(json.dumps(row) + "\n")
PYEOF
}
# reading <name> <secs_ago> <seven_day_resets_at> <seven_day_pct> [pid] [response_secs_ago|none]
#   The API's last answer defaults to the reading's own time; "none" leaves it out.
reading(){
  mkdir -p "$S"
  $PYBIN - "$S/$1.json" "$1" "$2" "$3" "$4" "${5:-}" "${6:-}" <<'PYEOF'
import json, sys, time
_, path, name, ago, reset, pct, pid, resp = sys.argv
now = int(time.time())
row = {"session_id": name, "name": name, "pid": int(pid) if pid else None,
       "captured_at": now - int(ago)}
if resp != "none":
    row["last_response_at"] = now - int(resp or ago)
row.update({"five_hour_pct": 5,
           "five_hour_resets_at": 1900000000, "seven_day_pct": float(pct),
           "seven_day_resets_at": int(reset)})
json.dump(row, open(path, "w"))
PYEOF
}
# state <email> <recorded_secs_ago> <seven_day_resets_at>  — an account's last-limits.json
state(){
  mkdir -p "$WORK/identities/$1"
  $PYBIN - "$WORK/identities/$1/last-limits.json" "$2" "$3" <<'PYEOF'
import json, sys, time
json.dump({"recorded_at": int(time.time()) - int(sys.argv[2]), "seven_day_pct": 5,
           "seven_day_resets_at": int(sys.argv[3])}, open(sys.argv[1], "w"))
PYEOF
}
alert_field(){ $PYBIN -c 'import json,sys;print(json.dumps(json.load(open(sys.argv[1])).get(sys.argv[2])))' "$WORK/rotation-alert.json" "$1" 2>/dev/null; }
per_session_reset(){ rm -rf "$S" "$WORK/identities"; printf '{"oauthAccount":{"emailAddress":"new@example.com"}}' > "$WORK/.claude.json"; }
show_alert(){ [ -f "$WORK/rotation-alert.json" ] && cat "$WORK/rotation-alert.json" || echo 'no alert file'; }

# 9. Two sessions read after the swap: one on the new account, one still on the
#    old. Only the second is named — even though the SHARED reading fell.
per_session_reset; swap7 300 "$OLD_RESET"
reading moved 10 "$NEW_RESET" 4
reading stuck 10 "$OLD_RESET" 97
run_check 5 4
if alert_exists && [ "$(alert_field stale_sessions)" = '["stuck"]' ] \
   && ! grep -q 'moved' "$WORK/rotation-alert.json" \
   && grep -q 'answered by the API after it still reports the previous account: stuck' "$WORK/rotation-alert.json" \
   && [ "$(alert_field judged_by)" = '"weekly reset"' ]; then
  ok "names only the session still on the old account, by weekly reset"
else
  no "names only the session still on the old account, by weekly reset" "$(show_alert)"; fi

# 10. The weekly reset decides, not the percentage: a lagging session whose old
#     account happens to read LOW is still named.
per_session_reset; swap7 300 "$OLD_RESET"
reading stuck 10 "$OLD_RESET" 2
run_check 5 2
if alert_exists && [ "$(alert_field stale_sessions)" = '["stuck"]' ]; then
  ok "the weekly reset decides, not the percentage"
else
  no "the weekly reset decides, not the percentage" "$(show_alert)"; fi

# 11. A session with no reading since the swap is "no data", never "lagging".
per_session_reset; swap7 300 "$OLD_RESET"
reading moved 10 "$NEW_RESET" 4
reading idle 600 "$OLD_RESET" 97
run_check 5 4
if ! alert_exists; then ok "a session with no reading since the swap is not called lagging"; else
  no "a session with no reading since the swap is not called lagging" "$(show_alert)"; fi
reading stuck 10 "$OLD_RESET" 97
run_check 5 4
if alert_exists && [ "$(alert_field no_data)" = '1' ] && [ "$(alert_field stale_sessions)" = '["stuck"]' ] \
   && grep -q '1 other session has had no API response since the rotation' "$WORK/rotation-alert.json"; then
  ok "the warning counts the sessions with no data"
else
  no "the warning counts the sessions with no data" "$(show_alert)"; fi

# 12. Both accounts share the weekly reset: it cannot tell them apart, so each
#     session falls back to the percentage test, and the warning says so.
per_session_reset; swap7 300 "$OLD_RESET"
state new@example.com 3600 "$OLD_RESET"
reading moved 10 "$OLD_RESET" 4
reading stuck 10 "$OLD_RESET" 97
run_check 5 4
if alert_exists && [ "$(alert_field stale_sessions)" = '["stuck"]' ] \
   && grep -q 'share the same weekly reset' "$WORK/rotation-alert.json"; then
  ok "shared weekly reset falls back to the percentage, and says so"
else
  no "shared weekly reset falls back to the percentage, and says so" "$(show_alert)"; fi

# 13. A swap row without the reset (written before the field existed) takes the
#     old account's from its pre-swap last-limits.json.
per_session_reset; swap7 300 ""
state old@example.com 600 "$OLD_RESET"
reading moved 10 "$NEW_RESET" 4
reading stuck 10 "$OLD_RESET" 2
run_check 5 4
if alert_exists && [ "$(alert_field stale_sessions)" = '["stuck"]' ] \
   && [ "$(alert_field judged_by)" = '"weekly reset"' ]; then
  ok "old account's reset falls back to its pre-swap recorded state"
else
  no "old account's reset falls back to its pre-swap recorded state" "$(show_alert)"; fi

# 14. A session whose pid is known and dead is gone: never named.
per_session_reset; swap7 300 "$OLD_RESET"
DEAD=$($PYBIN -c 'import subprocess,sys;p=subprocess.Popen([sys.executable,"-c","0"]);p.wait();print(p.pid)')
reading gone 10 "$OLD_RESET" 97 "$DEAD"
reading moved 10 "$NEW_RESET" 4
run_check 5 4
if ! alert_exists; then ok "a session whose process is dead is not named"; else
  no "a session whose process is dead is not named" "$(show_alert)"; fi
rm -rf "$S" "$WORK/.claude.json"

# 15. The rotate row records the weekly reset of the account being left: that is
#     what 9-14 recognise the old account by. Drives main() with a stand-in
#     `switch` (a script that exits 0); nothing touches a credential.
rm -f "$WORK/swap-log.jsonl"
FAKE="$WORK/fake-switch.sh"; printf '#!/bin/sh\nexit 0\n' > "$FAKE"; chmod +x "$FAKE"
CLAUDE_CONFIG_DIR="$WORK" PATH="/nonexistent" /usr/bin/python3 - "$WATCH" "$FAKE" <<'PYEOF'
import importlib.util, json, sys, time
spec = importlib.util.spec_from_file_location("w", sys.argv[1])
w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
with open(w.CACHE, "w", encoding="utf-8") as f:
    json.dump({"captured_at": time.time(), "email": "old@example.com", "five_hour_pct": 10,
               "seven_day_pct": 99, "seven_day_resets_at": 2000000000}, f)
w.reconnect_if_account_changed = lambda *a, **k: None
w.paused_until = lambda: 0
w._read_active_email = lambda: "old@example.com"
w.last_actual_swap = lambda: {}
w.check_adoption = lambda c: None
w.recently_swapped = lambda: (False, 0)
w.record_state = lambda e, c: None
w.confirm_or_arm = lambda *a, **k: True
w.pick_target = lambda *a, **k: ("new@example.com", "test")
w.main(sys.argv[2])
PYEOF
row="$($PYBIN -c 'import json,sys;rows=[json.loads(l) for l in open(sys.argv[1])];r=rows[-1];print(r.get("action"), r.get("rc"), r.get("seven_day_resets_at"))' "$WORK/swap-log.jsonl" 2>/dev/null)"
if [ "$row" = "rotate 0 2000000000" ]; then ok "the rotate row records the left account's weekly reset"; else
  no "the rotate row records the left account's weekly reset" "row: ${row:-none}"; fi

# 16. A MANUAL rotation has no trigger percentage, but the weekly reset can still
#     judge it: the old account's reset comes from its pre-swap recorded state.
#     Without that state there is nothing to judge by, and it stays silent.
manual_swap(){
  $PYBIN - "$WORK/swap-log.jsonl" "$1" <<'PYEOF'
import json, sys, time
open(sys.argv[1], "w").write(json.dumps({"ts": int(time.time()) - int(sys.argv[2]), "from": "old@example.com",
     "to": "new@example.com", "action": "rotate", "reason": "manual", "rc": 0}) + "\n")
PYEOF
}
per_session_reset; manual_swap 300
state old@example.com 600 "$OLD_RESET"
reading moved 10 "$NEW_RESET" 4
reading stuck 10 "$OLD_RESET" 97
run_check 5 4
if alert_exists && [ "$(alert_field stale_sessions)" = '["stuck"]' ]; then
  ok "a manual rotation is judged by weekly reset and names the lagging session"
else
  no "a manual rotation is judged by weekly reset and names the lagging session" "$(show_alert)"; fi
per_session_reset; manual_swap 300
reading stuck 10 "$OLD_RESET" 97
run_check 5 97
if ! alert_exists; then ok "a manual rotation with no known weekly reset stays silent"; else
  no "a manual rotation with no known weekly reset stays silent" "$(show_alert)"; fi

# 17. adoption-table.py: one row per session, the same verdicts, an open session
#     with no reading listed as "no data", and nothing written anywhere.
TABLE="$ROOT/hooks/claude-identity/adoption-table.py"
per_session_reset; swap7 300 "$OLD_RESET"
reading moved 10 "$NEW_RESET" 4
reading stuck 10 "$OLD_RESET" 97
reading idle 600 "$OLD_RESET" 97
mkdir -p "$WORK/sessions"
printf '{"pid":%s,"sessionId":"never-read","name":"quiet-one"}' "$$" > "$WORK/sessions/$$.json"
before_ls="$(cd "$WORK" && find . -type f | sort | xargs cksum)"
out="$(CLAUDE_CONFIG_DIR="$WORK" PATH="/nonexistent" /usr/bin/python3 "$TABLE")"
after_ls="$(cd "$WORK" && find . -type f | sort | xargs cksum)"
v(){ printf '%s\n' "$out" | awk -v s="$1" '$1==s {print $NF; exit}'; }
vs(){ printf '%s\n' "$out" | awk -v s="$1" '$1==s {print $4; exit}'; }   # name, date, time, VS ROTATION
if [ "$(v stuck)" = "lagging" ] && [ "$(v moved)" = "adopted" ] && [ "$(v idle)" = "data" ] \
   && [ "$(vs stuck)" = "after" ] && [ "$(vs idle)" = "before" ] \
   && printf '%s\n' "$out" | grep '^quiet-one .*no reading *no data$' >/dev/null \
   && printf '%s\n' "$out" | grep 'judged by weekly reset' >/dev/null \
   && printf '%s\n' "$out" | grep 'adopted: 1  lagging: 1  no data: 2' >/dev/null; then
  ok "adoption-table prints each session's verdict, and open sessions with no reading"
else
  no "adoption-table prints each session's verdict, and open sessions with no reading" "$out"; fi
if [ "$before_ls" = "$after_ls" ]; then ok "adoption-table writes nothing"; else
  no "adoption-table writes nothing" "the config dir changed"; fi
j="$(CLAUDE_CONFIG_DIR="$WORK" PATH="/nonexistent" /usr/bin/python3 "$TABLE" --json | $PYBIN -c 'import json,sys;d=json.load(sys.stdin);print(sorted((r["session"],r["verdict"]) for r in d["rows"]))')"
if [ "$j" = "[('idle', 'no data'), ('moved', 'adopted'), ('quiet-one', 'no data'), ('stuck', 'lagging')]" ]; then
  ok "adoption-table --json carries the same verdicts"
else
  no "adoption-table --json carries the same verdicts" "$j"; fi
per_session_reset; manual_swap 300
reading stuck 10 "$OLD_RESET" 97
out="$(CLAUDE_CONFIG_DIR="$WORK" PATH="/nonexistent" /usr/bin/python3 "$TABLE")"
if [ "$(v stuck)" = "undetermined" ]; then ok "adoption-table: a manual rotation with no known weekly reset is undetermined, not lagging"; else
  no "adoption-table: a manual rotation with no known weekly reset is undetermined, not lagging" "$out"; fi
rm -rf "$S" "$WORK/sessions" "$WORK/.claude.json"

# 18. A status line REFRESHED after the swap repeats the numbers of the session's last
#     API response. A session idle since before the swap (reading written 10 s ago,
#     last response 600 s ago, old account's reset) is no data, never lagging --
#     for the watcher AND the table. Same for a reading that does not say when the
#     API last answered.
per_session_reset; swap7 300 "$OLD_RESET"
reading moved 10 "$NEW_RESET" 4
reading quiet 10 "$OLD_RESET" 97 "" 600
reading unknown 10 "$OLD_RESET" 97 "" none
run_check 5 4
if ! alert_exists; then ok "a refresh after the swap with no response after it is not called lagging"; else
  no "a refresh after the swap with no response after it is not called lagging" "$(show_alert)"; fi
out="$(CLAUDE_CONFIG_DIR="$WORK" PATH="/nonexistent" /usr/bin/python3 "$TABLE")"
if [ "$(v quiet)" = "data" ] && [ "$(vs quiet)" = "before" ] && [ "$(v unknown)" = "data" ] && [ "$(v moved)" = "adopted" ]; then
  ok "adoption-table: no response since the swap is no data, by the same criterion"
else
  no "adoption-table: no response since the swap is no data, by the same criterion" "$out"; fi
reading quiet 10 "$OLD_RESET" 97 "" 5
run_check 5 4
if alert_exists && [ "$(alert_field stale_sessions)" = '["quiet"]' ]; then
  ok "the same session is named once the API answers it after the swap (control)"
else
  no "the same session is named once the API answers it after the swap (control)" "$(show_alert)"; fi
rm -rf "$S" "$WORK/.claude.json"

# 19. A session name with a double quote and a backslash reaches the notifier
#     without them: the message is handed to a notifier that reads it as a string.
per_session_reset; swap7 300 "$OLD_RESET"
mkdir -p "$S"
$PYBIN - "$S/q1.json" "$OLD_RESET" <<'PYEOF'
import json, sys, time
now = int(time.time())
json.dump({"session_id": "q1", "name": 'say "hi" C:\\run', "pid": None, "captured_at": now - 10,
           "last_response_at": now - 10, "five_hour_pct": 5, "five_hour_resets_at": 1900000000,
           "seven_day_pct": 97.0, "seven_day_resets_at": int(sys.argv[2])},
          open(sys.argv[1], "w"))
PYEOF
rm -f "$WORK/rotation-alert.json" "$WORK/notified.txt"
CLAUDE_CONFIG_DIR="$WORK" PATH="/nonexistent" /usr/bin/python3 - "$WATCH" "$WORK/notified.txt" <<'PYEOF'
import importlib.util, sys, time
spec = importlib.util.spec_from_file_location("w", sys.argv[1])
w = importlib.util.module_from_spec(spec); spec.loader.exec_module(w)
w.notify = lambda msg: open(sys.argv[2], "w", encoding="utf-8").write(msg)
w.check_adoption({"captured_at": time.time() - 5, "five_hour_pct": 4, "email": "new@example.com"})
PYEOF
if [ -s "$WORK/notified.txt" ] && grep -qF 'say hi C:run' "$WORK/notified.txt" \
   && ! grep -qF '"' "$WORK/notified.txt" && ! grep -qF '\' "$WORK/notified.txt"; then
  ok "a session name's quote and backslash never reach the notifier"
else
  no "a session name's quote and backslash never reach the notifier" "$(cat "$WORK/notified.txt" 2>/dev/null || echo 'notifier not called')"; fi
rm -rf "$S" "$WORK/.claude.json" "$WORK/notified.txt"

printf '\n  %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
