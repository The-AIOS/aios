#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# hooks/context/editing-lease.py — agents wait while the operator types in a note
#
# The AIOS App writes a small lease file while the operator has unsaved changes in
# a note. This reader makes two things honour it: a PreToolUse hook (Edit, Write and
# MultiEdit on a leased note are refused with a retry message) and a wait inside
# aios-note-append (which holds its append until the lease lapses, or a maximum
# passes, and then writes anyway).
#
# The two id vectors below are shared with the App's tests: both sides must hash a
# note's real path to the same file name.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; return 0; }

PYBIN="${PYBIN:-python3}"
LEASE="$PWD/hooks/context/editing-lease.py"
HELPER="$PWD/hooks/vault/aios-note-append"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
export AIOS_EDITING_DIR="$TMP/editing"; mkdir -p "$AIOS_EDITING_DIR"
MSG='The operator is typing in this note. Wait a few seconds, read it again, then retry.'

REAL="$($PYBIN -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$TMP")"
NOTE="$REAL/note.md"; printf '# note\n' > "$NOTE"

now_ms(){ $PYBIN -c 'import time; print(int(time.time()*1000))'; }
idof(){ $PYBIN - "$1" <<'PY'
import importlib.util, sys
s = importlib.util.spec_from_file_location("el", sys.argv[0] if False else "hooks/context/editing-lease.py")
m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(m.lease_id(sys.argv[1]))
PY
}
# lease <note> <until-offset-ms> [pid] [contract]  -> writes the lease file for <note>
lease(){ local note="$1" off="$2" pid="${3:-$$}" contract="${4:-1}"
  $PYBIN - "$note" "$off" "$pid" "$contract" <<'PY'
import importlib.util, json, os, sys, time
s = importlib.util.spec_from_file_location("el", "hooks/context/editing-lease.py")
m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
note, off, pid, contract = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
real = os.path.realpath(note)
d = m.lease_dir(); os.makedirs(d, exist_ok=True)
with open(os.path.join(d, m.lease_id(real) + ".json"), "w") as f:
    json.dump({"contract": contract, "path": real, "pid": pid, "until": int(time.time()*1000) + off}, f)
PY
}
clear_leases(){ rm -f "$AIOS_EDITING_DIR"/*.json; }
hook(){ # $1 = tool, $2 = path ; stdin JSON -> sets RC and ERR
  ERR="$(printf '{"tool_name":"%s","tool_input":{"file_path":"%s"},"cwd":"%s"}' "$1" "$2" "$TMP" | $PYBIN "$LEASE" --hook 2>&1 >/dev/null)"; RC=$?; }

echo "── ids match the App's vectors ──"
got=$($PYBIN - <<'PY'
import importlib.util
s = importlib.util.spec_from_file_location("el", "hooks/context/editing-lease.py")
m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(m.lease_id("/Users/Test/aios/Note.md", "darwin"), m.lease_id("/home/test/aios/Note.md", "linux"))
PY
)
[ "$got" = "ee58c8d72f58c8c9 1cb210784e7f85f1" ] && ok "ids match the App's vectors" || no "ids differ" "$got"

echo "── a Write to a leased note is refused ──"
clear_leases; lease "$NOTE" 30000
for t in Write Edit MultiEdit; do
  hook "$t" "$NOTE"
  [ "$RC" = 2 ] && [ "$ERR" = "$MSG" ] && ok "a $t to a leased note is refused with the retry message" || no "$t not refused" "rc=$RC err=$ERR"
done
( cd "$REAL" && printf '{"tool_name":"Edit","tool_input":{"file_path":"note.md"},"cwd":"%s"}' "$REAL" | $PYBIN "$LEASE" --hook >/dev/null 2>&1 ); rc=$?
[ "$rc" = 2 ] && ok "a relative path is resolved against the session's cwd" || no "relative path not refused" "rc=$rc"

echo "── allowed ──"
clear_leases
hook Write "$NOTE"; [ "$RC" = 0 ] && ok "allowed: no lease" || no "no lease refused" "rc=$RC"
lease "$NOTE" -1000
hook Write "$NOTE"; [ "$RC" = 0 ] && ok "allowed: the lease has passed" || no "expired lease refused" "rc=$RC"
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) ok "allowed: a dead pid (skipped on Windows, where until alone decides)" ;;
  *) ( : ) & dead=$!; wait "$dead" 2>/dev/null
     lease "$NOTE" 30000 "$dead"
     hook Write "$NOTE"; [ "$RC" = 0 ] && ok "allowed: the App's pid is dead" || no "dead-pid lease refused" "rc=$RC" ;;
esac
lease "$NOTE" 30000
hook Read "$NOTE"; [ "$RC" = 0 ] && ok "allowed: a Read tool" || no "Read refused" "rc=$RC"
printf 'not json' | $PYBIN "$LEASE" --hook >/dev/null 2>&1; [ "$?" = 0 ] && ok "allowed: malformed stdin" || no "malformed stdin blocked"
hook Write "$REAL/does-not-exist-yet.md"; [ "$RC" = 0 ] && ok "allowed: a file that does not exist yet" || no "new file refused" "rc=$RC"
lease "$NOTE" 30000 "$$" 2
hook Write "$NOTE"; [ "$RC" = 0 ] && ok "allowed: a lease with contract 2" || no "contract 2 refused" "rc=$RC"

echo "── a write through a symlink to a leased note is refused ──"
clear_leases; lease "$NOTE" 30000
ln -s "$NOTE" "$REAL/link.md"
hook Write "$REAL/link.md"
[ "$RC" = 2 ] && ok "a write through a symlink to a leased note is refused" || no "symlink not refused" "rc=$RC"

echo "── note-append ──"
mkrepo(){ local d="$TMP/$1"; mkdir -p "$d"
  ( cd "$d" && git init -q . && git config user.email t@example.com && git config user.name t
    printf '# Day\n' > note.md && git add -A && git commit -qm init )
  printf '%s\n' "$($PYBIN -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$d")/note.md"; }
printf '## Session\nbody-once\n' > "$TMP/block.md"

clear_leases
N="$(mkrepo wait)"; lease "$N" 1500
s=$(now_ms); ( cd "$(dirname "$N")" && "$HELPER" --note "$N" --block-file "$TMP/block.md" -m probe --no-push ) >/dev/null 2>&1; rc=$?
e=$(now_ms); el=$((e-s))
[ "$rc" = 0 ] && [ "$el" -ge 1000 ] && [ "$(grep -c 'body-once' "$N")" = 1 ] \
  && ok "note-append waits for a lease to lapse (${el} ms, block once)" || no "wait wrong" "rc=$rc elapsed=${el}ms count=$(grep -c body-once "$N")"

clear_leases
N="$(mkrepo max)"; lease "$N" 60000
s=$(now_ms); ( cd "$(dirname "$N")" && AIOS_NOTE_APPEND_LEASE_MAX=1 "$HELPER" --note "$N" --block-file "$TMP/block.md" -m probe --no-push ) >/dev/null 2>"$TMP/max.err"; rc=$?
e=$(now_ms); el=$((e-s))
[ "$rc" = 0 ] && [ "$(grep -c 'body-once' "$N")" = 1 ] && [ "$el" -lt 5000 ] \
  && ok "note-append writes anyway after the max (${el} ms)" || no "max wrong" "rc=$rc elapsed=${el}ms $(cat "$TMP/max.err")"

echo "── RESULT: $PASS passed, $FAIL failed ──"
[ "$FAIL" = 0 ]
