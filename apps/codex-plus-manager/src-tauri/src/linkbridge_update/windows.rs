// SPDX-License-Identifier: AGPL-3.0-only
//! 更新程序本身就是签名清单指定的 NSIS 安装包。先交接、再退出，避免主程序占用文件。
use anyhow::{Context, Result, ensure};
use sha2::{Digest, Sha256};
use std::{
    ffi::{OsStr, OsString},
    fs::{self, File, OpenOptions},
    os::windows::{
        ffi::{OsStrExt, OsStringExt},
        fs::{MetadataExt, OpenOptionsExt},
        io::{AsRawHandle, FromRawHandle, OwnedHandle, RawHandle},
        process::CommandExt,
    },
    path::{Component, Path, PathBuf, Prefix},
    process::{Command, Stdio},
};

const APP: &str = "LinkBridge Connect.exe";
const UNINSTALLER: &str = "Uninstall LinkBridge Connect.exe";
const INSTALL_KEY: &str = r"Software\Microsoft\Windows\CurrentVersion\Uninstall\LinkBridgeConnect";
const NEED_SETUP: &str = "请先用安装向导安装 Connect，再从安装目录启动。";

#[link(name = "advapi32")]
unsafe extern "system" {
    fn RegGetValueW(
        key: isize, subkey: *const u16, name: *const u16, flags: u32,
        kind: *mut u32, data: *mut u16, bytes: *mut u32,
    ) -> i32;
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateEventW(attrs: RawHandle, manual: i32, initial: i32, name: *const u16) -> RawHandle;
    fn GetLastError() -> u32;
    fn WaitForMultipleObjects(count: u32, handles: *const RawHandle, all: i32, ms: u32) -> u32;
    fn GetDriveTypeW(root: *const u16) -> u32;
}

fn wide(text: impl AsRef<OsStr>) -> Vec<u16> {
    text.as_ref().encode_wide().chain([0]).collect()
}

fn install_value(name: &str) -> Result<OsString> {
    let mut buf = [0u16; 1024];
    let mut bytes = std::mem::size_of_val(&buf) as u32;
    // HKEY_CURRENT_USER, RRF_SUBKEY_WOW6464KEY | RRF_RT_REG_SZ.
    let status = unsafe {
        RegGetValueW(
            -2147483647, wide(INSTALL_KEY).as_ptr(), wide(name).as_ptr(), 0x10002,
            std::ptr::null_mut(), buf.as_mut_ptr(), &mut bytes,
        )
    };
    ensure!(status == 0 && bytes >= 4 && bytes % 2 == 0, NEED_SETUP);
    let chars = &buf[..(bytes / 2) as usize];
    ensure!(chars.last() == Some(&0) && !chars[..chars.len()-1].contains(&0), NEED_SETUP);
    Ok(OsString::from_wide(&chars[..chars.len()-1]))
}

fn plain_file(path: &Path) -> Result<()> {
    let mut parts = path.components();
    ensure!(matches!(parts.next(), Some(Component::Prefix(p)) if matches!(p.kind(), Prefix::Disk(_)))
        && matches!(parts.next(), Some(Component::RootDir))
        && parts.all(|part| matches!(part, Component::Normal(name) if !name.encode_wide().any(|c| c == 58))), NEED_SETUP);
    for item in path.ancestors() {
        let metadata = fs::symlink_metadata(item)?;
        ensure!(metadata.file_attributes() & 0x400 == 0, "更新路径不能包含重解析点。");
        if item == path {
            ensure!(metadata.is_file(), NEED_SETUP);
        } else {
            ensure!(metadata.is_dir(), NEED_SETUP);
        }
        if item.parent().is_none() {
            ensure!(matches!(unsafe { GetDriveTypeW(wide(item).as_ptr()) }, 2 | 3), NEED_SETUP);
        }
    }
    Ok(())
}

fn verified_installer(path: &Path, expected: &str) -> Result<File> {
    plain_file(path)?;
    // 启动前再次核对哈希。保持只读共享，直到安装器完成自检、解包并取得本进程句柄。
    let mut file = OpenOptions::new().read(true).share_mode(1).open(path)?;
    let mut hash = Sha256::new();
    std::io::copy(&mut file, &mut hash)?;
    ensure!(format!("{:x}", hash.finalize()) == expected, "安装包校验失败，请重新下载。");
    Ok(file)
}

fn ready_event(pid: u32) -> Result<OwnedHandle> {
    let name = wide(format!(r"Local\LinkBridgeCloud-Connect-Update-{pid}"));
    let handle = unsafe { CreateEventW(std::ptr::null_mut(), 1, 0, name.as_ptr()) };
    let error = unsafe { GetLastError() };
    ensure!(!handle.is_null(), "无法准备更新，请重试。");
    let event = unsafe { OwnedHandle::from_raw_handle(handle) };
    ensure!(error != 183, "更新已在进行中。");
    Ok(event)
}

pub(super) fn launch(installer: &Path, version: &str, sha256: &str) -> Result<()> {
    let exe = std::env::current_exe()?;
    let dir = exe.parent().context(NEED_SETUP)?;
    ensure!(exe.file_name() == Some(OsStr::new(APP))
        && dir == PathBuf::from(install_value("InstallLocation")?)
        && install_value("DisplayVersion")? == env!("CARGO_PKG_VERSION"), NEED_SETUP);
    plain_file(&exe)?;
    plain_file(&dir.join(UNINSTALLER))?;
    let arch = if cfg!(target_arch = "aarch64") { "arm64" } else { "x64" };
    let filename = format!("LinkBridge-Connect-{version}-win-{arch}.exe");
    ensure!(installer.file_name() == Some(OsStr::new(&filename)), "更新文件名或架构不匹配。");
    let _locked = verified_installer(installer, sha256)?;
    let pid = std::process::id();
    let event = ready_event(pid)?;
    // 只有固定开关和数字 PID。安装目录由安装器根据已安装记录和进程路径交叉核对。
    let mut child = Command::new(installer)
        .current_dir(installer.parent().context(NEED_SETUP)?)
        .args(["/S", &format!("/LBCUPDATE={pid}")])
        .stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null())
        .creation_flags(0x08000000)
        .spawn().context("无法启动更新程序。")?;
    let handles = [event.as_raw_handle(), child.as_raw_handle()];
    let result = unsafe { WaitForMultipleObjects(2, handles.as_ptr(), 0, 120_000) };
    // 未交接时安装器不能替换运行中的程序，等待超时后会自动释放临时文件。
    ensure!(result == 0 && child.try_wait()?.is_none(),
        "更新准备失败。请检查安装目录可写、磁盘空间充足且未运行其他安装程序。");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn updater_locks_verified_bytes_and_rejects_conflicts() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("synthetic.exe");
        fs::write(&path, b"synthetic").unwrap();
        let h = format!("{:x}", Sha256::digest(b"synthetic"));
        let locked = verified_installer(&path, &h).unwrap();
        assert!(fs::write(&path, b"changed").is_err());
        drop(locked);
        fs::write(&path, b"changed").unwrap();
        assert!(verified_installer(&path, &h).is_err());
        assert!(plain_file(folder.path()).is_err());
        assert!(plain_file(Path::new(r"..\synthetic.exe")).is_err());
        let _first = ready_event(std::process::id()).unwrap();
        assert!(ready_event(std::process::id()).is_err());
    }
}
