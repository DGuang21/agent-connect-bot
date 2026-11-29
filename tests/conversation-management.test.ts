import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ACPClient } from '../src/core/acp';
import { CodexClient } from '../src/core/codex';
import { KimiClient } from '../src/core/kimi';
import { ClaudeClient } from '../src/core/claude';
import { StdioRPC, type ProcessTransport } from '../src/core/stdio';

const mcp = { name: 'agent-connect', type: 'http' as const, url: 'http://127.0.0.1:47823/mcp', headers: [{ name: 'Authorization', value: 'Bearer fixture' }] };
test('Codex uses revision-guarded read receipts and never retries a conflict', async () => {
  const calls: any[] = [];
  const stream: any = { subscribe: () => () => {}, subscribeClose: () => () => {}, rpc: async (method: string, params: any) => {
    calls.push({ method, params });
    if (method === 'thread/list') return { data: [{ id: 's', updatedAt: 10 }], readStates: { s: { revision: 'seen-revision', firstUnread: { type: 'turn' } } } };
    if (method === 'thread/readState/update') throw new Error('Revision conflict');
  } };
  const client = new CodexClient({} as any, { available: async () => true, connect: async () => stream });
  assert.equal((await client.sessions('local')).items[0].unread, true);
  await assert.rejects(client.setRead('local', 's', true), /conflict/);
  assert.deepEqual(calls[1].params, { threadId: 's', expectedRevision: 'seen-revision', operation: { type: 'read' } });
  assert.equal(calls.length, 2); assert.equal(await client.setRead('local', 'unavailable', true), false);
});
test('Codex creates a workspace, forks without auto-running a goal, and injects scoped MCP only into new local threads', async () => {
  const calls: any[] = [];
  const stream: any = { subscribe: () => () => {}, subscribeClose: () => () => {}, rpc: async (method: string, params: any) => { calls.push({ method, params }); return { thread: { id: 'new', updatedAt: 10 } }; } };
  const client = new CodexClient({} as any, { available: async () => true, connect: async () => stream });
  await client.createWorkspace('local', '/fixture/project');
  await client.sessionAction('local', 'old', 'fork');
  await client.createSession('local', '/fixture/project', { model: 'model-one', mcpServers: [mcp] });
  assert.deepEqual(calls[0], { method: 'fs/createDirectory', params: { path: '/fixture/project', recursive: true } });
  assert.equal(calls[1].params.deferGoalContinuation, true);
  assert.equal(calls[2].params.model, 'model-one');
  assert.equal(calls[2].params.config.mcp_servers['agent-connect'].http_headers.Authorization, 'Bearer fixture');
  assert.match(calls[2].params.developerInstructions, /lead Agent/);
});
test('ACP supports grouped configOptions, set_config_option, lifecycle capability gates and HTTP MCP', async () => {
  const writes: any[] = []; let prompt: any;
  const configOptions = [{ id: 'llm', category: 'model', name: 'Model', type: 'select', currentValue: 'one', options: [{ group: 'models', options: [{ value: 'one', name: 'One' }, { value: 'two', name: 'Two' }] }] }];
  const transport: ProcessTransport = { close() {}, write: async value => {
    writes.push(value); if (!value.method) return;
    let result: any = {};
    if (value.method === 'initialize') result = { agentCapabilities: { mcpCapabilities: { http: true }, sessionCapabilities: { delete: {} } } };
    if (value.method === 'session/new') result = { sessionId: 's', configOptions };
    if (value.method === 'session/set_config_option') result = { configOptions };
    if (value.method === 'session/prompt') { prompt = value; return; }
    queueMicrotask(() => transport.onMessage?.({ id: value.id, result }));
  } };
  const client = new ACPClient({ available: async () => true, connect: async () => new StdioRPC(transport), uuid: () => 'fixture' }, 'Fixture');
  await client.createSession('local', '/fixture', { mcpServers: [mcp] });
  assert.equal((await client.capabilities('local', 's')).models[1].id, 'two');
  await client.send('local', 's', 'test', 'turn', { model: 'two' });
  assert.deepEqual(writes.find(w => w.method === 'session/set_config_option').params, { sessionId: 's', configId: 'llm', value: 'two' });
  assert.equal(writes.find(w => w.method === 'session/new').params.mcpServers[0].url, mcp.url);
  assert.equal(prompt.params.prompt[0].text, 'test');
  assert.match(prompt.params.prompt[1].text, /agent_connect_dispatch_context/);
  await assert.rejects(client.sessionAction('local', 's', 'archive'), /未声明/);
  transport.onMessage?.({ id: prompt.id, result: { stopReason: 'end_turn' } }); client.suspend();
});
test('Kimi management reflects the host schema, uses the action endpoints and registers a new workspace', async () => {
  const calls: any[] = [];
  const client = new KimiClient({ uuid: () => 'key', load: async () => ({ accessToken: 'fixture', refreshToken: 'r', deviceId: 'd', expiresAt: Date.now() + 100000 }), save: async () => {}, socket: () => { throw new Error('unused'); }, request: async (url, options) => {
    calls.push({ url, options });
    return { status: 200, text: JSON.stringify(url.endsWith('/openapi.json') ? { paths: { '/api/v1/sessions/{session_id}:archive': { post: {} }, '/api/v1/sessions/{session_id}:delete': { post: {} }, '/api/v1/fs:mkdir': { post: {} } } } : url.endsWith('/models') ? { items: [{ model: 'kimi-model', display_name: 'Kimi' }] } : {}) };
  } });
  await client.restore(); const features = await client.deviceOptions('d');
  assert.deepEqual(features.actions, ['archive', 'delete']); assert.equal(features.models[0].id, 'kimi-model');
  await assert.rejects(client.sessionAction('d', 's', 'fork'), /没有提供/);
  await client.sessionAction('d', 's', 'archive'); await client.createWorkspace('d', '/fixture/project');
  assert.ok(calls.some(c => c.url.endsWith('/sessions/s:archive')));
  assert.deepEqual(JSON.parse(calls.at(-1).options.body), { root: '/fixture/project', idempotency_key: 'key' });
});
test('Kimi 2.7/2.8 missing OpenAPI fork stays usable when model discovery fails and can refresh after an upgrade', async () => {
  const calls: any[] = []; let modelsAvailable = false, version = '2.7.3';
  const client = new KimiClient({ uuid: () => 'key', load: async () => ({ accessToken: 'fixture', refreshToken: 'r', deviceId: 'd', expiresAt: Date.now() + 100000 }), save: async () => {}, socket: () => { throw new Error('unused'); }, request: async (url, options) => {
    calls.push({ url, options });
    if (url.endsWith('/models') && !modelsAvailable) return { status: 503, text: '{"msg":"models unavailable"}' };
    if (url.endsWith(':archive')) return { status: 204, text: '' };
    return { status: 200, text: JSON.stringify(url.endsWith('/openapi.json') ? { info: { title: 'Kimi Code Server API', version }, paths: { '/api/v1/sessions/{session_id}:archive': { post: { operationId: 'runSessionArchiveAction' } } } } : url.endsWith('/models') ? { items: [{ model: 'kimi' }] } : { id: 'copy', title: 'Copy', updated_at: '' }) };
  } });
  await client.restore();
  assert.deepEqual((await client.deviceOptions('d')).actions, ['archive', 'fork']);
  assert.equal((await client.sessionAction('d', 'source', 'fork'))?.id, 'copy');
  assert.deepEqual(JSON.parse(calls.find(c => c.url.endsWith('/source:fork')).options.body), {});
  await client.sessionAction('d', 'source', 'archive');
  modelsAvailable = true;
  assert.equal((await client.deviceOptions('d')).models[0].id, 'kimi');
  version = '2.8.1';
  assert.ok((await client.deviceOptions('d', true)).actions.includes('fork'));
  version = '3.0.0';
  assert.deepEqual((await client.deviceOptions('d', true)).actions, ['archive']);
  await assert.rejects(client.sessionAction('d', 'source', 'fork'), /没有提供/);
});
test('Claude enables native lifecycle only with a host implementation and preserves failed operations', async () => {
  const calls: any[] = []; let fail = true;
  const io = { available: async () => true, uuid: () => 'new', sessions: async () => [{ id: 'saved', title: 'Saved', updated_at: '' }], history: async () => [], process: async () => { throw new Error('must not start a process'); } };
  assert.deepEqual((await new ClaudeClient(io).deviceOptions()).actions, []);
  const client = new ClaudeClient({ ...io, manage: async (id, action) => { calls.push({ id, action }); if (fail) throw new Error('filesystem unavailable'); } });
  await client.sessions('localhost');
  assert.deepEqual((await client.deviceOptions()).actions, ['archive', 'delete']);
  await assert.rejects(client.sessionAction('localhost', 'saved', 'fork'), /未提供/);
  await assert.rejects(client.sessionAction('localhost', 'saved', 'archive'), /filesystem/);
  fail = false; await client.sessionAction('localhost', 'saved', 'archive');
  assert.equal(calls.length, 2);
  await client.createSession('localhost', '/fixture');
  await client.sessionAction('localhost', 'new', 'delete');
  assert.equal(calls.length, 2); // An unsent draft has no CLI transcript to delete.
});

