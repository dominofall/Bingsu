import Foundation

/// 도착 언어 — **번역해 넣을 언어** (docs/translate/PLAN.md 4.11).
///
/// 출발 언어 후보(`JamLang.detectable`, 25개)와 **다른 목록이다.**
/// 번역기는 거의 모든 언어 짝을 하지만, 열어 두는 것은 **우리가 확인할 수 있는 언어만**이다.
/// 줄이는 이유는 셋이고, 다 우리 쪽 사정이다:
///
/// | 이유 | 언어 |
/// |---|---|
/// | **오른쪽에서 왼쪽으로 쓴다** — 게임 창이 왼쪽에서 오른쪽으로 그린다 | 아랍어·히브리어 |
/// | **띄어쓰기를 안 한다** — `JamWrap` 이 낱말 가운데서 끊는다(글자당 공백 0.029) | 타이어 |
/// | **품질을 아무도 못 본다** — 어투·번역체 지표를 모을 사람이 없다 | 나머지 12개 |
///
/// 중국어·일본어도 공백이 없지만 **글자 단위로 끊는 것이 그 언어에서는 맞다** — 타이어와 다르다.
enum JamScript {
    case hangul, japanese, han, cyrillic, latin

    /// 이 글자가 그 언어의 글자인가. 라틴은 여러 언어가 함께 쓰므로 가릴 수 없다
    func has(_ u: Unicode.Scalar) -> Bool {
        switch self {
        case .hangul:   return (0xAC00...0xD7A3).contains(u.value) || (0x1100...0x11FF).contains(u.value)
        case .japanese: return (0x3040...0x30FF).contains(u.value) || (0x4E00...0x9FFF).contains(u.value)
        case .han:      return (0x4E00...0x9FFF).contains(u.value) || (0x3400...0x4DBF).contains(u.value)
        case .cyrillic: return (0x0400...0x04FF).contains(u.value)
        case .latin:    return false
        }
    }

    /// 글자만으로 가릴 수 있는가. 라틴이면 **판별기에게 물어야 한다**
    var distinctive: Bool { self != .latin }
}

/// 열어 둔 도착 언어 하나
struct JamTarget {
    /// 번역기에 넘기는 코드 ("ko"·"zh-Hans")
    var code: String
    /// 설정 화면에 쓰는 이름
    var name: String
    var script: JamScript
    /// **어투 맞추기를 켤 수 있는가** (4.3). 한국어만 — `JamCheck.polite` 가 한국어 종결어미 지식이다.
    /// 다른 언어는 그 기능이 꺼진 채로 돌고, 번역 자체는 된다
    var tone: Bool
    /// 판별기가 혼동해도 통과시킬 **가까운 집안** (판별기가 틀리는 것은 거의 이 집안 안에서다)
    var siblings: [String] = []
    /// **`!` 를 숨겨 보내야 하는가**. 스페인어만 — `!` 가 `¡` 폭주를 일으키고
    /// 뒤 내용까지 사라진다. `!` 를 `.` 로 바꿔 보내면 거의 사라진다
    var hideBangs: Bool = false
    /// 문장 앞에 붙이는 여는 부호 (스페인어 `¡`). `!` 를 되돌릴 때 함께 넣는다
    var opener: Character?

    /// **글꼴에 이 글자가 다 있어야** 그 언어를 그릴 수 있다 (5.5).
    /// 엔진에 글자별 폴백이 없어서 **한 글자만 없어도 그 글꼴로는 두부가 나온다**
    /// (`JamFont` 머리말). 영어는 비워 둔다 — 아스키만 있으면 되고 아스키 없는 글꼴은 없다
    var fontProbe: String = ""

    // MARK: - 재서 적은 언어 성질
    //
    // 실제 번역을 재서 뽑은 값이다. **짐작이 아니다.**
    // 언어마다 손으로 조건문을 흩뿌리는 대신 여기 한 줄로 모았다

    /// 원문 대비 **기대 글자 수 비율**. 번역이 길어지는지 짧아지는지가 언어마다 또렷이 다르다:
    /// 중국어 0.39 · 일본어 0.53 · 한국어 0.56 · 영어 0.98 · 러시아어 1.00 ·
    /// 스페인어 1.04 · 포르투갈어 1.05 · 이탈리아어·프랑스어 1.09 · **독일어 1.18**(최대 1.80).
    ///
    /// 쓰는 자리 — 칸 줄여 쓰기 판단(5.6)과 미리 번역 용량·시간 어림. **길이 검수에는 쓰지 않는다**
    /// (글자 수로 하한을 두면 멀쩡한 번역을 버린다. 문장 수를 본다)
    var lengthRatio: Double = 1.0

    /// **공백으로 어절을 나누는 언어인가.** 일본어·중국어는 글자당 공백이 0.003 이고
    /// 24줄 중 20~22줄에 공백이 아예 없다(한국어 0.189 · 영어 0.167).
    /// `JamWrap` 이 줄을 나눌 때 **조각 사이에 공백을 넣지 말아야 한다**
    var spaced: Bool = true

