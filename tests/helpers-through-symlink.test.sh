#!/usr/bin/env bash
# The hooks/claude-identity/ helpers find their siblings (_fs.py, _watch.py, _resume.py, hooks/pipeline/)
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
T=$(mktemp -d "${TMPDIR:-/tmp}/hlink.XXXXXX"); trap 'rm -rf "$T"' EXIT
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

echo "── RESULT: $PASS passed, $FAIL failed  (${BASH_VERSION:+bash $BASH_VERSION}) ──"
[ "$FAIL" = 0 ]
