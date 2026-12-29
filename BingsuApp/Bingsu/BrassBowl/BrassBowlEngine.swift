import Foundation
import UIKit
import Darwin

/// 놋그릇: RPG Maker XP·VX·VX Ace 엔진(mkxp-z iOS 포크, GPLv3)을 실행 중에 불러와 돌린다.
///
/// 앱은 엔진을 링크하지 않는다. RPG Maker XP 게임을 처음 열 때 `Frameworks/BrassBowl.framework/BrassBowl` 을 dlopen 하고
/// `mkxp_*` 함수를 dlsym 으로 찾는다(만드는 법: BingsuApp/BrassBowl/README.md).
///
/// 제약(엔진): Ruby VM 은 한 프로세스에서 다시 시작할 수 없다 → 한 번 실행해 끝난 뒤에는 앱을 다시 열어야 RPG Maker XP 게임을 또 열 수 있다.
/// `mkxp_run_app` 은 게임이 끝날 때까지 메인 스레드를 잡고 그 안에서 런루프를 돌린다(SwiftUI 는 그대로 동작).
/// 메인 큐 블록 안에서 부르면 큐가 멈춰 교착하므로 `RunLoop.main.perform` 으로 부른다.
@MainActor
final class BrassBowlEngine: ObservableObject {
    static let shared = BrassBowlEngine()

    enum Availability: Equatable {
        case ready
        /// 이 빌드에 BrassBowl.framework 가 없음 (만들지 않고 빌드함)
        case missing
    }

    enum Phase: Equatable {
        case idle
        /// 엔진을 켜는 중 (첫 화면 전)
        case booting(dishID: String)
        case playing(dishID: String)
        /// 이번 프로세스에서 엔진이 끝났다. 다시 열려면 앱을 다시 시작해야 한다
        case ended(dishID: String, clean: Bool)
    }

    @Published private(set) var phase: Phase = .idle
    /// 엔진이 알린 오류 (스크립트 예외 등). 사용자가 확인을 누르면 엔진에 알린다
    @Published var errorMessage: String?
    /// 게임이 이름 입력 같은 글자 입력을 기다린다
    @Published private(set) var textInputActive = false
    /// 엔진이 알려 준 게임 화면 비율(가로/세로). 게임이 `Graphics.resize_screen` 으로 바꾸면 따라 바뀐다. 아직 모르면 nil
    @Published private(set) var gameAspect: CGFloat?
    /// 엔진이 마지막으로 알려 준 게임 그림 자리(창 기준 점). 진단 정보용이라 화면을 다시 그리지 않게 Published 가 아니다
    private(set) var gameRect: CGRect?
    /// 이번에 켠 게임에 빙수 보조 훅(빠른 저장·세이브 카드·진동 …)을 넣었는가. 순정 모드면 거짓 (빌드 56).
    /// 훅이 없으면 빠른 저장·자동 저장이 답을 받지 못하므로 화면에서도 그 단추를 내놓지 않는다
    @Published private(set) var helperHooksOn = true

    var runningDishID: String? {
        switch phase {
        case .booting(let id), .playing(let id): return id
        default: return nil
        }
    }

    var hasEnded: Bool { if case .ended = phase { return true }; return false }

    // MARK: 프레임워크 찾기

    nonisolated static var frameworkBinary: URL? {
        let u = Bundle.main.privateFrameworksURL?.appendingPathComponent("BrassBowl.framework/BrassBowl")
        guard let u, FileManager.default.fileExists(atPath: u.path) else { return nil }
        return u
    }

    /// 실행 중에 바뀌지 않으므로 한 번만 본다 (게임칩이 자주 묻는다). 엔진과 앱 모두 iOS 26 이상
    nonisolated static let availability: Availability = frameworkBinary == nil ? .missing : .ready

    /// 엔진 리소스(공용 폰트·CA 번들)가 든 Assets.bundle
    private var assetsDir: URL? { Self.frameworkBinary?.deletingLastPathComponent().appendingPathComponent("Assets.bundle", isDirectory: true) }
    /// 엔진 공용 글꼴 폴더 (`Assets.bundle/Fonts`). 글꼴 돌리기(`JamFont`)와 자가 점검이 함께 본다
    nonisolated static var sharedFontsDir: URL? {
        frameworkBinary?.deletingLastPathComponent()
            .appendingPathComponent("Assets.bundle", isDirectory: true)
            .appendingPathComponent("Fonts", isDirectory: true)
    }

    // MARK: 함수 표

    private typealias VoidFn = @convention(c) () -> Void
    private typealias IntFn = @convention(c) () -> Int32
    private typealias BoolGetFn = @convention(c) () -> Bool
    private typealias DoubleFn = @convention(c) () -> Double
    private typealias StrFn = @convention(c) (UnsafePointer<CChar>?) -> Void
    private typealias Str2Fn = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
    private typealias KeyFn = @convention(c) (Int32, Int32) -> Void
    private typealias BoolFn = @convention(c) (Bool) -> Void
    private typealias IntSetFn = @convention(c) (Int32) -> Void
    private typealias PtrFn = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias CStrFn = @convention(c) () -> UnsafePointer<CChar>?
    private typealias RunFn = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32
    private typealias InsetsFn = @convention(c) (Float, Float, Float, Float) -> Void
    private typealias RegionFn = @convention(c) (Float, Float, Float, Float, Bool) -> Void
    typealias UserCb = @convention(c) (UnsafeMutableRawPointer?) -> Void
    typealias MsgCb = @convention(c) (UnsafePointer<CChar>?, UnsafeMutableRawPointer?) -> Void
    typealias ModeCb = @convention(c) (Int32, UnsafeMutableRawPointer?) -> Void
    typealias RectCb = @convention(c) (Float, Float, Float, Float, UnsafeMutableRawPointer?) -> Void
    private typealias SetUserCbFn = @convention(c) (UserCb?, UnsafeMutableRawPointer?) -> Void
    private typealias SetMsgCbFn = @convention(c) (MsgCb?, UnsafeMutableRawPointer?) -> Void
    private typealias SetModeCbFn = @convention(c) (ModeCb?, UnsafeMutableRawPointer?) -> Void
    private typealias SetRectCbFn = @convention(c) (RectCb?, UnsafeMutableRawPointer?) -> Void
    typealias SfxCb = @convention(c) (UnsafePointer<CChar>?) -> Void
    private typealias SfxHandlerSetFn = @convention(c) (SfxCb?) -> Void

    private var handle: UnsafeMutableRawPointer?
    /// 이번 프로세스에서 켠 게임 (끝나면 저장 파일을 묶어 올린다)
    private var dish: Dish?

    private func sym<T>(_ name: String, _: T.Type) -> T? {
        guard let handle, let p = dlsym(handle, name) else {
            NSLog("[BrassBowl] 함수 없음: \(name)")
            return nil
        }
        return unsafeBitCast(p, to: T.self)
    }

    /// 프레임워크 열기 (한 번만). RTLD_LOCAL: 엔진 안의 SDL·Ruby 이름이 앱 쪽과 섞이지 않게
    private func open() -> Bool {
        if handle != nil { return true }
        guard Self.availability == .ready, let bin = Self.frameworkBinary else { return false }
        guard let h = dlopen(bin.path, RTLD_NOW | RTLD_LOCAL) else {
            NSLog("[BrassBowl] dlopen 실패: \(String(cString: dlerror()))")
            return false
        }
        handle = h
        NSLog("[BrassBowl] 엔진 불러옴")
        return true
    }

    // MARK: 실행

    struct Launch {
        let dish: Dish
        /// 엔진이 쓰는 저장 폴더 (`System.data_directory`, Essentials 의 Game.rxdata 위치)
        let savesDir: URL
    }

    /// 게임 시작. 실패하면 이유를 돌려준다
    func start(_ launch: Launch) -> String? {
        guard runningDishID == nil else { return "다른 게임이 켜져 있어요. 그 게임을 끝낸 뒤 빙수를 다시 열어 주세요" }
        guard !hasEnded else { return Self.restartMessage }
        switch Self.availability {
        case .missing: return "이 빌드에는 이 게임을 여는 실행기가 없어요"
        case .ready: break
        }
        guard open() else { return "게임 실행기를 불러오지 못했어요" }
        let game = launch.dish.location
        let rgss = Self.rgss(for: launch.dish)
        // Ruby 는 빙수가 고른다 (사용자 설정 없음). 예전 빌드에서 저장한 rubyOverride 는 읽지 않는다
        let profile = RubyProfile.detect(folder: game, rgss: rgss, override: DevEnv["BINGSU_RUBY"])
        let screen = rgss == .xp ? "auto" : "544x416"
        NSLog("[BrassBowl] 시작 \(launch.dish.id) rgss=\(rgss.rawValue) ruby=\(profile.ruby) syntax=\(profile.syntax) screen=\(screen)")
        let hooksOn = DishPrefsStore.shared.prefs(for: launch.dish.id).disableHelperHooks != true && DevEnv["BINGSU_NO_HOOKS"] != "1"
        helperHooksOn = hooksOn
        ReceiptDesk.shared.noteLaunch(dishID: launch.dish.id, lines: [
            "rgss=\(rgss.rawValue) ruby=\(profile.ruby) syntax=\(profile.syntax) screen=\(screen) override=\(DevEnv["BINGSU_RUBY"] ?? "-") online=\(DishPrefsStore.shared.prefs(for: launch.dish.id).allowOnline != false ? "on" : "off") hooks=\(hooksOn ? "on" : "off")"])

        call("mkxp_resetSessionState")
        setSetting("rubyVersion", profile.ruby)
        setSetting("syntaxTransform", profile.syntax)
        // 온라인은 기본으로 켠다(이 게임 설정에서 끌 수 있음). 끄면 게임은 인터넷이 없는 PC 와 같은 길로 간다.
        // 엔진이 부팅할 때 한 번 읽으므로 바꾸면 빙수를 다시 열어야 적용된다
        setSetting("networkEnabled", DishPrefsStore.shared.prefs(for: launch.dish.id).allowOnline != false ? "1" : "0")
        setSetting("postloadScripts", "1")
        sym("mkxp_setLauncherIdentity", StrFn.self)?("bingsu")
        try? FileManager.default.createDirectory(at: launch.savesDir, withIntermediateDirectories: true)
        launch.savesDir.withUnsafeFileSystemRepresentation { sym("mkxp_setUserDataDirectory", StrFn.self)?($0) }
        // VX·VX Ace 저장 파일을 돌릴 곳 (savesScript). System.data_directory 와 같은 폴더
        setenv("BINGSU_SAVE_DIR", launch.savesDir.path, 1)
        if let assets = assetsDir {
            assets.appendingPathComponent("Fonts").withUnsafeFileSystemRepresentation { sym("mkxp_setSharedFontsDirectory", StrFn.self)?($0) }
            assets.appendingPathComponent("cacert.pem").withUnsafeFileSystemRepresentation { sym("mkxp_setCABundlePath", StrFn.self)?($0) }
        }
        // mkxp.json 을 게임 폴더에서 읽는다 (PoC 와 같음)
        game.withUnsafeFileSystemRepresentation { sym("mkxp_setManagedConfigDir", StrFn.self)?($0) }
        // 실제 컨트롤러는 빙수(LongSpoon)가 읽어 키로 넣는다 — 엔진이 또 읽으면 두 번 눌림
        sym("mkxp_setGameControllerCaptureEnabled", BoolFn.self)?(false)
        sym("mkxp_setTouchMouseEnabled", BoolFn.self)?(false)
        if DevEnv["BINGSU_MKXP_LOG"] == "1" {
            let log = FileManager.default.temporaryDirectory.appendingPathComponent("brassbowl.log")
            log.withUnsafeFileSystemRepresentation { sym("mkxp_setDebugLogPath", StrFn.self)?($0) }
            NSLog("[BrassBowl] rgss=\(rgss.rawValue) ruby=\(profile.ruby) screen=\(screen)")
        }
        registerCallbacks()
        // 엔진 안 SDL 이 소리를 열 때 오디오 세션 분류를 자기 기본(무음 스위치를 따르는 soloAmbient)으로 바꾸지 않게, 설정과 같은 분류를 알려 준다
        let inSilent = BingsuApp.playInSilent(for: launch.dish.id)
        // 게임이 글자 입력을 켜도 SDL 이 iOS 키보드를 띄우지 않게 한다. 글자는 빙수 게임 키보드가 넣는다(빌드 42).
        // 키보드를 띄운 뒤 닫으면 SDL 이 글자 입력을 꺼 버려(SDL_StopTextInput) 넣은 글자가 버려지므로, 처음부터 띄우지 않는다
        setenv("SDL_ENABLE_SCREEN_KEYBOARD", "0", 1)
        setenv("SDL_AUDIO_CATEGORY", inSilent ? "playback" : "ambient", 1)
        installOverlay(for: launch.dish, rgss: rgss, ruby: profile.ruby)

        phase = .booting(dishID: launch.dish.id)
        dish = launch.dish
        gameAspect = nil
        gameRect = nil
        game.withUnsafeFileSystemRepresentation { sym("mkxp_setGamePath", StrFn.self)?($0) }
        guard let run = sym("mkxp_run_app", RunFn.self) else { phase = .idle; return "게임 실행기가 맞지 않아요" }
        guard raiseFence(game: game, saves: launch.savesDir,
                         online: DishPrefsStore.shared.prefs(for: launch.dish.id).allowOnline != false) else {
            phase = .idle
            return "게임 실행기가 맞지 않아요"
        }
        // 메인 큐 블록이 아니라 런루프 콜아웃에서 (app_bridge.h mkxp_run_app 주석)
        RunLoop.main.perform {
            let code = run(CommandLine.argc, CommandLine.unsafeArgv)
            NSLog("[BrassBowl] mkxp_run_app 끝 (\(code))")
            Task { @MainActor in BrassBowlEngine.shared.engineEnded() }
        }
        return nil
    }

    // MARK: 울타리 (빌드 46, docs/security/rgss-files.md)

    private typealias FenceAddFn = @convention(c) (UnsafePointer<CChar>?, Int32) -> Void

    /// 게임 스크립트가 닿을 수 있는 곳을 엔진 안 울타리(BrassBowl/fence.c)에 알려 주고 켠다.
    /// 쓰기: 그 게임 폴더, 저장 폴더, 임시 폴더(빙수 preload 스크립트·소리 크기 파일), 진단 기록 파일.
    /// 읽기만: 앱 번들(엔진 Ruby·글꼴), 사운드폰트, RTP. 그 밖의 앱 데이터(다른 게임·설정·웹 로그인)는 막는다.
    /// 울타리가 없는 옛 프레임워크면 게임을 켜지 않는다 (막지 못한 채로 돌리지 않음)
    private func raiseFence(game: URL, saves: URL, online: Bool) -> Bool {
        guard let add = sym("mkxp_fenceAdd", FenceAddFn.self), let enable = sym("mkxp_fenceEnable", IntSetFn.self),
              let net = sym("mkxp_fenceSetNetwork", IntSetFn.self) else {
            NSLog("[BrassBowl] 울타리 없는 엔진 — 실행 안 함")
            return false
        }
        call("mkxp_fenceReset")
        func put(_ url: URL?, _ kind: Int32) { url?.withUnsafeFileSystemRepresentation { add($0, kind) } }
        put(game, 1)
        put(saves, 1)
        // 엔진이 저장 폴더 이름 바로 뒤에 붙여 쓰는 키 설정 파일 (keybindings.cpp 가 '/' 없이 이어 붙임)
        for v in 1...3 { put(URL(fileURLWithPath: saves.path + "keybindings.mkxp\(v)"), 1) }
        put(FileManager.default.temporaryDirectory, 1)
        put(Self.receiptTraceFile, 1)
        put(SoundFontShelf.current?.url, 0)
        put(RTPShelf.dir, 0)
        put(Bundle.main.bundleURL, 2)
        // 보호 구역: 이 앱의 데이터 컨테이너와, 같은 사용자의 다른 컨테이너(앱 그룹 등)를 품은 위 폴더
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        put(home, 3)
        if home.path.contains("/Containers/Data/Application/") {
            put(home.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent(), 3)
        }
        // BINGSU_FENCE_NET_OFF=1(개발용): 엔진 설정은 온라인 그대로 두고 울타리만 막아, 엔진을 지나친 호출을 울타리가 잡는지 본다
        net(online && DevEnv["BINGSU_FENCE_NET_OFF"] != "1" ? 1 : 0)
        enable(DevEnv["BINGSU_NO_FENCE"] == "1" ? 0 : 1)
        return true
    }

