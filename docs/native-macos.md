# macOS 原生界面与协议宿主

版本 0.4.0，2026-11-27。Mac 使用 SwiftUI / AppKit；本文描述原生客户端。

## 分层

| 层 | 文件 | 职责 |
| --- | --- | --- |
| 原生界面 | `native/macos/ContentView.swift`、`ChatView.swift`、`ConnectionsView.swift` | 玻璃对话栏加对话区（可收起为图标栏）、统一收件箱、NSTextView 输入、历史、审批、连接与新建流程 |
| 界面状态 | `native/macos/AppModel.swift` | 筛选 / 搜索、选中会话、草稿、原生命令与错误展示 |
| 原生能力 | `native/macos/ProtocolHost.swift`、`DeviceAuthorization.swift` | MainActor 上的 JavaScriptCore、URLSession HTTP / WSS、Keychain、浏览器授权回调 |
| 协议编排 | `src/native/service.ts`、`platform.ts` | 进程内 RPC、订阅当前会话、合并流式事件、60 秒刷新元数据 |
| 多设备聚合 | `src/core/hub.ts` | Provider 注册表、跨 Agent 会话身份、并发发现、增量发布、每台设备分页、离线摘要 |
| 远程适配器 | `src/core/codex.ts`、`kimi.ts` | 已验证的厂商授权、远程目录、会话、收发及恢复逻辑 |
| 独立设备密钥 | `modules/agent-device/ios/DeviceKeys.swift` | Mac 与 iOS 共享的 Swift Secure Enclave 实现 |

应用界面由 SwiftUI / AppKit 绘制；只有 HTML / SVG 工件内容使用隔离的 WebKit 静态预览。UI 不访问协议细节。JavaScriptCore 仅执行数据和协议逻辑，所有网络由 URLSession 发起。远程 Codex/Kimi 仍直连厂商协议。本机接入按需启动官方 CLI 子进程；可选 AI 接入在应用进程内提供仅限本机的 MCP 服务。手机中转的独立功能见 relay.md。

## 统一列表

会话 ID 由 `(provider, deviceRemoteID, sessionRemoteID)` 组合，避免不同 Agent 或主机的 ID 相撞。设备先独立发布，再分别取第一页；单账号最多并行加载三台主机。每台设备持有独立游标，分页去重后合并到按活动时间排序的列表。

Codex 账号登录、控制端注册、目标主机配对是三层独立状态。`clientId` 只代表本客户端已注册，不能作为所有设备的访问开关。每台主机通过 `GET /environments/{env_id}/clients` 的分页结果匹配本应用的 `client_id`，得到 `paired / unpaired / unknown`；只有 `paired` 才映射为 Hub 的 `access: ready`。Kimi 继续使用其账号授权模型。

`client/pair` 返回的实际 `environment_id` 单独保存到加密凭据 `pairedEnvironmentIds`，不会把其他主机标记为已接入。若配对码属于不同主机，显示明确提示并按真实返回值更新，不授权原来选中的主机。配对只重建目标主机的通道，不关闭其他已连接主机。旧版未保存配对记录时，通过服务端列表恢复，不能从历史缓存、在线状态或设备名称推断配对。

管理连接展示所有发现的主机及各自配对状态；侧栏、默认汇总、新建对话和在线数量只使用已接入设备。协议适配器自身也在创建 WebSocket 前拦截未配对设备，避免单靠 UI 筛选。刷新检测到撤销或核验失败时关闭对应通道并停止汇总该设备。旧版 Codex 缓存启动时先标记为待核验，不能绕过配对检查。

失败主机按 1、2、4、5 分钟间隔重试，显式刷新或单设备重试可绕过等待。断开账号使在途请求失效，阻止迟到结果重新写入已清除的列表。离线设备保留摘要；选择离线缓存后，设备被发现在线时会自动尝试恢复历史订阅。

最近使用的会话保留实时订阅，其余会话状态通过周期刷新更新。搜索仅针对已加载内容。界面使用“已加载”数量及“加载更多”，不将一页数据声称为所有历史。

本机 Agent 的协议、实测状态与限制见下方 0.4.0 表格。

## 凭据与缓存

- 原生凭据：本应用 Keychain 服务 `com.daguang.agentconnect.accounts`，设备本地可访问策略。
- Codex 私钥：本应用原有 Secure Enclave 密钥，复用本应用自己的签名访问组；不读取或复制厂商私钥。
- 设备 / 会话摘要：`~/Library/Application Support/Agent Connect Native/conversations.json`，目录权限 0700、文件 0600；包含标题和最近提示等私密摘要，应按用户数据保护。无令牌或完整会话正文。
- 旧版备份：`release/legacy-installed/Agent Connect.app`；旧加密凭据仍在 `~/Library/Application Support/Agent Connect/`。

本机已完成一次迁移：`scripts/migrate-native.cjs` 用旧版 safeStorage 解密自己的凭据，经匿名管道交给已签名原生程序，直接写入 Keychain。没有生成明文凭据文件。仅首次升级且原生账号尚未使用时执行，避免把已轮换凭据覆盖回旧版本。

## 构建与检查

`scripts/build-native.mjs` 使用 esbuild 打包协议数据层，生成原生应用图标，用 `scripts/native-project.rb` 生成 Xcode 工程并进行 Release 构建。生成工程、协议 bundle、签名产物不纳入源码版本控制。

```sh
npm test
npm run lint
npm run typecheck
npm run package:mac
codesign --verify --deep --strict 'release/native/Agent Connect.app'
```

`Agent Connect.app/Contents/MacOS/Agent Connect --probe` 是只读原生协议探针，需要现有授权；验证两个 Provider 均返回实时列表，若找到早期约定的测试标记还会读取相应历史。不要与正在使用的应用同时运行，避免重复订阅和凭据刷新竞争。输出只包含数量、Provider、状态，不导出令牌或对话正文。

可选 `AGENT_CONNECT_PROTOCOL_TRACE=1` 只打印协议方法、请求 ID 及结果字段名，默认关闭。用户内容和凭据不得放入日志、测试 fixture 或源码。

## 0.4.0 本机接入与对话能力

设备设置可逐一启用自动发现的本机 Codex、Claude Code，或指定可执行文件绝对路径（2026-11-30 起移除 ACP 接入，见文末）。启动 CLI 使用原生 `Process` 和 JSONL 管道，不经过 shell。沿用 CLI 自身的配置与凭据；本应用不复制第三方 API Key。

| Agent | 接入 | 已验证的能力与限制 |
| --- | --- | --- |
| Codex 本机 | 官方 `app-server` JSON-RPC | 列表、历史、新任务与流式回复；Skill、图片/文本附件、Plan、Goal、模型、计划与用量事件。优先使用官方桌面应用所带的新版本 CLI。 |
| Claude Code | 官方 stream-json 控制协议 | 会话列表与最近最多 8 MB 历史由本机 JSONL 读取；控制握手、Skill、模型列表与新任务消息往返已通过。早期测试遇到 401，随后复测已恢复；后续鉴权失败会在界面明确提示。 |

远程 Kimi 的 Plan/Goal 按目标主机 OpenAPI 的 prompt 字段启用。远程 Codex 的技能、模式、模型与 Goal 分别按对应 RPC 探测结果启用。附件当前支持 PNG/JPEG/GIF/WebP 和 UTF-8 文本；每个文件 8 MB、单条总量 12 MB，暂不支持 PDF/二进制文档上传。文本附件作为明确分隔的上下文发送，界面显示文件名。

最近 6 个对话保留订阅和内存快照，切回时直接显示已有内容并继续接收增量。运行中或等待审批的对话不会因切换被淘汰。Codex 按设备复用长连接，Kimi 各近期对话维持心跳订阅。对话失去配对权限时立即移除订阅。网络中断不自动重发写请求。

设备描述和本机 Agent 开关存放于 `~/Library/Application Support/Agent Connect Native/preferences.json`（0600）。完整对话缓存不写入该文件。

## AI 接入 / MCP

设置 → AI 接入提供独立的读取与下发任务开关，默认关闭。开启后复制配置到受信任的本机 MCP 客户端。接口为 `http://127.0.0.1:47821/mcp`，Streamable HTTP JSON-RPC；只绑定 loopback，校验 Host、拒绝浏览器 Origin，所有请求需要 Bearer 密钥。密钥只保存在本应用钥匙串中，不进入 JavaScript、设置文件或日志。

工具：`list_devices`、`list_conversations`、`read_conversation`、`create_task`、`get_task`。设备只返回已接入者。读取聊天不会改变 Mac 当前选中的聊天。新任务必须指定设备、该设备上的绝对项目路径、prompt、requestKey；同一应用运行期间相同 requestKey 重复调用复用结果，换参数会拒绝。失败调用也不会自动重发。应用重启后此去重记录不保留。工具执行审批仍留给用户。

端到端验证命令（使用 47822 临时监听器和内存设置，不改变用户的开关）：

```sh
'release/native/Agent Connect.app/Contents/MacOS/Agent Connect' --mcp-selftest --task
```

验证未经授权的请求被拒绝、MCP 初始化/5 个工具、设备与会话读取、本机 Codex 任务提交和返回、重复请求不重复建任务。仅使用本应用自己的密钥；不打印密钥或用户对话。

可隔离并行构建：`AGENT_CONNECT_BUILD_TAG=features npm run package:mac`，产物在 `release/native-features/`，避免两个构建争用 Xcode 数据库。

