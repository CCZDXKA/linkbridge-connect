$ErrorActionPreference='Stop'
$dist = Join-Path $PSScriptRoot 'dist'
$target = Join-Path $dist 'toml-target'
$null = [IO.Directory]::CreateDirectory($dist)
$cargo = (Get-Command cargo.exe -CommandType Application | Select-Object -First 1).Source
$hostLine = & rustc.exe -vV | Where-Object { $_ -like 'host: *' }
if ($LASTEXITCODE -or $hostLine -notmatch '^host: (x86_64|aarch64)-pc-windows-msvc$') { throw 'Native Windows MSVC Rust required' }
$triple = $hostLine.Substring(6)
$originalFlags = $env:RUSTFLAGS
$encodedFlags = $env:CARGO_ENCODED_RUSTFLAGS
Push-Location (Join-Path $PSScriptRoot 'toml')
try {
    # Target-only flags prevent the static CRT option from affecting host build scripts.
    $flags = @('-C','target-feature=+crt-static')
    if ($env:USERPROFILE) { $flags += "--remap-path-prefix=$env:USERPROFILE=/build" }
    $env:CARGO_ENCODED_RUSTFLAGS = $flags -join [char]31
    & $cargo build --release --locked --target $triple --target-dir $target
    if ($LASTEXITCODE) { throw 'Failed to build the TOML transformer' }
    Copy-Item -LiteralPath "$target\$triple\release\linkbridge-toml.exe" -Destination "$dist\LinkBridge.Toml.exe"
} finally {
    $env:RUSTFLAGS = $originalFlags
    $env:CARGO_ENCODED_RUSTFLAGS = $encodedFlags
    Pop-Location
}
