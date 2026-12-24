# install-wrappers.ps1 -- idempotent installer for spawn / Invoke-ClaudeWithRespawn (Windows port)
#
# Parallel to install-wrappers.sh (macOS / Linux). Same shape, same safety
# properties: timestamped backup, strip prior wrapper block, append canonical
# version, content-verify, auto-rollback on failure.
#
# What this does:
# 1. Detects $PROFILE (pwsh -> Documents\PowerShell\..., Windows PowerShell 5.1
#    -> Documents\WindowsPowerShell\...). Resolves automatically per shell.
# 2. Backs it up with a timestamped filename.
# 3. Strips any prior wrapper block (banner-wrapped block + inline function defs).
# 4. Appends the canonical wrapper block (Invoke-ClaudeWithRespawn + spawn).
# 5. Dot-sources the profile in-place to apply.
# 6. Verifies by content check (looks for canonical markers in the profile).
# 7. Restores the backup on a failed verification, and on any error after the
#    first write to the profile (#449).
#
# Every write goes THROUGH the profile path with .NET file calls, never by
# replacing the file, so a symlinked $PROFILE (dotfiles kept in a repo) stays a
# link and the file it points to is the one updated -- on 5.1 and on 7 alike.
#
# Safe to re-run. The wrapper logic itself is byte-identical to what's been
# stable since the W19 cross-platform expansion bundle (b3bbb05), so re-running
# on a working Windows environment is a no-op -- the strip-then-append produces
# the same final content.
#
# Usage:
#   pwsh -File hooks\claude-identity\install-wrappers.ps1
#   # or, from Windows PowerShell 5.1:
#   powershell -ExecutionPolicy Bypass -File hooks\claude-identity\install-wrappers.ps1
#
# ASCII-only on purpose. Windows PowerShell 5.1 reads .ps1 files in the
# system ANSI codepage when no BOM is present, so a UTF-8 glyph like a
# checkmark U+2713 (bytes E2 9C 93) gets misread as a smart-quote and
# breaks string parsing on this and following lines. Use plain ASCII in
# Write-Host strings and comments. If you must add a non-ASCII char,
# save the file with a UTF-8 BOM.

$ErrorActionPreference = 'Stop'

# ---- Detect primary session name ----
# Read from USER.md ## Identity table (first session-name row). If USER.md
# doesn't exist yet OR has no identity entries (fresh-clone pre-cold-start),
# fall back to "aios" -- the framework's own name, a non-colliding placeholder.
# (NOT "claude": a claude() shell function would shadow the Claude Code CLI
# binary at the user prompt, so typing `claude` would launch a named session
# instead of bare Claude Code -- and a kill could take down a plain claude
# session. Naming the fallback "aios" keeps bare `claude` always-plain.)
# Operator can re-run this script after personalizing USER.md.
function Get-PrimarySessionName {
    $userMd = Join-Path $HOME 'aios\USER.md'
    if (-not (Test-Path $userMd)) { return 'aios' }
    $inSection = $false
    $parsed = ''
    foreach ($line in Get-Content $userMd -Encoding UTF8) {
        if ($line -match '^## Identity') { $inSection = $true; continue }
        if ($inSection -and $line -match '^## ') { break }
        # Backtick-OPTIONAL: matches both | `name` | (vault format) and | name |
        # (README example format). A strict backtick-required match silently fell
        # back to the placeholder for operators who followed the README's plain
        # format -- see CHANGELOG "install-wrappers: backtick-optional USER.md parse."
        if ($inSection -and $line -match '^\|\s*`?([^`|]+?)`?\s*\|') {
            $candidate = $Matches[1].Trim()
            # Skip header/separator rows (| Name | / | --- |)
            if ($candidate -and $candidate -notmatch '^(Name|[\s\-]+)$') {
                # EXAMPLE ROWS. USER.md ships examples marked "EXAMPLE ONLY (Claude: ignore
                # these)" -- a hint for Claude, invisible to a regex. This file's example
                # convention is markdown emphasis, so emphasis is the signal. Parity with
                # the .sh parser, which shipped this after `*buddy*` reached a shell rc.
                if ($candidate -match '^[*_].*[*_]$') { continue }
                $parsed = $candidate
                break
            }
        }
    }

    # THE GUARD THAT MATTERS -- and it matters MORE here than in the .sh, because this name is
    # interpolated into GENERATED CODE below: `function $PRIMARY_NAME {` and three
    # `-Name '$PRIMARY_NAME'` arguments inside single quotes. A name carrying a quote or a brace
    # does not merely misname a function -- it breaks or rewrites the operator's profile. Allowed:
    # letters (EITHER CASE), digits, and interior hyphens.
    #
    # CASE IS NOT THE HAZARD. The .sh shipped this validator lowercase-only and silently renamed an
    # operator's `ALI()` to `aios()` on update. `ALI` is a perfectly valid function name; globs and
    # shell-special characters are the hazard. Fixed in both installers together, 2026-07-26.
    if ($parsed -match '^[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?$') { return $parsed }

    # SAY IT OUT LOUD. A validator that substitutes a different answer while reporting success is
    # discoverable only by noticing your own function vanished. Write-Warning uses the warning
    # stream, so it cannot contaminate this function's return value the way Write-Output would.
    if ($parsed) {
        Write-Warning "install-wrappers: session name '$parsed' from USER.md is not a plain name (letters, digits, hyphens) -- using 'aios' instead."
    }
    return 'aios'
}

$PRIMARY_NAME = Get-PrimarySessionName
$primarySource = if ($PRIMARY_NAME -eq 'aios') { 'fallback -- set in USER.md to customize, then re-run' } else { 'from USER.md' }
Write-Host "[ok] Primary session name: $PRIMARY_NAME ($primarySource)"

# ---- Detect profile ----
# $PROFILE auto-resolves to the right path for the current PowerShell edition
# (pwsh = Documents\PowerShell\Microsoft.PowerShell_profile.ps1,
#  Windows PowerShell 5.1 = Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1).
$RC = $PROFILE
if (-not (Test-Path $RC)) {
    New-Item -Path $RC -ItemType File -Force | Out-Null
    Write-Host "[ok] Created $RC (didn't exist)"
} else {
    Write-Host "[ok] Profile: $RC"
}

# ---- Backup ----
$BACKUP = "$RC.bak.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
# Bytes through the path, not Copy-Item: the backup holds what the profile's TARGET holds.
[System.IO.File]::WriteAllBytes($BACKUP, [System.IO.File]::ReadAllBytes($RC))
Write-Host "[ok] Backup: $BACKUP"

# ---- Strip old wrapper content ----
# Two patterns covered: banner-wrapped block (from previous installer runs),
# and inline function defs (from first-time manual install).
# -Encoding UTF8 pairs with the Set-Content below: we write UTF-8, so we must
# read UTF-8. Windows PowerShell 5.1 honors a BOM but otherwise assumes the
# system ANSI codepage, and pwsh 7's -Encoding UTF8 writes NO BOM -- so an
# install under pwsh followed by one under 5.1 would decode this file wrong
# and rewrite the damage back to disk, compounding on every run.
# A profile that already starts with a BOM keeps it, and Windows PowerShell 5.1 still gets one
# (its Set-Content -Encoding UTF8 always wrote one, and 5.1 needs it to read non-ASCII right).
$raw = [System.IO.File]::ReadAllBytes($RC)
$hadBom = $raw.Length -ge 3 -and $raw[0] -eq 0xEF -and $raw[1] -eq 0xBB -and $raw[2] -eq 0xBF
$content = [System.IO.File]::ReadAllText($RC, [System.Text.Encoding]::UTF8)
$writeEnc  = New-Object System.Text.UTF8Encoding($hadBom -or $PSVersionTable.PSVersion.Major -lt 6)
$appendEnc = New-Object System.Text.UTF8Encoding($false)   # never a BOM in the middle of the file

