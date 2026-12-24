#!/usr/bin/env bash
# tests/avatar.test.sh
#
# The avatar: hooks/avatar/ and Hook V in hooks/install/install-settings.py. Three groups that share
# nothing, so they run at the same time (tests/avatar-cases.py holds them):
#   card   what the hook draws, opens, keeps and never does (block, speak, follow a link)
#   setup  on and off leave settings.json as they should, and off stays off after an update
#   tools  the drawing tools, and that a drawing can't reach outside itself (needs uv)
# Usage: bash tests/avatar.test.sh [group ...]   (all three without arguments)
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PYBIN="${PYBIN:-python3}"
T="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
groups="${*:-card setup tools}"; pids=""
for g in $groups; do
  ( TMPDIR="$T" TEMP="$T" TMP="$T" $PYBIN "$ROOT/tests/avatar-cases.py" "$g" > "$T/$g.log" 2>&1 ) &
  pids="$pids $!"
done
rc=0
for p in $pids; do wait "$p" || rc=1; done
for g in $groups; do cat "$T/$g.log"; done
[ "$rc" = 0 ] && echo "── RESULT: all passed ──" || echo "── RESULT: FAILED ──"
exit "$rc"
