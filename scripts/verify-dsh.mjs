import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { access, constants, mkdtemp, readFile, readdir, rm } from 'node:fs/promises';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';

// Check the packed archive, including its executable bit and sealed resources.
// Signing or compiling on the consumer's machine is never an installation step.
export async function verifyPlugin(archive) {
  const dir = await mkdtemp(join(tmpdir(), 'dsh-package-'));
  try {
    execFileSync('tar', ['-xzf', archive, '-C', dir]);
    const root = join(dir, 'package');
    const manifest = JSON.parse(await readFile(join(root, 'package.json'), 'utf8'));
    assert.deepEqual(manifest.os, ['darwin']);
    assert.deepEqual(manifest.cpu.toSorted(), ['arm64', 'x64']);
    assert.equal(manifest.scripts, undefined);
    for (const filename of await readdir(root, { recursive: true })) {
      assert.doesNotMatch(filename, /\.(?:mobileprovision|provisionprofile|p12|pem|key|swift|rb)$/i);
    }
    const app = join(root, 'DSHWorker.app');
    const binary = join(app, 'Contents/MacOS/DSHWorker');
    await access(binary, constants.X_OK);
    assert.equal((await readFile(binary)).includes(homedir() + '/'), false, 'Remove local build paths');
    const archs = execFileSync('lipo', ['-archs', binary], { encoding: 'utf8' }).trim().split(/\s+/);
    assert.deepEqual(archs.sort(), ['arm64', 'x86_64']);
    execFileSync('codesign', ['--verify', '--strict', '--all-architectures', app]);
    for (const arch of archs) {
      const entitlements = execFileSync('codesign', ['-d', '--arch', arch, '--entitlements', '-', app], {
        stdio: ['ignore', 'pipe', 'pipe'],
      });
      assert.equal(entitlements.length, 0, 'The DSH worker must have no restricted entitlements');
    }
    console.log(`Verified ${manifest.name} ${manifest.version} (${archs.join(', ')})`);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}
