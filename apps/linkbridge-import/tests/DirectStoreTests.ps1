$ErrorActionPreference = 'Stop'
$source = Split-Path -Parent $PSScriptRoot
$work = Join-Path $source 'dist\store'
$run = Join-Path $work ('direct-test-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($run)
$null = New-Item -ItemType File -Path (Join-Path $run 'fixture-only')
$target = [IO.Directory]::CreateDirectory((Join-Path $run 'target'))
$link = Join-Path $run 'junction'
$null = New-Item -ItemType Junction -Path $link -Target $target.FullName
Push-Location $source
try {
    $exe = Join-Path $run 'DirectStoreTests.exe'
    & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /utf8output /target:exe /platform:anycpu /langversion:5 /codepage:65001 /warnaserror+ /r:System.Security.dll /r:System.Web.Extensions.dll /resource:dist\LinkBridge.Toml.exe,LinkBridge.Toml.exe "/out:$exe" DirectStore.cs tests\DirectStoreTests.cs
    if ($LASTEXITCODE) { throw 'Tests did not build' }
    & $exe
    if ($LASTEXITCODE) { throw 'Direct store tests failed' }
} finally {
    Pop-Location
    if ((Get-Item -LiteralPath $link).LinkType -eq 'Junction') { [IO.Directory]::Delete($link) }
}
