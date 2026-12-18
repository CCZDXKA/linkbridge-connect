using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;

namespace LinkBridgeConnect
{
    // A preview is tied to its store instance, exact TOML bytes and journal version.
    internal sealed class Plan
    {
        internal readonly bool Unchanged, PreviouslyConfigured;
        internal readonly string CatalogFile;
        internal readonly DirectStore Owner;
        internal readonly string Original, Updated, ChangeId, Provider, Catalog, CatalogHash, OldProvider, OldCatalog;
        internal Plan(DirectStore owner, string filename, string original, string updated, string version,
            string provider, string catalog, string hash, string oldProvider, string oldCatalog)
        {
            Owner = owner;
            CatalogFile = filename;
            Original = original;
            Updated = updated;
            ChangeId = version;
            Provider = provider;
            Catalog = catalog;
            CatalogHash = hash;
            OldProvider = oldProvider;
            OldCatalog = oldCatalog;
            Unchanged = original == updated;
            PreviouslyConfigured = oldProvider != null;
        }
    }

    internal sealed partial class DirectStore
    {
        private const int MaxToml = 2 * 1024 * 1024;
        private const int MaxCatalog = 16 * 1024 * 1024;
        private const string Conflict = "预览后 Codex 设置有变化，请重新预览。已保留现有文件。";
        private const string Modified = "Codex 配置已经被修改。为了保留新改动，本次未覆盖配置。";
        private const string Occupied = "已有同名供应商，或该配置已被手动修改。请检查 linkbridge_cloud 设置。";
        private const string UnsafePath = "请使用本机普通目录。配置和备份路径不能包含链接或共享目录。";
        private const string BadHistory = "无法验证加密备份。请使用上次导入时的 Windows 账户和 Codex 目录。";
        private const string BadCatalog = "模型目录无效或已改变。请重新获取模型并核对默认模型。";
        private const string ToolError = "无法启动随附的 TOML 组件。请检查系统安全提示和临时目录权限。";
        private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
        private readonly string home, config, backupDir, history, pending;
        private readonly byte[] entropy;
        private string undoVersion;

        internal DirectStore(string codexHome, string backupDir)
        {
            home = Local(codexHome);
            this.backupDir = Local(backupDir);
            config = Path.Combine(home, "config.toml");
            history = Path.Combine(this.backupDir, "connect-" + Hash(home.ToUpperInvariant()).Substring(0, 20) + ".dpapi");
            pending = history + ".pending";
            entropy = Utf8.GetBytes("LinkBridgeConnect/v1/" + home.ToUpperInvariant());
        }

        internal Plan Preview(string apiKey, string model, string transport, string catalogJson)
        {
            return Locked(delegate {
                Require(Regex.IsMatch(apiKey ?? "", @"\A[A-Za-z0-9_-]{16,512}\z") &&
                    (transport == "http" || transport == "websocket"), "请检查站点 API 密钥和连接方式。");
                ValidateCatalog(model, catalogJson, apiKey);
                string source = ReadToml();
                State state = Load(source, false);
                string hash = Hash(catalogJson);
                string filename = CatalogPath(hash);
                var edited = Transform(source, apiKey, model, transport, filename);
                string previous = Hash(edited.previous);
                Require(previous == null || state.Provider == previous, Occupied);
                string oldCatalog = state.Catalog != null && edited.priorCatalog == CatalogPath(state.Catalog)
                    ? state.Catalog : null;
                if (oldCatalog != null) Require(CatalogExists(oldCatalog), BadCatalog);
                bool present = CatalogExists(hash);
                Require(!present || state.Catalog == hash || state.UndoCatalog == hash || state.UncommittedCatalog == hash, BadCatalog);
                Require(edited.updated != null && edited.current != null &&
                    Utf8.GetByteCount(edited.updated) <= MaxToml, "Codex 配置过大，不能安全写入。");
                Require(source != edited.updated || present, BadCatalog);
                return new Plan(this, filename, source, edited.updated, state.ChangeId, Hash(edited.current),
                    catalogJson, hash, previous, oldCatalog);
            });
        }

        internal void Apply(Plan expected)
        {
            Locked(delegate {
                Require(expected != null && ReferenceEquals(expected.Owner, this), Conflict);
                string source = ReadToml();
                Require(source == expected.Original, Conflict);
                State state = Load(source, true);
                Require(expected.ChangeId == state.ChangeId, Conflict);
                if (expected.OldCatalog != null) Require(CatalogExists(expected.OldCatalog), BadCatalog);
                bool present = CatalogExists(expected.CatalogHash);
                Require(!present || state.Catalog == expected.CatalogHash || state.UndoCatalog == expected.CatalogHash, Conflict);
                if (expected.Unchanged) {
                    Require(present, BadCatalog);
                    return false;
                }
                var next = new State {
                    ChangeId = Guid.NewGuid().ToString("N"),
                    BeforeHash = Hash(source), AfterHash = Hash(expected.Updated),
                    Provider = expected.Provider, Catalog = expected.CatalogHash,
                    Undoable = true, Original = source, UndoProvider = expected.OldProvider, UndoCatalog = expected.OldCatalog
                };
                Commit(state, next, source, expected.Updated, present ? null : expected.Catalog);
                undoVersion = next.ChangeId;
                return true;
            });
        }

