"""Is this path that file, or inside that folder? Asked of the disk, not of the spelling.

Used by the hooks that treat one file or one folder differently (provenance.py, bus_log.py,
floor-at-start.py, guard-venture-mount.py, ../agents/suggest-agent-hint.py). One path can be written in
several ways: through a link, with other letter case where the disk ignores it, or with an accent stored
as one character or two. So existing files are compared by identity. For a file that isn't there yet, the
nearest folder that is there is compared, then the names below it, as that disk compares names.

Standard library only, a handful of stat calls, and it never raises for a path that can't be read.
"""
import os
import sys
import unicodedata


def _identity(path):
    try:
        st = os.stat(path)
    except (OSError, ValueError):
        return None
    return (st.st_dev, st.st_ino) if st.st_ino else None


def ignores_case(folder):
    """True when the disk that holds `folder`, there or not, treats `Notes` and `notes` as one name."""
    path = os.path.abspath(folder)
    while True:
        parent, name = os.path.split(path)
        if not name:
            return sys.platform in ("darwin", "win32")   # no letters all the way up: the system's default
        if name.swapcase() != name and _identity(path) is not None:
            return _identity(path) == _identity(os.path.join(parent, name.swapcase()))
        path = parent


def same_name(a, b, folder):
    """True when `a` and `b` name the same entry of `folder`, there or not."""
    if sys.platform == "darwin":        # macOS disks read an accent stored either way as one name
        a, b = unicodedata.normalize("NFC", a), unicodedata.normalize("NFC", b)
    return a == b or (a.casefold() == b.casefold() and ignores_case(folder))


def _below(path, folder):
    """The names from `folder` down to `path` ([] when they are the same), or None when it is elsewhere."""
    base, missing = os.path.realpath(folder), []
    while _identity(base) is None:
        parent, name = os.path.split(base)
        if not name:
            return None
        base, missing = parent, [name] + missing
    want, here, names = _identity(base), os.path.realpath(path), []
    while _identity(here) != want:
        parent, name = os.path.split(here)
        if not name:
            return None
        here, names = parent, [name] + names
    if len(names) < len(missing) or not all(same_name(a, b, base) for a, b in zip(names, missing)):
        return None
    return names[len(missing):]


def _text(path):
    return os.path.normcase(os.path.realpath(path))


def same(path, other):
    """True when both are the same file, whether or not it exists yet."""
    try:
        return bool(path and other) and (_text(path) == _text(other) or _below(path, other) == [])
    except (OSError, ValueError):
        return False


def inside(path, folder):
    """True when `path` is `folder` or anything below it, whether or not either exists yet."""
    if not path or not folder:
        return False
    try:
        p, f = _text(path), _text(folder)
        return p == f or p.startswith(f.rstrip(os.sep) + os.sep) or _below(path, folder) is not None
    except (OSError, ValueError):
        return False
