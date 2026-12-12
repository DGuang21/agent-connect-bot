import React, { useCallback, useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react';
import { draftTarget } from './draft-client.mjs';
import { Input, Menu, IconChevronDownOutlineRegular, IconFolderCloseRegular } from '@deepseek-ai/dsh-client-ui-primitives';
import { brandIcon, shortDevice } from './brand.mjs';

const leaf = (path) => path?.split('/').filter(Boolean).at(-1) || path;
const Mark = ({ provider, size = 16 }) => (
  <img className="ac-seat-mark" src={brandIcon(provider)} alt="" width={size} height={size} aria-hidden="true" />
);
const menuLabel = (name, detail) => (
  <span className="ac-menu-label">
    <span>{name}</span>
    {detail && <span className="ac-item-secondary">{detail}</span>}
  </span>
);
const tilde = (path) => String(path || '').replace(/^\/Users\/[^/]+(?=\/|$)/, '~');
const parent = (path) => String(path || '').replace(/\/+$/, '').replace(/\/[^/]*$/, '') || '/';
const isPath = (text) => /^(\/|~\/)/.test(text.trim());
const Glyph = ({ d }) => (
  <svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d={d} />
  </svg>
);
const SEARCH = 'M7 12.5a5.5 5.5 0 1 1 0-11 5.5 5.5 0 0 1 0 11ZM14.5 14.5l-3.6-3.6';
const CHECK = 'M3 8.5l3.2 3L13 4.5';

// Projects of the chosen Agent, newest first. The query matches project names
// and paths only; an absolute path offers itself as a project.
function projectRows(device, query) {
  const q = query.trim().toLowerCase();
  const rows = device.projects
    .filter((cwd) => !q || leaf(cwd).toLowerCase().includes(q) || cwd.toLowerCase().includes(q))
    .map((cwd) => ({ key: cwd, choice: { cwd }, title: leaf(cwd), detail: tilde(parent(cwd)) }));
  if (isPath(query)) rows.unshift({ key: 'path', choice: { cwd: query.trim() }, title: '使用 ' + tilde(query.trim()), detail: '输入的路径' });
  else if (!q) rows.push({ key: 'manual', choice: { cwd: '', manual: true }, title: '其他路径…', quiet: true });
  return rows;
}

function ProjectPopover({ anchor, device, selection, onPick, onClose }) {
  const [query, setQuery] = useState('');
  const [active, setActive] = useState(0);
  const [place, setPlace] = useState(null);
  const panel = useRef(null),
    input = useRef(null);
  const rows = projectRows(device, query);
  useLayoutEffect(() => {
    const measure = () => {
      const r = anchor.current?.getBoundingClientRect();
      if (!r) return;
      const width = Math.min(360, window.innerWidth - 16),
        left = Math.min(Math.max(8, r.left), window.innerWidth - width - 8);
      const below = window.innerHeight - r.bottom - 16,
        above = r.top - 16,
        down = below >= 280 || below >= above;
      const maxHeight = Math.max(180, Math.min(420, down ? below : above));
      setPlace({ left, width, maxHeight, ...(down ? { top: r.bottom + 6 } : { bottom: window.innerHeight - r.top + 6 }) });
    };
    measure();
    window.addEventListener('resize', measure);
    return () => window.removeEventListener('resize', measure);
  }, [anchor]);
  useEffect(() => {
    input.current?.focus();
    const away = (e) => {
      if (!panel.current?.contains(e.target) && !anchor.current?.contains(e.target)) onClose();
    };
    const esc = (e) => {
      if (e.key !== 'Escape' || e.isComposing) return;
      e.preventDefault();
      e.stopPropagation();
      onClose();
      anchor.current?.focus();
    };
    document.addEventListener('pointerdown', away, true);
    document.addEventListener('keydown', esc, true);
    return () => {
      document.removeEventListener('pointerdown', away, true);
      document.removeEventListener('keydown', esc, true);
    };
  }, [anchor, onClose]);
  useEffect(() => setActive(0), [query]);
  useEffect(() => {
    panel.current?.querySelector('[data-active]')?.scrollIntoView({ block: 'nearest' });
  }, [active]);
  const onKeyDown = (e) => {
    if (e.nativeEvent.isComposing) return;
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      const n = rows.length;
      if (n) setActive((i) => (i + (e.key === 'ArrowDown' ? 1 : n - 1)) % n);
    } else if (e.key === 'Enter') {
      e.preventDefault();
      const row = rows[Math.min(active, rows.length - 1)];
      if (row) onPick(row.choice);
    }
  };
  return (
    <div ref={panel} className="ac-popover" role="dialog" aria-label="选择项目" style={place || { visibility: 'hidden' }}>
      <label className="ac-search">
        <Glyph d={SEARCH} />
        <input
          ref={input}
          value={query}
          placeholder={'搜索 ' + device.agent + ' 的项目，或粘贴路径'}
          aria-label="搜索项目"
          onChange={(e) => setQuery(e.target.value)}
          onKeyDown={onKeyDown}
        />
      </label>
      <div className="ac-options" role="listbox" aria-label="项目">
        {rows.map((row, i) => {
          const picked = !row.choice.manual && !selection.manual && row.choice.cwd === selection.cwd;
          return (
            <div
              key={row.key}
              className={'ac-opt' + (row.quiet ? ' ac-opt-quiet' : '')}
              role="option"
              aria-selected={picked}
              data-active={i === active ? '' : undefined}
              onPointerMove={() => i !== active && setActive(i)}
              onClick={() => onPick(row.choice)}
            >
              <span className="ac-opt-text">
                <span className="ac-opt-title">{row.title}</span>
                {row.detail && <span className="ac-opt-detail">{row.detail}</span>}
              </span>
              {picked && (
                <span className="ac-opt-check">
                  <Glyph d={CHECK} />
                </span>
              )}
            </div>
          );
        })}
        {!rows.length && <div className="ac-opt-empty">没有匹配的项目，可以粘贴绝对路径</div>}
      </div>
    </div>
  );
}

