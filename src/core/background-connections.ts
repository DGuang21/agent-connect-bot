import type { ChatAgent } from './agent';
import type { HubDevice } from './hub';
import type { Frame } from './kimi';

// Device subscriptions carry lifecycle events and reconnect even when no chat
// is selected. They never resume a thread or fetch conversation history.
export class BackgroundConnections {
  private entries = new Map<string, { stop?: () => void; status: string }>();
  constructor(private client: (device: HubDevice) => ChatAgent,
    private frame: (device: HubDevice, frame: Frame) => void,
    private connected?: (device: HubDevice) => void,
    private availability?: (device: HubDevice, online: boolean) => void) {}
  reconcile(devices: HubDevice[]) {
    const ready = devices.filter(d => ['codex', 'kimi'].includes(d.provider) && d.access === 'ready' && (d.status === 'online' || d.reconnecting));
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
          if (status !== '正在连接') this.availability?.(device, status === '已连接');
          if (ready) this.connected?.(device);
        });
    }
  }
  snapshot() { return [...this.entries].map(([id, e]) => ({ id, status: e.status })); }
  closeAll() { for (const entry of this.entries.values()) entry.stop?.(); this.entries.clear(); }
}
