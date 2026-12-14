# Fresh-process proof for the real store wiring. PowerShell 5.1, ASCII only.
$root = Split-Path $PSScriptRoot -Parent
$ahk = 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe'
$testsDir = Join-Path $root 'tests'
$dll = Join-Path $testsDir 'sqlite3.dll'
$rootDll = Join-Path $root 'sqlite3.dll'
$copiedDll = $false
if ((-not (Test-Path -LiteralPath $dll)) -and (Test-Path -LiteralPath $rootDll)) {
    Copy-Item -LiteralPath $rootDll -Destination $dll
    $copiedDll = $true
}

$scratch = Join-Path $testsDir '_fresh_store'
if (Test-Path -LiteralPath $scratch) {
    Remove-Item -LiteralPath $scratch -Recurse -Force
}
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$tamperDir = Join-Path $scratch 'tamper'
New-Item -ItemType Directory -Path $tamperDir -Force | Out-Null

$pin = 'synthetic fresh pin 8642'
$wrong = 'wrong fresh pin 0000'
$marker = 'FRESHMARKER beta 2468'
$history = Join-Path $scratch 'history.cvlt'
$fixture = Join-Path $scratch 'fixture.txt'
$log = Join-Path $scratch 'driver.log'
$allOk = $true

function Run-Phase($name, $phase, $store, $phasePin, $expect, $extra) {
    $env:CBFRESH_PIN = $phasePin
    $argList = @('/ErrorStdOut', 'fresh_driver.ahk', "--phase=$phase", "--store=$store", "--fixture=$fixture", "--log=$log")
    if ($null -ne $extra) {
        $argList += $extra
    }
    $code = 'START_FAIL'
    try {
        $p = Start-Process -FilePath $ahk -ArgumentList $argList -WorkingDirectory $testsDir -PassThru -WindowStyle Hidden
        if ($p.WaitForExit(240000)) {
            $code = $p.ExitCode
        } else {
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
            $p.WaitForExit()
            $code = 'TIMEOUT'
        }
    } catch {
        Write-Output ("PHASE_ERROR {0} {1}" -f $name, $_.Exception.Message)
    }
    Write-Output ("PHASE {0} exit={1} expect={2}" -f $name, $code, $expect)
    if ($code.ToString() -ne $expect.ToString()) {
        Write-Output ("PHASE_FAIL {0}" -f $name)
        $script:allOk = $false
    }
}

Run-Phase 'create' 'create' $history $pin 0 $null
Run-Phase 'read' 'read' $history $pin 0 $null
Run-Phase 'wrongpin' 'wrongpin' $history $wrong 3 $null

$tampered = Join-Path $tamperDir 'tampered.cvlt'
try {
    Copy-Item -LiteralPath $history -Destination $tampered
    Copy-Item -LiteralPath ($history + '.files') -Destination ($tampered + '.files') -Recurse
    $fs = [IO.File]::Open($tampered, 'Open', 'ReadWrite')
    try {
        $fs.Seek([long]($fs.Length * 0.6), 'Begin') | Out-Null
        $b = $fs.ReadByte()
        if ($b -lt 0) {
            throw 'tamper read reached end of file'
        }
        $fs.Seek(-1, 'Current') | Out-Null
        $fs.WriteByte($b -bxor 0xFF)
    } finally {
        $fs.Close()
    }
} catch {
    Write-Output ("TAMPER_FAIL {0}" -f $_.Exception.Message)
    $allOk = $false
}
Run-Phase 'tampered-read' 'read' $tampered $pin 4 $null
Run-Phase 'delete' 'delete' $history $pin 0 $null
$expectDeletedArg = @('--expectdeleted=1')
Run-Phase 'read-after-delete' 'read' $history $pin 0 $expectDeletedArg

$control = Join-Path $scratch 'control.txt'
$controlDetected = $false
try {
    [IO.File]::WriteAllText($control, $marker, [Text.Encoding]::ASCII)
    $controlBytes = [IO.File]::ReadAllBytes($control)
    $controlText = [Text.Encoding]::GetEncoding(28591).GetString($controlBytes)
    $controlDetected = $controlText.Contains($marker)
} catch {
    $controlDetected = $false
}
Write-Output ("CONTROL_DETECTED={0}" -f $controlDetected)
if (-not $controlDetected) {
    $allOk = $false
}
Remove-Item -LiteralPath $control -Force -ErrorAction SilentlyContinue

$markerFound = $false
$badNames = $false
Write-Output 'MARKER_SCAN_SCOPE=all_artifact_files_recursive'
try {
    $files = @(Get-ChildItem -LiteralPath $scratch -Recurse -File -Force)
    Write-Output ("MARKER_SCAN_FILES={0}" -f $files.Count)
    Write-Output 'CONTENT_NOTE driver.log and fixture.txt are scanned for exact marker/pin/2468 only; test-name words are not separate patterns'
    foreach ($file in $files) {
        $relative = $file.FullName.Substring($scratch.Length).TrimStart('\')
        Write-Output ("ARTIFACT {0}" -f $relative)
        if ($file.Name -match '(?i)(-wal|-shm|\.tmp)') {
            Write-Output ("BADNAME {0}" -f $relative)
            $badNames = $true
        }
        $bytes = [IO.File]::ReadAllBytes($file.FullName)
        $text = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
        if ($text.Contains($marker) -or $text.Contains($pin) -or $text.Contains('2468')) {
            Write-Output ("MARKER_FOUND {0}" -f $relative)
            $markerFound = $true
        }
    }
} catch {
    Write-Output ("ARTIFACT_SCAN_FAIL {0}" -f $_.Exception.Message)
    $allOk = $false
}
if ($markerFound -or $badNames) {
    $allOk = $false
}

if (Test-Path -LiteralPath $log) {
    Get-Content -LiteralPath $log | Where-Object {
        $_ -match 'MEASURE|WRONGPIN|OPEN_FAIL|PHASE_DONE|FAIL|ONERROR|GUARD'
    } | ForEach-Object { Write-Output $_ }
}

$exitOk = $allOk -and $controlDetected -and (-not $markerFound) -and (-not $badNames)
if ($exitOk) {
    try {
        Remove-Item -LiteralPath $scratch -Recurse -Force
        Write-Output 'ARTIFACTS_REMOVED=1'
    } catch {
        Write-Output ("ARTIFACTS_LEFT={0}" -f $scratch)
        $exitOk = $false
    }
} else {
    Write-Output ("ARTIFACTS_LEFT={0}" -f $scratch)
}
if ($copiedDll) {
    try {
        Remove-Item -LiteralPath $dll -Force
    } catch {
        Write-Output 'DLL_CLEANUP_FAIL=tests\sqlite3.dll'
        $exitOk = $false
    }
}
Remove-Item Env:\CBFRESH_PIN -ErrorAction SilentlyContinue
if ($exitOk) {
    exit 0
}
exit 1
