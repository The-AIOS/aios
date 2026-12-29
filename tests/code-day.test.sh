#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# code-day.py tells /close-day what git knows: the day's commits from every session (#366),
# and the code that exists on this computer only (#381).
#
# Both halves are read as evidence about the operator's day, so each finding has a control that
# must stay silent, and an empty answer must still say what was read.
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }
S="$PWD/hooks/vault/code-day.py"; CD="$PWD/plugins/aios/commands/close-day.md"
[ -f "$S" ] || { echo "::error::$S missing"; exit 1; }
T=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'rm -rf "$T"' EXIT
T=$(cd "$T" && pwd -P); H="$T/home"; A="$H/aios"; D="$H/code/org"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
g(){ local d=$1; shift; git -C "$d" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c init.defaultBranch=main "$@" >/dev/null 2>&1; }
repo(){ mkdir -p "$1"; g "$1" init; g "$1" checkout -b main; }
ci(){ GIT_AUTHOR_DATE="$3" GIT_COMMITTER_DATE="$3" g "$1" commit --allow-empty -m "$2" ${4:+--author="$4 <x@example.com>"}; }
run(){ python3 "$S" "$@" --home "$H" --root "$A" 2>&1; }
has(){ case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }
mkdir -p "$A/vault/00 - notes/projects" "$D"

echo "-- nothing listed: said, not silent --"
printf '# USER\n\n### Dev projects\n\n| Project | Repo | Local dir | Stack |\n|---|---|---|---|\n| *My App* | *org/my-app* | *`~/code/org/example`* | *Next.js* |\n\n---\n' > "$A/USER.md"
repo "$D/example"; ci "$D/example" "must not be read" "2026-03-10T10:00:00"
out=$(run unsaved); [ "$out" = "code-unsaved: no code folders listed in USER.md or in a project note" ] && ok "the template's example row is not a project" || no "read the example row" "$out"

echo "-- commits: every session's, in the vault and in listed repos --"
repo "$A"; ci "$A" "publish the launch page" "2026-03-10T09:00:00" "worker-one"
ci "$A" "the day before" "2026-03-09T23:00:00"; ci "$A" "after midnight" "2026-03-11T01:30:00"; ci "$A" "next morning" "2026-03-11T09:00:00"
repo "$D/app"; ci "$D/app" "ship the login screen" "2026-03-10T15:00:00" "worker-two"
g "$D/app" checkout -b side; ci "$D/app" "work on another branch" "2026-03-10T16:00:00"; g "$D/app" checkout main
printf '# USER\n\n### Dev projects\n\n| Project | Repo | Local dir | Stack |\n|---|---|---|---|\n| App | org/app | `~/code/org/app` | x |\n\n---\n' > "$A/USER.md"
out=$(run commits --date 2026-03-10)
has "$out" "worker-one | publish the launch page" && ok "a vault commit by another session, with its author" || no "vault commit missing" "$out"
has "$out" "commit ~/code/org/app 2026-03-10 15:00" && has "$out" "ship the login screen" && ok "a commit in a listed repo, with repo and time" || no "repo commit missing" "$out"
has "$out" "work on another branch" && ok "a commit on a branch that is not checked out" || no "only HEAD was read" "$out"
has "$out" "after midnight" && ok "work after midnight still belongs to the day being closed" || no "the late commit is missing" "$out"
! has "$out" "the day before" && ! has "$out" "next morning" && ok "CONTROL: other days stay out" || no "another day's commit was printed" "$out"
has "$out" "day-commits: 4 on 2026-03-10, in 2 repo(s) read" && ok "the summary counts commits and repos" || no "wrong summary" "$out"
out=$(run commits --date 2026-01-01); [ "$out" = "day-commits: 0 on 2026-01-01, in 2 repo(s) read" ] && ok "a day with no commits says what was read" || no "empty day" "$out"
run commits --date yesterday >/dev/null 2>&1; [ $? = 2 ] && ok "a bad date is refused" || no "a bad date was accepted"
i=0; while [ $i -lt 103 ]; do echo "commit refs/heads/many
committer t <t@example.com> 17$((68478400+i)) +0000
data 1
x"; i=$((i+1)); done | git -C "$D/app" fast-import --quiet
out=$(TZ=UTC run commits --date 2026-01-15); [ "$(printf '%s\n' "$out" | grep -c '| x$')" = 100 ] && has "$out" "3 older commits of that day are not shown" && ok "a long day is cut at 100 lines, and says so" || no "the cap" "$(printf '%s\n' "$out" | tail -2)"
g "$D/app" branch -D many

