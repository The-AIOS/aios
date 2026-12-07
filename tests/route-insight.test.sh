#!/usr/bin/env bash

# ── Resolve a python that RUNS (Windows) ─────────────────────────────────────
# On Windows `python3` is a Microsoft Store App Execution Alias: a real file on
# PATH that satisfies every existence probe, exits 49 and produces nothing. A
# test that shells out to it does not fail for its own reason — it fails, or
# worse reports a CONTROL as inconclusive, for an environmental one. Same probe
# hooks/claude-identity/claude-identity.sh and mcps/setup.sh already use.
# $PYBIN is used UNQUOTED so `py -3` word-splits.
PYBIN=""
for _cand in python3 python "py -3"; do
  if $_cand -c 'import sys' >/dev/null 2>&1; then PYBIN="$_cand"; break; fi
done
if [ -z "$PYBIN" ]; then
  echo "SKIP: no working Python found (tried python3, python, py -3)" >&2
  exit 0
fi

# route-insight.test.sh — entry excision across BOTH supported styles.
#
# Regression origin: `hooks/vault/route-insight.py` matched only `### ` headings, but a
# session-insights buffer that follows the documented lifecycle naturally becomes
# top-level `- **…**` bullets with indented facets. The tool therefore matched
# nothing and exited 2 — which reads as "nothing to do", not "I cannot see your
# data" — so BOTH of /close-day's compounding steps silently did nothing.
# Reported by an operator, 2026-08-08. Invisible from the author's vault,
# whose buffer uses headings.
#
# Scenarios 1 and 2 MUST fail (exit 2) against the pre-fix implementation.

set -uo pipefail
TOOL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/hooks/vault/route-insight.py"
PASS=0; FAIL=0
ok(){ printf '  ok   %s\n' "$1"; PASS=$((PASS+1)); }
no(){ printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; FAIL=$((FAIL+1)); }

tmp(){ mktemp "${TMPDIR:-/tmp}/ri-XXXXXX"; }

fixture_bullets(){ cat > "$1" <<'EOF'
## Reinforced

- **Alpha entry — the one to keep** (reinforced — 2026-07-01)
  - first facet of alpha
  - second facet of alpha

<!-- ROUTED 2026-07-02: something → [[patterns]] -->

- **Bravo entry — the excision target** (new — 2026-08-01)
  - bravo facet one
  - bravo facet two

- **Charlie entry — also kept** (new — 2026-08-02)
  - charlie facet

## Emerging
EOF
}

# ── 1. bullet excision carries its indented facets, leaves neighbours intact ──
f=$(tmp); fixture_bullets "$f"
out=$($PYBIN "$TOOL" "$f" --match "Bravo entry" --marker "<!-- ROUTED: bravo -->" 2>&1); rc=$?
if [ $rc -ne 0 ]; then no "1 bullet excision" "exit $rc — $out"
elif grep -q "bravo facet" "$f"; then no "1 bullet excision" "orphaned facet left behind"
elif ! grep -q "Alpha entry" "$f" || ! grep -q "Charlie entry" "$f"; then no "1 bullet excision" "collateral loss"
elif ! grep -q "ROUTED: bravo" "$f"; then no "1 bullet excision" "marker did not land"
else ok "1 bullet excision carries facets, neighbours intact"; fi

# ── 2. the file-level comment between entries must survive ──
f=$(tmp); fixture_bullets "$f"
before=$(grep -c '<!--' "$f")
$PYBIN "$TOOL" "$f" --match "Bravo entry" --marker "<!-- ROUTED: bravo -->" >/dev/null 2>&1
after=$(grep -c '<!--' "$f")
[ "$after" -eq $((before+1)) ] \
  && ok "2 file-level <!-- --> trail line preserved (marker adds exactly 1)" \
  || no "2 comment preservation" "was $before, now $after (expected $((before+1)))"

# ── 3. last bullet before a section heading stops at the heading ──
f=$(tmp); fixture_bullets "$f"
out=$($PYBIN "$TOOL" "$f" --match "Charlie entry" --marker "<!-- ROUTED: charlie -->" 2>&1); rc=$?
if [ $rc -ne 0 ]; then no "3 last-bullet-before-heading" "exit $rc — $out"
elif ! grep -q "^## Emerging" "$f"; then no "3 last-bullet-before-heading" "ate the section heading"
elif grep -q "charlie facet" "$f"; then no "3 last-bullet-before-heading" "orphaned facet"
else ok "3 last bullet stops at the section heading"; fi

