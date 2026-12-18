#!/usr/bin/env bash
# Regression test for the AIOS commit primitives — aios-commit, aios-note-append, secret-scan.
# Locks the correctness properties hand-verified when they were built so a future edit can't
# silently regress them (the --cached no-op bug is the canonical example: it only surfaced on a
# real, always-dirty vault, never on a clean dry-run). Canonical-only (not synced to operator
# vaults); run in CI by .github/workflows/validate.yml and manually via:  bash tests/aios-commit.test.sh
#
# NOTE on the secret-scan test: the fake token is assembled at RUNTIME from a split prefix, so no
# secret-shaped literal ever appears in this file — it won't trip GitHub push protection or
# aios-commit's own self-scan when THIS file is committed.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
AC="$ROOT/hooks/vault/aios-commit"
ANA="$ROOT/hooks/vault/aios-note-append"
SCAN="$ROOT/hooks/git/secret-scan.sh"
PASS=0; FAIL=0
ok(){ echo "  ✓ $1"; PASS=$((PASS+1)); }
no(){ echo "  ✗ $1"; FAIL=$((FAIL+1)); }

for f in "$AC" "$ANA" "$SCAN"; do [ -x "$f" ] || { echo "::error::missing/!exec: $f"; exit 1; }; done

newrepo(){ local d; d=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; git -C "$d" init -q; git -C "$d" config user.email t@t.io; git -C "$d" config user.name t; echo "$d"; }

echo "── aios-commit: refuses no-path (never -A) ──"
R=$(newrepo); ( cd "$R"; echo x>f; git add -A; git commit -qm init
  "$AC" -m "no path" --no-push >/dev/null 2>&1 && exit 1 || exit 0 ) && ok "errors with no path and no --vault" || no "should error with no path"
rm -rf "$R"

echo "── aios-commit: no-op guard fires with an unrelated dirty file (the --cached bug) ──"
R=$(newrepo); ( cd "$R"; echo v1>tracked; echo o>unrel; git add -A; git commit -qm init
  echo DIRTY>unrel; H0=$(git rev-parse HEAD)
  "$AC" -m "noop" --no-push -- tracked >/dev/null 2>&1
  [ "$H0" = "$(git rev-parse HEAD)" ] ) && ok "no commit when named path unchanged (dirty unrelated present)" || no "no-op guard failed → empty commit"
rm -rf "$R"

echo "── aios-commit: commits ONLY named paths, leaves unrelated dirty ──"
R=$(newrepo); ( cd "$R"; echo v1>tracked; echo o>unrel; git add -A; git commit -qm init
  echo v2>tracked; echo DIRTY>unrel
  "$AC" -m "scoped" --no-push -- tracked >/dev/null 2>&1
  n=$(git show --stat --format='' HEAD | grep -c '|')
  [ "$n" = "1" ] && git status --porcelain unrel | grep '^ M' >/dev/null ) && ok "scoped: 1 file committed, unrelated stays dirty" || no "scope leak"
rm -rf "$R"

echo "── aios-commit: repeated -m are joined as paragraphs, like git (#374) ──"
R=$(newrepo); ( cd "$R"; echo v1>tracked; git add -A; git commit -qm init
  echo v2>tracked
  CLAUDE_CODE_SESSION_ID= "$AC" -m "subject line" -m "Body paragraph." -m"Trailer: x" --no-push -- tracked >/dev/null 2>&1
  [ "$(git log -1 --format=%s)" = "subject line" ] \
    && [ "$(git log -1 --format=%B | sed '/^$/d' | tr '\n' '|')" = "subject line|Body paragraph.|Trailer: x|" ] \
    && git log -1 --format=%B | sed -n 2p | grep -qx '' ) && ok "three -m: subject, body and trailer all kept, blank line between" || no "a repeated -m was dropped or not separated"
rm -rf "$R"

echo "── aios-commit --vault: space-path committed, machine-local excluded ──"
R=$(newrepo); ( cd "$R"; mkdir -p "vault/00 - notes" .glass vault/.obsidian
  echo a>"vault/00 - notes/n.md"; echo b>.glass/state.json; echo c>vault/.obsidian/workspace.json; git add -A; git commit -qm init
  echo a2>>"vault/00 - notes/n.md"; echo b2>.glass/state.json; echo c2>vault/.obsidian/workspace.json
  "$AC" --vault -m "vault" --no-push >/dev/null 2>&1
  S=$(git show --stat --format='' HEAD)
  echo "$S" | grep "vault/00 - notes/n.md" >/dev/null && ! echo "$S" | grep "\.glass" >/dev/null && ! echo "$S" | grep "workspace.json" >/dev/null ) \
  && ok "--vault: space-path in, .glass + workspace.json out" || no "--vault scope wrong"
rm -rf "$R"

echo "── secret-scan: blocks a secret-shaped token ──"
R=$(newrepo); ( cd "$R"; P="sk-""ant-"; printf 'key = %s%s\n' "$P" "$(printf 'a%.0s' $(seq 30))" > leak.txt
  "$SCAN" leak.txt >/dev/null 2>&1 && exit 1 || exit 0 ) && ok "blocks a fake sk-ant- token" || no "missed a secret"
rm -rf "$R"

echo "── secret-scan: clean file passes ──"
R=$(newrepo); ( cd "$R"; echo "just prose, nothing secret" > clean.txt; "$SCAN" clean.txt >/dev/null 2>&1 ) && ok "clean file passes" || no "false positive on clean file"
rm -rf "$R"

echo "── aios-note-append: inserts the block BEFORE the marker ──"
R=$(newrepo); ( cd "$R"; printf 'top\n\n## Close of Day\nfooter\n' > note.md; git add -A; git commit -qm init
  printf '\n## Session A\nbody\n' > blk.md
  "$ANA" --note note.md --before "## Close of Day" -m "s" --no-push --block-file blk.md >/dev/null 2>&1
  awk '/## Session A/{s=NR} /## Close of Day/{c=NR} END{exit !(s>0 && c>0 && s<c)}' note.md ) \
  && ok "note-append inserts before the marker (ordered)" || no "note-append marker insert failed"
rm -rf "$R"

