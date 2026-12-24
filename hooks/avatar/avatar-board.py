#!/usr/bin/env python3
"""The avatar's card: an animated portrait of this computer's main session in the AIOS App's sidebar.

  avatar-board.py hook <thinking|working|waiting|notify>   what Claude Code's hooks call
  avatar-board.py looks                            list the looks; * marks the current one
  avatar-board.py look <look>                      switch to a look
  avatar-board.py preview <look> <mood>            a page to look at, in ~/aios/.aios-run/avatar/, nothing live
  avatar-board.py draw                             redraw the card now
  (--name NAME for a session other than the one this runs in; not for `hook`)

One computer shows one face. ~/.aios/avatar.json says whose, and whether it is on (avatar-setup.py
writes it), and vault/02 - assets/avatars/<name>/ holds the pictures: avatar.json says who it is, and
looks/<look>/ holds the six moods, their blinks and look.json.

As a hook it runs on every message and every tool use, so: it always exits 0 and prints nothing (Claude
Code reads exit 2 as "block this"), it writes only when the mood changes, and it needs no package. Claude
Code hands it the message too; it keeps none of it and sends nothing anywhere.

"waiting" fades into "resting" after 30 quiet minutes in CSS alone, because a card never runs scripts.

With "fleet": true in avatar.json the card also shows this computer's other named sessions, as small
panels over the portrait, and passes on that one of them needs the operator. It is off by default: their
names are then visible in every screenshot. With it off, nothing about another session is written.
How to make a face: skills/aios/avatar/SKILL.md
"""
import html
import json
import math
import os
import re
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import avatar_files as files  # noqa: E402
from avatar_files import STATES  # noqa: E402

HOOK_MOODS = ("thinking", "working", "waiting", "notify")
NEEDS_YOU_NOTIFY = ("permission_prompt", "elicitation_dialog")
IDLE_TO_REST = 1800  # seconds
FLEET_MAX = 5
# a mood without its own picture borrows another's
FALLBACK = {"needs-you": "waiting", "orchestrating": "waiting"}
# what a session's own hook says about it, in the session registry's words
HOOK_STATUS = {"working": "busy", "thinking": "busy", "waiting": "idle", "needs-you": "waiting"}
SESSION_ID = re.compile(r"[A-Za-z0-9-]{1,64}")

DEFAULT_LINES = {
    "working": "on it",
    "thinking": "thinking…",
    "waiting": "here when you're ready",
    "resting": "resting",
    "needs-you": "need you a sec",
    "orchestrating": "keeping watch",
}

