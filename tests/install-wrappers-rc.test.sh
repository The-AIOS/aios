#!/usr/bin/env bash
# install-wrappers.sh rewrites the operator's shell rc, so how it WRITES that file is tested here,
# end to end, against throwaway homes (#442). Three ways it used to damage the file it exists to
# edit, each pinned by a case that fails when its fix is reverted:
#   1. a symlinked rc (dotfiles kept in a repo) was replaced by a regular file (`mv` over the link);
#   2. a start banner with no END line took every line after it, and the verify still passed;
#   3. a failure between the strip and the append exited under `set -e` with no rollback.
# Plus the controls: a plain install and a re-install keep the operator's own lines, and the
# verify-failure branch still restores the backup (it now does so through the same EXIT trap).
#
# SAFETY: every run sets HOME to a temp folder. Nothing here reads or writes the real rc.
# Canonical-only (Tier 0). bash 3.2. Run: bash tests/install-wrappers-rc.test.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/hooks/claude-identity/install-wrappers.sh"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; FAIL=$((FAIL+1)); }
[ -f "$SRC" ] || { echo "::error::missing $SRC"; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/iwrc.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
OWN=$'# my own settings\nexport MY_SETTING=1\nalias ll="ls -l"'
# install HOME [installer]: run the installer (or a variant of it) with that HOME, zsh as the shell.
install(){ HOME="$1" SHELL=/bin/zsh bash "${2:-$SRC}" </dev/null >"$1/out" 2>&1; }
banners(){ grep -c '^# ==== claude-spawn-wrappers' "$1"; }
fresh(){ local h="$T/$1"; mkdir -p "$h"; printf '%s\n' "$OWN" > "$h/.zshrc"; echo "$h"; }

echo "── controls: a plain install, then a re-install, keep the operator's lines ──"
H=$(fresh plain)
install "$H"; rc=$?
[ "$rc" = 0 ] && [ "$(banners "$H/.zshrc")" = 1 ] && ok "first install: exit 0, one AIOS block" || no "first install: rc=$rc blocks=$(banners "$H/.zshrc"): $(tail -3 "$H/out")"
install "$H"; rc=$?
[ "$rc" = 0 ] && [ "$(banners "$H/.zshrc")" = 1 ] && ok "re-install: exit 0, still one AIOS block" || no "re-install: rc=$rc blocks=$(banners "$H/.zshrc")"
[ "$(head -3 "$H/.zshrc")" = "$OWN" ] && ok "the operator's own lines are kept, byte for byte" || no "own lines changed: $(head -3 "$H/.zshrc")"

echo "── 1. a symlinked rc stays a symlink, and the file it points to is the one updated ──"
H="$T/link"; mkdir -p "$H/dotfiles"; printf '%s\n' "$OWN" > "$H/dotfiles/zshrc"; ln -s dotfiles/zshrc "$H/.zshrc"
install "$H"; rc=$?
[ "$rc" = 0 ] && [ -L "$H/.zshrc" ] && ok "after install, ~/.zshrc is still a symlink" || no "rc=$rc; ~/.zshrc is $( [ -L "$H/.zshrc" ] && echo a link || echo 'a regular file')"
[ "$(banners "$H/dotfiles/zshrc")" = 1 ] && [ "$(head -3 "$H/dotfiles/zshrc")" = "$OWN" ] && ok "the link's target holds the AIOS block and the operator's lines" || no "target: blocks=$(banners "$H/dotfiles/zshrc")"
install "$H"; rc=$?
[ "$rc" = 0 ] && [ -L "$H/.zshrc" ] && [ "$(banners "$H/dotfiles/zshrc")" = 1 ] && ok "a re-install through the link keeps it a link, one block" || no "re-install through the link: rc=$rc"

echo "── 2. a block that never ends is refused, and the file is left exactly as it was ──"
for kind in banner function; do
  H=$(fresh "open-$kind")
  if [ "$kind" = banner ]; then
    printf '# ==== claude-spawn-wrappers (managed by hooks/claude-identity/install-wrappers.sh) ====\nold() { :; }\n' >> "$H/.zshrc"
  else
    printf 'spawn() {\n  echo half a function\n' >> "$H/.zshrc"
  fi
  printf '# written after it, and not ours\nexport AFTER=1\n' >> "$H/.zshrc"
  cp "$H/.zshrc" "$H/before"
  install "$H"; rc=$?
  { [ "$rc" != 0 ] && cmp -s "$H/before" "$H/.zshrc"; } && ok "an unclosed $kind: refused, rc file unchanged" || no "an unclosed $kind: rc=$rc, file $(cmp -s "$H/before" "$H/.zshrc" && echo unchanged || echo CHANGED)"
  grep -q "never ends" "$H/out" && ok "and it says which block never ends" || no "no reason given: $(tail -3 "$H/out")"
done

echo "── 3. a failure between the strip and the append restores the rc ──"
H=$(fresh mid-fail); install "$H"; cp "$H/.zshrc" "$H/before"
V="$T/fail-after-strip.sh"
awk '{ print } /^echo "✓ Stripped old wrapper content/ { print "false   # injected by the test" }' "$SRC" > "$V"
grep -q '^false   # injected' "$V" || no "test setup: could not inject the failure (the strip's message moved?)"
install "$H" "$V"; rc=$?
{ [ "$rc" != 0 ] && cmp -s "$H/before" "$H/.zshrc"; } && ok "a failure after the strip: exit non-zero, rc restored byte for byte" || no "mid-run failure: rc=$rc, file $(cmp -s "$H/before" "$H/.zshrc" && echo restored || echo 'LEFT STRIPPED')"

echo "── control: the verify-failure branch still restores ──"
H=$(fresh verify-fail); install "$H"
# Seed an OLDER block: a re-install rewrites the AIOS block, so only a real restore brings this line
# back. Without it, "restored" and "rewritten the same" are the same bytes and the check proves nothing.
awk '{ print } /^# ==== claude-spawn-wrappers/ && !s { print "# seeded: a line from an older install"; s=1 }' "$H/.zshrc" > "$H/.zshrc.new" && cat "$H/.zshrc.new" > "$H/.zshrc"
grep -q '^# seeded: a line from an older install' "$H/.zshrc" || no "test setup: could not seed an older block"
cp "$H/.zshrc" "$H/before"
V="$T/verify-fails.sh"
sed 's/grep -q "spawn.lock.d" "$RC" \&\& SPAWN_OK=1/SPAWN_OK=0/' "$SRC" > "$V"
grep -q '^SPAWN_OK=0$' "$V" || no "test setup: could not make the verify fail (its check moved?)"
install "$H" "$V"; rc=$?
{ [ "$rc" != 0 ] && cmp -s "$H/before" "$H/.zshrc"; } && ok "a failed verify: exit non-zero, rc restored byte for byte" || no "verify failure: rc=$rc, file $(cmp -s "$H/before" "$H/.zshrc" && echo restored || echo CHANGED)"

echo "── RESULT: $PASS passed, $FAIL failed  (${BASH_VERSION:+bash $BASH_VERSION}) ──"
[ "$FAIL" = 0 ]
