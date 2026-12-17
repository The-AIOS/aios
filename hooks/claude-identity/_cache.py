#!/usr/bin/env python3
"""
_cache.py — Claude Code statusLine payload reader.

Reads a JSON payload from stdin (the statusLine input via tee), extracts the
rate_limits object + current account email, and writes a small cache file at
~/.claude/rate-limit-cache.json. Invoked by the `cache` subcommand of
claude-identity.sh.

After writing the cache, fires a fire-and-forget `_watch.py` invocation
to evaluate threshold-crossing for fast (sub-30s) account rotation. The
launchd watcher remains as a 30-min safety net for sessions where the
statusLine path is broken or absent.

Silent on success and on benign failures (empty input, malformed JSON, no
rate_limits field). We do NOT want this script to ever break a turn — the
statusLine refreshes several times per turn and a crash here would surface
noise to the user. If something goes wrong we drop a note to stderr and exit 0.
"""
import json
import os
import subprocess
import sys
import time

# Text read from files (vault headings, request payloads, names) carries "→", "—" and
# accents. On a Windows console stdout/stderr default to cp1252, so print() raises
# UnicodeEncodeError on the first one and the tool emits nothing. Force UTF-8 on both.
for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        try:
            _stream.reconfigure(encoding="utf-8", errors="replace")
        except (ValueError, OSError):
            pass  # a wrapped or redirected stream that cannot be reconfigured

# Fire _watch.py at most once per tick to avoid spawning a subprocess on every
# statusLine render (~4-6/turn).
#
# The interval is adaptive, because a flat 30s was the real ceiling on the whole
# autopilot. Claude Code adopts a swapped credential on its very next API request
# — milliseconds — but that is moot if the threshold is only EVALUATED every 30
# seconds: with parallel subagents burning fast, the cap gets crossed inside that
# blind window and the rotation arrives after the wall it existed to avoid.
#
# So: poll lazily while there is headroom, tighten as the account approaches its
# cap. The cost of the fast lane is one short-lived subprocess a few seconds
# apart, and only in the minutes that actually matter.
WATCH_TICK_SECS = 30        # headroom — stay cheap
WATCH_TICK_SECS_HOT = 3     # near the cap — every second counts
HOT_ZONE_PCT = 85           # above this, tick fast


def config_dir() -> str:
    """Claude Code's config root. The rule lives in _fs.config_dir(); honouring
    CLAUDE_CONFIG_DIR is what makes the isolated-config account capture possible."""
    sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
    from _fs import config_dir as _config_dir
    return _config_dir()


def current_gen():
    """The seat generation, read BEFORE the payload (see update). None when unreadable."""
    try:
        sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
        from _fs import seat_generation
        return seat_generation()
    except Exception:
        return None


def main():
    gen = current_gen()
    try:
        payload = sys.stdin.read()
    except Exception:
        return
    update(payload, gen)


