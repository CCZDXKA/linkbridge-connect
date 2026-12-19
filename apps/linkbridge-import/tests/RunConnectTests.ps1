$ErrorActionPreference = 'Stop'
$source = Split-Path -Parent $PSScriptRoot
# The isolated Claude profile adds a long MSIX path. Avoid inheriting the full repository path.
$run = Join-Path ([IO.Path]::GetTempPath()) ('lbc-' + [guid]::NewGuid().ToString('N').Substring(0,16))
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
