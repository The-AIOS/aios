#!/usr/bin/env bash
# applescript-args.test.sh — a session name reaches AppleScript as an argument, never as script text.
#
# The quota watcher's desktop notification (_watch.notify) and the respawn of a session in a new
# Terminal or IDE tab (_resume.respawn_in_terminal / respawn_in_ide) hand osascript a script plus
# values. Each value (the message, the session name, the shell line the new tab runs) must be
# passed after `--` and read with `item N of argv`, so a double quote, a backslash, `$(...)` or a
# backtick in a session name is shown or typed as written. The shell line quotes every value for
# the shell. osascript is never run here: subprocess.run is replaced, and on macOS each script is
# only compiled (osacompile), never executed.
# Usage: bash tests/applescript-args.test.sh [repo-root]. Written for bash 3.2.
set -u
export AIOS_QUOTA_NOTIFY=0   # no real banner; notify() is re-enabled below only where subprocess.run is replaced
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
D="$ROOT/hooks/claude-identity"
PYBIN=""
for _cand in python3 python "py -3"; do
  if $_cand -c 'import sys' >/dev/null 2>&1; then PYBIN="$_cand"; break; fi
done
[ -n "$PYBIN" ] || { echo "SKIP: no working Python found (tried python3, python, py -3)" >&2; exit 0; }
T=$(mktemp -d "${TMPDIR:-/tmp}/asargs.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
echo "applescript-args"

# Capture every osascript call into $T/calls.json, as {"site": ..., "cmd": [...]}.
env CLAUDE_CONFIG_DIR="$T/cfg" AIOS_RUN_DIR="$T/run" HOME="$T" \
  $PYBIN - "$D" "$T" <<'PYEOF'
import importlib.util, json, os, subprocess, sys
D, T = sys.argv[1], sys.argv[2]
sys.path.insert(0, D)
os.makedirs(os.path.join(T, "cfg"), exist_ok=True); os.makedirs(os.path.join(T, "run"), exist_ok=True)
NAME = 'say "hi" C:\\run $(touch x) `id` it\'s'
CWD = os.path.join(T, 'a "dir" with $HOME')
calls = []
class R:
    returncode, stdout, stderr = 0, "", ""
def fake_run(cmd, *a, **k):
    calls.append({"site": SITE, "cmd": list(cmd)})
    return R()
def load(fn):
    spec = importlib.util.spec_from_file_location(fn[:-3].lstrip("_"), os.path.join(D, fn))
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m
w = load("_watch.py"); r = load("_resume.py")
subprocess.run = fake_run
os.environ["AIOS_QUOTA_NOTIFY"] = "1"   # safe: every osascript call above is captured, none runs
real_platform = sys.platform
sys.platform = "darwin"
SITE = "notify"; w.notify(f"Session {NAME} lost Remote Control")
sys.platform = real_platform
SITE = "terminal"; r.respawn_in_terminal(NAME, CWD, "the prompt", "sid-1")
SITE = "ide"; r.respawn_in_ide("Visual Studio Code", NAME, CWD, "the prompt", "sid-1")
json.dump({"name": NAME, "cwd": CWD, "calls": calls}, open(os.path.join(T, "calls.json"), "w"))
PYEOF

check() {  # check <label> <python expression over d (the capture), NAME, CWD, calls, by(site)>
  if $PYBIN - "$T/calls.json" "$2" <<'PYEOF'
import json, shlex, sys
d = json.load(open(sys.argv[1])); NAME, CWD, calls = d["name"], d["cwd"], d["calls"]
by = lambda site: next(c["cmd"] for c in calls if c["site"] == site)
def script(cmd):  # the script text: every -e value, and nothing after "--"
    end = cmd.index("--") if "--" in cmd else len(cmd)
    return "\n".join(cmd[i + 1] for i in range(1, end) if cmd[i] == "-e")
def argv(cmd):
    return cmd[cmd.index("--") + 1:] if "--" in cmd else []
sys.exit(0 if eval(sys.argv[2]) else 1)
PYEOF
  then echo "  ok   $1"; pass=$((pass+1)); else echo "  FAIL $1"; fail=$((fail+1)); fi
}
pass=0; fail=0
check "osascript was called once per site" 'sorted(c["site"] for c in calls) == ["ide", "notify", "terminal"]'
check "notify: the message is an argument, whole" 'argv(by("notify")) == [f"Session {NAME} lost Remote Control"]'
check "notify: no part of the name is script text" '"say" not in script(by("notify")) and "C:" not in script(by("notify"))'
check "Terminal respawn: one argument, the shell line" 'len(argv(by("terminal"))) == 1'
check "Terminal respawn: no part of the name or folder is script text" 'all(x not in script(by("terminal")) for x in ("say", "C:", "dir"))'
check "Terminal respawn: the shell line splits back to exactly the values" \
  'shlex.split(argv(by("terminal"))[0]) [:5] == ["cd", CWD, "&&", "_claude_with_respawn", NAME] and shlex.split(argv(by("terminal"))[0])[6] == "sid-1"'
check "IDE respawn: the name and the shell line are the two arguments" \
  'argv(by("ide"))[0] == NAME and shlex.split(argv(by("ide"))[1])[:5] == ["cd", CWD, "&&", "_claude_with_respawn", NAME]'
check "IDE respawn: no part of the name or folder is script text" 'all(x not in script(by("ide")) for x in ("say", "C:", "dir"))'

# On macOS, each script must also compile: an argv script that does not parse would fail silently
# at the real call (stderr only). Compiled, never run.
if command -v osacompile >/dev/null 2>&1; then
  for site in notify terminal ide; do
    $PYBIN - "$T/calls.json" "$site" > "$T/$site.applescript" <<'PYEOF'
import json, sys
c = next(c["cmd"] for c in json.load(open(sys.argv[1]))["calls"] if c["site"] == sys.argv[2])
end = c.index("--") if "--" in c else len(c)
print("\n".join(c[i + 1] for i in range(1, end) if c[i] == "-e"))
PYEOF
    if osacompile -o "$T/$site.scpt" "$T/$site.applescript" 2>"$T/$site.err"; then
      echo "  ok   $site: the script compiles (macOS)"; pass=$((pass+1))
    else
      echo "  FAIL $site: the script does not compile: $(cat "$T/$site.err")"; fail=$((fail+1))
    fi
  done
fi

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
