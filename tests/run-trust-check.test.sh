#!/usr/bin/env bash
# hooks/install/run-trust-check.py (#323): says once when ~/.aios/run is untrusted, is silent when it or a
# folder above it is trusted (#619) or it is absent, honours CLAUDE_CONFIG_DIR and AIOS_RUN_DIR, never
# writes ~/.claude.json, and on Windows names the command for PowerShell and for Command Prompt (#620).
# Usage: bash tests/run-trust-check.test.sh [repo-root]. Written for bash 3.2.
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
H="$ROOT/hooks/install/run-trust-check.py"
pass=0; fail=0
ok(){ pass=$((pass+1)); echo "  ok   $1"; }
no(){ fail=$((fail+1)); echo "  FAIL $1"; }
echo "run-trust-check"
T=$(mktemp -d "${TMPDIR:-/tmp}/rtc.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
run(){ env -u CLAUDE_CONFIG_DIR -u AIOS_RUN_DIR HOME="$1" python3 "$H" 2>&1; }

mkdir -p "$T/a"; out=$(run "$T/a"); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "no run folder yet: silent" || no "no run folder: rc=$rc out=$out"

mkdir -p "$T/b/.aios/run"; out=$(run "$T/b")
printf '%s' "$out" | grep -q 'choose Yes' && ok "no ~/.claude.json: says how to trust, once" || no "no ~/.claude.json: $out"

mkdir -p "$T/c/.aios/run"; printf '{"projects":{"%s":{"hasTrustDialogAccepted":false}}}' "$T/c/.aios/run" > "$T/c/.claude.json"
cp "$T/c/.claude.json" "$T/c-before.json"; out=$(run "$T/c")
printf '%s' "$out" | grep -q 'cd ~/.aios/run && claude' && ok "untrusted: prints the command" || no "untrusted: $out"
cmp -s "$T/c/.claude.json" "$T/c-before.json" && [ -s "$T/c-before.json" ] && ok "never writes ~/.claude.json" || no "~/.claude.json was changed"

mkdir -p "$T/d/.aios/run"; printf '{"projects":{"%s":{"hasTrustDialogAccepted":true}}}' "$T/d/.aios/run" > "$T/d/.claude.json"
out=$(run "$T/d"); [ -z "$out" ] && ok "trusted: silent" || no "trusted but still printed: $out"

mkdir -p "$T/e/.aios/run" "$T/e/cfg"; printf '{"projects":{"%s":{"hasTrustDialogAccepted":true}}}' "$T/e/.aios/run" > "$T/e/cfg/.claude.json"
out=$(env -u AIOS_RUN_DIR HOME="$T/e" CLAUDE_CONFIG_DIR="$T/e/cfg" python3 "$H" 2>&1)
[ -z "$out" ] && ok "reads .claude.json inside a relocated CLAUDE_CONFIG_DIR" || no "CLAUDE_CONFIG_DIR ignored: $out"

mkdir -p "$T/f/run2"; printf '{"projects":{"%s":{"hasTrustDialogAccepted":true}}}' "$T/f/run2" > "$T/f/.claude.json"
out=$(env -u CLAUDE_CONFIG_DIR HOME="$T/f" AIOS_RUN_DIR="$T/f/run2" python3 "$H" 2>&1)
[ -z "$out" ] && ok "honours AIOS_RUN_DIR, as the wrappers do" || no "AIOS_RUN_DIR ignored: $out"

mkdir -p "$T/g/.aios/run"; echo 'not json' > "$T/g/.claude.json"; out=$(run "$T/g"); rc=$?
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q 'choose Yes' && ok "an unreadable ~/.claude.json reads as untrusted, never as a crash" || no "bad json: rc=$rc $out"

# #619: a trusted folder above the run folder counts, even beside a run-folder entry that says false.
mkdir -p "$T/h/.aios/run"; printf '{"projects":{"%s":{"hasTrustDialogAccepted":true},"%s":{"hasTrustDialogAccepted":false}}}' "$T/h" "$T/h/.aios/run" > "$T/h/.claude.json"
out=$(run "$T/h"); [ -z "$out" ] && ok "trusted home, run entry false: silent" || no "trusted home still printed: $out"
mkdir -p "$T/i/.aios/run"; printf '{"projects":{"%s":{"hasTrustDialogAccepted":true}}}' "$T/i/.aios" > "$T/i/.claude.json"
out=$(run "$T/i"); [ -z "$out" ] && ok "trusted ~/.aios: silent" || no "trusted ~/.aios still printed: $out"
mkdir -p "$T/j/.aios/run" "$T/j/.aios/other"; printf '{"projects":{"%s":{"hasTrustDialogAccepted":true}}}' "$T/j/.aios/other" > "$T/j/.claude.json"
out=$(run "$T/j"); printf '%s' "$out" | grep -q 'choose Yes' && ok "a trusted sibling folder does not count" || no "sibling counted: $out"
mkdir -p "$T/k/.aios/run/handoff-1"; printf '{"projects":{"%s":{"hasTrustDialogAccepted":true}}}' "$T/k/.aios/run/handoff-1" > "$T/k/.claude.json"
out=$(run "$T/k"); printf '%s' "$out" | grep -q 'choose Yes' && ok "a trusted folder inside the run folder does not count" || no "child counted: $out"
mkdir -p "$T/l/.aios/run"; printf '{"projects":{"%s":{"hasTrustDialogAccepted":true}}}' "$T/l/.ai" > "$T/l/.claude.json"
out=$(run "$T/l"); printf '%s' "$out" | grep -q 'choose Yes' && ok "a name that only starts the same does not count" || no "string prefix counted: $out"
mkdir -p "$T/m/real/.aios/run"; ln -s "$T/m/real" "$T/m/link"; R=$(cd -P "$T/m/real" && pwd)
printf '{"projects":{"%s":{"hasTrustDialogAccepted":true}}}' "$R" > "$T/m/real/.claude.json"
out=$(run "$T/m/link"); [ -z "$out" ] && ok "home reached through a link: its real path's trust counts" || no "realpath ancestor ignored: $out"

# #620: on Windows, one form per shell; elsewhere, the one && line.
out=$(python3 - "$H" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("rtc", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(m.how_to_trust("C:\\Users\\op\\.aios\\run", True))
PY
)
printf '%s' "$out" | grep -qF 'cd "C:\Users\op\.aios\run"; claude` in PowerShell' && ok "Windows: the PowerShell form, named" || no "Windows PowerShell form: $out"
printf '%s' "$out" | grep -qF 'cd /d "C:\Users\op\.aios\run" && claude` in Command Prompt' && ok "Windows: the Command Prompt form, named" || no "Windows cmd form: $out"

rm -rf "$T"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
