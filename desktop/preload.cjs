const { contextBridge, ipcRenderer } = require('electron');
contextBridge.exposeInMainWorld('agentConnect', {
  trace: (event, data) => ipcRenderer.send('codex:trace', event, data),
  readDesktopLogin: () => ipcRenderer.invoke('codex:desktop-login'),
  codexLoad: () => ipcRenderer.invoke('codex:load'), codexSave: value => ipcRenderer.invoke('codex:save', value),
  key: (operation, id, payload) => ipcRenderer.invoke('codex:key', operation, id, payload),
  authorize: (url, state) => ipcRenderer.invoke('codex:authorize', url, state),
  cancelAuthorization: () => ipcRenderer.invoke('codex:cancel'),
  request: (url, options) => ipcRenderer.invoke('kimi:request', url, options),
  load: () => ipcRenderer.invoke('kimi:load'), save: value => ipcRenderer.invoke('kimi:save', value),
  socketOpen: (id, url, token) => ipcRenderer.send('kimi:socket-open', id, url, token),
  socketSend: (id, data) => ipcRenderer.send('kimi:socket-send', id, data),
  socketClose: id => ipcRenderer.send('kimi:socket-close', id),
  onSocket: callback => { const listener = (_event, data) => callback(data); ipcRenderer.on('kimi:socket', listener); return () => ipcRenderer.removeListener('kimi:socket', listener); },
});
