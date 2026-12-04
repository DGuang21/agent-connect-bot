import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, rm } from 'node:fs/promises';
import { createServer, type ServerResponse } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { promisify } from 'node:util';
import { build } from 'esbuild';

const run = promisify(execFile);

test('macOS lists Qoder sessions and delivers complete UTF-8 SSE frames through JavaScriptCore', { skip: process.platform !== 'darwin' }, async t => {
  const dir = await mkdtemp(join(tmpdir(), 'qoder-native-test-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const binary = join(dir, 'qoder-native'), script = join(dir, 'protocol.js');
  await build({
    stdin: { contents: "import './src/native/platform'; export { QoderClient, parseSSE } from './src/core/qoder';", resolveDir: process.cwd() },
    bundle: true, platform: 'browser', format: 'iife', globalName: 'Qoder', outfile: script,
  });
  await run('swiftc', ['native/macos/QoderEventStream.swift', 'tests/qoder-native.swift', '-o', binary]);

  let stream: ServerResponse | undefined;
  const server = createServer((req, res) => {
    if (req.url === '/received-first-event') {
      res.writeHead(204).end();
      stream?.end(': heartbeat\n\ndata: {"n":\ndata: 2}\n\ndata: {"n":3}\r\rdata: {"incomplete":true}\n');
      return;
    }
    stream = res;
    res.writeHead(200, { 'Content-Type': 'text/event-stream' });
    const frame = Buffer.from('\uFEFFdata: {"text":"你好"}\r\n\r\n');
    const split = frame.indexOf(Buffer.from('好')) + 1;
    res.write(frame.subarray(0, split));
    setTimeout(() => res.write(frame.subarray(split)), 10);
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => new Promise<void>(resolve => server.close(() => resolve())));
  const address = server.address();
  assert.ok(address && typeof address === 'object');
  const { stdout } = await run(binary, [script, `http://127.0.0.1:${address.port}/events`], { timeout: 15_000 });
  const result = JSON.parse(stdout);
  assert.deepEqual(result.events, [{ text: '你好' }, { n: 2 }, { n: 3 }]);
  assert.equal(result.paths.length, 2);
  const first = new URL(result.paths[0], 'https://qoder.com').searchParams;
  const second = new URL(result.paths[1], 'https://qoder.com').searchParams;
  assert.equal(first.get('environment_id'), 'Mac & 工作');
  assert.equal(first.get('offset'), '0');
  assert.equal(second.get('offset'), '2');
  assert.equal(second.has('environment_id'), false);
});
