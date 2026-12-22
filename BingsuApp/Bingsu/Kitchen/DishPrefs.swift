import SwiftUI
import Combine

/// 가상 패드 설정 한 벌. 전역 기본값과 게임별 덮어쓰기에 같이 쓴다.
struct PadPrefs: Codable, Equatable {
    var kind: PadKind = .simple
    var scale: Double = 1.0
    var opacity: Double = 0.55
    var floatingStick = true
    var showLabels = false
    var haptics = true
    var leftHanded = false   // 한손 배치를 왼손 엄지 쪽으로
    /// 스킨 id. nil = 얼음 (빌드 24 에서 더함, 예전 파일엔 없음 → nil)
    var skin: String? = nil
    /// 사용자 배치. 키 `<phone|pad>.<landscape|portrait>.<kind>`, 없는 키는 기본 배치 (빌드 24 에서 더함)
    var layouts: [String: PadArrangement]? = nil
    /// 가리키는 패드 id (docs/pad-system/DESIGN.md, 2026-12-05). `bingsu.<종류>` = 빙수 기본, 그 밖 = 내 패드(`PadLibrary`).
    /// nil = 예전 방식(kind + layouts 그대로). 전역에서 nil 이면 아직 고른 적 없음 → 게임에 맞는 배치 규칙
    var pad: String? = nil

    var effectiveSkin: String { skin ?? SpoonSkin.defaultID }

    /// 전역 설정 키 (SettingsView·BowlContainerView 의 @AppStorage 와 같은 이름)
    static let skinKey = "spoon.skin", layoutsKey = "spoon.layouts", kindKey = "spoon.kind", padKey = "spoon.pad"

    /// 사용자가 설정 › 가상 패드에서 종류를 한 번이라도 골랐는가. 고른 적이 없으면 게임에 맞는 배치를
    /// 게임마다 규칙이 정한다 (`CutlerySet.suggestedKind(for:)`). 한 번 고르면 그 값이 모든 게임에 쓰인다
    static var globalKindChosen: Bool {
        UserDefaults.standard.string(forKey: kindKey) != nil || UserDefaults.standard.string(forKey: padKey) != nil
    }

    func arrangement(idiom: UIUserInterfaceIdiom, landscape: Bool) -> PadArrangement? {
        layouts?[PadArrangement.key(idiom: idiom, landscape: landscape, kind: kind)]
    }

