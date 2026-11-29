import { test } from 'node:test';
import assert from 'node:assert/strict';
import { NativeChatProjection } from '../src/core/native-chat-projection';
import { emptyConversation, reduceFrame } from '../src/core/kimi';
import { codexItem } from '../src/core/codex';

test('native projection transmits only changed messages, including in-place ACP updates', () => {
  const projection = new NativeChatProjection();
  const item = { item_id: 'i', type: 'assistant_message', text: 'initial' };
  const state = { ...emptyConversation(), turns: [{ turn_id: 't', ordinal: 1, items: [item] }] };
  assert.equal(projection.project('one', state).turns[0].items[0].text, 'initial');
  assert.equal(projection.project('one', state).turns[0].items[0].native_ref, true);
  item.text += ' delta';
  assert.equal(projection.project('one', state).turns[0].items[0].text, 'initial delta');
  assert.equal(projection.project('two', state).turns[0].items[0].text, 'initial delta');
  projection.reset();
  assert.equal(projection.project('two', state).turns[0].items[0].text, 'initial delta');
});
test('projection retains authoritative ordering, removes old messages and resets references after removal', () => {
  const projection = new NativeChatProjection(), old = { turn_id: 'old', ordinal: 0, items: [{ item_id: 'same', type: 'user_message', text: 'older' }] }, current = { turn_id: 'new', ordinal: 1, items: [{ item_id: 'same', type: 'assistant_message', text: 'answer' }] };
  projection.project('s', { ...emptyConversation(), turns: [current] });
  const result = projection.project('s', { ...emptyConversation(), turns: [old, current] });
  assert.equal(result.turns[0].items[0].text, 'older'); assert.equal(result.turns[1].items[0].native_ref, true);
  projection.project('s', emptyConversation());
  assert.equal(projection.project('s', { ...emptyConversation(), turns: [old] }).turns[0].items[0].text, 'older');
});
test('resume-only ACP snapshots preserve cached history while true snapshots can remove it', () => {
  const old = { turn_id: 'saved', ordinal: 0, items: [{ item_id: 'm', type: 'user_message', text: 'saved question' }] };
  const cached = { ...emptyConversation(), turns: [old] };
  assert.deepEqual(reduceFrame(cached, { type: 'turns', turns: [], history_replay: false }).turns, [old]);
  assert.equal(reduceFrame(cached, { type: 'turns', turns: [], history_replay: true }).turns.length, 0);
  const next = { turn_id: 'new', ordinal: 1, items: [{ item_id: 'new', type: 'assistant_message', text: 'reply' }] };
  const merged = reduceFrame(cached, { type: 'turns', turns: [next], history_replay: false });
  assert.deepEqual(merged.turns.map(t => t.turn_id), ['saved', 'new']);
  assert.equal(reduceFrame(merged, { type: 'turns', turns: [next], history_replay: false }).turns.length, 2);
});
test('Codex preserves commentary and final phases for native response grouping', () => {
  assert.equal(codexItem({ id: 'a', type: 'agentMessage', text: 'working', phase: 'commentary' }).phase, 'commentary');
  assert.equal(codexItem({ id: 'b', type: 'agentMessage', text: 'done', phase: 'final_answer' }).phase, 'final_answer');
});


test('Native conversation keeps model metadata separate from message content', () => {
  let conversation = reduceFrame(emptyConversation(), { type: 'agent', agent_id: 'main', model: 'kimi-k2' });
  assert.equal(conversation.model, 'kimi-k2');
  conversation = reduceFrame(conversation, { type: 'agent', agent_id: 'worker', model: 'other' });
  assert.equal(conversation.model, 'kimi-k2');
  conversation = reduceFrame(conversation, { type: 'model', model: 'gpt-6.2-sol' });
  assert.equal(conversation.model, 'gpt-6.2-sol');
  assert.equal(conversation.turns.length, 0);
});
