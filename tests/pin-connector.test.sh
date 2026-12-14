#!/usr/bin/env bash
# hooks/install/pin-connector.py (#357): a connector registration that floats (@latest, or no version)
# is moved to the version connector.json pins, keeping its scope, every other argument and its
# environment; one already pinned, or pinned by the operator to another version, is left alone.
#
# A stand-in `claude` on PATH edits a throwaway ~/.claude.json and .mcp.json the way `claude mcp`
# does, so nothing here touches a real registration. Canonical-only (Tier 0). bash 3.2.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
H="$ROOT/hooks/install/pin-connector.py"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; FAIL=$((FAIL+1)); }
T=$(mktemp -d "${TMPDIR:-/tmp}/pinc.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; unset CLAUDE_CONFIG_DIR; mkdir -p "$HOME/aios" "$T/bin" "$T/proj"
# Claude Code keys a local registration by the PHYSICAL working directory (macOS: /var is /private/var).
PROJ=$(cd -P "$T/proj" && pwd)
PIN=$(python3 -c 'import json,sys; print([a for a in json.load(open(sys.argv[1]))["register"]["args"] if "@" in a[1:]][0])' "$ROOT/mcps/obsidian-mcp/connector.json")
case "$PIN" in @bitbonsai/mcpvault@0.19.0) ok "connector.json pins $PIN" ;; *) no "connector.json pin is '$PIN'" ;; esac
PKG=@bitbonsai/mcpvault
OLD=@mauricio.wolff/mcp-obsidian   # connector.json `replaces`: the package before the rename, last pinned at 0.8.2

# The stand-in claude: `mcp remove NAME -s SCOPE` and `mcp add -s SCOPE NAME [-e K=V].. -- CMD ARGS..`.
cat > "$T/bin/claude" <<'PY'
#!/usr/bin/env python3
import json, os, sys
log = os.path.join(os.environ["HOME"], "claude-calls.log")
open(log, "a").write(" ".join(sys.argv[1:]) + "\n")
a = sys.argv[1:]
if os.environ.get("FAKE_FAIL_ADD") and a[:2] == ["mcp", "add"] and not os.path.exists(os.environ["FAKE_FAIL_ADD"]):
    open(os.environ["FAKE_FAIL_ADD"], "w").write("1"); sys.stderr.write(os.environ.get("FAKE_STDERR", "")); sys.exit(1)
cj = os.path.join(os.environ["HOME"], ".claude.json"); d = json.load(open(cj)) if os.path.exists(cj) else {}
def box(scope):
    if scope == "user": return d.setdefault("mcpServers", {}), None
    if scope == "local": return d.setdefault("projects", {}).setdefault(os.getcwd(), {}).setdefault("mcpServers", {}), None
    p = os.path.join(os.getcwd(), ".mcp.json"); m = json.load(open(p)) if os.path.exists(p) else {}
    return m.setdefault("mcpServers", {}), (p, m)
if a[:2] == ["mcp", "remove"]:
    name, scope = a[2], a[a.index("-s") + 1]
    b, f = box(scope)
    if name not in b: sys.stderr.write("No MCP server found with name: %s\n" % name); sys.exit(1)
    b.pop(name)
elif a[:2] == ["mcp", "add"]:
    i = a.index("--"); head, tail = a[2:i], a[i + 1:]
    scope = head[head.index("-s") + 1]; env = {}
    rest = [x for k, x in enumerate(head) if x != "-s" and (k == 0 or head[k - 1] != "-s")]
    name = [x for k, x in enumerate(rest) if x != "-e" and (k == 0 or rest[k - 1] != "-e")][0]
    for k, x in enumerate(rest):
        if k and rest[k - 1] == "-e": kk, vv = x.split("=", 1); env[kk] = vv
    if os.environ.get("FAKE_ADD_VERSION"):   # a stand-in for an add that lands something else
        import re as _re
        tail = [_re.sub(r"@[^@/]+$", "@" + os.environ["FAKE_ADD_VERSION"], x) if ("mcpvault@" in x or "mcp-obsidian@" in x) else x for x in tail]
    b, f = box(scope); b[name] = {"type": "stdio", "command": tail[0], "args": tail[1:], "env": env}
else:
    sys.exit(2)
