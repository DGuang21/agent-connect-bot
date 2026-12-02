# Qoder 接入说明

## 结论：接哪一条

Qoder 有三条对外开放的接口，另有一条只给自己客户端用的私有通道：

| 通道 | 是否公开 | 我们的处理 |
| --- | --- | --- |
| Agent SDK 协议（本机 `qodercli`，标准输入输出上的 JSON 行消息加控制请求） | 公开，有完整文档 | **已接入**。作为"本机 Agent"运行，复用本机登录 |
| Cloud Agents API（`api.qoder.com`，个人访问令牌 PAT，REST 加 SSE） | 公开，面向云端 Agent 任务 | 未接入。它是另一类产品（云端沙箱里跑的企业 Agent），和手机端看到的云端任务相关，可以后续单独接 |
| ACP（Agent Client Protocol） | 公开 | 按既定原则不做，直接对接各家自己的协议 |
| 手机端 / 网页端远程控制（`qoder.com/m/sessions`） | **不公开**：同账号登录加设备授权，没有给第三方的接口文档 | 不接入。逆向私有协议容易随版本失效，也违反"只接开放协议" |

官方资料：
- SDK 工作方式：<https://docs.qoder.com/cli/sdk/how-it-works>
- 输入模式与流式输出：<https://docs.qoder.com/cli/sdk/input-modes>、<https://docs.qoder.com/cli/sdk/streaming-output>
- 审批与用户输入：<https://docs.qoder.com/cli/sdk/user-input>
- 会话控制：<https://docs.qoder.com/cli/sdk/session-control>
- 鉴权：<https://docs.qoder.com/cli/sdk/authentication>
- 会话存储位置：<https://docs.qoder.com/cli/sessions>
- 远程控制（手机端）：<https://docs.qoder.com/cli/remote-control>

## 实现方式

- 协议和 Claude Agent SDK 同一族，所以 `Qoder` 直接复用 `ClaudeClient`（`src/core/claude.ts`），只是把名称、设备别名和启动参数做成可配置。
- 启动参数取自官方 SDK 实际使用的组合：`--print --output-format stream-json --input-format stream-json --session-mirror --permission-prompt-tool stdio --include-partial-messages`，再按新建或续聊追加 `--session-id <id>` 或 `--resume <id>`（Swift 侧 `LocalRuntime` 的前缀加 TS 侧 `sessionArgs`）。
- 会话列表和历史从官方文档写明的 `~/.qoder/projects/<项目>/<会话>.jsonl` 读取（`native/macos/QoderSessions.swift`）；标题和时间优先取旁边的 `<会话>/state.json`。删除是移到废纸篓。
- 登录走 `qodercli login`：它会打印一个 `qoder.com/device/...` 的授权链接并等待浏览器确认。App 在设置里显示这个链接，授权完成后自动同步（`src/native/service.ts` 的 `qoderLogin`）。
- 初始化消息里的 `slash_commands` 和 `skills` 映射为技能；模型列表为空时用当前模型（默认 `auto`）占位。
- 没登录时 CLI 会返回 `authentication_failed`，界面提示"Qoder CLI 未登录，请在设置里登录后重试"，不会卡在"正在连接"。

## 支持的能力

| 能力 | 状态 |
| --- | --- |
| 列出本机 CLI 会话、读取历史 | 支持（按项目目录存储，跨项目一起列出） |
| 新建会话、流式输出（正文、思考、工具参数增量） | 支持 |
| 审批（`can_use_tool`）、中断（`interrupt`）、切换权限模式 | 支持 |
| 切换模型 | 支持协议（`set_model`），模型列表依赖 CLI 登录后返回 |
| 技能（斜杠命令与 Skills） | 支持 |
| 删除会话 | 支持（移到废纸篓） |
| 用量 | 取 `result` 里的 `usage`、`total_cost_usd`、`total_credits` |
| MCP 状态查询 | 不支持（CLI 没有对应的控制请求，界面显示为空） |
| 远程控制守护进程、云端任务 | 未接入 |

## 验证

- `tests/qoder.test.ts`：启动参数与设备别名；初始化消息映射技能和模型；未登录时的失败提示。
- 实机：设置里出现"Qoder"一行，点"登录 Qoder…"后弹出授权链接。
- 未完成端到端对话验证：本机 `qodercli` 尚未登录，需要先在 App 里完成一次浏览器授权。
