import type { AgentCapabilities } from '../core/agent';
import type { DispatchRecord } from '../core/dispatch-journal';
import type { Conversation } from '../core/kimi';
import type { HubSnapshot } from '../core/hub';
import { RelayTransport, type MobileCredentials, type RelaySocket } from './protocol';

const emptyConversation = (): Conversation => ({ turns: [], interactions: [], hasMore: false });
const emptySnapshot = (): HubSnapshot => ({ accounts: [], devices: [], sessions: [], hasMore: false, refreshing: false });
export type MobileWorkspace = { descriptions: Record<string, string>; workspaces: { deviceId: string; path: string }[]; dispatchTasks: DispatchRecord[]; features: string[] };
const emptyWorkspace = (): MobileWorkspace => ({ descriptions: {}, workspaces: [], dispatchTasks: [], features: [] });
export type MobileState = { workspace: MobileWorkspace; capabilities: AgentCapabilities | null; status: string; connected: boolean; online: boolean; snapshot: HubSnapshot; key: string; chatStatus: string; conversation: Conversation; error: string };
export const initialMobileState = (): MobileState => ({ workspace: emptyWorkspace(), capabilities: null, status: '正在连接', connected: false, online: false, snapshot: emptySnapshot(), key: '', chatStatus: '', conversation: emptyConversation(), error: '' });

// A presentation endpoint for the Mac's relay. No provider clients, reducers,
// transcript cache, inferred metadata, offline execution or write replay here.
export class RelayMobile {
  private transport: RelayTransport;
  private state = initialMobileState();
  private snapshotRevision = 0;
  private connectionRevision = 0;
  private selection = 0;
  constructor(credentials: MobileCredentials, socket: (url: string) => RelaySocket, private changed: (state: MobileState) => void, unauthorized: () => void) {
    const sync = () => {
      const revision = this.snapshotRevision, connection = ++this.connectionRevision;
      void this.transport.request('snapshot').then(snapshot => {
        if (connection === this.connectionRevision && revision === this.snapshotRevision && this.state.online) this.snapshot(snapshot);
      }, error => { if (connection === this.connectionRevision && this.state.online) this.publish({ error: error.message }); });
      void this.transport.request('workspace').then(workspace => { if (connection === this.connectionRevision && this.state.online) this.publish({ workspace }); }, () => {});
      if (this.state.key) void this.select(this.state.key, true).catch(() => {});
    };
    this.transport = new RelayTransport({ server: credentials.server, auth: { role: 'mobile', hostId: credentials.hostId, deviceId: credentials.deviceId, token: credentials.token }, socket,
      status: (status, connected) => {
        if (!connected) this.clearRemote(status);
        this.publish({ status, connected });
      },
      unauthorized: () => { this.state = initialMobileState(); changed(this.state); unauthorized(); },
      message: message => {
        if (message.type === 'ready' || message.type === 'host') {
          if (!message.online) this.clearRemote('Mac 已离线');
          else { this.publish({ online: true, status: '已连接' }); sync(); }
        }
        // A late event cannot resurrect the last host's state after disconnect.
        if (!this.state.connected || !this.state.online) return;
        if (message.type === 'event' && message.event === 'workspace') this.publish({ workspace: message.data });
        if (message.type === 'event' && message.event === 'dispatchTasks') this.publish({ workspace: { ...this.state.workspace, dispatchTasks: message.data.rows } });
        if (message.type === 'event' && message.event === 'snapshot') this.snapshot(message.data);
        if (message.type === 'event' && message.event === 'chat' && message.data.key === this.state.key) {
          this.publish({ conversation: message.data.conversation, capabilities: message.data.capabilities || null, chatStatus: message.data.status, error: '' });
        }
      },
    });
  }
  private publish(values: Partial<MobileState>) { this.state = { ...this.state, ...values }; this.changed(this.state); }
  private clearRemote(status: string) {
    this.connectionRevision++; this.selection++;
    this.publish({ online: false, workspace: emptyWorkspace(), capabilities: null, snapshot: emptySnapshot(), conversation: emptyConversation(), chatStatus: status, status, error: '' });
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
    const selection = ++this.selection;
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
