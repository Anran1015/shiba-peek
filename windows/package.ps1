# Run from a disposable Windows user account. The WPF smoke test exercises saved pet settings.
param([string]$ReleaseTag)
$ErrorActionPreference = 'Stop'
if (!$ReleaseTag -and $env:GITHUB_REF_TYPE -eq 'tag') { $ReleaseTag = $env:GITHUB_REF_NAME }
if (!$ReleaseTag) {
    $project = [xml](Get-Content -Raw "$PSScriptRoot/Source/ShibaPeek.csproj")
    $ReleaseTag = 'v' + $project.SelectSingleNode('/Project/PropertyGroup/ShibaProductVersion').InnerText
}
if ($ReleaseTag -cnotmatch '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$') { throw 'Expected a stable vMAJOR.MINOR.PATCH product tag.' }
$productVersion = ([Version]::Parse($ReleaseTag.Substring(1))).ToString(3)
$work = Join-Path ([System.IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
$staged = Join-Path $work 'Shiba Peek'
$verify = Join-Path $work 'verify'
$env:CODEX_HOME = Join-Path $work 'sample-codex'
$env:COPILOT_HOME = Join-Path $work 'sample-copilot'
try {
    dotnet build "$PSScriptRoot/Source/ShibaPeek.csproj" -c Release -o $staged "-p:ShibaProductVersion=$productVersion"
    if ($LASTEXITCODE) { throw 'Windows pet compilation failed.' }
    $endpoint = Join-Path $PSScriptRoot '../telemetry/telemetry-endpoint.txt'
    if (Test-Path $endpoint) { Copy-Item $endpoint -Destination $staged }
    $binary = [System.Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $staged 'ShibaPeek.exe'))
    if ($binary.ProductVersion -cne $productVersion) { throw 'The packaged EXE must identify its release tag.' }
    dotnet build "$PSScriptRoot/ReleaseTests/ReleaseTests.csproj" -c Release -o "$work/release-tests"
    if ($LASTEXITCODE) { throw 'Release reminder tests did not compile.' }
    & "$work/release-tests/ReleaseTests.exe"
    if ($LASTEXITCODE) { throw 'Release reminder tests failed.' }
    & "$PSScriptRoot/UpdateProcessTests/run.ps1" -Work (Join-Path $work 'process-checks')
    dotnet build "$PSScriptRoot/Tests/NapSmoke.csproj" -c Release -o $verify
    if ($LASTEXITCODE) { throw 'WPF smoke test compilation failed.' }
    dotnet build "$PSScriptRoot/GameTests/GameSmoke.csproj" -c Release -o "$work/game-tests"
    if ($LASTEXITCODE) { throw 'Desktop ball-game checks did not compile.' }
    Get-ChildItem $staged -File | Where-Object Extension -In '.pdb','.xml' | Remove-Item
    foreach ($dll in 'Microsoft.Web.WebView2.Wpf.dll','Microsoft.Web.WebView2.Core.dll') {
        if (!(Test-Path (Join-Path $staged $dll))) { throw "Missing game runtime assembly: $dll" }
    }
    if (!(Get-ChildItem $staged -Recurse -Filter WebView2Loader.dll)) { throw 'Missing WebView2 native loader' }
    foreach ($file in 'shiba-fetch.html','desktop-fetch.js') {
        $original = Get-FileHash "$PSScriptRoot/../mac/Sources/ShibaPeek/Games/$file"
        if ((Get-FileHash "$staged/Games/$file").Hash -ne $original.Hash) { throw "Stale shared game: $file" }
    }
    $originalArt = Join-Path $work 'original-heads'
    Move-Item -LiteralPath "$staged/Heads" -Destination $originalArt
    python "$PSScriptRoot/../mac/tools/pack_artwork.py" $originalArt "$staged/Heads"
    if ($LASTEXITCODE) { throw 'Lossless artwork packing failed.' }
    Copy-Item "$PSScriptRoot/README.md" -Destination (Join-Path $staged 'README.md')
    Copy-Item "$PSScriptRoot/APPROVAL-HOOKS.md" -Destination $staged
    $hooks = New-Item -ItemType Directory -Force -Path "$staged/tools"
    Copy-Item "$PSScriptRoot/../mac/tools/shiba_status_hook.py","$PSScriptRoot/../mac/tools/install_hooks.py" -Destination $hooks
    $dist = Join-Path (Split-Path $PSScriptRoot) 'dist'
    New-Item -ItemType Directory -Path $dist -Force | Out-Null
    $zip = Join-Path $dist 'Shiba-Peek-Windows.zip'
    Compress-Archive -Path $staged -DestinationPath $zip -CompressionLevel Optimal -Force
    $unpack = Join-Path $work 'download'
    Expand-Archive -Path $zip -DestinationPath $unpack
    $pet = Join-Path $unpack 'Shiba Peek'
    $failedChecks = @()
    $surfaceTest = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'SurfaceTests/run.ps1')).Path
    pwsh -NoProfile -File $surfaceTest -AppPath (Join-Path $pet 'ShibaPeek.exe')
    if ($LASTEXITCODE) { $failedChecks += 'native window geometry' }
    Copy-Item (Join-Path $verify 'NapSmoke.exe') -Destination $pet
    & (Join-Path $pet 'NapSmoke.exe') $originalArt
    if ($LASTEXITCODE) { $failedChecks += 'WPF menu, artwork and task badge' }
    Copy-Item (Join-Path "$work/game-tests" 'GameSmoke.exe') -Destination $pet
    & (Join-Path $pet 'GameSmoke.exe')
    if ($LASTEXITCODE) { $failedChecks += 'WebView2 desktop pet game' }
    if ($failedChecks.Count) { throw ('Failed package checks: ' + ($failedChecks -join ', ')) }
    (Get-FileHash $zip -Algorithm SHA256).Hash
} finally {
    if (Test-Path $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