// The hero row's workspace chip, Agent preset, branch and worktree options only
// apply to DSH itself. While a remote Agent is the destination they are hidden,
// so the row shows one destination: Agent, device and project.
function useHeroRow(root, remote) {
  useLayoutEffect(() => {
    // The row starts with DSH's workspace chip; the outermost such ancestor is
    // the hero row (the options strip can itself start with a menu button).
    let node = root.current,
      row;
    const path = [];
    for (let i = 0; node && i < 4; i++) {
      const parent = node.parentElement,
        first = parent?.firstElementChild;
      path.push(node);
      if (first !== node && first?.matches('button[aria-haspopup="menu"]') && !first.contains(root.current))
        row = parent;
      node = parent;
    }
    if (!row) return;
    // Every element between the row and this seat is marked; their other
    // children (chip, preset, branch, worktree) hide while remote is set.
    for (const el of path)
      if (el !== root.current && el !== row && row.contains(el)) el.setAttribute('data-ac-path', '');
    row.setAttribute('data-ac-home','');
    row.toggleAttribute('data-ac-remote', remote);
    // The composer below the row carries DSH's own model and access controls.
    const stack = row.parentElement;
    stack?.toggleAttribute('data-ac-remote-hero', remote);
    return () => {
      row.removeAttribute('data-ac-remote');
      row.removeAttribute('data-ac-home');
      for (const el of path) el.removeAttribute('data-ac-path');
      stack?.removeAttribute('data-ac-remote-hero');
    };
  }, [root, remote]);
}

