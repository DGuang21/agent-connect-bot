import { createHash } from 'node:crypto';
import { approvalIdentity, validateModel } from './controls.ts';

export function bindDesktop(ctx, source) {
  // Connection raw routes are owner-only. A paired peer cannot submit a decision for the desktop owner.
  for (const operation of ['features', 'upload', 'answer']) {
    ctx.effect(() =>
      ctx.connection.fetch.register({
        path: '/api/agent-connect/' + operation,
        methods: ['POST'],
        requestBody: operation === 'upload' ? 'streaming' : 'buffered',
        async fetch(request) {
          let lease;
          try {
            const url = new URL(request.url),
              id = url.searchParams.get('sessionId');
            await source.start();
            const row = source.rows.get(id)?.row;
            if (!row) throw Error('该会话已移除或设备未配对');
            lease = source.acquire(id);
            await lease.thread.watch;
            const f = await source.call('features', { key: row.id });
            let value;
            switch (operation) {
              case 'features':
                value = describe(source, id, f);
                break;
              case 'upload':
                value = await source.uploads.stage(id, f, request);
                break;
              case 'answer': {
                const input = await request.json(),
                  approval = f.approvals.find((a) => approvalKey(id, a) === input.key);
                if (!approval) throw Error('审批已过期');
                await source.call('answer', {
                  key: row.id,
                  interaction: approval.id,
                  expected: approvalIdentity(approval.request),
                  ...(approval.kind === 'question' && { reply: input.reply, messageId: input.key }),
                  decision: input.decision,
                  scope: input.scope,
                  feedback: input.feedback,
                });
                source.changed(id);
                value = {};
                break;
              }
            }
            return Response.json({ ok: true, value }, { headers: { 'cache-control': 'no-store' } });
          } catch (e) {
            return Response.json(
              { ok: false, error: { code: 'agent-connect/unavailable', message: e.message, details: {} } },
              { headers: { 'cache-control': 'no-store' } },
            );
          } finally {
            lease?.done();
          }
        },
      }),
    );
  }
}
function approvalKey(id, a) {
  return createHash('sha256')
    .update(JSON.stringify([id, a.id, a.kind, approvalIdentity(a.request)]))
    .digest('hex');
}
export function describe(source, id, f) {
  const provider = 'agent-connect/' + f.provider,
    models = f.models.map((m) => ({
      id: m.id,
      name: m.name || m.id,
      ...(m.efforts?.length && {
        reasoning: {
          efforts: m.efforts.map((id) => ({ id, name: id })),
          defaultEffort: m.defaultEffort || m.efforts[0],
        },
      }),
    }));
  const pref = source.selections.get(id);
  const model = models.some((m) => m.id === pref?.model)
    ? pref.model
    : f.model || models[0]?.id || f.provider;
  const effort = pref?.model === model ? pref.reasoningEffort : f.effort;
  const selected = { provider, model, ...(effort && { reasoningEffort: effort }) };
  return {
    selected,
    workspaceDiff: f.online && f.workspaceDiff === true,
    selectable: f.online && !f.readOnly && models.length > 0,
    catalog: {
      default: selected,
      groups: models.length ? [{ id: provider, name: f.provider, models }] : [],
      failures: [],
      routableProviders: models.length ? [provider] : [],
    },
    approvals: f.online && !f.readOnly ? f.approvals.map((a) => ({ ...a, key: approvalKey(id, a) })) : [],
  };
}
export async function selectModel(source, r) {
  const row = source.rows.get(r.sessionId)?.row;
  if (!row) throw Error('找不到会话');
  const f = await source.call('features', { key: row.id });
  if (!f.online || f.readOnly || r.provider !== 'agent-connect/' + f.provider)
    throw Error('模型不属于当前可写会话');
  validateModel(f.models, r.model, r.reasoningEffort);
  const selected = {
    provider: r.provider,
    model: r.model,
    ...(r.reasoningEffort && { reasoningEffort: r.reasoningEffort }),
  };
  source.selections.set(r.sessionId, selected);
  source.changed(r.sessionId);
  return { selected };
}
