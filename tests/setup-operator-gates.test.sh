#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# The setup path must not stop the operator more than once, and must not hand
# Windows a command that does not exist there.
#
# WHY THIS EXISTS. A real Windows install through the AIOS App stopped twice for
# things only the operator could do — GitHub login mid-step-2, then `/add-dir
# ~/.claude` at step 8, after work had already been done around the block. On the
# way it cloned into a sibling `~/aios-src` it then could not read (the App starts
# the session inside an empty `~/aios`), and it rewired two of the three hooks by
# trial, because SETUP.md named `pwsh` (never installed by the Windows
# prerequisites) and `python3` (the Microsoft Store placeholder).
#
# Each assertion below is paired with a mutation that must make it FAIL, so the
# guard cannot pass by measuring nothing.
#
# Canonical-only (Tier 0). Run:  bash tests/setup-operator-gates.test.sh
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
PY=python3; command -v python3 >/dev/null 2>&1 && python3 -c '' 2>/dev/null || PY=python
TMP="${TMPDIR:-/tmp}/aios-setup-gates.$$"; mkdir -p "$TMP"; trap 'rm -rf "$TMP"' EXIT

# ── checks, each a function of a SETUP.md path so the mutations can reuse them ──
# The Claude-facing block is an HTML <details>, not a blockquote (see cold-start-interview.test.sh 4b).
block(){ awk '/<summary>.*Reading this as Claude/,/<\/details>/' "$1"; }
# Everything before the numbered clone step.
# No early `exit` in these awks and no `grep -q` downstream: under `set -o pipefail` a reader
# that stops early SIGPIPEs its writer, the pipeline reports 141, and the check fails on Linux
# while passing on Windows (which does not deliver SIGPIPE the same way). Read to the end.
before_clone(){ block "$1" | awk '/^2\. Clone/{d=1} !d{print}'; }
step2(){ block "$1" | awk '/^2\. Clone/{f=1;print;next} f&&/^[0-9]+\. /{f=0;d=1} f&&!d{print}'; }
has(){ grep -F -- "$1" >/dev/null; }

gates_up_front(){ before_clone "$1" | has 'gh auth status' && before_clone "$1" | has '/add-dir'; }
clone_in_place(){ step2 "$1" | has 'git clone https://github.com/The-AIOS/aios.git .'; }
no_pwsh(){ ! grep -qE 'pwsh (-File|skills/)' "$1"; }
# `/add-dir` never reaches the session, so the ask must tell the operator to send a message after
# it, or setup sits at an empty prompt waiting for a turn that never comes.
adddir_wakes(){ before_clone "$1" | grep -F '/add-dir <path>' | has 'then type **done**'; }
# No GitHub must not stop setup: step 2 names the fallback, and the fallback drops
# the framework origin so a vault commit can never target the public repo.
github_optional(){ step2 "$1" | has 'No GitHub → continue' && step2 "$1" | has 'remote remove origin'; }
# ...and the warning is re-derived from the remote every morning, not left to a marker.
# The probe lives in hooks/pipeline/vault-backup.sh (#359): /today must call it and render its lines.
backup_probe(){ grep -qF 'hooks/pipeline/vault-backup.sh' "$1" && grep -qF 'backup: none' "$1" && grep -qF 'Backup warning rendering' "$1" \
  && grep -qF 'remote get-url --push' hooks/pipeline/vault-backup.sh; }
win_block_runs(){
  "$PY" - "$1" <<'PY'
import io, json, sys
s = io.open(sys.argv[1], encoding='utf-8').read()
marker = 'On Windows — the same hooks'
if marker not in s: sys.exit(1)
body = s.split(marker, 1)[1].split('```json', 1)[1].split('```', 1)[0]
cfg = json.loads(body)
cmds = [h['command'] for ev in cfg['hooks'].values() for g in ev for h in g['hooks']] + [cfg['statusLine']['command']]
bad = [c for c in cmds if 'python3' in c or 'pwsh ' in c]
need = ['inject-datetime', 'guard-venture-mount', 'context-monitor.py"', 'provenance.py" --prompt', 'provenance.py" --tool', 'bus_log.py" --hook', 'floor-at-start.py"', 'model-switch-log.py"']
missing = [n for n in need if not any(n in c for c in cmds)]
sys.exit(1 if bad or missing else 0)
PY
}