    /// 전각 종결부호(`。？！`)를 쓰는가. 일본어 19/24 · 중국어 20/24 줄에 나온다.
    /// `JamCheck.moods` 가 그걸 세지 않으면 중국어 번역이 한 문장으로 잡힌다
    var fullwidthEnders: Bool = false

    /// **세는 수를 글자로 쓰는가** (`2つ` → "두 잔"). 한국어·일본어·중국어가 그렇다.
    /// 숫자가 똑같아야 한다는 규칙이 이걸 버렸다
    var countsInWords: Bool = false

    /// 대화 괄호 관례. 원문이 `「」` 를 쓰면 번역에서도 지킨다 —
    /// 번역기는 흔히 `""` 로 바꾼다. 게임 창에서 눈에 띈다
    var quotes: (open: Character, close: Character)? = nil
}

extension JamTarget: Equatable {
    /// 튜플(`quotes`) 때문에 자동 합성이 안 된다. 코드가 같으면 같은 언어다
    static func == (a: JamTarget, b: JamTarget) -> Bool { a.code == b.code }
}

enum JamTargets {

    /// 1단계에서 열어 두는 도착 언어. **한국어만 품질을 재서 보증한다** —
    /// 나머지는 번역기가 하는 대로 열어 두고 보증하지 않는다(설정 화면에 그렇게 적는다)
    static let open: [JamTarget] = [
        .init(code: "ko", name: "한국어", script: .hangul, tone: true,
              fontProbe: "가힣", lengthRatio: 0.56, spaced: true, countsInWords: true, quotes: ("「", "」")),
        .init(code: "en", name: "영어", script: .latin, tone: false,
              lengthRatio: 0.98),
        .init(code: "ja", name: "일본어", script: .japanese, tone: false,
              fontProbe: "あンー漢", lengthRatio: 0.53, spaced: false, fullwidthEnders: true, countsInWords: true,
              quotes: ("「", "」")),
        .init(code: "zh-Hans", name: "중국어 간체", script: .han, tone: false, siblings: ["zh-Hant"],
              fontProbe: "汉简的", lengthRatio: 0.39, spaced: false, fullwidthEnders: true, countsInWords: true,
              quotes: ("「", "」")),
        .init(code: "zh-Hant", name: "중국어 번체", script: .han, tone: false, siblings: ["zh-Hans"],
              fontProbe: "漢繁的", lengthRatio: 0.39, spaced: false, fullwidthEnders: true, countsInWords: true,
              quotes: ("「", "」")),
        .init(code: "es", name: "스페인어", script: .latin, tone: false, siblings: ["pt", "it"],
              hideBangs: true, opener: "¡", fontProbe: "ñáí¿¡", lengthRatio: 1.04),
        .init(code: "it", name: "이탈리아어", script: .latin, tone: false, siblings: ["es", "pt"],
              fontProbe: "èàùé", lengthRatio: 1.09),
        .init(code: "fr", name: "프랑스어", script: .latin, tone: false,
              fontProbe: "çéàêœ", lengthRatio: 1.09),
        .init(code: "de", name: "독일어", script: .latin, tone: false, siblings: ["nl"],
              fontProbe: "üöäß", lengthRatio: 1.18),
        .init(code: "pt", name: "포르투갈어", script: .latin, tone: false, siblings: ["es", "it"],
              fontProbe: "ãõçáê", lengthRatio: 1.05),
        .init(code: "ru", name: "러시아어", script: .cyrillic, tone: false, siblings: ["uk"],
              fontProbe: "жщыЁ", lengthRatio: 1.00),
    ]

    static func find(_ code: String) -> JamTarget? { open.first { $0.code == code } }

    /// 설정 키. **도착 언어를 들고 있는 단 한 곳이다** — 다른 코드는 여기서 읽는다
    static let key = "jam.target"

    /// 설정에 적힌 도착 언어. 없으면 **기기 언어**, 그것도 열려 있지 않으면 한국어.
    /// (설정 화면은 번역 UI 와 함께 붙인다 — 그때까지는 기기 언어로 돈다)
    static var current: String {
        if let saved = UserDefaults.standard.string(forKey: key), find(saved) != nil { return saved }
        for pref in Locale.preferredLanguages {
            let code = Locale.Language(identifier: pref)
            if let script = code.script?.identifier,
               let hit = find("\(code.languageCode?.identifier ?? "")-\(script)") { return hit.code }
            if let bare = code.languageCode?.identifier, find(bare) != nil { return bare }
        }
        return "ko"
    }

    /// 지금 도착 언어의 설명. 못 찾으면 한국어로 본다 (코드가 어긋나도 돌아가야 한다)
    static var currentTarget: JamTarget { find(current) ?? open[0] }
}