echo "── aios-note-append: appends at end when marker absent ──"
R=$(newrepo); ( cd "$R"; printf 'only a header\n' > note.md; git add -A; git commit -qm init
  printf '\n## Session B\nbody\n' > blk.md
  "$ANA" --note note.md --before "## Close of Day" -m "s" --no-push --block-file blk.md >/dev/null 2>&1
  tail -3 note.md | grep "## Session B" >/dev/null ) && ok "note-append falls back to end-append" || no "end-append failed"
rm -rf "$R"

# ─────────────────────────────────────────────────────────────────────────────
# Empty-array expansion class (#6). On bash 3.2 — the bash macOS ships at /bin/bash,
# and what `#!/usr/bin/env bash` resolves to on a stock Mac — `"${arr[@]}"` on an EMPTY
# array is an unbound variable under `set -u`, so the script ABORTS mid-operation.
# Both cases below aborted before the fix; neither was covered by the tests above,
# because every call there passes --no-push (so NOPUSH is never empty) and the CI
# `primitives` job runs on ubuntu/bash 5 (where the plain form is harmless).
# Run under the 3.2 lane in validate.yml, these are the regression guard for the class.
# ─────────────────────────────────────────────────────────────────────────────

echo "── aios-commit: ROOT commit, no HEAD yet (PARENTS empty) ──"
R=$(newrepo); ( cd "$R"; echo v1>f
  "$AC" -m "root" --no-push -- f >/dev/null 2>&1
  git rev-parse HEAD >/dev/null 2>&1 && git show --stat --format='' HEAD | grep 'f' >/dev/null ) \
  && ok "first commit in a fresh repo succeeds (empty PARENTS[@])" || no "root commit failed — PARENTS[@] unbound"
rm -rf "$R"

echo "── aios-note-append: default path, NO --no-push (NOPUSH empty — the /close-session path) ──"
R=$(newrepo); ( cd "$R"; printf 'top\n' > note.md; git add -A; git commit -qm init
  printf '\n## Session C\nbody\n' > blk.md
  H0=$(git rev-parse HEAD)
  # No remote configured: aios-commit commits, then defers the push. Assert HEAD ADVANCED and the
  # block is in the COMMITTED tree — not merely that note.md appears in the last commit, which the
  # init commit already satisfies (that weaker assertion passed against the unpatched hook, i.e. it
  # proved nothing). Pre-fix, the expansion aborts *after* the write and *before* the commit, so the
  # block is on disk but HEAD never moves — and the instinctive retry duplicates it.
  "$ANA" --note note.md -m "s" --block-file blk.md >/dev/null 2>&1
  [ "$H0" != "$(git rev-parse HEAD)" ] && git show HEAD:note.md | grep "## Session C" >/dev/null ) \
  && ok "note-append commits on the default push path (empty NOPUSH[@])" || no "note-append aborted — NOPUSH[@] unbound; block written to disk but never committed"
rm -rf "$R"

echo "── aios-commit --untrack: gitignore-an-already-tracked-path (the case git add cannot express) ──"
R=$(newrepo); ( cd "$R"; mkdir .glass; echo '{"f":14}' > .glass/shell.json; echo k > keep.txt
  git add -A; git commit -qm init
  # the real-world shape: file MODIFIED, then path IGNORED, with a sibling actor's staged work present
  echo '.glass/' > .gitignore; echo '{"f":15}' > .glass/shell.json
  echo sib > sibling.txt; git add sibling.txt
  # --no-push BEFORE `--`: everything after `--` is a pathspec (git convention), so a flag
  # placed there would be treated as a file and the staging step would fail.
  "$AC" -m "untrack" --no-push --untrack .glass -- .gitignore >/dev/null 2>&1
  # removal recorded · untrack STICKS in the real index · file survives on disk · sibling untouched
  [ "$(git ls-tree -r --name-only HEAD | grep -c '^\.glass/')" = 0 ] \
    && [ "$(git ls-files .glass/ | wc -l | tr -d ' ')" = 0 ] \
    && [ -f .glass/shell.json ] \
    && [ "$(git show --name-only --format= HEAD | grep -c sibling)" = 0 ] \
    && git ls-files --cached sibling.txt | grep . >/dev/null ) \
  && ok "--untrack: removal committed, sticks in the index, file kept on disk, sibling's staging preserved" \
  || no "--untrack broken (re-added by git add, or index not synced so the untrack won't stick, or sibling swept)"
rm -rf "$R"

echo "── aios-commit --untrack ONLY (no paths): must NOT degenerate into git add -A ──"
R=$(newrepo); ( cd "$R"; echo t > tracked.txt; git add tracked.txt; git commit -qm init
  echo s1 > stray1.txt; echo s2 > stray2.txt            # must never be swept
  "$AC" -m "untrack only" --untrack tracked.txt --no-push >/dev/null 2>&1
  [ "$(git show --name-only --format= HEAD | grep -c stray)" = 0 ] \
    && [ "$(git show --name-status --format= HEAD | tr -d ' \t\n')" = "Dtracked.txt" ] ) \
  && ok "--untrack-only commits just the removal; untracked strays not swept (empty-pathspec guard holds)" \
  || no "--untrack-only swept the tree — `git add --all --` with no pathspec stages EVERYTHING"
rm -rf "$R"

# core.fileMode=false (the Git for Windows default) makes `git add` record every NEW file as
# 100644, so /aios:update committed canonical's 755 scripts non-executable and every Linux/macOS
# clone of that vault inherited them. --exec carries the intended mode. Simulated on any OS by
# setting the flag, with the file deliberately 644 on disk (what git sees on Windows).
echo "── aios-commit --exec: records 100755 on a core.fileMode=false checkout ──"
R=$(newrepo); ( cd "$R"; git config core.fileMode false; echo i > init.txt; git add -A; git commit -qm init
  printf '#!/bin/sh\necho hi\n' > tool; chmod 644 tool
  "$AC" -m "new script" --no-push --exec tool >/dev/null 2>&1
  [ "$(git ls-tree HEAD -- tool | cut -c1-6)" = 100755 ] \
    && [ "$(git ls-files -s -- tool | cut -c1-6)" = 100755 ] \
    && [ -z "$(git status --porcelain -- tool)" ] ) \
  && ok "--exec: new file committed 100755, real index agrees, status clean" \
  || no "--exec: new file landed 100644 in HEAD or the real index (or shows as modified)"
