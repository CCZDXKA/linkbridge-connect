using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.RegularExpressions;

namespace LinkBridgeConnect
{
    using Row = Dictionary<string, object>;

    internal sealed partial class DirectStore
    {
        // Separate from Codex and the local proxy's own UUID. Only this profile holds the API key.
        internal sealed class ClaudeDesktop
        {
            internal const string Id = "19f25cf0-e714-4b7f-a9bd-6c62636c6f75";
            private const string Name = "LinkBridge Cloud";
            private const string Changed = "Claude 桌面配置或备份已变化。请先核对配置，再重新导入。";
            private const string OccupiedProfile = "Claude 桌面配置格式异常或同名档案已被修改。已保留原文件。";
            private const string Incomplete = "上次 Claude 导入未完成。请退出 Claude，检查配置文件权限后重试。";
            private readonly string[] paths;
            private readonly string history, pending;
            private readonly byte[] entropy;
            private string undoId;

            internal ClaudeDesktop(string appData, string state)
            {
                string root = Local(appData);
                var targets = new List<string>();
                AddSet(targets,root);
                // Desktop versions differ on Windows app-data virtualization. Never glob
                // for arbitrary Claude-prefixed installation or user-configured directories.
                string packages = Path.Combine(root,"Packages");
                CheckPath(packages);
                if (Directory.Exists(packages))
                {
                    foreach (string dir in Directory.EnumerateDirectories(packages,"*Claude_*")
                             .OrderBy(x=>x,StringComparer.OrdinalIgnoreCase))
                    {
                        if (!Regex.IsMatch(Path.GetFileName(dir),@"\A(?:AnthropicPBC\.)?Claude_pzs8sxrjxfjjc\z", RegexOptions.IgnoreCase))
                            continue;
                        AddSet(targets,Path.Combine(dir,"LocalCache","Local"));
                    }
                }
                paths = targets.ToArray();
                string scope = "LinkBridgeConnect/ClaudeDesktop/v1/" + String.Join("|",paths).ToUpperInvariant();
                entropy = Utf8.GetBytes(scope);
                history = Path.Combine(Local(state),"claude-" + Hash(scope).Substring(0,20) + ".dpapi");
                pending = history + ".pending";
            }

            private static void AddSet(List<string> list,string root)
            {
                string three = Path.Combine(root,"Claude-3p"), library = Path.Combine(three,"configLibrary");
                list.Add(Path.Combine(library,Id+".json"));
                list.Add(Path.Combine(library,"_meta.json"));
                list.Add(Path.Combine(three,"claude_desktop_config.json"));
                list.Add(Path.Combine(root,"Claude","claude_desktop_config.json"));
            }

            internal sealed class Journal
            {
                public string Id { get; set; }
                public string[] Before { get; set; }
                public string[] After { get; set; }
                public bool Undo { get; set; }
            }
            internal sealed class Preview
            {
                internal string[] Original, Edited;
                internal string Prior;
                internal bool Unchanged { get { return Original.SequenceEqual(Edited); } }
            }

            private static Row Parse(string text)
            {
                if(text==null)return new Row();
                try {
                    var row=Serializer().DeserializeObject(text.TrimStart('\uFEFF')) as Row;
                    Require(row!=null,OccupiedProfile);
                    return row;
                } catch(Exception) { throw new Problem(OccupiedProfile); }
            }
            private static object Get(Row row,string key)
            {
                object value;
                return row.TryGetValue(key,out value)?value:null;
            }
            private static List<Row> Entries(Row meta)
            {
                if(!meta.ContainsKey("entries"))return new List<Row>();
                var items=meta["entries"] as object[];
                Require(items!=null && items.All(x=>x is Row),OccupiedProfile);
                return items.Cast<Row>().ToList();
            }

            private static string EditMeta(string text)
            {
                Row meta=Parse(text);
                var list=Entries(meta);
                var ours=list.Where(x=>Equals(Get(x,"id"),Id)).ToList();
                Require(ours.Count<=1 && ours.All(x=>Equals(Get(x,"name"),Name)),OccupiedProfile);
                if(ours.Count==0)list.Add(new Row{{"id",Id},{"name",Name}});
                meta["entries"]=list;
                meta["appliedId"]=Id;
                return Serializer().Serialize(meta);
            }
            private static string EditMode(string text)
            {
                Row config=Parse(text);
                config["deploymentMode"]="3p";
                return Serializer().Serialize(config);
            }

            private string[] Snapshot()
            {
                return paths.Select(path=>{
                    var bytes=Read(path,MaxToml);
                    return bytes==null?null:Utf8.GetString(bytes);
                }).ToArray();
            }

            private Journal Decode(byte[] encrypted)
            {
                if(encrypted==null)return null;
                var plain=ProtectedData.Unprotect(encrypted,entropy,DataProtectionScope.CurrentUser);
                try {
                    var j=Serializer().Deserialize<Journal>(Utf8.GetString(plain));
                    Require(j!=null && j.Before.Length==paths.Length && j.After.Length==paths.Length,Changed);
                    return j;
                } finally { Array.Clear(plain,0,plain.Length); }
            }

            private static bool Matches(Journal j,string[] current)
            {
                return current.Select(Hash).SequenceEqual(j.After);
            }

