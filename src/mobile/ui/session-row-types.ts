import type { SessionAction } from '../../core/agent';
import type { HubSession } from '../../core/hub';
export type RowAction = SessionAction | 'read';
export type SessionRowProps = { session: HubSession; device: string; offline: boolean; actions: readonly SessionAction[]; open(s: HubSession): void; act(s: HubSession, action: RowAction): void; onAppear?: () => void };
