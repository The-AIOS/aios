#!/usr/bin/env python3
"""bus_log.py — remember every prompt the spawn inbox is asked to type into a session.

WHY. The AIOS App and Glass deliver a `send` / `spawn` / `resume` request by TYPING its text into
the target session's terminal. The transcript then records that text exactly like the operator
typing: origin.kind "human", promptSource "typed", so a routine's prompt would read as the
operator's own words. The transcript record cannot tell the two apart; this log can.

Every request text is fingerprinted into ~/.aios/bus-sent.jsonl ($AIOS_BUS_LOG overrides) when
it is written, and provenance.py (Hook D) labels a prompt whose fingerprint is in the log as
delivered, not typed (is_bus_prompt). That is this log's one reader: the outward-action gate it
was first written for was replaced by provenance.py (#192).
Two capture points, so no writer is missed:
  --hook   PreToolUse on Write|Edit: a Claude session writing ~/.aios/spawn-inbox/*.json.
           Synchronous, so the text is logged before the file exists and pickup cannot beat it.
  --sweep  a watcher on the inbox directory (macOS: a launchd WatchPaths job) for scripts that
           write request files directly. Reads *.json and *.json.holding.
It never blocks anything: exit 0 always. Stdlib only.
"""
import hashlib
import json
import os
import re
import sys
import time

for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        try:
            _stream.reconfigure(encoding="utf-8", errors="replace")
        except (ValueError, OSError):
            pass

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__)))
from _same_path import inside  # noqa: E402

LOG = os.environ.get("AIOS_BUS_LOG") or os.path.expanduser("~/.aios/bus-sent.jsonl")
INBOX = os.path.expanduser("~/.aios/spawn-inbox")
KEEP_SECONDS = 14 * 86400


# Claude Code hands a long typed prompt to UserPromptSubmit wrapped as one pasted block:
#   \n\n<pasted_content id="df89">\n{text}\n</pasted_content id="df89">\n
# The surface typed {text}, and that is what was fingerprinted, so a long delivery lost its label.
# Only a prompt that is one such block and nothing else is unwrapped: words the operator typed
# around a pasted text make the prompt theirs.
PASTE = re.compile(r'\s*<pasted_content(?:\s+id="[^"]*")?>(.*?)</pasted_content(?:\s+id="[^"]*")?>\s*', re.S)


def unwrap(text):
    """The text inside Claude Code's paste wrapper when the prompt is exactly one pasted block, else text."""
    m = PASTE.fullmatch(text or "")
    return m.group(1) if m else text


def norm(text):
    return re.sub(r"\s+", " ", (text or "")).strip().lower()


def fp(text):
    return hashlib.sha256(norm(text)[:2000].encode()).hexdigest()[:24]


def texts_of(req):
    return [v for k in ("prompt", "task") for v in [req.get(k)] if isinstance(v, str) and v.strip()]


def _entries():
    try:
        with open(LOG, encoding="utf-8") as f:
            for line in f:
                try:
                    yield json.loads(line)
                except ValueError:
                    continue
    except OSError:
        return


def record(req, via):
    # Dedupe only against entries still inside the window is_bus_prompt() trusts. Skipping a
    # fingerprint logged at ANY age meant a text re-sent after KEEP_SECONDS was never written again,
    # so the reader -- which ignores anything older -- left the re-sent text unlabelled.
    cutoff = time.time() - KEEP_SECONDS
    have = {e.get("fp") for e in _entries() if e.get("at", 0) >= cutoff}
    os.makedirs(os.path.dirname(LOG) or ".", exist_ok=True)
    with open(LOG, "a", encoding="utf-8") as f:
        for t in texts_of(req):
            h = fp(t)
            if h in have:
                continue
            f.write(json.dumps({"at": int(time.time()), "fp": h, "to": req.get("name"),
                                "action": req.get("action", "spawn"), "via": via,
                                "head": norm(t)[:80]}) + "\n")
            have.add(h)


def in_inbox(path, inbox=None, pathmod=os.path):
    """normcase+normpath both sides: on Windows expanduser gives C:\\Users\\x/.aios/spawn-inbox
    (mixed separators), so a plain startswith never matched and NOTHING was fingerprinted there.
    Then the folders themselves are compared (_same_path)."""
    box = pathmod.normcase(pathmod.normpath(inbox or INBOX))
    if pathmod.normcase(pathmod.normpath(path)).startswith(box + pathmod.sep):
        return True
    return pathmod is os.path and inside(path, inbox or INBOX)


def is_bus_prompt(text):
    """True when this exact text (whitespace and case aside) went through the inbox in 14 days,
    as typed or as Claude Code delivers a long one: wrapped as one pasted block (unwrap)."""
    if not text:
        return False
    hs, cutoff = {fp(text), fp(unwrap(text))}, time.time() - KEEP_SECONDS
    return any(e.get("fp") in hs and e.get("at", 0) >= cutoff for e in _entries())


def main():
    try:
        if "--hook" in sys.argv:
            data = json.load(sys.stdin)
            ti = data.get("tool_input") or {}
            path = os.path.expanduser(ti.get("file_path", ""))
            if in_inbox(path) and path.endswith(".json"):
                body = ti.get("content") or ti.get("new_string") or ""
                try:
                    record(json.loads(body), "session-write")
                except ValueError:
                    record({"prompt": body}, "session-write-raw")
        elif "--sweep" in sys.argv:
            for n in os.listdir(INBOX):
                if n.endswith(".json") or n.endswith(".json.holding"):
                    try:
                        with open(os.path.join(INBOX, n), encoding="utf-8") as f:
                            record(json.load(f), "inbox-watch")
                    except (OSError, ValueError):
                        pass
    except Exception:
        pass  # never block a write, never fail a watcher
    sys.exit(0)


if __name__ == "__main__":
    main()
