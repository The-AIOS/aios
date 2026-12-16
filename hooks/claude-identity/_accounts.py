#!/usr/bin/env python3
"""
_accounts.py — the one owner of the account list, and of a credential's expiry.

The list used to be a numbered section of USER.md, read by three separate parsers
(claude-identity.sh, _watch.py, context-monitor.py). An operator-written document
was therefore a runtime input: a reworded line could drop an account from rotation
with no error, and there was nowhere to record that an account is kept but not
rotated. It now lives in a data file, machine-local and never committed:

    ~/.aios/accounts.json        override the path with AIOS_ACCOUNTS_FILE

    {"version": 1,
     "accounts": [{"email": "a@example.com", "alias": "work", "plan": "max",
                   "rotation": true, "reason": ""}],
     "history": [{"at": "2026-01-31", "note": "free text, kept for the operator"}]}

Position in `accounts` is rotation preference. Only `email` is required. A file
that fails validation stops the tool with the reason: a guessed list would rotate
to the wrong account, and that fails silently, weeks later.

Two accounts with one email (#322): a seat in a company organization and a personal
subscription can share an address. Each then carries `org`, the organizationUuid from
its oauthAccount, and its key becomes `email#org`. The key is the account's name
everywhere an email used to be: identities/<key>/, accounts-state.json, the rate-limit
cache, the swap log, the rotation list. An account without `org` keeps its email as
its key, so a list with unique emails reads and writes exactly as before. The alias
is the readable name: `claude-switch work`, `claude-switch personal`.

Migration: the first use on a machine with no data file imports the USER.md list,
in order, and keeps that section's whole text in `history`. USER.md is never
written. Once the file exists USER.md is not read for accounts.

USER_MD_PATH, when set and AIOS_ACCOUNTS_FILE is not, keeps the old behaviour: that
file is read as the list, nothing is imported and nothing can be changed. It is how
an operator with USER.md elsewhere has always pointed at it, and how a test fixture
stays away from a real list.

Credentials: this module reads `refreshTokenExpiresAt` and nothing else, and never
prints or logs a credential. A live credential arrives on stdin, never in argv.

Two dates per account are stored in ~/.aios/accounts-state.json, so a reading of who is
available never touches the credential store: a surface, a session or a script can ask
`availability --json`.

  weekly_renews_at     when the weekly window resets and usage goes back to 0%. The key
                       one for availability: a number read before this date means nothing
                       after it. Recorded by the watcher from the active account's limits.
  refresh_expires_at   when the login stops working. Saved copies keep it current for the
                       accounts not in use. The active account's saved copy can be weeks
                       old, so its date is only taken from the live credential.

CLI (driven by claude-identity.sh):
    rotation                       emails in rotation, in order
    table                          email, alias, rotation, plan, reason (unit-separated)
    resolve NAME                   email for an alias or email
    next CURRENT                   the account a manual rotation lands on
    expiry --email E | --stdin [--record E]
                                   "expired DATE" | "ok DATE" | "unknown"
    sync-expiry CURRENT            store the saved copies' dates
    availability --current C [--json | --table]
                                   who can take you, and why not
    order a,b,c --current C        reorder, showing where you would fall
    enable NAME --current C
    disable NAME [--reason R] --current C
    add EMAIL [--alias A] [--org UUID] [--plan P] [--disabled] [--reason R] --current C
    seat CLAUDE_JSON               the key of the account a .claude.json is logged in to
"""
import contextlib
import json
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
from _fs import write_json_atomic  # noqa: E402

# Text from the data file carries accents and dashes. On a Windows console stdout
# defaults to cp1252, so print() would raise on the first one (see _watch.py).
for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        try:
            _stream.reconfigure(encoding="utf-8", errors="replace")
        except (ValueError, OSError):
            pass

SCHEMA_VERSION = 1
ACCOUNT_KEYS = {"email", "alias", "org", "plan", "rotation", "reason"}
ORG_RE = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", re.I)
HISTORY_KEYS = {"at", "note"}
USER_MD_SECTION = "## Anthropic accounts"


class AccountsError(Exception):
    """The account list cannot be trusted, or a change to it was refused."""