    /// LT·RT 가 있는 배치인지: 가로·세로 중 하나라도 (사용자 배치가 있으면 그것, 없으면 종류의 기본 배치에) LT·RT 가 둘 다 있으면 true
    func providesTriggers(idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> Bool {
        [true, false].contains { o in
            arrangement(idiom: idiom, landscape: o).map { $0.element("button.lt") != nil && $0.element("button.rt") != nil }
                ?? (o && kind == .oneHand ? false : kind.hasTriggers)
        }
    }

    /// 왼쪽 스틱이 있는 배치인지 ("움직이는 스틱" 설정이 의미 있음). 같은 방식으로 가로·세로를 본다
    func providesStick(idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> Bool {
        [true, false].contains { o in
            arrangement(idiom: idiom, landscape: o).map { $0.element("stick.left") != nil } ?? kind.hasStick
        }
    }

    /// 전역 설정(@AppStorage 키)에 쓴다. 바꾸는 즉시 SettingsView·게임 화면의 @AppStorage 가 따라온다
    static func setGlobal(_ p: PadPrefs, _ d: UserDefaults = .standard) {
        d.set(p.kind.rawValue, forKey: "spoon.kind"); d.set(p.scale, forKey: "spoon.scale"); d.set(p.opacity, forKey: "spoon.opacity")
        d.set(p.floatingStick, forKey: "spoon.floatingStick"); d.set(p.showLabels, forKey: "spoon.showLabels")
        d.set(p.haptics, forKey: "spoon.haptics"); d.set(p.leftHanded, forKey: "spoon.leftHanded")
        if let s = p.skin { d.set(s, forKey: skinKey) } else { d.removeObject(forKey: skinKey) }
        d.set(encodeLayouts(p.layouts), forKey: layoutsKey)
        if let id = p.pad { d.set(id, forKey: padKey) } else { d.removeObject(forKey: padKey) }
    }

    /// 전역 `spoon.layouts` 의 JSON. 비었으면 nil (키를 지움)
    static func encodeLayouts(_ l: [String: PadArrangement]?) -> Data? {
        guard let l, !l.isEmpty else { return nil }
        return try? JSONEncoder().encode(l)
    }
    static func decodeLayouts(_ d: Data?) -> [String: PadArrangement]? {
        guard let d, let l = try? JSONDecoder().decode([String: LossyArrangement].self, from: d) else { return nil }
        let out = l.compactMapValues(\.value).filter { PadArrangement.isValidKey($0.key) }
        return out.isEmpty ? nil : out
    }

    /// 배치 하나가 깨져도 나머지는 읽는다
    struct LossyArrangement: Decodable {
        var value: PadArrangement?
        init(from decoder: Decoder) throws { value = try? PadArrangement(from: decoder) }
    }

    /// 전역 설정(@AppStorage 키)에서 읽는다
    static func global(_ d: UserDefaults = .standard) -> PadPrefs {
        var p = PadPrefs()
        if let k = d.string(forKey: "spoon.kind"), let kind = PadKind(rawValue: k) { p.kind = kind }
        if d.object(forKey: "spoon.scale") != nil { p.scale = d.double(forKey: "spoon.scale") }
        if d.object(forKey: "spoon.opacity") != nil { p.opacity = d.double(forKey: "spoon.opacity") }
        if d.object(forKey: "spoon.floatingStick") != nil { p.floatingStick = d.bool(forKey: "spoon.floatingStick") }
        if d.object(forKey: "spoon.showLabels") != nil { p.showLabels = d.bool(forKey: "spoon.showLabels") }
        if d.object(forKey: "spoon.haptics") != nil { p.haptics = d.bool(forKey: "spoon.haptics") }
        p.leftHanded = d.bool(forKey: "spoon.leftHanded")
        if let s = d.string(forKey: skinKey), !s.isEmpty { p.skin = s }
        p.layouts = decodeLayouts(d.data(forKey: layoutsKey))
        if let id = d.string(forKey: padKey), !id.isEmpty { p.pad = String(id.prefix(64)) }
        return p
    }
}

extension PadPrefs {
    /// 나중에 더한 항목(leftHanded·skin·layouts)이 없는 예전 게임별 설정도 읽히게, 빠진 키는 기본값.
    /// skin·layouts 는 깨져 있어도(다른 기기에서 온 이상한 값) 패드 설정 전체를 잃지 않게 그 값만 버린다
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PadPrefs()
        kind = try c.decodeIfPresent(PadKind.self, forKey: .kind) ?? d.kind
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? d.scale
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? d.opacity
        floatingStick = try c.decodeIfPresent(Bool.self, forKey: .floatingStick) ?? d.floatingStick
        showLabels = try c.decodeIfPresent(Bool.self, forKey: .showLabels) ?? d.showLabels
        haptics = try c.decodeIfPresent(Bool.self, forKey: .haptics) ?? d.haptics
        leftHanded = try c.decodeIfPresent(Bool.self, forKey: .leftHanded) ?? d.leftHanded
        skin = (try? c.decodeIfPresent(String.self, forKey: .skin)).flatMap { $0 }.map { String($0.prefix(40)) }
        if let l = (try? c.decodeIfPresent([String: LossyArrangement].self, forKey: .layouts)).flatMap({ $0 }) {
            let out = l.compactMapValues(\.value).filter { PadArrangement.isValidKey($0.key) }
            layouts = out.isEmpty ? nil : out
        }
        pad = (try? c.decodeIfPresent(String.self, forKey: .pad)).flatMap { $0 }.map { String($0.prefix(64)) }
    }
}

/// 게임 하나의 설정: 패드 덮어쓰기(없으면 전역), 표지 이미지.
struct DishPrefs: Codable, Equatable {
    var pad: PadPrefs?            // nil = 전역 설정 사용
    var coverFile: String?        // Documents/Covers/<파일>
    var quality: Quality?         // 사용자가 고른 화질. nil = 자동(벤치마크 권장값)
    var recommendedQuality: Quality?   // 첫 실행 벤치마크가 정한 권장 화질
    var fpsLimit: FpsLimit?       // 사용자가 고른 프레임 제한. nil = 자동(게임 기본값 + 뜨거워지면 30)
    var playInSilent: Bool?       // 무음 모드에서도 소리 재생. nil = 설정 › 소리·진동의 값 (빌드 21 에서 더함, 예전 파일엔 없음 → nil)
    var musicRate: MusicRate?     // 포켓로그 배경음악 음질. nil = 절약(24kHz) (빌드 23 에서 더함, 예전 파일엔 없음 → nil)
    var audioCache: Bool?         // 포켓로그 소리·그림·JSON 을 기기에 저장해 다시 받지 않기. nil = 켬 (2026-11-01 사용자 결정: 설정에서 끌 수 있게)
    /// 일시정지 › 3D 그리기 가속 (BowlScripts.drawFix): 화면 캔버스를 읽어 와 다시 덮는 그리기를 줄인다. nil = 켬, false = 끔 (빌드 63 은 원하는 사람만 켰고, 빌드 65 부터 기본 켬, 사용자 2026-12-10)
    var drawFix: Bool?
    var allowOnline: Bool?        // 기기 안 게임(RPG Maker·Electron·MV·MZ, 웹 계열은 빌드 45 부터)의 온라인 접속 허용. nil = 켬 (2026-10-31 사용자 결정: 기본 온라인. 빌드 22 에서 더함, 예전 파일엔 없음 → nil)
    var rubyOverride: String?     // RPG Maker 게임의 Ruby 버전 "18"/"19"/"31". nil = 자동 (빌드 26 에서 더함, 예전 파일엔 없음 → nil). 설정 화면에서 뺐고 더는 읽지 않음 — 저장 파일 호환 때문에 남겨 둠
    var rtpNoticeShown: Bool?     // RTP 가 필요하다는 안내를 이 게임에서 한 번 보였다 (빌드 26)
    var pixelSharp: Bool?         // RPG Maker MV·MZ 화면을 픽셀 그대로(흐리지 않게). nil = 켬 (빌드 27 에서 더함, 예전 파일엔 없음 → nil)
    /// 새 모양 Electron 게임의 조작 방식 "pointer"(터치)·"pad"(가상 패드). nil = 자동(가져올 때 판별한 값).
    /// 모르는 글자가 와도 파일 전체를 못 읽는 일이 없게 글자로 둔다 (빌드 38 에서 더함, 예전 파일엔 없음 → nil)
    var inputStyle: String?
    var keyStrip: Bool?           // 키보드 키 줄 보기. nil = 자동(터치 방식이면 보임) (빌드 38)
    /// 이 게임만의 키 설정(컨트롤러·하드웨어 키보드, Spoon/KeyMap.swift). nil = 전역 키 설정 (2026-11-14 에 더함, 예전 파일엔 없음 → nil).
    /// 게임을 지우면 이 파일과 함께 지워진다
    var keyMap: KeyMap?
    /// 웹 게임에 준 권한 "camera"·"microphone"·"motion" → 허용/거부. 없는 항목 = 게임이 요청할 때 묻는다 (빌드 45 보안 3차, 예전 파일엔 없음 → nil).
    /// 게임 자신의 주소에서 온 요청만 기억한다. 게임 안의 다른 사이트 창이 요청하면 늘 묻고 기억하지 않는다
    var media: [String: Bool]?
    /// RPG Maker(BrassBowl) 게임에서 빙수 보조 훅(빠른 저장·세이브 카드·좌표 방어·진동·두벌식 자동 키보드·방 열기)을 끄고 순정으로 실행.
    /// nil/false = 켬(기본), true = 끔. 미지의 팬게임/패치와 스크립트가 충돌할 때의 탈출구 (빌드 56)
    var disableHelperHooks: Bool?
    /// 이 게임의 번역 설정(`Jam/JamDict.swift`). nil = 끔(기본) — 켜기·원문 언어·어투·원문 병기.
    /// 사전 자체는 `Application Support/Translate/<id>.json` 에 따로 있다 (빌드 61 에서 더함, 예전 파일엔 없음 → nil)
    var jam: JamPrefs?
    /// 웹 게임의 WebKit 그림 겹침 보정(BowlScripts.canvasSnapshot)을 끈다. nil/false = 켬(기본), true = 끔.
    /// 보정이 다른 게임과 충돌할 때의 탈출구 (레조넌스 빔 두 갈래, 2026-11-28)
    var disableCanvasSnapshot: Bool?

