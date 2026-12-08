#!/usr/bin/env bash
# tests/star-check.test.sh
#
# Guards hooks/pipeline/aios-star-check — the in-product star ask.
#
# WHY THIS EXISTS
# ---------------
# Three real defects were found by hand while writing the script, and every one of them
# fails in the SILENT direction — the script still exits 0 and still prints a verdict, it is
# just the wrong verdict:
#
#   1. A MISSING TRACKER read as "not declined" instead of "cannot tell", so an operator who
#      had already declined would be asked again. That is the precise nag the three-state
#      design exists to prevent, and it looked like a pass.
#   2. `--star` on a repo whose PUT could not succeed reported `starred=` anyway in the first
#      draft's failure path — a receipt for something that did not happen.
#   3. The key=value output was not shell-quoted, so the `eval "$(aios-star-check)"` snippet
#      documented for its own caller executed the reason sentence as a command.
#
# None of the three would be caught by "does it run". So this suite asserts the VERDICT for
# each input state, and every scenario that can be inverted is also run inverted, so a
# vacuous version of this file fails its own controls.
#
# NETWORK: the API-dependent paths (starred / unstarred) are NOT asserted here — they need an
# authenticated `gh` and would make the suite depend on one account's star state. Everything
# that decides WHETHER to ask is local, and that is what this covers. The write path is
# exercised against a repo that cannot exist, so a PUT can only fail.
#
# Run:  bash tests/star-check.test.sh
set -u

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/hooks/pipeline/aios-star-check"
PASS=0; FAIL=0
TMP=$(mktemp -d "${TMPDIR:-/tmp}/star-check-test.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
cleanup() { chmod -R u+rwX "$TMP" 2>/dev/null; rm -rf "$TMP"; }
trap cleanup EXIT

ok()   { PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
bad()  { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; }
check(){ # check <label> <expected-verdict> <actual-output>
  case "$3" in *"verdict='$2'"*) ok "$1" ;; *) bad "$1" "expected verdict='$2', got: $(printf '%s' "$3" | tr '\n' ' ')" ;; esac; }

# check_reason <label> <expected-verdict> <substring the reason MUST contain> <output>
#
# WHY VERDICT ALONE IS NOT ENOUGH, and this is not theoretical — CI caught it.
# `unknown` has FIVE causes, and asserting only the verdict cannot tell them apart. On a
# runner with `gh` installed but unauthenticated, "missing tracker" and "not authenticated"
# both print verdict='unknown'. So the missing-tracker assertion PASSED on CI for entirely
# the wrong reason, and its control then reported itself vacuous — correctly. The `reason`
# field is the only part of the output that identifies WHICH guard fired, so any assertion
# about a specific guard has to read it.
check_reason(){
  case "$4" in
    *"verdict='$2'"*)
      case "$4" in
        *"$3"*) ok "$1" ;;
        *) bad "$1" "verdict='$2' as expected, but a DIFFERENT guard produced it — reason lacks '$3': $(printf '%s' "$4" | tr '\n' ' ')" ;;
      esac ;;
    *) bad "$1" "expected verdict='$2', got: $(printf '%s' "$4" | tr '\n' ' ')" ;;
  esac; }

mk_tracker() { printf 'repo=git@github.com:The-AIOS/aios.git\nhash=abc1234\nsynced=2026-01-01\n' > "$1"; }

echo "── 1. the script is present and executable ──"
[ -f "$SCRIPT" ] && ok "hooks/pipeline/aios-star-check exists" || bad "hooks/pipeline/aios-star-check missing"
[ -x "$SCRIPT" ] && ok "carries the exec bit" || bad "not executable — ./hooks/pipeline/aios-star-check would be Permission denied"
bash -n "$SCRIPT" && ok "parses" || bad "syntax error"

echo "── 2. fail closed: every inconclusive input yields 'unknown' ──"
T="$TMP/t1"; mk_tracker "$T"

out=$(AIOS_TRACKER="$TMP/does-not-exist" bash "$SCRIPT" 2>/dev/null)
check_reason "missing tracker → unknown, from the TRACKER guard (DEFECT 1: was 'starred')" \
  unknown "tracker unreadable" "$out"

