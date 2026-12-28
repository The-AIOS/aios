#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# SETUP.md offers the AIOS App, once, to someone who arrives from a terminal
#
# WHY THIS EXISTS
# The site and its llms.txt lead with the App, but SETUP.md, the file a session
# actually follows, set up every terminal arrival the terminal way and never said the
# App existed as the simpler path. (#280)
#
# WHAT IT HOLDS (in the terminal branch of the execution sequence's step 1)
#   * the offer comes BEFORE any prerequisite check
#   * choosing the App gives the releases link and stops before cloning
#   * it is one offer, and it says the door stays open
#   * README and START-HERE describe the same first move
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }
BR=$(awk '/\*\*Arrived through a terminal\*\*/{f=1} f&&/What the App does NOT do/{exit} f' SETUP.md)
printf '%s' "$BR" | head -1 | grep 'before any prerequisite check, make one offer' >/dev/null && ok "the terminal branch opens with the offer" || no "the terminal branch opens with the offer"
printf '%s' "$BR" | grep 'aios-app/releases/latest' >/dev/null && ok "choosing the App gives the latest release" || no "choosing the App gives the latest release"
printf '%s' "$BR" | grep 'stop here, before cloning' >/dev/null && ok "choosing the App stops before cloning" || no "choosing the App stops before cloning"
printf '%s' "$BR" | grep 'It is one offer' >/dev/null && ok "it is asked once" || no "it is asked once"
printf '%s' "$BR" | grep 'instead of cloning again' >/dev/null && ok "it says the App can be added later, reusing ~/aios" || no "it says the App can be added later"
printf '%s' "$BR" | grep 'recommend the App over the IDE' >/dev/null && ok "the terminal path still recommends the App as the surface" || no "the terminal path recommends the App as the surface"
# The Claude app's branch: the same offer, never "here in the terminal"; the button beside /add-dir; `claude` checked first.
CA=$(awk '/\*\*Arrived through the Claude app\*\*/{f=1} f&&/\*\*Arrived through a terminal\*\*/{exit} f' SETUP.md)
printf '%s' "$CA" | grep 'the same one offer, before any prerequisite check' >/dev/null && ok "someone in the Claude app gets the same offer first" || no "no Claude app branch with the offer"
[ -n "$CA" ] && ! printf '%s' "$CA" | grep -i 'here in the terminal' >/dev/null && ok "and is never told they are in a terminal" || no "the Claude app branch says terminal"
printf '%s' "$CA" | grep 'restart the Claude app instead' >/dev/null && ok "restarting the app stands in for a new terminal" || no "the Claude app branch does not say restart the app"
grep -q 'choose \*\*Add folder\*\*' SETUP.md && ok "the app's Add folder button is given beside /add-dir" || no "no Add folder beside /add-dir"
awk '/^5\. \*\*Register the AIOS plugin/{f=1;next} f&&/^6\. /{exit} f' SETUP.md | head -1 | grep 'First check that the `claude` command answers' >/dev/null && ok "the plugin step first checks that claude answers" || no "the plugin step does not check for claude"
# The check itself, taken from SETUP.md and run in a scratch HOME: claude on the PATH, only in ~/.local/bin, nowhere.
STEP=$(awk '/^5\. \*\*Register the AIOS plugin/{f=1;next} f&&/^6\. /{exit} f' SETUP.md | head -1)
CHECK=$(printf '%s' "$STEP" | sed -n 's/.*silently: `\([^`]*\)`.*/\1/p')
T=$(mktemp -d "${TMPDIR:-/tmp}/offer.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/none" "$T/only/.local/bin" "$T/bin"
printf '#!/bin/sh\necho "ran $*"\n' > "$T/only/.local/bin/claude"; cp "$T/only/.local/bin/claude" "$T/bin/claude"; chmod +x "$T/only/.local/bin/claude" "$T/bin/claude"
run(){ env -i HOME="$1" PATH="$2" /bin/sh -c "$3" 2>/dev/null; }
[ "$(run "$T/none" "$T/bin:/usr/bin:/bin" "$CHECK")" = "$T/bin/claude" ] && ok "the check finds claude on the PATH" || no "the check misses claude on the PATH" 
[ "$(run "$T/only" /usr/bin:/bin "$CHECK")" = "$T/only/.local/bin/claude" ] && ! run "$T/only" /usr/bin:/bin 'claude plugin list' >/dev/null && [ "$(run "$T/only" /usr/bin:/bin '~/.local/bin/claude plugin list')" = "ran plugin list" ] \
  && ok "claude only in ~/.local/bin: the check gives the full path, and only the full path runs" || no "claude only in ~/.local/bin is not handled"
[ -n "$CHECK" ] && [ -z "$(run "$T/none" /usr/bin:/bin "$CHECK")" ] && ok "no claude anywhere: the check finds nothing" || no "the check found a claude that is not there"
printf '%s' "$STEP" | grep 'use that full path in both plugin commands' >/dev/null && ok "the step says to use that full path" || no "the step does not say to use the full path"
printf '%s' "$STEP" | grep 'take nothing else from what the installer prints' >/dev/null && ok "the PATH change is named, and nothing else is taken from the installer's output" || no "the step follows the installer's output"
grep -q 'Claude first offers the \[AIOS App\]' README.md && ok "README describes the same first move" || no "README describes the same first move"
grep -q 'Offers the AIOS App once' START-HERE.md && ok "START-HERE describes the same first move" || no "START-HERE describes the same first move"
printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