协议依据：[Codex App Server](https://github.com/openai/codex/tree/main/codex-rs/app-server)、[ACP](https://agentclientprotocol.com/protocol/v1/initialization)、[Hermes ACP](https://hermes-agent.nousresearch.com/docs/user-guide/features/acp)、[OpenClaw ACP](https://docs.openclaw.ai/cli/acp)、[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)、[Claude SDK 控制协议实现](https://github.com/anthropics/claude-agent-sdk-python)、[MCP HTTP](https://modelcontextprotocol.io/specification/2025-03-26/basic/transports)。Kimi REST 与 WS 以本机 2.7.3 实际返回的 OpenAPI/AsyncAPI 为依据。

ACP 的 Skill 选择器展示 Agent 发布的 available_commands（包含技能和斜杠命令）；Claude 展示官方初始化返回的 commands。Codex/Kimi Remote 使用各自的 skills/list / skills 接口。

## 新建对话与独立 AI 模型

侧栏顶部的新建按钮或 ⌘N 打开主内容区的空白对话页，不再弹出新建窗口。输入框下方通过菜单选择具体 Agent 设备，通过小型项目浮层选择最近项目或输入绝对路径；本机设备还可选择文件夹。点击发送才创建会话并发送首条消息，失败时保留提示和可重试状态。顶部不再单独保留新建工具栏。

设置 → AI 模型可以配置多个 OpenAI 兼容 Chat Completions 接口，填写名称、API 地址、模型和可选密钥；地址可以是服务根路径、`/v1` 或完整 `/chat/completions` 路径。远程地址要求 HTTPS，HTTP 仅允许 loopback；请求不跟随重定向。配置和密钥只保存于本应用 Keychain 的 `ai-models` 项，不复用其他 Agent 的凭据。

新建页选择 AI 模型后可以直接对话，也可以调度已接入设备。模型可按需查询设备、已知项目、相关会话，创建任务并读取进度；任务卡片可打开实际 Agent 会话。选定项目时，任务必须使用该路径及对应设备。相同一轮内相同任务参数使用稳定 requestKey，避免模型重复调用造成重复下发；停止调度不会取消已经提交的 Agent 任务。此进程内功能不需要打开 MCP，也不改变 MCP 或手机中转的权限。

独立 AI 对话（含调用结果）保存于 `~/Library/Application Support/Agent Connect Native/ai-conversations.json`，目录 0700、文件 0600；无法解码时保留原文件并暂停写入。模型会收到本对话内容及按需读取的设备信息。接口支持流式文本、function tools、普通 JSON 返回、取消和错误提示。上下文上限由配置填写；仅当接口返回实际 usage 时显示占用，未知时不猜测。

`NewConversationView.swift` 管理新建页，`DirectAIClient.swift` 管理 HTTP/SSE，`DirectAIStore.swift` 管理对话与任务循环，`DirectAIViews.swift` 提供配置及原生聊天界面。协议参考：[OpenAI Chat Completions API](https://developers.openai.com/api/reference/resources/chat)。

隔离验收：先运行 `AGENT_CONNECT_BUILD_TAG=features npm run package:mac`，再运行 `node scripts/direct-ai-smoke.mjs`。该脚本只访问临时 loopback fixture，使用内存配置和模拟设备；验证流式工具参数拼接、查询与下发、重复任务键、选定项目约束、JSON 返回、取消及鉴权错误处理，不读取用户密钥或提交真实 Agent 任务。真实 AI 服务需在设置中配置后单独验证。


## 额度、上下文与工件

侧栏底部的「额度」和「设置 → 额度」按账号展示。同一服务的多个设备确认登录同一账号后，共用一张卡片，显示最近可用的一份额度和设备数。无法确认账号的设备单独收在可展开的列表中。手动刷新可跳过 5 分钟缓存，并发请求会去重。刷新失败时标记上次数据，确认设备已切换账号时清除旧账号的余额。

- Codex Remote / 本机：`account/rateLimits/read`，显示主/次窗口剩余百分比、重置时间及接口提供的额外额度；逐主机配对要求不变。
- Kimi Remote：主机的 `/api/v1/oauth/usage`，支持 5 小时、7 天、月度窗口和额外用量钱包，以实际返回字段为准。
- 本机 DSH：通过其已配置的 DeepSeek 官方凭据调用 `GET https://api.deepseek.com/user/balance`。密钥只在原生内存中使用，不进入 JS、设置或日志，不跟随重定向。此数值是本机 DSH 对应的 API 账号余额，不能当作其他远程 DSH 主机的余额。

每个对话的输入框旁有上下文圆环，点击显示 token 数与上限。Kimi 使用 context 事件，ACP 使用 `usage_update.used/size`，Codex 使用最近一次 `last.totalTokens/modelContextWindow`，不使用累计 total；Claude 使用最近一条 assistant usage 加上 result modelUsage 返回的 contextWindow，标为估算。没有返回窗口上限时显示「—」，不猜测模型容量。

消息中的代码块支持复制和预览；文件链接、Codex 文件变更显示工件卡片，对话顶部汇总文件工件。支持 HTML、SVG、图片、PDF、UTF-8 文本与代码。预览按点击加载，最多 8 MB，文本视图最多展示前 300,000 字符，可复制/另存为。远程文件从其设备协议读取，本机文件验证工作目录及真实路径；不会把远程路径交给本机文件系统。工作目录以外的文件暂不预览。

HTML/SVG 使用无持久化 WebKit，禁用 JavaScript、外部资源、表单提交与页面导航；交互型应用需在正常开发预览环境运行。应用 UI 本身仍为原生。

界面细化：侧栏使用低对比度选中态，Agent / 设备分组可折叠且记住状态；会话按今天、昨天、过去 7 天、更早分组。聊天正文使用原生标题、列表、引用与横向滚动表格，连续思考/工具记录默认折叠，Codex 浏览器完成指令归入执行记录。输入框随内容增高（48–160 pt），能力控件与上下文圆环位于底部，已选 Skill / Goal 显示为可移除标签。打开工件暂时收起导航，切换到聊天和工件双栏，可专注预览、查看源码、切换窄屏；关闭后回到原有会话列表与选中状态。

本轮原生 UI 验收：检查 Kimi 已有对话的工件双栏、源码、窄屏、专注模式与关闭恢复；检查额度浮层及设置额度页、设备分组折叠、多行草稿增高与清空；检查 Codex 已有对话的工具记录展开和上下文圆环。布局检查未发送新消息。Release 构建、签名验证、lint 与 typecheck 通过。

`--experience-probe` 读取已授权设备的额度，验证测试工件读取和上下文事件；只输出状态和数量，不输出令牌、余额数值或用户聊天正文。与普通客户端错开运行，避免刷新凭据竞争。


2026-11-27 增量验收：46 项 TypeScript 测试、lint、typecheck、原生 Release 构建及签名校验通过。真实读取两台已配对 Codex 的额度、Kimi 的三个额度窗口及本机 DSH 官方余额；Codex/Kimi 远程测试文件读取通过。原生 UI 实测 Kimi/DSH 的上下文圆环、Codex 活跃对话的用量更新、独立额度页及刷新恢复；Kimi Remote 消息中的 HTML/SVG/PNG/PDF 文件卡片和 HTML 代码块均成功预览。HTML/SVG 为静态内容，PNG 适应窗口，PDF 使用 PDFKit。

Codex 的轻量恢复不保证重放旧对话的用量；未返回用量的闲置会话显示未知，收到后续用量事件后自动补齐。保留最近对话的订阅与上下文数据，不为获取比例而强制加载全部历史。非常大的对话首次同步仍可能受目标主机响应速度影响。

## 会话管理与主 Agent 调度（2026-11-27）

导航保留全部与进行中，不再使用打开后会消失的待处理筛选。未读和待处理状态仍显示在列表行中；右键支持本工具内置顶，保存到本机偏好，置顶分组排在日期分组之前。Codex 使用 `thread/readState/update` 和已看到列表中的 `expectedRevision` 同步官方已读状态；冲突不自动重试。其他 Agent 未提供读回执时，本工具保存自己的阅读位置，不声称已同步到官方客户端。

会话右键菜单始终可复制 Session ID、项目路径和标记未读，其余操作按设备能力展示。Codex 接入 archive/delete/fork/name 接口，Fork 设置 `deferGoalContinuation`，避免复制后自动续跑 Goal。Kimi 从主机 OpenAPI 探测动作，并兼容 2.7/2.8 的 Fork 漏报：安装包内原生动作分发器以及远程 2.8.1 实测都支持 `POST /api/v1/sessions/{session_id}:fork`。模型列表失败不会再遮蔽管理动作，手动重新读取会清除能力缓存。Kimi 仍未提供已读回执。Claude Code 接入官方 `<project>/<session>/archived.json` 归档标记（根据已安装 2.1.332 校验），之后新的用户提示会解除归档；删除把会话记录和附属数据一起移到 macOS 废纸篓，失败时回滚，项目文件不受影响。ACP 只有声明对应 sessionCapabilities 才显示操作。删除经过用户确认，运行中对话先停止再管理。本应用独立 AI 对话支持重命名、归档、删除与复制，归档可在 AI 模型设置里恢复。

设备栏将全部本机 Agent 收在“本机”，远程按设备名称归组。设置中的“归属设备名称”可显式合并同一物理设备的不同服务连接，仅影响呈现与筛选，不合并厂商凭据或逐设备配对权限。本机已发现 CLI 默认接入（OpenClaw 除外）；此前关闭的 CLI 也可以直接从新建页选择并启用，无需本应用再做一轮 OAuth，仍使用 CLI 自身已配置的账号。本机 Agent 默认以完全访问启动，可在设置中关闭（见「本机 Agent 启动、文本调度与更换 Agent」）。

新建页和聊天输入框提供模型选择。ACP 同时兼容旧 models 和新 configOptions，包含分组模型与 session/set_config_option。新建工作区在小型项目浮层输入绝对路径；本机创建目录，Codex Remote 调用 fs/createDirectory，Kimi Remote 调用 fs:mkdir 并注册 workspace。工作区指该设备上的项目目录，不隐式创建 Git worktree。

新建页可以选择支持的本机 Agent 作为主 Agent。客户端将自己的 MCP 配置交给新会话：Codex 的线程配置、Claude 的 --mcp-config、ACP 的 session/new.mcpServers（要求 HTTP 能力）。内部 MCP 只在本机 47823 监听，使用进程生命周期内的随机密钥，独立于对外 MCP 开关；重启恢复时重新生成密钥。主 Agent 可查设备/项目/会话并下发带 requestKey 的任务，任务执行和审批仍在目标 Agent。本机 MCP 无法直接被远程主机访问，因此远程连接暂不提供主 Agent 开关。

为减少卡顿，本机历史文件扫描在后台执行，ACP/Claude 流式快照合并为每 100 ms 一次，长工具记录每次只渲染 12,000 字符且可继续加载/复制全文，原生 RPC 设置超时反馈。上述优化不等同于保证所有目标 Agent 都不会挂起；工具执行时间仍取决于目标进程。

本轮实测：50 项 TypeScript 测试通过；本机 Kimi 主 Agent 在新建的测试工作区中成功调用注入的 `agent-connect.list_devices` 并返回 `MCP_LEAD_OK`，没有派发其他任务或修改项目文件。真实目录探测返回 Kimi 16、Codex 10、Hermes 68、DSH 4、Claude 6 个可选模型。两台 Codex 中一台返回读回执，另一台没有返回；只有前者可同步官方已读。Kimi 本机某个既有会话加载返回 Internal error，新建会话及 MCP 调用正常，界面保留错误反馈与重新读取入口。内部 MCP 鉴权路由、AI 流式请求、工具参数、去重、取消和 JSON 回退另由 loopback fixture 验证。

真实管理验收另外创建了独立 Kimi 测试工作区与空会话，完成远程 mkdir/workspace 注册、重命名、读取标题确认与归档。Codex 在既有验收会话中完成未读 → 已读回执更新，并恢复初始阅读状态；未删除用户对话。结果记录在 `build/research/management-actions.json`。新建页与聊天页的模型菜单均使用平铺选项，不再由 Picker 自动生成第二级菜单。

原生界面验收：两处模型菜单一次展开全部选项，Codex 右键管理动作与删除确认正常；测试会话标未读后进入待处理，打开后退出待处理。项目浮层能内联展开新建工作区表单。分栏改用显式控制 safeAreaRegions 的 AppKit hosting views，去掉重复的 32 pt 标题栏留白，并检查新建页、工件并排/专注模式及关闭恢复。启动默认显示全部设备的会话列表；CLI 模型发现等待非缓存的会话列表，避免启动时误将模型读空。

## 紧凑导航与管理校正（2026-11-28）

双栏模式的图标栏从 76 pt 缩至 52 pt，完整侧栏默认宽度从 212 pt 缩至 192 pt。搜索入口和 ⌘F 在侧栏打开搜索浮层；列表标题直接展开全部、进行中、Agent、本机、远程设备的平铺选项。列表行只显示单行标题、工作区、设备和 Agent 图标，不显示消息摘要。置顶保存在本工具内，不声称同步到各 Agent 原生客户端。

验收：72 项 TypeScript 测试及 lint、typecheck 通过；Swift 隔离目录测试覆盖官方归档格式、后续用户消息解除归档、工具结果不解除归档、废纸篓打包、失败回滚及符号链接拒绝。原生 UI 已验证 52 pt 侧栏、范围下拉切换远程设备、侧栏搜索过滤、置顶分组、Claude 归档和删除菜单。Kimi 2.8.1 真实临时会话的重命名、Fork、归档和删除通过，两条测试会话均清理，不读取用户会话消息进行探测。

真实 Kimi 生命周期检查：运行构建产物 `Agent Connect --management-probe --lifecycle`。它只操作自己新建的空会话，在现有工作区中创建后 Fork、归档并清理，输出接口版本和结果，不发送模型提示。不要与普通客户端并行运行，以免凭据刷新竞争。

## Token 靶场（2026-11-28）

统计页弹匣下增加“进入靶场”。使用原生 SpriteKit 渲染，浅色为奶油白、珊瑚橙与紫色，暗夜为荧光绿与青色。45 秒移动靶挑战支持鼠标瞄准、按住连射、空格开火、左右方向键选择目标、R 换弹；每匣 40 发，自动换弹，连击最高 5 倍，显示弹痕、粒子、命中分数与回合成绩，并保存最高分。每发按当前统计范围的 25K Token 换算；不足一发时提供 40 发练习弹。每局独立计算虚拟弹药，不写入用量记录或真实额度。

关闭、暂停、切出应用和最小化时停止游戏更新与连射；打开靶场时暂停背后仪表动画。系统减少动态效果设置下靶子固定并减少粒子。移除会话/模型菜单的手动重载入口，以及统计页读取耗时和底部协议摘要提示。

`swiftc native/macos/TokenRangeState.swift tests/token-range.swift -o build/token-range-test && build/token-range-test` 验证弹药守恒、连击得分、射速、自动/手动换弹、暂停、回合超时及练习弹。原生界面实测键盘连射 41 次并触发自动换弹、鼠标脱靶重置连击、暂停恢复、45 秒结算；浅色与暗夜均已检查。

## 聊天、分组和调度记录（2026-11-28）

现有 Agent 对话使用紧凑原生输入框：附件、Skill、MCP、模型与权限按主机能力显示，模型菜单平铺。输入 `/` 可搜索命令、Skill 和模型；支持上下键、Enter、Tab 与 Escape。空草稿按上键找回此前提问，下键恢复；编辑过的草稿不会被历史覆盖。右上角“我的提问”与 ⇧⌘F 搜索已加载的消息，点击定位并高亮，也能引用或放回输入框。读取更早消息仍需用户主动操作。Markdown 围栏代码支持未闭合的流式输出，长代码和长提问可折叠。

对话标题旁的「对话列表设置」可以切换合并、按设备、按类型或按工作区显示，也可以筛选某个设备、Agent 或工作区。工作区按设备和完整路径区分。点「新建分组」可从所有设备和 Agent 的对话中搜索、多选并命名。已保存的分组可从「我的分组」打开，在「编辑当前分组」中调整成员。右键单条对话也能将它加入多个分组。分组与显示方式保存在本机，删除分组会保留原对话。

调度任务在发往目标 Agent 前持久化，记录来源对话、设备、Agent、工作区、任务、选择原因及结果。Direct AI 和注入内部 MCP 的本机主 Agent 都使用可信来源标记；内部 MCP 为每个主会话分配独立凭据，工具参数不能伪造来源。聊天页“调度”可查看当前对话派发记录、刷新进度、打开执行对话。进程重启后未确认完成的任务标为待确认，不能自动重发。此处建立的是可追踪的任务派发机制，尚不是完整的依赖图编排器。既有任务不回溯推断来源。

MCP 面板读取 Codex/Claude 的原生服务列表，并可新建注入 Agent Connect 调度 MCP 的本机主会话。远程主机不能访问本机回环地址，不显示无法生效的安装按钮。权限选项调用各 Agent 自己的权限字段；Codex 的「完全访问」同时关闭沙箱（`dangerFullAccess`）。

## 后台连接与三天 SQLite 缓存（2026-11-28）

远程 Codex、Kimi 的设备事件订阅独立于选中对话，启动后在后台保持。进行中和等待处理的会话全部保留订阅，不受空闲会话缓存数量限制；额外预热少量最近使用的远程会话。闲置会话连接池为 12 个，当前查看、运行中和待审批会话不淘汰。原生菜单跟踪期间心跳计时继续运行，切回应用或 Mac 唤醒会检查连接并恢复同步；不自动重放消息或工具调用。

`~/Library/Application Support/Agent Connect Native/conversations.sqlite` 使用 SQLite WAL 保存实际打开/连接过的会话快照。读写在独立 actor 中执行，流式写入合并为每秒最多一次/会话。按最后打开或连接时间滚动保留三天，启动和维护时清理过期项；数据库权限为 0600。打开时先发布缓存，再同步服务端快照，缓存不能使发送按钮提前可用，旧审批不从缓存恢复。归档、删除和退出账号时清理对应缓存。不会为了填充缓存遍历未打开的历史。

远程 Codex 的长对话实测返回约 20 MB、197 段数据，超过旧实现的 16 MB 重组上限，导致断线后反复初始化。重组上限改为有界的 64 MB，并使用分块 UTF-8 解码避免构造数千万个中间字符串。独立测试覆盖超过 16 MB 的真实格式分段、中文/emoji、非法 UTF-8 和消息不重放。

新增 SQLite 测试验证重开持久化、设备隔离、滚动三天清理、权威空快照覆盖和删除；后台连接测试验证无需选中会话即可订阅、重复发现不重连、撤销后停止、所有进行中任务保留以及缓存不会覆盖更新的服务端数据。调度 loopback fixture 验证来源隔离、稳定任务键、流式请求、取消和非流式兼容。

后续性能定位发现，长会话首屏即使缩为 6 轮仍有约 7.4 MB 原始数据，JavaScriptCore 字节循环解码约 15 秒。macOS 改为 `CodexPayload` 在 Foundation 中校验、拼接 base64 分段并解码 UTF-8；保留 TypeScript 实现供其他运行环境使用。原生桥测试解码 7.83 MB（含中文、emoji 和跨分段字符）用时 934 ms，并验证错误长度、非法 base64/UTF-8 和超限拒绝。首屏请求最近 6 轮，更早消息以 8 轮分页读取。

最终 Release 实测：m1 的 7,467,656 字节响应在最后一段到齐后 139 ms 完成解码与 JSON 解析，本次没有重连；两台 Codex 与远程 Kimi 设备通道都为已连接。原生 UI 重启后，Codex 在“正在连接”时已经显示 SQLite 缓存中的消息，随后进入“已连接”并出现最新内容；Codex → Kimi → Codex 切换两次均直接显示已连接。自定义分组的创建、会话加入（计数 1）、按设备/项目显示、移除分组保留对话已验收，临时分组已清理。最终 lint、typecheck、81 项 TypeScript 测试、Swift SQLite/导航/解码检查及调度 loopback 测试通过。签名验证通过，新版安装并运行在 `~/Applications/Agent Connect.app`。

## 请求治理、改动面板与本机终端（2026-11-29）

- 请求治理（`src/core/request-governor.ts`）：失败分为可重试、限流、致命三类。配对失效、未配对、登录过期、401/403 等致命错误会挂起该主机的所有订阅，不再自动重连，直到用户手动刷新、重试设备、强制重连、配对、登录或验证。可重试错误由同一主机的全部订阅共用一个半抖动指数退避窗口（上限 2 分钟），同一窗口内的多次失败只计一次。HTTP 429 遵守 `Retry-After`（原生 HTTP 透传该头，范围 1 秒–15 分钟）。账号设备目录因致命错误失败后，60 秒定时刷新跳过该账号，`refresh(force)` 或用户操作解除。写操作从不自动重放。`pool.ready` 改为由订阅事件驱动，不再轮询。
- 同一 ChatGPT 账号重新登录（本机账号或设备授权）会保留本客户端的设备密钥、注册和逐台配对；换成其他账号才会清空。
- 设备设置：Kimi 与 Codex 账号卡片在每种状态都提供主操作（连接、验证、添加主机或设备、刷新），右上角菜单提供重新验证、切换账号、断开。
- 对话缓存（`ConversationCache.swift`）：运行中的对话每 15 秒最多写一次快照，一轮结束后 1 秒内写入，退出应用时再写一次；会话摘要 `conversations.json` 至多每 10 秒写一次。相同快照不重复写入，打开时间戳更新有节流，过期清理至多每 10 分钟一次，读取时过滤过期行。`secure_delete` 只在显式删除时开启，WAL 上限 4 MB。
- 统计存储迁移到 `token-usage-v1.sqlite`（`TokenStore.swift`），只写变化和删除的行；旧 JSON 首次导入后改名为 `.migrated-backup` 保留。
- 改动面板也收录其他 Agent 的文件编辑：Claude 的 Edit / MultiEdit / Write、ACP 工具调用中的 `diff` 内容（旧文本 / 新文本）、Kimi Remote 的 Write / Edit 参数，由按行比对生成 diff。ACP 声明 `fs.readTextFile`，只读取当前会话项目目录内 4 MB 以内的 UTF-8 文本（解析符号链接后校验路径），不开放写入。
- Codex 改动：订阅 `turn/diff/updated`，按轮次保存统一 diff；标题栏「改动」面板提供本轮、全部和工作区（`gitDiffToRemote`，按需读取，缓存 2 分钟，本轮结束或 diff 更新时失效）三种视图。`/` 命令可启动代码审查（`review/start`：未提交改动、基准分支、commit 或自定义要求，可放到新对话），运行中 ⌘↩ 追加指令（`turn/steer`，以 `expectedTurnId` 为前置条件），回退上一轮（`thread/rollback`，只改对话历史，不撤销文件）。主机回报未知方法后，本次连接内隐藏对应入口。
- 本机终端：使用 SwiftTerm（MIT，1.99.x）与原生 PTY，只在本机运行，不经过 MCP 或手机中转。全局终端支持多标签，从主目录启动（⌃` 或侧栏入口）；本机对话的标题栏「终端」在项目目录打开，切换对话时进程保留。退出应用时结束全部 shell；同时运行上限 12 个。SwiftTerm 带有 SwiftPM 构建插件，构建脚本因此传入 `-skipPackagePluginValidation`。

验证：119 项 TypeScript 测试、typecheck；Swift 独立测试 `tests/conversation-cache.swift`、`tests/token-store.swift`、`tests/diff-model.swift`、`tests/local-shell.swift` 及原有测试；`Agent Connect --desktop-selftest`、`--statistics-selftest`、`--shell-selftest`（在临时目录真实启动 PTY，校验工作目录与输出）。

安装实测（2026-11-29，已登录账号、8 台设备、176 条会话、2 个运行中会话，空闲 120 秒）：CPU 1.17 秒（约 1%），常驻内存约 135 MB；对话缓存 WAL 与统计 WAL 零写入，会话摘要写入 4 次。统计迁移导入 31,568 条记录，文件指纹、检查点与会话模型数量与原 JSON 一致。

### 跟手与界面（2026-11-29）

- 当前对话的状态（消息、运行状态、连接、计划、diff、草稿等）移到独立的 `ConversationState`；`AppModel` 只保留转发属性。流式输出和输入时只刷新对话区，侧栏与会话列表不再重算。滚动使用原生底部锚点，流式跟随每 50 ms 至多一次。
- 对话标题栏只保留状态、刷新、检查器开关（⌥⌘I）和查找。检查器停靠在右侧，包含改动 / 终端（仅本机对话）/ 工件 / 调度四个页签，实色背景，宽度 340–760 可调，开关状态会保存。
- `DesignSystem.swift` 统一间距、圆角、字号与面板色；正文区最小字号 10 pt（统计页动画场景除外）。
- 审批卡片显示工具名、命令或改动预览（等宽、可展开）；对话首次加载显示骨架；提示信息 6 秒后自动消失。
- 请求计数接入 HTTP 出口，单主机每分钟超过 120 次会提示一次；`requestStats` 返回当前分钟计数。App 激活或 Mac 唤醒时缩短可重试的等待。

安装实测（已登录账号，空闲 120 秒）：CPU 0.94 秒（约 0.8%），物理内存 205 MB（峰值 253 MB）；对话缓存与统计 WAL 零写入，会话摘要写入 4 次。

### 界面重做（2026-11-30）

- 尺寸统一：`DS.Rail` 规定左侧图标栏宽 56 pt；所有按钮都是 36 pt 方格，SF Symbol 16 pt（medium 粗细），品牌图标 18 pt，菜单与按钮共用 `RailGlyph`。品牌素材加载时由 `BrandIcons.trimmed` 按彩色像素裁掉透明边、白色底板和阴影（Kimi、Codex 的图案原本只占画布 55%～60%），黑白线稿（Hermes）保持原样，因此同一尺寸下视觉大小一致。实测图标栏内所有图标显示为 15～18 pt。各栏标题高度都是 `DS.headerHeight`（52 pt），交通灯旁的内边距是 `DS.trafficLightInset`。阅读区宽度上限 `DS.readingWidth`（760 pt）。
- 颜色：侧栏、列表、对话区和检查器的背景色都在 `ContentView.swift`、`DesignSystem.swift` 中定义，浅色是同一组暖灰，深色是同一组中性灰。选中态统一用 `DS.rowSelection`。菜单按钮统一使用 `.menuStyle(.button)` 加 `.buttonStyle(.plain)`，不再出现系统边框和颜色不一致。
- 对话列表：每行显示标题，下面一行是「项目 · 设备 · 相对时间」，时间由 `ChatFormatting.relativeTime` 生成。右侧只显示一个状态：需要处理、进行中、未读或置顶。
- 消息：Agent 身份只在每轮回复开头显示一次。执行过程按 `ActivityKind` 归类，收起时显示「思考 · 运行 3 条命令 · 修改 2 个文件」这样的摘要；展开后是时间线，每个步骤一行，命令会去掉 `/bin/zsh -lc` 包装，改文件的步骤显示 +/− 行数，没有内容的思考条目隐藏。Codex 回答问题时用的 `<send_user_message_question_reply>` 显示为「回答了 Agent 的问题」卡片。复制、引用、编辑按钮只在鼠标悬停时出现。等待 Agent 首次输出时显示三点动画。
- Markdown：行内代码用等宽字体加底色；标题按级别加上间距；列表缩进 18 pt；引用使用灰色竖线；表格表头加底色。代码块头部显示语言、自动换行、预览和复制，超过 13 行可展开。
- 输入框：附件、Skill、MCP、Plan、Goal、代码审查、回退和全部命令收进左侧「+」菜单，Plan 和 Goal 开启后显示为可关闭的标签。右侧依次是模型、权限、上下文和发送。⌥⌘↑ 和 ⌥⌘↓ 定位上一个或下一个提问，⇧⌘H 打开「我的提问」。
- 改动面板：改为单列文件卡片，点开显示 diff。diff 隐藏 git 头信息，左侧显示新旧行号，增删行使用浅色底，深色模式有对应配色。
- 新建对话：标题居中，下面一行说明任务会在哪台设备上由哪个 Agent 执行。Agent、项目、模型选择器统一成同一种样式，没有选项目时以橙色提示。

验证：`swiftc -parse-as-library native/macos/ChatFormatting.swift tests/chat-formatting.swift`（命令包装去除和相对时间），以及原有的 Swift 独立测试；124 项 TypeScript 测试、lint、typecheck；Release 构建；浅色和深色模式实机截图检查对话、执行过程展开、改动面板和新建对话页。

### 连接、打断与列表修正（2026-11-30）

- 打断：Kimi Code Server 的停止接口是 `POST /api/v1/sessions/{id}:cancel`（参数 `include_background: true`）。原来调用的 `:abort` 不存在，所以停止一直报不支持。现在按主机的 openapi 选择接口，主机只提供 `:abort` 时仍用它。Codex 用 `turn/interrupt`，Claude 用控制消息 `interrupt`。输入框运行中会显示一条状态栏，右侧是停止按钮，快捷键 ⌘.。
- 追加指令：Kimi 接入 `POST /api/v1/sessions/{id}/steer`（`prompt_id` + `content`），能力以 openapi 是否提供该路由为准。Codex 沿用 `turn/steer`。运行中按 ⌘↩ 或主按钮都会把输入框内容追加到当前任务；不支持追加的 Agent 只显示停止。Claude Code 在流式输入时，运行中写入的消息存在恢复会话后丢失的已知问题，暂不开放。
- 已删除和已归档的对话：主机只推送新建，不推送删除。`AgentHub.prune` 在每台设备拉取第一页时对账：完整列表里没有的行一律移除；远程和本机 Codex 的 `thread/list` 都按 `updated_at` 倒序返回，所以比第一页最早一条还新的缺失行也移除。Codex 另外用 `thread/list` 的 `archived: true` 取已归档列表（最多 100 条），缓存里对应的行直接移除，不管它排在第几页。Claude Code 和 Qoder 本机的列表读的是本机会话文件（`listsOffline`），所以 Agent 关闭、设备显示离线时也照常对账。运行中的行，以及一分钟内本地新建、主机还没列出的行会保留。
- 断连：Kimi 主机每 10 秒发一次 ping，客户端 20 秒内不发任何数据就会被断开。原来只在收到 ping 时才回 pong，经过本机代理时 ping 一旦延迟，连接就会断。现在客户端每 10 秒主动发一次 pong，25 秒收不到任何帧就重连。原生层对所有 WebSocket 每 20 秒发一次协议 ping，ping 失败立即交给协议层的退避重连。
- 关闭预览白屏：所有界面共用一个 `NativeColumns`，各栏的视图按 pane id 保留。打开或关闭预览只增删变化的那一栏，对话、列表和侧栏不再重建。分栏底色设为画布色。
- 列表：改为一条平铺序列（分组标题和行各有唯一 id），行在置顶和日期分组之间移动时会重新渲染，取消置顶不再残留图钉和高亮。选中态改为系统侧栏的中性灰底，侧栏和列表使用 `NSVisualEffectView` 的 sidebar 材质。
- 顶部：`.inspector` 给主内容额外加的标题栏安全区已忽略，对话、列表、检查器和预览的标题都是 52 pt，并且在同一行。标题栏左侧显示 22 pt 的 Agent 图标，运行中、正在重连等状态显示为标题旁的胶囊。错误和通知改为标题下方的浮动提示。
- 预览 Markdown 文件时按文档排版显示，可以切到源文件。

验证：127 项 TypeScript 测试（新增 Kimi 停止和追加的路由选择、两种删除对账规则）、lint、typecheck、Swift 独立测试、Release 构建；实机打开并关闭预览，在关闭后 60 ms 和 400 ms 截图，均未出现空白。

## 只接开放接口、Kimi 风格界面与性能（2026-11-30）

- 移除 ACP：删除 `src/core/acp.ts` 及本机 Kimi（`kimi acp`）、Hermes（`hermes-acp`）、OpenClaw（`openclaw acp`）三个 Provider、进程启动参数、设置入口、`localReadText`、DSH 本地会话元数据读取和相关测试。现在只对接各 Agent 官方开放的接口：远程 Codex / Kimi Code Server、本机 Codex `app-server`、Claude Code `stream-json`，以及已运行的 DSH Web 服务。本机 Hermes 不再被调用。Hermes 和 OpenClaw 的品牌图标与历史统计读取保留。
- 空闲 CPU：SwiftUI `.inspector` 会让窗口分栏在每一帧重新布局。打开一个不在运行的对话，主线程占用约 50%。检查器改为对话区右侧的普通一栏，宽度在 340–760 pt 之间，可拖动调整并记住宽度。对话快照只写入发生变化的字段。窗口不再允许拖动任意背景移动，只有各栏标题区可以拖动窗口，这样每次内容变化时不用重算可拖动区域。列表中的运行状态改为静态圆环。实测：空闲对话页 0.0–0.1%，打开检查器 0–0.9%，运行中对话只在收到新内容时短暂升高。
- 晃动：底部锚点只作用于初始滚动位置（`defaultScrollAnchor(.bottom, for: .initialOffset)`）。新内容由代码主动跟随，每帧最多一次。切换对话时会重建滚动视图，避免沿用上一个对话的滚动位置，导致短对话显示为空白。
- 菜单勾选：选项改用 `Toggle`（`MenuCheck`），显示 macOS 菜单原生的勾。用 `Label` 加 `checkmark` 图标时，系统会把它当成普通图标，勾不会出现。
- 配色参考 Kimi Code 1.5.1 安装包中的样式：对话区纯白，深色为 #141415；侧栏 #F8F9FA，深色为 #0E0E0F，为实色、不用毛玻璃；分隔线是 0.5 pt 的 8%–13% 透明度细线；选中底色 6%，悬停 3.5%。双栏模式下，图标栏和会话列表合并为一栏（`NavigationColumn`），之间没有分界缝。顶部标题行给窗口按钮留出 70 pt，并放置对话范围菜单、列表布局和新建按钮。
- 对话区：标题改为「项目 / 标题 …」面包屑，`…` 打开对话操作菜单，Agent 和设备显示在右侧胶囊中。回复不再重复 Agent 名称，复制、引用按钮常驻在回复下方。用户气泡最宽 456 pt，圆角 16 pt。代码块为白底、0.5 pt 边框、16 pt 圆角，标题行显示语言图标和名称。一轮回复有文件改动时，下方显示「N 个文件已修改 +a −d」卡片：先列 3 个文件，其余可展开，点击打开检查器的改动页。回复引用多个文件时，合并为一张同样样式的文件列表卡片。输入框为 24 pt 圆角卡片，带 0.5 pt 边框和柔和阴影；左侧是「+」和权限（不询问即执行的权限显示为红色），右侧依次是上下文用量、模型和发送按钮。

验证：123 项 TypeScript 测试、lint、typecheck，以及 7 项 Swift 独立测试；Release 构建；浅色和深色实机截图；用 `ps` 采样 CPU，并用 Instruments SwiftUI 模板定位每帧重复更新的来源。

### 对话区按 Kimi Code 实物重排（2026-11-30）

上一版的对话区是按参数拼出来的，结构和 Kimi Code 不一样：所有工具调用先汇总成一个「思考 · 查看 · 运行」的块放在回复上方，每段回复下面都挂复制和引用按钮，运行状态条压在输入框上方。这一版对照 Kimi Code 的实机截图，把结构改成一样的。

- 时间线：`TranscriptBlock.segments` 不再把带 `final_answer` 的轮次拆成「执行过程 + 回复」两段。现在完全按时间顺序输出：过程说明和回复作为正文，连续的工具步骤合为一段，夹在正文之间。
- 活动行（`ActivityRun`、`ChatToolRecord`）：单个步骤显示为一行，左侧 20 pt 图标列，文字为 60% 灰、13 pt，例如「思考过程 ›」「运行 cd … ›」「查看 /tmp/a.png ›」。多个连续步骤合并为一行摘要，如「运行了 2 条命令 · 查看了 1 个文件 ›」，点开逐行列出各步骤。正在执行的那组默认展开，摘要写成「正在运行命令 · 已运行了 1 条命令」。步骤详情缩进 28 pt 显示：思考显示正文，工具显示白底细边框卡片，可在输入和结果之间切换。工具自带的 `title` 参数作为说明显示在类别名后面，例如「运行脚本 截图当前对话」。
- 回合结尾：一轮结束后，在最后一段回复下方显示一次复制和引用按钮，复制内容是整轮的回复。正在运行时，页面底部显示 Agent 图标和「工作中…」，文字明暗缓慢交替；开启「减弱动态效果」时保持静止。
- 用户气泡：底色 #F5F5F5（深色 #262626），圆角 12 pt，内边距 10×12，最宽 600 pt。超过 600 字或 10 行的消息折叠到 7 行，底部渐隐，并显示居中的「展开」胶囊。复制、再次编辑按钮放在气泡下方右侧，鼠标悬停时出现。
- Markdown：行内代码使用正文颜色，加 5% 底色和 13 pt 等宽字体，不再用红棕色。标题 20/18/16 pt；段落间距 14 pt。
- 输入框：圆角 28 pt。运行状态条去掉，改用占位文字说明运行中发送的行为（「输入会立即插入运行中的回合 · ⌘↩ 发送」）。运行中停止和发送按钮并排，停止为红色方块。计划进度从对话里的卡片移到输入框上方，显示为「当前进度 x/y」胶囊（`ComposerStatusPills`），点开看完整步骤。
- 标题栏统一为 48 pt。运行中不再显示「运行中」胶囊，列表圆环和底部的「工作中…」已经表达了运行状态。
- 会话列表：每行两行，第一行是标题（13.5 pt，90%）加右侧时间或状态，第二行是 Agent 小图标加项目名（12 pt，45%）。设备名移到悬停提示里，行高 53 pt；分组标题改为 12 pt，32% 灰。

验证：7 项 Swift 独立测试（`chat-transcript` 新增了按时间顺序分段的断言）、123 项 TypeScript 测试、lint、typecheck；Release 构建；在浅色和深色模式下，实机截图检查运行中的长对话、带代码块和改动卡片的对话以及短问答；空闲对话页 CPU 采样为 0–2%。

### 侧栏顶部与窗口按钮（2026-11-30）

- 窗口按钮：`WindowChrome` 把系统标题栏容器调到 48 pt 高，把三个按钮垂直居中放进去，横向位置是 18/38/58 pt，和 Kimi Code 一样落在标题行中间。系统重排标题栏时会把按钮放回默认位置（例如切换对话、窗口切换前后台或调整大小时），所以同时监听按钮和容器的位置变化，在同一轮和下一轮主线程中再放回去。最后一个按钮右边缘在 72 pt 处，靠左边缘的标题统一留出 86 pt（`DS.trafficLightInset`）。
- 侧栏顶部：标题行里只放收起列表的按钮；列表收起后，展开按钮出现在对话标题栏。标题行下面有一条 0.5 pt 细线，和对话区标题下面的线连成一条；图标栏和列表之间也有一条竖向细线。
- 列表上方按 Kimi Code 的写法放了「新建对话 ⌘N」「搜索 ⌘F」两行，图标配文字。下面一行是灰色的范围菜单（「全部对话 ⌄ 128」）和列表布局按钮，再往下是会话列表。

### 模型分组与推理强度（2026-12-01）

- 模型列表原本就是完整的：Kimi Code Server 的 `GET /api/v1/models` 不分页，本机实测返回 16 个模型，分属 `slax`、`slax-cc`、`managed:kimi-code` 三个 provider。之前的菜单把这些模型平铺在一起，只显示模型名，看起来像少了一部分。另外，模型数据里的推理等级被丢掉了。
- `ModelOption` 增加了 `group`（provider）、`efforts`、`defaultEffort` 和 `thinking` 四个字段。Kimi 由 `kimiModels()` 读取 `provider`、`support_efforts`、`default_effort`、`capabilities`，判断规则与 Kimi Code 桌面版一致：带 `always_thinking` 表示始终思考；带 `thinking`、有等级列表或设置了 `adaptive_thinking` 表示可以开关；其余表示不支持思考。没有声明默认等级时取中间一级。Codex 由 `codexModels()` 读取 `supportedReasoningEfforts`、`defaultReasoningEffort`，并跳过 `hidden` 模型。
- 发送：Kimi 在 `/prompts` 里用 `thinking` 传等级，Codex 在 `turn/start` 里用 `effort` 传等级。Codex 的 Plan 模式原本把 `reasoning_effort` 写死为 `medium`，现在优先使用用户选择的等级，没有选择时用该模型声明的默认等级。
- 菜单：有多个 provider 时按 provider 分组，`managed:kimi-code` 显示为 Kimi Code；只有一个 provider 时（如 Codex）平铺显示。菜单底部的「推理强度」列出当前模型支持的等级，可开关思考的 Kimi 模型另外提供「关闭思考」。输入框里显示为「模型 · High」，等级用主题色。切换模型后，如果原来选的等级新模型不支持，就清空，改用新模型的默认等级。新建对话页也能选等级，并提供「刷新模型列表」。

验证：125 项 TypeScript 测试（新增两项，分别覆盖 Kimi 和 Codex 的模型解析，以及等级传给 `thinking` 和 `effort` 的路由），lint 和 typecheck 通过；实机打开 Kimi 对话和 Codex 对话的模型菜单截图确认。

### 显示真实设置与旋转圆环（2026-12-01）

- 去掉「沿用会话模型」「沿用 Agent 权限」「默认权限」这类占位选项，菜单里只列真实值，并在当前生效的那一项后面标「· 当前」。数据来源：Kimi 的 `agent` 帧提供 `model`、`thinking` 和 `permission_mode`；Codex 的 `thread/resume` 和 `thread/start` 返回 `model`、`reasoningEffort` 和 `approvalPolicy`。`turn/start` 带有覆盖参数时，会通知该 thread 的监听方更新。会话还没上报这些值时，Kimi 使用主机 `/api/v1/config` 中的 `default_model`、`thinking.effort` 和 `default_permission_mode`，Codex 使用 `model/list` 里的默认模型。用户选中的值和当前值相同时，视为没有覆盖，不额外发送参数。
- 权限名称和说明改用 Kimi Code 自己的文案：始终询问、必要时询问、完全自动。Codex 的三档权限也按这套名称对应。
- 旋转圆环（`SpinningRing`）用 Core Animation 的图层动画实现：主题色圆弧配浅色底轨，1.2 秒转一圈，由 window server 合成，不会让 SwiftUI 每帧重绘。开启「减少动态效果」时停止旋转。侧栏里运行中的会话显示这个圆环，和 Kimi Code 一样一直转。输入框旁的上下文圆环为 16 pt、线宽 2.5 pt：Agent 工作时旋转，空闲时显示真实占用比例；具体百分比放在悬停提示和弹窗里。实测：运行中的长对话页面 CPU 为 16–33%，与改动前在同一范围；空闲对话为 1–12%。

### 新建对话首页（2026-12-01）

- 欢迎区：Agent 图标外加一圈主题色光圈，问候语随时段变化（例如「中午好，想让 Agent 做什么？」），下方一行显示在线状态点和「在 某设备 上由 某 Agent 执行」。
- 输入框与对话页使用同一套规格：圆角 28 pt、0.5 pt 边框、柔和阴影，获得焦点时边框加深。底部的 Agent、项目、模型三个胶囊大小一致；未选项目时，项目胶囊显示为橙色。模型菜单不再提供「Agent 默认模型」「默认」这两项，直接显示主机配置的默认模型和推理强度（`DeviceFeatures.defaults`），并标出「· 当前」。
- 最近项目：从当前 Agent 的对话中按目录汇总，显示 6 个最近的项目，标出对话数和最近时间，点击即选中。卡片悬停时轻微上浮，选中后显示主题色描边和对勾。
- 继续最近的对话：列出当前 Agent 最近的 4 个对话，运行中的显示旋转圆环。
- 快捷键提示改为键帽样式（`KeyCap`）。

### 对话中的耗时与时间（2026-12-01）

- 两个 Agent 都会返回时间：Kimi 的每一项带 `created_at`、`started_at`、`ended_at`、`duration_ms`；Codex 的回合带 `startedAt`、`completedAt`（Unix 秒）和 `durationMs`，命令、MCP 和工具调用带 `durationMs`。`codexTurn` 和 `codexItem` 把这些字段换成与 Kimi 相同的字段名；原生端由 `ChatTimes.date` 解析 ISO 字符串和秒或毫秒时间戳，按回合保存在 `turnTimes`。
- 显示：工具行和思考行后面写「· 18s」，优先用开始到结束的实际时长，不足 1 秒的不显示。合并起来的摘要行写这一组步骤从第一步开始到最后一步结束的总时长，例如「运行了 7 条命令 · 1m51s」。用户气泡下方右侧一直显示发送时间（当天显示「11:38」，其他日期显示「11月30日 11:38」），复制和编辑按钮只在悬停时出现。每轮回复末尾，操作按钮后面显示完成时间，悬停时显示完整日期。
- `ChatFormatting.duration` 输出 820ms、18s、1m7s、1h2m 这样的格式；`stamp` 按时区和格式缓存 DateFormatter。

### 右侧检查器（2026-12-01）

- 标签栏：`InspectorTabs` 改用新的 `PillSegments`，外层是浅灰胶囊，选中项是一块浮起的白色（深色模式下为灰色）胶囊，切换时用 `matchedGeometryEffect` 滑过去；开启「减少动态效果」时不播放动画。每个标签都带图标，有计数时显示小胶囊；终端标签在 shell 运行时显示绿点。面板太窄时只有选中项保留文字。关闭按钮改用统一的 `HeaderIconButton`。
- 改动面板：「本轮 / 全部 / 工作区」不再用系统分段控件，改用同一套胶囊切换。列表上方加了一张汇总卡片，内容是「N 个文件已修改」、范围说明（工作区显示对比基准 sha）、新增、删除、重命名各多少个、+/− 行数和比例条；文件超过一个时，可以「全部展开 / 全部收起」。文件卡片圆角改为 12 pt，悬停时有底色；新增、删除、重命名分别带绿、红、蓝色标签，删除的文件名加删除线。
- Diff 视图：长行不再折行，改为横向滚动，每一行都保留行号；新增和删除的背景色补成等宽色带，patch 末尾的空行不再显示成一行。之前出现折行有两个原因：文本视图的 `maxSize` 宽度被限制在初始宽度；AppKit 默认只有 12 个制表位，大约到 336 pt 就用完，之后遇到 Tab 会强制换行。日志和 Go 代码中常见 Tab，所以很容易触发。现在 diff 和聊天里的代码块都把 Tab 设为每 4 列一个，且没有数量上限。
- 工件：卡片图标按文件类型区分颜色（网页蓝、图片紫、PDF 红、配置橙、表格绿），并带扩展名角标；在检查器里，第二行显示所在目录。
- 空状态：统一使用 `PanelEmptyState`，由圆形浅底图标、标题和一句说明组成；读取失败时图标为橙色三角。

验证：在 Codex 对话中打开「工作区」，浅色、深色各截图一次，确认汇总卡、文件卡片、横向滚动的 diff 和空状态都正常；130 项 TypeScript 测试通过，lint 通过。

### 设置窗口（2026-12-01）

- 外壳：左栏使用主侧栏同款底色（`workspaceSidebar`）。每个分区前有一个彩色圆角图标：设备蓝、外观靛、额度橙、AI 模型紫、AI 接入青、关于灰；选中项改为淡灰底，不再整块铺浅紫。左栏底部显示应用名和版本。右侧顶部是放大的分区图标、标题和一句说明，原来的「完成」按钮换成关闭按钮（Esc 同样可以关闭）。各分区正文不再重复显示大标题。
- 卡片：新增 `settingsCard()`，为所有设置卡片提供统一样式：不透明面板、0.75 pt 细边框、轻微阴影，圆角 14 pt。新增 `ToneBadge` 状态胶囊（带圆点，分为正常、警告、空闲、信息四种色调），用于 Codex、Kimi 账号（显示「N 台在线 / 待验证 / 未登录」）、DSH、手机访问、本机 Agent 和 AI 模型配置。
- 设备页按「远程 Agent / 本机 Agent / 手机访问」分组，每组有小标题和一句说明。设备行的图标是方块，带在线状态点。设备描述和归属设备平时只显示为一行灰字，点「编辑」才展开输入框。
- 外观页：主题卡片改为迷你窗口预览，画出侧栏、气泡和输入框；「跟随系统」那张一半浅色、一半深色，斜线分开。双栏模式改用带说明的开关行；统计页的两套主题用两张说明卡片展示。
- 额度页的进度条改用圆角渐变条（`MeterBar`），剩余不足 15% 时数字和进度条变为橙色。AI 接入页包含开关行、连接信息框和安全说明。关于页使用带渐变图标的头部卡片，并把数据存放位置逐条列出。

### 问答与审批卡片、Kimi 回复协议（2026-12-01）

- 协议修复：Kimi Code Server 的 `POST /sessions/{id}/interactions/{id}` 要求请求体带 `kind`，取值为 `approval` 或 `question`，之前客户端只发了 `decision` 或 `answers`。现在由 `kimiAnswer()` 统一补齐，并且支持接口里的其他字段：`scope: "session"`（本会话内批准）、`feedback`（拒绝原因）、`skipped`（跳过某题）、`dismissed`（放弃全部问题）、`multi_with_other`（多选加其他）。Codex 对应为 `accept`、`acceptForSession`、`decline`、`cancel`，「多选 + 其他」会合并成一个 answers 数组。两边都补了单元测试。
- 问答卡片（`QuestionCard`）参照 Kimi Code 的 QuestionCard：0.5 pt 细边框，圆角 20 pt，轻阴影；一次显示一题，标题栏是图标、题号方块和问题，右侧有最小化和放弃按钮。选项占满整行，单选时选中项为浅灰底加对勾，多选时显示勾选框；选项右侧有数字键提示，「其他」是同一行里的输入框。底部依次是「上一题 / 放弃（Esc）/ 下一题或提交（↩）」，题目答完才能前进或提交。数字键、回车和 Esc 只在焦点不在任何文本框时生效，不会抢走输入框里的按键。
- 审批卡片（`ApprovalCard`）使用同一套外壳，标题按工具类型给出（运行命令？/ 应用修改？/ 抓取网页？/ 批准这次操作？）。按钮为「反馈 / 拒绝（Esc）/ 本会话内批准 / 批准」，其中「本会话内批准」只对 Kimi 和 Codex 显示；点「反馈」可以写下原因再「提交并拒绝」。去掉了原来的橙色描边和左侧色条。
- 加载骨架屏改为和真实对话一样的结构：右侧气泡、Agent 标记、正文行和卡片，上面有一道流光扫过；开启「减少动态效果」时静止。「查看更早的消息」改为胶囊按钮，加载时显示转圈。

验证：卡片代码原样抽出，用 ImageRenderer 渲染浅色和深色各一张核对效果，因为真实审批需要 Agent 发起，不能在用户的对话里触发；在隔离的 worktree 里 128 项测试、tsc、lint 和 Swift 类型检查都通过。

### 流式节奏、按块渲染、输入栏隔离与正文排版（2026-12-01）

- 推送节奏：新增 `leadingThrottle`（`src/core/throttle.ts`）。一段连续更新的第一片立即发出，之后每 40 ms 最多合并发一次。中转给手机的 `RelayWorkspace` 原来固定等 80 ms，Mac 端本地的 `publishChat` 原来固定等 100 ms，现在首字都不再等待，更新频率从约每秒 10 次提高到约 25 次。
- Markdown 按块渲染：`ProseBlock.blocks` 和 `MarkdownContent` 的解析结果按文本缓存。流式输出时以最后一个空行为界，前半段直接用缓存，只重新解析后面的尾部。每个块都是 Equatable 视图，已经写完的段落、表格和代码块不会重新渲染。新增 `tests/markdown-blocks.swift`，让一篇文档逐字符增长，检查每一步都和整篇解析的结果一致。
- 输入栏隔离：草稿移到独立的 `DraftStore`，只有输入框观察它。打字时不再触发 `ConversationState` 发布变化，消息列表不会重新计算。
- 选中文字后，选区旁可点「侧边聊天」「引用」或「复制」。引用显示在当前草稿上方，可展开或移除；发送时转换为 Markdown 引文。侧边聊天沿用原对话的 Agent、设备和工作区，第一次发送时创建独立会话。回复可以引用回主对话。宽窗口并排阅读，窄窗口从右侧打开，关闭后可继续阅读主对话。
- 正文排版：仍用系统字体（SF Pro / PingFang SC），和 Kimi Code 默认一致。正文从 14 pt 调到 15 pt，行距 8.5（约 1.65 倍行高），段落间距 16，字间距 +0.1；标题为 21 / 18.5 / 16.5 pt；行内代码 13.5 pt，代码块 13 pt、行高 21，表格 13.5 pt。
- 品牌图标暗夜模式：运行时从边缘向内做洪水填充，去掉 Codex 和 Kimi 图标外圈的白色底板，再放到深色圆角底上；结果按品牌缓存。浅色模式不变。
- 动画：提示条的出现和消失改为只在提示条自身做动画，不再用 `withAnimation` 包住 AppModel 的改动，避免整个界面跟着重新布局。对话列表屏蔽了外部传进来的动画。骨架屏的流光改用 Core Animation（`ShimmerSweep`）。输入框旁的上下文圆环不再旋转，只显示占用比例。侧栏里运行中的圆环按媒体时钟对齐起始相位，所有圆环角度一致。
- 去重：本机同时被配对成远程主机时，同一个 Codex thread 会从中转和本机 app-server 各来一份。thread id 是全局 UUID，所以本机在线时只保留本机那一行（`AgentHub.snapshot`），并补了测试。
- 额度弹层：改成每个账号一张卡片，包含 Agent 标识、套餐、最紧的那个额度窗口、渐变进度条和重置时间。

验证：132 项 TypeScript 测试、tsc、lint、Swift 类型检查，以及 8 项 Swift 单元测试全部通过；深色模式下实机截图检查了侧栏图标和正文排版；空闲时 CPU 为 1.2–2%。

### 本机终端面板（2026-12-01）

- 全局终端弹窗的头部改成和设置窗口一样的样式：左边是深色终端图标块，旁边是标题和一行说明（包括 ⌘T 新建标签的提示），右上角放关闭按钮，Esc 也能关闭。在终端里按 Esc 时，按键交给 Shell 处理。
- 标签栏改为胶囊分组。选中的标签浮起，背景是白色或深灰；正在运行的标签前面有绿点；关闭按钮只在选中或悬停时出现。新建标签改用统一的标题栏按钮。
- Shell 退出时，顶部提示条显示退出码。退出码不为 0 时用橙色提示，「重新启动」按钮带图标。
- 对话里的终端：头部显示运行状态点和项目路径，路径用 ~ 缩写。没有打开终端时，显示统一的空状态，包括项目路径胶囊和「在项目目录打开」按钮。

验证：浅色模式下实机打开全局终端并截图检查；132 项 TypeScript 测试、Swift 类型检查和本机 Shell 启动测试都通过。

### 协议引擎移出主线程（2026-12-01）

问题：内嵌的 JavaScriptCore 协议引擎原来跑在主线程上。计时器、每一帧 WebSocket 消息、原生请求的回包，以及事件的 JSON 解析，全都要在主线程上拿 JS 的 VM 锁。JS 做垃圾回收时会一直占着这把锁，内存被换出到磁盘时一次回收要好几秒。实测采样显示，主线程 2216 个样本全部停在 `JSContext.objectForKeyedSubscript` 等锁，这几秒里点击没有任何反应，读一次界面树要 5.7 秒。

改动：
- 新增 `ProtocolEngine`（`native/macos/ProtocolEngine.swift`）。它有一个专用线程和 RunLoop，`JSContext`、JS 计时器、`URLSession`（`delegateQueue` 为空）、WebSocket 收发、HTTP 回包、钥匙串和磁盘读写都在这个线程或独立的串行队列上完成。主线程从此不碰 JS 锁。
- JS 发出的事件先在后台串行队列上解析成字典，再按原有顺序投递到主线程。会话列表快照在后台直接解码成 `HubState`，和上一次完全相同时直接丢弃，不再惊动界面（`ProtocolHost.snapshot`）。
- `ProtocolHost` 只保留主线程上的部分：`call()` 和响应的 continuation，以及必须在主线程上运行的服务，包括本机进程、AI 接入和调度 MCP 服务、浏览器授权、偏好保存。其余原生请求都由引擎线程处理。
- JS 计时器间隔在 1 秒及以上时允许 10% 的误差，系统可以合并唤醒；短间隔计时器保持精确。
- 对话缓存读出来的 JSON 直接交给 JS，不再先在 Swift 里解析一遍、再序列化一遍。
- WebSocket 泄漏：接收失败、ping 失败或对端关闭时，原来只把连接从表里删掉，没有 `cancel`，底层 TCP 一直停在 CLOSE_WAIT。实测运行 3 小时后，同一个代理上积压了 113 条连接，其中 63 条是 CLOSE_WAIT，已经逼近 24 条的并发上限，后续重连会失败并报「连接过多」。现在这三种情况都会立即 `cancel`。向已关闭的连接发送数据时直接返回失败，不再排队。
- 时间解析：`ChatTimes.date` 先走手写的 ISO 8601 解析，单次 0.08 µs，原来的 `ISO8601DateFormatter` 要 69 µs。每次对话推送都要解析每条消息的两三个时间戳，原来这部分在主线程上能占几十毫秒。不符合格式的输入仍然交给 ICU 解析。

实测（同一台机器，系统交换区已用 21.7 GB）：
- 改动前：运行 3 小时后 CLOSE_WAIT 连接有 63 条；JS 垃圾回收期间主线程完全停顿；读一次界面树要 5.6–5.7 秒。
- 改动后：空闲 CPU 为 0–1.4%，CLOSE_WAIT 为 0；读一次界面树要 0.07–0.1 秒；主线程采样里已经没有 JS 锁。

### 按属性刷新与对话窗口化（2026-12-02）

- Observation：`AppModel`、`ConversationState`、`DraftStore`、`TokenStatistics`、`DirectAIStore`、`LocalShellStore`、`LocalShellSession`、`TranscriptSelection` 都从 `ObservableObject` 改成了 `@Observable`。视图里的 `@EnvironmentObject` 相应改为 `@Environment(X.self)`，需要 `$model.x` 绑定的地方在作用域开头加 `@Bindable var model = model`。原来的写法下，76 个 `@Published` 里任意一个变化，都会让 53 处订阅的视图全部重新计算；现在视图只在自己读到的属性变化时才刷新。原来不是 `@Published` 的存储属性，包括 `filterCache`、`listGroupCache` 这些缓存，都标成了 `@ObservationIgnored`，避免在计算 body 时写入它们而引发反复刷新。`TokenRangeSession` 由 SpriteKit 回调驱动，暂时保留 `ObservableObject`。
- 对话窗口化：对话只渲染最新的 40 段（`ChatDetail.blockPage`），顶部的「显示更早的 N 段」按钮每次再展开 40 段，全部展开之后才会去主机拉取更早的历史。原来切到一个长对话时，所有段落都要先测量、排版，才能画出第一帧，实测要 2–3 秒。同一个对话里有新段落进来时，窗口跟着变大，正在阅读的位置不会被挤掉。用 ⇧⌘F 或问题导航跳转到窗口外的消息时，会先展开到那里，再滚动过去。
- 崩溃修复：窗口最初用 `model.chatBlocks[windowStart...]` 加下标访问。从长对话切到短对话的那一帧，正在拆除的旧行会用旧下标去取新数组，导致越界崩溃。现在每次渲染都先复制一份窗口数组，行里只比较复制出来的首尾 id。
- 消息解析：正文里没有 `<attachment` 时，跳过附件的两遍正则；用户消息里没有闭合标签时，也跳过清理 system-reminder 的正则。

实测：切换对话时，点击回执从 0.2–3.3 秒降到 0.09–0.41 秒。

### 接入 Qoder（2026-12-02）

Qoder 以"本机 Agent"接入，走官方 Agent SDK 协议（本机 `qodercli` 的 JSON 行消息加控制请求），和 Claude Code 同一族协议，所以直接复用 `ClaudeClient`，只把名称、设备别名和启动参数做成可配置。手机端和网页端的远程控制（`qoder.com/m/sessions`）是私有协议，没有接入。详见 `docs/qoder-capabilities.md`。

- `LocalRuntime` 新增 `qoder`，可执行文件 `qodercli`，前缀参数取自官方 SDK 的实际组合；标准输出里非 JSON 的行（例如登录链接）也转发给协议层。
- 新增 `QoderSessions.swift`：从 `~/.qoder/projects/` 读取会话列表和历史，删除是移到废纸篓。原生请求新增 `qoderSessions`、`qoderHistory`、`qoderManage`。
- 设置里 Qoder 一行有"登录 Qoder…"按钮：运行 `qodercli login`，抓出它打印的授权链接显示在 App 里，授权完成后自动同步。
- 品牌图标取自 qoder.com 官方站点。各处名称映射、运行中的 Agent 识别都加了 `qoder`。

## 本机 Agent 启动、文本调度与更换 Agent（2026-12-03）

### 启动方式与完全访问

`LocalRuntime.swift` 按「协议参数 + 完全访问参数 + 用户附加参数 + 会话参数」拼接启动命令，再合并用户环境变量。设置 → 设备中每个本机 Agent 可改可执行文件、默认完全访问（默认开）、附加参数和环境变量，并显示实际启动命令；保存后重启该 Agent 的连接。

| Agent | 完全访问参数 | 运行中切换 |
| --- | --- | --- |
| Codex | `-c approval_policy="never" -c sandbox_mode="danger-full-access"` | 权限「完全访问」= `approvalPolicy: never` + `sandboxPolicy: dangerFullAccess` |
| Claude Code | `--permission-mode bypassPermissions --allow-dangerously-skip-permissions` | 不带后者时 CLI 拒绝切到 `bypassPermissions` |
| Qoder | `--permission-mode bypass_permissions` | 控制请求只认 `bypassPermissions`，下划线写法报错 |

App 自己驱动的参数（`--print`、`--input-format`、`--output-format`、`--permission-prompt-tool`、`--session-id`、`--resume`、`--mcp-config`、`--append-system-prompt`、Codex 的 `app-server` / `--listen` 等）不能写进附加参数，保存时报错；`PATH`、`HOME` 不能覆盖。Claude / Qoder 只在用户改了权限或 Plan 时发送 `set_permission_mode`，不会把启动时的完全访问重置为默认。

### 文本调度（所有 Agent）

不依赖 MCP，远程 Kimi、远程 Codex、Qoder 在线同样可用。本次运行中客户端发出的第一条消息附带隐藏的调度说明（`<agent_connect_dispatch_context>`，界面不显示）。Agent 在回复末尾写 `agent-connect` 代码块请求 `list_devices`、`list_projects`、`list_conversations`、`read_conversation` 或 `create_task`；回复结束后客户端执行：查询直接执行，`create_task` 在对话中显示确认卡片，用户确认后才创建。结果在下一条消息里以同一隐藏标签回传。

- 只处理本次运行中已附带说明的对话；历史记录里的代码块不会执行。每条回复只处理一次，已处理记录保存在偏好中。
- 连续自动回传最多 6 次，用户再次发言后重新计数。不能把任务派回当前对话。
- 设置 →「AI 接入」中的「对话内调度（所有 Agent）」可关闭。已接入调度 MCP 的主会话继续走 MCP，不重复注入。
- 实现：`src/core/text-dispatch.ts`（协议、解析、回传格式）、`src/core/text-dispatch-runner.ts`（执行与确认）。

### 更换 Agent 与问其他 Agent

- 入口：输入框左侧的当前 Agent 标签、对话列表右键「换一个 Agent 继续…」，以及选中文字后的「问其他 Agent」。三处都打开同一个面板（`native/macos/AgentHandoff.swift`）：选择目标 Agent（本机在前），选择「摘要」或「完整对话」并显示预计字数（`handoffPreview`），可写一句接下来的指令。失败时面板保持打开并显示原因。
- 更换：在目标 Agent 上用同一项目目录新建对话，第一条消息带上交接内容（`src/core/handoff.ts`），原对话保留；新对话标题为「接手：原标题」，开头显示「接手自 …」横幅。对话回复中或有待确认事项时不能更换。原对话连不上（例如 Codex 对话被另一个窗口占用或已归档）时，用已加载或缓存的记录交接。
- 问其他 Agent：在侧边聊天打开目标 Agent 的对话，选中文字作为引用，填了问题会直接发出。侧边头部显示 Agent 和所在设备。
- 远程 Agent 与本机不共享文件；交接内容只说明「以磁盘为准」，不会同步文件。
- 对话记录中的 Agent Connect 内容由服务层标注（`src/core/dispatch-view.ts`），界面按类型显示：Agent 写的 `agent-connect` 块显示为「请求 Agent Connect」卡片，回传结果是执行过程里的一行「Agent Connect 返回了 N 项结果」，派任务确认是专门的卡片（目标 Agent、设备、目录、任务内容）。设备 ID 显示为「Agent · 设备」。列表标题和预览去掉隐藏块（`visiblePrompt`）。

验证：`tests/text-dispatch.test.ts`、`tests/local-launch.test.ts`（编译 `LocalRuntime.swift` 检查参数拼接）。在 App 中实测：本机 Codex 主对话完全访问写文件、查询自动回传、派任务确认后由另一个 Codex 执行并取回结果；更换到本机 Qoder（摘要、完整对话）后自动打开新对话并正确复述进度；「问其他 Agent」打开 Qoder 侧边对话并回答主对话内容；设置页拒绝保留参数并提示原因，合法参数与环境变量写入后用于下次启动。

### 浮层面板、紧凑列表与连接修复（2026-12-04）

- 对话列表：macOS 26 及以上是一块浮起的液态玻璃面板（`glassEffect(.regular)`，圆角 18 pt，四周 8 pt），面板外是和对话区相同的底色（`workspaceCanvas`）。分栏之间不画分隔线（`HairlessSplitView`），分隔线仍可拖动。更早的系统保持实色侧栏。
- 列表行：两行紧凑排版，约 40 pt 高。第一行是标题和固定 12 pt 宽的状态位（运行圆环、待处理、未读点）；第二行是 11 pt 的 Agent 图标、项目、置顶标记和时间。选中行是 7% 的浅灰圆角底。顶部一行是胶囊搜索框和圆形「新建对话」按钮；底部的用量、额度、设置是浮在列表上的玻璃胶囊。
- 对话顶栏是两枚浮在对话内容上的胶囊，左边是「项目 / 标题 ⋯」，右边是操作按钮；内容从下面滚过，上沿渐隐。「回到最新」是圆形浮钮。
- 侧边聊天和检查器是圆角 18 pt 的浮层面板（`floatingPanel()`），和主对话之间靠间隙分开。
- 间距统一用 `Floating` 尺寸表（4 pt 网格）：面板离窗口和面板之间 8 pt，面板圆角 16 pt；面板边缘到内容 12 pt，搜索框、范围行、列表行和底栏左右对齐同一条线；搜索框、新建按钮、底栏按钮高 32 pt，上下间距 8 pt；列表行至少 52 pt、圆角 10 pt。对话区标题和右侧检查器用同一张表。分栏宿主视图不裁剪（`clipsToBounds = false`），玻璃的边缘阴影不会被切成缝。列表滚到搜索框下方时用遮罩淡出，不加磨砂色带。
- 对话列表面板是透明液态玻璃（`glassEffect(.clear)`），面板内外都是对话区的底色，只靠玻璃边缘和浅阴影分层。搜索框、新建按钮和底部的用量栏浮在列表上，列表从它们下面滚过；顶部有渐隐，滚动的行不会和「全部对话」一行叠在一起。行高约 50 pt，标题 13.5 pt，分组之间留 18 pt。
- 子 Agent：消息里是一行「子 Agent · 描述 · 状态 ›」，点击在右侧打开子 Agent 面板（`SubagentPane`，和侧边聊天共用位置，开一个会关另一个）。面板顶部是任务名、模型和状态，下面一句概括，再往下是折叠的任务原文、一行一条的工具步骤和结果。运行中每 3 秒刷新。宿主把任务放在 JSON 里（`description`、`prompt`、`model`）时会拆开显示；Kimi 结果开头的 `agent_id:`、`status:`、`[summary]` 等记账行不显示。输入框上方「当前进度」旁有「子 Agent」按钮，显示运行数 / 总数；只有一个时直接打开面板，多个时先弹出列表。
- 输入框控件放不下时，Agent 和权限只剩图标（`ViewThatFits`），对话区最小 560 pt，检查器先让出宽度，不会再把右侧栏挤出窗口。只剩调度块或空白的回复不渲染，也不占间距。输入框上方有 28 pt 渐隐。
- 配色：窗口底色是接近中性的浅色斜向渐变（`WindowBackdrop`，`backdropTop/Middle/Bottom`，左上带一点紫、右下带一点蓝），左上和右下各有一团 7% 与 5% 不透明度的模糊光斑。深色模式不用渐变和光斑，底色和对话区都是纯色的 `workspaceCanvas`（#141415）。玻璃列表和玻璃胶囊的边缘叠一圈上亮下淡的浅色描边（`GlassRim`，描在边线正中，2 pt / 1.5 pt），盖住系统玻璃在浅色底上显得发灰的外缘暗边。玻璃的染色也按明暗区分（`GlassRim.tint`）：浅色是 18% 白，深色是 55% 的近黑，避免深色模式下列表变成一块浅灰板。选中的对话行用 `DS.rowSelected`，浅色 12%、深色 24% 的主题紫。列表滚到底栏下方时淡出，不会在底栏下面露出半行。对话区是一张白纸（`ChatPaper`），左右边缘 64 pt 内渐变到 35% 不透明，与底色连成一片，玻璃列表和对话区之间没有硬边。顶栏下和输入框上方的文字用遮罩淡出，不画白色色带。列表不带额外投影；液态玻璃自带一圈柔和的边缘阴影，所以玻璃右侧留 16 pt，让它在分栏内淡完，分栏边界不会把它切成一条缝。对话区不再单独做成卡片，列表和对话区之间的间隙与对话区同色，不会形成一条缝；列表是带白色微染的液态玻璃（`glassEffect(.regular.tint(...))`）；顶栏胶囊用可交互玻璃；侧边聊天、子 Agent 和检查器是半透明白底叠 `ultraThinMaterial` 的浮层。各面板只靠间隙和 5% 的柔和阴影分层，不画描边和分隔线；面板标题下也没有分隔线。选中的对话行和用户消息气泡带一点主题紫。分栏背景在 macOS 26 上透明，底色由 SwiftUI 绘制。
- 回复正文（标题、段落、引用、列表）合成一个只读 `NSTextView`（`SelectableProse`），可以跨段落、跨列表项连续拖选，双击选词、三击选段、Shift 点击扩展，选区是一整片 28% 不透明度的蓝色。列表用悬挂缩进，换行后对齐第一行文字。表格和分隔线仍是 SwiftUI 块。属性字符串按内容和明暗模式缓存。
- 对话区宽度变化（打开或关闭侧边聊天、子 Agent、检查器）时：停在最新消息的读者会被带回底部；选中文字的浮条先隐藏，宽度稳定 0.25 秒后按选区的新位置重新出现，选区没了就不再出现。
- 选中文字：正文选中色是网页同款蓝色（`DS.textSelection`），不跟紫色主题色。选中后的菜单按 Kimi Code 网页的 `.sab` 菜单做：白底、圆角 10 pt、三层菜单阴影，按钮依次是引用、追问、问其他 Agent 和复制，菜单宽度按按钮实际测量。
- 回复下方的复制、追问、引用和时间，以及用户消息下的编辑、复制和时间，悬停或获得键盘焦点时才显示；调度请求和结果各是一行灰色摘要。
- Codex：对话正被另一个 Codex 窗口写入时，`thread/resume` 返回 `already has an active writer`。现在照常用 `thread/turns/list` 显示历史，状态仍为「已连接」，能力里带 `readOnly`，输入框换成「只能查看」的提示；这个错误不再触发整台主机的退避，其他对话不受影响。
- Claude Code 和 Qoder 本机：CLI 在设置里关闭，或项目目录已不存在时，对话从本地记录打开为只读，并说明原因。
- WebSocket：原生层的套接字改用单独的 `URLSession`，不再继承 HTTP 的 `timeoutIntervalForResource = 90`。原来每个 Kimi 和 Codex 套接字都会在打开 90 秒后被系统结束，Kimi 对话每隔约 90 秒显示一次「连接中断，自动重连」。
- 只保留一种布局：玻璃对话栏加对话区，⌘\ 收起为图标栏。旧的三栏布局（`SidebarView`、`dualColumnMode`、⌥⌘S 和设置页的「双栏模式」开关）已删除；旧偏好 `layout.dualColumn` 不再读取。
