import React, { useMemo } from 'react';
import { AgentAccess, AgentChoice } from './new-conversation.jsx';
import { registerNewConversation } from './draft-client.mjs';
import { groupMarks, rowOrigin, showRowMarks, views } from './sidebar-view.mjs';
import { brandIcon } from './brand.mjs';
import { SidebarMenu } from './sidebar-menu.jsx';

function OfflineMark({ sessionId, useSessions, useShowRowMarks }) {
  const visible = useShowRowMarks(value => value);
  if (!visible || !sessionId.startsWith('agent-connect-')) return null;
  return <SessionOffline sessionId={sessionId} useSessions={useSessions} />;
}

function SessionOffline({ sessionId, useSessions }) {
  const offline = useSessions(list => rowOrigin(list, sessionId)?.online === false);
  return offline ? <span className="ac-row-offline" title="设备离线，显示缓存对话">离线</span> : null;
}

function AgentMark({ sessionId, useSessions, useShowRowMarks }) {
  const visible = useShowRowMarks(value => value);
  if (!visible || !sessionId.startsWith('agent-connect-')) return null;
  return <SessionMark sessionId={sessionId} useSessions={useSessions} />;
}

function SessionMark({ sessionId, useSessions }) {
  const origin = useSessions(list => rowOrigin(list, sessionId));
  const src = origin && brandIcon(origin.provider);
  if (!src) return null;
  return <img data-ac-agent-mark="" src={src} alt={origin.agent} draggable={false} width={16} height={16} />;
}

// The native group heading has no icon slot. Decorate only our own virtual
// folders, leaving the native hover chevron, drag target and actions intact.
function GroupMarks({ useSessions, useWorkspaces }) {
  const items = useWorkspaces(s => s.items);
  const marks = useSessions(s => JSON.stringify(groupMarks(items, s)));
  const rules = useMemo(() => JSON.parse(marks).map(([id, provider]) => {
    const icon = brandIcon(provider);
    if (!icon) return '';
    const folder = '[data-row-key="workspace:' + CSS.escape(id) + '"] > span:first-child:has(> svg)';
    // The two desktop app marks include transparent macOS icon padding.
    const size = ['codex', 'codex-local', 'kimi', 'kimi-local'].includes(provider) ? '20px' : '16px';
    return folder + '{background:url("' + icon + '") center/' + size + ' no-repeat}' +
      folder + ' > svg{visibility:hidden}';
  }).join('\n'), [marks]);
  return <style>{rules}</style>;
}

// DSH owns the list, focus, ordering, status and row actions.
export function registerSidebar(ctx, extend, rpc, storeFactory) {
  registerNewConversation(ctx, extend, rpc, AgentChoice, draft => <AgentAccess draft={draft} />);
  const nativeView = () => ctx.slots.entriesOfSlot('sidebar.workspaces').find(e => e.store)?.store?.create();
  const visible = storeFactory(false);
  const rowHooks = () => ({ hooks: { showRowMarks: visible } });
  const trailing = 'sidebar.session.row.trailing';
  ctx.slots.inject(trailing, () => ctx.slots.register({
    name: trailing, id: 'agent-connect.offline', order: 20, inject: rowHooks,
  }, OfflineMark));
  // Only the idle leading seat. DSH replaces it with its own status when
  // needed. Share one layout subscription across all visible rows.
  const name = 'sidebar.session.row.leading';
  ctx.slots.inject(name, function* () {
    const view = nativeView();
    const list = ctx.workspaces.list;
    let filter;
    const refreshArchives = () => {
      if (filter === 'show' || filter === 'only') void rpc('tools', { action: 'archives' }).catch(() => {});
    };
    function update() {
      const current = view?.getSnapshot().archivedFilter;
      if (filter !== current) {
        filter = current;
        refreshArchives();
      }
      const next = showRowMarks(view?.getSnapshot().groupBy, list.getSnapshot().items);
      if (visible.getSnapshot() !== next) visible.set(next);
    }
    update();
    yield ctx.on('connection/reset', refreshArchives);
    if (view) yield view.subscribe(update);
    yield list.subscribe(update);
    yield ctx.slots.register({
      name, id: 'agent-connect.mark', order: 20, inject: rowHooks,
    }, AgentMark);
  });
  if (ctx.sessions.fork) extend(ctx, ctx.sessions, 'fork', original => async request => {
    if (!request.sessionId?.startsWith('agent-connect-') || request.origin === 'side') return original(request);
    // DSH's sidebar command creates a copy but normally keeps the parent selected.
    // Open it on creation, even if an optional title update later fails.
    return original({
      ...request,
      onCreated(child) {
        request.onCreated?.(child);
        if (request.atSeq === undefined) ctx.uiWorkspace.openSession(child);
      },
    });
  });
  const state = storeFactory(null);
  let revision = 0;
  let pending = Promise.resolve();
  async function select(mode, activate = true) {
    const current = ++revision;
    // Apply rapid choices in order: the host persists them and broadcasts
    // workspace changes independently of the response to this client.
    const request = pending.then(() => rpc('sidebarView', mode ? { mode } : {}));
    pending = request.catch(() => {});
    const view = await request;
    if (current !== revision) return;
    state.set(view);
    if (mode && activate) nativeView()?.actions.setGroupBy('workspace');
  }
  const refresh = () => void select().catch(() => {});
  const selectFromMenu = mode => select(mode, false).catch(refresh);
  refresh();
  ctx.on('connection/reset', refresh);
  ctx.slots.inject('shell.overlay', () => ctx.slots.register({
    name: 'shell.overlay', id: 'agent-connect.sidebar',
  }, props => <>
    <GroupMarks {...props} />
    <SidebarMenu state={state} select={selectFromMenu} />
  </>));
  ctx.effect(() => ctx.contextMenus.register({
    id: 'agent-connect.sidebar-view',
    target: 'workspace',
    order: 40,
    observe: () => [state],
    resolve: () => [{
      id: 'view',
      label: '会话分区',
      children: views.map(({ mode, label }) => ({
        id: mode,
        label: (nativeView()?.getSnapshot().groupBy === 'workspace' && state.getSnapshot()?.mode === mode ? '✓ ' : '') + label,
        run: () => select(mode),
      })),
    }],
  }));
}
