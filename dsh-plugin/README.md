# Agent Connect for DSH

在 DeepSeek Harness 的会话列表中访问已接入的 Codex、Kimi Code、Qoder 等 Agent，按设备和项目新建对话。手机可扫码连接运行插件的 Mac。

## 安装与升级

支持 macOS 14 及以上的 Apple Silicon 和 Intel Mac。DSH 版本范围由包内 `engines.dsh` 约束。通过 DSH 插件管理器按包名 `dsh-agent-connect` 安装可接收 npm 上已发布版本的更新。使用本地 `.tgz` 时，后续需手动换包。

协议、缓存、任务调度和手机连接都运行在 DSH 内置的 Node.js 里。插件卸载时关闭连接和监听端口。使用本机 Agent 时会按需启动其 CLI。随包提供的 `system.node` 仅用于 Codex 安全隔区密钥和 Qoder 登录视图，用户无需编译或签名。

## 本机 Agent

在「设置 → Agent 连接 → 本机 Agent」中分别启用 Codex、Kimi Code、OpenCode 或 Claude Code。Kimi Code 和 OpenCode 默认关闭，启用后使用本机的 `kimi acp` 和 `opencode acp`，沿用 CLI 已有的登录和模型配置。只查看列表时不加载具体对话。若未检测到命令，请先在这台 Mac 上安装对应 CLI 并完成配置。

每个 Agent 都有独立的「启动设置」。完全访问默认开启，升级保留已保存的权限和启用状态。启用后，Agent 可直接读写文件和执行命令。关闭完全访问后遵循本机 CLI 的权限配置。Kimi Code 和 OpenCode 仅自动批准当前工具的单次请求，不写入永久授权。路径留空时自动查找 CLI。可选填附加参数和环境变量，已有环境变量仅显示名称。

## 图片预览

Agent 查看图片时，对话正文会直接显示可用的图片，工具过程收起后也能看到。已保存的图片随历史对话重新加载。远程图片从原设备获取，原文件不可访问且没有缓存时保留路径。

## 对话状态

Agent 主对话完成后，DSH 在未读对话旁显示圆点。打开后自动确认已读，也能从会话菜单手动标记。设备离线时，缓存对话的行尾显示「离线」。这些变化不会让对话置顶。

支持回执的 Codex、Qoder 在线版和远程 DSH 可同步已读状态。Kimi Code 和 Claude Code 的状态在同一插件及配对手机之间共享。

## 协作

- 在 DSH 自己的对话中输入 `@Agent` 自动选目标，或用 `@Kimi Code` 等指定目标。核对项目、模型和任务后批准。
- 在插件中新建的远程 Codex 对话可以使用实验性的会话工具。在首条消息中提及 Agent，或通过权限菜单启用「远程协作工具（实验）」。实际调用还需要本轮的提及。远端 App Server 需要支持动态工具。
- 旧线程和其他不支持会话工具的远端仍使用文字兼容方式。插件不会替你在远端全局安装 MCP。

## 手机配对

在 DSH 设置中打开「Agent 连接 → 手机 App」，使用配套手机 App 扫码。本版使用加密协议 ac2。升级前请确认手机端也支持 ac2，旧配对需要重新扫码。二维码含配对密钥，请勿转发。

[源码及使用说明](https://github.com/DGuang21/agent-connect-bot)
