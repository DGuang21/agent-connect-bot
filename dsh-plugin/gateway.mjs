// Expose the same typed endpoint in the Web gateway's Cordis realm. The host
// controller still owns every DSH operation outside the plugin's session IDs.
export const inject = ['agentConnect'];
function install(ctx, namespace, { native, routes }) {
  const serviceKey = namespace + 'Controller';
  const endpoint = Object.create(Object.getPrototypeOf(native));
  Object.defineProperty(endpoint, 'typertRemote', {
    value: Object.freeze({ service: endpoint, serviceKey, namespace }),
  });
  for (const method of Object.getOwnPropertyNames(Object.getPrototypeOf(native))) {
    if (method === 'constructor' || typeof native[method] !== 'function') continue;
    const original = (...args) => native[method](...args);
    Object.defineProperty(endpoint, method, {
      value: routes[method] ? (...args) => routes[method](original, ...args) : original,
    });
  }
  ctx.provide(serviceKey, endpoint);
}

export function apply(ctx) {
  ctx.provide('workspaceChanges', ctx.agentConnect.changes);
  const originalFiles = ctx.agentConnect.files;
  ctx.provide(
    'workspaceFiles',
    new Proxy(
      {},
      {
        get(_, key) {
          const value = originalFiles[key];
          if (key === 'stat')
            return (scope, ...args) => {
              if (scope?.sessionId?.startsWith('agent-connect-')) throw Error('远端文件不能使用本机路径打开');
              return originalFiles.stat(scope, ...args);
            };
          return typeof value === 'function' ? value.bind(originalFiles) : value;
        },
      },
    ),
  );
  for (const name of ['session', 'workspace']) install(ctx, name, ctx.agentConnect[name]);
}