echo "-- 1. the live file --"
[ "$(block SETUP.md | grep -cE '^[0-9]+\. ')" -ge 8 ] \
  && ok "Claude-facing block located" \
  || no "cannot locate the Claude-facing block" "every check below would pass by measuring nothing"
gates_up_front SETUP.md \
  && ok "GitHub login and /add-dir are asked for BEFORE the clone step" \
  || no "operator-only gates are not batched before step 2" "each one found later is a second, unexpected stop"
adddir_wakes SETUP.md \
  && ok "the /add-dir ask tells the operator to send a message after it" \
  || no "the /add-dir ask does not say to send a message after it" "/add-dir does not reach the session; setup waits at an empty prompt"
clone_in_place SETUP.md \
  && ok "step 2 clones INTO an empty ~/aios, not beside it" \
  || no "step 2 has no clone-in-place instruction" "the App starts the session inside ~/aios; a sibling clone is unreadable"
github_optional SETUP.md \
  && ok "no GitHub → setup continues, with the framework origin removed" \
  || no "step 2 has no no-GitHub fallback" "a failed login must warn, not block"
backup_probe plugins/aios/commands/today.md \
  && ok "/today re-derives the not-backed-up warning from the remote" \
  || no "/today has no backup probe" "a vault left local-only by setup would be silent forever"
# The executor applies settings and runs installers itself; a newcomer is never handed JSON,
# paths or shell to paste (#196 — a Windows first install stopped exactly there).
block SETUP.md | grep -F 'the operator never edits JSON, types a path or pastes a shell command' >/dev/null \
  && ok "the setup executor applies the technical steps itself" \
  || no "SETUP's executor block no longer forbids handing the operator JSON or shell" "#196"
block SETUP.md | grep -F 'never hand them the JSON to merge by hand' >/dev/null \
  && ok "a refused write is reported in a sentence, never handed over as JSON" \
  || no "SETUP no longer forbids the hand-merge fallback" "#196"

for f in SETUP.md plugins/aios/commands/cold-start-interview.md; do
  no_pwsh "$f" && ok "$f invokes no pwsh" \
    || no "$f still invokes pwsh" "the Windows prerequisites never install PowerShell 7"
done
win_block_runs SETUP.md \
  && ok "the Windows hooks block is valid JSON, 3 commands, no pwsh/python3" \
  || no "the Windows hooks block is missing, invalid, or names pwsh/python3" "SETUP §10 → On Windows"

echo "-- 2. each check fails on the defect it guards --"
M="$TMP/SETUP.md"
sed '/gh auth status/d' SETUP.md > "$M"
gates_up_front "$M" && no "gate check passed with the gh probe removed" "it is not measuring anything" || ok "gate check fires without the up-front probe"
sed 's#, then type \*\*done\*\* so I carry on##' SETUP.md > "$M"
adddir_wakes "$M" && no "add-dir check passed with the wake-up removed" "" || ok "add-dir check fires without the wake-up"
sed 's#git clone https://github.com/The-AIOS/aios.git \.#git clone https://github.com/The-AIOS/aios.git ~/aios-src#' SETUP.md > "$M"
clone_in_place "$M" && no "clone check passed with a sibling clone" "" || ok "clone check fires on a sibling clone"
sed 's#(Windows: `powershell -NoProfile -ExecutionPolicy Bypass -File skills/setup.ps1`)#(Windows: `pwsh skills/setup.ps1`)#' SETUP.md > "$M"
no_pwsh "$M" && no "pwsh check passed with pwsh reintroduced" "" || ok "pwsh check fires when pwsh is reintroduced"
sed 's#| python \\"C:/Users/<you>/aios/hooks/claude-identity/context-monitor.py#| python3 \\"C:/Users/<you>/aios/hooks/claude-identity/context-monitor.py#' SETUP.md > "$M"
win_block_runs "$M" && no "Windows block check passed with python3 reintroduced" "" || ok "Windows block check fires on python3"

