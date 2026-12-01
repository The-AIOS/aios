#!/usr/bin/env bash

# ── Resolve a python that RUNS (Windows) ─────────────────────────────────────
# Same probe as tests/pipeline-executor-status.test.sh: on Windows `python3` can be
# a Store alias that exits 49 and prints nothing. $PYBIN is used UNQUOTED so
# `py -3` word-splits.
PYBIN=""
for _cand in python3 python "py -3"; do
  if $_cand -c 'import sys' >/dev/null 2>&1; then PYBIN="$_cand"; break; fi
done
if [ -z "$PYBIN" ]; then
  echo "SKIP: no working Python found (tried python3, python, py -3)" >&2
  exit 0
fi

# ─────────────────────────────────────────────────────────────────────────────
# Slack in the daily plan must say what is true for the token the operator has
#
# The executor's Slack readers were written against a BROWSER session token
# (xoxc- + cookie), where conversations.list carries `unread_count`. With a
# Slack app's USER token (xoxp-) the same call answers ok with no unread field at
# all, so /today printed "No unread conversations." over real unreads — a silence,
# not an error (#479). The same file read only the first page of the list, and
# read public channels the operator never joined.
#
# Every Slack response here is fabricated: no network, no real token. A fake
# `requests` module is injected before the executor imports it, and each call
# is recorded so the test can also assert what was NOT called.
#
# EXEC may be overridden to point the same assertions at another copy of the
# executor (e.g. the one on main, to watch them fail).
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
EXEC="${EXEC:-hooks/pipeline/pipeline-executor.py}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

$PYBIN - "$EXEC" "$TMP" <<'PY'
import importlib.util, json, sys, types
from datetime import timezone
from pathlib import Path

EXEC, TMP = sys.argv[1], Path(sys.argv[2])
PASS = FAIL = 0
def ok(msg):
    global PASS; PASS += 1; print(f"  ok   {msg}")
def no(msg, why=""):
    global FAIL; FAIL += 1; print(f"  FAIL {msg}\n     {why}")
def check(cond, msg, why=""):
    ok(msg) if cond else no(msg, why)

# ── fake Slack ───────────────────────────────────────────────────────────────
CALLS, ROUTES = [], {}
class Resp:
    def __init__(self, body, status=200, headers=None):
        self.body, self.status_code, self.headers = body, status, headers or {}
    def json(self):
        return self.body
def get(url, params=None, headers=None, cookies=None, timeout=None):
    method = url.rsplit("/", 1)[1]
    CALLS.append((method, dict(params or {})))
    route = ROUTES.get(method)
    if route is None:
        return Resp({"ok": False, "error": "unknown_method_in_test"})
    body = route(dict(params or {}))
    return body if isinstance(body, Resp) else Resp(body)
fake = types.ModuleType("requests"); fake.get = get
sys.modules["requests"] = fake

spec = importlib.util.spec_from_file_location("pipeline_executor", EXEC)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
mod.log = lambda *a, **k: None
mod.ZoneInfo = lambda name: timezone.utc  # Windows runners may lack tzdata

def use_token(token):
    p = TMP / f"tokens-{token[:4]}.json"
    p.write_text(json.dumps({"SLACK_TOKEN": token, "SLACK_COOKIE": "c"}), encoding="utf-8")
    mod.SLACK_TOKENS_PATH = p

def reset(**routes):
    CALLS.clear(); ROUTES.clear(); ROUTES.update(routes)

def called(method):
    return [p for m, p in CALLS if m == method]

def paged_list(*pages):
    """conversations.list answering page N for cursor 'pN'."""
    def route(params):
        i = int(params.get("cursor", "p0")[1:])
        body = {"ok": True, "channels": pages[i]}
        if i + 1 < len(pages):
            body["response_metadata"] = {"next_cursor": f"p{i+1}"}
        return body
    return route

USERS = {"ok": True, "members": [{"id": "U1", "real_name": "Ana"}, {"id": "UME", "real_name": "Me"}]}

def run(fn, *a):
    try:
        return fn(*a), None
    except Exception as ex:
        return None, ex

# ═════════════════════════════════════════════════════════════════════════════
print("── every page of conversations.list is read; only joined conversations count ──")
use_token("xoxc-browser")
reset(**{
    "conversations.list": paged_list(
        [{"id": "C1", "name": "general", "is_member": True, "unread_count": 2},
         {"id": "C9", "name": "outsiders", "is_member": False, "unread_count": 5}],
        [{"id": "D1", "is_im": True, "user": "U1", "unread_count": 1}],
    ),
    "users.list": lambda p: USERS,
})
out, ex = run(mod.slack_unreads)
check(ex is None, "browser-token unreads run", repr(ex))
out = out or ""
check("- Ana: 1 unread" in out, "a conversation on page 2 is read", out)
check("outsiders" not in out, "a public channel the operator never joined is ignored", out)
check(out.startswith("2 conversations with unreads"), "the count covers both pages and nothing else", out)

print("── the recap fetches history only from joined conversations, on every page ──")
reset(**{
    "conversations.list": paged_list(
        [{"id": "C1", "name": "general", "is_member": True},
         {"id": "C9", "name": "outsiders", "is_member": False}],
        [{"id": "C2", "name": "late-page", "is_member": True}],
    ),
    "users.list": lambda p: USERS,
    "conversations.history": lambda p: {"ok": True, "messages": [{"user": "U1", "text": f"hi from {p['channel']}"}]},
})
out, ex = run(mod.slack_daily_recap, [], "UTC")
fetched = {p["channel"] for p in called("conversations.history")}
check("C2" in fetched, "the recap reads a conversation on page 2", sorted(fetched))
check("C9" not in fetched, "the recap does not read a channel the operator never joined", sorted(fetched))

print(f"\n{PASS} passed, {FAIL} failed")
sys.exit(1 if FAIL else 0)
PY
