#!/usr/bin/env python3
"""editing-lease.py — agents wait while the operator types in a note.

The AIOS App holds an "editing lease" on a note while the operator has unsaved changes in it: a
small JSON file in ~/.aios/editing/ (or $AIOS_EDITING_DIR), one per note. This reads it, and
gives agents two ways to honour it.

  --hook                 PreToolUse hook. For Edit, MultiEdit and Write on a note with a live
                         lease, exits 2 with a one-line reason on stderr (Claude Code feeds it
                         back so the agent waits and retries). Everything else exits 0, and so
                         does any error: a broken guardrail must never brick editing.
  --wait <path> [--max N]
                         Poll every 200 ms until the note has no live lease, or N seconds
                         (default and ceiling 10) pass. Always exits 0. Used by aios-note-append.

Lease contract 1, as the App writes it:
  file     <id>.json, written atomically (<id>.json.<pid>.tmp, then renamed)
  content  {"contract": 1, "path": "<real path>", "pid": <App pid>, "until": <epoch ms>}
  id       first 16 hex characters of SHA-256 over the UTF-8 real path; on macOS and Windows the
           path is first normalised to NFC and lowercased (their file systems ignore case and
           may hand back either Unicode form)
A lease is live when contract is the integer 1, pid is a positive integer, until is in the future
but no more than a minute ahead (a far-future value is ignored), and (off Windows) the pid is running.
On Windows the pid is not checked, so `until` decides. Elsewhere it is checked through pid_alive in
hooks/claude-identity/_fs.py (never a signal-0 probe, #303); if that helper cannot be imported the pid
is taken as running and the hook fails open.

"Windows" here means a native Windows Python (sys.platform "win32"). An msys or cygwin Python
(sys.platform "msys" or "cygwin", e.g. Git Bash's python3 first on PATH) is not treated as Windows:
it neither lowercases the path nor resolves Windows real paths, so its ids need not match the App's,
and it checks the pid with os.kill. Run the hook with a native Windows Python.

Cost: the hook runs before every Edit and Write, so it reads one file, <id>.json, never the folder.
"""
import hashlib
import json
import math
import os
import sys
import time
import unicodedata

for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        try:
            _stream.reconfigure(encoding="utf-8", errors="replace")
        except (ValueError, OSError):
            pass

CONTRACT = 1
GUARDED_TOOLS = {"Edit", "MultiEdit", "Write"}
MESSAGE = "The operator is typing in this note. Wait a few seconds, read it again, then retry."
POLL_SECONDS = 0.2
MAX_WAIT_SECONDS = 10.0  # also the default; --max is clamped to 0..this
MAX_LEASE_AHEAD_MS = 60000  # the App writes now + 3000; anything further out is not a real lease


def lease_dir():
    return os.environ.get("AIOS_EDITING_DIR") or os.path.join(os.path.expanduser("~"), ".aios", "editing")


def lease_id(real_path, platform=sys.platform):
    if platform.startswith("darwin") or platform.startswith("win"):
        real_path = unicodedata.normalize("NFC", real_path).lower()
    return hashlib.sha256(real_path.encode("utf-8")).hexdigest()[:16]


def _pid_running(pid):
    if sys.platform.startswith("win"):
        return True  # the App and the RFC define it so: `until` alone decides on Windows
    try:
        # The one liveness check the framework allows (#303), found relative to this script.
        ident = os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "claude-identity")
        if ident not in sys.path:
            sys.path.insert(0, ident)
        from _fs import pid_alive
    except Exception:
        return True  # fail open: a missing or broken helper must not turn into a blocked write
    try:
        return bool(pid_alive(pid))
    except (OverflowError, ValueError):
        return False  # a pid beyond the platform's range is not a running process
    except Exception:
        return True


def live_lease(path, now_ms=None):
    """The lease on `path` if one is live, else None. Never raises on a missing or bad file."""
    try:
        real = os.path.realpath(path)
        with open(os.path.join(lease_dir(), lease_id(real) + ".json"), encoding="utf-8") as fh:
            lease = json.load(fh)
        if not isinstance(lease, dict):
            return None
        contract, until, pid = lease.get("contract"), lease.get("until"), lease.get("pid")
        if type(contract) is not int or contract != CONTRACT:
            return None
        now = int(time.time() * 1000) if now_ms is None else now_ms
        if type(until) not in (int, float) or not math.isfinite(until) or not now < until <= now + MAX_LEASE_AHEAD_MS:
            return None
        if type(pid) is not int or pid <= 0 or not _pid_running(pid):
            return None
        return lease
    except (OSError, ValueError, OverflowError):
        return None


def run_hook():
    try:
        data = json.load(sys.stdin.buffer)
        if not isinstance(data, dict) or data.get("tool_name") not in GUARDED_TOOLS:
            return 0
        path = (data.get("tool_input") or {}).get("file_path")
        if not path or not isinstance(path, str):
            return 0
        cwd = data.get("cwd")
        if not os.path.isabs(path):
            if not (isinstance(cwd, str) and cwd):
                return 0  # a relative path with no cwd cannot be resolved reliably
            path = os.path.join(cwd, path)
        if not os.path.exists(path):
            return 0  # a file being created has no lease
        if live_lease(path):
            sys.stderr.write(MESSAGE + "\n")
            return 2
    except Exception:
        pass  # fail-open
    return 0


def run_wait(path, max_seconds):
    try:
        deadline = time.monotonic() + max_seconds
        while live_lease(path):
            if time.monotonic() >= deadline:
                sys.stderr.write("editing-lease: the operator was still typing in this note after %g s; giving up the wait\n" % max_seconds)
                break
            time.sleep(POLL_SECONDS)
    except Exception:
        pass
    return 0


def main(argv):
    if argv[:1] == ["--hook"]:
        return run_hook()
    if argv[:1] == ["--wait"] and len(argv) >= 2:
        max_seconds = MAX_WAIT_SECONDS
        if len(argv) >= 4 and argv[2] == "--max":
            try:
                value = float(argv[3])
                if math.isfinite(value):
                    max_seconds = min(max(value, 0.0), MAX_WAIT_SECONDS)
            except ValueError:
                pass  # unparsable: the default
        return run_wait(argv[1], max_seconds)
    sys.stderr.write("usage: editing-lease.py --hook | --wait <path> [--max <seconds>]\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
