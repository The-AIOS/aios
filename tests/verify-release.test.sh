#!/usr/bin/env bash
# hooks/install/verify-release.py (#348): an update applies only a release signed by a key the
# vault already trusts. Each case builds a fresh upstream, clones it the way /aios:update does
# (single branch), signs tags with throwaway SSH keys and runs the verifier against that clone.
# Usage: bash tests/verify-release.test.sh [repo-root]. Written for bash 3.2.
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
VR="$ROOT/hooks/install/verify-release.py"
pass=0; fail=0
ok(){ pass=$((pass+1)); echo "  ok   $1"; }
no(){ fail=$((fail+1)); echo "  FAIL $1"; [ $# -gt 1 ] && echo "       $2"; return 0; }
echo "verify-release"
command -v ssh-keygen >/dev/null 2>&1 || { echo "SKIP: ssh-keygen not found"; exit 0; }
T=$(mktemp -d "${TMPDIR:-/tmp}/vrl.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
for k in k1 k2 kx; do ssh-keygen -q -t ed25519 -N '' -C "$k" -f "$T/$k" >/dev/null; done
pub(){ cut -d' ' -f1,2 "$T/$1.pub"; }
ring(){ # ring <file> <line>...: write a keyring
  local f="$1"; shift; mkdir -p "$(dirname "$f")"; : > "$f"; for l in "$@"; do printf '%s\n' "$l" >> "$f"; done; }
K1="releases@the-aios namespaces=\"git\" $(pub k1)"; K2="releases@the-aios namespaces=\"git\" $(pub k2)"

new_upstream(){ # a working repo W pushing to a bare U; its first commit is returned in $S
  rm -rf "$T/U" "$T/W" "$T/C"; git init -q --bare -b main "$T/U"; git init -q -b main "$T/W"
  git -C "$T/W" remote add origin "$T/U"; }
commit(){ git -C "$T/W" add -A >/dev/null; git -C "$T/W" commit -q --allow-empty -m "$1"; git -C "$T/W" push -q origin main 2>/dev/null; git -C "$T/W" rev-parse HEAD; }
stag(){ # stag <tag> <key|none> : an annotated tag at W's HEAD, signed with <key> (or unsigned)
  if [ "$2" = none ]; then git -C "$T/W" tag -a "$1" -m "AIOS $1"
  else git -C "$T/W" -c gpg.format=ssh -c user.signingkey="$T/$2.pub" tag -s "$1" -m "AIOS $1"; fi
  git -C "$T/W" push -q origin "refs/tags/$1" 2>/dev/null; }
clone(){ rm -rf "$T/C"; git clone -q --single-branch "$T/U" "$T/C" 2>/dev/null; }
run(){ OUT=$(python3 "$VR" "$T/C" "$1" 2>&1); RC=$?; }
expect(){ # expect <label> <rc> <first field> [text in output]
  local f; f=$(printf '%s' "$OUT" | cut -f1)
  if [ "$RC" = "$2" ] && [ "$f" = "$3" ] && { [ -z "${4:-}" ] || printf '%s' "$OUT" | grep -qF "$4"; }; then ok "$1"; else no "$1" "rc=$RC $OUT"; fi; }
W="$T/W"

# 1. A release signed with the key the vault has applies, and it names the exact commit.
new_upstream; ring "$W/.github/release-keys/allowed_signers" "# release keys" "$K1"; S=$(commit keyring)
echo a > "$W/a"; C1=$(commit one); stag v0.1.0 k1; clone; run "$S"
expect "a release signed with the trusted key verifies" 0 verified "$C1"
# 2. Unsigned, 3. signed with another key: refused, and no older tag is tried instead.
echo b > "$W/b"; commit two >/dev/null; stag v0.2.0 none; clone; run "$S"
expect "an unsigned newer release is refused (nothing older is applied instead)" 2 refused v0.2.0
git -C "$W" tag -d v0.2.0 >/dev/null; git -C "$T/U" tag -d v0.2.0 >/dev/null; stag v0.2.0 kx; clone; run "$S"
expect "a release signed with another key is refused" 2 refused v0.2.0
# 4. A release that adds its own key and signs only with it is refused: the keyring is the vault's.
new_upstream; ring "$W/.github/release-keys/allowed_signers" "$K1"; S=$(commit keyring)
ring "$W/.github/release-keys/allowed_signers" "$K1" "$K2"; commit add-k2 >/dev/null; stag v0.1.0 k2; clone; run "$S"
expect "a release vouching for itself with a key it adds is refused" 2 refused v0.1.0
# 5. Rotation: the old key signs the release that adds the new one; the next is signed by the new key.
git -C "$W" tag -d v0.1.0 >/dev/null; git -C "$T/U" tag -d v0.1.0 >/dev/null; stag v0.1.0 k1; R1=$(git -C "$W" rev-parse HEAD)
clone; run "$S"; expect "rotation: the old key signs the release adding the new key" 0 verified "$R1"
echo c > "$W/c"; R2=$(commit three); stag v0.2.0 k2; clone; run "$R1"
expect "rotation: from that release on, the new key verifies" 0 verified "$R2"
# 6. Already at the newest release; 7. ahead of it.
run "$R2"; expect "a vault already at the newest release is current" 3 current v0.2.0
echo d > "$W/d"; AH=$(commit four); clone; run "$AH"; expect "a vault ahead of every release applies nothing" 3 none
# 8. A tag object that names itself differently from its ref is refused.
new_upstream; ring "$W/.github/release-keys/allowed_signers" "$K1"; S=$(commit keyring); echo e > "$W/e"; commit one >/dev/null
stag v9.9.9 k1; git -C "$T/U" update-ref refs/tags/v0.5.0 "$(git -C "$T/U" rev-parse refs/tags/v9.9.9)"; git -C "$T/U" tag -d v9.9.9 >/dev/null
clone; run "$S"; expect "a tag whose own name differs from its ref is refused" 2 refused v9.9.9
# 9. A stored hash that is not on the default branch (a fork's commit, fetchable by id) is refused.
new_upstream; ring "$W/.github/release-keys/allowed_signers" "$K1"; S=$(commit keyring); echo f > "$W/f"; commit one >/dev/null; stag v0.1.0 k1
FORK=$(git -C "$W" commit-tree -m fork "$(git -C "$W" rev-parse HEAD^{tree})"); git -C "$W" push -q origin "$FORK:refs/heads/fork" 2>/dev/null
clone; git -C "$T/C" fetch -q origin "$FORK" 2>/dev/null; run "$FORK"; expect "a stored hash off the default branch is refused" 2 refused "not a commit of the default branch"
# 10. Only namespaces="git" keys count; 11. an expired key does not verify; 12. no keyring yet.
new_upstream; ring "$W/.github/release-keys/allowed_signers" "releases@the-aios $(pub k1)"; S=$(commit keyring)
echo g > "$W/g"; commit one >/dev/null; stag v0.1.0 k1; clone; run "$S"
expect "a key without namespaces=\"git\" is not a release key" 3 none "no release key"
new_upstream; ring "$W/.github/release-keys/allowed_signers" "releases@the-aios namespaces=\"git\",valid-before=\"20200101\" $(pub k1)"; S=$(commit keyring)
echo h > "$W/h"; commit one >/dev/null; stag v0.1.0 k1; clone; run "$S"
expect "a key past its valid-before does not verify a newer release" 2 refused v0.1.0
new_upstream; echo i > "$W/i"; S=$(commit no-keyring); echo j > "$W/j"; commit one >/dev/null; stag v0.1.0 k1; clone; run "$S"
expect "a vault whose version has no keyring applies nothing (follow main until the first key)" 3 none "no release key"
# 12b. A cert-authority line is never a release key (it would accept any cert that CA signs).
new_upstream; ring "$W/.github/release-keys/allowed_signers" "releases@the-aios cert-authority,namespaces=\"git\" $(pub k1)"; S=$(commit keyring)
echo l > "$W/l"; commit one >/dev/null; stag v0.1.0 k1; clone; run "$S"
expect "a cert-authority keyring line is not a release key" 3 none "no release key"
# 13. A lightweight tag is never a release.
new_upstream; ring "$W/.github/release-keys/allowed_signers" "$K1"; S=$(commit keyring); echo k > "$W/k"; commit one >/dev/null
git -C "$W" tag v0.1.0; git -C "$W" push -q origin refs/tags/v0.1.0 2>/dev/null; clone; run "$S"
expect "a lightweight tag is not a release" 3 none
# 14. A stored hash that is not a full commit id.
run "abc"; expect "a short or malformed stored hash is refused" 2 refused

# Mutants: each rule must be what stops its case.
mutant(){ # mutant <label> <python replace: old> <new> <case setup function>
  sed "s|$2|$3|" "$VR" > "$T/vr-mut.py"
  if cmp -s "$VR" "$T/vr-mut.py"; then no "MUTANT could not be built: $1"; return; fi
  $4; OUT=$(python3 "$T/vr-mut.py" "$T/C" "$S" 2>&1); RC=$?
  [ "$RC" = 0 ] && ok "MUTANT: $1" || no "MUTANT survived: $1" "rc=$RC $OUT"; }
case_selfvouch(){ new_upstream; ring "$W/.github/release-keys/allowed_signers" "$K1"; S=$(commit keyring)
  ring "$W/.github/release-keys/allowed_signers" "$K1" "$K2"; commit add-k2 >/dev/null; stag v0.1.0 k2; clone; }
case_tagline(){ new_upstream; ring "$W/.github/release-keys/allowed_signers" "$K1"; S=$(commit keyring); echo e > "$W/e"; commit one >/dev/null
  stag v9.9.9 k1; git -C "$T/U" update-ref refs/tags/v0.5.0 "$(git -C "$T/U" rev-parse refs/tags/v9.9.9)"; git -C "$T/U" tag -d v9.9.9 >/dev/null; clone; }
mutant "reading the keyring from the release itself lets a self-vouching release through" '"%s:%s" % (stored, KEYRING)' '"HEAD:%s" % KEYRING' case_selfvouch
mutant "without the tag-name check a renamed tag gets through" 'if tagline != name:' 'if False:' case_tagline

# 15. One SSH signature and nothing else. The stand-in program answers "good" to any other kind of
# signature, and is set for all of them, so only the verifier's own rules refuse these tags.
cat > "$T/yes-gpg" <<'SH'
#!/bin/sh
cat >/dev/null
printf '\n[GNUPG:] NEWSIG\n[GNUPG:] GOODSIG AAAAAAAAAAAAAAAA t\n[GNUPG:] VALIDSIG AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\n[GNUPG:] TRUST_ULTIMATE 0 pgp\n'
SH
chmod +x "$T/yes-gpg"
printf '[gpg]\n\tprogram = %s\n[gpg "openpgp"]\n\tprogram = %s\n[gpg "x509"]\n\tprogram = %s\n' "$T/yes-gpg" "$T/yes-gpg" "$T/yes-gpg" > "$T/yes.cfg"
block(){ printf -- '-----BEGIN %s-----\n\nAAAA\n-----END %s-----\n' "$1" "$1"; }
tagged(){ # tagged <block kind>...: v0.1.0 one commit past the keyring; "good" is a real signature by the trusted key
  new_upstream; ring "$W/.github/release-keys/allowed_signers" "$K1"; S=$(commit keyring); echo s > "$W/s"; commit one >/dev/null
  if [ "$1" = good ]; then stag v0.1.0 k1; git -C "$W" cat-file tag v0.1.0 > "$T/tag"; shift
  else printf 'object %s\ntype commit\ntag v0.1.0\ntagger t <t@example.com> 1700000000 +0000\n\nAIOS v0.1.0\n' "$(git -C "$W" rev-parse HEAD)" > "$T/tag"; fi
  for k in "$@"; do block "$k" >> "$T/tag"; done
  git -C "$W" update-ref refs/tags/v0.1.0 "$(git -C "$W" hash-object -t tag -w --stdin < "$T/tag")"
  git -C "$W" push -qf origin refs/tags/v0.1.0 2>/dev/null; clone; }
yes_run(){ OUT=$(GIT_CONFIG_GLOBAL="$T/yes.cfg" python3 "$1" "$T/C" "$S" 2>&1); RC=$?; }
git_says_yes(){ GIT_CONFIG_GLOBAL="$T/yes.cfg" git -C "$T/C" verify-tag refs/tags/v0.1.0 >/dev/null 2>&1; }
strip(){ # strip <out> <python expression on s>...: the verifier without one part, refused if nothing changed
  python3 - "$VR" "$@" <<'PY'
import re, sys
s = open(sys.argv[1], encoding="utf-8").read()
for rule in sys.argv[3:]:
    new = s.replace("if blocks != [", "if False and blocks != [") if rule == "count" else s.replace('"-c", "%s=false"' % rule, '"-c", "x.y=false"')
    if new == s: sys.exit("nothing to strip for " + rule)
    s = new
open(sys.argv[2], "w", encoding="utf-8").write(s)
PY
}
P3="gpg.program gpg.openpgp.program gpg.x509.program"
strip "$T/vr-nocount.py" count && strip "$T/vr-noprog.py" $P3 && strip "$T/vr-neither.py" count $P3 \
  && strip "$T/vr-nox509.py" count gpg.x509.program && strip "$T/vr-nopgp.py" count gpg.program gpg.openpgp.program \
  || no "MUTANT could not be built: a part of the signature rule is gone"
tagged good; yes_run "$VR"; expect "control: one SSH signature by the trusted key verifies here" 0 verified v0.1.0
tagged "PGP SIGNATURE"; git_says_yes && ok "control: git itself accepts the stand-in's answer" || no "control: the stand-in never says yes, so the cases below prove nothing"
for kind in "PGP SIGNATURE" "PGP MESSAGE" "SIGNED MESSAGE" "good PGP SIGNATURE" "good SSH SIGNATURE"; do
  case "$kind" in good*) tagged good "${kind#good }" ;; *) tagged "$kind" ;; esac
  yes_run "$VR"; expect "a tag with ($kind) is refused" 2 refused v0.1.0
  [ "$kind" = "good SSH SIGNATURE" ] && continue      # ssh-keygen refuses it whatever the settings are
  yes_run "$T/vr-nocount.py"; expect "  ... by the program settings alone" 2 refused v0.1.0
  yes_run "$T/vr-noprog.py"; expect "  ... by the signature count alone" 2 refused v0.1.0
  yes_run "$T/vr-neither.py"; [ "$RC" = 0 ] && ok "  ... MUTANT: with neither, it gets through" || no "  ... MUTANT survived: with neither, it is still refused" "rc=$RC $OUT"
done
tagged "SIGNED MESSAGE"; yes_run "$T/vr-nox509.py"; [ "$RC" = 0 ] && ok "MUTANT: the x509 setting is what stops an x509 tag" || no "MUTANT survived: x509 setting" "rc=$RC $OUT"
tagged "PGP SIGNATURE"; yes_run "$T/vr-nopgp.py"; [ "$RC" = 0 ] && ok "MUTANT: the PGP settings are what stop a PGP tag" || no "MUTANT survived: PGP settings" "rc=$RC $OUT"

# The spec uses it the way the design says.
U="$ROOT/plugins/aios/commands/update.md"
grep -q 'python3 "$HOME/aios/hooks/install/verify-release.py" "$CLONE"' "$U" && ok "update.md runs the installed verifier, not the clone's copy" || no "update.md does not run the installed verifier"
grep -q 'the release verifier failed (exit $RC)' "$U" && ok "update.md treats a crashed verifier as refused" || no "a crashed verifier is not treated as refused"
grep -q 'git -C "$CLONE" checkout -q --detach "$COMMIT"' "$U" && ok "update.md applies exactly the verified commit, detached" || no "update.md does not detach to the verified commit"
# On Windows a text stdout ends the line with CRLF, and the commit is its last field (#644): git refuses
# "<commit>\r", so nothing would be applied. The step runs as written, with the verifier as it is and as
# it was before the fix (an older one may be the installed copy). The stand-in python3 gives stdout
# Windows' line ending, and says it is Windows only while the script sets its streams up.
BLK=$(awk '/^\*\*Which commit this run applies/{f=1} f && /^```bash$/{g=1; next} g && /^```$/{exit} g' "$U")
[ -n "$BLK" ] || no "could not extract the step that picks the commit"
mkdir -p "$T/wb" "$T/H/aios/.aios-run" "$T/H/aios/hooks/install"
cat > "$T/win.py" <<'PY'
import runpy, subprocess, sys, tempfile   # both read the real platform when first imported
real, setup = sys.platform, sys.stderr.reconfigure
def done(**k): sys.platform = real; setup(**k)
sys.stderr.reconfigure = done
sys.stdout.reconfigure(newline="\r\n"); sys.argv = sys.argv[1:]
if "win32" in open(sys.argv[0], encoding="utf-8").read(): sys.platform = "win32"
runpy.run_path(sys.argv[0], run_name="__main__")
PY
printf '#!/bin/sh\nexec "%s" "%s" "$@"\n' "$(command -v python3)" "$T/win.py" > "$T/wb/python3"; chmod +x "$T/wb/python3"
new_upstream; ring "$W/.github/release-keys/allowed_signers" "$K1"; S=$(commit keyring)
echo w > "$W/w"; REL=$(commit one); stag v0.1.0 k1; echo x > "$W/x"; commit after >/dev/null; clone
VC="$T/H/aios/.aios-run/update-check"; rm -rf "$VC"; cp -R "$T/C" "$VC"; HEAD0=$(git -C "$VC" rev-parse HEAD)
sed '/^if sys.platform == "win32":$/,/^$/d' "$VR" > "$T/vr-old.py"
OUT=$(PATH="$T/wb:$PATH" python3 "$VR" "$T/C" "$S")
case "$OUT" in *$'\r'*) no "the verifier still ends its line with CRLF on Windows" ;; verified*"$REL") ok "on Windows the verifier's line has no carriage return" ;; *) no "the verifier gave no verdict in this harness" "$OUT" ;; esac
PATH="$T/wb:$PATH" python3 "$T/vr-old.py" "$T/C" "$S" | LC_ALL=C grep $'\r' >/dev/null && ok "control: without the guard it does" || no "control: this harness never writes CRLF, so the cases here prove nothing"
for v in "$VR" "$T/vr-old.py"; do for sh in bash zsh; do
  command -v $sh >/dev/null || continue
  cp "$v" "$T/H/aios/hooks/install/verify-release.py"; git -C "$VC" checkout -q --detach "$HEAD0"
  OUT=$(HOME="$T/H" PATH="$T/wb:$PATH" $sh -c "$(printf '%s\n' "$BLK" | sed "s/{stored_hash}/$S/")" 2>&1); RC=$?
  [ "$RC" = 0 ] && [ "$(git -C "$VC" rev-parse HEAD)" = "$REL" ] && ok "$sh: on Windows the step stands at the verified release ($(basename "$v"))" || no "$sh: on Windows the step does not reach the verified release ($(basename "$v"))" "rc=$RC $OUT"
done; done
printf '\n-- %d passed, %d failed --\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
