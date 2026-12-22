# 웹 계열 3차 + 웹 게임 발열 — 구현 명세 (빌드 53)

2026-11-20 작성. 전체 계획은 [`compat-plan.md`](compat-plan.md) §4.5·§4.6·§6 의 3단계, 앞 단계는 [`IMPLEMENTATION-electron.md`](IMPLEMENTATION-electron.md)(37)·[`IMPLEMENTATION-touch.md`](IMPLEMENTATION-touch.md)(38). 발열 대책은 PLAN.md 9.0 표 53 줄(사용자 2026-11-18). 구현 세션(Opus, 워크트리)용 명세다. 명세와 다르게 해야 하면 이 파일 끝 "구현 기록"에 이유와 함께 적는다.

같은 빌드의 **Duo 자세 판별**은 따로 명세([`../duo/POSTURE.md`](../duo/POSTURE.md))이고 다른 세션이 맡는다. 겹치는 파일(`DiagLog`·`BowlContainerView`)은 작은 단위로 커밋해 합치기 쉽게 둔다.

**목표:** (가) MV·MZ 가 아닌 NW.js 게임과 preload 방식 Electron 게임이 고치지 않고 돈다. (나) 안 도는 게임은 "무엇이 모자랐는지"를 기기 안에 남긴다. (다) 자동으로 못 맞추는 것은 게임별 JSON 파일로 맞춘다. (라) iPhone 에서 웹 게임이 덜 뜨거워진다. 끝났다는 기준은 §8.

## 0. 원칙

- **게임 이름으로 분기하지 않는다**(compat-plan §0). 게임 하나에만 필요한 값은 코드가 아니라 §4 의 보정 파일로.
- **지금 있는 것은 그대로.** 레조넌스(`PokemonSchemeHandler`)·MV·MZ(`GreenTea…`, `nwShim`)·새 모양 Electron(`RedBean…`)·웹 주소 게임·RPG Maker XP/VX/Ace 의 동작이 바뀌면 안 된다. `BINGSU_SELFTEST=1` 의 `SpoonSelfTest`·`IglooSelfTest`·`GreenTeaSelfTest`·`RedBeanSelfTest`·`StrawSelfTest`·`KeyMapSelfTest`·`ToppingSelfTest` 가 그대로 통과해야 한다.
- 보안 경계는 37 그대로: 읽기는 게임 폴더, 쓰기는 그 게임의 저장 폴더 하나. NW.js 의 저장 폴더도 같은 자리(`Saves/<이름>/`)에 둔다. 새 메시지 통로가 생기면 받는 값은 네이티브에서 검증한다.
- 게임 파일은 커밋하지 않는다. 시험용 게임은 직접 만들어 `tools/compat-fixtures/` 에 둔다. 화면 문구는 평범한 한국어, 코드 이름은 빙수 테마, 주석·커밋·보고는 한국어, 엔진 이름(NW.js·Electron)은 화면에 보이지 않는다. 다른 프로젝트의 흉내 코드를 옮기지 않는다.
- 발열 대책은 **웹 화면에 넣는 스크립트·설정만** 바꾼다. 게임 코드는 건드리지 않는다.

## 1. 먼저 확인할 것

1. 지금 `RecipeDetector` 가 `package.nw`·`nw.pak` 흔적이 있으면 MV·MZ 가 아닐 때 `.unknown` 으로 떨어뜨리는 경로, MV·MZ 의 `nwShim` 이 무엇을 주고 무엇을 안 주는지(`nw.gui`·`nw.Window`·`nw.App`·`process.mainModule` 등) 표로 적는다.
2. 37 의 preload 경로(`tools/compat-fixtures/electron-preload/`)가 이미 되는 범위와 안 되는 것(`contextIsolation` 이 거짓인 preload, preload 안의 `require` 상대 모듈, `ipcRenderer.sendSync`, `webFrame`)을 확인한다.
3. **발열 현황:** PLAN 9.0 표의 원인 분석은 "(다) 발열 상태는 대응하지 않는다"고 적었지만 `BowlContainerView` 에는 serious 이상 → 30fps 가 있다(빌드 10). 지금 실제로 무엇이 되는지(화질 등급·`renderScale`·프레임 제한·자동 30 의 조건) 확인해 구현 기록에 적고, 아래 §5 는 그 위에 쌓는다.

