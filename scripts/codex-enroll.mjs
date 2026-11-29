// Experimental macOS protocol probe, separate from the shipping Kimi client.
// Uses a NEW device key from Agent Connect's independently signed native helper.
// Does not extract, copy, or reuse an existing device's private key.
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import crypto from 'node:crypto';
import { createRequire } from 'node:module';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
const run = promisify(execFile), require = createRequire(import.meta.url);
const signer = require('../desktop/device-key.cjs');
const base = 'https://chatgpt.com/backend-api/wham/remote/control';
const privatePath = process.env.CODEX_ENROLLMENT_FILE;
if (!privatePath) throw new Error('Set CODEX_ENROLLMENT_FILE to a private path outside the repository');
const decode = token => JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString());
const auth = JSON.parse(await fs.readFile(path.join(os.homedir(), '.codex/auth.json'), 'utf8')).tokens;
if (!auth?.access_token) throw new Error('ChatGPT sign-in is required');
const identity = decode(auth.access_token)['https://api.openai.com/auth'];
const headers = { Authorization: `Bearer ${auth.access_token}`, 'ChatGPT-Account-Id': identity.chatgpt_account_id, 'Content-Type': 'application/json', originator: 'agent_connect' };
async function request(tail, body) {
  const response = await fetch(base + tail, { method: body ? 'POST' : 'GET', headers, body: body ? JSON.stringify(body) : undefined, signal: AbortSignal.timeout(30000) });
  const data = await response.json();
  if (!response.ok) throw new Error(`Codex remote HTTP ${response.status}: ${data.detail || data.error?.message || 'request rejected'}`);
  return data;
}
const start = await request('/client/enroll/start', {});
if (![identity.chatgpt_account_user_id, identity.account_user_id, identity.user_id].filter(Boolean).includes(start.account_user_id)) throw new Error('Enrollment account mismatch');
console.log('Enrollment challenge target:', start.device_key_challenge.target_origin, start.device_key_challenge.target_path);
const key = await signer.createDeviceKey('allow_os_protected_nonextractable');
let finished = false, server;
process.once('SIGINT', async () => { server?.close(); if (!finished) await signer.deleteDeviceKey(key.keyId); process.exit(130); });
try {
  const verifier = crypto.randomBytes(32).toString('base64url'), state = crypto.randomBytes(32).toString('base64url');
  const port = 1457, redirect = `http://localhost:${port}/auth/callback`;
  let resolveCode, rejectCode;
  const codePromise = new Promise((resolve, reject) => { resolveCode = resolve; rejectCode = reject; });
  server = http.createServer((req, res) => {
    const url = new URL(req.url, redirect);
    if (url.pathname !== '/auth/callback' || url.searchParams.get('state') !== state) { res.writeHead(400).end('Invalid authorization callback'); return; }
    if (!url.searchParams.get('code')) { res.writeHead(400).end('Authorization declined'); rejectCode(new Error('Authorization declined')); return; }
    res.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8' }).end('Agent Connect 已收到授权，可以关闭此窗口。');
    resolveCode(url.searchParams.get('code'));
  });
  await new Promise((resolve, reject) => { server.once('error', reject); server.listen(port, '127.0.0.1', resolve); });
  const url = new URL('https://auth.openai.com/oauth/authorize');
  url.search = new URLSearchParams({ response_type: 'code', client_id: 'app_EMoamEEZ73f0CkXaXp7hrann', redirect_uri: redirect, scope: 'codex.remote_control.enroll', code_challenge: crypto.createHash('sha256').update(verifier).digest('base64url'), code_challenge_method: 'S256', state, originator: 'agent_connect', reauth: 'remote_control', max_age: '0', codex_cli_simplified_flow: 'true', allowed_workspace_id: identity.chatgpt_account_id, current_workspace_id: identity.chatgpt_account_id }).toString();
  await run('open', [url.href]);
  console.log('Opened official OpenAI device enrollment authorization; waiting for user sign-in.');
  const timer = setTimeout(() => rejectCode(new Error('Authorization timed out')), 10 * 60 * 1000);
  let code; try { code = await codePromise; } finally { clearTimeout(timer); server.close(); }
  const response = await fetch('https://auth.openai.com/oauth/token', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ grant_type: 'authorization_code', code, code_verifier: verifier, client_id: 'app_EMoamEEZ73f0CkXaXp7hrann', redirect_uri: redirect }), signal: AbortSignal.timeout(30000) });
  const token = await response.json();
  if (!response.ok || !token.access_token) throw new Error(`Authorization token exchange HTTP ${response.status}`);
  const claims = decode(token.access_token), user = claims['https://api.openai.com/auth'];
  const scopes = [...new Set([...(claims.scope || '').split(/\s+/), ...(claims.scp || [])].filter(Boolean))];
  if ((user.chatgpt_account_user_id || user.account_user_id) !== start.account_user_id || scopes.length !== 1 || scopes[0] !== 'codex.remote_control.enroll' || Date.now() / 1000 - claims.iat > 300 || Date.now() - claims.pwd_auth_time > 300000) throw new Error('Enrollment authorization identity, scope, or freshness mismatch');
  const challenge = start.device_key_challenge;
  if (challenge.target_origin !== 'https://chatgpt.com' || challenge.target_path !== '/backend-api/codex/remote/control/client/enroll/finish' || challenge.account_user_id !== start.account_user_id || challenge.client_id !== start.client_id || challenge.purpose !== 'remote_control_client_enrollment' || challenge.audience !== 'remote_control_client_enrollment' || Buffer.from(challenge.nonce, 'base64url').length < 32) throw new Error('Enrollment device challenge mismatch');
  const identityHash = crypto.createHash('sha256').update(JSON.stringify({ algorithm: key.algorithm, keyId: key.keyId, protectionClass: key.protectionClass, publicKeySpkiDerBase64: key.publicKeySpkiDerBase64 })).digest('base64url');
  const payload = { accountUserId: start.account_user_id, audience: challenge.audience, challengeExpiresAt: challenge.challenge_expires_at, challengeId: challenge.challenge_id, clientId: start.client_id, deviceIdentitySha256Base64url: identityHash, nonce: challenge.nonce, targetOrigin: challenge.target_origin, targetPath: challenge.target_path, type: 'remoteControlClientEnrollment' };
  const bytes = Buffer.from(JSON.stringify({ domain: 'codex-device-key-sign-payload/v1', payload }));
  const signature = await signer.signDeviceKey(key.keyId, bytes);
  const result = await request('/client/enroll/finish', { client_id: start.client_id, step_up_token: token.access_token, device_identity: { key_id: key.keyId, public_key_spki_der_base64: key.publicKeySpkiDerBase64, algorithm: key.algorithm, protection_class: key.protectionClass }, device_key_proof: { challenge_token: challenge.challenge_token, key_id: key.keyId, signature_der_base64: signature.signatureDerBase64, signed_payload_base64: bytes.toString('base64'), algorithm: signature.algorithm } });
  if (result.client_id !== start.client_id || result.account_user_id !== start.account_user_id) throw new Error('Enrollment response identity mismatch');
  await fs.writeFile(privatePath, JSON.stringify({ key, enrollment: result }), { mode: 0o600, flag: 'wx' });
  finished = true;
  console.log(JSON.stringify({ enrolled: true, protectionClass: key.protectionClass, scopes: result.scopes }));
} finally { server?.close(); if (!finished) await signer.deleteDeviceKey(key.keyId); }
