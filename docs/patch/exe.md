# 한글 패치가 `.exe` 로 올 때 (임시 기능, 2026-11-29)

## 무엇을 하는가

패치 고르기에서 `.exe` 를 고를 수 있고, **뒤에 zip 이 붙은 자동 압축 파일이면 그 zip 만 떼어 내** 평소 패치 흐름(`Topping`)으로 보낸다.
떼어 낸 zip 도 `SafeUnzip` 검사(경로 탈출·심볼릭 링크·크기·CRC32)를 똑같이 거친다. **실행은 하지 않는다.**

뒤에 zip 이 없으면 무엇인지 알려 주고 멈춘다: "7-Zip 자동 압축 파일이라 풀 수 없어요. PC 에서 적용한 뒤 게임 폴더를 압축해 가져와 주세요".
전에는 `.exe` 를 고를 수조차 없었고, 확장자를 바꿔 넣으면 "압축 파일 안에 아무것도 없어요"로 조용히 실패했다. **고친 것의 절반은 이 침묵이다.**

## 원리

zip 은 파일 끝 EOCD 에 "중앙 디렉터리가 몇 바이트째에서 시작하는지"를 적어 둔다.
앞에 실행 파일을 붙이면 그 숫자가 붙은 만큼 어긋나고, ZIPFoundation 은 이 어긋남을 보정하지 않아 **항목이 0개로 읽힌다**(파이썬 `zipfile` 은 보정한다).
중앙 디렉터리의 실제 위치는 EOCD 바로 앞이므로, **실제 위치 − 적힌 위치 = 앞에 붙은 크기**다. 그만큼 잘라 내면 평범한 zip 이 된다.
두 군데(`prefix` 자리의 `PK\x03\x04`, 중앙 디렉터리 자리의 `PK\x01\x02`)로 확인한 뒤에만 떼어 낸다. zip64 는 다루지 않는다.

## 실측 (Xenoverse 한글 패치)

| | |
|---|---|
| 파일 | `Xenoverse-Korean-Patch.exe` 3,192,832 바이트, PE32 (.NET) GUI |
| 앞에 붙은 크기 | **6,188 바이트** |
| 떼어 낸 zip | 3,186,644 바이트, 항목 33개, CRC 전부 정상 |
| 설치 프로그램이 하는 일(문자열) | 파일 복사 + `KoreanPatchBackup/<시각>/` 백업 + `RESTORE.tsv` + 바로가기(.lnk). 네트워크 호출 없음 |

## 되는 것과 안 되는 것

| 껍데기 | 안에 든 것 | 빙수 |
|---|---|---|
| 직접 만든 복사기(.NET 등), zip SFX | zip | **된다** |
| 7-Zip SFX | 7z | 안 된다 — 이름을 알려 주고 멈춘다 |
| WinRAR SFX | rar | 안 된다 (unrar 라이선스 때문에 넣고 싶지 않다) |
| NSIS / Inno Setup | 자체 포맷 | 안 된다 |

체감으로는 한국 쪽 `.exe` 패치에서 7-Zip·WinRAR 자동 압축이 더 많다. 즉 **싼 방법으로 덮이는 것은 일부**이고,
나머지를 덮으려면 해독기를 셋 들여야 한다(`SafeUnzip` 하나로 끝나던 신뢰 경계에 검증되지 않은 파서가 셋 늘어난다).
그래서 지금은 **벗기기 + 안내**까지만 한다.

## 영구 기능으로 둘지 (다음 빌드에서 결정)

- 그대로 둔다: 비용이 거의 없다(파일 하나, 읽기만). 조용한 실패가 없어지는 값은 그것만으로도 있다.
- 넓힌다: 7z(LZMA SDK, 퍼블릭 도메인)만 더하면 커버리지가 꽤 오른다. rar·NSIS·Inno 는 권하지 않는다.
- 뺀다: 패치 `.exe` 자체가 드물다면 안내 문구만 남긴다.

