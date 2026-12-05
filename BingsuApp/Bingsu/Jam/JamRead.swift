import Foundation
import FoundationModels

/// 2단계 · 이야기 읽기 — **기기 안 LLM 을 쓰는 유일한 자리**(`docs/translate/PIPELINE.md` 2장).
///
/// **원문 상태로 읽는다. 한국어를 쓰지 않는다.** 요약과 고유명사만 뽑는다.
/// LLM 은 번역보다 요약에 강하고, 요약은 틀려도 번역을 직접 망가뜨리지 않는다 —
/// 3단계(NMT)가 바닥을 지키기 때문이다. 위험이 낮고 값이 큰 자리다.
///
/// 번역을 맡기지 않는 이유는 쟀기 때문이다: 제어기호를 8/8 부수고,
/// 폭력적인 대사 하나가 묶음 전체를 거부하게 만들었다.
///
/// 뽑은 고유명사는 **고유명사 사전**(`dict.words`)에 들어간다. 지금까지 그 화면을
/// 채우는 데가 하나도 없어서 늘 비어 있었다. 표기는 **지어내지 않는다**(`canon: true`) —
/// 틀린 표기를 넣느니 번역기에 맡기는 것이 낫고, 사람이 상위 50개만 정하면
/// 용어 적중이 46% → 96% 로 오른다.
enum JamRead {

    // MARK: - 쓸 수 있나

    enum Ready: Equatable {
        case ok
        case no(String)
    }

    static var ready: Ready {
        switch SystemLanguageModel(guardrails: .permissiveContentTransformations).availability {
        case .available: return .ok
        case .unavailable(.deviceNotEligible): return .no("이 기기는 애플 인텔리전스를 쓸 수 없어요")
        case .unavailable(.appleIntelligenceNotEnabled): return .no("설정에서 애플 인텔리전스를 켜 주세요")
        case .unavailable(.modelNotReady): return .no("애플 인텔리전스가 아직 준비 중이에요")
        case .unavailable(let why): return .no("애플 인텔리전스를 쓸 수 없어요 (\(why))")
        @unknown default: return .no("애플 인텔리전스를 쓸 수 없어요")
        }
    }

    // MARK: - 받아 올 꼴

    @Generable
    struct Found {
        @Guide(description: "What happens in these lines, in one or two sentences. Use the same language as the lines.")
        var summary: String
        @Guide(description: "Proper nouns: character names, place names, item names, move or skill names. Leave empty if none.")
        var nouns: [Noun]
    }

    @Generable
    struct Noun {
        @Guide(description: "The word exactly as it appears in the lines.")
        var word: String
        @Guide(description: "One of: person, place, item, move, group, other")
        var kind: String
    }

    /// LLM 이 내놓은 kind 를 앱 표기로. 모르면 nil — **지어내지 않는다**
    static func kindName(_ raw: String) -> String? {
        switch raw.lowercased().trimmingCharacters(in: .whitespaces) {
        case "person", "character", "people": return "인물"
        case "place", "location": return "지명"
        case "item", "object": return "도구"
        case "move", "skill", "ability": return "기술"
        case "group", "organization", "team": return "조직"
        default: return nil
        }
    }

    // MARK: - 읽을 거리 고르기

    /// 이야기가 들어 있을 만한 줄만. 메뉴말·한 낱말은 읽어 봐야 줄거리가 안 나온다
    static func isStory(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 25 else { return false }
        guard t.contains(" ") || t.count >= 40 else { return false }   // 띄어쓰기 없는 언어도 있다
        // 자리표가 반 넘게 차지하면 서식 문자열이다
        let bare = t.replacingOccurrences(of: "\\{[^}]*\\}|\\[[^\\]]*\\]|<[^>]*>",
                                          with: "", options: .regularExpression)
        return bare.count * 2 >= t.count
    }

