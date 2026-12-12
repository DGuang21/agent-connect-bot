import { test } from 'node:test';
import assert from 'node:assert/strict';
import { RelayMobile, type MobileState } from '../src/relay/mobile';
import { fileReference, previewImageType, activitySummary, agentBrand, agentName, deviceName, sessionSections, transcriptRows, toolInput, markdownBlocks, promptText, userBubble, userMessage } from '../src/mobile/presentation';
import { emptyConversation, type Conversation } from '../src/core/kimi';
import { ChatSync, SnapshotSync } from '../src/relay/sync';
import type { RelaySocket } from '../src/relay/protocol';
import type { HubSnapshot } from '../src/core/hub';
const snapshot = (ids = ['a','b']): HubSnapshot => ({ accounts: [], devices: [], sessions: ids.map(id => ({ id, title: id, remoteId: id, provider: 'kimi', deviceId: id, cwd: '/project', updatedAt: '2026-11-28T00:00:00Z', isRunning: false, needsAttention: false, cached: false, preview: '' })), hasMore: false, refreshing: false });
const chat = (text: string) => ({ ...emptyConversation(), turns: [{ turn_id: 't', ordinal: 0, items: [{ item_id: 'm', type: 'assistant_message', text }] }] });
function fixture() {
  let state: MobileState, revoked = false; const sent: any[] = [];
  const socket: RelaySocket = { send: data => sent.push(JSON.parse(data)), close() {}, onclose: null, onopen: null, onmessage: null, onerror: null };
  const client = new RelayMobile({ server: 'https://relay.example', hostId: 'h', deviceId: 'p', token: 't', hostName: 'Mac' }, () => socket, value => state = value, () => revoked = true);
  const frame = (data: any) => socket.onmessage!({ data: JSON.stringify(data) });
  const reply = (method: string, result: any = null, error?: string) => { const call = sent.filter(v => v.method === method).at(-1); assert.ok(call); frame({ type: 'response', id: call.id, result, error }); };
  client.start(); socket.onopen!(); frame({ type: 'ready', online: true });
  return { client, sent, frame, reply, state: () => state!, revoked: () => revoked };
}
test('mobile file links handle escaped Unicode, percent signs, and Codex images without MIME types', () => {
  assert.equal(fileReference('sandbox:/project/%E7%A4%BA%E4%BE%8B%20A.png#L8'), 'sandbox:/project/示例 A.png#L8');
  assert.equal(fileReference('100% done.md'), '100% done.md');
  assert.equal(previewImageType('/project/示例 A.PNG'), 'image/png');
  assert.equal(previewImageType('/project/photo.jpg', 'application/octet-stream'), 'image/jpeg');
  assert.equal(previewImageType('/project/note.png', 'text/plain'), '');
  assert.equal(previewImageType('/project/example.svg', 'image/svg+xml'), '');
});

test('mobile groups local and remote Codex together while retaining device targets and clear question history', () => {
  const s = snapshot(['a', 'b', 'c']);
  s.sessions[0].provider = 'codex';
  s.sessions[1].provider = 'codex-local';
  const groups = sessionSections(s, { scope: 'all', running: false, unread: false, search: '' }, 'agent');
  assert.deepEqual(groups.map(g => g.title), ['Codex', 'Kimi Code']);
  assert.deepEqual(groups[0].data.map(r => r.deviceId), ['a', 'b']);
  const text = '<send_user_message_question_reply>[{"question":"要继续吗","answer":"继续"},{"question":"其他","answer":""}]</send_user_message_question_reply>';
  assert.deepEqual(userBubble(text), { names: [], questions: ['要继续吗', '其他'], text: '1. 继续\n2. 已跳过' });
  assert.equal(userMessage(text).text, '要继续吗\n继续\n\n其他\n已跳过');
  assert.equal(promptText(text), text);
});