CSS = """
:root { color-scheme: light dark; --accent:#F2715B; --ink:#3b302d; --muted:#8a7d79; }
@media (prefers-color-scheme: dark) { :root { --ink:#efe6e3; --muted:#9a8c88; } }
* { box-sizing: border-box; }
html, body { margin:0; height:100%; background: transparent; }
body { display:flex; flex-direction:column; align-items:center; justify-content:center;
       gap:6px; padding:10px 12px; font: 12px/1.4 ui-monospace, "SF Mono", Menlo, monospace; color: var(--ink); }
.stage { position:relative; width:124px; height:124px; flex:none; }
.layer { position:absolute; inset:0; }
.portrait { position:absolute; inset:0; border-radius:50%; overflow:hidden;
            box-shadow: 0 0 0 2px var(--accent), 0 6px 18px -6px color-mix(in srgb, var(--accent) 53%, transparent); background:#1a1314; }
.portrait img { width:100%; height:100%; object-fit:cover; display:block; transform-origin: 50% 80%; }
.prompt { color: var(--accent); letter-spacing: .02em; }
.prompt span { color: var(--muted); }
.line { color: var(--muted); }
.meta { color: var(--muted); opacity:.7; font-size: 10px; }
.label { display:grid; text-align:center; position:relative; }
.label > div { grid-area: 1/1; }
/* the resting caption waits invisibly under the waiting one; it must not take space, or a long
   resting line leaves an empty line under the caption the operator actually sees */
.label > .later { position:absolute; top:0; left:0; right:0; }

/* working: focused nod + screen glow pulsing on the face */
.working img { animation: nod 4.5s ease-in-out infinite; }
.working .portrait::after { content:""; position:absolute; inset:0; border-radius:50%;
  background: radial-gradient(circle at 50% 95%, color-mix(in srgb, var(--accent) 33%, transparent), transparent 60%); animation: glow 1.2s ease-in-out infinite alternate; }
@keyframes nod { 0%,100% { transform: scale(1.02) translateY(0);} 50% { transform: scale(1.02) translateY(.8px);} }
@keyframes glow { from { opacity:.35;} to { opacity:.9;} }

/* thinking: slow drift + rising thought bubbles */
.thinking img { animation: ponder 5s ease-in-out infinite; }
.thinking .b { position:absolute; border-radius:50%; background: var(--accent); opacity:0; animation: rise 2.4s ease-in-out infinite; }
.thinking .b1 { width:7px; height:7px; right:-4px; top:22px; }
.thinking .b2 { width:10px; height:10px; right:-14px; top:6px; animation-delay:.4s; }
.thinking .b3 { width:14px; height:14px; right:-30px; top:-12px; animation-delay:.8s; }
@keyframes ponder { 0%,100% { transform: scale(1.03) rotate(-1.2deg);} 50% { transform: scale(1.03) rotate(1.2deg) translateY(-1px);} }
@keyframes rise { 0% { opacity:0; transform: translateY(6px) scale(.6);} 40%,70% { opacity:1; transform:none;} 100% { opacity:0; transform: translateY(-4px);} }

/* waiting: gentle bob + earpiece ripple ring */
.waiting .portrait { animation: bob 3.4s ease-in-out infinite; }
.waiting .ring { position:absolute; inset:0; border-radius:50%; border:2px solid var(--accent); opacity:0; animation: ripple 2.8s ease-out infinite; }
@keyframes bob { 0%,100% { transform: translateY(0);} 50% { transform: translateY(-3px);} }
.blink { position:absolute; inset:0; opacity:0; animation: blink 5.2s steps(1) infinite; }
/* a mood that moves its portrait must move the lids with it, or the mood's own rule
   (".working img", ".thinking img") silently replaces the blink and the eyes never close */
.layer .blink { animation: blink 5.2s steps(1) infinite; }
.working .blink { animation: blink 5.2s steps(1) infinite, nod 4.5s ease-in-out infinite; }
.thinking .blink { animation: blink 6.4s steps(1) infinite, ponder 5s ease-in-out infinite; }
.needs-you .blink { animation: blink 4.4s steps(1) infinite; }
@keyframes blink { 0%,93.5% { opacity:0;} 94% { opacity:1;} 96.5%,100% { opacity:0;} }
@keyframes ripple { 0% { opacity:.7; transform: scale(1);} 100% { opacity:0; transform: scale(1.25);} }

/* resting: slow breathing, dimmed, drifting z's */
.resting .portrait { animation: breathe 5.5s ease-in-out infinite; filter: saturate(.85); box-shadow: 0 0 0 2px color-mix(in srgb, var(--accent) 53%, transparent); }
.resting .z { position:absolute; color: var(--accent); font: 600 13px ui-monospace, Menlo, monospace; opacity:0; animation: drift 3.6s ease-in-out infinite; }
.resting .z1 { right:-6px; top:18px; } .resting .z2 { right:-16px; top:4px; animation-delay:1.2s; } .resting .z3 { right:-28px; top:-10px; font-size:16px; animation-delay:2.4s; }
@keyframes breathe { 0%,100% { transform: scale(1);} 50% { transform: scale(1.02);} }
@keyframes drift { 0% { opacity:0; transform: translate(0,6px);} 30%,60% { opacity:1;} 100% { opacity:0; transform: translate(6px,-8px);} }

/* the head: one wrapper so the portrait, the blink and the core move together */
.head { position:absolute; inset:0; transform-origin: 50% 85%; }
.head img { position:absolute; inset:0; }
.waiting .head { animation: sway 7s ease-in-out infinite; }
@keyframes sway { 0%,100% { transform: rotate(0) translateX(0);} 25% { transform: rotate(-1.4deg) translateX(-1px);}
  55% { transform: rotate(.6deg) translateY(-.5px);} 75% { transform: rotate(1.2deg) translateX(1px);} }
/* working: no shaking; the life comes from the screen light and the tiles beside the laptop */
/* the core: a chest light that breathes slowly in and out */
.core { position:absolute; width:22%; height:22%; transform: translate(-50%,-50%); border-radius:50%;
  background: radial-gradient(circle, var(--accent) 0%, color-mix(in srgb, var(--accent) 45%, transparent) 35%, transparent 70%);
  mix-blend-mode: screen; opacity:.35; animation: beat 2.8s ease-in-out infinite alternate; pointer-events:none; }
@keyframes beat { from { opacity:.35; transform: translate(-50%,-50%) scale(.94);} to { opacity:.8; transform: translate(-50%,-50%) scale(1.06);} }
.resting .core { animation-duration: 5s; filter: brightness(.7); }
/* needs-you: a faster beat, a bright pulsing ring, a little bounce */
.needs-you .portrait { box-shadow: 0 0 0 2px var(--accent), 0 0 16px -2px var(--accent); }
.needs-you .head { transform: scale(1.06); animation: hop 1.6s ease-in-out infinite; }
.needs-you .core { animation-duration: 1.4s; }
.needs-you .ring { position:absolute; inset:-3px; border-radius:50%; box-shadow: 0 0 14px 2px var(--accent); opacity:.2; animation: halo 2.2s ease-in-out infinite alternate; }
@keyframes halo { to { opacity:.75; } }
@keyframes hop { 0%,100% { transform: scale(1.06) translateY(0);} 22% { transform: scale(1.06) translateY(-3px);} 44% { transform: scale(1.06) translateY(0);} }

/* orchestrating: the identity is idle while other sessions work; calm sway, steady core */
.orchestrating .head { animation: sway 8s ease-in-out infinite; }
.orchestrating .blink { animation: blink 5.8s steps(1) infinite; }
.orchestrating .core { animation-duration: 2.2s; }

/* working: small square bits rise like the thinking bubbles, quicker */
.working .q { position:absolute; right:-14px; bottom:24px; width:18px; height:18px; display:flex; align-items:center;
  justify-content:center; background: var(--accent); border-radius:4px; opacity:0; animation: ship 3.6s ease-out infinite; }
.working .q svg { width:72%; height:72%; }
/* one at a time, from the same spot beside the laptop: a task pops out, lifts a little, goes */
.working .q2 { animation-delay:1.2s; } .working .q3 { animation-delay:2.4s; }
@keyframes ship { 0% { opacity:0; transform: translateY(4px) scale(.5);} 6% { opacity:1; transform: translateY(0) scale(1.12);}
  11% { transform: scale(1);} 26% { opacity:1; transform: translate(5px,-12px);} 33%,100% { opacity:0; transform: translate(7px,-16px);} }

/* orchestrating: notes drift like the resting z's */
.orchestrating .z { position:absolute; color: var(--accent); font: 600 14px/1 serif; opacity:0; animation: drift 3.6s ease-in-out infinite; }
.orchestrating .z1 { right:-6px; top:18px; } .orchestrating .z2 { right:-16px; top:4px; animation-delay:1.2s; }
.orchestrating .z3 { right:-28px; top:-10px; font-size:17px; animation-delay:2.4s; }

/* the fleet: one glass panel per other live session, floating in an arc over the portrait */
.stage.with-fleet { margin-top: 26px; }
.fleet { position:absolute; inset:-24px; pointer-events:none; }
.p { position:absolute; width:0; height:0; }
.p b { position:absolute; transform: translate(-50%,-50%); white-space:nowrap; padding:4px 5px; border-radius:4px;
     font: 600 8px/1 ui-monospace, Menlo, monospace; letter-spacing:.02em; color: var(--ink);
     background: color-mix(in srgb, #7fd6d0 18%, transparent); border:1px solid color-mix(in srgb, #7fd6d0 65%, transparent);
     box-shadow: 0 0 8px -1px #7fd6d066; animation: float 4.2s ease-in-out infinite; }
.p.alt b { background: color-mix(in srgb, var(--accent) 16%, transparent); border-color: color-mix(in srgb, var(--accent) 60%, transparent);
         box-shadow: 0 0 8px -1px color-mix(in srgb, var(--accent) 50%, transparent); }
.p.need b { background: color-mix(in srgb, var(--accent) 55%, transparent); border-color: var(--accent); color:#fff;
          animation: float 4.2s ease-in-out infinite, need 1.1s ease-in-out infinite alternate; }
.p.more b { opacity:.75; }
.p.solo b { opacity:.6; }
@keyframes float { 0%,100% { transform: translate(-50%,-50%);} 50% { transform: translate(-50%,calc(-50% - 2.5px));} }
@keyframes need { from { box-shadow: 0 0 4px 0 var(--accent);} to { box-shadow: 0 0 14px 3px var(--accent);} }

/* no second pose inside a mood: swapping hands on a still portrait looks wrong. Motion lives in the eyes, the head, the light and the mood's signature outside the circle. */
/* state change: the previous mood dissolves into the new one */
.swap { position:absolute; inset:0; }
.leaving { animation: out 1.1s ease-in-out forwards; }
.entering { opacity:0; animation: in 1.1s ease-in-out forwards; }
@keyframes out { to { opacity:0; } }
@keyframes in { to { opacity:1; } }

/* waiting fades into resting after idle, without scripts */
.later { opacity:0; animation: show 2s ease DELAYs forwards; }
.now-only { animation: hide 2s ease DELAYs forwards; }
@keyframes show { to { opacity:1; } }
@keyframes hide { to { opacity:0; } }

@media (prefers-reduced-motion: reduce) {
  .portrait, .portrait img, .portrait::after, .b, .z, .q, .ring, .head, .core, .p b { animation: none !important; }
  .leaving { display:none; }
  .entering { opacity:1; animation:none !important; }
  .blink { display:none; }
  .later { animation: show 0s DELAYs forwards !important; }
  .now-only { animation: hide 0s DELAYs forwards !important; }
}
""".replace("DELAY", str(IDLE_TO_REST))


