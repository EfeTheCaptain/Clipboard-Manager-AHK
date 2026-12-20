# tools/run_freeze_probe.ps1
# Runs t_freeze_probe.ahk from tests\ and prints a one-line verdict.
# Same structure as run_one_test.ps1: results file deleted first, sqlite3.dll
# copied next to the script if missing, hidden process, stderr in a private temp
# folder, 120s budget, kill ONLY the spawned process object, then results tail
# + stderr on failure.

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$here = Join-Path $root 'tests'
$ahk  = 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe'

if (-not (Test-Path $ahk)) {
    throw "AutoHotkey v2 not found at $ahk"
}

$t = 't_freeze_probe.ahk'
$script = Join-Path $here $t
if (-not (Test-Path $script)) {
    throw "test not found: $script"
}
$name = [IO.Path]::GetFileNameWithoutExtension($t)
$res  = Join-Path $here "${name}_results.txt"
if (Test-Path $res) { Remove-Item $res -Force }

$tmp = New-Item -ItemType Directory -Path (Join-Path $env:TEMP ('freeze_probe_' + [guid]::NewGuid().ToString('N')))
$err = Join-Path $tmp 'stderr.txt'

# Tests that use the database need sqlite3.dll next to them; the suite normally
# provides it. Copy it in if missing, but never delete it here.
$dll = Join-Path $root 'sqlite3.dll'
if ((Test-Path $dll) -and -not (Test-Path (Join-Path $here 'sqlite3.dll'))) {
    Copy-Item $dll (Join-Path $here 'sqlite3.dll') -Force
}

$p = Start-Process -FilePath $ahk -ArgumentList @('/ErrorStdOut', $script) `
    -WorkingDirectory $here -PassThru -WindowStyle Hidden `
    -RedirectStandardError $err

if (-not $p.WaitForExit(120000)) {
    Stop-Process -Id $p.Id -Force
    $tail = ''
    if (Test-Path $res) {
        $tail = (Get-Content $res -Tail 5) -join ' | '
    }
    $e = ''
    if (Test-Path $err) { $e = (Get-Content $err -Raw -ErrorAction SilentlyContinue) }
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host ("t_freeze_probe :: TIMEOUT :: " + $tail) + $(if ($e) { " STDERR: $($e.Trim())" } else { '' })
    exit 1
}

$verdict = 'NO_RESULT'
if (Test-Path $res) {
    $lines = Get-Content $res
    $verdict = ($lines | Where-Object { $_ -match '_COUNT=|ALL_ASSERTIONS_PASS|ONERROR' }) -join ' | '
    if (-not $verdict) { $verdict = 'NO_VERDICT_LINE' }
}
if (Test-Path $err) {
    $e = Get-Content $err -Raw -ErrorAction SilentlyContinue
    if ($e) { $verdict += " STDERR: $($e.Trim())" }
}
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue

if ($verdict -match 'ALL_ASSERTIONS_PASS' -and $verdict -notmatch 'FAIL_COUNT=[1-9]') {
    Write-Host "t_freeze_probe :: PASS :: $verdict"
    exit 0
}
Write-Host "t_freeze_probe :: FAIL :: $verdict"
exit 1
