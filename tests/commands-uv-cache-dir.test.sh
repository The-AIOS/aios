#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Every `uv run` a command prescribes must run where sessions run.
#
# `uv` insists on ~/.cache/uv. A sandboxed Bash tool may write the vault and
# $TMPDIR only, so a bare `uv run` dies before running anything — and a hook
# that prints nothing reads exactly like a hook that found nothing. CLAUDE.md
# answers this with --cache-dir, and tests/context-floor-invocation.test.sh
# holds the floor to it. The commands drifted: /aios:housekeeping prescribed
# the prefix for one bucket and dropped it two buckets later (Bucket 30's
# context-load-audit, Bucket 31's context-rungs), and /aios:close-day did the
# same for the two route-insight excisions.
#
# The cache is a flag, not `UV_CACHE_DIR=…` in front (#614): Claude Code asks for
# approval on a command that starts with an assignment, even inside the sandbox.
#
# The spawn wrappers and the right-context skill hand a session the same lines, so they are held to it
# too (#675): a worker that measures its context with a bare `uv run` in the sandbox gets nothing back.
#
# Three checks:
#   1. SCAN — no fenced command line in plugins/aios/commands/*.md starts with a
#      bare `uv run`, and no framework text puts the assignment in front. One exemption: a command whose allowed-tools frontmatter
#      pins that exact bare invocation (`Bash(uv run <script>:*)`) — prefixing
#      it would stop matching its own permission, which is a different fix.
#   2. MUTANT — the scan must flag a copy of housekeeping.md with the prefix
#      stripped back off, or check 1 passes vacuously.
#   3. RUN — the route-insight line close-day prescribes is extracted and run
#      against a HOME whose cache cannot be written, with a CONTROL that strips
#      --cache-dir and must produce nothing, fail naming the default cache
#      folder, and run once ~/.cache is made writable. Same mechanism
#      and caveats as context-floor-invocation (env -u, XDG_CACHE_HOME cleared).
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
REPO="$(pwd)"
PASS=0; FAIL=0; SKIP=0
ok(){ PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; [ $# -gt 1 ] && printf '       %s\n' "$2"; return 0; }
sk(){ SKIP=$((SKIP+1)); printf '  skip %s\n' "$1"; }

echo "== commands: uv run carries --cache-dir =="

# Prints "file:line: text" for each bare `uv run` inside a fenced block that the
# file's allowed-tools does not pin. Empty output = clean.
bare_uv_runs() {
  awk '
    FNR == 1 { fence = 0; pinned = "" }
    FNR <= 12 && /^allowed-tools:/ {
      s = $0
      while (match(s, /Bash\(uv run [^:)]*/)) {
        pinned = pinned "|" substr(s, RSTART + 5, RLENGTH - 5) "|"
        s = substr(s, RSTART + RLENGTH)
      }
    }
    /^[[:space:]]*```/ { fence = !fence; next }
    fence && /^[[:space:]]*uv run / {
      line = $0; sub(/^[[:space:]]*/, "", line)
      if (index(line, "uv run --cache-dir \"$HOME/aios/.aios-run/uv-cache\" ") == 1) next
      split(line, w, " "); cmd = "uv run " w[3]
      if (index(pinned, "|" cmd "|") == 0) printf "%s:%d: %s\n", FILENAME, FNR, line
    }
  ' "$@"
}

# ── 1. scan the shipped commands ─────────────────────────────────────────────
hits=$(bare_uv_runs plugins/aios/commands/*.md)
if [ -z "$hits" ]; then
  ok "no fenced command line in plugins/aios/commands/ runs a bare 'uv run'"
else
  no "bare 'uv run' in a command (sandboxed sessions get no output)" "$(printf '%s' "$hits" | head -5)"
fi

# What a spawned session is told to run (#675), on both systems and in the skill it is pointed at.
bare_anywhere(){ grep -nE 'uv run( |$)' "$@" /dev/null | grep -vF 'uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" '; }
TOLD="hooks/claude-identity/install-wrappers.sh hooks/claude-identity/install-wrappers.ps1 skills/aios/right-context/SKILL.md"
hits=$(bare_anywhere $TOLD)
[ -z "$hits" ] && ok "the spawn wrappers and right-context carry no 'uv run' without --cache-dir (#675)" \
  || no "a spawned session is told to run a bare 'uv run'" "$(printf '%s' "$hits" | cut -c1-200)"
for f in $TOLD; do
  grep -qF 'uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/context/context-rungs.py' "$f" \
    && ok "$f names the context-rungs line with the flag" || no "$f does not name the context-rungs line with the flag"
done

# The exemption is real, not a blanket: learned.md pins page-fit bare.
grep -q 'Bash(uv run ~/aios/hooks/media/page-fit.py:\*)' plugins/aios/commands/learned.md \
  && ok "exemption is scoped: learned.md pins its page-fit call in allowed-tools" \
  || sk "learned.md no longer pins page-fit — exemption unused there"

# The cache must not live in $TMPDIR (#253). macOS deletes files there that go unread for
# about three days and keeps their folders, so uv later trusts a half-deleted cache and
# fails while installing, and the floor prints nothing. Every prescription a session reads
# names the vault's own .aios-run/ instead. Tests that run uv under a fake HOME of their
# own may keep a throwaway cache, so tests/ is not scanned.
tmp_cache=$(grep -rnF 'TMPDIR:-/tmp}/uv-cache' CLAUDE.md AGENTS.md SETUP.md plugins agents hooks skills 2>/dev/null)
if [ -z "$tmp_cache" ]; then
  ok "no prescription puts the uv cache in \$TMPDIR (#253)"
else
  no "a prescription still puts the uv cache in \$TMPDIR, which macOS purges file by file (#253)" "$(printf '%s' "$tmp_cache" | head -3)"
fi
grep -qF 'uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/context/context-floor.py' CLAUDE.md \
  && ok "CLAUDE.md prescribes the floor with the cache in .aios-run/" \
  || no "CLAUDE.md's floor command does not use the .aios-run/ cache"

# No assignment in front, anywhere a session reads a command (#614). CHANGELOG.md keeps the commands
# older entries named, and tests/ may set the variable for their own runs.
prefixed(){ grep -rnE 'UV_CACHE_DIR=[^`]*uv run' "$@" 2>/dev/null; }
hits=$(prefixed CLAUDE.md AGENTS.md SETUP.md TOOLS.md README.md MODEL-ROUTING.md docs templates plugins agents hooks skills)
[ -z "$hits" ] && ok "no prescription puts UV_CACHE_DIR= in front of uv run (#614)" \
  || no "a prescription starts with an assignment, so it asks for approval in the sandbox" "$(printf '%s' "$hits" | cut -c1-160 | head -3)"
# A permission rule names the whole command. A * between uv run and the script allows any other script too.
hits=$(grep -rnE 'Bash\(uv run --cache-dir [^)]*\*' plugins 2>/dev/null)
[ -z "$hits" ] && ok "no allowed-tools rule for uv run carries a wildcard" \
  || no "an allowed-tools rule for uv run is wider than its command" "$(printf '%s' "$hits" | cut -c1-200 | head -3)"

TMP="$(mktemp -d)" || { echo "cannot create a temp folder" >&2; exit 1; }; trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT

# ── 2. mutant: the scan must catch the old shape ─────────────────────────────
mkdir -p "$TMP/mut"
sed 's|uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/context/context-rungs.py|uv run ~/aios/hooks/context/context-rungs.py|' \
  plugins/aios/commands/housekeeping.md > "$TMP/mut/housekeeping.md"
if cmp -s plugins/aios/commands/housekeeping.md "$TMP/mut/housekeeping.md"; then
  no "MUTANT: could not reproduce the old housekeeping line" "the prefixed context-rungs call is gone from the spec"
elif [ -n "$(bare_uv_runs "$TMP/mut/housekeeping.md")" ]; then
  ok "MUTANT: the scan flags housekeeping.md with the prefix stripped"
else
  no "MUTANT: the scan missed a bare 'uv run' — check 1 proves nothing"
fi

for f in $TOLD; do sed 's|uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/context/context-rungs.py|uv run ~/aios/hooks/context/context-rungs.py|' "$f" > "$TMP/mut/told"
  [ -n "$(bare_anywhere "$TMP/mut/told")" ] && ok "MUTANT: the scan flags $(basename "$f") with the flag stripped" || no "MUTANT: the scan missed a bare line in $f"
done

printf 'run `UV_CACHE_DIR="$HOME/aios/.aios-run/uv-cache" uv run ~/aios/x.py`\n' > "$TMP/mut/old.md"
[ -n "$(prefixed "$TMP/mut/old.md")" ] && ok "MUTANT: the scan flags the assignment form" || no "MUTANT: the scan missed the assignment form"

# ── 3. RUN the prescribed route-insight line ─────────────────────────────────
if ! command -v uv >/dev/null 2>&1; then
  sk "uv not installed — the execution half cannot run here"
  printf '\n  %d passed, %d failed, %d skipped\n' "$PASS" "$FAIL" "$SKIP"
  [ "$FAIL" -eq 0 ]; exit $?
fi

line=$(grep -m1 '^ *uv run .*~/aios/hooks/vault/route-insight.py' plugins/aios/commands/close-day.md | sed 's/^[[:space:]]*//')
# `~/aios/` becomes "$AIOS_REPO"/ — expanded by the child shell from its environment, quoted, so
# a checkout path with spaces stays one argument. Splicing $REPO into the program text would not.
inv=$(printf '%s' "$line" | sed 's|\(route-insight\.py\).*|\1|; s|~/aios/|"$AIOS_REPO"/|')
case "$inv" in
  'uv run --cache-dir "$HOME/aios/.aios-run/uv-cache" '*) ok "close-day prescribes route-insight with --cache-dir" ;;
  *) no "close-day prescribes route-insight without --cache-dir" "$line" ;;