rm -rf "$R"

echo "── aios-commit --exec: repairs a 100644 already in HEAD (mode-only, content unchanged) ──"
R=$(newrepo); ( cd "$R"; git config core.fileMode false; printf '#!/bin/sh\n' > tool; chmod 644 tool
  git add tool; git commit -qm init; H0=$(git rev-parse HEAD)
  "$AC" -m "repair mode" --no-push --exec tool >/dev/null 2>&1
  [ "$H0" != "$(git rev-parse HEAD)" ] && [ "$(git ls-tree HEAD -- tool | cut -c1-6)" = 100755 ] \
    && [ "$(git diff --name-only HEAD~1 HEAD)" = tool ] && [ -z "$(git status --porcelain)" ] ) \
  && ok "--exec: mode-only repair commits (the no-op guard does not swallow it)" \
  || no "--exec: mode-only repair was skipped as a no-op or left the tree dirty"
rm -rf "$R"

# The real-index sync used ONE `git add --all -- <every path>` call. That form is all-or-nothing:
# a single pathspec matching nothing (the `git mv old new` case — caller passes both, `old` is
# gone from worktree AND index) exits 128 and stages NOTHING. The error was swallowed, so commit
# and push succeeded, HEAD held the new content, the index held the old, and `git status` showed
# `MM` forever — read as unpushed work that did not exist. Found on 3 live repos 2026-07-30.
echo "── aios-commit: index sync survives a pathspec that matches nothing (the git-mv MM bug) ──"
R=$(newrepo); ( cd "$R"; echo gpl > LICENSE; echo old > NOTICE; git add -A; git commit -qm init
  echo new > NOTICE                                        # modified, NOT staged
  git mv LICENSE LICENSE-TEMPLATE                           # 'LICENSE' now matches nothing
  "$AC" -m "renamed" --no-push -- NOTICE LICENSE LICENSE-TEMPLATE >/dev/null 2>&1
  # the commit must carry the new NOTICE *and* the real index must agree with HEAD afterwards
  git show HEAD:NOTICE 2>/dev/null | grep -x new >/dev/null \
    && [ -z "$(git diff --cached --name-only HEAD -- NOTICE LICENSE LICENSE-TEMPLATE)" ] \
    && [ -z "$(git status --porcelain -- NOTICE LICENSE-TEMPLATE)" ] ) \
  && ok "dead pathspec doesn't abort the sync: NOTICE committed AND index clean (no phantom MM)" \
  || no "index sync aborted on a non-matching pathspec — status will show phantom MM"
rm -rf "$R"

# Nothing inside this run can leave the index lagging without also breaking the commit: every
# mechanism that stops `git add` writing the index (read-only .git, unreadable file) equally stops
# the lock, the throwaway index, or update-ref (tried with `chmod -w .git`: the whole run fails).
# Another process CAN: a concurrent `git status` writing back an index it read before the sync.
# That case, its repair and the NOTE it falls through to are tested near the end of this file.
echo "── aios-commit: the sync verifies itself (assertion present, not just attempted) ──"
grep -q 'index still lags HEAD' "$AC" && grep -q 'git diff --cached -z --name-only HEAD' "$AC" \
  && ok "post-sync verification + operator-facing NOTE are wired into the hook" \
  || no "the stale-index verification was removed — silent staleness can return"

# The NOTE above reports the SYMPTOM (index lags HEAD for a committed path). It does
# not report the CAUSE, because the sync used to hide its own failure behind
# `2>/dev/null || true` — so "the add failed" and "the add worked" produced identical
# output. On 2026-08-27 a stale index entry was found for a committed path and the
# cause was unrecoverable; two hypotheses were tested and both falsified. Symptom and
# cause are different reports and both are worth having: the NOTE tells the operator
# what to clean, this tells whoever is debugging WHY it happened.
#
# Trigger: a stand-in `git` on PATH that fails ONLY the real-index `add --all` (no
# GIT_INDEX_FILE set), so the throwaway-index staging and the commit go through untouched and
# only the post-commit sync fails. This used to be triggered by a `git mv`, but that case was
# never a real failure — the old name is gone from worktree and index, nothing is left to sync —
# and the hook now skips it (tested below with the --vault rename). A stand-in makes the
# failure genuine and deterministic.
echo "── aios-commit: the sync reports its own failure, not just the resulting staleness ──"
R=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; SHIM=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; REALGIT=$(command -v git)
printf '#!/bin/sh\nif [ -z "$GIT_INDEX_FILE" ] && [ "$1" = add ] && [ "$2" = --all ]; then echo "fatal: simulated index write failure" >&2; exit 128; fi\nexec "%s" "$@"\n' "$REALGIT" > "$SHIM/git"; chmod +x "$SHIM/git"
( cd "$R" && git init -q . && git config user.email t@t && git config user.name t && git config commit.gpgsign false \
  && mkdir -p "00 - notes" && echo one > "00 - notes/a.md" && git add -A && git commit -qm init \
  && echo two > "00 - notes/a.md" ) >/dev/null 2>&1
OUT=$( cd "$R" && PATH="$SHIM:$PATH" "$AC" --no-push -m "edit" -- "00 - notes/a.md" 2>&1 )
rm -rf "$SHIM"
case "$OUT" in
  *"post-commit index sync failed"*) ok "a failed post-commit index sync names itself" ;;
  *) no "the index sync failed silently" "an unrecorded cause is why the 2026-08-27 staleness is unexplainable" ;;
esac
( cd "$R" && [ "$(git show HEAD:"00 - notes/a.md" 2>/dev/null)" = "two" ] ) \
  && ok "the commit still lands despite a sync warning (non-fatal by design)" \
  || no "a sync warning broke the commit" "cosmetic staleness must never fail work that is already committed"
rm -rf "$R"

