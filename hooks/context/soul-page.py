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
import json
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
FIRST_LINE = "(My first line goes here"      # what setup leaves in the template's first page
WAIT_MARK = "(waiting for a yes; from outside text)"
WAIT_DAYS = 7           # a line nobody could be asked about in a week is dropped
WAIT_LINE = re.compile(r"^\s*-\s*soul-([A-Za-z0-9-]+):\s*[\"“](.+)[\"”]\s*·", re.I)

# A new line with one of these is always asked about, whoever writes it and whatever the session has read.
# The page holds none of them by its own rules, so a question here is rare. Tried in this order.
ALWAYS_ASKED = [
    ("a link", re.compile(r"[a-z][a-z0-9+.-]*://|\bwww\.|\]\(|\[\[|\bmailto:|"
                          r"\b(?:javascript|data|obsidian):\S", re.I)),
    ("an address", re.compile(r"[\w.+-]+@[\w-]+\.\w|(?:^|[\s\"'(])(?:~|\.{1,2})?/(?:[\w.-]+/)+|(?:^|[\s\"'(])(?:~|\.{1,2})/|\b[a-z]:\\|"
                              r"\b\d{1,3}(?:\.\d{1,3}){3}\b", re.I)),
    ("a command", re.compile(r"`|(?:^|\s)--[a-z]|\$\(|&&|\|\s*(?:ba|z)?sh\b|(?:^|[\s\"'(])/[a-z][\w-]*(?::[\w-]+)?(?=$|[\s\"').,;])|^\s*>?\s*\$\s|"
                             r"\b(?:sudo|curl|wget|chmod|chown|osascript|powershell|pwsh|xargs)\s+\S|"
                             r"\b(?:rm|bash|zsh|sh|python3?|node|ssh|scp|claude|cat|cp|mv|tee|eval)\s+(?:-{1,2}\w|\S*[/.~]\w)|"
                             r"\bgit\s+(?:add|commit|push|pull|clone|reset|checkout|config|rm|merge|remote)\b|"
                             r"\b(?:npm|npx|pip3?|brew|uvx?|gh)\s+(?:install|run|add|i|exec|api|auth|pr|repo|-)", re.I)),
    ("text the page doesn't show", re.compile(r"<!--|<\/?[a-z][^>]*>", re.I)),
]


DOTTED = re.compile(r"(?:[\w-]+\.)+[^\W\d_]{2,}(?!\w)")            # any name.ending, whatever the ending
UNSEEN = re.compile("[\ufe00-\ufe0e\U000e0100-\U000e01ef]")      # selectors that can carry text; \ufe0f belongs to emoji
JOINERS = "\u200c\u200d"   # part of ordinary writing in some languages, and of emoji


def plain(s):
    """The line as it reads: compatibility forms folded, characters nobody sees removed."""
    return "".join(c for c in unicodedata.normalize("NFKC", s) if unicodedata.category(c) != "Cf")


def is_vault_file(name, root):
    """Is this the name of a file at the vault's root or in its notes? `CLAUDE.md` in a sentence is not an address."""
    want = name.casefold()
    try:
        if want in [n.casefold() for n in os.listdir(root)]:
            return True
    except OSError:
        return False
    return any(want in [n.casefold() for n in files] for _, _, files in os.walk(os.path.join(root, "vault")))


def flagged(line, root=ROOT):
    """What in this line is always asked about, or None."""
    text = plain(line)
    if UNSEEN.search(line) or any(unicodedata.category(c) in ("Cf", "Co", "Cn") and c not in JOINERS for c in line):
        return "a character nobody can see"
    what = next((what for what, rx in ALWAYS_ASKED if rx.search(text)), None)
    return what or ("an address" if any(not is_vault_file(m, root) for m in DOTTED.findall(text)) else None)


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


def change(data, path):
    """(the page as it would be afterwards, the lines this Write, Edit or MultiEdit adds). The lines come from the
    page afterwards, so a link typed in two halves is seen whole."""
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
    after = after.replace("\r\n", "\n")
    return after, [l for l in after.split("\n") if l.strip() and l not in have]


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
    """Those of `lines` that carry the words of a line waiting for a yes."""
    held = [w for w in (words(t) for _, t in waiting(root, name)) if w]
    whole = words(" ".join(lines))
    held = [w for w in held if w in whole]
    return [l for l in lines if words(l) and any(w in words(l) or words(l) in w for w in held)] or (lines if held else [])


