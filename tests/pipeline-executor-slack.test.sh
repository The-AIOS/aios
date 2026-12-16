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
# The output carries ── and →; a Windows console (cp1252) would raise on them.
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8
TMP="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$TMP"' EXIT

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
check(out == "2 conversations with unreads:\n- general: 2 unread\n- Ana: 1 unread",
      "the list is both pages and nothing else", repr(out))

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

print("── a browser session token is read exactly as before: counts from the list, nothing else ──")
use_token("xoxc-browser")
reset(**{
    "conversations.list": paged_list([
        {"id": "C1", "name": "general", "is_member": True, "unread_count": 2},
        {"id": "D1", "is_im": True, "user": "U1", "unread_count": 1},
        {"id": "C2", "name": "quiet", "is_member": True, "unread_count": 0},
    ]),
    "users.list": lambda p: USERS,
})
out, ex = run(mod.slack_unreads)
check(out == "2 conversations with unreads:\n- general: 2 unread\n- Ana: 1 unread",
      "same output as before for a browser token", repr(out) if ex is None else repr(ex))
check(not called("search.messages") and not called("conversations.info") and not called("auth.test"),
      "no search, info or auth call is made for a browser token", [m for m, _ in CALLS])

print("── an app user token (no unread_count in the list) still reports unreads ──")
use_token("xoxp-app")
APP_LIST = paged_list(
    [{"id": "C1", "name": "general", "is_member": True},
     {"id": "C2", "name": "quiet", "is_member": True},
     {"id": "CX", "name": "outsiders", "is_member": False}],
    [{"id": "D1", "is_im": True, "user": "U1"}],
)
def msg(cid, ts, user="U1", reply=False):
    link = f"https://x.slack.com/archives/{cid}/p{ts}" + (f"?thread_ts=100.0&cid={cid}" if reply else "")
    return {"channel": {"id": cid}, "ts": ts, "user": user, "permalink": link}
SEARCH_PAGES = [
    [msg("C1", "105.0"), msg("C1", "106.0", user="UME"), msg("C1", "107.0", reply=True),
     msg("C1", "103.0"), msg("D1", "200.0"), msg("CX", "300.0")],
    [msg("C1", "108.0")],
]
def search(params):
    i = int(params.get("page", 1)) - 1
    return {"ok": True, "messages": {"matches": SEARCH_PAGES[i], "paging": {"pages": len(SEARCH_PAGES)}}}
INFO = {
    "C1": {"ok": True, "channel": {"id": "C1", "last_read": "104.0"}},
    "D1": {"ok": True, "channel": {"id": "D1", "last_read": "150.0", "unread_count": 3, "unread_count_display": 3}},
}
APP_ROUTES = {
    "conversations.list": APP_LIST,
    "auth.test": lambda p: {"ok": True, "user_id": "UME"},
    "search.messages": search,
    "conversations.info": lambda p: INFO.get(p["channel"], {"ok": False, "error": "channel_not_found"}),
    "users.list": lambda p: USERS,
}
reset(**APP_ROUTES)
out, ex = run(mod.slack_unreads)
check(ex is None, "app-token unreads run", repr(ex))
out = out or ""
check(not out.startswith("No unread"), "real unreads are not reported as none", out)
check("- Ana: 3 unread" in out, "a DM uses the count conversations.info gives it", out)
check("- general: 2 unread" in out,
      "a channel counts others' top-level messages newer than last_read, across search pages", out)
check(out.startswith("2 conversations with unreads"), "only conversations with unreads are listed", out)
check(f"{mod.SLACK_UNREAD_WINDOW_DAYS} days" in out if hasattr(mod, "SLACK_UNREAD_WINDOW_DAYS") else False,
      "the output names the window it could see", out)
info_ids = sorted(p["channel"] for p in called("conversations.info"))
check(info_ids == ["C1", "D1"],
      "conversations.info runs only on joined conversations with recent messages", info_ids)

print("── when the app-token path cannot tell, it says so instead of 'no unreads' ──")
reset(**dict(APP_ROUTES, **{"search.messages": lambda p: {"ok": False, "error": "missing_scope", "needed": "search:read"}}))
out, ex = run(mod.slack_unreads)
check(out is None or not str(out).startswith("No unread"), "a failed search is not reported as no unreads", repr(out))
check(ex is not None and "could not read Slack unreads" in str(ex) and "search:read" in str(ex),
      "the failure names itself and the missing scope", repr(ex))

reset(**dict(APP_ROUTES, **{"conversations.info": lambda p: (
    Resp({"ok": False, "error": "ratelimited"}, status=429, headers={"Retry-After": "30"}) if p["channel"] == "D1"
    else INFO[p["channel"]])}))
