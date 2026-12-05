import Foundation

/// 언어별 다의어·관용구 사전 (docs/translate/PLAN.md 4.10).
///
/// 왜 필요한가 — 100줄을 사람이 읽어 판정했을 때 남은 깨짐 11줄 중
/// **7줄이 다의어와 관용구**였다. 번역기를 바꾸지 않고는 못 내려가는 바닥이라고 적었는데,
/// **원문을 고쳐 주면 내려간다** — 번역기가 틀리는 것은 번역 능력이 아니라 **원문의 모호함**이다.
///
/// ```
/// It's amazing to think I'm a cardinal now.   → 이제 내가 카디널이라고 …   (추기경)
/// Can't deposit the last Pokémon!             → 마지막 포켓몬을 입금할 …   (맡기다)
/// per fare del nascituro una fiera feroce     → 맹렬한 박람회로 …          (야수)
/// don't tell me this young boy is the Trainer → … 트레이너라고 말하지 마   (설마 …?!)
/// ```
///
/// ## 한국어를 끼워 넣지 않는다 — 같은 언어의 덜 모호한 말로 바꾼다
///
/// 전치환이 품질을 올린 유일한 조각이었지만 그것은 **고유명사**였다.
/// 문장 중간에 한국어 **절**을 끼워 넣으면 번역기가 문장 구조를 잃는다
/// (`They은 Temple 문을`·`Pretending이 Berry가 되려면` 이 같은 사고다).
/// 그래서 이 사전은 `deposit` → `store`, `don't tell me X` → `could it really be that X` 처럼
/// **원문 안에서** 바꾼다. 번역기는 평범한 문장을 평범하게 번역하면 된다.
///
/// ## 판단을 다 가져가지 않는다
///
/// `senses`·`idioms` 는 **게임에서 흔한 뜻**으로 적는다. 뜻이 갈려 함부로 정할 수 없는 낱말은
/// `ambiguous` 에 **뜻 보기만** 넣어 두고, 게임에 나오면 사용자에게 먼저 묻는다(4.5 이름 정하기).
/// "사전의 판단은 사람" 이라는 이 기능의 원칙을 그대로 지킨다.
struct JamSense: Codable, Equatable {
    static let format = 1

    /// 바꿈 규칙 하나
    struct Rule: Codable, Equatable {
        /// 바꿔 넣을 말. **같은 언어다** (한국어가 아니다)
        var to: String
        /// 왜 바꾸는가. 번역 목록 화면에서 사람에게 보여 준다
        var why: String?
        /// **뒤에 이 말이 오면 바꾸지 않는다.**
        ///
        /// `gym` → `gymnasium` 이 품질을 올리는데(헬스장 → 체육관), `Gym Leader` 는
        /// 이미 "체육관 관장" 으로 제대로 되고 있었고 바꾸면 "체육관 리더님" 으로 **나빠졌다**
        /// (13줄을 읽어 찾은 유일한 뒷걸음). 그래서 뒤따르는 말로 막는다
        var notBefore: [String]?
    }

    var v = JamSense.format
    /// 이 사전의 언어 ("en"·"it"·"ja" …)
    var lang: String
    /// 관용구 — 여러 낱말. 긴 것부터 먼저 본다
    var idioms: [String: Rule] = [:]
    /// 다의어 — 낱말 하나. 게임에서 흔한 뜻으로 바꾼다
    var senses: [String: Rule] = [:]
    /// 뜻이 갈려 정하지 않는 낱말 → 뜻 보기. 게임에 나오면 사용자에게 묻는다
    var ambiguous: [String: [String]] = [:]

    // MARK: - 적용

    /// 글에서 관용구·다의어를 덜 모호한 말로 바꾼다. 쓴 규칙의 **원문 쪽**을 함께 돌려준다
    ///
    /// 관용구를 먼저, 그 안에서도 긴 것부터 — `don't tell me` 가 `tell` 보다 먼저 걸려야 한다
    func rewrite(_ text: String) -> (text: String, used: [String]) {
        var out = text, used: [String] = []
        for (from, rule) in (idioms.sorted { $0.key.count > $1.key.count }
                             + senses.sorted { $0.key.count > $1.key.count }) {
            let (next, hit) = JamSense.replace(out, from, rule)
            if hit { out = next; used.append(from) }
        }
        return (out, used)
    }

    /// 이 글에 나오는 "뜻을 물어야 할 낱말"
    func toAsk(in text: String) -> [String] {
        ambiguous.keys.filter { JamSense.replace(text, $0, $0).1 }.sorted()
    }

