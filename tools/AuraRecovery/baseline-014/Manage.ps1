param([ValidateSet('Install','Disable','Enable','Uninstall','Status','Verify')][string]$Action='Status')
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
function EnableMonitor {
    $shortcut=OwnLink
    if (!(Test-Path -LiteralPath $worker) -or !(Test-Path -LiteralPath $exe)) { throw 'Install first' }
    $shortcut.TargetPath=$exe
    $shortcut.WorkingDirectory=$dest
    $shortcut.Save()
    if (!(Running)) { Start-Process -FilePath $exe -WindowStyle Hidden }
}
function DisableMonitor {
    $null=OwnLink
    if(Test-Path -LiteralPath $link){ Remove-Item -LiteralPath $link }
    StopMonitor
}
switch($Action) {
    'Install' {
        $null=OwnLink
        New-Item -Type Directory -Path $dest -Force | Out-Null
        $out=Join-Path $dest 'AuraRecovery.build.exe'
        & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:x64 "/out:$out" "$PSScriptRoot\AuraRecovery.cs"
        if($LASTEXITCODE){ throw 'Build failed' }
        StopMonitor
        Copy-Item -LiteralPath "$PSScriptRoot\Recover.ps1" -Destination $worker -Force
        Move-Item -LiteralPath $out -Destination $exe -Force
        EnableMonitor
    }
    'Verify' { StopMonitor; Start-Process $exe -ArgumentList '--recover' -WindowStyle Hidden }
    'Disable' { DisableMonitor }
    'Enable' { EnableMonitor }
    'Uninstall' {
        DisableMonitor
        foreach($name in 'AuraRecovery.exe','Recover.ps1','AuraRecovery.build.exe','recovery.log','recovery.log.1'){
            $target=Join-Path $dest $name
            if(Test-Path -LiteralPath $target){Remove-Item -LiteralPath $target}
        }
        if((Test-Path -LiteralPath $dest) -and !(Get-ChildItem -LiteralPath $dest -Force)){[IO.Directory]::Delete($dest)}
    }
}
[pscustomobject]@{Installed=(Test-Path -LiteralPath $exe); Startup=(Test-Path -LiteralPath $link); MonitorPid=(Running).Id; Log=(Join-Path $dest 'recovery.log')}
