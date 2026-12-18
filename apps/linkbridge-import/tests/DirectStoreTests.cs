using System;
using System.IO;
using System.Text;
using System.Linq;
using System.Security.Cryptography;
using System.Runtime.InteropServices;

namespace LinkBridgeConnect
{
    internal static class DirectStoreTests
    {
        private const string Key = "demo-only-no-real-access-000";
        private const string Alt = "demo-only-no-real-access-111";
        private const string Catalog = "{\"models\":[{\"slug\":\"gpt-a\"},{\"slug\":\"gpt-b\"}]}";
        private const string Base = "# preserved\r\nmodel = 'old' # previous\r\nmodel_reasoning_effort='high'\r\nmodel_context_window=300\r\nmodel_auto_compact_token_limit=100\r\nmodel_catalog_json='other.json'\r\nmodel_provider='custom'\r\n[model_providers.custom]\r\nname='Demo'\r\n[projects.'C:\\demo']\r\ntrust_level = 'trusted'\r\n[mcp_servers.demo]\r\ncommand='noop'\r\n[other]\r\ntext='''\r\nmodel = \"foo\"\r\n[model_providers.linkbridge_cloud]\r\n'''\r\n";
        private static string root;
        private static int n;
        private static void Check(bool yes, string id)
        {
            if (!yes) throw new Exception("Failed " + id);
            n++;
        }

        private static void Refuse(Action action)
        {
            try { action(); }
            catch (InvalidOperationException ex) {
                Check(!ex.Message.Contains(root) && !ex.Message.Contains(Key) && ex.InnerException == null, "sanitized");
                return;
            }
            throw new Exception("Unsafe acceptance " + n);
        }

