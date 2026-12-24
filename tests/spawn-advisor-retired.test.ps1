# tests/spawn-advisor-retired.test.ps1 -- spawn -Advisor starts the worker without an advisor (#646).
#
# Claude Code retired its advisor. The switch stays accepted, so an older script still runs, and does
# nothing but say so. This installs the wrappers into a scratch profile and runs the real spawn on both
# of its paths, with and without the switch: the new window's script, the worker's task file and the
# launcher call must be the same, and exactly one line must say the advisor is retired.
#
# Run it under both editions:
#   powershell -ExecutionPolicy Bypass -File tests\spawn-advisor-retired.test.ps1     (5.1)
#   pwsh -File tests\spawn-advisor-retired.test.ps1                                     (7)
# ASCII-only (see install-wrappers.ps1's header).

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Installer = Join-Path $Root 'hooks\claude-identity\install-wrappers.ps1'
$Exe = (Get-Process -Id $PID).Path
$T = Join-Path ([System.IO.Path]::GetTempPath()) ('sar-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $T | Out-Null
$script:Pass = 0
$script:Fail = 0
function Ok([string]$m) { Write-Host "  ok    $m"; $script:Pass++ }
function No([string]$m) { Write-Host "  FAIL  $m"; $script:Fail++ }

$P = Join-Path $T 'profile.ps1'
[System.IO.File]::WriteAllText($P, "# mine`r`n")
$cmd = "`$global:PROFILE = '$P'; & '$Installer'; exit `$LASTEXITCODE"
$ErrorActionPreference = 'Continue'
$out = & $Exe -NoProfile -NoLogo -ExecutionPolicy Bypass -Command $cmd 2>&1 | Out-String
$code = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
if ($code -ne 0) { Write-Host "  FAIL  test setup: the installer exited $code`n$out"; exit 1 }
. $P

# Caught, never started. A function outranks the cmdlet of the same name, and replaces the launcher.
$script:Started = $null
$script:Launched = $null
function Start-Process { $script:Started = $args }
function Invoke-ClaudeWithRespawn {
    param([string] $Name, [string] $BootstrapFile)
    $script:Launched = "$Name|$env:CLAUDE_MODEL|$env:CLAUDE_EFFORT|$env:CLAUDE_ADVISOR_MODEL"
}

# One spawn on one path: what it would start, the task the worker reads, and what it printed.
function Get-Spawn([bool]$InPlace, [hashtable]$Extra) {
    $prev = @{ T = $env:TEMP; C = $env:CLAUDECODE; G = $env:AIOS_GLASS_TERM }
    $script:Started = $null; $script:Launched = $null
    Get-ChildItem -LiteralPath $T -Directory -Filter 'handoff-*' | Remove-Item -Recurse -Force
    try {
        $env:TEMP = $T; $env:AIOS_GLASS_TERM = $null
        $env:CLAUDECODE = if ($InPlace) { $null } else { '1' }
        $said = spawn advcheck 'say hello' -Tier scale -Effort low @Extra 3>&1 | Out-String -Width 400
    } finally {
        $env:TEMP = $prev.T; $env:CLAUDECODE = $prev.C; $env:AIOS_GLASS_TERM = $prev.G
    }
    $what = $script:Launched
    if (-not $InPlace) {
        $flat = @($script:Started | ForEach-Object { $_ })
        $i = [array]::IndexOf($flat, '-EncodedCommand')
        $what = if ($i -lt 0) { $null } else { [System.Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($flat[$i + 1])) }
    }
    $task = Get-ChildItem -LiteralPath $T -Recurse -Filter 'aios-spawn-task-advcheck.md' | Select-Object -First 1
    return @{
        Starts = if ($what) { $what -replace 'handoff-[0-9a-f]+', 'handoff-X' } else { $null }
        Task   = if ($task) { (Get-Content -LiteralPath $task.FullName -Raw).Trim() } else { $null }
        Lines  = ([regex]::Matches($said, 'retired its advisor')).Count
    }
}

foreach ($path in @(@{ N = 'a new window'; I = $false }, @{ N = 'in place'; I = $true })) {
    $want = Get-Spawn $path.I @{}
    if (-not $want.Starts -or $want.Task -cne 'say hello') { No "$($path.N): the reference spawn started nothing, or its task is '$($want.Task)'"; continue }
    if ($want.Lines -eq 0) { Ok "$($path.N): a spawn without -Advisor says nothing about it" } else { No "$($path.N): it speaks of the advisor unasked" }
    foreach ($v in 'judgment', 'claude-opus-5-5', 'x","permissions":{}') {
        $got = Get-Spawn $path.I @{ Advisor = $v }
        if ($got.Starts -ceq $want.Starts) { Ok "$($path.N): -Advisor $v starts the same worker" } else { No "$($path.N): -Advisor $v changed what starts`n$($got.Starts)" }
        if ($got.Task -ceq 'say hello') { Ok "$($path.N): -Advisor $v leaves the task as written" } else { No "$($path.N): the task became '$($got.Task)'" }
        if ($got.Lines -eq 1) { Ok "$($path.N): -Advisor $v says once that it is retired" } else { No "$($path.N): it said so $($got.Lines) times" }
    }
}

Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "-- RESULT: $script:Pass passed, $script:Fail failed  (PowerShell $($PSVersionTable.PSVersion) $($PSVersionTable.PSEdition)) --"
if ($script:Fail -ne 0) { exit 1 }
exit 0
