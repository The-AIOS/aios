#!/usr/bin/env bash
# tests/close-check.test.sh
#
# hooks/vault/close-check.py (#353): a "Close day" commit is refused while a step USER.md makes mandatory has
# no result, and let through when it is done or truly can't be. Checked on the script, then through
# aios-commit and aios-note-append in a throwaway vault. Then the no-questions close (#368): every prompt in
# close-day.md points at a rule that replaces it.
# Usage: bash tests/close-check.test.sh. Written for bash 3.2.
set -u
cd "$(dirname "$0")/.." || exit 1
R="$PWD"; PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
PY=${PYBIN:-python3}
T="$(mktemp -d "${TMPDIR:-/tmp}/clc.XXXXXX")" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
V="$T/v"; CAL="$V/vault/01 - calendar/2026-03"; mkdir -p "$CAL"
# 2026-03-04 is a Wednesday, 2026-03-08 a Sunday.
user(){ printf '# USER\n\n## Command personalizations\n\n### /today\n- mandatory: Not a close step\n\n### /close-day\n%s\n\n### /drift\n- mandatory: Not one either\n' "$1" > "$V/USER.md"; }
note(){ printf '# note\n\n- ✅ Email drafts: written in the morning, outside the close\n\n## Close of Day\n\n> A day.\n\n%s\n\n### Observed\n- x\n' "$2" > "$CAL/$1.md"; }
want(){ # want <exit> <what> [date] [message]
  local d="${3:-2026-03-04}" out rc; out=$($PY "$R/hooks/vault/close-check.py" --root "$V" --message "${4:-Close day $d: calm}" 2>&1); rc=$?
  [ "$rc" = "$1" ] && ok "$2" || no "$2" "exit $rc, wanted $1: $out"; }

echo "── what counts as done ──"
user '- mandatory: Email drafts
- mandatory (sunday): Week review'
note 2026-03-04 '- ✅ Email drafts: 12 compared, 3 sent';                 want 0 "complete"
note 2026-03-04 '### Shipped
- ✅ a page';                                                             want 3 "a line outside the block doesn't count, and the step is missing"
note 2026-03-04 '- ✅ **Email drafts:** none today';                      want 0 "bold label"
note 2026-03-04 '- ✅ Email drafts:';                                     want 3 "no result after the label"
note 2026-03-04 '- ✅ Email drafts: {result}';                            want 3 "the template's own placeholder"
note 2026-03-04 '- ✅ Email drafts archive: moved';                       want 3 "another step that starts with the same words"
note 2026-03-04 '- Not done: Email drafts, it got late';                  want 3 "a free-text line can't put it off"
note 2026-03-04 '<!-- - ✅ Email drafts: x -->';                          want 3 "nor a comment"

echo "── putting it off ──"
note 2026-03-04 '- ⏸️ Email drafts: blocked: mail is signed out. Paste: `! login`'; want 0 "blocked, with what stops it"
note 2026-03-04 '- ⏸️ Email drafts: needs-ok — it deletes 40 drafts';      want 0 "needs the operator's yes"
note 2026-03-04 '- ⏸️ Email drafts: irreversible: they would be sent';    want 0 "irreversible"
note 2026-03-04 '- ⏸️ Email drafts: blocked';                             want 3 "blocked by nothing named"
note 2026-03-04 '- ⏸️ Email drafts: tomorrow, no time tonight';           want 3 "only not done"
note 2026-03-04 '- ~~⏸️ Email drafts: blocked: signed out~~ ✅ 12 compared'; want 0 "put off, then done"
note 2026-03-04 '- ~~⏸️ Email drafts: blocked: signed out~~';             want 3 "struck with no result"

