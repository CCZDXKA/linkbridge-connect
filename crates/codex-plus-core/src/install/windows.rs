#[cfg(any(windows, test))]
use std::path::Path;
#[cfg(windows)]
use std::path::PathBuf;

use super::{InstallOptions, application_source, install_root_or_default, shortcut_names};

#[cfg(windows)]
use crate::windows_integration as win;

// 便携版没有 NSIS 卸载器，绝不能把下载目录里的任意 uninstall.exe 注册为系统卸载程序。
#[cfg(any(windows, test))]
const ENTRYPOINTS_SUBKEY: &str = r"Software\LinkBridgeCloud\Connect\Entrypoints";
#[cfg(any(windows, test))]
const COMPAT_PROTOCOLS: [&str; 2] = [r"Software\Classes\codexplusplus", r"Software\Classes\dreamskin"];
#[cfg(any(windows, test))]
const OWNER: &str = "LinkBridgeCloud.Connect/2";

#[cfg(any(windows, test))]
pub(super) fn owned_state_path(path: &Path, home: &Path) -> bool {
    home.is_absolute() && path == home.join(".linkbridge-connect")
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WindowsEntrypointPlan {
    pub install_root: String,
    pub silent_shortcut: String,
    pub manager_shortcut: String,
    pub launcher_path: String,
    pub manager_path: String,
    pub icon_path: String,
    pub silent_icon_path: String,
    pub manager_icon_path: String,
    pub uninstaller_path: String,
    pub uninstall_command: String,
    pub quiet_uninstall_command: String,
    pub uninstall_key: String,
    pub legacy_uninstall_key: String,
    pub remove_owned_data: bool,
}

pub fn build_windows_entrypoint_plan(options: &InstallOptions) -> WindowsEntrypointPlan {
    let install_root = install_root_or_default(options);
    let launcher_path = application_source(options);
    let manager_path = launcher_path.clone();
    let shortcut = install_root
        .join(shortcut_names().0)
        .to_string_lossy()
        .into_owned();
    WindowsEntrypointPlan {
        silent_shortcut: shortcut.clone(),
        manager_shortcut: shortcut,
        install_root: install_root.to_string_lossy().to_string(),
        launcher_path: launcher_path.to_string_lossy().to_string(),
        manager_path: manager_path.to_string_lossy().to_string(),
        icon_path: manager_path.to_string_lossy().to_string(),
        silent_icon_path: launcher_path.to_string_lossy().to_string(),
        manager_icon_path: manager_path.to_string_lossy().to_string(),
        uninstaller_path: String::new(),
        uninstall_command: String::new(),
        quiet_uninstall_command: String::new(),
        uninstall_key: String::new(),
        legacy_uninstall_key: String::new(),
        remove_owned_data: options.remove_owned_data,
    }
}

#[cfg(windows)]
pub fn install_shortcuts(options: &InstallOptions) -> anyhow::Result<()> {
    let plan = build_windows_entrypoint_plan(options);
    install_entrypoint(&plan)
}

#[cfg(windows)]
pub(super) fn repair_shortcuts(options: &InstallOptions) -> anyhow::Result<()> {
    let plan = build_windows_entrypoint_plan(options);
    install_entrypoint(&plan)?;
    // 只有用户显式修复入口时才尝试注册兼容链接。站点自己的导入协议独立管理。
    for key in COMPAT_PROTOCOLS {
        register_url_protocol_key(key, &plan.manager_path)?;
    }
    Ok(())
}

#[cfg(windows)]
fn install_entrypoint(plan: &WindowsEntrypointPlan) -> anyhow::Result<()> {
    ensure_safe_target(&plan.manager_path)?;
    let executable = Path::new(&plan.manager_path);
    anyhow::ensure!(
        executable.is_absolute() && executable.is_file(),
        "找不到当前 LinkBridge Connect 程序，请将应用保存到本机后再创建入口。"
    );
    let already_installed = has_existing_installation(win::read_current_user_string_values)?;
    let shortcut = Path::new(&plan.silent_shortcut);
    create_desktop_shortcut_on_first_install(shortcut, already_installed, || {
        create_entrypoint_shortcut(
            shortcut.to_path_buf(),
            PathBuf::from(&plan.launcher_path),
            "打开 LinkBridge Connect",
            PathBuf::from(&plan.silent_icon_path),
        )?;
        let digest = shortcut_digest(shortcut)?;
        win::set_current_user_string_value(ENTRYPOINTS_SUBKEY, "ShortcutHash", &digest)
    })?;
    win::set_current_user_string_value(ENTRYPOINTS_SUBKEY, "Executable", &plan.manager_path)
}

#[cfg(any(windows, test))]
fn ensure_safe_target(executable: &str) -> anyhow::Result<()> {
    anyhow::ensure!(
        !executable.is_empty() && !executable.contains(['%', '"', '\r', '\n', '\0']),
        "请将 LinkBridge Connect 保存到普通本机路径后再创建入口。"
    );
    Ok(())
}

#[cfg(windows)]
fn shortcut_digest(path: &Path) -> anyhow::Result<String> {
    use sha2::{Digest, Sha256};
    use std::os::windows::fs::MetadataExt;
    let meta = std::fs::symlink_metadata(path)?;
    anyhow::ensure!(
        meta.is_file() && meta.file_attributes() & 0x400 == 0 && meta.len() < 1_048_576,
        "桌面快捷方式已改变，将保留原文件。"
    );
    Ok(format!("{:x}", Sha256::digest(std::fs::read(path)?)))
}

#[cfg(any(windows, test))]
fn has_existing_installation(
    mut read_values: impl FnMut(&str) -> anyhow::Result<Vec<(String, Option<String>)>>,
) -> anyhow::Result<bool> {
    Ok(read_values(ENTRYPOINTS_SUBKEY)?.iter().any(|(name, value)| {
        name.eq_ignore_ascii_case("Executable")
            && value.as_ref().is_some_and(|value| !value.is_empty())
    }))
}

/// 仅首次安装补建；后续缺失说明用户选择了无桌面图标，不能用缺失判定首次安装。
#[cfg(any(windows, test))]
fn create_desktop_shortcut_on_first_install(
    path: &Path,
    already_installed: bool,
    create: impl FnOnce() -> anyhow::Result<()>,
) -> anyhow::Result<()> {
    if already_installed {
        return Ok(());
    }
    match std::fs::symlink_metadata(path) {
        Ok(_) => Ok(()),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => create(),
        Err(err) => Err(err.into()),
    }
}

#[cfg(windows)]
pub fn uninstall_shortcuts(options: &InstallOptions) -> anyhow::Result<()> {
    let plan = build_windows_entrypoint_plan(options);
    let values = win::read_current_user_string_values(ENTRYPOINTS_SUBKEY)?;
    if !has_value(&values, "Executable", &plan.manager_path) {
        return Ok(());
    }
    let shortcut = Path::new(&plan.silent_shortcut);
    if let Ok(digest) = shortcut_digest(shortcut)
        && has_value(&values, "ShortcutHash", &digest)
    {
        std::fs::remove_file(shortcut)?;
    }
    for key in COMPAT_PROTOCOLS {
        remove_url_protocol_if_owned(key, &plan.manager_path)?;
    }
    win::delete_current_user_key(ENTRYPOINTS_SUBKEY)
}

#[cfg(not(windows))]
pub fn install_shortcuts(_options: &InstallOptions) -> anyhow::Result<()> {
    anyhow::bail!("Windows shortcuts are only supported on Windows")
}

#[cfg(not(windows))]
pub fn uninstall_shortcuts(_options: &InstallOptions) -> anyhow::Result<()> {
    anyhow::bail!("Windows shortcuts are only supported on Windows")
}

#[cfg(windows)]
fn create_entrypoint_shortcut(
    path: PathBuf,
    target: PathBuf,
    description: &str,
    icon: PathBuf,
) -> anyhow::Result<()> {
    crate::windows_integration::create_shortcut(&crate::windows_integration::ShortcutSpec {
        working_directory: target.parent().map(Path::to_path_buf),
        path,
        target,
        arguments: String::new(),
        description: description.to_string(),
        icon: Some(icon),
        show_minimized: false,
    })
}

#[cfg(any(windows, test))]
fn has_value(items: &[(String, Option<String>)], name: &str, expected: &str) -> bool {
    items
        .iter()
        .any(|(k, v)| k.eq_ignore_ascii_case(name) && v.as_deref() == Some(expected))
}

#[cfg(any(windows, test))]
fn registration_matches(
    values: &[(String, Option<String>)],
    command: &[(String, Option<String>)],
    manager_path: &str,
) -> bool {
    values.len() == 3
        && command.len() == 1
        && has_value(values, "LinkBridgeCloud.Owner", OWNER)
        && has_value(values, "", "URL:LinkBridge Connect")
        && has_value(values, "URL Protocol", "")
        && has_value(command, "", &format!(r#""{manager_path}" "%1""#))
}

#[cfg(windows)]
fn owned_protocol(key: &str, manager_path: &str) -> anyhow::Result<bool> {
    let command = format!(r"{key}\shell\open\command");
    if win::user_key_shape(key) != Some((1, 3))
        || win::user_key_shape(&format!(r"{key}\shell")) != Some((1, 0))
        || win::user_key_shape(&format!(r"{key}\shell\open")) != Some((1, 0))
        || win::user_key_shape(&command) != Some((0, 1))
    {
        return Ok(false);
    }
    Ok(registration_matches(
        &win::read_current_user_string_values(key)?,
        &win::read_current_user_string_values(&command)?,
        manager_path,
    ))
}

#[cfg(windows)]
fn remove_staged_class(stage: &str) -> anyhow::Result<()> {
    anyhow::ensure!(stage.starts_with("_LinkBridgeConnect-"), "非法临时协议登记");
    for suffix in [r"\shell\open\command", r"\shell\open", r"\shell", ""] {
        win::delete_current_user_key(&format!(r"Software\Classes\{stage}{suffix}"))?;
    }
    Ok(())
}

#[cfg(windows)]
fn register_url_protocol_key(key: &str, manager_path: &str) -> anyhow::Result<()> {
    let scheme = key.rsplit('\\').next().unwrap_or_default();
    if !win::protocol_slot_free(scheme) {
        return Ok(());
    }
    // 在非法 URI 名称下准备完整的临时树，绝不对既有处理程序直接写值。
    let stage = format!("_LinkBridgeConnect-{}", uuid::Uuid::new_v4().simple());
    let staged_key = format!(r"Software\Classes\{stage}");
    let publish = || -> anyhow::Result<()> {
        win::set_current_user_string_value(&staged_key, "LinkBridgeCloud.Owner", OWNER)?;
        win::set_current_user_string_value(&staged_key, "", "URL:LinkBridge Connect")?;
        win::set_current_user_string_value(&staged_key, "URL Protocol", "")?;
        win::set_current_user_string_value(
            &format!(r"{staged_key}\shell\open\command"),
            "",
            &format!(r#""{manager_path}" "%1""#),
        )?;
        anyhow::ensure!(
            owned_protocol(&staged_key, manager_path)? && win::protocol_slot_free(scheme),
            "协议登记已变化，保留现有设置。"
        );
        win::rename_user_class(&stage, scheme)
    };
    if let Err(error) = publish() {
        remove_staged_class(&stage)?;
        return Err(error);
    }
    Ok(())
}

#[cfg(windows)]
fn remove_url_protocol_if_owned(key: &str, manager_path: &str) -> anyhow::Result<()> {
    if !owned_protocol(key, manager_path)? {
        return Ok(());
    }
    let scheme = key.rsplit('\\').next().unwrap_or_default();
    let stage = format!("_LinkBridgeConnect-{}", uuid::Uuid::new_v4().simple());
    win::rename_user_class(scheme, &stage)?;
    // 再次验证已经摘下的树。若前后发生变化，原样恢复，不删用户改动。
    if !matches!(
        owned_protocol(&format!(r"Software\Classes\{stage}"), manager_path),
        Ok(true)
    ) {
        win::rename_user_class(&stage, scheme)?;
        anyhow::bail!("兼容协议登记已被修改，已保留。");
    }
    remove_staged_class(&stage)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deleted_desktop_shortcuts_stay_absent_on_upgrade_or_repair() {
        let root = tempfile::tempdir().unwrap();
        let desktop = root.path().join("Desktop");
        std::fs::create_dir(&desktop).unwrap();
        // 安装记录来自另一个目录；空桌面不代表首次安装。
        let installed = has_existing_installation(|key| {
            Ok(if key == ENTRYPOINTS_SUBKEY {
                vec![("Executable".into(), Some("C:/Apps/LinkBridge.exe".into()))]
            } else {
                Vec::new()
            })
        })
        .unwrap();
        for name in ["LinkBridge Connect.lnk", "Codex++.lnk"] {
            let shortcut = desktop.join(name);
            create_desktop_shortcut_on_first_install(&shortcut, installed, || {
                std::fs::write(&shortcut, b"new shortcut")?;
                Ok(())
            })
            .unwrap();
            assert!(!shortcut.exists());
        }
    }

    #[test]
    fn first_install_creates_missing_shortcuts_and_preserves_existing_ones() {
        let root = tempfile::tempdir().unwrap();
        let installed = has_existing_installation(|_| Ok(Vec::new())).unwrap();
        let shortcut = root.path().join("LinkBridge Connect.lnk");
        create_desktop_shortcut_on_first_install(&shortcut, installed, || {
            std::fs::write(&shortcut, b"original shortcut")?;
            Ok(())
        })
        .unwrap();
        create_desktop_shortcut_on_first_install(&shortcut, installed, || {
            std::fs::write(&shortcut, b"replacement shortcut")?;
            Ok(())
        })
        .unwrap();
        assert_eq!(std::fs::read(&shortcut).unwrap(), b"original shortcut");
    }

    #[test]
    fn linkbridge_entrypoints_ignore_codex_plus_plus_installation() {
        let installed = has_existing_installation(|key| {
            assert_eq!(key, r"Software\LinkBridgeCloud\Connect\Entrypoints");
            Ok(Vec::new())
        }).unwrap();
        assert!(!installed);
        let root = tempfile::tempdir().unwrap();
        let upstream = root.path().join("Codex++.lnk");
        std::fs::write(&upstream, "upstream").unwrap();
        let own = root.path().join(shortcut_names().0);
        create_desktop_shortcut_on_first_install(&own, installed, || {
            std::fs::write(&own, "ours")?;
            Ok(())
        }).unwrap();
        assert_eq!(std::fs::read(&upstream).unwrap(), b"upstream");
        assert_eq!(std::fs::read(&own).unwrap(), b"ours");
    }

    #[test]
    fn linkbridge_compat_protocols_require_exact_owner_and_command() {
        let own = r"C:\Tools\renamed app.exe";
        let values = vec![
            ("LinkBridgeCloud.Owner".into(), Some(OWNER.into())),
            ("".into(), Some("URL:LinkBridge Connect".into())),
            ("URL Protocol".into(), Some("".into())),
        ];
        let command = vec![("".into(), Some(format!(r#""{own}" "%1""#)))];
        assert!(registration_matches(&values, &command, own));
        assert!(!registration_matches(&values[1..], &command, own));
        assert!(!registration_matches(&values, &command, r"D:\Codex++\codex-plus-plus.exe"));
        assert!(ensure_safe_target(own).is_ok());
        assert!(ensure_safe_target(r"C:\%1\app.exe").is_err());
        assert!(ensure_safe_target("C:\\dir\\\" /bad").is_err());
        assert_eq!(COMPAT_PROTOCOLS.len(), 2);
        assert!(!COMPAT_PROTOCOLS.iter().any(|k| k.ends_with("linkbridgeconnect")));
    }

    #[test]
    fn linkbridge_data_removal_only_allows_the_default_home_child() {
        let root = tempfile::tempdir().unwrap();
        let home = root.path();
        assert!(owned_state_path(&home.join(".linkbridge-connect"), home));
        assert!(!owned_state_path(home, home));
        for name in [".codex-session-delete", ".codex", "Codex++", "elsewhere/.linkbridge-connect"] {
            assert!(!owned_state_path(&home.join(name), home));
        }
    }

    #[test]
    fn empty_install_location_does_not_block_first_install() {
        assert!(
            !has_existing_installation(|_| {
                Ok(vec![("Executable".into(), Some(String::new()))])
            })
            .unwrap()
        );
    }
}
