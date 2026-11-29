# Token 统计

入口：主侧栏「额度」下方「统计」。Mac 原生 SwiftUI 的 PULSE 仪表盘使用暖白、珊瑚橙、紫色与青绿；消耗构成环、动态轨道、数字过渡及弹匣刻度。暂停开关、系统减少动态效果、应用后台暂停均保留。装饰轨道不代表实时流量；每匣 1M / 每格 25K 只是消耗单位。

本次原生协议核验、Codex 远程空明细原因及各客户端边界见 [原生用量协议调研](native-usage-protocols.md)。

## 不扫描历史

### 按需加载与模型补全（最新）

侧栏「额度」「统计」仅显示入口，不显示实时百分比或 Token 计数。点击后才显示 loading，逐台补全数据。额度取消设备发现时的自动查询与定时刷新；统计远程探测取消启动时请求与每分钟轮询。本机摘要仅在统计页打开期间更新。

Codex 本机及远程查询同时读取 `threads.model`，兼容没有该列的旧版索引。Kimi 打开统计时，自动取本应用统计归档里缺模型的会话 ID，通过远程 `POST /api/v1/sessions/{session_id}/profile` 和严格的空 JSON `{}` 读取 Agent 模型，不需要逐个打开对话。当前主机的处理代码已核验：没有 title / metadata / agent_config 时不更新会话配置；本机实测前后会话摘要相同、响应无 turns。主机可能恢复自身 Agent 状态，客户端不请求消息、文件、历史分页，也不建立对话订阅。只在 OpenAPI 声明支持空请求体时使用；不兼容、离线、已删除的会话保留待归属状态。

模型补全按设备、会话去重，每台设备最多两个请求并发，成功结果缓存五分钟并持久关联到本应用统计记录；缺模型结果缓存三十秒。退出账号清除内存缓存和在途结果。已补全记录下次无需重复查询。正常聊天的独立 `agent` 事件仍可更新关联。元数据只能证明会话当前配置的模型，标记为「会话模型」；不能据此推断过去每轮实际模型或计算历史账单。

当前会话模型同时用于归类与 API 等价费用估算，标注「按当前会话模型估算」；用量记录自带的模型仍优先。缺失模型的旧记录合并为「历史用量待归属」，保留总数，移出模型排行。以下历史验收中“会话模型不计价”“未读取 model”“启动与定时探测”等旧行为以本节为准。

已移除本机日志解析器、递归枚举和「补全明细」入口，也已停用 Kimi 远程历史分页回填。之前已保存的计数仍保留。普通刷新只查询客户端已有用量摘要；对话连接收到的真实 usage 事件继续累计。

- Codex：只读 `state_<n>.sqlite` 的 `threads.id/tokens_used/model`。不读取 rollout。数据库 model 用于会话归类和当前会话模型估算，不声称还原历史执行模型。
- Claude：直接读 `stats-cache.json.modelUsage`，包括 cache creation；展示缓存截止日期。旧缓存不能冒充实时统计。
- Hermes：直接读 `session_model_usage`，输入/缓存读/缓存写为互斥桶。
- DSH：只读取原生 session_projcache 里已有的 tokenUsage 累计投影；校验版本、跳过继承计数的 fork、不重建缓存。
- OpenCode：已停用并删除逐消息 SQL 汇总。尚未确认独立累计摘要，不读取消息表补全。
- Kimi、OpenClaw：只有桌面应用或独立 CLI 进程正在运行时列入清单。暂无已接入的全局摘要时明确显示状态；已有计数仍显示。不用额度百分比、余额替代 Token 总量。
- 远程 Codex：尝试通过已配对 App Server 的 `command/exec` 在只读、无网络 sandbox 中执行固定 SQLite SELECT；不创建模型任务、不列举对话历史、不降级到更高权限。只返回 ID、计数、模型及更新时间，限 20,000 条、3 MB、10 秒；失败显示具体状态。对话连接继续接收 `thread/tokenUsage/updated`，保留输入、输出、缓存读和缓存写。每设备独立读取。

本机每 5 秒读取 OS 进程状态，识别七种已支持客户端。只有正在运行的桌面应用或 CLI 才显示、读取摘要并计入当前总数/金额/图表/排行。Agent Connect 自行启动的 ACP/app-server 子进程及其后代排除。关闭客户端后，已有计数仍保存在归档中但退出当前统计；重新打开后恢复。已有目录/旧缓存不能作为运行证据。后台不会启动客户端来采集用量，也不会递归扫描文件。

远程在打开统计页和手动刷新时，独立通过已授权账号的设备发现 API 探测 Codex/Kimi；不依赖侧栏会话缓存，不枚举会话。在线配对 Codex 查询用量数据库；Kimi 探测额度接口并补全已有统计记录的模型元数据，额度接口不提供设备级 Token 汇总。离线/未配对/探测失败分别显示状态。重新发现的设备列表替换旧来源列表，临时错误保留已知设备并标记失败。远程查询单飞、最多两个设备并发。

