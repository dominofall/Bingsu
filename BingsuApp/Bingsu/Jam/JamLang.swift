import Foundation
import NaturalLanguage
import Translation

/// 원문 언어 판별 (docs/translate/PLAN.md 4.9·6장).
///
/// 왜 필요한가 — 읽어 보니 **번역이 아예 안 된 줄**이 있었다(24줄 중 2줄).
/// 게임의 메시지 파일에 여러 언어가 섞여 있는데(Xenoverse 는 영어·이탈리아어가 함께 든다)
/// 번역기를 `en→ko` 하나로 돌리면 다른 언어 줄은 그대로 남는다.
///
/// 그리고 **이미 한국어인 게임은 번역하지 않아야 한다** — 한글 패치를 얹은 게임이 흔하고,
/// 그걸 다시 번역하면 사고다(6장).
enum JamLang {

    // MARK: - 후보 목록 (4.11)
    //
    // **손으로 적지 않고 물어서 만든다.** 애플이 언어를 더하면 따라가야 하고,
    // 기기마다 받아 둔 자료가 달라 코드에 박은 목록은 틀린다.
    // 아래 `measured` 는 **묻기 전에도 돌아가야 하므로** 둔 기본값이다 (맥에서 잰 것).
    //
    // 목록이 셋이고 **좁은 것이 이긴다**:
    //   1. `detectable`  — 자동 판별 후보. 게임 전체 훑기(`survey`)에 쓴다
    //   2. `present(_:)` — 이 게임에 실제로 든 언어. **줄마다 판별할 때** 쓴다
    //   3. `gameSource`  — 못 가릴 때 기대는 바탕 언어
    //
    // 넓히는 값이 싸다는 것을 쟀다 (표본 500줄·영어와 이탈리아어뿐인 게임):
    // 후보를 11개 → 25개로 넓혀도 **틀린 줄은 늘지 않고**(1 → 1) 못 가리는 줄만 2줄 늘었다.
    // 못 가리면 바탕 언어로 떨어지니 안전하다. 확신을 0.8·0.9 로 올리는 길은 **더 나빴다**
    // (못 가리는 줄 2 → 9 → 21, 맞는 줄만 줄었다).

    /// 자동 판별 후보. 2026-11-30 에 맥에서 잰 기본값이고 `refresh` 가 기기에 맞게 고친다.
    ///
    /// 조건 셋을 다 맞춘 것만 든다 — ① 번역기가 `그 언어 → 도착 언어` 를 한다
    /// ② `NLLanguageRecognizer` 가 그 언어를 안다 ③ 도착 언어 자신이 아니다.
    /// 말레이어(`ms`)는 번역기는 되지만 **판별기가 몰라서** 여기 없다 —
    /// 설정에서 직접 고르면 돌아간다(`gameSource` 길)
    static var detectable: [NLLanguage] {
        lock.lock(); defer { lock.unlock() }
        return _detectable
    }
    private static var _detectable: [NLLanguage] = measured
    private static let lock = NSLock()

    /// 잰 기본값 24개 + 도착 언어. 묻기 전에 쓰고, 묻기가 실패해도 이걸 쓴다
    static let measured: [NLLanguage] = [
        "ar", "da", "de", "en", "es", "fi", "fr", "he", "hi", "id", "it", "ja",
        "nb", "nl", "pl", "pt", "ru", "sv", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant",
        "ko",
    ].map(NLLanguage.init(rawValue:))

    /// 번역기가 도착 언어로 옮길 수 있는 언어 전부. **설정 화면의 언어 목록**이다.
    /// 판별기가 모르는 것도 들어간다 — 사용자가 직접 고르는 자리니까
    static var translatable: [String] {
        lock.lock(); defer { lock.unlock() }
        return _translatable
    }
    private static var _translatable: [String] = measured.map(\.rawValue).filter { $0 != "ko" }

