//! LinkBridge's updater deliberately has no interface for passing URLs, paths
//! or installer options from JavaScript. Download only after a manual action.
#[cfg(target_os = "macos")]
mod macos;
mod release;
#[cfg(windows)]
mod windows;

use anyhow::{Context, Result, ensure};
use release::{Asset, Release};
use reqwest::{Client, StatusCode, Url};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File},
    io::{BufWriter, Write},
    path::{Path, PathBuf},
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};
use tauri::Emitter;

const VERSION: &str = env!("CARGO_PKG_VERSION");
const SITE: &str = "https://linkbridgecloud.com";
const FEED: &str = "/docs/downloads/connect-stable.json";
const OSS: &str = "linkbridge-download.oss-cn-shanghai.aliyuncs.com";
static RUNNING: AtomicBool = AtomicBool::new(false);

fn client() -> Result<Client> {
    Client::builder()
        .https_only(true)
        .user_agent(concat!("LinkBridge-Connect/", env!("CARGO_PKG_VERSION")))
        .redirect(reqwest::redirect::Policy::none())
        .connect_timeout(Duration::from_secs(12))
        .read_timeout(Duration::from_secs(45))
        .build()
        .context("无法连接更新服务。")
}

async fn fetch(client: &Client) -> Result<Release> {
    let mut response = client
        .get(format!("{SITE}{FEED}"))
        .header("Cache-Control", "no-cache")
        .timeout(Duration::from_secs(30))
        .send()
        .await
        .context("暂时无法检查更新，请稍后重试。")?;
    ensure!(
        response.status() == StatusCode::OK,
        "更新清单暂不可用，请稍后重试。"
    );
    let mut data = Vec::new();
    while let Some(chunk) = response.chunk().await.context("更新清单下载中断。")? {
        ensure!(
            data.len() + chunk.len() <= release::LIMIT,
            "更新清单大小异常。"
        );
        data.extend_from_slice(&chunk);
    }
    Release::decode(&data).context("无法验证 LinkBridge Connect 更新签名。已停止更新。")
}

fn describe(r: &Release) -> Result<Value> {
    let file = r.native()?;
    let available = r.newer(VERSION)?;
    Ok(
        json!({"status":"ok","currentVersion":VERSION,"latestVersion":r.version,
        "updateAvailable":available,"assetName":file.name,"assetSize":file.size,
        "releaseSummary":r.summary,
        "message":if available { "发现新版 LinkBridge Connect。" } else { "已是最新版本。" }}),
    )
}

#[tauri::command]
pub async fn check_update() -> Value {
    let result: Result<Value> = async { describe(&fetch(&client()?).await?) }.await;
    result.unwrap_or_else(|e| {
        json!({"status":"failed","message":e.to_string(),
        "currentVersion":VERSION,"updateAvailable":false})
    })
}

// 网关只可把固定文件重定向到同站 CDN，或上海私有 OSS 的相同对象。
fn destination(name: &str, location: &str) -> Result<Url> {
    let url = Url::parse(SITE)?.join(location).context("下载地址无效。")?;
    ensure!(
        url.scheme() == "https"
            && url.port().is_none()
            && url.username().is_empty()
            && url.password().is_none()
            && url.fragment().is_none()
            && ((url.host_str() == Some(OSS) && url.path() == format!("/downloads/{name}"))
                || (url.host_str() == Some("linkbridgecloud.com")
                    && url.path() == format!("/connect-cdn/{name}")
                    && url.query().is_none())),
        "未识别的更新下载地址。"
    );
    Ok(url)
}

fn progress(app: &tauri::AppHandle, stage: &str, n: u64, total: u64) {
    let _ = app.emit_to(
        crate::MAIN_WINDOW_LABEL,
        "update-progress",
        json!({"stage":stage,"downloadedBytes":n,"totalBytes":total,"percent":n*100/total}),
    );
}

fn cache_dir() -> Result<PathBuf> {
    let base = directories::BaseDirs::new().context("无法找到用户目录。")?;
    Ok(base.cache_dir().join("LinkBridge Connect").join("updates"))
}

// NSIS 交接时会占用自身。只在下次启动清理本程序生成的单一旧安装文件。
#[cfg(windows)]
pub fn cleanup() {
    let Ok(root) = cache_dir() else { return };
    let Ok(dirs) = fs::read_dir(root) else { return };
    let arch = if cfg!(target_arch = "aarch64") {
        "arm64"
    } else {
        "x64"
    };
    for entry in dirs.flatten() {
        if !entry.file_type().is_ok_and(|ty| ty.is_dir())
            || !entry
                .file_name()
                .to_string_lossy()
                .starts_with("connect-stage-")
        {
            continue;
        }
        let file = entry
            .path()
            .join(format!("LinkBridge-Connect-{VERSION}-win-{arch}.exe"));
        if file.symlink_metadata().is_ok_and(|m| m.is_file()) && fs::remove_file(file).is_ok() {
            let _ = fs::remove_dir(entry.path());
        }
    }
}

