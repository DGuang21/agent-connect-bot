import { noCapabilities, type AgentCapabilities, type Attachment, type ChatAgent, type SendOptions } from '../core/agent';
import type { AgentHub, HubSnapshot } from '../core/hub';
import { emptyConversation, interrupted, reduceFrame, retainReplies, type Turn, type Conversation, type Frame } from '../core/kimi';
import { InteractionState, checkedAsyncReply, questionsFor } from '../core/questions';
import { ChatSync, SnapshotSync } from './sync';
import { leadingThrottle } from '../core/throttle';

type Shared = { conversation: Conversation; status: string; listeners: Set<{ frame(frame: Frame): void; status(status: string): void }>; stop?: () => void; pages: Map<number, ReturnType<ChatAgent['older']>> };
// A desktop tab and several phones can read the same conversation. Subscribe
// to the provider once, so a second reader cannot reset Codex's history cursor
// or erase a pending approval in the first reader.
export function shareConversations<T extends ChatAgent>(client: T): T {
  const entries = new Map<string, Shared>(), watch = client.watch.bind(client), older = client.older.bind(client), answer = client.answer.bind(client);
  const identity = (device: string, session?: string) => JSON.stringify([device, session]);
  client.watch = (device, session, onFrame, onStatus) => {
    const key = identity(device, session), listener = { frame: onFrame, status: onStatus };
    let entry = entries.get(key);
    if (!entry) {
      entry = { conversation: emptyConversation(), status: '正在连接', listeners: new Set([listener]), pages: new Map() }; entries.set(key, entry);
      const current = entry;
      current.stop = watch(device, session, frame => {
        if (entries.get(key) !== current) return;
        if (frame.session_id === session) { current.conversation = reduceFrame(current.conversation, frame); if (frame.type === 'turns') current.pages.clear(); }
        for (const l of current.listeners) l.frame(frame);
      }, status => { current.status = status; for (const l of current.listeners) l.status(status); });
    } else {
      entry.listeners.add(listener); onStatus(entry.status);
      const c = entry.conversation;
      if (c.agentId) onFrame({ type: 'turns', session_id: session, agent_id: c.agentId, turns: c.turns, has_more: c.hasMore });
      // task.list replaces a single owner's tasks. Flattening all owners into
      // "main" loses child tasks and can conflate two unrelated task IDs.
      for (const task of [...(c.endedTasks || [])].reverse().concat(c.tasks || []))
        onFrame({ ...task, type: 'task', session_id: session, agent_id: task.agent_id || 'main' });
      for (const frame of c.interactions) onFrame(frame);
      if (c.plan) onFrame({ type: 'plan', session_id: session, entries: c.plan });
      if (c.goal) onFrame({ type: 'goal', session_id: session, goal: c.goal });
    }
    const current = entry;
    return () => { current.listeners.delete(listener); if (!current.listeners.size && entries.get(key) === current) { entries.delete(key); current.stop?.(); } };
  };
  client.older = (device, session, agent, ordinal) => {
    const entry = entries.get(identity(device, session));
    if (!entry) return older(device, session, agent, ordinal);
    let page = entry.pages.get(ordinal);
    if (!page) { page = older(device, session, agent, ordinal); entry.pages.set(ordinal, page); void page.catch(() => entry.pages.delete(ordinal)); }
    return page;
  };
  client.answer = async (device, session, interaction, body) => {
    const result = await answer(device, session, interaction, body), entry = entries.get(identity(device, session));
    if (entry) { const frame = { type: 'interaction', session_id: session, status: 'resolved', interaction_id: interaction }; entry.conversation = reduceFrame(entry.conversation, frame); for (const l of entry.listeners) l.frame(frame); }
    return result;
  };
  return client;
}

