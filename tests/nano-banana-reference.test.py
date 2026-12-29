"""generate_image passes reference images to the model, before the prompt, and refuses bad paths.

Runs offline: google.genai and mcp are replaced by stand-ins that record the request, so the
test checks what the server SENDS, not what Gemini answers. A control asserts that a call
without references still sends the prompt alone, exactly as before the parameter existed."""
import importlib.util, os, sys, tempfile, types
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sent = {}
answer = {}
PNG = b"\x89PNG\r\n\x1a\n"

answer["data"] = PNG + b"fake"

class FakePart:
    def __init__(self, data, mime_type): self.data, self.mime_type = data, mime_type
    @classmethod
    def from_bytes(cls, data, mime_type): return cls(data, mime_type)

class FakeModels:
    def generate_content(self, model, contents, config):
        sent["contents"] = contents
        sent["model"] = model
        img = types.SimpleNamespace(inline_data=types.SimpleNamespace(data=answer["data"]))
        return types.SimpleNamespace(candidates=[types.SimpleNamespace(content=types.SimpleNamespace(parts=[img]))])

genai = types.ModuleType("google.genai")
genai.Client = lambda api_key: types.SimpleNamespace(models=FakeModels())
gtypes = types.ModuleType("google.genai.types")
gtypes.Part = FakePart
gtypes.GenerateContentConfig = lambda **k: k
gtypes.ImageConfig = lambda **k: k
genai.types = gtypes
google = types.ModuleType("google"); google.genai = genai
fastmcp = types.ModuleType("mcp.server.fastmcp")
class FastMCP:
    def __init__(self, name): pass
    def tool(self): return lambda f: f
    def run(self): pass
fastmcp.FastMCP = FastMCP
for name, mod in {"google": google, "google.genai": genai, "google.genai.types": gtypes,
                  "mcp": types.ModuleType("mcp"), "mcp.server": types.ModuleType("mcp.server"),
                  "mcp.server.fastmcp": fastmcp}.items():
    sys.modules[name] = mod
os.environ["GEMINI_API_KEY"] = "test-only"
os.environ.pop("NANO_BANANA_MODEL", None)

spec = importlib.util.spec_from_file_location("server", ROOT / "mcps/nano-banana-mcp/server.py")
server = importlib.util.module_from_spec(spec); spec.loader.exec_module(server)

fails = 0
def check(cond, msg):
    global fails
    print(("ok   " if cond else "FAIL ") + msg); fails += 0 if cond else 1

