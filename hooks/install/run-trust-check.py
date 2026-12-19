#!/usr/bin/env python3
"""Say, once, when AIOS's private run folder is not yet trusted in Claude Code (#323).

Every spawn and resume hands its session one fresh private folder, ~/.aios/run/handoff-<hex>,
through --add-dir. That is the isolation: a worker sees only its own task. Since Claude Code
2.1.326 each new folder raised a trust prompt, so an unattended spawn waited on a question nobody
saw. Trusting the parent ~/.aios/run once stops it (verified: new handoff folders under a trusted
parent open without a prompt) and changes nothing about what a session can see.

READ-ONLY. It never writes ~/.claude.json: trusting is the operator's decision, made in Claude
Code's own dialog. Prints one short paragraph when the folder exists and neither it nor a folder
above it is trusted, and nothing otherwise. Always exits 0: this is advice, never a gate.

Usage: python3 hooks/install/run-trust-check.py      (AIOS_RUN_DIR overrides the folder, as the wrappers do)
"""
import json
import os
import sys

if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")


def run_dir() -> str:
    return os.environ.get("AIOS_RUN_DIR") or os.path.join(os.path.expanduser("~"), ".aios", "run")


def claude_json_path() -> str:
    # The rule lives in hooks/claude-identity/_fs.py: inside a relocated config dir first, else
    # beside home. realpath, not abspath: reached through a symlink, abspath points beside the link.
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "claude-identity"))
    from _fs import claude_json_path as rule
    return rule()


def _norm(p: str) -> str:
    p = os.path.normpath(p).replace("\\", "/").rstrip("/")
    return p.lower() if os.name == "nt" else p


def _up(path: str):
    """The folder and every folder above it, normalized, up to the filesystem root."""
    path = os.path.normpath(path)
    while True:
        yield _norm(path)
        parent = os.path.dirname(path)
        if parent == path:
            return
        path = parent


def how_to_trust(folder: str, windows: bool) -> str:
    """The command that opens Claude Code in the folder. On Windows, one form per shell (#620):
    `;` works only in PowerShell and `&&` only in Command Prompt (PowerShell 5.1 has no `&&`)."""
    if windows:
        return f'`cd "{folder}"; claude` in PowerShell, or `cd /d "{folder}" && claude` in Command Prompt'
    shown = folder.replace(os.path.expanduser("~"), "~", 1)
    return f"`cd {shown} && claude`"


def trusted(folder: str, claude_json: str) -> bool:
    try:
        with open(claude_json, encoding="utf-8") as fh:
            projects = json.load(fh).get("projects") or {}
    except (OSError, ValueError, AttributeError):
        return False
    if not isinstance(projects, dict):
        return False
    # Claude Code trusts a folder when it or any folder above it was accepted (#619): a trusted home
    # covers ~/.aios/run, even beside a run-folder entry that says false. Whole path parts only.
    want = set(_up(os.path.abspath(folder))) | set(_up(os.path.realpath(folder)))
    for key, entry in projects.items():
        if _norm(key) in want and isinstance(entry, dict) and entry.get("hasTrustDialogAccepted") is True:
            return True
    return False


def main() -> int:
    folder = run_dir()
    if not os.path.isdir(folder):
        return 0  # nothing has been spawned on this machine yet: nothing to ask about
    try:
        claude_json = claude_json_path()
    except Exception:
        return 0  # the shared rule could not be loaded: say nothing rather than guess (advice, never a gate)
    if trusted(folder, claude_json):
        return 0
    how = how_to_trust(folder, os.name == "nt")
    print(
        f"Claude Code asks you to trust each new session folder under {folder}, so a spawn or resume can "
        "stop on a question nobody sees. Trusting that folder once ends it: Claude stops asking about "
        "AIOS's own private folder, and each session still sees only its own handoff folder.\n"
        f"To trust it, run {how}, choose Yes, then type /exit."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