外观在「设置 → 外观」选择跟随系统、浅色或暗夜，偏好跨重启保存，同时应用到 SwiftUI 与 AppKit 原生控件。浅色统计保留 PULSE；暗色为 OVERDRIVE：荧光绿弹匣、青色轨道、线框球体和透视网格。动画最高 20 fps，应用不活跃、系统减少动态效果或用户暂停时停止刷新。弹匣表示累计消耗，不表示剩余额度。

## 模型匹配与费用

模型匹配顺序：用户按客户端配置的覆盖映射、客户端配置映射、提供商前缀、大小写/分隔符变体、已核验官方别名。支持如 `anthropic/claude-sonnet-5-5` → `claude-sonnet-5.5`、`claude-5-fable` → `claude-fable-5`，以及 Kimi Code 的 k3/k3.1-pro 系列 ID。Fast/Highspeed 不会模糊匹配到便宜的默认档。原始名称不修改，可在「模型映射与价格」查看和修正；标准模型排行会合并别名。

读取已知配置路径的 model 映射，不存储配置中的凭据。Claude 的 opus/sonnet 等角色别名采用该客户端 env 映射，不覆盖已经明确返回的完整模型 ID。

没有任何模型参考的记录合并为「历史用量待归属」，计入总量，移出模型排行。会话模型以明确标记纳入估算，不声称还原历史每轮执行模型。Fast 后缀映射到独立的官方 Fast 档位，不归入 Standard。

费用为 USD API 等价估算，不是订阅扣费、代理账单或历史发票。金额与 Token 估算覆盖率一起展示。用量记录和当前会话元数据的模型均参与计价，汇总保留会话模型估算的金额与 Token 数；模型、Agent、渠道行和总计显示估算依据。缓存读从输入扣除后按缓存价计算，缓存写有独立字段时按写入价计算，无拆分时按普通输入估算。

优先通过 Codex `account/usage/read {threadId}` 获取会话计费摘要中的输入、输出和缓存拆分，兼容旧版本不支持、无 billing route 或字段为空。只查询已有用量索引中的 ID，不请求 turns、resume 或历史文件。本机仅在检测到独立 Codex 正在运行时请求。每设备最多两个请求并发，20 秒启动预算、单请求 15 秒超时；先补最大计数，成功缓存 5 分钟，空数据/暂时失败缓存 1 分钟，不支持缓存 5 分钟。摘要先显示，拆分返回后增量修正金额。

只有总数或部分拆分时，已知部分正常计价，剩余 Token 按该模型档位最低与最高单价的算术中点估算（含缓存命中、缓存写入、输入、输出），统一显示单个金额，并标注“含中点估算”。总计、模型、Agent 和渠道使用同一规则。新索引总数不会丢弃已有协议拆分，只对未覆盖的增量估算；相同总数但新增拆分的更新同样入库。只有模型、官方价格缺失或数值异常的记录不纳入金额。