## 2. 일반 NW.js 게임

- 판별: `package.json` 에 `main` 이 `.html` 이거나 `window`·`nw` 설정이 있고 MV·MZ 코어가 없으면 NW.js 게임. `package.nw`(zip) 는 지금처럼 `Delivery` 가 먼저 푼다. 시작 페이지는 `main`(html), 창 크기는 `window.width`·`height`.
- 실행: 새 모양 Electron 과 같은 스킴(`bingsu-app`)과 Node 흉내(`nodeShim`)를 쓴다. NW.js 쪽 흉내는 `nwShim` 을 MV·MZ 용과 일반용으로 나누지 말고, 공용 부분을 떼어 일반 NW.js 에도 들어가게 한다(MV·MZ 동작은 그대로).
  - 줄 것: `nw.Window.get()`(크기·전체 화면·`on('close')`·`zoomLevel` 은 빙수 화면 맞춤으로 연결, 그 밖은 아무것도 안 함), `nw.App`(`dataPath` = 저장 폴더, `argv` 빈 배열, `quit` = 게임 목록으로), `nw.Shell.openExternal`(37 의 "사파리에서 열까요?"), `nw.Menu`·`nw.Tray`·`nw.Clipboard`(클립보드는 글자만), `process.versions['node-webkit']`, `chrome-extension://` 주소 대신 스킴 주소.
  - NW.js 의 "Node 와 화면이 한 범위" 성격(전역 `require`·`global`·`process`)을 그대로 준다.
- 저장: NW.js 게임이 쓰는 `nw.App.dataPath`·`localStorage`·`IndexedDB` 중 파일로 쓰는 것은 `Saves/<package.json name>/` 아래로. `localStorage`·`IndexedDB` 백업은 54(웹 저장 백업) 몫이라 이번에는 건드리지 않는다.
- 조작 방식 자동 고르기·키 목록은 38 의 `RedBeanProbe` 규칙을 그대로 쓴다.

## 3. preload 방식 Electron 넓히기

- `contextIsolation` 참·거짓 모두, `sandbox` 참(preload 에서 `require` 가 `electron`·`events`·`timers`·`url` 만 되는 Electron 규칙)·거짓 모두.
- preload 안의 상대 경로 `require`, `ipcRenderer.sendSync`(메인 처리기를 같은 웹뷰에서 바로 부르면 되므로 동기 값 돌려주기), `ipcRenderer.postMessage`(포트 없이 데이터만), `webFrame.setZoomFactor`·`getZoomFactor`, `contextBridge.exposeInIsolatedWorld`(무시하고 기록).
- 메인이 창을 여러 개 만들면(`new BrowserWindow` 두 번째부터) 첫 창만 보이고 나머지는 §3 기록에 남긴다.

## 4. 호환 보고서와 보정 파일

### 4.1 호환 보고서 (compat-plan §4.5)
- 흉내 계층에 없는 API 가 불리면 조용히 죽지 않는다. Node 내장 모듈 이름(`child_process`·`net` …), `.node` 애드온, Electron·NW.js 의 없는 멤버(Proxy 로 감싼 빈 자리), 메인의 두 번째 창 등을 "이 게임이 쓰려던 기능" 목록에 모은다. 같은 항목은 횟수만 올린다. 항목은 짧은 이름(`require:child_process`, `electron:BrowserView`, `nw:Window.capturePage`)이고 게임 코드·경로·사용자 정보는 넣지 않는다.
- 보관: 그 게임의 성능 기록 옆(`PerfLog` 와 같은 곳, 최근 100개). 화면: 이 게임 설정 › 성능 아래 "게임이 쓰려던 기능 n개" → 목록 + "복사"(Q&A 에 붙여 넣기용). 0개면 줄을 숨긴다.
- 진단 기록(`DiagLog`)에도 처음 한 번씩 남긴다.

