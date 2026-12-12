import { RelayTransport, errorMessage, pairingLink, relayServer, type RelayDevice, type RelayMessage, type RelaySocket } from './protocol';

// `server` is kept in saved credentials so an identity registered elsewhere is not reused.
type HostCredentials = { server: string; hostId: string; token: string; enabled: boolean; allowLocal?: boolean };
export type RelayHostState = { server: string; enabled: boolean; connected: boolean; status: string; qr: string; expiresAt: number; devices: RelayDevice[] };
export class RelayHost {
  private credentials?: HostCredentials;
  private transport?: RelayTransport;
  private peers = new Set<string>();
  private inflight = new Map<string, Set<string>>();
  private generation = 0;
  private state: RelayHostState = { server: relayServer(), enabled: false, connected: false, status: '未启用', qr: '', expiresAt: 0, devices: [] };
  constructor(private io: {
    load(): Promise<HostCredentials | null>; save(value: HostCredentials): Promise<void>;
    request(url: string, options: any): Promise<{ status: number; text: string }>;
    socket(url: string): RelaySocket; changed(state: RelayHostState): void;
    join(peer: string): void; leave(peer: string): void;
    command(peer: string, method: string, params: any): Promise<any>;
  }) {}
  private publish(values: Partial<RelayHostState>) { this.state = { ...this.state, ...values }; this.io.changed(this.state); }
  async restore() {
    const saved = (await this.io.load()) || undefined, server = relayServer();
    // An identity registered on another server cannot authenticate here; registration starts over.
    this.credentials = saved?.server === server ? saved : undefined;
    this.publish({ server, enabled: !!this.credentials?.enabled, status: saved && !this.credentials ? '请填写接入密钥，重新接入中转服务器' : this.state.status });
    if (this.credentials?.enabled) this.connect();
  }
  get registered() { return !!this.credentials; }
  private setup?: Promise<void>;
  private rejected = false;
  autoConnect() {
    if (this.setup) return this.setup;
    if (!this.rejected && this.credentials?.enabled && this.transport) return Promise.resolve();
    this.setup = this.configure('', true).finally(() => { this.setup = undefined; });
    return this.setup;
  }
  async configure(registrationKey: string, automatic = false) {
    const server = relayServer();
    let credentials = this.rejected ? undefined : this.credentials;
    if (automatic && !credentials && !this.rejected) {
      const saved = await this.io.load();
      if (saved?.server === server) credentials = saved;
    }
    if (!credentials || credentials.server !== server || registrationKey.trim()) {
      if (!automatic && registrationKey.trim().length < 32) throw new Error('首次接入需要服务器接入密钥（至少 32 位）');
      const response = await this.io.request(server + (automatic ? '/v1/hosts/auto' : '/v1/hosts'), { method: 'POST', headers: { ...(!automatic && {Authorization:'Bearer ' + registrationKey.trim()}), 'Content-Type': 'application/json' }, body: JSON.stringify({ name: 'Agent Connect Mac' }) });
      if (automatic && [404, 405].includes(response.status)) throw Error('中转服务尚未启用自动配对');
      const result = JSON.parse(response.text);
      if (response.status !== 201) throw new Error(result.error || '服务器接入失败');
      if (typeof result.hostId !== 'string' || typeof result.token !== 'string') throw new Error('服务器返回了无效凭据');
      credentials = { server, hostId: result.hostId, token: result.token, enabled: true };
    }
    credentials = { server, hostId: credentials.hostId, token: credentials.token, enabled: true };
    await this.io.save(credentials); this.credentials = credentials; this.rejected = false; this.connect();
  }
  private disconnect() { this.generation++; this.transport?.stop(); this.transport = undefined; this.clearPeers(); }
  private clearPeers() { for (const peer of this.peers) this.io.leave(peer); this.peers.clear(); this.inflight.clear(); }
  private connect() {
    this.disconnect(); const credentials = this.credentials!;
    this.publish({ server: credentials.server, enabled: true, connected:false, devices:[], qr: '', expiresAt: 0 });
    const transport = this.transport = new RelayTransport({ server: credentials.server, auth: { role: 'host', hostId: credentials.hostId, token: credentials.token }, socket: this.io.socket,
      status: (status, connected) => { if (!connected) this.clearPeers(); this.publish({ status, connected, ...(!connected ? { qr: '', expiresAt: 0 } : {}) }); },
      unauthorized: () => { this.rejected=true; this.publish({ enabled:false, connected: false, status: '中转身份已失效，请重新连接', devices:[], qr: '', expiresAt: 0 }); this.clearPeers(); },
      message: message => this.receive(message),
    }); transport.start();
  }
  private receive(m: RelayMessage) {
    if (m.type === 'ticket') this.publish({ qr: pairingLink(m.ticket), expiresAt: m.expiresAt });
    if (m.type === 'paired') this.publish({ qr: '', expiresAt: 0 });
    if (m.type === 'devices') this.publish({ devices: m.devices });
    if (m.type === 'error') this.publish({ status: m.error || '中转操作失败' });
    if (m.type === 'peer.join' && m.peer) { this.peers.add(m.peer); this.io.join(m.peer); }
    if (m.type === 'peer.leave' && m.peer) { this.peers.delete(m.peer); this.inflight.delete(m.peer); this.io.leave(m.peer); }
    if (m.type === 'request' && m.peer && m.id && this.peers.has(m.peer)) {
      const peer = m.peer, id = m.id, generation = this.generation, transport = this.transport;
      const pending = this.inflight.get(peer) || new Set<string>(); this.inflight.set(peer, pending);
      if (pending.has(id) || pending.size >= 16) return;
      pending.add(id);
      const respond = (result: any, error?: string) => { pending.delete(id); if (generation === this.generation && this.peers.has(peer)) { try { transport?.send({ type: 'response', peer, id, result: result ?? null, error }); } catch { /* Connection closed; writes are never replayed. */ } } };
      void this.io.command(peer, m.method || '', m.params || {}).then(result => respond(result), error => respond(null, errorMessage(error)));
    }
  }
  event(event: string, data: any, peer?: string) { if (!this.state.connected) return; try { this.transport?.send({ type: 'event', event, data, peer }); } catch { /* Reconnect sends fresh state. */ } }
  pair() { if (!this.state.connected) throw new Error('请先连接中转服务器'); this.publish({ qr: '', expiresAt: 0 }); this.transport!.send({ type: 'pair' }); }
  revoke(deviceId: string) { if (!this.state.connected) throw new Error('请先连接中转服务器'); this.transport!.send({ type: 'revoke', deviceId }); }
  async disable() {
    this.shutdown();
    if (this.credentials) {
      const value = { ...this.credentials, enabled: false }; this.credentials = value;
      try { await this.io.save(value); } catch { throw new Error('本次连接已关闭，但设置保存失败；下次启动请检查中转开关。'); }
    }
  }
  shutdown() { this.disconnect(); this.publish({ enabled: false, connected: false, status: '已关闭', qr: '', expiresAt: 0 }); }
}
