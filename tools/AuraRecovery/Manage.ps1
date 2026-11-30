param([ValidateSet('Install','Disable','Enable','Uninstall','Status','Verify','Rollback')][string]$Action='Status')
$ErrorActionPreference='Stop'
$dest=Join-Path $env:LOCALAPPDATA 'AuraRecovery'
$exe=Join-Path $dest 'AuraRecovery.exe'
$worker=Join-Path $dest 'Recover.ps1'
$link=Join-Path ([Environment]::GetFolderPath('Startup')) 'Chroma Aura Recovery.lnk'
function Running { Get-Process AuraRecovery -ErrorAction SilentlyContinue | Where-Object Path -eq $exe }
function StopMonitor {
    $monitors = @(Running)
    if ($monitors.Count -eq 0) { return }
    $signal = [Threading.EventWaitHandle]::OpenExisting('Local\ChromaAuraRecoveryStop014')
    try {
        [void]$signal.Set()
        foreach ($p in $monitors) {
            if (!$p.WaitForExit(200000)) { throw 'Monitor is still finishing recovery' }
        }
    } finally { $signal.Dispose() }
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
    if (!(OwnedTask)) {
        $user=[Security.Principal.WindowsIdentity]::GetCurrent().Name
        $a=New-ScheduledTaskAction -Execute $exe -Argument '--login'
        $t=New-ScheduledTaskTrigger -AtLogOn -User $user
        $p=New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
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
switch($Action) {
    'Install' {
        $null=OwnLink
        New-Item -Type Directory -Path $dest -Force | Out-Null
        $trialDir=Join-Path $dest ModuleTest014
        $pkg=Get-AppxPackage -Name ChromaControl
        if($pkg.PackageFullName -ne 'ChromaControl_0.1.4.0_x64__s9a324077yex8'){throw 'Install Chroma Control 0.1.4 x64 first'}
        $binary=Join-Path $PSScriptRoot bin
        $prebuilt=Test-Path -LiteralPath "$binary\AuraRecovery.exe"
        if (!(Test-Path -LiteralPath "$trialDir\ChromaControl.Providers.Asus.dll")){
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
        $out=Join-Path $dest 'AuraRecovery.build.exe'
        if($prebuilt){Copy-Item -LiteralPath "$binary\AuraRecovery.exe" -Destination $out -Force}
        else {
            & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:x64 "/out:$out" "$PSScriptRoot\AuraRecovery.cs"
            if($LASTEXITCODE){throw 'Monitor build failed'}
        }
        $stage=Join-Path ([IO.Path]::GetTempPath()) ('AuraProvider-'+[Guid]::NewGuid())
        $providerName='ChromaControl.Providers.Asus.dll'
        try {
            if($prebuilt){
                [void][IO.Directory]::CreateDirectory($stage)
                Copy-Item -LiteralPath "$binary\$providerName" -Destination $stage
            } else {
                & pwsh -NoProfile -File "$PSScriptRoot\BuildProvider.ps1" -OutputDirectory $stage
                if($LASTEXITCODE){throw 'Provider build failed'}
            }
            $built=Join-Path $stage $providerName
            $live=Join-Path $trialDir $providerName
            $replace=(Get-FileHash $live).Hash -ne (Get-FileHash $built).Hash
            StopMonitor
            if($replace){
                Copy-Item -LiteralPath $live -Destination "$stage\previous.dll"
                $session=(Get-Process -Id $PID).SessionId
                $active=Get-Process ChromaControl.Asus -ea SilentlyContinue | Where-Object {
                    $_.SessionId -eq $session -and $_.Path -eq "$trialDir\ChromaControl.Asus.exe"
                }
                if($active){$active.Kill();if(!$active.WaitForExit(6000)){throw 'Module busy'}}
                try { Copy-Item -LiteralPath $built -Destination $live -Force }
                catch { Copy-Item -LiteralPath "$stage\previous.dll" -Destination $live -Force; throw }
            }
            Copy-Item -LiteralPath "$PSScriptRoot\Recover.ps1" -Destination $worker -Force
            Move-Item -LiteralPath $out -Destination $exe -Force
        } finally {
            foreach($name in $providerName,'previous.dll'){
                $file=Join-Path $stage $name
                if(Test-Path -LiteralPath $file){Remove-Item -LiteralPath $file}
            }
            if((Test-Path -LiteralPath $stage) -and !(Get-ChildItem -LiteralPath $stage -Force)){[IO.Directory]::Delete($stage)}
        }
        EnableMonitor
    }
    'Verify' { StopMonitor; Start-Process $exe -ArgumentList '--recover' -WindowStyle Hidden }
    'Disable' { DisableMonitor }
    'Enable' { EnableMonitor }
    'Rollback' {
        DisableMonitor
        RestoreStock
        & "$PSScriptRoot\baseline-014\Manage.ps1" Install
    }
    'Uninstall' {
        DisableMonitor
        RestoreStock
        foreach($name in 'AuraRecovery.exe','Recover.ps1','AuraRecovery.build.exe','recovery.log','recovery.log.1'){
            $target=Join-Path $dest $name
            if(Test-Path -LiteralPath $target){Remove-Item -LiteralPath $target}
        }
        if((Test-Path -LiteralPath $dest) -and !(Get-ChildItem -LiteralPath $dest -Force)){[IO.Directory]::Delete($dest)}
    }
}
[pscustomobject]@{Installed=(Test-Path -LiteralPath $exe); Startup=[bool](OwnedTask); MonitorPid=(Running).Id; Log=(Join-Path $dest 'recovery.log')}