def figure(name: str, state: str, cls: str = "", lids_src: str = "", core=None, img: str = "") -> str:
    fx = {
        "thinking": '<i class="b b1"></i><i class="b b2"></i><i class="b b3"></i>',
        "waiting": '<i class="ring"></i>',
        "needs-you": '<i class="ring"></i>',
        "resting": '<span class="z z1">z</span><span class="z z2">z</span><span class="z z3">Z</span>',
        # every mood's motion leaves from the same place, up and out at the top right
        "working": ('<i class="q q1"><svg viewBox="0 0 16 16" fill="none" stroke="#fff" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M5 4 1.5 8 5 12M11 4l3.5 4L11 12M9.2 2.5 6.8 13.5"/></svg></i><i class="q q2"><svg viewBox="0 0 16 16" fill="none" stroke="#fff" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M10.5 2.5l3 3L5.5 13.5H2.5v-3z M9 4l3 3"/></svg></i>'
                    '<i class="q q3"><svg viewBox="0 0 16 16" fill="none" stroke="#fff" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M3 8.5l3.2 3.2L13 4.5" stroke-width="2"/></svg></i>'),
        "orchestrating": '<span class="z n z1">♪</span><span class="z n z2">♫</span><span class="z n z3">♪</span>',
    }.get(state, "")
    lids = f'<img class="blink" src="{lids_src}" alt="">' if lids_src else ""
    glow = f'<i class="core" style="left:{core[0]:.1f}%;top:{core[1]:.1f}%"></i>' if core else ""
    return (f'<div class="layer {state} {cls}"><div class="portrait"><div class="head">'
            f'<img src="{img or state + ".jpg"}" alt="{html.escape(name)}, {state}">{lids}{glow}</div></div>{fx}</div>')


