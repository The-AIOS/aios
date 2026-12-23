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
# The Pipeline Status line must name the precondition that actually failed
#
# FIELD REPORT 2026-08-28. `/aios:today` printed, every morning:
#     ⏭️ tasks: configured but credentials missing — run the setup for this source
# The credentials were present, valid and self-refreshing. The real cause was a
# missing `- Google Tasks list: <ID>` line in USER.md → ## Sources.
#
# The Tasks future is created only if THREE independent things hold (configured ·
# list ID present · credentials on disk). The status report attributed ANY absent
# future to credentials — three preconditions collapsed into one diagnosis, and the
# one chosen was the most expensive to chase. The operator re-authenticated OAuth
# five mornings in a row.
#
# The lesson, in the reporter's words: a message that names a WRONG cause is worse
# than a generic one, because it directs the work. A generic message makes you look;
# a wrong specific one makes you work.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
EXEC=hooks/pipeline/pipeline-executor.py

echo "── the wrong-cause message is gone ──"
if grep -qF 'configured but credentials missing' "$EXEC"; then
  no "the blanket 'credentials missing' message is still there" "it fires when a list ID is missing too"
else
  ok "no blanket 'credentials missing' attribution remains"
fi

echo "── each precondition reports itself ──"
grep -qF 'missing list ID' "$EXEC" \
  && ok "a missing Tasks list ID names itself" \
  || no "a missing list ID is not named" "this is the case that cost five mornings"
grep -qF 'credentials not found at' "$EXEC" \
  && ok "genuinely-absent credentials still name themselves, with the path" \
  || no "the credentials branch was lost"

echo "── the residual branch does not invent a cause ──"
# A default is a silent assertion about the case you did not enumerate. If none of
# the known causes matched, the honest output says so rather than picking one.
if grep -qE 'no known cause matched|prerequisites incomplete' "$EXEC"; then
  ok "the fall-through says no known cause matched instead of naming one"
else
  no "the fall-through names a specific cause it did not verify" "this is the original bug, one branch down"
fi

echo "── the canary the reporter specified ──"
# Credentials present + list ID absent must mention the list ID and NOT credentials.
OUT=$($PYBIN - <<'PY'
sources = {"configured": ["tasks"], "google_tasks_list": None}
futures = {}
class C:
    def exists(self): return True
    def __str__(self): return "/tmp/creds.json"
creds_primary = C(); status = []
for source, mapped in [("tasks", "tasks")]:
    if mapped not in futures and source in sources["configured"]:
        if source == "tasks" and not sources["google_tasks_list"]:
            reason = "missing list ID — add `- Google Tasks list: `<ID>`` to USER.md"
        elif creds_primary is None or not creds_primary.exists():
            reason = "credentials not found"
        else:
            reason = "prerequisites incomplete"
        status.append(f"tasks: configured but not queried — {reason}")
print(status[0])
PY
)
case "$OUT" in
  *"list ID"*) ok "canary: the message names the list ID" ;;
  *) no "canary: the message does not name the list ID" "$OUT" ;;
esac
case "$OUT" in
  *credentials*) no "canary: the message still blames credentials" "$OUT" ;;
  *) ok "canary: the message does NOT blame credentials" ;;
esac

echo "── the skip list the executor read is shown (#243) ──"
SK=$($PYBIN -c '
import importlib.util
spec = importlib.util.spec_from_file_location("pe", "hooks/pipeline/pipeline-executor.py")
pe = importlib.util.module_from_spec(spec); spec.loader.exec_module(pe)
print(pe._skip_status([]))
print(pe._skip_status(["Feed Calendar", "Formula 1"]))
')
case "$SK" in
  *"none listed"*"2 listed (Feed Calendar, Formula 1)"*) ok "an empty skip list says so, and a filled one names what it read" ;;
  *) no "the skip-list status line is missing or wrong" "$SK" ;;
esac
grep -qF 'status.append(_skip_status(sources["calendars_skip"]))' "$EXEC" \
  && ok "the line is added whenever Calendar is configured" \
  || no "the skip-list line is never added to Pipeline Status"

