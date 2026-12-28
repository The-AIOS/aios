"""The avatar's names, files and values: one place that says what is allowed.

Used by avatar-board.py (which runs as a Claude Code hook) and by the avatar tools. Standard library
only, because a hook must start fast and never needs a package.

  Names    a session's name and a look's name become folder names: letters, digits and hyphens.
  Reading  only regular files that are really inside the avatars folder, under a size cap. A link is
           never followed, a pipe is never waited on, and a picture must be a real JPEG or PNG.
  Writing  a temporary file beside the target, then a rename, so nobody reads half a file.
  Values   what goes into the page is checked by kind: numbers, hex colours, short text.
"""
import io
import json
import os
import re
import stat
import sys
import tempfile
from pathlib import Path

STATES = ("working", "thinking", "waiting", "resting", "needs-you", "orchestrating")
CLOSED_EYES = ("resting",)
JSON_CAP = 64 * 1024
FRAME_CAP = 2 * 1024 * 1024      # a card's picture is about 15 KB
MASTER_CAP = 40 * 1024 * 1024    # a full-size master is about 2 MB
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,63}")
HEX = re.compile(r"#(?:[0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})")
# Windows opens a device for these, whatever folder they are in.
RESERVED = {"con", "prn", "aux", "nul"} | {f"{d}{n}" for d in ("com", "lpt") for n in range(1, 10)}

ROOT = Path(__file__).resolve().parents[2]


def avatars_dir() -> Path:
    return Path(os.environ.get("AIOS_AVATARS_DIR") or ROOT / "vault" / "02 - assets" / "avatars")


def boards_dir() -> Path:
    return Path(os.environ.get("AIOS_BOARDS_DIR") or Path.home() / ".aios" / "boards")


def state_dir() -> Path:
    return Path.home() / ".aios"


def valid_name(s) -> bool:
    return isinstance(s, str) and bool(NAME.fullmatch(s)) and s.lower() not in RESERVED


def frame_names() -> tuple:
    """Every picture a look may hold, without its extension. waiting's blink is just `blink`."""
    return STATES + tuple(blink_name(s) for s in STATES if s not in CLOSED_EYES)


def blink_name(state: str) -> str:
    return "blink" if state == "waiting" else f"{state}-blink"


# ── reading ────────────────────────────────────────────────────────────────────────────────────────

