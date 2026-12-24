#!/usr/bin/env bash
# hooks/media/card.py and /aios:card (#653). What must hold whatever the conversation does: only the card
# that was chosen is ever written or removed; a page the App would show blank or dead is refused; what keeps
# a card up to date is written after a yes and taken back exactly, with the rest of USER.md byte for byte.
# Usage: bash tests/card.test.sh. Written for bash 3.2; runs on Windows under Git Bash.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PYBIN=""; for c in python3 python "py -3"; do $c -c 'import sys' >/dev/null 2>&1 && { PYBIN="$c"; break; }; done
[ -n "$PYBIN" ] || { echo "SKIP: no working Python"; exit 0; }
H="$ROOT/hooks/media/card.py"
pass=0; fail=0
ok(){ pass=$((pass+1)); echo "  ok   $1"; }
no(){ fail=$((fail+1)); echo "  FAIL $1"; [ $# -gt 1 ] && echo "       $2"; return 0; }
echo "card"
T=$(mktemp -d "${TMPDIR:-/tmp}/card.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
native(){ if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }
N=$(native "$T"); mkdir -p "$T/v/hooks/custom" "$T/surfaces"
export AIOS_ROOT="$N/v" AIOS_BOARDS_DIR="$N/boards" AIOS_SURFACES_DIR="$N/surfaces"
card(){ OUT=$($PYBIN "$(native "$H")" "$@" 2>&1); RC=$?; }
snap(){ (cd "$T" && find boards v -type f 2>/dev/null | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(cksum < "$f")"; done); }
page(){ printf '<!doctype html><html><head><meta charset="utf-8"><style>body{margin:0}</style></head><body>%s</body></html>' "$2" > "$T/$1"; }
refused(){ # refused <label> <text in the reason> <args...>: exit 1, the reason, and nothing changed on disk
  local label="$1" why="$2" before; shift 2; before=$(snap); card "$@"
  if [ "$RC" = 1 ] && [ "$(snap)" = "$before" ]; then case "$OUT" in *"$why"*) ok "refused: $label" ;; *) no "refused for another reason: $label" "$OUT" ;; esac
  else no "not refused, or something changed: $label" "rc=$RC $OUT"; fi; }

page p.html '<ul><li>Order flour</li></ul><svg viewBox="0 0 1 1"><circle r="1"/></svg>'; P="$N/p.html"
cat > "$T/v/USER.md" <<'MD'
# USER.md

## Command personalizations

### /today

- Morning block starts at 06:00.

### /close-day

No overrides — use default behavior.

## Sources

kept
MD
cp "$T/v/USER.md" "$T/USER.before"

echo "-- make --"
card list --json; [ "$RC" = 0 ] && printf '%s' "$OUT" | $PYBIN -c 'import json,sys; assert json.load(sys.stdin) == {"cards": [], "app_running": False}' \
  && ok "no cards folder yet: an empty list, not an error" || no "list on an empty computer" "$OUT"
card put bakery-today --new --title "Panadería" --valid-for 93600 --icon calendar --page "$P"
[ "$RC" = 0 ] && cmp -s "$T/p.html" "$T/boards/bakery-today/index.html" && [ "$(ls -A "$T/boards/bakery-today" | tr '\n' ' ')" = "board.json index.html " ] \
  && $PYBIN - "$N/boards/bakery-today/board.json" <<'PY' && ok "a new card: the page as given, its title, icon and time, no leftovers" || no "the new card is wrong" "$OUT"
import json, sys
assert json.load(open(sys.argv[1], encoding="utf-8")) == {"title": "Panader\u00eda", "valid_for": 93600, "icon": "calendar"}
PY
case "$OUT" in *"isn't running"*) ok "it says the App isn't open" ;; *) no "it promised a card on screen with no App" "$OUT" ;; esac
refused "making a card over one that exists" "already a card" put bakery-today --new --title X --valid-for 600 --page "$P"
refused "changing a card that isn't there" "no card named" put other --page "$P"
for bad in ../x a/b .hidden Bakery con "a b" a-b-c-d-e-f; do refused "the new name '$bad'" "" put "$bad" --new --title X --valid-for 600 --page "$P"; done
refused "a new card with no title" "needs --title" put x --new --valid-for 600 --page "$P"

echo "-- pages the App would show blank or dead --"
i=0
while IFS='|' read -r what body; do i=$((i+1)); page "bad$i.html" "hi $body"; refused "$what" "blank or dead" put bakery-today --page "$N/bad$i.html"; done <<'BAD'
a script|<script>1</script>
a handler|<p onclick="x()">a</p>
a link|<a href="https://example.com">a</a>
a button|<button>go</button>
a remote picture|<img src="https://example.com/a.png">
a picture from the disk|<img src="file:///etc/hosts">
a remote style|<style>@import "https://example.com/a.css";</style>
a remote background|<p style="background:url(https://example.com/a.png)">a</p>
BAD
page good.html '<img alt="" src="data:image/png;base64,AAAA"><p style="background:url(data:image/png;base64,AAAA)">a &lt;script&gt;</p>'
card put bakery-today --page "$N/good.html"; [ "$RC" = 0 ] && ok "control: an embedded picture and escaped text are fine" || no "a good page was refused" "$OUT"
printf '<html><body>hi</body></html>' > "$T/nocs.html"; refused "a page that doesn't say its encoding" "charset" put bakery-today --page "$N/nocs.html"
page empty.html '<p> </p>'; refused "an empty page" "nothing to read" put bakery-today --page "$N/empty.html"

echo "-- change --"
card put bakery-today --page "$P" --title "Bakery"; $PYBIN - "$N/boards/bakery-today/board.json" <<'PY' && ok "a change keeps the folder, the icon and the time, and sets the title" || no "a change lost something" "$OUT"
import json, sys
assert json.load(open(sys.argv[1], encoding="utf-8")) == {"title": "Bakery", "valid_for": 93600, "icon": "calendar"}
PY
mkdir -p "$T/boards/pip"; cp "$T/p.html" "$T/boards/pip/index.html"; printf '{"title":"Pip","kind":"avatar"}' > "$T/boards/pip/board.json"
refused "writing over the avatar's card" "the avatar" put pip --page "$P"
refused "removing the avatar's card" "the avatar" remove pip --yes

echo "-- what keeps it up to date --"
card keep bakery-today --with today,close-day --how "what is left today, from today's note"
[ "$RC" = 0 ] && [ "$(grep -c '<!-- card:bakery-today -->$' "$T/v/USER.md")" = 2 ] && grep -q '^- Morning block starts at 06:00\.$' "$T/v/USER.md" && grep -q '^kept$' "$T/v/USER.md" \
  && ! grep -q '^No overrides' "$T/v/USER.md" && ok "a yes writes one line under each command, and the person's own line stays" || no "keep wrote the wrong thing" "$OUT $(cat "$T/v/USER.md")"
card list --json; printf '%s' "$OUT" | $PYBIN -c 'import json,sys; c=json.load(sys.stdin)["cards"]; assert [x["kept_by"] for x in c]==[["today","close-day"],[]] and c[0]["title"]=="Bakery" and c[1]["avatar"]' \
  && ok "list says which commands refresh it, and which card is the avatar" || no "list is wrong" "$OUT"
S1=$(cksum < "$T/v/USER.md"); card keep bakery-today --with today,close-day --how "what is left today, from today's note"
[ "$(cksum < "$T/v/USER.md")" = "$S1" ] && ok "saying yes twice changes nothing" || no "a second keep duplicated the line"
refused "a command that doesn't refresh cards" "one or more of" keep bakery-today --with update --how x
refused "words that would break the mark" "comment mark" keep bakery-today --with today --how "x --> y"
card keep bakery-today --nothing; cmp -s "$T/v/USER.md" "$T/USER.before" && ok "taking it back leaves USER.md byte for byte as it was" || no "USER.md is not as it was" "$(diff "$T/USER.before" "$T/v/USER.md")"
sed 's/$/\r/' "$T/USER.before" > "$T/v/USER.md"; cp "$T/v/USER.md" "$T/crlf"; card keep bakery-today --with close-day --how x
[ -z "$(LC_ALL=C grep -vc $'\r$' "$T/v/USER.md" | grep -v '^0$')" ] && card keep bakery-today --nothing && cmp -s "$T/v/USER.md" "$T/crlf" && ok "a USER.md with Windows line endings keeps them" || no "line endings changed"
cp "$T/USER.before" "$T/v/USER.md"; card keep bakery-today --with 7plan --how x
awk '/^### \/7plan/{f=1} f&&/card:bakery-today/{print "in"; exit} /^## Sources/{exit}' "$T/v/USER.md" | grep in >/dev/null && ok "a command with no section gets one, inside Command personalizations" || no "the new section is in the wrong place" "$(cat "$T/v/USER.md")"

cp "$T/USER.before" "$T/v/USER.md"; card keep bakery-today --nothing
i=0; while IFS='|' read -r what shape; do i=$((i+1)); printf "$shape" > "$T/v/USER.md"; cp "$T/v/USER.md" "$T/shape"
  card keep bakery-today --with today --how x; n=$(grep -c 'card:bakery-today -->' "$T/v/USER.md"); card keep bakery-today --nothing
  [ "$n" = 1 ] && cmp -s "$T/v/USER.md" "$T/shape" && ok "in and out, byte for byte: $what" || no "the spacing changed: $what" "n=$n $(diff "$T/shape" "$T/v/USER.md")"
done <<'SHAPES'
two blank lines at the end of the section|## Command personalizations\n\n### /today\n\n- mine\n\n\n### /drift\n\nx\n
no blank line before the next heading|## Command personalizations\n### /today\n- mine\n### /drift\nx\n
the end of a file with no final newline|## Command personalizations\n\n### /today\n\n- mine
the template's sentence, and no final newline|## Command personalizations\n\n### /today\nNo overrides \342\200\224 use default behavior.
SHAPES
cp "$T/USER.before" "$T/v/USER.md"; chmod 600 "$T/v/USER.md"
mode(){ $PYBIN -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$N/v/USER.md"; }
M0=$(mode); card keep bakery-today --with today --how x; M1=$(mode); card keep bakery-today --nothing
[ "$M0" = "$M1" ] && [ "$M0" = "$(mode)" ] && ok "USER.md keeps its own permissions" || no "permissions went from $M0 to $M1, then $(mode)"
chmod 644 "$T/v/USER.md"
printf '{"title":"Bakery\\nhours \\u2028 today","valid_for":600}' > "$T/boards/bakery-today/board.json"
card keep bakery-today --with today --how x; n=$(grep -c 'Bakery hours today.*card:bakery-today -->$' "$T/v/USER.md"); card keep bakery-today --nothing
[ "$n" = 1 ] && cmp -s "$T/v/USER.md" "$T/USER.before" && ok "a title another tool wrote on two lines goes in as one, and comes out whole" || no "half a line stayed" "n=$n $(diff "$T/USER.before" "$T/v/USER.md")"
printf '{"title":"Bakery","valid_for":600}' > "$T/boards/bakery-today/board.json"
mkdir -p "$T/real"; mv "$T/v/USER.md" "$T/real/USER.md"
if ln -s "$T/real/USER.md" "$T/v/USER.md" 2>/dev/null && [ -L "$T/v/USER.md" ]; then
  card keep bakery-today --with today --how x; n=$(grep -c 'card:bakery-today -->$' "$T/real/USER.md")
  [ "$n" = 1 ] && [ -L "$T/v/USER.md" ] && ok "a USER.md that is a link stays one, and the real file gets the line" || no "the link was replaced" "n=$n $(ls -l "$T/v")"
  card remove bakery-today --yes; [ -L "$T/v/USER.md" ] && cmp -s "$T/real/USER.md" "$T/USER.before" && ok "and removing the card does the same" || no "remove replaced the link, or left the line"
  card put bakery-today --new --title Bakery --valid-for 600 --page "$P"
else echo "  skip links aren't available here"; fi
rm -f "$T/v/USER.md"; cp "$T/USER.before" "$T/v/USER.md"; card keep bakery-today --with 7plan --how x

echo "-- remove --"
card put week --new --title "Week" --valid-for 600 --page "$P"; card keep week --with today --how "the week"
printf 'BOARD = "boards/bakery-today"\n' > "$T/v/hooks/custom/writer.py"; printf 'x = "boards/week-other"\n' > "$T/v/hooks/custom/other.py"
refused "removing without a yes" "needs --yes" remove bakery-today
case "$OUT" in *"/7plan"*"hooks/custom/writer.py"*) ok "and it says what stops, and what would bring it back" ;; *) no "it doesn't say what goes with it" "$OUT" ;; esac
case "$OUT" in *other.py*) no "it blames a script for another card" ;; *) ok "a script for another card isn't named" ;; esac
W0=$(cksum < "$T/boards/week/index.html"); card remove bakery-today --yes
[ "$RC" = 0 ] && [ ! -e "$T/boards/bakery-today" ] && [ "$(cksum < "$T/boards/week/index.html")" = "$W0" ] && [ -e "$T/boards/pip/index.html" ] \
  && ! grep -q 'card:bakery-today' "$T/v/USER.md" && grep -q 'card:week -->$' "$T/v/USER.md" && ok "a yes removes that card and what refreshed it, and no other" || no "remove touched something else, or left something" "$OUT"
