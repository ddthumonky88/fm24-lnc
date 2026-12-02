param(
    [string]$SourceDir = (Join-Path (Split-Path -Parent $PSScriptRoot) 'fm24-lnc-be\data'),
    [string]$TargetDir = $(if ($env:FM24_GAME_LNC_DIR) { $env:FM24_GAME_LNC_DIR } else { 'D:\Games\Epic Games\FootballManager24\data\database\db\2430\lnc\all' }),
    [switch]$Once,
    [switch]$Watch,
    [switch]$InstallStartup,
    [switch]$UninstallStartup,
    [switch]$StopWatcher,
    [switch]$Status,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'

$ScriptPath = $MyInvocation.MyCommand.Path
$LogPath = Join-Path $PSScriptRoot 'sync-fm24-lnc.log'
$StartupDir = [Environment]::GetFolderPath('Startup')
$StartupVbs = Join-Path $StartupDir 'FM24-LNC-AutoSync.vbs'
$MutexName = 'Local\FM24_LNC_AutoSync_Watcher'

function Write-SyncLog {
    param(
        [string]$Message,
        [string]$Level = 'INFO'
    )
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = "[$ts] [$Level] $Message"
    try {
        Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
        if ((Test-Path -LiteralPath $LogPath) -and ((Get-Item -LiteralPath $LogPath).Length -gt 262144)) {
            $tail = Get-Content -LiteralPath $LogPath -Tail 500
            Set-Content -LiteralPath $LogPath -Value $tail -Encoding UTF8
        }
    } catch {
        # Ignore transient log contention
    }
    if (-not $Quiet) {
        Write-Host $line
    }
}

function Get-FileSha256WithRetry {
    param(
        [string]$Path,
        [int]$Retries = 5,
        [int]$DelayMs = 200
    )
    for ($i = 0; $i -lt $Retries; $i++) {
        try {
            return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
        } catch {
            if ($i -eq ($Retries - 1)) { throw }
            Start-Sleep -Milliseconds $DelayMs
        }
    }
}

function Copy-FileWithRetry {
    param(
        [string]$Source,
        [string]$Destination,
        [int]$Retries = 5,
        [int]$DelayMs = 200
    )
    for ($i = 0; $i -lt $Retries; $i++) {
        try {
            Copy-Item -LiteralPath $Source -Destination $Destination -Force
            return
        } catch {
            if ($i -eq ($Retries - 1)) { throw }
            Start-Sleep -Milliseconds $DelayMs
        }
    }
}

function Sync-LncFiles {
    if (-not (Test-Path -LiteralPath $SourceDir -PathType Container)) {
        Write-SyncLog "Source directory not found: $SourceDir" 'WARN'
        return 0
    }
    if (-not (Test-Path -LiteralPath $TargetDir -PathType Container)) {
        Write-SyncLog "Target FM24 directory not found: $TargetDir" 'WARN'
        return 0
    }

    $files = Get-ChildItem -LiteralPath $SourceDir -Filter 'fm24_*.lnc' -File
    $updated = 0

    foreach ($file in $files) {
        $dstPath = Join-Path $TargetDir $file.Name
        $needCopy = $false

        if (-not (Test-Path -LiteralPath $dstPath -PathType Leaf)) {
            $needCopy = $true
        } else {
            $srcHash = Get-FileSha256WithRetry -Path $file.FullName
            $dstHash = Get-FileSha256WithRetry -Path $dstPath
            if ($srcHash -ne $dstHash) {
                $needCopy = $true
            }
        }

        if ($needCopy) {
            Copy-FileWithRetry -Source $file.FullName -Destination $dstPath
            Write-SyncLog "Synced $($file.Name) ($($file.Length) bytes) -> $TargetDir"
            $updated++
        }
    }

    return $updated
}

function Get-RunningWatcherProcesses {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue |
        Where-Object {
            $_.ProcessId -ne $PID -and
            $_.CommandLine -and
            $_.CommandLine -like '*sync-fm24-lnc.ps1*' -and
            $_.CommandLine -like '*-Watch*'
        }
}

function Stop-RunningWatchers {
    $procs = @(Get-RunningWatcherProcesses)
    if ($procs.Count -eq 0) {
        Write-SyncLog 'No running FM24 LNC watcher process found.'
        return
    }
    foreach ($p in $procs) {
        try {
            Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop
            Write-SyncLog "Stopped watcher process PID=$($p.ProcessId)"
        } catch {
            Write-SyncLog "Failed to stop PID=$($p.ProcessId): $_" 'WARN'
        }
    }
}

function Start-HiddenWatcher {
    $existing = @(Get-RunningWatcherProcesses)
    if ($existing.Count -gt 0) {
        $pids = ($existing | ForEach-Object { $_.ProcessId }) -join ', '
        Write-SyncLog "Watcher is already running (PID: $pids)."
        return
    }

    $cmdLine = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ScriptPath`" -Watch -Quiet"
    try {
        $startupClass = Get-CimClass -ClassName Win32_ProcessStartup -Namespace root/cimv2
        $startupInfo = New-CimInstance -CimClass $startupClass -ClientOnly
        $startupInfo.ShowWindow = 0
        $res = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
            CommandLine = $cmdLine
            ProcessStartupInformation = $startupInfo
        }
        if ($res.ReturnValue -eq 0 -and $res.ProcessId) {
            Write-SyncLog "Started background watcher (PID: $($res.ProcessId))."
            return
        }
    } catch {
        # Fallback to Start-Process below
    }

    $argsList = @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-WindowStyle', 'Hidden',
        '-File', "`"$ScriptPath`"",
        '-Watch',
        '-Quiet'
    )
    $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argsList -WindowStyle Hidden -PassThru
    Write-SyncLog "Started background watcher (PID: $($proc.Id))."
}