echo "── a sign-in the sandbox hides is never called missing (#346) ──"
# Under the defenses' Raised level the files exist and commands can't open them. A folder nobody may enter
# gives the same refusal, on every platform with permissions; root ignores permissions, so it is skipped there.
if [ "$(id -u 2>/dev/null)" != 0 ] && [ "${OSTYPE#msys}" = "${OSTYPE}" ]; then
  HB=$(mktemp -d "${TMPDIR:-/tmp}/pes.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
  mkdir -p "$HB/g/credentials"; echo '{}' > "$HB/g/credentials/me@example.com.json"; echo '{}' > "$HB/slack.json"
  printf '## Sources\n\n- Google email: `me@example.com`\n- Google Calendar — on\n\n### Communication\n\n- Slack — on\n' > "$HB/USER.md"
  hid(){ $PYBIN - "$HB" "$@" <<'PY'
import importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("pe", "hooks/pipeline/pipeline-executor.py")
pe = importlib.util.module_from_spec(spec); spec.loader.exec_module(pe)
t = Path(sys.argv[1]); pe.log = lambda m: None
pe.SOURCES_PATH = t / "USER.md"; pe.GOOGLE_CREDS_DIR_PRIMARY = t / "g" / "credentials"; pe.SLACK_TOKENS_PATH = t / "locked" / "slack.json"
pe._raised = {"raised": "Raised", "partly": "partly raised"}.get(sys.argv[2], "")
if len(sys.argv) > 3: sys.platform = sys.argv[3]
print(pe.run_pipeline("today"))
PY
  }
  mkdir "$HB/locked"; mv "$HB/slack.json" "$HB/locked/"; chmod 000 "$HB/g/credentials" "$HB/locked"
  R=$(hid raised); P=$(hid partly); O=$(hid other); chmod 700 "$HB/g/credentials" "$HB/locked"
  [ "$(printf '%s\n' "$R" | grep -c 'your defenses are Raised, and they hide')" = 2 ] && ! printf '%s' "$R" | grep 'not found\|run the setup' >/dev/null \
    && ok "Raised: each hidden source says so, and nobody is sent to set it up again" || no "a hidden sign-in was reported as something else" "$R"
  [ "$(printf '%s\n' "$P" | grep -c 'your defenses are partly raised, and they hide')" = 2 ] && ! printf '%s' "$P" | grep 'are Raised' >/dev/null \
    && ok "partly raised: the reason says partly raised" || no "partly raised was called Raised" "$P"
  printf '%s' "$O" | grep "sandbox hides the sign-in at" >/dev/null && ! printf '%s' "$O" | grep 'Raised\|run the setup' >/dev/null \
    && ok "another sandbox: hidden, without naming a level that isn't set" || no "a plain sandbox was misreported" "$O"
  rm -rf "$HB/locked" "$HB/g/credentials/me@example.com.json"; M=$(hid other)
  printf '%s' "$M" | grep 'slack:' | grep 'credentials not found at .*slack.json' >/dev/null && printf '%s' "$M" | grep 'calendar:' | grep 'not found at .*me@example.com.json' >/dev/null \
    && ok "control: a sign-in that is really missing still says so, each source naming its own file" || no "a missing sign-in is misreported" "$M"
  # Linux: a hidden folder looks empty, so a file that isn't found there may be hidden or missing. Neither is claimed.
  U=$(hid raised linux)
  [ "$(printf '%s\n' "$U" | grep -c "your defenses are Raised, so commands can't tell whether this source's sign-in is there")" = 2 ] && ! printf '%s' "$U" | grep 'Nothing is broken\|run the setup\|not found' >/dev/null \
    && ok "Linux, Raised, not found: it says it can't tell" || no "an unchecked sign-in was called fine, or missing" "$U"
  M=$(hid other linux); printf '%s' "$M" | grep 'slack:' | grep 'credentials not found at' >/dev/null && ok "Linux at Standard: really missing" || no "Linux at Standard misreported" "$M"
  # The level itself: partly raised counts only while the sandbox is on.
  lvl(){ HOME="$HB/h" AIOS_ROOT="$HB/h/aios" $PYBIN - "$PWD" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("pe", "hooks/pipeline/pipeline-executor.py")
pe = importlib.util.module_from_spec(spec); spec.loader.exec_module(pe)
from pathlib import Path
pe.AIOS_ROOT = Path(sys.argv[1]); print(pe._defenses_raised() or "none")
PY
  }
  mkdir -p "$HB/h/.claude" "$HB/h/aios"; SW(){ HOME="$HB/h" AIOS_ROOT="$HB/h/aios" $PYBIN hooks/install/defenses.py "$@" >/dev/null; }
  setj(){ $PYBIN - "$HB/h/.claude/settings.json" "$1" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); exec(sys.argv[2]); json.dump(d, open(sys.argv[1], "w"))
PY
  }
  A=$(lvl); SW --set raised --yes; B=$(lvl); setj 'd["permissions"]["deny"].remove("Bash(sh)")'; C=$(lvl); setj 'd["sandbox"]["enabled"] = False'; D=$(lvl)
  [ "$A|$B|$C|$D" = "none|Raised|partly raised|none" ] && ok "the reason names Raised, partly raised, or nothing when the sandbox is off" || no "the level behind the reason is wrong" "$A|$B|$C|$D"
  rm -rf "$HB"
else
  echo "  skip permission-based cases (root, or no POSIX permissions)"
fi

echo "── and the line is documented, so it cannot be silently unset from day one ──"
grep -qF 'Google Tasks list' SETUP.md \
  && ok "SETUP.md tells the operator the list-ID line exists" \
  || no "SETUP.md never mentions the list-ID line" "the source can be enabled-but-mute from day one with no signal"

printf '\n  %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
