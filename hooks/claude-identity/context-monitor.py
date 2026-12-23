#!/usr/bin/env python3
"""
Claude Code Context Monitor
Real-time context usage monitoring with visual indicators, session analytics,
cumulative monthly cost tracking, and people-equivalent productivity metric.
"""

import json
import sys
import os
import re
import subprocess
import time
from datetime import datetime

# Where Claude Code keeps its files is decided in _fs.py, beside this file. A copy of
# this script run on its own, or beside an _fs.py from before these helpers, still
# renders the bar: the account, the swap banner and the cost tracker are left out
# (each reader below catches the failure), rather than the whole line going blank.
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
try:
    from _fs import claude_json_path, config_dir, legacy_swap_marker_path, swap_marker_path  # noqa: E402
except Exception:
    claude_json_path = config_dir = legacy_swap_marker_path = swap_marker_path = None


# === CONFIGURATION ===
MONTHLY_PLAN_COST = 200       # Your subscription cost in USD
COST_TRACKER_FILE = os.path.join(config_dir(), "monthly-cost-tracker.json") if config_dir else ""

# People-equivalent baselines: how many actions/hour a human does per role
# Conservative estimates — a focused human doing ONLY that role
ROLE_BASELINES = {
    "engineering":   8,   # edits, writes, bash commands, git ops per hour
    "research":      4,   # web searches, fetches, deep reads per hour
    "ops":           6,   # calendar, tasks, slack, monday actions per hour
    "knowledge":     5,   # vault reads, writes, patches, searches per hour
    "content":       3,   # doc creation, presentations, PDF generation per hour
}

# Map tool names to roles
TOOL_ROLE_MAP = {
    # Engineering
    "Edit": "engineering", "Write": "engineering", "Bash": "engineering",
    "Grep": "engineering", "Glob": "engineering",
    # Research
    "WebSearch": "research", "WebFetch": "research", "Read": "research",
    "Agent": "research",
    # Ops (calendar, tasks, slack, monday, jira, gmail)
    "mcp__google-workspace__get_events": "ops",
    "mcp__google-workspace__list_tasks": "ops",
    "mcp__google-workspace__manage_event": "ops",
    "mcp__google-workspace__manage_task": "ops",
    "mcp__claude_ai_Slack__": "ops",
    "mcp__claude_ai_monday_com__": "ops",
    "mcp__claude_ai_Atlassian__": "ops",
    "mcp__claude_ai_Gmail__": "ops",
    "TaskCreate": "ops", "TaskUpdate": "ops",
    "Skill": "ops",
    # Knowledge management (obsidian vault)
    "mcp__obsidian__": "knowledge",
    # Content (google docs, slides, sheets, pdf)
    "mcp__google-workspace__get_doc": "content",
    "mcp__google-workspace__batch_update": "content",
    "mcp__google-workspace__create_": "content",
    "mcp__google-workspace__modify_": "content",
    "mcp__google-workspace__insert_": "content",
    "mcp__google-workspace__update_": "content",
    "mcp__google-workspace__get_presentation": "content",
    "mcp__google-workspace__get_spreadsheet": "content",
    "NotebookEdit": "content",
}


def get_git_status():
    """Get git branch and change count for statusline."""
    try:
        subprocess.check_output(
            ["git", "rev-parse", "--git-dir"], stderr=subprocess.DEVNULL
        )
        branch = (
            subprocess.check_output(
                ["git", "branch", "--show-current"], stderr=subprocess.DEVNULL
            )
            .decode()
            .strip()
        )
        if not branch:
            return ""
        changes = (
            subprocess.check_output(
                ["git", "status", "--porcelain"], stderr=subprocess.DEVNULL
            )
            .decode()
            .splitlines()
        )
        change_count = len(changes)
        if change_count > 0:
            color = "\033[31m"
            suffix = f" ({change_count})"
        else:
            color = "\033[32m"
            suffix = ""
        return f" \033[90m|\033[0m {color}🌿 {branch}{suffix}\033[0m"
    except Exception:
        return ""


