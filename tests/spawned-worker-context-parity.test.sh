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
# A spawned worker's context rule is stated in FOUR places — all four must agree
#
# A worker is born on two paths, and only one of them reads the wrapper:
#   · `spawn` typed in a terminal  → hooks/claude-identity/install-wrappers.sh
#                                    injects the preamble into the task file
#   · a surface fulfilling an inbox request → never reads that file, and is
#                                    governed by CLAUDE.md § Identity & Greeting
#                                    step 4 alone
#
# So the rule lives in two hand-maintained places that are read by different
# audiences at different moments. The dangerous half of the rule is the FLOOR —
# the observed files a worker reads every time regardless of the task — because
# dropping it fails silently: the worker still answers, still sounds right, and
# is simply missing the context that made the answer this operator's rather than
# merely correct. No error, no tell, and the surface-fulfilled path is the one
# with no second copy to fall back on.
#
# This asserts AGREEMENT, deriving the floor from the preamble rather than
# hardcoding a list of its own — a canonical-side list would be a third copy,
# which is the thing being prevented. It also refuses to pass vacuously on an
# empty floor, because "every file in an empty set is present" is true and
# useless.
#
# EXTENDED after review: there were FOUR copies, not two, and the two that were
# missed are the wrapper's own DEFAULT TASK on each platform — the text used when
# `spawn <name>` is called with no task. That default said "load my declared +
# observed context" while the preamble beside it said not to preload, so a
# no-task spawn wrote both instructions into one file and told the worker to do
# opposite things. Windows had no preamble at all, so the change reached two
# platforms of three. A parity suite that compares only the copies you remembered
# is the same failure it exists to prevent, one level up.
#
# Comments are STRIPPED before matching (antifragile #105): the fix's own comment
# quotes the string it removed, and a whole-file grep cannot tell an explanation
# from an instruction.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; return 0; }

CM="CLAUDE.md"
WR="hooks/claude-identity/install-wrappers.sh"
PS1="hooks/claude-identity/install-wrappers.ps1"

printf '\n spawned-worker context parity\n\n'

# ── the wrapper path ────────────────────────────────────────────────────────
PREAMBLE="$(sed -n '/^_spawn_task_preamble() {/,/^}/p' "$WR")"
if [ -n "$PREAMBLE" ]; then
  ok "the wrapper defines _spawn_task_preamble"
else
  no "the wrapper defines _spawn_task_preamble" "not found in $WR"
fi

if grep -q '_spawn_task_preamble > "$preamble_file"' "$WR" && grep -q 'preamble_args=(--append-system-prompt-file "$_pre")' "$WR"; then
  ok "the preamble is actually written, and passed into the system prompt (#581)"
else
  no "the preamble is actually written, and passed into the system prompt (#581)" \
     "defining it is not wiring it — the task file must open with it"
fi

