const { spawn } = require('node:child_process');
const path = require('node:path');
const fs = require('node:fs');
function helperPath() {
  if (process.env.AGENT_CONNECT_KEY_HELPER) return process.env.AGENT_CONNECT_KEY_HELPER;
  const packaged = path.join(process.resourcesPath || '', 'AgentKeyService.app/Contents/MacOS/AgentKeyService');
  if (fs.existsSync(packaged)) return packaged;
  return path.resolve(__dirname, '../build/keyservice-derived/Build/Products/Release/AgentKeyService.app/Contents/MacOS/AgentKeyService');
}
function call(input) {
  return new Promise((resolve, reject) => {
    const child = spawn(helperPath(), [], { stdio: ['pipe', 'pipe', 'pipe'] });
    let stdout = '', stderr = '';
    const timer = setTimeout(() => { child.kill(); reject(new Error('Device key operation timed out')); }, 30000);
    child.on('error', () => { clearTimeout(timer); reject(new Error('Signed device-key helper is unavailable')); });
    child.stdout.on('data', data => { stdout += data; }); child.stderr.on('data', data => { stderr += data; });
    child.on('close', code => { clearTimeout(timer); if (code) { reject(new Error(stderr.slice(0, 1500) || 'Device key operation failed')); return; } try { resolve(JSON.parse(stdout)); } catch { reject(new Error('Invalid device-key response')); } });
    child.stdin.end(JSON.stringify(input));
  });
}
module.exports = {
  createDeviceKey: () => call({ operation: 'create' }),
  getDeviceKeyPublic: keyId => call({ operation: 'get', keyId }),
  signDeviceKey: (keyId, payload) => call({ operation: 'sign', keyId, payload: Buffer.from(payload).toString('base64') }),
  deleteDeviceKey: keyId => call({ operation: 'delete', keyId }),
};
