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

# ─────────────────────────────────────────────────────────────────────────────
# hooks/context/context-rungs.py — the measurement behind /aios:housekeeping Bucket 31
# and the `right-context` skill.
#
# The whole reason this tool exists is that a CONSTANT was baked into a rule
# about a quantity that grows: "read everything" was correct when written (a
# fresh clone's whole context is a few thousand tokens) and silently stopped
# being correct as vaults grew past six figures. Nothing reported the crossing.
#
# So the two properties that matter are (a) the verdict FLIPS with vault size --
# a tool that always says the same thing is a constant with extra steps -- and
# (b) it REFUSES rather than reporting a partial ladder, because a total built
# from one folder reads as SMALL, which is the answer that talks a session out
# of loading anything. Refusal cases first, per antifragile #110.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; return 0; }

H="hooks/context/context-rungs.py"
[ -f "$H" ] || { printf '  FAIL  %s missing\n' "$H"; exit 1; }
TMP="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$TMP"' EXIT

# Build a vault whose declared/ and observed/ hold N words each, in `###` entries.
mkvault(){ # $1 root · $2 declared-words · $3 observed-words
  local r="$1" d="$2" o="$3" base
  base="$r/vault/00 - notes/context"
  mkdir -p "$base/declared" "$base/observed"
  printf '# Index\nfile list\n' > "$base/declared/_index.md"
  printf '# Index\nfile list\n' > "$base/observed/_index.md"
  { printf '### Entry one\n'; for _ in $(seq 1 "$d"); do printf 'word '; done; printf '\n'; } > "$base/declared/about_me.md"
  # MANY entries, not one giant one. The floor reads the last 5 ENTRIES, so a fixture with
  # a single entry makes the recency slice equal the whole file -- at which point
  # "everything is barely more than the floor" is TRUE and read-it-all is the correct
  # verdict. The tool was right; the fixture was unlike any real observed file, which are
  # dozens to hundreds of dated entries.
  # Entry COUNT is what distinguishes a young vault from a worked one, and the floor
  # reads the last 5 entries -- so a fixture must get this right or it tests nothing.
  # A fresh vault has a handful of entries per file (the floor is then most of the file,
  # and read-it-all is genuinely correct). A worked vault has dozens (the floor is a
  # slice). Both shapes below are taken from real vaults.
  local n="${4:-40}" per=$(( o / ${4:-40} + 1 ))
  : > "$base/observed/patterns.md"
  for i in $(seq 1 "$n"); do
    printf '### Entry %s\n' "$i" >> "$base/observed/patterns.md"
    for _ in $(seq 1 "$per"); do printf 'word '; done >> "$base/observed/patterns.md"
    printf '\n' >> "$base/observed/patterns.md"
  done
}

echo
echo " refusal cases -- a measurement that cannot fail reports 'fine' when broken"

$PYBIN "$H" "$TMP/nothing-here" >/dev/null 2>&1
[ $? -eq 2 ] && ok "absent vault exits 2, does not print a ladder" \
             || no "absent vault did not exit 2" "a zero-word ladder reads as 'cheap, read it all'"

mkdir -p "$TMP/half/vault/00 - notes/context/declared"
OUT="$($PYBIN "$H" "$TMP/half" 2>&1 >/dev/null)"; RC=$?
if [ $RC -eq 2 ] && printf '%s' "$OUT" | grep "observed" >/dev/null; then
  ok "one folder present -> refuses AND names the missing folder"
else
  no "a half-measured vault produced a ladder (rc=$RC)" \
     "a total built from one folder reads as SMALL -- the answer that skips context entirely"
fi

mkdir -p "$TMP/half/vault/00 - notes/context/observed"
$PYBIN "$H" "$TMP/half" >/dev/null 2>&1
[ $? -eq 2 ] && ok "both folders present but empty exits 2" \
             || no "an empty context measured as a real ladder" "empty must resolve to a refusal, not to zero"

echo
echo " the verdict FLIPS with vault size -- the property the tool exists for"

mkvault "$TMP/small" 300 300 4      # young: few entries per file
S="$($PYBIN "$H" "$TMP/small")"
if printf '%s' "$S" | grep -i "read ALL of it" >/dev/null; then
  ok "small vault is told to read everything"
else
  no "small vault was not told to read everything" \
     "the ladder is not for a vault whose whole context is cheaper than the rule describing it"
fi

mkvault "$TMP/big" 4000 60000
B="$($PYBIN "$H" "$TMP/big")"
if printf '%s' "$B" | grep -i "too much to spend" >/dev/null; then
  ok "grown vault is told to floor at rung 1"
