# 게임별 보정 파일 (시럽)

작성 2026-11-20, 빌드 53. 명세는 [`docs/engines/IMPLEMENTATION-web3.md`](../engines/IMPLEMENTATION-web3.md) §4.2, 코드는 `BingsuApp/Bingsu/Kitchen/Syrup.swift`.

빙수는 게임 이름으로 코드를 나누지 않습니다. 자동 판별로 맞추지 못하는 것(가로로만 해야 하는 게임, 키 줄에 꼭 있어야 하는 키, 턴제라 30프레임이면 충분한 게임 …)은 **이 파일로** 맞춥니다. 누구나 PR 로 파일을 더할 수 있습니다.

## 어디에 두나

| 자리 | 누가 | 우선순위 |
|---|---|---|
| 이 게임 설정에서 사용자가 고른 값 | 사용자 | **가장 먼저** |
| 게임 zip 안 `bingsu.json` 의 `"values"` | 게임 개발자 (필수 아님) | 두 번째 |
| `BingsuApp/Bingsu/Resources/Compat/<아무 이름>.json` | 빙수 저장소 (PR) | 세 번째. 여러 파일이 맞으면 파일 이름 순으로 처음 맞는 것 하나만 |

- 게임 zip 의 `bingsu.json` 은 가져올 때 `values` 만 옮겨 둡니다(16KB 까지). 게임을 다시 가져오면 다시 읽습니다.
- 값이 없는 항목은 아래 단계로 넘어갑니다. 예를 들어 사용자가 프레임만 골랐다면 방향은 여전히 보정 파일을 따릅니다.

## 파일 모양

```json
{
  "about": "사람이 읽는 설명 (빙수는 읽지 않음)",
  "match": {
    "packageName": "my-game",
    "files": ["data/items.json"]
  },
  "values": {
    "orientation": "landscape",
    "fpsCap": 30,
    "keyStrip": ["Space", "KeyS", "ArrowLeft", "ArrowRight"],
    "renderScale": "pixel"
  }
}
```

파일 하나는 64KB 까지입니다. 읽지 못하는 파일, `match` 가 비는 파일, 아는 `values` 가 하나도 없는 파일은 통째로 무시하고 로그(`[Syrup] …`)에만 남깁니다.

## `match` — 이 게임인지 알아보기

적힌 규칙이 **모두** 맞아야 합니다. 하나 이상 적어야 합니다.

| 키 | 뜻 | 예 |
|---|---|---|
| `packageName` | 게임 폴더 `package.json` 의 `name` (NW.js·Electron·MV·MZ) | `"bingsu-fixture-nwjs"` |
| `title` | 빙수 목록에 보이는 게임 제목과 정확히 같음 | `"포켓몬 운빨던전"` |
| `host` | 주소로 넣은 웹 게임의 호스트. 하위 도메인도 맞음(`example.com` → `play.example.com`) | `"pokerogue.net"` |
| `files` | 게임 폴더 안에 있어야 하는 파일 (상대 경로, 10개까지) | `["www/js/plugins.js"]` |
| `hashes` | 파일 → SHA-256 (소문자 16진수 64자, 5개까지). 판이 여러 개인 게임을 가를 때만 | `{"data/System.json": "3f…"}` |

- 경로에 `..`·절대 경로·역슬래시를 쓰면 그 줄은 버립니다.
- `title` 은 사용자가 이름을 바꾸면 안 맞으니 `packageName`·`files` 를 먼저 쓰세요.
- `hashes` 는 게임을 열 때마다 파일을 읽으므로 작은 파일만 고르세요.

## `values` — 바꿀 수 있는 것

모르는 키나 값은 무시하고 로그에 남깁니다.

| 키 | 값 | 뜻 |
|---|---|---|
| `orientation` | `"landscape"` · `"portrait"` · `"auto"` | 게임 화면 방향 고정. 게임을 닫으면 풀림 |
| `inputStyle` | `"pad"` · `"pointer"` · `"both"` | 처음 조작 방식. `both` = 터치 조작에 가상 패드도 처음부터 보임 |
| `keyStrip` | `KeyboardEvent.code` 배열, 6개까지 | 키 줄에 넣을 키. 빙수가 모르는 키 이름은 뺌 |
| `fpsCap` | `30` · `60` | 프레임 제한이 "자동"일 때의 값. 턴제는 30, 액션은 60(= 제한 없음) |
| `renderScale` | `1`~`3` 숫자 또는 `"pixel"` | 숫자 = 해상도 배율 상한. `"pixel"` = 도트 게임이라 정수 배율로만 (흐려지지 않게) |
| `hideSettings` | `"inputStyle"` · `"keyStrip"` · `"pixelSharp"` · `"fps"` · `"quality"` 배열 | 이 게임 설정·일시정지 화면에서 숨길 항목 (바꾸면 게임이 망가지는 것만) |

- `renderScale` 은 사용자가 화질을 "자동"으로 둘 때만 씁니다. 화질을 직접 고르면 그 값이 이깁니다.
- 숨긴 항목은 보정 값으로 고정됩니다. 꼭 필요할 때만 쓰세요.

## 더하는 법

1. `Resources/Compat/` 에 파일 하나를 더합니다. 이름은 자유(게임 이름 영문 소문자 권장).
2. `match` 는 그 게임에만 맞도록 좁게 씁니다. 다른 게임을 잡으면 그 게임의 설정이 바뀝니다.
3. 디버그 빌드로 게임을 열면 로그에 `[Syrup] <게임 id>: orientation=… keys=… fps=… scale=…` 가 한 줄 나옵니다.

시험용 파일 `bingsu-fixture-nwjs.json` 은 `tools/compat-fixtures/nwjs-plain` 에 맞습니다(자가 테스트 `BINGSU_SELFTEST=1` 의 `[Syrup]` 줄).

## 게임이 쓰려던 기능 (호환 보고서)

보정 파일로도 안 되는 것은 빙수가 흉내 내지 못하는 기능일 때가 많습니다. 게임이 그런 기능(`require('child_process')`, `.node` 애드온, 없는 Electron·NW.js 기능, 두 번째 창 …)을 부르면 빙수는 멈추지 않고 이 게임 설정 › 문제 알리기 › **게임이 쓰려던 기능** 에 짧은 이름으로 모읍니다(게임 코드·경로·사용자 정보는 넣지 않음, 최근 100개). "복사" 단추로 Q&A 에 붙여 주시면 흉내 계층을 넓히는 데 씁니다.

| 짧은 이름 | 뜻 |
|---|---|
| `require:child_process` | Node 내장 모듈 |
| `require:파일` · `require:fs(sandbox)` | 못 찾은 게임 안 파일 · sandbox preload 에서 막힌 모듈 |
| `addon:steamworks` | `.node` 네이티브 애드온 (파일 이름만) |
| `electron:BrowserView` · `electron:BrowserWindow(두 번째 창)` | 없는 Electron 기능 · 두 번째 창 |
| `nw:Window.capturePage` | 없는 NW.js 기능 |
| `node:fs.watch` · `node:fs.write(게임 폴더)` | 없는 fs 기능 · 저장 폴더 밖에 쓰기 (거부됨) |
