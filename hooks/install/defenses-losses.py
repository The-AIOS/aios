#!/usr/bin/env python3
"""defenses-losses.py: what THIS person loses while their defenses are Raised, looked up on this computer (#346).

Loaded by `defenses.py --check --losses`; it has no command line of its own. It only reads, starts nothing but
`crontab -l`, prints no key, address or file content, and returns names and plain sentences:

  stops     what stops working, each {"kind", "names", "say"}; the tools also carry "groups", names by kind
  keeps     what carries on, one sentence each
  unclear   what could not be looked at or told apart, one sentence each. Never dropped: a silence here would
            read as "it keeps working"

WHY A LOOKUP. Raised keeps commands off the internet and away from saved sign-ins. What that costs depends on
what a person connected and added, so a fixed list is wrong for everyone: it names tools they don't have and
misses the ones they do. Connectors and Claude Code hooks run outside the sandbox and are not commands.

HOW A TOOL IS JUDGED. By known signs in its files (a download command, a web library, a hidden file's name). A
sign means "may stop"; no sign proves nothing, and `unclear` always says so.
"""
import importlib.util
import json
import os
import plistlib
import re
import stat
import subprocess
import sys

SHOWN = 3                         # names per sentence, the daily plan's apart; `names` always holds all of them
MAX_FILES, MAX_BYTES = 300, 300_000
SKIP_DIRS = {"node_modules", ".git", "__pycache__", "venv", ".venv", "tests", "test", "dist", "build"}
SHELL = {"", ".sh", ".bash", ".zsh"}
CODE = {".py", ".sh", ".bash", ".zsh", ".js", ".mjs", ".cjs", ".ts", ".tsx", ".rb", ".ps1", ".pl"}
WORD = r"(?<![\w./$-])(?:%s)(?=[ \t]+[^\s]|[\"']\s*[,\]])"      # with an argument, or an item of a command list: never a bare mention
NETWORK = re.compile("|".join([
    WORD % "curl|wget|ssh|scp|sftp|gh|yt-dlp|npx|uvx|aws|gcloud|vercel|railway|wrangler|Invoke-WebRequest|Invoke-RestMethod|iwr|irm",
    r"(?<![\w./-])git[\s\"',]+(?:-C[\s\"',]+\S+\s+)?(?:push|pull|fetch|clone|ls-remote)\b",
    r"\burllib\.request\b|\bhttp\.client\b|\brequests\.(?:get|post|put|patch|delete|head|request|Session)\b",
    r"^\s*(?:import|from)\s+(?:requests|httpx|aiohttp|websockets?|smtplib|imaplib|boto3|openai|anthropic|googleapiclient|playwright|yt_dlp)\b",
    r"(?<![\w.])fetch\(|\baxios\b|\bnode-fetch\b|\bhttps?\.(?:get|request)\(|\bnew WebSocket\(",
    r"^#\s*dependencies\s*=\s*\[\s*(?:\"|'|$)",          # a script that downloads its own packages when it runs
]), re.M)
INSTALLS = re.compile(r"^\s*(?:sudo\s+)?(?:pip3?|npm|pnpm|yarn|brew|uv)\s+(?:install|add|ci|sync|pip)\b", re.M)   # shell only: elsewhere it is advice
STARTS_CLAUDE = re.compile(r"(?<![\w.-])claude[\"']?[ \t,]+[^\n]*?(?<![\w-])(?:-p|--print|--remote-control)\b|(?<![\w.-])spawn[ \t]+[a-z][\w-]*[ \t]+[\"']")


def name_ok(n):
    """A name fit to print: a folder can be called anything, and this text reaches a session."""
    return re.sub(r"[^\w .@+&()-]", "", n).strip()[:60]


def listed(names, limit=SHOWN, word="and"):
    shown, rest = names[:limit], len(names) - (limit or len(names))
    if rest > 0:
        return "%s %s %d more" % (", ".join(shown), word, rest)
    return ", ".join(shown[:-1]) + " %s " % word + shown[-1] if len(shown) > 1 else "".join(shown)


def state(path):
    """here | hidden | absent. A sandbox hides a file by refusing it (macOS) or by putting a device over it
    (Linux), and a plain exists() calls both of them absent."""
    try:
        return "hidden" if stat.S_ISCHR(os.stat(path).st_mode) else "here"
    except FileNotFoundError:
        return "absent"
    except NotADirectoryError:
        return "absent"
    except OSError:
        return "hidden"


def ordinary(path):
    """A real file. Opening a pipe waits for whoever writes to it, which can be forever."""
    return stat.S_ISREG(os.stat(path).st_mode)


def read(path, limit=MAX_BYTES):
    try:
        if not ordinary(path):
            return None
        if os.path.getsize(path) > limit:
            return ""
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return None


