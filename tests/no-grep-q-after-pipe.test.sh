#!/usr/bin/env bash
# tests/no-grep-q-after-pipe.test.sh
#
# Under `set -o pipefail`, `writer | grep -q PAT` can fail on a MATCH: grep -q exits at the first
# hit, the writer gets SIGPIPE on its next write, and pipefail reports the writer's 141. The check
# then reads "not found" on some runs and not others (fortress-ladder flaked exactly this way). The
# house form is `writer | grep PAT >/dev/null`: same exit status, and grep reads to the end.
#
# The sweep converted every instance in the pipefail suites; this keeps the class closed. A mutant
# control runs first, so a scanner that matches nothing cannot pass.
#
# `writer | head -1 | grep PAT` fails the same way: head exits after its line, and the writer's 141
# becomes the pipeline's status even though grep matched. The house form gives head the text without
# a writer (`head -1 <<<"$TEXT" | grep PAT >/dev/null`), or keeps the line in a variable first. A head
# inside $( ) whose status nobody reads is fine, so only a head that feeds a grep is flagged.
set -u
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; [ -n "${2:-}" ] && echo "      $2"; FAIL=$((FAIL+1)); }
scan(){ grep -nE '\|[[:space:]]*grep([[:space:]]+-[A-Za-z]+)*[[:space:]]+-[A-Za-z]*q' "$1" | grep -vE '^[0-9]+:[[:space:]]*#' | grep -v '||'; }
scan_head(){ grep -nE '\|[[:space:]]*head([[:space:]][^|)]*)?\|[[:space:]]*grep' "$1" | grep -vE '^[0-9]+:[[:space:]]*#'; }

T="$(mktemp)"; trap 'rm -f "$T"' EXIT
printf 'set -o pipefail\nprintf x | grep -%sF x && echo hit\n' q > "$T"
[ -n "$(scan "$T")" ] && ok "control: the scanner flags a planted 'printf | grep -qF'" || no "control: scanner flagged nothing"
printf 'set -o pipefail\nprintf x | head -1 | gre%s x >/dev/null && echo hit\n' p > "$T"
[ -n "$(scan_head "$T")" ] && ok "control: the scanner flags a planted head between printf and grep" || no "control: the head scanner flagged nothing"
printf 'set -o pipefail\nhead -1 <<<"$X" | grep x >/dev/null\n[ "$(printf x | head -1)" = x ] && printf y | gre%s y >/dev/null\n' p > "$T"
[ -z "$(scan_head "$T")" ] && ok "control: the house form and a captured head are not flagged" || no "control: the head scanner flags a safe line" "$(scan_head "$T")"

bad=""; badh=""
for f in tests/*.sh; do
  grep -q 'pipefail' "$f" || continue
  hits="$(scan "$f")"; [ -n "$hits" ] && bad="$bad
$f: $hits"
  hits="$(scan_head "$f")"; [ -n "$hits" ] && badh="$badh
$f: $hits"
done
[ -z "$bad" ] && ok "no pipefail suite pipes into grep -q" || no "grep -q after a pipe (use 'grep PAT >/dev/null'):" "$bad"
[ -z "$badh" ] && ok "no pipefail suite pipes through head into grep" || no "head between a writer and grep (use 'head -1 <<<\"\$TEXT\" | grep PAT >/dev/null'):" "$badh"

echo "── RESULT: $PASS passed, $FAIL failed ──"
[ "$FAIL" = 0 ]
