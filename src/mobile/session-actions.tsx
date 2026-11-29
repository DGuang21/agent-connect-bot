import { useEffect, useState } from 'react';
import { ActivityIndicator, Alert, Pressable, ScrollView, Text, TextInput } from 'react-native';
import { router } from 'expo-router';
import type { DeviceOptions, SessionAction } from '../core/agent';
import { useRelay } from '../relay/context';
import { Action, Sheet, m } from './components';
import { usePalette } from './theme';
import { useAction } from './relay-hooks';
export function SessionActions({ chat, visible, close }: { chat: string; visible: boolean; close(): void }) {
  const { state, canOperate, request } = useRelay(), p = usePalette(), { run, busy } = useAction();
  const row = state.snapshot.sessions.find(s => s.id === chat), [options, setOptions] = useState<DeviceOptions | null>(null), [title, setTitle] = useState(''), [rename, setRename] = useState(false), [error, setError] = useState('');
  const target = visible && row && canOperate ? row.deviceId + '\u0000' + row.title : '';
  const [loaded, setLoaded] = useState('');
  if (loaded !== target) { setLoaded(target); setOptions(null); setError(''); setRename(false); setTitle(row?.title || ''); }
  useEffect(() => { if (!target || !row) return; let current = true; void request('deviceOptions', { deviceId: row.deviceId }).then(value => { if (current) setOptions(value); }, e => { if (current) setError(e.message); }); return () => { current = false; }; }, [target, request]); // eslint-disable-line react-hooks/exhaustive-deps
  const act = (action: SessionAction) => void run(action, async () => { const result = await request('sessionAction', { key: chat, action, value: title }); close(); if (action === 'fork' && result?.id) router.push({ pathname: '/chat', params: { key: result.id } }); else if (action === 'archive' || action === 'delete') router.dismissTo('/'); });
  const names: Record<SessionAction, string> = { archive: '归档对话', delete: '删除对话', fork: '复制为新对话', rename: '重命名' };
  return <Sheet visible={visible && canOperate} title="对话选项" onClose={close}><ScrollView contentContainerStyle={{ padding: 20, gap: 12 }}><Text numberOfLines={2} style={{ color: p.text, fontSize: 18, fontWeight: '600' }}>{row?.title}</Text><Text selectable style={[m.caption, { color: p.secondary }]}>{row?.cwd}</Text>
    {error ? <Text style={{ color: p.danger }}>{error}</Text> : !options ? <ActivityIndicator color={p.accent} /> : options.actions.map(action => <Pressable key={action} disabled={!!busy || row?.isRunning && action !== 'rename'} onPress={() => action === 'rename' ? setRename(true) : action === 'delete' ? Alert.alert('删除这个对话？', '这会通过 client 删除原 Agent 中的对话，无法撤销。', [{ text: '取消', style: 'cancel' }, { text: '删除', style: 'destructive', onPress: () => act(action) }]) : act(action)} style={{ paddingVertical: 16, borderBottomWidth: .5, borderBottomColor: p.line, opacity: busy || row?.isRunning && action !== 'rename' ? .4 : 1 }}><Text style={{ color: action === 'delete' ? p.danger : p.text, fontSize: 15 }}>{names[action]}</Text></Pressable>)}
    {rename && <><TextInput accessibilityLabel="对话标题" autoFocus value={title} onChangeText={setTitle} maxLength={200} style={[m.input, { backgroundColor: p.soft, color: p.text }]} /><Action primary label="保存标题" disabled={!!busy || !title.trim()} onPress={() => act('rename')} /></>}
    {state.workspace.features.includes('readState') && <Action label={row?.unread ? '标记为已读' : '标记为未读'} disabled={!!busy} onPress={() => void run('read', async () => { await request('readState', { key: chat, read: !!row?.unread }); close(); })} />}
    <Action label="查看本次调度" onPress={() => { close(); router.push({ pathname: '/tasks', params: { source: chat } }); }} />
  </ScrollView></Sheet>;
}