// Mac builds before incremental sync reject `sync`; the phone falls back to full snapshots.
async function legacy() {
  const f = fixture(); f.reply('sync', null, '手机端不支持此操作'); await new Promise(resolve => setTimeout(resolve, 0)); return f;
}
test('mobile renders only the current client payload without conversation caching or content rewriting', async () => {
  const f = await legacy(); try {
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
  const f = await legacy(); try { f.frame({ type: 'event', event: 'snapshot', data: snapshot(['new']) }); f.reply('snapshot', snapshot(['old'])); await Promise.resolve(); assert.equal(f.state().snapshot.sessions[0].id, 'new'); } finally { f.client.stop(); }
});
test('host disconnect clears all remote content and approvals, ignores late events and disables operations', async () => {
  const f = await legacy(); try {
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
test('Qoder local and online providers have distinct names and filter identities', () => {
  assert.equal(agentBrand('qoder'), 'qoder'); assert.equal(agentBrand('qoder-web'), 'qoder-web');
  assert.equal(agentName('qoder'), 'Qoder 本机'); assert.equal(agentName('qoder-web'), 'Qoder 在线');
  assert.equal(deviceName('本机 · Qoder'), '本机'); assert.equal(deviceName('Qoder 在线 · Cloud'), 'Cloud');
  const data = snapshot(); data.sessions[0].provider = 'qoder'; data.sessions[1].provider = 'qoder-web';
  const filter = { scope: 'qoder-web', running: false, unread: false, search: '' };
  assert.deepEqual(sessionSections(data, filter, 'recent').flatMap(s => s.data.map(r => r.id)), ['b']);
});
test('the list groups by project per device and filters running, unread and scope without duplicating rows', () => {
  const data = snapshot(); data.sessions[1] = { ...data.sessions[1], isRunning: true, unread: true };
  const all = { scope: 'all', running: false, unread: false, search: '' };
  assert.deepEqual(sessionSections(data, all, 'project').map(s => s.data.map(r => r.id)), [['a'], ['b']]);
  assert.deepEqual(sessionSections(data, all, 'recent').flatMap(s => s.data.map(r => r.id)).sort(), ['a', 'b']);
  assert.equal(sessionSections(data, all, 'recent')[0].title, '进行中');
  assert.deepEqual(sessionSections(data, { ...all, running: true }, 'recent').flatMap(s => s.data.map(r => r.id)), ['b']);
  assert.deepEqual(sessionSections(data, { ...all, unread: true }, 'recent').flatMap(s => s.data.map(r => r.id)), ['b']);
  assert.deepEqual(sessionSections(data, { ...all, scope: 'a' }, 'recent').flatMap(s => s.data.map(r => r.id)), ['a']);
  assert.equal(sessionSections(data, { ...all, search: 'nothing' }, 'recent').length, 0);
});
test('local agents share one device section while unrelated remote devices stay separate', () => {
  const data = snapshot(['a', 'b', 'c']);
  data.devices = data.sessions.map((s, i) => ({ id: s.deviceId, provider: s.provider, remoteId: i < 2 ? 'localhost' : 'remote', name: i < 2 ? '本机 · Kimi Code' : 'Kimi · Remote Mac', status: 'online', access: 'ready', loading: false }));
  const sections = sessionSections(data, { scope: 'all', running: false, unread: false, search: '' }, 'device');
  assert.deepEqual(sections.map(s => s.title), ['本机', 'Remote Mac']);
  assert.equal(sections.flatMap(s => s.data).length, 3);
});
test('activity summaries follow the Mac timeline wording and finished turns keep row identity', () => {
  const items = [{ item_id: '1', type: 'tool_call', name: 'Bash', status: 'ended' }, { item_id: '2', type: 'tool_call', name: 'Bash', status: 'ended' }, { item_id: '3', type: 'tool_call', name: 'Read', status: 'ended' }];
  assert.equal(activitySummary(items, false), '查看了 1 个文件 · 运行了 2 条命令');
  assert.equal(activitySummary([...items, { item_id: '4', type: 'tool_call', name: 'Grep', status: 'running' }], true), '正在搜索 · 已查看了 1 个文件 · 运行了 2 条命令');
  const c = emptyConversation(); c.turns = [{ turn_id: 't', ordinal: 0, status: 'ended', items: [{ item_id: 'u', type: 'user_message', text: 'x' }] }];
  assert.equal(transcriptRows(c)[0], transcriptRows({ ...c })[0]);
  assert.deepEqual(userMessage('看看\n\n<attachment name="a.txt">\nbody\n</attachment>'), { names: ['a.txt'], text: '看看' });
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
  const f = await legacy(); try {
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

test('current Mac builds stream patches; a patch that does not fit triggers one resync', async () => {
  const f = fixture(); try {
    const list = new SnapshotSync(), chats = new ChatSync();
    f.reply('sync', list.next(snapshot())); await new Promise(resolve => setTimeout(resolve, 0));
    assert.deepEqual(f.state().snapshot.sessions.map(s => s.id), ['a', 'b']);
    const pending = f.client.select('a'); f.reply('select'); await pending;
    let server: Conversation = chat('hello');
    f.frame({ type: 'event', event: 'chat.patch', data: { key: 'a', generation: 1, status: '已连接', patch: chats.next(server) } });
    const first = f.state().conversation.turns[0];
    server = { ...server, turns: [first, { turn_id: 'n', ordinal: 1, status: 'running', items: [{ item_id: 'x', type: 'assistant_message', text: 'stream' }] }] };
    f.frame({ type: 'event', event: 'chat.patch', data: { key: 'a', generation: 1, status: '已连接', patch: chats.next(server) } });
    server = { ...server, turns: [first, { ...server.turns[1], items: [{ item_id: 'x', type: 'assistant_message', text: 'streaming' }] }] };
    f.frame({ type: 'event', event: 'chat.patch', data: { key: 'a', generation: 1, status: '已连接', patch: chats.next(server) } });
    assert.deepEqual(f.state().conversation, server); assert.equal(f.state().conversation.turns[0], first);
    f.frame({ type: 'event', event: 'sessions', data: list.next(snapshot(['b'])) });
    assert.deepEqual(f.state().snapshot.sessions.map(s => s.id), ['b']);
    const before = f.sent.filter(v => v.method === 'sync').length;
    f.frame({ type: 'event', event: 'sessions', data: { upsert: [], remove: [] , devices: 'broken' } });
    f.frame({ type: 'event', event: 'chat.patch', data: { key: 'b', generation: 2, status: '已连接', patch: { turns: [{ id: 'missing', append: [] }] } } });
    assert.ok(f.sent.filter(v => v.method === 'sync').length <= before + 1);
  } finally { f.client.stop(); }
});
