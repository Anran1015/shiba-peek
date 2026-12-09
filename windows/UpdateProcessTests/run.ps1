param([Parameter(Mandatory)][string]$Work)
$ErrorActionPreference = 'Stop'
$old = Join-Path $Work old
$new = Join-Path $Work 'Shiba Peek'
foreach ($build in @(@('1.0.0', $old), @('2.0.0', $new))) {
    dotnet build (Join-Path $PSScriptRoot 'UpdateFixture.csproj') -c Release -o $build[1] "-p:Version=$($build[0])"
    if ($LASTEXITCODE) { throw 'Update-process fixture build failed.' }
}
Get-ChildItem -LiteralPath $new -Filter '*.pdb' | Remove-Item
foreach ($file in 'Heads/rest.png','Games/shiba-fetch.html','Games/desktop-fetch.js','Microsoft.Web.WebView2.Wpf.dll','Microsoft.Web.WebView2.Core.dll') {
    $path = Join-Path $new $file
    [IO.Directory]::CreateDirectory((Split-Path $path)) | Out-Null
    [IO.File]::WriteAllText($path,'new fixture resource')
}
$archive = Join-Path $Work 'Shiba-Peek-Windows.zip'
Compress-Archive -Path $new -DestinationPath $archive
$hash = (Get-FileHash $archive).Hash
foreach ($fail in @($false, $true)) {
    $root = Join-Path $Work "install-$fail"
    $incoming = Join-Path $root 'incoming'
    [IO.Directory]::CreateDirectory($incoming) | Out-Null
    $exe = Join-Path $root 'ShibaPeek.exe'
    Copy-Item (Join-Path $old 'ShibaPeek.exe') $exe
    Copy-Item $archive $incoming
    [IO.File]::WriteAllText((Join-Path $incoming SHA256SUMS.txt), "$hash  Shiba-Peek-Windows.zip")
    [IO.File]::WriteAllText((Join-Path $root 'settings.json'), 'keep')
    if ($fail) { [IO.File]::WriteAllText((Join-Path $root 'simulate-failed-launch'), 'yes') }
    $process = Start-Process -FilePath $exe -WorkingDirectory $root -Wait -PassThru
    if ($process.ExitCode) { throw "Old pet/helper handshake failed ($($process.ExitCode))." }
    $result = Join-Path $root 'result.txt'
    $deadline = [DateTime]::UtcNow.AddSeconds(60)
    while (!(Test-Path $result) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 100 }
    $expected = if ($fail) { '--update-failed 1.0.0' } else { '--update-started 2.0.0' }
    if (!(Test-Path $result) -or [IO.File]::ReadAllText($result) -ne $expected) { throw "Unexpected restart after local update. Expected $expected" }
    if ([IO.File]::ReadAllText((Join-Path $root 'settings.json')) -ne 'keep') { throw 'User settings changed.' }
    $expectedExe = if ($fail) { Join-Path $old ShibaPeek.exe } else { Join-Path $new ShibaPeek.exe }
    if ((Get-FileHash $exe).Hash -ne (Get-FileHash $expectedExe).Hash) { throw 'Binary differs from expected update/rollback result.' }
    if (Get-ChildItem $root -Directory -Filter '.shiba-update-*' -Force) { throw 'Temporary backup was not cleaned up.' }
}
Write-Output 'Windows process replacement, startup handshake, failed launch and rollback passed.'