if f: json.dump(f[1], open(f[0], "w"))
json.dump(d, open(cj, "w"))
PY
chmod +x "$T/bin/claude"; export PATH="$T/bin:$PATH"
run(){ python3 "$H" obsidian --vault "$HOME/aios" "$@"; }
reg(){ python3 - "$@" <<'PY'
import json,os,sys
cj=os.path.join(os.environ["HOME"],".claude.json"); d=json.load(open(cj))
scope,proj=sys.argv[1],sys.argv[2] if len(sys.argv)>2 else None
e=d["mcpServers"]["obsidian"] if scope=="user" else d["projects"][proj]["mcpServers"]["obsidian"]
print(json.dumps([e["command"]]+e["args"]+sorted("%s=%s"%kv for kv in e.get("env",{}).items())))
PY
}
fixture(){ # $1 = user args (JSON list), $2 = local args for $T/proj (JSON list or "")
  python3 - "$1" "$2" "$PROJ" <<'PY'
import json,os,sys
d={"mcpServers":{"obsidian":{"type":"stdio","command":"npx","args":json.loads(sys.argv[1]),"env":{"OBS_KEY":"s3cret"}}},"other":1}
if sys.argv[2]: d["projects"]={sys.argv[3]:{"mcpServers":{"obsidian":{"type":"stdio","command":"npx","args":json.loads(sys.argv[2]),"env":{}}}}}
json.dump(d,open(os.path.join(os.environ["HOME"],".claude.json"),"w"))
PY
  rm -f "$HOME/claude-calls.log"; }

echo "── 1. @latest in user scope: pinned, path, env and scope kept ──"
fixture '["-y","'$PKG'@latest","/Users/x/my vault"]' '["'$PKG'","/Users/x/aios/vault"]'
cp "$HOME/.claude.json" "$T/before"; out=$(run)
cmp -s "$T/before" "$HOME/.claude.json" && [ ! -e "$HOME/claude-calls.log" ] && ok "a check changes nothing and calls nothing" || no "the check changed something"
case "$out" in *"pin   user  was: latest"*"pin   local ($PROJ)  was: no version"*) ok "the check lists both floating registrations" ;; *) no "check output: $out" ;; esac
out=$(run --apply); rc=$?
[ "$rc" = 0 ] && ok "--apply exits 0" || no "--apply rc=$rc: $out"
[ "$(reg user)" = '["npx", "-y", "'$PKG'@0.19.0", "/Users/x/my vault", "OBS_KEY=s3cret"]' ] && ok "user: pinned, '-y', the path with a space and the env value kept" || no "user after: $(reg user)"
[ "$(reg local "$PROJ")" = '["npx", "'$PKG'@0.19.0", "/Users/x/aios/vault"]' ] && ok "local scope: pinned in the same project, no '-y' added" || no "local after: $(reg local "$PROJ")"
case "$out" in *"Obsidian connector pinned to 0.19.0 (was: latest)"*) ok "it says what it did in one line" ;; *) no "no report line: $out" ;; esac
python3 -c 'import json,os; assert json.load(open(os.path.join(os.environ["HOME"],".claude.json")))["other"]==1' && ok "the rest of ~/.claude.json is kept" || no "other keys lost"
case "$(run)" in *"= keep user"*"= keep local"*) ok "run again: both kept, nothing to do" ;; *) no "not idempotent: $(run)" ;; esac
out=$(run --apply); [ "$(grep -c . "$HOME/claude-calls.log")" = 4 ] && ok "a second --apply calls claude for nothing" || no "a second --apply re-registered again"

echo "── 2. pinned by the operator to another version: left alone, reported ──"
fixture '["-y","'$PKG'@0.7.0","/v"]' ''
out=$(run --apply)
case "$out" in *"! own  user  kept your own install of $PKG (0.7.0); the framework pins 0.19.0"*) ok "a version the operator chose is reported in one line" ;; *) no "own version: $out" ;; esac
[ ! -e "$HOME/claude-calls.log" ] && [ "$(reg user)" = '["npx", "-y", "'$PKG'@0.7.0", "/v", "OBS_KEY=s3cret"]' ] && ok "and left exactly as it was" || no "an own version was changed"
out=$(run --apply --from 0.7.0)
[ "$(reg user)" = '["npx", "-y", "'$PKG'@0.19.0", "/v", "OBS_KEY=s3cret"]' ] && ok "--from 0.7.0 (a pin bump) moves that version too" || no "--from: $(reg user)"

