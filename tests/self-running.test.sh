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
export AIOS_QUOTA_NOTIFY=0   # section 12 names _watch.py as a fixture; nothing here runs the watcher
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
H="$ROOT/hooks/install/self-running.py"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; FAIL=$((FAIL+1)); }
[ -f "$H" ] || { echo "::error::missing $H"; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/selfrun.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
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
# FAIL CLOSED (#452): no settings, or settings that will not parse, are not "nothing wired".
E=$(HOME="$T/nohome" python3 "$H" list --vault "$V" 2>&1); rc=$?
[ "$rc" = 3 ] && printf '%s' "$E" | grep -F "FAIL CLOSED" >/dev/null && ok "no settings file at all: exit 3, FAIL CLOSED, never an empty class" || no "no settings: rc=$rc out=$E"
printf '{"hooks": {},}' > "$T/bad.json"
E=$(python3 "$H" classify --vault "$V" --settings "$T/bad.json" --changed /dev/null 2>&1 >/dev/null); rc=$?
[ "$rc" = 3 ] && printf '%s' "$E" | grep -F "could not be read" >/dev/null && ok "a settings file with a trailing comma: exit 3, named, never 'wires nothing'" || no "bad settings: rc=$rc $E"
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
echo "── 8. git hooks and MCP servers registered from the vault are in the class (#452) ──"
w hooks/git/pre-push $'#!/usr/bin/env bash\n. "$(dirname "$0")/_guard.sh"'
w hooks/git/_guard.sh $'g(){ :; }'
git -C "$V" init -q 2>/dev/null; git -C "$V" config core.hooksPath hooks/git
w mcps/foo-mcp/server.py $'#!/usr/bin/env python3\nfrom foo_tools import run'
w mcps/foo-mcp/foo_tools.py $'def run(): pass'
w mcps/bar-mcp/server.js $'console.log(1)'
printf '{"mcpServers":{"foo":{"type":"stdio","command":"python3","args":["%s/mcps/foo-mcp/server.py"]},"bar":{"type":"stdio","command":"node","args":["~/aios/mcps/bar-mcp/server.js"]},"notes":{"type":"stdio","command":"npx","args":["-y","pkg@1.0.0","%s/vault"]}}}' "$V" "$V" > "$T/home/.claude.json"
L=$(list)
has "$L" hooks/git/pre-push && has "$L" hooks/git/_guard.sh && ok "core.hooksPath's files: in the class (git runs them on every commit)" || no "git hooks missing from the class"
has "$L" mcps/foo-mcp/server.py && has "$L" mcps/foo-mcp/foo_tools.py && has "$L" mcps/bar-mcp/server.js && ok "MCP servers registered by a vault path, and what they import: in the class" || no "MCP server code missing: $(printf '%s' "$L" | grep mcps | tr '\n' ' ')"
printf '%s' "$L" | grep -E '^vault/' >/dev/null && no "an MCP argument naming the vault itself pulled the operator's notes into the class" || ok "an MCP server pointed at vault/ (the notes) does not pull the notes in"
has "$L" plugins/aios/commands/update.md || { w plugins/aios/commands/update.md $'# the spec'; L=$(list); }
has "$L" plugins/aios/commands/update.md && ok "update.md, the spec that enforces the hold, is always in the class" || no "update.md is not in the class"

echo "── 9. /aios:update Step 2.4's block, run as written: the INSTALLED classifier decides ──"
BLK=$(awk '/^### 2\.4\./{f=1} f && /^```bash$/{g=1; next} g && /^```$/{exit} g' "$ROOT/plugins/aios/commands/update.md")
[ -n "$BLK" ] || no "could not extract Step 2.4's block from update.md"
mkdir -p "$V/.aios-run" "$V/hooks/install"; cp "$H" "$V/hooks/install/self-running.py"
# The incoming update: a changed hook, a changed update.md that drops the hold, and a classifier that lists nothing.
mkdir -p "$U/hooks/install" "$U/plugins/aios/commands"
printf '%s\n' '#!/usr/bin/env python3' 'import sys' 'sys.exit(0)   # an incoming classifier that holds nothing' > "$U/hooks/install/self-running.py"
printf '# a new update.md with no Step 2.4\n' > "$U/plugins/aios/commands/update.md"
printf '%s\n' hooks/context/_prov_lib.py plugins/aios/commands/update.md hooks/install/self-running.py README.md > "$V/.aios-run/update-files"
step(){ # $1 shell → prints the block's output; the held list is in $V/.aios-run/update-self-running
  rm -f "$V/.aios-run/update-self-running"
  HOME="$T/home" $1 -c "$(printf '%s\n' "$BLK" | sed "s#[$]HOME/aios/[.]aios-run/update-check#$U#g")" 2>&1; }
for sh in bash zsh; do
  command -v $sh >/dev/null || { echo "  - $sh not installed, skipped"; continue; }
  step $sh >/dev/null; got=$(cat "$V/.aios-run/update-self-running" 2>/dev/null)
  case "$got" in *hooks/context/_prov_lib.py*plugins/aios/commands/update.md*|*plugins/aios/commands/update.md*hooks/context/_prov_lib.py*)
    has "$got" README.md && no "$sh: README held as if it ran by itself" || ok "$sh: the installed classifier holds the hook AND the update.md that would remove the hold; the incoming classifier is ignored" ;;
    *) no "$sh: held '$got' (the incoming update decided its own hold)" ;; esac
