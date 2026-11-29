import http from 'node:http';
import { spawn } from 'node:child_process';
import assert from 'node:assert/strict';

const app = process.argv[2] || 'release/native-features/Agent Connect.app/Contents/MacOS/Agent Connect';
const server = http.createServer(async (req, res) => {
  try {
    assert.equal(req.url, '/v1/chat/completions');
    assert.equal(req.headers.authorization, 'Bearer test-only');
    let raw = ''; for await (const chunk of req) raw += chunk;
    const body = JSON.parse(raw);
    assert.equal(body.stream, true);
    if (body.model === 'fixture-error') { res.writeHead(401, { 'content-type': 'application/json' }); res.end('{"error":"server-secret"}'); return; }
    if (body.model === 'fixture-json') { res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ choices: [{ message: { role: 'assistant', content: 'JSON_FIXTURE_OK' } }] })); return; }
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    const event = value => res.write(`data: ${JSON.stringify(value)}\n\n`);
    if (body.model === 'fixture-slow') {
      event({ choices: [{ delta: { content: 'partial' } }] });
      const timer = setTimeout(() => res.end(), 30000); res.on('close', () => clearTimeout(timer)); return;
    }
    const calls = body.messages.flatMap(m => m.tool_calls || []), creates = calls.filter(c => c.function.name === 'create_task').length;
    let next;
    if (!calls.length) next = [['list_devices', {}], ['list_projects', {}]];
    else if (creates < 2) next = [['create_task', { deviceId: 'fixture-device', cwd: '/fixture/project', prompt: 'Do fixture task' }]];
    else if (!calls.some(c => c.function.name === 'get_task')) next = [['get_task', { taskId: 'fixture-task' }]];
    if (next) {
      for (const [index, [name, args]] of next.entries()) {
        const encoded = JSON.stringify(args), middle = Math.floor(encoded.length / 2);
        event({ choices: [{ delta: { tool_calls: [{ index, id: `call-${calls.length + index}`, type: 'function', function: { name, arguments: encoded.slice(0, middle) } }] } }] });
        event({ choices: [{ delta: { tool_calls: [{ index, function: { arguments: encoded.slice(middle) } }] } }] });
      }
      event({ choices: [{ delta: {}, finish_reason: 'tool_calls' }] });
    } else {
      event({ choices: [{ delta: { content: 'DISPATCH_' } }] });
      event({ choices: [{ delta: { content: 'FIXTURE_OK' }, finish_reason: 'stop' }] });
      event({ choices: [], usage: { total_tokens: 123 } });
    }
    res.end('data: [DONE]\n\n');
  } catch (error) { process.stderr.write(`Fixture failed: ${error.message}\n`); res.writeHead(500); res.end(); }
});
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
const child = spawn(app, ['--dispatch-selftest', `http://127.0.0.1:${server.address().port}/v1`], { stdio: 'inherit' });
const code = await new Promise(resolve => child.on('exit', resolve));
server.closeAllConnections(); server.close(); process.exitCode = code ?? 1;