echo "── 2b. a Windows registration wrapped in cmd /c: pinned like the plain form, the wrapper kept ──"
python3 - "$PKG" <<'PY'
import json,os,sys
d={"mcpServers":{"obsidian":{"type":"stdio","command":"cmd","args":["/c","npx","-y",sys.argv[1]+"@latest","C:\\Users\\x\\aios\\vault"],"env":{}}}}
json.dump(d,open(os.path.join(os.environ["HOME"],".claude.json"),"w"))
PY
rm -f "$HOME/claude-calls.log"
case "$(run)" in *"pin   user  was: latest"*) ok "cmd /c npx …@latest: read as floating (not 'not the package')" ;; *) no "cmd /c form: $(run)" ;; esac
out=$(run --apply); rc=$?
[ "$rc" = 0 ] && [ "$(reg user)" = '["cmd", "/c", "npx", "-y", "'$PKG'@0.19.0", "C:\\Users\\x\\aios\\vault"]' ] && ok "pinned, with cmd /c and every other argument kept" || no "cmd /c after: rc=$rc $(reg user) $out"
case "$(run)" in *"= keep user"*) ok "and then kept" ;; *) no "cmd /c not kept after pinning: $(run)" ;; esac
python3 - <<'PY'
import json,os
d={"mcpServers":{"obsidian":{"type":"stdio","command":"node","args":["/opt/obsidian-mcp/index.js","/v"],"env":{}}}}
json.dump(d,open(os.path.join(os.environ["HOME"],".claude.json"),"w"))
PY
case "$(run)" in *"! other user  not recognised as $PKG: left as it is"*) ok "a launcher it does not know: 'not recognised', never 'not the package'" ;; *) no "unknown launcher: $(run)" ;; esac

echo "── 3. something else under the name, and no registration at all ──"
fixture '["-y","some-other-obsidian@1.0.0","/v"]' ''
case "$(run --apply)" in *"! other user  not recognised as"*) ok "another package under the name: left alone" ;; *) no "other package not reported" ;; esac
[ ! -e "$HOME/claude-calls.log" ] && ok "and nothing was called" || no "another package was re-registered"
rm -f "$HOME/.claude.json"; [ "$(run)" = none ] && ok "no registration: 'none', nothing to do" || no "none case: $(run)"

echo "── 4. the add fails: the original goes back ──"
fixture '["-y","'$PKG'@latest","/v"]' ''
out=$(FAKE_FAIL_ADD="$T/failed-once" run --apply); rc=$?
[ "$rc" = 1 ] && [ "$(reg user)" = '["npx", "-y", "'$PKG'@latest", "/v", "OBS_KEY=s3cret"]' ] && ok "add failed: exit 1, the original registration restored" || no "after a failed add: rc=$rc $(reg user 2>&1)"
case "$out" in *"the original was added back"*) ok "and it says so" ;; *) no "no restore message: $out" ;; esac
case "$out" in *s3cret*) no "an environment value was printed" ;; *) ok "no environment value is ever printed" ;; esac
# Token-shaped stand-ins are assembled at run time, so this file itself never carries one (secret-scan.sh).
TOK="gh""p_abcdefghijklmnopqrstuvwxyz0123456789"; SK="sk-""ant-api03-AAAA"
# claude's own error text is printed too: anything secret-shaped in it is redacted, and it is bounded.
fixture '["-y","'$PKG'@latest","/v"]' ''
pad=$(python3 -c 'print("x" * 400)')
out=$(FAKE_FAIL_ADD="$T/failed-twice" FAKE_STDERR="$(printf '\033[2J')Error: OBS_KEY=envsecret1 Authorization: Bearer $TOK password: hunter2pass url https://me:urlsecret9@example.com/x $SK $pad" run --apply)
leak=""; for s in envsecret1 ghp_abcdef hunter2pass urlsecret9 sk-ant-api03; do case "$out" in *"$s"*) leak="$leak $s" ;; esac; done
[ -z "$leak" ] && ok "a failed add's error text: tokens, passwords, URL credentials and env values redacted" || no "error text leaked:$leak — $out"
n=$(printf '%s\n' "$out" | python3 -c 'import sys,re; m=re.search(r"add failed \((.*)\); the original", sys.stdin.read()); print(len(m.group(1)) if m else -1)')
[ "$n" -ge 0 ] && [ "$n" -le 200 ] && ok "and it is at most 200 characters ($n)" || no "error text not bounded: $n"
esc=$(printf '\033'); case "$out" in *"$esc"*) no "a control character (ESC) reached the output" ;; *) ok "no control character reaches the output" ;; esac
case "$out" in *"Error: OBS_KEY=<redacted>"*) ok "control: the error text is still there, only its secrets are gone" ;; *) no "the error text vanished: $out" ;; esac

