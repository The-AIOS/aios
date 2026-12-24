#!/bin/bash
# install-wrappers.sh — idempotent installer for the spawn / _claude_with_respawn wrappers
#
# What this does:
# 1. Detects rc file ($HOME/.zshrc or $HOME/.bashrc)
# 2. Backs it up with a timestamped filename
# 3. Strips the blocks it manages: banner-wrapped wrapper + primary-session blocks,
#    plus inline _claude_with_respawn() / spawn() defs from a first-time install.
#    It does NOT strip a primary-session function it did not write.
# 4. Appends the canonical wrapper block (resilient version with circuit-breaker,
#    parallel-spawn lock, $ide_app fix, launcher-script pattern)
# 5. Sources the rc file in-place verification
# 6. Verifies via declare -f
#
# Safe to re-run. If an old version exists, it's stripped before reinstall —
# no duplicate function definitions. The backup file lets you roll back.
# A symlinked rc stays a link (every write goes through it), a managed block that never ends is
# refused with nothing written, and any failure after the first write restores the backup (#442).
#
# Updated: 2026-05-06 — see CHANGELOG.md "spawn / _claude_with_respawn:
# kill the silent-session-loss bug" for the rationale.

set -e  # Exit on any error (except where we explicitly check)

# ---- Detect rc file ----
# Use $SHELL (the user's LOGIN shell) not $BASH_VERSION (which reflects the
# script's runtime shell — always bash here because of the #!/bin/bash shebang).
# This script may be invoked via bash even on a zsh user's machine.
case "$(basename "${SHELL:-/bin/zsh}")" in
  zsh)  RC="$HOME/.zshrc"  ;;
  bash) RC="$HOME/.bashrc" ;;
  *)    RC="$HOME/.zshrc"  ;;  # macOS default; safer than .profile
esac

if [ ! -f "$RC" ]; then
  echo "⚠️  No rc file at $RC — but \$SHELL says you use $(basename "${SHELL:-zsh}")." >&2
  echo "    This is unusual. Aborting to avoid creating an empty $RC." >&2
  echo "    If you really want to create $RC, touch it first then re-run." >&2
  exit 1
fi

