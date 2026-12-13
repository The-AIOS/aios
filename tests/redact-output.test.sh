#!/usr/bin/env bash
# tests/redact-output.test.sh
#
# #356: hooks/security/redact-output.py replaces a secret-shaped value in a tool's output before the
# session sees it, through PostToolUse's updatedToolOutput. Asserts, with fake values built at run time
# (none is written in this file, so the commit scanner has nothing to find here):
#   - a connector-shaped result, a Read result and a Bash result each come back with only the typed
#     placeholder, every key kept, and the surrounding text unchanged;
#   - a private key is replaced from its BEGIN line through its END line;
#   - output with nothing secret-shaped passes untouched (the hook prints nothing);
#   - every pattern in hooks/git/secret-scan.sh is redacted: the list is shared, not copied;
#   - it exits 0 and prints nothing on garbage input, on AIOS_REDACT_OUTPUT=0, and when the pattern
#     list cannot be read; and no matched value ever appears in what it prints.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
H="$ROOT/hooks/security/redact-output.py"
PYBIN="${PYBIN:-python3}"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; [ -n "${2:-}" ] && echo "      $2"; FAIL=$((FAIL+1)); }
T="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT

# Fake values of each shape, assembled here so no literal token sits in this file.
GH="ghp_$(printf 'A1b2C3d4E5%.0s' 1 2 3)x9Y8z7"
SL="xox""b-1234567890-abcdefghij"
AK="AKIA""ABCDEFGHIJKLMNOP"

check(){  # name, stdin json, python assertion over (out_text, out_json)
  local out; out=$(printf '%s' "$2" | $PYBIN "$H"); local rc=$?
  [ "$rc" = 0 ] || { no "$1: exit $rc"; return; }
  OUT="$out" $PYBIN - "$GH" "$SL" "$AK" <<PY && ok "$1" || no "$1" "$out"
import json, os, sys
gh, sl, ak = sys.argv[1:4]
out = os.environ["OUT"]
for v in (gh, sl, ak):
    assert v not in out, "a raw value was printed"
o = json.loads(out)["hookSpecificOutput"] if out else None
$3
PY
}

check "a connector result: placeholder in place, keys kept" \
  "{\"tool_name\":\"mcp__x__read_doc\",\"tool_response\":[{\"type\":\"text\",\"text\":\"key: $GH and $SL\"}]}" \
'assert o["hookEventName"] == "PostToolUse"
r = o["updatedToolOutput"]
assert r == [{"type": "text", "text": "key: [REDACTED: looks like a GitHub PAT] and [REDACTED: looks like a Slack token]"}], r'

check "a Read result keeps its shape" \
  "{\"tool_name\":\"Read\",\"tool_response\":{\"type\":\"text\",\"file\":{\"filePath\":\"/x/.env\",\"content\":\"A=1\nAWS=$AK\nB=2\n\",\"numLines\":3,\"startLine\":1,\"totalLines\":3}}}" \
'f = o["updatedToolOutput"]["file"]
assert f["content"] == "A=1\nAWS=[REDACTED: looks like an AWS access key id]\nB=2\n", f
assert f["filePath"] == "/x/.env" and f["numLines"] == 3 and f["startLine"] == 1'

check "a Bash result keeps its shape" \
  "{\"tool_name\":\"Bash\",\"tool_response\":{\"stdout\":\"token=$GH\",\"stderr\":\"\",\"interrupted\":false,\"isImage\":false}}" \
'r = o["updatedToolOutput"]
assert r == {"stdout": "token=[REDACTED: looks like a GitHub PAT]", "stderr": "", "interrupted": False, "isImage": False}, r'

KP="PRIV""ATE KEY"   # split, so the commit scanner finds no key header in this file
KEY="-----BEGIN OPENSSH $KP-----\nb3BlbnNzaC1rZXktdjEAAAAA\nQUJDREVGR0g=\n-----END OPENSSH $KP-----"
check "a private key goes from BEGIN to END" \
  "{\"tool_name\":\"Bash\",\"tool_response\":{\"stdout\":\"before\n$KEY\nafter\",\"stderr\":\"\",\"interrupted\":false,\"isImage\":false}}" \
'assert o["updatedToolOutput"]["stdout"] == "before\n[REDACTED: looks like a private key]\nafter", o'

out=$(printf '%s' '{"tool_name":"Read","tool_response":{"type":"text","file":{"filePath":"/a","content":"ghp_short and plain text"}}}' | $PYBIN "$H"); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "nothing secret-shaped: no output, the result passes untouched" || no "printed for clean output" "$out"

