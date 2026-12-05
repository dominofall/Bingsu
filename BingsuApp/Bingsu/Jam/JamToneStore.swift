import Foundation

/// `JamTone` 을 앱에 붙이는 자리 — 낱말 표 읽기, 게임마다 한 번 계산해 아껴 두기, 끼울 때 고치기.
///
/// 맵 파일 수백 개를 여는 일이라(맥에서 731개에 1.2초) 게임을 켤 때마다 하지 않는다.
/// 게임 파일이 그대로면 아껴 둔 것을 쓴다 (`JamHarvestCache` 와 같은 지문)
enum JamToneStore {

    // MARK: - 끄기

    /// 말투 고치기를 끈다 (점검용 — 화면에는 없다). 켜 둔 것이 기본
    static let offKey = "bingsu.jamToneOff"
    static var off: Bool { UserDefaults.standard.bool(forKey: offKey) }

    /// 이 언어 쌍에서 하는가. **영어 → 한국어만** — 낱말 표가 영어이고 고치는 규칙이 한국어다
    static func fits(source: String?, target: String) -> Bool {
        !off && target.hasPrefix("ko") && (source ?? "en").hasPrefix("en")
    }

    // MARK: - 낱말 표

    private static var cached: JamTone.Cues??
    private static let lock = NSLock()

    /// 앱에 동봉한 표. `Resources/Translate/tone-en.json`. 없거나 못 읽으면 nil — 그때는 말투를 고치지 않는다
    static var cues: JamTone.Cues? {
        lock.lock()
        defer { lock.unlock() }
        if let got = cached { return got }
        var found: JamTone.Cues?
        if let dir = Bundle.main.url(forResource: "Translate", withExtension: nil),
           let data = try? Data(contentsOf: dir.appendingPathComponent("tone-en.json")) {
            found = JamTone.Cues(data)
            if found == nil { NSLog("[Jam] tone-en.json 를 읽지 못했어요") }
        }
        cached = .some(found)
        return found
    }

    // MARK: - 아껴 두기

    private struct Box: Codable {
        var v: Int
        var mark: JamHarvestCache.Mark
        var acts: [String: JamTone.Act]
    }

    /// 규칙(화자 묶기 · 낱말 표 · 종류 → 할 일)을 고치면 올린다. 옛 값은 다시 계산한다 —
    /// 게임 파일은 그대로라 지문만으로는 낡은 계획이 계속 살아남는다
    private static let format = 1

    private static func url(_ id: String) -> URL {
        JamShelf.dir.appendingPathComponent(DishPrefsStore.safeName(id) + ".tone.json")
    }

    private static func dataFolder(_ game: URL) -> URL? {
        let fm = FileManager.default
        for name in ["Data", "data"] {
            let u = game.appendingPathComponent(name, isDirectory: true)
            var dir: ObjCBool = false
            if fm.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue { return u }
        }
        return nil
    }

    /// 줄마다 할 일. 아껴 둔 것이 지금 게임 파일과 맞으면 그것을, 아니면 맵을 읽어 새로 정한다.
    /// 화자를 하나도 못 찾은 게임은 빈 표가 나온다 (그것도 아껴 둔다 — 다시 읽어도 같다)
    static func acts(_ id: String, game: URL) -> [String: JamTone.Act] {
        guard let mark = JamHarvestCache.Mark.of(game) else { return [:] }
        if let data = try? Data(contentsOf: url(id)),
           let box = try? JSONDecoder().decode(Box.self, from: data),
           box.v == format, box.mark == mark {
            return box.acts
        }
        guard let cues, let folder = dataFolder(game) else { return [:] }
        let began = Date()
        let people = JamTone.speakers(inDataFolder: folder)
        let plan = JamTone.plan(people, cues: cues)
        let kinds = plan.kinds.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: " · ")
        NSLog("[Jam] 말투: 화자 \(plan.speakers)명 (\(kinds)) · 줄 \(plan.acts.count) · 부딪힘 \(plan.clashes) · \(Int(Date().timeIntervalSince(began) * 1000))ms")
        if let data = try? JSONEncoder().encode(Box(v: format, mark: mark, acts: plan.acts)) {
            try? FileManager.default.createDirectory(at: JamShelf.dir, withIntermediateDirectories: true)
            try? data.write(to: url(id), options: .atomic)
        }
        return plan.acts
    }

    /// 게임을 지울 때 함께 지운다
    static func remove(_ id: String) { try? FileManager.default.removeItem(at: url(id)) }
}