def update(payload: str, gen=None) -> None:
    """Write the seat's rate-limit sample from one status-line payload, and kick the watcher.
    context-monitor.py calls this in its own process, so the status line is one program (#292).
    Callers pass the generation they read BEFORE reading the payload."""
    home = os.path.expanduser("~")
    cfg = config_dir()
    cache_path = os.path.join(cfg, "rate-limit-cache.json")
    sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
    from _fs import claude_json_path
    claude_json = claude_json_path()

    # The seat generation BEFORE the payload is read: if a swap lands while
    # this process holds a payload, the sample carries the older generation and
    # the watcher discards it, instead of it being published under the new
    # account's email with a fresh timestamp.
    sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
    from _fs import seat_generation, write_json_atomic
    if gen is None:
        gen = seat_generation()

    if not (payload or "").strip():
        return

    try:
        data = json.loads(payload)
    except Exception:
        return

    rate_limits = data.get("rate_limits") or {}
    if not rate_limits:
        return

    # A session launched with CLAUDE_CODE_OAUTH_TOKEN signs its requests with a
    # different account than the one .claude.json names (the "seat"), so the
    # rate limits in this payload are the TOKEN account's. They must not reach
    # rate-limit-cache.json: that file is the seat's telemetry, every session on
    # the machine overwrites it, and the watcher rotates the seat on whatever it
    # finds there -- a token tick landing between a seat tick at 99% and the
    # watcher's read would hide the seat's cap. So a token session records its
    # numbers straight into its own account's last-limits.json (which is how
    # the watcher later judges that account as a rotation target) and stops.
    # AIOS_ACCOUNT_EMAIL names that account; without it the numbers belong to
    # nobody we can name, and are dropped rather than guessed onto the seat.
    if os.environ.get("CLAUDE_CODE_OAUTH_TOKEN"):
        record_token_session(os.environ.get("AIOS_ACCOUNT_EMAIL", "").strip(), rate_limits)
        return

    email = ""
    try:
        with open(claude_json, encoding="utf-8") as f:
            oauth = json.load(f).get("oauthAccount", {})
        email = oauth.get("emailAddress", "")
        # The account's key, as the watcher names it: email#organizationUuid when two
        # listed accounts share the email (#322). The plain email if the list cannot say.
        try:
            from _accounts import seat_key
            email = seat_key(oauth)
        except Exception:
            pass
    except Exception:
        pass

    out = {
        "email": email,
        "seat_gen": gen,
        "captured_at": int(time.time()),
        "five_hour_pct": rate_limits.get("five_hour", {}).get("used_percentage", 0),
        "five_hour_resets_at": rate_limits.get("five_hour", {}).get("resets_at"),
        "seven_day_pct": rate_limits.get("seven_day", {}).get("used_percentage", 0),
        "seven_day_resets_at": rate_limits.get("seven_day", {}).get("resets_at"),
    }

    try:
        write_json_atomic(cache_path, out)
    except Exception as e:
        sys.stderr.write(f"claude-identity cache: write failed: {e}\n")
        return

    # The same numbers again, filed under the session that reported them. The file
    # above holds ONE reading for every session on the machine; after a rotation it
    # alternates between sessions, some repeating numbers from before the rotation,
    # and nothing in it says which session wrote it or how old its numbers are.
    # Never allowed to cost a turn.
    try:
        record_session_reading(data, gen, out)
    except Exception as e:
        sys.stderr.write(f"claude-identity cache: session reading skipped: {e}\n")

    # Fire-and-forget watch invocation (rate-limited so we don't spawn on
    # every statusLine render). Any failure here is non-fatal — the launchd
    # safety-net will still catch threshold crossings within 30 min.
    try:
        kick_watcher(
            home, max(out["five_hour_pct"] or 0, out["seven_day_pct"] or 0)
        )
    except Exception as e:
        sys.stderr.write(f"claude-identity cache: watch kick skipped: {e}\n")


# ── one reading per session ─────────────────────────────────────────────────
# rate-limit-cache.json is the seat's single, shared reading and stays exactly as
# it was (the watcher rotates on it). Beside it, each session keeps its own last
# reading, so that after a rotation the watcher can tell, session by session,
# which account last answered it. One file per session, not one shared file: dozens of
# sessions rewriting a single JSON several times a turn would lose readings to
# each other. The weekly reset time is what identifies the account a session is
# really drawing from (it differs per account); the percentages ride along.
#
# There is deliberately no account field. What .claude.json names at write time
# is the account the TOOL believes is active, not the one this session's token
# belongs to -- the two differ exactly in the case these files exist to catch.
SESSION_READINGS_DIR = "rate-limit-sessions"
SESSION_PRUNE_MARK = ".pruned"
SESSION_PRUNE_EVERY_SECS = 3600
SESSION_READING_MAX_AGE_SECS = 7 * 86400


def _safe_session_id(sid) -> str:
    """The session id as a file name, or "" when it cannot be one."""
    if not isinstance(sid, str):
        return ""
    sid = sid.strip()
    if not sid or len(sid) > 128 or not all(c.isalnum() or c in "-_" for c in sid):
        return ""
    return sid


def _registry_entry(cfg: str, sid: str) -> dict:
    """The session registry's row for this session id ({} when there is none)."""
    d = os.path.join(cfg, "sessions")
    try:
        names = os.listdir(d)
    except OSError:
        return {}
    for fn in names:
        if not fn.endswith(".json"):
            continue
        try:
            with open(os.path.join(d, fn), encoding="utf-8") as f:
                row = json.load(f)
        except Exception:
            continue
        if isinstance(row, dict) and row.get("sessionId") == sid:
            return row
    return {}


