import type { Conversation, Frame } from './kimi';

export type DispatchRecord = {
  id: string; requestKey: string; source: string; deviceId: string; deviceName: string; provider: string;
  cwd: string; prompt: string; reason: string; createdAt: number; updatedAt: number;
  status: 'submitting' | 'accepted' | 'running' | 'needs_attention' | 'completed' | 'failed' | 'stopped' | 'unknown';
  taskId?: string; error?: string; summary?: string;
};

// Persist before any remote write. An uncertain submission must never be replayed.
export class DispatchJournal {
  rows: DispatchRecord[] = [];
  constructor(private changed: (rows: DispatchRecord[]) => void) {}
  restore(rows: DispatchRecord[]) {
    this.rows = rows.filter(r => r.id && r.requestKey).map(r => ['submitting', 'accepted', 'running', 'needs_attention'].includes(r.status) ? { ...r, status: 'unknown' } : r) as DispatchRecord[];
    this.changed(this.rows);
  }
  previous(source: string, key: string, input: { deviceId: string; cwd: string; prompt: string }) {
    const row = this.rows.find(r => r.source === source && r.requestKey === key);
    if (row && (row.deviceId !== input.deviceId || row.cwd !== input.cwd || row.prompt !== input.prompt)) throw new Error('requestKey has already been used for a different task');
    return row;
  }
  add(row: DispatchRecord) { this.rows.push(row); this.changed(this.rows); }
  update(id: string, values: Partial<DispatchRecord>) {
    const row = this.rows.find(r => r.id === id); if (!row) return;
    Object.assign(row, values, { updatedAt: Date.now() }); this.changed(this.rows);
  }
  event(taskId: string, conversation: Conversation, frame?: Frame) {
    const row = this.rows.find(r => r.taskId === taskId); if (!row || !frame) return;
    if (conversation.error) { this.update(row.id, { status: 'failed', error: conversation.error }); return; }
    if (conversation.interactions.length) { if (row.status !== 'needs_attention') this.update(row.id, { status: 'needs_attention' }); return; }
    if (conversation.turns.some(t => t.status === 'running')) { if (row.status !== 'running') this.update(row.id, { status: 'running' }); return; }
    // Only an actual final turn proves completion; idle/empty snapshots do not.
    const turn = frame.type === 'turn.ended' ? frame.turn : frame.type === 'turns' ? conversation.turns.at(-1) : undefined;
    if (!turn) return;
    const status = /fail|error/i.test(turn.status || '') ? 'failed' : /cancel|interrupt|abort|stop/i.test(turn.status || '') ? 'stopped' : ['ended', 'completed'].includes(turn.status || '') ? 'completed' : undefined;
    if (!status) return;
    const summary = conversation.turns.flatMap(t => t.items).filter(i => i.type === 'assistant_message').at(-1)?.text?.slice(0, 1600);
    this.update(row.id, { status, summary, error: undefined });
  }
}
