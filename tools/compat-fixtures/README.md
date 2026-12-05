# 팥빙수(Electron 호환) 시험용 작은 게임

빙수가 직접 만든 아주 작은 Electron·NW.js 식 게임들. 실제 게임은 커밋할 수 없어서 이것으로 흉내 계층을 확인한다
(명세 `docs/engines/IMPLEMENTATION-electron.md` §8, `docs/engines/IMPLEMENTATION-web3.md` §6).

| 폴더 | 확인하는 것 |
|---|---|
| `electron-node/` | `nodeIntegration: true`. 화면에서 `require('electron')`·상대 모듈·`fs.readFileSync`(JSON·그림 → data URL)·`module.exports`, 메인에서 userData JSON 읽고 쓰기(.tmp → rename)·`setContentSize`·`setZoomFactor`(레이아웃 960×640), `<audio>` 의 wav·ogg |
| `electron-preload/` | `contextIsolation` + `preload` + `contextBridge` 로 `window.api.save/load`, 하위 폴더(`userData/saves/`) 저장 |
| `electron-plain/` | 순수 브라우저 코드 + `localStorage`, 메인은 창만 만든다(시작 화면이 하위 폴더 `page/index.html`) |
| `touch-lab/` | 터치 조작(명세 `docs/engines/IMPLEMENTATION-touch.md` §11). 1280×720 한 화면 16칸에 click·가리키기·`:hover`·`title`·끌기·두 번 누르기·오른쪽 클릭과 휠(진짜 마우스)·양손 번갈아 누르기·키·입력 칸·끌어다 놓기·터치 직접·작은 글씨·사용자 동작. 칸마다 받은 이벤트 순서를 적는다(`*` 는 `isTrusted` 거짓, 즉 빙수가 만든 것) |
| `nwjs-plain/` | MV·MZ 가 아닌 NW.js 게임(빌드 53). `package.json` `main: index.html`·`window` 960×640, 전역 `nw`·`require('fs')`·`process.versions['node-webkit']`, `module`·`electron` 없음, 데이터 JSON 읽기, `nw.App.dataPath` 에 저장(.tmp → rename) 하고 다시 켜서 이어하기, 게임 폴더 쓰기 거부, `nw.Window.get().on('close')` 에서 저장 후 `close(true)`, 키(방향키·Space·S). 시험용 보정 파일 `Resources/Compat/bingsu-fixture-nwjs.json` 이 맞는다(가로·30프레임·키 줄·도트) |
| `nwjs-packaged/` | 같은 게임을 `package.nw` 로 묶은 모양. 여기에는 `package.json`(name 만 다름)만 있고 zip 은 아래 명령으로 만든다. 가져올 때 `nw.pak` 같은 실행기 파일이 지워지는지도 본다 |
| `electron-preload-sandbox/` | `sandbox: true` + `contextIsolation: true` preload. preload 의 `require` 가 `electron`·`events`·`timers`·`url` 만 되고 `fs`·상대 경로는 막힘, `process.sandboxed`, `ipcRenderer.sendSync`(쓰기 포함)·`postMessage`, `webFrame.setZoomFactor(1.25)`(레이아웃 960×600), `exposeInIsolatedWorld` |
| `compat-missing/` | 일부러 `child_process`·`./native/fake.node`·`electron.BrowserView`·두 번째 창(메인), `require('net')`·`desktopCapturer.getSources()`(화면)을 불러도 멈추지 않고 "게임이 쓰려던 기능" 목록이 채워지는지 |
| `web-store/` | 웹 저장소 백업 확인(빌드 54, 얼음 단지 `Freezer/IceJar.swift`). 파일로는 저장하지 않고 **localStorage(게임 접두사 없는 키)와 IndexedDB** 에만 저장한다 — keyPath 있는 store(`saves`)와 키를 밖에 두는 store(`blobs`), 값은 숫자·글자·`Date`·`Uint8Array`. 화면의 "켠 횟수"·"점수"가 이어지는지로 담기와 되돌리기를 본다. 되돌리기 확인: 앱 컨테이너의 `Library/WebKit/WebsiteData` 를 지우고(새 기기 흉내) 다시 열면 `Saves/<게임>/webstore.json` 에서 돌아와야 한다 |
| `heat-lab/` | 발열 대책 확인(NW.js 모양). `devicePixelRatio`·선명한 캔버스 크기(css 704×396 × 배율)·도트 캔버스(160×90 을 css 480×270, `pixelated`)·실제 rAF fps·resize 횟수를 화면과 `[fixture] heat …` 로그로 보여 준다 |

각 화면은 확인 결과를 `OK`/`FAIL` 줄로 보여 주고 `console.warn("[fixture] …")` 로도 남긴다 (빙수 실행기는 warn·error 만 로그로 넘긴다).

시뮬레이터에 넣기 (저장소 밖 임시 폴더에서 zip):

```bash
cd tools/compat-fixtures && zip -qr "$TMPDIR/electron-node.zip" electron-node
```

`nwjs-packaged` zip 만들기 (`package.nw` 안에 nwjs-plain 의 화면·데이터와 이 폴더의 package.json, 옆에 가짜 실행기 파일):

```bash
cd tools/compat-fixtures && W="$TMPDIR/nwjs-packaged" && rm -rf "$W" && mkdir -p "$W" && (cd nwjs-plain && zip -qr "$W/package.nw" index.html data) && (cd nwjs-packaged && zip -q "$W/package.nw" package.json) && printf x > "$W/nw.pak" && printf MZ > "$W/nw.exe" && (cd "$TMPDIR" && zip -qr nwjs-packaged.zip nwjs-packaged)
```

발열 사다리는 시뮬레이터가 열이 안 나므로 가짜 열 상태로 본다 (디버그만, `BINGSU_HEAT_FAST=10` 이면 1분·3분이 6초·18초):

```bash
SIMCTL_CHILD_BINGSU_OPEN=bingsu-fixture-heat SIMCTL_CHILD_BINGSU_FAKE_HEAT="fair@5,nominal@40" SIMCTL_CHILD_BINGSU_HEAT_FAST=10 xcrun simctl launch --console-pty booted com.minwoo.bingsu
```

`RedBeanSelfTest`(디버그, `BINGSU_SELFTEST=1`)는 이 폴더들을 `RedBeanProbe` 로 읽어 판별 결과를 본다. 빌드 53 의 NW.js·sandbox·compat-missing·heat-lab 판별과 시험용 보정 파일 맞추기는 `SyrupSelfTest`.
