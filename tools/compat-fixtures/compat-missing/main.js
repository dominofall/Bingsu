// 메인: 빙수가 흉내 내지 못하는 기능을 일부러 부른다. 게임은 멈추지 않고 "게임이 쓰려던 기능" 목록에 4종이 남아야 한다
const { app, BrowserWindow } = require('electron');
const electron = require('electron');
const path = require('path');

const tried = [];
const attempt = (name, fn) => { try { fn(); tried.push(name + ':ran'); } catch (e) { tried.push(name + ':threw'); } };
attempt('child_process', () => require('child_process').spawn('cmd.exe'));
attempt('addon', () => require('./native/fake.node'));
attempt('BrowserView', () => new electron.BrowserView());
global.tried = tried;

app.whenReady().then(() => {
  const win = new BrowserWindow({ width: 1280, height: 720, webPreferences: { nodeIntegration: true, contextIsolation: false } });
  win.loadFile(path.join(__dirname, 'web', 'index.html'));
  // 두 번째 창 (빙수는 첫 창만 보인다)
  const second = new BrowserWindow({ width: 400, height: 300 });
  tried.push('second:' + (second === win ? 'same' : 'other'));
});
