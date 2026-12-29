#!/usr/bin/env python3
"""defenses.py: how guarded this AIOS is, Standard or Raised, enforced by Claude Code's own settings (#346).

USAGE
  defenses.py --check [--json]          the level actually in force, read from the live settings; never writes, and is
                                        refused together with any option that does
  defenses.py --check --losses [--json] the same, plus what this person loses while Raised, looked up on this
                                        computer (defenses-losses.py); also only reads
  defenses.py --set raised [--yes]      raise it: without --yes, prints what would be tightened and exits 3
  defenses.py --set standard [--yes]    lower it: without --yes, prints what would be loosened and exits 3
  defenses.py --update-lower --yes      /aios:update only: lower for the update, remembering to come back
  defenses.py --update-restore          /aios:update only: back to Raised after the update, on every way out
  defenses.py --recover                 a session start or /today: re-raise after an update that died lowered
  defenses.py --update-adopt            /aios:update only: a new session takes over the update the marker names
  defenses.py --protected-session [--lang xx]   prepare ONE session for something the operator doesn't trust, and print
                                        where to start claude and with which flags, as one JSON line (the App reads it)
  defenses.py --protected-session --open        the same, then start it in this terminal
  defenses.py --emit                    print the settings Raised would merge into an empty file (tests, IT)

WHAT RAISED WRITES into ~/.claude/settings.json (merged, never replacing an operator's own rules):
  * the Bash sandbox on, with sandboxed commands allowed without a prompt (ask and deny rules still apply);
  * writes allowed to the session bus folders (~/.aios/spawn-inbox, ~/.aios/bus-payloads), nothing else extra;
  * writes DENIED to the folders whose code runs outside the sandbox: the AIOS's hooks/, mcps/, plugins/,
    .claude/, .git/hooks and .git/config. The file tools ask before editing them, and before editing the
    settings files and this switch's own ledger;
  * reads denied to the credential files the AIOS's connectors keep (SECURITY.md's uninstall list), the
    browser-login folder under mcps/, and the gh token;
  * ask first for connector tools that send, post, share or change who can see something;
  * a short deny list that catches common accidents (pipe-to-shell, rm -rf of / or ~, printing a token).
No github.com: under Raised, vault commits wait for a push from your own terminal.

THE LEDGER (~/.claude/aios-defenses.json, outside the vault) records exactly what --set raised added, so
--set standard removes that and nothing else. Without a ledger, the switch looks for its mark, a write
denied to one of the AIOS's own folders, which only Raised writes: with it, Standard removes the rules
Raised would have written, and says so; without it, the sandbox or a deny rule in the settings is the
operator's own, the level reads standard, and lowering removes nothing. A level is never claimed from the
ledger alone: --check derives it from the settings.

A PROTECTED SESSION is not a level: ~/.claude/settings.json and the ledger are never touched, so every other session keeps
its internet, connectors and updates. Its rules are Raised's, without the one host and the bus folders, plus reads denied to
the AIOS, the bus and past conversations. They live in a settings file of its own, outside the folder it works in. claude's
`--restricted` (2.1.248 or later) loads that file only: no other settings, hooks, CLAUDE.md, or project skills, so nothing a
stranger's project or an earlier session left in the folder speaks here, and the file tools can't leave it. `--tools` and
`--strict-mcp-config` leave no connector and no way to reach another session. The flags are the protection: a session
reopened without them has none of it. `!` commands the operator types run outside any sandbox, here as everywhere.
Exit: 0 ok · 1 settings unreadable or not writable, or --check given with an action (nothing written) · 2 the write did not verify · 3 the
change needs --yes, raising and lowering alike (the list is printed, nothing is written). With --yes the
answer is plain sentences, never the list.
"""
import argparse
import copy
import datetime
import importlib.util
import json
import os
import re
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile

if sys.platform == "win32":
    # newline: a shell step compares these lines, and a text stdout here would end each one with CRLF (#644).
    sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    sys.stderr.reconfigure(encoding="utf-8")

HOME = os.path.expanduser("~")
ROOT = os.environ.get("AIOS_ROOT") or os.path.join(HOME, "aios")
CLAUDE = os.path.join(HOME, ".claude")
SETTINGS = os.path.join(CLAUDE, "settings.json")
LEDGER = os.path.join(CLAUDE, "aios-defenses.json")
UPDATE_MARK = os.path.join(CLAUDE, "aios-defenses-update.json")
UPDATE_LOCK = os.path.join(ROOT, ".aios-run", "update-check.lock")
UV_CACHE = os.path.join(ROOT, ".aios-run", "uv-cache")      # what sandboxed sessions `uv run` with
PROTECTED = os.path.join(CLAUDE, "aios-protected-session.json")    # a protected session's settings, never the operator's
PROTECTED_DIR = os.path.join(HOME, "aios-protected")               # always the same folder, so Claude Code asks to trust it once
# Its own temp folder. Claude Code adds /claude-<uid> and, past about 44 characters in all (measured on 2.1.357), quietly
# uses the folder every session shares instead; under a long home folder that would be the case, so it lives in /tmp.
PROTECTED_TMP = os.path.join(os.path.realpath("/tmp"), "aios-p-%d" % (os.getuid() if hasattr(os, "getuid") else 0))
TMP_MAX = 43                                                       # the longest whole path measured to work
PROTECTED_MIN = (2, 1, 257)                                        # --restricted (2.1.248) and every rule used below
# What a command in a protected session has no reason to read. Claude Code hides some of these by default, but only from
# 2.1.341, so they are named here.
KEY_FILES = ["~/.ssh", "~/.aws", "~/.config/gcloud", "~/.azure", "~/.okta", "~/.vault-token", "~/.terraform.d", "~/.terraformrc",
             "~/.gnupg", "~/.npmrc", "~/.yarnrc.yml", "~/.pypirc", "~/.netrc", "~/.git-credentials", "~/.config/git/credentials",
             "~/.docker", "~/.kube", "~/.config/op", "~/.password-store", "~/.local/share/keyrings", "~/Library/Keychains",
             "~/.claude/.credentials.json", "~/.claude/file-history", "~/.claude/backups"]
STARTUP_FILES = ["~/.zshrc", "~/.zshenv", "~/.zprofile", "~/.zlogin", "~/.bashrc", "~/.bash_profile", "~/.bash_login", "~/.profile",
                 "~/.config/fish", "~/.env"]
HISTORY_FILES = ["~/.zsh_history", "~/.zsh_sessions", "~/.bash_history", "~/.python_history", "~/.node_repl_history", "~/.psql_history"]
BROWSERS = ["~/Library/Application Support/" + b for b in ("Google/Chrome", "BraveSoftware", "Microsoft Edge", "Arc", "Firefox", "Chromium")] + [
    "~/Library/Safari", "~/Library/Cookies", "~/.config/google-chrome", "~/.config/chromium", "~/.config/BraveSoftware", "~/.mozilla"]