### 4.2 게임별 보정 파일 (compat-plan §4.6)
- 형식: `Resources/Compat/<아무 이름>.json`. `match`(판별 규칙: `packageName`·`title`·파일 존재·파일 해시 중 하나 이상, 모두 맞아야 함) + `values`. 진동표(`Resources/Rumble`)와 같은 식으로 앱에 묶어 싣고, 게임 zip 안의 `bingsu.json` 에 같은 `values` 가 있으면 그것이 우선한다(필수 아님).
- `values` 에 이번에 넣을 것: `orientation`(가로·세로·자동), `inputStyle`(pad·pointer·both), `keyStrip`(키 줄에 넣을 키), `fpsCap`(30·60), `renderScale`(§5), `hideSettings`(이 게임 설정에서 숨길 항목). 모르는 키는 무시하고 기록.
- 읽는 곳은 하나(`DishPrefs` 의 기본값을 정하는 자리). 사용자가 이 게임 설정에서 바꾼 값이 보정 파일보다 우선한다.
- 형식 설명은 `docs/compat/README.md` 에 쓴다(사용자·개발자가 PR 로 더할 수 있게, 진동표 문서와 같은 말투).

## 5. 웹 게임 발열 대책 (PLAN 9.0 표 53 줄의 1·2·3·5)

대상은 웹 러너로 도는 게임 전부(주소로 넣은 웹 게임, MV·MZ, Electron·NW.js). 효과 큰 순서로:

1. **해상도 단계 나누기.** 지금 `Quality.renderScale` 은 낮음(0.75)만 있어 보통 = 높음이다. 높음 = 기기 배율 그대로, 보통 = 2배 상한, 낮음 = 1.5배 상한(기기 배율보다 크면 기기 배율)으로 바꾼다. 도트 게임(캔버스가 작고 `image-rendering: pixelated` 이거나 게임이 정한 해상도가 화면보다 훨씬 작은 것)은 정수배로 키워 보이게 해 흐려지지 않게 한다. 캔버스 크기를 게임이 고정한 경우(포켓로그 1920×1080)는 효과가 없다는 것을 기록에 남긴다(PLAN 의 2026-10-30 기록).
2. **턴제는 30.** 보정 파일(§4.2) 또는 `Dish.knownWeb` 의 게임별 기본값으로 턴제 게임은 프레임 제한 자동 = 30, 액션은 60. 포켓로그는 이미 30 이므로 확인만, 브레이브 리그 성격의 턴제 웹 게임과 MV·MZ 는 보정 파일로. 사용자가 고른 값이 우선.
3. **기준을 fps 에서 발열로.** 화질 "자동"은 첫 실행 벤치마크 fps 만으로 등급을 정해 빠른 기기는 늘 높음·60 으로 돈다. 열 상태 fair 이상이 1분 넘게 이어지면 한 단계 내리고(프레임 60 → 30, 그다음 해상도 한 단계), nominal 로 3분 이어지면 한 단계 되돌린다(오르내림 반복 방지). serious 이상 → 30 은 그대로 둔다. 사용자가 화질·프레임을 직접 고른 게임은 건드리지 않는다. 바뀔 때 토스트는 처음 한 번만.
4. (이번 범위 아님) 입력 없이 멈춘 화면에서 프레임 낮추기.
5. **기록.** 성능 기록 한 판마다 최고 열 상태, 상태별 머문 시간(초), 자동으로 내린 횟수를 남긴다(옵셔널 필드라 옛 파일과 호환). 이 게임 설정 › 성능에 "뜨거웠던 시간" 한 줄.

시뮬레이터는 열이 안 나므로 `BINGSU_FAKE_HEAT` 를 넓혀 fair·serious·nominal 순서를 흉내 내 확인한다. 실제 효과(같은 시간 플레이의 열 상태 비교)는 사용자가 iPhone 16 에서 본다.

## 6. 시험용 게임 (`tools/compat-fixtures/`)

