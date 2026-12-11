import { forgeEndpoint, RemoteForge } from './forge.mjs';
import { originOf, GroupPreferences } from './groups.mjs';
import { GitReviews } from './git.mjs';
import { registerPreferences } from './preferences.mjs';
import { bindDesktop, selectModel } from './desktop.mjs';
import { Uploads } from './uploads.mjs';
import { Worker } from './worker.mjs';
import { History, sessionId } from './history.mjs';
import { deviceProjects, followProjects, projectFeed } from './workspaces.mjs';
import { registerCommands } from './commands.mjs';

export const inject = [
  'sessionController',
  'workspaceController',
  'workspaceRegistry',
  'storage',
  'workspaceChanges',
  'workspaceFiles',
  'commands',
  'attachments',
  'agents',
  'fileUploads',
  'connection',
];
const prefix = 'agent-connect-';
const empty = () => ({ devices: [], accounts: [], sessions: [] });
const PLACEHOLDER = '新对话';
// The Agent sent no title or prompt preview; the first visible prompt stands in.
const promptTitle = (text) =>
  text
    .split('\n\n<attachment')[0]
    .replace(/<(agent_connect_dispatch_context|system-reminder)>[\s\S]*?(?:<\/\1>|$)/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 80);
function firstPrompt(conversation) {
  for (const turn of conversation.turns)
    for (const item of turn.items)
      if (item.type === 'user_message') {
        const title = promptTitle(item.text || '');
        if (title) return title;
      }
}
const unsupported = () => {
  throw Error('当前接入的 Agent 不支持此项 DSH 操作');
};

