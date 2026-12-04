$ErrorActionPreference = 'Stop'
$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$refs = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Reference Assemblies\Microsoft\Framework\.NETFramework\v4.8'
$exe = Join-Path ([System.IO.Path]::GetTempPath()) ("wander-route-" + [guid]::NewGuid().ToString() + ".exe")
try {
    & "$framework\csc.exe" /nologo /target:exe "/out:$exe" "/r:$refs\WindowsBase.dll" "/r:$refs\System.Runtime.Serialization.dll" "$PSScriptRoot\..\Source\WanderGeometry.cs" "$PSScriptRoot\..\Source\WanderRoute.cs" "$PSScriptRoot\WanderRouteChecks.cs"
    if ($LASTEXITCODE) {throw 'Wander route suite did not compile.'}
    & $exe "$PSScriptRoot\..\..\mac\Sources\ShibaPeek\Heads\ledge-bounds.json"
    if ($LASTEXITCODE) {throw 'Wander route suite failed.'}
} finally { if (Test-Path $exe) {Remove-Item $exe} }
