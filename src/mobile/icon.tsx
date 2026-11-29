import { Text, View } from 'react-native';
import type { IconName, IconProps } from './icon-types';
import { usePalette } from './theme';
const symbols: Record<IconName, string> = { back: '‹', close: '×', search: '⌕', compose: '＋', devices: '▣', chevron: '›', down: '⌄', up: '↑', more: '···', folder: '▱', filter: '≡', pin: '◆', chat: '▤', check: '✓', plus: '+', stop: '■', clock: '↶', copy: '⧉', quote: '❞', bolt: 'ϟ', offline: '⊘', sliders: '≡', code: '〈/〉', target: '◎', paperclip: '＋', skill: '✧', mcp: '◇' };
export function Icon({ name, size = 20, color }: IconProps) { const p = usePalette(); return <View pointerEvents="none" style={{ width: size + 2, height: size + 2, alignItems: 'center', justifyContent: 'center' }}><Text style={{ color: color || p.secondary, fontSize: size, lineHeight: size + 2 }}>{symbols[name]}</Text></View>; }