# One pass, line by line, that knows which block it is in:
#   - banner block  # ==== claude-spawn-wrappers ...   through  # ==== END claude-spawn-wrappers ====
#   - banner block  # ==== claude-primary-session ...  through  # ==== END claude-primary-session ====
#     (its own banner, so a re-install strips it whatever the previous primary name was)
#   - inline function defs from a first-time manual install (Invoke-ClaudeWithRespawn, spawn,
#     spawn-kill), through the first line that starts with a closing brace.
# A block whose end never comes used to be read as ending at the NEXT run's END line, deleting
# every line in between (#449, the PowerShell side of #442). Now an unclosed block is refused
# before anything is written, and the operator is told which block to repair.
$kept = New-Object System.Text.StringBuilder
$state = 0; $what = ''; $at = 0; $n = 0
foreach ($line in [regex]::Split($content, '(?<=\n)')) {
    if ($line -eq '') { continue }
    $n++
    if ($state -eq 0) {
        if ($line -cmatch '^# ==== claude-spawn-wrappers')  { $state = 1; $what = 'claude-spawn-wrappers banner'; $at = $n; continue }
        if ($line -cmatch '^# ==== claude-primary-session') { $state = 2; $what = 'claude-primary-session banner'; $at = $n; continue }
        if ($line -cmatch '^function\s+(Invoke-ClaudeWithRespawn|spawn|spawn-kill)\s*\{') {
            $state = 3; $what = "$($Matches[1]) function"; $at = $n; continue
        }
        [void]$kept.Append($line)
        continue
    }
    if ($state -eq 1) { if ($line -cmatch '^# ==== END claude-spawn-wrappers')  { $state = 0 }; continue }
    if ($state -eq 2) { if ($line -cmatch '^# ==== END claude-primary-session') { $state = 0 }; continue }
    if ($line -cmatch '^\}') { $state = 0 }
}
if ($state -ne 0) {
    Write-Host "[warn] $RC has a $what starting at line $at that never ends." -ForegroundColor Yellow
    Write-Host "    Stripping it would delete every line after it, so nothing was changed." -ForegroundColor Yellow
    Write-Host "    Add its END line (or closing '}') by hand, or remove that block, then re-run this script." -ForegroundColor Yellow
    exit 1
}

# Trim trailing blank lines so the appended banner block starts cleanly.
$content = $kept.ToString() -replace '(\r?\n)+$', "`n"

