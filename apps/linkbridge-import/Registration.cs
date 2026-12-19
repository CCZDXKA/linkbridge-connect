using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Threading;
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;

namespace LinkBridgeConnect
{
    // The protocol name, destination and command are fixed. No URI or downloaded
    // configuration supplies a path, command-line option or registry value.
    internal sealed class Registration
    {
        private const string Protocol = "linkbridgeconnect";
        private const string Version = "2.1.5";
        private const string FileName = "LinkBridge.Import.exe";
        private const string Caption = "URL:LinkBridge Connect";
        private const string OwnerPrefix = "LinkBridgeCloud.Connect/";
        private const string Owner = OwnerPrefix + Version;
        private const string OwnerKey = "LinkBridgeCloud.Owner";
        private const string Conflict = "此链接已由其他程序接管，或注册内容有变动。Connect不会覆盖或删除现有设置。";
        private const string Occupied = "Connect安装目录中已有其他文件或版本。为保护现有文件，已停止启用。";
        private const string UnsafePath = "请使用本机真实目录，Connect和安装路径不能包含链接。";
        private readonly string local, classes, choice;

#if REGISTRATION_TESTS
        // A separately compiled fixture has no production constructor or HKCR access.
        internal Registration(string testFolder, Guid testId)
        {
            local = testFolder;
            string scope = @"Software\LinkBridgeCloudTest-" + testId.ToString("N");
            classes = scope + @"\Classes";
            choice = scope + @"\Choice";
        }
#else
        internal Registration()
        {
            local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            classes = @"Software\Classes";
            choice = @"Software\Microsoft\Windows\Shell\Associations\UrlAssociations\" + Protocol + @"\UserChoice";
        }
#endif

        private string Target()
        {
            Require(!String.IsNullOrEmpty(local), UnsafePath);
            string file = Path.Combine(local, "LinkBridgeCloud", "Connect", Version, FileName);
            // '%' is a substitution character in shell commands, even inside quotes.
            Require(file.IndexOfAny(new[] { '%', '"', '\r', '\n' }) < 0, UnsafePath);
            return LocalPath(file);
        }

        // 旧版路径只能来自已知版本，不把注册表中的任意字符串用作路径。
        private static readonly string[] LegacyVersions = { "1.0.0", "2.0.0", "2.1.0", "2.1.1", "2.1.2", "2.1.3", "2.1.4" };

        internal static bool PublishedLegacy(string version, string hash)
        {
            switch (version)
            {
                case "1.0.0": return hash == "E96EF4ACE6F5CB7DCAE7E6C379807505E0C72D0D8736894681D29251C9EE7846";
                case "2.0.0": return hash == "43486D637BA4C74290C8EE2A69BAE9F5EDD7D77AB045D78794D989BF9F297045";
                case "2.1.0":
                    // 已发布的内置导入助手，依次为 Windows x64 和 ARM64。
                    return hash == "0E5B941EDD11979A61C62F7334CD3B2F976115CBD85AD83505C0CE6846429FE7" ||
                        hash == "52AA25983ADA01CCEC04ED80BEDC690BA1752438F60F324753ED47B571E73747";
                case "2.1.1":
                    return hash == "BE24ADE236327CE02380867CFB35632DB179C64E04E69463B954F7B336D2650C" ||
                        hash == "F841942C4514F8B7FC3FE3A196F191EE8B4BBEC8F1A42B5573B35F49EA8220CA";
                case "2.1.2":
                    return hash == "F689BF6B8EBC24D3D95D6809C2899C96C36453F5B673FCAE53EC76853F85B5E7" ||
                        hash == "80A2CE81AE24AB97A78CE1F13AB64FD2B0D7BAB4C7FD06270B8E80B172C62407";
                case "2.1.3":
                    return hash == "10F0E4AB055C22CDEF0EF0872870EE64C1823C0C754F65640BE3D2B886B7C8C8" ||
                        hash == "042A9AA0BFE3AC80C41A55F35F428122B5C7D7F6741F5E9EDE6D5EBA3F4E577D";
                case "2.1.4":
                    return hash == "D6B21C68DF2052C764A79758D5694CF8A31402F8C6E3250C3C17F3A839A8C05B" ||
                        hash == "3E4071609C60BB49B4F7846D0EA8EE07D04F9183F80F8323F22A5BEDFA8AEAE2";
                default: return false;
            }
        }

        private void VerifyLegacy(RegistryKey key, string version)
        {
            string name = version == "1.0.0" ? "LinkBridge-Connect.exe" : FileName;
            string file = LocalPath(Path.Combine(local, "LinkBridgeCloud", "Connect", version, name));
            ValidateKey(key, file, OwnerPrefix + version);
            CheckComponents(file);
            Require(Directory.GetFileSystemEntries(Path.GetDirectoryName(file)).Length == 1, Conflict);
            byte[] hash = FileHash(file);
#if REGISTRATION_TESTS
            // 隔离测试可使用测试程序本身代替旧文件。正式版没有这条路径。
            if (hash.SequenceEqual(FileHash(Assembly.GetExecutingAssembly().Location))) return;
#endif
            Require(PublishedLegacy(version, BitConverter.ToString(hash).Replace("-", "")), Conflict);
        }

