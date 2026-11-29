# 手机扫码与 Go 中转

Mac 使用现有 SwiftUI 客户端，手机使用 Expo SDK 58 和 Expo UI（iOS 为 SwiftUI，Android 为 Jetpack Compose）原生控件。对话列表、筛选菜单、按钮和设备表单使用系统组件；Expo Router 提供原生导航和弹层。界面为白灰底色、蓝色操作按钮，没有绿色主题或 WebView。手机主页是中转模式；原有直连界面保留在 `/direct`。

## 本地启动

需要 Node.js、项目依赖和 Go 1.26。

```sh
npm install
npm run relay:dev
```

启动脚本生成 `build/relay-dev.private.json`，其中 `registrationKey` 是首次接入用的服务器密钥。文件权限 0600，已通过 `build/` 忽略规则排除提交。脚本显示当前 Mac 的局域网地址。

1. 构建 Mac：`npm run package:mac`，打开 `release/native/Agent Connect.app`。
2. 「设置 → 设备 → 手机访问」填写 `http://<Mac 局域网 IP>:8787` 和接入密钥，勾选「允许本机或局域网 HTTP 联调」，启用中转。
3. 点击「生成配对二维码」。真实手机必须能访问填写的地址，不能填写 `127.0.0.1`；iOS 模拟器可使用回环地址。
4. 启动手机开发版：`EXPO_PUBLIC_RELAY_DEV=1 npx expo start`。Expo Go 支持本次使用的 Camera 与 SecureStore，可在 App 内扫码；自定义 `agent-connect://` 系统深链接需要安装本应用的开发构建。
5. 新开发构建使用 `EXPO_PUBLIC_RELAY_DEV=1 npx expo prebuild` 和 `EXPO_PUBLIC_RELAY_DEV=1 npx expo run:ios` / `run:android`。配置插件负责生成相机权限和本地网络配置，不手改生成的 native 目录。
6. 在手机点「扫码连接 Mac」。相机不可用时可粘贴 Mac 复制的配对链接。

`EXPO_PUBLIC_RELAY_DEV=1` 同时用于生成开发构建和运行 Metro。仅开发 JS 允许局域网 HTTP；生产模式要求 HTTPS。发布构建不要设置该环境变量。首次使用新相机配置需要重新构建安装包。

## 能力与边界

- 同步 Mac 当前已接入的全部 Agent / 设备与会话，支持筛选、搜索已加载摘要、列表分页、完整会话历史及更早历史、工具输出、流式消息。
- 支持新建对话、文本消息、停止任务、单次审批及回答问题。手机和 Mac 的会话选择独立，同一会话共享上游订阅与历史分页，审批处理结果同步给其他阅读端。
- 手机不会获得账号登录、Keychain、设备私钥、本机进程调用、MCP 管理等原生管理接口。账号登录、主机接入及权限设置继续在 Mac 完成。
- 本次手机输入支持文本。Mac 后续新增的附件上传、模式、模型和技能选择等编辑器能力未映射到手机输入栏；无法把此功能当作屏幕镜像或远程桌面。
- Mac 或目标主机离线时不能发送；Mac 在线后自动恢复连接。后台暂停手机连接，回到前台重新订阅；已发出的写入不自动重放，超时后先核对会话再决定重试。
- 不提供推送；手机不持久化对话正文，关闭 App 后重新读取。服务端不存储正文，Mac 保持现有的摘要缓存策略。

## 配对与安全模型

Mac 首次通过服务器接入密钥注册，获得独立的主机 ID 和 256 位随机令牌，保存在 macOS Keychain。接入密钥不进入二维码，也不保存在 Mac 配置内。

二维码包含服务器地址和一次性 256 位随机票据，五分钟过期。重新生成、使用成功或 Mac 断开都会使旧码失效。扫码即授权手机查看与操作该 Mac 已接入的会话，请只扫描自己的 Mac。每台 Mac 最多配对 8 台手机；每台手机获得独立令牌，存储于 SecureStore，可在 Mac 中立即撤销。

Go 只持久化主机 / 手机标识、名称、配对时间和令牌的 SHA-256 摘要。一次性票据仅存在于内存。服务重启保留已配对手机，旧二维码失效。状态文件原子写入，权限 0600；目录初建为 0700。生产需 HTTPS / WSS，服务运营者属于信任边界：这是 TLS 保护的应用数据中转，**不是端到端加密**。

WebSocket 首帧认证，令牌不放在 URL。服务器只接受空 Origin 或与服务地址同源的 HTTP(S) Origin（React Native 会自动携带同源 Origin），拒绝跨源请求；限制握手、请求大小、连接数、配对数、请求频率和发送队列，并隔离不同主机的消息。Mac 独立校验手机命令白名单、目标设备接入状态、会话选择和有效审批。撤销不取消已被 Agent 接受的任务。

## 已部署服务

服务地址：`https://agent-connect-api.lixapi.cn`，健康检查：`https://agent-connect-api.lixapi.cn/healthz`。API 根路径没有网页，返回 404 正常。

Mac「设置 → 设备 → 手机访问」填写该地址及服务器接入密钥，启用后生成二维码。手机 App 扫码连接。公网使用 HTTPS，无需启用局域网 HTTP 选项。首次接入密钥保存在本机 `build/relay-production.private.json`（0600、Git 忽略），服务器端保存在 `/opt/agent-connect-relay/.env`；不要把该文件或密钥放入二维码、日志或版本库。

2026-11-27 已部署至 `ssh txgz`：

