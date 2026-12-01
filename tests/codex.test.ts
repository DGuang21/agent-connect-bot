import { test } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { CodexRemoteStream, base64, decode64, unutf8, type Enrollment, type KeyIdentity } from '../src/core/codex-stream';
import { CodexClient, codexTurn, type CodexIO } from '../src/core/codex';
import { emptyConversation, reduceFrame, type Socket } from '../src/core/kimi';
const hash = async (text: string) => crypto.createHash('sha256').update(text).digest('base64url');
const key: KeyIdentity = { keyId: 'test-key', algorithm: 'ecdsa_p256_sha256', protectionClass: 'hardware_secure_enclave', publicKeySpkiDerBase64: 'test-public' };
const enrollment: Enrollment = { client_id: 'controller', account_user_id: 'account-user', remote_control_token: 'test-only-token', expires_at: new Date(Date.now() + 3600000).toISOString(), scopes: ['remote_control_controller_websocket'] };
async function fixture(overrides: Record<string, unknown> = {}, initializeError?: string) {
  const sent: any[] = [], signed: any[] = []; let serverSeq = 0, closed = false;
  const socket: Socket = { onopen: null, onmessage: null, onerror: null, onclose: null, close() { closed = true; }, send(raw) {
    const e = JSON.parse(raw); sent.push(e);
    if (e.message?.method === 'initialize') queueMicrotask(() => receive({ ...e, type: 'server_message', seq_id: ++serverSeq, message: { id: e.message.id, ...(initializeError ? { error: { message: initializeError } } : { result: {} }) } }));
  } };
  const receive = (data: unknown) => socket.onmessage?.({ data: JSON.stringify(data) });
  const stream = new CodexRemoteStream({ socket: () => socket, uuid: () => 'stream', sha256: hash, sign: async (_key, payload) => { signed.push(JSON.parse(decode64(payload))); return { signatureDerBase64: 'sig', algorithm: 'ecdsa_p256_sha256' }; } }, 'host', key, enrollment, {});
  const opening = stream.open();
  receive({ type: 'device_key_challenge', purpose: 'remote_control_client_websocket', audience: 'remote_control_client_websocket', clientId: 'controller', accountUserId: 'account-user', targetOrigin: 'https://chatgpt.com', targetPath: '/backend-api/codex/remote/control/client', tokenSha256Base64url: await hash(enrollment.remote_control_token), tokenExpiresAt: Math.floor(Date.parse(enrollment.expires_at) / 1000), scopes: enrollment.scopes, nonce: 'a'.repeat(43), sessionId: 'connection', ...overrides });
  const envelope = (message: any) => ({ type: 'server_message', client_id: 'controller', env_id: 'host', stream_id: 'stream', seq_id: ++serverSeq, message });
  return { stream, sent, signed, receive, opening, socket, envelope, closed: () => closed };
}
test('Rejected initialization closes the authenticated socket before retry', async () => {
  const f = await fixture({}, 'initialization rejected');
  await assert.rejects(f.opening, /initialization rejected/);
  assert.equal(f.closed(), true); assert.equal(f.stream.isClosed, true);
});
test('Codex signs a session-bound challenge and initializes only after proof', async () => {
  const f = await fixture(); await f.opening;
  assert.equal(f.signed[0].domain, 'codex-device-key-sign-payload/v1');
  assert.equal(f.signed[0].payload.type, 'remoteControlClientConnection');
  assert.equal(f.signed[0].payload.tokenSha256Base64url, await hash(enrollment.remote_control_token));
  assert.equal(f.sent[0].type, 'device_key_proof');
  assert.equal(f.sent[1].message.method, 'initialize'); f.stream.close();
});
test('Codex rejects a challenge for another account before signing', async () => {
  const f = await fixture({ accountUserId: 'different-account' });
  await assert.rejects(f.opening, /不匹配/); assert.equal(f.signed.length, 0); assert.equal(f.sent.length, 0);
});
test('Codex reassembles out-of-order UTF-8 chunks once, rejects sequence gaps', async () => {
  const f = await fixture(); await f.opening;
  const received: any[] = []; f.stream.subscribe(m => received.push(m));
  const message = { method: 'item/agentMessage/delta', params: { delta: '中文 🚀' } }, e = f.envelope(message);
  const bytes = Buffer.from(JSON.stringify(message)), at = Math.floor(bytes.length / 2);
  const chunk = (id: number) => ({ ...e, message: undefined, type: 'server_message_chunk', segment_count: 2, segment_id: id, message_size_bytes: bytes.length, message_chunk_base64: bytes.subarray(id ? at : 0, id ? undefined : at).toString('base64') });
  f.receive(chunk(1)); assert.equal(received.length, 0); f.receive(chunk(0)); f.receive(chunk(0)); assert.deepEqual(received, [message]);
  let error = ''; f.stream.onDisconnect = e => { error = e.message; };
  const next = f.envelope(message); f.receive({ ...next, seq_id: next.seq_id + 1 }); assert.match(error, /序列/); assert.ok(f.stream.isClosed);
});
test('Codex connection loss rejects a sent turn and never replays it', async () => {
  const f = await fixture(); await f.opening;
  const pending = f.stream.rpc('turn/start', { threadId: 'thread', input: [] }); f.socket.onclose?.();
  await assert.rejects(pending, /中断/); assert.equal(f.sent.filter(e => e.message?.method === 'turn/start').length, 1);
});
test('Large native conversation responses above 16 MB are reassembled without losing Unicode', async () => {
  const f = await fixture(); await f.opening;
  try {
    const pending = f.stream.rpc('thread/resume', {}), id = f.sent.at(-1).message.id;
    const text = 'x'.repeat(17 * 1024 * 1024) + '中文🌟', bytes = Buffer.from(JSON.stringify({ id, result: { text } }));
    const envelope = f.envelope(undefined), size = 102400, count = Math.ceil(bytes.length / size);
    for (let i = 0; i < count; i++) f.receive({ ...envelope, type: 'server_message_chunk', segment_id: i, segment_count: count, message_size_bytes: bytes.length, message_chunk_base64: bytes.subarray(i * size, (i + 1) * size).toString('base64') });
    const result = await pending;
    assert.equal(result.text.length, text.length); assert.equal(result.text.slice(-4), '中文🌟'); assert.equal(f.stream.isClosed, false);
  } finally { f.stream.close(); }
});
test('Chunked UTF-8 decoding validates boundaries and malformed code points', () => {
  const text = ('ASCII 中文 🌍 é\0').repeat(3000);
  assert.equal(unutf8(Buffer.from(text)), text);
  for (const bytes of [[0xc0, 0x80], [0xed, 0xa0, 0x80], [0xe2, 0x82], [0xf4, 0x90, 0x80, 0x80], [0x80]]) assert.throws(() => unutf8(new Uint8Array(bytes)), /UTF-8/);
});
test('Final turn snapshot replaces partial streamed items without duplication', () => {
  let state = reduceFrame(emptyConversation(), { type: 'turns', turns: [{ turn_id: 't', ordinal: 0, items: [{ item_id: 'i', type: 'assistant_message', text: 'part' }] }], has_more: false });
  state = reduceFrame(state, { type: 'turn.ended', turn: { turn_id: 't', ordinal: 0, items: [{ item_id: 'i', type: 'assistant_message', text: 'complete' }] } });
  assert.equal(state.turns.length, 1); assert.equal(state.turns[0].items[0].text, 'complete');
});
test('Codex completion summary preserves user and tool items while finalizing the answer', () => {
  let state = reduceFrame(emptyConversation(), { type: 'turn.started', turn: codexTurn({ id: 't', status: 'inProgress', itemsView: 'full', items: [
    { id: 'user', type: 'userMessage', content: [{ type: 'text', text: 'hello' }] },
    { id: 'tool', type: 'commandExecution', command: 'test', aggregatedOutput: 'passed' },
    { id: 'answer', type: 'agentMessage', text: 'part' },
  ] }, 0) });
  const summary = { type: 'turn.ended', turn: codexTurn({ id: 't', status: 'completed', itemsView: 'summary', items: [{ id: 'answer', type: 'agentMessage', text: 'complete' }] }, 0) };
  state = reduceFrame(state, summary); state = reduceFrame(state, summary);
  assert.deepEqual(state.turns[0].items.map(i => i.item_id), ['user', 'tool', 'answer']);
  assert.equal(state.turns[0].items[0].text, 'hello'); assert.equal(state.turns[0].items[2].text, 'complete');
});
test('Device discovery paginates and maps real environment IDs without starting a CLI', async () => {
  const token = 'header.' + base64(JSON.stringify({ exp: Date.now() / 1000 + 3600, 'https://api.openai.com/auth': { chatgpt_account_id: 'account' } })) + '.signature';
  const requests: string[] = [];
  const io = { load: async () => ({ accessToken: token, refreshToken: 'refresh', expiresAt: Date.now() + 3600000 }), request: async (url: string) => { requests.push(url); return { status: 200, text: JSON.stringify(requests.length === 1 ? { items: [{ env_id: 'one', online: true, display_name: 'Mac' }], cursor: 'next' } : { items: [{ env_id: 'two', online: false }], cursor: null }) }; } } as unknown as CodexIO;
  const client = new CodexClient(io); await client.restore(); const result = await client.devices();
  assert.deepEqual(result.devices.map(d => d.device_id), ['one', 'two']); assert.match(requests[1], /cursor=next/);
});

