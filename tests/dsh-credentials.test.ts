import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { copyFile, mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { promisify } from 'node:util';

const run = promisify(execFile);

test('DSH retains encrypted credentials and hardware identity across differently signed builds without Keychain', {
  skip: process.platform !== 'darwin', timeout: 60000,
}, async t => {
  const dir = await mkdtemp(join(tmpdir(), 'dsh-keys-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const binary = join(dir, 'dsh-keys');
  await run('swiftc', ['-parse-as-library', '-D', 'DSH_PLUGIN', 'native/macos/AccountStore.swift', 'native/macos/QoderCookies.swift',
    'dsh-plugin/native/DeviceKeys.swift', 'dsh-plugin/native/PluginCredential.swift', 'tests/dsh-credentials.swift', '-o', binary]);
  await run('codesign', ['--force', '--sign', '-', '--options', 'runtime', binary]);
  const upgraded = join(dir, 'upgraded');
  await copyFile(binary, upgraded);
  await run('codesign', ['--force', '--sign', '-', '--identifier', 'com.agentconnect.test-upgrade', '--options', 'runtime', upgraded]);
  const imports = await run('nm', ['-u', upgraded]);
  assert.doesNotMatch(imports.stdout, /_SecItem(?:Add|Update|Delete|CopyMatching)|_SecKeychain/);
  const { stdout } = await run(binary, [upgraded], { timeout: 30000, env: { ...process.env, STORE_TEST_ROOT: dir } });
  assert.match(stdout, /Credentials verified/);
});