export class SessionSource {
  selections = new Map();
  revisions = new Map();
  attachments = new Map();
  groups = new Map();
  groupListeners = new Set();
  index = empty();
  localIds = new Set();
  localUpdated = new Map();
  nativeProjects = [];
  invalidateGroups() {
    for (const change of this.groupListeners) change();
  }
  rows = new Map();
  titles = new Map();
  threads = new Map();
  receipts = new Map();
  disposed = false;
  constructor(ctx, factory = (event, exit) => new Worker(event, exit)) {
    this.ctx = ctx;
    this.uploads = new Uploads(ctx.attachments);
    this.factory = factory;
    this.git = new GitReviews(this);
  }
  changed(id) {
    const row = this.rows.get(id);
    if (!row) return;
    const rev = (this.revisions.get(id) || 0) + 1;
    this.revisions.set(id, rev);
    row.summary = {
      ...row.summary,
      projections: {
        ...row.summary.projections,
        values: { ...row.summary.projections.values, agentConnectRevision: rev },
      },
    };
    this.ctx.emit('api-session/added', row.summary);
  }
  retitle(id, conversation) {
    const entry = this.rows.get(id);
    if (!entry || entry.summary.projections.values.title !== PLACEHOLDER) return;
    const title = firstPrompt(conversation);
    if (!title) return;
    this.titles.set(id, title);
    const { projections } = entry.summary;
    entry.summary = { ...entry.summary, projections: { ...projections, values: { ...projections.values, title } } };
    this.ctx.emit('api-session/added', entry.summary);
  }
  deviceCode(key) {
    return sessionId(key).slice(prefix.length, prefix.length + 12);
  }
  start() {
    if (this.disposed) return Promise.reject(Error('插件已卸载'));
    if (this.ready) return this.ready;
    const worker = this.factory(
      (kind, data) => {
        if (this.worker !== worker) return;
        if (kind === 'agentSettings') this.localAgents = data.localAgents;
        if (kind === 'login') this.login = data;
        if (kind === 'snapshot') this.updateIndex(data);
        if (kind === 'dshChat') {
          const thread = this.threads.get(sessionId(data.key));
          if (thread) {
            const frames = thread.history.update(data);
            this.retitle(sessionId(data.key), thread.history.conversation);
            if (data.features) this.changed(sessionId(data.key));
            for (const notify of thread.listeners) notify(frames);
          }
        }
      },
      () => {
        if (worker !== this.worker) return;
        this.worker = this.ready = undefined;
        this.updateIndex(empty());
      },
    );
    this.worker = worker;
    this.ready = worker
      .call('boot', { dshPlugin: true })
      .then(() => worker.call('index'))
      .then((snapshot) => {
        if (this.worker === worker) this.updateIndex(snapshot);
      })
      .catch((error) => {
        worker.close();
        throw error;
      });
    return this.ready;
  }
  async call(method, params = {}) {
    await this.start();
    return this.worker.call(method, params);
  }
  updateIndex(snapshot) {
    // Qoder is reached through its web service only; the local Qoder CLI stays hidden.
    snapshot = {
      ...snapshot,
      accounts: (snapshot.accounts || []).filter((a) => a.id !== 'qoder'),
      devices: snapshot.devices.filter((d) => d.provider !== 'qoder'),
      sessions: snapshot.sessions.filter((r) => r.provider !== 'qoder'),
    };
    this.index = snapshot;
    const devices = new Map(snapshot.devices.filter((d) => d.access === 'ready').map((d) => [d.id, d]));
    const next = new Map();
    for (const row of snapshot.sessions) {
      const device = devices.get(row.deviceId);
      if (row.provider === 'deepseek' && row.remoteId.startsWith(prefix)) continue;
      if (!device) continue;
      const id = sessionId(row.id),
        old = this.rows.get(id);
      const title = (row.title !== PLACEHOLDER && row.title) || this.titles.get(id) || PLACEHOLDER;
      const updatedAt = Date.parse(row.updatedAt) || 0,
        cwd = row.cwd || '/';
      const summary = {
        sessionId: id,
        cwd,
        updatedAt,
        running: !!row.isRunning,
        blank: false,
        agentAvailable: device.status === 'online',
        projections: {
          kind: 'cached',
          asOfSeq: -1,
          values: {
            title,
            agentConnectOrigin: originOf(row, device),
            agentConnectRevision: this.revisions.get(id) || 0,
          },
        },
      };
      next.set(id, { row, summary });
      if (
        !old ||
        old.summary.projections.values.title !== title ||
        (old.summary.projections.values.agentConnectOrigin.device !== device.name &&
          !summary.projections.values.agentConnectOrigin.local) ||
        old.summary.cwd !== cwd ||
        old.summary.updatedAt !== updatedAt ||
        old.summary.running !== summary.running ||
        old.summary.agentAvailable !== summary.agentAvailable
      ) {
        this.ctx.emit('api-session/added', summary);
        if (old && old.summary.running !== summary.running)
          this.ctx.emit('api-session/status', id, summary.running);
      }
    }
    for (const id of this.rows.keys())
      if (!next.has(id)) {
        this.ctx.emit('api-session/removed', id);
        this.release(id);
        this.selections.delete(id);
        this.revisions.delete(id);
        this.titles.delete(id);
        this.uploads.revoke(id);
        this.attachments.delete(id);
      }
    this.rows = next;
    this.groups = deviceProjects(next, devices);
    for (const change of this.groupListeners) change();
  }
  release(id) {
    const thread = this.threads.get(id);
    if (!thread) return;
    this.threads.delete(id);
    clearTimeout(thread.timer);
    thread.closed = true;
    for (const notify of thread.listeners) notify([]);
    void this.worker?.call('unwatch', { key: thread.history.row.id }).catch(() => {});
  }
  acquire(id) {
    const row = this.rows.get(id)?.row;
    if (!row) throw Error('该会话已离线或已移除');
    let thread = this.threads.get(id);
    if (!thread) {
      thread = { history: new History(row), listeners: new Set(), users: 0, closed: false };
      this.threads.set(id, thread);
      thread.watch = this.call('watch', { key: row.id });
    }
    clearTimeout(thread.timer);
    thread.users++;
    return {
      thread,
      done: () => {
        if (--thread.users === 0 && !thread.closed)
          thread.timer = setTimeout(() => this.release(id), 15000).unref();
      },
    };
  }
  async *follow(request, signal) {
    const id = request.address.sessionId,
      { thread, done } = this.acquire(id);
    let queue = [],
      wake,
      overflow = false;
    const notify = (frames) => {
      if (queue.length + frames.length > 2048) {
        overflow = true;
        queue = [];
      } else if (!overflow) queue.push(...frames);
      wake?.();
    };
    const abort = () => wake?.();
    thread.listeners.add(notify);
    signal.addEventListener('abort', abort);
    try {
      await thread.watch;
      let opened = false,
        generation;
      while (!signal.aborted && !thread.closed) {
        // A rebuilt journal ends this generation; DSH reconnects and reads the new snapshot.
        if (opened && thread.history.generation !== generation) return;
        if (!opened && thread.history.initialized) {
          queue = [];
          opened = true;
          generation = thread.history.generation;
          yield thread.history.opening(request, this.rows.get(id).summary);
        } else if (overflow) throw Error('会话积压过多，请重新打开以同步');
        else if (opened && queue.length) {
          const batch = queue;
          queue = [];
          for (const frame of batch)
            if (frame.type !== 'assistant-stream' || request.assistantStream) yield frame;
        } else
          await new Promise((resolve) => {
            wake = resolve;
          });
      }
    } finally {
      signal.removeEventListener('abort', abort);
      thread.listeners.delete(notify);
      done();
    }
  }
  async page(request) {
    const { thread, done } = this.acquire(request.address.sessionId);
    try {
      await thread.watch;
      const h = thread.history;
      if (request.beforeSeq != null && request.beforeSeq <= h.base && h.hasMore && h.conversation.agentId) {
        const first = [...h.older.values(), ...h.conversation.turns].sort((a, b) => a.ordinal - b.ordinal)[0];
        if (first) {
          thread.paging ??= this.call('history', {
            key: h.row.id,
            agent: h.conversation.agentId,
            ordinal: first.ordinal,
          })
            .then((page) => {
              for (const t of page.turns) h.older.set(t.turn_id, t);
              h.olderHasMore = page.has_more && page.turns.some((t) => t.ordinal < first.ordinal);
              h.project();
            })
            .finally(() => {
              thread.paging = undefined;
            });
          await thread.paging;
        }
      }
      return h.page(request);
    } finally {
      done();
    }
  }
  async write(action, request) {
    const id = request.sessionId,
      row = this.rows.get(id)?.row;
    if (!row) throw Error('找不到该会话');
    if (action === 'cancel') {
      await this.call('stop', { key: row.id });
      return { accepted: true };
    }
    const key = JSON.stringify([id, request.requestId]);
    if (this.receipts.has(key)) return this.receipts.get(key);
    const parts = request.content;
    if (!Array.isArray(parts) || !request.requestId) throw Error('消息无效');
    let undo, reservation;
    const sent = (async () => {
      const text = parts
        .filter((p) => p.type === 'text')
        .map((p) => p.text)
        .join('\n');
      if (/^\/connect(?:\s|$)/.test(text.trimStart()))
        throw Error('请在 DSH 自己的新会话中运行 /connect 命令');
      reservation = this.uploads.reserve(id, parts, request.requestId);
      const { attachments, blocks } = await this.uploads.parts(id, parts, request.requestId);
      if (!text.trim() && !attachments.length) throw Error('请输入消息');
      const steer = request.mode === 'steer';
      if (steer && attachments.length) throw Error('追加指令仅支持文本');
      const history = this.threads.get(id)?.history;
      undo = history?.expect(request.requestId, text, blocks);
      const selection = this.selections.get(id);
      await this.call(steer ? 'steer' : 'send', {
        key: row.id,
        text,
        messageId: request.requestId,
        options: {
          attachments,
          ...(selection && { model: selection.model, effort: selection.reasoningEffort }),
        },
      });
      let shown = this.attachments.get(id);
      for (const b of blocks)
        if (b.type === 'image') {
          if (!shown) {
            shown = new Map();
            this.attachments.set(id, shown);
          }
          shown.set(b.attachment.attachmentId, b.attachment);
        }
      reservation.commit();
      return { accepted: true };
    })();
    this.receipts.set(key, sent);
    try {
      return await sent;
    } catch (error) {
      this.receipts.delete(key);
      undo?.();
      reservation?.release();
      throw error;
    } finally {
      if (this.receipts.size > 1024) this.receipts.delete(this.receipts.keys().next().value);
    }
  }
  close() {
    this.disposed = true;
    for (const id of this.threads.keys()) this.release(id);
    this.worker?.close();
  }
}