2026-11-28 重新核验了 [OpenAI Standard / Fast 完整价格表](https://developers.openai.com/api/docs/pricing.md)、[Claude](https://platform.claude.com/docs/en/about-claude/pricing)、[Kimi 官方平台模型卡](https://platform.kimi.ai/)、[DeepSeek](https://api-docs.deepseek.com/quick_start/pricing/) 和 [Z.AI](https://docs.z.ai/guides/overview/pricing)。OpenAI Fast 按所支持模型的明确档位计价；Kimi K3.1 Pro 和 Highspeed 保持独立价格。

价格核验日：2026-11-28。默认官方 Standard 短上下文、最短缓存 TTL，Fast / Highspeed 用对应档价格；DeepSeek 用峰时价。长上下文、实际缓存 TTL、历史调价、Batch/Flex、税费、工具费用及渠道折扣不在此估算中。价格目录是本次核验的快照，应用内逐模型可打开官方来源。

- [OpenAI](https://developers.openai.com/api/docs/pricing)
- [GPT-5.6 Sol](https://developers.openai.com/api/docs/models/gpt-5.6-sol?site_locale=en)
- [Anthropic](https://platform.claude.com/docs/en/about-claude/pricing)
- [DeepSeek](https://api-docs.deepseek.com/quick_start/pricing/)
- [Kimi](https://platform.kimi.ai/docs/pricing/chat)
- [Kimi Code 模型 ID](https://www.kimi.com/code/docs/en/)
- [Z.ai](https://docs.z.ai/guides/overview/pricing)

## 去重、日期和持久化

同一 Codex session 的多个快照取最大一份，已有明细优先，仅补快照超出部分；无法确定日期/模型的差额保持未知。Claude 缓存覆盖日期内同模型的事件去重，别名归一化先于这一判断。客户端卡片显示各自观测到的累计量，主总计对同一会话的本机/远程视图去重，因此卡片不能简单相加。

缺少日期的累计快照仅计入「全部」；跨日累计快照不伪拆成每日曲线。数据存储在 `~/Library/Application Support/Agent Connect Native/token-usage-v1.sqlite`（WAL，0600），仅含用量、模型、日期、来源 ID，不保存聊天正文。每次保存只在一个事务内写入变化和删除的记录，不再整份重写。首次启动时导入旧的 `token-usage-v1.json`，原文件改名为 `token-usage-v1.json.migrated-backup` 保留；JSON 解码失败时保留原文件并暂停写入。无需重新读取历史。

## 验证

2026-11-28 单值费用验收：lint、typecheck、61 项 TS 测试、原生统计 selftest、Release 构建和签名校验通过。真实 `account/usage/read` 只读探测：m1 查询 19 个会话、mbp m3 查询 27 个会话，均未返回可用拆分；本机查询 12 个，未返回可用拆分且 1 次请求未成功。所有未拆分部分按中点回退。Kimi 989 条已有拆分记录仍估算为 US$2,801.77。安装版费用卡片已验证单金额、当前会话模型依据、中点标记；没有历史扫描或模型任务。下面的旧区间验收仅记录当时行为，以当前规则为准。

- `npm run typecheck`、`npm run lint`、`npm test`
- `AGENT_CONNECT_BUILD_TAG=stats npm run package:mac`
- 原生可执行文件 `--statistics-selftest`：别名归一化/客户端作用域、缓存与写入计价、会话模型估算、总量/部分拆分中点、同总数拆分修正、已有拆分保留、异常输入隔离、多维汇总一致性、Fast 档位、覆盖率、本机远程去重、日期与 Claude 截止、OpenCode SQL。
- `--statistics-probe`：只读正在运行的客户端摘要，报告客户端、来源、耗时，不输出消息或密钥。
- `--management-probe --usage`：配对设备逐台实测，只读远程数据库，报告成功数量或错误，不发模型消息。

2026-11-27 本次真实验收：本机直接读取 4 个来源，共 835 条摘要；7 个本机客户端/状态目录被识别，未读取日志。远程只读查询实测 m1 返回 391 条、mbp m3 返回 39 条；其余未配对设备明确标示，未尝试执行查询。详情见本机 `build/research/codex-usage-summary.json`。

最终安装版本验收：只读摘要探测 0.236 秒、4 个来源、无错误；实际页面摘要刷新约 140–332 ms。已在安装版验证浅色主页、费用及覆盖率、7 个本机客户端卡片、两台 Codex 远程计数，以及 `claude-opus-4-8` → `claude-opus-4.8` 的真实别名展示。54 项 TS 测试、typecheck、lint、原生 selftest 和 codesign 验证通过。当前已知数据的计价覆盖率约 29.6%，其余主要为源端未提供模型或输入输出拆分的累计量，未纳入费用。

最新范围验收增加：桌面 / CLI 进程识别、自身 ACP 后代排除、客户端关闭后不读取源文件、不计入金额和总计、远程发现范围独立于本机运行状态。以前“7 个本机已安装客户端”的验收是旧规则；当前以真实运行状态为准。

按需加载与模型补全验收：56 项 TS 测试、typecheck、lint、原生 selftest 均通过。两台远程 Codex 分别读取 391/391、39/39 条带会话模型的索引。本机摘要中的待归属 Token 为 0。安装版打开现有 Kimi 验收对话，独立 Agent 帧返回 `slax/claude-opus-5.5`，成功关联两条用量共 91,438 Token，归一为 `claude-opus-5.5` 并标记「会话模型」。其余旧 Kimi 记录仍保留在历史待归属中，没有批量打开或扫描对话。

2026-11-28 元数据自动补全与暗夜验收：lint、typecheck、59 项 TS 测试、原生统计 selftest、Release 构建及签名校验通过。真实远程 profile 查询成功 35/35，0 失败；安装版仅打开统计页即完成补全。持久归档中 989 条 Kimi 记录均有关联模型（此前 987 条缺模型），剩余缺模型记录为 0；全部以 session basis 归类，未追加历史费用。识别到 k3.1-pro、Claude Opus 5.5、GPT Astra Fast 和 DeepSeek Flash 的渠道别名。UI 验证了暗夜 OVERDRIVE、浅色 PULSE、跟随系统、全局新对话页和模型映射弹层；侧栏保持按需入口，无实时计数。

2026-11-28 会话模型计价验收：现已将补全后的当前会话模型纳入官方价格估算，覆盖上段验收时仍未计价的记录。`--statistics-pricing-probe` 只读取本应用已有归档，989 条 Kimi 记录、7,945,531,329 Token 全部可估算，合计约 US$2,801.77；五种模型均显示费用和「按当前会话模型估算」。安装版统计总覆盖率为 99.9%；缺少输入/输出拆分的部分按对应价格上下界显示区间，剩余未计价项明确显示缺少模型或官方价格。lint、typecheck、59 项 TS 测试、原生 selftest、Release 构建及签名校验通过，实际页面已验证总费用、模型排行、计价依据和区间标注。未扫描客户端历史。
