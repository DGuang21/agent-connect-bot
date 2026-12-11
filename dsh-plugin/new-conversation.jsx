import React, { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react';
import { Input, Menu, IconChevronDownOutlineRegular } from '@deepseek-ai/dsh-client-ui-primitives';
import { brandIcon, shortDevice } from './brand.mjs';

const leaf = (path) => path?.split('/').filter(Boolean).at(-1) || path;
const Mark = ({ provider, size = 16 }) => (
  <img className="ac-seat-mark" src={brandIcon(provider)} alt="" width={size} height={size} aria-hidden="true" />
);
const menuLabel = (name, detail) => (
  <span className="ac-menu-label">
    <span>{name}</span>
    {detail && (
      <span className="ac-item-secondary" title={detail}>
        {detail}
      </span>
    )}
  </span>
);
const choiceId = (deviceId, cwd) => JSON.stringify([deviceId, cwd || '']);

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
    row.toggleAttribute('data-ac-remote', remote);
    // The composer below the row carries DSH's own model and access controls.
    const stack = row.parentElement;
    stack?.toggleAttribute('data-ac-remote-hero', remote);
    return () => {
      row.removeAttribute('data-ac-remote');
      stack?.removeAttribute('data-ac-remote-hero');
    };
  }, [root, remote]);
}

export function AgentChoice({ draft, load }) {
  const selection = useSyncExternalStore(draft.subscribe, draft.get);
  const [open, setOpen] = useState(false);
  const [catalog, setCatalog] = useState();
  const [error, setError] = useState('');
  const root = useRef(null);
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
  }, [load, open]);
  const devices = catalog?.devices || [];
  const picked = devices.find((d) => d.id === selection.deviceId);
  const remote = !!selection.deviceId;
  useHeroRow(root, remote);
  const online = devices.filter((d) => d.online);
  const previous = devices.find((d) => d.id === catalog?.previous?.deviceId && d.online);
  const choices = new Map([['dsh', {}]]);
  const items = [
    { id: 'dsh', label: menuLabel('当前 DSH', '在本机 DSH 中运行'), icon: <Mark provider="deepseek" /> },
  ];
  if (previous && catalog.previous.cwd) {
    const id = 'previous';
    choices.set(id, { deviceId: previous.id, cwd: catalog.previous.cwd });
    items.push({
      id,
      label: menuLabel('上次 · ' + previous.agent, shortDevice(previous.device) + ' / ' + leaf(catalog.previous.cwd)),
      icon: <Mark provider={previous.provider} />,
    });
  }
  for (const d of online) {
    items.push({ id: 'sep:' + d.id, type: 'separator' });
    items.push({ id: 'head:' + d.id, type: 'label', text: d.agent + ' · ' + shortDevice(d.device) });
    for (const cwd of d.projects.slice(0, 8)) {
      const id = choiceId(d.id, cwd);
      choices.set(id, { deviceId: d.id, cwd });
      items.push({ id, label: menuLabel(leaf(cwd), cwd), icon: <Mark provider={d.provider} /> });
    }
    const manual = choiceId(d.id, '');
    choices.set(manual, { deviceId: d.id, cwd: '', manual: true });
    items.push({
      id: manual,
      label: d.projects.length ? '其他项目路径…' : '输入项目路径…',
      icon: <Mark provider={d.provider} />,
    });
  }
  if (!online.length)
    items.push({ id: 'status', label: error || (catalog ? '暂无在线 Agent' : '正在读取…'), disabled: true });
  function choose(id) {
    setOpen(false);
    const choice = choices.get(id);
    if (!choice) return;
    if (!choice.deviceId) return draft.select({});
    draft.select({
      deviceId: choice.deviceId,
      cwd: choice.cwd,
      ...(choice.manual && { manual: true }),
      ...(id === 'previous' && { previous: true }),
    });
  }
  const selectedId = !remote
    ? 'dsh'
    : selection.previous
      ? 'previous'
      : choiceId(selection.deviceId, selection.manual ? '' : selection.cwd);
  const title = remote
    ? [picked?.agent, picked?.device, selection.cwd].filter(Boolean).join(' · ')
    : '在本机 DSH 中运行';
  return (
    <div className="ac-toolbar" ref={root}>
      <Menu
        dense
        portal
        align={remote ? 'start' : 'end'}
        open={open}
        onClose={() => setOpen(false)}
        selectedId={selectedId}
        anchor={
          <button
            className="ac-seat ac-destination"
            type="button"
            title={title}
            aria-label="选择执行位置"
            aria-haspopup="menu"
            aria-expanded={open}
            disabled={selection.sending}
            onClick={() => setOpen(!open)}
          >
            <Mark provider={remote ? picked?.provider : 'deepseek'} />
            <span>
              {remote ? (
                <>
                  <b>{picked ? picked.agent + ' · ' + shortDevice(picked.device) : '已离线的 Agent'}</b>
                  {selection.cwd && <span className="ac-seat-project"> / {leaf(selection.cwd)}</span>}
                </>
              ) : (
                '当前 DSH'
              )}
            </span>
            <IconChevronDownOutlineRegular size={12} aria-hidden="true" />
          </button>
        }
        items={items}
        onSelect={choose}
      />
      {remote && selection.manual && (
        <Input
          className="ac-manual-path"
          aria-label="目标设备上的项目路径"
          placeholder="项目绝对路径"
          value={selection.cwd || ''}
          disabled={selection.sending}
          onChange={(e) => draft.select({ ...selection, cwd: e.target.value })}
        />
      )}
    </div>
  );
}
