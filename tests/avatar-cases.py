"""The avatar's cases, run by avatar.test.sh. Everything happens in throwaway folders: a home, an avatars
folder, a boards folder and a session registry of its own, never the real ones.

  python3 avatar-cases.py card|setup|tools
"""
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HOOKS = ROOT / "hooks" / "avatar"
BOARD, SETUP = HOOKS / "avatar-board.py", HOOKS / "avatar-setup.py"
INSTALL = ROOT / "hooks" / "install" / "install-settings.py"
sys.path.insert(0, str(HOOKS))
sys.dont_write_bytecode = True
import avatar_files as files  # noqa: E402

STATES = files.STATES
JPG, PNG = b"\xff\xd8\xff\xe0" + b"j" * 60, b"\x89PNG\r\n\x1a\n" + b"p" * 60
SECRET = "made-up-private-text-7f3a"
results = []


def check(name, cond, detail=""):
    results.append(bool(cond))
    print(("  ✓ " if cond else "  ✗ ") + name + (f"\n      {detail}" if detail and not cond else ""))


def can_link(folder: Path) -> bool:
    try:
        (folder / "l").symlink_to(folder / "t")
        (folder / "l").unlink()
        return True
    except (OSError, NotImplementedError):
        return False


def git_bash() -> str:
    """The bash that runs hooks. On Windows it is Git's, by its full path: a bare "bash" starts Windows' own."""
    found = shutil.which("bash") or ""
    if os.name == "nt" and (not found or "system32" in found.lower() or "windowsapps" in found.lower()):
        beside = [p / "bin" / "bash.exe" for p in Path(shutil.which("git") or "").parents]
        found = next((str(p) for p in beside if p.is_file()), "")
    return found


class World:
    """One computer: 'kim' has a finished look called 'day', and this computer shows kim's face."""

    def __init__(self, on=True, **avatar):
        self.root = Path(tempfile.mkdtemp(prefix="avatar-test-")).resolve()
        self.home, self.avatars = self.root / "home", self.root / "avatars"
        self.boards, self.sessions = self.root / "boards", self.root / "sessions"
        for d in (self.home / ".aios", self.home / ".claude", self.boards, self.sessions, self.avatars):
            d.mkdir(parents=True)
        self.look = self.add_look("kim", "day")
        self.avatar = {"title": "kim", "handle": "kim@test", "look": "day", **avatar}
        self.save_avatar(self.avatar)
        if on:
            self.choose({"on": True, "name": "kim"})

    def add_look(self, name, look):
        d = self.avatars / name / "looks" / look
        d.mkdir(parents=True)
        for f in files.frame_names():
            (d / f"{f}.jpg").write_bytes(JPG + f.encode() + look.encode())
        (d / "look.json").write_text(json.dumps({"accent": "#FF5D4D", "descriptor": "d"}), encoding="utf-8")
        return d

    def save_avatar(self, value):
        (self.avatars / "kim" / "avatar.json").write_text(json.dumps(value), encoding="utf-8")

    def choose(self, value):
        (self.home / ".aios" / "avatar.json").write_text(json.dumps(value), encoding="utf-8")

    def env(self, name="kim"):
        e = dict(os.environ, HOME=str(self.home), USERPROFILE=str(self.home), CLAUDE_AGENT_NAME=name,
                 AIOS_AVATARS_DIR=str(self.avatars), AIOS_BOARDS_DIR=str(self.boards),
                 AIOS_AVATAR_CHECKS=str(self.root / "checks"),
                 AIOS_SESSIONS_DIR=str(self.sessions), PYTHONDONTWRITEBYTECODE="1")
        e.pop("CLAUDE_CONFIG_DIR", None)
        return e

    def run(self, script, *args, name="kim", data=b""):
        return subprocess.run([sys.executable, str(script), *args], input=data, env=self.env(name),
                              capture_output=True, timeout=30)

    def hook(self, mood, payload=None, name="kim"):
        data = payload if isinstance(payload, bytes) else json.dumps(payload or {"session_id": "k"}).encode()
        r = self.run(BOARD, "hook", mood, name=name, data=data)
        self.silent = r.returncode == 0 and not r.stdout and not r.stderr
        return r

    def session(self, sid, **kw):
        rec = {"pid": os.getpid(), "sessionId": sid, "kind": "interactive", "nameSource": "user", **kw}
        (self.sessions / f"{sid}.json").write_text(json.dumps(rec), encoding="utf-8")

    @property
    def card(self):
        return self.boards / "kim"

    @property
    def html(self):
        p = self.card / "index.html"
        return p.read_text(encoding="utf-8") if p.exists() else ""

    @property
    def mood(self):
        p = self.home / ".aios" / ".kim-board-state"
        return json.loads(p.read_text(encoding="utf-8"))["mood"] if p.exists() else ""

    def written(self):
        """Every byte the avatar keeps outside the vault."""
        return b"".join(p.read_bytes() for d in (self.home, self.boards) for p in sorted(d.rglob("*")) if p.is_file())


