import Foundation

/// 게임별 번역 사전 (docs/translate/PLAN.md 3.1·3.2).
///
/// `Application Support/Translate/<게임 id>.json` — 자동으로 수만 줄이 생기는 파일이라 `Documents` 에 두지 않는다
/// (게임 폴더를 `Application Support/Games` 로 옮긴 것과 같은 이유, `MenuBoardStore` 주석 참고).
/// 울타리(`BrassBowl/fence.c`)도 `Documents` 아래 쓰기를 막으므로, 사전 읽기·쓰기는 **앱 본체만** 한다.
/// 엔진에는 임시 폴더 파일로 넘긴다(5.3).
///
/// 키는 **원문 그대로** 둔다(해시가 아니다) — 사람이 읽을 수 있어야 고칠 수 있다.
struct JamDict: Codable, Equatable {
    static let format = 1
    /// 한 게임 사전의 상한. 넘으면 더 넣지 않고 로그만 남긴다
    /// 사전 파일 상한. **미리 번역이 생기면서 올렸다**(8MB → 64MB, 2026-12-02).
    ///
    /// 8MB 는 "하면서 만나는 글만 쌓는" 시절의 값이다. 이제 게임 하나를 통째로 번역하므로
    /// 만 줄짜리 사전이 보통이고, 넘으면 **저장도 읽기도 조용히 버려서 진행이 통째로 날아간다** —
    /// 쓰는 쪽은 더럽다는 표시를 이미 지운 뒤라 다시 쓸 기회도 없다
    static let maxFileBytes = 64 * 1024 * 1024

    /// 누가 만든 번역인가. **`user` 는 어떤 경우에도 덮어쓰지 않는다**
    enum By: String, Codable { case nmt, llm, user, auto }

    struct Line: Codable, Equatable {
        var t: String                 // 번역문
        var by: By
        var at: Int?                  // 넣은 때(초). 없어도 된다
        var c: Double?                // 확실하지 않은 정도 0~1 (4.7). 높을수록 먼저 보여 줄 줄
        var cast: String?             // 어느 화자 것인가 (4.3)
    }

    struct Chunk: Codable, Equatable {
        var t: [String]               // 원래 줄 수에 맞춰 쪼갠 번역 (4.1)
        var by: By
        var c: Double?
        var cast: String?
    }

    struct Word: Codable, Equatable {
        var t: String                 // 쓸 표기. 원문을 남기기로 했으면 원문과 같다
        var kind: String?             // 포켓몬·인물·지명·도구·기술·UI. **구조에서 온다**(4.5) — LLM 이 가르지 않는다
        /// 본가에 공식 한국어 이름이 이미 있는 말인가. `true` = **사전에 표기를 넣지 않는다**(치환하지 않는다).
        /// 모르면 `true` 로 둔다 — 틀린 표기를 지어내기보다 번역기에 맡기는 것이 낫다 (4.5).
        /// 이것은 "가리기"가 아니다 — 가리기는 `keepOriginal` 이다
        var canon: Bool?
        /// **번역기가 손대지 못하게 가린다**(`[[0]]`). 사용자가 "이 말은 원문 그대로 두라"고 정한 것에만.
        /// 자동으로 켜지 않는다 — 보호 목록이 조금이라도 틀리면 영어가 문장에 남고 조사가 깨진다
        /// (`They은 Temple 문을`). nil/false = 가리지 않음(기본)
        var keepOriginal: Bool?
        var by: By
        var hits: Int?                // 나온 횟수. 빈도순으로 내밀 때 쓴다
    }

    struct Cast: Codable, Equatable {
        var say: String               // 말투 한 줄 ("점잖은 존댓말, 나이 든 남자, 연구자")
        var lines: Int?               // 모인 대사 수. 적으면 페르소나를 만들지 않는다
        var tone: Bool?               // 이 화자의 어투 맞추기를 켰나. nil/false = 끔 (기본)
    }

