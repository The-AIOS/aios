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
#   backup: opted-out                  silent: USER.md says `- **Vault backup:** none (…)`
#   backup: none                       no remote, or the push remote has no URL
#   backup: framework-origin (<r>)     the push remote is the PUBLIC framework repo
#   backup: public (<r>)               the push remote is a public GitHub repository
#   backup: stale (<r>, <n>d)          work committed <n> days ago has not reached <r>
#
# FAIL QUIET on "cannot tell": no git, not a repo, offline, no `gh` for the visibility check. Only a
# known gap produces a warning line, and `ok` is printed when nothing is known to be wrong.
# Never creates a remote and never pushes. Always exits 0. bash 3.2. Env for tests: AIOS_VAULT,
# AIOS_BACKUP_STALE_DAYS (default 7).
set -u
V="${AIOS_VAULT:-$HOME/aios}"
STALE_DAYS="${AIOS_BACKUP_STALE_DAYS:-7}"
g(){ git -C "$V" "$@"; }

command -v git >/dev/null 2>&1 || { echo "backup: ok"; exit 0; }
g rev-parse --git-dir >/dev/null 2>&1 || { echo "backup: ok"; exit 0; }

# The operator's own answer comes first: they back up another way.
if [ -f "$V/USER.md" ] && grep -qiE '^[[:space:]]*-[[:space:]]*\*\*Vault backup:\*\*[[:space:]]*none' "$V/USER.md"; then
  echo "backup: opted-out"; exit 0
fi

[ -z "$(g remote 2>/dev/null)" ] && { echo "backup: none"; exit 0; }

# The remote `git push` would use: an explicit push remote, else a lone remote whatever its name,
# else origin. Any remote counts, whatever it is named.
b=$(g symbolic-ref --short -q HEAD)
r=$(g config "branch.$b.pushRemote" || g config remote.pushDefault || g config "branch.$b.remote" \
    || { [ "$(g remote | wc -l | tr -d ' ')" -eq 1 ] && g remote; } || echo origin)
u=$(g remote get-url --push --all "$r" 2>/dev/null)
[ -z "$u" ] && { echo "backup: none (push remote '$r' has no URL)"; exit 0; }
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
    priv=$(gh api "repos/$slug" -q .private 2>/dev/null) || continue
    [ "$priv" = "false" ] && { echo "backup: public ($r)"; exit 0; }
  done
fi

# Pushes that stopped landing: the oldest commit not on the remote-tracking branch. A push updates
# that ref, so it is what this clone knows reached the remote. Never pushed = every commit.
if [ -n "$b" ]; then
  base="refs/remotes/$r/$b"
  if g rev-parse -q --verify "$base" >/dev/null 2>&1; then range="$base..HEAD"; else range="HEAD"; fi
  oldest=$(g log --reverse --format=%ct "$range" 2>/dev/null | head -1)
  case "$oldest" in
    ''|*[!0-9]*) ;;
    *) now=$(date +%s); days=$(( (now - oldest) / 86400 ))
       [ "$days" -ge "$STALE_DAYS" ] && { echo "backup: stale ($r, ${days}d)"; exit 0; } ;;
  esac
fi
echo "backup: ok"
exit 0