# ── 4. BACK-COMPAT: a ### entry whose body contains bullets is not truncated ──
f=$(tmp); cat > "$f" <<'EOF'
## Emerging

### Delta heading entry — the target (new — 2026-08-03)
Prose line under the heading.
- a bullet that is BODY, not a boundary
- another body bullet
Closing prose of delta.

### Echo heading entry — kept (new — 2026-08-04)
Echo body.
EOF
out=$($PYBIN "$TOOL" "$f" --match "Delta heading" --marker "<!-- ROUTED: delta -->" 2>&1); rc=$?
if [ $rc -ne 0 ]; then no "4 ### back-compat" "exit $rc — $out"
elif grep -q "body bullet" "$f" || grep "Closing prose of delta" "$f" >/dev/null; then
  no "4 ### back-compat" "a body bullet truncated the entry — back half orphaned"
elif ! grep -q "Echo heading entry" "$f"; then no "4 ### back-compat" "ate the next entry"
else ok "4 ### entry keeps bullet-containing body (no orphan)"; fi

# ── 5. refusal paths still refuse ──
f=$(tmp); fixture_bullets "$f"; cp "$f" "$f.orig"
$PYBIN "$TOOL" "$f" --match "nonexistent zzz" >/dev/null 2>&1; rc_none=$?
$PYBIN "$TOOL" "$f" --match "entry" >/dev/null 2>&1; rc_many=$?
if [ $rc_none -eq 2 ] && [ $rc_many -eq 2 ] && cmp -s "$f" "$f.orig"; then
  ok "5 refuses on 0 and on >1 match, file untouched"
else no "5 refusal paths" "no-match rc=$rc_none ambiguous rc=$rc_many (both must be 2), file changed=$(cmp -s "$f" "$f.orig" && echo no || echo YES)"; fi

# ─────────────────────────────────────────────────────────────────────────────
# FIELD REPORT 2026-08-28 — excising the LAST entry of a section took the file tail
#
# Reported with an executed repro: the caps line, the `---` and the `**See also:**`
# footer were all removed, exit 0, `✓ excised` printed. Silent loss.
#
# Cause: find_entry's `end` defaulted to len(lines) and was only corrected by three
# enumerated terminators (heading / top-level bullet / HTML comment). The last entry
# in a list has no next, so none matched and the scan ran to EOF. The docstring's own
# stated goal — "neighbouring file-level comments are not swallowed" — was the one
# broken, because the design was written against neighbours with no case for the edge.
#
# Why the existing validator could not catch it: its truncation guard compares
# `lines[end:]` against `new_lines[head:]` — the SAME `end` on both sides. With end
# at EOF both slices are empty and it passes. A check scoped by the value under
# suspicion cannot test that value.
# ─────────────────────────────────────────────────────────────────────────────
t=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }
cat > "$t/last.md" <<'EOF'
## Emerging

- First entry — not the one being excised
- Second entry, the LAST bullet in this section

_Caps: Emerging ≤10 (today 2), Reinforced ≤5 (today 0)._

---

**See also:** [[a]] · [[b]] · [[c]]
EOF
cp "$t/last.md" "$t/last.before"
out=$($PYBIN "$TOOL" "$t/last.md" --match "Second entry" --marker "<!-- routed: test -->" 2>&1); rc=$?
if [ "$rc" -ne 0 ] && diff -q "$t/last.before" "$t/last.md" >/dev/null 2>&1; then
  ok "last-in-section entry: REFUSES and leaves the file byte-identical"
else
  no "last-in-section entry was excised (rc=$rc) — the file tail is at risk"
fi
case "$out" in
  *"_Caps:"*) ok "the refusal NAMES the lines it would have deleted" ;;
  *) no "the refusal does not name what it protected" "a refusal you cannot act on is a wall" ;;
esac

# the ordinary path must be untouched by the fix
cp "$t/last.before" "$t/last.md"
$PYBIN "$TOOL" "$t/last.md" --match "First entry" --marker "<!-- routed: test -->" >/dev/null 2>&1
if grep -q '^\*\*See also:' "$t/last.md" && grep -q '^_Caps:' "$t/last.md" && ! grep -q 'First entry' "$t/last.md"; then
  ok "a NON-last entry still excises cleanly, footer intact"
