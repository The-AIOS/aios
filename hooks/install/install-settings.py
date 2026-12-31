#!/usr/bin/env python3
"""install-settings.py — wire the universal hooks into ~/.claude/settings.json, in plain language.

WHY. Setup used to have the session edit ~/.claude/settings.json with its file-edit tool, so a new
operator was asked to approve a wall of JSON they could not read, at the moment they trust the
system least. The hooks are the same; what changes is the approval. This merges them for you,
keeps every key you already have, shows in one line per hook what each one does for you, and asks
for one yes (a command, not a JSON diff).

WHAT IT WIRES (SETUP §10 is the reference; tests/install-settings.test.sh keeps the two in step):
  A  the clock            -- every message carries the real date and time
  B  the status line      -- context and quota display; feeds the quota autopilot's cache
  C  the venture guard    -- only once a company is mounted (a ventures/*/.{v}-sync marker exists)
  D  provenance           -- labels text you did not write (email, chat, docs, web, inbox prompts)
  E  the floor at start   -- a compact context floor delivered to every new session
  F  the model-switch log -- one line whenever a session's model changes under it
  S  secret redaction     -- a value shaped like a token or key in a tool's output is replaced before
                             the session sees it (#356)
  R  transcript retention -- keep session transcripts for 10 years instead of Claude Code's 30 days
     (set only when the file has no cleanupPeriodDays; an operator's own value is never changed)
  V  the avatar           -- the App's card shows what your primary session is doing. Only on a computer
     where someone turned a face on (~/.aios/avatar.json, written by hooks/avatar/avatar-setup.py)

USAGE
  install-settings.py              show what would change (default: changes nothing)
  install-settings.py --apply      back up settings.json, merge, write, read back and verify
  --scope global|project           where the hooks go (#358). global (the default): ~/.claude/settings.json,
                                   so they run in every Claude session. project: the AIOS folder's own
                                   .claude/settings.json, so they run only in sessions started there; the
                                   AIOS hooks already in the global file are removed from it (backed up first),
                                   and R is left to the global file, because retention is machine-wide.
                                   Without --scope, USER.md's "Where AIOS runs" setting decides.
  --avatar on|off                  only V: add its four hooks, or take them out, and touch nothing else
  --view focus|default             only the view sessions start in (#373): focus hides the steps between a
                                   question and its answer. A view already set is left alone.

Merge rules: a hook already present (matched by its script, however it is spelled) is left alone;
an existing statusLine is kept (the summary says so, because hook B feeds the usage cache), except the
exact two-program form AIOS itself wrote before #292, which becomes the one-program form ("~ update B");
every other key in the file is kept byte for byte in meaning. A symlinked settings.json stays a
link: the file it points to is backed up and updated. Exit 0 ok · 1 the file is not valid JSON, or is
JSON of a shape this cannot merge into (e.g. "statusLine": null, a hooks event that is not a list),
or could not be written -- nothing written, no backup left · 2 the write could not be verified (the
backup is named).
"""
import argparse
import datetime
import glob
import json
import os
import re
import shutil
import subprocess
import sys

if sys.platform == "win32":
    # newline: a shell step compares these lines, and a text stdout here would end each one with CRLF (#644).
    sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    sys.stderr.reconfigure(encoding="utf-8")

# This file's own location: the real file when it is a symlink, otherwise the path as given, so a symlinked ~/aios keeps its spelling (#464).
HERE = os.path.dirname(os.path.realpath(__file__) if os.path.islink(__file__) else os.path.abspath(__file__))
ROOT = os.environ.get("AIOS_ROOT") or os.path.dirname(os.path.dirname(HERE))  # hooks/install/ -> root
# Every connector, not a list of known ones (#349): provenance.py labels any mcp__ result that is not
# a write, so the hook has to run for all of them. A list here meant a new connector's text was never
# even seen by the hook.
PROVENANCE_MATCHER = "mcp__.*|WebFetch|WebSearch"
# Hook S's guard (#356): a write that would put a redaction placeholder back on disk is refused.
GUARD_MATCHER = "Write|Edit|MultiEdit|NotebookEdit"
# #350: a note written by a session that read outside content is stamped (PostToolUse) and a write into
# context/observed/ by such a session asks first (PreToolUse); a stamped note is labelled when read.
STAMP_MATCHER = "Write|Edit|MultiEdit"
# The matchers AIOS itself wrote before that, and only those, are widened in place (`~ widen D`).
# Any other value is the operator's own choice and is left as it is, with a note.
OLD_PROVENANCE_MATCHERS = {
    "mcp__forum__.*|mcp__google-workspace__.*|mcp__claude_ai_.*|mcp__slack__.*|"
    "mcp__atlassian__.*|mcp__claude-in-chrome__.*|mcp__notebooklm.*|WebFetch|WebSearch",
    "mcp__forum__.*|mcp__google-workspace__.*|mcp__claude_ai_Gmail__.*|mcp__claude_ai_Google_Drive__.*|"
    "mcp__claude_ai_Slack__.*|mcp__slack__.*|mcp__claude_ai_Microsoft_365__.*|mcp__atlassian__.*|WebFetch|WebSearch",
}


def windows_python():
    if os.environ.get("AIOS_WIN_PYTHON"):  # tests, or an operator who knows better than the probe
        return os.environ["AIOS_WIN_PYTHON"]
    for cand in (["python3"], ["python"], ["py", "-3"]):
        try:
            if subprocess.run(cand + ["-c", ""], capture_output=True, timeout=20).returncode == 0:
                return " ".join(cand)
        except (OSError, subprocess.TimeoutExpired):
            continue
    return "python"