def account_key(a: dict) -> str:
    """The account's name in every file and list: its email, or `email#org` when the
    entry names an organization (two accounts with one email)."""
    org = a.get("org", "")
    return f'{a["email"]}#{org.lower()}' if org else a["email"]


def key_email(key: str) -> str:
    return key.split("#", 1)[0]


def key_org(key: str) -> str:
    return key.split("#", 1)[1] if "#" in key else ""


# ---- paths ------------------------------------------------------------------

def accounts_file() -> str:
    return os.environ.get("AIOS_ACCOUNTS_FILE") or os.path.join(os.path.expanduser("~"), ".aios", "accounts.json")


def state_file() -> str:
    return os.path.splitext(accounts_file())[0] + "-state.json"


def log_file() -> str:
    return os.path.splitext(accounts_file())[0] + "-log.jsonl"


def identities_dir() -> str:
    sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
    from _fs import config_dir
    return os.path.join(config_dir(), "identities")


def _legacy_user_md() -> str:
    """The USER.md to read as the list, when the environment asks for the old mode."""
    if os.environ.get("AIOS_ACCOUNTS_FILE"):
        return ""
    return os.environ.get("USER_MD_PATH") or ""


def _user_md() -> str:
    # Self-located: this file is at hooks/claude-identity/, so the repo root is two
    # parents up, whether or not the operator has a ~/aios symlink.
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))
    return os.path.join(root, "USER.md")


# ---- validation -------------------------------------------------------------

def validate(data, source: str) -> dict:
    def bad(why):
        raise AccountsError(f"{source} is invalid: {why}. Fix the file; nothing was rotated or changed.")

    if not isinstance(data, dict):
        bad("the top level must be an object")
    unknown = set(data) - {"version", "accounts", "history"}
    if unknown:
        bad(f"unknown key(s) {sorted(unknown)}")
    if data.get("version") != SCHEMA_VERSION:
        bad(f"version must be {SCHEMA_VERSION}, found {data.get('version')!r}")
    accounts = data.get("accounts")
    if not isinstance(accounts, list):
        bad("`accounts` must be a list")
    seen = set()
    shared = {}
    for a in accounts:
        if isinstance(a, dict) and isinstance(a.get("email"), str):
            shared[a["email"].lower()] = shared.get(a["email"].lower(), 0) + 1
    for i, a in enumerate(accounts, 1):
        where = f"account {i}"
        if not isinstance(a, dict):
            bad(f"{where} must be an object")
        # An unknown key is almost always a typo, and a mistyped `rotation` would
        # otherwise leave the account in rotation while the file says it is out.
        unknown = set(a) - ACCOUNT_KEYS
        if unknown:
            bad(f"{where} has unknown key(s) {sorted(unknown)}")
        email = a.get("email")
        if not isinstance(email, str) or not re.fullmatch(r"[^@\s]+@[^@\s]+", email):
            bad(f"{where} needs an `email`, found {email!r}")
        if not isinstance(a.get("rotation", True), bool):
            bad(f"{email}: `rotation` must be true or false")
        for key in ("alias", "org", "plan", "reason"):
            if not isinstance(a.get(key, ""), str):
                bad(f"{email}: `{key}` must be text")
        alias = a.get("alias", "")
        if alias.startswith("-") or re.search(r"[\x1f\t\r\n,]", alias):
            bad(f"{email}: alias {alias!r} cannot start with a dash, or hold a comma or a line break")
        # `org` becomes part of a folder name, so only a UUID is accepted.
        org = a.get("org", "")
        if org and not ORG_RE.fullmatch(org):
            bad(f"{email}: `org` must be the organizationUuid from its oauthAccount, found {org!r}")
        # Two entries with one email would share identities/<email>/: saving one would
        # overwrite the other. Each needs its own organization to have a key of its own.
        if shared[email.lower()] > 1 and not org:
            bad(f"{email!r} appears twice. Two accounts with one email each need `org`, their "
                "organizationUuid (claude-whoami shows it), and an alias to tell them apart")
        if alias.lower() in shared:
            bad(f"alias {alias!r} is an email")
        for name in filter(None, (account_key(a).lower(), alias.lower())):
            if name in seen:
                bad(f"{name!r} appears twice")
            seen.add(name)
    history = data.get("history", [])
    if not isinstance(history, list):
        bad("`history` must be a list")
    for h in history:
        if not isinstance(h, dict) or set(h) - HISTORY_KEYS or not isinstance(h.get("note"), str):
            bad("each `history` entry must be an object with a text `note` and optionally `at`")
    return data


