# /// script
# requires-python = ">=3.12"
# dependencies = ["pillow==13.0.0", "numpy==2.5.5"]
# ///
"""Find where things are on an avatar's picture, so nobody measures it by eye.

  uv run --offline --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/avatar/avatar-locate.py eyes NAME LOOK MOOD     the --eye values for avatar-blink.py
  … avatar-locate.py core NAME LOOK MOOD        the chest light's [x%, y%] for look.json
  … avatar-locate.py grid NAME LOOK MOOD [--box x0,y0,x1,y1] [--step 25]

eyes: finds solid dark eyes as a pair of compact dark shapes inside the head. On eyes with whites it may
      find the iris alone: it refuses the ones it can tell, not all of them, so those go to the grid.
core: finds a glowing emblem below the face: the densest patch of bright, warm light.
grid: a crop with coordinates written on it, in the picture's OWN pixels, and the path it was saved to.
      Read the numbers off the labels; the crop itself is enlarged.
"""
import argparse
import io
import sys
from collections import deque
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import avatar_files as files  # noqa: E402


def blobs(mask: np.ndarray):
    """4-connected components of a boolean mask: yields (ys, xs) arrays."""
    h, w = mask.shape
    seen = np.zeros_like(mask, bool)
    for y0, x0 in zip(*np.nonzero(mask)):
        if seen[y0, x0]:
            continue
        q, ys, xs = deque([(y0, x0)]), [], []
        seen[y0, x0] = True
        while q:
            y, x = q.popleft()
            ys.append(y); xs.append(x)
            for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                ny, nx = y + dy, x + dx
                if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and not seen[ny, nx]:
                    seen[ny, nx] = True
                    q.append((ny, nx))
        yield np.array(ys), np.array(xs)


def small(im: Image.Image, size: int = 256):
    return np.asarray(im.resize((size, size)), dtype=np.float32), im.size[0] / size


def eyes(im: Image.Image) -> int:
    a, k = small(im)
    lum = a @ [0.299, 0.587, 0.114]
    # the background is dark too, so a lens is "darker than its surroundings" AND enclosed by the head
    cands = []
    for thr in (22, 28, 34, 40):
        for ys, xs in blobs(lum < thr):
            n = len(ys)
            if not 60 <= n <= 2600:
                continue
            y0, y1, x0, x1 = ys.min(), ys.max(), xs.min(), xs.max()
            if y0 < 8 or x0 < 8 or x1 > 247 or y1 > 200:
                continue  # touches the frame or sits too low: background or body, not an eye
            bw, bh = x1 - x0 + 1, y1 - y0 + 1
            fill, aspect = n / (bw * bh), bw / bh
            if fill < 0.55 or not 0.35 <= aspect <= 1.6:
                continue
            # enclosed: a ring just outside the blob is mostly lighter (the face or the rim)
            pad = 3
            ring = lum[max(0, y0 - pad):y1 + pad + 1, max(0, x0 - pad):x1 + pad + 1]
            if np.mean(ring > thr + 25) < 0.25:
                continue
            cands.append((thr, n, (xs.mean(), ys.mean(), bw / 2, bh / 2)))
    # the two eyes are a PAIR: about the same height, side by side, not overlapping. A dark gap
    # at the neck or under the chin is a single blob lower down and never pairs with an eye.
    best, score = [], None
    for i in range(len(cands)):
        for j in range(i + 1, len(cands)):
            (t1, n1, e1), (t2, n2, e2) = cands[i], cands[j]
            if t1 != t2:
                continue
            dy, dx = abs(e1[1] - e2[1]), abs(e1[0] - e2[0])
            if dy > 0.6 * max(e1[3], e2[3]) or dx < (e1[2] + e2[2]) * 0.9:
                continue
            sc = (dy, -(n1 + n2))
            if score is None or sc < score:
                best, score = [cands[i], cands[j]], sc
    if len(best) < 2:
        # say so and FAIL: with a silent exit 0, the caller would paint blinks at nothing
        print("no lens eyes found (eyes with whites are not detected): use the grid", file=sys.stderr)
        return 1
    # eyes WITH WHITES pass the dark-blob test on their iris alone and would print a lid the size
    # of the pupil : a lens sits in a rim or skin, an iris sits in near-white sclera
    # This catches the clearly white-ringed ones, not every one, so the caution below always prints too.
    yy, xx = np.mgrid[0:256, 0:256]
    lumf, sat = a @ [0.299, 0.587, 0.114], a.max(axis=2) - a.min(axis=2)
    for _, _, (cx, cy, rx, ry) in best:
        d = ((xx - cx) / rx) ** 2 + ((yy - cy) / ry) ** 2
        ring = (d > 1.3) & (d < 4.0)
        if ((lumf > 160) & (sat < 70))[ring].mean() > 0.15:
            print("these eyes have whites (only the iris was found): use the grid", file=sys.stderr)
            return 1
    best.sort(key=lambda c: c[2][0])
    for _, _, (cx, cy, rx, ry) in best:
        # a little inside the dark disc, so the lid stays within the rim
        print(f"--eye {cx * k:.0f},{cy * k:.0f},{rx * k * 0.95:.0f},{ry * k * 0.95:.0f}", end=" ")
    print()
    print("found dark discs: confirm on avatar-blink's check image that each lid covers the whole eye", file=sys.stderr)
    return 0


