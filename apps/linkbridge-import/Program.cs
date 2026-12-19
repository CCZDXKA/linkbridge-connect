using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;

[assembly: System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.8")]
[assembly: AssemblyTitle("LinkBridge Connect")]
[assembly: AssemblyProduct("LinkBridge Connect")]
[assembly: AssemblyCompany("LinkBridge Cloud")]
[assembly: AssemblyVersion("2.1.4.0")]
[assembly: AssemblyFileVersion("2.1.4.0")]
[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]

namespace LinkBridgeConnect
{
    internal static class Program
    {
        internal static bool WindowCommand(string command) {
            switch(command) {
                case "--key":
                case "--file":
                case "--profiles":
                case "--restore":
                case "--restore-claude":
                    return true;
                default: return QuickImport.Accepts(command);
            }
        }

        private static bool RegistrationCommand(string command) {
            return command=="--web" || command=="--enable" || command=="--disable" || command=="--disable-current";
        }

        internal static bool Accepted(string[] args) {
            return args!=null && args.Length==1 && args[0]!=null &&
                (args[0]=="--status" || RegistrationCommand(args[0]) || WindowCommand(args[0]));
        }

        // 仅返回布尔值。导入密钥、文件名和本机路径不得进入输出流。
        private static void WriteStatus(bool web, bool active, bool undo, bool available, bool claude=false, bool undoClaude=false) {
            Func<bool,string> flag=v=>v?"true":"false";
            string extra=claude||undoClaude?",\"claudeActive\":"+flag(claude)+",\"canUndoClaude\":"+flag(undoClaude):"";
            string json="{\"webEnabled\":"+flag(web)+",\"active\":"+flag(active)+",\"canUndo\":"+flag(undo)+",\"available\":"+flag(available)+extra+"}";
            byte[] body=System.Text.Encoding.ASCII.GetBytes(json);
            using (var output=Console.OpenStandardOutput()) { output.Write(body,0,body.Length); output.Flush(); }
        }

        [STAThread]
        public static int Main(string[] args)
        {
            if(!Accepted(args)) return 2;
            string command=args[0];
            try {
#if IMPORT_TESTS
                // 隔离测试版本只用于检查子进程输出。禁止访问注册表和个人目录。
                if(command!="--status")return 2;
                string test=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"status-fixture");
                if(!File.Exists(Path.Combine(test,"fixture-only")))return 3;
                string home=Path.Combine(test,"home");
                string state=Path.Combine(test,"state");
                string local=Path.Combine(test,"local");
                bool enabled=false;
#else
                var marker=Environment.GetEnvironmentVariable("CODEX_PLUS_TEST_SANDBOX");
                bool isolated=!String.IsNullOrWhiteSpace(marker);
                if(isolated && command!="--status")return 2;
                var profile=isolated ? Environment.GetEnvironmentVariable("HOME") : Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                if(isolated && (String.IsNullOrWhiteSpace(profile) ||
                    !Path.GetFullPath(profile).StartsWith(Path.GetFullPath(marker).TrimEnd('\\')+"\\",StringComparison.OrdinalIgnoreCase)))return 3;
                var local=isolated ? Path.Combine(profile,"AppData","Local") : Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                if (String.IsNullOrEmpty(profile)||String.IsNullOrEmpty(local))throw new IOException();
                string home=isolated ? null : Environment.GetEnvironmentVariable("CODEX_HOME");
                if(String.IsNullOrWhiteSpace(home))home=Path.Combine(profile,".codex");
                string state=Path.Combine(local,"LinkBridgeCloud","Connect","state");
                if (RegistrationCommand(command)) {
                    var registration=new Registration();
                    if(command=="--disable")registration.Disable();
                    else if(command=="--disable-current")registration.DisableCurrent();
                    else {
                        registration.Enable();
                        if(!registration.IsEnabled())return 3;
                        if(command=="--web")Connect.Open(Package.Origin+"/dashboard");
                    }
                    return 0;
                }
                bool enabled=!isolated && command=="--status" && new Registration().IsEnabled();
#endif
                if(command=="--status") {
                    var store=new DirectStore(home,Path.Combine(state,"backups"));
                    bool claude=false, undoClaude=false;
                    try { claude=new DirectStore.ClaudeDesktop(local,Path.Combine(state,"backups")).Status(out undoClaude); }
                    catch (Exception) { /* Claude may be unavailable independently of Codex. */ }
                    WriteStatus(enabled,store.IsActive(),store.CanUndo(),true,claude,undoClaude);
                    return 0;
                }
                System.Net.ServicePointManager.SecurityProtocol = System.Net.SecurityProtocolType.SystemDefault;
                return ImportInstance.Run(command,()=>new Connect(home,state,new Models(),local));
            } catch(Exception) {
                if(command=="--status") { WriteStatus(false,false,false,false);return 3; }
                if(RegistrationCommand(command)) return 4;
                MessageBox.Show("无法启动。请检查 Windows 账户、Codex 目录和 .NET Framework 4.8。","LinkBridge Connect",MessageBoxButton.OK,MessageBoxImage.Error);
                return 1;
            }
        }
    }

    internal sealed class Connect
    {
        internal readonly Window View;
        private readonly DirectStore store;
        private readonly Lazy<DirectStore.ClaudeDesktop> desktop;
        private bool claude;
        private readonly Models client;
        private readonly Vault vault;
        private readonly CancellationTokenSource closing=new CancellationTokenSource();
        private List<Choice> models=new List<Choice>();
        private string key,primary,path;
        private int page;
        private bool busy;
        private bool opening;
        internal Func<string> ReadClipboard=Clipboard.GetText;
        private Package incoming;
        private static readonly string[] Titles={"导入配置","我的连接"};
        private static readonly string[] Descriptions={
            "通过密钥或加密配置文件选择模型。也可在主窗口启动网页一键导入。",
            "每个连接对应一把本站密钥，切换前可核对最新的模型列表。"
        };

        internal T Find<T>(string id) where T:FrameworkElement { return (T)View.FindName(id); }
        private Button Btn(string id) {return Find<Button>(id);}
        private void On(string id, Action work) {Btn(id).Click+=delegate { Guard(work); };}
        private void Async(string id, Func<Task> work) {Btn(id).Click+=async delegate { await Run(work); };}
        private void Label(string id,string text) {Find<TextBlock>(id).Text=text;}
        private void Show(string id,bool value) { Find<FrameworkElement>(id).Visibility=value?Visibility.Visible:Visibility.Collapsed; }
        private static Brush Ink(string hex) {return (Brush)new BrushConverter().ConvertFromString(hex);}
        private void Tell(string text,bool error=false) {
            Show("Banner",!String.IsNullOrEmpty(text));
            Find<Border>("Banner").Background=Ink(error?"#FFECE9":"#E7F6EF");
            Find<TextBlock>("Notice").Foreground=Ink(error?"#9B3026":"#155D48");
            Label("Notice",text);
        }
        private void Failure(Exception e) {
            if (e is TaskCanceledException || e is HttpRequestException)
                Tell("未能连到 LinkBridge Cloud。请检查网络后重试。",true);
            else if (e is InvalidOperationException && e.Message.Any(x=>x>='一'&&x<='龥') &&
                     e.Message.Length<190 && !e.Message.Contains("sk-") && (key==null || key.Length<16 || !e.Message.Contains(key)))
                Tell(e.Message,true);
            else Tell("操作未完成。请检查文件权限、应用版本或网络连接。",true);
        }
        private void Guard(Action work) {
            if (busy) return;
            Tell("");
            try { work(); } catch(Exception e) {Failure(e);}
        }
        internal async Task Run(Func<Task> work) {
            if (busy) return;
            Tell(""); busy=true;
            Show("Busy",true); Find<Grid>("Body").IsEnabled=false; Btn("Apply").IsEnabled=false;
            try { await work(); } catch(Exception e) {Failure(e);}
            finally {
                busy=false; Show("Busy",false); Find<Grid>("Body").IsEnabled=true;
                Btn("Apply").IsEnabled=models.Any(x=>x.Selected);
            }
        }
        private bool Confirm(string message) {
            return MessageBox.Show(View,message,"LinkBridge Connect",MessageBoxButton.OKCancel,MessageBoxImage.Question,MessageBoxResult.Cancel)==MessageBoxResult.OK;
        }
        internal Connect(string home,string local,Models client) : this(home,local,client,Path.Combine(local,"desktop")) {}
        internal Connect(string home,string local,Models client,string appData)
        {
            this.client=client;
            this.store=new DirectStore(home,Path.Combine(local,"backups"));
            desktop=new Lazy<DirectStore.ClaudeDesktop>(()=>new DirectStore.ClaudeDesktop(appData,Path.Combine(local,"backups")));
            this.vault=new Vault(local);
            var asm=Assembly.GetExecutingAssembly();
            using (var stream=asm.GetManifestResourceStream("Window.xaml")) View=(Window)XamlReader.Load(stream);
            using (var stream=asm.GetManifestResourceStream("mark.png"))
                Find<Image>("Mark").Source=BitmapFrame.Create(stream,BitmapCreateOptions.None,BitmapCacheOption.OnLoad);
            View.Width=Math.Min(View.Width,SystemParameters.WorkArea.Width);
            View.Height=Math.Min(View.Height,SystemParameters.WorkArea.Height);
            View.Closed+=delegate {closing.Cancel();};
            View.PreviewKeyDown+=KeyDown;
            for(int i=0;i<2;i++) {
                int index=i;
                On("Nav"+i,()=>Navigate(index));
            }
            On("Help",()=>Open(Package.Origin+"/docs/zh-cn/clients/codex/#connect"));
            On("GetCodex",()=>Open("https://openai.com/codex/"));
            On("Keys",()=>Open(Package.Origin+"/keys"));
            On("Usage",()=>Open(Package.Origin+"/usage"));
            On("File",OpenFile);
            Async("Fetch",async delegate {
                var box=Find<PasswordBox>("Key");
                string input=box.Password.Trim(); box.Clear();
                await Load(input,null,null,"http",null,null,Find<ComboBox>("Target").SelectedIndex==1);
            });
            Async("Unlock",async delegate {
                var box=Find<PasswordBox>("Code");
                string value=box.Password; box.Clear();
                await Import(Package.Read(path,value));
            });
            On("All",()=> {
                foreach(var item in models) item.Selected=false;
                foreach(var item in models.Take(Models.Limit)) item.Selected=true;
                Redraw();
                if (models.Count>Models.Limit) Tell("每个连接最多选 64 个模型，已选前 64 个。");
            });
            On("Clear",()=>{foreach(var item in models)item.Selected=false;Redraw();});
            Find<TextBox>("Filter").TextChanged+=delegate{DrawModels();};
            On("Cancel",()=>Navigate(0)); On("Home",()=>View.Close()); On("New",()=>Navigate(0));
            Async("Apply",Apply);
            On("Check",()=>{
                bool undo;
                bool ok=claude?desktop.Value.Status(out undo):store.IsActive();
                Tell(!ok?"当前配置已有变化，请核对供应商或重新导入。":claude?"Claude Desktop 现已选中 LinkBridge Cloud 网关配置。":"当前供应商与模型目录匹配。重启 Codex 后即可使用。",!ok);
            });
            On("RestoreClaude",RestoreClaude);
            On("Restore",Restore);On("Undo",Restore);
            On("Licenses",delegate {
                var panel=new TextBox{IsReadOnly=true,TextWrapping=TextWrapping.Wrap,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Padding=new Thickness(16)};
                using(var source=Assembly.GetExecutingAssembly().GetManifestResourceStream("licenses.txt"))
                using(var reader=new StreamReader(source))panel.Text=reader.ReadToEnd();
                new Window{Title="第三方软件许可",Owner=View,Width=Math.Min(View.ActualWidth,720),Height=Math.Min(View.ActualHeight,560),
                    WindowStartupLocation=WindowStartupLocation.CenterOwner,Content=panel}.ShowDialog();
            });
            Navigate(0);
        }
        private bool Checked(string name) {return Find<CheckBox>(name).IsChecked==true;}
        internal static void Open(string address) {
            if(!new[] {Package.Origin+"/dashboard", Package.Origin+"/keys", Package.Origin+"/usage",
                Package.Origin+"/docs/zh-cn/clients/codex/#connect", "https://openai.com/codex/"}.Contains(address))
                throw new InvalidOperationException("无法识别这个页面。");
            Process.Start(new ProcessStartInfo(address){UseShellExecute=true});
        }
        // 已经在确认、编辑或加载的窗口只前置。只在空闲窗口处理新的网页请求。
        internal async Task ActivateCommand(string command) {
            if (closing.IsCancellationRequested) return;
            if (View.WindowState==WindowState.Minimized) View.WindowState=WindowState.Normal;
            if (System.Windows.Threading.Dispatcher.CurrentDispatcher.HasShutdownStarted) return;
            if (System.Windows.Interop.ComponentDispatcher.IsThreadModal) return;
            View.Activate();
            if (busy || opening || models.Count>0 || path!=null) return;
            using (var password=Find<PasswordBox>("Key").SecurePassword)
                if (password.Length>0) return;
            opening=true;
            try {
                if(command=="--key" || command=="--file" || QuickImport.Accepts(command))Navigate(0);
                await OpenCommand(command);
            }
            finally { opening=false; }
        }
        internal async Task OpenCommand(string command) {
            if(command=="--profiles")Guard(()=>Navigate(1));
            else if(command=="--file")Guard(OpenFile);
            else if(command=="--restore-claude")Guard(RestoreClaude);
            else if(command=="--restore")Guard(delegate {
                if(!store.CanUndo())Tell("暂无可恢复的配置。若导入后配置已更改，请先核对最新文件。",true);
                else Restore();
            });
            else if(command=="--key")Find<PasswordBox>("Key").Focus();
            else if(QuickImport.Accepts(command))await Launch(command,ReadClipboard);
            else throw new InvalidOperationException("无法识别此操作。");
        }
        private void KeyDown(object sender, KeyEventArgs e) {
            if (busy || Keyboard.Modifiers!=ModifierKeys.Control || e.Key!=Key.F || models.Count==0) return;
            e.Handled=true;
            Show("Filter",true);
            var search=Find<TextBox>("Filter");
            search.Focus();search.SelectAll();
        }
        private void OpenFile() {
            var picker=new OpenFileDialog{Filter="LinkBridge Cloud (*.lbc)|*.lbc",CheckFileExists=true,DereferenceLinks=false};
            if(picker.ShowDialog(View)!=true)return;
            Package.CheckPath(picker.FileName);path=picker.FileName;
            Show("FilePane",true);
            Label("FileName",Path.GetFileName(path)+"    ·    粘贴同一次下载的解锁码");
            Find<PasswordBox>("Code").Focus();
            Find<ScrollViewer>("Scroll").ScrollToEnd();
        }
        private void Pane(string show) {
            foreach(var id in new[]{"Start","Selection","Done","Library"})Show(id,id==show);
            Show("ApplyBar",show=="Selection");
            Find<ScrollViewer>("Scroll").ScrollToTop();
        }
        private void Status() {
            bool active=store.IsActive(), undo=store.CanUndo();
            bool other=false,canUndo=false;
            try { other=desktop.Value.Status(out canUndo); }
            catch(Exception) { /* A missing or unavailable Claude directory does not disable Codex. */ }
            Label("State",other?(active?"●  Codex + Claude":"●  Claude Desktop"):active?"●  Codex":"○  尚未接入");
            Btn("Restore").IsEnabled=Btn("Undo").IsEnabled=undo;
            Show("RestoreClaude",canUndo);
        }
        private void Navigate(int index) {
            page=index; Tell("");
            for(int i=0;i<2;i++) {
                Btn("Nav"+i).Background=i==page?Ink("#5140C8"):Brushes.Transparent;
                Btn("Nav"+i).Foreground=i==page?Brushes.White:Ink("#4940B6");
            }
            key=null; incoming=null; path=null; primary=null; claude=false;
            models.Clear();
            foreach(var id in new[]{"ModelsList","Profiles"})Find<StackPanel>(id).Children.Clear();
            Find<PasswordBox>("Key").Clear();Find<PasswordBox>("Code").Clear();Show("FilePane",false);
            Label("Heading",Titles[index]);Label("Intro",Descriptions[index]);
            Pane(new[]{"Start","Library","Tools","Tools","Enhance"}[page]);
            Status();
            if(page==1)DrawLibrary();
        }

        internal Task Launch(string uri,Func<string> readClipboard) {
            return Run(()=>Import(QuickImport.Read(uri,readClipboard)));
        }
        private Task Import(Package package) {
            return Load(package.Key,package.Models,package.Model,package.Transport,null,package,package.Claude);
        }
        internal async Task Load(string value,ModelRow[] selected,string desired,string transport,string name,Package package,bool forClaude=false) {
            var fresh=await client.Fetch(value,closing.Token,forClaude);
            var first=Models.Select(fresh,selected,desired);
            if(package!=null) package.CheckTime(DateTime.UtcNow);
            Navigate(0);
            key=value; primary=first; incoming=package; models=fresh;
            claude=forClaude;
            Find<ComboBox>("Target").SelectedIndex=claude?1:0;
            Pane("Selection");
            Label("Heading",claude?"核对 Claude Desktop 模型":"核对 Codex 模型");
            Label("Intro","api.linkbridgecloud.com  ·  供应商 LinkBridge Cloud  ·  确认应用后写入。");
            Btn("Apply").Content=claude?"应用到 Claude Desktop":"应用到 Codex";
            Show("CodexOptions",!claude);
            Label("Hint",claude?"星号标记模型列表的第一项。可在 Claude Desktop 内切换模型。":"每个模型保留所有可用档位。右侧调整起始强度，星号标记默认模型。");
            Label("Warning",claude?"请先完全退出 Claude Desktop。应用会加密备份原设置，并切换到第三方网关模式。密钥将以明文写入 Claude-3p 的网关档案，请勿分享该文件。":"应用会先备份，更新本机 config.toml 中的模型、供应商和目录设置。密钥以明文写入，请勿分享该文件。");
            Label("Source","可用模型  ·  "+models.Count);
            Find<ComboBox>("Transport").SelectedIndex=transport=="websocket"?1:0;
            if(name==null && !claude) {
                try {
                    var saved=vault.List().FirstOrDefault(x=>x.Key==key);
                    if(saved!=null) name=saved.Name;
                } catch(InvalidOperationException){ Tell("本机连接记录暂时不可用，仍可直接应用。",true); }
            }
            Find<TextBox>("Alias").Text=name??("LinkBridge · "+key.Substring(key.Length-4));
            Find<TextBox>("Filter").Clear();Show("Filter",models.Count>6);
            Redraw();
            if(fresh.Count>Models.Limit) Tell("每次最多 64 个模型。可搜索名称并调整选择。");
        }
        private async Task Apply() {
            if(incoming!=null) incoming.CheckTime(DateTime.UtcNow);
            var selected=models.Where(x=>x.Selected).ToArray();
            if(claude) {
                var preview=await Task.Run(()=>desktop.Value.Prepare(key,primary,selected.Select(x=>x.Name).ToArray()));
                closing.Token.ThrowIfCancellationRequested();
                if(incoming!=null)incoming.CheckTime(DateTime.UtcNow);
                await Task.Run(()=>desktop.Value.Apply(preview));
                Finish(preview.Unchanged,primary+"    ·    "+selected.Length+" 个模型    ·    HTTP");
                return;
            }
            var profile=new Profile{ Key=key,Name=Find<TextBox>("Alias").Text.Trim(),Model=primary,
                Transport=Find<ComboBox>("Transport").SelectedIndex==1?"websocket":"http",
                Models=selected.Select(x=>x.Save()).ToArray() };
            if (profile.Name=="" || profile.Name.Contains(key)) throw new InvalidOperationException("请输入连接名称，不要把密钥作为名称。");
            var catalog=Models.Render(selected,primary,profile.Transport);
            var plan=await Task.Run(()=>store.Preview(profile.Key,profile.Model,profile.Transport,catalog));
            closing.Token.ThrowIfCancellationRequested();
            if(incoming!=null)incoming.CheckTime(DateTime.UtcNow);
            await Task.Run(()=>store.Apply(plan));
            bool saved=false;
            if(Checked("Remember")) {
                try { vault.Save(profile); saved=true; }
                catch (InvalidOperationException) { Tell("已写入 Codex，但无法记住此连接。请检查本机存储权限。",true); }
            }
            Finish(plan.Unchanged,primary+"    ·    "+selected.Length+" 个模型    ·    "+profile.Transport.ToUpperInvariant()+
                (saved?"\n已在当前 Windows 账户下加密记住此连接。":""));
        }
        private void Finish(bool unchanged,string summary) {
            Label("Heading","导入完成");
            Label("Intro",unchanged?"配置已经一致，无需重复写入。":"已保留恢复记录，当前连接可在首页恢复。");
            Label("Success",claude?"✓   已写入 Claude Desktop 配置":"✓   已写入 Codex 配置");
            Label("Restart",claude?"完全退出 Claude Desktop，再重新打开":"完全退出 Codex，再重新打开");
            Label("Next",claude?"进入 Code 或 Cowork 选择模型。此配置只用于桌面端的第三方网关模式。":"新建对话，在输入框旁切换模型和推理强度。已有对话可能沿用之前的选择。");
            Label("Summary",summary);
            key=null;incoming=null;models.Clear();
            Find<StackPanel>("ModelsList").Children.Clear();
            Pane("Done"); Status();
        }
        private void RestoreClaude() {
            bool undo;
            desktop.Value.Status(out undo);
            if(!undo)throw new InvalidOperationException("暂无可恢复的 Claude 配置，或文件已被其他程序改动。");
            if(!Confirm("请先完全退出 Claude Desktop。恢复上次导入前的 Claude 配置？已改动的文件不会被覆盖。"))return;
            desktop.Value.Undo();
            Navigate(0);
            Tell("上次 Claude Desktop 配置已恢复。请重新打开应用。");
        }
        private void Restore() {
            if (!Confirm("恢复上次导入前的 Codex 配置？若之后有人修改过文件，Connect 会停止恢复。保存的连接仍会保留。")) return;
            store.Undo(); Navigate(0);
            Tell("上次配置已恢复。请完全退出再打开 Codex。");
        }
        private static TextBlock TextOf(string value,bool bold=false) {
            return new TextBlock {Text=value,TextWrapping=TextWrapping.Wrap,FontSize=bold?15:13,
                FontWeight=bold?FontWeights.SemiBold:FontWeights.Normal,Foreground=Ink(bold?"#18213D":"#59627C"),
                Margin=new Thickness(0,2,7,2),VerticalAlignment=VerticalAlignment.Center};
        }
        private static Button ActionButton(string caption) {
            return new Button { Content=caption, FontSize=13, Padding=new Thickness(11,8,11,8),Margin=new Thickness(4,2,0,2),VerticalAlignment=VerticalAlignment.Center };
        }
        private static void Right(DockPanel parent,FrameworkElement item) {
            DockPanel.SetDock(item,Dock.Right);parent.Children.Add(item);
        }
        private void Redraw() {
            if (!models.Any(x=>x.Selected && x.Name==primary)) {
                var first=models.FirstOrDefault(x=>x.Selected);
                primary=first==null?null:first.Name;
            }
            int n=models.Count(x=>x.Selected);
            Btn("Apply").IsEnabled=n!=0 && !busy;
            Label("Count",n==0?"请至少选一个模型":"已选 "+n+" 个  ·  "+(claude?"首项 ":"默认 ")+primary);
            DrawModels();
        }
        private void DrawModels() {
            var panel=Find<StackPanel>("ModelsList");
            panel.Children.Clear();
            string filter=Find<TextBox>("Filter").Text.Trim();
            int count=models.Count(x=>x.Selected);
            foreach(var item in models.Where(x=>Matches(x.Name,filter))) {
                var line=new DockPanel{Margin=new Thickness(0,7,0,4)};
                var star=ActionButton(claude?(item.Name==primary?"★ 首项":"置顶"):(item.Name==primary?"★ 默认":"设为默认"));
                star.IsEnabled=item.Selected && item.Name!=primary;
                if(item.Name==primary){star.Foreground=Brushes.White;star.Background=Ink("#5140CC");star.IsEnabled=true;}
                star.Click+=delegate {primary=item.Name;Redraw();};
                Right(line,star);
                if(item.Levels.Length>0) {
                    var select=new ComboBox{ItemsSource=item.Levels,SelectedItem=item.Effort,MinWidth=94,Padding=new Thickness(7,7,7,7),
                        Margin=new Thickness(5,0,4,0),VerticalAlignment=VerticalAlignment.Center,IsEnabled=item.Selected};
                    System.Windows.Automation.AutomationProperties.SetName(select,item.Name+" 起始推理强度");
                    select.SelectionChanged+=delegate { if(select.SelectedItem!=null)item.Effort=(string)select.SelectedItem; };
                    Right(line,select);
                }
                var box=new CheckBox{IsChecked=item.Selected,IsEnabled=item.Selected||count<Models.Limit,
                    Margin=new Thickness(0,3,10,0),VerticalAlignment=VerticalAlignment.Center};
                System.Windows.Automation.AutomationProperties.SetName(box,item.Name);
                box.Click+=delegate {item.Selected=box.IsChecked==true;Redraw();};
                line.Children.Add(box);
                var labels=new StackPanel();
                labels.Children.Add(TextOf(item.Name,true));
                if(!claude)labels.Children.Add(TextOf(
                    (item.Window.HasValue?"上下文 "+item.Window.Value.ToString("N0")+"    ":"")+
                    (item.Levels.Length>0?String.Join(" · ",item.Levels):"模型默认档位")));
                line.Children.Add(labels);
                panel.Children.Add(new Border { Child=line,BorderThickness=new Thickness(0,1,0,0),BorderBrush=Ink("#EAECF3"),Margin=new Thickness(0,4,0,0) });
            }
            if(panel.Children.Count==0)panel.Children.Add(TextOf("没有匹配的模型。"));
        }

        private void DrawLibrary() {
            var box=Find<StackPanel>("Profiles");box.Children.Clear();
            var profiles=vault.List();
            if(profiles.Count==0) {
                box.Children.Add(TextOf("还没有保存的连接。首次导入时勾选「加密记住连接」，就可以从这里切换。"));
                return;
            }
            foreach(var p in profiles) {
                var line=new DockPanel();
                var choose=ActionButton("切换连接");
                choose.Click+=async delegate {await Run(()=>Load(p.Key,p.Models,p.Model,p.Transport,p.Name,null));};
                Right(line,choose);
                var test=ActionButton("检测连接");
                test.Click+=async delegate {
                    await Run(async delegate {
                        var clock=Stopwatch.StartNew();
                        var rows=await client.Fetch(p.Key,closing.Token);
                        Tell("已通过密钥验证，返回 "+rows.Count+" 个可用模型，耗时 "+clock.ElapsedMilliseconds+" 毫秒。未发送对话。");
                    });
                };
                Right(line,test);
                var forget=ActionButton("移除");
                forget.Click+=delegate { Guard(()=> {
                    if(!Confirm("从本机连接列表移除此记录？已应用的 Codex 配置和网站密钥会保留。"))return;
                    vault.Remove(p);DrawLibrary();
                }); };
                Right(line,forget);
                var details=new StackPanel();
                details.Children.Add(TextOf(p.Name,true));
                details.Children.Add(TextOf(p.Model+"   /   "+p.Models.Length+" 个模型"));
                line.Children.Add(details);box.Children.Add(Card(line));
            }
        }
        private Border Card(UIElement line) {
            return new Border {Style=(Style)View.FindResource("Card"),Child=line,Padding=new Thickness(15,11,15,11),Margin=new Thickness(0,0,0,9)};
        }
        private static bool Matches(string value,string term) {
            return (value??"").IndexOf(term,StringComparison.OrdinalIgnoreCase)>=0;
        }
    }
}
