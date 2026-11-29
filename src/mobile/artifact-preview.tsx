import { createContext, useContext, useEffect, useRef, useState, type PropsWithChildren } from 'react';
import { ActivityIndicator, Image, ScrollView, Text, View } from 'react-native';
import { toByteArray } from 'base64-js';
import { useRelay } from '../relay/context';
import { Sheet, m } from './components';
import { usePalette } from './theme';
const ArtifactContext = createContext<(path: string) => void>(() => {});
export const useArtifact = () => useContext(ArtifactContext);
export function ArtifactProvider({ chat, children }: PropsWithChildren<{ chat: string }>) {
  const { request, canOperate } = useRelay(), p = usePalette(), revision = useRef(0);
  const [path, setPath] = useState(''), [file, setFile] = useState<{ dataBase64: string; mime?: string } | null>(null), [error, setError] = useState('');
  // Losing the connection (or unmounting) closes the preview and drops in-flight results.
  useEffect(() => { if (!canOperate) return; const counter = revision; return () => { counter.current++; setFile(null); setPath(''); setError(''); }; }, [canOperate]);
  useEffect(() => () => { revision.current++; }, []);
  const open = (reference: string) => { const current = ++revision.current; setPath(reference); setFile(null); setError(''); void request('artifact', { key: chat, path: reference }).then(value => { if (current === revision.current) setFile(value); }, e => { if (current === revision.current) setError(e.message); }); };
  const image = file?.mime?.startsWith('image/'), text = file && !image && (file.mime?.startsWith('text/') || /json|javascript|xml/.test(file.mime || '') || /\.(md|txt|log|json|ts|tsx|py|swift|go|rs|yaml|yml|html|css|js|csv)$/i.test(path));
  return <ArtifactContext value={open}>{children}<Sheet visible={!!path && canOperate} title={path.split('/').at(-1) || '工件预览'} onClose={() => { revision.current++; setPath(''); setFile(null); }}>
    <View style={{ padding: 16 }}><Text numberOfLines={2} style={[m.caption, { color: p.secondary }]}>{path}</Text></View>
    {error ? <Text style={{ padding: 20, color: p.danger }}>{error}</Text> : !file ? <ActivityIndicator color={p.accent} /> : image ? <Image accessibilityLabel="工件图片" source={{ uri: `data:${file.mime};base64,${file.dataBase64}` }} resizeMode="contain" style={{ flex: 1, margin: 16 }} /> : text ? <ScrollView contentContainerStyle={{ padding: 20 }}><Text selectable style={[m.body, { color: p.text, fontFamily: 'monospace' }]}>{new TextDecoder().decode(toByteArray(file.dataBase64))}</Text></ScrollView> : <Text style={[m.body, { padding: 20, color: p.secondary }]}>已收到工件。这个格式暂不支持手机内预览，请在 Mac 查看。</Text>}
  </Sheet></ArtifactContext>;
}