class Lookup:
    def __init__(self, sw):
        self.sw, self.root, self.home, self.claude = sw, sw.ROOT, sw.HOME, sw.CLAUDE
        self.stops, self.keeps, self.unclear = [], [], []
        hidden = sw.raised(connectors=False)["lists"]["sandbox.filesystem.denyRead"]
        # As a script would spell it: the last two parts for a nested path, the name for one in the home folder.
        marks = {"/".join(p.rstrip("*").rstrip("/").split("/")[-2:]).lstrip("~/") for p in hidden}
        self.hidden = re.compile("|".join(re.escape(m) for m in sorted(marks) if len(m) > 6))
        self.companies = self.trackers()

    def stop(self, kind, names, say, **more):
        if names:
            self.stops.append(dict({"kind": kind, "names": names, "say": say}, **more))

    def ls(self, *parts):
        d = os.path.join(*parts)
        try:
            return [(n, os.path.join(d, n)) for n in sorted(os.listdir(d)) if not n.startswith((".", "_"))]
        except FileNotFoundError:
            return []
        except OSError:
            self.unclear.append("I couldn't look inside %s." % (name_ok(os.path.basename(d)) or "one of your folders"))
            return []

    # ── what USER.md says is connected ──────────────────────────────────────────────────────────────
    def loader(self):
        """The daily plan's own reader of USER.md, so this names exactly the sources it would load."""
        path = os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "pipeline", "pipeline-executor.py")
        spec = importlib.util.spec_from_file_location("aios_pipeline_executor", path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        mod.SOURCES_PATH = type(mod.SOURCES_PATH)(self.root) / "USER.md"
        mod.log = lambda msg: None                       # its log is a write; this only reads
        return mod

    def user_md(self):
        text = read(os.path.join(self.root, "USER.md"), 5_000_000)
        if text is None:
            self.unclear.append("I couldn't read your USER.md, so I don't know which calendars, computers or folders you use.")
            return
        try:
            mod = self.loader()
            src = mod.parse_sources()
        except Exception:                                # a reader that fails must not read as "nothing connected"
            self.unclear.append("I couldn't tell what your daily plan reads.")
            return
        on = src["configured"]
        names = [label for key, label in (("calendar", "your calendar"), ("calendar-personal", "your personal calendar"),
                                          ("tasks", "your task list"), ("slack", "your Slack messages")) if key in on]
        names += ["your %s calendar" % name_ok(label) for label, _email in src.get("google_accounts_extra", [])]
        self.stop("daily_plan", names, "Your morning plan and evening review come without %s." % listed(names, None))
        self.computers(mod, text)
        self.folders(text)

    def section(self, text, title):
        m = re.search(r"^##+ %s[^\n]*\n(.*?)(?=^## |\Z)" % re.escape(title), text, re.M | re.S)
        return m.group(1) if m else ""

    def computers(self, mod, text):
        body = self.section(text, "Remote machines")
        # The template's example is a code block, whose lines look like the person's own once inside it.
        body = re.sub(r"(EXAMPLE ONLY[^\n]*\n(?:(?!```)[^\n]*\n)*?)```.*?```", r"\1", body, count=1, flags=re.S)
        lines = [l for l in mod._operator_lines(body) if l.strip() not in ("---", "```")]
        hosts = []
        for l in lines:
            for h in re.findall(r"(?:^|`)\s*ssh\s+(?:-\w+\s+)*([A-Za-z0-9][\w.@-]*)", l):
                h = name_ok(h.split("@")[-1])
                if h and h not in hosts:
                    hosts.append(h)
        if hosts:
            self.stop("computers", hosts, "Commands can't reach your other computers: %s." % listed(hosts))
        elif lines:
            self.stop("computers", ["the computers in your USER.md"], "Commands can't reach your other computers.")

    def folders(self, text):
        """Folders outside the AIOS that the person's own notes name: commands started here can't save there."""
        rows = re.findall(r"`((?:~|/)[^`]+)`", self.section(text, "Sources"))
        for _n, p in self.ls(self.root, "vault", "00 - notes", "projects"):
            if p.endswith(".md"):
                for line in (read(p) or "").splitlines():
                    if re.match(r"\|\s*\**(?:Code|Drive)\**\s*\|", line):
                        rows += re.findall(r"`((?:~|/)[^`]+)`", line)
        inside, names = os.path.realpath(self.root), []
        for r in rows:
            p = os.path.realpath(r.replace("~", self.home, 1) if r.startswith("~") else r)
            n = name_ok(os.path.basename(p))
            if os.path.isdir(p) and "/." not in p and p not in (inside, self.home) and not p.startswith(inside + os.sep) and n and n not in names:
                names.append(n)
        self.stop("folders", names, "In a session opened in your AIOS, commands can't save in your other folders: %s." % listed(names))

    # ── companies ───────────────────────────────────────────────────────────────────────────────────
    def trackers(self):
        found = {}
        for n, d in self.ls(self.root, "vault", "00 - notes", "context", "ventures"):
            if not os.path.isdir(d):
                continue
            try:
                marks = [f for f in os.listdir(d) if re.fullmatch(r"\..+-sync", f)]
            except OSError:
                self.unclear.append("I couldn't look at the company %s." % name_ok(n))
                continue
            for f in marks:
                body = read(os.path.join(d, f)) or ""
                found[f[1:-5]] = bool(re.search(r"^repo=\s*(?:git@|https?://|ssh://)", body, re.M))
        return found

    def company_updates(self):
        names = [name_ok(n) for n, by_git in sorted(self.companies.items()) if by_git and name_ok(n)]
        self.stop("companies", names, "New files from your companies wait until you lower your defenses: %s." % listed(names))
        other = [name_ok(n) for n, by_git in sorted(self.companies.items()) if not by_git and name_ok(n)]
        if other:
            self.unclear.append("I can't tell whether these companies still update: %s." % listed(other))

    # ── saved sign-ins and connectors ───────────────────────────────────────────────────────────────
    def sign_ins(self):
        at = lambda *p: os.path.join(self.home, *p)
        names = [label for label, path in (
            ("your GitHub sign-in", at(".config", "gh")), ("your NotebookLM sign-in", at(".notebooklm")),
            ("the keys you saved for your own scripts", at(".config", "aios-secrets")),
            ("your saved Claude accounts", at(".claude", "identities"))) if state(path) != "absent"]
        self.stop("sign_ins", names, "Commands can't use %s." % listed(names, word="or"))

    def connectors(self):
        if state(os.path.join(self.home, ".claude.json")) == "hidden":
            self.unclear.append("I can't list your connectors from here, because Raised hides that list from commands. Connectors aren't commands, so they carry on.")
            return
        names = sorted({name_ok(n) for n in self.sw.registered_servers()} - {""})
        if names:
            self.keeps.append("Your connectors, because they aren't commands: %s." % listed(names))

    # ── what the person added ───────────────────────────────────────────────────────────────────────
    def signs(self, path):
        """True if a sign is found, False if none is, None if something in it could not be read."""
        files, blind = [], False
        if os.path.isdir(path):
            for d, ds, fs in os.walk(path):
                ds[:] = sorted(x for x in ds if x not in SKIP_DIRS)
                files += [os.path.join(d, f) for f in sorted(fs)]
                if len(files) > MAX_FILES:
                    files, blind = files[:MAX_FILES], True
                    break
        else:
            files = [path]
        for f in files:
            ext = os.path.splitext(f)[1].lower()
            if ext and ext not in CODE and ext != ".md":
                continue
            text = read(f)
            if text is None:
                blind = True
            elif not text and state(f) == "here" and os.path.getsize(f) > MAX_BYTES:
                blind = True
            if not text or (not ext and not text.startswith("#!")):
                continue
            if ext == ".md":                             # instructions: only what they give as a command
                text = "\n".join(re.findall(r"^```(?:bash|sh|zsh|shell|console|powershell)?\s*\n(.*?)^```", text, re.M | re.S)
                                 + re.findall(r"`([^`\n]+)`", text))
            else:
                text = re.sub(r"^\s*(?://|#(?!\s*dependencies)).*$", "", text, flags=re.M)
            if NETWORK.search(text) or self.hidden.search(text) or (ext in SHELL and INSTALLS.search(text)):
                return True
        return None if blind else False

    def added(self):
        """(kind, name, path) for everything here that did not ship with the AIOS."""
        own = ["custom"] + sorted(self.companies)
        for layer, kind in (("skills", "skills"), ("agents", "agents"), ("plugins", "plugins"), ("hooks", "scripts")):
            for ns in own:
                items = self.ls(self.root, layer, ns)
                if layer == "agents":                    # a company groups its agents in folders
                    items = [i for n, p in items for i in (self.ls(p) if os.path.isdir(p) else [(n, p)]) if i[0].endswith(".md")]
                for n, p in items:
                    if os.path.isdir(p) or os.path.splitext(p)[1].lower() in CODE | {".md"} and n != "README.md":
                        yield kind, os.path.splitext(n)[0] if os.path.isfile(p) else n, p
        for n, p in self.ls(self.root, "plugins", "aios", "commands", "custom"):
            yield "commands", os.path.splitext(n)[0], p
        inside = os.path.realpath(self.root) + os.sep
        for n, p in self.ls(self.claude, "skills"):
            if not os.path.realpath(p).startswith(inside) and os.path.exists(os.path.join(p, "SKILL.md")):
                yield "skills", n, p
        on = {}
        for f in (os.path.join(self.root, ".claude", "settings.json"), os.path.join(self.claude, "settings.json")):
            on.update(((self.sw.load_quiet(f) or {}).get("enabledPlugins")) or {})
        installed = (self.sw.load_quiet(os.path.join(self.claude, "plugins", "installed_plugins.json")) or {}).get("plugins") or {}
        for key, copies in sorted(installed.items()):
            n = key.split("@")[0]
            mine = any(os.path.isdir(os.path.join(self.root, "plugins", ns, n)) for ns in own + [""])
            if on.get(key) and not mine:                 # the AIOS's own and theirs are read from the AIOS folder
                for c in (copies if isinstance(copies, list) else [])[:1]:
                    if isinstance(c, dict) and c.get("installPath"):
                        yield "plugins", n, c["installPath"]

    def tools(self):
        hit, blind = {}, []
        for kind, n, p in self.added():
            n, found = name_ok(n), self.signs(p)
            if not n:                                    # nothing of the name is fit to print
                continue
            if found and n not in hit.setdefault(kind, []):
                hit[kind].append(n)
            elif found is None:
                blind.append(n)
        kinds = [k for k in ("skills", "agents", "plugins", "commands", "scripts") if hit.get(k)]
        counts = ["%d %s" % (len(hit[k]), k if len(hit[k]) > 1 else k[:-1]) for k in kinds]
        self.stop("tools", [n for k in kinds for n in hit[k]],
                  "Some tools you added may stop, in part or fully: %s. Ask me which." % listed(counts, None),
                  groups={k: hit[k] for k in kinds})
        if blind:
            self.unclear.append("I couldn't look through all of: %s." % listed(blind))

    # ── scheduled jobs ──────────────────────────────────────────────────────────────────────────────
    def jobs(self):
        """A scheduled job runs outside the sandbox, unless it starts Claude: that session is Raised too."""
        found = []
        def judge(name, words):
            text = " ".join(words)
            for w in words:                              # and the script it runs, one level down
                for part in re.findall(r"(?:~|\$HOME|/)[^\s\"';&|]+", w):
                    p = part.replace("$HOME", self.home).replace("~", self.home, 1)
                    if os.path.isfile(p) and os.path.splitext(p)[1].lower() in CODE | {""}:
                        text += "\n" + re.sub(r"^\s*#.*$", "", read(p, 100_000) or "", flags=re.M)
            if STARTS_CLAUDE.search(text) and name_ok(name):
                found.append(name_ok(name))
        if sys.platform == "darwin":
            for n, p in self.ls(self.home, "Library", "LaunchAgents"):
                if n.endswith(".plist"):
                    try:
                        if not ordinary(p):
                            raise OSError("not a file")
                        with open(p, "rb") as fh:
                            d = plistlib.load(fh)
                        judge(n[:-6], [str(a) for a in d.get("ProgramArguments") or [d.get("Program", "")]])
                    except Exception:
                        self.unclear.append("I couldn't read the scheduled job %s." % name_ok(n))
        if sys.platform == "win32":
            self.unclear.append("I didn't look at Windows Task Scheduler. A job there that starts Claude has the same limits.")
        else:
            try:
                r = subprocess.run(["crontab", "-l"], capture_output=True, text=True, timeout=5)
                for line in r.stdout.splitlines():
                    if line.strip() and not line.lstrip().startswith("#"):
                        judge("a job in your crontab", [line])
                if r.returncode and "no crontab" not in r.stderr.lower():
                    self.unclear.append("I couldn't read your scheduled jobs. One that starts Claude gets the same limits.")
            except FileNotFoundError:
                pass
            except (OSError, subprocess.SubprocessError):
                self.unclear.append("I couldn't read your scheduled jobs. One that starts Claude gets the same limits.")
        found = sorted(set(found))
        self.stop("jobs", found, "These scheduled jobs seem to start Claude, so they get the same limits: %s." % listed(found))
        self.keeps.append("Scheduled jobs that don't start Claude, and what your settings run by themselves.")

    def run(self):
        for step in (self.user_md, self.company_updates, self.tools, self.sign_ins, self.jobs, self.connectors):
            try:
                step()
            except Exception:                            # one failed look is said, and the rest still counts
                self.unclear.append("One of my checks didn't finish, so something may be missing from this list.")
        self.unclear.append("I may have missed something: a tool or a scheduled job I didn't recognize could stop too.")
        self.unclear = list(dict.fromkeys(self.unclear))
        return {"stops": self.stops, "keeps": self.keeps, "unclear": self.unclear}


def look(switch):
    """`switch` is the loaded defenses.py module, so both read the same folders and the same rules."""
    return Lookup(switch).run()
