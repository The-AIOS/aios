# tests/spawn-quoted-paths.test.ps1 -- spawn starts a worker when the user's folder holds a quote (#583).
#
# With no in-place terminal, spawn writes a small script for a new window and passes it as
# -EncodedCommand. The paths in it are single-quoted strings, and a Windows profile folder can hold
# an apostrophe (C:\Users\O'Brien). This installs the wrappers into a scratch profile, runs the real
# spawn from a folder with a quote in its name (and %TEMP% there too), catches what it would start
# instead of starting it, and reads the script back with PowerShell's own parser: no parse errors,
# and each value is the real path. One case per quote PowerShell honours, straight and curly, plus
# a control: the same spawn with the quoting taken out must fail, or this file tests nothing.
#
# Run it under both editions:
#   powershell -ExecutionPolicy Bypass -File tests\spawn-quoted-paths.test.ps1     (5.1)
#   pwsh -File tests\spawn-quoted-paths.test.ps1                                     (7)
# ASCII-only (see install-wrappers.ps1's header).

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Installer = Join-Path $Root 'hooks\claude-identity\install-wrappers.ps1'
$Exe = (Get-Process -Id $PID).Path
$T = Join-Path ([System.IO.Path]::GetTempPath()) ('sqp-' + [guid]::NewGuid().ToString('N'))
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

# Caught, never started. A function outranks the cmdlet of the same name.
$script:Started = $null
function Start-Process { $script:Started = $args }

# What spawn would run in the new window, from a folder named $Leaf that is also %TEMP%.
function Get-SpawnScript([string]$Leaf, [string]$Worker = 'quote-check', [hashtable]$Extra = @{}) {
    $dir = Join-Path $T $Leaf
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $prev = @{ T = $env:TEMP; C = $env:CLAUDECODE; G = $env:AIOS_GLASS_TERM }
    $script:Started = $null
    Push-Location -LiteralPath $dir
    try {
        $env:TEMP = $dir; $env:CLAUDECODE = '1'; $env:AIOS_GLASS_TERM = $null
        spawn $Worker 'say hello' @Extra | Out-Null
    } finally {
        Pop-Location
        $env:TEMP = $prev.T; $env:CLAUDECODE = $prev.C; $env:AIOS_GLASS_TERM = $prev.G
    }
    $flat = @($script:Started | ForEach-Object { $_ })
    $i = [array]::IndexOf($flat, '-EncodedCommand')
    if ($i -lt 0) { return $null }
    return @{ Dir = $dir; Text = [System.Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($flat[$i + 1])) }
}

# The parse errors, and every single-quoted string's value, as PowerShell reads them.
function Read-Script([string]$Text) {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
    $strings = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
        $n.StringConstantType -eq 'SingleQuoted' }, $true) | ForEach-Object { $_.Value })
    return @{ Errors = @($errors).Count; Strings = $strings }
}
function Test-Paths($s) {
    $r = Read-Script $s.Text
    $task = @($r.Strings | Where-Object { $_ -clike '*aios-spawn-task-quote-check.md' -and $_.StartsWith($s.Dir) })
    $pre = Join-Path $s.Dir 'aios-spawn-preamble-quote-check.md'
    return ($r.Errors -eq 0) -and ($r.Strings -ccontains $s.Dir) -and ($r.Strings -ccontains $pre) -and
        ($task.Count -eq 1) -and (Test-Path -LiteralPath $task[0]) -and ($r.Strings -ccontains 'quote-check')
}

Write-Host "-- spawn's new-window script, from a folder with a quote in its name --"
$cases = [ordered]@{ 'no quote' = 'plain'; "a straight apostrophe" = "O'Brien" }
foreach ($q in 0x2018, 0x2019, 0x201A, 0x201B) { $cases[('curly quote U+{0:X4}' -f $q)] = 'O' + [char]$q + 'Brien' }
foreach ($k in $cases.Keys) {
    $s = Get-SpawnScript $cases[$k]
    if (-not $s) { No "$k`: spawn started nothing" }
    elseif (Test-Paths $s) { Ok "$k`: the script parses, and the folder, the task and the preamble are the real paths" }
    else { No "$k`: the script is wrong`n$($s.Text)" }
}

Write-Host "-- a quote in the model or in the worker's name --"
$s = Get-SpawnScript 'plain' "it's-me" @{ Model = "a'b" }
$r = if ($s) { Read-Script $s.Text } else { $null }
if ($r -and $r.Errors -eq 0 -and ($r.Strings -ccontains "a'b") -and ($r.Strings -ccontains "it's-me")) { Ok 'the script parses, and holds the model and the name as given' }
else { No "the model or the name broke the script`n$($s.Text)" }
# spawn-kill finds a worker's window by a text it looks for in that script. The text is taken from the
# function itself, and filled in as it would be for this name.
$m = [regex]::Match((Get-Command spawn-kill).Definition, '\$inner\.Contains\("(.+?)"\)')
$Name = "it's-me"
$needle = if ($m.Success) { $ExecutionContext.InvokeCommand.ExpandString($m.Groups[1].Value) } else { $null }
if ($needle -and $s -and $s.Text.Contains($needle)) { Ok 'spawn-kill recognises the window of a worker with a quote in its name' }
else { No "spawn-kill looks for a text the script does not hold: $needle" }

Write-Host "-- control: without the doubling, the same spawn is broken --"
function _aios_Quote([string] $Value) { return "'" + $Value + "'" }
$s = Get-SpawnScript "O'Brien"
if ($s -and -not (Test-Paths $s)) { Ok 'the check above notices an undoubled quote' } else { No 'the check passes with the quoting taken out, so it proves nothing' }

Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "-- RESULT: $script:Pass passed, $script:Fail failed  (PowerShell $($PSVersionTable.PSVersion) $($PSVersionTable.PSEdition)) --"
if ($script:Fail -ne 0) { exit 1 }
exit 0
