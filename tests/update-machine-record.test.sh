#!/usr/bin/env bash
# /aios:update keeps a per-computer record of the machine steps it ran (#587).
#
# `.aios-update` travels with the vault, so on a vault shared by two computers the one that ran the
# update commits hash= and the other pulls it and reads "current". Its own settings, shell wrappers,
# connectors and plugin cache then stay on the previous release and nothing says so. Each computer
# therefore keeps ~/aios/.aios-run/update-machine (gitignored), and Step 2.1 lists the machine steps
# that are due from it, on every path, the already-current one included.
#
# Static: the spec reads the record before declaring a vault current, gates Step 4 on Step 2.1's list,
# writes the record in Step 7 on its own conditions and cleans the list up; SETUP writes it after the
# installers. Live: Step 2.1's block, extracted from the spec, run against a fixture clone. It covers
# no record (the second-computer case: every step once), a record at HEAD, a lagging record, a record
# the clone cannot resolve, a CRLF record, a read-only clone. Written for bash 3.2.
# Usage: bash tests/update-machine-record.test.sh [repo-root]
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
U="$ROOT/plugins/aios/commands/update.md"
pass=0; fail=0
ok(){ pass=$((pass+1)); echo "  ok   $1"; }
no(){ fail=$((fail+1)); echo "  FAIL $1"; [ -n "${2:-}" ] && echo "       $2"; }
echo "update-machine-record"

echo "-- the spec --"
grep -q '^### The machine record' "$U" && ok "the tracker section defines the machine record" || no "no § The machine record"
grep -q '~/aios/.aios-run/update-machine$' "$U" && ok "the record lives in .aios-run/ (gitignored, per computer)" || no "the record's path is not named"
grep -q 'If HEAD matches stored hash, \*\*first run Step 2.1' "$U" \
  && ok "the already-current path reads the record before declaring the vault current" \
  || no "Step 1's already-current path does not run Step 2.1 first" "a second computer would read 'current' and skip its own steps"
grep -q 'Steps 6.85, 6.86 and 6.88, which this path used to skip' "$U" \
  && ok "a machine pass runs the every-run checks the current path skipped" || no "the machine pass does not run 6.85/6.86/6.88"
grep -q "Step 2.1's list\*\* (\`~/aios/.aios-run/update-machine-files\`)" "$U" \
  && ok "Step 4 is gated on this computer's list, not on what Step 3 applied" || no "Step 4 is still gated on Step 3's applies only"
grep -q '> "$HOME/aios/.aios-run/update-machine.tmp"' "$U" && grep -q 'mv "$HOME/aios/.aios-run/update-machine.tmp" "$HOME/aios/.aios-run/update-machine"' "$U" \
  && ok "Step 7 writes the record through a temp file" || no "Step 7 does not write the record"
grep -q 'Do not write it when a due step failed, or was left owed because nobody was present' "$U" \
  && ok "an owed or failed step leaves the record where it was" || no "the record's write conditions are not stated"
grep -q "Step 2.1's list is removed with them, on the same condition: \`rm -f \"\$HOME/aios/.aios-run/update-machine-files\"\`" "$U" \
  && ok "Step 7 removes the list" || no "Step 7 leaves update-machine-files behind"
grep -q '^rm -f "$HOME/aios/.aios-run/update-machine-files"' "$U" \
  && ok "Step 1 removes a list an earlier run left" || no "a stale machine list could stand in for this run's"
s8=$(grep -n '^8\. Wire the \*\*universal hooks\*\*' "$ROOT/SETUP.md" | cut -d: -f1)
sr=$(grep -n '> ~/aios/.aios-run/update-machine$' "$ROOT/SETUP.md" | cut -d: -f1)
{ [ -n "$s8" ] && [ -n "$sr" ] && [ "$sr" -gt "$s8" ]; } \
  && ok "SETUP writes the record after the installers it vouches for" || no "SETUP's record write is missing or precedes the installers (line ${sr:-none} vs step 8 at ${s8:-none})"

