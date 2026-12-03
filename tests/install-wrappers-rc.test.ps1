# tests/install-wrappers-rc.test.ps1 -- hooks/claude-identity/install-wrappers.ps1 against the
# three shapes #442 fixed in the bash installer (#449), each pinned by a case that fails on the
# installer before the fix:
#   1. a start banner (or an inline function) with no end: the old strip appended after it, and
#      the NEXT run deleted every line in between. Now refused, the profile left as it was.
#   2. an error between the strip and the append under $ErrorActionPreference = 'Stop' left the
#      profile stripped: the only restore was the verify's own else-branch. Now any error restores.
#   3. a symlinked $PROFILE: every write and the restore go through the link, so it stays a link.
# Plus controls: a plain install and a re-install keep the operator's lines, a failed verify still
# restores, and a profile's UTF-8 BOM survives.
#
# Each install runs in a CHILD process of this same edition, with $PROFILE pointed at a scratch
# file, so the runner's own profile is never touched. Run it under both editions:
#   powershell -ExecutionPolicy Bypass -File tests\install-wrappers-rc.test.ps1     (5.1)
#   pwsh -File tests\install-wrappers-rc.test.ps1                                     (7)
# ASCII-only (see install-wrappers.ps1's header).

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Installer = Join-Path $Root 'hooks\claude-identity\install-wrappers.ps1'
$Exe = (Get-Process -Id $PID).Path
$T = Join-Path ([System.IO.Path]::GetTempPath()) ('iwrc-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $T | Out-Null
$script:Pass = 0
$script:Fail = 0
function Ok([string]$m) { Write-Host "  ok    $m"; $script:Pass++ }
function No([string]$m) { Write-Host "  FAIL  $m"; $script:Fail++ }

function Invoke-Install([string]$ProfilePath, [string]$Script = $Installer) {
    # Single quotes only: double quotes are stripped on the way into -Command (see validate.yml).
    $cmd = "`$global:PROFILE = '$ProfilePath'; & '$Script'; exit `$LASTEXITCODE"
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $out = & $Exe -NoProfile -NoLogo -ExecutionPolicy Bypass -Command $cmd 2>&1 | Out-String
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    return @{ Code = $code; Out = $out }
}
function Get-Bytes([string]$p) { return [System.IO.File]::ReadAllBytes($p) }
function Test-SameBytes([byte[]]$a, [byte[]]$b) {
    return [System.Convert]::ToBase64String($a) -eq [System.Convert]::ToBase64String($b)
}
function Get-Text([string]$p) { return [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8) }
function Count-Spawn([string]$p) {
    return @((Get-Text $p) -split "`r?`n" | Where-Object { $_ -cmatch '^function spawn \{' }).Count
}
function Set-Text([string]$p, [string]$text) {
    New-Item -ItemType Directory -Path (Split-Path -Parent $p) -Force | Out-Null
    [System.IO.File]::WriteAllText($p, $text, (New-Object System.Text.UTF8Encoding($false)))
}
# A copy of the installer with one line changed, for the failure cases. Returns $null when the
# line it looks for moved, so a setup miss fails loudly instead of testing nothing.
function New-InstallerVariant([string]$Name, [string]$Find, [string]$Replace) {
    $src = [System.IO.File]::ReadAllText($Installer)
    $i = $src.IndexOf($Find)
    if ($i -lt 0 -or $src.IndexOf($Find, $i + 1) -ge 0) { return $null }
    $dir = Join-Path $T $Name
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $p = Join-Path $dir 'install-wrappers.ps1'
    [System.IO.File]::WriteAllText($p, $src.Replace($Find, $Replace), [System.Text.Encoding]::ASCII)
    return $p
}

$OWN = "# my own profile line`r`nSet-Alias ll Get-ChildItem`r`n"
$LATER = '# an operator line after the broken block'

Write-Host "-- controls: a plain install, then a re-install, keep the operator's lines --"
$P = Join-Path $T 'plain\profile.ps1'; Set-Text $P $OWN
$r = Invoke-Install $P
if ($r.Code -eq 0 -and (Count-Spawn $P) -eq 1 -and (Get-Text $P).Contains('# my own profile line')) { Ok 'first install: exit 0, one spawn, own lines kept' } else { No "first install: code $($r.Code)`n$($r.Out)" }
$r = Invoke-Install $P
$ownCount = @((Get-Text $P) -split "`r?`n" | Where-Object { $_ -eq '# my own profile line' }).Count
if ($r.Code -eq 0 -and (Count-Spawn $P) -eq 1 -and $ownCount -eq 1) { Ok 're-install: exit 0, still one spawn, own lines once' } else { No "re-install: code $($r.Code), spawn $(Count-Spawn $P), own $ownCount`n$($r.Out)" }

Write-Host "-- 1. a block that never ends is refused, and the profile is left exactly as it was --"
$cases = @(
    @{ About = 'a claude-spawn-wrappers banner with no END line'
       Text  = $OWN + "# ==== claude-spawn-wrappers (managed by hooks/claude-identity/install-wrappers.ps1) ====`r`nfunction Invoke-ClaudeWithRespawn {`r`n}`r`n$LATER`r`n" },
    @{ About = 'a claude-primary-session banner with no END line'
       Text  = $OWN + "# ==== claude-primary-session (managed by hooks/claude-identity/install-wrappers.ps1) ====`r`n$LATER`r`n" },
    @{ About = 'an inline spawn function with no closing brace'
       Text  = $OWN + "function spawn {`r`n    'never closed'`r`n$LATER`r`n" }
)
$k = 0
foreach ($c in $cases) {
    $k++
    $P = Join-Path $T "unclosed$k\profile.ps1"; Set-Text $P $c.Text
    $before = Get-Bytes $P
    $r1 = Invoke-Install $P
    $r2 = Invoke-Install $P
    if ($r1.Code -ne 0 -and $r2.Code -ne 0 -and (Test-SameBytes $before (Get-Bytes $P))) {
        Ok "$($c.About): refused twice, the profile unchanged byte for byte"
    } else {
        No "$($c.About): codes $($r1.Code)/$($r2.Code), profile $(if (Test-SameBytes $before (Get-Bytes $P)) { 'unchanged' } else { 'CHANGED' })`n$($r1.Out)"
    }
    if ($r1.Out -match 'never ends' -and $r1.Out -match 'line \d+') { Ok "  and it says which block, at which line" } else { No "  no repair message: $($r1.Out)" }
}

Write-Host "-- 2. an error between the strip and the append restores the profile --"
$marker = 'Write-Host "[ok] Stripped old wrapper content (banner blocks + inline functions, if any)"'
$V = New-InstallerVariant 'throw-after-strip' $marker ($marker + "`r`nthrow 'injected failure after the strip'")
if (-not $V) { No 'test setup: the strip message moved; could not inject the failure' } else {
    $P = Join-Path $T 'midfail\profile.ps1'; Set-Text $P $OWN
    $null = Invoke-Install $P
    $before = Get-Bytes $P
    $r = Invoke-Install $P $V
    if ($r.Code -ne 0 -and (Test-SameBytes $before (Get-Bytes $P))) { Ok 'a thrown error after the strip: exit non-zero, profile restored byte for byte' } else { No "mid-run failure: code $($r.Code), profile $(if (Test-SameBytes $before (Get-Bytes $P)) { 'restored' } else { 'LEFT STRIPPED' })`n$($r.Out)" }
    if ($r.Out -match 'injected failure after the strip') { Ok '  and the error itself is shown' } else { No "  the error was not shown: $($r.Out)" }
}

Write-Host "-- 2b. a run stopped between the strip and the append (Ctrl+C) restores the profile --"
# A stopped pipeline is what Ctrl+C raises: it skips `catch` and runs only `finally`. The run is
# hosted in a runspace so the test can stop it the same way, once the strip has been written.
$sig = Join-Path $T 'stopped.signal'
$V = New-InstallerVariant 'stop-after-strip' $marker ($marker + "`r`n[System.IO.File]::WriteAllText('$sig', 'stripped'); Start-Sleep -Seconds 120")
if (-not $V) { No 'test setup: the strip message moved; could not pause after it' } else {
    $P = Join-Path $T 'stopped\profile.ps1'; Set-Text $P $OWN
    $null = Invoke-Install $P
    $before = Get-Bytes $P
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $rs.SessionStateProxy.SetVariable('PROFILE', $P)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript([System.IO.File]::ReadAllText($V))
    $h = $ps.BeginInvoke()
    $waited = 0
    while (-not (Test-Path -LiteralPath $sig) -and $waited -lt 600) { Start-Sleep -Milliseconds 100; $waited++ }
    $strippedSeen = (Test-Path -LiteralPath $sig) -and -not (Test-SameBytes $before (Get-Bytes $P))
    try { $ps.Stop() } catch { }
    $ps.Dispose(); $rs.Close()
    if (-not $strippedSeen) { No "test setup: the run never reached the strip (waited $($waited / 10) s)" }
    elseif (Test-SameBytes $before (Get-Bytes $P)) { Ok 'stopped after the strip: profile restored byte for byte' }
    else { No 'stopped after the strip: the profile was LEFT STRIPPED' }
}

Write-Host "-- 3. a symlinked profile stays a symlink, and the file it points to is the one updated --"
$LT = Join-Path $T 'link\dotfiles\profile.ps1'; Set-Text $LT $OWN
$L = Join-Path $T 'link\profile.ps1'
$linked = $false
try { New-Item -ItemType SymbolicLink -Path $L -Target $LT | Out-Null; $linked = $true } catch { No "test setup: could not create a symlink here (admin or Developer Mode needed): $($_.Exception.Message)" }
if ($linked) {
    $r = Invoke-Install $L
    $item = Get-Item -LiteralPath $L -Force
    if ($r.Code -eq 0 -and $item.LinkType -eq 'SymbolicLink') { Ok 'after install, the profile is still a symlink' } else { No "after install: code $($r.Code), link type '$($item.LinkType)'`n$($r.Out)" }
    if ((Count-Spawn $LT) -eq 1 -and (Get-Text $LT).Contains('# my own profile line')) { Ok '  and its target holds the wrappers and the own lines' } else { No '  the target was not updated' }
    $r = Invoke-Install $L
    if ($r.Code -eq 0 -and (Get-Item -LiteralPath $L -Force).LinkType -eq 'SymbolicLink' -and (Count-Spawn $LT) -eq 1) { Ok '  a re-install keeps the link too' } else { No "  re-install through the link: code $($r.Code)" }
}

Write-Host "-- control: a failed verify still restores, and through a symlink keeps the link --"
$find = "`$SPAWN_FN_OK    = if (`$profileText -match 'function\s+spawn\s*\{') { 1 } else { 0 }"
$V = New-InstallerVariant 'verify-fails' $find '$SPAWN_FN_OK = 0'
if (-not $V) { No 'test setup: the spawn check moved; could not make the verify fail' } else {
    $P = Join-Path $T 'plain\profile.ps1'
    $before = Get-Bytes $P
    $r = Invoke-Install $P $V
    if ($r.Code -eq 1 -and (Test-SameBytes $before (Get-Bytes $P))) { Ok 'a failed verify: exit 1, profile restored byte for byte' } else { No "verify failure: code $($r.Code)`n$($r.Out)" }
    if ($linked) {
        $before = Get-Bytes $LT
        $r = Invoke-Install $L $V
        if ($r.Code -eq 1 -and (Get-Item -LiteralPath $L -Force).LinkType -eq 'SymbolicLink' -and (Test-SameBytes $before (Get-Bytes $LT))) { Ok '  through a symlink: still a link, its target restored' } else { No "  verify failure through a link: code $($r.Code), link type '$((Get-Item -LiteralPath $L -Force).LinkType)'" }
    }
}

Write-Host "-- control: a profile's UTF-8 BOM survives an install --"
$P = Join-Path $T 'bom\profile.ps1'
New-Item -ItemType Directory -Path (Split-Path -Parent $P) -Force | Out-Null
[System.IO.File]::WriteAllText($P, $OWN, (New-Object System.Text.UTF8Encoding($true)))
$r = Invoke-Install $P
$b = Get-Bytes $P
if ($r.Code -eq 0 -and $b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { Ok 'the BOM is still there' } else { No "BOM lost: code $($r.Code)" }
$bomsInside = 0
for ($i = 3; $i -le $b.Length - 3; $i++) { if ($b[$i] -eq 0xEF -and $b[$i + 1] -eq 0xBB -and $b[$i + 2] -eq 0xBF) { $bomsInside++ } }
if ($bomsInside -eq 0) { Ok '  and no second BOM was written mid-file' } else { No "  $bomsInside BOM(s) mid-file" }

Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "-- RESULT: $script:Pass passed, $script:Fail failed  (PowerShell $($PSVersionTable.PSVersion) $($PSVersionTable.PSEdition)) --"
if ($script:Fail -ne 0) { exit 1 }
exit 0
