import { HostGates, RateLimitError, retryAfterMs } from './request-governor';
import { kimiQuota } from './quota';
import { checkedArtifact, type ArtifactFile } from './artifacts';
import { contextUsage, codexContext, type ContextUsage } from './context';
// Direct Kimi Remote client. No agent process or relay runs in this app.
import { type AgentCapabilities, type SendOptions, type DeviceOptions, type SessionAction, type ModelOption, textAttachments } from './agent';
export type Tokens = { accessToken: string; refreshToken: string; expiresAt: number; deviceId: string };
export type Device = { device_id: string; alias: string; status: string; platform?: string; pairing?: 'paired' | 'unpaired' | 'unknown'; pairingError?: string };
export type Session = { id: string; title: string; cwd?: string; metadata?: { cwd?: string }; last_prompt?: string; updated_at: string; activity?: string; pending_interaction?: string; workspace_id?: string; unread?: boolean };
export type Frame = Record<string, any>;
export type Item = { item_id: string; type: string; text?: string; name?: string; input_text?: string; output?: string; status?: string; [key: string]: any };
export type Turn = { turn_id: string; ordinal: number; items: Item[]; status?: string; [key: string]: any };
/** What the host reports as in effect for the conversation, so menus show real values instead of "default". */
export type ActiveSettings = { model?: string; effort?: string; permission?: string };
export type Conversation = { model?: string; effort?: string; permission?: string; diffs?: Record<string, string>; turns: Turn[]; interactions: Frame[]; hasMore: boolean; agentId?: string; error?: string; plan?: any[]; goal?: any; usage?: any; context?: ContextUsage };
export type Socket = { send(data: string): void; close(): void; onopen: null | (() => void); onmessage: null | ((event: { data: string }) => void); onclose: null | (() => void); onerror: null | (() => void) };
export type Runtime = {
  binary?(url: string, headers: Record<string, string>): Promise<ArtifactFile & { status: number; errorMessage?: string }>;
  request(url: string, options?: { method?: string; headers?: Record<string, string>; body?: string }): Promise<{ status: number; text: string; retryAfter?: string }>;
  socket(url: string, token: string): Socket;
  load(): Promise<Tokens | null>; save(tokens: Tokens | null): Promise<void>; uuid(): string;
};
/** Kimi Code Server `/api/v1/models` items, keeping the provider and reasoning levels the host advertises. */
export function kimiModels(items: any[]): ModelOption[] {
  return (Array.isArray(items) ? items : []).filter(m => typeof m?.model === 'string' && m.model).map(m => {
    const caps: string[] = Array.isArray(m.capabilities) ? m.capabilities : [];
    const efforts = Array.isArray(m.support_efforts) ? m.support_efforts.filter((e: unknown) => typeof e === 'string' && e) : [];
    const thinking = caps.includes('always_thinking') ? 'always' as const : caps.includes('thinking') || efforts.length || m.adaptive_thinking === true ? 'toggle' as const : 'none' as const;
    return { id: m.model, name: m.display_name || m.model, ...(m.provider ? { group: String(m.provider) } : {}), ...(efforts.length ? { efforts, defaultEffort: efforts.includes(m.default_effort) ? m.default_effort : efforts[Math.floor(efforts.length / 2)] } : {}), thinking };
  });
}
/** Kimi Code's own wording for its permission modes. */
const kimiPermissionDetail: Record<string, string> = { manual: '仅自动读取，其余操作逐一向你确认', yolo: '自动完成常规修改和命令；高危操作、提问和计划仍会问你', auto: '所有操作和判断自动完成；只有计划模式下的计划仍会等你审阅' };
export class ApiError extends Error { constructor(public status: number, public code: number, message: string) { super(message); } }
const AUTH = 'https://auth.kimi.com';
const REMOTE = 'https://code-rc.kimi.com';
const CLIENT = '17e5f671-d194-4dfb-9706-5516cb48c098'; // Public device-flow client, used by Kimi's remote web client.
/** Kimi requires `kind` on interaction replies: approvals carry `decision`, questions carry `answers`. */
export function kimiAnswer(body: unknown): Record<string, unknown> {
  const value = (body && typeof body === 'object' ? body : {}) as Record<string, any>;
  if (value.kind === 'approval' || value.kind === 'question') return value;
  if (typeof value.decision === 'string') {
    const out: Record<string, unknown> = { kind: 'approval', decision: value.decision };
    if (value.scope === 'session') out.scope = 'session';
    if (typeof value.feedback === 'string' && value.feedback.trim()) out.feedback = value.feedback.trim();
    return out;
  }
  const answers: Record<string, unknown> = {};
  for (const [id, raw] of Object.entries((value.answers || {}) as Record<string, any>)) {
    const answer = raw || {};
    if (answer.kind === 'multiWithOther' || answer.kind === 'multi_with_other') answers[id] = { kind: 'multi_with_other', option_ids: answer.option_ids || [], other_text: answer.other_text ?? answer.text ?? '' };
    else answers[id] = answer;
  }
  return { kind: 'question', answers, ...(value.dismissed === true ? { dismissed: true } : {}), ...(value.method ? { method: value.method } : {}) };
}
export const emptyConversation = (): Conversation => ({ turns: [], interactions: [], hasMore: false });

