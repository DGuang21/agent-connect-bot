export const views = [
  { mode: 'agents', label: '按 Agent' },
  { mode: 'projects', label: '按项目' },
  { mode: 'devices', label: '按设备' },
];
const supported = mode => views.some(view => view.mode === mode);

export class SidebarPreferences {
  state = { mode: 'agents' };
  queue = Promise.resolve();
  constructor(storage) {
    // Older versions also saved named groups here. Read the mode only.
    this.ready = storage.backend.get('json').kv
      .open({ name: 'agent_connect_groups', version: 1, tables: [], hasGlobal: true })
      .then(async unit => {
        this.unit = unit;
        const { global } = await unit.loadAll();
        if (supported(global?.mode)) this.state = { mode: global.mode };
      });
  }
  select(mode) {
    if (!supported(mode)) throw Error('未知侧栏视图');
    const result = this.queue.then(async () => {
      await this.ready;
      if (mode === this.state.mode) return;
      await this.unit.setGlobal({ mode });
      this.state = { mode };
    });
    this.queue = result.catch(() => {});
    return result;
  }
  async close() {
    await this.queue;
    await this.ready;
    await this.unit.close();
  }
}
