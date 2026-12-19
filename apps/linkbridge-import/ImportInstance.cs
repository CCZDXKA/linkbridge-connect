using Microsoft.Win32.SafeHandles;
using System;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Windows;

namespace LinkBridgeConnect
{
    // 一个用户、一个登录会话、一个版本仅有一个导入窗口。主程序和协议处理器
    // 的安装位置不同，双方只接受同一发行版的这两份可执行文件。
    internal static class ImportInstance
    {
        private const int MaxCommand=256;
        private static readonly string Self=Assembly.GetExecutingAssembly().Location;
        private static readonly string Version=Assembly.GetExecutingAssembly().GetName().Version.ToString(3);
        private static readonly int Session=Process.GetCurrentProcess().SessionId;
        private static readonly SecurityIdentifier User=WindowsIdentity.GetCurrent().User;
#if WINDOW_TESTS
        private static readonly string Root=Environment.CurrentDirectory;
#else
        private static readonly string Root=Path.Combine(Environment.GetFolderPath(
            Environment.SpecialFolder.LocalApplicationData),"LinkBridgeCloud","Connect");
#endif
        internal static readonly string Name="LinkBridgeCloud.Connect.Import."+User.Value+"."+Session+"."+Version
#if WINDOW_TESTS
            +".test."+Path.GetFileName(Root)
#endif
            ;

        [DllImport("kernel32.dll")]
        private static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe,out int pid);
        [DllImport("kernel32.dll")]
        private static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe,out int pid);
        [DllImport("advapi32.dll",SetLastError=true)]
        private static extern bool OpenProcessToken(IntPtr process,int access,out SafeAccessTokenHandle token);
        [DllImport("user32.dll")]
        private static extern bool AllowSetForegroundWindow(int pid);

        private static bool TrustedPeer(SafePipeHandle pipe,bool server,out int pid)
        {
            if (!(server ? GetNamedPipeServerProcessId(pipe,out pid) : GetNamedPipeClientProcessId(pipe,out pid)))return false;
            using (var peer=Process.GetProcessById(pid)) {
                SafeAccessTokenHandle token;
                if (peer.SessionId!=Session || !OpenProcessToken(peer.Handle,8,out token))return false;
                using (token)
                using (var identity=new WindowsIdentity(token.DangerousGetHandle()))
                    if (!User.Equals(identity.User))return false;
                var module=peer.MainModule;
                if(module==null)return false;
                string image=module.FileName;
                if(!String.Equals(image,Self,StringComparison.OrdinalIgnoreCase)) {
                    var expected=new[]{Path.Combine(Root,Version,"LinkBridge.Import.exe"),
                        Path.Combine(Root,"runtime",Version,"LinkBridge.Import.exe")};
                    if(!expected.Contains(image,StringComparer.OrdinalIgnoreCase))return false;
                }
                using (var current=File.OpenRead(Self))
                using (var other=File.OpenRead(image))
                using (var hash=SHA256.Create())
                    return current.Length==other.Length && hash.ComputeHash(current).SequenceEqual(hash.ComputeHash(other))
                        && !peer.HasExited;
            }
        }

        // 命名管道本身就是单实例锁。读到的只有白名单窗口动作或协议链接，
        // 不传输剪贴板内容、解锁码或密钥。客户端在发出任何内容前先核实服务端。
        private static NamedPipeServerStream Listen()
        {
            var acl=new PipeSecurity();
            acl.SetAccessRuleProtection(true,false);
            acl.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.NetworkSid,null),
                PipeAccessRights.FullControl,AccessControlType.Deny));
            acl.AddAccessRule(new PipeAccessRule(User,PipeAccessRights.FullControl,AccessControlType.Allow));
            try {
                return new NamedPipeServerStream(Name,PipeDirection.InOut,1,PipeTransmissionMode.Message,
                    PipeOptions.Asynchronous,MaxCommand,MaxCommand,acl);
            } catch(IOException) { return null; }
              catch(UnauthorizedAccessException) { return null; }
        }

        private static bool Forward(string command)
        {
            using(var pipe=new NamedPipeClientStream(".",Name,PipeDirection.InOut,PipeOptions.Asynchronous,
                TokenImpersonationLevel.Identification)) {
                pipe.Connect(2500);
                int pid;
                if(!TrustedPeer(pipe.SafePipeHandle,true,out pid))return false;
                AllowSetForegroundWindow(pid);
                byte[] data=Encoding.ASCII.GetBytes(command);
                pipe.Write(data,0,data.Length);
                var reply=pipe.ReadAsync(data,0,1);
                return reply.Wait(5000) && reply.Result==1 && data[0]==1;
            }
        }

        private static void Receive(NamedPipeServerStream pipe,Connect screen)
        {
            while(true) {
                try {
                    pipe.WaitForConnection();
                    int pid;
                    if(!TrustedPeer(pipe.SafePipeHandle,false,out pid))continue;
                    byte[] data=new byte[MaxCommand];
                    var read=pipe.ReadAsync(data,0,data.Length);
                    if(!read.Wait(2000) || read.Result==0 || !pipe.IsMessageComplete)continue;
                    string command=Encoding.ASCII.GetString(data,0,read.Result);
                    if(!Program.WindowCommand(command))continue;
                    var dispatcher=screen.View.Dispatcher;
                    if(dispatcher.HasShutdownStarted)break;
                    dispatcher.BeginInvoke(new Action(async delegate {await screen.ActivateCommand(command);}));
                    pipe.WriteByte(1);
                    pipe.WaitForPipeDrain();
                } catch(ObjectDisposedException) { break; }
                  catch(IOException) { /* 对端已退出，继续服务下一次激活。 */ }
                  catch(InvalidOperationException) { /* 读取进程信息时对端已退出。 */ }
                  catch(System.ComponentModel.Win32Exception) { /* 无法确认进程身份，拒收。 */ }
                  catch(ArgumentException) { /* 进程已退出。 */ }
                  catch(AggregateException) { /* 异步读取被中断。 */ }
                finally {
                    // 客户端可能提前断开。Broken 状态仍需 Disconnect 才能重新监听。
                    try { pipe.Disconnect(); }
                    catch(InvalidOperationException) { }
                    catch(IOException) { }
                }
            }
        }

        internal static int Run(string command,Func<Connect> create)
        {
            if(!Program.WindowCommand(command) || command.Length>MaxCommand)return 2;
            using(var pipe=Listen()) {
                if(pipe==null) {
                    try {return Forward(command)?0:1;}
                    catch(Exception) {return 1;}
                }
                var app=new Application();
                var screen=create();
                screen.View.Loaded+=async delegate {
                    var receiver=new Thread(()=>Receive(pipe,screen)){IsBackground=true};
                    receiver.Start();
                    await screen.ActivateCommand(command);
                };
                return app.Run(screen.View);
            }
        }
    }
}
