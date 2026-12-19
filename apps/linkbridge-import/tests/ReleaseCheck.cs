using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Net;
using System.Net.Http;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Security.Cryptography;

// Exercise the packaged EXE, without registering its protocol or using real credentials.
class ReleaseCheck {
    const string Fake="demo-only-no-real-access-000";
    static Assembly app;
    static BindingFlags flags=BindingFlags.Public|BindingFlags.NonPublic|BindingFlags.Instance|BindingFlags.Static;
    static Type Part(string name){return app.GetType("LinkBridgeConnect."+name,true);}
    static object New(string name,params object[] args){return Activator.CreateInstance(Part(name),flags,null,args,null);}
    static object Invoke(object obj,string name,params object[] args){
        return (obj as Type??obj.GetType()).GetMethod(name,flags).Invoke(obj is Type?null:obj,args);
    }
    static object Field(object obj,string name){return obj.GetType().GetField(name,flags).GetValue(obj);}
    static void Check(bool ok,string msg){if(!ok)throw new Exception(msg);}
    sealed class Handler: HttpMessageHandler {
        internal string Manifest=File.ReadAllText("example-manifest.json");
        internal bool Claude;
        internal string Key=Fake;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage r,CancellationToken c) {
            Check(r.Method==HttpMethod.Get && r.RequestUri.AbsoluteUri=="https://api.linkbridgecloud.com/v1/models"+(Claude?"":"?format=codex") &&
                r.Headers.Authorization.ToString()=="Bearer "+Key,"not a local fixture");
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK){Content=new StringContent(Manifest)});
        }
    }
    static void Capture(Window view,string name,int width=820,int height=584) {
        var content=(FrameworkElement)view.Content;
        content.Measure(new Size(width,height));
        content.Arrange(new Rect(0,0,width,height));
        content.UpdateLayout();
        var bitmap=new RenderTargetBitmap(width,height,96,96,PixelFormats.Pbgra32);
        bitmap.Render(content);
        var encoder=new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using(var output=new FileStream(name+".png", FileMode.CreateNew, FileAccess.Write))encoder.Save(output);
    }
    static async Task DesktopBrowser(string dir) {
        string[] files=Directory.GetFiles(".","browser-*.quick");
        Check(files.Length==8 && files.Count(f=>f.Contains("-claude-"))==4,"expected eight mixed app fixtures");
        int index=0;
        foreach(string f in files.OrderBy(x=>x)) {
            var lines=File.ReadAllLines(f);
            Func<string> clip=()=>lines[1];
            var input=Invoke(Part("QuickImport"),"Read",lines[0],clip);
            var file=Invoke(Part("Package"),"Read",Path.GetFullPath(Path.ChangeExtension(f,".lbc")),File.ReadAllText(Path.ChangeExtension(f,".fixture-code")));
            bool claude=f.Contains("-claude-");
            var mock=new Handler {Claude=claude,Key="demo-only-do-not-use-fixture"};
            if(claude)mock.Manifest=File.ReadAllText("desktop-models.json");
            foreach(var item in new[]{input,file}) {
                string run=Path.Combine(dir,(index++).ToString());
                string home=Path.Combine(run,"home"),local=Path.Combine(run,"local");
                string toml=Path.Combine(home,"config.toml"),library=Path.Combine(local,@"desktop\Claude-3p\configLibrary");
                Check(mock.Key.Equals(Field(item,"Key")) && (bool)Field(item,"Claude")==claude,"wrong app/key");
                Check((claude?"claude-opus-4-7":"gpt-6.2-astra").Equals(Field(item,"Model")) &&
                      ((Array)Field(item,"Models")).Length==(claude?3:2),"wrong model selection");
                var ui=New("Connect",home,local,New("Models",mock));
                var view=(Window)Field(ui,"View");
                if(item==input)await (Task)Invoke(ui,"Launch",lines[0],clip);
                else await (Task)Invoke(ui,"Import",file);
                Check(((FrameworkElement)view.FindName("Selection")).Visibility==Visibility.Visible &&
                      !File.Exists(toml) && !Directory.Exists(library),"preview should not write files");
                if(index<=4)Capture(view,"preview-"+index);
                ((Button)view.FindName("Apply")).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                for(int i=0;i<600&&!((Grid)view.FindName("Body")).IsEnabled;i++)await Task.Delay(50);
                Check(((FrameworkElement)view.FindName("Done")).Visibility==Visibility.Visible,"failed to apply");
                if(claude) {
                    string body=File.ReadAllText(Directory.GetFiles(library,"*.json").Single(p=>!p.EndsWith("_meta.json")));
                    Check(body.Contains(mock.Key)&&body.Contains("https://api.linkbridgecloud.com")&&body.Contains("\"inferenceProvider\":\"gateway\"") &&
                          body.IndexOf("claude-opus")<body.IndexOf("claude-sonnet")&&
                          File.ReadAllText(Path.Combine(library,"_meta.json")).Contains("LinkBridge Cloud")&&!File.Exists(toml),"Claude routing");
                    var lazy=Field(ui,"desktop");
                    var desktop=lazy.GetType().GetProperty("Value").GetValue(lazy,null);
                    Invoke(desktop,"Undo");
                    Check(Directory.GetFiles(library,"*.json").Length==0,"Claude restoration failed");
                } else {
                    string body=File.ReadAllText(toml);
                    Check(body.Contains("name = \"LinkBridge Cloud\"")&&body.Contains("base_url = \"https://api.linkbridgecloud.com\"")&&
                          !Directory.Exists(library),"Codex routing");
                    Invoke(Field(ui,"store"),"Undo");
                    Check(!File.Exists(toml),"Codex restoration failed");
                }
            }
            Console.WriteLine("PASS "+Path.GetFileName(f)+" web and file preview, apply, isolation and restore");
        }
    }
    static async Task Exercise(string prefix) {
        string dir=Path.GetFullPath("sandbox");
        Check(!Directory.Exists(dir),"isolated folder expected");
        Directory.CreateDirectory(dir);
        if(prefix=="browser") { await DesktopBrowser(dir); return; }
        string home=Path.Combine(dir,"home"),local=Path.Combine(dir,"local");
        var mock=new Handler();
        var ui=New("Connect",home,local,New("Models",mock));
        var view=(Window)Field(ui,"View");
        Capture(view,"key");
        await (Task)Invoke(ui,"OpenCommand","--profiles");
        Capture(view,"empty-profiles");
        var stems=Directory.GetFiles(".",prefix+"-*.quick").OrderBy(s=>s).ToArray();
        Check(stems.Length==8,"expected all eight cases");
        foreach (string f in stems) {
            var lines=File.ReadAllLines(f);
            Func<string> clip=()=>lines[1];
            var input=Invoke(Part("QuickImport"),"Read",lines[0],clip);
            var backup=Invoke(Part("Package"),"Read",Path.GetFullPath(Path.ChangeExtension(f,".lbc")),File.ReadAllText(Path.ChangeExtension(f,".fixture-code")));
            foreach (var item in new[]{input,backup}) {
                Check(Fake.Equals(Field(item,"Key")) && "gpt-6.1-sol".Equals(Field(item,"Model")),"mismatch");
                Check(((Array)Field(item,"Models")).Length==2,"missing model");
            }
            await (Task)Invoke(ui,"Launch",lines[0],clip);
            var list=((StackPanel)view.FindName("ModelsList")).Children.Cast<Border>().Select(row=>((DockPanel)row.Child).Children.OfType<ComboBox>().Single()).ToArray();
            Check(list.Length==2 && list.All(c=>c.Items.Cast<string>().SequenceEqual(new[]{"low","medium","high","xhigh","max","ultra"})) &&
                list.Select(c=>c.SelectedItem.ToString()).SequenceEqual(new[]{"low","ultra"}),"unexpected preview");
            Check(!File.Exists(Path.Combine(home,"config.toml")),"premature write");
            Console.WriteLine("PASS "+Path.GetFileName(f)+" and encrypted file");
        }
        ((TextBox)view.FindName("Alias")).Text="日常编程";
        Capture(view,"model-preview");
        Capture(view,"model-small",708,422);
        ((Button)view.FindName("Apply")).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        for(int i=0; i<600 && !((Grid)view.FindName("Body")).IsEnabled;i++)await Task.Delay(50);
        Check(((FrameworkElement)view.FindName("Done")).Visibility==Visibility.Visible,"no confirmation: "+((TextBlock)view.FindName("Notice")).Text);
        var saved=File.ReadAllText(Path.Combine(home,"config.toml"));
        Check(saved.Contains("[model_providers.linkbridge_cloud]") && saved.Contains("name = \"LinkBridge Cloud\"") &&
              saved.Contains("base_url = \"https://api.linkbridgecloud.com\""),"wrong provider or API route");
        Capture(view,"success");
        await (Task)Invoke(ui,"OpenCommand","--profiles");
        Capture(view,"profiles");
        var store=Field(ui,"store");
        Check((bool)Invoke(store,"IsActive") && (bool)Invoke(store,"CanUndo"),"not active");
        Invoke(store,"Undo");
        Check(!File.Exists(Path.Combine(home,"config.toml")),"unable to restore clean home");
        Console.WriteLine("PASS release EXE metadata, XAML, model defaults, apply and restore");
    }
    [STAThread] static int Main(string[] args) {
        if(args.Length!=2 || !new[]{"candidate","live","browser"}.Contains(args[1]))return 2;
        app=Assembly.LoadFile(Path.GetFullPath(args[0]));
        Check(app.GetName().Version.ToString()=="2.1.5.0","unexpected packaged version");
        using(var hash=SHA256.Create())
        using(var payload=app.GetManifestResourceStream("LinkBridge.Toml.exe"))
        using(var original=File.OpenRead(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(args[0])),"LinkBridge.Toml.exe"))) {
            Check(hash.ComputeHash(payload).SequenceEqual(hash.ComputeHash(original)), "embedded TOML component hash mismatch");
        }
        foreach(string n in new[]{"Window.xaml","mark.png","licenses.txt","LinkBridge.Toml.exe"})
            Check(app.GetManifestResourceStream(n).Length>0,"missing "+n);
        int rc=0;
        var application=new Application{ShutdownMode=ShutdownMode.OnExplicitShutdown};
        application.Startup+=async delegate {
            try{await Exercise(args[1]);}
            catch(Exception e){Console.Error.WriteLine(e);rc=1;}
            finally{application.Shutdown();}
        };
        application.Run();
        return rc;
    }
}
