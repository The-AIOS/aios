#!/usr/bin/env python3
"""observed-staleness.py — the observed-context staleness alarm, as CODE.

WHY THIS EXISTS
    The alarm itself was already the reliable-over-clever design: read each
    `observed/*.md` file's `updated:` stamp, compare against a threshold, flag
    what crossed. What stayed in prose was the EXEMPTION — which files have no
    clock at all — and that is the half that failed.

    Measured on a live vault: an observed file carried `status:
    historical-snapshot` and a body paragraph saying in plain words that it is
    a frozen record which is not updated incrementally. The commands only ever
    knew `restated: true`. So every morning a session recomputed the exemption
    by hand from the file body: nine mornings in a row each re-derived it, four
    of them wrote some version of *"excluded from here on — I will not flag it
    again"*, and the next session flagged it again anyway. One session finally
    believed the alarm and proposed backfilling a file that is frozen by design.

    That is the documented failure shape: a rule that lives only in prose fires
    only on the runs where someone reads and remembers it. A permanent false
    positive is worse than no alarm, because it is how an operator learns to
    ignore the real one.

    So the exemption becomes code. It READS and REPORTS; it never edits.

THE TWO SHAPES THAT HAVE NO CLOCK (CLAUDE.md § III)
    restated   a specification rewritten in place (`restated: true`). Unchanged
               means the spec is stable, which is the system working.
    frozen     a historical record, closed and superseded (`status:
               historical-snapshot`). It has no write trigger at all; nothing
               will ever update it, and that is correct.

    Both are REPORTED, never silently dropped — an invisible exemption is just
    a muted alarm, and nobody can audit it.

FAILURE DISCIPLINE
    A file with no parseable `updated:` stamp is an ERROR with a non-zero exit,
    never a healthy zero. A staleness checker that reports "all fresh" because
    its regex missed is the defect this file exists to reduce.

EVERY LINE NAMES WHAT TO DO AND WHO DOES IT (#379)
    "profile.md is 26 days stale" was answered with "what is this, tell me the action". So each stale file
    carries a `who`. `claude`: the next /close-day rereads or redraws it, and the operator is told nothing.
    `operator`: a week past its threshold /close-day still hasn't, so they get one line, with the words to say.
    A file reread and found still true gets `verified: YYYY-MM-DD` in its frontmatter: its clock starts again
    from there, while `updated:` keeps the day its text last changed.

USAGE
    uv run ~/aios/hooks/vault/observed-staleness.py [DIR] [--json] [--today YYYY-MM-DD]
    exit 0 = nothing stale · 1 = something crossed its threshold · 2 = could not measure
"""
import argparse
import datetime as dt
import json
import os
import re
import sys

# The alarm prints ⚠️ / ✅ / ❌, and on Windows the default console encoding is
# cp1252, which cannot encode any of them: the checker died with
# UnicodeEncodeError on its own SUCCESS path. That is the same failure this hook
# exists to end, one layer down — `/today` and `/close-day` call it, a crash
# emits no verdict, and no output reads exactly like a clean run. Reported as an
# exit-1 traceback rather than silently, which is the only reason it was caught.
# UTF-8 on both streams, on every platform, before anything is printed.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, ValueError, OSError):
        pass  # a redirected or wrapped stream that cannot be reconfigured

# Self-locate from this file (hooks/vault/ -> framework root) rather than assuming the ~/aios symlink.
# This file's own location: the real file when it is a symlink, otherwise the path as given, so a symlinked ~/aios keeps its spelling (#464).
DEFAULT_DIR = os.path.join(
    os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__)))),
    "vault", "00 - notes", "context", "observed")

# Aggregate/derived files decay faster: a relationship map or an identity
# synthesis looks fine right up until you rely on it.
# See CLAUDE.md § Observed Context Rules ("Aggregate vs atomic").
# Everything else gets the ordinary accumulation threshold.
AGGREGATE_DAYS = 21
DEFAULT_DAYS = 30
AGGREGATES = {"ecosystem.md", "profile.md"}
GRACE_DAYS = 7      # /close-day has had a week of chances: past this, the operator is told

# What each file is about, in the operator's words: they never need the file's name to say yes.
SUBJECT = {"ecosystem.md": "the people and ventures around you", "profile.md": "who you are",
           "patterns.md": "how you decide", "preferences.md": "how you like to work", "business.md": "your business",
           "growth.md": "your growth", "session-insights.md": "what recent sessions taught me",
           "antifragile.md": "the mistakes I've learned from"}

