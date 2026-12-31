#!/usr/bin/env bash
# tests/provenance-persists.test.sh
#
# #350: the outside-content label outlives the session that read the source. In a scratch framework
# root and a scratch marker folder (AIOS_ROOT, AIOS_PROVENANCE_DIR), asserts:
#   - provenance.py --tool, labelling an email result, notes the kind of source for that session only;
#   - --stamp gives a vault .md note that session writes `provenance: external` and its sources,
#     keeping every other frontmatter key, the body and CRLF line endings; a second source is merged;
#     the stamp is sticky (never removed, nothing rewritten when nothing new);
#   - no stamp for a session that read nothing outside, a file outside the vault, or a non-.md file;
#   - --read labels a stamped note, naming its sources, and says nothing for an unstamped one;
#   - the context floor marks a stamped observed/ file, and only that one;
#   - --gate asks before such a session writes into context/observed/, and not when INTENT.md makes
#     those writes autonomous, for another session, or for another folder;
#   - a session id that is not a plain name never becomes a path.
set -u
SRC="$(cd "$(dirname "$0")/.." && pwd)"
P="$SRC/hooks/context/provenance.py"
PYBIN="${PYBIN:-python3}"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; [ -n "${2:-}" ] && echo "      $2"; FAIL=$((FAIL+1)); }
T="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
R="$T/root"; M="$T/marks"; V="$R/vault"; OBS="$V/00 - notes/context/observed"; DEC="$V/00 - notes/context/declared"
mkdir -p "$OBS" "$DEC" "$V/00 - notes/reflections" "$T/outside"
printf '| Domain | Level | Notes |\n|---|---|---|\n| Observed context writes | ask | |\n' > "$R/INTENT.md"
prov(){ AIOS_ROOT="$R" AIOS_PROVENANCE_DIR="$M" HOME="$T" $PYBIN "$P" "$@"; }
j(){ $PYBIN -c 'import json,sys; print(json.dumps(dict(zip(sys.argv[1::2], sys.argv[2::2]))))' "$@"; }
hook(){ # mode session tool path
  printf '{"session_id":"%s","tool_name":"%s","tool_input":{"file_path":"%s"},"tool_response":{}}' "$2" "$3" "$4" | prov "$1"
}

echo "1. a labelled result is noted for its session"
out=$(printf '{"session_id":"sessA","tool_name":"mcp__claude_ai_Gmail__get_thread","tool_response":{"x":1}}' | prov --tool)
case "$out" in *"an email"*) ok "the email result is labelled as before" ;; *) no "no label" "$out" ;; esac
[ "$($PYBIN -c 'import json,sys;print(json.load(open(sys.argv[1]))["sources"])' "$M/sessA.json" 2>/dev/null)" = "['an email']" ] \
  && ok "the session's marker holds the kind of source, not the content" || no "marker wrong" "$(cat "$M/sessA.json" 2>/dev/null)"
