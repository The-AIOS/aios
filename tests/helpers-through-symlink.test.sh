#!/usr/bin/env bash
# Every hook finds its siblings and the framework root from its own file's REAL location when that
# file is a symlink (#464), and the hooks/claude-identity/ helpers find their siblings (_fs.py, _watch.py, _resume.py, hooks/pipeline/)
# from their own file's REAL location, so a helper loaded through a FILE symlink still works (#446).
# With abspath it looked beside the link, found nothing, and failed: one install layout that symlinks
# a helper would have broken only that helper (#419's test caught it in _resume.py; #446 is the rest).
#
# Each case symlinks ONE helper file into an empty folder, loads it from there, and calls the
# function that imports a sibling lazily (a top-level import alone would not exercise those).
# A call can succeed without the fix (a sibling already imported, or an error swallowed), so every
# case also checks WHERE it looked: the link's folder never lands on sys.path, a case that returns
# False fails, and the path-valued lookups (load_watch, kick_watcher, record_health) name the real
# file (#458 review).
# Throwaway HOME and CLAUDE_CONFIG_DIR: nothing reads or writes the real config.
# Canonical-only (Tier 0). bash 3.2. Run: bash tests/helpers-through-symlink.test.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
D="$ROOT/hooks/claude-identity"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; FAIL=$((FAIL+1)); }
T=$(mktemp -d "${TMPDIR:-/tmp}/hlink.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
export HOME="$T/home" CLAUDE_CONFIG_DIR="$T/cfg" AIOS_QUOTA_NOTIFY=0   # never a real desktop banner
mkdir -p "$HOME" "$CLAUDE_CONFIG_DIR/sessions"

# helper file | python expression run on the module loaded through the link
while IFS='|' read -r f expr; do
  [ -n "$f" ] || continue
  L="$T/link-${f%.py}"; mkdir -p "$L"; ln -sf "$D/$f" "$L/$f"
  out=$(cd "$T" && HL_D="$D" python3 - "$L/$f" "$expr" 2>&1 <<'PY'
import importlib.util, sys
path, expr = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("m", path)
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
import os
CAP = []
r = eval(expr, {"m": m, "os": os, "CAP": CAP, "D": os.environ["HL_D"], "H": os.environ["HOME"]})
link_dir = os.path.abspath(os.path.dirname(path))   # normalised as sys.path entries are ($TMPDIR may end in /)
if any(os.path.abspath(p or ".") == link_dir for p in sys.path):
    print("looked beside the link: %s is on sys.path" % link_dir); sys.exit(1)
if r is False:
    print("the lookup did not find the real sibling"); sys.exit(1)
print(repr(r))
PY
); rc=$?
  if [ "$rc" = 0 ]; then ok "$f through a file symlink: $expr"; else no "$f through a file symlink: $expr -> $(printf '%s' "$out" | tail -1)"; fi
done <<'CASES'
_kill_target.py|m.registry_dir()
_kill_target.py|m.pid_alive(os.getpid())
_resume.py|m.is_pid_alive(os.getpid())
_accounts.py|m.identities_dir()
_cache.py|m.config_dir()
_cache.py|m.current_gen()
_cache.py|os.path.realpath(m.load_watch().__file__) == os.path.realpath(D + "/_watch.py")
_cache.py|[setattr(m.subprocess, "Popen", lambda a, **k: CAP.append(a)), m.kick_watcher(H, 0)] and len(CAP) == 1 and CAP[0][1] == os.path.join(os.path.realpath(D), "_watch.py")
context-monitor.py|m._account_aliases() is not None
_watch.py|[m.record_health()] and os.path.exists(os.path.join(H, ".aios", "health", "quota-watch.json"))
CASES

echo "── 2. every other hook finds its siblings and its root through a file symlink (#464) ──"
# Each expression must be True on the module loaded through the link. R is the real hooks/ folder.
unset AIOS_ROOT AIOS_VAULT
while IFS='|' read -r f expr; do
  [ -n "$f" ] || continue
  b=$(basename "$f"); L="$T/link2-${b%.py}"; mkdir -p "$L"; ln -sf "$ROOT/hooks/$f" "$L/$b"
  out=$(cd "$T" && python3 - "$L/$b" "$ROOT/hooks" "$expr" 2>&1 <<'PY2'
import importlib.util, os, sys
path, R, expr = sys.argv[1], os.path.realpath(sys.argv[2]), sys.argv[3]
spec = importlib.util.spec_from_file_location("m", path)
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
got = eval(expr, {"m": m, "os": os, "sys": sys, "R": R})
print(repr(got)); sys.exit(0 if got is True else 1)
PY2
); rc=$?
  if [ "$rc" = 0 ]; then ok "$f: $expr"; else no "$f: $expr -> $(printf '%s' "$out" | tail -1)"; fi
done <<'CASES'
context/provenance.py|sys.path[0] == os.path.join(R, "context")
install/install-settings.py|m.ROOT == os.path.dirname(R)
context/floor-at-start.py|m.ROOT == os.path.dirname(R) and os.path.isfile(m.FLOOR)
security/issue-scrub.py|m.HERE == os.path.join(R, "security")
security/transcript-secret-scan.py|os.path.isfile(m.SCANNER)
agents/team-plan.py|m.HERE == os.path.join(R, "agents")
agents/session-names.py|(m.origin_of("hello"), sys.path[0])[1] == os.path.join(R, "context")
media/motion-check.py|m.HERE == os.path.join(R, "media")
media/video-watch.py|m.HOOKS == os.path.join(R, "media")
media/transcribe.py|m.HOOKS_DIR == R
context/recall.py|hasattr(m.load_floor(), "split_entries")
context/context-rungs.py|hasattr(m._load_floor(), "split_entries")
context/context-load-audit.py|m.VAULT_ROOT == os.path.dirname(R)
pipeline/bus-dead-letters.py|m._pid_state(os.getpid()) == "still running"
vault/observed-staleness.py|m.DEFAULT_DIR == os.path.join(os.path.dirname(R), "vault", "00 - notes", "context", "observed")
CASES
# context-floor.py computes its root inside main(): run it through the link.
L="$T/link2-floor"; mkdir -p "$L"; ln -sf "$ROOT/hooks/context/context-floor.py" "$L/context-floor.py"
if python3 "$L/context-floor.py" --out "$T/floor.md" >/dev/null 2>"$T/floor.err" && grep -q "END OF FLOOR" "$T/floor.md"; then
  ok "context/context-floor.py run through a file symlink writes the framework's floor"
else no "context-floor.py through a link: $(tail -1 "$T/floor.err")"; fi

echo "── 3. a symlinked FOLDER keeps its spelling in what a hook prints ──"
# The other half of the rule: ~/aios is usually a symlink to the real clone, and paths a hook prints
# or writes (the floor's path, a hook command in settings.json) keep reading ~/aios/... . Plain
# realpath would print the clone's real folder instead.
ln -s "$ROOT" "$T/aios"
out=$(python3 "$T/aios/hooks/context/context-rungs.py" 2>&1)
TN=$(python3 -c 'import os,sys; print(os.path.abspath(sys.argv[1]))' "$T")   # $TMPDIR may end in /
case "$out" in *"Context ladder for $TN/aios/vault/00 - notes/context"*) ok "context-rungs.py through a symlinked folder prints the folder's own spelling" ;; *) no "spelling changed: $(printf '%s' "$out" | head -1)" ;; esac

