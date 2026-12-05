import Foundation

/// 번역 파이프라인 (docs/translate/PLAN.md 3.3). 한 덩어리를 받아 사전에 넣을 번역을 만든다.
///
/// 순서가 중요하다 — 실측에서 하나하나 값이 확인된 순서다:
/// 1. **거르기** — 번역하지 않을 글(4.9)
/// 2. **이어 붙이기 + 가리기 + 전치환** (`JamChunker.prepare`) — 덩어리 단위가 1순위고,
///    전치환이 품질을 올린 유일한 조각이고, 가리기 없이 덩어리로 보내면 이름이 흔들린다
/// 3. **번역** — `JamTranslator`
/// 4. **되돌리기 + 되쪼개기** (`JamChunker.restore`)
/// 5. **검수** (`JamCheck`) — 걸리면 번역을 버리고 원문을 쓴다
///
/// 어투(4.3)·칸 줄여 쓰기는 이 뒤에 오는 별개 단계다. 역번역은 `c` 가 높은 줄에만 돈다(4.7).
enum JamMill {

    /// 번역을 보낼 준비가 끝난 것. `prepared.text` 를 번역해 `finish` 에 넘긴다
    struct Request {
        var lines: [String]
        var prepared: JamChunker.Prepared
        /// 반드시 살아 있어야 하는 말 (가린 말 + 정한 표기)
        var keep: [String]
        /// 창 폭(반각 칸). 알면 **줄 수를 지키지 않고 폭에 맞춰 다시 나눈다**(5.6).
        /// nil = 원래 줄 수를 지킨다(3층 `draw_text` 처럼 줄 수가 맞아야 하는 자리)
        var columns: Int?
        /// 원문을 덜 모호하게 고친 규칙들 (`JamSense`). 번역 목록 화면에서 사람에게 보여 준다
        var senses: [String] = []
        /// `!` 를 숨겨 보낸 문장 번호들 (스페인어 우회로)
        var bangs: [Int] = []
    }

    enum Outcome: Equatable {
        /// 쓸 수 있는 번역 (원래 줄 수만큼)
        case ok([String])
        /// 되돌리기는 됐는데 **검수가 미심쩍어한다.** 쓰되 "확실하지 않음"으로 적어 둔다.
        ///
        /// 전에는 이것도 버렸다. 그랬더니 기기에서 8,487줄이 **한 줄도 안 남았다**(2026-12-02 실측) —
        /// 번역기가 틀린 게 아니라 문이 너무 좁았다. 어색한 한국어가 영어 원문보다 낫고,
        /// 번역 목록이 확실하지 않은 것부터 보여 주므로 사용자가 고칠 수 있다.
        /// 또 이걸 버리면 나중에 LLM 이 다듬을 거리 자체가 사라진다
        case unsure([String], reason: String)
        /// 쓸 수 없다. 원문을 그대로 보여 준다 (되돌리기가 깨진 경우만)
        case keepSource(reason: String)
        /// 번역할 것이 없다 (숫자만·이미 한국어 등)
        case nothingToDo
    }

    /// 검수가 집은 이유마다 얼마나 미심쩍은가 (0~1, 높을수록 먼저 보여 준다)
    static func doubt(_ reason: String) -> Double {
        if reason.hasPrefix("안 바뀜") { return 0.9 }          // 거의 쓸모없다 — 원문과 같다
        if reason.hasPrefix("없던 숫자") { return 0.8 }        // 숫자가 틀리면 뜻이 바뀐다
        if reason.hasPrefix("한국어가 적다") { return 0.7 }
        if reason.hasPrefix("너무") { return 0.6 }
        return 0.5                                             // 문장이 사라짐 등
    }