    /// 실제로 쓸 조작 방식: 직접 고른 값 → 보정 파일(Syrup, both = 터치) → 판별 값. 새 모양 Electron·NW.js 게임이 아니면 nil
    func effectiveInputStyle(_ dish: Dish) -> ElectronInfo.InputStyle? {
        guard dish.isRedBean, let found = dish.electron?.inputStyle else { return nil }
        if let mine = inputStyle.flatMap(ElectronInfo.InputStyle.init(rawValue:)) { return mine }
        switch SyrupShelf.forDish(dish).inputStyle {
        case .pad?: return .pad
        case .pointer?, .both?: return .pointer
        case nil: return found
        }
    }

    /// 실제로 쓸 화질: 직접 고른 값 → 벤치마크 권장 → 높음
    var effectiveQuality: Quality { quality ?? recommendedQuality ?? .high }

    /// 게임을 열 때의 프레임 제한(초당 프레임 수). nil = 제한 없음(화면 주사율 그대로)
    func baseFpsCap(for dish: Dish) -> Int? {
        switch fpsLimit {
        case .fps60: return nil
        case .fps30: return 30
        case nil: return FpsLimit.autoCap(for: dish)
        }
    }
}

/// 포켓로그 배경음악을 푸는 표본율 (BowlScripts.musicDiet). 풀어 둔 음악이 메모리에 쌓이므로 낮을수록 오래 해도 덜 다시 불러온다.
/// 2026-11-01 사용자 결정: 일시정지 화면에서 고르게, 기본은 절약.
enum MusicRate: Int, Codable, CaseIterable {
    case save = 24000, normal = 32000, full = 48000
    var label: String {
        switch self { case .save: return "절약"; case .normal: return "보통"; case .full: return "원음" }
    }
    static let `default` = MusicRate.save
}

/// 프레임 제한. 게임이 매 프레임 화면 전체를 다시 그리므로(포켓로그는 1920×1080 을 멈춰 있을 때도),
/// 초당 횟수를 줄이는 것이 발열을 가장 크게 줄인다 (2026-10-30 사용자 결정).
enum FpsLimit: String, Codable, CaseIterable {
    case fps60, fps30
    var label: String {
        switch self { case .fps60: return "초당 60 (제한 없음)"; case .fps30: return "초당 30" }
    }
    /// 자동일 때 게임 기본값: 턴제라 30 으로 충분한 게임만 처음부터 30. 보정 파일(Syrup)의 fpsCap 이 있으면 그것 (30 → 30, 60 → 제한 없음)
    static func autoCap(for dish: Dish) -> Int? {
        if let c = SyrupShelf.forDish(dish).fpsCap { return c >= 60 ? nil : c }
        return dish.knownWeb == .pokerogue ? 30 : nil
    }
}

/// 게임별 설정 저장소. `Documents/Prefs/<dish.id>.json`, 표지는 `Documents/Covers/`.
/// 게임 폴더 밖에 두므로 게임을 다시 가져와도 남는다.
@MainActor
final class DishPrefsStore: ObservableObject {
    static let shared = DishPrefsStore()
    /// 키는 파일 이름과 같은 safeName(id). 게임 id 그대로 쓰면 띄어쓰기·느낌표가 든 id 는 다시 켰을 때 파일과 짝이 안 맞아 설정이 사라졌다
    @Published private(set) var all: [String: DishPrefs] = [:]

