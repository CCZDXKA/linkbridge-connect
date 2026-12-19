//! LinkBridge Connect 桌面发行版。网页密钥始终留在原生确认窗，不经过 WebView。
use serde::{Deserialize, Serialize};

#[derive(Debug, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ImportStatus {
    web_enabled: bool,
    active: bool,
    can_undo: bool,
    #[serde(default)]
    claude_active: bool,
    #[serde(default)]
    can_undo_claude: bool,
    available: bool,
}

fn argument(action: &str) -> Result<&'static str, String> {
    match action {
        "web" => Ok("--web"),
        "key" => Ok("--key"),
        "file" => Ok("--file"),
        "restore" => Ok("--restore"),
        "restore-claude" => Ok("--restore-claude"),
        "profiles" => Ok("--profiles"),
        "disable" => Ok("--disable"),
        _ => Err("不支持此导入操作。".into()),
    }
}

// 安装器操作不经过 WebView，不允许附加参数或转发任意助手指令。
#[cfg(windows)]
fn installer_argument(arg: &std::ffi::OsStr) -> Option<&'static str> {
    match arg.to_str()? {
        "--enable-import-only" => Some("--enable"),
        "--disable-import-only" => Some("--disable-current"),
        _ => None,
    }
}

#[cfg(windows)]
pub fn installer_exit_code(args: &[std::ffi::OsString]) -> Option<i32> {
    let arg = installer_argument(args.get(1)?)?;
    if args.len() != 2 {
        return Some(2);
    }
    Some(if windows::run(arg).is_ok() { 0 } else { 1 })
}

#[cfg(windows)]
mod windows {
    use std::fs::{self, File, OpenOptions};
    use std::io::{Read, Write};
    use std::os::windows::fs::{MetadataExt, OpenOptionsExt};
    use std::os::windows::process::CommandExt;
    use std::path::{Path, PathBuf};
    use std::process::{Command, Stdio};
    use std::time::{Duration, Instant};

    use anyhow::{ensure, Context};
    use codex_plus_core::user_dirs::BaseDirs;

    const PAYLOAD: &[u8] = include_bytes!("../../../linkbridge-import/dist/LinkBridge.Import.exe");
    const NAME: &str = "LinkBridge.Import.exe";

    fn safe(path: &Path) -> anyhow::Result<()> {
        for parent in path.ancestors() {
            let info = fs::symlink_metadata(parent)?;
            ensure!(info.file_attributes() & 0x400 == 0, "redirected path");
        }
        Ok(())
    }

    // 每个构建的受控目录只存一个 EXE。已存在文件绝不覆盖，启动期间保持只读句柄。
    fn stage(local: &Path) -> anyhow::Result<(PathBuf, File)> {
        use std::sync::Mutex;
        static GATE: Mutex<()> = Mutex::new(());
        let _lock = GATE.lock().map_err(|_| anyhow::anyhow!("busy"))?;
        ensure!(local.is_absolute(), "nonlocal");
        safe(local)?;
        let mut root=local.to_owned();
        for name in ["LinkBridgeCloud", "Connect", "runtime", env!("CARGO_PKG_VERSION")] {
            root.push(name);
            if !root.try_exists()? { fs::create_dir(&root)?; }
            safe(&root)?;
        }
        let target=root.join(NAME);
        if !target.try_exists()? {
            let mut file=OpenOptions::new().write(true).create_new(true).share_mode(0).open(&target)?;
            file.write_all(PAYLOAD)?;
            file.sync_all()?;
        }
        safe(&target)?;
        for item in fs::read_dir(&root)? {
            ensure!(item?.file_name() == NAME, "unexpected component");
        }
        let mut handle=OpenOptions::new().read(true).share_mode(1).open(&target)?;
        ensure!(handle.metadata()?.is_file() && handle.metadata()?.len() == PAYLOAD.len() as u64, "size");
        let mut bytes=Vec::with_capacity(PAYLOAD.len());
        handle.read_to_end(&mut bytes)?;
        ensure!(bytes == PAYLOAD, "verification failed");
        Ok((target,handle))
    }

