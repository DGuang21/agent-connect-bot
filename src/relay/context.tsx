import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type PropsWithChildren } from 'react';
import { AppState } from 'react-native';
import { RelayMobile, initialMobileState } from './mobile';
import { errorMessage, type MobileCredentials, type RelaySocket } from './protocol';
import { forgetRelay, loadRelay } from './storage';
import { DraftStore } from './drafts';

function useConnection() {
  const [ready, setReady] = useState(false), [credentials, setCredentials] = useState<MobileCredentials | null>(null);
  const [state, setState] = useState(initialMobileState), [error, setError] = useState('');
  const [drafts] = useState(() => new DraftStore()), setDrafts = drafts.set;
  const pendingSends = useRef(new Map<string, { text: string; id: string }>());
  const client = useRef<RelayMobile | null>(null), generation = useRef(0);
  const reload = useCallback(() => {
    const currentGeneration = ++generation.current;
    return loadRelay().then(saved => {
      if (currentGeneration !== generation.current) return;
      client.current?.stop(); client.current = null; setCredentials(saved); setState(initialMobileState()); setError(''); drafts.clear(); pendingSends.current.clear();
      if (saved) {
        const next = new RelayMobile(saved, url => new WebSocket(url) as unknown as RelaySocket, value => { if (client.current === next) setState(value); }, () => {
          if (client.current !== next) return;
          next.stop(); client.current = null; setCredentials(null); drafts.clear(); pendingSends.current.clear();
          setError('配对已失效或已被 Mac 撤销，请重新扫码。');
          void forgetRelay().catch(e => setError(errorMessage(e)));
        });
        client.current = next;
        if (AppState.currentState === 'active') next.start();
      }
    }).catch(e => { if (currentGeneration === generation.current) setError(errorMessage(e)); })
      .finally(() => { if (currentGeneration === generation.current) setReady(true); });
  }, [drafts]);
  const disconnect = useCallback(() => { generation.current++; client.current?.stop(); client.current = null; }, []);
  useEffect(() => {
    void reload();
    const subscription = AppState.addEventListener('change', value => {
      if (value === 'active') client.current?.start(); else client.current?.stop();
    });
    return () => { subscription.remove(); disconnect(); };
  }, [reload, disconnect]);
  const request = useCallback((method: string, values: any = {}) => client.current?.request(method, values) ?? Promise.reject(new Error('请先连接 Mac')), []);
  const select = useCallback((key: string) => client.current?.select(key) ?? Promise.reject(new Error('请先连接 Mac')), []);
  const reconnect = useCallback(() => { setError(''); client.current?.reconnect(); }, []);
  const forget = useCallback(async () => {
    await forgetRelay(); generation.current++; client.current?.stop(); client.current = null;
    setCredentials(null); setState(initialMobileState()); drafts.clear(); pendingSends.current.clear(); setError('');
  }, [drafts]);
  const canOperate = state.connected && state.online;
  // Stable identity unless something consumers render actually changed.
  return useMemo(() => ({ ready, credentials, state, error, setError, reload, request, select, reconnect, forget, drafts, setDrafts, pendingSends, canOperate }), [ready, credentials, state, error, reload, request, select, reconnect, forget, drafts, setDrafts, canOperate]);
}
const RelayContext = createContext<ReturnType<typeof useConnection> | null>(null);
export function RelayProvider({ children }: PropsWithChildren) {
  const value = useConnection();
  return <RelayContext value={value}>{children}</RelayContext>;
}
export function useRelay() {
  const context = useContext(RelayContext);
  if (!context) throw new Error('RelayProvider is required');
  return context;
}