else
  no "grown vault was not told to narrow" "that is the case the whole ladder exists for"
fi

# THE CONTROL. If both sizes produce the same verdict, the tool is a constant with
# extra steps and every assertion above is vacuous.
if [ "$(printf '%s' "$S" | grep -ci 'read ALL of it')" != "$(printf '%s' "$B" | grep -ci 'read ALL of it')" ]; then
  ok "control: the two verdicts genuinely differ"
else
  no "control FAILED: small and grown vaults got the same verdict" \
     "a verdict that never changes is a hardcoded constant -- exactly what this replaces"
fi

echo
echo " the ladder is monotonic and complete"

J="$($PYBIN "$H" --json "$TMP/big")"
$PYBIN - "$J" <<'PY'
import json, sys
d = json.loads(sys.argv[1]); r = d["rungs"]
assert len(r) == 4, "expected 4 rungs, got %d" % len(r)
w = [x["words"] for x in r]
assert w == sorted(w), "rungs are not monotonic: %s" % w
assert w[0] > 0, "rung 0 is zero -- an index that costs nothing was not measured"
assert all(x["tokens_est"] > 0 for x in r), "a rung reported zero tokens"
PY
[ $? -eq 0 ] && ok "--json: 4 rungs, strictly non-decreasing, none zero" \
             || no "--json ladder is malformed or non-monotonic" "a rung that shrinks as you climb is a counting bug"

printf '%s' "$J" | $PYBIN -c "import json,sys; d=json.load(sys.stdin); sys.exit(0 if d['ratio_observed_to_declared']>1 else 1)" \
  && ok "--json reports the observed/declared ratio" \
  || no "ratio missing or wrong" "the ratio is what the prose files cite instead of a hardcoded volume"

echo
echo " arbitrary vault shape -- neither folder has a fixed file list"
# The framework ships 5 declared and 9 observed files. Operators rename them, add
# their own, and write them in their own language. A measurement (or a floor) that
# works from canonical filenames returns ZERO on such a vault and reports it as a
# healthy number. Measured on synthetic shapes: an enumerated four-file floor found
# 0 of 6 entry titles in a vault with renamed files, while globbing found all 6.
SH="$TMP/shape/vault/00 - notes/context"
mkdir -p "$SH/declared" "$SH/observed"
printf '# Index\n' > "$SH/declared/_index.md"; printf '# Index\n' > "$SH/observed/_index.md"
printf '# Quien soy\n## Origen\nunas palabras aqui\n'        > "$SH/declared/quien-soy.md"
printf '# Mi voz\n## Registro\nunas palabras aqui\n'         > "$SH/declared/mi-voz.md"
printf '# Aprendizajes\n### Uno\n### Dos\ncuerpo\n'         > "$SH/observed/aprendizajes.md"
printf '# Patrones\n### Tres\ncuerpo\n'                      > "$SH/observed/patrones.md"

OUT="$($PYBIN "$H" "$TMP/shape" 2>&1)"; RC=$?
if [ $RC -eq 0 ] && printf '%s' "$OUT" | grep "declared/" >/dev/null; then
  ok "measures a vault whose files match no canonical name"
else
  no "a non-canonically-named vault was not measured (rc=$RC)" \
     "operators rename these files and write them in their own language"
fi

SHJ="$($PYBIN "$H" --json "$TMP/shape")"
$PYBIN - "$SHJ" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["declared"]["files"] == 3, "declared files: %s" % d["declared"]["files"]
assert d["observed"]["files"] == 3, "observed files: %s" % d["observed"]["files"]
# Rung 1 must include the headings of files nothing enumerates.
assert d["rungs"][1]["words"] > d["rungs"][0]["words"], "rung 1 added no headings"
PY
[ $? -eq 0 ] && ok "every file in both folders counts, whatever it is called" \
             || no "some files were skipped" "a per-vault file list is the bug this whole change removes"

echo
echo " rung 1 is priced as exactly what the floor emits"
# The floor emits a rule library's INDEX, and the newest entries of every other observed file
# by the date they carry. Rung 1 must price that same text, word for word -- this file once
# carried its own copy of the rule, left the rule-library part unused, and priced five bodies
# of the rule library instead of its index.
RL="$TMP/rulelib/vault/00 - notes/context"
mkdir -p "$RL/declared" "$RL/observed"
printf '# Index\n' > "$RL/declared/_index.md"; printf '# Index\n' > "$RL/observed/_index.md"
printf '# Me\n## Who\nsome words\n' > "$RL/declared/me.md"
$PYBIN - "$RL/observed" <<'PY'
import os, sys
d = sys.argv[1]
body = " ".join(["word"] * 400)
# A rule library: the index section first, then long numbered entries.
lib = ["# Rules", "", "## Meta-patterns -- read these first", "", "### A. Scan before acting", "short",
       "### B. Verify the effect", "short", "", "## Entries", ""]
