#!/usr/bin/env bash
# identity-same-email-orgs.test.sh — two Anthropic accounts that share one email (#322).
#
# One person can hold a seat in a company organization and a personal subscription under
# the same address. Everything in claude-identity was keyed by email, so the second `--add`
# was refused as a duplicate, and had it been accepted, saving one identity would have
# overwritten the other. Now an entry may carry `org` (the organizationUuid from its
# oauthAccount) and its key is email#org. These checks hold that:
#   - a list with unique emails reads and writes exactly as before (no migration);
#   - a pair is captured, switched and labelled by its own key and alias;
#   - a login to one organization is never saved under the other's key;
#   - an email two accounts share is refused as a switch target, never guessed.
#
# Everything runs against a fabricated HOME with a `security` stand-in first on PATH,
# so no real credential, Keychain item or account list is read or written.
set -uo pipefail
export AIOS_QUOTA_NOTIFY=0
unset USER_MD_PATH CLAUDE_CONFIG_DIR CLAUDE_SECURESTORAGE_CONFIG_DIR CLAUDE_CODE_OAUTH_TOKEN AIOS_ACCOUNT_EMAIL

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$ROOT/hooks/claude-identity/claude-identity.sh"
DIR="$ROOT/hooks/claude-identity"
ACC="$DIR/_accounts.py"

PY=""
for _cand in python3 python "py -3"; do
  if $_cand -c 'import sys' >/dev/null 2>&1; then PY="$_cand"; break; fi
done
[ -n "$PY" ] || { echo "SKIP: no working Python" >&2; exit 0; }

PASS=0; FAIL=0
ok(){ printf '  ok   %s\n' "$1"; PASS=$((PASS+1)); }
no(){ printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; FAIL=$((FAIL+1)); }
has(){ case "$3" in *"$2"*) ok "$1" ;; *) no "$1" "expected [$2] in: $3" ;; esac; }
hasnt(){ case "$3" in *"$2"*) no "$1" "did not expect [$2] in: $3" ;; *) ok "$1" ;; esac; }

BASE="$(mktemp -d "${TMPDIR:-/tmp}/sameemail-XXXXXX")" || { echo "cannot create a temp folder" >&2; exit 1; }
trap 'rm -rf "$BASE"' EXIT
E=me@example.com U=solo@example.com B=other@example.com
W=11111111-1111-4111-8111-111111111111   # the company organization
P=22222222-2222-4222-8222-222222222222   # the personal one
Q=33333333-3333-4333-8333-333333333333   # one the list does not name

