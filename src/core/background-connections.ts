import type { ChatAgent } from './agent';
import type { HubDevice, HubSnapshot } from './hub';
import type { Frame } from './kimi';

// Device subscriptions carry lifecycle events and reconnect even when no chat
// is selected. They never resume a thread or fetch conversation history.
export class BackgroundConnections {
  private entries = new Map<string, { stop?: () => void; status: string }>();
  constructor(private client: (device: HubDevice) => ChatAgent,
    private frame: (device: HubDevice, frame: Frame) => void,
    private connected?: (device: HubDevice) => void) {}
  reconcile(devices: HubDevice[]) {
    const ready = devices.filter(d => ['codex', 'kimi'].includes(d.provider) && d.access === 'ready' && d.status === 'online');
    const allowed = new Set(ready.map(d => d.id));
    for (const [id, entry] of this.entries) if (!allowed.has(id)) { this.entries.delete(id); entry.stop?.(); }
    for (const device of ready) {
      if (this.entries.has(device.id)) continue;
      const entry = { status: '正在连接', stop: undefined as (() => void) | undefined };
      this.entries.set(device.id, entry);
      entry.stop = this.client(device).watch(device.remoteId, undefined,
        frame => { if (this.entries.get(device.id) === entry) this.frame(device, frame); },
        status => {
          if (this.entries.get(device.id) !== entry) return;
          const ready = status === '已连接' && entry.status !== status;
          entry.status = status;
          if (ready) this.connected?.(device);
        });
    }
  }
  snapshot() { return [...this.entries].map(([id, e]) => ({ id, status: e.status })); }
  closeAll() { for (const entry of this.entries.values()) entry.stop?.(); this.entries.clear(); }
}

// Only recent remote chats are warmed, bounded across devices. List refreshes
// must not walk the conversation archive or start every local Agent process.
export function warmConversationKeys(snapshot: HubSnapshot, recent: string[], selected: string, limit = 4) {
  const online = new Set(snapshot.devices.filter(d => d.access === 'ready' && d.status === 'online').map(d => d.id));
  const active = snapshot.sessions.filter(s => online.has(s.deviceId) && !s.cached && (s.isRunning || s.needsAttention)).map(s => s.id);
  const ready = new Set(snapshot.devices.filter(d => ['codex', 'kimi', 'deepseek'].includes(d.provider) && online.has(d.id)).map(d => d.id));
  const sessions = snapshot.sessions.filter(s => ready.has(s.deviceId) && !s.cached);
  const allowed = new Set(sessions.map(s => s.id));
  const keys = [selected, ...recent].filter(key => allowed.has(key));
  // On first launch, prepare one newest conversation per connected device.
  for (const device of ready) { const session = sessions.find(s => s.deviceId === device); if (session) keys.push(session.id); }
  return [...new Set([...active, ...[...new Set(keys)].slice(0, limit)])];
}
