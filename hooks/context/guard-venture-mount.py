#!/usr/bin/env python3
"""guard-venture-mount.py — PreToolUse hook: block direct edits to company-context MOUNTS.

Files under `vault/00 - notes/context/ventures/{v}/` are MOUNTS of a canonical
company-context repo (synced via `/aios:company --sync`). Editing the mount directly is
silently reverted on the next sync AND never reaches the source of truth other operators
pull from. This hook fires on Edit/Write/MultiEdit/NotebookEdit and BLOCKS when the target
path is a mount — detected by a `.{v}-sync` marker in the venture folder — pointing at the
source repo instead.

Contract (Claude Code PreToolUse):
  stdin  = JSON {tool_name, tool_input:{file_path|notebook_path}, ...}
  exit 0 = allow (silent)
  exit 2 = BLOCK; stderr is fed back to Claude as the reason

Design guarantees (why this is safe to ship to operators):
  - FAIL-OPEN: any parse/logic error -> exit 0. A broken guardrail must never brick editing.
  - DETERMINISTIC: editing a mount is ALWAYS wrong, so false-positives are ~nil.
  - The legit sync path (rsync via Bash) is not an Edit/Write tool, so it never triggers.
  - ESCAPE HATCH: set AIOS_ALLOW_MOUNT_EDIT=1 to intentionally allow a mount edit.
"""
import json, os, sys, glob

# Text read from files (vault headings, request payloads, names) carries "→", "—" and
# accents. On a Windows console stdout/stderr default to cp1252, so print() raises
# UnicodeEncodeError on the first one and the tool emits nothing. Force UTF-8 on both.
for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        try:
            _stream.reconfigure(encoding="utf-8", errors="replace")
        except (ValueError, OSError):
            pass  # a wrapped or redirected stream that cannot be reconfigured

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__)))
from _same_path import same_name  # noqa: E402

GUARDED_TOOLS = {"Edit", "Write", "MultiEdit", "NotebookEdit"}


def venture_folder(path):
    """The outermost `context/ventures/{v}` that holds `path`, or None."""
    here, found = path, None
    while True:
        ventures = os.path.dirname(here)
        context, name = os.path.split(ventures)
        if not name:
            return found
        if same_name(name, "ventures", context) and same_name(os.path.basename(context), "context", os.path.dirname(context)):
            found = here
        here = ventures


def marker_of(venture_dir):
    """The `.{venture}-sync` file (or any `.*-sync`) that says this folder is a mount, or None."""
    own = os.path.join(venture_dir, ".{}-sync".format(os.path.basename(venture_dir)))
    if os.path.isfile(own):
        return own
    return next(iter(glob.glob(os.path.join(glob.escape(venture_dir), ".*-sync"))), None)


def allow():
    sys.exit(0)


def main():
    # Explicit, documented override for the rare intentional case.
    if os.environ.get("AIOS_ALLOW_MOUNT_EDIT"):
        allow()
    try:
        data = json.load(sys.stdin)
    except Exception:
        allow()  # fail-open on any malformed input
    if not isinstance(data, dict) or data.get("tool_name") not in GUARDED_TOOLS:
        allow()
    ti = data.get("tool_input") or {}
    path = ti.get("file_path") or ti.get("notebook_path")
    if not path:
        allow()

    given = os.path.abspath(os.path.expanduser(path))
    marker = venture = None
    for p in (given, os.path.realpath(given)):
        venture_dir = venture_folder(p)
        marker = venture_dir and marker_of(venture_dir)
        if marker:
            venture = os.path.basename(venture_dir)
            break
    if not marker:
        allow()  # not under any ventures/ mount tree (incl. the source repo itself), or vault-native

    repo = "(see marker file)"
    try:
        with open(marker, encoding="utf-8") as fh:
            for ln in fh:
                if ln.strip().startswith("repo="):
                    repo = ln.strip().split("=", 1)[1]
                    break
    except Exception:
        pass

    msg = (
        "⛔ BLOCKED: {fn} is a company-context MOUNT of {repo} (marker: {mk}).\n"
        "Editing the vault mount is silently reverted on the next `/aios:company --sync` and "
        "never reaches the source of truth other operators pull from.\n"
        "→ Edit the file in the {v}-context SOURCE repo, commit + push there, then "
        "`/aios:company --sync {v}` to land it in the vault. Infra files must NOT link to "
        "personal-vault notes.\n"
        "To override intentionally: set AIOS_ALLOW_MOUNT_EDIT=1."
    ).format(fn=os.path.basename(path), repo=repo, mk=os.path.basename(marker), v=venture)

    sys.stderr.write(msg + "\n")
    sys.exit(2)


if __name__ == "__main__":
    main()
