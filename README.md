# Agent Connect

Agent Connect 将本机和远程编程 Agent 接到 DeepSeek Harness，也能把 Mac 上已有的对话转给手机查看和操作。仓库维护 DSH 插件、Expo 手机应用和 Go 中转服务。

## 使用

1. 在兼容的 DSH 中按包名 `dsh-agent-connect` 安装已发布插件。下载包请从 [GitHub Releases](https://github.com/DGuang21/agent-connect-bot/releases) 获取。按包名安装才能通过 DSH 查询 npm 更新。
2. 在「Agent 连接」中接入 Agent。支持远程 Codex、Kimi Code、Qoder 等来源，「本机 Agent」中可分别开关 Codex、Kimi Code、OpenCode 和 Claude Code。在各自的「启动设置」里可配置完全访问、CLI 路径、启动参数和环境变量。完全访问默认开启，已有选择会保留。Kimi Code 和 OpenCode 直接使用本机 CLI 的账号和模型配置。会话列表、对话和新建入口使用 DSH 界面。不同来源支持的操作取决于设备能力。
3. 需要协作时，输入 `@Agent` 或点名，例如 `@Kimi Code 用 slax/claude-opus-5.5 总结这个项目`。派发前核对目标、模型和任务。见 [协作机制与限制](docs/remote-agents.md)。
4. 在设置中打开「Agent 连接 → 手机 App」，用配套手机应用扫码。Mac 必须保持运行和联网。手机不直接登录 Agent 账号。[配对、中转与部署](docs/relay.md)

**源码与已发布版本可能不同。** 当前开发版的手机连接要求两端均支持 ac2，旧配对需要重新扫码。安装前请确认已经获得匹配的手机构建。[本次变更](docs/releases/0.4.59.md)

## 代码与运行方式

| 目录 | 职责 |
| --- | --- |
| `dsh-plugin/` | DSH 组合包、会话适配、原生入口、工具和设置 |
| `dsh-plugin/runtime/` | DSH 进程内的连接、凭据、SQLite 缓存、用量统计、调度和手机配对 |
| `src/core/` 和 `dsh-plugin/system/` | 共用 Agent 协议与状态逻辑。系统库仅负责安全隔区密钥和 Qoder 登录视图 |
| `src/app/` 和 `src/mobile/` | Expo Router、手机界面与交互 |
| `src/relay/` 和 `relay/` | 两端加密、压缩、增量同步、配对和 Go 路由服务 |

插件需要 macOS 14 或更新版本。DSH 内置的 Node.js 运行协议与调度。启用本机 Agent 后，插件按需调用对应 CLI。发布包自带 Apple Silicon 和 Intel 通用系统库，无需用户编译或签名。Codex 硬件配对需要 Mac 支持安全隔区。

## 开发与验证

安装 Node.js 22.13 及以上版本、npm 和 Go 后运行以下命令。手机应用使用 Expo SDK 58。

```sh
npm ci
npm run lint
npm run typecheck
npm test
npm run relay:test
npm run relay:smoke
```

在安装 Xcode 和 Node 头文件 的 Mac 上执行 `npm run package:dsh` 构建本地插件。发布流程见 [DSH 发布说明](docs/dsh-release.md)。用 `npx expo start` 启动手机开发服务器。手机端构建和分发与插件发版相互独立。
