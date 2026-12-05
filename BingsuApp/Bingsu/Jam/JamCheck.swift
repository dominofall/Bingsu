import Foundation
import NaturalLanguage

/// 번역·어투·줄임의 결과를 받을지 버릴지 가리는 검수 (docs/translate/PLAN.md 4.7).
///
/// 실측에서 두 번 터진 자리라 규칙을 여기 한곳에 모았다:
/// - 제어 기호를 **정규식으로 비교하면 안 된다.** 자료의 `\n` 은 역슬래시 한 개인데
///   문자열 리터럴·JSON 을 지나며 escape 가 한 겹씩 붙어, 정규식이 두 겹을 찾다가 아무것도 못 잡았다
///   (`(스왑 스타일)\n` 머리말이 지워진 줄이 통과했다). 그래서 **문자 단위로 훑는다.**
/// - 길이·낱말만 보면 **뜻 변화를 못 잡는다**("치료해 드릴까요?" → "치료해 주세요." 가 전부 통과했다).
///   기계 검수는 모양만 본다는 것을 전제로 쓰고, 뜻은 역번역(`JamMill`)이 본다.
enum JamCheck {

    /// 무엇을 받는 검수인가. 허용하는 변화가 다르다
    enum Kind {
        /// 번역: 기호·숫자·보호 목록이 그대로여야 한다
        case translation
        /// 어투 맞추기: **종결어미만** 바뀌어야 한다 (4.3)
        case tone(polite: Bool)
        /// 칸에 맞게 줄여 쓰기: 짧아지는 것이 목적이라 길이 검사를 뒤집는다
        case shorten(maxChars: Int)
    }

    /// 버린 이유. 번역 목록 화면에 그대로 보여 준다
    struct Reject: Error, Equatable { let reason: String }

    // MARK: - 조각 세기

    /// 제어 기호를 문자 단위로 훑어 모은다. `\n` `\\` `\b` `\PN` `\c[1]` `\v[3]` `\wt[5]` 같은 것.
    /// 역슬래시가 글자로 들어 있는 자료(`\` + `n` 두 글자)와 진짜 개행을 **둘 다** 잡는다
    static func codes(_ s: String) -> [String] {
        var out: [String] = []
        var i = s.startIndex
        while i < s.endIndex {
            guard s[i] == "\\" else { i = s.index(after: i); continue }
            var j = s.index(after: i)
            guard j < s.endIndex else { out.append("\\"); break }
            if s[j] == "\\" {                       // `\\` 는 역슬래시 한 개를 뜻한다
                out.append("\\\\"); i = s.index(after: j); continue
            }
            var name = ""
            // **ASCII 글자만** 모은다 — 한글도 `isLetter` 라서, 그것까지 받으면
            // `\b말도 안 돼` 에서 이름이 "b말도" 가 된다 (자가 점검에서 걸렸다)
            while j < s.endIndex, s[j].isLetter, s[j].isASCII {    // `\n` `\PN` `\wt`
                name.append(s[j]); j = s.index(after: j)
            }
            if name.isEmpty {                        // `\` 뒤가 글자가 아니면 기호 하나로 센다
                out.append("\\" + String(s[j])); i = s.index(after: j); continue
            }
            var arg = ""
            if j < s.endIndex, s[j] == "[" {         // `[1]` 까지 묶는다 (안의 값은 보지 않는다)
                while j < s.endIndex, s[j] != "]" { arg.append(s[j]); j = s.index(after: j) }
                if j < s.endIndex { arg.append("]"); j = s.index(after: j) }
            }
            out.append("\\" + name + (arg.isEmpty ? "" : "[…]"))
            i = j
        }
        return out.sorted()
    }

    /// 줄 수: 진짜 개행과 글자로 든 `\n` 을 함께 센다
    static func breaks(_ s: String) -> Int {
        var n = s.filter(\.isNewline).count
        for c in codes(s) where c == "\\n" { n += 1 }
        return n
    }