    /// 판별기가 이 언어를 아는가. 제약으로 걸어 보고 돌아오는지로 가린다
    static func recognizerKnows(_ l: NLLanguage) -> Bool {
        let r = NLLanguageRecognizer()
        r.languageConstraints = [l]
        r.processString("test string for probing")
        return r.languageHypotheses(withMaximum: 1).keys.contains(l)
    }

    /// 두 프레임워크에 물어 후보 목록을 다시 만든다. 번역을 켤 때·설정 화면을 열 때 한 번 부른다.
    /// 느리므로(언어마다 한 번 묻는다) 결과를 들고 있는다
    /// 물어서 만들었는가. false 면 `measured` 기본값을 그대로 쓰고 있다 (시뮬레이터가 그렇다).
    /// **이 값을 보지 않고 개수만 보면 기본값을 기기 답으로 잘못 읽는다** — 실제로 한 번 그랬다
    private(set) static var asked = false

    @discardableResult
    static func refresh(target: String = "ko") async -> (detectable: Int, translatable: Int, asked: Bool) {
        let to = Locale.Language(identifier: target)
        let known = await LanguageAvailability().supportedLanguages
        // 지역 변종을 접는다 (`en-Latn-US`·`en-Latn-GB` 는 한 언어다).
        //
        // **접은 이름은 판별기가 아는 이름이어야 한다.** 맥에서는 `script` 가 비어 `en` 이 나왔는데
        // **실기기에서는 채워져 `en-Latn` 이 됐고**, 판별기가 그 이름을 몰라 후보가 **24개 → 3개**로
        // 줄었다(iPhone 16 에서 걸렸다 — 영어 게임을 아예 못 가리는 상태였다).
        // 그래서 `코드-글자` 를 판별기가 알 때만 쓰고(중국어 `zh-Hans`), 아니면 `코드`만 쓴다
        func fold(_ l: Locale.Language) -> String? {
            guard let code = l.languageCode?.identifier else { return nil }
            if let script = l.script?.identifier {
                let withScript = "\(code)-\(script)"
                if recognizerKnows(NLLanguage(rawValue: withScript)) { return withScript }
            }
            return code
        }
        var folded: [String: Locale.Language] = [:]
        for l in known {
            guard let code = fold(l) else { continue }
            if folded[code] == nil { folded[code] = l }
        }
        var canTranslate: [String] = [], canDetect: [NLLanguage] = []
        for (code, lang) in folded {
            guard code != target else { continue }
            if case .unsupported = await LanguageAvailability().status(from: lang, to: to) { continue }
            canTranslate.append(code)
            let nl = NLLanguage(rawValue: code)
            if recognizerKnows(nl) { canDetect.append(nl) }
        }
        // 하나도 못 쓰면 **기본값을 지킨다** (시뮬레이터는 전부 unsupported 다)
        guard !canDetect.isEmpty else { return (detectable.count, translatable.count, false) }
        canDetect.append(NLLanguage(rawValue: target))       // 이미 번역된 게임을 가리려면 도착 언어도 후보여야 한다
        lock.lock()
        _detectable = canDetect.sorted { $0.rawValue < $1.rawValue }
        _translatable = canTranslate.sorted()
        asked = true
        lock.unlock()
        NSLog("[Jam] 후보 \(detectable.count)개 · 번역 가능 \(translatable.count)개 (→ \(target))")
        return (detectable.count, translatable.count, true)
    }

    /// 한글 글자 비율. 이것만으로 "이미 한국어"를 먼저 가른다 (판별기보다 싸고 확실하다)
    static func hangulRatio(_ s: String) -> Double {
        let letters = s.unicodeScalars.filter { $0.properties.isAlphabetic }
        guard !letters.isEmpty else { return 0 }
        let han = letters.filter { (0xAC00...0xD7A3).contains($0.value) }.count
        return Double(han) / Double(letters.count)
    }

    /// 이 글이 이미 한국어인가. 절반을 넘으면 그렇게 본다
    static func isKorean(_ s: String) -> Bool { hangulRatio(s) >= 0.5 }

