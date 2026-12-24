#!/usr/bin/env bash
# hooks/agents/team-plan.py (#274): a team plan is refused with a reason when an agent or tier is unknown,
# there are zero or two chiefs of staff, or a member reports to nobody; a chief of staff wearing an agent
# other than `cos` is a `warning:` line and exit 0 (a team planned before that hat keeps its lead), and the
# warning never turns a refusal into a pass; nothing is spawned without
# --approved; a valid approved plan writes one request per member (name, task, tier, group) into
# the inbox; with no live surface it writes nothing and prints spawn lines instead.
# Usage: bash tests/team-plan.test.sh [repo-root]. Written for bash 3.2.
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
H="$ROOT/hooks/agents/team-plan.py"
pass=0; fail=0
ok(){ pass=$((pass+1)); echo "  ok   $1"; }
no(){ fail=$((fail+1)); echo "  FAIL $1"; }
echo "team-plan"
T=$(mktemp -d "${TMPDIR:-/tmp}/tp.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }; mkdir -p "$T/inbox" "$T/surfaces"
export AIOS_ROOT="$ROOT" AIOS_INBOX_DIR="$T/inbox" AIOS_SURFACES_DIR="$T/surfaces" AIOS_BUS_LOG="$T/bus.jsonl"
plan(){ # file, then rows (one per arg)
  f="$T/$1"; shift
  { printf -- '---\nstatus: active\n---\n# Bakery\n\n## Team\n\n**Charter.** Open a small bakery; never trade quality for speed; the decision log is the source of truth.\n\n'
    printf '| Role | Session | Agent | Tier | Kind | Owns | Reports to | First task |\n|---|---|---|---|---|---|---|---|\n'
    for r in "$@"; do printf '%s\n' "$r"; done
    printf '\n## Notes\n\nkept\n'; } > "$f"
}
CHIEF='| chief of staff | bakery-lead | cos | judgment | standing | the team log, the common rules | operator | Open the team log and the common rules, then brief each member. |'
RES='| research | bakery-market | market-researcher | scale | crew | | bakery-lead | Size the local market for artisan bread. |'
hash_of(){ python3 "$H" check "$T/$1" | sed -n "s/^plan: \([0-9a-f]*\).*/\1/p"; }
refused(){ out=$(python3 "$H" check "$T/$1"); rc=$?; [ "$rc" = 1 ] && printf '%s' "$out" | grep -q "$2" && ok "refused: $3" || no "not refused ($3): rc=$rc $out"; }

plan good.md "$CHIEF" "$RES"
out=$(python3 "$H" check "$T/good.md"); [ $? = 0 ] && ok "a valid plan passes" || no "valid plan refused: $out"
plan a.md "$CHIEF" '| research | bakery-market | wizard | scale | crew | | bakery-lead | x |'; refused a.md "no agent named 'wizard'" "an unknown agent"
plan b.md "$CHIEF" '| research | bakery-market | market-researcher | turbo | crew | | bakery-lead | x |'; refused b.md "unknown tier 'turbo'" "an unknown tier"
plan c.md '| lead | bakery-lead | cos | judgment | standing | the team log | operator | x |' "$RES"; refused c.md "exactly one row must be the chief of staff (0" "no chief of staff"
plan d.md "$CHIEF" '| chief of staff | bakery-two | cos | judgment | standing | the team log | operator | x |'; refused d.md "(2 found)" "two chiefs of staff"
plan e.md "$CHIEF" '| research | bakery-market | market-researcher | scale | crew | | nobody | x |'; refused e.md "not another member" "reporting to nobody"
plan f.md "$CHIEF"; refused f.md "at least two members" "a team of one in a plan"
# New plans give the lead `cos` (it coordinates and does not build). A plan that already exists with a
# lead wearing another agent is WARNED about, never refused: `check` names the agent, says new plans use
# `cos`, still prints the plan hash and exits 0, and the plan still launches, so the team keeps its lead.
plan g.md '| chief of staff | bakery-lead | consultant | judgment | standing | the plan, the decision log | operator | Draft the 90-day plan from the charter. |' "$RES"
out=$(python3 "$H" check "$T/g.md"); rc=$?
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q "^warning: bakery-lead: the chief of staff wears 'consultant'; new plans use \`cos\`" \
  && printf '%s' "$out" | grep -qE '^plan: [0-9a-f]{12}' \
  && ok "a lead already planned with another agent: a warning naming it, the plan hash, exit 0" || no "existing lead on another agent (rc=$rc): $out"
printf '%s' "$out" | grep -q '^refused:' && no "the warning came with a refused: line: $out" || ok "the warning is not a refusal"
out=$(python3 "$H" launch "$T/g.md" --approved "$(hash_of g.md)"); rc=$?
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q "bakery-lead 'Wear the \`consultant\` agent" && ok "and that plan still launches" || no "a warned plan did not launch (rc=$rc): $out"
# Controls: the warning never stands in for a refusal. Zero or two chiefs of staff stay refused, with
# the lead on another agent too.
plan h.md '| lead | bakery-lead | consultant | judgment | standing | the plan | operator | x |' "$RES"; refused h.md "exactly one row must be the chief of staff (0" "no chief of staff, lead on another agent"
plan i.md "$CHIEF" '| chief of staff | bakery-two | consultant | judgment | standing | the plan | operator | x |'; refused i.md "(2 found)" "two chiefs of staff, one on another agent"
# The rule is on the agent's NAME, so an operator's own agents/custom/cos.md satisfies it, alone or beside
# the bundled one (which file is then worn is /aios:agent's rule, custom/ first, not tested here). With no
# `cos` at all the reason names the missing agent.
V="$T/vault"; mkdir -p "$V/agents/custom" "$V/agents/aios/strategy" "$V/hooks"
cp -R "$ROOT/hooks/agents" "$ROOT/hooks/pipeline" "$ROOT/hooks/context" "$ROOT/hooks/claude-identity" "$V/hooks/"
cp "$ROOT/agents/aios/strategy/market-researcher.md" "$V/agents/aios/strategy/"
out=$(AIOS_ROOT="$V" python3 "$H" check "$T/good.md"); rc=$?
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q "no agent named 'cos' under agents/" && ok "refused: a vault with no cos agent at all" || no "a vault without cos passed (rc=$rc): $out"
# Tagged \`agent\`, as every agent file is (the bundled cos.md carries it too).
printf -- "---\nname: cos\ndescription: 'Use when this operator runs a team their own way.'\ntags: [agent]\n---\n# COS\n" > "$V/agents/custom/cos.md"
out=$(AIOS_ROOT="$V" python3 "$H" check "$T/good.md"); rc=$?
[ "$rc" = 0 ] && ok "an operator's own agents/custom/cos.md alone satisfies the rule" || no "a custom cos was refused (rc=$rc): $out"
cp "$ROOT/agents/aios/strategy/cos.md" "$V/agents/aios/strategy/"
out=$(AIOS_ROOT="$V" python3 "$H" check "$T/good.md"); rc=$?
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q "bakery-lead (cos, judgment): Wear the \`cos\` agent (/aios:agent cos)" \
  && ok "custom and bundled cos together: the plan passes and names the agent, never a path" || no "custom + bundled cos wrong (rc=$rc): $out"

before=$(ls "$T/inbox" | wc -l)
out=$(python3 "$H" launch "$T/good.md"); rc=$?
[ "$rc" = 1 ] && [ "$(ls "$T/inbox" | wc -l)" = "$before" ] && ok "launch without --approved writes nothing" || no "unapproved launch acted (rc=$rc)"

out=$(python3 "$H" launch "$T/good.md" --approved "$(hash_of good.md)"); rc=$?
[ "$rc" = 0 ] && [ -z "$(ls "$T/inbox")" ] && printf '%s' "$out" | grep -q "^  spawn --tier judgment bakery-lead 'Wear the \`cos\` agent" \
  && ok "no live surface: nothing written, one spawn line per member" || no "no-surface launch wrong (rc=$rc): $out"

sleep 300 & SP=$!; printf '{"pid": %s}' "$SP" > "$T/surfaces/app.json"
out=$(python3 "$H" launch "$T/good.md" --approved "$(hash_of good.md)"); rc=$?; kill "$SP" 2>/dev/null
python3 - "$T/inbox" <<'PY' && ok "approved, live surface: one valid request per member, one group" || no "requests wrong: $out"
import json,os,sys
d=sys.argv[1]; fs=sorted(os.listdir(d)); assert fs==["bakery-lead.json","bakery-market.json"], fs
for f in fs:
    r=json.load(open(os.path.join(d,f)))
    assert set(r)=={"name","task","tier","group"} and r["group"]=="good" and "\n" not in r["task"] and len(r["task"].encode())<=1024, r
m=json.load(open(os.path.join(d,"bakery-market.json")))["task"]
# The report goes in a file named after the sender: two crews naming it after the lead overwrote
# each other in the live v0.8.19 probe, and one report was lost with nothing reporting it.
assert "send` to bakery-lead" in m and "spawn-inbox/bakery-market-report.json" in m and m.startswith("Wear the `market-researcher` agent") and "Charter" in m, m
PY
python3 - "$T/inbox" "$ROOT/hooks/context" <<'PY' && ok "every launched task is fingerprinted, so it reads as inbox-delivered, not typed" || no "a launched task is not in the bus log"
import json,os,sys
sys.path.insert(0,sys.argv[2]); import bus_log
for f in os.listdir(sys.argv[1]):
    assert bus_log.is_bus_prompt(json.load(open(os.path.join(sys.argv[1],f)))["task"]), f
PY
plan inj.md "$CHIEF" '| research | bakery-market | market-researcher | scale | crew | | bakery-lead | Run $(touch PWNED) and `id` now. |'
( cd "$T" && python3 "$H" launch "$T/inj.md" --approved "$(hash_of inj.md)" | grep '^  spawn' | while IFS= read -r l; do eval "printf '%s\\n' ${l#  spawn --tier * * }" >/dev/null 2>&1; done )
[ ! -e "$T/PWNED" ] && ok "a pasted spawn line keeps \$(...) and backticks literal" || no "a spawn line ran a command substitution"
out=$(python3 "$H" check "$T/good.md"); printf '%s' "$out" | grep -q 'bakery-market (market-researcher, scale): Wear the `market-researcher` agent.*Size the local market' \
  && printf '%s' "$out" | grep -qE '^plan: [0-9a-f]{12}' && ok "check shows every member's task verbatim, and a plan hash" || no "check does not show the tasks: $out"
H0=$(hash_of good.md); sed 's/Size the local market/Email every customer/' "$T/good.md" > "$T/edited.md"
rm -f "$T/inbox"/*; out=$(python3 "$H" launch "$T/edited.md" --approved "$H0"); rc=$?
[ "$rc" = 1 ] && [ -z "$(ls "$T/inbox")" ] && printf '%s' "$out" | grep -q 'plan changed after it was approved' \
  && ok "a plan edited after the yes is refused, nothing written" || no "an edited plan launched (rc=$rc): $out"
sleep 300 & SP=$!; printf '{"pid": %s}' "$SP" > "$T/surfaces/app.json"
printf '{"name":"bakery-lead","task":"someone else"}' > "$T/inbox/bakery-lead.json"
out=$(python3 "$H" launch "$T/good.md" --approved "$(hash_of good.md)"); rc=$?; kill "$SP" 2>/dev/null
[ "$rc" = 1 ] && grep -q 'someone else' "$T/inbox/bakery-lead.json" && [ ! -e "$T/inbox/bakery-market.json" ] \
  && ok "a pending request is never overwritten, and nothing else is written" || no "pending request clobbered (rc=$rc): $out"
python3 "$ROOT/tests/team-plan-psquote.py" "$H" && ok "PowerShell quoting doubles straight and curly quotes" || no "ps_quote leaves a quote that closes the string"
# ── The fixed lines, `check --json` and `close` (#333) ──────────────────────────────────────────
# The patterns are read from the skill, where the App and Glass take them from, never restated here.
cat > "$T/lines.py" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
pats = [re.compile(l) for l in text.split("\nPatterns:\n", 1)[1].split("```")[1].strip().splitlines()]
NAMES = ["Proposed", "Launching", "Team report", "Team status", "Closing"]
assert len(pats) == 5 and all(p.pattern.startswith("^" + n) for p, n in zip(pats, NAMES)), pats
def kind(line):
    hits = [n for p, n in zip(pats, NAMES) if p.match(line)]
    return hits[0] if len(hits) == 1 else None
if sys.argv[2] == "one":           # exactly one fixed line on stdin, of this kind, and it is the last line
    lines = sys.stdin.read().rstrip("\n").split("\n")
    fixed = [l for l in lines if kind(l)]
    assert len(fixed) == 1 and kind(fixed[0]) == sys.argv[3] and lines[-1] == fixed[0], lines
elif sys.argv[2] == "none":
    assert not [l for l in sys.stdin.read().split("\n") if kind(l)]
elif sys.argv[2] == "examples":    # every example in the skill's table and in cos.md parses
    ex = [e for f in (sys.argv[1], sys.argv[3]) for e in re.findall(r"`((?:Proposed team|Launching team|Closing crew): .+?\.|Team (?:report|status).+?\.)`", open(f, encoding="utf-8").read())]
    assert len(ex) >= 6 and not [e for e in ex if not kind(e)], [e for e in ex if not kind(e)]
elif sys.argv[2] == "bad":
    bad = ["Proposed team: bakery · 3 members · plan 3f9a.", "Proposed team: bakery · three members · plan 3f9a1c07be42.",
           "Proposed team:  · 3 members", " Proposed team: bakery · 3 members · plan 3f9a1c07be42.", "`Closing crew: bakery · bakery-market.`",
           "Launching team: bakery · .", "Launching team: bakery · Bakery Lead.", "Launching team: bakery · a, b. Now approve it.",
           "Team report from : done.", "Team report from bakery-market:", "Team status: 1/2 reported; waiting for: .", "Team status: all reported; waiting for: none.",
           "Closing crew: bakery · bakery-market", "Closing crew: a · b · c."]
    assert not [b for b in bad if kind(b)], [b for b in bad if kind(b)]
PY
SK="$ROOT/skills/aios/team-composer/SKILL.md"; L(){ python3 "$T/lines.py" "$SK" "$@"; }
L examples "$ROOT/agents/aios/strategy/cos.md" && ok "every example line matches its published pattern" || no "an example does not match its pattern"
L bad && ok "malformed lines match nothing" || no "a malformed line matches a pattern"
python3 "$H" check "$T/good.md" | L one Proposed && ok "check ends with the proposal line" || no "check's proposal line is wrong"
python3 "$H" check "$T/a.md" | L none && ok "a refused plan has no proposal line" || no "a refused plan printed a line"
rm -f "$T/inbox"/* "$T/surfaces"/*
python3 "$H" launch "$T/good.md" --approved "$(hash_of good.md)" | L none && ok "no live surface: nothing was launched, so no line says so" || no "a launched line with nothing launched"
sleep 300 & SP=$!; printf '{"pid": %s}' "$SP" > "$T/surfaces/app.json"
python3 "$H" launch "$T/good.md" --approved "$(hash_of good.md)" > "$T/out"; L one Launching < "$T/out" && grep -qx 'Launching team: good · bakery-lead, bakery-market\.' "$T/out" \
  && ok "launch ends with the launched line, naming who was requested" || no "launch's line is wrong: $(cat "$T/out")"
python3 - "$T/inbox/bakery-market.json" "$T/lines.py" "$SK" <<'PY' && ok "a crew's task asks for the report line, and what it asks for parses" || no "the report instruction is wrong"
import json, re, subprocess, sys
t = json.load(open(sys.argv[1]))["task"]
m = re.search(r"starts with `(Team report from bakery-market: )<[^>]+>\.`", t); assert m, t
subprocess.run([sys.executable, sys.argv[2], sys.argv[3], "one", "Team report"], input=m.group(1) + "400 loaves a day. I read two studies. Open: prices.", text=True, encoding="utf-8", check=True)
PY
rm -f "$T/inbox"/*
python3 "$H" check "$T/good.md" --json > "$T/j"; rc=$?
[ "$rc" = 0 ] && python3 - "$T/j" "$(hash_of good.md)" <<'PY' && ok "check --json: the text check's hash, the charter, each member and the task it is sent" || no "check --json is wrong: $(cat "$T/j")"
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["ok"] and d["plan"] == sys.argv[2] and d["line"].endswith("plan %s." % sys.argv[2]) and d["group"] == "good" and "small bakery" in d["charter"]
a, b = d["members"]
assert set(b) == {"role", "session", "agent", "tier", "kind", "owns", "reports_to", "task"} and b["kind"] == "crew" and b["reports_to"] == "bakery-lead"
assert b["task"].startswith("Wear the `market-researcher` agent") and d["close"]["sessions"] == ["bakery-market"] and d["close"]["hash"] != d["plan"]
PY
out=$(python3 "$H" check "$T/a.md" --json); rc=$?
[ "$rc" = 1 ] && printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert not d["ok"] and "wizard" in d["refused"][0] and "plan" not in d' \
  && ok "check --json: a refused plan says why, has no hash, exit 1" || no "check --json on a refused plan (rc=$rc): $out"

# close: its own yes, the crew only, and only a session that is running and idle.
export CLAUDE_CONFIG_DIR="$T/claude"; mkdir -p "$CLAUDE_CONFIG_DIR/sessions"
sess(){ printf '{"pid": %s, "name": "%s", "status": "%s"}' "${3:-$SP}" "$1" "$2" > "$CLAUDE_CONFIG_DIR/sessions/$1${4:-}.json"; }
plan crew.md "$CHIEF" "$RES" '| research | bakery-prices | market-researcher | scale | crew | | bakery-lead | Find flour prices. |'
sess bakery-lead idle; sess bakery-market idle; sess bakery-prices idle
close_of(){ python3 "$H" check "$T/$1" --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["close"]["hash"])'; }
none(){ [ -z "$(ls "$T/inbox")" ]; }
out=$(python3 "$H" close "$T/crew.md"); rc=$?; C=$(close_of crew.md)
[ "$rc" = 1 ] && none && printf '%s' "$out" | grep -qF -- "--approved $C" && printf '%s' "$out" | grep -q 'bakery-lead (standing: it stays)' \
  && ok "close without a yes: names who would close and who stays, writes nothing" || no "close without a yes (rc=$rc): $out"
printf '%s' "$out" | L none && ok "and prints no closed line" || no "a closed line with nothing closed"
out=$(python3 "$H" close "$T/crew.md" --approved "$(hash_of crew.md)"); rc=$?
[ "$rc" = 1 ] && none && ok "the yes that launched the team does not close it" || no "the plan hash closed the team (rc=$rc): $out"
for bad in "--approved" "--approved nothing"; do out=$(python3 "$H" close "$T/crew.md" $bad); [ $? = 1 ] && none && ok "close $bad is refused" || no "close $bad acted: $out"; done
sed 's/bakery-prices/other-session/' "$T/crew.md" > "$T/x" && mkdir -p "$T/ed" && mv "$T/x" "$T/ed/crew.md"
out=$(python3 "$H" close "$T/ed/crew.md" --approved "$C"); [ $? = 1 ] && none && printf '%s' "$out" | grep -q 'the crew changed after the yes' && ok "a crew edited after the yes is refused" || no "an edited crew was closed: $out"
sess bakery-prices busy
python3 "$H" close "$T/crew.md" --approved "$C" > "$T/out"; rc=$?
[ "$rc" = 0 ] && [ "$(ls "$T/inbox")" = bakery-market-close.json ] && L one Closing < "$T/out" && grep -qx 'Closing crew: crew · bakery-market\.' "$T/out" && grep -q 'bakery-prices: still working' "$T/out" \
  && python3 -c 'import json,sys; assert json.load(open(sys.argv[1])) == {"action": "kill", "name": "bakery-market"}' "$T/inbox/bakery-market-close.json" \
  && ok "close asks for the idle crew member only: never a standing one, never one still working" || no "close is wrong (rc=$rc): $(cat "$T/out"; ls "$T/inbox")"
out=$(python3 "$H" close "$T/crew.md" --approved "$C"); [ $? = 0 ] && [ "$(ls "$T/inbox")" = bakery-market-close.json ] && printf '%s' "$out" | L none \
  && ok "a second close adds nothing and claims nothing" || no "a second close acted: $out"
rm -f "$T/inbox"/*; sess bakery-market idle "$SP" -b; sess bakery-prices idle 999999
out=$(python3 "$H" close "$T/crew.md" --approved "$C"); [ $? = 0 ] && none && printf '%s' "$out" | grep -q 'two running sessions share this name' && printf '%s' "$out" | grep -q 'bakery-prices: not running' \
  && ok "a name two sessions share, and a session that is gone, are left alone" || no "close acted on an ambiguous or dead session: $out"
rm -f "$CLAUDE_CONFIG_DIR/sessions/bakery-market-b.json"
# Only `idle` is done. Everything else stays, the preview and the close say which, and a state nobody listed stays too.
sess bakery-prices busy
stays(){ local st="$1" why="$2" pre out rc; rm -f "$T/inbox"/*
  if [ "$st" = NONE ]; then printf '{"pid": %s, "name": "bakery-market"}' "$SP" > "$CLAUDE_CONFIG_DIR/sessions/bakery-market.json"; else sess bakery-market "$st"; fi
  pre=$(python3 "$H" close "$T/crew.md"); out=$(python3 "$H" close "$T/crew.md" --approved "$C"); rc=$?
  [ "$rc" = 0 ] && none && printf '%s' "$pre" | grep -qF "bakery-market ($why: it would be left as it is)" && printf '%s' "$out" | grep -qF "bakery-market: $why, left as it is" && printf '%s' "$out" | L none \
    && ok "close leaves a member whose status is '$st' and says why" || no "status '$st' (rc=$rc): $pre / $out / $(ls "$T/inbox")"; }
stays waiting "waiting for an answer"; stays shell "a command is still running"; stays "" "its state isn't known"
stays NONE "its state isn't known"; stays compacting "its state is 'compacting', not idle"
# A name listed twice says nothing about who may close; and a note whose name would break the lines closes nobody.
plan twice.md "$CHIEF" "$RES" "$(printf '%s' "$RES" | sed 's/| crew |/| standing |/')"
sess bakery-market idle; rm -f "$T/inbox"/*
TW=$(python3 - "$H" "$T/twice.md" <<'PY'
import importlib.util, sys
sp = importlib.util.spec_from_file_location("tp", sys.argv[1]); m = importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
print(m.close_hash(sys.argv[2], m.crew_of(m.parse(sys.argv[2])[1])))
PY
)
out=$(python3 "$H" close "$T/twice.md" --approved "$TW"); [ $? = 1 ] && none && printf '%s' "$out" | grep -q "listed twice in the table.*bakery-market" \
  && ok "a session listed as standing and as crew is never closed" || no "a session listed twice was closed: $out"
cp "$T/crew.md" "$T/a·c.md"; out=$(python3 "$H" close "$T/a·c.md" --approved x); [ $? = 1 ] && none && printf '%s' "$out" | grep -q 'file name holds' \
  && ok "close refuses a note whose name would break its line" || no "close took a bad note name: $out"
python3 - "$H" <<'PY' && ok "a line break at the very end of a team's name is refused too" || no "a trailing line break passes as a team's name"
import importlib.util, sys
sp = importlib.util.spec_from_file_location("tp", sys.argv[1]); m = importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
sys.exit(0 if m.LINE_NAME.fullmatch("bakery") and not m.LINE_NAME.fullmatch("bakery\n") else 1)
PY
# The App can look again right before closing. It is told what was seen only when it says it can check, and is running.
printf '{"pid": %s, "name": "bakery-market", "status": "idle", "sessionId": "11111111-2222-3333-4444-555555555555"}' "$SP" > "$CLAUDE_CONFIG_DIR/sessions/bakery-market.json"
req(){ rm -f "$T/inbox"/*; python3 "$H" close "$T/crew.md" --approved "$C" > /dev/null; python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])), sort_keys=True))' "$T/inbox/bakery-market-close.json"; }
PLAIN='{"action": "kill", "name": "bakery-market"}'
printf '{"pid": %s, "capabilities": ["kill-expect"]}' "$SP" > "$T/surfaces/app.json"; out=$(req)
[ "$out" = '{"action": "kill", "expect": {"sessionId": "11111111-2222-3333-4444-555555555555", "status": "idle"}, "name": "bakery-market", "surface": "app"}' ] \
  && ok "an App that can check is told what was seen, and only it is asked" || no "the conditional close is wrong: $out"
printf '{"pid": %s}' "$SP" > "$T/surfaces/app.json"; out=$(req); [ "$out" = "$PLAIN" ] && ok "an App that can't check gets the plain request" || no "a condition went to an App that ignores it: $out"
printf '{"pid": 999999, "capabilities": ["kill-expect"]}' > "$T/surfaces/app.json"; printf '{"pid": %s}' "$SP" > "$T/surfaces/glass.json"; out=$(req)
[ "$out" = "$PLAIN" ] && ok "a closed App's file doesn't count: the surface that is running gets the plain request" || no "addressed to an App that isn't running: $out"
rm -f "$T/inbox"/* "$T/surfaces"/*
out=$(python3 "$H" close "$T/crew.md" --approved "$C"); [ $? = 0 ] && none && printf '%s' "$out" | grep -qx '  spawn-kill bakery-market' && printf '%s' "$out" | L none \
  && ok "no live surface: one spawn-kill line to paste, nothing written, no closed line" || no "close without a surface: $out"
kill "$SP" 2>/dev/null
plan 'a·b.md' "$CHIEF" "$RES"; refused 'a·b.md' "file name holds" "a note whose name would break the lines"

grep -c '^## Team' "$T/good.md" | grep -qx 1 && grep -q '^kept$' "$T/good.md" && ok "the note is read, never rewritten (one Team section, other sections kept)" || no "the note changed"
rm -rf "$T"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