# ---- USER.md (import and legacy mode) ---------------------------------------

def parse_user_md(path: str) -> tuple:
    """(accounts, the section's text). A missing file is an empty list."""
    accounts, lines, in_sec = [], [], False
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                if line.startswith(USER_MD_SECTION):
                    in_sec = True
                elif in_sec and line.startswith("## "):
                    break
                if not in_sec:
                    continue
                lines.append(line)
                m = re.match(r"\s*\d+\.\s*`([^`]+)`(.*)$", line)
                if m:
                    entry = {"email": m.group(1), "rotation": True}
                    a = re.search(r"alias\s+\*\*([^*]+)\*\*", m.group(2))
                    if a:
                        entry["alias"] = a.group(1).strip()
                    accounts.append(entry)
    except FileNotFoundError:
        return [], ""
    except (OSError, UnicodeDecodeError) as e:
        raise AccountsError(f"could not read {path}: {type(e).__name__}: {e}")
    return accounts, "".join(lines)


# ---- reading and writing ----------------------------------------------------

@contextlib.contextmanager
def _lock():
    """One writer at a time. The watcher, every statusLine and the operator's shell
    can all reach the first-use import at once, and a change is read-modify-write."""
    path = accounts_file() + ".lock"
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "a+", encoding="utf-8") as f:
        try:
            import fcntl
        except ImportError:
            import msvcrt  # native Windows Python: LK_LOCK retries for ~10s, then raises
            f.seek(0)
            msvcrt.locking(f.fileno(), msvcrt.LK_LOCK, 1)
            try:
                yield
            finally:
                f.seek(0)
                msvcrt.locking(f.fileno(), msvcrt.LK_UNLCK, 1)
            return
        fcntl.flock(f, fcntl.LOCK_EX)
        yield  # released when the file closes


def _read_file() -> dict:
    path = accounts_file()
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (ValueError, UnicodeDecodeError) as e:
        raise AccountsError(f"{path} is not valid JSON ({e}). Fix the file; nothing was rotated or changed.")
    except OSError as e:
        raise AccountsError(f"could not read {path}: {type(e).__name__}: {e}")
    return validate(data, path)


def _write_file(data: dict) -> None:
    write_json_atomic(accounts_file(), data, ensure_ascii=False)


def _log(row: dict) -> None:
    row = {"ts": int(time.time()), **row}
    with open(log_file(), "a", encoding="utf-8") as f:
        f.write(json.dumps(row, ensure_ascii=False) + "\n")


def _unreadable_lines(text: str) -> list:
    """Numbered lines in the section that look like an account but are not `email` in
    backticks. A struck-through line is an account the operator already retired."""
    return [line.strip() for line in text.splitlines()
            if re.match(r"\s*\d+\.\s", line) and "@" in line and "~~" not in line
            and not re.match(r"\s*\d+\.\s*`[^`]+`", line)]


