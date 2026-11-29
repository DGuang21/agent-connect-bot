import { useCallback, useRef, useState } from 'react';
import { AppState, Linking, Platform, ScrollView, Text, TextInput, View } from 'react-native';
import { CameraView, useCameraPermissions } from 'expo-camera';
import { router, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { allowLocalRelay } from '../relay/storage';
import { errorMessage, parsePairingLink } from '../relay/protocol';
import { Action, m } from '../mobile/components';
import { usePalette } from '../mobile/theme';
export default function RelayScanScreen() {
  const params = useLocalSearchParams<{ manual?: string }>(), p = usePalette();
  const [permission, requestPermission] = useCameraPermissions(), [camera, setCamera] = useState(params.manual !== '1');
  const [active, setActive] = useState(false), [error, setError] = useState(''), [manual, setManual] = useState('');
  const scanned = useRef(false);
  useFocusEffect(useCallback(() => { scanned.current = false; setActive(AppState.currentState === 'active'); const sub = AppState.addEventListener('change', value => setActive(value === 'active')); return () => { setActive(false); sub.remove(); }; }, []));
  const scan = (data: string) => {
    if (scanned.current) return;
    try { const values = parsePairingLink(data.trim(), allowLocalRelay); scanned.current = true; setActive(false); router.replace({ pathname: '/connect', params: values }); }
    catch (e) { setError(errorMessage(e)); }
  };
  return <ScrollView style={{ flex: 1, backgroundColor: p.bg }} keyboardShouldPersistTaps="handled" contentContainerStyle={{ padding: 20, gap: 20 }}>
    <View style={{ gap: 8 }}><Text style={{ color: p.text, fontSize: 25, fontWeight: '600' }}>连接你的 Mac</Text><Text style={[m.body, { color: p.secondary }]}>在 Mac「设置 → 设备 → 手机访问」中生成二维码，或复制配对链接到这里。</Text></View>
    {camera && permission?.granted && active && Platform.OS !== 'web' ? <View style={{ height: 230, borderRadius: 20, overflow: 'hidden', backgroundColor: p.soft }}><CameraView style={{ flex: 1 }} facing="back" barcodeScannerSettings={{ barcodeTypes: ['qr'] }} onBarcodeScanned={result => scan(result.data)} /><View pointerEvents="none" style={{ position: 'absolute', alignSelf: 'center', top: 28, width: 174, height: 174, borderWidth: 2, borderColor: '#FFFFFFBB', borderRadius: 16 }} /></View> : <View style={[m.card, { backgroundColor: p.surface }]}><Text style={[m.body, { color: p.text }]}>扫描配对二维码</Text><Action label={permission?.canAskAgain === false && !permission.granted ? '打开系统相机权限' : '打开相机'} onPress={() => { setCamera(true); void (permission?.canAskAgain === false && !permission.granted ? Linking.openSettings() : requestPermission()).catch(e => setError(errorMessage(e))); }} /></View>}
    <View style={[m.card, { backgroundColor: p.surface }]}><Text style={{ fontSize: 15, fontWeight: '600', color: p.text }}>粘贴配对链接</Text><TextInput accessibilityLabel="配对链接" autoCapitalize="none" autoCorrect={false} multiline value={manual} onChangeText={setManual} placeholder="agent-connect://connect?…" placeholderTextColor={p.faint} style={[m.input, { color: p.text, backgroundColor: p.soft, minHeight: 76, maxHeight: 120 }]} /><Action primary label="连接 Mac" disabled={!manual.trim()} onPress={() => scan(manual)} /></View>
    {!!error && <Text accessibilityRole="alert" style={[m.body, { color: p.danger }]}>{error}</Text>}
    <Text style={[m.caption, { color: p.secondary }]}>链接仅可使用一次。配对后自动保存连接，无需每次扫码。请只扫描你自己的 Mac。</Text>
  </ScrollView>;
}
