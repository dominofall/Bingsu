import Foundation

/// 덧붙이기 기록 — **한 줄 끝날 때마다 한 줄만 쓴다** (docs/translate/PIPELINE.md 3장).
///
/// 왜 필요한가. 지금까지는 사전 전체를 JSON 으로 통째로 다시 썼다. 만 줄이면 수 MB 라
/// 10초마다 다시 쓰는 꼴이고, **자주 저장할수록 더 나빠지는 구조**다. 그래서 드물게 저장했고,
/// 드물게 저장하니 앱이 죽을 때 한 일이 날아갔다(2026-12-02 실기기: 25초어치 유실).
///
/// 덧붙이기는 싸다. 도중에 죽어도 **그 줄까지는 남는다.** 켤 때 사전 위에 덮어 읽고,
/// 기록이 커지면 사전에 접어 넣고 비운다.
///
/// 줄 꼴은 `JamBridge` 가 Ruby 에게 사전을 넘길 때 쓰는 것과 **같은 것을 쓴다** —
/// 이스케이프 규칙을 두 벌 두면 한쪽만 고쳐져 조용히 깨진다. 그 꼴은 자가 점검이 이미 지킨다.
enum JamJournal {

    /// 이만큼 쌓이면 접는다. 접기는 사전 전체를 다시 쓰는 일이라 자주 하면 안 된다
    static let foldAt = 2000

    static func url(_ id: String) -> URL {
        JamShelf.dir.appendingPathComponent(DishPrefsStore.safeName(id) + ".jrnl")
    }

    /// 한 줄 덧붙인다. **이 함수가 느리면 전체가 느려진다** — 열고 끝에 붙이고 닫는 것만 한다
    static func append(_ id: String, _ source: String, _ translated: String) {
        guard let row = JamBridge.row(source, translated) else { return }
        let data = Data((row + "\n").utf8)
        let u = url(id)
        let fm = FileManager.default
        if let h = try? FileHandle(forWritingTo: u) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? fm.createDirectory(at: JamShelf.dir, withIntermediateDirectories: true)
            try? data.write(to: u)
        }
    }

    /// 기록을 읽는다. **망가진 마지막 줄은 버린다** — 쓰다 죽으면 반 줄이 남는다
    static func replay(_ id: String) -> [(String, String)] {
        guard let text = try? String(contentsOf: url(id), encoding: .utf8), !text.isEmpty else { return [] }
        // 마지막 글자가 줄바꿈이 아니면 그 줄은 쓰다 만 것이다
        let whole = text.hasSuffix("\n") ? text : String(text[text.startIndex..<(text.lastIndex(of: "\n") ?? text.startIndex)])
        return JamBridge.parse(whole)
    }

    static func rows(_ id: String) -> Int {
        guard let text = try? String(contentsOf: url(id), encoding: .utf8) else { return 0 }
        return text.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
    }

    static func clear(_ id: String) {
        try? FileManager.default.removeItem(at: url(id))
    }
}

/// 어디까지 갔는지. **단계 중간에서도 이어가려면 단계 자체를 적어야 한다**
struct JamState: Codable, Equatable {
    /// 1 글 찾기 · 2 이야기 읽기 · 3 기본 번역 · 4 손질 · 5 검수
    var stage: Int = 1
    var done: Int = 0
    var total: Int = 0
    /// 게임 폴더 지문. 다르면 처음부터 — 패치를 얹었을 수 있다
    var mark: JamHarvestCache.Mark?
    /// 도착 언어. 바뀌면 3단계부터 다시 해야 한다
    var target: String = "ko"
    var at: Date = Date()
}

enum JamProgress {
    private static func url(_ id: String) -> URL {
        JamShelf.dir.appendingPathComponent(DishPrefsStore.safeName(id) + ".state.json")
    }

    /// 지금 게임 파일·도착 언어와 **맞을 때만** 돌려준다. 안 맞으면 처음부터다
    static func load(_ id: String, game: URL, target: String) -> JamState? {
        guard let data = try? Data(contentsOf: url(id)),
              let s = try? JSONDecoder().decode(JamState.self, from: data),
              s.target == target,
              s.mark == JamHarvestCache.Mark.of(game)
        else { return nil }
        return s
    }

    static func save(_ id: String, game: URL, _ state: JamState) {
        var s = state
        s.mark = JamHarvestCache.Mark.of(game)
        s.at = Date()
        guard let data = try? JSONEncoder().encode(s) else { return }
        try? FileManager.default.createDirectory(at: JamShelf.dir, withIntermediateDirectories: true)
        try? data.write(to: url(id), options: .atomic)
    }

    static func clear(_ id: String) {
        try? FileManager.default.removeItem(at: url(id))
    }
}
