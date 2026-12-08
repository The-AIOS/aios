#!/usr/bin/env python3
"""A test's scratch folder is checked before anything is removed under it (#509).

`X=$(mktemp -d)` leaves X empty when mktemp fails (a sandbox that refuses $TMPDIR, a full
disk, a read-only temp folder), and every later `rm -rf "$X/..."` becomes `rm -rf "/..."`.
Under `set -e` the failed assignment aborts the script, so that form is safe. Anywhere else
the assignment needs its own guard:

    X=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }

Refused: an assignment of `$(mktemp -d ...)` (plain, or after local/export/readonly/declare)
with no `||` after it on the same statement, in a file where `set -e` is not on at that line.
`local`, `export`, `readonly` and `declare` always need the guard: they return 0 whatever the
substitution returned, so `set -e` never sees the failure.

Scans tests/**/*.sh, except this lint's own test, whose fixtures are the refused forms written as
strings. Usage: lint-mktemp-guard.py [root]   Exit 0 = clean, 1 = an unguarded site.
"""
import os
import re
import sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.realpath(__file__)), "..")
ASSIGN = re.compile(r"""(?:^|[;&|({\s])((?:local|export|readonly|declare)\s+(?:-\w+\s+)*)?[A-Za-z_][A-Za-z0-9_]*=["']?\$\(\s*mktemp\s+(?:-\w*d\w*|--directory)\b""")
SET = re.compile(r"""^\s*set\s+([-+][A-Za-z]+)(?:\s+[-+]?[A-Za-z]+)*""")


def statement(lines, i):
    """Line i plus any backslash continuations after it."""
    s = lines[i].rstrip("\n")
    while s.endswith("\\") and i + 1 < len(lines):
        i += 1
        s = s[:-1] + " " + lines[i].rstrip("\n")
    return s


def errexit_on(lines, upto):
    on = False
    for line in lines[:upto]:
        m = SET.match(line.split("#", 1)[0])
        if not m:
            continue
        for flag in re.findall(r"[-+][A-Za-z]+", m.group(0)):
            if "e" in flag[1:]:
                on = flag[0] == "-"
    return on


def unguarded(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = fh.readlines()
    out = []
    for i, line in enumerate(lines):
        code = line.split(" #", 1)[0]
        for m in ASSIGN.finditer(code):
            rest = statement(lines, i)[m.end():]
            if "||" in rest.split(";", 1)[0] or "||" in rest.split("\n", 1)[0].split(";")[0]:
                continue
            if "||" in rest and rest.index("||") < (rest.index(";") if ";" in rest else len(rest)):
                continue
            if not m.group(1) and errexit_on(lines, i):
                continue
            out.append((i + 1, line.strip()))
    return out


def main():
    hits = []
    base = os.path.join(ROOT, "tests")
    for d, dirs, files in os.walk(base):
        dirs[:] = [x for x in dirs if x not in ("node_modules", "__pycache__") and not x.startswith(".")]
        for f in sorted(files):
            if f.endswith(".sh") and f != "lint-mktemp-guard.test.sh":
                p = os.path.join(d, f)
                for n, text in unguarded(p):
                    hits.append("%s:%d: %s" % (os.path.relpath(p, ROOT), n, text))
    if hits:
        print("mktemp -d without a guard (#509): add  || { echo \"cannot create a temp folder\" >&2; exit 1; }")
        print("\n".join("  " + h for h in hits))
        return 1
    print("mktemp guard: every scratch folder in tests/ is checked")
    return 0


if __name__ == "__main__":
    sys.exit(main())