# ─────────────────────────────────────────────────────────────────────────────
# Lock-failure CLASSIFICATION. `mkdir` fails for two unrelated reasons and the
# loop used to treat both as contention: an unwritable $GIT_DIR (sandboxed Bash
# tool, read-only checkout) spun 600×0.1s and then died "lock timeout (held by
# pid ?)" — blaming a process that never existed and sending the operator to
# hunt it. The `?` was the tell: there was no lock, so no pid to read.
#
# Tested by OBSERVATION, not by chmod: `chmod a-w` is a no-op against NTFS ACLs
# in Git Bash, so a permission-based test would silently pass on Windows without
# exercising anything. A regular FILE squatting on the lock path reproduces the
# same class identically on all three platforms — mkdir fails EEXIST, `[ -d ]`
# is false, so the lock is unobservable exactly as in the unwritable case.
# ─────────────────────────────────────────────────────────────────────────────

echo "── aios-commit: unusable lock path fails FAST with the real cause (not 'held by pid ?') ──"
R=$(newrepo); ( cd "$R"; echo v1>f; git add -A; git commit -qm init; echo v2>f
  G=$(git rev-parse --absolute-git-dir); : > "$G/aios-commit.lock"   # a FILE, not a dir
  S=$(date +%s)
  OUT=$("$AC" -m "unusable lock" --no-push -- f 2>&1); E=$(date +%s)
  # fast (well under the 60s spin) AND names the real cause, never a phantom pid
  [ $((E-S)) -lt 20 ] && echo "$OUT" | grep "NOT contention" >/dev/null && ! echo "$OUT" | grep "held by pid" >/dev/null ) \
  && ok "unusable lock path: fails <20s naming the real cause, no phantom pid" \
  || no "still spins to 'lock timeout (held by pid ?)' — classification regressed"
rm -rf "$R"

echo "── aios-commit: a LIVE holder is contention — must keep retrying, never early-die ──"
R=$(newrepo); ( cd "$R"; echo v1>f; git add -A; git commit -qm init; echo v2>f
  G=$(git rev-parse --absolute-git-dir); mkdir -p "$G/aios-commit.lock"
  sleep 600 & LIVE=$!; echo "$LIVE" > "$G/aios-commit.lock/pid"     # a real, running pid
  "$AC" -m "contended" --no-push -- f >/dev/null 2>&1 & AC_PID=$!
  sleep 3
  # still alive after 3s = it is patiently retrying. The early-die (~2s) must NOT
  # have fired: the lock was observed, so saw_lock pins it to the contention path.
  if kill -0 "$AC_PID" 2>/dev/null; then RES=0; else RES=1; fi
  kill "$AC_PID" "$LIVE" 2>/dev/null; wait "$AC_PID" "$LIVE" 2>/dev/null
  exit $RES ) \
  && ok "live holder: still retrying at 3s (sticky saw_lock prevents a false permission verdict)" \
  || no "early-die fired on genuine contention — the fix misclassifies a real lock"
rm -rf "$R"

echo "── aios-commit: dead holder still reclaimed (classification didn't break recovery) ──"
R=$(newrepo); ( cd "$R"; echo v1>f; git add -A; git commit -qm init; echo v2>f
  G=$(git rev-parse --absolute-git-dir); mkdir -p "$G/aios-commit.lock"
  D=$(sh -c 'echo $$')                       # a pid that has already exited
  echo "$D" > "$G/aios-commit.lock/pid"
  H0=$(git rev-parse HEAD)
  "$AC" -m "reclaim" --no-push -- f >/dev/null 2>&1
  [ "$H0" != "$(git rev-parse HEAD)" ] ) \
  && ok "dead holder reclaimed and the commit landed" || no "reclaim broken by the classification change"
rm -rf "$R"

# ── session-provenance trailer (added 2026-08-13) ────────────────────────────
# A vault is written by several Claude sessions at once and git cannot tell them
# apart (same author, same committer). Consumers asking "did *I* do this?" were
# forced to infer it from the commit SUBJECT — a convention, not a fact. This
# records it. Additive by design: no env var → no trailer, so a human at a
# terminal or an older Claude is unaffected.
R=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; ( cd "$R" && git init -q . && git config user.email t@t && git config user.name t \
  && git config commit.gpgsign false && echo x > a.md && git add a.md && git commit -qm base ) >/dev/null 2>&1

( cd "$R" && echo y > a.md && CLAUDE_CODE_SESSION_ID="sess-abc-123" "$AC" --no-push -m "feat: tagged" -- a.md >/dev/null 2>&1 \
  && git log -1 --format='%B' | grep '^AIOS-Session: sess-abc-123$' >/dev/null ) \
  && ok "session trailer written when CLAUDE_CODE_SESSION_ID is set" \
  || no "session trailer missing when the env var is set"

( cd "$R" && echo z > a.md && env -u CLAUDE_CODE_SESSION_ID "$AC" --no-push -m "feat: untagged" -- a.md >/dev/null 2>&1 \
  && ! git log -1 --format='%B' | grep 'AIOS-Session' >/dev/null ) \
  && ok "no session id → no trailer (additive, never required)" \
  || no "a trailer appeared with no session id — the change must be additive"

