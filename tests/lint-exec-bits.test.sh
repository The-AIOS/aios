#!/usr/bin/env bash
# tests/lint-exec-bits.py (#362): the lint refuses a hook run by name without its exec bit or
# shebang and leaves library scripts alone, so a clean run on hooks/ means something.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LINT="$ROOT/tests/lint-exec-bits.py"
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/leb.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
case_(){ # case_ <label> <want: pass|fail> <path under hooks/> <mode> <first line>
  rm -rf "${T:?}/r"; mkdir -p "$T/r/hooks/$(dirname "$3")"
  printf '%s\necho hi\n' "$5" > "$T/r/hooks/$3"; chmod "$4" "$T/r/hooks/$3"
  if python3 "$LINT" "$T/r" >/dev/null; then got=pass; else got=fail; fi
  [ "$got" = "$2" ] && ok "$1" || no "$1 (lint said $got)"
}
case_ "extensionless hook, 755 + shebang: accepted"    pass vault/aios-x 755 '#!/usr/bin/env bash'
case_ "extensionless hook, 644: refused"               fail vault/aios-x 644 '#!/usr/bin/env bash'
case_ "extensionless hook, no shebang: refused"        fail context/whoami 755 'echo no shebang'
case_ "deeper extensionless hook, 644: refused"        fail claude-identity/rc-x 644 '#!/usr/bin/env python3'
case_ "git hook with an extension, 644: refused"       fail git/secret-scan.sh 644 '#!/usr/bin/env bash'
case_ "git hook, 755: accepted"                        pass git/pre-push 755 '#!/bin/sh'
case_ "library .py, 644 with a shebang: accepted"      pass pipeline/x.py 644 '#!/usr/bin/env python3'
case_ "operator's custom/, 644: not this lint's"       pass custom/mine 644 '#!/bin/sh'
case_ "a README beside git hooks: not a hook"          pass git/README.md 644 '# notes'
python3 "$LINT" "$ROOT" >/dev/null && ok "this repo's hooks/: every hook run by name is executable" || no "a hook run by name is not executable (run tests/lint-exec-bits.py)"
printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
