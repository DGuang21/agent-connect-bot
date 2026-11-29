import type { Conversation, Item } from './kimi';
type ProjectedItem = Item | { item_id: string; native_ref: true; text?: undefined };

// Ordered native events carry a full first snapshot, then only changed items.
// Compare serialized values, not object identity: ACP mutates chunk objects.
export class NativeChatProjection {
  private key = '';
  private items = new Map<string, string>();
  reset() { this.key = ''; this.items.clear(); }
  project(key: string, conversation: Conversation) {
    if (key !== this.key) { this.items.clear(); this.key = key; }
    const next = new Map<string, string>();
    const turns = conversation.turns.map(turn => ({ ...turn, items: turn.items.map((item): ProjectedItem => {
      const id = JSON.stringify([turn.turn_id, item.item_id]), value = JSON.stringify(item);
      next.set(id, value);
      return this.items.get(id) === value ? { item_id: item.item_id, native_ref: true } : item;
    }) }));
    this.items = next;
    return { ...conversation, turns };
  }
}
