#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# pre-push must refuse a push to an owner the operator declared off-limits —
# and must be INERT until the operator declares one.
#
# The push is the one place the destination is unambiguous, so this is the guard
# that does not depend on a command-line pattern matching. Every case below runs
# the hook directly with (remote-name, url) the way git invokes it, against a
# scratch global gitconfig so the machine's real list is never read or touched.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
H=hooks/git/pre-push
[ -x "$H" ] || { echo "::error::$H missing or not executable"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# Isolate git's GLOBAL config by relocating HOME (and XDG) for every hook run. Do not use
# GIT_CONFIG_GLOBAL for this: git < 2.32 ignores it, and on such a git a `--global` write
# from this test lands in the developer's real ~/.gitconfig — measured once, and it
# silently replaced a real blocked-owner list with this file's fixture. HOME works on
# every git that exists.
export HOME="$T" XDG_CONFIG_HOME="$T/xdg"; mkdir -p "$XDG_CONFIG_HOME"
unset GIT_CONFIG_GLOBAL

run(){ "$H" origin "$1" >/dev/null 2>&1; echo $?; }

echo "── inert until configured (a fresh clone must never be blocked by someone else's list) ──"
[ "$(run https://github.com/AcmeCorp/x.git)" = "0" ] && ok "no list → exit 0" || no "blocked with no list configured" "a stranger's clone would be unable to push anywhere"

printf '[aios]\n\tblockedRemoteOwners = AcmeCorp anotherorg\n' > "$HOME/.gitconfig"   # fixture, in the scratch HOME only

echo "── blocked owners, both URL shapes, case-insensitive ──"
[ "$(run https://github.com/AcmeCorp/repo.git)" = "1" ] && ok "https URL to a blocked owner → exit 1" || no "https URL to blocked owner passed"
[ "$(run git@github.com:anotherorg/repo.git)" = "1" ]  && ok "ssh URL to a blocked owner → exit 1"   || no "ssh URL to blocked owner passed"
[ "$(run https://github.com/ACMECORP/repo.git)" = "1" ] && ok "owner match is case-insensitive"     || no "ACMECORP (uppercase) passed" "the segment compare must lowercase both sides"
[ "$(run https://github.com/AcmeCorp/repo.git/)" = "1" ] && ok "trailing slash does not bypass the block" || no "URL with a trailing slash passed" "the owner parsed as the repo name"
[ "$(run git@github.com:AcmeCorp/repo.git/)" = "1" ]   && ok "ssh URL with a trailing slash is still blocked" || no "ssh URL with trailing slash passed"

echo "── the block message never echoes credentials embedded in the URL ──"
msg=$("$H" origin "https://user:FAKETOKEN0000@github.com/AcmeCorp/repo.git" 2>&1 >/dev/null)
printf '%s' "$msg" | grep 'FAKETOKEN0000' >/dev/null && no "block message printed the token from the URL" "stderr is logged by routines and pasted into issues" || ok "credentials in the URL are redacted in the message"
printf '%s' "$msg" | grep '<redacted>@github.com' >/dev/null && ok "redaction marker present" || no "redaction marker missing" "the URL should still be recognisable"

echo "── allowed owners, including one that merely CONTAINS a blocked name ──"
[ "$(run https://github.com/someone/aios.git)" = "0" ]        && ok "unrelated owner → exit 0"          || no "unrelated owner blocked"
[ "$(run git@github.com:someone/karma.git)" = "0" ]           && ok "unrelated ssh owner → exit 0"      || no "unrelated ssh owner blocked"
[ "$(run https://github.com/AcmeCorpOSS/x.git)" = "0" ]       && ok "AcmeCorpOSS is not AcmeCorp (whole-segment match)" || no "prefix match leaked: AcmeCorpOSS blocked"

echo "── the escape hatch is explicit and loud ──"
out=$(AIOS_ALLOW_BLOCKED_REMOTE=1 "$H" origin https://github.com/AcmeCorp/x.git 2>&1); rc=$?
[ "$rc" = "0" ] && ok "AIOS_ALLOW_BLOCKED_REMOTE=1 → exit 0" || no "escape hatch did not allow the push"
case "$out" in *"AIOS_ALLOW_BLOCKED_REMOTE=1"*) ok "the override announces itself on stderr" ;; *) no "override was silent" "a silent bypass is the thing this hook exists to prevent" ;; esac

echo "── the refusal says what to do ──"
out=$("$H" origin https://github.com/AcmeCorp/x.git 2>&1)
case "$out" in *"aios.blockedRemoteOwners"*) ok "refusal names the config key" ;; *) no "refusal does not say how to change the list" ;; esac
case "$out" in *"AcmeCorp"*) ok "refusal names the owner it matched" ;; *) no "refusal does not name the owner" ;; esac

