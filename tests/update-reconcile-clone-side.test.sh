#!/usr/bin/env bash
# tests/update-reconcile-clone-side.test.sh
#
# /aios:update Step 6.5 (the completeness reconcile) with the clone where Step 1 puts it:
# ~/aios/.aios-run/update-check, INSIDE the vault. A line saying a framework file is missing
# from the vault ("Only in <clone>…") then starts with the vault's own path too, so the step
# must decide the side by the clone's prefix first, or it drops the very lines it exists for.
#
# The other suites that run Step 6.5 point VAULT and CLONE at two sibling folders. This one
# runs the block as written, with HOME set to a fixture, so its paths are the real layout.
#
# Run:  bash tests/update-reconcile-clone-side.test.sh
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
U="$ROOT/plugins/aios/commands/update.md"
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '        %s\n' "$2"; }
TMP=$(mktemp -d "${TMPDIR:-/tmp}/urc.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT

printf '/aios:update Step 6.5 — the clone inside the vault\n'

H="$TMP/home"; V="$H/aios"; C="$V/.aios-run/update-check"
SRC="$TMP/src"
mkdir -p "$SRC"/{plugins/aios/commands,agents/aios,hooks/vault,mcps/x-mcp,tests,.github,vault/.obsidian} \
         "$SRC/skills/aios/one" "$SRC/skills/aios/with space"
echo a > "$SRC/plugins/aios/commands/a.md"; echo g > "$SRC/agents/aios/g.md"; echo h > "$SRC/hooks/vault/h"
echo m > "$SRC/mcps/x-mcp/README.md"; echo t > "$SRC/tests/t.sh"; echo w > "$SRC/.github/w.yml"
echo s > "$SRC/skills/aios/one/SKILL.md"; echo s > "$SRC/skills/aios/with space/SKILL.md"
echo '{}' > "$SRC/vault/.obsidian/app.json"
for f in README.md LICENSE NOTICE; do echo "$f" > "$SRC/$f"; done
mkdir -p "$V" "$C"
cp -R "$SRC/." "$V/"; cp -R "$SRC/." "$C/"
# What only the vault has, and the reconcile must keep dropping: an operator's custom/ file,
# a mounted company's folder, runtime residue.
mkdir -p "$V/agents/custom" "$V/agents/acme" "$V/hooks/vault/__pycache__"
echo mine > "$V/agents/custom/mine.md"; echo co > "$V/agents/acme/a.md"; echo c > "$V/hooks/vault/__pycache__/h.pyc"

awk '/^### 6\.5\./{f=1} f&&/^```bash$/{g=1; next} g&&/^```$/{exit} g{print}' "$U" > "$TMP/s65.sh"
# Run only a block that still names exactly the real paths, so HOME decides where it reads.
LINE='VAULT="$HOME/aios"; CLONE="$HOME/aios/.aios-run/update-check"'
if [ "$(grep -c . "$TMP/s65.sh")" -lt 40 ] || [ "$(grep -cxF "$LINE" "$TMP/s65.sh")" -ne 1 ]; then
  no "harness: could not extract Step 6.5's block, or its VAULT=/CLONE= line changed" "re-aim the extraction, never delete this suite"
  printf '\n-- %s passed, %s failed --\n' "$PASS" "$FAIL"; exit 1
fi
ok "harness: Step 6.5's block extracted ($(grep -c . "$TMP/s65.sh") lines), paths from HOME"

SHELLS="bash"; command -v zsh >/dev/null 2>&1 && SHELLS="bash zsh"
for sh in $SHELLS; do
  run(){ ( cd "$TMP" && HOME="$H" "$sh" "$TMP/s65.sh" ) > "$TMP/o" 2>"$TMP/e"; echo $?; }
  lines(){ grep -c . "$TMP/o"; }

  rc=$(run)
  { [ "$rc" -eq 0 ] && [ "$(lines)" -eq 0 ]; } \
    && ok "$sh a. synced vault with custom/, a company folder and __pycache__ → exit 0, nothing listed" \
    || no "$sh a. a synced vault did not reconcile clean" "exit=$rc stdout=$(head -3 "$TMP/o" | tr '\n' '|')"

  rm "$V/skills/aios/one/SKILL.md"
  rc=$(run)
  { [ "$rc" -eq 0 ] && [ "$(lines)" -eq 1 ] && grep -q "^Only in '\{0,1\}$C/skills/aios/one'\{0,1\}: SKILL.md$" "$TMP/o"; } \
    && ok "$sh b. a bundled file missing from the vault → its clone-side line, and only it" \
    || no "$sh b. the missing bundled file was not listed" "exit=$rc stdout=$(head -3 "$TMP/o" | tr '\n' '|')"
  echo s > "$V/skills/aios/one/SKILL.md"

  rm "$V/skills/aios/with space/SKILL.md"
  rc=$(run)
  { [ "$rc" -eq 0 ] && [ "$(lines)" -eq 1 ] && grep -q "^Only in '\{0,1\}$C/skills/aios/with space'\{0,1\}: SKILL.md$" "$TMP/o"; } \
    && ok "$sh c. the same in a folder whose name has a space (GNU diff quotes it)" \
    || no "$sh c. the missing file in a spaced folder was not listed" "exit=$rc stdout=$(head -3 "$TMP/o" | tr '\n' '|')"
  echo s > "$V/skills/aios/with space/SKILL.md"

  rm "$V/README.md"
  rc=$(run)
  { [ "$rc" -eq 0 ] && grep -qxF "Only in $C: README.md" "$TMP/o"; } \
    && ok "$sh d. a root doc missing from the vault is listed" \
    || no "$sh d. the missing root doc was not listed" "exit=$rc stdout=$(head -3 "$TMP/o" | tr '\n' '|')"
  echo README.md > "$V/README.md"

  mv "$V/mcps" "$TMP/mcps.away"
  rc=$(run)
  { [ "$rc" -eq 0 ] && grep -qxF "Only in $C: mcps" "$TMP/o"; } \
    && ok "$sh e. a layer folder missing from the vault is listed" \
    || no "$sh e. the missing layer folder was not listed" "exit=$rc stdout=$(head -3 "$TMP/o" | tr '\n' '|')"
  mv "$TMP/mcps.away" "$V/mcps"

  mv "$V/vault/.obsidian" "$TMP/obs.away"
  rc=$(run)
  { [ "$rc" -eq 0 ] && grep -qxF "Only in $C/vault: .obsidian" "$TMP/o"; } \
    && ok "$sh f. a missing vault/.obsidian is listed" \
    || no "$sh f. the missing vault/.obsidian was not listed" "exit=$rc stdout=$(head -3 "$TMP/o" | tr '\n' '|')"
  mv "$TMP/obs.away" "$V/vault/.obsidian"

  echo changed > "$V/hooks/vault/h"
  rc=$(run)
  { [ "$rc" -eq 0 ] && [ "$(lines)" -eq 1 ] && grep -q '^Files .*/hooks/vault/h and .*/hooks/vault/h differ$' "$TMP/o"; } \
    && ok "$sh g. a framework file that differs is still listed" \
    || no "$sh g. a differing framework file was not listed" "exit=$rc stdout=$(head -3 "$TMP/o" | tr '\n' '|')"
  echo h > "$V/hooks/vault/h"
done

printf '\n-- %s passed, %s failed --\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