echo "── 5. the canonical files register the pin, never @latest ──"
hits=$(grep -rlnE 'mcp-obsidian@latest|mcpvault@latest' "$ROOT" --include='*.md' --include='*.json' --include='*.sh' 2>/dev/null | grep -v -e '/CHANGELOG.md$' -e '/tests/' || true)
[ -z "$hits" ] && ok "no canonical file registers the connector @latest" || no "still @latest in: $hits"

echo "── 5b. a registration on the package before the rename moves to the new pin (connector.json replaces) ──"
fixture '["-y","'$OLD'@0.8.2","/Users/x/my vault"]' '["'$OLD'@latest","/Users/x/aios/vault"]'
cp "$HOME/.claude.json" "$T/before"; out=$(run)
cmp -s "$T/before" "$HOME/.claude.json" && [ ! -e "$HOME/claude-calls.log" ] && ok "a check changes nothing and calls nothing" || no "the check changed something"
case "$out" in *"pin   user  was: $OLD@0.8.2"*"  old: npx -y $OLD@0.8.2 '/Users/x/my vault'"*"  new: npx -y $PKG@0.19.0 '/Users/x/my vault'"*"pin   local ($PROJ)  was: $OLD@latest"*"  old: npx $OLD@latest /Users/x/aios/vault"*"  new: npx $PKG@0.19.0 /Users/x/aios/vault"*) ok "the check names the old package and shows the old and the new command, both scopes" ;; *) no "rename check output: $out" ;; esac
case "$out" in *s3cret*) no "an environment value was shown" ;; *) ok "the commands shown carry no environment value" ;; esac
out=$(run --apply); rc=$?
[ "$rc" = 0 ] && ok "--apply exits 0" || no "--apply rc=$rc: $out"
[ "$(reg user)" = '["npx", "-y", "'$PKG'@0.19.0", "/Users/x/my vault", "OBS_KEY=s3cret"]' ] && ok "user: moved to the new package's pin, '-y', the path with a space and the env value kept" || no "user after: $(reg user)"
[ "$(reg local "$PROJ")" = '["npx", "'$PKG'@0.19.0", "/Users/x/aios/vault"]' ] && ok "local scope: moved in the same project" || no "local after: $(reg local "$PROJ")"
case "$out" in *"Obsidian connector moved to $PKG@0.19.0 (was: $OLD@0.8.2) in user"*) ok "it says what it did in one line" ;; *) no "no move line: $out" ;; esac
case "$(run)" in *"= keep user"*"= keep local"*) ok "run again: both kept, nothing to do" ;; *) no "not idempotent after a move: $(run)" ;; esac
fixture '["-y","'$OLD'","/v"]' ''
case "$(run)" in *"pin   user  was: $OLD@no version"*) ok "the old package with no version floats, so it moves" ;; *) no "old, no version: $(run)" ;; esac
fixture '["-y","'$OLD'@0.7.0","/v"]' ''
out=$(run --apply)
case "$out" in *"! own  user  kept your own install of $OLD (0.7.0); that package was renamed to $PKG and gets no further releases; the framework pins $PKG@0.19.0"*) ok "the old package at a version the operator chose: reported in one line" ;; *) no "old own version: $out" ;; esac
[ ! -e "$HOME/claude-calls.log" ] && [ "$(reg user)" = '["npx", "-y", "'$OLD'@0.7.0", "/v", "OBS_KEY=s3cret"]' ] && ok "and left exactly as it was" || no "an own old version was changed"
fixture '["-y","'$OLD'@git+https://x-access-token:'$TOK'@github.com/me/fork.git","/v"]' ''
out=$(run --apply)
case "$out" in *"! own  user  kept your own install of $OLD"*) case "$out" in *ghp_*|*x-access-token:*) no "an old-package fork's URL credential was printed: $out" ;; *) ok "the old package from a fork whose URL carries a token: kept, the token not printed" ;; esac ;; *) no "old token fork: $out" ;; esac
python3 - "$OLD" <<'PY'
import json,os,sys
d={"mcpServers":{"obsidian":{"type":"stdio","command":"cmd","args":["/c","npx","-y",sys.argv[1]+"@0.8.2","C:\\Users\\x\\aios\\vault"],"env":{}}}}
json.dump(d,open(os.path.join(os.environ["HOME"],".claude.json"),"w"))
PY
rm -f "$HOME/claude-calls.log"; out=$(run --apply); rc=$?
[ "$rc" = 0 ] && [ "$(reg user)" = '["cmd", "/c", "npx", "-y", "'$PKG'@0.19.0", "C:\\Users\\x\\aios\\vault"]' ] && ok "cmd /c npx on the old package: moved, the wrapper kept" || no "cmd /c rename: rc=$rc $(reg user) $out"
fixture '["-y","'$OLD'@0.8.2","/v"]' ''
out=$(FAKE_ADD_VERSION=9.9.9 run --apply); rc=$?
[ "$rc" = 1 ] && case "$out" in *"read-back does not show"*) true ;; *) false ;; esac && ok "a move whose read-back is wrong: exit 1, no 'moved' claim" || no "a wrong read-back after a move passed: rc=$rc $out"
F0="$T/fw0"; mkdir -p "$F0/mcps/obsidian-mcp"
printf '{"id":"obsidian","register":{"command":"npx","args":["-y","%s@0.19.0","{framework}/vault"]}}' "$PKG" > "$F0/mcps/obsidian-mcp/connector.json"
fixture '["-y","'$OLD'@0.8.2","/v"]' ''
case "$(python3 "$H" obsidian --framework "$F0" --vault "$HOME/aios")" in *"! other user  not recognised as $PKG"*) ok "control: without replaces, the old package is not recognised and nothing moves" ;; *) no "control without replaces: $(python3 "$H" obsidian --framework "$F0" --vault "$HOME/aios")" ;; esac

