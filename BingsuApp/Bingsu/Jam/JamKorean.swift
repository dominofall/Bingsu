import Foundation

/// 번역된 한국어의 **문장 끝(말투)** 을 규칙으로 바꾼다 (docs/translate/style-vector-plan.md 범위 3).
///
/// 왜 필요한가 — 번역기는 줄마다 말투를 따로 고른다. 같은 사람이 한 줄은 "합니다", 다음 줄은 "해" 로 말한다.
/// 누가 말하는지는 `JamTone` 이 가리고, 여기서는 그 사람의 말투에 맞게 문장 끝만 고친다.
/// 형태소 분석기 없이 **음절을 풀어서** 한다.
///
/// 원칙: **모르면 건드리지 않는다.** 바꾸는 법을 아는 꼴만 바꾸고 나머지는 그대로 둔다.
/// 틀린 한국어를 만드는 것보다 섞인 말투가 남는 쪽이 낫다.
///
/// 실험 코드(`docs/translate/lab/2026-12-03-llm/korean.py`)를 그대로 옮긴 것이다. 규칙을 고칠 때는
/// 두 쪽을 같이 고치고 `tools/jam-restyle` 로 맞춰 본다 — 실험 자료 3,898줄에서 결과가 같아야 한다.
enum JamKorean {

    // MARK: - 음절 풀기

    private static let jungs = Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ")
    private static let jongs = Array(" ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ")

    static func han(_ c: Character) -> Bool {
        guard c.unicodeScalars.count == 1, let v = c.unicodeScalars.first?.value else { return false }
        return v >= 0xAC00 && v <= 0xD7A3
    }

    /// 음절 → (초성 번호, 중성, 종성). 종성이 없으면 빈칸
    static func dec(_ c: Character) -> (cho: Int, jung: Character, jong: Character) {
        guard han(c), let v = c.unicodeScalars.first?.value else { return (0, "ㅏ", " ") }
        let n = Int(v) - 0xAC00
        return (n / 588, jungs[(n % 588) / 28], jongs[n % 28])
    }

    static func comp(_ cho: Int, _ jung: Character, _ jong: Character = " ") -> Character {
        let j = jungs.firstIndex(of: jung) ?? 0, g = jongs.firstIndex(of: jong) ?? 0
        return Character(UnicodeScalar(UInt32(0xAC00 + cho * 588 + j * 28 + g)) ?? " ")
    }

    private static func cut(_ s: String, _ n: Int) -> String { String(s.dropLast(n)) }
    private static func ends(_ s: String, _ list: [String]) -> Bool { list.contains { s.hasSuffix($0) } }
    private static func among(_ c: Character, _ set: String) -> Bool { set.contains(c) }

    // MARK: - 어간 → "-아/어" 꼴

    private static let bIrr = ["고맙", "어렵", "쉽", "덥", "춥", "무섭", "반갑", "아름답", "가깝", "즐겁", "놀랍", "귀엽", "두렵", "부럽", "어둡", "무겁", "가볍",
                               "뜨겁", "차갑", "더럽", "시끄럽", "맵", "밉", "눕", "굽", "스럽", "롭", "답", "사납", "부드럽", "아깝", "안타깝", "괴롭", "외롭", "새롭",
                               "까다롭", "해롭", "지루하", "싱겁", "우습", "미덥", "서럽", "마렵", "간지럽", "어지럽", "징그럽", "두껍", "쉽", "아쉽", "고맙", "정답", "아니꼽"]
    private static let bReg = ["입", "잡", "좁", "씹", "뽑", "접", "집", "업", "붙잡", "사로잡", "꼽", "뒤집"]
    private static let dIrr: [(String, String?)] = [("듣", "들어"), ("걷", "걸어"), ("깨닫", "깨달아"), ("싣", "실어"), ("알아듣", "알아들어")]
    private static let sIrr: [(String, String?)] = [("낫", "나아"), ("짓", "지어"), ("잇", "이어"), ("붓", "부어"), ("젓", "저어"), ("긋", "그어")]
    private static let hIrr: [(String, String?)] = [("그렇", "그래"), ("이렇", "이래"), ("저렇", "저래"), ("어떻", "어때"), ("빨갛", "빨개"), ("파랗", "파래"),
                                                    ("노랗", "노래"), ("하얗", "하얘"), ("까맣", "까매"), ("커다랗", "커다래")]
    private static let hReg = ["좋", "놓", "넣", "낳", "쌓", "닿", "찧", "않", "많", "싫", "잃", "끓", "옳", "괜찮", "귀찮", "뚫", "앓", "꿇"]
    private static let rIrr: [(String, String?)] = [
        ("모르", "몰라"), ("부르", "불러"), ("다르", "달라"), ("빠르", "빨라"), ("고르", "골라"), ("오르", "올라"), ("흐르", "흘러"), ("기르", "길러"), ("누르", "눌러"),
        ("자르", "잘라"), ("마르", "말라"), ("바르", "발라"), ("서두르", "서둘러"), ("머무르", "머물러"), ("이르", nil), ("게으르", "게을러"), ("배부르", "배불러"),
        ("지르", "질러"), ("구르", "굴러"), ("가르", "갈라"), ("두르", "둘러"), ("나르", "날라"), ("타오르", "타올라"), ("떠오르", "떠올라"), ("저지르", "저질러"),
        ("따르", "따라"), ("치르", "치러"), ("들르", "들러"), ("다다르", "다다라"), ("푸르", "푸르러")]

