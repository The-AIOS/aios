#!/usr/bin/env python3
"""redact-output.py — PostToolUse hook: a secret a tool returns is replaced before the session sees it (#356).

WHY. Anything a session reads goes to the model as input and into the session's transcript, which AIOS
asks Claude Code to keep for years: a token in a config file, a key in a `.env`, an OAuth file read by
accident. hooks/security/transcript-secret-scan.py finds such values after they were written. This
keeps them out in the first place, for the accidental case: when a tool's output holds a string shaped
like a secret, the session gets `[REDACTED: looks like a GitHub token]` in its place.

HOW. Claude Code lets a PostToolUse hook return `hookSpecificOutput.updatedToolOutput`, which replaces
the tool's output before the model sees it, for built-in tools (Read, Bash, Grep, ...) as well as
connectors. Measured on Claude Code 2.1.346 with Read and Bash: the model saw only the placeholder, and
the raw value was absent from the session's transcript file. Every string inside the output is
rewritten in place, so its shape (the keys Claude Code expects) is kept; nothing else changes. When
nothing matches, the hook prints nothing and the output passes through untouched.

ONE PATTERN LIST. The patterns are the PATTERNS array of hooks/git/secret-scan.sh, read through the
transcript scanner's own loader, so the commit scanner, the transcript scanner and this hook cannot
drift apart. A private key is redacted from its BEGIN line through its END line.

A HEURISTIC, NOT A BOUNDARY. It stops accidents: a value shaped like a known token. A secret in any
other shape passes, and so does one a tool splits or encodes. SECURITY.md says so.

THE PLACEHOLDER NEVER GOES BACK ONTO DISK (--guard, PreToolUse on Write|Edit|MultiEdit|NotebookEdit).
A session that read a `.env` saw `[REDACTED: looks like an AWS access key id]` where the key was. If it
then writes the whole file back, the placeholder replaces the real value on disk and the secret is
gone, with nothing said. So a write whose new content holds the placeholder is refused, with a reason
telling the session to change only the lines around the value. A refusal is the right default here:
the only way that text reaches new content is by copying what this hook put there.

RULES. Exit 0 always, whatever goes wrong: a broken redactor must never break a tool call. Never print,
log or store a matched value. AIOS_REDACT_OUTPUT=0 turns it off for a session.
"""
import importlib.util
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__))
END_KEY = re.compile(r"-----END [A-Z ]*PRIVATE KEY-----")


def patterns():
    spec = importlib.util.spec_from_file_location("aios_transcript_scan", os.path.join(HERE, "transcript-secret-scan.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return [(re.compile(p), placeholder(kind), "PRIVATE KEY" in p) for p, kind in mod.load_patterns()]


def placeholder(kind):
    """`[REDACTED: looks like a GitHub PAT]` from the pattern's comment, cut at its first parenthesis."""
    k = kind.split(" (")[0].strip() or "secret"
    k = re.sub(r"^(any|a|an)\s+", "", k)
    art = "an" if k[:1].lower() in "aeiou" else "a"
    return "[REDACTED: looks like %s %s]" % (art, k)


def redact_text(s, pats):
    """(new string, count). A private key goes from its BEGIN line to its END line (or the end of the text)."""
    n = 0
    for rx, ph, is_key in pats:
        if is_key:
            out, pos = [], 0
            for m in rx.finditer(s):
                if m.start() < pos:
                    continue
                end = END_KEY.search(s, m.end())
                stop = end.end() if end else len(s)
                out.append(s[pos:m.start()]); out.append(ph); pos = stop; n += 1
            if out:
                s = "".join(out) + s[pos:]
        else:
            s, k = rx.subn(ph, s)
            n += k
    return s, n


def redact(obj, pats):
    """The same structure with every string redacted; (new object, count). Keys are never changed."""
    if isinstance(obj, str):
        return redact_text(obj, pats)
    if isinstance(obj, list):
        total, out = 0, []
        for v in obj:
            nv, k = redact(v, pats); out.append(nv); total += k
        return out, total
    if isinstance(obj, dict):
        total, out = 0, {}
        for key, v in obj.items():
            nv, k = redact(v, pats); out[key] = nv; total += k
        return out, total
    return obj, 0


PLACEHOLDER = "[REDACTED: looks like"


def new_content(data):
    """Every piece of text a Write, Edit, MultiEdit or NotebookEdit would put on disk."""
    ti = data.get("tool_input") or {}
    parts = [ti.get(k) for k in ("content", "new_string", "new_source")]
    for e in ti.get("edits") or []:
        if isinstance(e, dict):
            parts.append(e.get("new_string"))
    return [p for p in parts if isinstance(p, str)]


def guard(data):
    if any(PLACEHOLDER in p for p in new_content(data)):
        sys.stdout.write(json.dumps({"hookSpecificOutput": {
            "hookEventName": "PreToolUse", "permissionDecision": "deny",
            "permissionDecisionReason": (
                "Refused: this write contains a redaction placeholder ('[REDACTED: looks like ...]'). The "
                "file's real value was hidden from you when you read it; writing the placeholder would "
                "replace that value on disk and lose it. Change only the lines you mean to change, with "
                "Edit, and leave the hidden value's line untouched.")}}))


def main():
    if os.environ.get("AIOS_REDACT_OUTPUT") == "0":
        return
    data = json.load(sys.stdin)
    if "--guard" in sys.argv:
        if isinstance(data, dict):
            guard(data)
        return
    if not isinstance(data, dict) or "tool_response" not in data:
        return
    new, count = redact(data["tool_response"], patterns())
    if count:
        sys.stdout.write(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse",
                                                            "updatedToolOutput": new}}, ensure_ascii=False))


if __name__ == "__main__":
    if sys.platform == "win32":
        try:
            sys.stdin.reconfigure(encoding="utf-8")
            sys.stdout.reconfigure(encoding="utf-8")
        except Exception:
            pass
    try:
        main()
    except Exception:
        pass   # never break a tool call, and never say what was being read
    sys.exit(0)