# From the first write on, ANY way out but success restores the backup: under
# $ErrorActionPreference = 'Stop' a failure between the strip and the append used to stop the
# script with the profile stripped and nothing restored, because the only restore was the verify's
# own else-branch (#449). An error reaches `catch`; Ctrl+C (a stopped pipeline) skips `catch` and
# runs only `finally`, so `finally` restores whatever was not finished or already restored.
$script:installDone = $false
$script:profileRestored = $false
function Restore-Profile {
    [System.IO.File]::WriteAllBytes($RC, [System.IO.File]::ReadAllBytes($BACKUP))
    $script:profileRestored = $true
    Write-Host "    Restored $RC from $BACKUP" -ForegroundColor Yellow
}
try {
[System.IO.File]::WriteAllText($RC, $content, $writeEnc)
Write-Host "[ok] Stripped old wrapper content (banner blocks + inline functions, if any)"

# ---- Append new wrapper block ----
$WRAPPER = @'

# ==== claude-spawn-wrappers (managed by hooks/claude-identity/install-wrappers.ps1) ====
# Re-run that script to update. Don't hand-edit between this banner and the
# matching END banner -- your changes will be wiped on the next install.

# Invoke-ClaudeWithRespawn -> run claude with auto-respawn after quota swaps.
# When the autopilot rotates accounts, it terminates claude and writes
# $env:TEMP/swap-respawn-<Name>.{flag,session}. The loop sees the marker and
# re-launches `claude --resume <uuid>` in the SAME terminal tab.
# CLAUDE_RESPAWN_CAPABLE=1 tells _resume.py to use the in-place path
# instead of legacy keystroke routing.
# A fresh private folder for ONE file a session is handed (a spawn task, a resume prompt), so the
# session can be given --add-dir on that folder alone. The task used to sit directly in %TEMP%, and
# granting its parent would have handed the worker ALL of %TEMP%. Same shape as install-wrappers.sh,
# the App and Glass (handoff-<16 hex>). Folders older than a day are swept first.
function New-AiosHandoffDir {
    param([Parameter(Mandatory)] [string] $Base)
    # $Base is %TEMP%, shared with every other program: sweep ONLY names this function makes
    # (handoff- + 16 hex), never another app's 'handoff-*' folder.
    Get-ChildItem -LiteralPath $Base -Directory -Filter 'handoff-*' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^handoff-[0-9a-f]{16}$' -and $_.LastWriteTime -lt (Get-Date).AddDays(-1) } |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    $bytes = New-Object byte[] 8
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $hex = -join ($bytes | ForEach-Object { $_.ToString('x2') })
    $dir = Join-Path $Base ('handoff-' + $hex)
    New-Item -ItemType Directory -Path $dir -ErrorAction Stop | Out-Null
    return $dir
}

# A value as a PowerShell single-quoted string, for the script spawn hands a new window. PowerShell
# closes such a string at a straight quote and at the four curly ones, so each is doubled. A Windows
# profile folder can hold one (C:\Users\O'Brien), and every path below starts there (#583).
function _aios_Quote([string] $Value) {
    return "'" + [regex]::Replace($Value, "['\u2018\u2019\u201A\u201B]", '$0$0') + "'"
}

function Invoke-ClaudeWithRespawn {
    param(
        [Parameter(Mandatory)] [string] $Name,
        [string] $BootstrapFile = '',
        [string] $InitialSessionId = ''
    )
    $env:CLAUDE_AGENT_NAME = $Name
    $env:CLAUDE_RESPAWN_CAPABLE = '1'
    # The spawn preamble's path, read ONCE and cleared (#581): the primary session's function runs
    # through here too, and a shell that inherited the variable would hand a worker's preamble on.
    $pre = $env:CLAUDE_SPAWN_PREAMBLE; $env:CLAUDE_SPAWN_PREAMBLE = $null
    # A spawned worker is an INDEPENDENT named session, not a sub-agent child. Clear any
    # inherited CLAUDE_CODE_CHILD_SESSION marker (which turns off transcript saving AND the
    # session-registry entry that AIOS Glass's Running card reads) and force persistence, so
    # every worker is a first-class, resumable, Glass-visible session. (2026-07-23)
    $env:CLAUDE_CODE_CHILD_SESSION = $null
    $env:CLAUDE_CODE_FORCE_SESSION_PERSIST = '1'
    $marker  = Join-Path $env:TEMP "swap-respawn-$Name.flag"
    $sidFile = Join-Path $env:TEMP "swap-respawn-$Name.session"
    $resumeArgs = @()
    if ($InitialSessionId -eq '--continue') { $resumeArgs = @('--continue') }
    elseif ($InitialSessionId) { $resumeArgs = @('--resume', $InitialSessionId) }
    # Model selection -- AIOS default is 1M-context Opus (see install-wrappers.sh
    # comment for the why). Override via $env:CLAUDE_MODEL (Sonnet, 3P, etc.).
    # The judgment-rung pin -- same literal as install-wrappers.sh, which explains why it is a
    # pin rather than an inherit. tests/model-routing.test.sh fails if the two disagree.
    $modelToUse = if ($env:CLAUDE_MODEL) { $env:CLAUDE_MODEL } else { 'claude-opus-5-6[1m]' }
    $modelArgs = @('--model', $modelToUse)
    # CLAUDE_INHERIT_MODEL=1 (spawn -InheritModel): no --model at all, so the session runs on the
    # model the operator saved, as a plain `claude` does. $env:CLAUDE_MODEL is not consulted either.
    if ($env:CLAUDE_INHERIT_MODEL -eq '1') { $modelArgs = @() }
    # Effort and advisor (optional; set by spawn -Effort/-Advisor or an inbox request). Unset ->
    # no flags, byte-identical to before. The advisor goes through a settings FILE: the claude
    # .cmd shim mangles quotes inside an argument, so inline JSON is not safe here.
    $effortArgs = @()
    if ($env:CLAUDE_EFFORT) { $effortArgs = @('--effort', $env:CLAUDE_EFFORT) }
    $advisorArgs = @()
    $advFile = $null
    if ($env:CLAUDE_ADVISOR_MODEL) {
        # Validated HERE as well as in spawn: an inbox request or a hand-set env var reaches this
        # function without passing through spawn, and the id is concatenated into JSON below -- a
        # double quote or a backslash would break the settings file or inject keys into it.
        if ($env:CLAUDE_ADVISOR_MODEL -notmatch '^[A-Za-z0-9._\[\]-]+$') {
            Write-Warning "spawn: CLAUDE_ADVISOR_MODEL '$($env:CLAUDE_ADVISOR_MODEL)' is not a model id -- starting without an advisor."
        } else {
            # A unique name per session (two workers may share a name across restarts); removed
            # in the finally below when the session ends.
            $advFile = Join-Path $env:TEMP ('aios-advisor-' + [guid]::NewGuid().ToString('N') + '.json')
            Set-Content -Path $advFile -Value ('{"advisorModel":"' + $env:CLAUDE_ADVISOR_MODEL + '"}') -Encoding ASCII
            $advisorArgs = @('--settings', $advFile)
        }
    }
    # Resolve the claude EXECUTABLE explicitly (not via function lookup) to
    # avoid recursion if the operator NAMES their session "claude" in USER.md --
    # then `function claude { Invoke-ClaudeWithRespawn ... }` is defined and a
    # bare `& claude` would re-resolve to the function. (The default fallback is
    # now "aios", which never shadows the CLI -- see Get-PrimarySessionName;
    # this guard now covers only the explicit "claude" session-name edge case.)
    # Get-Command -CommandType Application forces PATH-binary resolution.
    # Mirrors the `command claude` guard in install-wrappers.sh.
    # CAUTION: npm on Windows installs BOTH claude.cmd AND an extensionless
    # Unix shim 'claude' into %AppData%\Roaming\npm\ -- Get-Command matches
    # both, .Source becomes a 2-element array, and `& $claudeExe` collapses
    # it into one bogus path -> CommandNotFoundException (spawn/zai dead).
    # Resolve deterministically: prefer .cmd, then .exe, then .bat; fall
    # back to first match. (Reported via internal review 2026-06-02.)
    $claudeCmds = @(Get-Command -Name 'claude' -CommandType Application -ErrorAction Stop)
    $claudeExe = $null
    foreach ($ext in @('\.cmd$', '\.exe$', '\.bat$')) {
        $hit = $claudeCmds | Where-Object { $_.Source -match $ext } | Select-Object -First 1
        if ($hit) { $claudeExe = $hit.Source; break }
    }
    if (-not $claudeExe) { $claudeExe = $claudeCmds[0].Source }
    try {
        while ($true) {
            # --add-dir for every launch whose prompt is a FILE (the twin of install-wrappers.sh):
            # under permissions.blockReadsOutsideWorkingDirectories a session cannot read outside
            # its working folders, and the task / resume prompt lives in %TEMP%. Plus any folder
            # spawn -AddDir was given. Rebuilt each pass: a swap points the bootstrap at a new file.
            $addDirArgs = @(); $seen = @{}
            $dirs = @()
            if ($env:CLAUDE_ADD_DIRS) { $dirs += ($env:CLAUDE_ADD_DIRS -split "`n") }
            # Only a handoff folder is ever granted, never the folder a file merely sits in (%TEMP%).
            if ($BootstrapFile -and (Test-Path $BootstrapFile)) {
                $parent = Split-Path -Parent $BootstrapFile
                if ((Split-Path -Leaf $parent) -match '^handoff-[0-9a-f]{16}$') { $dirs += $parent }
            }
            foreach ($d in $dirs) {
                $d = $d.Trim()
                if ($d -and -not $seen.ContainsKey($d)) { $seen[$d] = $true; $addDirArgs += @('--add-dir', $d) }
            }
            # The spawn preamble (#581): its own file, passed into the system prompt, so the first
            # message is the task alone. Unset, missing or a link (a reparse point) -> no flag, as in
            # install-wrappers.sh. Read once and cleared (see $pre above the loop).
            $preambleArgs = @()
            if ($pre -and (Test-Path -LiteralPath $pre -PathType Leaf) -and
                -not ((Get-Item -LiteralPath $pre -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                $preambleArgs = @('--append-system-prompt-file', $pre)
            }
            $claudeArgs = @() + $modelArgs + $effortArgs + $advisorArgs + $addDirArgs + $resumeArgs + $preambleArgs + @('--remote-control', '--name', $Name)
            if ($BootstrapFile -and (Test-Path $BootstrapFile)) {
                $claudeArgs += "Read $BootstrapFile and follow the instructions inside."
            }
            & $claudeExe @claudeArgs
            if (Test-Path $marker) {
                $sid = ''
                if (Test-Path $sidFile) { $sid = (Get-Content $sidFile -Raw).Trim() }
                Remove-Item $marker, $sidFile -Force -ErrorAction SilentlyContinue
                if (-not $sid) { break }
                $resumeArgs    = @('--resume', $sid)
                $BootstrapFile = Join-Path $env:TEMP "resume-prompt-$Name.md"
                # Move the prompt into its own handoff folder, so --add-dir grants that folder only.
                try {
                    $h = New-AiosHandoffDir -Base $env:TEMP
                    Move-Item -LiteralPath $BootstrapFile -Destination $h -ErrorAction Stop
                    $BootstrapFile = Join-Path $h "resume-prompt-$Name.md"
                } catch { }
                Start-Sleep -Seconds 3
            } else {
                break
            }
        }
    } finally {
        # The advisor settings file lives as long as the session. finally also runs on Ctrl+C.
        if ($advFile) { Remove-Item -LiteralPath $advFile -Force -ErrorAction SilentlyContinue }
    }
}

# spawn [Name] [Task] -> named worker session with optional task assignment.
# Inside an active Claude session: opens a new Windows Terminal tab named after
# the worker (falls back to a plain pwsh/powershell window if wt.exe is missing).
# In a clean terminal: runs in place. Either way the new shell calls
# Invoke-ClaudeWithRespawn so it survives quota swaps without losing its tab.
#
# IDE-integrated tabs (the macOS osascript path that opens a tab inside
# VS Code/Cursor) are intentionally not implemented on Windows: SendKeys
# is focus-bound and IDE chat panels eat workbench shortcuts, so the
# keystroke trick is unreliable. External Windows Terminal is the deliberate
# Windows tradeoff -- with foreground-stealing handled below.
function Get-SpawnAdjAnimal {
    $adjs = 'amber','bold','calm','clever','fierce','gentle','jolly','nimble','swift','wise'
    $animals = 'badger','eagle','falcon','fox','lynx','otter','owl','raven','sparrow','wolf'
    # Guid-based seed for true entropy. Get-Random's default tick-count seed
    # can collide across rapid PowerShell launches.
    $rng = [System.Random]::new([System.Guid]::NewGuid().GetHashCode())
    $adj = $adjs[$rng.Next($adjs.Length)]
    $animal = $animals[$rng.Next($animals.Length)]
    return "$adj-$animal"
}

function spawn {
    [CmdletBinding()]
    param(
        [Parameter(Position=0)] [string] $Name,
        # DEFAULT TASK -- an actionable instruction, never a placeholder.
        # A bare `spawn <name>` promised instructions and delivered none.
        #
        #   The launcher always passes `Read <task-file> and follow the instructions inside.`
        #   as the bootstrap, so a task file whose contents are `Start session.` is a prompt
        #   pointing at a file with nothing to follow. The worker takes its turn, finds no
        #   instruction, answers blandly, and never runs its context loading (CLAUDE.md, Identity & Greeting step 4): no declared
        #   or observed context, no agent match for the session name, no greeting. The terminal
        #   is open and the session looks idle, which reads as a hang rather than a default.
        #
        #   The primary-session shorthand below already passes a real instruction for exactly
        #   this reason. Its note -- "spawn never had this problem, but only by accident: it
        #   ALWAYS passes a bootstrap ... and that turn is what triggers the ritual" -- is true
        #   about the turn and not about the ritual: passing a bootstrap only starts the ritual
        #   when the bootstrap CONTAINS an instruction. With an explicit task it always did;
        #   with the default it never did, and that is the path a first-time operator takes.
        [Parameter(Position=1)] [string] $Task = 'Match your session name to your role, greet me in character, then await my task. Load context per the rule above -- with no task yet, you cannot size it, so read the full set.',
        # -Tier frontier|judgment|scale|fast (plus the legacy 'mechanical'). Named for
        # the SHAPE of the work, not for a model, so the names outlive the lineup:
        #   frontier  hardest -- long-running autonomous agents, code migration,
        #             multi-step reasoning, full autonomy
        #   judgment  reasoning-intensive: legal, financial, research, production
        #             coding. THE DEFAULT, because under-powering a reasoning task
        #             fails SILENTLY -- you get an answer, it is merely worse.
        #   scale     general-purpose work at volume
        #   fast      high-frequency / latency-sensitive; sub-agents in orchestration
        # ValidateSet rejects unknown tiers for free. Keep it in lockstep with the
        # .sh case block and with the bare-word guard below.
        [ValidateSet('frontier','judgment','scale','fast','mechanical')] [string] $Tier,
        # -Model <id> overrides -Tier; pins an explicit/specialist model (e.g.
        # claude-fable-5-2) per-spawn with NO global env mutation (set for the call
        # only, then restored below).
        [string] $Model,
        # -InheritModel -- start the worker with no --model at all: the model the operator saved,
        # not this launcher's pin. Not with -Tier or -Model (they name a model; this names none).
        [switch] $InheritModel,
        # -Effort low|medium|high|xhigh|max -- the worker's effort (Claude Code's --effort).
        [ValidateSet('low','medium','high','xhigh','max')] [string] $Effort,
        # -Advisor <rung|model> -- an advisor model for the worker; a rung resolves like -Tier,
        # anything else is a model id. No rung has a default advisor. MODEL-ROUTING.md, section "The advisor".
        [string] $Advisor,
        # -AddDir <folder>[,<folder>] -- extra folders the worker may read, passed to claude as
        # --add-dir. A surface that hands the worker its own file there names it this way.
        [string[]] $AddDir
    )

    # Tier -> model id. $null = no override -> frontier default (judgment). Every id
    # verified against a live run: an unrecognised id does NOT error into the void,
    # it prints [claude-code:unrecognized_model] and bills zero tokens, so "the spawn
    # worked" is not evidence on its own.
    #
    # 'mechanical' PREDATES this ladder and keeps resolving to Sonnet 4.6,
    # byte-identical -- it is live in operators' habits and scripts, and changing what
    # an existing flag resolves to would change the cost and behaviour of work already
    # running. 'scale' is its successor for new work.
    $spawnModel = switch ($Tier) {
        'frontier'   { 'claude-fable-5-2' }
        'scale'      { 'claude-sonnet-5-6' }
        'fast'       { 'claude-haiku-5-5' }
        'mechanical' { 'claude-sonnet-4-6' }   # legacy alias -- do not remap
        default      { $null }                 # judgment / unset -> frontier default
    }
    # -Model overrides -Tier: pin an explicit model outside the tier ladder.
    if ($Model) { $spawnModel = $Model }
    if ($InheritModel -and ($Tier -or $Model)) {
        Write-Error "spawn: -InheritModel starts the session with no model flag; it cannot be combined with -Tier or -Model"; return
    }
    $spawnAdvisor = switch ($Advisor) {
        ''         { $null }
        'frontier' { 'claude-fable-5-2' }
        'judgment' { 'claude-opus-5-6' }
        'scale'    { 'claude-sonnet-5-6' }
        'fast'     { 'claude-haiku-5-5' }
        default    { $Advisor }
    }
    if ($spawnAdvisor -and $spawnAdvisor -notmatch '^[A-Za-z0-9._\[\]-]+$') {
        Write-Error "spawn: -Advisor '$Advisor' is not a rung or a model id"; return
    }

    # Empty name -> generate adj-animal handle + print onboarding tip
    if ([string]::IsNullOrEmpty($Name)) {
        $Name = Get-SpawnAdjAnimal
        Write-Host "[spawn] No name given -- using handle: $Name"
        Write-Host "[spawn] Tip: name a specific agent for matched expertise (e.g. ``spawn accountant``)."
        Write-Host "[spawn] Tip: -Tier fast (high-frequency) | scale (volume) | judgment (default: reasoning) | frontier (hardest, long-running autonomy)."
        Write-Host "[spawn] Tip: add ``-Model <id>`` to pin a specific model (e.g. ``-Model claude-fable-5-2``) -- no global env hack."
        Write-Host "[spawn] See agents/_index.md for the full list."
        Write-Host "[spawn] Opening session: $Name"
    }

    # Arg-pass / stale-shell guard (mirror of the bash wrapper). A parent shell
    # running an OLDER spawn() can bind a flag as the name or a bare tier word as
    # the task, silently producing a junk worker. Surface it loudly; the fix is
    # to reload the profile ( . $PROFILE ) or open a fresh shell, then re-spawn.
    if ($Name -like '-*') {
        Write-Host "[spawn] session name '$Name' looks like a flag (leading '-')." -ForegroundColor Yellow
        Write-Host "[spawn] Likely a STALE shell running an old spawn(). Run '. `$PROFILE' (or open a fresh shell), then re-spawn." -ForegroundColor Yellow
        return
    }
    # Every tier word must be listed. A tier this list does not know is a tier the
    # guard goes silent on -- the exact failure it exists to surface.
    if ($Task -in 'mechanical','judgment','frontier','scale','fast') {
        Write-Host "[spawn] task is the bare word '$Task' -- a stale shell likely dropped your real task ('$Task' is a -Tier value, not a task)." -ForegroundColor Yellow
        Write-Host "[spawn] Run '. `$PROFILE' (or open a fresh shell), then re-spawn." -ForegroundColor Yellow
        return
    }

    # The context preamble -- the same rule the bash wrapper prints, because a Windows worker is
    # governed by the same contract. It goes to its own file and into the system prompt
    # (--append-system-prompt-file), never into the task file, whose text the session shows as the
    # first message (#581).
    #
    # A STRING ARRAY, not a here-string: this function lives inside the single-quoted
    # here-string $WRAPPER, and PowerShell offers no way to escape a closing terminator
    # inside one -- a nested single-quoted here-string ends the OUTER one at its first
    # line-initial terminator, turning everything after into live code. Caught by the
    # "produces a profile that PARSES" job, which is exactly what that job is for.
    $taskPreamble = (@(
      '# Before the task -- three corpora, each read differently',
      '',
      'CONTEXT LOADING IS HOW A SESSION DEMONSTRATES REINFORCED LEARNING. It is the only',
      'moment where everything this operator and Claude have built together reaches you,',
      'or does not. Every close-session and close-day writes into observed/; a session',
      'that starts without reading any of it is one where none of that compounding',
      'arrives -- and NOTHING ABOUT ITS OUTPUT WILL SAY SO. The measure is not how much',
      'you read. It is whether what you read FITS what you were asked to do.',
      '',
      '  vault/00 - notes/context/declared/   WHO THEY ARE -- voice, identity, how they decide,',
      '                                       RESTATED in place. The SMALL one.',
      '  vault/00 - notes/context/observed/   HOW YOU TWO WORK -- preferences, patterns, lessons.',
      '                                       ACCUMULATES: dated, append-ordered entries.',
      '  vault/00 - notes/context/ventures/   THE VENTURES -- GTM, market, personas, pricing.',
      '                                       PARTITIONED: often the largest of the three.',
      '                                       Listed at the floor; open the ONE your task',
      '                                       touches. about_business.md is a ~1:100 summary',
      '                                       of it and does NOT substitute.',
      '',
      'FIRST ACTION, before you answer or plan anything -- THE FLOOR, whatever the task is.',
      '',
      'If your context already holds a block that begins "CONTEXT FLOOR", the floor was',
      'delivered at session start (Hook E): INTENT.md, the titles of the newest entries of',
      'every observed/ file, and the map. Its last section names the FULL floor file -- open it',
      'for depth whenever a title or the work points there. If there is no such block, run it:',
      '',
      '    UV_CACHE_DIR="$HOME/aios/.aios-run/uv-cache" uv run ~/aios/hooks/context/context-floor.py',
      '',
      'It WRITES the floor to a file and prints only a MAP. The map is not the floor: read the',
      'file it names, in parts, until its last line is "=== END OF FLOOR".',
      '',
      'The floor file holds both _index.md, EVERY HEADING in both folders, THE NEWEST 5 ###',
      'ENTRIES OF EVERY observed/ FILE IN FULL -- newest by the DATE each entry carries, not',
      'by file position, because the tail is the newest in only about 5 of 8 files -- plus',
      'INTENT.md and the ventures listing. One exception: a RULE LIBRARY like antifragile.md',
      'gives its meta-pattern INDEX instead of its newest entries, because an entry from four',
      'months ago binds exactly as hard as one from this week and the file''s job is to fire',
      'BEFORE the mistake. INTENT.md is at the floor because it governs what you may DO, a',
      'different question from whether your output sounds like them, and the one that binds a',
      'mechanical worker hardest (least contextualised, most able to commit, push, send or',
      'delete). Absent the hook, glob it by hand -- grep -h ''^#'' on declared/*.md, grep -h',
      '''^###'' on observed/*.md, then the newest entries of each observed file -- but prefer the',
      'hook: a floor assembled by hand gets done partially or skipped, and afterwards nothing',
      'can tell the difference.',
      '',
      'The floor carries LEARNED CONTENT, not only titles. Headings tell you what exists;',
      'they tell you nothing the system has learned. Every close-session and close-day',
      'appends to observed/ -- if the next session never reads what was appended, the loop',
      'does not close. It reads the NEWEST end because the folders are written differently:',
      'declared/ is RESTATED (rewritten in place, no newest end), observed/ ACCUMULATES',
      '(dated). That slice is BOUNDED -- at ten times the entries it reads',
      'the same five per file while the headings still index all of them. Recency is not',
      'relevance: an older entry that matters is one title away, and antifragile titles are',
      'all in front of you, which is what scan-before-executing-commands needs.',
      '',
      'BOTH FOLDERS VARY FROM VAULT TO VAULT: the framework ships five declared files and',
      'nine observed ones and operators rename them, add their own, and write them in their',
      'own language, so a named list silently skips whatever it does not mention. Measured,',
      'a floor naming four observed files found ZERO titles on a renamed vault -- and a',
      'floor at zero is indistinguishable from one that fired.',
      '',
      'ABOVE THE FLOOR THERE ARE NO TIERS -- ONLY FIT. Intelligence is the right',
      'information at the right time, not the largest pile you can afford. Nothing to',
      'qualify for, no level to reach: open what the work points at, to the depth it',
      'needs, when it points there.',
      '',
      '  DEPTH IS YOURS TO SET, per file, without asking. The floor gave you five recent',
      '  entries per observed file; if a title above them is what the task turns on, open',
      '  that entry, or twenty, or the file. If ONE declared file answers your question,',
      '  read that one rather than the folder. The floor is a starting position, NOT an',
      '  allowance. If you catch yourself thinking "I am only at the floor, so I should',
      '  not read that" -- that is the misreading. There is no permission gate above it.',
      '',
      '  LATER BEATS SPECULATIVELY EARLIER. Reading declared/ at minute thirty, having',
      '  just discovered the deliverable goes out in their name, is better fit than',
      '  reading it at minute one in case it might. Reaching mid-task is the NORMAL MODE,',
      '  not a fallback. What you cannot discover at the moment of need is what you never',
      '  knew existed -- the floor exists for exactly that.',
      '',
      '  TWO DEPTHS WORTH NAMING, as costs rather than permissions:',
      '    ALL of context/declared/ -- when what you produce will be read as the words of',
      '      the operator, or act on their behalf. OPERATOR-FACING IS FAR BROADER THAN',
      '      GHOSTWRITING, and this is where the question gets misread. If a human will',
      '      read your prose and it carries their name or their team name -- a message, a',
      '      post, a note, a release note, a README line, a repo description, an email, a',
      '      reply, a doc -- it lands as THEIRS. The test is NOT "was I asked to imitate',
      '      them"; it is "WILL A HUMAN READ THIS AS COMING FROM THEM". Measured: workers',
      '      asked for a Slack message, a release note and a repo description climbed to',
      '      declared/ once in three. All three were operator-facing; none said so.',
      '      Writing prose a person will read? Assume yes.',
      '      the operator, or act on their behalf. It is the SMALL one, and voice is the',
      '      one thing whose absence you cannot detect in your own output: under-read',
      '      observed/ and the gap shows as work visibly missing something; under-read',
      '      declared/ and it comes back fluent, correct, and not theirs, with nothing in',
      '      it looking wrong. Only one of the two failures announces itself. (Do NOT',
      '      also preload all of observed/ for this.)',
      '    ONE VENTURE folder -- when the task is about that venture.',
      '',
      '  READING EVERY FILE IN declared/, observed/ AND EVERY VENTURE IS NOT THE TOP OF A',
      '  LADDER. It is the degenerate case, correct in two situations only: the whole',
      '  context is cheaper than deciding what to skip (run context-rungs.py; if the',
      '  verdict says read it all, read it all), or THE TASK IS THE CONTEXT ITSELF --',
      '  synthesis across their history, auditing or compacting the observed files,',
      '  answering AS them. Outside those two, reaching for everything is not',
      '  thoroughness, it is the absence of a judgment.',
      '',
      '  The map is enough for work checkable without knowing the operator: code, tests,',
      '  file operations, data, mechanical sweeps -- until it is not.',
      '',
      'DOES THE TASK TOUCH A VENTURE? Read that venture folder from context/ventures/.',
      'That folder is PARTITIONED where the other two are global, so the floor lists the',
      'ventures and you open the one that applies. about_business.md does NOT substitute:',
      'measured, it is ~1,000 words summarising over 100,000, and the detail lives in each',
      'venture own files. Reading the summary and believing you have venture context is',
      'mistaking the index for the territory.',
      '',
      'EITHER WAY THE REST STAYS OPEN TO YOU -- that is what the map is for. You hold the',
      'entry TITLES of observed/ and its newest entries, not its older bodies. That is an',
      'index-then-open pattern, NOT because any of it is off limits. Open any of it the',
      'moment a title or the work points at it: a task touching a person or a venture',
      'usually wants ecosystem.md or business.md; unsure how they like something done,',
      'preferences.md. Reaching mid-task is expected, not exceptional. If you catch',
      'yourself guessing at how they would phrase something, who someone is, or whether',
      'they have already decided this -- stop guessing and read.',
      '',
      'Genuinely hard to place? Load the right-context skill -- that is where this judgment',
      'lives in full.',
      '',
      'UNSURE IS NOT A THIRD ANSWER -- read MORE, not less, for that same asymmetry. Over-reading',
      'costs tokens once; under-reading costs the voice of the operator and fails silently.',
      'If the call is genuinely hard, load the right-context skill -- it carries the full',
      'ladder and measures what each rung costs in THIS vault (hooks/context/context-rungs.py).',
      '',
      'Describing this rule is not doing it: right after the CLAUDE.md identity check, the next',
      'thing you do is the ls.',
      ''
    ) -join [Environment]::NewLine)

    $handoff = New-AiosHandoffDir -Base $env:TEMP
    $taskFile = Join-Path $handoff "aios-spawn-task-$Name.md"
    # In %TEMP% itself (per-user), never in the handoff folder, which is granted with --add-dir: a
    # worker's edit to a file there would become its own system prompt on the next respawn.
    $preambleFile = Join-Path $env:TEMP "aios-spawn-preamble-$Name.md"
    Set-Content -Path $preambleFile -Value $taskPreamble -Encoding UTF8
    Set-Content -Path $taskFile -Value $Task -Encoding UTF8
    # An ADVISED worker on a Sonnet- or Haiku-class model gets a consult instruction: unprompted,
    # those executors almost never call the advisor (MODEL-ROUTING.md, section "The advisor"). Opus and
    # Fable call it well on their own, and the instruction lowered their pass rates.
    if ($spawnAdvisor -and ($spawnModel -match 'sonnet|haiku')) {
        $advisorBlock = @(
        '',
        '# You have an advisor',
        '',
        'This worker runs with an advisor: a stronger model you can consult through the `advisor`',
        'tool. It sees everything you have done so far and returns short advice. It only helps if',
        'you call it, and workers on your model rarely do unprompted, so:',
        '',
        '- Call it once BEFORE substantive work, with your plan.',
        '- Call it once BEFORE you declare the task done. Save your work first (write the file,',
        '  commit if the task says to), so nothing is lost if the call is slow.',
        '- Call it when you are stuck, or about to choose between two approaches.',
        '- Ask it to keep its guidance under 80 words.'
        ) -join "`n"
        Add-Content -Path $taskFile -Value $advisorBlock -Encoding UTF8
    }

    # In-process (in-shell) when NOT inside a Claude Code session, OR when this is an
    # AIOS-Glass-made terminal ($env:AIOS_GLASS_TERM). Glass created the terminal natively
    # (e.g. fulfilling a spawn-inbox request), so boot the worker in-place rather than
    # opening a redundant Windows Terminal window. The $env:CLAUDECODE check alone isn't
    # enough -- a Glass terminal inherits it when the IDE was launched from a Claude session.
    if ((-not $env:CLAUDECODE) -or $env:AIOS_GLASS_TERM) {
        # In-process path: set CLAUDE_MODEL for the call only, then restore (no leak).
        # Set the per-spawn variables for the call only, then restore them (no leak).
        $prev = @{ M = $env:CLAUDE_MODEL; E = $env:CLAUDE_EFFORT; A = $env:CLAUDE_ADVISOR_MODEL; D = $env:CLAUDE_ADD_DIRS; I = $env:CLAUDE_INHERIT_MODEL; P = $env:CLAUDE_SPAWN_PREAMBLE }
        $env:CLAUDE_SPAWN_PREAMBLE = $preambleFile
        if ($spawnModel)   { $env:CLAUDE_MODEL = $spawnModel }
        $env:CLAUDE_INHERIT_MODEL = if ($InheritModel) { '1' } else { $null }
        if ($Effort)       { $env:CLAUDE_EFFORT = $Effort }
        if ($spawnAdvisor) { $env:CLAUDE_ADVISOR_MODEL = $spawnAdvisor }
        if ($AddDir)       { $env:CLAUDE_ADD_DIRS = ($AddDir -join "`n") }
        try { Invoke-ClaudeWithRespawn -Name $Name -BootstrapFile $taskFile }
        finally { $env:CLAUDE_MODEL = $prev.M; $env:CLAUDE_EFFORT = $prev.E; $env:CLAUDE_ADVISOR_MODEL = $prev.A; $env:CLAUDE_ADD_DIRS = $prev.D; $env:CLAUDE_INHERIT_MODEL = $prev.I; $env:CLAUDE_SPAWN_PREAMBLE = $prev.P }
        return
    }

    # Build the script the new shell will run. Pass via -EncodedCommand because
    # wt.exe treats unescaped semicolons as tab separators -- a -Command string
    # with multiple statements would be split across phantom tabs.
    # Open the SAME PowerShell edition the wrapper was installed under -- not
    # just "pwsh if it exists". The wrapper lives in this edition's $PROFILE;
    # opening the other edition would dot-source a different (wrapper-less)
    # profile -> Invoke-ClaudeWithRespawn: command not found. Match the running
    # edition (Core = pwsh, Desktop = Windows PowerShell 5.1).
    $shell = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh' } else { 'powershell' }
    # Inject the model into the new shell's env before it launches (mirrors the
    # in-process path). Empty when no --tier override -> frontier default.
    $modelStmt = if ($spawnModel) { "`$env:CLAUDE_MODEL = $(_aios_Quote $spawnModel)" } else { '' }
    $inheritStmt = if ($InheritModel) { "`$env:CLAUDE_INHERIT_MODEL = '1'" } else { "`$env:CLAUDE_INHERIT_MODEL = `$null" }
    $effortStmt = if ($Effort) { "`$env:CLAUDE_EFFORT = '$Effort'" } else { '' }
    $advisorStmt = if ($spawnAdvisor) { "`$env:CLAUDE_ADVISOR_MODEL = '$spawnAdvisor'" } else { '' }
    # The folders reach the new shell as base64 DATA, never as code: PowerShell also reads the
    # typographic (curly) single quotes as single-quote delimiters, so checking a path for ' alone would let a folder
    # name close the string and run whatever follows. The base64 alphabet has no quote of any kind.
    $addDirStmt = if ($AddDir) {
        $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes(($AddDir -join "`n")))
        "`$env:CLAUDE_ADD_DIRS = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$b64'))"
    } else { '' }
    $inner = @"
. `$PROFILE
$modelStmt
$inheritStmt
$effortStmt
$advisorStmt
$addDirStmt
`$env:CLAUDE_SPAWN_PREAMBLE = $(_aios_Quote $preambleFile)
Set-Location $(_aios_Quote $PWD.Path)
Invoke-ClaudeWithRespawn -Name $(_aios_Quote $Name) -BootstrapFile $(_aios_Quote $taskFile)
"@
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($inner))

    $wt = Get-Command wt.exe -ErrorAction SilentlyContinue
    if (-not $wt) {
        Start-Process $shell -ArgumentList @('-NoExit', '-EncodedCommand', $encoded)
        return
    }
    Start-Process wt.exe -ArgumentList @('new-tab', '--title', $Name, $shell, '-NoExit', '-EncodedCommand', $encoded)

    # Force the new WT window to foreground. Start-Process from a child of the
    # IDE doesn't get foreground rights on Windows, so the tab opens hidden
    # behind the IDE. The HWND_TOPMOST/HWND_NOTOPMOST toggle bypasses this.
    Start-Sleep -Milliseconds 600
    if (-not ([System.Management.Automation.PSTypeName]'SpawnUtil.Win').Type) {
        Add-Type -Namespace SpawnUtil -Name Win -MemberDefinition @"
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")] public static extern bool SetWindowPos(System.IntPtr hWnd, System.IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
"@
    }
    $wtProc = Get-Process -Name WindowsTerminal -ErrorAction SilentlyContinue |
              Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } |
              Sort-Object StartTime -Descending |
              Select-Object -First 1
    if ($wtProc) {
        $h = $wtProc.MainWindowHandle
        [SpawnUtil.Win]::ShowWindow($h, 9) | Out-Null            # SW_RESTORE
        [SpawnUtil.Win]::SetWindowPos($h, [IntPtr]-1, 0, 0, 0, 0, 0x0001 -bor 0x0002) | Out-Null  # HWND_TOPMOST
        [SpawnUtil.Win]::SetWindowPos($h, [IntPtr]-2, 0, 0, 0, 0, 0x0001 -bor 0x0002) | Out-Null  # HWND_NOTOPMOST
        [SpawnUtil.Win]::SetForegroundWindow($h) | Out-Null
    }
}

function _aios_CreationDate([int] $Id) {
    # The creation time of the process at that pid now, or $null when there is none (#445). spawn-kill
    # reads it again just before each Stop-Process: Windows reuses a pid, and the creation time is what
    # tells the process resolved a moment ago from a new one that took its number.
    $p = Get-CimInstance Win32_Process -Filter "ProcessId=$Id" -ErrorAction SilentlyContinue
    if ($p) { return $p.CreationDate }
    return $null
}

function spawn-kill {
    # Close one named session on Windows (#417). The target is the session whose name in the session
    # registry ($env:CLAUDE_CONFIG_DIR\sessions or ~\.claude\sessions, *.json only) is EXACTLY the
    # name given. It used to be the first process whose command line matched
    # "*--remote-control*--name*$Name*", so a longer name, or a prompt that mentioned the name, was
    # enough to be killed, and a session started without --remote-control was never found.
    #
    # Two live sessions with the name: refuses and lists them. None: says so and removes nothing.
    # Windows has no process groups: claude is stopped, and its parent too ONLY when the parent is the
    # shell this wrapper's spawn opened for it (its -EncodedCommand runs Invoke-ClaudeWithRespawn for
    # this name), so the respawn loop ends with it. Any other parent (an IDE terminal, a user's shell)
    # is left alone. The session's files are removed only after it is gone.
    [CmdletBinding()]
    param([Parameter(Mandatory, Position=0)] [string] $Name)

    $cfg = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }
    $dir = Join-Path $cfg 'sessions'
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        Write-Warning "[spawn-kill] cannot read the session registry ($dir); nothing was done."
        return
    }
    try { $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction Stop) }
    catch {
        Write-Warning "[spawn-kill] cannot read the session registry ($dir); nothing was done."
        return
    }
    $hits = @()
    foreach ($f in $files) {
        if ($f.Extension -ne '.json') { continue }
        try { $rec = Get-Content -Raw -LiteralPath $f.FullName -ErrorAction Stop | ConvertFrom-Json } catch { continue }
        if ($null -eq $rec -or -not ($rec.name -is [string]) -or $rec.name -cne $Name) { continue }
        $sp = 0
        if (-not [int]::TryParse([string]$rec.pid, [ref]$sp) -or $sp -le 0) { continue }
        $proc = Get-CimInstance Win32_Process -Filter "ProcessId=$sp" -ErrorAction SilentlyContinue
        if (-not $proc -or ($proc.Name -ne 'claude.exe' -and $proc.Name -ne 'node.exe')) { continue }
        # A pid is reused: a process created after the session registered is not that session. An entry
        # or a process whose start cannot be read is not provably that session either.
        $s = $rec.startedAt
        if (-not ($s -is [int] -or $s -is [long] -or $s -is [double] -or $s -is [decimal])) { continue }
        $started = [double]$s
        if (-not ($started -gt 0 -and $started -lt 1e14) -or -not $proc.CreationDate) { continue }
        $createdMs = ($proc.CreationDate.ToUniversalTime() - [datetime]'1970-01-01').TotalMilliseconds
        if ($createdMs -gt $started + 5000) { continue }
        $hits += $proc
    }
    if ($hits.Count -eq 0) {
        Write-Warning "[spawn-kill] no live session named '$Name'; nothing was done."
        return
    }
    if ($hits.Count -gt 1) {
        Write-Warning "[spawn-kill] $($hits.Count) live sessions are named '$Name'; refusing to choose. Close the right one from its own terminal:"
        $hits | ForEach-Object { Write-Warning "  pid $($_.ProcessId)  started $($_.CreationDate)" }
        return
    }
    $claudeProc = $hits[0]
    $loop = $null
    $parent = Get-CimInstance Win32_Process -Filter "ProcessId=$($claudeProc.ParentProcessId)" -ErrorAction SilentlyContinue
    if ($parent -and ($parent.Name -eq 'powershell.exe' -or $parent.Name -eq 'pwsh.exe') -and
        $parent.CommandLine -match '-EncodedCommand\s+(\S+)') {
        try {
            $inner = [System.Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($Matches[1]))
            if ($inner.Contains("Invoke-ClaudeWithRespawn -Name $(_aios_Quote $Name) ")) { $loop = $parent }
        } catch { $loop = $null }
    }
    # Before each stop: is the same process still at that pid? (#445, as the bash wrapper re-checks.)
    $sameAsResolved = { param($proc) $now = _aios_CreationDate $proc.ProcessId; [bool]($now -and $proc.CreationDate -and $now -eq $proc.CreationDate) }
    if (-not (& $sameAsResolved $claudeProc)) {
        Write-Warning "[spawn-kill] '$Name' ended before it was signalled; nothing was done."
        return
    }
    if ($loop -and -not (& $sameAsResolved $loop)) { $loop = $null }   # its pid now names another process
    if ($loop) { Stop-Process -Id $loop.ProcessId -Force -ErrorAction SilentlyContinue }
    if (& $sameAsResolved $claudeProc) { Stop-Process -Id $claudeProc.ProcessId -Force -ErrorAction SilentlyContinue }
    Wait-Process -Id $claudeProc.ProcessId -Timeout 5 -ErrorAction SilentlyContinue
    if (& $sameAsResolved $claudeProc) {
        Write-Warning "[spawn-kill] '$Name' (PID $($claudeProc.ProcessId)) is still running."
        return
    }
    Remove-Item -LiteralPath "$env:TEMP\spawn-task-$Name.md","$env:TEMP\spawn-launch-$Name.ps1" -Force -ErrorAction SilentlyContinue
    if ($loop) {
        Write-Host "[ok] killed '$Name' (PID $($claudeProc.ProcessId) and its respawn shell $($loop.ProcessId))"
    } else {
        Write-Host "[ok] ended '$Name' (PID $($claudeProc.ProcessId); its parent was left alone: not a shell this wrapper opened for it)"
    }
}
# Account commands. The aliases and the rotation order live in ~/.aios/accounts.json and are
# resolved by the script. It is a bash script, so it runs under Git Bash: a bare `bash` here can
# resolve to the WSL launcher in System32, which sees a different home and different credentials.
function Invoke-ClaudeIdentity {
    $bash = $null
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($null -ne $git) {
        $root = Split-Path -Parent (Split-Path -Parent $git.Source)
        foreach ($rel in @('bin\bash.exe', 'usr\bin\bash.exe')) {
            $cand = Join-Path $root $rel
            if (Test-Path $cand) { $bash = $cand; break }
        }
    }
    if ($null -eq $bash) {
        foreach ($cand in @("$env:ProgramFiles\Git\bin\bash.exe", "${env:ProgramFiles(x86)}\Git\bin\bash.exe")) {
            if (Test-Path $cand) { $bash = $cand; break }
        }
    }
    if ($null -eq $bash) { Write-Host "Git Bash not found. Install Git for Windows." -ForegroundColor Red; return }
    & $bash "$HOME/aios/hooks/claude-identity/claude-identity.sh" @args
}
function claude-whoami { Invoke-ClaudeIdentity whoami @args }
function claude-switch { Invoke-ClaudeIdentity switch @args }

# ==== END claude-spawn-wrappers ====
'@

[System.IO.File]::AppendAllText($RC, $WRAPPER + [Environment]::NewLine, $appendEnc)

# ---- Append the dynamic primary-session function ----
# Operators get a shell function matching their declared primary session
# name (from USER.md). For fresh-clone operators without a session name yet,
# falls back to `claude` as a generic-safe placeholder. Re-running this
# script after personalizing USER.md swaps the placeholder for their name.
#
# **Wrapped in its own banner** so re-installs cleanly strip it regardless of
# the previous primary-session name -- handles rename N->N+1 without leaving
# orphan function definitions in the profile.
$PRIMARY_FN = @"

# ==== claude-primary-session (managed by hooks/claude-identity/install-wrappers.ps1) ====
# Primary-session shorthand -- runs ``$PRIMARY_NAME`` as a named, respawn-capable
# session. Re-run install-wrappers.ps1 after editing USER.md to rename this
# function to your actual session name.
function $PRIMARY_NAME {
    if (`$args[0] -eq '-c' -or `$args[0] -eq '--continue') { Invoke-ClaudeWithRespawn -Name '$PRIMARY_NAME' -InitialSessionId '--continue' }
    elseif (`$args[0] -eq '-r' -or `$args[0] -eq '--resume') { Invoke-ClaudeWithRespawn -Name '$PRIMARY_NAME' -InitialSessionId `$args[1] }
    else { Invoke-ClaudeWithRespawn -Name '$PRIMARY_NAME' }
}
# ==== END claude-primary-session ====
"@

[System.IO.File]::AppendAllText($RC, $PRIMARY_FN + [Environment]::NewLine, $appendEnc)

Write-Host "[ok] Appended new wrapper block + $PRIMARY_NAME() shorthand to $RC"

# ---- Verify by inspecting profile content ----
# Why we don't use Get-Command here: this installer runs in the parent shell,
# but the profile is dot-sourced INTO the parent shell. If sourcing fails for
# any reason (parse error, missing prerequisite), the verification gives a
# false negative even when the wrapper was correctly written. Verifying file
# content (mirroring install-wrappers.sh's content-check approach) avoids
# this entire class of false-negative.
#
# -Encoding UTF8 is load-bearing: without it, Windows PowerShell 5.1 falls back
# to the system ANSI codepage for a BOM-less profile, so the text we verify is
# not the text on disk.
$profileText = Get-Content $RC -Raw -Encoding UTF8
$RESPAWN_FN_OK  = if ($profileText -match 'function\s+Invoke-ClaudeWithRespawn') { 1 } else { 0 }
$SPAWN_FN_OK    = if ($profileText -match 'function\s+spawn\s*\{') { 1 } else { 0 }
$RESPAWN_LOOP_OK = if ($profileText -match 'CLAUDE_RESPAWN_CAPABLE') { 1 } else { 0 }
$SPAWN_WT_OK    = if ($profileText -match 'WindowsTerminal') { 1 } else { 0 }

# Content checks answer "is the text present" -- NOT "can PowerShell run this".
# A profile can contain every marker above and still be syntactically invalid,
# in which case the shell aborts the whole file at startup and the operator
# loses every function it defines, from an installer that reported success.
# That is not hypothetical: a BOM-less .ps1 carrying a non-ASCII glyph decoded
# under the ANSI codepage produces a curly quote, PowerShell treats curly
# quotes as string delimiters, and the profile stops parsing mid-string.
# So the last word belongs to the parser, not to a regex.
$parseErrors = $null
[System.Management.Automation.Language.Parser]::ParseFile($RC, [ref]$null, [ref]$parseErrors) | Out-Null
$PARSE_OK = if ($parseErrors -and $parseErrors.Count -gt 0) { 0 } else { 1 }

Write-Host ""
Write-Host "Verification (profile-content check):"
Write-Host "  Invoke-ClaudeWithRespawn defined: $RESPAWN_FN_OK (expect 1)"
Write-Host "  spawn defined:                    $SPAWN_FN_OK (expect 1)"
Write-Host "  CLAUDE_RESPAWN_CAPABLE present:   $RESPAWN_LOOP_OK (expect 1)"
Write-Host "  WindowsTerminal foreground logic: $SPAWN_WT_OK (expect 1)"
Write-Host "  profile parses cleanly:           $PARSE_OK (expect 1)"
Write-Host ""

if ($PARSE_OK -eq 0) {
    Write-Host "[fail] The profile does not parse. Reporting the errors, then rolling back." -ForegroundColor Red
    foreach ($e in $parseErrors) {
        Write-Host ("    line {0}: {1}" -f $e.Extent.StartLineNumber, $e.Message) -ForegroundColor Red
    }
    Write-Host ""
    Write-Host "  This is a bug in the installer, not in your setup -- please report it." -ForegroundColor Red
}

if ($PARSE_OK -eq 1 -and $RESPAWN_FN_OK -eq 1 -and $SPAWN_FN_OK -eq 1 -and $RESPAWN_LOOP_OK -eq 1 -and $SPAWN_WT_OK -eq 1) {
    Write-Host "[ok] Wrappers installed successfully."
    Write-Host ""
    Write-Host "Next steps:"
    Write-Host "  - In your CURRENT PowerShell, dot-source the profile to pick up the new wrapper:"
    Write-Host "      . `$PROFILE"
    Write-Host "  - New PowerShell windows pick up the new wrappers automatically."
    Write-Host "  - Backup at $BACKUP if you need to roll back."
    $script:installDone = $true
    exit 0
} else {
    Write-Host "[warn] Verification failed. Restoring backup and exiting." -ForegroundColor Yellow
    Restore-Profile
    exit 1
}
} catch {
    Write-Host "[fail] The install stopped partway: $($_.Exception.Message)" -ForegroundColor Red
    Restore-Profile
    exit 1
} finally {
    if (-not $script:installDone -and -not $script:profileRestored) { Restore-Profile }
}