echo "── 4. the lint refuses a hook that locates itself unresolved ──"
python3 "$ROOT/tests/lint-file-self-locate.py" >/dev/null && ok "hooks/ is clean" || no "the lint finds an unresolved self-location in hooks/: $(python3 "$ROOT/tests/lint-file-self-locate.py" | tail -1)"
LT="$T/lint"; mkdir -p "$LT/hooks/x" "$LT/hooks/custom"
printf 'import os\nHERE = os.path.dirname(os.path.abspath(__file__))\n' > "$LT/hooks/x/bad.py"
printf 'import os\nHERE = os.path.dirname(os.path.abspath(__file__))\n' > "$LT/hooks/custom/mine.py"
out=$(python3 "$ROOT/tests/lint-file-self-locate.py" "$LT"); rc=$?
[ "$rc" = 1 ] && case "$out" in *"hooks/x/bad.py:2"*) true ;; *) false ;; esac && ok "a planted abspath(__file__) is refused, with its file and line" || no "planted case not refused: $out"
case "$out" in *custom*) no "the lint reached hooks/custom/, the operator's own" ;; *) ok "hooks/custom/ is the operator's and never scanned" ;; esac
printf 'from pathlib import Path\nR = Path(__file__).parent\n' > "$LT/hooks/x/bad.py"
python3 "$ROOT/tests/lint-file-self-locate.py" "$LT" >/dev/null && no "Path(__file__).parent passed" || ok "Path(__file__).parent without .resolve() is refused"
printf 'import os\nA = os.path.realpath(__file__)\nB = os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__)\nfrom pathlib import Path\nC = Path(__file__).resolve().parent\n' > "$LT/hooks/x/bad.py"
python3 "$ROOT/tests/lint-file-self-locate.py" "$LT" >/dev/null && ok "control: the three accepted forms pass" || no "an accepted form was refused"

echo "── RESULT: $PASS passed, $FAIL failed  (${BASH_VERSION:+bash $BASH_VERSION}) ──"
[ "$FAIL" = 0 ]
