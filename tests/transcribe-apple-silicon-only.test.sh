#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# transcribe.py and /aios:ingest know an Intel Mac is not an Apple Silicon Mac (#487)
#
# WHY THIS EXISTS
# transcribe.py runs mlx-whisper, which only runs on Apple Silicon. /aios:ingest routed
# long-form audio to it "On macOS", so an Intel Mac was sent there too, and the script
# answered with `pip install mlx-whisper` — an install that cannot succeed on that machine.
#
# WHAT IT HOLDS
#   * on macOS/x86_64 (and Linux, Windows) transcribe.py stops BEFORE its dependency
#     checks, saying mlx-whisper needs Apple Silicon, and never prints the pip hint
#   * on macOS/arm64 the dependency checks are unchanged: a missing mlx-whisper still
#     gets the pip hint
#   * ingest.md routes to transcribe.py on Apple Silicon by `uname -m`, not by OS, and
#     names the Intel Mac as a MarkItDown machine
#
# The machine is faked inside Python (sys.platform and platform.machine are patched after
# import), so the suite means the same thing on every CI runner, whatever its CPU.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }

PY=python3; command -v python3 >/dev/null 2>&1 || PY=python

# Run _check_deps() as if on <os> <machine>; ffmpeg is reported present so the only
# thing that can stop the run is the machine check or the missing mlx-whisper.
probe() {
  "$PY" - "$1" "$2" <<'PY' 2>&1
import importlib.util, sys, platform, shutil
os_name, machine = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("transcribe", "hooks/media/transcribe.py")
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.sys.platform = os_name
platform.machine = lambda: machine
m.shutil.which = lambda name: "/usr/bin/" + name
m.MLX_WHISPER_BIN = "/nonexistent/mlx_whisper"
try:
    m._check_deps()
    print("NO-EXIT")
except SystemExit as e:
    print("EXIT", e.code)
PY
}

out=$(probe darwin x86_64)
case "$out" in *"Apple Silicon"*) ok "Intel Mac: says mlx-whisper needs Apple Silicon" ;; *) no "Intel Mac: no Apple Silicon message" "$out" ;; esac
case "$out" in *"pip"*) no "Intel Mac: still prints the pip hint that cannot succeed" "$out" ;; *) ok "Intel Mac: no pip install hint" ;; esac
case "$out" in *"EXIT 1"*) ok "Intel Mac: exits non-zero" ;; *) no "Intel Mac: does not exit 1" "$out" ;; esac

out=$(probe linux x86_64)
case "$out" in *"Apple Silicon"*"EXIT 1"*) ok "Linux: same message, exits non-zero" ;; *) no "Linux: wrong outcome" "$out" ;; esac

out=$(probe win32 AMD64)
case "$out" in *"Apple Silicon"*"EXIT 1"*) ok "Windows: same message, exits non-zero" ;; *) no "Windows: wrong outcome" "$out" ;; esac

# Control: Apple Silicon keeps the old path, or the machine check is swallowing everything.
out=$(probe darwin arm64)
case "$out" in *"pip"*"install mlx-whisper"*"EXIT 1"*) ok "Apple Silicon: missing mlx-whisper still gets the pip hint" ;; *) no "Apple Silicon: the dependency path changed" "$out" ;; esac
case "$out" in *"runs only on Apple Silicon"*) no "Apple Silicon: told it is not Apple Silicon" "$out" ;; *) ok "Apple Silicon: not refused by the machine check" ;; esac

F=plugins/aios/commands/ingest.md
grep -F '**On macOS**, route *long-form*' "$F" >/dev/null && no "ingest.md still routes to transcribe.py on any Mac" || ok "ingest.md no longer routes by OS alone"
grep -F 'On an Apple Silicon Mac** (`uname -m` prints `arm64`)' "$F" >/dev/null && ok "ingest.md routes to transcribe.py on arm64 only" || no "ingest.md does not name the arm64 test"
grep -F '**Intel Mac (`uname -m` prints `x86_64`), Linux or Windows:** MarkItDown' "$F" >/dev/null && ok "ingest.md sends an Intel Mac to MarkItDown" || no "ingest.md says nothing about an Intel Mac"

S=skills/aios/watch-video/SKILL.md
grep -F 'On an Intel Mac, take the transcript from **MarkItDown**' "$S" >/dev/null && ok "watch-video tells an Intel Mac where the transcript comes from" || no "watch-video says nothing about an Intel Mac"

printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
