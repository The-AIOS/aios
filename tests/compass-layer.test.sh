#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# The compass layer ships the METHOD, never one operator's answer — and stays
# silent until it has earned the right to speak.
#
# Two things make this suite necessary rather than decorative, and both are
# about what a well-meaning future edit will do:
#
# 1. THE DERIVATION EVIDENCE IS PRIVATE AND THE PROSE IS TEMPTING. This feature
#    was derived from one operator's vault — a named student's AI session, a
#    biography, corpus percentages, a purpose statement. Every one of those is
#    the kind of concrete detail that makes writing better, which is exactly why
#    it leaks. Canonical is authored from inside a live vault, so the leak is a
#    reflex, not a lapse. The test asserts the boundary the docs only state.
#
# 2. THE MECHANISM HAS A NEUROCHEMICAL NAME AND USING IT IS A TRAP. The two
#    layers ("what did I do" / "what did it mean") map onto well-known biology.
#    Naming that in operator-facing text turns a design into a lecture, invites
#    bad pop-science, and makes a claim about a person's body a vault has no
#    standing to make. The words are banned in shipped text and the ban needs a
#    guard, because every future author will independently rediscover them.
#
# The cold-start half is asserted too: State 0 must be SILENT. A version that
# prompts an operator to "set your purpose" has rebuilt the substitution
# heuristic as a feature, and it would pass every other check in this file.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }

SKILL=skills/aios/finding-your-why/SKILL.md
TODAY=plugins/aios/commands/today.md
CLOSE=plugins/aios/commands/close-day.md
[ -f "$SKILL" ] || { echo "::error::$SKILL missing"; exit 1; }

# Shipped operator-facing surfaces. CHANGELOG is excluded deliberately: it is a
# dated record of what changed and may legitimately describe provenance.
SURFACES="$SKILL $TODAY $CLOSE CLAUDE.md README.md"

echo "-- 1. no derivation evidence travelled (the private half stays private) --"
# Names and vault-specific artifacts from the derivation. Matched case-insensitively
# and word-anchored so an innocent substring can't fail the build.
# Private derivation evidence ONLY. Two deliberate exclusions, each learned by this
# check firing on healthy content the first time it ran:
#   * the framework author's public essay URL (chuycepeda.substack.com) ships in every
#     vault BY DESIGN and CLAUDE.md carries a comment saying so — matching a byline is
#     not matching private evidence, so the name is matched only when it is NOT that URL;
#   * `philosopher-oracle` was already in CLAUDE.md as an example of a brand-named
#     project in the naming convention. A pre-existing generic example is not a leak.
# And "arrival-fallacy" is deliberately ABSENT: § 5 REQUIRES that attribution near the
# borrowed line, so banning it here would have made two checks in this file contradict
# each other — one failing exactly when the other passed.
LEAKS='Zai|Zineb|Anna|Charly|refresh_chuy_corpus|BE-3|BE-6'
# Matched in two stages rather than with a negative lookahead: BSD grep has no -P,
# and a check that only runs on the maintainer's Linux CI is a check with a platform hole.
NAME_TOKEN='chuycepeda[a-z.]*'; NAME_EXCLUDE='chuycepeda.substack'
found=0
for f in $SURFACES; do
  [ -f "$f" ] || continue
  hits=$(grep -nEio "$LEAKS" "$f" 2>/dev/null | head -4)
  # the operator's name, but never the author's public essay URL
  # Portable: BSD grep (macOS) has no -P, so match the name then drop the byline URL.
  nm=$(grep -nio 'chuycepeda[a-z.]*' "$f" 2>/dev/null | grep -vi 'chuycepeda.substack' | head -2)
  [ -n "$nm" ] && hits="$hits
$nm"
  if [ -n "$hits" ]; then
    found=$((found+1)); printf '     LEAK in %s:\n' "$f"; printf '%s\n' "$hits" | sed 's/^/       /'
  fi
done
[ "$found" = "0" ] && ok "no operator-private names or vault-only artifacts in shipped text" \
  || no "$found shipped file(s) carry derivation evidence" "canonical ships the method; the vault keeps the proof. Relocate the evidence, keep the rule."

echo "-- 2. no corpus percentages or key numbers carried over --"
# The derivation cited one operator's measured shares (4.1% -> 1.5%) and target band.
numfound=0
for f in $SURFACES; do
  [ -f "$f" ] || continue
  h=$(grep -nE '\b(4\.1|2\.9|2\.2|1\.5)ance?%|\b(4\.1|2\.9|2\.2|1\.5)%|15–25%|15-25%' "$f" 2>/dev/null | head -2)
  [ -n "$h" ] && { numfound=$((numfound+1)); printf '     NUMBER in %s: %s\n' "$f" "$(printf '%s' "$h" | head -1 | cut -c1-90)"; }