echo "── the pattern list is the commit scanner's ──"
$PYBIN - "$ROOT" "$H" <<'PY' && ok "every PATTERNS entry of secret-scan.sh is redacted" || no "a scanner pattern is not redacted"
import importlib.util, json, os, re, subprocess, sys, random, string
root, hook = sys.argv[1:3]
spec = importlib.util.spec_from_file_location("ts", os.path.join(root, "hooks/security/transcript-secret-scan.py"))
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
pats = m.load_patterns()
assert len(pats) >= 10, pats
samples = {
    r"sk-ant-": "sk-ant-" + "a" * 24, r"AKIA": "AKIA" + "B" * 16, r"PRIVATE KEY": "-----BEGIN RSA PRIV" + "ATE KEY-----",
    r"ghp_": "ghp_" + "c" * 36, r"github_pat_": "github_pat_" + "d" * 62, r"gh[osur]_": "gho_" + "e" * 36,
    r"xox": "xoxp-" + "f" * 12, r"AIza": "AIza" + "g" * 35, r"glpat-": "glpat-" + "h" * 22,
    r"GOCSPX-": "GOCSPX-" + "i" * 22, r"AQ\.": "AQ." + "j" * 32, r"<string>": "<string>" + "0a" * 20 + "</string>",
}
missing = []
for p, kind in pats:
    sample = next((v for k, v in samples.items() if p.startswith(k) or k in p), None)
    if sample is None or not re.search(p, sample):
        missing.append("no sample for pattern %r: add one to this test" % p); continue
    inp = json.dumps({"tool_name": "Bash", "tool_response": {"stdout": "x " + sample + " y"}})
    out = subprocess.run([sys.executable, hook], input=inp, capture_output=True, text=True).stdout
    if not out or sample in out or "[REDACTED: looks like" not in out:
        missing.append(p)
if missing:
    print(missing); sys.exit(1)
PY
grep -qE "^\s*PATTERNS=\(|'ghp_" "$H" && no "the hook carries its own copy of the patterns" || ok "the hook holds no pattern list of its own"

echo "── --guard: the placeholder never goes back onto disk ──"
PH='[REDACTED: looks like an AWS access key id]'
deny(){ # name, stdin json
  local out; out=$(printf '%s' "$2" | $PYBIN "$H" --guard); local rc=$?
  case "$out" in *'"permissionDecision": "deny"'*"placeholder"*) [ "$rc" = 0 ] && ok "$1" || no "$1: exit $rc" ;; *) no "$1" "$out" ;; esac
}
deny "a whole-file Write holding the placeholder is refused" "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"/x/.env\",\"content\":\"A=1\\nAWS=$PH\\n\"}}"
deny "an Edit whose new text holds it is refused" "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"/x/.env\",\"old_string\":\"A=1\",\"new_string\":\"AWS=$PH\"}}"
deny "a MultiEdit with it in any edit is refused" "{\"tool_name\":\"MultiEdit\",\"tool_input\":{\"file_path\":\"/x/.env\",\"edits\":[{\"old_string\":\"a\",\"new_string\":\"b\"},{\"old_string\":\"c\",\"new_string\":\"$PH\"}]}}"
deny "a NotebookEdit with it is refused" "{\"tool_name\":\"NotebookEdit\",\"tool_input\":{\"notebook_path\":\"/x/n.ipynb\",\"new_source\":\"k = '$PH'\"}}"
out=$(printf '%s' '{"tool_name":"Write","tool_input":{"file_path":"/x/a.md","content":"plain text, REDACTED alone is fine"}}' | $PYBIN "$H" --guard); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "a write without the placeholder passes silently" || no "a clean write was touched" "$out"
out=$(printf 'garbage' | $PYBIN "$H" --guard); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "--guard on garbage: exit 0, silent" || no "--guard garbage: exit $rc" "$out"

echo "── never breaks a tool call ──"
out=$(printf 'not json' | $PYBIN "$H"); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "garbage input: exit 0, no output" || no "garbage input exit $rc" "$out"
out=$(printf '%s' "{\"tool_response\":{\"stdout\":\"$GH\"}}" | AIOS_REDACT_OUTPUT=0 $PYBIN "$H"); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "AIOS_REDACT_OUTPUT=0 turns it off" || no "opt-out did not hold" "$out"
mkdir -p "$T/copy/hooks/security"; cp "$H" "$T/copy/hooks/security/"
out=$(printf '%s' "{\"tool_response\":{\"stdout\":\"$GH\"}}" | $PYBIN "$T/copy/hooks/security/redact-output.py" 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "no pattern list to read: exit 0, nothing printed (not even an error naming the input)" || no "missing patterns: exit $rc" "$out"

echo "── RESULT: $PASS passed, $FAIL failed ──"
[ "$FAIL" = 0 ]