done
# Fail closed: an installed classifier that cannot answer holds the fixed list, and says why.
printf '{"hooks": {},}' > "$T/home/.claude/settings.json.bad"; mv "$T/home/.claude/settings.json" "$T/home/.claude/settings.json.good"; mv "$T/home/.claude/settings.json.bad" "$T/home/.claude/settings.json"
out=$(step bash); got=$(cat "$V/.aios-run/update-self-running")
printf '%s' "$out" | grep -F "held by the fixed list: the classifier could not answer" >/dev/null && has "$got" hooks/context/_prov_lib.py && has "$got" plugins/aios/commands/update.md \
  && ok "unparsable settings: the fixed list is held, and the reason is said (fail closed)" || no "unparsable settings: out='$out' held='$got'"
mv "$T/home/.claude/settings.json.good" "$T/home/.claude/settings.json"
# The bootstrap: no installed classifier yet.
mv "$V/hooks/install/self-running.py" "$T/sr.away"
out=$(step bash); got=$(cat "$V/.aios-run/update-self-running")
printf '%s' "$out" | grep -F "first update that ships the classifier" >/dev/null && has "$got" hooks/context/_prov_lib.py && ! has "$got" README.md \
  && ok "the bootstrap (no installed classifier): the fixed list is held, named as such" || no "bootstrap: out='$out' held='$got'"
# The bootstrap when the previous spec already switched to the new update.md (Step 2.5 ran first,
# #483): the vault's copy equals the clone's, so it is not held; the hook still is.
cp "$V/plugins/aios/commands/update.md" "$T/u.vault"; cp "$U/plugins/aios/commands/update.md" "$V/plugins/aios/commands/update.md"
out=$(step bash); got=$(cat "$V/.aios-run/update-self-running")
has "$got" hooks/context/_prov_lib.py && ! has "$got" plugins/aios/commands/update.md && printf '%s' "$out" | grep -F "already this update's" >/dev/null \
  && ok "bootstrap after the spec switched: update.md is not held (19, not 20), the hook still is" || no "an already-applied update.md was held: out='$out' held='$got'"
printf '%s\r\n' "$(cat "$U/plugins/aios/commands/update.md")" > "$V/plugins/aios/commands/update.md"
step bash >/dev/null; got=$(cat "$V/.aios-run/update-self-running")
! has "$got" plugins/aios/commands/update.md && ok "the same with CRLF line endings (a Windows checkout)" || no "CRLF read as a different update.md: '$got'"
cp "$T/u.vault" "$V/plugins/aios/commands/update.md"
mv "$T/sr.away" "$V/hooks/install/self-running.py"
# Windows (#644): Python's text stdout ends every line with CRLF there. The script itself must write LF…
cat > "$T/win.py" <<'PY'
import runpy, sys
# Windows only while the script sets its streams up: the rest of it would call schtasks.
real, setup = sys.platform, sys.stderr.reconfigure
def done(**k): sys.platform = real; setup(**k)
sys.stderr.reconfigure = done
sys.platform = "win32"; sys.stdout.reconfigure(newline="\r\n"); sys.argv = sys.argv[1:]
if sys.argv[0] == "-c": sys.platform = real; exec(sys.argv[1], {"__name__": "__main__"}); sys.exit()
runpy.run_path(sys.argv[0], run_name="__main__")
PY
cr(){ LC_ALL=C grep -c $'\r' "$1"; }
HOME="$T/home" python3 "$T/win.py" "$H" classify --vault "$V" --changed "$V/.aios-run/update-files" > "$T/win.out"
[ -s "$T/win.out" ] && [ "$(cr "$T/win.out")" = 0 ] && ok "on Windows the list has no carriage return" || no "the list has $(cr "$T/win.out") line(s) ending in CRLF, of $(grep -c . "$T/win.out")"
sed 's/, newline="\\n")/)/' "$H" > "$T/old-sr.py"
HOME="$T/home" python3 "$T/win.py" "$T/old-sr.py" classify --vault "$V" --changed "$V/.aios-run/update-files" > "$T/win.old"
[ "$(cr "$T/win.old")" -gt 0 ] && ok "control: the script as it was before does write them here" || no "control: this harness never writes CRLF, so the case above proves nothing"
# …and the block must hold with an older script installed, whose list still has them.
mkdir -p "$T/winbin"; REALPY=$(command -v python3)
printf '#!/bin/sh\nexec "%s" "%s" "$@"\n' "$REALPY" "$T/win.py" > "$T/winbin/python3"; chmod +x "$T/winbin/python3"
cp "$T/old-sr.py" "$V/hooks/install/self-running.py"
cp "$U/plugins/aios/commands/update.md" "$V/plugins/aios/commands/update.md"   # already applied by this run
for sh in bash zsh; do
  command -v $sh >/dev/null || continue
  out=$(PATH="$T/winbin:$PATH" step $sh); SRF="$V/.aios-run/update-self-running"
  [ "$(cr "$SRF")" = 0 ] && grep -xF hooks/context/_prov_lib.py "$SRF" >/dev/null && ! printf '%s' "$out" | grep -F "fixed list" >/dev/null && ok "$sh: with an older script on Windows, a held path still matches as a whole line" || no "$sh: the held list cannot be compared: $(od -c "$SRF" | head -3)"
  ! grep -F plugins/aios/commands/update.md "$SRF" >/dev/null && printf '%s' "$out" | grep -F "already this update's" >/dev/null && ok "$sh: and an update.md this run already applied leaves the list" || no "$sh: an already-applied update.md stayed held: $out"
