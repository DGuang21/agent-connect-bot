// Local end-to-end enrollment verification. Keeps the installed app open afterwards.
import { _electron as electron } from 'playwright';
import os from 'node:os';
import path from 'node:path';
const app = await electron.launch({ executablePath: path.join(os.homedir(), 'Applications/Agent Connect.app/Contents/MacOS/Agent Connect'), args: [] });
const page = await app.firstWindow();
await page.getByRole('button', { name: 'Codex', exact: true }).first().click();
await page.getByText('我的会话', { exact: true }).waitFor({ timeout: 30000 });
await page.getByRole('button', { name: '连接', exact: true }).click();
await page.getByRole('button', { name: '验证这台设备', exact: true }).click();
console.log('Opened official enrollment from the installed Agent Connect app.');
try {
  await page.getByRole('button', { name: '配对 Codex 桌面 App', exact: true }).waitFor({ timeout: 610000 });
  console.log('Codex enrollment completed; independent key stored and pairing input available.');
} catch {
  const text = await page.getByRole('dialog').innerText();
  const known = text.split('\n').filter(line => /失败|超时|不匹配|不可用|取消|过期/.test(line));
  console.log(JSON.stringify({ enrolled: false, errors: known }));
}
// Exiting the driver disconnects automation. The user's installed app remains open.
process.exit(0);
