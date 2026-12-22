# 시험하는 게임 목록

작성 2026-11-26. **개발용 목록**입니다 — 어떤 게임으로 무엇을 확인했고 무엇이 안 되는지 한곳에 적습니다.
사용자에게 보이는 목록은 사이트 쪽(`domino.kim/src/_data/games.json`)에 따로 있습니다. 둘은 목적이 달라 내용이 같지 않아도 됩니다.

게임 파일은 저장소에 넣지 않습니다(권리·용량, PLAN 8장). 원본은 `Games/원본/<게임>/` 에 판별로 두고 `.gitignore` 로 빠집니다. 폴더 지도는 `Games/README.md` 에 있습니다.

## RPG Maker 계열 (엔진 `BrassBowl`, 울타리 적용)

| 게임 | 엔진·Ruby | 빙수 id | 원본 | 마지막 확인 | 상태 |
|---|---|---|---|---|---|
| 포켓몬스터 어나더 레드 | RGSS XP · Essentials 21.1 · Ruby 3.1 | `pokemon-another-red` | `포켓몬 어나더 레드/PWT_250821(.zip)`, `aio.zip`, `한글 패치/` | 2026-12-01 (시뮬) | 정상. 울타리 막힘 없음. **빌드 61 제보**: 전투 중 `Audio/BGM/○○ not found.` 오류 창 — 그 사본에 곡 파일이 없는데 Deluxe Battle Kit 의 `pbResumeBattleBGM` 이 `FileTest.audio_exist?` 검사를 건너뛴다. 기기에서 못 여는 문제가 아니라(BGM 이름 131개 전부 열림, 대소문자·자모 분리·확장자·track 생략까지 통과) 게임에 파일이 없는 것. 빌드 62 부터 빙수가 소리 쪽 오류만 넘기고 알림을 띄운다 |
| 포켓몬 Z V2.18 (원본) | 옛 Essentials(v16~18) · Ruby 1.8 | `pokemon-z` | `포켓몬 Z/V2.18.zip` | 2026-11-26 (시뮬) | 정상. `RubyScriptScan` 이 3.1 → 1.8 로 내려서 돈다 |
| 포켓몬 Z V2.18 + 한글 패치 | 옛 Essentials(v16~18) + 한글 패치 · **Ruby 3.1** | `pokemon-z` | `포켓몬 Z/V2.18.zip` + 한글 패치 zip | 2026-11-27 (실기기 제보) | **빌드 54~55 새 게임 시작 시 오류**: `bingsu-sprite-guard.rb:62 SystemStackError` (`prepend` → 게임 `alias` 무한 재귀). 빌드 전 테스트에 **원본과 별도로** 포함하고 **새 게임 시작(맵 진입)**까지 확인해야 한다 |
| 포켓몬 파티! | Essentials 21.1 + 보드게임 · Ruby 3.1 | `pokemon-party` | `포켓몬 파티/20261125` (옛 판 `20261028_1`) | 2026-11-26 (시뮬) | 실행·빠른 저장·자동 저장 정상(5분 35초 59.9fps). 같은 와이파이 방 열기는 **미확인** |
| 포켓몬스터 소원의 별 | RGSS XP | `pokemon-wishing-star` (제목에 `é` 가 있으면 `pokémon-wishing-star`) | `포켓몬 소원의 별/원본` | 2026-11-26 (시뮬·고침 확인) | 빌드 46~54 에서 안 켜졌다 — 울타리가 `open`·`chdir` 을 막아 `windows_fs:1307 Errno::EACCES`. 빌드 55 고침 뒤 정상. 제목을 `Pokémon: Wishing Star` 로 바꿔 기기와 같은 id(`é`)로 재현·검증했다 |
| Pokémon Xenoverse eX | RGSS XP · Essentials (`GameData::*`) | `xenoverse-ex` | — | 2026-12-02 (기기) | 정상. **번역 기능을 이걸로 확인한다** — 긁어낸 글 13,704줄, 고유명사 3,554개. 영어 게임인데 **이탈리아어 원본 문자열이 데이터에 남아 있다**(`JamLang.present == [en, it]`) — 2단계가 빈도로만 읽을 거리를 고르면 이탈리아어를 읽는다 |
| Pokémon Xenoverse (1인용) | RGSS XP · Essentials | `xenoverse-single-player` | — | — | 성능 기록만 있다. 번역은 안 돌려 봤다 |
| 미노와 전설의 빙수 (RGSS 시험 게임) | 직접 만든 RGSS | — | `tools/review-game/rgss-game` | — | 심사용으로 만드는 중 |