sed '/remote remove origin/d' SETUP.md > "$M"
github_optional "$M" && no "GitHub fallback check passed with the fallback removed" "" || ok "GitHub fallback check fires without the fallback"
sed '/vault-backup.sh/d' plugins/aios/commands/today.md > "$TMP/today.md"
backup_probe "$TMP/today.md" && no "backup probe check passed with the probe removed" "" || ok "backup probe check fires without the probe"

echo "-- 3. the /today backup probe answers right for every remote setup (bash + zsh) --"
# It runs for EVERY existing operator every morning, so a false "not backed up" is a
# daily wrong alarm on a setup that works. Seven real shapes, each with its expected answer.
PROBE="$TMP/probe.sh"
# The probe is hooks/pipeline/vault-backup.sh (#359); /today must call it for this to count.
: > "$PROBE"; grep -qF 'Bash(bash ~/aios/hooks/pipeline/vault-backup.sh)' plugins/aios/commands/today.md && cp hooks/pipeline/vault-backup.sh "$PROBE"
# A gh that cannot answer: these remotes are fixtures, and a signed-in gh would look them up for real.
mkdir -p "$TMP/nogh"; printf '#!/bin/sh\nexit 1\n' > "$TMP/nogh/gh"; chmod +x "$TMP/nogh/gh"
if [ ! -s "$PROBE" ]; then no "cannot extract the backup probe from today.md" "the probe line changed shape — re-aim the grep"
else
  R="$TMP/remotes"
  mk(){ mkdir -p "$R/$1/aios"; git -C "$R/$1/aios" init -q; git -C "$R/$1/aios" -c user.email=t@t -c user.name=t commit -q --allow-empty -m x; }
  mk none
  mk private;   git -C "$R/private/aios"   remote add origin git@github.com:someone/aios.git
  mk renamed;   git -C "$R/renamed/aios"   remote add vault  git@github.com:someone/my-vault.git
                for br in main master; do git -C "$R/renamed/aios" config "branch.$br.remote" vault; done
  mk upstream;  git -C "$R/upstream/aios"  remote add origin https://github.com/someone/aios.git
                git -C "$R/upstream/aios"  remote add upstream https://github.com/The-AIOS/aios.git
  mk fresh;     git -C "$R/fresh/aios"     remote add origin https://github.com/The-AIOS/aios.git
  mk ssh;       git -C "$R/ssh/aios"       remote add origin git@github.com:The-AIOS/aios.git
  mk app;       git -C "$R/app/aios"       remote add origin https://github.com/The-AIOS/aios-app.git
  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || { [ -n "${CI:-}" ] && [ "$sh" = zsh ] && no "zsh available under CI" "install zsh"; continue; }
    for pair in none:none private:ok renamed:ok upstream:ok fresh:framework-origin ssh:framework-origin app:ok; do
      c="${pair%%:*}"; want="backup: ${pair#*:}"
      # framework-origin names the remote it found, so the operator removes the right one
      [ "${pair#*:}" = framework-origin ] && want="backup: framework-origin (origin)"
      got="$(HOME="$R/$c" PATH="$TMP/nogh:$PATH" "$sh" "$PROBE" 2>&1)"
      [ "$got" = "$want" ] && ok "$sh · $c → $want" || no "$sh · $c gave '$got'" "expected '$want'"
    done
  done
fi

