#!/usr/bin/env bash
# hooks/install/self-running.py (#347): which framework files run by themselves, derived from the LIVE
# settings, and the record of what an unattended /aios:update held back. Plus /aios:update's Step 3
# block that uses it, run as written (bash and zsh) against a fixture vault and clone.
#
# Every case pairs a file that must be IN the class with one that must stay OUT, so a helper that
# listed everything, or nothing, fails here. Nothing in this file runs a settings command: one of the
# fixture commands would create a file if it ever ran, and the last case checks it never appears.
#
# Canonical-only (Tier 0). bash 3.2. Run: bash tests/self-running.test.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
H="$ROOT/hooks/install/self-running.py"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; FAIL=$((FAIL+1)); }
[ -f "$H" ] || { echo "::error::missing $H"; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/selfrun.XXXXXX"); trap 'rm -rf "$T"' EXIT
V="$T/home/aios"; mkdir -p "$V/hooks/context" "$V/hooks/claude-identity" "$V/hooks/pipeline" "$V/hooks/custom" "$V/.claude" "$T/home/.claude"
w(){ mkdir -p "$(dirname "$V/$1")"; printf '%s\n' "$2" > "$V/$1"; }
# Wired directly, and what they load:
w hooks/context/provenance.py   $'#!/usr/bin/env python3\nimport os, sys\nfrom _prov_lib import label\nimport json'
w hooks/context/_prov_lib.py    $'def label(): return 1'
w hooks/context/inject.sh       $'#!/bin/bash\n. "$(dirname "$0")/_dates.sh"\necho now'
w hooks/context/_dates.sh       $'d(){ date; }'
w hooks/claude-identity/statusline.py $'#!/usr/bin/env python3\nimport sys, os\nsys.path.insert(0, os.path.join(HERE, "..", "pipeline"))\nimport quota_math'
w hooks/pipeline/quota_math.py  $'X = 1'
w hooks/context/whoami          $'#!/bin/sh\npython3 ~/aios/hooks/context/session_name.py'
w hooks/context/session_name.py $'def name(): pass'
# Present in the framework, NOT wired and loaded by nothing wired:
w hooks/pipeline/pipeline-executor.py $'#!/usr/bin/env python3\nimport quota_math'
w hooks/context/unrelated.py    $'print(1)'
# Wired by the operator under custom/, and a framework doc a wired script merely names:
w hooks/custom/mine.py          $'#!/usr/bin/env python3\nprint("mine")'
w CLAUDE.md                     $'# contract'
printf '%s\n' "$(cat "$V/hooks/context/provenance.py")" '# reads ~/aios/CLAUDE.md for its rules' > "$V/hooks/context/provenance.py"

cat > "$T/home/.claude/settings.json" <<EOF
{"hooks": {
  "UserPromptSubmit": [{"hooks": [
    {"type": "command", "command": "[ ! -f ~/aios/hooks/context/provenance.py ] || python3 ~/aios/hooks/context/provenance.py --prompt"},
    {"type": "command", "command": "bash \$HOME/aios/hooks/context/inject.sh"},
    {"type": "command", "command": "python3 ~/aios/hooks/custom/mine.py; touch $T/ran"}]}],
  "SessionStart": [{"hooks": [{"type": "command", "command": "$V/hooks/context/whoami"}]}]},
 "statusLine": {"type": "command", "command": "python3 \"\${HOME}/aios/hooks/claude-identity/statusline.py\""}}
EOF
list(){ HOME="$T/home" CLAUDE_CONFIG_DIR= python3 "$H" list --vault "$V" "$@" 2>"$T/err"; }
has(){ printf '%s\n' "$1" | grep -xF "$2" >/dev/null; }

echo "── 1. the class comes from the live settings, in every spelling a command uses ──"
L=$(list)
for f in hooks/context/provenance.py hooks/context/inject.sh hooks/claude-identity/statusline.py hooks/context/whoami; do
  has "$L" "$f" && ok "wired: $f" || no "wired file missing from the class: $f"
done
echo "── 2. what a wired script loads is in the class; what nothing wired loads is not ──"
for f in hooks/context/_prov_lib.py hooks/context/_dates.sh hooks/pipeline/quota_math.py hooks/context/session_name.py; do
  has "$L" "$f" && ok "loaded by a wired script: $f" || no "a file a wired script loads is missing: $f"
done
for f in hooks/pipeline/pipeline-executor.py hooks/context/unrelated.py; do
  has "$L" "$f" && no "library code nothing wired loads was listed: $f" || ok "not wired, not loaded: $f stays out"
done
echo "── 3. never the operator's own hooks, never a document ──"
has "$L" hooks/custom/mine.py && no "an operator-wired hook under custom/ was listed" || ok "a hook the operator wired under custom/ is never listed"
has "$L" CLAUDE.md && no "a document a script names was listed" || ok "a document a wired script names is not in the class"
echo "── 4. a hook wired in the vault's own settings counts; no settings means an empty class ──"
w hooks/context/floor.py $'#!/usr/bin/env python3\nprint(1)'
printf '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"python3 ~/aios/hooks/context/floor.py"}]}]}}' > "$V/.claude/settings.local.json"
has "$(list)" hooks/context/floor.py && ok "wired in the vault's .claude/settings.local.json: listed" || no "a hook wired in the vault's settings was missed"
rm -f "$V/.claude/settings.local.json"
has "$(list)" hooks/context/floor.py && no "an unwired file stayed listed after its wiring was removed" || ok "the same file, unwired: not listed (read at run time, not remembered)"
E=$(HOME="$T/nohome" python3 "$H" list --vault "$V" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$E" ] && ok "no settings files at all: empty class, exit 0" || no "no settings: rc=$rc out=$E"
printf '{not json' > "$T/bad.json"
E=$(python3 "$H" list --vault "$V" --settings "$T/bad.json" 2>&1 >/dev/null); rc=$?
[ "$rc" = 0 ] && printf '%s' "$E" | grep -q "could not be read" && ok "an unreadable settings file is named, and wires nothing" || no "bad settings: rc=$rc $E"
echo "── 5. the new version's helpers count too (the clone is a second root) ──"
U="$T/clone"; mkdir -p "$U/hooks/context"; cp -R "$V/hooks" "$U/"
printf '%s\n' '#!/usr/bin/env python3' 'from _new_helper import go' > "$U/hooks/context/provenance.py"; printf 'def go(): pass\n' > "$U/hooks/context/_new_helper.py"
has "$(list --root "$V" --root "$U")" hooks/context/_new_helper.py && ok "a helper only the new version loads is in the class" || no "the upstream-only helper was missed"
has "$(list)" hooks/context/_new_helper.py && no "listed a helper that exists in neither root given" || ok "and without the clone root it is not invented"
echo "── 6. classify keeps only the changed files that are in the class ──"
printf '%s\n' hooks/context/_prov_lib.py hooks/pipeline/pipeline-executor.py README.md hooks/claude-identity/statusline.py > "$T/changed"
C=$(HOME="$T/home" python3 "$H" classify --vault "$V" --changed "$T/changed")
[ "$C" = "$(printf 'hooks/context/_prov_lib.py\nhooks/claude-identity/statusline.py')" ] && ok "classify: the two class members, in the order given" || no "classify gave: $C"
echo "── 7. the hold record: held, then released ──"
[ "$(python3 "$H" held --vault "$V")" = "update-held: none" ] && ok "nothing recorded: 'update-held: none'" || no "held with no record"
python3 "$H" hold --vault "$V" --upstream abcdef1234 hooks/context/provenance.py hooks/context/_prov_lib.py >/dev/null
O=$(python3 "$H" held --vault "$V")
[ "$(printf '%s\n' "$O" | grep -c '^update-held: hooks/')" = 2 ] && printf '%s' "$O" | grep -q 'upstream abcdef1' && ok "held: one line per file, with the upstream hash" || no "held output: $O"
printf 'garbage' > "$V/.aios-run/update-held.json"
python3 "$H" held --vault "$V" | grep -q "cannot be read" && ok "an unreadable record still surfaces, never reads as none" || no "an unreadable record read as none"
python3 "$H" release --vault "$V"
[ "$(python3 "$H" held --vault "$V")" = "update-held: none" ] && ok "released: none again" || no "release left a record"
echo "── 8. /aios:update Step 3's block, run as written ──"
BLK=$(awk '/^\*\*First, the scripts that run by themselves/{f=1} f && /^```bash$/{g=1; next} g && /^```$/{exit} g' "$ROOT/plugins/aios/commands/update.md")
[ -n "$BLK" ] || no "could not extract Step 3's self-running block from update.md"
mkdir -p "$T/home/aios/.aios-run"; cp "$T/changed" "$T/home/aios/.aios-run/update-files"
mkdir -p "$U/hooks/install"; cp "$H" "$U/hooks/install/"
for sh in bash zsh; do
  command -v $sh >/dev/null || { echo "  - $sh not installed, skipped"; continue; }
  rm -f "$T/home/aios/.aios-run/update-self-running"
  BLK2=$(printf '%s\n' "$BLK" | sed "s#/tmp/aios-update-check#$U#g")
  HOME="$T/home" $sh -c "$BLK2" >/dev/null 2>&1
  got=$(cat "$T/home/aios/.aios-run/update-self-running" 2>/dev/null)
  [ "$got" = "$(printf 'hooks/context/_prov_lib.py\nhooks/claude-identity/statusline.py')" ] && ok "$sh: the block writes the changed self-running files" || no "$sh: the block wrote: '$got'"
done
echo "── 9. reading the settings never runs them ──"
[ ! -e "$T/ran" ] && ok "a fixture command that would create a file never ran" || no "a settings command was EXECUTED"

echo "── RESULT: $PASS passed, $FAIL failed  (${BASH_VERSION:+bash $BASH_VERSION}) ──"
[ "$FAIL" = 0 ]
