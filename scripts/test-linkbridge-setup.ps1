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
# The fake parent keeps the installed payload open until the real installer
# signals preparation. Its path is accepted only by the TEST_ROOT build.
$helper = @'
using System;
using System.IO;
using System.Threading;
using System.Diagnostics;
class FixtureParent {
    static int Main(string[] args) {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        int pid = Process.GetCurrentProcess().Id;
        using (var hold = File.OpenRead(args[0]))
        using (var ready = new EventWaitHandle(false, EventResetMode.ManualReset,
                   @"Local\LinkBridgeCloud-Connect-Update-" + pid)) {
            File.WriteAllText(Path.Combine(dir, "parent-" + pid), "ready");
            if (!ready.WaitOne(30000)) return 1;
            Thread.Sleep(400);
        }
        return 0;
    }
}
'@
$source = Join-Path $root 'parent.cs'
[IO.File]::WriteAllText($source, $helper, [Text.Encoding]::UTF8)
$compilerCS = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $compilerCS /nologo /target:winexe "/out:$root\parent.exe" $source
if ($LASTEXITCODE) { throw 'Cannot build the isolated test parent.' }
function Invoke-UpdateFixture([string] $exe, [string] $owner, [switch] $FailStart) {
    $ini = Join-Path $root 'registry.ini'
    $prefs = ([IO.File]::ReadAllText($ini) -split '\[Update\]')[0]
    $failure = [int][bool]$FailStart
    [IO.File]::WriteAllText($ini, $prefs + "[Update]`r`nOwner=$owner`r`nFailStart=$failure`r`n", [Text.Encoding]::Unicode)
    $info = [Diagnostics.ProcessStartInfo]::new("$root\parent.exe", ('"'+$binary+'"'))
    $info.UseShellExecute = $false
    $info.WindowStyle = 'Hidden'
    $info.WorkingDirectory = $root
    $p = [Diagnostics.Process]::Start($info)
    try {
        for ($n=0; $n -lt 100 -and !(Test-Path -LiteralPath "$root\parent-$($p.Id)"); $n++) { Start-Sleep -Milliseconds 50 }
        if (!(Test-Path -LiteralPath "$root\parent-$($p.Id)")) { throw 'Test parent failed to start.' }
        Invoke-SetupFixture $exe "/LBCUPDATE=$($p.Id)" -ExpectFailure:$FailStart
        if (!$p.WaitForExit(1000) -or $p.ExitCode -ne 0) { throw 'No successful update handoff.' }
        foreach ($f in @("$binary.old","$remove.old","$binary.new","$remove.new")) {
            if (Test-Path -LiteralPath $f) { throw "Update left temporary files: $f" }
        }
    } finally { $p.Dispose() }
}
$update = Build-SetupFixture '1.2.0' $arch
Invoke-SetupFixture $update '/LBCUPDATE=0' -ExpectFailure
Assert-InstalledFixture '1.1.0'
Invoke-UpdateFixture $update 'LinkBridgeCloud.Connect/1.1.0' -FailStart
Assert-InstalledFixture '1.1.0'
if (!(Select-String -LiteralPath "$root\registry.ini" -SimpleMatch 'DisplayVersion=1.1.0' -Quiet)) { throw 'Rollback changed the installation record.' }
Write-Output 'PASS update rejects stale parent and restores both installed files on launch failure'
Invoke-UpdateFixture $update 'LinkBridgeCloud.Connect/1.1.0'
Assert-InstalledFixture '1.2.0'
if (!(Select-String -LiteralPath "$root\registry.ini" -SimpleMatch 'Owner=LinkBridgeCloud.Connect/1.2.0' -Quiet)) { throw 'Owned association not migrated.' }
Invoke-UpdateFixture (Build-SetupFixture '1.3.0' $arch) 'foreign'
Assert-InstalledFixture '1.3.0'
if (!(Select-String -LiteralPath "$root\registry.ini" -SimpleMatch 'Owner=foreign' -Quiet)) { throw 'Foreign association modified.' }
Invoke-UpdateFixture (Build-SetupFixture '1.4.0' $arch) ''
Assert-InstalledFixture '1.4.0'
if (!(Select-String -LiteralPath "$root\registry.ini" -Pattern '^Owner=$' -Quiet)) { throw 'Disabled import was re-enabled.' }
Write-Output 'PASS update handshake, process exit, same install directory, association preferences'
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
Copy-Item -LiteralPath $remove -Destination "$root\uninstall-next.exe"
Invoke-SetupFixture "$root\uninstall-next.exe" "_?=$install"
if ([IO.File]::ReadAllText($links[1]) -ne 'existing desktop file') { throw 'Overwrote a pre-existing shortcut.' }
Write-Output 'PASS pre-existing desktop shortcut preserved'
