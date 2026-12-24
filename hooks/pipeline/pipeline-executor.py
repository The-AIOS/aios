#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = [
#     "google-api-python-client>=2.0",
#     "google-auth>=2.0",
#     "google-auth-httplib2>=0.1",
#     "requests>=2.28",
#     "tzdata>=2024.1",
# ]
# ///
"""
Pipeline Executor — CLI tool for vault-commands (/today, /close-day).

Guarantees external API calls (Calendar, Tasks, Slack) run before Claude
sees the command. Vault file reads stay with Claude (never skipped, fast).

Usage: uv run pipeline-executor.py --command today|close-day
Output: structured markdown to stdout (Claude reads it as Bash output).
Lazy imports: google-auth and googleapiclient are imported inside functions
to avoid ~200ms startup cost when they're not needed.
"""

import importlib.util
import sys
import stat
import time
import json
import re
from concurrent.futures import ThreadPoolExecutor
from concurrent.futures import TimeoutError as FuturesTimeout

# Fix Windows encoding — cp1252 doesn't support emojis in output
if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
from datetime import datetime, timezone
from pathlib import Path
from threading import Lock
from zoneinfo import ZoneInfo

# --- Config ---
# SELF-LOCATE the framework root. This file lives at {root}/hooks/pipeline/pipeline-executor.py,
# so the root is two parents up — true wherever the operator cloned, with or without a
# symlink. `.resolve()` follows links, so it lands on the REAL directory rather than the
# alias — correct either way, because the real directory is where the files actually are.
#
# WHY NOT A LITERAL PATH. These three used to be built from the home directory plus a
# fixed vault folder name — a leftover from the layout of the machine this framework was
# extracted from. It never generalized, so for any vault living somewhere else the effect
# was silent and doubly so: USER.md did not resolve, the executor logged "not found —
# using defaults" and ran with defaults (every configured calendar, account and channel
# ignored), and that warning was written to LOG_PATH — in the same nonexistent directory —
# inside a `try/except: pass`. The diagnostic failed by the same cause as the fault, so
# /today looked like it worked. Swapping in another fixed name would only move the
# hardcode: a symlink was prescribed as the "portability fix" precisely because this path
# was never parameterised. Self-location retires the convention instead of restating it.
#
# The CI "Migration drift" guard did not catch the original, because it grepped for the
# TEXTUAL path forms while the real hardcode was built programmatically from Path.home().
# The guard now covers that construction too — see .github/workflows. Keep these paths
# derived; do not reintroduce a literal vault folder name here. Reported 2026-07-28.
AIOS_ROOT = Path(__file__).resolve().parent.parent.parent  # hooks/pipeline/ -> root
SOURCES_PATH = AIOS_ROOT / "USER.md"
# These stay home-relative on purpose — they are NOT framework-root paths. The MCP servers
# own these locations, so they do not move when the vault does.
GOOGLE_CREDS_DIR_PRIMARY = Path.home() / ".google_workspace_mcp" / "credentials"
GOOGLE_CREDS_DIR_PERSONAL = Path.home() / ".google_workspace_mcp" / "credentials-personal"
# Any further account is declared with its own label — `- Google email (Acme.Labs): `…`` — and
# its credentials live beside Personal's, in credentials-<slug>/ (see _account_slug). The
# Personal slot is exactly this rule applied to the label "Personal", so it keeps its path.
GOOGLE_CREDS_ROOT = Path.home() / ".google_workspace_mcp"
SLACK_TOKENS_PATH = Path.home() / ".slack-mcp-tokens.json"
LOG_PATH = AIOS_ROOT / "hooks" / "pipeline-executor.log"
MAX_LOG_LINES = 500

PIPELINE_COMMANDS = {"today", "close-day"}
MAX_MSG_TEXT_LENGTH = 300  # truncate Slack message text in recap output

# Single global lock for credential file writes — simple, correct
_creds_lock = Lock()


_log_broken = False  # so an unwritable log warns once, not once per call


def _on_disk(path):
    """"here", "hidden", "absent" or "unsure". A sandbox hides a file by refusing it (macOS) or by putting a device
    over it (Linux). `Path.exists()` calls that absent, or raises on Python 3.11 to 3.13, so a session under
    the defenses' Raised level was told to set up a source that was set up and fine."""
    try:
        return "hidden" if stat.S_ISCHR(path.stat().st_mode) else "here"
    except (FileNotFoundError, NotADirectoryError):
        # On Linux a hidden FOLDER looks empty, so a file inside one is never proof that it is missing.
        return "unsure" if sys.platform.startswith("linux") and _defenses_raised() else "absent"
    except OSError:
        return "hidden"


def _defenses_raised():
    """"Raised", "partly raised" or "" (hooks/install/defenses.py reads the level from the live settings). Partly
    raised counts only with the sandbox on: without it nothing is hidden from a command, so the level explains nothing."""
    global _raised
    if _raised is None:
        try:
            spec = importlib.util.spec_from_file_location("aios_defenses", AIOS_ROOT / "hooks" / "install" / "defenses.py")
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            level = mod.quick_level()
            boxed = mod.effective(mod.raised(connectors=False))[1].get("sandbox.enabled", (False,))[0] is True
            _raised = "Raised" if level == "raised" else "partly raised" if level == "custom" and boxed else ""
        except (Exception, SystemExit):
            _raised = ""
    return _raised


_raised = None


def _sign_in_reason(path, fix):
    """Why a configured source was not read, when its sign-in could not be: hidden here, not there, or no telling."""
    found = _on_disk(path)
    if found == "unsure":
        return ("your defenses are %s, so commands can't tell whether this source's sign-in is there. Look again once "
                "they are at Standard (`/aios:defenses`)" % _defenses_raised())
    if found == "hidden":
        if _defenses_raised():
            return ("your defenses are " + _defenses_raised() + ", and they hide this source's sign-in from commands. Nothing is broken and "
                    "nothing needs setting up: it is read again once they are at Standard (`/aios:defenses`)")
        return ("this session's sandbox hides the sign-in at %s from commands. Nothing says it is broken, so don't "
                "set it up again: run this outside the sandbox" % path)
    return f"credentials not found at {path} — {fix}"


def log(msg):
    """Append to log file with rotation.

    Never fatal — a broken log must not take down the pipeline. But it announces itself
    once on stderr instead of vanishing: this function used to swallow every failure, so
    when the log path did not exist the messages explaining WHY the run was degraded were
    written into the same missing directory they were reporting on. A diagnostic channel
    that can fail by the same cause as the fault is not a diagnostic channel.
    """
    global _log_broken
    try:
        with open(LOG_PATH, "a", encoding="utf-8") as f:
            f.write(f"{datetime.now().isoformat()} | {msg}\n")
        # Rotate occasionally (check every call is cheap, rewrite is rare)
        if LOG_PATH.stat().st_size > 100_000:  # ~100KB
            lines = LOG_PATH.read_text(encoding="utf-8").splitlines()
            LOG_PATH.write_text("\n".join(lines[-MAX_LOG_LINES:]) + "\n", encoding="utf-8")
    except Exception as e:
        if not _log_broken:
            _log_broken = True
            print(f"⚠️  pipeline log unwritable at {LOG_PATH} ({e}) — continuing", file=sys.stderr)


# Phrases that mark a source as deliberately NOT in use. An operator who documents
# *why* they skip a source (good practice — it stops future sessions re-asking) would
# otherwise have that very documentation read as "enabled", because detection was a bare
# substring match: `if "Slack" in content`. The better the note, the more certain the
# parser became that the source was live — and the daily plan then reported a hard
# failure every morning for something the operator had deliberately turned off.
# Bilingual on purpose: USER.md is written in the operator's own language.
_NEGATION_MARKERS = (
    "no configurado", "no configurada", "sin configurar", "not configured",
    "no se usa", "no usar", "not used", "do not use", "don't use",
    "no conectada", "no conectado", "not connected",
    "desactivado", "desactivada", "disabled", "deshabilitado",
    "a propósito", "por decisión", "on purpose", "deliberately", "by choice",
    # Retired-state wording. A source that was REMOVED reads differently from one
    # that was never set up, and none of the words above appear in that phrasing --
    # so "Google Tasks - removed (operator decision)" scanned as an ENABLED source.
    "eliminado", "eliminada", "removed", "retirado", "retirada", "dado de baja",
    "fuera del sistema", "no lo uso", "no lo utilizo", "ya no",
)