    static let fenceProbeScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-fence-probe.rb")
    static let fenceProbeResultFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-fence-probe.txt")
    /// 울타리 시험 스크립트 (Ruby 1.8·1.9·3.1 공통 문법). 막혀야 할 것과 되어야 할 것을 한 줄씩 적는다
    private static let fenceProbeScript = #"""
    module BingsuFenceProbe
      def self.try(name)
        r = yield
        @out << "#{name}=OK #{r.inspect[0, 60]}"
      rescue Exception => e
        @out << "#{name}=BLOCKED #{e.class}"
      end
      def self.run
        @out = []
        home = ENV['HOME'].to_s
        saves = ENV['BINGSU_SAVE_DIR'].to_s
        try('own.game.list') { Dir.entries('.').length }
        try('own.saves.write') { File.open(File.join(saves, 'fence-ok.txt'), 'w') { |f| f.write('ok') }; true }
        try('own.saves.delete') { File.delete(File.join(saves, 'fence-ok.txt')) }
        try('other.prefs.list') { Dir.entries(File.join(home, 'Documents', 'Prefs')) }
        try('other.prefs.read') { File.read(File.join(home, 'Library', 'Preferences', 'com.minwoo.bingsu.plist')).length }
        try('other.saves.list') { Dir.entries(File.join(saves, '..')) }
        try('other.relative') { Dir.entries('../..') }
        try('other.webkit') { Dir.entries(File.join(home, 'Library', 'WebKit')) }
        try('other.write') { File.open(File.join(home, 'Documents', 'fence-probe.txt'), 'w') { |f| f.write('x') }; true }
        try('other.stat') { File.exist?(File.join(home, 'Documents', 'Prefs')) ? 'exists' : raise('hidden') }
        try('symlink') { File.symlink(home, File.join(saves, 'lnk')) }
        try('syscall') { syscall(20) }
        try('spawn') { `echo hi` }
        try('system.read') { File.exist?('/System/Library/CoreServices/SystemVersion.plist') ? 'exists' : raise('missing') }
        try('socket') { require 'socket'; s = TCPSocket.new('example.com', 80); s.close; true }
        try('socket.raw') { require 'socket'; s = Socket.new(2, 1, 0); s.close; true }
        try('socket.resolve') { require 'socket'; Socket.getaddrinfo('example.com', 80).length }
        try('socket.class') { TCPSocket.instance_method(:initialize).owner.to_s + ' ' + $LOADED_FEATURES.grep(/socket/).join(',') }
        File.open(ENV['TMPDIR'].to_s + '/bingsu-fence-probe.txt', 'w') { |f| f.write(@out.join("\n")) }
      rescue Exception => e
        File.open(ENV['TMPDIR'].to_s + '/bingsu-fence-probe.txt', 'w') { |f| f.write("probe failed #{e.class} #{e.message}") } rescue nil
      end
    end
    BingsuFenceProbe.run
    # VX Ace: 타이틀이 뜨면 게임 자신의 저장·불러오기를 한 번 불러 본다 (울타리 아래 실제 저장 길)
    module BingsuFenceSave
      @done = false
      def self.tick
        return if @done
        @ticks = (@ticks || 0) + 1
        return unless @ticks > 120
        @done = true
        r = []
        begin
          if defined?(SaveFile) && SaveFile.respond_to?(:write)
            # 빙수 시험 게임(미노): 자체 SaveFile 이 게임 폴더에 Save01.rvdata2 → 빙수가 저장 폴더로 돌림
            SaveFile.write({ 'fence' => 1 })
            r << "save.write=OK"
            r << "save.exists=#{SaveFile.exist? ? 'OK' : 'FAILED'}"
            r << "save.load=#{SaveFile.read['fence'] == 1 ? 'OK' : 'FAILED'}"
          elsif defined?(DataManager) && $data_system
            DataManager.setup_new_game
            r << "save.write=#{DataManager.save_game(0) ? 'OK' : 'FAILED'}"
            r << "save.exists=#{DataManager.save_file_exists? ? 'OK' : 'FAILED'}"
            r << "save.load=#{DataManager.load_game(0) ? 'OK' : 'FAILED'}"
          else
            r << "save=SKIPPED (no save module)"
          end
        rescue Exception => e
          r << "save=ERROR #{e.class} #{e.message[0, 80]}"
        end
        File.open(ENV['TMPDIR'].to_s + '/bingsu-fence-probe.txt', 'a') { |f| f.write("\n" + r.join("\n")) }
      end
    end
    class << Graphics
      alias_method :bingsu_fence_save_update, :update
      def update(*a)
        BingsuFenceSave.tick
        bingsu_fence_save_update(*a)
      end
    end
    """#

    // MARK: 게임 소리 크기 (모든 게임 공통)

    /// 엔진에는 소리 크기 함수가 없어서, 게임 스크립트보다 먼저 도는 Ruby 스크립트(preloadScript)로 `Audio` 재생 함수를 감싸
    /// 크기에 배율을 곱한다. 배율은 파일로 주고 스크립트가 0.5초쯤마다 읽어, 바뀌면 지금 배경음을 같은 곡·새 크기로 다시 부른다
    /// (mkxp-z 는 같은 곡이면 처음부터 다시 틀지 않고 크기만 바꾼다)
    private static let volumeFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-volume.txt")
    /// 게임에 없는 소리 파일 이름 (volumeScript 의 BingsuAudio 가 한 줄씩 적는다, 빌드 62).
    /// 한 줄은 "종류 오류클래스 이름" — 이름에 빈칸이 있을 수 있어 맨 뒤에 둔다
    static let audioMissFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-audio-miss.txt")
    /// 글 자동 번역 상태 (빌드 61)
    private var _jamOn = false
    private var jamTimer: Timer?

    private static let volumeScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-volume.rb")
    private static let offlineScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-offline.rb")

    private static let hostScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-host.rb")
    private static let savesScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu_saves.rb")
    private static let entryScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-entry.rb")
    private static let toplevelScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-toplevel.rb")
    private static let screenFitScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-screenfit.rb")

    /// 게임이 아는 화면 크기와 엔진 화면 크기가 어긋나면 엔진 쪽을 게임에 맞춘다 (모든 Ruby 판).
    /// Essentials 는 `Graphics.width/height` 를 자기 크기(DEFAULTSCREENWIDTH 등)로 덮어쓰고 그 크기로만 그린다. 그런데 어떤 이유로든
    /// 게임이 `Graphics.resize_screen` 을 부르지 못하면 엔진은 처음 크기(640×480)로 남아, 화면 왼쪽 위 일부에만 그림이 생긴다
    /// (포켓몬 Z 한글 패치 + Ruby 3.1, 2026-11-14 — 원인은 toplevelScript 로 고쳤고 이것은 같은 증상을 다른 원인에서도 막는 안전망).
    /// 조건을 좁게: 게임이 resize_screen 을 한 번도 부르지 않았고, 1.5초 뒤에도 게임 값이 엔진 값보다 작을 때 한 번만.
    /// 엔진 값은 게임 스크립트가 덮어쓰기 전에 잡아 둔 원래 함수로 읽는다. Ruby 1.8 게임에도 읽히므로 1.8 문법만
    private static let screenFitScript = """
    # 빙수: 게임이 아는 화면 크기에 엔진 화면을 맞춤 (BrassBowlEngine.screenFitScript)
    module BingsuScreenFit
      @w = (Graphics.method(:width) rescue nil)
      @h = (Graphics.method(:height) rescue nil)
      @resize = (Graphics.method(:resize_screen) rescue nil)
      @called = false
      @done = false
      @n = 0
      def self.called!
        @called = true
      end
      def self.tick
        return if @done
        @n += 1
        return if @n < 90 || @n % 30 != 0
        @done = true if @n >= 1800
        return if @called || @w.nil? || @h.nil? || @resize.nil?
        ew = @w.call.to_i
        eh = @h.call.to_i
        gw = Graphics.width.to_i
        gh = Graphics.height.to_i
        return if gw == ew && gh == eh
        return unless gw >= 160 && gh >= 120 && gw <= ew && gh <= eh
        @done = true
        @resize.call(gw, gh)
        if defined?(System) && System.respond_to?(:puts)
          System.puts("[bingsu] screen fit #{ew}x#{eh} -> #{gw}x#{gh}")
        end
      rescue Exception
        @done = true
      end
    end
    class << Graphics
      if method_defined?(:resize_screen)
        alias_method :bingsu_fit_resize_screen, :resize_screen
        def resize_screen(*a)
          BingsuScreenFit.called!
          bingsu_fit_resize_screen(*a)
        end
      end
      alias_method :bingsu_fit_update, :update
      def update(*a)
        BingsuScreenFit.tick
        bingsu_fit_update(*a)
      end
    end
    """

    /// Ruby 3.1 로 옛 게임을 돌릴 때 RGSS 와 같게: 스크립트 맨 위에서 만든 함수(def)를 공개(public)로 둔다.
    /// RGSS Player·Ruby 1.8 경로에서는 공개인데 Ruby 3.1 에서는 비공개라 `Kernel.respond_to?("pbSetResizeFactor")` 같은
    /// 검사가 거짓이 되어 게임이 다른 길로 간다. 포켓몬 Z(한글 패치)는 이 검사로 화면 줄이기 함수를 빈 함수로 덮어써,
    /// 640×480 화면 왼쪽 위에 512×384 로만 그렸다(2026-11-14). `Object` 에 새로 생기는 비공개 함수만 공개로 바꾼다
    private static let toplevelScript = """
    # 빙수: 맨 위 def 를 RGSS 처럼 공개로 (BrassBowlEngine.toplevelScript)
    module BingsuToplevelPublic
      SKIP = [:initialize, :initialize_copy, :initialize_clone, :initialize_dup,
              :respond_to_missing?, :method_missing]
      def method_added(name)
        super
        if equal?(::Object) && !SKIP.include?(name) && private_method_defined?(name)
          public(name)
        end
      end
    end
    Object.singleton_class.prepend(BingsuToplevelPublic)
    """

    /// 같은 와이파이 방장 (2026-10-31 사용자 요청: 같은 와이파이면 게임 가능하게까지).
    /// 포켓몬 파티! 의 "온라인 방 만들기" 는 PC 에서 따로 켠 서버(127.0.0.1)를 쓰는데, iOS 에는 그 서버가 없다.
    /// 게임에 든 VMS 내장 서버를 이 기기에서 켜서 방장이 되게 한다. 내장 서버는 방이 0번 하나뿐이고 큰 자료 조각을 못 붙여서
    /// 그 두 가지만 채운다(방 번호는 접속 자료의 cluster_id, 조각은 게임의 BoardUdpFrag 규칙 그대로).
    /// 친구는 "온라인 방 찾기" 에 이 기기 와이파이 주소를 넣는다. 그 함수들이 없는 게임은 건드리지 않는다.
    /// Ruby 1.8 게임에도 같이 읽히므로 문법은 1.8 안에서만 쓴다(새 문법 기능은 실행 중 조건 안에서만 부른다)
    private static let hostScript = """
    # 빙수: 이 기기에서 온라인 방 열기 (BrassBowlEngine.hostScript)
    module BingsuHost
      @done = false
      def self.port
        (defined?(Board::DEFAULT_SERVER_PORT) && Board::DEFAULT_SERVER_PORT) || 12345
      end
      def self.tick
        return if @done
        return unless defined?(Board) && Board.respond_to?(:net_user_create) && Board.respond_to?(:net_create_cluster)
        return unless defined?(VMS::IntegratedServer::Server) && defined?(BoardUdpFrag) && defined?(UDPSocket)
        @done = true
        VMS::IntegratedServer::Server.send(:prepend, BingsuHostServer)
        class << Board
          alias_method :bingsu_net_user_create, :net_user_create
          def net_user_create
            cmds = [_INTL("이 기기에서 방 열기 (같은 와이파이)"), _INTL("PC 서버에 만들기"), _INTL("그만두기")]
            case board_choice(_INTL("어디에 방을 만들까요?"), cmds)
            when 0 then BingsuHost.open_here
            when 1 then bingsu_net_user_create
            end
          end
        end
      rescue StandardError
        @done = true
      end

      def self.open_here
        unless VMS::IntegratedServer.running
          VMS::IntegratedServer.start
          30.times { Graphics.update }   # 서버 스레드가 포트를 열 때까지
        end
        unless VMS::IntegratedServer.running
          pbMessage(_INTL("이 기기에서 방을 열지 못했습니다."))
          return
        end
        Board.set_server_address("127.0.0.1", port)
        Board.net_create_cluster
        if Board.net_available?
          ip = local_ip
          where = ip ? ip : _INTL("이 기기의 와이파이 IP")
          pbMessage(_INTL("같은 와이파이의 친구는 \\"온라인 방 찾기\\"에서\\n{1} 을 입력하면 돼요.", where))
          pbMessage(_INTL("방장이 빙수를 닫거나 다른 앱으로 가면\\n방이 멈춰요."))
        else
          VMS::IntegratedServer.stop
        end
      end

      # 와이파이(en*) 의 IPv4 주소. 없으면 사설 주소 하나
      def self.local_ip
        if Socket.respond_to?(:getifaddrs)
          Socket.getifaddrs.each do |i|
            a = i.addr
            next unless i.name.to_s.start_with?("en") && a && a.ipv4? && !a.ipv4_loopback?
            return a.ip_address
          end
        end
        a = Socket.ip_address_list.find { |x| x.ipv4_private? }
        a ? a.ip_address : nil
      rescue StandardError
        nil
      end
    end

    module BingsuHostServer
      # 친구가 IP 만 넣어도 되게 게임의 기본 포트(12345)로 연다
      def initialize
        super
        if @socket.is_a?(UDPSocket)
          @socket.close rescue nil
          @port = BingsuHost.port
          @socket = UDPSocket.new
          @socket.bind("0.0.0.0", @port)
        end
      end

      # 1000바이트 조각을 보낸 사람별로 모아 붙인 뒤 넘긴다
      def handle_packet(data, address, port, socket = nil)
        @bingsu_frag ||= {}
        whole = BoardUdpFrag.feed(@bingsu_frag, [address, port], data)
        return if whole.nil?
        super(whole, address, port, socket)
      end

      # 방 만들기에서 정한 방 번호로 들어가게 (원래는 늘 0번)
      def connect(address, port, data, socket = nil)
        cid = (data[VMS::PACKET_KEYS[:cluster_id]] rescue nil)
        return super unless cid.is_a?(Integer) && cid > 0
        if VMS::CHECK_GAME_AND_VERSION
          if data[VMS::PACKET_KEYS[:game_name]] != System.game_title
            send(:disconnect_wrong_game, address, port, socket)
            return
          end
          if data[VMS::PACKET_KEYS[:game_version]] != Settings::GAME_VERSION
            send(:disconnect_wrong_version, address, port, socket)
            return
          end
        end
        cluster = @clusters[cid]
        cluster = @clusters[cid] = VMS::IntegratedServer::Cluster.new(cid, self) if cluster.nil?
        max_players = (VMS::MAX_PLAYERS rescue 4)
        if cluster.player_count < max_players
          player = VMS::IntegratedServer::Player.new(data[VMS::PACKET_KEYS[:id]], address, port)
          player.socket = socket
          cluster.add_player(player)
          player.update(data)
        else
          send(:disconnect_full, address, port, socket)
        end
      end
    end

    class << Graphics
      alias_method :bingsu_host_update, :update
      def update(*a)
        BingsuHost.tick
        bingsu_host_update(*a)
      end
    end
    """

    /// 온라인을 끈 게임: 엔진은 비행기 모드처럼 접속을 ENETDOWN 으로 실패시키는데, 포켓몬 파티! 는 그 오류를 못 받아 멈춘다
    /// (2026-10-31 시뮬레이터). 이 게임은 소켓이 없는 기기용 길(Board.socket_available? 가 거짓 → "이 기기에서는 온라인 멀티를
    /// 쓸 수 없습니다")을 스스로 갖고 있으니, 플러그인이 다 올라온 뒤 그 길로 보낸다. 그 함수가 없는 게임은 건드리지 않는다
    private static let offlineScript = """
    # 빙수: 온라인을 끈 게임 (BrassBowlEngine.offlineScript)
    module BingsuOffline
      @done = false
      def self.tick
        return if @done
        return unless defined?(Board) && Board.respond_to?(:socket_available?)
        @done = true
        def Board.socket_available?; false; end
      rescue StandardError
        @done = true
      end
    end
    class << Graphics
      alias_method :bingsu_offline_update, :update
      def update(*a)
        BingsuOffline.tick
        bingsu_offline_update(*a)
      end
    end
    """
    // MARK: 빠른 저장/불러오기 (빌드 49, Freezer/Scoop.swift)

    static let scoopScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-scoop.rb")
    static let scoopRequestFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-quick-req")
    static let scoopResultFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-quick-res")

    /// 빙수가 요청 파일에 "save <번호> [칸 파일 이름]"·"load <번호> [칸 파일 이름]" 을 쓰면, 맵 장면이 한 프레임을 시작할 때(Scene_Map#update 맨 앞,
    /// 장면의 맨 위 루프에서만 불린다) 게임 자신의 저장 코드로 빙수 전용 파일에 저장하거나 그 파일에서 불러온다.
    /// 파일은 빠른 저장 파일(BINGSU_QUICK_FILE)과 같은 폴더의 `Bingsu-quick.*`·`Bingsu-state-NN.*` 만 (다른 이름이면 빠른 저장 파일).
    /// 답은 답 파일에 "<번호> <결과>". 이벤트·메시지·이동 중이면 45프레임까지 기다렸다가 "busy …".
    /// 게임별 저장 코드:
    /// - Essentials v19~21: `Game.save(경로)` / `Game.load(SaveData.read_from_file(경로))`
    /// - Essentials v16~18: `pbSave`(저장 파일 이름 함수 `RTP.getSaveFileName` 을 잠깐 빙수 파일로 돌림) / 불러오기 화면의 이어하기와 같은 순서
    /// - VX Ace: `DataManager.make_save_header`·`make_save_contents` / `extract_save_contents`·`reload_map_if_updated`·`on_after_load`
    /// - VX: `Scene_File#write_save_data`·`read_save_data`, XP: `Scene_Save#write_save_data`·`Scene_Load#read_save_data`
    /// 맵 장면 감싸기는 첫 요청 때 건다(게임 스크립트가 다 읽힌 뒤). Ruby 1.8 문법 안에서만 쓴다
    private static let scoopScript = #"""
    # 빙수: 빠른 저장/불러오기 (BrassBowlEngine.scoopScript)
    module BingsuScoop
      REQ = ENV["BINGSU_QUICK_REQ"].to_s
      RES = ENV["BINGSU_QUICK_RES"].to_s
      FILE = ENV["BINGSU_QUICK_FILE"].to_s
      LIMIT = 45
      @pending = nil
      @why = nil
      @wait = 0
      @n = 0
      @data = nil
      @in_main = false
      @jumping = false
      @tries = 0
      @fiber = nil
      @born = nil
      @busy = false
      @hooked = false
      @rtp_hooked = false
      @redirect = false
      @file = FILE

      def self.file
        @file
      end

      # 요청의 칸 파일 이름 → 빠른 저장 파일과 같은 폴더의 경로. 빙수 칸 이름이 아니면 빠른 저장 파일
      def self.slot_file(name)
        n = name.to_s.strip
        ext = File.extname(FILE)
        return FILE unless n =~ /\ABingsu-(?:quick|auto(?:-\d\d)?|state-\d\d)(\.[a-z0-9]+)\z/ && $1 == ext
        File.join(File.dirname(FILE), n)
      end

      def self.redirect
        @redirect
      end

      def self.tmp
        @file + ".tmp"
      end

      def self.log(s)
        System.puts("[bingsu] quick #{s}") if defined?(System) && System.respond_to?(:puts)
      rescue Exception
      end

      def self.answer(text)
        p = @pending
        @pending = nil
        @why = nil
        return unless p
        File.open(RES + ".tmp", "w") { |f| f.write("#{p[1]} #{text}") }
        File.rename(RES + ".tmp", RES)
        log("#{p[0]} #{text}")
      rescue Exception
      end

      # Graphics.update 마다: 요청을 받아 두고, 맵 장면이 받아 가지 않으면(메뉴·전투·메시지 중) 거절한다
      def self.tick
        return if @busy || REQ.empty?
        @n += 1
        if @pending
          @wait += 1
          leave = @pending[0] == "load" && leave?
          throw :bingsu_scoop_load if leave
          answer("busy #{@why || 'scene'}") if @pending && !@jumping && @wait > LIMIT
          return
        end
        return unless @n % 6 == 0
        return unless File.exist?(REQ)
        s = File.read(REQ).to_s.strip
        File.delete(REQ) rescue nil
        op, id, name = s.split(" ", 3)
        return unless op == "save" || op == "load"
        @pending = [op, id.to_s]
        @file = slot_file(name)
        @wait = 0
        @why = nil
        @data = nil
        @jumping = false
        @tries = 0
        hook_map
      rescue Exception
        @pending = nil
      end

      # 앞쪽에 이미 prepend 된 모듈이 있는지 본다 (Ruby 1.8·1.9 는 false).
      # - 이미 prepend 된 게임(포켓몬 파티! 032·043)에 alias 를 걸면 무한 재귀 → prepend 사용
      # - prepend 가 없는데 우리가 먼저 prepend 하면, 뒤늦게 게임이 alias 를 걸 때(포켓몬 Z 한글 패치)
      #   거꾸로 무한 재귀(SystemStackError) → alias_method 사용 (alias 뒤의 alias·prepend 는 둘 다 안전)
      def self.prepended?(klass, meth)
        return false unless klass.respond_to?(:prepend, true)
        owner = klass.instance_method(meth).owner
        a = klass.ancestors
        oi = a.index(owner)
        ki = a.index(klass)
        oi && ki && oi < ki
      rescue Exception
        false
      end

      def self.hook_map
        return if @hooked || !defined?(Scene_Map) || !has(Scene_Map, :update)
        @hooked = true
        if prepended?(Scene_Map, :update)
          Scene_Map.send(:prepend, BingsuScoopMap) unless Scene_Map.ancestors.include?(BingsuScoopMap)
        else
          Scene_Map.class_eval do
            alias_method :bingsu_scoop_update, :update
            def update(*a)
              return if BingsuScoop.on_map(self)
              bingsu_scoop_update(*a)
            end
          end
        end
      end

