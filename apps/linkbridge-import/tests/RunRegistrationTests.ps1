$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$source = Join-Path (Split-Path -Parent $PSScriptRoot) 'Registration.cs'
$id = [guid]::NewGuid().ToString('N')
$run = Join-Path (Split-Path -Parent $PSScriptRoot) ('dist\registration-test-' + $id)
$subkey = 'Software\LinkBridgeCloudTest-' + $id
$registry = 'Registry::HKEY_CURRENT_USER\' + $subkey
if (Test-Path -LiteralPath $registry) { throw 'Unexpected existing test key' }
$null = New-Item -ItemType Directory -Path $run
$junction = Join-Path $run 'junction'
try {
    $null = New-Item -ItemType File -Path (Join-Path $run ($id + '.fixture'))
    $null = New-Item -ItemType Directory -Path (Join-Path $run 'link-target')
    $null = New-Item -ItemType Junction -Path $junction -Target (Join-Path $run 'link-target')
    $target = Join-Path $run 'hard-linked\LinkBridgeCloud\Connect\2.1.4'
    $null = New-Item -ItemType Directory -Path $target -Force
    $ordinary = New-Item -ItemType File -Path (Join-Path $run 'hard-link-target')
    $null = New-Item -ItemType HardLink -Path (Join-Path $target 'LinkBridge.Import.exe') -Target $ordinary.FullName
    $options = @('/nologo', '/platform:anycpu', '/langversion:5', '/codepage:65001', '/warnaserror+')
    # Compile the release branch without running it. Only the isolated test variant executes.
    & $compiler @options /target:library "/out:$run\RegistrationLibrary.dll" $source
    if ($LASTEXITCODE -ne 0) { throw 'Production registration compile failed' }
    $exe = Join-Path $run 'RegistrationTests.exe'
    & $compiler @options /target:exe /define:REGISTRATION_TESTS "/out:$exe" $source (Join-Path $PSScriptRoot 'RegistrationTests.cs')
    if ($LASTEXITCODE -ne 0) { throw 'Registration test compile failed' }
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($subkey)
    try { $key.SetValue('Fixture', $id) } finally { $key.Dispose() }
    & $exe $id
    if ($LASTEXITCODE -ne 0) { throw 'Registration tests failed' }
}
finally {
    if (Test-Path -LiteralPath $registry) {
        $item = Get-Item -LiteralPath $registry
        if ($item.Name -ne ('HKEY_CURRENT_USER\Software\LinkBridgeCloudTest-' + $id) -or $item.GetValue('Fixture') -ne $id) {
            throw 'Unexpected registry test root, refusing cleanup'
        }
        $item.Dispose()
        Remove-Item -LiteralPath $registry -Recurse -Force
        if (Test-Path -LiteralPath $registry) { throw 'Registry fixture cleanup failed' }
        Write-Output 'PASS: isolated registry fixture removed'
    }
    if ((Test-Path -LiteralPath $junction) -and ((Get-Item -LiteralPath $junction).LinkType -eq 'Junction')) {
        [IO.Directory]::Delete($junction)
    }
    Write-Output "Retained isolated fixture at $run"
}
