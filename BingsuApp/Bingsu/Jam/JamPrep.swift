import Foundation
import SwiftUI

/// 미리 번역 — **게임을 켜기 전에 글을 통째로 번역해 둔다** (docs/translate/PLAN.md 5.7).
///
/// 왜 만들었나. 하면서 번역하는 방식은 **처음 만나는 대사가 늘 원문**이고 다시 만나야 한국어가 된다.
/// 사용자가 실기기에서 써 보고 "굉장히 불편하다, 차라리 전체 번역" 이라고 했다(2026-12-01).
///
/// ## 압축 풀기와 다른 점
///
/// 압축 풀기는 10초면 끝나 화면을 보고 있으면 된다. 미리 번역은 **한 줄에 1.2초**라
/// 만 줄이면 세 시간이 넘는다. 그래서 같은 모양으로 만들 수 없다:
///
/// - 먼저 **세어서 보여 준다**. 수확은 파일 읽기라 몇 초면 끝난다. 몇 줄이고 얼마나 걸리는지
///   보고 나서 시작할지 정한다
/// - **자주 나오는 글부터** 한다. 빈도순으로 줄 세우면 적은 양으로 화면 대부분이 먼저 한국어가 된다
/// - **화면을 떠나도 이어진다.** 그래서 이 객체는 화면이 아니라 여기(`shared`)에 산다
/// - **멈췄다 이어가도 된다.** 따로 적어 두는 것이 없다 — 사전에 이미 있는 줄을 건너뛰면 그게 이어가기다
@MainActor
final class JamPrep: ObservableObject {

    // MARK: - 상태

    struct Plan: Equatable {
        /// 게임에서 긁어낸 글 (고유한 줄)
        var total: Int
        /// 그중 이미 번역돼 있는 것
        var already: Int
        /// 한 줄에 걸리는 시간(초). **이번에 실제로 잰 값**을 넣는다 — 못 쟀을 때만 1.2초(2026-11-30 실측)를 쓴다.
        /// 글 길이에 따라 세 배까지 달라진다: 짧은 글이 몰린 구간은 0.36초였다 (2026-12-03 기기)
        var pace: Double = Plan.usualPace
        var left: Int { max(0, total - already) }
        /// 남은 것을 다 하는 데 걸릴 시간(초)
        var seconds: Double { Double(left) * pace }

        static let usualPace = 1.2
    }

    /// **지금 어디까지 왔나** — 화면 셋(홈 카드·지금 카드·번역 화면)이 같은 숫자를 보게 한다.
    ///
    /// 전에는 "한 줄 수 = 사전에 든 줄 수" 였다. 그런데 사전에는 게임이 더는 찾지 않는 옛 줄도 남아 있어
    /// (글 찾는 곳을 바꾼 뒤 약 4천 줄) 진행률과 남은 시간이 실제보다 좋게 나왔다 —
    /// 57% · 2시간 24분으로 보였는데 실제는 33% 안팎이었다 (2026-12-03 기기).
    /// 그래서 **지금 찾은 글 가운데 끝난 것만** 세고, 남은 시간은 **이번에 실제로 돈 속도**로 낸다
    struct Progress: Equatable, Codable {
        /// 번역할 줄 전체 (이름만 있는 줄은 뺀 것)
        var total: Int
        /// 끝난 줄 — 전에 해 둔 것 + 이번에 지나간 것
        var made: Int
        /// 이번에 잰 한 줄 걸리는 시간(초). 아직 못 쟀으면 nil
        var pace: Double?

        var ratio: Double { total > 0 ? min(1, Double(made) / Double(total)) : 0 }
        var plan: Plan { Plan(total: total, already: min(made, total), pace: pace ?? Plan.usualPace) }

        private static func key(_ id: String) -> String { "bingsu.jamProgress." + id }

        /// 앱을 껐다 켜도 카드가 같은 숫자를 보게 적어 둔다 (작은 값이라 설정에 둔다)
        static func saved(_ id: String) -> Progress? {
            guard let d = UserDefaults.standard.data(forKey: key(id)) else { return nil }
            return try? JSONDecoder().decode(Progress.self, from: d)
        }