# A hook command that names a missing file must be a no-op, never a block. Claude Code reads exit 2
# from a hook as BLOCK, and `python3 missing.py` exits 2 ("can't open file") -- so when ~/aios moves,
# is renamed, or a release renames a hook, every prompt and every tool call is refused, including in
# the session that could repair it. `[ ! -f FILE ] || CMD` exits 0 when FILE is missing and CMD's own
# code when it is present, so a hook that means to block still can. Hook commands run through a POSIX
# shell on every platform (Git Bash on Windows), so one form serves both.
SCRIPT = re.compile(r'("[^"]*?hooks/[^"]+?\.(?:py|sh|ps1)"|[^\s"\']*hooks/[^\s"\']+?\.(?:py|sh|ps1))')
GUARDED = re.compile(r"^\s*\[\s+!\s+-f\s")


def guard(cmd):
    """`[ ! -f <script> ] || <cmd>`, using the script path exactly as the command spells it."""
    if GUARDED.match(cmd):
        return cmd
    m = SCRIPT.search(cmd)
    return "[ ! -f %s ] || %s" % (m.group(1), cmd) if m else cmd


# The guard's price (#334): a hook whose file is gone is skipped without a word, so nothing says it
# stopped running. These two checks are what says it: once for the whole install when ~/aios does not
# lead here (every hook is written as ~/aios/hooks/..., so a clone elsewhere with no link loses them
# all), and once per guarded hook whose file is missing.
GUARDED_PATH = re.compile(r'''^\s*\[\s+!\s+-f\s+(?:"([^"]+)"|'([^']+)'|([^\s"']+))\s+\]''')
CONTROL = re.compile(r"[\x00-\x1f\x7f]")
HOME_VAR = re.compile(r"^\$(?:HOME|\{HOME\})(?=/|$)")


def guarded_file(cmd):
    """The file a guarded command tests, as its shell would see it; None when it is unguarded or
    this process cannot know (another variable, a relative path, a control character)."""
    m = GUARDED_PATH.match(cmd)
    if not m:
        return None
    dq, sq, bare = m.groups()
    p = dq or sq or bare
    if CONTROL.search(p):
        return None   # never print text a settings file chose as if it were the installer's own line
    if sq is None:   # $HOME expands unquoted and inside double quotes, never inside single
        p = HOME_VAR.sub(lambda _: os.path.expanduser("~").replace("\\", "/"), p)
    if "$" in p or "%" in p:
        return None
    if bare is not None:
        if re.search(r"[*?\[\\]", p):
            return None            # the shell globs or unescapes it first; this process cannot follow
        p = os.path.expanduser(p)  # the shell expands ~ only when it is unquoted
    elif p.startswith("~"):
        return p                   # a quoted ~ stays literal, so the hook's test fails: it is skipped
    if sys.platform == "win32" and re.match(r"^/[a-zA-Z]/", p):
        return None                # a Git Bash drive path (/c/...): Python would read it on the current drive
    return p if os.path.isabs(p) else None


# The ~/aios link itself, inspected read-only to report where it leads (#334). Never used as the
# framework's root: ROOT self-locates from this file, and nothing is created at this path.
HOME_LINK = os.path.join(os.path.expanduser("~"), "aios")

# USER.md § Settings records where the operator wants AIOS to run (#358), so every later run of this
# installer, /aios:update's included, keeps the choice without being told again.
SCOPE_LINE = re.compile(r"^-\s*\*\*Where AIOS runs:\*\*\s*(.*)$", re.M)


def recorded_scope(root):
    """'project' when USER.md says the AIOS folder only, else 'global' (no file, no line, anything else)."""
    try:
        with open(os.path.join(root, "USER.md"), encoding="utf-8") as f:
            m = SCOPE_LINE.search(f.read())
    except OSError:
        return "global"
    return "project" if m and re.match(r"(`|\*)*\s*AIOS folder only", m.group(1), re.I) else "global"


def ours_in(cmd):
    """True when a command runs a file in THIS framework's hooks/ folder (any spelling of its root)."""
    return any(_ours(cmd, m.start()) for m in re.finditer(r"hooks[/\\]", cmd))


def aios_entries(settings, wanted):
    """[(event, group, hook)] for every hook in `settings` that is one AIOS wires and runs from this
    framework. Anything else, an operator's own hook of the same name included, is not listed."""
    found = []
    for event, groups in (settings.get("hooks") or {}).items():
        for group in groups if isinstance(groups, list) else []:
            for hk in (group.get("hooks", []) or []) if isinstance(group, dict) else []:
                if isinstance(hk, dict):
                    cmd = str(hk.get("command", ""))
                    if signature(cmd) in wanted and ours_in(cmd):
                        found.append((event, group, hk))
    return found


def ours_status(settings):
    st = settings.get("statusLine")
    cmd = str(st.get("command", "")) if isinstance(st, dict) else ""
    return "context-monitor.py" in cmd and ours_in(cmd)


def write_json(real, data):
    """Back up `real` (when it exists), write `data` atomically keeping its mode; returns the backup path.
    Raises OSError with nothing left behind."""
    backup = None
    tmp = real + ".aios-tmp"
    try:
        os.makedirs(os.path.dirname(real), exist_ok=True)
        if os.path.exists(real):
            backup = real + ".bak-aios-" + datetime.datetime.now().strftime("%Y%m%d%H%M%S")
            os.close(os.open(backup, os.O_WRONLY | os.O_CREAT, 0o600))    # owner-only while it is copied; copy2 sets its mode
            shutil.copy2(real, backup)
        # Keep the file's permissions: settings.json can hold tokens and is often 0600. A temp file is
        # created with the default umask (typically 0644), so without this the replace would loosen it.
        mode = (os.stat(real).st_mode & 0o777) if os.path.exists(real) else 0o600
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
            f.write("\n")
        os.chmod(tmp, mode)
        os.replace(tmp, real)
    except OSError:
        for leftover in (tmp, backup):
            if leftover and os.path.exists(leftover):
                os.remove(leftover)
        raise
    return backup


