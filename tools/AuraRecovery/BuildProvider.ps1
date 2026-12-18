param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
$pkg=Get-AppxPackage ChromaControl
if($pkg.PackageFullName -ne 'ChromaControl_0.1.4.0_x64__s9a324077yex8'){throw 'Requires Chroma Control 0.1.4 x64'}
if(Test-Path -LiteralPath $OutputDirectory){throw 'Build into a new directory'}
$stock=Join-Path $pkg.InstallLocation ChromaControl.Asus
[void][IO.Directory]::CreateDirectory($OutputDirectory)
Add-Type -Path "$PSHOME\Microsoft.CodeAnalysis.dll","$PSHOME\Microsoft.CodeAnalysis.CSharp.dll"

function Emit-Assembly([string]$asmName, [string]$srcDir, [string[]]$excludeRefs) {
    $refs=foreach($file in (Get-ChildItem "$stock\*.dll")){
        if($file.Name -in $excludeRefs){continue}
        try {$null=[Reflection.AssemblyName]::GetAssemblyName($file.FullName)}catch{continue}
        [Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile($file.FullName)
    }
    $trees=@(foreach($file in (Get-ChildItem -LiteralPath $srcDir -File -Filter '*.cs')){
        [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText([IO.File]::ReadAllText($file.FullName))
    })
    $trees += [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText('[assembly: System.Reflection.AssemblyVersion("0.1.4.0")]')
    $options=[Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new([Microsoft.CodeAnalysis.OutputKind]::DynamicallyLinkedLibrary)
    $options=$options.WithDeterministic($true)
    $build=[Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create($asmName,[Microsoft.CodeAnalysis.SyntaxTree[]]$trees,[Microsoft.CodeAnalysis.MetadataReference[]]$refs,$options)
    $path=Join-Path $OutputDirectory "$asmName.dll"
    $stream=[IO.File]::Create($path)
    try{$result=$build.Emit($stream)}finally{$stream.Dispose()}
    if(!$result.Success){throw ("Build $asmName failed:`n" + ($result.Diagnostics -join [Environment]::NewLine))}
}

$srcRoot = Resolve-Path "$PSScriptRoot\..\..\src"
Emit-Assembly 'ChromaControl.Security'       (Join-Path $srcRoot 'ChromaControl.Security')       @('ChromaControl.Security.dll')
Emit-Assembly 'ChromaControl.Hosting'        (Join-Path $srcRoot 'ChromaControl.Hosting')        @('ChromaControl.Hosting.dll')
Emit-Assembly 'ChromaControl.Providers.Asus' (Join-Path $srcRoot 'ChromaControl.Providers.Asus') @('ChromaControl.Providers.Asus.dll')