def resolve_context_window(data):
    """Resolve the context window from the statusline payload.

    Returns (size, assumed) — `assumed` True means we GUESSED and the caller must
    render it distinguishably.

    Claude Code passes the real number on stdin as
    `context_window.context_window_size` ("Context window size for current model").
    Use it. Do NOT infer the window from a model name.

    WHY THIS IS NOT A LOOKUP TABLE ANY MORE. The previous version keyed off
    `model.display_name` and returned 1_000_000 only if that marketing string
    happened to contain "1M", else 200_000 — with identical confidence for a model
    it recognised and one it had never seen. On a 1M-window model that is a 5x
    underestimate, so the bar read 100% at ~20% used. Adding the current model to
    the table is the same defect one release later: the code was measuring the NAME
    when the requirement was the WINDOW, and a name is not a window.

    Fallback order, each step less trustworthy than the last:
      1. payload `context_window.context_window_size`  → exact, assumed=False
      2. `model.id` prefix match                       → stable ids beat display
                                                          names, still a guess
      3. 200_000                                       → assumed=True, always
    """
    cw = data.get("context_window") or {}
    size = cw.get("context_window_size")
    if isinstance(size, (int, float)) and size > 0:
        return int(size), False

    # Older CLI without context_window in the payload. Key off the stable model ID,
    # never the display name — ids ("claude-opus-5") survive rebrands, display
    # strings ("Opus 5", "Claude Opus 5 (1M context)") differ per release and surface.
    model_id = (data.get("model", {}) or {}).get("id", "") or ""
    if "[1m]" in model_id.lower() or "-1m" in model_id.lower():
        return 1_000_000, True

    return 200_000, True


def get_context_window(model_name=""):
    """DEPRECATED — kept only so an out-of-tree caller does not crash.

    Never returns a trustworthy number: it infers a window from a display name,
    which is the defect `resolve_context_window` exists to remove. Call that instead.
    """
    return 200_000


def classify_tool(tool_name):
    """Classify a tool call into a role category."""
    # Exact match first
    if tool_name in TOOL_ROLE_MAP:
        return TOOL_ROLE_MAP[tool_name]
    # Prefix match for MCP tools
    for prefix, role in TOOL_ROLE_MAP.items():
        if tool_name.startswith(prefix):
            return role
    # Skip meta-tools that don't represent work
    if tool_name in ("ToolSearch",):
        return None
    return None


def parse_transcript(transcript_path, context_window=200_000):
    """Parse transcript for context usage AND tool call counts by role."""
    result = {
        "context": None,
        "role_counts": {},
        "total_tools": 0,
    }

    if not transcript_path or not os.path.exists(transcript_path):
        return result

    try:
        with open(transcript_path, "r", encoding="utf-8", errors="replace") as f:
            lines = f.readlines()
    except (FileNotFoundError, PermissionError):
        return result

    # Count ALL tool calls across the full transcript
    role_counts = {}
    total_tools = 0

    for line in lines:
        try:
            data = json.loads(line.strip())
            if data.get("type") == "assistant":
                message = data.get("message", {})
                content = message.get("content", [])
                for block in content:
                    if isinstance(block, dict) and block.get("type") == "tool_use":
                        tool_name = block.get("name", "")
                        role = classify_tool(tool_name)
                        if role:
                            role_counts[role] = role_counts.get(role, 0) + 1
                            total_tools += 1
        except (json.JSONDecodeError, KeyError, ValueError):
            continue

    result["role_counts"] = role_counts
    result["total_tools"] = total_tools

    # Parse context from recent lines (same as before)
    recent_lines = lines[-15:] if len(lines) > 15 else lines
    for line in reversed(recent_lines):
        try:
            data = json.loads(line.strip())
            if data.get("type") == "assistant":
                message = data.get("message", {})
                usage = message.get("usage", {})
                if usage:
                    input_tokens = usage.get("input_tokens", 0)
                    cache_read = usage.get("cache_read_input_tokens", 0)
                    cache_creation = usage.get("cache_creation_input_tokens", 0)
                    total_tokens = input_tokens + cache_read + cache_creation
                    if total_tokens > 0:
                        percent_used = min(100, (total_tokens / context_window) * 100)
                        result["context"] = {
                            "percent": percent_used,
                            "tokens": total_tokens,
                            "method": "usage",
                        }
                        break
            elif data.get("type") == "system_message":
                content = data.get("content", "")
                match = re.search(
                    r"Context left until auto-compact: (\d+)%", content
                )
                if match:
                    percent_left = int(match.group(1))
                    result["context"] = {
                        "percent": 100 - percent_left,
                        "warning": "auto-compact",
                        "method": "system",
                    }
                    break
                match = re.search(r"Context low \((\d+)% remaining\)", content)
                if match:
                    percent_left = int(match.group(1))
                    result["context"] = {
                        "percent": 100 - percent_left,
                        "warning": "low",
                        "method": "system",
                    }
                    break
        except (json.JSONDecodeError, KeyError, ValueError):
            continue

    return result


