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
T=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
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

echo "── vault history guard (#371): a vault's history goes to its declared private remote, and nowhere else ──"
HK="$(pwd)/$H"
G(){ git -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
V="$T/vault"; mkdir -p "$V/vault/00 - notes" "$V/hooks"; (
  cd "$V" && git init -q -b main . && printf 'repo=x\nhash=abc\n' > .aios-update && echo f > hooks/x.py \
  && G add -A && G commit -qm framework && echo "private" > "vault/00 - notes/me.md" && G add -A && G commit -qm "my notes"
) >/dev/null 2>&1
git init -q --bare "$T/mine.git"
tip=$(git -C "$V" rev-parse HEAD); Z=0000000000000000000000000000000000000000
# vh NAME URL [LOCAL_SHA [REMOTE_SHA]] -> exit code; stderr in $T/vh.err
vh(){ (cd "$V" && printf 'refs/heads/main %s refs/heads/main %s\n' "${3:-$tip}" "${4:-$Z}" | env -u CLAUDECODE "$HK" "$1" "$2" 2>"$T/vh.err"); echo $?; }
CANON=https://github.com/The-AIOS/aios.git; FORK=https://github.com/someone-else/aios.git; MINE="$T/mine.git"
[ "$(vh origin "$CANON")" = 1 ] && ok "origin = the public canonical URL (a fresh clone): refused, whatever the remote is called" || no "vault history was allowed to the canonical repo" "$(cat "$T/vh.err")"
grep -F 'no declared backup remote' "$T/vh.err" >/dev/null && grep -F 'git -C' "$T/vh.err" | grep -F 'config aios.vaultRemote' >/dev/null \
  && ok "nothing declared: the refusal gives the one step (declare the private remote)" || no "refusal step" "$(cat "$T/vh.err")"
grep -F 'AIOS_ALLOW_VAULT_PUSH' "$T/vh.err" >/dev/null && no "the refusal names the bypass flag (an agent would just rerun with it)" || ok "the refusal never names the bypass flag"
[ "$(vh origin "$MINE")" = 1 ] && ok "an undeclared remote, even the operator's own: refused until declared" || no "an undeclared remote was allowed"
git -C "$V" config aios.vaultRemote "$MINE"
[ "$(vh origin "$MINE")" = 0 ] && ok "the declared private remote: allowed" || no "the declared remote was refused" "$(cat "$T/vh.err")"
[ "$(vh origin "$MINE/")" = 0 ] && ok "the declared remote spelled with a trailing slash: still allowed" || no "a trailing slash defeated the match"
[ "$(vh fork "$FORK")" = 1 ] && grep -F 'declared private remote only' "$T/vh.err" >/dev/null \
  && ok "a fork under another owner: refused, naming the declared remote instead" || no "vault history was allowed to a fork" "$(cat "$T/vh.err")"
[ "$(vh origin "$CANON")" = 1 ] && ok "with a remote declared, origin pointing at canonical is still refused" || no "canonical allowed once something was declared"
[ "$(vh fork "$FORK" "$Z" "$tip")" = 0 ] && ok "deleting a branch sends no history: not this guard's business" || no "a deletion was refused"
[ "$(vh fork "$FORK" deadbeefdeadbeefdeadbeefdeadbeefdeadbeef)" = 1 ] && grep -F 'an unknown number of' "$T/vh.err" >/dev/null \
  && ok "a range that cannot be computed: refused, never guessed" || no "an uncomputable range was allowed" "$(cat "$T/vh.err")"
# Only what is SENT counts: a framework-only commit on top of what that remote already has goes.
git init -q --bare "$T/fork.git"; git -C "$V" remote add fork "$T/fork.git"
AIOS_ALLOW_VAULT_PUSH=1 G -C "$V" push -q fork main 2>/dev/null; G -C "$V" fetch -q fork 2>/dev/null
echo g > "$V/hooks/y.py"; G -C "$V" add -A; G -C "$V" commit -qm "framework only"
[ "$(vh fork "$T/fork.git" "$(git -C "$V" rev-parse HEAD)" "$tip")" = 0 ] && ok "a framework-only commit on top of what the remote already has: allowed" || no "refused although nothing sent touches vault/" "$(cat "$T/vh.err")"
# No tracking refs at all (a push to a URL, never fetched): what the remote already has is its own tip.
git init -q --bare "$T/url.git"; had=$(git -C "$V" rev-parse HEAD)
AIOS_ALLOW_VAULT_PUSH=1 G -C "$V" push -q "$T/url.git" main 2>/dev/null
echo h > "$V/hooks/z.py"; G -C "$V" add -A; G -C "$V" commit -qm "framework only, again"
[ "$(vh "$T/url.git" "$T/url.git" "$(git -C "$V" rev-parse HEAD)" "$had")" = 0 ] \
  && ok "no tracking refs (a push to a URL): the remote's tip counts as had, so a framework-only commit goes" || no "the remote's own tip was counted as leaving" "$(cat "$T/vh.err")"
# The escape hatch is used rarely and on purpose, and says so when it is.
rc=$( (cd "$V" && printf 'refs/heads/main %s refs/heads/main %s\n' "$tip" "$Z" | AIOS_ALLOW_VAULT_PUSH=1 env -u CLAUDECODE "$HK" fork "$FORK" 2>"$T/vh.err"); echo $?)
[ "$rc" = 0 ] && grep -F 'AIOS_ALLOW_VAULT_PUSH=1, so the vault history guard is skipped' "$T/vh.err" >/dev/null \
  && ok "AIOS_ALLOW_VAULT_PUSH=1: allowed, and announced in one line" || no "escape hatch: rc=$rc" "$(cat "$T/vh.err")"
# Not a vault (canonical ships a template vault/ and has no .aios-update): inert.
C="$T/canonical"; mkdir -p "$C/vault"; ( cd "$C" && git init -q -b main . && echo t > vault/template.md && G add -A && G commit -qm t ) >/dev/null 2>&1
[ "$( (cd "$C" && printf 'refs/heads/main %s refs/heads/main %s\n' "$(git rev-parse HEAD)" "$Z" | env -u CLAUDECODE "$HK" fork "$FORK" 2>/dev/null); echo $?)" = 0 ] \
  && ok "canonical (template vault/, no .aios-update): pushes as before" || no "canonical was blocked"
# End to end through git itself: a real push to an undeclared URL lands nothing.
git init -q --bare "$T/public.git"; git -C "$V" remote add public "$T/public.git"
( cd "$V" && env -u CLAUDECODE git -c core.hooksPath="$(dirname "$HK")" push -q public main ) >/dev/null 2>&1; rc=$?
[ "$rc" != 0 ] && [ -z "$(git -C "$T/public.git" rev-list --all 2>/dev/null)" ] \
  && ok "a real git push to an undeclared remote is refused and it receives no commit" || no "real push: rc=$rc, it has $(git -C "$T/public.git" rev-list --all 2>/dev/null | wc -l | tr -d ' ') commit(s)"

echo "── the rollout: aios-commit names a held push, and /aios:update Step 6.87 reads every remote shape ──"
AC="$(pwd)/hooks/vault/aios-commit"
W="$T/acv"; git init -q -b main "$W"; git init -q --bare "$T/acr.git"
( cd "$W" && printf 'repo=x\n' > .aios-update && mkdir -p vault && echo n > vault/n.md && G add -A && G commit -qm i \
  && git remote add origin "$T/acr.git" && git config branch.main.remote origin && git config branch.main.merge refs/heads/main \
  && git config core.hooksPath "$(dirname "$HK")" ) >/dev/null 2>&1
acommit(){ (cd "$W" && echo "$1" >> vault/n.md && env -u CLAUDECODE GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t "$AC" -m "$1" -- vault/n.md 2>&1); }
out=$(acommit one)
case "$out" in *"push held — this vault's backup remote is not declared yet"*"set up my vault backup"*) ok "aios-commit names an undeclared vault remote and the step (never 'cause not recognized')" ;; *) no "aios-commit did not name the held push" "$out" ;; esac
[ -z "$(git -C "$T/acr.git" rev-list --all 2>/dev/null)" ] && ok "and nothing reached the remote" || no "vault history reached an undeclared remote"
git -C "$W" config aios.vaultRemote "$T/acr.git"
out=$(acommit two)
case "$out" in *"pushed."*) ok "once declared, the next commit pushes, the held one with it" ;; *) no "declared push did not go" "$out" ;; esac
# Step 6.87's block, as written, under bash and zsh: an SSH host alias resolves through ssh -G.
STEP=$(awk '/^### 6\.87/{f=1} f && /^```bash$/{g=1; next} g && /^```$/{exit} g' plugins/aios/commands/update.md)
F="$T/h687"; mkdir -p "$F/aios" "$F/.ssh" "$F/bin"; git -C "$F/aios" init -q
printf 'Host github-vault\n  HostName ssh.github.com\n' > "$F/.ssh/config"
printf '#!/bin/sh\necho "$@" >> "%s/gh.log"; echo true\n' "$F" > "$F/bin/gh"; chmod +x "$F/bin/gh"
# OpenSSH reads ~/.ssh/config from the account's home in the password database, never from $HOME,
# so HOME="$F" alone hands the alias to nobody: on a machine whose own config happens to define
# github-vault the case passed for that reason, and on CI it failed. The step's own `ssh -G` runs
# through this stand-in, which is the real ssh reading the test's config.
printf '#!/bin/sh\nexec "%s" -F "%s/.ssh/config" "$@"\n' "$(command -v ssh)" "$F" > "$F/bin/ssh"; chmod +x "$F/bin/ssh"
for u in git@github-vault:someone/my-vault.git ssh://git@github.com/someone/v.git https://github.com/someone/v git@gitlab.com:someone/v.git; do
  git -C "$F/aios" remote remove origin 2>/dev/null; git -C "$F/aios" remote add origin "$u"
  case "$u" in *gitlab*) want="private: unknown" ;; *) want="private: true" ;; esac
  for sh in bash zsh; do
    command -v $sh >/dev/null || continue
    got=$(HOME="$F" PATH="$F/bin:$PATH" $sh -c "$STEP" 2>&1)
    case "$got" in *"$want"*) ok "$sh · $u → $want" ;; *) no "$sh · $u gave '$got'" "expected '$want'" ;; esac
  done
