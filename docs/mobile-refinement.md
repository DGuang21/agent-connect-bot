# Expo 手机端与现有 relay

本轮仅维护 Expo 路由、手机 UI、手机连接状态与对应测试。未修改 macOS client、relay 服务、桌面 Agent adapter 或 workspace RPC。

## 当前已实现

- 扫码或粘贴一次性配对链接，SecureStore 保存配对；默认服务为 `https://agent-connect-api.lixapi.cn`。
- 全部 / 进行中列表，系统搜索，Agent / 设备筛选，合并 / 设备 / 项目分组。长按置顶，偏好按配对主机保存在手机。
- 同一 Mac 的 `localhost` Agent 合并为设备 / 项目分组；远程设备仍按协议设备 ID 隔离。
- 原生导航、列表、输入框与审批卡片；系统深浅色主题。
- 回复 Markdown、横向表格、代码块与全屏代码查看；连续工具记录折叠、输入 / 输出切换。
- 提问历史搜索、定位、引用和再次编辑；搜索范围只包括已加载内容。
- 输入 `/` 打开手机快捷操作：history、latest、new、devices。不是 Agent 自身的 Skill / MCP 命令。
- 选择在线 Agent 与现有工作区创建对话；可带草稿，创建后由用户确认发送。
- 任务计划与上下文比例在上游提供数据时显示；审批与交互问题使用现有 answer RPC。

## 连接与缓存

在 App 前台复用一个 relay WebSocket，页面导航不会重新建连。当前订阅会随对话切换，手机不会同时向所有 Agent 新建会话订阅。iOS 挂起 App 后由系统限制后台运行，回到前台自动恢复连接。

最近打开内容采用有界**内存缓存**：最多 12 个会话、合计约 300 万 JSON 字符、最长 3 天。切换时先显示缓存，再接受远端权威快照；空的连接中帧不会抹掉缓存内容。不是 SQLite 或跨进程历史持久化，不会扫描 Agent 历史文件。

缓存和离线内容不保留可操作的审批。发送需要当前会话在线且完成同步。配对撤销时清除内容；重新配对时清除旧草稿和未确认发送状态。重复选择已连接会话不会重复请求；快照版本保护避免旧请求覆盖新推送。

## 现有后端边界

已对接：snapshot、refresh、more、retryDevice、select、create、send、stop、answer、older。

现有 workspace RPC 没有开放 models、附件上传、Skill / MCP 选择、权限策略切换、归档 / 删除 / fork、工作区创建、用量统计与文件读取。因此手机不展示这些无效操作，也不修改桌面协议去补齐。代码块预览可用；远程文件或 HTML 工件预览需要后端进一步开放文件能力。

## 验证

`npm run lint`、`npm run typecheck`、`npm test`（100 项通过），以及 iOS JavaScript 导出均已通过。iOS 原生 Debug 构建成功，已安装至 Agent Connect Relay 模拟器；确认安装重启后恢复原配对与分组偏好，浅色、深色正文和原生导航栏随系统同步切换。

使用已部署公网 relay 和隔离的演示 host 验证配对、设备列表、历史、实时消息、创建会话、审批、选择隔离、撤销和重连。iOS 模拟器验证列表分组、手机消息往返、审批、提问再次编辑、斜杠菜单、新建对话、设备状态检查与软件键盘布局。演示 Agent 回包不是对用户真实 Agent 的端到端验证。

真实 Agent 沿用 Mac「设置 → 设备 → 手机访问」生成的二维码配对。模拟器演示配对不会把用户的真实 Agent 自动绑定到手机。

主题的原生配置通过 `app.json` 和 Expo Prebuild 生成。旧开发包若固定浅色，需要重新构建安装，单独热更新 JavaScript 无法更新 Info.plist；参见 [Expo 主题配置](https://docs.expo.dev/develop/user-interface/color-themes/)。