# Files that are indexes of the folder, not observations in it.
SKIP_NAMES = {"_index.md"}

FM = re.compile(r"\A---\r?\n(.*?)\r?\n---", re.S)

# Role logs (/close-day § Role log) are written only when declared/role-expectations.md exists.
# Nothing else verified the step ran: measured, two weeks of closes skipped it and the monthly
# /role-report would have been built on two days. A gap past this many days is reported here,
# where /today and /close-day already look. Informational: it never changes the exit code.
ROLE_LOG_DAYS = 3
ROLE_LOG_NAME = re.compile(r"^(\d{4}-\d{2}-\d{2})-role-log\.md$")


def role_log_gap(observed_dir, today):
    """None when role logs are not configured; else (days_since, last_date_or_None)."""
    context = os.path.dirname(os.path.abspath(observed_dir))
    if not os.path.isfile(os.path.join(context, "declared", "role-expectations.md")):
        return None
    logs = os.path.join(os.path.dirname(context), "logs", "role-logs")
    last = None
    for _dirpath, _dirs, files in os.walk(logs):
        for f in files:
            m = ROLE_LOG_NAME.match(f)
            if m:
                try:
                    d = dt.date.fromisoformat(m.group(1))
                except ValueError:
                    continue
                if d <= today and (last is None or d > last):
                    last = d
    return ((today - last).days if last else None, last)


def frontmatter(text):
    m = FM.match(text)
    if not m:
        return {}
    out = {}
    for line in m.group(1).splitlines():
        if ":" not in line or line.lstrip().startswith("#"):
            continue
        k, _, v = line.partition(":")
        out[k.strip()] = v.strip().strip('"').strip("'")
    return out


def exemption(fm):
    """Return the name of the no-clock shape, or None."""
    if str(fm.get("restated", "")).lower() == "true":
        return "restated"
    if fm.get("status", "") == "historical-snapshot":
        return "frozen"
    return None


SOUL = re.compile(r"^soul-(.+)\.md$", re.I)     # a primary session's page about itself (#393)
SOUL_OFF = re.compile(r"^\W*soul\W+off\b", re.I | re.M)


def soul_is_off(directory):
    """`Soul: off` in USER.md § Settings: nobody writes those pages, so they have no clock."""
    root = os.path.normpath(os.path.join(os.path.abspath(directory), "..", "..", "..", ".."))
    try:
        with open(os.path.join(root, "USER.md"), encoding="utf-8", errors="replace") as f:
            return bool(SOUL_OFF.search(f.read()))
    except OSError:
        return False


def todo(name, age):
    """What a stale file needs, in words that can be said back to Claude."""
    m = SOUL.match(name)
    if m:
        return (f"only {m.group(1)}'s own session: read the month's corrections first, then the page; change what "
                "they contradict, or mark it `verified:` today")
    if name == "ecosystem.md":
        return "redraw the map from the project notes"
    return "reread it against the notes since then: write what changed, or mark it `verified:` today"


def measure(directory, today):
    rows, errors = [], []
    names = sorted(n for n in os.listdir(directory) if n.endswith(".md"))
    if not names:
        raise ValueError(f"no .md files in {directory}")

    soul_off = soul_is_off(directory)
    for name in names:
        if name in SKIP_NAMES:
            continue
        path = os.path.join(directory, name)
        try:
            text = open(path, encoding="utf-8").read()
        except OSError as e:
            errors.append(f"{name}: cannot read — {e}")
            continue

        fm = frontmatter(text)
        shape = exemption(fm) or ("off" if SOUL.match(name) and soul_off else None)
        if shape:
            rows.append({"file": name, "exempt": shape, "updated": fm.get("updated"),
                         "age_days": None, "threshold": None, "stale": False})
            continue

        raw = fm.get("updated")
        # An EXPLICITLY empty stamp (`updated: ""`) is a file nobody has written yet — the
        # framework ships its observed files as seeds that way. It has no clock until its
        # first write, so it is reported as not started, never as an error: otherwise every
        # fresh install's first /today opens on a wall of "cannot measure". A MISSING key is
        # still an error — that is a file whose shape the alarm cannot trust.
        if "updated" in fm and raw == "":
            rows.append({"file": name, "exempt": "not-started", "updated": None,
                         "age_days": None, "threshold": None, "stale": False})
            continue
        if not raw:
            errors.append(f"{name}: no `updated:` in frontmatter — cannot measure")
            continue
        try:
            when = dt.date.fromisoformat(raw[:10])
        except ValueError:
            errors.append(f"{name}: `updated: {raw}` is not an ISO date — cannot measure")
            continue

        checked = str(fm.get("verified", ""))[:10]
        try:
            seen = dt.date.fromisoformat(checked) if checked else when
        except ValueError:
            errors.append(f"{name}: `verified: {checked}` is not an ISO date — cannot measure")
            continue
        if checked and seen > today:            # it would count as reread today, every day from now on
            errors.append(f"{name}: `verified: {checked}` is in the future — cannot measure")
            continue
        clock = max(when, seen)
        age = (today - clock).days
        threshold = AGGREGATE_DAYS if name in AGGREGATES else DEFAULT_DAYS
        rows.append({"file": name, "exempt": None, "updated": when.isoformat(),
                     "age_days": age, "verified": clock.isoformat() if clock != when else None,
                     "threshold": threshold, "stale": age > threshold,
                     "who": None if age <= threshold else "operator" if age > threshold + GRACE_DAYS else "claude",
                     "do": None if age <= threshold else todo(name, age)})

    return rows, errors