    /// 많이 나온 것부터 — 자주 나오는 대사가 그 게임의 중심이다.
    ///
    /// **번역할 언어만 고른다.** 게임에 다른 언어 문자열이 남아 있으면 그쪽이 더 자주 나올 수 있다 —
    /// Xenoverse eX 는 영어 게임인데 이탈리아어 원본이 남아 있어, 줄거리가 통째로 이탈리아어로
    /// 나왔다(2026-12-02 기기). 번역 대상이 아닌 언어를 읽으면 줄거리도 이름도 쓸모가 없다
    static func sample(_ counts: JamHarvest.Counts, lang: String? = nil, max: Int = 120) -> [String] {
        counts.filter { pair in
            guard isStory(pair.key) else { return false }
            guard let lang else { return true }
            return JamLang.sourceFor(pair.key, gameSource: nil) == lang
        }
        .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        .prefix(max)
        .map(\.key)
    }

    /// 한 번에 넣을 묶음. **문맥 창이 4,096 토큰**이고 지시문과 꼴이 그 안에 같이 들어간다
    static func batches(_ lines: [String], chars: Int = 1200) -> [[String]] {
        var out: [[String]] = []
        var now: [String] = []
        var n = 0
        for l in lines {
            if n + l.count > chars, !now.isEmpty { out.append(now); now = []; n = 0 }
            now.append(l)
            n += l.count
        }
        if !now.isEmpty { out.append(now) }
        return out
    }

    // MARK: - 돌리기

    private static let instructions = """
    You are reading raw text lines pulled from a role-playing game. They are out of order \
    and may contain control codes like \\c[1] or {1}. Ignore the codes.

    Report what happens, and list the proper nouns you see.

    Rules:
    - Write the summary in the same language as the lines. Do not translate anything.
    - List a word as a proper noun only if you are confident. When unsure, leave the list empty.
    - Do not invent words that are not in the lines.
    """

    /// 묶음마다 **새 세션**으로 읽는다 (장면이 섞이지 않게).
    /// 돌려주는 값은 사전에 새로 넣은 고유명사 수
    @discardableResult
    static func run(id: String, counts: JamHarvest.Counts, lang: String? = nil, limit: Int = 12,
                    known: Set<String> = [],
                    onStep: @MainActor (Int, Int) -> Void = { _, _ in }) async -> Int {
        guard case .ok = ready else { return 0 }
        let groups = Array(batches(sample(counts, lang: lang)).prefix(limit))
        guard !groups.isEmpty else { return 0 }

        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        var opts = GenerationOptions(sampling: .greedy)
        opts.temperature = 0

        var stories: [String] = []
        var found: [String: String?] = [:]      // 낱말 → 갈래(모르면 nil)
        for (i, group) in groups.enumerated() {
            if Task.isCancelled { break }
            await MainActor.run { onStep(i + 1, groups.count) }
            let session = LanguageModelSession(model: model, instructions: instructions)
            do {
                let got = try await session.respond(to: group.joined(separator: "\n"),
                                                    generating: Found.self, options: opts)
                let f = got.content
                let s = f.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { stories.append(s) }
                for n in f.nouns {
                    let w = n.word.trimmingCharacters(in: .whitespacesAndNewlines)
                    // **지어낸 말은 버린다** — 준 줄에 없으면 쓰지 않는다
                    // 구조에서 이미 꺼낸 말은 LLM 것을 쓰지 않는다 — 구조가 더 정확하다
                    guard w.count >= 2, !known.contains(w),
                          group.contains(where: { $0.contains(w) }) else { continue }
                    if found[w] == nil { found[w] = kindName(n.kind) }
                }
            } catch {
                NSLog("[Jam] 이야기 읽기 \(i + 1)/\(groups.count) 실패 — \(error.localizedDescription)")
            }
        }

        var added = 0
        JamShelf.update(id) { d in
            var changed = false
            for (w, kind) in found where d.words[w] == nil {
                // 표기는 지어내지 않는다 — 원문 그대로 두고(`canon: true`) 사람이 정하게 한다
                if d.put(word: w, .init(t: w, kind: kind, canon: true, by: .llm, hits: counts[w])) {
                    added += 1
                    changed = true
                }
            }
            if !stories.isEmpty {
                d.story = String(stories.joined(separator: " ").prefix(1200))
                    .trimmingCharacters(in: .whitespaces)
                changed = true
            }
            return changed
        }
        _ = JamShelf.flush(id)
        NSLog("[Jam] 이야기 읽기 끝: 묶음 \(groups.count)개 · 고유명사 \(added)개 · 줄거리 \(stories.count)조각")
        return added
    }
}
