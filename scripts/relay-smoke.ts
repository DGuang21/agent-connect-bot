// Local end-to-end test: real Go relay + production host/mobile transports,
// with deterministic Agent adapters. Never reads user accounts or runs tools.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createServer } from 'node:net';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomBytes } from 'node:crypto';
import WebSocket from 'ws';
import { RelayHost, type RelayHostState } from '../src/relay/host';
import { RelayMobile, type MobileState } from '../src/relay/mobile';
import { parsePairingLink, type MobileCredentials, type RelaySocket } from '../src/relay/protocol';
import { RelayWorkspace, shareConversations } from '../src/relay/workspace';
import { AgentHub, type HubAdapter } from '../src/core/hub';
import type { ChatAgent } from '../src/core/agent';
import type { Frame, Session, Turn } from '../src/core/kimi';

const waitFor = async (check: () => boolean, label: string) => { const end = Date.now() + 15000; while (!check()) { if (Date.now() > end) throw new Error('Timed out: ' + label); await new Promise(resolve => setTimeout(resolve, 25)); } };
function agent(name: string): ChatAgent & HubAdapter {
  const initial = (id: string): Turn[] => [{ turn_id: 'initial', ordinal: 0, status: 'completed', items: [
    { item_id: 'user', type: 'user_message', text: '查看今天的项目进度，并确认下一步。' },
    { item_id: 'assistant', type: 'assistant_message', text: `${name} 本地联调会话：设备、历史和实时消息已通过 Go 中转连接。\n\n- 查看完整历史\n- 在手机继续对话\n- 在手机处理审批`, provider: name.toLowerCase() },
    { item_id: 'tool', type: 'tool_call', name: '测试工具输出', input_text: 'fixture only', output: '不会执行任何本机命令。', status: 'completed' },
  ] }];
  const sessions: Session[] = [{ id: 'demo', title: name + ' 项目进度', cwd: '/demo/project', updated_at: new Date().toISOString(), last_prompt: '查看项目进度，继续你的工作' }];
  const data = new Map<string, Turn[]>([['demo', initial('demo')]]), listeners = new Map<string, (frame: Frame) => void>();
  const emit = (id: string, frame: Frame) => listeners.get(id)?.({ session_id: id, ...frame });
  return shareConversations({
    restore: async () => true, devices: async () => ({ devices: [{ device_id: 'demo-mac', alias: name + ' · 测试 Mac', status: 'online', pairing: 'paired' as const }] }),
    sessions: async () => ({ items: sessions, has_more: false }),
    createSession: async (_device, cwd) => { const id = randomBytes(8).toString('hex'), s = { id, title: '手机新建的对话', cwd, updated_at: new Date().toISOString() }; sessions.push(s); data.set(id, []); return s; },
    watch: (_device, id, frame, status) => { listeners.set(id!, frame); status('已连接'); emit(id!, { type: 'turns', agent_id: 'main', turns: data.get(id!) || [], has_more: true }); emit(id!, { type: 'interaction', interaction_id: 'demo-approval', kind: 'approval', status: 'pending', request: { tool_name: '测试审批', action: '这是联调数据，不会执行命令。' } }); return () => { listeners.delete(id!); }; },
    send: async (_device, id, text, messageId) => {
      const turns = data.get(id)!; if (turns.some(t => t.turn_id === messageId)) return;
      const turn: Turn = { turn_id: messageId, ordinal: turns.length, status: 'running', items: [{ item_id: 'user-' + messageId, type: 'user_message', text }] };
      turns.push(turn); emit(id, { type: 'turn.started', turn });
      const item = { item_id: 'reply-' + messageId, type: 'assistant_message', text: '', provider: name.toLowerCase() };
      turn.items.push(item); emit(id, { type: 'item.started', turn_id: messageId, item });
      await new Promise(resolve => setTimeout(resolve, 100)); item.text = '手机收发正常：' + text;
      emit(id, { type: 'item.delta', turn_id: messageId, item_id: item.item_id, field: 'text', delta: item.text });
      turn.status = 'completed'; emit(id, { type: 'turn.ended', turn });
    },
    older: async () => ({ turns: [{ turn_id: 'older', ordinal: -1, items: [{ item_id: 'older-message', type: 'assistant_message', text: '更早的历史内容已加载。' }] }], has_more: false }),
    abort: async () => {}, answer: async () => {},
  });
}
const port = await new Promise<number>(resolve => { const probe = createServer().listen(0, '127.0.0.1', () => { const port = (probe.address() as { port: number }).port; probe.close(() => resolve(port)); }); });
const external = process.env.RELAY_SMOKE_SERVER;
// Preview is an explicitly retained test connection, separate from disposable smoke tests.
const preview = process.argv.includes('--preview');
if (preview && !external) throw new Error('Preview requires the deployed relay so pairing survives restarts');
const previewFile = 'build/relay-preview-host.private.json';
const server = external || `http://127.0.0.1:${port}`, directory = await mkdtemp(join(tmpdir(), 'agent-relay-'));
const key = external ? JSON.parse(await readFile(process.env.RELAY_SMOKE_KEY_FILE!, 'utf8')).registrationKey : randomBytes(32).toString('base64url');
if (external && !external.startsWith('https://')) throw new Error('Deployed smoke tests require HTTPS');
const processRelay = external ? undefined : spawn('build/agent-connect-relay', [], { env: { ...process.env, RELAY_LISTEN: `127.0.0.1:${port}`, RELAY_STATE_FILE: join(directory, 'relay.json'), RELAY_REGISTRATION_KEY: key }, stdio: ['ignore', 'ignore', 'pipe'] });
let processError = ''; processRelay?.stderr.on('data', d => { processError += d.toString(); });
const request = async (url: string, options?: any) => { if (preview && url.endsWith('/v1/hosts')) options = { ...options, body: JSON.stringify({ name: '原生 UI 测试 Mac（演示）' }) }; const response = await fetch(url, options); return { status: response.status, text: await response.text() }; };
const socket = (url: string) => new WebSocket(url) as unknown as RelaySocket;
let saved: any = null, hostState: RelayHostState | undefined, workspace: RelayWorkspace, mobile: RelayMobile | undefined, second: RelayMobile | undefined;
if (preview) { saved = JSON.parse(await readFile(previewFile, 'utf8').catch(() => 'null')); if (saved && saved.server !== server) throw new Error('Preview server changed; use the original server to preserve pairing'); }
const clients = { codex: agent('Codex'), kimi: agent('Kimi') };
const hub = new AgentHub(clients, snapshot => workspace?.snapshot(snapshot));
const host = new RelayHost({ load: async () => saved, save: async value => { saved = value; if (preview) await writeFile(previewFile, JSON.stringify(value), { mode: 0o600 }); }, request, socket, changed: value => { hostState = value; },
  join: peer => workspace.join(peer), leave: peer => workspace.leave(peer), command: (peer, method, params) => workspace.command(peer, method, params),
});
workspace = new RelayWorkspace(hub, provider => clients[provider as keyof typeof clients], (peer, event, data) => host.event(event, data, peer));
const cleanup = async () => {
  mobile?.stop(); second?.stop(); host.shutdown();
  if (saved && !preview) { const response = await fetch(server + '/v1/hosts/' + saved.hostId, { method: 'DELETE', headers: { Authorization: `Bearer ${saved.token}` } }); assert.equal(response.status, 204, 'retire disposable test host'); }
  processRelay?.kill('SIGTERM'); await rm(directory, { recursive: true, force: true });
};
try {
  for (let attempt = 0; attempt < 100; attempt++) { try { if ((await fetch(server + '/healthz')).ok) break; } catch { /* server starting */ } if (attempt === 99) throw new Error(processError); await new Promise(resolve => setTimeout(resolve, 50)); }
  await hub.restore(); await hub.refresh();
  if (preview && saved) await host.restore(); else await host.configure(server, key, true);
  await waitFor(() => !!hostState?.connected, 'host registration');
  if (!preview) {
  const pair = async (): Promise<MobileCredentials> => {
    host.pair(); await waitFor(() => !!hostState?.qr, 'pairing QR'); const { ticket } = parsePairingLink(hostState!.qr, true);
    const response = await fetch(server + '/v1/pair', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ ticket, name: 'Smoke phone' }) }); assert.equal(response.status, 200);
    const credentials = { ...await response.json(), server }; await waitFor(() => !hostState?.qr, 'one-time QR cleared'); return credentials;
  };
  const credentials = await pair(); let state: MobileState | undefined;
  mobile = new RelayMobile(credentials, socket, value => { state = value; }, () => { throw new Error('Unexpected revocation'); }); mobile.start();
  await waitFor(() => state?.snapshot.sessions.length === 2, 'all providers and sessions');
  const original = state!.snapshot.sessions[0]; await mobile.select(original.id); await waitFor(() => state?.conversation.turns.length === 1 && state.chatStatus === '已连接', 'full conversation');
  await mobile.request('send', { key: original.id, text: 'RELAY_LOCAL_OK 中文消息', messageId: 'smoke-id' });
  await waitFor(() => !!state?.conversation.turns.some(t => t.items.some(i => i.text?.includes('手机收发正常：RELAY_LOCAL_OK'))), 'streamed reply');
  await mobile.request('older', { key: original.id }); await waitFor(() => state?.conversation.turns[0].turn_id === 'older', 'older history');
  await mobile.request('answer', { key: original.id, interaction: 'demo-approval', body: { decision: 'approved' } }); await waitFor(() => state?.conversation.interactions.length === 0, 'approval resolved');
  await assert.rejects(mobile.request('load', { provider: 'codex' }), /不支持/);
  const created = await mobile.request('create', { deviceId: original.deviceId, cwd: '/demo/new-project' }); assert.ok(created.id);
  const secondCredentials = await pair(); let secondState: MobileState | undefined, revoked = false;
  second = new RelayMobile(secondCredentials, socket, value => { secondState = value; }, () => { revoked = true; }); second.start();
  await waitFor(() => !!secondState?.online, 'second phone'); await second.select(created.id); await waitFor(() => secondState?.chatStatus === '已连接', 'second independent selection'); assert.equal(state?.key, original.id);
  host.revoke(secondCredentials.deviceId); await waitFor(() => revoked, 'immediate revocation');
  await host.disable(); await waitFor(() => !state?.online, 'host offline'); await assert.rejects(mobile.request('send', {}), /恢复连接/);
  await host.configure(server, '', true); await waitFor(() => !!state?.online && state?.chatStatus === '已连接', 'host reconnect and selection recovery');
  console.log('PASS: Go relay + host/mobile pairing, devices, history, streaming, send, create, approval, isolated selection, revoke, reconnect.');
  }
  if (process.argv.includes('--serve') || preview) {
    const writeLink = async () => { host.pair(); await waitFor(() => !!hostState?.qr, 'UI pairing link'); await writeFile('build/relay-ui-link.private.json', JSON.stringify({ url: hostState!.qr, server }), { mode: 0o600 }); };
    await writeLink(); process.on('SIGUSR1', () => { void writeLink(); }); console.log('Fixture relay is running. Native simulator pairing link: build/relay-ui-link.private.json');
    await new Promise<void>(resolve => { process.once('SIGINT', resolve); process.once('SIGTERM', resolve); });
  }
} finally { await cleanup(); }
