#!/usr/bin/env python3
"""Turn this computer's avatar on or off. One command for each, so there is one thing to approve.

  avatar-setup.py on NAME        NAME's face on this computer: adds the four hooks, remembers the choice,
                                 draws the card. Another face shown here before makes way.
  avatar-setup.py off            takes out the hooks (settings.json is backed up first), the card and its
                                 state, and remembers the no, so an update doesn't bring them back. The
                                 pictures stay in the vault.
  avatar-setup.py off --delete-pictures    the same, and NAME's pictures too
  avatar-setup.py packages       downloads the drawing tools' packages, so the tools work in sessions
                                 that can't reach the internet. It replaces ~/aios/.aios-run/uv-cache
  avatar-setup.py status         whose face this computer shows

Standard library only. Under raised defenses a session can't run `on`, `off` or `packages`: the operator
runs the line (skills/aios/avatar/SKILL.md says how).
"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import avatar_files as files  # noqa: E402

HERE = Path(__file__).resolve().parent
TOOLS = ("avatar-check.py", "avatar-locate.py", "avatar-blink.py", "avatar-retouch.py", "avatar-draw.py")


def run(cmd: list, cwd=None) -> int:
    sys.stdout.flush()
    return subprocess.run(cmd, cwd=cwd).returncode


def hooks(word: str) -> int:
    return run([sys.executable, str(HERE.parent / "install" / "install-settings.py"), "--avatar", word, "--apply"])


def remove_card(name: str) -> str:
    """Take the card and its state away. A card that isn't marked as an avatar is left alone, and said."""
    board = files.boards_dir() / name
    left = ""
    if board.is_symlink() or board.exists():
        problem = files.board_problem(name)
        if problem or not files.is_avatar_board(name):
            left = f"The card '{name}' was left alone: {problem or 'it is not an avatar'}."
        else:
            shutil.rmtree(board)
    for f in (files.board_state_file(name), files.needs_file()):
        f.unlink(missing_ok=True)
    return left


def turn_on(name: str) -> int:
    if not files.valid_name(name):
        print(f"'{name}' can't be a session name here: use letters, digits and hyphens.")
        return 1
    if not files.read_picture(name, files.read_avatar(name).get("look"), "waiting"):
        print(f"{name} has no finished look yet, so nothing was changed.")
        return 1
    problem = files.board_problem(name)
    if problem:
        print(f"Nothing was changed: {problem}.")
        return 1
    rc = hooks("on")
    if rc:
        return rc
    before = files.read_choice()["name"]
    files.state_dir().mkdir(parents=True, exist_ok=True)
    files.write_json(files.choice_file(), {"on": True, "name": name})
    if before and before != name:
        left = remove_card(before)
        if left:
            print(left)
    return run([sys.executable, str(HERE / "avatar-board.py"), "draw", "--name", name])


def turn_off(delete_pictures: bool) -> int:
    choice = files.read_choice()
    name = choice["name"]
    # The no comes first: from here on a hook that is still wired draws nothing.
    files.state_dir().mkdir(parents=True, exist_ok=True)
    files.write_json(files.choice_file(), {"on": False, "name": name})
    rc = hooks("off")
    if name:
        left = remove_card(name)
        if left:
            print(left)
    if not name:
        print("No face was on here.")
    elif delete_pictures:
        folder = files.avatars_dir() / name
        if files.avatars_dir().is_symlink() or folder.is_symlink():
            print(f"{name}'s pictures were left alone: their folder is a link.")
            return 1
        if folder.is_dir():
            shutil.rmtree(folder)
        print(f"{name}'s face is off on this computer, and its pictures are deleted.")
    else:
        print(f"{name}'s face is off on this computer. Its pictures are still in {files.avatars_dir() / name}")
    return rc


def packages() -> int:
    uv = shutil.which("uv")
    if not uv:
        print("uv isn't installed, and the drawing tools need it (SETUP.md § Prerequisites).")
        return 1
    # The operator types this line, so it runs outside the sandbox, and the cache the tools use is one
    # that sandboxed sessions write. So nothing from that cache runs here: a new private folder is filled
    # and tried, then moved into its place. Run from there too, with no uv settings read from the vault.
    place = files.plain_folder(files.ROOT, ".aios-run") / "uv-cache"
    if place.is_symlink() or os.path.normcase(os.path.realpath(place)) != os.path.normcase(
            os.path.join(os.path.realpath(place.parent), place.name)):
        print(f"{place} is a link, so nothing was changed.")
        return 1
    files.state_dir().mkdir(parents=True, exist_ok=True)
    private = Path(tempfile.mkdtemp(dir=files.state_dir(), prefix=".avatar-packages-"))
    try:
        fresh = private / "cache"
        for tool in TOOLS:
            if run([uv, "run", "-q", "--no-config", "--cache-dir", str(fresh), str(HERE / tool), "--ready"], cwd=private):
                print(f"The packages for {tool} could not be downloaded. Nothing was changed.")
                return 1
        old = place.with_name(f"{place.name}-old-{os.getpid()}")
        if place.exists():
            os.rename(place, old)
        shutil.move(str(fresh), str(place))     # ~/.aios and the vault can be on different disks
        shutil.rmtree(old, ignore_errors=True)
    finally:
        shutil.rmtree(private, ignore_errors=True)
    print("The drawing tools are ready.")
    return 0


def main(argv: list) -> int:
    if len(argv) == 2 and argv[0] == "on":
        return turn_on(argv[1])
    if argv in (["off"], ["off", "--delete-pictures"]):
        return turn_off(len(argv) == 2)
    if argv == ["packages"]:
        return packages()
    if argv == ["status"]:
        c = files.read_choice()
        print(f"on: {c['name']}" if c["on"] else "off")
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    if sys.platform == "win32":
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
        sys.stderr.reconfigure(encoding="utf-8")
    try:
        sys.exit(main(sys.argv[1:]))
    except (OSError, ValueError) as e:
        print(f"Stopped: {e}")
        sys.exit(1)
