// Defaults to account device discovery only; --connect requires an independent enrollment.
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { createRequire } from 'node:module';
import WebSocket from 'ws';
import { CodexClient, type CodexCredentials, type CodexIO } from '../src/core/codex';
import type { Socket } from '../src/core/kimi';
const require = createRequire(import.meta.url), signer = require('../desktop/device-key.cjs');
const raw = JSON.parse(await fs.readFile(path.join(os.homedir(), '.codex/auth.json'), 'utf8')).tokens;
const decoded = JSON.parse(Buffer.from(raw.access_token.split('.')[1], 'base64url').toString());
const enrolled = process.env.CODEX_ENROLLMENT_FILE ? JSON.parse(await fs.readFile(process.env.CODEX_ENROLLMENT_FILE, 'utf8')) : null;
let credentials: CodexCredentials | null = { source: 'desktop', accessToken: raw.access_token, refreshToken: '', expiresAt: decoded.exp * 1000, ...(enrolled ? { key: enrolled.key, enrollment: enrolled.enrollment, clientId: enrolled.enrollment.client_id, accountUserId: enrolled.enrollment.account_user_id } : {}) };
const io: CodexIO = {
  load: async () => credentials, save: async value => { credentials = value; },
  request: async (url, options) => { const res = await fetch(url, { ...options, signal: AbortSignal.timeout(30000) }); return { status: res.status, text: await res.text() }; },
  socket: (url, headers) => new WebSocket(url, { headers, handshakeTimeout: 20000 }) as unknown as Socket,
  uuid: () => crypto.randomUUID(), sha256: async text => crypto.createHash('sha256').update(text).digest('base64url'), randomSecret: () => crypto.randomBytes(32).toString('base64url'),
  createKey: () => signer.createDeviceKey(), getKey: id => signer.getDeviceKeyPublic(id), deleteKey: id => signer.deleteDeviceKey(id), sign: (id, payload) => signer.signDeviceKey(id, Buffer.from(payload, 'base64')),
  authorize: async () => { throw new Error('Use the app to authorize this device'); },
};
const client = new CodexClient(io); await client.restore();
try {
  const { devices } = await client.devices(); console.log(JSON.stringify({ devices: devices.length, online: devices.filter(d => d.status === 'online').length }));
  if (process.argv.includes('--connect')) {
    const online = devices.find(d => d.status === 'online'); if (!online) throw new Error('No online desktop');
    const sessions = await client.sessions(online.device_id); console.log(JSON.stringify({ remoteInitialized: true, firstPageSessions: sessions.items.length, hasMore: sessions.has_more }));
  }
} finally { client.suspend(); }