def get_context_display(context_info):
    """Generate context display with visual indicators."""
    if not context_info:
        return "🔵 ???"

    percent = context_info.get("percent", 0)
    warning = context_info.get("warning")

    # Color + icon only — the text labels ("COMPACT SOON", "HIGH", etc.)
    # stole too much statusline real estate. The color/icon carries the
    # signal fine; only the genuinely-terminal states ("AUTO-COMPACT!",
    # "LOW!") keep their text because those require immediate action.
    if percent >= 95:
        icon, color = "🚨", "\033[31;1m"
        alert = ""
    elif percent >= 90:
        icon, color = "🔴", "\033[31m"
        alert = ""
    elif percent >= 75:
        icon, color = "🟠", "\033[91m"
        alert = ""
    elif percent >= 50:
        icon, color = "🟡", "\033[33m"
        alert = ""
    else:
        icon, color = "🟢", "\033[32m"
        alert = ""

    if warning == "auto-compact":
        alert = "AUTO-COMPACT!"
    elif warning == "low":
        alert = "LOW!"

    segments = 6
    filled = int((percent / 100) * segments)
    bar = "▓" * filled + "░" * (segments - filled)

    reset = "\033[0m"
    alert_str = f" ⚠ {alert}" if alert else ""

    # An ASSUMED window renders with a trailing "?" — the percentage is only as good
    # as the window it was divided by, and the old code presented a guessed window
    # with exactly the same confidence as a known one. That silence WAS the bug: a
    # 5x-wrong window showed 100% at ~20% used and looked authoritative. If you see
    # "?", the denominator is an assumption, not a fact.
    assumed_str = "?" if context_info.get("window_assumed") else ""

    return f"{icon} {color}{percent:.0f}%{assumed_str} {bar}{alert_str}{reset}"


def get_people_display(role_counts, duration_ms):
    """Calculate and display people-equivalent metric."""
    if not role_counts or duration_ms <= 0:
        return ""

    hours = duration_ms / 3_600_000
    if hours <= 0:
        return ""

    reset = "\033[0m"
    total_people = 0.0
    role_abbrev = {
        "engineering": "eng",
        "research": "res",
        "ops": "ops",
        "knowledge": "kb",
        "content": "con",
    }

    for role, count in role_counts.items():
        baseline = ROLE_BASELINES.get(role, 5)
        # How many person-hours this work represents
        person_hours = count / baseline
        # How many people working in parallel for this session duration
        people = person_hours / hours
        total_people += people

    if total_people < 0.5:
        return ""

    # Color based on multiplier
    if total_people >= 8:
        color = "\033[94;1m"  # Bold bright blue — exceptional
    elif total_people >= 5:
        color = "\033[94m"    # Bright blue — strong
    elif total_people >= 3:
        color = "\033[36m"    # Cyan — good
    elif total_people >= 1.5:
        color = "\033[36m"    # Cyan — solid
    else:
        color = "\033[90m"    # Gray — warming up

    total_actions = sum(role_counts.values())
    return (
        f" \033[90m·{reset} "
        f"{color}👤 {total_people:.1f} people{reset}"
        f" \033[90m·{reset} "
        f"\033[36m⚡{total_actions} tasks{reset}"
    )