    /// 글에 든 숫자 묶음. **아라비아 숫자만 센다** (`isNumber` 를 그대로 쓰면 안 된다).
    ///
    /// `Character.isNumber` 는 한자 숫자(`一`·`十`·`百`)에도 참이다. 그래서 도착 언어가 중국어·일본어면
    /// 원문에 숫자가 없어도 번역문의 `一下`·`一件事` 가 숫자로 잡혀 **멀쩡한 번역이 "숫자 바뀜" 으로 버려졌다**
    /// (중국어 24줄 중 7줄, 일본어 2줄). 게임이 숫자로 쓰는 것은 아라비아 숫자다
    static func isDigit(_ c: Character) -> Bool {
        guard let u = c.unicodeScalars.first, c.unicodeScalars.count == 1 else { return false }
        return (0x30...0x39).contains(u.value) || (0xFF10...0xFF19).contains(u.value)   // 0-9 와 전각 ０-９
    }

    /// 전각 숫자를 반각으로. **원문이 `５` 인데 번역이 `5` 면 같은 숫자다** —
    /// 그걸 가리지 않으면 일본 게임의 `好感度が５上がった！` 가 "숫자 바뀜" 으로 버려진다
    static func halfWidth(_ c: Character) -> Character {
        guard let u = c.unicodeScalars.first, (0xFF10...0xFF19).contains(u.value),
              let half = Unicode.Scalar(u.value - 0xFF10 + 0x30) else { return c }
        return Character(half)
    }

    static func digits(_ s: String) -> [String] {
        s.split(whereSeparator: { !isDigit($0) })
            .map { String($0.map(halfWidth)) }
            .filter { !$0.isEmpty }
    }

    static func isHangul(_ u: Unicode.Scalar) -> Bool { (0xAC00...0xD7A3).contains(u.value) }

    static func hangulCount(_ s: String) -> Int { s.unicodeScalars.filter(isHangul).count }

    /// 문장 종류. 어투를 바꿔도 **이것은 그대로여야 한다** — 의문이 평서가 되면 뜻이 뒤집힌다
    enum Mood: Equatable { case ask, bang, tell }