# ── the floor must be DERIVED, not enumerated ───────────────────────────────
# This section used to check the opposite: it scraped `observed/<name>.md` out of
# the preamble and asserted CLAUDE.md named the same files. That check passed
# while the rule was wrong. An enumerated floor is a second implementation of a
# folder's contents, and both context folders VARY PER VAULT -- the framework
# ships 5 declared and 9 observed files and operators add their own. Measured on
# one live vault, a floor naming four observed files by name missed 103 entry
# titles across five other files, including the venture map and the identity
# synthesis. Same family as the Tier-1 root-docs list that silently missed three
# docs; the fix is the same one: derive it.
for pair in "CLAUDE.md:$CM" "AGENTS.md:AGENTS.md" "the wrapper:$WR" "the .ps1:$PS1"; do
  label="${pair%%:*}"; f="${pair#*:}"
  [ -f "$f" ] || { no "$label missing" "cannot check the floor"; continue; }

  # A glob over the folder, in any of the spellings the four surfaces use.
  if grep -qE 'observed/"?\*\.md|observed/\*\.md|every heading in both folders|EVERY HEADING IN BOTH FOLDERS|every file in `?observed' "$f"; then
    ok "$label derives the floor by globbing the folder"
  else
    no "$label does not glob the context folders" \
       "a floor that names files silently skips every file an operator added"
  fi

  # NEGATIVE: the enumerated floor must not come back. Allow antifragile.md to be
  # named -- it is singled out deliberately as the scan-before-commands file --
  # but naming THREE OR MORE observed files is the enumeration returning.
  NAMED=$(grep -oE 'observed/[a-z-]+\.md' "$f" | sort -u | grep -vc 'antifragile' || true)
  if [ "${NAMED:-0}" -ge 3 ]; then
    no "$label re-enumerates the floor ($NAMED observed files named)" \
       "that list is a second implementation of the folder and goes stale silently"
  else
    ok "$label does not re-enumerate observed/ as a filename list"
  fi

  # The vault-shape hazard must be STATED, not just avoided -- an unexplained
  # glob gets "tidied" back into a list by the next editor (#105).
  if grep -qiE 'vary from vault to vault|varies from vault|never a list of filenames|operators add their own' "$f"; then
    ok "$label says WHY it globs (folders vary per vault)"
  else
    no "$label globs without saying why" "the next edit collapses it back into a list"
  fi
done

# ── CLAUDE.md step 4 ────────────────────────────────────────────────────────
# Step 4 is a BLOCK, not a line: it carries sub-points (the floor, the output
# question, the unsure case). Extracting only the first line -- which the first
# version did, when step 4 happened to be one line -- silently measures a fraction
# of the rule and reports on the rest. Read to the start of step 5.
STEP4="$(awk '/^4\. After greeting/{f=1} f&&/^5\. \*\*When the task is done/{exit} f' "$CM")"
if printf '%s' "$STEP4" | grep -iE 'always, whatever the task|floor' >/dev/null \
   && printf '%s' "$STEP4" | grep -iE 'the map is enough|only what this task touches|only the files this task touches' >/dev/null; then
  ok "CLAUDE.md step 4 states both halves: an unconditional read and a sized one"
else
  no "CLAUDE.md step 4 must state a floor AND a sized read" "got: ${STEP4:0:120}"
fi

# ── antifragile.md is still singled out, and still ships ────────────────────
# It is the one file the ritual asks to be scanned BEFORE executing commands, so
# a floor that merely globs without naming it loses that instruction.
printf '%s' "$STEP4" | grep 'antifragile' >/dev/null \
  && ok "CLAUDE.md still singles out antifragile.md" \
  || no "antifragile.md lost its special mention" "it is the scan-before-commands file"
[ -f "vault/00 - notes/context/observed/antifragile.md" ] \
  && ok "antifragile.md ships in the template vault" \
  || no "antifragile.md missing from the template vault" "a floor pointing at a file no vault has is a dead rule"

# ── the derived floor equals what context-rungs.py calls rung 1 ─────────────
# If the tool measures a rung nobody is instructed to read, Bucket 31 reports a
# number that does not describe what sessions actually do -- which is the same
# class of defect as the stale constant the tool exists to replace.
# Two tools now describe one floor: context-floor.py EMITS it, context-rungs.py PRICES
# it as rung 1. They each carry a recency constant, and if those drift apart the ladder
# reports a rung nobody reads. A string match on a label is not enough -- that is what
# was here before, and it passed while the numbers disagreed by 70%. Compare the
# CONSTANTS, and require each tool to name the other.
# Strongest form: rungs reads the floor's own constant, so they cannot differ at all.
FLOOR_N="$(grep -oE '^DEFAULT_RECENT = [0-9]+' hooks/context/context-floor.py | grep -oE '[0-9]+')"
RUNGS_N="$(grep -oE '^RECENT_PER_FILE = [0-9]+' hooks/context/context-rungs.py | grep -oE '[0-9]+')"
grep -qE '^RECENT_PER_FILE = FLOOR\.DEFAULT_RECENT$' hooks/context/context-rungs.py && RUNGS_N="$FLOOR_N"
if [ -z "$FLOOR_N" ] || [ -z "$RUNGS_N" ]; then
  no "could not read the recency constant from both tools (floor='$FLOOR_N' rungs='$RUNGS_N')" \
     "if the constant cannot be found it cannot be compared, and this check passes vacuously"
