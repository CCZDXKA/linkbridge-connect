$ErrorActionPreference = 'Stop'
$source = Split-Path -Parent $PSScriptRoot
$run = Join-Path $source ('dist\qa-' + [guid]::NewGuid().ToString('N'))
& "$source\build.ps1" -TestBuild
$null = New-Item -ItemType Directory -Path $run
Push-Location $run
try {
    node "$PSScriptRoot\Fixture.cjs"
    if ($LASTEXITCODE) { throw 'Cannot generate isolated web fixture' }
    & "$source\dist\ConnectTests.exe" synthetic fixture-only
    if ($LASTEXITCODE) { throw 'Desktop regression suite failed' }
    Write-Output "Isolated test evidence in $run"
} finally { Pop-Location }