        private static string Make(string name)
        {
            return Directory.CreateDirectory(Path.Combine(root, name)).FullName;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
        private static extern bool CreateHardLink(string link, string filename, IntPtr security);

        public static int Main()
        {
            try {
                root = AppDomain.CurrentDomain.BaseDirectory;
                if (!File.Exists(Path.Combine(root,"fixture-only"))) throw new Exception("isolation");
                var home = Make("模拟用户");
                var backup = Make("backup");
                var config = Path.Combine(home, "config.toml");
                var auth = Path.Combine(home, "auth.json");
                var m = new DirectStore(home, backup);
                var second = new DirectStore(home, backup);
                Check(!m.CanUndo() && !m.IsActive(), "blank");
                var first = m.Preview(Key, "gpt-a", "http", Catalog);
                Check(!first.PreviouslyConfigured && !first.Unchanged && !File.Exists(config) && !File.Exists(first.CatalogFile), "preview");
                Refuse(() => second.Apply(first));
                Refuse(() => m.Undo());
                m.Apply(first);
                Check(File.Exists(config) && !File.Exists(auth) && m.IsActive() && second.CanUndo(), "apply");
                Check(File.ReadAllText(first.CatalogFile) == Catalog, "catalog");
                Refuse(() => m.Apply(first));
                var same = m.Preview(Key, "gpt-a", "http", Catalog);
                Check(same.PreviouslyConfigured && same.Unchanged, "idempotent");
                m.Apply(same);
                m.Undo();
                Check(!File.Exists(config) && !File.Exists(first.CatalogFile) && !second.IsActive() && !m.CanUndo(), "new undo");
                File.WriteAllText(config, Base, new UTF8Encoding(true));
                byte[] original = File.ReadAllBytes(config);
                File.WriteAllText(auth, "synthetic-auth");
                var plan = m.Preview(Key,"gpt-b","http",Catalog);
                File.AppendAllText(config, "\r\n");
                Refuse(() => m.Apply(plan));
                File.WriteAllBytes(config, original);
                m.Apply(plan);
                var live = File.ReadAllText(config);
                Check(live.Contains("[model_providers.linkbridge_cloud]") && live.Contains(Key) &&
                    live.Contains("model = \"gpt-b\" # previous") && live.Contains("supports_websockets = false") &&
                    live.Contains("wire_api = \"responses\"") && live.Contains("name = \"LinkBridge Cloud\"") &&
                    live.Contains("base_url = \"https://api.linkbridgecloud.com\""), "provider");
                Check(!live.Contains("model_reasoning_effort") && !live.Contains("model_context_window") &&
                    !live.Contains("auto_compact_token_limit") && !live.Contains("other.json"), "remove conflicting globals");
                Check(live.Contains("model = \"foo\"") && live.Contains("[projects.'C:\\demo']") && live.Contains("mcp_servers.demo") &&
                    live.Contains("[model_providers.custom]") && live.Contains("# preserved"), "preserve user content");
                Check(File.ReadAllBytes(config).Take(3).SequenceEqual(new byte[] {239,187,191}) && live.Contains("\r\n"), "bom crlf");
                Check(File.ReadAllText(auth) == "synthetic-auth" && m.IsActive() && second.CanUndo(), "unchanged auth");
                var saved = File.ReadAllBytes(config);
                var next = m.Preview(Alt,"gpt-c","websocket",Catalog.Replace("gpt-b","gpt-c"));
                m.Apply(next);
                Check(File.ReadAllText(config).Contains(Alt) && File.ReadAllText(config).Contains("supports_websockets = true"), "update");
                Refuse(() => second.Undo());
                Check(!Encoding.UTF8.GetString(File.ReadAllBytes(Directory.GetFiles(backup, "*.dpapi").Single())).Contains(Key), "ciphertext");
                m.Undo();
                Check(saved.SequenceEqual(File.ReadAllBytes(config)) && File.Exists(plan.CatalogFile) && !File.Exists(next.CatalogFile), "update undo");
                File.AppendAllText(config, "\r\n# personal edit\r\n");
                var edited = File.ReadAllBytes(config);
                var updated = m.Preview(Key,"gpt-a","http",Catalog);
                m.Apply(updated);
                File.AppendAllText(config, "# new edit");
                Refuse(() => m.Undo());
                File.WriteAllText(config, live.Replace(Key,Alt));
                Refuse(() => m.Preview(Alt, "gpt-a", "http", Catalog));
                File.WriteAllText(config, live + "\r\n[model_providers.linkbridge_cloud.query_params]\r\nmanual='keep'\r\n");
                Refuse(() => m.Preview(Alt, "gpt-a", "http", Catalog));
                Check(File.ReadAllText(config).Contains("manual='keep'"), "nested user settings protected");
                File.WriteAllBytes(config, edited);
                Check(m.IsActive(), "retained connection after unrelated edit");

                var freshHome = Make("fresh");
                string cfg = Path.Combine(freshHome, "config.toml");
                var clean = new DirectStore(freshHome,backup);
                Check(!clean.CanUndo(), "backup isolation");
                File.WriteAllBytes(cfg, original);
                clean.Apply(clean.Preview(Key, "gpt-a","http",Catalog));
                clean.Undo();
                Check(File.ReadAllBytes(cfg).SequenceEqual(original), "exact rollback");
                foreach (string bad in new[]{"[unclosed", "model_providers = 1", "[model_providers.linkbridge_cloud]\nname='manual'", "profile='test'\n[profiles.test]\nmodel='other'"}) {
                    File.WriteAllText(cfg,bad);
                    Refuse(() => clean.Preview(Key,"gpt-a","http",Catalog));
                    Check(File.ReadAllText(cfg)==bad, "untouched invalid or colliding TOML");
                }
                File.WriteAllText(cfg,Base);
                Refuse(() => clean.Preview(Key,"gpt-b","http","{}"));
                Refuse(() => clean.Preview(Key,"gpt-b","http",Catalog.Replace("gpt-a","gpt-b")));
                Refuse(() => clean.Preview(Key,"gpt-c","http",Catalog));
                Refuse(() => clean.Preview(Key,"gpt-a","ftp",Catalog));
                Refuse(() => clean.Preview(Key+"\n","gpt-a","http",Catalog));
                Refuse(() => clean.Preview(Key,"gpt-a","http",Catalog.Replace("gpt-b",Key)));
                Refuse(() => new DirectStore(@"\\localhost\demo",backup));
                Refuse(() => new DirectStore(Path.Combine(root,"junction"),backup).Preview(Key,"gpt-a","http",Catalog));
                var link = Path.Combine(freshHome,"linked.toml");
                Check(CreateHardLink(link,cfg,IntPtr.Zero), "hardlink");
                Refuse(() => clean.Preview(Key,"gpt-a","http",Catalog));
                File.Delete(link);
                var ready = clean.Preview(Key,"gpt-a","http",Catalog);
                Directory.CreateDirectory(Path.GetDirectoryName(ready.CatalogFile));
                File.WriteAllText(ready.CatalogFile,"manual");
                Refuse(() => clean.Apply(ready));
                Check(File.ReadAllText(ready.CatalogFile)=="manual", "manual catalog conflict");
                File.Delete(ready.CatalogFile);
                using (var pin=File.Open(cfg,FileMode.Open,FileAccess.Read,FileShare.Read))
                    Refuse(() => clean.Apply(ready));
                Check(File.ReadAllText(cfg)==Base && !clean.CanUndo(), "locked file");
                clean.Apply(clean.Preview(Key,"gpt-a","http",Catalog));
                Check(clean.CanUndo(), "recovery after interrupted apply");
                var history = Directory.GetFiles(backup,"*.dpapi").First(path => Path.GetFileName(path).StartsWith("connect-"+Prefix(freshHome)));
                File.Move(history,history+".pending");
                Check(clean.CanUndo() && clean.IsActive(), "recover committed journal");
                clean.Undo();
                Check(File.ReadAllText(cfg)==Base, "pending undo");
                File.WriteAllText(history,"damaged");
                Check(!clean.CanUndo(), "damaged backup");
                Refuse(() => clean.Preview(Key,"gpt-a","http",Catalog));
                Console.WriteLine("PASS {0} isolated direct-store checks",n);
                return 0;
            } catch (Exception e) {
                Console.Error.WriteLine("at {0}: {1}",n,e.Message);
                return 1;
            }
        }

        private static string Prefix(string path) {
            using (var h = SHA256.Create())
                return BitConverter.ToString(h.ComputeHash(Encoding.UTF8.GetBytes(path.ToUpperInvariant()))).Replace("-", "").ToLowerInvariant().Substring(0,20);
        }
    }
}
