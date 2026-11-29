// Headless protocol diagnostic using this app's encrypted enrollment and key.
// Run with: node_modules/.bin/electron scripts/codex-mac-smoke.cjs
require('tsx/cjs');
const { app, safeStorage, net } = require('electron');
const fs = require('node:fs/promises');
const path = require('node:path');
const crypto = require('node:crypto');
const WebSocket = require('ws');
const signer = require('../desktop/device-key.cjs');
const { CodexClient } = require('../src/core/codex.ts');
const { emptyConversation, reduceFrame } = require('../src/core/kimi.ts');
app.setName('Agent Connect');
app.setPath('userData', path.join(app.getPath('appData'), 'Agent Connect'));
const report = value => console.log(JSON.stringify(value));
app.whenReady().then(async () => {
  const file = path.join(app.getPath('userData'), 'codex-session.bin');
  const io = {
    load: async () => JSON.parse(safeStorage.decryptString(await fs.readFile(file))),
    save: async value => { const tmp = file + '.smoke.tmp'; await fs.writeFile(tmp, safeStorage.encryptString(JSON.stringify(value)), { mode: 0o600 }); await fs.rename(tmp, file); },
    readDesktopLogin: async () => { const auth = JSON.parse(await fs.readFile(path.join(app.getPath('home'), '.codex/auth.json'), 'utf8')).tokens; return { source: 'desktop', accessToken: auth.access_token, refreshToken: '', expiresAt: JSON.parse(Buffer.from(auth.access_token.split('.')[1], 'base64url').toString()).exp * 1000 }; },
    request: async (url, options) => { const res = await net.fetch(url, { ...options, signal: AbortSignal.timeout(30000), redirect: 'error', credentials: 'omit' }); return { status: res.status, text: await res.text() }; },
    socket: (url, headers) => {
      const ws = new WebSocket(url, { headers, handshakeTimeout: 20000 });
      let streamId, envId;
      const send = ws.send.bind(ws);
      ws.send = data => { const e = JSON.parse(data); streamId ||= e.stream_id; envId ||= e.env_id; if (process.env.CODEX_WIRE_TRACE) report({ direction: 'out', type: e.type, seq: e.seq_id, method: e.message?.method }); return send(data); };
      ws.on('message', data => { if (!process.env.CODEX_WIRE_TRACE) return; const e = JSON.parse(data.toString()); report({ direction: 'in', type: e.type, keys: Object.keys(e), seq: e.seq_id, streamMatches: e.stream_id === streamId, envMatches: e.env_id === envId, envPresent: !!e.env_id, rpcId: e.message?.id, method: e.message?.method, resultKeys: e.message?.result && Object.keys(e.message.result), itemType: e.message?.params?.item?.type, turnItems: e.message?.params?.turn?.items?.map(i => i.type), error: e.message?.error?.message }); });
      ws.on('close', code => report({ socketClosed: code }));
      return ws;
    },
    uuid: () => crypto.randomUUID(), sha256: async text => crypto.createHash('sha256').update(text).digest('base64url'), randomSecret: () => crypto.randomBytes(32).toString('base64url'),
    createKey: () => signer.createDeviceKey(), getKey: id => signer.getDeviceKeyPublic(id), deleteKey: id => signer.deleteDeviceKey(id), sign: (id, payload) => signer.signDeviceKey(id, Buffer.from(payload, 'base64')),
    authorize: async () => { throw new Error('Authorize in Agent Connect first'); }, trace: (event, data) => report({ event, ...data }),
  };
  const client = new CodexClient(io);
  const observe = async (device, thread, sendText) => {
    let state = emptyConversation(), stop = () => {}, sent = false, deltas = 0;
    try {
      await new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error('Conversation verification timed out')), 90000);
        const finish = error => { clearTimeout(timer); error ? reject(error) : resolve(); };
        stop = client.watch(device, thread, frame => {
          state = reduceFrame(state, frame); if (frame.type === 'item.delta') deltas++;
          if (sendText && frame.type === 'turn.ended') finish(frame.turn.error ? new Error(frame.turn.error.message) : undefined);
        }, status => {
          if (status === '已连接' && !sent) { sent = true; if (sendText) void client.send(device, thread, sendText, crypto.randomUUID()).catch(finish); else finish(); }
          else if (!['已连接', '正在连接', '正在重连'].includes(status)) finish(new Error(status));
        });
      });
      return { state, deltas };
    } finally { stop(); }
  };
  try {
    await client.restore();
    if (process.argv.includes('--refresh')) { await client.authorizeDevice(); report({ deviceTokenRefreshed: true }); }
    const { devices } = await client.devices(); report({ devices: devices.map(d => ({ alias: d.alias, status: d.status })) });
    const target = devices.find(d => d.alias === (process.env.CODEX_TARGET || 'm1'));
    if (!target || target.status !== 'online') throw new Error('Target desktop is offline');
    const sessions = await client.sessions(target.device_id);
    report({ remoteInitialized: true, firstPageSessions: sessions.items.length, hasMore: sessions.has_more });
    const existing = sessions.items.find(s => s.title.includes('冰箱')) || sessions.items.find(s => s.activity === 'idle');
    if (!existing) throw new Error('No existing conversation to verify');
    const history = await observe(target.device_id, existing.id);
    const evidence = { at: new Date().toISOString(), target: target.alias, firstPageSessions: sessions.items.length, existingTurns: history.state.turns.length, existingItems: history.state.turns.flatMap(t => t.items).length };
    report(evidence);
    if (process.argv.includes('--send-test')) {
      const thread = process.env.CODEX_TEST_THREAD ? { id: process.env.CODEX_TEST_THREAD } : await client.createSession(target.device_id, path.resolve(__dirname, '..'));
      const marker = 'AGENT_CONNECT_CODEX_OK_' + Date.now();
      const response = await observe(target.device_id, thread.id, `这是 Agent Connect 的远程协议连通测试。不要使用工具、不要读写文件，只回复这一行：${marker}`);
      const count = state => state.turns.flatMap(t => t.items).filter(i => i.type === 'assistant_message' && i.text?.trim() === marker).length;
      if (count(response.state) !== 1) throw new Error('Expected exactly one matching assistant response');
      if (!response.state.turns.at(-1)?.items.some(i => i.type === 'user_message')) throw new Error('Live completion lost the sent user message');
      report({ sendReceive: true, streamedDeltas: response.deltas, turns: response.state.turns.length, lastTurnItemTypes: response.state.turns.at(-1)?.items.map(i => i.type) });
      client.suspend();
      const restored = await observe(target.device_id, thread.id);
      if (count(restored.state) !== 1) throw new Error('Reconnect did not restore the unique response');
      Object.assign(evidence, { sendReceive: true, streamedDeltas: response.deltas, restoredAfterNewSocket: true, testThreadId: thread.id, marker });
      report({ restoredAfterNewSocket: true, testThreadId: thread.id });
    }
    await fs.mkdir(path.resolve(__dirname, '../artifacts'), { recursive: true });
    await fs.writeFile(path.resolve(__dirname, process.argv.includes('--refresh') ? '../artifacts/codex-mac-refresh.json' : '../artifacts/codex-mac-smoke.json'), JSON.stringify(evidence, null, 2));
  } finally { client.suspend(); }
}).then(() => app.exit(0), error => { report({ failure: error.message }); app.exit(1); });