done
[ "$numfound" = "0" ] && ok "no operator-specific measurements in shipped text" \
  || no "$numfound file(s) carry one operator's numbers" "a share target is that vault's instrument, not a framework constant"

echo "-- 3. the neurochemistry vocabulary is NOT in shipped text --"
chem=0
for f in $SURFACES; do
  [ -f "$f" ] || continue
  h=$(grep -nEio 'dopamine|serotonin|dopaminergic|serotonergic' "$f" 2>/dev/null | head -2)
  [ -n "$h" ] && { chem=$((chem+1)); printf '     %s: %s\n' "$f" "$(printf '%s' "$h" | head -1)"; }
done
[ "$chem" = "0" ] && ok "describes the behaviour, not the biology" \
  || no "$chem file(s) name the neurochemistry" "describe it as 'what did I do' vs 'what did it mean' — a vault has no standing to make a claim about someone's body"

echo "-- 4. CONTROL: the leak and vocabulary checks can actually fail --"
# Both greps above are the kind that pass vacuously if a pattern is wrong. Plant
# each defect in a fixture and require detection, or the three passes above are
# worth nothing.
T=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
printf 'A student named Zai said it best.\n' > "$T/leak.md"
printf 'This is the dopamine layer talking.\n' > "$T/chem.md"
printf 'Personal share fell to 1.5%% against a 15-25%% target.\n' > "$T/num.md"
grep -qEio "$LEAKS" "$T/leak.md" && ok "control: a planted name IS detected" || no "control failed: the leak pattern matches nothing" "the passes in §1 prove nothing"
printf 'This is what Chuycepeda decided about his own purpose.\n' > "$T/name.md"
grep -qio "$NAME_TOKEN" "$T/name.md" && ok "control: the operator's bare name IS detected" || no "control failed: the scoped name pattern matches nothing" "excluding the byline must not disarm the name check"
printf 'See https://chuycepeda.substack.com/p/x for the essay.\n' > "$T/url.md"
{ grep -io "$NAME_TOKEN" "$T/url.md" | grep -vi "$NAME_EXCLUDE" >/dev/null; } && no "control failed: the author's essay URL was flagged" "that URL ships by design; flagging it is the false positive this exclusion exists for" || ok "control: the author's public essay URL is NOT flagged"
grep -qEio 'dopamine|serotonin' "$T/chem.md" && ok "control: planted vocabulary IS detected" || no "control failed: the vocabulary pattern matches nothing" "the pass in §3 proves nothing"
grep -qE '\b1\.5%|15-25%' "$T/num.md" && ok "control: a planted measurement IS detected" || no "control failed: the number pattern matches nothing" "the pass in §2 proves nothing"

echo "-- 5. the map/compass line carries its provenance wherever it appears --"
# One of the two taglines is compressed from an outside source and must never
# appear bare; the other is ours and needs nothing.
bare=0
for f in $SURFACES; do
  [ -f "$f" ] || continue
  grep -qF 'destination on the map' "$f" 2>/dev/null || continue
  # the attribution must sit within the same paragraph-ish neighbourhood
  ctx=$(grep -A3 -B1 -F 'destination on the map' "$f" | tr '\n' ' ')
  case "$ctx" in
    *arrival-fallacy*|*provenance*|*attribution*|*Compressed*|*compressed*) ok "provenance attached in $f" ;;
    *) bare=$((bare+1)); no "the map/compass line appears bare in $f" "it is compressed from an outside framing — carry the attribution wherever it is quoted" ;;
  esac
done
[ "$bare" = "0" ] && [ "$PASS" -gt 0 ] && ok "no bare use of the borrowed line" || true

echo "-- 6. State 0 is SILENCE — no surface prompts for a purpose --"
# The failure this guards is a "set your purpose" nudge, which rebuilds the exact
# substitution heuristic the design rejects and would look like a helpful feature.
for f in "$TODAY" "$CLOSE"; do
  b=$(basename "$f")
  grep -qE 'no `?##? ?Compass`?|No `## Compass`|without a compass|No compass' "$f" 2>/dev/null \
    && ok "$b states the no-horizon behaviour explicitly" \
    || no "$b never says what to do when there is no compass" "silence has to be written down or it will be filled in"