echo "── 6. /aios:update Step 6.86's block, as written: finds each pinned connector, writes nothing ──"
BLK=$(awk '/^### 6\.86/{f=1} f && /^```bash$/{g=1; next} g && /^```$/{exit} g' "$ROOT/plugins/aios/commands/update.md")
[ -n "$BLK" ] || no "could not extract Step 6.86's block"
mkdir -p "$HOME/aios/mcps" "$HOME/aios/hooks/install"; cp -R "$ROOT/mcps/obsidian-mcp" "$ROOT/mcps/google-workspace-mcp" "$HOME/aios/mcps/"; cp "$H" "$HOME/aios/hooks/install/"
fixture '["-y","'$PKG'@latest","/v"]' ''; cp "$HOME/.claude.json" "$T/before"
for sh in bash zsh; do
  command -v $sh >/dev/null || { echo "  - $sh not installed, skipped"; continue; }
  out=$($sh -c "$BLK" 2>&1 | grep -v ': none$')
  case "$out" in "obsidian: pin   user  was: latest") ok "$sh: the step names obsidian's floating registration, and only it" ;; *) no "$sh: step printed: $out" ;; esac
done
cmp -s "$T/before" "$HOME/.claude.json" && [ ! -e "$HOME/claude-calls.log" ] && ok "the step itself changes nothing" || no "the read-only step wrote something"
fixture '["-y","'$OLD'@0.8.2","/v"]' ''
out=$(bash -c "$BLK" 2>&1 | grep -v ': none$')
[ "$out" = "obsidian: pin   user  was: $OLD@0.8.2
obsidian:   old: npx -y $OLD@0.8.2 /v
obsidian:   new: npx -y $PKG@0.19.0 /v" ] && ok "the step names a registration on the old package, with the old and the new command" || no "step with the old package printed: $out"

echo "── 7. a pin is an exact x.y.z: @0.8 and @1.x float (#455) ──"
for v in 0.8 1.x; do
  fixture '["-y","'$PKG'@'$v'","/v"]' ''
  case "$(run)" in *"pin   user  was: $v"*) ok "a registration on @$v is floating, so it is moved to the pin" ;; *) no "@$v read as a pin: $(run)" ;; esac
