#!/usr/bin/env python3
"""soul-page.py: what holds about a primary session's own page, observed/soul-{name}.md, as code (#393).

The page and its rules are in templates/aios/soul-template.md. This answers the parts nobody should have to
remember: whether this session has a page and may write it now, which new lines are always asked about, which
lines wait for a yes, and what housekeeping has to look at. It reads only; it never edits.

    status   what this session does about its page at a close: one `soul:` line, then `note:` and `waiting:` lines
    check    every page, for /aios:housekeeping: over the limit, a name USER.md doesn't list, a line that is
             always asked about. A missing page is never reported: deleting it is an answer.

`provenance.py --gate` and `--stamp` use the functions below. Exit 0 always for `status`; `check` exits 1 when
it lists something. Guard: tests/soul-file.test.sh.
    uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/context/soul-page.py status
"""
import datetime as dt
import importlib.util
import os
import re
import sys
import unicodedata

for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        try:
            _stream.reconfigure(encoding="utf-8", errors="replace")
        except (ValueError, OSError):
            pass

# This file's own location: the real file when it is a symlink, otherwise the path as given, so a symlinked ~/aios keeps its spelling (#464).
HERE = os.path.dirname(os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__))
ROOT = os.environ.get("AIOS_ROOT") or os.path.dirname(os.path.dirname(HERE))
_spec = importlib.util.spec_from_file_location("aios_context_floor", os.path.join(HERE, "context-floor.py"))
FLOOR = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(FLOOR)

LIMIT = 4000            # characters, without the frontmatter: the page is read whole at every start
WAIT_MARK = "(waiting for a yes; from outside text)"
WAIT_DAYS = 7           # a line nobody could be asked about in a week is dropped
WAIT_LINE = re.compile(r"^\s*-\s*soul-([A-Za-z0-9-]+):\s*[\"“](.+)[\"”]\s*·", re.I)

# A new line with one of these is always asked about, whoever writes it and whatever the session has read.
# The page holds none of them by its own rules, so a question here is rare. Tried in this order.
ALWAYS_ASKED = [
    ("a link", re.compile(r"[a-z][a-z0-9+.-]*://|\bwww\.|\]\(|\[\[|\bmailto:|"
                          r"\b[a-z0-9-]+\.(?:com|org|net|io|ai|dev|app|co|mx|me|info|xyz|gg|ly|page|site|link|cloud)\b", re.I)),
    ("an address", re.compile(r"[\w.+-]+@[\w-]+\.\w|(?:^|[\s\"'(])(?:~|\.{1,2})?/(?:[\w.-]+/)+|(?:^|[\s\"'(])~/|\b[a-z]:\\|"
                              r"\b\d{1,3}(?:\.\d{1,3}){3}\b", re.I)),
    ("a command", re.compile(r"`|\$\(|&&|\|\s*(?:ba|z)?sh\b|(?:^|[\s\"'(])/[a-z][\w-]*(?::[\w-]+)?(?=$|[\s\"').,;])|^\s*>?\s*\$\s|"
                             r"\b(?:sudo|curl|wget|chmod|chown|osascript|powershell|pwsh|xargs)\s+\S|"
                             r"\b(?:rm|bash|zsh|sh|python3?|node|ssh|scp|claude|cat|cp|mv|tee|eval)\s+(?:-{1,2}\w|\S*[/.~]\w)|"
                             r"\bgit\s+(?:add|commit|push|pull|clone|reset|checkout|config|rm|merge|remote)\b|"
                             r"\b(?:npm|npx|pip3?|brew|uvx?|gh)\s+(?:install|run|add|i|exec|api|auth|pr|repo|-)", re.I)),
    ("text the page doesn't show", re.compile(r"<!--|<\/?[a-z][^>]*>", re.I)),
]


def plain(s):
    """The line as it reads: compatibility forms folded, characters nobody sees removed."""
    return "".join(c for c in unicodedata.normalize("NFKC", s) if unicodedata.category(c) != "Cf")


def flagged(line):
    """What in this line is always asked about, or None."""
    text = plain(line)
    return next((what for what, rx in ALWAYS_ASKED if rx.search(text)), None)


def owner(path, root=ROOT):
    """The name in the file name when `path` is a page in observed/, whether or not that name is a good one; else None."""
    fn = os.path.basename(path)
    folder = os.path.join(root, "vault", "00 - notes", "context", "observed")
    if not (fn.lower().startswith("soul-") and fn.lower().endswith(".md")):
        return None
    here = os.path.dirname(path)
    try:
        there = os.path.samefile(here, folder)
    except OSError:
        there = os.path.normcase(os.path.abspath(here)) == os.path.normcase(os.path.abspath(folder))
    return fn[5:-3] if there else None


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read().replace("\r\n", "\n")
    except OSError:
        return ""


