import type { Frame } from './kimi';

export type UsageRecord = {
  id: string; provider: string; session: string; agentID: string; agentName: string; channel: string; model: string;
  input: number; output: number; cached: number; total: number; timestamp?: number; start?: number;
  source: string; kind: 'event' | 'snapshot';
  cacheWrite?: number;
  modelBasis?: 'session';
};
export type UsageIdentity = Pick<UsageRecord, 'provider' | 'session' | 'agentID' | 'agentName' | 'channel'>;
// Kimi sends the selected model in a separate agent frame, not in turn.usage.
// This is only a session reference; it cannot prove the model of old turns.
export function sessionModelFromFrame(identity: UsageIdentity, frame: Frame) {
  if (identity.provider.replace(/-local$/, '') !== 'kimi' || frame.type !== 'agent' || frame.agent_id !== 'main' || frame.session_id !== identity.session || typeof frame.model !== 'string' || !frame.model.trim() || frame.model.length > 500) return;
  return { provider: 'kimi', session: identity.session, agentID: identity.agentID, model: frame.model.trim() };
}
const count = (v: unknown) => typeof v === 'number' && Number.isFinite(v) && v >= 0 ? Math.floor(v) : 0;
const time = (v: unknown) => { const n = typeof v === 'number' ? v < 1e12 ? v * 1000 : v : typeof v === 'string' ? Date.parse(v) : NaN; return Number.isFinite(n) ? n / 1000 : undefined; };

// Keep context-window occupancy out of spend. Cache hits are a subset of input,
// except Anthropic/Kimi where the protocol explicitly reports disjoint inputs.
export function normalizeTokens(value: any, format: 'codex' | 'claude' | 'kimi' | 'openai') {
  if (!value || typeof value !== 'object') return;
  let input: number, output: number, cached: number, total: number;
  if (format === 'kimi') {
    if (!['input_other', 'output', 'input_cache_read', 'input_cache_creation'].some(k => typeof value[k] === 'number')) return;
    cached = count(value.input_cache_read); input = count(value.input_other) + cached + count(value.input_cache_creation); output = count(value.output); total = input + output;
  } else if (format === 'claude') {
    if (typeof value.input_tokens !== 'number' && typeof value.output_tokens !== 'number') return;
    cached = count(value.cache_read_input_tokens); input = count(value.input_tokens) + cached + count(value.cache_creation_input_tokens); output = count(value.output_tokens); total = input + output;
  } else {
    const i = format === 'openai' ? value.prompt_tokens : value.inputTokens ?? value.input_tokens;
    const o = format === 'openai' ? value.completion_tokens : value.outputTokens ?? value.output_tokens;
    const t = value.totalTokens ?? value.total_tokens;
    if (typeof i !== 'number' && typeof o !== 'number' && typeof t !== 'number') return;
    input = count(i); output = count(o); total = count(t) || input + output;
    cached = count(format === 'openai' ? value.prompt_tokens_details?.cached_tokens : value.cachedInputTokens ?? value.cached_input_tokens);
  }
  return { input, output, cached: Math.min(input, cached), total };
}

export function recordsFromFrame(identity: UsageIdentity, frame: Frame): UsageRecord[] {
  const base = { ...identity, provider: identity.provider.replace(/-local$/, ''), source: 'protocol', model: '未归属模型' };
  if (frame.type === 'acp.usage') {
    const tokens = acpTokens(frame.usage);
    return tokens ? [{ ...base, ...tokens, source: 'protocol:acp', id: `${base.provider}/${base.agentID}/${base.session}/acp-usage`, kind: 'snapshot',
      model: typeof frame.model === 'string' && frame.model.trim() ? frame.model : base.model, modelBasis: 'session' }] : [];
  }
  if (base.provider === 'codex' && frame.type === 'usage') {
    const tokens = normalizeTokens(frame.usage?.total, 'codex');
    // The server's initial thread total includes earlier turns without timestamps
    // or per-model attribution. Keep it explicitly as an undated snapshot.
    return tokens ? [{ ...base, ...tokens, cacheWrite: count(frame.usage?.total?.cacheWriteInputTokens), id: `codex/${base.session}/snapshot`, kind: 'snapshot' }] : [];
  }
  if (base.provider === 'claude' && frame.type === 'message.usage') {
    const tokens = normalizeTokens(frame.usage, 'claude');
    return tokens && frame.message_id ? [{ ...base, ...tokens, cacheWrite: count(frame.usage?.cache_creation_input_tokens), model: frame.model || base.model, timestamp: time(frame.timestamp), id: `claude/${base.session}/${frame.message_id}`, kind: 'event' }] : [];
  }
  if (base.provider === 'kimi') {
    const turns = frame.type === 'turns' ? frame.turns || [] : frame.turn ? [frame.turn] : [];
    return turns.flatMap((turn: any) => {
      const tokens = normalizeTokens(turn.usage, 'kimi');
      return tokens && turn.turn_id ? [{ ...base, ...tokens, cacheWrite: count(turn.usage?.input_cache_creation), model: typeof turn.model === 'string' && turn.model ? turn.model : base.model, id: `kimi/${base.session}/${turn.turn_id}`, timestamp: time(turn.ended_at || turn.started_at), kind: 'event' as const }] : [];
    });
  }
  return [];
}

export function acpTokens(value: any) {
  if (!value || typeof value !== 'object') return;
  const valid = (v: unknown): v is number => typeof v === 'number' && Number.isSafeInteger(v) && v >= 0;
  const { inputTokens: i, outputTokens: output, totalTokens: total } = value;
  const cached = value.cachedReadTokens ?? 0, cacheWrite = value.cachedWriteTokens ?? 0;
  if (![i, output, total, cached, cacheWrite].every(valid) || total <= 0 || i + output > total) return;
  // Hermes embedded ACP includes cache in input; its gateway ACP sends
  // canonical uncached input. Reconcile only when the explicit total proves
  // which accounting shape was sent. Never count thoughtTokens twice.
  if (total === i + output && cached + cacheWrite <= i) return { input: i, output, total, cached, cacheWrite };
  if (total === i + output + cached + cacheWrite) return { input: i + cached + cacheWrite, output, total, cached, cacheWrite };
  // An extension may include additional categories. Preserve the authoritative
  // total without inventing their price buckets.
  return { input: 0, output: 0, cached: 0, cacheWrite: 0, total };
}
