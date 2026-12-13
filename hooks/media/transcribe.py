#!/usr/bin/env python3
"""
transcribe.py — local audio/video → text transcription (optional hook; macOS only).

A self-contained sibling to hooks/media/markitdown-convert.py. markitdown handles
DOCUMENTS; this handles MEDIA. markitdown's audio path is unusable for long-form
(its deps aren't installed, and even equipped it single-shots the whole file to
Google's Web Speech API — fine for a sentence, useless for a 49-min interview).

This does the path that actually works on Apple Silicon:
    download (if URL) → ffmpeg extract to 16kHz mono → mlx-whisper (large-v3-turbo)

Why mlx-whisper: fast on Apple Silicon, arbitrary length, high accuracy on
names/jargon, fully local (no third party, no rate limit).

**Platform: macOS/Apple-Silicon only (mlx).** This is a bundled *macOS enhancement*
to /aios:ingest — the command's routing calls it only on Apple Silicon Macs
(`uname -m` = arm64), and MarkItDown remains the cross-platform default for every
format (including YouTube captions and short audio). On an Intel Mac, Linux or
Windows, MarkItDown handles transcription (the long-form
local-audio gap is MarkItDown's own, unchanged); a cross-platform build would
swap mlx-whisper for faster-whisper (CPU/CUDA) — not yet wired. The script
checks the machine first (anything but macOS on arm64 exits saying mlx cannot
run there), then its deps, with an install hint if mlx is absent — so a
mis-route fails loudly and truthfully, never silently.

Usage:
    python3 hooks/custom/transcribe.py <input> [output.txt]
    python3 hooks/custom/transcribe.py video.mp4                 # → stdout
    python3 hooks/custom/transcribe.py video.mp4 out.txt         # → file
    python3 hooks/custom/transcribe.py "https://.../clip.mp4"    # URL → stdout
    python3 hooks/custom/transcribe.py pod.mp3 --language es

<input> may be a local media file (mp4/mov/webm/mkv/m4a/mp3/wav/...) OR a direct
media URL (it will be downloaded first). Note: a tweet/article PAGE url won't
work — pass the direct media file URL (e.g. video.twimg.com/.../*.mp4); the
page itself often 402s/blocks.

Requires: ffmpeg on PATH + mlx-whisper in the hooks venv
(`~/aios/hooks/.venv/bin/mlx_whisper`). Nothing creates that venv before this
script needs it, so install once with both steps:
`uv venv ~/aios/hooks/.venv && uv pip install --python ~/aios/hooks/.venv mlx-whisper`
(without uv: `python3 -m venv ~/aios/hooks/.venv && ~/aios/hooks/.venv/bin/pip install mlx-whisper`).
When it is missing, the script prints this command with this vault's own path.

Pass --language for any recording that is not in English: without it Whisper
detects the language from the opening audio, and a wrong guess comes back as
English text for speech in another language.
"""
import argparse
import os
import platform
import shlex
import shutil
import subprocess
import sys
import tempfile

# Windows consoles default to cp1252, which cannot encode the em dashes and
# symbols this script prints — so on Windows the report raised
# UnicodeEncodeError and aborted instead of printing. Already guarded this way
# in pipeline-executor.py, route-insight.py and claude-identity/context-monitor.py;
# these callers were simply missed. Safe on macOS/Linux, where stdout is UTF-8.
if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")


DEFAULT_MODEL = "mlx-community/whisper-large-v3-turbo"
# This file's own location: the real file when it is a symlink, otherwise the path as given, so a symlinked ~/aios keeps its spelling (#464).
HOOKS_DIR = os.path.dirname(os.path.dirname(os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__)))  # this file lives in hooks/media/; the venv stays hooks/.venv
VENV_DIR = os.path.join(HOOKS_DIR, ".venv")
MLX_WHISPER_BIN = os.path.join(VENV_DIR, "bin", "mlx_whisper")


def _die(msg):
    print(f"transcribe.py: {msg}", file=sys.stderr)
    sys.exit(1)


def _apple_silicon():
    """True only where mlx-whisper can run: macOS on arm64. An Intel Mac is
    macOS too, which is why the OS alone is not the test (#487). An x86_64
    Python under Rosetta reports x86_64 and cannot load mlx either, so
    platform.machine() is the right question, not the hardware's."""
    return sys.platform == "darwin" and platform.machine() == "arm64"


def _check_deps():
    # Before anything else: on a machine mlx cannot run on, the install hint
    # below would send the operator to a pip install that cannot succeed.
    if not _apple_silicon():
        _die(
            "mlx-whisper runs only on Apple Silicon Macs (arm64); this is "
            f"{sys.platform} / {platform.machine() or 'unknown'}.\n"
            "Use MarkItDown for this file instead (/aios:ingest falls back to it). "
            "A CPU engine for other machines is not wired yet."
        )
    if shutil.which("ffmpeg") is None:
        _die("ffmpeg not found on PATH. Install with `brew install ffmpeg`.")
    if not os.path.exists(MLX_WHISPER_BIN):
        _die(_install_hint())


