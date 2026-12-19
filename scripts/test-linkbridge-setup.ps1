# SPDX-License-Identifier: AGPL-3.0-only
# Compile the real NSIS wizard with HKCU/shortcut destinations redirected to a new
# isolated folder. The simulated app is inert data. It must never be executed.
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $TestDirectory,
    [string] $MakeNSIS = 'makensis.exe'
)
$ErrorActionPreference = 'Stop'
$compiler = (Get-Command $MakeNSIS -CommandType Application -ErrorAction Stop).Source
$template = Join-Path $PSScriptRoot 'installer/windows/LinkBridgeConnect.nsi'
$arch = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
if ($arch -notin 'x64','arm64') { throw 'Run this test on Windows x64 or ARM64.' }
$root = (New-Item -ItemType Directory -Path (Join-Path $TestDirectory ('setup-' + [Guid]::NewGuid().ToString('N')))).FullName
Write-Output "Test folder $root"
[IO.File]::WriteAllText("$root\registry.ini", '', [Text.Encoding]::Unicode)
function Build-SetupFixture([string] $version, [string] $cpu) {
    $fixture = Join-Path $root "fixture-$version-$cpu"
    [IO.File]::WriteAllText($fixture, "inert $version", [Text.Encoding]::ASCII)
    & $compiler /NOCONFIG /V2 /WX /INPUTCHARSET UTF8 "/DTEST_ROOT=$root" "/DVERSION=$version" "/DARCH=$cpu" "/DPORTABLE=$fixture" "/DSETUP=$fixture.exe" $template
    if ($LASTEXITCODE) { throw 'Cannot compile test wizard.' }
    return "$fixture.exe"
}
function Invoke-SetupFixture([string] $exe, [string] $options, [switch] $ExpectFailure) {
    if (-not $exe.StartsWith("$root\",[StringComparison]::OrdinalIgnoreCase)) { throw 'Not a test executable.' }
    $info = [Diagnostics.ProcessStartInfo]::new($exe, "/S $options")
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.WindowStyle = 'Hidden'
    $info.WorkingDirectory = $root
    $info.Environment['TMP'] = $root
    $info.Environment['TEMP'] = $root
    $p = [Diagnostics.Process]::Start($info)
    try {
        if (-not $p.WaitForExit(60000)) { throw 'Test wizard timed out.' }
        if (($p.ExitCode -ne 0) -ne [bool]$ExpectFailure) { throw "$exe exited with $($p.ExitCode)" }
    } finally { $p.Dispose() }
}
function Assert-InstalledFixture([string] $version) {
    if ([IO.File]::ReadAllText($binary) -ne "inert $version") { throw 'Installed payload changed.' }
    if (-not (Test-Path -LiteralPath $remove)) { throw 'Missing uninstaller.' }
    foreach ($link in $links) {
        if (-not (Test-Path -LiteralPath $link)) { throw 'Missing shortcut.' }
        if ((New-Object -ComObject WScript.Shell).CreateShortcut($link).TargetPath -ne $binary) { throw 'Shortcut points at another application.' }
    }
}
$first = Build-SetupFixture '1.0.0' $arch
$next = Build-SetupFixture '1.1.0' $arch
$other = Build-SetupFixture '1.1.0' $(if ($arch -eq 'arm64') { 'x64' } else { 'arm64' })
$install = Join-Path $root '测试安装\Connect Tools'
$binary = Join-Path $install 'LinkBridge Connect.exe'
$remove = Join-Path $install 'Uninstall LinkBridge Connect.exe'
$links = @("$root\menu\LinkBridge Connect.lnk","$root\desktop\LinkBridge Connect.lnk")
$reserved = [IO.Directory]::CreateDirectory("$root\occupied")
$untouched = Join-Path $reserved.FullName 'LinkBridge Connect.exe'
[IO.File]::WriteAllText($untouched,'unrelated')
Invoke-SetupFixture $first "/D=$reserved" -ExpectFailure
if (-not (Select-String -LiteralPath "$root\registry.ini" -SimpleMatch 'Reason=Conflict' -Quiet)) { throw 'Expected filename conflict.' }
if ([IO.File]::ReadAllText($untouched) -ne 'unrelated') { throw 'Overwrote a previous file.' }
Invoke-SetupFixture $other "/D=$install" -ExpectFailure
if (-not (Select-String -LiteralPath "$root\registry.ini" -SimpleMatch 'Reason=WrongArch' -Quiet)) { throw 'Missing architecture check.' }
if (Test-Path -LiteralPath $binary) { throw 'Wrong architecture accepted.' }
Write-Output 'PASS architecture and occupied directory'
Invoke-SetupFixture $first "/D=$install"
Assert-InstalledFixture '1.0.0'
Write-Output 'PASS custom directory, menu and desktop shortcuts'
$keep = Join-Path $install 'user-document.txt'
[IO.File]::WriteAllText($keep, 'preserve')
$lock = [IO.File]::OpenRead($binary)
try { Invoke-SetupFixture $next '' -ExpectFailure } finally { $lock.Dispose() }
Assert-InstalledFixture '1.0.0'
Invoke-SetupFixture $next ''
Assert-InstalledFixture '1.1.0'
Invoke-SetupFixture $first '' -ExpectFailure
if (-not (Select-String -LiteralPath "$root\registry.ini" -SimpleMatch 'Reason=Newer' -Quiet)) { throw 'Expected downgrade refusal.' }
Assert-InstalledFixture '1.1.0'
Write-Output 'PASS file in use, upgrade, installation path reuse and downgrade refusal'
# NSIS normally starts a second copy from TEMP. Launch that copy directly to
# wait for its exit code without locking the original uninstaller.
Copy-Item -LiteralPath $remove -Destination "$root\uninstall-copy.exe"
Invoke-SetupFixture "$root\uninstall-copy.exe" "_?=$install"
foreach ($f in @($binary,$remove)+$links) {
    if (Test-Path -LiteralPath $f) { throw "Unexpected leftover $f" }
}
if ([IO.File]::ReadAllText($keep) -ne 'preserve') { throw 'Uninstall touched user files.' }
Write-Output 'PASS uninstall retained unrelated data'
[IO.File]::WriteAllText($links[1], 'existing desktop file')
Invoke-SetupFixture $next "/D=$install"
Invoke-SetupFixture "$root\uninstall-copy.exe" "_?=$install"
if ([IO.File]::ReadAllText($links[1]) -ne 'existing desktop file') { throw 'Overwrote a pre-existing shortcut.' }
Write-Output 'PASS pre-existing desktop shortcut preserved'