def home_link_problem(root):
    """What the hooks will do given where ~/aios leads, or None when it leads to this framework.
    Missing: every hook is skipped. Another copy of the framework: the hooks run that copy, not this
    one (a dev checkout beside the installed vault). Anything else: skipped, as when it is missing."""
    home = HOME_LINK
    if not os.path.exists(home):
        if os.path.lexists(home):
            return "skip", "~/aios is a link to %s, which no longer exists" % os.readlink(home)
        return "skip", "~/aios does not exist"
    there = os.path.realpath(home)
    if there == os.path.realpath(root):
        return None
    if os.path.isfile(os.path.join(there, "hooks", "context", "floor-at-start.py")):
        return "other", "~/aios leads to another copy of AIOS (%s)" % there
    return "skip", "~/aios leads to %s, which holds no AIOS hooks" % there


AVATAR_MOODS = (("UserPromptSubmit", "thinking"), ("PreToolUse", "working"), ("Stop", "waiting"),
                ("Notification", "notify"))


def avatar_on():
    """True when someone turned a face on, on THIS computer. The vault travels between computers and the
    pictures in it stay after a face is removed, so neither says anything about this one."""
    try:
        with open(os.path.join(os.path.expanduser("~"), ".aios", "avatar.json"), encoding="utf-8") as f:
            d = json.load(f)
    except (OSError, ValueError, RecursionError):
        return False
    return isinstance(d, dict) and d.get("on") is True


def plan(platform, root, venture_guard, avatar=False):
    """[(key, event, matcher, command, timeout, what it does)] in SETUP §10's exact command forms."""
    if platform == "windows":
        py = windows_python()
        r = root.replace("\\", "/")
        h = lambda s: '%s "%s/hooks/%s"' % (py, r, s)
        clock = 'powershell -NoProfile -ExecutionPolicy Bypass -File "%s/hooks/context/inject-datetime.ps1"' % r
        rows = [
            ("A", "UserPromptSubmit", None, clock, None),
            ("D", "UserPromptSubmit", None, h("context/provenance.py") + " --prompt", 10),
            ("D", "PreToolUse", "Write|Edit", h("context/bus_log.py") + " --hook", 10),
            ("D", "PostToolUse", PROVENANCE_MATCHER, h("context/provenance.py") + " --tool", 10),
            ("D", "PostToolUse", "Read", h("context/provenance.py") + " --read", 10),
            ("D", "PostToolUse", STAMP_MATCHER, h("context/provenance.py") + " --stamp", 10),
            ("D", "PreToolUse", STAMP_MATCHER, h("context/provenance.py") + " --gate", 10),
            ("E", "SessionStart", None, h("context/floor-at-start.py"), 60),
            ("F", "PostModelSwitch", None, h("pipeline/model-switch-log.py"), 10),
            ("G", "UserPromptSubmit", None, h("agents/suggest-agent-hint.py"), 5),
            ("S", "PostToolUse", None, h("security/redact-output.py"), 10),
            ("S", "PreToolUse", GUARD_MATCHER, h("security/redact-output.py") + " --guard", 10),
        ]
        if venture_guard:
            rows.append(("C", "PreToolUse", "Edit|Write|MultiEdit|NotebookEdit", h("context/guard-venture-mount.py"), 10))
        if avatar:
            rows += [("V", ev, None, h("avatar/avatar-board.py") + " hook " + mood, 5) for ev, mood in AVATAR_MOODS]
        # One program per render (#292): context-monitor.py also writes the rate-limit cache.
        status = '%s "%s/hooks/claude-identity/context-monitor.py"' % (py, r)
    else:
        rows = [
            ("A", "UserPromptSubmit", None, "bash ~/aios/hooks/context/inject-datetime.sh", None),
            ("D", "UserPromptSubmit", None, "python3 ~/aios/hooks/context/provenance.py --prompt", 10),
            ("D", "PreToolUse", "Write|Edit", "python3 ~/aios/hooks/context/bus_log.py --hook", 10),
            ("D", "PostToolUse", PROVENANCE_MATCHER, "python3 ~/aios/hooks/context/provenance.py --tool", 10),
            ("D", "PostToolUse", "Read", "python3 ~/aios/hooks/context/provenance.py --read", 10),
            ("D", "PostToolUse", STAMP_MATCHER, "python3 ~/aios/hooks/context/provenance.py --stamp", 10),
            ("D", "PreToolUse", STAMP_MATCHER, "python3 ~/aios/hooks/context/provenance.py --gate", 10),
            ("E", "SessionStart", None, "python3 ~/aios/hooks/context/floor-at-start.py", 60),
            ("F", "PostModelSwitch", None, "python3 ~/aios/hooks/pipeline/model-switch-log.py", 10),
            ("G", "UserPromptSubmit", None, "python3 ~/aios/hooks/agents/suggest-agent-hint.py", 5),
            ("S", "PostToolUse", None, "python3 ~/aios/hooks/security/redact-output.py", 10),
            ("S", "PreToolUse", GUARD_MATCHER, "python3 ~/aios/hooks/security/redact-output.py --guard", 10),
        ]
        if venture_guard:
            rows.append(("C", "PreToolUse", "Edit|Write|MultiEdit|NotebookEdit",
                         "python3 ~/aios/hooks/context/guard-venture-mount.py", 10))
        if avatar:
            rows += [("V", ev, None, "python3 ~/aios/hooks/avatar/avatar-board.py hook " + mood, 5)
                     for ev, mood in AVATAR_MOODS]
        status = "python3 $HOME/aios/hooks/claude-identity/context-monitor.py"
    rows = [(k, ev, mt, guard(cmd), to) for k, ev, mt, cmd, to in rows]
    return rows, guard(status)