echo "-- Step 2.1's block, run --"
T=$(mktemp -d "${TMPDIR:-/tmp}/umr.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
C="$T/clone"; H="$T/home"; mkdir -p "$C" "$H/aios"
g(){ git -C "$C" -c user.email=t@t -c user.name=t "$@"; }
mkdir -p "$C/hooks/claude-identity" "$C/hooks/install" "$C/hooks/git" "$C/hooks/pipeline" "$C/skills/aios/a" "$C/skills/custom/mine" \
         "$C/plugins/aios/commands" "$C/plugins/aios/.claude-plugin" "$C/agents"
echo w1 > "$C/hooks/claude-identity/install-wrappers.sh"; echo s1 > "$C/hooks/install/install-settings.py"
echo p > "$C/hooks/git/pre-push"; echo f > "$C/hooks/pipeline/freshness-probe.sh"; echo k > "$C/skills/aios/a/SKILL.md"
echo c > "$C/skills/custom/mine/SKILL.md"; echo u > "$C/plugins/aios/commands/update.md"; echo '{}' > "$C/plugins/aios/.claude-plugin/plugin.json"
echo a > "$C/agents/x.md"
git -C "$C" init -q && g add -A && g commit -qm A
A=$(git -C "$C" rev-parse HEAD)
echo w2 > "$C/hooks/claude-identity/install-wrappers.sh"; echo a2 > "$C/agents/x.md"; g commit -qam B
B=$(git -C "$C" rev-parse HEAD)

awk '/^### 2\.1\. What this computer/{f=1} f&&/^```bash$/{g=1;next} g&&/^```$/{exit} g' "$U" \
  | sed -e "s|^CLONE=\"[$]HOME/aios/[.]aios-run/update-check\";|CLONE=\"$C\";|" > "$T/step21.sh"
grep -q "CLONE=\"$C\"" "$T/step21.sh" || no "could not point Step 2.1's block at the fixture" "$(head -3 "$T/step21.sh")"
MR="$H/aios/.aios-run/update-machine"; MF="$H/aios/.aios-run/update-machine-files"
run(){ out=$(HOME="$H" bash "$T/step21.sh" 2>&1); rc=$?; }
has(){ grep -qx "$1" "$MF" 2>/dev/null; }

rm -f "$MR"; run
{ [ "$rc" = 0 ] && has hooks/claude-identity/install-wrappers.sh && has hooks/install/install-settings.py && has hooks/git/pre-push \
  && has skills/aios/a/SKILL.md && has plugins/aios/commands/update.md && has plugins/aios/.claude-plugin/plugin.json; } \
  && ok "no record (a vault at HEAD on a second computer): every machine step is due once" || no "no record listed too little (rc=$rc)" "$out / $(tr '\n' ' ' < "$MF" 2>/dev/null)"
printf '%s\n' "$out" | grep -q '^machine record: none' && ok "it says the computer has no record" || no "no-record run printed: $out"
{ ! has skills/custom/mine/SKILL.md && ! has agents/x.md && ! has hooks/pipeline/freshness-probe.sh; } \
  && ok "custom/ and files no machine step reads are never listed" || no "the list holds operator or non-machine files: $(tr '\n' ' ' < "$MF")"

printf 'hash=%s\nat=2026-12-16\n' "$B" > "$MR"; run
{ [ "$rc" = 0 ] && [ ! -s "$MF" ]; } && ok "a record at HEAD lists nothing (the current path stays as it was)" || no "a record at HEAD listed: $(tr '\n' ' ' < "$MF")"

printf 'hash=%s\n' "$A" > "$MR"; run
{ [ "$rc" = 0 ] && [ "$(cat "$MF")" = hooks/claude-identity/install-wrappers.sh ]; } \
  && ok "a lagging record lists exactly what changed since it" || no "a lagging record listed: $(tr '\n' ' ' < "$MF")"

printf 'hash=%s\r\nat=2026-12-16\r\n' "$A" > "$MR"; run
[ "$(cat "$MF")" = hooks/claude-identity/install-wrappers.sh ] && ok "a CRLF record is read" || no "a CRLF record read as: $out"

printf 'hash=0123456789012345678901234567890123456789\n' > "$MR"; run
{ [ "$rc" = 0 ] && has hooks/install/install-settings.py && printf '%s\n' "$out" | grep -q '^machine record: none'; } \
  && ok "a record the clone cannot resolve is no baseline: every step once" || no "an unresolvable record listed: $(tr '\n' ' ' < "$MF")"

printf 'hash=%s\n' "$A" > "$MR"; chmod -R a-w "$C"; run; chmod -R u+w "$C"
[ "$rc" = 0 ] && [ "$(cat "$MF")" = hooks/claude-identity/install-wrappers.sh ] \
  && ok "it runs against a read-only clone (writes only .aios-run/)" || no "a read-only clone failed (rc=$rc): $out"

# CONTROL: the spec before #587 gated Step 4 on Step 2's stored..HEAD list. For a vault already at
# HEAD that list is empty, so the second computer ran nothing. Reproduce it on the same fixture.
old=$(git -C "$C" diff --no-renames --name-only "$B"..HEAD -- hooks plugins skills | grep -c .)
[ "$old" = 0 ] && ok "control: the vault's own stored..HEAD list is empty at HEAD, which is how the steps were skipped" \
  || no "control did not reproduce the gap ($old files)"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
