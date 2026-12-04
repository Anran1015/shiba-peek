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
try {
    dotnet build "$PSScriptRoot/Source/ShibaPeek.csproj" -c Release -o $staged "-p:ShibaProductVersion=$productVersion"
    if ($LASTEXITCODE) { throw 'Windows pet compilation failed.' }
    $binary = [System.Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $staged 'ShibaPeek.exe'))
    if ($binary.ProductVersion -cne $productVersion) { throw 'The packaged EXE must identify its release tag.' }
    dotnet build "$PSScriptRoot/ReleaseTests/ReleaseTests.csproj" -c Release -o "$work/release-tests"
    if ($LASTEXITCODE) { throw 'Release reminder tests did not compile.' }
    & "$work/release-tests/ReleaseTests.exe"
    if ($LASTEXITCODE) { throw 'Release reminder tests failed.' }
    dotnet build "$PSScriptRoot/Tests/NapSmoke.csproj" -c Release -o $verify
    if ($LASTEXITCODE) { throw 'WPF smoke test compilation failed.' }
    Get-ChildItem $staged -File | Where-Object Name -NotIn 'ShibaPeek.exe','ShibaPeek.exe.config' | Remove-Item
    python "$PSScriptRoot/../mac/tools/pack_artwork.py" "$PSScriptRoot/Heads" "$staged/Heads"
    if ($LASTEXITCODE) { throw 'Lossless artwork packing failed.' }
    Copy-Item "$PSScriptRoot/README.md" -Destination (Join-Path $staged 'README.md')
    $dist = Join-Path (Split-Path $PSScriptRoot) 'dist'
    New-Item -ItemType Directory -Path $dist -Force | Out-Null
    $zip = Join-Path $dist 'Shiba-Peek-Windows.zip'
    Compress-Archive -Path $staged -DestinationPath $zip -CompressionLevel Optimal -Force
    $unpack = Join-Path $work 'download'
    Expand-Archive -Path $zip -DestinationPath $unpack
    $pet = Join-Path $unpack 'Shiba Peek'
    Copy-Item (Join-Path $verify 'NapSmoke.exe') -Destination $pet
    & (Join-Path $pet 'NapSmoke.exe') "$PSScriptRoot/Heads"
    if ($LASTEXITCODE) { throw 'WPF menu, artwork or task badge check failed.' }
    (Get-FileHash $zip -Algorithm SHA256).Hash
} finally {
    if (Test-Path $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
