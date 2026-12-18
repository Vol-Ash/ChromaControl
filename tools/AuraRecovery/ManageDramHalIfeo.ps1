[CmdletBinding()]
param(
    [ValidateSet('Status', 'Apply', 'Rollback')]
    [string]$Action = 'Status',
    [string]$LogFile = ''
)

$ErrorActionPreference = 'Stop'

$IfeoRoot = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options'
# Use a non-existent path so DCOM CreateProcess fails immediately with ERROR_FILE_NOT_FOUND (<5 ms)
# instead of waiting 120s for a launched no-op process to register COM class objects.
$NoOpDebugger = 'C:\Windows\System32\__dram_hal_disabled_by_ifeo__.exe'
$Targets = @(
    'AacKingstonDramHal_x64.exe',
    'AacKingstonDramHal_x86.exe',
    'Aac3572DramHal_x64.exe',
    'Aac3572DramHal_x86.exe'
)

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-SmbusMutex {
    if (-not ('SmbusMutexChecker' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Threading;
public class SmbusMutexChecker {
    public static string Check() {
        Mutex m = null;
        try {
            if (!Mutex.TryOpenExisting(@"Global\Access_SMBUS.HTP.Method", out m)) return "NOT_CREATED (free)";
            try {
                if (m.WaitOne(1500)) { m.ReleaseMutex(); return "FREE"; }
                return "LOCKED (timeout)";
            } catch (AbandonedMutexException) {
                m.ReleaseMutex();
                return "ABANDONED -> RELEASED (free)";
            }
        } catch (UnauthorizedAccessException) {
            return "ACCESS_DENIED";
        } finally {
            if (m != null) m.Dispose();
        }
    }
}
"@
    }
    return [SmbusMutexChecker]::Check()
}

if ($LogFile) {
    Start-Transcript -Path $LogFile -Force | Out-Null
}

try {
    if ($Action -in @('Apply', 'Rollback') -and -not (Test-IsAdmin)) {
        Write-Error "Action '$Action' requires Administrator privileges. Run from an elevated PowerShell prompt."
        exit 1
    }

    switch ($Action) {
        'Apply' {
            Write-Host "Applying IFEO block ($NoOpDebugger) for unused DRAM HALs..."
            foreach ($exe in $Targets) {
                $keyPath = Join-Path $IfeoRoot $exe
                if (-not (Test-Path $keyPath)) {
                    New-Item -Path $keyPath -Force | Out-Null
                }
                Set-ItemProperty -Path $keyPath -Name 'Debugger' -Value $NoOpDebugger -Type String
                Write-Host "  [BLOCKED] $exe -> $NoOpDebugger"
            }

            Write-Host "Terminating any currently running target DRAM HAL processes..."
            foreach ($exe in $Targets) {
                $procName = [System.IO.Path]::GetFileNameWithoutExtension($exe)
                $procs = Get-Process -Name $procName -ErrorAction SilentlyContinue
                foreach ($p in $procs) {
                    Write-Host "  [KILL] $procName (PID $($p.Id))"
                    Stop-Process -Id $p.Id -Force
                }
            }
            Start-Sleep -Milliseconds 500
            Write-Host "SMBus Mutex state: $(Test-SmbusMutex)"
        }

        'Rollback' {
            Write-Host "Rolling back IFEO block for DRAM HALs..."
            foreach ($exe in $Targets) {
                $keyPath = Join-Path $IfeoRoot $exe
                if (Test-Path $keyPath) {
                    Remove-ItemProperty -Path $keyPath -Name 'Debugger' -ErrorAction SilentlyContinue
                    $remainingProps = (Get-ItemProperty -Path $keyPath -ErrorAction SilentlyContinue).PSObject.Properties |
                        Where-Object { $_.Name -notmatch '^PS' }
                    $remainingSubkeys = Get-ChildItem -Path $keyPath -ErrorAction SilentlyContinue
                    if (-not $remainingProps -and -not $remainingSubkeys) {
                        Remove-Item -Path $keyPath -Force -ErrorAction SilentlyContinue
                    }
                    Write-Host "  [RESTORED] $exe"
                } else {
                    Write-Host "  [ALREADY CLEAN] $exe"
                }
            }
        }

        'Status' {
            Write-Host "=== IFEO Status ==="
            foreach ($exe in $Targets) {
                $keyPath = Join-Path $IfeoRoot $exe
                $dbg = if (Test-Path $keyPath) { (Get-ItemProperty -Path $keyPath -Name 'Debugger' -ErrorAction SilentlyContinue).Debugger } else { $null }
                $procName = [System.IO.Path]::GetFileNameWithoutExtension($exe)
                $running = (Get-Process -Name $procName -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id) -join ','
                if (-not $running) { $running = 'none' }
                Write-Host ("  {0,-28} | Debugger={1} | RunningPIDs={2}" -f $exe, $(if ($dbg) { $dbg } else { '<none>' }), $running)
            }
            Write-Host "SMBus Mutex state: $(Test-SmbusMutex)"
        }
    }
} finally {
    if ($LogFile) {
        Stop-Transcript | Out-Null
    }
}
