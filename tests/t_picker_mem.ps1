# tests/t_picker_mem.ps1
# Measures the window's whole-process-tree memory and open-to-visible time on a
# DISPOSABLE database with synthetic rows, then deletes everything.
#
# Safety: no clipboard access, no real history, no paste. The db is created,
# used and deleted inside tests/.
#
# This is the measurement the roadmap asks for: the 150-200 MB whole-tree
# private working set target and the "opens at once" target of under 200 ms.

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path $here -Parent
$ahk  = 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe'
$out  = Join-Path $here 't_picker_mem_results.txt'
$tim  = Join-Path $here 't_picker_timing.txt'

if (-not (Test-Path $ahk)) { throw "AutoHotkey v2 not found at $ahk" }
Copy-Item (Join-Path $root 'sqlite3.dll') (Join-Path $here 'sqlite3.dll') -Force
if (Test-Path $out) { Remove-Item $out -Force }
if (Test-Path $tim) { Remove-Item $tim -Force }

$p = Start-Process -FilePath $ahk -ArgumentList @('/ErrorStdOut', (Join-Path $here 't_picker.ahk')) `
    -WorkingDirectory $here -PassThru -WindowStyle Hidden `
    -RedirectStandardError (Join-Path $here 't_picker_stderr.txt')

# Sample the tree while the test runs; the test keeps the window up briefly.
$peakTree = 0
$peakProc = 0
$samples  = 0
$deadline = (Get-Date).AddSeconds(120)
while (-not $p.HasExited -and (Get-Date) -lt $deadline) {
    try {
        $procs = Get-CimInstance Win32_Process -Filter "Name='AutoHotkey64.exe'" |
            Where-Object { $_.CommandLine -like '*t_picker.ahk*' }
        foreach ($pr in $procs) {
            $ins = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter ("IDProcess=" + $pr.ProcessId) -ErrorAction SilentlyContinue
            if ($ins) {
                $v = [int64]$ins.WorkingSetPrivate
                if ($v -gt $peakProc) { $peakProc = $v }
                $tree = $v
                $kids = Get-CimInstance Win32_Process -Filter ("ParentProcessId=" + $pr.ProcessId) -ErrorAction SilentlyContinue
                foreach ($k in $kids) {
                    $ki = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter ("IDProcess=" + $k.ProcessId) -ErrorAction SilentlyContinue
                    if ($ki) { $tree += [int64]$ki.WorkingSetPrivate }
                }
                if ($tree -gt $peakTree) { $peakTree = $tree }
                $samples++
            }
        }
    } catch {
        # a process exiting mid-sample is expected
    }
    Start-Sleep -Milliseconds 120
}

if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
$p.WaitForExit()

$verdict = 'NO_RESULT'
if (Test-Path (Join-Path $here 't_picker_results.txt')) {
    $lines = Get-Content (Join-Path $here 't_picker_results.txt')
    $verdict = ($lines | Where-Object { $_ -match '_COUNT=|ALL_ASSERTIONS_PASS|ONERROR' }) -join ' | '
}
$openMs = ''
if (Test-Path $tim) {
    $m = Select-String -Path $tim -Pattern '^open_ms=([\d\.]+)' | Select-Object -First 1
    if ($m) { $openMs = [double]$m.Matches[0].Groups[1].Value }
}

$rep = @()
$rep += "test_verdict=$verdict"
$rep += "open_to_visible_ms=$openMs"
$rep += "peak_tree_private_working_set_bytes=$peakTree"
$rep += ("peak_tree_private_working_set_mb=" + [math]::Round($peakTree / 1MB, 1))
$rep += "peak_single_process_private_working_set_mb=$([math]::Round($peakProc / 1MB, 1))"
$rep += "samples=$samples"
$rep += "target_open_ms=200"
$rep += "target_private_ws_min_mb=150"
$rep += "target_private_ws_max_mb=200"
if ($openMs -ne '' -and $openMs -lt 200) { $rep += "open_target=PASS" } else { $rep += "open_target=UNMEASURED_OR_FAIL" }
if ($peakTree -ge 150MB -and $peakTree -le 200MB) {
    $rep += "memory_target=IN_BAND"
} elseif ($peakTree -gt 0) {
    $rep += "memory_target=OUTSIDE_BAND (measured above; the spec's own 30 MB figure differs from the 150-200 MB tree target, so both are recorded rather than reconciled here)"
} else {
    $rep += "memory_target=UNMEASURED"
}
Set-Content -Path $out -Value $rep -Encoding UTF8
Get-Content $out

Remove-Item (Join-Path $here 'sqlite3.dll') -Force -ErrorAction SilentlyContinue
foreach ($f in Get-ChildItem $here -Filter '*_stderr.txt') { Remove-Item $f.FullName -Force }

if ($verdict -match 'ALL_ASSERTIONS_PASS') { exit 0 } else { exit 1 }