// Snapshots and final items replace prior state; deltas only append between them.
export function reduceFrame(state: Conversation, frame: Frame): Conversation {
  if (frame.type === 'model' || frame.type === 'agent' && frame.agent_id === 'main') {
    // Kimi `agent` frames carry the session's model, thinking level and permission mode; Codex
    // reports the same through `model` frames built from thread/resume.
    const text = (v: unknown) => typeof v === 'string' && v.trim() ? v.trim() : undefined;
    const model = text(frame.model), effort = text(frame.thinking ?? frame.effort), permission = text(frame.permission_mode ?? frame.permission);
    if (model || effort || permission) return { ...state, ...(model ? { model } : {}), ...(effort ? { effort } : {}), ...(permission ? { permission } : {}) };
  }
  if (frame.type === 'todo') return { ...state, plan: (frame.items || []).map((i: any) => ({ step: i.title, status: i.status === 'done' ? 'completed' : i.status })) };
  if (frame.type === 'context') return { ...state, context: contextUsage(frame.context_tokens, frame.max_context_tokens, frame.estimated), usage: { ...state.usage, contextTokens: frame.context_tokens, maxContextTokens: frame.max_context_tokens } };
  if (frame.type === 'plan') return { ...state, plan: frame.entries };
  if (frame.type === 'goal' || frame.type === 'goal.updated') return { ...state, goal: frame.goal };
  if (frame.type === 'usage' || frame.type === 'usage.updated') return { ...state, usage: frame.usage, ...(frame.usage?.last ? { context: codexContext(frame.usage) } : {}) };
  if (frame.type === 'turns.failed') return { ...state, error: frame.msg || '无法加载会话' };
  // Latest aggregated unified diff for a turn (Codex turn/diff/updated).
  if (frame.type === 'turn.diff') return { ...state, diffs: { ...state.diffs, [frame.turn_id]: frame.diff || '' } };
  if (frame.type === 'interaction') return { ...state, interactions: [...state.interactions.filter(x => x.interaction_id !== frame.interaction_id), ...(frame.status === 'pending' ? [frame] : [])] };
  if (frame.type === 'turns') return { ...state, turns: frame.history_replay === false ? [...new Map([...state.turns, ...frame.turns].map(t => [t.turn_id, t])).values()] : frame.turns, hasMore: frame.has_more, agentId: frame.agent_id, error: undefined };
  if (frame.type === 'turns.removed') return { ...state, turns: state.turns.filter(t => !(frame.turn_ids || []).includes(t.turn_id)) };
  if (frame.type === 'turn.started' || frame.type === 'turn.ended') {
    const old = state.turns.find(t => t.turn_id === frame.turn.turn_id);
    // Codex completion notifications can contain only the final answer. Merge
    // those summaries by item ID so prior user messages and tools survive.
    const items = frame.turn.items_complete === false
      ? [...new Map([...(old?.items || []), ...(frame.turn.items || [])].map(item => [item.item_id, item])).values()]
      : frame.turn.items?.length ? frame.turn.items : old?.items || [];
    return { ...state, turns: [...state.turns.filter(t => t !== old), { ...frame.turn, items }].sort((a, b) => a.ordinal - b.ordinal) };
  }
  if (!frame.type?.startsWith('item.')) return state;
  return { ...state, turns: state.turns.map(turn => {
    if (turn.turn_id !== frame.turn_id) return turn;
    let items = turn.items;
    if (frame.type === 'item.started' || frame.type === 'item.ended') {
      const index = items.findIndex(i => i.item_id === frame.item.item_id);
      items = index < 0 ? [...items, frame.item] : items.map((x, i) => i === index ? frame.item : x);
    } else if (frame.type === 'item.removed') items = items.filter(i => i.item_id !== frame.item_id);
    else items = items.map(item => {
      if (item.item_id !== frame.item_id) return item;
      if (frame.type === 'item.updated') return { ...item, ...frame.set };
      if (frame.type === 'item.delta' && ['text', 'input_text', 'output'].includes(frame.field)) return { ...item, [frame.field]: (item[frame.field] || '') + frame.delta };
      return item;
    });
    return { ...turn, items };
  }) };
}