def label(cfg: dict, state: str, cls: str = "", line: str = "", meta: str = "") -> str:
    # "since" in avatar.json is that word in the operator's language; the caption already names the mood.
    at = time.strftime("%H:%M")
    meta = meta or (f"{cfg['since']} {at}" if cfg["since"] else f"{state} · since {at}")
    return (f'<div class="{cls}"><div class="line">{html.escape(line or cfg["lines"][state])}</div>'
            f'<div class="meta">{html.escape(meta)}</div></div>')


def short(name: str, drop: str = "") -> str:
    """A session's name on a small panel: past 10 letters, an ellipsis. `drop` is a prefix every one of
    the operator's sessions shares ("fleet_drop" in avatar.json), which says nothing on a panel."""
    n = name[len(drop):] if drop and name.startswith(drop) else name
    return (n[:9] + "…" if len(n) > 10 else n) or "·"


def fleet_panels(fleet: list, solo: bool, drop: str) -> str:
    """The other live sessions as glass panels in an arc over the portrait (needs-you first)."""
    if not fleet:
        return ""
    shown, extra = fleet[:FLEET_MAX], len(fleet) - FLEET_MAX
    slots = shown + ([(f"+{extra}", "more")] if extra > 0 else [])
    n, out = len(slots), []
    cx = cy = 86  # centre of the .fleet box: the 124px stage + 24px each side
    for k, (nm, st) in enumerate(slots):
        spread = min(164, 48 * (n - 1))  # two panels sit close together; five fan out
        a = math.radians(-90 + ((k - (n - 1) / 2) * spread / (n - 1) if n > 1 else 0))
        x, y = cx + 84 * math.cos(a), cy + 84 * math.sin(a)
        cls = "p " + ("more" if st == "more" else "need" if st == "waiting" else ("alt" if k % 2 else ""))
        cls += " solo" if solo and st != "waiting" else ""
        tip = nm if st == "more" else f"{nm}: {'needs you' if st == 'waiting' else 'working'}"
        out.append(f'<i class="{cls.strip()}" title="{html.escape(tip)}" '
                   f'style="left:{x:.0f}px;top:{y:.0f}px"><b style="animation-delay:-{k * .7:.1f}s">'
                   f'{html.escape(nm if st == "more" else short(nm, drop))}</b></i>')
    return '<div class="fleet">' + "".join(out) + "</div>"