def _is_operator_line(line):
    """False for lines the FRAMEWORK wrote into the operator's USER.md.

    A source may only be switched on by something the operator typed. The template
    ships explanatory blockquotes that name the sources in passing — e.g.
    "> Where Claude pulls data for daily plans… no calendar, tasks, or Slack." and
    "> Your timezone. Used by the pipeline executor for calendar queries and Slack
    recaps." — and neither carries a negation marker. Before this guard the first such
    line won the scan, so a freshly scaffolded USER.md reported every source as
    configured, and an operator who explicitly wrote "Slack — no se usa" was overruled
    by the documentation that came with the file. They had no way to see it: deleting
    the template's blockquotes is the last thing anyone would try, and it was the only
    thing that worked.

    Excluded:
      - blockquotes (`>`)          — template instructions
      - headings (`#`)             — section titles that name sources
      - HTML comments              — scaffolding notes
      - fully-italic lines         — the *EXAMPLE ONLY* convention used across templates,
                                     including list items whose text is italic (`- *Slack — …*`)
    """
    stripped = line.strip()
    if not stripped:
        return False
    if stripped.startswith((">", "#", "<!--")):
        return False
    if "example only" in stripped.lower():
        return False
    # Strip a leading list marker before testing for full emphasis: the template writes its
    # examples as italic BULLETS ("- *Slack — send/read messages…*"), so testing the raw line
    # would only catch un-bulleted ones. This was the miss that kept canonical's own USER.md
    # reporting Slack as configured after the first version of this guard.
    body = re.sub(r"^(?:[-*+]|\d+\.)\s+", "", stripped)
    if len(body) > 2 and body.startswith("*") and body.endswith("*"):
        return False
    return True


def _operator_lines(content):
    """Yield only the lines of USER.md that the OPERATOR wrote.

    Two exclusion mechanisms, because the template uses both:
      1. **Block-scoped** — an `*EXAMPLE ONLY …*` marker opens an example block, and
         everything until the next heading belongs to the template. This is what the
         `### Communication` section uses, and a sub-bullet inside it ("- *Key channels:
         #general…*") is not a declaration no matter how it is punctuated.
      2. **Line-scoped** — `_is_operator_line` above, for blockquotes, headings, comments
         and italic items outside a marked block.
    """
    in_example = False
    for line in content.split("\n"):
        stripped = line.strip()
        if stripped.startswith("#"):
            in_example = False          # a heading closes any open example block
        if "example only" in stripped.lower():
            in_example = True
            continue
        if in_example:
            if not _closes_example(line):
                continue
            # The operator wrote below the example block in the same section. The block used
            # to run to the next heading, so those lines were read as template and Calendar /
            # Tasks configured there reported "not configured".
            in_example = False
        if _is_operator_line(line):
            yield line


def _closes_example(line):
    """True for the first line after an EXAMPLE ONLY block that is plainly the operator's own:
    not blank, not indented (a wrapped continuation of an example bullet), not a quote, table,
    comment or fence, and not an italic example bullet. Anything ambiguous stays in the block,
    so a template line is never read as a declaration."""
    if not line.strip() or line[:1] in (" ", "\t"):
        return False
    stripped = line.strip()
    if stripped.startswith((">", "|", "<!--", "```")):
        return False
    body = re.sub(r"^(?:[-*+]|\d+\.)\s+", "", stripped)
    if body.startswith(("*", "_")):
        return False
    return True


def _mentions_enabled(content, keyword):
    """True when `keyword` appears on at least one OPERATOR line that does NOT negate it.

    Scans line by line rather than testing the whole document, so a single "Slack — no
    configurado" bullet no longer flips the source on. If every line mentioning the
    keyword negates it — or every such line came from the template rather than the
    operator — the source counts as off.
    """
    for line in _operator_lines(content):
        if keyword not in line:
            continue
        low = line.lower()
        if not any(marker in low for marker in _NEGATION_MARKERS):
            return True
    # Never mentioned, mentioned only on negated lines, or mentioned only by the
    # template → off. A USER.md containing nothing but the template enables nothing.
    return False


def parse_sources():
    """Parse USER.md Sources section for API IDs and configured sources."""
    config = {
        "configured": set(),
        "google_email_primary": None,
        "google_email_personal": None,
        # Accounts beyond Primary and Personal, in declaration order: [(label, email)].
        "google_accounts_extra": [],
        "google_tasks_list": None,
        "timezone": "UTC",  # Universal default — each user sets their timezone in USER.md
        # Whether that value came from USER.md or is the default above. Calendar QUERIES keep
        # using "UTC" either way (unchanged); only RENDERING reads this — see render_tz.
        "timezone_configured": False,
        "slack_channels_monitor": [],
        "slack_channels_skip": [],
        "slack_recap_enabled": False,
        "calendars_skip": [],
    }
    if not SOURCES_PATH.exists():
        # Loud on stderr, not only in the log. Running on defaults means every calendar,
        # account, timezone and Slack channel the operator configured is being ignored —
        # the run still "succeeds", which is precisely why this must not be quiet.
        msg = f"USER.md not found at {SOURCES_PATH} — running on defaults (configured sources ignored)"
        print(f"⚠️  {msg}", file=sys.stderr)
        log(msg)
        return config

    # encoding is EXPLICIT, not incidental: USER.md is UTF-8 (accents, emoji), but
    # Python on Windows defaults read_text() to the locale codepage (cp1252 on a
    # Western-European install), which raises UnicodeDecodeError on the first accented
    # character and kills the executor before a single source loads. The crash is only
    # written to the log, so the calling command reports zero API data with no visible
    # cause.
    content = SOURCES_PATH.read_text(encoding="utf-8")

    if _mentions_enabled(content, "Google Calendar"):
        config["configured"].add("calendar")
        if _mentions_enabled(content, "Google Calendar (Personal)"):
            config["configured"].add("calendar-personal")
    if _mentions_enabled(content, "Slack") and "### Communication" in content:
        config["configured"].add("slack")
    if _mentions_enabled(content, "Google Tasks"):
        config["configured"].add("tasks")
    if "### Dev projects" in content:
        config["configured"].add("dev-projects")

    # FIRST operator line wins for these identity fields, not the last one.
    #
    # These four are single-valued, but the scan below is a plain walk over every line
    # with no notion of which block it is in — so before this guard the LAST match won.
    # The template ships "### Google accounts" as a *Primary:* block followed by an
    # optional second block, and operators routinely add a further one: a
    # destination-only address, an old account, one explicitly annotated as not
    # connected via MCP. Any of those that names its address as "- Google email: `…`"
    # silently overwrote the primary that had already been read correctly.
    #
    # The consequence is invisible where it happens and misleading where it surfaces:
    # every downstream credentials lookup builds its path from this value
    # (GOOGLE_CREDS_DIR_PRIMARY / f"{email}.json"), so it resolves to a file that does
    # not exist and /today reports Calendar and Tasks as "configured but credentials
    # missing" — while the primary account's OAuth token is valid the whole time. The
    # operator is sent to re-authenticate a connector that was never broken.
    #
    # First-wins rather than a block sentinel on purpose: keying on a literal label
    # ("*Secondary:*") only covers the labels we thought to enumerate, and the second
    # block is operator-written prose that can say anything. Ordering is the one thing
    # the template does guarantee — the primary account is declared first.
    _scalar_parsed = set()
    for line in content.split("\n"):
        for pattern, key in [
            (r'- Google Tasks list: `(.+?)`', "google_tasks_list"),
            (r'- Google email: `(.+?)`', "google_email_primary"),
            (r'- Google email \(Personal\): `(.+?)`', "google_email_personal"),
            (r'- Timezone: `(.+?)`', "timezone"),
        ]:
            if key in _scalar_parsed:
                continue
            m = re.match(pattern, line)
            if m:
                config[key] = m.group(1)
                _scalar_parsed.add(key)

        # Parse channels to monitor
        m = re.match(r'- \*\*Channels to monitor:\*\* (.+)', line)
        if m:
            config["slack_channels_monitor"] = [
                ch.strip().lstrip("#") for ch in m.group(1).split(",")
            ]

        # Parse skip channels
        m = re.match(r'- \*\*Skip:\*\* (.+)', line)
        if m:
            config["slack_channels_skip"] = [
                ch.strip().lstrip("#").split(" ")[0] for ch in m.group(1).split(",")
            ]

        # Parse close-day recap flag
        if "Close-day recap:" in line and "enabled" in line.lower():
            config["slack_recap_enabled"] = True

        # Calendars the operator does not want in the daily plan (entertainment
        # feeds, subscriptions). Matched case-insensitively against the calendar's
        # display name OR its id, so either is a valid way to name one.
        #
        # Read in the form the template shows (plain label, value in backticks) as well as the
        # older bold label. Only the bold form used to match, so an operator who filled the line
        # in by following the template got an empty list, and nothing said so (#243). Backticked
        # values are taken from inside the backticks, so a trailing note on the line is not read
        # as a calendar name. The italic form stays unread: it is the template's placeholder.
        m = re.match(r'- (?:\*\*Calendars to skip:\*\*|Calendars to skip:) (.+)', line)
        if m:
            raw = m.group(1)
            if "`" in raw:
                raw = ",".join(re.findall(r'`([^`]*)`', raw))
            config["calendars_skip"] = [c.strip() for c in raw.split(",") if c.strip()]

    # Accounts beyond the two named slots. Each is "- Google email (<Label>): `…`" and is
    # queried only when "- Google Calendar (<Label>)" is also on an operator line — the same
    # two-line contract Personal already has, so an address listed for reference (an old
    # account, a destination-only alias) switches nothing on. First line per label wins,
    # for the reason the scalar guard above gives. Read from operator lines only, so the
    # template's italic placeholders declare nothing.
    _extra_seen = set()
    for line in _operator_lines(content):
        m = re.match(r'- Google email \((?!(?i:personal)\))([^)]+)\): `(.+?)`', line)
        if not m:
            continue
        label = m.group(1).strip()
        # Keyed by the folder the token lives in, not the label as typed: "Acme.Labs" and
        # "Acme Labs" share credentials-acme-labs/, and "Personal " is the Personal slot.
        slug = _account_slug(label)
        if not label or slug == "personal" or slug in _extra_seen:
            continue
        _extra_seen.add(slug)
        if _mentions_enabled(content, f"Google Calendar ({label})"):
            config["google_accounts_extra"].append((label, m.group(2)))

    # NOT widened to accept the template's italic form (`- *Timezone: …*`). The italics are
    # the placeholder marker on all four scalar lines, and a source may only be switched on
    # by something the operator typed: reading `- *Google email: `you@company.com`*` as
    # configured would send /today looking for credentials of an account that does not exist.
    config["timezone_configured"] = "timezone" in _scalar_parsed
    return config


