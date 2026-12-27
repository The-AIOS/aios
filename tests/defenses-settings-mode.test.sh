#!/usr/bin/env bash
# tests/defenses-settings-mode.test.sh
#
# hooks/install/defenses.py, write(): a change of the defenses keeps the settings file's permissions, each run
# writes through a temp file of its own that only the owner can open, and an error leaves the settings as they
# were with nothing beside them. The backup is created 0600 too, here and in install-settings.py (#672).
# Runs on Windows too, where the permission checks don't apply and the rest does. Throwaway folders only.
# Usage: bash tests/defenses-settings-mode.test.sh [repo-root]. Written for bash 3.2.
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
T="$(mktemp -d "${TMPDIR:-/tmp}/dfm.XXXXXX")" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
${PYBIN:-python3} - "$ROOT" "$T" <<'PY'
import importlib.util, json, os, shutil, stat, sys
from pathlib import Path
if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
sys.dont_write_bytecode = True
ROOT, T = Path(sys.argv[1]), Path(sys.argv[2]).resolve()
POSIX = os.name == "posix"
results = []


def check(what, cond, detail=""):
    results.append(bool(cond))
    print(("  ok   " if cond else "  FAIL ") + what + (f"\n       {detail}" if detail and not cond else ""))


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), str(ROOT / "hooks" / "install" / (name + ".py")))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


df, ins = load("defenses"), load("install-settings")
OLD, NEW = {"env": {"A": "old"}}, {"env": {"A": "new"}, "note": "ñ"}


def fresh(name, mode=None):
    """A folder of its own with a settings file at `mode`, or none, and the switch pointed at it."""
    d = T / name
    d.mkdir()
    f = d / "settings.json"
    if mode is not None:
        f.write_text(json.dumps(OLD), encoding="utf-8")
        os.chmod(f, mode)
    df.SETTINGS = str(f)
    return f


def mode(f):
    return stat.S_IMODE(os.stat(f).st_mode)


def names(f):
    return sorted(p.name for p in f.parent.iterdir())


def read(f):
    return json.loads(f.read_text(encoding="utf-8"))


class Seen:
    """Runs the real os.replace, after noting the temp file it was given."""
    def __init__(self, fail=False):
        self.fail, self.temps, self.real = fail, [], os.replace

    def __enter__(self):
        os.replace = self
        return self

    def __exit__(self, *a):
        os.replace = self.real

    def __call__(self, src, dst):
        self.temps.append(str(src))
        if self.fail:
            raise OSError("no room")
        self.real(src, dst)


print("defenses: the settings file's permissions")
os.umask(0o022)
if POSIX:
    for m in (0o600, 0o644, 0o640):
        f = fresh("keep-%o" % m, m)
        df.write(NEW)
        baks = [p for p in f.parent.iterdir() if p.name.endswith(".bak")]
        check("a settings file at %04o is still %04o after a change, and so is its backup" % (m, m),
              mode(f) == m and read(f) == NEW and len(baks) == 1 and mode(baks[0]) == m, "%04o %s" % (mode(f), names(f)))
    f = fresh("none")
    df.write(NEW)
    check("a settings file that didn't exist starts at 0600", mode(f) == 0o600 and read(f) == NEW, "%04o" % mode(f))
    # Through a link: the file it points at keeps its mode, and the link stays a link.
    f = fresh("link")
    target = T / "link-target.json"
    target.write_text(json.dumps(OLD), encoding="utf-8")
    os.chmod(target, 0o600)
    f.symlink_to(target)
    df.write(NEW)
    check("a linked settings file: the link stays, and the file it points at keeps 0600",
          f.is_symlink() and mode(target) == 0o600 and read(target) == NEW, "%04o" % mode(target))
    # While it is being written, only the owner can open it, whatever mode it ends with.
    f = fresh("while", 0o644)
    seen, dump = [], json.dump

    def look_first(d, fh, **k):
        seen.extend(mode(p) for p in f.parent.glob("*.tmp"))
        return dump(d, fh, **k)
    json.dump = look_first
    try:
        df.write(NEW)
    finally:
        json.dump = dump
    check("the temp file is 0600 while it is being written", seen == [0o600], str(seen))
    # The backup too: copy2 fills it, then calls copystat, which sets the mode. Both programs that write the settings.
    for name, write in (("defenses.py", lambda f: df.write(NEW)), ("install-settings.py", lambda f: ins.write_json(str(f), NEW))):
        for m in (0o600, 0o644):
            f = fresh("backup-%s-%o" % (name, m), m)
            seen, copystat = [], shutil.copystat

            def look_first(src, dst, **k):
                seen.append((mode(dst), read(Path(dst)) == OLD))
                return copystat(src, dst, **k)
            shutil.copystat = look_first
            try:
                write(f)
            finally:
                shutil.copystat = copystat
            baks = [p for p in f.parent.iterdir() if p != f]
            check("%s: the backup of a %04o file is 0600 while it is copied, then %04o" % (name, m, m),
                  seen == [(0o600, True)] and len(baks) == 1 and mode(baks[0]) == m and mode(f) == m and read(f) == NEW,
                  "%s %s" % (seen, names(f)))

f = fresh("own-name", 0o600)
with Seen() as s:
    df.write(NEW)
    df.write(OLD)
check("each run writes through a temp file of its own", len(set(s.temps)) == 2 and not list(f.parent.glob("*.tmp")), str(s.temps))
# A file someone else left under the name every run used to share is neither used nor touched.
f = fresh("old-name", 0o600)
left = Path(str(f) + ".aios-defenses.tmp")
left.write_text("theirs", encoding="utf-8")
df.write(NEW)
check("a file left under the old fixed name is not used", read(f) == NEW and left.exists() and left.read_text(encoding="utf-8") == "theirs")

for what, bad in (("the file can't be put in place", None), ("the settings can't be written out", {"x": object()})):
    f = fresh("error-" + ("replace" if bad is None else "dump"), 0o600)
    raised = False
    with Seen(fail=bad is None):
        try:
            df.write(NEW if bad is None else bad)
        except (OSError, TypeError):
            raised = True
    check("when %s: the error is passed on, the settings are as they were, and nothing is left beside them" % what,
          raised and read(f) == OLD and names(f) == ["settings.json"] and (not POSIX or mode(f) == 0o600), str(names(f)))
# Read-only settings: the change goes through or fails, by the system; either way no temp file stays.
f = fresh("read-only", 0o444)
try:
    df.write(NEW)
    done = read(f) == NEW
except OSError:
    done = read(f) == OLD and names(f) == ["settings.json"]
check("a read-only settings file: no temp file is left", done and not list(f.parent.glob("*.tmp")), str(names(f)))
for p in T.rglob("*"):
    if p.is_file() and not p.is_symlink():
        os.chmod(p, 0o600)

print("\n-- %d passed, %d failed --" % (sum(results), len(results) - sum(results)))
sys.exit(0 if results and all(results) else 1)
PY