    pub(super) fn run(arg: &'static str) -> Result<Vec<u8>, String> {
        let err = || "无法打开内置配置窗口。请检查 .NET Framework 4.8、本机目录与下载包完整性。".to_string();
        let dirs=BaseDirs::new().ok_or_else(err)?;
        let local=dirs.data_local_dir();
        if codex_plus_core::test_sandbox::active_home().is_some() && arg!="--status" {
            return Err("预览环境禁止更改本机设置。".into());
        }
        let (path,_verified)=stage(local).map_err(|_| err())?;
        let mut cmd=Command::new(&path);
        cmd.current_dir(path.parent().ok_or_else(err)?)
            .arg(arg).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null())
            .creation_flags(0x08000000);
        if let Some(home)=codex_plus_core::test_sandbox::active_home() {
            cmd.env("CODEX_HOME",home.join(".codex"));
        }
        let mut child=cmd.spawn().map_err(|_| err())?;
        if matches!(arg, "--status" | "--web" | "--disable" | "--enable" | "--disable-current") {
            let start=Instant::now();
            while child.try_wait().map_err(|_| err())?.is_none() {
                if start.elapsed() > Duration::from_secs(40) {
                    let _=child.kill();
                    let _=child.wait();
                    return Err("检测超时。请重新检查当前状态。".into());
                }
                std::thread::sleep(Duration::from_millis(35));
            }
        }
        let out=child.wait_with_output().context("native import").map_err(|_| err())?;
        if !out.status.success() {
            return Err(if out.status.code() == Some(4) {
                "网页导入设置有冲突，或浏览器未能打开。请检查现有协议，也可直接粘贴密钥。".to_string()
            } else {err()});
        }
        Ok(out.stdout)
    }

    #[test]
    fn only_exact_embedded_component_can_run() {
        let root=tempfile::tempdir().unwrap();
        let runtime=root.path().join("LinkBridgeCloud/Connect/runtime");
        let previous=runtime.join("2.1.2").join(NAME);
        fs::create_dir_all(previous.parent().unwrap()).unwrap();
        fs::write(&previous,b"previous runtime").unwrap();
        let (path,handle)=stage(root.path()).unwrap();
        assert_eq!(path,runtime.join(env!("CARGO_PKG_VERSION")).join(NAME));
        assert_eq!(fs::read(previous).unwrap(),b"previous runtime");
        assert_eq!(fs::read(&path).unwrap(),PAYLOAD);
        drop(handle);
        fs::write(path.with_extension("exe.config"),b"unexpected").unwrap();
        assert!(stage(root.path()).is_err());
        let root=tempfile::tempdir().unwrap();
        let (path,handle)=stage(root.path()).unwrap();
        drop(handle);
        fs::write(&path,b"foreign").unwrap();
        assert!(stage(root.path()).is_err());
        assert_eq!(fs::read(path).unwrap(),b"foreign");
    }
}

#[cfg(target_os = "macos")]
mod macos {
    use std::process::{Command, Stdio};
    use std::time::{Duration, Instant};
    use std::path::{Path, PathBuf};

    // 只从本应用包内启动固定组件。网页和前端都不能传入路径、密钥或协议参数。
    fn component(executable: &Path) -> Option<PathBuf> {
        let macos = executable.parent()?;
        let contents = macos.parent()?;
        if !macos.ends_with("MacOS") || !contents.ends_with("Contents") {
            return None;
        }
        Some(contents.join("Helpers/LinkBridge Import.app/Contents/MacOS/LinkBridgeImport"))
    }

    pub(super) fn run(arg: &'static str) -> Result<Vec<u8>, String> {
        let err = || "无法打开内置配置窗口，请从完整的 Mac 安装包重新安装。".to_owned();
        if codex_plus_core::test_sandbox::active_home().is_some() {
            return Err("预览环境禁止更改本机设置。".into());
        }
        let exe = std::env::current_exe().map_err(|_| err())?;
        let path = component(&exe).ok_or_else(err)?;
        if !path.is_file() || path.canonicalize().ok().as_ref() != Some(&path) {
            return Err(err());
        }
        let helper = path.parent().and_then(Path::parent).and_then(Path::parent).ok_or_else(err)?;
        let valid = Command::new("/usr/bin/codesign")
            .args(["--verify", "--strict"]).arg(helper)
            .stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null())
            .status().map_err(|_| err())?;
        if !valid.success() { return Err(err()); }
        let mut child = Command::new(&path).arg(arg)
            .current_dir(helper)
            .stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null())
            .spawn().map_err(|_| err())?;
        if arg == "--status" {
            let start = Instant::now();
            while child.try_wait().map_err(|_| err())?.is_none() {
                if start.elapsed() > Duration::from_secs(15) {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err("读取状态超时。".into());
                }
                std::thread::sleep(Duration::from_millis(35));
            }
        }
        let out = child.wait_with_output().map_err(|_| err())?;
        if !out.status.success() { return Err(err()); }
        Ok(out.stdout)
    }

    #[test]
    fn only_resolves_components_inside_macos_bundle() {
        assert!(component(Path::new("/tmp/LinkBridgeConnect")).is_none());
        let root = Path::new("/Applications/LinkBridge Connect.app/Contents");
        assert_eq!(component(&root.join("MacOS/LinkBridgeConnect")),
                   Some(root.join("Helpers/LinkBridge Import.app/Contents/MacOS/LinkBridgeImport")));
    }
}

