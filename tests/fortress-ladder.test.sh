#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# The containment ladder, its probes, and the agent-bus section
#
# WHY A SUITE FOR A DOCUMENT
# FORTRESS.md now emits a SAFETY CLAIM: a reader (or a session running its probe
# block) concludes which containment rung they are on. A probe that silently
# fails and reads as a clean pass tells an operator they are contained when they
# are not — the worst available failure, and worse than printing nothing.
#
# FIVE PROBES WERE WRONG ON A LIVE MACHINE, ALL TOWARD A FALSE READING:
#   1. `command -v tailscale` misses a GUI install — reported ABSENT on a machine
#      that reaches its fortress over Tailscale daily; the binary lives inside
#      /Applications/Tailscale.app and is never on PATH.
#   2. `ls ~/.config/aios-secrets/*.env` is FATAL under zsh: an unmatched glob
#      aborts the command before ls runs, so 2>/dev/null cannot help. It died on
#      exactly the machine it exists to describe.
#   3. An unguarded call to hooks/pipeline/openrouter.py printed a traceback on a vault
#      that had not pulled it — reads as a broken machine, not a missing update.
#   4. `git worktree list` always prints the main tree, so a raw count of 1 marks
#      rung 3 satisfied for everybody.
#   5. `pfctl` without sudo prints nothing and exits non-zero — not-readable,
#      never "no firewall".
#
# It also pins two things the roadmap asked for and that are easy to lose in a
# later edit: the cheap always-on rung between "one laptop" and "two Macs", and
# the agent-bus section — the doc described the walls and not the one door that
# actually works across machines.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
DOC=FORTRESS.md
HK=plugins/aios/commands/housekeeping.md
T=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT

echo "── the ladder exists and resolves the reference pointing at it ──"
grep -qi 'containment ladder' "$DOC" && ok "FORTRESS.md defines the containment ladder" \
  || no "no ladder in FORTRESS.md" "MODEL-ROUTING.md links to it — the reference would dangle"
grep -qF 'containment ladder' MODEL-ROUTING.md && ok "MODEL-ROUTING.md still points here" || no "the inbound reference vanished"
for r in 'Rung 0' 'Rung 1' 'Rung 2' 'Rung 3' 'Rung 4' 'Rung 5'; do
  grep -qF "$r" "$DOC" && ok "$DOC names $r" || no "$DOC is missing $r"
done
grep -qiE 'cheap always-on box' "$DOC" && ok "the cheap always-on rung exists between laptop and two-Macs" \
  || no "no cheap rung" "the ladder jumps from free straight to ~\$600, which is the gap it exists to close"
grep -qiE 'most of the real risk reduction is rungs 1 and 2' "$DOC" \
  && ok "states the cheap rungs carry most of the value" || no "lost the point that rungs 1-2 matter most"
grep -qiE 'rung 5 is not a goal|ladder ends at 3|not as contained as rung 5' "$DOC" \
  && ok "does not present the top rung as the finish line" || no "reads as a brochure for the \$600 build"
grep -qiE 'weakest link' "$DOC" && ok "rung = weakest link, not priciest component" \
  || no "a fortress owner with keys in a shell rc could read as rung 5"

echo "── the probes live in ONE place and are the fixed versions ──"
grep -qiE 'Which rung am I on' "$DOC" && ok "probe block is in FORTRESS.md" || no "no probe block in the doc"
# REGRESSION 1 — the tailscale GUI install
grep -qF '/Applications/Tailscale.app' "$DOC" && ok "tailscale probe checks the app bundle too" \
  || no "tailscale probe only checks PATH" "reports absent on a machine that uses it daily"
# REGRESSION 2 — the zsh-fatal glob, scoped to executable text (a whole-file grep
# fires on the reading-note that documents it; that shape has bitten 7x here).
# `grep -E … >/dev/null`, never `grep -q`, after a pipe: under pipefail an early-exiting
# grep -q can SIGPIPE the writer, and the pipeline then reads as "not found" on some runs.
if sed 's/^ *- \*\*.*//' "$DOC" | grep -E '^\s*ls ~/\.config/aios-secrets/\*' >/dev/null; then
  no "the zsh-fatal glob is back in the probe block" "zsh aborts before ls runs"