    nonisolated private static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    nonisolated static let prefsDir = docs.appendingPathComponent("Prefs", isDirectory: true)
    nonisolated static let coversDir = docs.appendingPathComponent("Covers", isDirectory: true)
    private var prefsDir: URL { Self.prefsDir }
    var coversDir: URL { Self.coversDir }

    private init() { load() }

    func prefs(for id: String) -> DishPrefs { all[Self.safeName(id)] ?? DishPrefs() }

    /// 실제로 쓸 패드 설정: 게임별 값이 있으면 그것, 없으면 전역. 가리키는 패드를 풀어서 (`PadLibrary.resolve`)
    func effectivePad(for id: String) -> PadPrefs { PadLibrary.shared.resolve(storedPad(for: id)) }
    /// 저장된 그대로 (패드 id 를 풀지 않은 값): 게임별 값이 있으면 그것, 없으면 전역
    func storedPad(for id: String) -> PadPrefs { all[Self.safeName(id)]?.pad ?? PadPrefs.global() }
    /// 이 게임에만 패드 설정을 쓴다. `p` 는 풀린 값 (화면에서 바꾼 것), 패드 쪽 값은 패드에 들어간다
    func setPad(_ p: PadPrefs, for id: String) {
        let stored = PadLibrary.shared.absorb(p, into: storedPad(for: id))
        update(id) { $0.pad = stored }
    }