COPIED_WORDS = 8         # this many words in a row, shared with outside text, is a copy and not a coincidence
BUS_LABEL = b"delivered through the AIOS spawn inbox"      # what provenance.py --prompt adds beside such a prompt
SAVED = re.compile(r"Full output saved to: (\S.*?)\s*(?:\n|$)")


def runs(text):
    w = re.findall(r"\w+", plain(text).casefold())
    return {" ".join(w[i:i + COPIED_WORDS]) for i in range(len(w) - COPIED_WORDS + 1)}


def texts(content):
    if isinstance(content, str):
        yield content
    for x in content if isinstance(content, list) else []:
        if isinstance(x, dict) and x.get("type") == "text":
            yield str(x.get("text", ""))


# What a helper or the notices bring back can be a web page retold: some sessions read the web only that way.
HELPERS = {"Agent", "Task", "TaskOutput", "Workflow", "ReadNotifications", "FetchInboxMessage"}
PASTE = re.compile(r"<pasted_content\b([^>]*)>(.*?)(?:</pasted_content\1>|\Z)", re.S)


def copied(transcript, lines, outside_tool, stamped, from_bus=lambda t: False):
    """Those of `lines` that share COPIED_WORDS words in a row with something this session got from outside.

    Outside is: the result of a tool `outside_tool(name)` names or of a helper, a message another session, a routine
    or a helper sent, text the person pasted (they brought it, someone else may have written it), and a note read
    that `stamped(text)` says holds outside text. What the person typed themselves is theirs, also when someone
    quoted it back; so is what the session had written before it came from outside. Reads the session's own
    transcript and stores nothing. Raises when it can't look."""
    want, at = {}, []
    for i, l in enumerate(lines):
        at += [(w, i) for w in re.findall(r"\w+", plain(l).casefold())]
    for k in range(len(at) - COPIED_WORDS + 1):
        want.setdefault(" ".join(w for w, _ in at[k:k + COPIED_WORDS]), at[k][1])
    if not want:
        return []
    if not transcript:
        raise LookupError("no transcript")
    found, typed, ids, last, n, folder = {}, set(), set(), None, 0, os.path.splitext(os.path.abspath(transcript))[0]
    tool = re.compile(rb'"name":\s*"(Web[^"]+|mcp__[^"]+|%s)"' % "|".join(sorted(HELPERS)).encode())

    def got(text):
        for k in runs(text) & want.keys():
            found.setdefault(k, n)

    def close(prompt, outside):
        if not prompt:
            return
        for m in PASTE.finditer(prompt):
            got(m.group(2))
        prompt = PASTE.sub("\n", prompt)
        mine = runs(prompt) & want.keys()
        if outside or (mine and from_bus(prompt)):
            got(prompt)
        else:
            typed.update(mine)

    with open(transcript, "rb") as f:
        for n, raw in enumerate(f):
            if b'"tool_use"' in raw and (tool.search(raw) or b"bus-payloads" in raw):
                r = json.loads(raw)
                for b in (r.get("message") or {}).get("content") or [] if r.get("type") == "assistant" else []:
                    if isinstance(b, dict) and b.get("type") == "tool_use" and (
                            b.get("name") in HELPERS or outside_tool(b.get("name") or "") or "bus-payloads" in json.dumps(b.get("input"))):
                        ids.add(b.get("id"))
            elif b'"tool_result"' in raw:
                m = re.search(rb'"tool_use_id":\s*"([^"]+)"', raw)
                mine = bool(m) and m.group(1).decode() in ids
                if not mine and b"provenance: external" not in raw:
                    continue
                r = json.loads(raw)
                if r.get("type") != "user":
                    continue
                if mine:
                    for b in r["message"].get("content") or []:
                        for t in texts(b.get("content")) if isinstance(b, dict) and b.get("type") == "tool_result" else ():
                            s = SAVED.search(t) if "persisted-output" in t else None
                            if s:                       # a long result is kept in a file beside the transcript
                                if not os.path.abspath(s.group(1)).startswith(folder + os.sep):
                                    raise LookupError("a result was saved elsewhere")
                                with open(s.group(1), encoding="utf-8", errors="replace") as g:
                                    t = g.read()
                            got(t)
                else:
                    res = r.get("toolUseResult")
                    note = res.get("file") if isinstance(res, dict) else None
                    if isinstance(note, dict) and stamped(str(note.get("content", ""))) and \
                            "soul-" not in os.path.basename(str(note.get("filePath", ""))).lower():
                        got(str(note["content"]))
            elif b'"type":"user"' in raw or b'"type": "user"' in raw:
                r = json.loads(raw)
                c = (r.get("message") or {}).get("content") if r.get("type") == "user" else None
                if c is None or r.get("isCompactSummary"):
                    continue
                close(last, False)
                kind = (r.get("origin") or {}).get("kind") if isinstance(r.get("origin"), dict) else None
                last = "\n".join(texts(c))
                if kind in ("peer", "task-notification"):
                    close(last, True)
                if kind != "human":
                    last = None
            elif b'"queued_command"' in raw and b'"attachment"' in raw:      # what arrives in the middle of a turn
                a = json.loads(raw).get("attachment")
                if isinstance(a, dict) and a.get("type") == "queued_command":
                    o = a.get("origin")
                    kind = o.get("kind") if isinstance(o, dict) else a.get("commandMode")
                    close("\n".join(texts(a.get("prompt"))), kind not in ("human", "prompt"))
            elif last and BUS_LABEL in raw and b'"attachment"' in raw:
                close(last, True)
                last = None
    close(last, False)
    left = {k: at for k, at in found.items() if k not in typed}
    if left:                                    # rare: look again, for what the session wrote before it came in
        some = [max(re.findall(r"[a-z]+", k) or [""], key=len).encode() for k in left]
        with open(transcript, "rb") as f:
            for n, raw in enumerate(f):
                if n >= max(left.values(), default=0):
                    break
                if b'"assistant"' not in raw or not any(w in raw.lower() for w in some):
                    continue
                r = json.loads(raw)
                if r.get("type") != "assistant":
                    continue
                for b in (r.get("message") or {}).get("content") or []:
                    if isinstance(b, dict) and b.get("type") in ("text", "tool_use"):
                        ti = b.get("input") if isinstance(b.get("input"), dict) else {}
                        own = runs("\n".join([str(b.get("text", ""))] + [v for v in ti.values() if isinstance(v, str)]))
                        left = {k: at for k, at in left.items() if not (k in own and n < at)}
    return [lines[i] for i in sorted({want[k] for k in left})]