def main():
    ap = argparse.ArgumentParser(
        description="Report which observed-context files crossed their staleness threshold. Reads only; never edits.")
    ap.add_argument("directory", nargs="?", default=DEFAULT_DIR)
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--today", help="override today's date (YYYY-MM-DD), for tests")
    a = ap.parse_args()

    today = dt.date.fromisoformat(a.today) if a.today else dt.date.today()

    try:
        rows, errors = measure(a.directory, today)
    except (OSError, ValueError) as e:
        print(f"observed-staleness: cannot measure {a.directory} — {e}", file=sys.stderr)
        return 2

    gap = role_log_gap(a.directory, today)
    stale = [r for r in rows if r["stale"]]
    exempt = [r for r in rows if r["exempt"]]
    clocked = [r for r in rows if r["exempt"] is None]

    if a.json:
        print(json.dumps({"today": today.isoformat(), "rows": rows,
                          "stale": [r["file"] for r in stale], "errors": errors,
                          "role_log": None if gap is None else {"days_since": gap[0],
                              "last": gap[1].isoformat() if gap[1] else None,
                              "threshold": ROLE_LOG_DAYS}}, indent=2))
    else:
        if stale:
            print(f"⚠️  {len(stale)} observed file(s) past threshold:")
            for r in sorted(stale, key=lambda r: -r["age_days"]):
                print(f"   {r['file']:<28} {r['age_days']:>4}d  (threshold {r['threshold']}d, updated {r['updated']})")
                print(f"      Claude, at /close-day: {r['do']}")
                soul = SOUL.match(r["file"])
                if r["who"] == "operator" and soul:
                    print(f"      for the operator: Say \"reread your page\" to {soul.group(1)}: it hasn't checked what it "
                          f"wrote about itself in {r['age_days']} days.")
                elif r["who"] == "operator":
                    name, about = r["file"][:-3], SUBJECT.get(r["file"])
                    what = (f"what I know about {about}: it hasn't" if about else f"my notes in {name}: they haven't")
                    print(f"      for the operator: Say \"refresh {name}\" and I'll reread {what} been checked in "
                          f"{r['age_days']} days.")
        elif errors:
            # NOT a ✅. Some file could not be measured, so "nothing stale" is a
            # claim this run has not earned — and a green line on stdout is
            # exactly how an unmeasurable file becomes an invisible one.
            print(f"⚠️  nothing stale among the {len(clocked)} file(s) that could be measured — "
                  f"but {len(errors)} could NOT be measured (see below). Incomplete, not clean.")
        else:
            print(f"✅ nothing stale — {len(clocked)} file(s) on a clock, all within threshold")
        # Exemptions are printed, never silent: an invisible exemption is a muted alarm.
        for r in exempt:
            print(f"   — {r['file']:<26} no clock ({r['exempt']}; updated {r['updated']})")
        for e in errors:
            print(f"   ❌ {e}", file=sys.stderr)
        if gap is not None:
            days, last = gap
            if last is None:
                print("⚠️  role log: none written yet. For the operator: Say \"write my role log\" and I'll draft it "
                      "from your daily notes.")
            elif days > ROLE_LOG_DAYS:
                print(f"⚠️  role log: last written {days} days ago ({last.isoformat()}). For the operator: Say "
                      f"\"write my role log\" and I'll draft the missing days from your daily notes.")
            else:
                print(f"   role log: last written {last.isoformat()} ({days}d ago)")

    if errors:
        return 2
    return 1 if stale else 0


if __name__ == "__main__":
    sys.exit(main())