    /// 어간을 해체 꼴로: 가 → 가 · 먹 → 먹어 · 하 → 해 · 고맙 → 고마워. 모르는 어간은 nil
    static func aForm(_ stem: String) -> String? {
        guard let lastC = stem.last, han(lastC) else { return nil }
        for table in [dIrr, sIrr, hIrr, rIrr] {
            for (k, v) in table where stem.hasSuffix(k) {
                guard let v else { return nil }
                return cut(stem, k.count) + v
            }
        }
        let (cho, jung, jong) = dec(lastC)
        let head = cut(stem, 1)
        if stem.hasSuffix("하") { return head + "해" }
        if jong == " " {
            if among(jung, "ㅏㅓㅐㅔㅕㅖㅒ") { return stem }
            if jung == "ㅗ" { return head + String(comp(cho, "ㅘ")) }
            if jung == "ㅜ" { return head + (lastC == "푸" ? "퍼" : String(comp(cho, "ㅝ"))) }
            if jung == "ㅣ" { return head + String(comp(cho, "ㅕ")) }
            if jung == "ㅚ" { return head + String(comp(cho, "ㅙ")) }
            if jung == "ㅡ" {
                let bright = head.last.map { han($0) && among(dec($0).jung, "ㅏㅗ") } ?? false
                return head + String(comp(cho, bright ? "ㅏ" : "ㅓ"))
            }
            return stem + "어"
        }
        if jong == "ㅂ" {
            if ends(stem, bReg) { return stem + (among(jung, "ㅏㅗ") ? "아" : "어") }
            if ends(stem, bIrr) { return head + String(comp(cho, jung)) + "워" }
            if stem.hasSuffix("돕") || stem.hasSuffix("곱") { return head + String(comp(cho, jung)) + "와" }
            return nil
        }
        if jong == "ㄷ" {
            if among(lastC, "받믿얻닫쏟뜯걷묻") {
                return among(lastC, "걷묻") ? nil : stem + (among(jung, "ㅏㅗ") ? "아" : "어")
            }
            return nil
        }
        if jong == "ㅅ" { return among(lastC, "웃벗씻빗솟") ? stem + "어" : nil }
        if among(jong, "ㅎㅀㄶ") {
            return ends(stem, hReg) ? stem + (among(jung, "ㅏㅗ") ? "아" : "어") : nil
        }
        if jong == "ㅆ" { return stem + "어" }
        return stem + (among(jung, "ㅏㅗㅑ") ? "아" : "어")
    }

    // MARK: - 통째로 바꾸는 말

    private static let wholeCasualList: [(String, String)] = [
        ("감사합니다", "고마워"), ("감사드립니다", "고마워"), ("감사해요", "고마워"), ("고맙습니다", "고마워"), ("고마워요", "고마워"),
        ("죄송합니다", "미안해"), ("죄송해요", "미안해"), ("미안합니다", "미안해"), ("미안해요", "미안해"),
        ("안녕하세요", "안녕"), ("안녕하십니까", "안녕"), ("부탁합니다", "부탁해"), ("부탁드립니다", "부탁해"), ("부탁드려요", "부탁해"), ("부탁해요", "부탁해"),
        ("환영합니다", "환영해"), ("축하합니다", "축하해"), ("축하드립니다", "축하해"), ("축하해요", "축하해"), ("실례합니다", "실례할게"),
        ("아니요", "아니"), ("아니오", "아니"), ("아닙니다", "아니야"), ("아니에요", "아니야"), ("그렇습니다", "그래"), ("그래요", "그래"), ("맞습니다", "맞아"), ("맞아요", "맞아"),
        ("알겠습니다", "알겠어"), ("알겠어요", "알겠어"), ("모르겠습니다", "모르겠어"), ("됐습니다", "됐어"), ("글쎄요", "글쎄"), ("그럼요", "그럼"), ("물론이죠", "물론이지"),
        ("오세요", "와"), ("가세요", "가"), ("보세요", "봐"), ("주세요", "줘"), ("하세요", "해"), ("마세요", "마"), ("계세요", "있어"), ("드세요", "먹어"), ("주무세요", "자"),
        ("오십시오", "와"), ("가십시오", "가"), ("보십시오", "봐"), ("주십시오", "줘"), ("하십시오", "해"), ("마십시오", "마"),
    ]
    private static let wholeCasual = Dictionary(wholeCasualList, uniquingKeysWith: { a, _ in a })
    private static let wholePolite: [String: String] = [
        "고마워": "고마워요", "미안해": "미안해요", "안녕": "안녕하세요", "아니야": "아니에요", "그래": "그래요", "맞아": "맞아요",
        "알겠어": "알겠어요", "글쎄": "글쎄요", "아닙니다": "아니에요", "그렇습니다": "그래요", "맞습니다": "맞아요", "알겠습니다": "알겠어요",
    ]

    /// ㄹ 이 빠진 꼴 ("-ㅂ니다" · "-세요" 앞). 글자만으로는 못 가르는 것(삽 · 팝 · 이릅)은 값이 없다 → 건드리지 않는다.
    /// 긴 것부터 본다
    private static let lDrop: [(String, String?)] = {
        let raw: [(String, String?)] = [
            ("아", "알아"), ("만드", "만들어"), ("드", "들어"), ("노", "놀아"), ("여", "열어"), ("머", "멀어"), ("기", "길어"), ("우", "울어"), ("부", "불어"),
            ("흔드", "흔들어"), ("느", "늘어"), ("푸", "풀어"), ("다", "달아"), ("매다", "매달아"), ("거", "걸어"), ("파", nil), ("사", nil), ("빠", "빨아"),
            ("조", "졸아"), ("도", "돌아"), ("모", "몰아"), ("나", nil), ("가", nil), ("주", nil), ("지", nil), ("보", nil), ("서", nil), ("자", nil),
            ("타", nil), ("차", nil), ("하", nil), ("오", nil)]
        // 길이 내림차순, 같은 길이는 적은 차례 그대로 (실험 코드의 안정 정렬과 같게)
        return raw.enumerated().sorted { a, b in
            a.element.0.count != b.element.0.count ? a.element.0.count > b.element.0.count : a.offset < b.offset
        }.map(\.element)
    }()
    /// 앞말에 상관없이 ㄹ 이 빠진 것이 분명한 것
    private static let lSure: Set<String> = ["아", "만드", "흔드", "노", "여", "머", "매다"]