def _import_user_md() -> dict:
    """Create the data file from USER.md, if USER.md has a list. Returns the data.

    Read first, lock only to write: an operator with one account (nothing to import) must
    not get a lock file, a folder or a write on every whoami and statusLine. A write that
    is refused, as in a sandboxed session, returns the list for this run and leaves the
    import to the next run that can write: a traceback there broke whoami for everyone."""
    if os.path.exists(accounts_file()):
        return _read_file()
    # A log means this machine already had a list. USER.md may still carry its old
    # section, and quietly reviving it would rotate to accounts since taken out.
    # An empty list here is what missing_list_problem reports.
    if os.path.exists(log_file()):
        return {"version": SCHEMA_VERSION, "accounts": [], "history": []}
    path = _user_md()
    accounts, text = parse_user_md(path)
    data = {"version": SCHEMA_VERSION, "accounts": accounts, "history": []}
    if not accounts:
        return data  # nothing to migrate: a new install or one account, no file
    skipped = _unreadable_lines(text)
    # A line that looks like an account and does not parse would be dropped for good by an
    # import (afterwards, fixing USER.md has no effect), so nothing is written while one
    # exists. This run still uses the accounts it can read, as before the list moved:
    # refusing outright switched off rotation, whoami and switch for one sloppy line.
    if skipped:
        for line in skipped:
            print(f"claude-identity: {path} has an account line it cannot read: {line[:80]!r}. "
                  "Write the email in backticks, as 1. `you@example.com`, or remove the line. "
                  "The list is not imported until then; the readable accounts are used.", file=sys.stderr)
        validate(data, f"the list in {path}")
        return data
    data["history"].append({
        "at": time.strftime("%Y-%m-%d"),
        "note": "Imported from USER.md. The section's text at that moment:\n\n" + text.strip(),
    })
    validate(data, f"the list in {path}")
    try:
        with _lock():
            if os.path.exists(accounts_file()):  # another process won the race
                return _read_file()
            _write_file(data)
            _log({"action": "import", "from": path, "order": [a["email"] for a in accounts]})
    except OSError:
        pass  # not writable here (a sandbox): use the list for this run, import next time
    return data


def load() -> dict:
    legacy = _legacy_user_md()
    if legacy:
        accounts, _ = parse_user_md(legacy)
        return validate({"version": SCHEMA_VERSION, "accounts": accounts}, f"the list in {legacy}")
    if os.path.exists(accounts_file()):
        return _read_file()
    return _import_user_md()


def missing_list_problem() -> str:
    """Why an empty list is a fault here, or "". Zero accounts is how a one-account
    install legitimately looks, and it must stay quiet. On a machine that has had a
    rotation (a change was logged, or two identities are captured), it means the list
    was lost, and rotation is off with nothing to show for it until the day of the cap."""
    if _legacy_user_md() or load()["accounts"]:
        return ""
    captured = 0
    try:
        for name in os.listdir(identities_dir()):
            if os.path.isfile(os.path.join(identities_dir(), name, "keychain.json")):
                captured += 1
    except OSError:
        pass
    if os.path.exists(log_file()):
        return (f"no account list: {accounts_file()} is missing or empty, and this machine had one, so "
                "rotation is off. USER.md is not re-imported, since it may be older than the lost list. "
                "Add them back with: claude-switch --add <email>")
    if captured >= 2:
        return (f"no account list: {captured} identities are captured, but {accounts_file()} is missing or "
                "empty and USER.md has no list to import, so rotation is off. "
                "Add them with: claude-switch --add <email>")
    return ""


def rotation() -> list:
    """The keys in rotation, in order. A key is the email unless the entry has `org`."""
    return [account_key(a) for a in load()["accounts"] if a.get("rotation", True)]


def aliases() -> dict:
    """{key: alias} for the statusline, which must render even with a broken file."""
    try:
        return {account_key(a): a["alias"] for a in load()["accounts"] if a.get("alias")}
    except Exception:
        return {}


def resolve(name: str, data: dict = None) -> str:
    """The key for an alias, key or email; an unknown email passes through, because a
    captured account does not have to be listed to be switched to by hand. An email
    that two accounts share names neither, so it is refused, never guessed."""
    try:
        accts = (data or load())["accounts"]
    except AccountsError:
        if "@" in name:
            return name  # a broken list must not block switching by email
        raise
    for a in accts:
        if name.lower() in (account_key(a).lower(), a.get("alias", "").lower()):
            return account_key(a)
    same = [a for a in accts if a["email"].lower() == name.lower()]
    if len(same) == 1:
        return account_key(same[0])
    if same:
        names = ", ".join(a.get("alias") or account_key(a) for a in same)
        raise AccountsError(f"{name} is {len(same)} accounts, one per organization. Name one: {names}")
    if "@" in name:
        return name
    raise AccountsError(f"no account or alias named {name!r}. See: claude-switch --list")