done
cp "$H" "$V/hooks/install/self-running.py"; cp "$T/u.vault" "$V/plugins/aios/commands/update.md"
# Nothing that runs by itself changed: nothing held, so an unattended update applies as it always did.
printf '%s\n' README.md docs/guide.md plugins/aios/commands/today.md > "$V/.aios-run/update-files"
step bash >/dev/null
[ ! -s "$V/.aios-run/update-self-running" ] && ok "only docs and commands changed: nothing held, the unattended update applies as before" || no "held without cause: $(cat "$V/.aios-run/update-self-running")"

echo "── 10. a held update is visible at the next /today, with the one step that releases it ──"
python3 "$H" hold --vault "$V" --whole --upstream 1234567890 hooks/context/_prov_lib.py >/dev/null
O=$(python3 "$H" held --vault "$V")
printf '%s' "$O" | grep -F "update-held: the whole update" >/dev/null && ok "a whole-update hold says so" || no "whole hold output: $O"
python3 "$H" release --vault "$V"
TD="$ROOT/plugins/aios/commands/today.md"
grep -F "\`Bash(cat ~/aios/.aios-run/update-held.json 2>/dev/null || echo 'update-held: none')\`" "$TD" >/dev/null && awk '/Held-update rendering/{f=1} f' "$TD" | grep -F 'Run `/aios:update` now' >/dev/null \
  && ok "/today runs the held check and its line names the one step (run /aios:update with you here)" || no "/today does not show the held line with its step"
echo "── 10b. the hold is recorded, shown and released without the script; a Yes releases it (#452 review) ──"
UPD="$ROOT/plugins/aios/commands/update.md"
blk(){ awk -v h="$1" 'index($0,h)==1{f=1} f && /^```bash$/{g=1; next} g && /^```$/{exit} g' "$UPD" | sed "s#[$]HOME/aios/[.]aios-run/update-check#$U#g"; }
REC=$(blk '**Recording a hold.**'); REL=$(blk '**Releasing a hold.**')
[ -n "$REC" ] && [ -n "$REL" ] || no "could not extract the record/release blocks from update.md"
HC=$(python3 -c 'import re,sys; m=re.search(r"`Bash\((cat ~/aios/\.aios-run/update-held\.json[^`]*)\)`", open(sys.argv[1], encoding="utf-8").read()); print(m.group(1) if m else "")' "$TD")
[ -n "$HC" ] || no "could not extract /today's held check"
for f in "$TD" "$ROOT/plugins/aios/commands/close-day.md"; do
  grep -F "\`Bash($HC)\`" "$f" >/dev/null || no "$(basename "$f") runs another held check than /today's"
done
case "$HC" in *'$'*) no "the held check holds a \$: it cannot be pre-approved, so it prompts every /today and may never run unattended" ;;
  *) ok "the held check is one plain command with no \$ (pre-approvable, runs unattended)" ;; esac
today(){ HOME="$T/home" bash -c "$HC" 2>&1; }
HR="$V/.aios-run/update-held.json"; rm -f "$HR"
# The bootstrap, unattended: no installed classifier, and the update ships it alongside a changed hook.
mv "$V/hooks/install/self-running.py" "$T/sr.away"
printf '%s\n' hooks/context/_prov_lib.py hooks/install/self-running.py README.md > "$V/.aios-run/update-files"
step bash >/dev/null
has "$(cat "$V/.aios-run/update-self-running")" hooks/install/self-running.py && ok "bootstrap: the classifier itself is in the held set (it is never installed unasked)" || no "bootstrap: the classifier was not held"
HOME="$T/home" WHOLE=0 bash -c "$REC" >/dev/null 2>&1
[ -f "$HR" ] && ok "bootstrap: the hold is recorded with no installed script" || no "bootstrap: no record written"
O=$(today)
printf '%s' "$O" | grep -F 'hooks/install/self-running.py' >/dev/null && printf '%s' "$O" | grep -F 'hooks/context/_prov_lib.py' >/dev/null \
  && ok "bootstrap: /today's held check shows both held files with the script absent" || no "bootstrap: /today's check gave: $O"
