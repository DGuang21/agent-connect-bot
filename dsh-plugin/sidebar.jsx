import React from 'react';
import { AgentAccess, AgentChoice } from './new-conversation.jsx';
import { registerNewConversation } from './draft-client.mjs';

// Remote devices and custom groups are workspace rows, so the list opens grouped once per release of this key.
const GROUPED = 'agent-connect.grouped.v3';

export function registerSidebar(ctx, extend, rpc) {
  registerNewConversation(ctx, extend, rpc, AgentChoice, draft => <AgentAccess draft={draft} />);
  ctx.slots.inject('sidebar.session.row.trailing', () => {
    if (localStorage.getItem(GROUPED) !== '1') {
      const handle = ctx.slots.entriesOfSlot('sidebar.workspaces').find((e) => e.store)?.store;
      if (handle) {
        handle.create().actions.setGroupBy('workspace');
        localStorage.setItem(GROUPED, '1');
      }
    }
  });
}