WHAT = {
    "A": "the clock: every message you send carries the real date and time",
    "B": "the status line: context and quota at the bottom of the terminal; feeds the quota autopilot",
    "C": "the venture guard: stops edits to a company folder that is a synced copy",
    "D": ("provenance: marks text you did not write (email, chat, docs, the web, inbox prompts), and keeps "
          "that mark on notes saved from it"),
    "E": "the floor at start: each new session starts with your trust contract and recent learnings",
    "F": "the model-switch log: records when a session is moved to another model",
    "G": "agent hints: when a request clearly fits one of your agents, the session is pointed at it",
    "S": ("secret redaction: a token or key in what a tool returns is replaced before the session sees it, "
          "so it stays out of the conversation and its transcript"),
    "R": ("transcript retention: keep your session transcripts for 10 years. Claude Code deletes "
          "them after 30 days by default, silently, at every session start, so a long-running "
          "session you want to reopen or learn from is gone a month later"),
    "V": "your avatar: its card in the App shows what your primary session is doing",
}
RETENTION_DAYS = 3650


def old_status_forms(root):
    """The exact status lines AIOS wrote before #292, for this machine's root and the interpreters
    the installer itself would have written. Exact strings, not a pattern: a line the operator
    changed in any way (another interpreter, a fork's path) is theirs and is never replaced, and a
    root with spaces in it still matches."""
    r = root.replace("\\", "/")
    pys = {"python3", "python", "py -3"}
    if os.environ.get("AIOS_WIN_PYTHON"):
        pys.add(os.environ["AIOS_WIN_PYTHON"])
    forms = {"bash -c 'tee >($HOME/aios/hooks/claude-identity/claude-identity.sh cache > /dev/null) | "
             "python3 $HOME/aios/hooks/claude-identity/context-monitor.py'"}
    for py in pys:
        forms.add("bash -c 'tee >(\"%s/hooks/claude-identity/claude-identity.sh\" cache > /dev/null) | "
                  "%s \"%s/hooks/claude-identity/context-monitor.py\"'" % (r, py, r))
    return forms


OLD_ABS = re.compile(r"^bash -c 'tee >\((/\S+)/hooks/claude-identity/claude-identity\.sh cache > /dev/null\) \| "
                     r"(python3|python) (/\S+)/hooks/claude-identity/context-monitor\.py'$")


def upgraded_status(cur, root, new_form):
    """The one-program line that replaces `cur`, or None when `cur` is not a line AIOS wrote.
    Exact old forms take the standard replacement. The macOS/Linux form written by hand with an
    absolute, unquoted root also counts, but only when both paths are the same root and it
    resolves to this framework; the replacement then keeps that root, so it still runs."""
    if cur in old_status_forms(root):
        return new_form
    m = OLD_ABS.match(cur)
    if m and m.group(1) == m.group(3) and os.path.realpath(m.group(1)) == os.path.realpath(root):
        mon = "%s/hooks/claude-identity/context-monitor.py" % m.group(1)
        return "[ ! -f %s ] || %s %s" % (mon, m.group(2), mon)
    return None


AVATAR_HOOK = re.compile(r"""hooks[/\\]avatar[/\\]avatar-board\.py["']?\s+hook\s+([a-z]+)""")


def signature(cmd):
    """What identifies a hook regardless of how its interpreter or path is spelled."""
    m = AVATAR_HOOK.search(cmd)
    if m:
        return "avatar-board.py hook " + m.group(1)
    for key in ("inject-datetime", "floor-at-start.py", "model-switch-log.py", "guard-venture-mount.py",
                "bus_log.py", "provenance.py", "suggest-agent-hint.py", "redact-output.py"):
        if key in cmd:
            if key == "provenance.py":
                for flag in ("--prompt", "--tool", "--read", "--stamp", "--gate"):
                    if flag in cmd:
                        return key + " " + flag
                return key
            if key == "redact-output.py" and "--guard" in cmd:
                return key + " --guard"
            return key
    return cmd


# #309 grouped hooks/ by domain, and v0.8.24 removed the forwarding files left at the old top-level
# paths (#330). A hook still registered at an old path would be skipped by its [ ! -f ] guard with
# nothing said, so the old path is rewritten, keeping the operator's own interpreter, quoting and
# root: only the path segment changes.
MOVED = {"inject-datetime.sh": "context", "inject-datetime.ps1": "context", "provenance.py": "context",
         "bus_log.py": "context", "floor-at-start.py": "context", "guard-venture-mount.py": "context",
         "model-switch-log.py": "pipeline", "suggest-agent-hint.py": "agents"}
OLD_PATH = re.compile(r"(?<=[/\\])(hooks[/\\])(" + "|".join(re.escape(n) for n in MOVED) + r")(?=[\s\"';|&)<>]|$)")


