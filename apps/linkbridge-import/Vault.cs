using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Web.Script.Serialization;

namespace LinkBridgeConnect
{
    internal sealed class Profile
    {
        public string Key { get; set; }
        public string Name { get; set; }
        public string Transport { get; set; }
        public string Model { get; set; }
        public ModelRow[] Models { get; set; }
    }

    internal sealed class Vault
    {
        private readonly string path;
        private static readonly byte[] Salt = Encoding.UTF8.GetBytes("LinkBridgeConnect/profiles/v1");
        internal Vault(string directory) { path = Path.Combine(directory, "profiles.v1.dpapi"); }

        internal static void Check(string file)
        {
            if (!System.Text.RegularExpressions.Regex.IsMatch(file ?? "", @"\A[A-Za-z]:[\\/][^:]+\z") ||
                new DriveInfo(Path.GetPathRoot(file)).DriveType != DriveType.Fixed) throw new IOException();
            var current = Path.GetFullPath(file);
            var dirs = new Stack<string>();
            while (current!=null) { dirs.Push(current); current=Path.GetDirectoryName(current); }
            try {
                foreach (var part in dirs) if ((File.GetAttributes(part) & FileAttributes.ReparsePoint)!=0) throw new IOException();
            } catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }
        private List<Profile> Access(Profile profile, bool delete)
        {
            try {
                bool created;
                using (var gate = new System.Threading.Mutex(false, @"Local\LinkBridgeConnect-Profiles", out created))
                {
                    if (!created) throw new IOException();
                    Check(path);
                    var json = new JavaScriptSerializer { MaxJsonLength = 4*1024*1024, RecursionLimit = 12 };
                    var all = new List<Profile>();
                    if (File.Exists(path))
                    {
                        if (new FileInfo(path).Length>5*1024*1024) throw new IOException();
                        var bytes = ProtectedData.Unprotect(File.ReadAllBytes(path), Salt, DataProtectionScope.CurrentUser);
                        try { all = json.Deserialize<List<Profile>>(Encoding.UTF8.GetString(bytes)); }
                        finally { Array.Clear(bytes, 0, bytes.Length); }
                        if (all==null || all.Count>64 || all.Any(p=>p==null || p.Key==null || p.Models==null || p.Name==null))
                            throw new IOException();
                    }
                    if (profile==null) return all;
                    Models.CheckKey(profile.Key);
                    if (delete && !all.Any(p=>json.Serialize(p)==json.Serialize(profile))) throw new IOException();
                    all.RemoveAll(x=>x.Key==profile.Key);
                    if (!delete) all.Insert(0,profile);
                    if (all.Count>64) throw new InvalidOperationException("最多记住 64 个连接，请先移除一个。");
                    Directory.CreateDirectory(Path.GetDirectoryName(path));
                    Check(path);
                    byte[] data = Encoding.UTF8.GetBytes(json.Serialize(all));
                    var temp=path+"."+Guid.NewGuid().ToString("N");
                    try {
                        using (var output = File.Open(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                        {
                            var cipher=ProtectedData.Protect(data,Salt,DataProtectionScope.CurrentUser);
                            output.Write(cipher,0,cipher.Length);
                            output.Flush(true);
                        }
                        if (File.Exists(path)) File.Replace(temp,path,null);
                        else File.Move(temp,path);
                    } finally { Array.Clear(data,0,data.Length); if(File.Exists(temp)) File.Delete(temp); }
                    return all;
                }
            } catch (Exception) { throw new InvalidOperationException("无法访问已保存的连接。请检查本机账户、连接数量和目录权限。"); }
        }
        internal List<Profile> List() { return Access(null,false); }
        internal void Save(Profile p) { Access(p,false); }
        internal void Remove(Profile p) { Access(p,true); }
    }
}
