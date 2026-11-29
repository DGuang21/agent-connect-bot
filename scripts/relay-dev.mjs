import { randomBytes } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { execFileSync, spawn } from 'node:child_process';
import { networkInterfaces } from 'node:os';

await mkdir('build', { recursive: true });
const path = 'build/relay-dev.private.json';
let settings;
try { settings = JSON.parse(await readFile(path, 'utf8')); }
catch (error) { if (error.code !== 'ENOENT') throw error; settings = { registrationKey: randomBytes(32).toString('base64url') }; await writeFile(path, JSON.stringify(settings, null, 2), { mode: 0o600 }); }
console.log('本地中转服务：127.0.0.1:8787；手机请使用下列局域网地址。');
for (const interfaces of Object.values(networkInterfaces())) for (const address of interfaces || []) if (address.family === 'IPv4' && !address.internal) console.log(`  http://${address.address}:8787`);
console.log(`接入密钥保存在 ${path}（仅本机可读）。在 Mac 手机访问中填写，并勾选局域网 HTTP 联调。`);
execFileSync('go', ['build', '-o', '../build/agent-connect-relay', '.'], { cwd: 'relay', stdio: 'inherit' });
const child = spawn('../build/agent-connect-relay', [], { cwd: 'relay', stdio: 'inherit', env: { ...process.env, RELAY_LISTEN: process.env.RELAY_LISTEN || '0.0.0.0:8787', RELAY_REGISTRATION_KEY: settings.registrationKey } });
process.on('SIGINT', () => child.kill('SIGINT')); process.on('SIGTERM', () => child.kill('SIGTERM')); child.on('exit', code => { process.exitCode = code || 0; });
