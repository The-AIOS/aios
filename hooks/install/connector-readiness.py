#!/usr/bin/env python3
"""Say which commands cannot fully run yet, given the connectors actually connected (#312).

Each command names the connectors it uses in its own frontmatter, next to the text that uses them:

    connectors:
      required:
        google-workspace: the Drive folder the space lives in
      optional:
        google-workspace: your calendar and tasks
        slack: your unread messages

`required` means the command cannot do its job without it; `optional` means it runs, but without
what the line names. The ids are connector ids: the `id` of an mcps/*/connector.json, which is also
the name the server is registered under. A command that declares nothing uses no connector.

HOW "CONNECTED" IS MEASURED. Registered is not enough: a server can be registered and fail to start.
So by default this runs `claude mcp list` from the framework root, the same check setup already uses
(it starts each server and reports its health), and only a server reported as Connected counts. A
claude.ai-hosted connector never counts for a bundled one: the names differ, and the policy is
bundled over hosted. When that check cannot run (no `claude` on PATH, an error, a timeout), it falls
back to reading the registrations in ~/.claude.json and says so: a registered server can still fail.

READ-ONLY. It never registers or changes anything. The live check asks `claude mcp list`, which
starts each registered server briefly to test it, as setup's own check does. Always exits 0 (advice,
never a gate), or 2 on a bad argument.

Usage:
  connector-readiness.py                  live check, then the list
  connector-readiness.py --registered-only   skip the live check; read registrations only
  connector-readiness.py --from-list FILE    use saved `claude mcp list` output (FILE or - for stdin)
  connector-readiness.py --json           the same result as JSON
  --root DIR       framework root (default: two folders up from this file)
  --claude-json F  Claude Code's config file (default: the shared rule in claude-identity/_fs.py)
"""
import argparse
import glob
import json
import os
import re
import shutil
import subprocess
import sys

if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

HERE = os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__)
ID = re.compile(r"^[a-z0-9][a-z0-9-]*$")
KINDS = ("required", "optional")
LIST_TIMEOUT = 120


def default_root():
    return os.path.dirname(os.path.dirname(os.path.dirname(HERE)))


def default_claude_json():
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), "claude-identity"))
    from _fs import claude_json_path
    return claude_json_path()


# ── what exists ──────────────────────────────────────────────────────────────

def load_connectors(root):
    """{id: service name} from every connector manifest, bundled and custom."""
    out = {}
    paths = glob.glob(os.path.join(root, "mcps", "*-mcp", "connector.json"))
    paths += glob.glob(os.path.join(root, "mcps", "custom", "*", "connector.json"))
    for p in sorted(paths):
        try:
            with open(p, encoding="utf-8") as fh:
                d = json.load(fh)
        except (OSError, ValueError):
            continue
        if isinstance(d, dict) and isinstance(d.get("id"), str):
            out[d["id"]] = d.get("service") or d["id"]
    return out


def frontmatter(path):
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except (OSError, UnicodeDecodeError):
        return None
    if not lines or lines[0].strip() != "---":
        return []
    for i in range(1, len(lines)):
        if lines[i].strip() == "---":
            return lines[1:i]
    return []


def parse_connectors(fm):
    """The `connectors:` block of one frontmatter, as {kind: {id: what-for}}.
    Raises ValueError on a shape this reader does not know, so nothing is dropped silently."""
    decl = {}
    start = None
    for i, line in enumerate(fm):
        if re.match(r"^connectors:\s*$", line):
            start = i + 1
            break
        if re.match(r"^connectors:", line):
            raise ValueError("write `connectors:` alone on its line, with required:/optional: under it")
    if start is None:
        return decl
    kind = None
    for line in fm[start:]:
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if not line[0].isspace():
            break  # the next top-level key
        m = re.match(r"^  (\w+):\s*$", line)
        if m:
            kind = m.group(1)
            if kind not in KINDS:
                raise ValueError("unknown kind %r (use required or optional)" % kind)
            decl.setdefault(kind, {})
            continue
        m = re.match(r"^    ([^:\s]+):\s*(.*?)\s*$", line)
        if m and kind:
            cid, why = m.group(1), m.group(2).strip().strip("\"'")
            if not ID.match(cid):
                raise ValueError("not a connector id: %r" % cid)
            decl[kind][cid] = why
            continue
        raise ValueError("cannot read this line: %r" % line.strip())
    return decl


