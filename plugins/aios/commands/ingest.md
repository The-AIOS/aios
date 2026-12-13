---
tags:
  - aios
  - command
  - on-demand
description: Process a source into the vault — extract, file, cross-reference, log
allowed-tools: Read, Write, Edit, Bash, Grep, Glob, mcp__obsidian__read_note, mcp__obsidian__write_note, mcp__obsidian__patch_note, mcp__obsidian__search_notes, mcp__obsidian__list_directory, WebFetch, WebSearch
argument-hint: "<path-or-url-or-pasted-text>"
---

# /ingest — Process a Source Into the Vault

You are ingesting a new source into the vault. The source can be anything: an article, a PDF, a video transcript, a voice memo, meeting notes, a report, a Slack thread, a research paper, or a URL. Your job: read it, extract the key information, and integrate it into the existing vault — updating project notes, context files, reflections, and cross-references.

Read `USER.md` → `### /ingest` for command personalizations.

## When to use

When you find a source worth keeping — article, PDF, video transcript, voice memo, meeting notes, report, Slack thread, research paper, URL. The command reads it, extracts the key information, integrates it into the existing vault, and cross-references aggressively. A single source might touch 5-15 vault files — the bookkeeping is the LLM's job.


## The Principle

> "Instead of just retrieving from raw documents at query time, the LLM incrementally builds and maintains a persistent wiki. When you add a new source, the LLM doesn't just index it for later retrieval. It reads it, extracts the key information, and integrates it into the existing wiki — updating entity pages, revising topic summaries, noting where new data contradicts old claims." — Karpathy, LLM Wiki

A single source might touch 5-15 vault files. That's the point — the bookkeeping is the LLM's job.

## Steps

### 1. Receive the source

The user provides one of:
- A file path (any format — PDF, Word, Excel, PowerPoint, images, audio, EPUB, CSV, JSON, XML, ZIP)
- A URL (article, video, repo, YouTube)
- Pasted text (Slack thread, meeting notes, email)
- A reference ("ingest Karpathy's LLM Wiki post")

**File conversion (MarkItDown):**
For non-markdown files, convert first using the MarkItDown wrapper. **Work in a folder of this run's own**, never a fixed path: two ingests at once (two sessions, or a session and a scheduled job) would otherwise write and read the same file, and one could file the other's source while everything looked normal.
```bash
INGEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/aios-ingest.XXXXXX") && echo "$INGEST_DIR"   # once per ingest
python3 ~/aios/hooks/media/markitdown-convert.py <input_file> "$INGEST_DIR/source.md"
```
**Each tool call starts a fresh shell, so `$INGEST_DIR` does not carry over.** Note the path the first call printed and write it out literally in every later step (the transcript steps below, the read, the cleanup). When the ingest is filed, remove that folder with `rm -rf` and its literal path.

**A non-zero exit means no text came out: stop, and never ingest an empty file.** The script exits 2 with *"No text extracted"* when the source has no text layer (a scanned or image-only PDF is the usual case). Read the file directly instead (PDFs and images can be read as they are), or ask the operator for a text version.

Then read the converted markdown. Supported formats: PDF, Word (.docx), Excel (.xlsx), PowerPoint (.pptx), images (with OCR), audio (with transcription), HTML, CSV, JSON, XML, ZIP, YouTube URLs, EPUB.

**Routing by source type:**
- URL → `WebFetch` to retrieve content
- PDF/Word/Excel/PowerPoint/EPUB → MarkItDown conversion → read markdown
- Image → MarkItDown (OCR + EXIF) → read markdown
- YouTube URL → MarkItDown (`_youtube_converter` — caption extraction, fast, cross-platform) → read markdown
- Short audio → MarkItDown (transcription) → read markdown
- **Long-form audio/video, or a video whose SCREEN carries signal** → see **Media enhancements** below
- Markdown/text → read directly
- Pasted text → process directly

**Media enhancements (macOS — optional local upgrades; MarkItDown stays the cross-platform default).**
MarkItDown is the universal converter and remains **primary for every format above** — documents, images, YouTube captions, and short audio all go through it, on every platform. Two *macOS-only* enhancements handle the exact two things MarkItDown can't; neither demotes it:

