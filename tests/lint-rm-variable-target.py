#!/usr/bin/env python3
"""An `rm` in a command spec never starts its target with a bare variable (#602).

A command spec is run by a Claude Code session, and Claude Code refuses an `rm` whose target
starts with a variable expansion: if the variable were empty, `rm -f "$V/$f"` would become
`rm -f "/..."`. The refusal needs a person's approval and cannot be allowed in settings, so an
unattended run stops there and the step silently does not happen. `${V:?}` makes the shell stop
with an error instead of running `rm` on an empty value, and Claude Code accepts it:

    rm -f "${V:?}/${f:?}"

Refused: in plugins/aios/commands/*.md (code blocks and inline code alike), an `rm` target that
starts with `$NAME` or `${NAME}` and is not `${NAME:?...}`. `$HOME` is exempt: it is always set,
and Claude Code accepts it.

Usage: lint-rm-variable-target.py [root]   Exit 0 = clean, 1 = an unguarded target.
"""
import os
import re
import shlex
import sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.realpath(__file__)), "..")
RM = re.compile(r"(?:^|[\s;&|(`{])rm((?:\s+-{1,2}[A-Za-z-]+)*)\s+(.*)")
VAR = re.compile(r"^\$(?:\{(?P<b>[A-Za-z_][A-Za-z0-9_]*)(?P<op>[^}]*)\}|(?P<n>[A-Za-z_][A-Za-z0-9_]*))")
EXEMPT = {"HOME"}


def targets(rest):
    """The words after `rm [flags]`, up to the end of that command."""
    try:
        lex = shlex.shlex(rest, posix=True, punctuation_chars=";&|()`")
        lex.whitespace_split = True
        lex.commenters = "#"
        words = []
        for w in lex:
            if w and all(c in ";&|()`" for c in w):
                break
            words.append(w)
        return words
    except ValueError:  # an unbalanced quote: fall back to a plain split
        out = []
        for w in rest.split():
            if w.startswith("#") or w in ("&&", "||", ";", "|"):
                break
            out.append(w.strip("\"'`;)"))
        return out


def unguarded_targets(line):
    bad = []
    for m in RM.finditer(line):
        for t in targets(m.group(2)):
            v = VAR.match(t)
            if not v:
                continue
            name = v.group("b") or v.group("n")
            if name in EXEMPT:
                continue
            if v.group("b") and v.group("op").startswith(":?"):
                continue
            bad.append(t)
    return bad


def main():
    hits = []
    base = os.path.join(ROOT, "plugins", "aios", "commands")
    for f in sorted(os.listdir(base)):
        if not f.endswith(".md"):
            continue
        p = os.path.join(base, f)
        with open(p, encoding="utf-8", errors="replace") as fh:
            for i, line in enumerate(fh, 1):
                for t in unguarded_targets(line):
                    hits.append("%s:%d: rm target %s" % (os.path.relpath(p, ROOT), i, t))
    if hits:
        print("an rm target starts with a bare variable (#602): write ${NAME:?} so an empty value stops the shell")
        print("\n".join("  " + h for h in hits))
        return 1
    print("rm targets: every variable-led target in the command specs is guarded")
    return 0


if __name__ == "__main__":
    sys.exit(main())