KEY_NAME = re.compile(r"(KEY|TOKEN|SECRET|PASSW|PASSPHRASE|CREDENTIAL|AUTH|COOKIE|DSN|DATABASE_URL|_PAT$)", re.I)
KEY_NAMES = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "OPENAI_API_KEY", "OPENROUTER_API_KEY", "GEMINI_API_KEY",
             "GOOGLE_API_KEY", "GITHUB_TOKEN", "GH_TOKEN", "NPM_TOKEN", "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN",
             "SLACK_TOKEN", "STRIPE_SECRET_KEY", "DATABASE_URL", "SSH_AUTH_SOCK"]
ABSENT = "__absent__"
# The Raised network line. Sentence 1 is signed by marketing; use it as written.
NET_LINE_1 = "Under Raised, session commands reach no internet host except the update check's."
NET_LINE_2 = "To build software in a session, lower to Standard with /aios:defenses and raise it after."
# What a confirmed change prints: these sentences and nothing else. The person who pastes the line sees the
# output, and the rules are for whoever asks: the same command without --yes lists them.
APPLIES = "This applies right away, in open sessions too. If one still works the old way, restart it."
DONE_RAISED = "Your defenses are now Raised. " + APPLIES
DONE_STANDARD = "Your defenses are now at Standard. What Raised had added is off, and everything you had set yourself stays. " + APPLIES
NO_RECORD = ("The record of what Raised added was missing, so every rule Raised sets was removed. If you had set one of "
             "them yourself, add it again. ")
SAME_RAISED = "Your defenses were already Raised. Nothing changed."
SAME_STANDARD = "Your defenses were already at Standard. Nothing changed."
PARTLY_RAISED = ("Your defenses are partly raised: another settings file turns some protections off. Type /aios:defenses in a "
                 "session to see which.")
STILL_DIFFER = "Some of your settings still differ. Type /aios:defenses in a session to see them."
IN_UPDATE = "Your defenses are lowered for an update. Raised comes back when it ends."
DONE_UPDATE = "Your defenses are at Standard for this update. Raised comes back when it ends."

# Connector tools that send, post, share or change access, by the connector they belong to. A server is
# recognised by its registered name or by the package in its command, so any name an operator chose works.
CONNECTORS = [
    ("Google Workspace", ("google-workspace", "workspace-mcp"),
     ["send_gmail_message", "set_drive_file_permissions", "manage_drive_access", "set_publish_settings", "manage_event"]),
    ("Slack", ("slack", "@jtalk22/slack-mcp", "slack-mcp"),
     ["slack_send_message", "slack_add_reaction", "slack_remove_reaction", "slack_workflow_save"]),
    ("the Forum", ("forum", "forum/mcp/dist/cli.js"),
     ["forum_send_message", "forum_send_didcomm", "forum_offer_entry", "forum_request_join",
      "forum_present_credential", "forum_delete_room", "forum_leave_room"]),
    ("browser automation", ("playwright", "@playwright/mcp", "playwright-mcp"), ["*"]),
]


def tilde(p):
    return "~/" + os.path.relpath(p, HOME) if p.startswith(HOME + os.sep) else p


def roots():
    """The AIOS folder as sessions spell it (~/aios) and, when it is a link, where it really is."""
    out = [tilde(ROOT)]
    real = os.path.realpath(ROOT)
    if real != os.path.abspath(ROOT):
        out.append(tilde(real))
    return out


def registered_servers():
    try:
        with open(os.path.join(HOME, ".claude.json"), encoding="utf-8") as fh:
            d = json.load(fh)
    except (OSError, ValueError):
        return {}
    found = dict(d.get("mcpServers") or {})
    for proj in (d.get("projects") or {}).values():
        found.update((proj or {}).get("mcpServers") or {})
    return found


def connector_rules():
    rules, names = [], []
    for name, cfg in sorted(registered_servers().items()):
        cmd = " ".join([str(cfg.get("command", ""))] + [str(a) for a in cfg.get("args") or []]) if isinstance(cfg, dict) else ""
        for label, marks, tools in CONNECTORS:
            if name in marks or any(m in cmd for m in marks if "/" in m or "-" in m):
                names.append("%s (%s)" % (label, name))
                rules += ["mcp__%s__%s" % (name, t) for t in tools]
                break
    return rules, names


def raised(connectors=True):
    """Every rule Raised writes, as {dotted key: value} for scalars and {dotted key: [items]} for lists."""
    rs = roots()
    protected = [r + "/" + p for r in rs for p in ("hooks", "mcps", "plugins", ".claude", ".git/hooks", ".git/config")]
    deny_read = ["~/.claude.json", "~/.google_workspace_mcp", "~/.workspace-mcp", "~/.slack-mcp-tokens.json",
                 "~/.slack-mcp-meta.json", "~/.slack-mcp-workflows.json", "~/.config/aios-secrets",
                 "~/.claude/identities", "~/.notebooklm", "~/.claude/spotify-cache.json", "~/.stitch-mcp",
                 "~/.config/gh"] + [r + "/mcps/playwright-mcp/auth" for r in rs]
    if sys.platform == "darwin":
        deny_read.append("~/.claude-acct-*")    # wildcards work in sandbox paths on macOS only
    # Edit(path) rules only. Claude Code applies them to every tool that writes a file, never matches a
    # Write(path) rule, and warns about each one when a session opens.
    # An AIOS outside the home folder has an absolute path, and a permission rule spells that with two
    # slashes: one slash means "from the settings file's folder", which matched nothing. (Sandbox paths take one.)
    rule = lambda p: "/" + p if p.startswith("/") else p
    ask = ["Edit(%s)" % rule(p) if p.endswith("config") else "Edit(%s/**)" % rule(p) for p in protected]
    ask += ["Edit(%s)" % f for f in ("~/.claude/settings.json", "~/.claude/settings.local.json", tilde(LEDGER), tilde(UPDATE_MARK))]
    for r in rs:
        ask.append("Bash(python3 %s/hooks/install/defenses.py --set *)" % r)
    if connectors:
        mcp, _ = connector_rules()
        ask += mcp
    deny = ["Bash(sh)", "Bash(bash)", "Bash(zsh)", "Bash(rm -rf /)", "Bash(rm -rf /*)", "Bash(rm -rf ~)",
            "Bash(rm -rf ~/*)", "Bash(gh auth token)", "Bash(gh auth token *)"]
    if sys.platform == "darwin":
        deny += ["Bash(security find-generic-password *)", "Bash(security find-internet-password *)",
                 "Bash(security dump-keychain *)", "Bash(security dump-keychain)"]
    return {
        # allowUnsandboxedCommands false: measured under auto mode, a command the sandbox refused was retried
        # outside it and approved with no person asked, writing hooks/. Under Raised a blocked command stops.
        # strictAllowlist: an unlisted host is refused, never asked. A per-host prompt would make the
        # network limit advisory, and a host allowed "just to fetch" lets the same session push or send
        # anywhere that host reaches; under auto mode a classifier may answer the prompt instead.
        "scalars": {"sandbox.enabled": True, "sandbox.autoAllowBashIfSandboxed": True,
                    "sandbox.allowUnsandboxedCommands": False, "sandbox.network.strictAllowlist": True},
        "lists": {
            "sandbox.filesystem.allowWrite": ["~/.aios/spawn-inbox", "~/.aios/bus-payloads"],
            # Static, read-only file host: the daily check reads the framework's released version
            # there (freshness-probe.sh). Never github.com: that would let a push reach any repo.
            "sandbox.network.allowedDomains": ["raw.githubusercontent.com"],
            "sandbox.filesystem.denyWrite": protected,
            "sandbox.filesystem.denyRead": deny_read,
            "permissions.ask": ask,
            "permissions.deny": deny,
        },
    }