    var v = JamDict.format
    var src: String?                  // 원문 언어 "en"·"ja"·"es"·"zh". nil = 아직 판별 안 함
    var lines: [String: Line] = [:]
    var chunks: [String: Chunk] = [:]
    var words: [String: Word] = [:]
    var cast: [String: Cast] = [:]
    /// 2단계가 읽어 둔 줄거리 뼈대 (**원문 언어 그대로**). 4단계 손질에서 쓴다.
    /// 없어도 되고, 모르면 비워 둔다 — 틀린 줄거리로 번역을 흔들지 않는다
    var story: String?

    // MARK: - 찾기

    /// 그릴 때 쓰는 조회. 덩어리를 먼저 보고 없으면 줄을 본다
    func lookup(_ source: String) -> String? {
        if let c = chunks[source] { return c.t.joined(separator: "\n") }
        return lines[source]?.t
    }

    /// 번역기가 이름 자리를 잃어 **원문을 그대로 적어 둔 줄**인가 (아직 다시 해 보지 않은 것).
    /// 이런 줄은 화면에 영어 문장으로 남는다 — 다음에 돌릴 때 다른 대리 이름으로 한 번 더 해 본다.
    /// 다시 해도 안 된 줄은 `c` 를 낮춰 적어 또 하지 않는다
    func keptSourceOnce(_ key: String) -> Bool {
        guard key.contains("\\") else { return false }
        if let c = chunks[key] { return c.by == .auto && c.c == 1 && c.t.joined(separator: "\n") == key }
        if let l = lines[key] { return l.by == .auto && l.c == 1 && l.t == key }
        return false
    }

    /// 사람이 고친 것인가 (덮어쓰면 안 되는 것)
    func isUserSet(_ key: String) -> Bool {
        lines[key]?.by == .user || chunks[key]?.by == .user || words[key]?.by == .user
    }

    /// 사람이 볼 순서: 확실하지 않은 것 먼저, 그다음 원문 순
    var needsReview: [(key: String, line: Line)] {
        lines.filter { $0.value.by != .user && ($0.value.c ?? 0) > 0 }
            .sorted { ($0.value.c ?? 0, $1.key) > ($1.value.c ?? 0, $0.key) }
            .map { (key: $0.key, line: $0.value) }
    }

    /// 아직 표기를 정하지 않은 말, 많이 나온 것부터 (4.5 — 사람이 상위 50개만 정하면 적중이 46%→96%)
    var wordsToDecide: [(word: String, w: Word)] {
        words.filter { $0.value.by != .user && $0.value.canon != true }
            .sorted { ($0.value.hits ?? 0, $1.key) > ($1.value.hits ?? 0, $0.key) }
            .map { (word: $0.key, w: $0.value) }
    }

    // MARK: - 넣기

    /// 이 자리에 써도 되는가. **번역기·LLM·자동은 사람이 고친 것을 덮어쓰지 못한다.**
    /// 그런데 **사람은 자기가 고친 것을 다시 고칠 수 있어야 한다** — 처음에는 그것까지 막아서
    /// 번역 목록 화면의 저장 단추가 두 번째부터 조용히 아무 일도 하지 않았다(UI 를 만들며 걸렸다)
    func canWrite(_ key: String, by: By) -> Bool { by == .user || !isUserSet(key) }

    /// 넣는다. 사람이 고친 것은 건드리지 않는다. 바뀌었으면 true
    @discardableResult
    mutating func put(_ key: String, _ line: Line) -> Bool {
        guard !key.isEmpty, canWrite(key, by: line.by) else { return false }
        if lines[key] == line { return false }
        lines[key] = line
        return true
    }

    @discardableResult
    mutating func put(chunk key: String, _ c: Chunk) -> Bool {
        guard !key.isEmpty, canWrite(key, by: c.by) else { return false }
        if chunks[key] == c { return false }
        chunks[key] = c
        return true
    }

