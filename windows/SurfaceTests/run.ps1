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
    $project = (Get-Item -LiteralPath (Join-Path $PSScriptRoot 'WanderSurfaceSmoke.csproj')).FullName
    $exe = Join-Path $work 'WanderSurfaceSmoke.exe'
    dotnet build $project -c Release -o $work --nologo
    if ($LASTEXITCODE) { throw 'Window fixture compilation failed.' }
    & $exe $AppPath
    if ($LASTEXITCODE) { throw 'Real-window geometry smoke test failed.' }
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
