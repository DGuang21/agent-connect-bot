import type { AgentQuota } from './quota';
import type { Device, Frame, Session, Turn } from './kimi';
import { dispatchInstructions, noCapabilities, type AgentCapabilities, type SendOptions, type ChatAgent, type CreateOptions, type DeviceOptions, type SessionAction, type MCPServer } from './agent';
import { StdioRPC } from './stdio';
import { acpChanges } from './diff';

export type LocalIO = { available(): Promise<boolean>; connect(cwd?: string, args?: string[]): Promise<StdioRPC>; uuid(): string; quota?(): Promise<AgentQuota>; sessionMetadata?(): Promise<Record<string, { updatedAt: string }>>; readText?(path: string, cwd: string, line?: number, limit?: number): Promise<string> };
type State = { session: Session; caps: AgentCapabilities; listeners: Set<(f: Frame) => void>; statuses: Set<(s: string) => void>; turns: Turn[]; turn: string; message: string; role: string; counter: number; loaded: boolean; loading?: Promise<void>; running: boolean; config: any[]; model?: string; mcpServers: MCPServer[]; snapshotTimer?: ReturnType<typeof setTimeout>; };
export class ACPClient implements ChatAgent {
  private connection?: Promise<StdioRPC>; private rpc?: StdioRPC; private init: any;
  private states = new Map<string, State>(); private permissions = new Map<string, { id: string | number; session: string; options: any[] }>();
  private reconnectTimer?: ReturnType<typeof setTimeout>; private suspended = false;
  constructor(private io: LocalIO, readonly name: string) {}
  get authorized() { return true; }
  restore() { return this.io.available(); }
  async devices(): Promise<{ devices: Device[] }> { return { devices: [{ device_id: 'localhost', alias: '本机 · ' + this.name, status: await this.io.available() ? 'online' : 'offline' }] }; }
  private async connect(): Promise<StdioRPC> {
    this.suspended = false;
    if (!this.connection) this.connection = (async () => {
      const rpc = await this.io.connect(); this.rpc = rpc;
      rpc.subscribe(m => this.message(m));
      rpc.subscribeClose(() => { this.connection = undefined; this.rpc = undefined; for (const state of this.states.values()) { state.loaded = false; state.running = false; for (const status of state.statuses) status('正在重连'); } this.reconnect(); });
      this.init = await rpc.rpc('initialize', { protocolVersion: 1, clientInfo: { name: 'agent-connect', version: '0.4.0' }, clientCapabilities: { fs: { readTextFile: !!this.io.readText, writeTextFile: false }, terminal: false } });
      return rpc;
    })().catch(error => { this.rpc?.close(); this.connection = undefined; throw error; });
    return this.connection;
  }
  private reconnect() {
    if (this.suspended || this.reconnectTimer || ![...this.states.values()].some(s => s.listeners.size)) return;
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = undefined;
      void (async () => {
        for (const s of this.states.values()) {
          if (this.suspended) return;
          if (!s.listeners.size || s.loaded) continue;
          try { await this.load(s); this.snapshot(s); for (const status of s.statuses) status('已连接'); }
          catch (e) { for (const status of s.statuses) status(e instanceof Error ? e.message : '连接失败'); }
        }
        if ([...this.states.values()].some(s => s.listeners.size && !s.loaded)) this.reconnect();
      })();
    }, 3000);
  }
  private state(id: string): State {
    let state = this.states.get(id);
    if (!state) { state = { session: { id, title: this.name + ' 对话', cwd: '', updated_at: '' }, caps: noCapabilities(), listeners: new Set(), statuses: new Set(), turns: [], turn: '', message: '', role: '', counter: 0, loaded: false, running: false, config: [], mcpServers: [] }; this.states.set(id, state); }
    return state;
  }
  private emit(s: State, f: Frame) { for (const listener of s.listeners) listener({ session_id: s.session.id, agent_id: 'main', ...f }); }
  private snapshot(s: State) { this.emit(s, { type: 'turns', turns: s.turns, has_more: false, history_replay: this.init?.agentCapabilities?.loadSession === true }); }
  private scheduleSnapshot(s: State) { if (!s.snapshotTimer) s.snapshotTimer = setTimeout(() => { s.snapshotTimer = undefined; this.snapshot(s); }, 100); }
  private configValues(option: any): { id: string; name: string }[] { return (option?.options || []).flatMap((v: any) => v.options || [v]).map((v: any) => ({ id: v.value, name: v.name || v.value })); }
  private updateCaps(s: State, response: any) {
    if (response.configOptions) s.config = response.configOptions;
    const modelConfig = s.config.find(c => c.category === 'model' || c.id === 'model'), modeConfig = s.config.find(c => c.category === 'mode' || c.id === 'mode');
    s.model = modelConfig?.currentValue || response.models?.currentModelId || s.model;
    s.caps = { ...s.caps, images: this.init.agentCapabilities?.promptCapabilities?.image === true, files: this.init.agentCapabilities?.promptCapabilities?.embeddedContext === true,
      modes: modeConfig ? this.configValues(modeConfig) : (response.modes?.availableModes || s.caps.modes).map((m: any) => ({ id: m.id, name: m.name })), models: modelConfig ? this.configValues(modelConfig) : (response.models?.availableModels || s.caps.models.map(m => ({ modelId: m.id, name: m.name }))).map((m: any) => ({ id: m.modelId, name: m.name || m.modelId })),
      plan: (modeConfig ? this.configValues(modeConfig) : response.modes?.availableModes || s.caps.modes).some((m: any) => m.id === 'plan'), goal: false,
      note: (this.init.agentCapabilities?.loadSession ? undefined : '此 Agent 的 ACP 接口不返回旧消息。原会话仍保留历史上下文；这里显示本工具缓存的消息与本次连接的新回复。') };
    this.emit(s, { type: 'capabilities', capabilities: s.caps });
  }
  async sessions(_device: string, cursor?: string) {
    const rpc = await this.connect();
    if (!this.init.agentCapabilities?.sessionCapabilities?.list) return { items: [...this.states.values()].map(s => s.session), has_more: false };
    const page = await rpc.rpc('session/list', cursor ? { cursor } : {});
    const metadata: Record<string, { updatedAt: string }> = await this.io.sessionMetadata?.().catch(() => ({})) || {};
    const items: Session[] = (page.sessions || []).map((row: any) => {
      const s = this.state(row.sessionId); s.session = { ...s.session, title: row.title || this.name + ' · ' + row.sessionId.slice(0, 8), cwd: row.cwd || '', updated_at: row.updatedAt || metadata[row.sessionId]?.updatedAt || s.session.updated_at }; return s.session;
    });
    return { items, has_more: !!page.nextCursor, next_page_token: page.nextCursor };
  }
  async deviceOptions(_device: string): Promise<DeviceOptions> {
    await this.connect(); const caps = this.init.agentCapabilities || {}, actions: SessionAction[] = [];
    for (const action of ['archive', 'delete', 'fork'] as const) if (caps.sessionCapabilities?.[action]) actions.push(action);
    const modelState = [...this.states.values()].find(s => s.caps.models.length);
    return { actions, models: modelState?.caps.models || [], workspace: true, dispatch: caps.mcpCapabilities?.http === true, note: '模型选项由会话的 ACP configOptions 提供' };
  }
  configureDispatch(session: string, servers: MCPServer[]) { this.state(session).mcpServers = servers; }
  async sessionAction(_device: string, session: string, action: SessionAction) {
    if (!(await this.deviceOptions(_device)).actions.includes(action)) throw new Error('Agent 未声明此会话操作');
    const s = this.state(session), response = await (await this.connect()).rpc('session/' + action, { sessionId: session, ...(action === 'fork' ? { cwd: s.session.cwd, mcpServers: s.mcpServers } : {}) });
    if (action === 'fork') { const copy = this.state(response.sessionId); copy.session = { ...s.session, id: response.sessionId, updated_at: new Date().toISOString() }; this.updateCaps(copy, response); return copy.session; }
    this.states.delete(session);
  }
  async createSession(_device: string, cwd: string, options?: CreateOptions) {
    const rpc = await this.connect(), mcpServers = options?.mcpServers || [];
    if (mcpServers.length && !this.init.agentCapabilities?.mcpCapabilities?.http) throw new Error('此 Agent 未声明 HTTP MCP 能力');
    const response = await rpc.rpc('session/new', { cwd, mcpServers }, 60000);
    const s = this.state(response.sessionId); s.mcpServers = mcpServers; s.session.cwd = cwd; s.session.updated_at = new Date().toISOString(); s.loaded = true; this.updateCaps(s, response); return s.session;
  }
  private async load(s: State) {
    if (s.loaded) return;
    if (s.loading) return s.loading;
    s.loading = (async () => {
      const rpc = await this.connect(), method = this.init.agentCapabilities?.loadSession ? 'session/load' : 'session/resume';
      if (method === 'session/load') { s.turns = []; s.role = ''; s.turn = ''; }
      const response = await rpc.rpc(method, { sessionId: s.session.id, cwd: s.session.cwd, mcpServers: s.mcpServers }, 60000);
      this.updateCaps(s, response); s.loaded = true;
    })().finally(() => { s.loading = undefined; });
    return s.loading;
  }
  watch(_device: string, id: string | undefined, frame: (f: Frame) => void, status: (s: string) => void) {
    if (!id) { status('已连接'); return () => {}; }
    const s = this.state(id); s.listeners.add(frame); s.statuses.add(status); let stopped = false;
    if (s.turns.length) frame({ type: 'turns', session_id: id, agent_id: 'main', turns: s.turns, has_more: false, history_replay: this.init?.agentCapabilities?.loadSession === true });
    status(s.loaded ? '已连接' : '正在连接');
    void this.load(s).then(() => { if (!stopped) { this.snapshot(s); status('已连接'); } }, error => { if (!stopped) status(error.message); });
    return () => { stopped = true; s.listeners.delete(frame); s.statuses.delete(status); if (!s.listeners.size && !s.running) { if (this.init?.agentCapabilities?.loadSession) { s.turns = []; s.turn = ''; s.role = ''; } else { s.turns = s.turns.slice(-20); }; s.loaded = false; } };
  }
  async quota() { return this.io.quota ? this.io.quota() : { windows: [], balances: [], source: 'ACP', note: '此 ACP 连接未提供账号剩余额度' }; }
  async capabilities(_device: string, session: string) { const s = this.state(session); await this.load(s); return s.caps; }
  async send(_device: string, session: string, text: string, messageId: string, options?: SendOptions) {
    const s = this.state(session); await this.load(s); if (s.running) throw new Error('这台 Agent 正在执行当前任务，请等待完成或停止');
    const rpc = await this.connect();
    const mode = options?.plan ? 'plan' : options?.mode || (options?.plan === false ? s.caps.modes.find(m => m.id === 'default')?.id : undefined);
    if (mode) {
      if (!s.caps.modes.some(m => m.id === mode)) throw new Error('当前 Agent 不支持所选模式');
      const config = s.config.find(c => c.category === 'mode' || c.id === 'mode');
      if (config) this.updateCaps(s, await rpc.rpc('session/set_config_option', { sessionId: session, configId: config.id, value: mode }));
      else await rpc.rpc('session/set_mode', { sessionId: session, modeId: mode });
    }
    if (options?.model) {
      const config = s.config.find(c => c.category === 'model' || c.id === 'model');
      if (config) { const result = await rpc.rpc('session/set_config_option', { sessionId: session, configId: config.id, value: options.model }); this.updateCaps(s, result); }
      else await rpc.rpc('session/set_model', { sessionId: session, modelId: options.model });
      s.model = options.model;
    }
    const prompt: any[] = [{ type: 'text', text: (options?.skill ? '/' + options.skill.name + ' ' : '') + text }];
    if (s.mcpServers.length) prompt.push({ type: 'text', text: '<agent_connect_dispatch_context>\n' + dispatchInstructions + '\n</agent_connect_dispatch_context>' });
    for (const a of options?.attachments || []) {
      if (a.mime.startsWith('image/') && s.caps.images) prompt.push({ type: 'image', data: a.data, mimeType: a.mime });
      else if (a.text != null && s.caps.files) prompt.push({ type: 'resource', resource: { uri: 'attachment:///' + encodeURIComponent(a.name), mimeType: a.mime, text: a.text } });
      else throw new Error('当前 Agent 不支持这个附件类型');
    }
    s.session.updated_at = new Date().toISOString(); s.session.last_prompt = text; if (!s.turns.length) s.session.title = text.slice(0, 90); this.emit(s, { type: 'session', change: 'updated', session: s.session });
    s.running = true; s.turn = messageId; s.role = ''; s.turns.push({ turn_id: messageId, ordinal: s.turns.length, status: 'running', items: [{ item_id: messageId + ':user', type: 'user_message', text, attachments: options?.attachments?.map(a => ({ id: a.id, name: a.name, mime: a.mime, size: a.size })) }] });
    this.snapshot(s); this.emit(s, { type: 'turn.started', turn: s.turns[s.turns.length - 1] });
    void rpc.rpc('session/prompt', { sessionId: session, prompt }, 3600000).then(result => {
      // ACP Usage is a session-cumulative snapshot, not context-window used/size
      // and not an increment to add on every completed prompt.
      if (result.usage) this.emit(s, { type: 'acp.usage', usage: result.usage, model: s.model });
      this.finish(s, result.stopReason);
    }, error => { this.emit(s, { type: 'turns.failed', msg: error.message }); this.finish(s, 'failed'); });
    return { accepted: true };
  }
  private finish(s: State, outcome: string) { clearTimeout(s.snapshotTimer); s.snapshotTimer = undefined; this.snapshot(s); const t = s.turns.find(t => t.turn_id === s.turn); if (t) { t.status = 'ended'; t.outcome = outcome; this.emit(s, { type: 'turn.ended', turn: t }); }; s.running = false; }
  private message(message: any) {
    const p = message.params || {};
    if (message.method === 'session/request_permission') {
      const id = String(message.id), s = this.state(p.sessionId); this.permissions.set(id, { id: message.id, session: p.sessionId, options: p.options || [] });
      this.emit(s, { type: 'interaction', status: 'pending', kind: 'approval', interaction_id: id, request: { tool_name: p.toolCall?.title || '工具操作', action: p.toolCall?.title || 'Agent 请求执行操作', tool_input_display: JSON.stringify(p.toolCall?.rawInput || {}) } }); return;
    }
    if (message.method === 'fs/read_text_file' && message.id != null && this.io.readText) {
      // Reads are confined to the session's own project directory.
      const rpc = this.rpc, cwd = this.states.get(p.sessionId)?.session.cwd || '';
      void this.io.readText(String(p.path || ''), cwd, p.line ?? undefined, p.limit ?? undefined).then(content => rpc?.respond(message.id, { content }), error => rpc?.reject(message.id, error instanceof Error ? error.message : '读取失败'));
      return;
    }
    if (message.method !== 'session/update') { if (message.id != null && message.method) this.rpc?.reject(message.id, 'Client capability not enabled'); return; }
    const s = this.state(p.sessionId), u = p.update || {}, kind = u.sessionUpdate;
    if (kind === 'config_option_update') { this.updateCaps(s, { configOptions: u.configOptions }); return; }
    if (kind === 'usage_update') { this.emit(s, { type: 'context', context_tokens: u.used, max_context_tokens: u.size }); return; }
    if (kind === 'available_commands_update') { s.caps.skills = (u.availableCommands || []).map((c: any) => ({ name: c.name, description: c.description || '' })); this.emit(s, { type: 'capabilities', capabilities: s.caps }); return; }
    if (kind === 'session_info_update') { if (u.title) s.session.title = u.title; this.emit(s, { type: 'session', change: 'updated', session: s.session }); return; }
    if (kind === 'plan') { this.emit(s, { type: 'plan', entries: u.entries || [] }); return; }
    if (!s.turn) { s.turn = 'history'; s.turns.push({ turn_id: s.turn, ordinal: 0, status: 'ended', items: [] }); }
    const turn = s.turns.find(t => t.turn_id === s.turn)!;
    if (['agent_message_chunk', 'agent_thought_chunk', 'user_message_chunk'].includes(kind)) {
      const role = kind === 'user_message_chunk' ? 'user_message' : kind === 'agent_thought_chunk' ? 'reasoning' : 'assistant_message';
      if (s.role !== role) { s.role = role; s.message = s.turn + ':' + (++s.counter); turn.items.push({ item_id: s.message, type: role, text: '' }); }
      const item = turn.items.find(i => i.item_id === s.message)!;
      item.text = (item.text || '') + (u.content?.text || (u.content?.type === 'image' ? '\n[图片]\n' : '')); this.scheduleSnapshot(s);
    } else if (kind === 'tool_call' || kind === 'tool_call_update') {
      s.role = ''; const id = u.toolCallId; let item = turn.items.find(i => i.item_id === id);
      if (!item) { item = { item_id: id, type: 'tool_call' }; turn.items.push(item); }
      Object.assign(item, { name: u.title || item.name || u.kind || '工具', status: ['completed', 'failed'].includes(u.status) ? 'ended' : 'running', ...(u.rawInput ? { input_text: JSON.stringify(u.rawInput, null, 2) } : {}), ...(u.content ? { output: u.content.map((c: any) => c.content?.text || c.newText || '').join('\n') } : {}) });
      // ACP "diff" content (path, oldText, newText) marks a file edit.
      const changes = acpChanges(u.content); if (changes.length) Object.assign(item, { type: 'file_change', changes });
      this.scheduleSnapshot(s);
    }
  }
  async abort(_device: string, session: string) { (await this.connect()).notify('session/cancel', { sessionId: session }); }
  async answer(_device: string, session: string, interaction: string, body: any) {
    const request = this.permissions.get(interaction); if (!request || request.session !== session) throw new Error('审批已失效');
    const option = request.options.find(o => o.kind === (body.decision === 'approved' ? 'allow_once' : 'reject_once'));
    this.rpc?.respond(request.id, { outcome: option ? { outcome: 'selected', optionId: option.optionId } : { outcome: 'cancelled' } }); this.permissions.delete(interaction);
    this.emit(this.state(session), { type: 'interaction', status: 'resolved', interaction_id: interaction });
  }
  async older() { return { turns: [], has_more: false }; }
  suspend() { this.suspended = true; clearTimeout(this.reconnectTimer); this.reconnectTimer = undefined; for (const s of this.states.values()) clearTimeout(s.snapshotTimer); this.rpc?.close(); this.connection = undefined; }
}