( cd "$R" && echo w > a.md && CLAUDE_CODE_SESSION_ID='bad
AIOS-Session: forged' "$AC" --no-push -m "feat: hostile" -- a.md >/dev/null 2>&1 \
  && ! git log -1 --format='%B' | grep 'AIOS-Session' >/dev/null ) \
  && ok "a session id with illegal characters is REJECTED, not injected" \
  || no "a multi-line session id forged a trailer line"
rm -rf "$R"

# ── --vault must not say "nothing" when two reads disagree (added 2026-08-14) ─────────
#
# THE STATE: the real index holds content that is neither HEAD's nor the working tree's. Then
# `git status` (index-based) reports the path as MM, while the sweep (`diff --name-only HEAD`,
# working-tree-based) truthfully finds nothing differing from HEAD. Both reads are correct and
# they contradict each other, and the old message — "no vault changes to commit" — asserted
# something stronger than it had measured. From outside, indistinguishable from a sweep whose
# pathspec cannot reach the file, which is exactly how an operator lost a session hunting a
# sweep bug that did not exist. The sweep was byte-identical across the versions involved.
#
# Reported as "the sweep misses tracked dotfiles"; re-measured as "the index was lying". The
# reporter could not reconstruct the state, so it is constructed here — deliberately, because a
# fix for a state nobody can reproduce is a fix nobody can verify.
R=$(mktemp -d "${TMPDIR:-/tmp}/ac-idx.XXXXXX") || { echo "cannot create a temp folder" >&2; exit 1; }
( cd "$R" && git init -q . && git config user.email t@t.io && git config user.name T \
  && git config commit.gpgsign false && mkdir -p vault && echo A > vault/n.md \
  && git add -A && git commit -qm base ) >/dev/null 2>&1

# Construct it: index=B, worktree back to A, HEAD=A.
( cd "$R" && echo B > vault/n.md && git add vault/n.md && echo A > vault/n.md ) >/dev/null 2>&1

( cd "$R" && [ "$(git status --porcelain -- vault/ | wc -l | tr -d ' ')" = "1" ] \
  && [ -z "$(git diff --name-only HEAD -- 'vault/')" ] ) \
  && ok "fixture: status sees 1 path the sweep truthfully does not (the state is real)" \
  || no "fixture did not build the desynced index — the assertions below prove nothing"

OUT=$( cd "$R" && "$AC" --vault --no-push -m "should not commit" 2>&1 )
printf '%s' "$OUT" | grep 'do not differ from HEAD' >/dev/null \
  && ok "--vault names the contradiction instead of claiming there is nothing" \
  || no "--vault printed a bare 'nothing to commit' over a state it could not explain: $OUT"
printf '%s' "$OUT" | grep 'git reset' >/dev/null \
  && ok "…and prescribes the remedy" || no "no remedy offered"
( cd "$R" && [ "$(git rev-list --count HEAD)" = "1" ] ) \
  && ok "…and commits nothing" || no "it committed something it should not have"

# The remedy must actually work, and must not eat the working tree.
( cd "$R" && git reset -q && [ -z "$(git status --porcelain -- vault/)" ] && [ "$(cat vault/n.md)" = "A" ] ) \
  && ok "the prescribed 'git reset' clears it and preserves the working tree" \
  || no "the advice in the message does not work — worse than no advice"
OUT=$( cd "$R" && "$AC" --vault --no-push -m "noop" 2>&1 )
printf '%s' "$OUT" | grep 'no vault changes to commit' >/dev/null \
  && ok "genuinely clean still prints the plain message" || no "clean case regressed: $OUT"

# CONTROL: machine-local noise is excluded by the sweep, so it must not trigger the warning —
# otherwise the two reads are taken over different path sets, which is its own mismatch.
( cd "$R" && mkdir -p vault/.obsidian && echo '{}' > vault/.obsidian/workspace.json \
  && git add -f vault/.obsidian/workspace.json && git commit -qm ws \
  && echo '{"a":1}' > vault/.obsidian/workspace.json && git add vault/.obsidian/workspace.json \
  && echo '{}' > vault/.obsidian/workspace.json ) >/dev/null 2>&1
OUT=$( cd "$R" && "$AC" --vault --no-push -m "noise" 2>&1 )
printf '%s' "$OUT" | grep 'no vault changes to commit' >/dev/null \
  && ok "a desynced EXCLUDED path does not trigger the warning (same scope both sides)" \
  || no "excluded machine-local noise raised the warning: $OUT"

# CONTROL: a real change must still commit — the guard sits on the empty-PATHS branch only.
( cd "$R" && git reset -q && echo C > vault/n.md \
  && "$AC" --vault --no-push -m "real" >/dev/null 2>&1 \
  && [ "$(git show HEAD:vault/n.md)" = "C" ] ) \
  && ok "a real change still commits normally" || no "the normal --vault path regressed"
rm -rf "$R"

# ─────────────────────────────────────────────────────────────────────────────
# --vault after a rename. With rename detection on (git diff's default), a rename already staged
# in the real index listed only the NEW name, so the commit added it and never removed the old
# one: both names landed in HEAD. A plain `mv` (nothing staged) listed both and was fine, which
# is why this hid. Checked against the hook at a pinned pre-change commit, skipped when absent.
echo "── aios-commit --vault: a staged rename commits as a rename, not a copy ──"
h5(){ # $1 hook · $2 "git mv" or "mv" → the vault paths in HEAD
  local r; r=$(newrepo)
  ( cd "$r" && mkdir vault && echo hello > vault/a.md && git add vault && git commit -qm init \
    && $2 vault/a.md vault/b.md \
    && CLAUDE_CODE_SESSION_ID= "$1" --vault --no-push -m rename >/dev/null 2>&1 )
  git -C "$r" ls-tree -r --name-only HEAD -- vault | tr '\n' ' '; rm -rf "$r"
}
[ "$(h5 "$AC" "git mv")" = "vault/b.md " ] && ok "git mv then --vault → HEAD holds only the new name" \
  || no "git mv then --vault → HEAD holds [$(h5 "$AC" "git mv")]"
[ "$(h5 "$AC" mv)" = "vault/b.md " ] && ok "plain mv then --vault → HEAD holds only the new name" \
  || no "plain mv then --vault → HEAD holds [$(h5 "$AC" mv)]"
# …and says nothing false about it. The old name is gone from both the working tree and the real
# index, so a per-path `git add` on it fails; that used to print "post-commit index sync failed"
# after every rename, on a commit that had succeeded with a clean status.
h5w(){ # $1 hook → "<stderr WARNING count>:<git status line count>"
  local r e; r=$(newrepo)
  e=$( cd "$r" && mkdir vault && echo hello > vault/a.md && git add vault && git commit -qm init \
    && git mv vault/a.md vault/b.md && CLAUDE_CODE_SESSION_ID= "$1" --vault --no-push -m rename 2>&1 >/dev/null )
  printf '%s:%s' "$(printf '%s' "$e" | grep -c 'WARNING')" "$(git -C "$r" status --porcelain | grep -c .)"; rm -rf "$r"
}
[ "$(h5w "$AC")" = "0:0" ] && ok "git mv then --vault → no warning, clean status" || no "git mv then --vault → warning:status = $(h5w "$AC")" "a false sync warning on a successful commit"
H5W=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; mkdir -p "$H5W/git"; cp "$ROOT/hooks/git/secret-scan.sh" "$H5W/git/"
mkdir -p "$H5W/vault"; sed '/the old half of a staged/,/^    fi$/d' "$AC" > "$H5W/vault/aios-commit"; chmod +x "$H5W/vault/aios-commit"
case "$(h5w "$H5W/vault/aios-commit")" in 0:*) no "control: without the skip the warning did not return" "the check above proves nothing";; *) ok "control: without the skip, the false warning returns";; esac
rm -rf "$H5W"
H5_PIN=a1bdd93a25a85749df66db0a94a8ea4701fbefc7
H5_OLD=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; mkdir -p "$H5_OLD/git"
if git -C "$ROOT" cat-file -e "$H5_PIN:hooks/aios-commit" 2>/dev/null \
   && git -C "$ROOT" show "$H5_PIN:hooks/aios-commit" > "$H5_OLD/aios-commit" \
   && git -C "$ROOT" show "$H5_PIN:hooks/git/secret-scan.sh" > "$H5_OLD/git/secret-scan.sh" \
   && ! cmp -s "$H5_OLD/aios-commit" "$AC"; then
  chmod +x "$H5_OLD/aios-commit" "$H5_OLD/git/secret-scan.sh"
  [ "$(h5 "$H5_OLD/aios-commit" "git mv")" = "vault/a.md vault/b.md " ] \
    && ok "OLD: git mv then --vault left both names in HEAD (the defect, reproduced)" \
    || no "OLD: did not reproduce — HEAD holds [$(h5 "$H5_OLD/aios-commit" "git mv")]"
  # A vault that already has the duplicate heals on its next --vault commit: the old file is
  # gone from disk, and the sweep now reports it as a deletion.
  R=$(newrepo)
  ( cd "$R" && mkdir vault && echo hello > vault/a.md && git add vault && git commit -qm init \
    && git mv vault/a.md vault/b.md \
    && CLAUDE_CODE_SESSION_ID= "$H5_OLD/aios-commit" --vault --no-push -m old >/dev/null 2>&1 \
    && CLAUDE_CODE_SESSION_ID= "$AC" --vault --no-push -m heal >/dev/null 2>&1 )
  [ "$(git -C "$R" ls-tree -r --name-only HEAD -- vault | tr '\n' ' ')" = "vault/b.md " ] \
    && ok "a duplicate left by the old sweep is removed by the next --vault commit" \
    || no "the leftover old name survived the next --vault commit"
  rm -rf "$R"
