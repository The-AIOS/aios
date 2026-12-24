#!/usr/bin/env bash
# tests/same-path.test.sh
#
# hooks/context/_same_path.py and the five hooks that use it: provenance.py (--gate, --stamp), bus_log.py,
# floor-at-start.py, guard-venture-mount.py and suggest-agent-hint.py. One file or folder can be written in
# several ways, and each hook must answer the same for all of them. Whether letter case and accents matter
# is asked of the disk this runs on, so each system checks its own rule. Throwaway folders only.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/same-path.XXXXXX")" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
${PYBIN:-python3} - "$ROOT" "$T" <<'PY'
import json, os, shutil, subprocess, sys, unicodedata
from pathlib import Path
if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
sys.dont_write_bytecode = True
SRC, T = Path(sys.argv[1]), Path(sys.argv[2]).resolve()
sys.path.insert(0, str(SRC / "hooks" / "context"))
import _same_path as sp
results = []


def check(what, cond, detail=""):
    results.append(bool(cond))
    print(("  ✓ " if cond else "  ✗ ") + what + (f"\n      {detail}" if detail and not cond else ""))


# What this disk does, asked without the code under test.
(T / "Probe").mkdir()
CASE = (T / "pROBE").exists()                                   # True: other letter case is the same name
NFC, NFD = "caf\u00e9", unicodedata.normalize("NFD", "caf\u00e9")
(T / NFC).mkdir()
ACCENT = (T / NFD).exists()                                     # True: both forms are the same name
try:
    (T / "l").symlink_to(T / "Probe", target_is_directory=True)
    LINKS = True
except (OSError, NotImplementedError):
    LINKS = False
print(f"  this disk: letter case {'ignored' if CASE else 'matters'}, accents {'one name' if ACCENT else 'two names'}, links {'yes' if LINKS else 'no'}")

print("-- the check itself --")
box = T / "Box"
(box / "In").mkdir(parents=True)
(box / "a.md").write_text("a")
(T / "Box2").mkdir()
S = str
check("the same spelling is the same file", sp.same(S(box / "a.md"), S(box / "a.md")))
check("another file is not", not sp.same(S(box / "b.md"), S(box / "a.md")))
check("other letter case, a file that is there", sp.same(S(box / "A.MD"), S(box / "a.md")) == CASE)
check("other letter case, a file that isn't there yet", sp.same(S(box / "NEW.md"), S(box / "new.md")) == CASE)
check("other letter case in a folder on the way", sp.same(S(T / "bOX" / "new.md"), S(box / "new.md")) == CASE)
check("an accent in one character or two", sp.same(S(T / NFD / "n.md"), S(T / NFC / "n.md")) == ACCENT)
check("an accent, a file that isn't there yet", sp.same(S(box / (NFD + ".md")), S(box / (NFC + ".md"))) == ACCENT)
check("inside: a file that isn't there yet, folders below too", sp.inside(S(box / "In" / "x" / "y.md"), S(box)))
check("inside: the folder itself", sp.inside(S(box), S(box)))
check("inside: a neighbour that begins with the same letters is not", not sp.inside(S(T / "Box2" / "x.md"), S(box)))
check("inside: out again with .. is not", not sp.inside(S(box / ".." / "x.md"), S(box)))
check("inside: a folder that isn't there yet", sp.inside(S(box / "later" / "x.md"), S(box / "later"))
      and not sp.inside(S(box / "other" / "x.md"), S(box / "later")))
check("…in other letter case", sp.inside(S(box / "LATER" / "x.md"), S(box / "later")) == CASE)
check("nothing given is never the same", not sp.same("", S(box)) and not sp.inside("", S(box)))
check("a path that can't be read is no, not an error", not sp.inside("bad\0path", S(box)))
if LINKS:
    (T / "to-box").symlink_to(box, target_is_directory=True)
    check("through a link", sp.same(S(T / "to-box" / "new.md"), S(box / "new.md")) and sp.inside(S(T / "to-box" / "In"), S(box)))
if hasattr(os, "link"):
    os.link(box / "a.md", box / "second-name.md")
    check("a second name of the same file", sp.same(S(box / "second-name.md"), S(box / "a.md")))

# ── the hooks ──────────────────────────────────────────────────────────────────────────────────
root = T / "Root"
obs = root / "vault" / "00 - notes" / "context" / "observed"
obs.mkdir(parents=True)
(root / "INTENT.md").write_text("| Domain | Level |\n|---|---|\n| Observed context writes | ask |\n")
marks = T / "marks"
marks.mkdir()
(marks / "s1.json").write_text('{"sources": ["an email"]}')
home = T / "Home"
(home / ".aios" / "spawn-inbox").mkdir(parents=True)
shutil.copytree(SRC / "agents", root / "agents")
env = {k: v for k, v in os.environ.items() if k not in ("CLAUDE_AGENT_NAME", "CLAUDE_CODE_ENTRYPOINT", "AIOS_FLOOR_AT_START", "AIOS_ALLOW_MOUNT_EDIT")}
env.update(HOME=S(home), USERPROFILE=S(home), AIOS_ROOT=S(root), AIOS_PROVENANCE_DIR=S(marks),
           AIOS_BUS_LOG=S(T / "bus.jsonl"), PYTHONDONTWRITEBYTECODE="1", PYTHONUTF8="1")


