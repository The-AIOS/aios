#!/usr/bin/env python3
"""setup-state.py: is this AIOS set up, and has it planned a real day? Read from the vault, never a flag (#390).

Usage: setup-state.py [--json]        AIOS_ROOT overrides ~/aios.

Prints exactly three things and nothing else (no names, no sources, no note text):
  personalized   the App's gate, computed the way the App computes it (aios-app src/core/personalized.ts,
                 packages/core/src/primaryIdentity.ts): about_me.md is written (no {{placeholders}}, at least
                 120 characters after the frontmatter) AND (USER.md's Identity table names a primary, OR the
                 AIOS folder's origin is a repo of the operator's own, not The-AIOS/aios). Unchanged by #390.
  planned_day    "setup complete": a daily note /aios:today wrote (frontmatter `planned-by: aios-today`) that
                 names its sources (a line starting "**Read for this plan:**").
  first_planned  the date of the earliest such note, YYYY-MM-DD, or null.
Exit 0 always: a finding is not a failure.
"""
import json
import os
import re
import subprocess
import sys

if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

ROOT = os.environ.get("AIOS_ROOT") or os.path.join(os.path.expanduser("~"), "aios")
VAULT = os.path.join(ROOT, "vault")
PLACEHOLDER = re.compile(r"\{\{[^{}]{1,80}\}\}")
DAY = re.compile(r"^(\d{4}-\d{2}-\d{2})\.md$")
MONTH = re.compile(r"^\d{4}-\d{2}$")


def read(p):
    try:
        with open(p, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""


def is_written(text):
    body = re.sub(r"^---[\s\S]*?\n---\n", "", text, count=1).strip()
    return len(body) >= 120 and not PLACEHOLDER.search(body)


def identity_rows(text):
    """The Identity table's names, as aios-app's identityRowsIn reads them."""
    lines = text.splitlines()
    cells = lambda l: [c.replace("`", "").strip() for c in l.split("|")[1:-1]]
    is_header = lambda l: (lambda c: bool(c) and c[0] == "name" and "role" in c)([x.lower() for x in cells(l)])
    start = next((i for i, l in enumerate(lines) if re.match(r"^##\s+Identity", l)), -1)
    if start == -1:
        start = next((i for i, l in enumerate(lines) if l.startswith("|") and is_header(l)), -1) - 1
    if start < -1:
        return []
    out = []
    for line in lines[start + 1:]:
        if re.match(r"^##\s", line):
            break
        if not line.startswith("|"):
            if out:
                break
            continue
        c = cells(line)
        raw = c[0] if c else ""
        if raw.lower() == "name" or not raw or re.fullmatch(r"[ :-]+", raw) or re.fullmatch(r"[*_].*[*_]", raw):
            continue
        if raw.lower() not in [r.lower() for r in out]:
            out.append(raw)
    return out


def own_remote():
    try:
        url = subprocess.run(["git", "-C", ROOT, "remote", "get-url", "origin"], capture_output=True,
                             text=True, timeout=4).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return False
    return bool(url) and not re.search(r"[/:]The-AIOS/aios(\.git)?$", url, re.I)


def planned_days():
    cal = os.path.join(VAULT, "01 - calendar")
    days = []
    try:
        months = [m for m in os.listdir(cal) if MONTH.match(m)]
    except OSError:
        return days
    for m in months:
        try:
            names = os.listdir(os.path.join(cal, m))
        except OSError:
            continue
        for n in names:
            d = DAY.match(n)
            if not d:
                continue
            text = read(os.path.join(cal, m, n))
            fm = re.match(r"^---\n([\s\S]*?)\n---\n", text)
            if not fm or not re.search(r"^planned-by:\s*['\"]?aios-today['\"]?\s*$", fm.group(1), re.M):
                continue
            if re.search(r"^\*\*Read for this plan:\*\*", text, re.M):
                days.append(d.group(1))
    return sorted(days)


def state():
    declared = is_written(read(os.path.join(VAULT, "00 - notes", "context", "declared", "about_me.md")))
    named = bool(identity_rows(read(os.path.join(ROOT, "USER.md"))))
    personalized = declared and (named or own_remote())
    days = planned_days()
    return {"personalized": bool(personalized), "planned_day": bool(days), "first_planned": days[0] if days else None}


def main():
    s = state()
    if "--json" in sys.argv[1:]:
        print(json.dumps(s))
    else:
        print("personalized: %s" % ("yes" if s["personalized"] else "no"))
        print("planned_day: %s" % ("yes, first on %s" % s["first_planned"] if s["planned_day"] else "no"))


if __name__ == "__main__":
    main()