    @discardableResult
    mutating func put(word: String, _ w: Word) -> Bool {
        guard !word.isEmpty, canWrite(word, by: w.by) else { return false }
        if words[word] == w { return false }
        words[word] = w
        return true
    }

    /// 원문에 끼워 넣을 치환표: 본가로 둔 말은 빼고, 표기가 원문과 다른 것만.
    /// **치환은 번역 전, 원문에** 한다 — 뒤에 치환하면 효과가 없다
    var substitutions: [String: String] {
        var out: [String: String] = [:]
        for (k, w) in words where w.canon != true && w.t != k && !w.t.isEmpty { out[k] = w.t }
        return out
    }
}

/// 이 게임의 번역 설정 (`DishPrefs.jam`). 모든 값이 선택이고 `nil` = 기본값
/// 번역 기능을 사용자에게 여는가. **닫혀 있으면 단추는 두고 "아직 개발 중"이라고만 말한다** (사용자 2026-12-04 —
/// 외부 빌드에는 미구현으로 낸다). 닫힌 동안에는 이 게임 설정의 번역 칸도 안 보이고, 전에 켜 둔 게임도 번역 없이 켠다.
/// 열 때는 이 값 하나만 `true` 로 바꾼다
enum JamGate {
    static let open = false
}

struct JamPrefs: Codable, Equatable {
    /// 번역 켜기. nil/false = 끔(기본) — 원문 언어를 가려내고 사용자가 켜야 돈다
    var on: Bool?
    /// 원문 언어 "en"·"ja"·"es"·"zh". nil = 아직 판별하지 않음(판별하면 여기 적는다)
    var src: String?
    /// 사용자가 언어를 직접 고쳤다. true 면 자동 판별이 덮어쓰지 않는다
    var srcChosen: Bool?
    /// 이 게임에 **실제로 든 언어들**(`JamLang.present`). 수확할 때 한 번 센다.
    /// 줄마다 판별할 때 후보를 이것으로 좁히면 짧은 줄이 바로 잡힌다 —
    /// 후보를 다 열어 두면 이탈리아어 넉 낱말 줄이 포르투갈어로 찍힌다.
    /// 빌드 61 에 더함
    var langs: [String]?
    /// 화자 어투 맞추기(4.3). nil/false = 끔(기본) — 뜻을 건드릴 위험이 있어 사용자가 켠다
    var tone: Bool?
    /// 원문 병기 `꼭두령(Hangead)`. nil/false = 끔(기본). 한글로 바꾸면 검색이 안 되는 문제의 탈출구(4.5)
    var showOriginal: Bool?

    /// 실제로 번역을 돌릴지 — 켰고 원문 언어를 알고 그 언어가 한국어가 아닐 때만
    var runs: Bool { on == true && src != nil && src != "ko" }
}

/// 사전 파일 선반. 게임마다 하나, 앱 본체만 읽고 쓴다
enum JamShelf {
    static let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Translate", isDirectory: true)

    static func url(for id: String) -> URL {
        dir.appendingPathComponent(DishPrefsStore.safeName(id) + ".json")
    }

    private static var cache: [String: JamDict] = [:]
    private static var dirty = Set<String>()
    private static let lock = NSLock()

    /// 사전을 받지 못한 이유 (화면에 그대로 보여 준다)
    struct Rejection: Error { let reason: String }

    static func load(_ id: String) -> JamDict {
        lock.lock(); defer { lock.unlock() }
        if let hit = cache[id] { return hit }
        var d = JamDict()
        if let data = try? Data(contentsOf: url(for: id)) {
            if data.count > JamDict.maxFileBytes {
                log("사전 \(id): \(data.count / 1024)KB 로 너무 커요 (새로 시작)")
            } else if let got = try? JSONDecoder().decode(JamDict.self, from: data) {
                if got.v == JamDict.format { d = got }
                else { log("사전 \(id): 모르는 형식 \(got.v) (새로 시작)") }
            } else {
                log("사전 \(id): 읽지 못했어요 (새로 시작)")
            }
        }
        // 접어 둔 사전 위에 **덧붙이기 기록을 덮어 읽는다.** 앱이 죽어도 여기까지는 남아 있다
        let extra = JamJournal.replay(id)
        if !extra.isEmpty {
            for (k, v) in extra { d.put(k, .init(t: v, by: .nmt)) }
            dirty.insert(id)
            log("사전 \(id): 기록 \(extra.count)줄을 이어 읽었어요")
        }
        cache[id] = d
        return d
    }

