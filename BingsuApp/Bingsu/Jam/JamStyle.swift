import Foundation

/// 번역이 **얼마나 자연스러운가**를 기계로 가늠한다 (사용자 2026-11-30:
/// "실제 한글번역과 얼마나 일치하냐를 보는 게 아니라, 얼마나 번역이 자연스러운가를 평가할 수 있어야 한다").
///
/// 왜 따로 두는가: 사람이 만든 한글패치에 대고 재는 점수(chrF)는 **일치도**이지 자연스러움이 아니다.
/// 그 패치의 말투 선택은 그 사람의 것이고, 우리가 다른 말투를 골라도 틀린 게 아니다.
/// 실제로 측정에서 사람 번역은 의역이 많아 기계 번역과 글자가 겹치지 않았다 — 점수는 낮은데 더 자연스러웠다.
///
/// 그래서 **번역체 지표**를 쓴다. 기계 번역 한국어에는 다음이 몰려 나오고, 사람이 쓴 게임 대사에는 거의 없다.
/// 낮을수록 자연스럽다. 절대 점수가 아니라 **같은 줄의 전·후를 견주는 데** 쓴다.
///
/// 이것도 자연스러움을 다 재지는 못한다. 마지막 판단은 사람이 한다(docs/translate/PLAN.md 4.3·8.1).
enum JamStyle {

    /// 번역체 자취. 하나하나는 틀린 말이 아니지만, 게임 대사에 몰려 나오면 번역 티가 난다.
    /// **이 목록은 실제로 재서 나온 NMT 출력에서 뽑았다**— 생각해 낸 것이 아니다.
    /// 처음에는 일반적인 번역체만 적었다가 자가 점검에서 걸렸다:
    /// "그에게 Greninja는 현재 존재하는 가장 민첩하고 운동적인 포켓몬 중 하나입니다" 를 하나도 못 잡았다.
    static let marks: [String] = [
        // 대명사 — 한국어 대사는 이름이나 생략을 쓴다
        "당신", "그녀", "그에게", "그의 ", "그들의 ", "그는 ",
        // 피동·사동
        "에 의해", "되었습니다", "되었다", "되어 있", "시키는", "로 사용되", "사용되었",
        // 영어 꼴을 그대로 옮긴 것
        "중 하나",        // one of the most …
        "것을 환영",      // welcome to …
        "현재 ",          // currently
        "에게 있어",
        "에 대해", "에 대한",
        // 늘어지는 종결
        "하고 있습니다", "하고 있다", "것입니다", "것이다",
        "입니다만", "수 있습니다만",
        // 주어를 굳이 붙이는 것
        "저는 ", "나는 ",
        // 딱딱한 한자어 서술
        "제공합니다", "실시합니다", "확인되었습니다",
    ]

    /// 100글자당 번역체 자취 수. 낮을수록 자연스럽다
    static func score(_ s: String) -> Double {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return 0 }
        var hits = 0
        for m in marks {
            var rest = Substring(t)
            while let r = rest.range(of: m) {
                hits += 1
                rest = rest[r.upperBound...]
            }
        }
        return Double(hits) * 100 / Double(t.count)
    }

    /// 어느 쪽이 더 자연스러운가. `after` 가 더 낮으면 좋아진 것.
    /// 차이가 작으면(`slack`) 비긴 것으로 본다 — 지표가 둔하다는 것을 인정하는 여유다
    static func improved(_ before: String, _ after: String, slack: Double = 0.5) -> Bool? {
        let a = score(before), b = score(after)
        if abs(a - b) < slack { return nil }
        return b < a
    }

    /// 사람이 볼 줄을 고를 때 쓰는 값: 번역체 지표가 높은 줄이 먼저다.
    /// `JamDict.Line.c`(확실하지 않은 정도)와 섞어 쓴다
    static func reviewWeight(_ translated: String, uncertainty: Double) -> Double {
        min(1, score(translated) / 10) * 0.5 + uncertainty * 0.5
    }
}