    /// "이" 로 끝나지만 "명사 + 이다" 가 아닌 어간
    private static let iVerb = ["보이", "먹이", "높이", "줄이", "속이", "움직이", "기울이", "끓이", "죽이", "붙이", "들이", "쓰이", "놓이", "쌓이", "모이", "숙이", "녹이", "보이",
                                "쓰이", "섞이", "묶이", "깎이", "닦이", "꼬이", "트이", "덮이", "잡히", "막히", "밝히", "읽히", "먹히", "닫히", "묻히", "부딪히", "앉히", "입히",
                                "식히", "익히", "굳히", "좁히", "넓히", "눕히", "망치", "고치", "마치", "바치", "미치", "외치", "가르치", "다치", "닥치", "지치", "펼치", "놓치",
                                "해치", "훔치", "무찌르", "버리", "가리", "기다리", "달리", "걸리", "내리", "돌리", "들리", "말리", "밀리", "살리", "알리", "열리", "올리", "울리",
                                "풀리", "드리", "때리", "빌리", "어울리", "흘리", "느끼", "아끼", "끼", "지", "치", "피", "이기", "즐기", "남기", "맡기", "옮기", "숨기", "생기",
                                "챙기", "당기", "섬기", "넘기", "웃기", "비기", "잠기", "안기", "쫓기", "빼앗기", "마시", "모시", "가지", "던지", "지키", "시키", "키", "삼키",
                                "떨어지", "사라지", "쓰러지", "무너지", "빠지", "커지", "넘어지", "알려지", "만들어지", "이루어지", "해지", "여기", "되풀이하", "다니", "지니"]
    /// "요" 로 끝나지만 해요체가 아닌 낱말
    private static let notYo = ["필요", "중요", "주요", "수요", "개요", "동요", "강요", "소요", "가요제", "불필요"]

    /// 명사 + 이다. 받침이 있으면 이야 · 이에요, 없으면 야 · 예요
    private static func copula(_ noun: String, polite: Bool) -> String? {
        guard let c = noun.last, han(c) else { return nil }
        let closed = dec(c).jong != " "
        if polite { return noun + (closed ? "이에요" : "예요") }
        return noun + (closed ? "이야" : "야")
    }

    /// '갑니다' → '가'. 뒤 `n` 글자를 뗀 마지막 글자에서 받침 ㅂ 을 뗀다. ㅂ 이 아니면 nil
    private static func stemBeforeB(_ word: String, _ n: Int) -> String? {
        let body = cut(word, n)
        guard let c = body.last, han(c) else { return nil }
        let (cho, jung, jong) = dec(c)
        return jong == "ㅂ" ? cut(body, 1) + String(comp(cho, jung)) : nil
    }

    /// 받침 없는 어간을 -아/어 꼴로. ㄹ 이 빠졌을 수 있는 것은 표에 있을 때만
    private static func verbFromVowelStem(_ stem: String) -> String? {
        if stem == "사" || stem == "파" { return nil }        // 사다/살다 · 파다/팔다 — 글자만으로는 못 가른다
        for (k, v) in lDrop {
            guard let v else { continue }
            if stem == k || (stem.hasSuffix(k) && lSure.contains(k)) { return cut(stem, k.count) + v }
        }
        return aForm(stem)
    }

    // MARK: - 문장 끝 어절 하나

    private static let honor: [(String, String)] = [
        ("하셨", "했"), ("하시", "하"), ("주셨", "줬"), ("주시", "주"), ("오셨", "왔"), ("오시", "오"), ("가셨", "갔"), ("가시", "가"),
        ("보셨", "봤"), ("보시", "보"), ("되셨", "됐"), ("되시", "되"), ("계셨", "있었"), ("계시", "있"), ("이셨", "이었"), ("이시", "이")]

    /// 높임의 -시- 를 뺀다: 원하시나요 → 원하나요. 뒤에 어미가 이어질 때만
    private static func plain(_ w: String) -> String {
        let chars = Array(w)
        for (a, b) in honor {
            let ac = Array(a)
            // 마지막으로 나오는 자리
            var at = -1
            var i = chars.count - ac.count
            while i >= 0 {
                if Array(chars[i..<(i + ac.count)]) == ac { at = i; break }
                i -= 1
            }
            guard at >= 0 else { continue }
            // "하시" 는 어절 안 어디서나, 나머지 짧은 동사는 어절 맨 앞에서만 (성가시고 · 다가오시 를 건드리지 않게)
            let next = at + ac.count
            if (at == 0 || ac[0] == "하"), ac[0] != "이", next < chars.count, among(chars[next], "나는어었겠죠지네군") {
                return String(chars[..<at]) + b + String(chars[next...])
            }
        }
        return w
    }

    /// 문장 끝 어절 하나 → 반말. 못 바꾸면 nil
    static func casualWord(_ w: String) -> String? {
        let p = plain(w)
        var out = p != w ? (casualWordCore(p) ?? p) : casualWordCore(w)
        if let o = out, o.hasSuffix("되어") { out = cut(o, 2) + "돼" }
        if let o = out, o.hasSuffix("하여") { out = cut(o, 2) + "해" }
        return out
    }

