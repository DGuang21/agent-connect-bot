import type { HubSnapshot, HubSession } from '../core/hub';
import type { Conversation, Item } from '../core/kimi';

export const productionRelay = 'https://agent-connect-api.lixapi.cn';
export function agentBrand(id = '') { return ['codex', 'kimi', 'claude', 'hermes', 'deepseek', 'openclaw'].find(name => id.toLowerCase().includes(name)) || id; }
export function agentName(id = '') { return ({ codex: 'Codex', kimi: 'Kimi Code', claude: 'Claude Code', hermes: 'Hermes', deepseek: 'DeepSeek', openclaw: 'OpenClaw' } as Record<string, string>)[agentBrand(id)] || id || 'Agent'; }
export function deviceName(name: string) {
  return name.replace(/^(?:Codex|Kimi(?: Code)?|Claude(?: Code)?|DeepSeek(?: Harness)?|DSH|Hermes|OpenClaw)\s*·\s*/i, '').replace(/\s*·\s*(?:Codex|Kimi(?: Code)?|Claude(?: Code)?|DeepSeek(?: Harness)?|DSH|Hermes|OpenClaw)$/i, '').replace(/\.local$/i, '') || name;
}
export const projectName = (path: string) => path.replace(/\/$/, '').split('/').pop() || '未指定项目';
export type ListGrouping = 'merged' | 'device' | 'project';
export type SessionRow = { id: string; title: string; session?: HubSession };
export function sessionRows(snapshot: HubSnapshot, search: string, scope: string, running: boolean, grouping: ListGrouping, pins: string[]): SessionRow[] {
  const devices = new Map(snapshot.devices.map(d => [d.id, deviceName(d.name)]));
  const filtered = snapshot.sessions.filter(s => (!running || s.isRunning) && (scope === 'all' || s.provider === scope || s.deviceId === scope) && `${s.title} ${s.cwd} ${agentName(s.provider)} ${devices.get(s.deviceId) || ''}`.toLowerCase().includes(search.trim().toLowerCase()));
  const ordered = [...filtered].sort((a, b) => b.updatedAt.localeCompare(a.updatedAt));
  const pinned = pins.flatMap(id => ordered.filter(s => s.id === id)), rest = ordered.filter(s => !pins.includes(s.id));
  const result: SessionRow[] = [];
  const append = (title: string, items: HubSession[], key: string) => { if (!items.length) return; if (title) result.push({ id: 'section:' + key, title }); result.push(...items.map(session => ({ id: session.id, title: session.title, session }))); };
  append('置顶', pinned, 'pinned');
  if (grouping === 'merged') append(pinned.length ? '全部对话' : '', rest, 'all');
  else {
    const groups = new Map<string, { title: string; items: HubSession[] }>();
    for (const s of rest) {
      // Two devices may have different projects at the same path.
      const device = snapshot.devices.find(d => d.id === s.deviceId);
      const deviceKey = device?.remoteId === 'localhost' ? 'localhost' : s.deviceId;
      const key = grouping === 'device' ? deviceKey : deviceKey + '/' + s.cwd;
      if (!groups.has(key)) groups.set(key, { title: grouping === 'device' ? devices.get(s.deviceId) || '远程设备' : `${projectName(s.cwd)} · ${devices.get(s.deviceId) || '远程设备'}`, items: [] });
      groups.get(key)!.items.push(s);
    }
    for (const [key, group] of groups) append(group.title, group.items, key);
  }
  return result;
}
export type TranscriptRow = { id: string; kind: 'user' | 'reply' | 'activity'; items: Item[]; turn: string; running: boolean };
const activity = (item: Item) => !['assistant_message', 'user_message'].includes(item.type) || /^::browser-complete\{/.test(item.text || '');
export function transcriptRows(conversation: Conversation): TranscriptRow[] {
  const result: TranscriptRow[] = [];
  for (const turn of conversation.turns) {
    let group: TranscriptRow | undefined;
    for (const item of turn.items) {
      const kind = item.type === 'user_message' ? 'user' : activity(item) ? 'activity' : 'reply';
      if (kind === 'activity' && group?.kind === kind) group.items.push(item);
      else { group = { id: `${turn.turn_id}/${item.item_id}`, kind, items: [item], turn: turn.turn_id, running: false }; result.push(group); }
    }
    if (group) group.running = turn.status === 'running';
  }
  return result;
}
// Text is supplied by the desktop client. Do not strip wrappers, attachments or whitespace.
export function promptText(text = '') { return text; }
export function toolInput(item: Item) { return item.input != null ? typeof item.input === 'string' ? item.input : JSON.stringify(item.input, null, 2) : item.input_text || ''; }
export function toolSummary(item: Item) {
  try { const args = typeof item.input === 'object' ? item.input : JSON.parse(toolInput(item)); return String(args.command || args.cmd || args.path || args.file_path || args.description || '').split('\n')[0].slice(0,140); } catch { return toolInput(item).split('\n')[0].slice(0,140); }
}
export type MarkdownBlock = { type: 'code'; language: string; text: string } | { type: 'text'; text: string };
export function markdownBlocks(text: string): MarkdownBlock[] {
  const blocks: MarkdownBlock[] = []; let prose: string[] = [], code: string[] | null = null, language = '';
  const flush = () => { if (prose.length) { blocks.push({ type: 'text', text: prose.join('\n') }); prose = []; } };
  for (const line of text.split('\n')) {
    if (/^\s*```/.test(line)) { if (code) { blocks.push({ type: 'code', language, text: code.join('\n') }); code = null; } else { flush(); language = line.trim().slice(3).trim(); code = []; } }
    else if (code) code.push(line); else prose.push(line);
  }
  if (code) blocks.push({ type: 'code', language, text: code.join('\n') }); flush(); return blocks;
}
