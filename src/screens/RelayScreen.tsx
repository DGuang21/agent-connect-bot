import { useMemo, useState } from 'react';
import { ActivityIndicator, FlatList, Image, Pressable, ScrollView, Text, TextInput, View } from 'react-native';
import { router, useLocalSearchParams } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Action, AgentIcon, EmptyState, IconButton, Sheet, m } from '../mobile/components';
import { Icon } from '../mobile/icon';
import { usePalette } from '../mobile/theme';
import { agentName, projectName, sessionRows, type SessionRow } from '../mobile/presentation';
import { useListPreferences } from '../mobile/preferences';
import { ConnectionNotice, ErrorNotice, useAction } from '../mobile/relay-hooks';
import { useRelay } from '../relay/context';
export { default as RelayChatScreen } from './RelayChatScreen';
export { default as RelayDevicesScreen } from './RelayDevicesScreen';
export { default as RelayNewScreen } from './RelayNewScreen';

function Welcome() {
  const p = usePalette();
  return <View style={{ flex: 1, padding: 28, justifyContent: 'center', gap: 32 }}>
    <View style={{ gap: 18 }}><Image source={require('../../assets/icon.png')} style={{ width: 56, height: 56, borderRadius: 15 }} /><Text style={{ color: p.text, fontSize: 32, lineHeight: 40, fontWeight: '600', letterSpacing: -1 }}>从桌面，{ '\n' }接着做下去。</Text><Text style={{ color: p.secondary, fontSize: 15, lineHeight: 24 }}>连接你的 Agent Connect。{ '\n' }设备、对话与任务，由 Mac 同步到这里。</Text></View>
    <View style={{ gap: 12 }}><Action primary label="扫描 Mac 配对码" onPress={() => router.push('/scan')} /><Pressable onPress={() => router.push({ pathname: '/scan', params: { manual: '1' } })} style={{ padding: 12, alignItems: 'center' }}><Text style={{ color: p.secondary, fontSize: 13 }}>粘贴配对链接</Text></Pressable></View>
    <Text style={{ color: p.faint, fontSize: 12, lineHeight: 20 }}>在 Mac「设置 → 设备 → 手机访问」中开启中转。{ '\n' }手机跟随 Mac 的连接与会话状态。</Text>
  </View>;
}
export default function RelayScreen() {
  const { ready, credentials, state, canOperate, request } = useRelay(), p = usePalette(), insets = useSafeAreaInsets(), { busy, run } = useAction();
  const [search, setSearch] = useState(''), [searchOpen, setSearchOpen] = useState(false), [panel, setPanel] = useState<'scope' | 'layout' | null>(null);
  const route = useLocalSearchParams<{ scope?: string; mode?: string }>();
  const scope = route.scope || 'all', running = route.mode === 'running';
  const preferences = useListPreferences(credentials?.hostId), snapshot = state.snapshot;
  const devices = useMemo(() => new Map(snapshot.devices.map(d => [d.id, d])), [snapshot.devices]);
  const rows = useMemo(() => sessionRows(snapshot, search, scope, running, preferences.grouping, []), [snapshot, search, scope, running, preferences.grouping]);
  const online = snapshot.devices.filter(d => d.status === 'online' && d.access === 'ready').length;
  const scopeName = scope === 'all' ? '全部对话' : devices.get(scope)?.name || agentName(scope);
  const renderRow = ({ item: row }: { item: SessionRow }) => {
    const item = row.session;
    if (!item) return <Text style={{ color: p.faint, paddingTop: 22, paddingBottom: 8, paddingHorizontal: 10, fontSize: 11, fontWeight: '500' }}>{row.title}</Text>;
    return <Pressable accessibilityRole="button" accessibilityLabel={`${item.title}，${agentName(item.provider)}，${devices.get(item.deviceId)?.name || ''}${item.isRunning ? '，进行中' : ''}`} onPress={() => router.push({ pathname: '/chat', params: { key: item.id } })} style={({ pressed }) => ({ paddingHorizontal: 12, paddingVertical: 15, borderRadius: 14, backgroundColor: pressed ? p.soft : 'transparent', flexDirection: 'row', alignItems: 'flex-start', gap: 12 })}>
      <View style={{ width: 30, paddingTop: 3, alignItems: 'center' }}><AgentIcon provider={item.provider} size={24} /></View>
      <View style={{ flex: 1, gap: 7 }}><View style={[m.row, { gap: 8 }]}><Text numberOfLines={1} style={{ flex: 1, color: p.text, fontSize: 15, letterSpacing: -.2, fontWeight: item.unread ? '600' : '500' }}>{item.title || '新对话'}</Text>{item.needsAttention ? <View accessibilityLabel="需要处理" style={{ width: 6, height: 6, backgroundColor: p.warning, borderRadius: 3 }} /> : item.isRunning ? <ActivityIndicator size="small" color={p.accent} /> : item.unread ? <View accessibilityLabel="未读" style={{ width: 6, height: 6, backgroundColor: p.accent, borderRadius: 3 }} /> : null}</View>
        <View style={[m.row, { gap: 5 }]}><Icon name="folder" size={11} color={p.faint} /><Text numberOfLines={1} style={{ color: p.secondary, fontSize: 11, flexShrink: 1 }}>{projectName(item.cwd)}</Text><Text style={{ color: p.faint, fontSize: 10 }}>·</Text><Text numberOfLines={1} style={{ color: p.faint, fontSize: 11, flexShrink: 1 }}>{devices.get(item.deviceId)?.name || agentName(item.provider)}</Text></View>
      </View>
    </Pressable>;
  };
  return <View style={{ flex: 1, backgroundColor: p.bg, paddingTop: insets.top }}>
    
    <View style={[m.row, { height: 60, paddingHorizontal: 20, gap: 5 }]}><View style={{ flex: 1, gap: 2 }}><Text style={{ fontSize: 11, color: p.accent, fontWeight: '600', letterSpacing: .7 }}>AGENT CONNECT</Text><Pressable accessibilityLabel="选择 Agent 或设备" accessibilityRole="button" disabled={!canOperate} onPress={() => setPanel('scope')} style={[m.row, { gap: 7, alignSelf: 'flex-start', paddingVertical: 3 }]}><Text numberOfLines={1} style={{ fontSize: 22, fontWeight: '600', color: p.text, letterSpacing: -.65 }}>{scopeName}</Text>{credentials && <Icon name="down" size={11} color={p.secondary} />}</Pressable></View>{credentials && <><IconButton name="search" label="搜索对话" active={searchOpen} onPress={() => { setSearchOpen(!searchOpen); setSearch(''); }} /><IconButton name="compose" label="新增对话" disabled={!canOperate || !online} onPress={() => router.push('/new')} /></>}</View>
    {!ready ? <EmptyState title="正在连接 Mac" busy /> : !credentials ? <Welcome /> : <>
      <ConnectionNotice />
      {searchOpen && <View style={[m.row, { marginHorizontal: 20, marginTop: 8, backgroundColor: p.soft, paddingHorizontal: 12, borderRadius: 12 }]}><Icon name="search" size={15} /><TextInput autoFocus accessibilityLabel="搜索对话" value={search} onChangeText={setSearch} placeholder="搜索对话、项目、设备" placeholderTextColor={p.faint} style={{ flex: 1, color: p.text, height: 43, fontSize: 14 }} /><IconButton name="close" label="清除搜索" size={12} onPress={() => setSearch('')} /></View>}
      <View style={[m.row, { paddingHorizontal: 20, paddingTop: 12, paddingBottom: 4, gap: 18 }]}>{[false, true].map(value => <Pressable key={String(value)} accessibilityRole="tab" accessibilityState={{ selected: running === value }} onPress={() => router.setParams({ mode: value ? 'running' : 'all' })} style={{ paddingVertical: 10, borderBottomWidth: 2, borderBottomColor: running === value ? p.accent : 'transparent' }}><Text style={{ fontSize: 13, fontWeight: running === value ? '600' : '400', color: running === value ? p.accent : p.secondary }}>{value ? '进行中' : '全部'}</Text></Pressable>)}<View style={{ flex: 1 }} /><IconButton name="filter" label="对话分组" size={17} active={preferences.grouping !== 'merged'} onPress={() => setPanel('layout')} /></View>
      <FlatList data={canOperate ? rows : []} keyExtractor={row => row.id} renderItem={renderRow} keyboardDismissMode="on-drag" keyboardShouldPersistTaps="handled" contentContainerStyle={{ paddingHorizontal: 8, paddingBottom: 18, flexGrow: 1 }} refreshing={canOperate && (busy === 'refresh' || snapshot.refreshing)} onRefresh={canOperate ? () => void run('refresh', () => request('refresh')) : undefined} ListEmptyComponent={<EmptyState busy={canOperate && snapshot.refreshing} title={!canOperate ? '等待 Mac 连接' : search ? '没有找到对话' : running ? '所有任务已暂停或完成' : '从一个新对话开始'} detail={!canOperate ? '中转恢复后，会话会重新同步。' : undefined} />} ListFooterComponent={snapshot.hasMore && canOperate ? <View style={{ padding: 16 }}><Action label={busy === 'more' ? '正在加载…' : '查看更多对话'} disabled={!!busy} onPress={() => void run('more', () => request('more'))} /></View> : undefined} />
      <View style={[m.row, { paddingHorizontal: 20, paddingTop: 10, paddingBottom: Math.max(insets.bottom, 14), borderTopWidth: .5, borderTopColor: p.line }]}><View style={{ width: 5, height: 5, backgroundColor: canOperate ? p.green : p.faint, borderRadius: 3 }} /><View style={{ flex: 1, gap: 3 }}><Text numberOfLines={1} style={{ color: p.secondary, fontSize: 12 }}>{credentials.hostName}</Text><Text style={{ color: p.faint, fontSize: 10 }}>{canOperate ? `${online} 个 Agent 在线` : '中转未连接'}</Text></View><IconButton name="devices" label="设备与设置" onPress={() => router.push('/devices')} /></View>
      <Sheet visible={panel !== null && canOperate} title={panel === 'scope' ? '查看对话' : '显示方式'} onClose={() => setPanel(null)}><ScrollView contentContainerStyle={{ padding: 18, gap: 4 }}>
        {panel === 'scope' ? [{ id: 'all', title: '全部对话', provider: '' }, ...snapshot.accounts.map(a => ({ id: a.id, title: agentName(a.id), provider: a.id })), ...snapshot.devices.map(d => ({ id: d.id, title: d.name, provider: d.provider }))].map(option => <Pressable key={option.id} accessibilityRole="radio" accessibilityState={{ selected: scope === option.id }} onPress={() => { router.setParams({ scope: option.id }); setPanel(null); }} style={[m.row, { padding: 15, borderRadius: 13, backgroundColor: scope === option.id ? p.accentSoft : 'transparent' }]}>{option.provider ? <AgentIcon provider={option.provider} size={20} /> : <Icon name="chat" size={20} />}<Text numberOfLines={1} style={{ color: p.text, flex: 1, fontSize: 15 }}>{option.title}</Text>{scope === option.id && <Icon name="check" size={15} color={p.accent} />}</Pressable>) : ([{ id: 'merged', title: '合并显示', detail: '按最近活动排列' }, { id: 'device', title: '按设备分组', detail: '在不同设备间切换' }, { id: 'project', title: '按项目分组', detail: '按工作区查看' }] as const).map(option => <Pressable key={option.id} accessibilityRole="radio" accessibilityState={{ selected: preferences.grouping === option.id }} onPress={() => { preferences.setGrouping(option.id); setPanel(null); }} style={[m.row, { padding: 16, borderRadius: 14, backgroundColor: preferences.grouping === option.id ? p.accentSoft : 'transparent' }]}><View style={{ flex: 1, gap: 4 }}><Text style={{ color: p.text, fontWeight: '500', fontSize: 15 }}>{option.title}</Text><Text style={[m.caption, { color: p.secondary }]}>{option.detail}</Text></View>{preferences.grouping === option.id && <Icon name="check" size={16} color={p.accent} />}</Pressable>)}
      </ScrollView></Sheet>
    </>}
    <ErrorNotice />
  </View>;
}
