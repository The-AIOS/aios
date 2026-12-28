#!/usr/bin/env python3
"""
_watch.py — quota-watch decision engine.

Reads the rate-limit cache that _cache.py maintains, applies swap rules
against configurable thresholds, and invokes claude-identity.sh `switch`
if warranted. Called by the `watch` subcommand (launchd entrypoint).

Design (2026-04-23): topology-independent rotate-only. Works for any
number of accounts (1, 2, N) and any number of machines (1, 2, N). When
the current account hits its rate-limit threshold, rotate to the next
account in the list. Round-robin alternation. No "primary" / "come-home"
semantics — those assumed a specific user topology (≥2 accounts + a
preferred "home" account) that doesn't generalize across teammates.

Thresholds and automatic rotation on/off: the stored setting in
CONFIG_DIR/quota-rotation.json (`claude-identity.sh rotation [--set]`), overridden
per window by the environment:
  CLAUDE_QUOTA_5H          rotate when 5h pct >= this (default 98)
  CLAUDE_QUOTA_7D          rotate when 7d pct >= this (default 98)

Staleness: if cache is older than 30 min (no active Claude session),
we skip — nothing to react to, usage is frozen.

Cross-machine coordination (future work): when two machines share an
account pool, they can both rotate to the same account and compete for
its caps. Not solved here. Escape hatch: `claude-identity.sh switch <email>`
to force a specific account on a specific machine.
"""
import json
import math
import os
import re
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import _accounts  # noqa: E402
from _fs import (blob_token_state, claude_json_path, config_dir, pid_alive as _pid_alive,  # noqa: E402
                 seat_generation, swap_marker_path, write_json_atomic)

# Text read from files (vault headings, request payloads, names) carries "→", "—" and
# accents. On a Windows console stdout/stderr default to cp1252, so print() raises
# UnicodeEncodeError on the first one and the tool emits nothing. Force UTF-8 on both.
for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        try:
            _stream.reconfigure(encoding="utf-8", errors="replace")
        except (ValueError, OSError):
            pass  # a wrapped or redirected stream that cannot be reconfigured


# Claude Code relocates its whole config tree when CLAUDE_CONFIG_DIR is set, and
# the documented safe way to add a second account depends on that: log the new
# account into an ISOLATED config dir and capture from there, so the live
# credentials are never touched and no logout fires. Hard-coding ~/.claude here
# would make the watcher read one account's state while the operator works in
# another — silently, since every path would still resolve.
CONFIG_DIR = config_dir()   # the rule lives in _fs.py, shared with the status line
CACHE = os.path.join(CONFIG_DIR, "rate-limit-cache.json")
LOG = os.path.join(CONFIG_DIR, "quota-watch.log")
SWAP_LOG = os.path.join(CONFIG_DIR, "swap-log.jsonl")
IDENTITIES = os.path.join(CONFIG_DIR, "identities")
STALE_AFTER_SECS = 1800  # 30 min
COOLDOWN_SECS = 900  # 15 min — prevent thrashing after a swap
SEAT_BUSY = 75  # claude-identity.sh: another switch holds the seat lock, or the seat moved

# ── rotation thresholds ─────────────────────────────────────────────────────
# This module is the SINGLE owner of the default. claude-identity.sh used to
# carry its own `THRESHOLD_5H="${CLAUDE_QUOTA_5H:-98}"`, which nothing read and
# nothing exported — and the hot path (statusLine -> _cache.py -> _watch.py)
# never touches the shell at all, so an operator editing that line changed
# nothing and got no error. Two declarations of one value is one too many; the
# one the consumer reads is the only one that exists now.
DEFAULT_THRESHOLD_PCT = 98
# The surfaces (App, Glass) offer a one-click account swap this many points BEFORE the rotation
# threshold, in each window: a heads-up while the operator can still choose, not a second rotator.
# They read the result from `availability()` (`swap_offer_at`) and hold no number of their own, so
# the threshold and the margin each live here once.
SWAP_OFFER_MARGIN_PCT = 3


def _threshold(name: str) -> tuple:
    """(value, source) for one threshold. `source` says where the value that is
    ACTUALLY in force came from — a rejected override reports the default, not
    'environment'. Mislabelling that is the same failure this fix exists for."""
    raw = os.environ.get(name)
    if raw is None or raw.strip() == "":
        return DEFAULT_THRESHOLD_PCT, "built-in default"
    try:
        v = int(raw)
    except ValueError:
        log(f"{name}={raw!r} is not an integer — using {DEFAULT_THRESHOLD_PCT}")
        return DEFAULT_THRESHOLD_PCT, f"built-in default ({name} rejected: not an integer)"
    if not 1 <= v <= 100:
        # A 0 would rotate on every tick; a 150 would never rotate. Both are
        # almost certainly typos, and both fail silently if we honour them.
        log(f"{name}={v} out of range 1-100 — using {DEFAULT_THRESHOLD_PCT}")
        return DEFAULT_THRESHOLD_PCT, f"built-in default ({name}={v} out of range 1-100)"
    return v, "environment"


# ── the stored rotation setting (#430) ───────────────────────────────────────
# The operator's own numbers and the on/off switch, in one file the App and Glass edit through
# `claude-identity.sh rotation --set` (this module is the only writer and the only reader). A FILE,
# for the reason the pause is one: the statusLine, launchd, systemd and the Windows Scheduled Task
# each run with their own environment, and a file under CONFIG_DIR is what all four see.
#
# Precedence, per field: a valid CLAUDE_QUOTA_5H / CLAUDE_QUOTA_7D, then the file, then the default.
# The environment keeps its old range (1-100) and keeps winning, so a machine that set it behaves as
# before whatever the file says. The file's range is narrower on purpose:
#   - at most 98: at 100 the session is already throttled, and the swap comes too late;
#   - at least 50: below that a busy day burns through every account before lunch. A floor, not a
#     recommendation; the environment still reaches lower for whoever really means it.
# A bad value (not a whole number, infinite, out of range, a broken file) is IGNORED field by field
# and reported, never honoured: honouring it is how a typo turns rotation off for good.
ROTATION_FILE = os.path.join(CONFIG_DIR, "quota-rotation.json")
ROTATION_MIN_PCT = 50
ROTATION_MAX_PCT = 98
_ROTATION_FIELDS = (("five_hour", "CLAUDE_QUOTA_5H"), ("seven_day", "CLAUDE_QUOTA_7D"))


def _read_rotation_file() -> tuple:
    """(fields, problems). No file is no problem: ({}, [])."""
    try:
        with open(ROTATION_FILE, encoding="utf-8") as f:
            raw = f.read()
    except FileNotFoundError:
        return {}, []
    except Exception as e:
        return {}, [f"{os.path.basename(ROTATION_FILE)} unreadable ({type(e).__name__})"]
    try:
        # json.loads reads the bare words Infinity and NaN as floats; _valid_file_pct refuses them field by field.
        # Exception, not ValueError: a deeply nested file raises RecursionError, and nothing here may crash a tick.
        data = json.loads(raw)
    except Exception:
        return {}, [f"{os.path.basename(ROTATION_FILE)} is not valid JSON"]
    if not isinstance(data, dict):
        return {}, [f"{os.path.basename(ROTATION_FILE)} is not a JSON object"]
    return data, []


def _valid_file_pct(raw) -> bool:
    # bool is an int in Python: `true` must not read as 1 %.
    if isinstance(raw, bool) or not isinstance(raw, (int, float)):
        return False
    if isinstance(raw, float) and (not math.isfinite(raw) or raw != int(raw)):
        return False
    return ROTATION_MIN_PCT <= int(raw) <= ROTATION_MAX_PCT


def rotation_setting() -> dict:
    """The rotation setting in force, and where each value comes from ("default", "file",
    "environment"). `ignored` lists the stored values refused, `environment_ignored` the refused
    overrides, in plain words."""
    data, ignored = _read_rotation_file()
    env_ignored = []
    out = {}
    for key, env in _ROTATION_FIELDS:
        # The stored value is judged even when the environment wins, so a bad one is said now and not
        # discovered the day the variable is removed.
        stored = None
        if key in data:
            if _valid_file_pct(data[key]):
                stored = int(data[key])
            else:
                ignored.append(f"{key}={json.dumps(data[key])} in {os.path.basename(ROTATION_FILE)} is not a whole number "
                               f"from {ROTATION_MIN_PCT} to {ROTATION_MAX_PCT}")
        v, src = _threshold(env)
        if src == "environment":
            out[key] = {"value": v, "source": "environment"}
        else:
            if src != "built-in default":  # set and rejected: say so, then fall back to the file
                env_ignored.append(src.split("(", 1)[-1].rstrip(")"))
            out[key] = {"value": stored, "source": "file"} if stored is not None else {"value": DEFAULT_THRESHOLD_PCT, "source": "default"}
    # Only a literal JSON false turns rotation off. "false", 0 or null is a typo, and a typo must never
    # leave the autopilot off: it is reported and rotation stays on.
    enabled, esrc = True, "default"
    if "enabled" in data:
        if isinstance(data["enabled"], bool):
            enabled, esrc = data["enabled"], "file"
        else:
            ignored.append(f"enabled={json.dumps(data['enabled'])} in {os.path.basename(ROTATION_FILE)} is not true or false")
    out["enabled"] = {"value": enabled, "source": esrc}
    out["min"], out["max"] = ROTATION_MIN_PCT, ROTATION_MAX_PCT
    # Two lists, because only one can be fixed from a settings screen: `ignored` is what the stored file holds and
    # `rotation --set` replaces; `environment_ignored` is a rejected CLAUDE_QUOTA_* override, which only its owner can fix.
    out["ignored"] = ignored
    out["environment_ignored"] = env_ignored
    return out


def thresholds() -> tuple:
    """(5h, 7d) rotation thresholds actually in force."""
    s = rotation_setting()
    return s["five_hour"]["value"], s["seven_day"]["value"]


def rotation_set(args: list) -> int:
    """`claude-identity.sh rotation --set 5h=N 7d=N on|off`: the one writer of ROTATION_FILE.
    Validates everything before writing anything, keeps the fields it was not asked to change
    (valid ones only), and publishes the file atomically. Prints the setting now in force."""
    want = {}
    for a in args:
        k, _, v = a.partition("=")
        k = k.strip().lower()
        if a.strip().lower() in ("on", "off"):
            if "enabled" in want:
                sys.stderr.write("rotation --set: on/off given twice. Nothing written.\n")
                return 2
            want["enabled"] = a.strip().lower() == "on"
            continue
        key = {"5h": "five_hour", "7d": "seven_day"}.get(k)
        if not key or not re.fullmatch(r"\d{1,3}", v.strip()) or not ROTATION_MIN_PCT <= int(v) <= ROTATION_MAX_PCT:
            sys.stderr.write(f"rotation --set: {a!r} is not 5h=N, 7d=N (N from {ROTATION_MIN_PCT} to {ROTATION_MAX_PCT}), on or off. Nothing written.\n")
            return 2
        if key in want:
            sys.stderr.write(f"rotation --set: {k} given twice. Nothing written.\n")
            return 2
        want[key] = int(v)
    if not want:
        sys.stderr.write("rotation --set: nothing to set. Use 5h=N, 7d=N, on or off.\n")
        return 2
    data, _ = _read_rotation_file()
    # Keys this version does not know are kept as they are, so a newer field is not wiped by an older writer.
    known = {k for k, _e in _ROTATION_FIELDS} | {"enabled"}
    keep = {k: v for k, v in data.items() if k not in known}
    for key, _env in _ROTATION_FIELDS:
        if key in data and _valid_file_pct(data[key]):
            keep[key] = int(data[key])
    if isinstance(data.get("enabled"), bool):
        keep["enabled"] = data["enabled"]
    keep.update(want)
    try:
        write_json_atomic(ROTATION_FILE, keep)
    except OSError as e:
        sys.stderr.write(f"rotation --set: could not write {ROTATION_FILE}: {e}\n")
        return 1
    s = rotation_setting()
    for key, env in _ROTATION_FIELDS:
        if key in want and s[key]["source"] == "environment":
            sys.stderr.write(f"note: {env} is set in this environment and wins over the stored {want[key]}.\n")
    print(json.dumps(s))
    return 0


