import { test } from 'node:test';
import assert from 'node:assert/strict';
import { RelayMobile, type MobileState } from '../src/relay/mobile';
import { sessionRows, transcriptRows, toolInput, markdownBlocks, promptText } from '../src/mobile/presentation';
import { emptyConversation } from '../src/core/kimi';
import type { RelaySocket } from '../src/relay/protocol';
import type { HubSnapshot } from '../src/core/hub';
const snapshot = (ids = ['a','b']): HubSnapshot => ({ accounts: [], devices: [], sessions: ids.map(id => ({ id, title: id, remoteId: id, provider: 'kimi', deviceId: id, cwd: '/project', updatedAt: '2026-11-28T00:00:00Z', isRunning: false, needsAttention: false, cached: false, preview: '' })), hasMore: false, refreshing: false });
const chat = (text: string) => ({ ...emptyConversation(), turns: [{ turn_id: 't', ordinal: 0, items: [{ item_id: 'm', type: 'assistant_message', text }] }] });
function fixture() {
  let state: MobileState, revoked = false; const sent: any[] = [];
  const socket: RelaySocket = { send: data => sent.push(JSON.parse(data)), close() {}, onclose: null, onopen: null, onmessage: null, onerror: null };
  const client = new RelayMobile({ server: 'https://relay.example', hostId: 'h', deviceId: 'p', token: 't', hostName: 'Mac' }, () => socket, value => state = value, () => revoked = true);
  const frame = (data: any) => socket.onmessage!({ data: JSON.stringify(data) });
  const reply = (method: string, result: any = null) => { const call = sent.filter(v => v.method === method).at(-1); assert.ok(call); frame({ type: 'response', id: call.id, result }); };
  client.start(); socket.onopen!(); frame({ type: 'ready', online: true });
  return { client, sent, frame, reply, state: () => state!, revoked: () => revoked };
}
test('mobile renders only the current client payload without conversation caching or content rewriting', async () => {
  const f = fixture(); try {
    f.reply('snapshot', snapshot()); await Promise.resolve();
    let pending = f.client.select('a'); f.reply('select'); await pending;
    const raw = { ...chat('  /goal raw\n<system-reminder>retain</system-reminder>  '), model: 'vendor-alias', usage: { custom: 17 }, goal: { objective: 'client goal' } };
    f.frame({ type: 'event', event: 'chat', data: { key: 'a', status: '已连接', conversation: raw } });
    assert.deepEqual(f.state().conversation, raw);
    pending = f.client.select('b'); f.reply('select'); await pending;
    pending = f.client.select('a'); assert.deepEqual(f.state().conversation, emptyConversation()); f.reply('select'); await pending;
    f.frame({ type: 'event', event: 'chat', data: { key: 'a', status: '已连接', conversation: raw } });
    f.frame({ type: 'event', event: 'chat', data: { key: 'a', status: '正在连接', conversation: emptyConversation() } });
    assert.deepEqual(f.state().conversation, emptyConversation());
    f.frame({ type: 'event', event: 'chat', data: { key: 'a', status: '已连接', conversation: emptyConversation() } });
    const count = f.sent.length; await f.client.select('a'); assert.equal(f.sent.length, count);
    const params = { key: 'a', text: '  /goal exact text\n', messageId: 'id' };
    pending = f.client.request('send', params); assert.deepEqual(f.sent.at(-1).params, params); f.reply('send'); await pending;
  } finally { f.client.stop(); }
});
test('a late snapshot response cannot overwrite a newer pushed snapshot', async () => {
  const f = fixture(); try { f.frame({ type: 'event', event: 'snapshot', data: snapshot(['new']) }); f.reply('snapshot', snapshot(['old'])); await Promise.resolve(); assert.equal(f.state().snapshot.sessions[0].id, 'new'); } finally { f.client.stop(); }
});
test('host disconnect clears all remote content and approvals, ignores late events and disables operations', async () => {
  const f = fixture(); try {
    f.reply('snapshot', snapshot()); await Promise.resolve(); const selected = f.client.select('a'); f.reply('select'); await selected;
    const c = { ...chat('live'), interactions: [{ interaction_id: 'approval' }] };
    f.frame({ type: 'event', event: 'chat', data: { key: 'a', status: '已连接', conversation: c } });
    f.frame({ type: 'event', event: 'chat', data: { key: 'b', status: '已连接', conversation: chat('wrong') } }); assert.equal(f.state().conversation.turns[0].items[0].text, 'live');
    f.frame({ type: 'host', online: false }); assert.equal(f.state().conversation.interactions.length, 0); assert.equal(f.state().conversation.turns.length, 0); assert.equal(f.state().snapshot.sessions.length, 0);
    f.frame({ type: 'event', event: 'chat', data: { key: 'a', status: '已连接', conversation: c } });
    f.frame({ type: 'event', event: 'snapshot', data: snapshot() });
    assert.equal(f.state().conversation.turns.length, 0); assert.equal(f.state().snapshot.sessions.length, 0);
    await assert.rejects(f.client.request('send'), /恢复/);
    f.frame({ type: 'unauthorized' }); assert.equal(f.revoked(), true); assert.equal(f.state().conversation.turns.length, 0);
  } finally { f.client.stop(); }
});
test('mobile groups projects by device and supports pinned rows without duplicating conversations', () => {
  const data = snapshot(); const rows = sessionRows(data, '', 'all', false, 'project', ['b']);
  assert.deepEqual(rows.filter(row => row.session).map(row => row.id), ['b','a']);
  assert.equal(sessionRows(data, '', 'all', false, 'project', []).filter(row => !row.session).length, 2);
  assert.equal(sessionRows(data, '', 'all', true, 'merged', []).length, 0);
});
test('local agents share one device section while unrelated remote devices stay separate', () => {
  const data = snapshot(['a', 'b', 'c']);
  data.devices = data.sessions.map((s, i) => ({ id: s.deviceId, provider: s.provider, remoteId: i < 2 ? 'localhost' : 'remote', name: i < 2 ? '本机 · Kimi Code' : 'Kimi · Remote Mac', status: 'online', access: 'ready', loading: false }));
  const rows = sessionRows(data, '', 'all', false, 'device', []);
  assert.deepEqual(rows.filter(row => !row.session).map(row => row.title), ['本机', 'Remote Mac']);
  assert.equal(rows.filter(row => row.session).length, 3);
});
test('mobile transcript preserves reply/tool order and all unphased or interrupted replies', () => {
  const c = emptyConversation(); c.turns = [{ turn_id: 't', ordinal: 0, status: 'running', items: [{ item_id: 'u', type: 'user_message' }, { item_id: 'r', type: 'assistant_message', phase: 'commentary' }, { item_id: 't1', type: 'tool_call' }, { item_id: 't2', type: 'tool_call' }, { item_id: 'r2', type: 'assistant_message' }, { item_id: 't3', type: 'tool_call' }] }];
  const rows = transcriptRows(c); assert.deepEqual(rows.map(row => row.kind), ['user','reply','activity','reply','activity']); assert.equal(rows.flatMap(row => row.items).length, 6); assert.equal(rows.at(-1)?.running, true);
});
test('tool arguments and incomplete Markdown fences remain readable without treating embedded content as instructions', () => {
  assert.equal(toolInput({ item_id: 'a', type: 'tool_call', input: { command: 'pwd' }, input_text: 'partial' }), '{\n  "command": "pwd"\n}');
  assert.deepEqual(markdownBlocks('Answer\n```ts\nlet a = 1;'), [{ type: 'text', text: 'Answer' }, { type: 'code', language: 'ts', text: 'let a = 1;' }]);
  assert.equal(promptText('hello<agent_connect_dispatch_context>hidden</agent_connect_dispatch_context>'), 'hello<agent_connect_dispatch_context>hidden</agent_connect_dispatch_context>');
});

test('transport loss discards the client view and rejects an outstanding write without replay', async () => {
  const f = fixture(); try {
    f.reply('snapshot', snapshot()); await Promise.resolve();
    const selected = f.client.select('a'); f.reply('select'); await selected;
    f.frame({ type: 'event', event: 'chat', data: { key: 'a', status: '已连接', conversation: chat('not available offline') } });
    const pending = f.client.request('send', { key: 'a', text: 'once', messageId: 'once' });
    f.client.stop(); await assert.rejects(pending, /关闭/);
    assert.equal(f.state().connected, false); assert.equal(f.state().online, false);
    assert.deepEqual(f.state().conversation, emptyConversation()); assert.equal(f.state().snapshot.sessions.length, 0);
    f.client.start();
    assert.equal(f.sent.filter(v => v.method === 'send').length, 1);
  } finally { f.client.stop(); }
});
