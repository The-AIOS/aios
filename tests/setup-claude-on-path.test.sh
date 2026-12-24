#!/usr/bin/env bash
# tests/setup-claude-on-path.test.sh
#
# After SETUP.md's Claude Code step, `claude` answers in a new terminal. Claude's installer puts it in
# ~/.local/bin and leaves the PATH alone, so SETUP.md adds the folder. This takes the lines from SETUP.md as
# written, runs them in a scratch HOME with a stand-in `claude`, and opens a new shell. The Windows lines run in
# the "Windows wrapper installer" CI job. bash 3.2-safe.
set -u
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0; SKIP=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; return 0; }
T=$(mktemp -d "${TMPDIR:-/tmp}/onpath.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
line(){ awk -v h="$1" '$0 ~ "^### "{f=(index($0,h)==5)} f&&/^grep -qsF .*\.local\/bin/' SETUP.md; }
try(){ # section · shell · its file
  local l sh H; l=$(line "$1"); sh=$(command -v "$2") || { echo "  skip $1: no $2 here"; SKIP=$((SKIP+1)); return; }
  [ "$(printf '%s\n' "$l" | grep -c .)" = 1 ] && ok "$1: one line adds the folder" || { no "$1: expected one line" "$l"; return; }
  H="$T/$2"; mkdir -p "$H/.local/bin"; printf '#!/bin/sh\necho stand-in\n' > "$H/.local/bin/claude"; chmod +x "$H/.local/bin/claude"
  printf 'export KEPT=yes' > "$H/$3"                                  # no newline at the end, on purpose
  new(){ env -i HOME="$H" ZDOTDIR="$H" TERM=dumb PATH=/usr/bin:/bin "$sh" -ic 'printf "%s|%s\n" "$KEPT" "$(claude 2>/dev/null)"' 2>/dev/null | tail -1; }
  [ "$(new)" = "yes|" ] && ok "$1: before it, a new $2 does not find claude" || no "$1: the control is wrong" "$(new)"
  env -i HOME="$H" PATH=/usr/bin:/bin "$sh" -c "$l"; env -i HOME="$H" PATH=/usr/bin:/bin "$sh" -c "$l"
  [ "$(new)" = "yes|stand-in" ] && ok "$1: after it, a new $2 finds claude, and the file's last line survives" || no "$1: claude not found in a new $2" "$(new) / $(cat "$H/$3")"
  [ "$(grep -c '\.local/bin' "$H/$3")" = 1 ] && ok "$1: running it twice adds it once" || no "$1: added more than once"
}
try macOS zsh .zshrc
try Linux bash .bashrc
W=$(awk '/^### /{f=($0 ~ /^### Windows/)} f' SETUP.md)
printf '%s\n' "$W" | grep -q '^\$bin = .*\.local\\bin' && printf '%s\n' "$W" | grep -q '^if .*-notcontains \$bin.*SetEnvironmentVariable' && ok "Windows: two lines add the folder" || no "Windows: the lines are missing"
grep -n 'installer writes PATH' SETUP.md >/dev/null && no "SETUP.md still says the installer writes PATH" || ok "nothing says the installer changes the PATH"
printf '\n-- %d passed, %d failed, %d skipped --\n' "$PASS" "$FAIL" "$SKIP"; [ "$FAIL" -eq 0 ]
