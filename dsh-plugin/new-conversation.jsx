import React, { useEffect, useState, useSyncExternalStore } from 'react';
import {
  Input,
  Menu,
  IconChevronDownOutlineRegular,
  IconGlobeOutlineRegular,
  IconAgentPresetOutlineRegular,
  IconFolderCloseRegular,
  IconClockOutlineRegular,
} from '@deepseek-ai/dsh-client-ui-primitives';

function Seat({ children, icon: Icon, label, title, expanded, disabled, onClick }) {
  return (
    <button
      className="ac-seat"
      type="button"
      title={title || label}
      aria-label={label}
      aria-haspopup="menu"
      aria-expanded={expanded}
      disabled={disabled}
      onClick={onClick}
    >
      <Icon size={15} aria-hidden="true" />
      <span>{children}</span>
      <IconChevronDownOutlineRegular size={12} aria-hidden="true" />
    </button>
  );
}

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
const leaf = (path) => path?.split('/').filter(Boolean).at(-1) || path;
export function AgentChoice({ draft, load }) {
  const selection = useSyncExternalStore(draft.subscribe, draft.get);
  const [menu, setMenu] = useState('');
  const [catalog, setCatalog] = useState();
  const [error, setError] = useState('');
  useEffect(() => {
    const controller = new AbortController();
    load(controller.signal).then(
      (value) => {
        if (!controller.signal.aborted) {
          setCatalog(value);
          setError('');
        }
      },
      (e) => {
        if (!controller.signal.aborted) setError(e.message);
      },
    );
    return () => controller.abort();
  }, [load, menu]);
  const devices = catalog?.devices || [];
  const picked = devices.find((d) => d.id === selection.deviceId);
  const previous = devices.find((d) => d.id === catalog?.previous?.deviceId);
  function choose(key) {
    setMenu('');
    if (key === 'dsh') return draft.select({});
    const device = key === 'previous' ? previous : devices.find((d) => d.id === key);
    if (!device) return;
    const preferred = key === 'previous' ? catalog.previous.cwd : draft.cwd;
    const cwd =
      device.projects.includes(preferred) || (device.local && preferred?.startsWith('/'))
        ? preferred
        : device.projects[0];
    draft.select({ deviceId: device.id, label: device.label, cwd, previous: key === 'previous' });
  }
  const online = devices.filter((d) => d.online);
  const items = [
    { id: 'dsh', label: '使用当前 DSH', icon: <IconAgentPresetOutlineRegular size={16} /> },
    ...(previous?.online && previous.projects.length
      ? [
          {
            id: 'previous',
            label: menuLabel('沿用上一个 Agent', previous.label),
            icon: <IconClockOutlineRegular size={16} />,
          },
        ]
      : []),
    { id: 'agents-divider', type: 'separator' },
    { id: 'agents-heading', type: 'label', text: '在线 Agent' },
    ...online.map((d) => ({
      id: d.id,
      label: menuLabel(d.agent, d.device),
      icon: d.local ? <IconAgentPresetOutlineRegular size={16} /> : <IconGlobeOutlineRegular size={16} />,
    })),
    ...(!online.length
      ? [{ id: 'status', label: error || (catalog ? '暂无在线 Agent' : '正在读取…'), disabled: true }]
      : []),
  ];
  if (picked && !picked.online)
    items.push({ id: picked.id, label: menuLabel(picked.agent, picked.device + ' · 离线'), disabled: true });
  return (
    <div className="ac-toolbar">
      <Menu
        dense
        portal
        align="end"
        open={menu === 'agent'}
        onClose={() => setMenu('')}
        selectedId={
          selection.previous && previous?.online && previous.projects.length
            ? 'previous'
            : selection.deviceId || 'dsh'
        }
        anchor={
          <Seat
            icon={picked && !picked.local ? IconGlobeOutlineRegular : IconAgentPresetOutlineRegular}
            label="选择执行 Agent"
            title={selection.label || '使用当前 DSH'}
            expanded={menu === 'agent'}
            disabled={selection.sending}
            onClick={() => setMenu(menu === 'agent' ? '' : 'agent')}
          >
            {picked?.agent || selection.label || '当前 DSH'}
          </Seat>
        }
        items={items}
        onSelect={choose}
      />
      {selection.deviceId && picked && !picked.projects.length && (
        <Input
          className="ac-manual-path"
          aria-label="目标设备上的项目路径"
          placeholder="项目路径"
          value={selection.cwd || ''}
          disabled={selection.sending}
          onChange={(e) => draft.select({ ...selection, cwd: e.target.value })}
        />
      )}
      {selection.deviceId && !!picked?.projects.length && (
        <Menu
          dense
          portal
          align="end"
          open={menu === 'project'}
          onClose={() => setMenu('')}
          selectedId={selection.cwd}
          anchor={
            <Seat
              icon={IconFolderCloseRegular}
              label="选择 Agent 项目"
              title={selection.cwd}
              expanded={menu === 'project'}
              disabled={selection.sending}
              onClick={() => setMenu(menu === 'project' ? '' : 'project')}
            >
              {leaf(selection.cwd) || '选择项目'}
            </Seat>
          }
          items={picked.projects.map((p) => ({
            id: p,
            label: (
              <span className="ac-project-label" title={p}>
                <span>{leaf(p)}</span>
                <span className="ac-item-secondary">{p}</span>
              </span>
            ),
          }))}
          onSelect={(cwd) => {
            draft.select({ ...selection, cwd });
            setMenu('');
          }}
        />
      )}
    </div>
  );
}
