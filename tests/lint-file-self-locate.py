#!/usr/bin/env python3
"""A hook finds its own location so that a FILE symlink resolves (#446, #464).

A hook that locates a sibling module, a sibling script or the framework root from
`os.path.abspath(__file__)` looks beside the link when it is loaded through a file
symlink: the import fails, or the root is the link's folder. Two releases fixed this
by hand in 36 places, which is the shape of a rule nothing checks.

Accepted, per line that names `__file__`'s location:
  os.path.realpath(__file__)                                         (#446's helpers)
  os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__)
                       (the rest: a symlinked FOLDER such as ~/aios keeps its spelling in
                        what the hook prints or writes, and only a symlinked file resolves)
  Path(__file__).resolve()
Refused: `abspath(__file__)` on a line without `islink(__file__)`, and `Path(__file__)`
used through `.parent` or `.absolute()` without `.resolve()`.

Scans hooks/**/*.py, never hooks/custom/ (the operator's own) or a .venv.
Usage: lint-file-self-locate.py [root]     Exit 0 = clean, 1 = a hook locates itself unresolved.
"""
import os
import re
import sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.realpath(__file__)), "..")
ABS = re.compile(r"abspath\(\s*__file__\s*\)")
LINK = re.compile(r"islink\(\s*__file__\s*\)")
PATH_UNRESOLVED = re.compile(r"Path\(\s*__file__\s*\)\s*\.\s*(parent|parents|absolute)\b")
SKIP = {"custom", ".venv", "node_modules", "__pycache__"}

hits = []
for d, dirs, files in os.walk(os.path.join(ROOT, "hooks")):
    dirs[:] = [x for x in dirs if x not in SKIP]
    for f in files:
        if not f.endswith(".py"):
            continue
        p = os.path.join(d, f)
        with open(p, encoding="utf-8", errors="replace") as fh:
            for n, line in enumerate(fh, 1):
                code = line.split("#", 1)[0]
                if (ABS.search(code) and not LINK.search(code)) or PATH_UNRESOLVED.search(code):
                    hits.append("%s:%d: %s" % (os.path.relpath(p, ROOT), n, line.strip()[:110]))

if hits:
    print("A hook locates itself without resolving a file symlink (#464). Use")
    print("  os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__)")
    print("or os.path.realpath(__file__) / Path(__file__).resolve():")
    for h in hits:
        print("  " + h)
    sys.exit(1)
print("ok: every hook resolves its own location through a file symlink")
