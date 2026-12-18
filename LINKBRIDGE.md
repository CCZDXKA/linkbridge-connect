# LinkBridge Connect 2.1.2

本文件说明 LinkBridge Cloud 于 2026-12-18 制作的 Windows x64、Windows ARM64 与 macOS 通用桌面发行版。原项目为 [BigPizzaV3/CodexPlusPlus v2.9.13](https://github.com/BigPizzaV3/CodexPlusPlus/tree/b078dbe3610da0a7cfbc6be852356f85a818f537)。本发行版由 LinkBridge Cloud 独立维护。上游 README、原作者说明和各组件版权声明保留在源码中。本站版本的构建和使用以本文件为准。

[下载应用](https://linkbridgecloud.com/docs/zh-cn/clients/codex/) · [对应源码](https://linkbridgecloud.com/download/connect/LinkBridge-Connect-2.1.2-source.zip) · [使用教程](https://linkbridgecloud.com/docs/zh-cn/#codex-start)

## 从 2.1.1 或更早版本升级

先退出旧版 Connect，再打开新版本。Windows 用户点击「启用并打开工作台」更新原有网页关联。Mac 用户请先将应用拖入「应用程序」，推出安装盘，再从「应用程序」打开并确认网页关联。启用后回到工作台重新选择模型导入。关闭或重启 Codex 之前请保存工作。

## 本版改动

- 网页一键导入、加密文件和粘贴密钥均使用 `https://api.linkbridgecloud.com` 获取模型目录。确认应用后，Codex 使用同一 API 地址，供应商名固定为 LinkBridge Cloud。本地备注名只用于区分已保存的连接，不改变供应商。旧配置须重新应用才会切换。
- 工作台、密钥管理与文档仍由 `https://linkbridgecloud.com` 提供。保留 LBC1 文件中原有的主站校验，新文件附带的 API 地址与供应商名必须匹配内置值。

- 网页导入支持同一目录里混用两种模型指令格式。网页仍只传模型选择和凭据，指令仅取自本站鉴权后的目录。
- Codex 侧栏只保留 Codex++ 入口，任务面板和拓展移入其中。移除推荐内容及其网络请求。输入框不再添加额外按钮。输入 `/lb` 打开工具菜单，`/lbread` 切换大字阅读，`/lbexport` 导出本机会话。

- 在原管理器中新增「一键导入」首页。原有启动入口移到「启动台」，保留扩展管理、会话工具、供应商、网关、技能、MCP、提示词等页面。扩展兼容性按上游 2.9.13 判断。内置 LinkBridge 命令扩展。
- 加入 `apps/linkbridge-import` 的原生 Windows 和 macOS 配置与恢复窗口。支持首次启用网页导入、粘贴密钥、加密文件和本机连接管理。网页导入需用户主动启用。预览后再确认写入。托管目录、启动标识、快捷方式和部分路径与 Codex++ 分离。关闭上游自动更新和赞助展示。
- 单个提供商使用 Codex 模型目录保留每个模型可用的推理档位与起始档。实际可选项和请求参数受模型、Codex 版本与服务端能力约束。切换前已手选档位的会话可能沿用手选值。
- 程序使用当前用户的 Codex 配置。请避免同时用多个供应商管理工具写同一份配置。恢复入口在「一键导入」。要在 Codex 窗口内使用扩展，请从「启动台」启动或重启 Codex。保存工作再重启。个人账户、第三方服务、额外模型资源和需要授权的功能仍需自行配置。

## 选择系统

- Windows 的 Intel 与 AMD 64 位电脑使用 x64，搭载骁龙等 ARM 处理器的 64 位系统使用 ARM64。选择 ZIP 后先解压，再打开 EXE。两个格式的程序相同。
- Mac 通用版含 Apple 芯片和 Intel 两种架构，最低系统 macOS 12。打开 DMG，将应用拖到“应用程序”后启动。此版仅有本地 ad hoc 签名，没有 Developer ID 签名或 Apple 公证，系统可能阻止打开。Windows 版未做 Authenticode 签名。请从本站获取安装包并核对校验值。
- 导入和恢复共用同一套配置格式与 Rust TOML 编辑器。Windows 通过当前用户的系统加密服务保护密钥，Mac 将本机主密钥放入钥匙串。备份及已保存的连接只用于本机。在 macOS 上停用网页导入会撤销本机授权，系统可能仍显示该应用支持该链接类型。已启用旧版的 Windows 用户可在新版本中重新启用。
- 网页密钥只进入原生确认窗口。手机或浏览器未提供处理器架构时请手动选择目标系统。

## Windows 构建

1. 使用与目标架构一致的 Windows、MSVC Developer PowerShell、Windows SDK、.NET Framework 4.8（ARM64 使用 4.8.1，含系统 csc 和 WPF）、对应架构的 Rust MSVC、Git、Node.js 和 npm。本地 x64 构建使用 Rust 1.100.1、Node.js 25、npm 11。使用较短的本地目录解压，保留目录结构。运行桌面应用需要 Windows WebView2 Runtime。
2. 从源码根目录运行 `.\scripts\build-linkbridge.ps1`。首次构建需访问 npm、Cargo 和 GitHub。依赖由两份 Cargo.lock 与前端 package-lock.json 锁定。x64 的 sherpa-onnx 预编译依赖使用 v1.13.8 的 win-x64-static-MT-Release-lib。可通过 `SHERPA_ONNX_ARCHIVE_DIR` 指定已缓存的原始压缩包所在目录。`-Offline` 仅适用于依赖已完整缓存的环境。不要混用上游自动发布脚本。
3. 脚本先编译 TOML 工具和内置配置窗口，再编译管理器前端与 Rust 可执行文件。输出在 `dist\windows`，附 SHA-256 校验文件。`-ReuseFrontend` 和 `-ReuseImport` 只适用于同一份源码已生成相应产物的增量构建。
4. 可运行 `npm --prefix apps/codex-plus-manager test`、`.\apps\linkbridge-import\tests\RunReleaseCheck.ps1` 和 `cargo test --locked --release --target x86_64-pc-windows-msvc -p codex-plus-manager --lib -- linkbridge::`。导入测试使用模拟数据。上游的测试、示例和 CI 文件为原项目保留，其中面向其他系统或原项目发行包的测试不用于生成本站程序。
5. 用 Python 3.11 或更新版本执行 `python scripts/package-linkbridge-source.py` 可按清单重新打包源码。打包脚本会校验每个文件，修改源码后需先更新 `SOURCE-MANIFEST.sha256`。站点服务、私有配置、账号、密钥、依赖缓存、已编译的产物及签名材料均不在此源码包内。

## Mac 通用版构建

在安装 Xcode 及命令行工具、Node.js 24、npm 和 Rust stable 的 Mac 上运行。先用 `rustup target add aarch64-apple-darwin x86_64-apple-darwin` 安装两种标准库，再执行 `bash scripts/build-linkbridge-macos.sh`。脚本编译两份主程序与 TOML 工具，用 Swift 构建原生导入助手，合并架构，逐层签名并执行沙箱导入测试、磁盘映像挂载及完整性校验。输出位于 `dist/macos`，若有同名 DMG 请先自行归档。

私有构建仓库仅使用 `connect-native.yml`、`test-import.yml`、`connect-mac.yml` 三个手动工作流。先运行 native，再将对应的运行编号作为 `native_run` 交给 Mac 打包流程。它会核对两份产物的源码版本，分别在 Apple 芯片和 Intel 运行器上验证。源码 ZIP 的生成方式见上方第 5 步，适用于所有平台。

## 许可

本衍生作品采用 GNU Affero General Public License v3.0 only，许可原文见 `LICENSE`。保留上游各作者的版权。依赖及其他材料按各自的许可使用，参见 `THIRD_PARTY_NOTICES.md`、`DEPENDENCY-NOTICES.txt`、`apps/linkbridge-import/THIRD-PARTY-NOTICES.txt` 及相应子目录中的说明。源码包中的本地 TLS 测试证书来自上游公开的单元测试夹具，仅供测试。使用本软件应自行评估适用性。许可中载明的免责条款适用。
