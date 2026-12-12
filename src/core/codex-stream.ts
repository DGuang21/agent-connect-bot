import { fromByteArray, toByteArray } from 'base64-js';
import type { Socket } from './kimi';
export const utf8 = (text: string) => new Uint8Array(encodeURIComponent(text).replace(/%([0-9A-F]{2})/g, (_, hex) => String.fromCharCode(parseInt(hex, 16))).split('').map(c => c.charCodeAt(0)));
// JavaScriptCore has no TextDecoder. Decode in bounded UTF-16 chunks instead of
// allocating millions of "%xx" strings for large tool results.
export function unutf8(bytes: Uint8Array) {
  const chunks: string[] = [], units: number[] = [];
  for (let i = 0; i < bytes.length;) {
    const first = bytes[i++]; let code = first, count = 0, minimum = 0;
    if (first >= 0xc2 && first <= 0xdf) { code = first & 31; count = 1; minimum = 0x80; }
    else if (first >= 0xe0 && first <= 0xef) { code = first & 15; count = 2; minimum = 0x800; }
    else if (first >= 0xf0 && first <= 0xf4) { code = first & 7; count = 3; minimum = 0x10000; }
    else if (first >= 0x80) throw new Error('Codex 消息不是有效 UTF-8');
    for (let n = 0; n < count; n++) { const next = bytes[i++]; if (next == null || (next & 0xc0) !== 0x80) throw new Error('Codex 消息不是有效 UTF-8'); code = (code << 6) | (next & 63); }
    if (code < minimum || code > 0x10ffff || code >= 0xd800 && code <= 0xdfff) throw new Error('Codex 消息不是有效 UTF-8');
    if (code > 0xffff) { code -= 0x10000; units.push(0xd800 + (code >> 10), 0xdc00 + (code & 1023)); } else units.push(code);
    if (units.length >= 8192) { chunks.push(String.fromCharCode(...units)); units.length = 0; }
  }
  if (units.length) chunks.push(String.fromCharCode(...units));
  return chunks.join('');
}
export const base64 = (text: string) => fromByteArray(utf8(text));
export const decode64 = (text: string) => { const normalized = text.replace(/-/g, '+').replace(/_/g, '/'); return unutf8(toByteArray(normalized.padEnd(Math.ceil(normalized.length / 4) * 4, '='))); };
export type KeyIdentity = { keyId: string; algorithm: 'ecdsa_p256_sha256'; protectionClass: string; publicKeySpkiDerBase64: string };
export type Enrollment = { client_id: string; account_user_id: string; remote_control_token: string; expires_at: string; scopes: string[] };
export type CodexSocketIO = {
  socket(url: string, headers: Record<string, string>): Socket;
  uuid(): string; sha256(text: string): Promise<string>;
  sign(keyId: string, payloadBase64: string): Promise<{ signatureDerBase64: string; algorithm: string }>;
  trace?(event: string, data: Record<string, string | number | boolean>): void;
  decodeChunks?(chunks: string[], size: number): string;
};
export class CodexRemoteStream {
  codexHome?: string;
  private socket?: Socket; private seq = 0; private rpcId = 0; private serverSeq = 0;
  private pending = new Map<string, { resolve(value: any): void; reject(error: Error): void; timer: ReturnType<typeof setTimeout> }>();
  private chunks = new Map<number, { parts: (string | undefined)[]; size: number; received: number }>();
  private listeners = new Set<(message: any) => void>();
  private closeListeners = new Set<(error: Error) => void>();
  subscribeClose(listener: (error: Error) => void) { this.closeListeners.add(listener); return () => { this.closeListeners.delete(listener); }; }
  private closed = false; private ping?: ReturnType<typeof setInterval>; private lastSeen = Date.now();
  private streamId: string;
  onDisconnect?: (error: Error) => void;
  constructor(private io: CodexSocketIO, private envId: string, private key: KeyIdentity, private enrollment: Enrollment, private headers: Record<string, string>) { this.streamId = io.uuid(); }
  get isClosed() { return this.closed; }
  wake() {
    if (this.closed || !this.ping) return;
    if (Date.now() - this.lastSeen > 60000) this.fail(new Error('Codex 连接休眠，正在恢复'));
    else try { this.envelope({ type: 'ping', state: 'foreground', skip_history: true }); } catch { this.fail(new Error('Codex 连接中断')); }
  }
  subscribe(listener: (message: any) => void) { this.listeners.add(listener); return () => { this.listeners.delete(listener); }; }
  async open() {
    const url = 'wss://chatgpt.com/backend-api/wham/remote/control/client';
    await new Promise<void>((resolve, reject) => {
      const socket = this.socket = this.io.socket(url, { ...this.headers, 'x-codex-client-id': this.enrollment.client_id, 'x-codex-protocol-version': '3', 'x-codex-client-session-token': `Bearer ${this.enrollment.remote_control_token}` });
      let authenticated = false, proving = false;
      const timer = setTimeout(() => { this.fail(new Error('Codex 设备认证超时')); reject(new Error('Codex 设备认证超时')); }, 20000);
      socket.onopen = () => {};
      socket.onerror = () => { clearTimeout(timer); const error = new Error('Codex 远程连接失败'); reject(error); this.fail(error); };
      socket.onclose = () => { clearTimeout(timer); const error = new Error('Codex 连接中断'); reject(error); this.fail(error); };
      socket.onmessage = event => {
        this.lastSeen = Date.now();
        let message: any; try { message = JSON.parse(event.data); } catch { this.fail(new Error('Codex 返回了无效消息')); return; }
        if (!authenticated) {
          if (message.type !== 'device_key_challenge' || proving) { clearTimeout(timer); reject(new Error('Codex 设备认证响应异常')); this.fail(new Error('Codex 设备认证响应异常')); return; }
          proving = true;
          void this.prove(message).then(proof => { if (this.closed) return; socket.send(JSON.stringify(proof)); authenticated = true; clearTimeout(timer); resolve(); }).catch(error => { clearTimeout(timer); reject(error); this.fail(error); });
          return;
        }
        if (message.type === 'device_key_authenticated') return;
        try { this.receive(message); } catch (error) { this.fail(error instanceof Error ? error : new Error('Codex 消息解析失败')); }
      };
    });
    try { const init = await this.rpc('initialize', { clientInfo: { name: 'agent_connect', title: 'Agent Connect', version: '0.2.0' }, capabilities: { experimentalApi: true } }, 30000); this.codexHome = init?.codexHome; }
    catch (error) { this.fail(error instanceof Error ? error : new Error('Codex 初始化失败')); throw error; }
    this.notify('initialized', {});
    this.ping = setInterval(() => {
      if (Date.now() - this.lastSeen > 60000) { this.fail(new Error('Codex 心跳超时')); return; }
      this.envelope({ type: 'ping', state: 'foreground', skip_history: true });
    }, 20000);
  }
  private async prove(c: any) {
    const e = this.enrollment;
    if (c.purpose !== 'remote_control_client_websocket' || c.audience !== 'remote_control_client_websocket' || c.clientId !== e.client_id || c.accountUserId !== e.account_user_id || c.targetOrigin !== 'https://chatgpt.com' || !['/backend-api/wham/remote/control/client', '/backend-api/codex/remote/control/client'].includes(c.targetPath) || c.tokenSha256Base64url !== await this.io.sha256(e.remote_control_token) || c.tokenExpiresAt !== Math.floor(Date.parse(e.expires_at) / 1000) || c.tokenExpiresAt <= Date.now() / 1000 || JSON.stringify(c.scopes) !== JSON.stringify(['remote_control_controller_websocket']) || !/^[A-Za-z0-9_-]{43,}$/.test(c.nonce)) throw new Error('Codex 设备挑战与本次连接不匹配');
    const payload = { accountUserId: c.accountUserId, audience: c.audience, clientId: c.clientId, nonce: c.nonce, scopes: c.scopes, sessionId: c.sessionId, targetOrigin: c.targetOrigin, targetPath: c.targetPath, tokenExpiresAt: c.tokenExpiresAt, tokenSha256Base64url: c.tokenSha256Base64url, type: 'remoteControlClientConnection' };
    const signedPayloadBase64 = base64(JSON.stringify({ domain: 'codex-device-key-sign-payload/v1', payload }));
    const signature = await this.io.sign(this.key.keyId, signedPayloadBase64);
    return { type: 'device_key_proof', keyId: this.key.keyId, signedPayloadBase64, ...signature };
  }
  private envelope(fields: any) {
    if (this.closed || !this.socket) throw new Error('Codex 连接已断开');
    const envelope = { client_id: this.enrollment.client_id, env_id: this.envId, stream_id: this.streamId, seq_id: ++this.seq, ...fields };
    const bytes = fields.message && utf8(JSON.stringify(fields.message));
    if (bytes && bytes.length > 80000) {
      const count = Math.ceil(bytes.length / 64000);
      for (let i = 0; i < count; i++) this.socket.send(JSON.stringify({ ...envelope, message: undefined, type: 'client_message_chunk', segment_id: i, segment_count: count, message_size_bytes: bytes.length, message_chunk_base64: fromByteArray(bytes.slice(i * 64000, (i + 1) * 64000)) }));
    } else this.socket.send(JSON.stringify(envelope));
  }
  private send(message: any) { this.envelope({ type: 'client_message', skip_history: false, message }); }
  notify(method: string, params: unknown) { this.send({ method, params }); }
  respond(id: string | number, result: unknown) { this.send({ id, result }); }
  rpc<T = any>(method: string, params: unknown, timeout = 45000): Promise<T> {
    const id = `ac-${++this.rpcId}`;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => { this.pending.delete(id); reject(new Error(`${method} 超时；请先刷新状态，避免重复操作`)); }, timeout);
      this.pending.set(id, { resolve, reject, timer });
      try { this.send({ id, method, params }); } catch (error) { clearTimeout(timer); this.pending.delete(id); reject(error); }
    });
  }
  private receive(e: any) {
    if (e.type === 'error') throw new Error(typeof e.message === 'string' ? e.message : e.error?.message || 'Codex 远程服务拒绝连接，请检查设备配对');
    if (e.type === 'ack') return;
    if (e.client_id !== this.enrollment.client_id || e.env_id !== this.envId || e.stream_id !== this.streamId) return;
    if (e.type === 'pong') {
      if (this.chunks.size) this.io.trace?.('connection', { device: this.envId, phase: 'pong-during-chunks', seq: e.seq_id, seen: this.serverSeq, pending: [...this.chunks.keys()].join(',') });
      if (e.status === 'unknown') { this.fail(new Error('Codex 会话通道已失效')); return; }
      if (this.serverSeq && e.seq_id > this.serverSeq + 1) throw new Error('Codex 心跳序列有缺口，正在重新同步');
      this.serverSeq = Math.max(this.serverSeq, e.seq_id); return;
    }
    if (e.seq_id <= this.serverSeq) { if (e.type === 'server_message_chunk' && e.segment_id === e.segment_count - 1) this.io.trace?.('connection', { device: this.envId, phase: 'skipped-chunk', seq: e.seq_id, seen: this.serverSeq }); return; }
    let message = e.message;
    if (e.type === 'server_message_chunk') {
      if (e.segment_id % 32 === 0 || e.segment_id === e.segment_count - 1) this.io.trace?.('connection', { device: this.envId, phase: 'chunk', part: e.segment_id, segments: e.segment_count, size: e.message_size_bytes, seq: e.seq_id, seen: this.serverSeq });
      if (!Number.isInteger(e.segment_count) || e.segment_count < 1 || e.segment_count > 4096 || !Number.isInteger(e.segment_id) || e.segment_id < 0 || e.segment_id >= e.segment_count || !Number.isInteger(e.message_size_bytes) || e.message_size_bytes > 64 * 1024 * 1024 || e.message_size_bytes < 1) throw new Error('Codex 消息分段无效或超过 64 MB');
      const entry = this.chunks.get(e.seq_id) || { parts: new Array(e.segment_count).fill(undefined), size: e.message_size_bytes, received: 0 };
      if (entry.parts.length !== e.segment_count || entry.size !== e.message_size_bytes || this.chunks.size > 4) throw new Error('Codex 消息分段不一致');
      if (typeof e.message_chunk_base64 !== 'string' || !e.message_chunk_base64.length) throw new Error('Codex 分段数据无效');
      entry.received += e.message_chunk_base64.length - (entry.parts[e.segment_id]?.length || 0);
      if (entry.received > Math.ceil(entry.size / 3) * 4 + e.segment_count * 4) throw new Error('Codex 分段长度不匹配');
      entry.parts[e.segment_id] = e.message_chunk_base64; this.chunks.set(e.seq_id, entry);
      if (entry.parts.some(x => !x)) return;
      let decoded: string;
      if (this.io.decodeChunks) decoded = this.io.decodeChunks(entry.parts as string[], entry.size);
      else {
        const bytes = new Uint8Array(entry.size); let offset = 0;
        for (const encoded of entry.parts) { const part = toByteArray(encoded!); if (offset + part.length > bytes.length) throw new Error('Codex 分段长度不匹配'); bytes.set(part, offset); offset += part.length; }
        if (offset !== bytes.length) throw new Error('Codex 分段长度不匹配');
        decoded = unutf8(bytes);
      }
      message = JSON.parse(decoded); this.chunks.delete(e.seq_id);
      this.io.trace?.('connection', { device: this.envId, phase: 'assembled', seq: e.seq_id, rpc: String(message.id || ''), method: message.method || '' });
    } else if (e.type !== 'server_message') return;
    if (this.serverSeq && e.seq_id !== this.serverSeq + 1) throw new Error('Codex 消息序列有缺口，正在重新同步');
    this.serverSeq = e.seq_id;
    const pending = message.id != null && this.pending.get(String(message.id));
    if (pending && !message.method) {
      clearTimeout(pending.timer); this.pending.delete(String(message.id));
      if (message.error) pending.reject(Object.assign(new Error(message.error.message || 'Codex 请求失败'), { code: message.error.code })); else pending.resolve(message.result);
    } else for (const listener of this.listeners) listener(message);
  }
  close() { if (this.closed) return; try { this.envelope({ type: 'client_closed' }); } catch {} this.fail(new Error('Codex 连接已关闭'), false); }
  private fail(error: Error, notify = true) {
    if (this.closed) return; this.closed = true; clearInterval(this.ping); this.socket?.close(); this.chunks.clear();
    for (const pending of this.pending.values()) { clearTimeout(pending.timer); pending.reject(error); } this.pending.clear();
    if (notify) { this.onDisconnect?.(error); for (const listener of this.closeListeners) listener(error); } this.closeListeners.clear(); this.listeners.clear();
  }
}
