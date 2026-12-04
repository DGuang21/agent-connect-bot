import { useRef, useState } from 'react';
import { Pressable, ScrollView, Text, TextInput, View } from 'react-native';
import type { Frame } from '../core/kimi';
import { Icon } from './icon';
import { color, mono } from './theme';
import { success, tap, warning } from './ui/haptics';
import { errorMessage } from '../relay/protocol';
import { NativeButton } from './ui/native-button';

// Approval and question prompts from the Agent. Answers go to the Mac's answer RPC.
export function Interaction({ frame, answer }: { frame: Frame; answer(body: unknown): Promise<unknown> }) {
  const [busy, setBusy] = useState(false), [error, setError] = useState(''), [answers, setAnswers] = useState<Record<string, any>>({}), pending = useRef(false);
  const submit = async (body: unknown) => { if (pending.current) return; pending.current = true; setBusy(true); setError(''); try { await answer(body); success(); } catch (e) { warning(); setError(errorMessage(e)); } finally { pending.current = false; setBusy(false); } };
  const request = frame.request || {}, questions: any[] = request.questions || [], approval = frame.kind === 'approval';
  const display = request.tool_input_display, preview = typeof display === 'string' ? display : display != null ? JSON.stringify(display, null, 2) : '';
  const complete = questions.length > 0 && questions.every(q => { const a = answers[q.id]; return a && (a.kind === 'single' || a.option_ids?.length || a.text?.trim()); });
  return <View style={{ borderRadius: 18, backgroundColor: color.surface, borderWidth: 0.5, borderColor: color.separator, padding: 16, gap: 12 }}>
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
      <Icon name={approval ? 'hand' : 'question'} size={16} color={color.orange} />
      <Text style={{ fontSize: 16, fontWeight: '600', color: color.label, flex: 1 }}>{approval ? '需要你的确认' : 'Agent 有问题要问你'}</Text>
      {approval && !!request.tool_name && <Text style={{ fontFamily: mono, fontSize: 12, color: color.secondary }}>{String(request.tool_name)}</Text>}
    </View>
    {approval ? <>
      <Text selectable style={{ fontSize: 16, lineHeight: 22, color: color.label }}>{String(request.action || '是否允许这次操作？')}</Text>
      {!!preview && <ScrollView style={{ maxHeight: 180, borderRadius: 10, backgroundColor: color.code }} nestedScrollEnabled><Text selectable style={{ fontFamily: mono, fontSize: 12, lineHeight: 18, color: color.secondary, padding: 10 }}>{preview.slice(0, 20000)}</Text></ScrollView>}
      <View style={{ flexDirection: 'row', gap: 10 }}>
        <NativeButton title="拒绝" role="cancel" disabled={busy} onPress={() => void submit({ kind: 'approval', decision: 'rejected' })} />
        <NativeButton title={busy ? '正在提交…' : '允许这一次'} prominent disabled={busy} onPress={() => void submit({ kind: 'approval', decision: 'approved' })} />
      </View>
    </> : <>
      {questions.map(q => <View key={q.id} style={{ gap: 8 }}>
        <Text style={{ fontSize: 16, lineHeight: 22, color: color.label, fontWeight: '500' }}>{q.question || q.title || q.header}</Text>
        {!!q.body && <Text style={{ fontSize: 14, color: color.secondary }}>{q.body}</Text>}
        <View style={{ borderRadius: 12, overflow: 'hidden', backgroundColor: color.fill }}>
          {(q.options || []).map((o: any, i: number) => {
            const on = answers[q.id]?.option_id === o.id || answers[q.id]?.option_ids?.includes(o.id);
            return <Pressable key={o.id} accessibilityRole={q.multi_select ? 'checkbox' : 'radio'} accessibilityState={{ checked: !!on, disabled: busy }} disabled={busy} onPress={() => { tap(); setAnswers(prev => { const ids: string[] = prev[q.id]?.option_ids || []; return { ...prev, [q.id]: q.multi_select ? { kind: 'multi', option_ids: ids.includes(o.id) ? ids.filter(x => x !== o.id) : [...ids, o.id] } : { kind: 'single', option_id: o.id } }; }); }}
              style={({ pressed }) => ({ flexDirection: 'row', alignItems: 'center', gap: 10, paddingHorizontal: 12, paddingVertical: 11, borderTopWidth: i ? 0.5 : 0, borderTopColor: color.separator, opacity: pressed ? 0.6 : 1 })}>
              <View style={{ flex: 1, gap: 2 }}><Text style={{ fontSize: 15, color: color.label }}>{o.label}</Text>{!!o.description && <Text style={{ fontSize: 13, color: color.secondary }}>{o.description}</Text>}</View>
              {on && <Icon name="check" size={15} color={color.tint} weight="semibold" />}
            </Pressable>;
          })}
        </View>
        {q.allow_other && <TextInput accessibilityLabel="自定义回答" placeholder="或写下你的回答" placeholderTextColor={color.tertiary} editable={!busy} value={answers[q.id]?.kind === 'other' ? answers[q.id].text : ''} onChangeText={text => setAnswers(prev => ({ ...prev, [q.id]: { kind: 'other', text } }))} style={{ fontSize: 15, color: color.label, backgroundColor: color.fill, borderRadius: 10, paddingHorizontal: 12, paddingVertical: 10 }} />}
      </View>)}
      <NativeButton title={busy ? '正在提交…' : '提交回答'} prominent disabled={busy || !complete} onPress={() => void submit({ kind: 'question', answers, method: 'click' })} />
    </>}
    {!!error && <Text accessibilityRole="alert" style={{ fontSize: 13, color: color.red }}>{error}</Text>}
  </View>;
}