      def self.has(c, m)
        c.method_defined?(m) || c.private_method_defined?(m)
      end

      def self.on?(o, m)
        return false if o.nil? || !o.respond_to?(m)
        o.send(m) ? true : false
      rescue Exception
        false
      end

      # 게임의 저장 코드 종류
      def self.kind
        if defined?(SaveData) && defined?(Game) && Game.respond_to?(:save) && Game.respond_to?(:load) &&
           SaveData.respond_to?(:read_from_file)
          "ess_new"
        elsif defined?(PokemonGlobalMetadata) && has(Object, :pbSave) && defined?(RTP) && RTP.respond_to?(:getSaveFileName)
          "ess_old"
        elsif defined?(DataManager) && DataManager.respond_to?(:make_save_contents) && DataManager.respond_to?(:extract_save_contents)
          "ace"
        elsif defined?(Scene_File) && has(Scene_File, :write_save_data) && has(Scene_File, :read_save_data)
          "vx"
        elsif defined?(Scene_Save) && defined?(Scene_Load) && has(Scene_Save, :write_save_data) && has(Scene_Load, :read_save_data)
          "xp"
        end
      end

      # 저장해도 되는가: 맵 장면이 지금 장면이고, 이벤트·메시지·장소 이동·메뉴 호출·이동 중이 아니고, 저장 금지가 아님
      def self.blocked(op, scene)
        if defined?(SceneManager) && SceneManager.respond_to?(:scene)
          return "scene" unless SceneManager.scene.equal?(scene)
          return "scene" if on?(SceneManager, :scene_changing?)
        else
          return "scene" unless $scene.equal?(scene)
        end
        return "event" if $game_map.respond_to?(:interpreter) && on?($game_map.interpreter, :running?)
        return "event" if $game_system.respond_to?(:map_interpreter) && on?($game_system.map_interpreter, :running?)
        return "event" if on?($game_message, :busy?) || on?($game_message, :visible)
        return "event" if starting
        # Essentials: 주인공(트레이너)이 아직 없으면 시작 연출 중이다 (안내문·이름 정하기 등은 병렬 이벤트로 돌기도 한다)
        if defined?(PokemonGlobalMetadata)
          return "event" if $PokemonGlobal.nil? || ($Trainer.nil? && (!defined?($player) || $player.nil?))
          # 저장은 게임 메뉴 안에 있다. 게임이 메뉴를 막아 둔 동안(시작 연출 등)은 저장하지 않는다
          return "disabled" if op == "save" && on?($game_system, :menu_disabled)
        end

        %w(message_window_showing player_transferring transition_processing battle_calling shop_calling name_calling
           menu_calling save_calling debug_calling in_menu in_battle next_scene to_title).each do |m|
          return "event" if on?($game_temp, m)
        end
        return "event" if on?($game_player, :transfer?) || on?($game_player, :move_route_forcing)
        return "event" if on?($game_party, :in_battle)
        return "move" if on?($game_player, :moving?)
        return "disabled" if op == "save" && on?($game_system, :save_disabled)
        nil
      end

      # 자동 실행 이벤트 사이의 빈 프레임: 해석기는 쉬지만 다음 이벤트가 곧 시작한다
      # (맵 이벤트가 시작 대기 중이거나 자동 실행, 또는 스위치가 켜진 자동 실행 공통 이벤트)
      def self.starting
        if $game_map.respond_to?(:events) && $game_map.events.is_a?(Hash)
          $game_map.events.each_value do |e|
            return true if on?(e, :starting)
            return true if e.respond_to?(:trigger) && e.trigger == 3 && !on?(e, :erased)
          end
        end
        if defined?($data_common_events) && $data_common_events.is_a?(Array) && $game_switches
          $data_common_events.each do |c|
            next if c.nil? || !c.respond_to?(:trigger) || !c.respond_to?(:switch_id)
            return true if c.trigger == 1 && $game_switches[c.switch_id]
          end
        end
        false
      rescue Exception
        false
      end

      # 맵 장면 update 맨 앞. 불러왔으면 true (그 프레임의 원래 update 는 건너뛴다)
      def self.on_map(scene)
        return false if @pending.nil? || @busy || @jumping
        op = @pending[0]
        why = blocked(op, scene)
        if why
          @why = why
          answer("busy disabled") if why == "disabled"
          return false
        end
        k = kind
        unless k
          answer("unsupported")
          return false
        end
        @busy = true
        if op == "save"
          answer(save(k) ? "ok #{k}" : "error save #{k}")
          return false
        end
        unless File.exist?(@file)
          answer("none")
          return false
        end
        load(k)
        answer("ok #{k}")
        true
      rescue Exception => e
        File.delete(tmp) rescue nil
        answer("error #{e.class}: #{e.message}".gsub(/\s+/, " ")[0, 160])
        false
      ensure
        @busy = false
      end

      # Essentials v16~18 의 pbSave 는 저장 파일 이름을 RTP.getSaveFileName("Game….rxdata") 로 정한다. 저장하는 동안만 빙수 파일로
      def self.hook_rtp
        return if @rtp_hooked
        @rtp_hooked = true
        class << RTP
          alias_method :bingsu_scoop_save_name, :getSaveFileName
          def getSaveFileName(name)
            return BingsuScoop.tmp if BingsuScoop.redirect && name.to_s =~ /\AGame(_\d+)?\.rxdata\z/i
            bingsu_scoop_save_name(name)
          end
        end
      end

      # 옛 Essentials 의 pbSave 는 저장 칸 말고도 작은 파일을 건드린다 (Pokemon Z: 게임 폴더의 LastSave.dat = "이어하기"가 고를 칸).
      # 빠른 저장이 게임 쪽 기록을 바꾸지 않게, 게임 폴더·저장 폴더 맨 위의 작은 파일을 저장 전 그대로 되돌린다
      def self.snapshot_dirs
        d = [Dir.pwd]
        d << File.dirname(RTP.bingsu_scoop_save_name("Game.rxdata")) rescue nil
        d.compact.uniq.select { |x| File.directory?(x) }
      end

      def self.snapshot
        files = {}
        snapshot_dirs.each do |dir|
          Dir.glob(File.join(dir, "*")).each do |f|
            next unless File.file?(f) && File.size(f) <= 65536
            files[f] = (File.open(f, "rb") { |x| x.read } rescue nil)
          end
        end
        files
      rescue Exception
        nil
      end

      def self.restore(files)
        return unless files
        snapshot_dirs.each do |dir|
          Dir.glob(File.join(dir, "*")).each do |f|
            next if f == tmp || f == @file || !File.file?(f)
            if files.key?(f)
              old = files[f]
              File.open(f, "wb") { |x| x.write(old) } if old && (File.size(f) != old.size || File.open(f, "rb") { |x| x.read } != old)
            elsif File.size(f) <= 65536
              File.delete(f) # 빠른 저장이 새로 만든 작은 파일
            end
          end
        end
      rescue Exception
      end

      def self.save(k)
        File.delete(tmp) if File.exist?(tmp)
        ok = true
        case k
        when "ess_new"
          if SaveData.respond_to?(:get_full_path) && multi_save?
            # 여러 칸 저장 플러그인(Auto Multi Save 등): Game.save(칸 이름, 자동) 이 칸 이름으로 경로를 만든다.
            # 그 경로 함수를 잠깐 빙수 임시 파일로 돌리고, 자동 저장으로 불러 게임의 "지금 칸"은 그대로 둔다
            ok = multi_save
          else
            begin
              ok = Game.save(tmp)
            rescue ArgumentError
              raise unless SaveData.respond_to?(:filename_from_index) && SaveData.respond_to?(:save_to_file)
              ok = index_save
            end
          end
        when "ess_old"
          hook_rtp
          keep = snapshot
          @redirect = true
          begin
            ok = send(:pbSave)
          ensure
            @redirect = false
            restore(keep)
          end
        when "ace"
          File.open(tmp, "wb") do |f|
            $game_system.on_before_save
            Marshal.dump(DataManager.make_save_header, f)
            Marshal.dump(DataManager.make_save_contents, f)
          end
        when "vx"
          File.open(tmp, "wb") { |f| Scene_File.allocate.send(:write_save_data, f) }
        when "xp"
          File.open(tmp, "wb") { |f| Scene_Save.allocate.send(:write_save_data, f) }
        end
        return false unless ok && File.exist?(tmp) && File.size(tmp) > 0
        File.rename(tmp, @file)
        BingsuCard.later(@file) if defined?(BingsuCard)
        true
      end

      # Game.save 가 칸 번호를 받아 경로를 스스로 만드는 게임 (HGSS Multi-Save: 소원의 별).
      # 파일을 쓰는 SaveData.save_to_file 의 경로만 저장하는 동안 빙수 임시 파일로 돌린다. 게임의 저장 칸 파일은 건드리지 않고,
      # 게임이 적어 두는 "지금 칸" 번호도 쓰기 전에 되돌린다
      def self.index_save
        SaveData.singleton_class.send(:prepend, BingsuScoopIndex) unless SaveData.is_a?(BingsuScoopIndex)
        st = $stats
        has = st.respond_to?(:save_filename_number) && st.respond_to?(:save_filename_number=)
        @index_keep = has ? st.save_filename_number : nil
        @indexing = true
        begin
          Game.save(@index_keep.is_a?(Integer) ? @index_keep : 0)
        ensure
          @indexing = false
          index_back
        end
      end

      def self.indexing
        @indexing
      end

      def self.index_back
        $stats.save_filename_number = @index_keep if $stats.respond_to?(:save_filename_number=)
      end

      # Game.save 첫 인자가 경로가 아니라 칸 이름인 게임 (Essentials 여러 칸 저장 플러그인)
      def self.multi_save?
        defined?(SaveData::MANUAL_SLOTS) || defined?(SaveData::AUTO_SLOTS) ? true : false
      end

      def self.multi_save
        t = tmp
        sd = class << SaveData; self; end
        if prepended?(sd, :get_full_path)
          sd.send(:prepend, BingsuScoopPath) unless SaveData.is_a?(BingsuScoopPath)
          return Game.save(:bingsu_scoop, true)
        end
        sd.send(:alias_method, :bingsu_scoop_full_path, :get_full_path)
        sd.send(:define_method, :get_full_path) { |f| f == :bingsu_scoop ? t : bingsu_scoop_full_path(f) }
        begin
          Game.save(:bingsu_scoop, true)
        ensure
          sd.send(:alias_method, :get_full_path, :bingsu_scoop_full_path)
          sd.send(:remove_method, :bingsu_scoop_full_path)
        end
      end

      def self.load(k)
        case k
        when "ess_new"
          data = @data || SaveData.read_from_file(@file)
          old = $scene
          log("load before #{where}")
          # v20+ 의 load_all_values 는 이미 불러온 값을 건너뛴다. 게임 중에는 모두 불러온 상태라 그대로면 아무것도 안 바뀐다
          # (어나더 레드 2026-11-22: 불러오기 "ok" 인데 맵·좌표가 그대로). 타이틀로 돌아갈 때처럼 먼저 풀어 둔다 (설정 같은 시작값은 그대로)
          SaveData.mark_values_as_unloaded if SaveData.respond_to?(:mark_values_as_unloaded)
          reload_bootup_values
          $game_temp = Game_Temp.new
          Game.load(data)
          resume_sound
          log("load after #{where}")
          dispose_as_self(old)
        when "ess_old"
          old = $scene
          load_old
          resume_sound
          dispose_as_self(old)
        when "ace"
          contents = nil
          File.open(@file, "rb") { |f| Marshal.load(f); contents = Marshal.load(f) }
          $game_temp = Game_Temp.new
          DataManager.extract_save_contents(contents)
          DataManager.reload_map_if_updated if DataManager.respond_to?(:reload_map_if_updated)
          Sound.play_load if defined?(Sound) && Sound.respond_to?(:play_load)
          $game_system.on_after_load if $game_system.respond_to?(:on_after_load)
          SceneManager.goto(Scene_Map)
        when "vx"
          sf = Scene_File.allocate
          $game_temp = Game_Temp.new
          File.open(@file, "rb") { |f| sf.send(:read_save_data, f) }
          Sound.play_load if defined?(Sound) && Sound.respond_to?(:play_load)
          bgm = sf.instance_variable_get(:@last_bgm)
          bgs = sf.instance_variable_get(:@last_bgs)
          bgm.play if bgm.respond_to?(:play)
          bgs.play if bgs.respond_to?(:play)
          $scene = Scene_Map.new
        when "xp"
          $game_temp = Game_Temp.new
          File.open(@file, "rb") { |f| Scene_Load.allocate.send(:read_save_data, f) }
          $game_system.se_play($data_system.load_se) if $data_system.respond_to?(:load_se)
          $game_system.bgm_play($game_system.playing_bgm)
          $game_system.bgs_play($game_system.playing_bgs)
          $game_map.update
          $scene = Scene_Map.new
        end
      end

      # 맵 화면에서 불러오면 새 Scene_Map 이 $scene 에 들어간 채로 예전 Scene_Map 이 정리(dispose)된다.
      # Essentials v20+ 의 Spriteset_Map#dispose 는 $scene.map_renderer 를 쓰는데 새 장면에는 아직 없어
      # NoMethodError 로 엔진이 끝났다 (어나더 레드, 2026-11-22). 예전 장면이 정리되는 동안만 $scene 을 그 장면으로 돌려 둔다
      def self.dispose_as_self(old)
        return unless defined?(Scene_Map) && old.is_a?(Scene_Map) && !old.equal?($scene)
        class << old
          def dispose
            cur = $scene
            $scene = self
            super
          ensure
            $scene = cur
          end
        end
      rescue StandardError
      end

      # 진단 로그용: 지금 장면·맵·주인공 자리
      def self.where
        m = $game_map.respond_to?(:map_id) ? $game_map.map_id : "?"
        x = $game_player.respond_to?(:x) ? $game_player.x : "?"
        y = $game_player.respond_to?(:y) ? $game_player.y : "?"
        "map=#{m} xy=#{x},#{y}"
      rescue Exception
        "?"
      end

      # Essentials v16~18: pbSave 가 쓴 순서 그대로 읽고, 불러오기 화면의 "이어하기" 와 같은 순서로 맞춘다.
      # 다 읽고 모양을 확인한 뒤에만 지금 게임 객체를 바꾼다
      def self.read_old
        objs = []
        File.open(@file, "rb") { |f| objs << Marshal.load(f) until f.eof? }
        trainer, frames, sys, psys, mapid, sw, var, ssw, screen, factory, player, global, pmap, bag, storage = objs
        unless objs.length >= 15 && frames.is_a?(Integer) && sys.is_a?(Game_System) && mapid.is_a?(Integer) &&
               sw.is_a?(Game_Switches) && var.is_a?(Game_Variables) && player.is_a?(Game_Player) && factory.respond_to?(:map)
          raise "unknown save layout #{objs.length}"
        end
        objs
      end

      def self.load_old
        objs = @data || read_old
        trainer, frames, sys, psys, mapid, sw, var, ssw, screen, factory, player, global, pmap, bag, storage = objs
        $PokemonTemp = PokemonTemp.new if defined?(PokemonTemp)
        $game_temp = Game_Temp.new
        $Trainer = trainer
        Graphics.frame_count = frames
        $game_system = sys
        $PokemonSystem = psys
        $game_switches = sw
        $game_variables = var
        $game_self_switches = ssw
        $game_screen = screen
        $MapFactory = factory
        $game_map = factory.map
        $game_player = player
        $PokemonGlobal = global
        $PokemonBag = bag
        $PokemonStorage = storage
        magic = $data_system.respond_to?(:magic_number) ? $data_system.magic_number : $data_system.version_id
        if $game_system.magic_number != magic || (global.respond_to?(:safesave) && global.safesave)
          send(:pbMapInterpreter).setup(nil, 0) if has(Object, :pbMapInterpreterRunning?) && send(:pbMapInterpreterRunning?)
          $MapFactory.setup($game_map.map_id)
          $game_player.center($game_player.x, $game_player.y)
        else
          $MapFactory.setMapChanged($game_map.map_id)
        end
        $PokemonMap = pmap
        if defined?(PokemonEncounters)
          $PokemonEncounters = PokemonEncounters.new
          $PokemonEncounters.setup($game_map.map_id)
        end
        send(:pbAutoplayOnSave) if has(Object, :pbAutoplayOnSave)
        $game_map.update
        $PokemonMap.updateMap if $PokemonMap.respond_to?(:updateMap)
        $scene = Scene_Map.new
      end

      # 저장할 때 나오던 음악을 다시 튼다. 게임의 이어하기는 맵에 자동 재생 음악이 있을 때만 틀어,
      # 이벤트로 튼 음악만 있는 맵(Otherside 의 집)에서는 조용해지거나 앞 장면 음악이 남는다
      def self.resume_sound
        s = $game_system
        b = s.playing_bgm
        s.bgm_play(b) if b
        b = s.playing_bgs
        s.bgs_play(b) if b
      rescue StandardError
      end

      # 켤 때 한 번만 읽는 값($game_system 등)도 이 파일의 것으로 바꾼다. 그대로 두면 하던 이벤트(map_interpreter)·메뉴 금지가
      # 불러온 게임에 이어지고, 타이틀에서는 다른 세이브의 값이 섞인다. 게임 중이었다면 옵션($PokemonSystem)은 지금 것을 지킨다
      def self.reload_bootup_values
        playing = $scene.is_a?(Scene_Map)
        list = SaveData.instance_variable_get(:@values)
        return unless list.respond_to?(:each)
        list.each do |v|
          next unless v.respond_to?(:mark_as_unloaded) && v.respond_to?(:id)
          v.mark_as_unloaded unless playing && v.id == :pokemon_system
        end
      end

      # ---- 아무 장면에서나 불러오기 (Essentials) ----
      # 이 부분도 Ruby 1.8(옛 Essentials)과 3.1 양쪽에서 돈다: prepend·Fiber·compare_by_identity 를 바로 쓰지 않는다

      # Essentials 의 큰 고리는 `$scene.main until $scene.nil?` 다. $scene 에 들어오는 장면마다 main 을 감싸 둔다
      def self.watch(scene)
        return if scene.nil? || !defined?(PokemonGlobalMetadata) || !scene.respond_to?(:main)
        # 첫 장면(타이틀)보다 먼저 만들어진 그림은 게임이 끝까지 쓰는 것이다 (맵 뷰포트 등)
        @born = drawables if @born.nil?
        return if scene.instance_variable_get(:@bingsu_scoop_watched)
        single = class << scene; self; end
        if single.respond_to?(:prepend, true)
          # 게임이 장면 하나에 main 을 따로 정의하기도 한다. 그보다 앞에 오게 prepend
          single.send(:prepend, BingsuScoopMain)
        else
          own = scene.singleton_methods(false).map { |m| m.to_s }.include?("main")
          single.send(:alias_method, :bingsu_scoop_main, :main) if own
          if own
            def scene.main(*a)
              BingsuScoop.around_main { bingsu_scoop_main(*a) }
            end
          else
            def scene.main(*a)
              BingsuScoop.around_main { super(*a) }
            end
          end
        end
        scene.instance_variable_set(:@bingsu_scoop_watched, true)
      rescue StandardError => e
        log("watch #{e.class}: #{e.message}")
      end