판단에 필요한 것은 실제 사용 빈도다. 테스터에게 `.exe` 패치를 받아 본 적이 있는지 물어보는 쪽이 코드보다 먼저다.

## 자가 시험

`BINGSU_SELFTEST=1` → `[Topping] selftest` 10번 항목: 가짜 껍데기 6,188 바이트 + zip 을 만들어 벗기기·풀기·임시 파일 지움,
그리고 Inno Setup 지문만 든 `.exe` 가 안내하고 멈추는지.

## 코드

- `BingsuApp/Bingsu/Shaver/SelfExtracting.swift` — 판별(`peek`)과 떼어 내기(`unwrap`)
- `SafeUnzip.unzip` — zip 으로 시작하지 않으면 여기서 한 번 물어본다. 그 뒤 검사는 그대로
- `GamePicker.defaultTypes` — zip + 윈도우 실행 파일
- `UnzipError.installer(_)` — 안내 문구

## 경고 문장 고침 (2026-11-29, 같은 빌드)

Xenoverse 패치를 실기기에 얹어 본 결과: **벗기기는 됐고**(폰 기록 `Toppings/xenoverse-ex/001/record.json`:
`sourceName = Xenoverse-Korean-Patch.exe`, 바꿈 1 · 추가 32 · `complete`) **한국어는 나오지 않았다.**
그 패치는 **다른 게임용**이다. 2026-11-29 에 확인한 것:

| | 패치가 기대하는 것 | 폰에 있는 게임 |
|---|---|---|
| 게임 | **Xenoverse: Per Aspera Ad Astra** (`Translation/CREDITS.txt`) | **Xenoverse eX: Ordem et Chaos** (`-main` 소스 zip) |
| 버전 | `GAME_VERSION = Version.new("1.5.5")` (패치의 `001_Settings.rb`) | `GAME_VERSION = "1.2.1"` (게임 Settings 섹션) |
| Essentials 세대 | 구형 — `MAXIMUMLEVEL`·`SHINYPOKEMONCHANCE` 전역 상수, `PScreen_*`·`PSystem_System` 섹션 | v20+ — `module Settings`, `MECHANICS_GENERATION`, `regional_dexes.txt` |
| 섹션 번호 | `109_PScreen_Pokedex` | 109번 = `Evolution` |
| 가로채려는 것 | `class Messages`, `def pbLoadRxData` | 둘 다 **없음** (429섹션 전수 검사) |
| 언어 목록 | `Language → 한국어` 선택 | `LANGUAGES = [ ]` (주석 처리, 언어 메뉴 자체가 없다) |

Ordem et Chaos 는 Per Aspera Ad Astra 의 리메이크·개선 모드이고 엔진 세대가 다르다. 파일을 옮기거나 끼워 넣어 메울 수 있는 차이가 아니다.
패치 설명서가 실행하라는 `mkxp-z-console.exe` 도 `-main` zip 에는 없다. `Translation/DLC-CONTENT-CHECK.md` 는 DLC Pass 5 까지 확인했다고 적는다.
맥에서 1.5.5 사본은 찾지 못했다(`~/Downloads`·`~/Desktop`·`~/Documents`·`~/Dev` 2단계까지).

미리 보기에 "패치 파일 33개 중 1개만 이 게임에 있어요" 경고는 떴지만, **사용자는 그게 "버전이 다르다"는 뜻인 줄 몰랐다**(2026-11-29).
숫자는 사실이고 결론이 아니었다. 그래서 두 가지를 고쳤다.

1. **뜻과 결과를 문장에 붙였다.** 예: "패치 파일 33개 중 1개만 이 게임에 있어요. 한글 패치는 보통 게임에 이미 있는 파일을 바꾸는데,
   이 패치는 거의 다 새 파일이에요 — 게임 버전이 맞지 않을 때 이렇게 되고, 적용해도 게임이 그대로일 수 있어요."
   지문·닮은 정도 경고도 같은 식으로("…패치가 만들어진 게임 버전과 이 게임이 다르다는 뜻이에요").
