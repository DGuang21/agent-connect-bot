import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ConversationPool } from '../src/core/conversation-pool';
import { TaskDeduplicator } from '../src/core/ai-tools';
import { StdioRPC, type ProcessTransport } from '../src/core/stdio';
import { ACPClient } from '../src/core/acp';
import { noCapabilities, type ChatAgent } from '../src/core/agent';
import { emptyConversation, reduceFrame, KimiClient } from '../src/core/kimi';

test('Switching chats reuses subscriptions, preserves running tasks and drops revoked devices', async () => {
  let opened = 0, closed = 0;
  const client = { watch(_d: string, id: string, frame: any, status: any) { opened++; frame({ type: 'turns', turns: [{ turn_id: id, ordinal: 0, status: id === 'a' ? 'running' : 'ended', items: [] }], has_more: false }); status('已连接'); return () => closed++; }, capabilities: async () => noCapabilities() } as unknown as ChatAgent;
  const pool = new ConversationPool(() => {}, 2), a = pool.open('a', client, 'd', 'a', '/'); await pool.ready(a);
  const b = pool.open('b', client, 'd', 'b', '/'); assert.equal(pool.open('a', client, 'd', 'a', '/'), a); assert.equal(opened, 2);
  pool.open('c', client, 'd', 'c', '/'); assert.equal(pool.get('a'), a); assert.equal(pool.get('b'), undefined); assert.equal(closed, 1);
  pool.reconcile(new Set(['c'])); assert.equal(pool.get('a'), undefined); assert.equal(closed, 2); assert.notEqual(b, a); pool.closeAll();
});
test('Duplicate task calls share one result and failed/changed calls never replay writes', async () => {
  const tasks = new TaskDeduplicator(); let writes = 0;
  const create = async () => { writes++; await new Promise(r => setTimeout(r, 5)); return { taskId: 'one' }; };
  const [a, b] = await Promise.all([tasks.run('key', { prompt: 'a' }, create), tasks.run('key', { prompt: 'a' }, create)]);
  assert.equal(writes, 1); assert.deepEqual(a, b); assert.throws(() => tasks.run('key', { prompt: 'b' }, create), /different task/);
  const failure = () => { writes++; throw new Error('lost acknowledgement'); };
  await assert.rejects(tasks.run('failure', {}, failure)); await assert.rejects(tasks.run('failure', {}, failure)); assert.equal(writes, 2);
});
test('Stdio disconnect rejects pending RPC without resending a task', async () => {
  let sent = 0; const transport: ProcessTransport = { write: async () => { sent++; }, close: () => {} }, rpc = new StdioRPC(transport);
  const turn = rpc.rpc('session/prompt', { prompt: 'work' }); transport.onClose?.('disconnected'); await assert.rejects(turn, /disconnected/); assert.equal(sent, 1); assert.equal(rpc.isClosed, true);
});
test('ACP negotiates attachments and modes, leaves tool approvals pending for the user', async () => {
  const writes: any[] = []; let pendingPrompt: any;
  const transport: ProcessTransport = { close: () => {}, write: async m => {
    writes.push(m); if (!m.method) return;
    let result: any = {};
    if (m.method === 'initialize') result = { agentCapabilities: { promptCapabilities: { image: true, embeddedContext: false }, sessionCapabilities: { list: {} } } };
    if (m.method === 'session/new') result = { sessionId: 's', modes: { availableModes: [{ id: 'default', name: 'Default' }, { id: 'plan', name: 'Plan' }] } };
    if (m.method === 'session/prompt') { pendingPrompt = m; return; }
    queueMicrotask(() => transport.onMessage?.({ jsonrpc: '2.0', id: m.id, result }));
  } };
  const rpc = new StdioRPC(transport), client = new ACPClient({ available: async () => true, connect: async () => rpc, uuid: () => 'id' }, 'test');
  await client.createSession('local', '/tmp'); const caps = await client.capabilities('local', 's'); assert.equal(caps.images, true); assert.equal(caps.files, false); assert.equal(caps.plan, true);
  const frames: any[] = []; const stop = client.watch('local', 's', f => frames.push(f), () => {});
  await assert.rejects(client.send('local', 's', 'x', 'id', { attachments: [{ id: 'a', name: 'a.txt', mime: 'text/plain', size: 1, text: 'a' }] }), /附件/);
  await client.send('local', 's', 'x', 'id', { plan: true, attachments: [{ id: 'a', name: 'a.png', mime: 'image/png', size: 1, data: 'AA==' }] });
  assert.equal(writes.find(w => w.method === 'session/set_mode').params.modeId, 'plan'); assert.equal(pendingPrompt.params.prompt[1].type, 'image');
  transport.onMessage?.({ jsonrpc: '2.0', id: 900, method: 'session/request_permission', params: { sessionId: 's', toolCall: { title: 'write' }, options: [{ optionId: 'allow', kind: 'allow_once' }] } });
  assert.equal(writes.some(w => w.id === 900), false); assert.equal(frames.at(-1).kind, 'approval');
  await client.answer('local', 's', '900', { decision: 'approved' }); assert.deepEqual(writes.find(w => w.id === 900).result.outcome, { outcome: 'selected', optionId: 'allow' });
  transport.onMessage?.({ id: pendingPrompt.id, result: { stopReason: 'end_turn', usage: { inputTokens: 100, outputTokens: 10, totalTokens: 110 } } });
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(frames.find(f => f.type === 'acp.usage')?.usage, { inputTokens: 100, outputTokens: 10, totalTokens: 110 });
  stop(); client.suspend();
});
test('Kimi todo, goal and context frames render as progress without adding duplicate messages', () => {
  let c = reduceFrame(emptyConversation(), { type: 'todo', items: [{ title: 'Verify', status: 'done' }] });
  c = reduceFrame(c, { type: 'goal', goal: { objective: 'Ship', status: 'active' } }); c = reduceFrame(c, { type: 'context', context_tokens: 100, max_context_tokens: 1000 });
  assert.deepEqual(c.plan, [{ step: 'Verify', status: 'completed' }]); assert.equal(c.goal.objective, 'Ship'); assert.equal(c.usage.contextTokens, 100); assert.equal(c.turns.length, 0);
});
test('Kimi exposes only prompt capabilities present in the connected host schema', async () => {
  const client = new KimiClient({ uuid: () => 'id', load: async () => ({ accessToken: 't', refreshToken: 'r', deviceId: 'd', expiresAt: Date.now() + 900000 }), save: async () => {}, socket: () => { throw new Error('unused'); }, request: async url => ({ status: 200, text: JSON.stringify(url.endsWith('openapi.json') ? { paths: { '/api/v1/sessions/{session_id}/prompts': { post: { requestBody: { content: { 'application/json': { schema: { properties: { plan_mode: {} } } } } } } } } } : {}) }) });
  await client.restore(); const caps = await client.capabilities('d', 's'); assert.equal(caps.plan, true); assert.equal(caps.goal, false);
});