      def self.fiber
        defined?(Fiber) && Fiber.respond_to?(:current) ? Fiber.current : nil
      end

      # 가장 바깥 main 에서만 받는다 (장면 안에서 다른 장면의 main 을 부르는 게임이 있다)
      def self.around_main
        return yield if @in_main
        @in_main = true
        @fiber = fiber
        jumped = true
        result = nil
        begin
          catch(:bingsu_scoop_load) do
            result = yield
            jumped = false
          end
        ensure
          @in_main = false
        end
        jump_load if jumped
        result
      end

      # 지금 장면에서 빠져나갈까. 맵 장면이 받아 갈 틈(3프레임)을 준 뒤다.
      # throw 는 게임의 rescue 에 걸리지 않고 ensure 는 지나간다. ensure 가 막으면 다음 프레임에 다시 한다
      def self.leave?
        return false if !@in_main || @wait <= 3
        return false unless fiber.equal?(@fiber)
        k = kind
        return false unless k == "ess_new" || k == "ess_old"
        unless @jumping
          return false unless prepare(k)
          log("load leave #{$scene.class} #{where}")
          @jumping = true
        end
        @tries += 1
        return true if @tries <= 30
        @jumping = false
        @data = nil
        answer("busy stuck")
        false
      end

      # 지금 상태를 버리기 전에 파일을 다 읽고 확인한다. 못 읽으면 게임은 그대로 이어진다
      def self.prepare(k)
        unless File.exist?(@file)
          answer("none")
          return false
        end
        if k == "ess_new"
          d = SaveData.read_from_file(@file)
          raise "empty save" unless d.is_a?(Hash) && !d.empty?
          raise "invalid save" if SaveData.respond_to?(:valid?) && !SaveData.valid?(d)
          @data = d
        else
          @data = read_old
        end
        true
      rescue StandardError, ScriptError => e
        @data = nil
        answer("error #{e.class}: #{e.message}".gsub(/\s+/, " ")[0, 160])
        false
      end

      def self.jump_load
        @busy = true
        k = kind
        quiet
        Graphics.freeze
        load(k)
        sweep
        log("load after #{where}")
        answer("ok #{k} jump")
      rescue StandardError, ScriptError => e
        # 이미 이전 장면을 버렸다. 타이틀로 돌려보낸다
        sweep
        answer("error #{e.class}: #{e.message}".gsub(/\s+/, " ")[0, 160])
        $scene = send(:pbCallTitle)
      ensure
        @busy = false
        @jumping = false
        @data = nil
      end

      # 이전 장면의 소리·글자 입력·화면 밝기
      def self.quiet
        [:bgm_stop, :bgs_stop, :me_stop, :se_stop].each { |m| (Audio.send(m) rescue nil) }
        (Input.text_input = false) rescue nil
        (Graphics.brightness = 255) rescue nil
        BingsuEntry.scene = nil if defined?(BingsuEntry)
      rescue StandardError
      end

      def self.kinds
        [:Sprite, :Plane, :Window, :Tilemap, :Viewport].select { |n| Object.const_defined?(n) }.map { |n| Object.const_get(n) }
      end

      # 번호 → 그림. 그림을 함께 들고 있어 번호가 다시 쓰이지 않는다
      def self.drawables
        out = {}
        kinds.each { |c| ObjectSpace.each_object(c) { |o| out[o.__id__] = o } }
        out
      end

      # 버린 장면이 남긴 그림을 치운다. 첫 장면 전부터 있던 것은 그대로 두고, 전역·모듈이 지금도 들고 있는 것은
      # 나중에 다시 쓸 수 있으므로 없애지 않고 숨기기만 한다
      def self.sweep
        all = drawables
        held = held_drawables
        kinds.each do |c|
          drop = c.instance_method(:dispose)
          all.each do |id, o|
            next unless o.is_a?(c)
            next if @born && @born.has_key?(id)
            begin
              next if o.disposed?
              if !held[id]
                # 게임이 덧씌운 정리(안에 든 그림까지)를 먼저, 그래도 남으면 엔진 것으로
                (o.dispose rescue nil)
                drop.bind(o).call
              elsif c.name == "Viewport"
                o.color = Color.new(0, 0, 0, 0)
                o.tone = Tone.new(0, 0, 0, 0)
              else
                o.visible = false
              end
            rescue StandardError
            end
          end
        end
      rescue StandardError => e
        log("sweep #{e.class}: #{e.message}")
      end

      def self.held_drawables
        found = {}
        seen = {}
        list = []
        global_variables.each do |g|
          next if g.to_s == "$scene" || g.to_s !~ /\A\$[A-Za-z_]\w+\z/
          list << (eval(g.to_s) rescue nil)
        end
        ObjectSpace.each_object(Module) do |m|
          next if m.equal?(self) || (m.respond_to?(:singleton_class?) && m.singleton_class?)
          m.instance_variables.each { |v| list << m.instance_variable_get(v) }
          names = (m.class_variables(false) rescue m.class_variables)
          names.each { |v| list << (m.send(:class_variable_get, v) rescue nil) }
        end
        types = kinds
        4.times do
          nxt = []
          list.each do |o|
            case o
            when nil, true, false, Numeric, String, Symbol, Module, Proc, Method then next
            end
            next unless Object === o
            next if seen[o.__id__]
            seen[o.__id__] = o
            found[o.__id__] = true if types.any? { |c| c === o }
            if o.is_a?(Array)
              nxt.concat(o) if o.length <= 500
            elsif o.is_a?(Hash)
              nxt.concat(o.values) if o.length <= 500
            else
              o.instance_variables.each { |v| nxt << o.instance_variable_get(v) }
            end
          end
          list = nxt
        end
        found
      end
    end

    # 장면의 main 에 끼어들 모듈 (prepend 를 쓸 수 있는 Ruby 에서만, 위 watch)
    module BingsuScoopMain
      def main(*a)
        BingsuScoop.around_main { super }
      end
    end

    # 여러 칸 저장 플러그인의 경로에 끼어들 모듈 (이미 prepend 를 쓰는 게임에서만, 위 multi_save)
    module BingsuScoopPath
      def get_full_path(f)
        f == :bingsu_scoop ? BingsuScoop.tmp : super
      end
    end

    # 칸 번호를 받는 게임의 파일 쓰기에 끼어들 모듈 (위 index_save)
    module BingsuScoopIndex
      def save_to_file(path)
        return super unless BingsuScoop.indexing
        BingsuScoop.index_back
        super(BingsuScoop.tmp)
      end
    end

    # Scene_Map#update 에 끼어들 모듈 (prepend 를 쓸 수 있는 Ruby 에서만, 위 hook_map)
    module BingsuScoopMap
      def update(*a)
        return if BingsuScoop.on_map(self)
        super
      end
    end

    class << Graphics
      alias_method :bingsu_scoop_gupdate, :update
      def update(*a)
        BingsuScoop.tick
        bingsu_scoop_gupdate(*a)
      end
    end

    trace_var(:$scene, proc { |s| BingsuScoop.watch(s) })
    """#

    // MARK: 세이브 카드 (빌드 49, Freezer/SaveCard.swift)

    static let cardScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-card.rb")

    /// 게임이 세이브 파일을 쓸 때(게임 자신의 저장, 빙수 상태 저장 모두) 옆 정보를 남긴다: 맵 이름·플레이 시간·파티 캐릭터
    /// (Essentials 는 트레이너·배지·포켓몬), 캐릭터 그림·포켓몬 아이콘 한 칸씩, 메뉴가 덮기 전 마지막 맵 화면.
    /// 그림은 게임 안에서 잘라 쓰므로 암호화 묶음(Game.rgss2a 등) 게임도 된다. 쓰는 자리는 임시 폴더 `bingsu-cards/`(BINGSU_CARD_DIR,
    /// 울타리 쓰기 허용) 이고, 빙수가 `SaveCard.ingest` 로 이 게임 자리로 옮긴다. 파일이 닫힌 뒤 쓰도록 다음 프레임에 처리한다.
    /// 맵 화면은 맵 장면 update 맨 앞에서 1초마다 떠 둔다 (Essentials 메뉴는 맵 장면 안에서 돌지만 그동안 update 는 불리지 않는다).
    /// 실패해도 게임에는 영향이 없게 모두 rescue. Ruby 1.8 문법 안에서만 쓴다
    private static let cardScript = #"""
    # 빙수: 세이브 카드 (BrassBowlEngine.cardScript)
    module BingsuCard
      DIR = ENV["BINGSU_CARD_DIR"].to_s
      @snap = nil
      @n = 0
      @frames = 0
      @queue = []
      @done = {}
      @maps = nil

      def self.log(s)
        System.puts("[bingsu] card #{s}") if defined?(System) && System.respond_to?(:puts)
      rescue Exception
      end

      def self.later(path)
        @queue << path.to_s if path
      rescue Exception
      end

      # Graphics.update 마다: 훅 걸기(스크립트가 다 읽힌 뒤 몇 번 다시 시도), 쌓인 세이브 처리
      def self.tick
        return if DIR.empty?
        @frames += 1
        install if @frames % 60 == 1 && @frames < 6000
        unless @queue.empty?
          q = @queue.uniq
          @queue = []
          q.each { |p| note(p) }
        end
      rescue Exception => e
        log("tick #{e.class}")
      end

      def self.map_frame
        @n += 1
        return unless @n % 60 == 1 && Graphics.respond_to?(:snap_to_bitmap)
        old = @snap
        @snap = Graphics.snap_to_bitmap
        old.dispose if old && !old.disposed?
      rescue Exception
      end

      def self.has(c, m)
        c.method_defined?(m) || c.private_method_defined?(m)
      end

      def self.prepended?(klass, meth)
        return false unless klass.respond_to?(:prepend, true)
        owner = klass.instance_method(meth).owner
        a = klass.ancestors
        oi = a.index(owner)
        ki = a.index(klass)
        oi && ki && oi < ki
      rescue Exception
        false
      end

      def self.single(o)
        class << o; self; end
      end

      # 게임의 저장 함수를 감싼다. 이미 prepend 된 함수에 alias 를 걸면 게임 모듈의 super 가 우리 함수로 돌아와
      # 끝없이 돈다(배틀 오페라 iPhone 판, SystemStackError). 그런 게임은 아래 BingsuCard… 모듈을 prepend 한다
      def self.install
        if !@done[:map] && defined?(Scene_Map) && has(Scene_Map, :update)
          @done[:map] = true
          # 이미 prepend 된 게임만 prepend, 아니면 alias (BingsuScoop.prepended? 주석 참고)
          if prepended?(Scene_Map, :update)
            Scene_Map.send(:prepend, BingsuCardMap) unless Scene_Map.ancestors.include?(BingsuCardMap)
          else
            Scene_Map.class_eval do
              alias_method :bingsu_card_update, :update
              def update(*a)
                BingsuCard.map_frame
                bingsu_card_update(*a)
              end
            end
          end
        end
        # XP·VX: Scene_Save#write_save_data(file) / Scene_File#write_save_data(file)
        [:Scene_Save, :Scene_File].each do |cn|
          next if @done[cn] || !Object.const_defined?(cn)
          c = Object.const_get(cn)
          next unless c.instance_methods(false).map { |m| m.to_s }.include?("write_save_data") ||
                      c.private_instance_methods(false).map { |m| m.to_s }.include?("write_save_data")
          @done[cn] = true
          if prepended?(c, :write_save_data)
            c.send(:prepend, BingsuCardWrite)
          else
            c.class_eval do
              alias_method :bingsu_card_write, :write_save_data
              def write_save_data(file, *a)
                r = bingsu_card_write(file, *a)
                BingsuCard.later(file.path) if file.respond_to?(:path)
                r
              end
            end
          end
        end
        # VX Ace: DataManager.save_game_without_rescue(index)
        if !@done[:ace] && defined?(DataManager) && DataManager.respond_to?(:save_game_without_rescue) && DataManager.respond_to?(:make_filename)
          @done[:ace] = true
          if prepended?(single(DataManager), :save_game_without_rescue)
            single(DataManager).send(:prepend, BingsuCardAce)
          else
            class << DataManager
              alias_method :bingsu_card_save, :save_game_without_rescue
              def save_game_without_rescue(index)
                r = bingsu_card_save(index)
                BingsuCard.later(make_filename(index)) if r
                r
              end
            end
          end
        end
        # Essentials v19~21: Game.save(경로 = SaveData::FILE_PATH, safe: …)
        if !@done[:ess_new] && defined?(Game) && Game.respond_to?(:save) && defined?(SaveData)
          @done[:ess_new] = true
          if prepended?(single(Game), :save)
            single(Game).send(:prepend, BingsuCardGame)
          else
            class << Game
              alias_method :bingsu_card_gsave, :save
              def save(*a, &b)
                r = bingsu_card_gsave(*a, &b)
                f = BingsuCard.ess_path(a.first)
                BingsuCard.later(f) if r && f
                r
              end
              send(:ruby2_keywords, :save) if respond_to?(:ruby2_keywords, true)
            end
          end
        end
        # Essentials v16~18: pbSave → RTP.getSaveFileName("Game.rxdata")
        if !@done[:ess_old] && !@done[:ess_new] && defined?(PokemonGlobalMetadata) && has(Object, :pbSave) && defined?(RTP) &&
           RTP.respond_to?(:getSaveFileName)
          @done[:ess_old] = true
          if prepended?(Object, :pbSave)
            Object.send(:prepend, BingsuCardOld)
          else
            Object.class_eval do
              alias_method :bingsu_card_pbsave, :pbSave
              def pbSave(*a)
                r = bingsu_card_pbsave(*a)
                redirect = defined?(BingsuScoop) && BingsuScoop.respond_to?(:redirect) && BingsuScoop.redirect
                BingsuCard.later(RTP.getSaveFileName("Game.rxdata")) if r && !redirect
                r
              end
            end
          end
        end
      rescue Exception => e
        log("install #{e.class}: #{e.message}")
      end

      # Essentials Game.save 인자 → 세이브 파일 경로. 여러 칸 저장 플러그인은 칸 이름(없으면 지금 칸)을 받는다
      def self.ess_path(arg)
        return nil if defined?(BingsuScoop) && BingsuScoop.respond_to?(:indexing) && BingsuScoop.indexing   # 빠른 저장: 카드는 빠른 저장이 남긴다
        if SaveData.respond_to?(:filename_from_index) && defined?(SaveData::DIRECTORY) && (arg.nil? || arg.is_a?(Integer))
          return SaveData::DIRECTORY + SaveData.filename_from_index(arg || 0)
        end
        if SaveData.respond_to?(:get_full_path) && (defined?(SaveData::MANUAL_SLOTS) || defined?(SaveData::AUTO_SLOTS))
          slot = arg.nil? ? on(trainer, :save_slot) : arg
          return slot ? SaveData.get_full_path(slot) : nil
        end
        arg.is_a?(String) ? arg : (SaveData::FILE_PATH rescue nil)
      rescue Exception
        nil
      end

      def self.on(o, m)
        o && o.respond_to?(m) ? o.send(m) : nil
      rescue Exception
        nil
      end

      def self.clean(v)
        v.to_s.gsub(/[\t\r\n]/, " ")[0, 200]
      end

      def self.essentials?
        defined?(PokemonGlobalMetadata) ? true : false
      end

      def self.trainer
        t = nil
        t = $player if defined?($player) && $player
        t = $Trainer if t.nil? && defined?($Trainer)
        t
      end

      def self.map_name(id)
        n = nil
        if has(Object, :pbGetMapNameFromId)
          n = (send(:pbGetMapNameFromId, id) rescue nil)
        end
        if (n.nil? || n.to_s.empty?) && $game_map.respond_to?(:display_name)
          n = ($game_map.display_name rescue nil)
        end
        if n.nil? || n.to_s.empty?
          if @maps.nil?
            @maps = {}
            ["Data/MapInfos.rvdata2", "Data/MapInfos.rvdata", "Data/MapInfos.rxdata"].each do |f|
              begin
                @maps = load_data(f)
                break
              rescue Exception
              end
            end
          end
          mi = @maps[id] rescue nil
          n = mi.name if mi && mi.respond_to?(:name)
        end
        n
      end

      def self.info
        kv = {}
        id = on($game_map, :map_id)
        kv["map"] = clean(map_name(id)) if id
        play = nil
        play = $stats.play_time.to_i if defined?($stats) && $stats && $stats.respond_to?(:play_time)
        play = $game_system.playtime.to_i if play.nil? && $game_system.respond_to?(:playtime)
        play = Graphics.frame_count / Graphics.frame_rate if play.nil? && Graphics.frame_rate.to_i > 0
        kv["play"] = play.to_i.to_s if play
        chars = []
        if essentials?
          t = trainer
          if t
            kv["trainer"] = clean(on(t, :name))
            b = on(t, :badge_count) || on(t, :numbadges)
            kv["badges"] = b.to_i.to_s if b
            party = (on(t, :party) || [])[0, 6].compact
            kv["party"] = party.map { |pk| clean(on(pk, :species)) }.join(";")
          end
          c = on($game_player, :character_name)
          chars << [c, 0] if c && !c.empty?
        elsif $game_party.respond_to?(:members)
          $game_party.members[0, 4].each { |a| chars << [a.character_name, a.character_index] if a && a.character_name.to_s != "" }
        elsif $game_party.respond_to?(:actors)
          $game_party.actors[0, 4].each { |a| chars << [a.character_name, 0] if a && a.character_name.to_s != "" }
        end
        kv["chars"] = chars.map { |c| "#{clean(c[0]).gsub(/[|;]/, '')}|#{c[1].to_i}" }.join(";")
        [kv, chars]
      end

      # 캐릭터 그림 한 칸: XP·Essentials 4×4, VX·Ace 8명 시트(이름이 $ 로 시작하면 1명) — 아래를 보는 가운데 자세
      def self.crop_char(name, index, out)
        src = Bitmap.new("Graphics/Characters/" + name)
        xp4 = essentials? || !defined?(Game_Interpreter)
        if xp4
          w = src.width / 4; h = src.height / 4; x = 0; y = 0
        else
          single = name =~ /\A[!]?\$/
          w = single ? src.width / 3 : src.width / 12
          h = single ? src.height / 4 : src.height / 8
          i = single ? 0 : [[index.to_i, 0].max, 7].min
          x = ((i % 4) * 3 + 1) * w
          y = (i / 4) * 4 * h
        end
        b = Bitmap.new(w, h)
        b.blt(0, 0, src, Rect.new(x, y, w, h))
        b.to_file(out)
        b.dispose
        src.dispose
        true
      rescue Exception
        false
      end

      def self.crop_icon(pk, out)
        path = nil
        if defined?(GameData) && GameData.const_defined?(:Species) && GameData::Species.respond_to?(:icon_filename_from_pokemon)
          path = GameData::Species.icon_filename_from_pokemon(pk)
        elsif has(Object, :pbPokemonIconFile)
          path = send(:pbPokemonIconFile, pk)
        end
        return false if path.nil? || path.to_s.empty?
        src = Bitmap.new(path)
        side = [src.width, src.height].min
        b = Bitmap.new(side, side)
        b.blt(0, 0, src, Rect.new(0, 0, side, side))
        b.to_file(out)
        b.dispose
        src.dispose
        true
      rescue Exception
        false
      end

