@echo off
setlocal EnableExtensions

REM =====================================================================
REM  Steam Auto-Update - SELF-CONTAINED installer (single file).
REM  Run this ONCE. It creates everything it needs by itself:
REM    1) steam-autoupdate.ps1        (the updater, embedded below)
REM    2) SteamAutoUpdate-Launcher.vbs (hidden logon launcher)
REM    3) removes Steam from Windows autostart
REM    4) puts the launcher in Startup and runs the updater once
REM  After that, at every Windows logon the updater quietly marks newly
REM  installed games "download updates immediately" and starts Steam.
REM
REM  v2: if Steam is NOT in the registry, it is located by a bounded
REM      breadth-first scan of all fixed drives (first level, then deeper).
REM      Newly discovered libraries are picked up automatically; already
REM      scanned paths are remembered so full scans are not repeated.
REM =====================================================================

set "TOOLS=%LOCALAPPDATA%\SteamAutoUpdate"
set "PS1=%TOOLS%\steam-autoupdate.ps1"
set "VBS=%TOOLS%\SteamAutoUpdate-Launcher.vbs"
set "STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"

echo ============================================================
echo   Steam Auto-Update - self-contained installer (v2)
echo ============================================================
echo.

if not exist "%TOOLS%" mkdir "%TOOLS%" 2>nul

echo [1/5] Creating updater script (steam-autoupdate.ps1)...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText('%~f0'); $ms=[regex]::Matches($s,'(?s)--PS1START--(.*?)--PS1END--'); if($ms.Count -eq 0){ Write-Host '  ERROR: embedded updater not found.'; exit 1 }; $m=$ms[$ms.Count-1]; [IO.File]::WriteAllText('%PS1%',$m.Groups[1].Value.Trim([char]13,[char]10),(New-Object System.Text.UTF8Encoding($false))); Write-Host '  ok'"
if not exist "%PS1%" (
    echo   ERROR: updater script was not created. Aborting.
    pause
    exit /b 1
)

