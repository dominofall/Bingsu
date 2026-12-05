import Foundation

/// 번역기가 남긴 찌꺼기 치우기 (docs/translate/PLAN.md 3.3 후처리).
///
/// 왜 필요한가 — **스페인어로 번역하면 문장부호가 폭주한다**:
///
/// ```
/// \PN, I'm sure you need some rest too!
/// → \PN, ¡¡¡¡¡¡¡¡¡Estoy seguro de que también necesitas descansar un poco!
/// ```
///
/// 재 보니 같은 기호가 **최대 70번** 반복됐고, 다른 24개 도착 언어에는 한 줄도 없었다.
/// 원문 쪽은 `...`(3회)와 `!!`(2회)가 상한이라 **3회로 자르면 원문을 다치지 않는다.**
enum JamPolish {

    /// 반복을 몇 번까지 두는가. 원문에 `...` 이 흔하므로 3
    static let maxRun = 3

    /// 치울 기호. 글자·숫자는 건드리지 않는다 (`ㅋㅋㅋㅋ` 같은 것은 번역기가 내지 않는다)
    static let marks = Set("!?.…¡¿。？！、，")

    /// 같은 문장부호가 `maxRun` 번보다 길게 반복되면 잘라 낸다
    static func tidy(_ s: String) -> String {
        var out = "", run = 0
        var last: Character?
        for c in s {
            if marks.contains(c), c == last {
                if run >= maxRun { continue }        // 이미 maxRun 개를 넣었다
                run += 1
            } else {
                last = marks.contains(c) ? c : nil
                run = marks.contains(c) ? 1 : 0
            }
            out.append(c)
        }
        return out
    }

    /// 손댈 것이 있는가 (기록용 — 번역 목록 화면에 "치웠다"고 적을 때 쓴다)
    static func needsTidy(_ s: String) -> Bool { tidy(s) != s }

    // MARK: - 대화 괄호 지키기

    /// 원문이 `「」` 를 썼는데 번역이 `""` 로 바꿔 왔으면 되돌린다.
    ///
    /// 미연시에서 번역기가 흔히 바꾼다:
    /// `できるなら名前を「ハル」に変えたい。` → `할 수 있다면 이름을 "하루"로 바꾸고 싶다.`
    /// 게임 창에서 눈에 띄고, 원문이 쓴 기호를 지키는 것이 이 기능의 원칙이다.
    ///
    /// 따옴표가 짝이 안 맞으면 손대지 않는다 — 엉뚱한 자리에 괄호를 꽂는 것보다 낫다
    static func keepQuotes(_ translated: String, like source: String,
                           using pair: (open: Character, close: Character)?) -> String {
        guard let pair, source.contains(pair.open), !translated.contains(pair.open) else { return translated }
        let marks: Set<Character> = ["\"", "“", "”", "'"]
        let count = translated.filter { marks.contains($0) }.count
        guard count >= 2, count % 2 == 0 else { return translated }
        var out = "", open = true
        for c in translated {
            if marks.contains(c) {
                out.append(open ? pair.open : pair.close)
                open.toggle()
            } else {
                out.append(c)
            }
        }
        return out
    }

    // MARK: - 느낌표 숨기기 (스페인어 우회로)

    /// 문장 종결부호 — 문장 번호를 세는 기준
    static let enders = Set("?!.…？！。")

    /// `!` 를 `.` 로 바꿔 번역기에 보낸다. **원인은 `!` 다.**
    ///
    /// 스페인어 번역에서 `¡` 가 폭주하고 **뒤 내용까지 사라진다.** 원문의 `!` 개수와 또렷이 붙어 있다:
    ///
    /// | 원문의 `!` | 폭주한 줄 |
    /// |---|---|
    /// | 0개 | 50줄 중 **0 (0%)** |
    /// | 1개 | 71줄 중 12 (16%) |
    /// | 2개 | 24줄 중 9 (37%) |
    /// | 3개 이상 | 5줄 중 3 (**60%**) |
    ///
    /// `!` 를 `.` 로 바꿔 보내면 **16% → 2%** 로 내려간다(150줄). 돌려받은 뒤 제자리에 되돌린다.
    ///
    /// - 돌려주는 `bangs`: `!` 가 붙어 있던 **문장 번호**들 (0부터)
    static func hideBangs(_ s: String) -> (text: String, bangs: [Int]) {
        var out = "", bangs: [Int] = [], index = 0, hasWord = false
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            guard enders.contains(c) else {
                if c.isLetter || c.isNumber { hasWord = true }
                out.append(c)
                i = s.index(after: i)
                continue
            }
            var run = ""
            while i < s.endIndex, enders.contains(s[i]) { run.append(s[i]); i = s.index(after: i) }
            if hasWord {
                if run.contains(where: { $0 == "!" || $0 == "！" }) { bangs.append(index) }
                index += 1
                hasWord = false
            }
            // `!` 만 `.` 로 바꾼다 — `?` 와 `...` 는 그대로 둔다(그 둘은 폭주하지 않았다)
            out += run.map { ($0 == "!" || $0 == "！") ? "." : $0 }.map(String.init).joined()
        }
        return (out, bangs)
    }

    /// 번역문에서 `!` 를 제자리에 되돌린다. **문장 수가 어긋나면 손대지 않는다** —
    /// 엉뚱한 자리에 느낌표를 꽂는 것보다 마침표로 남는 것이 낫다
    ///
    /// - `opener`: 스페인어처럼 문장 앞에 `¡` 를 붙이는 언어면 그 글자
    static func showBangs(_ s: String, _ bangs: [Int], opener: Character? = nil) -> String {
        guard !bangs.isEmpty else { return s }
        // 먼저 문장을 센다 — 어긋나면 그대로 돌려준다
        var count = 0, hasWord = false, i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if enders.contains(c) {
                while i < s.endIndex, enders.contains(s[i]) { i = s.index(after: i) }
                if hasWord { count += 1; hasWord = false }
                continue
            }
            if c.isLetter || c.isNumber { hasWord = true }
            i = s.index(after: i)
        }
        if hasWord { count += 1 }
        guard let last = bangs.max(), last < count else { return s }

        // 문장마다 다시 훑어 해당 번호에 `!` 를 꽂는다
        let want = Set(bangs)
        var out = "", sentence = "", index = 0
        hasWord = false
        i = s.startIndex
        func flush(_ run: String) {
            var body = sentence
            if want.contains(index), let opener, let at = body.firstIndex(where: { !$0.isWhitespace }) {
                body.insert(opener, at: at)              // 문장 앞에 `¡`
            }
            out += body
            out += want.contains(index) ? run.map { $0 == "." ? "!" : $0 }.map(String.init).joined() : run
            sentence = ""
            index += 1
        }
        while i < s.endIndex {
            let c = s[i]
            guard enders.contains(c) else {
                if c.isLetter || c.isNumber { hasWord = true }
                sentence.append(c)
                i = s.index(after: i)
                continue
            }
            var run = ""
            while i < s.endIndex, enders.contains(s[i]) { run.append(s[i]); i = s.index(after: i) }
            if hasWord { flush(run); hasWord = false } else { sentence += run }
        }
        if hasWord { flush("") } else { out += sentence }
        return out
    }
}
