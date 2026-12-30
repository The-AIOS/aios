#!/usr/bin/env bash
# tests/defenses-private-offer.test.sh
#
# hooks/install/defenses.py, private_offer(): /aios:defenses offers to make the settings file its owner's
# alone only when an older copy beside it was. It reads and never writes, names the real file behind a link,
# and its `fix` line changes the file and the copies listed, nothing else. Throwaway folders only.
# Usage: bash tests/defenses-private-offer.test.sh. Written for bash 3.2.
set -u
cd "$(dirname "$0")/.." || exit 1
R="$PWD"; PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
PY=${PYBIN:-python3}
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) echo "  skip: no POSIX modes on Windows, where the offer is never made"; exit 0 ;; esac
# In /tmp, not $TMPDIR: macOS keeps that one inside a private folder, where the offer is rightly never made.
T="$(mktemp -d /tmp/dpo.XXXXXX)" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
T=$(cd "$T" && pwd -P)
chmod 755 "$T"; mkdir -p "$T/aios"
check(){ $PY "$R/hooks/install/defenses.py" --check --json --claude-dir "$1" --aios-root "$T/aios" 2>/dev/null; }
get(){ check "$1" | $PY -c 'import json,sys; o=json.load(sys.stdin)["private_offer"]; print("null" if o is None else eval("o"+sys.argv[1]) if len(sys.argv)>1 else "offer")' ${2+"$2"}; }
mode(){ $PY -c 'import os,stat,sys; print("%04o" % stat.S_IMODE(os.stat(sys.argv[1]).st_mode))' "$1"; }
mk(){ # mk <folder> <settings mode> <old copy mode>
  mkdir -p "$T/$1"; echo '{}' > "$T/$1/settings.json.aios-defenses-20260101-100000.bak"; touch -t 202601011000 "$T/$1/settings.json.aios-defenses-20260101-100000.bak"
  chmod "$3" "$T/$1/settings.json.aios-defenses-20260101-100000.bak"; echo '{}' > "$T/$1/settings.json"; chmod "$2" "$T/$1/settings.json"; }

echo "── it speaks only when an older copy was the owner's alone ──"
mk was 644 600;     [ "$(get "$T/was")" = offer ] && ok "open now, private before: offered" || no "no offer" "$(get "$T/was")"
mk chosen 644 644;  [ "$(get "$T/chosen")" = null ] && ok "open now and before: somebody's choice, silent" || no "asked someone who chose it"
mk fine 600 600;    [ "$(get "$T/fine")" = null ] && ok "private already: silent" || no "offered on a private file"
mkdir "$T/alone"; echo '{}' > "$T/alone/settings.json"; chmod 644 "$T/alone/settings.json"
[ "$(get "$T/alone")" = null ] && ok "no copy to compare with: silent" || no "offered with no evidence"
mk other 644 644; echo '{}' > "$T/other/settings.json.mine"; chmod 600 "$T/other/settings.json.mine"
[ "$(get "$T/other")" = null ] && ok "a private file the AIOS didn't save proves nothing" || no "read somebody else's copy as evidence"
mk newer 644 600; touch -t 203001011000 "$T/newer/settings.json.aios-defenses-20260101-100000.bak"
[ "$(get "$T/newer")" = null ] && ok "a copy newer than the file is not an older copy" || no "a newer copy counted"
mk shut 644 600; chmod 700 "$T/shut"; [ "$(get "$T/shut")" = null ] && ok "a folder closed to everyone else: they can't reach it, silent" || no "said others can open a file they can't reach"
mkdir "$T/up"; mk up/in 644 600; chmod 700 "$T/up"; [ "$(get "$T/up/in")" = null ] && ok "and so for a folder further up" || no "looked only at the nearest folder"
chmod 755 "$T/up"; [ "$(get "$T/up/in")" = offer ] && ok "opened again: offered" || no "silent on an open folder"
mk link 644 644; ln -s "$T/was/settings.json.aios-defenses-20260101-100000.bak" "$T/link/settings.json.aios-defenses-20260102-100000.bak"
[ "$(get "$T/link")" = null ] && ok "a link among the copies is not read" || no "followed a link"

echo "── it only reads ──"
b=$(cd "$T/was" && ls -lR); check "$T/was" >/dev/null; [ "$b" = "$(cd "$T/was" && ls -lR)" ] && ok "--check changes no file and no mode" || no "--check changed something"

echo "── the fix it hands over ──"
echo '{}' > "$T/was/settings.json.bak-aios-20260102000000"; chmod 644 "$T/was/settings.json.bak-aios-20260102000000"
echo x > "$T/was/notes.txt"; chmod 644 "$T/was/notes.txt"
[ "$(get "$T/was" '["copies"]')" = "['$T/was/settings.json.bak-aios-20260102000000']" ] && ok "an open copy is listed" || no "copies" "$(get "$T/was" '["copies"]')"
sh -c "$(get "$T/was" '["fix"]')"
[ "$(mode "$T/was/settings.json")" = 0600 ] && [ "$(mode "$T/was/settings.json.bak-aios-20260102000000")" = 0600 ] && ok "it makes the file and that copy 0600" || no "modes after the fix"
[ "$(mode "$T/was/notes.txt")" = 0644 ] && ok "and touches nothing else" || no "changed another file"
[ "$(get "$T/was")" = null ] && ok "asked once: the offer is gone" || no "still offered after the fix"
mkdir "$T/a b; touch x"; mk "a b; touch x" 644 600; (cd "$T" && sh -c "$(get "$T/a b; touch x" '["fix"]')"); [ "$(mode "$T/a b; touch x/settings.json")" = 0600 ] && [ ! -e "$T/x" ] && ok "a folder's name can't add to the command" || no "the path was not quoted"

echo "── a settings file that is a link ──"
mk real 644 600; mkdir "$T/dot"; ln -s "$T/real/settings.json" "$T/dot/settings.json"
[ "$(get "$T/dot" '["file"]')" = "$T/real/settings.json" ] && [ "$(get "$T/dot" '["elsewhere"]')" = True ] && ok "the real file is named, and marked as elsewhere" || no "the link was not resolved"
mk home 644 600; [ "$(get "$T/home" '["elsewhere"]')" = False ] && ok "a plain file is not" || no "a plain file marked elsewhere"

echo "── the command asks before it runs it ──"
D=plugins/aios/commands/defenses.md
grep -q 'On their yes, and only then, run the `fix` line exactly as given' "$D" && grep -q 'Name `file` when `elsewhere` is true' "$D" && grep -q "A sandbox refuses this change" "$D" && ok "the yes comes first, and a linked file is named in the question" || no "the command text lost the rule"

printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"; [ "$FAIL" = 0 ]
