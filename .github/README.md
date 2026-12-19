<p align="center"><img src="../apps/linkbridge-import/mark.png" width="82" alt="LinkBridge Connect"></p>

# LinkBridge Connect

**LinkBridge Cloud 的 Codex 与 Claude Desktop 连接工具。** 用一个供应商导入多个模型，保留各自可用的推理档位，在 Codex 对话框中切换。安装 Codex 和 Connect 即可使用内置增强功能，无需另装 Codex++。

[下载安装包](https://linkbridgecloud.com/docs/zh-cn/clients/codex/) · [第一次使用](https://linkbridgecloud.com/docs/zh-cn/#codex-start) · [从旧版升级](https://linkbridgecloud.com/docs/zh-cn/clients/codex/#connect-upgrade) · [构建与许可说明](../LINKBRIDGE.md)

## 第一次导入

1. 安装 Codex，在[图文教程](https://linkbridgecloud.com/docs/zh-cn/clients/codex/)下载系统推荐的 Connect。Windows 的 Intel 和 AMD 64 位电脑用 x64，Windows on Arm 用 ARM64。运行安装程序，选择安装位置，在完成页勾选「启用网页导入」。Mac 的 Intel 与 Apple 芯片共用一个 DMG，请把应用拖入「应用程序」，推出安装盘，再从「应用程序」打开。
2. 在 Connect 首页点「启用并打开工作台」，完成系统关联。在网页选择本站 Codex 分组的密钥和模型，点「一键导入」。
3. 在本机核对模型和推理档位，确认后应用。保存正在做的工作，从 Connect 重启 Codex，打开新对话，在输入框旁切换模型。

从 2.1.4 或更早版本升级时，请先退出旧程序和所有导入窗口，再安装新版。旧便携版不会自动删除。网页没有拉起应用时，可从首页选择粘贴 API 密钥或导入加密文件。应用前会备份配置，首页可恢复上次配置。请避免多个工具同时写入 Codex 配置。

## 2.1.5 的变化

- 首次安装 2.1.5 后，Connect 在主窗口打开时自动检查新版本。有新版时，侧栏会显示提醒。点「立即更新」后下载，校验通过后安装并重启 Connect。
- 在设置中可以手动检查更新、关闭自动检查或恢复跳过的版本提醒。检查更新无需 API 密钥。
- 更新前验证本站发布清单的独立签名和安装包的大小、SHA-256。Windows 更新沿用安装目录。Mac 请先将应用放入有写入权限的「应用程序」目录。

## 2.1.4 的变化

- Windows 提供安装向导。可选安装目录，支持开始菜单、桌面快捷方式和卸载。勾选「启用网页导入」可将旧便携版的网页关联更新到安装目录。
- Windows 重复打开导入链接时，复用当前窗口，保护正在确认的预览。应用仍需本人确认。
- Windows 分别提示过期、版本不兼容和剪贴板内容不匹配。若中途复制了其他内容，回到本站点「重新打开 Connect」。也可以导入加密文件。

## 2.1.3 的变化

- 从 Connect 启动 Codex，点侧栏的 LinkBridge Connect。即使原生侧栏收起，页面内的分组目录仍可用。可以在供应商、常规、模型与插件、工具与关于等页面间切换。
- 需要简体中文时，在「外观与阅读」打开「强制中文界面」，保存工作并从 Connect 重启 Codex。可用语言取决于所用版本和拓展。
- 接入 Claude Desktop 时，在工作台选择支持第三方推理的 Anthropic 分组密钥和 Claude Desktop。先完全退出 Claude，核对 Connect 的导入预览后再应用。Claude 和 Codex 分开保存与恢复，旧版本不识别新的 Claude 配置。

## 2.1.2 的变化

- 网页一键导入、加密文件和粘贴密钥都通过 `https://api.linkbridgecloud.com` 获取模型。应用后，Codex 也使用这个地址，供应商名为 **LinkBridge Cloud**。
- 支持旧版加密文件，继续通过主站完成网页导入。已有连接保留原配置。要使用新的 API 地址，请在新版中重新导入并点「应用到 Codex」，保存工作后再重启 Codex。

## 2.1.1 的变化

- 修复同一模型目录包含新旧两种指令格式时整批导入失败的问题。各模型可选的推理强度由实际能力决定。
- 修复 Windows 旧版网页关联迁移和 Mac 启用关联后过早报错的问题。
- Codex 侧栏只保留一个 **Codex++** 入口，可在里面打开任务面板和拓展。移除推荐内容、对应网络请求和输入框下方的附加按钮。
- 在输入框中输入 `/lb` 打开工具，`/lbread` 切换大字阅读，`/lbexport` 导出当前会话。工具插入的测试句需要自己确认发送。

## 源码和构建

这是 [BigPizzaV3/CodexPlusPlus](https://github.com/BigPizzaV3/CodexPlusPlus) 的独立衍生版，感谢原作者和贡献者。Connect 2.1.5 基于 [v2.9.13](https://github.com/BigPizzaV3/CodexPlusPlus/releases/tag/v2.9.13)，有自己的版本号、导入流程和发布渠道。原项目的 [README](../README.md)、历史和版权说明保留在仓库中。项目按 [AGPL-3.0](../LICENSE) 提供。

| 用途 | 入口 |
| --- | --- |
| 对应发行源码 | [源码 ZIP](https://linkbridgecloud.com/download/connect/LinkBridge-Connect-2.1.5-source.zip?route=oss) · [SHA-256](https://linkbridgecloud.com/download/connect/LinkBridge-Connect-2.1.5-source.zip.sha256) · [文件清单](../SOURCE-MANIFEST.sha256) |
| 平台依赖和完整步骤 | [LINKBRIDGE.md](../LINKBRIDGE.md) · [依赖许可](../DEPENDENCY-NOTICES.txt) |
| Windows | 在对应架构的 Developer PowerShell 中运行 `.\scripts\build-linkbridge.ps1` |
| macOS | 按构建说明安装两种 Rust 目标，运行 `bash scripts/build-linkbridge-macos.sh` |

如需按清单逐字节复核，请使用对应发行源码 ZIP。Git 检出会根据平台转换部分脚本的换行符。本站仅分发桌面版所需源码和构建文件。站点后端、用户数据和部署凭据不在发行源码中。反馈问题请遮住密钥、导入链接和个人信息。

### 跟进上游更新

- 专属版本在 `codex/linkbridge` 维护，发布标签使用 `connect-vX.Y.Z`。上游版本号用于记录对应关系。
- 拉取 [上游正式发布](https://github.com/BigPizzaV3/CodexPlusPlus/releases/latest)，在独立分支合入选定的稳定标签，审查导入、配置恢复、更新地址及界面差异。预发布版先独立测试。
- 在隔离目录验证新旧目录格式、多模型切换、网页关联、备份恢复、侧栏和输入框。分别在 Windows x64、Windows ARM64、Apple Silicon 和 Intel Mac 验证启动与导入。
- 从相同源码构建三端产物，复核清单和许可文件，校验下载包后一起更新站点。仓库保留的上游发布工作流不用于本站发行。
