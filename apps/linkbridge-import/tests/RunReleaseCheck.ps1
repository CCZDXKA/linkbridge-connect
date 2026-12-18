param(
    [string]$FixtureDir,
    [ValidateSet('candidate','live','browser')][string]$Prefix = 'candidate'
)
$ErrorActionPreference = 'Stop'
$source = Split-Path -Parent $PSScriptRoot
$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$exe = Join-Path $source 'dist\LinkBridge.Import.exe'
$hash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
if ((Get-Content -LiteralPath "$exe.sha256" -Raw).Trim() -cne "$hash  LinkBridge.Import.exe") {
    throw 'Release payload checksum mismatch'
}
if ($FixtureDir) {
    $FixtureDir = (Resolve-Path -LiteralPath $FixtureDir).Path
}
$evidence = Join-Path $source ('dist\release-check-' + [guid]::NewGuid().ToString('N').Substring(0,12))
$null = New-Item -ItemType Directory -Path $evidence
$driver = Join-Path $evidence 'ReleaseCheck.exe'
Push-Location $evidence
try {
    & "$framework\csc.exe" /nologo /utf8output /langversion:5 /platform:anycpu /codepage:65001 /optimize+ /warnaserror+ /target:exe "/out:$driver" /r:System.Net.Http.dll /r:System.Xaml.dll "/r:$framework\WPF\PresentationCore.dll" "/r:$framework\WPF\PresentationFramework.dll" "/r:$framework\WPF\WindowsBase.dll" "$PSScriptRoot\ReleaseCheck.cs"
    if ($LASTEXITCODE) { throw 'Release driver failed to compile' }
    if ($Prefix -eq 'browser') {
        if (!$FixtureDir) { throw 'Expected isolated web UI fixtures' }
        node "$PSScriptRoot\Fixture.cjs"
        if ($LASTEXITCODE) { throw 'Fixture generator failed' }
        Copy-Item -LiteralPath 'test-manifest.json' -Destination 'example-manifest.json'
        foreach ($file in Get-ChildItem -LiteralPath $FixtureDir -Filter '*.quick' -File) {
            if ($file.BaseName -cnotmatch '^(zh|en)-(1420|390)-(claude|codex)-(keys|dashboard)$') { continue }
            $pair = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
            $stem = "browser-$($file.BaseName)"
            [IO.File]::WriteAllLines("$evidence\$stem.quick",@("linkbridgeconnect://import/v1/$($pair.share)",$pair.clipboard),[Text.Encoding]::ASCII)
            foreach ($ext in 'fixture-code','lbc') {
                Copy-Item -LiteralPath ([IO.Path]::ChangeExtension($file.FullName,$ext)) -Destination "$stem.$ext"
            }
        }
        Write-Output 'Browser desktop matrix with synthetic metadata only'
    } elseif ($FixtureDir) {
        Copy-Item -LiteralPath (Join-Path $FixtureDir 'example-manifest.json') -Destination $evidence
        $samples = @(Get-ChildItem -LiteralPath $FixtureDir -Filter "$Prefix-*.quick" -File)
        if ($samples.Count -ne 8) { throw 'Expected eight synthetic site handoffs' }
        foreach ($sample in $samples) {
            foreach ($ext in 'quick','fixture-code','lbc') {
                Copy-Item -LiteralPath ([IO.Path]::ChangeExtension($sample.FullName,$ext)) -Destination $evidence
            }
        }
        Write-Output 'Browser fixture mode'
    } else {
        foreach ($i in 1..8) {
            $path = Join-Path $evidence "sample-$i"
            $null = New-Item -ItemType Directory -Path $path
            Push-Location $path
            try {
                node "$PSScriptRoot\Fixture.cjs"
                if ($LASTEXITCODE) { throw 'Fixture generator failed' }
                foreach ($ext in 'quick','fixture-code','lbc') {
                    Copy-Item -LiteralPath "synthetic.$ext" -Destination "$evidence\$Prefix-$i.$ext"
                }
                if ($i -eq 1) {
                    $fixture = Get-Content -LiteralPath 'test-manifest.json' -Raw | ConvertFrom-Json
                    foreach ($item in $fixture.models) {
                        $item.supported_reasoning_levels = @($item.supported_reasoning_levels | Where-Object { $_.effort -notin 'none','minimal' })
                    }
                    $text = ConvertTo-Json -InputObject $fixture -Depth 15 -Compress
                    [IO.File]::WriteAllText("$evidence\example-manifest.json",$text,[Text.UTF8Encoding]::new($false))
                }
            } finally { Pop-Location }
        }
        Write-Output 'Locally generated synthetic fixture mode'
    }
    Write-Output "Native SHA256 $hash"
    & $driver $exe $Prefix
    if ($LASTEXITCODE) { throw 'Release smoke test failed' }
} finally {
    Pop-Location
    Write-Output "Evidence $evidence"
}