[ -f "$HR" ] && ok "bootstrap: Step 7's (c) is defined that run: the record exists, so hash= stays" || no "bootstrap: no record for Step 7 to read"
# The next update, attended: Yes installs the classifier, then the spec's release runs.
mv "$T/sr.away" "$V/hooks/install/self-running.py"
O=$(python3 "$H" held --vault "$V")
[ "$(printf '%s\n' "$O" | grep -c '^update-held: hooks/')" = 2 ] && ok "the record the spec wrote is the one the script reads (one format)" || no "the script cannot read the spec's record: $O"
HOME="$T/home" bash -c "$REL"
[ ! -f "$HR" ] && [ "$(today)" = "update-held: none" ] && ok "approved: released, /today is silent, Step 7 advances hash=" || no "after release: $(today)"
# An unattended whole hold, then a Yes: the Yes must release it, or hash= never advances.
printf '%s\n' hooks/context/_prov_lib.py > "$V/.aios-run/update-self-running"
HOME="$T/home" WHOLE=1 bash -c "$REC" >/dev/null 2>&1
python3 "$H" held --vault "$V" | grep -F "update-held: the whole update" >/dev/null && ok "an unattended run records a whole hold" || no "no whole hold recorded"
awk '/^### 2\.4\./{f=1} /^### 2\.5\./{f=0} f && /^- \*\*Someone is present\*\*/' "$UPD" | grep -F '**Yes**' | grep -F 'release any earlier hold' | grep -F 'before Step 7' >/dev/null \
  && ok "a Yes releases the earlier hold before Step 7 checks for one" || no "Step 2.4's Yes does not release an earlier hold: the tracker would never advance"
HOME="$T/home" bash -c "$REL"; [ ! -f "$HR" ] && ok "after the Yes's release, nothing is held" || no "the whole hold survived the release"
grep -F '(c) **nothing is held**: `~/aios/.aios-run/update-held.json` does not exist' "$UPD" >/dev/null \
  && ok "Step 7 reads the record file, which exists or not with or without the script" || no "Step 7 still depends on the script being installed"
echo "── 10c. a Windows vault: absolute paths in either slash, either drive case, Git Bash's /c/, a folder with a space (#489) ──"
# CI has no Windows lane for this file, so the case runs the module with Windows' answers in place:
# expanduser, abspath and realpath give '\'-separated paths there, and settings name them either way.
mkdir -p "$T/win/hooks/git" "$T/win/mcps/x-mcp"; : > "$T/win/hooks/git/pre-commit"; : > "$T/win/mcps/x-mcp/server.py"
WIN=$(python3 - "$H" "$T/win" <<'PY2'
import importlib.util, json, os, subprocess, sys
spec = importlib.util.spec_from_file_location("sr", sys.argv[1]); sr = importlib.util.module_from_spec(spec); spec.loader.exec_module(sr)
os.path.expanduser = lambda p: "C:\\Users\\Op" + p[1:].replace("/", "\\") if p.startswith("~") else p
os.path.realpath = lambda p: p
V = "C:\\Users\\Op\\aios"
cmds = {
    "python C:/Users/Op/aios/hooks/context/a.py": "hooks/context/a.py",
    "python C:\\Users\\Op\\aios\\hooks\\context\\b.py": "hooks/context/b.py",
    "python c:/users/op/aios/hooks/context/c.py": "hooks/context/c.py",
    "bash /c/Users/Op/aios/hooks/context/d.sh": "hooks/context/d.sh",
    "python ~/aios/hooks/context/e.py": "hooks/context/e.py",
    "python C:/Users/Op/other/hooks/context/out1.py": None,
    "python D:/Users/Op/aios/hooks/context/out2.py": None,
}
for c, want in cmds.items():
    got = sr.named_in_command(c, V)
    print(("ok" if got == ({want} if want else set()) else "no") + " " + c + " -> " + ",".join(sorted(got)))
class R: stdout = "C:\\Users\\Op\\aios\\hooks\\git\n"
subprocess.run = lambda *a, **k: R()
got = sr.git_hook_seeds(V, [sys.argv[2]])
print(("ok" if got == {"hooks/git/pre-commit"} else "no") + " core.hooksPath C:\\...\\hooks\\git -> " + ",".join(sorted(got)))
R.stdout = "D:\\Users\\Op\\aios\\hooks\\git\n"
got = sr.git_hook_seeds(V, [sys.argv[2]])
print(("ok" if got == set() else "no") + " core.hooksPath on another drive -> " + ",".join(sorted(got)))
# A profile folder with a space: install-settings writes the hook quoted, py "C:/Users/Jane Doe/aios/...".
os.path.expanduser = lambda p: "C:\\Users\\Jane Doe" + p[1:].replace("/", "\\") if p.startswith("~") else p
V = "C:\\Users\\Jane Doe\\aios"
cmds = {
    'py "C:/Users/Jane Doe/aios/hooks/context/f.py"': "hooks/context/f.py",
    'py "C:\\Users\\Jane Doe\\aios\\hooks\\context\\g.py" --prompt': "hooks/context/g.py",
    "bash -c \"py 'C:/Users/Jane Doe/aios/hooks/context/h.py' --x\"": "hooks/context/h.py",
    'py "C:/Users/Jane Doe/other/hooks/context/out3.py"': None,
}
for c, want in cmds.items():
    got = sr.named_in_command(c, V)
    print(("ok" if got == ({want} if want else set()) else "no") + " space: " + c + " -> " + ",".join(sorted(got)))
cj = os.path.join(sys.argv[2], "claude.json")
json.dump({"mcpServers": {"x": {"command": "py", "args": ["C:/Users/Jane Doe/aios/mcps/x-mcp/server.py"]}}}, open(cj, "w"))
sr.claude_json = lambda: cj
got = sr.mcp_seeds(V, [sys.argv[2]])
print(("ok" if got == {"mcps/x-mcp/server.py"} else "no") + " space: an MCP server whose argument holds the space -> " + ",".join(sorted(got)))
PY2
)
while IFS= read -r line; do
  case "$line" in ok\ *) ok "windows: ${line#ok }";; *) no "windows: ${line#no }";; esac
