import type { Socket } from '../core/kimi';

export type RelaySocket = Omit<Socket, 'onclose'> & { onclose: null | ((event?: { code?: number }) => void) };
export type RelayMessage = { type: string; id?: string; peer?: string; event?: string; data?: any; result?: any; error?: string; method?: string; params?: any; [key: string]: any };
export type MobileCredentials = { server: string; hostId: string; deviceId: string; token: string; hostName: string };
export type RelayDevice = { id: string; name: string; createdAt: string; online: boolean };
export const errorMessage = (e: unknown) => e instanceof Error ? e.message : '操作失败，请重试';

// Every client relays through this one server. There is no user-configurable
// address: pairing links, host registration and phone sockets all use it.
export const RELAY_SERVER = 'https://agent-connect-api.lixapi.cn';
export const RELAY_SOCKET = 'wss://agent-connect-api.lixapi.cn/v1/socket';
// Test harnesses may run a local Go relay; the shipped clients never set this.
let override = '';
export function setTestRelay(server: string) { override = server.replace(/\/$/, ''); }
export function relayServer() { return override || RELAY_SERVER; }
export function pairingLink(ticket: string) { return `agent-connect://connect?ticket=${encodeURIComponent(ticket)}`; }
export function parsePairingLink(input: string) {
  const value = input.trim();
  if (!value.startsWith('agent-connect://connect?') || value.length > 2048) throw new Error('这不是 Agent Connect 配对二维码');
  const params = new URLSearchParams(value.slice(value.indexOf('?') + 1));
  const ticket = params.get('ticket') || '';
  if (!/^[\w-]{43}$/.test(ticket)) throw new Error('二维码配对信息不完整');
  // Links from older Mac builds name a server. Only the official relay is accepted.
  const server = params.get('server');
  if (server != null && server.replace(/\/$/, '').toLowerCase() !== relayServer()) throw new Error('二维码指向未知服务器，请更新 Mac 客户端后重新生成');
  return { ticket };
}

export class RelayTransport {
  private ws?: RelaySocket;
  private timer?: ReturnType<typeof setTimeout>;
  private watchdog?: ReturnType<typeof setInterval>;
  private pending = new Map<string, { resolve(value: any): void; reject(error: Error): void; timer: ReturnType<typeof setTimeout> }>();
  private stopped = true;
  private serial = 0;
  private attempts = 0;
  private connected = false;
  private lastFrame = 0;
  constructor(private options: {
    server: string; auth: Record<string, string>; socket(url: string): RelaySocket;
    message(value: RelayMessage): void; status(status: string, ready: boolean): void; unauthorized(): void;
  }) {}
  start() { if (!this.stopped) return; this.stopped = false; this.open(); }
  private open() {
    if (this.stopped) return;
    this.options.status(this.attempts ? '正在重连中转服务器' : '正在连接中转服务器', false);
    const ws = this.ws = this.options.socket(this.options.server.replace(/^http/, 'ws') + '/v1/socket');
    this.lastFrame = Date.now();
    const close = () => {
      if (this.ws !== ws) return;
      this.ws = undefined; this.connected = false; ws.close(); clearInterval(this.watchdog);
      this.rejectPending('连接中断，操作结果可能尚未返回。请查看最新会话后再决定是否重试。');
      if (this.stopped) return;
      this.options.status('连接中断，正在自动重连', false);
      this.timer = setTimeout(() => this.open(), Math.min(30000, 1000 * 2 ** Math.min(this.attempts++, 5)) + Math.random() * 500);
    };
    this.watchdog = setInterval(() => { if (Date.now() - this.lastFrame > 65000) close(); }, 5000);
    ws.onopen = () => { if (this.ws === ws) ws.send(JSON.stringify({ type: 'auth', ...this.options.auth })); };
    ws.onmessage = event => {
      if (this.ws !== ws) return;
      this.lastFrame = Date.now();
      try {
        const value: RelayMessage = JSON.parse(event.data);
        if (value.type === 'ping') { ws.send('{"type":"pong"}'); return; }
        if (value.type === 'unauthorized') { this.stop(); this.options.unauthorized(); return; }
        if (value.type === 'ready') { this.connected = true; this.attempts = 0; this.options.status('已连接', true); }
        if (value.type === 'host' && !value.online) this.rejectPending('Mac 已离线，请查看会话后再决定是否重试');
        if (value.type === 'response') {
          const pending = this.pending.get(value.id!);
          if (pending) { this.pending.delete(value.id!); clearTimeout(pending.timer); if (value.error) pending.reject(new Error(value.error)); else pending.resolve(value.result); }
        }
        this.options.message(value);
      } catch { this.options.status('收到无法识别的中转数据', false); }
    };
    ws.onclose = event => { if (this.ws !== ws) return; if (event?.code === 4401) { this.stop(); this.options.unauthorized(); } else close(); };
    ws.onerror = close;
  }
  send(value: RelayMessage) { if (!this.ws || !this.connected) throw new Error('中转连接尚未就绪'); this.ws.send(JSON.stringify(value)); }
  request(method: string, params: any = {}): Promise<any> {
    if (this.pending.size >= 32) return Promise.reject(new Error('操作过多，请稍后重试'));
    const id = `${Date.now()}-${++this.serial}`;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => { this.pending.delete(id); reject(new Error('操作等待超时。请查看最新会话，避免重复提交。')); }, 60000);
      this.pending.set(id, { resolve, reject, timer });
      try { this.send({ type: 'request', id, method, params }); } catch (e) { clearTimeout(timer); this.pending.delete(id); reject(e); }
    });
  }
  private rejectPending(message: string) { for (const p of this.pending.values()) { clearTimeout(p.timer); p.reject(new Error(message)); }; this.pending.clear(); }
  stop() { this.stopped = true; this.connected = false; clearTimeout(this.timer); clearInterval(this.watchdog); const ws = this.ws; this.ws = undefined; ws?.close(); this.rejectPending('连接已关闭'); }
}
