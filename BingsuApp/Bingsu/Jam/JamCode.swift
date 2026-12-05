import Foundation

/// 제어기호를 본문에서 **완전히 걷어낸다** (docs/translate/PIPELINE.md 1단계).
///
/// > **역슬래시 금지 원칙**: 번역기에도 LLM 에도 `\` 를 단 하나도 보여 주지 않는다.
///
/// 왜. 제어기호를 그대로 넣었더니 **모두 깨졌다**. 기호만 사라진 게 아니라
/// 화자 이름(`\c[1]Prof. Oak\c[0]`)과 주어(`\PN`)가 통째로 증발했다.
/// `@Generable` 의 JSON 디코딩에서 `\n[1]` 의 `\n` 이 **진짜 개행으로 바뀌는** 것도 겹쳤다.
///
/// 세 갈래로 나눈다.
/// 1. **문두 화자 태그 · 문미 타이밍 기호** — 본문에서 떼어 따로 들고 있다가 제자리에 붙인다
/// 2. **개체 치환 기호**(`\n[1]`·`\PN`·`\v[5]`) — **대리 이름**으로 바꾼다.
///    추상 태그(`<TAG0>`)가 아니라 진짜 이름을 쓰는 이유는 번역기가 이름은 잘 다루고
///    태그는 망가뜨리기 때문이다. 조사도 이름 기준으로 자연스럽게 붙는다
/// 3. **인라인 색 구간**(`\c[6]Thunder Stone\c[0]`) — 태그를 벗겨 평문으로 만들고
///    구간과 색 번호를 따로 적어 둔다
enum JamCode {

    /// 대리 이름.
    ///
    /// **번역 결과를 짐작하면 안 된다.** `Emma` 가 `엠마` 로 올 줄 알고 적어 두었더니
    /// 번역기는 `에마` 를 내놓았고, 되돌리기가 **조용히 실패했다**(실측 2026-12-02).
    /// 되돌려야 할 자리에 영어 이름 대신 `에마` 가 그대로 남았다.
    ///
    /// 그래서 **한 번 번역해 보고 그 결과를 쓴다**(`learn`). 도착 언어마다 다르므로 짐작할 수가 없다.
    struct Avatar {
        let en: String
        /// 짐작값. `learn` 이 실제 번역 결과로 덮어쓴다 — 못 배웠을 때만 쓰는 보루다
        let ko: String
    }

    /// **재서 고른 이름들**(2026-12-02, en→ko). 낱말만 던졌을 때와 문장 안에서의 번역이
    /// **같은 것만** 남겼다. 다른 것들은 되돌리기를 조용히 망가뜨린다:
    /// `Leo → 사자자리` · `Ivy → 담쟁이덩굴` · `Victor → 승자` · `Jonas → 요나`
    static let people: [Avatar] = [
        .init(en: "Emma", ko: "에마"), .init(en: "Oliver", ko: "올리버"),
        .init(en: "Sophie", ko: "소피"), .init(en: "Lucas", ko: "루카스"),
        .init(en: "Nora", ko: "노라"), .init(en: "Mia", ko: "미아"),
        .init(en: "Felix", ko: "펠릭스"), .init(en: "Clara", ko: "클라라"),
        .init(en: "Alice", ko: "앨리스"), .init(en: "Bella", ko: "벨라"),
    ]

    /// 사물은 더 까다롭다 — 우리말로 옮길 수 있는 보통명사는 **문장마다 다른 말이 나온다**
    /// (`lantern` 은 낱말로는 `랜턴`, 문장 안에서는 `등불`). 외래어로 굳은 것만 쓴다
    static let things: [Avatar] = [
        .init(en: "emerald", ko: "에메랄드"), .init(en: "violin", ko: "바이올린"),
        .init(en: "compass", ko: "나침반"), .init(en: "mirror", ko: "거울"),
    ]

