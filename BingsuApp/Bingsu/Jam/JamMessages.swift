import Foundation

/// Essentials 의 **번역 파일** 읽기와 쓰기 (docs/translate/patch-plan.md 3.2·3.3).
///
/// Essentials 는 화면에 나오는 글을 전부 자기 번역 계층으로 보낸다 — 이벤트 대사(`_MAPINTL`),
/// 스크립트 글(`_INTL`), 이름·설명(`MessageTypes.get`). 그 계층이 보는 것이 `Data/messages_*.dat` 다.
/// 그래서 두 가지를 여기서 한다:
///
/// 1. **글 찾기** — 기본 파일(`messages_core.dat`·`messages_game.dat`)의 열쇠가 곧 게임이 찾는 글이다.
///    맵을 걸어 다니며 줍던 것은 명령 하나를 한 줄로 주웠는데, 게임은 여러 줄을 **이어 붙인 덩어리**로 찾는다.
///    Xenoverse eX 에서 재 보니 이벤트 글 열쇠 6,182개 중 2,836개(45.9%)만 맞았다 (2026-12-03)
/// 2. **끼우기** — 같은 칸 구조에 번역을 넣은 `messages_bingsu_core.dat`·`messages_bingsu_game.dat` 를 쓴다.
///    게임의 기존 파일은 하나도 건드리지 않는다
///
/// ## 파일의 꼴 (새 꼴, Essentials v20 이후 — 네 게임에서 직접 풀어 확인)
///
/// ```
/// 맨 위 Array — 칸 번호 = 글 갈래
///   [0]    Array — 칸 번호 = 맵 번호, 값 = Hash{ 원문 => 번역 }   ← 이벤트 글
///   [1..]  Hash{ 원문 => 번역 }                                   ← 이름·설명·스크립트 글
/// ```
///
/// 옛 꼴(`Data/messages.dat` 하나, `OrderedHash`)은 아직 다루지 않는다 — 새 꼴을 기기에서 확인한 뒤에 한다.
enum JamMessages {

    /// 우리가 쓰는 파일의 이름 조각. 게임은 `Data/messages_<조각>_core.dat` · `_game.dat` 를 읽는다
    static let fragment = "bingsu"

    /// 기본 파일 이름 → 우리가 쓸 파일 이름
    static let pairs: [(source: String, ours: String)] = [
        ("messages_core.dat", "messages_\(fragment)_core.dat"),
        ("messages_game.dat", "messages_\(fragment)_game.dat"),
    ]

    /// 우리가 쓴 파일인가. **게임 폴더 지문에서 빼야 한다** — 안 빼면 끼울 때마다 글을 처음부터 다시 찾는다
    static func isOurs(_ fileName: String) -> Bool {
        fileName.lowercased().hasPrefix("messages_\(fragment)_")
    }

    // MARK: - 어느 게임인가

    private static func dataFolder(_ game: URL) -> URL? {
        let fm = FileManager.default
        for name in ["Data", "data"] {
            let u = game.appendingPathComponent(name, isDirectory: true)
            var dir: ObjCBool = false
            if fm.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue { return u }
        }
        return nil
    }

    /// 새 꼴 번역 파일을 가진 게임이면 그 자료 폴더. 아니면 nil
    static func folder(_ game: URL) -> URL? {
        guard let data = dataFolder(game) else { return nil }
        let has = pairs.contains { FileManager.default.fileExists(atPath: data.appendingPathComponent($0.source).path) }
        return has ? data : nil
    }

    // MARK: - 글 찾기

    /// 값 하나가 새 꼴의 맨 위인가 — 배열이고, 칸이 해시이거나 (해시의) 배열이다
    static func looksRight(_ top: RubyValue) -> Bool {
        guard case .array(let slots) = top, !slots.isEmpty else { return false }
        var seen = false
        for s in slots {
            switch s {
            case .hash: seen = true
            case .array(let maps):
                for m in maps {
                    switch m {
                    case .hash: seen = true
                    case .none: break
                    default: return false   // 옛 꼴은 여기 글자열이 온다 (번호로 찾는 이름 배열)
                    }
                }
            case .none: break
            default: return false
            }
        }
        return seen
    }