def get_directory_display(workspace_data):
    """Get directory display name."""
    current_dir = workspace_data.get("current_dir", "")
    project_dir = workspace_data.get("project_dir", "")
    if current_dir and project_dir:
        if current_dir.startswith(project_dir):
            rel_path = current_dir[len(project_dir):].lstrip("/")
            return rel_path or os.path.basename(project_dir)
        else:
            return os.path.basename(current_dir)
    elif project_dir:
        return os.path.basename(project_dir)
    elif current_dir:
        return os.path.basename(current_dir)
    else:
        return "unknown"


def load_monthly_tracker():
    """Load or initialize the monthly cost tracker."""
    current_month = datetime.now().strftime("%Y-%m")
    try:
        if os.path.exists(COST_TRACKER_FILE):
            with open(COST_TRACKER_FILE, "r", encoding="utf-8") as f:
                tracker = json.load(f)
            if tracker.get("month") != current_month:
                tracker = {
                    "month": current_month,
                    "total_cost": 0.0,
                    "session_costs": {},
                }
            return tracker
    except (json.JSONDecodeError, KeyError):
        pass
    return {"month": current_month, "total_cost": 0.0, "session_costs": {}}


def save_monthly_tracker(tracker):
    """Save the monthly cost tracker."""
    try:
        os.makedirs(os.path.dirname(COST_TRACKER_FILE), exist_ok=True)
        with open(COST_TRACKER_FILE, "w", encoding="utf-8") as f:
            json.dump(tracker, f, indent=2)
    except (PermissionError, OSError):
        pass


def get_cost_display(cost_data, transcript_path=""):
    """Get cost display: session cost · monthly total / plan."""
    if not cost_data:
        return ""

    session_cost = cost_data.get("total_cost_usd", 0)
    if session_cost <= 0:
        return ""

    # --- Update monthly tracker ---
    session_id = transcript_path or "unknown"
    tracker = load_monthly_tracker()
    session_costs = tracker.get("session_costs", {})

    old_cost = session_costs.get(session_id, 0.0)
    cost_diff = session_cost - old_cost

    if cost_diff > 0:
        tracker["total_cost"] = tracker.get("total_cost", 0.0) + cost_diff
        session_costs[session_id] = session_cost
        tracker["session_costs"] = session_costs
        save_monthly_tracker(tracker)

    monthly_total = tracker.get("total_cost", 0.0)

    # --- Session cost color ---
    if session_cost >= 0.50:
        sc = "\033[31m"
    elif session_cost >= 0.10:
        sc = "\033[33m"
    else:
        sc = "\033[32m"

    # --- Monthly total vs plan ---
    reset = "\033[0m"
    if monthly_total >= MONTHLY_PLAN_COST:
        savings = monthly_total - MONTHLY_PLAN_COST
        monthly_str = (
            f"\033[32;1m${monthly_total:.2f}{reset} / ${MONTHLY_PLAN_COST} "
            f"\033[32;1m🔥 +${savings:.2f} saved!{reset}"
        )
    elif monthly_total >= MONTHLY_PLAN_COST * 0.75:
        monthly_str = f"\033[33m${monthly_total:.2f}{reset} / ${MONTHLY_PLAN_COST}"
    elif monthly_total >= MONTHLY_PLAN_COST * 0.50:
        monthly_str = f"\033[32m${monthly_total:.2f}{reset} / ${MONTHLY_PLAN_COST}"
    else:
        monthly_str = f"\033[90m${monthly_total:.2f}{reset} / ${MONTHLY_PLAN_COST}"

    # --- Session duration ---
    duration_str = ""
    duration_ms = cost_data.get("total_duration_ms", 0)
    if duration_ms > 0:
        minutes = duration_ms / 60000
        if minutes < 1:
            duration_str = f" \033[90m·{reset} ⏱ {duration_ms // 1000}s"
        else:
            duration_str = f" \033[90m·{reset} ⏱ {minutes:.0f}m"

    return (
        f" \033[90m|{reset} "
        f"{sc}💰 ${session_cost:.2f} session{reset}"
        f" \033[90m·{reset} {monthly_str}"
        f"{duration_str}"
    )