def render(name: str, cfg: dict, state: str, has: set, prev: str = "", fleet=(), note=None) -> str:
    """The page. Every value in cfg has been through clean_config(); text is escaped here as well."""
    core, note = cfg["core"], note or {}

    def lids(s):
        b = files.blink_name(s)
        return f"{b}.jpg" if b in has else ""

    def one(s, cls="", blinks=True):
        src = s if s in has or s not in FALLBACK else FALLBACK[s]   # whose picture, light and lids apply
        return figure(name, s, cls, lids(src) if blinks else "", core.get(src), f"{src}.jpg")

    if state == "waiting":
        figs = one("waiting", "now-only") + one("resting" if "resting" in has else "waiting", "later")
        lab = label(cfg, "waiting", "now-only") + label(cfg, "resting", "later")
    else:
        figs = one(state)
        lab = label(cfg, state, line=note.get("line", ""), meta=note.get("meta", ""))
    if prev in STATES and prev != state:
        figs = (f'<div class="swap leaving">{one(prev, blinks=False)}</div>'
                f'<div class="swap entering">{figs}</div>')
    panels = fleet_panels(list(fleet), state in ("working", "thinking"), cfg["fleet_drop"])
    user, _, host = cfg["handle"].partition("@")
    style = f":root{{--accent:{cfg['accent']}}}" if cfg["accent"] else ""
    if not cfg["ripple"]:
        style += ".waiting .ring{display:none}"
    style = f"<style>{style}</style>" if style else ""
    handle = html.escape(user) + (f"<span>@{html.escape(host)}</span>" if host else "")
    return f"""<!doctype html><html><head><meta charset="utf-8"><title>{html.escape(name)}</title>
<style>{CSS}</style>{style}</head><body>
<div class="stage{' with-fleet' if panels else ''}">{figs}{panels}</div>
<div class="prompt">{handle}</div>
<div class="label">{lab}</div>
</body></html>"""