    /// 읽어 둔 값 하나에서 열쇠를 센다. 이벤트 글은 **몇 개 맵에 나오나**, 나머지는 1
    static func keys(in top: RubyValue, into out: inout [String: Int]) {
        guard case .array(let slots) = top else { return }
        func take(_ v: RubyValue) {
            guard case .hash(let kv) = v else { return }
            for p in kv { if let k = p.key.asString, !k.isEmpty { out[k, default: 0] += 1 } }
        }
        for s in slots {
            if case .array(let maps) = s { for m in maps { take(m) } } else { take(s) }
        }
    }

    /// 게임이 찾는 글 전부. 새 꼴 게임이 아니면 nil (그때는 옛 방식대로 맵을 걸어 다닌다)
    static func keys(_ game: URL) -> [String: Int]? {
        guard let data = folder(game) else { return nil }
        var out: [String: Int] = [:]
        var read = false
        for p in pairs {
            guard let top = JamMarshal.read(contentsOf: data.appendingPathComponent(p.source)),
                  looksRight(top) else { continue }
            keys(in: top, into: &out)
            read = true
        }
        return read ? out : nil
    }

    // MARK: - 쓰기

    struct Built {
        var data: Data
        /// 번역을 넣은 자리 수
        var filled: Int
        /// 기본 파일에 있던 자리 수
        var total: Int
    }

    /// 기본 파일 하나와 **같은 칸 구조**로, 번역이 있는 열쇠만 넣은 파일을 짓는다.
    ///
    /// 번역이 없거나 원문과 같은 열쇠는 뺀다 — 게임이 없는 열쇠를 원문으로 떨어뜨린다
    /// (`getFromHash` 의 `return text`). 빈 칸은 `nil` 로 적는다 — 게임은 칸이 있는지부터 본다.
    ///
    /// 직렬화는 넷뿐이다: 배열 · nil · 해시 · UTF-8 글자열. 우리가 통째로 짓는 파일이라 그것으로 충분하다
    /// - `types`: 타입 이름 표(원문 → 도착 언어). **타입 이름 칸에서만** 쓴다 — 3.9
    /// - `slotFix`: 이벤트 글이 아닌 칸마다 한 번 묻는다 — 그 칸의 열쇠들을 주면, 번역을 손볼 함수(원문, 번역 → 번역)나 nil 을 돌려준다.
    ///   화자 없는 칸(알림 · 설명)의 말투를 맞추는 데 쓴다
    static func build(like top: RubyValue, types: [String: String] = [:],
                      slotFix: (([String]) -> ((String, String) -> String)?)? = nil,
                      translate: (String) -> String?) -> Built? {
        guard case .array(let slots) = top, looksRight(top) else { return nil }
        var w = Writer()
        var filled = 0, total = 0

        func hash(_ v: RubyValue, event: Bool) {
            guard case .hash(let kv) = v else { w.null(); return }
            // 이 칸이 타입 이름 칸이면 번역 대신 표를 쓴다
            let fixed = isTypeSlot(kv, types) ? types : [:]
            let fix = event || !fixed.isEmpty ? nil : slotFix?(kv.compactMap { $0.key.asString })
            var rows: [(String, String)] = []
            rows.reserveCapacity(kv.count)
            for p in kv {
                guard let k = p.key.asString, !k.isEmpty else { continue }
                total += 1
                if let t = fixed[k] ?? translate(k).map({ fix?(k, $0) ?? $0 }), !t.isEmpty, t != k { rows.append((k, t)) }
            }
            guard !rows.isEmpty else { w.null(); return }
            filled += rows.count
            w.hash(rows.count)
            for (k, t) in rows { w.string(k); w.string(t) }
        }

        w.header()
        w.array(slots.count)
        for s in slots {
            if case .array(let maps) = s {
                w.array(maps.count)
                for m in maps { hash(m, event: true) }
            } else {
                hash(s, event: false)
            }
        }
        return Built(data: Data(w.bytes), filled: filled, total: total)
    }

    // MARK: - 타입 이름
    //
    // **정답이 하나로 정해진 말이다.** 번역기에 맡기면 `Water → 물을 싣다` · `Dragon → 큰 뱀` ·
    // `Psychic → 정신적인` · `Fairy → 요정` 이 나온다 (2026-12-03 기기). 본가의 공식 이름을 표로 넣는다.
    //
    // **타입 이름 칸에서만 쓴다.** `Normal` · `Water` · `Dark` 는 평범한 낱말이기도 해서,
    // 아무 칸에서나 바꾸면 글자 속도 설정의 `Normal` 까지 "노말" 이 된다.
    // 칸 번호는 Essentials 판마다 달라 번호로 찾지 않고 **내용으로 알아본다**

