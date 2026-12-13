#!/usr/bin/env bash
# tests/quiet-until.test.sh
#
# #341: a deferral ("table it", "later", "not until the 30th") is an instruction about attention.
# An item the operator deferred stays out of sight until its date, is never lost while it waits,
# and comes back exactly once on the date, as a normal task.
#
# A first version kept deferred items in a hidden block of each daily note. Review found three
# ways it failed: an item was lost on a day whose note /today did not make, it could come back
# every day after its date, and the Google Task /close-day creates for a carry brought it back
# before its date. So deferred items now live in ONE store (hooks/vault/quiet-until.py), and this
# test runs that script and the executor's Google Tasks filter against temp fixtures:
#   A. the store: add / list / release / remove, once-only release, skipped days, unreadable
#      entries kept, concurrent writers, pruning;
#   B. the executor hides a deferred Google Task until its date, and says so when it cannot read
#      the store;
#   C. the commands and CLAUDE.md prescribe the store at every point the issue names.
#
# Run:  bash tests/quiet-until.test.sh. Written for bash 3.2. Touches only its own temp folder.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1
PYBIN=""
for _cand in python3 python "py -3"; do
  if $_cand -c 'import sys' >/dev/null 2>&1; then PYBIN="$_cand"; break; fi
done
[ -n "$PYBIN" ] || { echo "SKIP: no working Python found"; exit 0; }

PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; return 0; }
TMP=$(mktemp -d "${TMPDIR:-/tmp}/quiet.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT
Q="$ROOT/hooks/vault/quiet-until.py"
S="$TMP/vault/01 - calendar/quiet-until.md"

# Run the script against a store that must sit inside $TMP; refuse anything else.
q(){
  case "$S" in "$TMP"/*) ;; *) echo "refusing a store outside the temp folder: $S" >&2; return 99 ;; esac
  $PYBIN -I "$Q" --store "$S" "$@"
}
has(){ printf '%s' "$1" | grep -qF -e "$2"; }

printf 'quiet-until (#341)\n'
[ -f "$Q" ] && ok "A0. hooks/vault/quiet-until.py exists" || no "A0. hooks/vault/quiet-until.py is missing"

# ── A. the store ────────────────────────────────────────────────────────────────────────────
out=$(q --today 2026-12-12 list); rc=$?
{ [ $rc -eq 0 ] && has "$out" "quiet-until: 0 quiet" && [ ! -e "$S" ]; } \
  && ok "A1. no store yet: list says 0 quiet (never silent) and creates nothing" || no "A1. empty list" "rc=$rc out=[$out]"

out=$(q --today 2026-12-12 add 2026-12-30 "- [ ] Call the landlord about the lease [[advisory-x|X]]" --from "2026-12-12 daily note" --google-task "Call landlord (lease)"); rc=$?
{ [ $rc -eq 0 ] && has "$out" "added 2026-12-30" && grep -qF -e "- Call the landlord about the lease [[advisory-x|X]]" "$S" && grep -qF -e "  - quiet-until: 2026-12-30" "$S" && grep -qF -e "  - google-task: Call landlord (lease)" "$S"; } \
  && ok "A2. add records the item with its date, origin and Google Task title, checkbox stripped" || no "A2. add" "rc=$rc out=[$out]"

before=$(cat "$S")
q --today 2026-12-12 add 2026-12-12 "Same day" >/dev/null 2>&1; r1=$?
q --today 2026-12-12 add 2026-12-01 "Past" >/dev/null 2>&1; r2=$?
q --today 2026-12-12 add 2026-13-40 "Bad date" >/dev/null 2>&1; r3=$?
{ [ $r1 -eq 2 ] && [ $r2 -eq 2 ] && [ $r3 -eq 2 ] && [ "$before" = "$(cat "$S")" ]; } \
  && ok "A3. a date today, in the past or invalid is refused (exit 2) and writes nothing" || no "A3. bad dates" "rc=$r1/$r2/$r3"

q --today 2026-12-12 add 2026-12-20 "Write the essay" >/dev/null
out=$(q --today 2026-12-12 add 2026-12-21 "write the ESSAY!"); n=$(grep -c '^- .*[Ee][Ss][Ss][Aa][Yy]' "$S")
{ has "$out" "updated 2026-12-21" && [ "$n" = "1" ] && grep -qF -e "  - quiet-until: 2026-12-21" "$S"; } \
  && ok "A4. the same item deferred again moves its date; it is never stored twice" || no "A4. dedup" "n=$n out=[$out]"

out=$(q --today 2026-12-15 list)
{ has "$out" "quiet 2026-12-21 Write the essay" && has "$out" "quiet 2026-12-30 Call the landlord" && has "$out" "quiet-until: 2 quiet"; } \
  && ok "A5. before the date, list shows both as quiet" || no "A5. list" "[$out]"

out=$(q --today 2026-12-20 release)
{ ! has "$out" "surfaced 2026" && has "$out" "quiet-until: 0 surfaced today, 2 still quiet"; } \
  && ok "A6. the day before its date, release surfaces nothing" || no "A6. early release" "[$out]"

out=$(q --today 2026-12-21 release)
quiet_part=$(sed -n '/^## Quiet/,/^## Surfaced/p' "$S")
{ has "$out" "surfaced 2026-12-21 Write the essay" && ! printf '%s' "$quiet_part" | grep -q "essay" && grep -qF -e "  - surfaced: 2026-12-21" "$S"; } \
  && ok "A7. on its date release prints it and moves it to ## Surfaced" || no "A7. release on the date" "[$out]"

out=$(q --today 2026-12-21 release)
has "$out" "surfaced 2026-12-21 Write the essay" \
  && ok "A8. a second /today the same morning still gets it" || no "A8. same-day rerun" "[$out]"

out=$(q --today 2026-12-22 release); out2=$(q --today 2026-12-23 release)
{ ! has "$out$out2" "Write the essay"; } \
  && ok "A9. it never comes back on a later day (once, not daily after its date)" || no "A9. recurs after its date" "[$out][$out2]"

out=$(q --today 2027-01-05 release)
has "$out" "surfaced 2026-12-30 Call the landlord" \
  && ok "A10. days with no /today lose nothing: the next release brings a past-date item back" || no "A10. skipped days" "[$out]"

# An entry the script cannot read is kept, reported, and never hidden or removed.
$PYBIN - "$S" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace("## Quiet\n", "## Quiet\n- Hand-written item with no date\n  - when: someday\n", 1)
open(p, "w", encoding="utf-8").write(s)
PY
q --today 2027-01-06 add 2027-02-01 "Renew the domain" >/dev/null
out=$(q --today 2027-01-06 release); rc=$?
{ [ $rc -eq 1 ] && has "$out" "unreadable: - Hand-written item with no date" && grep -qF -e "  - when: someday" "$S" && grep -qF -e "- Renew the domain" "$S"; } \
  && ok "A11. an unreadable entry is reported (exit 1) and kept as written through other writes" || no "A11. unreadable entry" "rc=$rc out=[$out]"

# Concurrent writers: two sessions deferring at once must not lose either.
for i in 1 2 3 4 5 6 7 8; do q --today 2027-01-06 add 2027-03-0$i "Parallel item $i" >/dev/null & done; wait
n=$(grep -c '^- Parallel item' "$S")
[ "$n" = "8" ] && ok "A12. eight concurrent adds keep all eight" || no "A12. concurrent adds lost entries" "kept $n of 8"
[ ! -e "$S.lock" ] && ok "A13. no lock file is left behind" || no "A13. a lock file was left behind"

out=$(q --today 2027-01-06 remove "parallel item 3"); r1=$?
q --today 2027-01-06 remove "nothing like this" >/dev/null; r2=$?
{ [ $r1 -eq 0 ] && ! grep -q "Parallel item 3" "$S" && [ $r2 -eq 1 ]; } \
  && ok "A14. remove takes a deferral back; removing an unknown item exits 1" || no "A14. remove" "rc=$r1/$r2"

q --today 2027-02-20 release >/dev/null
{ ! grep -q "Call the landlord" "$S" && grep -q "Renew the domain" "$S" && grep -q "Parallel item 8" "$S"; } \
  && ok "A15. surfaced entries are pruned after 30 days; quiet ones never are" || no "A15. pruning"

# ── B. the executor hides a deferred Google Task until its date ─────────────────────────────
rm -f "$S"
q --today 2026-12-12 add 2026-12-30 "Send the [[acme|Acme]] proposal" >/dev/null
q --today 2026-12-12 add 2026-12-30 "Review the contract draft" --google-task "Contract draft — review (v2)" >/dev/null
EX=$($PYBIN - "$ROOT/hooks/pipeline/pipeline-executor.py" "$S" "$TMP" <<'PY'
import importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("pipeline_executor", sys.argv[1])
pe = importlib.util.module_from_spec(spec); spec.loader.exec_module(pe)
pe.LOG_PATH = Path(sys.argv[3]) / "executor.log"
tasks = [{"title": "Send the Acme proposal", "due": "2026-12-13T00:00:00.000Z"},
         {"title": "Contract draft — review (v2)", "due": "2026-12-14T00:00:00.000Z"},
         {"title": "Pay the invoice", "due": "2026-12-13T00:00:00.000Z"}]
print("BEFORE<<" + pe._render_tasks(tasks, pe.quiet_hidden("2026-12-12", store=sys.argv[2])) + ">>")
print("ONDATE<<" + pe._render_tasks(tasks, pe.quiet_hidden("2026-12-30", store=sys.argv[2])) + ">>")
bad = Path(sys.argv[3]) / "store-is-a-folder"; bad.mkdir()
print("BROKEN<<" + pe._render_tasks(tasks, pe.quiet_hidden("2026-12-12", store=str(bad))) + ">>")
PY
)
before=$(printf '%s' "$EX" | sed -n '/^BEFORE<</,/>>$/p'); ondate=$(printf '%s' "$EX" | sed -n '/^ONDATE<</,/>>$/p'); broken=$(printf '%s' "$EX" | sed -n '/^BROKEN<</,/>>$/p')
{ ! has "$before" "Send the Acme proposal" && ! has "$before" "Contract draft" && has "$before" "Pay the invoice" && has "$before" "1 open tasks" && has "$before" "2 more deferred with quiet-until"; } \
  && ok "B1. before the date the executor hides a deferred Google Task, by its text or its recorded title" || no "B1. executor hides" "[$before]"
{ has "$ondate" "Send the Acme proposal" && has "$ondate" "Contract draft" && has "$ondate" "3 open tasks"; } \
  && ok "B2. on the date the task shows again" || no "B2. executor shows on the date" "[$ondate]"
{ has "$broken" "3 open tasks" && has "$broken" "quiet-until store could not be read"; } \
  && ok "B3. a store it cannot read hides nothing and says so" || no "B3. unreadable store" "[$broken]"
grep -qF 'sources["google_tasks_list"], quiet_hidden(today_str)' hooks/pipeline/pipeline-executor.py \
  && ok "B4. the pipeline passes today's quiet titles to the Google Tasks fetch" || no "B4. the pipeline does not filter Google Tasks"

# ── C. the commands prescribe the store ─────────────────────────────────────────────────────
C=plugins/aios/commands
RUN='UV_CACHE_DIR="$HOME/aios/.aios-run/uv-cache" uv run ~/aios/hooks/vault/quiet-until.py'
grep -qF "$RUN release)\` — **deferred items whose date has come**" $C/today.md \
  && ok "C1. /today runs release in its bootstrap batch" || no "C1. /today does not run release"
grep -qF "$RUN list\` once, before the carry extraction" $C/today.md \
  && ok "C2. /today lists quiet items before extracting carries" || no "C2. /today does not list quiet items"
grep -qF "it appears **nowhere**: not in Rhythm, Parking lot (no 📅 line), Horizon, asides, the Agents section or a count" $C/today.md \
  && ok "C3. /today: nowhere before the date, Parking lot, Horizon and counts included" || no "C3. /today visibility rule"
grep -qF "goes into today's note once, as a normal task" $C/today.md \
  && ok "C4. /today: on the date, once, as a normal task" || no "C4. /today surfacing rule"
grep -qF "or **quiet** (a \`quiet\` line of today's \`quiet-until.py list\` has its identity" $C/today.md && grep -qF "Every \`surfaced\` line from Message 1a must be placed too." $C/today.md \
  && ok "C5. /today's drop check: quiet items left on purpose, surfaced items must be placed" || no "C5. /today drop check"
grep -qF "\`waiting-on-date\` means *blocked, remind me*" $C/today.md \
  && ok "C6. quiet-until is distinct from waiting-on-date" || no "C6. distinct from waiting-on-date"
grep -qF "\`waiting-on-date\` / \`quiet-until {date}\` / \`park\`" $C/today.md && grep -qF "waiting-on-date / quiet-until {date} / park" $C/close-day.md \
  && ok "C7. the carry-reason pickers offer quiet-until" || no "C7. pickers"
grep -qF "$RUN list)\` — **items deferred until a date**" $C/close-day.md \
  && ok "C8. /close-day lists quiet items in step 1" || no "C8. /close-day does not list quiet items"
grep -qF "**Left out of everything here**: \`### Carries forward\`, the verdict, the session threads triage, the done-outside-a-session check, the carry-reason triage, the Cascade ledger and the Google Tasks preview." $C/close-day.md \
  && ok "C9. /close-day carries them silently: out of carries, verdict, triage and the Tasks preview" || no "C9. /close-day silence rule"
grep -qF "never for a quiet-until item" $C/close-day.md && grep -qF "update its due date to the \`quiet-until\` date instead" $C/close-day.md \
  && ok "C10. /close-day creates no Google Task for a quiet item and moves a deferred task's due date" || no "C10. /close-day Google Tasks"
grep -qF "dropped | quiet until {date} | undecided" $C/close-day.md && grep -qF "carried, routed or dropped is skipped, and so is one decided quiet" $C/today.md \
  && ok "C11. a session thread can be decided quiet, and /today skips it" || no "C11. session thread quiet decision"
grep -qF "is not an open thread: it goes to the quiet-until store, \`$RUN add" $C/close-session.md \
  && ok "C12. /close-session records a deferral instead of leaving an open thread" || no "C12. /close-session"
grep -qF "**Record a deferral the turn it is spoken** (#341)" CLAUDE.md && grep -qF "hooks/vault/quiet-until.py add" CLAUDE.md \
  && ok "C13. CLAUDE.md: record a deferral the turn it is spoken" || no "C13. CLAUDE.md"
grep -qF "\`vault/quiet-until.py\`" hooks/_index.md \
  && ok "C14. hooks/_index.md lists the script" || no "C14. hooks/_index.md"

printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
