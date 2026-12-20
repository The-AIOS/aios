#!/usr/bin/env bash
# hooks/context/setup-state.py (#390): "setup complete" is the first planned day, read from the vault,
# and the App's gate ("personalized", which enables the main panel at the operator's name) is computed
# exactly as the App computes it and is NOT moved by #390. Fixture vaults under a scratch AIOS_ROOT.
# Usage: bash tests/setup-state.test.sh [repo-root]. Written for bash 3.2.
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
SS="$ROOT/hooks/context/setup-state.py"
pass=0; fail=0
ok(){ pass=$((pass+1)); echo "  ok   $1"; }
no(){ fail=$((fail+1)); echo "  FAIL $1"; [ $# -gt 1 ] && echo "       $2"; return 0; }
echo "setup-state"
T=$(mktemp -d "${TMPDIR:-/tmp}/sst.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
fresh(){ rm -rf "${T:?}/a"; A="$T/a"; mkdir -p "$A/vault/00 - notes/context/declared" "$A/vault/01 - calendar/2026-12"; }
st(){ AIOS_ROOT="$A" python3 "$SS" --json; }
key(){ st | python3 -c "import json,sys; print(json.load(sys.stdin)[sys.argv[1]])" "$1"; }
written(){ printf -- '---\naliases: ["Ana"]\n---\nMy name is Ana Ruiz. I run a small design studio in Monterrey and write about craft, teams and the business of making things that last a long time.\n' > "$A/vault/00 - notes/context/declared/about_me.md"; }
identity(){ printf '# USER\n\n## Identity\n\n| Name | Role | Greeting style |\n|---|---|---|\n| %s | Laptop primary | warm |\n' "$1" > "$A/USER.md"; }
note(){ # note <date> <frontmatter extra> <body>
  printf -- '---\ntags: [daily, plan, vault]\ncreated: %s\n%b---\n# %s — Daily Plan\n\n%s\n\n## Claude'"'"'s take\n\n> x\n' "$1" "$2" "$1" "$3" > "$A/vault/01 - calendar/2026-12/$1.md"; }

# ── the App's gate, unchanged ────────────────────────────────────────────────
fresh; printf -- '---\naliases: ["{{first-name}}"]\n---\nMy name is {{full name}}.\n' > "$A/vault/00 - notes/context/declared/about_me.md"; identity Ana
[ "$(key personalized)" = False ] && ok "the template about_me is not personalized" || no "a template counted as personalized"
fresh; printf -- 'My name is Ana.\n' > "$A/vault/00 - notes/context/declared/about_me.md"; identity Ana
[ "$(key personalized)" = False ] && ok "under 120 characters of body is not personalized (as the App's isWritten)" || no "a short about_me counted"
fresh; written; identity Ana
[ "$(key personalized)" = True ] && ok "written about_me + a named primary: personalized (the panel's buttons are on)" || no "a written, named vault was not personalized"
[ "$(key planned_day)" = False ] && ok "personalized is not 'setup complete' until a day is planned" || no "planned_day set without a planned note"
fresh; written; identity '*example-session*'
[ "$(key personalized)" = False ] && ok "the template's italic example row is not a named primary" || no "an example row counted as a name"
git -C "$A" init -q && git -C "$A" remote add origin https://github.com/ana/vault.git
[ "$(key personalized)" = True ] && ok "no named primary but a remote of their own: personalized" || no "an own remote did not count"
git -C "$A" remote set-url origin https://github.com/The-AIOS/aios.git
[ "$(key personalized)" = False ] && ok "the framework repo as origin does not count as their own" || no "The-AIOS/aios counted as an own remote"

# ── the planned day ──────────────────────────────────────────────────────────
fresh; written; identity Ana
note 2026-12-18 "" "**Read for this plan:** your calendar · the vault"
[ "$(key planned_day)" = False ] && ok "a note without planned-by (hand-written) is not a planned day" || no "a hand note counted"
note 2026-12-18 "planned-by: aios-today\n" "Nothing about sources here."
[ "$(key planned_day)" = False ] && ok "a /today note that names no sources is not a planned day" || no "a note without the sources line counted"
note 2026-12-18 "planned-by: aios-today\n" "**Read for this plan:** your calendar · Tasks · the vault · not connected: Slack"
note 2026-12-17 "planned-by: aios-today\n" "**Read for this plan:** the vault · not connected: your calendar"
[ "$(key planned_day)" = True ] && [ "$(key first_planned)" = 2026-12-17 ] && ok "a /today note naming its sources: setup complete, dated by the first one" || no "planned_day or first_planned wrong" "$(st)"

# ── it prints booleans and a date, nothing else ──────────────────────────────
OUT=$(st)
python3 - "$OUT" <<'PY' && ok "the output is exactly personalized, planned_day, first_planned: no name, no source, no text" || no "setup-state printed something else" "$OUT"
import json, re, sys
d = json.loads(sys.argv[1])
assert set(d) == {"personalized", "planned_day", "first_planned"}
assert isinstance(d["personalized"], bool) and isinstance(d["planned_day"], bool)
assert d["first_planned"] is None or re.fullmatch(r"\d{4}-\d{2}-\d{2}", d["first_planned"])
assert "Ana" not in sys.argv[1] and "calendar" not in sys.argv[1]
PY

# ── the guard: #390 must not move the App's gate ─────────────────────────────
CS="$ROOT/plugins/aios/commands/cold-start-interview.md"; TD="$ROOT/plugins/aios/commands/today.md"
s1=$(grep -n '^### Step 1 — Identity' "$CS" | cut -d: -f1); s2=$(grep -n '^### Step 2 — Declared context' "$CS" | cut -d: -f1); s10=$(grep -n '^### Step 10 ' "$CS" | cut -d: -f1)
[ -n "$s1" ] && [ -n "$s2" ] && [ -n "$s10" ] && [ "$s1" -lt "$s10" ] && [ "$s2" -lt "$s10" ] \
  && ok "the interview still writes the gate's evidence (Identity, about_me) before the first /today" || no "the gate's evidence moved after the first /today"
grep -q 'Write the plan to `01 - calendar/{YYYY-MM}/{today.s date YYYY-MM-DD}.md`' "$TD" && grep -q '"planned-by": "aios-today"' "$TD" \
  && ok "/today keeps the note's path and adds planned-by" || no "/today's note path or planned-by changed"
L=$(grep -n '^\*\*Read for this plan:\*\*' "$TD" | head -1 | cut -d: -f2-)
[ -n "$L" ] && ok "the sources line is a plain paragraph in the plan's template (not a list item, not a heading)" || no "the sources line is missing or not plain"
# The App's two placement rules (aios-app, 23:19): in the plan template, the sources line is plain text
# before the first plan heading, never a list item / never under "## Agents can handle", and never a
# level-2 heading that starts with a plan word.
python3 - "$TD" <<'PY' && ok "placement: the sources line is plain text before the plan's headings, never a list item, never under Agents can handle" || no "the sources line could be read as a list item or sit under Agents can handle"
import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
i = t.index("# {date} — Daily Plan"); tpl = t[i:i + 4000].split("\n")
idx = [n for n, l in enumerate(tpl) if "Read for this plan" in l]
assert len(idx) == 1, idx
line = tpl[idx[0]]
assert line.startswith("**Read for this plan:**"), line           # not "- ", "* ", "1. " or "> "
first_h2 = next(n for n, l in enumerate(tpl) if l.startswith("## "))
assert idx[0] < first_h2                                          # so it is under no section, Agents can handle included
PY
PLAN='Rhythm|Today I ship|Parking lot|Claude.s take|Agents can handle|Recommended next step'
grep -nE "^## *(Read for this plan|Sources)" "$TD" >/dev/null && no "placement: a sources heading exists" || \
  { grep -nE "^## " "$TD" | grep -i 'read for this plan' >/dev/null && no "placement: the sources line became a heading" \
    || ok "placement: the sources line is never a level-2 heading (so never one starting with a plan word: $PLAN)"; }
grep -q 'never its email address or calendar id' "$TD" && grep -q 'no URL, token, id or file path' "$TD" \
  && ok "/today names calendars by display name, never an address, id, URL or token" || no "the naming rule is missing"
grep -q 'python3 ~/aios/hooks/context/setup-state.py --json' "$CS" && grep -q 'Never say "set up" before a day is planned' "$CS" \
  && ok "the interview says 'setup complete' only after the planned day" || no "the interview can say done before a day is planned"
printf '\n-- %d passed, %d failed --\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
