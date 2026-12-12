import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const executable = fileURLToPath(new URL('./DSHWorker.app/Contents/MacOS/DSHWorker', import.meta.url));

// One protocol engine for this plugin activation. Browser tabs share device
// connections, but the protocol workspace gives each tab a private selection.
export class Worker {
  constructor(onEvent, onExit) {
    this.pending = new Map();
    this.child = spawn(executable, {
      stdio: ['pipe', 'pipe', 'inherit'],
      env: { ...process.env, AGENT_CONNECT_DSH_NODE: process.execPath },
    });
    this.child.stdin.on('error', () => {});
    const lines = createInterface({ input: this.child.stdout });
    lines.on('line', (line) => {
      let frame;
      try {
        frame = JSON.parse(line);
      } catch {
        return;
      }
      if (frame.event) return onEvent(frame.event, frame.data);
      const entry = this.pending.get(frame.id);
      if (!entry) return;
      this.pending.delete(frame.id);
      clearTimeout(entry.timer);
      if (frame.error) entry.reject(new Error(frame.error));
      else entry.resolve(frame.result);
    });
    const stop = () => {
      if (this.ended) return;
      this.ended = true;
      for (const entry of this.pending.values()) {
        clearTimeout(entry.timer);
        entry.reject(new Error('协议服务已断开，请检查会话状态后再试'));
      }
      this.pending.clear();
      onExit();
    };
    this.child.once('error', stop);
    this.child.once('close', stop);
  }

  call(method, params = {}) {
    if (this.ended || !this.child.stdin.writable) return Promise.reject(new Error('协议服务未连接'));
    const id = randomUUID();
    return new Promise((resolve, reject) => {
      const fail = (error) => {
        if (!this.pending.delete(id)) return;
        clearTimeout(timer);
        reject(error);
      };
      const timer = setTimeout(() => fail(new Error('操作超时，请先检查当前状态')), method === 'verify' ? 705000 : 105000);
      this.pending.set(id, { resolve, reject, timer });
      this.child.stdin.write(JSON.stringify({ id, method, params }) + '\n', (error) => {
        if (error) fail(error);
      });
    });
  }

  close() {
    if (this.ended) return;
    this.child.stdin.end();
    const kill = setTimeout(() => this.child.kill('SIGKILL'), 4000);
    kill.unref();
    this.child.once('close', () => clearTimeout(kill));
  }
}
