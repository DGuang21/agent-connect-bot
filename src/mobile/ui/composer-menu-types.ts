import type { AgentCapabilities, SendOptions } from '../../core/agent';
import type { ContextUsage } from '../../core/context';
export type ComposerMenuProps = {
  caps: AgentCapabilities | null; options: SendOptions; change(patch: Partial<SendOptions>): void;
  current: { model?: string; effort?: string; permission?: string }; disabled: boolean;
  attach(source: 'photos' | 'camera' | 'files'): void; goal(): void; context?: ContextUsage;
};
export const effortName = (e: string) => ({ none: '关闭', minimal: '最低', low: '低', medium: '中', high: '高', xhigh: '最高', max: '最高' } as Record<string, string>)[e] || e;
