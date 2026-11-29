// One-time own-app credential migration. The plaintext exists only in the pipe
// between Electron safeStorage and the signed native app's Keychain importer.
const { app, safeStorage } = require('electron');
const fs = require('node:fs/promises');
const path = require('node:path');
const { spawn } = require('node:child_process');
app.setName('Agent Connect');
app.setPath('userData', path.join(app.getPath('appData'), 'Agent Connect'));
app.whenReady().then(async () => {
  const credentials = {};
  for (const provider of ['kimi', 'codex']) {
    try { credentials[provider] = JSON.parse(safeStorage.decryptString(await fs.readFile(path.join(app.getPath('userData'), provider + '-session.bin')))); }
    catch (error) { if (error.code !== 'ENOENT') throw new Error(`Cannot read ${provider} credentials`); }
  }
  const binary = path.resolve('release/native/Agent Connect.app/Contents/MacOS/Agent Connect');
  const child = spawn(binary, ['--import-credentials-stdin'], { stdio: ['pipe', 'inherit', 'inherit'] });
  child.stdin.end(JSON.stringify(credentials));
  child.on('error', () => app.exit(1)); child.on('close', code => app.exit(code || 0));
}).catch(error => { console.error(error.message); app.exit(1); });
