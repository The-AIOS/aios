<#
.SYNOPSIS
  aios-star-check -- the in-product star ask, as a verdict. No UI, no prompt, no nag.

.DESCRIPTION
  Windows sibling of hooks/pipeline/aios-star-check. Same five verdicts (link added in #351), same
  fail-closed rule, same tenure gate, same fixed repo allowlist, same three-state decline record in
  .aios-update.

  WHY A SECOND IMPLEMENTATION EXISTS AT ALL -- and why this one is defensible where others
  were refused. The porting doctrine in this repo is deliberately narrow: secret-scan.sh was
  NOT ported because git invokes hooks through `sh`, and a second secret scanner is a drift
  hazard with a security blast radius. The consumer here is different. On Windows the callers
  are the App (Electron) and Glass (a Node extension host), and neither can assume Git Bash
  is on PATH -- a desktop-app user has no reason to have installed Git. A caller that cannot
  invoke the script is not served by the script existing.

  The drift hazard is real anyway, and the header of the bash version says out loud not to
  duplicate this logic. So it is guarded mechanically rather than by intention:
  `.github/workflows/validate.yml` asserts that both implementations name the same repos and
  the same four verdicts, and fails the build when they diverge. If you change one, the CI
  tells you about the other. That check is the only reason this file is acceptable.

.PARAMETER Decline
  Record the decline, once, forever.

.PARAMETER Star
  One or more repos to PUT. Reports each individually; exits non-zero if any failed.

.PARAMETER Json
  Emit JSON instead of key=value lines (for the TypeScript surfaces).
.PARAMETER Surface
  app, glass or cli (default): that surface's repo is named first (#351).
.PARAMETER Shown
  Record that the link verdict's links were shown, once (#351).
#>
[CmdletBinding()]
param(
  [switch]$Decline,
  [string[]]$Star,
  [switch]$Json,
  [ValidateSet('app', 'glass', 'cli')] [string]$Surface = 'cli',
  [switch]$Shown
)

$ErrorActionPreference = 'Continue'

$HomeDir = if ($env:HOME) { $env:HOME } else { $env:USERPROFILE }
$Tracker = if ($env:AIOS_TRACKER) { $env:AIOS_TRACKER } else { Join-Path $HomeDir 'aios\.aios-update' }

# -- The repo allowlist is FIXED and every entry is verified public --------------------
# Kept in lockstep with the bash version by a CI parity check. See that file's comment for
# why `forum` is never listed (private: invisible to strangers, and its GET 404 is
# indistinguishable from "not starred", so the tool would offer and fail forever) and why
# site/org/company-template are not (stars concentrate or they are worth nothing).
$CanonicalRepo = 'The-AIOS/aios'
$MinTenure = if ($env:AIOS_STAR_MIN_DAYS) { [int]$env:AIOS_STAR_MIN_DAYS } else { 7 }

function Write-Verdict {
  param([string]$Verdict, [string[]]$Repos, [string]$Reason)
  if (-not $Repos) { $Repos = @() }
  $urls = @($Repos | ForEach-Object { "https://github.com/$_" })
  if ($Json) {
    if ($Verdict -eq 'link') {
      [pscustomobject]@{ verdict = $Verdict; repos = @($Repos); urls = $urls; reason = $Reason } |
        ConvertTo-Json -Compress
    } else {
      [pscustomobject]@{ verdict = $Verdict; repos = $Repos; reason = $Reason } |
        ConvertTo-Json -Compress
    }
  } else {
    # Shell-quoted to match the bash sibling byte-for-byte in shape: its documented caller is
    # `eval "$(aios-star-check)"`, and an unquoted sentence in reason= gets EXECUTED. Keeping
    # both emitters identical means a caller cannot be written against one and break on the
    # other -- the divergence class the CI parity check exists to prevent.
    # POSIX-shell escaping ('\''), NOT PowerShell's doubled-quote convention. The consumer of
    # key=value output is a shell `eval`, so the escape has to be the one a shell understands;
    # emitting PowerShell's would produce a string that only PowerShell can read back, from a
    # format that exists specifically for shells.
    $q = { param($s) "'" + ($s -replace "'", "'\''") + "'" }
    "verdict=$(& $q $Verdict)"
    "repos=$(& $q ($Repos -join ' '))"
    if ($Verdict -eq 'link') { "urls=$(& $q ($urls -join ' '))" }
    "reason=$(& $q $Reason)"
  }
  exit 0
}

# -- Surface detection ------------------------------------------------------------
# PRIMARY is the surface's own announcement, not an install directory: Glass runs inside
# whatever IDE the operator uses, and no hardcoded list survives them switching editors.
function Test-SurfaceInstalled {
  param([string]$Surface)
  if (Test-Path (Join-Path $HomeDir ".aios\surfaces\$Surface.json")) { return $true }
  switch ($Surface) {
    'glass' {
      # PLAIN foreach, deliberately. `return $true` inside a ForEach-Object scriptblock
      # returns from the SCRIPTBLOCK, not the function -- the loop keeps going and the
      # function falls through to `return $false`, so Glass would read as not-installed on
      # every machine. It is the kind of defect that looks correct in review and is invisible
      # without a Windows box to run it on.
      foreach ($dir in (Get-ChildItem -Path $HomeDir -Directory -Force -ErrorAction SilentlyContinue |
                        Where-Object { $_.Name -like '.*' })) {
        $ext = Join-Path $dir.FullName 'extensions'
        if (Test-Path $ext) {
          $hit = Get-ChildItem $ext -Directory -ErrorAction SilentlyContinue |
                   Where-Object { $_.Name -match 'aios-glass' }
          if ($hit) { return $true }
        }
      }
      return $false
    }
    'app' {
      foreach ($p in @(
        (Join-Path $env:LOCALAPPDATA 'Programs\AIOS'),
        (Join-Path $env:PROGRAMFILES  'AIOS'),
        (Join-Path $HomeDir 'AppData\Local\Programs\AIOS')
      )) { if ($p -and (Test-Path $p)) { return $true } }
      return $false
    }
  }
  return $false
}

function Get-CandidateRepos {
  # The surface asking (-Surface) is named first, and counts as installed even before it has
  # announced itself.
  $out = @($CanonicalRepo)
  if ($Surface -eq 'glass' -or (Test-SurfaceInstalled 'glass')) { $out += 'The-AIOS/aios-glass' }
  if ($Surface -eq 'app'   -or (Test-SurfaceInstalled 'app'))   { $out += 'The-AIOS/aios-app' }
  if ($Surface -eq 'app')   { $out = @('The-AIOS/aios-app')   + @($out | Where-Object { $_ -ne 'The-AIOS/aios-app' }) }
  if ($Surface -eq 'glass') { $out = @('The-AIOS/aios-glass') + @($out | Where-Object { $_ -ne 'The-AIOS/aios-glass' }) }
  return $out
}

# Tenure, as the bash sibling dates it: the first commit of the tracker itself (the operator's
# own first sync), in days. $null when it cannot be dated, which the callers treat as "do not ask".
function Get-TenureDays {
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return $null }
  $dir = Split-Path -Parent $Tracker
  $leaf = Split-Path -Leaf $Tracker
  $first = & git -C $dir log --reverse --format=%ct -- $leaf 2>$null | Select-Object -First 1
  [long]$n = 0
  if (-not $first -or -not [long]::TryParse([string]$first, [ref]$n)) { return $null }
  $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  return [math]::Floor(($now - $n) / 86400)
}

