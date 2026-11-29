import { DarkTheme, DefaultTheme, Stack, ThemeProvider } from 'expo-router';
import { Platform, useColorScheme } from 'react-native';
import { RelayProvider } from '../relay/context';
import { usePalette } from '../mobile/theme';

export default function Layout() {
  const p = usePalette();
  const base = useColorScheme() === 'dark' ? DarkTheme : DefaultTheme;
  const theme = { ...base, colors: { ...base.colors, primary: p.accent, background: p.bg, card: p.surface, text: p.text, border: p.line } };
  if (Platform.OS === 'web') return <Stack screenOptions={{ headerShown: false }} />;
  return <RelayProvider><ThemeProvider value={theme}><Stack screenOptions={{ headerTransparent: false, headerTintColor: p.accent, headerTitleStyle: { color: p.text, fontSize: 17 }, headerStyle: { backgroundColor: p.bg }, headerShadowVisible: false, contentStyle: { backgroundColor: p.bg }, headerBackTitle: '返回' }}>
    {/* These screens draw their own header; hide the native one statically so modals never remount. */}
    <Stack.Screen name="index" options={{ title: '对话', headerShown: false }} />
    <Stack.Screen name="chat" options={{ title: '对话', headerShown: false }} />
    <Stack.Screen name="devices" options={{ title: '设备', presentation: 'modal', headerShown: false }} />
    <Stack.Screen name="new" options={{ title: '新建对话', presentation: 'modal', headerShown: false }} />
    <Stack.Screen name="tasks" options={{ title: '调度', headerShown: false }} />
    <Stack.Screen name="scan" options={{ title: '扫码连接 Mac' }} />
    <Stack.Screen name="connect" options={{ title: '连接 Mac' }} />
    <Stack.Screen name="direct" options={{ headerShown: false }} />
  </Stack></ThemeProvider></RelayProvider>;
}