# A fresh fabricated HOME. The stand-in Keychain keeps one live credential in $H/live.json.
sandbox() {
  H="$BASE/h$((${N:-0}))"; N=$(( ${N:-0} + 1 ))
  case "$H" in "$BASE"/*) ;; *) echo "refusing to write outside $BASE" >&2; exit 1 ;; esac
  mkdir -p "$H/.claude/identities" "$H/.aios" "$H/bin"
  : > "$H/.claude/rc-reconnect.disabled"
  cat > "$H/bin/security" <<SEC
#!/usr/bin/env bash
case "\$1" in
  find-generic-password) [ -f "$H/live.json" ] && cat "$H/live.json" || exit 44 ;;
  add-generic-password) while [ \$# -gt 0 ]; do [ "\$1" = -w ] && { printf '%s' "\$2" > "$H/live.json"; }; shift; done ;;
  *) exit 1 ;;
esac
SEC
  chmod +x "$H/bin/security"
}
env_run() { HOME="$H" USERPROFILE="$H" PATH="$H/bin:$PATH" AIOS_KEYCHAIN_SERVICE="aios-same-email-test" "$@"; }
sw() { env_run bash "$SH" switch "$@"; }
acc() { env_run $PY "$ACC" "$@"; }

# seat <email> <org|-> <token>: the live login. Both credential backends get the same blob.
seat() {
  local org=""; [ "$2" = - ] || org=",\"organizationUuid\":\"$2\""
  printf '{"oauthAccount":{"emailAddress":"%s","accountUuid":"acct-%s"%s},"userID":"uid-%s"}' "$1" "$3" "$org" "$3" > "$H/.claude.json"
  printf '{"claudeAiOauth":{"accessToken":"at-%s","refreshToken":"rt-%s","refreshTokenExpiresAt":4102444800000}}' "$3" "$3" > "$H/live.json"
  cp "$H/live.json" "$H/.claude/.credentials.json"
}
# The live credential as the tool reads it: the Keychain stand-in on macOS, Claude Code's own
# .credentials.json everywhere else (claude-identity.sh picks its backend by `uname -s`).
live() { case "$(uname -s)" in Darwin) cat "$H/live.json" ;; *) cat "$H/.claude/.credentials.json" ;; esac; }
saved() { cat "$H/.claude/identities/$1/keychain.json" 2>/dev/null; }
list_file() { printf '%s' "$1" > "$H/.aios/accounts.json"; }
pair() { list_file "{\"version\":1,\"accounts\":[{\"email\":\"$E\",\"org\":\"$W\",\"alias\":\"work\"},{\"email\":\"$E\",\"org\":\"$P\",\"alias\":\"personal\"},{\"email\":\"$B\"}]}"; }

echo "-- 1. the list: one email twice needs an org on each --"
sandbox
list_file "{\"version\":1,\"accounts\":[{\"email\":\"$E\"},{\"email\":\"$E\"}]}"
out=$(acc rotation 2>&1); rc=$?
[ "$rc" != 0 ] && ok "the same email twice without org is refused (exit $rc)" || no "accepted a duplicate email" "$out"
has "the refusal says what is missing" "org" "$out"
list_file "{\"version\":1,\"accounts\":[{\"email\":\"$E\",\"org\":\"$W\"},{\"email\":\"$E\"}]}"
out=$(acc rotation 2>&1); rc=$?
[ "$rc" != 0 ] && ok "only one of the two with org is refused" || no "accepted a pair with one org" "$out"
list_file "{\"version\":1,\"accounts\":[{\"email\":\"$E\",\"org\":\"$W\"},{\"email\":\"$E\",\"org\":\"$W\"}]}"
out=$(acc rotation 2>&1); rc=$?
[ "$rc" != 0 ] && ok "the same email and org twice is refused" || no "accepted the same key twice" "$out"
list_file "{\"version\":1,\"accounts\":[{\"email\":\"$E\",\"org\":\"../../x\"}]}"
out=$(acc rotation 2>&1); rc=$?
[ "$rc" != 0 ] && ok "an org that is not a UUID is refused (it becomes part of a folder name)" || no "accepted a path as org" "$out"
list_file "{\"version\":1,\"accounts\":[{\"email\":\"$E\",\"org\":\"$W\",\"alias\":\"$E\"},{\"email\":\"$E\",\"org\":\"$P\"}]}"
out=$(acc rotation 2>&1); rc=$?
[ "$rc" != 0 ] && ok "an alias equal to the shared email is refused" || no "accepted an alias that is an email" "$out"
pair
out=$(acc rotation 2>&1); rc=$?
[ "$rc" = 0 ] && [ "$out" = "$(printf '%s\n%s\n%s' "$E#$W" "$E#$P" "$B")" ] && ok "a pair with two orgs is accepted; the rotation lists email#org keys" \
  || no "pair rotation → exit $rc" "$out"
[ "$(acc resolve work 2>&1)" = "$E#$W" ] && ok "an alias resolves to its key" || no "alias resolve" "$(acc resolve work 2>&1)"
out=$(acc resolve "$E" 2>&1); rc=$?
[ "$rc" != 0 ] && ok "the shared email alone is refused, not guessed" || no "shared email resolved to one account" "$out"
has "the refusal names both aliases" "work, personal" "$out"
[ "$(acc resolve "$B" 2>&1)" = "$B" ] && ok "a unique email still resolves to itself" || no "unique resolve" "$(acc resolve "$B" 2>&1)"

echo "-- 2. unique emails: nothing moves --"
sandbox
list_file "{\"version\":1,\"accounts\":[{\"email\":\"$U\",\"alias\":\"one\"},{\"email\":\"$B\"}]}"
cp "$H/.aios/accounts.json" "$BASE/before.json"
seat "$U" "$W" u
[ "$(acc seat "$H/.claude.json")" = "$U" ] && ok "a unique email's key is the email, organization or not" || no "unique seat key" "$(acc seat "$H/.claude.json" 2>&1)"
out=$(sw --capture 2>&1); rc=$?
[ "$rc" = 0 ] && [ -f "$H/.claude/identities/$U/keychain.json" ] && ok "capture saves to identities/<email>/, as before" || no "unique capture → exit $rc" "$out"
[ -z "$(ls "$H/.claude/identities" | grep '#')" ] && ok "no email#org folder appears for a unique email" || no "a keyed folder appeared" "$(ls "$H/.claude/identities")"
cmp -s "$BASE/before.json" "$H/.aios/accounts.json" && ok "accounts.json is byte-for-byte unchanged" || no "accounts.json was rewritten" "$(cat "$H/.aios/accounts.json")"
has "the state file is keyed by the email" "\"$U\"" "$(cat "$H/.aios/accounts-state.json" 2>/dev/null)"
hasnt "no token in the output" "at-u" "$out"

echo "-- 3. a pair is captured and switched by its own key --"
sandbox; pair
seat "$E" "$W" w
out=$(sw --capture 2>&1); rc=$?
[ "$rc" = 0 ] && has "the company login is saved as $E#$W" "rt-w" "$(saved "$E#$W")" || no "capture W → exit $rc" "$out"
seat "$E" "$P" p
out=$(sw --capture 2>&1); rc=$?
[ "$rc" = 0 ] && has "the personal login is saved as $E#$P" "rt-p" "$(saved "$E#$P")" || no "capture P → exit $rc" "$out"
has "the company identity was not overwritten" "rt-w" "$(saved "$E#$W")"
[ ! -e "$H/.claude/identities/$E" ] && ok "nothing is saved under the bare email" || no "a bare-email identity appeared" "$(ls "$H/.claude/identities")"
hasnt "no token in the output" "at-p" "$out"
out=$(sw work 2>&1); rc=$?
[ "$rc" = 0 ] && has "switching to the alias installs the company credential" "rt-w" "$(live)" || no "switch work → exit $rc" "$out"
has "and the company organization in .claude.json" "$W" "$(cat "$H/.claude.json")"
has "the outgoing personal login was saved under its own key" "rt-p" "$(saved "$E#$P")"
has "whoami names the key" "$E#$W" "$(env_run bash "$SH" whoami 2>&1)"
has "whoami prints the organization" "organization $W" "$(env_run bash "$SH" whoami 2>&1)"
out=$(sw "$E" 2>&1); rc=$?
[ "$rc" != 0 ] && has "switching by the shared email is refused" "rt-w" "$(live)" || no "switch by shared email → exit $rc" "$out"
out=$(sw personal 2>&1); rc=$?
[ "$rc" = 0 ] && has "switching to personal installs the personal credential" "rt-p" "$(live)" || no "switch personal → exit $rc" "$out"
has "the swap log names keys" "\"to\": \"$E#$P\"" "$(tail -1 "$H/.claude/swap-log.jsonl" 2>/dev/null)"
w=$(env_run $PY -c 'import sys; sys.path.insert(0, sys.argv[1]); import _watch; print(_watch._read_active_email())' "$DIR" 2>&1)
[ "$w" = "$E#$P" ] && ok "the watcher reads the seat as $E#$P" || no "watcher seat" "$w"
: > "$H/.claude/watch-tick"   # no background watcher from the cache writer
printf '{"rate_limits":{"five_hour":{"used_percentage":3},"seven_day":{"used_percentage":4}}}' | env_run $PY "$DIR/_cache.py"
has "the rate-limit cache names the key" "\"$E#$P\"" "$(cat "$H/.claude/rate-limit-cache.json" 2>/dev/null)"
lbl=$(env_run $PY -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("cm", sys.argv[1]); m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m); print(m.get_account_display())' "$DIR/context-monitor.py" 2>&1)
has "the statusline shows the alias" "personal" "$lbl"
avail=$(sw --availability 2>&1)
has "availability lists the company row by key" "\"email\": \"$E#$W\"" "$avail"
has "availability lists the personal row by key" "\"email\": \"$E#$P\"" "$avail"

echo "-- 4. a login to an organization the list does not name gets a key of its own --"
seat "$E" "$Q" q
[ "$(acc seat "$H/.claude.json")" = "$E#$Q" ] && ok "its key is $E#$Q" || no "unlisted org key" "$(acc seat "$H/.claude.json" 2>&1)"
has "whoami says how to add it with its org" "--add $E --org $Q" "$(env_run bash "$SH" whoami 2>&1)"
seat "$E" - n
[ -z "$(acc seat "$H/.claude.json")" ] && ok "with no organizationUuid it names no account" || no "guessed a key without an org" "$(acc seat "$H/.claude.json")"
out=$(sw --capture 2>&1); rc=$?
[ "$rc" != 0 ] && ok "and --capture refuses it" || no "captured a pair login with no org" "$out"

echo "-- 5. one organization's login is never saved under the other's identity --"
sandbox
list_file "{\"version\":1,\"accounts\":[{\"email\":\"$U\"},{\"email\":\"$B\"}]}"
seat "$U" "$W" w; sw --capture >/dev/null 2>&1
seat "$U" "$P" p
out=$(sw --capture 2>&1); rc=$?
[ "$rc" != 0 ] && ok "--capture of the other organization under a unique email is refused (exit $rc)" || no "it overwrote the saved organization" "$out"
has "the saved company credential is intact" "rt-w" "$(saved "$U")"
has "the refusal names both organizations" "$W" "$out"
has "and points at the README" "Two accounts with one email" "$out"
# An isolated config dir: the clash is with the identity saved in the default dir.
mkdir -p "$H/iso"; cp "$H/.claude.json" "$H/iso/.claude.json"; cp "$H/live.json" "$H/iso/.credentials.json"
out=$(env_run env CLAUDE_CONFIG_DIR="$H/iso" bash "$SH" switch --capture 2>&1); rc=$?
[ "$rc" != 0 ] && [ ! -e "$H/iso/identities/$U/keychain.json" ] && ok "an isolated capture is refused too, before anything is saved" || no "isolated capture → exit $rc" "$out"
# A rotation leaving the seat does not stop, and does not overwrite either.
seat "$B" - b; sw --capture >/dev/null 2>&1
seat "$U" "$P" p
out=$(sw "$B" 2>&1); rc=$?
[ "$rc" = 0 ] && has "a rotation away still switches" "rt-b" "$(live)" || no "rotation away → exit $rc" "$out"
has "and leaves the saved identity as it is" "rt-w" "$(saved "$U")"
has "with a warning" "organization" "$out"

echo "-- 6. a saved identity is only restored as the organization its key names --"
sandbox; pair
seat "$E" "$W" w; sw --capture >/dev/null 2>&1
seat "$E" "$P" p; sw --capture >/dev/null 2>&1
seat "$B" - b; sw --capture >/dev/null 2>&1
$PY -c 'import json,sys; p=sys.argv[1]; a=json.load(open(p)); a["organizationUuid"]=sys.argv[2]; json.dump(a, open(p,"w"))' \
  "$H/.claude/identities/$E#$W/oauthAccount.json" "$P"
out=$(sw work 2>&1); rc=$?
[ "$rc" != 0 ] && has "a work identity holding the personal organization is refused; the seat stays" "rt-b" "$(live)" || no "restored a mismatched identity → exit $rc" "$out"

echo "-- 7. --add with --org --"
sandbox
list_file "{\"version\":1,\"accounts\":[{\"email\":\"$E\",\"org\":\"$W\",\"alias\":\"work\"}]}"
seat "$B" - b
out=$(sw --add "$E" 2>&1); rc=$?
[ "$rc" != 0 ] && ok "adding the email again without --org is refused" || no "added a duplicate email" "$out"
out=$(sw --add "$E" --org "$P" --alias personal 2>&1); rc=$?
[ "$rc" = 0 ] && ok "adding it with --org is accepted" || no "--add --org → exit $rc" "$out"
has "the entry carries the org" "\"org\": \"$P\"" "$(cat "$H/.aios/accounts.json")"
has "the rotation shows both keys" "$E#$W > $E#$P" "$out"

printf '\n  %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
