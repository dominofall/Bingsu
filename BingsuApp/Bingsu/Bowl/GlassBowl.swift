import SwiftUI
import WebKit
import AVFoundation
import CryptoKit

/// 유리그릇: WKWebView 러너. Electron(로컬) 게임과 배달(웹 URL) 게임을 담는다.
struct GlassBowl: UIViewRepresentable {
    /// 게임을 일시정지 화면으로 멈춰야 할 때(전화·알람 등으로 소리가 끊김) 보낸다. 게임 화면이 받아 연다
    static let autoPause = Notification.Name("BingsuBowlAutoPause")
    /// 이어폰이 빠져 게임 소리만 껐거나 다시 켰을 때. 게임은 계속 돈다. userInfo["off"]: Bool
    static let soundOffChanged = Notification.Name("BingsuBowlSoundOff")
    /// 사용자가 화면의 알림을 눌러 소리를 다시 켜 달라고 할 때
    static let soundOnRequest = Notification.Name("BingsuBowlSoundOn")
    let dish: Dish
    let thermometer: Thermometer
    let freezer: Freezer
    /// 화질 단계. 웹뷰를 만들 때만 읽으므로 바꾸면 다음 실행부터 적용된다
    var quality: Quality = .high
    /// 웹뷰를 만들 때의 프레임 제한 (실행 중 변경은 `__bingsu.setFpsCap`)
    var fpsCap: Int? = nil
    @Binding var webView: WKWebView?
    /// 웹 게임이 다른 사이트(구글·디스코드 로그인 등)로 넘어가려 하면 여기에 담아 팝업 시트로 띄운다
    @Binding var authRequest: AuthRequest?
    /// 홈에 숨어 멈춰 둔 상태인가. 웹 프로세스가 죽어 다시 불러왔을 때 다시 멈추는 데 쓴다
    var paused = false
    /// 게임이 처음부터 다시 떴을 때 (기록·안내용)
    var onRestart: (PerfRestart.Kind) -> Void = { _ in }
    /// 게임이 스스로 끝냄 (MV·MZ 의 nw.App.quit·window.close → 일시정지 화면의 "게임 종료"와 같게)
    var onQuit: () -> Void = {}
    /// 팥빙수 게임이 정한 창 크기(레이아웃 크기, CSS 픽셀). 컨테이너가 웹뷰를 이 크기로 만들고 줄여 그린다
    var onPageSize: (CGSize) -> Void = { _ in }
    /// 팥빙수 게임의 터치 조작(빨대): 화면 pt ÷ CSS px. title 말풍선 글자를 화면에서 읽을 크기로 맞추는 데 쓴다 (명세 §4)
    var strawScale: CGFloat? = nil
    /// 가상 패드가 보이는가 (BowlScripts 의 `__bingsuPadTouch`, 7.4). 페이지를 새로 읽으면 스크립트가 처음부터라
    /// 패드를 숨긴 상태를 잊어버리므로, 페이지가 다 뜰 때마다 지금 값을 다시 알린다
    var padShown = true
    /// 주소로 넣은 게임에서 비밀번호·카드 입력란을 눌렀다: (그 입력란이 있는 실제 호스트, 종류). 빙수가 화면 위에 경고 띠를 띄운다 (보안 3차)
    var onCredentialField: (String, CredentialGuard.Kind) -> Void = { _, _ in }

    func makeCoordinator() -> Coordinator { Coordinator(dish: dish, thermometer: thermometer, freezer: freezer) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        // 사파리와 같은 사기 사이트 경고 (신고된 피싱 사이트는 열리기 전에 경고). 기본값도 켬이지만 끄지 않는다는 뜻으로 적어 둔다
        config.preferences.isFraudulentWebsiteWarningEnabled = true
        // 게임별 영구 저장소 (웹 게임 로그인·세이브 유지)
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.storeID(for: dish))

        let handler: WKURLSchemeHandler?
        let mvmz = dish.recipe == .rpgMakerMV ? dish.mvmz : nil
        let redBean = dish.isRedBean ? dish.electron : nil
        if redBean != nil {
            // 새 모양 Electron: /app 은 게임 폴더 읽기, /userData 만 저장 데이터 폴더로 쓰기. 켜기 전에 save.json 을 파일로 풀어 둔다
            IceTray.sync(dish, allowUnpack: true)
            let h = RedBeanSchemeHandler(gameRoot: dish.location, saves: freezer.directory, label: dish.id)
            config.setURLSchemeHandler(h, forURLScheme: RedBeanSchemeHandler.scheme)
            handler = h
        } else if dish.recipe == .electron {
            let h = PokemonSchemeHandler(gameRoot: dish.location)
            config.setURLSchemeHandler(h, forURLScheme: PokemonSchemeHandler.scheme)
            handler = h
        } else if dish.recipe == .rpgMakerMV {
            // RPG Maker MV·MZ: 게임 루트 읽기 + save/ 만 저장 데이터 폴더로 쓰기. 켜기 전에 save.json(iCloud·백업 되돌리기)을 파일로 풀어 둔다
            IceTray.sync(dish, allowUnpack: true)
            let h = GreenTeaSchemeHandler(gameRoot: dish.gameRoot, saves: freezer.directory, label: dish.id)
            config.setURLSchemeHandler(h, forURLScheme: GreenTeaSchemeHandler.scheme)
            handler = h
        } else { handler = nil }
        context.coordinator.handler = handler

