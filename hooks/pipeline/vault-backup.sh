#!/usr/bin/env bash
# vault-backup.sh — does this vault have a backup, as git sees it? One line, for /today (#359).
#
# Setup lets an operator finish without GitHub (a failed or absent login must never block the
# install), which leaves the vault with no remote; and a vault whose pushes stopped landing is as
# unprotected as one that never had a remote. A lost or wiped laptop then loses the vault, its
# history and every learned note: for an operator whose value is accumulated memory, the likeliest
# real-world loss. This reads git itself rather than a marker, so it cannot go stale.
#
#   backup: ok                         silent
#   backup: opted-out                  silent: USER.md says `- **Vault backup:** none (…)`, and the
#                                      vault has no remote or its pushes stopped landing. The opt-out
#                                      silences only those two: framework-origin and public warn that a
#                                      push PUBLISHES the notes, which another backup does not change.
#   backup: none                       no remote, or the push remote has no URL
#   backup: framework-origin (<r>)     the push remote is the PUBLIC framework repo
#   backup: public (<r>)               the push remote is a public GitHub repository
#   backup: stale (<r>, <n>d)          work committed <n> days ago has not reached <r>
#
# FAIL QUIET on "cannot tell": no git, not a repo, offline, no `gh` for the visibility check. Only a
# known gap produces a warning line, and `ok` is printed when nothing is known to be wrong.
# Never creates a remote and never pushes. Always exits 0. bash 3.2. Env for tests: AIOS_VAULT,
# AIOS_BACKUP_STALE_DAYS (default 7), AIOS_BACKUP_GH_TIMEOUT (seconds, default 5).
set -u
V="${AIOS_VAULT:-$HOME/aios}"
STALE_DAYS="${AIOS_BACKUP_STALE_DAYS:-7}"
g(){ git -C "$V" "$@"; }

command -v git >/dev/null 2>&1 || { echo "backup: ok"; exit 0; }
g rev-parse --git-dir >/dev/null 2>&1 || { echo "backup: ok"; exit 0; }

# The operator's own answer: they back up another way. It silences the two BACKUP reminders (none,
# stale), never the two PRIVACY warnings below: those say a push publishes the notes (#463 review).
opted=0
[ -f "$V/USER.md" ] && grep -qiE '^[[:space:]]*-[[:space:]]*\*\*Vault backup:\*\*[[:space:]]*none' "$V/USER.md" && opted=1
reminder(){ if [ "$opted" = 1 ]; then echo "backup: opted-out"; else echo "$1"; fi; exit 0; }

# `gh` can stall on a slow network, and /today waits on this line: bound it (no `timeout` in bash 3.2's world).
GH_TIMEOUT="${AIOS_BACKUP_GH_TIMEOUT:-5}"
# gh writes to a file, not to the caller's pipe: a child it started could otherwise hold that pipe open
# after gh itself is killed, and the caller's $(…) would wait for it all the same.
gh_bounded(){
  o=$(mktemp "${TMPDIR:-/tmp}/vbk-gh.XXXXXX") || return 1
  gh "$@" >"$o" 2>/dev/null & p=$!
  ( sleep "$GH_TIMEOUT"; kill "$p" 2>/dev/null ) >/dev/null 2>&1 & w=$!
  wait "$p"; rc=$?; kill "$w" 2>/dev/null
  cat "$o"; rm -f "$o"; return $rc; }

[ -z "$(g remote 2>/dev/null)" ] && reminder "backup: none"

# The remote `git push` would use: an explicit push remote, else a lone remote whatever its name,
# else origin. Any remote counts, whatever it is named.
b=$(g symbolic-ref --short -q HEAD)
r=$(g config "branch.$b.pushRemote" || g config remote.pushDefault || g config "branch.$b.remote" \
    || { [ "$(g remote | wc -l | tr -d ' ')" -eq 1 ] && g remote; } || echo origin)
u=$(g remote get-url --push --all "$r" 2>/dev/null)
[ -z "$u" ] && reminder "backup: none (push remote '$r' has no URL)"
# Every push URL: git push sends to all of them, so a framework URL listed second is still a publish.
if printf '%s\n' "$u" | grep -iE '[:/]the-aios/aios(\.git)?/?$' >/dev/null; then
  echo "backup: framework-origin ($r)"; exit 0
fi

# A public GitHub repository is a backup anyone can read. Checked only when gh can answer.
if command -v gh >/dev/null 2>&1; then
  for one in $u; do
    case "$one" in https://github.com/*|git@github.com:*|ssh://git@github.com/*) ;; *) continue ;; esac
    slug=$(printf '%s' "$one" | sed -E 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)##; s#/+$##; s#\.git$##')
    case "$slug" in */*/*|/*|*/|'') continue ;; */*) ;; *) continue ;; esac
    priv=$(gh_bounded api "repos/$slug" -q .private 2>/dev/null) || continue
    [ "$priv" = "false" ] && { echo "backup: public ($r)"; exit 0; }
  done
fi

# Pushes that stopped landing: the oldest commit not on the branch a push updates. A push moves that
# remote-tracking ref, so it is what this clone knows reached the remote. It is `@{push}`, else the
# branch's configured upstream on that remote (its name may differ from the local one); with neither
# (a remote configured and never pushed), the oldest commit on NO remote at all, so a vault cloned from
# the framework does not count the framework's own history as unbacked.
if [ -n "$b" ]; then
  base=$(g rev-parse -q --verify --symbolic-full-name "$b@{push}" 2>/dev/null)
  if [ -z "$base" ]; then
    m=$(g config "branch.$b.merge" 2>/dev/null); [ -n "$m" ] && base="refs/remotes/$r/${m#refs/heads/}"
  fi
  if [ -n "$base" ] && g rev-parse -q --verify "$base" >/dev/null 2>&1; then set -- "$base..HEAD"; else set -- HEAD --not --remotes; fi
  oldest=$(g log --reverse --format=%ct "$@" 2>/dev/null | head -1)
  case "$oldest" in
    ''|*[!0-9]*) ;;
    *) now=$(date +%s); days=$(( (now - oldest) / 86400 ))
       [ "$days" -ge "$STALE_DAYS" ] && reminder "backup: stale ($r, ${days}d)" ;;
  esac
fi
echo "backup: ok"
exit 0
