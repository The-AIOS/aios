#!/usr/bin/env bash
# hooks/pipeline/vault-backup.sh (#359): /today's one-line answer to "is this vault backed up?".
# Each state is a real git repo in a throwaway folder; the GitHub visibility check runs against a
# stand-in `gh`, so nothing here touches the network. Canonical-only (Tier 0). bash 3.2.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
P="$ROOT/hooks/pipeline/vault-backup.sh"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; FAIL=$((FAIL+1)); }
T=$(mktemp -d "${TMPDIR:-/tmp}/vbk.XXXXXX"); trap 'rm -rf "$T"' EXIT
G(){ git -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
mkdir -p "$T/bin"
# The stand-in gh: `gh api repos/<slug> -q .private` answers from GH_PRIVATE (true|false), or fails.
cat > "$T/bin/gh" <<'SH'
#!/bin/sh
[ "$1" = api ] && [ -n "${GH_PRIVATE:-}" ] && { echo "$GH_PRIVATE"; exit 0; }
exit 1
SH
chmod +x "$T/bin/gh"
vault(){ # $1 dir, $2 commit age in days
  mkdir -p "$1"; G -C "$1" init -q -b main 2>/dev/null; echo x > "$1/note.md"
  when="@$(( $(date +%s) - ${2:-0} * 86400 ))"
  G -C "$1" add -A; GIT_AUTHOR_DATE="$when" GIT_COMMITTER_DATE="$when" G -C "$1" commit -qm n; }
run(){ AIOS_VAULT="$1" PATH="$T/bin:$PATH" bash "$P"; }

echo "── the four states the issue names ──"
vault "$T/none"
[ "$(run "$T/none")" = "backup: none" ] && ok "no remote: the line appears (backup: none)" || no "no remote: $(run "$T/none")"
vault "$T/good"; git init -q --bare "$T/good.git"; G -C "$T/good" remote add origin "$T/good.git"; G -C "$T/good" push -q origin main 2>/dev/null
[ "$(run "$T/good")" = "backup: ok" ] && ok "a remote with a recent push: nothing (backup: ok)" || no "pushed: $(run "$T/good")"
vault "$T/optout"; printf '## Settings\n\n- **Vault backup:** none (I back up another way)\n' > "$T/optout/USER.md"
[ "$(run "$T/optout")" = "backup: opted-out" ] && ok "opt-out in USER.md: nothing (backup: opted-out)" || no "opt-out: $(run "$T/optout")"
vault "$T/pub"; G -C "$T/pub" remote add origin https://github.com/someone/my-vault.git
[ "$(GH_PRIVATE=false run "$T/pub")" = "backup: public (origin)" ] && ok "a public GitHub remote: one warning (backup: public)" || no "public: $(GH_PRIVATE=false run "$T/pub")"

echo "── the rest of what it knows, and what it does not claim ──"
[ "$(GH_PRIVATE=true run "$T/pub")" != "backup: public (origin)" ] && ok "the same remote, private: no public warning" || no "a private repo was called public"
[ "$(run "$T/pub")" != "backup: public (origin)" ] && ok "gh cannot answer: no public warning (fail quiet)" || no "a visibility it could not read was reported"
vault "$T/fw"; G -C "$T/fw" remote add origin https://github.com/The-AIOS/aios.git
[ "$(run "$T/fw")" = "backup: framework-origin (origin)" ] && ok "the push remote is the public framework repo: framework-origin" || no "framework: $(run "$T/fw")"
vault "$T/up"; git init -q --bare "$T/up.git"; G -C "$T/up" remote add origin "$T/up.git"; G -C "$T/up" remote add upstream https://github.com/The-AIOS/aios.git; G -C "$T/up" push -q origin main 2>/dev/null
[ "$(run "$T/up")" = "backup: ok" ] && ok "the framework as a second, fetch-only remote: ok" || no "upstream: $(run "$T/up")"
vault "$T/stale" 1; git init -q --bare "$T/stale.git"; G -C "$T/stale" remote add origin "$T/stale.git"; G -C "$T/stale" push -q origin main 2>/dev/null
when="@$(( $(date +%s) - 12 * 86400 ))"; echo y >> "$T/stale/note.md"; G -C "$T/stale" add -A; GIT_AUTHOR_DATE="$when" GIT_COMMITTER_DATE="$when" G -C "$T/stale" commit -qm late
case "$(run "$T/stale")" in "backup: stale (origin, 12d)") ok "work from 12 days ago never reached the remote: stale" ;; *) no "stale: $(run "$T/stale")" ;; esac
[ "$(AIOS_BACKUP_STALE_DAYS=30 run "$T/stale")" = "backup: ok" ] && ok "control: under the threshold it is not stale" || no "the threshold does not gate"
vault "$T/never" 9; git init -q --bare "$T/never.git"; G -C "$T/never" remote add origin "$T/never.git"
case "$(run "$T/never")" in "backup: stale (origin, 9d)") ok "a remote never pushed to, with 9-day-old work: stale" ;; *) no "never pushed: $(run "$T/never")" ;; esac
[ "$(AIOS_VAULT="$T/nothing-here" bash "$P")" = "backup: ok" ] && ok "not a repo: cannot tell, so silent" || no "a non-repo produced a warning"
cp -R "$T/none" "$T/none-before"; run "$T/none" >/dev/null
[ -z "$(git -C "$T/none" remote)" ] && diff -rq "$T/none" "$T/none-before" >/dev/null && ok "it never creates a remote or changes the vault" || no "the probe changed the vault"

echo "── /today runs this script, and renders every warning it can print ──"
TD="$ROOT/plugins/aios/commands/today.md"
grep -F 'hooks/pipeline/vault-backup.sh' "$TD" >/dev/null && ok "/today's data step calls the script" || no "/today does not call vault-backup.sh"
for st in 'backup: none' 'backup: framework-origin' 'backup: public' 'backup: stale'; do
  grep -F "returns \`$st" "$TD" >/dev/null && ok "/today renders '$st'" || no "/today has no rendering for '$st'"
done

echo "── RESULT: $PASS passed, $FAIL failed  (${BASH_VERSION:+bash $BASH_VERSION}) ──"
[ "$FAIL" = 0 ]
