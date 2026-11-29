# 原生用量接口核验（2026-11-28）

统计只消费原生计费接口、既有累计摘要和正常连接收到的用量通知。不为统计读取会话内容、重放 turns、扫描 JSONL / zstd，也不调用会在缓存缺失时回填日志的接口。

## Codex：支持协议，不等于计费后端返回拆分

已核对官方源码版本 `30ffdd0619a74f8ad74b8a5393b82bbc1592627c`，并通过已配对的 m1、mbp m3 真实执行只读请求。

| 来源 | 原生数据 | 本次结果 / 处理 |
| --- | --- | --- |
| `account/usage/read {threadId}` | 按模型 / reasoning effort / speed 分组的 `inputTokens`、`netNewInputTokens`、`cachedInputTokens`、`outputTokens`、`totalTokens`；这些字段允许为空 | 两台主机各取用量索引最近 6 个会话，12 次均 `threadUsage:null`，没有可补全的分项 |
| `account/usage/read {}` | 账号 lifetime 总量、按天总量 | 两台主机都成功，`lifetimeTokens=15,933,389,649`，70 个日桶；没有输入 / 输出 / 缓存列。是同一账号统计，不能重复加给两台设备，也不能替代已连接设备的会话计数 |
| `thread/tokenUsage/updated` | 会话累计 `total` 与最近请求 `last`，包括输入、输出、缓存读、缓存写、推理输出 | 已接入。新增连接级被动监听：收到通知即入库，不依赖当前选中哪个对话。不会因此订阅/恢复全部历史会话 |
| `rawResponse/completed` | internal-only 上游单次请求用量 | 通知，不是历史查询接口；不作为通用客户端能力依赖，不与累计通知重复相加 |
| 原生 `threads` SQLite 索引 | `tokens_used`、`model`、`updated_at` | 当前表没有输入 / 输出 / 缓存列。通过已有配对协议的只读 `command/exec` 执行固定 SELECT；本机直接只读数据库 |

**403 复查（2026-11-28）：**已对照本机官方桌面包 `app.asar`，发现 UI 使用两条不同的计费路径。V1 的 Token 明细页面与 credits / enterprise billing 能力关联；个人套餐 UI 使用 V2。用同一个现有登录令牌、同一个账号头、同一批 3 个原生索引 ID 实测：

| 请求 | 请求体 | 结果 |
| --- | --- | --- |
| `POST /backend-api/wham/usage/thread_usage/query` | `{thread_ids:[…]}` | 403，JSON `Forbidden` |
| 上一接口加 `include_credits_availability=true` | 相同 | 403 |
| `POST /backend-api/wham/usage/thread_usage/query_v2` | `{threads:[{thread_id,created_at,descendant_thread_ids:[]}]}` | 200，`data_status:available` |

请求使用诚实的 `agent_connect` originator，未伪装官方设备。**现有授权已能访问官方个人套餐接口，无需重新登录或扩大权限。**证据指向接口与账号计费能力不匹配；后端并未给出精细的 403 原因，因此不把它解释为一个已确认可补的 OAuth scope。官方远程 App Server 将 V1 的上游 403/404 都转换为 `threadUsage:null`，这也是此前只看到空明细的原因。

V2 实测字段是 `weekly_limit_percent`、`five_hour_limit_percent`、`balance_usage_credits`、`groups[].model / reasoning_effort / speed / product_experience`，**没有真实 input/output/cache Token**。套餐百分比和 credits 不会转换为 Token 或历史 API 费用。客户端已接入 V2 能力确认和 5 分钟缓存，在统计来源中明确显示“个人套餐接口可读 · 返回额度占比，未提供 Token 拆分”。V1 空结果仅做少量能力探测，不逐个请求几百个会话。

对照证据保存在忽略目录 `build/research/codex-usage-endpoint-comparison.json`；只记录状态与响应结构，不记录令牌、完整账号或会话 ID。官方桌面脚本 `webview/assets/async/886484.86e55de6cd.js` 是 V2 调用方；`129241.106df42216.js` 是 V1 计费 UI。私有接口可能随版本改变，失败时保留原生索引总量和真实事件，不制造零用量。