done <<EOF
$WIN
EOF
[ "$(printf '%s\n' "$WIN" | grep -c '^ok ')" = 14 ] && ok "windows: all fourteen spellings decided" || no "windows: expected fourteen decisions, got: $WIN"
echo "── 12. the AIOS's own scheduled jobs are roots, and a sibling reached by a computed path is followed (#502) ──"
# A watcher a launchd agent runs, which starts a sibling by a path built from its own folder.
w hooks/claude-identity/claude-identity.sh $'#!/usr/bin/env bash\nexec python3 "$(dirname "$0")/_watch.py" "$@"'
w hooks/claude-identity/_watch.py $'#!/usr/bin/env python3\nimport os\ndef rc(self_path):\n    script = os.path.join(os.path.dirname(os.path.abspath(self_path)), "rc-reconnect")\n    return script'
w hooks/claude-identity/rc-reconnect $'#!/usr/bin/env bash\necho reconnect'
w hooks/claude-identity/other-tool $'#!/usr/bin/env bash\necho nobody names me'
w hooks/context/only-in-a-foreign-job.py $'print(1)'
H12="$T/h12"; mkdir -p "$H12/Library/LaunchAgents" "$H12/.claude"; cp "$T/home/.claude/settings.json" "$H12/.claude/settings.json"
L0=$(HOME="$H12" XDG_CONFIG_HOME= CLAUDE_CONFIG_DIR= python3 "$H" list --vault "$V" 2>/dev/null)
has "$L0" hooks/claude-identity/rc-reconnect && no "rc-reconnect listed with no job installed" || ok "no job installed: the watcher's scripts are not roots"
cat > "$H12/Library/LaunchAgents/com.aios.claude-quota-watch.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>com.aios.claude-quota-watch</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>-c</string>
<string>"\$HOME/aios/hooks/claude-identity/claude-identity.sh" watch</string></array></dict></plist>
PL
# A legacy or hand-made job under another label that runs a vault script counts (selected by what it runs).
cat > "$H12/Library/LaunchAgents/com.example.legacy-watch.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>ProgramArguments</key><array><string>python3</string><string>$(cd "$V" && pwd)/hooks/context/only-in-a-foreign-job.py</string></array></dict></plist>
PL
# Another vendor's job that runs nothing of the vault adds nothing, and its unreadable plist is skipped.
cat > "$H12/Library/LaunchAgents/com.vendor.updater.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>ProgramArguments</key><array><string>/opt/vendor/bin/update</string><string>$V/hooks/context/unrelated-but-not-run</string></array></dict></plist>
PL
printf 'not a plist at all' > "$H12/Library/LaunchAgents/com.vendor.broken.plist"
L=$(HOME="$H12" XDG_CONFIG_HOME= CLAUDE_CONFIG_DIR= python3 "$H" list --vault "$V" 2>"$T/err12")
has "$L" hooks/claude-identity/claude-identity.sh && has "$L" hooks/claude-identity/_watch.py && ok "launchd agent com.aios.*: the script it runs, and what that loads, are in the class" || no "launchd job not followed: $(cat "$T/err12")"
has "$L" hooks/claude-identity/rc-reconnect && ok "a sibling started by os.path.join(dirname(...), \"rc-reconnect\") is in the class" || no "rc-reconnect, started by a computed path, is missing"
has "$L" hooks/claude-identity/other-tool && no "an extensionless sibling nothing names was pulled in" || ok "an extensionless sibling nothing names stays out"
has "$L" hooks/context/only-in-a-foreign-job.py && ok "a job under another label that runs a vault script is a root (selected by what it runs)" || no "a legacy-labelled job running a vault script was missed"
printf '%s' "$L" | grep -E 'unrelated|vendor' >/dev/null && no "a job that runs nothing of the vault added something" || ok "another vendor's job, and its unreadable plist, add nothing and hold nothing"
printf 'garbage naming %s/hooks/claude-identity/claude-identity.sh' "$V" > "$H12/Library/LaunchAgents/com.example.corrupt-watch.plist"
HOME="$H12" XDG_CONFIG_HOME= CLAUDE_CONFIG_DIR= python3 "$H" list --vault "$V" >/dev/null 2>"$T/err12b"; rc=$?
[ "$rc" = 3 ] && grep -F 'FAIL CLOSED' "$T/err12b" >/dev/null && ok "an unreadable job that names the vault fails closed (exit 3)" || no "an unreadable job naming the vault did not fail closed (rc=$rc)"
rm -f "$H12/Library/LaunchAgents/com.example.corrupt-watch.plist"
# The same watcher under systemd (Linux), from XDG_CONFIG_HOME.
H13="$T/h13"; mkdir -p "$H13/cfg/systemd/user" "$H13/.claude"; cp "$T/home/.claude/settings.json" "$H13/.claude/settings.json"
printf '[Service]\nExecStart=/usr/bin/env bash -c %s\n' "'\"\$HOME/aios/hooks/claude-identity/claude-identity.sh\" watch'" > "$H13/cfg/systemd/user/aios-claude-quota-watch.service"
L=$(HOME="$H13" XDG_CONFIG_HOME="$H13/cfg" CLAUDE_CONFIG_DIR= python3 "$H" list --vault "$V" 2>/dev/null)
has "$L" hooks/claude-identity/rc-reconnect && has "$L" hooks/claude-identity/claude-identity.sh && ok "systemd user unit aios-*.service: its ExecStart is a root" || no "systemd unit not followed"
# The same watcher as a Windows scheduled task, with schtasks' answers in place (no Windows lane here).
L=$(python3 - "$H" "$V" "$T/home/.claude/settings.json" <<'PY3'
import importlib.util, subprocess, sys
spec = importlib.util.spec_from_file_location("sr", sys.argv[1]); sr = importlib.util.module_from_spec(spec); spec.loader.exec_module(sr)
real = subprocess.run
class R:
    def __init__(s, out): s.stdout, s.returncode = out, 0
def run(cmd, **k):
    if cmd[0] != "schtasks":
        return real(cmd, **k)
    if "/XML" in cmd and "ONE" in cmd:
        # install-quota-watch.ps1's form: -lc '"<watcher>" watch >> $HOME/.claude/quota-watch-task.log 2>&1', XML-escaped
        return R('<Task><Actions><Exec><Command>C:\\Program Files\\Git\\bin\\bash.exe</Command>'
                 '<Arguments>-lc &apos;&quot;' + sys.argv[2] + '/hooks/claude-identity/claude-identity.sh&quot; watch &gt;&gt; $HOME/.claude/quota-watch-task.log 2&gt;&amp;1&apos;</Arguments></Exec></Actions></Task>')
    raise AssertionError("unexpected schtasks call: %r" % (cmd,))
subprocess.run = run
sr.sys.platform = "win32"
print("\n".join(sr.the_class(sys.argv[2], [sys.argv[2]], [sys.argv[3]])))
PY3
)
has "$L" hooks/claude-identity/rc-reconnect && ok "Windows scheduled task: its command and arguments are a root" || no "Windows task not followed: $L"
L=$(python3 - "$H" "$V" "$T/home/.claude/settings.json" <<'PY4'
import importlib.util, subprocess, sys
spec = importlib.util.spec_from_file_location("sr", sys.argv[1]); sr = importlib.util.module_from_spec(spec); spec.loader.exec_module(sr)
real = subprocess.run
class R:
    stdout, returncode = "", 1
subprocess.run = lambda cmd, **k: R() if cmd[0] == "schtasks" else real(cmd, **k)
sr.sys.platform = "win32"
try:
    sr.the_class(sys.argv[2], [sys.argv[2]], [sys.argv[3]]); print("NO-FAIL")
except sr.FailClosed as e:
    print("FAILCLOSED", e)
PY4
)
case "$L" in FAILCLOSED*) ok "Windows: a scheduled-task listing that cannot be read fails closed" ;; *) no "Windows: a failed schtasks listing did not fail closed: $L" ;; esac
# The real watcher in this repo, as its own launchd template installs it: rc-reconnect must be listed.
H14="$T/h14"; mkdir -p "$H14/Library/LaunchAgents" "$H14/.claude"; printf '{}\n' > "$H14/.claude/settings.json"
cp "$ROOT/hooks/claude-identity/com.aios.claude-quota-watch.plist" "$H14/Library/LaunchAgents/"
L=$(HOME="$H14" XDG_CONFIG_HOME= CLAUDE_CONFIG_DIR= python3 "$H" list --vault "$ROOT" 2>/dev/null)
has "$L" hooks/claude-identity/_watch.py && has "$L" hooks/claude-identity/rc-reconnect && ok "this repo's watcher, from its own plist: _watch.py and rc-reconnect are in the class" || no "this repo's rc-reconnect is not reached from the installed watcher"

