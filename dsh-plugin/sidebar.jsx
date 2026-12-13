import React from 'react';
import { AgentAccess, AgentChoice } from './new-conversation.jsx';
import { registerNewConversation } from './draft-client.mjs';
import { views } from './sidebar-view.mjs';

// Add a view selector to DSH's workspace context menu. DSH owns the sidebar
// slot and keeps its own flat/tree preference until a view is explicitly picked.
export function registerSidebar(ctx, extend, rpc, storeFactory) {
  registerNewConversation(ctx, extend, rpc, AgentChoice, draft => <AgentAccess draft={draft} />);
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
  async function select(mode) {
    const current = ++revision;
    const view = await rpc('sidebarView', mode ? { mode } : {});
    if (current !== revision) return;
    state.set(view);
    if (mode) {
      const handle = ctx.slots.entriesOfSlot('sidebar.workspaces').find(e => e.store)?.store;
      handle?.create().actions.setGroupBy('workspace');
    }
  }
  const refresh = () => void select().catch(() => {});
  refresh();
  ctx.on('connection/reset', refresh);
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
        label: (state.getSnapshot()?.mode === mode ? '✓ ' : '') + label,
        run: () => select(mode),
      })),
    }],
  }));
}
