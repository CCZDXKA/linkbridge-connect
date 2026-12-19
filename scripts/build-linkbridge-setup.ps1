# SPDX-License-Identifier: AGPL-3.0-only
# Package an already built native Connect executable. No application, registry or installer is run.
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $PortableExe,
    [Parameter(Mandatory)] [string] $OutputDirectory,
    [string] $MakeNSIS = 'makensis.exe'
)
$ErrorActionPreference = 'Stop'
$source = Get-Item -LiteralPath $PortableExe -ErrorAction Stop
if ($source.Name -cnotmatch '^LinkBridge-Connect-([0-9]+\.[0-9]+\.[0-9]+)-win-(x64|arm64)\.exe$') {
    throw 'Expected a versioned Windows Connect executable.'
}
$version = $Matches[1]
$arch = $Matches[2]
if ($source.VersionInfo.ProductName -cne 'LinkBridge Connect' -or
        $source.VersionInfo.FileDescription -cne 'LinkBridge Connect' -or
        $source.VersionInfo.ProductVersion -cne $version) {
    throw 'Unexpected application metadata or version.'
}
$stream = $source.OpenRead()
try {
    $reader = [IO.BinaryReader]::new($stream)
    $stream.Position = 60
    $stream.Position = $reader.ReadUInt32()
    if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne @{x64=0x8664;arm64=0xaa64}[$arch]) {
        throw 'Unexpected application architecture.'
    }
    $stream.Position = 0
    $digest = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash.ToLowerInvariant()
    if ((Get-Content -LiteralPath ($source.FullName+'.sha256') -Raw).Trim() -cne "$digest  $($source.Name)") {
        throw 'Portable executable SHA-256 mismatch.'
    }
    $compiler = (Get-Command -Name $MakeNSIS -CommandType Application -ErrorAction Stop).Source
    $output = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)).FullName
    $path = Join-Path $output $source.Name
    if ((Test-Path -LiteralPath $path) -or (Test-Path -LiteralPath "$path.sha256")) {
        throw 'Choose a clean output folder separate from the portable executable.'
    }
    $template = Join-Path $PSScriptRoot 'installer/windows/LinkBridgeConnect.nsi'
    & $compiler /NOCONFIG /V2 /WX /INPUTCHARSET UTF8 "/DVERSION=$version" "/DARCH=$arch" "/DPORTABLE=$($source.FullName)" "/DSETUP=$path" $template
    if ($LASTEXITCODE) { throw "NSIS compilation failed with code $LASTEXITCODE." }
    $setup = (Get-Item -LiteralPath $path).VersionInfo
    if ($setup.ProductName -cne 'LinkBridge Connect' -or $setup.ProductVersion -cne $version -or
        $setup.FileDescription -cne "LinkBridge Connect Setup ($arch)") {
        throw 'Unexpected installer metadata.'
    }
    $hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText("$path.sha256","$hash  $($source.Name)"+[char]10,[Text.Encoding]::ASCII)
    Write-Output "$hash  $($source.Name)"
} finally {
    $stream.Dispose()
}