    /// 도착 언어 → (영문 타입 이름 → 그 언어의 공식 이름). 게임이 직접 만든 타입은 여기 없다 — 번역하지 않는다
    static let typeNames: [String: [String: String]] = [
        "ko": ["Normal": "노말", "Fighting": "격투", "Flying": "비행", "Poison": "독", "Ground": "땅",
               "Rock": "바위", "Bug": "벌레", "Ghost": "고스트", "Steel": "강철", "Fire": "불꽃",
               "Water": "물", "Grass": "풀", "Electric": "전기", "Psychic": "에스퍼", "Ice": "얼음",
               "Dragon": "드래곤", "Dark": "악", "Fairy": "페어리"],
    ]

    /// 그 언어의 타입 이름 표. `ko-KR` 처럼 지역이 붙어 와도 찾는다
    static func types(for target: String) -> [String: String] {
        typeNames[target] ?? typeNames[String(target.prefix(2))] ?? [:]
    }

    /// 이 칸이 타입 이름 칸인가 — 작은 칸이고 열쇠 대부분이 타입 이름이다
    static func isTypeSlot(_ kv: [(key: RubyValue, value: RubyValue)], _ types: [String: String]) -> Bool {
        guard !types.isEmpty, kv.count <= 40 else { return false }
        let hits = kv.reduce(0) { $0 + (($1.key.asString).map { types[$0] != nil ? 1 : 0 } ?? 0) }
        return hits >= 12
    }

    /// Marshal 4.8 쓰기 — 이 파일에 필요한 만큼만
    private struct Writer {
        var bytes: [UInt8] = []
        /// `E`(인코딩) 심볼을 이미 적었나. 두 번째부터는 번호로 가리킨다(`;\0`)
        private var wroteE = false

        mutating func header() { bytes += [0x04, 0x08] }
        mutating func null() { bytes.append(0x30) }
        mutating func array(_ n: Int) { bytes.append(0x5B); bytes += ScriptFolder.wLong(n) }
        mutating func hash(_ n: Int) { bytes.append(0x7B); bytes += ScriptFolder.wLong(n) }

        /// UTF-8 글자열: `I"<바이트>` + ivar 하나 `:E` = true
        mutating func string(_ s: String) {
            let u = Array(s.utf8)
            bytes += [0x49, 0x22]
            bytes += ScriptFolder.wLong(u.count)
            bytes += u
            bytes.append(0x06)                                  // ivar 1개
            if wroteE { bytes += [0x3B, 0x00] }                 // ;0
            else { bytes += [0x3A, 0x06, 0x45]; wroteE = true } // :E
            bytes.append(0x54)                                  // T
        }
    }

    // MARK: - 게임에 끼우기

    struct Report {
        var files: Int
        var filled: Int
        var total: Int
    }

    /// 사전으로 번역 파일을 써 넣는다. 새 꼴 게임이 아니면 nil.
    ///
    /// **게임이 켜지기 전에 불러야 한다** — 게임은 번역 파일을 켤 때(정확히는 우리가 읽으라고 부를 때) 한 번 읽는다
    @discardableResult
    static func install(_ game: URL, types: [String: String] = [:],
                        slotFix: (([String]) -> ((String, String) -> String)?)? = nil,
                        translate: (String) -> String?) -> Report? {
        guard let data = folder(game) else { return nil }
        var report = Report(files: 0, filled: 0, total: 0)
        for p in pairs {
            let ours = data.appendingPathComponent(p.ours)
            guard let top = JamMarshal.read(contentsOf: data.appendingPathComponent(p.source)),
                  let built = build(like: top, types: types, slotFix: slotFix, translate: translate) else {
                // 기본 파일이 없거나 못 읽으면 우리 것도 두지 않는다 — 낡은 번역이 남아 있으면 안 된다
                try? FileManager.default.removeItem(at: ours)
                continue
            }
            guard (try? built.data.write(to: ours, options: .atomic)) != nil else { continue }
            report.files += 1
            report.filled += built.filled
            report.total += built.total
        }
        return report.files > 0 ? report : nil
    }

    /// 우리가 쓴 파일을 치운다 (번역을 끄거나 게임을 지울 때)
    static func uninstall(_ game: URL) {
        guard let data = dataFolder(game) else { return }
        for p in pairs { try? FileManager.default.removeItem(at: data.appendingPathComponent(p.ours)) }
    }
}