            internal bool Status(out bool undo)
            {
                undo=false;
                try {
                    bool active=Locked(delegate {
                        undoId=null;
                        Journal j=Decode(Read(pending,MaxCatalog)??Read(history,MaxCatalog));
                        if(j==null)return false;
                        var now=Snapshot();
                        if(j.Undo && Matches(j,now))undoId=j.Id;
                        for(int i=0;i<paths.Length;i+=4) {
                            if(now[i]==null || Hash(now[i])!=j.After[i])return false;
                            var meta=Parse(now[i+1]);
                            if(!Equals(Get(meta,"appliedId"),Id) ||
                                !Entries(meta).Any(e=>Equals(Get(e,"id"),Id)&&Equals(Get(e,"name"),Name)) ||
                                !Equals(Get(Parse(now[i+2]),"deploymentMode"),"3p") ||
                                !Equals(Get(Parse(now[i+3]),"deploymentMode"),"3p"))return false;
                        }
                        return true;
                    });
                    undo=undoId!=null;
                    return active;
                } catch(Problem) { return false; }
            }
            internal Preview Prepare(string key,string primary,string[] selected)
            {
                return Locked(delegate {
                    Require(Regex.IsMatch(key??"",@"\A[A-Za-z0-9_-]{16,512}\z") && selected.Length>=1 && selected.Length<=64 &&
                        selected.Contains(primary) && selected.All(Package.IsClaudeModel) &&
                        selected.Distinct().Count()==selected.Length,Changed);
                    var prior=Recover();
                    var old=Snapshot();
                    var edited=new string[paths.Length];
                    string profile=Serializer().Serialize(new {
                        inferenceProvider="gateway", inferenceGatewayBaseUrl=Package.ApiOrigin,
                        inferenceGatewayApiKey=key, inferenceGatewayAuthScheme="bearer",
                        inferenceModels=selected.OrderByDescending(id=>id==primary).ToArray()
                    });
                    for(int i=0;i<paths.Length;i+=4) {
                        Require(old[i]==null || (prior!=null && Hash(old[i])==prior.After[i]),OccupiedProfile);
                        edited[i]=profile;
                        edited[i+1]=EditMeta(old[i+1]);
                        edited[i+2]=EditMode(old[i+2]);
                        edited[i+3]=EditMode(old[i+3]);
                    }
                    Require(edited.All(x=>Utf8.GetByteCount(x)<=MaxToml),OccupiedProfile);
                    return new Preview{ Original=old, Edited=edited, Prior=prior==null?null:prior.Id };
                });
            }

            private void Replace(int i,string source,string target)
            {
                if(source==target)return;
                MakeDirectory(Path.GetDirectoryName(paths[i]));
                if(target==null)Delete(paths[i],Hash(source));
                else Write(paths[i],Utf8.GetBytes(target),source,i%4==0);
            }
            private void Publish()
            {
                CheckPath(history);
                CheckPath(pending);
                if(File.Exists(history))File.Replace(pending,history,null);
                else File.Move(pending,history);
            }
            private void Rollback(Journal j,byte[] encrypted)
            {
                var current=Snapshot();
                bool complete=true;
                for(int i=paths.Length-1;i>=0;--i) {
                    if(current[i]==j.Before[i])continue;
                    if(Hash(current[i])!=j.After[i]) { complete=false; continue; }
                    try { Replace(i,current[i],j.Before[i]); }
                    catch(Exception) { complete=false; }
                }
                Require(complete && Snapshot().SequenceEqual(j.Before),Incomplete);
                Delete(pending,HashBytes(encrypted));
            }
            private Journal Recover()
            {
                var bytes=Read(pending,MaxCatalog);
                if(bytes!=null) {
                    Journal j=Decode(bytes);
                    if(Matches(j,Snapshot()))Publish();
                    else Rollback(j,bytes);
                }
                return Decode(Read(history,MaxCatalog));
            }
            private void Commit(string[] before,string[] after,bool undoable)
            {
                var journal=new Journal{Id=Guid.NewGuid().ToString("N"),Before=before,After=after.Select(Hash).ToArray(),Undo=undoable};
                var plain=Utf8.GetBytes(Serializer().Serialize(journal));
                byte[] encrypted;
                try { encrypted=ProtectedData.Protect(plain,entropy,DataProtectionScope.CurrentUser); }
                finally { Array.Clear(plain,0,plain.Length); }
                Require(encrypted.Length<=MaxCatalog,OccupiedProfile);
                MakeDirectory(Path.GetDirectoryName(history));
                Write(pending,encrypted,null);
                try {
                    for(int i=0;i<paths.Length;i++)Replace(i,before[i],after[i]);
                    Require(Snapshot().SequenceEqual(after),Changed);
                    Publish();
                } catch(Exception) {
                    try { Rollback(journal,encrypted); }
                    catch(Exception) { throw new Problem(Incomplete); }
                    throw;
                }
            }
            internal void Apply(Preview preview)
            {
                Locked(delegate {
                    var prior=Recover();
                    Require((prior==null?null:prior.Id)==preview.Prior && Snapshot().SequenceEqual(preview.Original),Changed);
                    if(!preview.Unchanged)Commit(preview.Original,preview.Edited,true);
                    return true;
                });
            }
            internal void Undo()
            {
                Locked(delegate {
                    var j=Recover();
                    var now=Snapshot();
                    Require(j!=null && j.Undo && j.Id==undoId && Matches(j,now),Changed);
                    Commit(now,j.Before,false);
                    undoId=null;
                    return true;
                });
            }
        }
    }
}
