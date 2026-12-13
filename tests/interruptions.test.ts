import assert from 'node:assert/strict';
import test from 'node:test';
import { History } from '../dsh-plugin/history.mjs';
import { codexItem, codexTurn } from '../src/core/codex';
import { emptyConversation, reduceFrame, type Turn } from '../src/core/kimi';
import { ChatSync } from '../src/relay/sync';

const user = { type: 'userMessage', id: 'u', content: [{ text: '请继续' }] };
const answer = { type: 'agentMessage', id: 'a', text: '看到这里' };
const turn = (status: string, items: unknown[], itemsView = 'full') => codexTurn({ status, itemsView, id: 't', items }, 0);
const replay = (t: Turn) => ({ type: 'turns', agent_id: 'main', turns: [t], has_more: false });
const running = reduceFrame(emptyConversation(), replay(turn('inProgress', [user, { ...answer, text: '' }])));
const partial = reduceFrame(running, { type: 'item.delta', turn_id: 't', item_id: 'a', field: 'text', delta: answer.text });
const stopped = turn('interrupted', [user]);
const history = () => new History({ id: 'device/session', provider: 'codex' });

test('Codex stop, full reread, cache reopen and next prompt commit the partial reply once in DSH', () => {
  const h = history(), sync = new ChatSync();
  h.update({ received: true, patch: sync.next(partial) });
  assert.equal((h.active as { text: string } | null)?.text, answer.text);
  let c = reduceFrame(partial, { type: 'turn.ended', turn: turn('interrupted', [], 'notLoaded') });
  const frames = h.update({ received: true, patch: sync.next(c) });
  assert.ok(frames.some((f: any) => f.frame?.outcome?.kind === 'committed'));
  assert.equal(h.records.at(-1).data.reason.kind, 'aborted');
  for (const history_replay of [false, true]) {
    c = reduceFrame(c, { ...replay(stopped), history_replay });
    h.update({ received: true, patch: sync.next(c) });
  }
  c = reduceFrame(JSON.parse(JSON.stringify(c)), replay(stopped));
  const reopened = history();
  reopened.update({ received: true, patch: { reset: c } });
  c = reduceFrame(c, { type: 'turn.started', turn: { ...turn('inProgress', [user]), turn_id: 'second', ordinal: 1 } });
  h.update({ received: true, patch: sync.next(c) });
  for (const view of [h, reopened]) {
    assert.deepEqual(view.records.filter((r: any) => r.type === 'assistant/message').map((r: any) => r.data.message.content[0].text), [answer.text]);
  }
});
test('empty item end and truncated cancel retain the delta, authoritative final text and deletions win', () => {
  const ended = reduceFrame(partial, { type: 'item.ended', turn_id: 't', item: codexItem({ ...answer, text: '' }) });
  const kimi = reduceFrame(ended, { type: 'turn.ended', turn: { ...stopped, outcome: 'cancelled' } });
  assert.equal(kimi.turns[0].items.at(-1)?.text, answer.text);
  assert.equal(reduceFrame(kimi, replay(turn('completed', [user]))).turns[0].items.at(-1)?.text, answer.text);
  for (const [id, text, expected] of [['a', '看', answer.text], ['new', '看', answer.text], ['new', answer.text, answer.text], ['a', '更正', '更正']]) {
    const items = reduceFrame(kimi, replay(turn('interrupted', [user, { ...answer, id, text }]))).turns[0].items;
    assert.equal(items.length, 2);
    assert.equal(items[1].text, expected);
  }
  const removed = reduceFrame(partial, { type: 'item.removed', turn_id: 't', item_id: 'a' });
  assert.equal(reduceFrame(removed, replay(stopped)).turns[0].items.length, 1);
  assert.equal(reduceFrame(partial, replay(turn('completed', [user]))).turns[0].items.length, 1);
  assert.equal(reduceFrame(kimi, { type: 'turns', turns: [] }).turns.length, 0);
  assert.equal(reduceFrame(partial, replay({ ...stopped, turn_id: 'different' })).turns[0].items.length, 1);
});

test('DSH commits each response in its own step before later matches reach the renderer', () => {
  for (const outcome of ['interrupted', 'completed', 'delayed-stop']) {
    const h = history();
    const intro = { ...answer, id: 'intro', text: '先检查一下' };
    const tool = { type: 'commandExecution', id: 'tool', command: 'pwd', status: 'completed', aggregatedOutput: 'test' };
    const items = [user, intro, tool, answer];
    const live = turn('inProgress', items);
    const second = { ...turn('inProgress', [user]), turn_id: 'second', ordinal: 1 };
    h.update({ received: true, patch: { reset: { ...emptyConversation(), turns: [live] } } });
    const active = h.active as any;
    assert.equal(active.step, 2);
    const settled = outcome === 'delayed-stop' ? live : turn(outcome, items);
    const frames = h.update({ received: true, patch: { reset: { ...emptyConversation(), turns: [settled, second] } } });
    const commit = frames.findIndex((f: any) => f.event?.type === 'assistant/message');
    assert.ok(commit >= 0);
    const record = (frames[commit] as any).event;
    assert.equal(record.data.step, 2);
    assert.equal(!!record.data.interrupted, outcome !== 'completed');
    const end = (frames[commit + 1] as any).frame;
    assert.equal(end.attemptId, active.id);
    assert.equal(end.outcome.seq, record.seq);
    assert.equal((frames[commit + 2] as any).event.type, 'step/end');
    assert.equal(h.active, null);
    const view = () => h.records.filter((r: any) => r.type === 'assistant/message').map((r: any) => [r.data.step, r.data.message.content[0].text]);
    assert.deepEqual(view(), [[1, intro.text], [2, answer.text]]);
    if (outcome !== 'completed') {
      h.update({ received: true, patch: { reset: { ...emptyConversation(), turns: [turn('interrupted', [user, intro, tool]), second] } } });
      assert.deepEqual(view(), [[1, intro.text], [2, answer.text]]);
    }
  }
});