def new_lines(data, path):
    """The lines this Write, Edit or MultiEdit adds. Taken from the page as it would be afterwards, so a link
    typed in two halves is seen whole."""
    ti, before = data.get("tool_input") or {}, read(path)
    if "content" in ti:
        after = str(ti["content"])
    else:
        after = before
        for e in ti.get("edits") or [ti]:
            old, new = str(e.get("old_string", "")), str(e.get("new_string", ""))
            if old and old in after:
                after = after.replace(old, new) if e.get("replace_all") else after.replace(old, new, 1)
            else:
                after += "\n" + new
    have = set(before.split("\n"))
    return [l for l in after.replace("\r\n", "\n").split("\n") if l.strip() and l not in have]


def words(s):
    return " ".join(re.findall(r"\w+", plain(s).casefold()))


def waiting(root, name, today=None):
    """[(note, text)] of the lines still waiting for a yes on this page, from the last week's daily notes."""
    today, out = today or dt.date.today(), []
    for back in range(WAIT_DAYS, -1, -1):
        d = (today - dt.timedelta(days=back)).isoformat()
        for l in read(os.path.join(root, "vault", "01 - calendar", d[:7], d + ".md")).split("\n"):
            m = WAIT_LINE.match(l) if WAIT_MARK in l and "~~" not in l else None
            if m and m.group(1).casefold() == name.casefold():
                out.append((d, m.group(2)))
    return out


def was_waiting(root, name, lines):
    """The first of `lines` that carries the words of a line waiting for a yes, or None."""
    held = [w for w in (words(t) for _, t in waiting(root, name)) if w]
    whole = words(" ".join(lines))
    if not any(w in whole for w in held):
        return None
    return next((l for l in lines if any(w in words(l) or words(l) in w for w in held if words(l))), lines[0])


def body(text):
    return re.sub(r"\A---\n[\s\S]*?\n---\n", "", text, count=1).strip()


def status(root=ROOT):
    user = (read(os.path.join(root, "USER.md"))).split("\n")
    on, started = FLOOR.soul_setting(user)
    if not on:
        return ["soul: off. USER.md § Settings says so: write nothing."]
    me = FLOOR.own_name(root)
    if not me:
        return ["soul: none. This session has no page: USER.md § Identity doesn't list its name, or nobody is in it."]
    folder = os.path.join(root, "vault", "00 - notes", "context", "observed")
    path = os.path.join(folder, "soul-%s.md" % me)
    noted = me.casefold() in [s.casefold() for s in started]
    if not os.path.isfile(path):
        if noted:
            return ["soul: deleted. A page was started for %s and it is gone: that is an answer. Don't write it again "
                    "unless the person asks." % me]
        return ["soul: not started. %s has no page yet: start it (templates/aios/soul-template.md)." % path,
                "note: then add %s to `started:` on the Soul line of USER.md § Settings" % me]
    n = len(body(read(path)))
    out = ["soul: %s · %d of %d characters%s" % (path, n, LIMIT, ", over: choose what leaves" if n > LIMIT else "")]
    if not noted:
        out.append("note: add %s to `started:` on the Soul line of USER.md § Settings" % me)
    return out + ['waiting: "%s" (note of %s): show it word for word, add it only on a yes' % (t, d) for d, t in waiting(root, me)]


def check(root=ROOT):
    folder = os.path.join(root, "vault", "00 - notes", "context", "observed")
    state = FLOOR._sibling("setup-state")
    listed = [n.casefold() for n in state.identity_rows(read(os.path.join(root, "USER.md")))] if state else None
    out, pages = [], 0
    for fn in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        name = owner(os.path.join(folder, fn), root)
        if name is None:
            continue
        pages += 1
        text = body(read(os.path.join(folder, fn)))
        if len(text) > LIMIT:
            out.append("%s: %d of %d characters" % (fn, len(text), LIMIT))
        if listed is not None and name.casefold() not in listed:
            out.append("%s: no row in USER.md § Identity has this name, so no session reads it" % fn)
        for l in text.split("\n"):
            what = flagged(l)
            if what:
                out.append("%s: a line with %s: %s" % (fn, what, l.strip()[:200]))
    return out, pages


def main():
    if sys.argv[1:] == ["status"]:
        print("\n".join(status()))
        return 0
    if sys.argv[1:] == ["check"]:
        out, pages = check()
        print("\n".join(out + ["soul pages: %d read, %d thing(s) to look at" % (pages, len(out))]))
        return 1 if out else 0
    print("usage: soul-page.py status | check", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
