import { buildSystem } from './build-system.mjs';
import { build } from 'esbuild';
import { execFileSync } from 'node:child_process';
import { cp, readFile, mkdir, rm, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { verifyPlugin } from './verify-dsh.mjs';

process.chdir(fileURLToPath(new URL('..', import.meta.url)));
const stage = 'build/dsh-package';
await rm(stage, { recursive: true, force: true });
await mkdir(stage, { recursive: true });
const engine = await build({
  entryPoints: ['dsh-plugin/engine.ts'],
  bundle: true,
  platform: 'node',
  format: 'iife',
  globalName: 'ACEngine',
  target: 'node22',
  external: ['bufferutil', 'utf-8-validate'],
  write: false,
});
const wrapper = await readFile('scripts/engine-wrapper.cjs', 'utf8');
await writeFile(
  stage + '/engine.cjs',
  wrapper.replace('/* BUNDLE */', () => engine.outputFiles[0].text),
);
buildSystem(stage + '/system.node');
for (const file of [
  'package.json',
  'gateway.mjs',
  'registry.mjs',
  'runtime.mjs',
  'cordis.patch.yml',
  'README.md',
  'icon.svg',
])
  await cp('dsh-plugin/' + file, stage + '/' + file);
await cp('dsh-plugin/locale', stage + '/locale', { recursive: true });
await cp('LICENSE', stage + '/LICENSE');
await build({
  entryPoints: ['dsh-plugin/host.mjs'],
  outfile: stage + '/host.mjs',
  bundle: true,
  platform: 'node',
  format: 'esm',
  target: 'node22',
  external: ['./runtime.mjs'],
});
const clientBundle = await build({
  entryPoints: ['dsh-plugin/client.jsx'],
  bundle: true,
  platform: 'browser',
  format: 'cjs',
  target: 'es2022',
  loader: { '.css': 'text', '.png': 'dataurl', '.svg': 'dataurl' },
  external: [
    'react',
    'react-dom',
    '@deepseek-ai/dsh-client-ui-primitives',
    '@deepseek-ai/dsh-client-ui-model-selection',
  ],
  write: false,
});
await writeFile(
  stage + '/client.js',
  'window.__ModuleLoader__.load({id:"dsh-agent-connect",factory(require){const module={exports:{}};const exports=module.exports;\n' +
    clientBundle.outputFiles[0].text +
    '\nreturn module.exports;}});\n',
);
await mkdir('release', { recursive: true });
const archive = execFileSync(
  'npm',
  ['pack', '--silent', '--ignore-scripts', '--pack-destination', resolve('release')],
  {
    cwd: stage,
    encoding: 'utf8',
  },
).trim();
const path = resolve('release', archive);
try {
  await verifyPlugin(path);
} catch (error) {
  await rm(path, { force: true });
  throw error;
}
console.log(archive);
