import { aiTool, clients, command, hub, open, pool, releaseCodexReader } from '../src/native/service';
import { native, emit } from '../src/native/platform';
import { ChatSync } from '../src/relay/sync';
import { emptyConversation, type Conversation } from '../src/core/kimi';
import { localAgentIDs } from '../src/core/local-launch';

import { approvalFor, approvalIdentity, decisionFor, validateModel } from './controls';

const answering = new Set<string>();
function features(key: string) {
  const row = hub.session(key),
    device = hub.device(row.deviceId);
  if (device.access !== 'ready') throw Error('该设备尚未配对');
  const entry = pool.get(key);
  const caps = entry?.capabilities;
  return {
    provider: row.provider,
    online: device.status === 'online',
    readOnly: caps?.readOnly,
    models: caps?.models || [],
    workspaceDiff: !!caps?.workspaceDiff && !!row.cwd,
    files: !!caps?.files,
    images: !!caps?.images,
    model: entry?.conversation.model,
    effort: entry?.conversation.effort,
    approvals: (entry?.conversation.interactions || [])
      .map((f) => approvalFor(row.provider, f))
      .filter(Boolean),
  };
}
const watches = new Map<string, () => void>();
async function dispatch(method: string, params: any) {
  if (method === 'features') return features(params.key);
  if (method === 'dshDispatch') {
    return aiTool('create_task', params, true, params.source, { attachments: params.attachments });
  }
  if (method === 'index') return hub.snapshot();
  if (method === 'localAgent') {
    if (!localAgentIDs.includes(params.id) || typeof params.enabled !== 'boolean')
      throw new Error('无效的本机 Agent');
    return command('saveSettings', { localAgent: { id: params.id, enabled: params.enabled } });
  }
  if (method === 'unwatch') {
    watches.get(params.key)?.();
    watches.delete(params.key);
    releaseCodexReader(params.key);
    return null;
  }
  if (['send', 'steer', 'stop', 'answer'].includes(method)) {
    const row = hub.session(params.key),
      device = hub.device(row.deviceId);
    if (device.access !== 'ready' || device.status !== 'online') throw new Error('设备离线或尚未配对');
    const entry = open(params.key);
    if (entry.capabilities.readOnly) throw new Error(entry.capabilities.readOnly);
    if (method === 'send' && params.options?.model)
      validateModel(
        (await pool.ready(entry)).capabilities.models,
        params.options.model,
        params.options.effort,
      );
    if (method === 'answer') {
      const pending = features(params.key).approvals.find((a) => a?.id === params.interaction);
      if (!pending || approvalIdentity(pending.request) !== params.expected)
        throw Error('审批已过期，请重新查看当前请求');
      const body = decisionFor(pending, params.decision, params.scope, params.feedback);
      const token = JSON.stringify([params.key, params.interaction]);
      if (answering.has(token)) throw Error('这条审批正在提交');
      answering.add(token);
      try {
        return await command('answer', { key: params.key, interaction: pending.id, body });
      } finally {
        answering.delete(token);
      }
    }
  }
  if (method !== 'watch' && method !== 'history') return command(method, params);
  const key = params.key,
    row = hub.session(key),
    device = hub.device(row.deviceId);
  if (device.access !== 'ready') throw new Error('请先完成设备配对');
  const client = clients[row.provider];
  if (method === 'history') return client.older(device.remoteId, row.remoteId, params.agent, params.ordinal);
  watches.get(key)?.();
  const sync = new ChatSync();
  let closed = false,
    timer: ReturnType<typeof setTimeout> | undefined,
    stop: (() => void) | undefined;
  let status = '正在连接',
    conversation = emptyConversation(),
    received = false;
  const close = () => {
    closed = true;
    clearTimeout(timer);
    stop?.();
  };
  watches.set(key, close);
  let lastFeatures = '';
  function publish() {
    timer = undefined;
    if (closed || !hub.findSession(key)) return;
    const next = features(key),
      signature = JSON.stringify(next);
    emit('dshChat', {
      key,
      status,
      received,
      patch: sync.next(conversation),
      ...(signature !== lastFeatures && { features: next }),
    });
    lastFeatures = signature;
  }
  function schedule() {
    if (!closed && !timer) timer = setTimeout(publish, 40);
  }
  try {
    const cached = await native<{ conversation: Conversation } | null>('conversationCacheRead', {
      key,
    }).catch(() => null);
    if (closed) return null;
    if (cached?.conversation) conversation = { ...cached.conversation, interactions: [], error: undefined };
    if (device.status !== 'online' && row.provider !== 'claude' && row.provider !== 'qoder') {
      status = '设备离线';
      received = true;
      publish();
      return null;
    }
    open(key);
    function readPool() {
      const entry = pool.get(key);
      status = entry?.status || '会话已断开';
      if (entry?.loaded || entry?.conversation.turns.length || entry?.conversation.error) {
        conversation = entry.conversation;
        received = true;
      }
      if (!['正在连接', '已连接'].includes(status)) received = true;
      schedule();
    }
    stop = pool.observe(key, readPool);
    readPool();
    return null;
  } catch (error) {
    close();
    watches.delete(key);
    throw error;
  }
}
Object.assign(globalThis, {
  agentDispatch(id: string, method: string, raw: string) {
    void dispatch(method, JSON.parse(raw)).then(
      (result) => emit('response', { id, result: result ?? null }),
      (error) => emit('response', { id, error: error instanceof Error ? error.message : String(error) }),
    );
  },
});
