# /// script
# requires-python = ">=3.12"
# dependencies = ["resvg-py==0.5.0"]
# ///
"""Turn a drawn look into pictures: every <frame>.svg becomes a 1024 px <frame>.png.

  uv run --offline --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/avatar/avatar-draw.py NAME LOOK

For making a face without an image tool: Claude draws the character as SVG, one file per mood and one per
blink, and this renders them. Only drawings newer than their picture are rendered. No browser needed.

A drawing may use only what is inside it. One that points at a file, a web address or another document is
refused, and nothing is rendered from it.
"""
import re
import sys
import xml.parsers.expat
from pathlib import Path

import resvg_py

sys.path.insert(0, str(Path(__file__).resolve().parent))
import avatar_files as files  # noqa: E402

SVG_CAP = 4 * 1024 * 1024
INSIDE = re.compile(r"#[\w.:-]+")
PICTURE = re.compile(r"data:image/(?:png|jpeg);base64,[A-Za-z0-9+/=\s]+")
URL = re.compile(r"url\s*\(", re.I)
URL_INSIDE = re.compile(r"url\(\s*(['\"]?)#[\w.:-]+\1\s*\)", re.I)


def style_problem(text: str) -> str:
    """Anything in a style that could reach outside the drawing. A backslash or a comment can spell
    `url(` in a way this wouldn't see, so neither is allowed where a url or an @rule could be."""
    if "\\" in text or "@" in text or "/*" in text:
        return "a style with a backslash, an @rule or a comment"
    if len(URL.findall(text)) != len(URL_INSIDE.findall(text)):
        return "a style that points outside the drawing"
    return ""


def problem(svg: str) -> str:
    """Why this drawing can't be used, or ''. It reads the parsed drawing: entities and character codes are
    already resolved here, exactly as the renderer will see them."""
    found, styles, inside = [], [], []

    def start(tag, attrs):
        kind = tag.rpartition(":")[2].lower()
        inside.append(kind)
        if kind in ("script", "foreignobject"):
            found.append(f"a <{tag}> element")
        for key, value in attrs.items():
            local = key.rpartition(":")[2].lower()
            if local in ("href", "src", "base"):
                if not (INSIDE.fullmatch(value.strip()) or (local == "href" and PICTURE.fullmatch(value.strip()))):
                    found.append(f"a {key} that points outside the drawing")
            elif style_problem(value) and (local == "style" or URL.search(value) or "\\" in value):
                found.append(style_problem(value))

    def words(data):
        if "style" in inside:   # words written on the drawing itself may hold anything
            styles.append(data)

    def refuse(what):
        def handler(*_):
            found.append(what)
        return handler

    p = xml.parsers.expat.ParserCreate()
    p.StartElementHandler = start
    p.EndElementHandler = lambda _: inside.pop()
    p.CharacterDataHandler = words
    p.StartDoctypeDeclHandler = refuse("a DOCTYPE")
    p.EntityDeclHandler = refuse("an ENTITY")
    p.ProcessingInstructionHandler = refuse("a processing instruction")
    try:
        p.Parse(svg, True)
    except xml.parsers.expat.ExpatError as e:
        return f"it isn't a complete SVG ({e})"
    if style_problem("".join(styles)):
        found.append(style_problem("".join(styles)))
    return found[0] if found else ""


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 1
    name, look = sys.argv[1:]
    folder = files.look_folder(name, look)
    drawn = current = 0
    bad = []
    for frame in files.frame_names():
        svg, png = folder / f"{frame}.svg", folder / f"{frame}.png"
        if not svg.exists():
            continue
        if png.exists() and png.stat().st_mtime >= svg.stat().st_mtime:
            current += 1
            continue
        data = files.read_inside(files.avatars_dir(), files.look_parts(name, look) + (svg.name,), SVG_CAP)
        try:
            text = data.decode("utf-8")
            why = problem(text) if text else "it is empty, a link, or too large"
        except UnicodeDecodeError:
            why = "it isn't UTF-8 text"
        if why:
            bad.append(f"{svg.name}: {why}")
            continue
        files.write_atomic(png, bytes(resvg_py.svg_to_bytes(svg_string=text, width=1024, height=1024)))
        drawn += 1
        print(f"drew {png.name}")
    for b in bad:
        print(f"not drawn: {b}", file=sys.stderr)
    if not drawn + current + len(bad):
        print(f"no drawings in {folder}: they are named waiting.svg, blink.svg, working.svg, working-blink.svg …", file=sys.stderr)
        return 1
    print(f"{drawn} drawn, {current} already current")
    return 1 if bad else 0


if __name__ == "__main__":
    if sys.platform == "win32":
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    files.run_tool(main)
