import type { AgentCapabilities } from '../core/agent';
import type { DispatchRecord } from '../core/dispatch-journal';
import type { Conversation } from '../core/kimi';
import type { HubSnapshot } from '../core/hub';
import type { DeviceQuota } from '../core/quota';
import { RelayTransport, relayServer, type MobileCredentials, type RelaySocket } from './protocol';
import { applyChatPatch, applySnapshotPatch, type ChatPatch, type SnapshotPatch } from './sync';

const emptyConversation = (): Conversation => ({ turns: [], interactions: [], hasMore: false });
const emptySnapshot = (): HubSnapshot => ({ accounts: [], devices: [], sessions: [], hasMore: false, refreshing: false });
export type MobileWorkspace = { descriptions: Record<string, string>; workspaces: { deviceId: string; path: string }[]; dispatchTasks: DispatchRecord[]; features: string[] };
const emptyWorkspace = (): MobileWorkspace => ({ descriptions: {}, workspaces: [], dispatchTasks: [], features: [] });
export type MobileState = { workspace: MobileWorkspace; capabilities: AgentCapabilities | null; status: string; connected: boolean; online: boolean; snapshot: HubSnapshot; key: string; chatStatus: string; conversation: Conversation; error: string; quotas: DeviceQuota[] };
export const initialMobileState = (): MobileState => ({ workspace: emptyWorkspace(), capabilities: null, status: '正在连接', connected: false, online: false, snapshot: emptySnapshot(), key: '', chatStatus: '', conversation: emptyConversation(), error: '', quotas: [] });
type Listener = () => void;

