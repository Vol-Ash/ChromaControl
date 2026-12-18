param([Parameter(Mandatory=$true)][int]$ExpectedId, [ValidateSet('Cold','Login','Wireless','Resume','Stock','Missing','Replace')][string]$Mode='Cold')
$ErrorActionPreference = 'Stop'
$family = 'ChromaControl_s9a324077yex8'
$key = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\$family\Asus"
function Enabled { (Get-ItemProperty -LiteralPath $key -Name State -ErrorAction SilentlyContinue).State -eq 2 }
$session = (Get-Process -Id $PID).SessionId
function Modules { Get-Process -Name ChromaControl.Asus -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session }
try {
    $pkg = Get-AppxPackage -Name ChromaControl | Where-Object PackageFamilyName -eq $family
    if ($pkg.Version -ne '0.1.4.0') { throw 'Unsupported package version' }
    $stock = Join-Path $pkg.InstallLocation 'ChromaControl.Asus\ChromaControl.Asus.exe'
    $trial = Join-Path $env:LOCALAPPDATA 'AuraRecovery\ModuleTest014\ChromaControl.Asus.exe'
    $exe = if ($Mode -eq 'Stock') { $stock } else { $trial }
    if (!(Test-Path -LiteralPath $exe)) { throw 'Selected module unavailable' }
    $module = @(Modules)
    if (!(Enabled)) { 'skip: ASUS disabled'; exit 0 }
    if ($Mode -eq 'Missing') {
        if ($ExpectedId -ne 0 -or $module.Count -ne 0) { 'skip: module already present or state changed'; exit 0 }
    } elseif ($Mode -eq 'Login') {
        if ($module.Count -eq 1 -and $module[0].Path -eq $trial) { 'trial already running'; exit 0 }
    } elseif ($Mode -eq 'Replace') {
        # Always replace stock or stale instance with the unpackaged elevated trial module.
    } elseif ($ExpectedId -eq 0 -and $module.Count -eq 0 -and $Mode -in @('Cold','Stock')) {
        # Clean start when nothing is running.
    } elseif ($module.Count -ne 1 -or $module[0].Id -ne $ExpectedId) { 'skip: module state changed'; exit 0 }
    if ($Mode -ne 'Replace' -and ($module.Count -gt 1 -or ($module.Count -eq 1 -and $module[0].Path -notin @($stock,$trial)))) { throw 'Unexpected module instance' }
    if ($Mode -ne 'Login' -and (Get-Service LightingService -ErrorAction SilentlyContinue).Status -ne 'Running') { 'skip: LightingService unavailable'; exit 0 }
    $launch = Get-Command Invoke-CommandInDesktopPackage -Module Appx
    function Start-TrialUnpackaged([string]$path) {
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $path
        $psi.WorkingDirectory = Split-Path -LiteralPath $path
        $psi.UseShellExecute = $true
        $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
        [void][System.Diagnostics.Process]::Start($psi)
    }
    foreach ($m in $module) {
        $m.Kill()
        if (!$m.WaitForExit(5000)) { throw 'Original module did not exit' }
    }
    # One activation per missing-module event, even if initialization crashes.
    $maxAttempts = if ($Mode -eq 'Missing') { 1 } else { 2 }
    for ($attempt=1; $attempt -le $maxAttempts; $attempt++) {
        if (!(Enabled)) { 'skip: ASUS disabled'; exit 0 }
        if (!(Modules)) {
            try {
                if ($exe -eq $trial) { Start-TrialUnpackaged $exe }
                else { & $launch -PackageFamilyName $family -AppId App -Command $exe }
            } catch { "activation error: $($_.Exception.Message)" }
        }
        Start-Sleep -Seconds 3
        $started = @(Modules)
        if ($started.Count -eq 1 -and $started[0].Path -eq $exe) {
            "mode=$Mode PID $ExpectedId -> $($started[0].Id), attempt $attempt"
            break
        }
    }
    if ($started.Count -ne 1 -or $started[0].Path -ne $exe) {
        if ($Mode -ne 'Missing' -and !(Modules) -and (Enabled)) { & $launch -PackageFamilyName $family -AppId App -Command $stock }
        throw 'ASUS module activation failed'
    }
    $sdkLog = "$env:ProgramData\ASUS\ARMOURY CRATE Diagnosis\LightingService\AuraSDK.log"
    $newId = $started[0].Id
    $since = $started[0].StartTime.AddSeconds(-1)
    $deadline = [datetime]::UtcNow.AddSeconds(140)
    do {
        Start-Sleep -Seconds 2
        if ($started[0].HasExited) {
            if ($Mode -ne 'Missing' -and $exe -eq $trial -and !(Modules) -and (Enabled)) {
                & $launch -PackageFamilyName $family -AppId App -Command $stock
                'stock fallback activated after trial exit'
            }
            throw 'Module exited during initialization'
        }
        foreach ($line in (Get-Content -LiteralPath $sdkLog -Tail 100 -ErrorAction SilentlyContinue)) {
            if ($line -match "^([\d-]+ [\d:]+),\d+ .*-$($newId)_\d+ - \[guidToken::setGUID\] processname .*\\ChromaControl\.Asus\.exe\)" -and
                [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', [cultureinfo]::InvariantCulture) -ge $since) {
                "AuraSDK setGUID confirmed for PID $newId"
                $trace=Join-Path (Split-Path $trial) last-enumeration.txt
                if ($exe -eq $trial -and (Test-Path $trace)) { Get-Content $trace | Where-Object {$_ -match "pid=$newId "} }
                exit 0
            }
        }
    } while ([datetime]::UtcNow -lt $deadline)
    if($exe -eq $trial) {
        $trace=Join-Path (Split-Path $trial) last-enumeration.txt
        if(Test-Path $trace){Get-Content $trace | Where-Object {$_ -match "pid=$newId "}}
    }
    "SDK confirmation unavailable for live PID $newId"; exit 2
} catch { "recovery error: $($_.Exception.Message)"; exit 1 }