        let ucc = config.userContentController
        let prefix = freezer.keyPrefix
        // MV·MZ 는 저장을 파일(save/ → Saves/)로 하므로 localStorage 스냅샷을 쓰지 않는다 (얼음틀이 save.json 에 묶는다)
        // 팥빙수 게임도 파일(userData/)로 저장한다. localStorage 는 게임별 웹 저장소에만 남는다 (구현 기록)
        let freezerEnabled = !dish.isRemote && dish.recipe != .rpgMakerMV && redBean == nil
        // 같은 소리를 두 번 풀지 않게 하고(중복 제거), 배경음악은 낮은 표본율로 푼다 (BowlScripts.musicDiet, 다른 소리 스크립트보다 먼저).
        // 팥빙수(Electron) 게임도 같은 병이다 — 레조넌스 실기기 29분에 전투 소리 411개 140MB 가 대부분 중복이었다
        // (Pkmn get.ogg 를 여섯 번 풀어 여섯 개가 다 살아 있었다, 2026-12-01).
        // 다만 음질은 귀에 바로 들리므로 기본값을 나눈다: 포켓로그는 '절약', 나머지는 '원음'(중복 제거만).
        if dish.knownWeb == .pokerogue || dish.recipe == .electron {
            let fallback: MusicRate = dish.knownWeb == .pokerogue ? .default : .full
            let rate = (DishPrefsStore.shared.prefs(for: dish.id).musicRate ?? fallback).rawValue
            ucc.addUserScript(WKUserScript(source: BowlScripts.musicDiet(rate: rate), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if dish.knownWeb == .pokerogue {
            // 한 번 받은 소리·그림·JSON 을 다시 받지 않게 저장해 둔다 (BowlScripts.audioCache, 이 게임 설정에서 끌 수 있음)
            let cacheOn = DishPrefsStore.shared.prefs(for: dish.id).audioCache != false
            ucc.addUserScript(WKUserScript(source: BowlScripts.audioCache(on: cacheOn), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        // Ogg Vorbis 디코더 + 폴리필 (게임 모듈보다 먼저)
        if let url = Bundle.main.url(forResource: "ogg-vorbis-decoder.min", withExtension: "js"),
           let lib = try? String(contentsOf: url, encoding: .utf8) {
            ucc.addUserScript(WKUserScript(source: lib, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            ucc.addUserScript(WKUserScript(source: BowlScripts.oggVorbisPolyfill(lib: lib), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        ucc.addUserScript(WKUserScript(source: BowlScripts.atDocumentStart(restore: freezerEnabled ? freezer.loadLocalStorage() : nil,
                                                                           keyPrefix: prefix, freezer: freezerEnabled,
                                                                           desktopSpoof: !dish.isRemote,
                                                                           renderScale: Self.renderScale(dish, quality), pixel: Self.pixelGame(dish), fpsCap: fpsCap,
                                                                           volume: BingsuApp.gameVolume, keysToDocument: mvmz != nil || redBean != nil),
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // 얼음 단지(Freezer/IceJar.swift): save.json 밖의 웹 저장소(나머지 localStorage + IndexedDB)를 담고 되돌린다.
        // 기기 안에서 도는 게임만 — 원격 웹 게임은 로그인 토큰 때문에 대상이 아니다 (PLAN 8.2).
        // MV·MZ·Electron 처럼 파일로 저장하는 게임도 IndexedDB 를 쓸 수 있어 freezerEnabled 와 따로 본다
        if !dish.isRemote {
            ucc.addUserScript(WKUserScript(source: BowlScripts.webStore(restore: IceJar.load(for: dish)?.json, keyPrefix: prefix),
                                           injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if let redBean {
            // Electron 흉내: 메인 스크립트를 먼저 돌리고 require('electron')·Node 를 준비한다 (BowlScripts.electronShim)
            ucc.addUserScript(WKUserScript(source: BowlScripts.electronShim(redBean), injectionTime: .atDocumentStart, forMainFrameOnly: true))
            // <audio> 의 ogg·일시정지·음량 (BowlScripts.mediaShim)
            ucc.addUserScript(WKUserScript(source: BowlScripts.mediaShim(volume: BingsuApp.gameVolume), injectionTime: .atDocumentStart, forMainFrameOnly: true))
            ucc.add(context.coordinator, name: "redbean")
            context.coordinator.onPageSize = onPageSize
            // 터치 조작: 손가락 → PC 마우스, :hover, title 말풍선 (BowlScripts.strawShim, 명세 IMPLEMENTATION-touch.md)
            ucc.addUserScript(WKUserScript(source: BowlScripts.strawShim(debug: DevEnv["BINGSU_TAPDEBUG"] == "1"),
                                           injectionTime: .atDocumentStart, forMainFrameOnly: true))
            ucc.add(context.coordinator, name: "straw")
            NSLog("[Bowl] straw on")
        }
        if let mvmz {
            // NW.js 흉내: 엔진이 PC 처럼 save/ 에 파일로 저장하게 (BowlScripts.nwShim)
            ucc.addUserScript(WKUserScript(source: BowlScripts.nwShim(engine: mvmz.engine), injectionTime: .atDocumentStart, forMainFrameOnly: true))
            if DishPrefsStore.shared.prefs(for: dish.id).pixelSharp != false {
                ucc.addUserScript(WKUserScript(source: BowlScripts.pixelatedCSS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            }
            if !dish.isRemote {
                ucc.addUserScript(WKUserScript(source: BowlScripts.saveCard, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            ucc.add(context.coordinator, name: "mv")
        }
        // WebKit 그림 겹침 보정: 한 캔버스를 putImageData → drawImage 로 한 프레임에 여러 번 쓰는 게임 (레조넌스 빔 두 갈래).
        // 이 게임 설정 › 호환성에서 끌 수 있다 (BowlScripts.canvasSnapshot)
        if DishPrefsStore.shared.prefs(for: dish.id).disableCanvasSnapshot != true && DevEnv["BINGSU_NO_CANVAS_SNAPSHOT"] != "1" {
            ucc.addUserScript(WKUserScript(source: BowlScripts.canvasSnapshot, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        ucc.addUserScript(WKUserScript(source: BowlScripts.sfxWatch, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // 웹 소리(Web Audio)는 WebKit 이 앱 오디오 세션과 따로 정해 무음 스위치를 따른다. 페이지의 Audio Session API 와
        // 무음 <audio> 로 "무음 모드에서도 소리 재생"(게임별 → 전역)과 같게 맞춘다 (BowlScripts.silentMode)
        ucc.addUserScript(WKUserScript(source: BowlScripts.silentMode(playInSilent: BingsuApp.playInSilent(for: dish.id)),
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        context.coordinator.onExternal = { url in DispatchQueue.main.async { authRequest = AuthRequest(url: url) } }
        context.coordinator.keyPrefix = prefix
        context.coordinator.freezerEnabled = freezerEnabled
        ucc.addUserScript(WKUserScript(source: BowlScripts.fullscreenCSS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        if DevEnv["BINGSU_KEYDEBUG"] == "1" {
            ucc.addUserScript(WKUserScript(source: "window.__bingsuKeyDebug = true;", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if DevEnv["BINGSU_TAPDEBUG"] == "1" {
            // 디버그: 탭이 페이지의 어디(CSS 픽셀)에 어떤 요소로 들어가는지 (탭 자리 확인용)
            let js = """
            (() => { const post = (m) => { try { window.webkit.messageHandlers.bowl.postMessage({ event: "tap", msg: m }); } catch (e) {} };
              const name = (t) => t && t.tagName ? t.tagName.toLowerCase() + (t.id ? "#" + t.id : "") + (typeof t.className === "string" && t.className ? "." + t.className.trim().split(/\\s+/).slice(0, 3).join(".") : "") : String(t);
              for (const ty of ["touchstart", "touchend", "pointerdown", "pointerup", "mouseover", "mousedown", "click"]) addEventListener(ty, (e) => { const p = e.touches ? (e.changedTouches[0] || {}) : e; post(ty + " t=" + Math.round(performance.now()) + " " + Math.round(p.clientX) + "," + Math.round(p.clientY) + " " + name(e.target) + " view=" + innerWidth + "x" + innerHeight); }, { capture: true, passive: true }); })();
            """
            ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if dish.knownWeb == .pokerogue {
            // 포켓로그 자체 터치 패드는 숨기고 빙수 가상 패드 입력을 그 버튼의 리스너로 넣는다
            ucc.addUserScript(WKUserScript(source: BowlScripts.pokerogueBridge, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        for name in ["freezer", "thermometer", "bowl", "rumble", "sfx", "hardkey", "gauge"] { ucc.add(context.coordinator, name: name) }
        if !dish.isRemote { ucc.add(context.coordinator, name: "webstore") }
        if dish.isRemote {
            // 게임 안의 다른 사이트 창(가짜 로그인 등)까지 보도록 하위 프레임에도 넣는다
            ucc.addUserScript(WKUserScript(source: CredentialGuard.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            ucc.add(context.coordinator, name: CredentialGuard.handler)
        }
        // 하드웨어 키보드 키 설정: 바뀐 키만 막고 빙수로 넘긴다 (Spoon/HardKeys.swift)
        ucc.addUserScript(WKUserScript(source: BowlScripts.hardKeyGuard(codes: HardKeys.shared.webCodes(for: dish)),
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // 메모리 계기 (빌드 64): 텍스처·캔버스·비트맵·그림·소리·blob 합계를 10초마다 (BowlScripts+Gauge.swift)
        ucc.addUserScript(WKUserScript(source: BowlScripts.gauge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if dish.dataPathApp == "pokemon-resonance", DevEnv["BINGSU_STYLEFLUSH"] != "0" {
            // 레조넌스 어댑터: 배틀이 끝나면 WebKit 스타일 캐시에 남은 몫(배틀당 40~57MB)을 비운다 (BowlScripts+Gauge.swift).
            // 디버그 `BINGSU_STYLEFLUSH=0` 이면 넣지 않는다 (효과 비교용)
            ucc.addUserScript(WKUserScript(source: BowlScripts.resonanceStyleFlush, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if dish.dataPathApp == "pokemon-resonance", BowlScripts.musicHandOn(dish.id), let ph = handler as? PokemonSchemeHandler {
            // 긴 곡 빙수가 틀기 (빌드 65, 기본 켬): 큰 ogg 배경음악을 웹에서 풀지 않고 빙수가 흘려 튼다 (BowlMusic.swift).
            // 소리 스크립트(Ogg 폴리필·중복 제거) 뒤에 넣어 가장 바깥에서 돈다
            let m = BowlMusic(resolve: { ph.resolve($0) })
            context.coordinator.music = m
            ucc.addScriptMessageHandler(m, contentWorld: .page, name: "music")
            ucc.addUserScript(WKUserScript(source: BowlScripts.musicHand, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            NSLog("[Bowl] music hand on")
        }
        if dish.dataPathApp == "pokemon-resonance", BowlScripts.sfxReleaseOn(dish.id), let ph = handler as? PokemonSchemeHandler {
            // 효과음 캐시 비우기 (디버그 시험): 배틀마다 새로 만드는 소리 장치가 끝날 때(dispose) 효과음 캐시를 비우게 한다.
            // 안 비우면 JIT 가 옛 장치를 잡아 합성 효과음이 배틀당 약 37개(2.8MB)씩 쌓인다. 게임 4.1.0 파일에만 맞는다
            ph.patches.append(BowlScripts.sfxReleasePatch)
            NSLog("[Bowl] sfx release on")
        }
        if dish.dataPathApp == "pokemon-resonance", BowlScripts.sheetTrimOn(dish.id) {
            // 기술 효과 그림판 자르기 (디버그 시험): 칠해진 칸만 떼어 쥐고 큰 판은 버린다 (BowlScripts+SheetTrim.swift).
            // 계기(gauge) 뒤라 잘라 낸 조각을 계기가 그대로 센다
            ucc.addUserScript(WKUserScript(source: BowlScripts.sheetTrim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            NSLog("[Bowl] sheet trim on")
        }
        if BowlScripts.textSplitOn(dish.id) {
            // 글자 나눠 그리기 (디버그 시험): 캔버스에 새 문자열을 그릴 때마다 남는 몫을 막는다 (BowlScripts+Gauge.swift)
            ucc.addUserScript(WKUserScript(source: BowlScripts.textSplit, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            NSLog("[Bowl] text split on")
        }
        // 3D 그리기 가속 (일시정지 설정, 빌드 65 부터 기본 켬): 화면 캔버스를 읽어 와 오려 다시 덮는 그리기를 3D 캔버스에서 바로 그리기로 바꾼다
        ucc.addUserScript(WKUserScript(source: BowlScripts.drawFix(on: DishPrefsStore.shared.prefs(for: dish.id).drawFix != false),
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        #if DEBUG
        // 디버그 빌드: 멈춤·다시 불러옴·메모리 측정 (Documents/Diag)
        // 팥빙수(Electron) 도 측정 스크립트를 받는다. 전에는 기록만 켰는데(빌드 53, 호환 보고서 첫 항목·발열 단계)
        // 그러면 tex·audio·stat 수치가 없어 레조넌스의 메모리 요구량을 잴 수 없었다.
        // 측정 스크립트는 맨 뒤에 넣어 앞의 셸(electronShim·mediaShim)이 바꿔 둔 것까지 감싸 본다.
        if dish.knownWeb == .pokerogue || mvmz != nil || dish.recipe == .electron, let log = DiagLog(dishID: dish.id) {
            ucc.addUserScript(WKUserScript(source: BowlScripts.diag, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            ucc.add(context.coordinator, name: "diag")
            context.coordinator.startDiag(log)
            if dish.dataPathApp == "pokemon-resonance" {
                // 레조넌스 3D 필드 측정. `BINGSU_R3D=nocover` 면 가림 처리를 건너뛰고, `direct` 면 우회 방식으로 그린다
                ucc.addUserScript(WKUserScript(source: BowlScripts.resonance3D(mode: DevEnv["BINGSU_R3D"] ?? ""),
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
                // `BINGSU_RESONANCE_WARP="9016,49,16"` 면 이어하기 위치를 그 맵·좌표로 바꿔 보여 주고, 이 판의 저장은 버린다.
                // 네 번째 값이 1 이면 파도타기 중으로 시작한다 (`"9240,8,30,1"`, 물 칸이어야 한다)
                let w = (DevEnv["BINGSU_RESONANCE_WARP"] ?? "").split(separator: ",").compactMap { Int($0) }
                if w.count == 3 || w.count == 4 {
                    ucc.addUserScript(WKUserScript(source: BowlScripts.resonanceWarp(map: w[0], x: w[1], y: w[2], surf: w.count == 4 && w[3] == 1),
                                                   injectionTime: .atDocumentStart, forMainFrameOnly: true))
                    NSLog("[Bowl] resonance warp \(w)")
                }
            }
            // `BINGSU_DRIVE=/절대/경로.js` 면 그 스크립트를 페이지가 다 읽힌 뒤 넣는다 — 오래 자동으로 놀려 메모리 증가를 재는 용도 (시뮬레이터)
            if let p = DevEnv["BINGSU_DRIVE"], let js = try? String(contentsOfFile: p, encoding: .utf8) {
                ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
                NSLog("[Bowl] drive script \(js.count) chars")
            }
        }
        #endif

        // 팥빙수 게임: 처음부터 BrowserWindow 기본 창 크기로 만든다. 크기 0 이면 첫 레이아웃 전에 도는 페이지 스크립트가
        // 기본 레이아웃 폭(980)을 innerWidth 로 읽는다 (시험 게임에서 확인)
        // 빙수가 자리를 정해 주는 고정 비율 게임(포켓로그·팥빙수)은 안전 영역을 0 으로 알린다. 아니면 웹뷰가 카메라 띠·노치 쪽에 걸칠 때
        // 페이지의 env(safe-area-inset-*) 가 그만큼 커져 게임이 스스로 또 줄어든다 (포켓로그 body 좌우 여백 → Duo 바깥 화면에서 678 중 510 만 그림)
        let frame = redBean != nil ? CGRect(x: 0, y: 0, width: 1280, height: 720) : .zero
        let wv = (dish.recipe == .electron || dish.knownWeb == .pokerogue)
            ? NoSafeAreaWebView(frame: frame, configuration: config) : WKWebView(frame: frame, configuration: config)
        if dish.isRemote { wv.customUserAgent = Self.safariUserAgent }
        // MV·MZ: 휴대폰 UA 면 MV 는 .m4a 를 찾고(PC 판엔 없는 일이 많다) 고정 갱신 간격을 버리며, MZ 는 화면 높이의 90%만 쓴다 → 데스크톱 Safari
        if mvmz != nil || redBean != nil { wv.customUserAgent = Self.desktopSafariUserAgent }
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        wv.scrollView.bounces = false
        wv.scrollView.isScrollEnabled = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.allowsBackForwardNavigationGestures = false
        wv.allowsLinkPreview = false
        #if DEBUG
        // 디버그: `BINGSU_FAKE_KILL="<초>"` 면 그 초 뒤 웹 프로세스를 죽여 꺼짐 처리(원인 어림·알림)를 본다.
        // `"<초>,w"` 면 죽이기 1초 전에 메모리 경고를 흉내 낸다 (docs/memory/PLAN.md 1장)
        if let spec = DevEnv["BINGSU_FAKE_KILL"] {
            let parts = spec.split(separator: ",")
            if let sec = parts.first.flatMap({ Double($0) }) {
                let warn = parts.dropFirst().contains("w")
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, sec - 1)) {
                    if warn { NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil) }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + sec) { [weak wv] in
                    let sel = NSSelectorFromString("_killWebContentProcess")
                    if let wv, wv.responds(to: sel) { NSLog("[Bowl] fake kill (warn=\(warn))"); wv.perform(sel) }
                    else { NSLog("[Bowl] fake kill: not available") }
                }
            }
        }
        #endif
        wv.isOpaque = false
        wv.backgroundColor = UIColor(red: 0.063, green: 0.094, blue: 0.153, alpha: 1)
        #if DEBUG
        wv.isInspectable = true
        #endif

        let start: () -> Void
        if let redBean {
            NSLog("[Bowl] recipe=electron main=\(redBean.main) entry=\(redBean.entry) input=\(redBean.inputStyle.rawValue) saves=\(dish.dataPathApp)")
            let path = redBean.entry.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
            start = { Self.loadWhenShown(wv, URLRequest(url: URL(string: "\(RedBeanSchemeHandler.origin)/app/\(path)")!)) }
        } else if dish.recipe == .electron {
            // 레조넌스는 ?mobile=0 으로 띄워 자체 터치 UI 대신 게임패드 경로를 쓰게 한다 (7.4)
            var query = dish.dataPathApp == "pokemon-resonance" ? "?mobile=0" : ""
            // 디버그: `BINGSU_RESONANCE_QUERY="sandbox&a=TYPHLOSION:60&b=LUGIA:60&ai=hard&seed=1"` 면 연습 배틀로 바로 들어간다 (재현용, Release 에선 DevEnv 가 nil)
            if !query.isEmpty, let extra = DevEnv["BINGSU_RESONANCE_QUERY"],
               extra.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "&=:,_-.".unicodeScalars.contains($0) }) {
                query += "&" + extra
                NSLog("[Bowl] resonance query=\(query)")
            }
            start = { wv.load(URLRequest(url: URL(string: "\(PokemonSchemeHandler.origin)/index.html\(query)")!)) }
        } else if let mvmz {
            NSLog("[Bowl] recipe=rpgMakerMV engine=\(mvmz.engine.rawValue) root=\(mvmz.root.isEmpty ? "." : mvmz.root) saves=\(dish.dataPathApp)")
            start = { wv.load(URLRequest(url: URL(string: "\(GreenTeaSchemeHandler.origin)/index.html")!)) }
        } else {
            let url = dish.location
            start = { wv.load(URLRequest(url: url)) }
        }
        // 기기 안 웹 게임의 "온라인 접속 허용"을 끄면 인터넷 접속(http·https·웹소켓·WebRTC)을 막은 뒤에 연다 (보안 3차)
        if !dish.isRemote && DishPrefsStore.shared.prefs(for: dish.id).allowOnline == false {
            OfflineRules.apply(to: ucc) { ok in
                if ok { start() }
                else { wv.loadHTMLString("<body style='background:#101827;color:#fff;font:17px -apple-system;padding:40px'>온라인 차단을 준비하지 못해 게임을 열지 않았어요. 이 게임 설정에서 온라인 접속 허용을 켜거나 빙수를 다시 열어 주세요.</body>", baseURL: nil) }
            }
        } else {
            start()
        }
        context.coordinator.webView = wv
        context.coordinator.music?.webView = wv
        DispatchQueue.main.async { webView = wv }
        return wv
    }

    /// 웹뷰가 화면(창)에 붙어 크기를 받은 뒤에 첫 페이지를 연다. 창에 붙기 전에 열면 첫 레이아웃 전에 도는 페이지 스크립트가
    /// 기본 레이아웃 크기(980 폭)를 innerWidth·innerHeight 로 읽는다 (팥빙수 시험 게임에서 확인). 1초가 지나면 그냥 연다
    private static func loadWhenShown(_ wv: WKWebView, _ request: URLRequest, tries: Int = 0) {
        if (wv.window != nil && wv.bounds.width > 0) || tries >= 30 {
            if tries > 0 { NSLog("[Bowl] load after \(tries) wait(s) shown=\(wv.window != nil)") }
            // 한 번 더 미뤄 웹킷이 보이는 크기를 받은 다음에 연다
            DispatchQueue.main.async { wv.load(request) }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.033) { loadWhenShown(wv, request, tries: tries + 1) }
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        #if DEBUG
        if context.coordinator.paused != paused { context.coordinator.diag?.write(paused ? "paused" : "resumed") }
        #endif
        context.coordinator.paused = paused
        context.coordinator.padShown = padShown
        context.coordinator.onRestart = onRestart
        context.coordinator.onQuit = onQuit
        context.coordinator.onCredentialField = onCredentialField
        if dish.isRedBean { context.coordinator.onPageSize = onPageSize }
        if dish.isRedBean, let k = strawScale, k > 0, abs(k - context.coordinator.strawScale) > 0.0005 {
            context.coordinator.strawScale = k
            context.coordinator.pushStrawScale(uiView)
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeAllScriptMessageHandlers()
        coordinator.music?.stopAll()
        // **치울 때 소리를 확실히 끈다.** 웹뷰가 어디선가 한 박자 더 붙들려 있으면 페이지는 계속 살아
        // 배경음악이 남는다 (사용자 2026-12-02: 일시정지 › 게임 종료 뒤 다시 들어가면 앞 브금이 남음).
        // 원인은 아직 못 잡았다 — 이건 원인을 고친 게 아니라 소리만 막는 안전장치다.
        // 페이지를 비우지는 않는다: 바로 앞에서 세이브를 떨구고 있어 끊길 수 있다
        NSLog("[Bowl] 화면 치움 — 소리 끔")
        uiView.stopLoading()
        uiView.evaluateJavaScript("window.__bingsu && __bingsu.pause()", completionHandler: nil)
        uiView.setAllMediaPlaybackSuspended(true)
    }

    /// WKWebView 기본 UA 에는 "Safari" 토큰이 없어 구글 로그인이 막힌다(disallowed_useragent). 같은 iOS 의 사파리 UA.
    static var safariUserAgent: String {
        let v = UIDevice.current.systemVersion.replacingOccurrences(of: ".", with: "_")
        let major = UIDevice.current.systemVersion.split(separator: ".").first.map(String.init) ?? "26"
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad; CPU OS \(v) like Mac OS X" : "iPhone; CPU iPhone OS \(v) like Mac OS X"
        return "Mozilla/5.0 (\(device)) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Mobile/15E148 Safari/604.1"
    }

    /// 같은 iOS 판의 Mac Safari UA (MV·MZ 가 휴대폰으로 보지 않게)
    static var desktopSafariUserAgent: String {
        let major = UIDevice.current.systemVersion.split(separator: ".").first.map(String.init) ?? "26"
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Safari/605.1.15"
    }

    static func storeID(for dish: Dish) -> UUID { WebStoreID.id(for: WebStoreID.key(for: dish)) }

    /// 기기 화면 배율 (iPhone 3, iPad 2)
    @MainActor static var deviceScale: Double {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return Double(scene?.screen.scale ?? 2)
    }

    /// 이 게임에 덮어쓸 devicePixelRatio (§5-1). 보정 파일의 배율 상한은 화질이 자동일 때만
    @MainActor static func renderScale(_ dish: Dish, _ quality: Quality) -> Double? {
        var cap: Double?
        if DishPrefsStore.shared.prefs(for: dish.id).quality == nil, case .cap(let n)? = SyrupShelf.forDish(dish).renderScale { cap = n }
        return quality.renderScale(device: deviceScale, extraCap: cap, pixel: pixelGame(dish))
    }

    /// 보정 파일이 도트 게임이라고 한 게임 (그 밖은 페이지가 캔버스를 보고 정한다)
    static func pixelGame(_ dish: Dish) -> Bool { SyrupShelf.forDish(dish).renderScale == .pixel }

    /// WebKit 을 한 번 깨운다. WebKit 은 일을 자기 큐에서 하고 메인 런루프로 끝을 알려 주는데,
    /// 이 실행에서 웹뷰를 한 번도 만들지 않았으면 그 런루프가 아직 없어 WebKit 안에서 앱이 죽는다
    /// (SIGSEGV, 빌드 53까지: 앱을 켜고 바로 "저장 데이터까지 삭제"). 웹뷰를 하나 만들었다 버리면 생긴다.
    @MainActor
    static func wakeWebKit() {
        guard !webKitAwake else { return }
        webKitAwake = true
        _ = WKWebView(frame: .zero)
    }

    @MainActor private static var webKitAwake = false

    /// 게임별 웹 저장소를 지운다. WebKit 은 이 일을 부른 스레드의 런루프로 끝을 알려 주는데,
    /// `try await WKWebsiteDataStore.remove(forIdentifier:)` 는 메인이 아닌 스레드에서 불려 그 런루프가 먼저 사라져
    /// WebKit 안에서 앱이 죽었다(저장 데이터까지 삭제). 그래서 꼭 메인 스레드에서 부르고 끝날 때까지 기다린다.
    /// 메인 런루프 자체가 없을 수도 있어(웹뷰를 한 번도 안 만든 실행) 먼저 WebKit 을 깨운다.
    @MainActor
    static func removeStore(for dish: Dish) async {
        wakeWebKit()
        let id = storeID(for: dish)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            WKWebsiteDataStore.remove(forIdentifier: id) { _ in done.resume() }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let dish: Dish
        let thermometer: Thermometer
        let freezer: Freezer
        var handler: WKURLSchemeHandler?
        var keyPrefix = ""
        var freezerEnabled = false
        var onExternal: ((URL) -> Void)?
        var onRestart: ((PerfRestart.Kind) -> Void)?
        var onQuit: (() -> Void)?
        var onPageSize: ((CGSize) -> Void)?
        var onCredentialField: ((String, CredentialGuard.Kind) -> Void)?
        private var lastCredentialAt = Date.distantPast
        /// 이번 실행에서 호환 보고서에 이미 센 이름
        private var compatSeen: Set<String> = []
        /// 스크립트에 마지막으로 알린 배율 (바뀐 때만 다시 알린다)
        var strawScale: CGFloat = 0
        private let holdHaptic = UIImpactFeedbackGenerator(style: .light)
        private var askingOpen = false
        private var declinedOpens = 0
        var paused = false
        /// 가상 패드가 보이는가 (페이지를 다 읽을 때마다 스크립트에 다시 알린다)
        var padShown = true
        /// 웹 프로세스가 죽어 우리가 reload() 한 직후: 그 새로고침은 "게임이 스스로"로 세지 않는다
        private var crashReloadPending = false
        /// 다시 불러온 페이지가 다 뜨면 멈춤 상태를 되돌린다
        private var repauseOnFinish = false
        /// 앱이 뒤에 있을 때 웹 프로세스가 죽으면 바로 다시 읽지 않고 앞으로 돌아올 때 읽는다
        private var reloadOnActive = false
        let openedAt = Date()

        weak var webView: WKWebView?
        private var observers: [NSObjectProtocol] = []
        /// 긴 곡 빙수가 틀기 (디버그 시험, BowlMusic.swift)
        var music: BowlMusic?
        /// 이어폰이 빠져 소리만 꺼 둔 상태
        private var soundOff = false
        private var lastRouteChange = Date.distantPast
        private var lastGameVolume = BingsuApp.gameVolume
        private var volumeWatch: NSKeyValueObservation?
        #if DEBUG
        private var fakeExternal: Bool?
        #endif

        init(dish: Dish, thermometer: Thermometer, freezer: Freezer) {
            self.dish = dish; self.thermometer = thermometer; self.freezer = freezer
            super.init()
            // 오디오 끊김·경로 변경을 기록하고, 끝나면 세션을 다시 켜고 게임의 멈춘 소리를 되살린다
            let nc = NotificationCenter.default
            observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                let type = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
                let reason = (n.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt) ?? 0
                let opts = AVAudioSession.InterruptionOptions(rawValue: (n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0)
                NSLog("[Bowl] audio interruption \(type == .began ? "began" : "ended") reason=\(reason) resume=\(opts.contains(.shouldResume))")
                if type == .began {
                    // 전화·알람·Siri 등: iOS 게임처럼 일시정지 화면으로 멈춘다
                    nc.post(name: GlassBowl.autoPause, object: nil, userInfo: ["why": "interruption"])
                } else if type == .ended {
                    MainActor.assumeIsolated { BingsuApp.configureAudioSession() }
                    // iOS 가 다시 틀어도 된다고 할 때만 소리를 되살린다 (일시정지 중이면 페이지가 알아서 무시)
                    if opts.contains(.shouldResume) { self?.kickAudio() }
                }
            })
            observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
                let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) ?? 0
                let outs = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue).joined(separator: ",")
                let s = AVAudioSession.sharedInstance()
                NSLog("[Bowl] audio route reason=\(reason) out=\(outs) io=\(String(format: "%.1f", s.ioBufferDuration * 1000))ms sr=\(Int(s.sampleRate))")   // 포트 종류만 (기기 이름 없음)
                // 이어폰이 빠지면 소리가 스피커로 새지 않게 소리만 끈다. 게임은 계속 돌고, 다시 꽂으면 켠다 (사용자 2026-12-20)
                if let self {
                    self.lastRouteChange = Date()
                    if self.externalOutput { self.setSoundOff(false, "device") }
                    else if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self.setSoundOff(true, "headphones") }
                }
                self?.kickAudio()
            })
            observers.append(nc.addObserver(forName: GlassBowl.soundOnRequest, object: nil, queue: .main) { [weak self] _ in
                self?.setSoundOff(false, "tap")
            })
            // 기기 음량 올리기 버튼도 "소리 켜기"로 본다. 이어폰과 스피커는 음량이 따로라 경로가 바뀔 때 값이 저절로 달라지므로 그 직후는 뺀다
            volumeWatch = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.old, .new]) { [weak self] _, c in
                guard let o = c.oldValue, let n = c.newValue, n > o else { return }
                DispatchQueue.main.async {
                    guard let self, Date().timeIntervalSince(self.lastRouteChange) > 1 else { return }
                    self.setSoundOff(false, "volume button")
                }
            }
            observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                NSLog("[Bowl] audio media services reset")
                MainActor.assumeIsolated { BingsuApp.configureAudioSession() }; self?.kickAudio()
            })
            // 다른 앱에 갔다 오면 iOS 가 백그라운드 스냅샷을 찍느라 웹뷰 크기를 잠깐 바꾼다.
            // 그 사이 게임(Phaser)이 작은 크기로 맞춰 둔 채 돌아오는 일이 있어, 돌아올 때 확대 배율과 크기를 다시 맞춘다
            // 설정이나 이 게임 설정에서 "무음 모드에서도 소리 재생"·소리 크기를 바꾸면 페이지에도 바로 적용한다
            observers.append(nc.addObserver(forName: BingsuApp.soundPrefsChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let on = BingsuApp.playInSilent(for: self.dish.id)
                    let vol = BingsuApp.gameVolume
                    if vol != self.lastGameVolume { self.lastGameVolume = vol; if vol > 0 { self.setSoundOff(false, "game volume") } }
                    let cache = DishPrefsStore.shared.prefs(for: self.dish.id).audioCache != false
                    self.webView?.evaluateJavaScript("window.__bingsuSilentMode && __bingsuSilentMode(\(on)); window.__bingsu && __bingsu.setVolume && __bingsu.setVolume(\(vol));"
                                                     + " window.__bingsuAudioCache && __bingsuAudioCache(\(cache))",
                                                     completionHandler: nil)
                }
            })
            // 다른 앱(음악 등)이 소리를 내는 동안은 게임 배경음만 끈다 (Apple 이 게임에 권하는 '보조 소리 끄기' 힌트)
            observers.append(nc.addObserver(forName: AVAudioSession.silenceSecondaryAudioHintNotification, object: nil, queue: .main) { [weak self] _ in
                self?.pushDuck()
            })
            observers.append(nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                if self.reloadOnActive, let wv = self.webView {
                    self.reloadOnActive = false
                    NSLog("[Bowl] reloading after background web process termination")
                    self.onRestart?(.crash)
                    self.crashReloadPending = true
                    self.repauseOnFinish = self.paused
                    wv.reload()
                    return
                }
                self.refit()
                self.pushDuck()
            })
        }

        func refit() {
            guard let wv = webView else { return }
            let sv = wv.scrollView
            NSLog("[Bowl] refit view=\(Int(wv.bounds.width))x\(Int(wv.bounds.height)) zoom=\(String(format: "%.2f", sv.zoomScale))")
            if abs(sv.zoomScale - 1) > 0.001 { sv.setZoomScale(1, animated: false) }
            sv.contentOffset = .zero
            wv.setNeedsLayout(); wv.layoutIfNeeded()
            let js = """
            (() => { const v = window.visualViewport; const c = document.querySelector('canvas');
              const s = innerWidth + 'x' + innerHeight + ' vv=' + (v ? v.width.toFixed(0) + 'x' + v.height.toFixed(0) + '@' + v.scale.toFixed(2) : '-') + (c ? ' canvas=' + c.clientWidth + 'x' + c.clientHeight : '');
              window.scrollTo(0, 0); window.dispatchEvent(new Event('resize')); return s; })()
            """
            wv.evaluateJavaScript(js) { r, _ in NSLog("[Bowl] refit page=\(r ?? "nil")") }
            // 레이아웃이 늦게 자리 잡는 경우를 위해 한 번 더
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak wv] in
                wv?.evaluateJavaScript("window.dispatchEvent(new Event('resize'))", completionHandler: nil)
            }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        #if DEBUG
        var diag: DiagLog?
        func startDiag(_ log: DiagLog) {
            diag = log
            let nc = NotificationCenter.default
            observers.append(nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
                self?.diag?.write("MEMORY WARNING")
            })
            observers.append(nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.diag?.write("thermal \(ProcessInfo.processInfo.thermalState.rawValue)")
            })
            for (n, label) in [(UIApplication.didEnterBackgroundNotification, "background"), (UIApplication.willEnterForegroundNotification, "foreground")] {
                observers.append(nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.diag?.write(label) })
            }
        }
        #endif

        #if DEBUG
        /// BINGSU_AUDIOTEST=headphones: 이어폰을 뺐다 꽂은 것처럼 알림을 보내고, 게임이 계속 도는지·소리 세 갈래가 꺼졌다 켜지는지 잰다
        private func testHeadphones() {
            let js = """
            const wait = (ms) => new Promise(r => setTimeout(r, ms));
            if (!window.__ht) {
              const c = new AudioContext(), an = c.createAnalyser(), o = c.createOscillator();
              const tap = c.destination; o.connect(tap); tap.connect(an); o.start();
              const n = 8000, b = new Uint8Array(44 + n * 4), v = new DataView(b.buffer), tag = (p, t) => { for (let i = 0; i < 4; i++) b[p + i] = t.charCodeAt(i); };
              tag(0, "RIFF"); v.setUint32(4, 36 + n * 4, true); tag(8, "WAVE"); tag(12, "fmt "); v.setUint32(16, 16, true); v.setUint16(20, 1, true); v.setUint16(22, 1, true);
              v.setUint32(24, 8000, true); v.setUint32(28, 8000, true); v.setUint16(32, 1, true); v.setUint16(34, 8, true); tag(36, "data"); v.setUint32(40, n * 4, true);
              for (let i = 0; i < n * 4; i++) b[44 + i] = 128 + 20 * Math.sin(i / 3);
              const a = new Audio(URL.createObjectURL(new Blob([b], { type: "audio/wav" }))); a.loop = true; await a.play().catch(() => {});
              const own = new Audio(a.src); own.loop = true; own.muted = true; await own.play().catch(() => {});
              window.__ht = { c, an, a, own };
            }
            const h = window.__ht, real = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, "muted");
            let frames = 0, go = true; const f = () => { frames++; if (go) requestAnimationFrame(f); }; requestAnimationFrame(f);
            const t0 = h.c.currentTime, a0 = h.a.currentTime; await wait(1000); go = false;
            const d = new Float32Array(h.an.fftSize); h.an.getFloatTimeDomainData(d);
            let silent = null; try { const q = document.createElement("audio"); silent = h.a.matches ? h.a.matches(":muted") : null; } catch (e) {}
            let ownMuted = null; try { ownMuted = h.own.matches(":muted"); } catch (e) {}
            return "webaudio peak=" + Math.max(...d.map(Math.abs)).toFixed(3) + " clock+" + (h.c.currentTime - t0).toFixed(1)
              + " audio muted=" + silent + " gameSees=" + h.a.muted + " playing=" + !h.a.paused + " ownMuted=" + ownMuted + " frames=" + frames;
            """
            func probe(_ label: String, then next: @escaping () -> Void) {
                webView?.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { r in
                    NSLog("[Bowl] audiotest headphones \(label): \((try? r.get()).map { "\($0)" } ?? "error \(r)")"); next()
                }
            }
            func route(_ external: Bool, _ reason: AVAudioSession.RouteChangeReason) {
                fakeExternal = external
                NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil, userInfo: [AVAudioSessionRouteChangeReasonKey: reason.rawValue])
            }
            probe("before") {
                route(false, .oldDeviceUnavailable)
                probe("unplugged") {
                    route(true, .newDeviceAvailable)
                    probe("replugged") {
                        route(false, .oldDeviceUnavailable)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                            NotificationCenter.default.post(name: GlassBowl.soundOnRequest, object: nil)
                            probe("tapped") {}
                        }
                    }
                }
            }
        }
        #endif

        /// 보조 소리 끄기 힌트를 페이지에 알린다. "무음 모드에서도 소리 재생"(다른 앱 소리를 멈추는 쪽)일 때는 끄지 않는다
        func pushDuck() {
            let hint = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
            let duck = MainActor.assumeIsolated { hint && !BingsuApp.playInSilent(for: dish.id) }
            webView?.evaluateJavaScript("window.__bingsu && __bingsu.setDuck && __bingsu.setDuck(\(duck))", completionHandler: nil)
        }

        /// 이어폰·블루투스처럼 혼자 듣는 쪽이나 바깥 기기로 소리가 나가고 있는가
        private var externalOutput: Bool {
            #if DEBUG
            if let fakeExternal { return fakeExternal }
            #endif
            let outs = AVAudioSession.sharedInstance().currentRoute.outputs
            return outs.contains { $0.portType != .builtInSpeaker && $0.portType != .builtInReceiver }
        }

        /// 게임은 그대로 두고 소리만 끄거나 켠다
        private func setSoundOff(_ off: Bool, _ why: String) {
            guard soundOff != off else { return }
            soundOff = off
            NSLog("[Bowl] sound \(off ? "off" : "on") (\(why))")
            pushMuted()
            NotificationCenter.default.post(name: BowlMusic.muteNote, object: nil, userInfo: ["muted": off])
            NotificationCenter.default.post(name: GlassBowl.soundOffChanged, object: nil, userInfo: ["off": off])
        }

        private func pushMuted() {
            webView?.evaluateJavaScript("window.__bingsu && __bingsu.setMuted && __bingsu.setMuted(\(soundOff))", completionHandler: nil)
        }

        private func kickAudio() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.webView?.evaluateJavaScript("window.__bingsu && __bingsu.kickAudio && __bingsu.kickAudio()", completionHandler: nil)
            }
        }

        /// 빙수 주입 스크립트(BowlScripts)가 보내는 사건 이름. 릴리스 로그에는 이것만 적는다
        static let bowlEvents: Set<String> = ["audio", "compat", "dpr", "error", "fps", "key", "mv", "ogg", "pad", "prkey", "ready", "redbean", "sfxdbg", "stall", "straw"]

        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
            // 비밀번호·카드 입력란 경고: 하위 프레임에서 온 것도 받는다. 호스트는 페이지가 보낸 값이 아니라 웹킷이 아는 그 프레임의 출처
            if message.name == CredentialGuard.handler {
                guard dish.isRemote, let d = message.body as? [String: Any], let raw = d["kind"] as? String,
                      let kind = CredentialGuard.Kind(rawValue: raw), Date().timeIntervalSince(lastCredentialAt) > 2 else { return }
                lastCredentialAt = Date()
                let host = message.frameInfo.securityOrigin.host
                NSLog("[Bowl] credential field %@ main=%d", raw, message.frameInfo.isMainFrame ? 1 : 0)
                onCredentialField?(host.isEmpty ? "알 수 없는 사이트" : host, kind)
                return
            }
            // 게임 본 화면에서 온 것만 받는다 (광고·임베드 같은 다른 프레임은 무시)
            guard message.frameInfo.isMainFrame else { return }
            switch message.name {
            case "freezer":
                // 웹 쪽에서 온 값은 신뢰하지 않는다: 원격 게임이면 무시, 키 형식·값 타입·총 크기 검증
                guard freezerEnabled, let body = message.body as? [String: Any],
                      let at = (body["at"] as? NSNumber)?.doubleValue, at.isFinite, at > 0, at < 1e15,
                      let dict = body["data"] as? [String: String], !dict.isEmpty else { return }
                // 게임이 켜진 뒤 설정에서 되돌리기·가져오기를 했으면, 이 화면의 스냅샷으로 덮어쓰지 않는다
                guard !Freezer.wasReplaced(dish.dataPathApp, since: openedAt) else { return }
                var total = 0
                for (k, v) in dict {
                    guard freezer.isValidKey(k) else {
                        NSLog("[Bowl] freezer: rejected key \(k.prefix(40))"); return
                    }
                    total += k.utf8.count + v.utf8.count
                    if total > Freezer.maxBytes { NSLog("[Bowl] freezer: snapshot too large"); return }
                }
                // 파일에 쓴 뒤에만 표식을 같은 시각으로 맞춘다 (다르면 다음 실행 때 파일을 복원)
                if freezer.saveLocalStorage(dict, savedAt: at) {
                    let v = String(Int64(at.rounded()))
                    message.webView?.evaluateJavaScript("try { localStorage.setItem('\(Freezer.markerKey)', '\(v)') } catch (e) {}", completionHandler: nil)
                }
            case "webstore":
                // 얼음 단지: save.json 밖의 웹 저장소. 원격 게임이면 안 받고, 형식·크기는 IceJar 가 본다
                guard !dish.isRemote, let body = message.body as? [String: Any],
                      let at = IceJar.save(body, for: dish) else { return }
                // 파일에 쓴 뒤에만 표식을 맞춘다 (다르면 다음 실행 때 파일을 되돌린다)
                let v = String(Int64(at))
                message.webView?.evaluateJavaScript("try { localStorage.setItem('\(IceJar.markerKey)', '\(v)') } catch (e) {}",
                                                    completionHandler: nil)
            case "rumble":
                // 게임(신뢰하지 않음)이 요청한 진동: 숫자만 받고 범위를 자른다
                guard let d = message.body as? [String: Any],
                      let ms = (d["duration"] as? NSNumber)?.doubleValue, ms.isFinite,
                      let strong = (d["strong"] as? NSNumber)?.floatValue, strong.isFinite,
                      let weak = (d["weak"] as? NSNumber)?.floatValue, weak.isFinite else { return }
                #if DEBUG
                NSLog("[Bowl] rumble \(Int(ms))ms strong=\(strong)")
                #endif
                Task { @MainActor in
                    Rumble.shared.play(strong: min(max(strong, 0), 1), weak: min(max(weak, 0), 1), duration: min(max(ms, 0), 5000) / 1000)
                }
            case "sfx":
                // 게임(신뢰하지 않음)이 재생한 효과음 파일 이름 → 게임별 진동표
                guard let d = message.body as? [String: Any] else { return }
                // RPG Maker MV·MZ 화면 흔들림 (Game_Screen.prototype.startShake 훅): 숫자만 받는다
                if let power = (d["shake"] as? NSNumber)?.doubleValue, let frames = (d["frames"] as? NSNumber)?.doubleValue,
                   power.isFinite, frames.isFinite {
                    Task { @MainActor in
                        guard RumbleSet.forDish(dish).shake,
                              let p = RumbleSet.shakePattern(power: Int(min(max(power, 0), 9)), frames: Int(min(max(frames, 0), 600))) else { return }
                        let ok = Rumble.shared.play(p, from: .shake)
                        if DevEnv["BINGSU_KEYDEBUG"] == "1" { NSLog("[Bowl] shake power=\(power) frames=\(frames) \(ok ? "-> rumble" : "(겹침으로 건너뜀)")") }
                    }
                    return
                }
                guard let raw = d["name"] as? String, raw.count <= 80 else { return }
                let name = raw.lowercased()
                Task { @MainActor in
                    if let hit = RumbleSet.forDish(dish).match(name) {
                        let ok = Rumble.shared.play(hit, from: .sfx)
                        if DevEnv["BINGSU_KEYDEBUG"] == "1" { NSLog("[Bowl] sfx \(name) \(ok ? "-> rumble" : "(겹침으로 건너뜀)")") }
                    } else if DevEnv["BINGSU_KEYDEBUG"] == "1" { NSLog("[Bowl] sfx \(name)") }
                }
            case "thermometer":
                // 게임(신뢰하지 않음)이 보낸 수치: 숫자만 받고 범위 검증
                if let d = message.body as? [String: Any],
                   let fps = (d["fps"] as? NSNumber)?.doubleValue, fps.isFinite, fps >= 0, fps <= 500,
                   let p95 = (d["p95"] as? NSNumber)?.doubleValue, p95.isFinite, p95 >= 0, p95 <= 60_000,
                   let st = (d["stutters"] as? NSNumber)?.intValue, st >= 0, st <= 1000 {
                    let audio = Thermometer.AudioStat(d["audio"])
                    Task { @MainActor in self.thermometer.ingest(fps: fps, p95: p95, stutters: st, audio: audio) }
                }
            case "gauge":
                // 메모리 계기 (빌드 64): 게임이 보낸 값이라 Gauge 가 범위를 검증한다
                if let g = Thermometer.Gauge(message.body) {
                    Task { @MainActor in self.thermometer.ingestGauge(g) }
                    #if DEBUG
                    diag?.write("gauge " + g.line)
                    #endif
                }
            case "bowl":
                if let d = message.body as? [String: Any] {
                    // 게임이 보낸 문자열이라 길이를 자르고, 릴리스에서는 빙수 스크립트가 보내는 사건 이름만 남긴다
                    func clip(_ v: Any?, _ n: Int) -> String { String(String(describing: v ?? "").prefix(n)) }
                    // 진단 정보: 페이지 오류를 몇 개만 남긴다 (ReceiptDesk 가 길이 자르기·같은 오류 묶기·경로 지우기)
                    if (d["event"] as? String) == "error" {
                        let id = dish.id, msg = clip(d["msg"], 1200), src = d["src"].map { clip($0, 200) }
                        Task { @MainActor in ReceiptDesk.shared.noteError(dishID: id, kind: .web, message: msg, source: src) }
                    }
                    // 호환 보고서 (§4.1): 짧은 이름으로 바꾸고, 한 번 켤 때 이름마다 한 번만 센다
                    if (d["event"] as? String) == "compat", !dish.isRemote, let key = CompatReport.key(clip(d["msg"], 200)),
                       compatSeen.count < 200, compatSeen.insert(key).inserted {
                        let id = dish.id, title = dish.title
                        Task { @MainActor in PerfLogStore.shared.noteCompat(key, id: id, title: title) }
                        NSLog("[Bowl] compat key %@", key)
                        #if DEBUG
                        diag?.write("compat " + key)
                        #endif
                    }
                    #if DEBUG
                    NSLog("[Bowl] %@ %@ %@", clip(d["event"], 40), clip(d["msg"], 300), clip(d["src"], 120))
                    #else
                    let ev = d["event"] as? String ?? ""
                    NSLog("[Bowl] %@", Self.bowlEvents.contains(ev) ? ev : "other")
                    #endif
                    // 디버그: 소리·수명 시험 (BINGSU_AUDIOTEST=interrupt|headphones|duck). 실제 알림 대신 같은 이름의 알림을 보낸다
                    if (d["event"] as? String) == "ready", let t = DevEnv["BINGSU_AUDIOTEST"] {
                        let nc = NotificationCenter.default
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                            NSLog("[Bowl] audiotest \(t)")
                            switch t {
                            case "interrupt":
                                nc.post(name: AVAudioSession.interruptionNotification, object: nil,
                                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
                            #if DEBUG
                            case "headphones":
                                self?.testHeadphones()
                            #endif
                            case "duck":
                                // 10초짜리 되풀이 소리(배경음 모양)와 1초 소리(효과음 모양)를 틀고 줄이기를 켠다
                                let js = """
                                const c = new AudioContext(); const mk = (sec) => { const b = c.createBuffer(1, c.sampleRate * sec, c.sampleRate);
                                  const d = b.getChannelData(0); for (let i = 0; i < d.length; i++) d[i] = Math.sin(i / 20) * 0.01; return b; };
                                const m = c.createBufferSource(); m.buffer = mk(10); m.loop = true; m.connect(c.destination); m.start();
                                const e = c.createBufferSource(); e.buffer = mk(1); e.connect(c.destination); e.start();
                                __bingsu.setDuck(true);
                                await new Promise(r => setTimeout(r, 800));
                                const g = m.__bDuck ? m.__bDuck.gain.value.toFixed(2) : "none";
                                __bingsu.setDuck(false);
                                await new Promise(r => setTimeout(r, 800));
                                const g2 = m.__bDuck ? m.__bDuck.gain.value.toFixed(2) : "none";
                                return "music=" + g + "->" + g2 + " sfx=" + (e.__bDuck ? "ducked" : "direct");
                                """
                                self?.webView?.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { r in
                                    NSLog("[Bowl] audiotest duck \((try? r.get()).map { "\($0)" } ?? "error \(r)")")
                                }
                            case "vibrate":
                                self?.webView?.evaluateJavaScript("navigator.vibrate([120, 80, 200])", completionHandler: nil)
                            default: break
                            }
                        }
                    }
                    // 디버그 자가 테스트: 냉동실 경로 검증 (BINGSU_SELFTEST=1)
                    if (d["event"] as? String) == "ready", DevEnv["BINGSU_SELFTEST"] == "1" {
                        // 덮어쓰기 전에 복원 결과를 먼저 남긴다: 접두사 키 개수와 직전 실행이 남긴 자가 테스트 값
                        let p = keyPrefix
                        let probe = "(() => { const ks = Object.keys(localStorage).filter(k => k.startsWith('\(p)')); "
                            + "const prev = localStorage.getItem('\(p)bingsu-selftest'); "
                            + "localStorage.setItem('\(p)bingsu-selftest', String(Date.now())); __bingsu.flush(); "
                            + "return 'keys=' + ks.length + ' selftest=' + prev; })()"
                        message.webView?.evaluateJavaScript(probe) { r, _ in NSLog("[Bowl] selftest \(r ?? "nil")") }
                        // 온라인 차단(보안 3차): 기기 안 게임에서 http·웹소켓·WebRTC 가 실제로 막히는지 (온라인 허용을 끈 게임만)
                        if !dish.isRemote && DishPrefsStore.shared.prefs(for: dish.id).allowOnline == false {
                            let net = """
                            return await (async () => { const r = [];
                              try { await fetch('https://example.com/', { mode: 'no-cors' }); r.push('fetch=open'); } catch (e) { r.push('fetch=blocked'); }
                              r.push(await new Promise(res => { try { const w = new WebSocket('wss://echo.websocket.org'); w.onopen = () => res('ws=open'); w.onerror = () => res('ws=blocked'); setTimeout(() => res('ws=timeout'), 4000); } catch (e) { res('ws=blocked'); } }));
                              r.push('rtc=' + (typeof RTCPeerConnection === 'undefined' ? 'gone' : 'present'));
                              return 'offline ' + r.join(' '); })()
                            """
                            message.webView?.callAsyncJavaScript(net, arguments: [:], in: nil, in: .page) { res in
                                if case .success(let v) = res { NSLog("[Bowl] selftest \(v)") } else { NSLog("[Bowl] selftest offline error") }
                            }
                        }
                        // MV·MZ: 웹뷰 안에서 save/ 밖 쓰기가 실제로 거부되는지 (모두 EACCES·ENOENT 로 던져야 통과)
                        if dish.recipe == .rpgMakerMV {
                            let mvProbe = "(() => { const fs = require('fs'); const bad = []; "
                                + "const tries = [['w','/index.html'],['w','/data/System.json'],['w','/save/../js/main.js'],['w','/save/notes.txt'],"
                                + "['w','/SAVE/x/file1.rpgsave'],['m','/img'],['u','/js/main.js'],['r','/save/../data/System.json']]; "
                                + "for (const [op, p] of tries) { try { if (op === 'w') fs.writeFileSync(p, 'x'); else if (op === 'm') fs.mkdirSync(p + '/new'); "
                                + "else if (op === 'u') fs.unlinkSync(p); else fs.renameSync('/save/file1.rmmzsave', p); bad.push(op + ' ' + p); } catch (e) {} } "
                                + "const ok = fs.existsSync('/data/System.json') && fs.existsSync('/DATA/system.json'); "
                                + "return 'mv write guard ' + (bad.length === 0 && ok ? 'OK' : 'FAIL') + ' tried=' + tries.length + ' leaked=' + JSON.stringify(bad) + ' ci=' + ok; })()"
                            message.webView?.evaluateJavaScript(mvProbe) { r, e in NSLog("[Bowl] selftest \(r ?? e.map { "\($0)" } ?? "nil")") }
                        }
                    }
                }
            case "hardkey":
                // 주입 스크립트가 막은 하드웨어 키. 페이지가 마음대로 보낼 수도 있으니 표에 있는 키만 받는다
                guard let d = message.body as? [String: Any], let code = d["code"] as? String, code.count <= 20,
                      KeyCatalog.isKnown(code), let down = d["down"] as? Bool else { return }
                Task { @MainActor in HardKeys.shared.webKey(code, down: down) }
            case "mv":
                // NW.js 흉내(신뢰하지 않음)가 보낸 요청: 종료와 외부 링크(http·https 만, 사파리로)
                guard dish.recipe == .rpgMakerMV, let d = message.body as? [String: Any], let op = d["op"] as? String else { return }
                if op == "card" {
                    // 세이브 카드 (빌드 49): 게임 저장 순간의 맵 이름·플레이 시간·캐릭터·맵 화면
                    guard !dish.isRemote else { return }
                    let dish = dish
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3) { SaveCard.receiveWeb(d, dish) }
                } else if op == "quit" {
                    NSLog("[Bowl] mv quit requested")
                    onQuit?()
                } else if op == "open", let raw = d["url"] as? String, raw.count <= 2000, let url = URL(string: raw), ExternalLink.isWeb(url) {
                    askToOpen(url, from: message.webView)
                }
            case "redbean":
                // Electron 흉내(신뢰하지 않음)가 보낸 요청: 종료, 외부 링크(http·https 만, 묻고 사파리로), 창 크기
                guard dish.isRedBean, let d = message.body as? [String: Any], let op = d["op"] as? String else { return }
                switch op {
                case "quit":
                    NSLog("[Bowl] redbean quit requested")
                    onQuit?()
                case "open":
                    if let raw = d["url"] as? String, raw.count <= 2000, let url = URL(string: raw), ExternalLink.isWeb(url) { askToOpen(url, from: message.webView) }
                case "window":
                    guard let w = (d["w"] as? NSNumber)?.doubleValue, let h = (d["h"] as? NSNumber)?.doubleValue,
                          w.isFinite, h.isFinite, (100...8000).contains(w), (100...8000).contains(h) else { return }
                    NSLog("[Bowl] redbean window \(Int(w))x\(Int(h))")
                    onPageSize?(CGSize(width: w.rounded(), height: h.rounded()))
                default: break
                }
            case "straw":
                // 빨대 스크립트(신뢰하지 않음)의 알림: 가리키기가 된 순간 약한 진동 한 번 (패드 진동 설정을 따른다)
                guard dish.isRedBean, let d = message.body as? [String: Any], (d["op"] as? String) == "hold" else { return }
                Task { @MainActor in
                    if DishPrefsStore.shared.effectivePad(for: self.dish.id).haptics { self.holdHaptic.impactOccurred(intensity: 0.5) }
                }
            #if DEBUG
            case "diag":
                if let s = message.body as? String { diag?.write(String(s.prefix(600))) }
            #endif
            default: break
            }
        }

        // 외부 링크는 Safari 로, 게임은 그대로 유지
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { return decisionHandler(.allow) }
            // 게임이 스스로 새로고침 (location.reload): 기록만 하고 그대로 둔다
            if action.navigationType == .reload, action.targetFrame?.isMainFrame ?? true {
                if crashReloadPending { crashReloadPending = false }
                else {
                    NSLog("[Bowl] game reloaded itself"); onRestart?(.gameReload); repauseOnFinish = paused
                    #if DEBUG
                    diag?.write("GAME RELOADED ITSELF")
                    #endif
                }
            }
            if dish.isRedBean {
                // 게임 출처만. 누른 링크(http·https)는 묻고 사파리로 (shell.openExternal 도 같은 길), 하위 프레임의 about:blank 는 둔다
                if url.scheme == RedBeanSchemeHandler.scheme { return decisionHandler(.allow) }
                if url.scheme == "about", !(action.targetFrame?.isMainFrame ?? true) { return decisionHandler(.allow) }
                if action.navigationType == .linkActivated, ExternalLink.isWeb(url) { askToOpen(url, from: webView) }
                return decisionHandler(.cancel)
            }
            if dish.recipe == .electron {
                return decisionHandler(url.scheme == PokemonSchemeHandler.scheme ? .allow : .cancel)
            }
            if dish.recipe == .rpgMakerMV {
                // 게임 출처만. 누른 링크(http·https)는 사파리로, 하위 프레임의 about:blank 는 둔다
                if url.scheme == GreenTeaSchemeHandler.scheme { return decisionHandler(.allow) }
                if url.scheme == "about", !(action.targetFrame?.isMainFrame ?? true) { return decisionHandler(.allow) }
                if action.navigationType == .linkActivated, ["http", "https"].contains(url.scheme ?? "") { UIApplication.shared.open(url) }
                return decisionHandler(.cancel)
            }
            // 주소로 넣은 웹 게임: 웹 주소만 연다. tel:·facetime:·sms:·itms-apps:·다른 앱 스킴은 화면 어디를 눌러도(제스처) 시스템 창이나
            // 다른 앱으로 넘어갈 수 있어 주 프레임·하위 프레임 모두 막는다 (docs/security/web-games.md F)
            if !ExternalLink.isPageScheme(url) {
                NSLog("[Bowl] blocked non-web scheme %@", String((url.scheme ?? "?").prefix(20)))
                return decisionHandler(.cancel)
            }
            // 다른 사이트로의 이동: 링크 클릭은 사파리로, 로그인 리다이렉트는 팝업 시트로, 그 밖에 게임이 스스로 옮기는 것은 물어본다
            if action.targetFrame?.isMainFrame ?? true {
                switch ExternalLink.route(url, gameHost: dish.location.host, clicked: action.navigationType == .linkActivated) {
                case .stay: break
                case .safari: UIApplication.shared.open(url); return decisionHandler(.cancel)
                case .loginSheet: onExternal?(url); return decisionHandler(.cancel)
                case .ask: askToOpen(url, from: webView); return decisionHandler(.cancel)
                }
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, ExternalLink.isWeb(url) { UIApplication.shared.open(url) }
            return nil
        }

        /// 팥빙수 게임의 alert·confirm (Electron dialog.showMessageBox 도 이 길). 다른 게임은 지금처럼 아무것도 띄우지 않는다
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping () -> Void) {
            guard dish.isRedBean, frame.isMainFrame, var top = webView.window?.rootViewController else { return completionHandler() }
            while let next = top.presentedViewController { top = next }
            let alert = UIAlertController(title: nil, message: String(message.prefix(1000)), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "확인", style: .default) { _ in completionHandler() })
            top.present(alert, animated: true)
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (Bool) -> Void) {
            guard dish.isRedBean, frame.isMainFrame, var top = webView.window?.rootViewController else { return completionHandler(false) }
            while let next = top.presentedViewController { top = next }
            let alert = UIAlertController(title: nil, message: String(message.prefix(1000)), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "확인", style: .default) { _ in completionHandler(true) })
            top.present(alert, animated: true)
        }

        // MARK: 카메라·마이크·모션 (보안 3차): 게임 개발자는 쓸 수 있지만, 플레이어가 허락한 때만

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                     type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            let kinds: [MediaConsent.Kind]
            switch type {
            case .camera: kinds = [.camera]
            case .microphone: kinds = [.microphone]
            case .cameraAndMicrophone: kinds = [.camera, .microphone]
            @unknown default: return decisionHandler(.deny)
            }
            askMedia(kinds, origin: origin, from: webView, decisionHandler)
        }

        func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            askMedia([.motion], origin: origin, from: webView, decisionHandler)
        }

        private var askingMedia = false
        private func askMedia(_ kinds: [MediaConsent.Kind], origin: WKSecurityOrigin, from webView: WKWebView,
                              _ decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            MainActor.assumeIsolated {
                let own = MediaConsent.isGameOrigin(origin, dish: dish)
                // 게임 자신의 주소에서 온 요청은 전에 고른 답을 따른다. 하나라도 거부했으면 거부, 모두 허용했으면 허용
                if own {
                    let saved = kinds.map { DishPrefsStore.shared.prefs(for: dish.id).media?[$0.rawValue] }
                    if saved.contains(false) { NSLog("[Bowl] media denied (saved)"); return decisionHandler(.deny) }
                    if saved.allSatisfy({ $0 == true }) { return decisionHandler(.grant) }
                }
                guard !askingMedia, var top = webView.window?.rootViewController else { return decisionHandler(.deny) }
                while let next = top.presentedViewController { top = next }
                askingMedia = true
                let what = kinds.map(\.label).joined(separator: "와 ")
                let who = own ? dish.title : (origin.host.isEmpty ? "알 수 없는 사이트" : origin.host)
                let detail = own ? MediaConsent.originText(origin, dish: dish) : "게임 안에 들어 있는 다른 사이트예요."
                let alert = UIAlertController(title: "\(what) 사용을 허락할까요?",
                                              message: "\(who)\n\(detail)\n허락하지 않으면 게임에 넘겨주지 않아요." + (own ? " 이 게임 설정에서 바꿀 수 있어요." : ""),
                                              preferredStyle: .alert)
                let id = dish.id
                let answer: (Bool) -> Void = { [weak self] ok in
                    self?.askingMedia = false
                    if own { DishPrefsStore.shared.update(id) { p in var m = p.media ?? [:]; for k in kinds { m[k.rawValue] = ok }; p.media = m } }
                    NSLog("[Bowl] media %@ %@", kinds.map(\.rawValue).joined(separator: "+"), ok ? "granted" : "denied")
                    decisionHandler(ok ? .grant : .deny)
                }
                alert.addAction(UIAlertAction(title: "허용 안 함", style: .cancel) { _ in answer(false) })
                alert.addAction(UIAlertAction(title: "허용", style: .default) { _ in answer(true) })
                top.present(alert, animated: true)
            }
        }

        /// 게임이 사용자의 손길 없이 연 외부 주소는 실제 주소를 보여 주고 묻는다. 떠 있는 동안 온 요청과 두 번 거절한 뒤의 요청은 버린다
        private func askToOpen(_ url: URL, from webView: WKWebView?) {
            guard !askingOpen, declinedOpens < 2, var top = webView?.window?.rootViewController else { return }
            while let next = top.presentedViewController { top = next }
            askingOpen = true
            let alert = UIAlertController(title: "사파리에서 열까요?", message: url.host ?? url.absoluteString, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { [weak self] _ in self?.askingOpen = false; self?.declinedOpens += 1 })
            alert.addAction(UIAlertAction(title: "열기", style: .default) { [weak self] _ in self?.askingOpen = false; UIApplication.shared.open(url) })
            top.present(alert, animated: true)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            NSLog("[Bowl] navigation failed: \(error.localizedDescription)")
        }
        /// 웹 콘텐츠 프로세스가 죽음: 대개 iOS 가 메모리 부족으로 정리한 것(게임 중 갑자기 처음 화면으로 돌아가는 원인).
        /// 앱에서 막을 수는 없고, 기록을 남기고 안내한 뒤 다시 불러온다. 죽은 뒤라 마지막 저장 이후(로컬 게임은 최대 5초)는 잃는다.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            // 앱이 뒤에 있을 때 다시 읽으면 뒤에서 메모리를 또 써 다시 정리되기 쉽다. 앞으로 돌아올 때 읽는다
            if UIApplication.shared.applicationState == .background {
                NSLog("[Bowl] web content process terminated in background — reload on return")
                #if DEBUG
                diag?.write("WEB PROCESS KILLED in background (reload on return)")
                #endif
                reloadOnActive = true
                return
            }
            NSLog("[Bowl] web content process terminated (memory?) — reloading")
            #if DEBUG
            diag?.write("WEB PROCESS KILLED (reload)")
            #endif
            onRestart?(.crash)
            crashReloadPending = true
            repauseOnFinish = paused
            webView.reload()
        }

        @MainActor func pushStrawScale(_ webView: WKWebView) {
            guard strawScale > 0 else { return }
            webView.evaluateJavaScript(String(format: "window.__bingsuStraw&&__bingsuStraw.setScale(%.4f)", strawScale), completionHandler: nil)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            if soundOff { pushMuted() }   // 페이지를 새로 읽어도 소리는 꺼진 채로
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            #if DEBUG
            diag?.write("page loaded")
            #endif
            crashReloadPending = false
            // 페이지를 새로 읽으면 스크립트가 처음부터라 배율과 패드 보임을 다시 알린다.
            // 패드 보임은 기본값이 "보임"이라, 숨긴 채로 열거나 게임이 스스로 새로고침하면 탭이 계속 막힌다 (빌드 56)
            webView.evaluateJavaScript("window.__bingsuPadTouch && __bingsuPadTouch(\(padShown))", completionHandler: nil)
            if dish.isRedBean { MainActor.assumeIsolated { pushStrawScale(webView) } }
            pushDuck()
            if soundOff { pushMuted() }
            guard repauseOnFinish else { return }
            repauseOnFinish = false
            if paused { webView.evaluateJavaScript("window.__bingsu && __bingsu.pause()", completionHandler: nil) }
        }
    }
}

/// 게임 밖 주소를 어디서 열지 정한다. 로그인 시트는 앱 화면처럼 보이므로 실제 로그인 업체와 이 게임 사이트의 하위 주소만 연다.
enum ExternalLink {
    enum Route: Equatable { case stay, safari, loginSheet, ask }

    /// 외부 로그인에 쓰는 업체의 로그인 주소 (정확히 같은 호스트만)
    static let loginHosts: Set<String> = ["accounts.google.com", "discord.com", "appleid.apple.com", "login.microsoftonline.com",
                                          "login.live.com", "github.com", "www.facebook.com"]

    static func isWeb(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased() ?? "") }

    /// 웹 게임 페이지 안에서 열어도 되는 주소 (웹 주소와 페이지가 스스로 만드는 빈 문서·blob·data)
    static func isPageScheme(_ url: URL) -> Bool { ["http", "https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") }

    static func route(_ url: URL, gameHost: String?, clicked: Bool) -> Route {
        guard isWeb(url), let host = url.host?.lowercased(), !host.isEmpty else { return .stay }
        let game = gameHost?.lowercased() ?? ""
        if host == game { return .stay }
        if clicked { return .safari }
        let secure = url.scheme?.lowercased() == "https" && (url.port == nil || url.port == 443) && url.user == nil
        // 하위 주소만 같은 사이트로 친다 (a.github.io 와 b.github.io 는 주인이 다를 수 있다)
        let trusted = loginHosts.contains(host) || (!game.isEmpty && host.hasSuffix("." + game))
        return secure && trusted ? .loginSheet : .ask
    }
}

/// 기기 안 웹 게임의 온라인 차단 (보안 3차): 웹킷 차단 규칙으로 http·https·웹소켓 요청을 모두 막고, WebRTC(통신 대전의 P2P)는 스크립트로 없앤다.
/// 게임 자신의 주소(bingsu-app:·bingsu-mv:·pokemon:)와 blob·data 는 그대로 쓴다. 빙수 쪽(네이티브)에는 게임이 쓸 수 있는 네트워크 길이 없다
enum OfflineRules {
    static let identifier = "bingsu-offline-v1"
    static let json = """
    [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
     {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
    """
    /// 하위 프레임까지: WebRTC 생성자를 지운다 (지운 뒤 다시 못 넣게 고정)
    static let noRTC = """
    (() => { for (const k of ["RTCPeerConnection", "webkitRTCPeerConnection", "RTCDataChannel", "RTCRtpSender", "RTCRtpReceiver"]) {
      try { Object.defineProperty(window, k, { value: undefined, writable: false, configurable: false }); } catch (e) {} } })();
    """
    @MainActor private static var cached: WKContentRuleList?

    @MainActor static func apply(to ucc: WKUserContentController, then done: @escaping (Bool) -> Void) {
        ucc.addUserScript(WKUserScript(source: noRTC, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        if let cached { ucc.add(cached); NSLog("[Bowl] offline rules on"); return done(true) }
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, error in
            MainActor.assumeIsolated {
                guard let list else { NSLog("[Bowl] offline rules failed: \(error.map { "\($0)" } ?? "nil")"); return done(false) }
                cached = list
                ucc.add(list)
                NSLog("[Bowl] offline rules on")
                done(true)
            }
        }
    }
}

/// 주소로 넣은 웹 게임의 비밀번호·카드 입력란 알림 (보안 3차). 막지는 않고, 그 입력란이 실제로 어느 사이트의 것인지 빙수 화면으로 보여 준다.
/// 캔버스에 직접 그린 입력란은 알아챌 수 없다 (docs/security/web-games.md H)
enum CredentialGuard {
    enum Kind: String { case password, card }
    static let handler = "credential"
    static let script = """
    (() => {
      const kindOf = (el) => {
        if (!el || el.tagName !== "INPUT") return null;
        const t = (el.type || "").toLowerCase(), ac = (el.autocomplete || "").toLowerCase();
        const n = ((el.name || "") + " " + (el.id || "") + " " + (el.placeholder || "")).toLowerCase();
        let masked = false; try { const ts = getComputedStyle(el).webkitTextSecurity; masked = !!ts && ts !== "none"; } catch (e) {}
        if (t === "password" || masked || ac.includes("password") || /password|passwd|비밀번호/.test(n)) return "password";
        if (/(^|\\s)cc-/.test(ac) || /card.?num|cardnumber|cvc|cvv|csc|카드/.test(n)) return "card";
        return null;
      };
      addEventListener("focusin", (e) => {
        const k = kindOf(e.target);
        if (k) try { window.webkit.messageHandlers.\(handler).postMessage({ kind: k }); } catch (err) {}
      }, true);
    })();
    """
}

/// 웹 게임의 카메라·마이크·모션 권한 (보안 3차). 플레이어가 허락한 것만 게임에 넘긴다
enum MediaConsent {
    enum Kind: String, CaseIterable { case camera, microphone, motion
        var label: String {
            switch self { case .camera: "카메라"; case .microphone: "마이크"; case .motion: "기기 움직임" }
        }
    }

    /// 요청한 곳이 게임 자신인가: 주소로 넣은 게임은 같은 호스트, 기기 안의 게임은 빙수가 만든 게임 주소
    static func isGameOrigin(_ origin: WKSecurityOrigin, dish: Dish) -> Bool {
        let host = origin.host.lowercased()
        if dish.isRemote { return !host.isEmpty && host == dish.location.host?.lowercased() }
        let local = [RedBeanSchemeHandler.scheme, PokemonSchemeHandler.scheme, GreenTeaSchemeHandler.scheme]
        return local.contains(origin.`protocol`.lowercased())
    }

    /// 묻는 창에 보일 실제 주소 (기기 안의 게임은 "이 기기에 가져온 게임")
    static func originText(_ origin: WKSecurityOrigin, dish: Dish) -> String {
        dish.isRemote ? "주소: \(origin.host)" : "이 기기에 가져온 게임이에요."
    }
}

/// 게임별 웹 저장소(쿠키·localStorage) 번호. 한 번 정한 번호는 표에 남겨 바꾸지 않는다.
/// 예전 방식(`legacyID`)은 XOR 이라 `dragon1`·`dragona` 처럼 다른 게임이 같은 번호를 받을 수 있었다. 이미 있던 게임은
/// 로그인·진행이 이어지도록 예전 번호를 표에 옮겨 두고(`adoptLegacy`), 그 뒤에 처음 보는 게임은 SHA-256 으로 만든다.
enum WebStoreID {
    private static let tableKey = "webStoreIDs"
    private static let adoptedKey = "webStoreIDsAdopted"

    /// 아는 웹 게임은 기본 카드 id 를 써서, 릴리스에서 주소로 다시 넣어도 예전 로그인·진행이 이어진다
    static func key(for dish: Dish) -> String { dish.knownWeb?.rawValue ?? dish.id }

    static func id(for key: String) -> UUID {
        var table = UserDefaults.standard.dictionary(forKey: tableKey) as? [String: String] ?? [:]
        let before = table.count
        let id = assign(key, table: &table)
        if table.count != before { UserDefaults.standard.set(table, forKey: tableKey) }
        return id
    }

    /// 이 수정 전에 설치된 게임의 번호를 표로 옮긴다. 켤 때 한 번, 게임 목록을 읽은 뒤에
    static func adoptLegacyOnce(keys: [String]) {
        guard !UserDefaults.standard.bool(forKey: adoptedKey) else { return }
        var table = UserDefaults.standard.dictionary(forKey: tableKey) as? [String: String] ?? [:]
        adoptLegacy(keys, table: &table)
        UserDefaults.standard.set(table, forKey: tableKey)
        UserDefaults.standard.set(true, forKey: adoptedKey)
    }

    static func assign(_ key: String, table: inout [String: String]) -> UUID {
        if let s = table[key], let id = UUID(uuidString: s) { return id }
        let id = hashedID(key)
        table[key] = id.uuidString
        return id
    }

    /// 예전 번호가 겹치면 먼저 나온 게임만 그 번호를 갖고, 나머지는 새 번호를 받는다
    static func adoptLegacy(_ keys: [String], table: inout [String: String]) {
        for key in keys where table[key] == nil {
            let id = legacyID(key).uuidString
            if !table.values.contains(id) { table[key] = id }
        }
    }

    static func hashedID(_ key: String) -> UUID {
        uuid(from: Array(SHA256.hash(data: Data(key.utf8)).prefix(16)))
    }

    static func legacyID(_ key: String) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        for (i, b) in key.utf8.enumerated() { bytes[i % 16] ^= b &+ UInt8(i & 0xff) }
        return uuid(from: bytes)
    }

    private static func uuid(from raw: [UInt8]) -> UUID {
        var bytes = raw
        bytes[6] = (bytes[6] & 0x0f) | 0x40; bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// 안전 영역을 페이지에 알리지 않는 웹뷰 (`env(safe-area-inset-*)` 가 모두 0)
final class NoSafeAreaWebView: WKWebView {
    override var safeAreaInsets: UIEdgeInsets { .zero }
}
