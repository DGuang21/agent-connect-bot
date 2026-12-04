import type { Socket } from '../core/kimi';
declare global {
  var nativeRequest: (id: number, kind: string, input: string) => void;
  var nativeEvent: (kind: string, data: string) => void;
  var nativeTimer: (id: number, milliseconds: number, repeat: boolean) => void;
  var nativeClearTimer: (id: number) => void;
  var nativeUUID: () => string;
  var nativeRandom: () => string;
  var nativeDecodeChunks: (chunks: string[], size: number) => string | null;
  var nativeParseURL: (value: string) => string;
}
let serial = 0;
const pending = new Map<number, { resolve(v: any): void; reject(e: Error): void }>();
export function native<T = any>(kind: string, input: any = {}): Promise<T> {
  return new Promise((resolve, reject) => { const id = ++serial; pending.set(id, { resolve, reject }); nativeRequest(id, kind, JSON.stringify(input)); });
}
export function emit(kind: string, value: any) { nativeEvent(kind, JSON.stringify(value)); }
const timers = new Map<number, { fn: () => void; repeat: boolean }>();
const sockets = new Map<string, Socket>();
class SearchParams {
  private pairs: [string, string][];
  constructor(input: string | Record<string, string> = '') {
    this.pairs = typeof input === 'string' ? input.replace(/^\?/, '').split('&').filter(Boolean).map(part => { const split = part.indexOf('='); const decode = (v: string) => decodeURIComponent(v.replace(/\+/g, ' ')); return [decode(split < 0 ? part : part.slice(0, split)), decode(split < 0 ? '' : part.slice(split + 1))]; }) : Object.entries(input);
  }
  get(key: string) { return this.pairs.find(p => p[0] === key)?.[1] ?? null; }
  has(key: string) { return this.pairs.some(p => p[0] === key); }
  toString() { return this.pairs.map(p => p.map(encodeURIComponent).join('=')).join('&'); }
}
class NativeURL {
  href!: string; protocol!: string; hostname!: string; origin!: string; pathname!: string; search!: string;
  searchParams: SearchParams;
  constructor(value: string) { Object.assign(this, JSON.parse(nativeParseURL(value))); this.searchParams = new SearchParams(this.search); }
}
Object.assign(globalThis, {
  URL: NativeURL, URLSearchParams: SearchParams,
  setTimeout: (fn: () => void, ms = 0) => { const id = ++serial; timers.set(id, { fn, repeat: false }); nativeTimer(id, ms, false); return id; },
  setInterval: (fn: () => void, ms = 0) => { const id = ++serial; timers.set(id, { fn, repeat: true }); nativeTimer(id, ms, true); return id; },
  clearTimeout: (id: number) => { timers.delete(id); nativeClearTimer(id); },
  clearInterval: (id: number) => { timers.delete(id); nativeClearTimer(id); },
  __nativeComplete: (id: number, value: string, error: string) => { const p = pending.get(id); if (!p) return; pending.delete(id); if (error) p.reject(new Error(error)); else p.resolve(JSON.parse(value)); },
  __nativeTick: (id: number) => { const timer = timers.get(id); if (timer) { if (!timer.repeat) timers.delete(id); timer.fn(); } },
  __nativeSocket: (id: string, type: string, data: string) => {
    const socket = sockets.get(id); if (!socket) return;
    if (type === 'open') socket.onopen?.();
    if (type === 'message') socket.onmessage?.({ data });
    if (type === 'error') socket.onerror?.();
    if (type === 'close') { sockets.delete(id); socket.onclose?.(); }
  },
});
const qoderStreams = new Map<string, { onEvent(chunk: string): void; onClose(message: string): void; onOpen(): void }>();
Object.assign(globalThis, { __nativeQoderStream: (id: string, type: string, text: string) => {
  const stream = qoderStreams.get(id); if (!stream) return;
  if (type === 'open') stream.onOpen();
  else if (type === 'chunk') stream.onEvent(text);
  else { qoderStreams.delete(id); stream.onClose(text); }
} });
/** Server-sent events from the Qoder web API, read natively and delivered as raw text. */
export function qoderStream(path: string, deviceId: string | undefined, onEvent: (chunk: string) => void, onClose: (message: string) => void, onOpen: () => void): { close(): void } {
  const id = nativeUUID(); qoderStreams.set(id, { onEvent, onClose, onOpen });
  void native('qoderStreamOpen', { id, path, ...(deviceId ? { deviceId } : {}) }).catch(error => { qoderStreams.delete(id); onClose(error instanceof Error ? error.message : '连接失败'); });
  return { close() { if (!qoderStreams.delete(id)) return; void native('qoderStreamClose', { id }).catch(() => {}); } };
}
export function socket(url: string, headers: Record<string, string>, relay = false): Socket {
  const id = nativeUUID();
  const value: Socket = { onopen: null, onmessage: null, onerror: null, onclose: null,
    send: data => { void native('socketSend', { id, data }).catch(() => value.onerror?.()); },
    close: () => { sockets.delete(id); void native('socketClose', { id }); },
  };
  sockets.set(id, value); void native(relay ? 'relaySocketOpen' : 'socketOpen', { id, url, headers }).catch(() => value.onerror?.()); return value;
}