# ── settings I/O ────────────────────────────────────────────────────────────────────────────────────
def load(path):
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as fh:
        d = json.load(fh)
    if not isinstance(d, dict):
        raise ValueError("%s is not a JSON object" % path)
    return d


def get(d, key, default=None):
    for k in key.split("."):
        if not isinstance(d, dict) or k not in d:
            return default
        d = d[k]
    return d


def put(d, key, value):
    ks = key.split(".")
    for k in ks[:-1]:
        if not isinstance(d.get(k), dict):
            d[k] = {}
        d = d[k]
    d[ks[-1]] = value


def drop(d, key):
    ks = key.split(".")
    chain = [d]
    for k in ks[:-1]:
        if not isinstance(chain[-1].get(k), dict):
            return
        chain.append(chain[-1][k])
    chain[-1].pop(ks[-1], None)
    for i in range(len(ks) - 2, -1, -1):          # prune objects the switch emptied
        if chain[i + 1] == {}:
            chain[i].pop(ks[i], None)


def write(data):
    """Back up, write atomically (through a link, to the file it points at) keeping the file's mode, read back.
    An error before the new file is in place leaves the settings as they were and nothing beside them."""
    real = os.path.realpath(SETTINGS)
    os.makedirs(os.path.dirname(real), exist_ok=True)
    backup = tmp = None
    try:
        mode = 0o600                                       # a file that didn't exist; one that did keeps its own
        if os.path.exists(real):
            mode = stat.S_IMODE(os.stat(real).st_mode)
            stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
            backup = real + ".aios-defenses-" + stamp + ".bak"
            os.close(os.open(backup, os.O_WRONLY | os.O_CREAT, 0o600))    # owner-only while it is copied; copy2 sets its mode
            shutil.copy2(real, backup)
        # mkstemp: owner-only from the start, and a name of its own for each run
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(real), prefix=os.path.basename(real) + ".aios-defenses.", suffix=".tmp")
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(data, fh, indent=2)
            fh.write("\n")
        os.chmod(tmp, mode)
        os.replace(tmp, real)
    except BaseException:
        for leftover in (tmp, backup):
            try:
                if leftover and os.path.exists(leftover):
                    os.chmod(leftover, 0o600)              # Windows doesn't remove a read-only file
                    os.remove(leftover)
            except OSError:
                pass
        raise
    if load(SETTINGS) != data:
        sys.exit("defenses: the settings did not read back as written (%s); a backup sits beside it" % real)


def save_json(path, data):
    tmp = "%s.%d.tmp" % (path, os.getpid())                # one per process: two sessions prepared at once never share it
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=1)
    os.replace(tmp, path)


def private_offer():
    """What /aios:defenses can offer about who may open the settings file (#672), or None. Reads only.

    A mode can be somebody's choice, so this answers only when an older copy beside the file, saved by a
    change of the settings, was for its owner alone and the file isn't: then the file changed, not the
    person's mind. Nor does it speak when a folder above the file already keeps everyone else out. `copies` are the saved copies others can open too. POSIX only."""
    if os.name != "posix":
        return None
    real = os.path.realpath(SETTINGS)
    folder, base = os.path.split(real)

    def look(path):
        try:
            st = os.lstat(path)
        except OSError:
            return None
        return st if stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid() else None

    now = look(real)
    if not now or not now.st_mode & 0o077:
        return None
    above = folder
    while True:                                        # a folder closed to everyone else already keeps them out
        try:
            if not os.stat(above).st_mode & 0o011:
                return None
        except OSError:
            return None
        if above == os.path.dirname(above):
            break
        above = os.path.dirname(above)
    try:
        names = sorted(os.listdir(folder))
    except OSError:
        return None
    copies, was_private = [], False
    for name in names:
        if not (name.startswith(base + ".aios-defenses-") and name.endswith(".bak")) and not name.startswith(base + ".bak-aios-"):
            continue
        st = look(os.path.join(folder, name))
        if not st:
            continue
        if st.st_mode & 0o077:
            copies.append(os.path.join(folder, name))
        elif st.st_mtime <= now.st_mtime:
            was_private = True
    if not was_private:
        return None
    return {"file": real, "mode": "%04o" % stat.S_IMODE(now.st_mode), "copies": copies,
            "elsewhere": os.path.dirname(real) != os.path.realpath(CLAUDE),
            "fix": "chmod 600 " + " ".join(shlex.quote(p) for p in [real] + copies)}


# ── the level ───────────────────────────────────────────────────────────────────────────────────────
def scopes():
    """Settings that apply to a session in the AIOS folder, lowest precedence first."""
    return [SETTINGS, os.path.join(ROOT, ".claude", "settings.json"), os.path.join(ROOT, ".claude", "settings.local.json")]


def effective(rules=None):
    lists, scalars = {}, {}
    rules = rules or raised()
    for path in scopes():
        try:
            d = load(path)
        except (OSError, ValueError):
            continue
        for key in rules["lists"]:
            v = get(d, key)
            if isinstance(v, list):
                lists.setdefault(key, []).extend(x for x in v if isinstance(x, str))
        for key in list(rules["scalars"]) + ["sandbox.excludedCommands", "sandbox.network.allowedDomains"]:
            v = get(d, key, ABSENT)
            if v is not ABSENT and v != ABSENT:
                scalars[key] = (v, path)               # the later scope wins for a single value
    return lists, scalars


