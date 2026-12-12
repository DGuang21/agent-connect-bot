import React, { useCallback, useEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react';
import {
  HoverCard,
  HoverCardGroup,
  IconChevronDownOutlineRegular,
  IconCloseFillRegular,
  IconFolderCloseRegular,
  IconFolderOpenRegular,
  IconNewChatOutlineRegular,
  IconPinFillRegular,
  IconTriangleRightFillRegular,
  IconSearchOutlineRegular,
  IconSlidersTwoOutlineRegular,
  Menu,
  StateDot,
  Tooltip,
  relativeTime,
} from '@deepseek-ai/dsh-client-ui-primitives';
import { brandIcon } from './brand.mjs';
import { draftTarget } from './draft-client.mjs';
import { AGENTS, PAGE_SIZE, PENDING, agentSections, deriveNodes, groupOptions, leaf, matches, projectSections, sectionPage, summary, timeSections } from './sidebar-sections.mjs';

// The sidebar's session region, after cove: one list of every Agent's sessions,
// sectioned by recency or by project, with the Agent, project and device on
// each row. Data, navigation and menus are DSH's own; only the layout differs.
const PREFS = 'agent-connect.sidebar.v1';
export const NATIVE_LIST = 'agent-connect.sidebar.native';
export const usesNativeList = () => localStorage.getItem(NATIVE_LIST) === '1';
// The shell registers the sidebar region once, so a switch reloads the window.
export function setNativeList(native) {
  if (native) localStorage.setItem(NATIVE_LIST, '1');
  else localStorage.removeItem(NATIVE_LIST);
  location.reload();
}
const DEFAULTS = { groupBy: 'agent', scope: 'all', status: [], archived: false, collapsed: {} };
const AGENT_ROWS = 6;
const STATUS = [
  { id: 'running', label: '进行中' },
  { id: 'waiting', label: '等待我处理' },
  { id: 'unread', label: '有新回复' },
];
const UNITS = { minutes: '分钟', hours: '小时', days: '天', months: '个月', years: '年' };
const PROJECT_ROWS = 5;

const tilde = (path) => String(path || '').replace(/^\/Users\/[^/]+(?=\/|$)/, '~');
function timeLabel(at, now) {
  if (!at) return '';
  const { unit, n } = relativeTime(at, now);
  return unit === 'now' ? '刚刚' : n + (UNITS[unit] || '');
}

function readPrefs() {
  try {
    return { ...DEFAULTS, ...JSON.parse(localStorage.getItem(PREFS) || '{}') };
  } catch {
    return { ...DEFAULTS };
  }
}
const prefListeners = new Set();
let currentPrefs;
function getPrefs() {
  return (currentPrefs ??= readPrefs());
}
function notifyPrefs() {
  for (const fn of prefListeners) fn();
}
function prefsChanged(event) {
  if (event.key && event.key !== PREFS) return;
  currentPrefs = readPrefs();
  notifyPrefs();
}
function subscribePrefs(fn) {
  if (!prefListeners.size) window.addEventListener('storage', prefsChanged);
  prefListeners.add(fn);
  return () => {
    prefListeners.delete(fn);
    if (!prefListeners.size) window.removeEventListener('storage', prefsChanged);
  };
}
export function setSidebarPrefs(patch) {
  const current = getPrefs();
  currentPrefs = { ...current, ...(typeof patch === 'function' ? patch(current) : patch) };
  try { localStorage.setItem(PREFS, JSON.stringify(currentPrefs)); } catch {}
  notifyPrefs();
}
export function useSidebarPrefs() {
  return useSyncExternalStore(subscribePrefs, getPrefs);
}

function useNow() {
  const [now, setNow] = useState(Date.now);
  useEffect(() => {
    const timer = setInterval(() => setNow(Date.now()), 30000);
    return () => clearInterval(timer);
  }, []);
  return now;
}

function Mark({ agent, size = 16 }) {
  const icon = brandIcon(agent);
  return icon ? (
    <img className="acs-mark" src={icon} alt="" aria-hidden="true" draggable={false} width={size} height={size} />
  ) : null;
}
function statusOf(node) {
  if (node.offline) return {state:'idle',label:'离线，等待重连'};
  if (node.pending) return { state: 'warning', ...PENDING[node.pending] };
  if (node.running)
    return { state: 'ongoing', short: node.subagents ? node.subagents + ' 个运行中' : '进行中', label: node.subagents ? node.subagents + ' 个子智能体运行中' : '进行中' };
  if (node.unread) return { state: 'done', label: '已完成，尚未查看' };
  return { state: 'idle', label: '空闲' };
}
const noTarget = () => null;
const noSubscribe = () => () => {};
function useMenuTarget(ctx) {
  const active = ctx.contextMenus?.active;
  return useSyncExternalStore(active?.subscribe || noSubscribe, active?.getSnapshot || noTarget);
}
const stop = (e) => e.stopPropagation();

// Rows keep DSH's own geometry: a 16 px status seat, the title, then the time.
// DSH's ongoing StateDot animates even when its row is outside the viewport.
// Use a static dot with a text label for work in progress and the native dots for other states.
function StatusMark({ state }) {
  if (state === 'ongoing') return <span className="acs-running" role="img" aria-label="进行中" />;
  return <StateDot state={state} />;
}
const Row = React.memo(function Row({ node, selected, now, open, mark, search, snippet, props }) {
  const { useContextMenu, renderFactorySlot, ctx } = props;
  const { getTriggerProps } = useContextMenu();
  const active = useMenuTarget(ctx);
  const menuOpen = active?.kind === 'session' && active.value?.sessionId === node.id;
  const target = node.blank ? undefined : { kind: 'session', value: { sessionId: node.id, displayTitle: node.title } };
  const ref = useRef(null);
  useEffect(() => {
    if (selected) ref.current?.scrollIntoView({ block: 'nearest' });
  }, [selected]);
  const status = statusOf(node);
  const where = (node.device ? node.device + ' · ' : '') + node.agentName;
  const row = (
    <div
      ref={ref}
      className={
        'acs-row' +
        (search ? ' is-search' : '') +
        (selected ? ' is-selected' : '') +
        (menuOpen ? ' is-menu' : '') +
        (node.archived ? ' is-archived' : '')
      }
      role="treeitem"
      aria-selected={selected}
      aria-disabled={node.archived || undefined}
      title={node.archived ? '已归档，可在菜单中恢复' : undefined}
      tabIndex={0}
      data-row-key={'session:' + node.id}
      onClick={() => open(node)}
      {...getTriggerProps(target, {
        onKeyDown: (e) => {
          if (e.target !== e.currentTarget || (e.key !== 'Enter' && e.key !== ' ')) return;
          e.preventDefault();
          open(node);
        },
      })}
    >
      <span className="acs-slot">
        {!node.blank &&
          !node.archived &&
          (mark ? <Mark agent={node.agent} size={14} /> : status.state !== 'idle' && status.state !== 'ongoing' ? <StatusMark state={status.state} /> : null)}
      </span>
      {search ? (
        <span className="acs-text">
          <span className="acs-title">{node.title}</span>
          <span className="acs-meta">{[node.cwd && leaf(node.cwd), where].filter(Boolean).join(' · ')}</span>
          {snippet && <span className="acs-snippet">{snippet}</span>}
        </span>
      ) : (
        <span className="acs-title">{node.title}</span>
      )}
      {!node.blank && !node.archived && status.state === 'ongoing' && (
        <span className="acs-progress" title={status.label}><StatusMark state="ongoing" />{status.short}</span>
      )}
      {mark && !node.archived && ['warning','done'].includes(status.state) && <StatusMark state={status.state} />}
      {!node.blank && !search && status.state !== 'ongoing' && (
        <span className="acs-rest">
          <span className={'acs-time' + (status.short ? ' is-label' : '')}>
            {status.short || timeLabel(node.updatedAt, now)}
          </span>
          {node.pinned && !node.archived && (
            <span className="acs-pin" aria-label="已置顶">
              <IconPinFillRegular size={12} />
            </span>
          )}
        </span>
      )}
      {!node.blank && (
        <span className="acs-actions" onClick={stop}>
          {renderFactorySlot('contextMenu.button', {
            target,
            label: '“' + node.title + '”的操作',
            className: 'acs-icon',
          })}
        </span>
      )}
    </div>
  );
  if (node.blank) return row;
  return (
    <HoverCard
      anchor={row}
      content={
        <div className="acs-hover">
          <div className="acs-hover-title">{node.title}</div>
          {node.cwd && <div className="acs-hover-meta">{tilde(node.cwd)}</div>}
          <div className="acs-hover-meta">
            {(node.device ? '远程 · ' + node.device : '本机') + ' · ' + node.agentName}
          </div>
          {node.updatedAt > 0 && (
            <div className="acs-hover-meta">
              {timeLabel(node.updatedAt, now) === '刚刚' ? '刚刚' : timeLabel(node.updatedAt, now) + '前'}
            </div>
          )}
          <div className="acs-hover-status">
            <StatusMark state={node.archived ? 'idle' : status.state} />
            {node.archived ? '已归档' : status.label}
          </div>
        </div>
      }
      openDelayMs={800}
      grouped
      disabled={menuOpen}
      copyText={node.title}
      copyLabel="复制"
      copiedLabel="已复制"
    />
  );
}, (a, b) => a.selected === b.selected && a.open === b.open && a.now === b.now &&
  a.mark === b.mark && a.search === b.search && a.snippet === b.snippet &&
  a.props.ctx === b.props.ctx && a.props.wide === b.props.wide &&
  Object.keys(a.node).length === Object.keys(b.node).length && Object.keys(a.node).every(k => a.node[k] === b.node[k]));

function Section({ section, rows, more, onMore }) {
  return (
    <div className="acs-section" role="group" aria-label={section.label}>
      <div className="acs-heading">
        <span>{section.label}</span>
        <span className="acs-count">{section.nodes.filter((n) => !n.blank).length || null}</span>
      </div>
      {rows}
      {more > 0 && (
        <button type="button" className="acs-more" onClick={onMore}>
          {more > PAGE_SIZE ? '再显示 ' + PAGE_SIZE + ' 个' : '展开其余 ' + more + ' 个'}
        </button>
      )}
    </div>
  );
}

// Group rows follow DSH's project rows: the leading icon turns into the
// disclosure arrow on hover, and the actions replace the resting details.
function Group({ icon, label, tag, offline, expanded, toggle, nodes, rows, more, onMore, onNew, newLabel, menuTarget, props }) {
  const { getTriggerProps } = props.useContextMenu();
  const state = expanded ? undefined : summary(nodes);
  const count = nodes.filter((n) => !n.blank).length;
  return (
    <div className="acs-section acs-group" role="group" aria-label={label}>
      <div
        className={'acs-group-head' + (expanded ? ' is-open' : '')}
        role="treeitem"
        tabIndex={0}
        aria-expanded={expanded}
        onClick={toggle}
        {...getTriggerProps(menuTarget, {
          onKeyDown: (e) => {
            if (e.target !== e.currentTarget || (e.key !== 'Enter' && e.key !== ' ')) return;
            e.preventDefault();
            toggle();
          },
        })}
      >
        <span className="acs-slot acs-group-icon">{icon}</span>
        <span className="acs-slot acs-group-arrow">
          <IconTriangleRightFillRegular className={'acs-arrow' + (expanded ? ' is-open' : '')} />
        </span>
        <span className="acs-group-title">{label}</span>
        {tag && <span className="acs-group-tag" title={tag}>{tag}</span>}
        {offline && <span className="acs-group-tag">离线</span>}
        <span className="acs-rest">
          {state && <StatusMark state={state} />}
          {count > 0 && <span className="acs-count">{count}</span>}
        </span>
        {onNew && (
          <span className="acs-actions" onClick={stop}>
            <Tooltip label={newLabel} side="bottom" align="end" delayMs={500} portal>
              <button type="button" className="acs-icon" aria-label={newLabel} onClick={onNew}>
                <IconNewChatOutlineRegular size={14} />
              </button>
            </Tooltip>
          </span>
        )}
      </div>
      {expanded && rows}
      {expanded && more > 0 && (
        <button type="button" className="acs-more" onClick={onMore}>
          {more > PAGE_SIZE ? '再显示 ' + PAGE_SIZE + ' 个' : '展开其余 ' + more + ' 个'}
        </button>
      )}
    </div>
  );
}

function ProjectGroup({ group, expanded, toggle, rows, more, onMore, start, props }) {
  return (
    <Group
      icon={expanded ? <IconFolderOpenRegular /> : <IconFolderCloseRegular />}
      label={group.label}
      expanded={expanded}
      toggle={toggle}
      nodes={group.nodes}
      rows={rows}
      more={more}
      onMore={onMore}
      onNew={group.workspaceId ? () => start(group.workspaceId) : undefined}
      newLabel={'在“' + group.label + '”中新建会话'}
      menuTarget={
        group.workspaceId
          ? { kind: 'workspace', value: { workspaceId: group.workspaceId, path: group.path, displayTitle: group.label } }
          : undefined
      }
      props={props}
    />
  );
}

function AgentGroup({ group, expanded, toggle, rows, more, onMore, start, props }) {
  const name = group.label + (group.native ? '' : ' · ' + group.device);
  return (
    <Group
      icon={<Mark agent={group.agent} />}
      label={group.label}
      tag={group.device}
      offline={group.offline}
      expanded={expanded}
      toggle={toggle}
      nodes={group.nodes}
      rows={rows}
      more={more}
      onMore={onMore}
      onNew={group.offline ? undefined : () => start(group)}
      newLabel={'用 ' + name + ' 新建对话'}
      props={props}
    />
  );
}

function useSearch(ctx, query) {
  const [remote, setRemote] = useState({ query: '', items: [], pending: false });
  useEffect(() => {
    const q = query.trim();
    if (!q) return setRemote({ query: '', items: [], pending: false });
    setRemote((r) => ({ ...r, pending: true }));
    const abort = new AbortController();
    const timer = setTimeout(async () => {
      try {
        const result = await ctx.sessions.search(q.slice(0, 500), abort.signal);
        if (!abort.signal.aborted)
          setRemote({ query: q, items: result?.ok ? result.value.items || [] : [], pending: false });
      } catch {
        if (!abort.signal.aborted) setRemote({ query: q, items: [], pending: false });
      }
    }, 250);
    return () => {
      clearTimeout(timer);
      abort.abort();
    };
  }, [ctx, query]);
  return remote;
}

export function AgentSidebar(props) {
  const { ctx, wide, expandSidebar, useSessions, useSessionStatus, useWorkspaces, usePanelInfo, useSectionScroller } = props;
  const list = useSessions((s) => s);
  const statuses = useSessionStatus((s) => s);
  const workspaces = useWorkspaces((s) => s.items);
  const pinnedIds = useWorkspaces((s) => s.pinnedSessionIds);
  const archivedIds = useWorkspaces((s) => s.archivedSessionIds);
  const panelActive = usePanelInfo((info) => info.activePanelId !== null);
  const scroller = useSectionScroller();
  const prefs = useSidebarPrefs(), setPrefs = setSidebarPrefs;
  const [menu, setMenu] = useState('');
  const [searching, setSearching] = useState(false);
  const [query, setQuery] = useState('');
  const [shown, setShown] = useState({});
  const [filteredFolds, setFilteredFolds] = useState({});
  const showMore = (key) => setShown((s) => ({ ...s, [key]: (s[key] || 0) + PAGE_SIZE }));
  const input = useRef(null);
  const now = useNow();
  const current = useMemo(
    () => Object.values(list?.byId || {}).find((s) => (s.retainedBy?.mainView ?? 0) > 0)?.id,
    [list],
  );
  const nodes = useMemo(
    () => deriveNodes(list, statuses, pinnedIds, archivedIds, current),
    [list, statuses, pinnedIds, archivedIds, current],
  );
  const { scope, status, archived } = prefs;
  const visible = useMemo(
    () => nodes.filter((n) => matches(n, { scope, status, archived }, current)),
    [nodes, scope, status, archived, current],
  );
  useEffect(() => setFilteredFolds({}), [scope, status]);
  const filtering = prefs.scope !== 'all' || prefs.status.length > 0;
  const remote = useSearch(ctx, searching ? query : '');
  const open = useCallback(
    (node) => {
      if (node.archived) return;
      if (searching) {
        setSearching(false);
        setQuery('');
      }
      ctx.uiWorkspace.openSession(node.id);
    },
    [ctx, searching],
  );
  const start = useCallback((workspaceId) => ctx.uiWorkspace.startSession(workspaceId), [ctx]);
  // A blank draft already on screen takes the Agent in place; otherwise the
  // new session the shell creates adopts it.
  const startOn = useCallback(
    (group) => {
      draftTarget.set(
        group.native ? { dsh: true } : { deviceId: group.deviceId, cwd: group.nodes.find((n) => n.cwd)?.cwd },
      );
      if (!(current && list?.byId[current]?.blank)) ctx.uiWorkspace.startSession();
    },
    [ctx, current, list],
  );
  useEffect(() => {
    if (searching) input.current?.focus();
  }, [searching]);

  const agents = useMemo(() => {
    const counts = new Map();
    for (const n of nodes) if (!n.blank && !n.archived) counts.set(n.agent, (counts.get(n.agent) || 0) + 1);
    return [...counts].sort((a, b) => b[1] - a[1]);
  }, [nodes]);
  const total = useMemo(() => visible.filter((n) => !n.blank).length, [visible]);
  const day = new Date(now).toDateString();
  const hasQuery = searching && !!query.trim();
  const groups = useMemo(() => {
    if (!wide || hasQuery) return [];
    if (prefs.groupBy === 'agent') return agentSections(visible);
    if (prefs.groupBy === 'project') return projectSections(visible, workspaces, filtering);
    return timeSections(visible, Date.now());
  }, [wide, hasQuery, prefs.groupBy, visible, workspaces, filtering, day]);
  const scopeLabel = prefs.scope === 'all' ? '全部对话' : AGENTS[prefs.scope] || prefs.scope;

  if (!wide)
    return (
      <div className="acs-root acs-rail">
        <Tooltip label="搜索会话" side="right" portal>
          <button
            type="button"
            className="acs-rail-button"
            aria-label="搜索会话"
            onClick={() => {
              expandSidebar?.();
              setSearching(true);
            }}
          >
            <IconSearchOutlineRegular size={18} />
          </button>
        </Tooltip>
      </div>
    );

  const rowProps = { now, open, props };
  const renderRows = (items, detailMode) =>
    items.map((node) => (
      <Row
        key={node.id}
        node={node}
        selected={node.id === current && !panelActive}
        mark={detailMode !== 'agent'}
        {...rowProps}
      />
    ));
  const fold = (group, index, initiallyOpen) => {
    if (filtering) return !filteredFolds[group.key];
    const containsCurrent = current && group.nodes.some((n) => n.id === current);
    const saved = prefs.collapsed[group.key];
    return saved === undefined ? initiallyOpen(index) || !!containsCurrent : !saved;
  };
  const toggleGroup = (key, expanded) => {
    if (filtering) setFilteredFolds((old) => ({ ...old, [key]: expanded }));
    else setPrefs((p) => ({ collapsed: { ...p.collapsed, [key]: expanded } }));
  };
  const visibleRows = (group, base) => sectionPage(group.nodes, current, base + (shown[group.key] || 0));

  let body;
  const q = query.trim().toLowerCase();
  if (searching && q) {
    const local = visible.filter(
      (n) =>
        !n.blank &&
        (prefs.archived || !n.archived) &&
        [n.title, leaf(n.cwd), n.agentName, n.device].some((v) => String(v || '').toLowerCase().includes(q)),
    );
    const seen = new Set(local.map((n) => n.id)),
      snippets = new Map();
    const byId = new Map(visible.map((n) => [n.id, n]));
    const found = [...local];
    for (const item of remote.query.toLowerCase() === q ? remote.items : []) {
      const node = byId.get(item.sessionId);
      if (item.snippet) snippets.set(item.sessionId, item.snippet);
      if (node && !node.blank && !seen.has(node.id) && (prefs.archived || !node.archived)) {
        seen.add(node.id);
        found.push(node);
      }
    }
    body = (
      <div className="acs-section">
        <div className="acs-heading">
          <span>{remote.pending ? '正在搜索对话内容…' : '搜索结果'}</span>
          <span className="acs-count">{found.length}</span>
        </div>
        {found.slice(0, 50 + (shown.search || 0)).map((node) => (
          <Row
            key={node.id}
            node={node}
            selected={node.id === current && !panelActive}
            mark
            search
            snippet={snippets.get(node.id)}
            {...rowProps}
          />
        ))}
        {found.length > 50 + (shown.search || 0) && (
          <button type="button" className="acs-more" onClick={() => showMore('search')}>显示更多结果</button>
        )}
        {!found.length && !remote.pending && <div className="acs-empty">没有匹配的对话</div>}
      </div>
    );
  } else if (prefs.groupBy === 'agent') {
    body = groups.map((group, index) => {
      const expanded = fold(group, index, () => true);
      const rows = expanded ? visibleRows(group, AGENT_ROWS) : [];
      return (
        <AgentGroup
          key={group.key}
          group={group}
          expanded={expanded}
          toggle={() => toggleGroup(group.key, expanded)}
          rows={expanded && renderRows(rows, 'agent')}
          more={group.nodes.length - rows.length}
          onMore={() => showMore(group.key)}
          start={startOn}
          props={props}
        />
      );
    });
  } else if (prefs.groupBy === 'project') {
    body = groups.map((group, index) => {
      const expanded = fold(group, index, (i) => i < 6);
      const rows = expanded ? visibleRows(group, PROJECT_ROWS) : [];
      return (
        <ProjectGroup
          key={group.key}
          group={group}
          expanded={expanded}
          toggle={() => toggleGroup(group.key, expanded)}
          rows={expanded && renderRows(rows, 'project')}
          more={group.nodes.length - rows.length}
          onMore={() => showMore(group.key)}
          start={start}
          props={props}
        />
      );
    });
  } else {
    body = groups.map((section) => {
      const rows = visibleRows(section, PAGE_SIZE);
      return (
        <Section
          key={section.key}
          section={section}
          rows={renderRows(rows, 'time')}
          more={section.nodes.length - rows.length}
          onMore={() => showMore(section.key)}
        />
      );
    });
  }
  const empty = !searching && !visible.some((n) => !n.blank);

  const scopeItems = [
    { id: 'all', label: '全部对话' },
    ...(agents.length ? [{ id: 'sep', type: 'separator' }] : []),
    ...agents.map(([id, count]) => ({
      id,
      icon: <Mark agent={id} />,
      label: (
        <span className="acs-menu-row">
          <span>{AGENTS[id] || id}</span>
          <span className="acs-count">{count}</span>
        </span>
      ),
    })),
  ];
  const viewItems = [
    { id: 'h-status', type: 'label', text: '状态' },
    ...STATUS.map((s) => ({ id: 'status:' + s.id, label: s.label })),
    { id: 'sep-1', type: 'separator' },
    { id: 'h-group', type: 'label', text: '分组方式' },
    ...groupOptions.map(({ value, label }) => ({ id: 'group:' + value, label })),
    { id: 'sep-2', type: 'separator' },
    { id: 'archived', label: '显示已归档' },
    ...(filtering ? [{ id: 'clear', label: '清除筛选' }] : []),
    { id: 'sep-3', type: 'separator' },
    { id: 'native', label: '改用 DSH 原生列表' },
  ];
  const viewSelected = [
    ...prefs.status.map((s) => 'status:' + s),
    'group:' + prefs.groupBy,
    ...(prefs.archived ? ['archived'] : []),
  ];
  const pickView = (id) => {
    if (id.startsWith('status:')) {
      const s = id.slice(7);
      setPrefs((p) => ({ status: p.status.includes(s) ? p.status.filter((x) => x !== s) : [...p.status, s] }));
    } else if (id.startsWith('group:')) {
      setPrefs({ groupBy: id.slice(6) });
      setMenu('');
    } else if (id === 'archived') setPrefs((p) => ({ archived: !p.archived }));
    else if (id === 'clear') {
      setPrefs({ scope: 'all', status: [] });
      setMenu('');
    } else if (id === 'native') setNativeList(true);
  };

  return (
    <div className="acs-root">
      <div className={'acs-header' + (searching ? ' is-searching' : '')}>
        {searching ? (
          <label className="acs-search">
            <IconSearchOutlineRegular size={14} aria-hidden="true" />
            <input
              ref={input}
              value={query}
              placeholder="搜索标题、项目或对话内容"
              aria-label="搜索会话"
              onChange={(e) => {
                setQuery(e.target.value.replaceAll('\0', ''));
                if (shown.search) setShown((s) => ({ ...s, search: 0 }));
              }}
              onKeyDown={(e) => {
                if (e.key === 'Escape') {
                  e.preventDefault();
                  setSearching(false);
                  setQuery('');
                }
              }}
            />
            <button
              type="button"
              className="acs-icon"
              aria-label="关闭搜索"
              onClick={() => {
                setSearching(false);
                setQuery('');
              }}
            >
              <IconCloseFillRegular size={12} />
            </button>
          </label>
        ) : (
          <>
            <Menu
              dense
              portal
              align="start"
              open={menu === 'scope'}
              onClose={() => setMenu('')}
              selectedId={prefs.scope}
              anchor={
                <button
                  type="button"
                  className="acs-scope"
                  aria-haspopup="menu"
                  aria-expanded={menu === 'scope'}
                  onClick={() => setMenu(menu === 'scope' ? '' : 'scope')}
                >
                  <span className="acs-scope-label">{scopeLabel}</span>
                  <IconChevronDownOutlineRegular size={12} aria-hidden="true" />
                  <span className="acs-scope-count">{total}</span>
                </button>
              }
              items={scopeItems}
              onSelect={(id) => {
                setPrefs({ scope: id });
                setMenu('');
              }}
            />
            <span className="acs-spacer" />
            <Tooltip label="搜索会话" side="bottom" delayMs={500} portal>
              <button type="button" className="acs-tool" aria-label="搜索会话" onClick={() => setSearching(true)}>
                <IconSearchOutlineRegular size={16} />
              </button>
            </Tooltip>
            <Menu
              dense
              portal
              align="end"
              open={menu === 'view'}
              onClose={() => setMenu('')}
              selectedIds={viewSelected}
              anchor={
                <button
                  type="button"
                  className={'acs-tool' + (filtering ? ' is-active' : '')}
                  aria-label="筛选与分组"
                  aria-haspopup="menu"
                  aria-expanded={menu === 'view'}
                  onClick={() => setMenu(menu === 'view' ? '' : 'view')}
                >
                  <IconSlidersTwoOutlineRegular size={16} />
                  {filtering && <span className="acs-tool-dot" />}
                </button>
              }
              items={viewItems}
              onSelect={pickView}
            />
          </>
        )}
      </div>
      <div ref={scroller?.bindScrollerRef} className="acs-list" data-sidebar-list-area="">
        <HoverCardGroup className="acs-tree">
          <div role="tree" aria-label="会话">
            {body}
          </div>
          {empty && (
            <div className="acs-empty">
              {filtering ? '没有符合筛选条件的对话' : '还没有对话'}
              {filtering && (
                <button type="button" className="acs-link" onClick={() => setPrefs({ scope: 'all', status: [] })}>
                  清除筛选
                </button>
              )}
            </div>
          )}
        </HoverCardGroup>
      </div>
    </div>
  );
}

export function registerAgentSidebar(ctx) {
  if (usesNativeList()) return;
  const Region = (props) => <AgentSidebar {...props} ctx={ctx} />;
  ctx.slots.inject('sidebar.workspaces', () =>
    ctx.slots.register({ name: 'sidebar.workspaces', priority: -10 }, Region),
  );
}