def get_rate_limit_display(rate_limits):
    """Display 5-hour and 7-day rate limit usage with color coding."""
    if not rate_limits:
        return ""

    reset = "\033[0m"
    parts = []

    for key, label in [("five_hour", "5h"), ("seven_day", "7d")]:
        period = rate_limits.get(key, {})
        pct = period.get("used_percentage", 0)
        resets_at = period.get("resets_at")

        if pct <= 0:
            continue

        # Color: green → yellow → red
        if pct >= 90:
            color = "\033[31m"
        elif pct >= 70:
            color = "\033[33m"
        else:
            color = "\033[32m"

        # Reset time
        reset_str = ""
        if resets_at:
            try:
                reset_time = datetime.fromtimestamp(resets_at)
                now = datetime.now()
                diff = reset_time - now
                mins = int(diff.total_seconds() / 60)
                if mins > 0:
                    if mins >= 60:
                        reset_str = f" ↻{mins // 60}h{mins % 60:02d}m"
                    else:
                        reset_str = f" ↻{mins}m"
            except (OSError, ValueError):
                pass

        parts.append(f"{color}{label}:{pct:.0f}%{reset_str}{reset}")

    if not parts:
        return ""

    return f" \033[90m|{reset} ⚡ " + f" \033[90m·{reset} ".join(parts)


_ACCOUNT_ALIASES = None


def _account_aliases():
    """Operator-declared short names for Anthropic accounts, from _accounts.py.

    Returns {email: alias}. Optional: an account without one falls back to the
    email's local-part. This exists because two accounts can share a local-part
    (same person, two providers), which made the bare local-part ambiguous in the
    bar. Imported here, not at the top: most refreshes never need it twice."""
    global _ACCOUNT_ALIASES
    if _ACCOUNT_ALIASES is not None:
        return _ACCOUNT_ALIASES
    aliases = {}
    try:
        sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
        import _accounts
        aliases = _accounts.aliases()
    except Exception:
        pass
    _ACCOUNT_ALIASES = aliases
    return aliases


def _account_label(email):
    """The account's alias if declared, else the local-part (before @)."""
    if not email:
        return "?"
    return _account_aliases().get(email) or email.split("@")[0]


def get_account_display():
    """Show the active Anthropic account so you can tell at a glance which
    one you're on after an auto-swap. Uses the operator's alias
    when declared (two accounts can share a local-part), else the local-part.
    Cheap — reads .claude.json once per statusline refresh; the account
    list once per process."""
    try:
        # A token-launched session (CLAUDE_CODE_OAUTH_TOKEN) is not on the seat
        # .claude.json names. Whoever launches it names the account in
        # AIOS_ACCOUNT_EMAIL; without that, say "token" rather than show the
        # seat -- the one answer that is certainly wrong for this session.
        if os.environ.get("CLAUDE_CODE_OAUTH_TOKEN"):
            email = os.environ.get("AIOS_ACCOUNT_EMAIL", "").strip()
            if not email:
                return " \033[90m|\033[0m \033[33m👤 token?\033[0m"
        else:
            with open(claude_json_path(), encoding="utf-8") as f:
                d = json.load(f)
            email = d.get("oauthAccount", {}).get("emailAddress", "")
            # Two accounts with one email are told apart by their key (#322), which is
            # what the aliases are filed under.
            try:
                sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
                import _accounts
                email = _accounts.seat_key(d.get("oauthAccount", {})) or email
            except Exception:
                pass
        if not email:
            return ""
        label = _account_label(email)
        return f" \033[90m|\033[0m \033[36m👤 {label}\033[0m"
    except Exception:
        return ""


SWAP_BANNER_TTL_SECS = 180  # 3 min — empirically (2026-05-28) sessions
# auto-transition to the new account within ~30s via Keychain re-read on the
# next token refresh (README Lesson #4's "~1h" was overly pessimistic). The
# banner is purely informational at this point — 3 min is enough for the
# operator to notice the rotation; longer is residual visual noise.