def _ours(cmd, at):
    """True when the path holding the match at `at` is THIS framework's hooks/ folder: the text before
    `hooks/` (back to a space or quote), with ~ and $HOME expanded, resolves to ROOT. An operator's own
    ~/.claude/hooks/provenance.py, or any other tree's hooks/, is never touched."""
    # Candidate starts: the nearest space or quote (an unquoted path), and the nearest opening quote of
    # either kind (a quoted root with spaces, C:/Users/John Smith/aios). Any one resolving to ROOT wins,
    # so nested quotes or a stray apostrophe earlier in the command do not hide this framework's path.
    starts = set()
    s = at
    while s > 0 and cmd[s - 1] not in " \t\"'":
        s -= 1
    starts.add(s)
    for q in "\"'":
        i = cmd.rfind(q, 0, at)
        if i >= 0:
            starts.add(i + 1)
    for start in starts:
        root = cmd[start:at].rstrip("/\\")
        for home in ("${HOME}", "$HOME"):
            if root.startswith(home):
                root = "~" + root[len(home):]
        if root and os.path.realpath(os.path.expanduser(root)) == os.path.realpath(ROOT):
            return True
    return False


def moved(cmd):
    """The command with every old top-level path of THIS framework's hooks moved to its folder, or None."""
    new = OLD_PATH.sub(lambda m: (m.group(1) + MOVED[m.group(2)] + m.group(1)[-1] + m.group(2))
                       if _ours(cmd, m.start()) else m.group(0), cmd)
    return new if new != cmd else None


def present(settings, event, cmd):
    want = signature(cmd)
    for group in (settings.get("hooks") or {}).get(event, []) or []:
        for hk in group.get("hooks", []) or []:
            if signature(str(hk.get("command", ""))) == want:
                return True
    return False


def shape_problem(settings, events):
    """Plain words for the first part of the file this cannot merge into, or None. Checked before
    anything is written, so a surprise shape exits 1 with no backup and no partial write."""
    if not isinstance(settings, dict):
        return "a top-level %s where an object ({...}) is expected" % type(settings).__name__
    if "statusLine" in settings and not isinstance(settings["statusLine"], dict):
        return '"statusLine" set to %s where an object is expected' % json.dumps(settings["statusLine"])
    if "hooks" not in settings:
        return None
    hooks = settings["hooks"]
    if not isinstance(hooks, dict):
        return '"hooks" set to %s where an object is expected' % json.dumps(hooks)
    for ev in events:
        if ev not in hooks:
            continue
        if not isinstance(hooks[ev], list):
            return '"hooks" -> "%s" set to %s where a list is expected' % (ev, json.dumps(hooks[ev]))
        for group in hooks[ev]:
            if not isinstance(group, dict) or not isinstance(group.get("hooks", []), list) \
                    or not all(isinstance(hk, dict) for hk in group.get("hooks", [])):
                return '"hooks" -> "%s" holding an entry that is not {"hooks": [{...}]}' % ev
    return None


def drop_hooks(settings, entries):
    """Take `entries` (from aios_entries) out of `settings`, and every group, event and "hooks" key that
    leaves empty, so a file ends as it was before they were added."""
    drop = {id(hk) for _, _, hk in entries}
    events = {event for event, _, _ in entries}
    hooks = settings.get("hooks") or {}
    for event in events:
        kept = []
        for group in hooks[event]:
            if isinstance(group, dict) and isinstance(group.get("hooks"), list):
                before = len(group["hooks"])
                group["hooks"] = [hk for hk in group["hooks"] if id(hk) not in drop]
                if before and not group["hooks"]:
                    continue
            kept.append(group)
        if kept:
            hooks[event] = kept
        else:
            del hooks[event]
    if events and not hooks:
        del settings["hooks"]


def load(path):
    """(settings, problem in words). A missing or empty file is {}."""
    try:
        with open(path, encoding="utf-8") as f:
            raw = f.read()
        return (json.loads(raw) if raw.strip() else {}), None
    except FileNotFoundError:
        return {}, None
    except ValueError as e:
        return None, "is not valid JSON (%s)" % e
    except OSError as e:
        return None, "could not be read (%s)" % (e.strerror or e)


def avatar_only(turn_on, apply, platform, paths):
    """V alone: its hooks go into the first of `paths`, or come out of all of them. Same backup, merge
    and read-back as the full run; nothing else in the file is looked at or changed."""
    rows = [r for r in plan(platform, ROOT, False, True)[0] if r[0] == "V"]
    wanted = {signature(cmd) for _, _, _, cmd, _ in rows}
    todo = []
    for path in paths[:1] if turn_on else paths:
        real = os.path.realpath(path)
        settings, problem = load(real)
        problem = problem or shape_problem(settings, {ev for _, ev, _, _, _ in rows})
        if problem:
            print("%s: %s. Nothing was changed." % (path, problem))
            return 1
        if turn_on:
            adds = [r for r in rows if not present(settings, r[1], r[3])]
            for _, event, _, cmd, timeout in adds:
                settings.setdefault("hooks", {}).setdefault(event, []).append(
                    {"hooks": [{"type": "command", "command": cmd, "timeout": timeout}]})
            n = len(adds)
        else:
            entries = aios_entries(settings, wanted)
            drop_hooks(settings, entries)
            n = len(entries)
        if n:
            print("Claude Code settings: %s\n  %s V  %s" % (path, "+ add   " if turn_on else "- remove", WHAT["V"]))
            todo.append((path, real, settings))
    if not todo:
        print("The avatar's hooks are already %s. Nothing to change." % ("there" if turn_on else "gone"))
        return 0
    if not apply:
        print("Nothing written yet. To make this change: %s --avatar %s --apply" % (
            os.path.basename(sys.argv[0]), "on" if turn_on else "off"))
        return 0
    for path, real, settings in todo:
        try:
            backup = write_json(real, settings)
        except OSError as e:
            print("%s could not be written (%s). Nothing in it was changed." % (path, e.strerror or e))
            return 1
        if load(real)[0] != settings:
            print("Written, but the read-back was different. Your previous file is at: %s" % (backup or "(none)"))
            return 2
        print("Done." + ((" Your previous file is saved as %s." % backup) if backup else ""))
    return 0