function Show-SyncStatus {
    $watchers = @(Get-RunningWatcherProcesses)
    $startupInstalled = Test-Path -LiteralPath $StartupVbs -PathType Leaf

    Write-Host "Source : $SourceDir"
    Write-Host "Target : $TargetDir"
    Write-Host "Startup: $(if ($startupInstalled) { "ENABLED ($StartupVbs)" } else { 'DISABLED' })"
    if ($watchers.Count -gt 0) {
        $pids = ($watchers | ForEach-Object { $_.ProcessId }) -join ', '
        Write-Host "Watcher: RUNNING (PID: $pids)"
    } else {
        Write-Host 'Watcher: STOPPED'
    }
    Write-Host ''

    if ((Test-Path -LiteralPath $SourceDir) -and (Test-Path -LiteralPath $TargetDir)) {
        $files = Get-ChildItem -LiteralPath $SourceDir -Filter 'fm24_*.lnc' -File | Sort-Object Name
        foreach ($file in $files) {
            $dstPath = Join-Path $TargetDir $file.Name
            if (-not (Test-Path -LiteralPath $dstPath)) {
                $state = 'MISSING'
            } else {
                $srcHash = Get-FileSha256WithRetry -Path $file.FullName
                $dstHash = Get-FileSha256WithRetry -Path $dstPath
                $state = if ($srcHash -eq $dstHash) { 'IN_SYNC' } else { 'OUT_OF_SYNC' }
            }
            Write-Host ("  {0,-30} {1,-12} ({2} bytes)" -f $file.Name, $state, $file.Length)
        }
    } else {
        Write-Host '  Source or target directory does not exist.'
    }
}

if ($Status) {
    Show-SyncStatus
    exit 0
}

if ($StopWatcher) {
    Stop-RunningWatchers
    exit 0
}

if ($UninstallStartup) {
    Stop-RunningWatchers
    if (Test-Path -LiteralPath $StartupVbs -PathType Leaf) {
        Remove-Item -LiteralPath $StartupVbs -Force
        Write-SyncLog "Removed Windows Startup launcher: $StartupVbs"
    } else {
        Write-SyncLog 'Windows Startup launcher was not installed.'
    }
    exit 0
}

if ($InstallStartup) {
    $escapedScript = $ScriptPath.Replace('"', '""')
    $vbsContent = @"
Set shell = CreateObject("WScript.Shell")
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""$escapedScript"" -Watch -Quiet"
shell.Run cmd, 0, False
"@
    Set-Content -LiteralPath $StartupVbs -Value $vbsContent -Encoding ASCII
    Write-SyncLog "Installed Windows Startup launcher: $StartupVbs"

    $count = Sync-LncFiles
    if ($count -eq 0) {
        Write-SyncLog 'All managed fm24_*.lnc files are already up to date.'
    }
    Start-HiddenWatcher
    exit 0
}

if ($Watch) {
    $createdNew = $false
    $mutex = New-Object System.Threading.Mutex($true, $MutexName, [ref]$createdNew)
    if (-not $createdNew) {
        Write-SyncLog 'Another FM24 LNC watcher instance is already running. Exiting.'
        exit 0
    }

    try {
        Write-SyncLog "Watcher started: $SourceDir -> $TargetDir"
        [void](Sync-LncFiles)

        $watcher = New-Object System.IO.FileSystemWatcher
        $watcher.Path = $SourceDir
        $watcher.Filter = 'fm24_*.lnc'
        $watcher.IncludeSubdirectories = $false
        $watcher.NotifyFilter = (
            [System.IO.NotifyFilters]::FileName -bor
            [System.IO.NotifyFilters]::LastWrite -bor
            [System.IO.NotifyFilters]::Size -bor
            [System.IO.NotifyFilters]::CreationTime
        )
        $watcher.EnableRaisingEvents = $true

        $lastPeriodicCheck = Get-Date

        while ($true) {
            $result = $watcher.WaitForChanged([System.IO.WatcherChangeTypes]::All, 2000)
            if (-not $result.TimedOut) {
                # Debounce rapid editor save/rename bursts
                Start-Sleep -Milliseconds 300
                try {
                    [void](Sync-LncFiles)
                } catch {
                    Write-SyncLog "Sync error after change ($($result.Name)): $_" 'ERROR'
                }
                $lastPeriodicCheck = Get-Date
            } elseif (((Get-Date) - $lastPeriodicCheck).TotalSeconds -ge 30) {
                # Safety fallback every 30s in case an event was dropped or target was temporarily unavailable
                try {
                    [void](Sync-LncFiles)
                } catch {
                    Write-SyncLog "Periodic sync error: $_" 'ERROR'
                }
                $lastPeriodicCheck = Get-Date
            }
        }
    } finally {
        if ($watcher) { $watcher.Dispose() }
        if ($mutex) {
            try { $mutex.ReleaseMutex() } catch {}
            $mutex.Dispose()
        }
    }
}

# Default / -Once mode
$synced = Sync-LncFiles
if ($synced -eq 0) {
    Write-SyncLog 'All managed fm24_*.lnc files are already in sync.'
} else {
    Write-SyncLog "Sync completed: $synced file(s) updated."
}
