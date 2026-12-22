import SwiftUI
import WebKit
import GameController

/// 러너 화면: 전체화면 그릇 + 온도계 HUD + 숟가락 + 나가기.
struct BowlContainerView: View {
    let dish: Dish
    /// false 면 홈(게임 목록) 뒤에 숨어 일시정지 상태. 웹뷰는 살아 있다.
    var visible = true
    var onHome: () -> Void = {}
    let onClose: () -> Void

    @StateObject private var thermometer = Thermometer()
    @StateObject private var spoon = SpoonController()
    /// 터치 조작의 키보드 키 줄 (Spoon/KeyStrip.swift)
    @StateObject private var keyStrip = KeyStripController()
    /// 블루투스 등 키보드가 연결돼 있으면 키 줄을 숨긴다
    @State private var hardwareKeyboard = GCKeyboard.coalesced != nil
    /// 성능 기록: 화면 표시와 상관없이 항상 남긴다 (`Documents/Perf/<id>.json`)
    @StateObject private var recorder: PerfRecorder
    /// 이번 실행의 화질 (웹뷰를 만들 때 정해지므로 실행 중에는 바뀌지 않는다)
    private let quality: Quality
    /// 프레임 제한 (이 게임 설정 › 성능, 일시정지 화면에서도 바꿈). nil = 제한 없음
    @State private var baseFpsCap: Int?
    /// 프레임 제한이 "자동"이면 기기가 뜨거워질 때 30 으로 낮춘다
    @State private var autoFps: Bool
    @State private var heatCapped = false
    /// 발열 사다리 (빌드 53, Thermometer/HeatLadder.swift): 자동인 프레임·화질을 열 상태로 한 단계씩
    @State private var ladder: HeatLadder
    /// 발열로 내린 지금 화질 (nil = 처음 화질)
    @State private var heatQuality: Quality?
    @State private var heatToastShown = false
    /// 디버그 가짜 열 상태 (BINGSU_FAKE_HEAT)
    @State private var fakeThermal: ProcessInfo.ThermalState?
    @State private var longSpoon: LongSpoon?
    @State private var teaSpoon: TeaSpoon?   // 애플워치 (Spoon/TeaSpoon.swift)
    @State private var toast: String?
    @State private var toastTone: ToastTone = .info
    /// 주소로 넣은 게임에서 비밀번호·카드 입력란을 눌렀을 때의 경고 띠 (보안 3차)
    @State private var credentialWarning: CredentialWarning?
    struct CredentialWarning: Equatable { let host: String; let kind: CredentialGuard.Kind; let at = Date() }
    @State private var webView: WKWebView?
    @State private var controllerConnected = BowlContainerView.realGamepadConnected()
    @ObservedObject private var watch = TeaSpoonLink.shared
    @AppStorage(TeaSpoonLink.enabledKey) private var watchEnabled = true
    @ObservedObject private var table = TableSpoonLink.shared
    @AppStorage(TableSpoonLink.enabledKey) private var tableEnabled = true

    /// 실제 게임패드(확장 게임패드 프로필)만 "컨트롤러 연결됨"으로 본다. 키보드·마우스·시뮬레이터 장치는 제외.
    static func realGamepadConnected() -> Bool {
        let pads = GCController.controllers()
        return pads.contains { $0.extendedGamepad != nil && !$0.isSnapshot }
    }
    @AppStorage("bingsu.showPerformance") private var showHUD = false
    @AppStorage(AudioDiagHUD.key) private var audioDiag = false
    /// 웹 게임은 자체 터치 UI 를 쓰므로 가상 패드를 기본으로 숨긴다 (일시정지 시트에서 켤 수 있음)
    @State private var showSpoon: Bool
    /// 팥빙수(새 모양 Electron) 게임이 정한 창 크기 (게임이 알려 주기 전에는 Electron 기본값 1280×720)
    @State private var redBeanPage = CGSize(width: 1280, height: 720)
    /// 컨트롤러가 연결돼 있어도 사용자가 "가상 패드 보기"를 고르면 보여준다 (BINGSU_FORCE_PAD=1 로도 켬)
    @State private var padForced = DevEnv["BINGSU_FORCE_PAD"] == "1"
    /// 일시정지 화면 (PauseBoard)
    @State private var showMenu = false
    @State private var pauseFocus: PauseItem?
    /// 저장 (빌드 49·50, MV·MZ 만)
    @State private var scoopUnsupported = false
    @State private var scoopRunning = false
    /// 자동 저장 (빌드 49) 마지막 시도 시각
    @State private var lastAutoTry = Date()
    /// 상태 저장 목록 (여러 칸)
    @StateObject private var stateList: ScoopList
    @State private var showStates = false
    /// 일시정지 화면 저장 묶음: 가장 최근 칸과 칸 수
    @State private var latestSave: Scoop.Entry?
    @State private var saveCount = 0
    @State private var showSettings = false
    /// 진단 정보 보내기 (ReceiptSlipView)
    @State private var receipt: ReceiptRequest?
    /// 배치 편집 (일시정지 화면 › 배치 편집). 게임은 멈춘 채 그 위에 편집기를 띄운다
    @State private var showEditor = false
    @State private var authRequest: AuthRequest?
    @AppStorage("bingsu.menuButton") private var menuButtonRaw = MenuButtonPlace.pad.rawValue
    private var menuButtonPlace: MenuButtonPlace {
        // 디버그: BINGSU_MENU_BUTTON=topRight|topLeft|pad 로 강제 (스크린샷 자동화)
        if let e = DevEnv["BINGSU_MENU_BUTTON"], let p = MenuButtonPlace(rawValue: e) { return p }
        // 한손 배치는 설정과 상관없이 패드 구역 오른쪽 위에 고정 (2026-10-31 사용자 결정, 자리는 makeOneHand)
        if padPrefs.kind == .oneHand { return .pad }
        return MenuButtonPlace(rawValue: menuButtonRaw) ?? .pad
    }
    @ObservedObject private var prefsStore = DishPrefsStore.shared
    // 전역 패드 설정이 바뀌면 다시 그리도록 키들을 관찰한다
    @AppStorage("spoon.kind") private var gKind = PadKind.simple.rawValue
    @AppStorage("spoon.scale") private var gScale = 1.0
    @AppStorage("spoon.opacity") private var gOpacity = 0.55
    @AppStorage("spoon.floatingStick") private var gFloating = true
    @AppStorage("spoon.showLabels") private var gLabels = false
    @AppStorage("spoon.haptics") private var gHaptics = true
    @AppStorage("spoon.leftHanded") private var gLeftHanded = false
    @AppStorage(PadPrefs.skinKey) private var gSkin: String?
    @AppStorage(PadPrefs.layoutsKey) private var gLayouts: Data?
    @AppStorage(PadPrefs.padKey) private var gPad: String?
    @ObservedObject private var padLibrary = PadLibrary.shared
    /// 게임에 맞는 배치 규칙까지 거친 값 (`CutlerySet.suggestedKind(for:)`): 트리거를 쓰는 게임은 스틱으로,
    /// 오른스틱을 쓰는 게임은 Xbox 전체로, 확인·취소만 쓰는 게임은 레트로로 연다
    private var padPrefs: PadPrefs { prefsStore.effectivePad(for: dish) }
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var posture = PostureWatch.shared

    private var freezer: Freezer { Freezer(dish: dish) }

    init(dish: Dish, visible: Bool = true, onHome: @escaping () -> Void = {}, onClose: @escaping () -> Void) {
        self.dish = dish; self.visible = visible; self.onHome = onHome; self.onClose = onClose
        let prefs = DishPrefsStore.shared.prefs(for: dish.id)
        let q = prefs.effectiveQuality
        quality = q
        _baseFpsCap = State(initialValue: prefs.baseFpsCap(for: dish))
        _autoFps = State(initialValue: prefs.fpsLimit == nil)
        _ladder = State(initialValue: Self.makeLadder(dish, prefs: prefs, quality: q))
        let rec = PerfRecorder(dishID: dish.id, title: dish.title, quality: q)
        rec.fpsCap = prefs.baseFpsCap(for: dish)
        _recorder = StateObject(wrappedValue: rec)
        _stateList = StateObject(wrappedValue: ScoopList(dish: dish))
        // 빙수 매핑이 있는 게임은 가상 패드를 기본 표시, 자체 터치 UI 만 있는 웹 게임은 숨김
        _showSpoon = State(initialValue: !dish.isRemote || CutlerySet.forDish(dish).transport == .gamepad || !CutlerySet.forDish(dish).keys.isEmpty)
        // 탭으로 하는 팥빙수 게임은 패드를 처음부터 숨긴다 (일시정지 화면에서 켤 수 있음). 이 게임 설정의 "조작 방식"이 판별보다 먼저.
        // 보정 파일이 "both"(터치 + 패드)면 사용자가 조작 방식을 고르지 않은 동안 패드도 보인다
        if prefs.effectiveInputStyle(dish) == .pointer {
            _showSpoon = State(initialValue: prefs.inputStyle == nil && SyrupShelf.forDish(dish).inputStyle == .both)
        }
    }

