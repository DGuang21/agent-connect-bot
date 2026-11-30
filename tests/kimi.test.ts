import { test } from 'node:test';
import assert from 'node:assert/strict';
import { emptyConversation, reduceFrame, KimiClient, type Runtime } from '../src/core/kimi';
test('snapshot after reconnect replaces partial deltas; final item is authoritative', () => {
  const snapshot = { type: 'turns', agent_id: 'main', has_more: false, turns: [{ turn_id: 't', ordinal: 1, items: [{ item_id: 'i', type: 'assistant_message', text: 'Hello' }] }] };
  let state = reduceFrame(emptyConversation(), snapshot);
  state = reduceFrame(state, { type: 'item.delta', turn_id: 't', item_id: 'i', field: 'text', delta: '!' });
  assert.equal(state.turns[0].items[0].text, 'Hello!');
  state = reduceFrame(state, snapshot);
  assert.equal(state.turns[0].items[0].text, 'Hello');
  state = reduceFrame(state, { type: 'item.ended', turn_id: 't', item: { item_id: 'i', type: 'assistant_message', text: 'Hello world' } });
  assert.equal(state.turns[0].items.length, 1);
  assert.equal(state.turns[0].items[0].text, 'Hello world');
});
test('repeated approval frames do not duplicate and ended approvals disappear', () => {
  const frame = { type: 'interaction', interaction_id: 'a', status: 'pending' };
  let state = reduceFrame(reduceFrame(emptyConversation(), frame), frame);
  assert.equal(state.interactions.length, 1);
  state = reduceFrame(state, { ...frame, status: 'ended' });
  assert.equal(state.interactions.length, 0);
});
test('concurrent requests share one token refresh and preserve prompt id on retry', async () => {
  let refreshes = 0; const requests: any[] = [];
  const io: Runtime = {
    uuid: () => 'device', load: async () => ({ accessToken: 'expired', refreshToken: 'refresh', expiresAt: 0, deviceId: 'device' }), save: async () => {}, socket: () => { throw new Error('unused'); },
    request: async (url, options) => {
      if (url.includes('/oauth/token')) { refreshes++; await new Promise(resolve => setTimeout(resolve, 10)); return { status: 200, text: JSON.stringify({ access_token: 'new', refresh_token: 'next', expires_in: 900 }) }; }
      requests.push(options); return { status: 200, text: JSON.stringify({ code: 0, data: {} }) };
    },
  };
  const client = new KimiClient(io); await client.restore();
  await Promise.all([client.devices(), client.send('host', 'session', 'hi', 'stable-id')]);
  assert.equal(refreshes, 1);
  assert.equal(requests[1].headers.Authorization, 'Bearer new');
  assert.equal(JSON.parse(requests[1].body).prompt_id, 'stable-id');
});

test('stop uses :cancel when the host advertises it and falls back to :abort; steer posts to /steer', async () => {
  const run = async (paths: Record<string, unknown>) => {
    const calls: { url: string; body?: string }[] = [];
    const io: Runtime = {
      uuid: () => 'device', load: async () => ({ accessToken: 'token', refreshToken: 'refresh', expiresAt: Date.now() + 3600000, deviceId: 'device' }), save: async () => {}, socket: () => { throw new Error('unused'); },
      request: async (url, options) => {
        calls.push({ url, body: options?.body });
        if (url.endsWith('/openapi.json')) return { status: 200, text: JSON.stringify({ paths }) };
        return { status: 200, text: JSON.stringify({ code: 0, data: {} }) };
      },
    };
    const client = new KimiClient(io); await client.restore();
    await client.abort('host', 'sess');
    await client.steer('host', 'sess', 'change course', 'steer-1');
    return calls.filter(c => !c.url.endsWith('/openapi.json'));
  };
  const modern = await run({ '/api/v1/sessions/{session_id}:cancel': { post: {} }, '/api/v1/sessions/{session_id}/steer': { post: {} } });
  assert.match(modern[0].url, /\/sessions\/sess:cancel$/);
  assert.deepEqual(JSON.parse(modern[0].body!), { include_background: true });
  assert.match(modern[1].url, /\/sessions\/sess\/steer$/);
  assert.deepEqual(JSON.parse(modern[1].body!), { prompt_id: 'steer-1', content: [{ type: 'text', text: 'change course' }] });
  const legacy = await run({ '/api/v1/sessions/{session_id}:abort': { post: {} } });
  assert.match(legacy[0].url, /\/sessions\/sess:abort$/);
  assert.deepEqual(JSON.parse(legacy[0].body!), {});
});
