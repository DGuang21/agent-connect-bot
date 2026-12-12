import React, { useEffect, useRef, useState } from 'react';
import { Menu } from '@deepseek-ai/dsh-client-ui-primitives';
import { rpc, useRequest, Status } from './requests.jsx';

const labels = {
  submitting: '提交中',
  accepted: '已接收',
  pendingInit: '启动中',
  running: '进行中',
  working: '进行中',
  suspended: '暂停',
  needs_attention: '待处理',
  completed: '已完成',
  failed: '失败',
  errored: '失败',
  stopped: '已停止',
  unknown: '状态待核实',
  interrupted: '已中断',
  shutdown: '已关闭',
  notFound: '未找到',
  timed_out: '超时',
  killed: '已终止',
  lost: '已断开',
  idle: '空闲',
  active: '进行中',
};
const info = (value) => (typeof value === 'object' ? JSON.stringify(value, null, 2) : value);
const text = (value) => labels[value] || value;
function useTool(sessionId, action, extra = {}, poll) {
  return useRequest('tools', { sessionId, action, ...extra }, poll);
}
function Title({ name, query }) {
  return (
    <>
      <div className="ac-bar">
        <strong>{name}</strong>
        <button disabled={query.busy} onClick={() => query.load()}>
          刷新
        </button>
      </div>
      <Status {...query} />
    </>
  );
}
function Confirm({ label, onConfirm, warning }) {
  const [armed, set] = useState(false);
  useEffect(() => {
    if (armed) {
      const t = setTimeout(() => set(false), 6500);
      return () => clearTimeout(t);
    }
  }, [armed]);
  return (
    <button
      className={armed ? 'ac-warn' : ''}
      title={warning}
      onClick={() => {
        set(!armed);
        if (armed) onConfirm();
      }}
    >
      {armed ? '确认' + label + '？' : label}
    </button>
  );
}
function Transcript({ sid, run, quote, child, side, provider }) {
  const [parent, setParent] = useState(false),
    [filter, setFilter] = useState(''),
    [limit, setLimit] = useState(24);
  const action = parent ? 'parent' : child ? 'child' : 'transcript';
  const [prior, setPrior] = useState([]),
    [cursor, setCursor] = useState();
  const query = useTool(sid, action, { child }, (v) =>
    ((side || child) && (v.status === 'active' || v.running)) || v.ready === false ? 2500 : 0,
  );
  const items = [...prior, ...(query.data?.items || [])];
  const hits = items.filter(
    (i) => !filter || (i.text + ' ' + (i.output || '')).toLowerCase().includes(filter.toLowerCase()),
  );
  const advance = prior.length ? cursor : query.data?.cursor;
  const older = async () => {
    if (action === 'transcript') await query.load({ older: true });
    else {
      const v = await run(action, { child, cursor: advance });
      if (v) {
        setPrior([...v.items, ...prior]);
        setCursor(v.cursor);
      }
    }
    setLimit((n) => n + 24);
  };
  return (
    <>
      <Title
        name={
          parent ? '分叉前的对话' : child ? query.data?.name || '子 Agent 记录' : side ? '侧聊' : '对话记录'
        }
        query={query}
      />
      {!child && !side && provider?.startsWith('codex') && (
        <button
          onClick={() => {
            setPrior([]);
            setCursor();
            setParent(!parent);
          }}
        >
          {parent ? '返回当前对话' : '查看分叉来源'}
        </button>
      )}
      <div className="ac-bar">
        <input
          type="search"
          aria-label="搜索对话"
          placeholder="搜索已载入的记录"
          value={filter}
          onChange={(e) => setFilter(e.target.value)}
        />
        <small>{hits.length} 条</small>
      </div>
      {hits.length > limit ? (
        <button onClick={() => setLimit((n) => n + 24)}>展开更早记录</button>
      ) : (
        (query.data?.more || advance != null) && (
          <button disabled={query.busy} onClick={older}>
            加载上一页
          </button>
        )
      )}
      {!hits.length && !query.busy && !query.error && (
        <small>{parent ? '未找到可读取的来源记录' : '暂无匹配记录'}</small>
      )}
      {hits.slice(-limit).map((i, index, arr) => (
        <article key={i.turn + ':' + i.id}>
          <small>{i.type === 'user_message' ? '你' : i.type === 'subagent' ? '子 Agent' : '助手'}</small>
          <div className="ac-prose">
            {i.text}
            {i.output && '\n' + i.output}
          </div>
          <div className="ac-bar">
            <button onClick={() => quote(i.text)}>引用</button>
            <button onClick={() => quote(i.text, true)}>复制</button>
            {!child &&
              !parent &&
              !side &&
              i.done &&
              provider?.startsWith('codex') &&
              arr[index + 1]?.turn !== i.turn && (
                <button onClick={() => run('fork', { turn: i.turn }, true)}>从此处分叉</button>
              )}
          </div>
        </article>
      ))}
    </>
  );
}
function Output({ sid, id }) {
  const row = useTool(sid, 'job', { id, op: 'watch' }, () => 1600);
  return (
    <>
      <Status {...row} />
      <pre>{row.data?.output || '正在等待输出…'}</pre>
    </>
  );
}
function Activity({ sid, run, quote }) {
  const [child, setChild] = useState(''),
    [watch, setWatch] = useState(''),
    [cursor, setCursor] = useState();
  const query = useTool(sid, 'activity', { cursor }, (v) =>
    !child &&
    (v.running ||
      v.jobs.some((j) => j.active) ||
      v.children.some((c) => ['working', 'running'].includes(c.status)))
      ? 4000
      : 0,
  );
  const d = query.data;
  const control = async (j, op) => {
    await run('job', { op, id: j.id, process: j.process, item: j.item, confirm: j.id });
    setWatch('');
    await query.load();
  };
  if (child)
    return (
      <>
        <button onClick={() => setChild('')}>‹ 返回任务</button>
        <Transcript {...{ sid, run, child, quote }} />
      </>
    );
  return (
    <>
      <Title name="子 Agent 与后台任务" query={query} />
      {d?.goal && (
        <article>
          目标<div className="ac-prose">{d.goal.objective || info(d.goal)}</div>
        </article>
      )}
      {d?.plan?.map((p, i) => (
        <div key={i}>
          {text(p.status)} · {p.step || p.content || p.title}
        </div>
      ))}
      {!!d?.children.length && <strong>子 Agent · {d.children.length}</strong>}
      {d?.children.map((a) => (
        <article key={a.id}>
          <div className="ac-bar">
            <strong>{a.path || (a.index != null ? '成员 ' + a.index : a.id.slice(-10))}</strong>
            <small>{text(a.status)}</small>
          </div>
          <small>{[a.model, a.effort, a.role].filter(Boolean).join(' · ')}</small>
          <div className="ac-prose">{a.prompt}</div>
          {a.message && <div className="ac-prose">{info(a.message)}</div>}
          <div className="ac-bar">
            <button onClick={() => setChild(a.id)}>查看记录</button>
            {a.message && <button onClick={() => quote(info(a.message))}>引用结果</button>}
          </div>
        </article>
      ))}
      <strong>任务 · {d?.jobs.length || 0}</strong>
      {d?.note && <small>{d.note}</small>}
      {d?.jobs.map((j) => (
        <article key={j.id}>
          <div className="ac-bar">
            <strong>{j.kind === 'terminal' ? '终端' : j.kind === 'subagent' ? '子 Agent' : j.kind}</strong>
            <small>
              {j.background ? '后台 · ' : ''}
              {text(j.status)} {j.cpu != null && ' · CPU ' + Number(j.cpu).toFixed(1) + '%'}
            </small>
          </div>
          <code>{j.command || j.task}</code>
          <small>{j.cwd}</small>
          {!!j.message && <div className="ac-prose">{info(j.message)}</div>}
          {j.active && (
            <div className="ac-bar">
              {!j.process && (
                <button onClick={() => setWatch(watch === j.id ? '' : j.id)}>
                  {watch === j.id ? '收起' : '查看输出'}
                </button>
              )}
              {!j.process && !j.background && (
                <button onClick={() => control(j, 'background')}>转入后台</button>
              )}
              <Confirm label="停止" onConfirm={() => control(j, 'stop')} />
            </div>
          )}
          {j.active && watch === j.id && <Output sid={sid} id={j.id} />}
        </article>
      ))}
      <div className="ac-bar">
        {cursor && <button onClick={() => setCursor()}>首页</button>}
        {d?.cursor && <button onClick={() => setCursor(d.cursor)}>下一页</button>}
      </div>
    </>
  );
}
function Destination({ devices, value, choose }) {
  return (
    <select aria-label="目标 Agent" value={value} onChange={(e) => choose(e.target.value)}>
      <option value="">选择目标 Agent</option>
      {devices
        ?.filter((d) => d.online)
        .map((d) => (
          <option key={d.id} value={d.id}>
            {d.label}
          </option>
        ))}
    </select>
  );
}
function Tasks({ sid, run, open, quote }) {
  const devices = useRequest('targets', {}),
    query = useTool(sid, 'tasks', {}, (v) =>
      v.some((t) => ['accepted', 'running', 'submitting'].includes(t.status)) ? 5000 : 0,
    );
  const [deviceId, setDevice] = useState(''),
    [cwd, setCwd] = useState(''),
    [prompt, setPrompt] = useState(''),
    [all, setAll] = useState(false);
  const intent = useRef({});
  const projects = devices.data?.devices.find((d) => d.id === deviceId)?.projects || [];
  const dispatch = async () => {
    const key = JSON.stringify([deviceId, cwd, prompt]);
    if (intent.current.key !== key) intent.current = { key, id: crypto.randomUUID() };
    const res = await run('dispatchTask', { deviceId, cwd, text: prompt, requestKey: intent.current.id });
    if (res) {
      setPrompt('');
      intent.current = {};
    }
    await query.load();
  };
  const rows = query.data?.filter((t) => all || t.source === sid || t.target === sid);
  return (
    <>
      <Title name="任务调度" query={query} />
      <Status {...devices} />
      <Destination
        devices={devices.data?.devices}
        value={deviceId}
        choose={(id) => {
          setDevice(id);
          setCwd(devices.data?.devices.find((d) => d.id === id)?.projects[0] || '');
        }}
      />
      <input
        aria-label="目标项目"
        placeholder="目标设备的项目绝对路径"
        list="ac-projects"
        value={cwd}
        onChange={(e) => setCwd(e.target.value)}
      />
      <datalist id="ac-projects">
        {projects.map((p) => (
          <option key={p} value={p} />
        ))}
      </datalist>
      <textarea
        rows={4}
        placeholder="要派发的任务"
        value={prompt}
        onChange={(e) => setPrompt(e.target.value)}
      />
      <button
        className="ac-primary"
        disabled={!deviceId || !cwd.startsWith('/') || !prompt.trim()}
        onClick={dispatch}
      >
        派发到所选设备
      </button>
      <div className="ac-bar">
        <strong>{all ? '全部任务' : '本对话任务'}</strong>
        <button onClick={() => setAll(!all)}>{all ? '仅本对话' : '查看全部'}</button>
      </div>
      {!rows?.length && <small>暂无任务</small>}
      {rows?.map((t) => (
        <article key={t.id}>
          <div className="ac-bar">
            <b>{t.deviceName}</b>
            <small>{text(t.status)}</small>
          </div>
          <small>{t.cwd}</small>
          <div className="ac-prose">{t.prompt}</div>
          {(t.summary || t.error) && <div className="ac-prose">{t.summary || t.error}</div>}
          <div className="ac-bar">
            {t.target && t.target !== sid && (
              <button onClick={() => open(t.target)}>
                {t.status === 'needs_attention' ? '前往处理' : '打开结果'}
              </button>
            )}
            {t.source && t.source !== sid && !t.source.startsWith('assistant:') && (
              <button onClick={() => open(t.source)}>来源</button>
            )}
            {t.summary && <button onClick={() => quote(t.summary)}>引用结果</button>}
          </div>
        </article>
      ))}
    </>
  );
}
function Assistant({ sid, run, quote, open, cap }) {
  const [side, setSide] = useState(''),
    [deviceId, setDevice] = useState(cap.deviceId),
    [mode, setMode] = useState('summary');
  const [value, setValue] = useState(''),
    [preview, setPreview] = useState();
  const cross = deviceId && deviceId !== cap.deviceId;
  const send = async (handoff) => {
    const result = await run(
      handoff ? 'handoff' : 'sideSend',
      { deviceId, mode, text: value, side: side || undefined, requestKey: crypto.randomUUID() },
      handoff,
    );
    if (result?.id && !handoff) {
      setSide(result.id);
      setValue('');
    }
  };
  return (
    <>
      <strong>侧聊与接手</strong>
      <small>{cap.cwd} · 目标设备需要能访问该目录</small>
      {!side && (
        <>
          <Destination devices={cap.targets} value={deviceId} choose={setDevice} />
          {cross && (
            <>
              <select aria-label="传递上下文" value={mode} onChange={(e) => setMode(e.target.value)}>
                <option value="summary">传递摘要</option>
                <option value="full">传递完整上下文</option>
              </select>
              <button onClick={async () => setPreview(await run('handoffPreview'))}>查看传递范围</button>
              {preview && (
                <small>
                  {preview.turns} 轮 · 约 {preview[mode]} 字符
                </small>
              )}
            </>
          )}
        </>
      )}
      <textarea
        placeholder="给所选 Agent 的消息"
        rows={3}
        value={value}
        onChange={(e) => setValue(e.target.value)}
      />
      <div className="ac-bar">
        <button className="ac-primary" disabled={!deviceId || !value.trim()} onClick={() => send(false)}>
          {side ? '继续侧聊' : '发送到侧聊'}
        </button>
        {!side && cross && <Confirm label="交给该 Agent 接手" onConfirm={() => send(true)} />}
        {side && (
          <>
            <button onClick={() => open(side)}>打开</button>
            <button onClick={() => setSide('')}>另开侧聊</button>
          </>
        )}
      </div>
      {side && <Transcript key={side} sid={side} side {...{ run, quote }} />}
    </>
  );
}
function Artifact({ run }) {
  const [path, setPath] = useState(''),
    [file, setFile] = useState();
  const read = async () => {
    const v = await run('artifact', { path });
    if (!v) return;
    if (/^image\/(png|jpeg|gif|webp)$/i.test(v.mime))
      return setFile(<img alt={path} src={'data:' + v.mime + ';base64,' + v.dataBase64} />);
    const body = new TextDecoder().decode(Uint8Array.from(atob(v.dataBase64), (s) => s.charCodeAt(0)));
    setFile(
      <pre>
        {body.slice(0, 150000)}
        {body.length > 150000 && '…'}
      </pre>,
    );
  };
  return (
    <>
      <strong>项目文件预览</strong>
      <div className="ac-bar">
        <input
          placeholder="项目中的文件路径"
          value={path}
          onChange={(e) => {
            setPath(e.target.value);
            setFile(null);
          }}
        />
        <button disabled={!path.trim()} onClick={read}>
          读取
        </button>
      </div>
      {file}
    </>
  );
}
function Controls({ cap, run }) {
  const [c, set] = useState(cap.controls || {}),
    [target, type] = useState('uncommittedChanges'),
    [arg, setArg] = useState(''),
    [turns, setTurns] = useState(1);
  const [servers, show] = useState(),
    [done, setDone] = useState('');
  const change = (k, v) => {
    set({ ...c, [k]: v });
    setDone('');
  };
  const can = (key) => cap.actions?.includes(key);
  return (
    <>
      <strong>发送选项</strong>
      {cap.readOnly && <small>{cap.readOnly}</small>}
      {[
        ['permission', '权限', cap.permissions],
        ['mode', '模式', cap.modes],
        ['skillName', '技能', cap.skills],
      ].map(([key, label, options]) =>
        options?.length ? (
          <label key={key}>
            {label}
            <select value={c[key] || ''} onChange={(e) => change(key, e.target.value)}>
              <option value="">沿用默认</option>
              {options.map((o) => (
                <option key={o.id || o.name} value={o.id || o.name} title={o.detail || o.description}>
                  {o.name}
                </option>
              ))}
            </select>
          </label>
        ) : null,
      )}
      <small>{cap.permissions?.find((p) => p.id === c.permission)?.detail}</small>
      {cap.plan && (
        <label>
          <input type="checkbox" checked={!!c.plan} onChange={(e) => change('plan', e.target.checked)} />
          下一条使用计划模式
        </label>
      )}
      {cap.goal && (
        <input
          value={c.goal || ''}
          onChange={(e) => change('goal', e.target.value)}
          placeholder={cap.goalValue?.objective || '下一条设置持续目标'}
        />
      )}
      <button
        className="ac-primary"
        onClick={async () => {
          if (await run('controls', c)) setDone('已应用。技能、计划和目标只随下一条消息发送。');
        }}
      >
        应用到对话
      </button>
      {done && <small>{done}</small>}
      <button onClick={async () => show(await run('mcpStatus'))}>查看 MCP 服务</button>
      {servers && (
        <>
          <small>
            {servers.supported ? '已加载 ' + servers.servers.length + ' 个服务' : '当前设备未提供 MCP 状态'}
          </small>
          {servers.servers.map((s) => (
            <div key={s.name}>
              {s.name} · {s.status} · {s.tools} 个工具
            </div>
          ))}
        </>
      )}
      {cap.review && (
        <>
          <strong>代码审查</strong>
          <select
            aria-label="审查范围"
            value={target}
            onChange={(e) => {
              type(e.target.value);
              setArg('');
            }}
          >
            <option value="uncommittedChanges">未提交更改</option>
            <option value="baseBranch">对比分支</option>
            <option value="commit">指定提交</option>
            <option value="custom">自定义要求</option>
          </select>
          {target !== 'uncommittedChanges' && (
            <input
              placeholder="分支名、提交哈希或要求"
              value={arg}
              onChange={(e) => setArg(e.target.value)}
            />
          )}
          <button
            onClick={() =>
              run('review', { target: { type: target, branch: arg, sha: arg, instructions: arg } })
            }
          >
            开始审查
          </button>
        </>
      )}
      {cap.provider !== 'deepseek' && <Artifact run={run} />}
      <strong>管理对话</strong>
      {cap.rollback && (
        <div className="ac-bar">
          <input
            aria-label="回退轮数"
            type="number"
            min={1}
            max={100}
            value={turns}
            onChange={(e) => setTurns(Number(e.target.value))}
          />
          <Confirm label={'回退 ' + turns + ' 轮'} onConfirm={() => run('rollback', { turns })} />
        </div>
      )}
      <div className="ac-bar">
        {cap.compact && <button onClick={() => run('compact')}>压缩上下文</button>}
        {can('fork') && <button onClick={() => run('fork', {}, true)}>分叉</button>}
        {can('archive') && <Confirm label="归档" onConfirm={() => run('archive')} />}
        {can('delete') && <Confirm label="删除对话" onConfirm={() => run('delete')} />}
      </div>
    </>
  );
}
function Details(props) {
  const query = useTool(props.sid, 'capabilities');
  const Body = props.kind === 'ac-side' ? Assistant : Controls;
  return (
    <>
      <Status {...query} />
      {query.data && <Body {...props} cap={query.data} />}
    </>
  );
}

