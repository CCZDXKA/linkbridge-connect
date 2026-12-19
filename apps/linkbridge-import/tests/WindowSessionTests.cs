#if WINDOW_TESTS
using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace LinkBridgeConnect
{
    // 独立测试程序。在单独桌面模拟网页导入，不打开用户窗口或系统剪贴板。
    internal sealed class WindowSessionTests : HttpMessageHandler
    {

        private static void Mark(string name) {File.WriteAllText(name,"1");}
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage req,CancellationToken token) {
            if(req.Method!=HttpMethod.Get || req.Headers.Authorization.ToString()!="Bearer demo-only-no-real-access-000")
                throw new InvalidOperationException();
            bool claude=req.RequestUri.AbsoluteUri==Models.ClaudeUrl;
            if(!claude && req.RequestUri.AbsoluteUri!=Models.Url)throw new InvalidOperationException();
            File.AppendAllText("requests",claude?"C":"G");
            while(!File.Exists("resume"))await Task.Delay(30,token);
            return new HttpResponseMessage(HttpStatusCode.OK) {
                Content=new StringContent(File.ReadAllText(claude?"desktop-models.json":"test-manifest.json"))
            };
        }

        private static Connect Create() {
            var dir=Environment.CurrentDirectory;
            var ui=new Connect(Path.Combine(dir,"home"),Path.Combine(dir,"state"),new Models(new WindowSessionTests()));
            ui.ReadClipboard=()=>File.ReadAllText("clip");
            ui.View.Loaded+=delegate{Mark(Process.GetCurrentProcess().Id+".window");};
            var timer=new DispatcherTimer {Interval=TimeSpan.FromMilliseconds(50)};
            timer.Tick+=delegate {
                if(File.Exists("close")) {timer.Stop();ui.View.Close();return;}
                if(File.Exists("cancel") && !File.Exists("cancelled")) {
                    ui.Find<Button>("Cancel").RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    Mark("cancelled");
                }
                if(ui.Find<TextBlock>("Notice").Text.Contains("剪贴板") && !File.Exists("mismatch")) {
                    ui.View.WindowState=WindowState.Minimized;
                    Mark("mismatch");
                }
                if(ui.Find<FrameworkElement>("Selection").Visibility==Visibility.Visible) {
                    string target=ui.Find<ComboBox>("Target").SelectedIndex==1?"claude":"codex";
                    if(ui.View.WindowState==WindowState.Normal && !File.Exists(target))Mark(target);
                }
            };
            timer.Start();
            return ui;
        }

        [STAThread]
        private static int Main(string[] args) {
            if(args.Length!=1 || !File.Exists("fixture-only"))return 3;
            if(args[0]=="--name") {Console.Write(ImportInstance.Name);return 0;}
            if(args[0]=="--check") {
                foreach(string item in new[]{"--enable","--disable-current","--disable","--web","--status"})
                    if(!Program.Accepted(new[]{item}) || Program.WindowCommand(item) ||
                        Program.Accepted(new[]{item,"--key"}))return 4;
                return 0;
            }
            if(!QuickImport.Accepts(args[0]) && args[0]!="--key" && args[0]!="--profiles")return 2;
            return ImportInstance.Run(args[0],Create);
        }
    }
}
#endif