done
F="$T/fw"; mkdir -p "$F/mcps/obsidian-mcp"
for v in 0.8 1.x latest 0.8.3-beta.1; do
  printf '{"id":"obsidian","register":{"command":"npx","args":["-y","%s@%s","{framework}/vault"]}}' "$PKG" "$v" > "$F/mcps/obsidian-mcp/connector.json"
  out=$(python3 "$H" obsidian --framework "$F" --vault "$HOME/aios" 2>&1); rc=$?
  [ "$rc" != 0 ] && case "$out" in *"pins no exact version"*) true ;; *) false ;; esac && ok "connector.json on @$v is refused as a pin" || no "connector.json @$v accepted: rc=$rc $out"
done
# The lint reads connector.json by the same rule.
LT="$T/lintrepo"; mkdir -p "$LT/tests" "$LT/mcps/x-mcp"; cp "$ROOT/tests/lint-mcp-pinning.py" "$LT/tests/"
for v in 0.8 1.x 1.2.3-beta.1; do
  printf '{"id":"x","register":{"command":"npx","args":["-y","@acme/x-mcp@%s"]}}' "$v" > "$LT/mcps/x-mcp/connector.json"
  python3 "$LT/tests/lint-mcp-pinning.py" >"$T/lint.out" 2>&1 && no "the lint passed connector.json on @$v" || { grep -F "x-mcp/connector.json" "$T/lint.out" >/dev/null && ok "the lint refuses connector.json on @$v" || no "the lint failed, but not on the connector: $(tail -2 "$T/lint.out")"; }
done
printf '{"id":"x","register":{"command":"npx","args":["-y","@acme/x-mcp@1.2.3"]}}' > "$LT/mcps/x-mcp/connector.json"
python3 "$LT/tests/lint-mcp-pinning.py" >"$T/lint.out" 2>&1; grep -F "x-mcp/connector.json" "$T/lint.out" >/dev/null && no "control: the lint refused an exact 1.2.3" || ok "control: the lint accepts an exact @1.2.3"

echo "── 7b. a fork, a path or an exact pre-release is the operator's, never rewritten ──"
for v in github:me/fork 'git+https://example.com/me/fork.git' file:../local-build 0.9.0-beta.1; do
  fixture '["-y","'$PKG'@'$v'","/v"]' ''
  out=$(run --apply)
  case "$out" in *"! own  user"*) ok "@$v: the operator's, reported and left alone" ;; *) no "@$v was not left alone: $out" ;; esac
  case "$(reg user)" in *"$PKG@$v"*) true ;; *) no "@$v was rewritten: $(reg user)" ;; esac
done
fixture '["-y","'$PKG'@git+https://x-access-token:'$TOK'@github.com/me/fork.git","/v"]' ''
out=$(run --apply)
case "$out" in *"! own  user  kept your own install of $PKG"*) case "$out" in *ghp_*|*x-access-token:*) no "a fork's URL credential was printed: $out" ;; *) ok "a fork whose URL carries a token: kept, and the token is not printed" ;; esac ;; *) no "token fork: $out" ;; esac
for v in next '^0.8.0' '~0.8' 0.x; do
  fixture '["-y","'$PKG'@'$v'","/v"]' ''
  case "$(run)" in *"pin   user  was: $v"*) ok "@$v floats, so it is moved to the pin" ;; *) no "@$v not read as floating: $(run)" ;; esac
done

echo "── 8. the read-back is what makes it say 'pinned' ──"
fixture '["-y","'$PKG'@latest","/v"]' ''
out=$(FAKE_ADD_VERSION=9.9.9 run --apply); rc=$?
[ "$rc" = 1 ] && case "$out" in *"read-back does not show"*) true ;; *) false ;; esac && ok "an add that lands another version: exit 1, and it does not claim 'pinned'" || no "a wrong read-back passed: rc=$rc $out"