def clean_config(name: str, acfg: dict, lcfg: dict) -> dict:
    """The look brings its colour, its light and its captions; avatar.json says who it is, and wins."""
    return {
        "handle": files.short_text(acfg.get("handle")) or name,
        "title": files.short_text(acfg.get("title")) or name,
        "lines": {**DEFAULT_LINES, **files.clean_lines(lcfg.get("lines")), **files.clean_lines(acfg.get("lines"))},
        "accent": files.clean_accent(acfg.get("accent")) or files.clean_accent(lcfg.get("accent")),
        "core": files.clean_core(lcfg.get("core")),
        "since": files.short_text(acfg.get("since"), 20),
        "ripple": acfg.get("ripple") is not False,
        "fleet": acfg.get("fleet") is True,
        "fleet_drop": files.short_text(acfg.get("fleet_drop"), 20),
    }


# ── the other sessions (only with "fleet": true) ───────────────────────────────────────────────────

def alive(pid) -> bool:
    if not isinstance(pid, int) or isinstance(pid, bool):
        return False
    try:
        sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "claude-identity"))
        from _fs import pid_alive  # the one check that never signals a process on Windows
        return pid_alive(pid)
    except OverflowError:
        return False
    except Exception:
        return True  # unknown: let the registry decide, never guess "dead"


def read_needs() -> dict:
    """{session id: when}: the sessions whose OWN hook said they are waiting on the operator. The
    registry says "waiting" for any open dialog, including one the operator opened, and no hook fires
    when it closes, so on its own it isn't enough."""
    try:
        d = files.parse_object(files.needs_file().read_bytes())
    except OSError:
        d = {}
    now = time.time()
    return {k: v for k, v in d.items() if isinstance(v, (int, float)) and 0 <= now - v < 86400}


def mark_needs(sid: str, needs: bool) -> None:
    d = read_needs()
    if needs == (sid in d):
        return
    if needs:
        d[sid] = int(time.time())
    else:
        d.pop(sid, None)
    files.write_json(files.needs_file(), d)