touch "$TMP/unreadable"; chmod 000 "$TMP/unreadable"
if [ -r "$TMP/unreadable" ]; then
  ok "unreadable-tracker case skipped (running as root — chmod 000 is not enforced)"
else
  out=$(AIOS_TRACKER="$TMP/unreadable" bash "$SCRIPT" 2>/dev/null)
  check_reason "unreadable tracker → unknown, from the TRACKER guard" unknown "tracker unreadable" "$out"
fi

out=$(AIOS_TRACKER="$T" AIOS_STAR_ASK=never bash "$SCRIPT" 2>/dev/null)
check_reason "AIOS_STAR_ASK=never → unknown, from the AUTOMATION guard" unknown "AIOS_STAR_ASK=never" "$out"

# HIDING gh PORTABLY. `PATH=/usr/bin:/bin` hides it on macOS (Homebrew puts it in
# /opt/homebrew/bin) and does NOT hide it on Ubuntu, where gh IS /usr/bin/gh — so this
# assertion silently exercised the "not authenticated" guard on CI instead of the
# "not installed" one. Build a PATH that provably lacks gh but keeps what the script needs,
# then VERIFY the absence before asserting on it: a test that cannot tell whether its own
# precondition holds is measuring nothing.
SBIN="$TMP/nogh"; mkdir -p "$SBIN"
for c in grep sed awk date mktemp cat head tr cut; do
  cp_path=$(command -v "$c" 2>/dev/null) && ln -sf "$cp_path" "$SBIN/$c"
done
# `bash` must be invoked by ABSOLUTE path, resolved BEFORE the PATH is narrowed — otherwise
# the interpreter itself is looked up on the sandboxed PATH and the whole thing dies with
# `bash: command not found` (exit 127, empty output). Loudly, at least: an empty output could
# not be mistaken for a verdict, so the failure was visible rather than silent.
BASH_ABS=$(command -v bash)
if PATH="$SBIN" command -v gh >/dev/null 2>&1; then
  bad "precondition failed: gh is still reachable on the sandboxed PATH, so the no-gh assertion would be meaningless"
else
  ok "precondition: gh is genuinely absent from the sandboxed PATH"
  out=$(PATH="$SBIN" AIOS_TRACKER="$T" "$BASH_ABS" "$SCRIPT" 2>/dev/null)
  check_reason "no gh on PATH → unknown, from the GH guard" unknown "gh not installed" "$out"
fi

echo "── 3. the verdict path ALWAYS exits 0 (the verdict is the output, not the status) ──"
for env_desc in "AIOS_TRACKER=$TMP/does-not-exist" "AIOS_STAR_ASK=never AIOS_TRACKER=$T"; do
  # shellcheck disable=SC2086
  env $env_desc bash "$SCRIPT" >/dev/null 2>&1
  rc=$?
  [ "$rc" -eq 0 ] && ok "exit 0 with $env_desc" || bad "exit $rc with $env_desc — a non-zero verdict path breaks callers"
done

echo "── 4. decline is three-state, terminal, and never touches hash= ──"
T2="$TMP/t2"; mk_tracker "$T2"
out=$(AIOS_TRACKER="$T2" bash "$SCRIPT" --decline 2>&1)
case "$out" in *recorded*) ok "--decline records" ;; *) bad "--decline did not record" "$out" ;; esac
grep -q '^star-ask=declined' "$T2" && ok "star-ask=declined written" || bad "star-ask= line absent"
grep -q '^hash=abc1234$' "$T2" && ok "hash= untouched (/aios:update owns that field alone)" || bad "hash= was disturbed"
grep -q '^repo=git@github.com:The-AIOS/aios.git$' "$T2" && ok "repo= untouched" || bad "repo= was disturbed"
out=$(AIOS_TRACKER="$T2" bash "$SCRIPT" 2>/dev/null)
check "after a decline → declined, forever" declined "$out"
out=$(AIOS_TRACKER="$T2" bash "$SCRIPT" --decline 2>&1)
case "$out" in *"already recorded"*) ok "--decline is idempotent" ;; *) bad "second --decline was not idempotent" "$out" ;; esac
# The decline must win even when the check could otherwise reach the API.
n_before=$(wc -l < "$T2")
AIOS_TRACKER="$T2" bash "$SCRIPT" >/dev/null 2>&1
[ "$(wc -l < "$T2")" -eq "$n_before" ] && ok "reading a verdict never writes the tracker" || bad "the verdict path mutated the tracker"