done
for f in "$TODAY" "$CLOSE"; do
  b=$(basename "$f")
  if grep -qiE 'say nothing about purpose|no prompt, no placeholder|produces no output of any kind|exactly as before and say nothing' "$f" 2>/dev/null; then
    ok "$b instructs silence rather than a prompt"
  else
    no "$b does not instruct silence" "a 'set your purpose' nudge is the substitution heuristic shipped as a feature"
  fi
done

echo "-- 7. the gate is VARIATION, not elapsed time --"
# Asserted PER FILE, not across both. An earlier version passed either file, so
# deleting the gate from close-day — the surface that actually applies it — stayed
# green because the skill still described it. Found by mutation.
for f in "$CLOSE" "$SKILL"; do
  b=$(basename "$f")
  grep -qiE 'variation, not tenure|not from elapsed time|never from elapsed time' "$f" 2>/dev/null \
    && ok "$b states the gate as variation rather than tenure" \
    || no "$b does not state the variation gate" "a day-count gate offers a compass to someone with one project's evidence — and the invariant is then that project"
done
grep -qiE '3\+ distinct projects|2\+ domains' "$CLOSE" 2>/dev/null \
  && ok "the gate is concrete enough to compute from disk" \
  || no "the gate has no computable threshold" "a gate a session has to feel out will be crossed whenever the session is in the mood"

echo "-- 8. the compass cannot become a goal --"
if grep -qiE 'no checkbox|has no checkbox' "$SKILL" && grep -qiE 'no checkbox|nothing to advance' "$CLOSE" "CLAUDE.md" 2>/dev/null; then
  ok "the no-checkbox rule is stated where the compass is defined and where it is offered"
else
  no "the no-checkbox rule is missing from one of its two homes" "the moment a compass can be advanced it has become a goal, which is the thing it exists to sit above"
fi

echo "-- 9. a rejection is durable (the offer cannot loop) --"
if grep -qiE '90 days|do not re-offer|not re-asking|not re-asked' "$CLOSE" "$SKILL" 2>/dev/null; then
  ok "declining is recorded and not re-asked"
else
  no "nothing stops the offer repeating" "a warm offer made every month is a nag, and the operator already answered"
fi

echo "-- 10. the section is named Compass, and Horizon still means the daily-note section --"
# "Horizon" was the first choice and it was wrong for a checkable reason: this framework
# ALREADY has a Horizon — a carry-bearing daily-note section in /today, /7plan and
# /close-day, holding things that COMPLETE. And the idiom "on the horizon" means
# approaching. The one word chosen to mean "you never arrive" colloquially means
# "arriving soon". Renamed to Compass, which is the design's own metaphor and cannot be
# arrived at by definition.
grep -q '## Compass' "$SKILL" && ok "the skill names the section Compass" || no "the skill does not name the Compass section"
for f in "$TODAY" "$CLOSE" CLAUDE.md; do
  b=$(basename "$f")
  grep -q '`## Compass`' "$f" 2>/dev/null && ok "$b references \`## Compass\`" || no "$b does not reference the Compass section"
done
# The rename must NOT have eaten the pre-existing daily-note section. It did, on the
# first attempt — a blanket string replace hit three unrelated lines including a live
# daily-note heading. This is the guard for that.
grep -q 'Parking lot, Horizon' "$TODAY" && ok "the pre-existing daily-note Horizon section survived in today.md" \
  || no "today.md's daily-note Horizon reference was clobbered" "the rename must touch only the compass concept, never the carry-bearing section that shares the old name"
grep -q 'Horizon (this week)' "$TODAY" && ok "the daily-note Horizon heading survived" || no "the Horizon (this week) heading was clobbered"
grep -q 'Parking lot, Horizon' plugins/aios/commands/7plan.md && ok "7plan's daily-note Horizon reference survived" || no "7plan's Horizon reference was clobbered"

echo "-- 11. /7plan checks the bet against the compass, at weekly cadence --"
# 7plan already called itself "the compass-set for the week" before this feature existed
# — the concept reaching for a name. The bet is the largest destination the vault tracks,
# so it is the one place a bet/compass mismatch is both visible and still actionable.
SEVEN=plugins/aios/commands/7plan.md
grep -q 'Compass check' "$SEVEN" && ok "7plan carries the compass check" || no "7plan has no compass check" "the weekly bet is the largest destination tracked; nothing else can catch a bet that stopped expressing the compass"
grep -qiE 'omit this line entirely|otherwise omit' "$SEVEN" && ok "7plan omits it when there is no compass (State 0 silence holds here too)" \
  || no "7plan does not state the no-compass behaviour" "every surface must be silent in State 0, not just today and close-day"