def get_swap_banner():
    """Minimal in-session banner — 'swap happened, here's from→to' — shown
    for SWAP_BANNER_TTL_SECS after the autopilot rotates accounts. No action
    prescription: the running session auto-transitions to the new account on
    its next API turn (Keychain re-read), so there's nothing for the operator
    to do. The marker is written by _watch.py after a successful swap; this
    renderer reads it on every statusLine refresh."""
    # The banner announces a SEAT swap. A token session did not change
    # account, so showing it there would report something that did not happen.
    if os.environ.get("CLAUDE_CODE_OAUTH_TOKEN"):
        return ""
    try:
        # The marker follows the config dir. The old ~/.claude spot is read too:
        # an installed Glass (manual swap) and a framework from before this
        # change write it there whatever CLAUDE_CONFIG_DIR says. The newer wins.
        # With the variable unset both names are the same file. A marker dated in
        # the future (another clock) is skipped, so it cannot hide the other one.
        m, ts, now = None, 0, time.time()
        for p in dict.fromkeys((swap_marker_path(), legacy_swap_marker_path())):
            try:
                with open(p, encoding="utf-8") as f:
                    cand = json.load(f)
                cts = cand.get("ts", 0) if isinstance(cand, dict) else 0
            except (OSError, ValueError):
                continue
            if isinstance(cts, (int, float)) and ts < cts <= now:
                m, ts = cand, cts
        if not ts:
            return ""
        age = int(now - ts)
        if age < 0 or age > SWAP_BANNER_TTL_SECS:
            return ""
        from_local = _account_label(m.get("from"))
        to_local = _account_label(m.get("to"))
        return (
            f"\033[31;1m🔄 {from_local}→{to_local}\033[0m "
            f"\033[90m|\033[0m "
        )
    except Exception:
        return ""


# Effort levels Claude Code documents for the payload's `effort.level`. Anything else is
# rendered as nothing: this runs on every prompt, and a field we do not recognise must
# not put text on the line that nobody can act on.
EFFORT_LEVELS = ("low", "medium", "high", "xhigh", "max")

# Shown dim at the END of the line, so a pane too narrow for it loses these first.
# `\` then Enter is the new line Claude Code accepts in every terminal. Shift+Enter needs
# terminal setup, and Ctrl+J is taken by VS Code-family editors on Windows and Linux (it
# toggles the panel), which is where Glass runs.
KEY_HINTS = "\\⏎ new line · esc interrupt"


def get_defenses_display():
    """The defense level as a badge (#346): nothing on Standard. Read by hooks/install/defenses.py from the
    live settings, never from a note of what was set; any failure shows nothing rather than a wrong level."""
    try:
        import importlib.util
        p = os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "install", "defenses.py")
        spec = importlib.util.spec_from_file_location("aios_defenses", p)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        # Set only by a protected session's own settings file, which no other session loads. The computer's
        # level is not this session's, so it is not shown here.
        if os.environ.get("AIOS_PROTECTED_SESSION") == "1":
            return " \033[92m🛡 protected\033[0m" if mod.protected_in_force() else " \033[93m⚠ protection changed: close this session\033[0m"
        level = mod.quick_level()
        since = (mod.load_quiet(mod.UPDATE_MARK) or {}).get("at", "") if level == "lowered" else ""
    except Exception:
        return ""
    if level == "lowered":
        return " \033[93m⚠ lowered for an update%s\033[0m" % (" since " + since if since else "")
    return {"raised": " \033[92m🛡 raised\033[0m", "custom": " \033[93m🛡 custom\033[0m",
            "lowered": " \033[93m⚠ lowered for an update\033[0m"}.get(level, "")


def get_effort_display(data):
    """` · high` when the payload carries a known `effort.level`, else "".

    The field is absent when the model does not support effort, and then the model
    renders alone, exactly as before: never an invented level.
    """
    effort = data.get("effort")
    level = effort.get("level") if isinstance(effort, dict) else None
    return f" · {level}" if level in EFFORT_LEVELS else ""


