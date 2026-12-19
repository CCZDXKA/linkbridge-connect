# LinkBridge Connect 2.1.5

本文件说明 LinkBridge Cloud 于 2026-12-19 制作的 Windows x64、Windows ARM64 与 macOS 通用桌面发行版。原项目为 [BigPizzaV3/CodexPlusPlus v2.9.13](https://github.com/BigPizzaV3/CodexPlusPlus/tree/b078dbe3610da0a7cfbc6be852356f85a818f537)。本发行版由 LinkBridge Cloud 独立维护。上游 README、原作者说明和各组件版权声明保留在源码中。本站版本的构建和使用以本文件为准。

[下载应用](https://linkbridgecloud.com/docs/zh-cn/clients/codex/) · [对应源码](https://linkbridgecloud.com/download/connect/LinkBridge-Connect-2.1.5-source.zip) · [使用教程](https://linkbridgecloud.com/docs/zh-cn/#codex-start)

## 应用内更新

2.1.5 起，打开 Connect 后会在后台检查本站稳定版。发现更新时侧栏会提示版本号。保存工作，确认没有正在进行的导入或本地任务，点击更新。在完成安装后 Connect 会重新打开。也可以在设置中关闭自动检查，随后手动检查。

- 只在用户确认时下载。Windows 安装版沿用原目录，Mac 需从可写的本地应用目录运行。系统权限提示仍由操作系统决定。
- 检查更新不使用 API 密钥，不发送会话内容。下载仍遵循本站的流量限制及备用线路。网络或验签失败时，当前程序继续运行。
- 只识别内置公钥签名的 LinkBridge Connect 发布清单。不会安装 Codex++ 的上游发行版。

## 从 2.1.4 或更早版本升级

先保存工作并退出旧版 LinkBridge Connect。升级保留已保存的连接和现有 Codex 配置。

- Windows 下载与处理器对应的 EXE，打开安装向导，选择安装位置和快捷方式。完成页勾选「启用网页导入」并启动 Connect。ZIP 中也提供同一安装程序。若提示冲突，请检查处理网页导入的程序。也可以从首页导入加密文件。
- Mac 将新版拖入「应用程序」，推出安装盘，再从「应用程序」打开并确认网页关联。若系统仍指向旧副本，先退出旧版并检查安装位置。

如需将旧配置切换到默认 API 地址，回到工作台重新选择模型并导入，在预览中核对后点击「应用到 Codex」。完全退出 Codex，再从「启动台」启动并新建对话。

Codex 继续使用原来的 v1 导入格式。Claude Desktop 需要 2.1.3 或更高版本，新格式仍使用 LBC1 加密，解密后校验 v2 与目标应用。旧版会拒绝该配置。升级后请重新启用网页导入，再回工作台操作。网页导出和文件解锁均须在 15 分钟内完成。

## 2.1.4 的变化

Windows 网页和本机导入共用确认窗口。已在核对模型或编辑时，重新打开会将当前窗口置前，防止覆盖操作。若需更换配置，请先退出原预览。旧版曾经将不支持的 Claude Desktop 配置和过期信息误报为剪贴板错配。更新后请完成网页关联迁移，关闭旧的导入窗口，再回工作台重新发起。

## 桌面功能

- 网页一键导入、加密文件和粘贴密钥均支持 Codex 与 Claude Desktop。首页分别显示本机配置状态并提供独立的恢复按钮。
- Codex 侧栏和设置页统一显示 LinkBridge Connect。使用目录切换页面或设置分组，中文界面优先使用所选语言。
- 保留扩展、已保存的连接和原有命令。Windows 可以从 2.1.2 更新网页关联。Mac 会核对实际接收链接的应用副本。

## 接入 Claude Desktop

1. 安装并打开支持第三方网关模式的 Claude Desktop，保存工作后完全退出。在 LinkBridge Connect 首页点击「启用并打开工作台」。
2. 在工作台选择 Claude Desktop、允许桌面端使用的 Anthropic 分组密钥和可用的原生 Claude 模型。点击「一键导入」，在浏览器确认打开 Connect。收到配置前不要复制其他内容。如需模型别名或本地路由，选择 CC Switch 并按其提示配置。
3. 在 Connect 核对供应商 LinkBridge Cloud、线路和模型，再点击「应用到 Claude Desktop」。首项模型排在列表开头。重新打开 Claude Desktop，在 Code 或 Cowork 中选择模型。具体入口和可用功能取决于桌面版本和组织策略。首页指示本机配置是否匹配，不能据此判断请求是否成功。
4. 需要回退时，先退出 Claude Desktop，点击首页的「恢复 Claude 配置」。Codex 使用独立的「恢复 Codex 配置」。每个应用保留最近一次导入前的备份。文件在导入后被其他工具改动时，助手会停止覆盖。

Claude Desktop 使用第三方网关模式。Windows 使用当前用户的本地应用数据目录，并兼容受支持的商店包目录。Mac 使用 `~/Library/Application Support`。助手会在 `Claude` 和 `Claude-3p` 下设置 `claude_desktop_config.json` 的 `deploymentMode`，并在 `Claude-3p/configLibrary` 里登记及选中独立的 LinkBridge Cloud 档案。其他网关档案保留，Claude Code 命令行的配置不受影响。请避免多个工具同时管理这些文件。

## Codex 导入与扩展

- 网页一键导入、加密文件和粘贴密钥均使用 `https://api.linkbridgecloud.com` 获取模型目录。确认应用后，Codex 使用同一 API 地址，供应商名固定为 LinkBridge Cloud。本地备注名只用于区分已保存的连接，不改变供应商。旧配置须重新应用才会切换。
- 工作台、密钥管理与文档仍由 `https://linkbridgecloud.com` 提供。保留 LBC1 文件中原有的主站校验，新文件附带的 API 地址与供应商名必须匹配内置值。

- 网页导入支持同一目录里混用两种模型指令格式。网页仍只传模型选择和凭据，指令仅取自本站鉴权后的目录。
- 在 Codex 侧栏打开 LinkBridge Connect 可进入任务面板和扩展。输入 `/lb` 打开工具菜单，`/lbread` 切换大字阅读，`/lbexport` 导出本机会话。

- 在原管理器中新增「一键导入」首页。原有启动入口移到「启动台」，保留扩展管理、会话工具、供应商、网关、技能、MCP、提示词等页面。扩展兼容性按上游 2.9.13 判断。内置 LinkBridge 命令扩展。
- 加入 `apps/linkbridge-import` 的原生 Windows 和 macOS 配置与恢复窗口。支持首次启用网页导入、粘贴密钥、加密文件和本机连接管理。网页导入需用户主动启用。预览后再确认写入。托管目录、启动标识、快捷方式和部分路径与 Codex++ 分离。关闭上游自动更新和赞助展示。
- 单个提供商使用 Codex 模型目录保留每个模型可用的推理档位与起始档。实际可选项和请求参数受模型、Codex 版本与服务端能力约束。切换前已手选档位的会话可能沿用手选值。
- 程序使用当前用户的 Codex 配置。请避免同时用多个供应商管理工具写同一份配置。恢复入口在「一键导入」。要在 Codex 窗口内使用扩展，请从「启动台」启动或重启 Codex。保存工作再重启。个人账户、第三方服务、额外模型资源和需要授权的功能仍需自行配置。

## 选择系统

- Windows 的 Intel 与 AMD 64 位电脑使用 x64，搭载骁龙等 ARM 处理器的 64 位系统使用 ARM64。选择 ZIP 后先解压，再打开 EXE。两个格式的程序相同。
- Mac 通用版含 Apple 芯片和 Intel 两种架构，最低系统 macOS 12。打开 DMG，将应用拖到“应用程序”后启动。此版仅有本地 ad hoc 签名，没有 Developer ID 签名或 Apple 公证，系统可能阻止打开。Windows 版未做 Authenticode 签名。请从本站获取安装包并核对校验值。
- Codex 配置由 Rust TOML 编辑器处理，Claude Desktop 使用独立的 JSON 配置。Windows 通过当前用户的系统加密服务保护备份，Mac 将本机备份主密钥放入钥匙串。备份及已保存的 Codex 连接只用于本机。两个客户端实际读取的配置中含有明文密钥，请勿分享 `config.toml`、Claude 网关档案或相关截图。在 macOS 上停用网页导入会撤销本机授权，系统可能仍显示该应用支持该链接类型。已启用旧版的 Windows 用户可在新版本中重新启用。
- 网页密钥只进入原生确认窗口。手机或浏览器未提供处理器架构时请手动选择目标系统。

## Windows 安装包

先按下方步骤构建主程序，再使用 NSIS 3.13 在 PowerShell 中打包。示例使用 x64，可将文件名中的 x64 改为 arm64 处理已经过原生验证的 ARM64 主程序。安装器校验输入版本和架构，向导本身为 x86，安装的应用为对应的原生架构。安装时请使用当前 Windows 用户有权写入的本机文件夹。

```powershell
.\scripts\build-linkbridge-setup.ps1 -PortableExe .\dist\windows\LinkBridge-Connect-2.1.5-win-x64.exe -OutputDirectory .\dist\setup -MakeNSIS 'C:\NSIS\makensis.exe'
```

使用系统的「已安装的应用」卸载。卸载只撤销本版的网页导入关联，保留个人配置、连接和备份。

## 发布更新

发布人先完成三个平台的正式构建与隔离验收。Windows 安装向导和 Mac 通用 DMG 的文件名需包含本版版本号，附带 SHA-256 文件。用 Windows 发布账户和已注册的签名密钥，执行以下命令。Python 需安装 cryptography 41 或以上。

~~~powershell
python scripts/linkbridge-update-manifest.py sign 发行包目录 connect-stable.json
python scripts/linkbridge-update-manifest.py verify 发行包目录 connect-stable.json
~~~

一并发布安装包、对应源码和清单。清单静态路径为 `/docs/downloads/connect-stable.json`。自动检查不读取 GitHub Release。签名私钥通过 Windows DPAPI 绑定到本地发布账户，不进入仓库、服务器、CI 或安装包。独立分支如需更换发行身份，应先修改更新服务、创建独立公钥和签名环境，再重新分发首个信任该公钥的客户端。不要重新生成已发版客户端所信任的密钥。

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