    private static func casualWordCore(_ w: String) -> String? {
        if w == "입니다" || w == "입니까" || w == "이에요" { return "이야" }     // 영어 낱말 뒤에 붙은 것 (Glalie입니다)
        if w == "예요" { return "야" }
        for (k, v) in [("싶으신가요", "싶어"), ("계신가요", "있어"), ("으신가요", "은가")] where w.hasSuffix(k) {
            return cut(w, k.count) + v
        }
        if let v = wholeCasual[w] { return v }
        for (k, v) in wholeCasualList where k.count >= 4 && w.hasSuffix(k) {
            return cut(w, k.count) + v
        }
        // ── 합쇼체
        if w.hasSuffix("습니다") || w.hasSuffix("습니까") { return aForm(cut(w, 3)) }
        if w.hasSuffix("ㅂ니다") { return nil }
        if (w.hasSuffix("니다") || w.hasSuffix("니까")), w.count >= 3 {
            if w.hasSuffix("겁니다") || w.hasSuffix("겁니까") { return cut(w, 3) + "거야" }
            if w.hasSuffix("십니다") || w.hasSuffix("십니까") { return nil }       // 높임말은 건드리지 않는다
            guard let stem = stemBeforeB(w, 2) else { return nil }
            if stem.hasSuffix("아니") { return stem + "야" }
            if stem.hasSuffix("이"), !ends(stem, iVerb) {
                return stem.count > 1 ? copula(cut(stem, 1), polite: false) : nil
            }
            return verbFromVowelStem(stem)
        }
        if w.hasSuffix("십시오") || w.hasSuffix("세요") {
            let stem = w.hasSuffix("십시오") ? cut(w, 3) : cut(w, 2)
            if stem.hasSuffix("으") { return aForm(cut(stem, 1)) }
            if stem.hasSuffix("이"), !ends(stem, iVerb) {
                return stem.count > 1 ? copula(cut(stem, 1), polite: false) : nil   // 누구세요 · 학생이세요
            }
            return stem.isEmpty ? nil : verbFromVowelStem(stem)
        }
        if w.hasSuffix("시다"), w.count >= 3 {                                    // 갑시다 → 가자
            if w.hasSuffix("읍시다") { return cut(w, 3) + "자" }
            return stemBeforeB(w, 2).map { $0 + "자" }
        }
        // ── 해요체
        if w.hasSuffix("요"), w.count >= 2, !ends(w, notYo) {
            let b = cut(w, 1)
            if b.hasSuffix("이에") { return copula(cut(b, 2), polite: false) }
            if b.hasSuffix("거예") || b.hasSuffix("거에") { return cut(b, 1) + "야" }
            if b.hasSuffix("예") { return copula(cut(b, 1), polite: false) }
            if b.hasSuffix("죠") { return cut(b, 1) + "지" }
            if b.hasSuffix("이") { return b.count > 1 ? cut(b, 1) : nil }           // 물이요 → 물
            if let c = b.last, dec(c).jong != " " {                                // 받침 뒤의 "요" 는 어미가 아닐 때가 많다 — 분명한 것만
                let sure = ends(b, ["군", "거든", "걸", "는걸", "잖", "잠깐만", "제발", "정말", "다면", "으면", "넌", "건", "다음", "은", "는", "만", "들"])
                return sure && (b.count >= 2 || ["넌", "건", "난"].contains(b)) ? b : nil
            }
            return b
        }
        if w.hasSuffix("죠") { return cut(w, 1) + "지" }
        return nil
    }

    private static let politeAdj: [String: String] = [
        "다르다": "달라요", "아프다": "아파요", "크다": "커요", "좋다": "좋아요", "많다": "많아요", "같다": "같아요", "싫다": "싫어요",
        "쉽다": "쉬워요", "어렵다": "어려워요", "그렇다": "그래요", "괜찮다": "괜찮아요", "멋지다": "멋져요", "예쁘다": "예뻐요", "기쁘다": "기뻐요"]
    /// "-자" 로 끝나지만 권하는 말이 아닌 낱말
    private static let notLetUs: Set<String> = ["과자", "피자", "의자", "모자", "여자", "남자", "감자", "부자", "효자", "제자", "왕자", "기자", "투자", "글자", "숫자", "그림자", "상자"]

    /// 문장 끝 어절 하나 → 해요체. 못 바꾸면 nil
    static func politeWord(_ w: String) -> String? {
        if let v = wholePolite[w] { return v }
        if w == "입니다" || w == "입니까" { return "이에요" }
        if ends(w, ["감사합니다", "죄송합니다", "환영합니다", "부탁드립니다", "축하합니다", "실례합니다"]) || ends(w, ["세요", "까요", "죠"]) {
            return nil                                                             // 점원이 쓰는 인사 · 이미 해요체
        }
        if w.hasSuffix("십시오") { return cut(w, 3) + "세요" }
        if ends(w, ["니다", "니까", "시다"]) {
            guard let c = casualWord(w) else { return nil }
            if w.hasSuffix("시다") {                                               // 갑시다 → 가요
                return aForm(cut(c, 1)).map { $0 + "요" }
            }
            if c.hasSuffix("거야") { return cut(c, 1) + "예요" }
            if c.hasSuffix("아니야") { return cut(c, 1) + "에요" }
            if c.hasSuffix("이야") { return cut(c, 2) + "이에요" }
            if c.hasSuffix("야"), w.hasSuffix("입니다") || w.hasSuffix("입니까") { return cut(c, 1) + "예요" }
            return c + "요"
        }
        if w.hasSuffix("요") { return nil }
        // ── 반말 → 해요체 (끝이 분명한 것만)
        if ends(w, ["위해", "대해", "통해", "인해", "향해", "비해", "의해"]) { return nil }   // 조사처럼 쓰이는 말 (필요를 위해! → 위해요! 가 아니다)
        if ["해", "돼", "봐", "줘"].contains(w) { return w + "요" }                 // "와" 는 감탄일 때가 많아 뺀다 (와! → 와요!)
        if w == "뭐야" || w == "누구야" { return cut(w, 1) + "예요" }
        if w == "아니야" { return "아니에요" }
        if let v = politeAdj[w] { return v }
        guard w.count >= 2, let lastC = w.last, han(lastC) else { return nil }
        if ends(w, ["겠지", "았지", "었지", "했지", "였지"]) { return cut(w, 1) + "죠" }
        if ends(w, ["가자", "하자", "보자"]), !notLetUs.contains(w) {
            return aForm(cut(w, 1)).map { $0 + "요" }
        }
        if ends(w, ["돌아와", "나와", "들어와", "따라와", "나가", "떠나", "반가워", "고마워", "어려워", "무서워", "즐거워", "아쉬워", "쉬워", "놀라워", "부러워"]), w != "나와" {
            return w + "요"
        }
        if w.hasSuffix("거야") { return cut(w, 1) + "예요" }
        if w.hasSuffix("이야"), w.count >= 3 { return cut(w, 2) + "이에요" }
        if w.hasSuffix("구나"), w.count >= 3 { return cut(w, 2) + "군요" }          // 왔구나 → 왔군요 (왔구나요 가 아니다)
        if ends(w, ["했어", "았어", "었어", "였어", "겠어", "있어", "없어", "같아", "좋아", "싶어", "않아", "몰라", "알아", "해", "돼", "봐", "줘",
                    "할게", "줄게", "갈게", "볼게", "을게", "할래", "네", "군", "는데", "은데", "ㄴ데", "거든", "잖아", "을까", "할까", "일까"]) {
            return !w.hasSuffix("군") || w.count > 2 ? w + "요" : nil
        }
        let chars = Array(w)
        if w.hasSuffix("다"), dec(chars[chars.count - 2]).jong == "ㅆ" { return cut(w, 1) + "어요" }   // 했다 · 끝났다 · 있다 · 하겠다
        if w.hasSuffix("이다"), w.count >= 3 { return copula(cut(w, 2), polite: true) }
        if w.hasSuffix("한다") { return cut(w, 2) + "해요" }
        if w.hasSuffix("없다") { return cut(w, 1) + "어요" }
        if w.hasSuffix("는다") { return aForm(cut(w, 2)).map { $0 + "요" } }
        return nil
    }

