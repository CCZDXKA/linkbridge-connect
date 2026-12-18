//! In-memory TOML transform only. No filesystem, network or arguments carrying user data.
use serde_json::{json, Value};
use std::io::{self, Read};
use toml_edit::{value, DocumentMut, InlineTable, Item, Table};

const ID: &str = "linkbridge_cloud";
const OVERRIDES: &[&str] = &[
    "model_reasoning_effort",
    "plan_mode_reasoning_effort",
    "model_context_window",
    "model_auto_compact_token_limit",
    "model_catalog_url",
];

fn owned(doc: &DocumentMut) -> Result<Option<String>, &'static str> {
    let Some(rows) = doc.get("model_providers") else { return Ok(None) };
    let rows = rows.as_table().ok_or("providers")?;
    if rows.is_dotted() {
        return Err("providers");
    }
    let Some(row) = rows.get(ID) else { return Ok(None) };
    let table = row.as_table().ok_or("providers")?;
    // Table::to_string prints scalar entries (including inline tables), not
    // separately declared subtables. Never replace user-added nested tables.
    if table.iter().any(|(_, item)| !item.is_value()) {
        return Err("providers");
    }
    Ok(Some(table.to_string()))
}

fn set_top(doc: &mut DocumentMut, name: &str, content: &str) -> Result<(), &'static str> {
    let mut item = value(content);
    if let Some(original) = doc.get(name) {
        let old = original.as_value().filter(|x| x.is_str()).ok_or("invalid")?;
        if old.as_str() == Some(content) {
            return Ok(());
        }
        *item.as_value_mut().unwrap().decor_mut() = old.decor().clone();
    }
    doc[name] = item;
    Ok(())
}

fn edit(request: Value) -> Result<Value, &'static str> {
    let text = |key: &str| request[key].as_str().ok_or("invalid");
    let original = text("source")?;
    let source = original.trim_start_matches('\u{feff}');
    let mut doc = source.parse::<DocumentMut>().map_err(|_| "parse")?;
    let previous = owned(&doc)?;
    let active = doc.get("model_provider").and_then(Item::as_str) == Some(ID);
    let prior_catalog = doc.get("model_catalog_json").and_then(Item::as_str).map(str::to_owned);
    if let Some(profile) = doc.get("profile").and_then(Item::as_str) {
        if let Some(p) = doc.get("profiles").and_then(|v|v.get(profile)) {
            if ["model", "model_provider", "model_catalog_json"].iter().chain(OVERRIDES.iter()).any(|k|p.get(k).is_some()) {
                return Err("profile");
            }
        }
    }
    if request["key"].is_null() {
        return Ok(json!({"previous":previous, "active":active, "priorCatalog": prior_catalog}));
    }
    set_top(&mut doc, "model_provider", ID)?;
    set_top(&mut doc, "model", text("model")?)?;
    set_top(&mut doc, "model_catalog_json", text("catalog")?)?;
    for &name in OVERRIDES {
        if doc.get(name).is_some_and(|v|!v.is_value()) { return Err("invalid"); }
        doc.remove(name);
    }
    let mut provider = Table::new();
    provider.insert("name", value("LinkBridge Cloud"));
    provider.insert("base_url", value("https://api.linkbridgecloud.com"));
    provider.insert("wire_api", value("responses"));
    provider.insert("requires_openai_auth", value(false));
    provider.insert("supports_websockets", value(text("transport")? == "websocket"));
    provider.insert("experimental_bearer_token", value(text("key")?));
    let mut headers = InlineTable::new();
    headers.insert("x-openai-actor-authorization", "local-image-extension".into());
    provider.insert("http_headers", value(headers));

    if doc.get("model_providers").is_none() {
        let mut rows = Table::new();
        rows.set_implicit(true);
        doc["model_providers"] = Item::Table(rows);
    }
    doc["model_providers"][ID] = Item::Table(provider);
    let mut rendered = doc.to_string();
    if source.contains("\r\n") && !source.replace("\r\n", "").contains('\n') {
        rendered = rendered.replace("\r\n", "\n").replace('\n', "\r\n");
    }
    let checked = rendered.parse::<DocumentMut>().map_err(|_| "parse")?;
    let after = owned(&checked)?.ok_or("invalid")?;
    if original.starts_with('\u{feff}') { rendered.insert(0, '\u{feff}'); }
    Ok(json!({"previous":previous, "current":after, "updated":rendered,
        "active":active, "priorCatalog":prior_catalog}))
}

// On Windows .NET Framework can eagerly write its console encoding's UTF-8
// preamble when constructing Process.StandardInput, before BaseStream.Write.
// Only unframe the JSON request. The user's TOML (including its BOM) is data.
#[cfg(windows)]
fn unframe(bytes: &[u8]) -> &[u8] {
    bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes)
}

#[cfg(all(test, windows))]
#[test]
fn accepts_only_one_optional_transport_preamble() {
    let payload = br#"{"source":"\ufeff","key":null}"#;
    let mut framed = b"\xef\xbb\xbf".to_vec();
    framed.extend_from_slice(payload);
    for raw in [payload.as_slice(), framed.as_slice()] {
        let request: Value = serde_json::from_slice(unframe(raw)).unwrap();
        assert_eq!(request["source"], "\u{feff}");
        assert_eq!(edit(request).unwrap()["active"], false);
    }
    for malformed in [b"\xef\xbb\xbf\xef\xbb\xbf{}".as_slice(), b"{}\xef\xbb\xbf", b"bad{}"] {
        assert!(serde_json::from_slice::<Value>(unframe(malformed)).is_err());
    }
}

fn main() {
    if std::env::args_os().nth(1).as_deref() == Some(std::ffi::OsStr::new("--licenses")) {
        print!("{}", include_str!("../THIRD-PARTY.txt"));
        return;
    }
    std::panic::set_hook(Box::new(|_|{}));
    let mut input = Vec::new();
    let result = io::stdin().take(16*1024*1024).read_to_end(&mut input).map_err(|_|"io")
        .and_then(|_| {
            #[cfg(windows)]
            let input = unframe(&input);
            serde_json::from_slice(&input).map_err(|_|"json")
        })
        .and_then(edit);
    let response = result.unwrap_or_else(|code| json!({"error":code}));
    let _ = serde_json::to_writer(io::stdout(), &response);
}
