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
            plus every hooks/ file those load (imports, sourced or invoked scripts), transitively.
  classify  --changed FILE [same options]
            The lines of FILE (changed paths, one per line) that are in the class.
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
import json
import os
import re
import sys
import time

if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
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


def commands(paths):
    """Every hook and status-line command in the given settings files."""
    out = []
    for p in paths:
        if not os.path.exists(p):
            continue
        try:
            with open(p, encoding="utf-8") as fh:
                s = json.load(fh)
        except (OSError, ValueError) as e:
            print("self-running: %s could not be read (%s); it wires nothing here" % (p, e.__class__.__name__), file=sys.stderr)
            continue
        if not isinstance(s, dict):
            continue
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
    return out


def prefixes(vault):
    """The spellings a command may use for the vault's root."""
    home = os.path.expanduser("~")
    p = {"~/aios/", "$HOME/aios/", "${HOME}/aios/", '"$HOME"/aios/', home.rstrip("/") + "/aios/"}
    for v in (vault, os.path.realpath(vault)):
        p.add(v.rstrip("/") + "/")
        if v.startswith(home + "/"):
            rest = v[len(home) + 1:].rstrip("/") + "/"
            p.update({"~/" + rest, "$HOME/" + rest, "${HOME}/" + rest})
    return sorted(p, key=len, reverse=True)


TOKEN = re.compile(r"""[^\s'"`;|&()<>]+""")


def named_in_command(cmd, vault):
    """Repo-relative paths a command names under the vault."""
    found = set()
    pre = prefixes(vault)
    for tok in TOKEN.findall(cmd.replace("\\", "/")):
        for p in pre:
            i = tok.find(p)
            if i != -1:
                found.add(tok[i + len(p):])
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
    out.discard(rel)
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
    seeds = set()
    for c in commands(settings):
        for p in named_in_command(c, vault):
            if not NOT_FRAMEWORK.search(p) and exists(p, roots):
                seeds.add(p)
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
    return sorted(p for p in seen if is_code(p, roots))


def is_code(rel, roots):
    """A script: .py/.sh/.ps1, or an extensionless file that starts with a shebang (hooks/context/whoami).
    Documents and service definitions a script merely names are not in the class."""
    ext = os.path.splitext(rel)[1]
    if ext in (".py", ".sh", ".ps1"):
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
    try:
        a = ap.parse_args(argv)
    except SystemExit:
        print(__doc__.split("Commands")[1].split("The class")[0].rstrip(), file=sys.stderr)
        return 2
    vault = os.path.abspath(os.path.expanduser(a.vault))
    roots = [os.path.abspath(os.path.expanduser(r)) for r in a.root] or [vault]
    if a.cmd in ("list", "classify"):
        cls = the_class(vault, roots, settings_files(vault, a.settings))
        if a.cmd == "list":
            print("\n".join(cls))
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
        print("\n".join(p for p in changed if p in cs))
        return 0
    if a.cmd == "hold":
        if not a.paths:
            print("hold needs at least one path", file=sys.stderr)
            return 2
        rec = {"held": sorted(set(a.paths)), "upstream": a.upstream, "at": time.strftime("%Y-%m-%d %H:%M")}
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