def view_only(view, apply, path):
    """The transcript view sessions start in, and nothing else: `focus` hides the work between a question and
    its answer, for someone who chose plain words at setup (#373). `default` takes back only what this wrote.
    A view the person set themselves is theirs, and stays."""
    real = os.path.realpath(path)
    settings, problem = load(real)
    if problem or not isinstance(settings, dict):
        print("%s: %s. Nothing was changed." % (path, problem or "is not a settings object"))
        return 1
    now = settings.get("viewMode")
    if view == "focus" and now is not None or view == "default" and now != "focus":
        print("The view is already %s. Nothing to change." % (json.dumps(now) if now is not None else "Claude Code's own"))
        return 0
    print("Claude Code settings: %s\n  %s viewMode: focus" % (path, "+ add   " if view == "focus" else "- remove"))
    if not apply:
        print("Nothing written yet. To make this change: %s --view %s --apply" % (os.path.basename(sys.argv[0]), view))
        return 0
    if view == "focus":
        settings["viewMode"] = "focus"
    else:
        del settings["viewMode"]
    try:
        backup = write_json(real, settings)
    except OSError as e:
        print("%s could not be written (%s). Nothing in it was changed." % (path, e.strerror or e))
        return 1
    if load(real)[0] != settings:
        print("Written, but the read-back was different. Your previous file is at: %s" % (backup or "(none)"))
        return 2
    print("Done. New sessions start this way." + ((" Your previous file is saved as %s." % backup) if backup else ""))
    return 0