- Docker Compose 目录：`/opt/agent-connect-relay`；容器：`agent-connect-relay`；版本目录：`releases/`。容器只监听宿主机 `127.0.0.1:8787`，开机自动启动，状态保存在 `agent-connect-relay_relay-data` 卷。
- Nginx：`/etc/nginx/sites-available/agent-connect-api.lixapi.cn.conf`；域名独立代理 HTTP API 和 WebSocket，HTTP 自动跳转 HTTPS，ACME 验证路径除外。
- 复用服务器现有 `/usr/local/bin/certbot` 和 Let's Encrypt 账户。证书位于 `/etc/letsencrypt/live/agent-connect-api.lixapi.cn/`，当前证书有效至 **2027-02-25 13:45:40（北京时间）**。
- 未发现既有 Certbot 定时任务，因此增加 `agent-connect-certbot-renew.timer`，每天 03:00、15:00 各检查一次，随机延迟最多一小时；只在到期窗口续签该域名。部署钩子 `/etc/letsencrypt/renewal-hooks/deploy/agent-connect-nginx` 检查并重载 Nginx。续签演练及钩子已通过。

维护命令（服务器 root）：

```sh
cd /opt/agent-connect-relay
docker compose ps
docker compose logs --tail=100 relay
systemctl list-timers agent-connect-certbot-renew.timer
certbot renew --cert-name agent-connect-api.lixapi.cn --dry-run --run-deploy-hooks
```

生产配置模板保存在 `relay/deploy/`。更新时构建新的带版本标签镜像，修改 `.env` 的 `RELAY_IMAGE`，再执行 `docker compose up -d`；回滚时改回旧镜像标签。备份应包含 `.env`、Compose 文件和状态卷，**不要执行 `docker compose down -v`**。

## 独立部署

服务端也可直接作为 Go 程序运行：

```sh
cd relay
go test -race ./...
go build -o agent-connect-relay .
RELAY_REGISTRATION_KEY='<至少 32 位随机字符串>' ./agent-connect-relay
```

环境变量：`RELAY_LISTEN` 默认 `127.0.0.1:8787`，`RELAY_STATE_FILE` 默认 `./data/relay.json`。接入密钥必须设置且至少 32 个字符。只有服务绑定回环地址、且前置代理覆盖 `X-Real-IP` 时才设置 `RELAY_TRUST_PROXY=1`，使限流按客户端 IP 计算。

也可在 `relay/` 中设置 `RELAY_REGISTRATION_KEY` 后执行 `docker compose up --build -d`。Compose 只把端口映射到回环地址；需在外层配置 HTTPS 反向代理，代理 `/v1/socket` 时支持 WebSocket Upgrade，读取超时至少 90 秒。`/healthz` 是健康检查端点。持久卷必须保留 `/data`。当前运行模式为单实例；多个副本不能共享 JSON 状态文件或随意轮询分发 WebSocket。

## 验证

```sh
npm test
npm run lint
npm run typecheck
npm run relay:test
npm run relay:smoke
```

`relay:smoke` 启动真实 Go 服务，使用生产 host/mobile 传输和 workspace 代码、确定性的 Agent 测试适配器，验证配对、跨 Agent 列表、历史、流式中文消息、新建、审批、多个手机独立选中、撤销与重连。不会读取个人账号或执行真实 Agent 命令。

运行 `npm run relay:smoke -- --serve` 可保留测试服务用于手机 UI 检查；配对链接存于 `build/relay-ui-link.private.json`。模拟器相机不能证明真实摄像头扫码，需最后用真机验证相机权限和识别。

## 保留手机测试连接

供手动测试时使用 `npm run relay:preview`，而不是一次性 smoke test。它在后台保留演示主机和 8083 端口的 Metro，连接到已部署的 HTTPS 服务；脚本返回或聊天结束时不会停止。演示主机凭据保存于 `build/relay-preview-host.private.json`（0600），重启后复用同一主机及手机配对。手机切换对话、打开设备页时共用一个连接，App 重开时从 SecureStore 恢复。

`npm run relay:preview -- --qr` 生成新的五分钟配对链接，保存在 `build/relay-ui-link.private.json`，不会撤销已配对手机。日志为 `build/relay-preview-host.log`、`build/relay-preview-metro.log`，进程号为 `build/relay-preview-processes.json`。需要手动停止时向对应进程发送 SIGTERM；主机配对仍会保留，下次运行启动命令即可恢复。

此预览使用 Codex / Kimi 合成对话，连接名为「原生 UI 测试 Mac（演示）」。真实设备与对话需在 Mac 客户端生成二维码配对；切勿把演示回复当作真实 Agent 执行结果。安装新增 Expo UI 模块后需要重新生成开发构建。

当前 iOS 模拟器「Agent Connect Relay」已安装 Expo UI 开发构建并配对，应用重开后自动恢复连接已验证。开发服务固定为 8083；与其他项目同时开发时，运行 iOS 构建请传 `--port 8083`。已在本测试模拟器保存 `RCT_jsLocation=127.0.0.1:8083`，避免自动连到其他项目的 8081 端口。

2026-11-27 已通过本地及公网 Go 中转联调，并在 iOS 原生开发构建中验证相机权限、配对链接、设备 / 对话列表、历史 / 工具输出、中文消息收发和审批。公网测试使用合成 Agent 数据，未调用个人账号或真实 Agent 命令。Android 真机及真实摄像头扫码仍需设备验收。

2026-11-29：手机端草稿移到独立的 `DraftStore`（`src/relay/drafts.ts`），通过 `useSyncExternalStore` 订阅，输入时只刷新当前聊天页；中转 context 的值经 memo 保持稳定。对话选项与工件预览不再在 effect 中同步重置状态，`npm run lint` 无错误与警告。

手机端的 index、chat、tasks 以及 devices、new 两个 modal 都自己绘制标题栏，原生导航栏在 `src/app/_layout.tsx` 里静态设为 `headerShown: false`。不要在页面内部动态切换 header，否则 modal 会重新挂载并丢失本地状态。