elif [ "$FLOOR_N" = "$RUNGS_N" ]; then
  ok "both tools use the same recency slice (last $FLOOR_N per observed file)"
else
  no "the recency constant differs: floor=$FLOOR_N rungs=$RUNGS_N" \
     "rung 1 would then price a floor no session actually receives"
fi
grep -q 'context-floor.py' hooks/context/context-rungs.py \
  && ok "context-rungs.py ties rung 1 to the floor tool by name" \
  || no "the two tools do not reference each other" "nothing links the price to the thing priced"

# And the floor must actually carry CONTENT, not only headings -- the defect this rung
# was rebuilt to fix. A floor of titles alone leaves a session knowing what exists and
# nothing the system has learned, so every close-day append changes no later behaviour.
grep -qiE 'last .*entries|MOST RECENT' hooks/context/context-floor.py \
  && ok "the floor emits recent entry bodies, not just the map" \
  || no "the floor is titles-only" "then the compounding loop never closes at session start"

printf '\n  %d passed, %d failed\n\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]

# ── the copies the first version missed ─────────────────────────────────────
echo
echo " the wrapper's DEFAULT TASK must not restate the rule"
# Strip comments first. The commit that removed the contradicting string explains
# itself in a comment that necessarily contains it (#105) -- matching raw text here
# would report a defect that is only an explanation.
code_sh="$(sed 's/^[[:space:]]*#.*//' "$WR")"
code_ps="$(sed 's/^[[:space:]]*#.*//' "$PS1")"
for pair in "sh:$code_sh" "ps1:$code_ps"; do
  label="${pair%%:*}"; body="${pair#*:}"
  if printf '%s' "$body" | grep 'load my declared + observed context' >/dev/null; then
    no "$label default task tells the worker to preload" \
       "the preamble in the same file says the opposite; a no-task spawn gets both"
  else
    ok "$label default task does not contradict the preamble"
  fi
done

echo
echo " Windows gets the preamble too, or the change reaches two platforms of three"
if grep -qiE 'Before the task' "$PS1" && grep -q 'Set-Content -Path $preambleFile -Value $taskPreamble' "$PS1" && grep -q "'--append-system-prompt-file'" "$PS1" && grep -q 'IO.FileAttributes\]::ReparsePoint' "$PS1"; then
  ok "the .ps1 injects a context preamble"
else
  no "the .ps1 writes its task file with no preamble" \
     "a Windows-spawned worker then boots with no operator context at all"
