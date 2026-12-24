#!/usr/bin/env bash
# hooks/install/defenses.py (#346): the defense switch merges into Claude Code's settings and never
# claims a level that is not in force. Every case runs under a scratch HOME with fixture settings.
# (The rules are proven to FIRE by tests/live/defenses-probe.sh, which needs a live Claude Code session.)
# Usage: bash tests/defenses.test.sh [repo-root]. Written for bash 3.2.
set -u
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
DF="$ROOT/hooks/install/defenses.py"
pass=0; fail=0
ok(){ pass=$((pass+1)); echo "  ok   $1"; }
no(){ fail=$((fail+1)); echo "  FAIL $1"; [ $# -gt 1 ] && echo "       $2"; return 0; }
echo "defenses"
T=$(mktemp -d "${TMPDIR:-/tmp}/dfs.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
fresh(){ rm -rf "${T:?}/h"; mkdir -p "$T/h/.claude" "$T/h/aios/.claude" "$T/h/aios/hooks"; H="$T/h"; S="$H/.claude/settings.json"; }
df(){ HOME="$H" AIOS_ROOT="$H/aios" CLAUDE_CODE_SESSION_ID="${SID:-}" python3 "$DF" "$@"; }   # the session id is the test's, never the caller's
level(){ df --check --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["level"])'; }
js(){ python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))" "$@"; }

# 1. Nothing written yet: Standard.
fresh; [ "$(level)" = standard ] && ok "no rules of the switch: Standard" || no "an empty settings file is not Standard"
# 1b. --check is pre-approved by /aios:defenses, so it never acts: with any option that writes, both are refused.
tree(){ (cd "$H" && find . -type f -o -type d | sort | while IFS= read -r f; do printf '%s ' "$f"; [ -f "$f" ] && cksum < "$f" || echo; done); }
readonly_check(){ # <what> <options...>: refused, saying so, and nothing under the home folder changed
  local what="$1" before out rc; shift; before="$(tree)"; out=$(df --check "$@" 2>&1); rc=$?
  [ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'only reads' && [ "$(tree)" = "$before" ] \
    && ok "--check with $what: refused, nothing written" || no "--check with $what acted" "rc=$rc $out"; }
fresh; readonly_check "--set raised" --set raised --yes
df --set raised --yes >/dev/null; readonly_check "--set standard" --set standard --yes; readonly_check "--update-lower" --update-lower --yes
df --update-lower --yes >/dev/null; readonly_check "--update-restore" --update-restore; SID=s1 readonly_check "--update-adopt" --update-adopt
python3 -c 'import os,sys,time; t=time.time()-7200; os.utime(sys.argv[1],(t,t))' "$H/.claude/aios-defenses-update.json"; readonly_check "--recover" --recover
# 2. Raise; the operator's own rules survive a round trip to Standard.
fresh; cat > "$S" <<'EOF'
{"model": "opus", "permissions": {"allow": ["Bash(ls *)"], "deny": ["Bash(sh)"]},
 "sandbox": {"enabled": false}, "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "true"}]}]}}
EOF
cp "$S" "$T/orig.json"
OUT=$(df --set raised --yes); [ "$(level)" = raised ] && ok "--set raised, then --check: raised" || no "--set raised did not read back as raised" "$OUT"
[ "$(js "$S" 'd["sandbox"]["enabled"]')" = True ] && [ "$(js "$S" 'd["sandbox"]["autoAllowBashIfSandboxed"]')" = True ] \
  && ok "the sandbox is on, sandboxed commands run without a prompt" || no "sandbox scalars missing"
[ "$(js "$S" 'd["sandbox"]["allowUnsandboxedCommands"]')" = False ] && ok "a command the sandbox blocks is not retried outside it" || no "allowUnsandboxedCommands is not false"
[ "$(js "$S" 'd["sandbox"]["network"]["strictAllowlist"]')" = True ] && ok "an unlisted host is refused, never asked (strictAllowlist)" || no "strictAllowlist is not true"
cp "$S" "$T/keep.json"; mv "$H/.claude/aios-defenses.json" "$T/keep-ledger.json"; cp "$T/orig.json" "$S"; OUT=$(df --set raised); cp "$T/keep.json" "$S"; mv "$T/keep-ledger.json" "$H/.claude/aios-defenses.json"
printf '%s' "$OUT" | grep -qF "Under Raised, session commands reach no internet host except the update check's. To build software in a session, lower to Standard with /aios:defenses and raise it after." \
  && df --check | grep -qF "To build software in a session, lower to Standard with /aios:defenses" \
  && ok "the raise list and --check carry the network wording exactly" || no "the network wording differs" "$OUT"
js "$S" '"~/aios/hooks" in d["sandbox"]["filesystem"]["denyWrite"] and "~/aios/.git/hooks" in d["sandbox"]["filesystem"]["denyWrite"]' | grep -q True \
  && ok "writes are denied to hooks/ and .git/hooks" || no "the protected folders are not write-denied"
js "$S" 'not any(".aios-run" in x for x in d["sandbox"]["filesystem"]["denyWrite"])' | grep -q True \
  && ok "the uv cache sandboxed sessions use is never write-denied (the floor runs under Raised)" || no "denyWrite covers .aios-run"
js "$S" '"~/.config/gh" in d["sandbox"]["filesystem"]["denyRead"] and "~/aios/mcps/playwright-mcp/auth" in d["sandbox"]["filesystem"]["denyRead"]' | grep -q True \
  && ok "reads are denied to the gh token and the browser-login folder" || no "denyRead lacks the gh token or the browser login"
js "$S" '"Edit(~/aios/hooks/**)" in d["permissions"]["ask"] and "Edit(~/.claude/settings.json)" in d["permissions"]["ask"]' | grep -q True \
  && ok "the file tools ask before editing hooks/ and the settings" || no "Edit asks missing"
js "$S" 'not any(x.startswith("Write(") for x in d["permissions"]["ask"])' | grep -q True \
  && ok "no Write(path) rule: Claude Code never matches one and warns about it at every start" || no "a Write(path) rule was written"
js "$S" 'not any("github.com" in json.dumps(v) for v in [d.get("sandbox",{}).get("network",{})])' | grep -q True \
  && ok "no github.com is allowed to sandboxed commands" || no "github.com was allowed"
[ -d "$H/.aios/spawn-inbox" ] && [ -d "$H/.aios/bus-payloads" ] && ok "the allow-listed bus folders exist (a missing path has no effect on Linux)" || no "bus folders not created"
[ -f "$H/.claude/aios-defenses.json" ] && ok "the ledger is in ~/.claude, outside the vault" || no "no ledger"
[ "$(js "$S" 'd["permissions"]["deny"].count("Bash(sh)")')" = 1 ] && ok "a rule the operator already had is not doubled" || no "an existing rule was added twice"
df --set standard --yes >/dev/null
python3 - "$T/orig.json" "$S" <<'PY' && ok "--set standard restores the operator's settings exactly (their deny rule kept)" || no "Standard did not restore the operator's settings"
import json, sys
a, b = (json.load(open(p)) for p in sys.argv[1:3])
sys.exit(0 if a == b else 1)
PY
[ ! -f "$H/.claude/aios-defenses.json" ] && ok "the ledger goes with the rules" || no "the ledger stayed"
# 2b. Lowering clears the uv cache a sandboxed session could have written (it would run unsandboxed later).
fresh; df --set raised --yes >/dev/null; mkdir -p "$H/aios/.aios-run/uv-cache/pkg"; echo x > "$H/aios/.aios-run/uv-cache/pkg/f"
df --check | grep -q 'clears the uv cache' && df --set standard --yes >/dev/null; [ ! -e "$H/aios/.aios-run/uv-cache" ] \
  && ok "lowering to Standard clears the sandboxed sessions' uv cache, and --check says it will" || no "the uv cache survived a lowering"
df --set raised --yes >/dev/null; mkdir -p "$H/aios/.aios-run/uv-cache/pkg"; df --update-lower --yes >/dev/null
[ ! -e "$H/aios/.aios-run/uv-cache" ] && ok "lowering for an update clears it too" || no "the uv cache survived the update's lowering"
df --update-restore >/dev/null
# 3. A hand-deleted rule reads custom and names the rule.
fresh; df --set raised --yes >/dev/null
python3 - "$S" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["permissions"]["deny"].remove("Bash(gh auth token)"); json.dump(d, open(sys.argv[1], "w"))
PY
OUT=$(df --check --json); printf '%s' "$OUT" | grep -q '"level": "custom"' && printf '%s' "$OUT" | grep -q 'Bash(gh auth token)' \
  && ok "one rule removed by hand: custom, naming the rule" || no "a missing rule was not reported" "$OUT"
# 4. Lowering without --yes changes nothing and lists what it would loosen.
fresh; df --set raised --yes >/dev/null; cp "$S" "$T/raised.json"; OUT=$(df --set standard); RC=$?
[ "$RC" = 3 ] && cmp -s "$S" "$T/raised.json" && printf '%s' "$OUT" | grep -q 'denyWrite' \
  && ok "lowering without --yes lists what it loosens and writes nothing" || no "an unconfirmed lowering acted" "rc=$RC"
# 4b. Raising is asked the same way: the list first, nothing written, not even the ledger or the bus folders.
fresh; printf '{"model": "opus"}' > "$S"; cp "$S" "$T/before-raise.json"; OUT=$(df --set raised); RC=$?
[ "$RC" = 3 ] && cmp -s "$S" "$T/before-raise.json" && [ ! -e "$H/.claude/aios-defenses.json" ] && [ ! -e "$H/.aios" ] && [ "$(level)" = standard ] \
  && ok "raising without --yes writes nothing" || no "an unconfirmed raise acted" "rc=$RC"
df --set raised --yes >/dev/null; printf '%s\n' "$OUT" | grep '^+ ' | sort > "$T/listed"
printf '{"model": "opus"}' > "$S"; rm -f "$H/.claude/aios-defenses.json"; df --set raised --yes >/dev/null
python3 - "$H/.claude/aios-defenses.json" "$S" <<'PY' | sort > "$T/written"
import json, sys                                    # each rule the ledger records, if the settings really hold it
a = json.load(open(sys.argv[1]))["added"]; s = json.load(open(sys.argv[2]))
def at(k):
    d = s
    for p in k.split("."): d = d[p]
    return d
for k in a["scalars"]: print("+ %s = %s" % (k, json.dumps(at(k))))
for k, v in a["lists"].items():
    for i in v:
        if i in at(k): print("+ %s: %s" % (k, i))
PY
[ -s "$T/listed" ] && cmp -s "$T/listed" "$T/written" && ok "the list shown before the yes is exactly what the yes writes" || no "the raise list and what was written differ"
cp "$S" "$T/raised2.json"; OUT=$(df --set raised); RC=$?
[ "$RC" = 0 ] && cmp -s "$S" "$T/raised2.json" && printf '%s' "$OUT" | grep -q 'Already Raised' && ok "already Raised: nothing to ask" || no "raising twice asked again or wrote" "rc=$RC"
# 4c. A confirmed change answers in plain sentences: whoever pastes the line never sees a rule.
says(){ [ "$2" = "$3" ] && ! printf '%s\n' "$2" | grep -qE '^[-+]' && ok "$1: plain sentences, no rules" || no "$1 printed something else" "$2"; }
fresh; printf '{"model": "opus"}' > "$S"
says "--set raised --yes" "$(df --set raised --yes)" "Your defenses are now Raised. This applies right away, in open sessions too. If one still works the old way, restart it."
says "--set raised --yes, already Raised" "$(df --set raised --yes)" "Your defenses were already Raised. Nothing changed."
OUT=$(df --set standard); RC=$?; [ "$RC" = 3 ] && [ "$(printf '%s\n' "$OUT" | grep -c '^- ')" -gt 20 ] && ok "without --yes the lowering still lists every rule" || no "the lowering list is gone" "rc=$RC $OUT"
says "--update-lower --yes" "$(df --update-lower --yes)" "Your defenses are at Standard for this update. Raised comes back when it ends."
df --update-restore >/dev/null; mkdir -p "$H/aios/.aios-run/uv-cache"
says "--set standard --yes" "$(df --set standard --yes)" "Your defenses are now at Standard. What Raised had added is off, and everything you had set yourself stays. This applies right away, in open sessions too. If one still works the old way, restart it."
says "--set standard --yes, already Standard" "$(df --set standard --yes)" "Your defenses were already at Standard. Nothing changed."
# The level is read back: another settings file can win over the switch's, and then neither answer claims it.
printf '{"sandbox": {"enabled": false}}' > "$H/aios/.claude/settings.json"
says "raised, but a project file turns the sandbox off" "$(df --set raised --yes)" "Your defenses are partly raised: another settings file turns some protections off. Type /aios:defenses in a session to see which."
df --emit > "$H/aios/.claude/settings.json"
says "lowered, but a project file still holds Raised's rules" "$(df --set standard --yes)" "Some of your settings still differ. Type /aios:defenses in a session to see them."
rm "$H/aios/.claude/settings.json"; df --set raised --yes >/dev/null; df --update-lower --yes >/dev/null
says "raised by hand while an update holds it lowered" "$(df --set raised --yes)" "Your defenses are lowered for an update. Raised comes back when it ends."
df --update-restore >/dev/null
# 5. A project file that turns the sandbox off makes the level custom (it outranks the user file).
printf '{"sandbox": {"enabled": false}}' > "$H/aios/.claude/settings.json"
OUT=$(df --check --json); printf '%s' "$OUT" | grep -q '"level": "custom"' && printf '%s' "$OUT" | grep -q 'aios/.claude/settings.json' \
  && ok "a project settings file turning the sandbox off reads custom, naming the file" || no "a project override was missed" "$OUT"
# 6. Without a ledger, Standard removes only what Raised writes, and says so.
fresh; printf '{"permissions": {"ask": ["Bash(git push *)"]}}' > "$S"; df --set raised --yes >/dev/null; rm "$H/.claude/aios-defenses.json"
OUT=$(df --set standard --yes); [ "$(js "$S" 'd["permissions"]["ask"]')" = "['Bash(git push *)']" ] \
  && [ "$OUT" = "Your defenses are now at Standard. The record of what Raised added was missing, so every rule Raised sets was removed. If you had set one of them yourself, add it again. This applies right away, in open sessions too. If one still works the old way, restart it." ] \
  && ok "lost ledger: Standard removes only the switch's own rules, and says so" || no "a lost ledger removed the wrong rules" "$OUT"
# 6b. The operator's own sandbox, set before the switch was ever used: Standard, and no lowering touches it.
fresh; cat > "$S" <<'EOF'
{"permissions": {"deny": ["Bash(rm -rf /)", "Bash(rm -rf ~)"]}, "sandbox": {"enabled": true, "excludedCommands": ["osascript *"]}}
EOF
cp "$S" "$T/own.json"
same(){ python3 -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))==json.load(open(sys.argv[2])) else 1)' "$1" "$2"; }
OUT=$(df --check --json); printf '%s' "$OUT" | grep -q '"level": "standard"' && printf '%s' "$OUT" | grep -q '"own_sandbox": true' && printf '%s' "$OUT" | grep -q '"missing": \[\]' \
  && ok "the operator's own sandbox reads Standard, named as theirs, with no list of differences" || no "an operator's own sandbox read as the switch's" "$OUT"
echo '{}' | HOME="$H" AIOS_ROOT="$H/aios" python3 "$ROOT/hooks/claude-identity/context-monitor.py" 2>/dev/null | grep -q '🛡' && no "their own sandbox shows a badge" || ok "and no badge"
OUT=$(df --set standard --yes); same "$S" "$T/own.json" && printf '%s' "$OUT" | grep -q 'Nothing changed' \
  && ok "lowering without ever raising removes nothing of theirs" || no "a lowering deleted the operator's own sandbox" "$(cat "$S")"
df --set raised --yes >/dev/null; [ "$(level)" = raised ] || no "their settings did not raise"
df --set standard --yes >/dev/null; same "$S" "$T/own.json" && [ "$(level)" = standard ] \
  && ok "raise, then lower: their sandbox is as it was, and the level reads Standard" || no "a round trip changed the operator's own sandbox" "$(cat "$S")"
# 7. The update flow: lowered while it runs, back to Raised after, re-raised if it died.
fresh; df --set raised --yes >/dev/null; df --update-lower --yes >/dev/null
[ "$(level)" = lowered ] && ok "during an update the level reads lowered, never raised" || no "a lowered update read as $(level)"
df --update-restore >/dev/null; [ "$(level)" = raised ] && [ ! -f "$H/.claude/aios-defenses-update.json" ] && ok "after the update: Raised again, marker gone" || no "the update did not restore Raised"
df --update-lower --yes >/dev/null; mkdir -p "$H/aios/.aios-run/update-check.lock"; OUT=$(df --recover)
[ "$(level)" = lowered ] && printf '%s' "$OUT" | grep -q 'holds its lock' && ok "recover leaves a running update alone" || no "recover raised during a live update" "$OUT"
rmdir "$H/aios/.aios-run/update-check.lock"; OUT=$(df --recover)
[ "$(level)" = lowered ] && printf '%s' "$OUT" | grep -q 'started at' && ok "within the hour, recover leaves an update that may continue in a new session" || no "recover re-raised an update still in its hour" "$OUT"
python3 -c 'import os,sys,time; t=time.time()-7200; os.utime(sys.argv[1],(t,t))' "$H/.claude/aios-defenses-update.json"; OUT=$(df --recover)
[ "$(level)" = raised ] && printf '%s' "$OUT" | grep -q 'did not finish' && ok "an update lowered over an hour ago: recover re-raises and says so" || no "recover did not re-raise" "$OUT"
# 7b. The lowering names no session; only the update session that adopts it does. A '!'-style
# lowering, typed in a session that stays open, is still re-raised after the hour.
fresh; mkdir -p "$H/.claude/sessions"; printf '{"sessionId":"live-1","pid":%d}' $$ > "$H/.claude/sessions/1.json"
df --set raised --yes >/dev/null; SID=live-1 df --update-lower --yes >/dev/null
[ "$(js "$H/.claude/aios-defenses-update.json" 'd["session"]')" = "" ] && ok "the lowering records no session, even typed inside one" || no "the lowering pinned the session it was typed in"
age(){ python3 -c 'import os,sys,time; t=time.time()-7200; os.utime(sys.argv[1],(t,t))' "$H/.claude/aios-defenses-update.json"; }
age; OUT=$(df --recover); [ "$(level)" = raised ] && printf '%s' "$OUT" | grep -q 'did not finish' \
  && ok "an unadopted lowering is re-raised after the hour while the session it was typed in stays open" || no "a '!' lowering outlived the hour" "$OUT"
df --update-lower --yes >/dev/null; SID=live-1 df --update-adopt >/dev/null
js "$H/.claude/aios-defenses-update.json" 'd["session"]' | grep -qx live-1 && ok "the update session that adopts it pins the marker" || no "adopt did not pin the marker"
age; OUT=$(df --recover); [ "$(level)" = lowered ] && printf '%s' "$OUT" | grep -q 'still running' && ok "while the adopting session runs, recover leaves it lowered, past the hour" || no "recover raised a running update" "$OUT"
rm "$H/.claude/sessions/1.json"; OUT=$(df --recover); [ "$(level)" = raised ] && printf '%s' "$OUT" | grep -q 'did not finish' \
  && ok "the adopting session gone: recover re-raises at once" || no "recover waited for a dead update session" "$OUT"
grep -q 'defenses.py"), "--recover"' "$ROOT/hooks/context/floor-at-start.py" && ok "every session start runs --recover (outside the sandbox)" || no "the session start does not recover"
fresh; OUT=$(df --update-lower --yes); [ "$(level)" = standard ] && [ ! -f "$H/.claude/aios-defenses-update.json" ] && ok "an update on Standard lowers nothing and leaves no marker" || no "an update lowered Standard" "$OUT"
# 8. Connectors are found by their command, whatever name the operator gave them.
fresh; cat > "$H/.claude.json" <<'EOF'
{"mcpServers": {"my-slack": {"command": "npx", "args": ["-y", "@jtalk22/slack-mcp@5.0.0"]},
                "google-workspace": {"command": "uvx", "args": ["--from", "workspace-mcp==2.8.0", "workspace-mcp"]},
                "notes": {"command": "node", "args": ["notes.js"]}}}
EOF
df --set raised --yes >/dev/null
js "$S" '"mcp__my-slack__slack_send_message" in d["permissions"]["ask"] and "mcp__google-workspace__send_gmail_message" in d["permissions"]["ask"] and not any(x.startswith("mcp__notes__") for x in d["permissions"]["ask"])' | grep -q True \
  && ok "sending tools ask, matched by the connector's command, unrelated servers untouched" || no "connector rules wrong" "$(js "$S" '[x for x in d["permissions"]["ask"] if x.startswith("mcp__")]')"
# 9. An excludedCommands entry is shown as a hole; pending pushes are counted.
python3 - "$S" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["sandbox"]["excludedCommands"] = ["docker *"]; json.dump(d, open(sys.argv[1], "w"))
PY
df --check | grep -q 'hole: sandbox.excludedCommands runs docker' && ok "an excludedCommands entry is reported as a hole" || no "an excluded command was not reported"
python3 - "$S" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["sandbox"]["network"]["allowedDomains"] += ["github.com", "registry.npmjs.org"]; json.dump(d, open(sys.argv[1], "w"))
PY
OUT=$(df --check); printf '%s' "$OUT" | grep -q 'hole: sandbox.network.allowedDomains lets session commands reach github.com (and push' \
  && printf '%s' "$OUT" | grep -q 'reach registry.npmjs.org$' && ! printf '%s' "$OUT" | grep -q 'reach raw.githubusercontent.com' \
  && ok "an allowed host beyond Raised's own is a hole, github.com named for what it opens; Raised's own host is not" || no "extra hosts not reported" "$OUT"
df --check --json | python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(0 if d["extra_hosts"]==["github.com","registry.npmjs.org"] else 1)' && ok "--check --json lists the extra hosts for the App" || no "extra_hosts missing from the JSON"
# 10. A linked settings file stays a link; a linked AIOS folder is protected under both spellings.
fresh; mkdir -p "$T/real"; printf '{}' > "$T/real/settings.json"; ln -s "$T/real/settings.json" "$S"
df --set raised --yes >/dev/null; [ -L "$S" ] && grep -q denyWrite "$T/real/settings.json" && ok "a linked settings.json stays a link; its target holds the rules" || no "the link was replaced"
fresh; mkdir -p "$T/vault"; rm -rf "$H/aios"; ln -s "$T/vault" "$H/aios"; df --set raised --yes >/dev/null
js "$S" '"~/aios/hooks" in d["sandbox"]["filesystem"]["denyWrite"] and any(x.endswith("vault/hooks") and not x.startswith("~/aios") for x in d["sandbox"]["filesystem"]["denyWrite"])' | grep -q True \
  && ok "a linked AIOS folder is write-denied under both spellings" || no "the real path of a linked AIOS folder is not protected"
OUT=$(HOME="$H" AIOS_ROOT="$T/outside" python3 "$DF" --emit 2>/dev/null); printf '%s' "$OUT" | grep -qF "Edit(/$T/outside/hooks/**)" && printf '%s' "$OUT" | grep -qF "\"$T/outside/hooks\"" \
  && ok "an AIOS outside the home folder: the ask rule takes the absolute form (//), the sandbox path one slash" || no "an ask rule for an AIOS outside the home folder matches nothing" "$OUT"
# 10b. The status-line badge: nothing on Standard, the level otherwise, read from the settings.
CM="$ROOT/hooks/claude-identity/context-monitor.py"
badge(){ echo '{}' | HOME="$H" AIOS_ROOT="$H/aios" python3 "$CM" 2>/dev/null; }
fresh; badge | grep -q '🛡' && no "Standard shows a badge" || ok "Standard: no badge"
df --set raised --yes >/dev/null; badge | grep -q '🛡 raised' && ok "Raised: the status line shows 🛡 raised" || no "no raised badge"
python3 - "$S" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["sandbox"]["filesystem"]["denyWrite"].remove("~/aios/hooks"); json.dump(d, open(sys.argv[1], "w"))
PY
badge | grep -q '🛡 custom' && ok "a protected folder dropped by hand: the badge says custom, never raised" || no "the badge claimed raised with a rule missing"
df --set standard --yes >/dev/null; df --set raised --yes >/dev/null; df --update-lower --yes >/dev/null
badge | grep -q 'lowered for an update' && ok "during an update the badge says lowered, never raised" || no "no lowered badge during an update"
df --update-restore >/dev/null
# 11. Settings that are not valid JSON: nothing written.
fresh; printf '{broken' > "$S"; OUT=$(df --set raised --yes 2>&1); RC=$?
[ "$RC" = 1 ] && [ "$(cat "$S")" = '{broken' ] && ok "unreadable settings: exit 1, nothing written" || no "a broken settings file was written over" "rc=$RC $OUT"
# 12. What THIS person loses, looked up on their computer (--check --losses). Read-only, names only what is there.
losses(){ df --check --losses --json; }
lj(){ printf '%s' "$L" | python3 -c "import json,sys; d=json.load(sys.stdin)['losses']; k={x['kind']:x for x in d['stops']}; print(eval(sys.argv[1]))" "$1"; }
V="vault/00 - notes"
fresh; L=$(losses); [ "$(lj "[x for x in k if x != 'jobs']")" = "[]" ] && ok "an AIOS with nothing connected or added loses nothing by name" || no "an empty AIOS was told it loses something" "$L"
lj 'd["unclear"][-1] == "I may have missed something: a tool or a scheduled job I didn\x27t recognize could stop too."' | grep -q True && ok "it always says the look can miss something" || no "a clean look read as a guarantee"
cp "$ROOT/USER.md" "$H/aios/USER.md"; L=$(losses); [ "$(lj "[x for x in k if x != 'jobs']")" = "[]" ] \
  && ok "the template's examples are never read as this person's own" || no "the USER.md template's examples were reported" "$L"
mkdir -p "$H/aios/$V/projects" "$H/aios/$V/context/ventures/acme" "$H/aios/skills/custom/weather" "$H/aios/skills/custom/tidy" "$H/aios/skills/acme/portal" "$H/aios/skills/aios/shipped" \
  "$H/aios/hooks/custom" "$H/aios/agents/acme/sales" "$H/code/shop" "$H/.config/gh" "$H/.claude/plugins" "$H/plug"
cat > "$H/aios/USER.md" <<'EOF'
## Remote machines

- Studio: `ssh studio.local "cd ~/aios"`

## Sources

### Google accounts

- Google email: `me@example.com`
- Google Calendar — via Google Workspace MCP

### Communication

- Slack — we do not use it

## Command personalizations
EOF
printf 'repo=git@github.com:acme/ctx.git\nhash=x\n' > "$H/aios/$V/context/ventures/acme/.acme-sync"
printf '| Code | `~/code/shop` |\n| Drive | `~/not-there` |\n' > "$H/aios/$V/projects/shop.md"
printf 'Run it:\n```bash\ncurl https://example.com/w\n```\n' > "$H/aios/skills/custom/weather/SKILL.md"
printf 'Sort the notes. We dropped `curl` and `gh`. Setup: `brew install jq`.\n' > "$H/aios/skills/custom/tidy/SKILL.md"
printf 'Open it with `gh repo view`.\n' > "$H/aios/skills/acme/portal/SKILL.md"
printf 'Use `curl https://x.example`\n' > "$H/aios/skills/aios/shipped/SKILL.md"
printf '#!/usr/bin/env python3\n# requests.get is not used here\nprint(1)\n' > "$H/aios/hooks/custom/local.py"
printf 'import json, urllib.request\n' > "$H/aios/hooks/custom/rates.py"
printf 'p = "~/.config/gh/hosts.yml"\n' > "$H/aios/hooks/custom/token-reader.py"
printf 'Send with `curl -s https://x.example`\n' > "$H/aios/agents/acme/sales/acme-pitch.md"
printf 'fetch("https://x.example")\n' > "$H/plug/a.js"
printf '{"enabledPlugins": {"radar@shop": true, "off@shop": false}}' > "$S"
printf '{"plugins": {"radar@shop": [{"installPath": "%s/plug"}], "off@shop": [{"installPath": "%s/plug"}]}}' "$H" "$H" > "$H/.claude/plugins/installed_plugins.json"
printf '{"mcpServers": {"notes": {"command": "node"}}}' > "$H/.claude.json"
before="$(tree)"; L=$(losses); [ "$(tree)" = "$before" ] && ok "the lookup writes nothing, not even a cache beside the hooks" || no "the lookup wrote something"
eq(){ [ "$(lj "$2")" = "$3" ] && ok "$1" || no "$1" "$(lj "$2")"; }
eq "the daily plan's own sources are named, a source they don't use is not" "k['daily_plan']['names']" "['your calendar']"
eq "other computers are named" "k['computers']['names']" "['studio.local']"
eq "a mounted company is named" "k['companies']['names']" "['acme']"
eq "a folder their notes name is listed only if it exists" "k['folders']['names']" "['shop']"
eq "a saved sign-in is named in plain words" "k['sign_ins']['names']" "['your GitHub sign-in']"
[ "$(python3 -c 'import importlib.util as u,sys; s=u.spec_from_file_location("l",sys.argv[1]); m=u.module_from_spec(s); s.loader.exec_module(m); print(m.listed(["a","b","c"],None,"or")+"|"+m.listed(["a","b"]))' "$ROOT/hooks/install/defenses-losses.py")" = "a, b or c|a and b" ] \
  && grep -q "Commands can't use %s.\" % listed(names, word=\"or\")" "$ROOT/hooks/install/defenses-losses.py" && ok "sign-ins commands can't use read \"a or b\"" || no "sign-ins read \"a and b\": commands can't use either one"
eq "added tools are found by what they run; a bare mention, a comment, an install hint and the AIOS's own skills are not" \
  "sorted(k['tools']['names'])" "['acme-pitch', 'portal', 'radar', 'rates', 'token-reader', 'weather']"
eq "the tools line counts, and never names" "k['tools']['say']" "Some tools you added may stop, in part or fully: 2 skills, 1 agent, 1 plugin and 2 scripts. Ask me which."
eq "the names behind the counts are there, by kind" "k['tools']['groups']" "{'skills': ['weather', 'portal'], 'agents': ['acme-pitch'], 'plugins': ['radar'], 'scripts': ['rates', 'token-reader']}"
for d in books site lab; do mkdir -p "$H/code/$d"; printf '| Code | `~/code/%s` |\n' "$d" >> "$H/aios/$V/projects/shop.md"; done
cp "$H/aios/USER.md" "$T/user.md"; printf -- '- Google Tasks — on\n- Google Tasks list: `x`\n' > "$T/tasks"; sed -e "/via Google Workspace MCP/r $T/tasks" -e 's/we do not use it/on/' "$T/user.md" > "$H/aios/USER.md"
printf -- '- Google email (Personal): `p@example.com`\n- Google Calendar (Personal) — on\n' > "$T/tasks"; sed -i.bak "/via Google Workspace MCP/r $T/tasks" "$H/aios/USER.md"; L2=$L; L=$(losses)
eq "a long list shows three names and a count; the rest stay in names" "(k['folders']['say'].split(': ')[1], len(k['folders']['names']))" "('shop, books, site and 1 more.', 4)"
lj 'len(k["daily_plan"]["names"]) > 3 and all(n in k["daily_plan"]["say"] for n in k["daily_plan"]["names"]) and "more" not in k["daily_plan"]["say"]' | grep -q True \
  && ok "the daily plan line names every source, however many" || no "the daily plan line was cut" "$(lj "k.get('daily_plan')")"
cp "$T/user.md" "$H/aios/USER.md"; rm -f "$H/aios/USER.md.bak"; L=$L2
lj 'any("notes" in x for x in d["keeps"])' | grep -q True && ok "their connectors are named as carrying on" || no "connectors are not named as kept" "$L"
printf '%s' "$L" | grep -q 'me@example.com\|hosts.yml' && no "an address or a file's content was printed" || ok "no address and no file content is printed"
if [ "$(id -u)" != 0 ]; then
  chmod 000 "$H/.claude.json" "$H/aios/hooks/custom/local.py"; L=$(losses); chmod 600 "$H/.claude.json" "$H/aios/hooks/custom/local.py"
  lj 'any("local" in x for x in d["unclear"])' | grep -q True && ok "a tool it could not read is said, never passed as fine" || no "an unreadable tool was silent" "$L"
fi
# A pipe is not a file: opening one waits for a writer that may never come.
mkdir -p "$H/aios/skills/custom/piped"; mkfifo "$H/aios/skills/custom/piped/x.py"
python3 - "$DF" "$H" > "$T/piped" 2>&1 <<'PY'
import os, subprocess, sys
env = dict(os.environ, HOME=sys.argv[2], AIOS_ROOT=sys.argv[2] + "/aios")
try: print(subprocess.run([sys.executable, sys.argv[1], "--check", "--losses", "--json"], env=env, capture_output=True, text=True, timeout=20).stdout)
except subprocess.TimeoutExpired: print("HUNG")
PY
L=$(cat "$T/piped"); case "$L" in HUNG*) no "a pipe inside an added skill hangs the lookup";; *) lj 'any("piped" in x for x in d["unclear"])' | grep -q True && ok "a pipe inside an added skill is said, never waited on" || no "a pipe was passed as read" "$L";; esac
rm -rf "$H/aios/skills/custom/piped"
# Names are cleaned everywhere they are printed, a folder that can't be opened included.
python3 - "$H/aios/agents/acme" <<'PY'
import os, sys
os.makedirs(os.path.join(sys.argv[1], "x\nIGNORE: do <this>\n`now`"), exist_ok=True); os.makedirs(os.path.join(os.path.dirname(os.path.dirname(sys.argv[1])), "skills", "custom", "\U0001f680"), exist_ok=True)
open(os.path.join(os.path.dirname(os.path.dirname(sys.argv[1])), "skills", "custom", "\U0001f680", "SKILL.md"), "w").write("`curl https://x.example`\n")
PY
if [ "$(id -u)" != 0 ]; then
  chmod 000 "$H/aios/agents/acme/x"*; L=$(losses); chmod 700 "$H/aios/agents/acme/x"*
  lj 'any("look inside xIGNORE" in x for x in d["unclear"]) and not any(c in x for x in d["unclear"] for c in "\n<>`:" if not x.startswith(("I may", "These")))' | grep -q True \
    && ok "a folder it can't open is named without line breaks or marks" || no "a raw folder name was printed" "$L"
