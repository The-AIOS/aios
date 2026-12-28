#!/usr/bin/env python3
"""pin-connector.py: move a connector registration that floats (@latest, or no version) to the version
the framework pins, keeping everything else about it exactly as the operator had it (#357).

WHY. A connector's registration lives in Claude Code's own config (~/.claude.json, or a project's
.mcp.json), written once by setup. No framework update ever touched it, so pinning a connector in
canonical would never reach an existing install: it would keep running whatever npm published that
morning. This reads the pin from the connector's own connector.json (its one home, which the App reads
too) and re-registers only what floats.

A connector whose package was renamed lists the old one in connector.json's `replaces`, with the last
version the framework pinned it to: `"replaces": {"@old/pkg": "1.2.3"}`. A registration on that old
package, at that version or floating, is moved to the new package's pin the same way, and the check
prints the old and the new command under its `pin` line. The old package at another exact version is
the operator's: reported, never rewritten.

    pin-connector.py obsidian              check: one line per registration found, nothing changed
    pin-connector.py obsidian --apply      re-register each floating one with the pinned version
    pin-connector.py obsidian --from 0.8.1 also move a registration on that older version (a pin bump)

Lines:  `pin   <scope> ...  was: latest`  (floating; --apply moves it)
        `pin   <scope> ...  was: <old pkg>@<v>`, then `  old: <command>` and `  new: <command>` (a renamed package)
        `= keep <scope>  already <pkg>@<version>`
        `! own  <scope>  kept your own install of <pkg> (<v>); the framework pins <x.y.z>` (for a renamed
        package, the line also names the package it was renamed to)
        `! other <scope>  not recognised as <pkg>: left as it is`
        `none` when no registration of that name exists (nothing to do; setup registers it).

Scopes, as Claude Code keeps them: user (the top-level mcpServers in ~/.claude.json), local (that
file's projects[<path>].mcpServers, one per project) and project (<vault>/.mcp.json). The change goes
through `claude mcp remove` and `claude mcp add` with the same scope, name, command, every other
argument and every environment value; only the package argument changes. If the add fails, the
original is added back. npm packages only: a uvx registration is reported as `! other`.
Exit 0 on a check; on --apply, 0 when every pin landed and read back, 1 otherwise.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys

if sys.platform == "win32":
    # newline: a shell step compares these lines, and a text stdout here would end each one with CRLF (#644).
    sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    sys.stderr.reconfigure(encoding="utf-8")

HERE = os.path.dirname(os.path.realpath(__file__))
# The framework's pin (connector.json) is an exact release version, x.y.z in digits, and nothing else (#455):
# the framework never pins a pre-release. npm also reads 0.8, 1.x, ^1.2.3, a dist-tag, a URL or a git spec, and
# every one of those floats; the App reads connector.json by the same rule (The-AIOS/aios-app#263). A version
# an OPERATOR registered, a pre-release included, is theirs and is never rewritten: see floating().
EXACT = re.compile(r"^\d+\.\d+\.\d+$")


def floating(v):
    """True only for a version the registry resolves on every launch: none, a tag (latest, next,
    beta), a range or a partial version (^1.2.3, ~1.2, >=2, 1.x, 0.8, 2.8.*). Everything else is the
    operator's choice and is never rewritten (#455, #469): an exact version, a pre-release among them
    (a rewrite would downgrade it), and any spec with ':' or '/' (git, github:, file:, a URL, a path:
    a fork or a local build they chose)."""
    if v == "":
        return True
    if ":" in v or "/" in v:
        return False
    if re.match(r"^\d+\.\d+\.\d+", v):        # exact, with or without a pre-release or build part
        return False
    if re.match(r"^[\^~<>=!*]", v) or re.match(r"^\d+(?:\.(?:\d+|[xX*]))?(?:\.[xX*])?$", v):
        return True                                # a range, or a partial version
    if re.match(r"^[A-Za-z][\w.-]*$", v):
        return True                                # a dist-tag
    return False                                   # anything unrecognised is left alone


def claude_json():
    """Where Claude Code keeps it: inside $CLAUDE_CONFIG_DIR when that file exists, else beside home."""
    cfg = os.environ.get("CLAUDE_CONFIG_DIR")
    if cfg and os.path.isfile(os.path.join(cfg, ".claude.json")):
        return os.path.join(cfg, ".claude.json")
    return os.path.join(os.path.expanduser("~"), ".claude.json")


def load(p):
    try:
        with open(p, encoding="utf-8") as fh:
            d = json.load(fh)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def the_pin(framework, cid):
    """(tool, package, version, connector.json's register block), or SystemExit with a plain reason.
    npx pins as `pkg@x.y.z`; uvx as `--from pkg==x.y.z` (#454)."""
    p = os.path.join(framework, "mcps", cid + "-mcp", "connector.json")
    reg = (load(p).get("register") or {})
    tool = reg.get("command")
    args = [str(a) for a in reg.get("args") or []]
    if tool == "npx":
        for a in args:
            m = re.match(r"^(@?[^@\s]+)@([^@\s]+)$", a)
            if m and EXACT.match(m.group(2)):
                return "npx", m.group(1), m.group(2), reg
    elif tool == "uvx" and "--from" in args and args.index("--from") + 1 < len(args):
        m = re.match(r"^([A-Za-z0-9][A-Za-z0-9._-]*)==([^=\s]+)$", args[args.index("--from") + 1])
        if m and EXACT.match(m.group(2)):
            return "uvx", m.group(1), m.group(2), reg
    else:
        sys.exit("pin-connector: %s has no npx or uvx register block; nothing to pin" % p)
    sys.exit("pin-connector: %s pins no exact version (npx pkg@x.y.z, or uvx --from pkg==x.y.z)" % p)


def the_replaced(framework, cid):
    """{old npm package: the last version the framework pinned it to}, from connector.json's `replaces`."""
    p = os.path.join(framework, "mcps", cid + "-mcp", "connector.json")
    r = load(p).get("replaces") or {}
    return {str(k): str(v) for k, v in r.items() if EXACT.match(str(v))} if isinstance(r, dict) else {}


def registrations(cid, vault):
    """[(scope, project path or None, entry)] for every registration named cid."""
    out = []
    cj = load(claude_json())
    if isinstance((cj.get("mcpServers") or {}).get(cid), dict):
        out.append(("user", None, cj["mcpServers"][cid]))
    for proj, conf in sorted((cj.get("projects") or {}).items()):
        if isinstance(conf, dict) and isinstance((conf.get("mcpServers") or {}).get(cid), dict):
            out.append(("local", proj, conf["mcpServers"][cid]))
    mcp = load(os.path.join(vault, ".mcp.json"))
    if isinstance((mcp.get("mcpServers") or {}).get(cid), dict):
        out.append(("project", vault, mcp["mcpServers"][cid]))
    return out


def unwrap(entry):
    """(the tool run, its arguments, their offset in entry["args"]): past a Windows `cmd /c` wrapper
    (`cmd /c npx -y pkg@latest …`, the form some Windows setups register), so it is pinned like the
    plain form and the wrapper is kept as it was (#455 review)."""
    cmd = os.path.basename(str(entry.get("command", ""))).lower()
    args = [str(a) for a in entry.get("args") or []]
    if cmd in ("cmd", "cmd.exe") and len(args) >= 2 and args[0].lower() == "/c":
        return os.path.basename(args[1]).lower(), args[2:], 2
    return cmd, args, 0


# uvx options that take a value as the next argument: skipped before the package name is read, or
# `uvx --python 3.12 workspace-mcp` would read 3.12 as the package (#469 review). `--opt=value` is one argument.
UVX_VALUE_OPTIONS = {"--python", "-p", "--with", "-w", "--with-editable", "--with-requirements", "--constraints", "-c",
                     "--overrides", "--build-constraints", "-b", "--index", "--default-index", "--index-url", "-i",
                     "--extra-index-url", "--find-links", "-f", "--index-strategy", "--keyring-provider", "--resolution",
                     "--prerelease", "--exclude-newer", "--link-mode", "--refresh-package", "--reinstall-package",
                     "--upgrade-package", "-P", "--no-build-package", "--no-binary-package", "--config-setting", "-C",
                     "--python-preference", "--cache-dir", "--config-file", "--directory", "--project", "--color",
                     "--env-file", "--allow-insecure-host"}


def classify(entry, tool, pkg, pin, also, replaced=None):
    """('pin'|'keep'|'own'|'other', index of the package spec in entry["args"] or -1, the version found).
    A registration on a package in `replaced` reports its version as `<old pkg>@<v>`."""
    cmd, args, off = unwrap(entry)
    if entry.get("type", "stdio") != "stdio" or cmd not in (tool, tool + ".cmd", tool + ".exe"):
        return "other", -1, ""
    found = None
    if tool == "npx":
        for i, a in enumerate(args):
            if a == pkg or a.startswith(pkg + "@"):
                found = (i, a[len(pkg) + 1:] if a.startswith(pkg + "@") else "")
                break
        if not found:
            for old, old_pin in sorted((replaced or {}).items()):
                for i, a in enumerate(args):
                    if a == old or a.startswith(old + "@"):
                        v = a[len(old) + 1:] if a.startswith(old + "@") else ""
                        kind = "pin" if v == old_pin or floating(v) else "own"
                        return kind, i + off, "%s@%s" % (old, v or "no version")
    else:   # uvx: `--from pkg==v`, or the package named bare (or pkg@v) as the command to run
        if "--from" in args and args.index("--from") + 1 < len(args):
            i = args.index("--from") + 1
            spec = args[i]
            m = re.match(r"^%s(==|@|>=|<=|~=|!=|>|<)(.*)$" % re.escape(pkg), spec)
            if m or spec == pkg:
                found = (i, "" if not m else (m.group(2) if m.group(1) in ("==", "@") else m.group(1) + m.group(2)))
        else:
            skip = False
            for i, a in enumerate(args):
                if skip:                         # the value of an option before it (`--python 3.12`)
                    skip = False
                    continue
                if a.startswith("-"):
                    skip = a in UVX_VALUE_OPTIONS
                    continue
                m = re.match(r"^%s(==|@|>=|<=|~=|!=|>|<)(.*)$" % re.escape(pkg), a)
                if m or a == pkg:
                    found = (i, "" if not m else (m.group(2) if m.group(1) in ("==", "@") else m.group(1) + m.group(2)))
                break
    if not found:
        return "other", -1, ""
    i, v = found
    i += off                                     # past a `cmd /c` wrapper: the index is into entry["args"]
    if v == pin:
        return "keep", i, v
    if v in also or floating(v):
        return "pin", i, v or "no version"     # floating: none, a tag, a range, a partial version
    return "own", i, v


def pinned_args(tool, args, i, pkg, pin):
    """The registration's arguments with only the package spec changed to the pin."""
    out = list(args)
    if tool == "npx":
        out[i] = "%s@%s" % (pkg, pin)
    elif i > 0 and out[i - 1] == "--from":
        out[i] = "%s==%s" % (pkg, pin)
    else:   # `uvx pkg …` → `uvx --from pkg==pin pkg …`: the command it runs stays the same
        out[i:i + 1] = ["--from", "%s==%s" % (pkg, pin), pkg]
    return out


def rest(tool, args, pkg, others=()):
    """Every argument that is not the package spec: what a pin must leave exactly as it was."""
    a = list(args)
    if tool == "uvx" and "--from" in a and a.index("--from") + 1 < len(a):
        j = a.index("--from")
        del a[j:j + 2]
    names = [pkg] + list(others)
    return [x for x in a if not any(x == n or x.startswith(n + "@") or x.startswith(n + "==") for n in names)]


def shown(entry, args=None):
    """The command a registration runs, for the operator to read: an absolute path as it is (quoted),
    every other argument redacted like any text from outside. The environment is never shown."""
    out = []
    for x in [str(entry.get("command", ""))] + [str(a) for a in (entry.get("args") or [] if args is None else args)]:
        path = (x.startswith("/") or re.match(r"^[A-Za-z]:[\\/]", x)) and "@" not in x and "=" not in x
        x = re.sub(r"[\x00-\x1f\x7f]", "", x) if path else redact(x, 120)
        out.append(x if re.match(r"^[\w@%+=:,./\\-]+$", x) else "'" + x.replace("'", "'\\''") + "'")
    return " ".join(out)


def moved(v, replaced):
    """(old package, its version) when classify() found the registration on a replaced package (its version
    reads `<old pkg>@<v>`), else None. Split on the package name, never on the last `@`: a fork's URL has its own."""
    for old in replaced:
        if v.startswith(old + "@"):
            return old, v[len(old) + 1:]
    return None


def where(scope, proj):
    return scope if scope == "user" else "%s (%s)" % (scope, proj)


SECRETISH = [
    (re.compile(r"//[^/\s:@]+:[^/\s@]+@"), "//<redacted>@"),                   # credentials inside a URL
    (re.compile(r"(?i)\bbearer\s+\S+"), "Bearer <redacted>"),
    (re.compile(r"(?i)\b(token|secret|password|passwd|api[-_]?key|authorization)(\s*[:=]\s*)(?!Bearer <redacted>)\S+"),
     r"\1\2<redacted>"),
    (re.compile(r"\b([A-Za-z_][A-Za-z0-9_]*)=\S+"), r"\1=<redacted>"),          # an environment value
    (re.compile(r"\b(?:sk-|ghp_|gho_|ghs_|ghu_|github_pat_|glpat-|xox[abprs]-|ya29\.|AIza|GOCSPX-)\S+"), "<redacted>"),
    (re.compile(r"[A-Za-z0-9+/_-]{32,}={0,2}"), "<redacted>"),                   # any long opaque run
]


def redact(text, limit=200):
    """Text from outside (a `claude mcp` error, a spec the operator wrote) made safe to print: one line,
    no control characters, anything that looks like a token, a password, a URL credential or an environment value replaced,
    and at most `limit` characters."""
    s = " ".join(str(text).split())
    s = re.sub(r"[\x00-\x1f\x7f]", "", s)     # control characters: an ESC could restyle or rewrite the terminal
    for rx, to in SECRETISH:
        s = rx.sub(to, s)
    return s if len(s) <= limit else s[:limit - 3] + "..."


# cmd.exe reads these in the arguments of a .cmd launcher, so a value holding one may not reach `claude mcp add`
# as written; and the add runs after the remove (#490).
# A carriage return or line feed ends the command line cmd.exe reads, so what follows never reaches it (#513).
CMD_META = re.compile(r'[%!^&|<>"\r\n]')


def claude_program():
    """The claude program, as a path. On Windows npm installs it as claude.cmd, and subprocess, given the bare
    name and no shell, looks for claude.exe only: the pin failed with WinError 2 (#490)."""
    return shutil.which("claude")


def claude_mcp(args, cwd, exe):
    """(ok, message): the message is redacted and bounded, because it is printed (#455)."""
    try:
        r = subprocess.run([exe, "mcp"] + args, cwd=cwd, capture_output=True, text=True, timeout=60)
        return r.returncode == 0, redact((r.stderr or r.stdout).strip())
    except (OSError, subprocess.TimeoutExpired) as e:
        return False, redact(e)


def add_args(cid, scope, entry, args):
    out = ["add", "-s", scope, cid]
    for k, v in sorted((entry.get("env") or {}).items()):
        out += ["-e", "%s=%s" % (k, v)]
    return out + ["--", str(entry.get("command"))] + [str(a) for a in args]


def main(argv):
    ap = argparse.ArgumentParser(description="Pin a floating connector registration.")
    ap.add_argument("id")
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--from", dest="also", action="append", default=[])
    ap.add_argument("--vault", default=os.path.join(os.path.expanduser("~"), "aios"))
    ap.add_argument("--framework", default=os.path.dirname(os.path.dirname(HERE)))
    a = ap.parse_args(argv)
    vault = os.path.abspath(os.path.expanduser(a.vault))
    tool, pkg, pin, _ = the_pin(a.framework, a.id)
    replaced = the_replaced(a.framework, a.id) if tool == "npx" else {}
    found = registrations(a.id, vault)
    if not found:
        print("none")
        return 0
    todo, bad = [], 0
    for scope, proj, entry in found:
        kind, i, v = classify(entry, tool, pkg, pin, set(a.also), replaced)
        if kind == "pin":
            print("pin   %s  was: %s" % (where(scope, proj), redact(v, 120)))
            if moved(v, replaced):
                new = pinned_args(tool, [str(x) for x in entry.get("args") or []], i, pkg, pin)
                print("  old: %s" % shown(entry))
                print("  new: %s" % shown(entry, new))
            todo.append((scope, proj, entry, i, v))
        elif kind == "keep":
            print("= keep %s  already %s@%s" % (where(scope, proj), pkg, pin))
        elif kind == "own" and moved(v, replaced):
            old, ov = moved(v, replaced)
            print("! own  %s  kept your own install of %s (%s); that package was renamed to %s and gets no further releases; "
                  "the framework pins %s@%s" % (where(scope, proj), old, redact(ov, 120), pkg, pkg, pin))
        elif kind == "own":
            print("! own  %s  kept your own install of %s (%s); the framework pins %s" % (where(scope, proj), pkg, redact(v, 120), pin))
        else:
            print("! other %s  not recognised as %s: left as it is" % (where(scope, proj), pkg))
    if not a.apply or not todo:
        return 0
    exe = claude_program()
    if not exe:
        print("! could not pin: `claude` is not on PATH; nothing changed. Run this where `claude --version` works.")
        return 1
    batch = exe.lower().endswith((".cmd", ".bat"))
    for scope, proj, entry, i, v in todo:
        cwd = proj if proj and os.path.isdir(proj) else None
        if scope != "user" and not cwd:
            print("! could not pin %s: its project folder no longer exists" % where(scope, proj))
            bad += 1
            continue
        old_args = [str(x) for x in entry.get("args") or []]
        new_args = pinned_args(tool, old_args, i, pkg, pin)
        if batch and any(CMD_META.search(x) for x in add_args(a.id, scope, entry, new_args) + add_args(a.id, scope, entry, old_args)):
            print("! could not pin %s: claude is a .cmd launcher, which hands its arguments to cmd.exe, and this registration "
                  "holds one of %% ! ^ & | < > \" or a line break; nothing changed" % where(scope, proj))
            bad += 1
            continue
        ok, msg = claude_mcp(["remove", a.id, "-s", scope], cwd, exe)
        if not ok:
            print("! could not pin %s: claude mcp remove failed (%s); nothing changed" % (where(scope, proj), msg))
            bad += 1
            continue
        ok, msg = claude_mcp(add_args(a.id, scope, entry, new_args), cwd, exe)
        if not ok:
            back, _ = claude_mcp(add_args(a.id, scope, entry, old_args), cwd, exe)
            print("! could not pin %s: claude mcp add failed (%s); %s" % (
                where(scope, proj), msg, "the original was added back" if back else
                "AND THE ORIGINAL COULD NOT BE ADDED BACK: re-register it with: claude mcp " + " ".join(
                    re.sub(r"=.*", "=<its value>", x) if k > 0 and add_args(a.id, scope, entry, old_args)[k - 1] == "-e" else x
                    for k, x in enumerate(add_args(a.id, scope, entry, old_args)))))
            bad += 1
            continue
        same = lambda p: os.path.realpath(p) if p else None   # Claude Code keys local scope by the physical path
        after = {(s, same(p)): e for s, p, e in registrations(a.id, vault)}.get((scope, same(proj)))
        if after and classify(after, tool, pkg, pin, set())[0] == "keep" and \
                rest(tool, [str(x) for x in after.get("args") or []], pkg, replaced) == rest(tool, old_args, pkg, replaced):
            if moved(v, replaced):
                print("%s connector moved to %s@%s (was: %s) in %s. It now changes version only when an AIOS update says so."
                      % (a.id.capitalize(), pkg, pin, redact(v, 120), where(scope, proj)))
            else:
                print("%s connector pinned to %s (was: %s) in %s. It now changes version only when an AIOS update says so."
                      % (a.id.capitalize(), pin, v, where(scope, proj)))
        else:
            print("! %s: re-registered, but the read-back does not show %s@%s with the same arguments" % (where(scope, proj), pkg, pin))
            bad += 1
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
