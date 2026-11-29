import type { HubDevice } from './hub';
export type QuotaWindow = { id: string; label: string; remainingPercent: number; resetsAt?: string };
export type QuotaBalance = { label: string; amount: string; currency?: string; unit?: string };
export type AgentQuota = { windows: QuotaWindow[]; balances: QuotaBalance[]; source: string; note?: string; plan?: string };
export type DeviceQuota = AgentQuota & { id: string; provider: string; deviceName: string; status: 'loading' | 'available' | 'unavailable' | 'error'; updatedAt?: string; error?: string };
const finite = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v);
const percent = (used: number) => Math.max(0, Math.min(100, 100 - used));
const epoch = (v: unknown) => finite(v) && v > 0 ? new Date(v * 1000).toISOString() : undefined;
const money = (v: unknown) => typeof v === 'string' && /^-?\d+(\.\d+)?$/.test(v) ? v : undefined;
const windowName = (minutes: unknown, fallback: string) => !finite(minutes) || minutes <= 0 ? fallback : minutes % 1440 === 0 ? `${minutes / 1440} 天` : minutes % 60 === 0 ? `${minutes / 60} 小时` : `${minutes} 分钟`;
export function codexQuota(data: any): AgentQuota {
  const windows: QuotaWindow[] = [], balances: QuotaBalance[] = [], primary = data.rateLimits || {};
  const buckets = data.rateLimitsByLimitId && Object.keys(data.rateLimitsByLimitId).length ? Object.entries(data.rateLimitsByLimitId) : [['codex', primary]];
  for (const [key, raw] of buckets) {
    const value = raw as any, prefix = buckets.length > 1 ? (value.limitName || key) + ' · ' : '';
    for (const [id, fallback] of [['primary', '主额度'], ['secondary', '周期额度']]) {
      const w = value[id]; if (finite(w?.usedPercent)) windows.push({ id: key + ':' + id, label: prefix + windowName(w.windowDurationMins, fallback), remainingPercent: percent(w.usedPercent), resetsAt: epoch(w.resetsAt) });
    }
  }
  const credits = primary.credits;
  if (credits?.unlimited) balances.push({ label: '额外额度', amount: '不限量' });
  else if (money(credits?.balance) != null) balances.push({ label: '额外额度', amount: credits.balance, unit: 'credits' });
  const limit = primary.individualLimit;
  if (finite(limit?.remainingPercent)) windows.push({ id: 'monthly-spend', label: '月度支出上限', remainingPercent: Math.max(0, Math.min(100, limit.remainingPercent)), resetsAt: epoch(limit.resetsAt) });
  return { windows, balances, source: '来自这台设备的 Codex 账号', plan: primary.planType || undefined, note: data.ordinaryUsageAllowed === false ? '当前账号的常规用量已受限；以官方客户端提示为准。' : undefined };
}
export function kimiQuota(data: any): AgentQuota {
  if (data.kind === 'error') throw new Error(data.message || 'Kimi 暂时无法获取额度');
  const quota = data.quota || {}, labels: Record<string, string> = { limit5h: '5 小时', limit7d: '7 天', monthTotal: '月度总额度', monthCode: '月度 Code 额度' }, windows: QuotaWindow[] = [], balances: QuotaBalance[] = [];
  for (const [id, raw] of Object.entries(quota.usages || {})) { const w = raw as any; if (finite(w.usedRatio)) windows.push({ id, label: labels[id] || id, remainingPercent: percent(w.usedRatio * 100), resetsAt: typeof w.resetAt === 'string' && Number.isFinite(Date.parse(w.resetAt)) ? new Date(w.resetAt).toISOString() : undefined }); }
  const extra = quota.extraUsage; if (finite(extra?.balanceCents)) balances.push({ label: '额外用量钱包', amount: (extra.balanceCents / 100).toFixed(2), currency: extra.currency || undefined });
  return { windows, balances, source: '来自这台远程设备的 Kimi 账号', note: '同一 Kimi 账号的设备共享额度，不按设备相加。' };
}
export function deepseekQuota(data: any): AgentQuota {
  const balances = (data.balance_infos || []).filter((b: any) => money(b.total_balance) != null).map((b: any) => ({ label: 'API 可用余额', amount: b.total_balance, currency: b.currency }));
  return { windows: [], balances, source: '本机 DSH 配置的 DeepSeek 官方 API 账号', note: data.is_available === false ? '官方 API 报告当前余额不足。' : 'API 余额不是订阅额度，也不是本次对话的 token 用量。' };
}
export class QuotaStore {
  private rows = new Map<string, DeviceQuota>(); private pending = new Map<string, Promise<void>>(); private attempted = new Map<string, number>();
  constructor(private fetch: (device: HubDevice) => Promise<AgentQuota> | undefined, private changed: (rows: DeviceQuota[]) => void) {}
  snapshot() { return [...this.rows.values()]; }
  private emit() { this.changed(this.snapshot()); }
  reconcile(devices: HubDevice[]) {
    const supported = devices.filter(d => d.access === 'ready' && ['codex', 'codex-local', 'kimi', 'deepseek'].includes(d.provider)), allowed = new Set(supported.map(d => d.id));
    for (const id of this.rows.keys()) if (!allowed.has(id)) { this.rows.delete(id); this.attempted.delete(id); }
    for (const d of supported) {
      if (!this.rows.has(d.id)) this.rows.set(d.id, { id: d.id, provider: d.provider, deviceName: d.name, status: 'unavailable', windows: [], balances: [], source: '', note: d.status === 'online' ? '等待获取额度' : '设备离线' });
      // Discovery only maintains the inventory. Fetch quota only on an explicit
      // open/refresh action, never as a side effect of chat or device updates.
    }
    this.emit();
  }
  refresh(d: HubDevice, force = false): Promise<void> {
    if (this.pending.has(d.id)) return this.pending.get(d.id)!;
    if (d.access !== 'ready' || d.status !== 'online' || !force && Date.now() - (this.attempted.get(d.id) || 0) < 300000) return Promise.resolve();
    const previous = this.rows.get(d.id); if (!previous) return Promise.resolve();
    this.attempted.set(d.id, Date.now()); const row = { ...previous, status: 'loading' as const, error: undefined }; this.rows.set(d.id, row); this.emit();
    const task = (async () => {
      try {
        const value = await this.fetch(d); if (this.rows.get(d.id) !== row) return;
        this.rows.set(d.id, { ...row, ...(value || {}), windows: value?.windows || [], balances: value?.balances || [], status: value && (value.windows.length || value.balances.length) ? 'available' : 'unavailable', note: value?.note || (value && (value.windows.length || value.balances.length) ? undefined : '当前连接未提供可用的账号额度'), updatedAt: new Date().toISOString() });
      } catch (e) { if (this.rows.get(d.id) === row) this.rows.set(d.id, { ...previous, note: previous.updatedAt ? previous.note : undefined, status: 'error', error: e instanceof Error ? e.message : '额度获取失败' }); }
      finally { this.pending.delete(d.id); this.emit(); }
    })(); this.pending.set(d.id, task); return task;
  }
}