export function apply(ctx) {
  const source = new SessionSource(ctx);
  ctx.inject(['forgePanel', 'forge', 'forgeSession', 'sessions'], (forgeCtx) => {
    forgeEndpoint(forgeCtx, new RemoteForge(forgeCtx, source));
  });
  source.preferences = new GroupPreferences(ctx.storage);
  source.preferences.ready.catch((e) => ctx.logger.warn(e.message));
  ctx.effect(() => () => source.preferences.close());
  registerPreferences(ctx, source);
  ctx.on('api-session/added', (s) => {
    if (s.sessionId.startsWith(prefix)) return;
    const known = source.localIds.has(s.sessionId),
      moved = source.localUpdated.get(s.sessionId) !== s.updatedAt;
    source.localIds.add(s.sessionId);
    source.localUpdated.set(s.sessionId, s.updatedAt);
    if (!known || moved) source.invalidateGroups();
  });
  ctx.on('api-session/removed', (id) => {
    source.localUpdated.delete(id);
    if (source.localIds.delete(id)) source.invalidateGroups();
  });
  registerCommands(ctx, source);
  bindDesktop(ctx, source);
  // Native DSH and imported sessions have disjoint identities. A missing
  // imported identity must never fall through to a local model.
  const routed =
    (handler) =>
    (original, request, ...args) => {
      const id = request?.address?.sessionId ?? request?.sessionId ?? request?.address?.parentSessionId;
      return typeof id === 'string' && id.startsWith(prefix)
        ? handler(request, ...args)
        : original(request, ...args);
    };
  const routes = {
    async list(original, request, signal) {
      void source.start().catch((err) => ctx.logger.warn('Agent Connect: ' + err.message));
      const local = await original(request, signal);
      source.localIds = new Set(local.items.map((s) => s.sessionId));
      source.localUpdated = new Map(local.items.map((s) => [s.sessionId, s.updatedAt]));
      source.invalidateGroups();
      return {
        items: [...local.items, ...Array.from(source.rows.values(), (v) => v.summary)].sort(
          (a, b) => b.updatedAt - a.updatedAt,
        ),
      };
    },
    async search(original, request, signal) {
      const local = await original(request, signal),
        query = request.query.trim().toLowerCase();
      const extra = Array.from(source.rows.values()).filter(
        ({ row }) => query && [row.title, row.cwd, row.preview].some((v) => v?.toLowerCase().includes(query)),
      );
      return {
        items: [
          ...local.items,
          ...extra.map(({ row, summary }) => ({
            sessionId: summary.sessionId,
            snippet: row.preview || row.title,
          })),
        ].slice(0, 20),
        hasMore: local.hasMore || local.items.length + extra.length > 20,
      };
    },
    follow: routed((r, s) => source.follow(r, s)),
    page: routed((r) => source.page(r)),
    prompt: routed((r) => source.write('prompt', r)),
    cancel: routed((r) => source.write('cancel', r)),
    async create(original, request, ...args) {
      if (!request.workspaceId?.startsWith(prefix)) return routed(unsupported)(original, request, ...args);
      const workspace = source.nativeProjects[0] || (await ctx.workspaceController.initializeDefault(args[0] || AbortSignal.timeout(10000)))?.workspace;
      if (!workspace) throw Error('请先在 DSH 添加工作区');
      return original({ workspaceId: workspace.workspaceId, ...(request.agentPreset && { agentPreset: request.agentPreset }) }, ...args);
    },
    fork: routed(async (r) => {
      const row = source.rows.get(r.sessionId)?.row;
      if (!row || r.atSeq !== undefined) return unsupported();
      const child = await source.call('sessionAction', { key: row.id, action: 'fork' });
      if (!child?.id) throw Error('Agent 未返回分叉会话');
      return { sessionId: sessionId(child.id) };
    }),
    rename: routed(async (r) => {
      const row = source.rows.get(r.sessionId)?.row;
      if (!row) return unsupported();
      await source.call('sessionAction', { key: row.id, action: 'rename', value: r.title });
      return { title: r.title, seq: Math.max(0, source.threads.get(r.sessionId)?.history.cursor ?? 0) };
    }),
    updateQueue: routed(unsupported),
    attachment: routed(async (r) => {
      const ref = source.attachments.get(r.sessionId)?.get(r.attachment?.attachmentId);
      if (!ref) throw Error('这张图片不属于当前会话');
      return {
        attachment: ref,
        data: Buffer.from((await ctx.attachments.readImage(ref)).data).toString('base64'),
      };
    }),
    selectModel: routed((r) => selectModel(source, r)),
  };
  const groupMutation = (original, request, ...args) =>
    [request.workspaceId, request.beforeWorkspaceId, request.sessionId].some((id) => id?.startsWith(prefix))
      ? unsupported()
      : original(request, ...args);
  const customGroup = (id) =>
    id?.startsWith('agent-connect-view/agent-connect-group-')
      ? id.slice('agent-connect-view/'.length)
      : undefined;
  const workspaceRoutes = {
    follow: (original, signal) => followProjects(source, original, signal),
    async rename(fn, r, ...args) {
      const id = customGroup(r.workspaceId);
      if (!id) return groupMutation(fn, r, ...args);
      await source.preferences.edit({ action: 'rename', id, name: r.title });
      source.invalidateGroups();
      return {
        workspace: projectFeed(source, source.nativeProjects).find((w) => w.workspaceId === r.workspaceId),
      };
    },
    async delete(fn, r, ...args) {
      const id = customGroup(r.workspaceId);
      if (!id) return groupMutation(fn, r, ...args);
      await source.preferences.edit({ action: 'delete', id });
      source.invalidateGroups();
      return { deleted: true };
    },
    async insertBefore(fn, r, ...args) {
      const id = customGroup(r.workspaceId);
      if (!id) return groupMutation(fn, r, ...args);
      await source.preferences.edit({ action: 'move', id, before: customGroup(r.beforeWorkspaceId) });
      source.invalidateGroups();
      return { workspaceIds: projectFeed(source, source.nativeProjects).map((w) => w.workspaceId) };
    },
    insertSessionBefore: groupMutation,
    archiveSession: routed(async (r) => {
      const row = source.rows.get(r.sessionId)?.row;
      if (!row) return unsupported();
      await source.call('sessionAction', { key: row.id, action: 'archive' });
      return { archivedSessionIds: [...ctx.workspaceRegistry.archivedSessionIds, r.sessionId] };
    }),
  };
  ctx.provide('agentConnect', {
    changes: {
      summary: (id, seq) =>
        id.startsWith(prefix) ? source.git.at(id, seq)?.summary : ctx.workspaceChanges.summary(id, seq),
      diff: async (id, seq, index, signal) =>
        id.startsWith(prefix)
          ? source.git.at(id, seq)?.diffs[index]
          : ctx.workspaceChanges.diff(id, seq, index, signal),
    },
    files: ctx.workspaceFiles,
    session: { native: ctx.sessionController, routes },
    workspace: { native: ctx.workspaceController, routes: workspaceRoutes },
  });
  ctx.effect(() => () => source.close());
}
