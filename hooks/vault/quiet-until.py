#!/usr/bin/env python3
"""quiet-until.py — the one store for items the operator deferred until a date.

WHY THIS EXISTS (#341)
    "Table it", "later" and "not until the 30th" mean: do not bring this up
    until then. `waiting-on-date` means something else: blocked until a date,
    and reminding is fine. Before this, both were written the same way, so a
    deferred item was shown every morning until its date.

    A deferred item lives in ONE file, outside the daily notes, so it does not
    depend on which commands ran on which day:

        vault/01 - calendar/quiet-until.md

    Before its date nothing shows it: /today, /close-day and /close-session
    leave it out, and the pipeline executor hides a Google Task with the same
    title. On or after its date, `release` moves it to `## Surfaced` and prints
    it, so /today places it once as a normal task. A day with no /today does
    not lose it (the next `release` picks it up), and it cannot come back on
    later days (it has left `## Quiet`).

STORE FORMAT
    ## Quiet
    - {task}
      - quiet-until: YYYY-MM-DD
      - from: {where it came from}            (optional)
      - google-task: {exact Google Task title} (optional)

    ## Surfaced
    - {task}
      - quiet-until: YYYY-MM-DD
      - surfaced: YYYY-MM-DD
      ...

    Fields are sub-bullets, so a title may hold any character. Surfaced
    entries are kept 30 days as a record, then pruned. An item under `## Quiet`
    that has no valid `quiet-until:` is kept as written, reported as
    `unreadable`, and never hidden.

USAGE
    quiet-until.py add YYYY-MM-DD "task" [--from ORIGIN] [--google-task TITLE]
    quiet-until.py list       # items still quiet, one `quiet` line each
    quiet-until.py release    # items whose date has come: moved and printed
    quiet-until.py remove "task"
    Global: --store PATH (default ~/aios/vault/01 - calendar/quiet-until.md)
            --today YYYY-MM-DD (default: the local date)
    Every run prints one `quiet-until:` summary line, so empty output never
    reads as "nothing deferred".
    exit 0 ok · 1 something to report (unreadable lines, remove found nothing)
    · 2 bad input or the store could not be written
"""

import argparse
import os
import re
import sys
import time
from datetime import date, timedelta

if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

DEFAULT_STORE = os.path.expanduser("~/aios/vault/01 - calendar/quiet-until.md")
SURFACED_KEEP_DAYS = 30
FIELDS = ("quiet-until", "surfaced", "from", "google-task")
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")

HEADER = """---
type: quiet-until
updated: {today}
---
# Quiet until

Items the operator deferred until a date. `/today`, `/close-day` and `/close-session` do not show them before it; on the date `/today` brings each back once as a normal task. Written by `hooks/vault/quiet-until.py`: add, release and remove through it.

"""


def key(text):
    """The identity two titles share: wiki-link targets reduced to their text,
    `_(…)_` tags dropped, case and punctuation ignored."""
    t = re.sub(r"\[\[[^\]|]*\|([^\]]*)\]\]", r"\1", text)
    t = re.sub(r"\[\[([^\]]*)\]\]", r"\1", t)
    t = re.sub(r"_\([^)]*\)_", " ", t)
    t = re.sub(r"^\s*-\s*\[.\]\s*", " ", t)
    t = re.sub(r"[^\w\s]", " ", t.casefold())
    return " ".join(t.split())


def parse_date(s):
    if not s or not DATE_RE.match(s.strip()):
        return None
    try:
        return date.fromisoformat(s.strip())
    except ValueError:
        return None


class Item:
    def __init__(self, text, fields=None, raw=None):
        self.text = text
        self.fields = dict(fields or {})
        self.raw = raw  # lines kept verbatim when the item cannot be read

    @property
    def until(self):
        return parse_date(self.fields.get("quiet-until", ""))

    def render(self):
        if self.raw is not None:
            return list(self.raw)
        out = ["- " + self.text]
        for f in FIELDS:
            if self.fields.get(f):
                out.append("  - %s: %s" % (f, self.fields[f]))
        return out