for i in range(1, 13):
    lib += ["### %d. Rule number %d (2026-0%d-1%d)" % (i, i, 1 + i % 9, i % 9), body, ""]
open(os.path.join(d, "rules.md"), "w").write("\n".join(lib))
# A chronology whose TAIL is not its newest: the last entries are the oldest.
ch = ["# Notes", ""]
for day in ["2026-09-20", "2026-09-21", "2026-09-22", "2026-09-23", "2026-09-24", "2026-09-25"]:
    ch += ["### %s new thing" % day, "short note", ""]
for day in ["2026-01-02", "2026-01-03", "2026-01-04"]:
    ch += ["### %s old thing" % day, body, ""]
open(os.path.join(d, "notes.md"), "w").write("\n".join(ch))
PY
price(){ # $1 rungs hook · prints "file:recent_words" per observed file
  $PYBIN "$1" --json "$TMP/rulelib" | $PYBIN -c 'import json,sys; d=json.load(sys.stdin)["observed"]["detail"]; print(" ".join("%s:%d" % (k, v["recent_words"]) for k, v in sorted(d.items()) if k != "_index.md"))'
}
EMIT="$($PYBIN hooks/context/context-floor.py --json "$TMP/rulelib" | $PYBIN -c 'import json,sys; print(" ".join("%s:%d" % (o["file"], sum(len(t.split()) for t in o["recent"])) for o in sorted(json.load(sys.stdin)["observed"], key=lambda o: o["file"]) if o["file"] != "_index.md"))')"
GOT="$(price "$H")"
[ -n "$EMIT" ] && [ "$GOT" = "$EMIT" ] \
  && ok "rung 1 prices each observed file at the words the floor emits ($GOT)" \
  || no "rung 1 priced [$GOT], the floor emits [$EMIT]" "rung 1 is defined as what the floor emits"
if grep -qE 'INDEX_HEADING|RULE_LIBRARY_HEADING|blocks\[-' "$H"; then
  no "$H carries its own copy of the floor's selection rule" "two copies of one rule drift; this one already did"
else
  ok "the selection rule lives only in the floor"
fi
PIN=3d135ded112bf7b77156b61bb29e6233ff7c7285
OLD="$TMP/old-rungs.py"
if git cat-file -e "$PIN:$H" 2>/dev/null && git show "$PIN:$H" > "$OLD" && ! cmp -s "$OLD" "$H"; then
  OLDP="$(price "$OLD")"
  # A valid old reading first -- both files priced -- or an empty run would "differ" too.
  printf '%s' "$OLDP" | grep -E '^notes\.md:[0-9]+ rules\.md:[0-9]+$' >/dev/null && [ "$OLDP" != "$EMIT" ] \
    && ok "OLD: priced [$OLDP] against an emitted [$EMIT] (the defect, reproduced)" \
    || no "old hook matched the floor; the reproduction no longer holds" "check the pin"
else
  echo "  SKIP  old-hook reproduction: $PIN not present or identical"
fi

echo
echo " no consumer hardcodes a volume the tool is supposed to answer"

# CLAUDE.md and the wrappers may name a MAGNITUDE ("six figures of tokens") -- that is a
# statement about scale that stays true. What they must not carry is a specific vault's
# number, which is the thing that silently went stale.
for f in CLAUDE.md AGENTS.md; do
  if grep -qE '~[0-9]+k words' "$f"; then
    no "$f hardcodes a per-vault word count" "that number is why the old rule went stale unnoticed"
  else
    ok "$f states no hardcoded context volume"
  fi
done

grep -q 'context-rungs.py' plugins/aios/commands/housekeeping.md \
  && ok "housekeeping Bucket 31 calls the tool" \
  || no "no bucket runs the measurement" "an unmeasured ladder goes stale exactly like the constant did"

grep -q 'context-rungs.py' skills/aios/right-context/SKILL.md \
  && ok "the right-context skill sends you to measure before reasoning about cost" \
  || no "the skill reasons about cost without measuring" "that is how the original constant got written down"

echo
printf -- '-- %d passed, %d failed --\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