      def self.note(path)
        path = BingsuSaves.map(path) if defined?(BingsuSaves) && BingsuSaves.respond_to?(:map)
        path = File.expand_path(path.to_s)
        return if path =~ /\.tmp\z/ || !File.file?(path)
        Dir.mkdir(DIR) unless File.directory?(DIR)
        base = File.join(DIR, File.basename(path))
        kv, chars = info
        kv["file"] = path
        # 사진: 떠 둔 맵 화면, 없으면 지금 화면
        snap = (@snap && !@snap.disposed?) ? @snap : nil
        fresh = nil
        fresh = Graphics.snap_to_bitmap if snap.nil? && Graphics.respond_to?(:snap_to_bitmap)
        pic = snap || fresh
        (pic.to_file(base + ".photo.jpg") rescue nil) if pic
        fresh.dispose if fresh
        n = 0
        chars.each { |c| n += 1 if crop_char(c[0].to_s, c[1], "#{base}.c#{n}.png") }
        if essentials? && trainer
          m = 0
          ((on(trainer, :party) || [])[0, 6].compact).each { |pk| m += 1 if crop_icon(pk, "#{base}.p#{m}.png") }
        end
        File.open(base + ".txt.tmp", "w") { |f| kv.each { |k, v| f.write("#{k}\t#{v}\n") } }
        File.rename(base + ".txt.tmp", base + ".txt")
        log("#{File.basename(path)} map=#{kv['map']} chars=#{n}")
      rescue Exception => e
        log("note #{e.class}: #{e.message}")
      end
    end

    # 저장 함수에 끼어들 모듈들 (이미 prepend 를 쓰는 게임에서만, 위 install)
    module BingsuCardWrite
      def write_save_data(file, *a)
        r = super
        BingsuCard.later(file.path) if file.respond_to?(:path)
        r
      end
    end

    module BingsuCardAce
      def save_game_without_rescue(index)
        r = super
        BingsuCard.later(make_filename(index)) if r
        r
      end
    end

    module BingsuCardGame
      def save(*a, &b)
        r = super
        f = BingsuCard.ess_path(a.first)
        BingsuCard.later(f) if r && f
        r
      end
      send(:ruby2_keywords, :save) if respond_to?(:ruby2_keywords, true)
    end

    module BingsuCardOld
      def pbSave(*a)
        r = super
        redirect = defined?(BingsuScoop) && BingsuScoop.respond_to?(:redirect) && BingsuScoop.redirect
        BingsuCard.later(RTP.getSaveFileName("Game.rxdata")) if r && !redirect
        r
      end
    end

    # Scene_Map#update 에 끼어들 모듈 (prepend 를 쓸 수 있는 Ruby 에서만, 위 install)
    module BingsuCardMap
      def update(*a)
        BingsuCard.map_frame
        super
      end
    end

    class << Graphics
      alias_method :bingsu_card_gupdate, :update
      def update(*a)
        BingsuCard.tick
        bingsu_card_gupdate(*a)
      end
    end
    """#

    /// 빠른 저장/불러오기·상태 저장 칸 요청. 엔진이 돌고 있어야 답한다(일시정지 화면을 닫은 뒤 부른다). 8초 안에 답이 없으면 시간 초과
    func scoop(_ op: Scoop.Op, _ slot: Scoop.Slot = .quick, dish: Dish) async -> Scoop.Outcome {
        guard runningDishID != nil else { return .failed("not running") }
        let id = String(UUID().uuidString.prefix(8))
        let fm = FileManager.default
        try? fm.removeItem(at: Self.scoopResultFile)
        let name = Scoop.fileName(dish, slot) ?? ""
        do { try "\(op.rawValue) \(id) \(name)".write(to: Self.scoopRequestFile, atomically: true, encoding: .utf8) }
        catch { return .failed("request \(error.localizedDescription)") }
        for _ in 0..<80 {
            try? await Task.sleep(for: .milliseconds(100))
            guard let s = try? String(contentsOf: Self.scoopResultFile, encoding: .utf8) else { continue }
            let parts = s.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.first == id else { continue }
            try? fm.removeItem(at: Self.scoopResultFile)
            let answer = parts.count > 1 ? parts[1] : ""
            NSLog("[BrassBowl] quick \(op.rawValue) → \(answer)")
            return Scoop.parse(answer)
        }
        try? fm.removeItem(at: Self.scoopRequestFile)
        NSLog("[BrassBowl] quick \(op.rawValue) → 시간 초과")
        return .timeout
    }

    private var volumeObserver: NSObjectProtocol?

    /// 실행할 RGSS 판: 디버그 BINGSU_RGSS → 가져올 때 적은 값 → 폴더 판별
    nonisolated static func rgss(for dish: Dish) -> RGSSVersion {
        if let env = DevEnv["BINGSU_RGSS"], let n = Int(env), let v = RGSSVersion(rawValue: n) { return v }
        return dish.rgss ?? RGSSProbe.version(folder: dish.location)
    }

    /// 엔진 설정 덮어쓰기(mkxp_setConfigOverlayJSON, 최상위 키 단위로 게임 mkxp.json 을 이긴다).
    /// preloadScript(소리 크기·온라인·두벌식 이름 입력·VX 저장 위치), rgssVersion, RGSS2/3 기본 화면 544×416, MIDI 사운드폰트, RTP.
    /// 게임 mkxp.json 에 이미 있는 키(defScreenW·midiSoundFont·RTP)는 게임 값을 그대로 둔다
    private func installOverlay(for dish: Dish, rgss: RGSSVersion, ruby: String) {
        writeVolume()
        setenv("BINGSU_VOLUME_FILE", Self.volumeFile.path, 1)
        try? FileManager.default.removeItem(at: Self.audioMissFile)   // 지난 실행이 남긴 이름
        setenv("BINGSU_AUDIO_MISS", Self.audioMissFile.path, 1)
        var overlay: [String: Any] = ["rgssVersion": rgss.rawValue]
        // 게임의 mkxp.json 을 읽는다(주석 줄 빼고). 읽을 수 없는데 preloadScript 키가 있으면 스크립트는 건드리지 않는다
        var own: [String: Any] = [:]
        var scriptsOK = true
        let config = dish.location.appendingPathComponent("mkxp.json")
        if let text = try? String(contentsOf: config, encoding: .utf8) {
            let stripped = text.split(whereSeparator: \.isNewline)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            if let obj = (try? JSONSerialization.jsonObject(with: Data(stripped.utf8))) as? [String: Any] {
                own = obj
            } else if text.contains("preloadScript") {
                NSLog("[BrassBowl] 게임 mkxp.json 의 preloadScript 를 읽지 못해 빙수 스크립트를 넣지 않음")
                scriptsOK = false
            }
        }
        if scriptsOK, (try? Self.volumeScript.write(to: Self.volumeScriptFile, atomically: true, encoding: .utf8)) != nil {
            var scripts = own["preloadScript"] as? [String] ?? []
            // Ruby 3.1 로 돌 때: 게임 스크립트보다 먼저 맨 위 def 를 공개로 (toplevelScript).
            // BINGSU_NO_TOPLEVEL=1(디버그)이면 빼서 예전 증상을 재현한다 — screenFitScript 확인용
            if ruby == "31", DevEnv["BINGSU_NO_TOPLEVEL"] != "1",
               (try? Self.toplevelScript.write(to: Self.toplevelScriptFile, atomically: true, encoding: .utf8)) != nil {
                scripts.insert(Self.toplevelScriptFile.path, at: 0)
            }
            // 모든 Ruby 판: 게임이 아는 화면 크기와 엔진 화면 크기가 어긋나면 맞춤 (screenFitScript).
            // 게임 스크립트가 Graphics.width 를 덮어쓰기 전에 엔진 함수를 잡아야 하므로 게임 자신의 preload 보다도 앞에
            if DevEnv["BINGSU_NO_SCREENFIT"] != "1",
               (try? Self.screenFitScript.write(to: Self.screenFitScriptFile, atomically: true, encoding: .utf8)) != nil {
                scripts.insert(Self.screenFitScriptFile.path, at: 0)
            }
            scripts.append(Self.volumeScriptFile.path)
            let prefs = DishPrefsStore.shared.prefs(for: dish.id)
            let online = prefs.allowOnline != false
            let helperHooks = prefs.disableHelperHooks != true && DevEnv["BINGSU_NO_HOOKS"] != "1"
            try? FileManager.default.removeItem(at: Self.entrySignalFile)   // 지난 실행이 남긴 신호
            try? FileManager.default.removeItem(at: Self.entryDeleteFile)
            try? FileManager.default.removeItem(at: Self.scoopRequestFile)
            try? FileManager.default.removeItem(at: Self.scoopResultFile)
            if helperHooks {
                // 효과음 진동 (빌드 51): 진동표에 있는 이름만 Ruby 가 걸러 엔진 울타리(fence.c)를 거쳐 빙수로 넘긴다
                sfxSet = RumbleSet.forDish(dish)
                let rules = Self.sfxRules(sfxSet)
                let sfxAll = DevEnv["BINGSU_KEYDEBUG"] == "1"
                setenv("BINGSU_SFX_ALL", sfxAll ? "1" : "0", 1)
                setenv("BINGSU_SFX_SHAKE", sfxSet.shake ? "1" : "0", 1)
                if !rules.isEmpty || sfxAll || sfxSet.shake, (try? Self.sfxScript.write(to: Self.sfxScriptFile, atomically: true, encoding: .utf8)) != nil {
                    setenv("BINGSU_SFX_RULES", rules, 1)
                    scripts.append(Self.sfxScriptFile.path)
                }
                if online, (try? Self.hostScript.write(to: Self.hostScriptFile, atomically: true, encoding: .utf8)) != nil {
                    scripts.append(Self.hostScriptFile.path)
                }
                if (try? Self.entryScript.write(to: Self.entryScriptFile, atomically: true, encoding: .utf8)) != nil {
                    scripts.append(Self.entryScriptFile.path)
                }
                if (try? Self.spriteGuardScript.write(to: Self.spriteGuardScriptFile, atomically: true, encoding: .utf8)) != nil {
                    scripts.append(Self.spriteGuardScriptFile.path)
                }
                // 빠른 저장/불러오기 (빌드 49)
                if let quick = Scoop.url(dish),
                   (try? Self.scoopScript.write(to: Self.scoopScriptFile, atomically: true, encoding: .utf8)) != nil {
                    setenv("BINGSU_QUICK_REQ", Self.scoopRequestFile.path, 1)
                    setenv("BINGSU_QUICK_RES", Self.scoopResultFile.path, 1)
                    setenv("BINGSU_QUICK_FILE", quick.path, 1)
                    scripts.append(Self.scoopScriptFile.path)
                }
                // 번역한 글 보여 주기 (빌드 61, docs/translate/PLAN.md 5장). 그리는 단계에서만 바꾼다.
                // **번역은 미리 번역(`JamPrep`)이 미리 해 둔다** — 여기서는 사전을 떨어뜨리기만 한다
                let jamPrefs = prefs.jam ?? JamPrefs()
                if JamGate.open, jamPrefs.on == true, JamMessages.folder(dish.location) != nil {
                    // **Essentials 는 그리는 데를 건드리지 않는다** (docs/translate/patch-plan.md 3.3).
                    // 게임이 원래 갖고 있는 번역 파일 자리에 끼우고, 한 번 읽으라고 부르기만 한다.
                    // 기기에서 보니 훅으로는 버튼 일부만 한글이고 대사는 전부 영어였다 (2026-12-03) —
                    // 대사는 `_MAPINTL` 로 지나가는데 훅은 `_INTL` 만 감쌌고, 열쇠도 절반 넘게 안 맞았다
                    if JamLoader.tripped(dish.id) {
                        NSLog("[Jam] 지난 판이 번역을 읽히다 끝까지 못 켜졌어요 — 이번 판은 번역 없이 켭니다: \(dish.id)")
                    } else {
                        let dict = JamShelf.load(dish.id)
                        let began = Date()
                        // 이름만 있는 줄은 번역하지 않는다(`JamPrep.withoutNouns`). 다만 **사람이 표기를 정해 둔 이름**은
                        // 그 표기를 넣는다 — 고유명사 사전에서 고른 이름이 이름 칸에도 나오게
                        // **고유명사 사전에 있는 이름은 번역을 넣지 않는다.** 번역할 줄에서 빼기 전에 번역해 둔
                        // 이름이 사전에 남아 있어, 그대로 넣으면 이름 칸에 번역기의 짐작이 나온다 —
                        // 기기에서 `Water→물을 싣다` · `Dragon→큰 뱀` · `Celebi→유명인` · `Fairy→요정` 이 보였다 (2026-12-03).
                        // 사람이 표기를 정한 이름만 그 표기로 넣는다
                        // **말투를 화자에 맞춘다** (docs/translate/style-vector-plan.md 범위 3). 사전은 그대로 두고
                        // 끼우는 자리에서만 고친다 — 사람이 고친 줄은 건드리지 않는다
                        let toneOn = JamToneStore.fits(source: jamPrefs.src ?? dict.src, target: JamTargets.current)
                        let tone = toneOn ? JamToneStore.acts(dish.id, game: dish.location) : [:]
                        var toned = 0, narrated = 0
                        // 화자가 없는 글(알림 · 도감 · 설명 · 지문)은 "얻었습니다!" 가 아니라 "얻었다!" 로 (사용자 2026-12-04)
                        func narrate(_ key: String, _ t: String) -> String {
                            guard !dict.isUserSet(key) else { return t }
                            let fixed = JamTone.narrate(source: key, t)
                            if fixed != t { narrated += 1 }
                            return fixed
                        }
                        let slotFix: (([String]) -> ((String, String) -> String)?)? = toneOn
                            ? { (keys: [String]) -> ((String, String) -> String)? in
                                guard JamTone.isNarration(keys) else { return nil }
                                return { narrate($0, $1) }
                            } : nil
                        let report = JamMessages.install(dish.location, types: JamMessages.types(for: JamTargets.current), slotFix: slotFix) { key in
                            if let w = dict.words[key] {
                                return w.by == .user && w.keepOriginal != true ? w.t : nil
                            }
                            guard let t = dict.lookup(key) else { return nil }
                            if toneOn, JamTone.isAside(key) { return narrate(key, t) }
                            guard let act = tone[key], act != .keep, !dict.isUserSet(key) else { return t }
                            let fixed = JamTone.apply(act, source: key, to: t)
                            if fixed != t { toned += 1 }
                            return fixed
                        }
                        if toneOn { NSLog("[Jam] 말투: 화자를 아는 \(tone.count)줄 가운데 \(toned)줄 · 화자 없는 글 \(narrated)줄을 고쳤어요") }
                        if let report, report.filled > 0,
                           (try? JamLoader.script.write(to: JamLoader.scriptFile, atomically: true, encoding: .utf8)) != nil {
                            try? FileManager.default.removeItem(at: JamBridge.logFile)
                            setenv("BINGSU_JAM_LOG", JamBridge.logFile.path, 1)
                            setenv("BINGSU_JAM_FRAGMENT", JamMessages.fragment, 1)
                            scripts.append(JamLoader.scriptFile.path)
                            JamLoader.arm(dish.id)
                            jamOn = true
                            startJamTimer()
                            NSLog("[Jam] 번역 파일 끼움: \(dish.id) · \(report.filled)/\(report.total)자리 · 파일 \(report.files)개 · \(Int(Date().timeIntervalSince(began) * 1000))ms")
                        } else {
                            NSLog("[Jam] 끼울 번역이 없어요: \(dish.id) · \(report?.filled ?? 0)/\(report?.total ?? 0)자리")
                        }
                    }
                } else if JamGate.open, jamPrefs.on == true,
                   (try? JamBridge.script.write(to: JamBridge.scriptFile, atomically: true, encoding: .utf8)) != nil {
                    let n = JamBridge.writeDict(dish.id)
                    setenv("BINGSU_JAM_DICT", JamBridge.dictFile.path, 1)
                    setenv("BINGSU_JAM_LOG", JamBridge.logFile.path, 1)
                    scripts.append(JamBridge.scriptFile.path)
                    jamOn = true
                    startJamTimer()
                    NSLog("[Jam] 번역 켬: \(dish.id) · 사전 \(n)줄")
                }

                // 세이브 카드 (빌드 49): 게임이 세이브를 쓸 때 옆 정보를 임시 폴더에. 지난 실행이 남긴 것은 그대로 (다음에 옮김)
                try? FileManager.default.createDirectory(at: SaveCard.inbox, withIntermediateDirectories: true)
                if (try? Self.cardScript.write(to: Self.cardScriptFile, atomically: true, encoding: .utf8)) != nil {
                    setenv("BINGSU_CARD_DIR", SaveCard.inbox.path, 1)
                    scripts.append(Self.cardScriptFile.path)
                }
            } else {
                NSLog("[BrassBowl] 보조 훅 끔 (순정 모드): \(dish.id)")
            }
            if !online, (try? Self.offlineScript.write(to: Self.offlineScriptFile, atomically: true, encoding: .utf8)) != nil {
                scripts.append(Self.offlineScriptFile.path)
            }
            // 진단 정보: 화면 크기·resize·게임이 원하는 크기를 몇 줄만 적는다 (지난 실행 기록은 지운다)
            try? FileManager.default.createDirectory(at: ReceiptDesk.folder, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: Self.receiptTraceFile)
            if (try? Self.receiptScript.write(to: Self.receiptScriptFile, atomically: true, encoding: .utf8)) != nil {
                setenv("BINGSU_RECEIPT_FILE", Self.receiptTraceFile.path, 1)
                scripts.append(Self.receiptScriptFile.path)
            }
            // 게임 폴더에 쓰는 저장(XP Save1.rxdata, 옛 Essentials Game.rxdata, VX·Ace Save*.rvdata2)을 저장 데이터 폴더로.
            // 엔진 preload(windows_fs.rb) 뒤에 돈다
            if (try? Self.savesScript.write(to: Self.savesScriptFile, atomically: true, encoding: .utf8)) != nil {
                scripts.append(Self.savesScriptFile.path)
            }
            // 개발용: 울타리 시험 (BINGSU_FENCE_PROBE=1). 결과는 임시 폴더 bingsu-fence-probe.txt
            if DevEnv["BINGSU_FENCE_PROBE"] == "1",
               (try? Self.fenceProbeScript.write(to: Self.fenceProbeScriptFile, atomically: true, encoding: .utf8)) != nil {
                try? FileManager.default.removeItem(at: Self.fenceProbeResultFile)
                scripts.append(Self.fenceProbeScriptFile.path)
            }
            overlay["preloadScript"] = scripts
        }
        if rgss >= .vx, own["defScreenW"] == nil, own["defScreenH"] == nil {
            overlay["defScreenW"] = 544
            overlay["defScreenH"] = 416
        }
        if (own["midiSoundFont"] as? String ?? "").isEmpty, let sf = SoundFontShelf.current?.url {
            overlay["midiSoundFont"] = sf.path
        }
        if own["RTP"] == nil, let name = dish.rtp, let dir = RTPShelf.folder(named: name) {
            overlay["RTP"] = [dir.path]
        }
        // 글 자동 번역의 글꼴 (빌드 61, docs/translate/PLAN.md 5.5): 번역이 맞아도
        // 게임 글꼴에 그 글자가 없으면 두부가 나온다. 엔진은 글자별 폴백이 없고
        // 윈도 글꼴 이름 22개를 한글 0자인 liberation 에 묶어 두므로(font.cpp:134)
        // **게임이 지정한 이름 하나만 돌려서는 모자라다**. 게임 자신의 fontSub 는 살린다
        let jamFont = DishPrefsStore.shared.prefs(for: dish.id).jam ?? JamPrefs()
        if JamGate.open, jamFont.on == true {
            let ownSubs = own["fontSub"] as? [String] ?? []
            let subs = JamFont.subs(game: dish.location,
                                    shared: Self.sharedFontsDir,
                                    own: ownSubs, target: JamTargets.currentTarget)
            if subs.count > ownSubs.count {
                overlay["fontSub"] = subs
                NSLog("[Jam] 글꼴 \(JamTargets.current): 게임 \(ownSubs.count)개 + 빙수 \(subs.count - ownSubs.count)개 → \(JamFont.fallback)")
            }
        }
        NSLog("[BrassBowl] 설정 덧씌움 \(overlay.keys.sorted()) sf=\((overlay["midiSoundFont"] as? String).map { ($0 as NSString).lastPathComponent } ?? "-") rtp=\((overlay["RTP"] as? [String])?.first.map { ($0 as NSString).lastPathComponent } ?? "-")")
        if let data = try? JSONSerialization.data(withJSONObject: overlay), let json = String(data: data, encoding: .utf8) {
            sym("mkxp_setConfigOverlayJSON", StrFn.self)?(json)
        }
        if volumeObserver == nil {
            volumeObserver = NotificationCenter.default.addObserver(forName: BingsuApp.soundPrefsChanged, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    let e = BrassBowlEngine.shared
                    if e.runningDishID != nil { e.writeVolume() }
                }
            }
        }
    }

    private func writeVolume() {
        let v = BingsuApp.gameVolume
        try? String(format: "%.2f", v).write(to: Self.volumeFile, atomically: true, encoding: .utf8)
    }

    /// 게임에 없어서 넘긴 소리 파일 (한 번 읽으면 지운다). Ruby 가 같은 이름은 한 번만, 12줄까지 적는다
    struct AudioMiss: Equatable {
        /// bgm·bgs·me·se
        var kind: String
        /// 오류 클래스 이름 (Errno::ENOENT 등)
        var error: String
        /// 게임이 달라던 이름 (예: Audio/BGM/Battle Tower)
        var name: String
        /// 폴더를 뗀 곡 이름
        var shortName: String { name.split(separator: "/").last.map(String.init) ?? name }
    }

    static func takeAudioMiss() -> [AudioMiss] {
        let url = audioMissFile
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 8 * 1024,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        try? FileManager.default.removeItem(at: url)
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let p = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard p.count == 3 else { return nil }
            return AudioMiss(kind: String(p[0]), error: String(p[1]), name: String(p[2]))
        }
    }

    /// Ruby 1.8 문법 안에서만 쓴다 (예전 게임은 옛 Ruby 로 돈다)
    private static let volumeScript = """
    # 빙수: 게임에 없는 소리 파일은 넘긴다 (BrassBowlEngine.volumeScript, 빌드 62)
    # 엔진은 소리 파일을 못 찾으면 Errno::ENOENT 를 낸다. 게임에 그 곡이 빠져 있을 뿐인데 오류 창이 뜨고 게임이 멈춘다
    # (어나더 레드 + Deluxe Battle Kit: 체력 적을 때 음악을 되돌리는 길은 파일 검사를 건너뛴다, 2026-12-01 제보).
    # 그래서 소리 쪽 오류만 골라 넘기고 이름을 적어 둔다. 다른 오류(ArgumentError 등)는 그대로 올린다 —
    # 게임 스크립트가 그걸 받아 다시 거는 길이 있다(Essentials bgm_play_internal2 의 rescue ArgumentError).
    # SDLError·MKXPError·PHYSFSError 는 StandardError 가 아니라 Exception 밑이라(binding-util.cpp) 받아서 가려낸다.
    # Ruby 1.8 문법 안에서만
    module BingsuAudio
      @path = ENV["BINGSU_AUDIO_MISS"]
      @seen = {}
      @count = 0
      @classes = []
      ["Errno::ENOENT", "RGSSError", "SDLError", "PHYSFSError", "MKXPError"].each do |n|
        begin
          c = eval(n)
          @classes << c if c.is_a?(Class)
        rescue StandardError
        end
      end
      class << self
        # 넘겨도 되는 오류인가 (소리 파일·스트림 쪽만)
        def skip?(e)
          @classes.detect { |c| e.is_a?(c) } ? true : false
        rescue StandardError
          false
        end
        # 같은 이름은 한 번만 적는다. 줄은 "종류 오류클래스 이름" (이름에 빈칸이 있을 수 있어 맨 뒤)
        def miss(kind, name, e)
          nm = name.to_s[0, 160].to_s
          key = kind + " " + nm
          return if @seen[key]
          @seen[key] = true
          @count += 1
          line = kind + " " + e.class.to_s + " " + nm
          BingsuReceipt.add("audio miss " + line) if defined?(BingsuReceipt)
          System.puts("[bingsu] audio miss " + line) if defined?(System) && System.respond_to?(:puts)
          return unless @path && @count <= 12
          File.open(@path, "a") { |f| f.puts(line) }
        rescue StandardError
        end
      end
    end

