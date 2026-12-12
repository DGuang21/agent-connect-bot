import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { ActivityIndicator, Alert, FlatList, KeyboardAvoidingView, Platform, Pressable, Text, TextInput, View, type TextInputInstance } from 'react-native';
import { Stack, router, useIsFocused, useLocalSearchParams } from 'expo-router';
import { GlassView, isGlassEffectAPIAvailable } from 'expo-glass-effect';
import * as Crypto from 'expo-crypto';
import type { Attachment, SendOptions } from '../core/agent';
import { useRelay, useRelayState } from '../relay/context';
import { errorMessage } from '../relay/protocol';
import { useDraft } from '../relay/drafts';
import { agentName, deviceName, projectName, transcriptRows, type TranscriptRow } from './presentation';
import { ChatRow } from './chat-rows';
import { FileOpener } from './markdown';
import { Interaction } from './interaction';
import { ComposerMenu } from './ui/composer-menu';
import { pickFiles, pickPhotos, uploadAttachments } from './attachments';
import { ConnectionBanner } from './ui/status';
import { Empty } from './ui/empty';
import { Icon } from './icon';
import { color } from './theme';
import { success, tap, warning } from './ui/haptics';

const glass = Platform.OS === 'ios' && isGlassEffectAPIAvailable();
export default function ChatScreen() {
  const { key = '' } = useLocalSearchParams<{ key: string }>();
  return <Chat key={key} chat={key} />;
}
function Chat({ chat }: { chat: string }) {
  const { request, select, drafts, pending } = useRelay();
  const focused = useIsFocused();
  const session = useRelayState(s => s.snapshot.sessions.find(x => x.id === chat));
  const device = useRelayState(s => s.snapshot.devices.find(d => d.id === session?.deviceId));
  const listReady = useRelayState(s => s.listReady);
  const online = useRelayState(s => s.connected && s.online), selected = useRelayState(s => s.key === chat);
  const conversation = useRelayState(s => s.key === chat ? s.conversation : null), chatStatus = useRelayState(s => s.key === chat ? s.chatStatus : '');
  const caps = useRelayState(s => s.key === chat ? s.capabilities : null), error = useRelayState(s => s.key === chat ? s.error : ''), features = useRelayState(s => s.workspace.features);
  const openFile = useCallback((path: string) => router.push({ pathname: '/artifact', params: { key: chat, path } }), [chat]);
  const [draft, setDraft] = useDraft(drafts, chat), [options, setOptions] = useState<SendOptions>({}), [attachments, setAttachments] = useState<Attachment[]>([]);
  const [sending, setSending] = useState(false), [olderBusy, setOlderBusy] = useState(false), [atBottom, setAtBottom] = useState(true);
  const list = useRef<FlatList<TranscriptRow>>(null), input = useRef<TextInputInstance>(null), dragged = useRef(false), paging = useRef(false);
  const offline = !!device && (device.status !== 'online' || device.access !== 'ready');
  const connected = online && selected && !offline && chatStatus === '已连接';
  // Offset zero is always the newest message, even while the older rows
  // have unknown heights. Only reverse the local row array, never the history.
  const rows = useMemo(() => conversation ? transcriptRows(conversation).reverse() : [], [conversation]);
  const running = !!conversation?.turns.some(t => t.status === 'running'), provider = session?.provider || '';
  const interactions = connected ? conversation?.interactions || [] : [];
  const available = !!session;
  useEffect(() => { if (focused && available && !selected) void select(chat).catch(() => {}); }, [chat, available, focused, selected, select]);
  useEffect(() => { if (focused && session?.unread && connected) void request('readState', { key: chat, read: true }).catch(() => {}); }, [focused, session?.unread, connected, chat, request]);
  const scrollEnd = useCallback((animated = true) => {
    dragged.current = false;
    setAtBottom(true);
    list.current?.scrollToOffset({ offset: 0, animated });
  }, []);
  const reuse = useCallback((text: string, quote: boolean) => {
    setDraft([drafts.get(chat), quote ? text.split('\n').map(l => '> ' + l).join('\n') + '\n' : text].filter(Boolean).join('\n\n')); setTimeout(() => input.current?.focus(), 250);
  }, [chat, drafts, setDraft]);
  const change = useCallback((patch: Partial<SendOptions>) => { tap(); setOptions(prev => ({ ...prev, ...patch })); }, []);
  const attach = useCallback((source: 'photos' | 'camera' | 'files') => {
    if (!caps) return;
    void (source === 'files' ? pickFiles(caps, attachments.length) : pickPhotos(caps, attachments.length, source === 'camera')).then(added => { if (added.length) setAttachments(prev => [...prev, ...added].slice(0, 8)); }, e => Alert.alert('无法添加附件', errorMessage(e)));
  }, [caps, attachments.length]);
  const editGoal = useCallback(() => {
    if (Platform.OS !== 'ios') { setOptions(prev => ({ ...prev, goal: prev.goal ? undefined : draft || '完成当前任务' })); return; }
    Alert.prompt('设置 Goal', 'Agent 会持续推进这个目标，随下一条消息发送。', [{ text: '取消', style: 'cancel' }, ...(options.goal ? [{ text: '清除', style: 'destructive' as const, onPress: () => setOptions(p => ({ ...p, goal: undefined })) }] : []), { text: '确定', onPress: (v?: string) => setOptions(p => ({ ...p, goal: v?.trim() || undefined })) }], 'plain-text', options.goal);
  }, [options.goal, draft]);
  const canSend = connected && !sending && (!!draft.trim() || attachments.length > 0);
  const steer = running && !!caps?.steer && !!draft.trim() && !attachments.length;
  const send = useCallback(async () => {
    const text = drafts.get(chat);
    if (!connected || sending || (!text.trim() && !attachments.length)) return;
    setSending(true);
    try {
      let current = pending.get(chat);
      if (current?.text !== text) { current = { text, id: Crypto.randomUUID() }; pending.set(chat, current); }
      if (steer) await request('steer', { key: chat, text, messageId: current.id });
      else {
        const ids = attachments.length ? await uploadAttachments(request, chat, attachments) : undefined;
        const clean = Object.fromEntries(Object.entries(options).filter(([, v]) => v != null && v !== false));
        await request('send', { key: chat, text, messageId: current.id, options: Object.keys(clean).length ? clean : undefined, attachmentIds: ids });
        setAttachments([]); setOptions(prev => ({ model: prev.model, effort: prev.effort, permission: prev.permission }));
      }
      pending.delete(chat); if (drafts.get(chat) === text) setDraft(''); success(); scrollEnd();
    } catch (e) { warning(); Alert.alert('消息未发送', errorMessage(e)); }
    finally { setSending(false); }
  }, [chat, connected, sending, attachments, options, steer, request, pending, drafts, setDraft, scrollEnd]);
  const stop = useCallback(() => { tap(); void request('stop', { key: chat }).catch(e => Alert.alert('无法停止', errorMessage(e))); }, [chat, request]);
  const older = useCallback(async () => {
    if (paging.current || !conversation?.hasMore || !connected) return;
    paging.current = true; dragged.current = false; setOlderBusy(true);
    try { await request('older', { key: chat }); } catch (e) { Alert.alert('无法加载更早消息', errorMessage(e)); } finally { paging.current = false; setOlderBusy(false); }
  }, [conversation?.hasMore, connected, chat, request]);
  const header = useCallback(({ item, index }: { item: TranscriptRow; index: number }) => <ChatRow row={item} provider={provider} header={item.kind === 'reply' && rows[index + 1]?.kind === 'user'} reuse={reuse} />, [provider, rows, reuse]);
  const subtitle = session ? `${deviceName(device?.name || '') || agentName(provider)} · ${projectName(session.cwd)}` : '';
  const status = !online ? '' : !session ? '' : offline ? '设备离线，等待恢复连接' : chatStatus && chatStatus !== '已连接' ? chatStatus : '';
  const [slow, setSlow] = useState(false);
  const syncing = status === '正在连接' || status === '正在同步';
  useEffect(() => {
    const timer = setTimeout(() => setSlow(syncing), syncing ? 400 : 0);
    return () => clearTimeout(timer);
  }, [syncing]);
  const footer = <View style={{ gap: 14, paddingTop: 4 }}>
    {!!conversation?.error && <Text style={{ fontSize: 14, color: color.red }}>{conversation.error}</Text>}
    {!!error && <Text style={{ fontSize: 14, color: color.red }} onPress={() => void select(chat).catch(() => {})}>{error} · 轻点重试</Text>}
    {conversation?.goal && <View style={{ flexDirection: 'row', gap: 8, padding: 12, borderRadius: 14, backgroundColor: color.fill }}><Icon name="target" size={15} color={color.tint} /><Text selectable style={{ flex: 1, fontSize: 14, lineHeight: 20, color: color.label }}><Text style={{ fontWeight: '600' }}>Goal · {String(conversation.goal.status || '')}  </Text>{String(conversation.goal.objective || '')}</Text></View>}
    {interactions.map(frame => <Interaction key={frame.interaction_id} frame={frame} answer={body => request('answer', { key: chat, interaction: frame.interaction_id, body })} />)}
    {running && connected && !interactions.length && <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}><ActivityIndicator size="small" /><Text style={{ fontSize: 14, color: color.secondary }}>{agentName(provider)} 正在处理</Text></View>}
  </View>;
  const empty = !online ? <Empty icon="wifiSlash" title="Mac 未连接" detail="Mac 恢复中转后，对话会继续同步。" />
    : !listReady ? <Empty busy title="正在同步对话" />
    : !session ? <Empty icon="chat" title="对话已不在列表中" detail="它可能已在 Mac 上被删除或归档。" />
    : !connected ? <Empty busy title={chatStatus || '正在连接对话'} />
    : <Empty icon="sparkles" title="开始这个对话" detail={`任务会在 ${deviceName(device?.name || '') || '你的设备'} 上执行。`} />;
  const composer = <View style={{ gap: 8 }}>
    {!!(attachments.length || options.plan || options.goal || options.skill || options.mode) && <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 6, paddingHorizontal: 4 }}>
      {attachments.map(a => <Chip key={a.id} icon={a.mime.startsWith('image/') ? 'photo' : 'doc'} label={a.name} clear={() => setAttachments(prev => prev.filter(x => x.id !== a.id))} />)}
      {options.plan && <Chip icon="plan" label="先制定计划" clear={() => change({ plan: false })} />}
      {options.goal && <Chip icon="target" label={`Goal · ${options.goal}`} clear={() => change({ goal: undefined })} />}
      {options.skill && <Chip icon="sparkles" label={options.skill.name} clear={() => change({ skill: undefined })} />}
      {options.mode && <Chip icon="mode" label={caps?.modes.find(m => m.id === options.mode)?.name || options.mode} clear={() => change({ mode: undefined })} />}
    </View>}
    <TextInput ref={input} accessibilityLabel="消息" multiline value={draft} onChangeText={setDraft} placeholder={!online ? '等待 Mac 连接' : offline ? '设备离线，可先写草稿' : syncing && slow ? '正在同步最新消息，可先写草稿' : running && caps?.steer ? '补充指令，Agent 会在合适时机采纳' : `给 ${agentName(provider)} 发消息`} placeholderTextColor={color.tertiary} editable={online && !sending}
      style={{ fontSize: 17, lineHeight: 22, color: color.label, minHeight: 36, maxHeight: 160, paddingHorizontal: 6, paddingTop: 8, paddingBottom: 6 }} />
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
      <View style={{ flex: 1 }}><ComposerMenu caps={caps} options={options} change={change} current={{ model: conversation?.model, effort: conversation?.effort, permission: conversation?.permission }} disabled={!connected || sending} attach={attach} goal={editGoal} context={conversation?.context} /></View>
      <Pressable accessibilityRole="button" accessibilityLabel={running && !steer ? '停止' : steer ? '追加指令' : '发送'} disabled={running && !steer ? !connected : !canSend} onPress={running && !steer ? stop : () => void send()} hitSlop={8}
        style={({ pressed }) => ({ width: 34, height: 34, borderRadius: 17, alignItems: 'center', justifyContent: 'center', backgroundColor: running && !steer ? color.label : color.tint, opacity: (running && !steer ? !connected : !canSend) ? 0.3 : pressed ? 0.7 : 1 })}>
        {sending ? <ActivityIndicator size="small" color="#FFFFFF" /> : <Icon name={running && !steer ? 'stop' : 'up'} size={16} color={running && !steer ? color.background : '#FFFFFF'} weight="bold" />}
      </Pressable>
    </View>
  </View>;
  return <>
    <Stack.Screen options={{ title: session?.title || '对话' }} />
    <Stack.Toolbar placement="right">
      <Stack.Toolbar.Button icon="info.circle" accessibilityLabel="对话信息" disabled={!session} onPress={() => router.push({ pathname: '/info/[key]', params: { key: chat } })} />
    </Stack.Toolbar>
    <KeyboardAvoidingView style={{ flex: 1, backgroundColor: color.background }} behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
      <FileOpener value={features.includes('artifact') && connected ? openFile : null}><FlatList ref={list} inverted data={rows} keyExtractor={r => r.id} renderItem={header} contentInsetAdjustmentBehavior="never" keyboardDismissMode="interactive" keyboardShouldPersistTaps="handled"
        contentContainerStyle={{ paddingHorizontal: 18, paddingTop: 12, paddingBottom: 16, gap: 18, flexGrow: 1, maxWidth: 820, width: '100%', alignSelf: 'center' }}
        initialNumToRender={10} maxToRenderPerBatch={6} windowSize={9} removeClippedSubviews={false}
        maintainVisibleContentPosition={atBottom ? undefined : { minIndexForVisible: 0 }}
        onScrollBeginDrag={() => { dragged.current = true; }}
        onScroll={e => {
          const { contentOffset, contentSize, layoutMeasurement } = e.nativeEvent;
          const near = contentOffset.y < 80;
          if (near !== atBottom) setAtBottom(near);
          if (dragged.current && contentOffset.y > 0 && contentSize.height - contentOffset.y - layoutMeasurement.height < 180) void older();
        }} scrollEventThrottle={48}
        ListFooterComponent={<>{!!subtitle && <Text style={{ fontSize: 13, color: color.secondary, textAlign: 'center' }} numberOfLines={1}>{subtitle}</Text>}{conversation?.hasMore && <View style={{ paddingVertical: 10, alignItems: 'center' }}>{olderBusy ? <ActivityIndicator /> : <Text onPress={() => void older()} style={{ color: color.tint, fontSize: 14 }}>加载更早的消息</Text>}</View>}</>}
        ListHeaderComponent={footer} ListEmptyComponent={empty} /></FileOpener>
      {!atBottom && rows.length > 0 && <Pressable accessibilityRole="button" accessibilityLabel="回到最新消息" onPress={() => scrollEnd()} style={{ position: 'absolute', right: 18, bottom: 150, width: 38, height: 38, borderRadius: 19, alignItems: 'center', justifyContent: 'center', backgroundColor: color.surface, borderWidth: 0.5, borderColor: color.separator }}><Icon name="arrowDown" size={16} color={color.label} /></Pressable>}
      {!!status && !syncing && !offline && <Text pointerEvents="none" style={{ position: 'absolute', alignSelf: 'center', top: 8, backgroundColor: color.surface, borderRadius: 10, overflow: 'hidden', paddingVertical: 4, paddingHorizontal: 10, fontSize: 12, color: color.secondary }}>{status}</Text>}
      <View style={{ paddingHorizontal: 12, paddingBottom: 8, paddingTop: 4 }}>
        {glass ? <GlassView glassEffectStyle="regular" isInteractive style={{ borderRadius: 26, paddingHorizontal: 10, paddingVertical: 8 }}>{composer}</GlassView>
          : <View style={{ borderRadius: 24, paddingHorizontal: 10, paddingVertical: 8, backgroundColor: color.surface, borderWidth: 0.5, borderColor: color.separator }}>{composer}</View>}
      </View>
    </KeyboardAvoidingView>
    <View style={{ position: 'absolute', left: 0, right: 0, top: 0 }} pointerEvents="box-none"><ConnectionBanner /></View>
  </>;
}
function Chip({ icon, label, clear }: { icon: 'photo' | 'doc' | 'plan' | 'target' | 'sparkles' | 'mode'; label: string; clear(): void }) {
  return <Pressable accessibilityRole="button" accessibilityLabel={`移除 ${label}`} onPress={() => { tap(); clear(); }} style={{ flexDirection: 'row', alignItems: 'center', gap: 5, paddingHorizontal: 9, paddingVertical: 5, borderRadius: 12, backgroundColor: color.fill, maxWidth: 220 }}>
    <Icon name={icon} size={12} color={color.tint} /><Text numberOfLines={1} style={{ fontSize: 13, color: color.label, flexShrink: 1 }}>{label}</Text><Icon name="close" size={9} color={color.secondary} />
  </Pressable>;
}