    /// 떼어낸 조각 하나
    struct Slot {
        /// 평문에 들어간 대리 이름 (없으면 본문에서 아예 빠진 것)
        var token: String?
        /// 되돌릴 때 끼울 원래 글자
        var restore: String
        /// 대리 이름의 한국어 꼴 (번역된 글에서 이걸 찾는다)
        var ko: String?
        /// 뒤에 조사가 붙을 수 있는가 (사람·사물 이름)
        var takesJosa: Bool = false
        /// 플레이어가 적는 이름이라 **받침을 알 수 없다**
        var unknownBatchim: Bool = false
        /// 색 구간이면 여는 쪽·닫는 쪽. 안쪽 말만 갈아 끼운다.
        /// **정규식 치환으로 만들지 않는다** — 치환 템플릿에서 역슬래시가 먹힌다(실제로 겪었다)
        var wrap: (open: String, close: String)?
    }

    /// 걷어낸 결과
    struct Stripped {
        /// 역슬래시가 하나도 없는 본문
        var text: String
        /// 문두에서 떼어낸 것 (화자 태그 등). 번역하지 않고 그대로 되돌린다
        var lead: String = ""
        /// 문미에서 떼어낸 것 (타이밍 기호)
        var tail: String = ""
        var slots: [Slot] = []
    }

    // MARK: - 걷어내기

    /// 문미에 올 수 있는 타이밍 기호
    private static let tailMarks = ["\\.", "\\|", "\\!", "\\^", "\\$", "\\>", "\\<"]