        internal bool IsActive()
        {
            try {
                return Locked(delegate {
                    string source = ReadToml();
                    if (source == null) return false;
                    State state = Load(source, false);
                    if (state.Provider == null || state.Catalog == null) return false;
                    var live = Transform(source, null, null, null, null);
                    return live.active && Hash(live.previous) == state.Provider &&
                        live.priorCatalog == CatalogPath(state.Catalog) && CatalogExists(state.Catalog);
                });
            } catch (Problem) { return false; }
        }

        internal bool CanUndo()
        {
            try {
                undoVersion = Locked(delegate {
                    State state = Load(ReadToml(), false);
                    return state.Undoable ? state.ChangeId : null;
                });
                return undoVersion != null;
            } catch (Problem) { return false; }
        }

        internal void Undo()
        {
            Locked(delegate {
                string source = ReadToml();
                State state = Load(source, true);
                Require(state.Undoable, "暂无可恢复的导入记录。");
                Require(undoVersion == null || undoVersion == state.ChangeId, Conflict);
                Require(Hash(source) == state.AfterHash, Modified);
                Require(CatalogExists(state.Catalog), BadCatalog);
                if (state.UndoCatalog != null) Require(CatalogExists(state.UndoCatalog), BadCatalog);
                var next = new State {
                    ChangeId = Guid.NewGuid().ToString("N"), BeforeHash = state.AfterHash,
                    AfterHash = Hash(state.Original), Provider = state.UndoProvider, Catalog = state.UndoCatalog
                };
                Commit(state, next, source, state.Original, null);
                undoVersion = null;
                return true;
            });
        }

        private static void ValidateCatalog(string model, string json, string key)
        {
            Require(!String.IsNullOrEmpty(json) && Utf8.GetByteCount(json) <= MaxCatalog &&
                !json.Contains(key) && !String.IsNullOrEmpty(model), BadCatalog);
            try {
                var root = Serializer().DeserializeObject(json) as IDictionary<string, object>;
                object list;
                var entries = root != null && root.TryGetValue("models", out list) ? list as IList : null;
                Require(entries != null && entries.Count > 0 && entries.Count <= 64, BadCatalog);
                var names = new HashSet<string>(StringComparer.Ordinal);
                foreach (object entry in entries)
                {
                    var item = entry as IDictionary<string, object>;
                    object value;
                    string id = item != null && item.TryGetValue("slug", out value) ? value as string : null;
                    Require(!String.IsNullOrWhiteSpace(id) && id == id.Trim() && id.Length <= 100 &&
                        !Regex.IsMatch(id, @"[\p{Cc}\p{Cf}\p{Zl}\p{Zp}*""\\]") && names.Add(id), BadCatalog);
                }
                Require(names.Contains(model), BadCatalog);
            } catch (Exception) { throw new Problem(BadCatalog); }
        }

        // Only the exact catalog this application created is eligible for use or removal.
        private string CatalogPath(string hash)
        {
            Require(hash != null && Regex.IsMatch(hash, @"\A[a-f0-9]{64}\z"), BadHistory);
            return Path.Combine(home, "linkbridge-cloud", "models-" + hash.Substring(0, 32) + ".json");
        }

        private bool CatalogExists(string hash)
        {
            var bytes = Read(CatalogPath(hash), MaxCatalog);
            if (bytes == null) return false;
            Require(HashBytes(bytes) == hash, BadCatalog);
            return true;
        }

        internal sealed class State
        {
            public string ChangeId { get; set; }
            public string Provider { get; set; }
            public string Catalog { get; set; }
            public string BeforeHash { get; set; }
            public string AfterHash { get; set; }
            public bool Undoable { get; set; }
            public string Original { get; set; }
            public string UndoProvider { get; set; }
            public string UndoCatalog { get; set; }
            public bool NewCatalog { get; set; }
            internal string UncommittedCatalog;
        }

        private State Restore(byte[] data)
        {
            try {
                byte[] plain = ProtectedData.Unprotect(data, entropy, DataProtectionScope.CurrentUser);
                try {
                    var state = Serializer().Deserialize<State>(Utf8.GetString(plain));
                    Require(state != null && !String.IsNullOrEmpty(state.ChangeId) &&
                        (!state.Undoable || state.BeforeHash == Hash(state.Original)), BadHistory);
                    return state;
                } finally { Array.Clear(plain, 0, plain.Length); }
            } catch (Exception) { throw new Problem(BadHistory); }
        }

