using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace LinkBridgeConnect
{
    internal static class ConnectTests
    {
        const string Fake = "demo-only-no-real-access-000";
        static int checks;
        static Connect ui;
        static string stem, root;
        static void Assert(bool ok,string title) {
            if (!ok) throw new Exception(title);
            Console.WriteLine("PASS " + title);
            checks++;
        }
        static void Reject(Action action,string title) {
            try {action();} catch(InvalidOperationException) {Assert(true,title);return;}
            throw new Exception(title);
        }
        sealed class Handler : HttpMessageHandler {
            internal HttpStatusCode Status=HttpStatusCode.OK;
            internal string Data=File.ReadAllText("test-manifest.json");
            protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage r,CancellationToken token) {
                Assert(r.Method==HttpMethod.Get && r.RequestUri.AbsoluteUri==Models.Url && r.Headers.Authorization.ToString()=="Bearer "+Fake && r.Headers.CacheControl.NoStore==true,"authenticated metadata only");
                return Task.FromResult(new HttpResponseMessage(Status){Content=new StringContent(Data)});
            }
        }
        static async Task Click(string id) {
            await ButtonClick(ui.Find<Button>(id));
        }
        static async Task ButtonClick(Button b) {
            Assert(b.IsEnabled,"enabled action "+b.Name);
            b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            for(int i=0;i<800 && !ui.Find<Grid>("Body").IsEnabled;i++)await Task.Delay(35);
            if(!ui.Find<Grid>("Body").IsEnabled)throw new TimeoutException();
        }
        static void Capture(string name,int w=984,int h=704) {
            var body=(FrameworkElement)ui.View.Content;
            body.Measure(new Size(w,h));body.Arrange(new Rect(0,0,w,h));body.UpdateLayout();
            var bitmap=new RenderTargetBitmap(w,h,96,96,PixelFormats.Pbgra32);
            bitmap.Render(body);
            var png=new PngBitmapEncoder();
            png.Frames.Add(BitmapFrame.Create(bitmap));
            using(var file=File.Create(Path.Combine(root,name+".png")))png.Save(file);
        }
        static string Text(string id) {return ui.Find<TextBlock>(id).Text;}
        static bool Shown(string id) {return ui.Find<FrameworkElement>(id).Visibility==Visibility.Visible;}
        static async Task Scenario() {
            string home=Path.Combine(root,"home"), local=Path.Combine(root,"local");
            var parts=File.ReadAllLines(stem+".quick");
            string code=File.ReadAllText(stem+".fixture-code").Trim(), file=Path.GetFullPath(stem+".lbc");
            var input=QuickImport.Read(parts[0],()=>parts[1]);
            Assert(input.Key==Fake && input.Models.Length==2,"web secret reconstructed in isolation");
            var alt=Package.Read(file,code);
            Assert(alt.Key==Fake && alt.Model==input.Model && alt.Models.Length==2,"encrypted fallback agrees");
            Reject(()=>Package.Read(file,code+"A"),"bad file key refused");
            Reject(()=>input.CheckTime(input.Expires),"expiry boundary");
            bool looked=false;
            Reject(()=>QuickImport.Read("linkbridgecloud://import",delegate{looked=true;return ""; }),"reject unrelated URI");
            Assert(!looked,"unrelated URI did not touch clipboard");
            var handler=new Handler();
            var items=Models.Parse(handler.Data,Fake);
            Assert(items.Count==2 && items.All(x=>x.Levels.SequenceEqual(Package.Levels)),"all supported levels sorted independently");
            Assert((string)items[0].Entry["base_instructions"]=="Synthetic template" &&
                   (string)items[1].Entry["base_instructions"]=="Synthetic test only","mixed instruction formats normalized");
            string first=Models.Select(items,input.Models,input.Model);
            Assert(items[0].Effort=="low" && items[1].Effort=="ultra","per-model web defaults");
            Reject(()=>Models.Select(items.Take(1).ToList(),input.Models,first),"missing model stops whole import");
            items[1].Levels=new[]{"low"};
            Reject(()=>Models.Select(items,input.Models,first),"removed level stops whole import");
            Reject(()=>Models.Parse("{}",Fake),"malformed catalog");
            Reject(()=>Models.Parse(handler.Data.Replace("instructions_template","unknown_template").Replace("base_instructions","unknown_base"),Fake),"missing both instruction formats");
            Reject(()=>Models.Parse(handler.Data.Replace("Synthetic template",Fake),Fake),"reflected key in new template rejected");
            Reject(()=>Models.Parse(handler.Data.Replace("Synthetic",Fake),Fake),"reject reflected keys");
            ui=new Connect(home,local,new Models(handler));
            Assert(Shown("Start") && !Shown("Selection") && !Shown("ApplyBar"),"import is home");
            Capture("home-screen"); Capture("home-small",790,492);
            await ui.Launch(parts[0],()=>"wrong-share");
            Assert(Shown("Start") && Shown("Banner") && !Text("Notice").Contains(Fake),"bad clipboard safe");
            handler.Status=HttpStatusCode.Forbidden;
            ui.Find<PasswordBox>("Key").Password=Fake;
            await Click("Fetch");
            Assert(Shown("Start") && Text("Notice").Contains("权限") && ui.Find<PasswordBox>("Key").Password.Length==0,"permission denial clears input");
            handler.Status=HttpStatusCode.OK;
            ui.Find<PasswordBox>("Key").Password=Fake;
            await Click("Fetch");
            Assert(Shown("Selection") && Text("Count").Contains("2"),"paste and preview");
            await Click("Cancel");
            await ui.Launch(parts[0],()=>parts[1]);
            Assert(Shown("Selection") && !File.Exists(Path.Combine(home,"config.toml")),"web launch cannot auto-apply");
            var lines=ui.Find<StackPanel>("ModelsList");
            Assert(lines.Children.Count==2,"both model rows retained");
            var picks=lines.Children.Cast<Border>().Select(row=>((DockPanel)row.Child).Children.OfType<ComboBox>().Single()).ToArray();
            Assert(picks.Select(x=>x.SelectedItem.ToString()).SequenceEqual(new[]{"low","ultra"}),"UI defaults preserved");
            picks[0].SelectedItem="minimal";
            Assert((string)picks[1].SelectedItem=="ultra","independent UI choices");
            picks[0].SelectedItem="low";
            await Click("Clear");
            Assert(!ui.Find<Button>("Apply").IsEnabled,"cannot import zero models");
            await Click("All");
            ui.Find<TextBox>("Filter").Text="astra";
            Assert(lines.Children.Count==1 && Text("Count").Contains("2"),"filter does not discard hidden selections");
            ui.Find<TextBox>("Filter").Clear();
            ui.Find<TextBox>("Alias").Text="日常编程";
            ui.Find<ComboBox>("Transport").SelectedIndex=0;
            Capture("model-preview");Capture("model-small",790,492);
            await Click("Apply");
            if(!Shown("Done")) throw new Exception("Apply failed "+Text("Notice"));
            Assert(Text("Summary").Contains("2") && Text("Summary").Contains("HTTP"),"both models applied");
            Capture("success");
            await Click("Check");
            Assert(Text("Notice").Contains("匹配") && ui.Find<Button>("Restore").IsEnabled,"state and restore available");
            var vault=new Vault(local);
            var profile=vault.List().Single();
            Assert(profile.Key==Fake && profile.Models.Length==2 && profile.Models.Last().defaultReasoningLevel=="ultra","encrypted profile round trip");
            Assert(!File.ReadAllText(Path.Combine(local,"profiles.v1.dpapi")).Contains(Fake),"no plaintext saved profile");
            await Click("Nav1"); Capture("library");
            var card=(Border)ui.Find<StackPanel>("Profiles").Children[0];
            var actions=((DockPanel)card.Child).Children.OfType<Button>().ToArray();
            await ButtonClick(actions[1]);
            Assert(Text("Notice").Contains("未发送对话"),"connection check");
            await ButtonClick(actions[0]);
            Assert(Shown("Selection") && ui.Find<TextBox>("Alias").Text==profile.Name,"profile switch and refresh");
            var second=new Profile{Key=Fake+"2",Name="test",Models=profile.Models,Model=profile.Model,Transport="http"};
            vault.Save(second);vault.Save(second);
            Assert(vault.List().Count==2,"second key and idempotent save");
            vault.Remove(second);
            Assert(vault.List().Single().Key==Fake,"removal only affects selected connection");
            await ui.OpenCommand("--profiles");
            Assert(Shown("Library"),"profiles launch");
            await Click("New");
            await ui.OpenCommand("--key");
            Assert(Shown("Start"),"manual key launch");
            Assert(new []{"--status","--web","--disable","--profiles","--restore","--file","--key",parts[0]}.All(x=>Program.Accepted(new[]{x})),"manager command allowlist");
            Assert(!Program.Accepted(new string[0]) && !Program.Accepted(new[]{"--key","--web"}) && !Program.Accepted(new[]{"--send"}) &&
                !Program.Accepted(new[]{parts[0]+"?extra"}) && !Program.Accepted(new[]{"linkbridgecloud://import"}),"unknown commands refused");
            var copy=new DirectStore(home,Path.Combine(local,"backups"));
            Assert(copy.IsActive() && copy.CanUndo(),"new process discovers applied configuration");
            copy.Undo();
            Assert(!copy.IsActive() && !File.Exists(Path.Combine(home,"config.toml")),"restore removes newly created config");
            Console.WriteLine(checks+" desktop assertions passed");
        }
        [STAThread] static int Main(string[] args) {
            if(args.Length!=2 || !System.Text.RegularExpressions.Regex.IsMatch(args[1],@"\Afixture-only[-a-z0-9]*\z"))return 2;
            stem=args[0]; root=Path.GetFullPath(args[1]);
            if(Directory.Exists(root))return 3;
            Directory.CreateDirectory(root);
            int result=0;
            var app=new Application{ShutdownMode=ShutdownMode.OnExplicitShutdown};
            app.Startup+=async delegate {
                try {await Scenario();}
                catch(Exception e) {Console.Error.WriteLine(e);result=1;}
                finally {app.Shutdown();}
            };
            app.Run();return result;
        }
    }
}
