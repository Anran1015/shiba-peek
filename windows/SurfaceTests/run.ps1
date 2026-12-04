# Windows desktop session, .NET Framework 4.8 targeting pack.
# Pass -AppPath to reuse the release binary already built by the package job.
param([string]$AppPath)
$ErrorActionPreference = 'Stop'
$work = Join-Path ([System.IO.Path]::GetTempPath()) ('shiba-window-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
    if (!$AppPath) {
        $product = Join-Path $work 'product'
        dotnet build "$PSScriptRoot/../Source/ShibaPeek.csproj" -c Release -o $product
        if ($LASTEXITCODE) { throw 'Application compilation failed.' }
        $AppPath = Join-Path $product 'ShibaPeek.exe'
    }
    $AppPath = (Resolve-Path -LiteralPath $AppPath).Path
    $refs = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Reference Assemblies/Microsoft/Framework/.NETFramework/v4.8'
    $csc = Join-Path $env:SystemRoot 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
    $exe = Join-Path $work 'WanderSurfaceSmoke.exe'
    $libraries = 'mscorlib','System','System.Core','WindowsBase','PresentationCore','PresentationFramework','System.Xaml','System.Windows.Forms','System.Drawing' |
        ForEach-Object { '/reference:' + (Join-Path $refs ($_ + '.dll')) }
    & $csc /nologo /noconfig /nostdlib+ /target:exe /platform:anycpu "/out:$exe" "/win32manifest:$PSScriptRoot/../Source/app.manifest" @libraries "$PSScriptRoot/SurfaceSmoke.cs"
    if ($LASTEXITCODE) { throw 'Window fixture compilation failed.' }
    & $exe $AppPath
    if ($LASTEXITCODE) { throw 'Real-window geometry smoke test failed.' }
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
