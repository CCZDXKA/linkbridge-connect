$ErrorActionPreference='Stop'
$source=Split-Path -Parent $PSScriptRoot
& "$source\build.ps1" -WindowTestBuild -ReuseToml
$dir=Join-Path $source ('dist\window-'+[guid]::NewGuid().ToString('N'))
$binary="$source\dist\WindowSessionTests.exe"
$version=([Reflection.AssemblyName]::GetAssemblyName($binary)).Version.ToString(3)
$protocol="$dir\$version\LinkBridge.Import.exe"
$runtime="$dir\runtime\$version\LinkBridge.Import.exe"
foreach($path in $protocol,$runtime) {
    $null=New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
    Copy-Item -LiteralPath $binary -Destination $path
}
if(!('ImportTestDesktop' -as [type])){
Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
public sealed class ImportTestDesktop : IDisposable {
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    struct SI {
        public int size;
        public string reserved,desktop,title;
        public int x,y,cx,cy,cols,rows,fg,flags;
        public short show,length;
        public IntPtr data,input,output,error;
    }
    struct PI {public IntPtr process,thread; public int pid,tid;}
    [DllImport("user32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern IntPtr CreateDesktopW(string name,IntPtr device,IntPtr mode,int flags,int access,IntPtr security);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern bool CreateProcessW(string exe,StringBuilder cmd,IntPtr a,IntPtr b,bool inherit,int flags,
        IntPtr env,string cwd,ref SI si,out PI pi);
    readonly string name="LinkBridgeTest"+Guid.NewGuid().ToString("N");
    readonly IntPtr desktop;
    public ImportTestDesktop() {
        desktop=CreateDesktopW(name,IntPtr.Zero,IntPtr.Zero,0,0x01ff,IntPtr.Zero);
        if(desktop==IntPtr.Zero)throw new Win32Exception();
    }
    public Process Start(string exe,string cmd,string cwd) {
        SI si=new SI {size=Marshal.SizeOf<SI>(),desktop=name};
        PI pi;
        if(!CreateProcessW(exe,new StringBuilder("\""+exe+"\" "+cmd),IntPtr.Zero,IntPtr.Zero,false,
            0x08000000,IntPtr.Zero,cwd,ref si,out pi))throw new Win32Exception();
        try {var proc=Process.GetProcessById(pi.pid);var handle=proc.Handle;return proc;}
        finally {CloseHandle(pi.process);CloseHandle(pi.thread);}
    }
    public void Dispose(){CloseDesktop(desktop);}
}
'@
}
function Start-IsolatedWindow([string]$command,[string]$exe=$protocol) {
    $child=$desktop.Start($exe,$command,$dir)
    $children.Add($child)
    return $child
}
function Wait-WindowMarker([string]$file) {
    foreach($n in 1..180) {
        if($primary.HasExited){throw "Primary exited $($primary.ExitCode) while waiting for $file"}
        if(Test-Path -LiteralPath $file){return}
        Start-Sleep -Milliseconds 75
    }
    throw "Missing marker $file"
}
function Assert-Forwarded($process) {
    if(!$process.WaitForExit(8000) -or $process.ExitCode -ne 0){throw "Activation failed $($process.ExitCode)"}
    if(@(Get-ChildItem -Filter '*.window').Count -ne 1){throw 'Duplicate import window'}
}
$children=[Collections.Generic.List[Diagnostics.Process]]::new()
$desktop=[ImportTestDesktop]::new()
Push-Location $dir
try {
    $null=New-Item -ItemType File 'fixture-only'
    node "$PSScriptRoot\Fixture.cjs"
    if($LASTEXITCODE){throw 'Fixture generation failed'}
    & $runtime '--check'
    if($LASTEXITCODE){throw 'Registration actions must stay headless and not be forwarded'}
    $gpt=Get-Content synthetic.quick
    $claude=Get-Content desktop.quick
    # A process squatting on the pipe name must never receive URL data.
    $name=& $runtime '--name'
    $impostor=[IO.Pipes.NamedPipeServerStream]::new($name,[IO.Pipes.PipeDirection]::InOut,1,
        [IO.Pipes.PipeTransmissionMode]::Byte,[IO.Pipes.PipeOptions]::Asynchronous)
    try {
        $client=Start-IsolatedWindow $gpt[0]
        if(!$impostor.WaitForConnectionAsync().Wait(6000)){throw 'No connection to test pipe'}
        if(!$client.WaitForExit(6000) -or $client.ExitCode -ne 1 -or $impostor.ReadByte() -ne -1){throw 'Foreign server was trusted'}
    } finally { $impostor.Dispose() }
    Write-Output 'PASS unrelated process gets no protocol data'
    # The first import has a mismatched clipboard. Rapid subsequent launches must reuse it.
    [IO.File]::WriteAllText("$dir\clip",$gpt[1])
    $primary=Start-IsolatedWindow $claude[0]
    Wait-WindowMarker "$($primary.Id).window"
    Wait-WindowMarker 'mismatch'
    $others=foreach($n in 1..3){Start-IsolatedWindow $claude[0]}
    foreach($child in $others){Assert-Forwarded $child}
    Write-Output 'PASS four launches, one visible import window on isolated desktop'
    [IO.File]::WriteAllText("$dir\clip",$claude[1])
    Assert-Forwarded (Start-IsolatedWindow $claude[0])
    Wait-WindowMarker 'requests'
    # While loading a Claude preview, a Codex import or manager action cannot replace it.
    [IO.File]::WriteAllText("$dir\clip",$gpt[1])
    Assert-Forwarded (Start-IsolatedWindow $gpt[0])
    Assert-Forwarded (Start-IsolatedWindow '--profiles' $runtime)
    $null=New-Item -ItemType File 'resume'
    Wait-WindowMarker 'claude'
    Assert-Forwarded (Start-IsolatedWindow $gpt[0])
    Assert-Forwarded (Start-IsolatedWindow '--key' $runtime)
    Start-Sleep -Milliseconds 300
    if([IO.File]::ReadAllText("$dir\requests") -ne 'C' -or (Test-Path 'codex')){throw 'Lost active Claude preview'}
    Write-Output 'PASS retry after mismatch restores minimized window, retains busy and pending Claude import'
    $null=New-Item -ItemType File 'cancel'
    Wait-WindowMarker 'cancelled'
    Assert-Forwarded (Start-IsolatedWindow $gpt[0])
    Wait-WindowMarker 'codex'
    if([IO.File]::ReadAllText("$dir\requests") -ne 'CG'){throw 'Wrong requests'}
    $null=New-Item -ItemType File 'close'
    if(!$primary.WaitForExit(8000) -or $primary.ExitCode -ne 0){throw 'Primary did not close cleanly'}
    if(Test-Path "$dir\home\config.toml"){throw 'Unexpected configuration write'}
    Write-Output 'PASS fresh Codex preview after cancel, closed cleanly without application'
} finally {
    foreach($child in $children){
        if(!$child.HasExited){$child.Kill();$child.WaitForExit()}
        $child.Dispose()
    }
    $desktop.Dispose()
    Pop-Location
}