2. **새 경고 `Topping.unreadScriptFolder`**: 패치가 `Data/Scripts/` 에 `.rb` 를 3개 이상 넣는데 게임은 스크립트를
   `Data/Scripts.rxdata` 한 파일(섹션 5개 이상)에서 읽으면 — "패치의 스크립트가 이 게임에서는 읽히지 않아요 …
   적용해도 글이 한국어로 바뀌지 않아요". 이번 경우를 **얹기 전에** 알려 준다.
   게임 쪽에 이미 `Data/Scripts/` 폴더가 있으면(폴더로 도는 게임) 알리지 않는다.

자가 점검 11번 항목이 둘을 본다(진짜 Marshal 스크립트 파일 5섹션을 만들어서). `[Topping] selftest 46/46 OK`.

### 저장소의 과거 릴리스에도 맞는 것이 없다 (2026-11-29 확인)

`github.com/Ghasty001/Xenoverse-Ordem-et-Chaos` 의 릴리스·태그 전체와 첫 커밋까지 `Data/Scripts.rxdata` 를 받아 대조했다.

| 태그 (릴리스 이름) | 날짜 | 섹션 | GAME_VERSION | 세대 |
|---|---|---|---|---|
| `f6a7352` 첫 커밋 | 2026-01-12 | 427 | 1.1.0 | v20+ |
| `v1.1.1` (Version 1.1.1) | 2026-01-22 | 427 | 1.1.1 | v20+ |
| `v1.1.2` (Version 0.2.0) | 2026-02-07 | 427 | 1.1.2 | v20+ |
| `v1.1.3` (Version 0.2.1) | 2026-04-05 | 427 | **1.1.2** (올리는 것을 잊은 듯) | v20+ |
| `v0.2.2` (Version 0.2.2, 최신) | 2026-07-03 | 429 | 1.2.1 | v20+ |
| `main` (우리가 가진 zip) | | 429 | 1.2.1 | v20+ |
| **패치가 기대하는 것** | | | **1.5.5** | **구형** |

모든 판에서 `PScreen_*`·`PSystem_*` 섹션 0개, `class Messages` 0개, `def pbLoadRxData` 0개, 109번 섹션 = `Evolution`,
`module Settings` 사용, `LANGUAGES` 주석 처리. 즉 **이 저장소에는 구형 Essentials 판이 아예 없다** — 처음부터 리메이크다.
릴리스에는 첨부 파일이 없고 소스 스냅샷뿐이다.

패치가 필요한 1.5.5 는 원작 Per Aspera Ad Astra(WeedleTeam) 쪽이고 이 저장소에 없다.

### 코드까지 대조 (2026-11-29)

섹션 이름·버전 상수만 보지 않고, 패치의 `.rb` 13개가 쓰는 식별자를 게임의 스크립트 전문(섹션 전부를 풀어 약 5.6MB 텍스트)과 맞춰 봤다.
비교군으로 **무관한 Essentials 게임 둘**(어나더 레드, 위싱 스타)을 같이 넣어, 수치가 "Essentials 끼리 겹치는 정도"인지 가렸다.

패치가 게임에 있다고 가정하고 가로채는 이름 47개 중 **없는 것**:

| | 없는 이름 수 |
|---|---|
| 제노버스 Ordem et Chaos main (= `v0.2.2`) | **30 / 47** |
| 제노버스 1.1.1 · 첫 커밋 | **30 / 47** |
| 어나더 레드 (무관한 게임) | 33 / 47 |
| 위싱 스타 (무관한 게임) | 33 / 47 |

클래스·메서드 이름 219개 기준으로도 제노버스 43%, 무관한 게임 37% 로 거의 차이가 없다.
**즉 43% 는 "이 버전이 맞다"는 신호가 아니라 Essentials 게임끼리 공유하는 API 다.**

