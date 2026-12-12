import { build } from 'esbuild';
import { execFileSync } from 'node:child_process';
import { cp, mkdir, rm, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { verifyPlugin } from './verify-dsh.mjs';

process.chdir(fileURLToPath(new URL('..', import.meta.url)));
const native = 'build/dsh-native',
  stage = 'build/dsh-package';
await rm(stage, { recursive: true, force: true });
await mkdir(stage, { recursive: true });
await build({
  entryPoints: ['dsh-plugin/engine.ts'],
  bundle: true,
  outfile: native + '/agent-protocol.js',
  platform: 'browser',
  format: 'iife',
  target: 'es2020',
});
await build({
  entryPoints: ['src/native/dsh-remote-client.mjs'],
  bundle: true,
  outfile: native + '/dsh-remote-client.cjs',
  platform: 'node',
  format: 'cjs',
  target: 'node22',
  external: ['bufferutil', 'utf-8-validate'],
});
execFileSync('ruby', ['dsh-plugin/native/project.rb'], { stdio: 'inherit' });
execFileSync(
  'xcodebuild',
  [
    '-quiet',
    '-project',
    native + '/DSHWorker.xcodeproj',
    '-scheme',
    'DSHWorker',
    '-configuration',
    'Release',
    '-destination',
    'generic/platform=macOS',
    '-derivedDataPath',
    'build/dsh-universal',
    'build',
  ],
  { stdio: 'inherit' },
);
const app = 'build/dsh-universal/Build/Products/Release/DSHWorker.app';
// Seal the universal binary on the build machine. No development profile,
// per-device entitlement or install-time build/signing hook is needed.
execFileSync('codesign', ['--force', '--sign', '-', '--options', 'runtime', '--timestamp=none', app]);
for (const file of ['package.json', 'gateway.mjs', 'registry.mjs', 'worker.mjs', 'cordis.patch.yml', 'README.md', 'icon.svg'])
  await cp('dsh-plugin/' + file, stage + '/' + file);
await cp('dsh-plugin/locale', stage + '/locale', { recursive: true });
await cp('LICENSE', stage + '/LICENSE');
await cp(app, stage + '/DSHWorker.app', { recursive: true, verbatimSymlinks: true });
await build({
  entryPoints: ['dsh-plugin/host.mjs'],
  outfile: stage + '/host.mjs',
  bundle: true,
  platform: 'node',
  format: 'esm',
  target: 'node22',
  external: ['./worker.mjs'],
});
const clientBundle = await build({
  entryPoints: ['dsh-plugin/client.jsx'],
  bundle: true,
  platform: 'browser',
  format: 'cjs',
  target: 'es2022',
  loader: { '.css': 'text', '.png': 'dataurl' },
  external: ['react', 'react-dom', '@deepseek-ai/dsh-client-ui-primitives', '@deepseek-ai/dsh-client-ui-model-selection'],
  write: false,
});
await writeFile(
  stage + '/client.js',
  'window.__ModuleLoader__.load({id:"dsh-agent-connect",factory(require){const module={exports:{}};const exports=module.exports;\n' +
    clientBundle.outputFiles[0].text +
    '\nreturn module.exports;}});\n',
);
await mkdir('release', { recursive: true });
const archive = execFileSync('npm', ['pack', '--silent', '--ignore-scripts', '--pack-destination', resolve('release')], {
  cwd: stage,
  encoding: 'utf8',
}).trim();
const path = resolve('release', archive);
try {
  await verifyPlugin(path);
} catch (error) {
  await rm(path, { force: true });
  throw error;
}
console.log(archive);
