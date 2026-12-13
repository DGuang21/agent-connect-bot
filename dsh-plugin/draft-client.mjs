import { draftDirectory } from './draft-models.mjs';
import { nativeDraftProject } from './sidebar-projection.mjs';

const imported = (id) => id?.startsWith('agent-connect-');
function currentSession(ctx) {
  return Object.values(ctx.sessions.list.getSnapshot().byId).find((s) => s.retainedBy?.mainView);
}

// A sidebar Agent section starts a conversation on that Agent: the next
// new-session hero adopts the queued destination once its catalog is loaded.
let queued = null;
const queueListeners = new Set();
export const draftTarget = {
  get: () => queued,
  subscribe(fn) {
    queueListeners.add(fn);
    return () => queueListeners.delete(fn);
  },
  set(target) {
    queued = target;
    for (const fn of queueListeners) fn();
  },
};
export function registerNewConversation(ctx, extend, rpc, AgentChoice, renderAccess) {
  const drafts = new Map();
  const lastKey = 'agent-connect.last-destination';
  function remember(value) {
    try { localStorage.setItem(lastKey, JSON.stringify(value)); } catch { /* private window */ }
  }
  function last() {
    try {
      const s = JSON.parse(localStorage.getItem(lastKey));
      if (s?.deviceId && s?.cwd?.startsWith('/')) return { deviceId:s.deviceId, cwd:s.cwd };
    } catch { /* storage unavailable */ }
    return {};
  }
  function draftOf(id) {
    let draft = drafts.get(id);
    if (draft) return draft;
    let value = last();
    const listeners = new Set();
    draft = {
      get: () => value,
      subscribe(fn) {
        listeners.add(fn);
        return () => listeners.delete(fn);
      },
      setCatalog(catalog) {
        if (value.deviceId !== catalog.id) return;
        draft.catalog = catalog;
        value = { ...value };
        for (const fn of listeners) fn();
      },
      select(next) {
        if (next.deviceId !== value.deviceId) draft.catalog = undefined;
        value = next;
        for (const fn of listeners) fn();
      },
    };
    drafts.set(id, draft);
    return draft;
  }

  if (ctx.modelDirectories) extend(ctx, ctx.modelDirectories, 'directoryFor', original => id => {
    const local = original(id);
    if (imported(id) || !ctx.sessions.list.getSnapshot().byId[id]?.blank) return local;
    const draft = draftOf(id);
    if (local !== draft.local) {
      draft.local = local;
      draft.directory = draftDirectory(local, draft);
    }
    return draft.directory;
  });

  // A device or sidebar group is a projection. Only a real DSH workspace can
  // supply the native blank Session that owns the hero, editor and local draft.
  extend(ctx, ctx.sessions, 'create', (original) => async (request) => {
    const previous = currentSession(ctx);
    let input = request;
    if (imported(request.workspaceId)) {
      const { projects } = await rpc('projects');
      const project =
        nativeDraftProject(projects, previous?.id) || (await ctx.workspaces.initializeDefault());
      if (!project) throw Error('请先在 DSH 添加工作区');
      const state = ctx.sessions.list.getSnapshot();
      const archived = ctx.workspaces.list.getSnapshot().archivedSessionIds;
      const blank = project.sessionIds.find((id) => {
        const s = state.byId[id];
        const preset = s?.projectionValues?.agentPreset;
        return (
          s?.blank &&
          s.cwd === project.path &&
          !archived.includes(id) &&
          (!request.agentPreset || !preset || preset === request.agentPreset)
        );
      });
      input = {
        workspaceId: project.workspaceId,
        ...(blank && { sessionId: blank }),
        ...(request.agentPreset && { agentPreset: request.agentPreset }),
      };
    }
    const id = await original(input);
    const draft = draftOf(id);
    if (previous?.id && previous.id !== id) {
      if (!draft.get().sending) draft.select(last());
      draft.previous = imported(previous.id) ? previous.id : undefined;
    }
    if (imported(request.workspaceId) && !draft.get().sending) {
      const { preset } = await rpc('targets', { workspace: request.workspaceId }).catch(() => ({}));
      if (preset) draft.select(preset);
    }
    const target = draftTarget.get();
    if (target && !draft.get().sending) {
      draftTarget.set(null);
      draft.select(
        target.dsh
          ? {}
          : target.cwd
            ? { deviceId: target.deviceId, cwd: target.cwd }
            : { deviceId: target.deviceId, cwd: '', manual: true },
      );
    }
    draft.group = request.workspaceId?.startsWith('agent-connect-view/agent-connect-group-')
      ? request.workspaceId.slice('agent-connect-view/'.length)
      : undefined;
    return id;
  });

  if (renderAccess) ctx.slots.inject('conversation.input.left', () =>
    ctx.slots.register({
      name: 'conversation.input.left',
      id: 'agent-connect.access',
      inject: id => ({ draft: ctx.sessions.list.getSnapshot().byId[id]?.blank ? draftOf(id) : null }),
    }, ({ draft }) => draft ? renderAccess(draft) : null),
  );

  ctx.slots.inject('conversation.hero.options', () =>
    ctx.slots.register(
      {
        name: 'conversation.hero.options',
        id: 'agent-connect.target',
        order: 10,
        inject: (id) => {
          const draft = draftOf(id);
          draft.cwd = ctx.sessions.list.getSnapshot().byId[id]?.cwd;
          return { draft, open:id => ctx.uiWorkspace.openSession(id), remember,
            options:(deviceId,signal) => rpc('tools',{ action:'options',deviceId },signal), load: (signal) => rpc('targets', { previous: draft.previous }, signal) };
        },
      },
      AgentChoice,
    ),
  );

  // Let DSH finish ordinary prompts and slash commands itself. Only an explicit
  // destination on its blank page passes the first ordinary send to the scheduler.
  extend(
    ctx,
    ctx.conversation,
    'sendSession',
    (original) => async (session, text, ids, mode, signal, accept) => {
      const id = session.sessionId;
      const draft = drafts.get(id);
      const selection = draft?.get();
      if (!selection?.deviceId || !ctx.sessions.list.getSnapshot().byId[id]?.blank) {
        if (draft && !ctx.sessions.list.getSnapshot().byId[id]?.blank) drafts.delete(id);
        return original(session, text, ids, mode, signal, accept);
      }
      if (selection.sending) throw Error('正在发送，请稍候');
      if (!selection.cwd) throw Error('请先选择该 Agent 上的项目');
      const { model, effort, permission, dispatch } = selection;
      const intent = JSON.stringify([selection.deviceId, selection.cwd, model, effort, permission, dispatch, text, ids]);
      if (draft.intent !== intent) {
        draft.intent = intent;
        draft.requestKey = crypto.randomUUID();
      }
      draft.select({ ...selection, sending: true });
      try {
        const { attachments } = await ctx.conversation.serializeDraftAttachments(ids);
        const result = await rpc(
          'dispatch',
          {
            draftId: id,
            requestKey: draft.requestKey,
            text,
            deviceId: selection.deviceId,
            cwd: selection.cwd,
            ...(model && { model, ...(effort && { effort }) }), ...(permission && { permission }), ...(dispatch && { dispatch:true }),
            attachments,
            group: draft.group,
          },
          signal,
        );
        remember({deviceId:selection.deviceId, cwd:selection.cwd});
        accept?.();
        for (const attachment of ids) ctx.conversation.releaseDraftAttachment(attachment);
        draft.select({});
        draft.intent = undefined;
        if (currentSession(ctx)?.id === id) ctx.uiWorkspace.openSession(result.sessionId);
        return { kind: 'success' };
      } catch (e) {
        draft.select(selection);
        throw e;
      }
    },
  );
  ctx.remote.$on('api-session/removed', (id) => drafts.delete(id));
  ctx.effect(() => () => drafts.clear());
}
