param([switch]$TestBuild, [switch]$ReuseToml, [switch]$StatusTestBuild, [switch]$WindowTestBuild)
$ErrorActionPreference = 'Stop'
$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
Push-Location $PSScriptRoot
try {
    if (-not (Test-Path -LiteralPath dist)) { $null = New-Item -ItemType Directory dist }
    if (-not $ReuseToml) { & "$PSScriptRoot\build-toml.ps1" }
    $image = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'mark.png'))
    $output = [IO.BinaryWriter]::new([IO.File]::Create((Join-Path $PSScriptRoot 'dist\mark.ico')))
    try {
        $output.Write([byte[]](0,0,1,0,1,0,64,64,0,0,1,0,32,0))
        $output.Write([int]$image.Length)
        $output.Write([int]22)
        $output.Write($image)
    } finally { $output.Dispose() }
    $opts = @('/nologo','/utf8output','/langversion:5','/platform:anycpu','/codepage:65001','/optimize+','/warnaserror+',
        '/resource:THIRD-PARTY-NOTICES.txt,licenses.txt','/resource:dist\LinkBridge.Toml.exe,LinkBridge.Toml.exe',
        '/r:System.Net.Http.dll','/r:System.Security.dll','/r:System.Web.Extensions.dll','/r:System.Xaml.dll',
        "/r:$framework\WPF\PresentationCore.dll","/r:$framework\WPF\PresentationFramework.dll","/r:$framework\WPF\WindowsBase.dll",
        '/win32manifest:app.manifest','/win32icon:dist\mark.ico','/resource:mark.png,mark.png','/resource:Window.xaml,Window.xaml',
        'Program.cs','ImportInstance.cs','Package.cs','DirectStore.cs','ClaudeDesktop.cs','Registration.cs','QuickImport.cs','Models.cs','Vault.cs')
    if ($TestBuild) {
        & "$framework\csc.exe" /target:exe /out:dist\ConnectTests.exe /main:LinkBridgeConnect.ConnectTests @opts tests\ConnectTests.cs
    } elseif ($StatusTestBuild) {
        & "$framework\csc.exe" /target:winexe /define:IMPORT_TESTS /out:dist\StatusTests.exe @opts
    } elseif ($WindowTestBuild) {
        & "$framework\csc.exe" /target:exe /define:WINDOW_TESTS /out:dist\WindowSessionTests.exe /main:LinkBridgeConnect.WindowSessionTests @opts tests\WindowSessionTests.cs
    } else {
        $name = 'LinkBridge.Import.exe'
        & "$framework\csc.exe" /target:winexe "/out:dist\$name" @opts
    }
    if ($LASTEXITCODE) { throw 'Build failed' }
    if (-not ($TestBuild -or $StatusTestBuild -or $WindowTestBuild)) {
        $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath "dist\$name").Hash.ToLowerInvariant()
        [IO.File]::WriteAllText((Join-Path $PSScriptRoot "dist\$name.sha256"), "$hash  $name`n", [Text.Encoding]::ASCII)
        Write-Output "$hash  $name"
    }
} finally { Pop-Location }
