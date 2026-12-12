// Sidebar sections for agent-sidebar.jsx: which sessions show, how they are
// ordered, and where each one belongs. Pure functions over DSH's session list.
export const AGENTS = {
  deepseek: 'DSH',
  kimi: 'Kimi Code',
  codex: 'Codex',
  claude: 'Claude Code',
  qoder: 'Qoder',
  hermes: 'Hermes',
  openclaw: 'OpenClaw',
};
export const PENDING = {
  approval: { label: '等待审批', short: '待审批' },
  'plan-review': { label: '计划待审', short: '计划待审' },
  question: { label: '等待回答', short: '待回答' },
};
const shortDevice = (name) => String(name || '').replace(/\.local\.?$/i, '');
export const PAGE_SIZE = 30;
export const groupOptions = [
  { value: 'agent', label: '按 Agent' },
  { value: 'time', label: '按时间' },
  { value: 'project', label: '按工作区' },
];
export function sectionPage(nodes, current, limit) {
  const rows = nodes.slice(0, limit);
  if (current && rows.length < nodes.length) {
    const selected = nodes.find((n) => n.id === current);
    if (selected && !rows.includes(selected)) rows.push(selected);
  }
  return rows;
}
export const leaf = (path) => String(path || '').replace(/\/+$/, '').split('/').pop() || '';
function agentOf(origin) {
  const key = String(origin?.provider || origin?.agent || 'deepseek').toLowerCase();
  for (const id of Object.keys(AGENTS)) if (key.includes(id)) return id;
  return key === 'dsh' ? 'deepseek' : key.replace(/-local$|-web$/, '');
}
// One row per visible top-level Session, as DSH's own browser decides it:
// subagent sessions stay hidden and only the selected blank draft shows.
export function deriveNodes(list, statuses, pinnedIds, archivedIds, current) {
  const pinned = new Set(pinnedIds || []),
    archived = new Set(archivedIds || []),
    nodes = [];
  for (const id of list?.ids || []) {
    const s = list.byId[id];
    if (!s || s.parentSessionId || s.origin === 'subagent' || (s.blank && id !== current)) continue;
    const status = statuses?.get?.(id),
      origin = s.projectionValues?.agentConnectOrigin,
      kind = status?.pendingInteraction?.kind;
    const children = list.projectionsBySession?.[id]?.values?.subagentCatalog || [];
    const subagents = children.filter((c) => (statuses?.get?.(c.id)?.running ?? list.byId[c.id]?.running) === true).length;
    const agent = agentOf(origin);
    nodes.push({
      id,
      blank: Boolean(s.blank),
      title: s.blank ? '新会话' : (s.title || '').trim() || (s.displayTitle || '').trim() || '未命名会话',
      running: (status?.running ?? s.running) === true || subagents > 0,
      subagents,
      pending: PENDING[kind] ? kind : undefined,
      unread: status?.completionUnread === true,
      pinned: pinned.has(id) && !archived.has(id),
      archived: archived.has(id),
      updatedAt: Number(s.updatedAt) || 0,
      cwd: s.cwd || '',
      agent,
      agentName: origin?.agent || AGENTS[agent] || 'DSH',
      device: origin && !origin.local ? shortDevice(origin.device) : '',
      section: origin ? agent + '@' + (origin.id || origin.deviceId) : 'dsh',
      deviceId: origin?.id || origin?.deviceId,
      local: !origin || Boolean(origin.local),
      native: !origin,
      offline: Boolean(origin) && (origin.online ?? s.agentAvailable) === false,
    });
  }
  return nodes;
}
const byRecent = (a, b) => b.updatedAt - a.updatedAt;
const byPriority = (a, b) => Number(b.blank) - Number(a.blank) || Number(b.pinned) - Number(a.pinned) || byRecent(a, b);
export function matches(node, prefs, current) {
  if (node.blank) return prefs.scope === 'all' && !prefs.status.length;
  if (node.archived && !prefs.archived && node.id !== current) return false;
  if (prefs.scope !== 'all' && node.agent !== prefs.scope) return false;
  if (!prefs.status.length) return true;
  return prefs.status.some((s) =>
    s === 'running' ? node.running : s === 'waiting' ? Boolean(node.pending) : s === 'unread' && node.unread,
  );
}

