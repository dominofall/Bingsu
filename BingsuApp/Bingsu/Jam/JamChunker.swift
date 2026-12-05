import Foundation

/// 덩어리 단위 번역 (docs/translate/PLAN.md 4.1). **1순위다.**
///
/// RPG Maker 는 긴 대사를 명령 401 여러 줄로 쪼개 저장한다. 줄 단위로 번역하면 문장이 토막나 **뜻이 깨진다**.
/// 사람이 읽어 분류해 보니 이것이 **뜻이 깨지는 유일한 갈래**였다.
///
/// ```
/// 원문: "…but its entire flock" / "attacked me!"
/// 줄 단위: "…그들의 전체 무리가 있었다." / "나를 공격했어!"   ← 깨졌다
/// 덩어리: "…무리가 전부 나를 공격했어!"                      ← 이어 붙여 번역하고 다시 쪼갠다
/// ```
///
/// 그리고 줄 단위 번역은 **줄마다 말투가 따로 정해지는** 사고도 낸다
/// (한 사람 대사가 반말로 시작해 존댓말로 끝난다). 뿌리가 같아 함께 고쳐진다.
enum JamChunker {

    /// 이어 붙인 결과. 번역을 마치면 `split` 에 그대로 넘긴다
    struct Joined: Equatable {
        /// 번역기에 보낼 글 (문장이 온전하다)
        var text: String
        /// 줄마다 떼어 둔 머리 제어 기호 (`\b`·`\c[1]` 등). 되쪼갤 때 제자리에 붙인다
        var heads: [String]
        /// 원래 줄의 글자 수. 되쪼갤 때 폭을 맞추는 데 쓴다
        var widths: [Int]
        /// 줄을 잇는 데 쓴 이음새. `" "` = 문장이 이어진 자리, `"\n"` = 문장 경계
        var seams: [String]
    }

    /// 줄 머리의 제어 기호를 떼어 낸다 (`\b말도 안 돼` → `("\b", "말도 안 돼")`)
    static func takeHead(_ line: String) -> (head: String, body: String) {
        var head = "", rest = Substring(line)
        while rest.first == "\\" {
            var j = rest.index(after: rest.startIndex)
            var name = ""
            while j < rest.endIndex, rest[j].isLetter, rest[j].isASCII { name.append(rest[j]); j = rest.index(after: j) }
            guard !name.isEmpty else { break }
            if j < rest.endIndex, rest[j] == "[" {
                while j < rest.endIndex, rest[j] != "]" { j = rest.index(after: j) }
                if j < rest.endIndex { j = rest.index(after: j) }
            }
            head += String(rest[rest.startIndex..<j])
            rest = rest[j...]
        }
        return (head, String(rest))
    }

    /// 이 줄 끝에서 문장이 끝났는가. 끝나지 않았으면 다음 줄과 이어 붙여야 한다
    static func endsSentence(_ body: String) -> Bool {
        let t = body.trimmingCharacters(in: .whitespaces)
        guard let last = t.last else { return true }       // 빈 줄은 경계로 본다
        return "?!.…:;\"'’”」』".contains(last)
    }

    /// 줄 배열을 한 덩어리로 잇는다. 문장이 이어진 자리는 공백으로, 끝난 자리는 줄바꿈으로
    static func join(_ lines: [String]) -> Joined {
        var heads: [String] = [], bodies: [String] = [], widths: [Int] = []
        for l in lines {
            let (h, b) = takeHead(l)
            heads.append(h); bodies.append(b); widths.append(l.count)
        }
        var text = "", seams: [String] = []
        for (i, b) in bodies.enumerated() {
            if i > 0 {
                let seam = endsSentence(bodies[i - 1]) ? "\n" : " "
                seams.append(seam)
                text += seam
            }
            text += b
        }
        return Joined(text: text, heads: heads, widths: widths, seams: seams)
    }