echo "-- 4. an App-made ~/aios holding only .glass/ is checked out in place, not refused --"
# The App creates ~/aios with its own .glass/ state, and `git clone .` refuses a non-empty folder.
# Run SETUP's own in-place command (pointed at this checkout instead of GitHub) in such a folder.
CMD="$(grep -o 'only `.glass/`[^·]*' SETUP.md | grep -o '`git init[^`]*`' | head -1 | tr -d '`')"
if [ -z "$CMD" ]; then no "cannot find SETUP's in-place checkout command for an App-made ~/aios" "the .glass/ case must name its command"
else
  case "$CMD" in *--depth*) no "the in-place checkout is shallow" "a shallow history can be refused when pushed to the private repo" ;; *) ok "the in-place checkout is a full fetch" ;; esac
  # A tiny upstream stands in for GitHub: the framework's real .gitignore on a `main` branch, no
  # network. Built from scratch, never cloned from this checkout: CI checks out a shallow PR merge
  # ref with no `main`, which a clone would inherit.
  U="$TMP/upstream-src"; SRC="$TMP/upstream.git"
  mkdir -p "$U/plugins/aios"; cp .gitignore "$U/.gitignore"; echo "# AIOS" > "$U/CLAUDE.md"; echo x > "$U/plugins/aios/README.md"
  git -C "$U" init -q -b main 2>/dev/null || { git -C "$U" init -q; git -C "$U" checkout -q -b main; }
  git -C "$U" add -A && git -C "$U" -c user.email=t@t -c user.name=t commit -q -m upstream
  git clone -q --bare "$U" "$SRC"
  A="$TMP/app-aios"; mkdir -p "$A/.glass"; echo '{}' > "$A/.glass/state.json"
  ( cd "$A" && eval "$(printf '%s' "$CMD" | sed "s#https://github.com/The-AIOS/aios.git#$SRC#")" ) >/dev/null 2>&1
  { [ -f "$A/CLAUDE.md" ] && [ -d "$A/plugins/aios" ]; } && ok "the framework is checked out inside the App's folder" || no "in-place checkout failed" "$CMD"
  [ -f "$A/.glass/state.json" ] && ok "the App's .glass/ state survives" || no ".glass/ was lost"
  [ -z "$(git -C "$A" status --porcelain 2>/dev/null)" ] && ok ".glass/ is ignored: the checkout is clean" || no "the checkout is dirty" "$(git -C "$A" status --porcelain | head -3)"
fi

echo "-- 5. a renamed repo's old name is not taken silently; the tracker reads over HTTPS; the vault repo runs no CI --"
grep -q 'gh repo view "\$u/aios" --json name -q .name' SETUP.md && ok "step 2 asks GitHub which name 'aios' resolves to" || no "no redirect check before gh repo create" "a new aios would break a renamed repo's old links"
awk '/git remote get-url origin.*the-aios\/aios.*git remote remove origin/{o=NR} /^gh repo create \{your-username\}\/aios --private --source=\. \\$/{if(o)c=NR} /^  && gh api -X PUT repos\/\{your-username\}\/aios\/actions\/permissions -F enabled=false \\$/{if(c)a=NR} /^  && git push -u origin HEAD$/{if(a)p=1} END{exit !p}' SETUP.md && ok "§8 drops the framework origin, then create && Actions off && first push, chained" || no "§8 does not turn Actions off before the first push, or can push to the framework" "every vault push bills CI minutes; a failed create followed by a push sends the vault to the public repo"
grep -q -- '--source=. --push' SETUP.md plugins/aios/commands/today.md && no "a one-step create-and-push survives" "it pushes before Actions can be turned off" || ok "no create-and-push shortcut skips the Actions step"
grep -q "^   printf 'repo=https://github.com/The-AIOS/aios.git" SETUP.md && ok "setup writes the tracker over HTTPS" || no "the tracker is not HTTPS" "a machine with no SSH key pays a failed SSH attempt on every check"
grep -q 'git@github.com:The-AIOS/aios' plugins/aios/commands/update.md && no "update.md still defaults to SSH" "" || ok "update.md defaults to HTTPS"

echo; echo "-- $PASS passed, $FAIL failed --"
[ "$FAIL" -eq 0 ]