def seat_key(oauth, data: dict = None) -> str:
    """The key of the account an oauthAccount object belongs to, or "" when it names none.

    The email alone, unless the list gives that email an `org`: then email#organizationUuid,
    so a login to one organization is never filed under the other's key. A login to an
    organization the list does not name gets a key of its own, outside the rotation. With
    no organizationUuid to tell them apart it is "", and nothing is saved under a guess."""
    if not isinstance(oauth, dict):
        return ""
    email = oauth.get("emailAddress") or ""
    if not isinstance(email, str) or not email:
        return ""
    org = str(oauth.get("organizationUuid") or "").lower()
    try:
        accts = (data or load())["accounts"]
    except AccountsError:
        # A broken list still names a saved pair identity by its folder.
        if org and os.path.isdir(os.path.join(identities_dir(), f"{email}#{org}")):
            return f"{email}#{org}"
        return email
    same = [a for a in accts if a["email"].lower() == email.lower()]
    if not any(a.get("org") for a in same):
        return email
    for a in same:
        if org and a.get("org", "").lower() == org:
            return account_key(a)
    return f"{email}#{org}" if ORG_RE.fullmatch(org) else ""


def seat_key_of_file(path: str) -> str:
    with open(path, encoding="utf-8") as f:
        d = json.load(f)
    return seat_key(d.get("oauthAccount") if isinstance(d, dict) else None)


# ---- expiry -----------------------------------------------------------------

def blob_refresh_expiry(text: str):
    """refreshTokenExpiresAt in seconds, or None when the blob does not state one."""
    try:
        oauth = json.loads(text).get("claudeAiOauth", {})
        return float(oauth["refreshTokenExpiresAt"]) / 1000
    except (ValueError, TypeError, KeyError, AttributeError):
        return None


def saved_refresh_expiry(email: str):
    try:
        with open(os.path.join(identities_dir(), email, "keychain.json"), encoding="utf-8") as f:
            return blob_refresh_expiry(f.read())
    except (OSError, UnicodeDecodeError):
        return None


def _day(ts: float) -> str:
    return time.strftime("%Y-%m-%d", time.localtime(ts))


def expiry_verdict(ts) -> str:
    if ts is None:
        return "unknown"
    return ("expired " if ts < time.time() else "ok ") + _day(ts)


def saved_problem(email: str) -> str:
    """Why switching to this saved identity would end at a login screen, or "".

    An account that states no expiry is not a problem: the field is absent from
    older credentials, and absence of evidence must not take one out of rotation."""
    ts = saved_refresh_expiry(email)
    if ts is not None and ts < time.time():
        return f"refresh token expired {_day(ts)}, needs a new login"
    return ""


def stored_state() -> dict:
    """{email: {"weekly_renews_at", "refresh_expires_at", "refresh_source", ...}}. Dates
    only, never a credential."""
    try:
        with open(state_file(), encoding="utf-8") as f:
            data = json.load(f)
        return {k: v for k, v in data.items() if isinstance(v, dict)} if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _store(email: str, **fields) -> None:
    # Old mode writes nothing: USER_MD_PATH is how a test fixture points at its list,
    # usually with the real HOME still in place.
    if _legacy_user_md():
        return
    known = stored_state().get(email, {})
    if all(known.get(k) == v for k, v in fields.items()):
        return  # the watcher asks on every tick; most of the time nothing moved
    try:
        with _lock():
            data = stored_state()
            data[email] = {**data.get(email, {}), **fields}
            write_json_atomic(state_file(), data)
    except OSError:
        pass  # dates only, re-derived next time: a refused write (a sandbox) must not break the caller


def record_expiry(email: str, ts, source: str) -> None:
    if ts is not None:
        _store(email, refresh_expires_at=ts, refresh_source=source)


def record_weekly_renewal(email: str, ts) -> None:
    if isinstance(ts, (int, float)) and not isinstance(ts, bool) and ts > 0:
        _store(email, weekly_renews_at=ts)


def sync_saved_expiry(current: str) -> None:
    """Store the saved copies' dates, leaving out the active account: its copy can be old."""
    for a in load()["accounts"]:
        if account_key(a) != current:
            record_expiry(account_key(a), saved_refresh_expiry(account_key(a)), "saved")