def swap_offer_at(t5: int, t7: int) -> tuple:
    """(5h, 7d) usage at which a surface offers the swap button: each threshold minus the margin, never below 1."""
    return max(1, t5 - SWAP_OFFER_MARGIN_PCT), max(1, t7 - SWAP_OFFER_MARGIN_PCT)


def _swap_log_tail(limit: int = 40) -> list:
    """Most recent swap-log rows, newest first. Bounded read; malformed lines
    are skipped rather than aborting the scan."""
    if not os.path.exists(SWAP_LOG):
        return []
    rows = []
    try:
        with open(SWAP_LOG, "rb") as f:
            f.seek(0, os.SEEK_END)
            size = f.tell()
            if size == 0:
                return []
            block = min(65536, size)
            f.seek(-block, os.SEEK_END)
            lines = f.read().splitlines()
        # A partial first line is likely when we seek into the middle of the
        # file; json.loads rejects it and the skip below handles it.
        for raw in reversed(lines[-limit:]):
            try:
                rows.append(json.loads(raw.decode()))
            except Exception:
                continue
    except Exception:
        return []
    return rows


def last_actual_swap() -> dict:
    """The most recent row where the account genuinely changed.

    `declined` rows are NOT swaps. They must be skipped here: a decline means we
    looked and stayed put, so nothing about the session changed and there is
    nothing to debounce. Counting one would arm the cooldown at the exact moment
    the watcher most needs to keep looking — the other account's window may roll
    over seconds later, and we would not notice for another COOLDOWN_SECS."""
    for r in _swap_log_tail():
        if r.get("action") == "rotate" and r.get("rc") == 0:
            return r
    return {}


def recently_swapped() -> tuple[bool, int]:
    """Returns (True, seconds_since_last) if a swap happened within COOLDOWN_SECS.
    Thrashing guard: after a swap the running session keeps the old token in
    memory; its next turns report the OLD account's rate_limits against the NEW
    oauthAccount email in ~/.claude.json — without this cooldown we'd swap
    back immediately and ping-pong forever."""
    last = last_actual_swap()
    if not last:
        return False, 0
    elapsed = int(time.time() - (last.get("ts") or 0))
    return elapsed < COOLDOWN_SECS, elapsed


# The last line logged and whether the run crashed: the health file records them.
LAST_LOG = ""
CRASHED = False


def log(msg: str) -> None:
    global LAST_LOG
    LAST_LOG = msg
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    with open(LOG, "a", encoding="utf-8") as f:
        f.write(f"[{time.strftime('%Y-%m-%dT%H:%M:%S')}] {msg}\n")


def append_swap_log(row: dict) -> None:
    os.makedirs(os.path.dirname(SWAP_LOG), exist_ok=True)
    with open(SWAP_LOG, "a", encoding="utf-8") as f:
        f.write(json.dumps(row) + "\n")


def notify(msg: str) -> None:
    """Best-effort desktop notification. Never raises, never blocks the tick.

    Platform-detected rather than macOS-only: `osascript` simply does not exist
    off macOS, and the except below swallows that — so on Linux every
    notification this module sends was silently dropped, including the two that
    matter most (no account has capacity; a rotation was not adopted). A missing
    notifier is still a no-op, but now it is the RIGHT notifier that is missing.

    AIOS_QUOTA_NOTIFY=0 silences it (the swap log is still written). The test
    suite drives real watcher ticks with fixture accounts, and without this every
    local run put a genuine "swapped from a@example.com" banner on the
    maintainer's desktop — indistinguishable from a real swap. Default: on."""
    if os.environ.get("AIOS_QUOTA_NOTIFY", "1") == "0":
        return
    if sys.platform == "darwin":
        # The text is an argument to the script, never part of it: a session name with a
        # quote or a backslash in it is shown as written and cannot change the script.
        cmd = ["osascript", "-e", "on run argv",
               "-e", 'display notification (item 1 of argv) with title "Claude quota watch"',
               "-e", "end run", "--", msg]
    else:
        # libnotify is near-universal on desktop Linux; absent on headless
        # boxes, where the log is the channel that matters anyway.
        cmd = ["notify-send", "Claude quota watch", msg]
    try:
        subprocess.run(cmd, check=False, timeout=5)
    except Exception:
        pass


def _read_active_email() -> str:
    """Read the post-swap active Anthropic account email from .claude.json.
    Used to fill the swap-notification marker's `to` field — the cache still
    has the OLD email at this point (it was the trigger). Empty string on any
    error so the marker write doesn't crash the watch tick. It is the account's
    key: email#organizationUuid when two listed accounts share the email (#322)."""
    # The same beside-or-inside rule as every other component (_fs.claude_json_path).
    try:
        with open(claude_json_path(), encoding="utf-8") as f:
            return _accounts.seat_key(json.load(f).get("oauthAccount", {}))
    except Exception:
        return ""


# ── did the live sessions actually adopt the swap? ──────────────────────────
# The one hole this design cannot close by itself. Rotating the credential is
# our code; a RUNNING session picking it up is Claude Code's internal behaviour,
# not a contract we control, and it is not the same on every platform or for
# every session (see README, lesson 4). When a session does not pick it up the
# failure is MUTE: the swap succeeds, the log says "rotated", and that session
# keeps burning the capped account until it hits the wall the autopilot exists
# to avoid.
#
# Two ways to judge it, best first:
#
# - PER SESSION (rate-limit-sessions/, written by _cache.py). Each session's
#   last reading carries the weekly reset time of the account it is really
#   drawing from, and that time differs per account. A reading taken after the
#   swap whose weekly reset is still the old account's names a session that did
#   not adopt. "After the swap" means the API ANSWERED the session after it
#   (last_response_at, from its transcript), not that the reading was written
#   after it: the status line repeats the last response's numbers on every
#   refresh. A session with no response since the swap is "no data", never
#   "lagging": it simply has not made a request yet.
# - THE SHARED READING (rate-limit-cache.json), when no session has a reading of
#   its own. We only rotate to an account with real capacity (pick_target), so
#   the reported percentage MUST fall; still high minutes later means some
#   session never adopted. It cannot say which.
#
# When the weekly reset cannot tell the accounts apart (unknown for the old
# account, or the new one shares it), each session falls back to the percentage
# test, and the warning says so.
ADOPTION_GRACE_SECS = 120   # let the session make its next request
ADOPTION_WINDOW_SECS = 900  # past this, stop looking
ADOPTION_DROP_PTS = 3       # minimum fall that counts as adoption
RESET_MATCH_SECS = 300      # two weekly resets this close are the same account's
ALERT_FILE = os.path.join(CONFIG_DIR, "rotation-alert.json")
SESSION_READINGS = os.path.join(CONFIG_DIR, "rate-limit-sessions")


def session_readings() -> list:
    """Each session's last reading. A reading whose pid is known and dead is left
    out (that session is gone); one with no pid is kept, since a missing registry
    row says nothing about whether the session is alive."""
    out = []
    try:
        names = os.listdir(SESSION_READINGS)
    except OSError:
        return out
    for fn in sorted(names):
        if not fn.endswith(".json") or fn.startswith("."):
            continue
        try:
            with open(os.path.join(SESSION_READINGS, fn), encoding="utf-8") as f:
                r = json.load(f)
        except Exception:
            continue
        if not isinstance(r, dict):
            continue
        try:
            pid = int(r.get("pid") or 0)
        except (TypeError, ValueError):
            pid = 0
        if pid > 0 and not _pid_alive(pid):
            continue
        out.append(r)
    return out


def _weekly_reset_before(email: str, swap_ts: int):
    """The account's weekly reset as recorded BEFORE the swap, or None. A state
    written after it may carry a lagging session's numbers under the new seat."""
    if not email:
        return None
    s = _read_state(email)
    if not s or not s.get("recorded_at") or s["recorded_at"] > swap_ts:
        return None
    return s.get("seven_day_resets_at")


def _same_reset(a, b) -> bool:
    return a is not None and b is not None and abs(a - b) <= RESET_MATCH_SECS


def answered_after(r: dict, swap_ts: float) -> bool:
    """Did the API answer this session AFTER the swap? Only then do its numbers say
    which account it is on. When the reading was written does not count: the status
    line repeats the last response's numbers on every refresh, so a session idle
    since before the swap re-reports the old account indefinitely. A reading without
    `last_response_at` (no transcript, or written by an older version) is never
    "after": it is no data, not a lagging session."""
    at = _num(r.get("last_response_at"))
    return at is not None and at > swap_ts


def _session_label(r: dict) -> str:
    # Quotes and backslashes dropped: the label ends up inside the notifier's string.
    name = "".join(c for c in str(r.get("name") or "") if c not in '"\\').strip()
    return name or f"session {str(r.get('session_id') or '?')[:8]}"


def judge_sessions(last: dict, readings: list, key: str) -> dict:
    """Split the sessions by what their readings say about the swap in `last`.
    Returns {"lagging": [...], "adopted": [...], "no_data": [...], "undetermined": [...],
    "judged_by": str}. A manual swap has no trigger percentage to compare against, so
    where the weekly reset cannot decide, its sessions are "undetermined"."""
    swap_ts = int(last.get("ts") or 0)
    old_reset = _num(last.get("seven_day_resets_at"))
    if old_reset is None:
        old_reset = _weekly_reset_before(last.get("from") or "", swap_ts)
    new_reset = _weekly_reset_before(_read_active_email(), swap_ts)
    if old_reset is None:
        judged_by = "percentage (the previous account's weekly reset is unknown)"
    elif _same_reset(old_reset, new_reset):
        judged_by = "percentage (both accounts share the same weekly reset)"
    else:
        judged_by = "weekly reset"
    before = last.get(key) or 0
    manual = (last.get("reason") or "") == "manual"
    out = {"lagging": [], "adopted": [], "no_data": [], "undetermined": [], "judged_by": judged_by}
    for r in readings:
        if not answered_after(r, swap_ts):
            out["no_data"].append(r)
            continue
        reset = _num(r.get("seven_day_resets_at"))
        if judged_by == "weekly reset" and reset is not None:
            on_old = _same_reset(reset, old_reset)
        elif manual:
            out["undetermined"].append(r)
            continue
        else:
            on_old = not ((_num(r.get(key)) or 0) < before - ADOPTION_DROP_PTS)
        out["lagging" if on_old else "adopted"].append(r)
    return out


def _clear_alert() -> None:
    if os.path.exists(ALERT_FILE):
        try:
            os.remove(ALERT_FILE)
        except OSError:
            pass