esac

FAKE="$TMP/home"; mkdir -p "$FAKE/.cache"; chmod 500 "$FAKE/.cache"
bare=$(printf '%s' "$inv" | sed 's|^uv run --cache-dir [^ ]* |uv run |')

out_ctl="$TMP/ctl.out"
env -u UV_CACHE_DIR -u XDG_CACHE_HOME AIOS_REPO="$REPO" HOME="$FAKE" TMPDIR="$TMP" sh -c "$bare --help" >"$out_ctl" 2>"$TMP/ctl.err"
rc_ctl=$?
# Empty stdout alone is not the condition: a mangled path or a missing script is empty too, and
# so is any error whose text merely contains a path with "cache" in it. The control counts only
# when uv exits non-zero and its error names the exact default cache folder it was refused.
# The path, not a sentence: uv's wording for this changes between releases ("failed to create
# directory …" up to 0.9.x, "Failed to initialize cache at …" from 0.10), and both name the
# folder. A check for the newer sentence failed on every run on a machine with an older uv (#424).
DEFAULT_CACHE="$FAKE/.cache/uv"
cache_failure(){ grep -qF "$DEFAULT_CACHE" "$1"; }
ctl_held=0
if [ -s "$out_ctl" ]; then
  no "CONTROL: bare 'uv run' should fail against an unwritable cache" \
     "it produced output — this environment does not reproduce the condition"
