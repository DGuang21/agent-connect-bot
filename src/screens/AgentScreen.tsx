import React, { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { ActivityIndicator, AppState, FlatList, KeyboardAvoidingView, Linking, Modal, Platform, Pressable, ScrollView, Text, TextInput, View, useWindowDimensions } from 'react-native';
import { StatusBar } from 'expo-status-bar';
import { SafeAreaView } from 'react-native-safe-area-context';
import { KimiClient, emptyConversation, reduceFrame, type Device, type Session, type Item } from '../core/kimi';
import { runtime, codexRuntime, cancelCodexAuthorization } from '../runtime';
import { CodexClient } from '../core/codex';
import { router, useLocalSearchParams } from 'expo-router';
import { Button, Bubble, Interaction, styles } from '../ui';

const clients = { kimi: new KimiClient(runtime), codex: new CodexClient(codexRuntime) };
type Provider = keyof typeof clients;
const message = (error: unknown) => error instanceof Error ? error.message : '连接失败，请重试';
function Main({ provider }: { provider: Provider }) {
  const client = clients[provider], label = provider === 'codex' ? 'Codex' : 'Kimi';
  const params = useLocalSearchParams<{ panel?: string; chat?: string; device?: string }>();
  const settings = params.panel === 'settings', newChat = params.panel === 'new';
  const setSettings = (value: boolean) => router.setParams({ panel: value ? 'settings' : '' });
  const setNewChat = (value: boolean) => router.setParams({ panel: value ? 'new' : '' });
  const [authorized, setAuthorized] = useState(provider === 'kimi' || clients.codex.authorized);
  const [authBusy, setAuthBusy] = useState(false), [pairCode, setPairCode] = useState(''), [notice, setNotice] = useState(''), [authError, setAuthError] = useState('');
  const switchProvider = (value: Provider) => router.replace({ pathname: '/direct', params: { provider: value } });
  const providerPicker = <View style={styles.row}><Button subtle={provider !== 'kimi'} label="Kimi" onPress={() => switchProvider('kimi')} /><Button subtle={provider !== 'codex'} label="Codex" onPress={() => switchProvider('codex')} /></View>;
  const enroll = async () => { setAuthBusy(true); setAuthError(''); try { await clients.codex.authorizeDevice(); setAuthorized(true); setNotice('设备验证完成，请输入桌面 App 显示的配对码。'); } catch (e) { setAuthError(message(e)); } finally { setAuthBusy(false); } };
  const pair = async () => { setAuthBusy(true); setError(''); try { const result = await clients.codex.pair(pairCode); setPairCode(''); setNotice('配对成功'); if (result.environment_id) router.setParams({ device: result.environment_id, chat: '' }); setReconnectKey(k => k + 1); await loadDevices(result.environment_id); } catch (e) { setError(message(e)); } finally { setAuthBusy(false); } };

  const { width } = useWindowDimensions(); const wide = width >= 850;
  const [ready, setReady] = useState(false), [signedIn, setSignedIn] = useState(false), [flow, setFlow] = useState<any>(null);
  const [loginBusy, setLoginBusy] = useState(false), [error, setError] = useState('');
  const [devices, setDevices] = useState<Device[]>([]), [device, setDevice] = useState<Device>();
  const [sessions, setSessions] = useState<Session[]>([]), [selectedSession, saveSelectedSession] = useState<Session>(), [nextPage, setNextPage] = useState<string>();
  const [search, setSearch] = useState(''), [loading, setLoading] = useState(false);
  const [conversation, setConversation] = useState(emptyConversation), [connection, setConnection] = useState('未连接');
  const [draft, setDraft] = useState(''), [sending, setSending] = useState(false), [cwd, setCwd] = useState('');
  const [foreground, setForeground] = useState(AppState.currentState === 'active'), [reconnectKey, setReconnectKey] = useState(0), [olderBusy, setOlderBusy] = useState(false);
  const session = params.chat ? (sessions.find(s => s.id === params.chat) || (selectedSession?.id === params.chat ? selectedSession : undefined)) : undefined;
  const setSession = (value: Session | undefined) => { saveSelectedSession(value); router.setParams({ chat: value?.id || '' }); };
  const pendingSend = useRef<{ text: string; id: string } | null>(null), list = useRef<FlatList<Item>>(null), atBottom = useRef(true);
  const selection = useRef(''), deviceSelection = useRef('');
  const selectedKey = `${device?.device_id}/${session?.id}`;
  const [conversationKey, setConversationKey] = useState(selectedKey);
  if (conversationKey !== selectedKey) { setConversationKey(selectedKey); setConversation(emptyConversation()); setDraft(''); }
  useLayoutEffect(() => { selection.current = selectedKey; deviceSelection.current = device?.device_id || ''; pendingSend.current = null; atBottom.current = true; }, [selectedKey, device?.device_id]);
  useEffect(() => () => { if (provider === 'codex') clients.codex.suspend(); }, [provider]);
  useEffect(() => { client.restore().then(value => { setSignedIn(value); setAuthorized(provider === 'kimi' || clients.codex.authorized); }).catch(e => setError(message(e))).finally(() => setReady(true)); const sub = AppState.addEventListener('change', state => setForeground(state === 'active')); return () => sub.remove(); }, [client, provider]);
  useEffect(() => {
    if (!flow) return;
    let cancelled = false, timer: ReturnType<typeof setTimeout>; let interval = Math.max(5, flow.interval || 5) * 1000;
    const poll = async () => {
      try { const result = await client.pollLogin(flow); if (cancelled) return; if (result === 'success') { setFlow(null); setSignedIn(true); setError(''); return; } if (result === 'slow_down') interval += 5000; timer = setTimeout(poll, interval); }
      catch (e) { if (!cancelled) { setFlow(null); setError(message(e)); } }
    };
    timer = setTimeout(poll, interval); return () => { cancelled = true; clearTimeout(timer); };
  }, [flow, client]);
  const loadDevices = useCallback(async (preferred?: string) => { setLoading(true); try { const res = await client.devices(); setDevices(res.devices); setDevice(prev => res.devices.find(x => x.device_id === (preferred || params.device || prev?.device_id)) || res.devices.find(x => x.status === 'online') || res.devices[0]); setError(''); } catch (e) { setError(message(e)); } finally { setLoading(false); } }, [client, params.device]);
  useEffect(() => { if (signedIn) void loadDevices(); }, [signedIn, loadDevices]);
  const loadSessions = useCallback(async (cursor?: string) => {
    if (!device || !authorized || device.status !== 'online') return; const id = device.device_id; setLoading(true);
    try { const res = await client.sessions(id, cursor); if (deviceSelection.current !== id) return; setSessions(prev => cursor ? [...new Map([...prev, ...res.items].map(x => [x.id, x])).values()] : res.items); setNextPage(res.has_more ? res.next_page_token : undefined); setError(''); }
    catch (e) { if (deviceSelection.current === id) setError(message(e)); } finally { setLoading(false); }
  }, [client, device, authorized]);
  // This effect starts an external request; its immediate state update is the loading indicator.
  // eslint-disable-next-line react-hooks/set-state-in-effect
  useEffect(() => { if (device) void loadSessions(); }, [device, loadSessions]);
  useEffect(() => {
    if (!device || device.status !== 'online' || !authorized || !signedIn || !foreground) { if (provider === 'codex') clients.codex.suspend(); return; }
    return client.watch(device.device_id, session?.id, frame => {
      if (frame.type === 'session' && frame.session) setSessions(prev => {
        if (frame.change === 'deleted' || frame.change === 'archived') return prev.filter(x => x.id !== frame.session.id);
        return [frame.session, ...prev.filter(x => x.id !== frame.session.id)].sort((a, b) => b.updated_at.localeCompare(a.updated_at));
      });
      if (frame.session_id === session?.id) setConversation(prev => reduceFrame(prev, frame));
    }, status => { setConnection(status); if (status === '正在连接' || status === '正在重连') setConversation(prev => ({ ...prev, interactions: [] })); });
  }, [client, provider, signedIn, authorized, device, session?.id, foreground, reconnectKey]);
  const login = async () => { setLoginBusy(true); setError(''); try { setFlow(await client.beginLogin()); } catch (e) { setError(message(e)); } finally { setLoginBusy(false); } };
  const send = async () => {
    if (!device || !session || !draft.trim() || sending) return;
    const text = draft.trim(), selected = selection.current;
    if (!pendingSend.current || pendingSend.current.text !== text) pendingSend.current = { text, id: runtime.uuid() };
    setSending(true); setError('');
    try { await client.send(device.device_id, session.id, text, pendingSend.current.id); if (selected === selection.current) { setDraft(''); pendingSend.current = null; atBottom.current = true; } }
    catch (e) { if (selected === selection.current) setError(message(e)); } finally { setSending(false); }
  };
  const create = async () => { if (!device || !cwd.trim()) return; setLoading(true); try { const created = await client.createSession(device.device_id, cwd.trim()); setSessions(prev => [created, ...prev.filter(s => s.id !== created.id)]); setSession(created); setNewChat(false); } catch (e) { setError(message(e)); } finally { setLoading(false); } };
  const older = async () => {
    if (!device || !session || !conversation.agentId || !conversation.turns.length) return;
    const selected = selection.current; setOlderBusy(true); atBottom.current = false;
    try { const result = await client.older(device.device_id, session.id, conversation.agentId, conversation.turns[0].ordinal); if (selection.current === selected) setConversation(prev => ({ ...prev, hasMore: result.has_more, turns: [...new Map([...result.turns, ...prev.turns].map(t => [t.turn_id, t])).values()].sort((a, b) => a.ordinal - b.ordinal) })); }
    catch (e) { setError(message(e)); } finally { setOlderBusy(false); }
  };
  if (!ready) return <View style={styles.center}><ActivityIndicator color="#007aff" /></View>;
  if (!signedIn) return <SafeAreaView style={styles.root}><ScrollView contentContainerStyle={styles.login}><Text style={styles.wordmark}>agent / connect</Text><View style={styles.brandMark}><Text style={styles.brandMarkText}>a↗</Text></View><Text style={styles.hero}>让你的 Agent，{wide ? '\n' : ''}随时在手边。</Text><Text style={styles.subtitle}>直接连接 Mac 上的 Kimi Code 与 Codex。\n看进度、继续对话、处理审批。</Text><View style={styles.loginCard}>{providerPicker}<Text style={styles.sectionTitle}>连接 {label}</Text>{flow ? <><Text style={styles.muted}>在官方页面授权后，客户端会自动连接。</Text><Text selectable style={styles.authCode}>{flow.user_code}</Text><Button label={`打开 ${label} 授权页面`} onPress={() => void Linking.openURL(flow.verification_uri_complete || flow.verification_uri)} /><Text style={styles.muted}>{provider === 'kimi' ? '也可打开 kimi.com/code/authorize_device，输入上方验证码。' : '输入授权码完成登录，再验证和配对这台设备。'}</Text><Button subtle label="取消" onPress={() => { setFlow(null); void client.logout(); }} /></> : <><Text style={styles.muted}>使用你自己的账号登录。主机需要已开启远程控制。</Text>{provider === 'codex' && codexRuntime.readDesktopLogin && <Button subtle label="使用本机 Codex 账号" onPress={() => void clients.codex.useDesktopLogin().then(() => { setSignedIn(true); setAuthorized(clients.codex.authorized); }).catch(e => setError(message(e)))} />}<Button label={loginBusy ? '正在获取授权码…' : '登录并连接'} disabled={loginBusy} onPress={() => void login()} /></>}{!!error && <Text style={styles.error}>{error}</Text>}</View><Text style={styles.footerNote}>iPhone + macOS · 直连官方远程服务</Text></ScrollView><StatusBar style="dark" /></SafeAreaView>;
  const items = conversation.turns.flatMap(t => t.items || []), busy = conversation.turns.some(t => t.status === 'running');
  const filtered = sessions.filter(s => `${s.title} ${s.last_prompt || ''} ${s.cwd || ''}`.toLowerCase().includes(search.toLowerCase()));
  return <SafeAreaView style={styles.root}><View style={[styles.appHeader, !wide && { paddingHorizontal: 14 }]}><Text style={[styles.wordmark, !wide && { fontSize: 16 }]}>agent / connect</Text><View style={styles.row}>{wide && <Text style={styles.muted}>远程连接</Text>}{providerPicker}<Button subtle label="连接" onPress={() => setSettings(true)} /></View></View>
    <View style={styles.workspace}>
      {(wide || !session) && <View style={[styles.sidebar, wide && { flexGrow: 0, flexShrink: 0, flexBasis: 320, width: 320, borderRightWidth: 1, borderColor: '#e5e5ea' }]}>
        <View style={styles.sidebarHeading}><Text style={styles.sectionTitle}>我的会话</Text><Button subtle label="＋ 新建" disabled={!device || device.status !== 'online' || !authorized || loading} onPress={() => { setCwd(session?.cwd || session?.metadata?.cwd || sessions[0]?.cwd || ''); setNewChat(true); }} /></View>
        {devices.length > 0 && <ScrollView horizontal style={{ flexGrow: 0 }} contentContainerStyle={{ gap: 8 }} showsHorizontalScrollIndicator={false}>{devices.map(d => <Pressable key={d.device_id} onPress={() => { setDevice(d); setSessions([]); setNextPage(undefined); router.setParams({ device: d.device_id, chat: '' }); }} style={[styles.deviceChip, device?.device_id === d.device_id && styles.choiceSelected]}><Text style={styles.small}>{d.status === 'online' ? '●' : '○'} {d.alias || '我的 Mac'}</Text></Pressable>)}</ScrollView>}
        <TextInput style={styles.search} placeholder="搜索已加载的会话" accessibilityLabel="搜索会话" value={search} onChangeText={setSearch} />
        <FlatList data={filtered} keyExtractor={s => s.id} refreshing={loading} onRefresh={() => void loadSessions()} contentContainerStyle={{ gap: 6, paddingBottom: 20 }} ListEmptyComponent={<View style={styles.emptySmall}><Text style={styles.muted}>{loading ? '正在加载…' : !authorized ? '请先打开连接管理，完成 Codex 设备验证与配对。' : device?.status === 'offline' ? '这台设备不在线，请打开桌面客户端。' : devices.length ? '还没有会话，可以新建一个。' : `没有发现远程设备。请在 ${label} 中开启远程控制。`}</Text></View>} renderItem={({ item }) => <Pressable testID="session-row" style={[styles.session, session?.id === item.id && styles.sessionSelected]} onPress={() => { setSession(item); setError(''); }}><View style={styles.row}><Text style={[styles.sessionTitle, { flex: 1 }]} numberOfLines={1}>{item.title || item.last_prompt || '新会话'}</Text>{item.pending_interaction && item.pending_interaction !== 'none' ? <Text style={styles.attention}>待处理</Text> : item.activity && item.activity !== 'idle' ? <View style={styles.liveDot} /> : null}</View><Text style={styles.muted} numberOfLines={2}>{item.last_prompt || item.cwd || item.metadata?.cwd || '暂无消息'}</Text><Text style={styles.sessionMeta} numberOfLines={1}>{(item.cwd || item.metadata?.cwd || '').split('/').filter(Boolean).pop()} · {new Date(item.updated_at).toLocaleDateString('zh-CN', { month: 'short', day: 'numeric' })}</Text></Pressable>} ListFooterComponent={nextPage ? <Button subtle disabled={loading} label="加载更多会话" onPress={() => void loadSessions(nextPage)} /> : undefined} />
        <Button subtle disabled={loading} label="刷新设备与会话" onPress={() => { void loadDevices(); void loadSessions(); }} />
      </View>}
      {(wide || session) && <KeyboardAvoidingView behavior={Platform.OS === 'ios' ? 'padding' : undefined} style={styles.chat}>
        {session ? <><View style={styles.chatHeader}>{!wide && <Button subtle label="‹ 返回" onPress={() => setSession(undefined)} />}<View style={{ flex: 1 }}><Text style={styles.sectionTitle} numberOfLines={1}>{session.title || '新会话'}</Text><Text numberOfLines={1} style={styles.muted}>{foreground ? connection : '后台暂停'} · {session.cwd || session.metadata?.cwd || device?.alias}</Text></View><Button subtle label="重连" onPress={() => setReconnectKey(k => k + 1)} /></View>
          {!!conversation.error && <Text style={styles.errorBanner}>{conversation.error}</Text>}
          <FlatList ref={list} data={items} keyExtractor={i => i.item_id} renderItem={({ item }) => <Bubble item={item} />} contentContainerStyle={styles.transcript} onScroll={event => { const { contentOffset, contentSize, layoutMeasurement } = event.nativeEvent; atBottom.current = contentSize.height - contentOffset.y - layoutMeasurement.height < 120; }} scrollEventThrottle={100} onContentSizeChange={() => { if (atBottom.current) list.current?.scrollToEnd({ animated: false }); }} ListHeaderComponent={conversation.hasMore ? <Button subtle disabled={olderBusy} label={olderBusy ? '加载中…' : '查看更早的消息'} onPress={() => void older()} /> : undefined} ListEmptyComponent={<View style={styles.emptySmall}><Text style={styles.muted}>{connection === '已连接' ? '从第一条消息开始。' : '正在同步会话…'}</Text></View>} ListFooterComponent={<>{conversation.interactions.map(frame => <Interaction key={frame.interaction_id} frame={frame} onAnswer={async body => { await client.answer(device!.device_id, session.id, frame.interaction_id, body); setConversation(prev => ({ ...prev, interactions: prev.interactions.filter(x => x.interaction_id !== frame.interaction_id) })); }} />)}</>} />
          <View style={styles.composer}><TextInput accessibilityLabel="消息" value={draft} onChangeText={setDraft} placeholder={`让 ${label} 继续处理…`} multiline editable={!sending} style={styles.messageInput} /><View style={[styles.row, { justifyContent: 'space-between' }]}><Text style={styles.muted}>{busy ? '● 正在处理' : '在你的 Mac 上执行'}</Text><View style={styles.row}>{busy && <Button subtle label="停止" onPress={() => void client.abort(device!.device_id, session.id).catch(e => setError(message(e)))} />}<Button label={sending ? '发送中…' : '发送 ↑'} disabled={sending || !draft.trim() || connection !== '已连接'} onPress={() => void send()} /></View></View></View>
        </> : <View style={styles.center}><Text style={styles.hero}>继续你的工作。</Text><Text style={styles.subtitle}>选择一个会话，或从新的想法开始。</Text></View>}
      </KeyboardAvoidingView>}
    </View>
    {!!error && <Pressable onPress={() => setError('')} style={styles.errorBanner}><Text style={styles.error}>{error}　×</Text></Pressable>}
    {(settings || newChat) && <Modal visible transparent animationType="fade" onRequestClose={() => { setSettings(false); setNewChat(false); }}><View style={styles.modalBackdrop}><ScrollView style={{ maxHeight: '90%', width: '100%', maxWidth: 510 }} contentContainerStyle={styles.modalCard}><View style={[styles.row, { justifyContent: 'space-between' }]}><Text style={styles.sectionTitle}>{newChat ? '新建会话' : '连接管理'}</Text><Button subtle label="关闭" onPress={() => { setSettings(false); setNewChat(false); }} /></View>{newChat ? <><Text style={styles.muted}>输入这台 Mac 上的项目绝对路径</Text><TextInput autoCapitalize="none" autoCorrect={false} style={styles.input} value={cwd} onChangeText={setCwd} placeholder="/Users/你/project/my-app" accessibilityLabel="项目路径" /><Button label="创建会话" disabled={loading || !cwd.trim().startsWith('/')} onPress={() => void create()} />{!!error && <Text style={styles.error}>{error}</Text>}</> : <>{providerPicker}<View style={styles.connectionCard}><Text style={styles.sectionTitle}>{label} <Text style={styles.connected}>已登录</Text></Text><Text style={styles.muted}>{devices.length} 台设备 · 官方远程服务直连</Text>
          {provider === 'codex' && <><Text style={styles.muted}>{authorized ? '设备已验证。在 Codex 桌面 App 的设置 → 连接 → 控制这台 Mac 中获取配对码。' : '首次连接需要在 OpenAI 官方页面验证账号，并为这台设备注册安全密钥。'}</Text><Button label={authBusy ? '正在验证…' : authorized ? '重新验证设备' : '验证这台设备'} disabled={authBusy} onPress={() => void enroll()} />{authBusy && <Button subtle label="取消验证" onPress={() => void cancelCodexAuthorization()} />}{authorized && <><TextInput accessibilityLabel="Codex 配对码" autoCapitalize="characters" autoCorrect={false} style={styles.input} value={pairCode} onChangeText={setPairCode} placeholder="输入 8 位配对码或粘贴配对链接" /><Button label="配对 Codex 桌面 App" disabled={authBusy || !pairCode.trim()} onPress={() => void pair()} /></>}{!!notice && <Text style={styles.connected}>{notice}</Text>}{!!authError && <Text style={styles.error}>{authError}</Text>}</>}
          <Button subtle label={`退出 ${label} 登录`} disabled={authBusy} onPress={() => void client.logout().then(() => { setSignedIn(false); setAuthorized(false); setSettings(false); setDevice(undefined); setSession(undefined); setDevices([]); setSessions([]); }).catch(e => setError(message(e)))} /></View>{!!error && <Text style={styles.error}>{error}</Text>}<Text style={styles.footerNote}>Agent Connect 0.2 · iPhone + macOS</Text></>}</ScrollView></View></Modal>}<StatusBar style="dark" />
  </SafeAreaView>;
}
export default function AgentScreen() { const { provider } = useLocalSearchParams<{ provider?: string }>(); const selected: Provider = provider === 'codex' ? 'codex' : 'kimi'; return <Main key={selected} provider={selected} />; }
