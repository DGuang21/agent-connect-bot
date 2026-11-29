import { useCallback, useRef, useState } from 'react';
import { Pressable, Text, View } from 'react-native';
import { useRelay } from '../relay/context';
import { errorMessage } from '../relay/protocol';
import { m } from './components';
import { usePalette } from './theme';
export function useAction() {
  const { setError } = useRelay(), [busy, setBusy] = useState(''), pending = useRef(false);
  const run = useCallback(async (name: string, action: () => Promise<unknown>) => {
    if (pending.current) return;
    pending.current = true; setBusy(name); setError('');
    try { await action(); } catch (e) { setError(errorMessage(e)); }
    finally { pending.current = false; setBusy(''); }
  }, [setError]);
  return { busy, run };
}
export function ErrorNotice() {
  const { error, setError } = useRelay(), p = usePalette();
  return error ? <View style={[m.row, { paddingHorizontal: 16, paddingVertical: 10, backgroundColor: p.warningBg }]}><Text accessibilityRole="alert" style={[m.caption, { color: p.danger, flex: 1 }]}>{error}</Text><Pressable accessibilityRole="button" accessibilityLabel="关闭提示" onPress={() => setError('')} hitSlop={12}><Text style={{ color: p.secondary, fontSize: 22 }}>×</Text></Pressable></View> : null;
}
export function ConnectionNotice() {
  const { state, reconnect } = useRelay(), p = usePalette();
  return state.connected && state.online ? null : <View style={[m.row, { paddingHorizontal: 16, paddingVertical: 8, backgroundColor: p.warningBg }]}><View style={{ width: 5, height: 5, borderRadius: 3, backgroundColor: p.warning }} /><Text style={[m.caption, { color: p.warning, flex: 1 }]}>{state.connected ? 'Mac 已断开' : state.status}</Text>{!state.connected && <Pressable accessibilityRole="button" onPress={reconnect} hitSlop={8}><Text style={{ color: p.warning, fontSize: 12 }}>重试</Text></Pressable>}</View>;
}