test('Codex read revisions update in device subscriptions and while a chat is loading', async () => {
  const listeners = new Set<(message: any) => void>(), writes: any[] = [];
  const changed = (revision: string) => { for (const listener of listeners) listener({ method: 'thread/readState/changed', params: { threadId: 's', readState: { revision, firstUnread: { type: 'turn' } } } }); };
  const stream: any = { subscribe(fn: any) { listeners.add(fn); return () => listeners.delete(fn); }, subscribeClose: () => () => {}, rpc: async (method: string, params: any) => {
    if (method === 'thread/resume') { changed('during-load'); return {}; }
    if (method === 'thread/turns/list') return { data: [], nextCursor: null };
    if (method === 'thread/readState/update') { writes.push(params); return { readState: { revision: 'after-read', firstUnread: null } }; }
    return {};
  } };
  const client = new CodexClient({} as any, { available: async () => true, connect: async () => stream });
  let stopDevice = () => {}, stopChat = () => {};
  await new Promise<void>(resolve => { stopDevice = client.watch('local', undefined, () => {}, status => { if (status === '已连接') resolve(); }); });
  changed('background'); await client.setRead('local', 's', true);
  assert.equal(writes[0].expectedRevision, 'background');
  await new Promise<void>(resolve => { stopChat = client.watch('local', 's', () => {}, status => { if (status === '已连接') resolve(); }); });
  await client.setRead('local', 's', true); assert.equal(writes[1].expectedRevision, 'during-load');
  await client.setRead('local', 's', true); assert.equal(writes.length, 2);
  stopDevice(); stopChat();
});
