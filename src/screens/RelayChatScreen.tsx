import { useCallback, useEffect, useMemo, useRef, useState, type ComponentRef } from 'react';
import { ActivityIndicator, FlatList, Keyboard, KeyboardAvoidingView, Pressable, Text, TextInput, View } from 'react-native';
import { router, useLocalSearchParams } from 'expo-router';
import * as Crypto from 'expo-crypto';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useRelay } from '../relay/context';
import { Action, AgentIcon, ContextRing, EmptyState, IconButton, ScreenHeader, Sheet, m } from '../mobile/components';
import { ConnectionNotice, ErrorNotice, useAction } from '../mobile/relay-hooks';
import { agentName, projectName, promptText, transcriptRows, type TranscriptRow } from '../mobile/presentation';
import { ChatRow } from '../mobile/chat-content';
import { Approval } from '../mobile/approval';
import { Icon } from '../mobile/icon';
import { usePalette } from '../mobile/theme';
import { useDraft } from '../relay/drafts';

export default function RelayChatScreen() {
  const { key: chat = '' } = useLocalSearchParams<{ key: string }>();
  return <ChatSession key={chat} chat={chat} />;
}
function ChatSession({ chat }: { chat: string }) {
  const p = usePalette(), insets = useSafeAreaInsets();
  const { state, credentials, canOperate, request, select, drafts, setDrafts, pendingSends } = useRelay(), { busy, run } = useAction();
  const list = useRef<FlatList<TranscriptRow>>(null), input = useRef<ComponentRef<typeof TextInput>>(null), atBottom = useRef(true), autoScroll = useRef(true), jumpTimer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const [history, setHistory] = useState(false), [onlyQuestions, setOnlyQuestions] = useState(false), [query, setQuery] = useState(''), [highlight, setHighlight] = useState(''), [showLatest, setShowLatest] = useState(false), [keyboard, setKeyboard] = useState(false), [planOpen, setPlanOpen] = useState(false);
  const selected = state.snapshot.sessions.find(s => s.id === chat), device = state.snapshot.devices.find(d => d.id === selected?.deviceId), conversation = state.key === chat ? state.conversation : null;
  const rows = useMemo(() => conversation ? transcriptRows(conversation) : [], [conversation]);
  const questions = useMemo(() => rows.filter(row => row.kind === 'user'), [rows]);
  const found = useMemo(() => [...(onlyQuestions ? questions : rows.filter(row => row.kind !== 'activity'))].reverse().filter(row => promptText(row.items[0].text).toLowerCase().includes(query.trim().toLowerCase())), [questions, rows, query, onlyQuestions]);
  const [draft] = useDraft(drafts, chat);
  const running = !!conversation?.turns.some(turn => turn.status === 'running'), connected = canOperate && state.key === chat && state.chatStatus === '已连接';
  useEffect(() => { if (selected && state.key !== chat) void select(chat).catch(() => {}); }, [chat, selected, state.key, select]);
  useEffect(() => () => clearTimeout(jumpTimer.current), []);
  useEffect(() => { autoScroll.current = atBottom.current; }, [rows]);
  useEffect(() => { const show = Keyboard.addListener('keyboardDidShow', () => setKeyboard(true)), hide = Keyboard.addListener('keyboardDidHide', () => setKeyboard(false)); return () => { show.remove(); hide.remove(); }; }, []);
  const setDraft = useCallback((text: string) => { setDrafts(values => ({ ...values, [chat]: text })); }, [chat, setDrafts]);
  const reuse = useCallback((text: string, quote = false) => { setDrafts(values => ({ ...values, [chat]: [values[chat], quote ? text.split('\n').map(line => '> ' + line).join('\n') + '\n' : text].filter(Boolean).join('\n\n') })); setHistory(false); setTimeout(() => input.current?.focus(), 300); }, [chat, setDrafts, setHistory]);
  const jump = (row: TranscriptRow) => { const index = rows.findIndex(v => v.id === row.id); if (index < 0) return; atBottom.current = false; autoScroll.current = false; setHighlight(row.id); setHistory(false); setShowLatest(true); list.current?.scrollToIndex({ index, animated: true, viewPosition: .1 }); };
  const latest = () => { atBottom.current = true; autoScroll.current = true; setShowLatest(false); setHighlight(''); list.current?.scrollToEnd({ animated: true }); };
  const send = () => void run('send', async () => {
    const text = draft; if (!text.trim() || !connected || running) return;
    let pending = pendingSends.current.get(chat);
    if (pending?.text !== text) { pending = { text, id: Crypto.randomUUID() }; pendingSends.current.set(chat, pending); }
    await request('send', { key: chat, text, messageId: pending.id }); pendingSends.current.delete(chat);
    setDrafts(values => values[chat] === text ? { ...values, [chat]: '' } : values); atBottom.current = true; autoScroll.current = true;
  });
  const provider = selected?.provider || '';
  const renderRow = ({ item }: { item: TranscriptRow }) => <ChatRow row={item} provider={provider} reuse={reuse} highlight={highlight === item.id} />;
  if (!credentials) return <EmptyState title="需要重新连接" detail="返回首页，扫描 Mac 的配对二维码。"><Action label="返回首页" onPress={() => router.replace('/')} /></EmptyState>;
  return <KeyboardAvoidingView style={{ flex: 1, backgroundColor: p.bg, paddingTop: insets.top }} behavior='padding' keyboardVerticalOffset={0}>
    
    <ScreenHeader title={selected?.title || '对话'} detail={selected ? `${device?.name || agentName(selected.provider)}  /  ${projectName(selected.cwd)}` : state.status}
      leading={<IconButton name="back" label="返回对话列表" onPress={() => router.back()} />}
      trailing={<><IconButton name="search" label="查找对话" onPress={() => { Keyboard.dismiss(); setOnlyQuestions(false); setHistory(true); }} /><IconButton name="more" label="设备与连接" onPress={() => router.push('/devices')} /></>} />
    <ConnectionNotice />
    {!!state.error && <View style={{ padding: 12 }}><Text style={[m.caption, { color: p.danger }]}>{state.error}</Text><Action compact label="重新打开" onPress={() => void run('select', () => select(chat))} /></View>}
    <View style={{ flex: 1 }}><FlatList ref={list} data={canOperate ? rows : []} keyExtractor={row => row.id} renderItem={renderRow} extraData={highlight} initialNumToRender={16} maxToRenderPerBatch={10} windowSize={9} contentContainerStyle={{ paddingHorizontal: 22, paddingTop: 22, paddingBottom: 20, gap: 17, flexGrow: 1, width: '100%', maxWidth: 780, alignSelf: 'center' }} keyboardDismissMode="interactive" keyboardShouldPersistTaps="handled" maintainVisibleContentPosition={{ minIndexForVisible: 0 }}
      onScrollBeginDrag={() => { autoScroll.current = false; }} onScroll={e => { const { contentOffset, contentSize, layoutMeasurement } = e.nativeEvent; const near = contentSize.height - contentOffset.y - layoutMeasurement.height < 90; atBottom.current = near; setShowLatest(!near); }} scrollEventThrottle={100}
      onContentSizeChange={() => { if (autoScroll.current) { list.current?.scrollToEnd({ animated: false }); autoScroll.current = false; } }}
      onScrollToIndexFailed={info => { list.current?.scrollToOffset({ offset: info.averageItemLength * info.index, animated: false }); clearTimeout(jumpTimer.current); jumpTimer.current = setTimeout(() => list.current?.scrollToIndex({ index: info.index, animated: true, viewPosition: .1 }), 180); }}
      ListHeaderComponent={conversation?.hasMore ? <Action compact label={busy === 'older' ? '加载中…' : '查看更早消息'} disabled={!!busy || !connected} onPress={() => { atBottom.current = false; autoScroll.current = false; void run('older', () => request('older', { key: chat })); }} /> : undefined}
      ListEmptyComponent={<EmptyState busy={canOperate && !connected && !!selected} title={!canOperate ? '与 Mac 的连接已断开' : !selected ? '此对话已不在列表中' : connected ? '开始这个对话' : '正在连接对话'} detail={!canOperate ? 'Mac 恢复中转后，继续同步对话。' : connected ? `任务将在 ${device?.name || '你的设备'} 上执行。` : undefined} />}
      ListFooterComponent={canOperate ? <View style={{ gap: 10 }}>{!!conversation?.error && <Text style={[m.caption, { color: p.danger }]}>{conversation.error}</Text>}{!!conversation?.goal && <View style={[m.card, { backgroundColor: p.accentSoft, gap: 7 }]}><View style={m.row}><Icon name="target" size={16} color={p.accent} /><Text style={{ color: p.accent, fontSize: 12, fontWeight: '600' }}>Goal</Text><Text style={{ color: p.secondary, fontSize: 11 }}>{conversation.goal.status}</Text></View><Text selectable style={[m.body, { color: p.text }]}>{conversation.goal.objective}</Text></View>}{!!conversation?.plan?.length && <View style={[m.card, { backgroundColor: p.soft }]}><Pressable style={m.row} onPress={() => setPlanOpen(!planOpen)}><Text style={{ color: p.text, fontWeight: '600', flex: 1 }}>任务计划</Text><Text style={[m.caption, { color: p.secondary }]}>{conversation.plan.filter(step => step.status === 'completed').length}/{conversation.plan.length} {planOpen ? '⌄' : '›'}</Text></Pressable>{planOpen && conversation.plan.map((step, i) => <Text key={i} style={[m.caption, { color: step.status === 'in_progress' ? p.accent : p.secondary }]}>{step.status === 'completed' ? '✓' : step.status === 'in_progress' ? '●' : '○'}  {step.step || step.title || step.content}</Text>)}</View>}{connected && conversation?.interactions.map(frame => <Approval key={frame.interaction_id} frame={frame} answer={body => request('answer', { key: chat, interaction: frame.interaction_id, body })} />)}{running && <View style={m.row}><ActivityIndicator size="small" color={p.accent} /><Text style={[m.caption, { color: p.secondary }]}>{agentName(selected?.provider)} 正在处理</Text></View>}</View> : undefined} />
      {showLatest && <Pressable accessibilityRole="button" accessibilityLabel="回到最新消息" onPress={latest} style={{ position: 'absolute', bottom: 10, right: 16, padding: 12, borderRadius: 22, backgroundColor: p.soft, borderColor: p.line, borderWidth: 1 }}><Text style={{ color: p.text }}>↓ 最新</Text></Pressable>}
    </View>
    <ErrorNotice />
    <View style={{ paddingHorizontal: 16, paddingTop: 8, paddingBottom: keyboard ? 8 : Math.max(12, insets.bottom), backgroundColor: p.bg, width: '100%', maxWidth: 780, alignSelf: 'center' }}>
      <View style={{ backgroundColor: p.surface, borderRadius: 22, borderWidth: 1, borderColor: p.line, padding: 12, gap: 8, boxShadow: '0px 3px 16px rgba(25,20,40,0.035)' }}>
        <TextInput ref={input} accessibilityLabel="消息" autoCorrect={false} autoCapitalize="none" spellCheck={false} multiline value={draft} onChangeText={setDraft} placeholder={canOperate ? '继续这个任务…' : '等待 Mac 恢复连接'} placeholderTextColor={p.faint} selectionColor={p.accent} editable={canOperate && busy !== 'send'} style={{ color: p.text, fontSize: 16, lineHeight: 23, minHeight: 38, maxHeight: 150, paddingHorizontal: 3, paddingTop: 5, paddingBottom: 6 }} />
        <View style={[m.row, { gap: 6 }]}>
          <IconButton name="clock" label="我的提问" onPress={() => { Keyboard.dismiss(); setOnlyQuestions(true); setHistory(true); }} disabled={!canOperate} size={17} />
          <View style={[m.row, { flex: 1, gap: 6 }]}><AgentIcon provider={provider} size={16} /><Text numberOfLines={1} style={{ fontSize: 12, color: p.secondary }}>{conversation?.model || agentName(provider)}</Text></View>
          {conversation?.context && <ContextRing {...conversation.context} />}
          <Pressable accessibilityRole="button" accessibilityLabel={running ? '停止任务' : '发送消息'} disabled={!connected || !!busy || !running && !draft.trim()} onPress={running ? () => void run('stop', () => request('stop', { key: chat })) : send} style={({ pressed }) => ({ width: 36, height: 36, borderRadius: 18, alignItems: 'center', justifyContent: 'center', backgroundColor: running ? p.soft : p.accent, opacity: !connected || !!busy || !running && !draft.trim() ? .28 : pressed ? .7 : 1 })}>{busy ? <ActivityIndicator size="small" color={p.faint} /> : <Icon name={running ? 'stop' : 'up'} size={17} color={running ? p.text : '#FFF'} />}</Pressable>
        </View>
      </View>
    </View>
    <Sheet visible={history && canOperate} title="查找对话" onClose={() => setHistory(false)}><View style={[m.row, { paddingHorizontal: 18, paddingTop: 14 }]}>{[false, true].map(only => <Pressable key={String(only)} onPress={() => setOnlyQuestions(only)} style={{ paddingHorizontal: 12, paddingVertical: 9, borderRadius: 9, backgroundColor: onlyQuestions === only ? p.accentSoft : p.soft }}><Text style={{ color: onlyQuestions === only ? p.accent : p.secondary, fontSize: 12 }}>{only ? '我的提问' : '全部消息'}</Text></Pressable>)}</View><TextInput accessibilityLabel="搜索对话消息" value={query} onChangeText={setQuery} placeholder="搜索已同步的消息" placeholderTextColor={p.faint} style={[m.input, { margin: 16, backgroundColor: p.soft, color: p.text }]} /><FlatList data={found} keyExtractor={row => row.id} keyboardShouldPersistTaps="handled" renderItem={({ item }) => <View style={{ marginHorizontal: 16, marginBottom: 10, backgroundColor: p.surface, padding: 14, borderRadius: 12, gap: 10 }}><Pressable onPress={() => jump(item)}><Text numberOfLines={5} style={[m.body, { color: p.text }]}>{promptText(item.items[0].text)}</Text></Pressable><View style={m.row}><Action compact label="定位消息" onPress={() => jump(item)} /><Action compact label={item.kind === 'user' ? '再次编辑' : '引用回复'} onPress={() => reuse(promptText(item.items[0].text), item.kind !== 'user')} /></View></View>} ListEmptyComponent={<EmptyState title="没有匹配的消息" detail="查找范围为 client 已同步的内容。" />} /></Sheet>
  </KeyboardAvoidingView>;
}
