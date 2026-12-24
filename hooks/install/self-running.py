#!/usr/bin/env python3
"""self-running.py: the framework files that run by themselves, and the updates held for them (#347).

WHY. /aios:update applies library code silently, on the reasoning that "the next caller picks up
the new code". For a script wired into Claude Code's settings (a hook, the status line) the next
caller is Claude Code itself, on the very next message: an update to it is code that runs on the
operator's machine with nothing shown. This lists that class from the LIVE settings at run time, so a
hook wired next month is covered the day it is wired, and records the scripts an unattended update
held back so /today and /close-day can say so.

Commands
  list      [--vault V] [--root R ...] [--settings F ...]
            Every framework file in the class: each file a settings command names under the vault,
            the vault's git hooks, MCP servers registered by a vault path, the AIOS's own installed
            scheduled jobs that run a framework file (launchd agents, systemd user units, Windows tasks),
            plus every file those load (imports, sourced or invoked scripts, a sibling script named
            by a path built in code), transitively.
  classify  --changed FILE [same options]
            The lines of FILE (changed paths, one per line) that are in the class.
  callers   --changed FILE [--vault V] [--settings F ...]
            For each path in FILE (files the update is about to delete, one per line), every place
            that still runs it: a settings command, a scheduled job (launchd agent, systemd user
            unit, crontab line, Windows task) or a script one of those runs outside the framework.
            One line each: `called<TAB>path<TAB>new path or -<TAB>where`. Exit 3 if a source cannot
            be read: then every path counts as still called (#330).
  hold      --upstream HASH PATH ...      Record PATHs as held by an unattended update.
  held                                    Print `update-held: none`, or one `update-held:` line per path.
  release                                 Forget the record (a run that applied or asked about them).

The class is decided by reading, never by running: nothing here executes a settings command.
A reference that cannot be resolved to one file is not guessed away; the file that holds it is
still in the class, so the set errs toward asking. A path outside the framework (a hook the
operator wrote under custom/, or anywhere else) is never listed: the update never touches it.

Paths are repo-relative, '/'-separated. Defaults: --vault ~/aios, --root the vault, settings files
the user's (CLAUDE_CONFIG_DIR or ~/.claude)/settings.json plus the vault's .claude/settings.json and
.claude/settings.local.json. Exit 0 always for held/list/classify (an unreadable settings file is
named on stderr and skipped: a missing file wires nothing), 2 on a usage error.
"""
import argparse
import html
import json
import os
import re
import sys
import time

if sys.platform == "win32":
    # newline: a shell step compares these lines, and a text stdout here would end each one with CRLF (#644).
    sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    sys.stderr.reconfigure(encoding="utf-8")

HELD_NAME = os.path.join(".aios-run", "update-held.json")
# Framework files only: what /aios:update can change. Tier-0 and operator-owned paths never count.
NOT_FRAMEWORK = re.compile(r"^(tests|\.github|vault|\.claude|\.aios-run)/|(^|/)custom/")


def settings_files(vault, extra):
    if extra:
        return extra
    cfg = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")
    return [os.path.join(cfg, "settings.json"),
            os.path.join(vault, ".claude", "settings.json"),
            os.path.join(vault, ".claude", "settings.local.json")]


class FailClosed(Exception):
    """The class cannot be known. The caller must hold everything it might contain, and say why."""


