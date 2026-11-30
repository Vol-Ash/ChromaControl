param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
$pkg=Get-AppxPackage ChromaControl
if($pkg.PackageFullName -ne 'ChromaControl_0.1.4.0_x64__s9a324077yex8'){throw 'Requires Chroma Control 0.1.4 x64'}
if(Test-Path -LiteralPath $OutputDirectory){throw 'Build into a new directory'}
$stock=Join-Path $pkg.InstallLocation ChromaControl.Asus
[void][IO.Directory]::CreateDirectory($OutputDirectory)
Add-Type -Path "$PSHOME\Microsoft.CodeAnalysis.dll","$PSHOME\Microsoft.CodeAnalysis.CSharp.dll"
$refs=foreach($file in (Get-ChildItem "$stock\*.dll")){
    try {$null=[Reflection.AssemblyName]::GetAssemblyName($file.FullName)}catch{continue}
    if($file.Name -notlike 'ChromaControl.Providers.Asus.dll'){
        [Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile($file.FullName)
    }
}
$trees=foreach($file in (Get-ChildItem "$PSScriptRoot\..\..\src\ChromaControl.Providers.Asus\*.cs")){
    [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText([IO.File]::ReadAllText($file.FullName))
}
$trees += [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText('[assembly: System.Reflection.AssemblyVersion("0.1.4.0")]')
$options=[Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new([Microsoft.CodeAnalysis.OutputKind]::DynamicallyLinkedLibrary)
$options=$options.WithDeterministic($true)
$build=[Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create('ChromaControl.Providers.Asus',[Microsoft.CodeAnalysis.SyntaxTree[]]$trees,[Microsoft.CodeAnalysis.MetadataReference[]]$refs,$options)
$path=Join-Path $OutputDirectory 'ChromaControl.Providers.Asus.dll'

$stream=[IO.File]::Create($path)
try{$result=$build.Emit($stream)}finally{$stream.Dispose()}
if(!$result.Success){throw ($result.Diagnostics -join [Environment]::NewLine)}
