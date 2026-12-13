import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { access, constants, mkdtemp, readFile, readdir, rm } from 'node:fs/promises';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';
import semver from 'semver';

// Match the host's prerelease handling. Test the packed manifest as well as
// the source so a release cannot drop either supported DSH line by accident.
export function verifyDshRange(range) {
  for (const version of ['0.2.2-rc.5', '0.3.0-rc.1', '0.3.0']) {
    assert.ok(semver.satisfies(version, range, { includePrerelease: true }), 'Missing DSH ' + version);
  }
  for (const version of ['0.2.2-rc.4', '0.3.0-alpha.1', '0.4.0-rc.1']) {
    assert.ok(!semver.satisfies(version, range, { includePrerelease: true }), 'Untested DSH ' + version);
  }
}

// Check the packed archive, including its executable bit and sealed resources.
// Signing or compiling on the consumer's machine is never an installation step.
export async function verifyPlugin(archive) {
  const dir = await mkdtemp(join(tmpdir(), 'dsh-package-'));
  try {
    execFileSync('tar', ['-xzf', archive, '-C', dir]);
    const root = join(dir, 'package');
    const manifest = JSON.parse(await readFile(join(root, 'package.json'), 'utf8'));
    assert.equal(manifest.name, 'dsh-agent-connect');
    assert.match(manifest.version, /^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/);
    assert.equal(manifest.dsh.bundle.patch, './cordis.patch.yml');
    verifyDshRange(manifest.engines.dsh);
    assert.equal(manifest.exports['./locale/*.json'], './locale/*.json');
    assert.equal(manifest.icon, './icon.svg');
    assert.ok((await readFile(join(root, manifest.icon))).length <= 256 * 1024);
    for (const locale of ['en', 'zh']) {
      const { meta } = JSON.parse(await readFile(join(root, 'locale', locale + '.json'), 'utf8'));
      assert.ok(meta.title && meta.description);
    }
    for (const path of [manifest.main, ...Object.values(manifest.exports)]) {
      if (!path.includes('*')) await access(join(root, path));
    }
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
      const symbols = execFileSync('nm', ['-arch', arch, '-u', binary], { encoding: 'utf8' });
      assert.doesNotMatch(symbols, /_SecItem(?:Add|Update|Delete|CopyMatching)|_SecKeychain/, 'DSHWorker must not access Keychain');
      const entitlements = execFileSync('codesign', ['-d', '--arch', arch, '--entitlements', '-', app], {
        stdio: ['ignore', 'pipe', 'pipe'],
      });
      assert.equal(entitlements.length, 0, 'The DSH worker must have no restricted entitlements');
    }
    console.log(`Verified ${manifest.name} ${manifest.version} (${archs.join(', ')})`);
    return manifest;
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}
