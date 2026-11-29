import { useState } from 'react';
import { KeyboardAvoidingView, Pressable, ScrollView, Text, TextInput, View } from 'react-native';
import { router } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useRelay } from '../relay/context';
import { Action, AgentIcon, EmptyState, IconButton, ScreenHeader, Sheet, m } from '../mobile/components';
import { Icon } from '../mobile/icon';
import { agentName, projectName } from '../mobile/presentation';
import { usePalette } from '../mobile/theme';
import { ConnectionNotice, ErrorNotice, useAction } from '../mobile/relay-hooks';
export default function RelayNewScreen() {
  const { state, canOperate, request, setDrafts } = useRelay(), { busy, run } = useAction(), p = usePalette(), insets = useSafeAreaInsets();
  const devices = state.snapshot.devices.filter(d => d.status === 'online' && d.access === 'ready');
  const [chosenDevice, setDeviceID] = useState(''), [cwd, setCwd] = useState(''), [prompt, setPrompt] = useState(''), [panel, setPanel] = useState<'agent' | 'project' | null>(null);
  const deviceID = chosenDevice || devices[0]?.id || '', selected = devices.find(d => d.id === deviceID);
  const projects = [...new Set(state.snapshot.sessions.filter(s => s.deviceId === deviceID).map(s => s.cwd).filter(Boolean))];
  const create = () => void run('create', async () => {
    const result = await request('create', { deviceId: deviceID, cwd });
    if (prompt) setDrafts(values => ({ ...values, [result.id]: prompt }));
    router.dismissTo('/'); router.push({ pathname: '/chat', params: { key: result.id } });
  });
  return <KeyboardAvoidingView style={{ flex: 1, backgroundColor: p.bg }} behavior="padding">
    <ScreenHeader title="新对话" leading={<IconButton name="close" label="关闭新对话" onPress={() => router.back()} />} />
    <ConnectionNotice />
    <ScrollView keyboardShouldPersistTaps="handled" contentContainerStyle={{ flexGrow: 1, justifyContent: 'center', padding: 22, paddingBottom: Math.max(24, insets.bottom), gap: 26 }}>
      {!devices.length ? <EmptyState title={canOperate ? '暂无在线 Agent' : '等待 Mac 连接'} detail="设备由 Mac client 同步。" /> : <>
        <View style={{ alignItems: 'center', gap: 13, paddingBottom: 8 }}><View style={{ flexDirection: 'row', gap: 12 }}>{[...new Set(devices.map(d => d.provider))].slice(0,4).map(provider => <AgentIcon key={provider} provider={provider} size={25} />)}</View><Text style={{ color: p.text, fontSize: 26, fontWeight: '600', letterSpacing: -.7 }}>接下来，做点什么？</Text><Text style={{ color: p.secondary, fontSize: 13 }}>选好 Agent 和项目，从这里开始。</Text></View>
        <View style={{ backgroundColor: p.surface, borderRadius: 22, borderWidth: 1, borderColor: p.line, padding: 14, gap: 18, boxShadow: '0px 5px 22px rgba(25,20,40,0.035)' }}>
          <TextInput accessibilityLabel="新对话消息草稿" placeholder="描述你的任务…" placeholderTextColor={p.faint} multiline autoCorrect={false} autoCapitalize="none" value={prompt} onChangeText={setPrompt} style={{ color: p.text, fontSize: 16, lineHeight: 24, minHeight: 90, maxHeight: 190, padding: 3 }} />
          <View style={[m.row, { flexWrap: 'wrap', gap: 8 }]}><Pressable accessibilityRole="button" accessibilityLabel="选择 Agent" onPress={() => setPanel('agent')} style={[m.row, { backgroundColor: p.soft, padding: 9, borderRadius: 10, gap: 6 }]}><AgentIcon provider={selected?.provider || ''} size={17} /><Text style={{ color: p.text, fontSize: 12 }}>{agentName(selected?.provider)}</Text><Icon name="down" size={9} /></Pressable><Pressable accessibilityRole="button" accessibilityLabel="选择项目" onPress={() => setPanel('project')} style={[m.row, { backgroundColor: p.soft, padding: 9, borderRadius: 10, gap: 6, maxWidth: '60%' }]}><Icon name="folder" size={14} /><Text numberOfLines={1} style={{ color: p.secondary, fontSize: 12, flexShrink: 1 }}>{cwd ? projectName(cwd) : '选择项目'}</Text><Icon name="down" size={9} /></Pressable></View>
        </View>
        <View style={{ gap: 11 }}><Action primary label={busy ? '正在创建…' : '打开新对话'} disabled={!!busy || !canOperate || !selected || !cwd.startsWith('/')} onPress={create} /><Text numberOfLines={1} style={{ textAlign: 'center', color: p.faint, fontSize: 11 }}>{selected?.name}{prompt ? ' · 创建后确认发送' : ''}</Text></View>
      </>}
    </ScrollView><ErrorNotice />
    <Sheet visible={panel !== null && canOperate} title={panel === 'agent' ? '选择 Agent' : '选择项目'} onClose={() => setPanel(null)}><ScrollView keyboardShouldPersistTaps="handled" contentContainerStyle={{ padding: 20, gap: 8 }}>{panel === 'agent' ? devices.map(device => <Pressable key={device.id} onPress={() => { setDeviceID(device.id); setCwd(''); setPanel(null); }} style={[m.row, { padding: 14, borderRadius: 13, backgroundColor: deviceID === device.id ? p.accentSoft : p.surface }]}><AgentIcon provider={device.provider} size={25} /><View style={{ flex: 1, gap: 4 }}><Text style={{ color: p.text, fontSize: 15 }}>{agentName(device.provider)}</Text><Text style={{ color: p.secondary, fontSize: 12 }}>{device.name}</Text></View>{deviceID === device.id && <Icon name="check" size={15} color={p.accent} />}</Pressable>) : <><Text style={[m.caption, { color: p.secondary }]}>最近使用的工作区</Text>{projects.map(path => <Pressable key={path} onPress={() => { setCwd(path); setPanel(null); }} style={[m.row, { paddingVertical: 13 }]}><Icon name="folder" size={20} /><View style={{ flex: 1, gap: 5 }}><Text style={{ color: p.text, fontSize: 15 }}>{projectName(path)}</Text><Text numberOfLines={1} style={{ color: p.faint, fontSize: 11 }}>{path}</Text></View>{cwd === path && <Icon name="check" size={15} color={p.accent} />}</Pressable>)}<Text style={[m.caption, { color: p.secondary, marginTop: 14 }]}>或使用设备上的其他目录</Text><TextInput accessibilityLabel="项目路径" placeholder="/path/to/project" placeholderTextColor={p.faint} autoCapitalize="none" autoCorrect={false} value={cwd} onChangeText={setCwd} style={[m.input, { color: p.text, backgroundColor: p.soft }]} /><Action label="使用这个项目" disabled={!cwd.startsWith('/')} onPress={() => setPanel(null)} /></>}</ScrollView></Sheet>
  </KeyboardAvoidingView>;
}
