# run_store_product.ps1 - measure AHK test process footprint (no listener/window/clipboard)
$root = Split-Path $PSScriptRoot -Parent
$ahk = 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe'
$testsDir = Join-Path $root 'tests'
$dll = Join-Path $testsDir 'sqlite3.dll'
$rootDll = Join-Path $root 'sqlite3.dll'
if ((-not (Test-Path $dll)) -and (Test-Path $rootDll)) {
    Copy-Item $rootDll $dll
}
$results = Join-Path $testsDir 't_store_product_results.txt'
if (Test-Path $results) {
    Remove-Item $results -Force
}

function Convert-ToBytes($val) {
    if ($null -eq $val) { return 0.0 }
    $txt = "$val"
    $m = [regex]::Match($txt, '([\d,\.]+)\s*([A-Za-z]+)?')
    if (-not $m.Success) { return 0.0 }
    $digits = $m.Groups[1].Value -replace '[^0-9]', ''
    if ([string]::IsNullOrWhiteSpace($digits)) { return 0.0 }
    $v = [double]$digits
    $unit = ''
    if ($m.Groups[2].Success) { $unit = $m.Groups[2].Value.ToUpperInvariant() }
    if ($unit -match 'GB') { return $v * 1GB }
    if ($unit -match 'MB') { return $v * 1MB }
    if ($unit -match 'KB') { return $v * 1KB }
    return $v
}

$start = Get-Date
$p = Start-Process $ahk -ArgumentList '/ErrorStdOut', 't_store_product.ahk' -WorkingDirectory $testsDir -PassThru -WindowStyle Hidden

$maxPrivate = 0.0
$maxWs = 0.0
$samples = 0
$capSeconds = 120
while (-not $p.HasExited) {
    if ((Get-Date).Subtract($start).TotalSeconds -ge $capSeconds) {
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch {}
        break
    }
    try {
        $proc = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process | Where-Object { $_.IDProcess -eq $p.Id }
        if ($proc) {
            $samples++
            $pv = Convert-ToBytes $proc.WorkingSetPrivate
            $ws = Convert-ToBytes $proc.WorkingSet
            if ($pv -gt $maxPrivate) { $maxPrivate = $pv }
            if ($ws -gt $maxWs) { $maxWs = $ws }
        }
    } catch {}
    Start-Sleep -Milliseconds 20
}

$p.WaitForExit()

$elapsedMs = [math]::Round(((Get-Date) - $start).TotalMilliseconds)
Write-Output ("MEASURE elapsed_ms={0}" -f $elapsedMs)
if ($samples -eq 0) {
    Write-Output "MEASURE_NOTE=test_exited_before_first_sample_no_peak_claimed"
} else {
    Write-Output ("COMPONENTS=AutoHotkey64_test_process_only_no_listener_no_window_no_clipboard ; SAMPLES={0} ; PEAK_PRIVATE_WS_MB={1} ; PEAK_WS_MB={2} ; EXIT={3}" -f $samples, ([math]::Round($maxPrivate / 1MB, 2)).ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture), ([math]::Round($maxWs / 1MB, 2)).ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture), $p.ExitCode)
}

$content = ''
if (Test-Path $results) {
    $lines = Get-Content $results
    foreach ($line in $lines) { Write-Output $line }
    $content = $lines -join "`n"
}

if (($content -match 'FAIL_COUNT=0') -and ($content -match 'ALL_ASSERTIONS_PASS')) {
    exit 0
} else {
    exit 1
}
