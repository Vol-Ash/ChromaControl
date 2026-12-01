param([Parameter(Mandatory)][string]$OutputExe)
$ErrorActionPreference='Stop'
$exe=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputExe)
if(Test-Path -LiteralPath $exe){throw 'Choose a new output file'}
$zip=Join-Path ([IO.Path]::GetTempPath()) ('ChromaPatch-'+[guid]::NewGuid()+'.zip')
try {
    & "$PSScriptRoot\BuildPackage.ps1" -OutputZip $zip
    & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /platform:x64 /target:winexe /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /reference:System.IO.Compression.dll /reference:System.IO.Compression.FileSystem.dll "/resource:$zip,Patch.zip" "/out:$exe" "$PSScriptRoot\PatchSetup.cs"
    if($LASTEXITCODE){throw 'Setup build failed'}
    $check=Start-Process -FilePath $exe -ArgumentList '--check' -WindowStyle Hidden -Wait -PassThru
    if($check.ExitCode){throw 'Embedded payload status check failed'}
} finally {if(Test-Path -LiteralPath $zip){Remove-Item -LiteralPath $zip}}