def _open_inside(base: Path, parts: tuple):
    """A file descriptor for base/parts, or OSError. No part of the way below `base` may be a link."""
    flags = os.O_RDONLY | getattr(os, "O_BINARY", 0) | getattr(os, "O_NONBLOCK", 0)
    if base.is_symlink():
        raise OSError("the folder is a link")
    if os.open in os.supports_dir_fd and hasattr(os, "O_NOFOLLOW"):
        # One folder at a time, each opened from the one before it, so a folder swapped for a link
        # while this runs changes nothing.
        fd = os.open(base, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            for i, part in enumerate(parts):
                last = i == len(parts) - 1
                nxt = os.open(part, (flags if last else os.O_RDONLY | os.O_DIRECTORY) | os.O_NOFOLLOW, dir_fd=fd)
                os.close(fd)
                fd = nxt
            return fd
        except BaseException:
            os.close(fd)
            raise
    # Windows: resolve links and junctions first, and refuse a path that ends up anywhere else.
    want = os.path.normcase(os.path.join(os.path.realpath(base), *parts))
    path = os.path.join(base, *parts)
    if os.path.normcase(os.path.realpath(path)) != want or not stat.S_ISREG(os.stat(path).st_mode):
        raise OSError("not a plain file inside the avatars folder")
    return os.open(path, flags)


def read_inside(base: Path, parts: tuple, cap: int) -> bytes:
    """The whole file, or b'' when it is missing, a link, not a regular file, or over the cap."""
    try:
        fd = _open_inside(base, parts)
    except (OSError, ValueError):
        return b""
    with os.fdopen(fd, "rb") as f:
        info = os.fstat(f.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_size > cap:
            return b""
        try:
            data = f.read(cap + 1)
        except OSError:
            return b""
    return data if len(data) <= cap else b""


def read_plain(path: Path, cap: int = JSON_CAP) -> bytes:
    """A file outside the avatars folder, the same way: b'' when it is missing, not a regular file (a pipe
    is never waited on), or over the cap."""
    try:
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_BINARY", 0) | getattr(os, "O_NONBLOCK", 0))
        with os.fdopen(fd, "rb") as f:
            info = os.fstat(f.fileno())
            data = f.read(cap + 1) if stat.S_ISREG(info.st_mode) and info.st_size <= cap else b""
    except (OSError, ValueError):
        return b""
    return data if len(data) <= cap else b""


def parse_object(data: bytes) -> dict:
    """A JSON object, or {} for anything else: bad JSON, a list, or nesting made to break the parser."""
    try:
        d = json.loads(data.decode("utf-8")) if data else {}
    except (ValueError, RecursionError):
        return {}
    return d if isinstance(d, dict) else {}


def picture_kind(data: bytes) -> str:
    if data[:3] == b"\xff\xd8\xff":
        return "jpg"
    return "png" if data[:8] == b"\x89PNG\r\n\x1a\n" else ""


def look_parts(name: str, look: str) -> tuple:
    return (name, "looks", look)


def read_avatar(name: str) -> dict:
    return parse_object(read_inside(avatars_dir(), (name, "avatar.json"), JSON_CAP)) if valid_name(name) else {}


def read_picture(name: str, look: str, frame: str, kind: str = "jpg", cap: int = FRAME_CAP) -> bytes:
    """A frame's bytes, only when the file really is the kind its name says."""
    if not (valid_name(name) and valid_name(look)):
        return b""
    data = read_inside(avatars_dir(), look_parts(name, look) + (f"{frame}.{kind}",), cap)
    return data if picture_kind(data) == kind else b""


def look_folder(name: str, look: str) -> Path:
    """The look's folder, for the tools that write into it. ValueError says what is wrong, in words."""
    for what, v in (("session name", name), ("look name", look)):
        if not valid_name(v):
            raise ValueError(f"'{v}' can't be a {what}: use letters, digits and hyphens")
    base = avatars_dir()
    path = base.joinpath(*look_parts(name, look))
    if not path.is_dir():
        raise ValueError(f"no look '{look}' for {name}")
    want = os.path.normcase(os.path.join(os.path.realpath(base), *look_parts(name, look)))
    if base.is_symlink() or os.path.normcase(os.path.realpath(path)) != want:
        raise ValueError(f"the folder of look '{look}' is a link, so nothing is read or written there")
    return path


def read_master(name: str, look: str, frame: str) -> bytes:
    """A full-size .png, or ValueError in words."""
    look_folder(name, look)
    if frame not in frame_names():
        raise ValueError(f"'{frame}' isn't a picture a look has: {', '.join(frame_names())}")
    data = read_picture(name, look, frame, "png", MASTER_CAP)
    if not data:
        raise ValueError(f"{name}/{look} has no usable {frame}.png (missing, a link, too large, or not really a PNG)")
    return data


# ── writing ────────────────────────────────────────────────────────────────────────────────────────

def write_atomic(path: Path, data: bytes) -> None:
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".tmp-", suffix=path.suffix)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def write_master(name: str, look: str, frame: str, image) -> Path:
    """Save a Pillow image as a look's .png. A link in its place is replaced, never written through."""
    path = look_folder(name, look) / f"{frame}.png"
    buf = io.BytesIO()
    image.save(buf, "PNG")
    write_atomic(path, buf.getvalue())
    return path


def plain_folder(anchor: Path, *parts: str) -> Path:
    """anchor/parts, made if missing. ValueError when a part of the way below `anchor` is a link."""
    path = anchor
    for part in parts:
        path = path / part
        if not path.is_symlink():
            path.mkdir(exist_ok=True)
        if path.is_symlink() or os.path.normcase(os.path.realpath(path)) != os.path.normcase(
                os.path.join(os.path.realpath(path.parent), part)):
            raise ValueError(f"{path} is a link, so nothing is written there")
    return path


def checks_folder(*parts: str) -> Path:
    """Where what is made only to be looked at goes: the vault's own scratch folder, which git ignores and
    every session can open, never beside the masters."""
    own = os.environ.get("AIOS_AVATAR_CHECKS")
    return plain_folder(Path(own).parent, Path(own).name, *parts) if own else plain_folder(ROOT, ".aios-run", "avatar", *parts)


def write_check(filename: str, image) -> Path:
    """Save a Pillow image to be looked at. A link in its place is replaced, never written through."""
    path = checks_folder() / filename
    buf = io.BytesIO()
    image.save(buf, "PNG")
    write_atomic(path, buf.getvalue())
    return path


def run_tool(main) -> None:
    """How every avatar tool ends: 0, or 1 with one line that says what is wrong."""
    if sys.platform == "win32":
        sys.stderr.reconfigure(encoding="utf-8")
    if sys.argv[1:] == ["--ready"]:  # avatar-setup.py packages: the imports above already worked
        sys.exit(0)
    try:
        sys.exit(main())
    except (OSError, ValueError) as e:
        print(e, file=sys.stderr)
        sys.exit(1)


def write_json(path: Path, value) -> None:
    write_atomic(path, (json.dumps(value, indent=2, ensure_ascii=False) + "\n").encode("utf-8"))


# ── this computer's choice ─────────────────────────────────────────────────────────────────────────

def choice_file() -> Path:
    return state_dir() / "avatar.json"


def read_choice() -> dict:
    """{'on': bool, 'name': str}. It is kept on the computer, never in the vault, so a second computer
    that shares the vault decides for itself."""
    d = parse_object(read_plain(choice_file()))
    name = d.get("name")
    return {"on": d.get("on") is True and valid_name(name), "name": name if valid_name(name) else ""}


def board_state_file(name: str) -> Path:
    return state_dir() / f".{name}-board-state"


def needs_file() -> Path:
    return state_dir() / ".fleet-needs.json"


# ── the card's folder ──────────────────────────────────────────────────────────────────────────────

def board_problem(name: str) -> str:
    """Why the card's folder can't be used, or ''. A card of the same name that someone made for
    something else is never touched: only a folder marked as an avatar is."""
    board = boards_dir() / name
    if boards_dir().is_symlink() or board.is_symlink():
        return "the card's folder is a link"
    if not board.exists():
        return ""
    if not board.is_dir():
        return "something that isn't a folder is in the card's place"
    if os.path.normcase(os.path.realpath(board)) != os.path.normcase(os.path.join(os.path.realpath(boards_dir()), name)):
        return "the card's folder is a link"
    if is_avatar_board(name):
        return ""
    return "" if not any(board.iterdir()) else f"there is already a card named '{name}' that isn't an avatar"


def is_avatar_board(name: str) -> bool:
    return parse_object(read_inside(boards_dir(), (name, "board.json"), JSON_CAP)).get("kind") == "avatar"


# ── values that reach the page ─────────────────────────────────────────────────────────────────────

def short_text(v, limit: int = 60) -> str:
    return " ".join(v.split())[:limit] if isinstance(v, str) else ""


def clean_lines(v) -> dict:
    if not isinstance(v, dict):
        return {}
    return {s: short_text(v[s]) for s in STATES if short_text(v.get(s))}


def clean_accent(v) -> str:
    return v if isinstance(v, str) and HEX.fullmatch(v) else ""


def clean_core(v) -> dict:
    """{mood: (x, y)}: where the chest light sits, in percent of the picture."""
    out = {}
    for s in STATES:
        p = v.get(s) if isinstance(v, dict) else None
        if (isinstance(p, list) and len(p) == 2
                and all(isinstance(n, (int, float)) and not isinstance(n, bool) for n in p)
                and all(0 <= n <= 100 for n in p)):   # false for NaN and infinity too
            out[s] = (float(p[0]), float(p[1]))
    return out
