import { QuotaStore } from '../core/quota';
import { LatestValue } from '../core/latest-value';
import { NativeChatProjection } from '../core/native-chat-projection';
import { recordsFromFrame, sessionModelFromFrame } from '../core/usage';
import { codexUsageDescription, parseCodexUsage, type CodexUsageRow } from '../core/codex-usage';
import { artifactPath, checkedArtifact } from '../core/artifacts';
import { DSHRemoteClient } from '../core/dsh-remote';
import { ClaudeClient } from '../core/claude';
import type { ProcessTransport } from '../core/stdio';
import { QoderClient } from '../core/qoder';
import { ConversationPool, type CachedConversation, type PooledConversation } from '../core/conversation-pool';
import { leadingThrottle, type ThrottleState } from '../core/throttle';
import { BackgroundConnections, warmConversationKeys } from '../core/background-connections';
import { noCapabilities, type ChatAgent, type SendOptions, type CreateOptions, type DeviceOptions, type SessionAction, type MCPServer, type ReviewTarget } from '../core/agent';
import { DispatchJournal } from '../core/dispatch-journal';
import { localAgentIDs, localAgentSettings, type LocalAgentID } from '../core/local-launch';
import { TextDispatcher } from '../core/text-dispatch-runner';
import { handoffPrompt, type HandoffMode } from '../core/handoff';
import { decorateConversation } from '../core/dispatch-view';
import { agentTools, TaskDeduplicator } from '../core/ai-tools';
import { localAvailable, processRPC, processTransport } from './process';
import { native, emit, socket, qoderStream } from './platform';
import { CodexAccounts } from '../core/codex-accounts';
import { CodexClient, type CodexIO } from '../core/codex';
import { KimiClient, emptyConversation, interrupted, type Runtime } from '../core/kimi';
import { AgentHub, providers, visiblePrompt, type ProviderID, type HubSnapshot, type HubAdapter } from '../core/hub';
import { RelayHost } from '../relay/host';
import { RequestMeter } from '../core/request-governor';
import { RelayWorkspace, shareConversations } from '../relay/workspace';

// Counts outgoing HTTP per host and minute; a burst over the limit is reported once.
const requestMeter = new RequestMeter(120, (host, count) => emit('fatal', { message: `检测到对 ${host} 的请求过于频繁（每分钟 ${count} 次），请检查连接状态` }));
const base = {
  uuid: () => nativeUUID(), request: (url: string, options: any) => { requestMeter.record(url); return native('http', { url, options }); },
  load: (provider: string) => native('load', { provider }), save: (provider: string, value: any) => native('save', { provider, value }),
};
const kimiIO: Runtime = { ...base, trace: (event, data) => { if (event === 'connection') { connectionDiagnostics.push({ ...data, at: Date.now() }); if (connectionDiagnostics.length > 80) connectionDiagnostics.shift(); } }, binary: (url, headers) => native('binaryHTTP', { url, headers }), load: () => base.load('kimi'), save: value => base.save('kimi', value), socket: (url, token) => socket(url, { Authorization: `Bearer ${token}` }) };
const connectionDiagnostics: any[] = [];
const codexIO: CodexIO = {
  ...base, load: () => base.load('codex'), save: value => base.save('codex', value), socket,
  decodeChunks: (chunks, size) => { const result = nativeDecodeChunks(chunks, size); if (result == null) throw new Error('Codex 分段数据无效'); return result; },
  trace: (event, data) => { if (event === 'connection') { connectionDiagnostics.push({ ...data, at: Date.now() }); if (connectionDiagnostics.length > 80) connectionDiagnostics.shift(); } },
  randomSecret: () => nativeRandom(), sha256: text => native('sha256', { text }),
  readDesktopLogin: () => native('desktopLogin'),
  createKey: () => native('key', { operation: 'create' }), getKey: keyId => native('key', { operation: 'get', keyId }),
  deleteKey: keyId => native('key', { operation: 'delete', keyId }), sign: (keyId, payload) => native('key', { operation: 'sign', keyId, payload }),
  authorize: (url, state) => native('authorize', { url, state }),
};
const remote = { kimi: new KimiClient(kimiIO), codex: new CodexClient(codexIO) };
let activeCodex: CodexClient | CodexAccounts = remote.codex;
const dsh = new DSHRemoteClient({ load: () => base.load('dsh-remote'), save: value => base.save('dsh-remote', value), connect: () => processRPC('deepseek-remote'), uuid: base.uuid });
dsh.onUsage = records => emit('usageRecords', { records });
const clients: Record<ProviderID, ChatAgent & HubAdapter> = {
  ...remote,
  'codex-local': new CodexClient(codexIO, { available: () => localAvailable('codex-local'), connect: async () => {
    // Only the plugin's private child. Leave the user's Codex config and
    // the remote host's unload policy untouched.
    const rpc = await processRPC('codex-local', undefined, hostedByDSH ? ['-c', 'thread_unload_delay_secs=0'] : undefined);
    try { const init = await rpc.rpc('initialize', { clientInfo: { name: 'agent-connect', title: 'Agent Connect', version: '0.4.0' }, capabilities: { experimentalApi: true } }); rpc.codexHome = init?.codexHome; rpc.notify('initialized'); return rpc; }
    catch (e) { rpc.close(); throw e; }
  } }),
  deepseek: dsh,
  claude: new ClaudeClient({ available: () => localAvailable('claude'), process: (cwd, args) => processTransport('claude', cwd, args), sessions: () => native('claudeSessions'), history: id => native('claudeHistory', { session: id }), manage: (session, action) => native('claudeManage', { session, action }), uuid: base.uuid }),
  // Qoder CLI speaks the same stream protocol as Claude Code; its launch flags come from the official Agent SDK.
  qoder: new ClaudeClient({ label: 'Qoder', alias: 'Qoder', sessionArgs: (fresh, id) => [fresh ? '--session-id' : '--resume', id], available: () => localAvailable('qoder'), process: (cwd, args) => processTransport('qoder', cwd, args), sessions: () => native('qoderSessions'), history: id => native('qoderHistory', { session: id }), manage: (session, action) => native('qoderManage', { session, action }), uuid: base.uuid }),
  // The web API uses WebKit only for sign-in; native REST/SSE handles everything afterwards.
  'qoder-web': new QoderClient({ canRegister: () => !hostedByDSH || completingQoderLogin, request: async (method, path, body, deviceId) => native('qoderRequest', { method, path, ...(body === undefined ? {} : { body }), ...(deviceId ? { deviceId } : {}) }), stream: qoderStream, load: () => base.load('qoder-web'), save: value => base.save('qoder-web', value), uuid: base.uuid, logout: () => native('qoderLogout') }),
};
for (const client of Object.values(clients)) shareConversations(client);
for (const provider of ['codex', 'codex-local'] as const) {
  (clients[provider] as CodexClient).onUsage = (device, frame) => {
    const agentID = JSON.stringify([provider, device]), known = hub.findDevice(agentID);
    const records = recordsFromFrame({ provider, session: frame.session_id!, agentID, agentName: known?.name || (provider === 'codex-local' ? '本机 · Codex' : '远程 Codex'), channel: provider === 'codex-local' ? '本机 Agent' : '远程 Agent' }, frame);
    if (records.length) emit('usageRecords', { records });
  };
}
let preferences: any = {}, chatKey = '', sideKey = '';
const pushSide = leadingThrottle(() => {
  const entry = pool.get(sideKey);
  if (!entry) return;
  const c = entry.conversation;
  emit('sideChat', { key: sideKey, status: entry.status, running: c.turns.some(t => t.status === 'running'),
    pending: c.interactions.length > 0, error: c.error || '',
    rows: c.turns.slice(-30).flatMap(t => t.items.filter(i => (i.type === 'user_message' || i.type === 'assistant_message') && i.text)
      .map(i => ({ id: JSON.stringify([t.turn_id, i.item_id]), role: i.type === 'user_message' ? 'user' : 'assistant', text: i.type === 'user_message' ? visiblePrompt(i.text) : i.text! })).filter(r => r.text)) });
}, 90, Date.now, { last: 0 });
const chatThrottle: ThrottleState = { last: 0 }, pushChat = leadingThrottle(publishChat, 40, Date.now, chatThrottle);
let cacheTimer: ReturnType<typeof setTimeout> | undefined, pendingSummary: HubSnapshot | undefined, summarySavedAt = 0, refreshTimer: ReturnType<typeof setInterval>;
// Inside DSH the host opens conversations on demand. Warming would resume Codex
// threads nobody opened, and Codex then reports them as just updated.
let warming = false, warmingEnabled = false, hostedByDSH = false, recentTimer: ReturnType<typeof setTimeout>;
let selectedCache: { key: string; value: CachedConversation } | undefined;
const chatProjection = new NativeChatProjection();
const cacheWrites = new Map<string, ReturnType<typeof setTimeout>>();
export function releaseCodexReader(key: string) {
  const entry = pool.get(key);
  if (!hostedByDSH || !entry || pool.observed(key) || entry.conversation.interactions.length) return;
  const { client, session, device } = entry;
  if (client instanceof CodexAccounts ? client.holdsThread(device, session) : !(client instanceof CodexClient) || client.holdsThread(session, device)) return;
  pool.close(key);
}
// Each write stores the whole conversation, so streaming turns are coalesced
// to one write per 15 s; a finished turn (or idle change) is written after 1 s.
function cacheConversation(entry: PooledConversation, settled = false) {
  if (!entry.loaded) return;
  const running = entry.conversation.turns.some(t => t.status === 'running');
  if (settled) { clearTimeout(cacheWrites.get(entry.key)); cacheWrites.delete(entry.key); }
  if (cacheWrites.has(entry.key)) return;
  cacheWrites.set(entry.key, setTimeout(() => {
    cacheWrites.delete(entry.key);
    if (pool.get(entry.key) === entry && entry.loaded) {
      void native('conversationCacheWrite', { key: entry.key, value: { conversation: entry.conversation, capabilities: entry.capabilities } }).catch(() => {});
      releaseCodexReader(entry.key);
    }
  }, running && !settled ? 15000 : 1000));
}
// Workspace diffs are fetched only on demand and cached briefly per conversation.
const workspaceDiffs = new Map<string, { value: { sha: string; diff: string }; until: number }>();
const pool = new ConversationPool((entry, frame) => {
  if (frame?.type === 'turn.ended' && interrupted(frame.turn)) {
    // The reader can be released immediately on switch. Persist its last
    // streamed answer now instead of losing the deferred write on close.
    clearTimeout(cacheWrites.get(entry.key));
    cacheWrites.delete(entry.key);
    saveTranscript(entry.key, entry);
  } else cacheConversation(entry, frame?.type === 'turn.ended');
  dispatchJournal.event(entry.key, entry.conversation, frame);
  textDispatch.observe(entry, frame);
  if (frame) {
    const row = hub.findSession(entry.key);
    if (row) {
      const device = hub.device(row.deviceId), identity = { provider: row.provider, session: row.remoteId, agentID: row.deviceId, agentName: device.name, channel: device.remoteId === 'localhost' ? '本机 Agent' : '远程 Agent' };
      const records = recordsFromFrame(identity, frame), reference = sessionModelFromFrame(identity, frame);
      if (reference) emit('usageModel', reference);
      if (records.length) emit('usageRecords', { records });
    }
  }
  if (frame?.type === 'item.started' || frame?.type === 'turn.started') hub.observePrompt(entry.key, frame);
  if (frame?.type === 'read_state') hub.setRead(entry.key, !frame.unread);
  if (frame?.type === 'turn.ended') hub.setRead(entry.key, entry.key === chatKey);
  if (frame?.type === 'turn.ended' || frame?.type === 'turn.diff') workspaceDiffs.delete(entry.key);
  if (frame?.type === 'session' && frame.session) {
    const row = hub.findSession(entry.key);
    if (['deleted', 'archived'].includes(frame.change)) hub.remove(entry.key);
    else if (row) hub.upsert(hub.device(row.deviceId), frame.session);
  }
  if (frame && ['turn.started', 'turn.ended', 'interaction'].includes(frame.type)) hub.activity(entry.key, entry.conversation.turns.some(t => t.status === 'running'), entry.conversation.interactions.length > 0);
  if (entry.key === chatKey) pushChat();
  if (entry.key === sideKey) pushSide();
}, 32);
// Startup snapshots hide Codex until its account store is restored. They must
// not replace the on-disk session index while a slow login is still loading.
let summariesReady = false;
const nativeSnapshots = new LatestValue<HubSnapshot>(snapshot => emit('snapshot', snapshot));
const hub = new AgentHub(clients, snapshot => {
  nativeSnapshots.push(snapshot); quotaStore.reconcile(snapshot.devices);
  relayWorkspace.snapshot(snapshot);
  if (!snapshot.devices.some(d => d.provider === 'deepseek' && d.status === 'online')) emit('usageSources', { provider: 'deepseek', replace: true, sources: [] });
  // Running sessions change updatedAt on every activity; persist the summary at most every 10 s.
  if (summariesReady) pendingSummary = snapshot;
  if (!cacheTimer) cacheTimer = setTimeout(() => { cacheTimer = undefined; const value = pendingSummary; pendingSummary = undefined; if (value) { summarySavedAt = Date.now(); void native('cacheSave', { devices: value.devices, sessions: value.sessions.slice(0, 3000) }); } }, Date.now() - summarySavedAt > 10000 ? 1500 : 10000 - (Date.now() - summarySavedAt));
  const allowed = new Set(snapshot.sessions.map(s => s.id)); pool.reconcile(allowed);
  pool.retain(new Set(snapshot.sessions.filter(s => s.isRunning || s.needsAttention).map(s => s.id)));
  if (warmingEnabled) { background.reconcile(snapshot.devices); void warmRecent(); }
  if (sideKey && !allowed.has(sideKey)) {
    emit('sideChat', { key: sideKey, rows: [], running: false, pending: false, status: '', error: '侧边对话已不可用，可以新开一段。' });
    sideKey = ''; pool.protectSide('');
  }
  if (chatKey && !allowed.has(chatKey)) { chatKey = ''; publishChat(); }
  if (chatKey && !pool.get(chatKey)) {
    const s = snapshot.sessions.find(s => s.id === chatKey), d = snapshot.devices.find(d => d.id === s?.deviceId);
    if (s && d?.access === 'ready' && d.status === 'online') setTimeout(() => { void select(chatKey).catch(() => {}); }, 0);
  }
}, id => !hostedByDSH || (id !== 'qoder' && preferences.localAgents?.[id]?.enabled !== false));
function saveTranscript(key: string, { conversation, capabilities }: CachedConversation) {
  void native('conversationCacheWrite', { key, value: { conversation, capabilities } }).catch(() => {});
}
const relayWorkspace = new RelayWorkspace(hub, provider => clients[provider as ProviderID], (peer, event, data) => relay.event(event, data, peer), relayCommand,
  key => { if (hostedByDSH) emit('dshInteraction', { key }); }, {
    read: async key => (await native<CachedConversation | null>('conversationCacheRead', { key }))?.conversation,
    save: (key, value) => { if (!pool.get(key)?.loaded) saveTranscript(key, value); },
  });
