#if REGISTRATION_TESTS
using System;
using System.IO;
using System.Linq;
using System.Reflection;
using Microsoft.Win32;

namespace LinkBridgeConnect
{
    internal static class RegistrationTests
    {
        private const string Protocol = @"Classes\linkbridgeconnect";
        private const string ShellCommand = Protocol + @"\shell\open\command";
        private const string Relative = @"LinkBridgeCloud\Connect\2.1.5\LinkBridge.Import.exe";
        private static int count;

        private static void Check(bool condition, string label)
        {
            if (!condition) throw new Exception("FAILED: " + label);
            ++count;
        }

        private static void Refuse(Action action, string label, string text = "")
        {
            try { action(); }
            catch (InvalidOperationException ex)
            {
                Check(ex.InnerException == null && !ex.Message.Contains("\\") && ex.Message.Contains(text), label);
                return;
            }
            throw new Exception("NOT REJECTED: " + label);
        }

        private static void ProtectedRegistry(Registration r, RegistryKey root, string file)
        {
            string command = "\"" + file + "\" \"%1\"";
            using (var key = root.OpenSubKey(ShellCommand, true))
            {
                Check((string)key.GetValue("") == command && key.GetValueKind("") == RegistryValueKind.String,
                    "absolute path and URL independently quoted");
                key.SetValue("", command + " --another-app");
                Check(!r.IsEnabled(), "unexpected command detected");
                Refuse(r.Enable, "cannot overwrite altered command");
                Refuse(r.Disable, "cannot remove altered command");
                Check((string)key.GetValue("") == command + " --another-app", "command retained");
                key.SetValue("", command, RegistryValueKind.ExpandString);
                Refuse(r.Enable, "unexpected registry value type");
                key.SetValue("", command, RegistryValueKind.String);
            }
            using (var key = root.OpenSubKey(Protocol, true))
            {
                Check((string)key.GetValue("URL Protocol") == "" &&
                    key.GetValueKind("URL Protocol") == RegistryValueKind.String, "URL Protocol marker");
                string marker = (string)key.GetValue("LinkBridgeCloud.Owner");
                key.DeleteValue("LinkBridgeCloud.Owner");
                Refuse(r.Enable, "matching command without owner");
                Refuse(r.Disable, "no owner marker");
                key.SetValue("LinkBridgeCloud.Owner", marker);
                key.SetValue("unrelated", "preserve");
                Refuse(r.Disable, "unknown value");
                key.DeleteValue("unrelated");
                using (var extra = key.CreateSubKey(@"shell\open\ddeexec")) extra.SetValue("", "preserve");
                Refuse(r.Disable, "unknown child");
                Refuse(r.Enable, "unexpected registration not used");
                using (var extra = key.OpenSubKey(@"shell\open\ddeexec"))
                    Check((string)extra.GetValue("") == "preserve", "unknown child untouched");
                key.DeleteSubKey(@"shell\open\ddeexec");
            }
            Check(r.IsEnabled(), "restored exact ownership");
        }