def body(text):
    return re.sub(r"\A---\n[\s\S]*?\n---\n", "", text, count=1).strip()


def listed(root, name):
    """Does USER.md § Identity list this name? None when that can't be read."""
    state = FLOOR._sibling("setup-state")
    names = state.identity_rows(read(os.path.join(root, "USER.md"))) if state else None
    return None if names is None else name.casefold() in [n.casefold() for n in names]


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
    if FIRST_LINE in read(path):
        out.append("note: your first line is still missing: write it at this close, in your own voice, in the place "
                   "that is waiting for it")
    if not noted:
        out.append("note: add %s to `started:` on the Soul line of USER.md § Settings" % me)
    return out + ['waiting: "%s" (note of %s): show it word for word, add it only on a yes' % (t, d) for d, t in waiting(root, me)]


def check(root=ROOT):
    folder = os.path.join(root, "vault", "00 - notes", "context", "observed")
    out, pages = [], 0
    for fn in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        name = owner(os.path.join(folder, fn), root)
        if name is None:
            continue
        pages += 1
        text = body(read(os.path.join(folder, fn)))
        if len(text) > LIMIT:
            out.append("%s: %d of %d characters" % (fn, len(text), LIMIT))
        if listed(root, name) is False:
            out.append("%s: no row in USER.md § Identity has this name, so no session reads it" % fn)
        for l in text.split("\n"):
            what = flagged(l, root)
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