def core(im: Image.Image) -> int:
    """The glowing chest emblem: the densest patch of bright pink-coral glow below the face.
    (Plain warm pixels are not enough: the rim light on the shoulders is warm too.)"""
    a, k = small(im)
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    glow = (r > 235) & (g > 110) & (b > 90) & (r - b > 50)
    glow[:110] = False
    ys, xs = np.nonzero(glow)
    if len(ys) < 8:
        print("no glowing emblem found", file=sys.stderr)
        return 1
    best = max(((((abs(ys - cy) < 12) & (abs(xs - cx) < 12)).sum(), cx, cy)
                for cy in range(110, 256, 4) for cx in range(0, 256, 4)))
    sel = (abs(ys - best[2]) < 12) & (abs(xs - best[1]) < 12)
    print(f"[{xs[sel].mean() / 2.56:.1f}, {ys[sel].mean() / 2.56:.1f}]")
    return 0


def grid(im: Image.Image, filename: str, box, step: int) -> int:
    W, H = im.size
    x0, y0, x1, y1 = box or (0, 0, W, H)
    c = im.crop((x0, y0, x1, y1))
    z = max(1, min(4, 1000 // max(c.size)))
    c = c.resize((c.size[0] * z, c.size[1] * z))
    d = ImageDraw.Draw(c)
    for i, x in enumerate(range((x0 // step + 1) * step, x1, step)):
        major = x % (step * 4) == 0
        d.line([((x - x0) * z, 0), ((x - x0) * z, c.size[1])], fill=(0, 255, 0) if major else (0, 110, 0))
        if major:
            d.text(((x - x0) * z + 2, 2), str(x), fill=(255, 255, 0))
    for y in range((y0 // step + 1) * step, y1, step):
        major = y % (step * 4) == 0
        d.line([(0, (y - y0) * z), (c.size[0], (y - y0) * z)], fill=(0, 255, 0) if major else (0, 110, 0))
        if major:
            d.text((2, (y - y0) * z + 2), str(y), fill=(255, 255, 0))
    print(files.write_check(filename, c))
    print(f"labels are the frame's own pixels (the crop is enlarged {z}x): read the numbers, never measure the image",
          file=sys.stderr)
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("what", choices=["eyes", "core", "grid"])
    ap.add_argument("name")
    ap.add_argument("look")
    ap.add_argument("mood", choices=files.frame_names())
    ap.add_argument("--box", help="x0,y0,x1,y1: only this part, larger")
    ap.add_argument("--step", type=int, default=25)
    a = ap.parse_args()
    im = Image.open(io.BytesIO(files.read_master(a.name, a.look, a.mood))).convert("RGB")
    if a.what == "eyes":
        return eyes(im)
    if a.what == "core":
        return core(im)
    box = tuple(int(v) for v in a.box.split(",")) if a.box else (0, 0, *im.size)
    if len(box) != 4 or not (0 <= box[0] < box[2] <= im.size[0] and 0 <= box[1] < box[3] <= im.size[1]) or a.step < 1:
        raise ValueError(f"a box is x0,y0,x1,y1 inside the picture ({im.size[0]}x{im.size[1]})")
    return grid(im, f"{a.name}-{a.look}-{a.mood}-grid.png", box, a.step)


if __name__ == "__main__":
    if sys.platform == "win32":
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    files.run_tool(main)
