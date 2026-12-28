# /// script
# requires-python = ">=3.12"
# dependencies = ["pillow==13.0.0"]
# ///
"""Paint closed eyelids onto a mood's picture, for its blink.

  uv run --offline --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/avatar/avatar-blink.py NAME LOOK MOOD \\
      --eye 510,366,58,34 --eye 687,374,42,30 [--lid RRGGBB] [--lash 2d1612] [--width 7]

An image generator redraws the whole head when asked for closed eyes, so the swap jumps. Lids painted onto
the SAME picture keep everything else identical. Each eye is cx,cy,rx,ry in the picture's own pixels:
its centre, half its width, half its height. Cover the white of the eye.

It reads the look's <mood>.png, writes the blink beside it (waiting's is blink.png, the others
<mood>-blink.png), and prints the path of a check picture: the eyes, enlarged. Tighten the ellipses until
no iris shows.
"""
import argparse
import io
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
import avatar_files as files  # noqa: E402


def colour(s: str) -> tuple:
    if not files.HEX.fullmatch("#" + s) or len(s) != 6:
        raise argparse.ArgumentTypeError("a colour is six hex digits, like 2d1612")
    return tuple(int(s[i:i + 2], 16) for i in (0, 2, 4))


def eye(s: str) -> tuple:
    v = tuple(int(n) for n in s.split(","))
    if len(v) != 4 or v[2] < 1 or v[3] < 1:
        raise argparse.ArgumentTypeError("an eye is cx,cy,rx,ry")
    return v


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("name")
    ap.add_argument("look")
    ap.add_argument("mood", choices=[s for s in files.STATES if s not in files.CLOSED_EYES])
    ap.add_argument("--eye", action="append", required=True, type=eye, help="cx,cy,rx,ry")
    ap.add_argument("--lash", default="2d1612", type=colour, help="lash-line colour, hex")
    ap.add_argument("--width", type=int, default=7, help="lash-line width, px")
    ap.add_argument("--lid", type=colour, help="lid colour, hex: when the skin just above the eye is a rim, "
                    "a highlight or the background")
    a = ap.parse_args()
    im = Image.open(io.BytesIO(files.read_master(a.name, a.look, a.mood))).convert("RGB")
    W, H = im.size
    for cx, cy, _, _ in a.eye:
        if not (0 <= cx < W and 0 <= cy < H):
            raise ValueError(f"an eye at {cx},{cy} is outside the picture ({W}x{H})")
    out = im.copy()
    boxes = a.eye
    for cx, cy, rx, ry in boxes:
        if a.lid:
            up, dn = a.lid, tuple(int(v * 0.8) for v in a.lid)  # a little shade toward the lash line
        else:
            up = im.getpixel((cx, max(0, cy - ry - 14)))   # lid skin above the lashes
            dn = im.getpixel((cx, min(H - 1, cy + ry + 14)))  # cheek skin below the eye
        patch = Image.new("RGB", (W, H))
        pd = ImageDraw.Draw(patch)
        y0, y1 = cy - ry - 8, cy + ry + 8
        for y in range(y0, y1):
            t = (y - y0) / (y1 - y0)
            pd.line([(cx - rx - 12, y), (cx + rx + 12, y)],
                    fill=tuple(int(up[i] * (1 - t) + dn[i] * t) for i in range(3)))
        mask = Image.new("L", (W, H), 0)
        ImageDraw.Draw(mask).ellipse([cx - rx - 2, cy - ry - 4, cx + rx + 2, cy + ry + 3], fill=255)
        out = Image.composite(patch, out, mask.filter(ImageFilter.GaussianBlur(4)))
        # closed-lid lash line: low in the eye, sagging gently in the middle
        ly, sag = cy + int(ry * 0.75), max(4, ry // 4)
        pts = [(cx - rx + 2 * rx * i / 40, ly + sag * (1 - 4 * (i / 40 - 0.5) ** 2)) for i in range(41)]
        ImageDraw.Draw(out).line(pts, fill=a.lash, width=a.width, joint="curve")
    blink = files.blink_name(a.mood)
    print(f"wrote {files.write_master(a.name, a.look, blink, out)}")
    x0 = min(c - r for c, _, r, _ in boxes) - 40; x1 = max(c + r for c, _, r, _ in boxes) + 40
    y0 = min(c - r for _, c, _, r in boxes) - 50; y1 = max(c + r for _, c, _, r in boxes) + 50
    check = files.write_check(f"{a.name}-{a.look}-{blink}-check.png",
                              out.crop((x0, y0, x1, y1)).resize(((x1 - x0) * 2, (y1 - y0) * 2)))
    print(f"check: {check}")
    return 0


if __name__ == "__main__":
    if sys.platform == "win32":
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    files.run_tool(main)