def _items(lines):
    """Split a section's lines into Items (top-level `- ` bullets with their
    indented field lines). Blank lines are dropped on rewrite; any other line
    is kept verbatim as an unreadable item."""
    items, cur = [], None
    for ln in lines:
        if ln.startswith("- "):
            cur = [ln]
            items.append(cur)
        elif cur is not None and ln[:1].isspace() and ln.strip():
            cur.append(ln)
        elif ln.strip():
            cur = None
            items.append([ln])
    parsed = []
    for block in items:
        if not block[0].startswith("- "):
            parsed.append(Item("", raw=block))
            continue
        fields, ok = {}, True
        for ln in block[1:]:
            m = re.match(r"^\s+- ([a-z-]+):\s*(.*)$", ln)
            if m and m.group(1) in FIELDS:
                fields[m.group(1)] = m.group(2).strip()
            else:
                ok = False
        item = Item(block[0][2:].strip(), fields)
        if not ok or item.until is None or not item.text:
            item.raw = block
        parsed.append(item)
    return parsed


class Store:
    def __init__(self, path):
        self.path = path
        self.preamble = None
        self.quiet, self.surfaced, self.other = [], [], []
        if not os.path.exists(path):
            return
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().split("\n")
        section, buckets = None, {"pre": [], "quiet": [], "surfaced": []}
        for ln in lines:
            h = re.match(r"^## +(.+?)\s*$", ln)
            if h:
                name = h.group(1).strip().lower()
                if name in ("quiet", "surfaced"):
                    section = name
                    continue
                section = "other"
                self.other.append(ln)
                continue
            if section is None:
                buckets["pre"].append(ln)
            elif section == "other":
                self.other.append(ln)
            else:
                buckets[section].append(ln)
        self.preamble = buckets["pre"]
        self.quiet = _items(buckets["quiet"])
        self.surfaced = _items(buckets["surfaced"])

    def unreadable(self):
        return [it for it in self.quiet if it.raw is not None]

    def write(self, today):
        if self.preamble is None:
            pre = HEADER.format(today=today.isoformat()).split("\n")
        else:
            pre = [re.sub(r"^updated:.*$", "updated: " + today.isoformat(), ln)
                   if i < 10 else ln for i, ln in enumerate(self.preamble)]
            while pre and not pre[-1].strip():
                pre.pop()
            pre.append("")
        out = list(pre) + ["## Quiet"]
        for it in self.quiet:
            out += it.render()
        out += ["", "## Surfaced"]
        for it in self.surfaced:
            out += it.render()
        out.append("")
        if self.other:
            out += self.other
            if out[-1] != "":
                out.append("")
        d = os.path.dirname(self.path) or "."
        os.makedirs(d, exist_ok=True)
        tmp = "%s.tmp-%d" % (self.path, os.getpid())
        with open(tmp, "w", encoding="utf-8", newline="\n") as fh:
            fh.write("\n".join(out))
        os.replace(tmp, self.path)


class Lock:
    """One writer at a time: two sessions deferring at once must not lose one."""

    def __init__(self, path):
        self.path = path + ".lock"

    def __enter__(self):
        os.makedirs(os.path.dirname(self.path) or ".", exist_ok=True)
        for _ in range(100):
            try:
                os.close(os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_WRONLY))
                return self
            except FileExistsError:
                try:
                    if time.time() - os.path.getmtime(self.path) > 60:
                        os.remove(self.path)
                        continue
                except OSError:
                    pass
                time.sleep(0.1)
        raise OSError("could not lock %s" % self.path)

    def __exit__(self, *exc):
        try:
            os.remove(self.path)
        except OSError:
            pass


def hidden_keys(store_path, today):
    """Keys of every title that must stay hidden today: each quiet item's text,
    and its Google Task title when it names one. Used by the pipeline executor."""
    keys = set()
    for it in Store(store_path).quiet:
        if it.raw is None and it.until > today:
            keys.add(key(it.text))
            if it.fields.get("google-task"):
                keys.add(key(it.fields["google-task"]))
    keys.discard("")
    return keys


def _line(kind, it):
    s = "%s %s %s" % (kind, it.fields.get("quiet-until", "?"), it.text)
    for f in ("from", "google-task"):
        if it.fields.get(f):
            s += " · %s: %s" % (f, it.fields[f])
    return s


def _report_unreadable(st):
    for it in st.unreadable():
        print("unreadable: %s" % it.raw[0].strip())


