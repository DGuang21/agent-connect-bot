import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { needsPublish, releaseTarget } from '../scripts/release-dsh.mjs';
import { verifyDshRange } from '../scripts/verify-dsh.mjs';

const plugin = JSON.parse(readFileSync('dsh-plugin/package.json', 'utf8'));
const target = releaseTarget({ ...plugin, version: '0.4.10' });

test('DSH accepts supported release candidates without disabling compatibility checks', () => {
  verifyDshRange(plugin.engines.dsh);
  assert.throws(() => verifyDshRange('^0.2.2-rc.5'), /Missing DSH 0.3.0-rc.1/);
  assert.throws(() => verifyDshRange('*'), /Untested DSH/);
});

test('DSH stable release only accepts the public plugin package', () => {
  assert.equal(target.file, 'dsh-agent-connect-0.4.10.tgz');
  assert.equal(target.tag, 'v0.4.10');
  for (const patch of [
    { name: 'agent-connect-client' }, { private: true }, { version: '0.4.10-beta.1' },
    { version: '01.0.0' }, { scripts: { preinstall: 'make' } }, { publishConfig: { access: 'restricted' } },
  ]) assert.throws(() => releaseTarget({ ...plugin, ...patch }));
});

test('DSH publish retries require identical bytes and never downgrade latest', () => {
  const registry = {
    name: target.name, versions: {}, 'dist-tags': { latest: '0.4.9' },
  };
  const digest = 'sha512-archive';
  assert.equal(needsPublish(null, target, digest), true);
  assert.equal(needsPublish(registry, target, digest), true);
  registry['dist-tags'].latest = '0.5.0';
  assert.throws(() => needsPublish(registry, target, digest), /backwards/);
  const published = { ...registry, versions: { [target.version]: { dist: { integrity: digest } } } };
  assert.equal(needsPublish(published, target, digest), false);
  assert.throws(() => needsPublish(published, target, 'sha512-other'), /differ/);
});
