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
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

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
  FX="$(mktemp -d)"; mkdir -p "$FX/home"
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
cat > "$T/pfeval.py" <<'PYE'
import ipaddress, re, sys
def load(path, main_ip):
    macros, tables, rules = {}, {}, []
    for raw in open(path, encoding="utf-8"):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        m = re.fullmatch(r'(\w+)\s*=\s*"([^"]*)"', line)
        if m:
            macros[m.group(1)] = main_ip if m.group(2) == "192.168.x.x" else m.group(2); continue
        m = re.fullmatch(r'table\s+<(\w+)>\s+(?:const\s+)?\{([^}]*)\}', line)
        if m:
            tables[m.group(1)] = [ipaddress.ip_network(x.strip()) for x in m.group(2).split(",")]; continue
        m = re.fullmatch(r'(pass|block)\s+(in|out)(\s+quick)?(?:\s+all|(?:\s+proto\s+(tcp|udp))?\s+from\s+(\S+)(?:\s+port\s+(\d+))?(?:\s+to\s+any(?:\s+port\s+(\d+|\{[^}]*\}))?)?)(?:\s+keep state)?', line)
        if not m:
            sys.exit("cannot read rule: " + line)
        act, d, quick, proto, src, sport, dport = m.groups()
        ports = None if not dport else {int(x) for x in re.findall(r"\d+", dport)}
        rules.append((act, d, bool(quick), proto, src, int(sport) if sport else None, ports))
    return macros, tables, rules
def verdict(path, proto, src, sport, dport, main_ip="192.168.1.20"):
    macros, tables, rules = load(path, main_ip)
    ip = ipaddress.ip_address(src)
    def src_ok(s):
        if s is None or s == "any": return True
        if s.startswith("$"): return ip == ipaddress.ip_address(macros[s[1:]])
        if s.startswith("<"): return any(ip in n for n in tables.get(s[1:-1], []))
        if s == "192.168.x.x": return ip == ipaddress.ip_address(main_ip)
        return ip == ipaddress.ip_address(s)
    last = "pass"   # pf: the last matching rule decides, unless a matching `quick` rule ends the search first
    for act, d, quick, p, s, sp, dp in rules:
        if d != "in": continue
        if p and p != proto: continue
        if not src_ok(s): continue
        if sp is not None and sp != sport: continue
        if dp is not None and dport not in dp: continue
        if quick: return act
        last = act
    return last
print(verdict(sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), int(sys.argv[5])))
PYE
v(){ python3 "$T/pfeval.py" "$@" 2>&1; }
[ "$(v "$T/old.pf" tcp 192.168.1.20 51234 22)" = block ] && ok "control: the reader finds the old rules blocked SSH from the main" \
  || no "control: the reader passed the old rules" "it cannot catch the lockout it exists for"
want(){ got=$(v "$PF" "$1" "$2" "$3" "$4"); [ "$got" = "$5" ] && ok "$6 → $5" || no "$6 → $got (want $5)" "the anchor block in FORTRESS.md"; }
want tcp 192.168.1.20 51234 22   pass  "SSH from the main, from a random source port"
want tcp 192.168.1.20 51234 5900 pass  "Screen Sharing from the main"
want tcp 100.101.102.103 51234 22 pass "SSH over Tailscale (100.x is not the LAN)"
want udp 192.168.1.1 67 68       pass  "a DHCP reply from the router"
want tcp 192.168.1.50 51234 22   block "SSH from another LAN host"
want tcp 192.168.1.50 51234 445  block "file sharing from another LAN host"
if command -v pfctl >/dev/null 2>&1; then
  sed 's/192\.168\.x\.x/192.168.1.20/' "$PF" > "$T/check.pf"
  pfctl -nf "$T/check.pf" >/dev/null 2>"$T/pfctl.err" && ok "pfctl parses the shipped anchor" || no "pfctl refuses the shipped anchor" "$(cat "$T/pfctl.err")"
else
  ok "pfctl parse: skipped (no pfctl here; the macOS lane runs it)"
fi
grep -q '/etc/pf.anchors/aios-fortress' "$DOC" && ! grep -qE 'Create `/etc/pf\.conf`' "$DOC" \
  && ok "the rules go in an anchor; Apple's /etc/pf.conf is extended, never replaced" || no "FORTRESS.md replaces /etc/pf.conf"
! grep -q '/Library/LaunchDaemons/com.apple.pfctl.plist' "$DOC" \
  && ok "no step names a com.apple.pfctl.plist that does not exist in /Library" || no "the persist step names a file that does not exist"
grep -A12 'com.the-aios.fortress-pf.plist >/dev/null' "$DOC" | grep -q '<string>-e</string>' \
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

echo
echo "── $PASS passed, $FAIL failed ──"
[ "$FAIL" -eq 0 ]