def _account_slug(label):
    """Folder-safe form of an account label: "Acme.Labs" → "acme-labs", "Personal" → "personal"."""
    return re.sub(r"[^a-z0-9]+", "-", label.lower()).strip("-") or "account"


def _extra_account_creds(label, email):
    return GOOGLE_CREDS_ROOT / f"credentials-{_account_slug(label)}" / f"{email}.json"


def _tz_offset(timezone_name):
    """Compute UTC offset string from timezone name using zoneinfo."""
    try:
        zi = ZoneInfo(timezone_name)
        offset = datetime.now(zi).strftime("%z")
        # Convert +0300 to +03:00
        return f"{offset[:3]}:{offset[3:]}"
    except Exception:
        log(f"Unknown timezone '{timezone_name}', defaulting to +00:00 (UTC)")
        return "+00:00"


def _load_google_creds(creds_path):
    """Load Google OAuth credentials and refresh if expired or unknown."""
    from google.oauth2.credentials import Credentials
    from google.auth.transport.requests import Request

    creds_data = json.loads(creds_path.read_text(encoding="utf-8"))
    expiry_str = creds_data.get("expiry")
    expiry = None
    if expiry_str:
        parsed = datetime.fromisoformat(expiry_str)
        # google-auth expects UTC naive datetime
        if parsed.tzinfo is not None:
            from datetime import timezone as _tz
            parsed = parsed.astimezone(_tz.utc).replace(tzinfo=None)
        expiry = parsed

    creds = Credentials(
        token=creds_data["token"],
        refresh_token=creds_data["refresh_token"],
        token_uri=creds_data["token_uri"],
        client_id=creds_data["client_id"],
        client_secret=creds_data["client_secret"],
        scopes=creds_data.get("scopes", []),
        expiry=expiry,
    )
    if not creds.valid and creds.refresh_token:
        creds.refresh(Request())
        _save_refreshed_token(creds, creds_path)
    return creds


def _save_refreshed_token(creds, creds_path):
    """Save refreshed token back to disk (thread-safe, re-reads before writing)."""
    with _creds_lock:
        current = json.loads(creds_path.read_text(encoding="utf-8"))
        if creds.token != current["token"]:
            current["token"] = creds.token
            if creds.expiry:
                current["expiry"] = creds.expiry.isoformat()
            if creds.refresh_token and creds.refresh_token != current.get("refresh_token"):
                current["refresh_token"] = creds.refresh_token
            creds_path.write_text(json.dumps(current, indent=2), encoding="utf-8")


# Calendars that are feeds, not commitments. Holiday and birthday calendars are
# auto-subscribed by Google and would pad every daily plan with all-day noise.
_CALENDAR_FEED_SUFFIXES = (
    "#holiday@group.v.calendar.google.com",
    "#contacts@group.v.calendar.google.com",
)


def _skip_status(names):
    """The Pipeline Status line for `Calendars to skip`, so the list the executor actually read
    is visible. An operator who filled the line in a form the parser missed used to get an empty
    list and no sign of it (#243): the skipped calendars' events just kept arriving."""
    if not names:
        return "ℹ️ calendars to skip: none listed in USER.md"
    return f"ℹ️ calendars to skip: {len(names)} listed ({', '.join(names)})"


def _calendar_ids(service, skip=(), elsewhere=()):
    """Every calendar the account can read, primary first, feeds excluded.

    Reading only `primary` was the original behaviour and it is silently lossy:
    an account can carry many calendars (venture, role, personal), and work that
    lives on any of them is invisible to the daily plan. Invisible-but-real is
    the worst failure mode a planner can have — it does not look like an error,
    it looks like a free afternoon.

    `elsewhere` holds the addresses of the OTHER accounts this run reads. A calendar
    whose id is one of them is that account's own calendar, shared with or subscribed
    to from this one. It is already read under its own account, so reading it here as
    well printed each of its meetings twice, once in each account's block. Matched by
    id, never by name: an account's own calendar is usually named after its address,
    and renaming the copy from the subscribing account renames the original too, so no
    entry in the skip list can tell the two apart.
    """
    skip_lower = {s.lower() for s in skip}
    elsewhere_lower = {e.lower() for e in elsewhere}
    ids, primary = [], None
    page_token = None
    while True:
        resp = service.calendarList().list(pageToken=page_token, maxResults=250).execute()
        for cal in resp.get("items", []):
            cal_id = cal.get("id", "")
            if not cal_id or cal_id.endswith(_CALENDAR_FEED_SUFFIXES):
                continue
            name = cal.get("summaryOverride") or cal.get("summary") or cal_id
            if name.lower() in skip_lower or cal_id.lower() in skip_lower:
                continue
            if not cal.get("primary") and cal_id.lower() in elsewhere_lower:
                continue
            entry = (cal_id, name)
            if cal.get("primary"):
                primary = entry
            else:
                ids.append(entry)
        page_token = resp.get("nextPageToken")
        if not page_token:
            break
    return ([primary] if primary else []) + ids


def _event_key(event):
    """Identity of an event ACROSS calendars, for de-duplication.

    `iCalUID` is the cross-calendar identity: the same meeting seen from the
    organiser's calendar and from an invitee's calendar carries one iCalUID but
    two different `id`s — so keying on `id` would double-count every shared
    meeting, which is exactly what merging calendars makes possible. With
    `singleEvents=True` each recurring instance gets its own iCalUID, so
    distinct occurrences still stay distinct.

    The start time is folded in as a guard, and the (summary, start) fallback
    covers events that arrive without an iCalUID at all.
    """
    start = event.get("start", {})
    when = _instant_key(start.get("dateTime")) or start.get("date") or ""
    uid = event.get("iCalUID")
    return ("uid", uid, when) if uid else ("fallback", event.get("summary", ""), when)


def _instant_key(value):
    """A `dateTime` as one UTC string, so the same instant compares equal across calendars.

    Each calendar answers in its own offset: the work calendar may say `10:00:00+02:00`
    and a personal Gmail `08:00:00Z` for the one shared meeting. Compared as strings they
    differ, and a merged block shows the meeting twice. An unparseable value is returned
    unchanged, which is how it compared before.
    """
    if not value:
        return value
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return value
    if parsed.tzinfo is None:
        return value
    return parsed.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _event_instant(value, timezone_name):
    """The absolute instant of a Google `dateTime`, in the operator's timezone.

    Google does not return one consistent shape. A calendar that carries a
    timezone yields a local offset (`2026-09-22T15:00:00+02:00`); a calendar
    SUBSCRIBED from an ICS feed (`…@import.calendar.google.com` — an Outlook /
    M365 mirror is the common case) is normalised to UTC and yields
    `2026-09-21T10:10:00Z`, because a subscribed feed is not the account's to
    place. The stored instant is correct in both; only the rendering differs.

    Slicing the string (`dateTime[:16]`) therefore reads a UTC instant as if it
    were already local, and every mirrored event silently renders shifted by the
    account's own offset — two hours in Europe/Madrid in summer. It fails
    *quietly*: the times look plausible and the native calendars beside them are
    right, so nothing about the output says it is wrong.

    Returns None when the value cannot be parsed, so a single malformed event
    degrades to the old behaviour instead of taking the whole day's plan down.
    """
    if not value:
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    if parsed.tzinfo is None:
        return None
    # No timezone configured → the event's OWN offset, which is exactly how events rendered
    # before this converter existed. Converting to the "UTC" default instead made things
    # WORSE for that operator: a calendar they own reports a local offset, which the old
    # string-slicing happened to render correctly, and converting it to UTC shifted every
    # one of those meetings by their offset. Subscribed (UTC) feeds stay as they were — no
    # better, but no worse — until the operator sets the line.
    if timezone_name is None:
        return parsed
    try:
        return parsed.astimezone(ZoneInfo(timezone_name))
    except Exception:
        return parsed


