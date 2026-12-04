import { test } from 'node:test';
import assert from 'node:assert/strict';
import { AgentHub, type HubAdapter } from '../src/core/hub';
import type { ChatAgent } from '../src/core/agent';
import { RelayWorkspace, shareConversations } from '../src/relay/workspace';
import { parsePairingLink, pairingLink, relayServer, RelayTransport, type RelaySocket } from '../src/relay/protocol';
import type { Frame } from '../src/core/kimi';

function fixture() {
  let subscriptions = 0, closed = 0, pages = 0, sent = 0;
  const streams = new Map<string, (frame: Frame) => void>();
  const agent: ChatAgent & HubAdapter = {
    restore: async () => true, devices: async () => ({ devices: [{ device_id: 'mac', alias: 'Mac', status: 'online' }] }),
    sessions: async () => ({ items: ['a', 'b'].map(id => ({ id, title: id, updated_at: '2026-11-27T00:00:00Z', cwd: '/project' })), has_more: false }),
    createSession: async () => ({ id: 'created', title: 'new', updated_at: '2026-11-27T00:00:00Z' }),
    send: async () => { sent++; }, abort: async () => {}, answer: async () => {},
    older: async () => { pages++; return { turns: [{ turn_id: 'old', ordinal: -1, items: [] }], has_more: false }; },
    watch: (_device, session, frame, status) => { subscriptions++; streams.set(session!, frame); status('已连接'); frame({ type: 'turns', session_id: session, agent_id: 'main', turns: [{ turn_id: 'turn', ordinal: 0, items: [{ item_id: session, type: 'assistant_message', text: session }] }], has_more: true }); return () => { closed++; streams.delete(session!); }; },
  };
  shareConversations(agent);
  const events: { peer: string; event: string; data: any }[] = [];
  let workspace: RelayWorkspace;
  const hub = new AgentHub({ kimi: agent }, snapshot => workspace?.snapshot(snapshot));
  workspace = new RelayWorkspace(hub, () => agent, (peer, event, data) => events.push({ peer, event, data }));
  return { agent, hub, workspace, events, streams, counts: () => ({ subscriptions, closed, pages, sent }) };
}

test('Pairing links carry only a ticket and every client uses the fixed relay server', () => {
  const ticket = 'x'.repeat(43);
  assert.equal(relayServer(), 'https://agent-connect-api.lixapi.cn');
  assert.deepEqual(parsePairingLink(pairingLink(ticket)), { ticket });
  assert.deepEqual(parsePairingLink(`agent-connect://connect?server=${encodeURIComponent('https://agent-connect-api.lixapi.cn')}&ticket=${ticket}`), { ticket });
  assert.throws(() => parsePairingLink(`agent-connect://connect?server=${encodeURIComponent('https://evil.example')}&ticket=${ticket}`), /未知服务器/);
  assert.throws(() => parsePairingLink('https://evil.example/connect?ticket=' + ticket));
  assert.throws(() => parsePairingLink('agent-connect://connect?ticket=short'));
});

test('Phones select independently, share a desktop subscription and cannot invoke privileged RPC', async () => {
  const f = fixture(); await f.hub.restore(); await f.hub.refresh(); const [a, b] = f.hub.snapshot().sessions;
  const desktop = f.agent.watch('mac', 'a', () => {}, () => {});
  f.workspace.join('phone1'); f.workspace.join('phone2');
  await f.workspace.command('phone1', 'select', { key: a.id }); await f.workspace.command('phone2', 'select', { key: b.id });
  assert.equal(f.counts().subscriptions, 2);
  await new Promise(resolve => setTimeout(resolve, 100));
  assert.equal(f.events.filter(e => e.peer === 'phone1' && e.event === 'chat').at(-1)!.data.key, a.id);
  assert.equal(f.events.filter(e => e.peer === 'phone2' && e.event === 'chat').at(-1)!.data.key, b.id);
  await assert.rejects(f.workspace.command('phone1', 'send', { key: b.id, text: 'x', messageId: '1' }), /先打开/);
  for (const method of ['load', 'desktopLogin', 'verify', 'pair', 'saveSettings', 'aiTool', 'processStart', 'relayConfigure']) await assert.rejects(f.workspace.command('phone1', method, {}), /不支持/);
  await f.workspace.command('phone1', 'send', { key: a.id, text: 'hello', messageId: '1' }); assert.equal(f.counts().sent, 1);
  f.workspace.leave('phone1'); assert.equal(f.counts().closed, 0); desktop(); assert.equal(f.counts().closed, 1); f.workspace.leave('phone2');
});

test('Readers share older pages and resolved approvals without resetting history or duplicating provider writes', async () => {
  const f = fixture(); await f.hub.restore(); await f.hub.refresh(); const a = f.hub.snapshot().sessions[0];
  const desktopFrames: Frame[] = [], stop = f.agent.watch('mac', 'a', v => desktopFrames.push(v), () => {});
  f.workspace.join('one'); f.workspace.join('two'); await f.workspace.command('one', 'select', { key: a.id }); await f.workspace.command('two', 'select', { key: a.id });
  f.streams.get('a')!({ type: 'interaction', session_id: 'a', status: 'pending', kind: 'approval', interaction_id: 'approval', request: {} });
  await f.workspace.command('one', 'answer', { key: a.id, interaction: 'approval', body: { decision: 'approved' } });
  assert.ok(desktopFrames.some(v => v.type === 'interaction' && v.status === 'resolved'));
  await assert.rejects(f.workspace.command('two', 'answer', { key: a.id, interaction: 'approval', body: { decision: 'approved' } }), /失效/);
  await Promise.all([f.workspace.command('one', 'older', { key: a.id }), f.workspace.command('two', 'older', { key: a.id }), f.agent.older('mac', 'a', 'main', 0)]);
  assert.equal(f.counts().pages, 1); assert.equal(f.counts().subscriptions, 1);
  f.workspace.leave('one'); f.workspace.leave('two'); stop();
});

test('Removing an account terminates phone subscriptions and prevents further sends', async () => {
  const f = fixture(); await f.hub.restore(); await f.hub.refresh(); const a = f.hub.snapshot().sessions[0]; f.workspace.join('phone'); await f.workspace.command('phone', 'select', { key: a.id });
  f.hub.forget('kimi'); assert.equal(f.counts().closed, 1); await assert.rejects(f.workspace.command('phone', 'send', { key: a.id, text: 'x', messageId: 'id' }));
  f.workspace.leave('phone'); await assert.rejects(f.workspace.command('phone', 'snapshot', {}), /失效/);
});

test('A lost transport rejects pending writes and does not silently replay them', async () => {
  const sent: string[] = [];
  const socket: RelaySocket = { onopen: null, onmessage: null, onclose: null, onerror: null, send: value => { sent.push(value); }, close: () => {} };
  const transport = new RelayTransport({ server: 'https://relay.example.com', auth: { role: 'mobile' }, socket: () => socket, message: () => {}, status: () => {}, unauthorized: () => {} });
  transport.start(); socket.onopen!(); socket.onmessage!({ data: '{"type":"ready"}' });
  const write = transport.request('send', { text: 'never replay' }); socket.onclose!();
  await assert.rejects(write, /结果可能尚未返回/); transport.stop();
  assert.equal(sent.filter(s => JSON.parse(s).method === 'send').length, 1);
});
