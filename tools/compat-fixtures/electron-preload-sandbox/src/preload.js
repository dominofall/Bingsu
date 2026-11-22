// sandbox preload: require 는 electron·events·timers·url 만 된다 (Electron 규칙)
const { contextBridge, ipcRenderer, webFrame } = require('electron');
const { EventEmitter } = require('events');
const results = [];
const tryReq = (name) => { try { require(name); return 'loaded'; } catch (e) { return 'blocked'; } };
results.push(['events', typeof EventEmitter === 'function']);
results.push(['timers', typeof require('timers').setTimeout === 'function']);
results.push(['url', typeof require('url').URL === 'function']);
results.push(['fs blocked', tryReq('fs') === 'blocked']);
results.push(['relative blocked', tryReq('./helper') === 'blocked']);
results.push(['process.sandboxed', process.sandboxed === true && process.contextIsolated === true]);
webFrame.setZoomFactor(1.25);
results.push(['webFrame zoom', webFrame.getZoomFactor() === 1.25]);
contextBridge.exposeInIsolatedWorld(1004, 'isolated', { x: 1 });
contextBridge.exposeInMainWorld('api', {
  preloadResults: results,
  hello: (who) => ipcRenderer.sendSync('sync-hello', who),
  saveSync: (data) => ipcRenderer.sendSync('sync-save', data),
  post: (msg) => ipcRenderer.postMessage('post', msg),
  posted: () => ipcRenderer.invoke('posted'),
});
