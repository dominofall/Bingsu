import Foundation

/// 받침을 보고 조사를 고른다 (docs/translate/PIPELINE.md 5-B).
///
/// 왜 필요한가. 번역기는 **대리 이름**(`에메랄드`)을 보고 조사를 골랐는데,
/// 우리는 그 자리에 **진짜 말**(`천둥의 돌`)을 끼워 넣는다. 받침이 달라지면 조사가 틀린다.
/// `에메랄드를` 의 자리에 `천둥의 돌를` 이 들어가면 바로 눈에 띈다.
///
/// 한글 음절은 `(글자 - 0xAC00) % 28` 이 종성 코드다. 0 이면 받침 없음, 8 이면 `ㄹ`.
/// **`ㄹ` 은 따로 봐야 한다** — `으로`가 아니라 `로`를 쓴다(`칼로`, `물로`).
enum JamJosa {

    /// 조사 짝. 왼쪽이 받침 있을 때, 오른쪽이 받침 없을 때
    struct Pair {
        let withBatchim: String
        let without: String
        /// `ㄹ` 받침일 때만 다른 것 (`으로`/`로`). 없으면 `withBatchim` 을 쓴다
        let afterRieul: String?

        init(_ a: String, _ b: String, rieul: String? = nil) {
            withBatchim = a; without = b; afterRieul = rieul
        }
    }

    static let all: [Pair] = [
        Pair("은", "는"), Pair("이", "가"), Pair("을", "를"),
        Pair("과", "와"), Pair("으로", "로", rieul: "로"),
        Pair("아", "야"), Pair("이에요", "예요"), Pair("이란", "란"),
        Pair("이라", "라"), Pair("으며", "며", rieul: "며"),
    ]

    /// 종성 코드. 한글 음절이 아니면 nil (숫자·영문 뒤에는 손대지 않는다)
    static func jongseong(_ c: Character) -> Int? {
        guard let v = c.unicodeScalars.first?.value, c.unicodeScalars.count == 1,
              (0xAC00...0xD7A3).contains(v) else { return nil }
        return Int((v - 0xAC00) % 28)
    }

    /// 이 말 뒤에 붙일 조사
    static func pick(after word: String, _ p: Pair) -> String {
        guard let last = word.last, let j = jongseong(last) else { return p.withBatchim }
        if j == 0 { return p.without }
        if j == 8, let r = p.afterRieul { return r }
        return p.withBatchim
    }

    /// `말 + 조사` 를 만든다
    static func join(_ word: String, _ p: Pair) -> String { word + pick(after: word, p) }

    /// 글 안의 `찾을 말`을 `넣을 말`로 바꾸면서 **바로 뒤 조사를 고쳐 준다**
    static func replace(_ text: String, _ from: String, _ to: String) -> String {
        guard !from.isEmpty else { return text }
        var out = ""
        var rest = Substring(text)
        while let r = rest.range(of: from) {
            out += rest[rest.startIndex..<r.lowerBound]
            out += to
            var after = rest[r.upperBound...]
            // 바로 뒤에 조사가 붙어 있으면 새 말의 받침에 맞춰 다시 고른다
            if let p = all.first(where: { after.hasPrefix($0.withBatchim) || after.hasPrefix($0.without)
                                          || ($0.afterRieul.map { after.hasPrefix($0) } ?? false) }) {
                let got = [p.withBatchim, p.without, p.afterRieul].compactMap { $0 }
                    .filter { after.hasPrefix($0) }.max(by: { $0.count < $1.count }) ?? ""
                after = after.dropFirst(got.count)
                out += pick(after: to, p)
            }
            rest = after
        }
        out += rest
        return out
    }

    /// 이름을 플레이어가 적는 자리(`\n[1]`·`\PN`)처럼 **받침을 알 수 없을 때**.
    /// 게임이 흔히 쓰는 `은(는)` 꼴로 적는다
    static func both(_ p: Pair) -> String { "\(p.withBatchim)(\(p.without))" }
}
