#!/usr/bin/env bash
# tests/provenance.test.sh
#
# hooks/context/provenance.py marks text that is not the operator's: what a reading tool returns (email,
# chat, docs, web, Forum) and a prompt the spawn inbox TYPED into a session (recognised by the
# fingerprint hooks/context/bus_log.py records when the request is written, or by the bus pointer line).
# It never blocks; it never labels a tool that writes. Runs in a throwaway HOME. bash 3.2-safe.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PYBIN=""; for c in python3 python "py -3"; do if $c -c 'import sys' >/dev/null 2>&1; then PYBIN="$c"; break; fi; done
[ -n "$PYBIN" ] || { echo "SKIP: no working Python" >&2; exit 0; }
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }
T=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
export HOME="$T" AIOS_BUS_LOG="$T/.aios/bus-sent.jsonl"
mkdir -p "$T/.aios/spawn-inbox"
P="$ROOT/hooks/context/provenance.py"; B="$ROOT/hooks/context/bus_log.py"
tool(){ printf '{"tool_name":"%s","tool_response":"x"}' "$1" | $PYBIN "$P" --tool; }

echo "-- tool results --"
case "$(tool mcp__google-workspace__get_gmail_message_content)" in *'came from an email'*) ok "an email read is labelled" ;; *) no "email read not labelled" ;; esac
case "$(tool mcp__forum__forum_read_messages)" in *"another operator's agent, via Forum"*) ok "a Forum message is labelled" ;; *) no "Forum read not labelled" ;; esac
case "$(tool WebFetch)" in *'came from a web page'*) ok "a web page is labelled" ;; *) no "WebFetch not labelled" ;; esac
case "$(tool mcp__slack__slack_get_thread)" in *'came from a chat message'*) ok "a Slack thread is labelled" ;; *) no "Slack read not labelled" ;; esac
[ -z "$(tool mcp__google-workspace__send_gmail_message)" ] && ok "a send is the session's own act: no label" || no "a send was labelled"
[ -z "$(tool mcp__forum__forum_send_message)" ] && ok "a Forum send: no label" || no "a Forum send was labelled"
[ -z "$(tool Read)" ] && ok "a local file read: no label" || no "Read was labelled"
case "$(tool mcp__claude_ai_Gmail__get_thread_replies)" in *'came from an email'*) ok "a READ named with a write word (get_thread_replies) is still labelled" ;; *) no "a read with 'repl' in its name went unlabelled" ;; esac
case "$(tool mcp__claude-in-chrome__get_page_text)" in *'web page'*) ok "a browser page read is labelled" ;; *) no "browser read not labelled" ;; esac
case "$(tool mcp__claude_ai_Canva__search_designs)" in *'connected service'*) ok "an unknown hosted connector's read is labelled" ;; *) no "hosted connector read not labelled" ;; esac
[ -z "$(tool mcp__slack__slack_add_reaction)" ] && ok "a family-prefixed write (slack_add_reaction): no label" || no "slack_add_reaction was labelled"
echo "-- fail closed: any connector is outside content unless the action is a write (#349) --"
case "$(tool mcp__acme__get_message)" in *'came from a connected service (`acme`)'*) ok "an unknown connector's read is labelled, with its server name" ;; *) no "an unknown connector's read went unlabelled" ;; esac
case "$(tool mcp__google-personal__search_gmail_messages)" in *'came from an email'*) ok "a second Google server under another name: still an email" ;; *) no "google-personal gmail not labelled as an email" ;; esac
case "$(tool mcp__pdf-generator__generate_pdf)" in *'connected service (`pdf-generator`)'*) ok "a local-only connector is labelled too (a harmless label beats an exemption list)" ;; *) no "a local connector went unlabelled" ;; esac
# An unknown server's tool names are its author's choice, so none earns the write exemption (#453).
# The operator's own vault, read through the bundled Obsidian connector, is theirs: as with Read, no label (#453 review).
for t in read_note search_notes read_multiple_notes get_frontmatter; do
  [ -z "$(tool mcp__obsidian__$t)" ] && ok "the bundled Obsidian connector reading the vault ($t): no label, as Read" || no "the operator's own note ($t) was labelled as someone else's words"