def main():
    ap = argparse.ArgumentParser(prog="install-settings.py")
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--platform", choices=["windows", "posix"])
    ap.add_argument("--settings")
    ap.add_argument("--scope", choices=["global", "project"])
    ap.add_argument("--avatar", choices=["on", "off"])
    ap.add_argument("--view", choices=["focus", "default"])
    a = ap.parse_args()
    platform = a.platform or ("windows" if sys.platform == "win32" else "posix")
    cfg = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
    scope = a.scope or recorded_scope(ROOT)
    global_path = os.path.abspath(os.path.join(cfg, "settings.json"))
    default = global_path if scope == "global" else os.path.join(ROOT, ".claude", "settings.json")
    # Absolute before anything else (a relative --settings used to fail after the backup existed),
    # and the link resolved: writing over a symlink would replace it with a plain file.
    path = os.path.abspath(os.path.expanduser(a.settings or default))
    if a.view:
        return view_only(a.view, a.apply, path)
    if a.avatar:
        others = [] if a.settings else [global_path, os.path.join(ROOT, ".claude", "settings.json")]
        return avatar_only(a.avatar == "on", a.apply, platform, [path] + [p for p in others if p != path])
    real = os.path.realpath(path)
    venture_guard = bool(glob.glob(os.path.join(ROOT, "vault", "00 - notes", "context", "ventures", "*", ".*-sync")))

    if os.path.exists(real):
        try:
            with open(real, encoding="utf-8") as f:
                raw = f.read()
            settings = json.loads(raw) if raw.strip() else {}
        except ValueError as e:
            print("settings.json is not valid JSON (%s). Nothing was changed; fix or move it first: %s" % (e, path))
            return 1
        except OSError as e:
            print("settings.json could not be read (%s). Nothing was changed: %s" % (e.strerror or e, path))
            return 1
    else:
        settings = {}

    rows, status = plan(platform, ROOT, venture_guard, avatar_on())
    problem = shape_problem(settings, {ev for _, ev, _, _, _ in rows})
    if problem:
        print("settings.json has %s, which this helper cannot merge into. Nothing was changed; fix that "
              "part by hand (SETUP §10 shows the shape) or move the file aside: %s" % (problem, path))
        return 1
    adds, keeps = [], []
    for key, event, matcher, cmd, timeout in rows:
        (keeps if present(settings, event, cmd) else adds).append((key, event, matcher, cmd, timeout))
    # Existing AIOS hooks registered before the guard (a bare `python3 .../hooks/X.py`): wrapped in
    # place, keeping the operator's own interpreter and path, so an update fixes installs it did not write.
    # Every hook AIOS can register, the venture guard included, even when this vault does not plan it.
    wanted = {signature(cmd): key for key, _, _, cmd, _ in plan(platform, ROOT, True, True)[0]}
    upgrades, moves = [], []
    for event, groups in (settings.get("hooks") or {}).items():
        for group in groups if isinstance(groups, list) else []:
            for hk in (group.get("hooks", []) or []) if isinstance(group, dict) else []:
                if not isinstance(hk, dict):
                    continue
                cmd = str(hk.get("command", ""))
                if signature(cmd) in wanted and not GUARDED.match(cmd) and guard(cmd) != cmd:
                    upgrades.append((wanted[signature(cmd)], hk))
                if signature(cmd) in wanted and moved(cmd):
                    moves.append((wanted[signature(cmd)], hk))
    # The provenance matcher: widen one AIOS wrote; leave the operator's own, and say so.
    prov = {signature(cmd) for key, ev, _, cmd, _ in plan(platform, ROOT, True)[0]
            if key == "D" and ev == "PostToolUse" and "--tool" in cmd}
    widens, prov_note = [], None
    for group in (settings.get("hooks") or {}).get("PostToolUse", []) or []:
        if not isinstance(group, dict):
            continue
        sigs = [signature(str(hk.get("command", ""))) for hk in (group.get("hooks") or []) if isinstance(hk, dict)]
        if not sigs or not any(sg in prov for sg in sigs):
            continue
        m = group.get("matcher")
        if m == PROVENANCE_MATCHER:
            continue
        if m in OLD_PROVENANCE_MATCHERS and all(sg in prov for sg in sigs):
            widens.append(group)
        else:
            prov_note = ("the provenance hook runs with a matcher of your own, so it is left as it is; "
                         "the AIOS one now covers every connector: %s" % PROVENANCE_MATCHER)
    status_add = "statusLine" not in settings
    status_note = None
    status_upgrade = None
    if not status_add:
        cur = str(settings["statusLine"].get("command", "")).strip()
        flat = cur.replace('"', "")
        # The form AIOS itself wrote before #292: bash + tee + claude-identity.sh cache + context-monitor.py,
        # two programs per render. Only those forms are ours to replace; anything else is the operator's.
        status_upgrade = upgraded_status(cur, ROOT, status)
        if status_upgrade:
            pass
        elif "claude-identity.sh cache" in flat and "context-monitor.py" in flat and "tee" in flat:
            status_note = ("your status line still runs two programs per refresh (tee + claude-identity.sh cache); "
                           "it is left as it is because it is not a form AIOS wrote. context-monitor.py now writes "
                           "the cache itself, so the one-program form in SETUP §10 does the same with less work")
        elif "claude-identity.sh cache" not in flat and "context-monitor.py" not in flat:
            status_note = ("you already have your own status line, so it is left as it is -- the usage cache the "
                           "App, Glass and the quota autopilot read is not fed until it also runs "
                           "hooks/claude-identity/context-monitor.py (SETUP §10)")

    # R: only when the key is absent. A value the operator chose, even a short one, is theirs.
    retention_add = "cleanupPeriodDays" not in settings and scope == "global"
    retention_note = None
    if scope == "project":
        retention_note = ("transcript retention is a machine-wide setting, so it stays where it is "
                          "(the global settings.json), never in the AIOS folder's own file")
    elif not retention_add:
        try:
            days = int(settings["cleanupPeriodDays"])
        except (TypeError, ValueError):
            days = None
        if days is not None and days < RETENTION_DAYS:
            retention_note = ("transcripts are kept %d days (your setting, left as it is); "
                              "/aios:housekeeping can archive throwaway runs instead of letting age delete everything" % days)

    # Project scope: the AIOS hooks and status line already in the global file still run in every
    # session, so they are removed from it. Only entries that run THIS framework's files; nothing else.
    global_real = os.path.realpath(global_path)
    g_settings, g_drop, g_status, g_problem = None, [], False, None
    if scope == "project" and global_real != real and os.path.exists(global_real):
        try:
            with open(global_real, encoding="utf-8") as f:
                raw = f.read()
            g_settings = json.loads(raw) if raw.strip() else {}
            if not isinstance(g_settings, dict):
                raise ValueError("not an object")
        except (OSError, ValueError) as e:
            g_settings, g_problem = None, "could not be read (%s), so nothing was removed from it" % e
        if g_settings is not None:
            g_drop = aios_entries(g_settings, wanted)
            g_status = ours_status(g_settings)

    print("Claude Code settings: %s%s" % (path, "  (the AIOS folder only)" if scope == "project" else ""))
    # Only on the platform this runs on (--platform for another cannot judge this machine's paths), and
    # only when some hook goes through ~/aios: Windows and absolute-root hooks name the install directly.
    will_status = [status] if status_add else [status_upgrade] if status_upgrade else [
        str(settings["statusLine"].get("command", ""))]
    via_home = [c for c in [cmd for _, _, _, cmd, _ in adds] + will_status + [
        str(hk.get("command", "")) for groups in (settings.get("hooks") or {}).values() if isinstance(groups, list)
        for group in groups if isinstance(group, dict) for hk in (group.get("hooks") or []) if isinstance(hk, dict)]
        if re.search(r"(~|\$HOME|\$\{HOME\})/aios/", c)]
    link = (home_link_problem(ROOT) if via_home and (platform == "windows") == (sys.platform == "win32")
            else None)
    if link and link[0] == "skip":
        aside = "move ~/aios aside, then " if os.path.lexists(HOME_LINK) else ""
        print("  ! link  %s, so every AIOS hook below is skipped without a word (the clock, provenance, "
              "the floor at start, agent hints, the status line). Fix: %sln -sn \"%s\" ~/aios "
              "(Windows: SETUP § Path portability), then start a new session." % (link[1], aside, ROOT))
    elif link:
        print("  ! note  %s: the hooks run that copy, not %s. Expected for a development checkout; "
              "otherwise point ~/aios here." % (link[1], ROOT))
    under_home = os.path.normpath(HOME_LINK) + os.sep
    moving = {id(hk) for _, hk in moves}
    missing = []
    for event, groups in (settings.get("hooks") or {}).items():
        if CONTROL.search(str(event)):
            continue   # a key, like a path, must never print text of its own
        for group in groups if isinstance(groups, list) else []:
            for hk in (group.get("hooks", []) or []) if isinstance(group, dict) else []:
                if not isinstance(hk, dict):
                    continue
                f = guarded_file(str(hk.get("command", "")))
                if f and id(hk) not in moving and not os.path.isfile(f) and not (link and link[0] == "skip" and os.path.normpath(f).startswith(under_home)):
                    missing.append((event, f))
    if not status_add and not status_upgrade:
        f = guarded_file(str(settings["statusLine"].get("command", "")))
        if f and not os.path.isfile(f) and not (link and link[0] == "skip" and os.path.normpath(f).startswith(under_home)):
            missing.append(("statusLine", f))
    for event, f in missing:
        print("  ! missing  %s  %s  this hook is being skipped%s" % (
            event, f, " (a quoted ~ is not expanded, so the shell looks for a folder named ~)" if f.startswith("~") else ""))
    shown = set()
    for key, *_ in adds:
        if key not in shown:
            print("  + add   %s  %s" % (key, WHAT[key])); shown.add(key)
    if status_add:
        print("  + add   B  %s" % WHAT["B"])
    for key, *_ in keeps:
        if key not in shown:
            print("  = keep  %s  already set up" % key); shown.add(key)
    if status_upgrade:
        print("  ~ update B  the status line becomes one program instead of two (less work per refresh; on Windows, no typing lag)")
    elif not status_add and not status_note:
        print("  = keep  B  already set up")
    if status_note:
        print("  ! note  B  " + status_note)
    for key in sorted({k for k, _ in upgrades}):
        print("  ~ guard %s  a missing hook file is skipped instead of blocking every prompt" % key)
    for key in sorted({k for k, _ in moves}):
        print("  ~ move  %s  its file moved into a folder in hooks/ (#309); the path is updated, nothing else" % key)
    if widens:
        print("  ~ widen D  provenance labels text from every connector, not only the ones AIOS knew by name (#349)")
    if prov_note:
        print("  ! note  D  " + prov_note)
    if not venture_guard:
        print("  - later C  the venture guard is added when you mount a company (/aios:company --mount)")
    if retention_add:
        print("  + set   R  %s" % WHAT["R"])
    elif retention_note:
        print("  ! note  R  " + retention_note)
    else:
        print("  = keep  R  already set up")
    print("  Everything else in the file is kept.")
    if g_drop or g_status:
        keys = sorted({wanted[signature(str(hk.get("command", "")))] for _, _, hk in g_drop} | ({"B"} if g_status else set()))
        print("In %s, which every Claude session reads:" % global_path)
        for key in keys:
            print("  - remove %s  it runs in every folder; from now on it runs only in the AIOS folder" % key)
        print("  Everything else in that file is kept, your own hooks included.")
    elif g_problem:
        print("  ! note  %s %s" % (global_path, g_problem))

    if not adds and not status_add and not status_upgrade and not upgrades and not moves and not widens \
            and not retention_add and not g_drop and not g_status:
        print("Nothing to change.")
        return 0
    if not a.apply:
        print("Nothing written yet. To make these changes: %s --apply%s" % (
            os.path.basename(sys.argv[0]), " --scope %s" % a.scope if a.scope else ""))
        return 0

    hooks = settings.setdefault("hooks", {})
    for key, event, matcher, cmd, timeout in adds:
        entry = {"type": "command", "command": cmd}
        if timeout:
            entry["timeout"] = timeout
        group = {"hooks": [entry]}
        if matcher:
            group = {"matcher": matcher, "hooks": [entry]}
        hooks.setdefault(event, []).append(group)
    if status_add:
        settings["statusLine"] = {"type": "command", "command": status}
    elif status_upgrade:
        settings["statusLine"]["command"] = status_upgrade
    for _, hk in upgrades:
        hk["command"] = guard(str(hk["command"]))
    for _, hk in moves:   # after the guard, so a freshly guarded old path moves too
        hk["command"] = moved(str(hk["command"])) or hk["command"]
    for group in widens:
        group["matcher"] = PROVENANCE_MATCHER
    if retention_add:
        settings["cleanupPeriodDays"] = RETENTION_DAYS

    try:
        backup = write_json(real, settings)
    except OSError as e:
        print("settings.json could not be written (%s). Nothing was changed: %s" % (e.strerror or e, path))
        return 1
    try:
        with open(real, encoding="utf-8") as f:
            back = json.load(f)
        ok = (all(present(back, ev, cmd) for _, ev, _, cmd, _ in rows) and "statusLine" in back
              and ("cleanupPeriodDays" in back or scope == "project")
              and not (widens and any(isinstance(g, dict) and g.get("matcher") in OLD_PROVENANCE_MATCHERS
                                      for g in (back.get("hooks") or {}).get("PostToolUse", []) or [])))
    except (OSError, ValueError):
        ok = False
    if not ok:
        print("Written, but the read-back did not show every hook. Your previous file is at: %s" % (backup or "(none)"))
        return 2
    # Only once the AIOS folder's own file is in place and verified: removing first could leave a
    # session with neither.
    if g_drop or g_status:
        drop_hooks(g_settings, g_drop)
        if g_status:
            del g_settings["statusLine"]
        try:
            g_backup = write_json(global_real, g_settings)
        except OSError as e:
            print("The AIOS folder's settings are written, but %s could not be changed (%s): its AIOS hooks "
                  "still run in every session. Nothing in it was changed." % (global_path, e.strerror or e))
            return 1
        print("Removed the AIOS hooks from %s; your previous file is saved as %s." % (global_path, g_backup))
    print("Done. " + (("Your previous file is saved as %s. " % backup) if backup else "")
          + "A new Claude session picks these up (hooks load at session start).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