def _local_hhmm(value, timezone_name):
    """HH:MM in the operator's timezone, whatever shape the API returned."""
    instant = _event_instant(value, timezone_name)
    if instant is not None:
        return instant.strftime("%H:%M")
    parts = (value or "")[:16].split("T")
    return parts[1] if len(parts) > 1 else ""


def _date_only(rfc3339):
    """The date part of an RFC3339 stamp (or a bare YYYY-MM-DD), as a date.

    Offset-agnostic on purpose: the window bounds this measures are built from
    the same local day string, so the offset carries no information here."""
    from datetime import date
    return date(int(rfc3339[0:4]), int(rfc3339[5:7]), int(rfc3339[8:10]))


# English on purpose, and hardcoded rather than `%A`: strftime's weekday name
# follows the process locale, so the same vault would print different headers on
# different machines — and the command docs quote this header's shape.
_WEEKDAYS = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")


def _weekday_name(day_str):
    """Weekday for a YYYY-MM-DD string — the label a reader actually scans.
    A bare date makes you count; 'Tuesday' does not."""
    try:
        return _WEEKDAYS[_date_only(day_str).weekday()]
    except Exception:
        return "?"


def _day_header(day_str):
    """The per-day header of a multi-day calendar block: `**YYYY-MM-DD (Weekday)**`."""
    return f"**{day_str} ({_weekday_name(day_str)})**"


def _per_calendar_cap(time_min, time_max):
    """How many events to request per calendar for a window.

    50 was sized for one day. A 14-day window on a busy calendar blows past it,
    and a silently truncated calendar is exactly the failure a lookahead exists
    to end — so the cap scales with the window (25 per day, at most 250, the
    API's own page ceiling)."""
    try:
        span_days = max(1, (_date_only(time_max) - _date_only(time_min)).days + 1)
    except Exception:
        return 50
    return 50 if span_days <= 1 else min(250, 25 * span_days)


def google_calendar_events(creds_path, email, time_min, time_max, detailed=False, skip=(), timezone_name="UTC", dated=False, also=(), read_accounts=()):
    """Fetch events from EVERY calendar on the account, merged and de-duplicated.

    `dated` prefixes each day with a `**YYYY-MM-DD (Weekday)**` header. It is off
    for a single-day window, where every line is trivially today, and ON for the
    multi-day lookahead — where a flat list of bare `14:00 – 18:00` lines cannot
    say WHICH day, which is the one thing a lookahead exists to answer. A reader
    counting all-day rows to infer the date is one missing all-day event away
    from attributing a meeting to the wrong morning.

    `also` is a list of `(label, creds_path, email)` for further accounts merged
    into the SAME block. The lookahead uses it: a block labelled AUTHORITATIVE
    that cannot see a second account makes every meeting living only there read
    as "not in the calendar". All accounts share one de-duplication pass and the
    primary is fetched first, so a meeting that invites two of the operator's
    addresses appears once, as the primary's. One further account failing is an
    error line in the block, never the whole lookahead.

    `read_accounts` is every address this run reads a calendar for. Each account
    skips the others' own calendars (see `_calendar_ids`), so a meeting already
    listed under its own account is not listed again under one that only
    subscribes to that calendar.
    """
    window = (_date_only(time_min), _date_only(time_max))
    if not also:
        return _render_calendar(_account_events(creds_path, email, None, time_min, time_max, skip,
                                                read_accounts),
                                email, timezone_name, detailed=detailed, dated=dated, window=window)

    # Each account is read in its own thread, under one shared deadline that sits inside the
    # executor's own timeout for this block. Read one after another, a single slow token made
    # the whole block miss that timeout, so the primary's events were lost with it. A further
    # account that is slow or fails becomes one line in the block. The primary still raises:
    # a lookahead without the primary would read as an empty calendar, not as a failure.
    accounts = [(None, creds_path, email)] + list(also)
    pool = ThreadPoolExecutor(max_workers=len(accounts))
    futs = [pool.submit(_account_events, c, e, l, time_min, time_max, skip, read_accounts)
            for l, c, e in accounts]
    pool.shutdown(wait=False)
    deadline = time.monotonic() + ACCOUNT_FETCH_DEADLINE
    seen = {}
    order = []
    for (label, _creds, acct_email), fut in zip(accounts, futs):
        try:
            part = fut.result(timeout=max(0.0, deadline - time.monotonic()))
        except Exception as exc:
            if label is None:
                raise
            why = "no answer in time" if isinstance(exc, FuturesTimeout) else exc
            order.append((("~error", f"{label}:{acct_email}"),
                          f"- ⚠️ account '{label}' ({acct_email}) could not be read: {why}"))
            continue
        # Primary first, so a meeting that invites two of the operator's addresses is kept
        # as the primary's and the later copies are dropped.
        for key, payload in part:
            if key[0] != "~error":
                if key in seen:
                    continue
                seen[key] = True
            order.append((key, payload))

    return _render_calendar(order, email, timezone_name, detailed=detailed, dated=dated,
                            window=(_date_only(time_min), _date_only(time_max)))


# Inside the executor's 15 s timeout for a calendar block, so a slow further account is
# reported as one line instead of failing the block.
ACCOUNT_FETCH_DEADLINE = 12


def _account_events(creds_path, email, label, time_min, time_max, skip, read_accounts=()):
    """One account's `(key, payload)` list, de-duplicated within that account."""
    seen, order = {}, []
    _collect_account_events(creds_path, email, label, time_min, time_max, skip, seen, order,
                            read_accounts)
    return order


def _tag_further_account(label, email, cal_id, cal_name):
    """Payload identity for a calendar read through a FURTHER account.

    The id is namespaced (`{label}:{id}`) so it can never pass `_render_calendar`'s
    "this is the primary's own calendar" test and render untagged; the name becomes
    `{label}` for that account's own calendar and `{label} · {name}` for any other
    calendar it can read, so `[DEV.F]` says which account, not just which calendar.
    """
    own = cal_id in (email, "primary")
    return f"{label}:{cal_id}", (label if own else f"{label} · {cal_name}")


def _collect_account_events(creds_path, email, label, time_min, time_max, skip, seen, order,
                            read_accounts=()):
    """Append one account's events to `order`, skipping any key already in `seen`.

    `label` is None for the account the block belongs to, and the label of a
    further account otherwise (see `_tag_further_account`). `read_accounts` is
    every address this run reads; the others' own calendars are skipped here."""
    from googleapiclient.discovery import build

    creds = _load_google_creds(creds_path)
    service = build("calendar", "v3", credentials=creds, cache_discovery=False)

    per_cal_cap = _per_calendar_cap(time_min, time_max)
    elsewhere = {a.lower() for a in read_accounts} - {email.lower()}
    for cal_id, cal_name in _calendar_ids(service, skip, elsewhere):
        shown_id, shown_name = (cal_id, cal_name) if label is None else \
            _tag_further_account(label, email, cal_id, cal_name)
        try:
            result = service.events().list(
                calendarId=cal_id,
                timeMin=time_min,
                timeMax=time_max,
                singleEvents=True,
                orderBy="startTime",
                maxResults=per_cal_cap,
            ).execute()
        except Exception as exc:
            # One unreadable calendar must not take the whole day's plan with it.
            order.append((("~error", shown_id), f"- ⚠️ calendar '{shown_name}' could not be read: {exc}"))
            continue

        for event in result.get("items", []):
            key = _event_key(event)
            if key in seen:
                continue
            seen[key] = True
            order.append((key, (shown_id, shown_name, event)))


def _all_day_span(event):
    """The days an all-day event covers, as dates: [start.date, end.date).

    Google's end.date is EXCLUSIVE, so a Wed-Fri event ends on Saturday. A missing or
    non-advancing end is read as one day rather than none."""
    from datetime import timedelta
    start = _date_only(event["start"]["date"])
    try:
        end = _date_only(event.get("end", {}).get("date", ""))
    except Exception:
        end = start
    n = max(1, (end - start).days)
    return [start + timedelta(days=i) for i in range(n)]


