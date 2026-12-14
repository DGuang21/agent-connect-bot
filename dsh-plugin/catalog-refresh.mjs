// A refresh reads the host's complete, access-filtered catalog. DSH coalesces
// in-flight reads, so a change during a pull needs one trailing refresh.
export function watchCatalog(ctx) {
  let timer, pulling = false, dirty = false, closed = false;
  const schedule = () => {
    if (closed || typeof ctx.sessions.refresh !== 'function') return;
    dirty = true;
    if (pulling || timer) return;
    timer = setTimeout(async () => {
      timer = undefined;
      dirty = false;
      pulling = true;
      try {
        const pending = ctx.sessions.list.getSnapshot().phase === 'pending';
        await ctx.sessions.refresh();
        if (pending && !closed) await ctx.sessions.refresh();
      } catch (error) {
        if (!closed) console.warn('Agent Connect: failed to refresh sessions', error);
      } finally {
        pulling = false;
        if (dirty) schedule();
      }
    }, 32);
  };
  ctx.remote.$on('api-session/added', s => {
    if (s.sessionId.startsWith('agent-connect-') && s.projections?.values?.agentConnectBatch) schedule();
  });
  ctx.remote.$on('api-session/removed', id => {
    if (id.startsWith('agent-connect-')) schedule();
  });
  ctx.effect(() => () => {
    closed = true;
    clearTimeout(timer);
  });
}