        func save(_ id: String) {
            if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Progress.key(id)) }
        }

        static func forget(_ id: String) { UserDefaults.standard.removeObject(forKey: key(id)) }

        /// 최근 줄들이 찍힌 시각으로 한 줄 걸리는 시간을 낸다. **쉬어 간 시간도 들어간다** —
        /// 기기가 뜨거워 쉬면 실제로 그만큼 늦어지므로 남은 시간도 그렇게 말해야 한다.
        /// 표본이 적으면 nil (첫 몇 줄로 몇 시간짜리 일을 재지 않는다)
        static func pace(from marks: [Date], window: Int = 150, atLeast: Int = 12) -> Double? {
            guard marks.count > atLeast, let last = marks.last else { return nil }
            let n = min(marks.count - 1, window)
            let span = last.timeIntervalSince(marks[marks.count - 1 - n])
            return span > 0 ? span / Double(n) : nil
        }
    }

    enum Stage: Equatable {
        case idle
        case counting
        /// 2단계 · 이야기 읽기 (LLM). 묶음 몇 개까지 읽었나
        case reading(done: Int, total: Int)
        case ready(Plan)
        case running(done: Int, left: Int)
        case stopped(done: Int, left: Int)
        case done(Int)
        case failed(String)

        var isRunning: Bool { if case .running = self { return true }; return false }

        /// **화면에 붙잡아 둬야 하는 동안인가.** 준비는 짧고(십수 초~몇 분), 끝나야 비로소
        /// "몇 시간 걸립니다"를 말할 수 있다. 중간에 나가면 물음이 사라진다
        /// (사용자 2026-12-02: 세기 중에 나가면 시작이 조용히 없어졌다)
        var isPreparing: Bool {
            switch self {
            case .counting, .reading: return true
            default: return false
            }
        }
    }

    @Published private(set) var stage: Stage = .idle
    /// 지금 번역하고 있는 글 — 진행 화면에 한 줄 보여 준다. 멈춰 있는 것처럼 보이지 않게 한다
    @Published private(set) var current: String = ""
    /// 지금 어디까지 왔나. 번역이 돌 때 줄마다 갱신된다
    @Published private(set) var progress: Progress?

    private let dishID: String
    private let game: URL
    private var task: Task<Void, Never>?
    private var background: NSObjectProtocol?
    private var foreground: NSObjectProtocol?

    private init(dish: Dish) {
        dishID = dish.id
        game = dish.location
    }

    // MARK: - 게임마다 하나

    private static var live: [String: JamPrep] = [:]

    /// 이 게임의 미리 번역. **화면을 떠나도 같은 것이 돌아간다**
    static func of(_ dish: Dish) -> JamPrep {
        if let p = live[dish.id] { return p }
        let p = JamPrep(dish: dish)
        live[dish.id] = p
        return p
    }

    /// 지금 돌고 있는 게임이 있나 (목록에 표시를 붙일 때 쓴다)
    static func running(_ id: String) -> Bool { live[id]?.stage.isRunning == true }

    // MARK: - 뜨거우면 쉬기

    /// 성능이 떨어지면 번역을 쉬게 할지. **기본 켬**, 번역 화면의 스위치로 끈다.
    /// 2026-12-02 기기 실측(아이폰 16, 레조넌스 12분): 번역을 같이 돌리면 끊김이 10회 → 30회,
    /// p95 가 22ms → 35ms, 발열이 '보통' → '심각' 이 됐다. 평균 FPS 는 2.4 밖에 안 떨어져
    /// 사용자는 체감하지 못했지만, 기기와 게임에 따라 다르므로 끌 수 있게 둔다
    static let restKey = "bingsu.jamRestWhenHot"
    static var restWhenHot: Bool {
        get { UserDefaults.standard.object(forKey: restKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: restKey) }
    }

    /// 쉬어야 하나. '위험'은 스위치와 상관없이 늘 쉰다 — 그때는 iOS 가 앱을 거두기 직전이다.
    /// 스위치가 켜져 있으면 '심각'에서도 쉰다 (위 측정이 멈춘 자리가 거기다)
    static var tooHot: Bool {
        switch ProcessInfo.processInfo.thermalState {
        case .critical: return true
        case .serious: return restWhenHot
        default: return false
        }
    }

    /// 지금 열 때문에 쉬고 있나 (화면에 알려 준다 — 안 그러면 멈춘 것처럼 보인다)
    static var resting: Bool { tooHot && live.values.contains { $0.stage.isRunning } }

    /// **만들지 않고** 들여다본다. 목록을 그릴 때 게임마다 객체를 만들면 안 된다
    static func peek(_ id: String) -> JamPrep? { live[id] }

    // MARK: - 세기

    /// 게임 파일을 읽어 몇 줄인지 센다. 번역은 아직 하지 않는다
    /// 번역 전 **준비**. 글 찾기 → 고유명사 → 이야기 읽기까지 하고 `.ready` 로 끝난다.
    /// 이 동안은 화면이 붙잡는다 — 끝나야 몇 줄이고 얼마나 걸리는지 말할 수 있다
    func count() {
        guard !stage.isRunning, !stage.isPreparing else { return }
        stage = .counting
        let id = dishID, folder = game
        task = Task { [weak self] in
            let counts = await Self.harvest(id, folder)
            // **원문 언어는 여기서 가린다.** 하면서 번역하던 고리가 가려 주던 일인데 그걸 걷어냈다.
            // 긁어 온 글 전체로 가리므로 한 줄씩 볼 때보다 훨씬 잘 맞는다
            Self.noteLanguages(id, counts)
            if Task.isCancelled { return }
            guard !counts.isEmpty else {
                await MainActor.run { self?.stage = .failed("이 게임에서 번역할 글을 찾지 못했어요.") }
                return
            }

            // 2단계 · 고유명사는 **구조에서** 꺼낸다 (공짜·정확).
            // 한 번 꺼냈으면 다시 안 꺼낸다 — 자료 파일 전부를 다시 푸는 일이라 몇 초가 든다
            let haveNouns = JamShelf.load(id).words.contains { $0.value.by == .auto }
            let structural = haveNouns
                ? [:] : await Task.detached(priority: .utility) { JamHarvest.nouns(folder) }.value
            if !structural.isEmpty {
                var got = 0
                JamShelf.update(id) { d in
                    var changed = false
                    for (w, kind) in structural where d.words[w] == nil {
                        if d.put(word: w, .init(t: w, kind: kind, canon: true, by: .auto, hits: counts[w])) {
                            got += 1; changed = true
                        }
                    }
                    return changed
                }
                NSLog("[Jam] 구조에서 고유명사 \(got)개")
            }
            if Task.isCancelled { return }

            // **이름만 있는 줄은 번역할 줄에서 뺀다** (2026-12-03).
            // 번역 파일의 열쇠를 읽기 시작하면서 포켓몬·기술·도구 이름 6천여 개가 "줄"로 들어왔다
            // (Xenoverse eX). 그대로 두면 이름을 문맥 없이 하나씩 번역기에 보내 두 시간을 쓰고,
            // 번역기가 짐작한 표기가 그대로 화면의 이름이 된다. 문장 속 이름은 지금처럼 번역기가 다룬다.
            // 거른 것을 다시 아껴 둔다 — 화면의 전체 줄 수와 `start` 가 같은 것을 보게
            let lines = Self.withoutNouns(counts, words: JamShelf.load(id).words)
            if lines.count != counts.count {
                NSLog("[Jam] 이름만 있는 줄 \(counts.count - lines.count)개는 번역하지 않아요 (남은 \(lines.count)줄)")
                JamHarvestCache.save(id, game: folder, lines)
            }

            // 화자와 말투를 미리 정해 둔다 — 게임을 켤 때 맵을 다시 읽지 않게 (맵 수백 개, 몇 초).
            // 결과는 아껴 두고 여기서는 쓰지 않는다. 번역 파일을 끼울 때 쓴다
            if JamToneStore.fits(source: JamShelf.load(id).src, target: JamTargets.current), JamMessages.folder(folder) != nil {
                _ = await Task.detached(priority: .utility) { JamToneStore.acts(id, game: folder) }.value
            }
            if Task.isCancelled { return }

            // 2단계 · 이야기 읽기(LLM). 줄거리가 없을 때 한 번만.
            // **엉뚱한 언어로 읽어 둔 줄거리는 버리고 다시 읽는다** — 읽을 거리를 빈도로만 골라
            // 남아 있던 이탈리아어를 읽은 적이 있다(2026-12-02 Xenoverse eX)
            // 원문 언어는 **게임 설정**이 들고 있다 (사용자가 직접 고른 값도 거기 있다)
            let src = await MainActor.run { DishPrefsStore.shared.prefs(for: id).jam?.src }
                ?? JamShelf.load(id).src
            let saved = JamShelf.load(id)
            let storyFits = saved.story.map { JamLang.sourceFor($0, gameSource: nil) == src } ?? false
            if !storyFits, case .ok = JamRead.ready {
                await MainActor.run { self?.stage = .reading(done: 0, total: 1) }
                // **번역할 언어만 읽힌다** — 남아 있는 다른 언어를 읽으면 줄거리가 엉뚱해진다
                NSLog("[Jam] 이야기 읽기: 원문 언어 \(src ?? "모름")")
                await JamRead.run(id: id, counts: lines, lang: src, known: Set(structural.keys)) { i, n in
                    self?.stage = .reading(done: i, total: n)
                }
            }
            if Task.isCancelled { return }

            let dict = JamShelf.load(id)
            // 원문으로 남긴 줄(다시 해 볼 것)은 "남은 줄" 로 센다 — 그래야 화면에서 이어서 돌릴 수 있다
            let already = lines.keys.filter { dict.lookup($0) != nil && !dict.keptSourceOnce($0) }.count
            await MainActor.run {
                guard self?.stage.isPreparing == true else { return }
                NSLog("[Jam] 셈: 전체 \(lines.count)줄 · 이미 \(already)줄 · 남은 \(lines.count - already)줄")
                // 잰 속도가 있으면 그것으로 말한다 (지난번에 돌린 적이 있는 게임)
                let pace = Progress.saved(id)?.pace
                let now = Progress(total: lines.count, made: already, pace: pace)
                now.save(id)
                self?.progress = now
                self?.stage = .ready(now.plan)
            }
        }
    }

    /// 준비를 그만둔다 (덮는 화면의 그만두기)
    func cancelPrepare() {
        guard stage.isPreparing else { return }
        task?.cancel()
        task = nil
        stage = .idle
    }

    /// 긁어 온 글로 원문 언어를 가려 설정에 적는다. 사용자가 직접 고른 값은 건드리지 않는다
    private static func noteLanguages(_ id: String, _ counts: JamHarvest.Counts) {
        let lines = Array(counts.keys)
        guard !lines.isEmpty else { return }
        let found = JamLang.dominant(lines)
        let present = JamLang.present(lines)
        Task { @MainActor in
            let now = DishPrefsStore.shared.prefs(for: id).jam ?? JamPrefs()
            guard now.srcChosen != true else { return }
            guard found != nil || present != nil else { return }
            DishPrefsStore.shared.update(id) {
                var j = $0.jam ?? JamPrefs()
                if let found { j.src = found }
                if let present { j.langs = present }
                $0.jam = j
            }
            // **사전에도 적는다.** 전에는 게임 설정에만 적어, 사전만 보는 쪽(2단계)이 늘 nil 을 봤다
            if let found { JamShelf.update(id) { $0.src = found; return true } }
            if let found { NSLog("[Jam] 원문 언어: \(found)") }
        }
    }

    /// 고유명사 사전에 있는 말과 **똑같은 줄**을 뺀다. 문장 안에 이름이 든 줄은 그대로 둔다
    static func withoutNouns(_ counts: JamHarvest.Counts, words: [String: JamDict.Word]) -> JamHarvest.Counts {
        guard !words.isEmpty else { return counts }
        return counts.filter { words[$0.key] == nil }
    }

    /// 엔진에 맞는 수확. 메인 바깥에서 돈다 — 맵이 수백 개인 게임이 있다.
    /// **한 번 긁은 것은 아껴 둔다** — 게임 파일이 그대로면 다시 긁지 않는다
    private static func harvest(_ id: String, _ folder: URL) async -> JamHarvest.Counts {
        if let kept = JamHarvestCache.load(id, game: folder) {
            NSLog("[Jam] 수확: 아껴 둔 것 \(kept.count)줄")
            return kept
        }
        let began = Date()
        let got = await Task.detached(priority: .utility) {
            let rgss = JamHarvest.rgss(folder)
            return rgss.isEmpty ? (engine: "웹", counts: JamHarvest.web(folder)) : (engine: "RGSS", counts: rgss)
        }.value
        NSLog("[Jam] 수확: \(got.engine) \(got.counts.count)줄 · \(Int(Date().timeIntervalSince(began) * 1000))ms")
        if !got.counts.isEmpty { JamHarvestCache.save(id, game: folder, got.counts) }
        return got.counts
    }

    // MARK: - 돌리기

    func start(target: String, source: String?, langs: [String]? = nil) {
        guard !stage.isRunning else { return }
        let id = dishID, folder = game
        stage = .running(done: 0, left: 0)
        watchBackground()
        task = Task { [weak self] in
            // 이름만 있는 줄은 뺀다 — 준비(`count`)를 거치지 않고 바로 이어서 할 때도 같은 것을 본다
            let harvested = await Self.harvest(id, folder)
            let counts = Self.withoutNouns(harvested, words: JamShelf.load(id).words)
            if counts.count != harvested.count {
                NSLog("[Jam] 이름만 있는 줄 \(harvested.count - counts.count)개는 번역하지 않아요 (남은 \(counts.count)줄)")
                JamHarvestCache.save(id, game: folder, counts)      // 화면의 전체 줄 수도 같은 것을 보게
            }
            // **자주 나오는 것부터.** 같은 횟수면 짧은 것부터 — 메뉴·이름이 먼저 들어가 화면이 빨리 바뀐다
            let order = counts.sorted { a, b in
                a.value != b.value ? a.value > b.value : a.key.count < b.key.count
            }.map(\.key)

            // 대리 이름이 이 도착 언어에서 **실제로 어떻게 나오는지** 한 번 배운다.
            // 짐작하면 조용히 틀린다 — `Emma` 를 `엠마` 로 적어 뒀다가 번역기가 `에마` 를 내놓아
            // 되돌리기가 통째로 실패했다(2026-12-02)
            let nmt = AppleNMT(from: source ?? "en", to: target)
            let forms = await JamCode.learn { try await nmt.translate($0) }
            NSLog("[Jam] 대리 이름 \(forms.count)개 배움")

            // **버린 줄도 적어 둔다.** 안 적으면 다음에 돌릴 때 같은 줄에 또 1.2초를 낸다 —
            // 8,487줄이면 2.8시간을 매번 다시 내는 셈이었다 (2026-12-02).
            // 번역기는 같은 입력에 같은 답을 주므로 다시 해도 결과는 같다.
            // `.auto` 로 적어 기계 번역(`.nmt`)과 구분하고, `c: 1` 이라 번역 목록 맨 위로 올라온다 —
            // 사람이 손봐야 할 줄이 바로 보인다
            // `again`: 이미 한 번 원문으로 남겼던 줄을 다시 해 봤는데도 안 된 것 — `c` 를 낮춰 또 하지 않는다
            func keepSource(_ line: String, _ isChunk: Bool, again: Bool = false) {
                let c = again ? 0.99 : 1
                JamShelf.update(id) { d in
                    isChunk ? d.put(chunk: line, .init(t: line.components(separatedBy: "\n"), by: .auto, c: c))
                            : d.put(line, .init(t: line, by: .auto, c: c))
                }
            }

            var dict = JamShelf.load(id)
            // 이름 자리를 잃어 원문으로 남긴 줄은 한 번 더 해 본다 — 화면에 영어 문장으로 남는 것이 이것이었다 (2026-12-04)
            let again = Set(order.filter { dict.keptSourceOnce($0) })
            if !again.isEmpty { NSLog("[Jam] 원문으로 남겼던 \(again.count)줄을 다시 해 봐요") }
            let todo = order.filter { dict.lookup($0) == nil || again.contains($0) }
            var done = 0
            var dropped = 0, nothing = 0, seen = 0, unsure = 0
            var journaled = JamJournal.rows(id)
            // 진행 — 지금 찾은 글 가운데 끝난 것만 센다. `base` 는 전에 해 둔 것
            let base = counts.count - todo.count
            var passed = 0
            var marks: [Date] = []
            NSLog("[Jam] 미리 번역 시작: 남은 \(todo.count)줄 (전체 \(order.count)줄)")
            JamTrail.trim(id)
            JamTrail.note(id, "시작 · 남은 \(todo.count)줄 · 전체 \(order.count)줄 · 발열 \(ProcessInfo.processInfo.thermalState.rawValue)")
            // 뜨거워서 쉰 것과 앱이 뒤에 있어 멈춘 것을 가른다
            var rested = false
            await MainActor.run { self?.stage = .running(done: 0, left: todo.count) }

            for line in todo {
                if Task.isCancelled { break }
                // **오래 멈췄다 왔으면 적어 둔다.** 줄 사이가 30초를 넘으면 번역기가 느린 것이 아니라
                // 앱이 뒤에 있었거나 화면이 꺼져 있던 것이다 (뜨거워서 쉰 것은 따로 적는다)
                if let last = marks.last {
                    let gap = Date().timeIntervalSince(last)
                    if gap >= 30, !rested { JamTrail.note(id, "멈췄다 옴 · \(Int(gap))초 · 지나간 \(passed)줄") }
                }
                rested = false
                // 줄을 시작할 때마다 시각을 찍는다. 번역하지 않고 지나가는 줄(이미 도착 언어 등)도 한 줄이다
                marks.append(Date())
                if marks.count > 200 { marks.removeFirst(marks.count - 200) }
                let here = Progress(total: counts.count, made: base + passed, pace: Progress.pace(from: marks))
                passed += 1
                if passed % 25 == 1 { here.save(id) }
                await MainActor.run { self?.progress = here }
                // 기기가 뜨거우면 쉬어 간다. 몇 시간 도는 일이라 열을 무시할 수 없다
                if Self.tooHot {
                    let began = Date()
                    JamTrail.note(id, "뜨거워 쉼 · 발열 \(ProcessInfo.processInfo.thermalState.rawValue) · 지나간 \(passed)줄")
                    while Self.tooHot, !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                    }
                    JamTrail.note(id, "식어서 다시 감 · \(Int(Date().timeIntervalSince(began)))초 쉼")
                    rested = true
                }
                // **따뜻해지기 시작하면 줄 사이에 틈을 준다.** 번역은 신경망 엔진을 쉬지 않고 돌려
                // 빈틈이 없다 — 한 줄이 끝나면 바로 다음 줄이다. '심각'까지 가서 멈추기 전에
                // 미리 늦춰 두면 열이 덜 쌓인다 (사용자 2026-12-02: "번역만 했는데 많이 뜨거워지네").
                // 한 줄 1.2초에 0.8초를 더하니 전체 시간은 1.7배가 된다 — 쉬기를 끄면 안 늦춘다
                if Self.restWhenHot, ProcessInfo.processInfo.thermalState == .fair {
                    try? await Task.sleep(nanoseconds: 800_000_000)
                }
                if Task.isCancelled { break }
                await MainActor.run { self?.current = line }

                guard let from = JamLang.sourceFor(line, gameSource: source, among: langs), from != target else { continue }

                // 번역기가 **못 다루는 기호만** 대리 이름으로 바꾼다 (`\n[1]`·`\PN`·`\v[5]`).
                // 색 기호와 문두 화자 태그는 그냥 둔다 — 번역기가 안쪽 말을 옮겨 준다(2026-12-02 실측).
                // 줄 맨 앞의 `\n[...]` 은 번역기가 먹어서 주어가 통째로 사라진다. 그게 이 치환의 이유다
                let coded = JamCode.strip(line)
                let chunk = coded.text.components(separatedBy: "\n")
                let outcome = await JamMill.run(chunk, dict: dict, using: AppleNMT(from: from, to: target),
                                                lang: from, target: target)
                // **검수가 미심쩍어해도 쓴다.** 버리면 1.2초를 내고 아무것도 안 남고,
                // 다음에 돌릴 때 또 낸다. 어색한 한국어가 영어 원문보다 낫다 (2026-12-02 결정)
                let usable: (out: [String], doubt: Double?)? = {
                    switch outcome {
                    case .ok(let out): return (out, nil)
                    case .unsure(let out, let why):
                        // **어느 검사가 거는지 봐야 한다.** 44줄이 전부 미심쩍음으로 나오면
                        // 그 표시로는 손볼 줄을 가릴 수 없다 (2026-12-02 기기)
                        if unsure < 30 || unsure % 50 == 0 {
                            NSLog("[Jam] 미심쩍음 — \(why) — \(line.prefix(50).replacingOccurrences(of: "\n", with: "⏎"))")
                        }
                        return (out, JamMill.doubt(why))
                    default: return nil
                    }
                }()
                if let usable {
                    var put = JamCode.checked(usable.out.joined(separator: "\n"), coded, forms: forms)
                    // **이름 자리를 잃었으면 다른 대리 이름으로 다시 해 본다.** 번역기는 이름에 따라 문장을 다르게 옮긴다 —
                    // 부르는 말(…, Emma!)을 통째로 지우기도 한다. 두 번까지만 (한 번에 1.2초)
                    if !put.missing.isEmpty, !coded.slots.isEmpty {
                        for skip in [3, 6] {
                            let recoded = JamCode.strip(line, skip: skip)
                            let retry = await JamMill.run(recoded.text.components(separatedBy: "\n"), dict: dict,
                                                          using: AppleNMT(from: from, to: target), lang: from, target: target)
                            let out: [String]
                            switch retry {
                            case .ok(let o): out = o
                            case .unsure(let o, _): out = o
                            default: continue
                            }
                            let p = JamCode.checked(out.joined(separator: "\n"), recoded, forms: forms)
                            if p.missing.isEmpty { put = p; break }
                        }
                    }
                    // **되돌릴 자리를 못 찾으면 그 줄은 버린다.** 틀린 이름이 박힌 매끄러운 문장보다
                    // 번역 안 된 원문이 낫다 — 적어도 사용자가 안 됐다는 것을 안다
                    if put.missing.isEmpty {
                        let joined = put.text
                        let c = usable.doubt
                        JamShelf.update(id) { d in
                            chunk.count > 1 ? d.put(chunk: line, .init(t: joined.components(separatedBy: "\n"), by: .nmt, c: c))
                                            : d.put(line, .init(t: joined, by: .nmt, c: c))
                        }
                        // **한 줄 끝나면 바로 디스크로.** 여기서 죽어도 이 줄까지는 남는다.
                        // (여러 줄 덩어리도 이어 붙인 꼴로 적는다 — 조회는 같은 결과를 준다)
                        JamJournal.append(id, line, joined)
                        journaled += 1
                        done += 1
                        if c != nil { unsure += 1 }
                    } else {
                        NSLog("[Jam] 되돌리지 못해 원문 유지 \(put.missing)")
                        keepSource(line, chunk.count > 1, again: again.contains(line))
                        dropped += 1
                    }
                } else if case .keepSource(let why) = outcome {
                    // **왜 버렸는지 원문과 함께 남긴다.** 안 남겨서 "번역이 도는데 0줄" 인 것을 한참 못 봤다
                    if dropped < 30 || dropped % 50 == 0 {
                        NSLog("[Jam] 원문 유지 — \(why) — \(line.prefix(60).replacingOccurrences(of: "\n", with: "⏎"))")
                    }
                    keepSource(line, chunk.count > 1, again: again.contains(line))
                    dropped += 1
                } else {
                    nothing += 1
                }
                // 기록이 쌓이면 **접는다**. 접기는 사전 전체를 다시 쓰는 일이라 드물게 해야 한다 —
                // 이걸 자주 하면 만 줄짜리 게임에서 수 MB 를 계속 다시 쓰게 된다
                if journaled >= JamJournal.foldAt {
                    journaled = 0
                    _ = JamShelf.flush(id)
                    dict = JamShelf.load(id)
                }
                seen += 1
                if (done > 0 && done % 20 == 0) || seen % 50 == 0 {
                    JamProgress.save(id, game: folder,
                                     JamState(stage: 3, done: done, total: todo.count, target: target))
                    // 메모리 기록. **웹 게임은 다른 프로세스(WebContent)라 이 숫자에 안 잡힌다** —
                    // 그쪽은 죽을 때 `[Bowl] web content process terminated` 로 드러난다(GlassBowl).
                    // 엔진 게임(RGSS)은 같은 프로세스라 여기 바로 더해져 보인다
                    let mb = Double(Thermometer.residentMemory()) / 1_048_576
                    let playing = await MainActor.run { BrassBowlEngine.shared.runningDishID }
                    // 폰 안에도 남긴다 — 맥에 연결돼 있지 않으면 위 로그는 어디에도 안 남는다
                    if seen % 50 == 0 {
                        let pace = Progress.pace(from: marks).map { String(format: "%.2f", $0) } ?? "-"
                        JamTrail.note(id, "지나간 \(passed)줄 · 남은 \(todo.count - passed)줄 · 한 줄 \(pace)초 · 발열 \(ProcessInfo.processInfo.thermalState.rawValue) · 메모리 \(Int(mb))MB\(playing != nil ? " · 게임 켜짐" : "")")
                    }
                    NSLog("[Jam] 번역 \(done)줄(미심쩍음 \(unsure)) · 지나간 \(seen)줄 · 버린 \(dropped)줄 · 건너뛴 \(nothing)줄 · 메모리 \(Int(mb))MB · 발열 \(ProcessInfo.processInfo.thermalState.rawValue)")
                    // 게임이 열려 있으면 그 게임의 측정 기록에도 남긴다. **USB 가 끊겨도 파일은 남는다** —
                    // 몇 시간짜리 일이라 콘솔 연결에만 의지할 수 없다. 줄마다 메모리·발열이 함께 적힌다
                    #if DEBUG
                    await MainActor.run { DiagLog.current?.write("jam \(done)줄") }
                    #endif
                }
                // **남은 줄은 지나간 줄로 센다.** 번역한 줄로만 세면 버린 줄·건너뛴 줄만큼 영영 안 줄어든다
                let d = done, remain = todo.count - passed
                await MainActor.run {
                    guard self?.stage.isRunning == true else { return }
                    self?.stage = .running(done: d, left: remain)
                }
            }
            _ = JamShelf.flush(id)
            let d = done, total = todo.count
            let last = Progress(total: counts.count, made: min(counts.count, base + passed), pace: Progress.pace(from: marks) ?? Progress.saved(id)?.pace)
            last.save(id)
            let remain = max(0, todo.count - passed)
            JamTrail.note(id, "\(Task.isCancelled ? "멈춤" : "끝") · 번역 \(d)줄 · 미심쩍음 \(unsure)줄 · 버린 \(dropped)줄 · 남은 \(remain)줄")
            NSLog("[Jam] 번역 \(Task.isCancelled ? "멈춤" : "끝") \(d)/\(total)줄 · 미심쩍음 \(unsure)줄 · 버린 \(dropped)줄 · 건너뛴 \(nothing)줄")
            await MainActor.run {
                self?.current = ""
                self?.progress = last
                if Task.isCancelled { self?.stage = .stopped(done: d, left: remain) }
                else { self?.stage = .done(d) }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        _ = JamShelf.flush(dishID)
    }

    /// 앱이 앞에서 물러날 때 바로 떨군다. **여기서 죽는 일이 가장 흔하다** —
    /// 홈으로 나갔다가 iOS 가 정리해 버리면 마지막 저장 뒤에 한 것이 다 날아간다
    private func watchBackground() {
        guard background == nil else { return }
        background = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [dishID] _ in
            _ = JamShelf.flush(dishID)
            MainActor.assumeIsolated { if JamPrep.running(dishID) { JamTrail.note(dishID, "앞에서 물러남 (다른 앱·화면 꺼짐·잠금)") } }
        }
        foreground = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [dishID] _ in
            MainActor.assumeIsolated { if JamPrep.running(dishID) { JamTrail.note(dishID, "앞으로 돌아옴") } }
        }
    }

    /// 다시 세어 본다 (멈춘 뒤 이어가려고 들어왔을 때)
    func again() {
        stage = .idle
        count()
    }
}