else
  echo "  - SKIP old-hook reproduction: $H5_PIN not present or identical"
fi
rm -rf "$H5_OLD"

echo "── --vault sweeps the operator's USER.md and INTENT.md, never framework files (#223) ──"
# Both live at the repo root, outside vault/, but they are the operator's own files and the docs
# treat them as vault content. Before, a session that edited only INTENT.md heard "no vault
# changes to commit" and left it dirty.
R=$(newrepo); mkdir -p "$R/vault"; echo n > "$R/vault/n.md"; for f in USER.md INTENT.md SETUP.md; do echo 0 > "$R/$f"; done
git -C "$R" add -A; git -C "$R" commit -qm init
echo 1 > "$R/INTENT.md"
( cd "$R" && "$AC" --vault -m "intent only" --no-push ) >/dev/null 2>&1
[ "$(git -C "$R" log -1 --format=%s)" = "intent only" ] && [ -z "$(git -C "$R" status --porcelain -- INTENT.md)" ] \
  && ok "--vault commits INTENT.md when it is the only change" || no "--vault left INTENT.md uncommitted"
echo 2 > "$R/vault/n.md"; echo 2 > "$R/USER.md"; echo 2 > "$R/SETUP.md"
( cd "$R" && "$AC" --vault -m "user and note" --no-push ) >/dev/null 2>&1
CH=$(git -C "$R" show --name-only --format= HEAD | sort | tr '\n' ' ')
[ "$CH" = "USER.md vault/n.md " ] && git -C "$R" status --porcelain -- SETUP.md | grep . >/dev/null \
  && ok "--vault sweeps USER.md with the vault, and a dirty framework file (SETUP.md) is left alone" \
  || no "--vault scope wrong for root files: committed [$CH]"
rm -rf "$R"

echo "── no git identity: the commit lands and says whose name it went out under (#224) ──"
# With no user.email anywhere, git guesses one from the account and host, and nothing said so.
R=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }; git -C "$R" init -q; echo a > "$R/a.md"
OUT=$( cd "$R" && env -u GIT_AUTHOR_EMAIL -u EMAIL GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
       "$AC" -m "no identity" --no-push -- a.md 2>&1 >/dev/null )
# Whether git can then commit depends on the machine: macOS guesses user@host.local, while a host
# with no usable domain refuses ("Please tell me who you are"). Either way the warning came first.
printf '%s' "$OUT" | grep "no git identity is set" >/dev/null \
  && ok "an unset identity is named before the commit, whether git then guesses or refuses" || no "an unset identity went unmentioned" "$OUT"; rm -rf "$R"
R=$(newrepo); echo a > "$R/a.md"
OUT=$( cd "$R" && "$AC" -m "has identity" --no-push -- a.md 2>&1 >/dev/null )
printf '%s' "$OUT" | grep "no git identity" >/dev/null && no "control: a configured identity was warned about" \
  || ok "control: a configured identity is silent"; rm -rf "$R"

echo "── a leftover index.lock: the commit lands, and the warning names the lock (#232) ──"
# The commit uses a temp index, so a stale .git/index.lock never stops it; only the real-index
# sync after it fails. The old warning told the operator to run commands that also fail while
# the lock exists, and never said a lock was the cause.
R=$(newrepo); echo a > "$R/a.md"; git -C "$R" add a.md; git -C "$R" commit -qm init
: > "$R/.git/index.lock"; echo b > "$R/b.md"
( cd "$R" && "$AC" -m "add b" --no-push -- b.md ) >/dev/null 2>"$R/.err"
[ "$(git -C "$R" log -1 --format=%s)" = "add b" ] && git -C "$R" cat-file -e HEAD:b.md 2>/dev/null \
  && ok "the commit lands even with a leftover index.lock" || no "a leftover index.lock stopped the commit"