test('Heartbeat responses consume server sequence numbers', async () => {
  const f = await fixture(); await f.opening;
  const received: any[] = []; f.stream.subscribe(m => received.push(m));
  f.receive({ ...f.envelope(undefined), type: 'pong', status: 'active', skip_history: true });
  f.receive(f.envelope({ method: 'test/notification' }));
  assert.equal(received.length, 1); assert.equal(f.stream.isClosed, false); f.stream.close();
});

test('Enrollment backend user ID and OAuth account user ID remain distinct', async () => {
  const { enrollmentAccountMatches, validateStepUp } = await import('../src/core/codex-auth');
  const now = Date.now(), identity = { user_id: 'auth-user', chatgpt_account_id: 'workspace', chatgpt_account_user_id: 'workspace-user' };
  const jwt = (data: unknown) => 'header.' + base64(JSON.stringify(data)) + '.signature';
  const login = jwt({ 'https://api.openai.com/auth': identity });
  const stepUp = jwt({ 'https://api.openai.com/auth': identity, scope: 'codex.remote_control.enroll', iat: Math.floor(now / 1000), pwd_auth_time: now, exp: now / 1000 + 300 });
  assert.equal(enrollmentAccountMatches('auth-user', identity), true);
  assert.equal(enrollmentAccountMatches('workspace-user', identity), true);
  assert.equal(enrollmentAccountMatches('unrelated-user', identity), false);
  assert.doesNotThrow(() => validateStepUp(stepUp, login, now));
  const wrong = jwt({ ...JSON.parse(decode64(stepUp.split('.')[1])), 'https://api.openai.com/auth': { ...identity, chatgpt_account_user_id: 'another-account-user' } });
  assert.throws(() => validateStepUp(wrong, login, now), /账号不匹配/);
  assert.throws(() => validateStepUp(stepUp, login, now + 301000), /过期/);
});
test('Challenge expiry parses epoch seconds and rejects malformed values', async () => {
  const { challengeExpiration } = await import('../src/core/codex-auth');
  assert.equal(challengeExpiration(1790000000), 1790000000000);
  assert.equal(challengeExpiration(new Date(1790000000000).toISOString()), 1790000000000);
  assert.throws(() => challengeExpiration('not a date'), /格式/);
});

