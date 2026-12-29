#!/usr/bin/env bash
# tests/first-week-tip.test.sh
#
# hooks/context/first-week-tip.py (#404): one tip a day in the first seven days, in order, skipping what the
# operator already used, and none from day eight or once they say stop. Throwaway vaults only.
# Usage: bash tests/first-week-tip.test.sh. Written for bash 3.2.
set -u
cd "$(dirname "$0")/.." || exit 1
R="$PWD"; PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
PY=${PYBIN:-python3}
T="$(mktemp -d "${TMPDIR:-/tmp}/fwt.XXXXXX")" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
V="$T/aios"; C="$V/vault/01 - calendar/2026-03"; P="$T/cfg/projects/x"; mkdir -p "$C" "$P"
tip(){ AIOS_ROOT="$V" CLAUDE_CONFIG_DIR="$T/cfg" $PY "$R/hooks/context/first-week-tip.py" --today "$1"; }
is(){ local got; got=$(tip "$2" | head -1); [ "$got" = "$3" ] && ok "$1" || no "$1" "got: $got"; }
day(){ printf '# note\n\n## Tip of the day\nsomething <!-- tip: %s -->\n%s\n' "$2" "${3:-}" > "$C/$1.md"; }

is "the first day, no note yet: tip one" 2026-03-02 "tip: close-session"
day 2026-03-02 close-session
is "run again the same day: the same tip" 2026-03-02 "tip: close-session"
is "the next day: tip two" 2026-03-03 "tip: close-day"
day 2026-03-02 close-session '## Close of Day'
is "they already closed a day: that tip is skipped" 2026-03-03 "tip: lost"
day 2026-03-03 lost
echo '{"message":{"content":"<command-name>/rename</command-name>"}}' > "$P/s.jsonl"
is "a command used in a session is skipped too" 2026-03-05 "tip: agents"
touch -t 202601010000 "$P/s.jsonl"
is "a session from before their first day proves nothing" 2026-03-05 "tip: name"
is "day seven still gives one" 2026-03-08 "tip: name"
is "day eight gives none" 2026-03-09 "tip: none (the first week is over)"
printf '## Command personalizations\n\n### /drift\n- tips: off\n' > "$V/USER.md"
is "another command's section changes nothing" 2026-03-05 "tip: name"
printf '## Command personalizations\n\n### /today\n- tips: off\n' > "$V/USER.md"
is "tips: off stops them" 2026-03-05 "tip: none (turned off in USER.md)"
rm "$V/USER.md"; rm "$C"/*; mkdir -p "$V/vault/01 - calendar/2025-11"; echo x > "$V/vault/01 - calendar/2025-11/2025-11-03.md"
is "someone who has used it for months never gets one" 2026-03-02 "tip: none (the first week is over)"
rm "$V/vault/01 - calendar/2025-11/2025-11-03.md"
i=0; for t in close-session close-day lost name agents intent remember; do i=$((i+1)); day "2026-03-0$i" "$t"; done
is "every tip given: none, never a repeat" 2026-03-07 "tip: remember"
printf 'x\n' > "$C/2026-03-07.md"; day 2026-03-06 remember; day 2026-03-05 intent; day 2026-03-04 agents; day 2026-03-03 name; day 2026-03-02 lost; printf '## Close of Day\n## Session — a\n' > "$C/2026-03-01.md"
is "all given or used: none" 2026-03-07 "tip: none (every tip was given or already used)"

D=plugins/aios/commands/today.md
grep -q 'first-week-tip.py' "$D" && grep -q '<!-- tip: {id} -->' "$D" && grep -q '^\*\*That day has no\|^- \*\*That day has no' "$D" && ok "/today runs it, keeps the marker, and gives one idea that day" || no "/today lost part of it"
for c in $($PY - "$R" <<'E2'
import importlib.util, re, sys
s = importlib.util.spec_from_file_location("t", sys.argv[1] + "/hooks/context/first-week-tip.py"); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(" ".join(sorted({c for _, t, _, _ in m.TIPS for c in re.findall(r"`/aios:([\w-]+)`", t)})))
E2
); do [ -f "plugins/aios/commands/$c.md" ] && ok "the tip's command exists: $c" || no "a tip names a command that doesn't exist" "$c"; done
printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"; [ "$FAIL" = 0 ]