else ok "no bare glob into ls in the probe block"; fi
printf 'ls ~/.config/aios-secrets/*.env\n' > "$T/planted"
grep -qE '^\s*ls ~/\.config/aios-secrets/\*' "$T/planted" \
  && ok "control: that check DOES fire on a planted bad probe" || no "CONTROL FAILED — check is vacuous"
grep -qF "find ~/.config/aios-secrets" "$DOC" && ok "uses find instead" || no "the find form is missing"
# REGRESSIONS 3-5
grep -qF 'test -f ~/aios/hooks/pipeline/openrouter.py' "$DOC" && ok "rail probe is file-guarded" || no "unguarded rail probe"
grep -qE 'worktree list.*wc -l\) - 1' "$DOC" && ok "worktree count subtracts the main tree" || no "raw worktree count"
# Markdown emphasis sits between the words ("**not-readable**, never *no
# firewall*"), so match with the inline markers allowed rather than assuming
# plain prose — the pattern must survive the doc being formatted.
grep -qiE 'not-readable[*_ ]*,? *never' "$DOC" \
  && ok "pfctl-without-sudo is called not-readable, not 'no firewall'" \
  || no "unreadable firewall could read as absent"
grep -qiE 'exclude it from the verdict' "$DOC" && ok "unrunnable probes are excluded from the verdict" \
  || no "nothing says to exclude a probe that could not run"

echo "── the agent bus: the door, not just the walls ──"
n=$(grep -c -iE 'spawn-inbox|agent bus|pull-based' "$DOC")
[ "$n" -ge 3 ] && ok "the bus is documented ($n references)" \
  || no "FORTRESS.md still describes only the walls" "the bus is how work actually crosses machines"
grep -qiE 'zero inbound surface' "$DOC" && ok "the zero-inbound design invariant is stated" \
  || no "the invariant that makes the bus fortress-compatible is missing"
grep -qiE 'no cloud transit' "$DOC" && ok "says why a file bus over the native relay" \
  || no "does not answer why not the built-in cross-session messaging"
grep -qiE 'no authentication and no requester identity' "$DOC" \
  && ok "states the bus is unauthenticated" \
  || no "the missing-auth warning is gone" "a shared inbox is remote code execution"
grep -qiE 'Do not share a spawn-inbox' "$DOC" && ok "warns against sharing an inbox" || no "no warning against sharing"

echo "── the periodic check is a housekeeping bucket, not a new command ──"
grep -qF 'Bucket 28' "$HK" && ok "Bucket 28 exists" || no "no containment bucket"
grep -qiE 'do not re-derive it here' "$HK" && ok "the bucket defers to the doc for the probes" \
  || no "the bucket may re-derive the probes" "a second copy is a second implementation"
sed -n '/Bucket 28/,/^#### /p' "$HK" | grep -iE 'READ-ONLY' >/dev/null \
  && ok "the bucket is read-only" || no "the bucket could edit a shell rc"
[ ! -f plugins/aios/commands/fortress.md ] && ok "no /aios:fortress command (consolidated into the doc + bucket)" \
  || no "a new command surface exists" "the ladder is documentation; the periodic check is a bucket"