    /// 낱말 경계를 지키는 바꿔 넣기. **정규식을 쓰지 않는다** —
    /// 역슬래시가 든 글에서 정규식이 두 번 터졌다
    ///
    /// 라틴 글자로 시작·끝나는 말은 **앞뒤가 글자가 아닐 때만** 바꾼다
    /// (`deposit` 이 `depositing` 을 건드리지 않게). 일본어·중국어처럼 낱말 경계가 없는 말은 그대로 찾는다
    ///
    /// **대소문자를 가리지 않고 찾고, 원문의 모양을 바꿔 넣는 말에 옮긴다.**
    /// RPG 대사는 외치는 줄이 많아 통째로 대문자인 줄이 흔한데(`I AM FEELING GIDDY SO SHOULD YOU`),
    /// 처음에는 똑같이 적힌 것만 찾아 **그 줄들이 전부 빠져나갔다**(재며 걸렸다)
    static func replace(_ text: String, _ from: String, _ rule: Rule) -> (String, Bool) {
        guard !from.isEmpty else { return (text, false) }
        let needsBoundary = (from.first?.isLetter == true && from.first?.isASCII == true)
            || (from.last?.isLetter == true && from.last?.isASCII == true)
        var out = "", hit = false, i = text.startIndex
        while i < text.endIndex,
              let r = text.range(of: from, options: [.caseInsensitive], range: i..<text.endIndex) {
            let beforeOK = !needsBoundary || r.lowerBound == text.startIndex
                || !isWordChar(text[text.index(before: r.lowerBound)])
            let afterOK = !needsBoundary || r.upperBound == text.endIndex || !isWordChar(text[r.upperBound])
            out += text[i..<r.lowerBound]
            if beforeOK, afterOK, !blocked(text, after: r.upperBound, by: rule.notBefore) {
                out += rule.to                 // **대소문자를 옮기지 않는다** — 아래 주석
                hit = true
            } else {
                out += text[r]
            }
            i = r.upperBound
        }
        out += text[i...]
        return (out, hit)
    }

    /// 간단히 쓰는 꼴 (자가 점검·찾기 전용)
    static func replace(_ text: String, _ from: String, _ to: String) -> (String, Bool) {
        replace(text, from, Rule(to: to))
    }

    /// 찾은 자리 뒤에 `notBefore` 의 말이 붙어 있는가 (공백·붙임표는 건너뛴다)
    static func blocked(_ text: String, after end: String.Index, by notBefore: [String]?) -> Bool {
        guard let notBefore, !notBefore.isEmpty else { return false }
        var j = end
        while j < text.endIndex, text[j] == " " || text[j] == "-" || text[j] == "\n" {
            j = text.index(after: j)
        }
        let rest = text[j...]
        return notBefore.contains { word in
            guard !word.isEmpty, rest.lowercased().hasPrefix(word.lowercased()) else { return false }
            let after = rest.index(rest.startIndex, offsetBy: word.count)
            return after == rest.endIndex || !isWordChar(rest[after])
        }
    }

    /// **대소문자를 옮기지 않는 까닭** (재며 걸렸다).
    ///
    /// 찾은 조각이 대문자면 바꿔 넣는 말도 대문자로 만드는 쪽을 먼저 짰는데, 그게 품질을 깎았다 —
    /// **대문자로 시작하는 영어는 번역기가 고유명사로 보고 음차한다.**
    ///
    /// ```
    /// my Gym → my Sports hall → "내 스포츠 홀"     ← 대소문자를 옮기면
    /// my Gym → my sports hall → "내 체육관"        ← 적힌 대로 넣으면
    /// ```
    ///
    /// 그래서 **사전에 적힌 꼴 그대로 넣는다.** 대문자로 외치는 줄(`THE GYM LEADER IS WAITING`)에
    /// 소문자를 끼워 넣어도 번역은 멀쩡했다 — 번역기는 대문자 여부로 뜻을 가리지 않는다.
    /// 찾을 때만 대소문자를 가리지 않는다(위 `replace`).
    static let caseIsNotCarried = true

    /// 낱말을 이루는 글자인가 (라틴 글자·숫자·아포스트로피)
    static func isWordChar(_ c: Character) -> Bool {
        (c.isLetter && c.isASCII) || c.isNumber || c == "'" || c == "’"
    }

    // MARK: - 선반 (앱 동봉)

    private static var cache: [String: JamSense?] = [:]
    private static let lock = NSLock()

    /// 앱에 동봉한 언어별 사전. `Resources/Translate/sense-<언어>.json`.
    /// 없으면 nil — 사전이 없는 언어도 번역은 그대로 된다
    static func bundled(_ lang: String) -> JamSense? {
        lock.lock()
        defer { lock.unlock() }
        if let got = cache[lang] { return got }
        var found: JamSense?
        if let dir = Bundle.main.url(forResource: "Translate", withExtension: nil),
           let data = try? Data(contentsOf: dir.appendingPathComponent("sense-\(lang).json")) {
            found = try? JSONDecoder().decode(JamSense.self, from: data)
            if found == nil { NSLog("[Jam] sense-\(lang).json 를 읽지 못했어요") }
        }
        cache[lang] = found
        return found
    }

    /// 테스트에서 캐시를 비운다
    static func forgetBundled() {
        lock.lock()
        cache = [:]
        lock.unlock()
    }
}