out, ex = run(mod.slack_unreads)
out = out or repr(ex)
check("- general: 2 unread" in out and "ratelimited" in out,
      "a conversation that could not be checked is reported, the rest still are", out)

reset(**dict(APP_ROUTES, **{"conversations.info": lambda p: {"ok": False, "error": "missing_scope"}}))
out, ex = run(mod.slack_unreads)
check(ex is not None and "could not read Slack unreads" in str(ex),
      "when no conversation could be checked, it is an error", repr(out))

print("── the no-counts path stays inside its time budget and says what it skipped ──")
use_token("xoxp-app")
reset(**dict(APP_ROUTES, **{"conversations.info": lambda p: (
    Resp({"ok": False, "error": "ratelimited"}, status=429, headers={"Retry-After": "0"})
    if p["channel"] == "D1" and len([c for c in called("conversations.info") if c["channel"] == "D1"]) == 1
    else INFO[p["channel"]])}))
out, ex = run(mod.slack_unreads)
check(out is not None and "- Ana: 3 unread" in out, "a short Retry-After is waited out once and the call retried",
      repr(out) if ex is None else repr(ex))

reset(**dict(APP_ROUTES, **{"search.messages": lambda p: {"ok": True, "messages": {"matches": [], "paging": {"pages": 1}}}}))
out, ex = run(mod.slack_unreads)
check(out is not None and out.startswith("No unread conversations.") and "7 days" in out,
      "no recent messages is 'no unreads' WITH the window it looked at", repr(out) if ex is None else repr(ex))

def many_pages(params):
    return {"ok": True, "messages": {"matches": [msg("C1", "105.0")], "paging": {"pages": 9}}}
reset(**dict(APP_ROUTES, **{"search.messages": many_pages}))
out, ex = run(mod.slack_unreads)
check(len(called("search.messages")) == getattr(mod, "SLACK_SEARCH_MAX_PAGES", 5) and out is not None and "Search stopped after" in out,
      "the search stops at its page cap and says the window is shorter",
      f"{len(called('search.messages'))} calls; {out!r}")

saved = getattr(mod, "SLACK_UNREADS_BUDGET_S", None)
mod.SLACK_UNREADS_BUDGET_S = 0
reset(**APP_ROUTES)
out, ex = run(mod.slack_unreads)
mod.SLACK_UNREADS_BUDGET_S = saved
check(not called("conversations.info") and ex is not None and "time budget" in str(ex),
      "a spent budget makes no more calls and fails naming the budget", repr(out) if ex is None else repr(ex))

print("── a recap conversation that could not be read is reported, not dropped ──")
use_token("xoxp-app")
RECAP_LIST = paged_list([{"id": "C1", "name": "general", "is_member": True},
                         {"id": "C2", "name": "ops", "is_member": True}])
reset(**{
    "conversations.list": RECAP_LIST,
    "users.list": lambda p: USERS,
    "conversations.history": lambda p: (
        {"ok": True, "messages": [{"user": "U1", "text": "shipped"}]} if p["channel"] == "C1"
        else {"ok": False, "error": "missing_scope"}),
})
out, ex = run(mod.slack_daily_recap, [], "UTC")
out = out or repr(ex)
check("shipped" in out and "missing_scope" in out and "1 of 2" in out,
      "the readable conversation is shown and the unreadable one is counted", out)
reset(**{
    "conversations.list": RECAP_LIST,
    "users.list": lambda p: USERS,
    "conversations.history": lambda p: Resp({"ok": False, "error": "ratelimited"}, status=429, headers={"Retry-After": "60"}),
})
out, ex = run(mod.slack_daily_recap, [], "UTC")
check(out is None or "No Slack activity" not in str(out),
      "a recap whose every read failed does not say 'no activity'", repr(out))
check(ex is not None and "ratelimited" in str(ex), "it is an error naming the cause", repr(ex))

print("── the fix advice matches the token type ──")
hint = getattr(mod, "_slack_fix_hint", None)
if hint is None:
    no("the fix advice is computed per token type", "no _slack_fix_hint: one fixed line sends every operator to Chrome")
else:
    use_token("xoxp-app"); h = hint()
    check("Chrome" not in h and "browser" in h and "missing_scope" in h,
          "an app user token is not sent to re-extract from Chrome", h)
    use_token("xoxc-browser"); h = hint()
    check("Chrome" in h, "a browser session token still gets the Chrome re-extraction advice", h)
    use_token("xoxb-bot"); h = hint()
    check("xoxp" in h and "Chrome" not in h, "a bot token is pointed at a user token", h)
src = Path(EXEC).read_text(encoding="utf-8")
check("Slack browser tokens expired" not in src,
      "no fixed 'browser tokens expired' line is left in the output", "it fires for every token type")

print(f"\n{PASS} passed, {FAIL} failed")
sys.exit(1 if FAIL else 0)
PY
