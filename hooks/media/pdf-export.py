#!/usr/bin/env python3
"""pdf-export — render an HTML report to PDF with a private Chrome profile.

    uv run ~/aios/hooks/media/pdf-export.py <report.html> <output.pdf>

Headless Chrome without a private `--user-data-dir` cannot start while the
operator's own Chrome is open: it exits 0 and writes nothing, so the previous PDF
stays in place and reads as freshly rendered (#363). This helper finds
Chrome/Chromium on each OS (same discovery as `page-fit.py`), renders into a
private profile, writes to a fresh temp file beside the destination, checks the
file is non-empty and newer than the start, then moves it into place atomically.

The browser is handed absolute paths (file:// URL for the HTML), so Windows and
Git Bash need no `cygpath` conversion at the call site.

Exit codes:
    0  PDF written to <output.pdf> (verified non-empty and fresh)
    1  Chrome ran but produced no fresh, non-empty PDF — destination untouched
    2  could not run: no browser, unreadable HTML, bad arguments
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")


def browsers():
    """Candidate Chrome/Chromium binaries, most specific first. Env override wins."""
    env = os.environ.get("AIOS_CHROME")
    if env:
        yield env
    yield "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    yield "/Applications/Chromium.app/Contents/MacOS/Chromium"
    for name in ("google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "chrome"):
        found = shutil.which(name)
        if found:
            yield found
    for root in (os.environ.get("PROGRAMFILES"), os.environ.get("PROGRAMFILES(X86)"),
                 os.environ.get("LOCALAPPDATA")):
        if root:
            yield os.path.join(root, "Google", "Chrome", "Application", "chrome.exe")


def find_browser():
    return next((b for b in browsers() if b and os.path.isfile(b)), None)


def fresh_pdf(path, started):
    """A usable render: the file exists, is non-empty, and was written after `started`."""
    if not os.path.isfile(path):
        return False, "no file written"
    if os.path.getsize(path) == 0:
        return False, "file is empty"
    if os.path.getmtime(path) < started:
        return False, "file was not written during this run"
    return True, None


def render(html, out, browser=None, timeout=120):
    """Render `html` to `out`. Returns (exit code, message)."""
    started = time.time()
    if not os.path.isfile(html):
        return 2, "cannot read %s" % html
    browser = browser or find_browser()
    if not browser:
        return 2, "no Chrome/Chromium found (set AIOS_CHROME)"
    out_dir = os.path.dirname(os.path.abspath(out)) or "."
    os.makedirs(out_dir, exist_ok=True)
    profile = tempfile.mkdtemp(prefix="pdf-export-profile-")
    fd, tmp_pdf = tempfile.mkstemp(prefix=".pdf-export-", suffix=".pdf", dir=out_dir)
    os.close(fd)
    os.unlink(tmp_pdf)  # Chrome writes a new file at this path; it must not exist yet
    try:
        cmd = [browser,
               "--headless",
               "--disable-gpu",
               "--no-first-run",
               "--no-pdf-header-footer",
               "--user-data-dir=" + profile,
               "--print-to-pdf=" + os.path.abspath(tmp_pdf),
               Path(html).resolve().as_uri()]
        try:
            proc = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                                  timeout=timeout)
        except (OSError, subprocess.TimeoutExpired) as e:
            return 2, "browser did not run: %s" % e
        ok, why = fresh_pdf(tmp_pdf, started)
        if not ok:
            return 1, ("Chrome exited %s but produced no fresh PDF (%s) — %s untouched"
                       % (proc.returncode, why, out))
        os.replace(tmp_pdf, out)  # atomic: same directory, same filesystem
        return 0, out
    finally:
        shutil.rmtree(profile, ignore_errors=True)
        if os.path.exists(tmp_pdf):
            try:
                os.unlink(tmp_pdf)
            except OSError:
                pass


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("html")
    ap.add_argument("pdf")
    a = ap.parse_args(argv)
    code, msg = render(a.html, a.pdf)
    if code == 0:
        print(msg)
    else:
        print("pdf-export: %s" % msg, file=sys.stderr)
    return code


if __name__ == "__main__":
    sys.exit(main())
