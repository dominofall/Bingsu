import Foundation
import UIKit
import Compression

/// 사용자가 편집한 가상 패드 배치 한 벌 (화면 "가상 패드 배치"). 기기·방향·패드 종류마다 하나씩 `PadPrefs.layouts` 에 저장한다.
/// 자리는 안전 영역 안쪽 기준점(anchor)에서의 거리, 단위는 **배치 포인트**(화면 pt ÷ k, k = 크기 슬라이더 × iPad 배율).
/// 그래서 크기 슬라이더와 iPad 배율이 사용자 배치에도 그대로 먹는다. 형식은 `docs/skins/README.md` "배치 파일".
/// iCloud 로 넘어오거나 스킨 zip 에 든 외부 데이터라 믿지 않는다: 읽을 때 값 범위를 자르고 틀린 요소는 그 요소만 버린다.
struct PadArrangement: Codable, Equatable, Sendable {
    enum Anchor: String, Codable, CaseIterable {
        case topLeft, topCenter, topRight, bottomLeft, bottomCenter, bottomRight
        var isLeft: Bool { self == .topLeft || self == .bottomLeft }
        var isRight: Bool { self == .topRight || self == .bottomRight }
        var isTop: Bool { self == .topLeft || self == .topCenter || self == .topRight }
        /// 좌우 거울
        var mirrored: Anchor {
            switch self {
            case .topLeft: return .topRight; case .topRight: return .topLeft
            case .bottomLeft: return .bottomRight; case .bottomRight: return .bottomLeft
            default: return self
            }
        }
        /// 기준점 (화면 좌표). 안전 영역 안쪽의 모서리·변 가운데. 여백은 x·y 에 들어 있다
        func point(size: CGSize, safe: SpoonLayout.Insets) -> CGPoint {
            let l = safe.left, r = size.width - safe.right, t = safe.top, b = size.height - safe.bottom
            let x = isLeft ? l : isRight ? r : (l + r) / 2
            return CGPoint(x: x, y: isTop ? t : b)
        }
        /// 중심 위치로 기준점 고르기: 가로 35%·65% 로 셋, 세로 절반으로 둘
        static func nearest(to c: CGPoint, size: CGSize) -> Anchor {
            let top = c.y < size.height * 0.5
            if c.x < size.width * 0.35 { return top ? .topLeft : .bottomLeft }
            if c.x > size.width * 0.65 { return top ? .topRight : .bottomRight }
            return top ? .topCenter : .bottomCenter
        }
    }

    struct Element: Codable, Equatable, Identifiable {
        enum Kind: String, Codable { case button, dpad, stick, orb, custom }
        var type: Kind
        /// type == .button. JSON 에는 이름("a","lb",…)으로 쓴다
        var button: PadButton? = nil
        /// type == .stick: "left" | "right"
        var side: String? = nil
        /// type == .custom: 누르면 보낼 입력. `KeyTarget.stored` 형식("key:Digit5" · "pad:a"). 사용자가 더한 "커스텀 키"
        var send: String? = nil
        var anchor: Anchor
        var x: Double, y: Double
        /// 배치 포인트. 알약은 반높이, 스틱은 바닥 반지름, 십자키는 반지름
        var radius: Double
        var pill: Bool? = nil, stretch: Double? = nil, label: String? = nil
        /// type == .stick. nil 이면 패드 설정의 "움직이는 스틱"
        var floating: Bool? = nil

        var id: String {
            switch type {
            case .button: return "button." + (button?.name ?? "?")
            case .stick: return "stick." + (side ?? "left")
            case .dpad: return "dpad"
            case .orb: return "orb"
            case .custom: return "custom." + (send ?? "?")
            }
        }
        /// type == .custom 의 입력 (`send` 를 풀어서)
        var customTarget: KeyTarget? { send.flatMap(KeyTarget.init(stored:)) }
        var isRightStick: Bool { type == .stick && side == "right" }

        /// 화면에 보일 이름 (편집기·접근성)
        var title: String {
            switch type {
            case .button: return (button.map { PadArrangement.buttonTitle($0, label: label) } ?? "?") + " 버튼"
            case .dpad: return "십자키"
            case .stick: return isRightStick ? "오른쪽 스틱" : "왼쪽 스틱"
            case .orb: return "일시정지 버튼"
            case .custom: return "커스텀 키 · " + (customTarget.map(PadArrangement.customTitle) ?? "?")
            }
        }

        /// 편집기 크기 슬라이더 범위 (배치 포인트)
        var radiusRange: ClosedRange<Double> {
            switch type {
            case .button: return pill == true ? 11...28 : 16...44
            case .dpad: return 40...90
            case .stick: return 32...70
            case .orb: return 16...16
            case .custom: return 16...44
            }
        }

        enum CodingKeys: String, CodingKey { case type, button, side, send, anchor, x, y, radius, pill, stretch, label, floating }

        init(type: Kind, button: PadButton? = nil, side: String? = nil, send: String? = nil, anchor: Anchor, x: Double, y: Double, radius: Double,
             pill: Bool? = nil, stretch: Double? = nil, label: String? = nil, floating: Bool? = nil) {
            self.type = type; self.button = button; self.side = side; self.send = send; self.anchor = anchor
            self.x = x; self.y = y; self.radius = radius
            self.pill = pill; self.stretch = stretch; self.label = label; self.floating = floating
        }