    var body: some View {
        ZStack {
            Color(red: 0.063, green: 0.094, blue: 0.153).ignoresSafeArea()
            // 세로 화면: 게임을 위쪽에 16:9 로 붙이고 아래 공간을 패드에 준다. 가로: 전체화면.
            GeometryReader { geo in
                // 게임 웹뷰는 항상 하나만 두고(회전해도 다시 만들지 않음) 자리와 크기만 바꾼다.
                let r = gameRect(geo)
                // 페이지에 보여 줄 크기. 보통은 자리 크기 그대로, 기본 게임 세로는 가로 화면의 게임 크기로 그린 뒤 줄인다
                let page = pageSize(geo.size, rect: r)
                let k = page.width > 0 ? r.width / page.width : 1
                glassBowl(scale: k)
                    .frame(width: page.width, height: page.height - refitNudge)
                    .clipShape(RoundedRectangle(cornerRadius: Self.corner / k, style: .continuous))
                    .scaleEffect(k)
                    .position(x: r.midX, y: r.midY)
                // 카메라 피하기(가로): 비운 양옆을 한 장의 바탕으로
                if avoidCamera, geo.size.width > geo.size.height, GameFrame.hasCameraStrip(GameFrame.windowInsets()) {
                    CameraSideBands(game: r, screen: geo.size)
                }
                // 반 접기: 접히는 선 아래 패드 자리에 바탕
                if let fold = hinge.pose.halfFoldLine(size: geo.size, insets: GameFrame.windowInsets()) {
                    HalfFoldPadBase(fold: fold, screen: geo.size, game: r)
                }
            }
            .ignoresSafeArea()

            // padShown: 실제 컨트롤러·애플워치·iPhone 컨트롤러 어느 것이든 붙으면 숨김 (전에는 실제 컨트롤러만 봐서 워치가 붙어도 안 사라졌다, 2026-11-10)
            if padShown && !showEditor { SpoonOverlay(controller: spoon, prefs: padPrefs) }
            // 반 접기로 세워 두고 컨트롤러로 할 때: 아래 절반에 컨트롤러 상태·저장·불러오기·일시정지
            if !padShown && !showEditor {
                GeometryReader { geo in
                    if let fold = hinge.pose.halfFoldLine(size: geo.size, insets: GameFrame.windowInsets()) {
                        HalfFoldStandPanel(fold: fold, screen: geo.size, onSave: scoopShown ? saveNew : nil,
                                           onLoad: scoopShown ? openStates : nil, onPause: openPause)
                    }
                }
                .ignoresSafeArea()
            }
            // 워치·iPhone 컨트롤러 때문에 숨겨졌을 때 손으로 되돌리는 단추 (Spoon/PadRevealButton.swift)
            if !showEditor && (watchConnected || tableConnected) && !controllerConnected {
                if !padShown { PadRevealButton(mode: .reveal) { showSpoon = true; padForced = true } }
                else if padForced { PadRevealButton(mode: .hide) { padForced = false; spoon.releaseAll() } }
            }

            if keyStripShown && !showMenu && !showEditor {
                GeometryReader { geo in
                    let r = gameRect(geo)
                    KeyStripView(controller: keyStrip, keys: stripKeys, place: keyStripPlace(geo.size, game: r), opacity: padPrefs.opacity)
                }
                .ignoresSafeArea()
            }

            if showHUD {
                VStack {
                    HStack { ThermometerHUD(thermometer: thermometer); Spacer() }.padding(.horizontal, 12).padding(.top, 8)
                    Spacer()
                }
                .allowsHitTesting(false)
            }
            if audioDiag {
                VStack {
                    Spacer()
                    HStack { AudioDiagHUD(thermometer: thermometer); Spacer() }.padding(.horizontal, 12).padding(.bottom, 8)
                }
                .allowsHitTesting(false)
            }
            if let toast {
                VStack {
                    ToastBadge(text: toast, tone: toastTone).padding(.top, 10)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
                .zIndex(5)
            }
            if soundOff, soundOffShown, !showMenu, !showEditor {
                VStack {
                    Button { NotificationCenter.default.post(name: GlassBowl.soundOnRequest, object: nil) } label: {
                        ToastBadge(text: "이어폰이 빠져 소리를 껐어요 · 눌러서 켜기")
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 10)
                    Spacer()
                }
                .transition(.opacity)
                .zIndex(6)
            }
            if let w = credentialWarning, !showMenu {
                VStack {
                    CredentialBanner(warning: w) { withAnimation { credentialWarning = nil } }
                        .padding(.horizontal, 16).padding(.top, 8)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(1)
            }
            // 눈송이(일시정지) 버튼: 설정에 따라 구석(안전 영역 밖) 또는 패드 안. 구석은 패드가 안전 영역 안에만 놓여 안 겹친다.
            if !showMenu && !showEditor { menuButton }
            if showMenu { pauseBoard.zIndex(2) }
            // iPhone Duo 어긋남: 게임은 일시정지 화면으로 멈추고 그 위에 안내 (PostureWatch)
            if posture.notice { PostureNotice { posture.continueAnyway(); closePause() }.zIndex(4) }
            if showEditor {
                SpoonLayoutEditor(prefs: padPrefs, backdrop: .game, target: dish.title,
                                  save: { k, a in setPadHere(padPrefs.withLayout(k, a)) },
                                  onClose: { showEditor = false; openPause() })
                    .zIndex(3)
            }
        }
        .persistentSystemOverlays(visible ? .hidden : .automatic)
        // 게임 중 화면 가장자리를 쓸어도 홈·알림·제어 센터가 바로 끼어들지 않게 한 번 더 쓸어야 열리게 한다 (iOS 게임 방식)
        .defersSystemGestures(on: visible ? .all : [])
        .statusBarHidden(visible)
        .sheet(isPresented: $showSettings) { DishSettingsView(dish: dish, onReceipt: openReceiptFromSettings) }
        .sheet(isPresented: $showStates, onDismiss: refreshSaves) { ScoopListView(model: stateList) }
        .sheet(item: $receipt) { r in ReceiptSlipView(dish: dish, live: r.live, screenshot: r.screenshot) }
        .sheet(item: $authRequest) { req in
            AuthPopupView(dish: dish, url: req.url) { webView?.load(URLRequest(url: dish.location)) }
        }
        .onChange(of: padPrefs.haptics) { _, on in spoon.hapticsEnabled = on; keyStrip.haptics = on }
        // 자동 저장 간격: 화면이 다시 그려져도 처음부터 세지 않게 화면 수명 동안 도는 작업으로 (보임·앱 상태가 바뀌면 새로)
        .task(id: "\(visible)|\(scenePhase)") {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(min(30, Scoop.autoEvery / 2)))
                if visible, scenePhase == .active, !showMenu, !showStates, Date().timeIntervalSince(lastAutoTry) >= Scoop.autoEvery { autoSave("timer") }
            }
        }
        // 카메라 피하기를 바꾸면 웹뷰 크기만 바뀌는데, 포켓로그처럼 캔버스를 다시 맞추지 않는 게임이 있어 한 번 흔들어 준다
        .onChange(of: avoidCamera) { _, _ in nudgeWebViewSize() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .inactive, visible, Date().timeIntervalSince(lastAutoTry) > 60 { autoSave("leave") }
            // 제어 센터·알림·앱 전환기 등으로 잠깐 비활성이 되면 iOS 게임처럼 일시정지 화면으로 멈춘다
            if phase != .active, visible, !showMenu, !showEditor { openPause() }
            if phase == .active { nudgeWebViewSize() }
            if phase != .active { flush(); spoon.releaseAll(); keyStrip.releaseAll() }
            // 앱이 안 보이면 게임 소리와 무음 <audio> 를 멈춘다. 무음 재생이 돌고 있으면 WebKit 이 백그라운드에서도
            // 게임 소리를 계속 내기 때문 (2026-10-31 실기기). 돌아오면 게임이 보이고 일시정지 화면이 아닐 때만 다시 켠다
            if phase == .background || (phase == .active && visible && !showMenu && !showEditor) {
                setWebAudioHeld(phase != .active)
            }
            if phase == .background { Igloo.shared.afterPlay(dish, stillRunning: true) }
            recorder.setActive(phase == .active && visible)
            showReturnToast()
        }
        .onChange(of: webView) { _, wv in spoon.webView = wv; keyStrip.webView = wv; sendPadTouch(padShown, to: wv) }
        // 이어폰이 빠지면 게임은 계속 돌고 소리만 꺼진다. 켜는 법을 잠깐 알린다 (GlassBowl 이 보냄)
        .onReceive(NotificationCenter.default.publisher(for: GlassBowl.soundOffChanged)) { n in
            soundOff = n.userInfo?["off"] as? Bool ?? false
            if soundOff { showSoundOff() } else { withAnimation { soundOffShown = false } }
        }
        // 전화·알람으로 소리가 끊기면 일시정지 화면으로 멈춘다 (GlassBowl 이 보냄)
        .onReceive(NotificationCenter.default.publisher(for: GlassBowl.autoPause)) { n in
            guard visible, !showMenu, !showEditor else { return }
            NSLog("[Bowl] auto pause: \(n.userInfo?["why"] as? String ?? "?")")
            openPause()
        }
        .onChange(of: padShown) { _, on in sendPadTouch(on) }
        .onChange(of: posture.notice) { _, on in if on { showEditor = false; openPause() } }
        .onChange(of: visible) { _, v in
            if !v && showMenu { closePause(resume: false) }
            if !v { showEditor = false }
            lockSyrupOrientation(v)
            longSpoon?.enabled = v
            teaSpoon?.enabled = v
            TeaSpoonLink.shared.setContext(game: dish.title, state: v ? .playing : .home)
            recorder.setActive(v && scenePhase == .active)
            showReturnToast()
            webView?.evaluateJavaScript("window.__bingsu && __bingsu.\(v ? "resume" : "pause")()", completionHandler: nil)
            webView?.evaluateJavaScript("window.__bingsuSilentHold && __bingsuSilentHold(\(!v))", completionHandler: nil)
        }
        .onAppear {
            // 게임 중에는 화면이 저절로 꺼지지 않게. 워치·실제 컨트롤러·iPhone 컨트롤러로 하면 iPhone 을 안 건드려 "입력 없음"으로 꺼졌다 (2026-11-10 피드백)
            UIApplication.shared.isIdleTimerDisabled = true
            lockSyrupOrientation(visible)
            if scoopShown {
                for (t, step) in Scoop.debugPlan() { DispatchQueue.main.asyncAfter(deadline: .now() + t) { debugScoop(step) } }
            }
            spoon.cutlery = CutlerySet.forDish(dish); spoon.webView = webView; spoon.hapticsEnabled = padPrefs.haptics
            HardKeys.shared.attach(dish: dish, spoon: spoon)   // 키 설정 (컨트롤러·하드웨어 키보드)
            keyStrip.webView = webView; keyStrip.haptics = padPrefs.haptics
            if dish.isRedBean { NSLog("[Bowl] input style=\(inputStyle?.rawValue ?? "-") keyStrip=\(keyStripShown) keys=\(stripKeys.joined(separator: ",")) keyboard=\(hardwareKeyboard)") }
            // iPhone 에서 터치 방식 게임을 세로로 켰으면 한 번 알린다 (터치 조작 §8)
            if inputStyle == .pointer, UIDevice.current.userInterfaceIdiom == .phone,
               UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?.effectiveGeometry.interfaceOrientation.isPortrait == true {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { showToast("가로로 돌리면 크게 보여요") }
            }
            if longSpoon == nil { longSpoon = LongSpoon(spoon: spoon) }   // 실제 컨트롤러 → 같은 경로로 입력
            longSpoon?.enabled = visible
            longSpoon?.onHomeButton = { if visible && !showMenu && !showEditor { openPause() } }
            if teaSpoon == nil { teaSpoon = TeaSpoon(spoon: spoon) }      // 애플워치 → 같은 경로로 입력
            teaSpoon?.enabled = visible
            teaSpoon?.onHomeButton = { if visible && !showMenu && !showEditor { openPause() } }
            TeaSpoonLink.shared.setContext(game: dish.title, state: visible ? .playing : .home)
            // 디버그: BINGSU_PAUSE=1 이면 3초 뒤 일시정지 화면을 연다 (시뮬레이터 확인용)
            if DevEnv["BINGSU_PAUSE"] == "1" { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { openPause() } }
            ReceiptDesk.shared.noteLaunch(dishID: dish.id, lines: ["quality=\(quality.rawValue) fpsCap=\(baseFpsCap.map(String.init) ?? "-")"])
            // 디버그: BINGSU_RECEIPT=<초> 면 그 뒤 일시정지 화면을 열고 진단 정보를 띄운다 (시뮬레이터 확인용)
            if let t = DevEnv["BINGSU_RECEIPT"].flatMap(Double.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { openPause(); DispatchQueue.main.asyncAfter(deadline: .now() + 1) { openReceipt() } }
            }
            // 디버그: BINGSU_LAYOUT=1 이면 3초 뒤 배치 편집기를 연다
            if DevEnv["BINGSU_LAYOUT"] == "1" { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { editLayout() } }
            thermometer.onSample = { [weak recorder] t in
                let th = fakeThermal ?? t.thermal
                recorder?.ingest(fps: t.fps, p95: t.frameP95ms, stutters: t.lastStutters, memoryMB: t.memoryMB, thermal: th)
                coolDown(th)   // 사다리는 머문 시간으로 움직이므로 샘플마다 본다
            }
            thermometer.onGauge = { [weak recorder] g in recorder?.ingestGauge(totalMB: g.totalMB, fixHit: g.fixHit, fixMiss: g.fixMiss) }
            recorder.onBenchmark = { b in
                showToast("이 기기 권장 설정: \(b.quality.label) · 평균 \(Int(b.avgFps.rounded()))fps")
            }
            recorder.setActive(visible)
            // iCloud 에서 다른 기기 저장을 내려받아 열었으면 한 번 알린다
            if let t = Igloo.shared.takeToast(dish.id) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showToast(t) } }
            // 디버그: BINGSU_FAKE_HEAT=<초> 면 그만큼 뒤에 serious, 두 배 뒤에 nominal. "fair@5,nominal@80" 처럼 순서도 (HeatLadder.swift FakeHeat).
            // 온도계 대신 이 값이 사다리·성능 기록에 들어간다. BINGSU_HEAT_FAST=<배> 면 사다리의 1분·3분을 그만큼 줄인다
            for (t, st) in FakeHeat.plan(DevEnv["BINGSU_FAKE_HEAT"]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                    NSLog("[Bowl] fake thermal \(st.rawValue)")
                    fakeThermal = st; recorder.thermalChanged(st); coolDown(st)
                }
            }
            if let k = DevEnv["BINGSU_HEAT_FAST"].flatMap(Double.init), k > 1 {
                ladder.warmAfter /= k; ladder.coolAfter /= k
            }
            // 디버그: BINGSU_CLOSE_AFTER=<초> 면 그만큼 뒤에 "게임 종료" (동기화 업로드 검증용)
            if let s = DevEnv["BINGSU_CLOSE_AFTER"].flatMap(Double.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + s) { NSLog("[Bowl] debug close"); flush(); onClose() }
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            lockSyrupOrientation(false)
            HardKeys.shared.detach(spoon: spoon)
            recorder.setActive(false)
            // 게임 종료(또는 다른 게임으로 바꿈): 마지막 스냅샷이 파일에 닿은 뒤 iCloud 로 올린다
            packSaveFiles()
            Igloo.shared.afterPlay(dish, stillRunning: false)
        }
        .onReceive(thermometer.$thermal) { t in
            guard fakeThermal == nil else { return }
            recorder.thermalChanged(t)
            coolDown(t)
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { n in
            controllerConnected = Self.realGamepadConnected()
            if controllerConnected { spoon.releaseAll() }
            let c = n.object as? GCController
            let kind = c?.extendedGamepad != nil ? "게임패드" : "확장 프로필 없음"
            showToast("컨트롤러 연결됨 · \(c?.vendorName ?? "?") (\(kind))")
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in hardwareKeyboard = true; keyStrip.releaseAll() }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in hardwareKeyboard = GCKeyboard.coalesced != nil }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in
            controllerConnected = Self.realGamepadConnected()
            showToast("컨트롤러 연결 해제")
        }
        .onChange(of: watchConnected) { _, on in
            if on { spoon.releaseAll(); if visible { showToast("애플워치 연결됨 · 가상 패드 숨김") } }
        }
        // 손으로 꺼낸 패드도 워치 입력이 다시 오면 숨긴다 (2026-11-10 사용자 요청)
        .onChange(of: watch.lastInputAt) { _, _ in
            if padForced && watchConnected { padForced = false; spoon.releaseAll() }
        }
        .onChange(of: tableConnected) { _, on in
            if on { spoon.releaseAll(); if visible { showToast("iPhone 컨트롤러 연결됨 · 가상 패드 숨김") } }
        }
    }

    /// 눈송이 버튼(28pt)+여백이 들어가는 띠 폭. 게임은 항상 이 바깥에 그려진다.
    static let chrome: CGFloat = 48
    /// 게임 화면과 기기 가장자리 사이 여백, 둥근 모서리
    static let margin: CGFloat = 0
    static let corner: CGFloat = 0
    /// 워치 앱이 전면이고(닿음) 설정이 켜져 있으면 워치를 컨트롤러로 본다 → 가상 패드를 숨긴다 (실기기 피드백 2026-11-09)
    /// 워치로 조작 중이면 연결로 본다: 처음 닿거나 입력이 온 뒤, 워치가 잠들어도 2분은 유지 (화면이 흔들리지 않게). isWatchAppInstalled 는 안 본다
    private var watchConnected: Bool { watchEnabled && watch.engaged }
    /// iPad 에 iPhone 이 컨트롤러로 붙어 있으면 (Spoon/TableSpoon.swift)
    private var tableConnected: Bool { tableEnabled && table.connected }
    private var anyController: Bool { controllerConnected || watchConnected || tableConnected }
    private var padShown: Bool { showSpoon && (!anyController || padForced) }

    // MARK: 터치 조작 (docs/engines/IMPLEMENTATION-touch.md §7, §8)

    /// 새 모양 Electron 게임의 조작 방식 (이 게임 설정 → 판별). 그 밖의 게임은 nil
    private var inputStyle: ElectronInfo.InputStyle? { prefsStore.prefs(for: dish.id).effectiveInputStyle(dish) }
    /// 키 줄 켬 (이 게임 설정 › 키보드 키, 없으면 터치 방식일 때 켬)
    private var keyStripOn: Bool { dish.isRedBean && (prefsStore.prefs(for: dish.id).keyStrip ?? (inputStyle == .pointer)) }
    /// 지금 키 줄을 보이나: 가상 패드가 보이거나 키보드가 연결돼 있으면 숨긴다 (디버그: BINGSU_KEYSTRIP=1 이면 키보드가 있어도 보임, 시뮬레이터용)
    private var keyStripShown: Bool {
        keyStripOn && !padShown && (!hardwareKeyboard || DevEnv["BINGSU_KEYSTRIP"] == "1")
    }
    /// 키 줄의 키: 보정 파일(Syrup)의 keyStrip → 판별한 키
    private var stripKeys: [String] { SyrupShelf.forDish(dish).keyStrip ?? StrawKeys.pick(dish.electron?.keys) }

    /// 보정 파일의 화면 방향 (빌드 53): 게임이 보일 때만 잠그고 홈·종료 때 푼다. 사용자가 고르는 방향 설정은 없다
    private func lockSyrupOrientation(_ on: Bool) {
        guard let o = SyrupShelf.forDish(dish).orientation, o != .auto else { return }
        AppDelegate.lockOrientation(on ? (o == .landscape ? .landscape : .portrait) : nil)
        NSLog("[Bowl] syrup orientation \(on ? o.rawValue : "unlock")")
    }

    private func keyStripPlace(_ size: CGSize, game: CGRect) -> KeyStripPlace.Output {
        let ins = Self.windowInsets(), inset = Self.cornerInset()
        // 피할 자리: 눈송이(구석 48pt)
        let orbLeft = GameFrame.orbLeading(menuButtonPlace == .topLeft)
        let orb = CGRect(x: orbLeft ? inset : size.width - inset - 48, y: inset, width: 48, height: 48)
        return KeyStripPlace.place(count: stripKeys.count, screen: size, safe: ins, game: game, avoid: [orb], island: KeyStripPlace.islandSide())
    }

    /// 발열 사다리의 단계: 프레임(자동이고 처음부터 제한 없음) → 해상도(화질 자동이고 더 낮출 수 있음). 명세 IMPLEMENTATION-web3.md §5-3
    private static func makeLadder(_ dish: Dish, prefs: DishPrefs, quality: Quality) -> HeatLadder {
        var steps: [HeatLadder.Step] = []
        if prefs.fpsLimit == nil, prefs.baseFpsCap(for: dish) == nil { steps.append(.fps) }
        if prefs.quality == nil, let lower = quality.lower,
           GlassBowl.renderScale(dish, lower) != GlassBowl.renderScale(dish, quality) { steps.append(.resolution) }
        return HeatLadder(steps: steps)
    }

    /// 열 상태에 따라 한 단계씩 (HeatLadder): fair 이상 1분 → 내림, serious 이상이면 프레임은 바로 30, nominal 3분 → 한 단계 되돌림.
    /// 사용자가 프레임·화질을 고른 게임은 그 단계가 없다. 내릴 때 토스트는 이번 실행에서 처음 한 번만, 되돌릴 때는 없음
    private func coolDown(_ t: ProcessInfo.ThermalState) {
        thermometer.fpsTarget = Double(currentFpsCap ?? 60)
        guard let change = ladder.update(thermal: t.rawValue, now: Date()) else { return }
        NSLog("[Bowl] heat \(change) thermal=\(t.rawValue) level=\(ladder.level)/\(ladder.steps.count)")
        switch change {
        case .down(let step):
            recorder.noteHeatStep()
            if step == .fps { heatCapped = true; applyFpsCap(30) } else { setHeatQuality((heatQuality ?? quality).lower) }
            if !heatToastShown {
                heatToastShown = true
                showToast(t.rawValue >= ProcessInfo.ThermalState.serious.rawValue && step == .fps
                          ? "기기가 뜨거워져 초당 30프레임으로 낮췄어요" : "기기가 따뜻해져 화질을 조금 낮췄어요")
            }
        case .up(let step):
            if step == .fps { heatCapped = false; applyFpsCap(baseFpsCap) } else { setHeatQuality(nil) }
        }
    }

    /// 발열로 바꾼 화질을 페이지에 알린다 (devicePixelRatio 를 다시 읽는 게임만 바로 따라온다)
    private func setHeatQuality(_ q: Quality?) {
        heatQuality = q
        let v = GlassBowl.renderScale(dish, q ?? quality) ?? 0
        webView?.evaluateJavaScript("window.__bingsu && __bingsu.setRenderScale && __bingsu.setRenderScale(\(v))", completionHandler: nil)
    }

    private var currentFpsCap: Int? { heatCapped ? 30 : baseFpsCap }

    /// 가상 패드가 보이는 동안에는 화면 탭이 합성 마우스 이벤트로 게임 조작에 들어가지 않게 한다
    /// (`BowlScripts.atDocumentStart` 의 `__bingsuPadTouch`, 7.4). 패드를 숨기면 통과시켜 터치로도 놀 수 있다
    private func sendPadTouch(_ shown: Bool, to wv: WKWebView? = nil) {
        (wv ?? webView)?.evaluateJavaScript("window.__bingsuPadTouch && __bingsuPadTouch(\(shown))", completionHandler: nil)
    }

    private func applyFpsCap(_ cap: Int?) {
        recorder.fpsCap = cap
        thermometer.fpsTarget = Double(cap ?? 60)
        webView?.evaluateJavaScript("window.__bingsu && __bingsu.setFpsCap && __bingsu.setFpsCap(\(cap ?? 0))", completionHandler: nil)
    }

    // MARK: 일시정지 화면

    private var pauseBoard: some View {
        PauseBoard(
            dish: dish, pageURL: dish.isRemote ? webView?.url : nil, thermometer: thermometer, pad: padPrefs,
            padFollowsGlobal: prefsStore.prefs(for: dish.id).pad == nil,
            setPad: setPadHere, applyToAllGames: applyPadToAll,
            padShown: Binding(get: { padShown }, set: { on in
                if on { showSpoon = true; padForced = anyController } else { showSpoon = false; spoon.releaseAll() }
            }),
            keyStrip: dish.isRedBean ? Binding(get: { keyStripOn }, set: { on in prefsStore.update(dish.id) { $0.keyStrip = on } }) : nil,
            controllerNames: LongSpoon.connectedNames(),
            fpsLimit: SyrupShelf.forDish(dish).hides("fps") ? nil : Binding(get: { prefsStore.prefs(for: dish.id).fpsLimit }, set: setFpsLimit),
            quality: SyrupShelf.forDish(dish).hides("quality") ? nil
                : Binding(get: { prefsStore.prefs(for: dish.id).quality }, set: { q in prefsStore.update(dish.id) { $0.quality = q } }),
            musicRate: dish.knownWeb == .pokerogue || dish.recipe == .electron ? Binding(get: { prefsStore.prefs(for: dish.id).musicRate }, set: setMusicRate) : nil,
            drawFix: Binding(get: { prefsStore.prefs(for: dish.id).drawFix != false }, set: setDrawFix),
            runningQuality: quality, showHUD: $showHUD,
            onResume: { closePause() },
            onHome: { autoSave("home"); closePause(resume: false); flush(); spoon.releaseAll(); onHome(); Igloo.shared.afterPlay(dish, stillRunning: true) },
            onClose: { closePause(resume: false); flush(); onClose() },
            onMoreSettings: { showSettings = true },
            onSave: scoopShown ? saveNew : nil,
            onLoad: scoopShown ? openStates : nil,
            latestSave: latestSave,
            saveCount: saveCount,
            onEditLayout: editLayout,
            showsCameraOption: true,
            focus: $pauseFocus)
    }

    /// 진단 정보: 지금 화면·입력 상태와 게임 화면(웹뷰 스냅숏)을 모아 미리보기를 연다
    /// 이 게임 설정 › 진단 정보: 설정 시트가 닫힌 뒤 지금 화면 상태를 담아 연다
    private func openReceiptFromSettings() {
        showSettings = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { openReceipt() }
    }

    private func openReceipt() {
        recorder.save()
        let frame = webView.flatMap { wv in wv.window.map { _ in wv.convert(wv.bounds, to: nil) } }
        let live = ReceiptLive(
            gameFrame: frame,
            input: ReceiptSlip.inputLines(padShown: padShown, padKind: padPrefs.kind, watch: watchConnected, table: tableConnected,
                                          gameKeyboard: false),
            webView: webView)
        guard let wv = webView else { receipt = ReceiptRequest(live: live); return }
        wv.takeSnapshot(with: nil) { img, _ in receipt = ReceiptRequest(live: live, screenshot: img) }
    }

    /// 일시정지: 게임을 멈추고 패드 입력을 놓은 뒤 화면을 연다. 컨트롤러 입력은 화면 조작으로 돌린다.
    private func openPause() {
        guard !showMenu else { return }
        spoon.releaseAll()
        setWebAudioHeld(true)
        refreshSaves()
        pauseFocus = anyController ? .resume : nil
        longSpoon?.menuInput = { b in pauseInput(b) }
        teaSpoon?.menuInput = { b in pauseInput(b) }
        TeaSpoonLink.shared.setContext(game: dish.title, state: .paused)
        withAnimation(.easeOut(duration: 0.22)) { showMenu = true }
    }

    /// 일시정지 화면을 닫고(게임은 멈춘 채) 배치 편집기를 연다. 닫으면 일시정지 화면으로 돌아온다
    private func editLayout() {
        closePause(resume: false)
        spoon.releaseAll()
        showEditor = true
    }

    private func closePause(resume: Bool = true) {
        longSpoon?.menuInput = nil
        teaSpoon?.menuInput = nil
        if resume { TeaSpoonLink.shared.setContext(game: dish.title, state: .playing) }
        withAnimation(.easeOut(duration: 0.18)) { showMenu = false }
        if resume { setWebAudioHeld(false) }
        if resume, soundOff { showSoundOff() }   // 멈춘 사이 빠졌거나 아직 꺼진 채면 다시 알린다
    }

    @State private var soundOff = false
    @State private var soundOffShown = false
    @State private var soundOffTurn = 0
    private func showSoundOff() {
        soundOffTurn += 1
        let turn = soundOffTurn
        withAnimation { soundOffShown = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { if turn == soundOffTurn { withAnimation { soundOffShown = false } } }
    }

    /// 일시정지 화면에서 바꾼 패드 값은 이 게임에만 저장한다 (9.3)
    private func setPadHere(_ p: PadPrefs) {
        prefsStore.setPad(p, for: dish.id)
    }

    /// "모든 게임에 적용": 지금 값을 전역 설정으로 쓰고 이 게임은 전역을 따르게 한다
    private func applyPadToAll() {
        // 이 게임의 저장값(가리키는 패드 + 바깥 설정)을 그대로 전역으로 (패드를 복사하지 않는다)
        PadPrefs.setGlobal(prefsStore.storedPad(for: dish.id))
        prefsStore.update(dish.id) { $0.pad = nil }
        showToast("모든 게임에 적용했어요")
    }

    /// 배경음악 음질: 저장하고 지금 페이지에도 알린다 (새로 푸는 곡부터)
    private func setMusicRate(_ v: MusicRate?) {
        prefsStore.update(dish.id) { $0.musicRate = v }
        webView?.evaluateJavaScript("window.__bingsuMusicRate && __bingsuMusicRate(\((v ?? .default).rawValue))", completionHandler: nil)
    }

    /// 3D 그리기 가속: 저장하고 지금 페이지에도 바로 적용한다 (BowlScripts.drawFix)
    private func setDrawFix(_ on: Bool) {
        prefsStore.update(dish.id) { $0.drawFix = on ? nil : false }
        webView?.evaluateJavaScript("window.__bingsuDrawFix = \(on)", completionHandler: nil)
    }

    private func setFpsLimit(_ v: FpsLimit?) {
        prefsStore.update(dish.id) { $0.fpsLimit = v }
        baseFpsCap = prefsStore.prefs(for: dish.id).baseFpsCap(for: dish)
        autoFps = v == nil
        heatCapped = false
        applyFpsCap(baseFpsCap)
        // 사용자가 고르면 사다리를 처음부터 (고른 프레임은 건드리지 않는다). 발열로 내린 화질은 되돌린다
        if heatQuality != nil { setHeatQuality(nil) }
        let fast = ladder.warmAfter
        ladder = Self.makeLadder(dish, prefs: prefsStore.prefs(for: dish.id), quality: quality)
        if fast < 60 { ladder.warmAfter = fast; ladder.coolAfter = fast * 3 }
        coolDown(fakeThermal ?? thermometer.thermal)
    }

    /// 일시정지 화면의 컨트롤러 조작: 위·아래 초점 이동, 왼·오른쪽 값 바꾸기, A 고르기, B·메뉴·홈 계속하기
    private func pauseInput(_ b: PadButton) {
        if showStates { stateList.handle(b); return }
        let items = pauseItems
        func step(_ d: Int) {
            guard let f = pauseFocus, let i = items.firstIndex(of: f) else { pauseFocus = items.first; return }
            let n = min(items.count - 1, max(0, i + d))
            if n != i { pauseFocus = items[n]; Rumble.shared.tap(intensity: 0.15) }
        }
        func nudge(_ v: Double, _ d: Double, _ r: ClosedRange<Double>) -> Double { min(r.upperBound, max(r.lowerBound, v + d)) }
        switch b {
        case .b, .menu, .home: closePause()
        case .up: step(-1)
        case .down: step(1)
        case .left, .right:
            let d: Double = b == .right ? 1 : -1
            var p = padPrefs
            switch pauseFocus {
            case .kind(let k):
                let all = PadKind.allCases, i = all.firstIndex(of: k) ?? 0
                let n = all[min(all.count - 1, max(0, i + Int(d)))]
                pauseFocus = .kind(n)
            case .size: p.scale = nudge(p.scale, 0.05 * d, 0.8...1.3); setPadHere(p)
            case .opacity: p.opacity = nudge(p.opacity, 0.05 * d, 0.25...0.9); setPadHere(p)
            case .volume: BingsuApp.setGameVolume(BingsuApp.gameVolume + 0.05 * d)
            case .rumbleStrength:
                let v = UserDefaults.standard.object(forKey: Rumble.strengthKey) == nil ? 0.7 : UserDefaults.standard.double(forKey: Rumble.strengthKey)
                UserDefaults.standard.set(nudge(v, 0.1 * d, 0.1...1), forKey: Rumble.strengthKey)
            case .fps:
                let opts: [FpsLimit?] = [nil, .fps30, .fps60]
                let i = opts.firstIndex(of: prefsStore.prefs(for: dish.id).fpsLimit) ?? 0
                setFpsLimit(opts[min(opts.count - 1, max(0, i + Int(d)))])
            case .musicRate:
                let all = MusicRate.allCases, cur = prefsStore.prefs(for: dish.id).musicRate ?? .default
                let i = all.firstIndex(of: cur) ?? 0
                setMusicRate(all[min(all.count - 1, max(0, i + Int(d)))])
            case .quality:
                let opts: [Quality?] = [nil, .high, .medium, .low]
                let i = opts.firstIndex(of: prefsStore.prefs(for: dish.id).quality) ?? 0
                let q = opts[min(opts.count - 1, max(0, i + Int(d)))]
                prefsStore.update(dish.id) { $0.quality = q }
            default: step(Int(d))
            }
        case .a:
            var p = padPrefs
            switch pauseFocus {
            case .resume?: closePause()
            case .home?: autoSave("home"); closePause(resume: false); flush(); spoon.releaseAll(); onHome(); Igloo.shared.afterPlay(dish, stillRunning: true)
            case .close?: closePause(resume: false); flush(); onClose()
            case .kind(let k)?: p.kind = k; setPadHere(p)
            case .editLayout?: editLayout()
            case .keyMap?: KeyCapture.shared.presentFor = dish.id
            case .hidePad?: if padShown { showSpoon = false } else { showSpoon = true; padForced = anyController }
            case .keyStrip?: let on = keyStripOn; prefsStore.update(dish.id) { $0.keyStrip = !on }
            case .labels?: p.showLabels.toggle(); setPadHere(p)
            case .floating?: p.floatingStick.toggle(); setPadHere(p)
            case .leftHand?: p.leftHanded.toggle(); setPadHere(p)
            case .applyAll?: applyPadToAll()
            case .mixAudio?: BingsuApp.setPlayInSilent(!BingsuApp.playInSilent(for: dish.id), for: dish.id)
            case .rumble?: UserDefaults.standard.set(!Rumble.shared.enabled, forKey: Rumble.key)
            case .btSafe?: UserDefaults.standard.set(!Rumble.shared.btSafe, forKey: Rumble.btSafeKey)
            case .hud?: showHUD.toggle()
            case .drawFix?: setDrawFix(prefsStore.prefs(for: dish.id).drawFix == false)
            case .avoidCamera?: avoidCamera.toggle()
            case .save?: saveNew()
            case .load?: openStates()
            case .more?: showSettings = true
            case nil: pauseFocus = items.first
            default: break
            }
        default: break
        }
    }

    /// 일시정지 화면에 보이는 순서대로 (PauseBoard 와 같은 조건)
    private var pauseItems: [PauseItem] {
        let p = padPrefs
        var out: [PauseItem] = [.resume, .home, .close] + (GameFrame.isDuo ? [.avoidCamera] : [])
        // 저장 묶음은 계속하기·홈으로 바로 아래 (PauseBoard 와 같은 순서)
        if scoopShown { out += [.save, .load] }
        out += PadKind.allCases.map { .kind($0) } + (p.kind == .oneHand ? [.leftHand] : []) + [.size, .opacity, .hidePad] + (dish.isRedBean ? [.keyStrip] : []) + [.labels]
        if p.providesStick() { out.append(.floating) }
        if prefsStore.prefs(for: dish.id).pad != nil { out.append(.applyAll) }
        out += [.volume] + (dish.knownWeb == .pokerogue ? [.musicRate] : []) + [.mixAudio, .rumble]
        if Rumble.shared.enabled { out += [.rumbleStrength, .btSafe] }
        let syrup = SyrupShelf.forDish(dish)
        out += (syrup.hides("fps") ? [] : [.fps]) + (syrup.hides("quality") ? [] : [.quality]) + [.drawFix, .hud]
        if KeyCapture.anyInputConnected { out.append(.keyMap) }
        out.append(.more)
        return out
    }

    private func showToast(_ text: String, tone: ToastTone = .info) {
        NSLog("[Bowl] toast \(text)")
        withAnimation { toast = text; toastTone = tone }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { withAnimation { if toast == text { toast = nil } } }
    }

    @ViewBuilder private var menuButton: some View {
        let btn = Button { openPause() } label: {
            SnowOrb(size: 32, skin: SkinShelf.skin(for: padPrefs))
                .padding(8)   // 터치 영역
        }
        .accessibilityLabel("일시정지")
        switch menuButtonPlace {
        case .topRight:
            CornerOrb(btn, wantLeading: false, inset: Self.cornerInset())
        case .topLeft:
            CornerOrb(btn, wantLeading: true, inset: Self.cornerInset())
        case .pad:
            GeometryReader { geo in
                let ins = geo.safeAreaInsets
                let full = CGSize(width: geo.size.width + ins.leading + ins.trailing, height: geo.size.height + ins.top + ins.bottom)
                let l = SpoonLayout.make(prefs: padPrefs, size: full, safe: (ins.top, ins.leading, ins.bottom, ins.trailing))
                if padShown, let c = l.betweenViewMenu {
                    // 화면 아래로 벗어나지 않게
                    btn.position(x: c.x - ins.leading, y: min(c.y - ins.top, geo.size.height - 22))
                } else {
                    CornerOrb(btn, wantLeading: false, inset: Self.cornerInset())
                }
            }
        }
    }

    /// - Parameter scale: 화면 pt ÷ CSS px (팥빙수 게임의 title 말풍선 크기)
    private func glassBowl(scale: CGFloat) -> GlassBowl {
        GlassBowl(dish: dish, thermometer: thermometer, freezer: freezer, quality: quality, fpsCap: baseFpsCap, webView: $webView, authRequest: $authRequest,
                  paused: !visible, onRestart: restarted, onQuit: { flush(); onClose() },
                  onPageSize: { size in if redBeanPage != size { redBeanPage = size } },
                  strawScale: dish.isRedBean ? scale : nil, padShown: padShown,
                  onCredentialField: { host, kind in
                      let w = CredentialWarning(host: host, kind: kind)
                      withAnimation { credentialWarning = w }
                      DispatchQueue.main.asyncAfter(deadline: .now() + 8) { withAnimation { if credentialWarning == w { credentialWarning = nil } } }
                  })
    }

    /// 게임 웹뷰의 자리 (geo 는 안전 영역을 무시한 전체 화면 좌표).
    /// 고정 비율(16:9) 게임: 세로는 눈송이 줄 아래 ~ 패드 윗줄 사이, 패드 쪽으로 치우치게, 가로는 높이를 채운 16:9 가운데.
    /// 그 밖의 웹 게임은 스스로 화면에 맞추므로 전체화면.
    private func gameRect(_ geo: GeometryProxy) -> CGRect {
        let W = geo.size.width, H = geo.size.height   // ignoresSafeArea → 화면 전체
        let fixedAspect = dish.recipe == .electron || dish.knownWeb == .pokerogue
        guard fixedAspect else { return GameFrame.avoidCameraRect(CGRect(x: 0, y: 0, width: W, height: H), screen: geo.size, aspect: nil) }
        let ins = Self.windowInsets()
        // 기본 게임 "Bingsu" 는 **자리를 꽉 채운다** — 비율을 맞추는 대신, 게임이 창 비율을 보고
        // 가게(가운데 108칸)는 그대로 두고 벽과 계산대를 옆으로 늘려 그린다 (세로·가로 모두)
        if MenuBoardStore.isBuiltIn(dish) {
            let area = H > W
                ? Self.portraitArea(W: W, H: H, top: ins.top, padTop: padLayout(full: geo.size, ins: ins)?.topEdge,
                                    orbInPad: menuButtonPlace == .pad && padShown, padShown: padShown)
                : Self.landscapeArea(W: W, H: H, orbInPad: menuButtonPlace == .pad && padShown)
            return GameFrame.avoidCameraRect(area, screen: geo.size, aspect: nil)
        }
        // 팥빙수 게임은 게임이 정한 창 비율, 그 밖은 16:9
        let aspect = dish.isRedBean && redBeanPage.height > 0 ? redBeanPage.width / redBeanPage.height : 16 / 9
        if H > W {
            let r = Self.portraitRect(W: W, H: H, top: ins.top, padTop: padLayout(full: geo.size, ins: ins)?.topEdge,
                                      orbInPad: menuButtonPlace == .pad && padShown, padShown: padShown, aspect: aspect)
            return GameFrame.avoidCameraRect(r, screen: geo.size, aspect: aspect)
        } else {
            return GameFrame.avoidCameraRect(Self.landscapeRect(W: W, H: H, padShown: padShown, aspect: aspect), screen: geo.size, aspect: aspect)
        }
    }

    /// 세로 화면의 16:9 게임 자리 (배치 편집기의 자리 표시도 같은 계산). `padTop` 은 패드 맨 위 요소의 윗변
    static func portraitRect(W: CGFloat, H: CGFloat, top: CGFloat, padTop: CGFloat?, orbInPad: Bool, padShown: Bool,
                             aspect: CGFloat = 16 / 9) -> CGRect {
        // 눈송이 줄 아래 ~ 패드 윗줄(패드가 없으면 화면 아래) 사이 가운데 (GameFrame 규칙). 눈송이가 패드 안에 있으면 그 줄은 비워 두지 않는다
        let band = orbInPad ? 8 : chrome
        let ins = UIEdgeInsets(top: top, left: margin, bottom: margin, right: margin)
        return GameFrame.portraitFit(aspect: aspect, size: CGSize(width: W, height: H), insets: ins, band: band,
                                     padTop: padShown ? (padTop ?? H) : nil)
    }

    /// 세로 화면에서 게임이 쓸 수 있는 자리 **전부** (눈송이 줄 아래 ~ 패드 윗줄 위).
    /// 비율을 맞추지 않고 자리를 꽉 채우는 게임(기본 게임)용
    static func portraitArea(W: CGFloat, H: CGFloat, top: CGFloat, padTop: CGFloat?, orbInPad: Bool, padShown: Bool) -> CGRect {
        let band = orbInPad ? 8 : chrome
        let ins = UIEdgeInsets(top: top, left: margin, bottom: margin, right: margin)
        return GameFrame.portraitArea(size: CGSize(width: W, height: H), insets: ins, band: band,
                                      padTop: padShown ? (padTop ?? H) : nil)
    }

    /// 가로 화면에서 게임이 쓸 수 있는 자리 **전부**: 화면을 꽉 채운다.
    /// 좌우 안전 영역(노치 쪽 62pt)까지 게임이 덮고, 위 띠의 점수·시계가 섬이나 둥근 모서리에 가리지 않게
    /// **게임이 스스로 글자를 그만큼 들여 쓴다**(페이지가 `env(safe-area-inset-*)` 를 보고 `inset` 으로 넘긴다).
    /// 눈송이 버튼이 패드 안에 있으면 위도 8pt 만 비운다 (세로 자리와 같은 규칙).
    /// (가로에서는 패드가 게임 양옆에 겹쳐 뜨므로 패드 자리를 따로 빼지 않는다)
    static func landscapeArea(W: CGFloat, H: CGFloat, orbInPad: Bool) -> CGRect {
        let band = orbInPad ? 8 : chrome
        return CGRect(x: 0, y: band, width: W, height: max(0, H - band))
    }

    /// 가로 화면의 16:9 게임 자리: 높이를 채우고, 양옆 여백이 눈송이 줄보다 좁으면 위에 눈송이 줄을 비워 둔다.
    /// 패드가 없으면(컨트롤러 연결 등) 눈송이 줄을 가리지 않는 한 창의 위아래 가운데에 둔다
    static func landscapeRect(W: CGFloat, H: CGFloat, padShown: Bool = true, aspect: CGFloat = 16 / 9) -> CGRect {
        let innerH = H - margin * 2
        let fullW = min(W - margin * 2, innerH * aspect)
        let sideBand = (W - fullW) / 2
        let gameH = sideBand >= chrome ? fullW / aspect : min(innerH - chrome, (W - margin * 2) / aspect)
        let gameW = gameH * aspect
        let cy = sideBand >= chrome ? H / 2 : chrome + (H - chrome) / 2
        let y = padShown || sideBand >= chrome ? cy - gameH / 2 : max(chrome, (H - gameH) / 2)
        return CGRect(x: (W - gameW) / 2, y: y, width: gameW, height: gameH)
    }

    /// 웹뷰가 페이지에 알릴 크기. 자리 크기 그대로다 —
    /// 기본 게임(Bingsu)은 화면을 캔버스 한 장(108×196)으로 그리고 글자 크기도 화면 폭에 맞춰 재므로
    /// 창이 커지든 작아지든 같은 모습이 나온다 (전에는 세로에서 가로와 같은 크기를 억지로 알려 줬다)
    private func pageSize(_ size: CGSize, rect r: CGRect) -> CGSize {
        // 팥빙수 게임: 웹뷰를 게임이 정한 창 크기로 만들고 자리에 맞게 줄인다 (innerWidth·innerHeight 가 그 값이 되게, 명세 §6)
        if dish.isRedBean { return redBeanPage }
        return r.size
    }

    /// 게임 소리(AudioContext)와 무음 모드용 무음 <audio> 를 함께 멈추거나 다시 켠다
    private func setWebAudioHeld(_ held: Bool) {
        // 긴 곡 빙수가 틀기(BowlMusic)는 페이지를 거치지 않고 바로 멈춘다 — 웹 소리와 같은 순간에
        NotificationCenter.default.post(name: BowlMusic.holdNote, object: nil, userInfo: ["held": held])
        webView?.evaluateJavaScript("window.__bingsu && __bingsu.\(held ? "pause" : "resume")(); window.__bingsuSilentHold && __bingsuSilentHold(\(held))",
                                    completionHandler: nil)
    }

    /// 돌아온 뒤 웹뷰 높이를 잠깐 1pt 줄였다 되돌리는 값.
    /// iPad 는 백그라운드 스냅샷 때 웹뷰 크기를 여러 번 바꾸는데, 돌아와서 resize 이벤트만 보내면 WebKit 이 예전 뷰포트를
    /// 그대로 알려 줘 게임이 작게 남는 일이 있다(2026-10-31 iPad Air). 실제로 크기를 바꿔 WebKit 이 뷰포트를 새로 계산하게 한다
    @State private var refitNudge: CGFloat = 0
    private func nudgeWebViewSize() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            refitNudge = 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { refitNudge = 0 }
        }
    }

    /// 구석 눈송이를 화면 모서리에서 띄우는 거리. 둥근 화면(홈 버튼 없는 기기)은 모서리 곡선에 눈송이 일부가 잘려서
    /// 곡선 안쪽까지 들여 놓는다 (2026-10-31 아이폰 실기기, 컨트롤러 연결 시 오른쪽 위)
    static func cornerInset() -> CGFloat { windowInsets().bottom > 0 ? 10 : 0 }

    /// 창의 실제 안전 영역 (ignoresSafeArea 한 GeometryReader 에서는 0 으로 나오므로 창에서 읽는다)
    private static func windowInsets() -> UIEdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first?.windows.first(where: { $0.isKeyWindow })?.safeAreaInsets ?? scenes.first?.windows.first?.safeAreaInsets ?? .zero
    }

    /// 지금 보이는 가상 패드 배치 (화면 전체 좌표). 패드가 숨겨져 있으면 nil.
    private func padLayout(full: CGSize, ins: UIEdgeInsets) -> SpoonLayout? {
        guard padShown else { return nil }
        return SpoonLayout.make(prefs: padPrefs, size: full, safe: (ins.top, ins.left, ins.bottom, ins.right))
    }

    /// 이번 실행에서 웹 프로세스가 죽어 다시 불러온 횟수
    @State private var crashes = 0
    /// iPhone Duo 경첩: 바뀌면 게임 자리를 다시 계산하도록 지켜본다 (반 접기면 접히는 선 위로, GameFrame.portraitArea)
    @ObservedObject private var hinge = HingeStore.shared
    /// 카메라 피하기 (iPhone Duo, 일시정지 화면). 바뀌면 게임 자리를 다시 계산
    @AppStorage(GameFrame.avoidCameraKey) private var avoidCamera = false
    /// 게임이 안 보일 때 생긴 일은 돌아왔을 때 알린다
    @State private var toastOnReturn: String?
    private func showReturnToast() {
        guard visible, scenePhase == .active, let t = toastOnReturn else { return }
        toastOnReturn = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showToast(t) }
    }

    /// 게임이 처음부터 다시 떴다: 기록하고, 꺼진 이유를 어림해 알린다 (반복되면 화질 낮음 권장).
    /// 앱은 웹 프로세스가 왜 꺼졌는지 받지 못한다 — 단서(안 보임·메모리 경고)가 없으면 메모리라고 단정하지 않는다 (docs/memory/PLAN.md 1장)
    private func restarted(_ kind: PerfRestart.Kind) {
        let hidden = !visible || scenePhase != .active
        let warnings = MemoryWatch.shared.recent(within: 60)
        let gaugeMB = thermometer.gauge?.totalMB
        // 계기 기준(limitMB)은 실기기에서 잰 뒤 정한다 — 그 전에는 기록만 (docs/memory/PLAN.md 3장)
        let cause = kind == .crash ? RestartCause.guess(hidden: hidden, recentWarnings: warnings, gaugeMB: gaugeMB, limitMB: nil) : nil
        recorder.noteRestart(kind, memoryMB: thermometer.memoryMB, thermal: thermometer.thermal, background: hidden,
                             cause: cause, warnings: kind == .crash ? warnings : nil, gaugeMB: kind == .crash ? gaugeMB : nil)
        guard kind == .crash else { return }
        crashes += 1
        if hidden { toastOnReturn = "안 보이는 동안 iOS가 게임을 닫아서 다시 불러왔어요"; return }
        guard cause == .memory else {
            showToast(crashes >= 2 ? "게임 화면이 또 멈춰서 다시 불러왔어요" : "게임 화면이 멈춰서 다시 불러왔어요")
            return
        }
        // 포켓로그는 캔버스가 1920×1080 고정이라 화질 '낮음'(devicePixelRatio)으로 메모리가 줄지 않는다
        let qualityHelps = dish.knownWeb != .pokerogue
        if crashes >= 2 && qualityHelps && quality != .low {
            showToast("메모리가 부족해 또 다시 불러왔어요 · 이 게임 설정 › 성능에서 화질을 '낮음'으로 바꿔 보세요")
        } else if crashes >= 2 {
            showToast("메모리가 부족해 또 다시 불러왔어요 · 다른 앱을 닫고 기기를 식히면 덜 생겨요")
        } else {
            showToast("기기 메모리가 부족해 게임을 다시 불러왔어요")
        }
    }

    // MARK: 빠른 저장/불러오기 (빌드 49, MV·MZ)

    /// 주소로 넣은 웹 게임·Electron 은 빼고 MV·MZ 만
    private var scoopShown: Bool { dish.recipe == .rpgMakerMV && Scoop.supports(dish) && !scoopUnsupported }

    /// 게임이 멈춘 채로 저장(또는 불러올 파일 확인)을 하고, 끝나면 일시정지 화면을 닫아 게임을 다시 돌린다.
    /// 불러오기는 다시 돌 때 빙수 장면을 거쳐 맵으로 바뀐다 (Scoop.mvmzScript)
    /// 저장하면 칸 사진으로 지금 게임 화면(웹뷰만, 일시정지 패널은 안 찍힘)을 남긴다
    private func quick(_ op: Scoop.Op, _ slot: Scoop.Slot = .quick) {
        guard let wv = webView, !scoopRunning else { return }
        scoopRunning = true
        guard op == .save else { runScoop(wv, op, slot, photo: nil); return }
        wv.takeSnapshot(with: nil) { img, _ in runScoop(wv, op, slot, photo: img) }
    }

    /// 자동 저장 칸에 조용히 저장 (알림 없음). 게임이 멈춘 채여도 된다. 바쁘면 30초 뒤 다시
    private func autoSave(_ why: String) {
        guard Scoop.autoOn, scoopShown, let wv = webView, !scoopRunning,
              why != "home" || Date().timeIntervalSince(lastAutoTry) > 20,
              let slot = Scoop.autoSlot(dish) else { return }
        lastAutoTry = Date()
        scoopRunning = true
        let dish = dish
        wv.takeSnapshot(with: nil) { img, _ in
            wv.callAsyncJavaScript(Scoop.mvmzScript, arguments: ["op": "save", "name": Scoop.baseName(dish, slot)], in: nil, in: .page) { result in
                scoopRunning = false
                let answer = ((try? result.get()) as? String) ?? "error"
                NSLog("[Bowl] auto save (\(why)) \(slot.tag) → \(answer)")
                let o = Scoop.parse(answer)
                if o == .unsupported { scoopUnsupported = true }
                if o == .ok {
                    ScoopShelf.keep(img, dish, slot)
                    Scoop.pruneAutos(dish)
                    packSaveFiles()
                    Igloo.shared.afterPlay(dish, stillRunning: true)
                    refreshSaves()
                } else if o == .busy {
                    lastAutoTry = Date().addingTimeInterval(30 - Scoop.autoEvery)
                }
            }
        }
    }

    private func runScoop(_ wv: WKWebView, _ op: Scoop.Op, _ slot: Scoop.Slot, photo: UIImage?) {
        wv.callAsyncJavaScript(Scoop.mvmzScript, arguments: ["op": op.rawValue, "name": Scoop.baseName(dish, slot)], in: nil, in: .page) { result in
            scoopRunning = false
            let answer: String
            switch result {
            case .success(let v): answer = (v as? String) ?? "error \(String(describing: v))"
            case .failure(let e): answer = "error \(e.localizedDescription)"
            }
            NSLog("[Bowl] quick \(op.rawValue) → \(answer)")
            let o = Scoop.parse(answer)
            if o == .unsupported { scoopUnsupported = true }
            if o == .ok, op == .save {
                ScoopShelf.keep(photo, dish, slot)
                packSaveFiles()
                Igloo.shared.afterPlay(dish, stillRunning: true)
            }
            refreshSaves()
            if showMenu { closePause() }
            showToast(Scoop.message(o, op, slot), tone: o == .ok ? .ok : .fail)
        }
    }

    /// 저장: 바로 비어 있는 새 칸에 (빌드 50). 칸이 다 찼으면 알린다
    private func saveNew() {
        // 30칸이 다 찼으면 즐겨찾기가 아닌 가장 오래된 칸에
        guard let slot = Scoop.slotForNew(dish) else {
            showToast("저장 칸 \(Scoop.maxStates)개가 모두 즐겨찾기예요. 불러오기에서 즐겨찾기를 빼 주세요", tone: .fail)
            return
        }
        quick(.save, slot)
    }

    private func refreshSaves() {
        let all = scoopShown ? Scoop.entries(dish) : []
        latestSave = all.first
        saveCount = all.count
    }

    /// 상태 저장 목록 열기 (일시정지 화면 위 시트). 저장·불러오기는 시트를 닫고 `quick` 으로 (끝나면 일시정지도 닫힘)
    private func openStates() {
        stateList.reload()
        stateList.focus = nil
        stateList.controllerFocus = anyController
        stateList.onClose = { showStates = false }
        stateList.onSave = { slot in
            showStates = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { quick(.save, slot) }
        }
        stateList.onLoad = { slot in
            showStates = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { quick(.load, slot) }
        }
        showStates = true
    }

    /// 디버그 BINGSU_SCOOP (Scoop.debugPlan)
    private func debugScoop(_ step: Scoop.DebugStep) {
        switch step {
        case .run(let op, let slot): quick(op, slot)
        case .new:
            if let slot = Scoop.freeState(dish) { quick(.save, slot) }
            else { openPause(); openStates(); DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { stateList.saveNew() } }
        case .list: openPause(); openStates()
        case .fill: Scoop.debugFill(dish); refreshSaves(); NSLog("[Scoop] fill → \(saveCount)")
        }
    }

    private func flush() {
        webView?.evaluateJavaScript("window.__bingsu && __bingsu.flush()", completionHandler: nil)
        packSaveFiles()
    }

    /// MV·MZ 는 게임이 저장 데이터 폴더에 파일로 바로 쓴다(동기 쓰기라 이미 디스크에 있다) → save.json 으로 묶어
    /// 백업·iCloud 가 XP 와 같은 길을 타게 한다. 게임이 켜져 있으니 파일은 건드리지 않고 묶기만 한다
    private func packSaveFiles() {
        guard dish.recipe == .rpgMakerMV || dish.isRedBean else { return }
        IceTray.sync(dish, allowUnpack: false)
    }
}