def _render_calendar(order, email, timezone_name, detailed=False, dated=False, window=None):
    """Render fetched events (and per-calendar read errors) as markdown lines.

    Pure — no network — so the ordering, timezone and day-grouping rules can be
    tested without a Google account. `order` is a list of `(key, payload)`,
    where payload is `(cal_id, cal_name, event)`, or an error line when
    `key[0] == "~error"`.
    """
    lines = []
    rendered = []
    for key, payload in order:
        if key[0] == "~error":
            lines.append(payload)
            continue
        rendered.append(payload)

    # A multi-day all-day event becomes one row per day it covers, each saying which day of
    # the span it is (#243). Listing it only on its first day made a Wed-Fri conference read
    # as a one-day thing, and the lookahead is AUTHORITATIVE, so Thursday and Friday read as
    # free. `window` (first and last date requested) keeps the rows inside the block: an event
    # that began before the window shows from the window's first day, still numbered from its
    # real start. The single-day render keeps one row and only gains the "day N of M".
    expanded = []
    for cal_id, cal_name, e in rendered:
        start = e.get("start", {})
        if "date" not in start:
            expanded.append((cal_id, cal_name, e, None, ""))
            continue
        try:
            span = _all_day_span(e)
        except Exception:
            expanded.append((cal_id, cal_name, e, start["date"], ""))
            continue
        total = len(span)
        for i, d in enumerate(span):
            if window and not (window[0] <= d <= window[1]):
                continue
            tag = f" (day {i + 1} of {total})" if total > 1 else ""
            expanded.append((cal_id, cal_name, e, d.isoformat(), tag))
            if not dated:
                break
    rendered = expanded

    # Chronological across all calendars. All-day events sort ahead of timed ones
    # because they are the day's context ("Home", travel), not appointments in it.
    def _sort_key(item):
        start = item[2].get("start", {})
        if "date" in start:
            return (item[3], 0, "")
        when = start.get("dateTime", "")
        # Sort on the LOCAL instant, not the raw string: mixing `…Z` and
        # `…+02:00` sorts by wall-clock digits, which puts a mirrored event on
        # the wrong side of the day boundary (01:00 local on the 22nd is stored
        # as 23:00Z on the 21st).
        instant = _event_instant(when, timezone_name)
        if instant is None:
            return (when[:10], 1, when)
        return (instant.strftime("%Y-%m-%d"), 1, instant.isoformat())

    current_day = None
    for cal_id, cal_name, e, all_day, span_tag in sorted(rendered, key=_sort_key):
        start = e.get("start", {})
        end = e.get("end", {})

        if dated:
            # The same local-instant rule the sort uses, so a header can never
            # disagree with the order of the lines beneath it.
            day = all_day
            if not day:
                inst = _event_instant(start.get("dateTime", ""), timezone_name)
                day = inst.strftime("%Y-%m-%d") if inst else start.get("dateTime", "")[:10]
            if day and day != current_day:
                current_day = day
                if lines:
                    lines.append("")
                lines.append(_day_header(day))

        summary = e.get("summary", "(no title)")
        # Name the calendar for anything off the primary, so a Bloom commitment
        # is not mistaken for a personal block (and vice versa).
        origin = "" if cal_id == email or cal_id == "primary" else f"  _[{cal_name}]_"
        if "date" in start:
            lines.append(f"- All day — {summary}{span_tag}{origin}")
        else:
            s_time = _local_hhmm(start.get("dateTime", ""), timezone_name)
            e_time = _local_hhmm(end.get("dateTime", ""), timezone_name)
            lines.append(f"- {s_time} – {e_time} — {summary}{origin}")

        if detailed:
            desc = e.get("description", "")
            if desc:
                lines.append(f"  Description: {desc[:200]}{'...' if len(desc) > 200 else ''}")
            attachments = e.get("attachments", [])
            for att in attachments:
                title = att.get("title", "untitled")
                mime = att.get("mimeType", "")
                file_id = att.get("fileId", "")
                lines.append(f"  Attachment: {title} ({mime}) [fileId: {file_id}]")

    return "\n".join(lines) if lines else "No events."


QUIET_STORE = AIOS_ROOT / "vault" / "01 - calendar" / "quiet-until.md"