def switch_wrote(lists, rules):
    """Whether the switch put rules here: its ledger, or its mark, a write denied to one of the AIOS's own
    folders. The sandbox turned on, or a deny rule for `rm -rf /`, is ordinary Claude Code and proves nothing."""
    key = "sandbox.filesystem.denyWrite"
    return os.path.exists(LEDGER) or bool(set(lists.get(key) or []) & set(rules["lists"][key]))


def check():
    rules = raised()
    lists, scalars = effective()
    missing, present = [], 0
    for key, want in rules["scalars"].items():
        got = scalars.get(key, (ABSENT, ""))
        if got[0] == want:
            present += 1
        else:
            missing.append("%s is %s%s" % (key, "not set" if got[0] == ABSENT else json.dumps(got[0]),
                                           "" if got[0] == ABSENT else " (in %s)" % tilde(got[1])))
    for key, items in rules["lists"].items():
        have = set(lists.get(key, []))
        for it in items:
            if it in have:
                present += 1
            else:
                missing.append("%s lacks %s" % (key, it))
    mark = load_quiet(UPDATE_MARK)
    if mark:
        level = "lowered"
    elif not missing:
        level = "raised"
    elif present == 0 or not switch_wrote(lists, rules):
        level = "standard"
    else:
        level = "custom"
    holes = [x for x in (scalars.get("sandbox.excludedCommands", ([], ""))[0] or []) if isinstance(x, str)]
    own_hosts = set(rules["lists"].get("sandbox.network.allowedDomains", []))
    extra_hosts = sorted({x for x in lists.get("sandbox.network.allowedDomains", []) if x not in own_hosts})
    _, names = connector_rules()
    notes = [
        "The sandbox confines Bash commands only. Claude's own file and web tools, which can read and change "
        "files and open web pages, MCP servers, Claude Code hooks and the App's own processes run outside it. With the AIOS's own connectors, Claude asks before it sends email or shares "
        "files from your Google account, or posts in Slack or the Forum.",
        "Sessions here can message and start other sessions through the session bus (~/.aios/spawn-inbox).",
        "%s %s" % (NET_LINE_1, NET_LINE_2),
        "Vault commits wait for a push from your own terminal: Raised does not let a sandboxed command reach github.com.",
        "The daily update check reads the framework's released version from raw.githubusercontent.com; a mounted "
        "company's private repo can't be checked from a sandboxed session, so run /aios:update with you here.",
        "Lowering from Raised clears the uv cache sandboxed sessions used (~/aios/.aios-run/uv-cache), so nothing a "
        "sandboxed session left there runs outside the sandbox later.",
        "The deny list catches common accidents; it is not a guarantee. The sandbox's folder and network limits are the boundary.",
        "Not covered by denied reads: keys exported in your shell profile reach every command's environment; on macOS the "
        "Keychain answers through the `security` command (Raised denies its usual forms); `gh auth token` is denied by rule.",
    ]
    pending = pending_pushes()
    return {
        "level": level,
        "since": (mark or {}).get("at"),
        "missing": missing if level in ("custom", "lowered") else [],
        "own_sandbox": level == "standard" and scalars.get("sandbox.enabled", (False,))[0] is True,
        "excluded_commands": holes,
        "extra_hosts": extra_hosts,
        "connectors_asking": names,
        "pending_pushes": pending,
        "notes": notes,
        "restart": "This takes effect right away, in open sessions too. If one still works the old way, restart it.",
    }