struct ThermometerHUD: View {
    @ObservedObject var thermometer: Thermometer

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Color(thermometer.chill.color)).frame(width: 10, height: 10)
            Text(thermometer.chill.rawValue).bold()
            Text(String(format: "%.0f fps", thermometer.fps)).monospacedDigit()
            Text(String(format: "p95 %.0fms", thermometer.frameP95ms)).monospacedDigit().foregroundStyle(.secondary)
            Text(String(format: "%.0f MB", thermometer.memoryMB)).monospacedDigit().foregroundStyle(.secondary)
            if thermometer.lowPower { Image(systemName: "bolt.slash.fill").foregroundStyle(.yellow) }
        }
        .font(.caption)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.black.opacity(0.55), in: Capsule())
        .foregroundStyle(.white)
    }
}

/// 소리 문제 진단 HUD (설정 › 문제 해결, 기본 끔): 게임 오디오 상태·최근 디코딩·마지막 진동·출력 종류를 한 줄로.
/// 소리가 깨지는 순간 어느 값이 같이 움직이는지 보려는 용도. 기기·이어폰 이름 같은 식별 정보는 넣지 않는다.
struct AudioDiagHUD: View {
    static let key = "bingsu.audioDiag"
    @ObservedObject var thermometer: Thermometer

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            VStack(alignment: .leading, spacing: 2) {
                Text(audioLine)
                Text(hapticLine(now: ctx.date))
            }
            .font(.caption2.monospaced())
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .foregroundStyle(.white)
        }
    }

    private var audioLine: String {
        let out = Rumble.bluetoothAudio ? "블루투스" : "기기·유선"
        guard let a = thermometer.audio else { return "소리: 컨텍스트 없음 · 출력 \(out)" }
        var s = String(format: "소리 %.0fHz %@ 지연 %.0fms", a.sampleRate, a.state, a.latencyMs)
        if let t = a.clock { s += String(format: " 시계 %.1f초", t) }
        if let m = a.decodeMs, let ago = a.decodeAgoSec { s += String(format: " · 디코딩 %.0fms(%.0f초 전)", m, ago) }
        return s + " · 출력 \(out)"
    }

    @MainActor private func hapticLine(now: Date) -> String {
        let r = Rumble.shared
        guard r.enabled else { return "진동 꺼짐" }
        let mode = r.btSafe && Rumble.bluetoothAudio ? " · 블루투스 보호 중" : ""
        guard let last = r.lastFire else { return "진동: 아직 없음" + mode }
        return String(format: "진동 %.1f초 전 · 최근 1초 %d회", now.timeIntervalSince(last), r.firesPerSecond) + mode
    }
}

/// 비밀번호·카드 입력란 경고 띠. 페이지 위에 빙수가 직접 그리므로 페이지가 지우거나 바꿀 수 없다
private struct CredentialBanner: View {
    let warning: BowlContainerView.CredentialWarning
    let close: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.lock.fill").font(.title3).foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 3) {
                Text("이 입력란은 \(warning.host) 사이트의 것이에요").font(.subheadline.weight(.semibold))
                Text(warning.kind == .card ? "빙수는 게임 화면에서 카드 번호를 묻지 않아요. 믿을 수 있는 사이트인지 확인하세요."
                                           : "빙수는 게임 화면에서 비밀번호를 묻지 않아요. 믿을 수 있는 사이트인지 확인하세요.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.85))
            }
            Spacer(minLength: 0)
            Button(action: close) { Image(systemName: "xmark").font(.footnote.weight(.bold)).padding(6) }
                .accessibilityLabel("닫기")
        }
        .foregroundStyle(.white)
        .padding(12)
        .frame(maxWidth: 520)
        .background(Color(red: 0.25, green: 0.12, blue: 0.08).opacity(0.95), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.yellow.opacity(0.6), lineWidth: 1))
    }
}
