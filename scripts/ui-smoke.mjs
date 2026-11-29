import { _electron as electron } from 'playwright';
import fs from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
const app = await electron.launch({ executablePath: fileURLToPath(new URL('../release/Agent Connect-darwin-arm64/Agent Connect.app/Contents/MacOS/Agent Connect', import.meta.url)), args: [] });
const page = await app.firstWindow(); const errors = []; page.on('pageerror', e => errors.push(e.message));
try {
  await page.getByText('我的会话', { exact: true }).waitFor({ timeout: 45000 });
  await page.locator('[data-testid="session-row"]').first().waitFor({ timeout: 45000 });
  const kimiRows = await page.locator('[data-testid="session-row"]').count();
  await page.getByRole('button', { name: 'Codex', exact: true }).click();
  if (await page.getByRole('button', { name: '使用本机 Codex 账号' }).isVisible()) await page.getByRole('button', { name: '使用本机 Codex 账号' }).click();
  await page.getByText('我的会话', { exact: true }).waitFor({ timeout: 15000 });
  await page.getByRole('button', { name: '连接', exact: true }).click();
  await page.getByRole('button', { name: '验证这台设备', exact: true }).waitFor({ timeout: 15000 });
  await page.getByText('5 台设备 · 官方远程服务直连', { exact: true }).waitFor({ timeout: 45000 });
  await fs.mkdir('artifacts', { recursive: true }); await page.screenshot({ path: 'artifacts/codex-settings-mac.png' });
  await page.getByRole('button', { name: '关闭', exact: true }).click();
  await page.getByRole('dialog').waitFor({ state: 'hidden' });
  await page.getByRole('button', { name: 'Kimi', exact: true }).first().click();
  await page.locator('[data-testid="session-row"]').first().waitFor({ timeout: 45000 });
  await page.setViewportSize({ width: 390, height: 844 });
  await page.locator('[data-testid="session-row"]').first().click();
  await page.getByRole('button', { name: '‹ 返回', exact: true }).waitFor();
  await page.screenshot({ path: 'artifacts/chat-narrow.png' });
  await page.getByRole('button', { name: '‹ 返回', exact: true }).click();
  await page.getByText('我的会话', { exact: true }).waitFor();
  console.log(JSON.stringify({ kimiRows, codexLocalLogin: true, codexEnrollmentUI: true, narrowNavigation: true, rendererErrors: errors }));
  if (errors.length) process.exitCode = 1;
} finally { await app.close(); }