async fn download(
    app: &tauri::AppHandle,
    client: &Client,
    asset: &Asset,
    path: &Path,
) -> Result<()> {
    let initial = client
        .get(format!("{SITE}/download/connect/{}?route=oss", asset.name))
        .timeout(Duration::from_secs(30))
        .send()
        .await
        .context("无法请求更新安装包。")?;
    ensure!(
        initial.status() == StatusCode::FOUND,
        "下载服务暂不可用，请稍后重试。"
    );
    let location = initial
        .headers()
        .get(reqwest::header::LOCATION)
        .and_then(|s| s.to_str().ok())
        .context("下载地址无效。")?;
    let url = destination(&asset.name, location)?;
    let mut response = client
        .get(url)
        .timeout(Duration::from_secs(1800))
        .send()
        .await
        .context("无法连接下载服务，请稍后重试。")?;
    ensure!(
        response.status() == StatusCode::OK
            && response.content_length().is_none_or(|n| n == asset.size),
        "更新包暂不可用或大小不符，已停止更新。"
    );
    let file = File::create_new(path).context("无法创建临时更新文件。")?;
    let mut writer = BufWriter::with_capacity(256 * 1024, file);
    let mut bytes = 0u64;
    let mut hash = Sha256::new();
    let mut percent = 0;
    while let Some(chunk) = response
        .chunk()
        .await
        .context("下载中断，当前版本仍可用。")?
    {
        bytes += chunk.len() as u64;
        ensure!(bytes <= asset.size, "更新文件超出预期大小。");
        writer
            .write_all(&chunk)
            .context("写入安装包失败，请检查剩余空间。")?;
        hash.update(&chunk);
        if bytes * 100 / asset.size > percent {
            percent = bytes * 100 / asset.size;
            progress(app, "downloading", bytes, asset.size);
        }
    }
    writer.flush().context("写入安装包失败。")?;
    writer.get_ref().sync_all().context("保存安装包失败。")?;
    progress(app, "verifying", bytes, asset.size);
    asset.validate(bytes, hash)
}

async fn install(app: &tauri::AppHandle, version: String) -> Result<()> {
    let client = client()?;
    let release = fetch(&client).await?;
    ensure!(
        release.selected(&version, VERSION),
        "可用版本已变化，请重新检查更新。"
    );
    let asset = release.native()?;
    let root = cache_dir()?;
    fs::create_dir_all(&root).context("无法准备更新缓存。")?;
    ensure!(
        fs2::available_space(&root).unwrap_or(u64::MAX) > asset.size * 3 + 128 * 1024 * 1024,
        "磁盘空间不足，请先清理空间。"
    );
    let dir = tempfile::Builder::new()
        .prefix("connect-stage-")
        .tempdir_in(root)
        .context("无法准备临时更新目录。")?;
    let path = dir.path().join(&asset.name);
    progress(app, "downloading", 0, asset.size);
    download(app, &client, asset, &path).await?;
    progress(app, "launching", asset.size, asset.size);
    let sha = asset.sha256.clone();
    tauri::async_runtime::spawn_blocking(move || -> Result<()> {
        #[cfg(windows)]
        {
            windows::launch(&path, &version, &sha)?;
            let _ = dir.keep();
        }
        #[cfg(target_os = "macos")]
        {
            macos::launch(&path, &version, &sha)?;
            drop(dir);
        }
        #[cfg(not(any(windows, target_os = "macos")))]
        {
            let _ = (dir, path, sha);
            anyhow::bail!("当前系统暂不支持更新。");
        }
        Ok(())
    })
    .await
    .context("无法启动更新任务。")??;
    Ok(())
}

#[tauri::command]
pub async fn perform_update(
    window: tauri::WebviewWindow,
    app: tauri::AppHandle,
    version: String,
) -> Value {
    if window.label() != crate::MAIN_WINDOW_LABEL || RUNNING.swap(true, Ordering::AcqRel) {
        return json!({"status":"failed","message":"请在 Connect 主窗口查看更新进度。"});
    }
    match install(&app, version).await {
        Ok(()) => {
            // 安装器确认接管后才触发已有的正常退出流程，保留代理与本地服务的收尾操作。
            crate::manager_exit_app(app);
            json!({"status":"ok","message":"正在重启 LinkBridge Connect。"})
        }
        Err(error) => {
            RUNNING.store(false, Ordering::Release);
            json!({"status":"failed","message":error.to_string()})
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn only_same_artifact_on_signed_mirror_or_local_cdn() {
        let name = "LinkBridge-Connect-2.1.6-win-x64.exe";
        let local = format!("/connect-cdn/{name}");
        assert!(destination(name, &local).is_ok());
        assert!(destination(name, &format!("https://{OSS}/downloads/{name}?signed=test")).is_ok());
        for bad in [
            format!("https://other.invalid{local}"),
            format!("http://{OSS}/downloads/{name}"),
            format!("https://{OSS}:444/downloads/{name}"),
            format!("{local}?redirect=test"),
            format!("{local}.zip"),
            format!("https://{OSS}/downloads/CodexPlusPlus.exe"),
        ] {
            assert!(destination(name, &bad).is_err());
        }
    }
    #[test]
    fn production_key_is_embedded() {
        use base64::Engine;
        assert_eq!(
            base64::engine::general_purpose::STANDARD
                .decode(include_str!("linkbridge_update/public-key.txt").trim())
                .unwrap()
                .len(),
            32
        );
    }
    #[test]
    #[ignore = "publisher validation of the signed output for this exact release"]
    fn verify_packaged_feed() {
        let data = fs::read(std::env::var_os("LINKBRIDGE_VERIFY_FEED").unwrap()).unwrap();
        let release = Release::decode(&data).unwrap();
        assert_eq!(release.version, VERSION);
        assert_eq!(describe(&release).unwrap()["updateAvailable"], false);
        assert!(release.selected(VERSION, "2.1.4"));
    }
}