done

# The remote checked is the one a bare `git push` uses: with origin = the framework and the branch's own
# remote the backup, the step names the backup, never origin.
git -C "$F/aios" remote remove origin 2>/dev/null
git -C "$F/aios" remote add origin https://github.com/The-AIOS/aios.git; git -C "$F/aios" remote add backup https://github.com/someone/v
git -C "$F/aios" config "branch.$(git -C "$F/aios" symbolic-ref --short -q HEAD).remote" backup
for sh in bash zsh; do
  command -v $sh >/dev/null || continue
  got=$(HOME="$F" PATH="$F/bin:$PATH" $sh -c "$STEP" 2>&1)
  case "$got" in *"(backup = https://github.com/someone/v;"*) ok "$sh · branch.<b>.remote = backup, origin = framework: the step checks backup" ;; *) no "$sh · checked the wrong remote: '$got'" ;; esac
done
# A token in the push URL never reaches the transcript.
git -C "$F/aios" remote set-url backup "https://someone:gh""p_NOTAREALTOKEN0000@github.com/someone/v"
for sh in bash zsh; do
  command -v $sh >/dev/null || continue
  got=$(HOME="$F" PATH="$F/bin:$PATH" $sh -c "$STEP" 2>&1)
  case "$got" in *NOTAREALTOKEN*) no "$sh · the step printed the token: '$got'" ;; *"<redacted>@github.com/someone/v"*) ok "$sh · a token-bearing URL is printed redacted" ;; *) no "$sh · unexpected: '$got'" ;; esac
done
# gh that cannot answer (not signed in, or the repository belongs to another account) prints GitHub's
# error body on stdout and exits 1. The step must read that as unknown, never as the answer.
git -C "$F/aios" remote set-url backup https://github.com/someone/v
printf '#!/bin/sh\necho %s\nexit 1\n' "'{\"message\":\"Not Found\",\"status\":\"404\"}'" > "$F/bin/gh"
for sh in bash zsh; do
  command -v $sh >/dev/null || continue
  got=$(HOME="$F" PATH="$F/bin:$PATH" $sh -c "$STEP" 2>&1)
  case "$got" in *"private: unknown)"*) ok "$sh · gh answers 404: the step says private: unknown" ;; *) no "$sh · a failed gh read as an answer: '$got'" ;; esac
done
grep -F 'aios.vaultRemote "$(git -C "$HOME/aios" remote get-url --push <the remote named>)"' plugins/aios/commands/update.md >/dev/null \
  && ok "the declare step takes the URL from git by the remote's name, never from the printed line" || no "the declare step still copies the printed URL"

echo
echo "── $PASS passed, $FAIL failed ──"
[ "$FAIL" -eq 0 ]
