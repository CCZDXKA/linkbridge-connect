using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace LinkBridgeConnect
{
    using Row = Dictionary<string, object>;

    internal sealed class Choice
    {
        internal string Name, Effort;
        internal string[] Levels;
        internal int? Window;
        internal Row Entry;
        internal bool Selected;
        internal ModelRow Save()
        {
            return new ModelRow { model = Name, contextWindow = Window, reasoningLevels = Levels, defaultReasoningLevel = Effort };
        }
    }

    internal sealed class Models
    {
        private const string Invalid = "模型目录不完整。请确认使用本站 Codex 分组的密钥，稍后再试。";
        internal const string Url = Package.ApiOrigin + "/v1/models?format=codex";
        internal const string ClaudeUrl = Package.ApiOrigin + "/v1/models";
        internal const int Limit = 64;
        private const int MaxBytes = 16 * 1024 * 1024;
        private readonly HttpClient http;

        internal Models(HttpMessageHandler handler = null)
        {
            http = new HttpClient(handler ?? new HttpClientHandler {
                AllowAutoRedirect = false, UseCookies = false, UseDefaultCredentials = false,
                AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
            }) { Timeout = TimeSpan.FromSeconds(30), MaxResponseContentBufferSize = MaxBytes };
        }

        internal static void CheckKey(string key)
        {
            if (!Regex.IsMatch(key ?? "", @"\A[A-Za-z0-9_-]{16,512}\z"))
                throw new InvalidOperationException("请粘贴在 LinkBridge Cloud 创建的完整 API 密钥。");
        }

        internal async Task<List<Choice>> Fetch(string key, CancellationToken cancel, bool claude = false)
        {
            CheckKey(key);
            using (var request = new HttpRequestMessage(HttpMethod.Get, claude ? ClaudeUrl : Url))
            {
                request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
                request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", key);
                request.Headers.CacheControl = new CacheControlHeaderValue { NoStore = true };
                using (var result = await http.SendAsync(request, cancel).ConfigureAwait(false))
                {
                    if (result.StatusCode == HttpStatusCode.Unauthorized || result.StatusCode == HttpStatusCode.Forbidden)
                        throw new InvalidOperationException("密钥无法访问模型。请检查密钥状态和分组权限。");
                    if (!result.IsSuccessStatusCode)
                        throw new InvalidOperationException("暂时无法获取模型。请稍后再试（HTTP " + (int)result.StatusCode + "）。");
                    byte[] data = await result.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
                    cancel.ThrowIfCancellationRequested();
                    string json = new UTF8Encoding(false, true).GetString(data);
                    return claude ? ParseClaude(json, key) : Parse(json, key);
                }
            }
        }

        private static JavaScriptSerializer Json() { return new JavaScriptSerializer { MaxJsonLength = MaxBytes, RecursionLimit = 64 }; }
        internal static List<Choice> ParseClaude(string data, string key)
        {
            const string message = "没有可直连的 Claude 桌面模型。请确认密钥分组，使用模型别名时可在工作台选择 CC Switch。";
            object[] records;
            try { records = Get(Json().DeserializeObject(data) as Row, "data") as object[]; }
            catch (Exception) { throw new InvalidOperationException(message); }
            if (records == null || records.Length > 1024) throw new InvalidOperationException(message);
            var names = records.OfType<Row>().Select(row => Get(row,"id") as string)
                .Where(id => Package.IsClaudeModel(id) && !id.Contains(key)).Distinct(StringComparer.Ordinal);
            var choices = names.Select(id => new Choice { Name = id, Levels = new string[0], Effort = "" }).ToList();
            if (choices.Count == 0) throw new InvalidOperationException(message);
            return choices;
        }
        private static object Get(Row row, string name)
        {
            object result;
            return row != null && row.TryGetValue(name, out result) ? result : null;
        }
        private static int? Window(object number)
        {
            return number is int && (int)number > 0 && (int)number <= 1000000000 ? (int?)number : null;
        }
        internal static List<Choice> Parse(string data, string key)
        {
            Row response;
            try { response = Json().DeserializeObject(data) as Row; }
            catch (Exception) { throw new InvalidOperationException(Invalid); }
            var records = Get(response, "models") as object[];
            if (records == null || records.Length > 1024) throw new InvalidOperationException(Invalid);
            var choices = new List<Choice>();
            var names = new HashSet<string>(StringComparer.Ordinal);
            foreach (Row row in records.OfType<Row>())
            {
                var name = Get(row, "slug") as string;
                var visibility = Get(row, "visibility") as string;
                if (visibility != null && visibility != "list" || Object.Equals(Get(row, "supported_in_api"), false) ||
                    String.IsNullOrWhiteSpace(name) || name != name.Trim() || name.Length > 100 ||
                    Regex.IsMatch(name, @"[\p{Cc}\p{Cf}\p{Zl}\p{Zp}*""\\]") || !names.Add(name)) continue;
                var options = Get(row, "supported_reasoning_levels") as object[] ?? new object[0];
                var values = new List<Row>();
                foreach (var level in Package.Levels)
                {
                    var raw = options.FirstOrDefault(x => (x as string ?? Get(x as Row, "effort") as string) == level);
                    if (raw == null) continue;
                    var option = raw as Row ?? new Row { { "effort", level } };
                    if (!(Get(option, "description") is string)) option["description"] = level;
                    values.Add(option);
                }
                if (options.Length > 0 && values.Count == 0) continue;
                var levels = values.Select(r => (string)r["effort"]).ToArray();
                string start = Get(row, "default_reasoning_level") as string;
                if (!levels.Contains(start)) start = levels.Contains("medium") ? "medium" : levels.FirstOrDefault() ?? "";
                if (String.IsNullOrEmpty(Get(row, "display_name") as string)) row["display_name"] = name;
                // 新版站点生成的记录可能只有 model_messages，旧版 Codex 仍读取顶层字段。
                // 只使用鉴权目录内的模板，不从网页导入包接受指令。
                if (Get(row,"base_instructions") == null) {
                    string template = Get(Get(row,"model_messages") as Row,"instructions_template") as string;
                    if (!String.IsNullOrWhiteSpace(template)) row["base_instructions"] = template;
                }
                if (!(Get(row,"base_instructions") is string) || !(Get(row,"shell_type") is string) ||
                    !(Get(row,"truncation_policy") is Row)) throw new InvalidOperationException(Invalid);
                int? size = Window(Get(row, "context_window")), max = Window(Get(row, "max_context_window"));
                if (size.HasValue && max.HasValue) size = Math.Min(size.Value, max.Value);
                if (size.HasValue) row["context_window"] = size.Value;
                row["supported_reasoning_levels"] = values.ToArray();
                if (Json().Serialize(row).Contains(key)) throw new InvalidOperationException(Invalid);
                choices.Add(new Choice { Name=name, Window=size, Effort=start, Levels=levels, Entry=row });
            }
            if (choices.Count == 0) throw new InvalidOperationException("没有发现可用模型。请检查密钥是否绑定了支持 Codex 的分组。");
            return choices;
        }

        // Reconcile with today's authenticated manifest. Never take tools or instructions from a link.
        internal static string Select(List<Choice> catalog, ModelRow[] requested, string preferred)
        {
            if (requested != null)
            {
                if (requested.Length == 0 || requested.Length > Limit || requested.Any(x=>x==null) ||
                    requested.Any(x => !catalog.Any(m => m.Name == x.model)) ||
                    !requested.Any(x=>x.model==preferred))
                    throw new InvalidOperationException("原配置中的部分模型已不可用。请回工作台重新选择模型。");
                foreach (var earlier in requested)
                {
                    var item = catalog.Single(x=>x.Name==earlier.model);
                    item.Selected = true;
                    if (!String.IsNullOrEmpty(earlier.defaultReasoningLevel)) {
                        if (!item.Levels.Contains(earlier.defaultReasoningLevel))
                            throw new InvalidOperationException("起始推理档位已变更。请在工作台刷新模型后重新导入。");
                        item.Effort = earlier.defaultReasoningLevel;
                    }
                }
                return preferred;
            }
            foreach (var item in catalog.Take(Limit)) item.Selected = true;
            return catalog.First().Name;
        }

        internal static string Render(IEnumerable<Choice> choices, string primary, string transport)
        {
            var selected = choices.Where(c=>c.Selected).ToList();
            if (selected.Count == 0 || selected.Count > Limit || !selected.Any(c=>c.Name == primary) ||
                selected.Select(c=>c.Name).Distinct().Count()!=selected.Count || (transport!="http" && transport!="websocket"))
                throw new InvalidOperationException("请选择 1 至 64 个模型，并设定一个默认模型。");
            var entries = new List<Row>();
            foreach (var model in selected.OrderByDescending(c=>c.Name == primary))
            {
                var row = new Row(model.Entry);
                row["priority"] = entries.Count + 1;
                if (model.Levels.Length != 0) {
                    if (!model.Levels.Contains(model.Effort)) throw new InvalidOperationException(Invalid);
                    row["default_reasoning_level"] = model.Effort;
                }
                if (transport == "http") row["prefer_websockets"] = false;
                entries.Add(row);
            }
            string text = Json().Serialize(new { models=entries });
            if (Encoding.UTF8.GetByteCount(text)>MaxBytes) throw new InvalidOperationException("模型列表过大，请减少选中的模型。");
            return text;
        }
    }
}
