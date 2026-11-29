import type { Socket } from '../core/kimi';

export type RelaySocket = Omit<Socket, 'onclose'> & { onclose: null | ((event?: { code?: number }) => void) };
export type RelayMessage = { type: string; id?: string; peer?: string; event?: string; data?: any; result?: any; error?: string; method?: string; params?: any; [key: string]: any };
export type MobileCredentials = { server: string; hostId: string; deviceId: string; token: string; hostName: string };
export type RelayDevice = { id: string; name: string; createdAt: string; online: boolean };
export const errorMessage = (e: unknown) => e instanceof Error ? e.message : '操作失败，请重试';

export function relayServer(input: string, allowLocal = false) {
  let value = input.trim().replace(/\/$/, '').toLowerCase();
  if (value.startsWith('https:')) value = value.replace(/:443$/, '');
  if (value.startsWith('http:')) value = value.replace(/:80$/, '');
  // Also works with the native JavaScriptCore URL implementation. Credentials,
  // paths and query strings never become part of the relay base URL.
  const url = new URL(value);
  if (!url.hostname || value !== url.origin) throw new Error('请输入服务器根地址，例如 https://relay.example.com');
  const local = /^(localhost|127\.0\.0\.1|10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(1[6-9]|2\d|3[01])\.\d+\.\d+|\[?::1\]?)$/.test(url.hostname);
  if (url.protocol !== 'https:' && !(allowLocal && local && url.protocol === 'http:')) throw new Error('服务器必须使用 HTTPS；开发模式仅允许本机或局域网 HTTP');
  return value;
}
export function pairingLink(server: string, ticket: string) { return `agent-connect://connect?server=${encodeURIComponent(server)}&ticket=${encodeURIComponent(ticket)}`; }
export function parsePairingLink(input: string, allowLocal = false) {
  if (!input.startsWith('agent-connect://connect?') || input.length > 2048) throw new Error('这不是 Agent Connect 配对二维码');
  const params = new URLSearchParams(input.slice(input.indexOf('?') + 1));
  const ticket = params.get('ticket') || '';
  if (!/^[\w-]{43}$/.test(ticket)) throw new Error('二维码配对信息不完整');
  return { server: relayServer(params.get('server') || '', allowLocal), ticket };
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
