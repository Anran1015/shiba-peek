$ErrorActionPreference = 'Stop'
$project = (Get-Item -LiteralPath (Join-Path $PSScriptRoot 'WanderRouteChecks.csproj')).FullName
$bounds = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '../../mac/Sources/ShibaPeek/Heads/ledge-bounds.json')).FullName
$work = Join-Path ([System.IO.Path]::GetTempPath()) ('shiba-route-test-' + [Guid]::NewGuid().ToString('N'))
try {
    dotnet build $project -c Release -o $work --nologo
    if ($LASTEXITCODE) { throw 'Wander route suite did not compile.' }
    & (Join-Path $work 'WanderRouteChecks.exe') $bounds
    if ($LASTEXITCODE) { throw 'Wander route suite failed.' }
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