test('Claude stream snapshots preserve running state and never auto-approve tools', async () => {
  const { ClaudeClient } = await import('../src/core/claude'); const writes: any[] = []; let serial = 0;
  const transport: ProcessTransport = { close: () => {}, write: async m => { writes.push(m); if (m.type === 'control_request') queueMicrotask(() => transport.onMessage?.({ type: 'control_response', response: { subtype: 'success', request_id: m.request_id, response: { commands: [{ name: 'review', description: 'Review' }], models: [] } } })); } };
  const client = new ClaudeClient({ available: async () => true, uuid: () => String(++serial), sessions: async () => [], history: async () => [], process: async () => transport });
  const session = await client.createSession('local', '/tmp'), pool = new ConversationPool(() => {}), entry = pool.open('s', client, 'local', session.id, '/tmp');
  await pool.ready(entry); await client.send('local', session.id, 'hello', 'message');
  transport.onMessage?.({ type: 'assistant', uuid: 'a', message: { content: [{ type: 'text', text: 'working' }] } });
  assert.equal(entry.conversation.turns.some(t => t.status === 'running'), true);
  transport.onMessage?.({ type: 'control_request', request_id: 'approve', request: { subtype: 'can_use_tool', tool_name: 'Bash', input: { command: 'echo ok' } } });
  assert.equal(entry.conversation.interactions.length, 1); assert.equal(writes.some(w => w.type === 'control_response'), false);
  await client.answer('local', session.id, 'approve', { decision: 'rejected' }); assert.equal(writes.at(-1).response.response.behavior, 'deny');
  transport.onMessage?.({ type: 'result', usage: { input_tokens: 1, output_tokens: 2 }, is_error: false });
  assert.equal(entry.conversation.turns.some(t => t.status === 'running'), false); pool.closeAll(); client.suspend();
});