        private void Upgrade(RegistryKey parent, string version, string file, bool enable)
        {
            // 临时摘下旧项再次核验。发布失败时复原，绝不替换同时注册的其他程序。
            string stage="_LinkBridgeConnect-"+Guid.NewGuid().ToString("N");
            Require(RegRenameKey(parent.Handle,Protocol,stage)==0,Conflict);
            try {
                using (var saved = parent.OpenSubKey(stage)) VerifyLegacy(saved, version);
                if(enable)Publish(parent,file);
            } catch {
                Require(RegRenameKey(parent.Handle,stage,Protocol)==0,Conflict);
                throw;
            }
            DeleteStagedKeys(parent,stage);
        }

        private static string Command(string file)
        {
            return "\"" + file + "\" \"%1\"";
        }

        internal bool IsEnabled()
        {
            try
            {
                using (var key = Registry.CurrentUser.OpenSubKey(classes + "\\" + Protocol))
                {
                    if (key == null) return false;
                    string file = Target();
                    ValidateKey(key, file);
                    CheckOtherHandlers();
                    CheckExecutable(file, false);
                    return true;
                }
            }
            catch (Exception) { return false; }
        }

        internal void Enable() { Change(true); }
        internal void Disable() { Change(false); }

        // 卸载时只撤销当前版本的关联，保留其他版本或其他程序的设置。
        internal void DisableCurrent() { Change(false, true); }

        private void Change(bool enable, bool currentOnly=false)
        {
            try
            {
                bool created;
                using (var gate = new Mutex(false, @"Local\LinkBridgeCloud-Connect-Protocol-v1", out created))
                {
                    Require(created, "另一处正在修改一键导入设置，请稍后重试。");
                    string file = Target();
                    if (enable) CheckOtherHandlers();
                    using (var parent = enable ? Registry.CurrentUser.CreateSubKey(classes) :
                        Registry.CurrentUser.OpenSubKey(classes, true))
                    {
                        if (parent == null) return;
                        bool registered;
                        string legacy;
                        using (var existing = parent.OpenSubKey(Protocol))
                        {
                            registered = existing != null;
                            if (currentOnly && (!registered || !Matches(existing, OwnerKey, Owner))) return;
                            if (currentOnly) CheckExecutable(file, false);
                            legacy = registered ? LegacyVersions.FirstOrDefault(v => Matches(existing, OwnerKey, OwnerPrefix + v)) : null;
                            if (legacy != null) VerifyLegacy(existing, legacy);
                            else if (registered) ValidateKey(existing, file);
                        }
                        if (enable) CheckExecutable(file, true);
                        if (legacy != null) Upgrade(parent, legacy, file, enable);
                        else if (registered == enable) return;
                        else if (enable) Publish(parent, file);
                        else Remove(parent, file);
                    }
#if !REGISTRATION_TESTS
                    // SHCNE_ASSOCCHANGED | SHCNF_IDLIST, after a successful change.
                    SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero);
#endif
                }
            }
            catch (RegistrationError) { throw; }
            catch (Exception)
            {
                throw new RegistrationError("无法更改一键导入设置。请检查当前 Windows 账户的文件和注册表权限后重试。");
            }
        }

        private void CheckOtherHandlers()
        {
#if REGISTRATION_TESTS
            using (var machine = Registry.CurrentUser.OpenSubKey(classes + @"\Machine"))
#else
            using (var machine = Registry.LocalMachine.OpenSubKey(classes + "\\" + Protocol))
#endif
                Require(machine == null, Conflict);
            using (var userChoice = Registry.CurrentUser.OpenSubKey(choice))
            {
                if (userChoice == null) return;
                string handler = userChoice.GetValue("ProgId", null, RegistryValueOptions.DoNotExpandEnvironmentNames) as string;
                Require(String.Equals(handler, Protocol, StringComparison.OrdinalIgnoreCase), Conflict);
            }
        }

        private static void Publish(RegistryKey parent, string file)
        {
            // The temporary key starts with '_' so it is never a valid URI scheme.
            // RegRenameKey publishes the entire command at once and never replaces
            // an application that registered the scheme between the check and rename.
            string stage = "_LinkBridgeConnect-" + Guid.NewGuid().ToString("N");
            bool published = false;
            using (var collision = parent.OpenSubKey(stage)) Require(collision == null, Conflict);
            try
            {
                using (var key = parent.CreateSubKey(stage))
                {
                    key.SetValue(OwnerKey, Owner, RegistryValueKind.String);
                    key.SetValue("", Caption, RegistryValueKind.String);
                    using (var command = key.CreateSubKey(@"shell\open\command"))
                        command.SetValue("", Command(file), RegistryValueKind.String);
                    key.SetValue("URL Protocol", "", RegistryValueKind.String);
                    ValidateKey(key, file);
                }
                Require(RegRenameKey(parent.Handle, stage, Protocol) == 0, Conflict);
                published = true;
            }
            finally
            {
                if (!published) DeleteStagedKeys(parent, stage);
            }
        }