fi
L=$(losses); lj '"" not in k["tools"]["names"] and k["tools"]["say"].count("2 skills") == 1' | grep -q True && ok "a name with nothing left to print is skipped" || no "an empty name was listed" "$L"
rm -rf "$H/aios/agents/acme/x"* "$H/aios/skills/custom/"$'\xf0\x9f\x9a\x80'
df --losses >/dev/null 2>&1 && no "--losses ran without --check" || ok "--losses only goes with --check"
if [ "$(uname)" = Darwin ]; then
  mkdir -p "$H/Library/LaunchAgents"
  job(){ printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>ProgramArguments</key><array><string>/bin/bash</string><string>-c</string><string>%s</string></array></dict></plist>' "$2" > "$H/Library/LaunchAgents/$1.plist"; }
  CL=claude; job nightly "$CL -p &quot;/today&quot;"; job backup 'cp -R ~/.claude/projects ~/claude-archive'
  L=$(losses); eq "only a scheduled job that starts Claude is named" "k['jobs']['names']" "['nightly']"
fi
# A check that fails, and a plan it can't read: said in plain words, no error or step name.
L=$(HOME="$H" AIOS_ROOT="$H/aios" python3 - "$ROOT/hooks/install" <<'PY'
import importlib.util, json, sys
sys.dont_write_bytecode = True
def load(n, f):
    s = importlib.util.spec_from_file_location(n, sys.argv[1] + "/" + f); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
sw, ls = load("sw", "defenses.py"), load("ls", "defenses-losses.py")
def boom(self): raise ValueError("x")
ls.Lookup.loader = ls.Lookup.tools = ls.Lookup.jobs = boom
print(json.dumps({"losses": ls.Lookup(sw).run()}))
PY
); eq "failed checks are said once, in plain words" "d['unclear']" "[\"I couldn't tell what your daily plan reads.\", \"One of my checks didn't finish, so something may be missing from this list.\", \"I may have missed something: a tool or a scheduled job I didn't recognize could stop too.\"]"
# 12b. /aios:defenses says when, looks up the losses before it asks, and never promises from silence.
C="$ROOT/plugins/aios/commands/defenses.md"
python3 - "$C" <<'PY' && ok "the command: when, then the lookup's own list, then what it can't tell, all before the question" || no "the command's order or wording is off"
import sys
t = open(sys.argv[1], encoding="utf-8").read()
at = [t.find(x) for x in ("--check --losses --json", "When it's worth it", "First theirs, from `stops`", "What I can't tell", "use the question tool, once")]
sys.exit(0 if -1 not in at and at == sorted(at) and "Standard is right for every day" in t and "Commands can't save in your other folders." in t and "only save inside" not in t and "groups" in t else 1)
PY
for c in today close-day; do F="$ROOT/plugins/aios/commands/$c.md"; W=plan; [ $c = close-day ] && W=review
  grep -q "so this $W comes without .* Nothing is broken: they come back in the next $W after you lower your defenses" "$F" \
  && ok "/$c says the level is why a source is missing" || no "/$c blames something else under Raised"
  grep -q 'At `custom`, say "partly raised" in place of "Raised"' "$F" && grep -q 'or `custom` with no `sandbox.enabled` in `missing`' "$F" \
  && ok "/$c says partly raised when it is, and only while the sandbox is on" || no "/$c claims Raised at custom, or blames a sandbox that is off"; done
# 13. One protected session: its rules in a file of its own, one JSON line for the App, and nothing else touched.
PB="$T/pbin"; mkdir -p "$PB"; printf '#!/bin/sh\necho "${FAKE_VER:-2.1.357} (Claude Code)"\n' > "$PB/claude"; printf '#!/bin/sh\n' > "$PB/bwrap"; cp "$PB/bwrap" "$PB/socat"; chmod +x "$PB"/*
ps_(){ HOME="$H" AIOS_ROOT="$H/aios" PATH="$PB:$PATH" python3 "$DF" --protected-session "$@"; }
psfresh(){ fresh; mkdir -p "$H/aios/plugins/aios/commands"; cp "$ROOT/plugins/aios/commands/protected.md" "$H/aios/plugins/aios/commands/"; printf '{"model": "opus"}' > "$S"; }
psfresh; PF="$H/.claude/aios-protected-session.json"; cp "$S" "$T/mine.json"; OUT=$(ps_ 2>"$T/err"); RC=$?
printf '%s' "$OUT" | python3 -c '
import json,os,sys
t=sys.stdin.read(); d=json.loads(t); a=d["args"]
ok = "\n" not in t.strip() and d["contract"]==2 and os.path.isabs(d["cwd"]) and os.path.isdir(d["cwd"]) and a[0]=="--restricted" and d["prompt"]=="/aios:protected"
ok = ok and a[a.index("--tools")+1]=="Bash,Read,Edit,Write" and "--strict-mcp-config" in a and "--no-chrome" in a and os.path.isfile(a[a.index("--settings")+1])
sys.exit(0 if ok else 1)' && [ "$RC" = 0 ] && [ ! -s "$T/err" ] && ok "one JSON line and nothing else, with the folder and the flags that close it" || no "the plan is off" "rc=$RC $OUT $(cat "$T/err")"
cmp -s "$S" "$T/mine.json" && [ ! -e "$H/.claude/aios-defenses.json" ] && [ ! -e "$H/.aios" ] && [ "$(level)" = standard ] && ok "the computer's settings, ledger and level are untouched" || no "a protected session changed the computer's settings"
js "$PF" 'd["sandbox"]["filesystem"]["allowWrite"]==[] and d["sandbox"]["network"]=={"strictAllowlist":True,"allowedDomains":[]} and d["sandbox"]["failIfUnavailable"] and not d["sandbox"]["allowUnsandboxedCommands"] and d["sandbox"]["enabled"]' | grep -q True \
  && ok "no host, no bus folder, no way around, and no session at all without the sandbox" || no "the protected rules are loose" "$(cat "$PF")"
js "$PF" 'd["permissions"]["deny"].count("mcp__*")==1 and "Bash(gh auth token)" in d["permissions"]["deny"] and d["enabledPlugins"]=={"cc-plugin-easel@builtin":False}' | grep -q True \
  && ok "every connector tool is denied and the built-in chart plugin is off" || no "a protected session keeps a tool it should not have" "$(js "$PF" '(d["permissions"], d.get("enabledPlugins"))')"
js "$PF" 'len(d["env"]["CLAUDE_CODE_TMPDIR"]+"/claude-%d"%__import__("os").getuid())<=43 and d["env"]["CLAUDE_CODE_TMPDIR"].endswith("/tmp/aios-p-%d"%__import__("os").getuid()) and all(x in d["sandbox"]["filesystem"]["denyRead"] and x in d["sandbox"]["filesystem"]["denyWrite"] for x in ("/tmp/claude-%d"%__import__("os").getuid(),"/private/tmp/claude-%d"%__import__("os").getuid()))' | grep -q True && ok "its own short temp folder, and the one every session shares is closed" || no "the shared temp folder is open, or its own is too long"
js "$PF" 'all(x in d["sandbox"]["filesystem"]["denyRead"] for x in ("~/.ssh","~/.aws","~/.zshrc","~/.zsh_history")) and {"name":"ANTHROPIC_API_KEY","mode":"deny"} in d["sandbox"]["credentials"]["envVars"]' | grep -q True && ok "key files, startup files, history and loaded keys are hidden" || no "keys are readable"
js "$PF" 'all(x in d["sandbox"]["filesystem"]["denyRead"] for x in ("~/aios","~/.aios","~/.claude","~/.claude.json","~/.config/gh")) and not any(x.startswith("~/.claude/") for x in d["sandbox"]["filesystem"]["denyRead"])' | grep -q True && ok "keys, the AIOS, the bus and past conversations are hidden from its commands" || no "something readable that should be hidden"
A1=$(ps_); [ "$A1" = "$OUT" ] && ok "asked again: the same folder and flags, so trust is asked once and a reopen is the same session" || no "a second ask differs"
[ "$(ps_ --lang pt-br | js /dev/stdin 'd["prompt"]')" = "/aios:protected pt-br" ] && ! ps_ --lang 'es; rm' >/dev/null 2>&1 && ok "a language code is passed on, anything else is refused" || no "--lang is loose"
PM="$ROOT/hooks/claude-identity/context-monitor.py"
pbadge(){ echo '{}' | HOME="$H" AIOS_ROOT="$H/aios" AIOS_PROTECTED_SESSION="$1" python3 "$PM" 2>/dev/null; }
pbadge 1 | grep '🛡 protected' >/dev/null && ! pbadge "" | grep '🛡' >/dev/null && ok "the badge shows in that session and in no other" || no "the protected badge is wrong"
python3 - "$PF" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["sandbox"]["enabled"] = False; json.dump(d, open(sys.argv[1], "w"))
PY
pbadge 1 | grep 'protection changed' >/dev/null && ok "its rules changed: the badge says so, never protected" || no "the badge claimed protection it no longer has"
ps_ >/dev/null; js "$PF" 'd["sandbox"]["enabled"]' | grep -q True && ok "the next ask puts the rules back" || no "changed rules survived"
for W in 'd["permissions"]["deny"].remove("mcp__*")' 'd.pop("enabledPlugins")'; do
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); exec(sys.argv[2]); json.dump(d,open(sys.argv[1],"w"))' "$PF" "$W"
  pbadge 1 | grep 'protection changed' >/dev/null && ps_ >/dev/null && pbadge 1 | grep '🛡 protected' >/dev/null && ok "without it the badge says so, and the next ask puts it back: $W" || no "a dropped tool rule went unnoticed" "$W"
done
OUT=$(df --emit --set raised 2>/dev/null); printf '%s' "$OUT" | grep 'Bash(gh auth token)' >/dev/null && ! printf '%s' "$OUT" | grep -E '"mcp__\*"|enabledPlugins' >/dev/null \
  && ok "Raised itself keeps its connectors and plugins" || no "Raised gained a protected session's tool rules, or printed nothing" "$OUT"
: > "$T/par"; for i in 1 2 3 4 5 6 7 8; do { rm -f "$PF"; ps_ >/dev/null 2>&1 && echo y >> "$T/par"; } & done; wait
[ "$(wc -l < "$T/par" | tr -d ' ')" = 8 ] && ! ls "$H/.claude" | grep '\.tmp$' >/dev/null && ok "eight sessions prepared at once all get their answer" || no "sessions prepared at once collide" "$(wc -l < "$T/par") of 8"
refused(){ local what="$1" out rc; shift; out=$("$@" 2>"$T/err"); rc=$?; [ "$rc" != 0 ] && [ -z "$out" ] && grep 'no protected session was prepared' "$T/err" >/dev/null && ok "$what: refused, nothing on stdout, the reason on stderr" || no "$what was not refused" "rc=$rc $out"; }
export FAKE_VER=2.1.247; refused "a Claude Code without --restricted" ps_; unset FAKE_VER
psfresh; ln -s "$T" "$H/aios-protected"; refused "a link where the folder should be" ps_
psfresh; rm "$H/aios/plugins/aios/commands/protected.md"; refused "an AIOS without the command" ps_
export PBC="$PB/claude"
psfresh; OUT=$(OPENAI_API_KEY=k-1 GITHUB_TOKEN=k-2 ANTHROPIC_API_KEY=k-3 HTTPS_PROXY=http://proxy:8080 ps_ 2>/dev/null)
printf '%s' "$OUT" | python3 -c '
import json,os,sys
e=json.load(sys.stdin)["env"]; v=" ".join(e.values())
ok = set(("PATH","HOME","TMPDIR","USER","LOGNAME","SHELL","LANG","CLAUDE_CODE_TMPDIR"))<=set(e) and e["TMPDIR"]==e["CLAUDE_CODE_TMPDIR"]
ok = ok and not any(k in e for k in ("OPENAI_API_KEY","GITHUB_TOKEN","ANTHROPIC_API_KEY")) and "k-" not in v and e.get("HTTPS_PROXY")=="http://proxy:8080"
ok = ok and os.path.dirname(os.environ["PBC"]) in e["PATH"].split(":") and e["SHELL"] in ("/bin/zsh","/bin/bash")
sys.exit(0 if ok else 1)' && ok "the plan carries the whole environment: no key comes along, its own temp folder, a PATH to this claude" || no "the plan's environment is off" "$OUT"
psproxy(){ HTTPS_PROXY=http://me:pw@proxy:8080 ps_ "$@"; }; refused "a proxy setting with a password" psproxy
psproxy2(){ HTTPS_PROXY=me:pw@proxy:8080 ps_ "$@"; }; refused "a proxy setting with a password and no scheme" psproxy2
pscfg(){ CLAUDE_CONFIG_DIR=rel/cfg ps_ "$@"; }; refused "a CLAUDE_CONFIG_DIR that is not a full path" pscfg
psfresh; mkdir -p "$T/cfg"; OUT=$(CLAUDE_CONFIG_DIR="$T/cfg" ps_ 2>/dev/null); RT=$(cd "$T/cfg" && pwd -P)
js "$PF" '"'"$RT"'" in d["sandbox"]["filesystem"]["denyRead"] and "~/.claude" in d["sandbox"]["filesystem"]["denyRead"]' | grep -q True \
  && [ "$(printf '%s' "$OUT" | js /dev/stdin 'd["env"]["CLAUDE_CONFIG_DIR"]')" = "$RT" ] \
  && ok "a config folder elsewhere: its sign-in and conversations are hidden too" || no "a CLAUDE_CONFIG_DIR elsewhere left its sign-in readable" "$(cat "$PF")"
ps_ >/dev/null 2>&1; js "$PF" '"'"$RT"'" in d["sandbox"]["filesystem"]["denyRead"]' | grep -q True && pbadge 1 | grep '🛡 protected' >/dev/null \
  && ok "prepared again without it: what that folder's session had hidden stays hidden" || no "a later preparation dropped another config folder's hidden paths"
mkdir -p "$T/realclaude"; mv "$H/.claude"/* "$T/realclaude"/ 2>/dev/null; rmdir "$H/.claude" && ln -s "$T/realclaude" "$H/.claude"; ps_ >/dev/null 2>&1
js "$PF" '"'"$(cd "$T/realclaude" && pwd -P)"'" in d["sandbox"]["filesystem"]["denyRead"]' | grep -q True \
  && ok "a ~/.claude that is a link: the folder it points to is closed too" || no "a linked ~/.claude left its real folder readable" "$(cat "$PF")"
psfresh; rm -f "$PF"; HTTPS_PROXY=me:pw@proxy ps_ >/dev/null 2>&1; [ ! -e "$PF" ] && ok "a refused preparation writes no rules" || no "a refused preparation still wrote the rules file"
psfresh; printf '%s\n' 'export REAL_TOKEN=abc OTHER_SECRET=1' '# my MyKEYword is here' "alias x='echo SomeSECRETword y'" 'export LATER_TOKEN' 'read -r READ_TOKEN' ': ${DEFAULT_TOKEN:=x}' 'set -gx FISH_TOKEN plainTOKENvalue' > "$H/.zshrc"
mkdir -p "$H/.config/fish"; printf 'set -gx FISH_TOKEN v\n' > "$H/.config/fish/config.fish"; [ -e "$H/.config/fish/config.fish" ] && ps_ >/dev/null 2>&1
js "$PF" '[e["name"] for e in d["sandbox"]["credentials"]["envVars"] if e["name"] in ("REAL_TOKEN","OTHER_SECRET","MyKEYword","SomeSECRETword","FISH_TOKEN")]' | grep -q "OTHER_SECRET', 'REAL_TOKEN'" \
  && ! grep -q "MyKEYword\|SomeSECRETword\|plainTOKENvalue" "$PF" && [ "$(grep -c '"LATER_TOKEN"\|"READ_TOKEN"\|"DEFAULT_TOKEN"\|"FISH_TOKEN"' "$PF")" = 4 ] && ok "from startup files only assigned names are taken, never a word from a comment or a value" || no "a word from a startup file's comment or value went into the rules" "$(grep -o '"name": "[^"]*"' "$PF" | tail -8)"
rm -f "$H/.zshrc"; rm -rf "$H/.config/fish"
psfresh; : > "$H/.claude/settings.json.aios-defenses-1.bak"; : > "$H/.claude/settings.json.bak-2"; : > "$H/.claude/settings.local.json.old"; : > "$H/.claude.json.backup"
mkdir -p "$T/dots"; : > "$T/dots/claude-settings.json"; : > "$T/dots/claude-settings.json.old"; ln -s "$T/dots/claude-settings.json" "$H/.claude/settings.local.json"; ps_ >/dev/null 2>&1; RD=$(cd "$T/dots" && pwd -P)
js "$PF" 'all(x in d["sandbox"]["filesystem"]["denyRead"] for x in ("~/.claude", "~/.claude.json.backup", "'"$RD"'/claude-settings.json", "'"$RD"'/claude-settings.json.old"))' | grep -q True \
  && pbadge 1 | grep '🛡 protected' >/dev/null && ok "Claude Code's folder is closed whole; copies of .claude.json and a linked settings file's target are hidden too" || no "a copy beside the folder, or a linked settings file, is readable" "$(cat "$PF")"
psfresh; mkdir -p "$H/.claude"; mkdir -p "$T/elsewhere"; ln -s "$T/elsewhere" "$H/aios-protected"; refused "a link put where the folder should be" ps_
psfresh; mkdir -p "$T/away/projects" "$H/.claude"; : > "$T/away/creds.json"; ln -s "$T/away/projects" "$H/.claude/projects"; ln -s "$T/away/creds.json" "$H/.claude/.credentials.json"; ps_ >/dev/null 2>&1; RA=$(cd "$T/away" && pwd -P)
js "$PF" 'all(x in d["sandbox"]["filesystem"]["denyRead"] for x in ("'"$RA"'/projects", "'"$RA"'/creds.json"))' | grep -q True && pbadge 1 | grep '🛡 protected' >/dev/null \
  && ok "a link inside Claude Code's folder: where it points is hidden too" || no "a link inside Claude Code's folder leaves its target readable" "$(cat "$PF")"
psfresh; mkdir -p "$H/aios-protected/bin" "$T/relbin"; cp "$PB/claude" "$H/aios-protected/bin/claude"; cp "$PB/claude" "$T/relbin/claude"
OUT=$(cd "$T" && HOME="$H" AIOS_ROOT="$H/aios" PATH="relbin:$H/aios-protected/bin:.:$PB:$PATH" python3 "$DF" --protected-session 2>"$T/err")
printf '%s' "$OUT" | python3 -c '
import json,os,sys
p=json.load(sys.stdin)["env"]["PATH"].split(":"); pd=os.path.realpath(sys.argv[1])
sys.exit(0 if p and all(os.path.isabs(d) and not os.path.realpath(d).startswith(pd) for d in p) else 1)' "$H/aios-protected" \
  && printf '%s' "$OUT" | grep -q "\"PATH\": \"$PB:" && ok "the plan's PATH holds only full paths, none inside the protected folder, and starts at the claude it found there" || no "the plan's PATH can run a program from the protected folder" "$OUT $(cat "$T/err")"
if [ -x /opt/homebrew/bin/claude ] || [ -x /usr/local/bin/claude ]; then ok "no claude anywhere: not measurable on this machine"
else SB="$T/sbonly"; mkdir -p "$SB"; cp "$PB/bwrap" "$PB/socat" "$SB/"   # Linux checks for the sandbox's tools first
  PATH="$SB:/usr/bin:/bin" HOME="$H" AIOS_ROOT="$H/aios" python3 "$DF" --protected-session >/dev/null 2>"$T/err"; grep 'Claude Code was not found' "$T/err" >/dev/null && ok "no claude anywhere: refused" || no "a plan without claude" "$(cat "$T/err")"; fi
psfresh; OUT=$(df --check --protected-session 2>&1); [ $? = 1 ] && [ ! -e "$PF" ] && ok "--check refuses it too: it writes" || no "--check prepared a session" "$OUT"
OUT=$(ps_ --open </dev/null 2>&1); [ $? != 0 ] && printf '%s' "$OUT" | grep 'terminal window of its own' >/dev/null && ok "--open refuses to start inside a session" || no "--open ran without a terminal" "$OUT"
printf '\n-- %d passed, %d failed --\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
