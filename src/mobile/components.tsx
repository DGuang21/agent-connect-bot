import { type PropsWithChildren } from 'react';
import { ActivityIndicator, Image, Modal, Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { agentBrand, agentName } from './presentation';
import { usePalette } from './theme';
import { Icon } from './icon';
import type { IconName } from './icon-types';

const brands: Record<string, number> = { codex: require('./assets/codex.png'), kimi: require('./assets/kimi.png'), claude: require('./assets/claude.png'), hermes: require('./assets/hermes.png'), deepseek: require('./assets/deepseek.png'), openclaw: require('./assets/openclaw.png') };
export function AgentIcon({ provider, size = 24 }: { provider: string; size?: number }) { const p = usePalette(), source = brands[agentBrand(provider)]; return source ? <Image source={source} accessibilityLabel={agentName(provider)} style={{ width: size, height: size, borderRadius: size * .22 }} resizeMode="contain" /> : <View style={{ width: size, height: size, borderRadius: 6, backgroundColor: p.soft, alignItems: 'center', justifyContent: 'center' }}><Text style={{ color: p.secondary, fontSize: size / 2 }}>A</Text></View>; }
export function Action({ label, onPress, symbol, disabled, primary, compact }: { label: string; onPress(): void; symbol?: string; disabled?: boolean; primary?: boolean; compact?: boolean }) {
  const p = usePalette(); return <Pressable accessibilityRole="button" accessibilityLabel={label} disabled={disabled} onPress={onPress} hitSlop={4} style={({ pressed }) => [{ minHeight: compact ? 34 : 44, paddingHorizontal: compact ? 10 : 14, borderRadius: 11, justifyContent: 'center', alignItems: 'center', flexDirection: 'row', gap: 7, backgroundColor: primary ? p.accent : p.soft, opacity: disabled ? .4 : pressed ? .65 : 1 }]}><Text style={{ fontSize: 14, fontWeight: '600', color: primary ? '#FFF' : p.text }}>{symbol ? symbol + ' ' : ''}{label}</Text></Pressable>;
}
export function EmptyState({ title, detail, busy, children }: PropsWithChildren<{ title: string; detail?: string; busy?: boolean }>) {
  const p = usePalette(); return <View style={{ padding: 28, gap: 12, alignItems: 'center', justifyContent: 'center', flexGrow: 1 }}>{busy && <ActivityIndicator color={p.accent} />}<Text style={{ color: p.text, fontSize: 18, fontWeight: '600', textAlign: 'center' }}>{title}</Text>{!!detail && <Text style={{ color: p.secondary, fontSize: 14, lineHeight: 21, textAlign: 'center' }}>{detail}</Text>}{children}</View>;
}
export function IconButton({ name, label, onPress, disabled, active, size = 19 }: { name: IconName; label: string; onPress(): void; disabled?: boolean; active?: boolean; size?: number }) {
  const p = usePalette();
  return <Pressable accessibilityRole="button" accessibilityLabel={label} disabled={disabled} onPress={onPress} style={({ pressed }) => ({ width: 40, height: 40, borderRadius: 13, alignItems: 'center', justifyContent: 'center', backgroundColor: active ? p.accentSoft : pressed ? p.soft : 'transparent', opacity: disabled ? .35 : 1 })}><Icon name={name} size={size} color={active ? p.accent : p.text} /></Pressable>;
}
export function ScreenHeader({ title, detail, leading, trailing }: { title: string; detail?: string; leading?: React.ReactNode; trailing?: React.ReactNode }) {
  const p = usePalette();
  return <View style={[m.row, { height: 58, paddingHorizontal: 12, gap: 8, backgroundColor: p.bg }]}>{leading}<View style={{ flex: 1, gap: 3 }}><Text numberOfLines={1} accessibilityRole="header" style={{ fontSize: 16, fontWeight: '600', color: p.text, letterSpacing: -.25 }}>{title}</Text>{!!detail && <Text numberOfLines={1} style={{ fontSize: 11, color: p.secondary }}>{detail}</Text>}</View>{trailing}</View>;
}
export function Sheet({ visible, title, onClose, children }: PropsWithChildren<{ visible: boolean; title: string; onClose(): void }>) {
  const p = usePalette(), insets = useSafeAreaInsets();
  return <Modal visible={visible} animationType="slide" presentationStyle="pageSheet" onRequestClose={onClose} allowSwipeDismissal><View style={{ flex: 1, backgroundColor: p.bg, paddingBottom: insets.bottom }}><View style={[m.row, { paddingHorizontal: 20, paddingVertical: 12, borderBottomColor: p.line, borderBottomWidth: StyleSheet.hairlineWidth }]}><Text accessibilityRole="header" style={{ fontSize: 18, fontWeight: '600', color: p.text, flex: 1 }}>{title}</Text><Action label="完成" compact onPress={onClose} /></View>{children}</View></Modal>;
}
export function ContextRing({ used, total, estimated }: { used: number; total: number; estimated?: boolean }) {
  const p = usePalette(), value = Math.min(1, Math.max(0, total > 0 && Number.isFinite(used) ? used / total : 0)), color = value > .9 ? p.warning : p.accent;
  return <View accessibilityLabel={`${estimated ? '约 ' : ''}上下文 ${Math.round(value * 100)}%，${used.toLocaleString()} / ${total.toLocaleString()} tokens`} style={[m.row, { gap: 5 }]}><View style={{ width: 20, height: 20 }}>{Array.from({ length: 16 }, (_, i) => <View key={i} style={{ position: 'absolute', width: 2, height: 4, left: 9, top: 8, borderRadius: 1, backgroundColor: i / 16 < value ? color : p.line, transform: [{ rotate: `${i * 22.5}deg` }, { translateY: -8 }] }} />)}</View><Text style={{ fontSize: 11, color: p.secondary }}>{estimated ? '~' : ''}{Math.round(value * 100)}%</Text></View>;
}
export const m = StyleSheet.create({ row: { flexDirection: 'row', alignItems: 'center', gap: 10 }, flex: { flex: 1 }, section: { paddingHorizontal: 20, paddingTop: 18, paddingBottom: 8, fontSize: 12, fontWeight: '600' }, body: { fontSize: 15, lineHeight: 23 }, caption: { fontSize: 12, lineHeight: 18 }, input: { minHeight: 44, borderRadius: 11, paddingHorizontal: 12, paddingVertical: 10, fontSize: 15 }, card: { borderRadius: 16, padding: 16, gap: 10 } });
