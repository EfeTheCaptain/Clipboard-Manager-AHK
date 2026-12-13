# tests/run_window_tests.ps1
# Runs the tests that really create the window. They need an interactive
# desktop, so they are kept out of run_tests.ps1, which stays headless.
#
# Safety: these tests never read or write the clipboard, never open history.db
# and never paste. Each one builds a disposable database inside tests/ and
# deletes it. The only window they create is their own.
#
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/run_window_tests.ps1

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path $here -Parent
$ahk  = 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe'

if (-not (Test-Path $ahk)) {
    throw "AutoHotkey v2 not found at $ahk"
}
Copy-Item (Join-Path $root 'sqlite3.dll') (Join-Path $here 'sqlite3.dll') -Force

$failed = 0
foreach ($t in @('t_picker.ahk', 't_flow.ahk', 't_store_picker.ahk')) {
    $script = Join-Path $here $t
    $name   = [IO.Path]::GetFileNameWithoutExtension($t)
    $res    = Join-Path $here "${name}_results.txt"
    $err    = Join-Path $here "${name}_stderr.txt"
    if (Test-Path $res) { Remove-Item $res -Force }

    $p = Start-Process -FilePath $ahk -ArgumentList @('/ErrorStdOut', $script) `
        -WorkingDirectory $here -PassThru -WindowStyle Hidden `
        -RedirectStandardError $err
    if (-not $p.WaitForExit(180000)) {
        Stop-Process -Id $p.Id -Force
        Write-Host "$name :: TIMEOUT"
        $failed++
        continue
    }

    $verdict = 'NO_RESULT'
    if (Test-Path $res) {
        $lines = Get-Content $res
        $verdict = ($lines | Where-Object { $_ -match '_COUNT=|ALL_ASSERTIONS_PASS|ONERROR' }) -join ' | '
        if (-not $verdict) { $verdict = 'NO_VERDICT_LINE' }
    }
    if (Test-Path $err) {
        $e = Get-Content $err -Raw
        if ($e) { $verdict += " STDERR: $($e.Trim())" }
    }

    if ($verdict -match 'ALL_ASSERTIONS_PASS' -and $verdict -notmatch 'FAIL_COUNT=[1-9]') {
        Write-Host "$name :: PASS :: $verdict"
    } else {
        Write-Host "$name :: FAIL :: $verdict"
        $failed++
    }
}

Remove-Item (Join-Path $here 'sqlite3.dll') -Force -ErrorAction SilentlyContinue
foreach ($f in Get-ChildItem $here -Filter '*_stderr.txt') { Remove-Item $f.FullName -Force }
foreach ($f in Get-ChildItem $here -Filter '*_timing.txt') { Remove-Item $f.FullName -Force }

Write-Host ""
if ($failed -eq 0) {
    Write-Host "WINDOW_SUITE_VERDICT=ALL_PASS"
    exit 0
}
Write-Host "WINDOW_SUITE_VERDICT=FAILURES=$failed"
exit 1