export const interactionState = relayWorkspace.interactions;
const relay = new RelayHost({
  load: () => native('load', { provider: 'relay' }),
  save: value => native('save', { provider: 'relay', value }),
  request: (url, options) => native('relayHttp', { url, options }), socket: url => socket(url, {}, true),
  changed: state => emit('relay', state), join: peer => relayWorkspace.join(peer), leave: peer => relayWorkspace.leave(peer),
  command: (peer, method, params) => relayWorkspace.command(peer, method, params),
});
const quotaStore = new QuotaStore(d => clients[d.provider].quota?.(d.remoteId), rows => { emit('quotas', { rows }); relayWorkspace.broadcast('quotas', { rows }); });
const background = new BackgroundConnections(d => clients[d.provider], (device, frame) => {
  if ((frame.type === 'item.started' || frame.type === 'turn.started') && frame.session_id)
    hub.observePrompt(JSON.stringify([device.provider, device.remoteId, frame.session_id]), frame);
  if (frame.type === 'threadStatus') {
    hub.activity(JSON.stringify([device.provider,device.remoteId,frame.session_id]), frame.running, frame.pending);
  }
  if (frame.type === 'session' && frame.session) {
    const key = JSON.stringify([device.provider, device.remoteId, frame.session.id]);
    if (['deleted', 'archived'].includes(frame.change)) hub.remove(key);
    else hub.upsert(device, frame.session);
  }
}, device => {
  // Prime only device-wide metadata on the persistent socket. Opening a
  // conversation, even momentarily, would be the wrong lifecycle here.
  if (!hostedByDSH || !warmingEnabled) return;
  const client = clients[device.provider];
  void client.deviceOptions?.(device.remoteId).then(options => {
    if (hub.findDevice(device.id)?.access === 'ready' && options.models.length) {
      deviceOptionCache.set(device.id,options);
      optionsAt.set(device.id,Date.now());
    }
  }).catch(() => {});
});
async function warmRecent() {
  if (warming || !warmingEnabled || hostedByDSH) return;
  warming = true;
  try {
    const keys = warmConversationKeys(hub.snapshot(), preferences.recentConversations || [], chatKey);
    let next = 0;
    await Promise.all(Array.from({ length: Math.min(2, keys.length) }, async () => {
      while (next < keys.length && warmingEnabled) {
        const key = keys[next++]; if (pool.get(key)) continue;
        try { await pool.ready(open(key), 30000); } catch { /* The subscription owns its background retries. */ }
      }
    }));
  } finally {
    warming = false;
    // Other devices may finish discovery while this batch is connecting.
    // Start their live chats promptly instead of waiting for the next refresh.
    if (warmingEnabled && warmConversationKeys(hub.snapshot(), preferences.recentConversations || [], chatKey).some(key => !pool.get(key))) setTimeout(() => { void warmRecent(); }, 500);
  }
}
function publishChat() {
  clearTimeout(chatThrottle.timer); chatThrottle.timer = undefined; chatThrottle.last = Date.now();
  const entry = pool.get(chatKey);
  const cached = selectedCache?.key === chatKey ? selectedCache.value : undefined;
  const conversation = entry?.loaded || entry?.conversation.turns.length ? entry.conversation : cached?.conversation || emptyConversation();
  const shown = textDispatch.pending(chatKey).length ? { ...conversation, interactions: [...conversation.interactions, ...textDispatch.pending(chatKey)] } : conversation;
  emit('chat', { key: chatKey, status: entry?.status ? readableError(new Error(entry.status)) : (chatKey ? '设备离线，上线后会自动连接' : ''), conversation: chatProjection.project(chatKey, decorateConversation(shown, deviceLabel)), capabilities: entry?.loaded ? entry.capabilities : cached?.capabilities || entry?.capabilities || noCapabilities() });
}
function open(key: string, force = false) {
  const s = hub.session(key), d = hub.device(s.deviceId);
  if (d.access !== 'ready') throw new Error('请先完成这台设备的配对');
  if (d.status !== 'online' && !offlineReadable(s.provider)) throw new Error('设备离线，请确认 Agent 正在运行');
  return pool.open(key, clients[s.provider], d.remoteId, s.remoteId, s.cwd, force);
}
/** Claude Code and Qoder keep transcripts on this Mac, so they open read-only while the agent is off. */
function offlineReadable(provider: ProviderID) { return provider === 'claude' || provider === 'qoder';
}
async function select(key: string, force = false) {
  chatProjection.reset();
  chatKey = key; pool.protect(key);
  if (key) {
    const d = hub.device(hub.session(key).deviceId);
    if (d.access !== 'ready') throw new Error('请先完成这台设备的配对');
    if (!pool.get(key)?.loaded) {
      const cached = await native<CachedConversation | null>('conversationCacheRead', { key }).catch(() => null);
      if (chatKey !== key) return;
      if (cached?.conversation && Array.isArray(cached.conversation.turns)) {
        selectedCache = { key, value: { ...cached, conversation: { ...cached.conversation, interactions: [], error: undefined } } };
        pool.hydrate(key, selectedCache.value); publishChat();
      }
    } else void native('conversationCacheTouch', { keys: [key] }).catch(() => {});
    if (d.access === 'ready' && (d.status === 'online' || offlineReadable(hub.session(key).provider))) open(key, force);
    if (selectedCache?.key === key) pool.hydrate(key, selectedCache.value);
    preferences.recentConversations = [key, ...(preferences.recentConversations || []).filter((id: string) => id !== key)].slice(0, 12);
    clearTimeout(recentTimer); recentTimer = setTimeout(() => { void native('preferencesSave', preferences).catch(() => {}); }, 1000);
  }
  publishChat();
}
async function settings() { relayWorkspace.broadcast('workspace', mobileWorkspace()); emit('settings', { preferences, localAgents: await native('localCatalog'), aiAccess: await native('aiStatus'), dshRemote: dsh.publicConfig }); }
async function saveSettings(p: any) {
  const restart = p.localAgent?.id as ProviderID | undefined;
  if (restart && !localAgentIDs.includes(restart as LocalAgentID)) throw new Error('未知本机 Agent');
  if (restart) { preferences.localAgents = { ...preferences.localAgents, [restart]: localAgentSettings(restart as LocalAgentID, p.localAgent, preferences.localAgents?.[restart]) }; }
  if (p.deviceId) { hub.device(p.deviceId); preferences.descriptions = { ...preferences.descriptions, [p.deviceId]: String(p.description || '').slice(0, 500) }; }
  if (p.aiAccess) preferences.aiAccess = { enabled: !!p.aiAccess.enabled, allowTasks: !!p.aiAccess.allowTasks };
  if (hostedByDSH && typeof p.relayEnabled === 'boolean') preferences.relayEnabled = p.relayEnabled;
  if (typeof p.textDispatch === 'boolean') preferences.textDispatch = p.textDispatch;
  await native('preferencesSave', preferences);
  if (restart) { hub.forget(restart); clients[restart].suspend?.(); await hub.restore([restart]); void hub.refresh(true); }
  await settings();
}
// User actions re-arm parked connections and auth-blocked discovery.
function rearm(provider?: string, device?: string) {
  if (!provider || provider === 'codex') activeCodex.resetConnections(provider ? device : undefined);
  if (!provider || provider === 'kimi') remote.kimi.resetConnections(provider ? device : undefined);
  if (provider === 'codex' || provider === 'kimi') hub.unblock(provider); else if (!provider) hub.unblock();
}
const loginFlows = new Map<string, any>(); let loginGeneration = 0;
/// `qodercli login` prints a device-authorization URL and waits for the browser.
let qoderLoginProcess: ProcessTransport | undefined;
let completingQoderLogin = false;
async function qoderLocalLogin(generation: number) {
  qoderLoginProcess?.close();
  const transport = qoderLoginProcess = await processTransport('qoder', undefined, ['login']);
  transport.onText = line => { const url = line.match(/https:\/\/qoder\.com\/device\/[^\s]+/); if (url && generation === loginGeneration) emit('login', { provider: 'qoder', code: '', url: url[0] }); };
  transport.onClose = message => {
    if (qoderLoginProcess === transport) qoderLoginProcess = undefined;
    if (generation !== loginGeneration) return;
    if (/退出（0）/.test(message)) { emit('login', { provider: 'qoder', complete: true }); void hub.refresh(); }
    else emit('login', { provider: 'qoder', error: 'Qoder 登录未完成：' + message });
  };
  return null;
}
/// WebKit handles sign-in only; native REST/SSE takes over after /api/v1/me succeeds.
async function qoderWebLogin(generation: number) {
  await native('qoderLoginOpen');
  if (generation !== loginGeneration) void native('qoderLoginClose').catch(() => {});
  return null;
}
async function login(provider: 'kimi' | 'codex' | 'qoder' | 'qoder-web', accountId?: string) {
  const generation = ++loginGeneration;
  if (provider === 'qoder') return qoderLocalLogin(generation);
  if (provider === 'qoder-web') return qoderWebLogin(generation);
  const client = provider === 'codex' ? activeCodex : remote.kimi;
  const flow = client instanceof CodexAccounts ? await client.beginLogin(accountId) : await client.beginLogin();
  if (generation !== loginGeneration) return;
  loginFlows.set(provider, flow);
  emit('login', { provider, code: flow.user_code, url: flow.verification_uri_complete || flow.verification_uri });
  let interval = Math.max(5, Number(flow.interval) || 5) * 1000;
  const poll = async () => { if (generation !== loginGeneration) return; try {
    const result = client instanceof CodexAccounts
      ? await client.pollLogin(flow, () => generation === loginGeneration)
      : await client.pollLogin(flow);
    if (generation !== loginGeneration) return;
    if (result === 'success') {
      loginFlows.delete(provider); rearm(provider);
      await hub.restore([provider]);
      if (generation === loginGeneration) emit('login', { provider, complete: true });
      void hub.refresh(true);
      return;
    }
    if (result === 'slow_down') interval += 5000; setTimeout(poll, interval);
  } catch (e) { if (generation === loginGeneration) emit('login', { provider, error: e instanceof Error ? e.message : '登录失败' }); } };
  setTimeout(poll, interval); return null;
}
const tasks = new Map<string, TaskDeduplicator>();
let dispatchSave: ReturnType<typeof setTimeout> | undefined;
const dispatchJournal = new DispatchJournal(rows => {
  preferences.dispatchTasks = rows; emit('dispatchTasks', { rows }); relayWorkspace.broadcast('dispatchTasks', { rows });
  clearTimeout(dispatchSave); dispatchSave = setTimeout(() => { void native('preferencesSave', preferences).catch(e => emit('fatal', { message: e.message })); }, 400);
});
async function persistDispatch() { clearTimeout(dispatchSave); await native('preferencesSave', preferences); }