        private static void Remove(RegistryKey parent, string file)
        {
            string stage = "_LinkBridgeConnect-" + Guid.NewGuid().ToString("N");
            Require(RegRenameKey(parent.Handle, Protocol, stage) == 0, Conflict);
            try
            {
                // Recheck the detached tree in case a different app replaced it.
                using (var key = parent.OpenSubKey(stage)) ValidateKey(key, file);
            }
            catch
            {
                Require(RegRenameKey(parent.Handle, stage, Protocol) == 0, Conflict);
                throw;
            }
            DeleteStagedKeys(parent, stage);
        }

        private static void DeleteStagedKeys(RegistryKey parent, string stage)
        {
            // Nonrecursive deletion never traverses an unexpected registration.
            foreach (var suffix in new[] { @"\shell\open\command", @"\shell\open", @"\shell", "" })
                parent.DeleteSubKey(stage + suffix, false);
        }

        private static void ValidateKey(RegistryKey key, string file, string owner = Owner)
        {
            Require(key != null && key.ValueCount == 3 && key.SubKeyCount == 1 &&
                Matches(key, OwnerKey, owner) && Matches(key, "", Caption) && Matches(key, "URL Protocol", ""), Conflict);
            using (var shell = key.OpenSubKey("shell"))
            {
                Require(shell != null && shell.ValueCount == 0 && shell.SubKeyCount == 1, Conflict);
                using (var open = shell.OpenSubKey("open"))
                {
                    Require(open != null && open.ValueCount == 0 && open.SubKeyCount == 1, Conflict);
                    using (var command = open.OpenSubKey("command"))
                        Require(command != null && command.ValueCount == 1 && command.SubKeyCount == 0 &&
                            Matches(command, "", Command(file)), Conflict);
                }
            }
        }

        private static bool Matches(RegistryKey key, string name, string expected)
        {
            return (key.GetValue(name, null, RegistryValueOptions.DoNotExpandEnvironmentNames) as string) == expected &&
                key.GetValueKind(name) == RegistryValueKind.String;
        }

        private static void CheckExecutable(string target, bool install)
        {
            string source = LocalPath(Assembly.GetExecutingAssembly().Location);
            Require(String.Equals(Path.GetExtension(source), ".exe", StringComparison.OrdinalIgnoreCase), UnsafePath);
            CheckComponents(source);
            CheckComponents(target);
            string folder = Path.GetDirectoryName(target);
            if (install && !Directory.Exists(folder)) Directory.CreateDirectory(folder);
            CheckComponents(target);
            // Never place the executable beside an untrusted .config file or DLL.
            Require(Directory.Exists(folder) && Directory.GetFileSystemEntries(folder).All(p =>
                String.Equals(p, target, StringComparison.OrdinalIgnoreCase)), Occupied);
            byte[] expected = FileHash(source);
            if (install && !File.Exists(target))
            {
                string temp = Path.Combine(folder, "." + Guid.NewGuid().ToString("N") + ".tmp");
                File.Copy(source, temp, false);
                try
                {
                    CheckComponents(temp);
                    Require(expected.SequenceEqual(FileHash(temp)), Occupied);
                    File.Move(temp, target); // Does not replace an existing file.
                }
                finally { if (File.Exists(temp)) File.Delete(temp); }
            }
            CheckComponents(target);
            Require(File.Exists(target) && expected.SequenceEqual(FileHash(target)), Occupied);
        }

        private static string LocalPath(string file)
        {
            Require(!String.IsNullOrEmpty(file) && file.Length > 3 && file[1] == ':' && file[2] == '\\' &&
                file.IndexOf(':', 2) < 0, UnsafePath);
            string absolute = Path.GetFullPath(file);
            Require(new DriveInfo(Path.GetPathRoot(absolute)).DriveType == DriveType.Fixed, UnsafePath);
            return absolute;
        }

        private static void CheckComponents(string file)
        {
            string parent = Path.GetDirectoryName(file);
            if (parent != null) CheckComponents(parent);
            try { Require((File.GetAttributes(file) & FileAttributes.ReparsePoint) == 0, UnsafePath); }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }

        private static byte[] FileHash(string file)
        {
            using (var stream = File.Open(file, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (var hash = SHA256.Create())
            {
                FileInformation info;
                Require(GetFileInformationByHandle(stream.SafeFileHandle, out info) && info.Links == 1, UnsafePath);
                return hash.ComputeHash(stream);
            }
        }

        private sealed class RegistrationError : InvalidOperationException
        {
            internal RegistrationError(string message) : base(message) { }
        }

        private static void Require(bool condition, string message)
        {
            if (!condition) throw new RegistrationError(message);
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct FileInformation
        {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Written;
            public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
        }

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32), DllImport("kernel32.dll")]
        private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInformation data);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32), DllImport("advapi32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern int RegRenameKey(SafeRegistryHandle parent, string from, string to);

#if !REGISTRATION_TESTS
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32), DllImport("shell32.dll")]
        private static extern void SHChangeNotify(int events, uint flags, IntPtr first, IntPtr second);
#endif
    }
}
