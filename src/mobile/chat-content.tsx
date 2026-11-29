import { memo, useState } from 'react';
import { Alert, Linking, Platform, Pressable, ScrollView, Share, Text, View } from 'react-native';
import type { Item } from '../core/kimi';
import { Action, AgentIcon, IconButton, Sheet, m } from './components';
import { agentName, markdownBlocks, promptText, toolInput, toolSummary, type TranscriptRow } from './presentation';
import { Icon } from './icon';
import { usePalette } from './theme';
const monospace = Platform.OS === 'ios' ? 'Menlo' : 'monospace';

function Inline({ text }: { text: string }) {
  const p = usePalette();
  const pieces = text.split(/(`[^`\n]+`|\*\*[^*]+\*\*|\[[^\]\n]+\]\(https?:\/\/[^\s)]+\))/g);
  return <>{pieces.map((part, i) => {
    if (part.startsWith('`') && part.endsWith('`')) return <Text key={i} style={{ fontFamily: monospace, fontSize: 13, backgroundColor: p.soft }}>{part.slice(1,-1)}</Text>;
    if (part.startsWith('**') && part.endsWith('**')) return <Text key={i} style={{ fontWeight: '600' }}>{part.slice(2,-2)}</Text>;
    const link = part.match(/^\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)$/);
    return link ? <Text key={i} accessibilityRole="link" style={{ color: p.accent }} onPress={() => void Linking.openURL(link[2]).catch(() => Alert.alert('无法打开链接'))}>{link[1]}</Text> : part;
  })}</>;
}
function MarkdownTable({ lines }: { lines: string[] }) {
  const p = usePalette();
  const cells = (line: string) => line.trim().replace(/^\||\|$/g, '').split('|').map(cell => cell.trim());
  const rows = lines.filter((line, index) => index !== 1 && line.trim()).map(cells);
  const columns = rows[0]?.length || 0;
  const widths = Array.from({ length: columns }, (_, index) => Math.min(220, Math.max(100, ...rows.map(row => (row[index]?.length || 0) * 7 + 24))));
  return <ScrollView horizontal contentContainerStyle={{ flexGrow: 1 }} style={{ borderRadius: 10, borderWidth: 1, borderColor: p.line }}><View style={{ flexGrow: 1, minWidth: widths.reduce((sum, width) => sum + width, 0) }}>{rows.map((row, i) => <View key={i} style={{ flexDirection: 'row', backgroundColor: i === 0 ? p.soft : p.surface, borderBottomWidth: i < rows.length - 1 ? .5 : 0, borderBottomColor: p.line }}>{Array.from({ length: columns }, (_, j) => <Text key={j} selectable style={{ width: widths[j], flexGrow: 1, padding: 10, color: p.text, fontSize: 13, lineHeight: 20, fontWeight: i === 0 ? '600' : '400' }}><Inline text={row[j] || ''} /></Text>)}</View>)}</View></ScrollView>;
}
function Code({ text, language }: { text: string; language: string }) {
  const p = usePalette(), [preview, setPreview] = useState(false), lines = text.split('\n').length;
  const code = (full: boolean) => <ScrollView nestedScrollEnabled style={full ? { flex: 1 } : { maxHeight: 220 }}><ScrollView horizontal nestedScrollEnabled><Text selectable style={{ fontFamily: monospace, fontSize: 12, lineHeight: 19, color: p.text, padding: 12 }}>{full ? text : text.slice(0,12000)}</Text></ScrollView></ScrollView>;
  return <View style={{ borderRadius: 12, backgroundColor: p.soft, overflow: 'hidden' }}><View style={[m.row, { paddingHorizontal: 12, paddingVertical: 9, borderBottomColor: p.line, borderBottomWidth: .5 }]}><Text style={[m.caption, { color: p.secondary, flex: 1 }]}>{language || '代码'} · {lines} 行</Text><Pressable accessibilityRole="button" onPress={() => setPreview(true)} hitSlop={8}><Text style={{ fontSize: 12, color: p.accent }}>展开</Text></Pressable></View>{code(false)}<Sheet visible={preview} title={language || '代码'} onClose={() => setPreview(false)}>{code(true)}<View style={{ padding: 16 }}><Action label="分享或复制代码" onPress={() => void Share.share({ message: text })} /></View></Sheet></View>;
}
export const Markdown = memo(function Markdown({ text }: { text: string }) {
  const p = usePalette();
  return <View style={{ gap: 10 }}>{markdownBlocks(text).map((block, i) => block.type === 'code' ? <Code key={i} language={block.language} text={block.text} /> : <View key={i} style={{ gap: 8 }}>{block.text.split(/\n\s*\n/).filter(Boolean).map((paragraph, j) => {
    const lines = paragraph.split('\n');
    if (lines.length > 1 && /^\|?\s*:?-{3,}:?\s*\|[\s|:\-]*$/.test(lines[1].trim())) return <MarkdownTable key={j} lines={lines} />;
    const heading = paragraph.match(/^(#{1,6})\s+(.+)$/);
    if (heading) return <Text key={j} selectable style={{ color: p.text, fontSize: heading[1].length < 3 ? 18 : 16, fontWeight: '600', lineHeight: 25, marginTop: 4 }}><Inline text={heading[2]} /></Text>;
    if (/^([-*_])\1{2,}$/.test(paragraph.trim())) return <View key={j} style={{ height: 1, backgroundColor: p.line, marginVertical: 5 }} />;
    return <Text key={j} selectable style={[m.body, { color: p.text }, paragraph.startsWith('>') && { borderLeftWidth: 2, borderLeftColor: p.line, paddingLeft: 10, color: p.secondary }]}><Inline text={paragraph.replace(/^>\s?/gm, '').replace(/^[-*]\s/gm, '• ')} /></Text>;
  })}</View>)}</View>;
});
function Tool({ item }: { item: Item }) {
  const p = usePalette(), [expanded, setExpanded] = useState(false), [tab, setTab] = useState('result'), [full, setFull] = useState(false);
  const input = toolInput(item), result = typeof (item.output ?? item.text ?? item.body ?? item.summary ?? item.error ?? '') === 'string' ? (item.output ?? item.text ?? item.body ?? item.summary ?? item.error ?? '') : JSON.stringify(item.output ?? item.body ?? item.summary ?? item.error, null, 2), title = item.type === 'reasoning' ? '思考过程' : item.name || item.title || item.type;
  const content = tab === 'input' ? input : result;
  return <View style={{ backgroundColor: expanded ? p.soft : undefined, borderRadius: 9 }}><Pressable accessibilityRole="button" accessibilityState={{ expanded }} onPress={() => { setExpanded(!expanded); if (!result) setTab('input'); }} style={[m.row, { paddingVertical: 10, paddingHorizontal: 9 }]}><Text style={{ color: p.faint, fontSize: 12 }}>{expanded ? '⌄' : '›'}</Text><View style={{ flex: 1, gap: 3 }}><Text numberOfLines={1} style={{ fontSize: 12, color: p.secondary, fontWeight: '500' }}>{title}{item.status === 'running' ? ' · 执行中' : ''}</Text>{!!toolSummary(item) && <Text numberOfLines={1} style={{ fontSize: 11, color: p.faint }}>{toolSummary(item)}</Text>}</View></Pressable>{expanded && <><View style={[m.row, { paddingHorizontal: 9, gap: 6 }]}>{input && <Action compact label="输入" onPress={() => setTab('input')} />}{!!result && <Action compact label="结果" onPress={() => setTab('result')} />}</View><ScrollView style={{ maxHeight: 220 }} nestedScrollEnabled><ScrollView horizontal nestedScrollEnabled><Text selectable style={{ padding: 12, color: p.secondary, fontFamily: monospace, fontSize: 11, lineHeight: 18 }}>{content.slice(0,16000) || '等待输出…'}</Text></ScrollView></ScrollView><View style={{ padding: 9 }}><Action compact label="查看完整记录" onPress={() => setFull(true)} /></View></>}<Sheet visible={full} title={title} onClose={() => setFull(false)}><ScrollView contentContainerStyle={{ padding: 18 }}><Text selectable style={{ color: p.text, fontFamily: monospace, fontSize: 12, lineHeight: 20 }}>{JSON.stringify(item, null, 2)}</Text></ScrollView></Sheet></View>;
}
export const ChatRow = memo(function ChatRow({ row, provider, reuse, highlight }: { row: TranscriptRow; provider: string; reuse(text: string, quote?: boolean): void; highlight?: boolean }) {
  const p = usePalette(), [expanded, setExpanded] = useState(false), [count, setCount] = useState(8), [actions, setActions] = useState(false);
  const item = row.items[0], text = row.kind === 'user' ? promptText(item.text) : item.text || '';
  if (row.kind === 'activity') return <View style={{ paddingVertical: 2 }}><Pressable accessibilityRole="button" accessibilityState={{ expanded }} onPress={() => setExpanded(!expanded)} style={[m.row, { paddingVertical: 8 }]}><Icon name={expanded ? 'down' : 'chevron'} size={11} /><Text style={{ fontSize: 12, color: p.secondary }}>执行过程 · {row.items.length}{row.running ? ' · 进行中' : ''}</Text></Pressable>{expanded && <View style={{ borderLeftWidth: 1, borderLeftColor: p.line, paddingLeft: 7 }}>{row.items.length > count && <Action compact label={`前面还有 ${row.items.length - count} 项`} onPress={() => setCount(count + 12)} />}{row.items.slice(-count).map(tool => <Tool key={tool.item_id} item={tool} />)}</View>}</View>;
  return <View style={{ gap: 10, paddingVertical: 4, backgroundColor: highlight ? p.accentSoft : undefined, borderRadius: 12 }}>
    {row.kind === 'reply' && <View style={[m.row, { gap: 6 }]}><AgentIcon provider={provider} size={20} /><Text style={{ fontSize: 12, fontWeight: '600', color: p.secondary }}>{agentName(provider)}</Text></View>}
    <View style={row.kind === 'user' ? { alignSelf: 'flex-end', maxWidth: '90%', backgroundColor: p.user, paddingHorizontal: 14, paddingVertical: 10, borderRadius: 16 } : {}}>{row.kind === 'user' ? <><Text selectable numberOfLines={expanded || text.length <= 700 ? undefined : 7} style={[m.body, { color: p.text }]}>{text}</Text>{text.length > 700 && <Pressable onPress={() => setExpanded(!expanded)} style={{ paddingTop: 8 }}><Text style={{ color: p.accent, fontSize: 12 }}>{expanded ? '收起' : '展开提问'}</Text></Pressable>}</> : <Markdown text={text || '…'} />}</View>
    <View style={[m.row, { justifyContent: row.kind === 'user' ? 'flex-end' : 'flex-start', gap: 2, marginTop: -5 }]}>
      <IconButton name="quote" label="引用消息" size={13} onPress={() => reuse(text, true)} />
      {row.kind === 'user' && <IconButton name="compose" label="再次编辑" size={13} onPress={() => reuse(text)} />}
      <IconButton name="more" label="查看原始消息" size={14} onPress={() => setActions(true)} />
    </View>
    <Sheet visible={actions} title="原始消息" onClose={() => setActions(false)}><ScrollView contentContainerStyle={{ padding: 20, gap: 20 }}><Text selectable style={[m.body, { color: p.text }]}>{text}</Text><Action label="分享或复制" onPress={() => void Share.share({ message: text })} /></ScrollView></Sheet>
  </View>;
});