    /// 메모리 사전을 고친다. 바뀌면 나중에 저장할 것으로 표시해 둔다 (줄마다 파일을 쓰지 않는다)
    static func update(_ id: String, _ change: (inout JamDict) -> Bool) {
        lock.lock()
        var d = cache[id] ?? JamDict()
        let changed = change(&d)
        cache[id] = d
        if changed { dirty.insert(id) }
        lock.unlock()
    }

    /// 쌓인 변경을 파일로 쓴다. 게임을 끝낼 때와 주기적으로 부른다
    @discardableResult
    static func flush(_ id: String? = nil) -> Int {
        lock.lock()
        let ids = id.map { dirty.contains($0) ? [$0] : [] } ?? Array(dirty)
        let snapshot = ids.compactMap { i in cache[i].map { (i, $0) } }
        ids.forEach { dirty.remove($0) }
        lock.unlock()

        var wrote = 0
        let enc = JSONEncoder()
        enc.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        for (i, d) in snapshot {
            guard let data = try? enc.encode(d) else { log("사전 \(i): 담지 못했어요"); continue }
            guard data.count <= JamDict.maxFileBytes else {
                log("사전 \(i): \(data.count / 1024)KB — 상한을 넘어 저장하지 않아요")
                continue
            }
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: url(for: i), options: .atomic)
                // 사전에 들어갔으니 기록은 비운다. **쓰기가 성공한 뒤에만** 비워야 한다
                JamJournal.clear(i)
                wrote += 1
            } catch {
                log("사전 \(i): 저장 실패 \(error.localizedDescription)")
            }
        }
        return wrote
    }

    /// 게임을 지울 때 함께 지운다 (`MenuBoardStore.remove` 가 부른다).
    /// 사전은 원문을 키로 쓰므로 게임이 없어지면 뜻이 없다
    static func remove(_ id: String) {
        try? FileManager.default.removeItem(at: url(for: id))
        JamHarvestCache.remove(id)   // 긁어 둔 원문 목록도 함께
        JamToneStore.remove(id)      // 줄마다 정해 둔 말투도
        JamJournal.clear(id)
        JamProgress.clear(id)
        lock.lock(); cache[id] = nil; dirty.remove(id); lock.unlock()
    }

    /// 화면에 보여 줄 사전 상태 한 줄
    static func summary(_ id: String) -> String {
        let d = load(id)
        let lines = d.lines.count + d.chunks.count
        guard lines > 0 || !d.words.isEmpty else { return "아직 없어요" }
        var bits: [String] = []
        if lines > 0 { bits.append("번역한 글 \(lines)개") }
        let decided = d.words.filter { $0.value.by == .user }.count
        if !d.words.isEmpty { bits.append("이름 \(d.words.count)개 중 \(decided)개 정함") }
        let fixed = d.lines.filter { $0.value.by == .user }.count
        if fixed > 0 { bits.append("직접 고친 글 \(fixed)개") }
        return bits.joined(separator: " · ")
    }

    /// 파일 크기 (화면 표시용). 없으면 0
    static func bytes(_ id: String) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url(for: id).path)[.size] as? Int) ?? 0 ?? 0
    }

    static func forget(_ id: String) {
        lock.lock(); cache[id] = nil; dirty.remove(id); lock.unlock()
    }

    private static func log(_ m: String) { NSLog("[Jam] \(m)") }
}