    /// 번역문을 원래 줄 수·폭에 맞춰 어절 단위로 다시 쪼갠다.
    /// 줄 수를 넘기지 않는다 — 남으면 마지막 줄에 몰아넣는다(칸 넘침은 5.6 이 다룬다).
    static func split(_ translated: String, like j: Joined) -> [String] {
        let want = j.heads.count
        guard want > 1 else {
            return [j.heads.first.map { $0 + translated } ?? translated]
        }
        // 번역기가 줄바꿈을 지켰으면 그 경계를 믿는다.
        // **빈 조각은 먼저 버린다** — 번역기가 `\n` 을 `\n\n` 으로 늘려 내보내면
        // 조각 수가 우연히 맞아떨어져 가운데가 빈 줄로 남는다(실제 번역기에서 그렇게 나왔다)
        let byBreak = translated.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        var parts: [String]
        if byBreak.count == want {
            parts = byBreak
        } else {
            // 어절로 쪼개 폭에 맞춰 채운다. 목표 폭은 원래 줄 길이에 비례.
            // **줄바꿈도 어절 구분자로 센다** — 공백만 구분자로 두면 "혼자였어...\n이번은" 이 한 어절이 되어
            // 분배가 틀어지고 중간 줄이 비어 버린다(실제 번역기로 돌려 보니 3줄 입력에서 터졌다)
            let words = translated
                .split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
                .map(String.init)
            let total = max(1, j.widths.reduce(0, +))
            let flat = translated.replacingOccurrences(of: "\n", with: " ")
            let budget = j.widths.map { max(1, flat.count * $0 / total) }
            parts = Array(repeating: "", count: want)
            var at = 0
            for w in words {
                if at < want - 1, !parts[at].isEmpty, parts[at].count + 1 + w.count > budget[at] { at += 1 }
                parts[at] += parts[at].isEmpty ? w : " " + w
            }
        }
        while parts.count < want { parts.append("") }
        if parts.count > want {                       // 넘치면 마지막 줄에 몰아넣는다
            let tail = parts[(want - 1)...].joined(separator: " ")
            parts = Array(parts[..<(want - 1)]) + [tail]
        }
        return (0..<want).map { j.heads[$0] + parts[$0] }
    }

    // MARK: - 가리기 (3.3 ②·④)

    /// 번역기에 보낼 준비가 끝난 것. `text` 를 번역해 `restore` 에 그대로 넘긴다
    struct Prepared {
        /// 번역기에 보낼 글 — 머리 기호를 떼고, 이어 붙이고, 가리고, 치환한 결과
        var text: String
        var joined: Joined
        /// 자리표 → 원래 말
        var back: [String: String]
        /// 글 맨 앞에서 떼어 낸 말더듬. 번역이 끝나면 다시 붙인다 (`JamStutter`)
        var stutter: JamStutter.Mark?
    }

    /// 자리표 모양. **`[[0]]` 꼴로 쓴다** (여러 모양을 재서 정했다).
    /// NMT 는 모양을 가리지 않아 거의 다 통과하므로 기준은 통과율이 아니라 셋이었다:
    /// 영문 낱말 꼴은 번역되고(`NAME0` → "이름0"), 게임 글에 나오는 꼴(`\v[#]`·`\px[#]`·`{#}`)은 게임 기호와 구별되지 않고,
    /// 낯선 글자(`⟦#⟧`·`__#__`)는 번역기가 그 문장을 통째로 포기하게 만든다.
    static func placeholder(_ n: Int) -> String { "[[\(n)]]" }

    /// 게임이 읽는 `[old]` 꼴 표시를 찾는다. **정규식을 쓰지 않는다**(역슬래시 글에서 두 번 터졌다).
    ///
    /// 왜 지켜야 하는가 — 번역기가 **이걸 번역해 버린다**(예:
    /// 한국어도 `[old]` → `[오래된]`, 독일어 `[alt]`, 일본어 `[旧]`). 사람이 만든 한글 패치는
    /// 3,793개 중 **3,792개를 그대로 두었다** — 게임이 읽는 표시라 번역하면 안 되는 것이다.
    ///
    /// 조건: `[` 로 열고 `]` 로 닫히며, **속이 ASCII 글자로 시작**하고(태그 이름) 줄바꿈이 없고 64자 이하.
    /// 자리표 `[[0]]` 는 속이 `[` 라 걸리지 않고, `[한글]`(사람이 읽는 글)도 걸리지 않는다.
    ///
    /// **속에 무엇이 들었는지는 보지 않는다** — 비주얼 노벨 태그는 속성과 따옴표를 끌고 온다
    /// (`[ruby text="きみ"]`·`[font color="red"]`). 처음에는 속을 ASCII 로만 제한했는데,
    /// 그러면 **루비(후리가나) 안이 번역돼 버렸다**(`[ruby text="きみ"]` → `[ruby text="너"]`).
    /// 게임이 읽는 값이라 번역하면 루비가 깨진다
    static func marks(_ s: String) -> [String] {
        var out: [String] = [], i = s.startIndex
        while i < s.endIndex {
            guard s[i] == "[" else { i = s.index(after: i); continue }
            var j = s.index(after: i), body = "", ok = true
            while j < s.endIndex, s[j] != "]" {
                if s[j] == "\n" || s[j] == "[" { ok = false; break }      // 줄을 넘지 않는다, 자리표가 아니다
                body.append(s[j])
                j = s.index(after: j)
            }
            if ok, j < s.endIndex, s[j] == "]", !body.isEmpty, body.count <= 64,
               body.first?.isLetter == true, body.first?.isASCII == true {
                out.append("[\(body)]")
                i = s.index(after: j)
            } else {
                i = s.index(after: i)
            }
        }
        return out
    }