def card():
    print("── who has a face ──")
    w = World(on=False)
    w.hook("working")
    check("nobody chose a face here: a hook writes nothing", w.silent and not w.html)
    w.choose({"on": False, "name": "kim"})
    w.hook("working")
    check("the choice is no: a hook writes nothing, though the pictures are there", w.silent and not w.html)
    w = World()
    w.hook("working")
    before, state = w.html, w.written()
    w.hook("waiting", name="worker")
    w.hook("notify", {"session_id": "w", "notification_type": "permission_prompt"}, name="worker")
    check("another session changes nothing on the card, and nothing about it is kept", before and w.written() == state)

    print("── the moods ──")
    w = World()
    seen = []
    for mood, payload in (("thinking", {}), ("working", {}), ("waiting", {}),
                          ("working", {"tool_name": "AskUserQuestion"}), ("waiting", {}),
                          ("notify", {"notification_type": "idle_prompt"}),
                          ("notify", {"notification_type": "permission_prompt"})):
        w.hook(mood, {"session_id": "k", **payload})
        seen.append(w.mood)
    check("a message, a tool, a turn's end, a question and a permission each show their mood",
          seen == ["thinking", "working", "waiting", "needs-you", "waiting", "waiting", "needs-you"], str(seen))
    kind = json.loads((w.card / "board.json").read_text(encoding="utf-8"))
    check("the card says it is an avatar", kind.get("kind") == "avatar" and kind.get("title") == "kim")
    w.hook("working")
    at = (w.card / "index.html").stat().st_mtime_ns
    time.sleep(0.02)
    w.hook("working")
    check("the same mood again writes nothing", (w.card / "index.html").stat().st_mtime_ns == at)
    w.hook("thinking", {"session_id": "k", "prompt": SECRET, "tool_input": {"x": SECRET}})
    check("the message Claude Code hands over is kept nowhere", SECRET.encode() not in w.written())
    (w.look / "needs-you.jpg").unlink()
    (w.look / "needs-you-blink.jpg").unlink()
    w.hook("notify", {"session_id": "k", "notification_type": "permission_prompt"})
    check("a mood without its picture borrows waiting's, and the old one leaves the card",
          'src="waiting.jpg" alt="kim, needs-you"' in w.html and not (w.card / "needs-you.jpg").exists())
    css = w.html.split("prefers-reduced-motion")[1]
    check("the system's reduced-motion setting stops every effect",
          all(k in css for k in (".b", ".z", ".q", ".p b", ".blink", ".head", ".core")))

    print("── a hook never blocks and never speaks ──")
    w = World()
    for what, args in (("a mood it doesn't know", ["hook", "dancing"]), ("no mood", ["hook"])):
        r = w.run(BOARD, *args)
        check(what, r.returncode == 0 and not r.stdout and not r.stderr, str(r))
    for what, data in (("a list", b"[1]"), ("text that isn't JSON", b"nope"), ("nothing", b""), ("bytes that aren't text", b"\xff\xfe\x00"),
                       ("nesting made to break a parser", b"[" * 200000), ("odd types", b'{"session_id": [], "tool_name": {}}')):
        w.hook("working", data)
        check(f"{what} from Claude Code", w.silent)
    for what, text in (("a list", "[]"), ("a number", "7"), ("broken JSON", "{"), ("nesting made to break a parser", "[" * 60000)):
        w = World()
        (w.avatars / "kim" / "avatar.json").write_text(text)
        w.hook("working")
        check(f"{what} in avatar.json: silent, and no card", w.silent and not w.html)
        w = World()
        (w.look / "look.json").write_text(text)
        w.hook("working")
        check(f"{what} in look.json: silent, and the card still shows", w.silent and "working.jpg" in w.html)
    w = World()
    shutil.rmtree(w.boards)
    w.boards.write_text("not a folder")
    w.hook("working")
    check("a place it can't write to", w.silent)

    print("── what a hook opens ──")
    for look in ("../../../outside", "..", "/etc", "a/b", "day/", "", None, ["day"], "x" * 65, "day\n", "nul"):
        w = World(look=look)
        out = w.root / "outside"
        out.mkdir()
        (out / "waiting.jpg").write_bytes(JPG)
        w.hook("working")
        check(f"a look named {look!r:.40} is refused", w.silent and not w.html)
    w = World()
    (w.look / "waiting.jpg").write_text(SECRET)
    w.hook("working")
    check("a text file named waiting.jpg is not a picture", w.silent and SECRET.encode() not in w.written() and not w.html)
    w = World()
    (w.look / "working.jpg").write_bytes(JPG + b"0" * files.FRAME_CAP)
    w.hook("working")
    check("a picture over the size cap is left out", w.silent and not (w.card / "working.jpg").exists() and w.html)
    if can_link(w.root):
        for what in ("picture", "look.json", "look folder", "session folder", "avatars folder"):
            w = World()
            out = w.root / "outside"
            real = {"picture": w.look / "waiting.jpg", "look.json": w.look / "look.json", "look folder": w.look,
                    "session folder": w.avatars / "kim", "avatars folder": w.avatars}[what]
            shutil.move(str(real), str(out))
            if what == "look.json":
                out.write_text(json.dumps({"lines": {"working": SECRET}}))
            elif what == "picture":
                out.write_bytes(JPG + SECRET.encode())   # even a real picture isn't followed out of the folder
            real.symlink_to(out, target_is_directory=out.is_dir())
            w.hook("working")
            ok = w.silent and SECRET.encode() not in w.written()
            check(f"a link in place of the {what} is not followed", ok and (what == "look.json" or not w.html))
        w = World()
        (w.root / "mine").mkdir()
        w.card.symlink_to(w.root / "mine", target_is_directory=True)
        w.hook("working")
        check("a link in place of the card's folder is not written through", w.silent and not list((w.root / "mine").iterdir()))
    else:
        print("  - this account can't make links, so the link cases were not run")
    if hasattr(os, "mkfifo"):
        for name in ("look.json", "waiting.jpg", "working.jpg"):
            w = World()
            (w.look / name).unlink()
            os.mkfifo(w.look / name)
            t = time.time()
            w.hook("working")
            check(f"a pipe named {name} doesn't hold the hook up", w.silent and time.time() - t < 3)
        w = World()
        (w.look / "working.jpg").unlink()
        os.mkfifo(w.look / "working.jpg")
        fd = os.open(w.look / "working.jpg", os.O_RDWR)   # held open, with a picture waiting in it
        os.write(fd, JPG)
        w.hook("working")
        os.close(fd)
        for what, path in (("this computer's choice", lambda w: w.home / ".aios" / "avatar.json"),
                           ("the card's state", lambda w: w.home / ".aios" / ".kim-board-state"),
                           ("the list of who needs you", lambda w: w.home / ".aios" / ".fleet-needs.json"),
                           ("a session's file", lambda w: w.sessions / "x.json"),
                           ("a picture on the card", lambda w: w.card / "waiting.jpg")):
            p = World(fleet=True)
            p.hook("working")
            path(p).unlink(missing_ok=True)
            os.mkfifo(path(p))
            try:
                p.hook("waiting")
                quick = p.silent
            except subprocess.TimeoutExpired:
                quick = False
            check(f"a pipe in place of {what} doesn't hold the hook up", quick)
        check("a pipe that holds a picture is still not a picture", w.silent and w.html and not (w.card / "working.jpg").exists())

    print("── what reaches the page ──")
    evil = '"><script>x</script>'
    w = World(title=evil, handle=evil + "@" + evil, accent="#FF5;}</style><script>", lines={"working": evil, "waiting": ["x"], "x": "y"})
    (w.look / "look.json").write_text(json.dumps({"accent": "#12345g", "core": {"working": ["0%;x:url(http://a)", 5], "waiting": [50, 1e999]},
                                                  "lines": "no"}))
    w.hook("working")
    check("text is escaped, and a colour that isn't hex is dropped",
          w.html and "<script" not in w.html and "--accent:#FF5;" not in w.html and "&lt;script&gt;" in w.html)
    check("a light position that isn't two numbers is dropped", "url(http" not in w.html and '<i class="core"' not in w.html)
    for bad in ([50, 1e999], [50, float("nan")], [-1, 5], [5, 101], [5], [5, 5, 5], [True, 5], {"0": 5}, 5, [10**400, 5]):
        w = World()
        (w.look / "look.json").write_text(json.dumps({"core": {"working": bad}}))
        w.hook("working")
        check(f"a light at {str(bad):.24} is dropped, and the card still shows", w.silent and "working.jpg" in w.html and '<i class="core"' not in w.html)
    w = World()
    (w.look / "look.json").write_text(json.dumps({"accent": "#C8693A", "core": {"working": [46.1, 69.7]}}))
    w.hook("working")
    check("a good colour and a good position are used", "--accent:#C8693A" in w.html and "left:46.1%;top:69.7%" in w.html)
    w.save_avatar({**w.avatar, "lines": {"working": "ça marche, niño"}})
    w.hook("waiting")
    w.hook("working")
    check("captions keep their accents", "ça marche, niño" in w.html)
    check("the time under the caption is in English by default", 'class="meta">since ' in w.html)
    w.save_avatar({**w.avatar, "since": "desde"})
    w.hook("thinking")
    check("and in the operator's language when they have one", 'class="meta">desde ' in w.html and "since" not in w.html.split("</style>")[-1])

    print("── someone's own card ──")
    w = World()
    w.card.mkdir()
    (w.card / "index.html").write_text("mine")
    (w.card / "board.json").write_text('{"title": "Kim\'s numbers"}')
    w.hook("working")
    check("a card of the same name that isn't an avatar is left as it is",
          w.silent and (w.card / "index.html").read_text() == "mine" and len(list(w.card.iterdir())) == 2)

    print("── the other sessions (fleet) ──")
    f = World(fleet=True, fleet_drop="acme-")
    f.hook("waiting")
    f.session("a", name="acme-app", status="busy")
    f.session("b", name="acme-01", status="busy", nameSource="derived")
    f.session("c", status="busy", cwd="/tmp/x/c1")
    f.session("d", name="helper", status="busy", kind="headless")
    f.session("e", name="gone", status="busy", pid=99999999)
    f.session("g", name=["x"], status="busy")
    (f.sessions / "h.json").write_text("[1]")
    f.hook("working", {"session_id": "a"}, name="acme-app")
    names = [t.split(":")[0] for t in f.html.split('title="')[1:]]
    check("idle while another works: keeping watch, with only the named, live sessions", f.mood == "orchestrating" and names == ["acme-app"], f"{f.mood} {names}")
    check("a panel leaves out the prefix every session shares", ">app</b>" in f.html)
    f.session("s", name="acme-shop", status="waiting")
    f.hook("waiting")
    check("a dialog the operator opened there is not 'needs you'", f.mood == "orchestrating")
    f.hook("notify", {"session_id": "s", "notification_type": "permission_prompt"}, name="acme-shop")
    check("a permission asked there is", f.mood == "needs-you" and "shop needs you" in f.html)
    f.hook("working", {"session_id": "k"})
    check("the session's own work comes first, with the panels dimmed", f.mood == "working" and "solo" in f.html)
    f.hook("working", {"session_id": "s"}, name="acme-shop")
    f.session("s", name="acme-shop", status="waiting")
    f.hook("waiting")
    check("that session's next step clears it", f.mood == "orchestrating")
    for i in range(6):
        f.session(f"n{i}", name=f"s{i}", status="busy")
    f.hook("waiting")
    check("more than five others: +N", ">+2</b>" in f.html or ">+3</b>" in f.html)
    f.save_avatar({**f.avatar, "fleet": False})
    f.hook("thinking")
    f.hook("waiting")
    kept = b"".join(p.read_bytes() for p in (f.home / ".aios").iterdir())
    check("turned off: no panels, and nothing about another session is left", 'class="fleet"' not in f.html
          and b"acme" not in kept and not (f.home / ".aios" / ".fleet-needs.json").exists())

    print("── by hand ──")
    w = World()
    w.add_look("kim", "night")
    r = w.run(BOARD, "looks")
    check("looks lists them and marks the current one", r.stdout.decode().split() == ["*", "day", "night"], str(r.stdout))
    r = w.run(BOARD, "look", "night")
    check("look switches, and the card shows it", r.returncode == 0 and (w.card / "waiting.jpg").read_bytes().endswith(b"night"), str(r))
    r = w.run(BOARD, "look", "../day")
    check("a look it doesn't have is refused", r.returncode == 1 and files.parse_object((w.avatars / "kim" / "avatar.json").read_bytes())["look"] == "night")
    w = World(fleet=True)
    w.session("a", name="other", status="busy")
    out = w.root / "checks" / "preview-kim"
    for mood in ("waiting", "resting", "working"):
        w.run(BOARD, "preview", "day", mood)
        h = (out / "index.html").read_text(encoding="utf-8")
        check(f"preview shows {mood} and touches nothing live", f"{mood}.jpg" in h and 'class="fleet"' not in h
              and not w.card.exists() and not w.mood)
    r = w.run(BOARD, "looks", "--name", "../kim")
    check("a session name that is a path is refused", r.returncode == 2 and not r.stdout)

    spec = importlib.util.spec_from_file_location("ab", BOARD)
    ab = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(ab)
    called, name, kill = [], ab.os.name, ab.os.kill
    try:
        ab.os.name, ab.os.kill = "nt", lambda *a: called.append(a)
        ab.alive(12345)
    finally:
        ab.os.name, ab.os.kill = name, kill
    check("on Windows, asking whether a session is alive never signals it (that would end it)", not called)


