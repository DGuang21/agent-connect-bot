const localDSH = { local: true, agent: 'DSH', device: '本机', deviceId: 'localhost' };
const bonjourName = /^([^./]+)\.local\.?$/i;
const leaf = (path) => path.replace(/\/+$/, '').split('/').pop() || path;
const projectKey = (path) => leaf(path).toLowerCase();
const located = (cwd) => typeof cwd === 'string' && cwd.startsWith('/') && cwd !== '/';

// Every mode is a presentation of the same sessions; the actual DSH workspace
// catalog is never edited. Projects follow cove's layout: one row per project
// with every Agent's sessions in it, the most recently active project first.
export function projectSidebar(workspaces, byId, prefs) {
  if (!prefs) return workspaces;
  const taken = new Set(),
    devices = new Map();
  const heading = (id, title, members, created = '1970-01-01T00:00:00.000Z', path) => ({
    workspaceId: 'agent-connect-view/' + id,
    title,
    path: path || '/' + encodeURIComponent(id),
    sessionIds: members,
    createdAt: created,
    updatedAt: created,
  });
  const groups =
    prefs.mode === 'groups'
      ? prefs.groups.map((g) => {
          const ids = g.members.filter((id) => byId[id] && !taken.has(id));
          for (const id of ids) taken.add(id);
          return heading(g.id, g.name, ids, g.created);
        })
      : [];
  if (prefs.mode === 'agents') {
    // Feed the stock workspace rows. Distinct accounts and devices must retain
    // their own creation target, even when the hostnames are the same.
    const agents = new Map();
    for (const [id, session] of Object.entries(byId)) {
      if (session.parentSessionId) continue;
      const origin = session.projectionValues?.agentConnectOrigin;
      const key = origin ? 'agent/' + encodeURIComponent(origin.id || origin.deviceId) : 'dsh';
      if (!agents.has(key)) {
        const title = !origin ? 'DSH' : origin.local ? origin.agent : origin.agent + ' · ' + origin.device;
        agents.set(key, { rank: !origin ? 0 : origin.local ? 1 : 2, view: heading(key, title, []) });
      }
      agents.get(key).view.sessionIds.push(id);
    }
    return [...agents.values()].sort((a, b) => a.rank - b.rank || a.view.title.localeCompare(b.view.title, 'zh'))
      .map(group => group.view);
  }
  if (prefs.mode !== 'devices') {
    const time = (id) => byId[id]?.updatedAt || 0;
    const buckets = new Map(),
      chats = [];
    for (const [id, s] of Object.entries(byId)) {
      if (taken.has(id) || s.parentSessionId || !s.projectionValues?.agentConnectOrigin) continue;
      if (!located(s.cwd)) {
        chats.push(id);
        continue;
      }
      const key = projectKey(s.cwd);
      let bucket = buckets.get(key);
      if (!bucket) buckets.set(key, (bucket = { ids: [], path: s.cwd, updated: -1 }));
      bucket.ids.push(id);
      if (time(id) > bucket.updated) {
        bucket.updated = time(id);
        bucket.path = s.cwd;
      }
    }
    const projects = [];
    for (const w of workspaces) {
      if (w.workspaceId.startsWith('agent-connect-')) continue;
      const own = w.sessionIds.filter((id) => !taken.has(id));
      const key = located(w.path) ? projectKey(w.path) : undefined;
      const bucket = key === undefined ? undefined : buckets.get(key);
      if (bucket) buckets.delete(key);
      const sessionIds = bucket ? [...new Set([...own, ...bucket.ids])] : own;
      projects.push({
        view: sessionIds.length === w.sessionIds.length && !bucket ? w : { ...w, sessionIds },
        // Workspace metadata changes on its own; only session activity orders projects.
        updated: Math.max(bucket?.updated ?? -1, ...own.map(time)),
      });
    }
    for (const [key, bucket] of buckets)
      projects.push({
        view: heading('project/' + encodeURIComponent(key), leaf(bucket.path), bucket.ids, undefined, bucket.path),
        updated: bucket.updated,
      });
    projects.sort((a, b) => b.updated - a.updated);
    return [
      ...groups,
      ...projects.map((p) => p.view),
      ...(chats.length ? [heading('chats', '其他对话', chats)] : []),
    ];
  }
  for (const [id, s] of Object.entries(byId)) {
    if (taken.has(id) || s.parentSessionId) continue;
    const o = s.projectionValues?.agentConnectOrigin || (id.startsWith('agent-connect-') ? null : localDSH);
    if (!o) continue;
    // The same Bonjour host can be listed by several providers. This is a
    // presentation key only; creation still uses the concrete Agent workspace.
    const hostname = !o.local && bonjourName.exec(o.device)?.[1];
    const key = hostname ? 'host/' + hostname.toLowerCase() : 'device/' + encodeURIComponent(o.deviceId);
    if (!devices.has(key)) devices.set(key, heading(key, o.local ? '本机' : hostname || o.device, []));
    devices.get(key).sessionIds.push(id);
  }
  const counts = new Map();
  for (const g of devices.values()) counts.set(g.title, 1 + (counts.get(g.title) || 0));
  for (const g of devices.values())
    if (counts.get(g.title) > 1 && g.workspaceId !== 'agent-connect-view/device/localhost')
      g.title += ' · ' + (byId[g.sessionIds[0]]?.projectionValues?.agentConnectOrigin?.agent || 'DSH');
  return [
    ...[...devices.values()].sort(
      (a, b) =>
        Number(b.title === '本机') - Number(a.title === '本机') ||
        a.title.localeCompare(b.title) ||
        a.workspaceId.localeCompare(b.workspaceId),
    ),
  ];
}

// Only native workspaces can host DSH's new-conversation page.
export function nativeDraftProject(projects, current) {
  const local = projects.filter((p) => !p.workspaceId.startsWith('agent-connect-'));
  return local.find((p) => p.sessionIds.includes(current)) || local[0];
}