test('Codex routes images, skills, goal and plan through their native protocol fields', async () => {
  const { CodexClient } = await import('../src/core/codex'); const calls: any[] = [];
  const stream: any = { isClosed: false, close() {}, subscribe: () => () => {}, subscribeClose: () => () => {}, rpc: async (method: string, params: any) => { calls.push({ method, params }); if (method === 'model/list') return { data: [{ model: 'test-model', isDefault: true }] }; return {}; } };
  const client = new CodexClient({} as any, { available: async () => true, connect: async () => stream });
  await client.send('local', 's', 'work', 'message', { plan: true, goal: 'test goal', skill: { name: 'review', description: '', path: '/skills/review/SKILL.md' }, attachments: [{ id: 'a', name: 'a.png', mime: 'image/png', size: 1, data: 'AA==' }] });
  assert.equal(calls.find(c => c.method === 'thread/goal/set').params.objective, 'test goal'); const turn = calls.find(c => c.method === 'turn/start').params;
  assert.equal(turn.collaborationMode.mode, 'plan'); assert.equal(turn.input[1].url, 'data:image/png;base64,AA=='); assert.equal(turn.input[2].path, '/skills/review/SKILL.md'); assert.equal(turn.clientUserMessageId, 'message'); client.suspend();
});

test('Codex observes native usage pushes without opening or resuming a conversation', async () => {
  const { CodexClient } = await import('../src/core/codex'); const calls: string[] = [], listeners = new Set<(m: any) => void>(), usage: any[] = [];
  const stream: any = { isClosed: false, close() { listeners.clear(); }, subscribe(fn: any) { listeners.add(fn); return () => listeners.delete(fn); }, subscribeClose: () => () => {}, rpc: async (method: string) => { calls.push(method); return { data: [] }; } };
  const client = new CodexClient({} as any, { available: async () => true, connect: async () => stream });
  client.onUsage = (device, frame) => usage.push({ device, frame });
  await client.quota('local');
  for (const listener of listeners) listener({ method: 'thread/tokenUsage/updated', params: { threadId: 'unopened', tokenUsage: { total: { inputTokens: 100, cachedInputTokens: 80, outputTokens: 20, totalTokens: 120 } } } });
  assert.equal(usage.length, 1); assert.equal(usage[0].frame.session_id, 'unopened');
  assert.deepEqual(calls, ['account/rateLimits/read']); client.suspend();
});

test('ACP file edits become file changes and fs/read_text_file is served within the session cwd', async () => {
  const writes: any[] = [];
  const transport: ProcessTransport = { close() {}, write: async (m: any) => {
    writes.push(m); if (m.id == null || !m.method) return;
    let result: any = {};
    if (m.method === 'initialize') result = { protocolVersion: 1, agentCapabilities: { promptCapabilities: {} } };
    if (m.method === 'session/new') result = { sessionId: 's' };
    if (m.method === 'session/prompt') return;
    queueMicrotask(() => transport.onMessage?.({ jsonrpc: '2.0', id: m.id, result }));
  } };
  const reads: any[] = [];
  const rpc = new StdioRPC(transport), client = new ACPClient({ available: async () => true, connect: async () => rpc, uuid: () => 'id', readText: async (path, cwd, line, limit) => { reads.push({ path, cwd, line, limit }); return 'content'; } }, 'test');
  await client.createSession('local', '/repo');
  assert.equal(writes.find(w => w.method === 'initialize').params.clientCapabilities.fs.readTextFile, true);
  const frames: any[] = []; const stop = client.watch('local', 's', f => frames.push(f), () => {});
  await client.send('local', 's', 'edit', 'm1');
  transport.onMessage?.({ jsonrpc: '2.0', method: 'session/update', params: { sessionId: 's', update: { sessionUpdate: 'tool_call', toolCallId: 't1', title: 'Edit a.ts', status: 'completed', content: [{ type: 'diff', path: '/repo/a.ts', oldText: 'x', newText: 'y' }] } } });
  transport.onMessage?.({ jsonrpc: '2.0', id: 77, method: 'fs/read_text_file', params: { sessionId: 's', path: '/repo/a.ts', line: 2, limit: 5 } });
  await new Promise(resolve => setTimeout(resolve, 150));
  const item = frames.filter(f => f.type === 'turns').at(-1)?.turns.flatMap((t: any) => t.items).find((i: any) => i.item_id === 't1');
  assert.equal(item?.type, 'file_change'); assert.equal(item?.changes[0].path, '/repo/a.ts');
  assert.deepEqual(reads, [{ path: '/repo/a.ts', cwd: '/repo', line: 2, limit: 5 }]);
  assert.deepEqual(writes.find(w => w.id === 77).result, { content: 'content' });
  stop(); client.suspend();
});
