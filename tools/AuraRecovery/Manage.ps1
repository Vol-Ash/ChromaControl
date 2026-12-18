param(
    [ValidateSet('Install','Disable','Enable','Uninstall','Status','Verify','Rollback')][string]$Action='Status',
    [switch]$ApplyDramIfeo,
    [switch]$RollbackDramIfeo
)
$ErrorActionPreference='Stop'
$dest=Join-Path $env:LOCALAPPDATA 'AuraRecovery'
$exe=Join-Path $dest 'AuraRecovery.exe'
$worker=Join-Path $dest 'Recover.ps1'
$link=Join-Path ([Environment]::GetFolderPath('Startup')) 'Chroma Aura Recovery.lnk'
$patchedDlls=@('ChromaControl.Providers.Asus.dll','ChromaControl.Security.dll','ChromaControl.Hosting.dll')
$ifeoScript=Join-Path $PSScriptRoot 'ManageDramHalIfeo.ps1'

function Test-IsAdmin {
    $id=[Security.Principal.WindowsIdentity]::GetCurrent()
    $p=New-Object Security.Principal.WindowsPrincipal($id)
    $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Require-Admin {
    if (!(Test-IsAdmin)) { throw "Action '$Action' requires Administrator privileges (for Highest logon task, unpackaged HAL access, and optional IFEO)." }
}
function Running { Get-Process AuraRecovery -ErrorAction SilentlyContinue | Where-Object Path -eq $exe }
function StopMonitor {
    $monitors = @(Running)
    if ($monitors.Count -eq 0) { return }
    try {
        $signal = [Threading.EventWaitHandle]::OpenExisting('Local\ChromaAuraRecoveryStop014')
        try {
            [void]$signal.Set()
            foreach ($p in $monitors) {
                if (!$p.WaitForExit(200000)) { throw 'Monitor is still finishing recovery' }
            }
        } finally { $signal.Dispose() }
    } catch [System.Threading.WaitHandleCannotBeOpenedException] {
        foreach ($p in $monitors) { $p.Kill(); [void]$p.WaitForExit(5000) }
    }
}
function OwnLink {
    $sh=New-Object -ComObject WScript.Shell
    $shortcut=$sh.CreateShortcut($link)
    if ((Test-Path -LiteralPath $link) -and $shortcut.TargetPath -ne $exe) { throw 'Startup shortcut name is already used' }
    return $shortcut
}
$taskName='Chroma Aura Recovery - '+$env:USERNAME
function OwnedTask {
    $task=Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if($task -and ($task.Actions.Count -ne 1 -or $task.Actions[0].Execute -ne $exe -or $task.Actions[0].Arguments -ne '--login')){throw 'Logon task name is in use'}
    $task
}
function EnableMonitor {
    $null=OwnLink
    if (!(Test-Path -LiteralPath $worker) -or !(Test-Path -LiteralPath $exe)) { throw 'Install first' }
    $existing = OwnedTask
    if ($existing -and $existing.Principal.RunLevel -ne 'Highest') {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
        $existing = $null
    }
    if (!$existing) {
        $user=[Security.Principal.WindowsIdentity]::GetCurrent().Name
        $a=New-ScheduledTaskAction -Execute $exe -Argument '--login'
        $t=New-ScheduledTaskTrigger -AtLogOn -User $user
        $p=New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
        $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([timespan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName $taskName -Action $a -Trigger $t -Principal $p -Settings $settings | Out-Null
    }
    if(Test-Path -LiteralPath $link){Remove-Item -LiteralPath $link}
    if (!(Running)) { Start-ScheduledTask -TaskName $taskName }
}
function DisableMonitor {
    $null=OwnLink
    StopMonitor
    if(OwnedTask){Unregister-ScheduledTask -TaskName $taskName -Confirm:$false}
    if(Test-Path -LiteralPath $link){ Remove-Item -LiteralPath $link }
}
function RestoreStock {
    $trialDir=Join-Path $dest ModuleTest014
    $trial=Get-Process ChromaControl.Asus -ErrorAction SilentlyContinue | Where-Object Path -eq "$trialDir\ChromaControl.Asus.exe"
    $active=@(Get-Process ChromaControl.Asus -ErrorAction SilentlyContinue | Where-Object SessionId -eq (Get-Process -Id $PID).SessionId)
    if($trial -or $active.Count -eq 0){
        $restorePid=if($trial){$trial.Id}else{0}
        & "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\Recover.ps1" -ExpectedId $restorePid -Mode Stock
        if($LASTEXITCODE){throw 'Check stock module before completing rollback'}
    }
    $resolved=[IO.Path]::GetFullPath($trialDir)
    if ($resolved -ne "$env:LOCALAPPDATA\AuraRecovery\ModuleTest014"){throw 'Unexpected trial directory'}
    if(Test-Path -LiteralPath $resolved){Remove-Item -LiteralPath $resolved -Recurse -Force}
}
function Get-IfeoActive {
    $root='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options'
    $active=@()
    foreach($t in 'AacKingstonDramHal_x64.exe','AacKingstonDramHal_x86.exe','Aac3572DramHal_x64.exe','Aac3572DramHal_x86.exe'){
        $p=Join-Path $root $t
        if((Test-Path $p) -and (Get-ItemProperty -LiteralPath $p -Name Debugger -ErrorAction SilentlyContinue).Debugger){ $active+=$t }
    }
    $active.Count -gt 0
}

switch($Action) {
    'Install' {
        Require-Admin
        $null=OwnLink
        New-Item -Type Directory -Path $dest -Force | Out-Null
        $trialDir=Join-Path $dest ModuleTest014
        $pkg=Get-AppxPackage -Name ChromaControl
        if(!$pkg -or $pkg.PackageFullName -ne 'ChromaControl_0.1.4.0_x64__s9a324077yex8'){throw 'Install Chroma Control 0.1.4 x64 first'}
        $binary=Join-Path $PSScriptRoot bin
        $prebuilt=(Test-Path -LiteralPath "$binary\AuraRecovery.exe") -and
                  (Test-Path -LiteralPath "$binary\ChromaControl.Providers.Asus.dll") -and
                  (Test-Path -LiteralPath "$binary\ChromaControl.Security.dll") -and
                  (Test-Path -LiteralPath "$binary\ChromaControl.Hosting.dll")
        if (!(Test-Path -LiteralPath "$trialDir\ChromaControl.Asus.exe")){
            # Prepare the full self-contained runtime before making it visible to the launcher.
            $scratch=Join-Path $dest ('ModuleSetup-'+[Guid]::NewGuid())
            $stock=Join-Path $pkg.InstallLocation ChromaControl.Asus
            [void][IO.Directory]::CreateDirectory($scratch)
            try {
                foreach($file in (Get-ChildItem -LiteralPath $stock -File -Recurse)){
                    $target=Join-Path $scratch ($file.FullName.Substring($stock.Length+1))
                    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
                    $sourceStream=$file.OpenRead()
                    try {
                        $outputStream=[IO.File]::Create($target)
                        try{$sourceStream.CopyTo($outputStream)}finally{$outputStream.Dispose()}
                    } finally {$sourceStream.Dispose()}
                }
                [IO.Directory]::Move($scratch,$trialDir)
            } finally {
                if((Test-Path -LiteralPath $scratch) -and [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($scratch)) -eq $dest){
                    Remove-Item -LiteralPath $scratch -Recurse -Force
                }
            }
        }
        # Copy Data\ChromaControl.dat locally from the user's installed official MSIX package (never bundled in repo).
        $dataSrc=Join-Path $pkg.InstallLocation 'Data\ChromaControl.dat'
        $dataDir=Join-Path $trialDir 'Data'
        if (!(Test-Path -LiteralPath $dataSrc)) { throw 'Official package Data\ChromaControl.dat not found' }
        [void][IO.Directory]::CreateDirectory($dataDir)
        Copy-Item -LiteralPath $dataSrc -Destination (Join-Path $dataDir 'ChromaControl.dat') -Force

        $out=Join-Path $dest 'AuraRecovery.build.exe'
        if($prebuilt){Copy-Item -LiteralPath "$binary\AuraRecovery.exe" -Destination $out -Force}
        else {
            & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:x64 "/out:$out" "$PSScriptRoot\AuraRecovery.cs"
            if($LASTEXITCODE){throw 'Monitor build failed'}
        }
        $stage=Join-Path ([IO.Path]::GetTempPath()) ('AuraProvider-'+[Guid]::NewGuid())
        try {
            if($prebuilt){
                [void][IO.Directory]::CreateDirectory($stage)
                foreach($dll in $patchedDlls){ Copy-Item -LiteralPath "$binary\$dll" -Destination $stage }
            } else {
                & pwsh -NoProfile -File "$PSScriptRoot\BuildProvider.ps1" -OutputDirectory $stage
                if($LASTEXITCODE){throw 'Patched DLL build failed'}
            }
            $needReplace=$false
            foreach($dll in $patchedDlls){
                $built=Join-Path $stage $dll
                $live=Join-Path $trialDir $dll
                if(!(Test-Path -LiteralPath $live) -or (Get-FileHash $live).Hash -ne (Get-FileHash $built).Hash){
                    $needReplace=$true
                }
            }
            StopMonitor
            if($needReplace){
                $session=(Get-Process -Id $PID).SessionId
                $active=@(Get-Process ChromaControl.Asus -ea SilentlyContinue | Where-Object {
                    $_.SessionId -eq $session -and $_.Path -eq "$trialDir\ChromaControl.Asus.exe"
                })
                foreach($p in $active){ $p.Kill(); if(!$p.WaitForExit(6000)){throw 'Module busy'} }
                foreach($dll in $patchedDlls){
                    $built=Join-Path $stage $dll
                    $live=Join-Path $trialDir $dll
                    if(Test-Path -LiteralPath $live){ (Get-Item -LiteralPath $live).IsReadOnly=$false }
                    Copy-Item -LiteralPath $built -Destination $live -Force
                }
            }
            Copy-Item -LiteralPath "$PSScriptRoot\Recover.ps1" -Destination $worker -Force
            Move-Item -LiteralPath $out -Destination $exe -Force
        } finally {
            if((Test-Path -LiteralPath $stage) -and [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($stage)) -eq [IO.Path]::GetTempPath().TrimEnd('\')){
                Remove-Item -LiteralPath $stage -Recurse -Force
            }
        }
        if ($ApplyDramIfeo -and (Test-Path -LiteralPath $ifeoScript)) {
            & $ifeoScript -Action Apply | Out-Null
        } elseif ($RollbackDramIfeo -and (Test-Path -LiteralPath $ifeoScript)) {
            & $ifeoScript -Action Rollback | Out-Null
        }
        EnableMonitor
        Start-Sleep -Seconds 2
    }
    'Verify' {
        Require-Admin
        StopMonitor
        EnableMonitor
        Start-Sleep -Seconds 2
    }
    'Disable' {
        Require-Admin
        DisableMonitor
    }
    'Enable' {
        Require-Admin
        EnableMonitor
    }
    'Rollback' {
        Require-Admin
        DisableMonitor
        RestoreStock
        if ($RollbackDramIfeo -and (Test-Path -LiteralPath $ifeoScript)) {
            & $ifeoScript -Action Rollback | Out-Null
        }
        & "$PSScriptRoot\baseline-014\Manage.ps1" Install
    }
    'Uninstall' {
        Require-Admin
        DisableMonitor
        RestoreStock
        if ($RollbackDramIfeo -and (Test-Path -LiteralPath $ifeoScript)) {
            & $ifeoScript -Action Rollback | Out-Null
        }
        foreach($name in 'AuraRecovery.exe','Recover.ps1','AuraRecovery.build.exe','recovery.log','recovery.log.1'){
            $target=Join-Path $dest $name
            if(Test-Path -LiteralPath $target){Remove-Item -LiteralPath $target}
        }
        if((Test-Path -LiteralPath $dest) -and !(Get-ChildItem -LiteralPath $dest -Force)){[IO.Directory]::Delete($dest)}
    }
}
$task=OwnedTask
$mod=Get-Process ChromaControl.Asus -ErrorAction SilentlyContinue | Where-Object SessionId -eq (Get-Process -Id $PID).SessionId | Select-Object -First 1
[pscustomobject]@{
    Installed=(Test-Path -LiteralPath $exe)
    Startup=[bool]$task
    RunLevel=$(if($task){$task.Principal.RunLevel}else{'None'})
    MonitorPid=(Running | Select-Object -First 1).Id
    ModulePid=$mod.Id
    DramIfeoActive=(Get-IfeoActive)
    Log=(Join-Path $dest 'recovery.log')
}
