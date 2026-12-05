import Foundation

/// 말더듬 표기 (docs/translate/PLAN.md 9장 6번).
///
/// 왜 필요한가 — 100줄을 사람이 읽어 보니 `gi-gi-girl`·`S-So`·`W-Wait` 같은
/// 겹친 머릿조각이 **번역기를 그대로 통과해 영어로 남았다**(넷 중 둘). 번역기에는 `gi-gi-girl` 이
/// 모르는 낱말이라 손대지 않고 넘긴다.
///
/// ```
/// 전: "Wh-What's a gi-gi-girl doin' here?!" → "뭐-뭐야, 지-지-걸이 여기서 뭐하고 있어?!"
/// 후: 떼고 번역 → "뭐야, 여자가 여기서 뭐하고 있어?!" → 다시 붙여 "뭐-뭐야, 여자가 …"
/// ```
///
/// **줄 가운데의 말더듬은 뜻만 살리고 더듬는 느낌은 잃는다**(`지-지-걸` → `여자`).
/// 번역하면 어순이 바뀌어 그 낱말이 어디로 갔는지 알 수 없으니, 다시 붙이는 것은 줄 맨 앞뿐이다.
/// 뜻이 깨지는 것보다 낫다는 판단이다.
enum JamStutter {

    /// 떼어 낸 말더듬 한 군데
    struct Mark: Equatable {
        /// 떼어 낸 조각 수 (`W-Wait` → 1, `gi-gi-girl` → 2)
        var repeats: Int
        /// 글 맨 앞이었는가. 맨 앞인 것만 다시 붙인다
        var atStart: Bool
    }

    /// 머릿조각 길이 상한. **2 로 둔다** — `well-known` 처럼 진짜 붙임표 낱말을 떼지 않으려고.
    /// 대신 `re-read` 류(앞조각이 뒷낱말의 머리와 같은 2글자)는 오탐으로 떼어진다.
    /// 그 경우에도 뜻은 그대로이고(`read`) 붙임표만 사라진다
    static let maxFragment = 2

    /// 낱말 하나에서 말더듬 머릿조각을 떼어 낸다. 말더듬이 아니면 `nil`
    ///
    /// 조건 — 붙임표로 갈린 조각이 둘 이상이고, 마지막 조각(낱말)이 두 글자 이상이며,
    /// 앞의 조각들이 모두 **글자만으로 된 2글자 이하이고 그 낱말의 머리와 같다**
    static func peel(_ token: String) -> (word: String, repeats: Int)? {
        let lead = String(token.prefix { !$0.isLetter })               // 앞에 붙은 기호는 그대로 둔다
        let rest = token.dropFirst(lead.count)
        let tail = String(String(rest.reversed()).prefix { !$0.isLetter }.reversed())
        let core = String(rest.dropLast(tail.count))
        guard core.contains("-") else { return nil }

        let segs = core.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard segs.count >= 2, let word = segs.last, word.count >= 2 else { return nil }
        let frags = segs.dropLast()
        let lower = word.lowercased()
        guard frags.allSatisfy({ f in
            !f.isEmpty && f.count <= maxFragment && f.count < word.count
                && f.allSatisfy(\.isLetter) && lower.hasPrefix(f.lowercased())
        }) else { return nil }

        return (lead + word + tail, frags.count)
    }

    /// 글에서 말더듬 머릿조각을 모두 떼어 낸다. 떼어 낸 자리를 `marks` 로 돌려준다
    static func strip(_ s: String) -> (text: String, marks: [Mark]) {
        var out = "", marks: [Mark] = [], token = "", words = 0
        func flush() {
            guard !token.isEmpty else { return }
            if let (word, n) = peel(token) {
                marks.append(Mark(repeats: n, atStart: words == 0))
                out += word
            } else {
                out += token
            }
            words += 1
            token = ""
        }
        for ch in s {
            if ch == " " || ch == "\n" || ch == "\t" { flush(); out.append(ch) } else { token.append(ch) }
        }
        flush()
        return (out, marks)
    }

    /// 번역된 글 맨 앞에 말더듬을 다시 붙인다. **첫 음절을 되풀이한다** (`뭐야` → `뭐-뭐야`)
    static func reattach(_ translated: String, _ m: Mark) -> String {
        guard m.repeats > 0, let first = translated.first, first.isLetter else { return translated }
        return String(repeating: "\(first)-", count: m.repeats) + translated
    }
}
