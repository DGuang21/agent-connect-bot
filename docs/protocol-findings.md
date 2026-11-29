# 远程协议核验记录

核验日期：2026-11-27。区分运行验证、安装包实现与公开文档，避免把文档存在等同于产品可用。

## Kimi：已运行验证

官方来源：[Remote Control](https://www.kimi.com/code/docs/en/kimi-code-cli/guides/remote-control.html)、[Server API](https://www.kimi.com/code/docs/en/kimi-code-cli/reference/server-api.html)、[官方远程客户端](https://code-rc.kimi.com/)。

1. OAuth Device Authorization：`POST https://auth.kimi.com/api/oauth/device_authorization`。
2. Device token / refresh token：`POST https://auth.kimi.com/api/oauth/token`。
3. 使用官方远程前端的公开 client ID，并为 Agent Connect 创建新的随机 device ID。
4. `GET https://code-rc.kimi.com/v1/remote/devices`：实测可直接用 OAuth Bearer token，不需要复制浏览器 Cookie。
5. 远程设备 base：`https://code-rc.kimi.com/devices/{device_id}`。同一 token 能直接访问设备代理 API。
6. 实例 `GET /openapi.json` 与 `GET /asyncapi.json` 是版本依据，实测版本 2.7.3。
7. 实测会话列表 `GET /api/v1/sessions?page_size=50`，分页为 `next_page_token`。v2 返回 404。
8. 历史/实时使用 `wss://code-rc.kimi.com/devices/{device_id}/api/v1/ws`，握手 `Authorization: Bearer ...`，发送 `subscribe`（包含 `request_id` 与 `session_id`）。
9. `turns` 为权威快照；`item.delta` 增量追加；`item.ended` 替换整个 item；`interaction` 包含审批/提问。
10. 服务端约每 10 秒 ping，客户端回复 pong；25 秒没有消息则重连并重新订阅。

以上 Bearer 远程代理路径已做真实读写验证。OAuth、relay 和 Server API 仍是供应商可变接口，应保留协议回归测试，不承诺长期不变。

## Codex：Mac 设备注册、配对、读取与收发已实测通过

公开来源：[Remote connections](https://learn.chatgpt.com/docs/remote-connections)、[App Server](https://learn.chatgpt.com/docs/app-server)、[OpenAI Codex 源码](https://github.com/openai/codex/tree/main/codex-rs/app-server-transport/src/transport/remote_control)。

本机 `/Applications/ChatGPT.app` 搭载的 Codex CLI 为 `0.171.0-alpha.13.2`。还检查了该用户安装包的打包 JS 与设备签名模块，以确认客户端实际行为；没有复制已有设备私钥。

已通过当前用户的本机 ChatGPT 登录令牌进行只读验证：

```text
GET https://chatgpt.com/backend-api/wham/remote/control/environments
HTTP 200 → items / cursor
5 个环境，2 个在线
```

目录可读与主机配对是两件事。当前独立客户端已通过二次验证并配对现有 `m1`；其他环境只确认了目录状态。

2026-11-27 原生客户端修正：逐台调用 `GET /environments/{environment_id}/clients?limit=100`，分页匹配本应用的 `client_id` 来恢复真实配对。该只读接口在 5 台目录主机上均返回成功；其他控制端的记录不能算作本客户端已配对。`client/pair` 的返回字段为 `environment_id`，必须保存实际目标。账号登录和控制端 enrollment 均不等于所有主机接入成功。

安装包中观察到的后续流程：

```text
POST /backend-api/wham/remote/control/client/enroll/start
  → client_id + account_user_id + device_key_challenge

OpenAI OAuth PKCE 二次验证
  scope = codex.remote_control.enroll
  reauth = remote_control, max_age = 0

本机设备密钥签名（ecdsa_p256_sha256）

POST /backend-api/wham/remote/control/client/enroll/finish
  → remote_control_token + expires_at + scopes

POST /backend-api/wham/remote/control/client/pair
  → 请求体 {client_id, manual_pairing_code}，或 {client_id, pairing_code}

WSS /backend-api/wham/remote/control/client
```

WebSocket 握手实现包含：`x-codex-client-id`、`x-codex-protocol-version: 3`、`x-codex-client-session-token`。服务器发 `device_key_challenge`，客户端签名后返回 `device_key_proof`。签名绑定 account、client、nonce、origin/path、token hash、有效期和权限，不能仅复制扫码内容替代。

消息层以 `client_message` / `server_message` 信封承载 App Server RPC，包含 `env_id`、`stream_id`、`seq_id`，还涉及 ACK、cursor 重放和分段。App Server 的 `thread/list`、`thread/read`、`turn/start` 只有在这条真实设备控制通道建立后才代表目标桌面实例。

早期 Keychain entitlement 导致的 `OSStatus -34018` 已通过独立签名的 AgentKeyService 原生应用解决。2026-11-27 实测：创建自己的 Secure Enclave P-256 key → 对测试载荷签名 → 用导出的公钥验证通过 → 删除测试 key。iOS 使用同一份 Swift 密钥实现，通过 Expo local module 调用。

Mac 可读取本机 Codex 的当前 access token；不复制原有设备密钥、不轮换原 CLI 的 refresh token。2026-11-27 账号持有人完成官方二次验证与主机配对后，实测通过：

- `enroll/finish`、`client/pair` 均返回 HTTP 200。
- 签名 WebSocket 挑战成功，`initialize` 返回 `userAgent / codexHome / platformFamily / platformOs`。
- `thread/list` 返回 50 条现有桌面会话和分页 cursor；Mac UI 展示与现有桌面一致的会话。
- `thread/resume` + `thread/turns/list` 读取既有会话的 2 轮、10 个消息/工具条目，UI 显示用户消息及 Codex 回复。
- `thread/start` + `turn/start` 发送独立无工具测试提示，收到唯一预期标记和 12 次流式 delta，回合正常结束。
- 关闭连接并新建 WebSocket，再次恢复同一测试会话，预期回复恰好出现一次。
- `client/refresh/start` / `finish` 均返回 200，使用续期令牌再次初始化并读取历史成功。

iPhone 当前暂停，未做上述真机验证。App Server 源码开放不等同于云端 relay 对第三方接入的长期支持承诺；此实现按实际安装版本维护。

签名挑战的目标路径实测为 `/backend-api/codex/remote/control/client/enroll/finish`，HTTP 请求入口则为 `/backend-api/wham/...`。签名保留服务端给出的规范路径，并验证其与预期目标相符。`thread/resume` 使用 `excludeTurns: true`；`thread/turns/list` 分页读取完整 items，避免拉取过大的历史。pong 也消耗服务端序列号；已加回归测试。

注册挑战的 `account_user_id` 实测是登录身份里的 `user_id`，可能不同于 `chatgpt_account_user_id`。step-up JWT 应与原登录 JWT 的账户用户及 workspace 比较，挑战签名则绑定服务端返回的用户 ID。`challenge_expires_at` 为秒级数值；已修正解析并加入回归。短时 step-up 凭据只保留在加密存储中供失败重试，注册完成后清除。

新 `thread/start` 已订阅当前连接；首轮发送前尚无 rollout，立即 `thread/resume` 会返回 `no rollout found`。同一连接的新会话先使用空历史，首轮后再走标准恢复流程。初始化失败会关闭旧 socket；成功配对后取消旧连接并切换到服务端返回的 environment。

`turn/completed.turn.itemsView = summary` 时，`items` 实测只包含最终 assistant 消息，不能当作完整历史替换整轮。适配器按 item ID 合并摘要以保留用户消息和工具记录；`thread/turns/list` 的 `itemsView: full` 快照仍是完整历史。已通过真实第二轮消息验证：完成后的本轮同时保留 `user_message` 与 `assistant_message`，重建连接后记录可恢复。Mac UI 也已实际收到 `AGENT_CONNECT_MAC_UI_OK_20261127`。

最终安装包复测：重新启动 `~/Applications/Agent Connect.app` 后无需重新授权，恢复上述 UI 测试会话的首轮历史；从输入框发送第二轮测试，实时显示用户消息和 `AGENT_CONNECT_MAC_FINAL_OK` 回复，回合结束后双方消息均保留。最终构建已安装，iPhone 未重新构建或测试。

没有启用新的 Codex daemon，没有重启或改造用户的 Codex 桌面实例，也没有把新 CLI 会话冒充为桌面已有会话。