## 웹·Electron 계열 (엔진 없음, 울타리 해당 없음)

| 게임 | 종류 | 빙수 id | 상태 |
|---|---|---|---|
| 포켓몬 레조넌스 | Electron | `pokemon-resonance` | 정상. 트리거를 써서 패드가 '스틱' 으로 열린다. 메가진화(R3)는 그 배치에 R3 가 없어 아직 못 쓴다 |
| 포켓로그 | 웹 (주소로 추가) | `pokerogue` | 정상. 오래 하면 발열·재시작 (빌드 53 발열 사다리) |
| 포켓본크 | 웹 (주소로 추가) | `pokebonk` | 정상. 빌드 55 부터 패드가 'Xbox 전체' 로 열린다(오른스틱 카메라) |
| 포켓몬 브레이브 리그 | 웹 (주소로 추가) | — | 발열 대상으로만 확인 |
| 포켓몬 운빨던전 1.6 | Electron (엔진 없음, 마우스) | — | **아직 안 됨**. `require`·IPC 를 화면 코드가 직접 쓴다 (PLAN 2.4b) |
| Bingsu (기본 게임) | 앱 내장 웹 | `bingsu-sample` | 정상. 빌드 55 부터 패드가 '레트로' 로 열린다 |

## 시험용 꾸러미

`tools/compat-fixtures/` 아래 — 실제 게임 없이 한 가지씩 확인하려고 만든 작은 게임들입니다.

| 폴더 | 무엇을 보나 |
|---|---|
| `nwjs-plain`, `nwjs-packaged` | NW.js 게임 (빌드 53 웹 계열 3차) |
| `electron-plain`, `electron-node`, `electron-preload`, `electron-preload-sandbox` | Electron 의 네 가지 방식 |
| `heat-lab` | 발열·프레임 사다리 |
| `touch-lab` | 터치 조작 |
| `web-store` | 웹 저장소 백업(얼음 단지) |
| `compat-missing` | 보정 파일이 없을 때의 길 |

그 밖에 `tools/rumble-lab`(진동), `tools/rgss-check`(RGSS 스크립트 훑기), `tools/review-game`(심사용 게임)이 있습니다.

## 알아 둘 것

- **세이브와 게임 판이 다르면 타이틀에서 엔진 오류로 멈춥니다.** 어나더 레드에서 한글 패치판 세이브를 둔 채 원본을 가져오니 `Script '<internal:marshal>' line 34: TypeError` 로 멈췄습니다(2026-11-26, 저장 폴더를 치우면 정상). 안내 없이 엔진 오류만 뜨는 자리라 손봐야 합니다.
- **제목에 악센트가 들어간 게임**(`Pokémon…`)은 폴더 이름도 그 글자를 받습니다. 빌드 55 이전에는 울타리가 이것을 다른 폴더로 봤습니다.
- **빌드 전 테스트 시 한글 패치판은 원본과 별도로, 새 게임 시작(맵 진입)까지 확인합니다.** 포켓몬 Z 처럼 원본(Ruby 1.8)과 한글 패치(Ruby 3.1)는 실행되는 Ruby 판과 스크립트가 다르고, `Sprite_Character#update`·`Scene_Map#update` 훅은 타이틀 화면이 아니라 맵에 들어가야 처음 호출됩니다.
- 게임을 새로 시험하면 이 표에 한 줄 더하고, 사용자에게 보여 줄 게임이면 사이트 `games.json` 도 같이 고칩니다.
