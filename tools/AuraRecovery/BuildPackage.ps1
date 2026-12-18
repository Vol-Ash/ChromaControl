param([Parameter(Mandatory)][string]$OutputZip)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..\..").Path
$target=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputZip)
if(Test-Path -LiteralPath $target){throw 'Choose a new output file'}
$stage=Join-Path ([IO.Path]::GetTempPath()) ('ChromaAsusPackage-'+[guid]::NewGuid())
$toolDir=Join-Path $stage 'tools\AuraRecovery'
try {
    [void][IO.Directory]::CreateDirectory($toolDir)
    $bin=Join-Path $toolDir bin
    & "$PSScriptRoot\BuildProvider.ps1" -OutputDirectory $bin
    & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:x64 "/out:$bin\AuraRecovery.exe" "$PSScriptRoot\AuraRecovery.cs"
    if($LASTEXITCODE){throw 'Monitor compilation failed'}
    foreach($name in 'AuraRecovery.cs','Manage.ps1','Recover.ps1','ManageDramHalIfeo.ps1','BuildProvider.ps1','BuildPackage.ps1','BuildSetup.ps1','PatchSetup.cs','README.md','baseline-014'){
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $toolDir -Recurse
    }
    foreach($proj in 'ChromaControl.Providers.Asus','ChromaControl.Security','ChromaControl.Hosting'){
        $dst=Join-Path $stage "src\$proj"
        [void][IO.Directory]::CreateDirectory($dst)
        Copy-Item "$root\src\$proj\*.cs" $dst
    }
    Copy-Item "$root\LICENSE.txt" $stage
    Copy-Item "$PSScriptRoot\README.md" $stage
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory($stage,$target)
} finally {
    if((Test-Path -LiteralPath $stage) -and [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($stage)) -eq [IO.Path]::GetTempPath().TrimEnd('\')){
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
