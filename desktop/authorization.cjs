const http = require('node:http');
const { shell } = require('electron');
let pending;
exports.authorize = (input, state) => {
  if (pending) throw new Error('已有设备验证正在进行');
  const url = new URL(input);
  if (url.origin !== 'https://auth.openai.com' || url.pathname !== '/oauth/authorize' || url.searchParams.get('state') !== state || url.searchParams.get('redirect_uri') !== 'http://localhost:1457/auth/callback') throw new Error('无效的设备验证地址');
  return new Promise((resolve, reject) => {
    let finished = false;
    const finish = (error, value) => { if (finished) return; finished = true; clearTimeout(timer); server.close(); pending = undefined; error ? reject(error) : resolve(value); };
    const server = http.createServer((req, res) => {
      const callback = new URL(req.url, 'http://localhost:1457');
      if (req.method !== 'GET' || callback.pathname !== '/auth/callback' || callback.searchParams.get('state') !== state) { res.writeHead(400).end('Invalid callback'); return; }
      res.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' }).end('验证已完成，请返回 Agent Connect。');
      finish(callback.searchParams.has('code') ? null : new Error('设备验证已取消'), callback.href);
    });
    const timer = setTimeout(() => finish(new Error('设备验证已超时，请重试')), 600000);
    pending = () => finish(new Error('设备验证已取消'));
    server.once('error', () => finish(new Error('本机验证端口正被使用，请关闭其他验证页面后重试')));
    server.listen(1457, '127.0.0.1', () => { shell.openExternal(url.href).catch(error => finish(error)); });
  });
};
exports.cancel = () => pending?.();
