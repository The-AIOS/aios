#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Step 2.7 must give exactly ONE strategy per dual-owned file, and must not
# carry prose describing an approach that was replaced.
#
# WHY. Found by running /aios:update as the command rather than by hand. An edit
# on 2026-09-08 replaced the mcps/_index.md handling: a section-scoped splice
# was swapped for keep-local-and-report, because the splice silently dropped
# operator additions written outside `## Bundling candidates`. The edit was
# anchored on the CODE FENCE, so it replaced the implementation and left the
# sentence that introduced it -- and that sentence came FIRST. Step 2.7 then
# held two contradictory rules for one file, with the data-losing one on top,
# plus a sentence duplicated onto itself.
#
# This is not a typo class. A session reads the spec top-down and acts on the
# first instruction that matches, so a stale description is not dead text --
# it is the rule that runs. Hand-executing the command cannot catch it, because
# a hand-run follows intent; only reading the spec as written does.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
U=plugins/aios/commands/update.md
[ -f "$U" ] || { echo "::error::$U missing"; exit 1; }

# Step 2.7 only — a rule stated elsewhere (the Tier-1 entry) is a pointer, not a strategy.
SEC=$(awk '/^2\.7\./{f=1} f&&/^3\. \*\*Overwrite\*\*/{exit} f' "$U")
[ -n "$SEC" ] && ok "Step 2.7 extracted ($(printf '%s' "$SEC" | wc -l | tr -d ' ') lines)" \
  || { no "could not extract Step 2.7" "the anchors moved; fix the extraction before trusting the rest"; echo; echo "-- $PASS passed, $FAIL failed --"; exit 1; }

echo "-- 1. one strategy per dual-owned file --"
# Each dual-owned file must be introduced exactly once in this section.
for f in 'mcps/_index.md'; do
  n=$(printf '%s' "$SEC" | grep -cF "For **\`$f\`**")
  [ "$n" -eq 1 ] && ok "$f: exactly one strategy stated" \
    || no "$f: $n strategy statements in Step 2.7" "a session acts on the FIRST match, so a second rule is not redundancy -- it is the rule that runs"
done

echo "-- 2. the replaced approach leaves no prose behind --"
# The splice was abandoned because it drops additions outside one section. Any
# surviving instruction to carry a single section back is the data-losing rule.
printf '%s' "$SEC" | grep -iE "carry the operator's \`## Bundling candidates\` body" >/dev/null \
  && no "the abandoned section-splice is still instructed" "it silently drops operator additions written in any other section -- measured on a live vault" \
  || ok "no instruction to splice a single section"
# keep-local-and-report must be the one that IS stated
printf '%s' "$SEC" | grep -F 'KEEP LOCAL AND REPORT' >/dev/null \
  && ok "keep-local-and-report is the stated rule" \
  || no "keep-local-and-report is missing" "without it a session falls back to the plain overwrite, which loses the operator's registry rows"

echo "-- 3. no sentence duplicated onto itself --"
# The `X.   X.` shape is what a replace-by-anchor produces when the new text
# ends with the same sentence the anchor preserved.
dupes=$(printf '%s\n' "$SEC" | grep -oE '([A-Z][^.]{15,120}\.)[[:space:]]+\1' | head -3)
[ -z "$dupes" ] && ok "no self-duplicated sentence in Step 2.7" \
  || { no "a sentence is duplicated onto itself" "the tell of an anchored replace whose new text re-stated the anchor"; printf '%s\n' "$dupes" | sed 's/^/       /'; }

echo "-- 4. mcps/_index.md, run as written: untouched takes canonical's, edited is kept (#485) --"
BLOCK=$(printf '%s\n' "$SEC" | awk '/For \*\*`mcps\/_index\.md`\*\*/{f=1} f&&/^   ```bash/{b=1;next} b&&/^   ```/{exit} b' | sed 's/^   //')
[ -n "$BLOCK" ] && ok "the mcps/_index.md block extracted" || no "could not extract the mcps/_index.md block" ""
T=$(mktemp -d "${TMPDIR:-/tmp}/dual.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
C="$T/clone"; mkdir -p "$C/mcps"; git -C "$C" init -q
printf '# MCPs\n\n| a | 1 |\n\n## Bundling candidates\n' > "$C/mcps/_index.md"
git -C "$C" add -A; git -C "$C" -c user.email=t@t -c user.name=t commit -qm base; OLD=$(git -C "$C" rev-parse HEAD)
printf '# MCPs\n\n| a | 1 |\n| b | 2 (pinned) |\n\n## Bundling candidates\n' > "$C/mcps/_index.md"
git -C "$C" -c user.email=t@t -c user.name=t commit -qam pin
run_block(){ # run_block <home> <stored hash>
  local b; b=$(printf '%s\n' "$BLOCK" | sed -e "s#^CLONE=\"[$]HOME/aios/[.]aios-run/update-check\"#CLONE=\"$C\"#" -e "s#{stored_hash}#$2#g")
  HOME="$1" bash -c "$b" 2>&1
}
H1="$T/h1"; mkdir -p "$H1/aios/mcps"; git -C "$C" show "$OLD:mcps/_index.md" > "$H1/aios/mcps/_index.md"
out=$(run_block "$H1" "$OLD")
cmp -s "$H1/aios/mcps/_index.md" "$C/mcps/_index.md" && ok "untouched since the last sync: canonical's copy taken (the pinned row arrives)" || no "an untouched copy was kept: $out" ""
case "$out" in *"took canonical's copy"*) ok "and it says so in one line" ;; *) no "no line says it took canonical's copy" "$out" ;; esac
H2="$T/h2"; mkdir -p "$H2/aios/mcps"; git -C "$C" show "$OLD:mcps/_index.md" > "$H2/aios/mcps/_index.md"; printf -- '- my-mcp: a candidate\n' >> "$H2/aios/mcps/_index.md"; cp "$H2/aios/mcps/_index.md" "$T/mine"
out=$(run_block "$H2" "$OLD")
cmp -s "$H2/aios/mcps/_index.md" "$T/mine" && case "$out" in *"KEPT YOUR VERSION"*) true ;; *) false ;; esac && ok "edited by the operator: kept, with canonical's diff to fold in" || no "an edited copy was not kept and reported: $out" ""
H3="$T/h3"; mkdir -p "$H3/aios/mcps"; git -C "$C" show "$OLD:mcps/_index.md" > "$H3/aios/mcps/_index.md"; cp "$H3/aios/mcps/_index.md" "$T/old"
out=$(run_block "$H3" "initial")
cmp -s "$H3/aios/mcps/_index.md" "$T/old" && case "$out" in *"KEPT YOUR VERSION"*) true ;; *) false ;; esac && ok "baseline unreachable: not read as untouched, kept and reported" || no "an unmeasured baseline replaced the file: $out" ""
H4="$T/h4"; mkdir -p "$H4/aios/mcps"; git -C "$C" show "$OLD:mcps/_index.md" | sed 's/$/\r/' > "$H4/aios/mcps/_index.md"
out=$(run_block "$H4" "$OLD")
cmp -s "$H4/aios/mcps/_index.md" "$C/mcps/_index.md" && ok "untouched but CRLF (a Windows checkout): still untouched, canonical's copy taken" || no "CRLF read as an edit: $out" ""

echo
echo "-- $PASS passed, $FAIL failed --"
[ "$FAIL" -eq 0 ]
