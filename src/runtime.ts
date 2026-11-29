import * as SecureStore from 'expo-secure-store';
import * as Crypto from 'expo-crypto';
import { requireOptionalNativeModule } from 'expo';
import { fromByteArray } from 'base64-js';
import type { CodexIO } from './core/codex';
import { Platform } from 'react-native';
import type { Runtime, Tokens, Socket } from './core/kimi';

declare global { interface Window { agentConnect?: {
  trace(event: string, data: Record<string, string | number | boolean>): void;
  readDesktopLogin: NonNullable<CodexIO['readDesktopLogin']>; codexLoad: CodexIO['load']; codexSave: CodexIO['save'];
  key(operation: string, id?: string, payload?: string): Promise<any>;
  authorize: CodexIO['authorize']; cancelAuthorization(): Promise<void>;
  request: Runtime['request']; load: Runtime['load']; save: Runtime['save'];
  socketOpen(id: string, url: string, token: string | Record<string, string>): void; socketSend(id: string, data: string): void; socketClose(id: string): void;
  onSocket(listener: (event: { id: string; type: string; data?: string }) => void): () => void;
} } }
const key = 'agent-connect.kimi';
const desktop = () => typeof window !== 'undefined' ? window.agentConnect : undefined;
export const runtime: Runtime = {
  uuid: () => Crypto.randomUUID(),
  async request(url, options) {
    if (desktop()) return desktop()!.request(url, options);
    const controller = new AbortController(); const timer = setTimeout(() => controller.abort(), 30000);
    try { const res = await fetch(url, { ...options, signal: controller.signal }); return { status: res.status, text: await res.text() }; }
    finally { clearTimeout(timer); }
  },
  async load() {
    if (desktop()) return desktop()!.load();
    if (Platform.OS === 'web') return null;
    const raw = await SecureStore.getItemAsync(key); return raw ? JSON.parse(raw) as Tokens : null;
  },
  async save(tokens) {
    if (desktop()) return desktop()!.save(tokens);
    if (Platform.OS === 'web') throw new Error('请在 macOS 客户端或 iPhone 中登录');
    if (tokens) await SecureStore.setItemAsync(key, JSON.stringify(tokens), { keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY });
    else await SecureStore.deleteItemAsync(key);
  },
  socket(url, token) {
    const api = desktop();
    if (!api) return new (WebSocket as any)(url, [], { headers: { Authorization: `Bearer ${token}` } }) as Socket;
    const id = Crypto.randomUUID();
    const socket: Socket = { onopen: null, onmessage: null, onclose: null, onerror: null,
      send: data => api.socketSend(id, data), close: () => { unsubscribe(); api.socketClose(id); } };
    const unsubscribe = api.onSocket(event => {
      if (event.id !== id) return;
      if (event.type === 'open') socket.onopen?.();
      if (event.type === 'message') socket.onmessage?.({ data: event.data! });
      if (event.type === 'error') socket.onerror?.();
      if (event.type === 'close') { unsubscribe(); socket.onclose?.(); }
    });
    api.socketOpen(id, url, token); return socket;
  },
};

const nativeDevice = requireOptionalNativeModule('AgentDevice');
function native() { if (!nativeDevice) throw new Error('请安装 Agent Connect 完整版以启用设备验证'); return nativeDevice; }
const url64 = (value: string) => value.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
export const codexRuntime: CodexIO = {
  trace: (event, data) => desktop()?.trace(event, data),
  ...(desktop() ? { readDesktopLogin: () => desktop()!.readDesktopLogin() } : {}),
  request: runtime.request, uuid: runtime.uuid,
  randomSecret: () => url64(fromByteArray(Crypto.getRandomBytes(32))),
  sha256: async text => url64(await Crypto.digestStringAsync(Crypto.CryptoDigestAlgorithm.SHA256, text, { encoding: Crypto.CryptoEncoding.BASE64 })),
  async load() {
    if (desktop()) return desktop()!.codexLoad();
    if (Platform.OS === 'web') return null;
    const raw = await SecureStore.getItemAsync('agent-connect.codex'); return raw ? JSON.parse(raw) : null;
  },
  async save(value) {
    if (desktop()) return desktop()!.codexSave(value);
    if (Platform.OS === 'web') throw new Error('请在 macOS 客户端或 iPhone 中登录');
    if (value) await SecureStore.setItemAsync('agent-connect.codex', JSON.stringify(value), { keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY });
    else await SecureStore.deleteItemAsync('agent-connect.codex');
  },
  createKey: () => desktop()?.key('create') ?? native().createKey(),
  getKey: id => desktop()?.key('get', id) ?? native().getKey(id),
  deleteKey: id => desktop()?.key('delete', id) ?? native().deleteKey(id),
  sign: (id, payload) => desktop()?.key('sign', id, payload) ?? native().sign(id, payload),
  authorize: (url, state) => desktop()?.authorize(url, state) ?? native().authorize(url, state),
  socket(url, headers) {
    const api = desktop();
    if (!api) return new (WebSocket as any)(url, [], { headers }) as Socket;
    const id = runtime.uuid();
    const socket: Socket = { onopen: null, onmessage: null, onclose: null, onerror: null,
      send: data => api.socketSend(id, data), close: () => { unsubscribe(); api.socketClose(id); } };
    const unsubscribe = api.onSocket(event => {
      if (event.id !== id) return;
      if (event.type === 'open') socket.onopen?.();
      if (event.type === 'message') socket.onmessage?.({ data: event.data! });
      if (event.type === 'error') socket.onerror?.();
      if (event.type === 'close') { unsubscribe(); socket.onclose?.(); }
    });
    api.socketOpen(id, url, headers); return socket;
  },
};
export async function cancelCodexAuthorization() { if (desktop()) await desktop()!.cancelAuthorization(); else await native().cancelAuthorization(); }