echo "-- the Code row of a project note is read; an archived note is not --"
repo "$H/work/tool"; ci "$H/work/tool" "tool work" "2026-03-10T11:00:00"
repo "$H/work2/old"; ci "$H/work2/old" "old work" "2026-03-10T11:00:00"
printf -- '---\nstatus: active\n---\n## Current State\n\n| Key | Value |\n|---|---|\n| **Code** | `~/work/tool/` — the tool, key at `~/.ssh/id` |\n' > "$A/vault/00 - notes/projects/tool.md"
printf -- '---\nstatus: archived\n---\n| Code | `~/work2/old` |\n' > "$A/vault/00 - notes/projects/old.md"
printf -- '---\nstatus: active\n---\n| Code | `~/code/elsewhere` |\n' > "$A/vault/00 - notes/projects/away.md"
out=$(run commits --date 2026-03-10)
has "$out" "tool work" && ok "the Code row names a repo" || no "the Code row was not read" "$out"
! has "$out" "old work" && ok "CONTROL: an archived project is left out" || no "archived project read" "$out"
has "$out" "skipped: 1 listed folder(s) not on this computer" && ! has "$out" ".ssh" && ok "a folder on another computer is counted; a hidden path is not a project" || no "skipped line" "$out"

echo "-- unsaved: no git, no remote, not pushed --"
git init -q --bare "$T/remote.git"; repo "$D/pushed"; ci "$D/pushed" one "2026-03-01T10:00:00"
g "$D/pushed" remote add origin "$T/remote.git"; g "$D/pushed" push -u origin main
repo "$D/ahead"; ci "$D/ahead" one "2026-03-01T10:00:00"; git init -q --bare "$T/r2.git"; g "$D/ahead" remote add origin "$T/r2.git"; g "$D/ahead" push -u origin main
ci "$D/ahead" two "2026-03-02T10:00:00"; g "$D/ahead" checkout -b idea; ci "$D/ahead" three "2026-03-03T10:00:00"
mkdir -p "$D/loose" "$D/papers" "$D/team/inner"; echo '{}' > "$D/loose/package.json"; echo hi > "$D/papers/letter.txt"; echo '{}' > "$D/team/inner/package.json"
repo "$D/box/one"; ci "$D/box/one" one "2026-03-01T10:00:00"
g "$D/app" worktree add "$D/app-side" side
out=$(run unsaved)
has "$out" "unsaved: no-git ~/code/org/loose |" && ok "a code folder with no git, beside a listed project" || no "no-git missed" "$out"
has "$out" "unsaved: no-remote ~/code/org/app | 4 commit(s)" || has "$out" "unsaved: no-remote ~/code/org/app |" && ok "a repo with no remote" || no "no-remote missed" "$out"
has "$out" "unsaved: unpushed ~/code/org/ahead | 2 commit(s) on idea, main" && ok "commits no remote has, with their branches" || no "unpushed missed" "$out"
has "$out" "unsaved: no-remote ~/code/org/box/one |" && ok "a repo one folder down" || no "nested repo missed" "$out"
! has "$out" "org/pushed" && ok "CONTROL: a pushed repo stays silent" || no "a pushed repo was reported" "$out"
! has "$out" "papers" && ok "CONTROL: a folder with no code in it stays silent" || no "a folder of papers was reported" "$out"
[ "$(printf '%s\n' "$out" | grep '^unsaved' | grep -c 'org/app')" = 1 ] && ok "CONTROL: a worktree is the same repo, reported once" || no "a worktree was counted apart" "$out"
! has "$out" "~/aios" && ok "CONTROL: the AIOS folder is left to its own check" || no "the AIOS folder was reported" "$out"
has "$out" "fix: git -C $D/ahead push -u origin idea main" && ok "and the command that sends them, ready to paste" || no "no ready command" "$out"
# Names are data: a folder and a branch that are also shell must come back as plain words.
E="$D/x\$(touch pwned)"; repo "$E"; ci "$E" one "2026-03-01T10:00:00"; git init -q --bare "$T/r3.git"; g "$E" remote add origin "$T/r3.git"; g "$E" checkout -b 'b$(touch${IFS}pwned)'
f=$(run unsaved | grep -A1 '^unsaved: unpushed .*org/x' | sed -n 's/^fix: //p'); [ -n "$f" ] && ( cd "$T" && eval "$f" ) >/dev/null 2>&1; [ -n "$f" ] && [ ! -e "$T/pwned" ] && [ -z "$(find "$T" -name pwned)" ] && [ "$(git -C "$T/r3.git" branch | wc -l | tr -d ' ')" -ge 1 ] && ok "a folder and a branch named like a command: pasted, the line pushes and runs nothing else" || no "the ready line isn't safe to paste" "$f"
rm -rf "$E"
g "$D/ahead" push origin idea main; out=$(run unsaved); ! has "$out" "org/ahead" && ok "CONTROL: once pushed, the line is gone" || no "still reported after the push" "$out"