def plugin_name(cmd_path):
    pdir = os.path.dirname(os.path.dirname(cmd_path))
    try:
        with open(os.path.join(pdir, ".claude-plugin", "plugin.json"), encoding="utf-8") as fh:
            name = json.load(fh).get("name")
        if isinstance(name, str) and name:
            return name
    except (OSError, ValueError, AttributeError):
        pass
    return os.path.basename(pdir)


def load_commands(root):
    """[(command, decl)] for each command that declares connectors, and [(file, error)]."""
    found, errors = [], []
    pattern = os.path.join(root, "plugins", "**", "commands", "*.md")
    for p in sorted(glob.glob(pattern, recursive=True)):
        if os.path.basename(p).startswith("_"):
            continue
        fm = frontmatter(p)
        if fm is None:
            errors.append((os.path.relpath(p, root), "could not read the file"))
            continue
        try:
            decl = parse_connectors(fm)
        except ValueError as e:
            errors.append((os.path.relpath(p, root), str(e)))
            continue
        if decl:
            name = "/%s:%s" % (plugin_name(p), os.path.splitext(os.path.basename(p))[0])
            found.append((name, decl))
    return found, errors


# ── what is connected ────────────────────────────────────────────────────────

def parse_mcp_list(text):
    """{server name: status text} from `claude mcp list` output. Lines look like
    `name: command or url - ✔ Connected`; the status is what follows the last ` - `."""
    out = {}
    for line in text.splitlines():
        if ": " not in line or " - " not in line:
            continue
        name = line.split(": ", 1)[0].strip()
        status = line.rsplit(" - ", 1)[1].strip()
        if name:
            out[name] = status
    return out


def plain(status):
    """The status without its leading mark (✔, ✓, ✗, !), first letter lowercased."""
    s = re.sub(r"^[^\w]+", "", status).strip()
    return s[:1].lower() + s[1:]


def is_connected(status):
    return plain(status).lower() == "connected"


