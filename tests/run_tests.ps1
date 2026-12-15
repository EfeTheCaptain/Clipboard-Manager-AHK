# tests/run_tests.ps1
# Runs every synthetic test in this folder and prints one verdict per test.
#
# Requirements: AutoHotkey v2 at the default install path, and sqlite3.dll in
# the repository root. The dll is copied next to the tests because
# modules/database.ahk loads it from the script's own folder.
#
# Safety: these tests touch no clipboard, no window and no real history. The
# database tests create and delete their own disposable db inside tests/.

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path $here -Parent
$ahk  = 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe'

if (-not (Test-Path $ahk)) {
    throw "AutoHotkey v2 not found at $ahk"
}
if (-not (Test-Path (Join-Path $root 'sqlite3.dll'))) {
    throw "sqlite3.dll not found in $root"
}

Copy-Item (Join-Path $root 'sqlite3.dll') (Join-Path $here 'sqlite3.dll') -Force

$failed = 0
foreach ($t in @('t_kinds.ahk', 't_cards.ahk', 't_format.ahk', 't_vault.ahk', 't_settings.ahk', 't_store.ahk', 't_picture.ahk', 't_deliver.ahk', 't_recall.ahk', 't_product.ahk', 't_store_product.ahk', 't_search_vague.ahk', 't_picker_vague.ahk', 't_search_similar.ahk', 't_picker_similar.ahk')) {
    $script = Join-Path $here $t
    $name   = [IO.Path]::GetFileNameWithoutExtension($t)
    $res    = Join-Path $here "${name}_results.txt"
    $err    = Join-Path $here "${name}_stderr.txt"
    if (Test-Path $res) { Remove-Item $res -Force }

    $p = Start-Process -FilePath $ahk -ArgumentList @('/ErrorStdOut', $script) `
        -WorkingDirectory $here -PassThru -WindowStyle Hidden `
        -RedirectStandardError $err
    if (-not $p.WaitForExit(120000)) {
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

Write-Host ""
if ($failed -eq 0) {
    Write-Host "SUITE_VERDICT=ALL_PASS"
    exit 0
}
Write-Host "SUITE_VERDICT=FAILURES=$failed"
exit 1