const deviceOptionCache = new Map<string, DeviceOptions>();
const optionsAt = new Map<string,number>();
let usageSummaryTask: Promise<any[]> | undefined;
async function usageSummaries(kimiTargets: { device: string; session: string }[] = [], localRows: CodexUsageRow[] = []) {
  if (usageSummaryTask) return usageSummaryTask;
  usageSummaryTask = (async () => {
    const results: any[] = [];
    emit('usageSummaryStatus', { running: true });
    try {
      const emitCodex = (rows: CodexUsageRow[], device: string, name: string, local = false) => {
        const records = rows.map(r => ({ ...r, id: `codex/${device}/${r.session}/database`, provider: 'codex', agentID: JSON.stringify([local ? 'codex-local' : 'codex', device]), agentName: name, channel: local ? '本机 Agent' : '远程 Agent', model: r.model || '未归属模型', modelBasis: r.model ? 'session' : undefined, input: r.input ?? 0, output: r.output ?? 0, cached: r.cached ?? 0, source: local ? 'summary:codex-local-usage' : `summary:codex-remote:${device}`, kind: 'snapshot' }));
        emit('usageRecords', { records });
      };
      await Promise.all([(async () => { const value = await dsh.usageSummary(); emit('usageSources', { provider: 'deepseek', replace: true, sources: value.sources }); results.push(...value.sources); })(), ...(localRows.length ? [(async () => {
        try {
          const rows = parseCodexUsage({ exitCode: 0, stdout: JSON.stringify({ rows: localRows }) });
          const details = await (clients['codex-local'] as CodexClient).usageBreakdown('localhost', rows, found => emitCodex(found, 'localhost', '本机 · Codex', true));
          emit('usageSources', { sources: [{ id: JSON.stringify(['codex-local', 'localhost']), provider: 'codex-local', name: 'Codex', remote: false, state: 'ready', detail: '用量索引已读取 · ' + codexUsageDescription(details), updated: Date.now() / 1000 }] });
          results.push({ provider: 'codex-local', ...details });
        } catch { results.push({ provider: 'codex-local', unavailable: true }); }
      })()] : []), ...(['codex', 'kimi'] as const).map(async provider => {
        if (!hub.snapshot().accounts.find(a => a.id === provider)?.connected) {
          emit('usageSources', { provider, replace: true, sources: [] }); return;
        }
        try {
          // Independent device discovery, without listing conversations. Do not
          // infer remote availability from an old sidebar snapshot.
          const { devices } = await (provider === 'codex' ? activeCodex : remote.kimi).devices();
          const sources = devices.map(d => ({ id: JSON.stringify([provider, d.device_id]), provider, name: d.alias || provider, remote: true, state: 'probing', detail: '正在探测设备用量接口' }));
          emit('usageSources', { provider, replace: true, sources });
          for (let i = 0; i < devices.length; i += 2) {
            const batch = await Promise.all(devices.slice(i, i + 2).map(async d => {
              const source = { id: JSON.stringify([provider, d.device_id]), provider, name: d.alias || provider, remote: true };
              if (provider === 'codex' && d.pairing !== 'paired') return { ...source, state: 'unavailable', detail: '已发现设备 · 需要单独配对' };
              if (d.status !== 'online') return { ...source, state: 'unavailable', detail: '设备离线 · 保留上次已读用量' };
              try {
                if (provider === 'kimi') {
                  const sessions = [...new Set(kimiTargets.filter(t => t?.device === d.device_id && typeof t.session === 'string' && t.session.length > 0 && t.session.length <= 500).map(t => t.session))].slice(0, 5000);
                  let matched = 0, done = 0, failed = 0;
                  const quota = await remote.kimi.probeUsage(d.device_id).catch(() => ({ state: 'events', detail: '额度暂不可读' }));
                  for (let j = 0; j < sessions.length; j += 2) {
                    const references = (await Promise.all(sessions.slice(j, j + 2).map(async session => {
                      try { const model = await remote.kimi.sessionModel(d.device_id, session); if (model) { matched++; return { provider, session, agentID: source.id, model }; } failed++; }
                      catch { failed++; }
                      finally { done++; }
                    }))).filter(Boolean);
                    emit('usageModels', { models: references });
                    emit('usageSources', { sources: [{ ...source, state: 'probing', detail: `补全会话模型 ${done}/${sessions.length} · 已匹配 ${matched}` }] });
                  }
                  return { ...source, ...quota, detail: sessions.length ? `模型元数据 ${matched}/${sessions.length} 已补全${failed ? ` · ${failed} 个暂不可读` : ''}；无设备级 Token 汇总` : quota.detail, updated: Date.now() / 1000, models: matched, modelRequests: sessions.length, modelFailures: failed };
                }
                const rows = await activeCodex.usageSummary(d.device_id);
                emitCodex(rows, d.device_id, source.name);
                const breakdown = await activeCodex.usageBreakdown(d.device_id, rows, found => emitCodex(found, d.device_id, source.name));
                return { ...source, state: 'ready', detail: `用量索引 ${rows.length} 个会话 · ${codexUsageDescription(breakdown)}`, updated: Date.now() / 1000, rows: rows.length, models: rows.filter(r => r.model).length, breakdown };
              } catch (e) { return { ...source, state: 'unavailable', detail: e instanceof Error ? e.message : '设备用量探测失败' }; }
            }));
            results.push(...batch); emit('usageSources', { sources: batch });
          }
        } catch (e) {
          const detail = e instanceof Error ? e.message : '远程设备发现失败';
          // Preserve known devices on a transient discovery error, but label
          // their counters as cached instead of reporting successful probing.
          const sources = hub.snapshot().devices.filter(d => d.provider === provider).map(d => ({ id: d.id, provider, name: d.name, remote: true, state: 'unavailable', detail: '自动探测失败 · ' + detail }));
          emit('usageSources', { provider, replace: true, sources }); results.push(...sources);
        }
      })]);
      return results;
    } finally { emit('usageSummaryStatus', { running: false }); }
  })().finally(() => { usageSummaryTask = undefined; });
  return usageSummaryTask;
}
async function deviceOptions(id: string, refresh = false) {
  const d = hub.device(id), client = clients[d.provider];
  if (d.access !== 'ready' || d.status !== 'online') throw new Error('设备尚未连接');
  if (hostedByDSH && !refresh && Date.now() - (optionsAt.get(id) || 0) < 60000 && deviceOptionCache.has(id)) return deviceOptionCache.get(id)!;
  const options = await client.deviceOptions?.(d.remoteId, refresh) || { actions: [], models: [], workspace: d.remoteId === 'localhost', dispatch: false };
  if (options.models.length) optionsAt.set(id, Date.now());
  deviceOptionCache.set(id, options); emit('deviceOptions', { id, ...options });
  if (!options.models.length) {
    const recent = hub.snapshot().sessions.find(s => s.deviceId === id && !s.cached && !s.isRunning);
    if (recent && client.capabilities) {
      try {
        const caps = await client.capabilities(d.remoteId, recent.remoteId, recent.cwd);
        const updated = { ...options, models: caps.models }; deviceOptionCache.set(id, updated); emit('deviceOptions', { id, ...updated }); return updated;
      } catch (error) {
        const updated = { ...options, note: error instanceof Error ? error.message : '读取模型失败' };
        deviceOptionCache.set(id, updated); emit('deviceOptions', { id, ...updated }); return updated;
      }
    }
  }
  return options;
}
async function dispatchServers(source = ''): Promise<MCPServer[]> { return [await native<MCPServer>('dispatchConfig', { source })]; }
async function restoreDispatch() {
  const saved = Object.entries(preferences.dispatchSessions || {}) as [string, { provider: ProviderID; session: string }][];
  for (const [key, row] of saved) if (!['codex', 'kimi'].includes(row.provider)) clients[row.provider]?.configureDispatch?.(row.session, await dispatchServers(key));
}