// A presentation endpoint for the Mac's relay. No provider clients, reducers,
// transcript cache, inferred metadata, offline execution or write replay here.
// The Mac sends patches; unchanged turns, items and rows keep their identity so
// React skips them. A patch that does not fit the local base triggers a resync.
export class RelayMobile {
  private transport: RelayTransport;
  private state = initialMobileState();
  private snapshotRevision = 0;
  private connectionRevision = 0;
  private selection = 0;
  private chatGeneration = -1;
  private resyncing = false;
  private listeners = new Set<Listener>();
  constructor(credentials: MobileCredentials, socket: (url: string) => RelaySocket, private changed: (state: MobileState) => void, unauthorized: () => void) {
    const sync = () => {
      const revision = this.snapshotRevision, connection = ++this.connectionRevision;
      // Older Mac builds do not know `sync`; they answer with an error and keep pushing full snapshots.
      void this.transport.request('sync').then((patch: SnapshotPatch | null) => {
        if (connection === this.connectionRevision && this.state.online && patch) this.snapshot(applySnapshotPatch(this.state.snapshot, patch));
      }, () => this.transport.request('snapshot').then(snapshot => {
        if (connection === this.connectionRevision && revision === this.snapshotRevision && this.state.online) this.snapshot(snapshot);
      })).catch(error => { if (connection === this.connectionRevision && this.state.online) this.publish({ error: error.message }); });
      void this.transport.request('workspace').then(workspace => { if (connection === this.connectionRevision && this.state.online) this.publish({ workspace }); }, () => {});
      if (this.state.key) void this.select(this.state.key, true).catch(() => {});
    };
    this.transport = new RelayTransport({ server: relayServer(), auth: { role: 'mobile', hostId: credentials.hostId, deviceId: credentials.deviceId, token: credentials.token }, socket,
      status: (status, connected) => {
        if (!connected) this.clearRemote(status);
        this.publish({ status, connected });
      },
      unauthorized: () => { this.state = initialMobileState(); this.emit(); unauthorized(); },
      message: message => {
        if (message.type === 'ready' || message.type === 'host') {
          if (!message.online) this.clearRemote('Mac 已离线');
          else { this.publish({ online: true, status: '已连接' }); sync(); }
        }
        // A late event cannot resurrect the last host's state after disconnect.
        if (!this.state.connected || !this.state.online || message.type !== 'event') return;
        const data = message.data;
        if (message.event === 'workspace') this.publish({ workspace: data });
        if (message.event === 'dispatchTasks') this.publish({ workspace: { ...this.state.workspace, dispatchTasks: data.rows } });
        if (message.event === 'quotas') this.publish({ quotas: data.rows || [] });
        if (message.event === 'snapshot') this.snapshot(data);
        if (message.event === 'sessions') this.patchList(data);
        if (message.event === 'chat' && data.key === this.state.key) {
          this.publish({ conversation: data.conversation, capabilities: data.capabilities || null, chatStatus: data.status, error: '' });
        }
        if (message.event === 'chat.patch' && data.key === this.state.key) this.patchChat(data);
      },
    });
  }
  get current() { return this.state; }
  subscribe(listener: Listener) { this.listeners.add(listener); return () => { this.listeners.delete(listener); }; }
  private emit() { this.changed(this.state); for (const l of this.listeners) l(); }
  private publish(values: Partial<MobileState>) { this.state = { ...this.state, ...values }; this.emit(); }
  private resync() {
    if (this.resyncing) return; this.resyncing = true;
    void this.transport.request('sync').then((patch: SnapshotPatch | null) => { if (patch && this.state.online) this.snapshot(applySnapshotPatch(this.state.snapshot, patch)); }, () => {}).finally(() => { this.resyncing = false; });
  }
  private patchList(patch: SnapshotPatch) {
    try { this.snapshot(applySnapshotPatch(this.state.snapshot, patch)); } catch { this.resync(); }
  }
  private patchChat(data: { generation: number; status: string; capabilities?: AgentCapabilities; patch: ChatPatch | null }) {
    const values: Partial<MobileState> = { chatStatus: data.status, capabilities: data.capabilities || null };
    // Each selection on the Mac starts a new generation with a full base.
    if (data.patch && 'reset' in data.patch) this.chatGeneration = data.generation;
    if (data.patch && data.generation === this.chatGeneration) {
      try { values.conversation = applyChatPatch(this.state.conversation, data.patch); values.error = ''; }
      catch { this.chatGeneration = -1; this.resync(); return; }
    }
    this.publish(values);
  }
  private clearRemote(status: string) {
    this.connectionRevision++; this.selection++; this.chatGeneration = -1;
    this.publish({ online: false, workspace: emptyWorkspace(), capabilities: null, snapshot: emptySnapshot(), conversation: emptyConversation(), chatStatus: status, status, error: '', quotas: [] });
  }
  private snapshot(snapshot: HubSnapshot) {
    this.snapshotRevision++;
    if (this.state.key && !snapshot.sessions.some(s => s.id === this.state.key)) this.publish({ key: '', capabilities: null, conversation: emptyConversation(), chatStatus: '' });
    this.publish({ snapshot });
  }
  start() { this.transport.start(); }
  stop() { this.transport.stop(); this.clearRemote('连接已断开'); this.publish({ connected: false }); }
  async select(key: string, force = false) {
    if (!force && this.state.key === key && this.state.chatStatus === '已连接' && this.state.online) return;
    const selection = ++this.selection; this.chatGeneration = -1;
    this.publish({ key, capabilities: null, conversation: emptyConversation(), error: '', chatStatus: key ? '正在连接' : '' });
    if (!this.state.online || !this.state.connected) return;
    try { await this.request('select', { key }); }
    catch (error) { if (selection === this.selection) this.publish({ error: error instanceof Error ? error.message : '无法打开对话', chatStatus: '暂未连接' }); throw error; }
  }
  reconnect() { this.stop(); this.start(); }
  request(method: string, params: any = {}) {
    if (!this.state.connected || !this.state.online) return Promise.reject(new Error('中转已断开，请等待 Mac 恢复连接'));
    return this.transport.request(method, params);
  }
}