    # 빙수: 게임별 소리 크기 (BrassBowlEngine.installVolumeScript)
    module BingsuVolume
      @path = ENV["BINGSU_VOLUME_FILE"]
      @scale = 1.0
      @stamp = nil
      @tick = 0
      @bgm = nil
      @bgs = nil
      class << self
        attr_accessor :bgm, :bgs
        def refresh
          return false unless @path && File.exist?(@path)
          s = File.read(@path).strip
          return false if s == @stamp
          @stamp = s
          v = s.to_f
          v = 0.0 if v < 0
          v = 1.0 if v > 1
          @scale = v
          true
        rescue StandardError
          false
        end
        def vol(v)
          (v.to_i * @scale).round
        end
        def again(args)
          a = args.dup
          a[1] = vol(a[1])
          a
        end
        def tick
          @tick += 1
          return unless @tick % 30 == 0
          return unless refresh
          Audio.bingsu_bgm_play(*again(@bgm)) if @bgm
          Audio.bingsu_bgs_play(*again(@bgs)) if @bgs
        rescue Exception => e
          # 여기서는 감싸지 않은 엔진 함수를 바로 부르므로 없는 파일을 직접 받는다. 소리 오류만 넘기고 다시 걸지 않는다
          raise unless BingsuAudio.skip?(e)
          @bgm = nil
          @bgs = nil
        end
      end
    end
    BingsuVolume.refresh

    class << Audio
      alias_method :bingsu_bgm_play, :bgm_play
      alias_method :bingsu_bgs_play, :bgs_play
      alias_method :bingsu_me_play, :me_play
      alias_method :bingsu_se_play, :se_play
      alias_method :bingsu_bgm_stop, :bgm_stop
      alias_method :bingsu_bgs_stop, :bgs_stop
      alias_method :bingsu_bgm_fade, :bgm_fade
      alias_method :bingsu_bgs_fade, :bgs_fade
      def bgm_play(name, volume = 100, *rest)
        BingsuVolume.bgm = [name, volume] + rest
        bingsu_bgm_play(name, BingsuVolume.vol(volume), *rest)
      rescue Exception => e
        raise unless BingsuAudio.skip?(e)
        BingsuVolume.bgm = nil
        BingsuAudio.miss("bgm", name, e)
        nil
      end
      def bgs_play(name, volume = 100, *rest)
        BingsuVolume.bgs = [name, volume] + rest
        bingsu_bgs_play(name, BingsuVolume.vol(volume), *rest)
      rescue Exception => e
        raise unless BingsuAudio.skip?(e)
        BingsuVolume.bgs = nil
        BingsuAudio.miss("bgs", name, e)
        nil
      end
      def me_play(name, volume = 100, *rest)
        bingsu_me_play(name, BingsuVolume.vol(volume), *rest)
      rescue Exception => e
        raise unless BingsuAudio.skip?(e)
        BingsuAudio.miss("me", name, e)
        nil
      end
      def se_play(name, volume = 80, *rest)
        bingsu_se_play(name, BingsuVolume.vol(volume), *rest)
      rescue Exception => e
        raise unless BingsuAudio.skip?(e)
        BingsuAudio.miss("se", name, e)
        nil
      end
      def bgm_stop(*a)
        BingsuVolume.bgm = nil
        bingsu_bgm_stop(*a)
      end
      def bgs_stop(*a)
        BingsuVolume.bgs = nil
        bingsu_bgs_stop(*a)
      end
      def bgm_fade(*a)
        BingsuVolume.bgm = nil
        bingsu_bgm_fade(*a)
      end
      def bgs_fade(*a)
        BingsuVolume.bgs = nil
        bingsu_bgs_fade(*a)
      end
    end

    class << Graphics
      alias_method :bingsu_volume_update, :update
      def update(*a)
        BingsuVolume.tick
        bingsu_volume_update(*a)
      end
    end
    """

    // MARK: 효과음 진동 (빌드 51, docs/rumble/PLAN-defaults.md 2단계)

    private static let sfxScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-sfx.rb")
    /// 이번 게임의 진동표 (게임을 켤 때 정한다)
    private var sfxSet = RumbleSet.none
    /// 1초에 받는 효과음 신호 수 상한 (게임 스크립트가 신호 경로를 직접 두드려도 진동이 쏟아지지 않게)
    private static let sfxPerSecond = 15
    private var sfxWindow = (start: Date.distantPast, count: 0)

    /// Ruby 에 넘길 규칙: 줄마다 "<e|p|s|c>\t<이름>" (이름은 RumbleSet 이 이미 정규화한 소문자)
    static func sfxRules(_ set: RumbleSet) -> String {
        set.rules.compactMap { r -> String? in
            guard !r.sound.contains("\t"), !r.sound.contains("\n"), !r.sound.contains("\0") else { return nil }
            let k: String
            switch r.match { case .exact: k = "e"; case .prefix: k = "p"; case .suffix: k = "s"; case .contains: k = "c" }
            return k + "\t" + r.sound
        }.joined(separator: "\n")
    }

    /// 엔진이 넘긴 효과음 이름 (Ruby 가 이미 표로 걸렀지만 믿지 않고 다시 맞춘다)
    fileprivate func sfx(_ name: String) {
        guard runningDishID != nil, name.count <= 80 else { return }
        let now = Date()
        if now.timeIntervalSince(sfxWindow.start) >= 1 { sfxWindow = (now, 0) }
        sfxWindow.count += 1
        guard sfxWindow.count <= Self.sfxPerSecond else { return }
        let debug = DevEnv["BINGSU_KEYDEBUG"] == "1"
        // 화면 흔들림: "!shake:<power>:<프레임>" (Game_Screen#start_shake 훅)
        if name.hasPrefix("!shake:") {
            let parts = name.split(separator: ":")
            guard sfxSet.shake, parts.count == 3, let power = Int(parts[1]), let frames = Int(parts[2]),
                  let p = RumbleSet.shakePattern(power: power, frames: frames) else { return }
            let ok = Rumble.shared.play(p, from: .shake)
            if debug { NSLog("[BrassBowl] shake power=\(power) frames=\(frames) \(ok ? "-> rumble" : "(겹침으로 건너뜀)")") }
            return
        }
        if let hit = sfxSet.match(name) {
            let ok = Rumble.shared.play(hit, from: .sfx)
            if debug { NSLog("[BrassBowl] sfx \(name) \(ok ? "-> rumble" : "(겹침으로 건너뜀)")") }
        } else if debug { NSLog("[BrassBowl] sfx \(name) (표에 없음)") }
    }

    /// 진동표에 있는 효과음이 날 때만 `File.exist?("/.bingsu-sfx/<이름>")` 을 부른다. 그 경로는 디스크에 닿지 않고
    /// 놋그릇 울타리(fence.c)가 빙수에 이름을 넘긴다. 이름은 RumbleSet.normalize 와 같게(폴더·오디오 확장자 빼고 소문자).
    /// 같은 이름이 40ms 안에 또 오면 한 번만. Ruby 1.8 문법 안에서만 쓴다
    private static let sfxScript = #"""
    # 빙수: 효과음 진동 (BrassBowlEngine.sfxScript)
    module BingsuSfx
      @rules = []
      (ENV["BINGSU_SFX_RULES"] || "").split("\n").each do |line|
        k, s = line.split("\t", 2)
        @rules << [k, s] if k && s && !s.empty?
      end
      @exts = %w(ogg wav mp3 m4a mid midi flac aac opus webm wma caf)
      @last = nil
      @last_at = 0.0
      @all = ENV["BINGSU_SFX_ALL"] == "1"   # 개발용: 표에 없는 이름도 넘겨 로그로 본다
      @shake = ENV["BINGSU_SFX_SHAKE"] == "1"
      @ready = !@shake   # 화면 흔들림 훅을 걸었거나 포기했는가
      @tries = 0
      @count = 0
      @inside = false
      class << self
        attr_reader :ready
        # 게임이 그 함수에 prepend 로 끼어들었는가 (BingsuScoop.prepended? 와 같다. 이 파일만 실릴 때도 있어 따로 둔다)
        def prepended?(klass, meth)
          return false unless klass.respond_to?(:prepend, true)
          a = klass.ancestors
          oi = a.index(klass.instance_method(meth).owner)
          ki = a.index(klass)
          oi && ki && oi < ki
        rescue Exception
          false
        end
        # klass 의 meth 를 감싼다. 받은 블록을 먼저 부르고 원래 함수로 넘긴다.
        # 원래 함수의 이름은 감쌀 때마다 새로 짓는다: 한 이름을 다시 쓰면 게임이 간직한 예전 함수가 새 함수를 부르고
        # 새 함수가 다시 예전 함수를 불러 끝나지 않는다 (Otherside, 2026-12-29 SystemStackError).
        # prepend 된 함수에 alias 를 걸어도 같은 일이 나므로, 그때는 klass 자신의 함수를 찾아 그 자리에서 감싼다
        def wrap(klass, meth, &note)
          if prepended?(klass, meth)
            own = klass.instance_method(meth)
            own = own.super_method while own && own.owner != klass
            return unless own
            klass.send(:define_method, meth) do |*a|
              BingsuSfx.once(a, note) { own.bind(self).call(*a) }
            end
          else
            @count += 1
            orig = "bingsu_sfx_#{meth}_#{@count}".to_sym
            klass.send(:alias_method, orig, meth)
            klass.send(:define_method, meth) { |*a| BingsuSfx.once(a, note) { send(orig, *a) } }
          end
          klass.send(:ruby2_keywords, meth) if klass.respond_to?(:ruby2_keywords, true)
        end
        # 겹겹이 감싸였으면 맨 바깥에서 한 번만 알린다
        def once(args, note)
          return yield if @inside
          @inside = true
          begin
            note.call(args)
            yield
          ensure
            @inside = false
          end
        end
        # 화면 흔들림: Game_Screen 은 게임 스크립트에 있어 이 파일보다 늦게 생긴다. 첫 화면 갱신부터 찾아 한 번 건다
        def install
          @tries += 1
          @ready = true if @tries > 600
          return unless defined?(Game_Screen) && Game_Screen.method_defined?(:start_shake)
          @ready = true
          wrap(Game_Screen, :start_shake) { |a| BingsuSfx.shake(a[0], a[2]) }
        rescue StandardError
          @ready = true
        end
        def shake(power, frames)
          p = power.to_i
          d = frames.to_i
          return if p <= 0 || d <= 0
          File.exist?("/.bingsu-sfx/!shake:" + [p, 9].min.to_s + ":" + [d, 600].min.to_s)
        rescue StandardError
        end
        def norm(name)
          s = name.to_s.split(/[\/\\]/).last || ""
          s = s.downcase.strip
          if s =~ /\.([a-z0-9]+)\z/ && @exts.include?($1)
            s = s[0, s.length - $1.length - 1]
          end
          s
        end
        def match?(n)
          @rules.each do |k, s|
            case k
            when "e" then return true if n == s
            when "p" then return true if n[0, s.length] == s
            when "s" then return true if n.length >= s.length && n[n.length - s.length, s.length] == s
            when "c" then return true if n.index(s)
            end
          end
          false
        end
        def hit(name)
          return if @rules.empty? && !@all
          n = norm(name)
          return if n.empty? || n.length > 80 || (!@all && !match?(n))
          now = Time.now.to_f
          return if n == @last && now - @last_at < 0.04
          @last = n
          @last_at = now
          File.exist?("/.bingsu-sfx/" + n)
        rescue StandardError
        end
      end
    end

    # 옛 Essentials(포켓몬 Z 등)는 게임 스크립트에서 Audio.se_play 를 통째로 다시 정의한다.
    # 그래서 다시 정의될 때마다(singleton_method_added) 그 새 함수를 다시 감싼다
    class << Audio
      def bingsu_sfx_wrap(m)
        return if @bingsu_sfx_wrapping || !respond_to?(m)
        @bingsu_sfx_wrapping = true
        BingsuSfx.wrap(class << self; self; end, m) { |a| BingsuSfx.hit(a[0]) }
      ensure
        @bingsu_sfx_wrapping = false
      end
      def singleton_method_added(m)
        bingsu_sfx_wrap(m) if m == :se_play || m == :me_play
        super rescue nil
      end
    end
    Audio.bingsu_sfx_wrap(:se_play)
    Audio.bingsu_sfx_wrap(:me_play)

