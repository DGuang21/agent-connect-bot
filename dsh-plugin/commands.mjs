const help = [
  '/connect devices　查看账号和设备',
  '/connect login codex|kimi|qoder　登录账号',
  '/connect desktop　使用本机 Codex 账号',
  '/connect verify　验证控制端',
  '/connect pair <配对码或链接>　配对 Codex 主机',
  '/connect remote <DSH 登录链接>　接入其他 DSH',
  '/connect enable|disable <本机 Agent ID>',
  '/connect new <设备编号> <项目绝对路径>　新建会话',
  '/connect more　加载更多历史会话',
].join('\n');

export function registerCommands(ctx, source) {
  ctx.commands.register({
    name: 'connect',
    description: '连接 Agent、配对设备和创建远程会话',
    recordInput: false,
    input: { hint: 'devices | login | verify | pair | new' },
    async handler({ rawInput }) {
      const [verb, ...args] = rawInput.trim().split(/\s+/);
      const ok = (text) => ({ kind: 'success', text });
      try {
        if (!verb || verb === 'help') return ok(help);
        await source.start();
        const { devices, accounts } = source.index;
        const value = args.join(' ');
        switch (verb) {
          case 'devices':
            return ok(
              [
                ...accounts.map((a) => a.id + ' · ' + (a.connected ? '已登录' : '待登录')),
                ...devices.map(
                  (d) =>
                    source.deviceCode(d.id) +
                    ' · ' +
                    d.name +
                    ' · ' +
                    d.provider +
                    ' · ' +
                    (d.access === 'ready' ? d.status : '待配对'),
                ),
              ].join('\n') || '尚未发现设备',
            );
          case 'login':
            if (!['codex', 'kimi', 'qoder'].includes(value)) throw Error('请选择登录账号');
            source.login = null;
            await source.call('login', { provider: value === 'qoder' ? 'qoder-web' : value });
            break;
          case 'desktop':
            await source.call('desktopLogin');
            break;
          case 'verify':
            await source.call('verify');
            break;
          case 'pair':
            if (!value) throw Error('请输入目标主机的配对码');
            await source.call('pair', { code: value });
            break;
          case 'remote':
            if (!value) throw Error('请提供 DSH 登录链接');
            await source.call('dshRemoteSave', { url: value });
            break;
          case 'enable':
          case 'disable':
            await source.call('localAgent', { id: value, enabled: verb === 'enable' });
            break;
          case 'new': {
            const device = devices.find((d) => source.deviceCode(d.id) === args[0]),
              cwd = args.slice(1).join(' ');
            if (!device || !cwd.startsWith('/'))
              throw Error('用 /connect devices 查设备编号，再输入项目绝对路径');
            await source.call('create', { deviceId: device.id, cwd });
            break;
          }
          case 'more':
            await source.call('more');
            break;
          case 'refresh':
            await source.call('refresh');
            break;
          case 'cancel':
            await source.call('cancelLogin');
            break;
          default:
            return { kind: 'error', text: help };
        }
        if (verb === 'login' && source.login?.error) throw Error(source.login.error);
        return ok(
          verb === 'login'
            ? '请在宿主 Mac 打开的授权页完成登录。' +
                (source.login?.code ? '设备验证码 ' + source.login.code : '')
            : '已完成',
        );
      } catch (e) {
        return { kind: 'error', text: e.message };
      }
    },
  });
}