export function StudioPane({ sessionId: sid, ctx, kind }) {
  const [error, report] = useState(''),
    [busy, setBusy] = useState(false),
    lock = useRef(false);
  const open = (id) => ctx.uiWorkspace.openSession(id);
  const run = async (action, extra = {}, navigate = false) => {
    if (lock.current) return;
    lock.current = true;
    setBusy(true);
    report('');
    try {
      const value = await rpc('tools', {
        action,
        sessionId: sid,
        ...extra,
        ...(['archive', 'delete', 'rollback'].includes(action) && { confirm: sid }),
      });
      if (navigate && value?.id) open(value.id);
      return value;
    } catch (e) {
      report(e.message);
    } finally {
      lock.current = false;
      setBusy(false);
    }
  };
  const quote = async (s, copy) => {
    try {
      const input = ctx.conversation.input.for(ctx.sessions.binding(sid).ctx);
      if (!copy && input.insertQuote(s)) {
        input.focus();
        return;
      }
      await navigator.clipboard.writeText(s);
      report('已复制');
    } catch (e) {
      report(e.message);
    }
  };
  const provider = ctx.sessions.list.getSnapshot().byId[sid]?.projectionValues?.agentConnectOrigin?.provider;
  const Body =
    { 'ac-tasks': Tasks, 'ac-history': Transcript, 'ac-activity': Activity, 'ac-ai': Direct }[kind] ||
    Details;
  return (
    <section className="ac-tools ac-pane">
      {error && (
        <div role="alert" onClick={() => report('')}>
          {error}
        </div>
      )}
      <fieldset disabled={busy}>
        <Body {...{ sid, ctx, kind, run, open, quote, provider }} />
      </fieldset>
    </section>
  );
}

