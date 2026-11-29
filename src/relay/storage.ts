import * as SecureStore from 'expo-secure-store';
import { Platform } from 'react-native';
import { parsePairingLink, type MobileCredentials } from './protocol';

const key = 'agent-connect.relay';
export const allowLocalRelay = __DEV__ && process.env.EXPO_PUBLIC_RELAY_DEV === '1';
export async function loadRelay(): Promise<MobileCredentials | null> {
  if (Platform.OS === 'web') return null;
  const value = await SecureStore.getItemAsync(key); return value ? JSON.parse(value) : null;
}
export async function forgetRelay() { if (Platform.OS !== 'web') await SecureStore.deleteItemAsync(key); }
export async function pairRelay(link: string): Promise<MobileCredentials> {
  if (Platform.OS === 'web') throw new Error('请使用 Agent Connect 手机 App 扫码');
  const { server, ticket } = parsePairingLink(link, allowLocalRelay);
  const controller = new AbortController(), timer = setTimeout(() => controller.abort(), 15000);
  try {
    const response = await fetch(server + '/v1/pair', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ ticket, name: Platform.OS === 'ios' ? '我的 iPhone / iPad' : '我的 Android' }), signal: controller.signal });
    const value = await response.json();
    if (!response.ok) throw new Error(value.error || '配对失败，请重新生成二维码');
    if (![value.hostId, value.deviceId, value.token].every(v => typeof v === 'string' && /^[\w-]{43}$/.test(v))) throw new Error('服务器返回的配对信息无效');
    const credentials: MobileCredentials = { server, hostId: value.hostId, deviceId: value.deviceId, token: value.token, hostName: String(value.hostName || '我的 Mac') };
    await SecureStore.setItemAsync(key, JSON.stringify(credentials), { keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY });
    return credentials;
  } finally { clearTimeout(timer); }
}
