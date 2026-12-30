#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# A claim names its source, and an absence names its window (#365, #392)
#
# The vault holds what someone wrote in it. Commands that read a gap there as a fact told operators
# things that were not true ("you avoided X"). This holds the rule in the contract, in every bundled
# agent and in the commands that report absences. Whether a session follows it is measured by
# tests/live/named-sources-probe.sh, which needs a signed-in Claude Code.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
LINE='- Name where each claim came from (file, connector, page), or say it'"'"'s inferred. Never imply a check that didn'"'"'t run; an absence is "no record in {window} of {sources}".'
C=plugins/aios/commands

echo "── the contract ──"
R=$(awk '/^### Named sources/{f=1} f&&/^### /&&!/Named sources/{exit} f' CLAUDE.md)
[ -n "$R" ] && ok "CLAUDE.md has the rule" || no "CLAUDE.md has no § Named sources"
printf '%s' "$R" | grep 'a tool call ran and returned' >/dev/null && ok "'I checked' is defined" || no "'I checked' is not defined"
printf '%s' "$R" | grep 'Inference, taste and judgment stay welcome' >/dev/null && ok "inference is labelled, not forbidden" || no "the rule reads as a ban on inference"
printf '%s' "$R" | grep 'never a verdict on them' >/dev/null && ok "an absence is a question" || no "an absence may still be a verdict"

echo "── every bundled agent carries it ──"
missing(){ for f in "$@"; do case "$f" in */README.md) continue ;; esac; grep -qxF -- "$LINE" "$f" || echo "$f"; done; }
n=$(ls agents/aios/*/*.md | grep -vc README); m=$(missing agents/aios/*/*.md)
[ "$n" -gt 0 ] && [ -z "$m" ] && ok "$n agents carry the line" || no "agents without the line" "$m"
[ -z "$(missing templates/aios/agent-template.md)" ] && ok "so does the template a new agent starts from" || no "the agent template lacks the line"
T=$(mktemp) || { echo "cannot create a temp file" >&2; exit 1; }; trap 'rm -f "$T"' EXIT
grep -vxF -- "$LINE" agents/aios/strategy/consultant.md > "$T"
[ -n "$(missing "$T")" ] && ok "MUTANT: an agent without it is found" || no "MUTANT: the check finds nothing"

echo "── no command turns silence into a verdict ──"
verdict(){ grep -nEi "you('re| are| have been)? avoid(ed|ing)?|never happened|being (quietly )?avoided|day [0-9]+ of [a-z -]*avoidance|what was avoided" "$@" | grep -vE 'ever \*"you avoided' ; }   # a line that forbids the phrase quotes it
h=$(verdict $C/drift.md $C/today.md $C/close-day.md $C/trace.md)
[ -z "$h" ] && ok "drift, today, close-day and trace state no avoidance as fact" || no "a verdict from silence" "$h"
printf '> SALES at day 5: you avoid it\n### Commitments that never happened\n' > "$T"
[ "$(verdict "$T" | wc -l | tr -d ' ')" = 2 ] && ok "MUTANT: the old lines are found" || no "MUTANT: the scan finds nothing"
grep -q '^> \*\*Read:\*\*' $C/drift.md && grep -q '\*\*Not read:\*\*' $C/drift.md && ok "the drift report opens with what it read and what it could not" || no "the drift report does not name its window and sources"
grep -q 'A day with no note is unknown, not idle' $C/drift.md && ok "a missing daily note is not an idle day" || no "a missing note reads as idle"
grep -q 'A carry count is what the notes show, not what the operator did' $C/today.md && ok "a carry count names its window" || no "today's carries read as a fact about the operator"

printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"; [ "$FAIL" = 0 ]