fi
# The floor must be the SAME on both platforms. It used to be compared as a LIST of
# observed filenames, which is exactly the enumeration this PR removed -- so the
# comparison is now over the floor's three load-bearing properties. A platform that
# drifts on any of them boots workers with a different floor, silently.
#   1. it globs BOTH folders rather than naming files
#   2. it singles out antifragile.md (scan-before-commands)
#   3. it says WHY it globs, so the next editor does not tidy it into a list
# Grep FILES, never a piped string. The first version piped a 40KB command substitution
# through three sequential `printf | grep -q` pipelines -- and `grep -q` exits on its first
# match, killing printf with SIGPIPE mid-write. That made the assertion NON-DETERMINISTIC:
# on 2026-09-13 it failed and then passed on a re-run of the SAME COMMIT, same bytes, with
# only two JSON version fields changed from a green parent. Every other assertion in this
# suite greps a file directly and none of them has ever flaked.
#
# A guard that fails randomly is worse than one that fails: it teaches whoever sees it to
# re-run rather than look, which is how a real failure gets waved through later.
sig_file(){ # $1 = path -> a three-field signature
  local f="$1" a b c
  grep -qiE '\*\.md|every heading in both folders' "$f" && a=glob || a=LIST
  grep -qi 'antifragile' "$f" && b=antifragile || b=NONE
  grep -qiE 'vary from vault to vault|never a list of filenames' "$f" && c=why || c=UNEXPLAINED
  printf '%s/%s/%s' "$a" "$b" "$c"
}
# The .sh signature is taken from the WHOLE file rather than the extracted preamble: the
# preamble is what ships, but both phrases it must agree on live inside it, and reading the
# file removes the one string-handling step that could differ between shells.
sig_sh="$(sig_file "$WR")"
sig_ps="$(sig_file "$PS1")"
if printf '%s' "$sig_sh" | grep 'LIST\|NONE\|UNEXPLAINED' >/dev/null; then
  no "the wrapper preamble's floor is incomplete ($sig_sh)" \
     "expected glob/antifragile/why — a LIST goes stale, NONE loses the scan rule, UNEXPLAINED gets tidied back"
elif [ "$sig_sh" = "$sig_ps" ]; then
  ok "both platforms prescribe the same floor ($sig_sh)"
else
  no "the floor differs by platform" "sh: $sig_sh | ps1: $sig_ps"
fi

echo
echo " the rule is keyed on the WORK, not on being a worker"
# The review that produced this: keying on identity makes every spawned agent
# permanently thinner than the primary session -- including the agents whose whole
# job is to sound like the operator. The discriminator must be the output.
for pair in "CLAUDE.md:$CM" "the wrapper:$WR" "the .ps1:$PS1"; do
  label="${pair%%:*}"; f="${pair#*:}"
  # Match the RULE, not the phrasing (#105). The .ps1 says "the words of the operator"
  # because it must avoid apostrophes -- it lives inside a single-quoted here-string --
  # and a check pinned to one file's wording fails on a change that is purely mechanical.
  # What must be true everywhere: the test is keyed on the OUTPUT acting for the operator.
  if grep -qiE "act on their behalf|act on behalf of the operator|words of the operator" "$f"; then
    ok "$label asks the output question"
  else
    no "$label does not state the work-shape test" \
       "without it the rule reads as 'workers get less', which is the thing being avoided"
  fi
done
grep -qiE 'unsure is not a third answer|[Uu]nsure .*read the full' "$CM" \
  && ok "CLAUDE.md resolves the unsure case toward the full ritual" \
  || no "the unsure case is unresolved" "the two errors are asymmetric; silence favours under-reading"

echo
echo " the skipped context is named as available, not merely skipped"
# Operator-raised. Without this the rule reads as a one-time boot decision, and a worker that
# discovers mid-task that it needed the voice file has no signal that reaching for it is allowed.
# Naming what was NOT read -- and that it can be opened later -- is what makes a narrowed floor
# recoverable instead of a silent ceiling.
for pair in "CLAUDE.md:$CM" "the wrapper:$WR" "the .ps1:$PS1"; do
  label="${pair%%:*}"; f="${pair#*:}"
  # Match fragments that survive LINE WRAPPING. The full sentence "NOT because it is off
  # limits" wraps between "it" and "is" in the preambles, so a single-line grep for it
  # scores zero on text that plainly contains it -- the check failed on correct files.
  # Two short, distinctive fragments, each of which fits on one line by construction.
  if grep -qi "off limits" "$f" && grep -qi "not exceptional" "$f"; then
    ok "$label tells the worker the rest is available mid-task"
  else
    no "$label does not say the unread context may be opened later" \
       "a narrowed floor with no route back is a ceiling"
  fi
