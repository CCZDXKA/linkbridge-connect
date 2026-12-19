# SPDX-License-Identifier: AGPL-3.0-only
# Smoke-test the downloaded release on an ephemeral hosted CI machine only.
[CmdletBinding()]
param(
    [ValidateRange(10,150)] [int] $TimeoutSeconds = 90,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')] [string] $PayloadSha256
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (!$IsWindows -or $env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'Use a fresh hosted Windows runner'
}
$project = Split-Path -Parent $PSScriptRoot
$cpu = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
if ($cpu -notin 'arm64','x64') { throw 'Expected ARM64 or x64' }
$binary = (Resolve-Path "$project/dist/windows/LinkBridge-Connect-2.1.4-win-$cpu.exe").Path
$root = Join-Path $env:RUNNER_TEMP ('connect-' + [guid]::NewGuid().ToString('N'))
$profileDir = Join-Path $root 'home'
$local = Join-Path $profileDir 'AppData\Local'
$roaming = Join-Path $profileDir 'AppData\Roaming'
$web = Join-Path $root 'webview'
$codex = Join-Path $profileDir '.codex'
$paths = @{
    HOME = $profileDir
    USERPROFILE = $profileDir
    CODEX_PLUS_TEST_SANDBOX = $root
    LOCALAPPDATA = $local
    APPDATA = $roaming
    WEBVIEW2_USER_DATA_FOLDER = $web
    CODEX_HOME = $codex
    CODEX_SQLITE_HOME = $codex
    CODEX_PLUS_STATE_DIR = (Join-Path $root 'state')
    TMP = (Join-Path $root 'temp')
    TEMP = (Join-Path $root 'temp')
}
foreach ($path in $paths.Values) { $null = [IO.Directory]::CreateDirectory($path) }
$paths['WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS'] = '--no-first-run --disable-sync --disable-background-networking'
$payload = Join-Path $local 'LinkBridgeCloud\Connect\runtime\2.1.4\LinkBridge.Import.exe'
$extensions = Join-Path $roaming 'LinkBridge Connect\bundled_extensions'
$app = Start-Process -FilePath $binary -Environment $paths -WorkingDirectory $root -PassThru -WindowStyle Hidden
try {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($timer.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        $app.Refresh()
        if ($app.HasExited) { throw "Application exited early with code $($app.ExitCode)" }
        if ((Test-Path -LiteralPath $payload -PathType Leaf) -and $app.MainWindowHandle -ne 0 -and
            (Get-ChildItem -LiteralPath $web -Force | Measure-Object).Count -gt 0) { break }
        Start-Sleep -Milliseconds 500
    }
    if ($app.MainWindowHandle -eq 0 -or $app.HasExited) { throw 'No running main window' }
    if (!(Test-Path -LiteralPath $payload -PathType Leaf)) { throw 'Home page did not request the native status' }
    if ((Get-FileHash -LiteralPath $payload).Hash -ne $PayloadSha256) { throw 'Unexpected payload hash' }
    if (!(Get-ChildItem -LiteralPath $web -Force | Measure-Object).Count) { throw 'WebView profile missing' }
    $bundled = @('agent-pet','image-overlay','linkbridge-connect','proxy-request-status','typing-effects')
    foreach ($name in $bundled) {
        foreach ($file in 'main.js','codexpp.json') {
            if ((Get-FileHash "$extensions/$name/$file").Hash -ne (Get-FileHash "$project/assets/extensions/$name/$file").Hash) {
                throw "Unexpected extension content in $name"
            }
        }
    }
    if ((Test-Path "$codex/config.toml") -or (Test-Path "$codex/auth.json")) { throw 'Auto-wrote a configuration' }
    $reportFile = Join-Path $root 'native-smoke.json'
    [ordered]@{
        outcome = 'passed'
        windowFound = $true
        webViewFound = $true
        codexConfigUntouched = $true
        binarySha256 = (Get-FileHash -LiteralPath $binary).Hash
        payloadSha256 = $PayloadSha256
        bundled = $bundled
    } | ConvertTo-Json | Set-Content -LiteralPath $reportFile -Encoding utf8NoBOM
    Write-Output $reportFile
} finally {
    if (!$app.HasExited) { $null = $app.CloseMainWindow() }
    $app.Dispose()
}
