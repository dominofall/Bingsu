// 메인: sandbox + contextIsolation 인 preload, 동기 IPC(sendSync), postMessage, 배율(webFrame)
const { app, BrowserWindow, ipcMain } = require('electron');
const fs = require('fs');
const path = require('path');

let posted = null;
ipcMain.on('sync-hello', (e, who) => { e.returnValue = { hi: who, at: 'main', n: 42 }; });
ipcMain.on('sync-save', (e, data) => {
  const f = path.join(app.getPath('userData'), 'sync.json');
  fs.writeFileSync(f, JSON.stringify(data));
  e.returnValue = fs.readFileSync(f, 'utf8').length;
});
ipcMain.on('post', (e, msg) => { posted = msg; });
ipcMain.handle('posted', () => posted);

app.whenReady().then(() => {
  // 1200×750 을 배율 1.25 로 → 레이아웃 960×600
  const win = new BrowserWindow({
    width: 1200, height: 750,
    webPreferences: { preload: path.join(__dirname, 'preload.js'), sandbox: true, contextIsolation: true },
  });
  win.loadFile(path.join(__dirname, '..', 'web', 'index.html'));
});
