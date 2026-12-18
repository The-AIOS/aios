#!/usr/bin/env python3
"""Every hook that is run by its name has its exec bit and a shebang (#362).

A file git or a command runs by name, never through an interpreter, does nothing without
its exec bit: hooks/git/* (git execs them) and every extensionless file under hooks/
(aios-commit, aios-snapshot, whoami, rc-reconnect... called as ~/aios/hooks/<path>). A
script added from Windows lands as 100644 (core.fileMode=false), and every Linux and macOS
clone then gets a hook that answers "Permission denied".

Deliberately NOT every shebang file: a library script run as `python3 hooks/x.py` stays
100644 on purpose (hooks/install/install-git-hooks.sh says why).

Reads the mode on disk, which a checkout and a `git archive` copy both carry. hooks/custom/
is the operator's and is skipped. Usage: lint-exec-bits.py [root]   Exit 0 = clean, 1 = not.
"""
import os
import stat
import sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.realpath(__file__)), "..")


def run_by_name(rel):
    parts = rel.split("/")
    if parts[1:2] == ["custom"]:
        return False
    name = parts[-1]
    if name.endswith(".md") or name.startswith("."):
        return False
    if parts[1:2] == ["git"] and len(parts) == 3:
        return True
    return "." not in name


def main():
    bad = []
    base = os.path.join(ROOT, "hooks")
    for d, dirs, files in os.walk(base):
        dirs[:] = sorted(x for x in dirs if x not in ("__pycache__", "node_modules") and not x.startswith("."))
        for f in sorted(files):
            p = os.path.join(d, f)
            rel = os.path.relpath(p, ROOT).replace(os.sep, "/")
            if not run_by_name(rel) or os.path.islink(p):
                continue
            why = []
            if not os.stat(p).st_mode & stat.S_IXUSR:
                why.append("no exec bit")
            with open(p, "rb") as fh:
                if fh.read(2) != b"#!":
                    why.append("no shebang")
            if why:
                bad.append("%s: %s" % (rel, ", ".join(why)))
    if bad:
        print("a hook run by its name cannot run (#362): git add --chmod=+x <file>, and start it with #!")
        print("\n".join("  " + b for b in bad))
        return 1
    print("exec bits: every hook run by its name is executable")
    return 0


if __name__ == "__main__":
    sys.exit(main())