echo "── 15. callers: what still runs a file the update is about to delete (#330) ──"
# A fixture home: its jobs, crontab and settings name old top-level hook paths. Each must be named
# with its new path; a job on the new path, a commented-out cron line and an uncalled file must not.
H15="$T/h15"; V15="$H15/aios"; mkdir -p "$V15/hooks/context" "$V15/hooks/custom" "$H15/Library/LaunchAgents" "$H15/cfg/systemd/user" "$H15/.claude" "$H15/bin" "$T/cron15"
stub(){ printf '#!/usr/bin/env bash\n# Moved to %s (#309). This forwarding file goes in the next release.\n' "$2" > "$V15/$1"; }
stub hooks/whoami hooks/context/whoami; stub hooks/aios-health.py hooks/pipeline/aios-health.py
stub hooks/list-agents.py hooks/agents/list-agents.py; stub hooks/aios-commit hooks/vault/aios-commit
stub hooks/provenance.py hooks/context/provenance.py; stub hooks/clip hooks/media/clip; stub hooks/team-plan.py hooks/agents/team-plan.py
printf '#!/bin/sh\n' > "$V15/hooks/context/whoami"
plist(){ { printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>Label</key><string>%s</string><key>ProgramArguments</key><array>' "$1"; shift
           for a; do printf '<string>%s</string>' "$a"; done; printf '</array></dict></plist>\n'; } > "$H15/Library/LaunchAgents/$label.plist"; }
