import { projectSidebar } from './sidebar-projection.mjs';
import { basename } from 'node:path';

import { sessionId } from './history.mjs';

export function deviceProjects(rows, devices) {
  const groups = new Map();
  for (const [id, { row, summary }] of rows) {
    if (!row.cwd?.startsWith('/')) continue;
    const workspaceId = sessionId(JSON.stringify(['workspace', row.deviceId, row.cwd]));
    let group = groups.get(workspaceId);
    if (!group) {
      const device = devices.get(row.deviceId);
      const stamp = new Date(summary.updatedAt).toISOString();
      const title = device.name + ' · ' + (basename(row.cwd) || '/');
      group = {
        deviceId: device.id,
        view: { workspaceId, path: row.cwd, title, sessionIds: [], createdAt: stamp, updatedAt: stamp },
      };
      groups.set(workspaceId, group);
    }
    group.view.sessionIds.push(id);
  }
  return groups;
}

export function projectFeed(source, nativeItems) {
  const rows = Object.fromEntries(
    [...source.localIds].map((id) => [id, { updatedAt: source.localUpdated?.get(id) || 0 }]),
  );
  for (const [id, entry] of source.rows)
    rows[id] = {
      projectionValues: entry.summary.projections.values,
      cwd: entry.row.cwd,
      updatedAt: entry.summary.updatedAt,
    };
  return projectSidebar(nativeItems, rows, source.preferences?.state);
}

// Merge DSH's workspace feed and device-project changes into the stock workspace picker.
export async function* followProjects(source, original, signal) {
  const queue = [];
  let wake,
    failure,
    ended = false,
    initialized = false,
    previous;
  const notify = () => wake?.();
  const push = (frame) => {
    queue.push(frame);
    notify();
  };
  let nativeItems = [];
  const changed = () => {
    if (!initialized) return;
    source.nativeProjects = nativeItems;
    const items = projectFeed(source, nativeItems);
    const next = new Map(items.map((w) => [w.workspaceId, w]));
    for (const [id, view] of next)
      if (JSON.stringify(previous.get(id)) !== JSON.stringify(view))
        push({ type: 'upsert', workspace: view });
    for (const id of previous.keys()) if (!next.has(id)) push({ type: 'remove', workspaceId: id });
    if (JSON.stringify([...previous.keys()]) !== JSON.stringify([...next.keys()]))
      push({ type: 'order', workspaceIds: [...next.keys()] });
    previous = next;
  };
  const controller = new AbortController(),
    abort = () => {
      controller.abort();
      notify();
    };
  if (signal.aborted) return;
  signal.addEventListener('abort', abort, { once: true });
  source.groupListeners.add(changed);
  const pump = (async () => {
    try {
      for await (const frame of original(controller.signal)) {
        if (frame.type === 'baseline' || frame.type === 'replace') {
          await source.preferences?.ready;
          nativeItems = frame.value.items;
          source.nativeProjects = nativeItems;
          const items = projectFeed(source, nativeItems);
          previous = new Map(items.map((w) => [w.workspaceId, w]));
          initialized = true;
          push({ ...frame, value: { ...frame.value, items } });
        } else if (frame.type === 'upsert') {
          const index = nativeItems.findIndex((w) => w.workspaceId === frame.workspace.workspaceId);
          nativeItems = [...nativeItems];
          if (index < 0) nativeItems.push(frame.workspace);
          else nativeItems[index] = frame.workspace;
          changed();
        } else if (frame.type === 'remove') {
          nativeItems = nativeItems.filter((w) => w.workspaceId !== frame.workspaceId);
          changed();
        } else if (frame.type === 'order') {
          const order = new Map(nativeItems.map((w) => [w.workspaceId, w]));
          nativeItems = frame.workspaceIds.map((id) => order.get(id)).filter(Boolean);
          changed();
        } else push(frame);
      }
    } catch (e) {
      failure = e;
    } finally {
      ended = true;
      notify();
    }
  })();
  try {
    while (!signal.aborted) {
      if (queue.length) yield queue.shift();
      else if (ended) {
        if (failure) throw failure;
        break;
      } else
        await new Promise((resolve) => {
          wake = resolve;
        });
    }
  } finally {
    source.groupListeners.delete(changed);
    signal.removeEventListener('abort', abort);
    controller.abort();
    await pump;
  }
}
