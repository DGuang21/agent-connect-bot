# Agent Connect for DeepSeek Harness

适用于 Apple Silicon Mac 上的 DeepSeek Harness 桌面版 0.2.2-rc.5。安装到日常使用的桌面配置，在项目根目录运行

```sh
"/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh" plugin --profile desktop add "$PWD/release/dsh-agent-connect-0.4.32.tgz"
```

重新打开 DeepSeek Harness。展开左侧的设备和项目，选择会话即可用 DSH 的聊天页继续。配对、历史缓存、分页、连接复用和实时回复沿用 Agent Connect 的协议实现。

- 侧栏的会话区由插件替换（`agent-sidebar.jsx`），外观和行高沿用 DSH 原生列表。默认按 Agent 分区：DSH、本机其他 Agent、各远程设备的 Agent 依次排列，位置固定；分区内按最后更新时间排序，折叠后显示数量和汇总状态，分区上的「+」用该 Agent 和它最近的项目新建对话。顶部「全部对话」可只看某个 Agent，筛选菜单可按进行中、等待处理、有新回复过滤，或改为按时间、按项目分组。设置「对话分组」页的开关、筛选菜单、会话或工作区右键菜单里都能在两种列表间切换，切换后窗口重新载入；原生列表下自定义分组、项目合并和 Agent 图标照旧生效，设备显示在悬停卡片里。正在运行或刚有新消息的会话按实际活动时间排序，不等 Agent 在轮次结束时更新索引。
- 新会话打开 DSH 默认新对话页。右侧的 Agent 选择器列出当前 DSH 和在线 Agent，选中 Agent 时自动带上它最近的项目；旁边的项目选择器只列这个 Agent 的项目，可搜索或粘贴路径。从侧栏的项目分组新建，会自动选中最近在该项目工作的 Agent。选定远程 Agent 后，DSH 自己的工作区、预设、分支、模型和访问模式暂时隐藏；首条消息通过原有 create_task 调度，写入任务记录并打开目标对话。
- 插件只在你打开会话时才连接对应 Agent，不预先恢复对话，避免 Codex 把未打开的会话刷新为刚更新。
- 工作区和 GitHub PR 使用 DSH 内置插件「变更请求与工作树」。在 DSH 的插件管理中启用后，从会话标题栏的分支图标打开。Kimi 支持「未提交」视图，Codex 显示相对远程基准的差异。GitHub 登录与评审由 DSH 的 GitHub provider 和本机 gh 处理。本轮文件改动仍可从聊天里的 DSH 变更卡打开。
- 设置中的「Agent 连接」「账号额度」「Token 用量」沿用现有连接、额度查询和统计数据库。分组存入 DSH 的存储后端。连接页只列在线设备，离线和待配对设备收在折叠项里。Qoder 只接入网页版，本机 Qoder CLI 不出现在插件里。
- 远端会话按 DSH Session 格式 v4 投影为只增不改的事件日志：已发出的序号不再变化，Agent 侧回滚或重排时插件重建日志并让 DSH 重新读取快照。轮次耗时取 Agent 报告的开始和结束时间。Kimi 的模型重试显示为 DSH 的重试卡片，因模型报错而结束的轮次显示错误原因。Agent 没给标题的会话用首条消息作标题。
- 附件按钮支持 Agent 接受的 UTF-8 文本和 PNG、JPEG、GIF、WebP 图片。每个附件最多 8 MB，每条消息合计最多 12 MB。文件先暂存在 DSH，下次发送时交给当前会话。
- 远端一轮还在运行时发送的消息进入 DSH 的排队区，可编辑、删除或改为立即追加；这一轮结束后插件按顺序逐条发出。
- 远端 Agent 发来的审批显示在 DSH 的审批卡上。可批准一次或拒绝并反馈。只有 Agent 提供对应权限时，卡片才显示会话授权或记住规则。
- 输入框中的模型选择器使用当前 Agent 的模型和推理强度。选项随下一条消息发给这个 Agent。普通 DSH 会话仍使用宿主自己的模型目录。
- 在 DSH 自己的新会话输入 `/connect devices` 查看设备编号和状态，`/connect desktop` 或 `/connect login codex` 登录，`/connect verify` 验证控制端，`/connect pair <配对码>` 配对。其余命令见 `/connect help`。

从源码构建需要 Xcode、Ruby xcodeproj 和能访问现有钥匙串的开发签名。运行 `npm ci` 与 `npm run package:dsh`。卸载可使用同一桌面 CLI 的 `plugin --profile desktop remove dsh-agent-connect`。
