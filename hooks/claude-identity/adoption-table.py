#!/usr/bin/env python3
"""
adoption-table.py — after a rotation, which open session is on which account.

Read-only. Reads each session's own usage reading (rate-limit-sessions/, written by
_cache.py from the status line), the session registry and the swap log, and prints
one row per session:

    SESSION   LAST RESPONSE   VS ROTATION   VERDICT

VERDICT is judged the same way the watcher's adoption check judges it (one
implementation, _watch.judge_sessions):

    adopted       answered by the API after the rotation, on the new account
    lagging       answered after the rotation, still on the previous account
    no data       no API response since the rotation (the session has not made a
                  request yet, or has no reading at all) — not the same as lagging

LAST RESPONSE is when the API last answered the session (from its transcript), not
when the status line last refreshed: a refresh repeats the last response's numbers.
    undetermined  a manual rotation whose accounts the weekly reset cannot tell apart

Usage:  adoption-table.py [--json]

Writes nothing, rotates nothing, restarts nothing, and never reads a credential.
"""
import importlib.util
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.realpath(__file__))


def load_watch():
    spec = importlib.util.spec_from_file_location("aios_watch", os.path.join(HERE, "_watch.py"))
    w = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(w)
    return w


def _clock(ts) -> str:
    return time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(ts)) if ts else "-"


def build(w) -> dict:
    """{"rotation": {...} | None, "judged_by": str, "rows": [...]}."""
    last = w.last_actual_swap()
    readings = w.session_readings()
    swap_ts = int(last.get("ts") or 0) if last else 0
    rows = []
    judged_by = ""
    if last:
        reason = last.get("reason") or ""
        key = "seven_day_pct" if reason.startswith("7d") else "five_hour_pct"
        j = w.judge_sessions(last, readings, key)
        judged_by = j["judged_by"]
        for verdict, group in (("lagging", j["lagging"]), ("undetermined", j["undetermined"]),
                               ("no data", j["no_data"]), ("adopted", j["adopted"])):
            for r in group:
                rows.append((verdict, r))
    else:
        rows = [("no data", r) for r in readings]

    out_rows = []
    for verdict, r in rows:
        at = w._num(r.get("last_response_at")) or 0
        out_rows.append({
            "session": w._session_label(r),
            "session_id": r.get("session_id") or "",
            "last_response": int(at) if at else None,
            "vs_rotation": ("after" if w.answered_after(r, swap_ts) else "before") if swap_ts else "no rotation",
            "verdict": verdict,
            "seven_day_resets_at": w._num(r.get("seven_day_resets_at")),
        })

    # Open sessions that have never filed a reading: they exist, and say nothing yet.
    seen = {row["session_id"] for row in out_rows}
    for name, entry in sorted(w.live_sessions().items()):
        sid = entry.get("sessionId") or ""
        if sid and sid in seen:
            continue
        out_rows.append({"session": name, "session_id": sid, "last_response": None,
                         "vs_rotation": "no reading", "verdict": "no data",
                         "seven_day_resets_at": None})

    order = {"lagging": 0, "undetermined": 1, "no data": 2, "adopted": 3}
    out_rows.sort(key=lambda x: (order.get(x["verdict"], 9), x["session"]))
    rotation = None
    if last:
        rotation = {"ts": swap_ts, "from": last.get("from") or "", "reason": last.get("reason") or ""}
    return {"rotation": rotation, "judged_by": judged_by, "rows": out_rows}


def render(t: dict) -> str:
    lines = []
    rot = t["rotation"]
    if rot:
        lines.append(f"last rotation: {_clock(rot['ts'])}  from {rot['from'] or '?'}  "
                     f"({rot['reason'] or 'no reason'})  judged by {t['judged_by']}")
    else:
        lines.append("no rotation in the swap log: every session is 'no data'")
    rows = t["rows"]
    w1 = max([len("SESSION")] + [len(r["session"]) for r in rows])
    lines.append(f"{'SESSION':<{w1}}  {'LAST RESPONSE':<19}  {'VS ROTATION':<11}  VERDICT")
    for r in rows:
        lines.append(f"{r['session']:<{w1}}  {_clock(r['last_response']):<19}  "
                     f"{r['vs_rotation']:<11}  {r['verdict']}")
    counts = {}
    for r in rows:
        counts[r["verdict"]] = counts.get(r["verdict"], 0) + 1
    lines.append("  ".join(f"{k}: {counts.get(k, 0)}" for k in ("adopted", "lagging", "no data", "undetermined")))
    return "\n".join(lines)


def main(argv) -> int:
    w = load_watch()
    t = build(w)
    if "--json" in argv:
        print(json.dumps(t, indent=2))
    else:
        print(render(t))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