def _quiet_module():
    import importlib.util
    path = Path(__file__).resolve().parent.parent / "vault" / "quiet-until.py"
    spec = importlib.util.spec_from_file_location("quiet_until", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def quiet_hidden(today_str, store=None):
    """Titles the operator deferred with quiet-until (#341), as keys, plus the key function.

    A deferred item must not reach the plan before its date, and a Google Task with its
    title would bring it back through Horizon or the due-today check. Returns (keys, key_fn,
    error). A store that cannot be read hides nothing and says so: showing a deferred task
    is recoverable, hiding a live one is not."""
    from datetime import date as _date
    try:
        mod = _quiet_module()
        return mod.hidden_keys(str(store or QUIET_STORE), _date.fromisoformat(today_str)), mod.key, None
    except Exception as e:  # never let the store break the morning pipeline
        log(f"quiet-until store unreadable: {e}")
        return set(), None, str(e)


def google_tasks_list(creds_path, task_list_id, quiet=None):
    """Fetch open Google Tasks. `quiet` is quiet_hidden()'s result: tasks whose title is
    deferred until a later date are left out (#341)."""
    from googleapiclient.discovery import build

    creds = _load_google_creds(creds_path)
    service = build("tasks", "v1", credentials=creds, cache_discovery=False)
    result = service.tasks().list(
        tasklist=task_list_id,
        showCompleted=False,
        maxResults=100,
    ).execute()

    return _render_tasks(result.get("items", []), quiet)


def _render_tasks(tasks, quiet=None):
    keys, key_fn, quiet_error = quiet if quiet else (set(), None, None)
    hidden = 0
    if keys and key_fn:
        shown = [t for t in tasks if key_fn(t.get("title", "")) not in keys]
        hidden = len(tasks) - len(shown)
        tasks = shown
    lines = []
    for t in tasks:
        title = t.get("title", "(no title)")
        due = t.get("due", "")[:10] if t.get("due") else "no due date"
        notes = t.get("notes", "")
        suffix = "..." if len(notes) > 80 else ""
        note_preview = f" — {notes[:80]}{suffix}" if notes else ""
        lines.append(f"- {title} (due: {due}){note_preview}")
    out = f"{len(tasks)} open tasks:\n" + "\n".join(lines) if tasks else "No open tasks."
    if hidden:
        out += (f"\n({hidden} more deferred with quiet-until; left out until their date. "
                "Do not mention or count them.)")
    if quiet_error:
        out += (f"\n⚠️ The quiet-until store could not be read ({quiet_error}); "
                "a deferred task may show above.")
    return out


SLACK_LIST_MAX_PAGES = 20  # conversations.list pages; a user token pages at ~100, far below `limit`
SLACK_RETRY_MAX_WAIT = 3   # seconds; a longer Retry-After is reported, not waited out
SLACK_UNREAD_WINDOW_DAYS = 7
SLACK_SEARCH_MAX_PAGES = 5  # search.messages pages of 100 (Tier 2: ~20/min)
SLACK_INFO_WORKERS = 4      # conversations.info is Tier 3 (~50/min); keep the burst small
# Seconds the no-counts path may spend before it reports what it has. Under the 15 s the
# pipeline waits for the Slack future, so a busy workspace returns a partial, labelled
# answer instead of a timeout with no cause in it.
SLACK_UNREADS_BUDGET_S = 8  # + the list calls before it + one ≤3 s retry stays under 15


def _slack_auth():
    """(token, headers, cookies) from the Slack MCP's token file."""
    if _on_disk(SLACK_TOKENS_PATH) in ("hidden", "unsure"):
        raise PermissionError(_sign_in_reason(SLACK_TOKENS_PATH, ""))
    if _on_disk(SLACK_TOKENS_PATH) == "absent":
        raise FileNotFoundError(f"Slack tokens not found at {SLACK_TOKENS_PATH}. Run `npx -y @jtalk22/slack-mcp@5.0.0 --setup` to configure.")
    tokens = json.loads(SLACK_TOKENS_PATH.read_text(encoding="utf-8"))
    token = tokens.get("SLACK_TOKEN", "")
    cookie = tokens.get("SLACK_COOKIE", "")
    return token, {"Authorization": f"Bearer {token}"}, {"d": cookie}


def _slack_get(method, params, headers, cookies, timeout=10):
    """One Slack Web API GET, returning its JSON body."""
    import requests
    import time
    resp = None
    for attempt in (1, 2):
        resp = requests.get(f"https://slack.com/api/{method}", params=params,
                            headers=headers, cookies=cookies, timeout=timeout)
        if getattr(resp, "status_code", 200) != 429:
            break
        # Rate limited: wait what Slack asks, once, within the pipeline's own deadline.
        wait = (resp.headers or {}).get("Retry-After", "1")
        if attempt == 2 or not str(wait).isdigit() or int(wait) > SLACK_RETRY_MAX_WAIT:
            return {"ok": False, "error": "ratelimited"}
        time.sleep(int(wait))
    try:
        return resp.json()
    except ValueError:
        return {"ok": False, "error": f"http_{getattr(resp, 'status_code', 'unknown')}"}


def _slack_conversations(headers, cookies):
    """Every conversation the operator is IN, across all pages of conversations.list.

    PAGINATED because a single call is not the whole list. The request asks for 200, but
    Slack pages a user token far below that (measured: 149 conversations over two pages),
    and the next page is only reachable through `response_metadata.next_cursor`. Reading
    one page dropped the rest without a trace — unreads and recap alike.

    MEMBERS ONLY because a user token also lists every public channel of the workspace,
    joined or not (`is_member: false`). DMs and group DMs carry no `is_member`; they are
    the operator's by construction.
    """
    convs, cursor = [], None
    for _ in range(SLACK_LIST_MAX_PAGES):
        params = {"types": "im,mpim,public_channel,private_channel",
                  "limit": 200, "exclude_archived": "true"}
        if cursor:
            params["cursor"] = cursor
        data = _slack_get("conversations.list", params, headers, cookies)
        if not data.get("ok"):
            raise RuntimeError(f"Slack API: {data.get('error', 'unknown')}")
        convs.extend(data.get("channels", []))
        cursor = (data.get("response_metadata") or {}).get("next_cursor")
        if not cursor:
            break
    return [c for c in convs if c.get("is_member", True)]


def _slack_ts(value):
    try:
        return float(value or 0)
    except (TypeError, ValueError):
        return 0.0


def _slack_unreads_without_counts(channels, headers, cookies):
    """Unread counts for a token whose conversations.list carries none.

    Returns ([(conversation, count)], note). Raises when unreads cannot be determined —
    never an empty list standing in for "could not tell".

    Measured with a Slack app's user token (#479): conversations.list has no
    `unread_count`, `last_read` or `latest`; conversations.info gives a DM its
    `unread_count_display` but a channel only `last_read`; users.counts and client.counts
    refuse the token type. Asking every conversation would cost one or two Tier-3 calls
    each — well over a hundred for an ordinary workspace, more than /today can wait for.

    So: search.messages (one call per 100 messages, a few pages) finds the conversations
    with messages in the window; conversations.info runs on those alone. A DM's count is
    Slack's own; a channel's is its matched messages newer than `last_read`, leaving out
    the operator's own messages and thread replies, which Slack's channel count also
    leaves out. Known limit, stated in the note: an unread older than the window, or a
    conversation that only had thread replies, is not seen.
    """
    import time
    from datetime import timedelta
    deadline = time.monotonic() + SLACK_UNREADS_BUDGET_S
    by_id = {c["id"]: c for c in channels if c.get("id")}

    auth = _slack_get("auth.test", {}, headers, cookies)
    if not auth.get("ok"):
        raise RuntimeError(f"could not read Slack unreads: auth.test → {auth.get('error', 'unknown')}")
    me = auth.get("user_id")

    since = datetime.now() - timedelta(days=SLACK_UNREAD_WINDOW_DAYS)
    after = (since - timedelta(days=1)).strftime("%Y-%m-%d")  # `after:` excludes the day named
    recent, page, truncated = {}, 1, False
    while True:
        data = _slack_get("search.messages",
                          {"query": f"after:{after}", "count": 100, "sort": "timestamp",
                           "sort_dir": "desc", "page": page}, headers, cookies)
        if not data.get("ok"):
            needed = f", needs `{data['needed']}`" if data.get("needed") else ""
            raise RuntimeError(
                "could not read Slack unreads: this token's conversation list carries no unread "
                f"counts, and the search that stands in for them failed ({data.get('error', 'unknown')}{needed})")
        msgs = data.get("messages") or {}
        for m in msgs.get("matches", []):
            cid = (m.get("channel") or {}).get("id")
            if cid in by_id:
                recent.setdefault(cid, []).append(m)
        pages = (msgs.get("paging") or {}).get("pages", 1)
        if page >= pages:
            break
        # Past half the budget, keep the rest for conversations.info.
        if page >= SLACK_SEARCH_MAX_PAGES or time.monotonic() > deadline - SLACK_UNREADS_BUDGET_S / 2:
            truncated = True
            break
        page += 1

    def _info(cid):
        if time.monotonic() > deadline:
            return {"ok": False, "error": "time budget spent"}
        try:
            return _slack_get("conversations.info", {"channel": cid}, headers, cookies)
        except Exception as ex:
            return {"ok": False, "error": type(ex).__name__}

    ids = list(recent)  # newest message first (search sorts so): the budget checks those first
    with ThreadPoolExecutor(max_workers=SLACK_INFO_WORKERS) as pool:
        infos = dict(zip(ids, pool.map(_info, ids)))

    counted, failed = [], {}
    for cid, data in infos.items():
        if not data.get("ok"):
            err = data.get("error", "unknown")
            failed[err] = failed.get(err, 0) + 1
            continue
        info = data.get("channel") or {}
        if "unread_count_display" in info or "unread_count" in info:
            n = info.get("unread_count_display") or info.get("unread_count") or 0
        else:
            last_read = _slack_ts(info.get("last_read"))
            n = sum(1 for m in recent[cid]
                    if _slack_ts(m.get("ts")) > last_read
                    and m.get("user") != me
                    and "thread_ts=" not in (m.get("permalink") or ""))
        if n > 0:
            counted.append((by_id[cid], n))

    failures = ", ".join(f"{e} ×{n}" for e, n in sorted(failed.items()))
    if ids and len(ids) == sum(failed.values()):
        raise RuntimeError(f"could not read Slack unreads: conversations.info failed for all "
                           f"{len(ids)} recently active conversations ({failures})")
    note = (f"_Read without Slack's unread counts (this token type has none): checked the "
            f"{len(ids)} conversations with messages in the last {SLACK_UNREAD_WINDOW_DAYS} days; "
            f"older unreads and thread replies are not seen._")
    if truncated:
        note += f" _Search stopped after {page} page(s), so the window is shorter than that._"
    if failed:
        note += f" _Could not check {sum(failed.values())} of them: {failures}._"
    return counted, note


def _slack_fix_hint():
    """What to do about a failed Slack read, for the kind of token on disk.

    The one fix line used to send everyone to re-extract a browser session from Chrome.
    For a Slack app's token that is the wrong work: nothing in a browser will change it.
    Reads only the token's prefix.
    """
    try:
        token = json.loads(SLACK_TOKENS_PATH.read_text(encoding="utf-8")).get("SLACK_TOKEN", "")
    except Exception:
        token = ""
    if token.startswith("xoxc-"):
        return ("Slack browser session expired or was rejected. Run `npx -y @jtalk22/slack-mcp@5.0.0 --setup` "
                "to re-extract tokens from Chrome.")
    if token.startswith("xoxp-"):
        return ("This is a Slack app user token (xoxp-); re-extracting from a browser does not apply. "
                "`invalid_auth` / `token_revoked` / `account_inactive` → reinstall the app to the workspace and "
                f"save its new user token in {SLACK_TOKENS_PATH}. `missing_scope` → add the scope named above to "
                "the app's user token scopes and reinstall (unreads need `search:read` and the `*:read` "
                "conversation scopes; the recap needs the `*:history` ones). `ratelimited`, `time budget spent` or a timeout → Slack was slow; run again in a minute.")
    if token.startswith("xoxb-"):
        return ("This is a bot token (xoxb-): it sees only the conversations the bot is in and cannot search, "
                "so it cannot read your unreads. Use the app's user token (xoxp-) instead.")
    return (f"Check the Slack token in {SLACK_TOKENS_PATH}, or run `npx -y @jtalk22/slack-mcp@5.0.0 --setup` "
            "to configure one.")


def slack_unreads():
    """Fetch Slack unread conversations with batch user name resolution."""
    import requests

    token, headers, cookies = _slack_auth()
    channels = _slack_conversations(headers, cookies)
    if token.startswith("xoxc-") or any("unread_count" in c for c in channels):
        # Browser session token: the list carries the counts itself.
        counted = [(c, c["unread_count"]) for c in channels if c.get("unread_count", 0) > 0]
        note = ""
    else:
        # Any other token (a Slack app's user token) gets no counts in the list. An empty
        # result here used to print "No unread conversations." over real unreads (#479).
        counted, note = _slack_unreads_without_counts(channels, headers, cookies)
    unreads = [c for c, _ in counted]
    counts = {c.get("id"): n for c, n in counted}

    if not unreads:
        return f"No unread conversations.{' ' + note if note else ''}"

    # Batch resolve: fetch all users once instead of N serial calls
    user_ids = {c["user"] for c in unreads if c.get("is_im") and c.get("user")}
    user_names = {}
    if user_ids:
        try:
            uresp = requests.get(
                "https://slack.com/api/users.list",
                params={"limit": 200},
                headers=headers,
                cookies=cookies,
                timeout=10,
            )
            udata = uresp.json()
            if udata.get("ok"):
                for u in udata.get("members", []):
                    if u.get("id") in user_ids:
                        user_names[u["id"]] = u.get("real_name") or u.get("name") or u["id"]
        except Exception as ex:
            log(f"Failed to resolve user names: {ex}")  # Fall back to raw IDs

    lines = []
    for c in sorted(unreads, key=lambda x: counts.get(x.get("id"), 0), reverse=True):
        if c.get("is_im") and c.get("user"):
            name = user_names.get(c["user"], c["user"])
        else:
            name = c.get("name") or c.get("id")
        count = counts.get(c.get("id"), 0)
        lines.append(f"- {name}: {count} unread")
    out = f"{len(unreads)} conversations with unreads:\n" + "\n".join(lines)
    return f"{out}\n{note}" if note else out


def slack_daily_recap(channels_skip, timezone_name):
    """Fetch today's messages from monitored channels + active DMs for close-day recap."""
    import requests
    from datetime import timedelta

    token, headers, cookies = _slack_auth()

    # Calculate today's start in the user's timezone
    zi = ZoneInfo(timezone_name)
    now = datetime.now(zi)
    today_start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    oldest_ts = str(today_start.timestamp())

    # Every conversation the operator is in (all pages, members only)
    all_channels = _slack_conversations(headers, cookies)

    # All non-DM channels except skip list
    skip_set = set(channels_skip)
    target_channels = [
        ch for ch in all_channels
        if ch.get("name") and not ch.get("is_im") and ch.get("name") not in skip_set
    ]

    # All DMs (we'll filter by activity after fetching)
    dm_channels = [ch for ch in all_channels if ch.get("is_im")]

    # Resolve all user names in one call
    all_user_names = {}
    try:
        # TODO: paginate for workspaces > 200 users
        uresp = requests.get("https://slack.com/api/users.list", params={"limit": 200},
                             headers=headers, cookies=cookies, timeout=10)
        udata = uresp.json()
        if udata.get("ok"):
            for u in udata.get("members", []):
                all_user_names[u["id"]] = u.get("real_name") or u.get("name") or u["id"]
    except Exception as ex:
        log(f"Failed to fetch user list for recap: {ex}")

    # Cap per channel — 200-user limit on users.list is fine for small teams
    MAX_MSGS = 50

    def _fetch_channel(ch_id, label):
        """Today's messages from one conversation: (section or None, error or None)."""
        try:
            hdata = _slack_get("conversations.history",
                               {"channel": ch_id, "oldest": oldest_ts, "limit": MAX_MSGS},
                               headers, cookies, timeout=5)
            if not hdata.get("ok"):
                return None, hdata.get("error", "unknown")
            msgs = hdata.get("messages", [])
            if not msgs:
                return None, None
            msg_lines = []
            for m in reversed(msgs):
                user = all_user_names.get(m.get("user", ""), m.get("user", "unknown"))
                text = m.get("text", "")[:MAX_MSG_TEXT_LENGTH]
                if text:
                    msg_lines.append(f"  [{user}] {text}")
            if msg_lines:
                return f"### {label} ({len(msgs)} messages)\n" + "\n".join(msg_lines), None
        except Exception as ex:
            log(f"Failed to fetch {label}: {ex}")
            return None, type(ex).__name__
        return None, None

    # Fetch all channels + DMs in parallel
    fetch_futures = {}
    # 10 workers — Slack Tier 3 rate limit is ~50 req/min, stay well under
    with ThreadPoolExecutor(max_workers=10) as fetch_pool:
        for ch in target_channels:
            ch_id = ch["id"]
            ch_name = ch.get("name", ch_id)
            fetch_futures[ch_id] = fetch_pool.submit(_fetch_channel, ch_id, f"#{ch_name}")
        for ch in dm_channels:
            ch_id = ch["id"]
            dm_user = all_user_names.get(ch.get("user", ""), ch.get("user", "unknown"))
            fetch_futures[ch_id] = fetch_pool.submit(_fetch_channel, ch_id, f"DM: {dm_user}")

        # A conversation that could not be read is COUNTED, not dropped. Dropping it made a
        # recap whose every fetch failed (rate limit, missing scope) read "No Slack activity
        # today" — the same silence #479 found in the unreads.
        sections, failed = [], {}
        for ch_id, fut in fetch_futures.items():
            try:
                result, err = fut.result(timeout=10)
            except Exception as ex:
                log(f"Recap future {ch_id} timed out or failed: {ex}")
                result, err = None, "timeout"
            if result:
                sections.append(result)
            if err:
                failed[err] = failed.get(err, 0) + 1

    n_failed = sum(failed.values())
    failures = ", ".join(f"{e} ×{n}" for e, n in sorted(failed.items()))
    if fetch_futures and n_failed == len(fetch_futures):
        raise RuntimeError(f"could not read the Slack recap: all {n_failed} conversations failed ({failures})")
    tail = f"_Could not read {n_failed} of {len(fetch_futures)} conversations: {failures}._" if failed else ""

    if not sections:
        if tail:
            return f"No Slack activity today in the conversations that could be read. {tail}"
        return "No Slack activity today in monitored channels."

    return "\n\n".join(sections + ([tail] if tail else []))


def run_pipeline(command_name):
    """Execute the API-only pipeline and return formatted results."""
    start_time = datetime.now()
    sources = parse_sources()
    tz_off = _tz_offset(sources["timezone"])
    # Rendering uses the operator's timezone only when they set one; otherwise None, which
    # renders each event in its own offset (see _event_instant). The query window above
    # deliberately keeps using sources["timezone"], so what is FETCHED does not change.
    render_tz = sources["timezone"] if sources.get("timezone_configured") else None
    log(f"Running pipeline for '{command_name}' | tz={sources['timezone']} ({tz_off})")

    today_str = start_time.strftime("%Y-%m-%d")
    time_min = f"{today_str}T00:00:00{tz_off}"
    time_max = f"{today_str}T23:59:59{tz_off}"

    # close-day needs the detailed calendar (attachments). The LOOKAHEAD is not
    # close-day-only: /today needs it as much.
    #
    # Until this change the lookahead was fetched only for close-day, so /today
    # saw exactly one day of live calendar and took every later date from the
    # vault — a derived surface. For a meeting with invitees the authoritative
    # source is the invite, never a note that restates it. When a meeting moves,
    # every vault copy of its date keeps the old one, and nothing errors: a date
    # that has rotted reads exactly like one that has not.
    #
    # 14 days, not 7: a meeting that slides INTO the coming week needs to be seen
    # before it is inside it, while there is still time to move the prep.
    is_close_day = command_name == "close-day"
    from datetime import timedelta
    LOOKAHEAD_DAYS = 14
    next_week_str = (start_time + timedelta(days=LOOKAHEAD_DAYS)).strftime("%Y-%m-%d")
    time_max_week = f"{next_week_str}T23:59:59{tz_off}"

    results = {}
    errors = {}
    futures = {}

    extra_accounts = sources.get("google_accounts_extra", [])
    with ThreadPoolExecutor(max_workers=7 + len(extra_accounts)) as pool:
        creds_primary = GOOGLE_CREDS_DIR_PRIMARY / f"{sources['google_email_primary']}.json" if sources["google_email_primary"] else None
        creds_personal = GOOGLE_CREDS_DIR_PERSONAL / f"{sources['google_email_personal']}.json" if sources["google_email_personal"] else None

        # Which accounts this run reads a calendar for, decided once: the same three tests
        # gate each account's own block, the lookahead, and the set below.
        read_primary = "calendar" in sources["configured"] and creds_primary and _on_disk(creds_primary) == "here"
        read_personal = ("calendar-personal" in sources["configured"]
                         and creds_personal and _on_disk(creds_personal) == "here")
        read_extra = [(label, email, _extra_account_creds(label, email))
                      for label, email in extra_accounts]
        read_extra = [(label, email, creds) for label, email, creds in read_extra if _on_disk(creds) == "here"]
        # Every address this run reads. Each account skips the others' own calendars (see
        # _calendar_ids), so an account that subscribes to another's calendar to see everything
        # in one place does not repeat that account's meetings in its own block. An account
        # left out here (not configured, or no token on disk) is not read, so its calendar is
        # still shown through any account that can see it.
        read_accounts = frozenset(
            ([sources["google_email_primary"]] if read_primary else [])
            + ([sources["google_email_personal"]] if read_personal else [])
            + [email for _label, email, _creds in read_extra])

        if read_primary:
            futures["calendar_primary"] = pool.submit(
                google_calendar_events, creds_primary,
                sources["google_email_primary"], time_min, time_max,
                detailed=is_close_day, skip=sources["calendars_skip"],
                timezone_name=render_tz, read_accounts=read_accounts
            )
            # Lookahead — every command, not just close-day. See LOOKAHEAD_DAYS above.
            # Every configured account, merged into ONE block: it is the block /today
            # reconciles vault dates against, so a meeting that lives only on a second
            # account must be in it — otherwise "no matching event" is the answer for
            # every such meeting and a moved date goes unnoticed.
            lookahead_also = []
            if read_personal:
                lookahead_also.append(("personal", creds_personal, sources["google_email_personal"]))
            for label, email, creds_extra in read_extra:
                lookahead_also.append((label, creds_extra, email))
            futures["calendar_next_week"] = pool.submit(
                google_calendar_events, creds_primary,
                sources["google_email_primary"], time_min, time_max_week,
                skip=sources["calendars_skip"], dated=True,
                timezone_name=render_tz, also=lookahead_also, read_accounts=read_accounts
            )
        if read_personal:
            futures["calendar_personal"] = pool.submit(
                google_calendar_events, creds_personal,
                sources["google_email_personal"], time_min, time_max,
                skip=sources["calendars_skip"],
                timezone_name=render_tz, read_accounts=read_accounts
            )
        # Further accounts: today's calendar as its own block (the lookahead above already
        # merges them).
        for label, email, creds_extra in read_extra:
            futures[f"calendar_extra_{_account_slug(label)}"] = pool.submit(
                google_calendar_events, creds_extra, email, time_min, time_max,
                skip=sources["calendars_skip"], timezone_name=render_tz,
                read_accounts=read_accounts
            )
        if "tasks" in sources["configured"] and sources["google_tasks_list"] and creds_primary and _on_disk(creds_primary) == "here":
            futures["tasks"] = pool.submit(
                google_tasks_list, creds_primary,
                sources["google_tasks_list"], quiet_hidden(today_str)
            )
        # Credential guard, matching calendar/tasks above. Without it Slack was the one
        # source that attempted a fetch with no tokens on disk, turning a missing optional
        # integration into a hard ❌ in every morning's plan instead of a quiet skip.
        if "slack" in sources["configured"] and _on_disk(SLACK_TOKENS_PATH) == "here":
            futures["slack"] = pool.submit(slack_unreads)
            # Slack daily recap — both today and close-day if enabled
            if sources["slack_recap_enabled"]:
                futures["slack_recap"] = pool.submit(
                    slack_daily_recap, sources["slack_channels_skip"], sources["timezone"]
                )

        for key, future in futures.items():
            try:
                timeout = 30 if key == "slack_recap" else 15
                results[key] = future.result(timeout=timeout)
            except Exception as ex:
                # A future timeout's str() is empty: say what it was.
                errors[key] = str(ex) or f"{type(ex).__name__} — no answer within {timeout}s"
                log(f"{key} failed: {ex}")

    # Build status
    status = []
    for key in futures:
        if key in results:
            status.append(f"✅ {key}")
        else:
            status.append(f"❌ {key}: {errors.get(key, 'unknown')}")
    # Distinguish "operator never turned this on" from "turned on but unusable". Reporting
    # both as "not configured" hid a real problem: a source the operator HAD configured but
    # whose credentials were missing read as a deliberate choice, so nobody went looking.
    #
    # AND THEN SAY WHICH PRECONDITION FAILED. This used to report "configured but credentials
    # missing" for EVERY absent future, while the guard that creates the Tasks future requires
    # THREE independent things: the source configured, a list ID present in USER.md, and
    # credentials on disk. Three preconditions collapsed into one diagnosis, and the one chosen
    # was the most expensive to chase.
    #
    # Reported 2026-08-28 by an operator who re-authenticated OAuth FIVE MORNINGS IN A ROW
    # while the real cause was a missing config line. A message naming the wrong cause is worse
    # than a generic one: a generic message makes you look, a wrong specific one makes you work.
    # The distinction the comment above already draws needed one more step — once you know it
    # is unusable, say why.
    sign_ins = {"calendar": creds_primary, "calendar-personal": creds_personal, "tasks": creds_primary, "slack": SLACK_TOKENS_PATH}
    for source, mapped in [("calendar", "calendar_primary"), ("calendar-personal", "calendar_personal"), ("tasks", "tasks"), ("slack", "slack")]:
        if mapped not in futures:
            if source in sources["configured"]:
                if source == "tasks" and not sources["google_tasks_list"]:
                    reason = ("missing list ID — add `- Google Tasks list: `<ID>`` to USER.md → ## Sources "
                              "(get the ID from the Tasks API: tasklists.list)")
                elif sign_ins[source] is None:
                    reason = "no Google email for it in USER.md → ## Sources, so there is no sign-in to look for"
                elif _on_disk(sign_ins[source]) != "here":
                    # Each source's OWN file: this named the primary Google one for every source, Slack included.
                    reason = _sign_in_reason(sign_ins[source], "run the setup for this source")
                else:
                    # Deliberately vague, and honest about being vague: the preconditions
                    # enumerated above may not be the only ones. A default that names a cause
                    # it never verified is precisely the failure being fixed here.
                    reason = "prerequisites incomplete — no known cause matched, so this needs a look"
                status.append(f"⏭️ {source}: configured but not queried — {reason}")
            else:
                status.append(f"⏭️ {source}: not configured")
    for label, email in extra_accounts:
        key = f"calendar_extra_{_account_slug(label)}"
        if key not in futures:
            status.append(f"⏭️ calendar ({label}): configured but not queried — " + _sign_in_reason(
                _extra_account_creds(label, email), "authorise this account, then place its token there"))
    if "calendar" in sources["configured"]:
        status.append(_skip_status(sources["calendars_skip"]))

    elapsed = (datetime.now() - start_time).total_seconds()

    has_errors = bool(errors)
    lines = [f"# Pre-loaded API Data (pipeline-executor {elapsed:.1f}s)", ""]
    if has_errors:
        failed = ", ".join(errors.keys())
        lines.extend([f"⚠️ **Partial load — {failed} failed.** Tell the user what failed and how to fix it (see details below).", ""])

    # Calendar Primary
    if "calendar_primary" in results:
        lines.extend([f"## Google Calendar — Primary ({sources['google_email_primary']})", results["calendar_primary"], ""])
    elif "calendar_primary" in errors:
        lines.extend([f"## Google Calendar — Primary ({sources['google_email_primary']})",
                       f"❌ FAILED: {errors['calendar_primary']}",
                       "Fix: re-authenticate Google Workspace MCP — open a new session and call any `mcp__google-workspace__*` tool to trigger OAuth refresh.", ""])

    # Calendar lookahead — every command. This block is the authoritative answer to
    # "when is that meeting?"; a date in a vault note is a copy and may have rotted.
    if "calendar_next_week" in results:
        lines.extend([f"## Google Calendar — Next {LOOKAHEAD_DAYS} days (AUTHORITATIVE — reconcile vault dates against this)",
                       results["calendar_next_week"], ""])
    elif "calendar_next_week" in errors:
        lines.extend([f"## Google Calendar — Next {LOOKAHEAD_DAYS} days",
                       f"❌ FAILED: {errors['calendar_next_week']}",
                       "Fix: same as Calendar Primary.", ""])

    # Calendar Personal
    if "calendar_personal" in results:
        lines.extend([f"## Google Calendar — Personal ({sources['google_email_personal']})", results["calendar_personal"], ""])
    elif "calendar_personal" in errors:
        lines.extend([f"## Google Calendar — Personal ({sources['google_email_personal']})",
                       f"❌ FAILED: {errors['calendar_personal']}",
                       "Fix: re-authenticate Google Workspace Personal MCP — open a new session and call any `mcp__google-workspace-personal__*` tool.", ""])

    # Further accounts, in the order USER.md declares them
    for label, email in extra_accounts:
        key = f"calendar_extra_{_account_slug(label)}"
        if key in results:
            lines.extend([f"## Google Calendar — {label} ({email})", results[key], ""])
        elif key in errors:
            lines.extend([f"## Google Calendar — {label} ({email})",
                           f"❌ FAILED: {errors[key]}",
                           f"Fix: re-authenticate the {label} account and refresh its token in "
                           f"{_extra_account_creds(label, email).parent}.", ""])

    # Tasks
    if "tasks" in results:
        lines.extend(["## Google Tasks", results["tasks"], ""])
    elif "tasks" in errors:
        lines.extend(["## Google Tasks",
                       f"❌ FAILED: {errors['tasks']}",
                       "Fix: same as Calendar — re-authenticate Google Workspace MCP (Tasks uses the same credentials).", ""])

    # Slack unreads
    if "slack" in results:
        lines.extend(["## Slack Unreads", results["slack"], ""])
    elif "slack" in errors:
        lines.extend(["## Slack Unreads",
                       f"❌ FAILED: {errors['slack']}",
                       f"Fix: {_slack_fix_hint()}", ""])

    # Slack daily recap (close-day only)
    if "slack_recap" in results:
        lines.extend(["## Slack Daily Recap",
                       "Claude: summarize this activity, identify action items/pendings for the user, and flag anything that needs a response.",
                       "", results["slack_recap"], ""])
    elif "slack_recap" in errors:
        lines.extend(["## Slack Daily Recap",
                       f"❌ FAILED: {errors['slack_recap']}",
                       f"Fix: {_slack_fix_hint()}", ""])

    lines.extend(["## Pipeline Status", *status, f"Total: {elapsed:.1f}s"])

    return "\n".join(lines)


def main():
    """CLI entry point — python3 pipeline-executor.py --command today"""
    import argparse
    parser = argparse.ArgumentParser(description="Pipeline executor for vault-commands")
    parser.add_argument("--command", required=True, choices=sorted(PIPELINE_COMMANDS),
                        help="Which command to run the pipeline for")
    args = parser.parse_args()

    try:
        log(f"Pipeline detected: {args.command}")
        context = run_pipeline(args.command)
        log(f"Pipeline complete: {len(context)} chars")
        print(context)
    except Exception as ex:
        log(f"Fatal error: {ex}")
        print(f"# Pre-loaded API Data\n\n❌ Pipeline executor crashed: {ex}")


if __name__ == "__main__":
    main()