function Test-LinkShown {
  if (-not (Test-Path $Tracker)) { return $false }
  return [bool](Get-Content $Tracker -ErrorAction SilentlyContinue | Where-Object { $_ -match '^star-link=shown' })
}

# The tracker is read by bash and Python as UTF-8 with LF, `repo=` at the start of line 1.
# Windows PowerShell 5.1's Set-Content -Encoding UTF8 writes a BOM and CRLF, so after any rewrite
# here `^repo=` stopped matching and a `\r` stayed on every value (#460). Write it as they do, to
# the resolved path (.NET resolves a relative one against another directory than PowerShell's).
function Write-Tracker([string[]]$Lines) {
  $p = (Resolve-Path -LiteralPath $Tracker).ProviderPath
  [System.IO.File]::WriteAllText($p, (($Lines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding $false))
}

function Set-Shown {
  if (-not (Test-Path $Tracker)) {
    Write-Error "aios-star-check: no tracker at $Tracker -- nothing recorded"; exit 0
  }
  if (Test-LinkShown) { 'already recorded'; exit 0 }
  # @(): a one-line tracker reads back as a string, and += would then glue the new line onto it.
  $kept = @(Get-Content $Tracker | Where-Object { $_ -notmatch '^star-link=' })
  $kept += "star-link=shown:$(Get-Date -Format 'yyyy-MM-dd')"
  Write-Tracker $kept
  'recorded: star-link=shown -- the links will not be shown again'
  exit 0
}

# -- Decline record: THREE-STATE -- 0 declined - 1 not declined - 2 CANNOT TELL --------
# "Cannot tell" must never collapse into "not declined": an unreadable tracker hides a prior
# decline, and asking again is the nag the three-state design exists to prevent.
function Get-DeclineState {
  if (-not (Test-Path $Tracker)) { return 2 }
  try { $c = Get-Content $Tracker -ErrorAction Stop } catch { return 2 }
  if ($c | Where-Object { $_ -match '^star-ask=declined' }) { return 0 }
  return 1
}

function Set-Decline {
  if (-not (Test-Path $Tracker)) {
    Write-Error "aios-star-check: no tracker at $Tracker -- nothing recorded"; exit 0
  }
  if ((Get-DeclineState) -eq 0) { 'already recorded'; exit 0 }
  # Writes ONLY the star-ask= line; never hash=, synced= or repo=. /aios:update owns hash=,
  # and hand-bumping it past un-pulled commits is what permanently orphans content.
  $kept = @(Get-Content $Tracker | Where-Object { $_ -notmatch '^star-ask=' })
  $kept += "star-ask=declined:$(Get-Date -Format 'yyyy-MM-dd')"
  Write-Tracker $kept
  'recorded: star-ask=declined -- this will not be asked again'
  exit 0
}

function Invoke-StarPut {
  param([string[]]$Repos)
  $ok = 0; $bad = 0
  foreach ($r in $Repos) {
    $code = $null
    try {
      $raw = & gh api -X PUT "user/starred/$r" -i 2>$null
      if ($raw) { $code = ($raw | Select-Object -First 1) -split '\s+' | Select-Object -Index 1 }
    } catch { $code = $null }
    if ($code -eq '204') { "starred=$r"; $ok++ }
    # ${r} NOT $r -- PowerShell parses `$r:` as a SCOPE QUALIFIER (the same syntax as
    # $env:PATH or $global:x), so the bare form is a parse error, not a runtime one: the whole
    # file fails to load. Invisible without executing it, which is why this lane exists.
    else { "failed=${r}:$(if ($code) { $code } else { 'no-response' })"; $bad++ }
  }
  "summary=$ok starred, $bad failed"
  if ($bad -gt 0) { exit 1 }
  exit 0
}

# -- Dispatch ------------------------------------------------------------
if ($Decline) { Set-Decline }
if ($Shown) { Set-Shown }

if ($Star) {
  if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { 'failed=all:no-gh'; exit 1 }
  Invoke-StarPut -Repos $Star
}

if ($env:AIOS_STAR_ASK -eq 'never') {
  Write-Verdict 'unknown' @() 'AIOS_STAR_ASK=never -- automated context'
}
switch (Get-DeclineState) {
  0 { Write-Verdict 'declined' @() 'decline on file in .aios-update' }
  2 { Write-Verdict 'unknown'  @() "tracker unreadable at $Tracker -- a prior decline would be invisible" }
}
$noGh = $null
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { $noGh = 'gh not installed' }
else {
  & gh auth status *> $null
  if ($LASTEXITCODE -ne 0) { $noGh = 'gh not authenticated' }
}
if ($noGh) {
  # Without gh the star state cannot be read: offer the links once, only when every other gate
  # would also let the ask through (#351).
  if (Test-LinkShown) { Write-Verdict 'unknown' @() "$noGh; the links were already shown once" }
  $days = Get-TenureDays
  if ($null -eq $days) { Write-Verdict 'unknown' @() "$noGh; tenure unverifiable, so no link either" }
  if ($days -lt $MinTenure) { Write-Verdict 'unknown' @() "$noGh; vault is ${days}d old -- the ask waits for ${MinTenure}d of use" }
  Write-Verdict 'link' @(Get-CandidateRepos) "$noGh; the star state cannot be read, so the caller may show the links once"
}
$days = Get-TenureDays
if ($null -eq $days) { Write-Verdict 'unknown' @() "cannot date this vault's first sync -- tenure unverifiable" }
if ($days -lt $MinTenure) { Write-Verdict 'unknown' @() "vault is ${days}d old -- the ask waits for ${MinTenure}d of use" }

$unstarred = @()
foreach ($repo in (Get-CandidateRepos)) {
  $code = $null
  try {
    $raw = & gh api -X GET "user/starred/$repo" -i 2>$null
    if ($raw) { $code = ($raw | Select-Object -First 1) -split '\s+' | Select-Object -Index 1 }
  } catch { $code = $null }
  switch ($code) {
    '204' { }
    '404' { $unstarred += $repo }
    default {
      Write-Verdict 'unknown' @() "inconclusive check on $repo (HTTP $(if ($code) { $code } else { 'no-response' }))"
    }
  }
}

if ($unstarred.Count -eq 0) { Write-Verdict 'starred' @() 'all candidate repos already starred' }
Write-Verdict 'unstarred' $unstarred 'not starred, never asked'