truth=$(ls plugins/aios/commands/*.md 2>/dev/null | grep -v _index | wc -l | tr -d ' ')
grep -qF "**$truth commands" README.md && ok "README command count matches disk ($truth)" \
  || no "README command count disagrees with disk" "expected $truth"

echo "── the git-hook probe answers for the hooks dir git actually uses (#151) ──"
# The installer sets `core.hooksPath` (hooks/install/install-git-hooks.sh); the probe used to test a
# fixed `.git/hooks/pre-commit`, so it printed ABSENT on every correctly installed vault and
# "installed" on one whose only hook was a stale file git no longer runs. Run the probe line
# FORTRESS.md actually ships, against two fixture repos, rather than grep it for a string.
PROBE=$(grep -E 'githook:installed' FORTRESS.md | grep -vE '^[[:space:]]*#' | head -1)
if [ -z "$PROBE" ]; then
  no "could not find the git-hook probe line in FORTRESS.md" "the check cannot run"
else
  FX="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; mkdir -p "$FX/home"
  git init -q "$FX/home/aios"
  # A: installed the way the installer does it -- core.hooksPath + an executable hook there
  mkdir -p "$FX/home/aios/hooks/git"; printf '#!/bin/sh\nexit 0\n' > "$FX/home/aios/hooks/git/pre-commit"
  chmod +x "$FX/home/aios/hooks/git/pre-commit"; git -C "$FX/home/aios" config core.hooksPath hooks/git
  R=$(HOME="$FX/home" bash -c "$PROBE" 2>/dev/null)
  [ "$R" = "githook:installed" ] && ok "installed via core.hooksPath -> probe says installed" \
    || no "installed via core.hooksPath -> probe says '$R'" "the probe is not reading the hooks dir git uses"
  # B: a stale .git/hooks/pre-commit that git will NOT run, because hooksPath points elsewhere
  rm "$FX/home/aios/hooks/git/pre-commit"
  printf '#!/bin/sh\nexit 0\n' > "$FX/home/aios/.git/hooks/pre-commit"; chmod +x "$FX/home/aios/.git/hooks/pre-commit"
  R=$(HOME="$FX/home" bash -c "$PROBE" 2>/dev/null)
  [ "$R" = "githook:ABSENT" ] && ok "control: a stale .git/hooks file git ignores -> probe says ABSENT" \
    || no "a stale .git/hooks file git ignores -> probe says '$R'" "it reports protection that is not running"
  rm -rf "$FX"
fi

echo "── two machines, one operator (#492) ──"
SK="$(dirname "$0")/../skills/aios/orchestration-ladder/SKILL.md"
two() { awk '/^## Two machines, one operator$/{p=1;next} /^## /{p=0} p' "$DOC"; }
for pat in '**1. Tell the two apart: `<name>@<machine>`.**' 'export GIT_AUTHOR_NAME="research@mini" GIT_COMMITTER_NAME="research@mini"' \
           '**a host session cannot reach a laptop session**' 'the pull request review, the issue, the daily note; or to the operator' \
           'Opening SSH from the host back to the main is not the fix' '**3. `@machine` is a label, not authentication.**' \
           '**4. Reaching a test machine: a scoped key to one unprivileged account.**' 'prefix the key with `restrict`' \
           'that is a rule you keep' "Layer 1's pf rules enforce it too" 'add `command="<that command>"` too'; do
  two | grep -F -- "$pat" >/dev/null && ok "two machines: $pat" || no "two machines: missing '$pat'" "FORTRESS.md § Two machines, one operator"
done
grep -F '**A `send` reaches only sessions on the same machine.**' "$SK" >/dev/null \
  && ok "orchestration-ladder: a send reaches only sessions on the same machine" \
  || no "orchestration-ladder does not say a send stays on its machine" "$SK"

echo "── Layers 1 and 3 never lock the main out of the mini ──"
# Followed as written, the old layers shut the always-on host off from its own LAN: pf blocked the LAN
# before its one pass rule could match (`quick`: first match wins), that rule wanted source port 22
# (a client's source port is random), Screen Sharing had no rule at all, and sshd was told to listen
# on 127.0.0.1 only. The rules below are the ones FORTRESS.md ships, replayed packet by packet by a
# first-match reader of their own small grammar, which must first fail the old ruleset.
PF="$T/aios-fortress.pf"
awk '/^# \/etc\/pf\.anchors\/aios-fortress/{on=1} on&&/^```/{exit} on' "$DOC" > "$PF"
[ -s "$PF" ] && ok "FORTRESS.md ships the pf rules as the aios-fortress anchor" || no "no aios-fortress anchor block in FORTRESS.md"
cat > "$T/old.pf" <<'OLD'
block in quick from <local_nets>
pass in quick proto tcp from 192.168.x.x port 22 to any port 22
pass out proto udp from any to any port 53
table <local_nets> { 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12 }
OLD
cat > "$T/first.pf" <<'FIRST'
main = "192.168.x.x"
table <local_nets> const { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }
pass out quick all keep state
pass in quick proto tcp from $main to any port { 22, 5900 } keep state
pass in quick proto udp from any port 67 to any port 68
block in quick from <local_nets>
FIRST
cat > "$T/pfeval.py" <<'PYE'
import ipaddress, re, sys
# A first-match reader for the small pf grammar FORTRESS.md uses. Anything else is refused, so the
# doc cannot drift into syntax this reader skips over. A pass keeps state unless `no state`; pf's
# default pass (no rule matched) keeps none, so a reply then meets the rules on its own.
def group(toks, i):
    if toks[i] != "{": return [toks[i]], i + 1
    j = toks.index("}", i)
    return toks[i + 1:j], j + 1
def addr(toks, i):
    neg = toks[i] == "!"
    if neg: i += 1
    items, i = group(toks, i)
    return (neg, items), i
def load(path, main_ip):
    macros, tables, rules = {}, {}, []
    for raw in open(path, encoding="utf-8"):
        line = raw.split("#", 1)[0].strip()
        if not line: continue
        m = re.fullmatch(r'(\w+)\s*=\s*"([^"]*)"', line)
        if m:
            v = m.group(2)
            macros[m.group(1)] = main_ip if v == "192.168.x.x" else v.replace("192.168.x.", "192.168.1."); continue
        m = re.fullmatch(r'table\s+<(\w+)>\s+(?:const\s+)?\{([^}]*)\}', line)
        if m:
            tables[m.group(1)] = [ipaddress.ip_network(x.strip()) for x in m.group(2).split(",")]; continue
        line = re.sub(r"\$(\w+)", lambda mm: macros[mm.group(1)], line)
        toks = line.replace("{", " { ").replace("}", " } ").replace(",", " ").replace("!", " ! ").split()
        r = {"act": toks[0], "dir": None, "quick": False, "on": None, "af": None, "proto": None, "state": True,
             "src": None, "sport": None, "dst": None, "dport": None, "icmp6": None}
        if r["act"] not in ("pass", "block"): sys.exit("cannot read rule: " + line)
        i = 1
        try:
            if r["act"] == "block" and toks[i] in ("return", "drop"): i += 1
            if toks[i] in ("in", "out"): r["dir"] = toks[i]; i += 1
            if toks[i] == "quick": r["quick"] = True; i += 1
            if toks[i] == "on": r["on"] = toks[i + 1]; i += 2
            if toks[i] in ("inet", "inet6"): r["af"] = toks[i]; i += 1
            if toks[i] == "proto": r["proto"], i = group(toks, i + 1)
            if toks[i] == "all": i += 1
            else:
                if toks[i] == "from":
                    r["src"], i = addr(toks, i + 1)
                    if i < len(toks) and toks[i] == "port": r["sport"], i = group(toks, i + 1)
                if i < len(toks) and toks[i] == "to":
                    r["dst"], i = addr(toks, i + 1)
                    if i < len(toks) and toks[i] == "port": r["dport"], i = group(toks, i + 1)
            if i < len(toks) and toks[i] == "icmp6-type": r["icmp6"], i = group(toks, i + 1)
            if toks[i:] == ["no", "state"]: r["state"] = False; i = len(toks)
            elif toks[i:] in ([], ["keep", "state"]): i = len(toks)
        except (IndexError, ValueError):
            sys.exit("cannot read rule: " + line)
        if i != len(toks): sys.exit("cannot read rule: " + line)
        rules.append(r)
    return tables, rules
def one(item, ip, tables):
    if item == "any": return True
    if item.startswith("<"): return any(ip.version == n.version and ip in n for n in tables.get(item[1:-1], []))
    n = ipaddress.ip_network(item, strict=False)
    return n.version == ip.version and ip in n
def hit(spec, ip, tables):
    if spec is None: return True
    neg, items = spec
    # pf: a rule naming only addresses of one family applies to that family only
    fams = {ipaddress.ip_network(x, strict=False).version for x in items if x != "any" and not x.startswith("<")}
    if fams and not any(x == "any" or x.startswith("<") for x in items) and ip.version not in fams: return False
    return any(one(x, ip, tables) for x in items) != neg
def match(rules, tables, d, proto, src, sport, dst, dport, iface):
    s, t = ipaddress.ip_address(src), ipaddress.ip_address(dst)
    last = None   # pf: the last matching rule decides, unless a matching `quick` rule ends the search first
    for r in rules:
        if r["dir"] and r["dir"] != d: continue
        if r["on"] and r["on"] != iface: continue
        if r["af"] and {"inet": 4, "inet6": 6}[r["af"]] != s.version: continue
        if r["proto"] and proto not in {"icmp6" if p == "ipv6-icmp" else p for p in r["proto"]}: continue
        if not hit(r["src"], s, tables) or not hit(r["dst"], t, tables): continue
        if r["sport"] and str(sport) not in r["sport"]: continue
        if r["dport"] and str(dport) not in r["dport"]: continue
        if r["icmp6"] and (proto != "icmp6" or dport not in r["icmp6"]): continue
        if r["quick"]: return r
        last = r
    return last
def verdict(path, d, proto, src, sport, dst, dport, iface="en0", main_ip="192.168.1.20"):
    tables, rules = load(path, main_ip)
    r = match(rules, tables, d, proto, src, sport, dst, dport, iface)
    if r and r["act"] == "block": return "block"
    if r and r["state"]: return "pass"
    back = match(rules, tables, "out" if d == "in" else "in", proto, dst, dport, src, sport, iface)
    return "pass" if not back or back["act"] == "pass" else "reply-blocked"
a = sys.argv[1:]
print(verdict(a[0], a[1], a[2], a[3], a[4], a[5], a[6], *(a[7:8] or ["en0"])))
PYE
v(){ python3 "$T/pfeval.py" "$@" 2>&1; }
MINI=192.168.1.30; TS=100.64.0.30
[ "$(v "$T/old.pf" in tcp 192.168.1.20 51234 $MINI 22)" = block ] && ok "control: the reader finds the old rules blocked SSH from the main" \
  || no "control: the reader passed the old rules" "it cannot catch the lockout it exists for"
[ "$(v "$T/first.pf" out tcp $MINI 50000 192.168.1.1 80)" = pass ] && [ "$(v "$T/first.pf" in tcp fe80::50 51234 fe80::30 5900)" = pass ] \
  && ok "control: the reader finds a pass-all-out ruleset let the mini reach the router and the LAN reach :5900 over IPv6" \
  || no "control: the reader missed the open ruleset" "it cannot catch the egress and IPv6 holes it exists for"
sed 's/^\(pass in quick proto tcp from .*\) keep state$/\1 no state/' "$PF" > "$T/nostate.pf"
[ "$(v "$T/nostate.pf" in tcp 192.168.1.20 51234 $MINI 22)" = reply-blocked ] && ok "control: the reader finds a stateless SSH rule whose replies the LAN block stops" \
  || no "control: the reader ignores state" "a pass whose replies are blocked would still read as a pass"
want(){ exp=$1; what=$2; shift 2; got=$(v "$PF" "$@"); [ "$got" = "$exp" ] && ok "$what → $exp" || no "$what → $got (want $exp)" "the anchor block in FORTRESS.md"; }
want pass  "SSH from the main, from a random source port"         in tcp 192.168.1.20 51234 $MINI 22
want pass  "Screen Sharing from the main"                         in tcp 192.168.1.20 51234 $MINI 5900
want pass  "SSH over Tailscale"                                   in tcp 100.101.102.103 51234 $TS 22 utun3
want pass  "a DHCP reply from the router"                         in udp 192.168.1.1 67 255.255.255.255 68
want block "SSH from another LAN host"                            in tcp 192.168.1.50 51234 $MINI 22
want block "file sharing from another LAN host"                   in tcp 192.168.1.50 51234 $MINI 445
want block "a LAN host spoofing a public source address"          in tcp 203.0.113.9 51234 $MINI 445
want block "another tailnet device on a port that is not SSH"     in tcp 100.101.102.104 51234 $TS 445 utun3
want block "Screen Sharing from a LAN host over link-local IPv6"  in tcp fe80::50 51234 fe80::30 5900
want block "SSH from a LAN host's global IPv6 address"            in tcp 2001:db8:1::50 51234 2001:db8:1::30 22
want block "an IPv6 router advertisement (the mini runs on IPv4)" in icmp6 fe80::1 0 fe80::30 routeradv
want pass  "the mini's own loopback, IPv6 included"               in tcp ::1 51234 ::1 8080 lo0
want block "the mini → the router's admin page"                   out tcp $MINI 50000 192.168.1.1 80
want block "the mini → a NAS share"                               out tcp $MINI 50000 192.168.1.40 445
want block "the mini → the main"                                  out tcp $MINI 50000 192.168.1.20 22
want block "the mini → the main over Tailscale"                   out tcp $TS 50000 100.101.102.103 22 utun3
want block "the mini → a LAN host over link-local IPv6"           out tcp fe80::30 50000 fe80::40 445
want block "the mini → a LAN host's global IPv6 address"          out tcp 2001:db8:1::30 50000 2001:db8:1::50 22
want block "the mini → a DNS server on the LAN it was not given"  out udp $MINI 50000 192.168.1.2 53
want block "the mini → a Wake-on-LAN broadcast"                   out udp $MINI 50000 255.255.255.255 9
want block "the mini → an mDNS answer"                            out udp $MINI 5353 224.0.0.251 5353
want pass  "the mini → its DNS server"                            out udp $MINI 50000 192.168.1.1 53
want pass  "the mini → a DHCP broadcast"                          out udp 0.0.0.0 68 255.255.255.255 67
want pass  "the mini → the router to renew its lease"             out udp $MINI 68 192.168.1.1 67
want pass  "the mini → Tailscale's DNS"                           out udp $TS 50000 100.100.100.100 53 utun3
want pass  "the mini → the internet"                              out tcp $MINI 50000 203.0.113.10 443
if command -v pfctl >/dev/null 2>&1; then
  sed 's/192\.168\.x\.x/192.168.1.20/; s/192\.168\.x\./192.168.1./' "$PF" > "$T/check.pf"
  pfctl -nf "$T/check.pf" >/dev/null 2>"$T/pfctl.err" && ok "pfctl parses the shipped anchor" || no "pfctl refuses the shipped anchor" "$(cat "$T/pfctl.err")"
else
  ok "pfctl parse: skipped (no pfctl here; the macOS lane runs it)"
fi
# Turning pf on freezes every LAN connection it did not see start, so the session that runs the
# step cannot undo it. The doc's timer line must turn pf off again unless kept, and an old keep
# file must not disarm it. Run that very line with pfctl stubbed and the wait replaced.
NET=$(grep -o "sh -c '[^']*aios-fortress-keep[^']*'" "$DOC" | head -1)
printf '#!/bin/sh\necho "$*" >> "%s/pfctl.log"\n' "$T" > "$T/pfctl"; chmod +x "$T/pfctl"
net(){ rm -f "$T/pfctl.log"; eval "$(printf '%s' "$NET" | sed "s#/var/run/aios-fortress-keep#$T/keep#g; s#pfctl #$T/pfctl #g; s#sleep [0-9][0-9]*#$1#")"; cat "$T/pfctl.log" 2>/dev/null; }
if [ -n "$NET" ] && grep -F "sudo nohup $NET" "$DOC" >/dev/null; then
  [ "$(net :)" = "$(printf -- '-e -f /etc/pf.conf\n-d')" ] && ok "the safety net turns pf off again when nobody keeps it" || no "the safety net left pf on unkept" "$(net :)"
  [ "$(net "touch $T/keep")" = "-e -f /etc/pf.conf" ] && ok "the safety net leaves pf on once kept" || no "the safety net turned pf off though kept" "$(net "touch $T/keep")"
  touch "$T/keep"
  [ "$(net :)" = "$(printf -- '-e -f /etc/pf.conf\n-d')" ] && ok "an old keep file does not disarm the safety net" || no "a keep file from an earlier run disarmed the safety net"
else
  no "FORTRESS.md turns pf on without a safety net that turns it off again"
fi
# Pasted together with the timer, a sudo password prompt would swallow the timer line; and a keep
# step that keeps without looking would keep a pf that never came on.
[ "$(grep -B1 -F "sudo nohup $NET" "$DOC" | head -1)" = '```bash' ] && grep -x 'sudo -v' "$DOC" >/dev/null \
  && ok "sudo -v runs in a block of its own, before the timer's" || no "the timer line shares a block with what may ask for a password"
grep -F "Status: Enabled' && sudo touch /var/run/aios-fortress-keep" "$DOC" >/dev/null \
  && ok "the keep step keeps pf only once it reads Enabled" || no "the keep step keeps pf without checking it is on"
grep -F "grep -q 'anchor \"aios-fortress\"' /etc/pf.conf || printf" "$DOC" >/dev/null \
  && ok "the anchor lines are appended to /etc/pf.conf once, however often the step runs" || no "running the step twice appends the anchor twice"
grep -q '/etc/pf.anchors/aios-fortress' "$DOC" && ! grep -qE 'Create `/etc/pf\.conf`' "$DOC" \
  && ok "the rules go in an anchor; Apple's /etc/pf.conf is extended, never replaced" || no "FORTRESS.md replaces /etc/pf.conf"
! grep -q '/Library/LaunchDaemons/com.apple.pfctl.plist' "$DOC" \
  && ok "no step names a com.apple.pfctl.plist that does not exist in /Library" || no "the persist step names a file that does not exist"
grep -A12 'com.the-aios.fortress-pf.plist >/dev/null' "$DOC" | grep '<string>-e</string>' >/dev/null \
  && ok "pf is enabled at boot by a LaunchDaemon of the operator's own" || no "nothing enables pf after a reboot"
SSHD="$T/000-fortress.conf"
awk '/^# No ListenAddress/{on=1} on&&/^```/{exit} on' "$DOC" | sed 's/<agent_user_account>/agentuser/' > "$SSHD"
[ -s "$SSHD" ] && ! grep -qE '^[[:space:]]*ListenAddress' "$SSHD" \
  && ok "the sshd settings set no ListenAddress (127.0.0.1 shut the main out)" || no "the sshd block still sets ListenAddress" "$(grep -n ListenAddress "$SSHD")"
grep -q '/etc/ssh/sshd_config.d/000-fortress.conf' "$DOC" && ok "the sshd settings go in a drop-in that sorts before Apple's" || no "the sshd settings are not a drop-in"
# macOS only: the layer is written for it, and elsewhere sshd -t as a user can fail on a missing
# privilege-separation folder, which says nothing about the settings.
SSHDBIN=$(command -v sshd 2>/dev/null || ls /usr/sbin/sshd 2>/dev/null)
if [ "$(uname -s)" = Darwin ] && [ -n "$SSHDBIN" ] && ssh-keygen -q -t ed25519 -N '' -f "$T/hk" 2>/dev/null; then
  printf 'Include %s\n' "$SSHD" > "$T/sshd_config"
  "$SSHDBIN" -t -f "$T/sshd_config" -h "$T/hk" 2>"$T/sshd.err" && ok "sshd -t accepts the shipped settings" || no "sshd -t refuses the shipped settings" "$(cat "$T/sshd.err")"
else
  ok "sshd -t: skipped (not macOS, or no sshd here)"
fi

echo "── the four properties of an unattended host (#311) ──"
four() { awk '/^## The four properties of an unattended agent host$/{p=1;next} /^## /{p=0} p' "$DOC"; }
[ "$(four | grep -c '^| \*\*')" -eq 4 ] && ok "four properties: one row each" || no "four properties: expected 4 rows" "$(four | grep -c '^| \*\*')"
net=$(four | grep -F '**Network access is an allowlist.**')
for pat in "Layer 1's \`pf\` rules" '(except its DNS server and DHCP)' 'any internet address on any port' '**not yet a destination allowlist**'; do
  printf '%s' "$net" | grep -F -- "$pat" >/dev/null && ok "four properties, network row: $pat" || no "four properties, network row: missing '$pat'" "it must describe Layer 1 as shipped"
done
for stale in 'permits outbound DNS, HTTP, and HTTPS' 'outbound web ports'; do
  printf '%s' "$net" | grep -F -- "$stale" >/dev/null && no "four properties, network row still says '$stale'" "Layer 1 changed in #515" || ok "four properties, network row: no '$stale'"
done

echo "── a send to a busy session is held; newer ones from its sender ride it, and only replaces: true replaces (#466, #266) ──"
CL="$(dirname "$0")/../CLAUDE.md"
for f in "$CL" "$SK"; do
  for pat in 'is held (`.holding`' 'only `"replaces": true` replaces' 'own file name (`<from>-<name>-<stamp>.json`)' 'make it cumulative' "grep -lE '\"name\": ?\"<name>\"' ~/.aios/spawn-inbox/*.holding" 'what is held for you before judging a sender'; do
    grep -F -- "$pat" "$f" >/dev/null && ok "held sends, ${f#*/../}: $pat" || no "held sends: ${f#*/../} is missing '$pat'"
  done
done
# The grep it teaches must match what the surface writes: indented JSON, a space after the colon.
INBOX_T=$(mktemp -d "${TMPDIR:-/tmp}/held.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
printf '{\n  "action": "send",\n  "name": "aios-app",\n  "from": "sarah"\n}\n' > "$INBOX_T/a.json.holding"
printf '{"action":"send","name":"aios-app-2","from":"sarah"}\n' > "$INBOX_T/b.json.holding"
[ "$(grep -lE '"name": ?"aios-app"' "$INBOX_T"/*.holding | wc -l | tr -d ' ')" = 1 ] \
  && ok "held sends: the taught grep finds an indented request, not a longer name" || no "held sends: the taught grep misses the surface's JSON"
rm -rf "$INBOX_T"

echo
echo "── $PASS passed, $FAIL failed ──"
[ "$FAIL" -eq 0 ]