grep -q "index.lock" "$R/.err" && grep -q "remove it, then run: git reset -- b.md" "$R/.err" \
  && ok "the warning names the lock file and the order that works" \
  || { no "the warning does not name the lock or how to clear it"; sed 's/^/     /' "$R/.err" | head -4; }
rm -f "$R/.git/index.lock"; rm -rf "$R"

# A concurrent `git status` reads the real index before it takes the lock and writes its refreshed
# copy back afterwards, undoing every per-path sync `git add` that landed in between: committed
# deletions came back as `AD`. Measured with a real `git status` loop (200 paths: 5 and 8 lost;
# 0 with GIT_OPTIONAL_LOCKS=0). A real race is not deterministic, so a stand-in `git` replays it:
# it saves the real index just before one path's sync and writes that copy back right after a
# later path's sync, exactly what the racing status does. The `reset` it can disable and count
# is the repair under test.
race_shim(){ # $1 shim dir
  printf '#!/bin/sh\nREAL="%s"\nif [ -z "$GIT_INDEX_FILE" ]; then\n  case "$1" in\n    reset) [ -n "$SHIM_LOG" ] && echo reset >> "$SHIM_LOG"; [ -n "$SHIM_NOOP_RESET" ] && exit 0\n           if [ -n "$SHIM_LOCKED_ONCE" ] && [ ! -e "%s/locked" ]; then touch "%s/locked"; echo "fatal: Unable to create index.lock: File exists." >&2; exit 128; fi ;;\n    add) if [ "$2" = --all ]; then\n           idx=$("$REAL" rev-parse --git-path index)\n           [ -n "$SHIM_NOOP_ADD" ] && [ "$4" = "$SHIM_NOOP_ADD" ] && exit 0\n           [ -n "$SHIM_SAVE_AT" ] && [ "$4" = "$SHIM_SAVE_AT" ] && cp "$idx" "%s/saved"\n           if [ -n "$SHIM_CLOBBER_AT" ] && [ "$4" = "$SHIM_CLOBBER_AT" ]; then "$REAL" "$@"; rc=$?; cp "%s/saved" "$idx"; exit $rc; fi\n         fi ;;\n  esac\nfi\nexec "$REAL" "$@"\n' "$(command -v git)" "$1" "$1" "$1" "$1" > "$1/git"; chmod +x "$1/git"
}
race_repo(){ # four committed files, deleted from disk, as an update removing framework files
  local d; d=$(newrepo); ( cd "$d"; for f in a b c d; do echo "$f" > "$f"; done; git add -A; git commit -qm init; rm a b c d ); echo "$d"
}

echo "── aios-commit: a concurrent index write undoing the sync is repaired (paths came back AD) ──"
R=$(race_repo); SHIM=$(mktemp -d) || exit 1; race_shim "$SHIM"
OUT=$( cd "$R" && PATH="$SHIM:$PATH" SHIM_SAVE_AT=c SHIM_CLOBBER_AT=d "$AC" --no-push -m "remove" -- a b c d 2>&1 )
( cd "$R"; [ -z "$(git ls-tree --name-only HEAD)" ] && [ -z "$(git status --porcelain)" ] ) \
  && case "$OUT" in *"re-synced 2 committed path(s)"*) true ;; *) false ;; esac \
  && ! case "$OUT" in *"index still lags HEAD"*) true ;; *) false ;; esac \
  && ok "two clobbered deletions re-synced: index matches HEAD, no NOTE, the repair is reported" \
  || no "a clobbered sync left the index lagging (status shows AD for committed deletions)" "$OUT"
rm -rf "$R" "$SHIM"

echo "── aios-commit: no concurrent write, no extra pass ──"
R=$(race_repo); SHIM=$(mktemp -d) || exit 1; race_shim "$SHIM"
OUT=$( cd "$R" && PATH="$SHIM:$PATH" SHIM_LOG="$SHIM/log" "$AC" --no-push -m "remove" -- a b c d 2>&1 )
( cd "$R"; [ -z "$(git status --porcelain)" ] ) && [ ! -s "$SHIM/log" ] \
  && ! case "$OUT" in *"re-synced"*) true ;; *) false ;; esac \
  && ok "clean sync: zero re-sync passes, nothing reported" \
  || no "the re-sync ran on a sync nothing undid" "$(cat "$SHIM/log" 2>/dev/null)"
rm -rf "$R" "$SHIM"

echo "── aios-commit: a repair that meets the other process's index.lock waits and tries again ──"
R=$(race_repo); SHIM=$(mktemp -d) || exit 1; race_shim "$SHIM"
OUT=$( cd "$R" && PATH="$SHIM:$PATH" SHIM_SAVE_AT=c SHIM_CLOBBER_AT=d SHIM_LOCKED_ONCE=1 SHIM_LOG="$SHIM/log" "$AC" --no-push -m "remove" -- a b c d 2>&1 )
( cd "$R"; [ -z "$(git status --porcelain)" ] ) && [ "$(grep -c reset "$SHIM/log" 2>/dev/null)" = 2 ] \
  && ! case "$OUT" in *"index still lags HEAD"*) true ;; *) false ;; esac \
  && ok "a locked first reset is retried: index matches HEAD on the second pass" \
  || no "a reset that hit index.lock gave up instead of retrying" "$OUT"
rm -rf "$R" "$SHIM"

echo "── aios-commit: a repair that cannot take stops after 3 passes and says so ──"
R=$(race_repo); SHIM=$(mktemp -d) || exit 1; race_shim "$SHIM"
OUT=$( cd "$R" && PATH="$SHIM:$PATH" SHIM_SAVE_AT=c SHIM_CLOBBER_AT=d SHIM_NOOP_RESET=1 SHIM_LOG="$SHIM/log" "$AC" --no-push -m "remove" -- a b c d 2>&1 ); RC=$?
[ "$RC" = 0 ] && [ "$(grep -c reset "$SHIM/log" 2>/dev/null)" = 3 ] \
  && case "$OUT" in *"index still lags HEAD"*"  c"*"  d"*) true ;; *) false ;; esac \
  && ( cd "$R"; [ -z "$(git ls-tree --name-only HEAD)" ] ) \
  && ok "3 passes, then the NOTE names both paths; the commit stands" \
  || no "a stuck repair looped, went silent or broke the commit" "rc=$RC resets=$(grep -c reset "$SHIM/log" 2>/dev/null)"