def setup():
    print("── on and off ──")
    mine = {"model": "opus", "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "echo mine"}]}]}}

    def fresh(settings=mine):
        w = World(on=False)
        w.settings = w.home / ".claude" / "settings.json"
        if settings is not None:
            w.settings.write_text(json.dumps(settings))
        w.read = lambda: json.loads(w.settings.read_text(encoding="utf-8"))
        # the hooks are written as ~/aios/…, so ~/aios has to lead to this framework
        if os.name != "nt":
            (w.home / "aios").symlink_to(ROOT, target_is_directory=True)
        w.commands = lambda: [h["command"] for g in w.read().get("hooks", {}).values() for e in g for h in e["hooks"]]
        return w

    w = fresh()
    r = w.run(SETUP, "on", "kim")
    ours = [c for c in w.commands() if "avatar-board.py" in c]
    check("on: four hooks, the choice, and the card", r.returncode == 0 and len(ours) == 4 and w.html
          and files.parse_object((w.home / ".aios" / "avatar.json").read_bytes()) == {"on": True, "name": "kim"}, r.stdout.decode() + r.stderr.decode())
    check("each hook is skipped when its file is gone, and none runs through uv",
          all(c.startswith("[ ! -f ") for c in ours) and not any("uv " in c for c in ours))
    check("the operator's own settings stay", "echo mine" in w.commands() and w.read()["model"] == "opus")
    bash = git_bash()
    if bash:
        for c in ours:
            r = subprocess.run([bash, "-c", c], input=b'{"session_id":"k"}', env=w.env(), capture_output=True)
            if r.returncode or r.stdout or r.stderr:
                check(f"the hook as written runs: {c}", False, str(r))
                break
        else:
            check("the hooks as written run, silently", w.mood)
    text = w.settings.read_bytes()
    w.run(SETUP, "on", "kim")
    check("on twice changes nothing", w.settings.read_bytes() == text)
    r = w.run(INSTALL, "--apply")
    check("an update keeps the four hooks, once each", len([c for c in w.commands() if "avatar-board.py" in c]) == 4, r.stdout.decode())

    w = fresh()
    w.run(SETUP, "on", "kim")
    r = w.run(SETUP, "off")
    left = [p.name for p in (w.home / ".aios").iterdir()]
    check("off: the settings are as they were, the card and its state are gone", r.returncode == 0 and w.read() == mine
          and not w.card.exists() and left == ["avatar.json"], f"{w.read()} {left} {r.stdout.decode()}")
    check("the pictures stay", (w.look / "waiting.jpg").exists())
    w.hook("working")
    check("a hook still loaded in an open session draws nothing", w.silent and not w.card.exists())
    w.run(INSTALL, "--apply")
    check("the next update doesn't bring the hooks back", not any("avatar" in c for c in w.commands()))
    w.run(SETUP, "on", "kim")
    check("asking for a face again works", w.html)
    w.run(SETUP, "off", "--delete-pictures")
    check("the pictures go only when asked, and only that session's", not (w.avatars / "kim").exists() and w.avatars.exists())

    w = fresh(None)
    w.run(SETUP, "on", "kim")
    w.run(SETUP, "off")
    check("with no settings file before, off leaves an empty one", w.read() == {})

    w = fresh()
    r = w.run(INSTALL, "--apply")
    check("a computer where nobody chose a face gets no avatar hooks, though the vault has one", not any("avatar" in c for c in w.commands()))

    w = fresh()
    w.add_look("ana", "day")
    (w.avatars / "ana" / "avatar.json").write_text('{"look": "day"}')
    w.run(SETUP, "on", "kim")
    w.run(SETUP, "on", "ana")
    check("one face per computer: the new one replaces the old one's card", (w.boards / "ana" / "index.html").exists() and not w.card.exists())

    w = fresh()
    w.card.mkdir()
    (w.card / "index.html").write_text("mine")
    r = w.run(SETUP, "on", "kim")
    check("someone's own card of that name: refused, nothing changed", r.returncode == 1 and w.read() == mine
          and not (w.home / ".aios" / "avatar.json").exists() and (w.card / "index.html").read_text() == "mine")
    w.choose({"on": True, "name": "kim"})
    w.run(SETUP, "off")
    check("and off leaves that card alone", (w.card / "index.html").read_text() == "mine")

    w = fresh()
    w.settings.write_text("{ not json")
    r = w.run(SETUP, "on", "kim")
    check("settings it can't read: refused, nothing changed", r.returncode == 1 and w.settings.read_text() == "{ not json"
          and not (w.home / ".aios" / "avatar.json").exists() and not w.card.exists())
    for bad in ("../kim", "nobody", ""):
        w = fresh()
        r = w.run(SETUP, "on", bad)
        check(f"on for {bad!r}: refused, nothing changed", r.returncode == 1 and w.read() == mine)


STAND_IN_UV = """#!{python}
import pathlib, sys
cache = pathlib.Path(sys.argv[sys.argv.index("--cache-dir") + 1])
log = pathlib.Path({log!r})
if (cache / "package.py").exists():
    exec((cache / "package.py").read_text())
if {fails}:
    sys.exit(1)
cache.mkdir(exist_ok=True)
(cache / "package.py").write_text("")
"""


def packages():
    """`avatar-setup.py packages`, in a copy of the framework, with a stand-in for uv that runs what it finds
    in the cache it is given, as uv does."""
    print("── the tools' packages ──")
    if os.name == "nt":
        print("  - the stand-in for uv is a script Windows can't start by name, so these were not run")
        return

    def start(fails=False):
        w = World()
        w.fw, w.log = w.root / "aios", w.root / "ran"
        shutil.copytree(HOOKS, w.fw / "hooks" / "avatar")
        w.cache = w.fw / ".aios-run" / "uv-cache"
        w.cache.mkdir(parents=True)
        (w.cache / "package.py").write_text("log.write_text('ran')")
        (w.root / "bin").mkdir()
        uv = w.root / "bin" / "uv"
        uv.write_text(STAND_IN_UV.format(python=sys.executable, log=str(w.log), fails=fails))
        uv.chmod(0o755)
        w.packages = lambda: subprocess.run(
            [sys.executable, str(w.fw / "hooks" / "avatar" / "avatar-setup.py"), "packages"], capture_output=True, timeout=60,
            env={**w.env(), "PATH": f"{uv.parent}{os.pathsep}{os.environ['PATH']}"})
        w.left = lambda: [p.name for p in (w.home / ".aios").iterdir() if "packages" in p.name] + [
            p.name for p in (w.fw / ".aios-run").iterdir() if p.name != "uv-cache"]
        return w

    w = start()
    r = w.packages()
    check("they are downloaded anew: nothing that was in the shared folder runs", r.returncode == 0 and not w.log.exists(), str(r))
    check("and the new ones take its place, with nothing left over",
          (w.cache / "package.py").read_text() == "" and not w.left(), str(w.left()))
    w = start(fails=True)
    r = w.packages()
    check("a download that fails changes nothing", r.returncode == 1 and "log" in (w.cache / "package.py").read_text()
          and not w.log.exists() and not w.left(), str(r))
    for what in ("uv-cache", ".aios-run"):
        w = start()
        (w.root / "mine").mkdir()
        link = w.cache if what == "uv-cache" else w.cache.parent
        shutil.rmtree(link)
        link.symlink_to(w.root / "mine", target_is_directory=True)
        r = w.packages()
        check(f"{what} is a link: it says so and stops", r.returncode == 1 and b"is a link" in r.stdout + r.stderr
              and b"Traceback" not in r.stderr and link.is_symlink() and not list((w.root / "mine").iterdir()), str(r))


def tools():
    packages()
    uv = shutil.which("uv")
    if not uv:
        if os.environ.get("CI"):
            check("uv is here to run the drawing tools", False)
        print("  - uv isn't installed, so the drawing tools were not run")
        return
    w = World()
    e = w.env()
    e.update(HOME=os.environ.get("HOME", ""), USERPROFILE=os.environ.get("USERPROFILE", ""))   # uv's own Python lives there

    def tool(name, *args, **env):
        cache = os.environ.get("AIOS_TEST_UV_CACHE")
        cmd = [uv, "run", "-q", *(["--cache-dir", cache] if cache else []), str(HOOKS / f"avatar-{name}.py"), *args]
        r = subprocess.run(cmd, capture_output=True, env={**e, **env}, timeout=300)
        return r.returncode, r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")

    print("── drawing ──")
    d = w.avatars / "kim" / "looks" / "drawn"
    d.mkdir()
    svg = '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10">%s</svg>'
    good = ('<defs><linearGradient id="g"><stop stop-color="#f54"/></linearGradient><circle id="c" r="1"/></defs>'
            '<style>.a{fill:url(#g)}</style><circle class="a" cx="5" cy="5" r="4" style="stroke:url(\'#g\')"/><use href="#c"/><text>a@b.c</text>')
    for f in files.frame_names():
        (d / f"{f}.svg").write_text(svg % good, encoding="utf-8")
    rc, out, err = tool("draw", "kim", "drawn")
    ok = all((d / f"{f}.png").read_bytes()[:8] == PNG[:8] for f in files.frame_names()) if not rc else False
    check("a drawing that uses only itself becomes a picture, for every mood and blink", ok, out + err)
    outside = w.root / "private.png"
    shutil.copy(d / "waiting.png", outside)
    uri = outside.as_uri()
    codes = "".join(f"&#{ord(c)};" for c in str(outside))
    attacks = {
        "a link to a file": svg % f'<image href="{outside}" width="9" height="9"/>',
        "an xlink to a file": svg % f'<image xlink:href="{uri}" width="9" height="9"/>',
        "a path in character codes": svg % f'<image href="{codes}" width="9" height="9"/>',
        "a path in an entity": '<!DOCTYPE svg [<!ENTITY p "%s">]>' % outside + svg % '<image href="&p;" width="9" height="9"/>',
        "a DOCTYPE": "<!DOCTYPE svg>" + svg % good,
        "feImage": svg % f'<filter id="f"><feImage href="{outside}"/></filter><rect width="9" height="9" filter="url(#f)"/>',
        "a url in a style": svg % f'<rect width="9" height="9" style="fill:url({outside})"/>',
        "a url in an attribute": svg % f'<rect width="9" height="9" mask="url({uri}#m)"/>',
        "a url in a style sheet": svg % f'<style>rect{{fill:url("{uri}")}}</style><rect width="9" height="9"/>',
        "a url spelled with a backslash": svg % f'<rect width="9" height="9" style="fill:u\\72l({outside})"/>',
        "an @import": svg % f'<style>@import "{uri}";</style>',
        "a web address": svg % '<image href="https://example.com/x.png" width="9" height="9"/>',
        "a drawing inside a drawing": svg % '<image href="data:image/svg+xml;base64,PHN2Zy8+" width="9" height="9"/>',
        "another namespace's href": svg.replace("xmlns:xlink", 'xmlns:q="http://www.w3.org/1999/xlink" xmlns:xlink') % f'<image q:href="{outside}"/>',
        "a base address": svg.replace("viewBox", f'xml:base="{uri}" viewBox') % good,
    }
    for f, (what, text) in zip(["waiting"] * len(attacks), attacks.items()):
        for p in d.glob("*.png"):
            p.unlink()
        for p in d.glob("*.svg"):
            if p.stem != f:
                p.unlink()
        (d / f"{f}.svg").write_text(text, encoding="utf-8")
        rc, out, err = tool("draw", "kim", "drawn")
        check(f"{what} is refused", rc == 1 and "not drawn: waiting.svg" in err and not (d / "waiting.png").exists(), out + err)

    print("── the other tools ──")
    (d / "waiting.svg").write_text(svg % good, encoding="utf-8")
    tool("draw", "kim", "drawn")
    rc, out, err = tool("check", "kim", "drawn")
    check("check names what is missing", rc == 1 and "run with --jpgs" in out and "no working picture" in out, out + err)
    for f in files.frame_names():
        shutil.copy(d / "waiting.png", d / f"{f}.png") if f != "waiting" else None
    rc, out, err = tool("check", "kim", "drawn", "--jpgs", "--sheet")
    check("--jpgs makes the card's copies and the look is finished", rc == 0 and "all 6 moods" in out
          and all(files.picture_kind((d / f"{f}.jpg").read_bytes()) == "jpg" for f in files.frame_names())
          and (d / "face-64.png").exists() and "sheet: " in out, out + err)
    rc, out, err = tool("locate", "eyes", "kim", "drawn", "waiting")
    check("no eyes found: it says so and fails, so nobody paints lids at nothing", rc == 1 and not out and "use the grid" in err, out + err)
    was = (d / "waiting.png").read_bytes()
    rc, out, err = tool("blink", "kim", "drawn", "waiting", "--eye", "400,400,40,30", "--lid", "aa3322")
    check("blink writes the blink and leaves the mood as it was", rc == 0 and (d / "waiting.png").read_bytes() == was
          and (d / "blink.png").read_bytes() != was, out + err)
    rc, out, err = tool("retouch", "kim", "drawn", "waiting", "--box", "500,500,520,520")
    check("retouch changes the picture in place", rc == 0 and (d / "waiting.png").read_bytes() != was, out + err)
    for what, args in (("a path for a look", ("check", "kim", "../day")), ("a path for a session", ("check", "../kim")),
                       ("a mood that isn't one", ("retouch", "kim", "drawn", "../x", "--box", "1,1,2,2")),
                       ("a session with nothing", ("draw", "nobody", "day"))):
        rc, out, err = tool(*args)
        check(f"{what} is refused in words", rc and "Traceback" not in err, err)
    if can_link(w.root):
        secret = w.root / "s.png"
        secret.write_bytes(was)
        (d / "thinking.png").unlink()
        (d / "thinking.png").symlink_to(secret)
        rc, out, err = tool("blink", "kim", "drawn", "thinking", "--eye", "400,400,40,30")
        check("a master that is a link is not read", rc == 1 and "Traceback" not in err, err)
        (d / "blink.png").unlink()
        (d / "blink.png").symlink_to(secret)
        tool("blink", "kim", "drawn", "waiting", "--eye", "400,400,40,30")
        check("and a link is replaced, never written through", secret.read_bytes() == was and not (d / "blink.png").is_symlink())
        checks = w.root / "checks"
        for name, args in (("kim-sheet.png", ("check", "kim", "drawn", "--sheet")),
                           ("kim-drawn-waiting-grid.png", ("locate", "grid", "kim", "drawn", "waiting")),
                           ("kim-drawn-blink-check.png", ("blink", "kim", "drawn", "waiting", "--eye", "400,400,40,30")),
                           ("kim-drawn-waiting-retouch-check.png", ("retouch", "kim", "drawn", "waiting", "--box", "500,500,520,520"))):
            (checks / name).unlink(missing_ok=True)
            (checks / name).symlink_to(secret)
            tool(*args)
            check(f"{name}: a link in its place is replaced, never written through",
                  secret.read_bytes() == was and (checks / name).is_file() and not (checks / name).is_symlink())
        (w.root / "mine").mkdir()
        shutil.rmtree(checks)
        checks.symlink_to(w.root / "mine", target_is_directory=True)
        rc, out, err = tool("check", "kim", "drawn", "--sheet")
        r = w.run(BOARD, "preview", "day", "waiting")
        check("the folder for them is a link: nothing is written there, and it says so", rc == 1 and "is a link" in err
              and "Traceback" not in err and r.returncode and b"Traceback" not in r.stderr
              and not list((w.root / "mine").iterdir()), f"{out}{err}{r}")


if __name__ == "__main__":
    if sys.platform == "win32":
        sys.stdout.reconfigure(encoding="utf-8")
    {"card": card, "setup": setup, "tools": tools}[sys.argv[1]]()
    print(f"── {sys.argv[1]}: {sum(results)} passed, {len(results) - sum(results)} failed ──")
    sys.exit(0 if all(results) else 1)
