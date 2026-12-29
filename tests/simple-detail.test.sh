#!/usr/bin/env bash
# tests/simple-detail.test.sh
#
# Setup asks once how much technical detail the operator wants (#373). The answer lives in USER.md, CLAUDE.md
# honours it, and install-settings.py --view sets the view sessions start in without touching anything else.
# Usage: bash tests/simple-detail.test.sh. Written for bash 3.2.
set -u
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
PY=${PYBIN:-python3}
T="$(mktemp -d "${TMPDIR:-/tmp}/sd.XXXXXX")" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
S="$T/settings.json"
v(){ $PY hooks/install/install-settings.py --settings "$S" --view "$@" 2>&1; }
val(){ $PY -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])), sort_keys=True))' "$S"; }
echo '{"model": "x", "hooks": {}}' > "$S"; b=$(val)
v focus >/dev/null; [ "$(val)" = "$b" ] && ok "without --apply nothing is written" || no "wrote without --apply"
v focus --apply >/dev/null; [ "$(val)" = '{"hooks": {}, "model": "x", "viewMode": "focus"}' ] && ok "focus is set, and every other key stays" || no "wrong settings" "$(val)"
v default --apply >/dev/null; [ "$(val)" = "$b" ] && ok "default takes it back" || no "not taken back" "$(val)"
echo '{"viewMode": "verbose"}' > "$S"; v focus --apply >/dev/null; v default --apply >/dev/null; [ "$(val)" = '{"viewMode": "verbose"}' ] && ok "a view the person set is never changed" || no "changed the person's view" "$(val)"
echo '{broken' > "$S"; v focus --apply >/dev/null; [ $? = 1 ] && [ "$(cat "$S")" = '{broken' ] && ok "a file it can't read is left as it is" || no "touched a broken file"
rm "$S"; v focus --apply >/dev/null; [ "$(val)" = '{"viewMode": "focus"}' ] && ok "no settings file yet: it is created" || no "no file created"
C=plugins/aios/commands/cold-start-interview.md
[ "$(grep -c '^3\. \*\*How much detail\*\*' "$C")" = 1 ] && grep -q -- '--view focus --apply' "$C" && ok "setup asks once, and sets the view" || no "setup doesn't ask"
grep -q "New sessions will also show you the answer without the steps before it" "$C" && ok "and says out loud that the steps will be hidden, and how to get them back" || no "the view changes without a word"
grep -q '^- \*\*Detail:\*\* technical' USER.md && ok "USER.md holds the answer, technical until someone chooses" || no "USER.md has no Detail line"
grep -q '^\*\*`Detail: simple` in `USER.md` § Settings\*\*.*no path, command or code' CLAUDE.md && ok "CLAUDE.md honours it in every session" || no "CLAUDE.md doesn't read it"
grep -q '^\*\*`Detail: simple`.*asks for a yes still names exactly what will change' CLAUDE.md && ok "plain words never make a consent vaguer" || no "a yes can be asked for in vague words"
printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"; [ "$FAIL" = 0 ]