export function timeSections(nodes, now) {
  const midnight = new Date(now);
  midnight.setHours(0, 0, 0, 0);
  const today = midnight.getTime();
  const sections = [
    { key: 'pinned', label: '置顶', nodes: [] },
    { key: 'today', label: '今天', nodes: [] },
    { key: 'yesterday', label: '昨天', nodes: [] },
    { key: 'week', label: '近 7 天', nodes: [] },
    { key: 'month', label: '近 30 天', nodes: [] },
    { key: 'older', label: '更早', nodes: [] },
  ];
  for (const node of nodes) {
    const at = node.updatedAt;
    const index = node.blank
      ? 1
      : node.pinned
        ? 0
        : at >= today
          ? 1
          : at >= today - 86400000
            ? 2
            : at >= today - 6 * 86400000
              ? 3
              : at >= today - 29 * 86400000
                ? 4
                : 5;
    sections[index].nodes.push(node);
  }
  for (const s of sections) s.nodes.sort(byPriority);
  return sections.filter((s) => s.nodes.length);
}
export function projectSections(nodes, workspaces, filtering) {
  const byId = new Map(nodes.map((n) => [n.id, n])),
    taken = new Set(),
    groups = [];
  for (const w of workspaces || []) {
    const members = (w.sessionIds || []).map((id) => byId.get(id)).filter((n) => n && !taken.has(n.id));
    for (const n of members) taken.add(n.id);
    const synthetic = String(w.workspaceId).startsWith('agent-connect-view/');
    const custom = String(w.workspaceId).startsWith('agent-connect-view/agent-connect-group-');
    if (!members.length && (filtering || synthetic)) continue;
    groups.push({
      key: w.workspaceId,
      workspaceId: w.workspaceId,
      label: w.title || leaf(w.path) || '未命名项目',
      path: synthetic ? '' : w.path,
      nodes: members.sort(byPriority),
      latest: custom ? Number.MAX_SAFE_INTEGER : members.reduce((m, n) => Math.max(m, n.updatedAt), 0),
    });
  }
  const rest = nodes.filter((n) => !taken.has(n.id)).sort(byRecent);
  groups.sort((a, b) => b.latest - a.latest);
  if (rest.length) groups.push({ key: '__other', label: '其他对话', nodes: rest });
  return groups;
}
// Fixed places make many Agents manageable: DSH, then this Mac's other Agents,
// then each remote device's Agents by device and Agent name.
export function agentSections(nodes) {
  const map = new Map();
  for (const node of nodes) {
    let group = map.get(node.section);
    if (!group)
      map.set(
        node.section,
        (group = {
          key: 'agent:' + node.section,
          agent: node.agent,
          label: node.native ? 'DSH' : node.agentName,
          device: node.native ? '本机' : node.local ? '本机' : node.device,
          deviceId: node.deviceId,
          native: node.native,
          local: node.local,
          nodes: [],
        }),
      );
    group.nodes.push(node);
  }
  const rank = (g) => (g.native ? 0 : g.local ? 1 : 2);
  const groups = [...map.values()];
  for (const g of groups) {
    g.nodes.sort(byPriority);
    g.offline = !g.native && g.nodes.every((n) => n.offline);
  }
  return groups.sort(
    (a, b) =>
      rank(a) - rank(b) ||
      String(a.device).localeCompare(String(b.device), 'zh') ||
      String(a.label).localeCompare(String(b.label), 'zh'),
  );
}
export function summary(nodes) {
  if (nodes.some((n) => n.pending)) return 'warning';
  if (nodes.some((n) => n.running)) return 'ongoing';
  if (nodes.some((n) => n.unread)) return 'done';
}