done
# and it must name the scale, or "the rest" is an abstraction nobody acts on
grep -qiE '150k tokens|100k words|120k words|six figures of tokens' "$CM" \
  && ok "CLAUDE.md names how much is being skipped" \
  || no "the skipped volume is unquantified" "a worker cannot weigh a cost it cannot see"

echo
echo " the two folders are read differently -- the split that makes this work"
# Measured: a worker told to read ALL of both folders for a two-sentence task spent 38 tool
# calls and never delivered. Told to read the MAP plus declared/, it delivered in 26 -- in
# the operator's voice, applying a per-surface rule from their own files.
#
# The REASON the split holds is the asymmetry in how the two failures surface, NOT a claim
# about indexability. An earlier version of this rule asserted that declared/ "does not
# index" and shipped that into four files -- and into THIS test, which then enforced the
# falsehood. Measured, declared/ carries MORE headings per word than observed/ does. The
# conclusion survived; the reason did not. Hence both an assertion on the true reason and a
# NEGATIVE assertion below, so the false one cannot come back.
for pair in "CLAUDE.md:$CM" "the wrapper:$WR" "the .ps1:$PS1"; do
  label="${pair%%:*}"; f="${pair#*:}"
  if grep -qiE "ALL of .?context/declared|all of .vault/00 - notes/context/declared" "$f"; then
    ok "$label routes operator-voice work to declared/"
  else
    no "$label does not name declared/ as the voice-work read" "that folder is what makes output sound like them"
  fi
  # The true reason: you cannot detect the ABSENCE of a voice from inside your own output.
  # Match short fragments -- these sentences wrap differently in prose, in the .sh preamble
  # and in the .ps1 string array, and a long phrase scores zero on text that contains it.
  if grep -qi "cannot detect" "$f" && grep -qi "not theirs" "$f"; then
    ok "$label gives the real reason (the failure that does not announce itself)"
  else
    no "$label states the split without its reason" "an unexplained rule gets collapsed back on the next edit"
  fi
  # NEGATIVE: the measured-false justification must not return.
  if grep -qiE "does not index|doesn't index|indexes beautifully|titles are a better index" "$f"; then
    no "$label revives the FALSE claim that declared/ does not index" \
       "measured, declared/ is more densely headed than observed/ -- the rule is right, that reason is not"
  else
    ok "$label does not claim declared/ is unindexable"
  fi
done
grep -qiE "not need 100k words|do NOT also preload all of observed" "$WR" \
  && ok "the wrapper warns against preloading all of observed for voice work" \
  || no "nothing stops the yes-branch collapsing into read-everything" "that shape spent 38 calls and delivered nothing"

echo
echo " above the floor there are no tiers -- only fit"
# The rungs are a PRICE LIST, not a staircase. Intelligence is the right information at
# the right time, not the largest pile you can afford -- so a fixed total read is not the
# ideal you reach when you can afford it, it is the absence of a judgment. Two failure
# modes this guards, and both are re-introduced by ordinary "tidying":
#   1. re-tiering -- turning the named depths back into gates a session must qualify for,
#      which makes a worker at the floor decline to open the one file it needs;
#   2. framing the full read as the top of a ladder, which makes volume look like rigour.
for pair in "CLAUDE.md:$CM" "AGENTS.md:AGENTS.md" "the wrapper:$WR" "the .ps1:$PS1"; do
  label="${pair%%:*}"; f="${pair#*:}"
  grep -qiE "no tiers|not an allowance|no permission gate|depth is yours" "$f" \
    && ok "$label says depth above the floor is unconstrained" \
    || no "$label reads as a staircase you must climb in order" \
          "a worker then declines to open the one file it needs because it is 'only at the floor'"
  grep -qiE "degenerate|not the top of a ladder|absence of a judgment" "$f" \
    && ok "$label frames the full read as degenerate, not as the ideal" \
    || no "$label presents reading everything as the best affordable option" \
          "that is a stockpile metric -- volume looking like rigour"
  grep -qiE "later beats|mid-task is the normal|normal mode" "$f" \
    && ok "$label prefers loading at the moment of need" \
    || no "$label treats mid-task reading as a fallback" \
          "right information at the RIGHT TIME -- the right time is usually not minute one"
