#!/usr/bin/env bash
# tests/lint-rm-variable-target.py (#602): the lint refuses an rm target in a command spec that
# starts with a bare variable and accepts the guarded forms, so a clean run on the specs means
# something. Each case is a fixture spec of its own.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LINT="$ROOT/tests/lint-rm-variable-target.py"
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/lrv.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
case_(){ # case_ <label> <want: pass|fail> <spec body>
  rm -rf "${T:?}/r"; mkdir -p "$T/r/plugins/aios/commands"; printf '%s\n' "$3" > "$T/r/plugins/aios/commands/x.md"
  if python3 "$LINT" "$T/r" >/dev/null; then got=pass; else got=fail; fi
  [ "$got" = "$2" ] && ok "$1" || no "$1 (lint said $got)"
}
case_ "the reported form, rm -f \"\$V/\$f\": refused"       fail $'```bash\nrm -f "$V/$f" && echo "removed\t$f"\n```'
case_ "guarded, \${V:?}/\${f:?}: accepted"                   pass $'```bash\nrm -f "${V:?}/${f:?}" && echo "removed\t$f"\n```'
case_ "braced without :?, \${V}/x: refused"                  fail $'```bash\nrm -rf "${V}/x"\n```'
case_ "a default, \${V:-/tmp}/x: refused"                    fail $'```bash\nrm -rf "${V:-/tmp}/x"\n```'
case_ "unquoted \$P/x: refused"                              fail $'```bash\nrm -f $P/x\n```'
case_ "second target unguarded: refused"                     fail $'```bash\nrm -rf "${A:?}" "$B.stale.$$"\n```'
case_ "inside an indented block, after a pipe: refused"      fail $'   ```bash\n   true | rm -f "$P/.scr-a"\n   ```'
case_ "inline code in prose: refused"                        fail $'Then `rm -f "$P/.x"` at the end.'
case_ "\$HOME-led target: accepted"                          pass $'```bash\nrm -f "$HOME/aios/.aios-run/update-files"\n```'
case_ "a literal path: accepted"                             pass $'```bash\nrm -rf /tmp/aios-update-check ~/x .git\n```'
case_ "a variable later in the path only: accepted"          pass $'```bash\nrm -f ".aios-run/$f"\n```'
case_ "a variable after the command ends: accepted"          pass $'```bash\nrm -f "${V:?}/x" && echo "$V"; cp "$a" "$b"\n```'
case_ "a comment after the target: accepted"                 pass $'```bash\nrm -f "${V:?}/x"   # not $V here\n```'
case_ "prose naming rm with no target: accepted"             pass $'This step used to end with `rm -rf` of the clone.'
case_ "a word that only contains rm: accepted"               pass $'```bash\nconfirm "$V/x"; perform "$V"\n```'
python3 "$LINT" "$ROOT" >/dev/null && ok "this repo's command specs: every variable-led rm target is guarded" || no "a command spec has an unguarded rm target (run tests/lint-rm-variable-target.py)"
printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
