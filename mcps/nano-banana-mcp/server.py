"""Nano Banana MCP — Gemini image generation (Nano Banana family) as an MCP tool."""
import io
import os
import sys
import tempfile
from pathlib import Path
from datetime import datetime

from mcp.server.fastmcp import FastMCP

try:
    from google import genai
    from google.genai import types
except ImportError:
    print("ERROR: google-genai not installed. Run: pip install google-genai mcp", file=sys.stderr)
    sys.exit(1)

API_KEY = os.environ.get("GEMINI_API_KEY")
if not API_KEY:
    print("ERROR: GEMINI_API_KEY env var not set. Get one at https://aistudio.google.com/apikey", file=sys.stderr)
    sys.exit(1)

# SELF-LOCATE the vault — this file lives at {root}/mcps/nano-banana-mcp/server.py, so the
# framework root is three parents up. Correct wherever the operator cloned, and through the
# ~/aios symlink. It used to join the home directory to a literal "aios" segment: with no
# symlink in place the mkdir(parents=True) at the write site did not fail, it CREATED a phantom
# ~/aios/vault tree and wrote generated images there instead of into the real vault — silently,
# while reporting success. Self-location removes the symlink dependency.
AIOS_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_OUTPUT_DIR = AIOS_ROOT / "vault" / "02 - assets" / "generated"

# The model is a SETTING, not a constant. Hardcoded, every operator stays on the oldest image
# model while Google ships newer ones, with nothing reporting it. Override per install with
# NANO_BANANA_MODEL, or per call with the `model` argument. List what your key can reach:
#   curl -s "https://generativelanguage.googleapis.com/v1beta/models?key=$GEMINI_API_KEY&pageSize=200" | grep -o '"models/[^"]*image[^"]*"'
DEFAULT_MODEL = os.environ.get("NANO_BANANA_MODEL", "gemini-3.1-flash-lite-image")

PICTURE_NAMES = {".png", ".jpg", ".jpeg", ".webp"}
MAX_REFERENCE_BYTES = 20 * 1024 * 1024


def picture_type(data: bytes) -> str | None:
    """What the bytes are, whatever the file is called."""
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if data[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    return None


def read_reference(ref: str):
    path = Path(ref).expanduser()
    if not path.is_file():
        raise ValueError(f"reference image not found: {ref}")
    if path.stat().st_size > MAX_REFERENCE_BYTES:
        raise ValueError(f"reference image is over 20 MB: {ref}")
    data = path.read_bytes()
    kind = picture_type(data)
    if path.suffix.lower() not in PICTURE_NAMES or not kind:
        raise ValueError(f"reference image must be a real PNG, JPEG or WebP: {ref}")
    return types.Part.from_bytes(data=data, mime_type=kind)


def check_output(path: Path) -> None:
    """Refused before the call, so nobody pays for a picture that can't be saved."""
    if path.suffix.lower() not in PICTURE_NAMES:
        raise ValueError(f"output_path must end in .png, .jpg, .jpeg or .webp: {path}")
    if path.is_symlink():
        raise ValueError(f"output_path is a link; give the picture's own path: {path}")
    if path.exists():
        if not path.is_file():
            raise ValueError(f"output_path is not a file: {path}")
        with open(path, "rb") as f:
            if not picture_type(f.read(12)):
                raise ValueError(f"output_path already holds something that isn't a picture: {path}")


def fit_to_name(path: Path, data: bytes) -> tuple[Path, bytes]:
    """The picture as its name says it is. A model picks its own format (gemini-3.1-flash-lite-image answers
    in JPEG), the API has no setting for it, and a .png that holds a JPEG is refused by whatever checks. With
    Pillow it is converted. When that can't be done, the file gets its true ending instead, unless that name is taken."""
    kind = picture_type(data)
    want = {".png": "PNG", ".webp": "WEBP"}.get(path.suffix.lower(), "JPEG")
    if not kind or kind == "image/" + want.lower():
        return path, data
    try:
        from PIL import Image
        image, buf = Image.open(io.BytesIO(data)), io.BytesIO()
        if want == "JPEG":
            image = image.convert("RGB")
        image.save(buf, want, **({"quality": 95} if want != "PNG" else {}))
        return path, buf.getvalue()
    except Exception:           # no Pillow, or a picture it can't read: it is already paid for, so keep it as it came
        other = path.with_suffix({"image/png": ".png", "image/webp": ".webp"}.get(kind, ".jpg"))
        return (path if other.exists() or other.is_symlink() else other), data    # never over a file nobody named


def save(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".tmp-", suffix=path.suffix)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        os.chmod(tmp, 0o644)
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


mcp = FastMCP("nano-banana")
client = genai.Client(api_key=API_KEY)


@mcp.tool()
def generate_image(
    prompt: str,
    output_path: str | None = None,
    aspect_ratio: str = "1:1",
    reference_images: list[str] | None = None,
    model: str | None = None,
) -> dict:
    """Generate an image from a text prompt using a Gemini image model (Nano Banana family).

    Args:
        prompt: Natural-language description of the desired image.
        output_path: Where to save the picture: a .png, .jpg, .jpeg or .webp name, new or over another
            picture. Use the `path` this returns: it is where the picture is. Defaults to your vault's 02 - assets/generated/{timestamp}.png
        aspect_ratio: One of "1:1", "16:9", "9:16", "4:3", "3:4". Default "1:1".
        reference_images: Optional local image paths (PNG/JPEG/WebP, up to 3) the model
            should look at, e.g. an approved character portrait, so a new pose keeps the same
            face, colours and proportions. The prompt then describes the change ("the same
            character, now working at a laptop"). Without it the model only has the words,
            and a character drifts between images.
        model: Gemini image model id. Defaults to $NANO_BANANA_MODEL, else gemini-3.1-flash-lite-image.

    Returns:
        Dict with keys: path (str), prompt (str), aspect_ratio (str), model (str), size_bytes (int).
    """
    if aspect_ratio not in {"1:1", "16:9", "9:16", "4:3", "3:4"}:
        raise ValueError(f"aspect_ratio must be one of 1:1, 16:9, 9:16, 4:3, 3:4 — got {aspect_ratio}")

    if output_path is None:
        output_path = str(DEFAULT_OUTPUT_DIR / f"{datetime.now().strftime('%Y%m%d-%H%M%S')}.png")

    out = Path(output_path).expanduser()
    check_output(out)

    contents: list = [read_reference(ref) for ref in (reference_images or [])[:3]]
    contents.append(prompt)

    response = client.models.generate_content(
        model=model or DEFAULT_MODEL,
        contents=contents,
        config=types.GenerateContentConfig(
            response_modalities=["IMAGE"],
            image_config=types.ImageConfig(aspect_ratio=aspect_ratio),
        ),
    )

    for part in response.candidates[0].content.parts:
        if part.inline_data and part.inline_data.data:
            out, data = fit_to_name(out, part.inline_data.data)
            save(out, data)
            return {
                "path": str(out),
                "prompt": prompt,
                "aspect_ratio": aspect_ratio,
                "model": model or DEFAULT_MODEL,
                "reference_images": list(reference_images or [])[:3],
                "size_bytes": out.stat().st_size,
            }

    raise RuntimeError("Gemini returned no image data — check prompt or API status.")


if __name__ == "__main__":
    mcp.run()
