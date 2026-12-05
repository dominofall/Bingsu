import Foundation

/// 수확 결과를 아껴 둔다 — **게임 파일은 바뀌지 않는데 매번 다시 긁고 있었다**
/// (사용자 2026-12-02: "앱을 껐다가 다시 켰는데 번역 기능이 게임에서 글을 다시 찾네").
///
/// 긁는 일은 맵 파일 수백 개를 열어 Marshal 로 푸는 것이라 큰 게임에서는 몇 초로 안 끝난다.
/// 그보다 나쁜 것은 **보이는 모습**이다 — 다시 세고 있으면 한 일이 날아간 것처럼 보인다.
///
/// 언제 다시 긁는가: 게임 폴더의 **지문**이 달라졌을 때만. 패치를 얹거나 업데이트하면 달라진다
enum JamHarvestCache {

    /// 게임 자료 폴더의 지문. 파일을 열지 않고 목록만 본다 — 싸야 의미가 있다
    struct Mark: Codable, Equatable {
        var files: Int
        var bytes: Int
        var newest: Double

        /// 폴더를 훑어 지문을 만든다. 폴더가 없으면 nil
        static func of(_ game: URL) -> Mark? {
            let fm = FileManager.default
            var found: URL?
            for name in ["Data", "data"] {
                let u = game.appendingPathComponent(name, isDirectory: true)
                var dir: ObjCBool = false
                if fm.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue { found = u; break }
            }
            guard let data = found,
                  let items = try? fm.contentsOfDirectory(at: data,
                                                          includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
            else { return nil }
            var m = Mark(files: 0, bytes: 0, newest: 0)
            for f in items {
                // **빙수가 끼워 넣은 번역 파일은 세지 않는다.** 세면 끼울 때마다 지문이 달라져
                // 글을 처음부터 다시 찾는다 (docs/translate/patch-plan.md 3.7)
                if JamMessages.isOurs(f.lastPathComponent) { continue }
                guard let v = try? f.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
                m.files += 1
                m.bytes += v.fileSize ?? 0
                m.newest = max(m.newest, v.contentModificationDate?.timeIntervalSince1970 ?? 0)
            }
            return m
        }
    }

    private struct Box: Codable {
        var v: Int
        var mark: Mark
        var counts: [String: Int]
    }

    // 2: 0단계 추리기를 거친 결과 (2026-12-02)
    // 3: Essentials 는 번역 파일의 열쇠를 읽는다 (2026-12-03). 옛 값은 다시 긁는다 —
    //    게임 파일은 그대로라 지문만으로는 낡은 줄이 계속 살아남는다
    private static let format = 3

    private static func url(_ id: String) -> URL {
        JamShelf.dir.appendingPathComponent(DishPrefsStore.safeName(id) + ".lines.json")
    }

    /// 아껴 둔 것이 **지금 게임 파일과 맞으면** 돌려준다. 안 맞으면 nil (다시 긁어야 한다)
    static func load(_ id: String, game: URL) -> JamHarvest.Counts? {
        guard let now = Mark.of(game),
              let data = try? Data(contentsOf: url(id)),
              let box = try? JSONDecoder().decode(Box.self, from: data),
              box.v == format, box.mark == now
        else { return nil }
        return box.counts
    }

    static func save(_ id: String, game: URL, _ counts: JamHarvest.Counts) {
        guard let mark = Mark.of(game) else { return }
        let box = Box(v: format, mark: mark, counts: counts)
        guard let data = try? JSONEncoder().encode(box) else { return }
        try? FileManager.default.createDirectory(at: JamShelf.dir, withIntermediateDirectories: true)
        try? data.write(to: url(id), options: .atomic)
        // 줄 수만 따로 아주 작은 파일에 적는다. 전체 진행 상황을 그릴 때 게임마다
        // 수 MB 짜리 위 파일을 열 수는 없다
        if let small = try? JSONEncoder().encode(Small(v: format, total: counts.count)) {
            try? small.write(to: countURL(id), options: .atomic)
        }
    }

    /// 전체 줄 수만. **보여 주기용 숫자**라 게임 파일 지문은 보지 않는다 — 싸야 의미가 있다
    static func total(_ id: String) -> Int? {
        guard let data = try? Data(contentsOf: countURL(id)),
              let small = try? JSONDecoder().decode(Small.self, from: data),
              small.v == format
        else { return nil }
        return small.total
    }

    private struct Small: Codable {
        var v: Int
        var total: Int
    }

    private static func countURL(_ id: String) -> URL {
        JamShelf.dir.appendingPathComponent(DishPrefsStore.safeName(id) + ".count.json")
    }

    /// 게임을 지울 때 함께 지운다
    static func remove(_ id: String) {
        try? FileManager.default.removeItem(at: url(id))
        try? FileManager.default.removeItem(at: countURL(id))
    }
}