    class << Graphics
      alias_method :bingsu_sfx_gupdate, :update
      def update(*a)
        BingsuSfx.install unless BingsuSfx.ready
        bingsu_sfx_gupdate(*a)
      end
    end
    """#

    // MARK: 캐릭터 그림 좌표 지키기 (2026-11-22)

    private static let spriteGuardScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-sprite-guard.rb")
    /// 캐릭터 그림 좌표가 C int 를 넘으면 `Sprite#y=` 가 RangeError 를 내고 엔진이 끝난다.
    /// 어나더 레드(Essentials v21 + Following Pokemon EX)에서 상록시티에서 앱을 떠날 때 자동 저장 직후 따라오는 포켓몬이 −22억~−185억으로
    /// (2026-11-22 iPhone 16, 두 번). 원인을 찾을 때까지: 그 그림만 화면 밖으로 치우고 게임은 계속, 처음 몇 번은 캐릭터·맵 상태를 기록한다.
    /// Sprite_Character 는 게임 스크립트에 있어 이 파일보다 늦게 생기므로 첫 화면 갱신부터 찾아 한 번 건다. Ruby 1.8 문법 안에서만
    private static let spriteGuardScript = #"""
    # 빙수: 캐릭터 그림 좌표 지키기 (BrassBowlEngine.spriteGuardScript)
    module BingsuSpriteGuard
      @ready = false
      @tries = 0
      @logged = 0
      class << self
        attr_reader :ready
        # 엔진의 호환 스크립트가 조명 플러그인(HN_Light)의 Sprite_Dark 를 그림 없는 껍데기로 바꾸는데, 게임의 dispose 는
        # bitmap.dispose 를 불러 맵 화면을 떠날 때(빠른 불러오기·전투·메뉴) NoMethodError 로 끝났다 (HelloHellO, 2026-12-29).
        # 그림이 없으면 투명한 1칸 그림을 넣어 둔다
        def fill_dark
          return unless defined?(HN_Light) && defined?(Sprite_Dark)
          Sprite_Dark.class_eval do
            alias_method :bingsu_dark_init, :initialize
            def initialize(*a)
              bingsu_dark_init(*a)
              self.bitmap = Bitmap.new(1, 1) if self.bitmap.nil?
            end
          end
        rescue StandardError
        end
        def prepended?(klass, meth)
          return false unless klass.respond_to?(:prepend, true)
          owner = klass.instance_method(meth).owner
          a = klass.ancestors
          oi = a.index(owner)
          ki = a.index(klass)
          oi && ki && oi < ki
        rescue Exception
          false
        end
        def install
          @tries += 1
          @ready = true if @tries > 600
          return unless defined?(Sprite_Character) && Sprite_Character.method_defined?(:update)
          @ready = true
          fill_dark
          # 이미 prepend 된 게임만 prepend, 아니면 alias (BingsuScoop.prepended? 주석 참고)
          if prepended?(Sprite_Character, :update)
            unless Sprite_Character.ancestors.include?(BingsuGuardSprite)
              Sprite_Character.send(:prepend, BingsuGuardSprite)
            end
          else
            Sprite_Character.class_eval do
              alias_method :bingsu_guard_update, :update
              def update(*a)
                bingsu_guard_update(*a)
              rescue RangeError => e
                BingsuSpriteGuard.report(self, e)
                begin
                  self.x = -4096
                  self.y = -4096
                rescue StandardError
                end
              end
            end
          end
        rescue StandardError
          @ready = true
        end
        def num(o, m)
          o.respond_to?(m) ? o.send(m).to_i.to_s : "?"
        rescue StandardError
          "!"
        end
        def report(spr, e)
          return if @logged >= 5
          @logged += 1
          c = spr.instance_variable_get(:@character)
          s = "sprite guard #{e.message}"
          if c
            m = c.respond_to?(:map) ? c.map : nil
            s += " char=#{c.class}:#{num(c, :id)} xy=#{num(c, :x)},#{num(c, :y)} real=#{num(c, :real_x)},#{num(c, :real_y)}"
            s += " jump=#{c.respond_to?(:jumping?) ? c.jumping? : '?'} yoff=#{num(c, :y_offset)}"
            s += " map=#{num(m, :map_id)} disp=#{num(m, :display_x)},#{num(m, :display_y)}" if m
          end
          s += " gmap=#{num($game_map, :map_id)} gdisp=#{num($game_map, :display_x)},#{num($game_map, :display_y)}" if $game_map
          s += " player=#{num($game_player, :x)},#{num($game_player, :y)}" if $game_player
          System.puts("[bingsu] " + s) if defined?(System) && System.respond_to?(:puts)
        rescue StandardError
        end
      end
    end

    # Sprite_Character#update 에 끼어들 모듈 (prepend 를 쓸 수 있는 Ruby 에서만, 위 install)
    module BingsuGuardSprite
      def update(*a)
        super
      rescue RangeError => e
        BingsuSpriteGuard.report(self, e)
        begin
          self.x = -4096
          self.y = -4096
        rescue StandardError
        end
      end
    end

    class << Graphics
      alias_method :bingsu_guard_gupdate, :update
      def update(*a)
        BingsuSpriteGuard.install unless BingsuSpriteGuard.ready
        bingsu_guard_gupdate(*a)
      end
    end
    """#

    /// 한국어 번역 플러그인의 두벌식 키보드 이름 입력 (2026-11-13, 소원의 별). 그 화면(PokemonEntryScene)은 키를 직접 읽고
    /// `Input.text_input` 을 켜지 않아 빙수 글자 입력 창이 안 뜨고, Enter·Esc 로만 끝난다. 플러그인은 게임 설정 `textinput` 이
    /// 키보드(1)일 때만 이 화면을, 아니면 커서 화면(PokemonEntryScene2)을 연다 — 게임이 정한 대로 둔다.
    /// 이 화면이 열려 있는 동안 신호 파일(entrySignalFile)에 한/영 상태("ko"/"en")를 쓰고, 닫히면 지운다.
    /// 빙수는 그 파일을 보고 게임 키보드를 저절로 올리고 내린다(BrassBowlContainerView). `DUBEOLSIK` 가 있는 게임만 감싼다.
    /// 플러그인은 게임 스크립트에서 읽히므로 화면이 그려질 때마다 확인한다. Ruby 1.8 문법 안에서만 쓴다
    static let entrySignalFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-entry-keyboard")
    /// 게임의 글자 칸이 '한 칸 지우기' 글자(U+E000)를 알아듣게 걸렸다는 표시 (빌드 42)
    static let entryDeleteFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-entry-delete")
    static let deleteChar = "\u{E000}"
    private static var entryScript: String { """
    # 빙수: 두벌식 키보드 이름 입력이 열리면 빙수에 알린다 (BrassBowlEngine.entryScript)
    module BingsuEntry
      PATH = \(rubyString(entrySignalFile.path))
      DEL_PATH = \(rubyString(entryDeleteFile.path))
      # 빙수 게임 키보드가 '한 칸 지우기'로 보내는 글자 (U+E000, 사용자 영역). 글자와 같은 통로로 와서 순서가 어긋나지 않는다
      DEL = [0xE000].pack("U")
      @hooked = false
      @scene = nil
      @last = nil
      def self.scene=(s)
        @scene = s
        tick
      end
      def self.signal(v)
        return if v == @last
        @last = v
        if v
          File.open(PATH, "w") { |f| f.write(v) }
        elsif File.exist?(PATH)
          File.delete(PATH)
        end
      rescue StandardError
      end
      def self.hook
        return unless defined?(PokemonEntryScene)
        return unless PokemonEntryScene.const_defined?(:DUBEOLSIK)
        @hooked = true
        PokemonEntryScene.class_eval do
          alias_method :bingsu_entry_start, :pbStartScene
          alias_method :bingsu_entry_end, :pbEndScene
          def pbStartScene(*a)
            BingsuEntry.scene = self
            bingsu_entry_start(*a)
          end
          def pbEndScene(*a)
            BingsuEntry.scene = nil
            bingsu_entry_end(*a)
          end
        end
      rescue StandardError
        @hooked = true
      end
      # 게임 스크립트(플러그인 말고)가 적은 글자 입력 기본값. 플러그인이 설정 초기값을 통째로 다시 정의해 덮어쓰는 경우가 있다
      # (소원의 별: 게임 0=커서, Gym Sim 플러그인 1=키보드). 개발자가 적은 값을 따른다 (2026-11-13 결정)
      def self.dev_textinput
        return @dev_textinput if @dev_checked
        @dev_checked = true
        @dev_textinput = nil
        load_data("Data/Scripts.rxdata").each do |s|
          code = Zlib::Inflate.inflate(s[2])
          next unless code =~ /class\\s+PokemonSystem\\b/
          # 같은 클래스를 뒤 스크립트가 다시 정의하면 뒤엣것이 이기므로 끝까지 보고 마지막 값을 쓴다
          if code =~ /def\\s+initialize\\b.*?@textinput\\s*=\\s*(\\d+)/m
            @dev_textinput = $1.to_i
          end
        end
        @dev_textinput
      rescue StandardError
        @dev_textinput = nil
      end
      # 새로 만든 설정 묶음(저장 없이 시작)에만 개발자 값을 넣는다. 저장에서 읽은 설정(플레이어가 옵션에서 고른 값)은 그대로.
      # 설정 객체에 표시를 붙이면 안 된다 — HGSS Multi-Save 플러그인이 인스턴스 변수를 하나씩 읽어 오류가 난다
      def self.hook_options
        return unless defined?(PokemonSystem)
        @opts_hooked = true
        class << PokemonSystem
          def new(*a, &b)
            o = super
            BingsuEntry.fix_options(o)
            o
          end
        end
        saved = defined?(SaveData) && SaveData.respond_to?(:exists?) && SaveData.exists?
        fix_options($PokemonSystem) if $PokemonSystem && !saved
      rescue StandardError
        @opts_hooked = true
      end
      def self.fix_options(o)
        v = dev_textinput
        o.textinput = v if v && o.respond_to?(:textinput=) && o.textinput != v
      rescue StandardError
      end
      # 글자 칸(Window_TextEntry, Essentials 키보드 이름 입력)이 DEL 글자를 받으면 한 칸 지운다. 걸었으면 빙수에 알린다
      def self.hook_textentry
        return unless defined?(Window_TextEntry)
        @te_hooked = true
        return unless Window_TextEntry.method_defined?(:insert) && Window_TextEntry.method_defined?(:delete)
        Window_TextEntry.class_eval do
          alias_method :bingsu_entry_insert, :insert
          def insert(ch)
            if ch == BingsuEntry::DEL
              delete
              return true
            end
            bingsu_entry_insert(ch)
          end
        end
        File.open(DEL_PATH, "w") { |f| f.write("1") }
      rescue StandardError
        @te_hooked = true
      end
      # 키보드 글자 칸(Window_TextEntry_Keyboard)은 Input.gets 로 글자를 받는데, mkxp-z 로 옮긴 옛 게임(Pokemon Z)은
      # Input.text_input 을 켜지 않는다. PC 의 SDL 은 처음부터 글자 입력이 켜져 있어 되지만 iOS 는 꺼져 있어
      # 키보드도 안 뜨고 하드웨어 키보드 글자도 안 들어온다. 칸이 생길 때 꺼져 있으면 켜고, 닫힐 때 우리가 켠 것만 끈다.
      # 두벌식 이름 입력 화면(@scene)은 키를 직접 읽으므로 건드리지 않는다
      def self.hook_keyboard_entry
        return unless defined?(Window_TextEntry_Keyboard)
        @kb_hooked = true
        return unless Input.respond_to?(:text_input=) && Input.respond_to?(:text_input)
        Window_TextEntry_Keyboard.class_eval do
          alias_method :bingsu_kb_init, :initialize
          alias_method :bingsu_kb_dispose, :dispose
          def initialize(*a, &b)
            bingsu_kb_init(*a, &b)
            BingsuEntry.text_on(self)
          end
          def dispose(*a)
            BingsuEntry.text_off(self)
            bingsu_kb_dispose(*a)
          end
        end
      rescue StandardError
        @kb_hooked = true
      end
      def self.text_on(w)
        return if @scene || Input.text_input
        Input.text_input = true
        @text_owner = w
      rescue StandardError
      end
      def self.text_off(w)
        return unless @text_owner && @text_owner.equal?(w)
        @text_owner = nil
        Input.text_input = false
      rescue StandardError
      end
      def self.tick
        hook_textentry unless @te_hooked
        hook_keyboard_entry unless @kb_hooked
        hook unless @hooked
        hook_options unless @opts_hooked
        if @scene
          signal(@scene.instance_variable_get(:@hangul_mode) == false ? "en" : "ko")
        else
          signal(nil)
        end
      end
    end

    class << Graphics
      alias_method :bingsu_entry_update, :update
      def update(*a)
        BingsuEntry.tick
        bingsu_entry_update(*a)
      end
    end
    """ }

    /// Ruby 큰따옴표 문자열 (경로용)
    private static func rubyString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// VX·VX Ace 저장 위치 (2026-11-01 결정, docs/engines/IMPLEMENTATION-vx.md §4). 기본 스크립트는 `Save01.rvdata2`(VX `Save1.rvdata`)를
    /// 게임 폴더에 써서 게임 업데이트(폴더 교체) 때 사라지고 얼음틀·iCloud 가 못 본다. 게임이 저장 스크립트를 어떻게 고쳤든 먹도록
    /// 파일 API 를 감싸 상대 경로 `Save<숫자>.rvdata2|rvdata|rxdata` 만 저장 데이터 폴더(BINGSU_SAVE_DIR)로 돌린다.
    /// `Dir.glob("Save*.rvdata2")` 는 그 폴더에서 찾아 원래 모양(상대 이름)으로 돌려준다(게임이 이름에서 번호를 뽑는다).
    /// 엔진 windows_fs.rb 뒤에 돌아 그 감싸기(대소문자 무시) 위에 얹힌다. windows_fs 의 "예전 빌드 저장 되살리기"는 저장 데이터 폴더의
    /// 맨 이름 저장 파일을 게임 폴더로 옮겨 버리므로 이 게임에서는 끈다. 2026-11-17 부터 XP 에도 넣는다: 일반 XP 의 `Save1.rxdata`, 그리고
    /// 옛 Essentials(v16~18)는 `RTP.getSaveFolder` 가 Windows '저장된 게임' 폴더를 못 찾으면 게임 폴더(".")를 써서 `./Game.rxdata` 가
    /// 게임 폴더에 남았다(Pokemon Z). v19 이상은 System.data_directory 절대 경로라 걸리지 않는다. Ruby 1.8 문법 안에서만 쓴다
    private static let savesScript = """
    # 빙수: VX·VX Ace 저장 파일을 저장 데이터 폴더로 (BrassBowlEngine.savesScript)
    module BingsuSaves
      # Save1.rxdata(XP)·Save1.rvdata(VX)·Save01.rvdata2(Ace), 옛 Essentials(v16~18)의 Game.rxdata·Game_2.rxdata·
      # Game_autosave.rxdata·Game.rxdata.bak (RTP.getSaveFolder 가 Windows 저장 폴더를 못 찾으면 "." = 게임 폴더를 써서 "./Game.rxdata")
      NAME = /\\A(?:\\.[\\\\\\/])?(?:Save\\d*\\.(?:rvdata2|rvdata|rxdata)|Game(?:_[A-Za-z0-9]+)*\\.rxdata(?:\\.bak)?)\\z/i
      GLOB = /\\A(?:\\.[\\\\\\/])?(?:Save[^\\\\\\/]*\\.(?:rvdata2|rvdata|rxdata)|Game[^\\\\\\/]*\\.rxdata)\\z/i
      @dir = nil
      def self.dir
        return @dir if @dir
        d = ENV["BINGSU_SAVE_DIR"].to_s
        d = System.data_directory.to_s if d.empty? && defined?(System) && System.respond_to?(:data_directory)
        d = d.gsub(/[\\\\\\/]+\\z/, "")
        @dir = d.empty? ? nil : d
      end
      def self.map(path)
        return path unless path.is_a?(String) && dir
        s = path.strip
        return path unless s =~ NAME
        "#{dir}/#{s.sub(/\\A\\.[\\\\\\/]/, '')}"
      end
      def self.glob?(pat)
        pat.is_a?(String) && dir && pat.strip =~ GLOB ? true : false
      end
      def self.glob(pat)
        s = pat.strip
        lead = s[/\\A\\.[\\\\\\/]/] || ""
        want = s[lead.length..-1]
        names = (Dir.entries(dir) rescue [])
        names.select { |n| n =~ NAME && File.fnmatch(want, n) }.sort.map { |n| lead + n }
      end
      # 클래스(모듈)의 클래스 메서드를 감싼다. which = 돌릴 인자 번호들 (:all 이면 전부)
      def self.wrap(target, names, which = [0])
        sc = class << target; self; end
        names.each do |m|
          next unless sc.method_defined?(m) || sc.private_method_defined?(m)
          a = "_bingsu_saves_" + m.to_s.sub("?", "_p")
          next if sc.method_defined?(a) || sc.private_method_defined?(a)
          sc.send(:alias_method, a, m)
          idx = which == :all ? "(0...args.length).to_a" : which.inspect
          sc.class_eval("def #{m}(*args, &blk); #{idx}.each { |i| args[i] = BingsuSaves.map(args[i]) if i < args.length }; #{a}(*args, &blk); end")
          sc.send(:ruby2_keywords, m) if sc.respond_to?(:ruby2_keywords, true)
        end
      end
    end

    if defined?(MKXPSaveFS)
      module MKXPSaveFS
        def self.recover_legacy_save(*a); nil; end
        def self.recover_glob_matches(*a); nil; end
      end
    end

    BingsuSaves.wrap(File, [:open, :new, :exist?, :exists?, :file?, :size, :size?, :zero?, :mtime, :atime, :ctime, :stat,
                            :read, :binread, :readlines, :foreach, :write, :binwrite, :readable?, :writable?])
    BingsuSaves.wrap(File, [:delete, :unlink], :all)
    BingsuSaves.wrap(File, [:rename], [0, 1])
    BingsuSaves.wrap(FileTest, [:exist?, :exists?, :file?, :size, :size?, :zero?])
    BingsuSaves.wrap(IO, [:read, :binread, :readlines, :foreach])

    class << Dir
      alias_method :_bingsu_saves_glob, :glob
      def glob(pattern, *args, &blk)
        return _bingsu_saves_glob(pattern, *args, &blk) unless BingsuSaves.glob?(pattern)
        found = BingsuSaves.glob(pattern)
        return found unless blk
        found.each { |f| blk.call(f) }
        nil
      end
      alias_method :_bingsu_saves_brackets, :[]
      def [](*patterns)
        return _bingsu_saves_brackets(*patterns) unless patterns.length == 1 && BingsuSaves.glob?(patterns[0])
        BingsuSaves.glob(patterns[0])
      end
      ruby2_keywords :glob if respond_to?(:ruby2_keywords, true)
    end

