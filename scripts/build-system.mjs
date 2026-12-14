import { execFileSync } from 'node:child_process';
import { mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';

export function buildSystem(out) {
  const dir = 'build/dsh-system';
  mkdirSync(dir, { recursive: true });
  const include = process.env.NODE_INCLUDE_DIR || resolve(dirname(process.execPath), '../include/node');
  const inputs = ['arm64', 'x86_64'].map((arch) => {
    const obj = dir + '/' + arch + '.o',
      lib = dir + '/' + arch + '.node';
    const target = ['-target', arch + '-apple-macos14.0'];
    const run = (command, ...args) =>
      execFileSync('xcrun', [command, ...target, ...args], { stdio: 'inherit' });
    run('clang', '-I' + include, '-DNAPI_VERSION=8', '-O2', '-c', 'dsh-plugin/system/bridge.c', '-o', obj);
    run(
      'swiftc',
      '-parse-as-library',
      '-Osize',
      '-emit-library',
      'dsh-plugin/system/Apple.swift',
      obj,
      '-Xlinker',
      '-undefined',
      '-Xlinker',
      'dynamic_lookup',
      '-o',
      lib,
    );
    return lib;
  });
  execFileSync('lipo', ['-create', ...inputs, '-output', out]);
  execFileSync('codesign', ['--force', '--sign', '-', '--timestamp=none', out]);
}
