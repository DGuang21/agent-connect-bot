import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { promisify } from 'node:util';

const run = promisify(execFile);

test('DSH restores its own login keychain items and hardware identity in a second process', {
  skip: process.platform !== 'darwin', timeout: 60000,
}, async t => {
  const dir = await mkdtemp(join(tmpdir(), 'dsh-keys-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const binary = join(dir, 'dsh-keys');
  await run('swiftc', ['-parse-as-library', '-D', 'DSH_PLUGIN', 'native/macos/AccountStore.swift',
    'dsh-plugin/native/DeviceKeys.swift', 'tests/dsh-keychain.swift', '-o', binary]);
  await run('codesign', ['--force', '--sign', '-', '--options', 'runtime', binary]);
  const { stdout } = await run(binary, [], { timeout: 30000 });
  assert.match(stdout, /Keychain verified/);
});