echo "── which days, which commits ──"
note 2026-03-08 '- ✅ Email drafts: none';                                want 3 "a Sunday-only step is missing on Sunday" 2026-03-08
note 2026-03-08 '- ✅ Email drafts: none
- ✅ Week review: done';                                                  want 0 "and done on Sunday" 2026-03-08
note 2026-03-04 '- ✅ Email drafts: none';                                want 0 "and not asked for on Wednesday"
note 2026-03-04 'nothing';  want 0 "another commit passes" 2026-03-04 "Session 2026-03-04: work"
want 0 "so does the sweep" 2026-03-04 "Sweep uncommitted vault edits at close of day 2026-03-04"
user '- mandatory (sunnday): Email drafts'; want 3 "a day it can't read counts every day, and it says so"
user 'Plain words, nothing declared.';      want 0 "nothing declared, nothing checked"
user '```
- mandatory: Email drafts
```';                                       want 0 "an example in a code block declares nothing"
rm "$V/USER.md";                            want 0 "no USER.md"
user '- mandatory: Email drafts'; want 2 "a note that can't be read is a fault, not a refusal" 2026-03-05
user '- questions: none
- mandatory (sunday, wednesday): Email drafts'
[ "$($PY "$R/hooks/vault/close-check.py" --root "$V" --list --date 2026-03-04)" = "questions: none
mandatory: Email drafts" ] && ok "--list prints the mode and that day's steps" || no "--list"

echo "── through the commit helpers ──"
mkdir -p "$V/hooks/vault" "$V/hooks/git"; cp hooks/vault/aios-commit hooks/vault/aios-note-append hooks/vault/close-check.py "$V/hooks/vault/"; cp hooks/git/secret-scan.sh "$V/hooks/git/"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
(cd "$V" && git init -q && echo .aios-run > .gitignore && git add -A && git commit -qm start)
N="vault/01 - calendar/2026-03/2026-03-04.md"; head_of(){ git -C "$V" rev-parse HEAD; }
note 2026-03-04 'late'; h=$(head_of); cp "$V/$N" "$T/before"
out=$(cd "$V" && bash hooks/vault/aios-commit --no-push -m "Close day 2026-03-04" -- "$N" 2>&1); rc=$?
[ $rc != 0 ] && [ "$h" = "$(head_of)" ] && cmp -s "$T/before" "$V/$N" && ok "aios-commit refuses it, and leaves the note alone" || no "aios-commit committed it" "$out"
case "$out" in *"Email drafts: has no line"*) ok "and names the step" ;; *) no "the reason is missing" "$out" ;; esac
(cd "$V" && bash hooks/vault/aios-commit --no-push -m "Session 2026-03-04: work" -- "$N" >/dev/null 2>&1); [ "$h" != "$(head_of)" ] && ok "a session's own commit of that note goes in" || no "blocked another commit"
printf '## Close of Day\n\nlate\n' > "$T/b1"; printf '## Close of Day\n\n- ✅ Email drafts: none\n' > "$T/b2"
printf '# note\n' > "$V/$N"; h=$(head_of)
(cd "$V" && bash hooks/vault/aios-note-append --no-push --note "$V/$N" -m "Close day 2026-03-04: x" --block-file "$T/b1" >/dev/null 2>&1) && no "aios-note-append took it" || { [ "$(cat "$V/$N")" = "# note" ] && ok "aios-note-append refuses it before writing" || no "the block was written anyway"; }
(cd "$V" && bash hooks/vault/aios-note-append --no-push --note "$V/$N" -m "Close day 2026-03-04: x" --block-file "$T/b2" >/dev/null 2>&1); [ "$h" != "$(head_of)" ] && [ "$(grep -c '^## Close of Day' "$V/$N")" = 1 ] && ok "and takes the complete one, once" || no "a complete block was refused"
echo 'raise RuntimeError("broken")' > "$V/hooks/vault/close-check.py"; printf '# note\n\n## Close of Day\nlate\n' > "$V/$N"; h=$(head_of)
(cd "$V" && bash hooks/vault/aios-commit --no-push -m "Close day 2026-03-04" -- "$N" >/dev/null 2>&1); [ "$h" != "$(head_of)" ] && ok "a broken check never holds a close" || no "a fault in the check blocked the commit"

echo "── a close with no questions: every prompt has its rule ──"
cat > "$T/ask.py" <<'P'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"^## A close with no questions$.*?(?=^## )", text, re.M | re.S)
if not m: sys.exit("no section")
rules = set(re.findall(r"^\| (\d+) \|", m.group(0), re.M)); rest = text.replace(m.group(0), "")
ASK = re.compile(r"wait for (the response|confirmation)|\bask (the user|once|for confirmation|before creating|whether|for one)|, ask:|\. Ask: \*|user inline|prompt the user|after user confirms|offer to (re-drop|put it back|send it|rewrite)|make the offer|^- \[ \] Asked ", re.I)
asks = [l for l in rest.splitlines() if ASK.search(l)]
used = set(re.findall(r"No questions: rule (\d+)", rest))
whole = [x for x in re.split(r"^(?=## )", rest, flags=re.M) if re.search(r"No questions: rule \d+, for every offer in this section", x)]
bad = [l[:90] for l in asks if "No questions: rule " not in l and not any(l in x for x in whole)]
print("prompts %d, rules %d" % (len(asks), len(rules)))
for l in bad: print("no rule: " + l)
for n in sorted(used - rules, key=int): print("rule %s doesn't exist" % n)
for n in sorted(rules - used, key=int): print("rule %s is not used" % n)
sys.exit(1 if bad or used != rules or len(asks) < 15 else 0)
P
C=plugins/aios/commands/close-day.md
out=$($PY "$T/ask.py" "$C") && ok "each prompt names its rule ($(echo "$out" | head -1))" || no "a prompt without a rule" "$out"
{ cat "$C"; echo; echo "Wait for confirmation before the new thing."; } > "$T/m.md"; $PY "$T/ask.py" "$T/m.md" >/dev/null && no "control: a new prompt went unseen" || ok "control: a new prompt without a rule is caught"
grep -q 'close-check.py --list' "$C" && grep -q '### Questions for the morning' "$C" && grep -q '### Questions for the morning' plugins/aios/commands/today.md && ok "close-day reads the mode, and /today reads the questions it leaves" || no "the two commands don't meet"

printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"; [ "$FAIL" = 0 ]