with tempfile.TemporaryDirectory() as d:
    ref = Path(d) / "hero.png"; ref.write_bytes(PNG + b"ref")
    out = Path(d) / "out.png"

    # control: no references -> the prompt alone, as before
    r = server.generate_image("a fox", output_path=str(out))
    check(sent["contents"] in ("a fox", ["a fox"]), "without references the request is the prompt alone")
    check(r.get("reference_images") == [], "result reports no references")

    # one reference: image part first, prompt last
    server.generate_image("same fox, now running", output_path=str(out), reference_images=[str(ref)])
    c = sent["contents"]
    check(len(c) == 2 and isinstance(c[0], FakePart) and c[1] == "same fox, now running", "reference image goes before the prompt")
    check(c[0].mime_type == "image/png" and c[0].data == PNG + b"ref", "the reference's bytes and type are sent")

    # at most three
    server.generate_image("x", output_path=str(out), reference_images=[str(ref)] * 5)
    check(sum(isinstance(p, FakePart) for p in sent["contents"]) == 3, "no more than three references are sent")

    # model: default when unset, per-call argument wins, reported in the result
    r = server.generate_image("x", output_path=str(out))
    check(sent["model"] == "gemini-3.1-flash-lite-image" and r["model"] == sent["model"], "without NANO_BANANA_MODEL the default model is sent")
    r = server.generate_image("x", output_path=str(out), model="gemini-test-image")
    check(sent["model"] == "gemini-test-image" and r["model"] == "gemini-test-image", "a per-call model is sent and reported")

    # refusals
    (Path(d) / "notes.txt").write_text("hello")
    (Path(d) / "named.png").write_text("hello")
    (Path(d) / "big.png").write_bytes(PNG + b"0" * (20 * 1024 * 1024))
    refs = [("missing.png", "a missing file"), ("notes.txt", "a non-image type"), ("named.png", "text named .png"),
            ("big.png", "a reference over the size limit")]
    links = True
    try:
        (Path(d) / "linked.png").symlink_to(Path(d) / "notes.txt")
        refs.append(("linked.png", "a link named .png that leads to text"))
    except OSError:
        links = False
    for bad, why in [(str(Path(d) / n), w) for n, w in refs]:
        try:
            server.generate_image("x", output_path=str(out), reference_images=[bad]); check(False, f"refuses {why}")
        except ValueError:
            check(True, f"refuses {why}")

    # the type sent is what the file is, not what it is called
    (Path(d) / "photo.png").write_bytes(b"\xff\xd8\xff\xe0 jpeg")
    server.generate_image("x", output_path=str(out), reference_images=[str(Path(d) / "photo.png")])
    check(sent["contents"][0].mime_type == "image/jpeg", "a JPEG named .png is sent as a JPEG")

    # where it saves: any folder, a picture's name, and never over something else; refused before the call
    server.generate_image("x", output_path=str(Path(d) / "new" / "folder" / "a.png"))
    check((Path(d) / "new" / "folder" / "a.png").read_bytes() == PNG + b"fake", "saves in a new folder outside the vault")
    server.generate_image("x", output_path=str(out))
    check(out.read_bytes() == PNG + b"fake" and not list(Path(d).glob(".tmp-*")), "replaces another picture, and leaves nothing behind")
    outs = [("notes.txt", "a name that isn't a picture's"), ("named.png", "a file that isn't a picture"), ("new", "a folder")]
    if links:
        (Path(d) / "to-out.png").symlink_to(out)
        outs.append(("to-out.png", "a link"))
    for name, why in outs:
        sent.clear()
        try:
            server.generate_image("x", output_path=str(Path(d) / name)); check(False, f"refuses to save over {why}")
        except ValueError:
            check(not sent, f"refuses to save over {why}, before the call")
    check((Path(d) / "notes.txt").read_text() == "hello" and (Path(d) / "named.png").read_text() == "hello", "and those files are as they were")

    # the default model answers in JPEG: a .png name gets a PNG, or, with no Pillow yet, an honest name
    jpeg = answer["data"] = b"\xff\xd8\xff\xe0 a jpeg"
    pil = types.ModuleType("PIL")
    class Image:
        def convert(self, mode): return self
        def save(self, buf, kind, **k): buf.write({"PNG": PNG, "JPEG": b"\xff\xd8\xff", "WEBP": b"RIFF0000WEBP"}[kind] + b"made")
    pil.Image = types.SimpleNamespace(open=lambda f: Image())
    sys.modules["PIL"] = pil
    r = server.generate_image("x", output_path=str(Path(d) / "hero2.png"))
    check(r["path"].endswith("hero2.png") and Path(r["path"]).read_bytes() == PNG + b"made", "a JPEG answer saved as .png becomes a PNG")
    r = server.generate_image("x", output_path=str(Path(d) / "hero3.jpg"))
    check(Path(r["path"]).read_bytes() == jpeg, "saved as .jpg it is kept as it came")
    def unreadable(f): raise OSError("cannot identify image file")
    pil.Image = types.SimpleNamespace(open=unreadable)
    r = server.generate_image("x", output_path=str(Path(d) / "hero6.png"))
    check(r["path"].endswith("hero6.jpg") and Path(r["path"]).read_bytes() == jpeg, "a picture Pillow can't read is kept as it came: it was paid for")
    sys.modules["PIL"] = None                          # an install from before Pillow was listed
    r = server.generate_image("x", output_path=str(Path(d) / "hero4.png"))
    check(r["path"].endswith("hero4.jpg") and Path(r["path"]).read_bytes() == jpeg and not (Path(d) / "hero4.png").exists(),
          "without Pillow the file gets its true ending, and the path says so")
    (Path(d) / "hero5.jpg").write_text("notes")
    r = server.generate_image("x", output_path=str(Path(d) / "hero5.png"))
    check((Path(d) / "hero5.jpg").read_text() == "notes" and Path(r["path"]).read_bytes() == jpeg, "a name already taken is left alone, and the picture is still saved")

sys.exit(1 if fails else 0)
