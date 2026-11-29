// A client of an already running official DSH Web service. Never starts DSH.
import { createInterface } from 'node:readline';
import { randomUUID } from 'node:crypto';
import { WebSocket } from 'ws';
let connection, launchURL = '';
const sockets = new Map();
const allowed = new Set(['session/list', 'session/page', 'session/create', 'session/prompt', 'session/cancel', 'session/rename', 'session/fork', 'session/modelCatalog', 'session/selectModel']);
const output = value => process.stdout.write(JSON.stringify(value) + '\n');
function stop() { for (const socket of sockets.values()) socket.terminate(); process.exit(0); }
process.on('SIGTERM', stop); process.on('SIGINT', stop);
const input = createInterface({ input: process.stdin }); input.on('close', stop);
function validate(value) {
  const url = new URL(value);
  if (url.username || url.password || (url.protocol !== 'https:' && !(url.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)))) throw new Error('远程 DSH 请使用 HTTPS；本机可使用 localhost HTTP 地址');
  return url;
}
async function connect() {
  if (connection) return connection;
  if (!launchURL) throw new Error('请先配置已运行的 DSH 连接地址');
  connection = (async () => {
    const url = validate(launchURL);
    let response;
    try { response = await fetch(url, { redirect: 'manual', signal: AbortSignal.timeout(7000) }); }
    catch { throw new Error('DSH 未运行或暂时无法连接'); }
    const cookie = response.headers.getSetCookie().map(c => c.split(';')[0]).join('; ');
    if (![200, 303].includes(response.status) || response.status === 303 && !cookie) throw new Error('DSH 连接地址已失效，请重新粘贴官方登录链接');
    const base = new URL(url); base.search = ''; base.hash = ''; if (!base.pathname.endsWith('/')) base.pathname += '/';
    return { base: base.href, origin: url.origin, cookie };
  })().catch(e => { connection = undefined; throw e; });
  return connection;
}
async function dispatch(method, p) {
  if (method === 'configure') {
    validate(p.url); launchURL = p.url; connection = undefined;
    for (const socket of sockets.values()) socket.close(); sockets.clear(); return {};
  }
  if (method === 'unwatch') { const socket = sockets.get(p.id); sockets.delete(p.id); socket?.close(); return {}; }
  const { base, origin, cookie } = await connect();
  if (method === 'call') {
    if (!allowed.has(p.endpoint)) throw new Error('不支持的 DSH 操作');
    const rpcId = randomUUID();
    let response;
    try { response = await fetch(new URL('api/' + p.endpoint, base), { method: 'POST', redirect: 'error', headers: { Cookie: cookie, Origin: origin, 'Content-Type': 'application/json' }, body: JSON.stringify({ type: 'client-request', rpcId, method: p.endpoint, payload: { args: p.args || {} } }), signal: AbortSignal.timeout(25000) }); }
    catch { connection = undefined; throw new Error('DSH 连接中断，请确认原客户端已打开'); }
    if (!response.ok) { if (response.status === 401) connection = undefined; throw new Error('DSH 请求失败：' + response.status); }
    const full = await response.json();
    if (full.rpcId !== rpcId || !full.result?.ok) throw new Error(full.result?.error?.message || 'DSH 响应无效');
    return full.result.value;
  }
  if (method === 'watch') {
    if (p.endpoint !== 'session/follow') throw new Error('不支持的 DSH 订阅');
    sockets.get(p.id)?.close();
    const url = new URL('api/remote.mux', base); url.protocol = url.protocol === 'https:' ? 'wss:' : 'ws:';
    const socket = new WebSocket(url, { headers: { Cookie: cookie, Origin: origin }, handshakeTimeout: 7000, maxPayload: 24 * 1024 * 1024 }); sockets.set(p.id, socket);
    socket.on('open', () => socket.send(JSON.stringify({ type: 'open', streamId: p.id, endpoint: p.endpoint, payload: { args: p.args || {} } })));
    socket.on('message', raw => { try { const frame = JSON.parse(String(raw)); if (sockets.get(p.id) === socket) output({ method: 'stream', params: { id: p.id, frame } }); } catch {} });
    socket.on('error', () => {});
    socket.on('close', () => { if (sockets.get(p.id) === socket) { sockets.delete(p.id); connection = undefined; output({ method: 'stream', params: { id: p.id, frame: { type: 'error', error: { message: 'DSH 已关闭或连接中断' } } } }); } });
    return {};
  }
  throw new Error('不支持的远程客户端操作');
}
input.on('line', async line => {
  let message;
  try { message = JSON.parse(line); const result = await dispatch(message.method, message.params || {}); output({ jsonrpc: '2.0', id: message.id, result }); }
  catch (error) { output({ jsonrpc: '2.0', id: message?.id, error: { message: error.message } }); }
});
