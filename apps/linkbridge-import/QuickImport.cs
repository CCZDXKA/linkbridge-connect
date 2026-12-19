using System;
using System.Text.RegularExpressions;

namespace LinkBridgeConnect
{
    internal static class QuickImport
    {
        private const string Prefix = "linkbridgeconnect://import/v1/";
        private const string ClipPrefix = "LBCQ1.";
        private const int ShareLength = 86;
        private const string Retry = "剪贴板中的导入信息已改变。请回到工作台点「重新打开 Connect」，等待预览出现。也可以下载加密配置后导入。";

        private static byte[] ParseShare(string value)
        {
            if (!Regex.IsMatch(value, @"\A[a-zA-Z0-9_-]{85}[AQgw]\z"))
                throw new InvalidOperationException(Retry);
            return Convert.FromBase64String(value.Replace('-', '+').Replace('_', '/') + "==");
        }

        // Neither channel alone carries a usable credential or file unlock code.
        // Do not access the clipboard for a malformed or unrelated protocol launch.
        internal static bool Accepts(string uri)
        {
            return uri != null && uri.StartsWith(Prefix, StringComparison.OrdinalIgnoreCase) &&
                uri.Length == Prefix.Length + ShareLength &&
                Regex.IsMatch(uri.Substring(Prefix.Length), @"\A[a-zA-Z0-9_-]{85}[AQgw]\z");
        }

        internal static Package Read(string uri, Func<string> readClipboard)
        {
            if (!Accepts(uri))
                throw new InvalidOperationException("无法识别此链接。请回到 LinkBridge Cloud 网页重新导入。");
            byte[] share = ParseShare(uri.Substring(Prefix.Length));
            byte[] mask = null;
            try
            {
                string text = readClipboard();
                int pos = ClipPrefix.Length + ShareLength;
                if (text == null || text.Length > Package.MaxFileBytes + pos + 1 || text.Length <= pos + 1 ||
                    !text.StartsWith(ClipPrefix, StringComparison.Ordinal) || text[pos] != '.')
                    throw new InvalidOperationException(Retry);
                mask = ParseShare(text.Substring(ClipPrefix.Length, ShareLength));
                for (int i = 0; i < share.Length; ++i) share[i] ^= mask[i];
                string code = "LBC1-" + Convert.ToBase64String(share).TrimEnd('=').Replace('+','-').Replace('/','_');
                try { return Package.Decode(text.Substring(pos + 1), code, DateTime.UtcNow); }
                catch (Package.UnlockException) { throw new InvalidOperationException(Retry); }
            }
            finally
            {
                Array.Clear(share, 0, share.Length);
                if (mask != null) Array.Clear(mask, 0, mask.Length);
            }
        }
    }
}
