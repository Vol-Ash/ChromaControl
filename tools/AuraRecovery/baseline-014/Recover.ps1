param([Parameter(Mandatory=$true)][int]$ExpectedId)
$ErrorActionPreference = 'Stop'
$family = 'ChromaControl_s9a324077yex8'
$key = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\$family\Asus"
function Enabled { (Get-ItemProperty -LiteralPath $key -Name State).State -eq 2 }
$session = (Get-Process -Id $PID).SessionId
function Modules { Get-Process -Name ChromaControl.Asus -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session }
try {
    $pkg = Get-AppxPackage -Name ChromaControl | Where-Object PackageFamilyName -eq $family
    if ($pkg.Version -ne '0.1.4.0') { throw 'Unsupported package version' }
    $exe = Join-Path $pkg.InstallLocation 'ChromaControl.Asus\ChromaControl.Asus.exe'
    $module = @(Modules)
    if (!(Enabled) -or $module.Count -ne 1 -or $module[0].Id -ne $ExpectedId) { 'skip: module state changed'; exit 0 }
    if ($module[0].Path -ne $exe -or !(Test-Path -LiteralPath $exe)) { throw 'Unexpected module path' }
    if ((Get-Service LightingService).Status -ne 'Running') { 'skip: LightingService unavailable'; exit 0 }
    $launch = Get-Command Invoke-CommandInDesktopPackage -Module Appx
    $module[0].Kill()
    if (!$module[0].WaitForExit(5000)) { throw 'Original module did not exit' }
    for ($attempt=1; $attempt -le 2; $attempt++) {
        if (!(Enabled)) { 'skip: ASUS disabled'; exit 0 }
        if (!(Modules)) {
            try { & $launch -PackageFamilyName $family -AppId App -Command $exe } catch { "launch error: $($_.Exception.Message)" }
        }
        Start-Sleep -Seconds 4
        $started = @(Modules)
        if ($started.Count -eq 1 -and $started[0].Path -eq $exe) {
            "ASUS PID $ExpectedId -> $($started[0].Id), attempt $attempt"
            break
        }
    }
    if ($started.Count -ne 1 -or $started[0].Path -ne $exe) { throw 'Package activation did not produce one ASUS module' }
    $sdkLog = "$env:ProgramData\ASUS\ARMOURY CRATE Diagnosis\LightingService\AuraSDK.log"
    $newId = $started[0].Id
    $since = $started[0].StartTime.AddSeconds(-1)
    $deadline = [datetime]::UtcNow.AddSeconds(140)
    do {
        Start-Sleep -Seconds 5
        if ($started[0].HasExited) { throw 'Module exited during initialization' }
        foreach ($line in (Get-Content -LiteralPath $sdkLog -Tail 100 -ErrorAction SilentlyContinue)) {
            if ($line -match "^([\d-]+ [\d:]+),\d+ .*-$($newId)_\d+ - \[guidToken::setGUID\] processname .*\\ChromaControl\.Asus\.exe\)" -and
                [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', [cultureinfo]::InvariantCulture) -ge $since) {
                "AuraSDK setGUID confirmed for PID $newId"; exit 0
            }
        }
    } while ([datetime]::UtcNow -lt $deadline)
    "SDK confirmation unavailable for live PID $newId"; exit 2
} catch { "recovery error: $($_.Exception.Message)"; exit 1 }
