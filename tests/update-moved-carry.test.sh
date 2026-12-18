#!/usr/bin/env bash
# /aios:update carries an operator's edit across a file canonical moved, only when asked (#362).
#
# Runs Step 2.6's block (find the moved files the operator edited, try the change in a scratch
# folder) and Step 3.8's block (yes / no / hold) straight out of update.md, against a fixture
# canonical clone and a fixture vault under a scratch HOME. Holds:
#   * 2.6 changes nothing in the vault, finds a deleted-and-moved file and a stubbed one, says
#     `conflict` when the change does not merge, and ignores an untouched move and a plain copy
#     whose old path is not the stub (a mutant without that check must fail here);
#   * yes writes the carried file, removes an old path canonical deleted, keeps the stub;
#   * a conflict never puts markers in the vault: canonical's file stays, your copy + patch are saved;
#   * hold changes no file, saves copy + patch, records each pair; the next run starts from the
#     record (not from the stub now at the old path) and an answer removes it;
#   * the record is a hint: a planted entry fails per field (base, paths, the move itself, saved)
#     and is dropped; an unreadable one is removed; Step 7, /today and /close-day name the record.
# Usage: bash tests/update-moved-carry.test.sh [repo-root]. Written for bash 3.2.
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
U="$ROOT/plugins/aios/commands/update.md"
pass=0; fail=0
ok(){ pass=$((pass+1)); echo "  ok   $1"; }
no(){ fail=$((fail+1)); echo "  FAIL $1"; [ $# -gt 1 ] && echo "       $2"; return 0; }
echo "update-moved-carry"
command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not found"; exit 0; }
T=$(mktemp -d "${TMPDIR:-/tmp}/umc.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

# The two blocks, cut out of the spec exactly as a session would run them.
sed -n '/^CLONE="\$HOME\/aios\/.aios-run\/update-check" S="{stored_hash}" python3 - <<.PY.$/,/^PY$/p' "$U" > "$T/find.sh"
sed -n '/^ANSWER="{yes|no|hold}" python3 - <<.PY.$/,/^PY$/p' "$U" > "$T/act.sh"
[ -s "$T/find.sh" ] && ok "Step 2.6's block is in the spec" || no "Step 2.6's block not found"
[ -s "$T/act.sh" ] && ok "Step 3.8's block is in the spec" || no "Step 3.8's block not found"

lines(){ i=1; while [ $i -le 12 ]; do echo "line $i of $1"; i=$((i+1)); done; }
# fixture <dir>: a canonical clone (S -> HEAD) and a vault at S with the operator's edits.
fixture(){
  local H="$1" C="$1/aios/.aios-run/update-check" V="$1/aios"
  mkdir -p "$C"; git -C "$C" init -q
  g(){ git -C "$C" -c user.name=t -c user.email=t@example.com "$@" >/dev/null 2>&1; }
  mkdir -p "$C/hooks" "$C/cmd" "$C/x" "$C/u" "$C/d"
  lines a > "$C/hooks/a.sh"; lines o > "$C/cmd/old.md"; lines c > "$C/x/conf.md"
  lines s > "$C/u/same.md"; lines p > "$C/d/orig.md"
  g add -A; g commit -qm S; S=$(git -C "$C" rev-parse HEAD)
  # HEAD: a.sh moved (deleted at the old path), old.md moved with a stub left, conf.md moved with
  # line 5 changed, same.md moved, orig.md copied to e/copy.md and itself changed (not a stub).
  mkdir -p "$C/hooks/vault" "$C/cmd/new" "$C/y" "$C/v" "$C/e"
  sed 's/^line 1 of a$/line 1 of a (canonical)/' "$C/hooks/a.sh" > "$C/hooks/vault/a.sh"; rm "$C/hooks/a.sh"
  sed 's/^line 1 of o$/line 1 of o (canonical)/' "$C/cmd/old.md" > "$C/cmd/new/old.md"
  printf '# Moved to cmd/new/old.md (#362 fixture). This stub forwards for one release, then goes.\n' > "$C/cmd/old.md"
  sed 's/^line 5 of c$/line 5 of c (canonical)/' "$C/x/conf.md" > "$C/y/conf.md"; rm "$C/x/conf.md"
  cp "$C/u/same.md" "$C/v/same.md"; rm "$C/u/same.md"
  cp "$C/d/orig.md" "$C/e/copy.md"; sed -i.bak 's/^line 12 of p$/line 12 of p (canonical)/' "$C/d/orig.md"; rm -f "$C/d/orig.md.bak"
  g add -A; g commit -qm HEAD
  # The vault at S, plus the operator's edits.
  mkdir -p "$V"; git -C "$C" archive "$S" | tar -x -C "$V"
  sed -i.bak 's/^line 9 of a$/line 9 of a (mine)/' "$V/hooks/a.sh"
  sed -i.bak 's/^line 8 of o$/line 8 of o (mine)/' "$V/cmd/old.md"
  sed -i.bak 's/^line 5 of c$/line 5 of c (mine)/' "$V/x/conf.md"
  sed -i.bak 's/^line 3 of p$/line 3 of p (mine)/' "$V/d/orig.md"
  rm -f "$V"/*/*.bak
  git -C "$C" diff --no-renames --name-only "$S" HEAD > "$V/.aios-run/update-files"
  echo "$S"
}
run_find(){ HOME="$1" bash -c "$(sed "s/{stored_hash}/$2/" "$T/find.sh")" 2>&1; }
run_act(){ HOME="$1" bash -c "$(sed "s/{yes|no|hold}/$2/" "$T/act.sh")" 2>&1; }
# Step 3's own work for these paths: canonical's version at each new path, the stub at the old one.
step3(){ local C="$1/aios/.aios-run/update-check" V="$1/aios"
  for f in hooks/vault/a.sh cmd/new/old.md y/conf.md v/same.md e/copy.md cmd/old.md d/orig.md; do
    mkdir -p "$(dirname "$V/$f")"; cp "$C/$f" "$V/$f"; done; }
vsum(){ (cd "$1/aios" && find . -path ./.aios-run -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 cat | shasum | cut -c1-40); }

# ── attended, yes ────────────────────────────────────────────────────────────
H="$T/h1"; S=$(fixture "$H"); V="$H/aios"
before=$(vsum "$H"); OUT=$(run_find "$H" "$S"); after=$(vsum "$H")
[ "$before" = "$after" ] && ok "2.6 changes nothing in the vault" || no "2.6 wrote to the vault"
printf '%s\n' "$OUT" | grep -qx "$(printf 'carry\thooks/a.sh\thooks/vault/a.sh')" && ok "a moved file canonical deleted at the old path is found, and merges" || no "the deleted-and-moved pair was not found" "$OUT"
printf '%s\n' "$OUT" | grep -qx "$(printf 'carry\tcmd/old.md\tcmd/new/old.md')" && ok "a moved file with the stub left at the old path is found" || no "the stubbed pair was not found" "$OUT"
printf '%s\n' "$OUT" | grep -qx "$(printf 'conflict\tx/conf.md\ty/conf.md')" && ok "a change that does not merge says conflict" || no "the conflict was not reported" "$OUT"
printf '%s\n' "$OUT" | grep -q 'u/same.md' && no "an untouched move was offered" "$OUT" || ok "a move you never edited is left to Step 3"
printf '%s\n' "$OUT" | grep -q 'd/orig.md' && no "a plain copy (old path not the stub) was taken for a move" "$OUT" || ok "a copy counts only when the old path is the stub naming the new one"
[ "$(grep -c . "$V/.aios-run/update-moves/olds")" = 3 ] && ok "Step 3.4 is handed exactly the three old paths" || no "the olds list is wrong" "$(cat "$V/.aios-run/update-moves/olds")"
step3 "$H"; OUT=$(run_act "$H" yes)
grep -q 'line 1 of a (canonical)' "$V/hooks/vault/a.sh" && grep -q 'line 9 of a (mine)' "$V/hooks/vault/a.sh" \
  && ok "yes: the new path has canonical's change and yours" || no "yes: the carried file is wrong" "$OUT"
[ ! -e "$V/hooks/a.sh" ] && printf '%s\n' "$OUT" | grep -qx "$(printf 'removed\thooks/a.sh')" && ok "yes: the old path canonical deleted is removed, and said" || no "yes: the deleted old path was not removed" "$OUT"
grep -q 'line 8 of o (mine)' "$V/cmd/new/old.md" && grep -q '^# Moved to cmd/new/old.md' "$V/cmd/old.md" \
  && ok "yes: the stubbed pair is carried and the stub stays" || no "yes: the stubbed pair is wrong" "$OUT"
grep -q '(mine)' "$V/y/conf.md" && no "a conflicting change reached the vault" || ok "conflict: canonical's new file is left as it is"
! grep -rl '^<<<<<<<' "$V" --exclude-dir=.aios-run >/dev/null && ok "no conflict marker anywhere in the vault" || no "conflict markers were written into the vault"
B=$(ls -d "$V/vault/04 - backups/aios-update-"* 2>/dev/null | head -1)
[ -f "$B/moved__x__conf.md" ] && grep -q '(mine)' "$B/moved__x__conf.md" && grep -q '^+line 5 of c (mine)' "$B/moved__x__conf.md.patch" \
  && ok "conflict: your copy and a patch of your change are in the backups" || no "conflict: copy or patch missing" "$OUT"
[ ! -e "$V/.aios-run/update-moved.json" ] && ok "an attended run leaves no record" || no "an attended run wrote a record"

# ── unattended, hold; then the next attended run ─────────────────────────────
H="$T/h2"; S=$(fixture "$H"); V="$H/aios"
run_find "$H" "$S" >/dev/null; step3 "$H"; OUT=$(run_act "$H" hold)
grep -q 'line 9 of a (mine)' "$V/hooks/vault/a.sh" && no "hold carried a change" || ok "hold: nothing is carried"
python3 -c 'import json,sys,os; d=json.load(open(sys.argv[1])); m=d["moved"]; assert len(m)==3 and all(os.path.isfile(e["saved"]) for e in m) and {e["old"] for e in m}=={"hooks/a.sh","cmd/old.md","x/conf.md"}' "$V/.aios-run/update-moved.json" 2>/dev/null \
  && ok "hold: each pair is recorded with its saved copy" || no "hold: the record is wrong" "$(cat "$V/.aios-run/update-moved.json" 2>&1)"
# The next run: the old path of the stubbed pair now holds the stub. The record must win.
OUT=$(run_find "$H" "$S")
[ "$(printf '%s\n' "$OUT" | grep -c 'cmd/old.md')" = 1 ] && printf '%s\n' "$OUT" | grep -qx "$(printf 'carry\tcmd/old.md\tcmd/new/old.md')" \
  && ok "the next run starts from the record, once per pair" || no "the next run re-derived a pair from the stub, or doubled it" "$OUT"
grep -q 'line 8 of o (mine)' "$V/.aios-run/update-moves/"*/carry 2>/dev/null && ok "the carry is built from your saved copy" || no "the carry lost your change"
OUT=$(run_act "$H" no)
[ ! -e "$V/.aios-run/update-moved.json" ] && ok "an answer (no) removes the record" || no "the record outlived the answer" "$OUT"
printf '%s\n' "$OUT" | grep -q "^declined	cmd/old.md	cmd/new/old.md	" && ok "no: each pair is reported as not applied, with its saved copy" || no "no: report line missing" "$OUT"

# ── the record is a hint: each field is checked on read, and a failing one is dropped ──
# A planted record must never be applied, and never left to hold hash= (it would freeze updates).
H="$T/h3"; S=$(fixture "$H"); V="$H/aios"; C="$V/.aios-run/update-check"
BKD="$V/vault/04 - backups/aios-update-2026-01-01"; mkdir -p "$BKD"; lines z > "$BKD/moved__hooks__a.sh"
OUTSIDE="$T/outside.sh"; lines z > "$OUTSIDE"; ln -s "$OUTSIDE" "$BKD/link.sh"
FORK=$(git -C "$C" commit-tree -m fork "$(git -C "$C" rev-parse "$S^{tree}")")   # a commit not on the default branch
plant(){ python3 - "$V/.aios-run/update-moved.json" "$@" <<'PY'
import json, sys
f, old, new, base, saved = sys.argv[1:6]
json.dump({"moved": [{"old": old, "new": new, "base": base, "saved": saved}]}, open(f, "w"))
PY
}
check_refused(){ # <label> ; the planted pair must be refused, not offered, and the record gone
  OUT=$(run_find "$H" "$S")
  if printf '%s\n' "$OUT" | grep -q '^moved-record	refused' && [ ! -e "$V/.aios-run/update-moved.json" ] \
     && ! grep -qx 'x/../../../escape' "$V/.aios-run/update-moves/olds" 2>/dev/null \
     && ! grep -q 'line 1 of z' "$V/.aios-run/update-moves/"*/ours 2>/dev/null; then ok "$1"; else no "$1" "$OUT"; fi; }
# Control: the same entry with every field valid is accepted, so each refusal below is its one field.
plant hooks/a.sh hooks/vault/a.sh "$S" "$BKD/moved__hooks__a.sh"; OUT=$(run_find "$H" "$S")
! printf '%s\n' "$OUT" | grep -q '^moved-record' && grep -q 'line 1 of z' "$V/.aios-run/update-moves/1/ours" \
  && ok "CONTROL: a valid record is accepted and its saved copy is used" || no "CONTROL: a valid record was refused" "$OUT"
plant hooks/a.sh hooks/vault/a.sh "$FORK" "$BKD/moved__hooks__a.sh";            check_refused "a base that is not on the default branch is refused"
plant hooks/a.sh hooks/vault/a.sh "zz$S" "$BKD/moved__hooks__a.sh";             check_refused "a base that is not a commit id is refused"
plant x/../../../escape hooks/vault/a.sh "$S" "$BKD/moved__hooks__a.sh";       check_refused "an old path with .. is refused"
plant hooks/a.sh /etc/aios-planted "$S" "$BKD/moved__hooks__a.sh";             check_refused "an absolute new path is refused"
plant hooks/a.sh agents/custom/x.md "$S" "$BKD/moved__hooks__a.sh";            check_refused "a path under custom/ is refused"
plant u/same.md y/conf.md "$S" "$BKD/moved__hooks__a.sh";                      check_refused "a pair git does not show as a move is refused"
plant hooks/a.sh hooks/vault/a.sh "$S" "$OUTSIDE";                             check_refused "a saved copy outside the backups is refused"
plant hooks/a.sh hooks/vault/a.sh "$S" "$BKD/link.sh";                         check_refused "a saved copy that is a link out of the backups is refused"
printf 'garbage' > "$V/.aios-run/update-moved.json"; OUT=$(run_find "$H" "$S")
printf '%s\n' "$OUT" | grep -q '^moved-record	unreadable' && [ ! -e "$V/.aios-run/update-moved.json" ] \
  && ok "an unreadable record is reported and removed, so it cannot hold hash=" || no "an unreadable record was kept or passed silently" "$OUT"
# A good record still works after all that: the live detection is unaffected.
OUT=$(run_find "$H" "$S"); printf '%s\n' "$OUT" | grep -qx "$(printf 'carry\thooks/a.sh\thooks/vault/a.sh')" && ok "after refusing planted records, the real pair is still found" || no "a refused record hid the real pair" "$OUT"

# ── a mutant without the stub check must fail the copy case ──────────────────
H="$T/h4"; S=$(fixture "$H")
sed 's/if st.startswith("C") and (at_head is None or ("Moved to " + new).encode() not in at_head):/if False:/' "$T/find.sh" > "$T/find-mut.sh"
cmp -s "$T/find.sh" "$T/find-mut.sh" && no "MUTANT could not be built" \
  || { OUT=$(HOME="$H" bash -c "$(sed "s/{stored_hash}/$S/" "$T/find-mut.sh")" 2>&1)
       printf '%s\n' "$OUT" | grep -q 'd/orig.md' && ok "MUTANT: without the stub check a plain copy is taken for a move (the check is what stops it)" || no "MUTANT: the copy case does not depend on the stub check" "$OUT"; }

# ── the rest of the contract, in the spec ────────────────────────────────────
grep -q '(d) \*\*no moved-file edit is waiting\*\*: `~/aios/.aios-run/update-moved.json` does not exist' "$U" && ok "Step 7 keeps hash= while the record exists" || no "Step 7 does not hold on the record"
grep -q 'update-moves/olds" 2>/dev/null && continue' "$U" && ok "Step 3.4 leaves Step 3.8's old paths alone" || no "Step 3.4 would also ask about Step 3.8's old paths"
for c in today close-day; do
  grep -qF "\`Bash(cat ~/aios/.aios-run/update-moved.json 2>/dev/null || echo 'update-moved: none')\`" "$ROOT/plugins/aios/commands/$c.md" \
    && grep -q 'the record of edits to moved files can.t be read' "$ROOT/plugins/aios/commands/$c.md" \
    && ok "/$c shows the record, and an unreadable one" || no "/$c does not show the record"
done
printf '\n-- %d passed, %d failed --\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