def losses():
    """What this person would lose under Raised, looked up here. Asked for by name: it reads more than a level needs."""
    path = os.path.join(os.path.dirname(os.path.realpath(__file__)), "defenses-losses.py")
    sys.dont_write_bytecode = True                  # --check writes nothing, a cache beside a hook included
    spec = importlib.util.spec_from_file_location("aios_defenses_losses", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.look(sys.modules[__name__])


# ── one protected session ───────────────────────────────────────────────────────────────────────────
def uid():
    return os.getuid() if hasattr(os, "getuid") else 0


def protected_settings():
    """The whole settings file of a protected session: nothing else is loaded there, so it stands alone."""
    rules, out = raised(connectors=False), {}
    for k, v in rules["scalars"].items():
        put(out, k, v)
    for k in ("sandbox.filesystem.denyWrite", "sandbox.filesystem.denyRead", "permissions.deny"):
        put(out, k, list(rules["lists"][k]))
    out["sandbox"]["filesystem"]["denyRead"] += roots() + [
        # the temp folders every Claude Code session shares; a protected session gets its own (PROTECTED_TMP) instead
        "/tmp/claude", "/private/tmp/claude", "/tmp/claude-%d" % uid(), "/private/tmp/claude-%d" % uid(),
        "~/.aios", "~/.claude.json"]
    if sys.platform == "darwin":                            # copies of .claude.json: backups by the AIOS, and anyone's
        out["sandbox"]["filesystem"]["denyRead"] += ["~/.claude.json.*"]
    out["sandbox"]["filesystem"]["denyRead"] += KEY_FILES + STARTUP_FILES + HISTORY_FILES + BROWSERS
    # Claude Code's own folder, whole: sign-in, conversations, settings and their copies, and the shell snapshots, its
    # copy of the startup files' functions and aliases loaded into every command. Commands here need nothing from it,
    # and a list of names inside it always missed the next file. Names inside it are dropped as redundant.
    out["sandbox"]["filesystem"]["denyRead"] = [p for p in out["sandbox"]["filesystem"]["denyRead"] if not p.startswith("~/.claude/")]
    out["sandbox"]["filesystem"]["denyRead"] += ["~/.claude"] + config_dirs()
    out["sandbox"]["filesystem"]["denyWrite"] += ["/tmp/claude", "/private/tmp/claude", "/tmp/claude-%d" % uid(), "/private/tmp/claude-%d" % uid()]
    out["sandbox"]["credentials"] = {"envVars": [{"name": n, "mode": "deny"} for n in KEY_NAMES]}
    out["env"] = {"CLAUDE_CODE_TMPDIR": PROTECTED_TMP}
    out["sandbox"]["filesystem"]["allowWrite"] = []         # no bus folder: a message to an open session would be a way out
    out["sandbox"]["network"]["allowedDomains"] = []
    out["sandbox"]["failIfUnavailable"] = True              # no sandbox, no session: never a session that only looks protected
    out["autoMemoryEnabled"] = False                        # what is learned from a stranger's file is not remembered
    # The files, commands and folder are the whole job: no connector tool, and not the chart plugin Claude Code comes with,
    # which --tools and --strict-mcp-config leave in. A version without that plugin ignores its name.
    out["permissions"]["deny"] += ["mcp__*"]
    out["enabledPlugins"] = {"cc-plugin-easel@builtin": False}
    monitor = os.path.join(os.path.realpath(ROOT), "hooks", "claude-identity", "context-monitor.py")
    out["statusLine"] = {"type": "command", "command": "AIOS_PROTECTED_SESSION=1 AIOS_ROOT=%s python3 %s" % (shlex.quote(ROOT), shlex.quote(monitor))}
    return out


def config_dirs():
    """Claude Code's folder where it really is, when that is not ~/.claude: CLAUDE_CONFIG_DIR, or the folder ~/.claude
    links to. Absolute only; protected_env refuses a relative CLAUDE_CONFIG_DIR."""
    out = []
    cd = os.path.expanduser(os.environ.get("CLAUDE_CONFIG_DIR", ""))
    for d in ([os.path.realpath(cd)] if os.path.isabs(cd) else []) + [os.path.realpath(CLAUDE)]:
        if d != CLAUDE and tilde(d) != "~/.claude" and d not in out:
            out.append(d)
    return out


def settings_copies():
    """Copies of .claude.json beside it (backups by the AIOS or anyone else), and what a link in Claude Code's folder
    points to outside it (a linked settings file with its copies): they hold what the originals hold. Listed when a
    session is prepared, because only macOS takes wildcards."""
    import glob
    found = [os.path.join(HOME, ".claude.json")] + glob.glob(os.path.join(glob.escape(HOME), ".claude.json*"))
    for d in [CLAUDE] + config_dirs():
        real_d = os.path.realpath(d)
        try:
            entries = os.listdir(d)
        except OSError:
            entries = []
        for name in entries:                                # a link in the folder: closing the folder may not close where
            path = os.path.join(d, name)                    # it points (projects or the sign-in kept elsewhere), so hide that
            real = os.path.realpath(path)
            if os.path.islink(path) and os.path.exists(real) and not (real + os.sep).startswith(real_d + os.sep):
                found.append(real)
                if name.startswith("settings"):            # a linked settings file: its copies beside it too
                    found += glob.glob(glob.escape(real) + "*")
    out = []
    for f in sorted(found):
        p = tilde(f)
        if p not in out:
            out.append(p)
    return out


def key_names():
    """Names, never values, of keys a session could inherit: loaded here, or set by a startup file the App's shell will read."""
    names = {n for n in os.environ if KEY_NAME.search(n)}
    for f in STARTUP_FILES:
        try:
            with open(os.path.expanduser(f), encoding="utf-8", errors="replace") as fh:
                for line in fh.read(1 << 20).splitlines():
                    line = line.strip()
                    if line.startswith("#"):
                        continue
                    # what is assigned (NAME=…), or set in fish (set -gx NAME …): never a word that only follows a space,
                    # which can be part of a value or a comment, and would be written into the rules file
                    found = re.findall(r"(?:^|[\s;&])([A-Za-z_]\w*)=", line)                 # NAME=
                    found += re.findall(r"\$\{([A-Za-z_]\w*):?[=?]", line)                      # ${NAME:=…}
                    for cmd in re.findall(r"(?:^|[;&|]\s*|\b(?:and|or|then|do)\s+)((?:export|typeset|declare|local|readonly|read|set)\b[^;&|#]*)", line):
                        words = re.sub(r"(['\"]).*?\1", " ", cmd).split()   # quoted values dropped, then the names
                        names_ = [w.split("=")[0] for w in words[1:] if re.fullmatch(r"[A-Za-z_]\w*(=.*)?", w)]
                        found += names_[:1] if words[0] == "set" else names_    # fish: set -gx NAME value…
                    names |= {n for n in found if KEY_NAME.search(n)}
        except OSError:
            pass
    return sorted(n for n in names if re.fullmatch(r"[A-Za-z_]\w*", n))


def protected_in_force():
    """For the badge of a session that says it is protected: its settings file still holds these rules. The key names are
    this computer's own, so there can be more of them than here, never fewer."""
    have, want = load_quiet(PROTECTED), protected_settings()
    try:
        extra = have["sandbox"]["credentials"].pop("envVars")
        base = want["sandbox"]["credentials"].pop("envVars")
        # hidden paths too are only ever added (another config folder's, from an earlier preparation)
        more, need = have["sandbox"]["filesystem"].pop("denyRead"), want["sandbox"]["filesystem"].pop("denyRead")
        return (have == want and all(e in extra for e in base) and all(e.get("mode") == "deny" for e in extra)
                and isinstance(more, list) and all(p in more for p in need))
    except (AttributeError, KeyError, TypeError):
        return False


def own_folder(path):
    """A folder of this user's, not a link: a link would start the session, or let it write, somewhere nobody chose."""
    if os.path.islink(path) or (os.path.lexists(path) and not os.path.isdir(path)):
        sys.exit("defenses: no protected session was prepared: %s exists and is not a plain folder. Move it away and try again." % tilde(path))
    try:
        os.makedirs(path, mode=0o700)
    except FileExistsError:
        pass
    st = os.lstat(path)                                     # never followed: a link put there meanwhile is refused here
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        sys.exit("defenses: no protected session was prepared: %s exists and is not a plain folder. Move it away and try again." % tilde(path))
    if st.st_uid != os.getuid():
        sys.exit("defenses: no protected session was prepared: %s belongs to another user." % tilde(path))


def find_claude():
    """The claude a session starts with: on this PATH, else where its installers put it. The App starts it with no profile,
    so the plan's PATH must find the same one."""
    found = shutil.which("claude", path=os.pathsep.join(d for d in os.environ.get("PATH", "").split(os.pathsep) if trusted_dir(d)))
    for c in [found] + [os.path.join(HOME, ".local", "bin", "claude"), os.path.join(HOME, ".claude", "local", "claude"),
                        "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]:
        if c and trusted_dir(os.path.dirname(c)) and os.path.isfile(c) and os.access(c, os.X_OK):
            return c
    return ""


def trusted_dir(d):
    """A folder a protected session may run programs from: absolute, and not inside the protected folder, where a
    downloaded file named claude would otherwise start outside the sandbox."""
    if not os.path.isabs(d):
        return False
    real, pd = os.path.realpath(d), os.path.realpath(PROTECTED_DIR)
    return real != pd and not real.startswith(pd + os.sep)


PROXY_NAMES = ["HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "NO_PROXY", "https_proxy", "http_proxy", "all_proxy", "no_proxy"]
CERT_NAMES = ["SSL_CERT_FILE", "SSL_CERT_DIR", "NODE_EXTRA_CA_CERTS"]


def protected_env(exe, stop):
    """The whole environment a protected session starts with: built here, never inherited, so a key loaded into a terminal
    or the App does not come along. Claude's own sign-in keys are not passed either: the session asks to sign in."""
    import pwd
    me = pwd.getpwuid(os.getuid()).pw_name if hasattr(os, "getuid") else os.environ.get("USER", "")
    dirs = [os.path.dirname(exe)] + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    path = ":".join(d for i, d in enumerate(dirs) if trusted_dir(d) and os.path.isdir(d) and d not in dirs[:i])
    lang = os.environ.get("LANG", "")
    env = {"PATH": path, "HOME": HOME, "USER": me, "LOGNAME": me,
           "SHELL": "/bin/zsh" if os.path.isfile("/bin/zsh") else "/bin/bash",
           "TMPDIR": PROTECTED_TMP, "CLAUDE_CODE_TMPDIR": PROTECTED_TMP,
           "LANG": lang if "utf" in lang.lower() else "en_US.UTF-8"}
    if "utf" in os.environ.get("LC_ALL", "").lower():
        env["LC_ALL"] = os.environ["LC_ALL"]
    if os.environ.get("CLAUDE_CONFIG_DIR"):
        cd = os.path.expanduser(os.environ["CLAUDE_CONFIG_DIR"])
        if not os.path.isabs(cd):
            stop("Your CLAUDE_CONFIG_DIR (%s) is not a full path, so its sign-in and conversations can't be hidden." % cd)
        env["CLAUDE_CONFIG_DIR"] = os.path.realpath(cd)
    for n in PROXY_NAMES + CERT_NAMES:                     # what Claude Code may need to reach Claude, never a password
        v = os.environ.get(n, "")
        if v and n in PROXY_NAMES and "@" in v:
            stop("Your proxy setting (%s) carries a sign-in, and a protected session doesn't take sign-ins along." % n)
        if v:
            env[n] = v
    bad = [k for k, v in env.items() if not v or re.search(r"[\x00-\x1f\x7f]", k + v)]
    if bad:
        stop("A setting on this computer, %s, is empty or damaged." % ", ".join(bad))
    return env


def claude_version(exe=None):
    exe = exe or shutil.which("claude")
    if not exe:
        return None
    try:
        r = subprocess.run([exe, "--version"], capture_output=True, text=True, timeout=10, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError):
        return None
    m = re.match(r"\s*(\d+)\.(\d+)\.(\d+)", r.stdout)
    return tuple(int(x) for x in m.groups()) if m else None


def protected_session(lang=""):
    """Prepare the folder and its rules, or exit saying why not. Returns the plan the App and --open start from."""
    def stop(why):
        sys.exit("defenses: no protected session was prepared: " + why)
    if sys.platform == "win32":
        stop("Protected sessions don't work on Windows itself, only inside WSL2.")
    if sys.platform.startswith("linux") and not (shutil.which("bwrap") and shutil.which("socat")):
        stop("Claude Code needs two programs for this, bubblewrap and socat, and at least one isn't installed. Install them, then try again.")
    if lang and not re.fullmatch(r"[A-Za-z]{2,3}(-[A-Za-z]{2,4})?", lang):
        stop("--lang takes a language code, such as es or pt-br.")
    plugin = os.path.join(os.path.realpath(ROOT), "plugins", "aios")
    if not os.path.isfile(os.path.join(plugin, "commands", "protected.md")):
        stop("Your AIOS is too old for this. Run /aios:update, then try again.")
    exe = find_claude()
    if not exe:
        stop("Claude Code was not found on this computer.")
    have = claude_version(exe)
    if not have:
        stop("Claude Code's version could not be read.")
    if have < PROTECTED_MIN:
        stop("A protected session needs Claude Code %s or later, and this computer has %s. Run claude update in a terminal, then try again."
             % (".".join(map(str, PROTECTED_MIN)), ".".join(map(str, have))))
    if len(PROTECTED_TMP) + len("/claude-%d" % uid()) > TMP_MAX:
        stop("Its temporary folder's path is too long for Claude Code.")
    own_folder(PROTECTED_DIR)
    own_folder(PROTECTED_TMP)
    os.chmod(PROTECTED_TMP, 0o700)
    env = protected_env(exe, stop)                         # its refusals come before anything is written
    want = protected_settings()
    # Names and hidden paths only ever get added: a session that is still open keeps everything it had hidden.
    old = load_quiet(PROTECTED) or {}
    try:
        want["sandbox"]["filesystem"]["denyRead"] += [p for p in old["sandbox"]["filesystem"]["denyRead"]
                                                      if isinstance(p, str) and p not in want["sandbox"]["filesystem"]["denyRead"]]
    except (KeyError, TypeError, AttributeError):
        pass
    want["sandbox"]["filesystem"]["denyRead"] += [p for p in settings_copies() if p not in want["sandbox"]["filesystem"]["denyRead"]]
    try:
        kept = {e["name"] for e in old["sandbox"]["credentials"]["envVars"] if e.get("mode") == "deny"}
    except (KeyError, TypeError, AttributeError):
        kept = set()
    want["sandbox"]["credentials"]["envVars"] += [{"name": n, "mode": "deny"} for n in sorted((kept | set(key_names())) - set(KEY_NAMES))]
    os.makedirs(CLAUDE, exist_ok=True)
    if load_quiet(PROTECTED) != want:                       # rewritten only when it differs: an open session reads it live
        save_json(PROTECTED, want)
        os.chmod(PROTECTED, 0o600)
    if not protected_in_force():
        stop("Its protections could not be confirmed.")
    args = ["--restricted", "--tools", "Bash,Read,Edit,Write", "--strict-mcp-config", "--no-chrome",
            "--permission-mode", "acceptEdits",             # the file tools can't leave the folder, so edits there don't ask
            "--plugin-dir", plugin, "--settings", PROTECTED]
    # contract 2: env is the session's WHOLE environment. A reader that knows only 1 opens nothing.
    return {"contract": 2, "cwd": os.path.realpath(PROTECTED_DIR), "args": args,
            "prompt": "/aios:protected" + (" " + lang if lang else ""), "env": env}


def open_protected(plan):
    if not sys.stdin.isatty():
        sys.exit("defenses: open it from a terminal window of its own, not from inside a session (nothing was started)")
    exe = shutil.which("claude", path=plan["env"]["PATH"])
    if not exe or not trusted_dir(os.path.dirname(exe)):
        sys.exit("defenses: claude was not found (nothing was started)")
    os.chdir(plan["cwd"])
    # The plan's environment only, as the App does: nothing this terminal loaded comes along.
    env = dict(plan["env"], CLAUDE_AGENT_NAME="protected")
    for n in ("TERM", "COLORTERM", "TERM_PROGRAM"):
        if os.environ.get(n):
            env[n] = os.environ[n]
    os.execve(exe, [exe] + plan["args"] + ["--name", "protected", plan["prompt"]], env)


def quick_level():
    """The level for the status line: the same rules minus the connector ones, which need ~/.claude.json
    (large) read on every refresh. --check stays the authority; this only decides the badge."""
    if os.path.exists(UPDATE_MARK):
        return "lowered"
    rules = raised(connectors=False)
    lists, scalars = effective(rules)
    want = [scalars.get(k, (ABSENT,))[0] == v for k, v in rules["scalars"].items()]
    want += [i in set(lists.get(k, [])) for k, items in rules["lists"].items() for i in items]
    return "raised" if all(want) else ("custom" if any(want) and switch_wrote(lists, rules) else "standard")


def load_quiet(path):
    try:
        return load(path)
    except (OSError, ValueError):
        return None


def session_alive(sid):
    """True if the Claude Code session with this id is running (its registry entry names a live pid),
    False if it is not, None when there is no id to check."""
    if not sid:
        return None
    reg = os.path.join(CLAUDE, "sessions")
    try:
        names = os.listdir(reg)
    except OSError:
        return False
    for n in names:
        if not n.endswith(".json"):
            continue
        try:
            with open(os.path.join(reg, n), encoding="utf-8") as fh:
                d = json.load(fh)
        except (OSError, ValueError):
            continue
        if d.get("sessionId") == sid:
            try:
                os.kill(int(d.get("pid")), 0)
                return True
            except (OSError, TypeError, ValueError):
                return False
    return False


def pending_pushes():
    p = subprocess.run(["git", "-C", ROOT, "rev-list", "--count", "@{u}..HEAD"], capture_output=True, text=True)
    return int(p.stdout.strip()) if p.returncode == 0 and p.stdout.strip().isdigit() else 0


# ── raise and lower ─────────────────────────────────────────────────────────────────────────────────
def raising_plan():
    """What raising would write: the merged settings, the ledger that records it, and one line per rule. Writes nothing."""
    data = load(SETTINGS)
    rules = raised()
    led = load_quiet(LEDGER) or {"added": {"lists": {}, "scalars": {}}}
    added = led.setdefault("added", {"lists": {}, "scalars": {}})
    lines = []
    for key, want in rules["scalars"].items():
        before = get(data, key, ABSENT)
        if before != want:
            added["scalars"].setdefault(key, {"before": before})
            put(data, key, want)
            lines.append("+ %s = %s" % (key, json.dumps(want)))
    for key, items in rules["lists"].items():
        cur = get(data, key)
        cur = list(cur) if isinstance(cur, list) else []
        for it in items:
            if it not in cur:
                cur.append(it)
                rec = added["lists"].setdefault(key, [])
                if it not in rec:
                    rec.append(it)
                lines.append("+ %s: %s" % (key, it))
        put(data, key, cur)
    return data, led, lines


def set_raised():
    data, led, lines = raising_plan()
    for d in ("~/.aios/spawn-inbox", "~/.aios/bus-payloads"):   # a missing allow-listed path has no effect on Linux
        os.makedirs(os.path.expanduser(d), exist_ok=True)
    if lines:
        write(data)
    led["at"] = datetime.datetime.now().strftime("%Y-%m-%d %H:%M")
    led["settings"] = os.path.realpath(SETTINGS)
    save_json(LEDGER, led)
    return lines


def lowering_plan():
    data = load(SETTINGS)
    led = load_quiet(LEDGER)
    if led and led.get("added"):
        lists = led["added"].get("lists", {})
        scalars = led["added"].get("scalars", {})
        known = True
    elif not switch_wrote({"sandbox.filesystem.denyWrite": get(data, "sandbox.filesystem.denyWrite")}, raised()):
        return data, {}, {}, [], True               # no ledger and no mark: every rule here is the operator's own
    else:                                           # a lost ledger: only rules Raised would have written
        rules = raised()
        lists = {k: [i for i in v if i in (get(data, k) or [])] for k, v in rules["lists"].items()}
        scalars = {k: {"before": ABSENT} for k, v in rules["scalars"].items() if get(data, k, ABSENT) == v}
        known = False
    plan = ["- %s: %s" % (k, i) for k, items in lists.items() for i in items if i in (get(data, k) or [])]
    plan += ["- %s (back to %s)" % (k, "unset" if s.get("before") == ABSENT else json.dumps(s.get("before")))
             for k, s in scalars.items()]
    return data, lists, scalars, plan, known


def set_standard(yes):
    data, lists, scalars, plan, known = lowering_plan()
    if not yes:
        print("Lowering to Standard loosens:")
        print("\n".join(plan) if plan else "  nothing (no rule of the switch is in the settings)")
        print("Run again with --yes to do it.")
        sys.exit(3)
    for key, items in lists.items():
        cur = get(data, key)
        if isinstance(cur, list):
            rest = [x for x in cur if x not in items]
            put(data, key, rest) if rest else drop(data, key)
    for key, s in scalars.items():
        if s.get("before") == ABSENT:
            drop(data, key)
        else:
            put(data, key, s.get("before"))
    if plan:
        write(data)
    if os.path.exists(LEDGER):
        os.remove(LEDGER)
    # Whatever a Raised (sandboxed) session left in the uv cache would run unsandboxed from here on: in
    # the update's lowered window, in an approved retry outside the sandbox, or at Standard. It rebuilds.
    if os.path.isdir(UV_CACHE) and os.path.realpath(UV_CACHE).startswith(os.path.realpath(ROOT) + os.sep):
        shutil.rmtree(UV_CACHE, ignore_errors=True)
    return known                                    # False: no ledger, so the rules Raised writes were removed by their text


def answer(target, changed, known=True):
    """What a confirmed --set says, from the level read back after the write, never from the one asked for."""
    level = check()["level"]
    if level == "lowered":
        return IN_UPDATE
    if target == "raised":
        return PARTLY_RAISED if level != "raised" else DONE_RAISED if changed else SAME_RAISED
    if level != "standard":
        return (NO_RECORD if not known else "") + STILL_DIFFER
    if not changed:
        return SAME_STANDARD
    return DONE_STANDARD if known else "Your defenses are now at Standard. " + NO_RECORD + APPLIES


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--losses", action="store_true")
    ap.add_argument("--set", choices=("standard", "raised"))
    ap.add_argument("--yes", action="store_true")
    ap.add_argument("--update-lower", action="store_true")
    ap.add_argument("--update-restore", action="store_true")
    ap.add_argument("--recover", action="store_true")
    ap.add_argument("--emit", action="store_true")
    ap.add_argument("--update-adopt", action="store_true")
    ap.add_argument("--protected-session", action="store_true")
    ap.add_argument("--open", action="store_true")
    ap.add_argument("--lang", default="")
    ap.add_argument("--claude-dir", help=argparse.SUPPRESS)   # tests only: a settings folder other than ~/.claude
    ap.add_argument("--protected-dir", help=argparse.SUPPRESS)  # tests only: a folder other than ~/aios-protected
    ap.add_argument("--aios-root", help=argparse.SUPPRESS)    # tests only: an AIOS folder other than ~/aios
    a = ap.parse_args()
    # /aios:defenses pre-approves `--check`, so with it this script must only ever read.
    if a.check and (a.set or a.update_lower or a.update_restore or a.recover or a.update_adopt or a.protected_session or a.open):
        sys.exit("defenses: --check only reads; run it without --set, --update-lower, --update-restore, --update-adopt, --recover or --protected-session (nothing written)")
    if (a.open or a.lang) and not a.protected_session:
        sys.exit("defenses: --open and --lang go with --protected-session (nothing written)")
    if a.protected_session and (a.set or a.update_lower or a.update_restore or a.recover or a.update_adopt or a.emit):
        sys.exit("defenses: --protected-session changes no level; run it by itself (nothing written)")
    if a.losses and not a.check:
        sys.exit("defenses: --losses goes with --check (nothing written)")
    if a.aios_root:
        global ROOT, UPDATE_LOCK, UV_CACHE
        ROOT = os.path.abspath(a.aios_root)
        UPDATE_LOCK = os.path.join(ROOT, ".aios-run", "update-check.lock")
        UV_CACHE = os.path.join(ROOT, ".aios-run", "uv-cache")
    if a.protected_dir:
        global PROTECTED_DIR
        PROTECTED_DIR = os.path.abspath(a.protected_dir)
    if a.claude_dir:
        global CLAUDE, SETTINGS, LEDGER, UPDATE_MARK, PROTECTED
        CLAUDE = os.path.abspath(a.claude_dir)
        SETTINGS = os.path.join(CLAUDE, "settings.json")
        LEDGER = os.path.join(CLAUDE, "aios-defenses.json")
        UPDATE_MARK = os.path.join(CLAUDE, "aios-defenses-update.json")
        PROTECTED = os.path.join(CLAUDE, "aios-protected-session.json")
    try:
        if a.protected_session:
            plan = protected_session(a.lang)
            open_protected(plan) if a.open else print(json.dumps(plan))
            return
        if a.emit:
            out, rules = {}, raised()
            for k, v in rules["scalars"].items():
                put(out, k, v)
            for k, v in rules["lists"].items():
                put(out, k, list(v))
            print(json.dumps(out, indent=2))
            return
        if a.set == "raised":
            lines = raising_plan()[2]
            if lines and not a.yes:
                print("Raising to Raised tightens:")
                print("\n".join(lines))
                print("%s %s" % (NET_LINE_1, NET_LINE_2))
                print("Run again with --yes to do it.")
                sys.exit(3)
            set_raised()
            if a.yes:
                print(answer("raised", bool(lines)))
            else:
                print("Already Raised; nothing to add.")
                print("%s %s" % (NET_LINE_1, NET_LINE_2))
        elif a.set == "standard":
            if not lowering_plan()[3] and not os.path.exists(LEDGER):
                print(answer("standard", False) if a.yes else
                      "Already Standard. Nothing here was added by Raised, so nothing was removed.")
                return
            print(answer("standard", True, set_standard(a.yes)))
        elif a.update_lower:
            if check()["level"] != "raised":
                print("defenses: not Raised; nothing to lower for the update")
                return
            if not a.yes:
                set_standard(False)
            # No session yet: the operator runs this (with `!`, in a terminal, or from the App), so the
            # session it might inherit is the sandboxed one that stays open. Only the update session's
            # --update-adopt pins one; an unadopted lowering is re-raised after the hour.
            save_json(UPDATE_MARK, {"from": "raised", "at": datetime.datetime.now().strftime("%Y-%m-%d %H:%M"),
                                    "session": ""})
            set_standard(True)
            print(DONE_UPDATE)
        elif a.update_adopt:
            mark = load_quiet(UPDATE_MARK)
            if not mark:
                print("defenses: no update holds the defenses lowered")
                return
            mark["session"] = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
            save_json(UPDATE_MARK, mark)
            print("defenses: this session continues the update; Raised returns when it ends")
        elif a.update_restore or a.recover:
            mark = load_quiet(UPDATE_MARK)
            if not os.path.exists(UPDATE_MARK):
                return
            if a.recover and os.path.isdir(UPDATE_LOCK):
                age = datetime.datetime.now().timestamp() - os.path.getmtime(UPDATE_LOCK)
                if age < 1800:
                    print("defenses: an update holds its lock; Raised returns when it ends")
                    return
            # The marker names the session the update runs in. While it runs, the update is in progress;
            # once it is gone, the update died, and Raised comes back at once. Only a marker that names
            # no session waits out an hour first, as a backstop.
            if a.recover:
                alive = session_alive((mark or {}).get("session"))
                young = datetime.datetime.now().timestamp() - os.path.getmtime(UPDATE_MARK) < 3600
                if alive or (alive is None and young):
                    print("defenses: lowered for an update started at %s, still running; Raised returns when it ends"
                          % (mark or {}).get("at", "?"))
                    return
            set_raised()
            os.remove(UPDATE_MARK)
            print("Back to Raised%s." % ("" if a.update_restore else
                  " (it was lowered for an update at %s that did not finish)" % (mark or {}).get("at", "?")))
        else:
            r = check()
            r["private_offer"] = private_offer()
            if a.losses:
                r["losses"] = losses()
            if a.json:
                print(json.dumps(r, indent=1))
            else:
                print("Defenses: %s%s" % ("lowered for an update" if r["level"] == "lowered" else r["level"],
                                          " since %s" % r["since"] if r["since"] else ""))
                if r["own_sandbox"]:
                    print("  yours: your own settings already run session commands in Claude Code's sandbox; Raised adds to it and lowering leaves it on")
                if r["private_offer"]:
                    print("  settings file: %s is open to other accounts on this computer (%s); an older copy was yours alone"
                          % (tilde(r["private_offer"]["file"]), r["private_offer"]["mode"]))
                for m in r["missing"]:
                    print("  differs: " + m)
                for x in r["excluded_commands"]:
                    print("  hole: sandbox.excludedCommands runs %s with no limits" % x)
                for x in r["extra_hosts"]:
                    print("  hole: sandbox.network.allowedDomains lets session commands reach %s%s" % (
                        x, " (and push to every repo your git credentials reach)" if "github.com" in x and "githubusercontent" not in x else ""))
                if r["pending_pushes"]:
                    print("  %d vault commit(s) wait for a push from your terminal" % r["pending_pushes"])
                for n in r["notes"]:
                    print("  note: " + n)
                for part, label in (("stops", "stops while Raised"), ("keeps", "carries on"), ("unclear", "can't tell")):
                    for x in r.get("losses", {}).get(part, []):
                        print("  %s: %s" % (label, x["say"] if isinstance(x, dict) else x))
    except (OSError, ValueError) as e:
        sys.exit("defenses: %s (nothing written)" % e)


if __name__ == "__main__":
    main()