def read_fleet(me: str, override: dict) -> list:
    """[(name, 'busy'|'waiting')] for the other live sessions that are working or waiting on the operator.
    override = {session id: status} from the hook that is running now, which the registry may not show yet."""
    root = Path(os.environ.get("AIOS_SESSIONS_DIR")
                or Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude") / "sessions")
    out, needs = set(), read_needs()
    for f in root.glob("*.json"):
        try:
            d = files.parse_object(f.read_bytes())
        except OSError:
            continue
        nm, sid = files.short_text(d.get("name"), 64), d.get("sessionId")
        # Only sessions the operator started and named: helpers and subagents carry no name, and a run
        # through the SDK gets a derived one.
        if (not nm or nm == me or not isinstance(sid, str) or d.get("kind", "interactive") != "interactive"
                or d.get("nameSource", "user") != "user" or not alive(d.get("pid"))):
            continue
        st = override.get(sid, d.get("status"))
        if st == "waiting" and sid not in needs and sid not in override:
            continue
        if st in ("busy", "waiting"):
            out.add((nm, st))
    return sorted(out, key=lambda t: (t[1] != "waiting", t[0]))  # a steady order, needs-you first


# ── drawing ────────────────────────────────────────────────────────────────────────────────────────

def read_state(name: str) -> dict:
    try:
        d = files.parse_object(files.board_state_file(name).read_bytes())
    except OSError:
        d = {}
    return d


def put(path: Path, data: bytes) -> None:
    """Write only when it differs: the App reloads a card when its page changes."""
    try:
        if path.read_bytes() == data:
            return
    except OSError:
        pass
    files.write_atomic(path, data)


def paint(folder: Path, name: str, look: str, acfg: dict, state: str, prev: str = "", fleet=(), note=None) -> None:
    """The pictures, then the page, so whoever finds index.html finds a finished card."""
    lcfg = files.parse_object(files.read_inside(files.avatars_dir(), files.look_parts(name, look) + ("look.json",),
                                                files.JSON_CAP))
    has = set()
    for frame, kind in [(f, "jpg") for f in files.frame_names()] + [("face-256", "png"), ("face-64", "png")]:
        data, dst = files.read_picture(name, look, frame, kind), folder / f"{frame}.{kind}"
        if data:
            put(dst, data)
            has.add(frame)
        elif dst.exists():
            dst.unlink()  # this look doesn't have it: don't show the last one's
    cfg = clean_config(name, acfg, lcfg)
    files.write_atomic(folder / "index.html", render(name, cfg, state, has, prev, fleet, note).encode("utf-8"))


def draw(name: str, own: str = "", force: bool = False, override=None) -> str:
    """Redraw the card. own = what the session itself is doing ('' = as before). Returns '' when the card
    is right, or why it couldn't be drawn, in words."""
    acfg = files.read_avatar(name)
    look = acfg.get("look")
    if not files.read_picture(name, look, "waiting"):
        return f"{name} has no finished look: its avatar.json must name one that has a waiting.jpg"
    was = read_state(name)
    own = own or (was.get("own") if was.get("own") in STATES else "waiting")
    watching = acfg.get("fleet") is True
    drop = files.short_text(acfg.get("fleet_drop"), 20)
    fleet = read_fleet(name, override or {}) if watching else []
    # The session's own state comes first; the others only show when it is idle.
    state, note = own, {}
    need = [n for n, s in fleet if s == "waiting"]
    busy = [n for n, s in fleet if s == "busy"]
    if own == "waiting" and need:
        state = "needs-you"
        note = {"line": f"{short(need[0], drop)} needs you" if len(need) == 1 else f"{len(need)} sessions need you",
                "meta": ", ".join(need[:3]) + (f" +{len(need) - 3}" if len(need) > 3 else "")}
    elif own == "waiting" and busy:
        state = "orchestrating"
        note = {"meta": f"{len(busy)} working · " + ", ".join(short(b, drop) for b in busy[:3])
                + (" …" if len(busy) > 3 else "")}
    now = {"mood": state, "look": look, "own": own}
    if fleet:
        now["fleet"] = [list(p) for p in fleet]
    if now == was and not force:
        return ""
    problem = files.board_problem(name)
    if problem:
        return problem
    board = files.boards_dir() / name
    board.mkdir(parents=True, exist_ok=True)
    if not files.is_avatar_board(name):  # first, so a card cut short is still known as ours
        files.write_json(board / "board.json", {
            "title": files.short_text(acfg.get("title")) or name, "valid_for": 43200, "kind": "avatar"})
    paint(board, name, look, acfg, state, was.get("mood", "") if was.get("look") == look else "", fleet, note)
    files.write_json(files.board_state_file(name), now)
    if not watching and files.needs_file().exists():
        files.needs_file().unlink()
    return ""


def on_hook(mood: str, payload: bytes) -> None:
    choice = files.read_choice()
    if not choice["on"] or mood not in HOOK_MOODS:
        return
    name = choice["name"]
    mine = os.environ.get("CLAUDE_AGENT_NAME", "") == name
    watching = files.read_avatar(name).get("fleet") is True
    if not mine and not watching:
        return
    event = files.parse_object(payload)
    if mood == "notify":
        if event.get("notification_type") not in NEEDS_YOU_NOTIFY:
            return  # a reminder that the session is idle doesn't change its mood
        mood = "needs-you"
    elif mood == "working" and event.get("tool_name") == "AskUserQuestion":
        mood = "needs-you"
    if mine:
        draw(name, mood)
        return
    sid = event.get("session_id")
    if isinstance(sid, str) and SESSION_ID.fullmatch(sid):
        mark_needs(sid, mood == "needs-you")
        draw(name, override={sid: HOOK_STATUS[mood]})


# ── by hand ────────────────────────────────────────────────────────────────────────────────────────

def looks_of(name: str) -> list:
    try:
        found = sorted(p.name for p in (files.avatars_dir() / name / "looks").iterdir())
    except OSError:
        return []
    return [l for l in found if files.read_picture(name, l, "waiting")]


def switch_look(name: str, look: str) -> int:
    looks = looks_of(name)
    if look not in looks:
        print(f"{name} has no finished look '{look}'. It has: {', '.join(looks) or 'none'}", file=sys.stderr)
        return 1
    files.look_folder(name, look)  # refuses a folder that is a link, before anything is written beside it
    acfg = files.read_avatar(name)
    acfg["look"] = look
    files.write_json(files.avatars_dir() / name / "avatar.json", acfg)
    choice = files.read_choice()
    if not choice["on"] or choice["name"] != name:
        print(f"{name}'s look is now {look}. This computer doesn't show {name}'s face, so no card changed.")
        return 0
    try:
        problem = draw(name, force=True)
    except OSError:  # a session with raised defenses may write the vault, not the card
        print(f"{name}'s look is now {look}. The card changes the next time {name} does something.")
        return 0
    print(problem or f"{name}'s look is now {look}, and the card shows it.")
    return 1 if problem else 0


def main(argv: list) -> int:
    name = os.environ.get("CLAUDE_AGENT_NAME", "")
    if "--name" in argv:
        i = argv.index("--name")
        name = argv[i + 1] if i + 1 < len(argv) else ""
        argv = argv[:i] + argv[i + 2:]
    verb, args = (argv[0] if argv else ""), argv[1:]
    if (verb, len(args)) not in (("looks", 0), ("look", 1), ("draw", 0), ("preview", 2)):
        print(__doc__, file=sys.stderr)
        return 2
    if not files.valid_name(name):
        print(f"'{name}' can't be a session name here: use letters, digits and hyphens (--name NAME)", file=sys.stderr)
        return 2
    if verb == "looks":
        looks, current = looks_of(name), files.read_avatar(name).get("look")
        for l in looks:
            print(("* " if l == current else "  ") + l)
        return 0 if looks else 1
    if verb == "look":
        return switch_look(name, args[0])
    if verb == "draw":
        choice = files.read_choice()
        problem = (draw(name, force=True) if choice["on"] and choice["name"] == name
                   else f"this computer doesn't show {name}'s face (avatar-setup.py on {name} turns it on)")
        print(problem or "drawn")
        return 1 if problem else 0
    look, mood = args
    if mood not in STATES or look not in looks_of(name):
        print(f"no finished look '{look}' for {name}, or '{mood}' isn't a mood ({', '.join(STATES)})", file=sys.stderr)
        return 1
    out = Path(files.scratch(f"preview-{name}"))
    out.mkdir(exist_ok=True)
    paint(out, name, look, files.read_avatar(name), mood)
    print(out / "index.html")
    return 0


if __name__ == "__main__":
    if sys.argv[1:2] == ["hook"]:
        # Whatever goes wrong here, the message or the tool goes ahead and nobody sees a line about it.
        try:
            on_hook(sys.argv[2] if len(sys.argv) > 2 else "", sys.stdin.buffer.read())
        except Exception:
            pass
        sys.exit(0)
    if sys.platform == "win32":
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
        sys.stderr.reconfigure(encoding="utf-8")
    try:
        sys.exit(main(sys.argv[1:]))
    except (OSError, ValueError) as e:
        print(e, file=sys.stderr)
        sys.exit(1)