grep -qiE '[Nn]ever resolve the mismatch by quietly editing the compass' "$SEVEN" \
  && ok "7plan forbids editing the compass to fit the bet" \
  || no "nothing stops the compass being edited to match the bet" "that inverts the hierarchy — the destination would be rewriting the direction"

echo "-- 12. no operator's machine name is baked into a shipped spec --"
# FORTRESS.md line ~91 already states the convention: "the mini" / "the secondary
# machine", and notes that operators may name their machines personally. Canonical's own
# command files were violating it — six instances of one operator's machine name, which
# also made the specs incoherent for a single-machine operator reading about a queue they
# do not have. USER.md § Remote machines is where a personal name belongs.
# Scoped to AIOS-AUTHORED text. skills/anthropic and skills/superpowers are vendored
# upstream and contain a fictional "Sarah Johnson" in Anthropic's own sample data —
# flagging that would be a false positive AND editing it would cross the vendored-content
# boundary in LICENSE-AUDIT.md. The first version of this check globbed '*.md' across the
# whole repo: 310 files, 163 of them vendored, and it would have reported those samples
# as leaks while taking long enough to look hung.
mach=0
for f in plugins/aios/commands/*.md skills/aios/*/SKILL.md CLAUDE.md README.md TOOLS.md CHEATSHEET.md FORTRESS.md SETUP.md; do
  [ -f "$f" ] || continue
  h=$(grep -noiE '\bsarah\b' "$f" 2>/dev/null | head -1)
  [ -n "$h" ] && { mach=$((mach+1)); printf '     MACHINE NAME in %s: %s\n' "$f" "$h"; }
done
[ "$mach" = "0" ] && ok "no personal machine name in AIOS-authored specs" \
  || no "$mach spec(s) name one operator's machine" "FORTRESS.md already says to write 'the secondary machine'; a personal name belongs in USER.md § Remote machines"
grep -qiE 'secondary machine|secondary-machine' "$CLOSE" && ok "close-day uses the generic form" || no "close-day does not use the generic machine form"

echo "-- 13. the growth.md seed DESCRIBES the compass but ships no empty section --"
# The operator asked whether the seed should carry a `## Compass` placeholder. It must not,
# and the reason is functional rather than stylistic: the presence of that heading IS the
# State-0/State-2 flag that /today, /close-day and /7plan read. Ship it empty and every
# fresh vault reports State 2 on day one — surfaces would link goals to an empty compass
# and the variation gate would be inverted from the first run. An empty placeholder is also
# the "set your purpose" nudge in passive form: a blank the operator feels invited to fill,
# which is exactly the substitution heuristic the design refuses.
SEED="vault/00 - notes/context/observed/growth.md"
if [ -f "$SEED" ]; then
  grep -qE '^## Compass' "$SEED" \
    && no "the growth.md seed ships a '## Compass' heading" "that heading is the state flag — an empty one puts every fresh vault into State 2 on its first run" \
    || ok "the seed ships no empty Compass section"
  grep -qi 'Compass' "$SEED" \
    && ok "the seed still DESCRIBES the compass (discoverable without a blank to fill)" \
    || no "the seed never mentions the compass" "a newcomer opening growth.md should learn the concept exists, just not be handed an empty field"
  grep -qiE 'no empty section|nothing to fill in|deliberately no' "$SEED" \
    && ok "the seed says the absence is deliberate" "so a tidy-minded operator does not add the heading themselves" \
    || no "the seed does not explain why there is no section" "an unexplained absence gets helpfully filled in by the next person who reads it"
else
  sk "growth.md seed check" "seed not present at $SEED. NOT a pass."
fi

echo "-- 14. State 2 requires CONTENT, not just a heading --"
# Hardening from the same question: a hand-added bare heading must not flip the state.
for f in "$TODAY" "$CLOSE" plugins/aios/commands/7plan.md; do
  b=$(basename "$f")
  grep -qiE 'with content under it|WITH CONTENT' "$f" 2>/dev/null \
    && ok "$b requires content under the heading" \
    || no "$b treats a bare heading as State 2" "someone will add the heading by hand; an empty compass must not switch the surfaces on"
done

