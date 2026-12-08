#!/usr/bin/env bash
# tests/lint-mktemp-guard.py (#509): the lint refuses an unguarded scratch folder and accepts the
# safe forms, so a clean run on tests/ means something. Each case is a fixture tree of its own.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LINT="$ROOT/tests/lint-mktemp-guard.py"
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/lmg.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
case_(){ # case_ <label> <want: pass|fail> <file body>
  rm -rf "$T/r"; mkdir -p "$T/r/tests"; printf '%s\n' "$3" > "$T/r/tests/x.test.sh"
  if python3 "$LINT" "$T/r" >/dev/null; then got=pass; else got=fail; fi
  [ "$got" = "$2" ] && ok "$1" || no "$1 (lint said $got)"
}
case_ "unguarded, no set -e: refused"            fail $'set -uo pipefail\nT=$(mktemp -d); rm -rf "$T/x"'
case_ "unguarded, quoted, with a template: refused" fail $'T="$(mktemp -d "${TMPDIR:-/tmp}/a.XXXX")"'
case_ "guarded with ||: accepted"                pass $'T=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; trap \'rm -rf "$T"\' EXIT'
case_ "under set -e: accepted"                   pass $'set -euo pipefail\nT=$(mktemp -d)'
case_ "set -e turned off again: refused"         fail $'set -e\nset +e\nT=$(mktemp -d)'
case_ "local masks the status, even under set -e: refused" fail $'set -e\nf(){ local d=$(mktemp -d); }'
case_ "local, then a guarded assignment: accepted" pass $'f(){ local d; d=$(mktemp -d) || return 1; }'
case_ "second of two on a line, unguarded: refused" fail $'A=$(mktemp -d) || exit 1; B=$(mktemp -d)'
case_ "mktemp for a file (no -d): not this lint's concern" pass $'F=$(mktemp)'
python3 "$LINT" "$ROOT" >/dev/null && ok "this repo's tests/: every scratch folder is checked" || no "this repo's tests/ has an unguarded mktemp -d (run tests/lint-mktemp-guard.py)"
printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
