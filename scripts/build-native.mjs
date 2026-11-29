import { build } from 'esbuild';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs/promises';
const suffix = process.env.AGENT_CONNECT_BUILD_TAG || '';
if (suffix && !/^[a-z0-9-]+$/.test(suffix)) throw new Error('Invalid build tag');
const name = 'native' + (suffix ? '-' + suffix : ''), assets = `build/${name}-assets`, project = `build/${name}-project`, derived = `build/${name}-derived`, release = `release/${name}`;
await fs.mkdir(assets, { recursive: true });
await build({ entryPoints: ['src/native/service.ts'], bundle: true, outfile: `${assets}/agent-protocol.js`, format: 'iife', platform: 'browser', target: 'es2020', minify: false });
await build({ entryPoints: ['src/native/dsh-remote-client.mjs'], bundle: true, outfile: `${assets}/dsh-remote-client.cjs`, format: 'cjs', platform: 'node', target: 'node22', external: ['bufferutil', 'utf-8-validate'] });
const iconFile = `${assets}/AgentConnect.icns`;
if ((await fs.stat(iconFile).catch(() => ({ mtimeMs: 0 }))).mtimeMs < (await fs.stat('scripts/native-icon.swift')).mtimeMs) {
  execFileSync('swift', ['scripts/native-icon.swift', `${assets}/AgentConnect.iconset`], { stdio: 'inherit' });
  execFileSync('iconutil', ['-c', 'icns', `${assets}/AgentConnect.iconset`, '-o', iconFile], { stdio: 'inherit' });
}
execFileSync('ruby', ['scripts/native-project.rb'], { stdio: 'inherit' });
execFileSync('xcodebuild', ['-project', `${project}/AgentConnect.xcodeproj`, '-scheme', 'AgentConnect', '-configuration', 'Release', '-destination', 'platform=macOS,arch=arm64', '-derivedDataPath', derived, '-allowProvisioningUpdates', '-allowProvisioningDeviceRegistration', '-skipPackagePluginValidation', 'build'], { stdio: 'inherit' });
await fs.mkdir(release, { recursive: true });
execFileSync('ditto', [`${derived}/Build/Products/Release/Agent Connect.app`, `${release}/Agent Connect.app`], { stdio: 'inherit' });
console.log(`Native app: ${release}/Agent Connect.app`);
