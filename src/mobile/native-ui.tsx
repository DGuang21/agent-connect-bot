import { useEffect, type ComponentProps } from 'react';
import { Host, Button, TextInput, useNativeState } from '@expo/ui';
import { useColorScheme } from 'react-native';

export const accent = '#007AFF';
export function NativeHost(props: ComponentProps<typeof Host>) {
  const colorScheme = useColorScheme() === 'dark' ? 'dark' : 'light';
  return <Host seedColor={accent} colorScheme={colorScheme} {...props} />;
}
export function NativeButton({ label, onPress, disabled, subtle }: { label: string; onPress(): void; disabled?: boolean; subtle?: boolean }) {
  return <NativeHost matchContents><Button label={label} onPress={onPress} disabled={disabled} variant={subtle ? 'text' : 'filled'} /></NativeHost>;
}
export function NativeInput({ value, onChangeText, ...props }: Omit<ComponentProps<typeof TextInput>, 'value'> & { value: string; onChangeText(text: string): void }) {
  const nativeValue = useNativeState(value);
  useEffect(() => { if (nativeValue.get() !== value) nativeValue.set(value); }, [value, nativeValue]);
  return <TextInput {...props} value={nativeValue} onChangeText={onChangeText} />;
}
