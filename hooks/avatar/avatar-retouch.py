# /// script
# requires-python = ">=3.12"
# dependencies = ["pillow==13.0.0", "numpy==2.5.5"]
# ///
"""Take a defect out of an avatar's picture without the patch showing.

  uv run --offline --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/avatar/avatar-retouch.py NAME LOOK MOOD \\
      (--ellipse cx,cy,rx,ry | --box x0,y0,x1,y1)... [--pad 6] [--no-grain]

For what a generator gets wrong in a picture you otherwise like: a stray letter in a corner, a doubled
antenna. Generating again would change all of it; this changes only the marked area, in place:

  1. fill the area, plus a small halo (--pad), from the colours around it;
  2. add back grain as strong as the grain around it, or a smooth patch on a textured picture looks like a
     sticker (--no-grain for flat illustration);
  3. feather the edge.

It prints the path of a before-and-after picture. Coordinates are the picture's own pixels: read them with
avatar-locate.py grid. A blink is a copy of its mood, so retouch before painting blinks.
"""
import argparse
import io
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
import avatar_files as files  # noqa: E402


def blur(a: np.ndarray, radius: float) -> np.ndarray:
    """A Gaussian blur of an 8-bit picture or mask."""
    im = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))
    return np.asarray(im.filter(ImageFilter.GaussianBlur(radius)), dtype=np.float32)


def fill(img: np.ndarray, hole: np.ndarray) -> np.ndarray:
    """Colours flow in from the edge of the hole until they settle, coarse to fine so it takes a moment
    rather than a minute."""
    h, w = hole.shape
    if min(h, w) > 16 and not hole.all():
        pad = ((0, h % 2), (0, w % 2))
        known = np.pad((~hole).astype(np.float32), pad, "edge")
        col = np.pad(img, pad + ((0, 0),), "edge") * known[..., None]
        four = lambda a: a[0::2, 0::2] + a[1::2, 0::2] + a[0::2, 1::2] + a[1::2, 1::2]
        n = four(known)
        small = four(col) / np.maximum(n, 1)[..., None]
        rough = np.repeat(np.repeat(fill(small, n == 0), 2, 0), 2, 1)[:h, :w]
    else:
        rough = np.broadcast_to(img[~hole].mean(axis=0) if (~hole).any() else np.float32(0), img.shape)
    out = np.where(hole[..., None], rough, img).astype(np.float32)
    for _ in range(60):
        p = np.pad(out, ((1, 1), (1, 1), (0, 0)), "edge")
        mean = (p[:-2, 1:-1] + p[2:, 1:-1] + p[1:-1, :-2] + p[1:-1, 2:]) / 4
        out = np.where(hole[..., None], mean, out)
    return out


def four(s: str) -> tuple:
    v = tuple(int(n) for n in s.split(","))
    if len(v) != 4:
        raise argparse.ArgumentTypeError("four numbers, like 10,20,30,40")
    return v


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("name")
    ap.add_argument("look")
    ap.add_argument("mood", choices=files.frame_names())
    ap.add_argument("--ellipse", action="append", default=[], type=four, help="cx,cy,rx,ry")
    ap.add_argument("--box", action="append", default=[], type=four, help="x0,y0,x1,y1")
    ap.add_argument("--pad", type=int, default=6, help="halo around each area, px")
    ap.add_argument("--no-grain", action="store_true")
    a = ap.parse_args()
    if not a.ellipse and not a.box:
        ap.error("mark at least one --ellipse or --box")
    whole = np.asarray(Image.open(io.BytesIO(files.read_master(a.name, a.look, a.mood))).convert("RGB")).copy()
    H, W = whole.shape[:2]
    marked = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(marked)
    for cx, cy, rx, ry in a.ellipse:
        d.ellipse((cx - rx - a.pad, cy - ry - a.pad, cx + rx + a.pad, cy + ry + a.pad), fill=255)
    for x0, y0, x1, y1 in a.box:
        d.rectangle((x0 - a.pad, y0 - a.pad, x1 + a.pad, y1 + a.pad), fill=255)
    ys, xs = np.nonzero(np.asarray(marked))
    if not len(ys) or len(ys) > W * H // 4:
        raise ValueError("the marked area is outside the picture, or more than a quarter of it: make the picture again instead")
    # only the area and some room around it: the rest of the picture is never touched
    x0, x1 = max(0, xs.min() - 60), min(W, xs.max() + 61)
    y0, y1 = max(0, ys.min() - 60), min(H, ys.max() + 61)
    img = whole[y0:y1, x0:x1].astype(np.float32)
    mask = np.asarray(marked)[y0:y1, x0:x1]
    hole = mask > 0
    new = fill(img, hole)
    if not a.no_grain:
        ring = (np.asarray(Image.fromarray(mask).filter(ImageFilter.MaxFilter(25))) > 0) & ~hole
        lum = img @ np.float32([0.299, 0.587, 0.114])
        sigma = float(np.std((lum - blur(lum, 2))[ring])) if ring.any() else 0.0
        noise = np.random.default_rng(7).normal(0, sigma, hole.shape).astype(np.float32)
        new = np.where(hole[..., None], new + noise[..., None], new)  # one tone, all channels
    soft = blur(mask, 3)[..., None] / 255
    # inside the hole the old pixel is the defect, so there the fill is whole; only its rim is feathered
    soft = np.where(np.asarray(Image.fromarray(mask).filter(ImageFilter.MinFilter(2 * max(1, a.pad // 2) + 1)))[..., None] > 0, 1, soft)
    out = np.clip(new * soft + img * (1 - soft), 0, 255).astype(np.uint8)
    before = whole[y0:y1, x0:x1].copy()
    whole[y0:y1, x0:x1] = out
    print(f"wrote {files.write_master(a.name, a.look, a.mood, Image.fromarray(whole))}")
    z = max(1, 400 // max(before.shape[:2]))
    pair = np.concatenate([before, np.zeros((before.shape[0], 8, 3), np.uint8), out], axis=1)
    check = files.write_check(f"{a.name}-{a.look}-{a.mood}-retouch-check.png",
                              Image.fromarray(pair).resize((pair.shape[1] * z, pair.shape[0] * z)))
    print(f"before and after: {check}")
    return 0


if __name__ == "__main__":
    if sys.platform == "win32":
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    files.run_tool(main)
