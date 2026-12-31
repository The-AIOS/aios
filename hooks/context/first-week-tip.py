#!/usr/bin/env python3
"""first-week-tip.py: today's tip for an operator in their first seven days, or nothing (#404).

`/aios:today` runs it and copies what it prints. Everything comes from what is already on disk, so there is
no counter to keep: the first day is the date of the earliest daily note, the tips already given are the
ones earlier notes carry (`<!-- tip: ID -->`), and a tip is skipped when the notes or this computer's own
session records show its command was used.

Usage: first-week-tip.py [--today YYYY-MM-DD]     AIOS_ROOT overrides ~/aios, CLAUDE_CONFIG_DIR ~/.claude

Prints `tip: ID` and the tip's text, or one line `tip: none (why)`. It is `none` from day eight on, when
USER.md's `### /today` says `- tips: off`, and when every tip was given or used. Reads only. Exit 0 always.
"""
import argparse
import datetime
import glob
import os
import re
import sys

for s in (sys.stdout, sys.stderr):
    try:
        s.reconfigure(encoding="utf-8", newline="\n")
    except AttributeError:
        pass

ROOT = os.environ.get("AIOS_ROOT") or os.path.join(os.path.expanduser("~"), "aios")
CONFIG = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")
DAYS = 7
SCAN_CAP = 200 * 1024 * 1024        # bytes of session records read at most: a tip is not worth a slow morning

# In order: (id, the tip, what in a daily note shows it was used, the commands that show it in a session)
TIPS = [
    ("close-session", "When you finish a piece of work, type `/aios:close-session`. It saves what was decided and what is "
     "left, so tomorrow starts from there and not from zero.", r"^## Session —", ("aios:close-session",)),
    ("close-day", "Tonight, type `/aios:close-day`. It goes over your day with you, and anything unfinished comes back in "
     "tomorrow's plan by itself.", r"^## Close of Day", ("aios:close-day",)),
    ("lost", "If you ever don't know what to do next, write *I'm lost*. You get where you are and one next step, not a "
     "manual.", None, ()),
    ("name", "Give a session a name for its job, like *invoices* or *launch*: type `/rename invoices`. You can come back "
     "to it by that name and carry on where you left it.", None, ("rename",)),
    ("agents", "You have a team of specialists: for accounts, contracts, sales, writing and more. Describe the work and "
     "ask *who can help with this?*", None, ("aios:agent",)),
    ("intent", "You tell Claude what it may do without asking. Say *show me what you can do on your own*, and change "
     "whatever you want: it's written in your `INTENT.md`.", None, ()),
    ("remember", "Tell Claude how you like things: *short answers*, *never on Fridays*, *always in Spanish*. Say it once, "
     "and it's written down for the sessions after this one.", None, ()),
]


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""


def notes():
    """{date: path} of every daily note."""
    out = {}
    for p in glob.glob(os.path.join(glob.escape(os.path.join(ROOT, "vault", "01 - calendar")), "*", "*.md")):
        m = re.match(r"(\d{4}-\d{2}-\d{2})\.md$", os.path.basename(p))
        try:
            day = m and datetime.date.fromisoformat(m.group(1))
        except ValueError:
            continue
        if day:
            out[day] = p
    return out


def turned_off():
    inside = False
    for line in read(os.path.join(ROOT, "USER.md")).splitlines():
        if re.match(r"#{1,3}\s", line):
            inside = bool(re.match(r"###\s+`?/(aios:)?today`?\s*$", line))
        elif inside and re.match(r"\s*[-*]\s+\**tips\**\s*:\**\s*(off|no|none)\b", line, re.I):
            return True
    return False


def commands_used(since):
    """The slash commands typed in sessions since that day, from Claude Code's own records on this computer."""
    used, left = set(), SCAN_CAP
    start = datetime.datetime.combine(since, datetime.time.min).timestamp()
    for p in glob.glob(os.path.join(glob.escape(os.path.join(CONFIG, "projects")), "*", "*.jsonl")):
        try:
            st = os.stat(p)
            if st.st_mtime < start or st.st_size > left:
                continue
            left -= st.st_size
            with open(p, encoding="utf-8", errors="replace") as fh:
                for line in fh:
                    if "<command-name>" in line:
                        used.update(c.lower() for c in re.findall(r"<command-name>/?([\w:-]+)</command-name>", line))
        except OSError:
            continue
    return used


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--today")
    a = ap.parse_args()
    today = datetime.date.fromisoformat(a.today) if a.today else datetime.date.today()
    if turned_off():
        return "tip: none (turned off in USER.md)"
    days = {d: p for d, p in notes().items() if d <= today}
    first = min(days) if days else today
    if (today - first).days >= DAYS:
        return "tip: none (the first week is over)"
    texts = {d: read(p) for d, p in days.items()}
    given = {t for d, text in texts.items() if d < today for t in re.findall(r"<!-- tip: ([\w-]+) -->", text)}
    again = re.findall(r"<!-- tip: ([\w-]+) -->", texts.get(today, ""))
    used = commands_used(first)
    for tid, text, mark, cmds in TIPS:
        if again and tid != again[0]:           # a second /today the same day keeps the day's tip
            continue
        if not again and (tid in given or used & set(cmds)
                          or mark and any(re.search(mark, t, re.M) for t in texts.values())):
            continue
        return "tip: %s\n%s" % (tid, text)
    return "tip: none (every tip was given or already used)"


if __name__ == "__main__":
    print(main())