echo "── vault history guard (#371): a vault's history never goes to a remote but origin ──"
HK="$(pwd)/$H"
G(){ git -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
V="$T/vault"; mkdir -p "$V/vault/00 - notes" "$V/hooks"; (
  cd "$V" && git init -q -b main . && printf 'repo=x\nhash=abc\n' > .aios-update && echo f > hooks/x.py \
  && G add -A && G commit -qm framework && echo "private" > "vault/00 - notes/me.md" && G add -A && G commit -qm "my notes"
) >/dev/null 2>&1
git init -q --bare "$T/fork.git"; git init -q --bare "$T/origin.git"
git -C "$V" remote add origin "$T/origin.git"; git -C "$V" remote add fork "$T/fork.git"
tip=$(git -C "$V" rev-parse HEAD); Z=0000000000000000000000000000000000000000
vh(){ (cd "$V" && printf 'refs/heads/main %s refs/heads/main %s\n' "$2" "${3:-$Z}" | env -u CLAUDECODE "$HK" "$1" "$T/$1.git" 2>"$T/vh.err"); echo $?; }
[ "$(vh fork "$tip")" = 1 ] && ok "a vault branch whose history touches vault/: refused to a fork" || no "vault history was allowed to a fork" "$(cat "$T/vh.err")"
grep -q 'never contribute from your vault' "$T/vh.err" && grep -q '1 commit(s)' "$T/vh.err" \
  && ok "the refusal counts the commits and points to the contribution path" || no "refusal text" "$(cat "$T/vh.err")"
[ "$(vh origin "$tip")" = 0 ] && ok "the same push to origin (the vault's own remote): allowed" || no "a push to origin was refused"
[ "$( (cd "$V" && printf 'refs/heads/main %s refs/heads/main %s\n' "$tip" "$Z" | AIOS_ALLOW_VAULT_PUSH=1 env -u CLAUDECODE "$HK" fork "$T/fork.git" 2>"$T/vh.err"); echo $?)" = 0 ] \
  && grep -q 'AIOS_ALLOW_VAULT_PUSH=1' "$T/vh.err" && ok "AIOS_ALLOW_VAULT_PUSH=1: allowed, and it says so" || no "escape hatch" "$(cat "$T/vh.err")"
[ "$(vh fork "$Z" "$tip")" = 0 ] && ok "deleting a branch on the fork sends no history: not this guard's business" || no "a deletion was refused"
# Only what is SENT counts: once the fork already has the vault commits, a framework-only commit goes.
G -C "$V" push -q --no-verify fork main 2>/dev/null; G -C "$V" fetch -q fork 2>/dev/null
echo g > "$V/hooks/y.py"; G -C "$V" add -A; G -C "$V" commit -qm "framework only"
[ "$(vh fork "$(git -C "$V" rev-parse HEAD)" "$tip")" = 0 ] && ok "a new framework-only commit on top of what the fork has: allowed" || no "refused although nothing sent touches vault/" "$(cat "$T/vh.err")"
# A repo that is not a vault (canonical ships a template vault/ and has no .aios-update): inert.
C="$T/canonical"; mkdir -p "$C/vault"; ( cd "$C" && git init -q -b main . && echo t > vault/template.md && G add -A && G commit -qm t ) >/dev/null 2>&1
[ "$( (cd "$C" && printf 'refs/heads/main %s refs/heads/main %s\n' "$(git rev-parse HEAD)" "$Z" | env -u CLAUDECODE "$HK" fork "$T/fork.git" 2>/dev/null); echo $?)" = 0 ] \
  && ok "canonical (template vault/, no .aios-update): pushes to a fork as before" || no "canonical was blocked"
# End to end through git itself: nothing leaves before the refusal.
git init -q --bare "$T/fork2.git"; git -C "$V" remote add fork2 "$T/fork2.git"
( cd "$V" && env -u CLAUDECODE git -c core.hooksPath="$(dirname "$HK")" push -q fork2 main ) >/dev/null 2>&1; rc=$?
[ "$rc" != 0 ] && [ -z "$(git -C "$T/fork2.git" rev-list --all 2>/dev/null)" ] \
  && ok "a real git push to a new fork is refused and the fork receives no commit" || no "real push: rc=$rc, fork has $(git -C "$T/fork2.git" rev-list --all 2>/dev/null | wc -l | tr -d ' ') commit(s)"

echo
echo "── $PASS passed, $FAIL failed ──"
[ "$FAIL" -eq 0 ]