직접 만들어 커밋한다(README 표에 줄 추가).
- `nwjs-plain/`: MV·MZ 가 아닌 NW.js 게임. `package.json` `main: index.html`·`window` 크기, 전역 `require('fs')` 로 데이터 JSON 읽기, `nw.App.dataPath` 에 저장 쓰고 다시 켜서 읽기, `nw.Window.get().on('close')`, 키보드 조작.
- `nwjs-packaged/`: 같은 것을 `package.nw` 로 묶은 모양(zip 은 커밋하지 않고 README 에 만드는 명령).
- `electron-preload-sandbox/`: `sandbox: true` + `contextIsolation: true` preload, `sendSync`, `webFrame`.
- `compat-missing/`: 일부러 `child_process`·`.node`·없는 Electron 멤버·두 번째 창을 불러 §4.1 목록이 채워지는지.
- `heat-lab/`: 캔버스 크기·`devicePixelRatio`·실제 rAF 속도를 화면에 보여 주는 작은 화면(§5 의 1·2 확인용), 도트 그림 하나.
- 자가 테스트(`RedBeanSelfTest` 에 추가하거나 새 `…SelfTest`)는 판별 결과·보정 파일 매칭을 순수 함수로 확인한다.

## 7. 화면 문구

- 성능 아래: "게임이 쓰려던 기능 n개" / 목록 화면 제목 "게임이 쓰려던 기능", 설명 "빙수가 아직 흉내 내지 못하는 기능이에요. 게임이 멈추면 이 목록을 Q&A 에 붙여 주세요." / 단추 "복사".
- 성능 아래: "뜨거웠던 시간 n분".
- 발열로 내렸을 때 토스트: "기기가 따뜻해져 화질을 조금 낮췄어요". 되돌릴 때는 토스트 없음.
- 새로운 기능 글은 이 세션이 쓰지 않는다(사용자 문장).

## 8. 끝났다는 기준

- `nwjs-plain`·`nwjs-packaged` 가 가져오기 → 실행 → 저장 → 다시 켜서 이어하기. `electron-preload-sandbox` 가 확인 줄 전부 OK. `compat-missing` 이 멈추지 않고 목록 4종이 성능 아래에 보임.
- 보정 파일 하나(시험용 게임용)가 `orientation`·`fpsCap`·`keyStrip` 을 바꾸고, 사용자 설정이 그것보다 우선함.
- 화질 보통·낮음에서 `heat-lab` 의 `devicePixelRatio`·캔버스 크기가 명세대로, 가짜 발열 fair 1분 → 한 단계 내림, nominal 3분 → 되돌림, 기록에 상태별 시간.
- 회귀 없음: 레조넌스·포켓로그·MV·MZ 시험 게임(`Games/시험/mvmz-test`)·운빨던전·VX 시험 게임이 타이틀까지, 자가 테스트 전부 통과. iPhone 17 Pro 와 iPad Pro 13 두 시뮬레이터 모두. (iPhone Duo 시뮬레이터는 Duo 세션이 쓰므로 쓰지 않는다.)
- Release 컴파일 통과. 빌드 번호는 올리지 않는다(올리기·아카이브는 합친 뒤 메인 세션).

## 구현 기록

(구현 세션이 여기에 적는다: §1 확인 결과, 명세와 달라진 것과 이유, 게임 하나에만 필요해 코드에 넣지 않은 보정, 남은 일)

### §1 확인 결과 (2026-11-20, 구현 시작 전 코드 기준)

**1-1. NW.js 판별 경로 (`RecipeDetector.detect`)**

순서: 옛 Electron(`dist/index.html`+`assets`, `resources/app.asar`) → mkxp → RGSS → `MVMZProbe.findRoot` → `RedBeanProbe.looksLikeApp`(main 이 `.js`·`.cjs`·`.mjs`) → `package.nw`·`nw.pak` 있으면 `.unknown` → 맨 위 `index.html` 이면 `.electron`(옛 경로) → `.unknown`.

- `package.nw` 는 `Delivery` 3-1 단계가 먼저 풀어 게임 루트로 바꾼다. 그래서 `package.nw` 로 묶은 일반 NW.js 게임은 풀린 뒤 `package.json`(`main: index.html`)만 남고, 맨 위에 `index.html` 이 있으면 **옛 Electron 경로(`PokemonSchemeHandler`, Node 없음)** 로 떨어진다. `index.html` 이 하위 폴더면 `.unknown`.
- 풀린 NW.js 배포 폴더(`nw.exe`·`nw.pak`·`package.json`·`index.html`)는 `nw.pak` 때문에 `.unknown` — 다만 그 검사가 `index.html` 검사보다 앞이라 이 모양은 늘 "지원하지 않음".
- `main` 이 `.html` 인 것은 `RedBeanProbe.mainScript` 가 nil 을 돌려 새 모양 Electron 으로도 안 잡힌다.
- `pruneWindowsBinaries` 는 `.electron` 이고 새 모양이 아니면 맨 위의 `.pak`·`.bin`·`.dat`·`locales` 를 지운다 → NW.js 게임을 옛 경로로 받으면 게임 데이터 `.dat`·`.bin` 이 지워질 수 있다(일반 NW.js 판별을 넣을 때 같이 고침).

