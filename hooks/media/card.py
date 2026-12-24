#!/usr/bin/env python3
"""card.py: the parts of /aios:card that must not be left to judgment (#653).

A card is a board: one folder under ~/.aios/boards/ that the AIOS App shows in its sidebar. How a card is
made (size, themes, what the viewer allows) is the `boards` skill's, and only there. This script finds the
cards, writes one whole, records what keeps it up to date, and removes exactly the one that was chosen.

USAGE
  card.py list [--json]                       every card: title, last update, what updates it
  card.py put NAME --page FILE --title T --valid-for SECONDS [--icon I] --new     a card that isn't there yet
  card.py put NAME --page FILE [--title T] [--valid-for SECONDS] [--icon I]       the page of one that is
  card.py keep NAME --with today,close-day --how "what it shows, and from where"  those commands refresh it
  card.py keep NAME --nothing                 they stop
  card.py remove NAME [--yes]                 without --yes it says what would go, and changes nothing

`keep` writes one marked line under `### /{command}` in USER.md § Command personalizations, which that
command reads every time. `keep --nothing` and `remove` take back exactly those lines.
A page with a script, a link, a form or anything loaded from the internet is refused here, because the App
would show it blank or dead. The avatar's card is never touched: it has a command of its own.
Exit: 0 done · 1 refused, with the reason, and nothing changed · 2 bad arguments.
Env: AIOS_ROOT (vault), AIOS_BOARDS_DIR, AIOS_SURFACES_DIR.
"""
import argparse
import datetime as dt
import html.parser
import json
import os
import re
import shutil
import stat
import sys
import tempfile
import time
import unicodedata

if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    sys.stderr.reconfigure(encoding="utf-8")

HERE = os.path.dirname(os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__))
ROOT = os.environ.get("AIOS_ROOT") or os.path.dirname(os.path.dirname(HERE))
HOME = os.path.expanduser("~")
BOARDS = os.environ.get("AIOS_BOARDS_DIR") or os.path.join(HOME, ".aios", "boards")
SURFACES = os.environ.get("AIOS_SURFACES_DIR") or os.path.join(HOME, ".aios", "surfaces")
USER_MD = os.path.join(ROOT, "USER.md")
KEEPERS = ("today", "close-day", "close-session", "7plan")
NEW_NAME = re.compile(r"^[a-z0-9]+(-[a-z0-9]+){0,4}$")
RESERVED = re.compile(r"^(con|prn|aux|nul|com[0-9]|lpt[0-9])$")       # names Windows keeps for devices
NO_OVERRIDES = "No overrides \u2014 use default behavior."
MAX_PAGE = 512 * 1024


class Refused(Exception):
    pass


def plain(text, what, limit):
    text = (text or "").strip()
    if not text or len(text) > limit or any(unicodedata.category(c) in ("Cc", "Cf", "Zl", "Zp") for c in text):
        raise Refused("%s must be one line of 1 to %d characters" % (what, limit))
    return text


def folder(name):
    """The folder of a card that exists. The name must be one the folder itself lists, so it is never a path."""
    path = os.path.join(BOARDS, name)
    if name.startswith(".") or not os.path.isdir(BOARDS) or name not in os.listdir(BOARDS):
        raise Refused("there is no card named '%s'" % name)
    if os.path.islink(path) or not os.path.isdir(path):
        raise Refused("'%s' is not a card's own folder, so it is left alone" % name)
    if meta(path).get("kind") == "avatar":
        raise Refused("'%s' is the avatar's card, which has a command of its own" % name)
    return path


def meta(path):
    try:
        with open(os.path.join(path, "board.json"), encoding="utf-8") as fh:
            d = json.load(fh)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def write_whole(path, data, mode=0o644):
    """The App never reads a half-written file: a private file beside it, then a rename."""
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".tmp-")
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