def next_for_manual_rotation(current: str) -> tuple:
    """(target, skipped). One position forward and wrapping, past expired accounts."""
    accts = rotation()
    start = accts.index(current) + 1 if current in accts else 0
    skipped = []
    for email in accts[start:] + accts[:start]:
        if email == current:
            continue
        why = saved_problem(email)
        if not why:
            return email, skipped
        skipped.append(f"{email} ({why})")
    return "", skipped


# ---- changes ----------------------------------------------------------------

def _fall_target(current: str) -> str:
    """Where the watcher would send this seat right now, from its own decision."""
    import _watch
    t5, t7 = _watch.thresholds()
    target, why = _watch.pick_target(current, t5, t7)
    return target or f"nowhere ({why})"


def _refuse_in_legacy() -> None:
    if _legacy_user_md():
        raise AccountsError(
            "USER_MD_PATH is set, so the list is read from that file and cannot be changed "
            f"here. Unset it to move to {accounts_file()}."
        )


def _apply(action: str, current: str, change, **log_fields) -> None:
    """Run `change` on the list under the lock, showing and logging where the seat
    falls before and after. Reordering moves a fallback without a single error, and
    the symptom is a surprising rotation much later, so the effect is always shown."""
    _refuse_in_legacy()
    load()  # first use: import before taking the lock this needs
    before_fall = _fall_target(current)
    with _lock():
        data = _read_file() if os.path.exists(accounts_file()) else {
            "version": SCHEMA_VERSION, "accounts": [], "history": []}
        before = [account_key(a) for a in data["accounts"] if a.get("rotation", True)]
        change(data)
        validate(data, "the requested change")
        _write_file(data)
        after = [account_key(a) for a in data["accounts"] if a.get("rotation", True)]
    after_fall = _fall_target(current)
    _log({"action": action, "from": current, "before": before, "after": after,
          "fall_before": before_fall, "fall_after": after_fall, **log_fields})
    print(f"Rotation: {' > '.join(after) or '(empty)'}")
    print(f"From {current or 'no active account'}, you would fall to:")
    print(f"  before: {before_fall}")
    print(f"  after:  {after_fall}")
    print(f"Logged to {log_file()}")


def _find(data: dict, name: str) -> dict:
    email = resolve(name, data)
    for a in data["accounts"]:
        if account_key(a) == email:
            return a
    raise AccountsError(f"{name} is not in {accounts_file()}. Add it with: claude-switch --add {name}")


def cmd_order(names: list, current: str) -> None:
    def change(data):
        wanted = [resolve(n, data) for n in names]
        enabled = [account_key(a) for a in data["accounts"] if a.get("rotation", True)]
        if len(set(wanted)) != len(wanted) or set(wanted) != set(enabled):
            raise AccountsError(
                "--order must name every account in rotation exactly once.\n"
                f"  in rotation: {', '.join(enabled)}\n  given:       {', '.join(wanted)}\n"
                "Use --enable or --disable to change who is in it."
            )
        by_email = {account_key(a): a for a in data["accounts"]}
        rest = [a for a in data["accounts"] if not a.get("rotation", True)]
        data["accounts"] = [by_email[e] for e in wanted] + rest
    _apply("order", current, change)


def cmd_enable(name: str, current: str) -> None:
    def change(data):
        a = _find(data, name)
        a["rotation"] = True
        a.pop("reason", None)
    _apply("enable", current, change, account=name)
    # Allowed, because the order of `/login` and --enable is the operator's. Said
    # out loud, because the watcher will pass over this account until it is renewed.
    why = saved_problem(resolve(name))
    if why:
        print(f"warning: {name}: {why}. The watcher skips it until then.", file=sys.stderr)


def cmd_disable(name: str, reason: str, current: str) -> None:
    def change(data):
        a = _find(data, name)
        a["rotation"] = False
        if reason:
            a["reason"] = reason
    _apply("disable", current, change, account=name, reason=reason)