extension JamPrep.Plan {
    /// "약 2시간 50분" 처럼. **정직하게 적는다** — 몇 시간짜리 일이다
    var timeText: String {
        let s = Int(seconds.rounded())
        if s < 60 { return "1분이 안 걸려요" }
        if s < 3600 { return "약 \(s / 60)분" }
        let h = s / 3600, m = (s % 3600) / 60
        return m == 0 ? "약 \(h)시간" : "약 \(h)시간 \(m)분"
    }
}

/// 번역 진행 기록 — **폰 안에 남긴다** (`Application Support/Translate/<게임>.trail.log`).
///
/// 몇 시간짜리 일인데, 빙수 로그는 맥에 연결돼 있을 때만 볼 수 있다. 연결이 끊긴 70분 동안
/// 30분쯤 멈춰 있었는데 **언제·왜 멈췄는지 어디에도 남지 않았다** (2026-12-03 기기) —
/// 사전에도 번역한 시각은 적지 않는다. 그래서 작은 글 파일에 줄마다 시각을 붙여 적어 둔다.
/// `devicectl device copy from` 으로 당겨 본다. 게임 글은 적지 않는다(줄 수·시간·발열만)
enum JamTrail {

    static func url(_ id: String) -> URL {
        JamShelf.dir.appendingPathComponent(DishPrefsStore.safeName(id) + ".trail.log")
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    /// 한 줄 적는다. 못 적어도 번역은 계속 간다
    static func note(_ id: String, _ text: String) {
        let line = stamp.string(from: Date()) + " " + text + "\n"
        guard let data = line.data(using: .utf8) else { return }
        let u = url(id)
        if let h = try? FileHandle(forWritingTo: u) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? FileManager.default.createDirectory(at: JamShelf.dir, withIntermediateDirectories: true)
            try? data.write(to: u, options: .atomic)
        }
    }

    /// 너무 커지면 뒤쪽만 남긴다 (번역을 시작할 때 한 번)
    static func trim(_ id: String, over limit: Int = 300_000, keep: Int = 100_000) {
        let u = url(id)
        guard let d = try? Data(contentsOf: u), d.count > limit else { return }
        var tail = d.suffix(keep)
        if let nl = tail.firstIndex(of: 0x0A) { tail = tail[tail.index(after: nl)...] }   // 잘린 첫 줄은 버린다
        try? Data(tail).write(to: u, options: .atomic)
    }

    static func remove(_ id: String) { try? FileManager.default.removeItem(at: url(id)) }
}