class Page(html.parser.HTMLParser):
    DEAD = {"script", "iframe", "object", "embed", "form", "input", "button", "select", "textarea", "a", "link", "base"}

    def __init__(self):
        super().__init__()
        self.found, self.text, self.charset, self.style = [], False, False, False

    def handle_starttag(self, tag, attrs):
        self.style = tag == "style"
        if tag in self.DEAD:
            self.found.append("<%s>" % tag)
        for k, v in attrs:
            v = (v or "").strip()
            if k.startswith("on"):
                self.found.append("%s=" % k)
            elif k in ("src", "href", "xlink:href", "srcset", "poster", "data") and tag not in self.DEAD \
                    and not re.match(r"(?i)#|data:image/(png|jpeg|gif|webp);", v):
                self.found.append('%s="%s"' % (k, v[:40]))
            elif k == "style":
                self.css(v)
        if tag == "meta" and dict(attrs).get("charset"):
            self.charset = True

    def handle_endtag(self, tag):
        self.style = False

    def handle_data(self, data):
        if self.style:
            self.css(data)
        elif data.strip():
            self.text = True

    def css(self, text):
        if "@import" in text.lower():
            self.found.append("@import")
        for u in re.findall(r"(?i)url\(\s*['\"]?([^)'\"]*)", text):
            if not re.match(r"(?i)#|data:image/", u):
                self.found.append("url(%s)" % u[:40])


