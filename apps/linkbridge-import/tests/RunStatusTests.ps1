$ErrorActionPreference = 'Stop'
$source = Split-Path -Parent $PSScriptRoot
& "$source\build.ps1" -StatusTestBuild -ReuseToml
$temp = Join-Path $source ("dist\status-" + [guid]::NewGuid().ToString('N'))
$fixture = Join-Path $temp 'status-fixture'
$null = New-Item -ItemType Directory -Path $fixture -Force
$null = New-Item -ItemType File -Path "$fixture\fixture-only"
Copy-Item -LiteralPath "$source\dist\StatusTests.exe" -Destination $temp
$checks = @(
    @{ command = '--status'; status = 0; expected = '{"webEnabled":false,"active":false,"canUndo":false,"available":true}' },
    @{ command = '--unknown'; status = 2; expected = '' },
    @{ command = '--status --web'; status = 2; expected = '' },
    @{ command = 'linkbridgeconnect://import/v1/notvalid'; status = 2; expected = '' },
    @{ command = ''; status = 2; expected = '' }
)
foreach ($case in $checks) {
    $options = [Diagnostics.ProcessStartInfo]::new("$temp\StatusTests.exe", $case.command)
    $options.UseShellExecute = $false
    $options.RedirectStandardOutput = $true
    $options.RedirectStandardError = $true
    $options.CreateNoWindow = $true
    $process = [Diagnostics.Process]::Start($options)
    try {
        if (-not $process.WaitForExit(10000)) { $process.Kill(); throw 'timeout' }
        $actual = $process.StandardOutput.ReadToEnd()
        if ($actual -cne $case.expected -or $process.ExitCode -ne $case.status -or $process.StandardError.ReadToEnd().Length -gt 0) {
            throw "Unexpected status response to $($case.command). Code $($process.ExitCode), stdout bytes $($actual.Length)"
        }
    } finally { $process.Dispose() }
}
if ((Get-ChildItem -LiteralPath $fixture -Force).Count -ne 1) { throw 'Status must not write state.' }
Write-Output "PASS $($checks.Count) headless import process tests"