elif [ "$rc_ctl" -ne 0 ] && cache_failure "$TMP/ctl.err"; then
  ok "CONTROL: bare 'uv run' fails on the unwritable cache (exit $rc_ctl), and uv names it"
  ctl_held=1
else
  no "CONTROL: bare 'uv run' failed for another reason" "exit $rc_ctl: $(head -2 "$TMP/ctl.err")"
fi
# The predicate itself must not accept an unrelated error that happens to say "cache".
printf "error: Failed to spawn: \`/tmp/cache-checkout/hooks/vault/route-insight.py\`\n  Caused by: No such file or directory\n" > "$TMP/decoy.err"
cache_failure "$TMP/decoy.err" \
  && no "CONTROL predicate accepts a missing-file error whose path says 'cache'" \
  || ok "CONTROL predicate rejects a missing-file error whose path says 'cache'"
# …and must keep accepting both wordings uv has used for this same refusal (a guard against the
# predicate narrowing back to one sentence; the real proof is the CONTROL against the installed uv).
printf 'error: failed to create directory `%s`: Permission denied (os error 13)\n' "$DEFAULT_CACHE" > "$TMP/older.err"
printf 'error: Failed to initialize cache at `%s`\n  Caused by: failed to create directory `%s`: Permission denied (os error 13)\n' \
  "$DEFAULT_CACHE" "$DEFAULT_CACHE" > "$TMP/newer.err"
cache_failure "$TMP/older.err" && cache_failure "$TMP/newer.err" \
  && ok "CONTROL predicate accepts both of uv's wordings for an unwritable cache" \
  || no "CONTROL predicate rejects one of uv's wordings for an unwritable cache"

out_fix="$TMP/fix.out"
env -u UV_CACHE_DIR -u XDG_CACHE_HOME AIOS_REPO="$REPO" HOME="$FAKE" TMPDIR="$TMP" sh -c "$inv --help" >"$out_fix" 2>"$TMP/fix.err"
if grep -q 'usage: route-insight' "$out_fix"; then
  ok "the prescribed line runs against an unwritable cache"
else
  no "the prescribed line does not run against an unwritable cache" "$(head -2 "$TMP/fix.err")"
fi

# The control's cause, measured rather than read: the same bare line, same HOME and variables,
# with $FAKE/.cache made writable, must run. If it still fails, the control's failure was not the
# cache's doing, whatever uv printed — a predicate that reads a path can be fooled; this measures.
# Runs last because it leaves a writable cache in $FAKE, and only when the control held: with no
# failure to explain there is no cause to measure.
if [ "$ctl_held" -eq 1 ]; then
  chmod 700 "$FAKE/.cache"
  env -u UV_CACHE_DIR -u XDG_CACHE_HOME AIOS_REPO="$REPO" HOME="$FAKE" TMPDIR="$TMP" sh -c "$bare --help" >"$TMP/diff.out" 2>"$TMP/diff.err"
  if grep -q 'usage: route-insight' "$TMP/diff.out"; then
    ok "CONTROL cause: the same bare line runs once the cache folder is made writable"
  else
    no "CONTROL cause: the bare line still fails with a writable cache — the control did not isolate the cache" \
       "$(head -2 "$TMP/diff.err")"
  fi
else
  sk "CONTROL cause: not measured — the control itself did not hold"
fi

printf '\n  %d passed, %d failed, %d skipped\n' "$PASS" "$FAIL" "$SKIP"
[ "$FAIL" -eq 0 ]