# The status line refreshes on its own (typing, a timer) and every refresh repeats the
# rate limits of the session's LAST API response, however old. So when the reading was
# written says nothing about which account answered: a session idle since before a
# rotation re-reports the old account's numbers forever. What dates the numbers is the
# last response itself -- the newest assistant entry in the session's transcript.
TRANSCRIPT_TAIL_BYTES = 256 * 1024


def _iso_epoch(ts):
    """ISO-8601 UTC ('2026-01-02T03:04:05.678Z') to epoch seconds, or None."""
    if not isinstance(ts, str) or len(ts) < 19:
        return None
    import calendar
    try:
        base = time.strptime(ts[:19], "%Y-%m-%dT%H:%M:%S")
    except ValueError:
        return None
    if not ts.endswith("Z") and "+" not in ts[19:]:
        return None  # only UTC is written there; anything else is not guessed at
    return calendar.timegm(base)


def last_response_at(path, prev: dict = None):
    """When the session last got an API response: the timestamp of the newest
    `assistant` entry in its transcript, read from the file's tail only. Reuses
    the previous reading's value while the transcript is unchanged, so most renders
    cost one stat. None when there is no transcript or no response in its tail."""
    prev = prev or {}
    if not isinstance(path, str) or not path:
        return None, None
    try:
        st = os.stat(path)
    except OSError:
        return None, None
    stamp = f"{st.st_size}:{st.st_mtime_ns}"
    if prev.get("transcript_stamp") == stamp:
        return prev.get("last_response_at"), stamp
    # Backwards in growing steps: the newest response is almost always in the last
    # few kilobytes, and this runs on every render while a turn writes the file.
    step = 16 * 1024
    while True:
        want = min(step, st.st_size, TRANSCRIPT_TAIL_BYTES)
        try:
            with open(path, "rb") as f:
                f.seek(st.st_size - want)
                tail = f.read(want)
        except OSError:
            return None, None
        lines = tail.split(b"\n")
        if want < st.st_size:
            lines = lines[1:]  # the first line of a partial tail is cut
        for raw in reversed(lines):
            # Transcripts are compact JSON; only an assistant row is worth parsing.
            if b'"type":"assistant"' not in raw:
                continue
            try:
                row = json.loads(raw)
            except Exception:
                continue
            if not isinstance(row, dict) or row.get("type") != "assistant":
                continue
            msg = row.get("message") if isinstance(row.get("message"), dict) else {}
            if msg.get("model") == "<synthetic>" or row.get("isApiErrorMessage"):
                continue  # written by the client, not answered by the API
            at = _iso_epoch(row.get("timestamp"))
            if at is not None:
                return at, stamp
        if want >= st.st_size or want >= TRANSCRIPT_TAIL_BYTES:
            return None, stamp
        step *= 4


def record_session_reading(data: dict, gen, out: dict) -> None:
    """Write this session's last reading to rate-limit-sessions/<session_id>.json.
    No session id in the payload: nothing is written (a reading nobody can name is
    no help in telling sessions apart)."""
    sid = _safe_session_id(data.get("session_id"))
    if not sid:
        return
    cfg = config_dir()
    reg = _registry_entry(cfg, sid)
    name = data.get("session_name") or reg.get("name") or ""
    try:
        pid = int(reg.get("pid") or 0) or None
    except (TypeError, ValueError):
        pid = None
    sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
    from _fs import write_json_atomic
    readings = os.path.join(cfg, SESSION_READINGS_DIR)
    dst = os.path.join(readings, sid + ".json")
    try:
        with open(dst, encoding="utf-8") as f:
            prev = json.load(f)
        prev = prev if isinstance(prev, dict) else {}
    except Exception:
        prev = {}
    responded, stamp = last_response_at(data.get("transcript_path"), prev)
    write_json_atomic(dst, {
        "session_id": sid,
        "name": name if isinstance(name, str) else "",
        "pid": pid,
        "seat_gen": gen,
        "captured_at": out["captured_at"],
        # When the API last answered this session: what dates the numbers below.
        "last_response_at": responded,
        "transcript_stamp": stamp,
        "five_hour_pct": out["five_hour_pct"],
        "five_hour_resets_at": out["five_hour_resets_at"],
        "seven_day_pct": out["seven_day_pct"],
        "seven_day_resets_at": out["seven_day_resets_at"],
    })
    prune_session_readings(readings)