**1-1. MV·MZ `nwShim` 이 주는 것**

| 항목 | 주는 것 | 안 주는 것·비고 |
|---|---|---|
| `require` | `fs`·`path`·`os`·`nw.gui` | 그 밖은 `MODULE_NOT_FOUND`(로그 `require X missing`만, 호환 보고 없음). 상대 경로 `require` 없음 |
| `process` | `platform: linux`·`argv`·`env`·`cwd`·`exit`(=끝내기)·`nextTick`·`hrtime`·`memoryUsage`·`mainModule.filename = /index.html` | `versions` 비어 있음(`node-webkit` 없음), EventEmitter 아님(`on` 등은 아무것도 안 함) |
| `nw.Window.get()` | Proxy: `width`·`height`(=innerWidth·Height), `isFullscreen: true`, `zoomLevel`, `menu`. 모르는 이름은 **무엇이든 "부르면 창을 돌려주는 함수"**(`close` 만 끝내기) | `on('close')` 는 아무것도 안 함(듣기만), `resizeTo`·`enterFullscreen` 도 아무것도 안 함, 호환 보고 없음 |
| `nw.App` | `quit`·`closeAllWindows`(=끝내기), `argv: []`, `manifest: {}`, `dataPath: "/"`, `clearCache`·`on` | `dataPath` 가 게임 루트(쓰기는 `save/` 만 됨) |
| `nw.Shell` | `openExternal` → 네이티브 `mv` `{op: open}` → **묻지 않고 바로 사파리** (37 의 "사파리에서 열까요?"와 다름) | `openItem`·`showItemInFolder` 아무것도 안 함 |
| `nw.Menu`·`MenuItem`·`Tray`·`Screen`·`Clipboard` | 아무것도 안 하는 객체. `Clipboard.get().get()` 은 `""` | |
| `window.nw` | 위 `gui` 와 같은 객체(없을 때만) | |
| `global`·`Buffer` | `Buffer` 만 | `global` 없음 |
| `chrome-extension://` | 해당 없음 (출처는 `bingsu-mv://game`) | |

**1-2. preload 방식 Electron (37 의 `electron-preload` 기준) 지금 되는 것**

- 된다: `contextIsolation: true` + `preload` + `contextBridge.exposeInMainWorld`, preload 안의 상대 경로 `require`(화면 쪽 CommonJS 로더가 preload 폴더 기준으로 찾음), `ipcRenderer.sendSync`(메인의 `ipcMain.on` 처리기를 같은 웹뷰에서 바로 부르고 `event.returnValue` 를 돌려줌), `ipcRenderer.postMessage`(데이터만), `webFrame.setZoomFactor`·`getZoomFactor`(창 크기 배율로 연결), `contextBridge.exposeInIsolatedWorld`(호환 기록 + `window` 에 그냥 붙임), 두 번째 `new BrowserWindow`(호환 기록 "second BrowserWindow", 첫 창을 돌려줌).
- `contextIsolation: false` preload: 격리를 흉내 내지 않으므로(preload·화면이 한 `window`) 그대로 돈다. preload 가 `window.x = …` 로 넣은 것이 화면에 보이는 것은 진짜 Electron 의 `contextIsolation: false` 와 같다.
- 안 되는 것: `sandbox: true` 규칙(preload 의 `require` 가 `electron`·`events`·`timers`·`url` 만) 없음 — 지금은 preload 가 무엇이든 `require` 할 수 있다. `process.sandboxed`·`process.contextIsolated` 는 늘 거짓.
- 호환 기록은 `bowl` `{event: "compat", msg, src}` 로 로그(`[Bowl] compat …`)에만 남고 저장·화면은 없다. `msg` 에 경로(`native addon /app/x.node`, `loadFile other page /app/…`, `loadURL https://…`)가 섞인다.