export function AgentChoice({ draft, load, open, options, remember }) {
  const selection = useSyncExternalStore(draft.subscribe, draft.get);
  const [menu, setMenu] = useState('');
  const [catalog, setCatalog] = useState();
  const [revision, setRevision] = useState(0);
  const [error, setError] = useState('');
  const root = useRef(null),
    projectSeat = useRef(null);
  useEffect(() => {
    const controller = new AbortController();
    load(controller.signal).then(
      (value) => {
        if (controller.signal.aborted) return;
        setCatalog(value);
        setError('');
      },
      (e) => {
        if (!controller.signal.aborted) setError(e.message);
      },
    );
    return () => controller.abort();
  }, [load, menu, revision]);
  const devices = catalog?.devices || [];
  const online = devices.filter((d) => d.online);
  const picked = devices.find((d) => d.id === selection.deviceId);
  const queued = useSyncExternalStore(draftTarget.subscribe, draftTarget.get);
  useEffect(() => {
    if (!queued || !catalog || selection.sending) return;
    draftTarget.set(null);
    // The catalog may predate the device coming online; reload it for the label.
    setRevision((n) => n + 1);
    if (queued.dsh) return draft.select({});
    const device = devices.find((d) => d.id === queued.deviceId);
    const cwd = queued.cwd || device?.projects[0];
    draft.select(cwd ? { deviceId: queued.deviceId, cwd } : { deviceId: queued.deviceId, cwd: '', manual: true });
  }, [queued, catalog, devices, draft, selection.sending]);
  const [choices,setChoices] = useState();
  const deviceId = picked?.online ? picked.id : undefined;
  useEffect(() => {
    setChoices(null);
    if (!deviceId) return;
    const c = new AbortController();
    options(deviceId,c.signal).then(v => { if (!c.signal.aborted) setChoices(v); },e => { if (!c.signal.aborted) setError(e.message); });
    return () => c.abort();
  },[deviceId,revision]);
  const efforts = choices?.models?.find(m => m.id === selection.model)?.efforts;
  const remote = !!selection.deviceId;
  useHeroRow(root, remote);
  const close = useCallback(() => setMenu(''), []);
  // Choosing an Agent also chooses where it last worked; the project seat changes it.
  function chooseAgent(id) {
    setMenu('');
    if (id === 'dsh') { remember({}); return draft.select({}); }
    const device = devices.find((d) => d.id === id);
    if (!device) return;
    if (device.id === selection.deviceId) return;
    const cwd = device.projects[0];
    draft.select(cwd ? { deviceId: device.id, cwd } : { deviceId: device.id, cwd: '', manual: true });
  }
  function chooseProject(choice) {
    setMenu('');
    draft.select({ ...selection, manual:false, cwd: choice.cwd, ...(choice.manual && { manual: true }) });
  }
  const agentItems = [
    { id: 'dsh', label: menuLabel('当前 DSH', '本机'), icon: <Mark provider="deepseek" /> },
    ...(online.length ? [{ id: 'sep', type: 'separator' }] : []),
    ...online.map((d) => ({ id: d.id, label: menuLabel(d.agent, shortDevice(d.device)), icon: <Mark provider={d.provider} /> })),
    ...(!online.length
      ? [{ id: 'status', label: error || (catalog ? '暂无在线 Agent' : '正在读取…'), disabled: true }]
      : []),
  ];
  return (
    <div className="ac-toolbar" ref={root}>
      <Menu
        dense
        portal
        align="start"
        open={menu === 'agent'}
        onClose={close}
        selectedId={selection.deviceId || 'dsh'}
        anchor={
          <button
            className="ac-seat"
            type="button"
            title={remote && picked ? picked.agent + ' · ' + picked.device : '在本机 DSH 中运行'}
            aria-label="选择执行 Agent"
            aria-haspopup="menu"
            aria-expanded={menu === 'agent'}
            disabled={selection.sending}
            onClick={() => setMenu(menu === 'agent' ? '' : 'agent')}
          >
            <Mark provider={remote ? picked?.provider : 'deepseek'} />
            <span>{remote ? (picked ? picked.agent + ' · ' + shortDevice(picked.device) : 'Agent 已离线') : '当前 DSH'}</span>
            <IconChevronDownOutlineRegular size={12} aria-hidden="true" />
          </button>
        }
        items={agentItems}
        onSelect={chooseAgent}
      />
      {remote && picked && (
        <button
          ref={projectSeat}
          className="ac-seat"
          type="button"
          title={selection.cwd}
          aria-label="选择项目"
          aria-haspopup="dialog"
          aria-expanded={menu === 'project'}
          disabled={selection.sending}
          onClick={() => setMenu(menu === 'project' ? '' : 'project')}
        >
          <IconFolderCloseRegular size={15} aria-hidden="true" />
          <span>{selection.manual ? '其他路径' : leaf(selection.cwd) || '选择项目'}</span>
          <IconChevronDownOutlineRegular size={12} aria-hidden="true" />
        </button>
      )}
      {choices && [
        ['model','默认模型',choices.models],
        ['effort','推理强度',efforts?.map(id => ({ id, name:id }))],
        ['permission','默认权限',choices.permissions],
      ].map(([key,label,rows]) => rows?.length ? <select key={key} aria-label={label} className="ac-seat" value={selection[key] || ''}
        disabled={selection.sending} onChange={e => draft.select({ ...selection, [key]:e.target.value, ...(key === 'model' && { effort:undefined }) })}>
        <option value="">{label}</option>{rows.map(v => <option key={v.id} value={v.id} title={v.detail}>{v.name}</option>)}
      </select> : null)}
      {choices?.dispatch && picked?.local && <label className="ac-seat" title="为此对话提供 Agent Connect 调度工具">
        <input type="checkbox" checked={!!selection.dispatch} disabled={selection.sending} onChange={e=>draft.select({...selection,dispatch:e.target.checked})}/>MCP 调度
      </label>}
      {!!catalog?.recent?.length && <Menu dense portal align="start" open={menu === 'recent'} onClose={close}
        anchor={<button type="button" disabled={selection.sending} className="ac-seat" onClick={() => setMenu(menu === 'recent' ? '' : 'recent')}>最近<IconChevronDownOutlineRegular size={12}/></button>}
        items={[...devices.filter(d => d.online && d.projects.length).slice(0,6).map(d => ({
          id:'project:'+d.id, label:menuLabel('新建 · '+leaf(d.projects[0]),d.label), icon:<Mark provider={d.provider}/> })),
          {id:'divider',type:'separator'}, ...catalog.recent.map(r => { const d = devices.find(x => x.id === r.deviceId);
            return { id:r.id, label:menuLabel(r.title, [d?.label,leaf(r.cwd)].join(' · ')), icon:<Mark provider={d?.provider}/> }; })]}
        onSelect={id => { close(); if (id.startsWith('project:')) {
            const d = devices.find(v=>v.id===id.slice(8)); if(d) draft.select({deviceId:d.id,cwd:d.projects[0]});
          } else open(id); }}/>}
      {error && remote && <small role="alert">{error}</small>}
      {menu === 'project' && picked && (
        <ProjectPopover anchor={projectSeat} device={picked} selection={selection} onPick={chooseProject} onClose={close} />
      )}
      {remote && selection.manual && (
        <Input
          className="ac-manual-path"
          aria-label="目标设备上的项目路径"
          placeholder="项目绝对路径，例如 ~/project/app"
          autoFocus
          value={selection.cwd || ''}
          disabled={selection.sending}
          onChange={(e) => draft.select({ ...selection, cwd: e.target.value })}
        />
      )}
    </div>
  );
}