else
  no "the fix broke the ordinary excision path"
fi

# any heading level terminates — `#### ` was absent from the original list and exists
# in the live corpus (business.md carries 10), so a bullet before one over-extended.
cat > "$t/h4.md" <<'EOF'
## Section

- Only entry here

#### A deeper heading

- Belongs to the deeper heading
EOF
$PYBIN "$TOOL" "$t/h4.md" --match "Only entry here" --marker "<!-- routed: test -->" >/dev/null 2>&1
if grep -q '^#### A deeper heading' "$t/h4.md" && grep -q 'Belongs to the deeper' "$t/h4.md"; then
  ok "an h4 heading terminates a bullet entry (the gap found while fixing the edge case)"
else
  no "an h4 heading does not terminate — content past it was swallowed"
fi
rm -rf "$t"


echo "── a MIXED section: routing a heading entry must not take the bullet entries after it ──"
# route-insight ended a heading entry only at the next heading, so in a section holding a
# `### ` entry followed by bullet entries, routing the heading entry excised every bullet
# entry with it — data loss that reported "ok". The shared rule (buffer-status.py agrees):
# a top-level bullet carrying its OWN class:/first-seen:/route: field is the next entry; an
# evidence list without fields stays part of the heading entry, blank line or not.
m="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }
{ echo "## Emerging"; echo; echo "### the heading entry"; echo '`class: behavioural` · `route: patterns.md`'; echo "body"; echo
  for i in 1 2 3; do echo "- **(2026-09-0$i)** bullet entry $i"; echo '  `class: behavioural` · `route: patterns.md`'; echo; done
  echo "## Reinforced"; echo; } > "$m/mix.md"
$PYBIN "$TOOL" --match "the heading entry" "$m/mix.md" >/dev/null 2>&1
n=$(grep -c 'bullet entry' "$m/mix.md")
{ ! grep -q 'the heading entry' "$m/mix.md" && [ "$n" -eq 3 ]; } && ok "routing the heading entry kept all 3 bullet entries" \
  || no "routing a heading entry in a mixed section removed bullet entries" "bullet entries left: $n of 3"
{ echo "## Emerging"; echo; echo "### entry with evidence"; echo '`class: behavioural` · `route: patterns.md`'; echo "body"; echo
  echo "- evidence one"; echo "- evidence two"; echo; echo "### the next entry"; echo '`class: method` · `route: antifragile.md`'; echo "## Reinforced"; echo; } > "$m/ev.md"
$PYBIN "$TOOL" --match "entry with evidence" "$m/ev.md" >/dev/null 2>&1
{ ! grep -q 'evidence one' "$m/ev.md" && grep -q 'the next entry' "$m/ev.md"; } && ok "control: an entry's own evidence list (after a blank line) is removed with it" \
  || no "control: evidence list handling wrong" "$(grep -c evidence "$m/ev.md") evidence lines left"
rm -rf "$m"

echo "── routing several entries within one second keeps every backup ──"
# The backup is named from the file's mtime at one-second resolution. A close that routes
# several entries in a row rewrites the file within the same second each time, so every later
# backup took the previous one's name and replaced it: only the last pre-image survived, and
# the first one — the only copy holding everything routed away — was gone. Pinning the mtime
# before each run makes that collision deterministic instead of timing-dependent.
d="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; f="$d/si.md"; fixture_bullets "$f"
for who in Alpha Bravo Charlie; do
  touch -t 202601011200.00 "$f"
  $PYBIN "$TOOL" "$f" --match "$who entry" --marker "<!-- ROUTED: $who -->" >/dev/null 2>&1 \
    || no "routing $who for the backup scenario" "the tool failed; the backup checks below mean nothing"
done
nb=$(ls "$d" | grep -c 'routebak-')
[ "$nb" -eq 3 ] && ok "three routings in one second leave three backups" \
  || no "three routings in one second leave three backups" "found $nb — a later backup overwrote an earlier one"
grep -l 'first facet of alpha' "$d"/si.md.routebak-* >/dev/null 2>&1 \
  && ok "the first pre-image (the only one still holding the first entry) survives" \
  || no "the first pre-image survives" "no backup still holds the first routed entry"
rm -rf "$d"

printf '\n  %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