原生安装包复测也已通过：m1 最近 6 个索引会话中 5 个返回 available，mbp m3 为 1 个 available、1 个 partial，其余 unavailable；两台均成功调用 V2，均无 Token 拆分。这里使用 Agent Connect 已保存的现有登录，而非仅验证外部脚本。原生 HTTP 白名单已精确增加 V2 地址，未放开其他 ChatGPT 路径。输出：`build/research/codex-v2-native-probe.json`。

实际请求字段 `threadId`、回复路径 `threadUsage.groups` 均与官方实现一致。远程 `account/read` 返回 `type:chatgpt`，账号汇总可读，说明配对、RPC 和账号读取链路正常。没有发现另一条独立的 `tokenUsage/read` 查询接口。

官方 `thread/resume excludeTurns:true` 明确避免为重放用量而重建历史；它不保证补发旧用量。`includeTurns`、分页 resume、读取 rollout 再找 token_count 都没有用于统计。`thread/sample` 会创建新模型响应，不是统计读取，也未调用。

实现修正：单次计费请求由 4 秒调整为 15 秒，20 秒启动预算、最多两个并发；单独记录不支持 / 未授权 / 超时 / 连接故障 / 空账目 / 缺分项 / 格式不兼容。空值不显示为零用量，不再混同“协议不支持”。缺缓存字段不假设为零；只用校验完整的组补全已知部分。其余维持有明确标注的中点估算。

核验输出：本机忽略目录 `build/research/codex-native-usage-protocol.json`，只包含状态、字段名和计数，无凭据、会话内容或会话 ID。可重跑 `Agent Connect --management-probe --codex-usage`。

官方依据：

