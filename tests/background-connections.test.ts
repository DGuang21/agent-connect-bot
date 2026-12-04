import { test } from 'node:test';
import assert from 'node:assert/strict';
import { BackgroundConnections, warmConversationKeys } from '../src/core/background-connections';
import { ConversationPool } from '../src/core/conversation-pool';
import { noCapabilities, type ChatAgent } from '../src/core/agent';
import type { HubDevice, HubSnapshot } from '../src/core/hub';
import { emptyConversation } from '../src/core/kimi';

const device = (id: string, overrides = {}): HubDevice => ({ id, remoteId: id, name: id, provider: 'codex', status: 'online', access: 'ready', loading: false, ...overrides });
test('Background device subscriptions start without selecting a chat and are shared until revoked', () => {
  const opened: any[] = [], closed: string[] = [], events: any[] = [];
  const client = { watch(d: string, session: string | undefined, frame: any, status: any) { opened.push({ d, session, frame }); status('已连接'); return () => closed.push(d); } } as unknown as ChatAgent;
  const keeper = new BackgroundConnections(() => client, (d, f) => events.push([d.id, f]));
  const devices = [device('a'), device('b', { provider: 'kimi' }), device('unpaired', { access: 'pairing-required' }), device('off', { status: 'offline' }), device('local', { provider: 'claude' })];
  keeper.reconcile(devices); keeper.reconcile(devices);
  assert.deepEqual(opened.map(x => [x.d, x.session]), [['a', undefined], ['b', undefined]]);
  assert.ok(keeper.snapshot().every(x => x.status === '已连接'));
  keeper.reconcile([devices[1]]); opened[0].frame({ type: 'session' });
  assert.deepEqual(closed, ['a']); assert.equal(events.length, 0);
  keeper.closeAll(); assert.deepEqual(closed, ['a', 'b']);
});
test('Warm selection retains every live task, bounds idle chats and never walks the archive', () => {
  const snapshot: HubSnapshot = { accounts: [], devices: [device('a'), device('b', { provider: 'claude' })], hasMore: true, refreshing: false, sessions: Array.from({ length: 20 }, (_, i) => ({ id: String(i), remoteId: String(i), deviceId: i < 2 ? 'b' : 'a', provider: i < 2 ? 'claude' : 'codex', title: '', preview: '', cwd: '/', updatedAt: '', isRunning: i < 8, needsAttention: false, cached: false })) };
  const keys = warmConversationKeys(snapshot, ['15', '16', '17', '18', '19'], '14', 4);
  assert.ok(snapshot.sessions.filter(s => s.isRunning).every(s => keys.includes(s.id)));
  assert.deepEqual(keys.slice(8), ['14', '15', '16', '17']);
  snapshot.devices[0].access = 'unknown';
  assert.deepEqual(warmConversationKeys(snapshot, ['15'], '', 4), ['0', '1']);
});
test('Cache hydrates while disconnected, never enables sending, and live snapshots replace it', async () => {
  let receive: any, status: any, closed = 0;
  const client = { watch(_d: string, _s: string, f: any, s: any) { receive = f; status = s; return () => closed++; } } as unknown as ChatAgent;
  const pool = new ConversationPool(() => {}, 1), entry = pool.open('a', client, 'd', 'a', '/');
  pool.hydrate('a', { capabilities: noCapabilities(), conversation: { ...emptyConversation(), turns: [{ turn_id: 'old', ordinal: 0, items: [] }], interactions: [{ interaction_id: 'stale' }] } });
  assert.equal(entry.conversation.turns[0].turn_id, 'old'); assert.deepEqual(entry.conversation.interactions, []); assert.equal(entry.loaded, false);
  const ready = pool.ready(entry, 1000);
  receive({ type: 'turns', turns: [], has_more: false }); status('已连接');
  await ready; assert.deepEqual(entry.conversation.turns, []);
  pool.hydrate('a', { capabilities: noCapabilities(), conversation: { ...emptyConversation(), turns: [{ turn_id: 'stale', ordinal: 0, items: [] }] } });
  assert.deepEqual(entry.conversation.turns, []);
  pool.protect('a'); pool.open('b', client, 'd', 'b', '/'); assert.equal(pool.get('a'), entry);
  pool.closeAll(); assert.equal(closed, 2);
});

test('the visible side chat shares the pool without displacing the main conversation', () => {
  const pool = new ConversationPool(() => {}, 2);
  const client = { watch: () => () => {} } as unknown as ChatAgent;
  const open = (id: string) => pool.open(id, client, 'device', id, '/workspace');
  const main = open('main');
  pool.protect('main');
  const side = open('side');
  pool.protectSide('side');
  open('background');
  assert.equal(pool.get('main'), main);
  assert.equal(pool.get('side'), side);
  pool.protectSide('');
  open('next');
  assert.equal(pool.get('side'), undefined);
  assert.equal(pool.get('main'), main);
});