        private static void Execute(string folder, Guid id, RegistryKey root)
        {
            Check(Registration.PublishedLegacy("2.1.4", "D6B21C68DF2052C764A79758D5694CF8A31402F8C6E3250C3C17F3A839A8C05B"), "2.1.4 x64 helper recognized");
            Check(Registration.PublishedLegacy("2.1.4", "3E4071609C60BB49B4F7846D0EA8EE07D04F9183F80F8323F22A5BEDFA8AEAE2"), "2.1.4 ARM64 helper recognized");
            Check(!Registration.PublishedLegacy("2.1.4", "3E4071609C60BB49B4F7846D0EA8EE07D04F9183F80F8323F22A5BEDFA8AEAE1"), "reject altered 2.1.4 helper");
            const string x64v212 = "F689BF6B8EBC24D3D95D6809C2899C96C36453F5B673FCAE53EC76853F85B5E7";
            const string arm64v212 = "80A2CE81AE24AB97A78CE1F13AB64FD2B0D7BAB4C7FD06270B8E80B172C62407";
            Check(Registration.PublishedLegacy("2.1.3", "10F0E4AB055C22CDEF0EF0872870EE64C1823C0C754F65640BE3D2B886B7C8C8"), "2.1.3 x64 helper recognized");
            Check(Registration.PublishedLegacy("2.1.3", "042A9AA0BFE3AC80C41A55F35F428122B5C7D7F6741F5E9EDE6D5EBA3F4E577D"), "2.1.3 ARM64 helper recognized");
            Check(!Registration.PublishedLegacy("2.1.3", arm64v212), "reject wrong helper at 2.1.3");
            Check(Registration.PublishedLegacy("2.1.2", x64v212), "2.1.2 x64 helper recognized");
            Check(Registration.PublishedLegacy("2.1.2", arm64v212), "2.1.2 ARM64 helper recognized");
            Check(!Registration.PublishedLegacy("2.1.2", x64v212.Substring(0, 63) + "0"), "reject altered 2.1.2 helper");
            Check(!Registration.PublishedLegacy("2.1.1", arm64v212), "reject 2.1.2 helper with 2.1.1 owner");
            Check(!Registration.PublishedLegacy("2.1.2", "BE24ADE236327CE02380867CFB35632DB179C64E04E69463B954F7B336D2650C"), "reject 2.1.1 helper with 2.1.2 owner");
            Check(Registration.PublishedLegacy("2.1.1", "BE24ADE236327CE02380867CFB35632DB179C64E04E69463B954F7B336D2650C"), "2.1.1 x64 helper recognized");
            Check(Registration.PublishedLegacy("2.1.1", "F841942C4514F8B7FC3FE3A196F191EE8B4BBEC8F1A42B5573B35F49EA8220CA"), "2.1.1 ARM64 helper recognized");
            const string x64 = "0E5B941EDD11979A61C62F7334CD3B2F976115CBD85AD83505C0CE6846429FE7";
            const string arm64 = "52AA25983ADA01CCEC04ED80BEDC690BA1752438F60F324753ED47B571E73747";
            Check(!Registration.PublishedLegacy("2.1.1", x64), "reject 2.1.0 helper with 2.1.1 owner");
            Check(Registration.PublishedLegacy("2.1.0", x64), "2.1.0 x64 helper recognized");
            Check(Registration.PublishedLegacy("2.1.0", arm64), "2.1.0 ARM64 helper recognized");
            Check(!Registration.PublishedLegacy("2.1.0", x64.Substring(0, 63) + "0"), "reject mismatched 2.1.0 hash");
            Check(!Registration.PublishedLegacy("2.0.0", x64), "reject wrong helper version");
            Check(!Registration.PublishedLegacy("2.1.99", arm64), "reject unknown helper version");
            Check(!Registration.PublishedLegacy("2.1.0", "43486D637BA4C74290C8EE2A69BAE9F5EDD7D77AB045D78794D989BF9F297045"),
                "reject 2.0.0 hash in 2.1.0 folder");
            string local = Path.Combine(folder, "模拟 Local AppData");
            string file = Path.Combine(local, Relative);
            var r = new Registration(local, id);
            Check(!r.IsEnabled() && root.SubKeyCount == 0 && !Directory.Exists(local), "startup is read-only");
            r.Disable();
            Check(root.SubKeyCount == 0 && !Directory.Exists(local), "disable before enable does not create anything");
            using (var sibling = root.CreateSubKey(@"Classes\unrelated")) sibling.SetValue("", "leave alone");
            using (var foreign = root.CreateSubKey(Protocol))
            {
                Refuse(r.Enable, "empty existing protocol already owned");
                foreign.SetValue("", "other app");
                Refuse(r.Enable, "foreign protocol");
                Refuse(r.Disable, "foreign protocol retained");
                Check(!r.IsEnabled() && (string)foreign.GetValue("") == "other app", "no misleading active state");
            }
            root.DeleteSubKey(Protocol);
            using (var machine = root.CreateSubKey(@"Classes\Machine")) Refuse(r.Enable, "machine registration");
            root.DeleteSubKey(@"Classes\Machine");
            using (var choice = root.CreateSubKey("Choice"))
            {
                choice.SetValue("ProgId", "foreign");
                Refuse(r.Enable, "conflicting default app");
            }
            root.DeleteSubKey("Choice");
            Check(!Directory.Exists(local), "no copy on registration conflict");

            string oldFile = Path.Combine(local, @"LinkBridgeCloud\Connect\1.0.0\LinkBridge-Connect.exe");
            Directory.CreateDirectory(Path.GetDirectoryName(oldFile));
            string source = Assembly.GetExecutingAssembly().Location;
            File.Copy(source, oldFile);
            using(var previous=root.CreateSubKey(Protocol)) {
                previous.SetValue("LinkBridgeCloud.Owner","LinkBridgeCloud.Connect/1.0.0");
                previous.SetValue("", "URL:LinkBridge Connect");
                previous.SetValue("URL Protocol", "");
                using(var command=previous.CreateSubKey(@"shell\open\command")) {
                    command.SetValue("", "\""+oldFile+"\" --unexpected");
                    Refuse(r.Enable,"reject nonstandard old command");
                    command.SetValue("", "\""+oldFile+"\" \"%1\"");
                }
            }
            File.AppendAllText(oldFile,"tamper");
            Refuse(r.Enable,"reject modified 1.0.0 binary");
            Refuse(r.Disable,"preserve unverifiable 1.0.0 registration");
            File.Copy(source,oldFile,true);
            Check(!r.IsEnabled(),"1.0.0 not yet migrated");
            r.Enable();
            Check(r.IsEnabled() && File.ReadAllBytes(oldFile).SequenceEqual(File.ReadAllBytes(source)), "1.0.0 migrated preserving original program");
            r.Disable();
            string v2 = Path.Combine(local, @"LinkBridgeCloud\Connect\2.0.0\LinkBridge.Import.exe");
            Directory.CreateDirectory(Path.GetDirectoryName(v2));
            File.Copy(source,v2);
            using (var previous=root.CreateSubKey(Protocol)) {
                previous.SetValue("LinkBridgeCloud.Owner","LinkBridgeCloud.Connect/2.0.0");
                previous.SetValue("", "URL:LinkBridge Connect");
                previous.SetValue("URL Protocol", "");
                using (var command=previous.CreateSubKey(@"shell\open\command"))
                    command.SetValue("", "\""+v2+"\" \"%1\"");
            }
            File.AppendAllText(v2,"tamper");
            Refuse(r.Enable,"reject modified 2.0.0 binary");
            File.Copy(source,v2,true);
            r.Enable();
            Check(r.IsEnabled() && File.ReadAllBytes(v2).SequenceEqual(File.ReadAllBytes(source)), "2.0.0 migrated without deleting old binary");
            r.Disable();
            string v21 = Path.Combine(local, @"LinkBridgeCloud\Connect\2.1.0\LinkBridge.Import.exe");
            Directory.CreateDirectory(Path.GetDirectoryName(v21));
            File.Copy(source, v21, true);
            using (var previous = root.CreateSubKey(Protocol))
            {
                previous.SetValue("LinkBridgeCloud.Owner", "LinkBridgeCloud.Connect/2.1.0");
                previous.SetValue("", "URL:LinkBridge Connect");
                previous.SetValue("URL Protocol", "");
                using (var command = previous.CreateSubKey(@"shell\open\command"))
                {
                    command.SetValue("", "\"" + v2 + "\" \"%1\"");
                    Refuse(r.Enable, "reject 2.1.0 owner pointing to 2.0.0");
                    command.SetValue("", "\"" + v21 + "\" \"%1\"");
                }
            }
            Check(!r.IsEnabled(), "2.1.0 still requires migration");
            File.AppendAllText(v21, "tamper");
            Refuse(r.Enable, "reject modified 2.1.0 helper");
            Refuse(r.Disable, "retain association of modified 2.1.0 helper");
            File.Copy(source, v21, true);
            File.WriteAllText(v21 + ".config", "foreign");
            Refuse(r.Enable, "reject untrusted 2.1.0 sibling");
            File.Delete(v21 + ".config");
            r.Enable();
            Check(r.IsEnabled() && File.ReadAllBytes(v21).SequenceEqual(File.ReadAllBytes(source)), "2.1.0 migrated preserving previous helper");
            foreach (var version in new[] { "2.1.1", "2.1.2", "2.1.3", "2.1.4" })
            {
                r.Disable();
                string prior = Path.Combine(local, @"LinkBridgeCloud\Connect", version, "LinkBridge.Import.exe");
                Directory.CreateDirectory(Path.GetDirectoryName(prior));
                File.Copy(source, prior, true);
                using (var previous = root.CreateSubKey(Protocol))
                {
                    previous.SetValue("LinkBridgeCloud.Owner", "LinkBridgeCloud.Connect/" + version);
                    previous.SetValue("", "URL:LinkBridge Connect");
                    previous.SetValue("URL Protocol", "");
                    using (var command = previous.CreateSubKey(@"shell\open\command"))
                    {
                        command.SetValue("", "\"" + v21 + "\" \"%1\"");
                        Refuse(r.Enable, "reject " + version + " owner pointing to 2.1.0");
                        command.SetValue("", "\"" + prior + "\" \"%1\"");
                    }
                }
                r.DisableCurrent();
                using (var existing=root.OpenSubKey(Protocol))
                    Check(existing!=null && (string)existing.GetValue("LinkBridgeCloud.Owner")=="LinkBridgeCloud.Connect/"+version,"uninstaller preserves "+version);
                Check(!r.IsEnabled(), version + " still requires migration");
                File.AppendAllText(prior, "tamper");
                Refuse(r.Enable, "reject modified " + version + " helper");
                Refuse(r.Disable, "retain association of modified " + version + " helper");
                File.Copy(source, prior, true);
                r.Enable();
                Check(r.IsEnabled() && File.ReadAllBytes(prior).SequenceEqual(File.ReadAllBytes(source)),
                    version + " migrated preserving previous helper");
            }
            using (var migrated = root.OpenSubKey(Protocol))
                Check((string)migrated.GetValue("LinkBridgeCloud.Owner") == "LinkBridgeCloud.Connect/2.1.5", "registration owner upgraded");
            using (var command = root.OpenSubKey(ShellCommand))
                Check((string)command.GetValue("") == "\"" + file + "\" \"%1\"", "2.1.5 handles the protocol");
            var expected = File.ReadAllBytes(Assembly.GetExecutingAssembly().Location);
            Check(expected.SequenceEqual(File.ReadAllBytes(file)), "exact test executable copied");
            Check(Directory.GetFileSystemEntries(Path.GetDirectoryName(file)).Length == 1, "no extra installed files");
            DateTime written = File.GetLastWriteTimeUtc(file);
            r.Enable();
            Check(r.IsEnabled() && written == File.GetLastWriteTimeUtc(file), "idempotent enable");
            ProtectedRegistry(r, root, file);
            File.Delete(file);
            Check(!r.IsEnabled(), "missing installation");
            r.Enable();
            Check(r.IsEnabled() && expected.SequenceEqual(File.ReadAllBytes(file)), "repair missing installation");
            r.DisableCurrent();
            Check(!r.IsEnabled(), "uninstaller removes current association");
            r.DisableCurrent();
            Check(!r.IsEnabled() && expected.SequenceEqual(File.ReadAllBytes(file)), "disable preserves executable");
            r.Enable();
            Check(r.IsEnabled(), "reuse identical executable");
            File.WriteAllText(file, "another file");
            Check(!r.IsEnabled(), "modified executable");
            Refuse(r.Enable, "do not replace other file");
            r.Disable();
            Check(File.ReadAllText(file) == "another file", "never delete modified executable");
            Refuse(r.Enable, "occupied target while unregistered");
            File.Delete(file);
            File.WriteAllText(file + ".config", "another file");
            Refuse(r.Enable, "untrusted sibling config");
            Check(File.ReadAllText(file + ".config") == "another file" && !File.Exists(file), "no writes around untrusted config");
            Refuse(new Registration(Path.Combine(folder, "junction"), id).Enable, "junction parent", "链接");
            Refuse(new Registration(Path.Combine(folder, "hard-linked"), id).Enable, "hard-linked executable", "链接");
            Refuse(new Registration(Path.Combine(folder, "%1"), id).Enable, "unsafe command placeholder");
            using (var classes = root.OpenSubKey("Classes"))
                Check(classes.SubKeyCount == 1 && classes.GetSubKeyNames().Single() == "unrelated", "no staged keys or registration left");
            using (var sibling = root.OpenSubKey(@"Classes\unrelated"))
                Check((string)sibling.GetValue("") == "leave alone", "sibling registry untouched");
            Console.WriteLine("PASS: " + count + " isolated registration checks");
        }

        public static void Main(string[] args)
        {
            Guid id;
            if (args.Length != 1 || !Guid.TryParseExact(args[0], "N", out id)) throw new Exception("Run the isolated test script");
            string folder = AppDomain.CurrentDomain.BaseDirectory;
            if (!File.Exists(Path.Combine(folder, args[0] + ".fixture"))) throw new Exception("Missing isolated fixture");
            using (var root = Registry.CurrentUser.OpenSubKey(@"Software\LinkBridgeCloudTest-" + args[0], true))
            {
                if (root == null || (string)root.GetValue("Fixture") != args[0]) throw new Exception("Missing isolated registry key");
                Execute(folder, id, root);
            }
        }
    }
}
#endif
