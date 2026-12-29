#!/usr/bin/env python3
# /// script
# requires-python = ">=3.8"
# ///
"""Is a close of day complete? `/close-day` asks, and `aios-commit` refuses the commit when it isn't.

The operator declares the steps their close may never leave out, in USER.md, under `### /close-day`:

    - questions: none                  the close asks nothing (close-day.md § A close with no questions)
    - mandatory: Email drafts          every close
    - mandatory (sunday): Week review  only that day; several days: (monday, thursday)

The `## Close of Day` block then carries one line for each, anywhere in the block:

    - ✅ Email drafts: 12 compared, 3 sent, 9 still open
    - ⏸️ Bank export: blocked: the bank wants your code. Paste: `...`

A step may only be put off as `blocked`, `needs-ok` or `irreversible`, each with what stops it. A step that
was only not done has no line it can be written on.

Usage:
  close-check.py --list [--date YYYY-MM-DD]                      what is declared for that day
  close-check.py --date YYYY-MM-DD [--note F | --block F]        is that day's block complete
  close-check.py --message "Close day YYYY-MM-DD ..." [...]      the same; any other message passes
  --root <folder>   the vault's repo (default: the one this file is in)

Reads only. Exit: 0 complete, or nothing to check · 3 a declared step is missing or was put off without a
reason that allows it · 2 it could not check (the caller goes on: a broken check never holds a close).
"""
import argparse
import datetime
import os
import re
import sys

DAYS = ("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")
WHY = ("blocked", "needs-ok", "irreversible")
CLOSE = re.compile(r"^\s*close day (\d{4}-\d{2}-\d{2})\b", re.I)


def plain(text):
    """A label or a line without its Markdown emphasis, case or extra spaces, so `**Email drafts**:` is one."""
    return re.sub(r"\s+", " ", re.sub(r"[*_`]", "", text)).strip().casefold()


def body(text):
    """The lines that count: no comments, no fenced examples."""
    out, fence = [], None
    for line in re.sub(r"<!--.*?-->", "", text, flags=re.S).splitlines():
        mark = re.match(r"\s*(```|~~~)", line)
        if mark and fence in (None, mark.group(1)):
            fence = None if fence else mark.group(1)
        elif not fence:
            out.append(line)
    return out


def declared(user_md):
    """(questions, [(label, days or None)], notes) from USER.md's `### /close-day`."""
    questions, steps, notes, inside = "", [], [], False
    for line in body(user_md):
        if re.match(r"#{1,3}\s", line):
            inside = bool(re.match(r"###\s+`?/(aios:)?close-day`?\s*$", line.rstrip()))
            continue
        if not inside:
            continue
        m = re.match(r"\s*[-*]\s+\**questions\**\s*:\**\s*(\S+)", line, re.I)
        if m:
            questions = m.group(1).strip("*_`.").lower()
        m = re.match(r"\s*[-*]\s+\**mandatory\**\s*(?:\(([^)]*)\))?\s*:\**\s*(.+)", line, re.I)
        if not m:
            continue
        label, days = m.group(2).strip().strip("*_`").rstrip(".").strip(), None
        if re.fullmatch(r"\{.*\}", label) or not label:
            continue
        if m.group(1) is not None:
            asked = [d for d in re.split(r"[,\s]+", m.group(1).strip().lower()) if d and d != "and"]
            known = [next((d for d in DAYS if len(a) > 2 and (d + "s").startswith(a)), None) for a in asked]
            if known and None not in known:
                days = known
            else:
                notes.append("(%s) is not a day this check knows, so '%s' counts every day" % (m.group(1), label))
        steps.append((label, days))
    return questions, steps, notes


def block_of(note):
    """The last `## Close of Day` section, or None."""
    found, inside = None, False
    for line in body(note):
        if re.match(r"##?\s", line):
            inside = bool(re.match(r"##\s+Close of Day\b", line, re.I))
            if inside:
                found = []
        elif inside:
            found.append(line)
    return found


def state(label, lines):
    """None when the step is accounted for, else what is wrong with it."""
    want, wrong = plain(label), None
    for line in lines:
        m = re.match(r"\s*(?:[-*]\s+)?(?:\[[ xX]\]\s*)?(~~)?\s*(✅|⏸️?)\s*(.*)", line)
        if not m or not plain(m.group(3).replace("~~", "")).startswith(want):
            continue
        rest = plain(m.group(3))[len(want):] if not m.group(1) else m.group(3)
        if m.group(1):                                  # put off, then done: ~~⏸️ …~~ ✅ result
            after = rest.split("~~", 1)[-1]
            if re.search(r"✅\s*\w", after):
                return None
            wrong = wrong or "is struck with no result after it"
            continue
        said = re.match(r"\s*:\s*(.*)", rest)
        if not said:
            continue                                    # another label that starts the same way
        said = said.group(1)
        if m.group(2) == "✅":
            if re.search(r"\w", said) and not said.startswith("{"):
                return None
            wrong = "has no result"
        else:
            why = re.match(r"(%s)\b\W*(.*)" % "|".join(WHY), said)
            if why and re.search(r"\w", why.group(2)) and not why.group(2).startswith("{"):
                return None
            wrong = "was put off without what stops it (%s: …)" % " | ".join(WHY)
    return wrong or "has no line"


def main():
    for s in (sys.stdout, sys.stderr):
        try:
            s.reconfigure(encoding="utf-8")
        except AttributeError:
            pass
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--date")
    ap.add_argument("--message")
    ap.add_argument("--note")
    ap.add_argument("--block")
    ap.add_argument("--root", default=os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", ".."))
    a = ap.parse_args()
    if a.message is not None:
        m = CLOSE.match(a.message)
        if not m:
            return 0
        a.date = m.group(1)
    day = datetime.date.fromisoformat(a.date) if a.date else datetime.date.today()
    try:
        with open(os.path.join(a.root, "USER.md"), encoding="utf-8") as fh:
            questions, steps, notes = declared(fh.read())
    except FileNotFoundError:
        questions, steps, notes = "", [], []
    steps = [label for label, days in steps if days is None or DAYS[day.weekday()] in days]
    for n in notes:
        print("close-check: " + n, file=sys.stderr)
    if a.list:
        print("questions: %s" % ("none" if questions == "none" else "as usual"))
        for label in steps:
            print("mandatory: " + label)
        return 0
    if not steps:
        return 0
    path = a.block or a.note or os.path.join(a.root, "vault", "01 - calendar", day.strftime("%Y-%m"), "%s.md" % day)
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    lines = block_of(text)
    if lines is None:
        lines = body(text) if a.block else []
    missing = [(label, what) for label, what in ((s, state(s, lines)) for s in steps) if what]
    if not missing:
        return 0
    print("The close of %s isn't complete. USER.md § /close-day makes these steps mandatory:" % day)
    for label, what in missing:
        print("  - %s: %s" % (label, what))
    print("Do each one now, then add its line to ## Close of Day: `- ✅ {step}: {result}`.")
    print("Only if it can't be done: `- ⏸️ {step}: blocked | needs-ok | irreversible: {what stops it, and the line to paste}`.")
    return 3


if __name__ == "__main__":
    try:
        sys.exit(main())
    except SystemExit:
        raise
    except Exception as e:                              # never hold a close on a fault of the check itself
        print("close-check: could not check (%s: %s)" % (type(e).__name__, e), file=sys.stderr)
        sys.exit(2)
