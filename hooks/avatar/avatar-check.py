# /// script
# requires-python = ">=3.12"
# dependencies = ["pillow==13.0.0"]
# ///
"""Is a look finished? Every mood has its picture, every open-eyed mood its blink, and the card's copies exist.

  uv run --offline --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/avatar/avatar-check.py NAME [LOOK ...] [--jpgs] [--sheet]

  --jpgs    first makes what the card uses from the .png masters: a 360 px .jpg of each, and two small
            stills of the face (face-256.png, face-64.png)
  --sheet   also draws every look and mood side by side at the sizes people see, and prints the path

Without LOOK it checks all of NAME's looks. Exit 1 if anything is missing. avatar-setup.py turns a face on
only when its current look has a waiting.jpg.
"""
import argparse
import io
import sys
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import avatar_files as files  # noqa: E402
from avatar_files import STATES  # noqa: E402


def picture(name: str, look: str, frame: str):
    """The card's copy, or the master when there is no copy yet."""
    data = files.read_picture(name, look, frame) or files.read_picture(name, look, frame, "png", files.MASTER_CAP)
    return Image.open(io.BytesIO(data)).convert("RGB") if data else None


def make_jpgs(name: str, look: str) -> int:
    folder, n = files.look_folder(name, look), 0

    def stale(target: str, png: Path) -> bool:
        t = folder / target
        return not t.exists() or t.stat().st_mtime < png.stat().st_mtime

    for frame in files.frame_names():
        png = folder / f"{frame}.png"
        faces = frame == "waiting" and stale("face-64.png", png) if png.exists() else False
        if not png.exists() or not (stale(f"{frame}.jpg", png) or faces):
            continue
        im = Image.open(io.BytesIO(files.read_master(name, look, frame))).convert("RGB")
        if faces:  # the face sits in the central 70% of the picture
            w, h = im.size
            side = int(w * .70)
            sq = im.crop((int(w * .15), int(h * .04), int(w * .15) + side, int(h * .04) + side))
            for px in (256, 64):
                files.write_master(name, look, f"face-{px}", sq.resize((px, px), Image.LANCZOS))
        im.thumbnail((360, 360), Image.LANCZOS)
        buf = io.BytesIO()
        im.save(buf, "JPEG", quality=82)
        files.write_atomic(folder / f"{frame}.jpg", buf.getvalue())
        n += 1
    return n


def check(name: str, look: str):
    fails, warns, tag = [], [], f"{name}/{look}"
    folder = files.look_folder(name, look)
    for s in STATES:
        for frame in (s,) if s in files.CLOSED_EYES else (s, files.blink_name(s)):
            if not files.read_picture(name, look, frame):
                what = f"{frame}.png is there but not its .jpg: run with --jpgs" if (folder / f"{frame}.png").exists() \
                    else f"no {frame} picture"
                fails.append(f"{tag}: {what}")
    for g in sorted(folder.glob("*-gesture.*")):
        fails.append(f"{tag}: {g.name} is a second pose for one mood, which looks wrong on a still portrait")
    cfg = files.parse_object(files.read_inside(files.avatars_dir(), files.look_parts(name, look) + ("look.json",),
                                               files.JSON_CAP))
    if not files.short_text(cfg.get("descriptor"), 9999):
        warns.append(f"{tag}: look.json has no descriptor, so new pictures can't be made to match")
    if cfg.get("accent") and not files.clean_accent(cfg["accent"]):
        warns.append(f"{tag}: the accent in look.json isn't a hex colour, so the card uses its own")
    light = files.clean_core(cfg.get("core"))
    if light:
        warns += [f"{tag}: no chest light position for {s}" for s in STATES if s not in light]
    return fails, warns


def circle(im: Image.Image, size: int) -> Image.Image:
    im = im.convert("RGB").resize((size, size), Image.LANCZOS)
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, size - 1, size - 1), fill=255)
    out = Image.new("RGB", (size, size), (28, 26, 26))
    out.paste(im, (0, 0), mask)
    return out


def sheet(name: str, looks: list, out: str) -> None:
    cw, lh = 124 + 64 + 18, 18
    img = Image.new("RGB", (150 + cw * len(STATES), lh + len(looks) * 134), (28, 26, 26))
    d = ImageDraw.Draw(img)
    for j, s in enumerate(STATES):
        d.text((150 + j * cw, 2), s, fill=(230, 220, 215))
    for i, look in enumerate(looks):
        y = lh + i * 134
        d.text((4, y + 55), look, fill=(230, 220, 215))
        for j, s in enumerate(STATES):
            x, src = 150 + j * cw, picture(name, look, s)
            if src:
                img.paste(circle(src, 124), (x, y))
                img.paste(circle(src, 64), (x + 130, y + 30))
            else:
                d.rectangle((x, y, x + 123, y + 123), outline=(242, 113, 91))
                d.text((x + 34, y + 55), "MISSING", fill=(242, 113, 91))
    img.save(out)
    print(f"sheet: {out}")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("name")
    ap.add_argument("look", nargs="*")
    ap.add_argument("--jpgs", action="store_true")
    ap.add_argument("--sheet", action="store_true")
    a = ap.parse_args()
    if not files.valid_name(a.name):
        raise ValueError(f"'{a.name}' can't be a session name: use letters, digits and hyphens")
    home = files.avatars_dir() / a.name / "looks"
    looks = a.look or (sorted(p.name for p in home.iterdir() if p.is_dir() and files.valid_name(p.name))
                       if home.is_dir() else [])
    if not looks:
        raise ValueError(f"{a.name} has no looks yet")
    bad = 0
    for look in looks:
        if a.jpgs:
            print(f"{a.name}/{look}: {make_jpgs(a.name, look)} pictures made for the card")
        fails, warns = check(a.name, look)
        for f in fails:
            print("FAIL", f)
        for w in warns:
            print("note", w)
        bad += len(fails)
        if not fails:
            print(f"ok   {a.name}/{look}: all {len(STATES)} moods are there")
    if a.sheet:
        sheet(a.name, looks, files.scratch(f"{a.name}-sheet.png"))
    return 1 if bad else 0


if __name__ == "__main__":
    if sys.platform == "win32":
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    files.run_tool(main)
