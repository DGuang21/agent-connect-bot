import { useState } from 'react';
import { ActivityIndicator, Pressable, ScrollView, Text, TextInput, View } from 'react-native';
import * as DocumentPicker from 'expo-document-picker';
import { File } from 'expo-file-system';
import * as Crypto from 'expo-crypto';
import type { AgentCapabilities, Attachment, SendOptions } from '../core/agent';
import { useRelay } from '../relay/context';
import { Action, IconButton, Sheet, m } from './components';
import { Icon } from './icon';
import { usePalette } from './theme';
import { useAction } from './relay-hooks';

type Panel = '' | 'tools' | 'model' | 'permission' | 'mode' | 'skill' | 'goal' | 'mcp';
export function ComposerTools({ chat, caps, options, change, draft, setDraft, currentModel, currentPermission }: { chat: string; caps: AgentCapabilities | null; options: SendOptions; change(value: SendOptions): void; draft: string; setDraft(value: string): void; currentModel?: string; currentPermission?: string }) {
  const p = usePalette(), { canOperate, request, state } = useRelay(), { busy, run } = useAction();
  const [panel, setPanel] = useState<Panel>(''), [query, setQuery] = useState(''), [goal, setGoal] = useState('');
  const [mcp, setMCP] = useState<{ supported: boolean; dispatch: boolean; servers: { name: string; status: string; tools: number }[] } | null>(null);
  const open = (value: Panel) => { setPanel(value); setQuery(''); if (value === 'goal') setGoal(options.goal || ''); if (value === 'mcp') { setMCP(null); void run('mcp', async () => setMCP(await request('mcpStatus', { key: chat }))); } };
  const patch = (value: Partial<SendOptions>) => change({ ...options, ...value });
  const addFile = () => void run('attachment', async () => {
    setPanel('');
    const result = await DocumentPicker.getDocumentAsync({ type: caps?.files ? '*/*' : 'image/*', multiple: true, copyToCacheDirectory: true });
    if (result.canceled) return;
    const additions: Attachment[] = [];
    if ((options.attachments?.length || 0) + result.assets.length > 8) throw new Error('最多添加 8 个附件');
    for (const asset of result.assets) {
      const file = new File(asset.uri);
      try {
        if (file.size > 8 * 1024 * 1024) throw new Error(`${asset.name} 超过 8 MB`);
        const mime = asset.mimeType || file.type || 'application/octet-stream', image = mime.startsWith('image/');
        if (image && !caps?.images || !image && !caps?.files) throw new Error('当前 Agent 不支持这个附件类型');
        // The client accepts binary images and text documents. Never coerce a
        // binary document into corrupt prompt text or infer its contents.
        if (!image && !mime.startsWith('text/') && !/json|javascript|xml|yaml/.test(mime) && !/\.(md|txt|log|csv|json|ts|tsx|js|jsx|py|swift|go|rs|yaml|yml|html|css|sh|sql)$/i.test(asset.name)) throw new Error('这个 Agent 的文件入口仅接受文本文件或图片');
        const value: Attachment = { id: Crypto.randomUUID(), name: asset.name, mime, size: file.size };
        if (image) value.data = await file.base64(); else value.text = await file.text();
        additions.push(value);
      } finally { if (file.exists) file.delete(); }
    }
    patch({ attachments: [...(options.attachments || []), ...additions] });
  });
  const tools = [
    ...(caps?.models.length ? [{ id: 'model', label: '切换模型', detail: '选择本次消息使用的模型', icon: 'sliders' as const, action: () => open('model') }] : []),
    ...(caps?.permissions?.length ? [{ id: 'permissions', label: '权限', detail: '跟随 Agent 的权限选项', icon: 'check' as const, action: () => open('permission') }] : []),
    ...(caps?.images || caps?.files ? [{ id: 'attach', label: '添加附件', detail: '从文件中选择图片或文档', icon: 'paperclip' as const, action: addFile }] : []),
    ...(caps?.skills.length ? [{ id: 'skills', label: '使用 Skill', detail: `${caps.skills.length} 个可用技能`, icon: 'skill' as const, action: () => open('skill') }] : []),
    ...(caps?.modes.length ? [{ id: 'mode', label: '工作模式', detail: '选择 Agent 的执行方式', icon: 'bolt' as const, action: () => open('mode') }] : []),
    ...(caps?.plan ? [{ id: 'plan', label: options.plan ? '关闭 Plan' : '先制定计划', detail: '启用 Plan', icon: 'filter' as const, action: () => { patch({ plan: !options.plan }); setPanel(''); } }] : []),
    ...(caps?.goal ? [{ id: 'goal', label: '设置 Goal', detail: '持续推进一个目标', icon: 'target' as const, action: () => open('goal') }] : []),
    ...(state.workspace.features.includes('mcpStatus') ? [{ id: 'mcp', label: 'MCP 与调度', detail: '查看当前 Agent 的工具连接', icon: 'mcp' as const, action: () => open('mcp') }] : []),
  ];
  const slash = draft.match(/^\/([^\s]*)$/), commands = slash ? tools.filter(t => t.id.includes(slash[1].toLowerCase()) || t.label.includes(slash[1])) : [];
  const choices = panel === 'model' ? caps?.models : panel === 'permission' ? caps?.permissions : panel === 'mode' ? caps?.modes : panel === 'skill' ? caps?.skills.map(s => ({ id: s.name, name: s.name, description: s.description })) : [];
  // The current model and permission are real rows (marked 当前), not an abstract "keep" entry.
  const current = panel === 'model' ? currentModel : panel === 'permission' ? currentPermission : undefined;
  const value = (panel === 'model' ? options.model : panel === 'permission' ? options.permission : panel === 'mode' ? options.mode : options.skill?.name) || current;
  const choose = (id: string) => { const keep = !id || id === current; patch(panel === 'skill' ? { skill: caps?.skills.find(s => s.name === id) } : panel === 'model' ? { model: keep ? undefined : id } : panel === 'permission' ? { permission: keep ? undefined : id } : { mode: id || undefined }); setPanel(''); };
  return <>
    {canOperate && !!commands.length && <View style={{ borderBottomWidth: .5, borderBottomColor: p.line, paddingBottom: 8 }}><ScrollView style={{ maxHeight: 180 }} keyboardShouldPersistTaps="handled">{commands.map(t => <Pressable key={t.id} onPress={() => { setDraft(''); t.action(); }} style={[m.row, { padding: 10 }]}><Icon name={t.icon} size={16} /><Text style={{ color: p.text, flex: 1, fontSize: 13 }}>{t.label}</Text><Text style={{ color: p.faint, fontSize: 11 }}>/{t.id}</Text></Pressable>)}</ScrollView></View>}
    {!!options.attachments?.length && <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={{ gap: 8 }}>{options.attachments.map(a => <Pressable accessibilityLabel={`移除附件 ${a.name}`} key={a.id} onPress={() => patch({ attachments: options.attachments?.filter(v => v.id !== a.id) })} style={[m.row, { padding: 9, backgroundColor: p.soft, borderRadius: 10, gap: 6 }]}><Icon name="paperclip" size={12} /><Text numberOfLines={1} style={{ color: p.text, fontSize: 11, maxWidth: 150 }}>{a.name}</Text><Icon name="close" size={9} /></Pressable>)}</ScrollView>}
    <View style={[m.row, { gap: 4 }]}><IconButton name="plus" label="附件、技能与工具" disabled={!canOperate || !tools.length || !!busy} onPress={() => open('tools')} size={19} />
      <Pressable accessibilityRole="button" accessibilityLabel="切换模型" disabled={!canOperate || !caps?.models.length} onPress={() => open('model')} style={[m.row, { flex: 1, gap: 5, minHeight: 40 }]}><Text numberOfLines={1} style={{ color: p.secondary, fontSize: 12, flexShrink: 1 }}>{caps?.models.find(m => m.id === (options.model || currentModel))?.name || options.model || currentModel || '选择模型'}</Text>{!!caps?.models.length && <Icon name="down" size={9} />}</Pressable>
      {!!caps?.permissions?.length && <Pressable accessibilityLabel="选择权限" disabled={!canOperate} onPress={() => open('permission')} style={{ padding: 9, borderRadius: 9, backgroundColor: options.permission ? p.accentSoft : p.soft }}><Text numberOfLines={1} style={{ color: options.permission ? p.accent : p.secondary, fontSize: 11 }}>{caps.permissions.find(v => v.id === (options.permission || currentPermission))?.name || '权限'}</Text></Pressable>}
    </View>
    {(options.skill || options.plan || options.goal || options.mode) && <ScrollView horizontal contentContainerStyle={{ gap: 6 }} showsHorizontalScrollIndicator={false}>{[
      options.skill && { label: options.skill.name, clear: () => patch({ skill: undefined }) }, options.plan && { label: 'Plan', clear: () => patch({ plan: false }) }, options.goal && { label: 'Goal', clear: () => patch({ goal: undefined }) }, options.mode && { label: caps?.modes.find(v => v.id === options.mode)?.name || options.mode, clear: () => patch({ mode: undefined }) },
    ].filter(Boolean).map((tag: any) => <Pressable key={tag.label} onPress={tag.clear} style={[m.row, { gap: 5, padding: 7, backgroundColor: p.accentSoft, borderRadius: 8 }]}><Text style={{ color: p.accent, fontSize: 11 }}>{tag.label}</Text><Icon name="close" size={8} color={p.accent} /></Pressable>)}</ScrollView>}
    <Sheet visible={!!panel && canOperate} title={({ tools: '为任务添加能力', model: '选择模型', permission: '权限', mode: '工作模式', skill: '选择 Skill', goal: '设置目标', mcp: 'MCP 与调度', '': '' })[panel]} onClose={() => setPanel('')}>
      <ScrollView keyboardShouldPersistTaps="handled" contentContainerStyle={{ padding: 20, gap: 10 }}>
        {panel === 'tools' ? tools.map(t => <Pressable key={t.id} onPress={t.action} style={[m.row, { paddingVertical: 12 }]}><View style={{ width: 38, height: 38, borderRadius: 11, backgroundColor: p.soft, alignItems: 'center', justifyContent: 'center' }}><Icon name={t.icon} size={18} color={p.accent} /></View><View style={{ flex: 1, gap: 4 }}><Text style={{ color: p.text, fontSize: 15 }}>{t.label}</Text><Text style={{ color: p.secondary, fontSize: 12 }}>{t.detail}</Text></View><Text style={{ color: p.faint, fontSize: 11 }}>/{t.id}</Text></Pressable>) : panel === 'goal' ? <><Text style={[m.caption, { color: p.secondary }]}>目标会随下一条消息交给 Agent。</Text><TextInput autoFocus accessibilityLabel="任务目标" multiline value={goal} onChangeText={setGoal} placeholder="这次要完成什么？" placeholderTextColor={p.faint} style={[m.input, { minHeight: 120, backgroundColor: p.soft, color: p.text }]} /><Action primary label="使用这个目标" disabled={!goal.trim()} onPress={() => { patch({ goal }); setPanel(''); }} /></> : panel === 'mcp' ? <>{!mcp ? <ActivityIndicator color={p.accent} /> : <><Text style={[m.body, { color: p.text }]}>{mcp.dispatch ? '已接入 Agent Connect 调度' : '当前对话的工具连接'}</Text>{mcp.servers.map(s => <View key={s.name} style={[m.card, { backgroundColor: p.surface }]}><Text style={{ color: p.text, fontWeight: '600' }}>{s.name}</Text><Text style={[m.caption, { color: p.secondary }]}>{s.status} · {s.tools} 个工具</Text></View>)}{!mcp.supported && <Text style={[m.caption, { color: p.secondary }]}>该 Agent 未提供 MCP 列表。</Text>}<Text style={[m.caption, { color: p.secondary }]}>新建对话时选择支持调度的主 Agent，即可接入 client 已配置的 MCP。</Text></>}</> : <>
          <TextInput value={query} onChangeText={setQuery} placeholder="搜索" placeholderTextColor={p.faint} style={[m.input, { backgroundColor: p.soft, color: p.text }]} />
          {[...(panel === 'skill' ? [{ id: '', name: '不使用 Skill' }] : panel === 'mode' || !current ? [{ id: '', name: 'Agent 默认' }] : []), ...(choices || [])].filter(v => !query || `${v.name} ${v.id}`.toLowerCase().includes(query.toLowerCase())).map(v => <Pressable key={v.id} onPress={() => choose(v.id)} style={[m.row, { padding: 14, borderRadius: 12, backgroundColor: (value || '') === v.id ? p.accentSoft : p.surface }]}><View style={{ flex: 1, gap: 5 }}><Text style={{ color: p.text, fontSize: 15 }}>{v.name}{v.id && v.id === current ? ' · 当前' : ''}</Text>{'description' in v && <Text style={[m.caption, { color: p.secondary }]}>{String(v.description)}</Text>}</View>{(value || '') === v.id && <Icon name="check" size={15} color={p.accent} />}</Pressable>)}
        </>}
      </ScrollView>
    </Sheet>
  </>;
}

export async function relayAttachments(request: (method: string, params: any) => Promise<any>, key: string, attachments: Attachment[]) {
  for (const a of attachments) {
    const field = a.text != null ? 'text' : 'data', content = a[field] || '';
    for (let offset = 0; offset < content.length || offset === 0; offset += 16000) await request('attachment', { key, id: a.id, name: a.name, mime: a.mime, size: a.size, field, offset, total: content.length, chunk: content.slice(offset, offset + 16000) });
  }
  return attachments.map(a => a.id);
}