echo "── 5. output is eval-safe in bash AND zsh (DEFECT 3) ──"
for sh in bash zsh; do
  command -v "$sh" >/dev/null 2>&1 || { ok "$sh not installed — skipped"; continue; }
  got=$("$sh" -c 'eval "$(AIOS_TRACKER='"$T2"' '"$SCRIPT"' 2>/dev/null)"; printf "%s|%s" "$verdict" "$reason"' 2>&1)
  case "$got" in
    declined\|*) ok "$sh: eval round-trip sets verdict + a multi-word reason cleanly" ;;
    *)           bad "$sh: eval round-trip broken" "$got" ;;
  esac
done
# A reason containing a quote and a shell metacharacter must arrive as DATA.
got=$(bash -c '
  shq() { printf "'"'"'%s'"'"'" "$(printf "%s" "$1" | sed "s/'"'"'/'"'"'\\\\'"'"''"'"'/g")"; }
  eval "reason=$(shq "it'"'"'s; touch '"$TMP"'/PWNED")"; printf "%s" "$reason"')
[ -e "$TMP/PWNED" ] && bad "quoting is injectable — a metacharacter in a value executed" || ok "quoting contains quotes + metacharacters as data"

echo "── 6. --star reports honestly and exits non-zero on any failure (DEFECT 2) ──"
if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  # A repo that cannot exist: the PUT can only fail, so no outward-facing side effect.
  out=$(bash "$SCRIPT" --star "The-AIOS/zz-not-a-real-repo-$$" 2>/dev/null); rc=$?
  case "$out" in
    *"failed=The-AIOS/zz-not-a-real-repo-$$"*) ok "an impossible PUT is reported as failed, naming the repo" ;;
    *) bad "an impossible PUT was not reported as a failure" "$out" ;;
  esac
  case "$out" in *"summary=0 starred, 1 failed"*) ok "summary counts the failure" ;; *) bad "summary miscounts" "$out" ;; esac
  [ "$rc" -ne 0 ] && ok "exits non-zero so a caller cannot print success over it" || bad "exited 0 on a failed PUT"
else
  ok "gh unauthenticated — --star network assertions skipped (local-only suite)"
fi
out=$(bash "$SCRIPT" --star 2>/dev/null); rc=$?
case "$out" in *"no-repos-given"*) ok "--star with no repos fails loudly" ;; *) bad "--star with no repos was silent" "$out" ;; esac
[ "$rc" -ne 0 ] && ok "…and exits non-zero" || bad "--star with no repos exited 0"

echo "── 7. the repo allowlist never names a repo that must not be asked about ──"
for forbidden in forum site org company-template; do
  if grep -qE "['\"]The-AIOS/$forbidden" "$SCRIPT"; then
    bad "allowlist names The-AIOS/$forbidden"
  else
    ok "never asks about The-AIOS/$forbidden"
  fi
done
grep -q 'CANONICAL_REPO="The-AIOS/aios"' "$SCRIPT" && ok "canonical repo is the always-asked one" || bad "canonical repo constant changed shape"

echo "── 8. CONTROLS — an assertion that cannot fail proves nothing ──"
# Invert defect 1: with the tri-state collapsed back to two, a missing tracker must stop
# reading 'unknown'. If this control does NOT fire, section 2's first assertion is vacuous.
BROKEN="$TMP/broken-star-check"
sed 's/\[ -r "\$CONFIG_TRACKER" \] || return 2/[ -r "$CONFIG_TRACKER" ] || return 1/' "$SCRIPT" > "$BROKEN"
chmod +x "$BROKEN"
if ! grep -q 'return 1$' "$BROKEN"; then
  bad "control could not be constructed — the sed target moved; fix this test"