1. **Long-form transcription — `hooks/media/transcribe.py` (Apple Silicon Mac · mlx-whisper).** MarkItDown's audio path single-shots the whole file to Google Web Speech — fine for a sentence, useless for a 49-min talk. **On an Apple Silicon Mac** (`uname -m` prints `arm64`), route *long-form* local audio/video through the local transcriber instead:
   ```bash
   python3 ~/aios/hooks/media/transcribe.py <media-file-or-direct-URL> "$INGEST_DIR/transcript.txt"
   ```
   `ffmpeg → mlx-whisper (large-v3-turbo)`, on-device, arbitrary length, no third party. **YouTube still goes through MarkItDown captions first** (faster); fall back to `transcribe.py` only if captions yield nothing. **Intel Mac (`uname -m` prints `x86_64`), Linux or Windows:** MarkItDown handles it, and say so before you start — `mlx-whisper` cannot run there, so `transcribe.py` would only stop with that message. The long-form-local-audio gap is MarkItDown's own, unchanged (a `faster-whisper` cross-platform build is future work).

2. **Video screen-comprehension — `hooks/media/video-watch.py` (macOS · opt-in).** A transcript is audio-only — it discards everything *shown* (slides, code, diagrams, terminal, charts). When a video's on-screen content carries signal the narration doesn't, layer the frame reader **on top of** the transcript (from MarkItDown captions OR `transcribe.py`):
   ```bash
   python3 ~/aios/hooks/media/video-watch.py <file-or-URL> --transcript "$INGEST_DIR/transcript.txt" --reader ocr --code
   ```
   `ffmpeg` scene-keyframes → pHash dedup → per-frame reader (`ocr` = verbatim via Apple Vision · `vlm` = structure via `claude -p` · `both`) → merged timeline. Ingest the **merged** Markdown instead of the transcript alone. Fortress-clean (on-device OCR + `claude -p`, no API key). **Opt-in** — trigger only when the request signals the screen matters (*"read the slides," "there's code on screen," "watch this tutorial"*) or the content is slide/code/whiteboard-heavy; a plain talking-head stays audio-only. **Non-macOS:** the `vlm` reader (`claude -p`) is cross-platform and works; the `ocr` reader needs Apple Vision — use `--reader vlm` off-Mac (the script says so + degrades, never crashes). Guide: `hooks/media/video-watch-guide.md`.

**Standalone MarkItDown usage (outside /ingest):**
```bash
# Convert any file to markdown
python3 hooks/media/markitdown-convert.py input.pdf                    # prints to stdout
python3 hooks/media/markitdown-convert.py input.pdf output.md          # saves to file
python3 hooks/media/markitdown-convert.py presentation.pptx slides.md  # PowerPoint → markdown
python3 hooks/media/markitdown-convert.py recording.mp3 transcript.md  # audio → transcript
```

### 2. Read and extract

Read the full source. Extract:
- **Key claims** — what does this source assert?
- **Entities** — people, companies, products, concepts mentioned
- **Actions** — anything the user should do, consider, or follow up on
- **Connections** — which existing vault projects, ventures, or context files relate?
- **Contradictions** — does anything here conflict with existing vault knowledge?

### 3. Discuss with the user

Before filing, present a brief summary:

```
## Ingest: {source title}

**Key takeaways:**
1. {takeaway}
2. {takeaway}
3. {takeaway}

**Vault connections I see:**
- [[project-name]] — {how it connects}
- [[context-file]] — {what to update}

**Contradictions flagged:**
- {existing claim} vs {new claim from source} — needs resolution

**Couldn't confirm:**
- {a claim from the source you could not verify} — looked in {where}; or "nothing — every claim above was checked"

**Where I'd file this:**
- Summary → `00 - notes/reflections/ingests/{slug}.md`
- Action items → [[project-name]] to-dos
- Context update → `context/observed/{file}.md` (if pattern-level)

Proceed? Or redirect?
```

Wait for the user to confirm, redirect, or add context before filing.

### 4. File into the vault

After confirmation:

