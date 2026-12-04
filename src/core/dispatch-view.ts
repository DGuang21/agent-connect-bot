import type { Conversation, Item } from './kimi';
import { contextTag, parseDispatch, type DispatchRequest } from './text-dispatch';

/**
 * How Agent Connect's own traffic is shown in the transcript: the hidden context it
 * prepends, the results it sends back, and the `agent-connect` blocks Agents write.
 */
export type DispatchView = { action: DispatchRequest['action']; title: string; detail: string };
const open = '<' + contextTag + '>', close = '</' + contextTag + '>';

export function dispatchView(request: DispatchRequest, name: (deviceId: string) => string = id => id): DispatchView {
  const a = request.args || {};
  switch (request.action) {
    case 'list_devices': return { action: request.action, title: '查看已连接的设备', detail: '' };
    case 'list_projects': return { action: request.action, title: '查看项目', detail: a.deviceId ? name(String(a.deviceId)) : '全部设备' };
    case 'list_conversations': return { action: request.action, title: '查找对话', detail: a.search ? `“${a.search}”` : '' };
    case 'read_conversation': return { action: request.action, title: '读取对话进度', detail: '' };
    case 'create_task': return { action: request.action, title: '派出任务', detail: (a.deviceId ? name(String(a.deviceId)) + ' · ' : '') + String(a.prompt || '').slice(0, 160) };
  }
}

/** Results message: how many requests ran and how many failed. */
function resultSummary(body: string) {
  try {
    const value = JSON.parse(body);
    const results: any[] = Array.isArray(value.results) ? value.results : [];
    const failed = results.filter(r => !r.ok).length;
    return { count: results.length, failed, notes: results.map(r => ({ action: String(r.action || ''), ok: !!r.ok, error: r.ok ? '' : String(r.error || '') })) };
  } catch { return { count: 0, failed: 0, notes: [] }; }
}

function decorate(item: Item, name: (deviceId: string) => string): Item {
  const text = item.text || '';
  if (item.type === 'user_message' && text.includes(open)) {
    const start = text.indexOf(open), end = text.lastIndexOf(close);
    const hidden = end > start ? text.slice(start + open.length, end) : text.slice(start + open.length);
    const visible = (text.slice(0, start) + (end > start ? text.slice(end + close.length) : '')).trim();
    if (hidden.trimStart().startsWith('{"results"')) {
      const summary = resultSummary(hidden.trim());
      return { ...item, context_kind: 'dispatch_result', dispatch_result: summary, text: '' };
    }
    const handoff = hidden.match(/你接手一段进行中的对话。之前由 (.+?)（.*?）在项目 (.+?) 中处理，原对话：「([\s\S]*?)」。\n下面是(完整对话记录|对话摘要)/);
    if (handoff) return { ...item, context_kind: 'handoff', handoff: { agent: handoff[1], cwd: handoff[2], title: handoff[3], mode: handoff[4] === '对话摘要' ? 'summary' : 'full' }, text: visible.replace(/^接手「[\s\S]*?」：/, '').trim() };
    return { ...item, text: visible };
  }
  if (item.type === 'assistant_message' && text.includes('```agent-connect')) {
    const { requests } = parseDispatch(text, item.item_id);
    if (requests.length) return { ...item, dispatch_requests: requests.map(r => dispatchView(r, name)) };
  }
  return item;
}

export function decorateConversation(conversation: Conversation, name: (deviceId: string) => string = id => id): Conversation {
  return { ...conversation, turns: conversation.turns.map(turn => ({ ...turn, items: turn.items.map(item => decorate(item, name)) })) };
}