    /// 1~2단계. 사전에서 치환표와 가릴 말을 꺼내 쓴다
    /// - `lang`: 원문 언어. 주면 그 언어의 다의어·관용구 사전(`JamSense`)으로 **원문을 먼저 고친다**
    /// - `columns`: 창 폭(반각 칸). 주면 번역을 폭에 맞춰 다시 나눈다
    static func make(_ lines: [String], dict: JamDict, lang: String? = nil, columns: Int? = nil,
                     target: String? = nil) -> Request? {
        guard !JamCheck.skip(lines.joined(separator: "\n")) else { return nil }

        // **다의어·관용구를 먼저 푼다** — 같은 언어의 덜 모호한 말로 (4.10).
        // 번역기에 보낼 글만 바뀌고 `lines`(사람이 보는 원문)는 그대로다
        var source = lines, senses: [String] = []
        if let lang, let sense = JamSense.bundled(lang) {
            var used = Set<String>()
            source = lines.map { line in
                let (text, hit) = sense.rewrite(line)
                used.formUnion(hit)
                return text
            }
            senses = used.sorted()
        }
        let joinedSource = source.joined(separator: "\n")

        let swap = dict.substitutions
        // **가리기는 사용자가 "이 말은 원문 그대로 두라"고 정한 말에만** 한다.
        //
        // 처음에는 `canon == true`(표기를 정하지 않은 본가 이름)를 모두 가렸는데, 읽어 보니 그게 품질을 크게 깎았다
        // 보호 목록이 조금이라도 틀리면 영어가 문장에 남고 조사까지 깨진다 —
        // `They은 Temple 문을`, `Pretending이 Berry가 되려면`. 같은 줄을 전치환만으로 돌리면
        // `그들은 사원 문을`, `베리인 척하며` 로 읽을 수 있게 나온다.
        //
        // **"사전에 표기를 넣지 않는 것"과 "번역기가 손대지 못하게 막는 것"은 다른 일이다.**
        // 앞은 번역기에 맡기는 것이고(일반 명사는 번역되는 게 낫다), 뒤는 확실한 고유명사에만 쓴다.
        let keepWords = dict.words
            .filter { $0.value.keepOriginal == true }
            .map(\.key)
            .filter { joinedSource.contains($0) && !$0.isEmpty }
        var p = JamChunker.prepare(source, keep: keepWords, swap: swap)
        // **스페인어는 `!` 를 숨겨 보낸다** — `¡` 가 폭주하며 뒤 내용까지 사라진다
        var bangs: [Int] = []
        if JamTargets.find(target ?? JamTargets.current)?.hideBangs == true {
            let hidden = JamPolish.hideBangs(p.text)
            p.text = hidden.text
            bangs = hidden.bangs
        }
        // 지켜야 할 말 = **가린 것 전부**(사용자가 정한 말 + 자동으로 가린 `[표시]`·태그) + 치환해 넣은 표기.
        // 자동으로 가린 태그도 여기 들어가야 한다 — 그래야 `JamCheck` 의 도착 언어 글자 비율에서 빠진다.
        // 빠지지 않으면 `[font color="red"]이쪽을 보지 마.[resetfont]` 가 **"한국어가 적다" 로 버려진다**
        // (라틴 글자가 태그에서만 와도 비율이 깎인다)
        let keep = Array(Set(p.back.values)) + swap.filter { joinedSource.contains($0.key) }.map(\.value)
        // `lines` 는 **사람이 보는 원문** 그대로 둔다 — 검수와 줄 수 비교의 기준이다
        return Request(lines: lines, prepared: p, keep: keep, columns: columns, senses: senses, bangs: bangs)
    }

    /// 4~5단계. 번역문을 받아 되돌리고 검수한다
    /// - `target`: 도착 언어. nil 이면 설정값(`JamTargets.current`)
    static func finish(_ translated: String, _ req: Request, target: String? = nil) -> Outcome {
        // **번역기 찌꺼기를 먼저 치운다** — 스페인어는 `¡` 를 최대 70번 반복해 내보낸다
        var translated = JamPolish.tidy(translated)
        // 숨겨 보낸 `!` 를 제자리에 되돌린다
        if !req.bangs.isEmpty {
            translated = JamPolish.showBangs(translated, req.bangs,
                                             opener: JamTargets.find(target ?? JamTargets.current)?.opener)
        }
        let t = translated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .keepSource(reason: "번역이 비었어요") }

