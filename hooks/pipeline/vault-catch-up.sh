#!/usr/bin/env bash
# vault-catch-up.sh — before /aios:update reads the tracker: is this vault behind its OWN remote? (#677)
#
# One vault on two computers: the first runs the update and pushes it, with the new tracker and the answers
# the operator gave. The second, not pulled, reads its old tracker, applies the whole release again and asks
# the same questions. This fetches the vault's own remote first, and moves the vault forward when that is a
# plain fast-forward. It never merges, rebases, resets or stashes, and any doubt leaves every file as it was.
#
#   vault-remote: none (<why>)             nothing to compare with; go on
#   vault-remote: current                  nothing newer there; go on (unpushed work of its own is fine)
#   vault-remote: updated (<n> commits)    moved forward; read the tracker, and this command, again
#   vault-remote: diverged (<a> here, <b> there)     both have new work: STOP
#   vault-remote: local-changes (<files>)  files changed here are in the way: STOP
#   vault-remote: busy (<why>)             another session is saving the vault: STOP, try again
#   vault-remote: git-lock (<file>)        an interrupted git left its lock, and waiting won't clear it: STOP
#   vault-remote: access-denied (<why>) | blocked (<why>) | unreachable (<why>)      not checked; go on and say so
#
# Always exits 0. AIOS_VAULT overrides ~/aios (tests). bash 3.2. Guard: tests/vault-catch-up.test.sh
set -uo pipefail
V="${AIOS_VAULT:-$HOME/aios}"
HERE="$(cd -P "$(dirname "$0")" && pwd)"
g(){ git -C "$V" "$@"; }
say(){ echo "vault-remote: $*"; exit 0; }

command -v git >/dev/null 2>&1 || say "none (no git)"
g rev-parse --git-dir >/dev/null 2>&1 || say "none (not a git repository)"
b=$(g symbolic-ref --short -q HEAD) || say "none (no branch is checked out)"
r=$(g config "branch.$b.remote") && m=$(g config "branch.$b.merge") || say "none (this branch follows no remote)"
u=$(g remote get-url "$r" 2>/dev/null) || say "none (the remote '$r' has no address)"
# A vault that still follows the framework's own repo has no remote of its own. Moving it forward would apply
# a release with none of /aios:update's care.
printf '%s\n' "$u" | grep -iE '[:/]the-aios/aios(\.git)?/?$' >/dev/null && say "none (it follows the framework's repo, not one of its own)"

# A name of its own for what is fetched. FETCH_HEAD is one file for the whole repository, so another session's
# fetch, of the framework for example, would change it while this one waits for the lock.
REF=refs/aios/catch-up
# Never a password prompt, and never a long wait. The operator's own ssh command, if any, is kept.
ssh_cmd="${GIT_SSH_COMMAND:-$(g config core.sshCommand || echo ssh)} -o BatchMode=yes -o ConnectTimeout=10"
if ! err=$(GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="$ssh_cmd" git -C "$V" -c http.lowSpeedLimit=1 -c http.lowSpeedTime=20 fetch --quiet "$r" "+$m:$REF" 2>&1 >/dev/null); then
  kind=$(printf '%s' "$err" | bash "$HERE/freshness-probe.sh" --classify 2>/dev/null)
  say "${kind:-unreachable} ($(printf '%s' "$err" | grep -v '^$' | sed -n 1p | cut -c1-120))"
fi
new=$(g rev-parse -q --verify "$REF^{commit}") || say "unreachable (the fetch brought nothing)"

# The same lock aios-commit takes: a commit being built must not have its branch moved under it. And the same
# rule for one whose holder died: it is taken back under a second lock, only while it still names that pid, so
# two waiters can't both remove it and a fresh lock is never touched (the reasons are in aios-commit).
LOCK="$(g rev-parse --absolute-git-dir)/aios-commit.lock"; tries=0
until mkdir "$LOCK" 2>/dev/null && ( set -C; echo "$$" > "$LOCK/pid" ) 2>/dev/null; do
  h=$(cat "$LOCK/pid" 2>/dev/null)
  if [ -n "$h" ] && ! kill -0 "$h" 2>/dev/null && mkdir "$LOCK.reclaim" 2>/dev/null; then
    if ( set -C; echo "$$" > "$LOCK.reclaim/pid" ) 2>/dev/null; then
      [ "$(cat "$LOCK/pid" 2>/dev/null)" = "$h" ] && ! kill -0 "$h" 2>/dev/null && rm -rf "$LOCK"
      rm -rf "$LOCK.reclaim"
    fi
  fi
  tries=$((tries+1)); [ "$tries" -ge "${AIOS_CATCH_UP_TRIES:-20}" ] && say "busy (another session is saving the vault)"
  sleep 0.5
done
trap 'rm -rf "$LOCK"' EXIT

ahead=$(g rev-list --count "$new..HEAD") && behind=$(g rev-list --count "HEAD..$new") || say "unreachable (the two histories could not be compared)"
[ "$behind" = 0 ] && say "current"
[ "$ahead" != 0 ] && say "diverged ($ahead here, $behind there)"
# --no-autostash: with merge.autoStash on, git would set an unsaved note aside, move, and put it back with
# conflict markers in it, and call that a success.
if err=$(LC_ALL=C git -C "$V" -c core.quotePath=false merge --ff-only --no-autostash --quiet "$new" 2>&1); then
  say "updated ($behind commits)"
fi
files=$(printf '%s\n' "$err" | sed -n 's/^	//p')
n=$(printf '%s\n' "$files" | grep -c .)
[ "$n" -gt 0 ] && say "local-changes ($(printf '%s\n' "$files" | head -3 | paste -sd, - | sed 's/,/, /g')$([ "$n" -gt 3 ] && echo ", and $((n-3)) more"))"
il=$(g rev-parse --git-path index.lock); case "$il" in /*) ;; *) il="$V/$il" ;; esac
[ -e "$il" ] && say "git-lock ($il)"
say "busy ($(printf '%s' "$err" | grep -v '^$' | sed -n 1p | cut -c1-120))"
