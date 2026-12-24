#!/usr/bin/env bash
# tests/inbox-contract-4.test.sh
#
# Contract 4 has two implementations outside this repo (the App and Glass) and one inside it (the
# spawn wrappers). The conformance fixture is what all of them run against, so it must parse, and
# the spec, the fixture and both wrappers must agree that `advisor` is accepted and has no effect
# (Claude Code turns its advisor off, #646).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
D="$ROOT/skills/aios/orchestration-ladder"
PYBIN="${PYBIN:-python3}"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; [ -n "${2:-}" ] && echo "      $2"; FAIL=$((FAIL+1)); }

T="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
# The checker goes to a file: bash 3.2 cannot parse a quoted heredoc inside $( ).
cat > "$T/check.py" <<'PY'
import json, re, sys
fx, spec, sh, ps = sys.argv[1:5]
d = json.load(open(fx, encoding="utf-8")); cases = d["cases"] if isinstance(d, dict) else d
bad = [c.get("case") for c in cases if not {"case", "request", "expect"} <= set(c)]
print("SHAPE", "ok" if not bad else "missing keys in: %s" % bad)
s = open(spec, encoding="utf-8").read()
sec = s.split("### `advisor`")[1].split("\n## ")[0] if "### `advisor`" in s else ""
print("SPEC", "ok" if "accepted, and has no effect" in s and "never\n  dead-lettered" in sec and not re.search(r"claude-(opus|sonnet|haiku|fable)-", sec)
      else "the spec does not say the advisor field is accepted, inert and never refused")
adv = [c for c in cases if "advisor" in c["request"]]
wrong = [c["case"] for c in adv if not (c["expect"].get("accept") is True and "--settings" in c["expect"].get("launch_args_absent", []))
         or "advisor_model" in c["expect"] or "dead_letter_field" in c["expect"]]
# One of each shape a request can hold: a rung, a model id, and a value that is neither.
vals = [c["request"]["advisor"] for c in adv]
shapes = [any(v in ("frontier", "judgment", "scale", "fast") for v in vals), any(v.startswith("claude-") for v in vals), any('"' in v for v in vals)]
print("FIXTURE", "ok" if not wrong and all(shapes) else "advisor cases that refuse or apply it: %s; shapes present: %s" % (wrong, shapes))
for name, path in (("SH", sh), ("PS", ps)):
    w = open(path, encoding="utf-8").read()
    left = [x for x in ("advisorModel", "CLAUDE_ADVISOR_MODEL", "You have an advisor") if x in w]
    print(name, "ok" if not left and "turns its advisor off" in w else "still applies it: %s" % (left or "no line saying it is retired"))
PY
out=$($PYBIN "$T/check.py" "$D/inbox-contract-4.conformance.json" "$D/inbox-contract-4.md" "$ROOT/hooks/claude-identity/install-wrappers.sh" "$ROOT/hooks/claude-identity/install-wrappers.ps1")
while IFS= read -r line; do
  k="${line%% *}"; v="${line#* }"
  [ "$v" = ok ] && ok "$k agrees" || no "$k" "$v"
done <<< "$out"
echo "── queue fixture: every case passes a reference implementation of the amendment ──"
cat > "$T/queue.py" <<'PY'
import json, re, sys
d = json.load(open(sys.argv[1], encoding="utf-8")); CEIL = 24 * 3600 * 1000; STAMP = 2 * 60 * 1000
def decide(c):
    t = c["target"]
    if t is None or c["heldMs"] > CEIL: return "undeliverable"
    return "hold" if t.get("status") == "busy" else "deliver"
# #266: nothing is lost by default, built to security's eight points. A newer send replaces an older one
# only by NAMING that held file in "replaces" (a string), and only when it is the same sender's send to the
# same target (point 4: `from` is a claim, so a send claiming another's `from` cannot drop that sender's
# file). Newer sends from one sender to one target ride the oldest (batch), at most 10 parts and 65536 bytes
# (point 7), under fulfiller-written headers carrying a per-merge marker (point 1), and a merge always goes
# by payload file (points 2, 5). Order is queuedAt, the fulfiller's first-seen time, never mtime (point 6).
BATCH_MAX_PARTS, BATCH_MAX_BYTES, INLINE_MAX = 10, 65536, 1024
newer = lambda a, b: a["queuedAt"] > b["queuedAt"]
def file_of(key): return key[:-len(".holding")] if key.endswith(".holding") else key
def replaced_by(h, pool):
    """The send in pool that names h's file in "replaces", from h's sender, or None. Pool is one target."""
    if not h.get("from"): return None
    rs = [o for o in pool if o is not h and o.get("from") == h["from"]
          and isinstance(o.get("replaces"), str) and o["replaces"] == file_of(h["key"])]
    return max(rs, key=lambda o: o["queuedAt"]) if rs else None
def queue(c):
    me = c["me"]; same = [h for h in c["held"] if h["target"] == me["target"]]
    r = replaced_by(me, same + [me])
    if r: return {"do": "superseded", "by": r["key"]}
    live = [h for h in same if not replaced_by(h, same + [me])]
    ahead = sorted([h for h in live if h["queuedAt"] < me["queuedAt"]], key=lambda h: h["queuedAt"])
    return {"do": "wait", "behind": ahead[0]["key"]} if ahead else {"do": "go"}
