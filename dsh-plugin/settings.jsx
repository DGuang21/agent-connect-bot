import { registerSidebar } from './sidebar.jsx';
import { NATIVE_LIST, registerAgentSidebar } from './agent-sidebar.jsx';
import { brandIcon, shortDevice } from './brand.mjs';
import React, { useEffect, useState, useRef, useSyncExternalStore } from 'react';
import {
  Button,
  IconEllipsisOutlineRegular,
  IconLinkOutlineRegular,
  IconGaugeOutlineRegular,
  IconDataOutlineRegular,
  IconRefreshOutlineRegular,
  IconAgentPresetOutlineRegular,
  IconChevronRightOutlineRegular,
  IconFolderCloseRegular,
  IconGlobeOutlineRegular,
  IconLayersOutlineRegular,
  IconPlusOutlineRegular,
  Input,
  Menu,
  Modal,
  SegmentedControl,
  Switch,
} from '@deepseek-ai/dsh-client-ui-primitives';

const names = {
  kimi: 'Kimi Code',
  codex: 'Codex',
  'codex-local': 'Codex',
  claude: 'Claude Code',
  qoder: 'Qoder',
  'qoder-web': 'Qoder',
  deepseek: 'DSH',
};
const modes = [
  { value: 'groups', label: '自定义优先' },
  { value: 'projects', label: '按项目' },
  { value: 'devices', label: '按设备' },
];
const btn = { variant: 'outline', size: 'sm' };
async function rpc(name, input = {}, signal) {
  const res = await fetch('/api/agent-connect/' + name, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(input),
    signal,
  });
  if (!res.ok) throw Error('请求失败（' + res.status + '）');
  const result = await res.json();
  if (!result.ok) throw Error(result.error.message);
  return result.value;
}
function useRequest(endpoint, params, poll) {
  const [data, setData] = useState(null),
    [error, setError] = useState(''),
    [busy, setBusy] = useState(false);
  const life = useRef(),
    serial = useRef(0);
  const key = JSON.stringify(params);
  async function load(input = {}) {
    const signal = life.current?.signal,
      seq = ++serial.current;
    setBusy(true);
    try {
      const value = await rpc(endpoint, { ...params, ...input }, signal);
      if (!signal?.aborted && seq === serial.current) {
        setData(value);
        setError('');
      }
      return value;
    } catch (e) {
      if (!signal?.aborted && seq === serial.current) setError(e.message);
    } finally {
      if (!signal?.aborted && seq === serial.current) setBusy(false);
    }
  }
  useEffect(() => {
    const c = new AbortController();
    life.current = c;
    setData(null);
    void load();
    return () => c.abort();
  }, [endpoint, key]);
  useEffect(() => {
    if (!poll?.(data) || busy || error) return;
    const t = setTimeout(() => void load(), 2500);
    return () => clearTimeout(t);
  }, [data, busy, error]);
  return { data, busy, error, load };
}
function Status({ error, busy, data }) {
  return error ? (
    <p className="ac-alert" role="alert">
      {error}
    </p>
  ) : busy && !data ? (
    <p className="ac-muted ac-note" role="status">
      正在读取…
    </p>
  ) : null;
}
function PageHead({ title, action }) {
  return (
    <header className="ac-page-head">
      <h2>{title}</h2>
      {action}
    </header>
  );
}
function Refresh({ busy, onClick, label }) {
  return (
    <Button
      variant="ghost"
      size="sm"
      disabled={busy}
      aria-label={label}
      title={label}
      onClick={onClick}
      icon={<IconRefreshOutlineRegular size={15} />}
    >
      刷新
    </Button>
  );
}
function Group({ title, action, children, list = false }) {
  return (
    <section className="ac-group">
      <div className="ac-group-head">
        <h3>{title}</h3>
        {action}
      </div>
      {list ? <div className="ac-card ac-list">{children}</div> : children}
    </section>
  );
}
function Line({ icon: Icon, image, title, detail, children }) {
  return (
    <div className="ac-line">
      {(image || Icon) && (
        <span className="ac-line-icon" aria-hidden="true">
          {image ? <img className="ac-line-mark" src={image} alt="" /> : <Icon size={16} />}
        </span>
      )}
      <div className="ac-main">
        <div className="ac-name">{title}</div>
        {detail && <div className="ac-muted">{detail}</div>}
      </div>
      {children}
    </div>
  );
}
function Indicator({ tone, children }) {
  return (
    <span className="ac-indicator" data-tone={tone}>
      {children}
    </span>
  );
}
const fmt = (n) => Number(n).toLocaleString(undefined, { maximumFractionDigits: 2 });
function Track({ percent }) {
  return (
    <div className="ac-track" aria-hidden="true">
      <span style={{ width: Math.min(100, Math.max(0, percent || 0)) + '%' }} />
    </div>
  );
}
function Fold({ title, count, children }) {
  return (
    <details className="ac-fold">
      <summary>
        <span className="ac-fold-label">
          <IconChevronRightOutlineRegular size={13} className="ac-fold-chevron" aria-hidden="true" />
          {title}
        </span>
        <span className="ac-count">{count}</span>
      </summary>
      <div className="ac-card ac-list">{children}</div>
    </details>
  );
}
function Quota() {
  const q = useRequest('quota', {}),
    refreshed = useRef(false);
  useEffect(() => {
    if (q.data && !refreshed.current && q.data.rows.some((r) => !r.updatedAt)) {
      refreshed.current = true;
      void q.load({ refresh: true });
    }
  }, [q.data]);
  const rows = q.data?.rows || [];
  const hasData = (r) => r.windows.length > 0 || r.balances.length > 0;
  const reported = rows.filter(hasData),
    missing = rows.filter((r) => !hasData(r));
  const unavailableRows = missing.map((r) => (
    <Line key={r.id} title={r.accountName || r.deviceName} detail={r.error || r.note || '尚无额度数据'}>
      <span className="ac-caption">{names[r.provider] || r.provider}</span>
    </Line>
  ));
  return (
    <section className="ac-panel">
      <PageHead
        title="账号额度"
        action={<Refresh label="刷新额度" busy={q.busy} onClick={() => q.load({ refresh: true })} />}
      />
      <Status {...q} />
      {q.data && !rows.length && <p className="ac-empty">连接 Agent 后可查看账号额度。</p>}
      {reported.length > 0 && (
        <div className="ac-stack">
          {reported.map((r) => (
            <section key={r.id} className="ac-card">
              <header className="ac-card-head ac-title-line">
                <span className="ac-line-icon">
                  <IconGaugeOutlineRegular size={17} />
                </span>
                <div className="ac-main">
                  <h3>{names[r.provider] || r.provider}</h3>
                  <div className="ac-muted">{r.accountName || r.deviceName}</div>
                </div>
                {r.plan && <span className="ac-caption">{r.plan}</span>}
              </header>
              <div className="ac-meters">
                {r.windows.map((w) => (
                  <div className="ac-meter" key={w.id}>
                    <div className="ac-meter-head">
                      <span>{w.label}</span>
                      <span className="ac-num">剩余 {fmt(w.remainingPercent)}%</span>
                    </div>
                    <Track percent={w.remainingPercent} />
                    {w.resetsAt && (
                      <div className="ac-caption">
                        {new Date(w.resetsAt).toLocaleString(undefined, {
                          month: 'short',
                          day: 'numeric',
                          hour: '2-digit',
                          minute: '2-digit',
                        })}{' '}
                        重置
                      </div>
                    )}
                  </div>
                ))}
                {r.balances.map((b, i) => (
                  <div className="ac-meter-head" key={i}>
                    <span>{b.label}</span>
                    <span className="ac-num">
                      {b.amount} {b.currency || b.unit}
                    </span>
                  </div>
                ))}
              </div>
              {(r.stale || r.error || r.note || r.source) && (
                <div className="ac-quota-foot ac-caption">
                  {[r.stale && '上次读数', r.error || r.note || r.source].filter(Boolean).join(' · ')}
                </div>
              )}
            </section>
          ))}
        </div>
      )}
      {missing.length > 0 &&
        (reported.length ? (
          <Fold title="暂无额度数据" count={missing.length}>
            {unavailableRows}
          </Fold>
        ) : (
          <Group title="暂无额度数据" list>
            {unavailableRows}
          </Group>
        ))}
    </section>
  );
}
function Usage() {
  const [period, setPeriod] = useState('全部');
  const u = useRequest('usage', { period }, (v) => v?.refreshing);
  const d = u.data;
  const periods = ['今天', '7 天', '30 天', '全部'];
  return (
    <section className="ac-panel">
      <PageHead
        title="Token 用量"
        action={
          <Refresh
            label="刷新用量"
            busy={u.busy || d?.refreshing}
            onClick={() => u.load({ refresh: true })}
          />
        }
      />
      <div className="ac-controls">
        <SegmentedControl
          id="ac-token-period"
          label="统计周期"
          value={period}
          options={periods.map((value) => ({ value, label: value }))}
          onChange={setPeriod}
        />
      </div>
      <Status {...u} />
      {d && (
        <>
          <div className="ac-card ac-total">
            <div className="ac-muted">总用量</div>
            <div className="ac-total-value">
              <strong className="ac-num">{fmt(d.total)}</strong>
              <span className="ac-muted">Token</span>
            </div>
            <dl>
              {[
                ['输入', d.input],
                ['输出', d.output],
                ['缓存输入', d.cached],
              ].map(([label, n]) => (
                <div key={label}>
                  <dt className="ac-caption">{label}</dt>
                  <dd className="ac-num">{fmt(n)}</dd>
                </div>
              ))}
            </dl>
          </div>
          {d.agents.length > 0 ? (
            <Group title="按 Agent 统计">
              <div>
                {[...d.agents]
                  .sort((a, b) => b.total - a.total)
                  .map((a, i) => (
                    <div className="ac-rank" key={a.name + i}>
                      <div className="ac-meter-head">
                        <span>{a.name}</span>
                        <span className="ac-num">{fmt(a.total)}</span>
                      </div>
                      <Track percent={d.total ? (a.total / d.total) * 100 : 0} />
                    </div>
                  ))}
              </div>
            </Group>
          ) : (
            <p className="ac-empty">这个时间段还没有用量记录。</p>
          )}
          {d.notice && <p className="ac-caption ac-note">{d.notice}</p>}
          {d.refreshing && (
            <p className="ac-caption ac-note" role="status">
              正在同步远端摘要…
            </p>
          )}
        </>
      )}
    </section>
  );
}