**a. Write the summary page**
- Default location: `00 - notes/reflections/ingests/{slug}.md` (for knowledge/research metabolized from external sources)
- Alternative: `00 - notes/ideas/{slug}.md` (for half-formed thoughts)
- Alternative: directly into a project note's session notes (for project-specific sources)
- Include frontmatter: `title`, `type: ingest`, `source`, `source-date`, `ingested-by`, `created`, `tags`
- **Stamp outside material (#350).** Unless the source is the operator's own writing or recording, also include `provenance: external` and `sources: ["<kind>"]` (a JSON list: `"a web page"`, `"an email"`, `"a shared document"`, `"a PDF"`, `"a recording of other people"`). A later session reading the page is then told it holds outside content, and the context floor says so. Do this yourself even though the provenance hook also stamps notes written after outside content was read: a file you were handed, or a transcript you made, does not pass through a labelled connector. Never remove a stamp an existing page carries; only the operator does.
- Include a `## Source` section with link/path to the raw source
- End with a `## Couldn't confirm` section — each claim you could not verify and where you looked (the same list you showed in step 3). A source's own claims are not verified by being in the source; this is what separates what the vault now *knows* from what it was *told*.
- Use `[[wiki-links]]` for all vault connections

**b. Update related project notes**
- For each connected project: add relevant to-dos, update session notes, or update status
- Follow the rule: update project note FIRST, then cascade to `_index.md`

**c. Update context files (if warranted)**
- Only update observed context if the source reveals a pattern (2+ sessions of evidence)
- Update `business.md` if it's a strategic insight about a venture
- Update `ecosystem.md` if it changes how ventures connect
- Snapshot before editing (mandatory per CLAUDE.md rules)

**d. Flag contradictions**
- If the source contradicts existing vault content, add a `> ⚠️ Contradiction:` callout in the relevant file
- Don't auto-resolve — flag for the user to decide

**e. Update indexes**
- Add the new reflection/idea to the relevant `_index.md`
- Update the reflections or ideas index

### 5. Log the ingest

Append to today's daily note (if it exists) or note for `/close-day`:

```
### Ingested: {source title}
- Source: {URL/path}
- Filed to: [[reflection-slug]] + {N} project notes updated
- Contradictions: {none / listed}
- Action items: {count} added to project notes
```

### 6. Optional — infographic or explainer

After logging, offer the user a one-page visual summary:

> Want a visual of this ingest? **Infographic** (to share — a themed one-pager, via `aios/infographic-builder`) or **explainer** (to understand — an interactive walk through the argument or mechanism, via the `explainer` agent)?

If accepted, invoke the **[`aios/infographic-builder`](../../../skills/aios/infographic-builder/SKILL.md)** skill against the reflection file just written. Default output: `03 - export/infographics/{YYYY-MM-DD}-{slug}.html`. The skill handles theme matching (brand-first → `awesome-design-md` fallback), IA distillation, and rendering — `/ingest` just makes the offer.

If the operator picks the explainer, run the `explainer` agent (`agents/aios/communication/explainer.md`) with the reflection file just written as its subject (reader `operator`, budget `standard`). Default output: `03 - export/explainers/{YYYY-MM-DD}-{slug}.html`.

Skip silently if the user declines, or if the source is too thin to merit either (single tweet, sub-page note, half-formed idea).

## Output

- **Summary page** at `00 - notes/reflections/ingests/{slug}.md` (or `00 - notes/ideas/{slug}.md` for half-formed thoughts, or directly into a project note for project-specific sources)
- **Updated project notes** with to-dos, session-note entries, or status updates based on connections found
- **Updated context files** (`business.md`, `ecosystem.md`, observed context) when warranted — pattern-level only
- **Contradictions flagged** as `> ⚠️ Contradiction:` callouts in the relevant files (don't auto-resolve — flag for user decision)
- **Updated `_index.md`** in the destination folder
- **Daily-note log entry** under "Ingested:" so the day's close-day picks it up
- **Optional infographic** (if the user accepts the Step-6 offer) — themed self-contained HTML at `03 - export/infographics/{YYYY-MM-DD}-{slug}.html`, via `aios/infographic-builder`
- **Optional explainer** (if chosen at Step 6) — self-contained HTML walk at `03 - export/explainers/{YYYY-MM-DD}-{slug}.html`, via the `explainer` agent


## Rules

- **Never modify raw sources.** The source is immutable. The vault pages are the LLM's layer.
- **Outside words stay labelled.** A page saved from someone else's material carries `provenance: external` (step 4a); the stamp is sticky.
- **Always discuss before filing.** Show the user what you extracted and where you'd put it. Don't silently update 15 files.
- **Cross-reference aggressively.** Use `[[wiki-links]]` everywhere. The connections between pages are as valuable as the pages themselves.
- **Flag contradictions, don't resolve them.** The user decides what's current.
- **One source at a time.** Stay involved per source. Batch ingestion is possible but the user should opt into it.
- **Update project notes first, then index.** Source of truth → derived artifact. Always. (Antifragile #12)