    /// 줄들을 번역기에 보낼 꼴로 만든다.
    /// - `keep`: **표기를 정하지 않아 원문을 남길 말** (본가 이름 등) → 자리표로 가린다
    /// - `swap`: **표기를 정한 말** → 원문에 미리 바꿔 넣는다. 치환은 번역 전·원문에 해야 듣는다(실측)
    static func prepare(_ lines: [String], keep: [String] = [], swap: [String: String] = [:]) -> Prepared {
        let j = join(lines)
        var text = j.text
        var back: [String: String] = [:]

        // 가리기를 먼저 — 그래야 치환이 자리표 안을 건드리지 않는다. 긴 말부터(짧은 이름이 긴 이름을 먹지 않게).
        // **게임이 읽는 `[old]` 표시는 늘 가린다** — 사용자가 적지 않아도
        var n = 0
        for mark in Set(marks(text)).sorted(by: { $0.count > $1.count }) {
            let ph = placeholder(n)
            text = text.replacingOccurrences(of: mark, with: ph)
            back[ph] = mark
            n += 1
        }
        for word in keep.sorted(by: { $0.count > $1.count }) where !word.isEmpty && text.contains(word) {
            let ph = placeholder(n)
            text = text.replacingOccurrences(of: word, with: ph)
            back[ph] = word
            n += 1
        }
        for k in swap.keys.sorted(by: { $0.count > $1.count }) where text.contains(k) {
            text = text.replacingOccurrences(of: k, with: swap[k]!)
        }

        // 말더듬 떼기는 **맨 뒤에** — 자리표(`[[0]]`)와 치환해 넣은 표기를 건드리지 않는다.
        // 자리표에는 글자도 붙임표도 없어 `JamStutter` 가 지나친다
        let (plain, marks) = JamStutter.strip(text)
        return Prepared(text: plain, joined: j, back: back, stutter: marks.first { $0.atStart })
    }

    /// 자리표를 원래 말로 되돌리고 **쪼개지 않은 한 덩어리**로 돌려준다.
    /// 창 폭을 알 때는 이쪽을 받아 `JamWrap` 으로 다시 나눈다(5.6).
    /// 첫 줄의 머리 기호는 맨 앞에 붙여 둔다
    static func restoreWhole(_ translated: String, _ p: Prepared) -> String {
        var text = translated
        for ph in p.back.keys.sorted(by: { $0.count > $1.count || ($0.count == $1.count && $0 > $1) }) {
            text = text.replacingOccurrences(of: ph, with: p.back[ph]!)
        }
        if let m = p.stutter { text = JamStutter.reattach(text, m) }
        return (p.joined.heads.first ?? "") + text
    }

    /// 자리표를 원래 말로 되돌리고 원래 줄 수로 다시 쪼갠다.
    /// **어순이 바뀌어 자리표 순서가 뒤바뀌어도 괜찮다** — 번호가 붙어 있으니 제 말로 돌아간다(실측).
    static func restore(_ translated: String, _ p: Prepared) -> [String] {
        var text = translated
        // 번호가 긴 자리표부터 — `[[1]]` 이 `[[11]]` 을 먹지 않게
        for ph in p.back.keys.sorted(by: { $0.count > $1.count || ($0.count == $1.count && $0 > $1) }) {
            text = text.replacingOccurrences(of: ph, with: p.back[ph]!)
        }
        var lines = split(text, like: p.joined)
        // 떼어 둔 말더듬을 첫 줄 머리 기호 **뒤에** 다시 붙인다
        if let m = p.stutter,
           let at = lines.indices.first(where: { !takeHead(lines[$0]).body.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let (head, body) = takeHead(lines[at])
            lines[at] = head + JamStutter.reattach(body, m)
        }
        return lines
    }

    /// 번역기가 삼켜서 돌아오지 않은 자리표의 **원래 말**. 비어 있지 않으면 그 줄은 쓰지 않는다(4.7)
    static func missing(in translated: String, _ p: Prepared) -> [String] {
        p.back.filter { !translated.contains($0.key) }.values.sorted()
    }

    /// 수확한 줄들을 **번역 단위(덩어리)** 로 묶는다. 문장이 이어진 줄끼리만 한 덩어리다.
    /// 창 한 쪽을 넘기지 않게 `maxLines` 로 끊는다
    static func group(_ lines: [String], maxLines: Int = 4) -> [[String]] {
        var out: [[String]] = [], cur: [String] = []
        for l in lines {
            cur.append(l)
            let (_, body) = takeHead(l)
            if endsSentence(body) || cur.count >= maxLines {
                out.append(cur); cur = []
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}