const connectionTabs = [
  { value: 'devices', label: '设备' },
  { value: 'accounts', label: '账号' },
  { value: 'local', label: '本机 Agent' },
];
function Connections() {
  const c = useRequest('connections', {}, () => true);
  const [tab, setTab] = useState('devices'),
    [adding, setAdding] = useState(false),
    [method, setMethod] = useState('pair');
  const [code, setCode] = useState(''),
    [url, setURL] = useState('');
  const submit = async (e) => {
    e.preventDefault();
    const value = (method === 'pair' ? code : url).trim();
    if (!value || c.busy) return;
    if (await c.load({ action: method, code: value })) {
      if (method === 'pair') setCode('');
      else setURL('');
      setAdding(false);
    }
  };
  const data = c.data,
    devices = data?.devices || [];
  // Local Agents that are switched off live in the "本机 Agent" tab, not in the device list.
  const local = data?.local || {},
    seen = new Set();
  const listed = devices.filter((d) => {
    if (d.local && local[d.provider] === false) return false;
    const key = [d.provider, d.name, d.access, d.status].join('\n');
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
  const ready = listed.filter((d) => d.access === 'ready' && d.status === 'online');
  const offline = listed.filter((d) => d.access === 'ready' && d.status !== 'online');
  const discovered = listed.filter((d) => d.access !== 'ready');
  const deviceRows = (items) =>
    items.map((d, i) => {
      const online = d.access === 'ready' && d.status === 'online';
      const status =
        d.access === 'pairing-required'
          ? '待配对'
          : d.access !== 'ready'
            ? '待核验'
            : online
              ? '在线'
              : '离线';
      return (
        <Line
          key={d.provider + '-' + d.name + '-' + i}
          icon={d.local ? IconAgentPresetOutlineRegular : IconGlobeOutlineRegular}
          image={brandIcon(d.provider)}
          title={d.name}
          detail={(names[d.provider] || d.provider) + ' · ' + (d.local ? '本机' : '远程')}
        >
          <Indicator tone={online ? 'on' : d.access !== 'ready' ? 'wait' : ''}>{status}</Indicator>
        </Line>
      );
    });
  return (
    <section className="ac-panel">
      <PageHead
        title="Agent 连接"
        action={<Refresh label="刷新设备" busy={c.busy} onClick={() => c.load({ action: 'refresh' })} />}
      />
      <div className="ac-controls">
        <SegmentedControl
          id="ac-connections-tab"
          label="连接类型"
          value={tab}
          options={connectionTabs}
          onChange={setTab}
        />
      </div>
      <Status {...c} />
      {data && tab === 'devices' && (
        <>
          <Group
            title="已配对设备"
            action={
              <Button
                variant="ghost"
                size="sm"
                aria-expanded={adding}
                icon={<IconPlusOutlineRegular size={14} />}
                onClick={() => setAdding(!adding)}
              >
                接入设备
              </Button>
            }
          >
            {adding && (
              <form className="ac-card ac-form" onSubmit={submit}>
                <div className="ac-controls">
                  <SegmentedControl
                    id="ac-connection-method"
                    label="接入方式"
                    value={method}
                    options={[
                      { value: 'pair', label: 'Codex 配对' },
                      { value: 'remote', label: 'DSH 登录链接' },
                    ]}
                    onChange={setMethod}
                  />
                </div>
                <div className="ac-form-line">
                  <Input
                    key={method}
                    autoFocus
                    aria-label={method === 'pair' ? 'Codex 配对码' : 'DSH 登录链接'}
                    placeholder={method === 'pair' ? '输入 Codex 配对码' : '粘贴 DSH 登录链接'}
                    type={method === 'pair' ? 'text' : 'password'}
                    autoComplete="off"
                    value={method === 'pair' ? code : url}
                    onChange={(e) => (method === 'pair' ? setCode : setURL)(e.target.value)}
                  />
                  <Button
                    type="submit"
                    variant="primary"
                    size="sm"
                    disabled={c.busy || !(method === 'pair' ? code : url).trim()}
                  >
                    {method === 'pair' ? '配对设备' : '接入 DSH'}
                  </Button>
                </div>
                {method === 'pair' && (
                  <div>
                    <Button
                      type="button"
                      variant="ghost"
                      size="sm"
                      disabled={c.busy}
                      onClick={() => c.load({ action: 'verify' })}
                    >
                      验证控制端
                    </Button>
                  </div>
                )}
              </form>
            )}
            <div className="ac-card ac-list">
              {ready.length ? (
                deviceRows(ready)
              ) : (
                <p className="ac-empty">{offline.length ? '已配对的设备都不在线' : '暂无已配对设备'}</p>
              )}
            </div>
          </Group>
          {offline.length > 0 && (
            <Fold title="离线设备" count={offline.length}>
              {deviceRows(offline)}
            </Fold>
          )}
          {discovered.length > 0 && (
            <Fold title="待配对或核验的设备" count={discovered.length}>
              {deviceRows(discovered)}
            </Fold>
          )}
        </>
      )}
      {data && tab === 'accounts' && (
        <>
          <Group title="Agent 账号" list>
            {['kimi', 'codex', 'qoder-web'].map((id) => {
              const connected = data.accounts.find((a) => a.id === id)?.connected;
              return (
                <Line key={id} image={brandIcon(id)} title={names[id]}>
                  <Indicator tone={connected ? 'on' : ''}>{connected ? '已连接' : '待登录'}</Indicator>
                  <Button
                    {...btn}
                    disabled={c.busy}
                    onClick={() => c.load({ action: 'login', provider: id })}
                  >
                    {connected ? '重新授权' : '授权登录'}
                  </Button>
                </Line>
              );
            })}
          </Group>
          <div className="ac-card ac-list">
            <Line title="本机 Codex 账号" detail="使用这台 Mac 上已登录的 Codex 账号。">
              <Button {...btn} disabled={c.busy} onClick={() => c.load({ action: 'desktopLogin' })}>
                使用本机账号
              </Button>
            </Line>
          </div>
        </>
      )}
      {data?.login && !data.login.complete && (
        <div className="ac-actions" role="status">
          <span className="ac-muted">
            {data.login.error || '请在授权页完成登录 ' + (data.login.code || '')}
          </span>
          <Button variant="ghost" size="sm" onClick={() => c.load({ action: 'cancelLogin' })}>
            取消授权
          </Button>
        </div>
      )}
      {data && tab === 'local' && (
        <Group title="本机 Agent" list>
          {Object.entries(data.local).map(([id, enabled]) => (
            <Line key={id} title={names[id] || id}>
              <Switch
                checked={enabled}
                label={names[id] || id}
                disabled={c.busy}
                onChange={() => c.load({ action: 'local', provider: id, enabled: !enabled })}
              />
            </Line>
          ))}
          {!Object.keys(data.local).length && <p className="ac-empty">本机尚未发现可用的 Agent。</p>}
        </Group>
      )}
    </section>
  );
}
function useGroups(store) {
  return useSyncExternalStore(store.subscribe, store.getSnapshot);
}
function GroupEditor({ store, edit, target, onClose }) {
  const state = useGroups(store),
    g = state?.groups.find((g) => g.id === target?.id);
  const [name, setName] = useState(''),
    [error, setError] = useState(''),
    [busy, setBusy] = useState(false);
  useEffect(() => {
    setName(g?.name || '');
    setError('');
  }, [target, g?.name]);
  async function save() {
    setBusy(true);
    try {
      await edit(
        target.kind === 'delete'
          ? { action: 'delete', id: g.id }
          : {
              action: g ? 'rename' : 'create',
              id: g?.id,
              name,
              ...(target.sessionId && { sessionId: target.sessionId }),
            },
      );
      onClose();
    } catch (e) {
      setError(e.message);
    } finally {
      setBusy(false);
    }
  }
  if (!target) return null;
  const del = target.kind === 'delete';
  return (
    <Modal
      open
      title={del ? '移除分组' : g ? '重命名分组' : '新建对话分组'}
      closeLabel="关闭"
      onClose={onClose}
      footer={
        <>
          <Button {...btn} onClick={onClose}>
            取消
          </Button>
          <Button variant="primary" disabled={busy || (!del && !name.trim())} onClick={save}>
            {del ? '移除分组' : '保存'}
          </Button>
        </>
      }
    >
      {del ? (
        <p>移除「{g?.name}」后，会话将回到设备分组。</p>
      ) : (
        <label>
          分组名称　
          <Input
            autoFocus
            maxLength={60}
            value={name}
            onChange={(e) => setName(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && !e.nativeEvent.isComposing && !busy && name.trim()) void save();
            }}
          />
        </label>
      )}
      {error && <p role="alert">{error}</p>}
    </Modal>
  );
}
function Groups({ store, edit, open, dialog = false }) {
  const state = useGroups(store),
    [error, setError] = useState(''),
    [menuId, setMenuId] = useState();
  const act = async (v) => {
    try {
      await edit(v);
      setError('');
    } catch (e) {
      setError(e.message);
    }
  };
  return (
    <section className="ac-panel">
      {!dialog && <PageHead title="对话分组" />}
      <Group title="列表显示">
        <div className="ac-controls">
          <SegmentedControl
            id={dialog ? 'ac-dialog-list-mode' : 'ac-list-mode'}
            label="列表显示"
            value={state?.mode ?? 'groups'}
            options={modes}
            onChange={(mode) => act({ action: 'mode', mode })}
          />
        </div>
      </Group>
      {error && (
        <p className="ac-alert" role="alert">
          {error}
        </p>
      )}
      <Group
        title="自定义分组"
        action={
          <Button
            variant="ghost"
            size="sm"
            icon={<IconPlusOutlineRegular size={14} />}
            onClick={() => open({ kind: 'create' })}
          >
            新建分组
          </Button>
        }
        list
      >
        {state?.groups.map((g, i) => (
          <Line key={g.id} icon={IconFolderCloseRegular} title={g.name} detail={g.members.length + ' 个会话'}>
            <Menu
              open={menuId === g.id}
              onClose={() => setMenuId(undefined)}
              align="end"
              dense
              portal
              anchor={
                <Button
                  variant="ghost"
                  size="sm"
                  aria-label={g.name + '的操作'}
                  onClick={() => setMenuId(menuId === g.id ? undefined : g.id)}
                >
                  <IconEllipsisOutlineRegular size={16} />
                </Button>
              }
              items={[
                { id: 'rename', label: '重命名' },
                { id: 'up', label: '上移', disabled: i === 0 },
                { id: 'down', label: '下移', disabled: i === state.groups.length - 1 },
                { type: 'separator', id: 'actions' },
                { id: 'delete', label: '移除分组', danger: true },
              ]}
              onSelect={(kind) => {
                setMenuId(undefined);
                if (kind === 'up' || kind === 'down') {
                  const before = state.groups[i + (kind === 'up' ? -1 : 2)]?.id;
                  void act({ action: 'move', id: g.id, before });
                } else open({ kind, id: g.id });
              }}
            />
          </Line>
        ))}
        {state && !state.groups.length && (
          <Line
            icon={IconFolderCloseRegular}
            title="还没有自定义分组"
            detail="新建分组后，在会话菜单中选择「移到分组」。"
          />
        )}
      </Group>
    </section>
  );
}
export function registerDesktopSettings(ctx, storeFactory, extend) {
  const state = storeFactory(null),
    editor = storeFactory(null);
  let generation = 0;
  async function refresh() {
    const n = ++generation;
    const next = await rpc('groups');
    if (n === generation) state.set(next);
  }
  function grouped() {
    const view = ctx.slots.entriesOfSlot('sidebar.workspaces').find((e) => e.store)?.store;
    view?.create?.().actions.setGroupBy('workspace');
  }
  async function edit(input) {
    const n = ++generation;
    const next = await rpc('groups', input);
    if (n === generation) state.set(next);
    grouped();
  }
  void refresh().catch(() => {});
  ctx.on('connection/reset', () => void refresh().catch(() => {}));
  registerSidebar(ctx, extend, rpc);
  registerAgentSidebar(ctx);
  // Session rows follow cove: an idle row leads with its Agent's mark (DSH keeps
  // its own status dot while a turn runs or waits), and trails the device it runs on.
  ctx.slots.inject('sidebar.session.row.leading', () =>
    ctx.slots.register(
      { name: 'sidebar.session.row.leading', id: 'agent-connect-agent', order: 5 },
      ({ sessionId, useSessions }) => {
        const origin = useSessions((s) => s.byId[sessionId]?.projectionValues?.agentConnectOrigin);
        const icon = origin && brandIcon(origin.provider || origin.agent);
        if (!icon) return null;
        return <img className="ac-row-agent" src={icon} alt="" aria-hidden="true" draggable={false} />;
      },
    ),
  );
  ctx.slots.inject('sidebar.session.row.trailing', () =>
    ctx.slots.register(
      { name: 'sidebar.session.row.trailing', id: 'agent-connect-origin', order: 5 },
      ({ sessionId, useSessions }) => {
        const origin = useSessions((s) => s.byId[sessionId]?.projectionValues?.agentConnectOrigin);
        const mode = useGroups(state)?.mode;
        if (!origin || origin.local || mode === 'devices') return null;
        const device = shortDevice(origin.device);
        return (
          <span className="ac-row-device" title={'远程 · ' + origin.agent + ' · ' + origin.device}>
            {device}
          </span>
        );
      },
    ),
  );
  ctx.slots.inject('sidebar.session.row.hover', () =>
    ctx.slots.register(
      { name: 'sidebar.session.row.hover', id: 'agent-connect-source' },
      ({ sessionId, useSessions }) => {
        const origin = useSessions((s) => s.byId[sessionId]?.projectionValues?.agentConnectOrigin);
        if (!origin && sessionId.startsWith('agent-connect-')) return null;
        const location = origin && !origin.local ? '远程 · ' + origin.device : '本机';
        return (
          <div style={{ color: 'var(--dsw-alias-hovercard-label-secondary)', overflowWrap: 'anywhere' }}>
            {location} · {origin?.agent || 'DSH'}
          </div>
        );
      },
    ),
  );
  ctx.slots.inject('contextMenu.icon', () =>
    ctx.slots.register({ name: 'contextMenu.icon', key: 'agent-connect.groups' }, IconLayersOutlineRegular),
  );
  const manage = () => editor.set({ kind: 'manage' });
  ctx.effect(() =>
    ctx.contextMenus.register({
      id: 'agent-connect.workspace-groups',
      target: 'workspace',
      order: 40,
      observe: () => [state],
      resolve: () => [
        {
          id: 'view',
          label: '对话分组',
          icon: { key: 'agent-connect.groups' },
          children: [
            ...modes.map(({ value, label }) => ({
              id: value,
              label: (state.getSnapshot()?.mode === value ? '✓ ' : '') + label,
              run: () => edit({ action: 'mode', mode: value }),
            })),
            { id: 'manage', label: '管理分组…', separatorBefore: true, run: manage },
            {
              id: 'list',
              label: localStorage.getItem(NATIVE_LIST) === '1' ? '改用 Agent Connect 列表' : '改用 DSH 原生列表',
              separatorBefore: true,
              run: () => {
                if (localStorage.getItem(NATIVE_LIST) === '1') localStorage.removeItem(NATIVE_LIST);
                else localStorage.setItem(NATIVE_LIST, '1');
                location.reload();
              },
            },
          ],
        },
      ],
    }),
  );
  const groupProps = {
    store: state,
    edit,
    open: (target) => editor.set({ ...target, fromManager: editor.getSnapshot()?.kind === 'manage' }),
  };
  ctx.slots.inject('shell.overlay', () =>
    ctx.slots.register({ name: 'shell.overlay', id: 'agent-connect-group-editor' }, () => {
      const target = useGroups(editor);
      if (target?.kind === 'manage')
        return (
          <Modal open title="对话分组" closeLabel="关闭" onClose={() => editor.set(null)}>
            <Groups {...groupProps} dialog />
          </Modal>
        );
      return (
        <GroupEditor
          store={state}
          edit={edit}
          target={target}
          onClose={() => (target?.fromManager ? manage() : editor.set(null))}
        />
      );
    }),
  );
  ctx.effect(() =>
    ctx.contextMenus.register({
      id: 'agent-connect.group',
      target: 'session',
      order: 35,
      observe: () => [state],
      resolve: ({ sessionId }) => {
        const groups = state.getSnapshot()?.groups || [];
        return [
          {
            id: 'assign',
            label: '移到分组',
            icon: { key: 'agent-connect.groups' },
            children: [
              ...groups.map((g) => ({
                id: g.id,
                label: (g.members.includes(sessionId) ? '✓ ' : '') + g.name,
                run: () => edit({ action: 'assign', id: g.id, sessionId }),
              })),
              { id: 'none', label: '回到设备分组', run: () => edit({ action: 'assign', sessionId }) },
              { id: 'new', label: '新建分组…', run: () => editor.set({ kind: 'create', sessionId }) },
              { id: 'manage', label: '管理分组…', separatorBefore: true, run: manage },
            ],
          },
        ];
      },
    }),
  );
  const pages = [
    ['connections', 'Agent 连接', Connections, IconLinkOutlineRegular],
    ['quota', '账号额度', Quota, IconGaugeOutlineRegular],
    ['usage', 'Token 用量', Usage, IconDataOutlineRegular],
    ['groups', '对话分组', Groups, IconLayersOutlineRegular],
  ];
  for (const [index, [id, label, Page, Icon]] of pages.entries()) {
    ctx.slots.inject('settings.section.icon', () =>
      ctx.slots.register({ name: 'settings.section.icon', id: 'agent-connect-' + id }, ({ size }) => (
        <Icon size={size} />
      )),
    );
    ctx.slots.inject('settings.section', () =>
      ctx.slots.register(
        {
          name: 'settings.section',
          id: 'agent-connect-' + id,
          label: () => label,
          order: 35 + index,
          inject: () => groupProps,
        },
        Page,
      ),
    );
  }
}