rm -rf "$R" "$SHIM"

echo "── aios-commit: the repair never touches a named path the commit did not change ──"
R=$(newrepo); SHIM=$(mktemp -d) || exit 1; race_shim "$SHIM"
( cd "$R"; echo a > a; echo u > u; git add -A; git commit -qm init
  echo a2 > a; echo staged > u; git add u; echo u > u )   # u: another actor's staged edit, disk == HEAD
OUT=$( cd "$R" && PATH="$SHIM:$PATH" SHIM_NOOP_ADD=u SHIM_LOG="$SHIM/log" "$AC" --no-push -m "edit a" -- a u 2>&1 )
( cd "$R"; [ "$(git show :u)" = staged ] && [ "$(git show --name-only --format= HEAD)" = a ] ) && [ ! -s "$SHIM/log" ] \
  && case "$OUT" in *"index still lags HEAD"*"  u"*) true ;; *) false ;; esac \
  && ok "an unchanged named path keeps its staged entry; the NOTE names it, no reset ran" \
  || no "the repair reset an index entry this commit did not write" "$OUT"
rm -rf "$R" "$SHIM"

# As a pathspec, `n[1].md` is also a pattern that matches `n1.md`. The repair must reset the note
# with brackets in its name and leave the other file's staged entry alone.
echo "── aios-commit: the repair reads a bracketed name as that name, not as a pattern ──"
R=$(newrepo); SHIM=$(mktemp -d) || exit 1; race_shim "$SHIM"
( cd "$R"; echo b > 'n[1].md'; echo o > n1.md; git add -A; git commit -qm init
  echo b2 > 'n[1].md'; echo staged > n1.md; git add n1.md; echo o > n1.md )   # n1.md: another actor's staged edit, disk == HEAD
OUT=$( cd "$R" && PATH="$SHIM:$PATH" SHIM_SAVE_AT='n[1].md' SHIM_CLOBBER_AT='n[1].md' "$AC" --no-push -m "edit" -- 'n[1].md' 2>&1 )
( cd "$R"; [ "$(git show ':n[1].md')" = b2 ] && [ "$(git show 'HEAD:n[1].md')" = b2 ] && [ "$(git show :n1.md)" = staged ] ) \
  && ok "the bracketed note is re-synced; n1.md keeps its staged entry" \
  || no "the repair's reset read a bracketed name as a pattern and reset another file" "$OUT"
rm -rf "$R" "$SHIM"

# ── -C and the own-repo fallback (#586) ──────────────────────────────────────
# A sandbox excludedCommands entry never matches a call containing `cd`, so the documented call is
# `~/aios/hooks/vault/aios-commit -C ~/aios …`. Each case runs from a folder that is no repo.
echo "── aios-commit -C <folder> / outside any repo (#586) ──"
NR=$(mktemp -d) || { echo "cannot create a temp folder" >&2; exit 1; }
R=$(newrepo); ( cd "$R"; echo v1>f; git add -A; git commit -qm init; echo v2>f )
( cd "$NR" && "$AC" -C "$R" -m "via -C" --no-push -- f >/dev/null 2>&1 ) \
  && [ "$(git -C "$R" log -1 --format=%s)" = "via -C" ] && [ "$(git -C "$R" show HEAD:f)" = v2 ] \
  && ok "-C commits the named path in that repo, called from outside any repo" || no "-C did not commit in the named repo"
( cd "$NR" && "$AC" -C "$NR/missing" -m x --no-push -- f >/dev/null 2>&1 ) \
  && no "-C into a missing folder should refuse" || ok "-C into a missing folder refuses"
# The fallback: a repo holding its own copy of aios-commit (and the scanner it finds beside it),
# called by path from outside any repo, commits to THAT repo. Called by a relative path too, which
# proves $0 is resolved before the script changes directory.
O=$(newrepo); mkdir -p "$O/hooks/vault" "$O/hooks/git"; cp "$AC" "$O/hooks/vault/"; cp "$SCAN" "$O/hooks/git/"
( cd "$O"; echo a>note.md; git add -A; git commit -qm init; echo b>note.md )
( cd "$NR" && "$O/hooks/vault/aios-commit" -m "own repo" --no-push -- note.md >/dev/null 2>&1 ) \
  && [ "$(git -C "$O" log -1 --format=%s)" = "own repo" ] \
  && ok "outside any repo, it commits to the repo its own file is in" || no "the own-repo fallback did not commit"
( cd "$O"; echo c>note.md )
REL=$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$O/hooks/vault/aios-commit" "$NR")
( cd "$NR" && "$REL" -m "relative \$0" --no-push -- note.md >/dev/null 2>&1 ) \
  && [ "$(git -C "$O" log -1 --format=%s)" = 'relative $0' ] \
  && ok "called by a relative path, it still finds its repo and its scanner" || no "a relative \$0 broke the fallback or the scanner path"
# Inside ANOTHER repo, that repo still wins (install-git-hooks guards other repos with this file).
( cd "$R"; echo v3>f; "$O/hooks/vault/aios-commit" -m "cwd repo" --no-push -- f >/dev/null 2>&1 ) \
  && [ "$(git -C "$R" log -1 --format=%s)" = "cwd repo" ] && [ "$(git -C "$O" log -1 --format=%s)" = 'relative $0' ] \
  && ok "inside another repo, it commits there, not to its own" || no "the fallback overrode the current repo"
rm -rf "${R:?}" "${O:?}" "${NR:?}"

echo ""
echo "── RESULT: $PASS passed, $FAIL failed  (bash $BASH_VERSION) ──"
[ "$FAIL" = "0" ] || exit 1