**1-3. 발열 현황**

- 화질: `Quality.renderScale` 은 낮음 = 0.75(고정 값, 기기 배율과 무관), 보통·높음 = nil(기기 배율 그대로) → **보통 = 높음**. `devicePixelRatio` 를 문서 시작에 덮어쓰는 방식이라 실행 중에는 못 바꾼다(웹뷰를 만들 때만 읽음).
- 화질 자동: `quality ?? recommendedQuality ?? .high`. 권장값은 첫 실행 20초 벤치마크 fps·p95 만으로(`Quality.grade`) 정한다.
- 프레임 제한: `FpsLimit` nil(자동) = 포켓로그만 30(`FpsLimit.autoCap`, 호스트로 판별), 나머지 제한 없음. 제한은 `requestAnimationFrame` 을 모아 몇 번에 한 번 넘기는 방식(`__bingsu.setFpsCap`, 실행 중 바꿀 수 있음).
- 자동 30(빌드 10, `BowlContainerView.coolDown`): 프레임 제한이 자동이고 **처음부터 제한이 없던 게임만**, 열 상태 serious 이상 → 30 + 토스트, **nominal 로 돌아오는 즉시** 해제 + 토스트. fair 는 아무것도 안 함. 화질(해상도)은 건드리지 않는다. 포켓로그는 처음부터 30 이라 이 경로를 타지 않는다.
- 기록: `PerfSession.thermalMax`(최고 단계)만. 단계별 시간·자동 조정 횟수는 없음. 진단 기록(`DiagLog`, 디버그만)에 단계가 바뀔 때 한 줄.
- `BINGSU_FAKE_HEAT=<초>`: 그 초 뒤 `coolDown(.serious)`, 두 배 뒤 `coolDown(.nominal)` 을 직접 부를 뿐 온도계·기록에는 안 들어간다.

### 구현 결과 (2026-11-20, 브랜치 `claude/web3-53-8dd602`)

커밋: 9de1568 NW.js·sandbox preload · d91f095 호환 보고서·보정 파일 · 45f7cb6 게임 화면이 보정 파일을 따름 · f11134a 발열 1·3·5 · dec3156 발열 사다리 · ceba1bc `SyrupSelfTest`·heat-lab · 06f712a 프로젝트 파일 · (이 문서·`docs/compat/README.md`).

**명세와 달라진 것과 이유**