def check_adoption(cache: dict) -> None:
    """Warn if a completed rotation never reached the running sessions, naming them
    when each session's own reading can say which."""
    last = last_actual_swap()
    if not last:
        return
    now = time.time()
    elapsed = now - (last.get("ts") or 0)
    if elapsed < ADOPTION_GRACE_SECS or elapsed > ADOPTION_WINDOW_SECS:
        return
    # Compare the metric that TRIGGERED the rotation, not always the 5h window.
    # A swap fired by the 7d cap lands on an account whose 5h baseline has nothing
    # to do with the source's, so "5h did not fall" is not evidence of anything.
    # Measured: an account rotated away on 7d 98% with its own 5h at 7%, while the
    # target's 5h sat at 21-35% because the operator was using it — eleven
    # "adoption failed" alerts in six minutes while the 7d had gone 98% -> 17%.
    reason = last.get("reason") or ""
    # A manual swap carries no trigger metric, so there is no "did it fall?"
    # question to ask of it. Only the weekly reset can judge one (below).
    manual = reason == "manual"
    if reason.startswith("7d"):
        key, label = "seven_day_pct", "7d"
    else:
        key, label = "five_hour_pct", "5h"
    before = last.get(key) or 0
    current = cache.get(key) or 0
    swap_ts = int(last.get("ts") or 0)
    target = _read_active_email()

    readings = session_readings()
    if readings:
        j = judge_sessions(last, readings, key)
        if not j["lagging"]:
            # Nobody still reports the old account. Sessions with no reading since
            # the swap are not a failure: they have not made a request yet.
            _clear_alert()
            return
        names = [_session_label(r) for r in j["lagging"]]
        n_lag, n_none = len(names), len(j["no_data"])
        msg = (
            f"rotation to {target} happened {int(elapsed)}s ago; "
            f"{n_lag} session{'s' if n_lag != 1 else ''} answered by the API after it "
            f"still report{'' if n_lag != 1 else 's'} the previous account: {', '.join(names)}. "
            f"{n_none} other session{'s' if n_none != 1 else ''} "
            f"{'have' if n_none != 1 else 'has'} had no API response since the rotation (no data). "
            f"Judged by {j['judged_by']}."
        )
        extra = {"stale_sessions": names, "no_data": n_none,
                 "adopted": len(j["adopted"]), "judged_by": j["judged_by"]}
    else:
        # No per-session readings: the shared one is all there is. It must be
        # NEWER than the swap, or we are reading the old photo and would report a
        # failure that has not had a chance to happen yet.
        if manual or (cache.get("captured_at") or 0) <= swap_ts:
            return
        if current < before - ADOPTION_DROP_PTS:
            # It fell: adopted. Clear any previous alert so a recovered system does
            # not keep showing a stale warning.
            _clear_alert()
            return
        msg = (
            f"rotation to {target} happened {int(elapsed)}s ago but {label} usage in the "
            f"shared reading is still {round(current)}% (was {round(before)}% before the swap). "
            f"That reading does not say which session it came from or when its numbers were "
            f"answered, so it may be a session that has made no request since the rotation. "
            f"No session has a reading of its own yet (rate-limit-sessions/ is empty), so it "
            f"cannot be told which, or whether any session is really on the previous account."
        )
        extra = {}
    log(f"ADOPTION FAILED: {msg}")
    # Notify ONCE per rotation. This runs on every tick (30 s, 3 s in the hot
    # zone) and a failed adoption is a STATE, not an event: the log carries every
    # tick, the desktop gets one notification per swap. The alert file keyed by
    # the swap's ts is what remembers that the operator was already told.
    already_notified = False
    try:
        with open(ALERT_FILE, encoding="utf-8") as f:
            already_notified = json.load(f).get("swap_ts") == swap_ts
    except Exception:
        pass
    if not already_notified:
        notify(msg)
    try:
        write_json_atomic(ALERT_FILE, {
                "ts": int(now),
                "swap_ts": swap_ts,
                "kind": "adoption_failed",
                "metric": label,
                "message": msg,
                "pct_before": before,
                "pct_now": current,
                **extra,
            })
    except Exception as e:
        log(f"alert write failed: {type(e).__name__}: {e}")


# ── where to rotate ─────────────────────────────────────────────────────────
# Rotation used to be a bare `switch`, which advances one position in the
# account list and wraps. With exactly two accounts — the common case — that
# means exhausting B rotates straight back to A, whose 5h window has not rolled
# yet. The session lands on a dead account and then sits out the cooldown there,
# which is worse than not rotating at all.
#
# The data needed to avoid it is already in hand and was being thrown away:
# `rate_limits` carries `resets_at` per window. Persisting the ACTIVE account's
# limits on every tick is what lets the watcher reason about accounts it is not
# currently on — otherwise it is blind to every account but one, and blind is
# exactly what forces round-robin.


def parse_accounts() -> list:
    """Accounts in rotation, in order. Position is preference, not a cycle.

    Raises _accounts.AccountsError on a malformed list: main() reports that as a
    crash, which is what makes health go red. See _accounts.py."""
    return _accounts.rotation()


def state_path(email: str) -> str:
    return os.path.join(IDENTITIES, email, "last-limits.json")


# What `claude-identity.sh restore` refuses to run without. An identity dir by
# itself proves nothing: record_state() creates one for every account it has
# merely OBSERVED -- including accounts only ever used through a token session.
RESTORE_FILES = ("keychain.json", "oauthAccount.json", "userID.txt")


NOT_CAPTURED = "no alternative account is captured yet"


def restorable(email: str) -> bool:
    d = os.path.join(IDENTITIES, email)
    return all(os.path.isfile(os.path.join(d, f)) for f in RESTORE_FILES)


def snapshot_problem(email: str) -> str:
    """Why `switch` would refuse this saved identity, or "". Without this, one broken
    snapshot is chosen on every tick while a healthy account below it is never tried."""
    try:
        with open(os.path.join(IDENTITIES, email, "keychain.json"), encoding="utf-8") as f:
            state = blob_token_state(f.read())
    except (OSError, UnicodeDecodeError):
        return "snapshot unreadable"
    return "" if state == "ok" else f"snapshot unusable: {state}"


def record_state(email: str, cache: dict) -> None:
    """Persist the active account's limits so that, once we have rotated away
    from it, we can still reason about when its window frees up."""
    if not email:
        return
    try:
        write_json_atomic(state_path(email), {
            "email": email,
            "recorded_at": int(time.time()),
            "five_hour_pct": cache.get("five_hour_pct") or 0,
            "five_hour_resets_at": cache.get("five_hour_resets_at"),
            "seven_day_pct": cache.get("seven_day_pct") or 0,
            "seven_day_resets_at": cache.get("seven_day_resets_at"),
        })
        _accounts.record_weekly_renewal(email, cache.get("seven_day_resets_at"))
    except Exception as e:
        log(f"record_state({email}) failed: {type(e).__name__}: {e}")


def headroom(email: str, t5: int, t7: int) -> tuple:
    """(available, why) for an account we are not currently on.

    Available means: no evidence it is capped, or the window that capped it has
    already rolled over. Absence of evidence is treated as available on purpose
    — a never-seen account is the normal state right after setup, and refusing
    to rotate to it would make the feature useless on day one."""
    p = state_path(email)
    if not os.path.exists(p):
        return True, "no known state (assume fresh)"
    s = _read_state(email)
    if s is None:
        return True, "state unreadable (assume fresh)"
    cap = _capped_window(s, t5, t7)
    if cap:
        label, pct, reset = cap
        when = time.strftime("%H:%M", time.localtime(reset)) if reset else "unknown"
        return False, f"{label} at {round(pct)}% until {when}"
    return True, "under thresholds"


def _num(v):
    """A usable number, or None. These files can be edited by hand or carry an odd payload,
    and a bad value must not stop a tick or a listing."""
    if isinstance(v, bool) or not isinstance(v, (int, float)) or not math.isfinite(v) or abs(v) > 1e11:
        return None
    return v


def _read_state(email: str):
    """The account's last reading, with its weekly reset filled from the stored date
    when the reading carries none, so every reader judges from the same date."""
    try:
        with open(state_path(email), encoding="utf-8") as f:
            s = json.load(f)
    except Exception:
        return None
    if not isinstance(s, dict):
        return None
    for key in ("five_hour_pct", "five_hour_resets_at", "seven_day_pct", "seven_day_resets_at", "recorded_at"):
        s[key] = _num(s.get(key))
    if not s["seven_day_resets_at"]:
        # Only a date the reading was taken before can speak for it. One already past
        # when this was read says nothing about a high number taken after it.
        stored = _num((_accounts.stored_state().get(email) or {}).get("weekly_renews_at"))
        if stored and s["recorded_at"] and s["recorded_at"] <= stored:
            s["seven_day_resets_at"] = stored
    return s


def _capped_window(s: dict, t5: int, t7: int):
    """(label, pct, reset) of the window still holding this account, or None. A reading
    over the threshold says nothing once its window has rolled over."""
    now = time.time()
    for pct_key, reset_key, thr, label in (
        ("five_hour_pct", "five_hour_resets_at", t5, "5h"),
        ("seven_day_pct", "seven_day_resets_at", t7, "7d"),
    ):
        pct = s.get(pct_key) or 0
        reset = s.get(reset_key)
        if pct < thr or (reset and now > reset):
            continue
        return label, pct, reset
    return None


def _ago(ts: float) -> str:
    secs = max(0, time.time() - ts)
    if secs < 3600:
        return f"{int(secs // 60)}m ago"
    if secs < 172800:
        return f"{int(secs // 3600)}h ago"
    return f"{int(secs // 86400)}d ago"


WEEK_SECS = 7 * 86400


def _when(ts: float) -> str:
    return time.strftime("%a %d/%m %H:%M", time.localtime(ts))


