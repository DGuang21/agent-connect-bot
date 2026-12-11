const localDSH = { local: true, agent: 'DSH', device: '本机', deviceId: 'localhost' };
const bonjourName = /^([^./]+)\.local\.?$/i;
export function projectSidebar(workspaces, byId, prefs) {
  if (!prefs || prefs.mode === 'projects') return workspaces;
  const taken = new Set(),
    devices = new Map();
  const heading = (id, title, members, created = '1970-01-01T00:00:00.000Z') => ({
    workspaceId: 'agent-connect-view/' + id,
    title,
    path: '/' + encodeURIComponent(id),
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
    ...groups,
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
