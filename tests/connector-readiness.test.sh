#!/usr/bin/env bash
# hooks/install/connector-readiness.py (#312): commands declare the connectors they use in their
# frontmatter (`connectors:` -> required / optional), and the check says which commands can't run
# yet or run without something, given the connectors that are actually connected. "Connected" is
# what `claude mcp list` reports, never registration alone; a claude.ai-hosted connector never
# counts for a bundled one; when the live check cannot run it falls back to registrations and says
# a registered server can still fail. Read-only.
# Everything runs against a fixture framework in a temp folder, with a fake `claude` on PATH and
# HOME pointed into the fixture. Usage: bash tests/connector-readiness.test.sh. Written for bash 3.2.
set -u
cd "$(dirname "$0")/.." || exit 1
REPO="$(pwd)"
H="$REPO/hooks/install/connector-readiness.py"

PYBIN=""
for _cand in python3 python "py -3"; do
  if $_cand -c 'import sys' >/dev/null 2>&1; then PYBIN="$_cand"; break; fi
done
[ -n "$PYBIN" ] || { echo "SKIP: no working Python found (tried python3, python, py -3)" >&2; exit 0; }

PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; return 0; }
has(){ printf '%s' "$1" | grep -F -- "$2" >/dev/null; }

T=$(mktemp -d "${TMPDIR:-/tmp}/conn-ready.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
# A helper that writes refuses any path outside the temp folder.
put(){ case "$1" in "$T"/*) mkdir -p "$(dirname "$1")" && cat > "$1" ;; *) echo "refusing to write outside $T: $1" >&2; exit 1 ;; esac; }

echo "connector-readiness"
[ -f "$H" ] || { no "hooks/install/connector-readiness.py exists"; echo "connector-readiness: $PASS passed, $FAIL failed"; exit 1; }

# ── fixture framework ────────────────────────────────────────────────────────
F="$T/fw"
put "$F/plugins/aios/.claude-plugin/plugin.json" <<'J'
{"name": "aios"}
J
put "$F/mcps/alpha-mcp/connector.json" <<'J'
{"id": "alpha", "service": "Alpha Service"}
J
put "$F/mcps/beta-mcp/connector.json" <<'J'
{"id": "beta", "service": "Beta Service"}
J
put "$F/plugins/aios/commands/needs.md" <<'M'
---
description: needs alpha
allowed-tools: Read
connectors:
  required:
    alpha: the alpha thing
---
body
M
put "$F/plugins/aios/commands/likes.md" <<'M'
---
description: likes both
connectors:
  optional:
    alpha: alpha extras
    beta: beta extras
tags:
  - command
---
body
M
put "$F/plugins/aios/commands/plain.md" <<'M'
---
description: uses no connector
---
M
put "$F/plugins/aios/commands/typo.md" <<'M'
---
connectors:
  optional:
    gamma: a connector that does not exist
---
M
put "$F/plugins/aios/commands/_index.md" <<'M'
---
connectors:
  required:
    alpha: an index is not a command
---
M
put "$F/plugins/custom/mine/commands/own.md" <<'M'
---
connectors:
  optional:
    beta: my own use of beta
---
M
put "$F/home/.claude.json" <<'J'
{}
J
mkdir -p "$T/bin"

run(){ env -u CLAUDE_CONFIG_DIR HOME="$F/home" PATH="$T/bin:$PATH" $PYBIN "$H" --root "$F" --claude-json "$F/home/.claude.json" "$@" 2>&1; }

echo "── 1. from a claude mcp list: only Connected counts, a hosted one never ──"
put "$T/list1.txt" <<'L'
Checking MCP server health…

alpha: npx -y alpha-server - ✔ Connected
beta: npx -y beta-server - ✗ Failed to connect
claude.ai Beta: https://beta.example/mcp - ✔ Connected
L
out=$(run --from-list "$T/list1.txt"); rc=$?
[ "$rc" = 0 ] && ok "exits 0" || no "exit code $rc" "$out"
has "$out" "Can't run yet:" && no "alpha is connected, yet something can't run" "$out" || ok "a connected required connector: nothing can't run"
has "$out" "/aios:likes: beta extras (Beta Service: failed to connect)" \
  && ok "registered but failing counts as not connected, with its status" || no "the failing connector is not reported" "$out"
has "$out" "/aios:likes: alpha extras" && no "a connected optional connector was listed" "$out" || ok "a connected optional connector is not listed"
has "$out" "/mine:own: my own use of beta" && ok "an operator plugin's command is read, under its plugin name" || no "plugins/custom command missing" "$out"
has "$out" "/aios:typo names a connector that does not exist here: gamma" && ok "an unknown connector id is named" || no "unknown id not reported" "$out"
has "$out" "plain" && no "a command that declares nothing was listed" "$out" || ok "a command that declares nothing is not listed"
has "$out" "an index is not a command" && no "_index.md was read as a command" "$out" || ok "_index.md is not a command"
has "$out" "Everything else is ready." && ok "ends with: everything else is ready" || no "no closing line" "$out"

echo "── 2. a missing required connector: can't run yet ──"
printf 'beta: x - \342\234\224 Connected\n' | put "$T/list2.txt"
out=$(run --from-list "$T/list2.txt")
has "$out" "Can't run yet:" && has "$out" "/aios:needs needs Alpha Service for the alpha thing (not connected)" \
  && ok "required and absent: can't run, with what it is for" || no "required connector not reported as blocking" "$out"
has "$out" "/aios:likes: alpha extras (Alpha Service: not connected)" && ok "optional and absent: runs, but without" || no "optional absence missing" "$out"

echo "── 3. everything connected ──"
printf 'alpha: x - \342\234\223 Connected\nbeta: y - \342\234\224 Connected\n' | put "$T/list3.txt"
out=$(run --from-list "$T/list3.txt")
has "$out" "Every command can fully run with the connectors you have." && ok "all connected: says so (either check mark)" || no "all connected, still listed something" "$out"

echo "── 4. live: runs claude mcp list from the framework root ──"
put "$T/bin/claude" <<SH
#!/bin/sh
printf '%s|%s\n' "\$(pwd -P)" "\$*" >> "$T/claude.log"
printf 'alpha: a - \342\234\224 Connected\nbeta: b - ! Needs authentication\n'
SH
chmod +x "$T/bin/claude"
out=$(run)
want="$(cd "$F" && pwd -P)|mcp list"
[ "$(cat "$T/claude.log" 2>/dev/null)" = "$want" ] && ok "calls \`claude mcp list\` once, in the framework root" \
  || no "live check did not run claude mcp list from the root" "log: $(cat "$T/claude.log" 2>/dev/null)"
has "$out" "tested with \`claude mcp list\`" && ok "says the check was live" || no "no live header" "$out"
has "$out" "(Beta Service: needs authentication)" && ok "needs authentication is not connected" || no "auth-needed server counted as connected" "$out"

echo "── 5. live check fails: falls back to registrations and says so ──"
put "$T/bin/claude" <<'SH'
#!/bin/sh
echo "boom" >&2
exit 3
SH
chmod +x "$T/bin/claude"
other="$T/elsewhere"
printf '{"mcpServers":{"alpha":{}},"projects":{"%s":{"mcpServers":{"beta":{}}}}}' "$other" | put "$F/home/.claude.json"
cp "$F/home/.claude.json" "$T/before.json"
out=$(run)
has "$out" "Could not test connectors live (\`claude mcp list\` exited 3)" && ok "names why it could not test live" || no "fallback reason missing" "$out"
has "$out" "A registered connector can still fail to start" && ok "warns that registered is not connected" || no "no registered-can-fail warning" "$out"
has "$out" "Alpha Service: registered, not tested" && ok "user-scope registration counts as registered" || no "user scope not read" "$out"
has "$out" "/aios:likes: beta extras (Beta Service: not connected)" && ok "another folder's local registration does not count" || no "registration under another folder was counted" "$out"
cmp -s "$F/home/.claude.json" "$T/before.json" && ok "never writes ~/.claude.json" || no "~/.claude.json changed"
printf '{"projects":{"%s":{"mcpServers":{"alpha":{},"beta":{}}}}}' "$F" | put "$F/home/.claude.json"
out=$(run --registered-only)
has "$out" "This reads what is registered" && has "$out" "Every command can fully run" \
  && ok "--registered-only: this folder's local registrations count" || no "local scope for the root not read" "$out"

echo "── 6. a block it cannot read is named, not dropped ──"
put "$F/plugins/aios/commands/bad.md" <<'M'
---
connectors: [alpha]
---
M
out=$(run --from-list "$T/list3.txt"); rc=$?
[ "$rc" = 0 ] && has "$out" "plugins/aios/commands/bad.md: could not read its connectors" \
  && ok "malformed connectors: block is reported, exit 0" || no "malformed block not reported (rc=$rc)" "$out"
rm -f "$F/plugins/aios/commands/bad.md"
out=$(run --from-list "$T/list2.txt" --json)
printf '%s' "$out" | $PYBIN -c 'import json,sys; d=json.load(sys.stdin); r={x["command"]:x for x in d["commands"]}; assert d["probe"]=="list"; assert [m["id"] for m in r["/aios:needs"]["missing"]["required"]]==["alpha"]; assert d["unknown"]==[{"command":"/aios:typo","id":"gamma"}]' \
  && ok "--json carries the same result" || no "--json shape wrong" "$out"
out=$(run --root "$T/nope" 2>&1); rc=$?
[ "$rc" = 2 ] && ok "not a framework root: exit 2" || no "bad root exit $rc" "$out"

echo "── 7. the shipped commands ──"
printf '' | put "$T/empty.txt"
out=$(env -u CLAUDE_CONFIG_DIR HOME="$F/home" $PYBIN "$H" --root "$REPO" --from-list "$T/empty.txt" --json 2>&1)
printf '%s' "$out" | $PYBIN -c '
import json, sys
d = json.load(sys.stdin)
assert d["errors"] == [], d["errors"]
assert d["unknown"] == [], d["unknown"]
r = {x["command"]: x["declares"] for x in d["commands"]}
for c in ("/aios:today", "/aios:close-day"):
    assert set(r[c].get("optional", {})) == {"google-workspace", "slack"}, (c, r.get(c))
assert "google-workspace" in r["/aios:7plan"].get("optional", {})
' && ok "every declared id is a real connector; /today and /close-day declare Google Workspace and Slack" \
  || no "shipped declarations are wrong" "$out"

echo "── 8. setup runs it ──"
for f in mcps-setup cold-start-interview; do
  C="$REPO/plugins/aios/commands/$f.md"
  awk '/^```bash/{b=1;next} /^```/{b=0} b' "$C" | grep -F 'uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/install/connector-readiness.py' >/dev/null \
    && ok "$f runs the check (through uv, with --cache-dir)" || no "$f does not run the check"
  awk 'NR==1&&/^---/{f=1;next} f&&/^---/{exit} f' "$C" | grep -F 'Bash(uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/install/connector-readiness.py)' >/dev/null \
    && ok "$f allows it in allowed-tools" || no "$f allowed-tools does not permit the check"
done

echo "connector-readiness: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