    // MARK: - 글 전체

    /// 어절이 어느 말투로 끝났나
    enum Style { case formal, polite, other }

    static func styleOf(_ w: String) -> Style {
        if ends(w, ["습니다", "습니까", "시오"]) { return .formal }
        if ends(w, ["니다", "니까", "시다"]), w.count >= 3 {
            let chars = Array(w)
            if dec(chars[chars.count - 3]).jong == "ㅂ" { return .formal }
        }
        if (w.hasSuffix("요") && !ends(w, notYo)) || w.hasSuffix("죠") { return .polite }
        return .other
    }

    private static func rx(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression {
        // 무늬는 전부 이 파일에 적힌 것이라 틀리면 개발 중에 바로 드러난다
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: p, options: o)
    }

    private static func sub(_ r: NSRegularExpression, _ s: String, _ template: String) -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    /// 걸린 자리마다 함수로 바꾼다. `f` 가 받는 것: 전체와 묶음들
    private static func sub(_ r: NSRegularExpression, _ s: String, _ f: ([String]) -> String) -> String {
        let ns = s as NSString
        var out = "", at = 0
        for m in r.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at))
            let groups = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
            out += f(groups)
            at = m.range.location + m.range.length
        }
        out += ns.substring(from: at)
        return out
    }

    private static func found(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// 문장(절) 끝의 한글 덩어리. 뒤에 닫는 태그 · 따옴표가 올 수 있고, 그다음이 문장부호이거나 글의 끝이다
    private static let end = rx("([가-힣]+)(?=(?:</[a-zA-Z]+>)?[\"'”’」』)\\]]*(?:[.!?…~♪,:;\\-]|\\z))")

    /// 문장 끝 어절마다 `word` 를 댄다. 돌려주는 것: (바뀐 글, 바꾼 수)
    static func restyle(_ text: String, _ word: (String) -> String?) -> (text: String, done: Int) {
        restyle(text, at: end, word)
    }

    private static func restyle(_ text: String, at ends: NSRegularExpression, _ word: (String) -> String?) -> (text: String, done: Int) {
        var done = 0
        let out = sub(ends, text) { g in
            let w = g[1]
            if let new = word(w), !new.isEmpty, new != w { done += 1; return new }
            return w
        }
        return (out, done)
    }

    /// 글의 문장 끝들이 어느 말투인가 (재 보는 데 쓴다)
    static func endings(_ text: String) -> [Style] {
        let ns = text as NSString
        return end.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { styleOf(ns.substring(with: $0.range(at: 1))) }
    }

    private typealias Rule = (NSRegularExpression, String)
    private static func rules(_ list: [(String, String)]) -> [Rule] { list.map { (rx($0.0), $0.1) } }

    /// 대명사: 반말에는 "당신" 과 "저" 가 어울리지 않는다
    private static let pronounCasual = rules([
        ("(?<![가-힣])당신들은", "너희는"), ("(?<![가-힣])당신들이", "너희가"), ("(?<![가-힣])당신들의", "너희"), ("(?<![가-힣])당신들", "너희"),
        ("(?<![가-힣])당신은", "넌"), ("(?<![가-힣])당신이", "네가"), ("(?<![가-힣])당신의 ", "네 "), ("(?<![가-힣])당신을", "널"),
        ("(?<![가-힣])당신에게", "너에게"), ("(?<![가-힣])당신도", "너도"), ("(?<![가-힣])당신과", "너와"), ("(?<![가-힣])당신한테", "너한테"),
        ("(?<![가-힣])당신 (?=[가-힣])(?!혼자|같|말고|없이|때문|역시|또한|정말|도대체|스스로|자신)", "네 "),
        ("(?<![가-힣])당신(?![가-힣])", "너"),
        ("죄송하지만", "미안하지만"), ("죄송한데", "미안한데"), ("(?<![가-힣])것이야", "거야"),
        ("(?<![가-힣])저는(?![가-힣])", "나는"), ("(?<![가-힣])제가(?![가-힣])", "내가"), ("(?<![가-힣])저를(?![가-힣])", "나를"),
        ("(?<![가-힣])저도(?![가-힣])", "나도"), ("(?<![가-힣])저의 ", "내 "), ("(?<![가-힣])저에게", "나에게"), ("(?<![가-힣])저한테", "나한테"),
        ("(?<![가-힣])저희(?=[는가를의도 ])", "우리"), ("(?<![가-힣])제 (?=[가-힣])", "내 "),
    ])

    /// 반말인데 남는 높임 · 겸양. 흔하고 분명한 꼴만 (마시는 · 성가신 같은 낱말을 건드리지 않게 어간을 적어 둔다).
    /// 가운데의 `으셨` 은 앞 모음을 봐야 해서 따로 한다 (찾으셨 → 찾았 · 읽으셨 → 읽었)
    private static let humbleCasualA = rules([
        ("해 드릴", "해 줄"), ("해드릴", "해줄"), ("(보여|보내|알려|도와|전해|가져다|만들어|찾아|돌려)\\s?드리", "$1주"), ("(?<![가-힣])드릴게", "줄게"),
        ("(?<![가-힣])드릴까", "줄까"), ("(?<![가-힣])드리겠", "주겠"), ("보시다시피", "보다시피"), ("아시다시피", "알다시피"),
        ("하시면", "하면"), ("하시는", "하는"), ("하시겠", "하겠"), ("하셔서", "해서"), ("하셨", "했"), ("하신(?![가-힣])", "한"), ("하실(?![가-힣])", "할"),
        ("주시면", "주면"), ("주시겠", "주겠"), ("주셔서", "줘서"), ("주셨", "줬"), ("주신(?![가-힣])", "준"), ("주실(?![가-힣])", "줄"),
        ("(?<![가-힣])(나아|돌아|들어|찾아|올라|내려|다가)?가시는", "$1가는"), ("(?<![가-힣])(돌아|들어|찾아|올라|내려|다가)?오신 ", "$1온 "),
        ("(?<![가-힣])계시는", "있는"), ("(?<![가-힣])계신(?![가-힣])", "있는"), ("(있|없)으신가", "$1나"), ("(?<![가-힣])(있|없)은가(?![가-힣])", "$1나"),
        ("(?<![가-힣])저와", "나와"), ("으시면", "으면"),
    ])
    private static let honoredPast = rx("([가-힣])으셨")
    private static let humbleCasualB = rules([
        ("으신가", "은가"),
        ("(?<![가-힣])제게", "내게"), ("(?<![가-힣])저희", "우리"), ("(?<![가-힣])당신(?=[가-힣])", "너"),
    ])

    /// 해요체인데 남는 반말 대명사 · 호칭 (점원)
    private static let pronounPolite = rules([
        ("(?<![가-힣])(너는|넌|네가) ", ""), ("(?<![가-힣])너의 ", "손님의 "), ("(?<![가-힣])네 (?=[가-힣])", "손님의 "), ("(?<![가-힣])너(?=[를와에한도])", "손님"),
        ("(?<![가-힣])널(?![가-힣])", "손님을"), ("(?<![가-힣])나는(?![가-힣])", "저는"), ("(?<![가-힣])내가(?![가-힣])", "제가"), ("(?<![가-힣])내 (?=[가-힣])", "제 "),
        ("(?<![가-힣])나에게", "저에게"), ("(?<![가-힣])나를(?![가-힣])", "저를"), ("(?<![가-힣])나와 ", "저와 "), ("(?<![가-힣])나도(?![가-힣])", "저도"),
        ("(?<![가-힣])나한테", "저한테"), (",\\s*자기야", ""), ("(?<![가-힣])자기야[,!]?\\s*", ""),
        ("다시 와(?=[.!?…]|$)", "다시 와요"),
    ])

    /// 격식 화자: 자기를 낮추고 상대를 "당신" 으로
    private static let pronounFormal = rules([
        ("(?<![가-힣])나는(?![가-힣])", "저는"), ("(?<![가-힣])내가(?![가-힣])", "제가"), ("(?<![가-힣])내 (?=[가-힣])", "제 "),
        ("(?<![가-힣])나에게", "저에게"), ("(?<![가-힣])나를(?![가-힣])", "저를"), ("(?<![가-힣])너에게", "당신에게"),
        ("(?<![가-힣])(너는|넌)(?![가-힣])", "당신은"), ("(?<![가-힣])네가(?![가-힣])", "당신이"), ("다시 와(?=[.!?…]|$)", "다시 와요"),
    ])

    /// 가족이 부르는 말: 번역기가 연인 호칭으로 옮긴 것
    private static let addressFamily = rules([
        ("(?<![가-힣])자기야", "얘야"), ("(?<![가-힣])자기(?=[,!.? ]|$)", "얘야"), ("(?<![가-힣])여보(?![가-힣])", "얘야"),
        ("(?<![가-힣])허니(?![가-힣])", "얘야"), ("(?<![가-힣])베이비(?![가-힣])", "얘야"), ("(?<![가-힣])달링(?![가-힣])", "얘야"),
        ("(?<![가-힣])내 사랑(?![가-힣])", "얘야"), ("(?<![가-힣])애인(?=[,!.?]|$)", "얘야"),
    ])

    private static let butMid = rx("([가-힣]+)니다만")

    /// 합쇼체 · 해요체 → 반말
    static func toCasual(_ text: String) -> (text: String, done: Int) {
        // …습니다만 → …지만 · 합니다만 → 하지만 (문장 가운데라 문장 끝 규칙이 닿지 않는다)
        let mid = sub(butMid, text) { g in
            let w = g[1]
            if w.hasSuffix("습") { return cut(w, 1) + "지만" }
            guard let c = w.last else { return g[0] }
            let (cho, jung, jong) = dec(c)
            return jong == "ㅂ" ? cut(w, 1) + String(comp(cho, jung)) + "지만" : g[0]
        }
        var (out, done) = restyle(mid, casualWord)
        for (r, t) in pronounCasual + humbleCasualA { out = sub(r, out, t) }
        out = sub(honoredPast, out) { g in
            guard let c = g[1].first else { return g[0] }
            return g[1] + (among(dec(c).jung, "ㅏㅗ") ? "았" : "었")
        }
        for (r, t) in humbleCasualB { out = sub(r, out, t) }
        return (out, done)
    }

    /// 합쇼체 · 반말 → 해요체
    static func toPolite(_ text: String) -> (text: String, done: Int) {
        var (out, done) = restyle(text, politeWord)
        for (r, t) in pronounPolite { out = sub(r, out, t) }
        return (out, done)
    }

    /// 격식: 합쇼체를 만드는 규칙은 없다. 번역기가 낸 합쇼체는 두고, 섞여 나온 반말 · 한다체만 해요체로 올린다
    /// (합쇼 + 해요 는 자연스럽게 섞인다)
    static func toFormal(_ text: String) -> (text: String, done: Int) {
        var (out, done) = restyle(text) { styleOf($0) == .formal ? nil : politeWord($0) }
        for (r, t) in pronounFormal { out = sub(r, out, t) }
        return (out, done)
    }

    // MARK: - 한다체 (나레이션)

    // 화자가 없는 글 — 시스템 알림 · 도감 · 기술과 도구 설명 · 지문 — 은 "얻었습니다!" 가 아니라 "얻었다!" 로 적는다
    // (사용자 2026-12-04). 본가 한국어판도 그렇게 적는다.
    // 평서문의 합쇼체 · 해요체만 바꾼다. 묻는 말(저장하시겠습니까?)과 시키는 말(진행하십시오)은 그대로 둔다.
    // 이 부분은 실험 코드에 없다 — 여기서 처음 만들었다

    /// 받침 있는 어간의 형용사. 여기 없으면 동사로 보고 "-는다" 를 붙인다 (먹습니다 → 먹는다 · 좋습니다 → 좋다)
    private static let adjClosed = ["좋", "많", "싫", "옳", "괜찮", "귀찮", "작", "높", "낮", "같", "깊", "넓", "좁", "짧", "굵", "얇", "밝", "맑", "젊", "검", "붉",
                                    "싶", "없", "맞", "낫"] + bIrr.filter { !["눕", "굽", "지루하"].contains($0) }
    /// 받침 없는 어간의 형용사 (큽니다 → 크다). 여기 없으면 동사로 보고 "-ㄴ다" 를 붙인다 (갑니다 → 간다)
    private static let adjOpen = ["크", "빠르", "다르", "나쁘", "예쁘", "바쁘", "아프", "기쁘", "슬프", "느리", "비싸", "싸", "고프", "게으르", "푸르", "흐리", "여리", "어리",
                                  "뛰어나", "드세", "거세", "희", "차", "짜"]
    /// "-하다" 형용사 (필요합니다 → 필요하다). 여기 없으면 동사로 본다 (사용합니다 → 사용한다)
    private static let adjHada = ["필요", "중요", "가능", "불가능", "강", "약", "유명", "위험", "안전", "충분", "부족", "다양", "특별", "독특", "비슷", "동일", "유사", "완벽",
                                  "강력", "거대", "풍부", "희귀", "단단", "튼튼", "조용", "온순", "흉포", "민첩", "영리", "똑똑", "용감", "친절", "행복", "불행", "유용",
                                  "유리", "불리", "깨끗", "정확", "확실", "분명", "편리", "불편", "훌륭", "대단", "굉장", "엄청", "이상", "신기", "신비", "궁금", "건강",
                                  "무사", "따뜻", "시원", "차분", "침착", "난폭", "포악", "잔인", "사악", "순수", "순진", "온화", "섬세", "예민", "민감", "둔감", "둔",
                                  "날렵", "딱딱", "촉촉", "축축", "미끈", "끈적", "투명", "선명", "화려", "사랑스", "평화", "고요", "쓸쓸",
                                  "심각", "복잡", "단순", "간단", "곤란", "어색", "익숙", "능숙", "서투", "탁월", "우수", "열등", "동등", "적합", "적절", "부적절",
                                  "무한", "유일", "고유", "특이", "기묘", "묘", "괴상", "수상", "상당", "막강", "치명", "적당", "무해",
                                  "유해", "위대", "영원", "불안", "불안정", "안정", "당연", "마땅", "합당", "타당", "가득", "넉넉", "풍족", "빈약", "희박", "흔",
                                  "미약", "미미", "막대", "방대", "광대", "협소", "긴밀", "밀접", "용이", "지독", "혹독", "가혹", "극심", "강인", "연약", "허약", "병약", "쇠약",
                                  "건장", "장대", "웅장", "신성", "신선", "청결", "불결", "끔찍", "무시무시", "으스스", "섬뜩", "오싹", "황홀", "매혹", "매력", "유별"]

    /// 한 글자짜리("강" · "약")는 어간이 꼭 그것일 때만 — 절약합니다 · 보강합니다 는 동사다
    private static func isHadaAdj(_ base: String) -> Bool {
        adjHada.contains { $0.count == 1 ? base == $0 : base.hasSuffix($0) }
    }

    /// 인사 · 정형구는 나레이션에서도 그대로 둔다
    private static let keepPolite = ["감사합니다", "감사드립니다", "죄송합니다", "환영합니다", "부탁합니다", "부탁드립니다", "축하합니다", "축하드립니다", "실례합니다", "고맙습니다"]

    /// 문장 끝 어절 하나 → 한다체. 평서문만. 못 바꾸면 nil
    static func plainWord(_ w: String) -> String? {
        if w == "입니다" || w == "이에요" { return "이다" }           // 영어 낱말 뒤에 붙은 것 (Glalie입니다)
        if w == "예요" { return "다" }
        if ends(w, keepPolite) { return nil }
        let chars = Array(w)
        if w.hasSuffix("습니다") {
            let stem = cut(w, 3)
            guard let c = stem.last, han(c) else { return nil }
            if dec(c).jong == "ㅆ" || ends(stem, adjClosed) { return stem + "다" }     // 얻었습니다 → 얻었다 · 있습니다 → 있다 · 좋습니다 → 좋다
            return stem + "는다"                                                       // 먹습니다 → 먹는다 · 않습니다 → 않는다
        }
        if w.hasSuffix("니다"), w.count >= 3 {
            if w.hasSuffix("십니다") { return nil }                                    // 높임말은 건드리지 않는다
            guard let stem = stemBeforeB(w, 2) else { return nil }
            if stem.hasSuffix("아니") { return stem + "다" }
            if stem.hasSuffix("이"), !ends(stem, iVerb) {                              // 명사 + 이다
                let noun = cut(stem, 1)
                guard let c = noun.last else { return "이다" }
                return noun + (dec(c).jong != " " ? "이다" : "다")
            }
            if stem.hasSuffix("하") {
                let base = cut(stem, 1)
                return isHadaAdj(base) ? stem + "다" : base + "한다"                // 필요합니다 → 필요하다 · 사용합니다 → 사용한다
            }
            if stem == "기" { return "길다" }                                          // ㄹ 이 빠진 형용사
            if stem == "머" { return "멀다" }
            if stem.hasSuffix("힘드") { return cut(stem, 1) + "들다" }
            if stem.hasSuffix("드무") { return cut(stem, 1) + "물다" }                  // 드뭅니다 → 드물다
            if stem.hasSuffix("가느") { return cut(stem, 1) + "늘다" }
            if ends(stem, adjOpen) { return stem + "다" }                              // 큽니다 → 크다
            guard let c = stem.last, han(c) else { return nil }
            let (cho, jung, _) = dec(c)
            return cut(stem, 1) + String(comp(cho, jung, "ㄴ")) + "다"                 // 갑니다 → 간다 · 만듭니다 → 만든다 · 됩니다 → 된다
        }
        // ── 해요체: 되돌릴 수 있는 꼴만
        if w.hasSuffix("어요"), chars.count >= 3 {
            let c = chars[chars.count - 3]
            if han(c), dec(c).jong == "ㅆ" || c == "없" { return cut(w, 2) + "다" }      // 시작됐어요 → 시작됐다 · 있어요 → 있다
            return nil
        }
        if w == "아니에요" { return "아니다" }
        if w.hasSuffix("이에요"), chars.count > 3 { return cut(w, 3) + "이다" }
        if w.hasSuffix("예요"), chars.count > 2 { return cut(w, 2) + "다" }              // 거예요 → 거다
        if w.hasSuffix("해요") {
            let base = cut(w, 2)
            return isHadaAdj(base) ? base + "하다" : base + "한다"
        }
        if w.hasSuffix("돼요") { return cut(w, 2) + "된다" }
        return nil
    }

    /// 한다체로 바꿀 문장 끝. 물음표 앞은 뺀다 — 묻는 말은 그대로 둔다
    private static let endPlain = rx("([가-힣]+)(?=(?:</[a-zA-Z]+>)?[\"'”’」』)\\]]*(?:[.!…~♪,:;\\-]|\\z))")
    /// 형용사 뒤의 "-지 않는다" 는 "-지 않다"
    private static let notAdj = rx("((?:있|없|쉽|어렵|" + (adjClosed + adjOpen + adjHada.map { $0 + "하" }).joined(separator: "|") + ")지[는도만]?) 않는다")

    /// 합쇼체 · 해요체 평서문 → 한다체 (나레이션 · 설명 · 지문)
    static func toPlain(_ text: String) -> (text: String, done: Int) {
        var (out, done) = restyle(text, at: endPlain, plainWord)
        out = sub(notAdj, out, "$1 않다")
        return (out, done)
    }

    // MARK: - 원문을 보고 하는 것

    private static let honorAddress = rx("\\b(your (highness|majesty|grace|excellency|eminence)|thy highness|my (lord|lady|liege|king|queen)|ma'?am|milord|m'?lady)\\b", [.caseInsensitive])
    /// sir: 뒤에 이름이 이어지면(Sir Turon) 부르는 말이 아니라 칭호다
    private static let sirAddress = rx("\\b[Ss]ir\\b(?!\\s+[A-Z])")

    /// 줄에 상대를 높여 부르는 말이 있나. 있으면 그 줄은 화자의 기본 말투로 바꾸지 않는다 (병사가 대장에게 한 Sir!)
    static func honorificLine(_ source: String) -> Bool {
        found(honorAddress, source) || found(sirAddress, source)
    }

    private static let highness = rx("\\b(your|thy) highness\\b", [.caseInsensitive])
    private static let majesty = rx("\\bmajesty\\b", [.caseInsensitive])
    private static let yourMajesty = rx("\\byour majesty\\b", [.caseInsensitive])
    private static let highnessAside = rx(",\\s*(your|thy) highness\\s*,", [.caseInsensitive])
    private static let toJeonha = rx("(?<![가-힣])(귀하|폐하)")
    private static let toPyeha = rx("(?<![가-힣])(귀하|전하)")
    private static let jeonhaTopic = rx("(?<![가-힣])전하께서는 ")

    /// 번역기는 Your Highness 를 귀하 · 폐하 로 섞어 낸다. 원문을 보고 하나로 맞춘다 (Highness → 전하 · Majesty → 폐하)
    static func honorificTerms(_ text: String, source: String) -> String {
        if found(highness, source), !found(majesty, source) {
            var out = sub(toJeonha, text, "전하")
            if found(highnessAside, source) { out = sub(jeonhaTopic, out, "전하, ") }
            return out
        }
        if found(yourMajesty, source) { return sub(toPyeha, text, "폐하") }
        return text
    }

    private static let petName = rx("\\b(baby|honey|sweetie|sweetheart|darling|dearie?|hun)\\b", [.caseInsensitive])

    /// 가족이 아이를 부르는 말 (honey → 얘야). 원문에 그런 말이 있을 때만
    static func familyAddress(_ text: String, source: String) -> String {
        guard found(petName, source) else { return text }
        var out = text
        for (r, t) in addressFamily { out = sub(r, out, t) }
        return out
    }
}