- **NW.js 는 새 레시피를 만들지 않았다.** `.electron` 레시피에 `ElectronInfo.nw = true` 로 얹었다(같은 `bingsu-app://` 스킴·저장 폴더·CommonJS 로더를 쓰고, 다른 점은 전역 `nw`·`process.versions['node-webkit']`·`module` 없음·`electron` 없음 정도라서). 판별은 `RedBeanProbe.nwShape`: `main` 이 html 이거나, js `main` 인데 NW 전용 키(`window`·`node-remote`·`chromium-args` …)가 있고 `require('electron')` 이 없을 때. js `main` 은 백그라운드 스크립트(`backgroundScript`)로 먼저 돌리고 화면은 `Window.open('x.html')` 글자 또는 `index.html`. MV·MZ(`package.nw` 안 `www/`·`js/rpg_core.js`)는 지금처럼 GreenTea 가 먼저 가져간다.
- NW.js 의 `nw` 객체는 MV·MZ 의 `nwShim` 과 같은 `makeNwGui` 하나로 합쳤다(옵션만 다름). MV·MZ 쪽은 `nw.App` 의 모르는 이름이 함수가 아니라 `undefined` 를 돌려준다(예전 Proxy 는 무엇이든 함수라 `if (nw.App.x)` 가 참이 되던 것을 바로잡음, MV·MZ 시험 게임 타이틀까지 확인).
- `nw.App.dataPath` 는 `/userData`(= `Saves/<게임>/userData/`). 게임 폴더 쓰기는 거부(EACCES)하고 호환 보고에 `node:fs.write(게임 폴더)` 로 남긴다.
- 닫기: NW `win.on('close')` 처리기가 있으면 `close` 를 먼저 보내고 게임이 `close(true)` 를 불러야 끝난다(진짜 NW.js 와 같음). 처리기가 없으면 바로 끝.
- **sandbox 는 `sandbox: true` 를 적은 게임만.** Electron 20 부터는 기본이 sandbox 지만, 예전 판단 그대로 `nodeIntegration`·`preload` 를 쓰던 게임이 막히지 않게 명시한 경우에만 적용한다. sandbox preload 의 `require` 는 `electron`·`events`·`timers`·`url` 만, 나머지는 `require:x(sandbox)` 호환 보고.
- 보정 파일(코드 이름 "시럽", `Kitchen/Syrup.swift`): `match` 에 **`host`**(주소로 넣은 웹 게임용)를 더했다. `renderScale` 은 숫자(배율 상한 1~3) 또는 `"pixel"`(정수 배율). `hideSettings` 는 이 게임 설정과 일시정지 화면 모두에서 숨긴다. `bingsu.json` 의 `values` 는 가져올 때 앱 쪽 `bingsu.json` 으로 옮겨 둔다(16KB 까지).
- 호환 보고서는 성능 기록 파일(`Documents/Perf/<id>.json`)의 `compat` 필드. 한 번 켤 때 같은 항목은 한 번만 센다(횟수 = 그 기능을 쓰려던 실행 수). 화면의 줄은 "성능" 아래가 아니라 같은 화면의 **문제 알리기** 칸에 두었다(복사해 Q&A 에 붙이는 흐름이 거기 있어서).
- 화질 배율: 높음 = 기기 배율, 보통 = 2 상한, 낮음 = 1.5 상한. 그래서 **iPad(2배)는 보통 = 높음**이다. `devicePixelRatio` 는 이제 문서 시작에 getter 로 덮어 실행 중에도 바꿀 수 있고(`__bingsu.setRenderScale`, `resize` 이벤트를 보냄) 발열 사다리가 그것을 쓴다. 단 **`resize` 때 배율을 다시 읽는 게임만** 실행 중 바뀐다(heat-lab 은 됨). 캔버스 크기를 고정한 게임(포켓로그 1920×1080, MV·MZ 의 `Graphics` 816×624 등)은 효과가 없다.
- 도트 판정: 1.5초·8초 뒤 캔버스를 훑어 **가장 큰 캔버스**가 `image-rendering: pixelated` 일 때만 도트 게임으로 본다(작은 미리보기 캔버스 하나 때문에 게임 전체가 정수 배율이 되지 않게). 보정 파일 `"pixel"` 이 있으면 그것을 따른다.
- 발열 사다리(`Thermometer/HeatLadder.swift`): 단계는 [프레임(자동이고 처음부터 제한 없음) → 해상도(화질 자동이고 한 단계 낮출 수 있을 때)] 중 그 게임이 고를 수 있는 것만. fair 이상 1분 → 한 단계, serious 이상은 프레임 단계를 바로. **되돌림은 serious 에서 온 것도 nominal 3분 규칙**을 따른다(빌드 10 은 nominal 즉시 해제였다. 오르내림 반복을 막으려고 바꿈). 되돌릴 때 토스트는 없고, 내릴 때 토스트는 처음 한 번만: serious 로 프레임을 내렸으면 "기기가 뜨거워져 초당 30프레임으로 낮췄어요", 그 밖은 "기기가 따뜻해져 화질을 조금 낮췄어요".
- 기록: `PerfSession.thermalSeconds`(nominal·fair·serious·critical 초, 한 번에 5초까지만 셈)·`heatSteps`. 이 게임 설정 › 성능 기록에 "뜨거웠던 시간 n분"(+ "자동으로 n번 낮춤").
- `BINGSU_FAKE_HEAT` 는 `fair@5,nominal@40` 같은 순서도 받고, 가짜 값이 온도계 대신 사다리·기록에 들어간다. `BINGSU_HEAT_FAST=<배>` 로 1분·3분을 줄인다(디버그만).

**게임 하나에만 필요해 코드에 넣지 않은 것**

- 턴제 웹 게임 30프레임(§5-2): 포켓로그는 예전처럼 `Dish.knownWeb` 기본값 30 그대로. 브레이브 리그 성격의 게임은 호스트를 몰라 보정 파일을 아직 만들지 않았다. MV·MZ 턴제 게임도 게임별 보정 파일로 나중에.
- 앱에 묶은 보정 파일은 시험용 하나(`bingsu-fixture-nwjs.json`)뿐.