def hook(script, *args, **payload):
    r = subprocess.run([sys.executable, S(SRC / "hooks" / script), *args], input=json.dumps(payload).encode(),
                       env=env, capture_output=True, timeout=60)
    return r.returncode, r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")


def other(path):
    """The part of the path below T, in other letter case."""
    return S(T / S(Path(path).relative_to(T)).swapcase())


print("-- provenance.py --gate --")
def asks(path):
    return '"ask"' in hook("context/provenance.py", "--gate", session_id="s1", tool_input={"file_path": S(path)})[1]
check("INTENT.md asks", asks(root / "INTENT.md"))
check("INTENT.md in other letter case", asks(other(root / "INTENT.md")) == CASE)
check("a note in observed/ that isn't there yet asks", asks(obs / "new.md"))
check("…in other letter case", asks(other(obs / "new.md")) == CASE)
check("a note elsewhere doesn't", not asks(root / "vault" / "x.md"))
if LINKS:
    (T / "to-obs").symlink_to(obs, target_is_directory=True)
    check("observed/ through a link asks", asks(T / "to-obs" / "new.md"))
(root / "INTENT.md").rename(root / "kept")
check("INTENT.md that isn't there yet, in other letter case", asks(root / "INTENT.md") and asks(other(root / "INTENT.md")) == CASE)
(root / "kept").rename(root / "INTENT.md")
if not CASE:
    twin = Path(other(obs))
    twin.mkdir(parents=True)
    check("a separate folder whose name differs only in case doesn't ask", not asks(twin / "new.md"))

print("-- provenance.py --stamp --")
def stamped(path, given):
    Path(path).write_text("body\n")
    hook("context/provenance.py", "--stamp", session_id="s1", tool_input={"file_path": S(given)})
    return "provenance: external" in Path(path).read_text(encoding="utf-8")
n = root / "vault" / "n.md"
check("a note in the vault is stamped", stamped(n, n))
check("…written in other letter case", stamped(n, other(n)) == CASE)
check("a note outside it isn't", not stamped(T / "o.md", T / "o.md"))

print("-- bus_log.py --hook --")
def logged(path, text):
    hook("context/bus_log.py", "--hook", tool_input={"file_path": S(path), "content": json.dumps({"prompt": text})})
    log = T / "bus.jsonl"
    return log.exists() and text in log.read_text(encoding="utf-8")
inbox = home / ".aios" / "spawn-inbox"
check("a request in the inbox is recorded", logged(inbox / "a.json", "one"))
check("…in other letter case", logged(T / "hOME" / ".AIOS" / "Spawn-Inbox" / "b.json", "two") == CASE)
if LINKS:
    (T / "to-inbox").symlink_to(inbox, target_is_directory=True)
    check("…through a link", logged(T / "to-inbox" / "c.json", "three"))
check("a file elsewhere isn't", not logged(home / "d.json", "four"))

print("-- floor-at-start.py --")
def floor(cwd):
    env["CLAUDE_CODE_ENTRYPOINT"] = "sdk-cli"     # INTENT.md alone: quick, and enough to see that it answers
    try:
        return "Observed context writes" in hook("context/floor-at-start.py", session_id="f", source="startup", cwd=S(cwd))[1]
    finally:
        del env["CLAUDE_CODE_ENTRYPOINT"]
check("a session in the framework's folder gets it", floor(root) and floor(root / "vault"))
check("…in other letter case", floor(other(root / "vault")) == CASE)
check("a session elsewhere doesn't", not floor(T))

print("-- suggest-agent-hint.py --")
def hinted(cwd):
    return "accountant" in hook("agents/suggest-agent-hint.py", prompt="help me with this quarter bookkeeping and taxes please", cwd=S(cwd))[1]
check("a session in the framework's folder gets the hint", hinted(root))
check("…in other letter case", hinted(other(root)) == CASE)
check("a session elsewhere doesn't", not hinted(T))

print("-- guard-venture-mount.py --")
acme = root / "vault" / "00 - notes" / "context" / "ventures" / "acme"
own = acme.parent / "own"
acme.mkdir(parents=True)
own.mkdir()
(acme / ".acme-sync").write_text("repo=acme-context\n")
def blocked(path):
    rc, _, err = hook("context/guard-venture-mount.py", tool_name="Write", tool_input={"file_path": S(path)})
    return rc == 2 and "acme-context" in err
check("a file in a mounted company's folder is blocked", blocked(acme / "a.md") and blocked(acme / "deep" / "a.md"))
check("…in other letter case", blocked(other(acme / "a.md")) == CASE)
if LINKS:
    (T / "to-acme").symlink_to(acme, target_is_directory=True)
    check("…through a link", blocked(T / "to-acme" / "a.md"))
check("the operator's own venture isn't", not blocked(own / "a.md") and not blocked(acme.parent / "_index.md"))
print(f"── RESULT: {sum(results)} passed, {len(results) - sum(results)} failed ──")
sys.exit(0 if all(results) else 1)
PY
