import { useEffect, useRef, useState } from 'react';
import * as SecureStore from 'expo-secure-store';
import type { ListGrouping } from './presentation';
type ViewPreferences = { grouping: ListGrouping; pins: string[] };
const empty = (): ViewPreferences => ({ grouping: 'merged', pins: [] });
export function useListPreferences(hostID?: string) {
  const [value, setValue] = useState<ViewPreferences>(empty), [loaded, setLoaded] = useState('');
  const writing = useRef(Promise.resolve());
  useEffect(() => {
    let cancelled = false;
    if (hostID) void SecureStore.getItemAsync('phone-view-' + hostID).then(raw => {
      if (cancelled) return;
      try { const parsed = JSON.parse(raw || '{}'); setValue({ grouping: ['merged', 'device', 'project'].includes(parsed.grouping) ? parsed.grouping : 'merged', pins: Array.isArray(parsed.pins) ? parsed.pins.filter((id: unknown) => typeof id === 'string').slice(0,12) : [] }); } catch { /* Invalid view preferences do not affect pairing. */ }
      setLoaded(hostID);
    }).catch(() => { if (!cancelled) setLoaded(hostID); });
    return () => { cancelled = true; };
  }, [hostID]);
  const change = (next: ViewPreferences) => {
    if (!hostID || loaded !== hostID) return;
    const raw = JSON.stringify(next);
    if (raw.length > 1800 || next.pins.length > 12) throw new Error('最多置顶 12 个对话，请先取消一个置顶。');
    setValue(next);
    writing.current = writing.current.catch(() => {}).then(() => SecureStore.setItemAsync('phone-view-' + hostID, raw));
    // Preferences are cosmetic; a failed write should not disconnect the account.
    void writing.current.catch(() => {});
  };
  return { ...(loaded === hostID ? value : empty()), ready: !!hostID && loaded === hostID, setGrouping: (grouping: ListGrouping) => change({ ...value, grouping }), togglePin: (id: string) => change({ ...value, pins: value.pins.includes(id) ? value.pins.filter(v => v !== id) : [...value.pins, id] }) };
}