#[cfg(windows)]
use windows::run;
#[cfg(target_os = "macos")]
use macos::run;

#[tauri::command]
pub async fn linkbridge_status() -> Result<ImportStatus, String> {
    #[cfg(any(windows, target_os = "macos"))]
    return tauri::async_runtime::spawn_blocking(|| {
        let data=run("--status")?;
        serde_json::from_slice::<ImportStatus>(&data).map_err(|_|"无法核对导入状态。".to_owned())
    }).await.map_err(|_|"读取状态失败。".to_owned())?;
    #[cfg(not(any(windows, target_os = "macos")))]
    Ok(ImportStatus { available: false, can_undo: false, web_enabled: false, active: false, claude_active: false, can_undo_claude: false })
}

#[tauri::command]
pub async fn linkbridge_open(action: String) -> Result<(), String> {
    let arg=argument(&action)?;
    #[cfg(any(windows, target_os = "macos"))]
    return tauri::async_runtime::spawn_blocking(move || run(arg).map(|_| ()))
        .await.map_err(|_|"打开导入窗口失败。".to_owned())?;
    #[cfg(not(any(windows, target_os = "macos")))]
    { let _=arg; Err("此系统尚不支持内置导入。".into()) }
}

// 上游更新包的程序标识、授权和协议与本站不同，阻止其覆盖此发行版。
#[tauri::command]
pub fn check_update() -> serde_json::Value {
    serde_json::json!({"status":"not_checked","message":"请在 LinkBridge Cloud 查看版本。",
        "payload":{"updateAvailable":false,"currentVersion":env!("CARGO_PKG_VERSION")}})
}

#[tauri::command]
pub fn perform_update() -> Result<(),String> {
    Err("请从 LinkBridge Cloud 下载此发行版。".into())
}

#[tauri::command]
pub fn download_update() -> Result<(),String> { perform_update() }

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    #[cfg(windows)]
    fn installer_does_not_forward_arbitrary_actions() {
        assert_eq!(installer_argument("--enable-import-only".as_ref()), Some("--enable"));
        assert_eq!(installer_argument("--disable-import-only".as_ref()), Some("--disable-current"));
        assert_eq!(installer_argument("--web".as_ref()), None);
        assert_eq!(installer_exit_code(&["app".into(),"--enable-import-only".into(),"extra".into()]), Some(2));
        assert!(argument("--enable-import-only").is_err());
    }

    #[test]
    fn accepts_only_fixed_import_actions() {
        for op in ["web","disable","profiles","key","restore","restore-claude","file"] {
            assert_eq!(argument(op).unwrap(),format!("--{op}"));
        }
        for bad in ["status","--web","web --key","","C:\\app.exe","https://example.invalid","restore\n"] {
            assert!(argument(bad).is_err());
        }
    }
    #[test]
    fn status_has_no_credential_fields_and_upstream_updates_are_disabled() {
        let mut state=serde_json::json!({"available":true,"active":false,"canUndo":true,"webEnabled":true});
        let old=serde_json::from_value::<ImportStatus>(state.clone()).unwrap();
        assert!(!old.claude_active && !old.can_undo_claude);
        state["claudeActive"]=serde_json::json!(true);
        state["canUndoClaude"]=serde_json::json!(true);
        let parsed=serde_json::from_value::<ImportStatus>(state.clone()).unwrap();
        assert_eq!(serde_json::to_value(parsed).unwrap(),state);
        let mut bad=state;
        bad["key"]=serde_json::json!("fixture");
        assert!(serde_json::from_value::<ImportStatus>(bad).is_err());
        assert_eq!(check_update()["payload"]["updateAvailable"], false);
        assert_eq!(check_update()["payload"]["currentVersion"], env!("CARGO_PKG_VERSION"));
        assert!(perform_update().is_err() && download_update().is_err());
    }
}