        // The encrypted pending file is durable before either live file changes. Only
        // replacing config.toml activates a new immutable content-addressed catalog.
        private State Load(string source, bool recover)
        {
            string uncommitted = null;
            byte[] bytes = Read(pending, MaxCatalog);
            if (bytes != null)
            {
                State next = Restore(bytes);
                if (Hash(source) == next.AfterHash)
                {
                    if (recover) Publish();
                    return next;
                }
                Require(Hash(source) == next.BeforeHash, Modified);
                if (next.NewCatalog) uncommitted = next.Catalog;
                if (recover)
                {
                    if (next.NewCatalog && CatalogExists(next.Catalog))
                        Delete(CatalogPath(next.Catalog), next.Catalog);
                    File.Delete(pending);
                }
            }
            bytes = Read(history, MaxCatalog);
            State stable = bytes == null ? new State() : Restore(bytes);
            stable.UncommittedCatalog = uncommitted;
            return stable;
        }

        private void Publish()
        {
            CheckPath(history);
            CheckPath(pending);
            if (File.Exists(history)) File.Replace(pending, history, null);
            else File.Move(pending, history);
        }

        private void Commit(State previous, State next, string source, string target, string catalog)
        {
            MakeDirectory(home);
            MakeDirectory(backupDir);
            if (next.Catalog != null) MakeDirectory(Path.GetDirectoryName(CatalogPath(next.Catalog)));
            next.NewCatalog = catalog != null;
            byte[] plain = Utf8.GetBytes(Serializer().Serialize(next));
            byte[] cipher;
            try { cipher = ProtectedData.Protect(plain, entropy, DataProtectionScope.CurrentUser); }
            finally { Array.Clear(plain, 0, plain.Length); }
            Write(pending, cipher, null);
            if (catalog != null) Write(CatalogPath(next.Catalog), Utf8.GetBytes(catalog), null);
            if (next.Catalog != null) Require(CatalogExists(next.Catalog), BadCatalog);
            if (target == null) Delete(config, next.BeforeHash);
            else Write(config, Utf8.GetBytes(target), source);
            // A committed operation is recoverable via the authenticated pending state.
            try {
                Publish();
                foreach (var old in new[] { previous.Catalog, previous.UndoCatalog })
                    if (old != null && old != next.Catalog && old != next.UndoCatalog && CatalogExists(old))
                        Delete(CatalogPath(old), old);
            } catch (IOException) { }
              catch (UnauthorizedAccessException) { }
              catch (Problem) { }
        }

        internal sealed class Result
        {
            public string previous { get; set; }
            public string current { get; set; }
            public string priorCatalog { get; set; }
            public string updated { get; set; }
            public bool active { get; set; }
            public string error { get; set; }
        }