    /// - Parameter colorAvatars: 색 구간 안쪽 말을 대리 이름으로 바꿀 것인가.
    ///   **기본은 끔.** 재 보니 용어집이 없을 때는 켜면 더 나쁘다(2026-12-02) —
    ///   `\c[3]5 Potions\c[0]` 을 대리 이름으로 바꾸면 되돌릴 때 **영어가 그대로 남는다**.
    ///   그냥 두면 번역기가 `5 포션` 으로 옮겨 준다. 2단계 용어집이 생기면 그때 켠다
    /// - Parameter speakerLead: 문두 화자 태그를 떼어낼 것인가.
    ///   **기본은 끔.** 떼어내면 번역이 안 된 채로 돌아온다 — 그냥 두면 번역기가
    ///   `\c[1]Prof. Oak\c[0]:` 를 `\c[1]옥 교수\c[0]:` 로 옮겨 준다(2026-12-02 실측).
    ///   역슬래시를 보여 주면 안 되는 LLM 길(4단계)에서만 켠다
    /// - `skip`: 대리 이름을 몇 개 건너뛰고 쓸지. 번역기가 어떤 이름은 문장에 따라 지우거나 바꿔 버려
    ///   되돌릴 자리를 잃는다 — 그때 **다른 이름으로 한 번 더** 해 보려고 있다 (2026-12-04)
    static func strip(_ raw: String, colorAvatars: Bool = false, speakerLead: Bool = false, skip: Int = 0) -> Stripped {
        var s = Stripped(text: raw)

        // ① 문두 화자 태그 — 번역기 길에서는 **떼어내지 않는다**(번역이 안 된 채로 돌아온다)
        if speakerLead, let r = speakerPrefix(s.text) {
            s.lead = String(s.text[s.text.startIndex..<r])
            s.text = String(s.text[r...])
        }

        // ② 문미 타이밍 기호 (여러 개가 붙어 올 수 있다: `\|\.`)
        var tail = ""
        var changed = true
        while changed {
            changed = false
            let t = s.text.trimmingCharacters(in: .whitespaces)
            for m in tailMarks where t.hasSuffix(m) {
                tail = m + tail
                s.text = String(t.dropLast(m.count))
                changed = true
                break
            }
            if !changed, let r = s.text.range(of: #"\\w?t?\[\d+\]$"#, options: .regularExpression),
               s.text[r].hasPrefix("\\w") {
                tail = String(s.text[r]) + tail
                s.text = String(s.text[s.text.startIndex..<r.lowerBound])
                changed = true
            }
        }
        s.tail = tail

        // ③ 색 구간 — 용어집이 있을 때만 대리 이름으로. 아니면 그대로 둔다(번역기가 옮겨 준다)
        if colorAvatars { s = colors(s) }
        // ④ 남은 개체 치환 기호
        s = entities(s, skip: skip)
        // ⑤ 그래도 남은 역슬래시 기호는 통째로 떼어낸다 — **본문에 `\` 가 남으면 안 된다**
        s = leftovers(s)

        s.text = s.text.trimmingCharacters(in: .whitespaces)
        return s
    }

    /// `\c[1]Prof. Oak\c[0]:` 처럼 문두에 선 화자 태그의 끝 자리
    private static func speakerPrefix(_ t: String) -> String.Index? {
        guard t.hasPrefix("\\c[") || t.hasPrefix("【") else { return nil }
        if t.hasPrefix("【"), let close = t.firstIndex(of: "】") {
            return t.index(after: close)
        }
        // `\c[..]...\c[0]:` 꼴에서 콜론까지
        guard let colon = t.firstIndex(of: ":") else { return nil }
        let head = t[t.startIndex...colon]
        guard head.contains("\\c[0]") else { return nil }
        var i = t.index(after: colon)
        while i < t.endIndex, t[i] == " " { i = t.index(after: i) }
        return i
    }

    private static func colors(_ input: Stripped) -> Stripped {
        var s = input
        let re = try! NSRegularExpression(pattern: #"\\[cC]\[(\d+)\](.*?)\\[cC]\[0\]"#)
        var pool = things.makeIterator()
        while true {
            let ns = s.text as NSString
            guard let m = re.firstMatch(in: s.text, range: NSRange(location: 0, length: ns.length)) else { break }
            let num = ns.substring(with: m.range(at: 1))
            let inner = ns.substring(with: m.range(at: 2))
            guard let a = pool.next() else { break }
            s.slots.append(.init(token: a.en, restore: "\\c[\(num)]\(inner)\\c[0]", ko: a.ko, takesJosa: true,
                                 wrap: (open: "\\c[\(num)]", close: "\\c[0]")))
            s.text = ns.replacingCharacters(in: m.range, with: a.en)
        }
        return s
    }

    private static func entities(_ input: Stripped, skip: Int = 0) -> Stripped {
        var s = input
        var pool = people.dropFirst(skip).makeIterator()
        // 사람: `\n[1]` `\N[1]` `\p[1]` `\P[1]` `\PN`
        let person = try! NSRegularExpression(pattern: #"\\(?:[nNpP]\[\d+\]|PN)"#)
        while true {
            let ns = s.text as NSString
            guard let m = person.firstMatch(in: s.text, range: NSRange(location: 0, length: ns.length)) else { break }
            let raw = ns.substring(with: m.range)
            guard let a = pool.next() else { break }
            s.slots.append(.init(token: a.en, restore: raw, ko: a.ko, takesJosa: true, unknownBatchim: true))
            s.text = ns.replacingCharacters(in: m.range, with: a.en)
        }
        // 숫자 변수 `\v[5]`, 화폐 `\G`
        let number = try! NSRegularExpression(pattern: #"\\[vV]\[\d+\]"#)
        var n = 7391
        while true {
            let ns = s.text as NSString
            guard let m = number.firstMatch(in: s.text, range: NSRange(location: 0, length: ns.length)) else { break }
            let raw = ns.substring(with: m.range)
            s.slots.append(.init(token: "\(n)", restore: raw, ko: "\(n)"))
            s.text = ns.replacingCharacters(in: m.range, with: "\(n)")
            n += 1071
        }
        return s
    }

    /// 아직 남은 `\...` 은 전부 떼어낸다.
    ///
    /// 색 기호(`\c[..]`)는 **남긴다** — 번역기가 보존하는 것을 쟀고(2026-12-02),
    /// 떼어내면 안쪽 말을 되돌릴 자리를 잃는다. 모르는 기호만 걷어낸다
    private static func leftovers(_ input: Stripped) -> Stripped {
        var s = input
        let re = try! NSRegularExpression(pattern: #"\\(?![cC]\[)[a-zA-Z]+(?:\[[^\]]*\])?"#)
        while true {
            let ns = s.text as NSString
            guard let m = re.firstMatch(in: s.text, range: NSRange(location: 0, length: ns.length)) else { break }
            let raw = ns.substring(with: m.range)
            s.slots.append(.init(token: nil, restore: raw))
            s.text = ns.replacingCharacters(in: m.range, with: "")
        }
        return s
    }

    // MARK: - 되돌리기

    /// 대리 이름이 **그 도착 언어에서 실제로 어떻게 나오는지** 한 번 배워 둔다.
    /// 번역기를 그대로 넘겨받는다 (앱·명령줄 어디서나 같은 코드를 쓰려고)
    /// 한 번 배우고 **문장 안에서도 같은 꼴인지 확인한다.**
    /// 낱말만 던진 번역은 엉뚱할 때가 있다(`Leo → 사자자리`). 문장에 넣어 그 꼴이
    /// 그대로 나오는 것만 믿는다 — 되돌리기는 **문장 안에서** 그 꼴을 찾기 때문이다.
    /// 확인에 쓰는 문장은 도착 언어를 가리지 않는다(들어 있는지만 본다)
    static func learn(_ translate: (String) async throws -> String) async -> [String: String] {
        var out: [String: String] = [:]
        for a in people + things {
            guard let bare = try? await translate(a.en) else { continue }
            let t = bare.trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: ".。!！?？"))
            guard !t.isEmpty else { continue }
            let carrier = (try? await translate("\(a.en) opened the door.")) ?? ""
            guard carrier.contains(t) else { continue }   // 문장에서 다른 꼴로 나오면 못 쓴다
            out[a.en] = t
        }
        return out
    }

    /// 번역된 글에 원래 기호를 도로 끼운다.
    /// - Parameters:
    ///   - terms: 대리 이름 → 진짜 말 (용어집이 정해 준다). 없으면 원래 기호를 돌려놓는다
    ///   - forms: 대리 이름 → **그 언어에서 실제로 나온 꼴** (`learn`). 없으면 짐작값을 쓴다
    static func restore(_ translated: String, _ s: Stripped,
                        terms: [String: String] = [:], forms: [String: String] = [:]) -> String {
        checked(translated, s, terms: terms, forms: forms).text
    }

    /// 되돌리면서 **못 찾은 대리 이름을 함께 알려 준다.**
    ///
    /// 이것이 없으면 조용히 틀린다. `\n[1]` 을 못 찾으면 플레이어 이름 자리에 `에마` 가 박히는데
    /// 문장은 멀쩡해 보인다(실측 2026-12-02). **못 찾은 것이 있으면 그 줄은 버리고 원문을 쓴다** —
    /// 틀린 이름이 박힌 매끄러운 문장보다 번역 안 된 원문이 낫다
    static func checked(_ translated: String, _ s: Stripped,
                        terms: [String: String] = [:], forms: [String: String] = [:])
        -> (text: String, missing: [String]) {
        var out = translated
        var missing: [String] = []
        for slot in s.slots {
            guard let ko = forms[slot.token ?? ""] ?? slot.ko else { continue }
            if !out.contains(ko) { missing.append(slot.token ?? slot.restore) }
            var put = slot.restore
            if let real = terms[slot.token ?? ""] {
                // 색 구간이면 색은 그대로 두고 **안쪽 말만** 갈아 끼운다
                put = slot.wrap.map { $0.open + real + $0.close } ?? real
            }
            if slot.unknownBatchim {
                // 플레이어가 적는 이름이라 받침을 모른다 → `은(는)` 꼴
                out = replaceUnknown(out, ko, put)
            } else if slot.takesJosa {
                out = JamJosa.replace(out, ko, put)
            } else {
                out = out.replacingOccurrences(of: ko, with: put)
            }
        }
        return (text: s.lead + out + s.tail, missing: missing)
    }

    /// 받침을 모르는 이름: 뒤 조사를 `은(는)` 꼴로 편다
    private static func replaceUnknown(_ text: String, _ ko: String, _ put: String) -> String {
        var out = ""
        var rest = Substring(text)
        while let r = rest.range(of: ko) {
            out += rest[rest.startIndex..<r.lowerBound] + put
            var after = rest[r.upperBound...]
            if let p = JamJosa.all.first(where: { after.hasPrefix($0.withBatchim) || after.hasPrefix($0.without) }) {
                let got = [p.withBatchim, p.without].filter { after.hasPrefix($0) }
                    .max(by: { $0.count < $1.count }) ?? ""
                after = after.dropFirst(got.count)
                out += JamJosa.both(p)
            }
            rest = after
        }
        return out + rest
    }
}