def cmd_add(email: str, alias: str, plan: str, disabled: bool, reason: str, current: str, org: str = "") -> None:
    def change(data):
        entry = {"email": email, "rotation": not disabled}
        if alias:
            entry["alias"] = alias
        if org:
            entry["org"] = org
        if plan:
            entry["plan"] = plan
        if reason:
            entry["reason"] = reason
        data["accounts"].append(entry)
    _apply("add", current, change, account=email, **({"org": org} if org else {}))


# ---- CLI --------------------------------------------------------------------

def _cli(argv: list) -> None:
    import argparse  # here, not at the top: the statusLine path never needs it
    p = argparse.ArgumentParser(prog="_accounts.py")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("rotation")
    sub.add_parser("table")
    sub.add_parser("resolve").add_argument("name")
    sub.add_parser("next").add_argument("current", nargs="?", default="")
    x = sub.add_parser("expiry")
    x.add_argument("--email")
    x.add_argument("--stdin", action="store_true")
    x.add_argument("--record", default="")
    sub.add_parser("sync-expiry").add_argument("current", nargs="?", default="")
    v = sub.add_parser("availability")
    v.add_argument("--current", default="")
    v.add_argument("--json", action="store_true")
    v.add_argument("--table", action="store_true")
    o = sub.add_parser("order")
    o.add_argument("names")
    o.add_argument("--current", default="")
    e = sub.add_parser("enable")
    e.add_argument("name")
    e.add_argument("--current", default="")
    d = sub.add_parser("disable")
    d.add_argument("name")
    d.add_argument("--reason", default="")
    d.add_argument("--current", default="")
    a = sub.add_parser("add")
    a.add_argument("email")
    a.add_argument("--alias", default="")
    a.add_argument("--org", default="")
    a.add_argument("--plan", default="")
    a.add_argument("--disabled", action="store_true")
    a.add_argument("--reason", default="")
    a.add_argument("--current", default="")
    sub.add_parser("seat").add_argument("claude_json")
    args = p.parse_args(argv)

    if args.cmd == "rotation":
        for email in rotation():
            print(email)
    elif args.cmd == "table":
        data = load()
        for a in data["accounts"]:
            # \x1f, not a tab: `read` collapses runs of a whitespace IFS, so an account
            # with no alias would shift every field after it.
            print("\x1f".join([account_key(a), a.get("alias", ""), "1" if a.get("rotation", True) else "0",
                               a.get("plan", ""), " ".join(a.get("reason", "").split())]))
    elif args.cmd == "resolve":
        print(resolve(args.name))
    elif args.cmd == "next":
        target, skipped = next_for_manual_rotation(args.current)
        for s in skipped:
            print(f"skipping {s}", file=sys.stderr)
        print(target)
    elif args.cmd == "expiry":
        ts = blob_refresh_expiry(sys.stdin.read()) if args.stdin else saved_refresh_expiry(args.email or "")
        if args.record:
            record_expiry(args.record, ts, "live")
        print(expiry_verdict(ts))
    elif args.cmd == "sync-expiry":
        sync_saved_expiry(args.current)
    elif args.cmd == "availability":
        import _watch
        rows = _watch.availability(args.current)
        if args.json:
            print(json.dumps(rows, indent=2, ensure_ascii=False))
        elif args.table:
            for r in rows:
                print("\x1f".join([r["email"], r["alias"], "1" if r["rotation"] else "0",
                                   r["plan"], " ".join(r["reason"].split()), r["detail"]]))
        else:
            for r in rows:
                print(f'{r["email"]}: {r["state"]}{" — " + r["detail"] if r["detail"] else ""}')
    elif args.cmd == "order":
        cmd_order([n.strip() for n in args.names.split(",") if n.strip()], args.current)
    elif args.cmd == "enable":
        cmd_enable(args.name, args.current)
    elif args.cmd == "disable":
        cmd_disable(args.name, args.reason, args.current)
    elif args.cmd == "add":
        cmd_add(args.email, args.alias, args.plan, args.disabled, args.reason, args.current, args.org)
    elif args.cmd == "seat":
        print(seat_key_of_file(args.claude_json))


if __name__ == "__main__":
    try:
        _cli(sys.argv[1:])
    except AccountsError as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(2)
