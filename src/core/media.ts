import type { Attachment, SendOptions } from './agent';
import type { AppStream } from './stdio';

export const maxFileSize = 8 * 1024 * 1024;
export function checkBinary(a: Attachment) {
  const data = a.data;
  if (
    !Number.isSafeInteger(a.size) ||
    a.size < 0 ||
    a.size > maxFileSize ||
    typeof data !== 'string' ||
    data.length > Math.ceil(maxFileSize / 3) * 4 ||
    data.length % 4 ||
    !/^[A-Za-z0-9+/]*={0,2}$/.test(data) ||
    (data.length / 4) * 3 - (data.endsWith('==') ? 2 : data.endsWith('=') ? 1 : 0) !== a.size
  )
    throw Error('附件大小或编码无效');
  if (!a.name || a.name === '.' || a.name === '..' || /[/\\\x00-\x1f]/.test(a.name) || a.name.length > 255)
    throw Error('附件文件名无效');
  return data;
}

export const binaryFiles = (options?: SendOptions) =>
  (options?.attachments || []).filter((a) => a.text == null && !a.mime.startsWith('image/'));

// This metadata can be replayed by another client. It is never authority to
// open a path or fetch an attachment. Only the sender's scoped receipts are.
export function mediaSuffix(options?: SendOptions, paths: string[] = []) {
  if (!options?.attachments?.length || (!options.mediaId && !paths.length && !binaryFiles(options).length))
    return '';
  const names = options.attachments.map((a) => a.name);
  const meta = JSON.stringify({ id: options.mediaId, names, paths }).replace(/</g, '\\u003c');
  return '\n\n<agent_connect_media>' + meta + '</agent_connect_media>';
}

export function splitMedia(text = '') {
  const names: string[] = [],
    files: { name: string; text: string }[] = [];
  let id = '';
  const plain = text
    .replace(/<agent_connect_media>([^\n]{1,16384}?)<\/agent_connect_media>/g, (raw, json) => {
      try {
        const value = JSON.parse(json);
        if (
          !Array.isArray(value.names) ||
          value.names.length > 8 ||
          value.names.some((n: any) => typeof n !== 'string')
        )
          return raw;
        names.push(...value.names);
        if (typeof value.id === 'string' && /^[a-f0-9-]{36}$/i.test(value.id)) id = value.id;
        return '';
      } catch {
        return raw;
      }
    })
    .replace(/<attachment name=("(?:[^"\\]|\\.)*")>\n?([\s\S]*?)\n?<\/attachment>/g, (raw, name, data) => {
      try {
        files.push({ name: JSON.parse(name), text: data });
        return '';
      } catch {
        return raw;
      }
    });
  return { id, names: names.length ? names : files.map((f) => f.name), files, text: plain.trim() };
}

export async function stageCodexFiles(
  stream: AppStream,
  options: SendOptions | undefined,
  nonce: () => string,
) {
  const files = binaryFiles(options);
  if (!files.length) return [];
  const data = files.map(checkBinary);
  const suffix =
    'agent-connect-' +
    nonce()
      .replace(/[^a-z0-9-]/gi, '')
      .slice(0, 40);
  // fs/createUniqueDirectory follows the host umask (typically 0755).
  // mktemp creates a private directory before any user bytes are written.
  const result = await stream.rpc('command/exec', {
    command: ['/usr/bin/mktemp', '-d', '/tmp/' + suffix + '-XXXXXXXX'],
    timeoutMs: 10000,
    outputBytesCap: 512,
    sandboxPolicy: {
      type: 'workspaceWrite',
      writableRoots: [],
      networkAccess: false,
      excludeTmpdirEnvVar: true,
      excludeSlashTmp: false,
    },
  });
  const dir = result.stdout?.trim();
  if (
    result.exitCode !== 0 ||
    typeof dir !== 'string' ||
    !new RegExp('^/(private/)?tmp/' + suffix + '-[a-zA-Z0-9]{8}$').test(dir)
  )
    throw Error('远程主机没有创建可用的附件目录');
  const paths = [];
  try {
    for (const [i, file] of files.entries()) {
      const path = dir + '/' + (files.length > 1 ? i + 1 + '-' : '') + file.name;
      await stream.rpc('fs/writeFile', { path, dataBase64: data[i] });
      const meta = await stream.rpc('fs/getMetadata', { path });
      if (!meta.isFile || meta.isSymlink || meta.sizeBytes !== file.size) throw Error('远程附件写入不完整');
      paths.push(path);
    }
    return paths;
  } catch (error) {
    await stream.rpc('fs/remove', { path: dir, recursive: true }).catch(() => {});
    throw error;
  }
}

// Only inline data is portable. Never open a provider's localImage path or
// request an arbitrary URL while rendering history.
export function embeddedImages(item: any): { name: string; mime: string; data: string }[] {
  const images: { name: string; mime: string; data: string }[] = [];
  for (const p of [item.images, item.content, item.attachments].filter(Array.isArray).flat()) {
    if (images.length === 8) break;
    const v = p?.source || p;
    const url = typeof v === 'string' ? v : v?.url;
    const m = typeof url === 'string' && /^data:(image\/(?:png|jpeg|webp|gif));base64,/i.exec(url);
    const mime = m ? m[1].toLowerCase() : v?.media_type || v?.mime || v?.mediaType;
    const data = m ? url.slice(m[0].length) : v?.data;
    if (
      typeof data !== 'string' ||
      !/^image\/(png|jpeg|webp|gif)$/.test(mime) ||
      data.length > Math.ceil(maxFileSize / 3) * 4
    )
      continue;
    images.push({ name: p.name || 'image.' + mime.slice(6), mime, data });
  }
  return images;
}
