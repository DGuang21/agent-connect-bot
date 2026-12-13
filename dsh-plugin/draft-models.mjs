// The host's ModelSelect and /model both keep their original directory store
// for the lifetime of the blank session. Route that same store to the selected
// Agent's device options, without applying a remote model to the DSH session.
const names = { none: '关闭', minimal: '最低', low: '低', medium: '中', high: '高', xhigh: '超高', max: '最高' };
const defaultId = '__agent_default__';

export function catalogModels(models) {
  return models.map(m => ({
    id: m.id, name: m.name || m.id,
    ...(m.efforts?.length && { reasoning: {
      efforts: m.efforts.map(id => ({ id, name: names[id] || id })),
      defaultEffort: m.defaultEffort || m.efforts[0],
    } }),
  }));
}

export function draftDirectory(local, draft) {
  let cached, previous, previousCatalog;
  function read() {
    const value = draft.get();
    if (!value.deviceId) return local.store.getSnapshot();
    const catalog = draft.catalog;
    if (previous === value && previousCatalog === catalog) return cached;
    previous = value;
    previousCatalog = catalog;
    const { choices, agent, error } = catalog?.id === value.deviceId ? catalog : {};
    const provider = 'agent-connect/' + value.deviceId;
    const models = catalogModels(choices?.models || []);
    const fallback = choices?.defaults;
    const known = models.some(m => m.id === fallback?.model);
    if (choices && !known) models.unshift({ id: defaultId, name: '默认模型' });
    const model = value.model || (known ? fallback.model : defaultId);
    const picked = models.find(m => m.id === model);
    const effort = value.effort || (model === fallback?.model && fallback?.effort) || picked?.reasoning?.defaultEffort;
    return cached = {
      current: choices ? { provider, model, ...(effort && { reasoningEffort: effort }) } : null,
      groups: choices ? [{ id: provider, name: agent, models }] : [],
      routable: choices ? !!picked : null, failures: [], pending: null,
      status: error ? 'error' : choices ? 'ready' : 'loading', error: error || null,
    };
  }
  return {
    store: {
      getSnapshot: read,
      subscribe(fn) {
        const stopLocal = local.store.subscribe(() => { if (!draft.get().deviceId) fn(); });
        const stopDraft = draft.subscribe(fn);
        return () => { stopDraft(); stopLocal(); };
      },
    },
    load: () => draft.get().deviceId ? Promise.resolve() : local.load(),
    async select(selection) {
      const value = draft.get();
      const remote = selection.provider?.startsWith('agent-connect/');
      if (!value.deviceId && !remote) return local.select(selection);
      const group = value.deviceId && read().groups.find(g => g.id === selection.provider);
      const chosen = group?.models.find(m => m.id === selection.model);
      if (!value.deviceId || value.sending || !chosen ||
          (selection.reasoningEffort && !chosen.reasoning?.efforts.some(e => e.id === selection.reasoningEffort))) {
        return { ok: false, error: { code: 'agent-connect/unavailable', message: '选择已失效，请重新选择模型' } };
      }
      draft.select({ ...value, model: chosen.id === defaultId ? undefined : chosen.id, effort: selection.reasoningEffort });
      return { ok: true, value: undefined };
    },
  };
}
