# 手机作为 client 的展示端

## 当前改动与不变量

手机只接收 Mac 的 snapshot/chat 快照并渲染，不加载 Agent 适配器，不扫描、推断模型或计算用量，不还原旧会话缓存。消息正文（包含前后空白、附件标记、斜杠和上下文标签）原样送往 client。显示层只负责 Markdown、折叠、搜索、滚动与输入。

relay 断开或收到 host offline 后，远端 snapshot/conversation/审批立即清空，所有依赖中转的操作停用。重连仅重新订阅并等待 client 新快照，不回放未确认写入。配对信息和用户尚未发送的草稿可以保留。手机没有 Agent 直连入口。

## 已贯通的能力

`src/relay/workspace.ts` 只接受白名单命令，并转给 Mac 现有实现（`src/native/service.ts` 的 `relayCommand`）：snapshot、sync、refresh、more、retryDevice、select、create、createWorkspace、deviceOptions、sessionAction、readState、mcpStatus、artifact、quotas、describeDevice、workspace，以及会话内的 send（含附件分块与 SendOptions）、steer、stop、answer、older。能力由 Mac 在 chat 事件的 `capabilities` 中下发，手机只显示 Agent 声明支持的选项。

仍只在 Mac 上提供：账号登录与主机配对、本机 Agent 与 MCP 配置、AI 接入、Codex review / rollback / 工作区 diff、统计页面。