export type WorkspaceMethod = 'workspace' | 'deviceOptions' | 'readState' | 'sessionAction' | 'createWorkspace' | 'create' | 'mcpStatus' | 'artifact' | 'quotas' | 'describeDevice';
export type WorkspaceBridge = (method: WorkspaceMethod, params: any) => Promise<any>;
type Upload = { key: string; value: Attachment; field: 'text' | 'data'; content: string; total: number; updated: number };
// `delta` readers (current phones) receive patches; older phone builds get full chat payloads.
type Reader = { codex: boolean; capabilities: AgentCapabilities; uploads: Map<string, Upload>; key: string; status: string; conversation: Conversation; stop?: () => void; timer?: ReturnType<typeof setTimeout>; last: number; generation: number; busy: Set<string>; delta: boolean; chat: ChatSync; list: SnapshotSync; sent: string };
type ReplyCache = {
  read(key: string): Promise<Turn[] | undefined>;
  save(key: string, value: { conversation: Conversation; capabilities: AgentCapabilities }): void;
};
export class RelayWorkspace {
  private readers = new Map<string, Reader>();
  constructor(private hub: AgentHub, private client: (provider: string) => ChatAgent, private event: (peer: string, event: string, data: any) => void, private bridge?: WorkspaceBridge, private changed?: (key: string) => void, private cache?: ReplyCache) {}
  readonly interactions = new InteractionState(key => {
    for (const [peer, r] of this.readers) if (r.key === key) this.publish(peer, r);
    this.changed?.(key);
  });
  join(peer: string) { this.leave(peer); this.readers.set(peer, { codex: false, capabilities: noCapabilities(), uploads: new Map(), key: '', status: '', conversation: emptyConversation(), last: 0, generation: 0, busy: new Set(), delta: false, chat: new ChatSync(), list: new SnapshotSync(), sent: '' }); this.event(peer, 'snapshot', this.hub.snapshot()); }
  leave(peer: string) { const r = this.readers.get(peer); this.readers.delete(peer); if (r) { r.generation++; clearTimeout(r.timer); r.stop?.(); } }
  snapshot(snapshot: HubSnapshot) {
    for (const [peer, r] of this.readers) {
      this.list(peer, r, snapshot);
      if (r.key && !snapshot.sessions.some(s => s.id === r.key)) this.select(peer, '');
      else if (r.key) {
        const d = this.hub.device(this.hub.session(r.key).deviceId);
        if (!r.stop && d.status === 'online' && d.access === 'ready') this.select(peer, r.key);
        else if (r.stop && d.offlineCache) {
          // Only discovery failed. Keep the visible transcript read-only until
          // the device is back. Relay loss and account removal still clear it.
          r.generation++; r.stop(); r.stop = undefined;
          clearTimeout(r.timer); r.timer = undefined; r.uploads.clear();
          r.status = '设备离线，等待恢复连接'; r.chat.reset(); this.publish(peer, r);
        }
      }
    }
  }
  private reader(peer: string) { const value = this.readers.get(peer); if (!value) throw new Error('手机连接已失效'); return value; }
  broadcast(event: string, data: any) { for (const peer of this.readers.keys()) this.event(peer, event, data); }
  private list(peer: string, r: Reader, snapshot: HubSnapshot) {
    if (!r.delta) { this.event(peer, 'snapshot', snapshot); return; }
    const patch = r.list.next(snapshot); if (patch) this.event(peer, 'sessions', patch);
  }
  private publish(peer: string, r: Reader) {
    let conversation = r.conversation;
    if (r.codex && r.status === '已连接') {
      const prompts = this.interactions.pending(r.key, conversation.turns.at(-1));
      if (prompts.length) {
        // Older phones expect object options, even when Codex sends strings.
        const extra = prompts.map(prompt => ({ ...prompt, request: {
          ...prompt.request, questions: questionsFor(prompt.request).map((q: any) => ({ ...q, allow_other: true })),
        }}));
        conversation = { ...conversation, interactions: [...conversation.interactions, ...extra] };
      }
    }
    if (!r.delta) { this.event(peer, 'chat', { key: r.key, status: r.status, conversation, capabilities: r.capabilities }); return; }
    // Status and capabilities are small; the transcript itself goes as a patch.
    const head = JSON.stringify([r.key, r.generation, r.status, r.capabilities]), patch = r.chat.next(conversation);
    if (head === r.sent && !patch) return;
    r.sent = head; this.event(peer, 'chat.patch', { key: r.key, generation: r.generation, status: r.status, capabilities: r.capabilities, patch });
  }
  private select(peer: string, key: string) {
    const r = this.reader(peer); r.stop?.(); r.stop = undefined; clearTimeout(r.timer); r.timer = undefined;
    const generation = ++r.generation; r.key = key; r.codex = false; r.uploads.clear(); r.capabilities = noCapabilities(); r.conversation = emptyConversation(); r.status = '正在连接'; r.chat.reset(); this.publish(peer, r);
    if (!key) return;
    const s = this.hub.session(key), d = this.hub.device(s.deviceId);
    r.codex = s.provider === 'codex' || s.provider === 'codex-local';
    if (d.access !== 'ready' && !d.offlineCache) throw new Error('请先在 Mac 完成这台主机的配对');
    if (d.status !== 'online') { r.status = '设备离线，等待恢复连接'; this.publish(peer, r); return; }
    const update = leadingThrottle(() => { if (this.readers.get(peer) === r && r.generation === generation) this.publish(peer, r); }, 40, Date.now, r);
    // Read in parallel with the subscription. Only restore text for turns
    // confirmed by this device, never replay a stale prompt or approval.
    let prior: Turn[] | undefined, received = false;
    const restore = () => {
      if (!received || !prior?.length || r.generation !== generation) return;
      const turns = retainReplies(r.conversation.turns, prior);
      prior = undefined;
      if (turns.some((turn, i) => turn !== r.conversation.turns[i])) {
        r.conversation = { ...r.conversation, turns };
        update();
      }
    };
    void this.cache?.read(key).then(turns => { prior = turns; restore(); }).catch(() => {});
    r.stop = () => {}; // Some adapters emit their initial state synchronously.
    const client = this.client(s.provider);
    void client.capabilities?.(d.remoteId, s.remoteId, s.cwd).then(capabilities => { if (r.generation === generation) { r.capabilities = capabilities; update(); } }).catch(error => { if (r.generation === generation) { r.capabilities = { ...noCapabilities(), note: error.message }; update(); } });
    const stop = client.watch(d.remoteId, s.remoteId, frame => {
      if (r.generation !== generation) return;
      if (frame.type === 'session' && frame.session) { if (['deleted', 'archived'].includes(frame.change)) this.hub.remove(key); else this.hub.upsert(d, frame.session); }
      if (frame.session_id !== s.remoteId) return;
      r.conversation = reduceFrame(r.conversation, frame);
      if (frame.type === 'turns') { received = true; restore(); }
      if (frame.type === 'turn.ended' && interrupted(frame.turn)) this.cache?.save(key, r);
      if (frame.type === 'turn.started' || frame.type === 'turn.ended' || frame.type === 'interaction') this.hub.activity(key, r.conversation.turns.some(t => t.status === 'running'), r.conversation.interactions.length > 0);
      update();
    }, status => { if (r.generation === generation) { r.status = status; update(); } });
    if (r.generation === generation) r.stop = stop; else stop();
  }
  async command(peer: string, method: string, p: any) {
    const r = this.reader(peer);
    if (!p || typeof p !== 'object' || Array.isArray(p)) throw new Error('操作参数无效');
    const str = (name: string, max = 4096) => { const value = p[name]; if (typeof value !== 'string' || value.length > max) throw new Error('操作参数无效'); return value; };
    // No pass-through to the native command dispatcher. Pairing grants workspace
    // access, never account tokens, keychain operations or arbitrary native RPC.
    switch (method) {
      case 'snapshot': return this.hub.snapshot();
      // Phones that understand patches opt in; `sync` also recovers from a missed base.
      case 'sync': {
        r.delta = true; r.list.reset(); const list = r.list.next(this.hub.snapshot());
        if (r.key) { r.chat.reset(); r.sent = ''; this.publish(peer, r); }
        return list;
      }
      case 'workspace': return this.bridge ? this.bridge('workspace', {}) : { descriptions: {}, workspaces: [], dispatchTasks: [], features: [] };
      case 'quotas': if (this.bridge) return this.bridge('quotas', { refresh: p.refresh === true }); throw new Error('Client 尚未开放额度中转');
      case 'deviceOptions': case 'createWorkspace': case 'describeDevice': {
        const id = str('deviceId'), d = this.hub.device(id);
        if (method !== 'describeDevice' && (d.access !== 'ready' || d.status !== 'online')) throw new Error('设备尚未连接');
        if (method === 'deviceOptions') return this.bridge ? this.bridge(method, { id }) : await this.client(d.provider).deviceOptions?.(d.remoteId) || { actions: [], models: [], workspace: false, dispatch: false };
        if (!this.bridge) throw new Error('Client 尚未开放此操作');
        if (method === 'createWorkspace') return this.bridge(method, { deviceId: id, path: str('path') });
        return this.bridge(method, { deviceId: id, description: str('description', 500) });
      }
      case 'sessionAction': case 'readState': case 'mcpStatus': case 'artifact': {
        const key = str('key'), row = this.hub.session(key), d = this.hub.device(row.deviceId);
        if (d.access !== 'ready' || d.status !== 'online') throw new Error('设备尚未连接');
        if (!this.bridge) throw new Error('Client 尚未开放此操作');
        if (method === 'sessionAction') { const action = str('action', 20); if (!['archive', 'delete', 'fork', 'rename'].includes(action)) throw new Error('会话操作无效'); return this.bridge(method, { key, action, value: action === 'rename' ? str('value', 200) : undefined }); }
        if (method === 'artifact') return this.bridge(method, { key, path: str('path') });
        return this.bridge(method, { key, read: p.read !== false });
      }
      case 'refresh': void this.hub.refresh(true); return null;
      case 'more': await this.hub.loadMore(); return null;
      case 'retryDevice': await this.hub.loadDevice(str('id')); return null;
      case 'select': this.select(peer, str('key')); return null;
      case 'create': {
        const d = this.hub.device(str('deviceId')), cwd = str('cwd');
        if (d.access !== 'ready' || d.status !== 'online') throw new Error('目标设备未接入或已离线');
        if (!cwd.startsWith('/') || cwd.includes('\0')) throw new Error('请输入有效的项目绝对路径');
        if (r.busy.has('create')) throw new Error('正在创建对话'); r.busy.add('create');
        try { if (this.bridge) return await this.bridge('create', { deviceId: d.id, cwd, model: p.model == null ? undefined : str('model', 200), dispatch: p.dispatch === true });
          const session = await this.client(d.provider).createSession(d.remoteId, cwd); return this.hub.upsert(d, session); } finally { r.busy.delete('create'); }
      }
      case 'send': case 'steer': case 'stop': case 'answer': case 'older': case 'attachment': break;
      default: throw new Error('手机端不支持此操作，请在 Mac 中管理账号与连接');
    }
    const key = str('key'); if (!key || r.key !== key) throw new Error('请先打开目标会话');
    const s = this.hub.session(key), d = this.hub.device(s.deviceId), client = this.client(s.provider);
    if (d.access !== 'ready' || d.status !== 'online' || r.status !== '已连接') throw new Error('会话尚未连接，请稍后重试');
    const operation = method + key; if (r.busy.has(operation)) throw new Error('上一项操作尚未完成'); r.busy.add(operation);
    const generation = r.generation;
    try {
      if (method === 'attachment') {
        // Multipart transport only: keep the Agent's Attachment shape unchanged.
        // Uploads are scoped to this live reader and discarded on selection/disconnect.
        for (const [id, upload] of r.uploads) if (Date.now() - upload.updated > 600000) r.uploads.delete(id);
        const id = str('id', 100), chunk = str('chunk', 48000);
        if (p.offset === 0) {
          if (r.uploads.size >= 8 && !r.uploads.has(id)) throw new Error('最多添加 8 个附件');
          if (!Number.isSafeInteger(p.total) || p.total < 0 || p.total > 12 * 1024 * 1024 || !['text', 'data'].includes(p.field)) throw new Error('附件大小或格式无效');
          const value: Attachment = { id, name: str('name', 256), mime: str('mime', 128), size: p.size };
          if (!Number.isSafeInteger(value.size) || value.size < 0 || value.size > 8 * 1024 * 1024) throw new Error('附件不得超过 8 MB');
          r.uploads.set(id, { key, value, field: p.field, content: '', total: p.total, updated: Date.now() });
        }
        const upload = r.uploads.get(id);
        if (!upload || upload.key !== key || p.offset !== upload.content.length || upload.content.length + chunk.length > upload.total) throw new Error('附件传输中断，请重新发送');
        if ([...r.uploads.values()].reduce((n, u) => n + u.content.length, 0) + chunk.length > 16 * 1024 * 1024) throw new Error('附件合计过大');
        upload.content += chunk; upload.updated = Date.now(); return { received: upload.content.length };
      }
      if (method === 'send') {
        const text = str('text', 100000), messageId = str('messageId', 100);
        if (!messageId || !p.options || typeof p.options !== 'object' || Array.isArray(p.options)) { if (p.options != null || !messageId) throw new Error('消息参数无效'); }
        const options: SendOptions = { ...(p.options || {}) }, caps = r.capabilities;
        if (p.attachmentIds != null) {
          if (!Array.isArray(p.attachmentIds) || p.attachmentIds.length > 8) throw new Error('附件格式无效');
          options.attachments = p.attachmentIds.map((id: string) => { const u = r.uploads.get(id); if (!u || u.key !== key || u.content.length !== u.total) throw new Error('附件尚未传输完成'); return { ...u.value, [u.field]: u.content }; });
        }
        if (!text.trim() && !options.attachments?.length) throw new Error('消息不能为空');
        if (options.goal && !caps.goal || options.plan && !caps.plan || options.skill && !caps.skills.some(v => v.name === options.skill!.name && v.path === options.skill!.path)) throw new Error('当前 Agent 不支持所选能力');
        for (const [value, choices] of [[options.permission, caps.permissions], [options.model, caps.models], [options.mode, caps.modes]] as const) if (value && !choices?.some(v => v.id === value)) throw new Error('当前 Agent 不支持所选选项');
        if (options.effort != null) { const efforts = caps.models.find(v => v.id === (options.model || r.conversation.model))?.efforts || caps.models.flatMap(v => v.efforts || []); if (typeof options.effort !== 'string' || !efforts.includes(options.effort)) throw new Error('当前模型不支持所选思考强度'); }
        if (options.attachments && (!Array.isArray(options.attachments) || options.attachments.length > 8)) throw new Error('附件格式无效');
        for (const a of options.attachments || []) if (typeof a.mime !== 'string' || (a.mime.startsWith('image/') ? !caps.images || typeof a.data !== 'string' : !caps.files || (typeof a.text !== 'string' && !(typeof a.data === 'string' && (r.codex || s.provider === 'kimi'))))) throw new Error('当前 Agent 不支持这个附件类型');
        await client.send(d.remoteId, s.remoteId, text, messageId, options);
        for (const id of p.attachmentIds || []) r.uploads.delete(id);
      }
      if (method === 'steer') {
        if (!r.capabilities.steer || !client.steer) throw new Error('该 Agent 不支持运行中追加指令');
        const text = str('text', 100000); if (!text.trim()) throw new Error('消息不能为空');
        await client.steer(d.remoteId, s.remoteId, text, str('messageId', 100));
      }
      if (method === 'stop') await client.abort(d.remoteId, s.remoteId);
      if (method === 'answer') {
        const id = str('interaction', 256);
        const pending = r.conversation.interactions.find(i => i.interaction_id === id);
        if (!p.body || typeof p.body !== 'object' || Array.isArray(p.body)) throw new Error('回答格式无效');
        if (!pending) {
          const prompt = r.codex && this.interactions.pending(key, r.conversation.turns.at(-1)).find(q => q.interaction_id === id);
          if (!prompt || !client.steer) throw new Error('问题或审批已失效，请刷新会话');
          const text = checkedAsyncReply(prompt.request, p.body);
          await this.interactions.submit(key, id, true, () => client.steer!(d.remoteId, s.remoteId, text, id));
          return null;
        }
        if (pending.kind === 'approval' && pending.request?.can_approve === false && p.body.decision === 'approved')
          throw new Error('当前请求不能批准');
        await this.interactions.submit(key, id, false, () => client.answer(d.remoteId, s.remoteId, id, p.body));
        // All phones viewing this conversation immediately lose the resolved prompt.
        for (const [other, value] of this.readers) if (value.key === key) { value.conversation = { ...value.conversation, interactions: value.conversation.interactions.filter(i => i.interaction_id !== id) }; this.publish(other, value); }
      }
      if (method === 'older' && r.conversation.hasMore && r.conversation.agentId && r.conversation.turns.length) {
        const page = await client.older(d.remoteId, s.remoteId, r.conversation.agentId, r.conversation.turns[0].ordinal);
        if (r.generation === generation) { r.conversation = { ...r.conversation, hasMore: page.has_more, turns: [...new Map([...page.turns, ...r.conversation.turns].map(t => [t.turn_id, t])).values()].sort((a, b) => a.ordinal - b.ordinal) }; this.publish(peer, r); }
      }
      return null;
    } finally { r.busy.delete(operation); }
  }
}