def live_list(root):
    """(text, None) from `claude mcp list` run in the framework root, or (None, why not)."""
    exe = shutil.which("claude")
    if not exe:
        return None, "`claude` is not on PATH"
    try:
        r = subprocess.run([exe, "mcp", "list"], cwd=root, capture_output=True, timeout=LIST_TIMEOUT,
                           stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return None, "`claude mcp list` took longer than %ds" % LIST_TIMEOUT
    except OSError as e:
        return None, "`claude mcp list` could not start (%s)" % e.strerror
    text = (r.stdout or b"").decode("utf-8", "replace")
    if r.returncode != 0:
        return None, "`claude mcp list` exited %d" % r.returncode
    return text, None


def _norm(p):
    p = os.path.normpath(p).replace("\\", "/").rstrip("/")
    return p.lower() if os.name == "nt" else p


def registered(root, claude_json):
    """Names registered for a session started in the framework root: user scope, this folder's
    local scope (claude mcp add's default), and the project's .mcp.json."""
    names = set()
    try:
        with open(claude_json, encoding="utf-8") as fh:
            cfg = json.load(fh)
    except (OSError, ValueError):
        cfg = {}
    if isinstance(cfg, dict):
        if isinstance(cfg.get("mcpServers"), dict):
            names.update(cfg["mcpServers"])
        want = {_norm(os.path.abspath(root)), _norm(os.path.realpath(root))}
        projects = cfg.get("projects") if isinstance(cfg.get("projects"), dict) else {}
        for key, entry in projects.items():
            if _norm(key) in want and isinstance(entry, dict) and isinstance(entry.get("mcpServers"), dict):
                names.update(entry["mcpServers"])
    try:
        with open(os.path.join(root, ".mcp.json"), encoding="utf-8") as fh:
            proj = json.load(fh)
        if isinstance(proj, dict) and isinstance(proj.get("mcpServers"), dict):
            names.update(proj["mcpServers"])
    except (OSError, ValueError):
        pass
    return names


# ── the report ───────────────────────────────────────────────────────────────

def check(root, mode, list_text=None, claude_json=None):
    connectors = load_connectors(root)
    commands, errors = load_commands(root)
    probe, why_not = "live", None
    statuses = {}
    if mode == "from-list":
        probe = "list"
        statuses = parse_mcp_list(list_text)
    elif mode == "live":
        text, why_not = live_list(root)
        if text is None:
            mode = "registered"
        else:
            statuses = parse_mcp_list(text)
    if mode == "registered":
        probe = "registered"
        names = registered(root, claude_json or default_claude_json())
        statuses = {n: "registered, not tested" for n in names}

    def state(cid):
        if cid not in statuses:
            return False, "not connected"
        s = statuses[cid]
        if probe == "registered":
            return True, s
        return is_connected(s), plain(s)

    rows, unknown, used = [], [], set()
    for name, decl in commands:
        missing = {k: [] for k in KINDS}
        for kind in KINDS:
            for cid, why in decl.get(kind, {}).items():
                if cid not in connectors:
                    unknown.append((name, cid))
                    continue
                used.add(cid)
                ok, detail = state(cid)
                if not ok:
                    missing[kind].append({"id": cid, "service": connectors[cid], "for": why, "state": detail})
        rows.append({"command": name, "declares": decl, "missing": missing})
    return {
        "probe": probe,
        "probe_note": why_not,
        "connectors": {c: {"service": connectors[c], "ok": state(c)[0], "state": state(c)[1]} for c in sorted(used)},
        "commands": rows,
        "unknown": [{"command": n, "id": c} for n, c in unknown],
        "errors": [{"file": f, "error": e} for f, e in errors],
    }


def render(res, root):
    out = []
    if res["probe"] == "live":
        out.append("Connector check: each connector tested with `claude mcp list`, from %s." % root)
    elif res["probe"] == "list":
        out.append("Connector check: from saved `claude mcp list` output.")
    else:
        lead = "Could not test connectors live (%s), so this" % res["probe_note"] if res["probe_note"] else "This"
        out.append(lead + " reads what is registered. A registered connector can still fail to start: "
                   "`claude mcp list` tests each one.")
    if res["connectors"]:
        out.append("  " + " · ".join("%s: %s" % (v["service"], v["state"]) for v in res["connectors"].values()))
    cant = [(r["command"], m) for r in res["commands"] for m in r["missing"]["required"]]
    part = [(r["command"], m) for r in res["commands"] for m in r["missing"]["optional"]]
    if cant:
        out.append("")
        out.append("Can't run yet:")
        for cmd, m in cant:
            out.append("  %s needs %s for %s (%s)" % (cmd, m["service"], m["for"], m["state"]))
    if part:
        out.append("")
        out.append("Runs, but without:")
        for cmd, m in part:
            out.append("  %s: %s (%s: %s)" % (cmd, m["for"], m["service"], m["state"]))
    for u in res["unknown"]:
        out.append("  %s names a connector that does not exist here: %s" % (u["command"], u["id"]))
    for e in res["errors"]:
        out.append("  %s: could not read its connectors (%s)" % (e["file"], e["error"]))
    out.append("")
    if cant or part:
        out.append("Everything else is ready. /aios:mcps-setup connects any of these.")
    else:
        out.append("Every command can fully run with the connectors you have.")
    return "\n".join(out)


def main(argv=None):
    ap = argparse.ArgumentParser(description="Which commands can't fully run yet, given the connected connectors.")
    ap.add_argument("--root", default=None)
    ap.add_argument("--claude-json", default=None)
    g = ap.add_mutually_exclusive_group()
    g.add_argument("--registered-only", action="store_true")
    g.add_argument("--from-list", metavar="FILE")
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args(argv)
    root = os.path.abspath(args.root) if args.root else default_root()
    if not os.path.isdir(os.path.join(root, "plugins")):
        print("not a framework root (no plugins/ folder): %s" % root, file=sys.stderr)
        return 2
    text = None
    if args.from_list:
        try:
            if args.from_list == "-":
                text = sys.stdin.read()
            else:
                with open(args.from_list, encoding="utf-8", errors="replace") as fh:
                    text = fh.read()
        except OSError as e:
            print("cannot read %s: %s" % (args.from_list, e.strerror), file=sys.stderr)
            return 2
        mode = "from-list"
    else:
        mode = "registered" if args.registered_only else "live"
    res = check(root, mode, text, args.claude_json)
    if args.json:
        print(json.dumps(res, indent=2, ensure_ascii=False))
    else:
        print(render(res, root))
    return 0


if __name__ == "__main__":
    sys.exit(main())