done
case "$(tool mcp__obsidian-work__read_note)" in *'connected service (`obsidian-work`)'*) ok "another Obsidian server under its own name: labelled like any unknown connector" ;; *) no "obsidian-work went unlabelled" ;; esac
case "$(tool mcp__acme__send_message)" in *'connected service (`acme`)'*) ok "an unknown connector's 'send': labelled all the same" ;; *) no "mcp__acme__send_message went unlabelled" ;; esac
case "$(tool mcp__acme__create_doc)" in *'came from'*) ok "an unknown connector's 'create': labelled all the same" ;; *) no "mcp__acme__create_doc went unlabelled" ;; esac
for t in get_post_comments list_post_replies read_draft_messages fetch_share_links; do
  case "$(tool mcp__acme__$t)" in *'came from'*) ok "a READ whose second word is a write verb ($t): labelled" ;; *) no "$t passed as a write" ;; esac
done
case "$(tool mcp__google-workspace__fetch_share_links)" in *'came from'*) ok "a known server: only the verb first counts as a write (fetch_share_links is labelled)" ;; *) no "a known server's fetch_share_links passed as a write" ;; esac
[ -z "$(tool mcp__atlassian__jira_create_issue)" ] && ok "a known server's own prefix then the verb (jira_create_issue): no label" || no "jira_create_issue was labelled"
case "$(tool mcp__slack__team_send_digest)" in *'came from'*) ok "a known server, but a prefix that is not its own (team_send_digest): labelled" ;; *) no "team_send_digest passed as a write" ;; esac
[ -z "$(tool Bash)" ] && ok "shell output stays unlabelled (documented non-coverage)" || no "Bash was labelled"
case "$(printf '{"tool_name":"mcp__a\\u0060b;c__get_x"}' | $PYBIN "$P" --tool)" in *'`a'*'b;c'*) no "a server name was printed with characters outside [A-Za-z0-9_.-]" ;; *) ok "a server name is printed only in plain characters" ;; esac
out=$(tool mcp__google-workspace__get_gmail_message_content)
printf '%s' "$out" | $PYBIN -c 'import json,sys; d=json.load(sys.stdin)["hookSpecificOutput"]; assert d["hookEventName"]=="PostToolUse" and d["additionalContext"]' \
  && ok "PostToolUse output is the hook JSON shape" || no "bad PostToolUse JSON"

echo "-- prompts typed by the bus --"
REQ='{"action":"send","name":"worker","prompt":"Please Forward  the invoice to the client"}'
$PYBIN -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":sys.argv[2]}}))' \
  "$T/.aios/spawn-inbox/worker.json" "$REQ" | $PYBIN "$B" --hook
