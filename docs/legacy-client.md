# Agent Connect

Expo 客户端 + Electron macOS 客户端，直接连接已有 Agent 的远程服务。macOS 已实测打通 **Kimi Code Remote** 和 **Codex 桌面远程协议**。不需要自建 Bridge、代理服务器或另外启动 Agent。iPhone 当前暂停推进。

## 当前功能

- Kimi 官方设备授权登录，读取账号下的远程设备。
- 分页会话列表、新建会话、历史消息、实时回复与工具进度。
- 发送消息、停止任务、单次审批、回答问题。
- 自动刷新登录、心跳与指数退避重连；重新订阅后以服务端快照恢复。
- 同一发送请求重试保留 `prompt_id`，减少网络超时后的重复提交。
- iPhone Keychain、macOS Electron safeStorage 加密保存凭据。凭据不写入源码、构建包或日志。

**Codex macOS 端到端读写已验证。** 2026-11-27 通过独立 Secure Enclave 设备注册、用户授权和主机配对，直连现有 `m1` 桌面实例；读取 50 条首屏会话、既有历史、发送测试消息并收到流式回复，重新建立 WebSocket 后恢复相同记录。设备令牌签名续期也已成功，无需重复浏览器授权。目录当前有 5 个环境、2 个在线；不代表所有主机都已配对或验证。

App Server 是公开源码协议；云端 relay 的第三方设备接入属于按当前桌面版本适配的兼容实现，不等同于官方承诺长期支持的第三方服务。

Codex 操作：选择 Codex → 登录（Mac 可使用本机 Codex 账号）→ 连接 → 验证这台设备 → 在官方页面完成账号验证 → 输入桌面 App「设置 / 连接 / 控制这台 Mac」生成的配对码。每台设备单独验证和配对。Mac 使用本机账号时只读取现有 access token，刷新由原 Codex 负责，避免两边轮换同一 refresh token。

## 使用

macOS 本机测试安装位置：`~/Applications/Agent Connect.app`。

iPhone 暂不交付或验证。此前 0.2 原生 Release 已编译并通过签名校验，但没有完成真机安装与 Codex 端到端测试，也未包含本轮 Mac 修复的重新构建。

开发预览：

```sh
npm install
npm start
```

完整功能需要安装原生 iPhone 构建；Expo Go 不含 Secure Enclave 设备密钥模块，不能完成 Codex 设备验证。开发时可使用 development build 连接 Metro；Release 安装包不需要 Metro。

```sh
npm run desktop       # 导出 Expo Web 界面并启动 macOS 开发客户端
npm run package:mac   # 先构建下方已签名的密钥服务； 输出 release/Agent Connect-darwin-arm64/Agent Connect.app
npm run lint
npm run typecheck
npm test
```

普通浏览器 Web 不是当前交付目标：Kimi 的跨域认证请求由 iOS 原生网络层或 Electron 客户端网络层执行，不关闭浏览器安全策略。

## 已做验证

2026-11-26，在实际 Kimi Code 2.7.3 Remote 实例上：

- 设备授权、refresh token、设备列表、50 条分页会话读取通过。
- 实际列表显示 446 个既有会话（随后创建了一个独立测试会话）。
- 实际 WebSocket 订阅收到历史、工具任务、Agent 状态。
- 独立测试会话发送无工具提示，收到 `AGENT_CONNECT_OK` 并正常结束。
- macOS 渲染真实历史和窄屏前后导航通过，无 renderer error。
- 类型检查和快照恢复、审批去重、并发 token 刷新测试通过。
- iPhone Release 编译和代码签名验证通过；真机安装状态另见交付说明。

网络回归脚本（默认只读）：

```sh
KIMI_AUTH_FILE=/path/outside/repo/private.json npm run smoke:live
# 显式添加 -- --send-test 才会创建测试会话并发送测试消息。
```

## 限制

- 当前按运行实例的 2.7.3 REST / AsyncAPI 适配。官网较新文档的 v2 会话接口和 messages 路由在该实例不存在；使用 v1 列表及 turns 快照。
- 连接授权不改变主机现有工具权限；未实现自动审批或强制抢占会话。
- iOS 在后台会暂停网络，返回前台自动重新同步；尚无 APNs 推送。
- 暂不支持文件上传、富 Markdown、终端交互、图片预览和全局服务端搜索。文本和工具输出可读。
- Mac 主机需保持在线，Kimi Remote 需保持运行。
- macOS 当前是 Apple Silicon 本地测试包，未做 Developer ID 公证。iOS 是开发签名测试包，未发布 App Store / TestFlight。

协议证据及 Codex 后续接入点见 [docs/protocol-findings.md](docs/protocol-findings.md)。

## 原生设备密钥构建

独立 helper 和 iPhone native module 均使用本应用自己的 Secure Enclave P-256 私钥；没有打包 ChatGPT 的原生模块或复制已有设备私钥。macOS helper 需使用自己的 Apple Development team 签名并获得 Keychain entitlement。

```sh
ruby scripts/keyservice-project.rb
xcodebuild -project build/keyservice/AgentKeyService.xcodeproj -scheme AgentKeyService \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/keyservice-derived -allowProvisioningUpdates -allowProvisioningDeviceRegistration
npm run package:mac
npx expo prebuild --platform ios --no-install
pod install --project-directory=ios
xcodebuild -workspace ios/AgentConnect.xcworkspace -scheme AgentConnect \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath build/ios -allowProvisioningUpdates
```

Codex 只读设备探针：`npx tsx scripts/codex-smoke.ts`。私有远程协议可能变化，维护以本机安装版本和回归实测为准。协议适配器包含分页历史、请求关联、分段消息、签名绑定、心跳、断线恢复；超时写入不自动重放。权限范围审批等暂不支持的请求需返回原 Codex 桌面端处理。

Codex Mac 协议回归使用本应用的加密凭据和独立设备密钥，不导出 token：

```sh
node_modules/.bin/electron scripts/codex-mac-smoke.cjs             # 读取目录、会话与历史
node_modules/.bin/electron scripts/codex-mac-smoke.cjs --refresh   # 设备令牌续期后验证读取
node_modules/.bin/electron scripts/codex-mac-smoke.cjs --send-test # 新建独立测试会话，验证流式回复与新连接恢复
```

默认目标别名为 `m1`，可用 `CODEX_TARGET` 指定。诊断仅记录元数据、计数和测试标记；结果在已忽略的 `artifacts/` 下。2026-11-27：15 项协议/状态测试、lint、TypeScript 检查和 Mac 打包通过。首条消息前跳过不存在的历史恢复；配对成功后重建连接并选择实际配对主机；初始化失败关闭旧通道，避免积累连接；回合摘要按 item ID 合并，保留已发送的用户消息和工具记录。
