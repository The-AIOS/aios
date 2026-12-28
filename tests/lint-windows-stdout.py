#!/usr/bin/env python3
"""Every hook that PRINTS non-ASCII must guard Windows stdout.

Windows consoles default to cp1252. A `print()` carrying an em dash, an arrow or
an emoji raises UnicodeEncodeError there and aborts the script — so on Windows the
failure is not a mangled character, it is the tool not running. The framework's
own prose style uses em dashes liberally, which makes this a standing trap rather
than an edge case: `hooks/vault/buffer-status.py` scored 18 passed / 5 failed on Windows
purely from its report line, while passing 23 / 0 everywhere else.

Three hooks already carried the guard (`pipeline-executor.py`, `route-insight.py`,
`claude-identity/context-monitor.py`), so the convention existed and was simply
applied inconsistently. A rule that lives only in three files is folklore; this is
the check that makes it a contract.

The same line sets the line ending (#644). A text stdout on Windows turns each newline into CRLF,
and a shell step that reads the output then compares lines that never match, in silence. So a hook
whose output a command's shell step redirects to a file, pipes, or captures must carry the guard with
newline="\\n" in it, whether or not it prints non-ASCII. The list is read from the commands, not kept here.

Exit 0 = clean · 1 = a hook prints non-ASCII without the guard, or its captured output ends in CRLF.
"""
import io
import os
import re
import sys

# This linter ECHOES the offending source lines, which are non-ASCII by
# definition — so without the very guard it enforces, it crashes on cp1252
# while reporting the defect. Found by mutating a hook to see the red line.
if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
PRINTS = re.compile(r"print\(|sys\.std(?:out|err)\.write")


def prints_non_ascii(src):
    """Lines that emit output AND carry a byte no cp1252 console can encode."""
    hits = []
    for n, line in enumerate(src.splitlines(), 1):
        if PRINTS.search(line) and any(ord(c) > 127 for c in line):
            hits.append((n, line.strip()[:88]))
    return hits


def reads_and_prints(src):
    """A hook that reads file contents or names AND prints — its output is file-derived."""
    reads = re.search(r"\bopen\(|\.read_text\(|os\.listdir\(|\.iterdir\(|glob\(", src)
    prints = re.search(r"^\s*print\(|sys\.std(?:out|err)\.write\(", src, re.M)
    return bool(reads and prints)


RUNS = re.compile(r"(?:python3|uv run)\s[^|;&>`]*?(hooks/[\w./-]+\.py)[\"']?(?P<rest>[^`]*)")
TAKEN = re.compile(r"(?<![0-9&])>\s*[\"$~/]|(?<!\|)\|(?!\|)")
VAR = re.compile(r'^\s*([A-Z_]+)="?[^"\n]*?(hooks/[\w./-]+\.py)"?\s*$')


def captured():
    """{hook: where} for every hook whose output a fenced shell step in a command file reads."""
    out = {}
    folder = os.path.join(ROOT, "plugins", "aios", "commands")
    for fn in sorted(os.listdir(folder)):
        if not fn.endswith(".md"):
            continue
        fenced, names = False, {}
        for n, line in enumerate(io.open(os.path.join(folder, fn), encoding="utf-8"), 1):
            if line.lstrip().startswith("```"):
                fenced, names = not fenced, {}
                continue
            if not fenced or line.lstrip().startswith("#"):
                continue
            v = VAR.match(line)
            if v:
                names[v.group(1)] = v.group(2)
            for name, path in names.items():
                line = line.replace('"$%s"' % name, '"%s"' % path)
            for m in RUNS.finditer(line):
                rest = re.sub(r"<[\w./ -]+>", "", m.group("rest"))   # <input_file> is a placeholder, not a redirect
                if TAKEN.search(rest) or line[:m.start()].rstrip().endswith("$("):
                    out.setdefault(m.group(1), "%s:%d" % (fn, n))
    return out


def crlf_hooks():
    """Captured hooks that leave Windows' CRLF in place, a hook with no guard at all included."""
    bad = []
    for rel, where in sorted(captured().items()):
        p = os.path.join(ROOT, *rel.split("/"))
        if not os.path.isfile(p):
            continue
        src = io.open(p, encoding="utf-8").read()
        if not re.search(r'sys\.stdout\.reconfigure\([^)]*newline="\\n"', src):
            bad.append((rel, where))
    return bad


def main():
    bad = []
    for dirpath, dirnames, filenames in os.walk(os.path.join(ROOT, "hooks")):
        dirnames[:] = [d for d in dirnames if d not in {"__pycache__", ".venv", "custom"}]
        for fn in sorted(filenames):
            if not fn.endswith(".py"):
                continue
            p = os.path.join(dirpath, fn)
            src = io.open(p, encoding="utf-8").read()
            hits = prints_non_ascii(src)
            # The runtime half of the class: a hook whose OWN source is pure ASCII still
            # prints non-ASCII when it prints what it READ — vault headings, file names,
            # request payloads. context-floor.py was exactly that: ASCII source, and on a
            # cp1252 console it crashed on the first "→" in a heading and emitted nothing.
            if not hits and reads_and_prints(src):
                hits = [(0, "prints text read from files (non-ASCII arrives at runtime)")]
            if not hits:
                continue
            if "reconfigure(encoding=" in src:
                continue
            rel = os.path.relpath(p, ROOT).replace(os.sep, "/")
            bad.append((rel, hits))

    crlf = crlf_hooks()
    for rel, where in crlf:
        print('lint-windows-stdout: %s: a shell step reads its output (%s), and on Windows it ends every line with CRLF.' % (rel, where))
        print('  Use sys.stdout.reconfigure(encoding="utf-8", newline="\\n").')
    if not bad and crlf:
        return 1
    if not bad:
        print("lint-windows-stdout: clean — every non-ASCII-printing hook guards Windows stdout")
        return 0

    print("lint-windows-stdout: these hooks print non-ASCII with no Windows stdout guard.")
    print("On a cp1252 console each raises UnicodeEncodeError and the tool does not run.\n")
    for rel, hits in bad:
        print(f"  {rel}")
        for n, line in hits[:3]:
            print(f"    {n}: {line}")
        if len(hits) > 3:
            print(f"    ... and {len(hits) - 3} more")
    print("\nAdd, after the imports (the form already used by pipeline-executor.py):\n")
    print('    if sys.platform == "win32":')
    print('        sys.stdout.reconfigure(encoding="utf-8")')
    print('        sys.stderr.reconfigure(encoding="utf-8")')
    return 1


if __name__ == "__main__":
    sys.exit(main())
