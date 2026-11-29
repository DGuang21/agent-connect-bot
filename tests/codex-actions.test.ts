import { test } from 'node:test';
import assert from 'node:assert/strict';
import { CodexClient, type CodexIO } from '../src/core/codex';
import { reduceFrame, emptyConversation } from '../src/core/kimi';

// Local Codex app-server fake: records RPCs and answers per method.
function local(handlers: Record<string, (params: any) => any>) {
  const calls: { method: string; params: any }[] = []; const listeners = new Set<(m: any) => void>();
  const stream = {
    rpc: async (method: string, params: any) => { calls.push({ method, params }); const h = handlers[method]; if (!h) throw Object.assign(new Error('Method not found'), { code: -32601 }); return h(params); },
    notify() {}, respond() {}, subscribe: (l: (m: any) => void) => { listeners.add(l); return () => listeners.delete(l); }, subscribeClose: () => () => {}, close() {},
  };
  const client = new CodexClient({ uuid: () => 'id' } as unknown as CodexIO, { available: async () => true, connect: async () => stream as any });
  return { client, calls, emit: (m: any) => { for (const l of listeners) l(m); } };
}

test('review/start, gitDiffToRemote and rollback send the documented parameters', async () => {
  const f = local({ 'review/start': () => ({ turn: { id: 't' }, reviewThreadId: 'review-thread' }), gitDiffToRemote: () => ({ sha: 'abc', diff: 'diff --git a/x b/x' }), 'thread/rollback': () => ({ thread: {} }) });
  assert.deepEqual(await f.client.review('localhost', 'thread', { type: 'baseBranch', branch: 'main' }, true), { reviewThreadId: 'review-thread' });
  assert.deepEqual(f.calls.at(-1), { method: 'review/start', params: { threadId: 'thread', target: { type: 'baseBranch', branch: 'main' }, delivery: 'detached' } });
  assert.deepEqual(await f.client.workspaceDiff('localhost', '/repo'), { sha: 'abc', diff: 'diff --git a/x b/x' });
  await f.client.rollback('localhost', 'thread', 2);
  assert.deepEqual(f.calls.at(-1), { method: 'thread/rollback', params: { threadId: 'thread', numTurns: 2 } });
  await assert.rejects(f.client.rollback('localhost', 'thread', 0), /轮数/);
});

test('steer requires the active turn and passes it as a precondition', async () => {
  const f = local({ 'turn/steer': () => ({ turnId: 'turn-1' }), 'thread/resume': () => ({}), 'thread/turns/list': () => ({ data: [{ id: 'turn-1', status: 'inProgress', items: [] }], nextCursor: null }), 'thread/goal/get': () => ({ goal: null }) });
  await assert.rejects(f.client.steer('localhost', 'thread', 'more', 'm1'), /没有正在运行/);
  await new Promise<void>(resolve => { f.client.watch('localhost', 'thread', () => {}, status => { if (status === '已连接') resolve(); }); });
  await f.client.steer('localhost', 'thread', 'more', 'm1');
  const call = f.calls.find(c => c.method === 'turn/steer')!;
  assert.equal(call.params.expectedTurnId, 'turn-1'); assert.equal(call.params.clientUserMessageId, 'm1'); assert.equal(call.params.input[0].text, 'more');
});

test('an unknown method is hidden for the rest of the connection', async () => {
  const f = local({});
  await assert.rejects(f.client.workspaceDiff('localhost', '/repo'), /不支持/);
  await assert.rejects(f.client.workspaceDiff('localhost', '/repo'), /不支持/);
  assert.equal(f.calls.filter(c => c.method === 'gitDiffToRemote').length, 1);
});

test('turn diff frames are stored per turn and replaced by later updates', () => {
  let state = reduceFrame(emptyConversation(), { type: 'turn.diff', turn_id: 't1', diff: 'a' });
  state = reduceFrame(state, { type: 'turn.diff', turn_id: 't1', diff: 'b' });
  state = reduceFrame(state, { type: 'turn.diff', turn_id: 't2', diff: 'c' });
  assert.deepEqual(state.diffs, { t1: 'b', t2: 'c' });
});