done

echo
echo " ventures/ is a THIRD access pattern and must not be forgotten"
# It was. The rule covered declared/ and observed/ and said nothing about
# context/ventures/ -- which on a live vault is 108,646 words, LARGER than observed/
# and six times declared/. Canonical ships it empty, which is exactly why it stayed
# invisible: the folder that is missing on the machine you develop on is the folder
# you forget. about_business.md is a ~1:100 summary and does not substitute for it.
for pair in "CLAUDE.md:$CM" "AGENTS.md:AGENTS.md" "the wrapper:$WR" "the .ps1:$PS1"; do
  label="${pair%%:*}"; f="${pair#*:}"
  grep -qi 'ventures' "$f" \
    && ok "$label accounts for context/ventures/" \
    || no "$label never mentions ventures/" \
          "on a mature vault that is a third of the context, silently unread"
  grep -qi 'about_business' "$f" \
    && ok "$label says the business summary does not substitute" \
    || no "$label leaves about_business.md looking like venture context" \
          "it is a ~1:100 pointer -- mistaking the index for the territory"
done
grep -q 'ventures' hooks/context/context-floor.py \
  && ok "the floor tool lists the ventures" \
  || no "the floor omits ventures/" "a map that omits a third of the vault is not a map"
grep -q 'ventures' hooks/context/context-rungs.py \
  && ok "the rungs tool prices ventures into rung 3" \
  || no "rung 3 excludes ventures/" "then 'everything' understates the true total by a third"

echo
echo " the floor is invoked through uv -- python3 does not exist on Windows"
# The Microsoft Store execution alias intercepts `python3`, prints an installer notice to
# stderr and runs nothing -- so context-floor.py emits NO output, which is indistinguishable
# from a floor that ran. That is the exact silent failure this whole step exists to end,
# reintroduced by an invocation. Found by #129 making the same argument about the bus
# dead-letter check, one day after this shipped with python3 in nine places.
for f in "$CM" AGENTS.md "$WR" "$PS1" plugins/aios/commands/housekeeping.md \
         skills/aios/right-context/SKILL.md hooks/_index.md; do
  [ -f "$f" ] || continue
  if grep -q 'python3 ~/aios/hooks/context-' "$f"; then
    no "$(basename "$f") invokes a context hook with python3" \
       "on Windows that emits nothing, and nothing is what a working floor also looks like"
  else
    ok "$(basename "$f") invokes context hooks through uv"
  fi
done
grep -q 'never .python3.\|Through .uv., never' "$CM" \
  && ok "CLAUDE.md says WHY it is uv and not python3" \
  || no "the uv choice is unexplained" "an unexplained runner gets 'simplified' back to python3"

echo
echo " CLAUDE.md carries exactly ONE context-loading spec"
# It carried two. The floor + fit model went into § Identity & Greeting step 4; § II
# Session Start was never touched and went on saying "read every file in declared/" and
# "read every file in observed/" -- so a session's context budget depended on which
# section it happened to read, with nothing reporting which rule fired. Found by a
# primary session reviewing the shipped model, not by any of the 103 assertions written
# to hold four copies in agreement: they all watched the four copies and none watched
# for a fifth inside one of them.
if grep -qE 'Read \*\*every file\*\* in' "$CM"; then
  no "CLAUDE.md still contains a second, contradictory loading spec" \
     "a startup file that disagrees with itself makes the budget depend on reading order"
else
  ok "no second 'read every file' spec survives in CLAUDE.md"
fi
# And the two things that legitimately live in § II must not be lost in the collapse.
grep -qi 'recalibration' "$CM" \
  && ok "the capability-recalibration check survived the collapse" \
  || no "the recalibration check was lost" "it is startup-only and has no home in step 4"