def main(argv=None):
    ap = argparse.ArgumentParser(description="The store of items deferred until a date (#341).")
    ap.add_argument("--store", default=DEFAULT_STORE)
    ap.add_argument("--today", default=None)
    sub = ap.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("add")
    a.add_argument("until")
    a.add_argument("text")
    a.add_argument("--from", dest="origin", default="")
    a.add_argument("--google-task", default="")
    sub.add_parser("list")
    sub.add_parser("release")
    r = sub.add_parser("remove")
    r.add_argument("text")
    args = ap.parse_args(argv)

    today = parse_date(args.today) if args.today else date.today()
    if today is None:
        print("quiet-until: --today must be YYYY-MM-DD", file=sys.stderr)
        return 2

    try:
        if args.cmd == "list":
            st = Store(args.store)
            n_due = 0
            for it in st.quiet:
                if it.raw is not None:
                    continue
                if it.until > today:
                    print(_line("quiet", it))
                else:
                    n_due += 1
            _report_unreadable(st)
            n_quiet = sum(1 for it in st.quiet if it.raw is None and it.until > today)
            print("quiet-until: %d quiet, %d due (run release), %d unreadable"
                  % (n_quiet, n_due, len(st.unreadable())))
            return 1 if st.unreadable() else 0

        with Lock(args.store):
            st = Store(args.store)
            if args.cmd == "add":
                until = parse_date(args.until)
                if until is None:
                    print("quiet-until: the date must be YYYY-MM-DD, got %r" % args.until, file=sys.stderr)
                    return 2
                if until <= today:
                    print("quiet-until: %s is not after today (%s); a deferral needs a later date"
                          % (until, today), file=sys.stderr)
                    return 2
                text = re.sub(r"^\s*-\s*\[.\]\s*", "", args.text).strip()
                text = " ".join(text.split())
                if not key(text):
                    print("quiet-until: the task text is empty", file=sys.stderr)
                    return 2
                fields = {"quiet-until": until.isoformat()}
                for f, v in (("from", args.origin), ("google-task", args.google_task)):
                    v = " ".join((v or "").split())
                    if v:
                        fields[f] = v
                for it in st.quiet:
                    if it.raw is None and key(it.text) == key(text):
                        it.fields.update(fields)
                        st.write(today)
                        print(_line("updated", it))
                        print("quiet-until: 1 updated")
                        return 0
                it = Item(text, fields)
                st.quiet.append(it)
                st.write(today)
                print(_line("added", it))
                print("quiet-until: 1 added")
                return 0

            if args.cmd == "release":
                keep, now = [], []
                for it in st.quiet:
                    if it.raw is None and it.until <= today:
                        it.fields["surfaced"] = today.isoformat()
                        now.append(it)
                    else:
                        keep.append(it)
                cutoff = today - timedelta(days=SURFACED_KEEP_DAYS)
                kept = []
                for it in st.surfaced:
                    s = parse_date(it.fields.get("surfaced", "")) if it.raw is None else None
                    if s is None or s >= cutoff:
                        kept.append(it)
                pruned = len(st.surfaced) - len(kept)
                st.quiet, st.surfaced = keep, kept + now
                if now or pruned:
                    st.write(today)
                # Everything surfaced today, including an earlier run of the same day, so a
                # second /today on one morning still places it. Never a later day: once.
                shown = [it for it in st.surfaced
                         if it.raw is None and it.fields.get("surfaced") == today.isoformat()]
                for it in shown:
                    print(_line("surfaced", it))
                _report_unreadable(st)
                print("quiet-until: %d surfaced today, %d still quiet, %d unreadable"
                      % (len(shown), sum(1 for it in st.quiet if it.raw is None), len(st.unreadable())))
                return 1 if st.unreadable() else 0

            if args.cmd == "remove":
                k = key(args.text)
                before = len(st.quiet)
                st.quiet = [it for it in st.quiet if it.raw is not None or key(it.text) != k]
                if len(st.quiet) == before:
                    print("quiet-until: not found: %s" % args.text)
                    return 1
                st.write(today)
                print("quiet-until: 1 removed")
                return 0
    except OSError as e:
        print("quiet-until: could not use the store: %s" % e, file=sys.stderr)
        return 2
    return 2


if __name__ == "__main__":
    sys.exit(main())