def _install_hint():
    """The whole install, from where this vault actually is. hooks/.venv may not
    exist yet (no setup step creates it), and a venv made by `uv venv` has no pip,
    so `<venv>/bin/pip install` alone can fail with "no such file" (#503)."""
    venv = shlex.quote(VENV_DIR)
    pip_path = os.path.join(VENV_DIR, "bin", "pip")
    pip = shlex.quote(pip_path)
    if not os.path.isdir(VENV_DIR):
        return (
            f"mlx-whisper is not installed, and the hooks venv {VENV_DIR} does not exist yet. "
            "Create it and install once with:\n"
            f"    uv venv {venv} && uv pip install --python {venv} mlx-whisper\n"
            "  without uv:\n"
            f"    python3 -m venv {venv} && {pip} install mlx-whisper"
        )
    if os.path.exists(pip_path):
        return f"mlx-whisper not found in the hooks venv. Install once with:\n    {pip} install mlx-whisper"
    py = shlex.quote(os.path.join(VENV_DIR, "bin", "python"))
    return (
        f"mlx-whisper not found in the hooks venv {VENV_DIR}, which has no pip. Install once with:\n"
        f"    uv pip install --python {venv} mlx-whisper\n"
        "  without uv:\n"
        f"    {py} -m ensurepip && {pip} install mlx-whisper"
    )


def _download(url, dest_dir):
    """Download a direct media URL to a local file via curl."""
    dest = os.path.join(dest_dir, "source_media")
    print(f"transcribe.py: downloading {url} ...", file=sys.stderr)
    rc = subprocess.run(
        ["curl", "-sL", "-A", "Mozilla/5.0", url, "-o", dest]
    ).returncode
    if rc != 0 or not os.path.exists(dest) or os.path.getsize(dest) == 0:
        _die(f"download failed for {url} (curl rc={rc}). Pass a direct media URL, not a page URL.")
    return dest


def _extract_audio(src, dest_dir):
    """Normalize any audio/video to 16kHz mono mp3 (whisper-native, small)."""
    audio = os.path.join(dest_dir, "audio.mp3")
    print("transcribe.py: extracting audio (ffmpeg, 16kHz mono) ...", file=sys.stderr)
    rc = subprocess.run(
        ["ffmpeg", "-y", "-i", src, "-vn", "-ac", "1", "-ar", "16000",
         "-c:a", "libmp3lame", "-q:a", "5", audio],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ).returncode
    if rc != 0 or not os.path.exists(audio):
        _die("ffmpeg failed to extract audio. Is the input a valid media file?")
    return audio


def _transcribe(audio, dest_dir, model, language):
    """Run mlx-whisper. --condition-on-previous-text False is mandatory: without
    it the decoder falls into a repetition loop on trailing silence/outro and
    drops the back half of the file."""
    print(f"transcribe.py: transcribing with {model} (this can take a few min) ...", file=sys.stderr)
    cmd = [
        MLX_WHISPER_BIN, "--model", model,
        "--condition-on-previous-text", "False",
        "--output-format", "txt", "--output-name", "transcript",
        "--output-dir", dest_dir, "--verbose", "False",
    ]
    if language:
        cmd += ["--language", language]
    cmd.append(audio)
    # Send mlx-whisper's own stdout to stderr so this script's stdout carries
    # ONLY the transcript (the result is read from the .txt file below).
    rc = subprocess.run(cmd, stdout=sys.stderr).returncode
    out_txt = os.path.join(dest_dir, "transcript.txt")
    if rc != 0 or not os.path.exists(out_txt):
        _die(f"mlx-whisper failed (rc={rc}).")
    with open(out_txt, "r", encoding="utf-8") as f:
        return f.read()


def main():
    ap = argparse.ArgumentParser(
        description="Local audio/video → text (ffmpeg + mlx-whisper). macOS only; optional hook.",
    )
    ap.add_argument("input", help="media file path OR direct media URL")
    ap.add_argument("output", nargs="?", default=None, help="output .txt path (omit → stdout)")
    ap.add_argument("--language", default=None, help="language code (e.g. en, es). Omit → auto-detect; pass it for any recording not in English.")
    ap.add_argument("--model", default=DEFAULT_MODEL, help=f"mlx-whisper model (default: {DEFAULT_MODEL})")
    ap.add_argument("--keep-audio", action="store_true", help="don't delete the extracted audio (debug)")
    args = ap.parse_args()

    _check_deps()
    work = tempfile.mkdtemp(prefix="transcribe-")
    try:
        src = args.input
        if src.startswith("http://") or src.startswith("https://"):
            src = _download(src, work)
        elif not os.path.exists(src):
            _die(f"input not found: {src}")
        audio = _extract_audio(src, work)
        text = _transcribe(audio, work, args.model, args.language)
        if args.keep_audio:
            kept = os.path.join(os.getcwd(), "transcribe-audio.mp3")
            shutil.copy(audio, kept)
            print(f"transcribe.py: kept audio at {kept}", file=sys.stderr)
        if args.output:
            with open(args.output, "w", encoding="utf-8") as f:
                f.write(text)
            print(f"transcribe.py: {args.input} → {args.output} ({len(text.split())} words)", file=sys.stderr)
        else:
            sys.stdout.write(text)
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