// The source only needs to be read. When its host refuses a live connection (another client
// holds the Codex thread), the loaded or cached transcript is enough to brief the new Agent.
async function handoffSource(key: string) {
  const live = pool.get(key);
  // What is already on screen (loaded or restored from cache) is enough; never wait on a host that refuses.
  if (live?.loaded || live?.conversation.turns.length) return live.conversation;
  return pool.ready(open(key), 8000).then(e => e.conversation, async error => {
    const cached = await native<CachedConversation | null>('conversationCacheRead', { key }).catch(() => null);
    if (cached?.conversation?.turns?.length) return cached.conversation;
    throw new Error('读取不到原对话：' + readableError(error));
  });
}
/** "Qoder 本机 · 本机" for a device ID an Agent wrote; unknown IDs stay as written. */
function deviceLabel(deviceId: string) {
  const d = hub.snapshot().devices.find(x => x.id === deviceId);
  if (!d) return deviceId;
  const agent = providers.find(p => p.id === d.provider)?.name || d.provider;
  return agent + ' · ' + (d.remoteId === 'localhost' ? '本机' : d.name.replace(/\.local$/, ''));
}
/** Side chats opened on another Agent carry the main conversation in their first message. */
const handoffContext = new Map<string, { from: string; mode: HandoffMode }>();
// Plan B: Agents write `agent-connect` blocks; the client runs them and replies with results.
const textDispatch = new TextDispatcher({
  enabled: key => preferences.textDispatch !== false && !preferences.dispatchSessions?.[key],
  run: (key, request) => aiTool(request.action, request.args, true, key),
  reply: async (key, text) => { const e = await pool.ready(open(key)); await e.client.send(e.device, e.session, text, base.uuid()); },
  changed: key => { if (key === chatKey) publishChat(); if (hostedByDSH) emit('dshInteraction',{key}); },
  persist: rows => { preferences.textDispatchHandled = rows; void native('preferencesSave', preferences).catch(() => {}); },
  describe: deviceId => { const d = hub.snapshot().devices.find(x => x.id === deviceId); return d ? { device_name: d.name, provider: d.provider } : undefined; },
});
const required = (v: any, label: string, max = 200000) => { if (typeof v !== 'string' || !v.trim() || v.length > max) throw new Error('Invalid ' + label); return v; };
async function aiTool(name: string, a: any, internal = false, source = "", firstSend?: SendOptions, dispatch = false) {
  const snapshot = hub.snapshot();
  switch (name) {
    case 'list_devices': return snapshot.devices.filter(d => d.access === 'ready').map(d => ({ ...d, description: preferences.descriptions?.[d.id] || '', activeTasks: snapshot.sessions.filter(s => s.deviceId === d.id && s.isRunning).length, capabilities: deviceOptionCache.get(d.id) || null }));
    case 'list_projects': {
      const ready = new Set(snapshot.devices.filter(d => d.access === 'ready').map(d => d.id)), seen = new Set<string>();
      return snapshot.sessions.filter(s => ready.has(s.deviceId) && s.cwd.startsWith('/') && (!a.deviceId || s.deviceId === a.deviceId)).filter(s => { const key = JSON.stringify([s.deviceId, s.cwd]); if (seen.has(key)) return false; seen.add(key); return true; }).map(s => ({ deviceId: s.deviceId, cwd: s.cwd })).slice(0, 200);
    }
    case 'list_conversations': return snapshot.sessions.filter(s => (!a.deviceId || s.deviceId === a.deviceId) && (!a.search || (s.title + ' ' + s.cwd).toLowerCase().includes(String(a.search).toLowerCase()))).slice(0, Math.min(100, Math.max(1, Number(a.limit) || 50)));
    case 'read_conversation': case 'get_task': {
      const key = required(a.conversationId || a.taskId, 'conversationId', 1000), entry = await pool.ready(open(key));
      return { conversationId: key, status: entry.status, error: entry.conversation.error, taskStatus: entry.conversation.error ? 'failed' : entry.conversation.interactions.length ? 'needs_attention' : entry.conversation.turns.some(t => t.status === 'running') ? 'running' : 'idle', running: entry.conversation.turns.some(t => t.status === 'running'), needsAttention: entry.conversation.interactions.length > 0, turns: entry.conversation.turns.slice(-12), plan: entry.conversation.plan, goal: entry.conversation.goal, usage: entry.conversation.usage };
    }
    case 'create_task': {
      if (!internal && !preferences.aiAccess?.allowTasks) throw new Error('Task access is disabled');
      const deviceId = required(a.deviceId, 'deviceId', 1000), cwd = required(a.cwd, 'cwd', 4096), prompt = required(a.prompt, 'prompt'), requestKey = required(a.requestKey, 'requestKey', 200);
      if (!cwd.startsWith('/')) throw new Error('cwd must be an absolute path on the target device');
      let deduplicator = tasks.get(source); if (!deduplicator) { deduplicator = new TaskDeduplicator(); tasks.set(source, deduplicator); }
      return deduplicator.run(requestKey, { deviceId, cwd, prompt }, async () => {
        const previous = dispatchJournal.previous(source, requestKey, { deviceId, cwd, prompt });
        if (previous) {
          if (!previous.taskId || ['unknown', 'submitting', 'failed'].includes(previous.status)) throw new Error('该任务已提交过，结果尚未确认；请查看调度记录，不要重复下发。');
          return { taskId: previous.taskId, conversationId: previous.taskId, deviceId, accepted: true, status: previous.status };
        }
        const d = hub.device(deviceId); if (d.access !== 'ready' || d.status !== 'online') throw new Error('Device is not ready');
        const record = { id: base.uuid(), requestKey, source, deviceId, deviceName: d.name, provider: d.provider, cwd, prompt, reason: typeof a.reason === 'string' ? a.reason.slice(0, 1000) : '', status: 'submitting' as const, createdAt: Date.now(), updatedAt: Date.now() };
        dispatchJournal.add(record); await persistDispatch();
        try {
          const row = await createConversation({deviceId,cwd,model:firstSend?.model,dispatch},false);
          if (!row.title || row.title === '新对话') hub.upsert(d,{ id:row.remoteId, title:prompt.replace(/\s+/g,' ').slice(0,80),
            cwd, last_prompt:prompt.slice(0,240), updated_at:row.updatedAt });
          dispatchJournal.update(record.id, { taskId: row.id }); await persistDispatch();
          let conversationId = row.id;
          if (firstSend) {
            const text = internal && typeof a.mentionContext === 'string' ? a.mentionContext + prompt : prompt;
            const sent = await command('send', { key: row.id, text, messageId: record.id, options: firstSend });
            conversationId = sent?.key || row.id;
          } else {
            const entry = await pool.ready(open(row.id));
            await entry.client.send(entry.device, entry.session, prompt, record.id);
          }
          if (conversationId !== row.id) dispatchJournal.update(record.id, { taskId: conversationId });
          if (dispatchJournal.rows.find(r => r.id === record.id)?.status === 'submitting') dispatchJournal.update(record.id, { status: 'accepted' });
          await persistDispatch();
          return { taskId: conversationId, conversationId, deviceId, accepted: true };
        } catch (error) {
          const current = dispatchJournal.rows.find(r => r.id === record.id);
          if (current && !['completed', 'failed', 'stopped'].includes(current.status)) dispatchJournal.update(record.id, { status: 'unknown', error: error instanceof Error ? error.message : String(error) });
          await persistDispatch(); throw error;
        }
      });
    }
    default: throw new Error('Unknown tool');
  }
}
// The mobile facade reuses desktop commands; it cannot reach native RPC,
// account secrets or arbitrary settings. Creation keeps desktop selection intact.
function mobileWorkspace() {
  return { descriptions: preferences.descriptions || {}, workspaces: preferences.workspaces || [], dispatchTasks: dispatchJournal.rows,
    features: ['deviceOptions', 'readState', 'sessionAction', 'createWorkspace', 'create', 'mcpStatus', 'artifact', 'quotas', 'describeDevice'] };
}
async function relayCommand(method: import('../relay/workspace').WorkspaceMethod, p: any) {
  if (method === 'workspace') return mobileWorkspace();
  if (method === 'describeDevice') { await saveSettings({ deviceId: p.deviceId, description: p.description }); return mobileWorkspace(); }
  if (method === 'create') return createConversation(p, false);
  return command(method, p);
}
async function createConversation(p: any, focus = true) {
      const d = hub.device(p.deviceId); if (d.access !== 'ready' || d.status !== 'online') throw new Error('设备尚未连接');
      const options: CreateOptions = p.model ? { model: required(p.model, 'model', 200) } : {};
      const dispatchScope = p.dispatch ? 'pending:' + base.uuid() : '';
      if (p.dispatch) {
        const supported = deviceOptionCache.get(d.id) || await deviceOptions(d.id);
        if (d.remoteId !== 'localhost' || !supported.dispatch) throw new Error('当前仅支持声明了 MCP 能力的本机主 Agent');
        options.mcpServers = await dispatchServers(dispatchScope);
      }
      const s = await clients[d.provider].createSession(d.remoteId, p.cwd, options), item = hub.upsert(d, s);
      if (p.dispatch) { await native('dispatchBind', { source: dispatchScope, conversation: item.id }); preferences.dispatchSessions = { ...preferences.dispatchSessions, [item.id]: { provider: d.provider, session: s.id } }; await native('preferencesSave', preferences); }
      if (focus) await select(item.id); return item;
}
async function command(method: string, p: any) {
  switch (method) {
    case 'mcpStatus': {
      const row = hub.session(p.key), d = hub.device(row.deviceId), client = clients[d.provider];
      return { supported: !!client.mcpStatus, servers: await client.mcpStatus?.(d.remoteId, row.remoteId) || [], dispatch: !!preferences.dispatchSessions?.[row.id] };
    }
    case 'deviceOptions': return deviceOptions(required(p.id, 'deviceId', 1000), p.refresh === true);
    case 'readState': {
      const row = hub.session(p.key), d = hub.device(row.deviceId), read = p.read !== false;
      if (p.refresh) await hub.loadDevice(d.id);
      const synced = await clients[d.provider].setRead?.(d.remoteId, row.remoteId, read) || false;
      hub.setRead(row.id, read); return { synced };
    }
    case 'sessionAction': {
      const row = hub.session(p.key), d = hub.device(row.deviceId), client = clients[d.provider], action = p.action as SessionAction;
      if (d.provider === 'codex' && (d.access !== 'ready' || d.status !== 'online')) throw Error('Codex 已离线，恢复连接后才能管理会话');
      const options = deviceOptionCache.get(d.id) || await deviceOptions(d.id);
      if (!options.actions.includes(action) || !client.sessionAction) throw new Error('该 Agent 未提供此操作');
      if (row.isRunning && action !== 'rename') throw new Error('请先停止当前任务，再管理此会话');
      const result = await client.sessionAction(d.remoteId, row.remoteId, action, p.value);
      if (action === 'fork') {
        if (!result?.id || result.id === row.remoteId) throw Error('Agent 没有返回独立的新对话');
        const current = hub.findDevice(row.deviceId);
        if (!current || current.access !== 'ready') throw Error('设备状态已改变，请刷新列表查看分叉结果');
        return hub.upsert(current, { ...result, cwd: result.cwd || row.cwd, title: result.title || row.title,
          updated_at: result.updated_at || new Date().toISOString() });
      }
      if (action === 'archive' || action === 'delete') { pool.close(row.id); hub.remove(row.id); if (selectedCache?.key === row.id) selectedCache = undefined; void native('conversationCacheRemove', { keys: [row.id] }).catch(() => {}); }
      else if (result) return hub.upsert(d, result);
      else if (action === 'rename') hub.upsert(d, { id: row.remoteId, title: required(p.value, 'title', 200), cwd: row.cwd, updated_at: row.updatedAt, unread: row.unread });
      return null;
    }
    case 'createWorkspace': {
      const d = hub.device(p.deviceId), path = required(p.path, 'path', 4096).trim();
      if (d.access !== 'ready' || d.status !== 'online' || !path.startsWith('/') || path.includes('\0')) throw new Error('请选择在线设备及有效的绝对路径');
      if (d.remoteId === 'localhost') await native('createLocalWorkspace', { path });
      else { const client = clients[d.provider]; if (!client.createWorkspace) throw new Error('该 Agent 未提供远程工作区创建接口'); await client.createWorkspace(d.remoteId, path); }
      preferences.workspaces = [...(preferences.workspaces || []).filter((w: any) => w.deviceId !== d.id || w.path !== path), { deviceId: d.id, path }].slice(-200);
      await native('preferencesSave', preferences); await settings(); return { path, deviceId: d.id };
    }
    case 'requestStats': return { perMinute: requestMeter.snapshot() };
    case 'connectionDiagnostics': { const rows = connectionDiagnostics.slice(); if (p.clear) connectionDiagnostics.length = 0; return rows; }
    case 'connectionCheck': {
      const deadline = Date.now() + 25000;
      let snapshot = hub.snapshot(), d = snapshot.devices.find(d => d.provider === 'codex' && d.name === 'm1' && d.access === 'ready');
      let s = d && snapshot.sessions.find(s => s.deviceId === d?.id && s.cwd === p.cwd);
      while (!s && Date.now() < deadline) {
        await new Promise(resolve => setTimeout(resolve, 250)); snapshot = hub.snapshot();
        d = snapshot.devices.find(d => d.provider === 'codex' && d.name === 'm1' && d.access === 'ready');
        s = d && snapshot.sessions.find(s => s.deviceId === d?.id && s.cwd === p.cwd);
      }
      if (!d || !s) throw new Error('目标 Codex 主机或会话尚未返回');
      const entry = await pool.ready(open(s.id), 65000).catch(error => { throw new Error(error.message + '\n' + JSON.stringify(connectionDiagnostics)); });
      await native('conversationCacheWrite', { key: entry.key, value: { conversation: entry.conversation, capabilities: entry.capabilities } });
      return { device: d.name, connected: entry.status === '已连接', turns: entry.conversation.turns.length, running: entry.conversation.turns.some(t => t.status === 'running'), background: background.snapshot(), diagnostics: connectionDiagnostics };
    }
    case 'qoderHistoryParent': {
      const session = hub.session(p.key);
      if (session.provider === 'qoder') return session.remoteId;
      return session.provider === 'qoder-web' ? (clients['qoder-web'] as QoderClient).localHistoryParent(session.remoteId) : null;
    }
    case 'qoderRemoteProbe': {
      const client = clients['qoder-web'] as QoderClient;
      if (!await client.restore()) return { signedIn: false };
      const { devices } = await client.devices();
      const pages = await Promise.all(devices.filter(d => d.status === 'online').map(async device => ({
        device, page: await client.sessions(device.device_id),
      })));
      const sample = pages.find(p => p.page.items.length);
      const probe = new ConversationPool(() => {});
      try {
        const entry = sample && await probe.ready(probe.open('qoder-probe', client, sample.device.device_id, sample.page.items[0].id, ''));
        const turns = entry?.conversation.turns ?? [];
        return { signedIn: true, environments: devices.length, firstPageSessions: pages.reduce((n, p) => n + p.page.items.length, 0),
          historyRead: entry?.loaded === true, historyTurns: turns.length,
          textMessages: turns.flatMap(t => t.items).filter(i => ['user_message', 'assistant_message'].includes(i.type) && i.text?.trim()).length,
          creditBalances: (await client.quota()).balances.length };
      } finally { probe.closeAll(); }
    }
    case 'managementProbe': {
      const device = hub.snapshot().devices.find(d => d.provider === 'kimi' && d.access === 'ready' && d.status === 'online');
      return device ? remote.kimi.protocolInfo(device.remoteId) : { error: 'No Kimi device' };
    }
    case 'managementLifecycleCheck': {
      const d = hub.snapshot().devices.find(d => d.provider === 'kimi' && d.access === 'ready' && d.status === 'online');
      if (!d) throw new Error('No online remote Kimi device');
      const cwd = hub.snapshot().sessions.find(s => s.deviceId === d.id && s.cwd.startsWith('/'))?.cwd;
      if (!cwd) throw new Error('No existing Kimi workspace available');
      const client = remote.kimi, created: string[] = [], checks: Record<string, any> = {};
      try {
        checks.actions = (await client.deviceOptions(d.remoteId, true)).actions;
        checks.apiInfo = (await client.protocolInfo(d.remoteId)).info;
        const source = await client.createSession(d.remoteId, cwd); created.push(source.id);
        await client.sessionAction(d.remoteId, source.id, 'rename', 'Agent Connect · 会话操作验收'); checks.rename = true;
        const fork = await client.sessionAction(d.remoteId, source.id, 'fork');
        if (!fork?.id || fork.id === source.id) throw new Error('Fork did not create a separate session');
        created.push(fork.id); checks.fork = true;
        await client.sessionAction(d.remoteId, source.id, 'archive'); checks.archive = true;
      } catch (error) { checks.error = error instanceof Error ? error.message : String(error); }
      finally {
        checks.cleanup = [];
        for (const id of created) {
          try { await client.sessionAction(d.remoteId, id, 'delete'); checks.cleanup.push({ id, deleted: true }); }
          catch (error) { checks.cleanup.push({ id, error: error instanceof Error ? error.message : String(error) }); }
        }
      }
      return checks;
    }
    case 'managementCheck': {
      return Promise.all(hub.snapshot().devices.filter(d => d.access === 'ready' && d.status === 'online').map(async d => {
        try { const options = await deviceOptions(d.id), row = hub.snapshot().sessions.find(s => s.deviceId === d.id && !s.isRunning);
          const caps = !options.models.length && row ? await clients[d.provider].capabilities?.(d.remoteId, row.remoteId, row.cwd) : undefined;
          return { provider: d.provider, actions: options.actions, models: caps?.models.length || options.models.length, workspace: options.workspace, dispatch: options.dispatch, readReceipts: hub.snapshot().sessions.filter(s => s.deviceId === d.id && s.unread != null).length }; }
        catch (e) { return { provider: d.provider, error: e instanceof Error ? e.message : 'failed' }; }
      }));
    }
    case 'managementActionsSmoke': {
      const result: Record<string, boolean | string> = {};
      const kimi = hub.snapshot().devices.find(d => d.provider === 'kimi' && d.access === 'ready' && d.status === 'online');
      if (kimi) {
        const workspace = required(p.cwd, 'smoke workspace', 4096) + '-remote';
        await command('createWorkspace', { deviceId: kimi.id, path: workspace }); result.remoteWorkspace = true;
        const row = await command('create', { deviceId: kimi.id, cwd: workspace }) as any;
        await command('sessionAction', { key: row.id, action: 'rename', value: 'Agent Connect 会话管理验收' });
        const actual = await remote.kimi.request(`/devices/${encodeURIComponent(kimi.remoteId)}/api/v1/sessions/${encodeURIComponent(row.remoteId)}`);
        result.rename = actual.title === 'Agent Connect 会话管理验收';
        await command('sessionAction', { key: row.id, action: 'archive' }); result.archive = true;
      }
      const codex = hub.snapshot().sessions.find(s => s.provider === 'codex' && s.unread != null && /Agent Connect Mac UI protocol acceptance test/.test(s.title));
      if (codex) {
        const d = hub.device(codex.deviceId), original = !codex.unread;
        try { await clients.codex.setRead!(d.remoteId, codex.remoteId, false); result.unread = true; await clients.codex.setRead!(d.remoteId, codex.remoteId, true); result.read = true; }
        finally { await clients.codex.setRead!(d.remoteId, codex.remoteId, original); }
      }
      return result;
    }
    case 'boot':
      summariesReady = false;
      hostedByDSH = p.dshPlugin === true;
      if (hostedByDSH && !(activeCodex instanceof CodexAccounts)) {
        activeCodex = new CodexAccounts(codexIO, base);
        activeCodex.onUsage = remote.codex.onUsage;
        clients.codex = shareConversations(activeCodex);
        (clients['codex-local'] as CodexClient).useOnDemandThreads();
      }
      preferences = await native('preferencesLoad');
      if (hostedByDSH && preferences.localAgents?.claude?.enabled == null) {
        preferences.localAgents = { ...preferences.localAgents, claude:{ ...preferences.localAgents?.claude, enabled:false } };
      }
      dispatchJournal.restore(preferences.dispatchTasks || []); textDispatch.restore(preferences.textDispatchHandled || []); await settings();
      if (!p.localOnly) hub.seed(await native<Partial<HubSnapshot>>('cacheLoad'));
      await hub.restore(p.localOnly ? ['codex-local'] : undefined);
      summariesReady = true;
      await settings();
      if (!p.localOnly) {
        void restoreDispatch().catch(e => emit('fatal', { message: e.message }));
        if (!p.dshPlugin || preferences.relayEnabled) void relay.restore().catch(e => emit('relay', { status: e.message, enabled: false, connected: false, server: 'https://agent-connect-api.lixapi.cn', qr: '', expiresAt: 0, devices: [] }));
      }
      warmingEnabled = !p.localOnly;
      void native('conversationCacheTouch', { keys: [] }).catch(() => {});
      void hub.refresh().then(() => { if (hostedByDSH) emit('dshReady',{}); });
      clearInterval(refreshTimer);
      refreshTimer = setInterval(() => { void hub.refresh(); void native('conversationCacheTouch', { keys: pool.connectedKeys() }).catch(() => {}); }, 60000);
      return { providers };
    case 'resumeConnections':
      if (warmingEnabled) { activeCodex.nudgeConnections(); remote.kimi.nudgeConnections(); activeCodex.wake(); background.reconcile(hub.snapshot().devices); void hub.refresh(); void warmRecent(); }
      return null;
    case 'relayAutoConnect': await relay.autoConnect(); return null;
    case 'relayConfigure': await relay.configure(typeof p.registrationKey === 'string' ? p.registrationKey : ''); return null;
    case 'relayPair': relay.pair(); return null;
    case 'relayRevoke': relay.revoke(p.deviceId); return null;
    case 'relayDisable': await relay.disable(); return null;
    case 'dshRemoteSave':
      await dsh.configure(p.url ? { url: p.url, name: p.name || 'DSH' } : null); hub.forget('deepseek');
      await hub.restore(['deepseek']); void hub.refresh(true); await settings(); return dsh.publicConfig;
    case 'settings': await settings(); return null;
    case 'usageSummary': void usageSummaries(Array.isArray(p.kimiSessions) ? p.kimiSessions : [], Array.isArray(p.localCodexRows) ? p.localCodexRows : []); return null;
    case 'usageSummaryProbe': return usageSummaries(Array.isArray(p.kimiSessions) ? p.kimiSessions : [], Array.isArray(p.localCodexRows) ? p.localCodexRows : []);
    case 'codexUsageProtocolProbe': {
      const devices = (await activeCodex.devices()).devices.filter(d => d.status === 'online' && d.pairing === 'paired');
      return Promise.all(devices.map(async d => ({ name: d.alias, ...await activeCodex.usageProtocolProbe(d.device_id).catch(error => ({ error: error.message })) })));
    }
    case 'usageSync': throw new Error('统计仅允许读取用量摘要，已停用历史遍历');
    case 'usageSyncCancel': return null;
    case 'quotas':
      if (p.refresh || p.ifStale) await Promise.all(hub.snapshot().devices.map(d => quotaStore.refresh(d, !!p.refresh)));
      return { rows: quotaStore.snapshot() };
    case 'artifact': {
      const s = hub.session(p.key), d = hub.device(s.deviceId);
      if (d.access !== 'ready' || d.status !== 'online') throw new Error('设备离线或尚未配对，暂时无法读取工件');
      if (!['codex', 'kimi', 'codex-local', 'claude', 'qoder'].includes(s.provider)) throw new Error('该远程服务未提供项目文件预览');
      const path = artifactPath(s.cwd, p.path);
      const value = s.provider === 'codex' || s.provider === 'kimi'
        ? await clients[s.provider].readFile!(d.remoteId, s.remoteId, path, s.cwd)
        : await native('localArtifact', { path, cwd: s.cwd });
      return { ...checkedArtifact(value), path };
    }
    case 'saveSettings': await saveSettings(p); return null;
    case 'copyAIConfig': return native('aiCopyConfig');
    case 'aiTools': return { tools: agentTools };
    case 'aiTool': return aiTool(p.name, p.arguments || {}, false, '');
    // In-process model orchestration does not enable or expand external MCP access.
    case 'dispatchTool': return aiTool(p.name, p.arguments || {}, true, typeof p.source === 'string' ? p.source : '');
    case 'qoderLoginComplete': {
      hub.unblock('qoder-web');
      completingQoderLogin = true;
      try { await hub.restore(['qoder-web']); } finally { completingQoderLogin = false; }
      const account = hub.snapshot().accounts.find(a => a.id === 'qoder-web');
      if (!account?.connected) throw new Error(account?.error || 'Qoder 登录后未能恢复账号');
      emit('login', { provider: 'qoder-web', complete: true });
      await hub.refresh(true);
      return null;
    }
    case 'refresh': rearm(); void hub.refresh(true); return null;
    case 'more': await hub.loadMore(p.devices); return null;
    case 'retryDevice': { const d = hub.snapshot().devices.find(x => x.id === p.id); if (d) rearm(d.provider, d.remoteId); await hub.loadDevice(p.id); return null; }
    case 'select': if (p.force && p.key) { const row = hub.snapshot().sessions.find(x => x.id === p.key), d = row && hub.snapshot().devices.find(x => x.id === row.deviceId); if (d) rearm(d.provider, d.remoteId); } await select(p.key, !!p.force); return null;
    case 'watchSide': {
      sideKey = ''; pool.protectSide('');
      if (!p.key) return null;
      const entry = open(p.key);
      sideKey = entry.key; pool.protectSide(sideKey); pushSide(); return null;
    }
    case 'createSide': {
      const parent = hub.session(p.parent), deviceId = typeof p.deviceId === 'string' && p.deviceId ? p.deviceId : parent.deviceId;
      const item = await createConversation({ deviceId, cwd: parent.cwd, model: deviceId === parent.deviceId ? p.model : undefined }, false);
      if (deviceId !== parent.deviceId) handoffContext.set(item.id, { from: parent.id, mode: p.mode === 'full' ? 'full' : 'summary' });
      return item;
    }
    case 'handoffPreview': {
      const from = hub.session(required(p.key, 'key', 1000)), c = await handoffSource(from.id);
      const source = { title: from.title, agent: hub.device(from.deviceId).name, device: hub.device(from.deviceId).name, cwd: from.cwd, conversationId: from.id };
      return { turns: c.turns.filter(t => t.items.some(i => i.type === 'user_message')).length, summary: handoffPrompt('summary', source, c).length, full: handoffPrompt('full', source, c).length };
    }
    case 'handoff': {
      // Continue a conversation with another Agent: a new session in the same project, briefed with the old one.
      const from = hub.session(required(p.key, 'key', 1000)), target = hub.device(required(p.deviceId, 'deviceId', 1000));
      if (target.id === from.deviceId) throw new Error('已经是这个 Agent');
      const sourceConversation = await handoffSource(from.id);
      if (sourceConversation.turns.some(t => t.status === 'running') || sourceConversation.interactions.length) throw new Error('请等当前回复结束、处理完待确认事项后再切换');
      const mode: HandoffMode = p.mode === 'full' ? 'full' : 'summary';
      const item = await createConversation({ deviceId: target.id, cwd: from.cwd, model: p.model }, false);
      const brief = handoffPrompt(mode, { title: from.title, agent: hub.device(from.deviceId).name, device: hub.device(from.deviceId).name, cwd: from.cwd, conversationId: from.id }, sourceConversation, typeof p.text === 'string' ? p.text : '');
      preferences.handoffs = { ...preferences.handoffs, [item.id]: { from: from.id, mode, at: Date.now() } }; await native('preferencesSave', preferences);
      const entry = await pool.ready(open(item.id));
      const sent = await entry.client.send(entry.device, entry.session, textDispatch.prompt(item.id, brief, true), base.uuid()) as any;
      let key = item.id;
      if (sent?.session?.id && sent.session.id !== entry.session) { pool.close(item.id); hub.remove(item.id); key = hub.upsert(target, sent.session).id; textDispatch.moved(item.id, key); preferences.handoffs = { ...preferences.handoffs, [key]: preferences.handoffs[item.id] }; delete preferences.handoffs[item.id]; await native('preferencesSave', preferences); }
      { const row = hub.snapshot().sessions.find(r => r.id === key); if (row && /^新对话$|^Qoder 对话$/.test(row.title)) hub.upsert(target, { id: row.remoteId, title: '接手：' + from.title, cwd: row.cwd, updated_at: new Date().toISOString(), last_prompt: typeof p.text === 'string' ? p.text : '' } as any); }
      return { key };
    }
    case 'create': return createConversation(p);
    case 'send': {
      const entry = await pool.ready(open(p.key)), options: SendOptions = p.options || {};
      if (options.goal && !entry.capabilities.goal || options.plan && !entry.capabilities.plan || options.skill && !entry.capabilities.skills.some(s => s.name === options.skill!.name)) throw new Error('当前 Agent 不支持所选能力，请刷新会话');
      if (options.permission && !entry.capabilities.permissions?.some(v => v.id === options.permission)) throw new Error('当前 Agent 不支持所选权限');
      for (const a of options.attachments || []) if (a.mime.startsWith('image/') ? !entry.capabilities.images : !entry.capabilities.files || (a.text == null && !(a.data != null && ['codex', 'codex-local', 'kimi'].includes(hub.session(p.key).provider)))) throw new Error('当前 Agent 不支持这个附件类型');
      const side = handoffContext.get(p.key); let text = typeof p.text === 'string' ? p.text : p.text;
      if (side && typeof text === 'string') { const parent = hub.snapshot().sessions.find(x => x.id === side.from), source = parent && pool.get(parent.id); text = handoffPrompt(side.mode, { title: parent?.title || '主对话', agent: parent ? hub.device(parent.deviceId).name : '', device: parent ? hub.device(parent.deviceId).name : '', cwd: parent?.cwd || '', conversationId: side.from }, source?.conversation || emptyConversation(), text); handoffContext.delete(p.key); }
      if (typeof text === 'string') text = textDispatch.prompt(p.key, text, !entry.conversation.turns.length); textDispatch.userSent(p.key);
      const submittedAt = p.submittedAt ?? Date.now();
      const result = await entry.client.send(entry.device, entry.session, text, p.messageId, options) as any;
      hub.userSent(p.key, submittedAt);
      if (result?.session?.id && result.session.id !== entry.session) {
        const row = hub.session(p.key), device = hub.device(row.deviceId);
        const wasMain = chatKey === p.key, wasSide = sideKey === p.key;
        if (wasSide) { sideKey = ''; pool.protectSide(''); }
        pool.close(p.key); hub.remove(p.key);
        const created = hub.upsert(device, result.session); textDispatch.moved(p.key, created.id); if (wasMain) await select(created.id);
        if (wasSide) { sideKey = created.id; pool.protectSide(sideKey); open(sideKey); pushSide(); }
        return { key: created.id };
      }
      return null;
    }
    case 'stop': { const e = open(p.key); await e.client.abort(e.device, e.session); return null; }
    case 'steer': {
      const e = await pool.ready(open(p.key)); if (!e.client.steer) throw new Error('该 Agent 不支持运行中追加指令');
      if (p.options?.attachments?.length && !['codex', 'codex-local', 'kimi'].includes(hub.session(p.key).provider)) throw Error('该 Agent 追加指令仅支持文本');
      const submittedAt = p.submittedAt ?? Date.now();
      await e.client.steer(e.device, e.session, p.options?.attachments?.length && !p.text ? '' : required(p.text, 'text'), required(p.messageId, 'messageId', 200), p.options);
      hub.userSent(p.key, submittedAt); return null;
    }
    case 'review': {
      const e = await pool.ready(open(p.key)); if (!e.client.review) throw new Error('该 Agent 不支持代码审查');
      const t = p.target || {}, target: ReviewTarget = t.type === 'baseBranch' ? { type: 'baseBranch', branch: required(t.branch, 'branch', 300) } : t.type === 'commit' ? { type: 'commit', sha: required(t.sha, 'sha', 80), ...(t.title ? { title: String(t.title).slice(0, 200) } : {}) } : t.type === 'custom' ? { type: 'custom', instructions: required(t.instructions, 'instructions', 20000) } : { type: 'uncommittedChanges' };
      return e.client.review(e.device, e.session, target, !!p.detached);
    }
    case 'rollback': {
      const e = await pool.ready(open(p.key)); if (!e.client.rollback) throw new Error('该 Agent 不支持回退对话');
      await e.client.rollback(e.device, e.session, Number(p.turns) || 1);
      // History changed server-side: reload the authoritative turns once.
      if (!hostedByDSH) await select(p.key, true);
      else { const row = hub.session(p.key), device = hub.device(row.deviceId); pool.open(row.id, clients[row.provider], device.remoteId, row.remoteId, row.cwd, true); }
      return null;
    }
    case 'compact': {
      const e = await pool.ready(open(p.key)); if (!e.client.compact || !e.capabilities.compact) throw new Error('该 Agent 不支持压缩上下文');
      await e.client.compact(e.device, e.session, typeof p.instruction === 'string' ? p.instruction.slice(0, 4000) : undefined); return null;
    }
    case 'workspaceDiff': {
      const s = hub.session(p.key), d = hub.device(s.deviceId), client = clients[s.provider];
      if (d.access !== 'ready' || d.status !== 'online') throw new Error('设备离线或尚未配对');
      if (!s.cwd.startsWith('/')) throw new Error('该对话没有项目目录');
      const cached = workspaceDiffs.get(s.id); if (!p.forge && cached && !p.refresh && cached.until > Date.now()) return cached.value;
      if (!client.workspaceDiff) throw new Error('该 Agent 不提供工作区改动');
      const value = await client.workspaceDiff(d.remoteId, s.cwd, s.remoteId, p.forge === true);
      workspaceDiffs.set(s.id, { value, until: Date.now() + 120000 }); return value;
    }
    case 'answer': { if (textDispatch.owns(p.key, p.interaction)) { await textDispatch.answer(p.key, p.interaction, p.body || {}); publishChat(); return null; } const e = open(p.key); await e.client.answer(e.device, e.session, p.interaction, p.body); e.conversation.interactions = e.conversation.interactions.filter(i => i.interaction_id !== p.interaction); publishChat(); return null; }
    case 'older': {
      const e = open(p.key), c = e.conversation; if (!c.turns.length || !c.agentId) return null;
      const page = await e.client.older(e.device, e.session, c.agentId, c.turns[0].ordinal);
      e.conversation = { ...e.conversation, hasMore: page.has_more, turns: [...new Map([...page.turns, ...e.conversation.turns].map(t => [t.turn_id, t])).values()].sort((a, b) => a.ordinal - b.ordinal) }; cacheConversation(e); publishChat(); return null;
    }
    case 'codexAccounts': {
      if (!(activeCodex instanceof CodexAccounts)) throw Error('当前未启用多账号');
      await activeCodex.restore();
      return activeCodex.list();
    }
    case 'login': return login(p.provider === 'kimi' ? 'kimi' : p.provider === 'qoder' ? 'qoder' : p.provider === 'qoder-web' ? 'qoder-web' : 'codex', p.accountId);
    case 'cancelLogin': loginGeneration++; loginFlows.clear(); qoderLoginProcess?.close(); qoderLoginProcess = undefined; await native('cancelAuthorization'); void native('qoderLoginClose').catch(() => {}); return null;
    case 'desktopLogin': await activeCodex.useDesktopLogin(); rearm('codex'); await hub.restore(['codex']); void hub.refresh(true); return null;
    case 'verify': await activeCodex.authorizeDevice(p.accountId); rearm('codex'); await hub.restore(['codex']); void hub.refresh(true); return null;
    case 'pair': try { return await activeCodex.pair(p.code, p.environmentId || undefined, p.accountId); } finally { rearm('codex'); await hub.refresh(true); }
    case 'logout': {
      const provider = p.provider === 'kimi' ? 'kimi' : p.provider === 'qoder-web' ? 'qoder-web' : 'codex';
      loginGeneration++; const keys = hub.snapshot().sessions.filter(s => s.provider === provider).map(s => s.id);
      if (provider === 'qoder-web') await (clients[provider] as QoderClient).logout(); else await remote[provider].logout();
      hub.forget(provider); selectedCache = undefined;
      await native('conversationCacheRemove', { keys }).catch(() => {});
      emit('usageSources', { provider, replace: true, sources: [] }); return null;
    }
    case 'shutdown': if (pendingSummary) { clearTimeout(cacheTimer); cacheTimer = undefined; await native('cacheSave', { devices: pendingSummary.devices, sessions: pendingSummary.sessions.slice(0, 3000) }).catch(() => {}); pendingSummary = undefined; }
      for (const key of [...cacheWrites.keys()]) { const e = pool.get(key); if (e?.loaded) await native('conversationCacheWrite', { key, value: { conversation: e.conversation, capabilities: e.capabilities } }).catch(() => {}); }
      await persistDispatch(); warmingEnabled = false; background.closeAll(); relay.shutdown(); clearInterval(refreshTimer); clearTimeout(recentTimer); for (const timer of cacheWrites.values()) clearTimeout(timer); cacheWrites.clear(); pool.closeAll();
      if (hostedByDSH) {
        // The worker has a four-second grace period. Leave time for the sockets
        // to shut down even when a remote host is no longer reachable.
        let timer: ReturnType<typeof setTimeout> | undefined;
        await Promise.race([
          Promise.all([activeCodex.releaseIdleThreads(), (clients['codex-local'] as CodexClient).releaseIdleThreads()]),
          new Promise<void>(resolve => { timer = setTimeout(resolve, 1500); }),
        ]);
        clearTimeout(timer);
      }
      for (const client of Object.values(clients)) client.suspend?.();
      return null;
    default: throw new Error('不支持的操作');
  }
}
/** Host errors that only make sense to protocol authors, phrased for the person using the app. */
function readableError(error: unknown) {
  const message = error instanceof Error ? error.message : '操作失败';
  if (/thread \S+ already has an active writer/i.test(message)) return '这个 Codex 对话正在另一个 Codex 窗口中打开，这里只能查看。请先在那边关闭它。';
  if (/session \S+ is archived/i.test(message)) return '这个 Codex 对话已归档，取消归档后才能继续';
  return message;
}
Object.assign(globalThis, { agentDispatch: (id: string, method: string, raw: string) => {
  void command(method, JSON.parse(raw)).then(result => emit('response', { id, result: result ?? null }), error => emit('response', { id, error: readableError(error) }));
} });

// Host adapters share these protocol entry points with the native client.
// Read only the desktop fields used by owner-only DSH routes. In particular
// never include saved environment values, API keys or the dispatch journal in settings.
export function dshSettings(key?: string) {
  return { ...(key && { bound: !!preferences.dispatchSessions?.[key] }), textDispatch: preferences.textDispatch !== false, tasksAllowed: !!preferences.aiAccess?.allowTasks };
}
export function dshTasks() { return dispatchJournal.rows; }
export function dshPending(key: string) { return textDispatch.pending(key); }
export { hub, clients, pool, open, command, aiTool };
