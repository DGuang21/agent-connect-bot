import { native } from './platform';
import { StdioRPC, type ProcessTransport } from '../core/stdio';
const processes = new Map<string, ProcessTransport>();
Object.assign(globalThis, { __nativeProcess: (id: string, raw: string) => {
  const value = JSON.parse(raw), process = processes.get(id); if (!process) return;
  if (value.message) process.onMessage?.(value.message);
  if (typeof value.text === 'string') process.onText?.(value.text);
  if (value.closed) { processes.delete(id); process.onClose?.(value.closed); }
} });
export async function processTransport(agent: string, cwd?: string, args?: string[]): Promise<ProcessTransport> {
  const id = await native<string>('processStart', { agent, ...(cwd ? { cwd } : {}), args });
  const transport: ProcessTransport = { write: value => native('processWrite', { processId: id, value }), close: () => { if (!processes.delete(id)) return; transport.onClose?.('本机 Agent 连接已关闭'); void native('processStop', { processId: id }).catch(() => {}); } };
  processes.set(id, transport); return transport;
}
export async function processRPC(agent: string, cwd?: string, args?: string[]) { return new StdioRPC(await processTransport(agent, cwd, args)); }
export async function localAvailable(agent: string) { const list = await native<any[]>('localCatalog'); return list.some(a => a.id === agent && a.installed && a.enabled); }
