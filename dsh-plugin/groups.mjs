import { randomUUID } from 'node:crypto';

export const defaultGrouping = () => ({ mode: 'agents', groups: [] });
export const agentNames = {
  kimi: 'Kimi Code',
  codex: 'Codex',
  'codex-local': 'Codex',
  claude: 'Claude Code',
  qoder: 'Qoder',
  'qoder-web': 'Qoder',
  deepseek: 'DSH',
};
export function originOf(row, device) {
  const local = device.remoteId === 'localhost';
  return {
    local,
    // DSH session selectors can omit the top-level agentAvailable flag.
    online: device.status === 'online',
    device: local ? '本机' : device.name || row.provider,
    deviceId: local ? 'localhost' : row.deviceId,
    id: row.deviceId,
    provider: row.provider,
    agent: agentNames[row.provider] || row.provider,
  };
}
export function editGroups(state, input) {
  const next = structuredClone(state);
  const group = next.groups.find((g) => g.id === input.id);
  if (input.action === 'mode') {
    if (!['groups', 'devices', 'projects', 'agents'].includes(input.mode)) throw Error('未知分组方式');
    next.mode = input.mode;
  } else if (input.action === 'create' || input.action === 'rename') {
    const name = typeof input.name === 'string' ? input.name.trim() : '';
    if (!name || name.length > 60 || next.groups.some((g) => g.name === name && g !== group))
      throw Error('请输入唯一的分组名称（最多 60 字）');
    if (input.action === 'create') {
      next.mode = 'groups';
      if (input.sessionId)
        for (const g of next.groups) g.members = g.members.filter((id) => id !== input.sessionId);
      next.groups.push({
        id: 'agent-connect-group-' + randomUUID(),
        name,
        members: input.sessionId ? [input.sessionId] : [],
        created: new Date().toISOString(),
      });
    } else if (group) group.name = name;
    else throw Error('分组已移除');
  } else if (input.action === 'assign') {
    if (!input.sessionId || (input.id && !group)) throw Error('会话或分组不存在');
    for (const g of next.groups) g.members = g.members.filter((s) => s !== input.sessionId);
    if (group) {
      group.members.push(input.sessionId);
      next.mode = 'groups';
    }
  } else if (!group) throw Error('分组已移除');
  else if (input.action === 'delete') next.groups = next.groups.filter((g) => g !== group);
  else if (input.action === 'move') {
    if (input.before === group.id) return next;
    next.groups = next.groups.filter((g) => g !== group);
    const anchor = next.groups.findIndex((g) => g.id === input.before);
    next.groups.splice(anchor < 0 ? next.groups.length : anchor, 0, group);
  } else throw Error('不支持的分组操作');
  return next;
}

export class GroupPreferences {
  state = defaultGrouping();
  queue = Promise.resolve();
  constructor(storage) {
    this.ready = storage.backend
      .get('json')
      .kv.open({ name: 'agent_connect_groups', version: 1, tables: [], hasGlobal: true })
      .then(async (unit) => {
        this.unit = unit;
        const { global } = await unit.loadAll();
        if (global != null) this.state = global;
      });
  }
  edit(input) {
    const result = this.queue.then(async () => {
      await this.ready;
      const next = editGroups(this.state, input);
      await this.unit.setGlobal(next);
      this.state = next;

      return next;
    });
    this.queue = result.catch(() => {});
    return result;
  }
  async close() {
    await this.queue;
    await this.ready;
    await this.unit.close();
  }
}
