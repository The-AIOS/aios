#!/usr/bin/env python3
"""Every text-mode file read or write under hooks/ must name its encoding.

Without `encoding=`, Python uses the locale's encoding: UTF-8 on macOS and most Linux, but cp1252
on a stock Windows install. A hook that writes a note with an accent, or reads ~/.claude.json with
a non-ASCII display name, then mis-decodes or raises on Windows only. CI runs on ubuntu, where the
default happens to be UTF-8, so the class is invisible there by construction; this lint is what
makes it visible. The sweep that cleared the existing sites read each one first (most sit in the
credential and quota code), so this check went green only after that sweep, never before.

Also the Python a hooks/ document tells the operator to run (#512): ```python blocks, and the body
of a `python3 - <<'PY'` heredoc inside any fenced block, in hooks/**/*.md. A snippet run by hand on
Windows reads and writes with the same cp1252 default.

What counts: builtin `open()` and `.open()` / `.read_text()` / `.write_text()` on a path, in text
mode, with no `encoding=` keyword. Binary mode (`"rb"`, `"wb"`, ...) is exempt, as are `Image.open`,
`os.open` and friends. Parsed with `ast`, not a regex, so a call split across lines still counts and
a string that merely contains "open(" does not.

A self-check runs first: a known-bad snippet must be flagged and a known-good one must not, so a
lint that silently matches nothing cannot pass. Exit 0 clean · 1 sites found · 2 self-check failed.
"""
import ast
import os
import sys

if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
NOT_PATHS = {"Image", "os", "io", "gzip", "tarfile", "zipfile", "webbrowser", "codecs",
             "subprocess", "fitz", "tempfile"}


def sites(src):
    found = []
    for n in ast.walk(ast.parse(src)):
        if not isinstance(n, ast.Call):
            continue
        f = n.func
        if isinstance(f, ast.Name) and f.id == "open":
            builtin = True
        elif (isinstance(f, ast.Attribute) and f.attr in ("open", "read_text", "write_text")
              and not (isinstance(f.value, ast.Name) and f.value.id in NOT_PATHS)):
            builtin = False
        else:
            continue
        if "encoding" in {k.arg for k in n.keywords}:
            continue
        mode = None
        pos = n.args[1] if builtin and len(n.args) >= 2 else (n.args[0] if not builtin and f.attr == "open" and n.args else None)
        if isinstance(pos, ast.Constant) and isinstance(pos.value, str):
            mode = pos.value
        for k in n.keywords:
            if k.arg == "mode" and isinstance(k.value, ast.Constant):
                mode = k.value.value
        if mode and "b" in mode:
            continue
        found.append(n.lineno)
    return found


HEREDOC = __import__("re").compile(r"""(?:python3?|py(?:\s+-3)?)\s+-\s+.*<<-?\s*['"]?(\w+)['"]?""")


def md_python(text):
    """(first line number, source) of every Python snippet in a Markdown document."""
    out, lines, i = [], text.split("\n"), 0
    while i < len(lines):
        fence = lines[i].lstrip()
        if not fence.startswith("```"):
            i += 1
            continue
        lang = fence[3:].strip().lower()
        j = i + 1
        while j < len(lines) and not lines[j].lstrip().startswith("```"):
            j += 1
        body = lines[i + 1:j]
        if lang in ("python", "py", "python3"):
            out.append((i + 2, "\n".join(body)))
        else:
            k = 0
            while k < len(body):
                m = HEREDOC.search(body[k])
                if m:
                    end = next((e for e in range(k + 1, len(body)) if body[e].strip() == m.group(1)), len(body))
                    out.append((i + 2 + k + 1, "\n".join(body[k + 1:end])))
                    k = end
                k += 1
        i = j + 1
    return out


def md_sites(text):
    found = []
    for start, src in md_python(text):
        try:
            found += [start + ln - 1 for ln in sites(src)]
        except SyntaxError:
            continue   # a fragment with placeholders: not runnable as written, so not judged
    return found


def self_check():
    bad = 'import json\nd = json.load(open(p))\nq.write_text(s)\nwith open(x, "w") as f:\n    pass\n'
    good = ('d = open(p, encoding="utf-8")\nb = open(p, "rb")\nImage.open(p)\nq.read_text(encoding="utf-8")\n'
            'with open(x, mode="wb") as f:\n    pass\n')
    md = ("text\n```bash\npython3 - <<'PY'\nimport json\nd = json.load(open(p))\nPY\n```\n"
          "```python\nwith open(x, \"w\", encoding=\"utf-8\") as f:\n    pass\n```\n")
    return len(sites(bad)) == 3 and sites(good) == [] and md_sites(md) == [5]


def main():
    if not self_check():
        print("lint-text-encoding: SELF-CHECK FAILED -- the detector no longer flags a known-bad call")
        return 2
    hits = []
    hooks = os.path.join(ROOT, "hooks")
    for dirpath, dirnames, files in os.walk(hooks):
        dirnames[:] = [d for d in dirnames if d not in ("custom", "node_modules", ".venv", "__pycache__")]
        for fn in sorted(files):
            if not fn.endswith((".py", ".md")):
                continue
            p = os.path.join(dirpath, fn)
            with open(p, encoding="utf-8") as fh:
                src = fh.read()
            for ln in (sites(src) if fn.endswith(".py") else md_sites(src)):
                hits.append("%s:%d" % (os.path.relpath(p, ROOT), ln))
    if hits:
        print("lint-text-encoding: text IO with no encoding= (cp1252 on Windows):\n")
        for h in hits:
            print("  " + h)
        print('\nAdd encoding="utf-8" to each call (and read the site first: what wrote that file?).')
        return 1
    print("lint-text-encoding: clean -- every text-mode open/read_text/write_text in hooks/, and in the Python its documents show, names its encoding")
    return 0


if __name__ == "__main__":
    sys.exit(main())