echo "-- 15. the state probe is not the grep -c trap --"
# Found by dry-running the shipped action item against a live vault BEFORE merge, which is
# the entire reason that dry run happened. `grep -c` prints 0 AND exits non-zero on
# no-match, so the natural `grep -c … || echo 0` emits TWO values; a session comparing the
# result to "0" gets false and concludes a compass exists when none does — the gate
# inverted, silently, on every fresh vault. Same shape as antifragile #101: a fallback that
# makes "it found nothing" and "it failed" indistinguishable.
# Scoped to what a session would RUN — inside a bash code fence — never the whole file.
# Both files legitimately DISCUSS the trap in prose (the changelog explains why the probe
# changed; close-day warns the next author off it), and the first version of this check
# fired on those explanations: the guard-matches-its-own-documentation defect, reproduced
# in a check written the same day to prevent a different one. Extract the fence, then look.
for f in "$CLOSE" CHANGELOG.md; do
  b=$(basename "$f")
  fenced=$(awk '/^```bash/{f=1;next} /^```/{f=0} f' "$f" 2>/dev/null)
  if printf '%s' "$fenced" | grep "grep -c '\^## Compass'" >/dev/null; then
    no "$b RUNS a grep -c compass probe" "grep -c prints 0 and exits non-zero; a || fallback then emits two values and the state comparison silently yields the wrong answer"
  else
    ok "$b runs no grep -c probe (prose may discuss it)"
  fi
done
grep -qF 'never `grep -c`' "$CLOSE" && ok "close-day names the trap so it is not reintroduced" || no "close-day does not warn against grep -c" "the next author reaches for it first; the warning is the guard"

# The probe must actually work, both ways. Controls rather than assertions about text.
PROBE='/^## Compass/{f=1;next} f&&/^## /{exit} f&&NF{print "present";exit}'
TD=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }
printf '# Growth\n\n## Compass\n*gloss*\n\nYou make people capable.\n\n## Edges\n' > "$TD/full.md"
printf '# Growth\n\n## Compass\n\n## Edges\n' > "$TD/empty.md"
printf '# Growth\n\n## Edges\n' > "$TD/none.md"
[ "$(awk "$PROBE" "$TD/full.md")" = "present" ] && ok "probe: compass with content → present" || no "probe missed a real compass"
[ -z "$(awk "$PROBE" "$TD/empty.md")" ] && ok "probe: bare heading → absent (State 2 does not fire)" || no "probe treats an empty heading as a compass" "that is the placeholder failure the seed check also guards"
[ -z "$(awk "$PROBE" "$TD/none.md")" ] && ok "probe: no heading → absent" || no "probe found a compass in a file without one"
rm -rf "$TD"

echo "-- 16. the method says the tells are READ, not grepped --"
# Dry run against a mature vault: keyword searches for all three tells returned NOTHING,
# while profile.md carried the answer in its second paragraph as a named identity thread.
# Observed context is narrative about a person, not tagged evidence. A session that greps,
# finds nothing and concludes "insufficient evidence" has measured its own query.
grep -qiE 'READ, not grepped|not evidence of absence' "$SKILL" \
  && ok "the skill warns that an empty search is not absent evidence" \
  || no "the skill implies the tells are searchable" "a session will grep first, find nothing, and wrongly stay in State 0 on a vault full of evidence"

echo "-- 17. the once-only offer is not spent on a late catch-up close --"
# Operator-reported: some people avoid /close-day and only reach it when the next /today
# notices the previous day was never closed — which fires Skill(aios:close-day) in the
# MORNING, days late. That is the opposite of the reflective moment a once-only offer
# needs, and landing it there burns it permanently.
grep -qiE 'timely.{0,30}close|catch-up|catch up' "$CLOSE" \
  && ok "close-day distinguishes a timely close from a catch-up" \
  || no "close-day makes the offer on any close" "/today auto-fires close-day for a skipped day; the offer would arrive mid-morning, days late, once, and be spent"
grep -qiE 'do not record a decline|nothing was offered' "$CLOSE" \
  && ok "a skipped offer does not record a decline" "nothing was offered, so nothing was refused — recording one would silence it for 90 days" \
  || no "a deferred offer may be mistaken for a decline"
grep -qiE 'never receive the offer|never crosses this condition' "$CLOSE" \
  && ok "the limitation is stated rather than hidden by the silence" \
  || no "the never-closes case is silently unreachable" "a condition that can never be met must say so, or it reads as a working feature that simply never fires"

echo
echo "-- $PASS passed, $FAIL failed --"
[ "$FAIL" -eq 0 ]