[ ! -e "$M/sessB.json" ] && ok "no marker for a session that read nothing outside" || no "sessB has a marker"
printf '{"session_id":"../../etc/x","tool_name":"WebFetch","tool_response":{}}' | prov --tool >/dev/null
[ -z "$(find "$T" -name 'x.json' -not -path "$M/*")" ] && ok "a session id that is not a plain name never becomes a path" || no "a path escaped the marker folder"

echo "2. --stamp"
N="$V/00 - notes/reflections/n.md"
printf -- '---\ntitle: N\ntags: [a]\n---\nbody line\n' > "$N"
out=$(hook --stamp sessA Write "$N")
$PYBIN - "$N" <<'PY' && ok "a note the session wrote gets the stamp, every other key and the body kept" || no "stamp wrong" "$(cat "$N")"
import sys
t = open(sys.argv[1]).read()
assert t == '---\ntitle: N\ntags: [a]\nprovenance: external\nsources: ["an email"]\n---\nbody line\n', repr(t)
PY
case "$out" in *"read it again before editing"*) ok "the session is told the file changed on disk" ;; *) no "no notice to the session" "$out" ;; esac
printf '{"session_id":"sessA","tool_name":"WebFetch","tool_response":{}}' | prov --tool >/dev/null
hook --stamp sessA Edit "$N" >/dev/null
grep -q '^sources: \["an email", "a web page"\]$' "$N" && ok "a second source is merged, the first kept" || no "sources not merged" "$(cat "$N")"
cp "$N" "$T/n.before"; out=$(hook --stamp sessA Edit "$N")
cmp -s "$N" "$T/n.before" && [ -z "$out" ] && ok "nothing new: the file is not rewritten" || no "rewrote an up-to-date stamp"
printf -- 'x\n' >> "$N"; hook --stamp sessB Edit "$N" >/dev/null
grep -q '^provenance: external$' "$N" && ok "the stamp is sticky: a later edit by a clean session keeps it" || no "stamp lost"
C="$V/00 - notes/reflections/crlf.md"; printf 'first\r\nsecond\r\n' > "$C"
hook --stamp sessA Write "$C" >/dev/null
$PYBIN - "$C" <<'PY' && ok "a note without frontmatter gets one, CRLF kept" || no "CRLF note wrong" "$(od -c "$C" | head -5)"
import sys
b = open(sys.argv[1], "rb").read()
assert b == b'---\r\nprovenance: external\r\nsources: ["an email", "a web page"]\r\n---\r\nfirst\r\nsecond\r\n', b
PY
U="$V/00 - notes/reflections/clean.md"; printf 'clean\n' > "$U"; hook --stamp sessB Write "$U" >/dev/null
O="$T/outside/o.md"; printf 'o\n' > "$O"; hook --stamp sessA Write "$O" >/dev/null
J="$V/data.json"; printf '{}\n' > "$J"; hook --stamp sessA Write "$J" >/dev/null
[ "$(cat "$U")" = clean ] && [ "$(cat "$O")" = o ] && [ "$(cat "$J")" = '{}' ] \
  && ok "no stamp for a clean session, a file outside the vault, or a non-.md file" || no "stamped something it should not"

echo "3. --read"
out=$(hook --read sessZ Read "$N")
case "$out" in *"provenance: external"*"an email, a web page"*) ok "reading a stamped note labels it, naming its sources" ;; *) no "no label on read" "$out" ;; esac
out=$(hook --read sessZ Read "$U"); [ -z "$out" ] && ok "an unstamped note gets nothing" || no "labelled a clean note" "$out"

echo "4. the context floor"
printf -- '# Profile\n\n### One (2026-12-01)\nx\n\n### Two (2026-12-02)\ny\n\n### Three (2026-12-03)\nz\n' > "$OBS/clean.md"
printf -- '---\nprovenance: external\nsources: ["an email"]\n---\n# P\n\n### A (2026-12-01)\nx\n\n### B (2026-12-02)\ny\n\n### C (2026-12-03)\nz\n' > "$OBS/stamped.md"
printf -- '# About me\n' > "$DEC/about_me.md"
F=$($PYBIN "$SRC/hooks/context/context-floor.py" --print "$R" 2>/dev/null)
echo "$F" | grep -q '^### FILE: stamped.md .*\[OUTSIDE CONTENT: saved by a session that had read an email' \
  && ok "a stamped observed file is marked in the floor" || no "no mark on the stamped file" "$(echo "$F" | grep '### FILE')"
echo "$F" | grep '^### FILE: clean.md' | grep -q OUTSIDE && no "the clean file is marked too" || ok "the clean file is not"

echo "5. --gate"
G="$OBS/new.md"
out=$(hook --gate sessA Write "$G")
case "$out" in *'"permissionDecision": "ask"'*"context/observed/"*) ok "a write into observed/ by a session that read outside content asks first" ;; *) no "no ask" "$out" ;; esac
out=$(hook --gate sessB Write "$G"); [ -z "$out" ] && ok "a clean session is not asked" || no "asked a clean session" "$out"
out=$(hook --gate sessA Write "$N"); [ -z "$out" ] && ok "a note outside observed/ is not asked about" || no "asked outside observed/" "$out"
level(){ printf '| Domain | Level | Notes |\n|---|---|---|\n'; printf '%s\n' "$@"; }
asks(){ out=$(hook --gate sessA Write "$G"); case "$out" in *'"permissionDecision": "ask"'*) return 0;; *) return 1;; esac; }
bad=""; for r in '| *Observed context writes* | *autonomous* | |' '| _Observed context writes_ | _autonomous_ | |' '| ***Observed context writes*** | autonomous | |' '| Observed context writes | *autonomous* | |'; do
  level "$r" > "$R/INTENT.md"; asks || bad="$bad [$r]"; done
[ -z "$bad" ] && ok "a row in italics is an example, not a setting: the ask stays" || no "an example row was read as a setting" "$bad"
cp "$SRC/INTENT.md" "$R/INTENT.md"; asks && ok "the INTENT.md the framework ships sets nothing: the ask stays" || no "the shipped INTENT.md turns the ask off" "$out"
level '| *Observed context writes* | *ask* | |' '| Observed context writes | autonomous | |' > "$R/INTENT.md"
asks && no "the real row under an example was not read" "$out" || ok "the real row counts, also below an example"
level '| **Observed context writes** | **autonomous** | |' > "$R/INTENT.md"
asks && no "bold was read as an example" "$out" || ok "bold is still a setting"
level '| Observed context writes | autonomous | |' > "$R/INTENT.md"
out=$(hook --gate sessA Write "$G"); [ -z "$out" ] && ok "INTENT.md's autonomous level skips the ask" || no "asked despite autonomous" "$out"
out=$(hook --gate sessA Edit "$R/INTENT.md")
case "$out" in *'"permissionDecision": "ask"'*"INTENT.md"*) ok "a write to INTENT.md (the gate's own switch) by such a session always asks, even set to autonomous" ;; *) no "INTENT.md write not asked" "$out" ;; esac
out=$(hook --gate sessB Edit "$R/INTENT.md"); [ -z "$out" ] && ok "a clean session editing INTENT.md is not asked" || no "asked a clean session about INTENT.md" "$out"
ln -s "$R/INTENT.md" "$T/intent-link.md"
out=$(hook --gate sessA Write "$T/intent-link.md")
case "$out" in *'"permissionDecision": "ask"'*) ok "a link to INTENT.md is asked about too (the path is resolved)" ;; *) no "a symlink to INTENT.md slipped past" "$out" ;; esac

echo "6. never breaks a call"
bad=""
for mode in --stamp --read --gate; do
  out=$(printf 'garbage' | prov $mode); rc=$?
  [ "$rc" = 0 ] && [ -z "$out" ] || bad="$bad $mode(exit $rc: $out)"
done
[ -z "$bad" ] && ok "garbage input: exit 0 and silent in every new mode" || no "a mode broke on garbage" "$bad"

echo "── RESULT: $PASS passed, $FAIL failed ──"
[ "$FAIL" = 0 ]