const tabs = [
  ['ac-tasks', '任务调度'],
  ['ac-activity', '子 Agent 与后台任务'],
  ['ac-history', '记录与引用'],
  ['ac-side', '侧聊与接手'],
  ['ac-controls', '对话工具'],
  ['ac-ai', 'AI 直连'],
];
export function registerStudio(ctx) {
  for (const [kind, label] of tabs) {
    const id = 'agent-connect.' + kind;
    ctx.effect(() =>
      ctx.sidebarRightTabs.register({ id, kind, multiple: false, priority: 'extension', title: () => label }),
    );
    ctx.slots.inject('sidebar.right.pane.tab', () =>
      ctx.slots.register(
        {
          name: 'sidebar.right.pane.tab',
          key: id,
          inject: (sessionId) => ({ sessionId }),
        },
        ({ sessionId }) => <StudioPane key={sessionId} {...{ sessionId, kind, ctx }} />,
      ),
    );
  }
  ctx.slots.inject('conversation.session.header.actions', () =>
    ctx.slots.register(
      {
        name: 'conversation.session.header.actions',
        id: 'agent-connect.actions',
        order: 19,
      },
      function Launcher({ sessionId }) {
        const [show, set] = useState(false);
        const imported = sessionId?.startsWith('agent-connect-');
        const options = tabs.filter(([k]) => imported || k === 'ac-tasks' || k === 'ac-ai');
        if (!imported) options.push(['terminal', '本机终端']);
        return (
          <Menu
            dense
            portal
            open={show}
            onClose={() => set(false)}
            align="end"
            anchor={
              <button
                type="button"
                className="ac-seat"
                aria-haspopup="menu"
                aria-expanded={show}
                onClick={() => set(!show)}
              >
                调度 ▾
              </button>
            }
            items={options.map(([id, label]) => ({ id, label }))}
            onSelect={(id) => {
              set(false);
              ctx.sidebarRight.openTab(id);
            }}
          />
        );
      },
    ),
  );
}
function Direct({ run, quote }) {
  const [chat, select] = useState(''),
    [profile, choose] = useState(''),
    [prompt, input] = useState(''),
    [allowTools, allow] = useState(false);
  const q = useTool(undefined, 'ai', { op: 'list', chat }, (v) => (v.running ? 1500 : 0));
  const d = q.data;
  const request = async (op, extra = {}) => {
    const r = await run('ai', { op, profile, chat, ...extra });
    if (!r) return;
    if (op === 'send') input('');
    if (chat !== r.id) select(r.id);
    else await q.load();
  };
  return (
    <>
      <Title name="AI 直连" query={q} />
      <select aria-label="选择对话" value={chat} onChange={(e) => select(e.target.value)}>
        <option value="">新对话</option>
        {d?.chats.map((c) => (
          <option key={c.id} value={c.id}>
            {c.title}
          </option>
        ))}
      </select>
      {!chat && (
        <select aria-label="直连模型" value={profile} onChange={(e) => choose(e.target.value)}>
          <option value="">选择模型</option>
          {d?.profiles.map((p) => (
            <option key={p.id} value={p.id}>
              {p.name} · {p.model}
            </option>
          ))}
        </select>
      )}
      {!d?.profiles.length && <small>先在设置的「连接与调度」添加兼容 OpenAI 的模型。</small>}
      {d?.items.map((i) => (
        <article key={i.id}>
          <small>{i.name || i.role}</small>
          <div className="ac-prose">{i.text}</div>
          {i.text && <button onClick={() => quote(i.text)}>引用</button>}
        </article>
      ))}
      {d?.approval && (
        <article>
          <strong>批准派发任务？</strong>
          <pre>{info(d.approval.task)}</pre>
          <div className="ac-bar">
            {['approve', 'decline'].map((op) => (
              <button key={op} onClick={() => request(op, { token: d.approval.token })}>
                {op === 'approve' ? '批准' : '拒绝'}
              </button>
            ))}
          </div>
        </article>
      )}
      {d?.error && <div role="alert">{d.error}</div>}
      <label>
        <input type="checkbox" checked={allowTools} onChange={(e) => allow(e.target.checked)} />
        允许本轮模型读取设备、项目和对话，派发前需确认
      </label>
      <textarea
        rows={4}
        placeholder="消息会发往所选模型的服务商"
        value={prompt}
        onChange={(e) => input(e.target.value)}
      />
      <div className="ac-bar">
        {d?.running ? (
          <button onClick={() => request('stop')}>停止</button>
        ) : (
          <>
            <button
              className="ac-primary"
              disabled={(!chat && !profile) || !prompt.trim()}
              onClick={() => request('send', { text: prompt, allowTools })}
            >
              发送
            </button>
            {chat && <Confirm label="删除此对话" onConfirm={() => request('delete')} />}
          </>
        )}
      </div>
    </>
  );
}
function Local({ id, run }) {
  const q = useTool(undefined, 'localGet', { id }),
    data = q.data;
  if (!data) return <Status {...q} />;
  return (
    <form
      className="ac-stack"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = new FormData(e.currentTarget);
        if (
          await run('localSave', {
            id,
            path: f.get('path'),
            args: f.get('args'),
            fullAccess: f.has('full'),
            ...(f.has('replace') && { env: f.get('env') }),
          })
        )
          await q.load();
      }}
    >
      <label>
        可执行文件
        <input name="path" defaultValue={data.path} placeholder="留空自动发现" />
      </label>
      <label>
        额外启动参数
        <input name="args" defaultValue={(data.args || []).map((v) => JSON.stringify(v)).join(' ')} />
      </label>
      <label>
        <input name="full" type="checkbox" defaultChecked={data.fullAccess} />
        完全访问本机文件和网络
      </label>
      <small>当前环境变量 · {data.envNames.join('、') || '无'}</small>
      <label>
        <input type="checkbox" name="replace" />
        替换环境变量，留空会清除
      </label>
      <textarea name="env" placeholder="每行 KEY=VALUE" autoComplete="off" />
      <button>保存并重载本机配置</button>
    </form>
  );
}
function Phone({ run }) {
  const q = useTool(undefined, 'phoneState', {}, (v) => (v.enabled ? 3500 : 0)),
    d = q.data;
  const [registrationKey, setKey] = useState('');
  const act = async (op, deviceId) => {
    await run('phone', { op, deviceId, ...(op === 'enable' && { registrationKey }) });
    setKey('');
    await q.load();
  };
  return (
    <>
      <Title name="手机连接" query={q} />
      <small>
        {d?.status} {d?.server}
      </small>
      {d?.enabled ? (
        <>
          <div className="ac-bar">
            <button disabled={!d.connected} onClick={() => act('pair')}>
              生成配对二维码
            </button>
            <Confirm label="停用手机连接" onConfirm={() => act('disable')} />
          </div>
          {d.image && <img width="208" alt="手机配对二维码" src={'data:image/png;base64,' + d.image} />}
          {d.devices?.map((v) => (
            <div className="ac-bar" key={v.id}>
              {v.name} · {v.online ? '在线' : '离线'}
              <Confirm label="移除设备" onConfirm={() => act('revoke', v.id)} />
            </div>
          ))}
        </>
      ) : (
        <div className="ac-bar">
          <input
            placeholder="中继注册密钥"
            type="password"
            value={registrationKey}
            onChange={(e) => setKey(e.target.value)}
          />
          <button onClick={() => act('enable')}>启用</button>
        </div>
      )}
    </>
  );
}
function Profiles({ run }) {
  const q = useTool(undefined, 'ai', { op: 'list' });
  return (
    <>
      <Title name="AI 直连模型" query={q} />
      {q.data?.profiles.map((p) => (
        <div className="ac-bar" key={p.id}>
          {p.name} · {p.model}
          <Confirm
            label="移除模型"
            onConfirm={async () => {
              await run('ai', { op: 'remove', profile: p.id });
              await q.load();
            }}
          />
        </div>
      ))}
      <form
        className="ac-stack"
        onSubmit={async (e) => {
          e.preventDefault();
          const f = e.currentTarget;
          if (await run('ai', { op: 'profile', ...Object.fromEntries(new FormData(f)) })) {
            f.reset();
            await q.load();
          }
        }}
      >
        <input required name="name" placeholder="显示名称" />
        <input required type="url" name="url" placeholder="兼容 OpenAI 的 API 地址，包含 /v1" />
        <input required name="model" placeholder="模型 ID" />
        <input type="password" autoComplete="new-password" name="secret" placeholder="API Key" />
        <button>添加模型</button>
      </form>
    </>
  );
}
function Access({ run }) {
  const q = useTool(undefined, 'access'),
    d = q.data;
  if (!d) return <Status {...q} />;
  return (
    <form
      className="ac-stack"
      onSubmit={async (e) => {
        e.preventDefault();
        const f = new FormData(e.currentTarget);
        if (
          await run('accessSave', {
            enabled: f.has('enabled'),
            tasks: f.has('tasks'),
            dispatch: f.has('dispatch'),
          })
        )
          await q.load();
      }}
    >
      <strong>调度权限</strong>
      <label>
        <input type="checkbox" name="dispatch" defaultChecked={d.textDispatch} />
        允许对话发起调度请求
      </label>
      <label>
        <input type="checkbox" name="enabled" defaultChecked={d.ai?.enabled} />
        允许外部 MCP 客户端读取设备、项目和对话
      </label>
      <label>
        <input type="checkbox" name="tasks" defaultChecked={d.tasksAllowed} />
        允许外部 MCP 创建任务
      </label>
      <div className="ac-bar">
        <button>保存权限</button>
        {d.ai?.enabled && (
          <button type="button" onClick={() => run('mcpCopy')}>
            复制含密钥的 MCP 配置
          </button>
        )}
      </div>
    </form>
  );
}
export function Advanced() {
  const [note, show] = useState(''),
    [busy, set] = useState(false),
    [page, pick] = useState('access');
  const run = async (action, extra) => {
    if (busy) return;
    set(true);
    show('');
    try {
      await rpc('tools', { action, ...extra });
      show(action === 'mcpCopy' ? '已复制，请妥善保管' : '已提交');
      return true;
    } catch (e) {
      show(e.message);
    } finally {
      set(false);
    }
  };
  const Body = { access: Access, models: Profiles, phone: Phone }[page] || Local;
  return (
    <section className="ac-panel ac-tools">
      <h2>连接与调度</h2>
      <div className="ac-bar">
        {[
          ['access', '权限'],
          ['models', '直连模型'],
          ['phone', '手机连接'],
          ['codex-local', '本机 Codex'],
          ['claude', 'Claude Code'],
        ].map(([id, label]) => (
          <button
            key={id}
            aria-pressed={id === page}
            onClick={() => {
              pick(id);
              show('');
            }}
          >
            {label}
          </button>
        ))}
      </div>
      <fieldset disabled={busy}>
        <Body key={page} id={page} run={run} />
      </fieldset>
      <div role="status">{note}</div>
    </section>
  );
}
export function Trends({ data, refresh }) {
  const [note, set] = useState('');
  const days = data.days?.slice(-30) || [],
    peak = Math.max(1, ...days.map((d) => d.total));
  return (
    <div className="ac-tools">
      {data.estimate && (
        <div>
          估算费用 {data.estimate} · 已计价 {data.priced.toLocaleString()} Token
        </div>
      )}
      {!!days.length && (
        <>
          <strong>每日用量 · 最近 {days.length} 天</strong>
          <div className="ac-days">
            {days.map((d) => (
              <i
                key={d.date}
                style={{ height: Math.max(2, (d.total / peak) * 100) + '%' }}
                title={new Date(d.date * 1000).toLocaleDateString() + ' · ' + d.total.toLocaleString()}
              />
            ))}
          </div>
          <div className="ac-bar">
            <small>{new Date(days[0].date * 1000).toLocaleDateString()}</small>
            <small>{new Date(days.at(-1).date * 1000).toLocaleDateString()}</small>
          </div>
        </>
      )}
      {[
        ['channels', '渠道'],
        ['models', '模型'],
      ].map(
        ([k, name]) =>
          !!data[k]?.length && (
            <details key={k}>
              <summary>按{name}统计</summary>
              {data[k].map((v) => (
                <div className="ac-bar" key={v.name}>
                  <span>{v.name}</span>
                  <small>
                    {v.total.toLocaleString()} {v.estimate}
                  </small>
                </div>
              ))}
            </details>
          ),
      )}
      {!!data.mappings?.length && (
        <details>
          <summary>模型计价映射</summary>
          {data.mappings.map(({ key, value }) => (
            <form
              key={key}
              className="ac-bar"
              onSubmit={async (e) => {
                e.preventDefault();
                const pos = key.indexOf('|');
                try {
                  await rpc('tools', {
                    action: 'mapModel',
                    provider: key.slice(0, pos),
                    raw: key.slice(pos + 1),
                    target: new FormData(e.currentTarget).get('target').trim(),
                  });
                  set('已更新');
                  await refresh();
                } catch (e) {
                  set(e.message);
                }
              }}
            >
              <small>{key}</small>
              <input name="target" placeholder="计价模型，留空重置" defaultValue={value} />
              <button>保存</button>
            </form>
          ))}
          <div role="status">{note}</div>
        </details>
      )}
    </div>
  );
}
