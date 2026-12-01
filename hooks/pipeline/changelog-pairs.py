#!/usr/bin/env python3
"""changelog-pairs.py: which AIOS App and Glass versions a framework release pairs with (#438).

Each CHANGELOG entry may carry one machine-readable line, directly under its `hash:` line:

    `pairs: aios-app ≥ 0.18.1 · aios-glass ≥ 0.5.19`

The grammar is shared with the App (The-AIOS/aios-app#259) and pinned by one fixture both repos test
against: tests/fixtures/changelog-pairs.cases.json. It is strict on purpose. A line that does not match
EXACTLY is read as absent and logged, never as a guessed pairing:
  - the whole line in backticks, starting `pairs: `;
  - items joined by ` · ` (one space, a middle dot, one space);
  - each item `<surface> ≥ <x.y.z>`: a surface name (lowercase letters, digits, hyphens), one space,
    the sign ≥ (U+2265; never >=), one space, a release version in digits (no pre-release);
  - a surface named twice, or two `pairs:` lines in one entry, make the line invalid;
  - a surface this reader does not know is ignored, so the grammar can grow.
Resolution: the requirement for a framework entry is the nearest valid `pairs:` line in that entry or
an older one (an entry without the line carries the last one forward). An [Unreleased] section is
ignored.

    changelog-pairs.py line '<text>'              the parse of one line, as JSON, or `invalid: <why>`
    changelog-pairs.py resolve [--changelog F] [--entry YYYY-MM-DD]
                                                  the requirement at that entry (default: the newest)
    changelog-pairs.py check [--changelog F] [--surfaces D]
                                                  one line per paired surface against what is running
Exit 0 always (a pairing that cannot be read is absent, and absence is not an error).
"""
import argparse
import json
import os
import re
import sys

if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

KNOWN = ("aios-app", "aios-glass")
# Digits are ASCII [0-9], never \d: Python's \d also matches ١ or ０, which the App's JavaScript reader
# rejects, and one grammar must read the same in both (#467 review).
ITEM = re.compile(r"^([a-z0-9]+(?:-[a-z0-9]+)*) ≥ ([0-9]+\.[0-9]+\.[0-9]+)$")
LINE = re.compile(r"^`pairs: (.+)`$")
HEADING = re.compile(r"^## (?:\[?Unreleased\]?|([0-9]{4}-[0-9]{2}-[0-9]{2})\b.*)$", re.I)


def parse_line(text):
    """(dict of surface -> version, None) for a valid line, or (None, reason)."""
    m = LINE.match(text.rstrip("\n"))
    if not m:
        return None, "not a `pairs: …` line in backticks"
    body = m.group(1)
    if ">=" in body:
        return None, "uses '>=' where the grammar says '≥'"
    items = body.split(" · ")
    out = {}
    for it in items:
        im = ITEM.match(it)
        if not im:
            return None, "item %r is not '<surface> ≥ <x.y.z>' with single spaces and a release version" % it
        if im.group(1) in out:
            return None, "surface %s is named twice" % im.group(1)
        out[im.group(1)] = im.group(2)
    return out, None


def entries(text):
    """[(date or None for Unreleased, [lines])] newest first, as the file lists them."""
    out, cur = [], None
    for line in text.splitlines():
        h = HEADING.match(line)
        if h:
            cur = (h.group(1), [])
            out.append(cur)
        elif line.startswith("## "):
            cur = None
        elif cur is not None:
            cur[1].append(line)
    return out


def entry_pairs(lines, log):
    found = [l for l in lines if l.startswith("`pairs:")]
    if not found:
        return None
    if len(found) > 1:
        log("two `pairs:` lines in one entry: read as absent")
        return None
    p, why = parse_line(found[0])
    if p is None:
        log("invalid `pairs:` line, read as absent: %s" % why)
        return None
    return {k: v for k, v in p.items() if k in KNOWN}


def resolve(text, entry=None, log=lambda m: print("changelog-pairs: " + m, file=sys.stderr)):
    started = entry is None
    for date, lines in entries(text):
        if date is None:          # [Unreleased] is ignored
            continue
        if not started:
            if date != entry:
                continue
            started = True
        p = entry_pairs(lines, log)
        if p is not None:
            return p
    return {}


def vtuple(v):
    """A surface's own version, ordered as semver orders it: a pre-release (0.18.2-beta.1) sorts below
    its release (0.18.2), so a beta never reads as satisfying the release it precedes."""
    m = re.match(r"^([0-9]+)\.([0-9]+)\.([0-9]+)(-.+)?$", v or "")
    if not m:
        return None
    return (int(m.group(1)), int(m.group(2)), int(m.group(3)), 0 if m.group(4) else 1)


def main(argv):
    ap = argparse.ArgumentParser(add_help=False)
    ap.add_argument("cmd")
    ap.add_argument("text", nargs="?")
    ap.add_argument("--changelog", default=os.path.join(os.path.expanduser("~"), "aios", "CHANGELOG.md"))
    ap.add_argument("--entry")
    ap.add_argument("--surfaces", default=os.path.join(os.path.expanduser("~"), ".aios", "surfaces"))
    try:
        a = ap.parse_args(argv)
    except SystemExit:
        print(__doc__.split("    changelog-pairs.py")[0], file=sys.stderr)
        return 0
    if a.cmd == "line":
        p, why = parse_line(a.text or "")
        print(json.dumps(p, sort_keys=True) if p is not None else "invalid: " + why)
        return 0
    try:
        with open(a.changelog, encoding="utf-8") as fh:
            text = fh.read()
    except OSError as e:
        print("changelog-pairs: no changelog at %s (%s)" % (a.changelog, e.__class__.__name__), file=sys.stderr)
        return 0
    req = resolve(text, a.entry)
    if a.cmd == "resolve":
        print(json.dumps(req, sort_keys=True))
        return 0
    if a.cmd == "check":
        if not req:
            print("pairs: none")
            return 0
        for surface, want in sorted(req.items()):
            short = surface.replace("aios-", "")
            have = None
            try:
                with open(os.path.join(a.surfaces, short + ".json"), encoding="utf-8") as fh:
                    have = json.load(fh).get("version")
            except (OSError, ValueError, AttributeError):
                have = None
            if not isinstance(have, str) or vtuple(have) is None:
                print("pairs: %s not running here; this release expects ≥ %s" % (surface, want))
            elif vtuple(have) < vtuple(want):   # want is a release, so it carries the release marker
                print("pairs: %s %s is older than the %s this release pairs with: update it" % (surface, have, want))
            else:
                print("pairs: %s %s ok (≥ %s)" % (surface, have, want))
        return 0
    print(__doc__.split("    changelog-pairs.py")[0], file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