    /// 게임을 켤 때 쓰는 패드 설정. 고른 값이 없으면 **게임에 맞는 배치**로 연다 (2026-11-26 규칙):
    /// 이 게임 설정 › 전역에서 사용자가 고른 종류 › 게임별 규칙(`CutlerySet.suggestedKind(for:)`) › 기본.
    /// 종류만 규칙이 정하고 크기·투명도·스킨 같은 값은 그대로 쓴다
    func effectivePad(for dish: Dish) -> PadPrefs {
        var p = effectivePad(for: dish.id)
        guard all[Self.safeName(dish.id)]?.pad == nil, !PadPrefs.globalKindChosen else { return p }
        let want = CutlerySet.suggestedKind(for: dish)
        // 트리거를 쓰는 게임인데 사용자가 배치 편집에서 LT·RT 를 이미 더했으면 그 배치를 그대로 쓴다 (종류가 아니라 배치로 판단)
        if want == .standard, p.providesTriggers() { return p }
        p.kind = want
        return p
    }

    func coverURL(for id: String) -> URL? {
        guard let f = all[Self.safeName(id)]?.coverFile else { return nil }
        let u = coversDir.appendingPathComponent(f)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    func update(_ id: String, _ change: (inout DishPrefs) -> Void) {
        var p = prefs(for: id); change(&p)
        all[Self.safeName(id)] = p
        save(id, p)
    }

    /// 표지 이미지 저장 (JPEG, 긴 변 1024 이하로 줄임)
    func setCover(_ image: UIImage?, for id: String) {
        try? FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)
        if let old = all[Self.safeName(id)]?.coverFile { try? FileManager.default.removeItem(at: coversDir.appendingPathComponent(old)) }
        guard let image, let data = Self.downscaled(image).jpegData(compressionQuality: 0.88) else {
            update(id) { $0.coverFile = nil }; return
        }
        let name = Self.safeName(id) + "-" + String(Int(Date().timeIntervalSince1970)) + ".jpg"
        try? data.write(to: coversDir.appendingPathComponent(name), options: .atomic)
        update(id) { $0.coverFile = name }
    }

    func remove(_ id: String) {
        setCover(nil, for: id)
        RumbleShelf.removeUserFile(for: id)
        all[Self.safeName(id)] = nil
        try? FileManager.default.removeItem(at: prefsDir.appendingPathComponent(Self.safeName(id) + ".json"))
    }

    /// iCloud 에서 설정 파일을 내려받은 뒤 다시 읽는다 (Igloo)
    func reloadFromDisk() {
        all = [:]
        load()
    }

    // MARK: 파일

    private func load() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: prefsDir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == "json" {
            if let d = try? Data(contentsOf: f), let p = try? JSONDecoder().decode(DishPrefs.self, from: d) {
                all[f.deletingPathExtension().lastPathComponent] = p
            }
        }
    }

    private func save(_ id: String, _ p: DishPrefs) {
        try? FileManager.default.createDirectory(at: prefsDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(p) {
            try? d.write(to: prefsDir.appendingPathComponent(Self.safeName(id) + ".json"), options: .atomic)
        }
    }

    /// `Prefs/<이 이름>.json`. 동기화(Igloo)도 같은 이름을 쓴다
    nonisolated static func safeName(_ id: String) -> String {
        String(id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? Character($0) : "_" })
    }

    private static func downscaled(_ img: UIImage, maxSide: CGFloat = 1024) -> UIImage {
        let s = max(img.size.width, img.size.height)
        guard s > maxSide else { return img }
        let k = maxSide / s
        let size = CGSize(width: img.size.width * k, height: img.size.height * k)
        return UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