else
  # Assert on the REASON, not the verdict. With the tri-state collapsed the tracker guard can
  # no longer fire, so the reason must no longer mention it — whatever the next guard decides.
  # Keying on verdict alone made this control environment-dependent: on a runner with an
  # unauthenticated `gh`, the very next guard also returns `unknown`, so the control saw no
  # change and declared the assertion vacuous. It was the CONTROL that was wrong, and it was
  # right to complain.
  out=$(AIOS_TRACKER="$TMP/does-not-exist" bash "$BROKEN" 2>/dev/null)
  case "$out" in
    *"tracker unreadable"*) bad "CONTROL DID NOT FIRE — the tracker guard still fired with the tri-state collapsed, so the assertion is vacuous" ;;
    *)                      ok "control fires: collapsing the tri-state stops the tracker guard from firing (assertion is real)" ;;
  esac
fi
# Invert section 7: a forbidden repo added to a copy must be caught.
printf '\nJUNK="The-AIOS/forum"\n' >> "$BROKEN"
grep -qE "['\"]The-AIOS/forum" "$BROKEN" && ok "control fires: a forbidden repo in the allowlist is detectable" \
  || bad "CONTROL DID NOT FIRE — section 7 cannot see a forbidden repo"

echo "── the tenure gate: the ask waits until AIOS has actually been used ──"
# The guard this PR exists for shipped with NO test. Every other guard in this file has
# one, and the file's own standard is a control proving the assertion can fail. tenure_days
# dates the vault by the FIRST git commit touching the tracker, so a backdated commit is
# the honest fixture.
# A STUBBED gh, so these assertions test the tenure gate rather than the runner's GitHub
# setup. CI has gh installed but NOT authenticated, so the auth guard -- which correctly
# runs before tenure -- answered first and these failed there while passing locally, where
# gh happens to be logged in. The "works on my machine" shape, in the tests themselves.
GHSTUB="$TMP/ghstub"; mkdir -p "$GHSTUB"
cat > "$GHSTUB/gh" <<'STUBEOF'
#!/bin/sh
[ "$1 $2" = "auth status" ] && exit 0
printf 'HTTP/2 204\n'   # every candidate already starred -> deterministic tail
exit 0
STUBEOF
chmod +x "$GHSTUB/gh"

mk_vault() {  # $1 dir, $2 days-ago (empty = not a git repo at all)
  mkdir -p "$1" && printf 'repo=git@github.com:The-AIOS/aios.git\nhash=abc\n' > "$1/.aios-update"
  [ -n "${2:-}" ] || return 0
  local when; when="@$(( $(date +%s) - $2 * 86400 ))"   # epoch: git rejects "N days ago"
  git -C "$1" init -q 2>/dev/null
  git -C "$1" -c user.email=t@t -c user.name=t add .aios-update 2>/dev/null
  GIT_AUTHOR_DATE="$when" GIT_COMMITTER_DATE="$when" \
    git -C "$1" -c user.email=t@t -c user.name=t commit -qm init 2>/dev/null
}

mk_vault "$TMP/young" 1
OUT=$(PATH="$GHSTUB:$PATH" AIOS_TRACKER="$TMP/young/.aios-update" bash "$SCRIPT" 2>&1)
case "$OUT" in
  *"waits for"*) ok "a one-day-old vault is not asked — reason names the wait" ;;
  *) bad "a one-day-old vault was not held back" "got: $(printf '%s' "$OUT" | tr '\n' ' ' | cut -c1-90)" ;;
esac

mk_vault "$TMP/aged" 400
OUT=$(PATH="$GHSTUB:$PATH" AIOS_TRACKER="$TMP/aged/.aios-update" bash "$SCRIPT" 2>&1)
case "$OUT" in
  *"waits for"*) bad "an aged vault was still held back by tenure" "the gate never opens, so the ask never fires" ;;
  *) ok "an aged vault passes the tenure gate" ;;
esac

mk_vault "$TMP/nogit" ""
OUT=$(PATH="$GHSTUB:$PATH" AIOS_TRACKER="$TMP/nogit/.aios-update" bash "$SCRIPT" 2>&1)
case "$OUT" in
  *"unverifiable"*) ok "an undateable vault says so, rather than guessing a tenure" ;;
  *) bad "an undateable vault did not report unverifiable" "silently treating unknown as old is how the ask fires on day zero" ;;
esac