# ---- Detect primary session name ----
# Read from USER.md ## Identity table (first session-name row). If USER.md
# doesn't exist yet OR has no identity entries (fresh-clone pre-cold-start),
# fall back to "aios" — the framework's own name, a non-colliding placeholder.
# (NOT "claude": a `claude()` shell function would shadow the Claude Code CLI
# binary at the user prompt, so typing `claude` would launch a named session
# instead of bare Claude Code — and `spawn-kill claude` could take down a plain
# claude session. Naming the fallback "aios" keeps bare `claude` always-plain.)
# Operator can re-run this script after personalizing USER.md.
detect_primary_session() {
  local user_md="$HOME/aios/USER.md"
  local name=""
  if [ -f "$user_md" ]; then
    # Extract the first session name from the ## Identity table's second column.
    #
    # Backtick-OPTIONAL: matches both | `name` | (vault format) and | name | (README format).
    #
    # And it must SKIP EXAMPLE ROWS. USER.md ships examples marked "EXAMPLE ONLY (Claude: ignore
    # these)" — but the reader here is awk, which cannot take a hint. It scraped the example row,
    # stripped the backticks and kept the markdown emphasis, and wrote `*buddy*` into the shell rc
    # as a primary session name. zsh reads that as a glob, so every new terminal opened with
    # `no matches found: *buddy*` — on the operator's machine, forever, from an installer that
    # reported success. Hours went into diagnosing that as a "broken .zshrc" before its author
    # turned out to be us. This file's example convention is markdown emphasis, so emphasis is the
    # signal: a cell wrapped in * or _ is an example, not an answer.
    name=$(awk -F'|' '
      /^## Identity/ { in_section=1; next }
      /^## / && in_section { exit }
      in_section && /^\|/ {
        raw = $2
        gsub(/`/, "", raw)                       # strip backticks if present
        gsub(/^[ \t]+|[ \t]+$/, "", raw)         # trim surrounding whitespace
        if (raw ~ /^[*_].*[*_]$/) next           # emphasis == EXAMPLE ONLY, skip it
        if (raw != "" && raw != "Name" && raw !~ /^[ -]+$/) { print raw; exit }
      }
    ' "$user_md")
  fi

  # THE GUARD THAT MATTERS. Whatever the parser returns, only a plain session-name shape may reach
  # a shell rc: letters (either case), digits and hyphens. The parse above will be wrong again — a
  # new table format, a stray character, an operator writing something unexpected — and this makes
  # the blast radius "we fall back to aios" instead of "every terminal errors on startup". A
  # validator is cheaper than the class of bug it prevents.
  #
  # CASE IS NOT THE HAZARD. The first version of this guard allowed lowercase only, which silently
  # renamed an operator's `ALI()` function to `aios()` on update — months-old shorthand gone, no
  # error, installer reporting success. The hazard this exists to stop is glob and shell-special
  # characters (*, _emphasis_, spaces, quotes, ;, $()); `ALI() { … }` is a perfectly valid,
  # non-globbing function name in zsh and bash alike. Reported by an operator 2026-07-26.
  local parsed="$name"
  case "$name" in
    ''|*[!A-Za-z0-9-]*) name="" ;;               # empty, or anything outside the allowed set
    -*|*-) name="" ;;                            # must not start or end with a hyphen
  esac
  if [ -z "$name" ]; then
    name="aios"
    # SAY IT OUT LOUD. A validator that substitutes a different answer while reporting success is
    # only discoverable by noticing your own shell function vanished — the operator has to catch
    # our silence. Announce on STDERR: stdout is this function's return value, so a message there
    # would become the session name. (Same operator's second point, and the sharper one.)
    if [ -n "$parsed" ]; then
      printf 'install-wrappers: session name "%s" from USER.md is not a plain name (letters, digits, hyphens) — using "aios" instead.\n' "$parsed" >&2
    fi
  fi
  printf '%s' "$name"
}

PRIMARY_NAME="$(detect_primary_session)"
echo "✓ Primary session name: $PRIMARY_NAME ($([ "$PRIMARY_NAME" = "aios" ] && echo 'fallback — set in USER.md → ## Identity table to customize, then re-run' || echo 'from USER.md'))"

# ---- Backup ----
# `cp` follows a symlinked rc (dotfiles kept in a repo), so the backup is the file's content.
BACKUP="${RC}.bak.$(date +%Y%m%d-%H%M%S)"
cp "$RC" "$BACKUP"
echo "✓ Backup: $BACKUP"

# ---- Rollback on ANY failure after the rc is first written (#442) ----
# `set -e` exits at the first failing command. Between the strip and the verify that used to
# leave the rc stripped of the AIOS block with nothing restored, because the only restore was the
# verify's own else-branch. This trap restores the backup on every exit that is not the success
# path, once the rc has been touched. Every write to the rc goes THROUGH it (`>` / `>>`, never
# `mv` over it), so a symlinked rc stays a symlink and the restore lands in the file it points to.
RC_TOUCHED=0; RC_DONE=0
restore_rc() {
  if [ "$RC_TOUCHED" = 1 ] && [ "$RC_DONE" != 1 ]; then
    cat "$BACKUP" > "$RC" && echo "    Restored $RC from $BACKUP" >&2
  fi
}
trap restore_rc EXIT

# ---- Strip old wrapper content ----
# Two patterns covered to handle both first-time install (inline function
# definitions) AND re-runs (banner-wrapped blocks from a previous install):
#   1. Banner block: `# ==== claude-spawn-wrappers …` through `# ==== END …`
#   2. Inline function defs: matched function-name { ... }
# Uses awk because sed range patterns are fragile across BSD/GNU implementations.
#
# A block whose end never comes (a banner with no END line, a function with no closing `}` at the
# start of a line) used to take every line after it, and the verify still passed (#442). The strip
# now tracks which block it is in and refuses at the end of the file if one never closed: nothing
# is written, and the operator is told which block to repair.
if ! awk '
  state == 0 {
    if ($0 ~ /^# ==== claude-spawn-wrappers/)                    { state = 1; what = "claude-spawn-wrappers banner"; at = NR; next }
    if ($0 ~ /^# ==== claude-primary-session/)                   { state = 2; what = "claude-primary-session banner"; at = NR; next }
    if ($0 ~ /^_claude_with_respawn[[:space:]]*\(\)[[:space:]]*\{/) { state = 3; what = "_claude_with_respawn() function"; at = NR; next }
    if ($0 ~ /^spawn[[:space:]]*\(\)[[:space:]]*\{/)                { state = 3; what = "spawn() function"; at = NR; next }
    print; next
  }
  state == 1 { if ($0 ~ /^# ==== END claude-spawn-wrappers/) state = 0; next }
  state == 2 { if ($0 ~ /^# ==== END claude-primary-session/) state = 0; next }
  state == 3 { if ($0 ~ /^\}$/) state = 0; next }
  END { if (state) { printf "%s|%d\n", what, at > "/dev/stderr"; exit 3 } }
' "$RC" > "${RC}.tmp" 2> "${RC}.strip-err"; then
  open_block=$(cat "${RC}.strip-err" 2>/dev/null)
  rm -f "${RC}.tmp" "${RC}.strip-err"
  echo "⚠️  $RC has a ${open_block%|*} starting at line ${open_block##*|} that never ends." >&2
  echo "    Stripping it would delete every line after it, so nothing was changed." >&2
  echo "    Add its END line (or closing '}') by hand, or remove that block, then re-run this script." >&2
  exit 1
fi
rm -f "${RC}.strip-err"

# Trim trailing blank lines so the appended banner block starts cleanly.
# (BSD sed compatible — chains delete-empty-tail until no change.)
awk 'NF { p = 1 } p { lines[++n] = $0 } END {
  while (n > 0 && lines[n] ~ /^[[:space:]]*$/) n--
  for (i = 1; i <= n; i++) print lines[i]
}' "${RC}.tmp" > "${RC}.tmp2"
RC_TOUCHED=1
cat "${RC}.tmp2" > "$RC"          # through the file, never `mv` over it: a symlinked rc stays a link
rm -f "${RC}.tmp" "${RC}.tmp2"
echo "✓ Stripped old wrapper content (banner blocks + inline functions, if any)"

# ---- Append new wrapper block ----
cat >> "$RC" << 'WRAPPER'

# ==== claude-spawn-wrappers (managed by hooks/claude-identity/install-wrappers.sh) ====
# Re-run that script to update. Don't hand-edit between this banner and the
# matching END banner — your changes will be wiped on the next install.
_aios_run_dir() {
  # Private per-user directory for spawn/swap scratch files (launcher, task, AppleScript, swap
  # markers). These used to live at fixed names in /tmp: on a shared machine another local user
  # could pre-create /tmp/spawn-launch-<name>.sh (or the task / AppleScript / swap files) and have
  # it executed — or followed as instructions — as this user. A 0700 directory under $HOME that we
  # own closes that; the fixed names inside it stay, because spawn-kill and _resume.py address
  # them by session name. Refuses (returns 1) rather than falling back to /tmp.
  local d="${AIOS_RUN_DIR:-$HOME/.aios/run}"
  if [ -L "$d" ] || { [ -e "$d" ] && [ ! -d "$d" ]; }; then
    echo "⚠️  spawn: $d is not a plain directory — refusing to write session files there" >&2
    return 1
  fi
  mkdir -p "$d" 2>/dev/null && chmod 700 "$d" 2>/dev/null || {
    echo "⚠️  spawn: cannot create private directory $d" >&2; return 1; }
  [ -O "$d" ] || { echo "⚠️  spawn: $d is not owned by $(id -un) — refusing" >&2; return 1; }
  printf '%s' "$d"
}
_aios_handoff_dir() {
  # A fresh private folder for ONE file a session is handed (a spawn task, a resume prompt), so the
  # session can be given --add-dir on that folder alone. Granting the whole run dir would let a
  # worker read and edit every other session's task and the launchers the surfaces execute. Same
  # shape as the App and Glass (handoff-<16 hex>/). Folders older than a day are swept first.
  local run="$1" h d
  [ -n "$run" ] && [ -d "$run" ] || return 1
  find "$run" -maxdepth 1 -type d -name 'handoff-*' -mmin +1440 -exec rm -rf {} + 2>/dev/null
  h=$(od -An -N8 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')
  [ ${#h} -eq 16 ] || return 1
  d="$run/handoff-$h"
  mkdir -m 700 "$d" 2>/dev/null || return 1
  [ -d "$d" ] && [ ! -L "$d" ] && [ -O "$d" ] || return 1
  printf '%s' "$d"
}
_claude_with_respawn() {
  local name="${1:?Usage: _claude_with_respawn <name> [bootstrap] [initial-session-id]}"
  local bootstrap="${2:-}"
  local initial_sid="${3:-}"

  # Anchor every spawned session in the vault so Claude Code auto-loads ~/aios/CLAUDE.md
  # and runs its context loading (CLAUDE.md § Identity & Greeting step 4). The launcher's `cd ~/aios` only covers the
  # macOS AppleScript path; the in-shell spawn path (and any plain-terminal spawn on
  # Linux) calls this function directly from whatever cwd the terminal happened to be
  # in — landing sessions in $HOME with no CLAUDE.md, so nothing loaded. cd'ing here
  # makes vault-loading independent of OS, IDE automation, and the caller's cwd.
  cd ~/aios 2>/dev/null

  # Use ARRAY for resume args (portable bash + zsh). Unquoted string $resume_flag
  # would word-split in bash but NOT in zsh (default) — zsh would pass the whole
  # "--resume <uuid>" as ONE option-name, and claude would error with
  # "unknown option '--resume <uuid>'". Array expansion "${resume_args[@]}"
  # is portable across both shells.
  local -a resume_args
  if [ "$initial_sid" = "--continue" ]; then
    resume_args=(--continue)
  elif [ -n "$initial_sid" ]; then
    resume_args=(--resume "$initial_sid")
  fi

  # Model selection — AIOS defaults to 1M-context Opus because the framework
  # leans heavily on context engineering (full vault + observed context +
  # command spec + personalization per /aios:today ≈ 125k chars; max-context
  # is the right default). Override via $CLAUDE_MODEL env var for cheaper
  # Sonnet sessions, 3P providers (Bedrock/Vertex), or non-1M Opus.
  # Examples:
  #   (default — no setup needed)                 # claude-opus-5-6[1m] — 1M context Opus
  #   export CLAUDE_MODEL='claude-sonnet-4-6'     # cheaper Sonnet sessions
  #   export CLAUDE_MODEL='opus'                  # alias for latest base Opus (no [1m])
  #   export CLAUDE_MODEL='sonnet'                # alias for latest Sonnet
  # Why hardcoded default + env override (not just env-only): /config and
  # /model are session-scoped — they don't persist to settings.json or
  # propagate to spawned children. Without an explicit --model flag, every
  # spawn falls back to whatever ~/.claude/settings.json `model` key says,
  # which is often base Opus even when the operator wants 1M.
  # ⚠️ THIS PIN IS THE `judgment` RUNG, and it must move when Anthropic ships a new Opus.
  # resolve-tier documents judgment as "inherit the binary's default" (empty --model), but
  # every session this launcher starts passes --model explicitly, so the rung is really this
  # literal — which outranks both settings.json and a `/model` choice the operator saved.
  # Opus 5.5 shipped while this still read claude-opus-5[1m]; nothing reported the gap.
  # install-wrappers.ps1 carries the same literal — tests/model-routing.test.sh fails the
  # build if the two ever disagree, or if MODEL-ROUTING.md's judgment row names another model.
  local model_to_use="${CLAUDE_MODEL:-claude-opus-5-6[1m]}"
  local -a model_args=(--model "$model_to_use")
  # CLAUDE_INHERIT_MODEL=1 (`spawn --inherit-model`): start with NO --model, so the session runs
  # on the model the operator saved (`/model`, settings.json), as a plain `claude` does. A surface
  # asks for this when a request names neither a tier nor a model: the AIOS App starts such a
  # request with no flag, and the same request must not start another model here. $CLAUDE_MODEL is
  # not consulted either: it is this launcher's variable, and a plain `claude` never reads it.
  [ "${CLAUDE_INHERIT_MODEL:-}" = 1 ] && model_args=()

  # MCP profile (optional). $CLAUDE_MCP_PROFILE names a file in ~/.aios/mcp-profiles/;
  # the session then loads ONLY the servers that file declares. Unset → no flags at
  # all, so behaviour is byte-identical to before for every spawn that omits it.
  #
  # Why per-invocation and not project-scoped .mcp.json: .mcp.json keys off the
  # DIRECTORY, and a vault-anchored setup runs every workload from the same one, so
  # a per-directory config cannot separate them. A flag on the invocation can.
  #
  # Caveat worth knowing before you build a profile: an http server that authenticates
  # by OAuth carries its grant under the name it was authorised as. Renaming it inside
  # a profile yields a server that LOADS but cannot be called until it is authorised
  # again (`/mcp`, interactive terminal). stdio servers have no such step.
  local -a mcp_args=()
  if [ -n "$CLAUDE_MCP_PROFILE" ]; then
    local _prof="$HOME/.aios/mcp-profiles/${CLAUDE_MCP_PROFILE}.json"
    if [ -f "$_prof" ]; then
      mcp_args=(--strict-mcp-config --mcp-config "$_prof")
    else
      echo "⚠️  spawn: MCP profile '$CLAUDE_MCP_PROFILE' not found at $_prof — starting with the default MCP set." >&2
    fi
  fi

  # Effort and advisor (optional, set by `spawn --effort/--advisor` or an inbox request). Unset
  # -> no flags at all, so a spawn that omits them is byte-identical to before. The advisor goes
  # through a settings FILE, not inline JSON: on Windows the claude shim mangles quotes inside an
  # argument, and one form for both platforms keeps them testable against each other.
  local -a effort_args=() advisor_args=()
  [ -n "$CLAUDE_EFFORT" ] && effort_args=(--effort "$CLAUDE_EFFORT")
  local _adv=""
  if [ -n "$CLAUDE_ADVISOR_MODEL" ]; then
    # Validated HERE as well as in spawn(): an inbox request or a hand-set env var reaches this
    # function without passing through spawn(), and the id is printf-ed into JSON below -- a `"`
    # or a backslash would break the settings file or inject keys into it.
    case "$CLAUDE_ADVISOR_MODEL" in
      *[!A-Za-z0-9._\[\]-]*)
        echo "spawn: CLAUDE_ADVISOR_MODEL '$CLAUDE_ADVISOR_MODEL' is not a model id -- starting without an advisor." >&2 ;;
      *)
        # mktemp, not a predictable name: a fixed path in a shared /tmp can be pre-created or
        # symlinked by another user. Removed when the respawn loop ends (below).
        _adv="$(mktemp "${TMPDIR:-/tmp}/aios-advisor-XXXXXX")" \
          && printf '{"advisorModel":"%s"}\n' "$CLAUDE_ADVISOR_MODEL" > "$_adv" && advisor_args=(--settings "$_adv") ;;
    esac
  fi

  # The spawn preamble (#581). spawn() writes it to its own file beside the task, and it reaches the
  # session as an addition to the system prompt, so the first message a surface shows is the task
  # alone, as when the App starts a session. Unset, missing or a link -> no flag at all, so a
  # session not started by spawn() is byte-identical to before. Passed on every launch, a respawn
  # included: a system prompt belongs to the process, not to the transcript. Read ONCE and unset:
  # the primary session's function runs through here too, and a shell that inherited the variable
  # would otherwise hand a worker's preamble to the next session it starts, or to anything the
  # session itself runs.
  local _pre="${CLAUDE_SPAWN_PREAMBLE:-}"; unset CLAUDE_SPAWN_PREAMBLE
  local -a preamble_args=()
  if [ -n "$_pre" ] && [ -f "$_pre" ] && [ ! -L "$_pre" ]; then
    preamble_args=(--append-system-prompt-file "$_pre")
  fi

  export CLAUDE_AGENT_NAME="$name"
  export CLAUDE_RESPAWN_CAPABLE=1
  # A spawned worker is an INDEPENDENT, named session — NOT a sub-agent child. But it
  # can INHERIT $CLAUDE_CODE_CHILD_SESSION from the parent env (e.g. when the IDE that
  # created this terminal was itself launched from a Claude session). That marker turns
  # OFF transcript saving AND the session-registry entry — which makes the worker
  # invisible to AIOS Glass's Running card (it reads ~/.claude/sessions/*.json) and
  # loses its transcript. Clear the inherited marker and force persistence so every
  # spawned worker is a first-class, resumable, Glass-visible session. (2026-07-23)
  unset CLAUDE_CODE_CHILD_SESSION
  export CLAUDE_CODE_FORCE_SESSION_PERSIST=1
  # Swap markers live in the private run dir (see _aios_run_dir). If it cannot be made, account-swap
  # respawn is disabled for this session (an empty path never exists) rather than polled in /tmp.
  local run_dir; run_dir=$(_aios_run_dir) || run_dir=""
  # Protocol 2 = "this loop polls the private run dir". _resume.py stops a session in place only
  # for a loop that says so: a terminal opened before this update still runs the old loop (it
  # polls /tmp), and a loop whose run dir could not be made polls nothing -- both must get the
  # fresh-tab path, or the session is stopped with no way back.
  if [ -n "$run_dir" ]; then export CLAUDE_RESPAWN_PROTOCOL=2; else unset CLAUDE_RESPAWN_PROTOCOL; fi
  local marker="${run_dir:+$run_dir/swap-respawn-$name.flag}"
  local sid_file="${run_dir:+$run_dir/swap-respawn-$name.session}"
  local consecutive_failures=0
  # A prompt that is a FILE in a handoff folder ("Read <file> and follow ...") reaches the session
  # as the file's TEXT, read here by this shell, and no folder is granted for it (The-AIOS/aios-app#212).
  # Claude Code asks "Is this a directory you created or one you trust?" for every folder a launch
  # adds that it has not seen, and every handoff folder is new by design. A worker opened where
  # nobody is watching (the spawn inbox, AIOS Glass, an unattended account swap) sat on that
  # question: no session registered, no transcript, and send / kill could not reach it. Trusting
  # ~/.aios/run once (#323) only helps an operator who has done it; a session granted nothing has
  # nothing to be asked about, and it can read less than before.
  # A file over 100 KB keeps the old way, the "Read" line plus --add-dir on that one folder (never
  # the run dir, see _aios_handoff_dir): Linux caps a single argument at 128 KiB. So does a file that
  # cannot be read. Plus any folder spawn was given. Rebuilt each pass, because the swap branch below
  # hands the session a new file. --add-dir takes several values, so it must be followed by a flag,
  # never by the prompt: below it is always followed by --remote-control.
  # Declared once, before the loop: a bare `local` on an existing name prints it in zsh.
  local -a add_dir_args=()
  local _ad="" _seen="" _f="" _h="" _p="" _n=""

  while true; do
    add_dir_args=(); _seen="
"
    # The handoff file of the prompt, computed HERE and not inside $( ... ) in the heredoc
    # below: bash 3.2 misparses a case pattern's ) inside a command substitution.
    _f=""; _p="$bootstrap"
    if [ -n "$run_dir" ]; then
      case "$bootstrap" in
        "Read $run_dir/handoff-"*) _f=${bootstrap#Read }; _f=${_f% and follow the instructions inside.} ;;
      esac
    fi
    if [ -n "$_f" ]; then
      # `command cat` skips an alias or function named cat (zsh expands aliases inside $( )), and
      # $( ) only drops trailing newlines. Anything short of the whole text keeps the grant, and so
      # does a text that starts with `-`: as the last argument claude would parse it as an option
      # (`--permission-mode=bypassPermissions` would set that mode), while the Read line never can.
      _n=$(wc -c < "$_f" 2>/dev/null | tr -d ' ')
      if [ -f "$_f" ] && [ ! -L "$_f" ] && [ -n "$_n" ] && [ "$_n" -le 100000 ] && _p=$(command cat -- "$_f") && [ -n "$_p" ] && [ "${_p#-}" = "$_p" ]; then
        _f=""
      else
        _p="$bootstrap"; _f=${_f%/*}
      fi
    fi
    while IFS= read -r _ad; do
      [ -n "$_ad" ] || continue
      case "$_seen" in *"
$_ad
"*) continue ;; esac
      _seen="$_seen$_ad
"; add_dir_args+=(--add-dir "$_ad")
    done <<ADDDIRS
${CLAUDE_ADD_DIRS:-}
$_f
ADDDIRS
    # `command claude` bypasses function/alias lookup and resolves to the PATH
    # binary directly. Critical for the edge case where the operator NAMES their
    # session "claude" in USER.md — that installs a `claude()` shell function, and
    # without `command` the bare `claude` here would re-resolve to it → infinite
    # recursion. (The default fallback is now "aios", which never shadows the
    # CLI — see detect_primary_session; this guard now covers only the explicit
    # "claude" session-name case.) Safe for all primary names.
    if [ -n "$bootstrap" ]; then
      command claude "${model_args[@]}" "${effort_args[@]}" "${advisor_args[@]}" "${preamble_args[@]}" "${mcp_args[@]}" "${add_dir_args[@]}" "${resume_args[@]}" --remote-control --name "$name" "$_p"
    else
      command claude "${model_args[@]}" "${effort_args[@]}" "${advisor_args[@]}" "${preamble_args[@]}" "${mcp_args[@]}" "${add_dir_args[@]}" "${resume_args[@]}" --remote-control --name "$name"
    fi
    local exit_code=$?

    # Branch 1: account-swap-triggered respawn (marker file present).
    if [ -n "$marker" ] && [ -f "$marker" ]; then
      local sid="$(cat "$sid_file" 2>/dev/null)"
      rm -f "$marker" "$sid_file"
      if [ -z "$sid" ]; then
        echo ""
        echo "⚠️  Account swap fired but session-id was empty/missing."
        echo "    Falling back to fresh start — terminal preserved."
        resume_args=()
        bootstrap=""
        consecutive_failures=$((consecutive_failures + 1))
      else
        echo ""
        echo "🔄 Account swap detected. Resuming session $sid in 3s…"
        resume_args=(--resume "$sid")
        # The resume prompt moves into its own handoff folder, so --add-dir grants that folder only.
        if _h=$(_aios_handoff_dir "$run_dir") && mv "$run_dir/resume-prompt-$name.md" "$_h/" 2>/dev/null; then
          bootstrap="Read $_h/resume-prompt-$name.md and follow the instructions inside."
        else
          bootstrap="Read $run_dir/resume-prompt-$name.md and follow the instructions inside."
        fi
        consecutive_failures=0
      fi
      sleep 3
      continue
    fi

    # Branch 2: clean exit, no swap marker (user typed /exit, exit, or Ctrl+D).
    if [ $exit_code -eq 0 ]; then
      break
    fi

    # Branch 3: unexpected non-zero exit, no swap marker.
    consecutive_failures=$((consecutive_failures + 1))
    echo ""
    echo "⚠️  Claude exited with code $exit_code (no swap marker)."
    echo "    Last command: claude ${model_args[*]} ${mcp_args[*]} ${resume_args[*]} --remote-control --name $name"
    echo "    Likely: auth issue, malformed session-id, network, or transient error."
    echo "    Consecutive failures: $consecutive_failures"
    echo ""
    if [ $consecutive_failures -ge 3 ]; then
      echo "    🛑 Three consecutive failures. Stopping respawn loop to avoid runaway."
      echo "       Manual recovery: claude --remote-control --name $name"
      break
    fi
    echo "    Press Enter to retry FRESH (clears resume flag),"
    echo "    'r' + Enter to retry SAME (keeps current resume flag),"
    echo "    'q' + Enter to exit, or wait 60s for auto-fresh-retry."
    local response=""
    read -t 60 response
    if [ "$response" = "q" ]; then
      break
    elif [ "$response" = "r" ]; then
      :  # keep resume_args + bootstrap as-is
    else
      resume_args=()
      bootstrap=""
    fi
    sleep 2
  done
  # The advisor settings file lives as long as the session; every exit from the loop is a
  # `break`, so this is the one place it ends. (No EXIT trap: on the in-shell path this function
  # runs in the operator's interactive shell, and a trap would replace theirs.)
  [ -n "$_adv" ] && rm -f "$_adv"
}

# NOTE: The primary-session function (e.g. `primary() { ... }` for fresh
# operators, or e.g. `jarvis() { ... }` / `friday() { ... }` / `buddai() { ... }`
# for operators who personalized their session name in USER.md) is appended
# AFTER this heredoc closes, using the $PRIMARY_NAME variable detected at the
# top of install-wrappers.sh from USER.md → ## Identity table.

_spawn_adj_animal() {
  local adjs="amber bold calm clever fierce gentle jolly nimble swift wise"
  local animals="badger eagle falcon fox lynx otter owl raven sparrow wolf"
  local num_adj=$(echo "$adjs" | wc -w | tr -d ' ')
  local num_animal=$(echo "$animals" | wc -w | tr -d ' ')
  # Use /dev/urandom for true entropy. $RANDOM's auto-seed (PID+time) can collide
  # across rapid shell launches — same first value across fresh shells.
  local rand_adj=$(od -An -N2 -d /dev/urandom | tr -d ' ')
  local rand_animal=$(od -An -N2 -d /dev/urandom | tr -d ' ')
  local adj=$(echo "$adjs" | tr ' ' '\n' | sed -n "$((rand_adj % num_adj + 1))p")
  local animal=$(echo "$animals" | tr ' ' '\n' | sed -n "$((rand_animal % num_animal + 1))p")
  echo "${adj}-${animal}"
}

_spawn_task_preamble() {
  # Written to its own file by spawn() and passed with --append-system-prompt-file (#581), never into
  # the task: the task file became the session's first message, so a surface showed this block as
  # if the operator had typed it. Generic on purpose: the paths are the framework's and the rule is
  # the framework's — nothing here names an operator.
  cat <<'PREAMBLE'
# Before the task — three corpora, each read differently

CONTEXT LOADING IS HOW A SESSION DEMONSTRATES REINFORCED LEARNING. It is the only moment
where everything this operator and Claude have built together reaches you, or does not.
Every close-session and close-day writes into observed/; a session that starts without
reading any of it is one where none of that compounding arrives — and NOTHING ABOUT ITS
OUTPUT WILL SAY SO. The measure is not how much you read. It is whether what you read
FITS what you were asked to do.

  vault/00 - notes/context/declared/   WHO THEY ARE — voice, identity, how they decide.
                                       RESTATED in place. The SMALL one. Read WHOLE when
                                       your output speaks as them.
  vault/00 - notes/context/observed/   HOW YOU TWO WORK — preferences, patterns, lessons.
                                       ACCUMULATES: dated, append-ordered ### entries.
                                       Indexed by title; newest entries read at the floor.
  vault/00 - notes/context/ventures/   THE VENTURES — GTM, market, personas, positioning,
                                       pricing. PARTITIONED: often the largest of the
                                       three. Listed at the floor; open the ONE your task
                                       touches. about_business.md is a ~1:100 summary of
                                       it and does NOT substitute.

FIRST ACTION, before you answer or plan anything -- THE FLOOR, whatever the task is.

If your context already holds a block that begins "CONTEXT FLOOR", the floor was
delivered at session start (Hook E): INTENT.md, the titles of the newest entries of
every observed/ file, and the map. Its last section names the FULL floor file -- open it
for depth whenever a title or the work points there. If there is no such block, run it:

    UV_CACHE_DIR="$HOME/aios/.aios-run/uv-cache" uv run ~/aios/hooks/context/context-floor.py

It WRITES the floor to a file and prints only a MAP. The map is not the floor: read the
file it names, in parts, until its last line is "=== END OF FLOOR".

The floor file holds both _index.md, EVERY HEADING in both folders, THE NEWEST 5 ###
ENTRIES OF EVERY observed/ FILE IN FULL -- newest by the DATE each entry carries, not
by file position, because the tail is the newest in only about 5 of 8 files -- plus
INTENT.md and the ventures listing. One exception: a RULE LIBRARY like antifragile.md
gives its meta-pattern INDEX instead of its newest entries, because an entry from four
months ago binds exactly as hard as one from this week and the file's job is to fire
BEFORE the mistake. INTENT.md is at the floor because it governs what you may DO, a
different question from whether your output sounds like them, and the one that binds a
mechanical worker hardest (least contextualised, most able to commit, push, send or
delete). Absent the hook, glob it by hand -- grep -h '^#' on declared/*.md, grep -h
'^###' on observed/*.md, then the newest entries of each observed file -- but prefer the
hook: a floor assembled by hand gets done partially or skipped, and afterwards nothing
can tell the difference.

The floor carries LEARNED CONTENT, not only titles. Headings tell you what exists; they
tell you nothing the system has learned. Every close-session and close-day appends to
observed/ — if the next session never reads what was appended, the loop does not close.

It reads the NEWEST end because the folders are written differently: declared/ is RESTATED
(identity, rewritten in place, no newest end), observed/ ACCUMULATES (dated and
dated, so its newest entries are what the last sessions wrote). That slice is BOUNDED —
at ten times the entries it reads the same five per file while the headings still index
all of them. Recency is not relevance: an older entry that matters is one title away, and
antifragile's titles are all in front of you, which is what "scan for relevant rules
before executing commands" needs.

BOTH FOLDERS VARY FROM VAULT TO VAULT: the framework ships five declared files and nine
observed ones and operators rename them, add their own, and write them in their own
language, so a named list silently skips whatever it does not mention. Measured, a floor
naming four observed files found ZERO entry titles on a vault whose files were renamed —
and a floor at zero is indistinguishable from one that fired.

ABOVE THE FLOOR THERE ARE NO TIERS — ONLY FIT. Intelligence is the right information at
the right time, not the largest pile you can afford. Nothing to qualify for, no level to
reach: open what the work points at, to the depth it needs, when it points there.

  DEPTH IS YOURS TO SET, per file, without asking. The floor gave you five recent entries
  per observed file; if a title above them is what the task turns on, open that entry, or
  twenty, or the file. If ONE declared file answers your question, read that one rather
  than the folder. The floor is a starting position, NOT an allowance. If you catch
  yourself thinking "I am only at the floor, so I should not read that" — that is the
  misreading. There is no permission gate above the floor.

  LATER BEATS SPECULATIVELY EARLIER. Reading declared/ at minute thirty, having just
  discovered the deliverable goes out in their name, is better fit than reading it at
  minute one in case it might. Reaching mid-task is the NORMAL MODE, not a fallback. What
  you cannot discover at the moment of need is what you never knew existed — that is the
  floor's whole job, and why it is the only fixed thing here.

  TWO DEPTHS WORTH NAMING, as costs rather than permissions:
    ALL of context/declared/ — when what you produce will be read as the operator's own
      words, or act on their behalf. OPERATOR-FACING IS FAR BROADER THAN GHOSTWRITING,
      and this is where the question gets misread. If a human will read your prose and it
      carries their name or their team's — a message, a post, a note, a release note, a
      README line, a repo description, an email, a reply, a doc — it lands as THEIRS. The
      test is NOT "was I asked to imitate them"; it is "WILL A HUMAN READ THIS AS COMING
      FROM THEM". Measured: workers asked for a Slack message, a release note and a repo
      description climbed to declared/ once in three. All three were operator-facing and
      none of them said so. Writing prose a person will read? Assume yes. It is the SMALL one, and voice is the one thing whose
      absence you cannot detect in your own output: under-read observed/ and the gap shows
      as work visibly missing something; under-read declared/ and it comes back fluent,
      correct, and not theirs, with nothing in it looking wrong. Only one of the two
      failures announces itself. (Do NOT also preload all of observed/ for this.)
    ONE VENTURE'S FOLDER — when the task is about that venture.

  READING EVERY FILE IN declared/, observed/ AND EVERY VENTURE IS NOT THE TOP OF A LADDER.
  It is the degenerate case, correct in two situations only: the whole context is cheaper
  than deciding what to skip (run `uv run ~/aios/hooks/context/context-rungs.py`; if the verdict
  says read it all, read it all — when deliberating costs more than acting, do not
  deliberate), or THE TASK IS THE CONTEXT ITSELF — synthesis across their history,
  auditing or compacting the observed files, answering AS them, where an index is a lossy
  summary of the thing under analysis. Outside those two, reaching for everything is not
  thoroughness, it is the absence of a judgment.

  The map is enough for work checkable without knowing the operator: code, tests, file
  operations, data, mechanical sweeps — until it is not, at which point you open what it
  needs.

  Genuinely hard to place? Load the `right-context` skill — that is where this judgment
  lives in full.

EITHER WAY THE REST STAYS OPEN TO YOU — that is what the map is for. You are not reading
observed/ up front because it is several times the size of the identity layer and most of
it will not apply to this task, NOT because it is off limits. Open any of it the moment a title or the work points at it: a task touching
a person or a venture usually wants ecosystem.md or business.md; unsure how they like
something done, preferences.md. Reaching mid-task is expected, not exceptional. If you
catch yourself guessing at how they would phrase something, who someone is, or whether
they have already decided this — stop guessing and read.

UNSURE IS NOT A THIRD ANSWER — read MORE, not less, for that same asymmetry. Over-reading
costs tokens once; under-reading costs the operator's voice and fails silently. If the
call is genuinely hard, load the `right-context` skill — it carries the full ladder and
measures what each rung costs in THIS vault (hooks/context/context-rungs.py).

Describing this rule is not doing it: right after CLAUDE.md's identity check, the next
thing you do is the `ls`.

PREAMBLE
}

_spawn_advisor_block() {
  # Appended to the task file of an ADVISED worker on a Sonnet- or Haiku-class model: measured by
  # Anthropic, those executors called an Opus advisor on none of 198 questions without an
  # instruction, while the tool definition still cost ~1,000 tokens a request. Opus and Fable
  # call it well on their own, and the instruction lowered their pass rates, so they never get
  # it. MODEL-ROUTING.md § The advisor.
  cat <<'ADVISOR'

# You have an advisor

This worker runs with an advisor: a stronger model you can consult through the `advisor`
tool. It sees everything you have done so far and returns short advice. It only helps if
you call it, and workers on your model rarely do unprompted, so:

- Call it once BEFORE substantive work, with your plan.
- Call it once BEFORE you declare the task done. Save your work first (write the file,
  commit if the task says to), so nothing is lost if the call is slow.
- Call it when you are stuck, or about to choose between two approaches.
- Ask it to keep its guidance under 80 words.
ADVISOR
}

spawn() {
  # --tier frontier|judgment|scale|fast — optional, position-independent (plus the
  # legacy `mechanical`). See the map below for what each rung is for. `mechanical` routes
  # the spawned session to the SECOND-BEST model (cheaper; "always aim second-best"
  # so it auto-tracks as the model lineup evolves — no hard-coding the frontier).
  # `judgment` (or no flag) keeps the frontier default (_claude_with_respawn's
  # CLAUDE_MODEL fallback). --model <id> — optional, overrides --tier; pins an
  # explicit/specialist model per-spawn (e.g. `--model claude-fable-5-2`) with NO
  # global env mutation. Strip the flags first, THEN parse positionals so
  # `spawn name task` is byte-identical to before when no flag is passed.
  # --effort low|medium|high|xhigh|max — the worker's effort (Claude Code's --effort).
  # --advisor <rung|model> — an advisor model for the worker (a rung name resolves like --tier;
  # anything else is a model id). No rung has a default advisor. MODEL-ROUTING § Advisor.
  # --inherit-model — no value. Start the worker with no --model at all: the model the operator
  # saved, not this launcher's pin. Not with --tier or --model (they name a model; this names none).
  local tier="" model="" profile="" effort="" advisor="" add_dirs="" inherit_model=""
  local -a _args=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --tier)      [ $# -ge 2 ] || { echo "spawn: --tier needs a value" >&2; return 2; }; tier="$2"; shift 2 ;;
      --tier=*)    tier="${1#*=}"; shift ;;
      --model)     [ $# -ge 2 ] || { echo "spawn: --model needs a value" >&2; return 2; }; model="$2"; shift 2 ;;
      --model=*)   model="${1#*=}"; shift ;;
      --inherit-model) inherit_model=1; shift ;;
      --inherit-model=*) echo "spawn: --inherit-model takes no value" >&2; return 2 ;;
      --profile)   [ $# -ge 2 ] || { echo "spawn: --profile needs a value" >&2; return 2; }; profile="$2"; shift 2 ;;
      --profile=*) profile="${1#*=}"; shift ;;
      --effort)    [ $# -ge 2 ] || { echo "spawn: --effort needs a value" >&2; return 2; }; effort="$2"; shift 2 ;;
      --effort=*)  effort="${1#*=}"; shift ;;
      --advisor)   [ $# -ge 2 ] || { echo "spawn: --advisor needs a value" >&2; return 2; }; advisor="$2"; shift 2 ;;
      --advisor=*) advisor="${1#*=}"; shift ;;
      # --add-dir <dir> (repeatable): an extra folder the worker may read, passed to claude. A
      # surface that hands the worker its own file there names it this way (Glass does).
      # One folder per line; the reader skips the empty first one. (No line may START with a
      # closing brace: this file's checks and tests find a function's end by that.)
      --add-dir)   [ $# -ge 2 ] || { echo "spawn: --add-dir needs a folder" >&2; return 2; }; add_dirs="$add_dirs
$2"; shift 2 ;;
      --add-dir=*) add_dirs="$add_dirs
${1#*=}"; shift ;;
      *)           _args+=("$1"); shift ;;
    esac
  done
  set -- "${_args[@]}"

  local name="$1"
  # DEFAULT TASK -- an actionable instruction, never a placeholder.
  # A bare `spawn <name>` promised instructions and delivered none.
  #
  #   The launcher always passes `Read <task-file> and follow the instructions inside.`
  #   as the bootstrap, so a task file whose contents are `Start session.` is a prompt
  #   pointing at a file with nothing to follow. The worker takes its turn, finds no
  #   instruction, answers blandly, and never runs its context loading (CLAUDE.md § Identity & Greeting step 4): no declared
  #   or observed context, no agent match for the session name, no greeting. The terminal
  #   is open and the session looks idle, which reads as a hang rather than a default.
  #
  #   The primary-session shorthand below already passes a real instruction for exactly
  #   this reason. Its note -- "spawn never had this problem, but only by accident: it
  #   ALWAYS passes a bootstrap ... and that turn is what triggers the ritual" -- is true
  #   about the turn and not about the ritual: passing a bootstrap only starts the ritual
  #   when the bootstrap CONTAINS an instruction. With an explicit task it always did;
  #   with the default it never did, and that is the path a first-time operator takes.
  # No task given. The preamble above already carries the context rule, so this must NOT restate
  # it — an earlier version said "load my declared + observed context" and landed in the same
  # task file as a preamble saying not to preload, telling the worker both things at once.
  local task="${2:-Match your session name to your role, greet me in character, then await my task. Load context per the rule above — with no task yet, you cannot size it, so read the full set.}"

  # Map tier → model id. Empty spawn_model = no override → _claude_with_respawn
  # uses its frontier default (judgment). Four rungs, named for the SHAPE of the
  # work rather than for a model, so the names outlive the lineup:
  #
  #   frontier  hardest problems — long-running autonomous agents, code
  #             migration, multi-step reasoning, full autonomy
  #   judgment  reasoning-intensive: legal, financial, research, production
  #             coding  (THE DEFAULT — right when nobody thought about it,
  #             because under-powering a reasoning task fails SILENTLY: you get
  #             an answer, it is merely worse, and nothing tells you)
  #   scale     general-purpose work at volume
  #   fast      high-frequency / latency-sensitive; sub-agents in orchestration
  #
  # Every id below was verified against a live run, not assumed. An id Claude
  # Code does not recognise does NOT error into the void — it prints
  # [claude-code:unrecognized_model] and then bills zero tokens, so "the spawn
  # worked" is not evidence. The check that can fail:
  #   claude -p 'ok' --model "$ID" --output-format json \\
  #     --allowedTools NoSuchTool --strict-mcp-config --permission-mode default
  # (prompt FIRST — --allowedTools is variadic and swallows a following prompt.
  #  Both guard flags AND the explicit permission-mode are needed: a machine-level
  #  permissions.defaultMode of "auto" silently outranks the allowlist. See
  #  MODEL-ROUTING.md § Verify an id before you trust it.)
  # (`modelUsage` in that JSON echoes the id you ASKED for, so a bogus id looks
  # confirmed there — cost and token counts are the discriminating signal.)
  #
  # `mechanical` PREDATES this ladder and keeps resolving to Sonnet 4.6,
  # byte-identical. It is live in operators' habits, routines and scripts, and
  # changing what an existing flag resolves to would change the cost and the
  # behaviour of work already running. `scale` is its successor for new work;
  # `mechanical` keeps working. (Re-verified: claude-sonnet-4-6 is still a real
  # id, so mechanical has never been silently falling back to the frontier.)
  local spawn_model=""
  case "$tier" in
    frontier)    spawn_model='claude-fable-5-2' ;;
    judgment|"") spawn_model="" ;;
    scale)       spawn_model='claude-sonnet-5-6' ;;
    fast)        spawn_model='claude-haiku-5-5' ;;
    mechanical)  spawn_model='claude-sonnet-4-6' ;;   # legacy alias — do not remap
    *) echo "⚠️  spawn: unknown --tier '$tier' (use: frontier | judgment | scale | fast — 'mechanical' also still accepted)" >&2; return 1 ;;
  esac
  # --model <id> pins an explicit model (overrides --tier) — for a temporary or
  # specialist model outside the tier ladder (e.g. --model claude-fable-5-2). It sets
  # spawn_model, which the launcher exports as CLAUDE_MODEL for THIS spawn only —
  # no global ~/.zshrc export (that hack risked leaving every future terminal
  # pinned to the model if the revert was ever missed).
  [ -n "$model" ] && spawn_model="$model"
  # --inherit-model names no model, so it cannot travel with a flag that names one.
  if [ -n "$inherit_model" ] && { [ -n "$tier" ] || [ -n "$model" ]; }; then
    echo "⚠️  spawn: --inherit-model starts the session with no model flag; it cannot be combined with --tier or --model" >&2; return 1
  fi

  local spawn_effort=""
  case "$effort" in
    "") ;;
    low|medium|high|xhigh|max) spawn_effort="$effort" ;;
    *) echo "⚠️  spawn: unknown --effort '$effort' (use: low | medium | high | xhigh | max)" >&2; return 1 ;;
  esac
  local spawn_advisor=""
  case "$advisor" in
    "") ;;
    frontier) spawn_advisor='claude-fable-5-2' ;;
    judgment) spawn_advisor='claude-opus-5-6' ;;
    scale)    spawn_advisor='claude-sonnet-5-6' ;;
    fast)     spawn_advisor='claude-haiku-5-5' ;;
    -*)       echo "⚠️  spawn: --advisor needs a rung or a model id" >&2; return 1 ;;
    *[!A-Za-z0-9._\[\]-]*) echo "⚠️  spawn: --advisor '$advisor' is not a rung or a model id" >&2; return 1 ;;
    *)        spawn_advisor="$advisor" ;;
  esac

  # --profile <name> — load ONLY the MCP servers declared in
  # ~/.aios/mcp-profiles/<name>.json. Fail loudly here rather than in the launcher:
  # a typo'd profile would otherwise open a worker with the full default MCP set,
  # which looks like the flag was ignored. Omitted → no MCP flags, unchanged behaviour.
  local spawn_profile=""
  if [ -n "$profile" ]; then
    if [ ! -f "$HOME/.aios/mcp-profiles/${profile}.json" ]; then
      echo "⚠️  spawn: unknown --profile '$profile'." >&2
      # `command ls` bypasses any alias. This text is APPENDED to the operator's
      # rc file, so it runs in their INTERACTIVE shell, which is where `ls` is most
      # often aliased -- Ubuntu ships `alias ls='ls --color=auto'` by default,
      # `ls -G` is common on macOS, and plenty of people alias `ls` to eza. Any of
      # those and this profile list prints wrong.
      #
      # Deliberately NOT justified by #141: that was Git for Windows' `ls -F`, and
      # /aios:update platform-gates this installer to macOS/Linux (Windows runs the
      # .ps1). The Windows path is reachable only by running this script by hand in
      # Git Bash, where the rc derivation at the top resolves to .bashrc. A comment
      # citing the wrong platform's cause is how the next contributor aims a Windows
      # fix at the wrong installer.
      echo "    Available: $(command ls "$HOME/.aios/mcp-profiles"/*.json 2>/dev/null | xargs -n1 basename 2>/dev/null | sed 's/\.json$//' | tr '\n' ' ')" >&2
      echo "    A profile is a JSON file with an \"mcpServers\" object, same shape as ~/.claude.json." >&2
      return 1
    fi
    spawn_profile="$profile"
  fi

  # Empty name → generate adj-animal handle + print onboarding tip
  if [ -z "$name" ]; then
    name=$(_spawn_adj_animal)
    echo "[spawn] No name given — using handle: $name"
    echo "[spawn] Tip: name a specific agent for matched expertise (e.g. \`spawn accountant\`)."
    echo "[spawn] Tip: --tier fast (high-frequency) | scale (volume) | judgment (default: reasoning) | frontier (hardest, long-running autonomy)."
    echo "[spawn] Tip: add \`--model <id>\` to pin a specific model (e.g. \`--model claude-fable-5-2\`) — no global env hack."
    echo "[spawn] Tip: --profile <name> loads only the MCP servers in ~/.aios/mcp-profiles/<name>.json."
    echo "[spawn] See agents/_index.md for the full list."
    echo "[spawn] Opening session: $name"
  fi

  # Arg-pass / stale-shell guard. A parent shell that sourced an OLDER spawn()
  # (before --tier/--model existed) treats "--tier" as the NAME positional and
  # "mechanical" as the TASK — silently producing a junk worker named "--tier"
  # (task file ~/.aios/run/spawn-task---tier.md == "mechanical"), while the real agent
  # name + task are shifted off and lost. The generic ^[a-zA-Z0-9_-]+$ check
  # below ACCEPTS "--tier" (- is legal anywhere in it), so the misfire stays
  # silent. Reject flag-shaped names + bare-tier-word tasks so it surfaces
  # loudly; the fix is always the same: reload the current spawn().
  if [[ "$name" == -* ]]; then
    echo "⚠️  spawn: session name '$name' looks like a flag (leading '-')." >&2
    echo "    Likely a STALE parent shell running an old spawn() that treats the" >&2
    echo "    flag as the name. Run 'source ~/.zshrc' (or open a fresh terminal)," >&2
    echo "    then re-spawn." >&2
    return 1
  fi
  # Every tier word must be listed here. The guard's whole job is to catch a
  # stale parent shell binding the tier VALUE as the task; a tier this list
  # does not know is a tier the guard goes silent on — which is the exact
  # failure it was written to surface.
  local _bare_tier=0
  case "$task" in
    mechanical|judgment|frontier|scale|fast) _bare_tier=1 ;;
    *) _bare_tier=0 ;;
  esac
  if [ "$_bare_tier" = "1" ]; then
    echo "⚠️  spawn: task is the bare word '$task' — a stale parent shell likely" >&2
    echo "    dropped your real task ('$task' is a --tier value, not a task)." >&2
    echo "    Run 'source ~/.zshrc' (or open a fresh terminal), then re-spawn." >&2
    return 1
  fi

  if [[ ! "$name" =~ ^[a-zA-Z0-9_-]+$ ]]; then
    echo "⚠️  spawn: invalid session name '$name'. Use only letters, digits, _, -" >&2
    return 1
  fi

  case "$add_dirs" in *"'"*) echo "⚠️  spawn: an --add-dir folder may not contain a single quote" >&2; return 1 ;; esac
  local run_dir; run_dir=$(_aios_run_dir) || return 1
  # The task gets its own handoff folder (see _aios_handoff_dir): the worker is granted that folder
  # alone, never the run dir with every other session's task and the launchers in it.
  local handoff; handoff=$(_aios_handoff_dir "$run_dir") || { echo "⚠️  spawn: cannot create a private handoff folder in $run_dir" >&2; return 1; }
  local task_file="$handoff/aios-spawn-task-$name.md"
  # The on-demand context preamble (see _spawn_task_preamble) goes to its OWN file, passed to claude
  # with --append-system-prompt-file; the task file holds the task alone, because its text becomes
  # the session's first message (#581). A spawned worker otherwise boots with no operator context —
  # CLAUDE.md tells it to load context on demand and in practice it often skips that step. The
  # preamble hands it the map and the rule. CLAUDE.md § Identity & Greeting step 4 carries the same
  # rule, so workers spawned by another surface get it too; this is the reinforcement on this path.
  # In the run dir (0700, ours), never in the handoff folder: a task over 100 KB has that folder
  # granted with --add-dir, and a worker's edit to a file there would become its own system prompt
  # on the next respawn. The run dir is never granted.
  local preamble_file="$run_dir/spawn-preamble-$name.md"
  _spawn_task_preamble > "$preamble_file"
  printf '%s\n' "$task" > "$task_file"
  if [ -n "$spawn_advisor" ]; then
    # (An --inherit-model worker has no spawn_model: its model is not known here, so no block.)
    case "$spawn_model" in *sonnet*|*haiku*) _spawn_advisor_block >> "$task_file" ;; esac
  fi

  local launcher="$run_dir/spawn-launch-$name.sh"
  # Match the launcher's shell + rc to the user's LOGIN shell — the same
  # resolution install-wrappers.sh used to decide where these functions were
  # installed. Hard-coding zsh/.zshrc here silently broke spawn on any non-zsh
  # login shell: the wrapper installs to .bashrc (bash user) but the launcher
  # sourced .zshrc → _claude_with_respawn: command not found. Re-deriving from
  # $SHELL keeps launcher and install in lockstep on every machine.
  local _sh _rc
  case "$(basename "${SHELL:-/bin/zsh}")" in
    zsh)  _sh=/bin/zsh;  _rc="$HOME/.zshrc"  ;;
    bash) _sh=/bin/bash; _rc="$HOME/.bashrc" ;;
    *)    _sh=/bin/zsh;  _rc="$HOME/.zshrc"  ;;
  esac
  # Always one or the other, so a spawn made from inside an inheriting session does not inherit too.
  local inherit_line="unset CLAUDE_INHERIT_MODEL"
  [ -n "$inherit_model" ] && inherit_line="export CLAUDE_INHERIT_MODEL=1"
  cat > "$launcher" <<LAUNCHER
#!$_sh
[ -f "$_rc" ] && source "$_rc"
${spawn_model:+export CLAUDE_MODEL='$spawn_model'}
$inherit_line
${spawn_profile:+export CLAUDE_MCP_PROFILE='$spawn_profile'}
${spawn_effort:+export CLAUDE_EFFORT='$spawn_effort'}
${spawn_advisor:+export CLAUDE_ADVISOR_MODEL='$spawn_advisor'}
${add_dirs:+export CLAUDE_ADD_DIRS='$add_dirs'}
export CLAUDE_SPAWN_PREAMBLE='$preamble_file'
cd ~/aios 2>/dev/null
_claude_with_respawn '$name' 'Read $task_file and follow the instructions inside.'
LAUNCHER
  chmod +x "$launcher"

  # Take the osascript "create a new IDE terminal" path ONLY from inside a genuine
  # non-Glass Claude Code session. $AIOS_GLASS_TERM marks a terminal AIOS Glass
  # created natively — Glass already made the terminal (e.g. fulfilling a spawn-inbox
  # request), so the worker must boot IN-PLACE (the in-shell else below); driving the
  # palette via osascript there opens a redundant terminal and its synthetic keystrokes
  # LEAK into whatever holds focus. The $CLAUDECODE check alone is NOT enough: a Glass
  # terminal INHERITS $CLAUDECODE when the IDE itself was launched from a Claude session,
  # so we need the explicit Glass marker to force in-shell regardless. A plain shell
  # (no $CLAUDECODE) also goes in-shell. (2026-07-23)
  local _spawn_t0; _spawn_t0=$(date +%s)   # the start check below wants a session started after this
  if [ -n "$CLAUDECODE" ] && [ -z "$AIOS_GLASS_TERM" ]; then
    (
      local lockdir="$run_dir/spawn.lock.d"
      local waited=0
      # mkdir alone is not a mutex on uutils 0.10 (Ubuntu 26.04): several racers can all "create"
      # the folder. The noclobber pid file is the claim -- bash opens it O_EXCL, so one racer wins.
      while ! { mkdir "$lockdir" 2>/dev/null && ( set -C; echo "$$" > "$lockdir/pid" ) 2>/dev/null; }; do
        sleep 0.5
        waited=$((waited + 1))
        if [ $waited -gt 60 ]; then
          echo "⚠️  spawn: stale lock detected (>30s); reclaiming." >&2
          rm -rf "$lockdir"
        fi
      done
      trap "rm -rf '$lockdir' 2>/dev/null" EXIT

      local ide_app=""
      local ide_bundle=""
      # Antigravity IDE detection (post-2026-05 bundle rename) — the new IDE's MAIN
      # process is stock Electron (comm="Electron"), not "Antigravity IDE". So
      # `pgrep -xq "Antigravity IDE"` can NEVER match, and `pgrep -xq "Antigravity"`
      # matches the LEGACY Antigravity.app which often remains installed as a
      # dormant shell after the rename — wrong app, keystrokes go nowhere, system
      # beeps from rejected AppleEvents. Fix: detect by app-bundle PATH (robust to
      # process-name changes), and address via bundle ID in AppleScript (robust to
      # LaunchServices display-name changes). Regression caught on a live macOS install.
      pgrep -fq "Antigravity IDE.app/Contents/" && {
        ide_app="Antigravity IDE"
        ide_bundle="com.google.antigravity-ide"
      }
      [ -z "$ide_app" ] && pgrep -xq "Antigravity" && {
        ide_app="Antigravity"
        ide_bundle="com.google.antigravity"
      }
      [ -z "$ide_app" ] && pgrep -qf "Visual Studio Code" && ide_app="Visual Studio Code"
      [ -z "$ide_app" ] && pgrep -xq "Cursor" && ide_app="Cursor"

      if [ -n "$ide_app" ]; then
        # Layout-independent CREATE via Command Palette + clipboard PASTE.
        # ── Why this shape (validated US/ABC + Latin American + Spanish-ISO 2026-06-14) ──
        # The legacy method keystroked Ctrl+Shift+backtick to create the terminal and
        # TYPED the name + launcher. That silently relied on a US keyboard layout: on
        # Spanish (LA/ES) and other layouts AppleScript `keystroke` maps the backtick to
        # a different physical key (so no terminal is created) AND garbles symbols/spaces
        # in typed text (so the launcher corrupts). The keystrokes then leak into the
        # parent session — the active tab gets renamed, the launcher spills in. Confirmed
        # on a LATAM operator's onboarding (Spanish layout); see antifragile #73.
        #
        # Robust fix — every step is layout-independent:
        #   * Cmd+Shift+P            → letter chord; letters don't move across layouts.
        #   * PASTE the command name → clipboard delivers bytes intact (typing garbles).
        #   * PASTE the launcher     → same; the launcher path/spaces survive any layout.
        #   * NO rename step         → the session is already named via --name; the old
        #     palette-rename was the step that leaked. (Tab title is cosmetic.)
        # Glass-shell spawns natively (node-pty) and never uses this path.
        local applescript_file="$run_dir/spawn-script-$name.applescript"
        # Address Antigravity by bundle ID (its System-Events process name is stock
        # "Electron"); VS Code / Cursor fall back to display-name addressing.
        local activate_clause tell_process_clause
        if [ -n "$ide_bundle" ]; then
          activate_clause="tell application id \"$ide_bundle\" to activate"
          tell_process_clause="tell (first process whose bundle identifier is \"$ide_bundle\")"
        else
          activate_clause="tell application \"$ide_app\" to activate"
          tell_process_clause="tell process \"$ide_app\""
        fi
        # Clipboard staging: save the user's clipboard to restore afterward (spawning
        # must not eat what they had copied), stage the launcher in a temp file (avoids
        # AppleScript escaping), and prime the clipboard with the create command.
        # Every clipboard call forces a UTF-8 locale: pbcopy/pbpaste decode with the process
        # locale and fall back to Mac Roman without one, and `do shell script` below runs with an
        # almost empty environment -- so non-ASCII in a launcher or a saved clipboard would be
        # mangled. hooks/media/clip does the same with a read-back; it is used where it is installed.
        local saved_clip; saved_clip=$(LC_ALL=en_US.UTF-8 pbpaste 2>/dev/null)
        printf '%s' "$launcher" > "$run_dir/spawn-launch-cmd-$name"
        printf '%s' 'Terminal: Create New Terminal' | LC_ALL=en_US.UTF-8 pbcopy
        cat > "$applescript_file" <<APPLESCRIPT
$activate_clause
-- Focus-settle 1.2s: let the IDE become fully frontmost before the first keystroke.
-- A back-to-back spawn leaves macOS mid focus-transition; too short a delay lets the
-- first keystroke leak to the desktop. Caught 2026-06-08.
delay 1.2
tell application "System Events"
  $tell_process_clause
    -- Robustness: force the IDE frontmost before any keystroke. \`activate\` alone can
    -- lose the race when another window/app holds focus at spawn time (e.g. operator
    -- typing in a separate terminal) — keystrokes then leak. \`set frontmost to true\`
    -- is the forceful guarantee; the extra settle lets the focus change land.
    set frontmost to true
    delay 0.5
    -- Palette-leak guard: a single Escape (key code 53 — physical key, layout-
    -- independent) before opening the palette. If a stray palette / quick-open
    -- from a prior misfire is still open, the create-command paste would append
    -- INTO it and leak; Escape clears it first. A no-op at a normal editor prompt.
    key code 53
    delay 0.3
    -- Step 1: open the command palette (Cmd+Shift+P — letter chord, layout-safe).
    keystroke "p" using {command down, shift down}
    delay 0.8
    -- PASTE the create command (clipboard primed by the wrapper). Paste, not type:
    -- typing garbles symbols/spaces on non-US layouts; paste delivers bytes intact.
    keystroke "v" using {command down}
    delay 0.7
    keystroke return
    delay 1.2
    -- Defensive Enter: dismiss a shell-picker if one appears on first terminal
    -- creation. Harmless otherwise (empty newline at the fresh prompt).
    keystroke return
    delay 0.6
    -- Step 2: deliver the launcher via PASTE — swap the clipboard to the launcher
    -- command (staged in a temp file), paste, and run.
    do shell script "f=\"$run_dir/spawn-launch-cmd-$name\"; if [ -x ~/aios/hooks/media/clip ]; then ~/aios/hooks/media/clip --no-verify \"\$f\" || true; else LC_ALL=en_US.UTF-8 pbcopy < \"\$f\"; fi"
    keystroke "v" using {command down}
    delay 0.4
    keystroke return
  end tell
end tell
APPLESCRIPT
        # osascript stderr → a per-session log (not the terminal) so a benign
        # AppleScript warning never masquerades as a spawn failure, and `|| true`
        # keeps this subshell from aborting on a non-zero osascript. If an OLDER
        # loaded spawn() ever leaks "spawn:NN: command not found: activate", it is
        # COSMETIC and NON-FATAL — the session STILL launches with its task. Verify
        # before ever declaring spawn broken:  pgrep -fl "--name $name"  (and the
        # task file ~/.aios/run/handoff-*/aios-spawn-task-$name.md exists). Never fire a duplicate worker
        # off the activate error alone — that races the real session on one repo.
        osascript "$applescript_file" 2>>"$run_dir/spawn-osascript-$name.log" || true
        # Hold the lock ~1.5s after the AppleScript returns so a consecutive spawn
        # can't re-activate the IDE while these keystrokes are still in flight.
        # Caught 2026-06-08.
        sleep 1.5
        # Restore the user's clipboard + clean the staged launcher command file.
        printf '%s' "$saved_clip" | LC_ALL=en_US.UTF-8 pbcopy
        rm -f "$run_dir/spawn-launch-cmd-$name"
      else
        osascript -e "tell application \"Terminal\" to do script \"$launcher\""
      fi
    )
    # ── Post-spawn verification (silent-failure → loud) ──
    # The palette keystrokes are the fragile step. If the worker never appears, the
    # osascript drive missed (focus-trap / multi-window targeting) OR an AGENT invoked
    # this `spawn` and Claude's auto-mode classifier gated it. Either way, say so
    # LOUDLY and name the real paths — never leave the caller staring at a dead red
    # dot thinking a session is coming. (2026-07-23)
    # By the exact name in the session registry (#417): the pattern "name $name" also matched a
    # longer name that starts with this one. No Python: the check is skipped, never guessed.
    local _spawned=0 _i _py
    if _py=$(_aios_py); then
      for _i in 1 2 3 4 5 6 7 8 9 10 11 12; do
        if _aios_pyrun "$_py" "$HOME/aios/hooks/claude-identity/_kill_target.py" exists "$name" "$_spawn_t0" 2>/dev/null; then _spawned=1; break; fi
        sleep 1
      done
    else
      _spawned=1
    fi
    if [ "$_spawned" = "0" ]; then
      echo "⚠️  spawn: no worker '$name' appeared — the IDE palette drive didn't land." >&2
      echo "    If you are an AGENT (a Claude session): do NOT retry \`spawn\` — it's gated." >&2
      echo "    Request the worker through AIOS Glass instead — write the file:" >&2
      echo "      ~/.aios/spawn-inbox/$name.json  →  {\"name\":\"$name\",\"task\":\"...\"}" >&2
      echo "    and Glass spawns it natively (no keystrokes, no gate)." >&2
      echo "    No Glass? Ask the operator to spawn it: the Glass \"Spawn a session\"" >&2
      echo "    button, or paste  spawn $name \"...\"  in a fresh terminal themselves." >&2
    fi
  else
    # In-shell path. A literal `VAR=val cmd` assignment-prefix must be WRITTEN
    # literally — an EXPANDED `${x:+VAR=val}` is not re-parsed as an assignment
    # (the shell would try to run `VAR=val` as a command). So branch explicitly.
    # A subshell scopes every per-spawn variable to this one worker, so none leaks into the
    # operator's shell (the reason the old branch used an assignment prefix).
    (
      [ -n "$spawn_model" ]   && export CLAUDE_MODEL="$spawn_model"
      if [ -n "$inherit_model" ]; then export CLAUDE_INHERIT_MODEL=1; else unset CLAUDE_INHERIT_MODEL; fi
      [ -n "$spawn_effort" ]  && export CLAUDE_EFFORT="$spawn_effort"
      [ -n "$spawn_advisor" ] && export CLAUDE_ADVISOR_MODEL="$spawn_advisor"
      [ -n "$add_dirs" ]      && export CLAUDE_ADD_DIRS="$add_dirs"
      export CLAUDE_SPAWN_PREAMBLE="$preamble_file"
      _claude_with_respawn "$name" "Read $task_file and follow the instructions inside."
    )
  fi
}

_spawn_clean_files() {
  # The private run dir, plus the old /tmp names (removed only if this user owns them): a session
  # spawned before the move still has its files there.
  local name="$1" d f
  d=$(_aios_run_dir 2>/dev/null) && rm -f "$d/spawn-task-$name.md" "$d/spawn-preamble-$name.md" "$d/spawn-launch-$name.sh" "$d/spawn-script-$name.applescript" 2>/dev/null
  for f in "/tmp/spawn-task-$name.md" "/tmp/spawn-launch-$name.sh" "/tmp/spawn-script-$name.applescript"; do
    [ -O "$f" ] && [ ! -L "$f" ] && rm -f "$f"
  done
  return 0
}

_aios_py() {
  # A working Python 3, found the way claude-identity.sh finds it: on Windows `python3` is the Store
  # stub, and under launchd /usr/bin/python3 can be the Command Line Tools stub. Prints the command
  # (it may be two words, e.g. `py -3`, so callers use it unquoted), or nothing.
  local _cand
  for _cand in python3 python "py -3" /opt/homebrew/bin/python3 /usr/local/bin/python3 "$HOME/.local/bin/python3"; do
    if _aios_pyrun "$_cand" -c 'import sys; sys.exit(sys.version_info[0] < 3)' >/dev/null 2>&1; then printf '%s' "$_cand"; return 0; fi
  done
  return 1
}

_aios_pyrun() {
  # Run the Python _aios_py found ($1) with the remaining arguments. `py -3` is the one candidate of
  # two words; everything else is a single path, run quoted (zsh does not split a variable, and a
  # home folder may hold a space).
  local _p="$1"; shift
  if [ "$_p" = "py -3" ]; then py -3 "$@"; else "$_p" "$@"; fi
}

spawn-kill() {
  # Close one named session (#417). The target is the session whose name in the session registry
  # (~/.claude/sessions/*.json) is EXACTLY the name given -- never a pattern on a command line, which
  # let `deploy` match `deploy-eu`. hooks/claude-identity/_kill_target.py decides; this sends signals.
  #
  # What is closed: the session's process GROUP when it is provably nothing more than the session --
  # led by the session, or by the spawn wrapper's launcher or respawn loop. That takes the loop down
  # with the session, so it does not start a new one (a signal to claude alone lets the loop respawn
  # it; closing the window mid-loop pops Terminal's modal and can orphan claude). Anything else (a
  # session inside an editor's or a script's group) gets one SIGTERM to its pid only.
  # The group gets SIGTERM, then SIGKILL only if the session is still running five seconds later.
  #
  # Two sessions with the name: refuses and lists them. None: says so and removes nothing. The
  # session's files are removed only after it is gone.
  local name="${1:?Usage: spawn-kill <session-name>}"
  local py helper line rc scope a b c d tty i
  helper="$HOME/aios/hooks/claude-identity/_kill_target.py"
  py=$(_aios_py) || { echo "[spawn-kill] no working Python found; nothing was done." >&2; return 1; }
  [ -f "$helper" ] || { echo "[spawn-kill] $helper is missing; nothing was done." >&2; return 1; }
  line=$(_aios_pyrun "$py" "$helper" resolve "$name"); rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  read -r scope a b c d <<< "$line"
  if [ "$scope" = "group" ]; then           # a = pgid, b = pid, c = its start time, d = the leader's
    # Before each signal: is the same process still at that pid? (A pid is reused within minutes.)
    _aios_pyrun "$py" "$helper" running "$b" "$c" || { echo "[spawn-kill] '$name' ended before it was signalled; nothing was done." >&2; return 1; }
    tty=$(ps -o tty= -p "$b" 2>/dev/null | tr -d ' ')
    kill -TERM -- "-$a" 2>/dev/null
    # Wait for the session AND the group's leader (the wrapper's loop, when it leads): a loop that
    # survives SIGTERM (a trap in the user's rc) would start the session again a minute later.
    i=0
    while [ $i -lt 25 ] && { _aios_pyrun "$py" "$helper" running "$b" "$c" || _aios_pyrun "$py" "$helper" running "$a" "$d"; }; do
      sleep 0.2; i=$((i + 1))
    done
    if _aios_pyrun "$py" "$helper" running "$b" "$c" || _aios_pyrun "$py" "$helper" running "$a" "$d"; then
      kill -KILL -- "-$a" 2>/dev/null
      sleep 0.3
    fi
    if _aios_pyrun "$py" "$helper" running "$b" "$c" || _aios_pyrun "$py" "$helper" running "$a" "$d"; then
      echo "[spawn-kill] '$name' (PID $b, group $a) is still running after SIGTERM and SIGKILL." >&2
      return 1
    fi
    # macOS: close the Terminal.app window that held it (modal-free now the group is gone). No-op on
    # Linux or in an IDE terminal (the IDE manages its tabs).
    if [ -n "$tty" ] && [ "$tty" != "??" ] && command -v osascript >/dev/null 2>&1; then
      osascript -e "tell application \"Terminal\"
        set wList to every window
        repeat with w in wList
          try
            set t_tty to tty of (first tab of w)
            if t_tty contains \"$tty\" then close w saving no
          end try
        end repeat
      end tell" 2>/dev/null
    fi
    _spawn_clean_files "$name"
    echo "[ok] killed '$name' (PID $b, process group $a)"
    return 0
  fi
  # pid only: a = pid, b = its start time, c and d = the reason the group was left alone.
  _aios_pyrun "$py" "$helper" running "$a" "$b" || { echo "[spawn-kill] '$name' ended before it was signalled; nothing was done." >&2; return 1; }
  kill -TERM "$a" 2>/dev/null
  i=0
  while [ $i -lt 25 ] && _aios_pyrun "$py" "$helper" running "$a" "$b"; do sleep 0.2; i=$((i + 1)); done
  if _aios_pyrun "$py" "$helper" running "$a" "$b"; then
    echo "[spawn-kill] sent SIGTERM to '$name' (PID $a) and it is still running. Only its pid was signalled: $c $d." >&2
    return 1
  fi
  _spawn_clean_files "$name"
  echo "[ok] ended '$name' (PID $a; its process group was left alone: $c $d)"
}
# Account commands. The aliases and the rotation order live in ~/.aios/accounts.json and are
# resolved by the script, so there is nothing per-operator to keep in sync here.
# An alias of the same name would make the definition below a parse error in zsh and bash,
# and nothing after it in the rc file would load. Remove any such alias first.
unalias claude-whoami claude-switch 2>/dev/null
claude-whoami() { "$HOME/aios/hooks/claude-identity/claude-identity.sh" whoami "$@"; }
claude-switch() { "$HOME/aios/hooks/claude-identity/claude-identity.sh" switch "$@"; }

# ==== END claude-spawn-wrappers ====
WRAPPER

# ---- Append the dynamic primary-session function ----
# Operators get a shell function matching their declared primary session
# name (from USER.md → ## Identity table). For fresh-clone operators without
# a session name yet, falls back to `claude` as a generic-safe placeholder.
# Re-running this script after personalizing USER.md swaps the placeholder
# for the chosen name.
#
# **Wrapped in its own banner** so re-installs cleanly strip it regardless of
# the previous primary-session name — handles rename N→N+1 without leaving
# orphan function definitions in the rc file.
cat >> "$RC" <<EOF

# ==== claude-primary-session (managed by hooks/claude-identity/install-wrappers.sh) ====
# Primary-session shorthand — runs \`$PRIMARY_NAME\` as a named, respawn-capable
# session. Re-run install-wrappers.sh after editing USER.md → ## Identity to
# rename this function to your actual session name.
#
# A FRESH session is launched with a bootstrap prompt. Without one, \`claude\` opens
# idle and waits: CLAUDE.md is loaded (the cwd is the vault) but nothing has taken a
# turn, so context loading (CLAUDE.md § Identity & Greeting step 4) never runs — no declared/observed context, no
# greeting. \`spawn\` never had this problem, but only by accident: it ALWAYS passes
# a bootstrap ("Read <task-file> …"), and that turn is what triggers the ritual. The
# primary shorthand passing none looks like an oversight rather than a decision, so
# the two paths are made to behave the same.
#
# -c/--continue and -r/--resume deliberately pass NO bootstrap: the context is
# already in the session being resumed, and re-running the ritual would spend a turn
# re-reading what is already loaded.
$PRIMARY_NAME() {
  case "\$1" in
    -c|--continue) _claude_with_respawn $PRIMARY_NAME "" --continue ;;
    -r|--resume)   _claude_with_respawn $PRIMARY_NAME "" "\${2:-}" ;;
    *)             _claude_with_respawn $PRIMARY_NAME "Session start — follow CLAUDE.md § Identity & Greeting, step 4 (context loading) included, then greet me." ;;
  esac
}
# ==== END claude-primary-session ====
EOF

echo "✓ Appended new wrapper block + ${PRIMARY_NAME}() shorthand to $RC"

# ---- Verify by inspecting rc file content ----
# Why we don't use `declare -f` here: this installer runs in bash (per the
# shebang), but $RC is the user's LOGIN shell rc — typically zsh. zsh-specific
# syntax in zshrc (autoload, compinit, [[ ... = (...) ]] glob pattern matching)
# triggers parse errors when bash tries to source it, aborting before the
# wrapper definitions at the bottom of the file are reached. Result: previous
# verification gave false negatives even when the wrapper was correctly written.
# Verifying file content side-steps the cross-shell-sourcing problem entirely.
RESPAWN_OK=0
SPAWN_OK=0
grep -q "consecutive_failures" "$RC" && RESPAWN_OK=1
grep -q "spawn.lock.d" "$RC" && SPAWN_OK=1
grep -q "^_claude_with_respawn[[:space:]]*\(\)" "$RC" && RESPAWN_FN_OK=1 || RESPAWN_FN_OK=0
grep -q "^spawn[[:space:]]*\(\)" "$RC" && SPAWN_FN_OK=1 || SPAWN_FN_OK=0

echo ""
echo "Verification (rc-content check):"
echo "  _claude_with_respawn() defined: $RESPAWN_FN_OK (expect 1)"
echo "  spawn() defined: $SPAWN_FN_OK (expect 1)"
echo "  consecutive_failures circuit-breaker present: $RESPAWN_OK (expect 1)"
echo "  spawn.lock.d parallel-spawn lock present: $SPAWN_OK (expect 1)"
echo ""

if [ "$RESPAWN_FN_OK" = "1" ] && [ "$SPAWN_FN_OK" = "1" ] && [ "$RESPAWN_OK" = "1" ] && [ "$SPAWN_OK" = "1" ]; then
  echo "✓ Wrappers installed successfully."
  echo ""
  echo "Next steps:"
  echo "  • In any EXISTING terminal you want to keep, run: source $RC"
  echo "  • New terminals pick up the new wrappers automatically."
  echo "  • Backup at $BACKUP if you need to roll back."
  RC_DONE=1
  exit 0
else
  echo "⚠️  Verification failed. Restoring backup and exiting." >&2
  exit 1                          # the EXIT trap restores the backup
fi
