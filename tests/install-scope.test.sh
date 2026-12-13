#!/usr/bin/env bash
# tests/install-scope.test.sh
#
# #358: what AIOS wires into Claude Code can stay inside the AIOS folder. Asserts:
#   1. SECURITY.md § What runs outside the AIOS folder names every hook install-settings.py can wire
#      (both platforms, the venture guard included), the status line and the skills, so a hook added
#      to the installer without a row fails here.
#   2. install-settings.py --scope project writes the AIOS folder's own .claude/settings.json, and
#      takes the AIOS hooks and status line out of the global file, keeping everything else there
#      (the operator's own hooks, a hook of theirs with an AIOS file name, retention), with a backup.
#   3. Without --scope, USER.md's "Where AIOS runs" line decides, so /aios:update keeps the choice.
#   4. skills/setup.sh --scope project links into the AIOS folder's .claude/skills and removes only
#      this framework's links from ~/.claude/skills; USER.md decides there too.
# Everything runs under a scratch HOME and a scratch framework root; nothing outside $T is touched.
set -u
SRC="$(cd "$(dirname "$0")/.." && pwd)"
PYBIN="${PYBIN:-python3}"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; [ -n "${2:-}" ] && echo "      $2"; FAIL=$((FAIL+1)); }
T="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
case "$T" in /*) ;; *) echo "temp folder is not absolute: $T" >&2; exit 1 ;; esac

echo "1. SECURITY.md lists everything the installer can wire"
$PYBIN - "$SRC" <<'PY' && ok "every wired script, the status line and the skills have a row" || no "SECURITY.md's table is missing a piece the installer wires"
import importlib.util, os, re, sys
src = sys.argv[1]
os.environ["AIOS_WIN_PYTHON"] = "python"
spec = importlib.util.spec_from_file_location("inst", os.path.join(src, "hooks/install/install-settings.py"))
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
text = open(os.path.join(src, "SECURITY.md"), encoding="utf-8").read()
sec = text.split("## What runs outside the AIOS folder", 1)[1].split("\n## ", 1)[0]
missing = []
for platform in ("posix", "windows"):
    rows, status = m.plan(platform, src, True)
    for _, _, _, cmd, _ in rows + [(None, None, None, status, None)]:
        name = re.findall(r"hooks/[a-z-]+/([\w.-]+\.(?:py|sh|ps1))", cmd.replace("\\", "/"))[-1]
        if "`%s" % name not in sec:
            missing.append(name)
if "skills" not in sec.lower():
    missing.append("skills")
if missing:
    print("missing rows:", sorted(set(missing)))
    sys.exit(1)
PY

echo "2. --scope project"
R="$T/root"; HM="$T/home"; G="$HM/.claude/settings.json"; P="$R/.claude/settings.json"
mkdir -p "$R/hooks" "$HM/.claude/hooks"
cp -R "$SRC/hooks/." "$R/hooks/"
ln -s "$R" "$HM/aios"
inst(){ HOME="$HM" CLAUDE_CONFIG_DIR= AIOS_ROOT="$R" $PYBIN "$R/hooks/install/install-settings.py" --platform posix "$@"; }
# The operator's own file: a hook of theirs, a hook of theirs that shares an AIOS file name, a model.
cat > "$G" <<'JSON'
{"model": "x", "hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "echo mine"}]}],
 "UserPromptSubmit": [{"hooks": [{"type": "command", "command": "python3 ~/.claude/my-hooks/provenance.py --prompt"}]}]}}
JSON
inst --apply >/dev/null
$PYBIN - "$G" <<'PY' && ok "a global install puts the AIOS hooks in the global file" || no "global install incomplete"
import json, sys
d = json.load(open(sys.argv[1])); c = json.dumps(d["hooks"])
assert "floor-at-start.py" in c and "inject-datetime.sh" in c and "statusLine" in d and d["cleanupPeriodDays"] == 3650
PY
[ ! -e "$P" ] && ok "and writes nothing in the AIOS folder" || no "a global install wrote $P"

cp "$G" "$T/before.json"
out=$(inst --scope project)
cmp -s "$G" "$T/before.json" && [ ! -e "$P" ] && ok "without --apply nothing is written" || no "the dry run wrote something"
case "$out" in *"(the AIOS folder only)"*"- remove A"*"- remove B"*"- remove D"*"- remove E"*) ok "the dry run says what moves out of the global file" ;; *) no "dry run summary incomplete" "$out" ;; esac
case "$out" in *"--apply --scope project"*) ok "and the command it suggests keeps --scope" ;; *) no "the suggested command drops --scope" "$out" ;; esac
out=$(inst --scope project --apply); rc=$?
[ "$rc" = 0 ] && ok "--scope project --apply exits 0" || no "exit $rc" "$out"
$PYBIN - "$P" "$G" <<'PY' && ok "the AIOS folder's file has every hook and the status line; the global file keeps only the operator's own" || no "files wrong" "$(cat "$P"; echo; cat "$G")"
import json, sys
p = json.load(open(sys.argv[1])); g = json.load(open(sys.argv[2]))
pc = json.dumps(p["hooks"])
for n in ("inject-datetime.sh", "provenance.py --prompt", "bus_log.py --hook", "provenance.py --tool",
          "floor-at-start.py", "model-switch-log.py", "suggest-agent-hint.py"):
    assert n in pc, n
assert "context-monitor.py" in p["statusLine"]["command"]
assert "cleanupPeriodDays" not in p                        # retention is machine-wide
gc = json.dumps(g)
assert "aios/hooks" not in gc and "statusLine" not in g, gc
assert "echo mine" in gc and "~/.claude/my-hooks/provenance.py" in gc, gc  # theirs, same file name included
assert g["model"] == "x" and g["cleanupPeriodDays"] == 3650
PY
ls "$G".bak-aios-* >/dev/null 2>&1 && ok "the global file was backed up before the change" || no "no backup of the global file"
cp "$P" "$T/p1.json"; cp "$G" "$T/g1.json"
out=$(inst --scope project --apply)
cmp -s "$P" "$T/p1.json" && cmp -s "$G" "$T/g1.json" && case "$out" in *"Nothing to change"*) ok "a second run changes nothing" ;; *) no "second run did something" "$out" ;; esac || no "a second run altered a file"

echo "3. USER.md decides when --scope is not given"
printf -- '- **Where AIOS runs:** everywhere — default\n' > "$R/USER.md"
out=$(inst); case "$out" in *"Claude Code settings: $HM/.claude/settings.json"*) ok "'everywhere' means the global file" ;; *) no "everywhere did not pick the global file" "$out" ;; esac
printf -- '- **Where AIOS runs:** `AIOS folder only` — mine\n' > "$R/USER.md"
out=$(inst); case "$out" in *"$R/.claude/settings.json  (the AIOS folder only)"*) ok "'AIOS folder only' means the AIOS folder's file" ;; *) no "folder only did not pick the project file" "$out" ;; esac
rm "$R/USER.md"
out=$(inst); case "$out" in *"Claude Code settings: $HM/.claude/settings.json"*) ok "no USER.md line keeps today's global default" ;; *) no "no line did not mean global" "$out" ;; esac

echo "4. skills/setup.sh --scope project"
SK="$T/sroot"; mkdir -p "$SK/skills/aios/alpha" "$SK/skills/aios/beta" "$T/elsewhere/gamma" "$T/sh/.claude/skills/plain"
cp "$SRC/skills/setup.sh" "$SK/skills/setup.sh"
printf -- '---\nname: alpha\n---\n' > "$SK/skills/aios/alpha/SKILL.md"
printf -- '---\nname: beta\n---\n' > "$SK/skills/aios/beta/SKILL.md"
ln -s "$SK/skills/aios/alpha" "$T/sh/.claude/skills/alpha"     # ours: moves
ln -s "$T/elsewhere/gamma" "$T/sh/.claude/skills/gamma"         # someone else's: stays
skills(){ HOME="$T/sh" CLAUDE_CONFIG_DIR= bash "$SK/skills/setup.sh" "$@" 2>&1; }
out=$(skills --scope project)
[ -L "$SK/.claude/skills/alpha" ] && [ -L "$SK/.claude/skills/beta" ] && ok "both skills are linked in the AIOS folder" || no "project links missing" "$out"
[ ! -e "$T/sh/.claude/skills/alpha" ] && [ ! -L "$T/sh/.claude/skills/alpha" ] && ok "this framework's global link is removed" || no "global link left" "$out"
[ -L "$T/sh/.claude/skills/gamma" ] && [ -d "$T/sh/.claude/skills/plain" ] && [ -d "$T/elsewhere/gamma" ] && ok "another link and a plain folder are left alone" || no "touched something not ours" "$out"
rm -rf "$SK/.claude"
printf -- '- **Where AIOS runs:** AIOS folder only\n' > "$SK/USER.md"
out=$(skills)
[ -L "$SK/.claude/skills/beta" ] && [ ! -e "$T/sh/.claude/skills/beta" ] && ok "USER.md's setting picks the AIOS folder without --scope" || no "USER.md was not read" "$out"
out=$(skills --scope nowhere); rc=$?
[ "$rc" = 2 ] && ok "an unknown scope is refused" || no "unknown scope exit $rc" "$out"

echo "── RESULT: $PASS passed, $FAIL failed ──"
[ "$FAIL" = 0 ]