    /// 문장으로 쪼개고 종류만 남긴다. 한국어 대사는 마침표를 빼먹는 일이 많아, 끝 기호가 없으면 평서로 본다.
    /// **이어진 끝 기호(`...?`·`?!`)는 한 경계로 묶고 가장 센 것을 쓴다**(`?` > `!` > `.`) —
    /// 따로 세면 "하나요...?" 가 평서가 되어 "하나?" 와 종류가 다르다고 나온다(다시 판정에서 걸렸다)
    static func moods(_ s: String) -> [Mood] {
        // 전각 종결부호도 센다 — 도착 언어가 중국어·일본어면 `。？！` 를 쓴다
        func isEnd(_ c: Character) -> Bool {
            "?!.…？！。؟".contains(c)
        }
        func hasWord(_ t: String) -> Bool { t.contains { $0.isLetter || $0.isNumber } }

        var out: [Mood] = []
        var cur = ""
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            guard isEnd(ch) else { cur.append(ch); i = s.index(after: i); continue }
            var run = ""
            while i < s.endIndex, isEnd(s[i]) { run.append(s[i]); i = s.index(after: i) }
            if hasWord(cur) {
                // 종류도 전각까지 본다 — `？` 를 ASCII 로만 찾으면 중국어 의문문이 평서로 잡힌다
                let asked = run.contains { $0 == "?" || $0 == "？" || $0 == "؟" }
                let banged = run.contains { $0 == "!" || $0 == "！" }
                out.append(asked ? .ask : (banged ? .bang : .tell))
            }
            cur = ""
        }
        if hasWord(cur) { out.append(.tell) }
        return out
    }

    /// 내용어 어간: 한글 토막의 앞 두 글자 (조사·어미가 붙어 있어 뒤는 보지 않는다)
    static func stems(_ s: String) -> Set<String> {
        var out = Set<String>()
        for w in s.split(whereSeparator: { !($0.unicodeScalars.first.map(isHangul) ?? false) }) where w.count >= 2 {
            out.insert(String(w.prefix(2)))
        }
        return out
    }

    /// 종결부가 존댓말인가. 어투 검수에만 쓴다 — 가리지 못하면 nil
    static func polite(_ s: String) -> Bool? {
        let t = s.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n!?.…~\"'’”」』"))
        guard !t.isEmpty, t.unicodeScalars.contains(where: isHangul) else { return nil }
        for e in ["요", "니다", "세요", "습니다", "예요", "에요", "죠", "십니다"] where t.hasSuffix(e) { return true }
        for e in ["다", "야", "어", "아", "지", "네", "군", "니", "냐", "자", "래", "거든", "걸",
                  "까", "는데", "데", "구나", "더라", "잖아", "텐데", "려", "렴", "마", "게", "나", "줘", "봐", "해"]
        where t.hasSuffix(e) { return false }
        return nil
    }

    // MARK: - 검수

    /// 번역문이 도착 언어로 돼 있는가. 맞으면 nil.
    ///
    /// **글자가 또렷한 언어는 비율로** 본다(한국어·일본어·중국어·러시아어) — 싸고 확실하고,
    /// **반만 번역된 글**(절반이 영어로 남은 것)까지 잡는다. 판별기는 그걸 못 잡는다.
    ///
    /// **라틴 글자 언어는 판별기에게 묻는다**(영어·스페인어·이탈리아어·프랑스어·독일어·포르투갈어) —
    /// 글자가 같아 비율로는 가릴 수 없다. 재 보니 20자 이상 번역 554개 중 **97%** 를 도착 언어로 가렸고,
    /// 틀린 9개는 **전부 가까운 집안**이라 `siblings` 로 통과시킨다.
    /// 20자 미만은 판별이 흔들려 **검사하지 않는다** — 틀린 이유로 버리는 것이 더 나쁘다
    static func inTarget(_ s: String, _ target: String) -> Reject? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let want = JamTargets.find(target) else { return nil }   // 모르는 도착 언어는 검사하지 않는다

        if want.script.distinctive {
            let letters = t.unicodeScalars.filter { $0.properties.isAlphabetic }
            guard !letters.isEmpty else { return nil }
            let own = letters.filter(want.script.has).count
            if own * 3 < letters.count { return Reject(reason: "\(want.name)가 적다") }
            return nil
        }

        guard t.count >= 20 else { return nil }                        // 짧으면 판별을 믿지 않는다
        let pool = ([want.code] + want.siblings).map(NLLanguage.init(rawValue:))
            + JamLang.detectable.filter { !([want.code] + want.siblings).contains($0.rawValue) }
        let r = NLLanguageRecognizer()
        r.languageConstraints = pool
        r.processString(t)
        guard let top = r.languageHypotheses(withMaximum: 1).max(by: { $0.value < $1.value }),
              top.value >= 0.5 else { return nil }                     // 못 가리면 통과시킨다
        if top.key.rawValue == want.code || want.siblings.contains(top.key.rawValue) { return nil }
        return Reject(reason: "\(want.name)가 아니다(\(top.key.rawValue))")
    }

    /// 받으면 nil, 버리면 이유. `keep` 은 반드시 살아 있어야 하는 말(보호 목록·정한 표기)
    static func check(_ candidate: String, against draft: String, kind: Kind, keep: [String] = [],
                      target: String? = nil) -> Reject? {
        let c = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        if c.isEmpty { return Reject(reason: "빈 출력") }
        if c == draft.trimmingCharacters(in: .whitespacesAndNewlines) { return Reject(reason: "안 바뀜") }

        // 모양: 기호·숫자·줄 수는 어느 검수에서나 그대로여야 한다
        if codes(draft) != codes(c) { return Reject(reason: "제어 기호 바뀜") }
        // **숫자가 글자로 번역되는 것은 정상이다** — `生2つとウーロン茶1つで！` → "생맥주 두 잔과 우롱차 한 잔"
        // 처럼 한국어는 세는 수를 글자로 쓴다(실제 미연시 160줄에서 유일한 탈락이 이것이었다).
        // 그래서 **없어진 숫자는 넘기고, 원문에 없는 숫자가 생긴 것만** 버린다 (`레벨 5` → `레벨 8`)
        let had = Set(digits(draft))
        if let made = digits(c).first(where: { !had.contains($0) }) {
            return Reject(reason: "없던 숫자 \(made)")
        }
        if breaks(draft) != breaks(c) { return Reject(reason: "줄 수 바뀜") }
        for k in keep where draft.contains(k) && !c.contains(k) { return Reject(reason: "말이 사라짐: \(k)") }
        // 한글 비율은 **지켜야 할 말을 뺀 나머지**로 본다 — 원문을 남긴 이름(`Charmander`)이
        // 비율을 끌어내려 멀쩡한 번역이 걸리던 것(자가 점검에서 걸렸다)
        var rest = c
        for k in keep { rest = rest.replacingOccurrences(of: k, with: "") }
        // **번역문이 도착 언어로 돼 있는가.**
        //
        // 처음에는 한글 비율만 봤다. 그러면 도착 언어를 바꾸는 순간 **번역이 100% 버려진다** —
        // 576개(25개 도착 언어)에 걸어 보니 한국어 아닌 24개가 전부 이 검사에서 떨어졌다.
        // 그래서 도착 언어를 받아 둘로 갈라 본다.
        if let bad = inTarget(rest, target ?? JamTargets.current) { return bad }
        for mark in ["[앞 줄]", "[뒤 줄]", "[옮길 줄]", "[초안", "[원문"] where c.contains(mark) {
            return Reject(reason: "준 글이 섞여 들어왔다")      // 실측에서 자주 이랬다
        }

        switch kind {
        case .translation:
            // **길이 하한을 글자 수로 보면 안 된다**.
            // 도착 언어마다 기대 비율이 다르다 — 중국어 0.39 · 일본어 0.53 · 한국어 0.56 ·
            // 타이어 0.70 · 영어 0.98 · 독일어 1.18. 원래 규칙(`출력×2 < 원문`, 곧 비율 0.5)은
            // **한국어 멀쩡한 번역 31%를 버렸다**(대표 표본 500줄에서 155줄, 전부 제대로 된 번역이었다):
            //   `Hey! You're not going to cut the line! I was here first!` (56자)
            //   → `야! 줄을 서서 기다리지 마! 내가 먼저 왔잖아!` (27자, 0.48) ← 버려졌다
            //
            // 대신 **문장이 사라졌는지**를 본다 — 언어와 무관하고 토막난 번역의 실제 증상이다.
            // 재 보니 멀쩡한 번역을 버리는 비율 31% → 1%, 일부러 토막낸 번역은 61~99% 잡는다.
            // 토막을 놓치는 값보다 멀쩡한 번역을 버려 원문을 보여 주는 값이 크다
            if Double(c.count) / Double(max(1, draft.count)) < 0.15 {
                return Reject(reason: "너무 짧다 \(draft.count)→\(c.count)")
            }
            if c.count > draft.count * 3 {
                return Reject(reason: "너무 길다 \(draft.count)→\(c.count)")
            }
            let want = moods(draft).count, got = moods(c).count
            if got < want { return Reject(reason: "문장이 사라짐 \(want)→\(got)") }
        case .tone(let want):
            // **어투 맞추기는 한국어 종결어미 지식이다.** 규칙이 없는 도착 언어에서는 이 검사를 하지 않는다
            // (기능 자체도 그 언어에서는 켤 수 없다 — `JamTarget.tone`)
            guard JamTargets.find(target ?? JamTargets.current)?.tone != false else { return nil }
            // 어투 맞추기의 목표는 **자연스러움**이고, 자연스러워지려면 낱말이 바뀐다:
            //   "알겠습니다. 무엇이 필요하신가요?" → "알았어. 뭐가 필요한데?"
            // 그래서 낱말 보존을 보지 않는다(그걸 보면 바로 이 변화를 막는다, 사용자 2026-11-30).
            // 대신 **지켜야 할 것만** 본다 — 문장 수와 문장 종류다.
            guard let got = polite(c) else { return Reject(reason: "말투를 가릴 수 없다") }
            if got != want { return Reject(reason: "목표 말투 아님") }
            // 문장이 사라지면 정보가 사라진 것이다 ("알겠습니다." 를 날린 "뭐가 필요해?")
            let a = moods(draft), b = moods(c)
            if a.count != b.count { return Reject(reason: "문장 수 \(a.count)→\(b.count)") }
            // 의문이 평서가 되면 뜻이 뒤집힌다 ("치료해 드릴까요?" → "치료해 주세요.").
            // 다만 감탄 ↔ 평서는 말투 차이일 뿐이라 허용한다 ("포켓마트입니다!" → "포켓마트야") —
            // 거기까지 막으면 멀쩡한 어투 변환이 걸린다(다시 판정에서 걸렸다). **의문인지 아닌지만** 본다
            if zip(a, b).contains(where: { ($0 == .ask) != ($1 == .ask) }) {
                return Reject(reason: "문장 종류 바뀜")
            }
            // 반말이 되면 짧아지는 것이 정상이라 하한을 낮춘다. 터무니없는 쪽만 막는다
            if c.count * 2 < draft.count { return Reject(reason: "짧아짐 \(draft.count)→\(c.count)") }
            if c.count * 2 > draft.count * 3 { return Reject(reason: "길어짐 \(draft.count)→\(c.count)") }
        case .shorten(let maxChars):
            if c.count > maxChars { return Reject(reason: "아직 길다 \(c.count) > \(maxChars)") }
            if c.count * 3 < draft.count { return Reject(reason: "너무 줄였다 \(draft.count)→\(c.count)") }
            // 줄여 쓰기에서는 어간 비교가 안 맞는다 — 띄어쓰기를 붙여 줄이면("전기 자석 파동" → "전기자석파")
            // 어간이 하나로 뭉쳐 보존율이 떨어진다(자가 점검에서 걸렸다). 그래서 **글자가 원래 글에서 왔는지**를 본다
            let had = Set(draft.unicodeScalars.filter(isHangul).map(String.init))
            let got = c.unicodeScalars.filter(isHangul).map(String.init)
            if !got.isEmpty {
                let fromDraft = Double(got.filter(had.contains).count) / Double(got.count)
                if fromDraft < 0.8 { return Reject(reason: String(format: "없던 글자가 들어왔다 %.0f%%", (1 - fromDraft) * 100)) }
            }
        }
        return nil
    }

    /// 아예 번역하지 않을 글 (4.9). 거르는 것이 번역하는 것만큼 품질이다
    static func skip(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count <= 1 { return true }
        if !t.unicodeScalars.contains(where: { $0.properties.isAlphabetic }) { return true }   // 숫자·기호만
        if hangulCount(t) * 2 >= t.count { return true }                                       // 이미 한국어
        // 변수·파일 이름·경로 모양
        if t.contains("://") || t.contains("\\") && !t.contains(" ") { return true }
        if t.range(of: "^[A-Za-z0-9_.-]+\\.(png|jpg|ogg|wav|mp3|json|rb|txt|dat)$", options: [.regularExpression, .caseInsensitive]) != nil { return true }
        // 영문 약어만 (HP·PP·EXP)
        if t.range(of: "^[A-Z]{2,4}$", options: .regularExpression) != nil { return true }
        return false
    }
}