        // 번역기가 자리표를 삼켰으면 그 말이 사라진 것이다 — 쓰지 않는다
        let lost = JamChunker.missing(in: translated, req.prepared)
        if !lost.isEmpty { return .keepSource(reason: "말이 사라짐: \(lost.joined(separator: ", "))") }

        // **창 폭을 알면 줄 수를 지키지 않고 폭에 맞춰 다시 나눈다**(5.6).
        // 다만 덩어리 가운데 줄에 머리 기호가 붙어 있으면(`\b` 같은 쪽 나눔) 그 줄이 어디로 갔는지
        // 알 수 없으므로 원래 줄 수를 지키는 쪽으로 돌아간다 — 제어 기호를 잃는 것이 더 큰 사고다
        let midHeads = req.prepared.joined.heads.dropFirst().contains { !$0.isEmpty }
        let rewrapping = req.columns != nil && !midHeads

        let profile = JamTargets.find(target ?? JamTargets.current)
        // 원문이 쓴 대화 괄호를 지킨다 (미연시에서 `「」` 가 5/5 모두 `""` 로 바뀌었다)
        translated = JamPolish.keepQuotes(translated, like: req.lines.joined(separator: "\n"),
                                          using: profile?.quotes)

        let out: [String]
        if let columns = req.columns, rewrapping {
            out = JamWrap.wrap(JamChunker.restoreWhole(translated, req.prepared), columns: columns,
                               spaced: profile?.spaced ?? true)
        } else {
            out = JamChunker.restore(translated, req.prepared)
            guard out.count == req.lines.count else {
                return .keepSource(reason: "줄 수 \(req.lines.count)→\(out.count)")
            }
        }

        // 검수는 덩어리 전체로 한다 — 줄마다 보면 되쪼갠 자리가 길이 검사에 걸린다.
        // **다시 나누는 길에서는 줄을 공백으로 이어 센다** — 줄 수가 달라지는 것이 이 길의 목적이고,
        // `JamCheck` 는 줄 수가 바뀌면 버리기 때문이다. 나누기는 자리 잡기일 뿐 뜻을 건드리지 않는다
        let seam = rewrapping ? " " : "\n"
        let before = req.lines.joined(separator: seam)
        let after = out.joined(separator: seam)
        // **버리지 않는다.** 되돌리기까지 끝난 번역이라 쓸 수는 있다 — 미심쩍다고 적어 둘 뿐이다
        if let bad = JamCheck.check(after, against: before, kind: .translation, keep: req.keep, target: target) {
            return .unsure(out, reason: bad.reason)
        }
        return .ok(out)
    }

    /// 1~5단계를 한 번에
    static func run(_ lines: [String], dict: JamDict, using tr: JamTranslator,
                    lang: String? = nil, columns: Int? = nil, target: String? = nil) async -> Outcome {
        guard let req = make(lines, dict: dict, lang: lang, columns: columns, target: target) else { return .nothingToDo }
        do {
            let got = try await tr.translate(req.prepared.text)
            return finish(got, req, target: target)
        } catch {
            return .keepSource(reason: error.localizedDescription)
        }
    }

    /// 덩어리 단위로 묶어 차례로 돌리고 사전에 넣는다. 넣은 덩어리 수를 돌려준다
    @discardableResult
    static func fill(_ lines: [String], id: String, using tr: JamTranslator,
                     lang: String? = nil, columns: Int? = nil) async -> Int {
        var put = 0
        for chunk in JamChunker.group(lines) {
            let dict = JamShelf.load(id)
            let key = chunk.joined(separator: "\n")
            if dict.lookup(key) != nil { continue }          // 같은 글은 다시 번역하지 않는다
            switch await run(chunk, dict: dict, using: tr, lang: lang, columns: columns) {
            case .ok(let out):
                JamShelf.update(id) { $0.put(chunk: key, .init(t: out, by: .nmt)) }
                put += 1
            case .unsure(let out, let why):
                JamShelf.update(id) { $0.put(chunk: key, .init(t: out, by: .nmt, c: doubt(why))) }
                put += 1
            case .keepSource(let why):
                NSLog("[Jam] \(id): 원문 유지 — \(why)")
            case .nothingToDo:
                break
            }
        }
        JamShelf.flush(id)
        return put
    }
}