    /// 한 글의 언어. 못 가리면 nil.
    /// `minConfidence` 아래면 nil 로 둔다 — 틀린 언어로 번역하는 것보다 원문을 남기는 것이 낫다
    ///
    /// - `among`: **이 게임에 실제로 든 언어만** 후보로 둔다(`survey` 가 센다).
    ///   짧은 줄에서 값이 크다 — 이탈리아어 `Forza, \PN. Va' da Aster!` 가 후보를 열한 개 열어 두면
    ///   **포르투갈어로 확신 0.69** 를 받아 그대로 영어 번역기에 들어갔는데,
    ///   후보를 `en·it` 로 좁히면 **이탈리아어 1.00** 이 된다. 프랑스어로 찍히던
    ///   `Auto-Position All Sprites` 도 함께 잡힌다
    static func of(_ s: String, minConfidence: Double = 0.5, among: [String]? = nil) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.unicodeScalars.contains(where: { $0.properties.isAlphabetic }) else { return nil }
        if isKorean(t) { return "ko" }

        var pool = detectable
        if let among, !among.isEmpty {
            let narrowed = detectable.filter { among.contains($0.rawValue) }
            if !narrowed.isEmpty { pool = narrowed }
        }
        // 후보가 하나뿐이면 판별기를 부를 일이 없다 (확신 1.00 이 나올 수밖에 없다)
        if pool.count == 1 { return pool[0].rawValue == "ko" ? nil : pool[0].rawValue }

        let r = NLLanguageRecognizer()
        r.languageConstraints = pool
        r.processString(t)
        guard let top = r.languageHypotheses(withMaximum: 1).max(by: { $0.value < $1.value }),
              top.value >= minConfidence else { return nil }
        return top.key.rawValue
    }

    /// 게임에 든 언어를 센다. 한 줄씩 보면 짧은 줄에서 자주 틀리므로
    /// **긴 줄(30자 이상)만** 세고 한국어는 세지 않는다
    static func survey(_ lines: [String]) -> [String: Int] {
        var count: [String: Int] = [:]
        for l in lines where l.count >= 30 {
            guard let c = of(l), c != "ko" else { continue }
            count[c, default: 0] += 1
        }
        return count
    }

    /// 게임 전체의 원문 언어 하나. 가장 많이 나온 것
    static func dominant(_ lines: [String], minLines: Int = 5) -> String? {
        let count = survey(lines)
        guard count.values.reduce(0, +) >= minLines else { return nil }
        return count.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// 이 게임에 **실제로 든 언어들**. 줄마다 판별할 때 후보를 이것으로 좁힌다(`of(among:)`).
    ///
    /// 찌꺼기를 거른다 — 긴 줄에서도 판별이 틀리는 것이 몇 줄씩 섞이므로,
    /// 두 줄 미만이거나 전체의 `minShare` 미만인 언어는 버린다.
    /// 가장 많이 나온 것은 몫이 작아도 남긴다
    static func present(_ lines: [String], minLines: Int = 5, minShare: Double = 0.05) -> [String]? {
        let count = survey(lines)
        let total = count.values.reduce(0, +)
        guard total >= minLines else { return nil }
        let top = count.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        let kept = count.filter { $0.value >= 2 && Double($0.value) / Double(total) >= minShare }.keys
        return Set(kept).union([top].compactMap { $0 }).sorted()
    }

    /// 이 줄을 번역할 것인가, 그러면 어느 언어에서. nil = 번역하지 않는다
    /// - `gameSource`: 게임 전체의 원문 언어(설정에 적힌 것). 줄 판별이 흔들릴 때 기댈 바탕
    /// - `among`: 이 게임에 든 언어들(`present`). **섞인 게임에서 짧은 줄을 살리는 자리다**
    static func sourceFor(_ line: String, gameSource: String?, among: [String]? = nil) -> String? {
        if isKorean(line) { return nil }                      // 이미 한국어
        if let c = of(line, among: among) {
            if c == "ko" { return nil }
            return c                                          // 줄 판별이 확실하면 그것을 쓴다
        }
        return gameSource == "ko" ? nil : gameSource          // 못 가리면 게임 바탕 언어로
    }
}
