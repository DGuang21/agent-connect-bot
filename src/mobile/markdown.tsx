import { createContext, memo, useContext, useMemo } from 'react';
import { Alert, Linking, ScrollView, Text, View } from 'react-native';
import * as Clipboard from 'expo-clipboard';
import { fileReference, markdownBlocks } from './presentation';
import { color, mono } from './theme';
import { Icon } from './icon';
import { tap } from './ui/haptics';

// Local file references open through the Mac; the chat provides the opener.
export const FileOpener = createContext<((path: string) => void) | null>(null);
// Native Text blocks: system font, Dynamic Type and long-press selection.
type Span = { text: string; code?: boolean; bold?: boolean; italic?: boolean; link?: string };
function spans(text: string): Span[] {
  const out: Span[] = [], re = /(`[^`\n]+`|\*\*[^*\n]+\*\*|\[[^\]\n]+\]\([^)\n]+\)|(?<![\w*])\*[^*\n]+\*(?!\w))/g;
  let at = 0;
  for (const m of text.matchAll(re)) {
    if (m.index! > at) out.push({ text: text.slice(at, m.index) });
    const v = m[0];
    if (v.startsWith('`')) out.push({ text: v.slice(1, -1), code: true });
    else if (v.startsWith('**')) out.push({ text: v.slice(2, -2), bold: true });
    else if (v.startsWith('[')) { const l = v.match(/^\[([^\]]+)\]\(([^)]+)\)$/)!; out.push({ text: l[1], link: l[2] }); }
    else out.push({ text: v.slice(1, -1), italic: true });
    at = m.index! + v.length;
  }
  if (at < text.length) out.push({ text: text.slice(at) });
  return out;
}
function Inline({ text }: { text: string }) {
  const openFile = useContext(FileOpener);
  const follow = (link: string) => /^https?:/i.test(link) ? void Linking.openURL(link).catch(() => {}) : /^[a-z][a-z\d+.-]*:/i.test(link) && !link.startsWith('sandbox:') ? Alert.alert('不支持的链接', link) : openFile ? openFile(fileReference(link)) : Alert.alert('文件引用', link);
  return <>{spans(text).map((s, i) => s.code ? <Text key={i} style={{ fontFamily: mono, fontSize: 14, backgroundColor: color.fill }}>{s.text}</Text>
    : s.link ? <Text key={i} accessibilityRole="link" style={{ color: color.tint }} onPress={() => follow(s.link!)}>{s.text}</Text>
    : <Text key={i} style={{ fontWeight: s.bold ? '600' : undefined, fontStyle: s.italic ? 'italic' : undefined }}>{s.text}</Text>)}</>;
}
type Block = { type: 'heading'; level: number; text: string } | { type: 'paragraph'; text: string } | { type: 'list'; rows: { marker: string; text: string; indent: number }[] } | { type: 'quote'; text: string } | { type: 'table'; rows: string[][] } | { type: 'rule' } | { type: 'code'; language: string; text: string };
const cells = (line: string) => line.trim().replace(/^\||\|$/g, '').split('|').map(c => c.trim());
const listRow = (line: string) => { const m = line.match(/^(\s*)([-*+]|\d+[.)])\s+(.*)$/); if (!m) return null; const task = m[3].match(/^\[( |x|X)\]\s+(.*)$/); return { indent: Math.min(4, Math.floor(m[1].length / 2)), marker: task ? (task[1] === ' ' ? '☐' : '☑') : /\d/.test(m[2]) ? m[2] : '•', text: task ? task[2] : m[3] }; };
export function parseBlocks(text: string): Block[] {
  const out: Block[] = [];
  for (const b of markdownBlocks(text)) {
    if (b.type === 'code') { out.push(b); continue; }
    const lines = b.text.split('\n'); let i = 0, para: string[] = [];
    const flush = () => { if (para.length) { out.push({ type: 'paragraph', text: para.join('\n') }); para = []; } };
    while (i < lines.length) {
      const line = lines[i], t = line.trim();
      if (!t) { flush(); i++; continue; }
      if (i + 1 < lines.length && t.includes('|') && /^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?$/.test(lines[i + 1].trim())) {
        flush(); const rows = [cells(t)]; i += 2; while (i < lines.length && lines[i].includes('|') && lines[i].trim()) rows.push(cells(lines[i++])); out.push({ type: 'table', rows }); continue;
      }
      if (/^([-*_])\1{2,}$/.test(t)) { flush(); out.push({ type: 'rule' }); i++; continue; }
      const h = t.match(/^(#{1,6})\s+(.+)$/); if (h) { flush(); out.push({ type: 'heading', level: h[1].length, text: h[2] }); i++; continue; }
      if (listRow(line)) { flush(); const rows = []; while (i < lines.length && listRow(lines[i])) rows.push(listRow(lines[i++])!); out.push({ type: 'list', rows }); continue; }
      if (t.startsWith('>')) { flush(); const q = []; while (i < lines.length && lines[i].trim().startsWith('>')) q.push(lines[i++].trim().replace(/^>\s?/, '')); out.push({ type: 'quote', text: q.join('\n') }); continue; }
      para.push(line); i++;
    }
    flush();
  }
  return out;
}
export function CodeBlock({ language, text }: { language: string; text: string }) {
  const lines = text.split('\n').length;
  return <View style={{ borderRadius: 12, backgroundColor: color.code, overflow: 'hidden' }}>
    <View style={{ flexDirection: 'row', alignItems: 'center', paddingHorizontal: 12, paddingVertical: 8, gap: 6 }}>
      <Text style={{ flex: 1, fontSize: 12, color: color.secondary, fontWeight: '500' }}>{language || '代码'} · {lines} 行</Text>
      <Text accessibilityRole="button" onPress={() => { void Clipboard.setStringAsync(text); tap(); }} style={{ fontSize: 12, color: color.tint }}><Icon name="copy" size={12} color={color.tint} /> 复制</Text>
    </View>
    <ScrollView horizontal showsHorizontalScrollIndicator={false} nestedScrollEnabled><Text selectable style={{ fontFamily: mono, fontSize: 13, lineHeight: 19, color: color.label, paddingHorizontal: 12, paddingBottom: 12 }}>{text.length > 20000 ? text.slice(0, 20000) + '\n…' : text}</Text></ScrollView>
  </View>;
}
export const Markdown = memo(function Markdown({ text }: { text: string }) {
  const blocks = useMemo(() => parseBlocks(text), [text]);
  const body = { fontSize: 17, lineHeight: 25, color: color.label } as const;
  return <View style={{ gap: 12 }}>{blocks.map((b, i) => {
    switch (b.type) {
      case 'code': return <CodeBlock key={i} language={b.language} text={b.text} />;
      case 'heading': return <Text key={i} selectable style={{ ...body, fontSize: b.level === 1 ? 22 : b.level === 2 ? 20 : 18, lineHeight: b.level < 3 ? 28 : 25, fontWeight: '700', marginTop: i ? 6 : 0 }}><Inline text={b.text} /></Text>;
      case 'rule': return <View key={i} style={{ height: 0.5, backgroundColor: color.separator, marginVertical: 4 }} />;
      case 'quote': return <View key={i} style={{ borderLeftWidth: 3, borderLeftColor: color.separator, paddingLeft: 12 }}><Text selectable style={{ ...body, color: color.secondary }}><Inline text={b.text} /></Text></View>;
      case 'list': return <View key={i} style={{ gap: 6 }}>{b.rows.map((r, j) => <View key={j} style={{ flexDirection: 'row', gap: 8, paddingLeft: r.indent * 18 }}><Text style={{ ...body, minWidth: 16, textAlign: 'right', color: r.marker === '•' ? color.label : color.secondary }}>{r.marker}</Text><Text selectable style={{ ...body, flex: 1 }}><Inline text={r.text} /></Text></View>)}</View>;
      case 'table': {
        const columns = Math.max(...b.rows.map(r => r.length)), widths = Array.from({ length: columns }, (_, c) => Math.min(220, Math.max(90, ...b.rows.map(r => (r[c]?.length || 0) * 8 + 24))));
        return <ScrollView key={i} horizontal showsHorizontalScrollIndicator={false} style={{ borderRadius: 10, borderWidth: 0.5, borderColor: color.separator }}><View>{b.rows.map((r, j) => <View key={j} style={{ flexDirection: 'row', backgroundColor: j ? undefined : color.fill, borderTopWidth: j ? 0.5 : 0, borderTopColor: color.separator }}>{widths.map((w, c) => <Text key={c} selectable style={{ width: w, padding: 9, fontSize: 14, lineHeight: 20, color: color.label, fontWeight: j ? '400' : '600' }}><Inline text={r[c] || ''} /></Text>)}</View>)}</View></ScrollView>;
      }
      default: return <Text key={i} selectable style={body}><Inline text={b.text} /></Text>;
    }
  })}</View>;
});
