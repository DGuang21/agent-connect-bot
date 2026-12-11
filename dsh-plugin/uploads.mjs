import { randomUUID } from 'node:crypto';

const fileLimit = 8 * 1024 * 1024,
  messageLimit = 12 * 1024 * 1024;
const imageTypes = new Set(['image/png', 'image/jpeg', 'image/gif', 'image/webp']);

async function collect(stream, signal) {
  const chunks = [];
  let size = 0;
  for await (const chunk of stream) {
    signal?.throwIfAborted();
    size += chunk.byteLength;
    if (size > fileLimit) throw Error('每个附件最多 8 MB');
    chunks.push(chunk);
  }
  return Buffer.concat(chunks, size);
}
function decodeText(data) {
  let text;
  try {
    text = new TextDecoder('utf-8', { fatal: true }).decode(data);
  } catch {}
  if (text === undefined || text.includes('\0')) throw Error('当前连接仅支持 UTF-8 文本文件');
  return text;
}

// The DSH store owns the bytes. Upload receipts belong to a single conversation and expire.
export class Uploads {
  receipts = new Map();
  constructor(store) {
    this.store = store;
  }
  async stage(id, features, request) {
    const url = new URL(request.url),
      mime = url.searchParams.get('mediaType'),
      name = url.searchParams.get('name') || 'attachment';
    if (!features.online || features.readOnly) throw Error('当前会话只读或设备离线');
    if (mime ? !features.images || !imageTypes.has(mime) : !features.files)
      throw Error('当前 Agent 不支持这个附件类型');
    if (Number(request.headers.get('content-length')) > fileLimit) throw Error('每个附件最多 8 MB');
    const bytes = await collect(request.body || [], request.signal);
    if (!mime) decodeText(bytes);
    const ref = mime
      ? (await this.store.saveImages([{ name, data: bytes, mediaType: mime }]))[0]
      : await this.store.saveFile({ name, data: bytes });
    request.signal.throwIfAborted();
    const receiptId = randomUUID(),
      now = Date.now();
    for (const [key, r] of this.receipts) if (r.until <= now) this.receipts.delete(key);
    if (this.receipts.size >= 2048) throw Error('待发送附件过多');
    this.receipts.set(receiptId, { id, ref, mime, size: bytes.length, until: now + 3600000 });
    return { receiptId, [mime ? 'image' : 'file']: ref };
  }
  reserve(id, parts, requestId) {
    const keys = parts.filter((p) => p.type === 'file').map((p) => p.receiptId);
    const records = keys.map((k) => this.receipts.get(k));
    if (
      new Set(keys).size !== keys.length ||
      records.some((r) => !r || r.id !== id || r.until <= Date.now() || r.owner)
    )
      throw Error('附件已过期、不属于当前会话或正在发送');
    for (const r of records) r.owner = requestId;
    return {
      commit: () => {
        for (const k of keys) this.receipts.delete(k);
      },
      release: () => {
        for (const r of records) if (r.owner === requestId) delete r.owner;
      },
    };
  }
  async parts(id, parts, requestId, resolve = (key) => this.receipts.get(key)) {
    const attachments = [],
      blocks = [],
      receipts = [];
    let total = 0;
    for (const part of parts) {
      if (part.type === 'text') continue;
      if (part.type === 'image') {
        if (!imageTypes.has(part.mediaType) || typeof part.data !== 'string') throw Error('图片格式无效');
        const size = Buffer.byteLength(part.data, 'base64');
        if (size > fileLimit || (total += size) > messageLimit) throw Error('附件超过大小限制');
        attachments.push({
          id: requestId + '-' + attachments.length,
          name: part.name || 'image',
          mime: part.mediaType,
          size,
          data: part.data,
        });
        continue;
      }
      const record = part.type === 'file' && resolve(part.receiptId);
      if (!record || record.id !== id || record.until <= Date.now() || receipts.includes(part.receiptId))
        throw Error('附件已过期或不属于这个会话，请重新上传');
      if (record.size > fileLimit) throw Error('每个附件最多 8 MB');
      const { ref, mime } = record;
      const data = mime
        ? Buffer.from((await this.store.readImage(ref)).data)
        : await collect(this.store.readFileStream(ref));
      if (data.length > fileLimit || (total += data.length) > messageLimit) throw Error('附件超过大小限制');
      attachments.push({
        id: part.receiptId,
        name: ref.name,
        mime: mime || 'text/plain',
        size: data.length,
        ...(mime ? { data: data.toString('base64') } : { text: decodeText(data) }),
      });
      blocks.push({ type: mime ? 'image' : 'file', attachment: ref });
      receipts.push(part.receiptId);
    }
    return { attachments, blocks, receipts };
  }
  revoke(id) {
    for (const [key, r] of this.receipts) if (r.id === id) this.receipts.delete(key);
  }
}