def commands(paths):
    """Every hook and status-line command in the given settings files. FAIL CLOSED (#452): a settings
    file that exists but cannot be read or parsed, or no settings file at all, raises FailClosed. It
    used to 'wire nothing', so a trailing comma in settings.json made a changed hook look unwired."""
    out, found = [], 0
    for p in paths:
        if not os.path.exists(p):
            continue
        found += 1
        try:
            with open(p, encoding="utf-8") as fh:
                s = json.load(fh)
        except (OSError, ValueError) as e:
            raise FailClosed("%s could not be read (%s)" % (p, e.__class__.__name__))
        if not isinstance(s, dict):
            raise FailClosed("%s is not a JSON object" % p)
        hooks = s.get("hooks")
        if isinstance(hooks, dict):
            for groups in hooks.values():
                for g in groups if isinstance(groups, list) else []:
                    for h in (g.get("hooks") if isinstance(g, dict) else None) or []:
                        if isinstance(h, dict) and isinstance(h.get("command"), str):
                            out.append(h["command"])
        sl = s.get("statusLine")
        if isinstance(sl, dict) and isinstance(sl.get("command"), str):
            out.append(sl["command"])
    if not found:
        raise FailClosed("no Claude Code settings file found (%s)" % ", ".join(paths))
    return out


# The spec that enforces the hold, and the classifier that decides it, are always in the class: an
# update that changed either could rewrite the hold in the same run that should apply it (#452).
ALWAYS = ("plugins/aios/commands/update.md", "hooks/install/self-running.py")
CODE_EXT = (".py", ".sh", ".ps1", ".js", ".mjs", ".cjs", ".ts")


def git_hook_seeds(vault, roots):
    """Every file in the vault's core.hooksPath: git runs them on every commit, the update's own included."""
    import subprocess
    try:
        r = subprocess.run(["git", "-C", vault, "config", "--get", "core.hooksPath"], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return set()
    hp = r.stdout.strip()
    if not hp:
        return set()
    hp = slashed(hp)
    if os.path.isabs(hp) or WIN_PATH.match(hp):
        rel = None
        for p in spellings(vault) | spellings(os.path.realpath(vault)):
            if find_prefix(hp.rstrip("/") + "/", p) == 0:
                rel = hp.rstrip("/")[len(p):]
                break
        if rel is None:
            return set()
    else:
        rel = hp.strip("/")
    out = set()
    for root in roots:
        d = os.path.join(root, rel)
        if os.path.isdir(d):
            for f in os.listdir(d):
                if os.path.isfile(os.path.join(d, f)):
                    out.add(rel + "/" + f)
    return out


def job_commands(vault):
    return [c for _, c in job_sources(vault)]


def job_sources(vault):
    """(where, command) for what the operator's installed scheduled jobs run (#502): every launchd agent in
    ~/Library/LaunchAgents, every systemd user unit, and on Windows every scheduled task, read by
    their program arguments as settings commands are read. Selected by what they run, never by
    their label: a legacy or hand-made job that runs a framework file counts (the caller keeps
    only the vault's framework files). Read, never run; a job that is not installed adds nothing."""
    home = os.path.expanduser("~")
    marks = [m.rstrip("/").encode() for m in prefixes(vault)] + [b"/aios/", b"\\aios\\"]
    out = []
    la = os.path.join(home, "Library", "LaunchAgents")
    if os.path.isdir(la):
        import plistlib
        for f in sorted(os.listdir(la)):
            if not f.endswith(".plist"):
                continue
            p = os.path.join(la, f)
            raw = b""
            try:
                with open(p, "rb") as fh:
                    raw = fh.read()
                d = plistlib.loads(raw)
            except Exception as e:
                # Another vendor's unreadable plist is not ours to judge; one that names the
                # framework is, and it cannot be known what it runs.
                if any(m and m in raw for m in marks):
                    raise FailClosed("%s could not be read (%s)" % (p, e.__class__.__name__))
                continue
            if not isinstance(d, dict):
                continue
            args = d.get("ProgramArguments") or ([d["Program"]] if d.get("Program") else [])
            out.append((p, " ".join('"%s"' % str(x).replace('"', "") for x in args) + " " + " ".join(str(x) for x in args)))
    sd = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(home, ".config"), "systemd", "user")
    if os.path.isdir(sd):
        for f in sorted(os.listdir(sd)):
            if not f.endswith(".service"):
                continue
            try:
                with open(os.path.join(sd, f), encoding="utf-8", errors="replace") as fh:
                    out += [(os.path.join(sd, f), l.split("=", 1)[1]) for l in fh if re.match(r"\s*Exec\w*=", l)]
            except OSError as e:
                raise FailClosed("%s could not be read (%s)" % (os.path.join(sd, f), e.__class__.__name__))
    if sys.platform == "win32":
        out += [("a Windows scheduled task", c) for c in windows_task_commands()]
    return out