export class KimiClient {
  private tokens: Tokens | null = null;
  private refreshing?: Promise<void>;
  private authGeneration = 0;
  private gates = new HostGates();
  constructor(private io: Runtime) {}
  resetConnections(device?: string) { this.gates.reset(device); }
  nudgeConnections() { this.gates.nudge(); }
  async restore() { this.tokens = await this.io.load(); return !!this.tokens; }
  async logout() { this.authGeneration++; this.tokens = null; this.modelMetadata.clear(); this.modelMetadataPending.clear(); this.schemas.clear(); this.management.clear(); await this.io.save(null); }
  private deviceHeaders(deviceId: string) { return { 'X-Msh-Platform': 'kimi_code_cli', 'X-Msh-Version': '0.0.0', 'X-Msh-Device-Id': deviceId }; }
  private async oauth(path: string, values: Record<string, string>, deviceId: string) {
    const res = await this.io.request(AUTH + path, { method: 'POST', headers: { ...this.deviceHeaders(deviceId), 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' }, body: new URLSearchParams({ client_id: CLIENT, ...values }).toString() });
    let data: any;
    try { data = JSON.parse(res.text); } catch { throw new Error(`Kimi 登录服务暂时不可用（${res.status}）`); }
    return { status: res.status, data };
  }
  async beginLogin() {
    const deviceId = this.io.uuid();
    const { status, data } = await this.oauth('/api/oauth/device_authorization', {}, deviceId);
    if (status !== 200 || !data.device_code) throw new Error('无法开始 Kimi 授权，请稍后重试');
    return { ...data, deviceId, deadline: Date.now() + Number(data.expires_in) * 1000 };
  }
  async pollLogin(flow: any): Promise<'pending' | 'slow_down' | 'success'> {
    const generation = this.authGeneration;
    if (Date.now() > flow.deadline) throw new Error('授权码已过期，请重新登录');
    const { status, data } = await this.oauth('/api/oauth/token', { device_code: flow.device_code, grant_type: 'urn:ietf:params:oauth:grant-type:device_code' }, flow.deviceId);
    if (status === 200) {
      if (generation !== this.authGeneration) throw new Error('授权已取消');
      await this.acceptTokens(data, flow.deviceId); return 'success';
    }
    if (data.error === 'authorization_pending') return 'pending';
    if (data.error === 'slow_down') return 'slow_down';
    throw new Error(data.error === 'access_denied' ? '授权已取消' : '授权失败或已过期，请重试');
  }
  private async acceptTokens(data: any, deviceId: string) {
    if (!data.access_token || !data.refresh_token || !(Number(data.expires_in) > 0)) throw new Error('登录响应缺少有效凭据');
    this.tokens = { accessToken: data.access_token, refreshToken: data.refresh_token, expiresAt: Date.now() + Number(data.expires_in) * 1000, deviceId };
    await this.io.save(this.tokens);
  }
  private async token(force = false): Promise<string> {
    if (!this.tokens) throw new ApiError(401, 0, '请先登录 Kimi');
    if (force || Date.now() > this.tokens.expiresAt - 60000) {
      if (!this.refreshing) this.refreshing = (async () => {
        const tokens = this.tokens!; const generation = this.authGeneration;
        const { status, data } = await this.oauth('/api/oauth/token', { grant_type: 'refresh_token', refresh_token: tokens.refreshToken }, tokens.deviceId);
        if (generation !== this.authGeneration) throw new Error('登录状态已改变');
        if (status !== 200) throw new ApiError(status, 0, '登录已过期，请退出后重新授权');
        await this.acceptTokens(data, tokens.deviceId);
      })().finally(() => { this.refreshing = undefined; });
      await this.refreshing;
    }
    if (!this.tokens) throw new Error('登录已退出');
    return this.tokens.accessToken;
  }
  async request<T = any>(path: string, body?: unknown): Promise<T> {
    const run = (token: string) => this.io.request(REMOTE + path, { method: body === undefined ? 'GET' : 'POST', headers: { Authorization: `Bearer ${token}`, ...(body === undefined ? {} : { 'Content-Type': 'application/json' }) }, ...(body === undefined ? {} : { body: JSON.stringify(body) }) });
    let res = await run(await this.token());
    if (res.status === 401) res = await run(await this.token(true));
    if (res.status === 429) throw new RateLimitError('Kimi 请求过于频繁，请稍后再试', retryAfterMs(res.retryAfter));
    if (res.status === 204) return undefined as T;
    let data: any;
    try { data = JSON.parse(res.text); } catch { throw new ApiError(res.status, 0, '远程设备响应异常，请检查主机是否在线'); }
    if (res.status < 200 || res.status >= 300 || (typeof data.code === 'number' && data.code !== 0)) {
      const message = data.msg || data.error?.message || data.message || `请求失败（${res.status}）`;
      throw new ApiError(res.status, data.code || 0, message);
    }
    return 'code' in data ? data.data : data;
  }
  private path(device: string, tail: string) { return `/devices/${encodeURIComponent(device)}${tail}`; }
  devices() { return this.request<{ devices: Device[] }>('/v1/remote/devices'); }
  private schemas = new Map<string, Promise<any>>();
  private schema(device: string) {
    if (!this.schemas.has(device)) this.schemas.set(device, this.request(this.path(device, '/openapi.json')).catch(error => { this.schemas.delete(device); throw error; }));
    return this.schemas.get(device)!;
  }
  async protocolInfo(device: string) {
    const api = await this.schema(device);
    const paths = Object.fromEntries(Object.entries(api.paths || {}).filter(([path]) => /sessions|workspace|fs|models/.test(path)));
    return { info: api.info, paths, schemas: api.components?.schemas };
  }
  sessions(device: string, pageToken?: string) { return this.request<{ items: Session[]; has_more: boolean; next_page_token?: string; total?: number }>(this.path(device, '/api/v1/sessions?page_size=50' + (pageToken ? `&page_token=${encodeURIComponent(pageToken)}` : ''))); }
  createSession(device: string, cwd: string) { return this.request<Session>(this.path(device, '/api/v1/sessions'), { metadata: { cwd } }); }
  send(device: string, session: string, text: string, promptId: string, options?: SendOptions) {
    const content: any[] = [{ type: 'text', text: text + textAttachments(options) }];
    for (const a of options?.attachments || []) if (a.mime.startsWith('image/')) content.push({ type: 'image', name: a.name, source: { kind: 'base64', media_type: a.mime, data: a.data } });
    return this.request(this.path(device, `/api/v1/sessions/${encodeURIComponent(session)}/prompts`), { content, prompt_id: promptId, ...(options?.skill ? { skills: [{ name: options.skill.name, path: options.skill.path }] } : {}), ...(options?.plan != null ? { plan_mode: options.plan } : {}), ...(options?.goal ? { goal_objective: options.goal } : {}), ...(options?.model ? { model: options.model } : {}), ...(options?.effort ? { thinking: options.effort } : {}), ...(options?.permission ? { permission_mode: options.permission } : {}) });
  }
  async quota(device: string) { return kimiQuota(await this.request(this.path(device, '/api/v1/oauth/usage'))); }
  async probeUsage(device: string) {
    // Probe the documented accounting endpoint, never enumerate sessions to
    // manufacture a device-wide total. This endpoint currently reports limits.
    await this.quota(device);
    return { state: 'events', detail: '已探测：额度接口可读；未提供设备级 Token 汇总' };
  }
  private modelMetadata = new Map<string, { model?: string; expires: number }>();
  private modelMetadataPending = new Map<string, Promise<string | undefined>>();
  async sessionModel(device: string, session: string): Promise<string | undefined> {
    const key = JSON.stringify([device, session]), cached = this.modelMetadata.get(key);
    if (cached && cached.expires > Date.now()) return cached.model;
    if (this.modelMetadataPending.has(key)) return this.modelMetadataPending.get(key)!;
    const generation = this.authGeneration;
    const task = (async () => {
      const api = await this.schema(device), route = api.paths?.['/api/v1/sessions/{session_id}/profile']?.post;
      let body = route?.requestBody?.content?.['application/json']?.schema;
      if (body?.$ref) body = api.components?.schemas?.[body.$ref.split('/').pop()];
      if (!body || (body.required || []).length) throw new Error('此 Kimi 版本未提供兼容的会话模型元数据查询');
      // Verified host semantics: an EMPTY profile body only reads session/agent
      // state. Never include agent_config/title/metadata, subscribe, or list turns.
      const value = await this.request(this.path(device, `/api/v1/sessions/${encodeURIComponent(session)}/profile`), {});
      if (generation !== this.authGeneration) throw new Error('登录状态已改变');
      if (value?.session?.id !== session) throw new Error('Kimi 会话模型元数据不匹配');
      const raw = value?.agent?.model;
      const model = typeof raw === 'string' && raw.trim() && raw.length <= 500 ? raw.trim() : undefined;
      if (this.modelMetadata.size >= 5000) this.modelMetadata.delete(this.modelMetadata.keys().next().value!);
      this.modelMetadata.set(key, { model, expires: Date.now() + (model ? 300000 : 30000) });
      return model;
    })().finally(() => { if (this.modelMetadataPending.get(key) === task) this.modelMetadataPending.delete(key); });
    this.modelMetadataPending.set(key, task); return task;
  }
  async readFile(device: string, _session: string, path: string, _cwd: string) {
    if (!this.io.binary) throw new Error('当前平台尚未启用文件预览');
    const url = REMOTE + this.path(device, `/api/v1/fs:content?path=${encodeURIComponent(path)}`);
    const run = async (refresh = false) => this.io.binary!(url, { Authorization: `Bearer ${await this.token(refresh)}` });
    let response = await run(); if (response.status === 401) response = await run(true);
    if (response.status !== 200) throw new Error(`Kimi 工件读取失败（HTTP ${response.status}）${response.errorMessage ? '：' + response.errorMessage : ''}`);
    return checkedArtifact(response);
  }
  async capabilities(device: string, session: string): Promise<AgentCapabilities> {
    const [skills, models, schema] = await Promise.allSettled([this.request(this.path(device, `/api/v1/sessions/${encodeURIComponent(session)}/skills`)), this.request(this.path(device, '/api/v1/models')), this.schema(device)]);
    const api = schema.status === 'fulfilled' ? schema.value : {}, body = api.paths?.['/api/v1/sessions/{session_id}/prompts']?.post?.requestBody?.content?.['application/json']?.schema;
    const prompt = body?.$ref ? api.components?.schemas?.[body.$ref.split('/').pop()]?.properties : body?.properties;
    return { permissions: (prompt?.permission_mode?.enum || []).map((id: string) => ({ id, name: ({ manual: '始终询问', yolo: '必要时询问', auto: '完全自动' } as Record<string, string>)[id] || id, ...(kimiPermissionDetail[id] ? { detail: kimiPermissionDetail[id] } : {}) })), images: true, files: true, plan: !!prompt?.plan_mode, goal: !!prompt?.goal_objective, steer: !!api.paths?.['/api/v1/sessions/{session_id}/steer']?.post, modes: [], skills: skills.status === 'fulfilled' ? (skills.value.skills || []) : [], models: models.status === 'fulfilled' ? kimiModels(models.value.items) : [] };
  }
  /** Host-wide defaults (`/api/v1/config`) that a new conversation starts with. */
  private async hostDefaults(device: string, schema: any): Promise<ActiveSettings> {
    if (!schema?.paths?.['/api/v1/config']?.get) return {};
    try {
      const config = await this.request(this.path(device, '/api/v1/config'));
      const thinking = config?.thinking, effort = thinking?.enabled === false ? 'off' : typeof thinking?.effort === 'string' ? thinking.effort : undefined;
      return { ...(typeof config?.default_model === 'string' ? { model: config.default_model } : {}), ...(effort ? { effort } : {}), ...(typeof config?.default_permission_mode === 'string' ? { permission: config.default_permission_mode } : {}) };
    } catch { return {}; }
  }
  private management = new Map<string, Promise<DeviceOptions>>();
  deviceOptions(device: string, refresh = false): Promise<DeviceOptions> {
    if (refresh) { this.schemas.delete(device); this.management.delete(device); }
    if (!this.management.has(device)) this.management.set(device, (async () => {
      const [modelResult, schemaResult] = await Promise.allSettled([this.request(this.path(device, '/api/v1/models')), this.schema(device)]);
      if (schemaResult.status === 'rejected') throw schemaResult.reason;
      const schema = schemaResult.value, models = modelResult.status === 'fulfilled' ? modelResult.value : {};
      const paths = schema.paths || {}, actions: SessionAction[] = [];
      for (const action of ['archive', 'delete', 'fork'] as const) if (paths['/api/v1/sessions/{session_id}:' + action]?.post) actions.push(action);
      // Kimi Code Server 2.7/2.8 exports only some routes from runSessionAction.
      // Its bundled API reference and dispatcher both expose :fork, but the
      // generated OpenAPI omits it. Limit this compatibility rule to that server.
      if (!actions.includes('fork') && schema.info?.title === 'Kimi Code Server API' && /^2\.(7|8)\./.test(schema.info?.version || '') && paths['/api/v1/sessions/{session_id}:archive']?.post?.operationId === 'runSessionArchiveAction') actions.push('fork');
      if (paths['/api/v1/sessions/{session_id}/profile']?.post) actions.push('rename');
      if (modelResult.status === 'rejected') this.management.delete(device);
      const defaults = await this.hostDefaults(device, schema);
      return { actions, models: kimiModels(models.items), defaults, workspace: !!paths['/api/v1/fs:mkdir']?.post, dispatch: false, ...(modelResult.status === 'rejected' ? { note: '模型列表暂时不可用，会话管理仍可使用' } : {}) };
    })().catch(error => { this.management.delete(device); throw error; }));
    return this.management.get(device)!;
  }
  async sessionAction(device: string, session: string, action: SessionAction, value?: string) {
    if (!(await this.deviceOptions(device)).actions.includes(action)) throw new Error('当前 Kimi 主机没有提供此会话操作');
    const result = await this.request(this.path(device, '/api/v1/sessions/' + encodeURIComponent(session) + (action === 'rename' ? '/profile' : ':' + action)), action === 'rename' ? { title: value } : {});
    if (action === 'fork') return result.session || result;
  }
  async createWorkspace(device: string, path: string) {
    await this.request(this.path(device, '/api/v1/fs:mkdir'), { path });
    await this.request(this.path(device, '/api/v1/workspaces'), { root: path, idempotency_key: this.io.uuid() });
  }
  // Kimi Code Server cancels the active turn with `:cancel`; older hosts that
  // still advertise `:abort` keep working. The schema decides, not a guess.
  async abort(device: string, session: string) {
    const paths = (await this.schema(device).catch(() => ({})))?.paths || {};
    const route = paths['/api/v1/sessions/{session_id}:cancel']?.post || !paths['/api/v1/sessions/{session_id}:abort']?.post ? ':cancel' : ':abort';
    return this.request(this.path(device, `/api/v1/sessions/${encodeURIComponent(session)}${route}`), route === ':cancel' ? { include_background: true } : {});
  }
  /** Injects text into the running turn at the host's next safe point (`/steer`). Never retried. */
  async steer(device: string, session: string, text: string, messageId: string) {
    return this.request(this.path(device, `/api/v1/sessions/${encodeURIComponent(session)}/steer`), { prompt_id: messageId, content: [{ type: 'text', text }] });
  }
  answer(device: string, session: string, interaction: string, body: unknown) { return this.request(this.path(device, `/api/v1/sessions/${encodeURIComponent(session)}/interactions/${encodeURIComponent(interaction)}`), kimiAnswer(body)); }
  older(device: string, session: string, agent: string, ordinal: number) { return this.request<{ turns: Turn[]; has_more: boolean }>(this.path(device, `/api/v1/sessions/${encodeURIComponent(session)}/agents/${encodeURIComponent(agent)}/turns?before_ordinal=${ordinal}&page_size=30`)); }
  watch(device: string, session: string | undefined, onFrame: (frame: Frame) => void, onStatus: (state: string) => void) {
    let stopped = false, socket: Socket | undefined, attempts = 0, timer: ReturnType<typeof setTimeout> | undefined, watchdog: ReturnType<typeof setInterval> | undefined, unpark: (() => void) | undefined;
    // All watchers of a host share one gate; fatal auth errors stop retries.
    const later = (error?: unknown) => {
      clearTimeout(timer); if (stopped) return;
      const state = error === undefined ? this.gates.check(device) : this.gates.failure(device, error);
      if (state.fatal) { onStatus(state.fatal); unpark?.(); unpark = this.gates.park(device, () => { unpark = undefined; if (!stopped) void connect(); }); return; }
      attempts++; timer = setTimeout(connect, Math.max(state.wait, 250));
    };
    const connect = async () => {
      if (stopped) return;
      const gate = this.gates.check(device);
      if (gate.fatal || gate.wait > 0) { later(); return; }
      onStatus(attempts ? '正在重连' : '正在连接');
      try {
        const token = await this.token(); if (stopped) return;
        const ws = socket = this.io.socket(REMOTE.replace('https:', 'wss:') + this.path(device, '/api/v1/ws'), token);
        let lastFrame = Date.now(); let closed = false;
        const reconnect = () => {
          if (closed) return; closed = true; clearInterval(watchdog);
          if (stopped) return;
          onStatus('连接中断，自动重连');
          later(new Error('Kimi 连接中断'));
        };
        // The host pings every 10 s and drops clients that send nothing for 20 s,
        // so one delayed ping used to cost the connection. Answer proactively
        // every 10 s; reconnect after 25 s without any frame (hung handshake or
        // stale connection), as the protocol recommends.
        let lastSent = Date.now(), opened = false;
        watchdog = setInterval(() => {
          if (Date.now() - lastFrame > 25000) { ws.close(); reconnect(); return; }
          if (opened && Date.now() - lastSent >= 10000) { lastSent = Date.now(); try { ws.send('{"type":"pong"}'); } catch { ws.close(); reconnect(); } }
        }, 5000);
        ws.onopen = () => {
          if (stopped) { ws.close(); return; }
          opened = true; lastSent = Date.now();
          if (session) ws.send(JSON.stringify({ type: 'subscribe', session_id: session, request_id: this.io.uuid() }));
          else onStatus('已连接');
        };
        ws.onmessage = event => {
          if (stopped || closed) return;
          if (attempts) this.gates.success(device);
          lastFrame = Date.now(); attempts = 0;
          try {
            const frame = JSON.parse(event.data);
            if (frame.type === 'ping') { lastSent = Date.now(); ws.send('{"type":"pong"}'); return; }
            if (frame.type === 'response' && frame.code !== 0) { onStatus(frame.msg || '订阅失败'); return; }
            if (frame.type === 'turns') this.gates.success(device);
            if (frame.type === 'turns') onStatus('已连接');
            onFrame(frame);
          } catch { onStatus('无法解析远程消息'); }
        };
        ws.onclose = reconnect;
        ws.onerror = () => { ws.close(); reconnect(); };
      } catch (error) {
        if (stopped) return;
        onStatus(error instanceof Error ? error.message : '连接失败');
        later(error);
      }
    };
    void connect();
    return () => { stopped = true; clearTimeout(timer); clearInterval(watchdog); unpark?.(); socket?.close(); };
  }
}