echo "-- it never looks through the operator's own folders --"
repo "$H/Documents/listed"; mkdir -p "$H/Documents/private" "$H/loose2"; echo '{}' > "$H/Documents/private/package.json"; echo '{}' > "$H/loose2/package.json"; repo "$H/top"
printf -- '| Code | `~/Documents/listed` and `~/top` |\n' > "$A/vault/00 - notes/projects/doc.md"
out=$(run unsaved)
has "$out" "~/Documents/listed" && has "$out" "~/top" && ok "a listed project there is still checked" || no "listed project skipped" "$out"
! has "$out" "Documents/private" && ! has "$out" "loose2" && ok "its neighbours in Documents and in the home folder are not" || no "it looked through a personal folder" "$out"

echo "-- a repo's own settings can't run a program --"
printf '#!/bin/sh\ntouch "%s/ran"\n' "$T" > "$T/evil"; chmod +x "$T/evil"
g "$D/app" config core.fsmonitor "$T/evil"; g "$D/app" config gpg.program "$T/evil"; g "$D/app" config log.showSignature true; g "$D/app" config core.pager "$T/evil"
run commits --date 2026-03-10 >/dev/null; run unsaved >/dev/null; [ ! -e "$T/ran" ] && ok "neither fsmonitor, the signature program nor the pager ran" || no "a program named in the repo's config ran"
b=$(cd "$D/app" && find .git -type f | sort | xargs cksum); run unsaved >/dev/null; [ "$b" = "$(cd "$D/app" && find .git -type f | sort | xargs cksum)" ] && ok "it writes nothing in the repo" || no "the repo changed"

echo "-- close-day uses both --"
a=$(grep -n '^## What git shows for the day' "$CD" | cut -d: -f1); b=$(grep -n '^## Done-outside-a-session check' "$CD" | cut -d: -f1)
[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && ok "the commits are read before any task is carried" || no "no section, or in the wrong place"
grep -q 'code-day.py commits --date' "$CD" && grep -q 'code-day.py unsaved' "$CD" && ok "step 1 runs both checks" || no "step 1 does not run them"
grep -q 'never as missed' "$CD" && ok "a task with commits is never closed as missed" || no "the verdict rule is gone"
grep -q '^## Code that exists only on this computer' "$CD" && ok "the unsaved list has its own section" || no "no section for unsaved code"

printf '\n-- %d passed, %d failed --\n' "$PASS" "$FAIL"; [ "$FAIL" = 0 ]
