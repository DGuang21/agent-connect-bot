import { FlatList, Pressable, Text, View } from 'react-native';
import { router, useLocalSearchParams } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useRelay } from '../relay/context';
import { AgentIcon, EmptyState, IconButton, ScreenHeader, m } from '../mobile/components';
import { ConnectionNotice } from '../mobile/relay-hooks';
import { usePalette } from '../mobile/theme';
import { projectName } from '../mobile/presentation';
const labels: Record<string, string> = { submitting: '正在提交', accepted: '已接收', running: '进行中', needs_attention: '需要处理', completed: '已完成', failed: '失败', stopped: '已停止', unknown: '等待确认' };
export default function RelayTasksScreen() {
  const { state, canOperate } = useRelay(), { source } = useLocalSearchParams<{ source?: string }>(), p = usePalette(), insets = useSafeAreaInsets();
  const rows = state.workspace.dispatchTasks.filter(r => !source || r.source === source).slice().reverse();
  return <View style={{ flex: 1, paddingTop: insets.top, backgroundColor: p.bg }}><ScreenHeader title={source ? '本次对话的调度' : '任务调度'} detail="从主 Agent 到每台设备" leading={<IconButton name="back" label="返回" onPress={() => router.back()} />} /><ConnectionNotice /><FlatList data={canOperate ? rows : []} keyExtractor={r => r.id} contentContainerStyle={{ padding: 20, gap: 14, flexGrow: 1 }} renderItem={({ item }) => <Pressable disabled={!item.taskId} onPress={() => router.push({ pathname: '/chat', params: { key: item.taskId! } })} style={[m.card, { backgroundColor: p.surface, borderColor: p.line, borderWidth: .5, gap: 14 }]}><View style={m.row}><AgentIcon provider={item.provider} size={24} /><Text style={{ color: p.text, flex: 1, fontSize: 14, fontWeight: '600' }}>{item.deviceName}</Text><Text style={{ color: item.status === 'failed' ? p.danger : item.status === 'completed' ? p.green : p.accent, fontSize: 12 }}>{labels[item.status] || item.status}</Text></View><Text selectable style={[m.body, { color: p.text }]}>{item.prompt}</Text>{!!item.reason && <Text selectable style={[m.caption, { color: p.secondary }]}>调度原因 · {item.reason}</Text>}{!!item.summary && <Text selectable style={[m.body, { color: p.secondary }]}>{item.summary}</Text>}{!!item.error && <Text style={[m.caption, { color: p.danger }]}>{item.error}</Text>}<Text style={{ color: p.faint, fontSize: 11 }}>{projectName(item.cwd)} · {new Date(item.updatedAt).toLocaleString()}</Text></Pressable>} ListEmptyComponent={<EmptyState title={canOperate ? '还没有调度任务' : 'Mac 已断开'} detail={canOperate ? '主 Agent 下发任务后，这里会显示执行设备、Agent、原因与结果。' : undefined} />} /></View>;
}
