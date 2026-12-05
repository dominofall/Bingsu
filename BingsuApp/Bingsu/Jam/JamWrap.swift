import Foundation

/// 줄 다시 나누기 (docs/translate/PLAN.md 5.6).
///
/// 왜 필요한가 — 덩어리 단위 번역(4.1)은 **여러 줄을 하나로 이어 번역한다**. 그러면 번역문은
/// 한 덩어리의 글이고, 원래 줄 수·줄 길이와는 아무 관계가 없다. 한국어는 원문보다
/// 길어지기도 짧아지기도 하므로 **창 폭에 맞춰 다시 나눠야** 한다.
///
/// `JamChunker.split` 은 원래 줄의 **글자 수 비율**로 나눈다 — 줄 수를 반드시 지켜야 하는 자리
/// (사전 키와 줄 수가 맞아야 하는 3층 `draw_text`)를 위한 것이고, 창 폭은 모른다.
/// 이쪽은 **폭을 알 때** 쓴다 — 메시지창 전체를 갈아 끼우는 1·2층(RGSS `message_text`,
/// 웹 `_textState.text`)에서는 줄 수를 바꿔도 된다.
///
/// 폭은 **반각 기준**으로 센다. 한글은 두 칸, 라틴 글자는 한 칸, 제어 기호는 0칸이다
/// (`\c[1]`·`\PN` 은 그려지지 않는다).
enum JamWrap {

    /// 줄 맨 앞에 올 수 없는 글자 (금칙). 문장부호와 닫는 짝
    static let noStart = Set(".,!?…:;)]}」』”’〉》·%~・\"'")
    /// 줄 맨 끝에 올 수 없는 글자. 여는 짝
    static let noEnd = Set("([{「『“‘〈《")

    /// 이 글자가 두 칸을 먹는가 (한글·한자·가나·전각)
    static func isWide(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x1100...0x11FF, 0x2E80...0x303F, 0x3040...0x33FF,
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA960...0xA97F,
             0xAC00...0xD7A3, 0xD7B0...0xD7FF, 0xF900...0xFAFF,
             0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFE6:
            return true
        default:
            return false
        }
    }

    /// 제어 기호를 뺀 반각 기준 폭
    static func width(_ s: String) -> Int {
        var w = 0, i = s.startIndex
        while i < s.endIndex {
            if let after = skipCode(s, i) { i = after; continue }   // 제어 기호는 0칸
            w += s[i].unicodeScalars.contains(where: isWide) ? 2 : 1
            i = s.index(after: i)
        }
        return w
    }

    /// `i` 가 제어 기호(`\c[1]`·`\PN`)의 시작이면 그 **다음** 자리를 돌려준다. 아니면 nil
    static func skipCode(_ s: String, _ i: String.Index) -> String.Index? {
        guard s[i] == "\\" else { return nil }
        var j = s.index(after: i), name = ""
        while j < s.endIndex, s[j].isLetter, s[j].isASCII { name.append(s[j]); j = s.index(after: j) }
        guard !name.isEmpty else { return nil }
        if j < s.endIndex, s[j] == "[" {
            while j < s.endIndex, s[j] != "]" { j = s.index(after: j) }
            if j < s.endIndex { j = s.index(after: j) }
        }
        return j
    }

    /// 글을 `columns` 칸에 맞춰 어절 단위로 나눈다.
    /// - 번역기가 넣은 줄바꿈(`\n`)은 **문장 경계로 보고 그대로 지킨다**
    /// - 한 어절이 한 줄보다 길면(긴 고유명사) 글자 단위로 쪼갠다
    /// - 금칙을 지킨다 — 줄 맨 앞에 문장부호가 오지 않는다
    /// - `spaced`: 공백으로 어절을 나누는 언어인가(`JamTarget.spaced`).
    ///   **일본어·중국어는 false** — 글자당 공백이 0.003 이고 줄에 공백이 아예 없는 경우가 대부분이다.
    ///   그때 조각을 공백으로 이으면 **없던 공백이 번역문에 생긴다**
    static func wrap(_ text: String, columns: Int, spaced: Bool = true) -> [String] {
        guard columns > 1 else { return [text] }
        let glue = spaced ? " " : ""
        var out: [String] = []
        for paragraph in text.components(separatedBy: "\n") {
            let words = spaced
                ? paragraph.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                : (paragraph.isEmpty ? [] : [paragraph])
            if words.isEmpty { continue }
            var line = ""
            for word in words {
                for piece in cut(word, columns: columns) {
                    let joined = line.isEmpty ? piece : line + glue + piece
                    if line.isEmpty || width(joined) <= columns {
                        line = joined
                    } else {
                        out.append(line)
                        line = piece
                    }
                }
            }
            if !line.isEmpty { out.append(line) }
        }
        return out.isEmpty ? [text] : out
    }

    /// 한 줄보다 긴 어절을 글자 단위로 쪼갠다. 짧으면 그대로 하나
    static func cut(_ word: String, columns: Int) -> [String] {
        guard width(word) > columns else { return [word] }
        var out: [String] = [], cur = "", i = word.startIndex
        while i < word.endIndex {
            // 제어 기호는 통째로 붙여 간다 (가운데서 잘리면 기호가 깨진다)
            let next = skipCode(word, i) ?? word.index(after: i)
            let piece = String(word[i..<next])
            // 금칙 — 문장부호가 새 줄 맨 앞에 오지 않게 한 글자를 더 얹는다
            if !cur.isEmpty, width(cur + piece) > columns,
               !(piece.count == 1 && noStart.contains(piece.first!)) {
                out.append(cur); cur = ""
            }
            cur += piece
            i = next
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// 창에 들어가는 줄 수로 쪼갠다 (메시지창은 보통 네 줄)
    static func paginate(_ lines: [String], maxLines: Int) -> [[String]] {
        guard maxLines > 0 else { return [lines] }
        return stride(from: 0, to: lines.count, by: maxLines).map {
            Array(lines[$0..<min($0 + maxLines, lines.count)])
        }
    }

    /// 이 줄들이 창에 그대로 들어가는가
    static func fits(_ lines: [String], columns: Int, maxLines: Int? = nil) -> Bool {
        if let maxLines, lines.count > maxLines { return false }
        return lines.allSatisfy { width($0) <= columns }
    }
}
