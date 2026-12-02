import { test } from 'node:test';
import assert from 'node:assert/strict';
import type { ProcessTransport } from '../src/core/stdio';
import { ClaudeClient } from '../src/core/claude';

// Qoder CLI runs through the same stream protocol client as Claude Code; only
// its label, launch arguments and session store differ.
const id = '11111111-1111-4111-8111-111111111111';
const stored = [{ id, title: 'Refactor login', last_prompt: 'Refactor login', cwd: '/tmp', updated_at: '2026-12-02T00:00:00Z' }];
function qoder(transport: ProcessTransport) {
  let serial = 0;
  return new ClaudeClient({
    label: 'Qoder', alias: 'Qoder', sessionArgs: (fresh, session) => [fresh ? '--session-id' : '--resume', session],
    available: async () => true, uuid: () => String(++serial), sessions: async () => stored, history: async () => [], process: async () => transport,
  });
}

test('Qoder resumes with the Agent SDK flags and names its local device', async () => {
  const launched: string[][] = []; let serial = 0;
  const transport: ProcessTransport = { close: () => {}, write: async m => { if (m.type === 'control_request') queueMicrotask(() => transport.onMessage?.({ type: 'control_response', response: { subtype: 'success', request_id: m.request_id, response: {} } })); } };
  const client = new ClaudeClient({ label: 'Qoder', alias: 'Qoder', sessionArgs: (fresh, session) => [fresh ? '--session-id' : '--resume', session], available: async () => true, uuid: () => String(++serial),
    sessions: async () => stored, history: async () => [], process: async (_cwd, args) => { launched.push(args); return transport; } });
  assert.deepEqual(await client.devices(), { devices: [{ device_id: 'localhost', alias: '本机 · Qoder', status: 'online' }] });
  await client.sessions('localhost'); await client.watch('localhost', id, () => {}, () => {});
  await new Promise(resolve => setTimeout(resolve, 20));
  assert.deepEqual(launched.at(-1), ['--resume', id]);
  client.suspend();
});

test('Qoder init exposes slash commands and skills; a signed-out CLI fails the turn instead of hanging', async () => {
  let serial = 0; const frames: any[] = [];
  const transport: ProcessTransport = { close: () => {}, write: async m => { if (m.type === 'control_request') queueMicrotask(() => transport.onMessage?.({ type: 'control_response', response: { subtype: 'success', request_id: m.request_id, response: {} } })); } };
  const client = qoder(transport);
  await client.sessions('localhost');
  const caps = client.watch('localhost', id, f => frames.push(f), () => {});
  await new Promise(resolve => setTimeout(resolve, 20));
  transport.onMessage?.({ type: 'system', subtype: 'init', model: 'auto', session_id: id, slash_commands: ['compact', 'new'], skills: [{ name: 'verify', description: 'Run checks' }, 'simplify'] });
  const capabilities = await client.capabilities('localhost', id);
  assert.deepEqual(capabilities.skills.map(s => s.name), ['compact', 'new', 'verify', 'simplify']);
  assert.equal(capabilities.models[0].id, 'auto');
  transport.onMessage?.({ type: 'assistant', error: 'authentication_failed', message: { content: [{ type: 'text', text: 'Not logged in' }] } });
  assert.match(frames.find(f => f.type === 'turns.failed')?.msg ?? '', /Qoder CLI 未登录/);
  caps(); client.suspend();
});