없는 이름이 무엇인지가 결정적이다: `PokeBattle_Pokemon`·`PokeBattle_Trainer`·`PokemonPokedex`·`PokemonPokedexScene`·
`PokemonLoad`·`PokemonLoadScene`·`PokemonScreen`·`Messages`·`pbLoadRxData`·`pbLoadMessages`·`Window_CommandPokemonWhiteArrow`.
모두 **Essentials v19 이전** 이름이다(v19·v20 에서 `PokeBattle_Pokemon`→`Pokemon`, `PokeBattle_Trainer`→`Player` 등으로 바뀌었다).
(`Array`·`Bitmap`·`Font`·`Sprite`·`frame_rate` 처럼 엔진 내장인 것은 스크립트에 정의가 없는 게 당연해서 근거로 치지 않는다.)

반대로 무관한 게임에는 없고 제노버스에만 있는 이름이 셋 있다: `NewMenu_Item`·`NewMenu_Text`·`WES_Sprite`.
그래서 **"제노버스용 패치이긴 하다, 다만 세대가 다른 제노버스"** 가 맞는 결론이다 — 아무 게임용 패치를 잘못 가져온 것이 아니다.

재현: `dump.rb`(섹션을 텍스트로) + 식별자 대조 스크립트. 세션 스크래치패드에만 두고 저장소에는 넣지 않았다.

### 패치가 맞는 원본을 찾았다 — GitLab 원작 소스 (2026-11-29)

`gitlab.com/weedleteam/Xenoverse-Source` (공개, 기본 브랜치 `main`, 태그 없음, 브랜치 `main`·`Release`·`OnlineSystem`·`pass3`).
구조가 패치가 기대하는 모양 그대로다: **`Xenoverse/Data/Scripts/` 에 `.rb` 257개**, `Game.ini` 는 `Library=RGSS102E.dll`.
`Xenoverse/Data/Scripts/001_Settings.rb` 482번째 줄 = `GAME_VERSION = Version.new("1.5.5")` — 패치가 적어 둔 것과 같다.

줄 끝(CRLF)만 맞추고 패치 파일과 한 줄씩 비교한 결과:

| 패치 파일 | 소스 | 다른 줄 |
|---|---|---|
| `001_Settings.rb` | 489줄 | **1** — `["한국어","korean.dat"],` 한 줄 추가 |
| `109_PScreen_Pokedex.rb` | 1227줄 | 3 |
| `119_PScreen_Load.rb` | 768줄 | 19 |
| `240_Misc.rb` | 1403줄 | 3 |
| `145_PSystem_System.rb` | 180줄 | **0** (바뀐 것 없는 사본) |
| `198_PokeWES.rb` | 1356줄 | **0** |

즉 이 패치는 **이 저장소의 `main`(1.5.5)에서 떠낸 것**이다. 추측이 아니라 한 줄 차이로 확인했다.

**패치의 흠 하나:** 소스 파일 이름은 `198_Pok`**`é`**`WES.rb` 인데 패치에 든 것은 `198_PokeWES.rb`(악센트 없음)다.
내용은 같으니, 얹으면 덮어쓰기가 아니라 **같은 코드가 두 벌** 생긴다. 폴더로 스크립트를 읽는 게임에서는 두 번 로드된다.

**빙수에서 돌리려면 한 가지가 더 필요하다:** 이 소스에는 `Data/Scripts.rxdata` 가 없다(폴더만 있다). 그런데 `Game.ini` 는 그 파일을 가리킨다.
원래는 RPG Maker XP 로 열어 저장하면 폴더의 `.rb` 가 `Scripts.rxdata` 로 들어가는 흐름이다.
mkxp-z(빙수 엔진)는 `Game.ini` 가 가리키는 스크립트 파일이 없으면 시작하지 못하므로,
**`.rb` 257개를 번호 순서대로 `Marshal` + `zlib` 로 묶어 `Data/Scripts.rxdata` 를 만들어 주는 단계가 필요하다**(이 세션에서 쓰던 해독의 역방향, 10줄쯤).
그 단계에서 패치의 `.rb` 로 바꿔 넣으면 한국어판이 바로 나온다.

