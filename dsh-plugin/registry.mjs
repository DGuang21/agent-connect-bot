// The native gateway starts before the controllers. Its schema view must only
// depend on the native registry, so desktop startup never waits for a session.
const lookup = 'agentConnectForgeSession';

export function forgeRegistry(original) {
  const local = original.local;
  const lookups = original.lookups;
  return {
    local: {
      ...local,
      get(key) {
        const d = local.get(key);
        if (d?.namespace !== 'forgePanel' || !d.parameters.some((p) => p.lookup === 'session')) return d;
        return {
          ...d,
          service: 'agentConnectForgePanel',
          parameters: d.parameters.map((p) => (p.lookup === 'session' ? { ...p, lookup } : p)),
        };
      },
    },
    lookups: {
      ...lookups,
      get(key) {
        if (key !== lookup) return lookups.get(key);
        const session = lookups.get('session');
        if (!session) return undefined;
        return {
          ...session,
          resolve: (id) =>
            typeof id === 'string' && id.startsWith('agent-connect-') ? id : session.resolve(id),
        };
      },
    },
    contexts: original.contexts,
    resources: original.resources,
  };
}

export const reusable = true;
export function apply(ctx, config) {
  if (config?.gateway) {
    ctx.inject(['agentConnectForgeTypes'], (c) => {
      c.provide('typert', c.agentConnectForgeTypes);
    });
  } else {
    ctx.inject(['typert'], (c) => {
      c.provide('agentConnectForgeTypes', forgeRegistry(c.typert));
    });
  }
}