echo "── 9. uvx (Google Workspace, #454): pinned with --from, OAuth environment kept ──"
gw(){ python3 - "$1" <<'PY'
import json,os,sys
p=os.path.join(os.environ["HOME"],".claude.json")
d={"mcpServers":{"google-workspace":{"type":"stdio","command":"uvx","args":json.loads(sys.argv[1]),"env":{"GOOGLE_OAUTH_CLIENT_SECRET":"s3cret-oauth","USER_GOOGLE_EMAIL":"me@example.com"}}}}
json.dump(d,open(p,"w")); open(os.path.join(os.environ["HOME"],"claude-calls.log"),"w").close()
PY
}
gwreg(){ python3 -c 'import json,os; e=json.load(open(os.path.join(os.environ["HOME"],".claude.json")))["mcpServers"]["google-workspace"]; print(json.dumps([e["command"]]+e["args"]+sorted("%s=%s"%kv for kv in e["env"].items())))'; }
GW(){ python3 "$H" google-workspace --vault "$HOME/aios" "$@" 2>&1; }
gw '["workspace-mcp","--single-user","--permissions","gmail:full"]'
case "$(GW)" in *"pin   user  was: no version"*) ok "uvx workspace-mcp with no version: floating" ;; *) no "uvx floating: $(GW)" ;; esac
out=$(GW --apply); rc=$?
[ "$rc" = 0 ] && [ "$(gwreg)" = '["uvx", "--from", "workspace-mcp==2.8.0", "workspace-mcp", "--single-user", "--permissions", "gmail:full", "GOOGLE_OAUTH_CLIENT_SECRET=s3cret-oauth", "USER_GOOGLE_EMAIL=me@example.com"]' ] \
  && ok "pinned as --from workspace-mcp==2.8.0, every other argument and the OAuth environment kept" || no "uvx pin: rc=$rc $(gwreg) :: $out"
case "$out" in *s3cret-oauth*) no "an OAuth secret was printed" ;; *) ok "the OAuth secret is never printed" ;; esac
case "$(GW)" in *"= keep user"*) ok "run again: kept" ;; *) no "uvx not idempotent: $(GW)" ;; esac
gw '["--from","workspace-mcp==2.7.0","workspace-mcp","--single-user"]'
case "$(GW --apply)" in *"! own  user"*"2.7.0"*) ok "an exact version the operator chose (2.7.0): left alone, reported" ;; *) no "uvx own: $(GW)" ;; esac
gw '["workspace-mcp@2.6","--single-user"]'
case "$(GW)" in *"pin   user  was: 2.6"*) ok "uvx workspace-mcp@2.6 (a range): floating" ;; *) no "uvx range: $(GW)" ;; esac
for spec in '"--from","workspace-mcp@git+https://example.com/me/fork.git","workspace-mcp"' '"--from","workspace-mcp==2.9.0rc1","workspace-mcp"'; do
  gw "[$spec,\"--single-user\"]"
  out=$(GW --apply)
  case "$out" in *"! own  user"*) ok "uvx $(printf '%s' "$spec" | cut -d, -f2): the operator's, never rewritten" ;; *) no "uvx $spec was not left alone: $out" ;; esac
done
gw '["--python","3.12","--with","httpx","workspace-mcp","--single-user"]'
case "$(GW)" in *"pin   user  was: no version"*) ok "uvx --python 3.12 --with httpx workspace-mcp: the options' values are skipped, the package found" ;; *) no "uvx with value options: $(GW)" ;; esac
out=$(GW --apply)
[ "$(gwreg)" = '["uvx", "--python", "3.12", "--with", "httpx", "--from", "workspace-mcp==2.8.0", "workspace-mcp", "--single-user", "GOOGLE_OAUTH_CLIENT_SECRET=s3cret-oauth", "USER_GOOGLE_EMAIL=me@example.com"]' ] \
  && ok "and pinned with the options kept where they were" || no "uvx value options after pin: $(gwreg) :: $out"
