#!/usr/bin/env bash
# tests/vault-catch-up.test.sh
#
# hooks/pipeline/vault-catch-up.sh (#677): two computers share one vault. Before an update reads the tracker,
# the one that is behind moves forward, and only when that is a plain fast-forward. Every other case leaves
# HEAD and every file as they were. Throwaway clones only, no network.
# Usage: bash tests/vault-catch-up.test.sh. Written for bash 3.2.
set -u
cd "$(dirname "$0")/.." || exit 1
R="$PWD"; PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
T="$(mktemp -d "${TMPDIR:-/tmp}/vcu.XXXXXX")" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
A="$T/a"; B="$T/b"
save(){ git -C "$1" add -A && git -C "$1" commit -qm "$2"; }
fresh(){ rm -rf "$A" "$B" "$T/r.git"; git init -q --bare -b main "$T/r.git"; git init -q -b main "$A"; echo "hash=old" > "$A/.aios-update"; echo one > "$A/note.md"; save "$A" start
  git -C "$A" remote add origin "$T/r.git"; git -C "$A" push -qu origin main; git clone -q "$T/r.git" "$B"; }
newer(){ echo "hash=new" > "$A/.aios-update"; echo two > "$A/ñ note.md"; save "$A" "the update"; git -C "$A" push -q; }
run(){ AIOS_VAULT="$B" AIOS_CATCH_UP_TRIES=2 bash "$R/hooks/pipeline/vault-catch-up.sh" 2>&1; }
sum(){ git -C "$B" rev-parse HEAD; git -C "$B" status --porcelain; cat "$B/.aios-update" "$B"/*.md; }
still(){ # still <what> <wanted start of the line>: that answer, and nothing moved
  local b o; b=$(sum); o=$(run); case "$o" in "vault-remote: $2"*) [ "$b" = "$(sum)" ] && ok "$1" || no "$1" "something moved: $o" ;; *) no "$1" "got: $o" ;; esac; }

fresh;                                   still "nothing newer: current" "current"
echo mine > "$B/b.md"; save "$B" mine;   still "its own work not pushed yet is fine" "current"
fresh; newer; o=$(run)
[ "$o" = "vault-remote: updated (1 commits)" ] && [ "$(cat "$B/.aios-update")" = "hash=new" ] && ok "behind: moved forward, and the tracker on disk is the new one" || no "not moved forward" "$o"
still "asked again: current" "current"
fresh; newer; echo draft > "$B/other.md"; o=$(run); [ "$(cat "$B/other.md")" = draft ] && [ "$(cat "$B/.aios-update")" = "hash=new" ] && ok "a note being written that isn't in the way stays as it is" || no "an unrelated edit blocked it" "$o"
fresh; newer; echo mine > "$B/b.md"; save "$B" mine; still "both have new work: stop" "diverged (1 here, 1 there)"
fresh; newer; echo "hash=edited" > "$B/.aios-update"; still "a changed file in the way: stop, and name it" "local-changes (.aios-update)"
fresh; newer; echo mine > "$B/ñ note.md"; still "a new file with the same name: stop, and name it" "local-changes (ñ note.md)"
fresh; newer; mkdir "$(git -C "$B" rev-parse --absolute-git-dir)/aios-commit.lock"; still "another session is saving: stop" "busy (another session"
[ -d "$B/.git/aios-commit.lock" ] && ok "and its lock is left alone" || no "removed somebody else's lock"
fresh; newer; git -C "$B" config merge.autoStash true; echo "hash=edited" > "$B/.aios-update"; still "with git's autostash on, an unsaved file in the way still stops it, untouched" "local-changes (.aios-update)"
# Right after its own fetch, another session fetches something else entirely into the same repository. A git in
# front of the real one makes that happen every time.
fresh; newer; git init -q -b main "$T/other"; echo x > "$T/other/x"; save "$T/other" other; real=$(command -v git); mkdir "$T/shim"
printf '#!/bin/sh\n"%s" "$@"; rc=$?\ncase " $* " in *" fetch "*) "%s" -C "%s" fetch -q "%s" main;; esac\nexit $rc\n' "$real" "$real" "$B" "$T/other" > "$T/shim/git"; chmod +x "$T/shim/git"
o=$(PATH="$T/shim:$PATH" run); [ "$o" = "vault-remote: updated (1 commits)" ] && [ "$(git -C "$B" rev-parse HEAD)" = "$(git -C "$A" rev-parse HEAD)" ] && ok "another session's fetch in between changes nothing: it follows the vault's own remote" || no "it followed somebody else's fetch" "$o"; rm -rf "$T/other" "$T/shim"
L="$B/.git/aios-commit.lock"
fresh; newer; mkdir "$L"; echo $$ > "$L/pid"; still "the process saving it is alive: stop" "busy (another session"
sh -c 'exit 0' & dead=$!; wait "$dead"
fresh; newer; mkdir "$L"; echo "$dead" > "$L/pid"; o=$(run); [ "$o" = "vault-remote: updated (1 commits)" ] && [ ! -e "$L" ] && [ ! -e "$L.reclaim" ] && ok "a save killed halfway left its lock: it is taken back" || no "a dead lock still stops the update" "$o"
fresh; newer; mkdir "$L" "$L.reclaim"; echo "$dead" > "$L/pid"; still "somebody else is taking it back: left to them" "busy (another session"; [ -d "$L" ] && [ -d "$L.reclaim" ] && ok "and neither lock is removed" || no "removed a lock somebody else was handling"
fresh; newer; : > "$B/.git/index.lock"; still "a lock git left: stop, and name the file" "git-lock ($B/.git/index.lock)"
fresh; newer; run >/dev/null; [ ! -e "$B/.git/aios-commit.lock" ] && ok "its own lock is gone afterwards" || no "left its lock behind"
fresh; newer; mv "$T/r.git" "$T/gone.git"; still "the remote can't be reached: not checked, go on" "unreachable ("; mv "$T/gone.git" "$T/r.git"
fresh; git -C "$B" remote set-url origin https://github.com/The-AIOS/aios.git; still "it follows the framework's own repo: never moved" "none (it follows the framework"
fresh; git -C "$B" remote remove origin; still "no remote" "none ("
fresh; git -C "$B" checkout -q --detach; still "no branch" "none ("
grep -vE '^[[:space:]]*#' "$R/hooks/pipeline/vault-catch-up.sh" | sed 's/--no-autostash//' | grep -E 'rebase|reset|stash|--force|checkout|push' >/dev/null && no "it holds a command that can lose work" || ok "no rebase, reset, stash, checkout or push anywhere in it"

D=plugins/aios/commands/update.md
s=$(grep -n 'vault-catch-up.sh' "$D" | head -1 | cut -d: -f1); c=$(grep -n '^### 1\. Clone' "$D" | cut -d: -f1); d=$(grep -n '^### 0\.5\. ' "$D" | cut -d: -f1)
[ -n "$s" ] && [ "$d" -lt "$s" ] && [ "$s" -lt "$c" ] && ok "/aios:update runs it after the defenses, before it reads the tracker" || no "the step is missing or in the wrong place"
printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"; [ "$FAIL" = 0 ]
