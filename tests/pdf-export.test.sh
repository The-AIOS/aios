#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# hooks/media/pdf-export.py — a PDF export is verified fresh before it replaces the
# destination (#363).
#
# WHY
# /learned, /weekly-learnings and /role-report each ran headless Chrome with no
# --user-data-dir, writing straight over the destination. When the operator's
# Chrome is already open that Chrome exits 0 and writes nothing, so the previous
# PDF stayed in place and read as freshly rendered. The helper renders with a
# private profile into a fresh temp file, verifies non-empty + newer than the
# start, then moves it into place atomically.
#
# The failure shape this pins: a stale destination is never reported as rendered,
# and the three commands use the one helper instead of their own Chrome command.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ✓ %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  ✗ %s\n      %s\n' "$1" "${2:-}"; }
PY="${PYBIN:-python3}"
H=hooks/media/pdf-export.py
T="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT

OUT="$("$PY" - "$H" "$T" 2>/dev/null <<'PYEOF'
import glob, importlib.util, json, os, sys, time

H, T = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("pe", H)
pe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pe)

def check(label, cond, detail=""):
    print(("OK" if cond else "NO") + "\t" + label + ("\t" + detail if detail else ""))

html = os.path.join(T, "report.html")
with open(html, "w", encoding="utf-8") as f:
    f.write("<html><body>report</body></html>")

log = os.path.join(T, "browser.log")
fb = os.path.join(T, "fake-chrome")
with open(fb, "w", encoding="utf-8") as f:
    f.write('''#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
with open(os.environ["FAKE_LOG"], "a", encoding="utf-8") as fh:
    fh.write(json.dumps(args) + "\\n")
out = next(a.split("=", 1)[1] for a in args if a.startswith("--print-to-pdf="))
mode = os.environ.get("FAKE_MODE", "ok")
if mode == "ok":
    with open(out, "wb") as fh:
        fh.write(b"%PDF-1.4 fresh")
elif mode == "empty":
    with open(out, "wb") as fh:
        pass
elif mode == "stale":
    with open(out, "wb") as fh:
        fh.write(b"%PDF-1.4 old")
    os.utime(out, (1, 1))
''')
os.chmod(fb, 0o755)
os.environ["FAKE_LOG"] = log

def calls():
    with open(log, encoding="utf-8") as f:
        return [json.loads(line) for line in f if line.strip()]

def arg(args, prefix):
    return next((a.split("=", 1)[1] for a in args if a.startswith(prefix)), None)

# ── success: fresh temp file, private profile, atomic move into place ────────
os.environ["FAKE_MODE"] = "ok"
out_dir = os.path.join(T, "out dir")
out = os.path.join(out_dir, "report one.pdf")
code, msg = pe.render(html, out, browser=fb)
check("successful render returns 0", code == 0, msg)
with open(out, "rb") as f:
    got = f.read()
check("PDF is moved into place", got == b"%PDF-1.4 fresh")
args = calls()[-1]
profile = arg(args, "--user-data-dir=")
check("private --user-data-dir is passed", bool(profile))
check("headless + no header/footer flags passed",
      "--headless" in args and "--no-pdf-header-footer" in args)
tmp_pdf = arg(args, "--print-to-pdf=")
check("Chrome writes a fresh temp file, not the destination",
      bool(tmp_pdf) and os.path.abspath(tmp_pdf) != os.path.abspath(out)
      and ".pdf-export-" in os.path.basename(tmp_pdf))
check("HTML is passed as a file:// URI",
      args[-1].startswith("file://") and "report.html" in args[-1])
check("private profile is removed after the render", not os.path.exists(profile))
check("no temp PDF left beside the destination",
      not glob.glob(os.path.join(out_dir, ".pdf-export-*")))

# ── failure shapes: stale destination is never reported as rendered ───────────
for mode, label in (("nothing", "Chrome exits 0 writing nothing"),
                    ("empty", "Chrome writes an empty file"),
                    ("stale", "Chrome writes an old-mtime file")):
    dest = os.path.join(T, "dest-%s.pdf" % mode)
    with open(dest, "wb") as f:
        f.write(b"STALE PDF")
    os.environ["FAKE_MODE"] = mode
    code, msg = pe.render(html, dest, browser=fb)
    check("%s -> exit 1" % label, code == 1, msg)
    with open(dest, "rb") as f:
        kept = f.read()
    check("%s -> destination untouched" % label, kept == b"STALE PDF")

# ── verification predicate ───────────────────────────────────────────────────
probe = os.path.join(T, "probe.pdf")
with open(probe, "wb") as f:
    f.write(b"x")
ok_, _ = pe.fresh_pdf(probe, time.time() - 10)
check("fresh_pdf accepts a non-empty file newer than the start", ok_)
ok_, _ = pe.fresh_pdf(probe, time.time() + 100)
check("fresh_pdf rejects a file older than the start", not ok_)
empty = os.path.join(T, "empty.pdf")
open(empty, "wb").close()
ok_, _ = pe.fresh_pdf(empty, 0)
check("fresh_pdf rejects an empty file", not ok_)
ok_, _ = pe.fresh_pdf(os.path.join(T, "missing.pdf"), 0)
check("fresh_pdf rejects a missing file", not ok_)

# ── a fresh private profile every run ─────────────────────────────────────────
os.environ["FAKE_MODE"] = "ok"
pe.render(html, os.path.join(T, "a.pdf"), browser=fb)
pe.render(html, os.path.join(T, "b.pdf"), browser=fb)
profiles = [arg(c, "--user-data-dir=") for c in calls()[-2:]]
check("each render uses a fresh private profile", profiles[0] != profiles[1])

# ── cannot run: no browser, missing HTML ──────────────────────────────────────
saved = pe.find_browser
pe.find_browser = lambda: None
code, _ = pe.render(html, os.path.join(T, "nobrowser.pdf"))
check("no browser -> exit 2", code == 2)
pe.find_browser = saved
code, _ = pe.render(os.path.join(T, "missing.html"), os.path.join(T, "x.pdf"), browser=fb)
check("missing HTML -> exit 2", code == 2)

# ── the three commands call the helper, not their own Chrome command ──────────
root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(H))))
for name in ("learned.md", "weekly-learnings.md", "role-report.md"):
    p = os.path.join(root, "plugins", "aios", "commands", name)
    with open(p, encoding="utf-8") as f:
        body = f.read()
    check("%s calls hooks/media/pdf-export.py" % name,
          "hooks/media/pdf-export.py" in body)
    check("%s has no inline Chrome --print-to-pdf command" % name,
          "--print-to-pdf" not in body)
    check("%s pins the helper in allowed-tools" % name,
          "Bash(uv run ~/aios/hooks/media/pdf-export.py:*)" in body)
PYEOF
)"; RC=$?
[ "$RC" -eq 0 ] || no "unit probe ran" "python exited $RC"
while IFS=$'\t' read -r v label detail; do
  [ -z "$v" ] && continue
  if [ "$v" = OK ]; then ok "$label"; else no "$label" "$detail"; fi
done <<< "$OUT"

printf '\n  %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