        private static Result Transform(string source, string key, string model, string transport, string catalog)
        {
            var request = new { source = source ?? "", key, model, transport, catalog };
            var input = Utf8.GetBytes(Serializer().Serialize(request));
            string directory = Local(Path.Combine(Path.GetTempPath(), "LinkBridge-" + Guid.NewGuid().ToString("N")));
            var file = Path.Combine(directory, "LinkBridge.Toml.exe");
            try {
                MakeDirectory(directory);
                using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("LinkBridge.Toml.exe"))
                using (var tmp = new FileStream(file, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                    stream.CopyTo(tmp);
                var options = new ProcessStartInfo(file) {
                    UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = directory,
                    RedirectStandardOutput = true, RedirectStandardInput = true, RedirectStandardError = true,
                    StandardOutputEncoding = Utf8
                };
                options.EnvironmentVariables.Clear();
                options.EnvironmentVariables["SYSTEMROOT"] = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                using (var process = Process.Start(options))
                {
                    var output = process.StandardOutput.ReadToEndAsync();
                    process.StandardInput.BaseStream.Write(input, 0, input.Length);
                    process.StandardInput.Close();
                    if (!process.WaitForExit(12000)) {
                        process.Kill();
                        throw new Problem(ToolError);
                    }
                    Require(process.ExitCode == 0 && output.Wait(1000), ToolError);
                    var reply = Serializer().Deserialize<Result>(output.Result);
                    Require(reply != null, ToolError);
                    Require(reply.error != "profile", "当前配置档案覆盖了模型设置。请先取消该档案的模型覆盖。");
                    Require(reply.error == null, "现有 config.toml 格式不受支持。原文件没有更改。");
                    return reply;
                }
            } catch (Problem) { throw; }
              catch (Exception) { throw new Problem(ToolError); }
            finally {
                Array.Clear(input, 0, input.Length);
                try { File.Delete(file); Directory.Delete(directory, false); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }

        private static JavaScriptSerializer Serializer()
        {
            return new JavaScriptSerializer { MaxJsonLength = 32 * 1024 * 1024, RecursionLimit = 64 };
        }

        private string ReadToml()
        {
            byte[] content = Read(config, MaxToml);
            return content == null ? null : Utf8.GetString(content);
        }

        private static string Hash(string value)
        {
            return value == null ? null : HashBytes(Utf8.GetBytes(value));
        }

        private static string HashBytes(byte[] bytes)
        {
            using (var h = SHA256.Create())
                return BitConverter.ToString(h.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant();
        }

        private static string Local(string path)
        {
            try {
                Require(!String.IsNullOrEmpty(path) && Regex.IsMatch(path, @"\A[A-Za-z]:[\\/]") &&
                    path.IndexOf(':', 2) < 0, UnsafePath);
                string absolute = Path.GetFullPath(path).TrimEnd('\\');
                Require(absolute.Length > 3 && new DriveInfo(Path.GetPathRoot(absolute)).DriveType == DriveType.Fixed, UnsafePath);
                return absolute;
            } catch (Exception) { throw new Problem(UnsafePath); }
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

        private static void CheckPath(string path)
        {
            if (path == null) return;
            CheckPath(Path.GetDirectoryName(path));
            try { Require((File.GetAttributes(path) & FileAttributes.ReparsePoint) == 0, UnsafePath); }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }

        private static void MakeDirectory(string path)
        {
            CheckPath(path);
            Directory.CreateDirectory(path);
            CheckPath(path);
        }

        private static byte[] Bytes(FileStream stream, int maximum)
        {
            FileInformation info;
            Require(GetFileInformationByHandle(stream.SafeFileHandle, out info) && info.Links == 1 &&
                (info.Attributes & (uint)FileAttributes.ReparsePoint) == 0, UnsafePath);
            Require(stream.Length <= maximum, "本机文件过大，无法安全操作。");
            using (var buffer = new MemoryStream()) {
                stream.CopyTo(buffer);
                return buffer.ToArray();
            }
        }

        private static byte[] Read(string path, int maximum)
        {
            CheckPath(path);
            try {
                using (var stream = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read))
                    return Bytes(stream, maximum);
            }
            catch (FileNotFoundException) { return null; }
            catch (DirectoryNotFoundException) { return null; }
        }

        private static void Delete(string path, string expected)
        {
            CheckPath(path);
            using (var current = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete))
            {
                Require(expected != null && HashBytes(Bytes(current, MaxCatalog)) == expected, Modified);
                File.Delete(path);
            }
        }

        private static FileStream CreatePrivate(string temp)
        {
            var acl = new FileSecurity();
            acl.SetAccessRuleProtection(true, false);
            using (var user = WindowsIdentity.GetCurrent())
                acl.AddAccessRule(new FileSystemAccessRule(user.User, FileSystemRights.FullControl, AccessControlType.Allow));
            return new FileStream(temp, FileMode.CreateNew, FileSystemRights.FullControl,
                                  FileShare.None, 4096, FileOptions.None, acl);
        }

        private static void Write(string path, byte[] content, string expected, bool restricted = false)
        {
            CheckPath(path);
            string temp = Path.Combine(Path.GetDirectoryName(path), ".lb-" + Guid.NewGuid().ToString("N") + ".tmp");
            bool created = false;
            try {
                using (var stream = restricted ? CreatePrivate(temp) : new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    created = true;
                    stream.Write(content, 0, content.Length);
                    stream.Flush(true);
                }
                if (expected == null) File.Move(temp, path);
                else
                {
                    using (var current = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete))
                    {
                        Require(Utf8.GetString(Bytes(current, MaxToml)) == expected, Conflict);
                        File.Replace(temp, path, null);
                    }
                }
                created = false;
            } finally { if (created && File.Exists(temp)) File.Delete(temp); }
        }

        private sealed class Problem : InvalidOperationException
        {
            internal Problem(string message) : base(message) { }
        }

        private static void Require(bool ok, string message)
        {
            if (!ok) throw new Problem(message);
        }

        private static T Locked<T>(Func<T> operation)
        {
            try {
                bool created;
                using (var gate = new Mutex(false, @"Local\LinkBridgeConnect-Direct-v1", out created)) {
                    Require(created, "另一处正在处理 Codex 设置，请稍后再试。");
                    return operation();
                }
            }
            catch (Problem) { throw; }
            catch (Exception) { throw new Problem("无法读写本机配置。请检查文件权限、磁盘空间和文件占用情况。"); }
        }
    }
}
