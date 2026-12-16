#!/usr/bin/env python3
"""Fail if a file a session loads names an App or Glass version (#579).

A capability is named by the inbox contract that brings it ("contract 5 adds `open`"), never by
the App or Glass version that shipped it. A session can read the contract its surface stamps
(`aios-spawn-inbox: contract N` in ~/.aios/spawn-inbox/README.md); it cannot read which App
version is running. And a minimum version stops being worth stating once every surface the
release pairs with has passed it, so each one left in an always-loaded file is history that
grows with every release. App and Glass versions belong in the CHANGELOG (its `pairs:` line and
its text) and in each surface's release notes, which this lint does not read.

Scope: CLAUDE.md, skills/ and plugins/aios/commands/ (CONTRIBUTING.md § Commit & CHANGELOG).

    python3 tests/lint-surface-versions.py              # the repo
    python3 tests/lint-surface-versions.py --self-test  # the pattern against known cases
"""
import os
import re
import sys

if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCOPE = ["CLAUDE.md", "skills", os.path.join("plugins", "aios", "commands")]
# A surface's name, then within a few characters (spaces, "is", "older than", "≥", a parenthesis)
# a dotted version. Never across a sentence end or a table cell.
PATTERN = re.compile(r"\b(?:App|Glass|aios-app|aios-glass)\b[^.\n|]{0,24}?\bv?\d+\.\d+(?:\.\d+)?\+?")
# (path relative to the repo, text that must be on the line, reason). Keep it short: each entry is
# a place where a version is the subject, never a place that names one for a capability.
ALLOW = [
    (os.path.join("plugins", "aios", "commands", "update.md"), "`pairs: aios-app ≥",
     "Step 6.88 shows the CHANGELOG's pairs: line, the one place versions belong"),
]


def scan():
    hits = []
    for top in SCOPE:
        base = os.path.join(ROOT, top)
        paths = [base] if os.path.isfile(base) else [
            os.path.join(d, f) for d, _, fs in os.walk(base) for f in fs]
        for path in sorted(paths):
            rel = os.path.relpath(path, ROOT)
            try:
                with open(path, encoding="utf-8") as fh:
                    lines = fh.read().split("\n")
            except (UnicodeDecodeError, OSError):
                continue                      # not text
            for n, line in enumerate(lines, 1):
                for m in PATTERN.finditer(line):
                    if any(rel == p and t in line for p, t, _ in ALLOW):
                        continue
                    hits.append((rel, n, m.group(0)))
    return hits


def self_test():
    bad = ["(a tab group, App 0.15+)", "AIOS App 0.15.0 / Glass 0.5.16", "the App is 0.15.0 or later",
           "App older than 0.15.1", "(App 0.20.0 · Glass 0.6.0, #266)", "aios-glass ≥ 0.6.0", "App v0.20"]
    good = ["a surface stamped contract 5", "createMcpExpressApp()", "Opus 4.7", "the App. 0.5 seconds",
            "App | 0.15", "an App update", "Glass 2 panes"]
    fails = [s for s in bad if not PATTERN.search(s)] + [s for s in good if PATTERN.search(s)]
    for s in fails:
        print("  FAIL self-test:", s)
    print("self-test: %d cases, %d failed" % (len(bad) + len(good), len(fails)))
    return 1 if fails else 0


if __name__ == "__main__":
    if "--self-test" in sys.argv:
        sys.exit(self_test())
    found = scan()
    for rel, n, text in found:
        print("%s:%d: names a surface version (%s): name the inbox contract, or drop it" % (rel, n, text))
    print("lint-surface-versions: %d hit(s) in %s" % (len(found), ", ".join(SCOPE)))
    sys.exit(1 if found else 0)