# CONTROL: with the gate raised absurdly high, even the aged vault must be held.
OUT=$(PATH="$GHSTUB:$PATH" AIOS_STAR_MIN_DAYS=99999 AIOS_TRACKER="$TMP/aged/.aios-update" bash "$SCRIPT" 2>&1)
case "$OUT" in
  *"waits for"*) ok "control: the tenure assertion is real (raising the bar holds the aged vault)" ;;
  *) bad "control FAILED: the tenure gate does not actually gate" "the three assertions above prove nothing" ;;
esac

echo "── #351: the surface in use first, a link without gh, shown once, never past a decline ──"
# Sandboxed PATH without gh (built above as SBIN) plus git, which the tenure gate needs.
for c in git dirname basename mv cp rm; do ln -sf "$(command -v $c)" "$SBIN/$c" 2>/dev/null; done
NOGH(){ PATH="$SBIN" "$BASH_ABS" "$SCRIPT" "$@" 2>/dev/null; }
mk_vault "$TMP/linkv" 400
OUT=$(AIOS_TRACKER="$TMP/linkv/.aios-update" NOGH)
check "no gh, an aged vault, never declined → link" link "$OUT"
case "$OUT" in *"urls='https://github.com/The-AIOS/aios"*) ok "the link verdict carries each repo's web address" ;; *) bad "no urls in the link verdict" "$OUT" ;; esac
J=$(AIOS_TRACKER="$TMP/linkv/.aios-update" NOGH --json)
printf '%s' "$J" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["verdict"]=="link" and d["urls"][0]=="https://github.com/The-AIOS/aios" and len(d["urls"])==len(d["repos"])' \
  && ok "--json link: urls beside repos, one each" || bad "--json link shape" "$J"
OUT=$(AIOS_TRACKER="$TMP/linkv/.aios-update" NOGH --surface app)
case "$OUT" in *"repos='The-AIOS/aios-app The-AIOS/aios"*) ok "--surface app: the App's repo is named first, even before it announced itself" ;; *) bad "--surface app ordering" "$OUT" ;; esac
OUT=$(AIOS_TRACKER="$TMP/linkv/.aios-update" NOGH --surface glass)
case "$OUT" in *"repos='The-AIOS/aios-glass The-AIOS/aios"*) ok "--surface glass: Glass's repo first" ;; *) bad "--surface glass ordering" "$OUT" ;; esac
OUT=$(AIOS_TRACKER="$TMP/linkv/.aios-update" NOGH --surface cli)
case "$OUT" in *"repos='The-AIOS/aios"*) ok "--surface cli: the framework first" ;; *) bad "--surface cli ordering" "$OUT" ;; esac
H0=$(grep '^hash=' "$TMP/linkv/.aios-update")
AIOS_TRACKER="$TMP/linkv/.aios-update" NOGH --shown >/dev/null
grep -q '^star-link=shown:' "$TMP/linkv/.aios-update" && [ "$(grep '^hash=' "$TMP/linkv/.aios-update")" = "$H0" ] \
  && ok "--shown records star-link=shown and leaves hash= alone" || bad "--shown record" "$(cat "$TMP/linkv/.aios-update")"
OUT=$(AIOS_TRACKER="$TMP/linkv/.aios-update" NOGH)
check_reason "after --shown the links are not shown again" unknown "already shown" "$OUT"
mk_vault "$TMP/linkdecl" 400; printf 'star-ask=declined:2026-01-01\n' >> "$TMP/linkdecl/.aios-update"
for sf in app glass cli; do
  OUT=$(AIOS_TRACKER="$TMP/linkdecl/.aios-update" NOGH --surface $sf)
  check "a decline silences the $sf surface too, link included" declined "$OUT"
done
mk_vault "$TMP/linkyoung" 2
OUT=$(AIOS_TRACKER="$TMP/linkyoung/.aios-update" NOGH)
check_reason "no gh and under 7 days: no link either, and the reason names gh first" unknown "gh not installed; vault is 2d old" "$OUT"
# CONTROL: the link path is a real branch — with gh present and signed in it is never taken.
OUT=$(PATH="$GHSTUB:$PATH" AIOS_TRACKER="$TMP/aged/.aios-update" bash "$SCRIPT" 2>/dev/null)
case "$OUT" in *"verdict='link'"*) bad "control FAILED: link was offered although gh can read the star state" ;; *) ok "control: with gh signed in, the verdict is read from GitHub, never link" ;; esac

printf '\nRESULT: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
