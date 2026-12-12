import { rpc, useRequest, Status } from './requests.jsx';
import { registerStudio, Advanced, Trends } from './tools.jsx';
import { registerSidebar } from './sidebar.jsx';
import { registerAgentSidebar, setNativeList, setSidebarPrefs, useSidebarPrefs, usesNativeList } from './agent-sidebar.jsx';
import { groupOptions } from './sidebar-sections.mjs';
import { brandIcon } from './brand.mjs';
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
        title="余额"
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
        (q.busy || !refreshed.current && missing.some((r) => !r.updatedAt) ? (
          <p className="ac-muted ac-note" role="status">正在刷新额度…</p>
        ) : reported.length ? (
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
  const u = useRequest('usage', { period }, (v) => v.refreshing && 2500);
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
            {d.total > d.input + d.output && (
              <p className="ac-caption ac-note">部分来源只提供总量，其中 {fmt(d.total - d.input - d.output)} Token 未区分输入和输出。</p>
            )}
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
          <Trends data={d} refresh={()=>u.load()}/>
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
  const [tab, setTab] = useState('devices'),
    [adding, setAdding] = useState(false),
    [method, setMethod] = useState('pair');
  const c = useRequest('connections', {}, (v) =>
    v.login && !v.login.complete && !v.login.error ? 2500 : tab === 'devices' ? 15000 : 0,
  );
  const [accountId, setAccountId] = useState('');
  const codexAccounts = c.data?.codexAccounts || [];
  const account = codexAccounts.find((a) => a.id === accountId) || (!accountId && codexAccounts.length === 1 ? codexAccounts[0] : undefined);
  const authorizing = c.data?.login && !c.data.login.complete && !c.data.login.error;
  const [code, setCode] = useState(''),
    [url, setURL] = useState('');
  const submit = async (e) => {
    e.preventDefault();
    const value = (method === 'pair' ? code : url).trim();
    if (!value || c.busy || (method === 'pair' && !account?.authorized)) return;
    if (await c.load({ action: method, code: value, accountId: method === 'pair' ? account.id : undefined })) {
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
    const key = d.id || [d.provider, d.name, d.access, d.status].join('\n');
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
          key={d.id || d.provider + '-' + d.name + '-' + i}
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
      {data?.login && !data.login.complete && (
        <div className="ac-actions" role="status">
          <span className="ac-muted">
            {data.login.error || '请在授权页完成登录 ' + (data.login.code || '')}
            {data.login.provider === 'codex' && !data.login.error && (
              <span className="ac-auth-hint">使用其他账号时，可在无痕窗口打开 https://auth.openai.com/codex/device 并输入上方验证码。</span>
            )}
          </span>
          <Button variant="ghost" size="sm" onClick={() => c.load({ action: 'cancelLogin' })}>
            取消授权
          </Button>
        </div>
      )}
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
                {method === 'pair' && (
                  codexAccounts.length ? (
                    <label className="ac-account-choice">
                      Codex 账号
                      <select
                        value={account?.id || ''}
                        disabled={c.busy}
                        onChange={(e) => { setCode(''); setAccountId(e.target.value); }}
                      >
                        <option value="" disabled>选择要配对的账号</option>
                        {codexAccounts.map((a) => (
                          <option key={a.id} value={a.id}>{[a.label, a.email].filter(Boolean).join(' · ')}</option>
                        ))}
                      </select>
                    </label>
                  ) : (
                    <div className="ac-controls">
                      <span className="ac-muted">请先添加 Codex 账号。</span>
                      <Button type="button" {...btn} onClick={() => setTab('accounts')}>前往账号</Button>
                    </div>
                  )
                )}
                {method === 'pair' && account && !account.authorized && (
                  <div className="ac-controls">
                    <span className="ac-muted">首次配对前，请用此账号验证控制端。</span>
                    <Button type="button" {...btn} disabled={c.busy || authorizing}
                      onClick={() => c.load({ action: 'verify', accountId: account.id })}>验证控制端</Button>
                  </div>
                )}
                {(method !== 'pair' || account?.authorized) && (
                  <div className="ac-form-line">
                    <Input
                      key={method}
                      autoFocus
                      aria-label={method === 'pair' ? 'Codex 配对码' : 'DSH 登录链接'}
                      placeholder={method === 'pair' ? '输入这台设备的配对码或链接' : '粘贴 DSH 登录链接'}
                      type={method === 'pair' ? 'text' : 'password'}
                      autoComplete="off"
                      value={method === 'pair' ? code : url}
                      onChange={(e) => (method === 'pair' ? setCode : setURL)(e.target.value)}
                    />
                    <Button type="submit" variant="primary" size="sm"
                      disabled={c.busy || !(method === 'pair' ? code : url).trim()}>
                      {method === 'pair' ? '配对设备' : '接入 DSH'}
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
          <Group
            title="Codex 账号"
            action={
              <Button variant="ghost" size="sm" icon={<IconPlusOutlineRegular size={14} />}
                disabled={c.busy || authorizing} onClick={() => c.load({ action: 'login', provider: 'codex' })}>
                添加账号
              </Button>
            }
            list
          >
            {codexAccounts.map((a) => (
              <Line key={a.id} image={brandIcon('codex')} title={a.email || 'Codex · ' + a.label}
                detail={[a.email && a.label, a.error || (a.authorized ? '控制端已验证' : '待验证控制端')].filter(Boolean).join(' · ')}>
                <Button variant="ghost" size="sm" disabled={c.busy || authorizing}
                  onClick={() => c.load({ action: 'login', provider: 'codex', accountId: a.id })}>
                  重新授权
                </Button>
                {a.authorized ? (
                  <Button {...btn} disabled={c.busy || authorizing} onClick={() => {
                    setAccountId(a.id);
                    setCode('');
                    setMethod('pair');
                    setAdding(true);
                    setTab('devices');
                  }}>配对设备</Button>
                ) : (
                  <Button {...btn} disabled={c.busy || authorizing}
                    onClick={() => c.load({ action: 'verify', accountId: a.id })}>验证控制端</Button>
                )}
              </Line>
            ))}
            <Line title="使用本机账号" detail="导入这台 Mac 上已登录的 Codex 账号，保留其他账号。">
              <Button {...btn} disabled={c.busy || authorizing} onClick={() => c.load({ action: 'desktopLogin' })}>
                导入
              </Button>
            </Line>
          </Group>
          <Group title="其他 Agent" list>
            {['kimi', 'qoder-web'].map((id) => {
              const connected = data.accounts.find((a) => a.id === id)?.connected;
              return (
                <Line key={id} image={brandIcon(id)} title={names[id]}>
                  <Indicator tone={connected ? 'on' : ''}>{connected ? '已连接' : '待登录'}</Indicator>
                  <Button
                    {...btn}
                    disabled={c.busy || authorizing}
                    onClick={() => c.load({ action: 'login', provider: id })}
                  >
                    {connected ? '重新授权' : '授权登录'}
                  </Button>
                </Line>
              );
            })}
          </Group>
        </>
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
        <p>移除「{g?.name}」后，其中的会话会保留，并按当前方式重新分组。</p>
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
  const prefs = useSidebarPrefs(), native = usesNativeList();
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
      <Group title="侧栏" list>
        <Line title="Agent Connect 会话列表" detail="关闭后使用 DSH 原生列表。切换列表会重新载入窗口。">
          <Switch
            checked={!native}
            label="Agent Connect 会话列表"
            onChange={() => setNativeList(!usesNativeList())}
          />
        </Line>
      </Group>
      {!native && (
        <Group title="分组方式">
          <div className="ac-controls">
            <SegmentedControl
              id={dialog ? 'ac-dialog-group-by' : 'ac-group-by'}
              label="分组方式"
              value={prefs.groupBy}
              options={groupOptions}
              onChange={(groupBy) => setSidebarPrefs({ groupBy })}
            />
          </div>
        </Group>
      )}
      {(native || prefs.groupBy === 'project') && (
        <Group title="工作区分组">
          <div className="ac-controls">
            <SegmentedControl
              id={dialog ? 'ac-dialog-list-mode' : 'ac-list-mode'}
              label="工作区分组"
              value={state?.mode ?? 'groups'}
              options={modes}
              onChange={(mode) => act({ action: 'mode', mode })}
            />
          </div>
        </Group>
      )}
      {error && (
        <p className="ac-alert" role="alert">
          {error}
        </p>
      )}
      {((!native && prefs.groupBy !== 'project') || (state && state.mode !== 'groups')) && (
        <p className="ac-muted ac-note">新建分组或移入会话后，侧栏会优先显示自定义分组。</p>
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
const listSwitch = () => ({
  id: 'list',
  label: usesNativeList() ? '改用 Agent Connect 列表' : '改用 DSH 原生列表',
  separatorBefore: true,
  run: () => setNativeList(!usesNativeList()),
});
// DSH 0.2's account launcher has a fixed menu and no item slot. Inspect only
// the portal opened by this launcher, without observing the conversation DOM.
export function registerBalance(ctx,storeFactory) {
  const visible=storeFactory(false);
  ctx.slots.inject('shell.overlay',()=>ctx.slots.register({name:'shell.overlay',id:'agent-connect.balance'},()=>{
    const open=useGroups(visible);
    return open ? <Modal open title="余额" closeLabel="关闭" onClose={()=>visible.set(false)}>
      <div className="ac-balance"><Quota/></div>
    </Modal> : null;
  }));
  ctx.effect(()=>{
    let frame, button;
    const launch=e=>{
      const trigger=e.target.closest?.('button[data-signed-out][aria-haspopup="menu"]');
      if (!trigger || trigger.getAttribute('aria-expanded')==='true') return;
      const before=new Set(document.querySelectorAll('[role="menu"]'));
      let left=6;
      const attach=()=>{
        if (!trigger.isConnected || trigger.getAttribute('aria-expanded')!=='true') return;
        const menu=Array.from(document.querySelectorAll('[role="menu"]')).find(m=>!before.has(m));
        const first=menu?.querySelector('[role="menuitem"]');
        if (!first && --left) {frame=requestAnimationFrame(attach); return;}
        if (!first || menu.querySelector('[data-ac-balance]')) return;
        button=document.createElement('button');
        button.type='button';button.className=first.className;button.setAttribute('role','menuitem');
        button.setAttribute('data-ac-balance','');button.tabIndex=0;
        const icon=document.createElement('span'), label=document.createElement('span');
        icon.textContent='¥'; label.textContent='余额'; button.append(icon,label);
        button.onclick=ev=>{
          ev.preventDefault(); ev.stopPropagation();
          if (trigger.getAttribute('aria-expanded')==='true') trigger.click();
          visible.set(true);
        };
        button.onkeydown=ev=>{ if (['Enter',' '].includes(ev.key)) { ev.stopPropagation();ev.preventDefault();button.click(); } };
        first.after(button);
      };
      cancelAnimationFrame(frame);frame=requestAnimationFrame(attach);
    };
    document.addEventListener('click',launch,true);
    return ()=>{document.removeEventListener('click',launch,true);cancelAnimationFrame(frame);button?.remove();};
  });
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
    if (!usesNativeList()) {
      setSidebarPrefs({ groupBy: 'project' });
      return;
    }
    const view = ctx.slots.entriesOfSlot('sidebar.workspaces').find((e) => e.store)?.store;
    view?.create?.().actions.setGroupBy('workspace');
  }
  async function edit(input) {
    const n = ++generation;
    const next = await rpc('groups', input);
    if (n === generation) state.set(next);
    if (input.action === 'mode' || input.action === 'create' || (input.action === 'assign' && input.id)) grouped();
  }
  void refresh().catch(() => {});
  ctx.on('connection/reset', () => void refresh().catch(() => {}));
  ctx.effect(() => {
    let timer;
    const online = () => {
      clearTimeout(timer);
      timer = setTimeout(() => void rpc('connections', { action:'refresh' }).catch(() => {}), 1000);
    };
    window.addEventListener('online',online);
    return () => { clearTimeout(timer); window.removeEventListener('online',online); };
  });
  registerStudio(ctx);
  registerBalance(ctx,storeFactory);
  registerSidebar(ctx, extend, rpc);
  registerAgentSidebar(ctx);
  // In DSH's own list an idle row leads with its Agent's mark (DSH keeps its
  // status dot while a turn runs or waits); the device is on the hover card.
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
            listSwitch(),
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
  // DSH's flat list has no workspace rows, so every session menu carries the switch too.
  ctx.effect(() =>
    ctx.contextMenus.register({
      id: 'agent-connect.list',
      target: 'session',
      order: 990,
      resolve: () => [{ ...listSwitch(), icon: { key: 'agent-connect.groups' } }],
    }),
  );
  const pages = [
    ['connections', 'Agent 连接', Connections, IconLinkOutlineRegular],
    ['quota', '余额', Quota, IconGaugeOutlineRegular],
    ['usage', 'Token 用量', Usage, IconDataOutlineRegular],
    ['advanced', '连接与调度', Advanced, IconAgentPresetOutlineRegular],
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