- [account/usage/read 处理器及 403/404 映射](https://github.com/openai/codex/blob/30ffdd0619a74f8ad74b8a5393b82bbc1592627c/codex-rs/app-server/src/request_processors/account_processor.rs)
- [底层批量计费 API，单次 1–100 个 ID](https://github.com/openai/codex/blob/30ffdd0619a74f8ad74b8a5393b82bbc1592627c/codex-rs/backend-client/src/client/thread_usage.rs)
- [用量通知和累计字段](https://github.com/openai/codex/blob/30ffdd0619a74f8ad74b8a5393b82bbc1592627c/codex-rs/app-server-protocol/src/protocol/v2/thread.rs)
- [resume 的历史读取和用量重放条件](https://github.com/openai/codex/blob/30ffdd0619a74f8ad74b8a5393b82bbc1592627c/codex-rs/app-server/src/request_processors/thread_processor.rs)

## 其他已接入客户端

| 客户端 | 已核验原生来源 | 当前接法与边界 |
| --- | --- | --- |
| Kimi Code / Remote | 运行主机 OpenAPI 的 session list / detail / profile；OAuth usage；正常对话的 `turn.usage` | session 元数据没有累计 Token，profile 可补模型；OAuth usage 是额度。继续接逐轮真实用量，不为统计分页读取 turns。当前主机未发现全局累计查询接口 |
| Claude Code | 原生 SDK assistant message usage、result `usage` / `modelUsage`；`stats-cache.json.modelUsage` | 已接 assistant 用量与客户端统计缓存。result 的 `modelUsage` / cost 可累计包含恢复前历史，不能再与逐消息计数直接相加；缓存遵守截止日期，不自行刷新它的历史数据 |
| Hermes | 原生 `session.stats` / `session.usage`；ACP `PromptResponse.usage`；`session_model_usage` | 已读按模型计数表。本次补接 ACP 累计回复，区分上下文 `usage_update`，按会话与原生明细去重。Gateway 统计是内存计数，不是全客户端历史查询接口 |
| DeepSeek Harness | 原生 `session/list` 的 `projections.values.tokenUsage`；原生 `session_projcache` checkpoint | 已接现有投影缓存，仅在独立 DSH 运行时读取。输入、输出、缓存读/写是互斥桶；版本校验、跳过继承用量的 fork、指纹缓存、与已有记录去重。没有创建 Web Host、绕过鉴权或触发 coldRead / 历史 hydration |
| OpenClaw | `usage.status`；`usage.cost` / `sessions.usage` | 前者是额度；后两者的实现可能触发会话日志汇总/回填，未用于本应用统计。遵守此前暂不接 OpenClaw 的范围 |
| OpenCode | 原生消息 usage、ACP；现有数据库逐消息 token 字段 | 没有确认可安全回填的独立累计摘要。已删除本应用逐消息 SQL 聚合函数；已保存的本应用统计不删除，但不再读消息表来补全 |

ACP 的 `used/size` 是上下文占用，不是消耗。`PromptResponse.usage` 在已核验 SDK 中为 session 累计量；重复返回覆盖同一记录，不按每轮累加。Hermes 两种 adapter 的 input 是否含缓存不同，只在显式总数能校验一致时采用分项；无法一致时保留总数，不虚构缓存/推理的归属。

DSH 实际已有 26 个原生 checkpoint，其中 18 个有正用量，互斥桶合计 301,304 Token；这些缓存目前没有模型投影字段，不据此编造模型。较新版本存在 `modelSelection.lastUsed` 时才用其模型，并标注会话模型估算。客户端未独立运行时这些记录不会纳入当前统计。

依据：[Claude SDK 用量语义](https://code.claude.com/docs/en/agent-sdk/cost-tracking)、[ACP prompt turn](https://agentclientprotocol.com/protocol/prompt-turn)、[Hermes 原生 session usage](https://github.com/nousresearch/hermes-agent/blob/a54d472b08c07c8875db75a0a334a217fb56c4f9/gateway/session_usage.py)、[DSH token 投影](https://github.com/deepseek-ai/deepseek-harness/blob/4b399c39a6d1479cd84ca591b4d7c88e24d38a96/packages/llm/token-meter/src/usage-projection.ts)、[DSH session list](https://github.com/deepseek-ai/deepseek-harness/blob/4b399c39a6d1479cd84ca591b4d7c88e24d38a96/packages/api/session-controller/src/list.ts)、[OpenClaw usage 实现](https://github.com/openclaw/openclaw/blob/main/src/gateway/server-methods/usage.ts)。

## cc-switch 参考结论

核验版本 `ff0a51a3713eb13f9b63f9ad2034858c85d9cf61`。它有自己的代理计量数据库，也会解析 Codex JSONL、Kimi 日志、DSH zstd 会话日志补历史；并非所有数字都来自客户端原生统计接口。其归一化、替换累计值和去重思路可参考，日志导入与代理采集未复制到本项目。

依据：[Codex 日志导入器](https://github.com/farion1231/cc-switch/blob/ff0a51a3713eb13f9b63f9ad2034858c85d9cf61/src-tauri/src/services/session_usage_codex.rs)、[Kimi 导入器](https://github.com/farion1231/cc-switch/blob/ff0a51a3713eb13f9b63f9ad2034858c85d9cf61/src-tauri/src/services/session_usage_kimi.rs)、[DSH 导入器](https://github.com/farion1231/cc-switch/blob/ff0a51a3713eb13f9b63f9ad2034858c85d9cf61/src-tauri/src/services/session_usage_dsh.rs)。

## 验收

- 最新 70 项 TS 测试、typecheck、lint、原生统计 / desktop selftest、Release 构建和 codesign 校验通过。
- 原生 selftest 覆盖 DSH 互斥桶、版本拒绝、继承 fork 排除、摘要指纹，以及 ACP / 原生明细去重；TS 覆盖原生通知被动采集、空值/错误分类、缺失缓存不当零、ACP 两种缓存口径。
- 本机只读摘要实测 804 条记录、2 个来源、无错误，约 282 ms。运行中的 Codex / Hermes 有可读摘要；Kimi 明确显示无全局汇总。DSH 未独立运行，不加入当前统计。
- 已更新 `/Users/daguang/Applications/Agent Connect.app` 并重启。安装版统计页最终显示 m1 的 391 个、mbp m3 的 39 个会话索引均可读，来源明确标记“个人套餐接口可读 · 返回额度占比，未提供 Token 拆分”；本机也显示实际抽样状态。已知费用与中点估算仍分清，不把缺失输入/输出/缓存伪造为真实数值。
