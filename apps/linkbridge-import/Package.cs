using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace LinkBridgeConnect
{
    internal sealed class ModelRow
    {
        public string model { get; set; }
        public int? contextWindow { get; set; }
        public string[] reasoningLevels { get; set; }
        public string defaultReasoningLevel { get; set; }
    }

    internal sealed class ExportConfig
    {
        public int version { get; set; }
        public string target { get; set; }
        public long createdAt { get; set; }
        public string endpoint { get; set; }
        public string apiEndpoint { get; set; }
        public string providerName { get; set; }
        public string apiKey { get; set; }
        public string model { get; set; }
        public string transport { get; set; }
        public ModelRow[] models { get; set; }
    }

    internal sealed class Package
    {
        internal const string Origin = "https://linkbridgecloud.com";
        internal const string ApiOrigin = "https://api.linkbridgecloud.com";
        internal const int MaxFileBytes = 131072;
        internal readonly string Key, Model, Transport;
        internal readonly bool Claude;
        internal readonly ModelRow[] Models;
        internal readonly DateTime Expires;
        internal static readonly string[] Levels = {
            "none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"
        };
        private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
        private static readonly DateTime Epoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);
        private const string Malformed = "配置格式无效或当前版本不支持。请更新 Connect 并从工作台重新导入。";
        private const string Failed = "文件与解锁码不匹配，或文件已损坏。请使用同一次下载的文件和解锁码。";

        internal static void CheckPath(string path)
        {
            if (String.IsNullOrEmpty(path) || !Regex.IsMatch(path, @"\A[A-Za-z]:[\\/][^:]+\.[lL][bB][cC]\z")
                || new DriveInfo(Path.GetPathRoot(path)).DriveType != DriveType.Fixed)
                throw new InvalidOperationException("请在本机硬盘选择下载的 .lbc 文件。");
            var file = new FileInfo(path);
            if (!file.Exists || file.Length < 90 || file.Length > MaxFileBytes ||
                (file.Attributes & FileAttributes.ReparsePoint) != 0) throw new InvalidOperationException(Malformed);
            for (var dir = file.Directory; dir != null; dir = dir.Parent)
                if ((dir.Attributes & FileAttributes.ReparsePoint) != 0)
                    throw new InvalidOperationException("请将文件保存在本机硬盘的普通文件夹中。");
        }

        internal static Package Read(string path, string code)
        {
            CheckPath(path);
            using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                if (stream.Length > MaxFileBytes) throw new InvalidOperationException(Malformed);
                using (var reader = new StreamReader(stream, Utf8, false))
                    return Decode(reader.ReadToEnd(), code, DateTime.UtcNow);
            }
        }

        // The length check is public. Compare all 32 MAC bytes before attempting CBC decryption.
        internal sealed class UnlockException : InvalidOperationException
        {
            internal UnlockException() : base(Failed) { }
        }

        private static byte[] Open(string envelope, string code)
        {
            if (envelope == null || envelope.Length > MaxFileBytes || !envelope.StartsWith("LBC1.", StringComparison.Ordinal))
                throw new InvalidOperationException(Malformed);
            code = (code ?? "").Trim();
            if (!Regex.IsMatch(code, @"\ALBC1-[a-zA-Z0-9_-]{86}\z"))
                throw new InvalidOperationException("请在网页点击「复制解锁码」，粘贴完整的 LBC1- 解锁码。");
            byte[] secret = null, macKey = null, cipherKey = null;
            try
            {
                secret = Convert.FromBase64String(code.Substring(5).Replace('-', '+').Replace('_', '/') + "==");
                var packet = Convert.FromBase64String(envelope.Substring(5));
                if (packet.Length < 64 || packet.Length % 16 != 0 ||
                    Convert.ToBase64String(packet) != envelope.Substring(5) ||
                    Convert.ToBase64String(secret).TrimEnd('=').Replace('+', '-').Replace('/', '_') != code.Substring(5))
                    throw new CryptographicException();
                int end = packet.Length - 32;
                macKey = secret.Skip(32).ToArray();
                using (var hmac = new HMACSHA256(macKey))
                {
                    byte[] prefix = Encoding.ASCII.GetBytes("LBC1");
                    hmac.TransformBlock(prefix, 0, 4, prefix, 0);
                    hmac.TransformFinalBlock(packet, 0, end);
                    int diff = 0;
                    var expected = hmac.Hash;
                    for (int i = 0; i < 32; i++) diff |= expected[i] ^ packet[end + i];
                    if (diff != 0) throw new CryptographicException();
                }
                cipherKey = secret.Take(32).ToArray();
                using (var aes = new AesCryptoServiceProvider {Mode = CipherMode.CBC, Padding = PaddingMode.PKCS7})
                using (var decrypt = aes.CreateDecryptor(cipherKey, packet.Take(16).ToArray()))
                    return decrypt.TransformFinalBlock(packet, 16, end - 16);
            }
            catch (CryptographicException) { throw new UnlockException(); }
            catch (FormatException) { throw new UnlockException(); }
            finally
            {
                foreach (var data in new[]{secret, macKey, cipherKey})
                    if (data != null) Array.Clear(data, 0, data.Length);
            }
        }

        internal static Package Decode(string envelope, string code, DateTime now)
        {
            byte[] data = Open(envelope, code);
            try
            {
                ExportConfig input;
                try
                {
                    var json = new JavaScriptSerializer { MaxJsonLength = MaxFileBytes, RecursionLimit = 8 };
                    input = json.Deserialize<ExportConfig>(Utf8.GetString(data));
                }
                catch (Exception) { throw new InvalidOperationException(Malformed); }
                return new Package(input, now);
            }
            finally { Array.Clear(data, 0, data.Length); }
        }

        internal void CheckTime(DateTime now)
        {
            if (Expires <= now || Expires > now.AddMinutes(17))
                throw new InvalidOperationException("配置已过期或设备时间不准。请核对时间并重新下载，15 分钟内完成导入。");
        }

        private Package(ExportConfig input, DateTime now)
        {
            if (input == null || input.createdAt < 1 || input.createdAt > 253402299899L ||
                !Regex.IsMatch(input.apiKey ?? "", @"\A[A-Za-z0-9_-]{16,512}\z") ||
                !(input.transport == "http" || input.transport == "websocket") ||
                input.models == null || input.models.Length == 0 || input.models.Length > 64)
                throw new InvalidOperationException(Malformed);
            Claude = input.version == 2 && input.target == "claude-desktop";
            if (Claude ? input.transport != "http" || input.providerName != "LinkBridge Cloud" || input.apiEndpoint != ApiOrigin
                       : input.version != 1 || input.target != null)
                throw new InvalidOperationException(Malformed);
            // 旧版 LBC1 只有主站标识。仅校验新增字段，绝不从文件读取请求目的地。
            if ((input.apiEndpoint != null && input.apiEndpoint != ApiOrigin) ||
                (input.providerName != null && input.providerName != "LinkBridge Cloud"))
                throw new InvalidOperationException(Malformed);
            if (input.endpoint != Origin) throw new InvalidOperationException("Connect只接受 LinkBridge Cloud 主站导出的配置。");
            Expires = Epoch.AddSeconds(input.createdAt).AddMinutes(15);
            CheckTime(now);
            var seen = new HashSet<string>(StringComparer.Ordinal);
            foreach (ModelRow row in input.models)
            {
                if (Claude)
                {
                    if (row == null || !IsClaudeModel(row.model) || row.model.Contains(input.apiKey) ||
                        !seen.Add(row.model) || row.contextWindow != null || row.reasoningLevels != null || row.defaultReasoningLevel != null)
                        throw new InvalidOperationException(Malformed);
                    continue;
                }
                if (row == null || row.contextWindow <= 0 || row.contextWindow > 1000000000 ||
                    String.IsNullOrWhiteSpace(row.model) || row.model.Length > 100 ||
                    row.model != row.model.Trim() || Regex.IsMatch(row.model, @"[\p{Cc}\p{Cf}\p{Zl}\p{Zp}*""\\]") ||
                    !seen.Add(row.model) || row.reasoningLevels == null || row.defaultReasoningLevel == null)
                    throw new InvalidOperationException(Malformed);
                var levels = Levels.Where(x => row.reasoningLevels.Contains(x)).ToArray();
                if (levels.Length != row.reasoningLevels.Length ||
                    (levels.Length == 0 ? row.defaultReasoningLevel != "" : !levels.Contains(row.defaultReasoningLevel)))
                    throw new InvalidOperationException(Malformed);
                row.reasoningLevels = levels;
            }
            if (!seen.Contains(input.model)) throw new InvalidOperationException(Malformed);
            Model = input.model;
            Models = input.models;
            Transport = input.transport;
            Key = input.apiKey;
        }

        internal static bool IsClaudeModel(string id)
        {
            return Regex.IsMatch(id ?? "", @"\A(?:anthropic/)?claude-(?:sonnet|opus|haiku|fable)-[A-Za-z0-9][A-Za-z0-9._-]{0,99}\z");
        }
    }
}