## 소스 배포본 가져오기 (2026-11-29, 같은 빌드)

사용자가 깃랩 원작 소스를 빙수에서 받아 보니 **"지원하지 않는 게임"** 이 떴다. 코드에서 이유 둘을 확인했다.

1. `Delivery` 의 한 겹 벗기기는 맨 위에 **폴더 하나만** 있을 때 들어간다(`items.count == 1`).
   깃랩 압축의 맨 위에는 `Xenoverse` 폴더와 `CodeAndModsGuidelines.md`·`README.md` 가 함께 있어 거기서 멈춘다.
2. `Xenoverse/` 를 루트로 봤더라도 `RecipeDetector` 는 `rgss.version != nil && rgss.hasScripts` 를 함께 본다.
   소스 배포본에는 `Data/Scripts.rxdata` 가 없고 `Data/Scripts/` 에 `.rb` 257개만 있다(RPG Maker 로 열어 저장할 때 합쳐지는 파일이라 올리지 않는다).

### 고친 것

- **`BrassBowl/ScriptFolder.swift` (새 파일):** `Game.ini` 의 `Scripts=` 가 가리키는 파일이 없고 그 이름의 폴더에 `.rb` 가 있으면,
  번호 순서로 묶어 그 파일을 만든다. Marshal 4.8 `[[번호, 이름, zlib 코드], ...]` — `RubyScriptScan.decodeScripts` 의 역방향.
  애플 `.zlib` 은 헤더 없는 deflate 라 `78 9C` + deflate + adler32 로 직접 감싼다. 이름은 숫자 접두사를 뗀다(`109_PScreen_Pokedex.rb` → `PScreen_Pokedex`).
  묶으면 `Data/.bingsu-scripts` 표시를 남긴다 — 이 표시가 있을 때만 다시 묶으므로, 게임이 가져온 진짜 스크립트 파일은 건드리지 않는다.
  번호가 같고 내용까지 같은 파일이 잇달아 있으면 뒤엣것은 건너뛴다(한글 패치가 `198_PokéWES.rb` 를 악센트 빼고 또 넣는 경우).
- **`Delivery`:** 가져올 때 묶고, 맨 위가 게임이 아니면 바로 아래 폴더(8개까지) 중 게임인 것이 **하나일 때만** 그것을 루트로 쓴다.
- **`Topping`:** 패치가 `Data/Scripts/*.rb` 를 건드리면 적용·되돌리기 뒤에 다시 묶는다. 그래야 한글 패치가 실제로 먹는다.
  빙수가 묶어 주는 게임에서는 "읽히지 않는 스크립트" 경고를 내지 않는다.

### 확인

- 자가 점검 12번(`BINGSU_SELFTEST=1`): 소스 꼴 폴더를 만들어 묶고, 빙수의 읽기 코드로 왕복(섹션 수·이름·코드·한국어 글자),
  악센트 중복 한 번만, 묶은 뒤 `RecipeDetector` 가 `.mkxp` 로 보는지, 경고가 안 나는지. `[Topping] selftest 57/57 OK`.
- **진짜 소스로:** 깃랩에서 `Xenoverse/Data/Scripts` 만 받아(1.35MB) 같은 코드를 맥에서 돌렸다 → `.rb` 257개 → 섹션 257개, 1,313,384바이트.
  루비로 `Marshal.load` + `Zlib::Inflate` 해 원본 `.rb` 와 바이트 비교: **257/257 그대로**. 이름 `Settings`·`PScreen_Pokedex`·`PokéWES`·마지막 `Main`, 번호 1~257.
  (맥 `unzip` 은 `198_PokéWES.rb` 의 악센트를 깨뜨린다 — `ditto -x -k` 로 풀어야 한다.)