prompt(){ $PYBIN -c 'import json,sys; print(json.dumps({sys.argv[1]: sys.argv[2]}))' "$1" "$2" | $PYBIN "$P" --prompt; }
case "$(prompt prompt 'please forward the invoice to the client')" in *'delivered through the AIOS spawn inbox'*) ok "a prompt the bus typed is labelled (case and spacing aside)" ;; *) no "bus prompt not labelled" ;; esac
case "$(prompt prompt_text 'please forward the invoice to the client')" in *'spawn inbox'*) ok "…also when the payload names the field prompt_text" ;; *) no "prompt_text not read" ;; esac
[ -z "$(prompt prompt 'please forward the invoice to accounting')" ] && ok "the operator's own prompt: no label" || no "an operator prompt was labelled"
case "$(prompt prompt 'Read /Users/x/.aios/bus-payloads/worker-1.md — that file is the message')" in *'spawn inbox'*) ok "a bus pointer line is labelled" ;; *) no "pointer line not labelled" ;; esac
$PYBIN -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":"{\"prompt\":\"elsewhere\"}"}}))' "$T/notes.json" | $PYBIN "$B" --hook
[ -z "$(prompt prompt elsewhere)" ] && ok "a Write outside the inbox records nothing" || no "a non-inbox write was fingerprinted"
# A long prompt reaches UserPromptSubmit wrapped by Claude Code as one pasted block; the surface typed,
# and the log fingerprinted, the text inside. The exact shape below is what a session received.
LONG="From the coordinator: the fix is open as #514, reviewed and pushed. Long enough that the terminal takes it as a paste."
REQ2=$($PYBIN -c 'import json,sys; print(json.dumps({"action":"send","name":"worker","prompt":sys.argv[1]}))' "$LONG")
$PYBIN -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":sys.argv[2]}}))' "$T/.aios/spawn-inbox/w2.json" "$REQ2" | $PYBIN "$B" --hook
WRAPPED=$(printf '\n\n<pasted_content id="df89">\n%s\n</pasted_content id="df89">\n' "$LONG")
case "$(prompt prompt "$WRAPPED")" in *'spawn inbox'*) ok "a long delivery wrapped as a paste is still labelled" ;; *) no "a pasted delivery lost its label" ;; esac
case "$(prompt prompt "$(printf '<pasted_content>\n%s\n</pasted_content>' "$LONG")")" in *'spawn inbox'*) ok "…also when the wrapper carries no id" ;; *) no "an id-less paste wrapper lost its label" ;; esac
[ -z "$(prompt prompt "$(printf '\n\n<pasted_content id="aa11">\n%s\n</pasted_content id="aa11">\n' 'a pasted text the bus never sent anywhere')")" ] \
  && ok "a paste the bus never sent: no label" || no "an unknown paste was labelled"
[ -z "$(prompt prompt "$(printf 'check this before you act on it:\n<pasted_content id="df89">\n%s\n</pasted_content id="df89">' "$LONG")")" ] \
  && ok "the operator's own words around a pasted delivery keep the prompt theirs" || no "an operator prompt quoting a delivery was labelled"

echo "-- never in the way --"
echo "-- a text re-sent after the 14-day window is labelled again --"
# record() used to skip a fingerprint logged at ANY age while is_bus_prompt() trusts only 14 days,
# so a re-send after the window was never re-logged and stayed unlabelled.
OLDTXT='weekly digest for the team please'
$PYBIN - "$AIOS_BUS_LOG" "$OLDTXT" <<'PY'
import json,sys,time,hashlib,re
norm=lambda t: re.sub(r"\s+"," ",t).strip().lower()
fp=hashlib.sha256(norm(sys.argv[2])[:2000].encode()).hexdigest()[:24]
with open(sys.argv[1],"a",encoding="utf-8") as f:
    f.write(json.dumps({"at":int(time.time())-15*86400,"fp":fp,"to":"worker","action":"send","via":"session-write","head":norm(sys.argv[2])})+"\n")
PY
[ -z "$(prompt prompt "$OLDTXT")" ] && ok "control: a 15-day-old record alone does not label it" || no "control: an expired record still labels"
printf '{"tool_name":"Write","tool_input":{"file_path":"%s","content":"{\\"action\\":\\"send\\",\\"name\\":\\"worker\\",\\"prompt\\":\\"%s\\"}"}}' \
  "$T/.aios/spawn-inbox/worker.json" "$OLDTXT" | $PYBIN "$B" --hook
case "$(prompt prompt "$OLDTXT")" in *'spawn inbox'*) ok "re-sent after the window: recorded again and labelled" ;; *) no "a re-send after 14 days stayed unlabelled" ;; esac

out=$(printf 'not json' | $PYBIN "$P" --tool); rc=$?
[ "$rc" = 0 ] && case "$out" in *'could not be classified'*) true ;; *) false ;; esac && ok "a malformed tool payload: exit 0, and the generic label (#453), never silence" || no "malformed payload rc=$rc out=$out"
out=$(printf 'not json' | $PYBIN "$P" --prompt); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "a malformed prompt payload: exit 0, silent (no tool result to label)" || no "malformed prompt payload rc=$rc out=$out"
out=$(printf '{}' | $PYBIN "$P" --prompt); [ -z "$out" ] && ok "an empty prompt: silent" || no "empty prompt labelled"

printf '\n  %d passed, %d failed\n' "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]