def read_page(path):
    try:
        raw = open(path, "rb").read(MAX_PAGE + 1)
        text = raw.decode("utf-8")
    except (OSError, UnicodeDecodeError) as e:
        raise Refused("the page can't be read as UTF-8 text: %s" % e)
    if len(raw) > MAX_PAGE:
        raise Refused("the page is over %d KB; a card is a few lines" % (MAX_PAGE // 1024))
    p = Page()
    p.feed(text)
    p.close()
    if p.found:
        raise Refused("the App shows a card as something to read, so this would be blank or dead: %s"
                      % ", ".join(sorted(set(p.found))[:6]))
    if not p.charset:
        raise Refused('the page lacks <meta charset="utf-8">, so accents could come out wrong')
    if not p.text:
        raise Refused("the page has nothing to read on it")
    return raw


# ── what keeps a card up to date: marked lines in USER.md ──────────────────────────────────────
def user_text():
    try:
        with open(USER_MD, encoding="utf-8", newline="") as fh:
            return fh.read()
    except FileNotFoundError:
        return None


def write_user(text):
    """USER.md is the person's: the real file is written, a link to it stays a link, and its mode stays."""
    path = os.path.realpath(USER_MD)
    write_whole(path, text.encode("utf-8"), stat.S_IMODE(os.stat(path).st_mode))


def title_of(m, name):
    """The title on one line, whatever another tool wrote in board.json."""
    t = m.get("title") if isinstance(m.get("title"), str) else ""
    t = "".join(" " if unicodedata.category(c) in ("Cc", "Zl", "Zp") else c for c in t)
    return " ".join(t.split())[:80] or name


def mark(name):
    return "<!-- card:%s -->" % name


def kept_by(name, text=None):
    text = user_text() if text is None else text
    out, section = [], None
    for l in (text or "").splitlines():
        m = re.match(r"### /(\S+)", l)
        section = m.group(1) if m else (None if re.match(r"##? ", l) else section)
        if section and l.rstrip().endswith(mark(name)):
            out.append(section)
    return out


def without(text, name):
    """USER.md with this card's lines gone, and the template's sentence back where nothing is left."""
    for cmd in set(kept_by(name, text)):
        head, body, rest = section_of(text, cmd)
        lines = body.splitlines(keepends=True)
        ours = [i for i, l in enumerate(lines) if l.rstrip().endswith(mark(name))]
        if not any(l.strip() for i, l in enumerate(lines) if i not in ours):
            lines[ours[0]] = NO_OVERRIDES + ending(lines[ours[0]])
            ours = ours[1:]
        for i in reversed(ours):
            if i and not ending(lines[i]):          # the file had no final newline: neither does it now
                lines[i - 1] = lines[i - 1][:len(lines[i - 1]) - len(ending(lines[i - 1]))]
            del lines[i]
        text = head + "".join(lines) + rest
    return text


def ending(line):
    return line[len(line.rstrip("\r\n")):]


def section_of(text, cmd):
    m = re.search(r"(?m)^### /%s[ \t]*\r?\n" % re.escape(cmd), text)
    if not m:
        return None
    end = re.search(r"(?m)^#{1,3} ", text[m.end():])
    cut = m.end() + end.start() if end else len(text)
    return text[:m.end()], text[m.end():cut], text[cut:]


def with_line(text, cmd, line):
    nl = "\r\n" if "\r\n" in text else "\n"
    if section_of(text, cmd) is None:
        m = re.search(r"(?m)^## Command personalizations[ \t]*\r?\n", text)
        if not m:
            raise Refused("USER.md has no '## Command personalizations' section to write it in")
        end = re.search(r"(?m)^##? ", text[m.end():])
        cut = m.end() + end.start() if end else len(text)
        text = text[:cut].rstrip("\r\n") + nl + nl + "### /%s" % cmd + nl + nl + text[cut:]
    head, body, rest = section_of(text, cmd)
    lines = body.splitlines(keepends=True)
    said = [i for i, l in enumerate(lines) if l.strip() == NO_OVERRIDES]
    full = [i for i, l in enumerate(lines) if l.strip()]
    if said:                                        # in place of the template's sentence
        lines[said[0]] = line + ending(lines[said[0]])
    elif full:                                      # right after the last thing written there
        last = full[-1]
        end = ending(lines[last])
        lines[last] = lines[last][:len(lines[last]) - len(end)] + (end or nl)
        lines.insert(last + 1, line + end)
    else:
        lines = [nl, line + nl] + (lines or [nl])
    return head + "".join(lines) + rest


def other_writers(name):
    """Scripts of the person's own that name this card's folder: removing the card would not stop them."""
    out, base = [], os.path.join(ROOT, "hooks", "custom")
    word = re.compile(r"(?<![\w-])%s(?![\w-])" % re.escape(name))
    for d, dirs, files in os.walk(base):
        dirs[:] = [x for x in dirs if not x.startswith((".", "__"))]
        for f in sorted(files):
            if f.endswith((".py", ".sh", ".ps1", ".js", ".mjs")):
                try:
                    s = open(os.path.join(d, f), encoding="utf-8", errors="replace").read()
                except OSError:
                    continue
                if "boards" in s and word.search(s):
                    out.append(os.path.relpath(os.path.join(d, f), ROOT).replace(os.sep, "/"))
    return out


def app_running():
    sys.path.insert(0, os.path.join(os.path.dirname(HERE), "claude-identity"))
    try:
        from _fs import pid_alive
        with open(os.path.join(SURFACES, "app.json"), encoding="utf-8") as fh:
            return bool(pid_alive(int(json.load(fh)["pid"])))
    except (ImportError, OSError, ValueError, KeyError, TypeError):
        return False


def cards():
    out, text = [], user_text() or ""
    for name in sorted(os.listdir(BOARDS)) if os.path.isdir(BOARDS) else []:
        path = os.path.join(BOARDS, name)
        page = os.path.join(path, "index.html")
        if name.startswith(".") or not os.path.isfile(page):
            continue
        m, at = meta(path), os.path.getmtime(page)
        valid = m.get("valid_for") if isinstance(m.get("valid_for"), (int, float)) else 3600
        out.append({"name": name, "title": title_of(m, name),
                    "updated": dt.datetime.fromtimestamp(at).astimezone().isoformat(timespec="minutes"),
                    "says_no_update": time.time() - at > valid, "avatar": m.get("kind") == "avatar",
                    "kept_by": kept_by(name, text), "other_writers": other_writers(name)})
    return out


def do_list(a):
    found = cards()
    if a.json:
        print(json.dumps({"cards": found, "app_running": app_running()}, ensure_ascii=False, indent=2))
        return
    for c in found:
        print("%s: \"%s\", updated %s%s; kept up to date by: %s" % (
            c["name"], c["title"], c["updated"], " (the card says it has no update)" if c["says_no_update"] else "",
            ", ".join(["/" + k for k in c["kept_by"]] + c["other_writers"]) or "nothing"))
    if not found:
        print("no cards yet")


def do_put(a):
    if a.new:
        if not NEW_NAME.match(a.name) or len(a.name) > 40 or RESERVED.match(a.name.split("-")[0]):
            raise Refused("a new card's name is lowercase words joined by hyphens, five at most")
        if a.title is None or a.valid_for is None:
            raise Refused("a new card needs --title and --valid-for")
        path = os.path.join(BOARDS, a.name)
        if os.path.lexists(path):
            raise Refused("there is already a card named '%s'; pick another name, or change that one on purpose" % a.name)
        m = {}
    else:
        path = folder(a.name)
        m = meta(path)
    raw = read_page(a.page)
    if a.title is not None:
        m["title"] = plain(a.title, "the title", 40)
    if a.valid_for is not None:
        if not 60 <= a.valid_for <= 366 * 86400:
            raise Refused("--valid-for is in seconds, from a minute to a year")
        m["valid_for"] = a.valid_for
    if a.icon is not None:
        if not re.match(r"^[A-Za-z]{1,30}$", a.icon):
            raise Refused("the icon is a name made of letters")
        m["icon"] = a.icon
    os.makedirs(path, exist_ok=True)
    write_whole(os.path.join(path, "board.json"), json.dumps(m, ensure_ascii=False).encode("utf-8"))
    write_whole(os.path.join(path, "index.html"), raw)
    print("ok: \"%s\" is written." % m.get("title", a.name) + (
        " The App shows it within about 15 seconds." if app_running()
        else " The App isn't running on this computer, so it shows when the App opens."))


def do_keep(a):
    path = folder(a.name)
    text = user_text()
    if text is None:
        raise Refused("there is no USER.md to write it in")
    new = without(text, a.name)
    cmds = []
    if not a.nothing:
        cmds = [c.strip().lstrip("/") for c in (a.with_ or "").split(",") if c.strip()]
        if not cmds or [c for c in cmds if c not in KEEPERS]:
            raise Refused("--with takes one or more of: %s" % ", ".join(KEEPERS))
        how = plain(a.how, "--how", 500)
        if "<!--" in how or "-->" in how:
            raise Refused("--how can't hold a comment mark")
        plain(a.name, "the card's name", 100)
        title = title_of(meta(path), a.name)
        for c in cmds:
            new = with_line(new, c, '- **Sidebar card "%s".** Only on a computer where `~/aios/hooks/media/card.py list` names `%s`; '
                            'elsewhere skip this without a word. At the end, refresh it: %s Keep the page it has and change only the '
                            'information and the time, then write it with `~/aios/hooks/media/card.py put %s`, run the way `/aios:card` runs it. If that fails, say so in '
                            'one line and go on. %s' % (title, a.name, how if how.endswith(".") else how + ".", a.name, mark(a.name)))
    if new != text:
        write_user(new)
    print("ok: kept up to date by %s." % ", ".join("/" + c for c in cmds) if cmds else "ok: nothing updates it now.")


def do_remove(a):
    path = folder(a.name)
    c = [x for x in cards() if x["name"] == a.name]
    kept, others = kept_by(a.name), other_writers(a.name)
    title = c[0]["title"] if c else a.name
    if kept:
        print("  it is refreshed by %s: that stops too" % ", ".join("/" + k for k in kept))
    for o in others:
        print("  %s also names it: if that script writes this card, it comes back until the script stops" % o)
    if not a.yes:
        raise Refused("removing \"%s\" needs --yes, the person's yes to exactly this card; nothing changed" % title)
    text = user_text()
    if text is not None and kept:
        write_user(without(text, a.name))
    shutil.rmtree(path)
    print("ok: \"%s\" is gone." % title)


def main(argv):
    ap = argparse.ArgumentParser(prog="card.py", description="Find, write, keep up to date and remove sidebar cards.")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("list"); p.add_argument("--json", action="store_true"); p.set_defaults(f=do_list)
    p = sub.add_parser("put"); p.add_argument("name"); p.add_argument("--page", required=True); p.add_argument("--title")
    p.add_argument("--valid-for", type=int); p.add_argument("--icon"); p.add_argument("--new", action="store_true"); p.set_defaults(f=do_put)
    p = sub.add_parser("keep"); p.add_argument("name"); g = p.add_mutually_exclusive_group(required=True)
    g.add_argument("--with", dest="with_"); g.add_argument("--nothing", action="store_true"); p.add_argument("--how"); p.set_defaults(f=do_keep)
    p = sub.add_parser("remove"); p.add_argument("name"); p.add_argument("--yes", action="store_true"); p.set_defaults(f=do_remove)
    a = ap.parse_args(argv)
    try:
        a.f(a)
    except Refused as e:
        print("refused: %s" % e)
        return 1
    except PermissionError as e:
        print("refused: this session may not write there (%s); nothing else was changed" % e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
