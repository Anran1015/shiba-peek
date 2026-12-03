# Run from a disposable Windows user account. The WPF smoke test exercises saved pet settings.
$ErrorActionPreference = 'Stop'
$work = Join-Path ([System.IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
$staged = Join-Path $work 'Shiba Peek'
$verify = Join-Path $work 'verify'
$env:CODEX_HOME = Join-Path $work 'sample-codex'
try {
    dotnet build "$PSScriptRoot/Source/ShibaPeek.csproj" -c Release -o $staged
    if ($LASTEXITCODE) { throw 'Windows pet compilation failed.' }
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