def prune_session_readings(readings: str, now=None, force: bool = False) -> None:
    """Drop readings of sessions that are gone, at most once an hour. A reading whose
    pid is known and no longer alive goes; one with NO pid (the registry had no row
    for it) proves nothing about liveness and goes only once it is older than a week."""
    now = time.time() if now is None else now
    mark = os.path.join(readings, SESSION_PRUNE_MARK)
    if not force:
        try:
            if now - os.path.getmtime(mark) < SESSION_PRUNE_EVERY_SECS:
                return
        except OSError:
            pass
    try:
        with open(mark, "w", encoding="utf-8") as f:
            f.write(str(int(now)))
    except OSError:
        return
    sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
    from _fs import pid_alive
    for fn in os.listdir(readings):
        if not fn.endswith(".json"):
            continue
        p = os.path.join(readings, fn)
        try:
            with open(p, encoding="utf-8") as f:
                r = json.load(f)
            pid = int(r.get("pid") or 0)
            at = float(r.get("captured_at") or 0)
        except Exception:
            pid, at = 0, 0.0
        gone = (pid > 0 and not pid_alive(pid)) or now - at > SESSION_READING_MAX_AGE_SECS
        if gone:
            try:
                os.remove(p)
            except OSError:
                pass


def load_watch():
    """The watcher module, loaded from beside this file. Its writers are the
    single implementation for every file both scripts publish."""
    import importlib.util
    here = os.path.dirname(os.path.realpath(__file__))
    spec = importlib.util.spec_from_file_location("aios_watch", os.path.join(here, "_watch.py"))
    watch = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(watch)
    return watch


def record_token_session(email: str, rate_limits: dict) -> None:
    """Persist a token session's limits under its own account, through the
    watcher's record_state so both writers share one format. No email: nothing
    is written -- an unattributed sample is worse than a missing one."""
    if not email:
        return
    load_watch().record_state(email, {
        "five_hour_pct": rate_limits.get("five_hour", {}).get("used_percentage", 0),
        "five_hour_resets_at": rate_limits.get("five_hour", {}).get("resets_at"),
        "seven_day_pct": rate_limits.get("seven_day", {}).get("used_percentage", 0),
        "seven_day_resets_at": rate_limits.get("seven_day", {}).get("resets_at"),
    })


def tick_interval(worst_pct: float) -> int:
    """Seconds to wait between watcher kicks, given the worst of the two usage
    percentages. Fast only inside the hot zone — see the note on WATCH_TICK_SECS."""
    try:
        pct = float(worst_pct or 0)
    except (TypeError, ValueError):
        pct = 0.0
    return WATCH_TICK_SECS_HOT if pct >= HOT_ZONE_PCT else WATCH_TICK_SECS


def kick_watcher(home: str, worst_pct: float = 0) -> None:
    """Spawn _watch.py in the background if enough time has elapsed since the
    last kick. Touches a tick marker so subsequent statusLine renders don't pile
    up subprocesses. The interval tightens as usage approaches the cap."""
    tick_path = os.path.join(config_dir(), "watch-tick")
    interval = tick_interval(worst_pct)
    # While a rotation awaits confirmation, a low reading has to reach the gate too. Without
    # this it waits out the slow interval, and a high render refreshes the marker first, so
    # the watcher only ever sees the highs.
    if os.path.exists(os.path.join(config_dir(), "quota-watch.armed.json")):
        interval = WATCH_TICK_SECS_HOT
    now = time.time()
    if os.path.exists(tick_path):
        try:
            if now - os.path.getmtime(tick_path) < interval:
                return
        except OSError:
            pass

    self_dir = os.path.dirname(os.path.realpath(__file__))
    watcher = os.path.join(self_dir, "_watch.py")
    self_sh = os.path.join(self_dir, "claude-identity.sh")
    if not os.path.exists(watcher) or not os.path.exists(self_sh):
        return

    try:
        # Touch tick marker BEFORE spawn so concurrent statusLine renders
        # see the fresh timestamp and skip.
        with open(tick_path, "w", encoding="utf-8") as f:
            f.write(str(int(now)))
    except OSError:
        pass

    subprocess.Popen(
        [sys.executable, watcher, self_sh],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


if __name__ == "__main__":
    main()