def main():
    # Force UTF-8 stdout so emoji render on Windows (where the default
    # console code page is cp1252 and json/print would crash on 📁🌿🟢).
    # Safe on macOS/Linux where stdout is already UTF-8.
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass

    try:
        # Feed the rate-limit cache from this same process (#292): the App, Glass and the quota
        # autopilot read it, and a second program per render was what made Windows lag. The seat
        # generation is read BEFORE the payload, so a sample that straddles a swap is discarded.
        _cache, gen = None, None
        try:
            sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
            import _cache
            gen = _cache.current_gen()
        except Exception:
            _cache = None
        raw = sys.stdin.read()
        if _cache is not None:
            try:
                _cache.update(raw, gen)
            except Exception:
                pass
        data = json.loads(raw)
        model_name = data.get("model", {}).get("display_name", "Claude")
        workspace = data.get("workspace", {})
        transcript_path = data.get("transcript_path", "")
        cost_data = data.get("cost", {})
        rate_limits = data.get("rate_limits", {})
        duration_ms = cost_data.get("total_duration_ms", 0) if cost_data else 0

        context_window, window_assumed = resolve_context_window(data)
        parsed = parse_transcript(transcript_path, context_window)

        context_info = parsed["context"]
        # The payload's own `used_percentage` is pre-calculated by the CLI against the
        # real window — authoritative when present, so it wins over our transcript
        # arithmetic. It is null before the first API response; only then do we fall
        # back to what parse_transcript computed.
        cw_payload = data.get("context_window") or {}
        used_pct = cw_payload.get("used_percentage")
        if isinstance(used_pct, (int, float)) and context_info:
            context_info["percent"] = float(used_pct)
            context_info["method"] = "payload"
            total_in = cw_payload.get("total_input_tokens")
            if isinstance(total_in, (int, float)) and total_in > 0:
                context_info["tokens"] = int(total_in)
        # Surface an assumed window instead of presenting a guess as a fact.
        if window_assumed and context_info:
            context_info["window_assumed"] = True
        context_display = get_context_display(context_info)
        people_display = get_people_display(parsed["role_counts"], duration_ms)
        directory = get_directory_display(workspace)
        # cost_display = get_cost_display(cost_data, transcript_path)
        rate_display = get_rate_limit_display(rate_limits)
        account_display = get_account_display()
        swap_banner = get_swap_banner()
        git_status = get_git_status()

        # Shorten model name: "Opus 4.6 (1M context)" → "Opus 4.6 (1M)"
        model_name = model_name.replace(" context", "") + get_effort_display(data)

        # Model color based on context usage
        if context_info:
            percent = context_info.get("percent", 0)
            if percent >= 90:
                model_color = "\033[31m"
            elif percent >= 75:
                model_color = "\033[33m"
            else:
                model_color = "\033[32m"
            model_display = f"{model_color}[{model_name}]\033[0m"
        else:
            model_display = f"\033[94m[{model_name}]\033[0m"

        shield = get_defenses_display()
        # First in a protected session: a pane cuts the line on the right, and this is what must stay visible there.
        protected = os.environ.get("AIOS_PROTECTED_SESSION") == "1"
        status_line = (
            f"{shield.strip() + ' ' if protected and shield else ''}"
            f"{swap_banner}"  # empty when no recent swap; prominent red banner for SWAP_BANNER_TTL_SECS after
            f"{model_display} "
            f"\033[93m📁 {directory}\033[0m"
            f"{git_status} "
            f"\033[90m|\033[0m {context_display}"
            # f"{people_display}"  # people-equivalent metric hidden — enable if you want it back
            f"{rate_display}"
            f"{account_display}"
            f"{'' if protected else shield}"
            f" \033[90m|\033[0m \033[2m{KEY_HINTS}\033[0m"
        )

        print(status_line)

    except Exception as e:
        print(
            f"\033[94m[Claude]\033[0m \033[93m📁 {os.path.basename(os.getcwd())}\033[0m "
            f"\033[31m[Error: {str(e)[:20]}]\033[0m"
        )


if __name__ == "__main__":
    main()