grep -qi 'before executing commands' "$CM" \
  && ok "scan-antifragile-before-commands survived the collapse" \
  || no "the scan-before-commands rule was lost" "it is the reason antifragile titles are in the floor"

echo
echo " the floor's selectors match how the files are actually written"
# Two measured facts the first version assumed away:
#   1. antifragile is a RULE LIBRARY, not a chronology -- an entry from four months ago
#      binds as hard as one from this week, and it opens with a meta-pattern index the
#      file itself says to read first. Recency is the wrong selector; the index is right.
#   2. file order is NOT reliably newest-last. Measured across nine observed files, the
#      tail was the newest entry in only 5 of 8 dated ones. Taking the tail elsewhere
#      hands a session stale entries while calling them recent -- wrong AND looks right.
grep -q 'INDEX_HEADING' hooks/context/context-floor.py \
  && ok "the floor detects a rule-library file and emits its index" \
  || no "every observed file is treated as a chronology" "antifragile's index is the entry point its own text names"
grep -q 'def newest' hooks/context/context-floor.py \
  && ok "recency is computed from entry DATES, not file position" \
  || no "the floor takes the tail as the newest" "true for only 5 of 8 files measured"
grep -q 'rule library\|RULE LIBRARY' "$CM" \
  && ok "CLAUDE.md explains why antifragile is read differently" \
  || no "the rule-library exception is unexplained" "an unexplained exception gets normalised away"

echo
echo " the floor carries LEARNED CONTENT, in all four copies"
# A floor of headings alone leaves a session knowing what EXISTS and nothing the system
# has LEARNED -- so every close-day append changes no later behaviour and the compounding
# is invisible at exactly the moment it should be most visible. Each copy must name the
# one-call floor and say why it carries entry bodies.
# Fragments are short on purpose: "the loop does not close" wraps as "the loop" /
# "does not close" in the .ps1 string array.
for pair in "CLAUDE.md:$CM" "AGENTS.md:AGENTS.md" "the wrapper:$WR" "the .ps1:$PS1"; do
  label="${pair%%:*}"; f="${pair#*:}"
  grep -q 'context-floor.py' "$f" \
    && ok "$label names the one-call floor" \
    || no "$label leaves the floor to be assembled by hand" \
          "a hand-assembled floor gets done partially, and nothing afterwards can tell"
  grep -qi 'does not close' "$f" \
    && ok "$label says why the floor carries content (the loop)" \
    || no "$label gives no reason for reading entry bodies" \
          "an unexplained content read gets trimmed back to titles on the next edit"
  # NOT 'last 5'. Widening this to accept either spelling is what let CLAUDE.md keep the
  # measured-false claim ("append-ordered, so its newest end is what the last sessions
  # wrote") while three other copies were corrected -- a guard loosened to make a test go
  # green instead of fixing the file, which is the failure this suite exists to catch.
  grep -qiE 'newest 5|5 newest|newest five|five newest' "$f" \
    && ok "$label states the recency slice as NEWEST, not last" \
    || no "$label does not say how much of observed/ is read" "the floor is then unbounded or unspecified"
done

