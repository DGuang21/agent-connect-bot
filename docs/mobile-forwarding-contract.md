# 手机作为 client 的展示端

## 当前改动与不变量

手机只接收 Mac 的 snapshot/chat 快照并渲染，不加载 Agent 适配器，不扫描、推断模型或计算用量，不还原旧会话缓存。消息正文（包含前后空白、附件标记、斜杠和上下文标签）原样送往 client。显示层只负责 Markdown、折叠、搜索、滚动与输入。

relay 断开或收到 host offline 后，远端 snapshot/conversation/审批立即清空，所有依赖中转的操作停用。重连仅重新订阅并等待 client 新快照，不回放未确认写入。配对信息和用户尚未发送的草稿可以保留。手机没有 Agent 直连入口。

## 与桌面尚未贯通的能力

`src/native/service.ts` 已有完整的桌面命令与会话能力，而 `src/relay/workspace.ts` 只接受基础命令。目前保持该文件不动，待确认允许扩展手机中转接口的范围。

建议的最小扩展全部发生在 Mac：手机提交用户选择，client 使用现有实现执行，再回传结果。不能在手机重新实现 ACP / Codex / Kimi 协议，也不能为了显示按钮而假定 Agent 支持某能力。

| 手机操作 | client 应提供的原始数据 / 命令 | 现状 |
| --- | --- | --- |
| 模型、权限、Skill、Plan、Goal | chat 事件中的 `capabilities: AgentCapabilities`；`send` 透传 `options: SendOptions` | 桌面有；手机中转未开放 |
| 附件 | `capabilities.images/files`；client 接受 `SendOptions.attachments` 后沿用适配器 | 桌面有；手机中转未开放 |
| 工作区、会话管理 | `deviceOptions`、`createWorkspace`、`sessionAction`、`readState` | 桌面有；手机中转未开放 |
| MCP 状态与主 Agent 调度 | `mcpStatus`、`create` 的 dispatch 选项，脱敏的 `dispatchTasks` 事件 | 桌面有；手机中转未开放 |
| 工件 | client 下发工件引用，`artifact` 返回既有文件预览数据 | 桌面有；手机中转未开放 |
| 额度、统计 | client 已计算完成的 quota/usage 展示数据 | 桌面有；手机中转未开放 |
| 置顶、自定义分组、设备描述 | client 的展示偏好与限定字段更新 | 当前手机本地置顶已移除，避免两套状态 |

扩展不能把整个 native dispatcher 暴露给手机，也不允许手机读取账户 token、密钥或任意本机文件。现有隔离原则保持：手机选中会话独立，公共会话订阅复用，操作由 client 校验有效目标和能力；不是把所有手机强制绑定到 Mac 当前选中的一条会话。

能力应由 client 显式下发；旧 client 只显示已开放的真实操作。新功能没有端到端通过前不能宣称与桌面功能对齐。