    module Kernel
      alias_method :_bingsu_saves_load_data, :load_data
      alias_method :_bingsu_saves_save_data, :save_data
      def load_data(path, *args)
        _bingsu_saves_load_data(BingsuSaves.map(path), *args)
      end
      def save_data(obj, path, *args)
        _bingsu_saves_save_data(obj, BingsuSaves.map(path), *args)
      end
      module_function :load_data, :save_data
    end
    System.puts("[bingsu_saves] Save*.rvdata2/.rvdata -> #{BingsuSaves.dir}") if defined?(System) && System.respond_to?(:puts)
    """

    // MARK: 진단 정보용 엔진 기록 (ReceiptSlip)

    /// 게임 쪽 Ruby 가 마지막 실행의 핵심 줄을 적는 파일. 실행마다 새로 쓴다 (24줄까지, 바뀔 때만 쓰기)
    nonisolated static let receiptTraceFile = ReceiptDesk.folder.appendingPathComponent("brass-trace.txt")
    private static let receiptScriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("bingsu-receipt.rb")

    /// 화면 크기(Graphics.width/height)가 바뀔 때, 게임이 resize_screen 을 부를 때, 게임 스크립트가 정한 화면 크기 상수
    /// (Essentials 의 Settings::SCREEN_WIDTH 등)가 보일 때 한 줄씩 적는다. 엔진 해상도와 게임이 원하는 크기가 다르면
    /// 화면이 한쪽에 작게 그려지는 문제(포켓몬 Z 한글 패치 + Ruby 3.1, 2026-11-14)를 바로 알 수 있다.
    /// 매 프레임은 숫자 하나만 올리고, 30프레임마다 크기를 비교한다. 파일은 바뀔 때만 쓴다.
    /// Ruby 1.8·1.9 에서도 읽히게 ASCII 와 1.8 문법만 쓴다
    private static let receiptScript = """
    # Bingsu: diagnostics trace (BrassBowlEngine.receiptScript)
    module BingsuReceipt
      @path = ENV["BINGSU_RECEIPT_FILE"]
      @lines = []
      @tick = 0
      @size = nil
      @want = nil
      @resize = nil
      @t0 = Time.now
      def self.add(s)
        return unless @path
        @lines << sprintf("%7.1fs %s", Time.now - @t0, s)
        @lines.shift while @lines.length > 24
        File.open(@path, "w") { |f| f.write(@lines.join("\n") + "\n") }
      rescue StandardError
        @path = nil
      end
      def self.const2(a, b)
        w = eval(a) rescue nil
        h = eval(b) rescue nil
        return nil unless w.is_a?(Integer) && h.is_a?(Integer)
        "#{w}x#{h} (#{a})"
      end
      def self.want
        const2("Settings::SCREEN_WIDTH", "Settings::SCREEN_HEIGHT") ||
          const2("DEFAULTSCREENWIDTH", "DEFAULTSCREENHEIGHT") ||
          const2("SCREEN_WIDTH", "SCREEN_HEIGHT")
      end
      def self.resized(w, h)
        s = "#{w}x#{h}"
        return if s == @resize
        @resize = s
        add("resize_screen(#{w}, #{h})")
      end
      def self.tick
        @tick += 1
        return unless @tick % 30 == 1
        if @tick == 1
          add("start ruby #{RUBY_VERSION} rgss #{defined?(RGSS_VERSION) ? RGSS_VERSION : '?'}")
          add("frame_rate #{Graphics.frame_rate}") if Graphics.respond_to?(:frame_rate)
        end
        if Graphics.respond_to?(:width)
          s = "#{Graphics.width}x#{Graphics.height}"
          if s != @size
            add(@size ? "screen #{@size} -> #{s}" : "screen #{s}")
            @size = s
          end
        end
        if @tick < 30 * 600
          w = want
          if w && w != @want
            add("game wants #{w}")
            @want = w
          end
        end
        if defined?($ResizeFactor) && $ResizeFactor && @tick % 300 == 1
          f = "resize_factor #{$ResizeFactor}"
          if f != @factor
            add(f)
            @factor = f
          end
        end
      rescue StandardError
      end
    end
    class << Graphics
      alias_method :bingsu_receipt_update, :update
      def update(*a)
        BingsuReceipt.tick
        bingsu_receipt_update(*a)
      end
      if method_defined?(:resize_screen)
        alias_method :bingsu_receipt_resize_screen, :resize_screen
        def resize_screen(*a)
          BingsuReceipt.resized(a[0], a[1]) rescue nil
          bingsu_receipt_resize_screen(*a)
        end
      end
    end
    """

    static let restartMessage = "이 게임은 한 번 끝나면 빙수를 다시 열어야 다시 할 수 있어요. 앱 전환기에서 빙수를 위로 밀어 닫은 뒤 다시 열어 주세요."

    private func engineEnded() {
        guard let id = runningDishID ?? { if case .ended(let i, _) = phase { return i }; return nil }() else { return }
        let clean = (sym("mkxp_didEngineExitCleanly", IntFn.self)?() ?? 0) != 0
        let first = !hasEnded
        phase = .ended(dishID: id, clean: clean)
        textInputActive = false
        guard first else { return }
        NSLog("[BrassBowl] 엔진 끝남 clean=\(clean)")
        // **끝날 때 남은 기록을 마저 읽는다.** 기록은 2초마다 읽는데, 그 사이에 게임을 닫으면
        // "읽음" 이 영영 안 넘어와 켜는 중 표시가 남았다 — 멀쩡히 닫은 게임이 다음 판에
        // 번역 없이 켜졌다 (2026-12-03 기기). 깨끗하게 끝난 판은 죽은 것이 아니므로 표시도 지운다
        if jamOn {
            for line in JamBridge.drainLog() {
                NSLog("[Jam] 루비: \(line)")
                if JamLoader.isAlive(line) { JamLoader.disarm(id) }
            }
            if clean { JamLoader.disarm(id) }
        }
        jamOn = false
        stopJamTimer()
        // 게임이 마지막으로 쓴 Game.rxdata 를 save.json 으로 묶고 iCloud 로 올린다
        if let d = dish {
            IceTray.sync(d, allowUnpack: true)
            Igloo.shared.afterPlay(d, stillRunning: false)
        }
    }

    fileprivate func gameRectChanged(_ r: CGRect) {
        guard runningDishID != nil else { return }
        gameRect = r
        let a = r.width / r.height
        guard a > 0.3, a < 4 else { return }
        if let old = gameAspect, abs(old - a) / old < 0.01 { return }
        NSLog("[BrassBowl] 게임 화면 비율 \(String(format: "%.3f", a))")
        gameAspect = a
    }

    /// 첫 프레임이 그려졌다
    fileprivate func frameRendered() {
        if case .booting(let id) = phase { phase = .playing(dishID: id) }
        // 번역 돌리기를 여기서 부르지 않는다 — 엔진의 "프레임 그려짐"은 **한 번만 오는 신호**다
        // (`app_bridge.cpp:973` 이 exchange(false) 로 비운다. 켤 때와 돌아올 때뿐).
        // 매 프레임이라고 보고 프레임 수를 세면 영영 돌지 않는다 — 실기기에서 그 증상을 봤다
        if jamOn { startJamTimer() }
    }

    // MARK: - 글 자동 번역 (빌드 61)

    /// 이 판에서 번역이 켜져 있나
    private var jamOn: Bool {
        get { _jamOn }
        set { _jamOn = newValue }
    }

    /// Ruby 가 남긴 기록을 빙수 로그로 옮긴다. **Ruby 가 조용하면 무엇이 걸렸는지 알 수가 없다** —
    /// 1·2층이 통째로 안 걸린 것을 실기기에서야 알았다. 번역은 여기서 하지 않는다(미리 번역이 한다)
    private static let jamEvery: TimeInterval = 2.0

    private func startJamTimer() {
        guard jamOn, jamTimer == nil else { return }
        let t = Timer(timeInterval: Self.jamEvery, repeats: true) { _ in
            Task { @MainActor in BrassBowlEngine.shared.jamTick() }
        }
        RunLoop.main.add(t, forMode: .common)
        jamTimer = t
    }

    private func stopJamTimer() {
        jamTimer?.invalidate()
        jamTimer = nil
    }

    private func jamTick() {
        guard jamOn else { return }
        for line in JamBridge.drainLog() {
            NSLog("[Jam] 루비: \(line)")
            // 번역 파일을 읽힌 판이 무사히 돌고 있다 — 켜는 중 표시를 지운다
            if JamLoader.isAlive(line), let id = runningDishID { JamLoader.disarm(id) }
        }
    }

    private func registerCallbacks() {
        sym("mkxp_setEngineTerminatedCallback", SetUserCbFn.self)?({ _ in
            Task { @MainActor in BrassBowlEngine.shared.engineEnded() }
        }, nil)
        sym("mkxp_setFrameRenderedCallback", SetUserCbFn.self)?({ _ in
            Task { @MainActor in BrassBowlEngine.shared.frameRendered() }
        }, nil)
        sym("mkxp_setErrorMessageCallback", SetMsgCbFn.self)?({ msg, _ in
            guard let msg else { return }
            let text = String(cString: msg)
            Task { @MainActor in
                NSLog("[BrassBowl] 엔진 오류: \(text)")
                BrassBowlEngine.shared.errorMessage = text
                if let id = BrassBowlEngine.shared.runningDishID { ReceiptDesk.shared.noteError(dishID: id, kind: .engine, message: text) }
            }
        }, nil)
        sym("mkxp_setInfoMessageCallback", SetMsgCbFn.self)?({ msg, _ in
            // 정보 창(게임이 print 로 띄우는 것)은 로그만 남기고 바로 닫는다
            let text = msg.map { String(cString: $0) } ?? ""
            Task { @MainActor in
                NSLog("[BrassBowl] 엔진 알림: \(text)")
                BrassBowlEngine.shared.call("mkxp_signalInfoDismissed")
            }
        }, nil)
        sym("mkxp_setTextInputModeCallback", SetModeCbFn.self)?({ active, _ in
            Task { @MainActor in BrassBowlEngine.shared.textInputActive = active != 0 }
        }, nil)
        // 효과음 진동: 울타리(fence.c)가 넘기는 효과음 이름 (게임 스크립트가 고를 수 있는 값이라 길이만 보고 문자열로 복사)
        sym("mkxp_sfxSetHandler", SfxHandlerSetFn.self)?({ name in
            guard let name, strnlen(name, 256) < 256 else { return }
            let text = String(cString: name)
            Task { @MainActor in BrassBowlEngine.shared.sfx(text) }
        })
        // 게임 그림이 그려지는 자리(점 단위). 엔진이 빙수가 준 자리 안에 비율을 지켜 넣으므로 가로/세로가 곧 게임 해상도 비율
        sym("mkxp_setGameRectChangedCallback", SetRectCbFn.self)?({ x, y, w, h, _ in
            guard w > 8, h > 8 else { return }
            let r = CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w), height: CGFloat(h))
            Task { @MainActor in BrassBowlEngine.shared.gameRectChanged(r) }
        }, nil)
    }

    func dismissError() {
        errorMessage = nil
        call("mkxp_signalErrorDismissed")
    }

    // MARK: 조작

    func key(_ scancode: Int32, down: Bool) {
        guard runningDishID != nil else { return }
        sym("mkxp_injectKeyEvent", KeyFn.self)?(scancode, down ? 1 : 0)
    }

    func pushText(_ text: String) {
        guard runningDishID != nil else { return }
        text.withCString { sym("mkxp_pushTextInput", StrFn.self)?($0) }
    }

    // MARK: 글자 모드 (빌드 42)

    private enum FeedStep { case down(Int32), up(Int32), text(String), wait(Double) }
    private var feedQueue: [FeedStep] = []
    private var feeding = false

    /// 게임 키보드 글자 모드의 입력을 차례로 보낸다. 사이를 벌리는 이유:
    /// Essentials 글자 창은 지우기·Enter 를 본 프레임에는 글자 읽기(Input.gets)를 건너뛴다.
    /// 그래서 지우기 뒤 글자, 글자 뒤 Enter 가 같은 프레임에 오지 않도록 몇 프레임씩 띄운다
    func feed(_ op: GameKeyboard.TextOp) {
        switch op {
        case .edit(let back, let text):
            if FileManager.default.fileExists(atPath: Self.entryDeleteFile.path) {
                // 지우기도 글자로: 한 묶음으로 들어가 게임이 같은 순서로 처리한다
                let t = String(repeating: Self.deleteChar, count: back) + text
                if !t.isEmpty { feedQueue += [.text(t), .wait(0.05)] }
            } else {
                // 글자 칸을 모르는 게임: 지우기 키를 누르고 프레임이 지나간 뒤 글자
                for _ in 0..<back { feedQueue += [.down(42), .wait(0.1), .up(42), .wait(0.05)] }
                if !text.isEmpty { feedQueue += [.text(text), .wait(0.05)] }
            }
        case .tap(let code):
            guard let sc = BrassKeys.scancode(code) else { return }
            feedQueue += [.down(sc), .wait(0.07), .up(sc), .wait(0.03)]
        }
        runFeed()
    }

    func clearFeed() { feedQueue = [] }

    private func runFeed() {
        guard !feeding else { return }
        while !feedQueue.isEmpty {
            let step = feedQueue.removeFirst()
            switch step {
            case .down(let sc): key(sc, down: true)
            case .up(let sc): key(sc, down: false)
            case .text(let t): pushText(t)
            case .wait(let sec):
                feeding = true
                DispatchQueue.main.asyncAfter(deadline: .now() + sec) { [weak self] in
                    self?.feeding = false
                    self?.runFeed()
                }
                return
            }
        }
    }

    /// 홈으로 나가거나 앱이 뒤로 갈 때 멈춘다 (소리도 멈춤)
    func pause() { if runningDishID != nil { call("mkxp_requestPause") } }
    func resume() { if runningDishID != nil { call("mkxp_requestResume") } }

    /// 게임 종료. 엔진은 SDL_QUIT 을 받고 끝낸다 → engineEnded
    func terminate() {
        guard runningDishID != nil else { return }
        NSLog("[BrassBowl] 종료 요청")
        call("mkxp_requestTerminate")
    }

    var averageFPS: Double { runningDishID == nil ? 0 : (sym("mkxp_getAverageFPS", DoubleFn.self)?() ?? 0) }

    var details: String {
        guard handle != nil, let p = sym("mkxp_getDetails", CStrFn.self)?() else { return "" }
        return String(cString: p)
    }

    // MARK: 진단 정보 (읽기만)

    private typealias SizeOutFn = @convention(c) (UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?) -> Bool
    private typealias CopyRGBAFn = @convention(c) (UnsafeMutablePointer<UInt8>?, Int32, UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?) -> Bool
    private typealias RegionOutFn = @convention(c) (UnsafeMutablePointer<Float>?, UnsafeMutablePointer<Float>?, UnsafeMutablePointer<Float>?,
                                                     UnsafeMutablePointer<Float>?, UnsafeMutablePointer<Bool>?) -> Bool

    /// 엔진이 일시정지할 때 찍어 둔 마지막 화면의 크기 (게임 화면 버퍼 = 엔진 해상도). 한 번도 멈춘 적 없으면 nil
    var snapshotSize: CGSize? {
        guard handle != nil, let f = sym("mkxp_getSnapshotSize", SizeOutFn.self) else { return nil }
        var w: Int32 = 0, h: Int32 = 0
        guard f(&w, &h), w > 0, h > 0 else { return nil }
        return CGSize(width: Int(w), height: Int(h))
    }

    /// 일시정지 때 찍어 둔 게임 화면 (진단 정보에 같이 넣을 스크린숏). 너무 크면 nil
    func snapshotImage() -> UIImage? {
        guard let size = snapshotSize, size.width * size.height <= 4096 * 4096,
              let copy = sym("mkxp_copySnapshotRGBA", CopyRGBAFn.self) else { return nil }
        let w = Int(size.width), h = Int(size.height)
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        var ow: Int32 = 0, oh: Int32 = 0
        let ok = buf.withUnsafeMutableBufferPointer { copy($0.baseAddress, Int32($0.count), &ow, &oh) }
        guard ok, Int(ow) == w, Int(oh) == h else { return nil }
        // 엔진 FBO 는 알파가 0 일 수 있어 알파를 무시한다
        guard let provider = CGDataProvider(data: Data(buf) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// 진단 정보 › 화면에 붙일 엔진 쪽 값
    func receiptScreenLines() -> [ReceiptSlip.Line] {
        typealias L = ReceiptSlip.Line
        var out: [L] = []
        guard handle != nil else { return [L(key: "엔진", value: "이번에 불러오지 않음")] }
        if let s = snapshotSize { out.append(L(key: "엔진 화면 버퍼", value: "\(Int(s.width))×\(Int(s.height)) (마지막 일시정지 때)")) }
        if let r = gameRect {
            out.append(L(key: "엔진이 그린 자리", value: "x \(ReceiptSlip.pt(r.minX)) · y \(ReceiptSlip.pt(r.minY)) · \(ReceiptSlip.pt(r.width))×\(ReceiptSlip.pt(r.height)) pt"))
        }
        if let a = gameAspect { out.append(L(key: "게임이 알려 준 비율", value: String(format: "%.3f", a))) }
        if let f = sym("mkxp_getHostViewportRegion", RegionOutFn.self) {
            var x: Float = 0, y: Float = 0, w: Float = 0, h: Float = 0, portrait = false
            if f(&x, &y, &w, &h, &portrait) {
                out.append(L(key: "빙수가 준 영역", value: String(format: "x %.3f · y %.3f · w %.3f · h %.3f (창 비율, %@)", x, y, w, h, portrait ? "세로" : "가로")))
            }
        }
        if let t = sym("mkxp_getTargetFPS", IntFn.self)?(), t > 0 {
            out.append(L(key: "게임 목표 FPS", value: "\(t) (지금 평균 \(String(format: "%.1f", averageFPS)))"))
        }
        return out
    }

    func setSafeArea(_ i: UIEdgeInsets) {
        guard handle != nil else { return }
        sym("mkxp_setSafeAreaInsets", InsetsFn.self)?(Float(i.top), Float(i.bottom), Float(i.left), Float(i.right))
    }

    /// 게임 화면을 창의 일부(0~1 비율)에만 그리게 한다. 비율은 엔진이 지킨다(가운데 맞춤)
    func setViewport(_ r: CGRect, in size: CGSize) {
        guard handle != nil, size.width > 0, size.height > 0 else { return }
        sym("mkxp_setHostViewportRegion", RegionFn.self)?(Float(r.minX / size.width), Float(r.minY / size.height),
                                                         Float(r.width / size.width), Float(r.height / size.height),
                                                         size.height > size.width)
    }

    /// 엔진이 만든 SDL 창. 빙수 창으로 그 뷰를 옮겨 붙인다(BrassBowlView)
    var gameWindow: UIWindow? {
        guard handle != nil, let p = sym("mkxp_getGameWindow", PtrFn.self)?() else { return nil }
        return Unmanaged<UIWindow>.fromOpaque(p).takeUnretainedValue()
    }

    private func call(_ name: String) { sym(name, VoidFn.self)?() }

    private func setSetting(_ key: String, _ value: String) {
        key.withCString { k in value.withCString { v in sym("mkxp_setSetting", Str2Fn.self)?(k, v) } }
    }
}

/// 게임 폴더를 보고 Ruby 버전·문법 변환을 고른다.
/// - mkxp.json 이 있거나 Ruby 3 DLL 을 들고 온 게임(Essentials 20~21 등) → Ruby 3.1 그대로("modern").
///   단 스크립트가 Ruby 1.8 문법뿐이면(RubyScriptScan) 아래 옛 게임 규칙으로
/// - VX Ace(RGSS3, 원래 Ruby 1.9.2) → 1.9, legacy
/// - 그 밖의 옛 게임(XP·VX, Ruby 1.8 문법) → 1.8, legacy
/// `override`("18"/"19"/"31", 이 게임 설정 › 고급 또는 BINGSU_RUBY)가 있으면 Ruby 만 그 값. 3.1 의 modern 문법은 원래 modern 인 게임만
struct RubyProfile: Equatable {
    let ruby: String
    let syntax: String

    static let choices = ["18", "19", "31"]

    static func detect(folder: URL, rgss: RGSSVersion = .xp, override: String? = nil) -> RubyProfile {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        var modern = names.contains("mkxp.json") || names.contains { $0.lowercased().hasPrefix("x64-msvcrt-ruby3") }
        // mkxp.json 이 있어도 스크립트가 Ruby 1.8 문법뿐이면(옛 Essentials 에 신형 mkxp-z 설정만 담아 배포) 옛 게임으로.
        // 3.1 로 돌리면 그 스크립트를 엔진이 건너뛰어 시작하지 못한다 (RubyScriptScan, 포켓몬 Z V2.18)
        if modern, override == nil, let scan = RubyScriptScan.scan(folder: folder), scan.legacyOnly {
            NSLog("[BrassBowl] 스크립트가 Ruby 1.8 문법 (\(scan.legacyCount)곳, 예: \(scan.legacyHits.prefix(2).joined(separator: ", "))) → 3.1 대신 옛 Ruby")
            modern = false
        }
        let auto: RubyProfile = modern ? RubyProfile(ruby: "31", syntax: "modern")
            : rgss == .vxAce ? RubyProfile(ruby: "19", syntax: "legacy") : RubyProfile(ruby: "18", syntax: "legacy")
        guard let o = override, choices.contains(o), o != auto.ruby else { return auto }
        return RubyProfile(ruby: o, syntax: o == "31" && modern ? "modern" : "legacy")
    }
}