for bad in .. . "" ../v; do refused "removing '$bad'" "no card named" remove "$bad" --yes; done
mkdir -p "$T/mine"; echo keep > "$T/mine/f"
if ln -s "$T/mine" "$T/boards/linked" 2>/dev/null && [ -L "$T/boards/linked" ]; then
  refused "removing a link to someone's folder" "left alone" remove linked --yes; [ -e "$T/mine/f" ] && ok "and that folder is untouched" || no "the linked folder was emptied"
  refused "writing through a link" "left alone" put linked --page "$P"
else echo "  skip links aren't available here"; fi

echo "-- the command --"
C="$ROOT/plugins/aios/commands/card.md"
awk 'NR>1&&/^---$/{exit} /^allowed-tools:/' "$C" | grep -F 'Bash(uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/media/card.py list --json)' >/dev/null \
  && ok "only the look is allowed ahead of time; writing and removing ask" || no "allowed-tools is not exactly the read-only look"
awk 'NR>1&&/^---$/{exit} /^allowed-tools:/' "$C" | grep -E 'card\.py (put|keep|remove)|Write|Edit|\*' >/dev/null && no "allowed-tools lets a change through" || ok "and nothing that changes a card is"
for f in TOOLS.md:'`/aios:card`' USER.md:'### /card' CLAUDE.md:'`card`' plugins/aios/commands/_index.md:'[[card]]' skills/aios/boards/SKILL.md:'/aios:card'; do
  grep -qF -- "${f#*:}" "$ROOT/${f%%:*}" && ok "${f%%:*} names it" || no "${f%%:*} doesn't name it"; done
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
