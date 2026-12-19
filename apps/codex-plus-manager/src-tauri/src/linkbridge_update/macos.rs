// SPDX-License-Identifier: AGPL-3.0-only
//! 在主界面退出前完成 DMG 校验与暂存，只有明确交接后才允许替换。
use std::{
    io::{BufRead, BufReader, Write},
    path::Path,
    process::{Command, Stdio},
    sync::mpsc,
    time::Duration,
};

use anyhow::{Context, bail};

pub(super) fn launch(installer: &Path, version: &str, sha256: &str) -> anyhow::Result<()> {
    let executable = std::env::current_exe()?.canonicalize()?;
    let app = executable
        .ancestors()
        .nth(3)
        .context("请先将 LinkBridge Connect 拖入应用程序，再打开更新。")?;
    if !executable.ends_with("LinkBridge Connect.app/Contents/MacOS/LinkBridgeConnect")
        || app.starts_with("/Volumes")
        || app.components().any(|c| c.as_os_str() == "AppTranslocation")
    {
        bail!("请先将 LinkBridge Connect 拖入应用程序，推出安装盘后从应用程序打开。");
    }
    let helper = app.join("Contents/Helpers/LinkBridgeUpdate");
    if helper.canonicalize().ok().as_deref() != Some(helper.as_path()) || !helper.is_file() {
        bail!("找不到内置更新助手，请重新安装完整的 LinkBridge Connect。");
    }
    let signed = Command::new("/usr/bin/codesign")
        .args(["--verify", "--strict"])
        .arg(&helper)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .context("无法验证 Mac 更新助手。")?;
    if !signed.success() {
        bail!("内置更新助手签名无效，请重新安装完整的 LinkBridge Connect。");
    }
    let mut child = Command::new(helper)
        .arg(installer.canonicalize()?)
        .args([version, sha256, env!("CARGO_PKG_VERSION")])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .context("无法启动 Mac 更新助手。")?;
    let mut input = child.stdin.take().context("无法连接更新助手。")?;
    let output = child.stdout.take().context("无法读取更新状态。")?;
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let mut status = String::new();
        let _ = BufReader::new(output).read_line(&mut status);
        let _ = tx.send(status);
        let _ = child.wait();
    });
    // 失败或超时会关闭管道，助手收到 EOF 时只清理暂存，不会安装。
    let status = rx
        .recv_timeout(Duration::from_secs(240))
        .context("准备更新超时，当前版本已保留。")?;
    if status.trim() != "READY" {
        if let Some(message) = status.trim().strip_prefix("ERROR ") {
            bail!("{message}");
        }
        bail!("Mac 未能准备更新，当前版本已保留。请检查磁盘空间与安装目录的写入权限。");
    }
    input
        .write_all(b"Y")
        .context("未能交接更新，当前版本已保留。")?;
    Ok(())
}
