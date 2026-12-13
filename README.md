# Agent Connect

**SwiftUI / AppKit 原生 macOS 客户端**，统一管理 Codex、Kimi Code 远程会话，以及本机 Codex、Claude Code 和已运行的 DeepSeek Harness Web 服务。只对接各 Agent 官方开放的接口：远程连接直连厂商协议，本机 Codex 使用官方 app-server，Claude Code 使用官方 stream-json。不再通过 ACP 拉起 Hermes、OpenClaw 或本机 Kimi。

本机已安装：`~/Applications/Agent Connect.app`，版本 0.4.0。最低 macOS 14，当前构建为 Apple Silicon 开发签名包，未做 Developer ID 公证。

## DSH 插件

打开 DSH 桌面版的「插件管理 → 添加插件」。[GitHub Release](https://github.com/DGuang21/agent-connect-bot/releases/latest) 提供 macOS 14 及以上的通用插件包，在安装框粘贴对应的 .tgz 链接即可，无需自行编译或签名。

要使用 DSH 自带的检查更新功能，先确认 [npm 上的 dsh-agent-connect](https://www.npmjs.com/package/dsh-agent-connect) 已发布且来源为本仓库，再按包名安装。原先按链接或本地压缩包安装的用户需要切换一次来源。详见[安装与更新](dsh-plugin/README.md)和[发布流程](docs/dsh-release.md)。

## 手机扫码与服务器中转

手机 App（Expo，iOS 为 SwiftUI / UIKit 原生控件，Android 为 Jetpack Compose）是 Mac 的从端：在 DSH 插件「设置 → 连接与调度」或独立 Mac 客户端「设置 → 设备 → 手机访问」启用中转并生成二维码，手机扫码后即可浏览已接入的 Agent 与对话，发送消息、附件和模型等选项，处理审批与提问，按 Agent 分组，并在对话信息中查看协作 Agent 和后台任务。所有流量只经 `https://agent-connect-api.lixapi.cn` 中转（部署在 `txgz` 的 Docker 容器），客户端不提供自定义地址。中转、部署与验证见 [relay.md](docs/relay.md)，手机端结构见 [mobile-refinement.md](docs/mobile-refinement.md)。

## 界面与流程

- 启动默认进入「全部对话」：并发汇总所有已接入设备，按用户最近发送消息的时间排序，Codex 仅包含逐台配对成功的主机。首批加载后可继续加载更早对话。
- 左侧可筛选 Codex / Kimi、具体设备、进行中和待处理；每条会话显示 Agent 与设备归属。
- 全局搜索已加载的标题、最近提示、目录、Agent 和设备名称。
- 右侧阅读真实历史和流式回复，支持基础 Markdown、代码块、可折叠工具输出、复制文字。
- 原生多行输入与中文输入法，`⌘↩` 发送、Enter 换行；支持停止、单次审批和回答问题。
- `⌘N` 新建对话，选择可用 Agent / 设备及工作目录；`⌘,` 管理连接；`⌘R` 刷新；`⌘1` 返回全部对话。
- 主机分别加载；不可达主机单独提示，自动重试间隔为 1–5 分钟，可手动重试。离线仍保留会话列表缓存，在线后恢复读取。
- 左下角额度摘要与独立「额度」设置页；输入框旁的当前对话上下文圆环。
- 消息代码块、文件链接和文件变更支持工件预览（HTML/SVG、图片、PDF、文本）。
- 本机六种 Agent 接入入口、能力协商、设置中的设备描述与 AI 接入（MCP）。实测状态与配置要求见 [原生协议文档](docs/native-macos.md)。

## 账号与连接

Kimi：设置 → 设备 → 连接账号 → 完成官方设备授权，自动读取远程设备。主机需保持 Kimi Remote 运行。

Codex：设置 → 设备 → 使用本机 Codex 账号或登录 → 验证本客户端 → 在官方页面完成验证 → 在每台目标主机旁点击「配对接入」，填入该主机桌面 App「设置 / 连接 / 控制这台 Mac」生成的配对码。每台主机必须单独配对；客户端验证只注册控制端身份，不代表账号内的所有主机已接入。

配对结果按服务端返回的 `environment_id` 保存，并逐台读取主机的配对客户端列表，与本应用的 `client_id` 匹配。已有真实配对可恢复；账号目录中可见但未配对的设备只显示在管理连接中，不计入已接入在线设备、不出现在新建对话选择器，也不尝试读取会话。配对被撤销后移出汇总；核验失败显示待核验。读取本机账号时只读取现有 access token，刷新由原 Codex 负责，不轮换其 refresh token。

凭据保存在本应用的 macOS Keychain；Codex 使用本应用自己的 Secure Enclave P-256 设备密钥。本机旧版凭据已迁移，不需重新授权。迁移仅需执行一次，不要反复用旧凭据覆盖原生版，也不要同时运行旧版以免争用刷新令牌。

App Server 是公开源码协议；云端 relay 的第三方设备接入是按当前桌面版本适配的兼容实现，不等同于官方承诺长期支持的第三方服务。协议细节和历史实测见 [protocol-findings.md](docs/protocol-findings.md)。

## 开发与构建

需要 Xcode、Node.js、Ruby 的 `xcodeproj` gem，以及有 Keychain 权限的 Apple 开发签名。当前脚本默认本机开发团队；其他团队构建须同步修改 `APPLE_TEAM_ID` 和 `native/macos/AgentConnect.entitlements` 的访问组。

```sh
npm install
npm test
npm run lint
npm run typecheck
npm run package:mac
```

输出：`release/native/Agent Connect.app`。`npm run desktop` 同样构建原生应用；构建后在 Finder 中打开。开发 Xcode 工程生成到 `build/native-project/AgentConnect.xcodeproj`，不要手改生成工程。

UI 完全由 SwiftUI / AppKit 绘制。已实测的 TypeScript 协议适配器打包到应用，通过进程内 JavaScriptCore 执行；HTTP / WebSocket 使用原生 URLSession。应用包不包含 Electron 或 Node 运行时；HTML/SVG 工件使用系统 WebKit 静态预览。结构、扩展接口和数据存储见 [native-macos.md](docs/native-macos.md)。

旧 Electron 界面（`desktop/`）不再随 Expo 构建；其记录见 [legacy-client.md](docs/legacy-client.md)，不代表当前原生 Mac 版。

## 实测记录 · 2026-11-27

- 原生 URLSession + JavaScriptCore + Keychain / Secure Enclave 链路读取了 6 条设备记录、首批 89 条会话，包含 Codex 与 Kimi；该数量是已加载的分页结果，并非账号会话总数。
- 在原生界面搜索并打开既有 Codex / Kimi 测试会话，真实历史正常显示。
- 两端均使用原生中文编辑器与 `⌘↩` 发送，分别收到 `原生界面收发正常 NATIVE_MAC_CODEX_OK`、`原生界面收发正常 NATIVE_MAC_KIMI_OK`，用户消息和回复均可见。
- 新建对话设备选择、连接管理、Agent / 设备筛选及全部对话视图已检查。新建流程 UI 已检查，本轮未额外创建新会话；先前协议层创建会话已验证。
- `m1` Codex 主机收发通过。初版误将目录中在线的 `mbp m3` 当作可连接主机尝试初始化，现已修正为逐台核验配对；在线与已接入是独立状态。真实核验：5 台 Codex 主机中，只有 `m1` 与本客户端配对，其余 4 台为待配对。修正后的原生只读探针再次读取 89 条首批会话及 Codex 测试会话的 3 轮历史。
- 28 项协议 / 配对 / 聚合 / 状态回归测试通过，覆盖未配对请求拦截、错主机配对码、逐台恢复、撤销、过期响应及历史缓存过滤。lint、TypeScript 检查、Release 构建和签名校验通过。

## 当前边界

- 只搜索已加载列表；离线缓存只包含设备与会话摘要，不保存完整历史。读取完整历史与发送均需要主机在线。
- 附件支持图片和 UTF-8 文本，按当前 Agent 能力显示；暂不支持 PDF/二进制文档、交互终端或推送通知。工具权限沿用目标主机设置。
- 不支持的 Codex 权限范围审批仍需回官方桌面端处理；超时写入不自动重放。
- Kimi 当前匹配实测 2.7.3 的 v1 列表与 turns 快照；远程服务协议变化需持续适配。
