import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DispatchJournal, type DispatchRecord } from '../src/core/dispatch-journal';
import { emptyConversation } from '../src/core/kimi';

const row = (id: string, source = 'source-a'): DispatchRecord => ({ id, source, requestKey: 'one', deviceId: 'device', deviceName: 'Mac', provider: 'kimi', cwd: '/project', prompt: 'work', reason: 'local build', status: 'submitting', createdAt: 1, updatedAt: 1, taskId: 'target-' + id });
test('Dispatch identity survives restart, isolates sources, and rejects changed duplicate requests', () => {
  let saved: DispatchRecord[] = [];
  const journal = new DispatchJournal(rows => { saved = JSON.parse(JSON.stringify(rows)); });
  journal.add(row('a')); journal.add(row('b', 'source-b'));
  const restored = new DispatchJournal(() => {}); restored.restore(saved);
  assert.equal(restored.rows[0].status, 'unknown');
  assert.equal(restored.previous('source-b', 'one', { deviceId: 'device', cwd: '/project', prompt: 'work' })?.id, 'b');
  assert.throws(() => restored.previous('source-a', 'one', { deviceId: 'other', cwd: '/project', prompt: 'work' }), /different task/);
  assert.equal(restored.previous('unrelated', 'one', { deviceId: 'device', cwd: '/project', prompt: 'work' }), undefined);
});
test('Dispatch tracks approvals and completion, never treats accepted or empty idle as complete', () => {
  const journal = new DispatchJournal(() => {}); journal.add(row('a')); journal.update('a', { status: 'accepted' });
  const c = emptyConversation();
  journal.event('target-a', c, { type: 'turns', turns: [], has_more: false }); assert.equal(journal.rows[0].status, 'accepted');
  c.turns = [{ turn_id: 't', ordinal: 0, status: 'running', items: [] }]; journal.event('target-a', c, { type: 'turn.started' }); assert.equal(journal.rows[0].status, 'running');
  c.interactions = [{ interaction_id: 'i', kind: 'approval', request: {} }]; journal.event('target-a', c, { type: 'interaction' }); assert.equal(journal.rows[0].status, 'needs_attention');
  c.interactions = []; c.turns[0].status = 'ended'; c.turns[0].items = [{ item_id: 'answer', type: 'assistant_message', text: 'done' }];
  journal.event('target-a', c, { type: 'turn.ended', turn: c.turns[0] }); assert.equal(journal.rows[0].status, 'completed'); assert.equal(journal.rows[0].summary, 'done');
  c.turns[0].status = 'interrupted'; journal.event('target-a', c, { type: 'turn.ended', turn: c.turns[0] }); assert.equal(journal.rows[0].status, 'stopped');
  c.error = 'failed'; journal.event('target-a', c, { type: 'turns.failed' }); assert.equal(journal.rows[0].status, 'failed');
});
