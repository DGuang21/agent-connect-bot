import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { promisify } from 'node:util';

const run = promisify(execFile);

test('macOS launches local Agents with protocol flags, full access, user arguments and environment', { skip: process.platform !== 'darwin' }, async t => {
  const dir = await mkdtemp(join(tmpdir(), 'local-launch-test-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const binary = join(dir, 'local-launch'), stub = join(dir, 'stub.swift');
  await writeFile(stub, 'import Foundation\nfunc appError(_ message: String) -> NSError { NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }\n');
  await run('swiftc', ['-parse-as-library', 'native/macos/LocalRuntime.swift', stub, 'tests/local-launch.swift', '-o', binary]);
  const { stdout } = await run(binary);
  assert.match(stdout, /local-launch ok/);
});
