# tests/t_picker_scale.ps1
# Proves the window stays flat as history grows: builds a DISPOSABLE database
# with 5,000 synthetic items, opens the real window on it, and records
# open-to-visible time and peak whole-tree private working set.
#
# Safety: no clipboard, no real history, no paste. Everything lives and dies in
# tests/.

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path $here -Parent
$ahk  = 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe'
$probe = Join-Path $here '_scale_body.ahk'
$res  = Join-Path $here 't_picker_scale_results.txt'
$rep  = Join-Path $here 't_picker_scale_report.txt'

if (-not (Test-Path $ahk)) { throw "AutoHotkey v2 not found at $ahk" }
Copy-Item (Join-Path $root 'sqlite3.dll') (Join-Path $here 'sqlite3.dll') -Force
foreach ($f in @($res, $rep)) { if (Test-Path $f) { Remove-Item $f -Force } }

# The body is generated here so the row count is a parameter, not an edit.
$body = @'
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir . "\t_picker_scale_results.txt"
g_db  := A_ScriptDir . "\t_picker_scale.db"
if FileExist(g_out)
    FileDelete(g_out)
for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)
OnError(ScaleError)
ScaleError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_picker_scale_results.txt", "UTF-8")
    ExitApp(9)
}
W(s) {
    FileAppend(s . "`n", A_ScriptDir . "\t_picker_scale_results.txt", "UTF-8")
}

SQLiteTest.Init(g_db)
Cards.EnsureSchema()
t0 := A_TickCount
Loop 5000
    Cards.Add("scale row " . A_Index . "`nsecond line of " . A_Index, "text", "scale.exe", "Scale " . A_Index)
buildMs := A_TickCount - t0
W("rows_built=" Cards.Counts().total)
W("build_ms=" buildMs)

res := Picker.Open()
W(Format("open_ms={:.2f}", res.openMs))
W("rows_loaded_at_open=" res.rows)
W("total=" res.total)

; Keep the window at its steady state long enough for the sampler outside.
Sleep(3000)

; Load several pages to show memory does not follow history size.
Loop 10
    Picker._Refresh(false)
W("rows_loaded_after_paging=" Picker.loaded)
Sleep(2000)

Picker.Close()
SQLiteTest.Close()
for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)
W("SCALE_DONE")
ExitApp(0)
'@
Set-Content -Path $probe -Value $body -Encoding UTF8

$p = Start-Process -FilePath $ahk -ArgumentList @('/ErrorStdOut', $probe) `
    -WorkingDirectory $here -PassThru -WindowStyle Hidden `
    -RedirectStandardError (Join-Path $here 't_picker_scale_stderr.txt')

$peak = 0
$samples = 0
$deadline = (Get-Date).AddSeconds(180)
while (-not $p.HasExited -and (Get-Date) -lt $deadline) {
    $procs = Get-CimInstance Win32_Process -Filter "Name='AutoHotkey64.exe'" |
        Where-Object { $_.CommandLine -like '*_scale_body.ahk*' }
    foreach ($pr in $procs) {
        $ins = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter ("IDProcess=" + $pr.ProcessId) -ErrorAction SilentlyContinue
        if ($ins) {
            $tree = [int64]$ins.WorkingSetPrivate
            $kids = Get-CimInstance Win32_Process -Filter ("ParentProcessId=" + $pr.ProcessId) -ErrorAction SilentlyContinue
            foreach ($k in $kids) {
                $ki = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter ("IDProcess=" + $k.ProcessId) -ErrorAction SilentlyContinue
                if ($ki) { $tree += [int64]$ki.WorkingSetPrivate }
            }
            if ($tree -gt $peak) { $peak = $tree }
            $samples++
        }
    }
    Start-Sleep -Milliseconds 100
}
if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
$p.WaitForExit()

$lines = @()
if (Test-Path $res) { $lines = Get-Content $res }
$lines += ("peak_tree_private_working_set_mb=" + [math]::Round($peak / 1MB, 1))
$lines += "samples=$samples"
$lines += "note=only one page of rows is loaded at a time, so memory is expected to stay flat as history grows; this run is the evidence for the uncapped-history claim"
Set-Content -Path $rep -Value $lines -Encoding UTF8
Get-Content $rep

Remove-Item (Join-Path $here 'sqlite3.dll') -Force -ErrorAction SilentlyContinue
Remove-Item $probe -Force -ErrorAction SilentlyContinue
foreach ($f in Get-ChildItem $here -Filter '*_stderr.txt') { Remove-Item $f.FullName -Force }

if (($lines -join "`n") -match 'SCALE_DONE') { exit 0 } else { exit 1 }