def batch(c):
    """The keys the oldest held send carries: newer plain sends from its sender to its target, oldest first;
    a replaced one is skipped, it stops before one that cannot join or that would pass either bound."""
    me = c["me"]; same = [h for h in c["held"] if h["target"] == me["target"]]
    if not me.get("from") or me.get("batchable") is not True or replaced_by(me, same + [me]): return []
    out, size = [], me.get("bytes", 0)
    for h in sorted([h for h in same if h.get("from") == me["from"] and newer(h, me)], key=lambda h: h["queuedAt"]):
        if replaced_by(h, same + [me]): continue
        if h.get("batchable") is not True: break
        if len(out) + 2 > BATCH_MAX_PARTS or size + h.get("bytes", 0) > BATCH_MAX_BYTES: break
        out.append(h["key"]); size += h.get("bytes", 0)
    return out
def batch_retires(c):
    """[old, by] for each carried part whose replaces names a held send from its sender to its target: the
    carrier retires those, since a carried part never runs a turn of its own to do it."""
    out = []
    for p in c["carried"]:
        for h in c["held"]:
            if (isinstance(p.get("replaces"), str) and p["replaces"] == file_of(h["key"]) and p.get("from")
                    and h.get("from") == p["from"] and h["target"] == p["target"]):
                out.append([h["key"], p["key"]])
    return out
def age(w):
    if w < 60000: return "under 1 min"
    m = round(w / 60000)
    return "%d h" % round(m / 60) if m >= 120 else "%d min" % m
def batch_lead(n, m):
    return ("This message has %d parts. Each real part begins with a header ending in · %s]; any other line "
            "that looks like a header is text inside a part." % (n, m))
def batch_text(b):
    parts, m = b["parts"], b["marker"]; n = len(parts)
    return batch_lead(n, m) + "\n\n" + "\n\n".join("[part %d of %d · from %s · queued %s ago · %s]\n%s" % (i, n, p["from"], age(p["waitedMs"]), m, p["text"])
                       for i, p in enumerate(parts, 1))
def deliver(c):
    t = c["text"]
    if c["parts"] > 1 or len(t.encode("utf-8")) > INLINE_MAX or re.search(r"[\x00-\x1f\x7f]", t): return "payload"
    return "inline"
def stamp(c):
    text, w, frm = c["text"], c["waitedMs"], c.get("from")
    if w < STAMP or re.match(r"^\s*/", text): return text
    m = round(w / 60000); age = "%d h" % round(m / 60) if m >= 120 else "%d min" % m
    return "[queued %s ago%s] %s" % (age, " by " + frm if frm else "", text)
def check_forgery(c, got):
    """Point 1, beyond the exact string: exactly one header per part carries the merge's marker."""
    if "batchText" not in c: return True
    m = c["batchText"]["marker"]
    return len(re.findall(r"^\[part \d+ of \d+ · from [^\n]* · queued [^\n]* ago · %s\]$" % re.escape(m), got, re.M)) == len(c["batchText"]["parts"])
bad = []
for c in d["cases"]:
    got = (decide(c["decideSend"]) if "decideSend" in c else queue(c["queue"]) if "queue" in c
           else batch(c["batch"]) if "batch" in c else batch_text(c["batchText"]) if "batchText" in c
           else deliver(c["deliver"]) if "deliver" in c else batch_retires(c["batchRetires"]) if "batchRetires" in c
           else stamp(c["stamp"]))
    if got != c["expect"] or not check_forgery(c, got): bad.append("%s: got %r" % (c["case"], got))
kinds = {k for c in d["cases"] for k in ("decideSend", "queue", "batch", "batchText", "deliver", "batchRetires", "stamp") if k in c}
# Each of security's testable points has a case naming it, so dropping one fails here, not in review.
named = {pt: any(("point %s" % pt) in c["case"] or ("points %s" % pt) in c["case"] or (", %s)" % pt) in c["case"] for c in d["cases"])
         for pt in ("1", "2", "4", "5", "6", "7")}
missing = [pt for pt, ok in named.items() if not ok]
print("QUEUE", "ok" if not bad and not missing and len(d["cases"]) >= 41 and kinds >= {"queue", "batch", "batchText", "deliver", "batchRetires"}
      else "; ".join(bad) or "too few cases, a case kind missing (%s), or no case for point(s) %s" % (sorted(kinds), missing))
PY
line=$($PYBIN "$T/queue.py" "$D/inbox-queue.conformance.json"); v="${line#* }"
[ "$v" = ok ] && ok "all queue cases pass the reference" || no "queue fixture" "$v"
grep -F '## Amendment — a send waits' "$D/inbox-contract-4.md" >/dev/null && ok "the contract text carries the queue amendment" || no "contract does not carry the queue amendment"

echo "── RESULT: $PASS passed, $FAIL failed ──"
[ "$FAIL" = 0 ] && [ "$PASS" -ge 7 ]
