const { app, BrowserWindow, ipcMain, safeStorage, protocol, net, shell } = require('electron');
const fs = require('node:fs/promises');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const WebSocket = require('ws');
app.setName('Agent Connect');
app.setPath('userData', path.join(app.getPath('appData'), 'Agent Connect'));
if (!app.requestSingleInstanceLock()) app.quit();
app.on('second-instance', () => { if (window) { if (window.isMinimized()) window.restore(); window.focus(); } });
protocol.registerSchemesAsPrivileged([{ scheme: 'agent-connect', privileges: { standard: true, secure: true, supportFetchAPI: true } }]);
const deviceKey = require('./device-key.cjs');
const authorization = require('./authorization.cjs');
const remoteHosts = new Set(['auth.kimi.com', 'code-rc.kimi.com', 'auth.openai.com', 'chatgpt.com']);
const sockets = new Map();
let window;
function validateUrl(value, ws = false) {
  const url = new URL(value);
  if (!remoteHosts.has(url.hostname) || url.username || url.password || url.port || url.protocol !== (ws ? 'wss:' : 'https:')) throw new Error('不支持的远程地址');
  if (url.hostname === 'auth.openai.com' && !['/oauth/token', '/api/accounts/deviceauth/usercode', '/api/accounts/deviceauth/token'].includes(url.pathname)) throw new Error('不支持的登录地址');
  if (url.hostname === 'chatgpt.com' && !/^\/backend-api\/wham\/remote\/control\//.test(url.pathname)) throw new Error('不支持的远程地址');
  if (ws && !((url.hostname === 'code-rc.kimi.com' && /^\/devices\/[^/]+\/api\/v1\/ws$/.test(url.pathname)) || (url.hostname === 'chatgpt.com' && url.pathname === '/backend-api/wham/remote/control/client'))) throw new Error('不支持的消息通道');
  return url.href;
}
function trusted(event) {
  if (event.sender !== window?.webContents || !event.senderFrame?.url.startsWith('agent-connect://app/')) throw new Error('无效的客户端来源');
}
function tokenPath(provider = 'kimi') { if (!['kimi', 'codex'].includes(provider)) throw new Error('Invalid provider'); return path.join(app.getPath('userData'), provider + '-session.bin'); }
async function save(tokens, provider = 'kimi') {
  if (!tokens) { await fs.rm(tokenPath(provider), { force: true }); return; }
  if (!safeStorage.isEncryptionAvailable()) throw new Error('macOS 加密存储不可用');
  if (typeof tokens.accessToken !== 'string' || typeof tokens.refreshToken !== 'string' || (provider === 'kimi' && typeof tokens.deviceId !== 'string') || !Number.isFinite(tokens.expiresAt)) throw new Error('登录凭据无效');
  await fs.mkdir(app.getPath('userData'), { recursive: true });
  const tmp = tokenPath(provider) + '.tmp';
  await fs.writeFile(tmp, safeStorage.encryptString(JSON.stringify(tokens)), { mode: 0o600 });
  await fs.rename(tmp, tokenPath(provider));
}
async function load(provider = 'kimi') {
  try { return JSON.parse(safeStorage.decryptString(await fs.readFile(tokenPath(provider)))); }
  catch (e) { if (e.code === 'ENOENT') return null; throw new Error('无法读取本机登录凭据，请重新登录'); }
}
function closeSockets() { for (const socket of sockets.values()) socket.close(); sockets.clear(); }
app.whenReady().then(async () => {
  const root = path.resolve(__dirname, '../dist');
  protocol.handle('agent-connect', request => {
    const url = new URL(request.url);
    const file = path.resolve(root, '.' + decodeURIComponent(url.pathname === '/' ? '/index.html' : url.pathname));
    if (url.hostname !== 'app' || !file.startsWith(root + path.sep)) return new Response('', { status: 403 });
    return net.fetch(pathToFileURL(file).href);
  });
  // Only used on this machine to import the new device authorization obtained in chat.
  // The import path and its contents are never included in the packaged app.
  if (process.env.KIMI_AUTH_IMPORT) {
    const raw = JSON.parse(await fs.readFile(process.env.KIMI_AUTH_IMPORT, 'utf8'));
    await save(raw.accessToken ? raw : { accessToken: raw.access_token, refreshToken: raw.refresh_token, deviceId: raw._device_id, expiresAt: 0 });
    delete process.env.KIMI_AUTH_IMPORT;
  }
  ipcMain.handle('kimi:request', async (event, input, options = {}) => {
    trusted(event); const url = validateUrl(input);
    if (!['GET', 'POST'].includes(options.method || 'GET')) throw new Error('不支持的请求');
    const controller = new AbortController(); const timer = setTimeout(() => controller.abort(), 30000);
    try { const response = await net.fetch(url, { ...options, signal: controller.signal, redirect: 'error', credentials: 'omit' }); return { status: response.status, text: await response.text() }; }
    catch { throw new Error('网络请求失败，请检查网络或稍后重试'); }
    finally { clearTimeout(timer); }
  });
  if (process.env.CODEX_AUTH_IMPORT) { await save(JSON.parse(await fs.readFile(process.env.CODEX_AUTH_IMPORT, 'utf8')), 'codex'); delete process.env.CODEX_AUTH_IMPORT; }
  ipcMain.handle('codex:desktop-login', async event => {
    trusted(event);
    const auth = JSON.parse(await fs.readFile(path.join(app.getPath('home'), '.codex/auth.json'), 'utf8')).tokens;
    if (!auth?.access_token) throw new Error('请先在 Codex 桌面端登录');
    const claims = JSON.parse(Buffer.from(auth.access_token.split('.')[1], 'base64url').toString());
    return { source: 'desktop', accessToken: auth.access_token, refreshToken: '', expiresAt: claims.exp * 1000 };
  });
  ipcMain.on('codex:trace', (event, kind, data) => {
    trusted(event); if (!['http', 'enrollment', 'enrollment_failed'].includes(kind)) return;
    const safe = Object.fromEntries(Object.entries(data || {}).filter(([k, v]) => ['path', 'status', 'phase', 'message'].includes(k) && ['number', 'string', 'boolean'].includes(typeof v)).map(([k, v]) => [k, typeof v === 'string' ? v.slice(0, 250) : v]));
    void fs.appendFile(path.join(app.getPath('userData'), 'codex-diagnostics.jsonl'), JSON.stringify({ at: new Date().toISOString(), event: kind, ...safe }) + '\n', { mode: 0o600 }).catch(() => {});
  });
  ipcMain.handle('codex:load', event => { trusted(event); return load('codex'); });
  ipcMain.handle('codex:save', (event, tokens) => { trusted(event); return save(tokens, 'codex'); });
  ipcMain.handle('codex:key', (event, operation, keyId, payload) => {
    trusted(event);
    if (operation === 'create') return deviceKey.createDeviceKey();
    if (typeof keyId !== 'string' || !/^[A-Fa-f0-9-]{36}$/.test(keyId)) throw new Error('无效的设备密钥');
    if (operation === 'get') return deviceKey.getDeviceKeyPublic(keyId);
    if (operation === 'delete') return deviceKey.deleteDeviceKey(keyId);
    if (operation === 'sign' && typeof payload === 'string' && payload.length < 16384) {
      const decoded = JSON.parse(Buffer.from(payload, 'base64').toString());
      if (decoded.domain !== 'codex-device-key-sign-payload/v1') throw new Error('无效的签名请求');
      return deviceKey.signDeviceKey(keyId, Buffer.from(payload, 'base64'));
    }
    throw new Error('不支持的密钥操作');
  });
  ipcMain.handle('codex:authorize', (event, url, state) => { trusted(event); return authorization.authorize(url, state); });
  ipcMain.handle('codex:cancel', event => { trusted(event); authorization.cancel(); });
  ipcMain.handle('kimi:load', event => { trusted(event); return load(); });
  ipcMain.handle('kimi:save', (event, tokens) => { trusted(event); if (!tokens) closeSockets(); return save(tokens); });
  ipcMain.on('kimi:socket-open', (event, id, input, token) => {
    trusted(event);
    if (typeof id !== 'string' || (!token || !['string', 'object'].includes(typeof token)) || sockets.size >= 12) return;
    const emit = (type, data) => { if (!event.sender.isDestroyed()) event.sender.send('kimi:socket', { id, type, data }); };
    try {
      const ws = new WebSocket(validateUrl(input, true), { headers: typeof token === 'string' ? { Authorization: `Bearer ${token}` } : Object.fromEntries(Object.entries(token).filter(([name, value]) => ['authorization', 'chatgpt-account-id', 'originator', 'x-codex-client-id', 'x-codex-protocol-version', 'x-codex-client-session-token'].includes(name.toLowerCase()) && typeof value === 'string')), handshakeTimeout: 20000, maxPayload: 16 * 1024 * 1024 });
      sockets.set(id, ws);
      ws.on('open', () => emit('open')); ws.on('message', data => emit('message', data.toString()));
      ws.on('error', () => emit('error')); ws.on('close', () => { sockets.delete(id); emit('close'); });
    } catch { emit('error'); }
  });
  ipcMain.on('kimi:socket-send', (event, id, data) => { trusted(event); const socket = sockets.get(id); if (socket?.readyState === WebSocket.OPEN && typeof data === 'string' && data.length < 1024 * 1024) socket.send(data); });
  ipcMain.on('kimi:socket-close', (event, id) => { trusted(event); sockets.get(id)?.close(); sockets.delete(id); });
  window = new BrowserWindow({ width: 1220, height: 850, minWidth: 390, minHeight: 600, title: 'Agent Connect', backgroundColor: '#f6f8f4', webPreferences: { preload: path.join(__dirname, 'preload.cjs'), contextIsolation: true, nodeIntegration: false, sandbox: true } });
  const openExternal = url => { if (/^https:\/\/(www\.kimi\.com|learn\.chatgpt\.com|auth\.openai\.com)\//.test(url)) void shell.openExternal(url); };
  window.webContents.setWindowOpenHandler(({ url }) => { openExternal(url); return { action: 'deny' }; });
  window.webContents.on('will-navigate', (event, url) => { if (!url.startsWith('agent-connect://app/')) { event.preventDefault(); openExternal(url); } });
  window.webContents.on('render-process-gone', closeSockets);
  await window.loadURL('agent-connect://app/');
});
app.on('window-all-closed', () => { closeSockets(); authorization.cancel(); app.quit(); });