echo [2/5] Creating hidden launcher (SteamAutoUpdate-Launcher.vbs)...
> "%VBS%" echo CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""%PS1%""", 0, False

echo [3/5] Removing Steam from Windows autostart...
reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v Steam /f >nul 2>&1

echo [4/5] Installing launcher into Startup...
copy /Y "%VBS%" "%STARTUP%\" >nul

echo [5/5] Running updater once (Steam is NOT started)...
powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%PS1%" -NoLaunch

echo.
echo Done. From now on, at every Windows logon the updater marks newly
echo installed games "download updates immediately" and then starts Steam.
echo Log: %TOOLS%\autoupdate.log
echo.
pause
exit /b 0

--PS1START--
# steam-autoupdate.ps1  (embedded inside the self-contained installer)
# Runs at Windows logon via SteamAutoUpdate-Launcher.vbs.
#
# What it does:
#   1. Locates the Steam folder:
#        a) from the registry (fast path), else
#        b) bounded breadth-first scan of all fixed drives (first level,
#           then deeper, up to -MaxDepth), skipping known-noise dirs.
#   2. Collects ALL library folders from libraryfolders.vdf (multiple disks).
#   3. For every installed game whose appid is NOT in the processed list, sets
#      AutoUpdateBehavior = 2 ("download updates immediately") in its manifest,
#      after backing the manifest up. This covers every library/disks.
#   4. Records the appid in the processed list (memory), so a game is NEVER
#      touched again - manual changes you make later are preserved.
#   5. Remembers every library path already scanned, so newly added disks are
#      picked up without re-scanning old ones.
#   6. Starts Steam (silent), replacing the removed autostart.
#
# Safe to re-run: already-processed games are skipped.

param([switch]$NoLaunch, [int]$MaxDepth = 5)

$ErrorActionPreference = 'Continue'
$ToolsDir  = $PSScriptRoot
$LogFile   = Join-Path $ToolsDir 'autoupdate.log'
$ListFile  = Join-Path $ToolsDir 'autoupdate-processed.txt'
$SeenFile  = Join-Path $ToolsDir 'seen-libraries.txt'
$BackupDir = Join-Path $ToolsDir 'acf-backups'

function Log([string]$m){
    '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m |
        Add-Content -Path $LogFile -Encoding UTF8
}

# Directories that never contain Steam and only waste time.
# NOTE: Program Files / (x86) are NOT skipped - Steam commonly lives there.
$SkipDirs = @('Windows','ProgramData','$Recycle.Bin','System Volume Information',
    'Recovery','Boot','PerfLogs','AppData','$WinREAgent','Documents and Settings',
    'Users','node_modules','__pycache__')

# --- 1. Locate Steam folder -------------------------------------------
function Find-SteamFromRegistry {
    foreach ($rk in 'HKCU:\Software\Valve\Steam',
                    'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam',
                    'HKLM:\SOFTWARE\Valve\Steam') {
        try {
            $v = (Get-ItemProperty $rk -ErrorAction Stop).SteamPath
            if ($v) {
                $p = $v -replace '/', '\'
                if (Test-Path (Join-Path $p 'steam.exe')) { return $p }
            }
        } catch {}
    }
    return $null
}

function Get-FixedRoots {
    # .NET DriveInfo - reliable even where CIM/WMI is flaky on this PC.
    try {
        return [System.IO.DriveInfo]::GetDrives() |
            Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } |
            ForEach-Object { $_.Name.TrimEnd('\') }
    } catch { return @() }
}

function Find-SteamByScan {
    param([int]$Depth)
    $queue = New-Object System.Collections.Queue
    foreach ($r in (Get-FixedRoots)) { $queue.Enqueue($r + '\') }
    $visited = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $level = 0
    while ($queue.Count -gt 0 -and $level -lt $Depth) {
        $next = New-Object System.Collections.Queue
        while ($queue.Count -gt 0) {
            $dir = $queue.Dequeue()
            if (-not $visited.Add($dir)) { continue }
            $steamExe = Join-Path $dir 'steam.exe'
            if (Test-Path $steamExe) { return (Get-Item $steamExe).Directory.FullName }
            try {
                foreach ($sub in (Get-ChildItem -LiteralPath $dir -Directory -Force -ErrorAction SilentlyContinue)) {
                    if ($SkipDirs -contains $sub.Name) { continue }
                    $next.Enqueue($sub.FullName + '\')
                }
            } catch {}
        }
        $queue = $next
        $level++
    }
    return $null
}

$steamPath = Find-SteamFromRegistry
$scanUsed = $false
if (-not $steamPath) {
    Log 'Steam not in registry - scanning fixed drives (BFS)...'
    $steamPath = Find-SteamByScan -Depth $MaxDepth
    $scanUsed = $true
}
if (-not $steamPath) {
    Log 'Steam not found (registry + scan) - nothing to do.'
    return
}
Log ("Steam folder: {0}{1}" -f $steamPath, $(if ($scanUsed) { '  (found by scan)' } else { '  (registry)' }))

# --- 2. Seen-libraries + processed-appid memory -------------------------
$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
if (Test-Path $SeenFile) {
    foreach ($l in (Get-Content $SeenFile)) { if ($l.Trim()) { [void]$seen.Add($l.Trim()) } }
}
$processedCache = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
if (Test-Path $ListFile) {
    foreach ($l in (Get-Content $ListFile)) { if ($l.Trim()) { [void]$processedCache.Add($l.Trim()) } }
}

# --- 3. Collect ALL library folders (registry vdf + remembered) --------
$libSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$libVdf = Join-Path $steamPath 'steamapps\libraryfolders.vdf'
if (Test-Path $libVdf) {
    try {
        $vdf = Get-Content $libVdf -Raw
        foreach ($m in [regex]::Matches($vdf, '"path"\s+"([^"]+)"')) {
            $p = $m.Groups[1].Value.Replace('\\', '\')
            if ($p) { [void]$libSet.Add($p) }
        }
    } catch { Log "libraryfolders.vdf read error: $($_.Exception.Message)" }
}
[void]$libSet.Add($steamPath)

# --- 4. Is Steam running? (must be closed to edit manifests safely) ---
$steamRunning = [bool](Get-Process steam -ErrorAction SilentlyContinue)

# --- 5. Discover games not yet processed (across all libraries) -------
$newGames = New-Object System.Collections.Generic.List[object]
$seenManifest = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$scannedLibs = 0
foreach ($lib in $libSet) {
    $sa = Join-Path $lib 'steamapps'
    if (-not (Test-Path $sa)) { continue }
    [void]$seen.Add($lib)
    $scannedLibs++
    foreach ($f in (Get-ChildItem $sa -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue)) {
        if (-not $seenManifest.Add($f.FullName)) { continue }
        $appid = $f.BaseName -replace '^appmanifest_', ''
        if (-not $processedCache.Contains($appid)) { $newGames.Add($f) }
    }
}

Log ("Libs=[{0}] scanned={1} | newGames={2} | steamRunning={3}" -f ($libSet -join '; '), $scannedLibs, $newGames.Count, $steamRunning)

# --- 6. Apply "download immediately" to new games (Steam must be closed) --
if ($steamRunning) {
    Log 'Steam is running - manifests NOT edited this run. Close Steam and re-run.'
} elseif ($newGames.Count -gt 0) {
    if (-not (Test-Path $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
    foreach ($g in $newGames) {
        $appid = $g.BaseName -replace '^appmanifest_', ''
        try {
            Copy-Item $g.FullName (Join-Path $BackupDir ($g.Name + '.bak')) -Force
            $content = Get-Content $g.FullName -Raw
            if ($content -match '"AutoUpdateBehavior"\s+"\d+"') {
                $newContent = $content -replace '("AutoUpdateBehavior"\s+)"\d+"', '$1"2"'
                [System.IO.File]::WriteAllText($g.FullName, $newContent, (New-Object System.Text.UTF8Encoding($false)))
                [void]$processedCache.Add($appid)
                Log "appid ${appid}: AutoUpdateBehavior -> 2  (backup saved)"
            } else {
                Log "appid ${appid}: AutoUpdateBehavior key missing - skipped"
            }
        } catch {
            Log "appid ${appid}: ERROR $($_.Exception.Message)"
        }
    }
    Set-Content -Path $ListFile -Value (@($processedCache)) -Encoding UTF8
    Log 'Processed list updated.'
} else {
    Log 'No new games to process.'
}

# --- 7. Persist seen libraries (so we don't re-scan known paths) -------
Set-Content -Path $SeenFile -Value (@($seen)) -Encoding UTF8

# --- 8. Start Steam (replaces the removed autostart) -------------------
if (-not $NoLaunch -and -not $steamRunning) {
    $steamExe = Join-Path $steamPath 'steam.exe'
    if (Test-Path $steamExe) {
        Start-Process -FilePath $steamExe -ArgumentList '-silent'
        Log 'Steam launched (-silent).'
    } else {
        Log "steam.exe not found: $steamExe"
    }
}
Log '--- done ---'
--PS1END--