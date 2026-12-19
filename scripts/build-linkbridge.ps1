# SPDX-License-Identifier: AGPL-3.0-only
# Build the LinkBridge Cloud Windows distribution without publishing to any remote.
param([switch]$Offline, [switch]$ReuseFrontend, [switch]$ReuseImport)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$cpu = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
$arch = switch ($cpu) {
    'x64' { 'x86_64-pc-windows-msvc' }
    'arm64' { 'aarch64-pc-windows-msvc' }
    default { throw "Unsupported architecture: $cpu" }
}
$priorOpt = $env:CARGO_PROFILE_RELEASE_OPT_LEVEL
$priorOffline = $env:CARGO_NET_OFFLINE
$priorFlags = $env:CARGO_ENCODED_RUSTFLAGS
Push-Location $root
try {
    if (-not [Environment]::Is64BitOperatingSystem -or (rustc.exe -vV) -notcontains "host: $arch") {
        throw 'Native Windows MSVC Rust toolchain required.'
    }
    $app = 'apps/codex-plus-manager'
    $version = (Get-Content "$app/src-tauri/tauri.conf.json" -Encoding UTF8 -Raw | ConvertFrom-Json).version
    if ($version -ne '2.1.5') { throw 'Check the release version and download URLs.' }
    if ($Offline) { $env:CARGO_NET_OFFLINE = 'true' }
    if (-not $ReuseImport) { & "$root/apps/linkbridge-import/build.ps1" }
    $payload = "$root/apps/linkbridge-import/dist/LinkBridge.Import.exe"
    $sha = (Get-FileHash -LiteralPath $payload -Algorithm SHA256).Hash.ToLowerInvariant()
    if ((Get-Content -LiteralPath "$payload.sha256" -Raw).Trim() -cne "$sha  LinkBridge.Import.exe") {
        throw 'Native import component did not match its checksum.'
    }
    if (-not $ReuseFrontend) {
        Push-Location $app
        try {
            $flags = @('ci','--ignore-scripts','--no-fund','--no-audit')
            if ($Offline) { $flags += '--offline' }
            & npm.cmd @flags
            if ($LASTEXITCODE) { throw 'npm ci failed' }
            & npm.cmd run check
            if ($LASTEXITCODE) { throw 'Frontend typecheck failed' }
            & npm.cmd run vite:build
            if ($LASTEXITCODE) { throw 'Frontend build failed' }
        } finally { Pop-Location }
    }
    if (-not (Test-Path -LiteralPath "$app/dist/index.html")) { throw 'Missing manager frontend' }
    $env:CARGO_PROFILE_RELEASE_OPT_LEVEL='1'
    # With --target, Cargo applies these flags to target crates, not host proc macros.
    # Remap compiler file!() references so release diagnostics omit the builder's profile.
    $flags = @('-C','target-feature=+crt-static')
    if ($env:USERPROFILE) { $flags += "--remap-path-prefix=$env:USERPROFILE=/build" }
    $env:CARGO_ENCODED_RUSTFLAGS = $flags -join [char]31
    & cargo.exe build --release --locked --target $arch -p codex-plus-manager --bin codex-plus-plus
    if ($LASTEXITCODE) { throw 'Manager compilation failed' }
    $target = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $root 'target' }
    $dir = [IO.Directory]::CreateDirectory((Join-Path $root 'dist/windows')).FullName
    $name = "LinkBridge-Connect-$version-win-$cpu.exe"
    Copy-Item -LiteralPath "$target/$arch/release/codex-plus-plus.exe" -Destination "$dir/$name"
    $digest=(Get-FileHash -Algorithm SHA256 -LiteralPath "$dir/$name").Hash.ToLowerInvariant()
    [IO.File]::WriteAllText("$dir/$name.sha256", "$digest  $name`n", [Text.Encoding]::ASCII)
    $path = "$dir/$name"
    $bytes = [IO.File]::ReadAllBytes($path)
    $machine = [BitConverter]::ToUInt16($bytes, [BitConverter]::ToInt32($bytes,60) + 4)
    if ($machine -ne @{x64=0x8664;arm64=0xAA64}[$cpu]) { throw 'PE architecture mismatch' }
    $zip = [IO.Path]::ChangeExtension($path,'.zip')
    Compress-Archive -LiteralPath $path -DestinationPath $zip -CompressionLevel Optimal -Force
    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        if ($archive.Entries.Count -ne 1 -or $archive.Entries[0].FullName -cne $name) { throw 'ZIP contents mismatch' }
        $stream = $archive.Entries[0].Open()
        try {
            if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash.ToLowerInvariant() -cne $digest) { throw 'ZIP payload mismatch' }
        } finally { $stream.Dispose() }
    } finally { $archive.Dispose() }
    $zipHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText("$zip.sha256","$zipHash  $([IO.Path]::GetFileName($zip))`n",[Text.Encoding]::ASCII)
    Write-Output "$digest  $name"
} finally {
    $env:CARGO_PROFILE_RELEASE_OPT_LEVEL = $priorOpt
    $env:CARGO_ENCODED_RUSTFLAGS = $priorFlags
    $env:CARGO_NET_OFFLINE = $priorOffline
    Pop-Location
}
