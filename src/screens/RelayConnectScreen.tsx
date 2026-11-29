import { useEffect, useRef, useState } from 'react';
import { View } from 'react-native';
import { router, useLocalSearchParams } from 'expo-router';
import { pairingLink, errorMessage } from '../relay/protocol';
import { pairRelay } from '../relay/storage';
import { useRelay } from '../relay/context';
import { Action, EmptyState } from '../mobile/components';
import { usePalette } from '../mobile/theme';
export default function RelayConnectScreen() {
  const { server, ticket } = useLocalSearchParams<{ server?: string; ticket?: string }>();
  const started = useRef(''), [error, setError] = useState(''), p = usePalette(), { reload } = useRelay();
  useEffect(() => {
    const link = pairingLink(server || '', ticket || '');
    if (started.current === link) return; started.current = link; setError('');
    void pairRelay(link).then(async () => { await reload(); router.dismissAll(); router.replace('/'); }, e => setError(errorMessage(e)));
  }, [server, ticket, reload]);
  return <View style={{ flex: 1, backgroundColor: p.bg }}><EmptyState busy={!error} title={error ? '暂时无法配对' : '正在连接你的 Mac'} detail={error || '正在验证配对，设备与对话随后会自动同步。'}>{error && <><Action primary label="重新扫码或粘贴链接" onPress={() => router.replace('/scan')} /><Action label="返回首页" onPress={() => router.replace('/')} /></>}</EmptyState></View>;
}