def _next_renewal(anchor):
    """The next weekly reset at or after now. Weeks are fixed: a window that reset on a
    date resets on that date plus 7 days, whether or not the account was used."""
    if not anchor:
        return None
    now = time.time()
    return anchor if anchor > now else anchor + WEEK_SECS * (int((now - anchor) // WEEK_SECS) + 1)


def availability(current: str) -> list:
    """One row per account: whether it can take you now, and how to read its numbers.

    A number is only true inside its window. On the renewal date the weekly usage goes
    back to 0%, so 98% read before that date says nothing after it, and this reports
    0%. Then the order of the checks: an expired login ends at a login screen whatever
    the usage is, so it wins over a cap. Dates come from the stored state, then from
    the last reading, so an account unused for weeks is still read correctly."""
    setting = rotation_setting()
    t5, t7 = setting["five_hour"]["value"], setting["seven_day"]["value"]
    o5, o7 = swap_offer_at(t5, t7)
    # The pause is global, like the thresholds; repeated on every row because the answer is a list and the
    # surfaces' parser refuses any other shape. A pause still being written (an empty marker seconds old) is
    # not reported as one: it would only make a button flicker.
    paused = paused_until()
    paused = None if (not paused or PAUSE_WRITING) else int(paused)
    stored = _accounts.stored_state()
    now = time.time()
    rows = []
    for a in _accounts.load()["accounts"]:
        email = _accounts.account_key(a)   # the email, or email#org for two accounts with one email (#322)
        known = stored.get(email) or {}
        reading = _read_state(email) or {}
        if email == current:
            # Its saved copy can be weeks old, so only a date from the live credential counts.
            expires, source = (known.get("refresh_expires_at"), "live") if known.get("refresh_source") == "live" else (None, "")
        else:
            expires, source = _accounts.saved_refresh_expiry(email), "saved"
            if expires is None and known.get("refresh_source") == "saved":
                expires = known.get("refresh_expires_at")
        reset = reading.get("seven_day_resets_at")
        anchor = reset or _num(known.get("weekly_renews_at"))
        renews = _next_renewal(anchor)
        renewed = bool(reset) and reset <= now
        pct7 = 0 if renewed else (reading.get("seven_day_pct") or 0)
        five_reset = reading.get("five_hour_resets_at")
        pct5 = 0 if five_reset and five_reset <= now else (reading.get("five_hour_pct") or 0)
        usage = f"5h {round(pct5)}% · 7d {round(pct7)}%"
        if renewed:
            usage += f" (renewed {_when(anchor)})"
        elif reading.get("recorded_at"):
            usage += f", read {_ago(reading['recorded_at'])}"
        if renews:
            usage += f", renews {_when(renews)}"
        cap = _capped_window(reading, t5, t7)
        capped_until = None
        if email == current:
            state, detail = "active", usage
        elif not restorable(email):
            state, detail = "not-captured", "run claude-switch --capture while logged in to it"
        elif expires is not None and expires < now:
            state, detail = "expired", f"needs a new login first, see claude-switch --help; {usage}"
        elif cap:
            label, pct, capped_until = cap
            back = "back to 0%" if label == "7d" else "window rolls"
            state, detail = "capped", (f"{label} at {round(pct)}% until "
                                       f"{_when(capped_until) if capped_until else 'unknown'}, then {back}")
        elif not a.get("rotation", True):
            state, detail = "out-of-rotation", usage   # usable by hand; the watcher never picks it
        elif reading.get("recorded_at") or anchor:
            state, detail = "available", usage
        else:
            state, detail = "available", "no reading yet"
        rows.append({
            "email": email, "alias": a.get("alias", ""), "plan": a.get("plan", ""),
            "rotation": a.get("rotation", True), "reason": a.get("reason", ""),
            "state": state, "detail": detail, "capped_until": capped_until,
            "five_hour_pct": pct5, "seven_day_pct": pct7, "seven_day_pct_read": reading.get("seven_day_pct"),
            "weekly_renews_at": renews, "weekly_renewed_since_reading": renewed,
            "refresh_expires_at": expires, "refresh_expires_source": source,
            "reading_recorded_at": reading.get("recorded_at"),
            "rotate_at": {"five_hour": t5, "seven_day": t7},
            "swap_offer_at": {"five_hour": o5, "seven_day": o7},
            "rotation_paused_until": paused,
            # The stored setting, with where each value comes from, for the surfaces' settings screen.
            # Its presence is also how a surface knows this framework has `claude-identity.sh rotation`:
            # it offers the editor only then, and never sends an older framework a command it lacks.
            "rotation_setting": setting,
        })
    return rows


# --- Confirmation gate -------------------------------------------------------
# One reading over the threshold is not evidence. A session that was running when
# a swap happened can keep reporting the PREVIOUS account's rate_limits, and the
# cache files those numbers under the currently active email. Measured on a live
# install: 18 such excursions in a day across four accounts, between ~2% and ~97%,
# which cost two false rotations off accounts at 1-3% real usage.
#
# So a rotation needs the SAME account over a threshold on two different samples at
# least ARMED_MIN_GAP_SECS apart. Either window counts: a real cap on one window with an
# old session reporting the other is still an account over threshold, and requiring the
# same window would restart the wait on every render. Time is the samples' own
# (`captured_at`): a watcher tick that re-reads an unchanged cache is not a reading.
#
# A reading under the threshold cannot simply cancel it, because two sessions can
# report at once, and either one may be the stale one: a real cap with an old session
# reporting low would alternate forever and never rotate. So a spike is dropped once
# ARMED_QUIET_SECS pass with no other high, while highs that keep coming back sooner
# than that rotate after ARMED_SUSTAINED_SECS. A stale session that stays high that long
# costs one needless swap, which is cheaper than riding a real cap with nothing
# happening. Highs further apart than ARMED_QUIET_SECS, with lows between them, cannot
# be told from repeated spikes and do not rotate.
ARMED_FILE = os.path.join(CONFIG_DIR, "quota-watch.armed.json")
ARMED_MIN_GAP_SECS = 30     # the threshold leaves 2% of margin; this is cheap to wait
ARMED_QUIET_SECS = 120      # lows for this long, with no high: it was a spike
ARMED_SUSTAINED_SECS = 300  # highs and lows alternating for this long: treat it as real
ARMED_TTL_SECS = 300        # a high older than this says nothing about now: re-arm
# The lone-reading fallback (#281). With one session running, or nobody at the keyboard,
# no second reading ever comes: each tick re-reads the same sample, and the gate waited
# forever while the account ran into its cap. So the SAME reading, at or above
# LONE_READING_PCT, that has stood for LONE_READING_SECS by the clock with no low reading
# since, rotates. A low reading in that window (low_seen) is a contradiction and keeps
# the gate waiting, so the stale-session protection above still holds. And it stays off for
# STALE_AFTER_SECS after a real swap, when a lone high is most likely a stale session.
LONE_READING_PCT = 98
LONE_READING_SECS = 300


def _armed_read() -> dict:
    try:
        with open(ARMED_FILE, encoding="utf-8") as f:
            armed = json.load(f)
        return armed if isinstance(armed, dict) else {}
    except Exception:
        return {}


def disarm(why: str = "") -> None:
    """Drop any pending arming. Called whenever the reading comes back under
    threshold, and after a swap, so the next account starts clean."""
    if not os.path.exists(ARMED_FILE):
        return
    try:
        os.remove(ARMED_FILE)
        if why:
            log(f"gate disarmed ({why})")
    except Exception as e:
        log(f"disarm failed: {type(e).__name__}: {e}")


def _sample_time(armed: dict, key: str):
    v = armed.get(key)
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def confirm_or_arm(email: str, metric: str, pct: float, sampled_at: float) -> bool:
    """True when another sample confirms the first; otherwise wait for one."""
    prev = _armed_read()
    first, last = _sample_time(prev, "first_sample"), _sample_time(prev, "last_sample")
    if (prev.get("email") == email and first is not None
            and last is not None and sampled_at - last <= ARMED_TTL_SECS):
        if sampled_at <= last:
            # The same sample, read again: not a second reading. Unless it has stood
            # alone long enough, near the cap, with nothing contradicting it.
            armed_at = _sample_time(prev, "armed_at")
            if armed_at is None:
                # Armed by a version without this fallback: start its clock now, rather
                # than leaving the one operator stuck near the cap at update time stuck.
                try:
                    write_json_atomic(ARMED_FILE, {**prev, "armed_at": time.time()})
                except Exception as e:
                    log(f"arm update failed: {type(e).__name__}: {e}")
                return False
            # Not within STALE_AFTER_SECS of a real swap: right after one, the likeliest
            # lone high is a session that predates it, still reporting the account it
            # left (it was over the threshold, which is why the swap happened).
            swap = last_actual_swap()
            if swap and time.time() - (swap.get("ts") or 0) < STALE_AFTER_SECS:
                return False
            if (min(prev.get("pct") or 0, pct) >= LONE_READING_PCT and not prev.get("low_seen")
                    and time.time() - armed_at >= LONE_READING_SECS):
                log(f"gate confirmed — a lone {metric} reading at {round(pct)}% stood "
                    f"{round(time.time() - armed_at)}s with nothing contradicting it")
                disarm()
                return True
            return False
        needed = ARMED_SUSTAINED_SECS if prev.get("low_seen") else ARMED_MIN_GAP_SECS
        if sampled_at - first >= needed:
            log(f"gate confirmed — {metric} over threshold for {round(sampled_at - first)}s "
                f"({round(prev.get('pct') or 0)}% then {round(pct)}%)")
            disarm()
            return True
        try:
            write_json_atomic(ARMED_FILE, {**prev, "last_sample": sampled_at})
        except Exception as e:
            log(f"arm update failed: {type(e).__name__}: {e}")
        return False
    try:
        write_json_atomic(ARMED_FILE, {"email": email, "metric": metric, "pct": pct,
                                       "first_sample": sampled_at, "last_sample": sampled_at,
                                       "armed_at": time.time()})
    except Exception as e:
        # No second reading can ever confirm an arming that was not saved. Rotating on
        # one reading risks a needless swap; never rotating rides the account into its cap.
        log(f"arm failed, rotating on one reading: {type(e).__name__}: {e}")
        return True
    log(f"gate armed — {email} {metric} at {round(pct)}% (needs a second reading to rotate)")
    return False


# --- One notification per capped stretch (#298) -------------------------------
# With every account near its cap and nobody at the keyboard, the lone-reading path can
# confirm every few minutes, find nowhere to rotate, and decline again. Each decline used
# to write a row and notify, so an unchanged state sent a notification every 5 minutes.
# A small marker names the stretch under way: the account, the window that is capped (5h
# or 7d) and the kind of reason. Repeats of that same stretch only log. Anything that is
# news notifies again: the 5h cap turning into the 7d one (a lock of days, not hours), or
# the reason changing (say, from "all alternatives still capped" to "no usable
# alternative", which needs a login). The stretch ends when a reading drops under the
# threshold or a swap happens, and in any case after DECLINE_STRETCH_SECS, so a marker
# left by a crash cannot silence an account for days.
DECLINED_FILE = os.path.join(CONFIG_DIR, "quota-watch.declined.json")
DECLINE_STRETCH_SECS = 6 * 3600


def _decline_key(email: str, metric: str, why: str) -> str:
    kind = re.sub(r"\d+", "#", (why or "").split(":", 1)[0]).strip()
    return f"{email}|{metric}|{kind}"


def decline_is_new(email: str, metric: str = "", why: str = "") -> bool:
    """True the first time this stretch (account, capped window, kind of reason) is seen."""
    key = _decline_key(email, metric, why)
    try:
        with open(DECLINED_FILE, encoding="utf-8") as f:
            prev = json.load(f) or {}
        if prev.get("key") == key and time.time() - (prev.get("since") or 0) < DECLINE_STRETCH_SECS:
            return False
    except Exception:
        pass
    try:
        write_json_atomic(DECLINED_FILE, {"key": key, "email": email, "since": int(time.time())})
    except Exception as e:
        log(f"decline marker not saved: {type(e).__name__}: {e}")
    return True


def end_decline_stretch() -> None:
    try:
        os.remove(DECLINED_FILE)
    except FileNotFoundError:
        pass
    except Exception as e:
        log(f"decline marker not removed: {type(e).__name__}: {e}")


def low_reading(sampled_at: float) -> None:
    """A reading under threshold: see the gate's note on why this is not a plain cancel."""
    end_decline_stretch()
    prev = _armed_read()
    if not prev:
        return
    last = _sample_time(prev, "last_sample")
    if last is None or sampled_at - last > ARMED_QUIET_SECS:
        disarm("reading back under threshold")
    elif not prev.get("low_seen"):
        try:
            write_json_atomic(ARMED_FILE, {**prev, "low_seen": True})
        except Exception as e:
            log(f"arm update failed: {type(e).__name__}: {e}")


def pick_target(current: str, t5: int, t7: int) -> tuple:
    """(email_or_None, reason). Preference is list order, but an account is only a
    candidate if switching to it would work and its cap window has actually rolled."""
    accts = parse_accounts()
    # Counted without the active account: disabling it leaves one account, and that one
    # is a perfectly good destination.
    if not [e for e in accts if e != current]:
        return None, f"need >= 2 accounts in rotation (found {len(accts)})"
    blocked = []
    uncaptured = 0
    broken = 0
    for email in accts:
        if email == current:
            continue
        # A target we cannot restore makes `switch` fail on every tick while a
        # capturable alternative further down the list is never tried.
        if not restorable(email):
            blocked.append(f"{email} (not captured)")
            uncaptured += 1
            continue
        # Restorable, and it would still end at a login screen: a snapshot with no tokens
        # (#255) or one whose refresh token has expired (#254). Exactly what rotation
        # exists to avoid, with nobody there to log in.
        problem = snapshot_problem(email) or _accounts.saved_problem(email)
        if problem:
            blocked.append(f"{email} ({problem})")
            broken += 1
            continue
        ok, why = headroom(email, t5, t7)
        if ok:
            return email, why
        blocked.append(f"{email} ({why})")
    if uncaptured == len(blocked):
        # Nothing to rotate to until the operator captures an account. Not a
        # capacity verdict, and not worth a notification on every tick.
        return None, NOT_CAPTURED + ": " + "; ".join(blocked)
    if uncaptured or broken:
        return None, "no usable alternative: " + "; ".join(blocked)
    return None, "all alternatives still capped: " + "; ".join(blocked)


PAUSE_FILE = os.path.join(CONFIG_DIR, "quota-watch.paused")
PAUSE_WRITE_GRACE_SECS = 5
# A paused watcher said "PAUSED" on every tick: thousands of identical lines over a long pause.
# It now says it once per pause, and again once a day while the pause lasts.
PAUSE_LOGGED = os.path.join(CONFIG_DIR, "quota-watch.paused-logged")
PAUSE_RELOG_SECS = 24 * 3600
# Set by paused_until() when the pause is only the write grace (an empty marker seconds old):
# its `until` is synthetic, so it is not a pause of its own to log or remember.
PAUSE_WRITING = False


def log_paused(msg: str, until: float) -> None:
    """Log the pause when it is new (another `until`) or a day old; otherwise only record it for health."""
    global LAST_LOG
    LAST_LOG = msg
    if PAUSE_WRITING:
        return
    key = str(int(until))
    try:
        with open(PAUSE_LOGGED, encoding="utf-8") as f:
            same = f.read().strip() == key
        # 0 <= age: a clock that went backwards (or a marker dated ahead) must not silence the daily reminder
        fresh = 0 <= time.time() - os.path.getmtime(PAUSE_LOGGED) < PAUSE_RELOG_SECS
    except Exception:
        same = fresh = False
    if same and fresh:
        return
    log(msg)
    try:
        with open(PAUSE_LOGGED, "w", encoding="utf-8") as f:
            f.write(key + "\n")
    except Exception:
        pass


def paused_until() -> float:
    """Operator pause: rotation is suspended while PAUSE_FILE holds a future
    epoch (or ISO-8601 with offset). An expired or malformed marker is IGNORED,
    so a forgotten pause cannot disable the autopilot. 0 means not paused.

    The watcher never deletes the marker. It used to remove expired ones, and
    any read-then-delete races the operator: a new pause written between the
    two is deleted unread, and rotation resumes against their intent. An inert
    file costs nothing; deleting the operator's file is the one thing here that
    can go wrong. And `date +%s > file` truncates before it writes, so an EMPTY
    marker seconds old is a pause being written: that tick is skipped.

    Why a file and not an env var: the hot path runs from the statusLine pipe,
    whose environment the operator does not control; a file under CONFIG_DIR is
    the one channel both the launchd agent and the statusLine kick can read."""
    global PAUSE_WRITING
    PAUSE_WRITING = False
    try:
        with open(PAUSE_FILE, encoding="utf-8") as f:
            raw = f.read().strip()
        age = time.time() - os.path.getmtime(PAUSE_FILE)
    except FileNotFoundError:
        return 0
    except Exception:
        return 0
    if raw == "" and age < PAUSE_WRITE_GRACE_SECS:
        PAUSE_WRITING = True
        return time.time() + PAUSE_WRITE_GRACE_SECS
    until = 0.0
    try:
        until = float(raw)
    except ValueError:
        try:
            from datetime import datetime
            until = datetime.fromisoformat(raw).timestamp()
        except Exception:
            until = 0.0
    # `float()` also reads "inf", "nan" and "1e400": none is a date. An infinite marker would pause the
    # autopilot forever, the one thing a malformed marker must never do, so they are malformed too.
    if not math.isfinite(until) or until <= time.time():
        return 0
    return until


RC_STATE_FILE = os.path.join(CONFIG_DIR, "rc-reconnect.state")
# Which sessions had Remote Control attached at the last tick. Recorded every tick so
# that, on the tick that sees the account change, the sessions to re-attach are the ones
# attached BEFORE it -- whatever the registry says about them afterwards. Not every
# attached session was launched with --remote-control: a session the App resumes runs as
# `claude --resume <id>` and is attached all the same, so argv cannot be the test.
RC_ATTACHED_FILE = os.path.join(CONFIG_DIR, "rc-attached.json")
SESSIONS_DIR = os.path.join(CONFIG_DIR, "sessions")
# On by default; this file turns it off. A FILE, not an env var: this runs from the
# statusLine, launchd, systemd and the Windows Scheduled Task, each with its own
# environment, and a file is the one switch all four see.
RC_DISABLED_FILE = os.path.join(CONFIG_DIR, "rc-reconnect.disabled")
RC_LOG = os.path.join(CONFIG_DIR, "rc-reconnect.log")
# How long rc-reconnect waits for each session to NOTICE the drop. Measured: a session
# clears its bridgeSessionId within seconds of the swap. Typed before that, while the
# session still believes it is connected, /remote-control opens Claude Code's Remote
# Control panel and the session sits `waiting` on "Continue" -- so the command is only
# ever sent once the registry shows the drop.
RC_WAIT_DROP_SECS = 90

# ── drops WITHOUT an account change (#478, #475) ─────────────────────────────
# Remote Control also goes when the server drops it: "could not reach the Remote Control
# server for about 30 minutes", or an HTTP 404 hours after an account change for a session
# that did not notice the change in time. Those sessions are reconnected. One the operator
# disconnected from the panel is not. The session's own transcript tells them apart, and
# it is the only place that does (the registry just loses bridgeSessionId either way):
#   a drop      `system`/`informational` "Remote Control disconnected — <reason>"
#   deliberate  `system`/`local_command` whose output is "Remote Control disconnected."
# Measured across every transcript on one machine: 587 account changes, 40 HTTP 404,
# 11 unreachable, 1 "OAuth token unavailable"; 2 deliberate. Logged out is not
# reconnected: in that state /remote-control answers "Unknown command". A reason not
# listed here is unknown and is NOT reconnected, so a change in Claude Code's wording
# stops reconnects rather than undoing a deliberate disconnect.
RC_RETRY_FILE = os.path.join(CONFIG_DIR, "rc-reconnect.retry.json")
PROJECTS_DIR = os.path.join(CONFIG_DIR, "projects")
# After the drop is first seen; then give up on that drop. The second try is 6 minutes on,
# not 5: rc-reconnect skips a session it sent the command less than 300 s ago (#474), and a
# try at +300 s lands on that edge, where it would count as a try without sending anything.
RC_RETRY_DELAYS = (0, 360, 900, 3600)
# A loss recorded BEFORE the last tick that saw the session connected is history, not why it
# is disconnected now (a restart or resume under the same name, a disconnect that left no
# record). Only a loss after that moment, give or take the registry's lag, is acted on.
RC_STALE_LOSS_SECS = 120
# ── a second look after an account change (#590) ─────────────────────────────
# A change starts the record of who is attached afresh, so a session the reconnect did not
# bring back is in no record at all. rc-reconnect may have skipped it ("already sent",
# because several changes came within minutes), or its command may have been lost to the
# next change. So each change notes the sessions it is reconnecting. One still without
# Remote Control when rc-reconnect's 5-minute record of it ends gets one more try, and one
# still without it after that is reported once, by name, and dropped from the list.
RC_CHECK_FILE = os.path.join(CONFIG_DIR, "rc-reconnect.check.json")
RC_SENT_FILE = os.path.join(CONFIG_DIR, "rc-reconnect.sent.json")   # rc-reconnect's; only read here
RC_RESEND_SECS = 300                     # how long rc-reconnect will not send again (its own default)
RC_CHECK_MARGIN_SECS = 10                # past that edge, or the try would be skipped as "already sent"
RC_CHECK_AFTER_SECS = 150                # never while the change's own run can still be going
RC_CHECK_REPORT_SECS = 300               # after the second try, before saying the session is still down
RC_TAIL_BYTES = 262144                   # the last events are at the end; never read a whole transcript
RC_DISCONNECTED = "Remote Control disconnected"
RC_DROP_PREFIX = RC_DISCONNECTED + " — "
RC_DROP_REASONS = ("could not reach the Remote Control server",
                   "Remote Control server rejected the request",
                   "signed-in claude.ai account or organization changed")
RC_LOGGED_OUT = "OAuth token unavailable"
RC_DELIBERATE = "<local-command-stdout>" + RC_DISCONNECTED + ".</local-command-stdout>"


def _retry_delays() -> tuple:
    raw = os.environ.get("AIOS_RC_RETRY_DELAYS", "")   # the tests' clock, not an operator setting
    try:
        d = tuple(int(x) for x in raw.split(",")) if raw else ()
    except ValueError:
        d = ()
    return d if d and all(x >= 0 for x in d) else RC_RETRY_DELAYS


def transcript_path(session_id: str) -> str:
    """The session's transcript, or "". The id comes from the registry; anything that is
    not a plain id is refused rather than globbed."""
    if not session_id or not re.fullmatch(r"[A-Za-z0-9_-]+", session_id):
        return ""
    import glob
    hits = sorted(glob.glob(os.path.join(glob.escape(PROJECTS_DIR), "*", session_id + ".jsonl")),
                  key=lambda p: os.path.getmtime(p) if os.path.exists(p) else 0)
    return hits[-1] if hits else ""   # the one written last, should the id sit in two project folders


def _iso_epoch(ts: str):
    """Epoch seconds of a transcript timestamp ("2026-11-30T14:52:05.026Z"), or None."""
    try:
        from datetime import datetime
        return datetime.fromisoformat(ts.replace("Z", "+00:00")).timestamp()
    except (ValueError, AttributeError):
        return None


def last_rc_event(path: str) -> tuple:
    """(kind, key, detail) for the newest Remote Control loss in the transcript's tail:
    kind "drop" | "deliberate" | "logged-out" | "unknown"; key is that record's timestamp
    ("" when none was found). Our own reconnect attempts are not losses and are skipped."""
    try:
        with open(path, "rb") as f:
            f.seek(0, os.SEEK_END)
            f.seek(max(0, f.tell() - RC_TAIL_BYTES))
            lines = f.read().decode("utf-8", "replace").splitlines()
    except OSError:
        return "unknown", "", "transcript unreadable"
    for raw in reversed(lines):
        if RC_DISCONNECTED not in raw:
            continue
        try:
            d = json.loads(raw)
        except ValueError:
            continue   # the tail's first line is usually cut
        c = d.get("content")
        if d.get("type") != "system" or not isinstance(c, str):
            continue
        ts = str(d.get("timestamp") or "")
        if d.get("subtype") == "local_command" and RC_DELIBERATE in c:
            return "deliberate", ts, "disconnected from the panel"
        if d.get("subtype") == "informational" and c.startswith(RC_DROP_PREFIX):
            reason = c[len(RC_DROP_PREFIX):]
            if reason.startswith(RC_LOGGED_OUT):
                return "logged-out", ts, reason
            if reason.startswith(RC_DROP_REASONS):
                return "drop", ts, reason
            return "unknown", ts, reason
    return "unknown", "", "no Remote Control loss in the transcript"


def _load_json(path: str) -> dict:
    try:
        d = json.load(open(path, encoding="utf-8"))
        return d if isinstance(d, dict) else {}
    except Exception:
        return {}


def live_sessions() -> dict:
    """name -> registry entry, for LIVE sessions only."""
    out = {}
    try:
        names = os.listdir(SESSIONS_DIR)
    except OSError:
        return out
    for fn in names:
        if not fn.endswith(".json"):
            continue
        try:
            d = json.load(open(os.path.join(SESSIONS_DIR, fn), encoding="utf-8"))
        except Exception:
            continue
        n = d.get("name")
        if not n or not _pid_alive(int(d.get("pid") or 0)):
            continue
        if n not in out or d.get("bridgeSessionId"):
            out[n] = d
    return out


def session_states() -> tuple:
    """(attached, unattached): names of LIVE sessions whose registry entry does / does not
    show Remote Control (bridgeSessionId)."""
    live = live_sessions()
    att = {n for n, d in live.items() if d.get("bridgeSessionId")}
    return sorted(att), sorted(set(live) - att)


def attached_sessions() -> list:
    """Names of live sessions whose registry entry shows Remote Control attached."""
    return session_states()[0]


BRANCH_SUFFIX = " (Branch)"
BRANCH_SEEN_FILE = os.path.join(CONFIG_DIR, "branched-sessions.json")


def branched_sessions() -> list:
    """Live sessions the client forked: the registry name ends in " (Branch)".

    After an account change the client can ask a running session which account to
    use and, on the next message, continue it as a FORK: a new session id, no
    Remote Control, and a registry name taken from the first message it shows
    instead of the name the session had. The spawn inbox addresses sessions by
    registry name, so from that moment nothing sent to the old name arrives, and
    nothing reports it.

    Each row: {session_id, pid, name, was}. `was` is the name the same process
    had before, read from the per-session readings (same pid, a name that is not
    a branch name), or "" when no reading tells."""
    out = []
    try:
        files = os.listdir(SESSIONS_DIR)
    except OSError:
        return out
    by_pid = {}
    for r in session_readings():
        n = str(r.get("name") or "")
        try:
            pid = int(r.get("pid") or 0)
        except (TypeError, ValueError):
            continue
        if pid > 0 and n and not n.endswith(BRANCH_SUFFIX):
            by_pid.setdefault(pid, n)
    for fn in sorted(files):
        if not fn.endswith(".json"):
            continue
        d = _load_json(os.path.join(SESSIONS_DIR, fn))
        n = d.get("name")
        try:
            pid = int(d.get("pid") or 0)
        except (TypeError, ValueError):
            continue
        if not isinstance(n, str) or not n.endswith(BRANCH_SUFFIX) or not _pid_alive(pid):
            continue
        out.append({"session_id": str(d.get("sessionId") or ""), "pid": pid,
                    "name": n, "was": by_pid.get(pid, "")})
    return out


def check_branched() -> None:
    """Say once, per forked session, that it lost its name and how to give it back.
    Never raises: a tick must not fail because of this."""
    try:
        rows = branched_sessions()
        seen = _load_json(BRANCH_SEEN_FILE)
        keep = {}
        for r in rows:
            key = r["session_id"] or str(r["pid"])
            keep[key] = seen.get(key) or int(time.time())
            if key in seen:
                continue
            short = (r["name"] if len(r["name"]) <= 40 else r["name"][:40] + "...").replace('"', "'")
            if r["was"]:
                msg = (f"Session {r['was']} was forked by the client and lost its name "
                       f"(now: {short}). The inbox cannot reach it. "
                       f"Type /rename {r['was']} in its tab, then /remote-control")
            else:
                msg = (f"A session (pid {r['pid']}) was forked by the client and lost its name "
                       f"(now: {short}). The inbox cannot reach it. "
                       f"Type /rename with its old name in its tab, then /remote-control")
            log("BRANCHED SESSION: " + msg)
            notify(msg)
        if keep != seen:
            write_json_atomic(BRANCH_SEEN_FILE, keep)
    except Exception:
        pass


def _load_rc_record() -> dict:
    """name -> last time seen attached, on the CURRENT account. (An older record was a
    plain list; read it as seen-now so an upgrade loses nobody.)"""
    try:
        names = json.load(open(RC_ATTACHED_FILE, encoding="utf-8")).get("names") or {}
    except Exception:
        return {}
    if isinstance(names, list):
        return {n: int(time.time()) for n in names}
    return {n: int(t) for n, t in names.items()} if isinstance(names, dict) else {}


def _lock_nb(fd: int) -> bool:
    """Exclusive, non-blocking lock on fd. fcntl does not exist on Windows, and an
    unguarded `import fcntl` there raised inside the tick and took rotation down with it."""
    if os.name == "nt":
        import msvcrt
        try:
            os.lseek(fd, 0, os.SEEK_SET)
            msvcrt.locking(fd, msvcrt.LK_NBLCK, 1)
            return True
        except OSError:
            return False
    import fcntl
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return True
    except OSError:
        return False


def _bash() -> str:
    """The bash that runs rc-reconnect. On Windows the watcher runs under Git Bash, but a
    bare `bash` can resolve to System32's WSL launcher, which would run it in Linux."""
    import shutil
    for cand in (os.environ.get("AIOS_BASH"), shutil.which("bash")):
        if cand and not (os.name == "nt" and "system32" in cand.lower()):
            return cand
    if os.name == "nt":
        for root in (os.environ.get("ProgramFiles"), os.environ.get("ProgramW6432"),
                     os.path.join(os.environ.get("LOCALAPPDATA", ""), "Programs")):
            c = os.path.join(root or "", "Git", "bin", "bash.exe")
            if os.path.isfile(c):
                return c
    return ""


def reconnect_if_account_changed(self_path: str, switched_to: str = "") -> None:
    """Re-attach Remote Control across every live session when the ACCOUNT changes.

    Changing the active account can drop Remote Control. The sessions keep
    running and their argv still says `--remote-control`, but they stop being
    reachable from the phone or claude.ai/code — with no error anywhere. The
    operator finds out by trying. Restoring it means typing `/remote-control`
    in every terminal, which scales badly with the number of live sessions.

    The account email is already in the cache this watcher reads on every tick,
    so the change is free to detect and needs no new scheduler: folding it here
    means an operator who installed the quota autopilot gets this with no extra
    install step on any of the three platforms.

    Fires on ANY account change, not only a rotation this file performed — a
    manual `/login` is the more common cause and nothing else would see it.

    Concurrency: the statusLine kick and the scheduled run can both land on the
    same change, and near a cap the kick tightens to seconds. An exclusive
    non-blocking lock on the state file means exactly one of them acts; the
    losers return immediately rather than queueing a second fan-out.

    First run adopts the current account silently — with no prior state, every
    account looks like a change, and reconnecting every session on install is a
    surprise rather than a service."""
    if os.path.exists(RC_DISABLED_FILE):
        return
    # The account comes from .claude.json, which a swap or a /login rewrites at that
    # instant. NOT the rate-limit cache: that is refreshed only when some session's
    # statusLine runs, i.e. on a turn -- measured, a swap nobody followed with a turn went
    # unseen for two minutes, and by then nothing remembered who had been attached.
    email = switched_to or _read_active_email()
    if not email:
        try:
            email = (json.load(open(CACHE, encoding="utf-8")) or {}).get("email") or ""
        except Exception:
            email = ""
    if not email:
        return
    live = live_sessions()
    now = sorted(n for n, d in live.items() if d.get("bridgeSessionId"))
    dropped = sorted(set(live) - set(now))

    try:
        fd = os.open(RC_STATE_FILE, os.O_RDWR | os.O_CREAT, 0o600)
    except Exception:
        return
    try:
        if not _lock_nb(fd):
            return  # another invocation owns this change
        os.lseek(fd, 0, os.SEEK_SET)
        previous = os.read(fd, 4096).decode("utf-8", "replace").strip()
        rec = _load_rc_record()
        stamp = int(time.time())

        def save(r):
            try:
                write_json_atomic(RC_ATTACHED_FILE, {"names": r, "account": email, "at": stamp})
            except Exception:
                pass

        if previous == email:
            # Same account: learn who has Remote Control. A live session that lost it
            # while the account did NOT change is reconnected when its transcript shows a
            # drop, and forgotten when it shows the operator's own disconnect (or nothing
            # we recognise), so a later swap does not undo that either.
            for n in now:
                rec[n] = stamp
            due = _drops_due(rec, {n: live[n] for n in dropped if n in rec}, stamp)
            # A session that exited is not owed a reconnect either. Left in, it was counted
            # "not in the registry" at the next change, and a new session taking the name
            # would have been exposed although it never had Remote Control (#478).
            for n in [n for n in rec if n not in live]:
                rec.pop(n)
            save(rec)
            again = _second_look(rec, live, stamp)
            if due:
                _start_rc(self_path, due, 1, f"drop without an account change; re-attach {','.join(due)}",
                          f"Remote Control dropped (not an account change) — re-attach started for {', '.join(due)}")
            if again:
                _start_rc(self_path, again, 1, f"still without Remote Control after the account change; second try {','.join(again)}",
                          f"still without Remote Control after the account change — second try started for {', '.join(again)}")
            return
        # Record BEFORE acting. If the fan-out fails we do not want the next
        # tick — seconds later — to try again forever; a missed reconnect is
        # recoverable by hand, a reconnect storm is not.
        os.lseek(fd, 0, os.SEEK_SET)
        os.ftruncate(fd, 0)
        os.write(fd, email.encode())
        # A session the last change dropped and nothing has brought back yet is in neither set.
        owed = [n for n, c in _load_json(RC_CHECK_FILE).items() if _same_session(c, live.get(n))]
        targets = sorted(set(rec) | set(now) | set(owed))
        save({n: stamp for n in now})          # the new account starts its own record
        _save_retry({})                        # drops counted on the old account are moot
        _save_check({} if not previous else
                    {n: {"sid": str(live[n].get("sessionId") or ""), "at": stamp} for n in targets if n in live})
        if not previous:
            return  # first run: adopt, do not act

        if not targets:
            log(f"account changed ({previous} -> {email}) — no session had Remote Control attached, nothing to re-attach")
            return
        _start_rc(self_path, targets, RC_WAIT_DROP_SECS, f"account {previous} -> {email}; re-attach {','.join(targets)}",
                  f"account changed ({previous} -> {email}) — Remote Control re-attach started for {len(targets)} session(s)")
    finally:
        os.close(fd)


def _save_retry(state: dict) -> None:
    try:
        write_json_atomic(RC_RETRY_FILE, state)
    except Exception as e:
        log(f"rc retry state not saved: {type(e).__name__}: {e}")


def _save_check(state: dict) -> None:
    try:
        if state or os.path.exists(RC_CHECK_FILE):
            write_json_atomic(RC_CHECK_FILE, state)
    except Exception as e:
        log(f"rc second-look list not saved: {type(e).__name__}: {e}")


def _same_session(check, entry) -> bool:
    """Is this live registry entry the session the list noted, and not another under its name?"""
    return (isinstance(check, dict) and isinstance(entry, dict)
            and str(entry.get("sessionId") or "") == str(check.get("sid") or ""))


def _second_look(rec: dict, live: dict, now: int) -> list:
    """Names of sessions an account change left without Remote Control that are due their one
    second try. Reports, once, those still without it after that try.

    A session seen attached since the change is in `rec` and leaves the list: whatever
    happens to it next is an ordinary loss, which _drops_due handles."""
    loaded = _load_json(RC_CHECK_FILE)
    if not loaded:
        return []
    sent, keep, due = _load_json(RC_SENT_FILE), {}, []
    for n, c in sorted(loaded.items()):
        if n in rec or not _same_session(c, live.get(n)):
            continue
        at = c.get("at") if isinstance(c.get("at"), (int, float)) else 0
        path = transcript_path(str(c.get("sid") or ""))
        kind, key, _ = last_rc_event(path) if path else ("unknown", "", "")
        if kind in ("deliberate", "logged-out") and (_iso_epoch(key) or 0) >= at - RC_STALE_LOSS_SECS:
            log(f"Remote Control: {n} lost it ({kind}) after the account change — not reconnected")
            if kind == "logged-out":
                notify(f"{n} lost Remote Control: the session is logged out (run /login there)")
            continue
        tried = c.get("tried")
        if not isinstance(tried, (int, float)):
            s = sent.get(n)
            s_at = s.get("at") if isinstance(s, dict) and isinstance(s.get("at"), (int, float)) else 0
            if now >= max(at + RC_CHECK_AFTER_SECS, s_at + RC_RESEND_SECS + RC_CHECK_MARGIN_SECS):
                due.append(n)
                c = dict(c, tried=now)
        elif now >= tried + RC_CHECK_REPORT_SECS:
            msg = (f"Remote Control: {n} is still disconnected after a second try; run /remote-control there "
                   f"(on Claude Code before 2.1.347: /remote-control {n})")
            log(msg)
            notify(msg)
            continue
        keep[n] = c
    if keep != loaded:   # as with the retries: most ticks change nothing
        _save_check(keep)
    return due


def _drops_due(rec: dict, dropped: dict, now: int) -> list:
    """Names of recorded sessions that lost Remote Control to a DROP and are due a try.

    Per drop (keyed by the drop record's timestamp) the tries are spaced by
    RC_RETRY_DELAYS from when the drop was first seen, then given up on with one
    notification, until a newer drop appears. A deliberate, logged-out or unknown loss is
    forgotten: removed from `rec`, like the operator's disconnect always was.

    Cost per tick: a transcript tail is read only for a recorded session without Remote
    Control whose transcript changed since the last look or whose next try is due."""
    delays = _retry_delays()
    loaded = _load_json(RC_RETRY_FILE)
    retry = {n: dict(s) for n, s in loaded.items() if n in dropped and isinstance(s, dict)}
    due = []
    for n, entry in sorted(dropped.items()):
        st = retry.get(n)
        sid = str(entry.get("sessionId") or "")
        if st and st.get("sid") != sid:
            # Another session took the name between two ticks (#478): the drop was the old one's. Its
            # transcript shows no loss, and falling back to the old drop below would type /remote-control
            # into a session that never had Remote Control. Forget it, as a deliberate loss is.
            rec.pop(n, None)
            retry.pop(n, None)
            log(f"Remote Control: {n} is now another session — the earlier drop is not reconnected")
            continue
        path = transcript_path(sid)
        try:
            mtime = os.path.getmtime(path) if path else None
        except OSError:
            mtime = None
        tries = int(st.get("tries") or 0) if st else 0
        # Due: the next try, or -- once the last try has had GIVE_UP_AFTER to land -- giving up.
        give_up_after = min(600, max(delays))
        is_due = bool(st) and (
            (tries < len(delays) and now >= (st.get("first_seen") or now) + delays[tries])
            or (tries >= len(delays) and not st.get("gave_up") and now >= (st.get("last_try") or now) + give_up_after))
        if st and st.get("mtime") == mtime and not is_due:
            continue   # nothing new to read, and nothing due
        kind, key, detail = last_rc_event(path) if path else ("unknown", "", "no transcript")
        if st and kind == "unknown" and not key:
            kind, key = "drop", st.get("key")   # the drop scrolled out of the tail; nothing newer replaced it
        if kind == "drop":
            lost_at = _iso_epoch(str(key or ""))
            if lost_at is None or lost_at < (rec.get(n) or 0) - RC_STALE_LOSS_SECS:
                kind, detail = "unknown", "its last recorded loss predates the last time it was seen connected"
        if kind != "drop":
            rec.pop(n, None)
            retry.pop(n, None)
            log(f"Remote Control: {n} lost it ({kind}: {detail}) — not reconnected")
            if kind == "logged-out":
                notify(f"{n} lost Remote Control: the session is logged out (run /login there)")
            continue
        if not st or st.get("key") != key:
            st, tries = {"key": key, "sid": sid, "first_seen": now, "tries": 0, "gave_up": False}, 0
        st["mtime"] = mtime
        if tries < len(delays):
            if now >= st["first_seen"] + delays[tries]:
                due.append(n)
                st["tries"], st["last_try"] = tries + 1, now
        elif not st.get("gave_up") and now >= (st.get("last_try") or now) + give_up_after:
            st["gave_up"] = True
            msg = f"Remote Control: {n} gave up after {len(delays)} tries ({detail}); run /remote-control there (on Claude Code before 2.1.347: /remote-control {n})"
            log(msg)
            notify(msg)
        retry[n] = st
    if retry != loaded:   # most ticks change nothing: do not rewrite the file on each of them
        _save_retry(retry)
    return due


def _start_rc(self_path: str, targets: list, wait: int, header: str, logmsg: str) -> None:
    """Start rc-reconnect DETACHED for these sessions. It waits up to `wait` seconds for each
    to show the drop, and this runs on the statusLine's hot path and inside a switch, so it
    must return at once; the script's own report goes to RC_LOG. rc-reconnect holds its own
    run lock and refuses a session that shows Remote Control or was just sent the command."""
    script = os.path.join(os.path.dirname(os.path.abspath(self_path)), "rc-reconnect")
    bash = _bash()
    if not os.path.isfile(script) or not bash:
        log(f"{logmsg} — cannot run rc-reconnect (script {script}, bash {bash or 'not found'}), skipping")
        return
    try:
        env = dict(os.environ, AIOS_PYTHON=sys.executable)
        kw = {"creationflags": 0x00000008 | 0x00000200} if os.name == "nt" else {"start_new_session": True}
        with open(RC_LOG, "a", encoding="utf-8") as out:
            out.write(time.strftime("%Y-%m-%d %H:%M:%S") + f" {header}\n")
            out.flush()
            subprocess.Popen([bash, script, "--only", ",".join(targets), "--wait-drop", str(wait)],
                             stdin=subprocess.DEVNULL, stdout=out, stderr=out, env=env, **kw)
        log(f"{logmsg}; see {RC_LOG}")
    except Exception as e:
        log(f"{logmsg} — rc-reconnect failed: {type(e).__name__}: {e}")


def main(self_path: str) -> None:
    try:
        setting = rotation_setting()
        t5, t7 = setting["five_hour"]["value"], setting["seven_day"]["value"]

        # Remote Control reconnection runs BEFORE the pause gate, deliberately.
        # The operator pauses ROTATION; they never asked to become unreachable.
        # And a paused window is exactly when a manual /login is most likely,
        # which is the most common cause of the drop.
        reconnect_if_account_changed(self_path)

        # Also before the pause gate, for the same reason: a session the client
        # forked has dropped out of reach whether or not rotation is paused.
        check_branched()

        until = paused_until()
        if until:
            log_paused(f"PAUSED by operator until {time.strftime('%Y-%m-%d %H:%M', time.localtime(until))} — no rotation, no adoption check", until)
            return
        # Not paused: forget the last pause, so a new one is said even if it reuses the same `until`.
        try:
            os.remove(PAUSE_LOGGED)
        except FileNotFoundError:
            pass
        except OSError:
            try:  # cannot remove (permissions): empty it, so no `until` can match it
                open(PAUSE_LOGGED, "w", encoding="utf-8").close()
            except OSError:
                pass

        if not os.path.exists(CACHE):
            log("no cache yet — skip (is the Stop hook installed?)")
            return

        try:
            cache = json.load(open(CACHE, encoding="utf-8"))
        except Exception as e:
            log(f"cache unreadable: {e}")
            return

        age = time.time() - (cache.get("captured_at") or 0)
        if age > STALE_AFTER_SECS:
            log(f"cache stale ({int(age)}s) — no active session; skip")
            return

        pct5 = cache.get("five_hour_pct") or 0
        pct7 = cache.get("seven_day_pct") or 0
        email = cache.get("email", "")

        # A sample only speaks for the seat it was taken on. Staleness alone
        # does not establish that: the cache outlives the cooldown, so a sample
        # of A at 99% taken before an A->B swap is still "fresh" when the
        # cooldown ends, and would drive a second rotation -- off B, for A's cap.
        # Two checks, because a swap can be manual (no swap-log row) or return
        # to the same account (A->B->A leaves the email matching).
        if not email:
            # .claude.json was unreadable when the sample was written: whose
            # numbers these are is unknown, and pick_target("") could even
            # choose the seat itself.
            log("cache sample carries no account — skip")
            return
        seat = _read_active_email()
        if not seat:
            log("seat unreadable (.claude.json) — cannot tell whose numbers these are; skip")
            return
        gen = seat_generation()
        if cache.get("seat_gen") is not None and cache.get("seat_gen") != gen:
            log(f"cache sample is from seat generation {cache.get('seat_gen')}, seat is at {gen} — skip")
            return
        if email.lower() != seat.lower():
            log(f"cache names {email} but the seat is {seat} — sample predates the last switch; skip")
            return
        last = last_actual_swap()
        if last and (cache.get("captured_at") or 0) <= (last.get("ts") or 0):
            log(f"cache sample predates the last swap ({email}) — skip")
            return

        # Deliberately BEFORE the cooldown check. The cooldown returns early,
        # and the cooldown window is exactly when a failed adoption is visible —
        # putting this after it would mean the one condition the detector exists
        # for is the one it never runs in.
        check_adoption(cache)

        # Thrashing guard — if we swapped recently, the session is still on
        # its old token and reporting misleading numbers against the new email.
        in_cooldown, elapsed = recently_swapped()
        if in_cooldown:
            log(
                f"cooldown active ({elapsed}s since last swap; "
                f"cache says {email} at 5h:{pct5}% 7d:{pct7}%) — skip"
            )
            return

        # Persist before deciding: this tick is the only moment the active
        # account's numbers are observable, and headroom() judges it from this
        # record once we have rotated away. After the cooldown on purpose: a
        # sample inside it may still carry the previous account's numbers under
        # the new email, and recording it would file one account's usage under
        # the other.
        record_state(email, cache)

        reason, action, metric = None, None, None
        if pct5 >= t5:
            reason, action, metric = f"5h at {pct5}% (>= {t5}%)", "rotate", "5h"
        elif pct7 >= t7:
            reason, action, metric = f"7d at {pct7}% (>= {t7}%)", "rotate", "7d"

        if not action:
            low_reading(cache.get("captured_at") or 0)
            log(f"ok — {email} at 5h:{round(pct5)}% 7d:{round(pct7)}% (no swap)")
            return

        # Automatic rotation turned off in the stored setting (#430). Not the pause: a pause carries an
        # end date and lapses on its own; this lasts until the operator turns it back on. Checked only
        # here, at the decision, so everything above still runs while it is off: the reading is recorded
        # (the App and Glass offer the manual swap from it), Remote Control is re-attached, and a failed
        # adoption after a manual swap is still caught. Both can be set at once; either stops the swap.
        if not setting["enabled"]["value"]:
            log(f"OFF — {reason}, but automatic rotation is turned off in {os.path.basename(ROTATION_FILE)}; no swap")
            return

        # One reading over threshold is not evidence — see ARMED_FILE above.
        if not confirm_or_arm(email, metric, pct5 if metric == "5h" else pct7, cache.get("captured_at") or 0):
            return

        log(f"TRIGGER ({action}): {reason}")

        # Where to — not a blind advance. Declining to rotate is a legitimate
        # outcome and a better one than landing on an account that is still
        # capped, so it is logged as its own action rather than as a failure.
        target, why = pick_target(email, t5, t7)
        if not target and why.startswith(NOT_CAPTURED):
            log(f"NO ROTATION — {why}. Capture one with `claude-identity.sh capture` while logged in to it.")
            return
        if not target:
            log(f"NO ROTATION — {why}. Staying on {email}; its window rolls on its own.")
            if not decline_is_new(email, metric, why):
                log("same capped stretch: no new row, no new notification")
                return
            append_swap_log({
                "ts": int(time.time()),
                "from": email,
                "action": "declined",
                "reason": f"{reason} | {why}",
                "five_hour_pct": pct5,
                "seven_day_pct": pct7,
                "rc": None,
            })
            notify(f"quota {round(pct5)}% — no account with capacity. {why}")
            return

        log(f"target: {target} ({why})")
        # AIOS_SWITCH_LOGGED: this process writes the swap-log row itself (with
        # the reason and numbers), so `switch` must not add a second one.
        # AIOS_SWITCH_EXPECT_FROM: `switch` re-checks the seat under its lock
        # and refuses (exit 75) if it moved since this sample was taken.
        r = subprocess.run(
            [self_path, "switch", target], capture_output=True, text=True,
            env={**os.environ, "AIOS_SWITCH_LOGGED": "1", "AIOS_SWITCH_EXPECT_FROM": email,
                 "AIOS_SWITCH_EXPECT_GEN": str(gen)},
        )
        log(
            f"swap result: rc={r.returncode} "
            f"stdout={r.stdout.strip()} stderr={r.stderr.strip()}"
        )
        if r.returncode == SEAT_BUSY:
            # Another switch holds the seat, or already moved it. Not a failure
            # and not a swap: no row (it must not arm or reset the cooldown).
            log("another switch is in progress or already moved the seat — nothing to do")
            return
        if r.returncode == 0 and "already on" in r.stdout:
            log(f"already on {target} — no swap happened")
            return

        append_swap_log({
            "ts": int(time.time()),
            "from": email,
            "action": action,
            "reason": reason,
            "five_hour_pct": pct5,
            "seven_day_pct": pct7,
            # The account being left, by its weekly reset: what check_adoption
            # recognises it by in each session's later readings.
            "seven_day_resets_at": cache.get("seven_day_resets_at"),
            "rc": r.returncode,
        })

        # The gate belongs to the account we just left. Clear it so the
        # incoming account cannot inherit an arming it never earned.
        disarm("swapped")
        end_decline_stretch()

        # After a successful swap: write a swap-notification marker that the
        # statusLine renderer (context-monitor.py) surfaces as a prominent
        # in-session banner ("🔄 swapped j→cc Nm ago — restart pre-swap
        # sessions"). EVERY running session sees the swap on their next
        # statusLine refresh — no keystroke automation, no IDE hijack, no
        # alert beeps.
        #
        # The running session keeps burning the OLD account's in-memory token
        # until the user restarts it (README Lesson #4) — that's the deliberate
        # cost of not hijacking the IDE. The prior auto-respawn path used
        # osascript + System Events keystrokes into the IDE, which produced
        # focus contention + macOS alert beeps on multi-session swaps
        # (root-caused 2026-05-27).
        #
        # OPT-IN: set CLAUDE_AUTOSWAP_RESPAWN=1 to restore the legacy kill +
        # respawn behavior. Only meaningful for unattended overnight agents
        # that MUST keep working past the cap without a human present to
        # restart. For interactive use it's strictly noisier.
        #
        # NOTE (#15): the reason this path was originally built — "a running
        # session keeps the old token in memory" — is false, measured. A live
        # session adopts on its next API request. So the respawn no longer has a
        # token-related job; it is a hard restart on rotation and nothing more.
        # Left reachable because it is a documented opt-in and removing it is
        # the maintainer's call, not a side effect of this port.
        if r.returncode != 0:
            # Swap failed — most commonly because there's only one account in
            # rotation (rotation needs >= 2). Degrade quietly: no OS notification
            # and no in-session banner, both of which would falsely claim a swap
            # happened. The failed attempt is already in the swap-log + the
            # "swap result: rc=..." line above. The session simply rides its own
            # cap until the rate-limit window rolls over.
            log(f"swap did not happen (rc={r.returncode}) — no notification sent")
            return

        notify(f"swapped from {email}: {reason}")

        try:
            # In the config dir, like every other file this watcher writes. The
            # banner also reads the old ~/.claude spot (see _fs.legacy_swap_marker_path).
            write_json_atomic(swap_marker_path(), {
                "from": email,
                "to": _read_active_email(),
                "ts": int(time.time()),
                "reason": reason,
            })
        except Exception as e:
            log(f"swap-notification marker write failed: {type(e).__name__}: {e}")

        if os.environ.get("CLAUDE_AUTOSWAP_RESPAWN") == "1":
            resume_script = os.path.join(
                os.path.dirname(os.path.realpath(__file__)), "_resume.py"
            )
            if os.path.exists(resume_script):
                try:
                    rs = subprocess.run(
                        [sys.executable, resume_script],
                        capture_output=True,
                        text=True,
                        timeout=30,
                    )
                    log(f"resume (opt-in): {rs.stdout.strip() or '(no output)'}")
                    if rs.stderr.strip():
                        log(f"resume stderr: {rs.stderr.strip()}")
                except Exception as e:
                    log(f"resume invoke failed: {type(e).__name__}: {e}")
        else:
            log("auto-respawn skipped (default; opt-in via CLAUDE_AUTOSWAP_RESPAWN=1)")

    except Exception as e:
        # Never crash the launchd agent. Log and move on.
        global CRASHED
        CRASHED = True
        log(f"watch crashed: {type(e).__name__}: {e}")


# A completed run records its verdict in ~/.aios/health/quota-watch.json (hooks/pipeline/aios-health.py,
# ). Due again within 90 min: the scheduler runs this every 30 min, and the statusLine runs
# it whenever a session is active, so only a watcher that has really stopped goes past it.
HEALTH_VALID_FOR = "90m"


def rotation_warning(current: str) -> str:
    """Why the next fallback would not work, or "". Asked on every tick, because the
    moment rotation needs it is the worst moment to find out, and pick_target's
    skipping it would otherwise hide the problem until the list ran out.

    An account nobody has captured yet is only a problem when another one has been:
    with none captured, this is a setup still in progress and rotation is simply off.

    Saved copies only. The active account is left out on purpose: its saved copy can
    be weeks old while the credential in use is fine, and this runs too often to read
    the live one from the credential store."""
    others = [e for e in parse_accounts() if e != current]
    if not any(restorable(e) for e in others):
        return ""
    fallback = others[0]
    problem = "not captured" if not restorable(fallback) else _accounts.saved_problem(fallback)
    if not problem:
        return ""
    return f"next fallback {fallback}: {problem}"


WARNING_FILE = os.path.join(CONFIG_DIR, "quota-rotation-warning.json")


def warn_once(warning: str) -> None:
    """Log and notify when the warning changes. The statusLine ticks every few
    seconds near a cap, and an alarm repeated on each one gets switched off."""
    try:
        with open(WARNING_FILE, encoding="utf-8") as f:
            last = json.load(f).get("warning", "")
    except Exception:
        last = ""
    if warning == last:
        return
    write_json_atomic(WARNING_FILE, {"warning": warning, "ts": int(time.time())})
    if warning:
        log(f"WARNING — {warning}")
        notify(warning)


def record_health() -> None:
    state, detail = ("fail" if CRASHED else "ok"), LAST_LOG or "completed"
    try:
        _accounts.sync_saved_expiry(_read_active_email())
        lost = _accounts.missing_list_problem()
        warning = lost or rotation_warning(_read_active_email())
        warn_once(warning)
        if lost:
            state, detail = "fail", lost
        elif warning and state == "ok":
            state, detail = "warn", warning
    except _accounts.AccountsError as e:
        # Checked here too, not only in pick_target: most ticks never reach it, and
        # a list that broke today must not stay quiet until the day of the cap.
        state, detail = "fail", str(e)
        log(f"account list: {e}")
        warn_once(str(e))
    except Exception as e:
        log(f"rotation check failed: {type(e).__name__}: {e}")
    try:
        import importlib.util
        here = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
        spec = importlib.util.spec_from_file_location("aios_health", os.path.join(here, "pipeline", "aios-health.py"))
        if spec is None or spec.loader is None:
            return
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        mod.write("quota-watch", state, HEALTH_VALID_FOR, detail)
    except Exception:
        pass  # health is a report about the watcher; it must never become a way to break it


if __name__ == "__main__":
    # argv: self-path (claude-identity.sh)
    # Note: come-home removed 2026-04-23, so the second-arg "primary" from
    # claude-identity.sh `watch` is now accepted but ignored for back-compat.
    if len(sys.argv) >= 2 and sys.argv[1] == "--threshold":
        # Report the value THIS process would enforce. The point is that it is
        # answered by the consumer, so it cannot drift from what actually runs.
        s = rotation_setting()
        print(f"5h: {s['five_hour']['value']}%  ({s['five_hour']['source']})")
        print(f"7d: {s['seven_day']['value']}%  ({s['seven_day']['source']})")
        print(f"automatic rotation: {'on' if s['enabled']['value'] else 'off'}  ({s['enabled']['source']})")
        for line in s["ignored"] + s["environment_ignored"]:
            print(f"ignored: {line}")
        sys.exit(0)
    if len(sys.argv) >= 2 and sys.argv[1] == "--rotation":
        # `claude-identity.sh rotation [--set 5h=N 7d=N on|off]`: read (JSON) or write the stored setting.
        if len(sys.argv) >= 3 and sys.argv[2] == "--set":
            sys.exit(rotation_set(sys.argv[3:]))
        if len(sys.argv) > 2:
            sys.stderr.write("usage: claude-identity.sh rotation [--set 5h=N 7d=N on|off]\n")
            sys.exit(2)
        print(json.dumps(rotation_setting()))
        sys.exit(0)
    if len(sys.argv) >= 4 and sys.argv[1] == "--rc-after-switch":
        # claude-identity.sh switch calls this the moment a swap lands, so Remote Control
        # comes back without waiting for a tick (launchd/systemd/Task: every 30 min; the
        # statusLine: only when some session takes a turn). argv: <to-email> <self_path>.
        reconnect_if_account_changed(sys.argv[3], switched_to=sys.argv[2])
        sys.exit(0)
    if len(sys.argv) < 2:
        sys.stderr.write("_watch.py: usage: _watch.py <self_path> | --threshold | --rotation [--set 5h=N 7d=N on|off] | --rc-after-switch <to> <self_path>\n")
        sys.exit(2)
    main(sys.argv[1])
    record_health()