        /// 틀린 값은 이 요소 전체를 버린다(throw). 숫자는 범위로 자른다
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try c.decode(Kind.self, forKey: .type)
            anchor = try c.decode(Anchor.self, forKey: .anchor)
            func num(_ k: CodingKeys) throws -> Double {
                let v = try c.decode(Double.self, forKey: k)
                guard v.isFinite else { throw DecodingError.dataCorruptedError(forKey: k, in: c, debugDescription: "not finite") }
                return min(max(v, -4000), 4000)
            }
            x = try num(.x); y = try num(.y)
            switch type {
            case .button:
                guard let name = try c.decodeIfPresent(String.self, forKey: .button), let b = PadButton(name: name), b.onPad else {
                    throw DecodingError.dataCorruptedError(forKey: .button, in: c, debugDescription: "button")
                }
                button = b
                pill = try c.decodeIfPresent(Bool.self, forKey: .pill)
                if let s = try c.decodeIfPresent(Double.self, forKey: .stretch), s.isFinite { stretch = min(max(s, 1), 3) }
                if let l = try c.decodeIfPresent(String.self, forKey: .label) { label = String(l.prefix(8)) }
            case .stick:
                let s = try c.decodeIfPresent(String.self, forKey: .side) ?? "left"
                guard s == "left" || s == "right" else { throw DecodingError.dataCorruptedError(forKey: .side, in: c, debugDescription: "side") }
                side = s
                floating = try c.decodeIfPresent(Bool.self, forKey: .floating)
            case .custom:
                // 키 코드는 웹뷰 스크립트에 들어가므로 KeyTarget 이 아는 버튼·키만 (끄기 제외)
                guard let v = try c.decodeIfPresent(String.self, forKey: .send), let t = KeyTarget(stored: v), t != .off else {
                    throw DecodingError.dataCorruptedError(forKey: .send, in: c, debugDescription: "send")
                }
                send = t.stored
                if let l = try c.decodeIfPresent(String.self, forKey: .label) { label = String(l.prefix(8)) }
            case .dpad, .orb: break
            }
            let r = try c.decodeIfPresent(Double.self, forKey: .radius) ?? PadArrangement.defaultRadius(type, button: button)
            radius = r.isFinite ? r : PadArrangement.defaultRadius(type, button: button)
            radius = min(max(radius, 8), 120)
            if type == .orb { radius = 16 }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(type, forKey: .type)
            try c.encodeIfPresent(button?.name, forKey: .button)
            try c.encodeIfPresent(side, forKey: .side)
            try c.encodeIfPresent(send, forKey: .send)
            try c.encode(anchor, forKey: .anchor)
            // 배치 포인트는 소수 한 자리면 충분하다 (파일이 작아지고 사람이 읽기 쉽게)
            try c.encode((x * 10).rounded() / 10, forKey: .x)
            try c.encode((y * 10).rounded() / 10, forKey: .y)
            if type != .orb { try c.encode((radius * 10).rounded() / 10, forKey: .radius) }
            try c.encodeIfPresent(pill, forKey: .pill)
            try c.encodeIfPresent(stretch, forKey: .stretch)
            try c.encodeIfPresent(label, forKey: .label)
            try c.encodeIfPresent(floating, forKey: .floating)
        }
    }

    var elements: [Element]

    /// 한 배치의 요소 상한 (README "한 종류에 40개 넘는 요소는 거절")
    static let maxElements = 40

    init(elements: [Element]) { self.elements = elements }

    /// 요소 하나가 틀려도 나머지는 읽는다. 같은 요소가 두 번 나오면 뒤의 것. 40개를 넘으면 배치 전체를 버린다
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // 요소마다 따로 읽어(LossyElement) 하나가 틀려도 목록 전체가 깨지지 않게 한다
        let list = try c.decode([LossyElement].self, forKey: .elements)
        guard list.count <= Self.maxElements else {
            throw DecodingError.dataCorruptedError(forKey: .elements, in: c, debugDescription: "too many elements \(list.count)")
        }
        var out: [Element] = []
        for item in list {
            guard let e = item.value else { NSLog("[Spoon] 배치 요소 하나를 읽지 못해 뺐어요"); continue }
            out.removeAll { $0.id == e.id }
            out.append(e)
        }
        elements = out
    }
    private struct LossyElement: Decodable {
        var value: Element?
        init(from decoder: Decoder) throws { value = try? Element(from: decoder) }
    }
    enum CodingKeys: String, CodingKey { case elements }

    func element(_ id: String) -> Element? { elements.first { $0.id == id } }

    /// 좌우 거울 (한손 왼손 표시, 편집기 "좌우 뒤집기")
    func mirrored() -> PadArrangement {
        PadArrangement(elements: elements.map { e in
            var m = e; m.anchor = e.anchor.mirrored; m.x = -e.x; return m
        })
    }

    /// 편집기의 "좌우 뒤집기": 거울로 옮기되 어깨 버튼(LB·RB, LT·RT)은 짝의 거울 자리로 가서 L 이 계속 왼쪽에 남는다.
    /// 짝이 없는 어깨 버튼은 제자리
    func flippedForOtherHand() -> PadArrangement {
        let pair: [PadButton: PadButton] = [.lb: .rb, .rb: .lb, .lt: .rt, .rt: .lt]
        let m = mirrored().elements
        return PadArrangement(elements: zip(elements, m).map { e, f in
            guard let b = e.button, let p = pair[b] else { return f }
            var out = e
            if let partner = m.first(where: { $0.button == p }) {
                out.anchor = partner.anchor; out.x = partner.x; out.y = partner.y
            }
            return out
        })
    }

    // MARK: 키

    /// `"<phone|pad>.<landscape|portrait>.<kind>"`. 한손은 가로에서 기본 배치로 그려지므로 가로 키는 기본(simple)과 같다
    static func key(idiom: UIUserInterfaceIdiom, landscape: Bool, kind: PadKind) -> String {
        let k: PadKind = landscape && kind == .oneHand ? .simple : kind
        return "\(idiom == .pad ? "pad" : "phone").\(landscape ? "landscape" : "portrait").\(k.rawValue)"
    }

    /// 읽을 수 있는 키인지 (외부 파일의 키 검사)
    static func isValidKey(_ key: String) -> Bool {
        let p = key.split(separator: ".").map(String.init)
        return p.count == 3 && (p[0] == "phone" || p[0] == "pad") && (p[1] == "landscape" || p[1] == "portrait")
            && PadKind(rawValue: p[2]) != nil
    }

    /// 현재 기기의 키 접두사 ("pad." 또는 "phone.")
    static func idiomPrefix(_ idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> String {
        idiom == .pad ? "pad." : "phone."
    }

    /// 키에서 패드 종류를 뽑는다 (`phone.landscape.xbox` → `.xbox`)
    static func kind(of key: String) -> PadKind? {
        let p = key.split(separator: ".")
        guard p.count == 3 else { return nil }
        return PadKind(rawValue: String(p[2]))
    }

    /// 같은 기종(iPhone↔iPhone, iPad↔iPad) 배치만 남긴다 (빌드 56)
    static func matchingIdiom(_ layouts: [String: PadArrangement], idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> [String: PadArrangement] {
        let prefix = idiomPrefix(idiom)
        return layouts.filter { $0.key.hasPrefix(prefix) }
    }

    /// 배치는 들어 있는데 현재 기종과 하나도 안 맞으면, 그 배치가 어느 기종용인지 ("iPad" / "iPhone"). 맞으면 nil
    static func mismatchedIdiomLabel(_ layouts: [String: PadArrangement], idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> String? {
        guard !layouts.isEmpty, matchingIdiom(layouts, idiom: idiom).isEmpty else { return nil }
        return idiom == .pad ? "iPhone" : "iPad"
    }

    /// 지금 보고 있는 게임(또는 전역)의 현재 패드 종류 가로·세로 배치를 내보내기용으로 모은다 (빌드 56).
    /// 현재 종류로 저장한 배치가 하나도 없으면 같은 기종의 다른 저장 배치로 대체한다
    static func shareableLayouts(from prefs: PadPrefs, idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> [String: PadArrangement] {
        let saved = matchingIdiom(prefs.layouts ?? [:], idiom: idiom)
        let keys = Set([
            key(idiom: idiom, landscape: true, kind: prefs.kind),
            key(idiom: idiom, landscape: false, kind: prefs.kind),
        ])
        let current = saved.filter { keys.contains($0.key) }
        return current.isEmpty ? saved : current
    }

    /// 내보낸 배치에서 대표 패드 종류를 고른다 (적용 시 종류도 함께 맞추기 위해).
    /// 한손 세로(`oneHand`) + 가로(`simple`) 짝이면 `.oneHand`, 모두 한 종류면 그 종류, 여러 종류가 섞여 있으면 nil
    static func inferredKind(from layouts: [String: PadArrangement]) -> PadKind? {
        let kinds = Set(layouts.keys.compactMap(kind(of:)))
        if kinds.count == 1 { return kinds.first }
        if kinds == [.oneHand, .simple],
           layouts.keys.contains(where: { $0.contains(".portrait.oneHand") }),
           layouts.keys.allSatisfy({ $0.hasSuffix(".portrait.oneHand") || $0.hasSuffix(".landscape.simple") }) {
            return .oneHand
        }
        return nil
    }

    /// 사람이 읽는 키 이름: "가로 · 기본"
    static func keyTitle(_ key: String) -> String {
        let p = key.split(separator: ".").map(String.init)
        guard p.count == 3 else { return key }
        let dev = p[0] == "pad" ? "iPad" : "iPhone"
        let o = p[1] == "portrait" ? "세로" : "가로"
        let kind = PadKind(rawValue: p[2])?.shortLabel ?? p[2]
        return "\(dev) \(o) · \(kind)"
    }

    // MARK: 기본 값

    /// 기본 반지름 (README): 둥근 버튼 26, 숄더 알약 23, 보기·메뉴 15, 십자키 62, 스틱 48
    static func defaultRadius(_ type: Element.Kind, button: PadButton?) -> Double {
        switch type {
        case .button:
            switch button {
            case .lb?, .rb?, .lt?, .rt?: return 23
            case .view?, .menu?: return 15
            default: return 26
            }
        case .dpad: return 62
        case .stick: return 48
        case .orb: return 16
        case .custom: return 22
        }
    }

    /// 한 배치에 놓을 수 있는 커스텀 키 수
    static let maxCustom = 12

    /// 커스텀 키 위에 쓰는 짧은 글자: 키보드 키는 키 이름("5", "Esc"), 게임 버튼은 버튼 글자("A", "R3")
    static func customGlyph(_ t: KeyTarget) -> String {
        switch t {
        case .key(let c): return KeyCatalog.label(c)
        case .pad(let b): return buttonTitle(b, label: nil)
        case .off: return ""
        }
    }

    /// 편집기·접근성에 쓰는 이름: "키보드 5" · "A 버튼"
    static func customTitle(_ t: KeyTarget) -> String {
        switch t {
        case .key(let c): return "키보드 " + KeyCatalog.label(c)
        case .pad(let b): return b.displayName + " 버튼"
        case .off: return "없음"
        }
    }

    static func buttonTitle(_ b: PadButton, label: String?) -> String {
        if let label, !label.isEmpty { return label }
        switch b {
        case .view: return "보기"
        case .menu: return "메뉴"
        default: return b.glyph
        }
    }
}

/// 스킨 zip 의 `layouts.json` (format 1). 편집기 "배치 내보내기"가 쓰는 것과 같다
struct PadArrangementFile: Codable {
    var format: Int
    var layouts: [String: PadArrangement]

    static let maxBytes = 64 * 1024

    /// 크기·형식·키를 검사해 읽는다. 키가 틀리거나 배치가 깨진 것은 그것만 뺀다
    static func parse(_ data: Data) throws -> [String: PadArrangement] {
        guard data.count <= maxBytes else { throw SkinShelf.Rejection(reason: "layouts.json 이 64KB 를 넘어요") }
        struct Raw: Decodable { var format: Int?; var layouts: [String: Lossy]? }
        struct Lossy: Decodable {
            var value: PadArrangement?
            init(from decoder: Decoder) throws { value = try? PadArrangement(from: decoder) }
        }
        let raw: Raw
        do { raw = try JSONDecoder().decode(Raw.self, from: data) } catch { throw SkinShelf.Rejection(reason: "layouts.json 이 JSON 형식이 아니에요") }
        guard raw.format == 1 else { throw SkinShelf.Rejection(reason: "layouts.json format \(raw.format.map(String.init) ?? "없음") 은 읽을 수 없어요 (1 만 읽어요)") }
        var out: [String: PadArrangement] = [:]
        for (k, v) in raw.layouts ?? [:] {
            guard isValid(key: k), let a = v.value, !a.elements.isEmpty else { NSLog("[Skin] layouts.json \(k.prefix(40)) 무시"); continue }
            out[k] = a
        }
        return out
    }

    private static func isValid(key: String) -> Bool { PadArrangement.isValidKey(key) }

    static func encode(_ layouts: [String: PadArrangement]) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(PadArrangementFile(format: 1, layouts: layouts))
    }
}

/// 배치 코드 (2026-12-05): 발로란트 조준선 코드처럼 글자 한 줄로 배치를 주고받는다.
///
/// 지금 만드는 것은 `BS2-` (0-9·A-Z·a-z 만). 바이트 모양:
///   [길이 u16][본문][CRC32 u32]   — 길이로 필요한 만큼만 읽고(뒤에 붙은 말 무시), CRC 로 바뀐 글자를 알아챈다
///   본문 = [판 1][플래그(bit0 iPad, bit1 스킨)][스킨 번호?][배치 수] + 배치마다 [키(bit7 세로, 아래는 종류 번호)][요소 수][요소…]
///   요소 = [번호(bit7 = 기본에서 뺐음, 그러면 끝)][기준점·플래그][x i16][y i16][반지름 u8] (+늘임 u8)(+보낼 입력 `sendBytes`)(+이름 문자열)
///   단위: x·y 는 0.5 배치 포인트, 반지름 0.5, 늘임 0.02
/// 기본 배치(기준 화면에서 계산)와 다른 요소만 싣는다. 받는 쪽도 같은 기준 화면으로 기본을 만들어 합친다.
/// 글자: 8바이트를 11글자로(62진법). 띄어쓰기·줄바꿈·보이지 않는 글자는 건너뛴다.
/// 스킨은 그림을 실을 수 없어 앱에 든 스킨 번호만. iPhone↔iPad 는 받는 쪽 카드가 막는다(빌드 56 과 같음).
/// 예전 `BINGSU1-`(JSON + deflate) 도 계속 읽는다.
enum PadCode {
    static let prefix = "BS2-"
    static let legacyPrefix = "BINGSU1-"
    /// 붙여넣은 글자 상한
    static let maxChars = 24_000

    // MARK: 만들기

    /// 코드 만들기. 배치가 없으면 nil
    static func make(layouts: [String: PadArrangement], skin: String?) -> String? {
        let keys = layouts.keys.sorted().filter { PadArrangement.isValidKey($0) }
        guard !keys.isEmpty, keys.count <= 8 else { return nil }
        let pad = keys[0].hasPrefix("pad.")
        let skinIndex = skin.flatMap { SkinShelf.bundledIDs.firstIndex(of: $0) }
        var b: [UInt8] = [1, (pad ? 1 : 0) | (skinIndex != nil ? 2 : 0)]
        if let skinIndex { b.append(UInt8(skinIndex)) }
        var blocks: [[UInt8]] = []
        for key in keys where key.hasPrefix(pad ? "pad." : "phone.") {
            guard let a = layouts[key], let kind = PadArrangement.kind(of: key), let ki = kinds.firstIndex(of: kind) else { continue }
            let portrait = key.contains(".portrait.")
            let base = reference(kind: kind, portrait: portrait, pad: pad)
            var recs: [[UInt8]] = []
            for e in a.elements.prefix(PadArrangement.maxElements) {
                if let d = base.element(e.id), record(d) == record(e) { continue }
                if let r = record(e) { recs.append(r) }
            }
            for d in base.elements where d.type != .custom && a.element(d.id) == nil {
                if let n = number(d) { recs.append([n | 0x80]) }
            }
            blocks.append([(portrait ? 0x80 : 0) | UInt8(ki), UInt8(recs.count)] + recs.flatMap { $0 })
        }
        guard !blocks.isEmpty else { return nil }
        b.append(UInt8(blocks.count))
        for x in blocks { b += x }
        guard b.count <= 0xFFFF else { return nil }
        let framed = [UInt8(b.count >> 8), UInt8(b.count & 0xFF)] + b + be32(crc32(b))
        return prefix + base62(framed)
    }

    // MARK: 읽기

    /// 코드 읽기. 앞뒤 글이 붙어 있어도(메시지째 붙여넣기) 코드 부분만 찾는다
    static func read(_ text: String) throws -> (layouts: [String: PadArrangement], skin: String?) {
        guard text.count <= maxChars else { throw reject("코드가 너무 길어요. 빙수 배치 코드만 붙여 넣어 주세요.") }
        if let r = text.range(of: legacyPrefix) { return try readLegacy(String(text[r.upperBound...])) }
        guard let start = findPrefix(text) else {
            throw reject("빙수 배치 코드가 아니에요. BS2- 로 시작하는 글자를 붙여 넣어 주세요.")
        }
        // 코드 글자만 모은다: 띄어쓰기·줄바꿈·보이지 않는 글자는 건너뛰고, 다른 글자를 만나면 멈춘다
        var digits: [UInt8] = []
        for ch in text[start...].unicodeScalars {
            if let v = digitValue(ch) { digits.append(v); continue }
            if ch.properties.isWhitespace || skip.contains(ch.value) { continue }
            break
        }
        // 본문이 아무리 짧아도 전체는 8바이트를 넘으니 첫 11글자(8바이트)는 늘 온전한 조각이다. 그 앞 두 바이트가 길이
        guard digits.count >= 11 else { throw reject("코드 끝부분이 잘렸어요. 처음부터 끝까지 다시 복사해 주세요.") }
        guard let head = unbase62(Array(digits.prefix(11)), bytes: 8) else { throw damaged }
        let len = Int(head[0]) << 8 | Int(head[1])
        guard len >= 3, len <= 0x4000 else { throw damaged }
        let total = 2 + len + 4
        let need = chars(for: total)
        guard digits.count >= need else { throw reject("코드 끝부분이 잘렸어요. 처음부터 끝까지 다시 복사해 주세요.") }
        guard let bytes = unbase62(Array(digits.prefix(need)), bytes: total) else { throw damaged }
        let body = Array(bytes[2..<(2 + len)])
        guard be32(crc32(body)) == Array(bytes[(2 + len)...]) else { throw damaged }
        do { return try parse(body) } catch {
            throw reject("이 빙수에서 읽을 수 없는 코드예요. 빙수를 최신으로 업데이트해 주세요.")
        }
    }

    private static func parse(_ b: [UInt8]) throws -> (layouts: [String: PadArrangement], skin: String?) {
        var i = 0
        func u8() throws -> UInt8 { guard i < b.count else { throw CodeError() }; defer { i += 1 }; return b[i] }
        func i16() throws -> Double { let h = try u8(), l = try u8(); return Double(Int16(bitPattern: UInt16(h) << 8 | UInt16(l))) / 2 }
        func str() throws -> String {
            let n = Int(try u8()); guard i + n <= b.count, let s = String(bytes: b[i..<(i + n)], encoding: .utf8) else { throw CodeError() }
            i += n; return s
        }
        guard try u8() == 1 else { throw CodeError() }
        let flags = try u8()
        let pad = flags & 1 != 0
        var skin: String?
        if flags & 2 != 0 {
            let si = Int(try u8())
            skin = si < SkinShelf.bundledIDs.count ? SkinShelf.bundledIDs[si] : nil
        }
        var out: [String: PadArrangement] = [:]
        for _ in 0..<Int(try u8()) {
            let kb = try u8()
            let ki = Int(kb & 0x7F)
            guard ki < kinds.count else { throw CodeError() }
            let portrait = kb & 0x80 != 0
            var a = reference(kind: kinds[ki], portrait: portrait, pad: pad)
            for _ in 0..<Int(try u8()) {
                let n = try u8()
                if n & 0x80 != 0 {
                    let id = try idFor(n & 0x7F)
                    a.elements.removeAll { $0.id == id }
                    continue
                }
                let f = try u8()
                let x = try i16(), y = try i16(), r = Double(try u8()) / 2
                var e = try element(n, anchorBits: f & 7, x: x, y: y, radius: r)
                if f & 0x80 != 0 { e.pill = true }
                if f & 0x08 != 0 { e.stretch = Double(try u8()) / 50 }
                if f & 0x20 != 0 { e.floating = f & 0x40 != 0 }
                if n == customNumber {
                    let t = try u8()
                    e.send = t == 0 ? try str() : try sendFrom(t)
                }
                if f & 0x10 != 0 { e.label = try str() }
                // 숫자 범위·버튼 이름·보낼 키 검사는 Element 의 Decodable 에 맡긴다 (파일과 같은 길)
                guard let checked = try? JSONDecoder().decode(PadArrangement.Element.self, from: JSONEncoder().encode(e)) else { throw CodeError() }
                if let k = a.elements.firstIndex(where: { $0.id == checked.id }) { a.elements[k] = checked } else { a.elements.append(checked) }
            }
            guard a.elements.count <= PadArrangement.maxElements, !a.elements.isEmpty else { throw CodeError() }
            out[PadArrangement.key(idiom: pad ? .pad : .phone, landscape: !portrait, kind: kinds[ki])] = a
        }
        guard !out.isEmpty else { throw CodeError() }
        return (out, skin)
    }

    // MARK: 요소 ↔ 바이트

    /// 번호: 0~16 버튼(PadButton), 20 십자키, 21 왼 스틱, 22 오른 스틱, 23 일시정지, 30 커스텀 키
    private static let customNumber: UInt8 = 30
    private static func number(_ e: PadArrangement.Element) -> UInt8? {
        switch e.type {
        case .button: return e.button.map { UInt8($0.rawValue) }
        case .dpad: return 20
        case .stick: return e.isRightStick ? 22 : 21
        case .orb: return 23
        case .custom: return customNumber
        }
    }
    private static func idFor(_ n: UInt8) throws -> String {
        guard n != customNumber else { throw CodeError() }
        return try element(n, anchorBits: 0, x: 0, y: 0, radius: 20).id
    }
    private static func element(_ n: UInt8, anchorBits: UInt8, x: Double, y: Double, radius: Double) throws -> PadArrangement.Element {
        guard Int(anchorBits) < anchors.count else { throw CodeError() }
        let an = anchors[Int(anchorBits)]
        switch n {
        case 0...16:
            guard let b = PadButton(rawValue: Int(n)) else { throw CodeError() }
            return .init(type: .button, button: b, anchor: an, x: x, y: y, radius: radius)
        case 20: return .init(type: .dpad, anchor: an, x: x, y: y, radius: radius)
        case 21: return .init(type: .stick, side: "left", anchor: an, x: x, y: y, radius: radius)
        case 22: return .init(type: .stick, side: "right", anchor: an, x: x, y: y, radius: radius)
        case 23: return .init(type: .orb, anchor: an, x: x, y: y, radius: 16)
        case customNumber: return .init(type: .custom, anchor: an, x: x, y: y, radius: radius)
        default: throw CodeError()
        }
    }

    /// 요소 하나의 바이트. 기본과 같은지 비교할 때도 이것으로(코드 정밀도로 맞춘 뒤) 본다
    private static func record(_ e: PadArrangement.Element) -> [UInt8]? {
        guard let n = number(e), let ai = anchors.firstIndex(of: e.anchor) else { return nil }
        func q(_ v: Double) -> [UInt8] { let i = Int16(clamping: Int((v * 2).rounded())); let u = UInt16(bitPattern: i); return [UInt8(u >> 8), UInt8(u & 0xFF)] }
        func s(_ t: String) -> [UInt8] { let d = Array(t.utf8.prefix(60)); return [UInt8(d.count)] + d }
        var f = UInt8(ai)
        if e.stretch != nil { f |= 0x08 }
        if let l = e.label, !l.isEmpty { f |= 0x10 }
        if let fl = e.floating { f |= 0x20 | (fl ? 0x40 : 0) }
        if e.pill == true { f |= 0x80 }
        var out = [n, f] + q(e.x) + q(e.y) + [UInt8(clamping: Int((e.radius * 2).rounded()))]
        if let st = e.stretch { out.append(UInt8(clamping: Int((st * 50).rounded()))) }
        if n == customNumber { guard let send = e.send, let t = sendBytes(send) else { return nil }; out += t }
        if let l = e.label, !l.isEmpty { out += s(l) }
        return out
    }

    /// 커스텀 키가 보낼 입력: 키보드 키는 USB HID 번호(4~229) 한 바이트, 게임 버튼은 230+버튼 번호, 그 밖은 0 + 문자열
    private static func sendBytes(_ send: String) -> [UInt8]? {
        switch KeyTarget(stored: send) {
        case .key(let c)?:
            if let h = KeyCatalog.all.first(where: { $0.code == c })?.hid, (4...229).contains(h) { return [UInt8(h)] }
        case .pad(let b)?: return [UInt8(230 + b.rawValue)]
        default: break
        }
        let d = Array(send.utf8.prefix(60))
        return [0, UInt8(d.count)] + d
    }
    private static func sendFrom(_ t: UInt8) throws -> String {
        if t >= 230 { guard let b = PadButton(rawValue: Int(t) - 230) else { throw CodeError() }; return KeyTarget.pad(b).stored }
        guard let c = KeyCatalog.all.first(where: { $0.hid == Int(t) })?.code else { throw CodeError() }
        return KeyTarget.key(c).stored
    }

    /// 순서를 바꾸면 예전 코드가 틀려진다. 새 값은 뒤에만 붙인다
    private static let kinds: [PadKind] = [.simple, .standard, .full, .retro, .oneHand]
    private static let anchors: [PadArrangement.Anchor] = [.topLeft, .topCenter, .topRight, .bottomLeft, .bottomCenter, .bottomRight]

    /// 기준 화면의 기본 배치 (보내는 쪽·받는 쪽이 같은 값을 얻도록 화면 크기·크기 슬라이더를 고정한다. `SpoonPreview` 와 같은 기준 화면)
    static func reference(kind: PadKind, portrait: Bool, pad: Bool) -> PadArrangement {
        let idiom: UIUserInterfaceIdiom = pad ? .pad : .phone
        let s = pad ? CGSize(width: 1376, height: 1032) : CGSize(width: 852, height: 393)
        let size = portrait ? CGSize(width: s.height, height: s.width) : s
        let safe: SpoonLayout.Insets = pad ? (24, 0, 20, 0) : portrait ? (59, 0, 34, 0) : (0, 59, 21, 59)
        let l = SpoonLayout.make(size: size, safe: safe, kind: kind, scale: 1, floatingStick: false, leftHanded: false, idiom: idiom)
        return SpoonLayout.arrangement(from: l, size: size, safe: safe, k: SpoonLayout.deviceFactor(idiom))
    }

    // MARK: 글자 (62진법, 8바이트 → 11글자)

    private static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".unicodeScalars)
    /// 끝 조각: n 바이트 → 글자 수
    private static let tail = [0, 2, 3, 5, 6, 7, 9, 10, 11]
    private static func chars(for bytes: Int) -> Int { bytes / 8 * 11 + tail[bytes % 8] }

    private static func base62(_ b: [UInt8]) -> String {
        var out = ""
        var i = 0
        while i < b.count {
            let n = min(8, b.count - i)
            var v: UInt64 = 0
            for k in 0..<n { v = v << 8 | UInt64(b[i + k]) }
            var digits: [Character] = []
            for _ in 0..<tail[n] { digits.append(Character(alphabet[Int(v % 62)])); v /= 62 }
            out += String(digits.reversed())
            i += n
        }
        return out
    }

    private static func unbase62(_ d: [UInt8], bytes: Int) -> [UInt8]? {
        guard d.count == chars(for: bytes) else { return nil }
        var out: [UInt8] = []
        var i = 0, left = bytes
        while left > 0 {
            let n = min(8, left), c = tail[n]
            var v: UInt64 = 0
            for k in 0..<c {
                let (m, o1) = v.multipliedReportingOverflow(by: 62)
                let (a, o2) = m.addingReportingOverflow(UInt64(d[i + k]))
                guard !o1, !o2 else { return nil }
                v = a
            }
            if n < 8, v >> (8 * UInt64(n)) != 0 { return nil }
            for k in (0..<n).reversed() { out.append(UInt8(truncatingIfNeeded: v >> (8 * UInt64(k)))) }
            i += c; left -= n
        }
        return out
    }

    private static func digitValue(_ c: Unicode.Scalar) -> UInt8? {
        switch c.value {
        case 48...57: return UInt8(c.value - 48)
        case 65...90: return UInt8(c.value - 65 + 10)
        case 97...122: return UInt8(c.value - 97 + 36)
        default: return nil
        }
    }
    /// 보이지 않는 글자 (메신저가 끼워 넣는 폭 없는 공백 등)
    private static let skip: Set<UInt32> = [0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD]

    /// "BS2-" 찾기: 대소문자 무시, 대시는 iOS 가 바꾼 것(‐ ‒ – — −)도, 사이 띄어쓰기도 받는다. 코드가 시작되는 자리를 돌려준다
    private static func findPrefix(_ text: String) -> String.Index? {
        let dashes: Set<Character> = ["-", "‐", "‑", "‒", "–", "—", "−", "ー"]
        var i = text.startIndex
        while i < text.endIndex {
            if let r = text[i...].range(of: "bs2", options: [.caseInsensitive, .anchored]) {
                var j = r.upperBound
                while j < text.endIndex, text[j] == " " { j = text.index(after: j) }
                if j < text.endIndex, dashes.contains(text[j]) { return text.index(after: j) }
            }
            i = text.index(after: i)
        }
        return nil
    }

    // MARK: CRC32

    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    private static func crc32(_ b: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for x in b { c = crcTable[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }
    private static func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

    // MARK: 오류

    private struct CodeError: Error {}
    private static func reject(_ m: String) -> SkinShelf.Rejection { SkinShelf.Rejection(reason: m) }
    private static var damaged: SkinShelf.Rejection { reject("코드 일부가 바뀌었어요. 받은 코드를 처음부터 끝까지 다시 복사해 주세요.") }

    // MARK: 예전 BINGSU1- (JSON + deflate)

    private static func readLegacy(_ rest: String) throws -> (layouts: [String: PadArrangement], skin: String?) {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        var b64 = String(rest.filter { !$0.isWhitespace }.prefix { allowed.contains($0) })
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
        guard let z = Data(base64Encoded: b64), let json = inflate(z, max: PadArrangementFile.maxBytes) else { throw damaged }
        let layouts = try PadArrangementFile.parse(json)
        guard !layouts.isEmpty else { throw reject("코드에 읽을 수 있는 배치가 없어요.") }
        struct SkinOnly: Decodable { var skin: String? }
        let skin = (try? JSONDecoder().decode(SkinOnly.self, from: json))?.skin.flatMap { SkinShelf.isBundled($0) ? $0 : nil }
        return (layouts, skin)
    }

    /// 풀린 크기를 `max` 로 막는다 (압축 폭탄). 상한을 꽉 채우면 넘친 것으로 보고 버린다
    private static func inflate(_ d: Data, max: Int) -> Data? {
        guard !d.isEmpty else { return nil }
        var out = Data(count: max + 1)
        let n = out.withUnsafeMutableBytes { o in d.withUnsafeBytes { i in
            compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, max + 1,
                                      i.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
        } }
        return n > 0 && n <= max ? out.prefix(n) : nil
    }
}

/// 내 배치 (2026-12-05): 사용자가 만든 배치를 이름 붙여 여러 벌 저장해 두고 바꿔 끼운다.
/// 한 벌 = 패드 종류 + 그 종류의 가로·세로 배치(이 기기 종류) + 스킨. 기본 배치 그대로인 종류도 한 벌로 저장할 수 있다(배치 없음 = 기본).
/// 저장은 UserDefaults `spoon.library` (전역 패드 설정과 같은 곳, 기기 안에만).
struct PadPreset: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var kind: PadKind
    /// "phone" | "pad"
    var idiom: String
    var layouts: [String: PadArrangement]
    var skin: String?
    var created = Date()

    /// 지금 설정에서 한 벌 만들기 (지금 종류·이 기기 종류의 가로·세로)
    static func capture(_ p: PadPrefs, name: String, idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> PadPreset {
        let keys = Set([true, false].map { PadArrangement.key(idiom: idiom, landscape: $0, kind: p.kind) })
        let l = (p.layouts ?? [:]).filter { keys.contains($0.key) }
        return PadPreset(name: name, kind: p.kind, idiom: idiom == .pad ? "pad" : "phone", layouts: l, skin: p.skin)
    }

    /// 이 한 벌을 설정에 끼운다: 종류를 바꾸고, 그 종류의 가로·세로 배치를 이것으로 바꾼다(없으면 기본으로). 스킨이 이 기기에 있으면 스킨도
    func apply(to p: inout PadPrefs, idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) {
        p.kind = kind
        var l = p.layouts ?? [:]
        for landscape in [true, false] {
            let k = PadArrangement.key(idiom: idiom, landscape: landscape, kind: kind)
            l[k] = layouts[k]
        }
        p.layouts = l.isEmpty ? nil : l
        if let skin, SkinShelf.folder(for: skin) != nil { p.skin = skin == SpoonSkin.defaultID ? nil : skin }
        else if skin == nil { p.skin = nil }
    }

    /// 지금 설정이 이 한 벌과 같은지 ("쓰는 중" 표시)
    func matches(_ p: PadPrefs, idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> Bool {
        guard p.kind == kind, p.effectiveSkin == (skin ?? SpoonSkin.defaultID) else { return false }
        return Self.capture(p, name: "", idiom: idiom).layouts == layouts
    }

    /// 미리보기용 패드 설정
    var previewPrefs: PadPrefs {
        var p = PadPrefs(opacity: 0.7, skin: skin)
        p.kind = kind == .oneHand ? .simple : kind
        p.layouts = layouts.isEmpty ? nil : layouts
        return p
    }

    /// "기본 · 직접 바꾼 배치 2개" / "스틱 · 기본 배치"
    var summary: String {
        let n = layouts.count
        let skinName = skin.map { SkinShelf.skin(id: $0).name }
        return [kind.label, n == 0 ? "기본 배치" : "바꾼 배치 \(n)개", skinName].compactMap { $0 }.joined(separator: " · ")
    }
}

/// 패드 목록 (docs/pad-system/DESIGN.md, 2026-12-05). 빙수 기본 패드 다섯(`bingsu.<종류>`, 고칠 수 없음)과 내 패드(`PadPreset`).
/// 전역 설정과 게임 설정은 패드를 id 로 가리키기만 한다(`PadPrefs.pad`). 화면·렌더러는 `resolve` 로 푼 값을 쓰고,
/// 바꾼 값은 `absorb` 로 다시 저장값과 패드에 나눠 쓴다
@MainActor
final class PadLibrary: ObservableObject {
    static let shared = PadLibrary()
    static let key = "spoon.library"
    static let maxPresets = 30
    static let builtinPrefix = "bingsu."

    @Published private(set) var presets: [PadPreset] = []

    private init() { load() }

    // MARK: 빙수 기본 패드

    static func builtinID(_ k: PadKind) -> String { builtinPrefix + k.rawValue }
    static func builtinKind(_ id: String?) -> PadKind? {
        guard let id, id.hasPrefix(builtinPrefix) else { return nil }
        return PadKind(rawValue: String(id.dropFirst(builtinPrefix.count)))
    }
    static func builtin(_ k: PadKind, idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> PadPreset {
        PadPreset(id: builtinID(k), name: k.shortLabel, kind: k, idiom: tag(idiom), layouts: [:], skin: nil)
    }
    static var builtins: [PadPreset] { PadKind.allCases.map { builtin($0) } }
    /// 빙수 기본 패드 한 줄 설명
    static func builtinNote(_ k: PadKind) -> String {
        switch k {
        case .simple: return "십자키 + ABXY"
        case .standard: return "움직이는 스틱 + 트리거"
        case .full: return "스틱 둘 + 십자키"
        case .retro: return "큰 십자키 + B·A"
        case .oneHand: return "세로 화면 전용"
        }
    }

    static func tag(_ idiom: UIUserInterfaceIdiom) -> String { idiom == .pad ? "pad" : "phone" }
    /// 이 기기 종류의 그 종류 가로·세로 키
    static func keys(_ k: PadKind, idiom: UIUserInterfaceIdiom) -> Set<String> {
        Set([true, false].map { PadArrangement.key(idiom: idiom, landscape: $0, kind: k) })
    }
    /// 이 기기 종류의 배치를 뺀 나머지 (다른 기기에서 그릴 때 쓰는 예전 값)
    static func otherIdiom(_ l: [String: PadArrangement]?, idiom: UIUserInterfaceIdiom) -> [String: PadArrangement]? {
        let prefix = tag(idiom) + "."
        let out = (l ?? [:]).filter { !$0.key.hasPrefix(prefix) }
        return out.isEmpty ? nil : out
    }

    // MARK: 목록

    /// 내 패드 전부. 패드 하나가 iPhone·iPad 배치를 함께 담는다 (창 크기로 기기 종류가 바뀌는 iPhone Duo·iPad 창 때문에,
    /// 2026-12-05). `idiom` 은 받기만 하고 거르지 않는다
    func presets(idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> [PadPreset] { presets }
    /// 내 패드 하나
    func mine(_ id: String?, idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> PadPreset? {
        guard let id, !id.hasPrefix(Self.builtinPrefix) else { return nil }
        return presets.first { $0.id == id }
    }

    var isFull: Bool { presets.count >= Self.maxPresets }

    /// 넣는다. `force` 는 옮기기·자동 복제처럼 사용자가 고르지 않은 경우 (30개를 넘어도 넣는다)
    func add(_ p: PadPreset, force: Bool = false) { guard force || !isFull else { return }; presets.append(p); save() }
    func replace(_ p: PadPreset) {
        guard let i = presets.firstIndex(where: { $0.id == p.id }) else { return }
        presets[i] = p; save()
    }
    func rename(_ id: String, to name: String) {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[i].name = Self.clean(name, fallback: presets[i].name); save()
    }
    /// 이름은 그대로 두고 내용만 지금 설정으로
    func overwrite(_ id: String, with p: PadPrefs) {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        var n = PadPreset.capture(p, name: presets[i].name)
        n.id = presets[i].id
        presets[i] = n; save()
    }
    /// 복제해서 넣고 새 id 를 돌려준다. 빙수 기본 패드도 복제할 수 있다
    @discardableResult
    func duplicate(_ p: PadPreset, name: String? = nil) -> String {
        var n = p
        n.id = UUID().uuidString
        n.name = uniqueName(name ?? "\(p.name) 복사")
        n.created = Date()
        add(n, force: true)
        return n.id
    }

    /// 지운다. 그 패드를 쓰던 게임은 "모든 게임과 같음"으로, 전역은 같은 종류의 빙수 기본 패드로
    func remove(_ id: String) {
        let gone = presets.first { $0.id == id }
        presets.removeAll { $0.id == id }; save()
        let d = UserDefaults.standard
        if d.string(forKey: PadPrefs.padKey) == id {
            d.set(Self.builtinID(gone?.kind ?? .simple), forKey: PadPrefs.padKey)
            if let k = gone?.kind { d.set(k.rawValue, forKey: PadPrefs.kindKey) }
        }
        let store = DishPrefsStore.shared
        for (name, prefs) in store.all where prefs.pad?.pad == id {
            store.update(name) { $0.pad = nil }
        }
    }

    func move(from: IndexSet, to: Int, idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) {
        presets.move(fromOffsets: from, toOffset: to); save()
    }

    /// 이 패드를 쓰는 곳: 모든 게임(전역)인지, 따로 고른 게임 수
    func users(of id: String) -> (global: Bool, games: Int) {
        let global = UserDefaults.standard.string(forKey: PadPrefs.padKey) == id
        let games = DishPrefsStore.shared.all.values.filter { $0.pad?.pad == id }.count
        return (global, games)
    }

    /// 새 이름 제안: "내 배치 3" / "받은 패드 2"
    func suggestedName(_ base: String = "내 배치") -> String {
        var n = presets.count + 1
        while presets.contains(where: { $0.name == "\(base) \(n)" }) { n += 1 }
        return "\(base) \(n)"
    }
    /// 같은 이름이 있으면 뒤에 숫자를 붙인다
    func uniqueName(_ name: String) -> String {
        let base = Self.clean(name, fallback: suggestedName())
        guard presets.contains(where: { $0.name == base }) else { return base }
        var n = 2
        while presets.contains(where: { $0.name == "\(base) \(n)" }) { n += 1 }
        return "\(base) \(n)"
    }

    static func clean(_ s: String, fallback: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fallback : String(t.prefix(30))
    }

    // MARK: 풀기·흡수

    /// 저장값 → 쓸 값. 내 패드면 종류·배치(iPhone·iPad 둘 다)·스킨을 그 패드 것으로, 빙수 기본이면 그 종류의 기본 배치로.
    /// 이 기기에 없는 패드(지운 것, 다른 기기의 id)면 저장값(예전 배치)을 그대로 쓴다
    func resolve(_ s: PadPrefs, idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> PadPrefs {
        var p = s
        if let m = mine(s.pad, idiom: idiom) {
            p.kind = m.kind
            p.layouts = m.layouts.isEmpty ? nil : m.layouts
            if let sk = m.skin { p.skin = sk == SpoonSkin.defaultID ? nil : sk }
        } else if let k = Self.builtinKind(s.pad) {
            p.kind = k
            p.layouts = nil
        }
        return p
    }

    /// 바꾼 값(풀린 값) → 저장할 값. 무엇을 바꿨는지 보고 패드 쪽 값(종류·배치·스킨)은 패드에, 나머지는 저장값에 쓴다.
    /// - 다른 패드를 골랐으면 id 만 바꾼다
    /// - 종류만 바꿨으면(일시정지·예전 화면) 그 종류의 빙수 기본 패드로
    /// - 내 패드의 배치·스킨을 바꿨으면 그 패드에
    /// - 빙수 기본 패드의 배치를 바꿨으면 "<이름> (내 배치)"로 복제해 그것을 가리킨다
    /// - 빙수 기본 패드의 스킨을 바꿨으면 바깥 기본 스킨에
    func absorb(_ n: PadPrefs, into old: PadPrefs, idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> PadPrefs {
        let was = resolve(old, idiom: idiom)
        var ref = n.pad
        if n.pad == old.pad && n.kind != was.kind { ref = Self.builtinID(n.kind) }
        let switched = ref != old.pad
        let skinChanged = !switched && n.skin != was.skin
        var out = n
        out.pad = ref
        out.skin = old.skin

        if let m = mine(ref, idiom: idiom) {
            out.kind = m.kind
            out.layouts = nil
            if !switched {
                var m2 = m
                let keys = Self.keys(m.kind, idiom: idiom)
                // 이 기기 종류의 배치만 바꾸고 다른 기기 종류(iPad·iPhone) 배치는 그대로 둔다
                m2.layouts = m.layouts.filter { !keys.contains($0.key) }
                    .merging((n.layouts ?? [:]).filter { keys.contains($0.key) }) { $1 }
                if skinChanged { m2.skin = n.skin ?? SpoonSkin.defaultID }
                if m2 != m { replace(m2) }
            }
            return out
        }
        if ref != nil, Self.builtinKind(ref) == nil {
            // 이 기기에 없는 패드: 예전 방식 그대로 (배치·스킨을 저장값에)
            out.skin = n.skin
            return out
        }
        // 빙수 기본 패드 또는 아직 고르지 않음(nil)
        let k = Self.builtinKind(ref) ?? n.kind
        out.kind = k
        if skinChanged { out.skin = n.skin }
        let keys = Self.keys(k, idiom: idiom)
        let edited = (n.layouts ?? [:]).filter { keys.contains($0.key) }
        let before = (was.layouts ?? [:]).filter { keys.contains($0.key) }
        if !switched, !edited.isEmpty, edited != before {
            let copy = PadPreset(name: uniqueName("\(k.shortLabel) (내 배치)"), kind: k, idiom: Self.tag(idiom), layouts: edited, skin: nil)
            add(copy, force: true)
            out.pad = copy.id
            out.layouts = nil
        } else if ref == nil {
            out.layouts = n.layouts
        } else {
            out.layouts = nil
        }
        return out
    }

    /// 지금 패드(풀린 값)를 목록 한 줄로: 내 패드, 빙수 기본, 또는 이 기기에 없는 패드면 그 종류의 빙수 기본
    func current(_ p: PadPrefs, idiom: UIUserInterfaceIdiom = SpoonLayout.currentIdiom) -> PadPreset {
        mine(p.pad, idiom: idiom) ?? Self.builtin(p.kind, idiom: idiom)
    }
    /// 고칠 때 복제부터 해야 하는 패드인지 (빙수 기본이거나 아직 고르지 않음)
    func isBuiltin(_ p: PadPrefs) -> Bool { mine(p.pad) == nil && (p.pad == nil || Self.builtinKind(p.pad) != nil) }

    /// 전역 설정에 풀린 값을 쓴다
    func setGlobal(_ p: PadPrefs) { PadPrefs.setGlobal(absorb(p, into: PadPrefs.global())) }

    // MARK: 옮기기 (기기 종류마다 한 번)

    static let migratedKey = "spoon.padsMigrated"
    /// 그 종류의 배치 (iPhone·iPad 둘 다)
    static func bothIdioms(_ l: [String: PadArrangement]?, kind k: PadKind) -> [String: PadArrangement] {
        let keys = Self.keys(k, idiom: .phone).union(Self.keys(k, idiom: .pad))
        return (l ?? [:]).filter { keys.contains($0.key) }
    }

    /// 예전 저장값(종류마다 숨은 배치, 게임마다 통째 복사)을 패드로 옮긴다 (한 번). `titles` 는 Prefs 파일 이름(safeName) → 게임 이름
    func migrateIfNeeded(titles: [String: String], defaults d: UserDefaults = .standard, store: DishPrefsStore = .shared) {
        guard !d.bool(forKey: Self.migratedKey) else { return }
        migrateGlobal(defaults: d)
        var n = 0
        for (name, prefs) in store.all {
            guard var p = prefs.pad, p.pad == nil else { continue }
            let l = Self.bothIdioms(p.layouts, kind: p.kind)
            if l.isEmpty {
                p.pad = Self.builtinID(p.kind)
            } else if let found = presets.first(where: { $0.kind == p.kind && $0.layouts == l }) {
                p.pad = found.id
            } else {
                n += 1
                let title = titles[name].map { "\($0) 배치" } ?? "게임 배치 \(n)"
                let preset = PadPreset(name: uniqueName(title), kind: p.kind, idiom: Self.tag(SpoonLayout.currentIdiom), layouts: l, skin: nil)
                add(preset, force: true)
                p.pad = preset.id
            }
            // 예전 layouts 는 남긴다: 이 패드가 없는 다른 기기가 이 파일을 받으면 그 값으로 그린다
            store.update(name) { $0.pad = p }
        }
        d.set(true, forKey: Self.migratedKey)
    }

    /// 전역 저장값 옮기기: 배치가 있는 종류마다 "내 <종류>" 패드, 전역 종류의 것을 가리킨다. 저장값의 배치는 지운다
    func migrateGlobal(defaults d: UserDefaults) {
        var g = PadPrefs.global(d)
        guard g.pad == nil else { return }
        var chosen: String?
        for k in PadKind.allCases {
            let l = Self.bothIdioms(g.layouts, kind: k)
            // 한손은 가로 배치를 기본과 같이 쓴다(가로 키가 .simple): 세로 한손 배치가 있을 때만 따로 패드로
            guard !l.isEmpty, k != .oneHand || l.keys.contains(where: { $0.hasSuffix(".portrait.oneHand") }) else { continue }
            let id = presets.first(where: { $0.kind == k && $0.layouts == l })?.id ?? {
                let p = PadPreset(name: uniqueName("내 \(k.shortLabel)"), kind: k, idiom: Self.tag(SpoonLayout.currentIdiom), layouts: l, skin: nil)
                add(p, force: true); return p.id
            }()
            if k == g.kind { chosen = id }
        }
        if let chosen { g.pad = chosen }
        else if d.string(forKey: PadPrefs.kindKey) != nil { g.pad = Self.builtinID(g.kind) }
        if g.pad != nil { g.layouts = nil }
        PadPrefs.setGlobal(g, d)
    }

    private func load() {
        guard let d = UserDefaults.standard.data(forKey: Self.key) else { return }
        struct Lossy: Decodable { var value: PadPreset?; init(from decoder: Decoder) throws { value = try? PadPreset(from: decoder) } }
        presets = ((try? JSONDecoder().decode([Lossy].self, from: d)) ?? []).compactMap(\.value)
    }
    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(presets), forKey: Self.key)
    }
}

#if DEBUG
extension PadLibrary {
    /// 자가 테스트가 목록을 원래대로 돌려놓는다
    func testRestore(_ p: [PadPreset]) { presets = p; save() }
}
#endif

extension String {
    /// 목적격 조사를 붙인다: 받침이 있으면 "을", 없으면 "를" ('내 배치 2'를, '기본'을). 숫자·영문은 읽는 소리로 대강
    var withObjectParticle: String {
        guard let c = last(where: { $0.isLetter || $0.isNumber }), let u = c.unicodeScalars.first else { return self + "을(를)" }
        let hasBatchim: Bool
        switch u.value {
        case 0xAC00...0xD7A3: hasBatchim = (u.value - 0xAC00) % 28 != 0
        case 0x30...0x39: hasBatchim = "013678".contains(c)
        default: hasBatchim = "lmnLMN".contains(c)
        }
        return self + (hasBatchim ? "을" : "를")
    }
}
