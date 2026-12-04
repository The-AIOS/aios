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
                         (default 10) pass. Always exits 0. Used by aios-note-append.

Lease contract 1, as the App writes it:
  file     <id>.json, written atomically (<id>.json.<pid>.tmp, then renamed)
  content  {"contract": 1, "path": "<real path>", "pid": <App pid>, "until": <epoch ms>}
  id       first 16 hex characters of SHA-256 over the UTF-8 real path, lowercased first on
           macOS and Windows (their file systems ignore case)
A lease is live when contract is 1, until is in the future, and (off Windows) the pid is running.
On Windows the pid is not checked: os.kill(pid, 0) sends CTRL_C_EVENT there, so `until` decides.

Cost: the hook runs before every Edit and Write, so it reads one file, <id>.json, never the folder.
"""
import hashlib
import json
import os
import sys
import time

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
DEFAULT_MAX_SECONDS = 10.0


def lease_dir():
    return os.environ.get("AIOS_EDITING_DIR") or os.path.join(os.path.expanduser("~"), ".aios", "editing")


def lease_id(real_path, platform=sys.platform):
    if platform.startswith("darwin") or platform.startswith("win"):
        real_path = real_path.lower()
    return hashlib.sha256(real_path.encode("utf-8")).hexdigest()[:16]


def _pid_running(pid):
    if sys.platform.startswith("win"):
        return True  # never signal a pid on Windows; `until` alone decides
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True  # it exists, owned by someone else
    return True


def live_lease(path, now_ms=None):
    """The lease on `path` if one is live, else None. Never raises on a missing or bad file."""
    try:
        real = os.path.realpath(path)
        with open(os.path.join(lease_dir(), lease_id(real) + ".json"), encoding="utf-8") as fh:
            lease = json.load(fh)
        if not isinstance(lease, dict) or lease.get("contract") != CONTRACT:
            return None
        now = int(time.time() * 1000) if now_ms is None else now_ms
        until, pid = lease.get("until"), lease.get("pid")
        if isinstance(until, bool) or not isinstance(until, (int, float)) or until <= now:
            return None
        if isinstance(pid, bool) or not isinstance(pid, int) or not _pid_running(pid):
            return None
        return lease
    except (OSError, ValueError):
        return None


def run_hook():
    try:
        data = json.load(sys.stdin)
        if not isinstance(data, dict) or data.get("tool_name") not in GUARDED_TOOLS:
            return 0
        path = (data.get("tool_input") or {}).get("file_path")
        if not path or not isinstance(path, str):
            return 0
        cwd = data.get("cwd")
        if not os.path.isabs(path) and isinstance(cwd, str) and cwd:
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
                sys.stderr.write("aios-note-append: the operator was still typing in this note after %g s; writing anyway\n" % max_seconds)
                break
            time.sleep(POLL_SECONDS)
    except Exception:
        pass
    return 0


def main(argv):
    if argv[:1] == ["--hook"]:
        return run_hook()
    if argv[:1] == ["--wait"] and len(argv) >= 2:
        max_seconds = DEFAULT_MAX_SECONDS
        if len(argv) >= 4 and argv[2] == "--max":
            try:
                max_seconds = float(argv[3])
            except ValueError:
                pass
        return run_wait(argv[1], max_seconds)
    sys.stderr.write("usage: editing-lease.py --hook | --wait <path> [--max <seconds>]\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