**확인한 것 (시뮬레이터)**

- iPhone 17 Pro: 시험용 게임 5종 모두 OK 줄만. nwjs-plain 가져오기 → 실행 → 저장 → 다시 켜서 이어하기(`runs=1` 읽음), 닫기 처리기에서 저장 뒤 끝남, 보정 파일로 가로 고정·키 줄·30프레임, 끝나면 방향 풀림. nwjs-packaged 는 `nw.pak`·`nw.exe` 가 지워지고 `package.nw` 가 풀림. sandbox preload 확인 줄 전부 OK. compat-missing 은 멈추지 않고 8개(`require:child_process`·`addon:fake`·`electron:BrowserView`·`electron:new BrowserView`·`electron:BrowserWindow(두 번째 창)`·`require:net`·`electron:desktopCapturer`·`electron:desktopCapturer.getSources()`).
- heat-lab + 가짜 발열(`fair@5,nominal@40`, 10배 빠르게): 프레임 60 → 30, 이어서 `devicePixelRatio` 3 → 2(캔버스 2112×1188 → 1408×792), nominal 뒤 해상도 → 프레임 순서로 되돌림. 토스트 한 번. 기록 `thermalSeconds=[52,37,0,0]`, `heatSteps=2`.
- 회귀 (iPhone 17 Pro): 레조넌스·포켓로그·MZ(설치돼 있던 `mz-23209317`)·MV 암호화(`mvmz-test/mv-adventure-enc`)·VX(`vx-test/hellohello`, RTP 없이 "그냥 열기") 타이틀까지.
- 자가 테스트(`BINGSU_SELFTEST=1`) iPhone 17 Pro·iPad Pro 13 (M5) 모두 전부 통과(새 `SyrupSelfTest` 58개 포함).
- iPad Pro 13 (M5): 시험용 게임 4종(nwjs-plain·nwjs-packaged·electron-preload-sandbox·compat-missing) iPhone 과 같은 결과(FAIL 없음, 이어하기 `runs=1`, compat 8개). 회귀: 운빨던전·레조넌스·포켓로그·MZ·MV 암호화·VX(RTP 없이) 타이틀까지.
- Release 컴파일(시뮬레이터) 통과.
- 시뮬레이터에서 안 본 것: 사용자 설정이 보정 파일보다 우선하는 것은 코드(`DishPrefs.effectiveInputStyle`·`FpsLimit.autoCap`·`BowlContainerView`)와 자가 테스트의 우선순위 확인까지만(화면에서 바꿔 보지는 않음). 화질 보통·낮음을 사용자가 고른 상태로 켠 heat-lab 은 보지 않았고, 같은 `setRenderScale` 경로를 발열 사다리로 확인했다.

**남은 일·실기기 확인**

- 실기기 발열 효과: 같은 게임·같은 시간을 빌드 52 와 53 으로 해 보고 "뜨거웠던 시간"을 비교(iPhone 16, 사용자).
- 실기기에서 보정 파일 가로 고정(iPhone 회전 잠금 켠 상태 포함), NW `nw.Clipboard` 쓰기(`navigator.clipboard` 권한).
- 일시정지 화면 "게임 종료"는 NW `close` 이벤트를 보내지 않고 바로 끝낸다(게임의 닫기 전 저장이 안 불림). 게임이 저장을 자주 하면 문제없지만, 닫기 전 저장만 하는 NW 게임이 나오면 "게임 종료"가 `close` 를 먼저 보내고 몇 초 기다리게 바꾼다.
- NW.js 게임이 게임 폴더에 쓰는 것은 거부(호환 보고만). 실제로 그런 게임이 나오면 `Saves` 로 돌려 쓰기를 검토.
- `localStorage`·IndexedDB 저장을 백업에 넣는 것은 빌드 54(웹 백업).
- 실행 중 해상도 변경은 `resize` 때 `devicePixelRatio` 를 다시 읽는 게임에만 듣는다. 안 읽는 게임은 다음에 켤 때 적용.