test('Newly started thread sends its first turn without resuming a missing rollout', async () => {
  const methods: string[] = []; let seq = 0, persisted = false;
  const socket: Socket = { onopen: null, onmessage: null, onerror: null, onclose: null, close() {}, send(raw) {
    const e = JSON.parse(raw), m = e.message; if (!m?.method) return;
    methods.push(m.method); if (m.id == null) return;
    let result: any = {}, error: any;
    if (m.method === 'thread/start') result = { thread: { id: 'new-thread', cwd: '/tmp', createdAt: 1 } };
    if (m.method === 'thread/resume' && !persisted) error = { message: 'no rollout found for thread id new-thread' };
    if (m.method === 'turn/start') { persisted = true; result = { turn: { id: 'first-turn' } }; }
    if (m.method === 'thread/turns/list') result = { data: [{ id: 'first-turn', status: 'completed', items: [] }], nextCursor: null };
    queueMicrotask(() => socket.onmessage?.({ data: JSON.stringify({ ...e, type: 'server_message', seq_id: ++seq, message: { id: m.id, ...(error ? { error } : { result }) } }) }));
  } };
  const token = 'header.' + base64(JSON.stringify({ 'https://api.openai.com/auth': { chatgpt_account_id: 'workspace' } })) + '.signature';
  const io = { load: async () => ({ accessToken: token, refreshToken: '', expiresAt: Date.now() + 3600000, clientId: enrollment.client_id, accountUserId: enrollment.account_user_id, key, enrollment, pairedEnvironmentIds: ['host'] }), uuid: () => 'stream', sha256: hash, sign: async () => ({ signatureDerBase64: 'sig', algorithm: key.algorithm }), socket: () => {
    void hash(enrollment.remote_control_token).then(tokenHash => socket.onmessage?.({ data: JSON.stringify({ type: 'device_key_challenge', purpose: 'remote_control_client_websocket', audience: 'remote_control_client_websocket', clientId: enrollment.client_id, accountUserId: enrollment.account_user_id, targetOrigin: 'https://chatgpt.com', targetPath: '/backend-api/codex/remote/control/client', tokenSha256Base64url: tokenHash, tokenExpiresAt: Math.floor(Date.parse(enrollment.expires_at) / 1000), scopes: enrollment.scopes, nonce: 'a'.repeat(43), sessionId: 'connection' }) })); return socket;
  } } as unknown as CodexIO;
  const client = new CodexClient(io); await client.restore();
  try {
    const session = await client.createSession('host', '/tmp');
    const watchOnce = async () => {
      const frames: any[] = []; let stop = () => {};
      await new Promise<void>((resolve, reject) => { stop = client.watch('host', session.id, f => frames.push(f), status => { if (status === '已连接') resolve(); else if (!['正在连接', '正在重连'].includes(status)) reject(new Error(status)); }); });
      stop(); return frames;
    };
    const fresh = await watchOnce(); assert.equal(fresh[0].turns.length, 0); assert.equal(methods.includes('thread/resume'), false);
    await client.send('host', session.id, 'test', 'unique-message');
    const resumed = await watchOnce(); assert.equal(resumed[0].turns.length, 1); assert.equal(methods.includes('thread/resume'), true);
  } finally { client.suspend(); }
});
test('approval and question answers map to the Codex app-server decisions', async () => {
  const client = new CodexClient({} as CodexIO);
  const replies: unknown[] = [];
  const stream = { respond: (_id: unknown, result: unknown) => { replies.push(result); } };
  const approvals = (client as any).approvals as Map<string, unknown>;
  const ask = async (method: string, body: unknown, params: unknown = {}) => { approvals.set('r', { stream, id: 1, method, params }); await client.answer('d', 's', 'r', body); return replies.pop(); };
  assert.deepEqual(await ask('item/commandExecution/requestApproval', { decision: 'approved' }), { decision: 'accept' });
  assert.deepEqual(await ask('item/commandExecution/requestApproval', { decision: 'approved', scope: 'session' }), { decision: 'acceptForSession' });
  assert.deepEqual(await ask('item/fileChange/requestApproval', { decision: 'rejected' }), { decision: 'decline' });
  assert.deepEqual(await ask('item/fileChange/requestApproval', { decision: 'cancelled' }), { decision: 'cancel' });
  const questions = { questions: [{ id: 'a' }, { id: 'b' }, { id: 'c' }] };
  assert.deepEqual(await ask('item/tool/requestUserInput', { answers: { a: { kind: 'single', option_id: '测试' }, b: { kind: 'multiWithOther', option_ids: ['x'], other_text: ' 补充 ' }, c: { kind: 'skipped' } } }, questions),
    { answers: { a: { answers: ['测试'] }, b: { answers: ['x', '补充'] }, c: { answers: [] } } });
  assert.equal(approvals.size, 0);
});