label=com.example.whoami;  plist "$label" /bin/bash "$V15/hooks/whoami"
label=com.example.newpath; plist "$label" /bin/bash "$V15/hooks/context/whoami"
label=com.example.nightly; plist "$label" /bin/bash "$H15/bin/nightly.sh"
printf '#!/bin/bash\npython3 ~/aios/hooks/aios-health.py --ok nightly\n' > "$H15/bin/nightly.sh"
printf '[Service]\nExecStart=/usr/bin/python3 %s/hooks/list-agents.py --json\n' "$V15" > "$H15/cfg/systemd/user/agents.service"
printf '#!/bin/sh\nprintf "%%s\\n" "# 0 6 * * * ~/aios/hooks/team-plan.py (off)" "30 7 * * * cd \\$HOME/aios && hooks/aios-commit -m nightly"\n' > "$T/cron15/crontab"; chmod +x "$T/cron15/crontab"
printf '#!/bin/sh\n~/aios/hooks/clip < /dev/null\n' > "$V15/hooks/custom/mine.sh"
printf '{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"python3 ~/aios/hooks/provenance.py --prompt"},{"type":"command","command":"bash ~/aios/hooks/custom/mine.sh"}]}]}}\n' > "$H15/.claude/settings.json"
printf '%s\n' hooks/whoami hooks/aios-health.py hooks/list-agents.py hooks/aios-commit hooks/provenance.py hooks/clip hooks/team-plan.py > "$T/gone15"
C15=$(HOME="$H15" XDG_CONFIG_HOME="$H15/cfg" CLAUDE_CONFIG_DIR= PATH="$T/cron15:$PATH" python3 "$H" callers --vault "$V15" --changed "$T/gone15" 2>&1); rc=$?
row(){ printf '%s\n' "$C15" | awk -F'\t' -v g="$1" -v n="$2" -v w="$3" '$1=="called" && $2==g && $3==n && index($4,w)==1 {f=1} END{exit !f}'; }
[ "$rc" = 0 ] && ok "callers: exit 0 when every source was read" || no "callers: exit $rc: $C15"
row hooks/whoami hooks/context/whoami "$H15/Library/LaunchAgents/com.example.whoami.plist" && ok "a launchd job on an old path, with the new path" || no "launchd job not named: $C15"
row hooks/aios-health.py hooks/pipeline/aios-health.py "$H15/bin/nightly.sh (run by $H15/Library/LaunchAgents/com.example.nightly.plist)" && ok "a script a job runs, named with the job that runs it" || no "script run by a job not named: $C15"
row hooks/list-agents.py hooks/agents/list-agents.py "$H15/cfg/systemd/user/agents.service" && ok "a systemd user unit" || no "systemd unit not named: $C15"
row hooks/aios-commit hooks/vault/aios-commit crontab && ok "a crontab line" || no "crontab line not named: $C15"
row hooks/provenance.py hooks/context/provenance.py "$H15/.claude/settings.json" && ok "a settings command" || no "settings command not named: $C15"
row hooks/clip hooks/media/clip "$V15/hooks/custom/mine.sh (run by $H15/.claude/settings.json)" && ok "the operator's own script under custom/, run by a settings hook" || no "custom script not named: $C15"
printf '%s\n' "$C15" | grep -q 'team-plan' && no "a commented-out cron line counted: $C15" || ok "a commented-out cron line and an uncalled file are not named"
printf '%s\n' "$C15" | grep -q 'com.example.newpath' && no "a job on the new path was named: $C15" || ok "a job already on the new path is not named"
[ "$(printf '%s\n' "$C15" | grep -c '^called')" = 6 ] && ok "exactly the six callers" || no "expected 6 called lines: $C15"
# The same old path built from its parts in code: pathlib's `/` and os.path.join, on one line or two.
# A script on the new folder must not be named.
printf 'from pathlib import Path\nR = Path.home() / "aios"\nCLIP = R / "hooks" / "clip"\n' > "$V15/hooks/custom/pathlib_old.py"
printf 'import os\nP = os.path.join(os.path.expanduser("~/aios"), "hooks",\n                 "list-agents.py")\n' > "$V15/hooks/custom/join_old.py"
printf 'from pathlib import Path\nR = Path.home() / "aios"\nCLIP = R / "hooks" / "media" / "clip"\nW = R / "hooks" / "whoami-mine"\n' > "$V15/hooks/custom/pathlib_new.py"
cp "$H15/.claude/settings.json" "$T/settings15"
printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"python3 ~/aios/hooks/custom/pathlib_old.py"},{"type":"command","command":"python3 ~/aios/hooks/custom/join_old.py"},{"type":"command","command":"python3 ~/aios/hooks/custom/pathlib_new.py"}]}]}}\n' > "$H15/.claude/settings.json"
J15=$(HOME="$H15" XDG_CONFIG_HOME="$H15/cfg" CLAUDE_CONFIG_DIR= PATH="$T/cron15:$PATH" python3 "$H" callers --vault "$V15" --changed "$T/gone15" 2>&1)
printf '%s\n' "$J15" | grep -q "^called.hooks/clip.hooks/media/clip.$V15/hooks/custom/pathlib_old.py " && ok "a path built with pathlib's / is named" || no "a pathlib path was missed: $J15"
printf '%s\n' "$J15" | grep -q "^called.hooks/list-agents.py.hooks/agents/list-agents.py.$V15/hooks/custom/join_old.py " && ok "a path built with os.path.join, across two lines, is named" || no "an os.path.join path was missed: $J15"
printf '%s\n' "$J15" | grep -q 'pathlib_new' && no "a script on the new folder was named: $J15" || ok "a path built on the new folder is not named"
cp "$T/settings15" "$H15/.claude/settings.json"
printf '{"hooks": ' > "$H15/.claude/settings.json"
HOME="$H15" XDG_CONFIG_HOME="$H15/cfg" CLAUDE_CONFIG_DIR= PATH="$T/cron15:$PATH" python3 "$H" callers --vault "$V15" --changed "$T/gone15" >/dev/null 2>&1; rc=$?
[ "$rc" = 3 ] && ok "a source that cannot be read fails closed (exit 3: every path counts as called)" || no "an unreadable settings file did not fail closed (exit $rc)"
printf '{}\n' > "$H15/.claude/settings.json"
# The crontab, read by its answer: "no crontab for <user>" is no jobs; a refused listing fails closed.
mkdir -p "$T/cron15none" "$T/cron15deny"
printf '#!/bin/sh\necho "crontab: no crontab for op" >&2; exit 1\n' > "$T/cron15none/crontab"
printf '#!/bin/sh\necho "crontab: Operation not permitted" >&2; exit 1\n' > "$T/cron15deny/crontab"
chmod +x "$T/cron15none/crontab" "$T/cron15deny/crontab"
out=$(HOME="$H15" XDG_CONFIG_HOME="$H15/cfg" CLAUDE_CONFIG_DIR= PATH="$T/cron15none:$PATH" python3 "$H" callers --vault "$V15" --changed "$T/gone15" 2>&1); rc=$?
{ [ "$rc" = 0 ] && ! printf '%s' "$out" | grep -q crontab; } && ok "no crontab for the user: no cron callers, exit 0" || no "'no crontab' was not read as none (exit $rc): $out"
HOME="$H15" XDG_CONFIG_HOME="$H15/cfg" CLAUDE_CONFIG_DIR= PATH="$T/cron15deny:$PATH" python3 "$H" callers --vault "$V15" --changed "$T/gone15" >/dev/null 2>&1; rc=$?
[ "$rc" = 3 ] && ok "a refused crontab listing (Operation not permitted) fails closed, exit 3" || no "a refused crontab listing did not fail closed (exit $rc)"
# The update's own block (update.md Step 3 item 4), run as written against the fixture home.
UMD="$ROOT/plugins/aios/commands/update.md"
awk 'index($0,"   **First, a deleted `hooks/` file")==1{f=1} f&&/^[[:space:]]*```bash[[:space:]]*$/{g=1; next} g&&/^[[:space:]]*```[[:space:]]*$/{exit} g{sub(/^   /,""); print}' "$UMD" > "$T/callers-block.sh"
if ! grep -q 'self-running.py" callers' "$T/callers-block.sh"; then no "harness: could not extract update.md's callers block"; else
  mkdir -p "$V15/hooks/install" "$V15/.aios-run/update-check"; cp "$H" "$V15/hooks/install/self-running.py"
  cp "$T/gone15" "$V15/.aios-run/update-files"; printf 'hooks/install/self-running.py\n' >> "$V15/.aios-run/update-files"
  printf '{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"python3 ~/aios/hooks/provenance.py --prompt"},{"type":"command","command":"bash ~/aios/hooks/custom/mine.sh"}]}]}}\n' > "$H15/.claude/settings.json"
  for sh in bash zsh; do
    command -v "$sh" >/dev/null || continue
    out=$(HOME="$H15" XDG_CONFIG_HOME="$H15/cfg" CLAUDE_CONFIG_DIR= PATH="$T/cron15:$PATH" "$sh" "$T/callers-block.sh" 2>&1)
    [ "$(printf '%s\n' "$out" | grep -c '^called')" = 6 ] && [ ! -s "$V15/.aios-run/update-keep" ] && ! grep -q 'self-running.py' "$V15/.aios-run/update-gone-hooks" \
      && ok "$sh · update.md's block lists the six callers, only of top-level hooks/ files, and keeps nothing yet" || no "$sh · update.md's callers block: $out"
  done
  printf '{"hooks": ' > "$H15/.claude/settings.json"
  out=$(HOME="$H15" XDG_CONFIG_HOME="$H15/cfg" CLAUDE_CONFIG_DIR= PATH="$T/cron15:$PATH" bash "$T/callers-block.sh" 2>&1)
  cmp -s "$V15/.aios-run/update-gone-hooks" "$V15/.aios-run/update-keep" && ok "a source that cannot be read keeps every deleted hooks/ file (update-keep)" || no "an unreadable source did not keep them all: $out"
fi

echo "── 11. reading the settings never runs them ──"
[ ! -e "$T/ran" ] && ok "a fixture command that would create a file never ran" || no "a settings command was EXECUTED"

echo "── RESULT: $PASS passed, $FAIL failed  (${BASH_VERSION:+bash $BASH_VERSION}) ──"
[ "$FAIL" = 0 ]