echo
echo " the ladder has a TOP -- rung 3 must be reachable, not just the floor"
# The first version of this rule was a BINARY: yes -> declared/, no -> the map. It had no
# instruction that could ever produce a full read, while context-rungs.py was telling small
# vaults to "read ALL of it (rung 3)". The tool and the rule disagreed at the top of the
# ladder -- the same drift as floor-vs-rung-1, caught one rung higher. So each copy must
# state that reading everything is reachable, and WHEN, or a session on a small vault gets
# advice from the tool that the rule cannot carry out.
#
# Match "context itself" and not the full sentence: it wraps mid-phrase in the .sh preamble
# and mid-array-element in the .ps1, and a long-phrase grep scores zero on text containing it.
for pair in "CLAUDE.md:$CM" "AGENTS.md:AGENTS.md" "the wrapper:$WR" "the .ps1:$PS1"; do
  label="${pair%%:*}"; f="${pair#*:}"
  # The maximum must name ALL THREE corpora. The first version of this check said "both
  # folders" -- which passed while ventures/ was entirely absent from the rule, i.e. the
  # assertion encoded the same blind spot the rule had.
  if grep -qi "every file in" "$f" && grep -qi "venture" "$f"; then
    ok "$label names the full read as a reachable maximum, ventures included"
  else
    no "$label offers no complete path to a full read" \
       "the tool tells small vaults to read everything, and 'everything' includes ventures/"
  fi
  if grep -qi "context itself" "$f"; then
    ok "$label says WHEN a full read is right at any size"
  else
    no "$label makes the full read a function of size alone" \
       "a task that synthesises across the whole corpus needs it on a large vault too"
  fi
done

# The tool must carry the same top rung, or Bucket 31 advises something no rule supports.
grep -q 'TASK IS THE CONTEXT ITSELF' hooks/context/context-rungs.py \
  && ok "context-rungs.py names the rung-3 case for large vaults too" \
  || no "the tool only offers rung 3 to small vaults" "then a synthesis task on a big vault has no sanctioned read"

# And size, never age -- a long-standing light vault is small; a young heavy one is not.
for pair in "CLAUDE.md:$CM" "the skill:skills/aios/right-context/SKILL.md"; do
  label="${pair%%:*}"; f="${pair#*:}"
  grep -qiE "size decides|size is the variable|never its age|not age" "$f" \
    && ok "$label keys the decision on size, not vault age" \
    || no "$label implies age decides" "age only correlates; a quiet five-year vault is small"
done

echo
echo " the floor stays UNCONDITIONAL -- the skill may hold judgment, never the floor"
# The measured failure was workers ignoring an unenforced rule (1 of 28 loaded nothing;
# 6 loaded one or two files). A floor that lives in a skill you must remember to load
# inherits exactly that failure. So: CLAUDE.md keeps the floor, the skill keeps the ladder.
SK="skills/aios/right-context/SKILL.md"
[ -f "$SK" ] && ok "the right-context skill exists" \
             || no "no right-context skill" "the hard-case ladder has nowhere to live but CLAUDE.md, which every session pays for"

if grep -qiE "every heading in both folders|grep -h '\^#|### entry titles" "$CM"; then
  ok "CLAUDE.md still carries the floor itself"
else
  no "the floor is no longer stated in CLAUDE.md" \
     "if the floor moved into a skill, a worker that never loads the skill has no floor at all"
fi

for pair in "CLAUDE.md:$CM" "the wrapper:$WR" "the .ps1:$PS1"; do
  label="${pair%%:*}"; f="${pair#*:}"
  grep -qi "right-context" "$f" \
    && ok "$label points at the skill for the hard cases" \
    || no "$label never mentions right-context" "the escalation path exists but nothing routes to it"
done

grep -q "skills/aios/right-context" skills/_index.md 2>/dev/null || grep "right-context" skills/_index.md >/dev/null \
  && ok "the skill is registered in skills/_index.md" \
  || no "skill not registered" "an unregistered skill is not resolvable by name"

echo
echo " the narrowing stays measured"
HK="plugins/aios/commands/housekeeping.md"
if grep -q "Spawned workers that loaded no operator context" "$HK"; then
  ok "housekeeping reports workers that loaded nothing"
else
  no "nothing measures whether the floor is firing" \
     "a narrowing justified by a measurement must keep being measured, or the justification expires silently"
fi
grep -qiE 'Primary sessions are the CONTROL' "$HK" \
  && ok "and that check carries its own control" \
  || no "the bucket has no control" "a scan that cannot see a primary's reads cannot be trusted about a worker's"

printf '\n%d passed · %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
