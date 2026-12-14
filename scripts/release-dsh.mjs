import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { verifyPlugin } from './verify-dsh.mjs';

const repo = 'DGuang21/agent-connect-bot';
const registry = 'https://registry.npmjs.org/';
const run = (cmd, ...args) => execFileSync(cmd, args, { stdio: 'inherit' });
const read = (cmd, ...args) => execFileSync(cmd, args, { encoding: 'utf8' }).trim();
const hash = (bytes, algorithm, encoding) => createHash(algorithm).update(bytes).digest(encoding);

export function releaseTarget(manifest) {
  const { name, version } = manifest;
  assert.equal(name, 'dsh-agent-connect');
  assert.match(version, /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/);
  assert.equal(manifest.private, undefined);
  assert.equal(manifest.scripts, undefined);
  assert.deepEqual(manifest.publishConfig, { access: 'public', registry });
  assert.equal(manifest.repository.url, 'git+https://github.com/' + repo + '.git');
  return { name, version, tag: 'v' + version, file: name + '-' + version + '.tgz' };
}

// A retry can finish the other channel, but cannot replace an npm version
// or move "latest" backwards when an older release is retried.
export function needsPublish(packument, target, integrity) {
  if (!packument) return true;
  assert.equal(packument.name, target.name);
  const published = packument.versions[target.version];
  if (published) {
    assert.equal(published.dist.integrity, integrity, 'npm and GitHub tarballs differ');
    return false;
  }
  const latest = packument['dist-tags'].latest;
  if (latest) {
    const previous = latest.split('.').map(Number);
    const diff = target.version.split('.').map((v, i) => Number(v) - previous[i]).find(v => v !== 0);
    assert.ok(diff > 0, 'Refusing to move latest backwards');
  }
  return true;
}

async function npmPackage(name) {
  const result = await fetch(registry + name, { signal: AbortSignal.timeout(15000), cache: 'no-store' });
  if (result.status === 404) return null;
  assert.ok(result.ok, 'npm lookup failed: ' + result.status);
  return result.json();
}

function checkTag(tag) {
  assert.equal(read('git', 'status', '--porcelain'), '', 'Commit changes before publishing');
  const head = read('git', 'rev-parse', 'HEAD');
  const ref = 'refs/tags/' + tag;
  const remote = read('git', 'ls-remote', '--exit-code', 'https://github.com/' + repo + '.git', ref, ref + '^{}');
  assert.ok(remote.split('\n').includes(head + '\t' + ref + '^{}') || remote === head + '\t' + ref,
    'The pushed tag must point at this commit');
}

async function release(mode) {
  assert.ok(['--dry-run', '--github-only', '--publish'].includes(mode), 'Unknown release option');
  process.chdir(fileURLToPath(new URL('..', import.meta.url)));
  const manifest = JSON.parse(await readFile('dsh-plugin/package.json', 'utf8'));
  const target = releaseTarget(manifest);
  const { name, version, tag, file } = target;
  const dry = mode === '--dry-run';
  const notes = resolve('docs/releases', version + '.md');
  await readFile(notes);
  let existing = false;
  if (!dry) {
    checkTag(tag);
    const tags = read('gh', 'api', '--paginate', 'repos/' + repo + '/releases?per_page=100', '--jq', '.[].tag_name');
    existing = tags.split('\n').includes(tag);
    if (mode === '--publish') run('npm', 'whoami', '--registry=' + registry);
  }

  const dir = await mkdtemp(join(tmpdir(), 'agent-connect-release-'));
  try {
    const sums = join(dir, 'SHA256SUMS');
    // After an interrupted release, use the exact bytes previously uploaded.
    // Rebuilding the system library can change the archive's checksum.
    if (existing) {
      run('gh', 'release', 'download', tag, '-R', repo, '-D', dir, '-p', file, '-p', 'SHA256SUMS');
    } else {
      run(process.execPath, 'scripts/package-dsh.mjs');
    }
    const archive = resolve(existing ? dir : 'release', file);
    assert.deepEqual(await verifyPlugin(archive), manifest, 'Packed manifest differs from source');
    const bytes = await readFile(archive);
    const digest = hash(bytes, 'sha256', 'hex');
    const line = digest + '  ' + file + '\n';
    const integrity = 'sha512-' + hash(bytes, 'sha512', 'base64');
    if (existing) assert.equal(await readFile(sums, 'utf8'), line, 'Invalid GitHub checksum');
    else await writeFile(sums, line);
    const args = ['publish', archive, '--access=public', '--tag=latest', '--ignore-scripts', '--registry=' + registry];
    run('npm', ...args, '--dry-run');
    console.log(line.trim());
    if (dry) return;

    const publish = mode === '--publish' && needsPublish(await npmPackage(name), target, integrity);
    if (!existing) {
      run('gh', 'release', 'create', tag, '-R', repo, '--verify-tag', '--title', 'Agent Connect for DSH ' + version,
        '--notes-file', notes, archive, sums);
    }
    const assets = JSON.parse(read('gh', 'release', 'view', tag, '-R', repo, '--json', 'assets')).assets;
    assert.equal(assets.find(asset => asset.name === file)?.digest, 'sha256:' + digest);
    if (mode === '--github-only') return;
    if (publish) {
      run('npm', ...args);
      for (let retry = 0; retry < 6; retry++) {
        await delay(2500);
        if (!needsPublish(await npmPackage(name), target, integrity)) break;
        assert.ok(retry < 5, 'npm version not visible yet. Retry --publish to verify.');
      }
    }
    console.log('Verified identical npm and GitHub packages for ' + name + '@' + version);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  assert.ok(process.argv.length <= 3, 'Expected at most one release option');
  await release(process.argv[2] ?? '--dry-run');
}