gw '["--from","workspace-mcp>=2.0","workspace-mcp"]'
case "$(GW)" in *"pin   user  was: >=2.0"*) ok "uvx --from workspace-mcp>=2.0 (a range): floating, moved to the pin" ;; *) no "uvx range op: $(GW)" ;; esac
FG="$T/fwg"; mkdir -p "$FG/mcps/google-workspace-mcp"
printf '{"id":"google-workspace","register":{"command":"uvx","args":["--from","workspace-mcp==2.8.*","workspace-mcp"]}}' > "$FG/mcps/google-workspace-mcp/connector.json"
out=$(python3 "$H" google-workspace --framework "$FG" --vault "$HOME/aios" 2>&1); rc=$?
[ "$rc" != 0 ] && case "$out" in *"pins no exact version"*) true ;; *) false ;; esac && ok "connector.json on ==2.8.* is refused as a pin" || no "==2.8.* accepted: rc=$rc $out"
fixture '["-y","'$PKG'@0.19.0","/v"]' ''; gw '["workspace-mcp","--single-user"]'
out=$(bash -c "$BLK" 2>&1 | grep -v ': none$')
case "$out" in "google-workspace: pin   user  was: no version") ok "Step 6.86 finds a floating uvx registration too" ;; *) no "Step 6.86 with uvx printed: $out" ;; esac

echo "── 10. claude is found as Windows' npm installs it, claude.cmd (#490) ──"
# Given the bare name and no shell, subprocess on Windows looks for claude.exe only: the pin failed with
# WinError 2. The script now resolves the program first. No Windows runner here, so the module runs with
# Windows' answer in place (shutil.which → a .cmd) and every subprocess call recorded, never made.
fixture '["-y","'$PKG'@latest","/v"]' ''; cp "$HOME/.claude.json" "$T/before"
PY3=$(command -v python3); mkdir -p "$T/nobin"
out=$(PATH="$T/nobin" "$PY3" "$H" obsidian --vault "$HOME/aios" --apply 2>&1); rc=$?
[ "$rc" = 1 ] && case "$out" in *"\`claude\` is not on PATH; nothing changed"*) true ;; *) false ;; esac && cmp -s "$T/before" "$HOME/.claude.json" \
  && ok "no claude on PATH: a clear message, exit 1, nothing changed" || no "no claude on PATH: rc=$rc $out"
win(){ python3 - "$H" "$1" <<'PY2'
import importlib.util, io, contextlib, json, os, shutil, subprocess, sys
spec = importlib.util.spec_from_file_location("pc", sys.argv[1]); pc = importlib.util.module_from_spec(spec); spec.loader.exec_module(pc)
calls = []
class R: returncode, stdout, stderr = 0, "", ""
subprocess.run = lambda argv, **k: calls.append(argv) or R()
shutil.which = lambda name: "C:\\npm\\" + name + ".cmd" if name == "claude" else None
cj = os.path.join(os.environ["HOME"], ".claude.json"); d = json.load(open(cj))
d["mcpServers"]["obsidian"]["env"] = {"OBS_KEY": sys.argv[2]}; json.dump(d, open(cj, "w"))
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    pc.main(["obsidian", "--vault", os.path.join(os.environ["HOME"], "aios"), "--apply"])
print(json.dumps({"calls": calls, "out": buf.getvalue()}))
PY2
}
r=$(win plain-value)
python3 -c 'import json,sys; c=json.loads(sys.argv[1])["calls"]; sys.exit(not (c and all(x[0]=="C:\\npm\\claude.cmd" for x in c) and c[0][1:3]==["mcp","remove"]))' "$r" \
  && ok "the remove and the add run the resolved claude.cmd, not the bare name" || no "calls on a .cmd: $r"
r=$(win 'a&b')
python3 -c 'import json,sys; d=json.loads(sys.argv[1]); sys.exit(not (d["calls"]==[] and "nothing changed" in d["out"] and "a&b" not in d["out"]))' "$r" \
  && ok "a value cmd.exe would rewrite (&): refused before the remove, nothing changed, the value not printed" || no "metacharacter on a .cmd: $r"
for v in $'line\nbreak' $'carriage\rreturn'; do
  r=$(win "$v")
  python3 -c 'import json,sys; d=json.loads(sys.argv[1]); sys.exit(not (d["calls"]==[] and "line break" in d["out"] and "break" not in d["out"].replace("line break","") and "return" not in d["out"]))' "$r" \
    && ok "a value holding a line break (${v//[$'\r\n']/␤}): refused before the remove, nothing changed, the value not printed" || no "a line break on a .cmd went through: $r"
done

echo "── RESULT: $PASS passed, $FAIL failed  (${BASH_VERSION:+bash $BASH_VERSION}) ──"
[ "$FAIL" = 0 ]
