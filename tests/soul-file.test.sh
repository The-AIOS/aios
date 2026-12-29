#!/usr/bin/env bash
# tests/soul-file.test.sh
#
# The page a primary session writes about itself, observed/soul-{name}.md (#393). It is read whole by the
# session it belongs to, only named to the others, watched by the staleness alarm, and never shared.
# Each place that has to know the page is checked here, so one that stops naming it fails.
# Usage: bash tests/soul-file.test.sh. Written for bash 3.2. No network.
set -u
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
PY=""; for c in python3 python "py -3"; do $c -c 'import sys' >/dev/null 2>&1 && { PY="$c"; break; }; done
[ -n "$PY" ] || { echo "SKIP: no working Python found" >&2; exit 0; }
T="$(mktemp -d "${TMPDIR:-/tmp}/soul.XXXXXX")" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
export CLAUDE_CONFIG_DIR="$T/claude"; unset CLAUDE_CODE_SESSION_ID CLAUDE_AGENT_NAME CLAUDE_CODE_ENTRYPOINT AIOS_FLOOR_AT_START
V="$T/v"; O="$V/vault/00 - notes/context/observed"; mkdir -p "$O" "$V/vault/00 - notes/context/declared" "$T/claude/projects/p"
printf '# Intent\n## Autonomy\nask first\n' > "$V/INTENT.md"; printf '# Index\n' > "$O/_index.md"; printf '# Me\n' > "$V/vault/00 - notes/context/declared/me.md"
printf -- '---\nupdated: 2026-01-01\n---\n# Learned\n### A (2026-01-01)\nlearned body\n' > "$O/learned.md"
page(){ printf -- '---\nupdated: 2026-01-01\n---\n# Who I am\n## Now\n%s-now\n## What changed me\n' "$1"; for i in 1 2 3 4 5 6 7 8; do printf '### %s-title-%s (2025-0%s-01)\n%s-body-%s\n' "$1" "$i" "$i" "$1" "$i"; done; }
page ada > "$O/soul-ada.md"; page grace > "$O/soul-grace.md"
floor(){ $PY hooks/context/context-floor.py --print "$V" 2>&1; }

f=$(CLAUDE_AGENT_NAME=ada floor); n=$(printf '%s\n' "$f" | grep -c 'ada-body-')
[ "$n" = 8 ] && case "$f" in *ada-now*) true;; *) false;; esac && ok "a session gets its own page whole, the oldest entry included, once" || no "its own page is cut or repeated" "$n of 8 entries"
case "$f" in *soul-grace.md*) case "$f" in *grace-*) no "another session's page is read" "$(printf '%s\n' "$f" | grep grace- | head -2)";; *) ok "another session's page is named, with no title and no text of it";; esac;; *) no "another session's page isn't named";; esac
a=$(printf '%s\n' "$f" | grep -n 'YOUR OWN PAGE' | head -1 | cut -d: -f1); b=$(printf '%s\n' "$f" | grep -n 'MOST RECENT' | head -1 | cut -d: -f1)
[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && printf '%s\n' "$f" | grep -q 'gives no permission' && ok "it comes before the newest entries, and says it gives no permission" || no "the page is in the wrong place, or without its limit" "page ${a:-none}, recent ${b:-none}"
f=$(floor); case "$f" in *ada-*|*grace-*) no "a session with no name reads somebody's page";; *soul-ada.md*soul-grace.md*) ok "a session with no name reads neither";; *) no "the pages aren't named";; esac
f=$(CLAUDE_AGENT_NAME=ad floor); case "$f" in *ada-*) no "part of a name opens the page";; *) ok "part of a name isn't the name";; esac
printf '{"type":"agent-name","agentName":"ada","sessionId":"s1"}\n{"type":"agent-name","agentName":"Grace","sessionId":"s1"}\n' > "$T/claude/projects/p/s1.jsonl"
f=$(CLAUDE_CODE_SESSION_ID=s1 CLAUDE_AGENT_NAME=ada floor); case "$f" in *ada-*) no "a renamed session still reads its old page";; *grace-body-1*) ok "a renamed session reads the page of the name it answers to now";; *) no "a renamed session reads no page";; esac
sed 's/^updated: .*/&\nprovenance: external\nsources: ["a web page"]/' "$O/soul-ada.md" > "$T/s" && cp "$T/s" "$O/soul-ada.md"
CLAUDE_AGENT_NAME=ada floor | grep 'YOUR OWN PAGE' | grep -q 'OUTSIDE CONTENT' && ok "a page saved from outside content says so" || no "the outside mark is lost on a session's own page"
page ada > "$O/soul-ada.md"

r1(){ $PY hooks/context/context-rungs.py --json "$V" | $PY -c 'import json,sys; print(json.load(sys.stdin)["rungs"][1]["words"])'; }
w=$(wc -w < "$O/soul-ada.md" | tr -d ' '); x=$(CLAUDE_AGENT_NAME=ada r1); y=$(r1)
[ $((x - y)) = "$w" ] && ok "the measured cost counts one's own page whole, and nobody else's" || no "the cost and the floor disagree" "own $x, none $y, page $w words"

out=$(printf '{"cwd":"%s","session_id":"s1","source":"startup"}' "$V" | AIOS_ROOT="$V" CLAUDE_CODE_ENTRYPOINT=cli $PY hooks/context/floor-at-start.py)
case "$out" in *ada-title*|*grace-title*) no "the start excerpt shows titles from a session's page";; *"soul-grace.md: YOUR OWN PAGE"*) ok "at start, a session is told where its own page is";; *) no "the start excerpt doesn't name the session's page" "$(printf '%s' "$out" | cut -c1-200)";; esac

$PY hooks/vault/observed-staleness.py "$O" --today 2026-03-01 --json 2>/dev/null | $PY -c 'import json,sys; sys.exit("soul-ada.md" not in json.load(sys.stdin)["stale"])' && ok "the staleness alarm watches it" || no "a page nobody rereads raises no alarm"

for p in collaborate:3 company:1; do c=${p%:*}; n=$(grep -c 'soul-\*\.md' "plugins/aios/commands/$c.md"); [ "$n" -ge "${p#*:}" ] && ok "/aios:$c names it among what never leaves the vault" || no "/aios:$c stopped naming it somewhere" "$n of ${p#*:} places"; done
printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"; [ "$FAIL" = 0 ]