def windows_task_commands():
    """Every scheduled task's <Command> and <Arguments>, from one `schtasks /Query /XML` (a read).
    FAIL CLOSED: a listing that cannot be read means the class cannot be known."""
    import subprocess
    try:
        r = subprocess.run(["schtasks", "/Query", "/XML", "ONE"], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise FailClosed("the scheduled tasks could not be listed (%s)" % e.__class__.__name__)
    if r.returncode != 0:
        raise FailClosed("the scheduled tasks could not be listed (schtasks exit %d)" % r.returncode)
    out = []
    for c, a in re.findall(r"<Command>(.*?)</Command>\s*(?:<Arguments>(.*?)</Arguments>)?", r.stdout, re.S):
        out.append(html.unescape(c) + " " + html.unescape(a or ""))
    return out


def crontab_lines():
    """The user's crontab, its comments dropped. No `crontab` program, or "no crontab for <user>"
    (its ordinary non-zero answer), is no jobs. FAIL CLOSED on anything else: a listing refused
    ("Operation not permitted" in a sandbox) or cut off says nothing about what cron runs."""
    if sys.platform == "win32":
        return []
    import subprocess
    try:
        r = subprocess.run(["crontab", "-l"], capture_output=True, text=True, timeout=30)
    except FileNotFoundError:
        return []
    except (OSError, subprocess.TimeoutExpired) as e:
        raise FailClosed("the crontab could not be listed (%s)" % e.__class__.__name__)
    if r.returncode != 0:
        if "no crontab" in (r.stderr or "").lower():
            return []
        raise FailClosed("the crontab could not be listed (crontab -l exit %d: %s)" % (r.returncode, (r.stderr or "").strip()[:120]))
    return [l for l in r.stdout.splitlines() if l.strip() and not l.lstrip().startswith("#")]


MOVED_TO = re.compile(r"Moved to (hooks/[a-z-]+/[^\s\"'`]+)")
SCRIPT_MAX = 1024 * 1024


def callers(vault, gone, settings):
    """For each repo-relative path in `gone` (files the update is about to delete), every place that
    still runs it (#330): a settings command, a scheduled job (launchd agent, systemd user unit,
    crontab line, Windows task), or a script one of those runs that is not a framework file (the
    operator's own, under custom/ or anywhere else). Read, never run. Returns sorted
    (path, new path or "-", where). A source that cannot be read raises FailClosed: the caller
    must then treat every path as still called."""
    pats = {g: re.compile(r"(?<![\w.-])" + re.escape(g).replace("/", r"[/\\]") + r"(?![\w.-])") for g in gone}
    # The same path built from its parts in code, each a string of its own: `ROOT / "hooks" / "clip"`,
    # `os.path.join(root, "hooks", "clip")`. Only whole adjacent parts count, so a path on the new
    # folder (`"hooks" / "media" / "clip"`) does not match.
    joined = {g: re.compile(r"(?<![\w./\\-])" + r"[\"']\s*[/,]\s*[\"']".join(re.escape(x) for x in g.split("/")) + r"(?=[\"'])")
              for g in gone if "/" in g}
    sources = [(p, c) for p in settings if os.path.exists(p) for c in commands([p])]
    sources += job_sources(vault) + [("crontab", l) for l in crontab_lines()]
    texts = list(sources)
    home = os.path.expanduser("~")
    seen = set()
    for where, cmd in sources:
        cands = set()
        for tok in TOKEN.findall(cmd) + [a or b for a, b in QUOTED.findall(cmd)]:
            t = tok.replace("${HOME}", home).replace("$HOME", home)
            t = os.path.expanduser(t)
            if os.path.isabs(t):
                cands.add(t)
        cands |= {os.path.join(vault, r) for r in named_in_command(cmd, vault) if NOT_FRAMEWORK.search(r)}
        for f in sorted(cands):
            real = os.path.realpath(f)
            if real in seen or not os.path.isfile(real):
                continue
            rel = os.path.relpath(real, os.path.realpath(vault)).replace(os.sep, "/")
            if not rel.startswith("../") and not NOT_FRAMEWORK.search(rel):
                continue   # a framework file: the update replaces it, and tests keep it off old paths
            seen.add(real)
            try:
                if os.path.getsize(real) > SCRIPT_MAX:
                    continue
                with open(real, encoding="utf-8", errors="replace") as fh:
                    texts.append(("%s (run by %s)" % (f, where), fh.read()))
            except OSError:
                continue
    out = set()
    for g, rx in pats.items():
        new = "-"
        try:
            with open(os.path.join(vault, g), encoding="utf-8", errors="replace") as fh:
                m = MOVED_TO.search(fh.read(4096))
                new = m.group(1) if m else "-"
        except OSError:
            pass
        for where, text in texts:
            if rx.search(slashed(text)) or rx.search(text) or (g in joined and joined[g].search(text)):
                out.add((g, new, where))
    return sorted(out)


def claude_json():
    cfg = os.environ.get("CLAUDE_CONFIG_DIR")
    if cfg and os.path.isfile(os.path.join(cfg, ".claude.json")):
        return os.path.join(cfg, ".claude.json")
    return os.path.join(os.path.expanduser("~"), ".claude.json")


def mcp_seeds(vault, roots):
    """The framework files a registered MCP server runs: each path its command or args name under the
    vault (a file, or every code file in a folder it names). Claude Code starts them every session."""
    servers = []
    for p in (claude_json(), os.path.join(vault, ".mcp.json")):
        if not os.path.exists(p):
            continue
        try:
            with open(p, encoding="utf-8") as fh:
                d = json.load(fh)
        except (OSError, ValueError) as e:
            raise FailClosed("%s could not be read (%s)" % (p, e.__class__.__name__))
        if not isinstance(d, dict):
            continue
        boxes = [d.get("mcpServers")] + [c.get("mcpServers") for c in (d.get("projects") or {}).values() if isinstance(c, dict)]
        for box in boxes:
            if isinstance(box, dict):
                servers += [v for v in box.values() if isinstance(v, dict)]
    out = set()
    for sv in servers:
        # Each part quoted: command and args are separate strings, and one may hold a space (#489).
        line = " ".join('"%s"' % str(x).replace('"', "") for x in [sv.get("command", "")] + list(sv.get("args") or []))
        for rel in named_in_command(line, vault):
            rel = rel.rstrip("/")
            # "vault" alone is the operator's notes (the Obsidian bridge names it); a venv or node_modules
            # is a dependency's interpreter, not framework code.
            if not rel or NOT_FRAMEWORK.search(rel + "/") or re.search(r"(^|/)(\.venv|node_modules)(/|$)", rel):
                continue
            for root in roots:
                full = os.path.join(root, rel)
                if os.path.isfile(full):
                    out.add(rel)
                elif os.path.isdir(full):
                    for dpath, dirs, files in os.walk(full):
                        dirs[:] = [x for x in dirs if x not in ("node_modules", ".venv", "__pycache__") and not x.startswith(".")]
                        for f in files:
                            if f.endswith(CODE_EXT):
                                out.add(os.path.relpath(os.path.join(dpath, f), root).replace(os.sep, "/"))
    return out


# A Windows absolute path, '/'-separated: C:/..., c:/..., or Git Bash's /c/... (#489).
WIN_PATH = re.compile(r"^(?:([A-Za-z]):|/([A-Za-z]))/")


def slashed(p):
    """'/'-separated. A command is read that way (named_in_command), so every spelling of the vault
    must be too: on Windows expanduser, abspath and realpath answer with '\\' and never matched (#489)."""
    return p.replace("\\", "/")


def spellings(v):
    """A root as a command may spell it. A Windows drive path also as its other drive-letter case and as
    Git Bash's /c/...; Windows paths match case-insensitively (find_prefix), as the filesystem does."""
    v = slashed(v).rstrip("/") + "/"
    m = WIN_PATH.match(v)
    if not m:
        return {v}
    rest = v[m.end():]
    d = (m.group(1) or m.group(2)).lower()
    return {d.upper() + ":/" + rest, d + ":/" + rest, "/" + d + "/" + rest}


def find_prefix(tok, p):
    """Where p starts in tok, or -1. Case-insensitive for a Windows path: C:/Users/Op/aios is c:/users/op/aios."""
    if WIN_PATH.match(p):
        return tok.lower().find(p.lower())
    return tok.find(p)


def prefixes(vault):
    """The spellings a command may use for the vault's root, every one '/'-separated."""
    home = slashed(os.path.expanduser("~")).rstrip("/")
    p = {"~/aios/", "$HOME/aios/", "${HOME}/aios/", '"$HOME"/aios/'} | spellings(home + "/aios")
    for v in (vault, os.path.realpath(vault)):
        v = slashed(v).rstrip("/")
        p |= spellings(v)
        if find_prefix(v, home + "/") == 0:
            rest = v[len(home) + 1:] + "/"
            p.update({"~/" + rest, "$HOME/" + rest, "${HOME}/" + rest})
    return sorted(p, key=len, reverse=True)


TOKEN = re.compile(r"""[^\s'"`;|&()<>]+""")
# A quoted string is also one token: a vault under a folder with a space is written quoted, as
# install-settings writes Windows hooks (py "C:/Users/Jane Doe/aios/hooks/..."), and splitting it on the
# space matched nothing (#489). Taken in addition to the split, never instead: over-matching only asks more.
QUOTED = re.compile(r""""([^"]*)"|'([^']*)'""")
REL_END = re.compile(r"""[\s'"`;|&()<>]""")


def named_in_command(cmd, vault):
    """Repo-relative paths a command names under the vault."""
    found = set()
    pre = prefixes(vault)
    cmd = slashed(cmd)
    toks = TOKEN.findall(cmd) + [a or b for a, b in QUOTED.findall(cmd)]
    for tok in toks:
        for p in pre:
            i = find_prefix(tok, p)
            if i != -1:
                rel = tok[i + len(p):]
                m = REL_END.search(rel)   # in a quoted string, the path ends where its argument does
                found.add(rel[:m.start()] if m else rel)
                break
    return found


def exists(rel, roots):
    return any(os.path.isfile(os.path.join(r, rel)) for r in roots)


def read(rel, roots):
    """Every root's copy, joined: the vault's current file AND the clone's new one, so a helper only the
    new version loads is found, and one only the old version loads stays covered until it is replaced."""
    parts = []
    for r in roots:
        f = os.path.join(r, rel)
        if os.path.isfile(f):
            try:
                with open(f, encoding="utf-8", errors="replace") as fh:
                    parts.append(fh.read())
            except OSError:
                pass
    return "\n".join(parts)


PY_IMPORT = re.compile(r"^\s*(?:from\s+([A-Za-z_][\w.]*)\s+import|import\s+([A-Za-z_][\w.]*(?:\s*,\s*[A-Za-z_][\w.]*)*))", re.M)
FILE_REF = re.compile(r"""([A-Za-z0-9_./${}~-]*?)([A-Za-z0-9_-]+\.(?:py|sh|ps1))\b""")
HOOKS_REF = re.compile(r"""hooks/[A-Za-z0-9_./-]+""")


def loads(rel, roots, vault, modules):
    """The framework files a script loads: Python imports of hooks/ modules, and any hooks/ path or
    sibling script file it names (sourced, invoked or loaded by path)."""
    text = read(rel, roots)
    here = os.path.dirname(rel)
    out = set()
    for m in PY_IMPORT.finditer(text):
        names = [m.group(1)] if m.group(1) else [n.strip() for n in m.group(2).split(",")]
        for n in names:
            top = n.split(".")[0]
            sib = (here + "/" if here else "") + top + ".py"
            if exists(sib, roots):
                out.add(sib)
            else:
                out.update(modules.get(top, ()))   # a hooks/ module loaded via a sys.path insert
    for m in HOOKS_REF.finditer(text):
        p = m.group(0).rstrip(".")
        if exists(p, roots):
            out.add(p)
    for m in FILE_REF.finditer(text):
        name = m.group(2)
        sib = (here + "/" if here else "") + name
        if exists(sib, roots):
            out.add(sib)
    for p in named_in_command(text, vault):
        if exists(p, roots):
            out.add(p)
    # A sibling script reached by a path built in code (os.path.join(os.path.dirname(...), "rc-reconnect"),
    # "$(dirname "$0")/rc-reconnect"): any extensionless script in the same folder whose name the text
    # contains as a word. Over-matching only asks more (#502).
    for sib in extensionless_siblings(here, roots):
        if re.search(r"(?<![\w-])" + re.escape(os.path.basename(sib)) + r"(?![\w-])", text):
            out.add(sib)
    out.discard(rel)
    return out


def extensionless_siblings(here, roots):
    out = set()
    for r in roots:
        d = os.path.join(r, here) if here else r
        if not os.path.isdir(d):
            continue
        for f in os.listdir(d):
            rel = (here + "/" if here else "") + f
            if "." not in f and os.path.isfile(os.path.join(d, f)) and is_code(rel, roots):
                out.add(rel)
    return out


def hooks_modules(roots):
    mods = {}
    for r in roots:
        base = os.path.join(r, "hooks")
        for d, dirs, files in os.walk(base):
            dirs[:] = [x for x in dirs if x != "custom" and not x.startswith(".")]
            for f in files:
                if f.endswith(".py"):
                    rel = os.path.relpath(os.path.join(d, f), r).replace(os.sep, "/")
                    mods.setdefault(f[:-3], set()).add(rel)
    return mods


def the_class(vault, roots, settings):
    seeds = set(p for p in ALWAYS if exists(p, roots))
    for c in commands(settings):
        for p in named_in_command(c, vault):
            if not NOT_FRAMEWORK.search(p) and exists(p, roots):
                seeds.add(p)
    for c in job_commands(vault):
        for p in named_in_command(c, vault):
            if not NOT_FRAMEWORK.search(p) and exists(p, roots):
                seeds.add(p)
    seeds |= git_hook_seeds(vault, roots)
    seeds |= mcp_seeds(vault, roots)
    mods = hooks_modules(roots)
    seen, todo = set(), sorted(seeds)
    while todo:
        p = todo.pop()
        if p in seen:
            continue
        seen.add(p)
        if not is_code(p, roots):
            continue
        for q in loads(p, roots, vault, mods):
            if q not in seen and not NOT_FRAMEWORK.search(q):
                todo.append(q)
    return sorted(p for p in seen if is_code(p, roots) or p in ALWAYS)


def is_code(rel, roots):
    """A script: .py/.sh/.ps1, or an extensionless file that starts with a shebang (hooks/context/whoami).
    Documents and service definitions a script merely names are not in the class."""
    ext = os.path.splitext(rel)[1]
    if ext in CODE_EXT:
        return True
    if ext:
        return False
    return read(rel, roots).startswith("#!")


def held_path(vault):
    return os.path.join(vault, HELD_NAME)


def main(argv):
    ap = argparse.ArgumentParser(add_help=False)
    ap.add_argument("cmd", nargs="?")
    ap.add_argument("paths", nargs="*")
    ap.add_argument("--vault", default=os.path.join(os.path.expanduser("~"), "aios"))
    ap.add_argument("--root", action="append", default=[])
    ap.add_argument("--settings", action="append", default=[])
    ap.add_argument("--changed")
    ap.add_argument("--upstream", default="")
    ap.add_argument("--whole", action="store_true")
    try:
        a = ap.parse_args(argv)
    except SystemExit:
        print(__doc__.split("Commands")[1].split("The class")[0].rstrip(), file=sys.stderr)
        return 2
    vault = os.path.abspath(os.path.expanduser(a.vault))
    roots = [os.path.abspath(os.path.expanduser(r)) for r in a.root] or [vault]
    if a.cmd in ("list", "classify"):
        try:
            cls = the_class(vault, roots, settings_files(vault, a.settings))
        except FailClosed as e:
            print("self-running: FAIL CLOSED: %s; hold every changed file the class could contain" % e, file=sys.stderr)
            return 3
        if a.cmd == "list":
            for p in cls:
                print(p)
            return 0
        if not a.changed:
            print("classify needs --changed FILE", file=sys.stderr)
            return 2
        try:
            with open(a.changed, encoding="utf-8") as fh:
                changed = [l.strip() for l in fh if l.strip()]
        except OSError as e:
            print("self-running: cannot read %s (%s)" % (a.changed, e.__class__.__name__), file=sys.stderr)
            return 2
        cs = set(cls)
        for p in changed:   # one per line, and nothing at all when none: an empty file means "none"
            if p in cs:
                print(p)
        return 0
    if a.cmd == "callers":
        if not a.changed:
            print("callers needs --changed FILE (the paths being deleted, one per line)", file=sys.stderr)
            return 2
        try:
            with open(a.changed, encoding="utf-8") as fh:
                gone = [l.strip() for l in fh if l.strip()]
            rows = callers(vault, gone, settings_files(vault, a.settings))
        except FailClosed as e:
            print("self-running: FAIL CLOSED: %s; treat every path as still called" % e, file=sys.stderr)
            return 3
        except OSError as e:
            print("self-running: cannot read %s (%s)" % (a.changed, e.__class__.__name__), file=sys.stderr)
            return 2
        for g, new, where in rows:
            print("called\t%s\t%s\t%s" % (g, new, where.replace("\t", " ").replace("\n", " ")))
        return 0
    if a.cmd == "hold":
        if not a.paths:
            print("hold needs at least one path", file=sys.stderr)
            return 2
        rec = {"held": sorted(set(a.paths)), "upstream": a.upstream, "at": time.strftime("%Y-%m-%d %H:%M"), "whole": bool(a.whole)}
        p = held_path(vault)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        tmp = p + ".tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(rec, fh, indent=1)
        os.replace(tmp, p)
        print("update-held: recorded %d file(s)" % len(rec["held"]))
        return 0
    if a.cmd == "held":
        p = held_path(vault)
        if not os.path.exists(p):
            print("update-held: none")
            return 0
        try:
            with open(p, encoding="utf-8") as fh:
                rec = json.load(fh)
            files = [x for x in rec.get("held", []) if isinstance(x, str)]
        except (OSError, ValueError, AttributeError):
            print("update-held: the record at %s cannot be read; run /aios:update to review" % HELD_NAME)
            return 0
        if rec.get("whole") is True and files:
            print("update-held: the whole update (held %s, upstream %s), because it changes what runs by itself" % (str(rec.get("at", "?")), str(rec.get("upstream", "?"))[:7]))
        for f in files:
            print("update-held: %s (held %s, upstream %s)" % (f.replace("\n", " "), str(rec.get("at", "?")), str(rec.get("upstream", "?"))[:7]))
        if not files:
            print("update-held: none")
        return 0
    if a.cmd == "release":
        try:
            os.remove(held_path(vault))
        except FileNotFoundError:
            pass
        return 0
    print(__doc__.split("Commands")[1].split("The class")[0].rstrip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
