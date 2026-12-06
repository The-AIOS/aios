#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# hooks/context/editing-lease.py — agents wait while the operator types in a note
#
# The AIOS App writes a small lease file while the operator has unsaved changes in
# a note. This reader makes two things honour it: a PreToolUse hook (Edit, Write and
# MultiEdit on a leased note are refused with a retry message) and a wait inside
# aios-note-append (which holds its append, BEFORE taking its lock, until the lease
# lapses or a capped maximum passes, and then writes anyway).
#
# The id vectors below are shared with the App's tests: both sides must hash a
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
# pyload [args]: runs the python on stdin with the module loaded as `m` (sys, os, json, time imported)
pyload(){ { printf '%s\n' 'import importlib.util, sys, os, json, time' \
  '_s = importlib.util.spec_from_file_location("el", "hooks/context/editing-lease.py")' \
  'm = importlib.util.module_from_spec(_s); _s.loader.exec_module(m)'; cat; } | $PYBIN - "$@"; }
# lease <note> <until-offset-ms> [pid] [contract]  -> writes the lease file for <note>
lease(){ pyload "$1" "$2" "${3:-$$}" "${4:-1}" <<'PY'
note, off, pid, contract = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
real = os.path.realpath(note)
os.makedirs(m.lease_dir(), exist_ok=True)
with open(os.path.join(m.lease_dir(), m.lease_id(real) + ".json"), "w") as f:
    json.dump({"contract": contract, "path": real, "pid": pid, "until": int(time.time()*1000) + off}, f)
PY
}
# craftlease <note> '<python dict expr using NOW and PID>'  -> a lease with literal odd values
craftlease(){ pyload "$1" "$2" "$$" <<'PY'
real = os.path.realpath(sys.argv[1]); NOW = int(time.time()*1000); PID = int(sys.argv[3])
body = json.dumps(eval(sys.argv[2]))
os.makedirs(m.lease_dir(), exist_ok=True)
open(os.path.join(m.lease_dir(), m.lease_id(real) + ".json"), "w").write(body)
PY
}
clear_leases(){ rm -f "$AIOS_EDITING_DIR"/*.json; }
hook(){ # $1 = tool, $2 = path ; sets RC and ERR
  ERR="$(printf '{"tool_name":"%s","tool_input":{"file_path":"%s"},"cwd":"%s"}' "$1" "$2" "$TMP" | $PYBIN "$LEASE" --hook 2>&1 >/dev/null)"; RC=$?; }

echo "── ids match the App's vectors ──"
got=$(pyload <<'PY'
import unicodedata
print(m.lease_id("/Users/Test/aios/Note.md", "darwin"), m.lease_id("/home/test/aios/Note.md", "linux"))
for form in ("NFC", "NFD"):
    print(m.lease_id(unicodedata.normalize(form, "/Users/Test/aios/Reflexión.md"), "darwin"))
print(m.lease_id("C:\\Aios\\Note.md", "win32"))
PY
)
[ "$got" = "ee58c8d72f58c8c9 1cb210784e7f85f1
d83d2b3125c95a8a
d83d2b3125c95a8a
dcad7871c9d6757a" ] && ok "ids match the App's vectors (NFC and NFD give the same id; the Windows path is lowercased)" || no "ids differ" "$got"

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
printf '{"tool_name":"Write","tool_input":"oops"}' | $PYBIN "$LEASE" --hook >/dev/null 2>&1; [ "$?" = 0 ] && ok "allowed: a tool_input that is not an object" || no "non-dict tool_input blocked"
printf '{"tool_name":"Write","tool_input":{"file_path":"note.md"}}' | ( cd "$REAL" && $PYBIN "$LEASE" --hook >/dev/null 2>&1 ); [ "$?" = 0 ] && ok "allowed: a relative path with no cwd" || no "relative path with no cwd blocked"
hook Write "$REAL/does-not-exist-yet.md"; [ "$RC" = 0 ] && ok "allowed: a file that does not exist yet" || no "new file refused" "rc=$RC"
lease "$NOTE" 30000 "$$" 2
hook Write "$NOTE"; [ "$RC" = 0 ] && ok "allowed: a lease with contract 2" || no "contract 2 refused" "rc=$RC"
clear_leases; printf '{"contract":1,"pid":' > "$AIOS_EDITING_DIR/$(pyload "$NOTE" <<'PY'
print(m.lease_id(os.path.realpath(sys.argv[1])))
PY
).json"
hook Write "$NOTE"; [ "$RC" = 0 ] && ok "allowed: a truncated lease file" || no "truncated lease refused" "rc=$RC"

echo "── crafted leases are never live ──"
craft(){ clear_leases; craftlease "$NOTE" "$2"; hook Write "$NOTE"
  [ "$RC" = 0 ] && ok "allowed: $1" || no "$1 was treated as live" "rc=$RC"; }
craft "pid 0" 'dict(contract=1, pid=0, until=NOW+3000)'
craft "pid -1" 'dict(contract=1, pid=-1, until=NOW+3000)'
craft "pid 2**40" 'dict(contract=1, pid=2**40, until=NOW+3000)'
craft "until NaN" 'dict(contract=1, pid=PID, until=float("nan"))'
craft "until Infinity" 'dict(contract=1, pid=PID, until=float("inf"))'
craft "until far in the future" 'dict(contract=1, pid=PID, until=NOW+10**9)'
craft "contract true" 'dict(contract=True, pid=PID, until=NOW+3000)'
craft "contract 1.0" 'dict(contract=1.0, pid=PID, until=NOW+3000)'
clear_leases; craftlease "$NOTE" 'dict(contract=1, pid=PID, until=NOW+3000)'
hook Write "$NOTE"; [ "$RC" = 2 ] && ok "control: the same lease with sane values is refused" || no "control lease not live" "rc=$RC"

echo "── a write through a symlink to a leased note is refused ──"
clear_leases; lease "$NOTE" 30000
ln -s "$NOTE" "$REAL/link.md"
hook Write "$REAL/link.md"
[ "$RC" = 2 ] && ok "a write through a symlink to a leased note is refused" || no "symlink not refused" "rc=$RC"

echo "── a non-ASCII note path, end to end ──"
UNI="$REAL/Reflexi$(printf '\303\263')n.md"; printf '# x\n' > "$UNI"
clear_leases; lease "$UNI" 30000
hook Write "$UNI"; [ "$RC" = 2 ] && ok "a leased note with a non-ASCII name is refused" || no "non-ASCII path not refused" "rc=$RC err=$ERR"

echo "── --wait is capped ──"
waitms(){ local s e; s=$(now_ms); "$@" >/dev/null 2>"$TMP/wait.err"; WRC=$?; e=$(now_ms); WEL=$((e-s)); }
for bad in inf nan abc; do
  clear_leases; lease "$NOTE" 1200
  waitms $PYBIN "$LEASE" --wait "$NOTE" --max "$bad"
  [ "$WRC" = 0 ] && [ "$WEL" -ge 900 ] && [ "$WEL" -lt 3000 ] \
    && ok "--max $bad falls back to the 10 s ceiling and ends when the lease lapses (${WEL} ms)" || no "--max $bad" "rc=$WRC ${WEL}ms"
done
clear_leases; lease "$NOTE" 60000
waitms $PYBIN "$LEASE" --wait "$NOTE" --max -5
[ "$WRC" = 0 ] && [ "$WEL" -lt 800 ] && ok "--max -5 clamps to 0: no wait (${WEL} ms)" || no "--max -5" "rc=$WRC ${WEL}ms"
clear_leases; lease "$NOTE" 60000
waitms $PYBIN "$LEASE" --wait "$NOTE" --max 1
[ "$WRC" = 0 ] && [ "$WEL" -ge 900 ] && [ "$WEL" -lt 3000 ] && grep -q '^editing-lease: ' "$TMP/wait.err" \
  && ok "a lease that stays live: the wait gives up near --max with one editing-lease: line (${WEL} ms)" || no "give-up wrong" "rc=$WRC ${WEL}ms $(cat "$TMP/wait.err")"
grep -q 'MAX_WAIT_SECONDS = 10.0' "$LEASE" && ok "the ceiling is 10 s in the source (a huge --max is clamped to it)" || no "no 10 s ceiling"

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
[ "$rc" = 0 ] && [ "$(grep -c 'body-once' "$N")" = 1 ] && [ "$el" -ge 900 ] && [ "$el" -lt 5000 ] && grep -q '^editing-lease: ' "$TMP/max.err" \
  && ok "note-append writes anyway after the max, saying so on stderr (${el} ms)" || no "max wrong" "rc=$rc elapsed=${el}ms $(cat "$TMP/max.err")"

clear_leases
N="$(mkrepo inf)"; lease "$N" 1200
s=$(now_ms); ( cd "$(dirname "$N")" && AIOS_NOTE_APPEND_LEASE_MAX=inf "$HELPER" --note "$N" --block-file "$TMP/block.md" -m probe --no-push ) >/dev/null 2>&1; rc=$?
e=$(now_ms); el=$((e-s))
[ "$rc" = 0 ] && [ "$el" -lt 4000 ] && [ "$(grep -c 'body-once' "$N")" = 1 ] \
  && ok "a non-finite AIOS_NOTE_APPEND_LEASE_MAX still ends with the lease (${el} ms)" || no "inf max wrong" "rc=$rc ${el}ms"

# The wait must come BEFORE the lock is taken: a peer queued on the lock times out after about a
# minute, so waiting while holding it could make that peer's append fail.
wl=$(grep -n 'editing-lease.py' "$HELPER" | head -1 | cut -d: -f1); al=$(grep -n '^acquire; LOCKED=1' "$HELPER" | cut -d: -f1)
[ -n "$wl" ] && [ -n "$al" ] && [ "$wl" -lt "$al" ] && ok "the wait is placed before acquire in the source" || no "wait is not before acquire" "wait=$wl acquire=$al"
# Behavioural: while the wait runs, a peer can still take the note's lock.
clear_leases
N="$(mkrepo order)"; lease "$N" 2500
( cd "$(dirname "$N")" && "$HELPER" --note "$N" --block-file "$TMP/block.md" -m probe --no-push ) >/dev/null 2>&1 &
HP=$!; sleep 0.8
[ -d "$N.aios-lock" ] && no "the lock is held while the helper waits for the lease" || ok "the lock is not held while the helper waits for the lease"
wait "$HP"

echo "── note-append with no python at all ──"
clear_leases
N="$(mkrepo nopy)"; lease "$N" 60000
BIN="$TMP/bin-nopy"; mkdir -p "$BIN"
for c in bash git awk cat mkdir rm mv sleep dirname head tr sed grep date printf kill ls id uname mktemp cp env wc sort cut touch chmod basename; do
  p="$(command -v $c 2>/dev/null)"; [ -n "$p" ] && [ -x "$p" ] && ln -sf "$p" "$BIN/$c"
done
s=$(now_ms); ( cd "$(dirname "$N")" && PATH="$BIN" "$HELPER" --note "$N" --block-file "$TMP/block.md" -m probe --no-push ) >/dev/null 2>&1; rc=$?
e=$(now_ms); el=$((e-s))
[ "$rc" = 0 ] && [ "$(grep -c 'body-once' "$N")" = 1 ] && [ "$el" -lt 4000 ] \
  && ok "with no python3 or python the wait is skipped and the append lands (${el} ms)" || no "no-python append wrong" "rc=$rc ${el}ms"

echo "── RESULT: $PASS passed, $FAIL failed ──"
[ "$FAIL" = 0 ]
