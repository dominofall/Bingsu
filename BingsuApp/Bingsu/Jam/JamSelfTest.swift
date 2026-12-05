#if DEBUG
import Foundation
import Translation
import NaturalLanguage

/// 디버그 자가 테스트 (`BINGSU_SELFTEST=1`, 앱을 켤 때 한 번). 결과는 `[Jam] selftest …` 로그.
/// 실측에서 터진 것들을 그대로 사례로 넣었다:
/// 제어 기호 삭제 · 맥락 누출 · 말투 바뀜 · 문장 축약 · 사람이 고친 것 덮어쓰기.
enum JamSelfTest {
    /// `DishPrefsStore` 가 `@MainActor` 라 여기도 메인에서 돈다. 부르는 자리(`BingsuApp` 의 `.task`)도 메인이다
    @MainActor
    static func run() {
        var fails = 0, checks = 0
        func check(_ c: Bool, _ what: String) {
            checks += 1
            if !c { fails += 1; NSLog("[Jam] selftest FAIL \(what)") }
        }

        // MARK: 제어 기호 — 문자 단위로 잡는가 (정규식으로 짰다가 통째로 먹지 않았다)
        check(JamCheck.codes("(스왑 스타일)\\n 씨앗이 심어졌다") == ["\\n"], "글자로 든 \\n 을 잡는다")
        check(JamCheck.codes("\\c[1]START\\c[0]") == ["\\c[…]", "\\c[…]"], "\\c[1] 두 개를 잡는다")
        check(JamCheck.codes("\\b말도 안 돼") == ["\\b"], "\\b 를 잡는다")
        check(JamCheck.codes("\\PN 님\\wt[5]") == ["\\PN", "\\wt[…]"], "\\PN 과 \\wt[5]")
        check(JamCheck.codes("기호 없는 글") == [], "기호가 없으면 빈 목록")
        check(JamCheck.breaks("가\\n나\n다") == 2, "글자 \\n 과 진짜 개행을 함께 센다")

        // 그 줄: 머리말과 \n 이 사라진 것을 이제 버린다
        let drafted = "(시노버설 형태)\\n 파란 에너지를 흡수한 후 마법 능력을 얻었습니다."
        let dropped = "파란 에너지를 흡수한 후 마법 능력을 얻었어."
        check(JamCheck.check(dropped, against: drafted, kind: .tone(polite: false))?.reason == "제어 기호 바뀜",
              "제어 기호를 지운 어투 결과를 버린다")

        // MARK: 어투 — 종결어미만 바뀌어야 한다 (4.3)
        let polite = "나는 화석을 찾고 있었는데 대신 트레이너를 얻었어요!"
        check(JamCheck.check("나는 화석을 찾고 있었는데 대신 트레이너를 얻었어!", against: polite, kind: .tone(polite: false)) == nil,
              "어미만 바꾼 것은 받는다")
        check(JamCheck.check("나는 화석을 찾고 있었는데 대신 트레이너를 얻었어요!", against: polite, kind: .tone(polite: false))?.reason == "안 바뀜",
              "그대로면 버린다")
        // 사용자 2026-11-30: 건성으로 판정된 NPC 라면 이렇게 번역되어야 한다. **낱말이 바뀌는 것이 목표다**
        check(JamCheck.check("알았어. 뭐가 필요한데?", against: "알겠습니다. 무엇이 필요하신가요?", kind: .tone(polite: false)) == nil,
              "건성 페르소나로 낱말까지 바뀐 것을 **받는다**")
        // 그런데 문장을 날린 것은 정보가 사라진 것이라 버린다
        check(JamCheck.check("뭐가 필요해?", against: "알겠습니다. 무엇이 필요하신가요?", kind: .tone(polite: false))?
                .reason.hasPrefix("문장 수") == true, "문장을 날린 것은 버린다")
        // 그 줄: 의문이 평서가 되면 뜻이 뒤집힌 것이다
        check(JamCheck.check("포켓몬을 치료해 주세요.", against: "포켓몬을 치료해 드릴까요?", kind: .tone(polite: true))?
                .reason == "문장 종류 바뀜", "의문 → 평서는 버린다")
        check(JamCheck.moods("알겠습니다. 무엇이 필요하신가요?") == [.tell, .ask], "문장 종류 가리기")
        check(JamCheck.moods("기호 없는 한 문장") == [.tell], "끝 기호가 없으면 평서")
        check(JamCheck.moods("와! 정말?") == [.bang, .ask], "감탄과 의문")
        check(JamCheck.moods("얼마를 지불해야 하나요...?") == [.ask], "이어진 끝 기호는 한 경계, 가장 센 것")
        check(JamCheck.moods("그래...") == [.tell], "말줄임만 있으면 평서")
        // 감탄 → 평서는 말투 차이라 허용한다 (다시 판정에서 멀쩡한 변환이 걸렸다)
        check(JamCheck.check("이건 이스탄트 시티의 포켓마트야", against: "이것은 이스탄트 시티에 있는 포켓마트입니다!",
                             kind: .tone(polite: false)) == nil, "감탄 → 평서는 받는다")
        check(JamCheck.polite("정말 크네요!") == true && JamCheck.polite("정말 크네!") == false,
              "존댓말·반말 가리기")

        // MARK: 맥락 누출 (30줄 중 10줄이 프롬프트를 되돌려 줬다)
        check(JamCheck.check("[앞 줄] 여기는 그냥 쓰레기만 있어", against: "여기는 쓰레기뿐이다", kind: .translation)?
                .reason == "준 글이 섞여 들어왔다", "준 글이 섞인 결과를 버린다")

        // MARK: 번역 검수 — 숫자·보호 목록
        check(JamCheck.check("3개를 모았다", against: "5개를 모았다", kind: .translation)?
                .reason.hasPrefix("없던 숫자") == true, "없던 숫자가 생기면 버린다")
        check(JamCheck.check("리자몽이 나타났다", against: "Charmander가 나타났다", kind: .translation, keep: ["Charmander"])?
                .reason == "말이 사라짐: Charmander", "지켜야 할 말이 사라지면 버린다")
        check(JamCheck.check("Charmander가 등장했다", against: "Charmander가 나타났다", kind: .translation, keep: ["Charmander"]) == nil,
              "지켜야 할 말이 살아 있으면 받는다")

        // MARK: 줄여 쓰기 — 짧아지는 것이 목적이라 뒤집는다
        check(JamCheck.check("전기자석파", against: "전기 자석 파동 공격", kind: .shorten(maxChars: 6)) == nil, "칸에 맞게 줄인 것은 받는다")
        check(JamCheck.check("전기 자석 파동 공격들", against: "전기 자석 파동 공격", kind: .shorten(maxChars: 6))?
                .reason.hasPrefix("아직 길다") == true, "아직 길면 버린다")

        // MARK: 번역하지 않을 글 (4.9)
        for s in ["12", "...", "!", "이미 한국어인 문장입니다", "HP", "bag1.png", "https://example.com"] {
            check(JamCheck.skip(s), "거른다: \(s)")
        }
        check(!JamCheck.skip("The rival sneered at you."), "영어 대사는 거르지 않는다")

        // MARK: 사전 — 사람이 고친 것을 덮어쓰지 않는다
        var d = JamDict()
        check(d.put("Hello", .init(t: "안녕", by: .nmt)), "처음 넣기")
        check(!d.put("Hello", .init(t: "안녕", by: .nmt)), "같은 값은 바뀌지 않았다고 본다")
        check(d.put("Hello", .init(t: "안녕하세요", by: .user)), "사람이 고치기")
        check(!d.put("Hello", .init(t: "딴 말", by: .nmt)), "사람이 고친 것은 기계가 덮어쓰지 못한다")
        check(d.lookup("Hello") == "안녕하세요", "조회")

        // 덩어리가 줄보다 먼저
        d.put(chunk: "A\nB", .init(t: ["가", "나"], by: .nmt))
        check(d.lookup("A\nB") == "가\n나", "덩어리 조회")

        // 치환표: 본가로 둔 말은 빼고, 표기가 다른 것만
        d.put(word: "Charmander", .init(t: "Charmander", kind: "포켓몬", canon: true, by: .auto))
        d.put(word: "Auretosk", .init(t: "아우레토스크", kind: "포켓몬", canon: false, by: .user))
        let subs = d.substitutions
        check(subs["Auretosk"] == "아우레토스크" && subs["Charmander"] == nil,
              "치환표에는 창작 이름만 (본가는 원문을 남긴다)")

        // 정할 말 목록: 많이 나온 것부터, 본가와 사람이 정한 것은 빠진다
        d.put(word: "Luxflon", .init(t: "Luxflon", kind: "포켓몬", canon: false, by: .auto, hits: 9))
        d.put(word: "Sparkowl", .init(t: "Sparkowl", kind: "포켓몬", canon: false, by: .auto, hits: 31))
        let todo = d.wordsToDecide.map(\.word)
        check(todo.first == "Sparkowl" && todo.contains("Luxflon") && !todo.contains("Charmander"),
              "정할 말은 빈도순, 본가는 빠진다")

        // MARK: 번역 화면이 쓰는 것들 (3.7) — 화면 자체는 눈으로 보고, **차례와 저장은 여기서 본다**
        var ui = JamDict()
        ui.src = "en"
        ui.put("plain line", .init(t: "그냥 줄", by: .nmt))
        ui.put("doubtful line", .init(t: "의심스러운 줄", by: .nmt, c: 0.9))
        ui.put("a bit doubtful", .init(t: "조금 의심", by: .nmt, c: 0.3))
        ui.put("fixed by hand", .init(t: "사람이 고친 줄", by: .user))
        ui.put(chunk: "two\nlines", .init(t: ["두", "줄"], by: .nmt, c: 0.5))
        // 확실하지 않은 줄이 먼저, 그 안에서는 높은 것부터 (JamListView.rows 와 같은 규칙)
        let ordered = (ui.lines.map { (k: $0.key, c: $0.value.c ?? 0) }
                       + ui.chunks.map { (k: $0.key, c: $0.value.c ?? 0) })
            .sorted { ($0.c, $1.k) > ($1.c, $0.k) }
        check(ordered.first?.k == "doubtful line", "확실하지 않은 줄이 맨 위: \(ordered.first?.k ?? "-")")
        check(ordered.map(\.c) == ordered.map(\.c).sorted(by: >), "확실하지 않은 정도 순서")
        check(ui.needsReview.count == 2, "검수할 줄만 센다 (사람이 고친 것은 빼고)")
        check(ui.needsReview.first?.key == "doubtful line", "검수 목록도 같은 차례")

        // 고치면 `by: .user` 로 들어가고 **다시 덮어쓰이지 않는다** (화면의 저장 단추가 하는 일)
        check(ui.put("doubtful line", .init(t: "사람이 고침", by: .user)), "사람이 고치면 들어간다")
        check(!ui.put("doubtful line", .init(t: "번역기가 다시", by: .nmt)), "그 뒤 번역기가 덮어쓰지 못한다")
        check(ui.lines["doubtful line"]?.t == "사람이 고침", "고친 값이 남아 있다")
        check(ui.isUserSet("doubtful line"), "사람이 정한 줄로 표시된다")
        // **사람은 자기가 고친 것을 다시 고칠 수 있다** — 안 그러면 저장 단추가 두 번째부터 먹통이다
        check(ui.put("doubtful line", .init(t: "사람이 또 고침", by: .user)), "사람이 다시 고칠 수 있다")
        check(ui.lines["doubtful line"]?.t == "사람이 또 고침", "다시 고친 값이 들어간다")
        check(!ui.put("doubtful line", .init(t: "자동", by: .auto)), "자동은 여전히 못 덮어쓴다")
        check(ui.put(chunk: "two\nlines", .init(t: ["사람", "고침"], by: .user)), "덩어리도 고칠 수 있다")

        // 이름 정하기: **많이 나온 것부터** (JamWordsView.items 와 같은 규칙)
        ui.put(word: "Rare", .init(t: "레어", by: .auto, hits: 2))
        ui.put(word: "Common", .init(t: "흔함", by: .auto, hits: 40))
        ui.put(word: "Middle", .init(t: "중간", by: .auto, hits: 9))
        let byHits = ui.words.sorted { ($0.value.hits ?? 0, $1.key) > ($1.value.hits ?? 0, $0.key) }.map(\.key)
        check(byHits == ["Common", "Middle", "Rare"], "많이 나온 낱말부터: \(byHits)")
        // 원문 그대로 두기를 고르면 표기가 원문과 같아지고 가리기가 켜진다
        ui.put(word: "Zubat", .init(t: "Zubat", keepOriginal: true, by: .user, hits: 5))
        check(ui.substitutions["Zubat"] == nil, "원문 그대로 둔 말은 치환하지 않는다")
        check(ui.words["Zubat"]?.keepOriginal == true, "가리기가 켜진다")
        ui.put(word: "Zubat", .init(t: "주바트", by: .user, hits: 5))
        check(ui.substitutions["Zubat"] == "주바트", "표기를 정하면 치환한다")

        // 설정 화면이 묻는 것들
        check(JamTargets.currentTarget.name.isEmpty == false, "도착 언어 이름이 있다")
        check(JamLang.translatable.contains("en"), "고를 수 있는 원문 언어에 영어가 있다")
        check(!JamLang.translatable.contains(JamTargets.current), "도착 언어는 원문 보기에 없다")

        // MARK: Ruby 와 주고받는 줄 꼴 (5장) — 제어 기호가 왕복에서 깨지면 게임이 깨진다
        let codey = "\\c[1]\\PN 님\n둘째 줄\t탭"
        check(JamBridge.unescape(JamBridge.escape(codey)) == codey, "제어 기호가 든 글이 왕복에서 그대로")
        check(!JamBridge.escape(codey).contains("\n"), "줄바꿈이 글자로 적힌다")
        check(JamBridge.escape("a\\b").contains("\\\\"), "역슬래시가 두 개로 적힌다")
        check(JamBridge.row("원문", "번역") == "원문\t번역", "한 줄 꼴")
        check(JamBridge.row("원문", "") == nil, "번역이 비면 줄을 만들지 않는다")
        let parsed = JamBridge.parse("A\tㄱ\nB\tㄴ\n망가진줄\nC\tㄷ\n")
        check(parsed.count == 3, "망가진 줄은 버린다: \(parsed.count)")
        check(parsed.first?.0 == "A" && parsed.first?.1 == "ㄱ", "가른 값")
        let rt = JamBridge.parse(JamBridge.row(codey, "번역\n두 줄")! + "\n")
        check(rt.first?.0 == codey, "왕복한 원문이 같다")
        check(rt.first?.1 == "번역\n두 줄", "왕복한 번역이 같다")

        // MARK: 선반 — 저장하고 다시 읽기
        let id = "selftest-jam-\(UUID().uuidString.prefix(8).lowercased())"
        defer { JamShelf.remove(id) }
        JamShelf.update(id) { $0.put("Good morning", .init(t: "좋은 아침", by: .nmt)) }
        check(JamShelf.flush(id) == 1, "변경이 있으면 한 번 쓴다")
        check(JamShelf.flush(id) == 0, "변경이 없으면 쓰지 않는다")
        JamShelf.forget(id)
        check(JamShelf.load(id).lookup("Good morning") == "좋은 아침", "파일에서 다시 읽는다")
        check(JamShelf.url(for: id).path.contains("Translate"), "Application Support/Translate 에 둔다")
        check(!JamShelf.url(for: id).path.contains("/Documents/"), "Documents 에 두지 않는다 (울타리·파일 노출)")

        // MARK: 덩어리 단위 (4.1) — 사람이 읽어 뽑은 그 사고를 막는가
        // 실제로 깨진 줄: "…but its entire flock" / "attacked me!" 가 따로 번역돼 뜻이 망가졌다
        let flock = ["I just wanted to catch a Sparkowl, but its entire flock", "attacked me!"]
        let j1 = JamChunker.join(flock)
        check(j1.text == "I just wanted to catch a Sparkowl, but its entire flock attacked me!",
              "문장이 이어진 줄은 공백으로 이어 붙인다")
        check(j1.seams == [" "], "이음새가 공백")
        let back = JamChunker.split("찌릿부엉을 한 마리 잡으려 했을 뿐인데 무리가 전부 달려들었어!", like: j1)
        check(back.count == 2, "원래 줄 수로 되쪼갠다")
        check(back.joined(separator: " ").contains("무리가 전부 달려들었어"), "쪼개도 글이 온전하다")

        // 문장이 끝난 자리는 줄바꿈으로 — 이어 붙이면 안 된다
        let two = ["프레디가 드디어 돌아왔어!", "내가 그를 충전할게."]
        check(JamChunker.join(two).seams == ["\n"], "문장이 끝난 자리는 줄바꿈")

        // 줄 머리 제어 기호는 떼어 두고 제자리에 붙인다
        let (h, b) = JamChunker.takeHead("\\b\\c[1]말도 안 돼")
        check(h == "\\b\\c[1]" && b == "말도 안 돼", "머리 기호 떼기")
        let j2 = JamChunker.join(["\\b첫 줄은 이어지고", "둘째 줄."])
        check(j2.heads == ["\\b", ""], "머리 기호를 줄마다 기억한다")
        check(!j2.text.contains("\\b"), "번역기에는 기호를 보내지 않는다")
        check(JamChunker.split("가 나 다 라 마 바", like: j2).first?.hasPrefix("\\b") == true,
              "되쪼갤 때 머리 기호를 제자리에 붙인다")

        // 번역기가 줄바꿈을 지켰으면 그 경계를 믿는다
        check(JamChunker.split("가나다\n라마바", like: j2) == ["\\b가나다", "라마바"], "줄바꿈을 지킨 결과는 그대로 쓴다")

        // 덩어리로 묶기: 문장이 이어진 줄끼리만, 창 한 쪽을 넘기지 않게
        let grouped = JamChunker.group(["첫 문장이 이어지고", "끝났다.", "다음 문장."])
        check(grouped.count == 2 && grouped[0].count == 2, "문장 경계로 묶는다")
        check(JamChunker.group(["가", "나", "다", "라", "마"], maxLines: 4).first?.count == 4, "창 한 쪽을 넘기지 않는다")

        // 한 줄짜리는 그대로
        check(JamChunker.split("한 줄", like: JamChunker.join(["one line"])) == ["한 줄"], "한 줄은 그대로")

        // 실제 번역기로 돌려 보니 터진 것: 번역문에 줄바꿈이 남아 있으면 중간 줄이 비었다
        let j3 = JamChunker.join(["You're right, Hangead. You've already",
                                  "defeated us once, but we were alone back then...",
                                  "This time is different... We..."])
        let three = JamChunker.split("맞아, 한게드. 너는 이미 우리를 한 번 물리쳤지만, 그때 우리는 혼자였어...\n이번은 다르다... 우리...", like: j3)
        check(three.count == 3, "세 줄로 쪼갠다")
        check(three.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty }, "빈 줄을 만들지 않는다")
        // 번역기가 `\n` 을 `\n\n` 으로 늘려 내보낸 경우 (실제로 그랬다)
        let doubled = JamChunker.split("맞아, 꼭두령. 너는 이미 우리를 한 번 물리쳤지만, 그때 우리는 혼자였어...\n\n이번은 다르다... 우리...", like: j3)
        check(doubled.count == 3 && doubled.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty },
              "빈 조각을 걸러 낸다")

        // MARK: 가리기 (3.3 ②·④) — 실제로 번역기가 이름을 흔들던 그 줄들
        check(JamChunker.placeholder(0) == "[[0]]", "자리표는 [[0]] 꼴")

        // 그 줄: 전치환이 "선라이트 서커스" → "선샤인 서커스" 로 고쳤다
        let p1 = JamChunker.prepare(["Welcome to the traveling Gym of Sunshine Circus,", "young Trainer!"],
                                    keep: [], swap: ["Sunshine Circus": "선샤인 서커스", "Gym": "체육관"])
        check(p1.text.contains("선샤인 서커스") && p1.text.contains("체육관"), "정한 표기는 원문에 미리 바꿔 넣는다")
        check(!p1.text.contains("Sunshine"), "원문 이름이 남지 않는다")

        // 표기를 정하지 않은 말은 자리표로 가린다
        let p2 = JamChunker.prepare(["Hmm. Let me see...Poké Balls, check...Repels,", "check...I only need medicine now!"],
                                    keep: ["Repels"], swap: ["Poké Balls": "몬스터볼"])
        check(p2.text.contains("[[0]]") && !p2.text.contains("Repels"), "원문을 남길 말은 가린다")
        check(p2.back["[[0]]"] == "Repels", "자리표를 되돌릴 표를 들고 있다")
        let r2 = JamChunker.restore("음. 보자...몬스터볼, 확인...[[0]], 확인...이제 약만 있으면 돼!", p2)
        check(r2.joined(separator: " ").contains("Repels"), "자리표를 원래 말로 되돌린다")
        check(r2.count == 2, "되돌린 뒤 원래 줄 수로 쪼갠다")

        // 어순이 바뀌어 자리표 자리가 뒤바뀌어도 제 말로 돌아간다 (16줄 중 8줄이 그랬다)
        let p3 = JamChunker.prepare(["Being the Sheriff of Westar City he knows the territory."],
                                    keep: ["Sheriff", "Westar"])
        let r3 = JamChunker.restore("[[1]] 도시의 [[0]]이므로 그는 영토를 안다.", p3)
        check(r3[0].contains("Westar 도시의 Sheriff"), "자리표 순서가 뒤바뀌어도 제 말로 돌아간다")

        // 번호가 열을 넘어도 짧은 자리표가 긴 것을 먹지 않는다
        let many = (0..<12).map { "Name\($0)" }
        let p4 = JamChunker.prepare(["x " + many.joined(separator: " ")], keep: many)
        let r4 = JamChunker.restore(p4.text, p4)
        check(r4[0].contains("Name11") && r4[0].contains("Name1 "), "[[1]] 이 [[11]] 을 먹지 않는다")

        // 번역기가 자리표를 삼키면 알아낸다 — 그 줄은 쓰지 않는다
        check(JamChunker.missing(in: "음. 보자...몬스터볼, 확인...확인...", p2) == ["Repels"], "삼킨 자리표를 알아낸다")
        check(JamChunker.missing(in: "…[[0]]…", p2).isEmpty, "다 돌아왔으면 비어 있다")

        // MARK: 자연스러움 — 사람 번역과의 일치가 아니라 번역체가 얼마나 묻어 있는지를 본다
        let machineish = "그에게 Greninja는 현재 존재하는 가장 민첩하고 운동적인 포켓몬 중 하나입니다."
        let natural = "그 친구에게 개굴닌자란 세상에서 가장 민첩하고 날렵한 포켓몬이야."
        check(JamStyle.score(machineish) > JamStyle.score(natural), "번역체 지표가 기계 번역을 더 높게 본다")
        check(JamStyle.improved("당신의 포켓몬은 회복되었습니다.", "네 포켓몬 다 나았어.") == true,
              "당신·되었습니다가 빠지면 좋아진 것으로 본다")
        check(JamStyle.improved("좋은 아침이야.", "좋은 아침!") == nil, "차이가 작으면 비긴 것으로 본다")
        check(JamStyle.score("") == 0, "빈 글은 0")
        check(JamStyle.reviewWeight("당신에 의해 그것이 되었습니다", uncertainty: 0) > 0,
              "번역체만으로도 사람이 볼 줄로 올라간다")

        // MARK: 파이프라인 (3.3) — 가짜 번역기로 앞뒤를 다 거쳐 본다
        var d2 = JamDict()
        d2.put(word: "Sunshine Circus", .init(t: "선샤인 서커스", kind: "지명", canon: false, by: .user))
        // 가리기는 사용자가 "원문 그대로"라고 정한 것에만 — `canon` 만으로는 가리지 않는다
        d2.put(word: "Repels", .init(t: "Repels", kind: "도구", canon: true, keepOriginal: true, by: .user))
        let mill = ["Welcome to the traveling Gym of Sunshine Circus, Repels", "are on sale, young Trainer!"]
        guard let req = JamMill.make(mill, dict: d2) else {
            check(false, "요청을 만든다"); NSLog("[Jam] selftest 중단"); return
        }
        check(req.prepared.text.contains("선샤인 서커스"), "정한 표기는 미리 바꿔 넣는다")
        check(req.prepared.text.contains("[[0]]") && !req.prepared.text.contains("Repels"),
              "표기를 정하지 않은 본가 이름은 가린다")
        check(req.keep.contains("Repels") && req.keep.contains("선샤인 서커스"), "지켜야 할 말을 모은다")

        // `canon` 만 켜고 `keepOriginal` 은 안 켠 말은 **가리지 않는다** — 번역기에 맡긴다
        var d3 = JamDict()
        d3.put(word: "Sentinels", .init(t: "Sentinels", kind: "기타", canon: true, by: .auto))
        let req3 = JamMill.make(["What are these Sentinels doing here?"], dict: d3)
        check(req3?.prepared.text.contains("Sentinels") == true, "canon 만으로는 가리지 않는다")
        check(req3?.prepared.text.contains("[[0]]") == false, "자리표가 들어가지 않는다")

        // 번역기가 제대로 돌려준 경우
        switch JamMill.finish("선샤인 서커스의 여행 체육관에 온 걸 환영해, [[0]] 할인 중이야, 젊은 트레이너!", req) {
        case .ok(let out):
            check(out.count == 2, "원래 줄 수로 돌아온다")
            check(out.joined(separator: " ").contains("Repels"), "가린 말이 되돌아온다")
            check(out.joined(separator: " ").contains("선샤인 서커스"), "정한 표기가 살아 있다")
        default:
            check(false, "제대로 된 번역을 받는다")
        }

        // 번역기가 자리표를 삼킨 경우 — 원문을 쓴다
        if case .keepSource(let why) = JamMill.finish("선샤인 서커스의 체육관에 온 걸 환영해, 젊은 트레이너!", req) {
            check(why.contains("Repels"), "삼킨 말을 이유에 적는다")
        } else { check(false, "자리표를 삼키면 원문을 쓴다") }

        // 번역이 비었거나 번역할 것이 없는 경우
        if case .keepSource = JamMill.finish("   ", req) { check(true, "빈 번역은 원문을 쓴다") }
        else { check(false, "빈 번역은 원문을 쓴다") }
        check(JamMill.make(["12345"], dict: JamDict()) == nil, "번역할 것이 없으면 요청을 만들지 않는다")
        check(JamMill.make(["이미 한국어인 문장입니다"], dict: JamDict()) == nil, "이미 한국어면 거른다")

        // 숫자 검사 — **한자 숫자를 숫자로 세면 안 된다** (중국어 번역 24줄 중 7줄이 버려졌다)
        check(JamCheck.digits("레벨 12 와 7") == ["12", "7"], "아라비아 숫자를 센다")
        check(JamCheck.digits("我也确定你也需要休息一下") == [], "한자 숫자는 세지 않는다")
        check(JamCheck.digits("我有一件事") == [], "`一件事` 도 숫자가 아니다")
        check(JamCheck.check("我也确定你也需要休息一下！", against: "I'm sure you need some rest too!",
                             kind: .translation, target: "zh-Hans") == nil,
              "한자 숫자가 든 중국어 번역을 받는다")

        // MARK: 도착 언어 목록 (4.11) — 출발 언어 후보와 다른 목록이다
        check(JamTargets.open.count == 11, "열어 둔 도착 언어 11개 (한국어 + 2등급 10개): \(JamTargets.open.count)")
        check(JamTargets.open.map(\.code).contains("ko"), "한국어가 든다")
        check(JamTargets.find("ar") == nil, "아랍어는 안 열었다 (오른쪽에서 왼쪽으로 쓴다)")
        check(JamTargets.find("th") == nil, "타이어는 안 열었다 (띄어쓰기를 안 한다)")
        check(JamTargets.find("uk") == nil, "우크라이나어는 안 열었다 (품질을 볼 사람이 없다)")
        check(JamTargets.open.filter(\.tone).map(\.code) == ["ko"], "어투 맞추기는 한국어만")
        check(JamTargets.find("zh-Hans")?.siblings == ["zh-Hant"], "간체·번체는 서로 집안이다")
        check(JamTargets.open.allSatisfy { JamLang.measured.map(\.rawValue).contains($0.code) },
              "열어 둔 도착 언어는 모두 번역기가 아는 언어다")

        // 도착 언어별 출력 검사 — 글자가 또렷한 언어는 비율로
        check(JamCheck.inTarget("이건 한국어 번역입니다", "ko") == nil, "한국어 번역은 통과")
        check(JamCheck.inTarget("This is an English sentence", "ko")?.reason.contains("한국어") == true,
              "도착이 한국어인데 영어가 오면 버린다")
        check(JamCheck.inTarget("これは日本語の文です", "ja") == nil, "일본어 번역은 통과")
        check(JamCheck.inTarget("이건 한국어입니다", "ja")?.reason.contains("일본어") == true,
              "도착이 일본어인데 한국어가 오면 버린다")
        check(JamCheck.inTarget("Это русский перевод текста", "ru") == nil, "러시아어 번역은 통과")
        // 라틴 글자 언어는 판별기에게 묻는다 (20자 이상일 때만)
        check(JamCheck.inTarget("This is an English translation of the line", "en") == nil, "영어 번역은 통과")
        check(JamCheck.inTarget("Questa è una traduzione italiana della riga", "en")?.reason
                .contains("영어가 아니다") == true, "도착이 영어인데 이탈리아어가 오면 버린다")
        check(JamCheck.inTarget("Questa è una traduzione italiana della riga", "it") == nil, "이탈리아어 번역은 통과")
        check(JamCheck.inTarget("Esta es una traducción al español", "pt") == nil,
              "포르투갈어 자리에 스페인어가 와도 통과 (가까운 집안이다)")
        check(JamCheck.inTarget("Short", "en") == nil, "20자 미만은 검사하지 않는다")
        check(JamCheck.inTarget("이건 아무 언어나", "zz") == nil, "모르는 도착 언어는 검사하지 않는다")

        // MARK: 번역기 찌꺼기 치우기 — 스페인어가 `¡` 를 70번까지 반복한다
        check(JamPolish.tidy("¡¡¡¡¡¡¡¡¡Estoy seguro!") == "¡¡¡Estoy seguro!", "반복을 세 개로 자른다")
        check(JamPolish.tidy("기다려...") == "기다려...", "원문에 흔한 `...` 은 그대로")
        check(JamPolish.tidy("정말?!") == "정말?!", "다른 기호가 섞이면 그대로")
        check(JamPolish.tidy("안 돼!!") == "안 돼!!", "`!!` 는 그대로")
        check(JamPolish.tidy("뭐라고????!") == "뭐라고???!", "네 개는 세 개로")
        check(JamPolish.tidy("ㅋㅋㅋㅋㅋ") == "ㅋㅋㅋㅋㅋ", "글자는 건드리지 않는다")
        check(JamPolish.needsTidy("¡¡¡¡¡¡") && !JamPolish.needsTidy("..."), "손댈 것이 있는지 가린다")

        // MARK: 언어별 프로파일 (4.12) — 재서 적은 값이다
        check(JamTargets.open.allSatisfy { $0.lengthRatio > 0.2 && $0.lengthRatio < 2 },
              "기대 길이 비율이 모두 제 범위")
        check(JamTargets.find("zh-Hans")?.lengthRatio == 0.39, "중국어는 짧아진다")
        check(JamTargets.find("de")?.lengthRatio == 1.18, "독일어는 길어진다")
        check(JamTargets.find("ja")?.spaced == false && JamTargets.find("ko")?.spaced == true,
              "일본어는 공백으로 어절을 나누지 않는다")
        check(JamTargets.find("zh-Hant")?.fullwidthEnders == true, "중국어는 전각 종결부호를 쓴다")
        check(JamTargets.find("en")?.fullwidthEnders == false, "영어는 아니다")
        check(JamTargets.find("ko")?.countsInWords == true && JamTargets.find("de")?.countsInWords == false,
              "한국어는 세는 수를 글자로 쓴다")
        check(JamTargets.find("ja")?.quotes?.open == "「", "일본어 대화 괄호")
        check(JamTargets.find("fr")?.quotes == nil, "프랑스어는 따로 정하지 않았다")

        // 공백 없는 언어는 줄을 나눌 때 **없던 공백을 만들지 않는다**
        let jp = "ずっとまえからすきだったけれどもいえなかったのでいまもこうしている"
        let jw = JamWrap.wrap(jp, columns: 20, spaced: false)
        check(jw.count > 1, "긴 일본어 줄은 나뉜다: \(jw.count)줄")
        check(jw.joined() == jp, "공백을 넣지 않고 나눈다: \(jw)")
        check(!jw.contains { $0.contains(" ") }, "조각에 공백이 없다")
        let kw = JamWrap.wrap("가나 다라 마바 사아 자차 카타 파하 가나 다라", columns: 20, spaced: true)
        check(kw.joined(separator: " ").contains(" "), "공백 쓰는 언어는 그대로")

        // MARK: 대화 괄호 지키기 — 미연시에서 5/5 모두 `""` 로 바뀌었다
        check(JamPolish.keepQuotes("할 수 있다면 이름을 \"하루\"로 바꾸고 싶다.",
                                   like: "できるなら名前を「ハル」に変えたい。", using: ("「", "」"))
                == "할 수 있다면 이름을 「하루」로 바꾸고 싶다.", "`\"\"` 를 `「」` 로 되돌린다")
        check(JamPolish.keepQuotes("따옴표가 \"하나만\" 있고 \"짝이 안 맞는다",
                                   like: "「」", using: ("「", "」")).contains("\""),
              "짝이 안 맞으면 손대지 않는다")
        check(JamPolish.keepQuotes("원문에 괄호가 없었다", like: "no brackets here", using: ("「", "」"))
                == "원문에 괄호가 없었다", "원문에 없으면 손대지 않는다")
        check(JamPolish.keepQuotes("이미 「지켰다」", like: "「もう」", using: ("「", "」")) == "이미 「지켰다」",
              "이미 지켜졌으면 그대로")
        check(JamPolish.keepQuotes("\"그대로\"", like: "\"as is\"", using: nil) == "\"그대로\"",
              "괄호 관례가 없는 언어는 그대로")

        // MARK: 느낌표 숨기기 — 스페인어에서 `!` 가 `¡` 폭주와 내용 손실을 일으킨다
        let hb = JamPolish.hideBangs("Hey! You're not going to cut the line! I was here first!")
        check(!hb.text.contains("!"), "느낌표를 마침표로 바꿔 보낸다: \(hb.text)")
        check(hb.bangs == [0, 1, 2], "세 문장 모두 느낌표였다: \(hb.bangs)")
        check(JamPolish.hideBangs("정말? 그래. 좋아!").bangs == [2], "느낌표인 문장만 적는다")
        check(JamPolish.hideBangs("정말? 그래.").text == "정말? 그래.", "물음표·마침표는 건드리지 않는다")
        check(JamPolish.hideBangs("기다려...").text == "기다려...", "`...` 도 그대로")
        // 되돌리기 — 문장 번호가 맞으면 꽂고, 어긋나면 손대지 않는다
        check(JamPolish.showBangs("Oye. No vas a cortar la fila. Yo llegué primero.", [0, 1, 2])
                == "Oye! No vas a cortar la fila! Yo llegué primero!", "제자리에 되돌린다")
        check(JamPolish.showBangs("Oye. Vamos.", [0, 1], opener: "¡") == "¡Oye! ¡Vamos!",
              "스페인어는 문장 앞에 `¡` 도 넣는다")
        check(JamPolish.showBangs("한 문장만 있다.", [0, 1, 2]) == "한 문장만 있다.",
              "문장 수가 어긋나면 손대지 않는다")
        check(JamPolish.showBangs("그대로 둔다.", []) == "그대로 둔다.", "되돌릴 것이 없으면 그대로")
        check(JamPolish.showBangs("¿Qué? Ganaste un nuevo poder.", [1], opener: "¡")
                == "¿Qué? ¡Ganaste un nuevo poder!", "물음표 문장은 건드리지 않는다")
        // 왕복 — 숨기고 되돌리면 느낌표가 제자리로
        let round = JamPolish.hideBangs("안 돼! 왜? 하지 마!")
        check(JamPolish.showBangs(round.text, round.bangs) == "안 돼! 왜? 하지 마!", "숨기고 되돌리면 그대로")
        // 파이프라인 — 스페인어만 숨긴다
        check(JamMill.make(["Hey! I was here first!"], dict: JamDict(), target: "es")?.bangs == [0, 1],
              "도착이 스페인어면 느낌표를 숨긴다")
        check(JamMill.make(["Hey! I was here first!"], dict: JamDict(), target: "ko")?.bangs == [],
              "다른 도착 언어는 숨기지 않는다")
        check(JamMill.make(["Hey! I was here first!"], dict: JamDict(), target: "es")?
                .prepared.text.contains("!") == false, "번역기에는 마침표로 간다")

        // MARK: 게임이 읽는 [표시] — 번역기가 번역해 버린다
        check(JamChunker.marks("[old]<b>Dorado Village</b>") == ["[old]"], "[old] 를 찾는다")
        check(JamChunker.marks("[name of section] 어쩌고") == ["[name of section]"], "공백이 든 표시도")
        check(JamChunker.marks("없음") == [], "표시가 없으면 빈 목록")
        check(JamChunker.marks("[[0]]") == [], "자리표는 표시가 아니다")
        check(JamChunker.marks("[한글]") == [], "한글 대괄호는 표시가 아니다 (사람이 읽는 글이다)")
        check(JamChunker.marks("[" + String(repeating: "x", count: 70) + "]") == [], "64자를 넘으면 표시가 아니다")
        // 비주얼 노벨 태그 — 속성과 따옴표를 끌고 온다 (루비 안이 번역돼 버렸다)
        check(JamChunker.marks("[ruby text=\"きみ\"]君[endruby]") == ["[ruby text=\"きみ\"]", "[endruby]"],
              "루비 태그를 통째로 가린다")
        check(JamChunker.marks("[font color=\"red\"]보지 마.[resetfont]").count == 2, "글꼴 태그 두 개")
        check(JamChunker.marks("[l][r]") == ["[l]", "[r]"], "KiriKiri 대기 코드")
        check(JamChunker.marks("[player_name]くん") == ["[player_name]"], "Ren'Py 이름 변수")
        let vn = JamChunker.prepare(["[ruby text=\"きみ\"]君のことが知りたい。"])
        check(!vn.text.contains("きみ"), "루비 읽기는 번역기에 가려서 보낸다: \(vn.text)")
        check(JamChunker.restore("[[0]]너에 대해 알고 싶다.", vn)
                == ["[ruby text=\"きみ\"]너에 대해 알고 싶다."], "루비 태그가 그대로 되돌아온다")
        // 자동으로 가린 태그는 `keep` 에도 들어가야 한다 — 안 그러면 태그의 라틴 글자가
        // 도착 언어 글자 비율을 깎아 **멀쩡한 번역이 "한국어가 적다" 로 버려진다**
        let tagged = JamMill.make(["[font color=\"red\"]こっちを見ないで。[resetfont]"], dict: JamDict())
        check(tagged?.keep.contains("[font color=\"red\"]") == true, "가린 태그가 keep 에 든다")
        check(tagged?.keep.contains("[resetfont]") == true, "닫는 태그도")
        if case .ok(let out)? = tagged.map({ JamMill.finish("[[0]]이쪽을 보지 마.[[1]]", $0, target: "ko") }) {
            check(out.first?.contains("[font color=\"red\"]") == true, "태그가 든 짧은 번역을 받는다: \(out)")
        } else { check(false, "태그가 든 번역을 받는다") }

        // 전각 숫자 — 원문 `５` 와 번역 `5` 는 같은 숫자다
        check(JamCheck.digits("好感度が５上がった") == ["5"], "전각 숫자를 반각으로 센다")
        check(JamCheck.check("좋아도가 5 올랐어!", against: "好感度が５上がった！", kind: .translation,
                             target: "ko") == nil, "전각이 반각으로 바뀐 번역을 받는다")
        // **숫자가 글자로 번역되는 것은 정상이다** (실제 미연시에서 유일한 탈락이 이것이었다)
        check(JamCheck.check("생맥주 두 잔과 우롱차 한 잔으로!", against: "生2つとウーロン茶1つで！",
                             kind: .translation, target: "ko") == nil, "숫자를 글자로 센 번역을 받는다")
        check(JamCheck.check("레벨 8 을 달성했다", against: "レベル5を達成した",
                             kind: .translation, target: "ko")?.reason.hasPrefix("없던 숫자") == true,
              "없던 숫자가 생기면 버린다")
        check(JamCheck.check("레벨 5 를 달성했다", against: "レベル5を達成した",
                             kind: .translation, target: "ko") == nil, "같은 숫자는 통과")
        check(JamChunker.marks("[1st]") == [], "글자로 시작하지 않으면 아니다")
        check(JamChunker.marks("[a][b]").count == 2, "여러 개를 찾는다")
        // 파이프라인에서 자동으로 가려지고 되돌아오는가
        let mp = JamChunker.prepare(["[old]An ancient totem filled with star energy."])
        check(!mp.text.contains("[old]"), "표시는 번역기에 가려서 보낸다")
        check(mp.text.contains("[[0]]"), "자리표가 들어간다")
        check(JamChunker.restore("[[0]]별의 에너지로 가득 찬 고대의 토템이다.", mp)
                == ["[old]별의 에너지로 가득 찬 고대의 토템이다."], "그대로 되돌아온다")
        check(JamChunker.missing(in: "별의 에너지로 가득 찬 고대의 토템이다.", mp) == ["[old]"],
              "번역기가 삼키면 그 줄을 쓰지 않는다")

        // MARK: 길이·문장 검사 — 글자 수 하한이 멀쩡한 번역 31%를 버렸다
        // 한국어는 영어 원문의 0.56배쯤이 정상이다. 그걸 버리면 안 된다
        check(JamCheck.check("야! 줄을 서서 기다리지 마! 내가 먼저 왔잖아!",
                             against: "Hey! You're not going to cut the line! I was here first!",
                             kind: .translation) == nil,
              "원문의 0.48배인 멀쩡한 번역을 받는다 (예전엔 버렸다)")
        check(JamCheck.check("거울에 비친다", against: "Reflected in the mirror", kind: .translation) == nil,
              "0.30배도 받는다")
        // 그런데 토막난 것은 문장이 사라져 걸린다
        check(JamCheck.check("야! 줄을 서서 기다리지 마",
                             against: "Hey! You're not going to cut the line! I was here first!",
                             kind: .translation)?.reason.hasPrefix("문장이 사라짐") == true,
              "문장이 사라지면 버린다")
        check(JamCheck.check("야",
                             against: "Hey! You're not going to cut the line! I was here first!",
                             kind: .translation)?.reason.hasPrefix("너무 짧다") == true,
              "0.15배 미만은 너무 짧다로 버린다")
        check(JamCheck.check(String(repeating: "길어진 번역입니다. ", count: 20),
                             against: "Short.", kind: .translation)?.reason.hasPrefix("너무 길다") == true,
              "세 배를 넘으면 버린다")
        // 전각 종결부호를 센다 — 도착 언어가 중국어·일본어면 `。？！` 를 쓴다
        check(JamCheck.moods("这是第一句。这是第二句。").count == 2, "전각 마침표로 문장을 센다")
        check(JamCheck.moods("本当ですか？はい！").count == 2, "전각 물음표·느낌표")
        check(JamCheck.moods("你好吗？").first == .ask, "전각 물음표는 의문으로")

        // MARK: 줄 다시 나누기 (5.6) — 덩어리로 번역하고 창 폭에 맞춰 다시 나눈다
        check(JamWrap.width("가나다") == 6, "한글은 두 칸")
        check(JamWrap.width("abc") == 3, "라틴은 한 칸")
        check(JamWrap.width("\\c[1]가") == 2, "제어 기호는 0칸")
        check(JamWrap.width("\\PN님") == 2, "\\PN 도 0칸")
        let long = "안녕하세요 조디악산 포켓몬 센터에 오신 것을 환영합니다 이 시설에서는 피곤한 포켓몬을 돌봅니다"
        let wrapped = JamWrap.wrap(long, columns: 30)
        check(wrapped.count > 1, "긴 글은 여러 줄로 나뉜다")
        check(JamWrap.fits(wrapped, columns: 30), "나눈 줄은 모두 폭에 들어간다: \(wrapped.map(JamWrap.width))")
        check(wrapped.joined(separator: " ") == long, "글자는 하나도 잃지 않는다")
        check(JamWrap.wrap("가나 다라", columns: 100) == ["가나 다라"], "짧으면 한 줄 그대로")
        check(JamWrap.wrap("첫 문장이다.\n둘째 문장이다.", columns: 40) == ["첫 문장이다.", "둘째 문장이다."],
              "번역기가 넣은 줄바꿈은 문장 경계로 지킨다")
        // 한 어절이 한 줄보다 긴 경우 — 글자 단위로 쪼갠다
        let huge = JamWrap.wrap("Bartholomewsteinberger가", columns: 10)
        check(huge.count > 1 && JamWrap.fits(huge, columns: 10), "긴 어절은 글자로 쪼갠다: \(huge)")
        check(huge.joined() == "Bartholomewsteinberger가", "쪼개도 글자는 그대로")
        // 금칙 — 문장부호가 줄 맨 앞에 오지 않는다
        let kinsoku = JamWrap.cut("가나다라마바사....", columns: 10)
        check(kinsoku.allSatisfy { !JamWrap.noStart.contains($0.first!) }, "줄 맨 앞에 문장부호가 없다: \(kinsoku)")
        check(JamWrap.paginate(["1", "2", "3", "4", "5"], maxLines: 2).count == 3, "창 줄 수로 쪽을 나눈다")
        check(!JamWrap.fits(["가나다"], columns: 4), "폭을 넘으면 안 들어간다")

        // 파이프라인에서 — 폭을 주면 줄 수를 지키지 않는다
        let wideSrc = ["It's a long sentence that the", "translator will put back as one."]
        guard let wreq = JamMill.make(wideSrc, dict: JamDict(), columns: 20) else {
            check(false, "폭을 준 요청을 만든다"); NSLog("[Jam] selftest 중단"); return
        }
        if case .ok(let out) = JamMill.finish("번역기가 한 덩어리로 돌려준 꽤 긴 문장이 여기 들어 있습니다.", wreq) {
            check(out.count != wideSrc.count || JamWrap.fits(out, columns: 20), "폭에 맞춰 나눈다: \(out)")
            check(JamWrap.fits(out, columns: 20), "모든 줄이 폭에 들어간다")
        } else { check(false, "폭을 준 번역을 받는다") }
        // 폭을 주지 않으면 전처럼 원래 줄 수를 지킨다
        if case .ok(let out) = JamMill.finish("번역기가 한 덩어리로 돌려준 꽤 긴 문장이 여기 들어 있습니다.",
                                              JamMill.make(wideSrc, dict: JamDict())!) {
            check(out.count == wideSrc.count, "폭이 없으면 줄 수를 지킨다")
        } else { check(false, "폭 없는 번역을 받는다") }

        // MARK: 다의어·관용구 사전 (4.10) — 같은 언어의 덜 모호한 말로 원문을 고친다
        var sense = JamSense(lang: "en")
        sense.idioms["don't tell me"] = .init(to: "could it really be that", why: "놀람인데 금지로 직역된다")
        sense.senses["deposit"] = .init(to: "store", why: "게임에서는 맡기다")
        sense.senses["cardinal"] = .init(to: "cardinal priest", why: "추기경")
        sense.ambiguous["play"] = ["놀다", "연주하다", "경기하다"]

        check(sense.rewrite("Can't deposit the last Pokémon!").text == "Can't store the last Pokémon!",
              "다의어를 덜 모호한 말로")
        check(sense.rewrite("Lapras, don't tell me this boy is the Trainer").text
                == "Lapras, could it really be that this boy is the Trainer", "관용구를 쉬운 말로")
        check(sense.rewrite("Can't deposit the last Pokémon!").used == ["deposit"], "쓴 규칙을 적는다")
        // 낱말 경계 — 긴 낱말 안을 건드리지 않는다
        check(sense.rewrite("depositing money").text == "depositing money", "낱말 가운데는 바꾸지 않는다")
        check(sense.rewrite("the deposits are full").text == "the deposits are full", "복수형도 건드리지 않는다")
        check(sense.rewrite("A deposit, then.").text == "A store, then.", "기호가 붙은 낱말은 바꾼다")
        // **대소문자를 가리지 않고 찾는다** — RPG 는 외치는 줄이 대문자다
        check(sense.rewrite("CAN'T DEPOSIT THE LAST POKEMON").text == "CAN'T store THE LAST POKEMON",
              "대문자 줄에서도 찾는다")
        check(sense.rewrite("Deposit it?").text == "store it?", "첫 글자만 대문자인 것도 찾는다")
        // **바꿔 넣는 말은 사전에 적힌 꼴 그대로** — 대문자로 만들면 번역기가 고유명사로 보고 음차한다
        check(!sense.rewrite("CAN'T DEPOSIT THE LAST POKEMON").text.contains("STORE"),
              "대소문자를 옮기지 않는다 (옮기면 \"스포츠 홀\" 이 된다)")
        check(sense.rewrite("아무 규칙도 없는 글").text == "아무 규칙도 없는 글", "걸릴 것이 없으면 그대로")
        // 긴 것부터 — `don't tell me` 가 먼저 걸려야 한다
        var order = JamSense(lang: "en")
        order.idioms["don't tell me"] = .init(to: "could it be")
        order.senses["tell"] = .init(to: "say")
        check(order.rewrite("don't tell me!").text == "could it be!", "긴 규칙이 먼저 걸린다")
        check(sense.toAsk(in: "I like to play here") == ["play"], "뜻을 물어야 할 낱말을 찾는다")
        check(sense.toAsk(in: "I like to player here") == [], "낱말 가운데는 묻지 않는다")

        // 파이프라인에 꽂히는가 — 사전이 없는 언어면 아무 일도 없다
        check(JamMill.make(["Can't deposit the last Pokémon!"], dict: JamDict(), lang: "zz")?.senses == [],
              "사전이 없는 언어는 그대로")

        // 앱에 동봉한 사전이 번들에 들어 있고 읽히는가
        for lang in ["en", "it"] {
            guard let shipped = JamSense.bundled(lang) else {
                check(false, "sense-\(lang).json 이 번들에 있다"); continue
            }
            check(shipped.lang == lang, "sense-\(lang).json 의 언어가 맞다")
            check(!shipped.idioms.isEmpty, "sense-\(lang).json 에 관용구가 있다")
            // 규칙이 제 일을 하는가 — 규칙마다 실제로 걸리는지 본다
            for (from, rule) in shipped.idioms.merging(shipped.senses, uniquingKeysWith: { a, _ in a }) {
                check(JamSense.replace(from, from, rule.to).1, "sense-\(lang): \(from) 규칙이 걸린다")
                check(rule.to != from, "sense-\(lang): \(from) 은 다른 말로 바뀐다")
            }
        }
        // 실제로 깨졌던 줄이 사전을 거치면 고쳐지는가 (번역기는 여기서 돌리지 않는다 — 원문만 본다)
        let shippedEN = JamSense.bundled("en")
        check(shippedEN?.rewrite("Can't deposit the last Pokémon!").text == "Can't put away the last Pokémon!",
              "54번 줄이 사전을 거친다")
        check(shippedEN?.rewrite("Welcome to my Gym!").text == "Welcome to my gymnasium!",
              "Gym → gymnasium (헬스장이 체육관이 된다)")
        // **`Gym Leader` 는 손대지 않는다** — 이미 "체육관 관장" 으로 되고 있었다 (유일한 뒷걸음)
        check(shippedEN?.rewrite("This place...the Gym Leader...").text == "This place...the Gym Leader...",
              "Gym Leader 는 그대로 둔다")
        check(shippedEN?.rewrite("THE GYM LEADER IS WAITING").text == "THE GYM LEADER IS WAITING",
              "대문자 Gym Leader 도 그대로")
        check(shippedEN?.rewrite("the Gym leaders are strong").text == "the Gym leaders are strong",
              "복수형도 그대로")
        check(shippedEN?.rewrite("the gym-leader is strong").text == "the gym-leader is strong",
              "붙임표로 이어진 것도 그대로")
        var gated = JamSense(lang: "en")
        gated.senses["gym"] = .init(to: "gymnasium", notBefore: ["leader"])
        check(gated.rewrite("the gym is open").text == "the gymnasium is open", "막는 말이 없으면 바꾼다")
        check(gated.rewrite("the gymkhana is open").text == "the gymkhana is open", "낱말 가운데는 그대로")
        check(shippedEN?.rewrite("Lapras, don't tell me this young boy is the Trainer").text
                .contains("could it really be that") == true, "98번 줄이 사전을 거친다")
        check(JamSense.bundled("it")?.rewrite("avremo finalmente pareggiato i conti!").text
                .contains("vendetta") == true, "58번 줄이 사전을 거친다")
        check(JamMill.make(["Can't deposit the last Pokémon!"], dict: JamDict(), lang: "en")?.senses == ["deposit"],
              "파이프라인이 동봉 사전을 쓴다")

        // MARK: 원문 언어 판별 (24줄 중 2줄이 번역이 아예 안 됐다)
        check(JamLang.of("The party is full, you cannot store the Pokémon there.") == "en", "영어")
        check(JamLang.of("Compagni, pensateci voi a custodire questo Tempio...") == "it", "이탈리아어")
        check(JamLang.of("Sicuramente Tarassaco saprà spiegarsi meglio di me.") == "it", "이탈리아어 둘째")
        check(JamLang.of("きずついた ポケモンを かいふく しますか？") == "ja", "일본어")
        check(JamLang.of("¿Quieres iniciar un super-entrenamiento?") == "es", "스페인어")
        check(JamLang.of("파티가 가득 차서 포켓몬을 보관할 수 없습니다") == "ko", "한국어는 ko")
        check(JamLang.of("12345 !!! ...") == nil, "글자가 없으면 못 가린다")

        // 이미 한국어인 게임은 번역하지 않는다 (한글 패치를 얹은 게임, 6장)
        check(JamLang.isKorean("안녕하세요 트레이너님"), "한글 비율로 가린다")
        check(!JamLang.isKorean("Hello, Trainer"), "영어는 한국어가 아니다")
        // 한글 3자(포켓몬) · 라틴 7자(Pokémon) = 정확히 0.3
        check(abs(JamLang.hangulRatio("포켓몬 Pokémon") - 0.3) < 0.001, "섞인 글의 한글 비율")

        // 줄마다 흔들려도 게임 전체 언어는 많이 나온 것으로
        let mixed = ["The party is full, you cannot store the Pokémon there.",
                     "I have reason to believe that it came to be when X Species started coming.",
                     "Welcome to the traveling Gym of Sunshine Circus, young Trainer!",
                     "Are you the one who helped Aster with his research on X Pokémon?",
                     "These are the secret rooms of the Cardinal's sanctuary, daddy and I only.",
                     "Compagni, pensateci voi a custodire questo Tempio con molta cura..."]
        check(JamLang.dominant(mixed) == "en", "많이 나온 언어를 게임 언어로")
        check(JamLang.dominant(["짧다", "Hi"]) == nil, "줄이 모자라면 정하지 않는다")

        // 줄마다 쓸 번역기를 고른다 — 못 가리면 게임 바탕 언어로
        check(JamLang.sourceFor("Compagni, pensateci voi a custodire questo Tempio...", gameSource: "en") == "it",
              "줄 판별이 확실하면 그 언어로 (이탈리아어 줄을 en 으로 돌리지 않는다)")
        check(JamLang.sourceFor("Hi!", gameSource: "en") == "en", "못 가리면 게임 언어로")
        check(JamLang.sourceFor("이미 한국어입니다", gameSource: "en") == nil, "한국어면 번역하지 않는다")
        // 못 가리는 줄에서 바탕 언어가 한국어면 돌리지 않는다.
        // (가려지는 줄은 그 언어를 쓴다 — 바탕이 한국어인 게임은 `JamPrefs.runs` 가 아예 막는다)
        check(JamLang.sourceFor("Hi!", gameSource: "ko") == nil, "못 가리는 줄 + 바탕이 한국어면 돌리지 않는다")

        // MARK: 후보 좁히기 — **섞인 게임의 짧은 줄** (이 줄이 pt 0.69 로 찍혀 "포르사"로 남았다)
        // 바탕 언어로 떠넘기는 길은 **재 보니 더 나빴다**: 영어가 많은 게임이라
        // 맞게 가려졌던 이탈리아어 짧은 줄 둘이 영어 번역기로 넘어가 되레 깨졌다.
        // 후보를 게임에 든 언어로 좁히는 것이 답이었다
        let short = "Forza, \\PN. Va' da Aster!"
        check(JamLang.of(short) == "pt", "후보를 다 열면 포르투갈어로 찍힌다 (실측 그대로)")
        check(JamLang.of(short, among: ["en", "it"]) == "it", "후보를 좁히면 이탈리아어로 바로 잡힌다")
        check(JamLang.sourceFor(short, gameSource: "en", among: ["en", "it"]) == "it", "그 줄을 이탈리아어로 돌린다")
        check(JamLang.of("Auto-Position All Sprites", among: ["en", "it"]) == "en", "프랑스어로 찍히던 짧은 영어 줄도")
        check(JamLang.of("Sconfiggi il Cardinale Chua.", among: ["en", "it"]) == "it", "맞게 가려졌던 줄은 그대로")
        check(JamLang.of("Hmph!", among: ["en"]) == "en", "후보가 하나면 판별기를 묻지 않는다")
        check(JamLang.of("Hmph!", among: ["ko"]) == nil, "후보가 한국어뿐이면 돌리지 않는다")
        check(JamLang.of(short, among: []) == "pt", "빈 목록은 좁히지 않은 것으로 본다")
        check(JamLang.of(short, among: ["xx"]) == "pt", "모르는 언어만 든 목록도 무시한다")

        // 게임에 든 언어 세기 — 찌꺼기 한 줄은 버린다
        let twoLangs = mixed + ["Non c'è niente di peggio che aspettare qualcosa che non arriverà mai.",
                                "Ricorda che un Pokémon addormentato o paralizzato è più facile da catturare!",
                                "Le tue gesta nello Xenoverse hanno fatto il giro della regione, sai?"]
        check(JamLang.present(twoLangs) == ["en", "it"], "두 언어가 든 게임: \(JamLang.present(twoLangs) ?? [])")
        check(JamLang.present(mixed) == ["en"], "한 줄뿐인 언어는 버린다: \(JamLang.present(mixed) ?? [])")
        check(JamLang.present(["짧다", "Hi"]) == nil, "줄이 모자라면 정하지 않는다")

        // MARK: 후보 목록 (4.11) — 손으로 적지 않고 물어서 만든다
        check(JamLang.detectable.count >= 24, "기본 후보가 24개 이상: \(JamLang.detectable.count)")
        check(JamLang.detectable.contains(NLLanguage(rawValue: "ko")), "도착 언어도 후보다 (이미 번역된 게임을 가리려면)")
        check(!JamLang.detectable.contains(NLLanguage(rawValue: "ms")),
              "말레이어는 후보가 아니다 — 판별기가 모른다. 설정에서 직접 고르면 된다")
        check(!JamLang.translatable.contains("ko"), "번역 가능 목록에 도착 언어는 없다")
        check(JamLang.detectable.allSatisfy(JamLang.recognizerKnows), "후보는 모두 판별기가 안다")
        // 넓힌 후보로도 긴 줄은 그대로 가려진다 (틀린 줄이 늘지 않았다)
        check(JamLang.of("The party is full, you cannot store the Pokémon there.") == "en", "넓혀도 영어는 영어")
        check(JamLang.of("Compagni, pensateci voi a custodire questo Tempio...") == "it", "넓혀도 이탈리아어는 이탈리아어")
        check(JamLang.of("きずついた ポケモンを かいふく しますか？") == "ja", "넓혀도 일본어는 일본어")
        check(JamLang.of("Чи хочеш почати супертренування?") == "uk", "새로 든 언어도 가린다 (우크라이나어)")
        check(JamLang.of("Czy chcesz rozpocząć super trening?") == "pl", "폴란드어")
        check(JamLang.of("คุณต้องการเริ่มการฝึกขั้นสูงหรือไม่") == "th", "타이어")

        // MARK: 말더듬 표기 (넷 중 둘이 번역기를 그대로 통과해 영어로 남았다)
        check(JamStutter.peel("gi-gi-girl")?.word == "girl", "겹친 머릿조각을 뗀다")
        check(JamStutter.peel("gi-gi-girl")?.repeats == 2, "조각 수를 센다")
        check(JamStutter.peel("S-So")?.word == "So", "한 글자 조각")
        check(JamStutter.peel("Wh-What's")?.word == "What's", "두 글자 조각과 아포스트로피")
        check(JamStutter.peel("뭐-뭐야,")?.word == "뭐야,", "한국어 말더듬과 뒤에 붙은 기호")
        check(JamStutter.peel("well-known") == nil, "진짜 붙임표 낱말은 건드리지 않는다")
        check(JamStutter.peel("mother-in-law") == nil, "붙임표 셋짜리 낱말")
        check(JamStutter.peel("Ho-Oh") == nil, "조각이 낱말보다 짧지 않으면 아니다")
        check(JamStutter.peel("Porygon-Z") == nil, "낱말이 한 글자면 아니다")
        check(JamStutter.peel("Pokémon") == nil, "붙임표가 없으면 아니다")

        let stutter = JamStutter.strip("Wh-What's a gi-gi-girl doin' here?!")
        check(stutter.text == "What's a girl doin' here?!", "줄에서 둘 다 뗀다")
        check(stutter.marks.count == 2, "두 군데를 적는다")
        check(stutter.marks.first?.atStart == true, "맨 앞인 것을 가린다")
        check(stutter.marks.last?.atStart == false, "가운데 것은 맨 앞이 아니다")
        check(JamStutter.reattach("뭐야, 여자가 여기서 뭐하고 있어?!", stutter.marks[0])
                == "뭐-뭐야, 여자가 여기서 뭐하고 있어?!", "첫 음절을 되풀이해 다시 붙인다")
        check(JamStutter.reattach("여자", JamStutter.Mark(repeats: 2, atStart: true)) == "여-여-여자", "두 번 더듬기")
        check(JamStutter.reattach("...", JamStutter.Mark(repeats: 1, atStart: true)) == "...", "글자로 시작하지 않으면 그대로")

        // 파이프라인을 거쳐도 — 떼고 번역하고 다시 붙는가
        let sp = JamChunker.prepare(["\\c[1]W-Wait...don't tell me that...?!"])
        check(!sp.text.contains("W-Wait"), "번역기에는 떼어 낸 꼴로 간다")
        check(sp.text.contains("Wait"), "낱말은 남는다")
        check(sp.stutter?.repeats == 1, "맨 앞 말더듬을 기억한다")
        let sr = JamChunker.restore("잠깐...그렇게 말하지 마...?!", sp)
        check(sr == ["\\c[1]잠-잠깐...그렇게 말하지 마...?!"], "머리 기호 뒤에 다시 붙는다: \(sr)")
        // 말더듬이 없는 줄은 아무 영향이 없어야 한다
        let np = JamChunker.prepare(["Everything has to be perfect!"])
        check(np.stutter == nil && np.text == "Everything has to be perfect!", "말더듬이 없으면 그대로")

        // MARK: 설정 — 켜고 언어를 알아야 돈다
        check(JamPrefs().runs == false, "기본은 끔")
        check(JamPrefs(on: true).runs == false, "켜도 원문 언어를 모르면 안 돈다")
        check(JamPrefs(on: true, src: "en").runs, "켜고 언어를 알면 돈다")
        check(JamPrefs(on: true, src: "ko").runs == false, "원문이 한국어면 돌지 않는다")

        // 설정이 게임별 파일에 들어가고 다시 나오는지 (DishPrefs 왕복)
        let pid = "selftest-jamprefs-\(UUID().uuidString.prefix(8).lowercased())"
        DishPrefsStore.shared.update(pid) { $0.jam = JamPrefs(on: true, src: "en", tone: true) }
        let got = DishPrefsStore.shared.prefs(for: pid)
        check(got.jam?.on == true && got.jam?.src == "en" && got.jam?.tone == true, "번역 설정이 저장된다")
        DishPrefsStore.shared.remove(pid)

        // 사전 상태 한 줄
        let sid = "selftest-jamsum-\(UUID().uuidString.prefix(8).lowercased())"
        defer { JamShelf.remove(sid) }
        check(JamShelf.summary(sid) == "아직 없어요", "빈 사전은 '아직 없어요'")
        JamShelf.update(sid) { d in
            _ = d.put("Hello", .init(t: "안녕", by: .nmt))
            _ = d.put("Bye", .init(t: "잘 가", by: .user))
            return d.put(word: "Aster", .init(t: "아스터", kind: "인물", canon: false, by: .user))
        }
        let sum = JamShelf.summary(sid)
        check(sum.contains("번역한 글 2개") && sum.contains("1개 정함") && sum.contains("직접 고친 글 1개"),
              "사전 상태를 한 줄로 적는다")

        // MARK: 글꼴 돌리기 (5.5) — 번역이 맞아도 글꼴에 글자가 없으면 두부가 나온다
        //
        // 엔진에 글자별 폴백이 없고(font.cpp:552) 윈도 글꼴 이름 22개가 한글 0자인
        // liberation 에 묶여 있다(font.cpp:134). 그래서 "게임이 적은 이름 하나만 돌린다"로는 모자라다
        let asciiOnly = CharacterSet(charactersIn: " !?.,ABCdefgh0123")
        let hangulFont = asciiOnly.union(CharacterSet(charactersIn: "가힣한글"))
        check(!JamFont.covers(asciiOnly, "가힣"), "영문만 있는 글꼴은 한글을 못 그린다")
        check(JamFont.covers(hangulFont, "가힣"), "한글 있는 글꼴은 그릴 수 있다")
        check(JamFont.covers(asciiOnly, ""), "영어는 재 볼 글자가 없다")

        let pool = ["wenquanyi micro hei": hangulFont, "liberation sans": asciiOnly]
        // 실제로 겪은 것: 게임이 Galmuri11 에서 영문만 남겨 12KB 로 줄여 넣었다
        let cut = ["galmuri11": asciiOnly]
        let sub1 = JamFont.plan(own: [], probe: "가힣", mine: cut, pool: pool)
        check(sub1.contains("galmuri11>wenquanyi micro hei"), "게임이 들고 온 영문 글꼴을 돌린다")
        check(sub1.contains("arial>wenquanyi micro hei"), "엔진이 liberation 으로 묶는 윈도 이름도 돌린다")
        check(sub1.contains("ms pgothic>wenquanyi micro hei"), "기기에 없는 RPG Maker 기본 이름도 돌린다")
        check(!sub1.contains("wenquanyi micro hei>"), "돌려 보낼 글꼴 자신은 돌리지 않는다")
        check(Set(sub1).count == sub1.count, "같은 이름을 두 번 적지 않는다")

        // 실기기에서 잡은 것: 게임은 `Font.default_name = ["Galmuri11 Regular", "Galmuri11", ...]`
        // 로 **SFNT ID 1 쪽을 먼저 부르는데** CoreText 는 가족 이름을 `Galmuri11` 로 정규화한다.
        // 이름 변형을 다 모으지 않으면 게임이 부르는 이름과 어긋나 두부가 그대로 남는다
        let cutAll = ["galmuri11": asciiOnly, "galmuri11 regular": asciiOnly,
                      "galmuri11-regular": asciiOnly]
        let sub4 = JamFont.plan(own: [], probe: "가힣", mine: cutAll, pool: pool)
        check(sub4.contains("galmuri11 regular>wenquanyi micro hei"),
              "게임이 먼저 부르는 `가족 하위` 이름도 돌린다")
        check(sub4.contains("galmuri11>wenquanyi micro hei"), "정규화된 가족 이름도 함께 돌린다")

        // 게임이 한글 있는 글꼴을 들고 왔으면 그건 그대로 둔다
        let sub2 = JamFont.plan(own: [], probe: "가힣", mine: ["mygame": hangulFont], pool: pool)
        check(!sub2.contains { $0.hasPrefix("mygame>") }, "한글 있는 게임 글꼴은 건드리지 않는다")

        // 게임 자신의 fontSub 는 살리고, 그것이 못 그리는 글꼴을 가리킬 때만 다시 돌린다
        let sub3 = JamFont.plan(own: ["굴림>mygame", "arial>"], probe: "가힣",
                              mine: ["mygame": hangulFont], pool: pool)
        check(sub3.first == "굴림>mygame" && sub3[1] == "arial>", "게임 fontSub 가 앞에 그대로 남는다")
        check(!sub3.contains("굴림>wenquanyi micro hei"), "한글 되는 곳을 가리키면 그 이름은 그대로")
        check(sub3.contains("arial>wenquanyi micro hei"), "빈 쪽(liberation)을 가리키면 다시 돌린다")

        // 영어로 번역할 때는 돌릴 것이 없다 — 아스키 없는 글꼴은 없다
        check(JamFont.subs(game: URL(fileURLWithPath: "/nope"), shared: nil,
                           own: ["a>b"], target: JamTargets.find("en")!) == ["a>b"],
              "영어는 글꼴을 돌리지 않는다")
        // 돌려 보낼 글꼴이 없으면 아무것도 하지 않는다 (엔진이 글꼴을 빼는 날 대비)
        check(JamFont.subs(game: URL(fileURLWithPath: "/nope"), shared: URL(fileURLWithPath: "/nope"),
                           own: [], target: JamTargets.find("ko")!) == [],
              "공용 글꼴을 못 읽으면 건너뛴다")

        // 열어 둔 11개 언어가 모두 재 볼 글자를 갖는다 (영어만 비어 있다)
        for t in JamTargets.open where t.code != "en" {
            check(!t.fontProbe.isEmpty, "\(t.code) 에 fontProbe 가 있다")
        }

        // 엔진이 실제로 들고 다니는 글꼴이 11개 언어를 다 덮는가.
        // 프레임워크가 없는 빌드에서는 건너뛴다
        if let fonts = BrassBowlEngine.sharedFontsDir {
            let have = JamFont.scan(fonts)
            if let fb = have[JamFont.fallback] {
                for t in JamTargets.open {
                    check(JamFont.covers(fb, t.fontProbe), "엔진 글꼴이 \(t.code) 를 그릴 수 있다")
                }
            } else {
                NSLog("[Jam] selftest 건너뜀: 공용 글꼴에 \(JamFont.fallback) 가 없다 — \(have.keys.sorted())")
            }
        }

        // MARK: 수확 (5.4) — 게임 파일에서 글을 통째로 긁어온다
        //
        // 자료는 **진짜 Ruby 가 `Marshal.dump` 한 것**이다(`tools/` 가 아니라 여기 박아 둔다 —
        // 맥에서만 만들 수 있고, 기기에서도 같은 바이트로 재야 한다).
        // RPG Maker 자료와 같은 꼴: 맵 > 이벤트 > 명령 목록, 아이템, 시스템 용어
        let fixture = Data(base64Encoded: """
        BAh7CDoIbWFwbzoNUlBHOjpNYXAHOgxAZXZlbnRzewZpBm86D1JQRzo6RXZlbnQHOgpAbGlzdFsNbzoWUlBHOjpFdmVu
        dENvbW1hbmQIOgpAY29kZWlqOhBAcGFyYW1ldGVyc1sGSSIZSG9uZXksIGxvb2sgYXQgdGhlbSEGOgZFVDoMQGluZGVu
        dGkAbzsKCDsLaQKRATsMWwZJIhdJdCdzIGEgbG92ZWx5IGRheS4GOw1UOw5pAG87Cgg7C2lrOwxbB1sISSIIWWVzBjsN
        VEkiB05vBjsNVEkiEE1heWJlIGxhdGVyBjsNVGkAOw5pAG87Cgg7C2kCkgE7DFsHaQBJIghZZXMGOw1UOw5pAG87Cgg7
        C2lxOwxbBkkiJWRldmVsb3BlciBub3RlLCBkbyBub3QgdHJhbnNsYXRlBjsNVDsOaQBvOwoIOwtpajsMWwlJIg1mYWNl
        LnBuZwY7DVRpAGkAaQc7DmkAbzsKCDsLaQKRATsMWwZJIhhXZWxjb21lIHRvIHRoZSBsYWIhBjsNVDsOaQBvOwoIOwtp
        ApEBOwxbBkAhOw5pADoKQG5hbWVJIgpFVjAwMQY7DVQ6EEB0aWxlc2V0X2lkaQY6Cml0ZW1zWwdvOg5SUEc6Okl0ZW0I
        Ow9JIgtQb3Rpb24GOw1UOhFAZGVzY3JpcHRpb25JIhRSZXN0b3JlcyAyMCBIUC4GOw1UOg9AaWNvbl9uYW1lSSINaWNv
        bi5wbmcGOw1UbzsSCDsPSSIGYQY7DVQ7E0kiBngGOw1UOxRJIg1pY29uLnBuZwY7DVQ6CndvcmRzbzoXUlBHOjpTeXN0
        ZW06OldvcmRzCDoKQGdvbGRJIglHb2xkBjsNVDoIQGhwSSIHSFAGOw1UOgpAaXRlbUkiCUl0ZW0GOw1U
        """.replacingOccurrences(of: "\n", with: ""))
        check(fixture != nil, "수확 시험 자료를 읽는다")
        if let fixture, let tree = JamMarshal.read(fixture) {
            var got = JamHarvest.countsForTest(tree)
            check(got["Honey, look at them!"] == 1, "XP 101(인자 하나)은 대사다")
            check(got["It's a lovely day."] == 1, "401 은 이어지는 대사다")
            check(got["Yes"] != nil && got["Maybe later"] != nil, "102 선택지를 다 줍는다")
            check(got["face.png"] == nil, "VX 101(인자 넷)은 얼굴 그림이라 건드리지 않는다")
            check(got["developer note, do not translate"] == nil, "108 제작자 메모는 긁지 않는다")
            check(got["Welcome to the lab!"] == 2, "두 번 나온 글을 **두 번으로 센다** (이어 가리킴을 풀었다)")
            check(got["Potion"] == 1 && got["Restores 20 HP."] == 1, "아이템 이름과 설명")
            check(got["icon.png"] == nil, "그림 파일 이름은 긁지 않는다")
            check(got["Gold"] != nil && got["Item"] != nil, "시스템 용어는 전부 화면에 나오는 말이다")
            check(got["a"] == nil && got["x"] == nil, "한 글자는 긁지 않는다")
            check(got["EV001"] == nil, "이벤트 이름은 화면에 안 나온다")
            got.removeAll()
        } else {
            check(false, "수확 시험 자료를 Marshal 로 읽는다")
        }

        // Essentials 는 메뉴·전투 글을 스크립트 안 `_INTL("...")` 로 들고 있다
        let code = """
        msg = _INTL("Where are you going?")
        pbMessage(_INTL("You got {1}!", item))
        txt = _ISPRINTF("{1:d} left", n)
        skip = _INTL(variable)
        esc  = _INTL("He said \\"hi\\" to me")
        """
        let intl = JamHarvest.intlStrings(code)
        check(intl.contains("Where are you going?"), "_INTL 의 글을 꺼낸다")
        check(intl.contains("You got {1}!"), "치환 자리표가 남은 꼴 그대로 꺼낸다")
        check(intl.contains("{1:d} left"), "_ISPRINTF 도 꺼낸다")
        check(intl.contains(#"He said "hi" to me"#), "따옴표 이스케이프를 푼다")
        check(intl.count == 4, "변수를 넘긴 _INTL 은 꺼낼 글이 없다")

        // MARK: 0단계 추리기 — 번역할 값이 없는 줄에 1.2초를 내지 않는다 (2026-12-02 기기 로그)
        let W = JamHarvest.worthTranslating
        check(W("Where are you going?"), "평범한 문장은 통과")
        check(W("Hi"), "짧아도 자리표가 없으면 통과")
        check(W("You got {1}!"), "자리표가 있어도 말이 남으면 통과")
        check(W("<i>Gooot...!</i>"), "꾸밈표만 두른 말은 통과")
        check(!W("{1}  Lv.{2}  {3}"), "서식 문자열은 거른다")
        check(!W("{1:02d}m {2:02d}s"), "시간 서식은 거른다")
        check(!W("{1} {2} ({3}) x{4}"), "자리표만 있는 줄은 거른다")
        check(!W("[GLOBAL METADATA]"), "PBS 구역 머리는 거른다")
        check(!W("[Play user's cry]"), "통째로 대괄호면 안쪽에 말이 있어도 거른다")
        check(!W("   "), "빈 줄은 거른다")

        // MARK: 2단계 — 읽을 거리 고르기 (모델 없이 되는 부분만)
        check(JamRead.isStory("Welcome to the Sunshine Circus, young trainer!"), "긴 대사는 읽을 거리")
        check(!JamRead.isStory("Yes"), "한 낱말은 아니다")
        check(!JamRead.isStory("{1} {2} {3} {4} {5} {6} {7} {8} {9} {10}"), "자리표 덩어리는 아니다")
        check(JamRead.kindName("person") == "인물", "갈래를 앱 표기로")
        check(JamRead.kindName("Place") == "지명", "큰 글자도 알아본다")
        check(JamRead.kindName("umm") == nil, "모르는 갈래는 비워 둔다")
        let picked = JamRead.sample(["Welcome to the Sunshine Circus, young trainer!": 9,
                                     "Hi": 99,
                                     "The old gym leader waited by the river for a long time.": 3])
        check(picked.count == 2, "짧은 말은 빠진다")
        check(picked.first?.contains("Sunshine") == true, "많이 나온 것이 먼저")
        // 다른 언어가 더 자주 나와도 번역할 언어만 읽힌다 (2026-12-02: 줄거리가 통째로 이탈리아어였다)
        let twoTongues = ["Non puoi andare verso questa direzione perche qualcuno ti ha notato.": 99,
                          "The old gym leader waited by the river for a long time.": 3]
        check(JamRead.sample(twoTongues, lang: "en") == ["The old gym leader waited by the river for a long time."],
              "번역할 언어만 고른다")
        check(JamRead.sample(twoTongues).count == 2, "언어를 안 주면 다 고른다")
        let made = JamRead.batches(["12345678", "12345678", "12345678"], chars: 10)
        check(made.count == 3, "문맥 창에 맞춰 나눈다")

        // MARK: MV·MZ 는 파일 이름이 갈래를 알려 준다 (JSON 에는 객체 종류가 없다)
        check(JamHarvest.nounKind(forFile: "Actors") == "인물", "Actors.json 은 인물")
        check(JamHarvest.nounKind(forFile: "skills") == "기술", "작은 글자도 알아본다")
        check(JamHarvest.nounKind(forFile: "Weapons") == "도구", "무기·방어구도 도구")
        check(JamHarvest.nounKind(forFile: "Map001") == nil, "맵은 꺼내지 않는다")
        check(JamHarvest.nounKind(forFile: "System") == nil, "모르는 파일은 비워 둔다")

        // MARK: 이어가기 — 앱이 꺼져도 한 일이 남아야 한다 (2026-12-02 실기기)
        //
        // 미리 번역은 몇 시간짜리라 **저장이 조용히 안 되는 것이 가장 비싼 버그**다.
        // 한 세션 안에서는 메모리 사전이 살아 있어 멀쩡해 보이고, 앱을 다시 켜야 드러난다.
        // 실제로 상한(8MB)을 넘긴 사전이 저장도 읽기도 통째로 버려지고 있었다
        check(JamDict.maxFileBytes >= 32 * 1024 * 1024,
              "사전 상한이 게임 한 벌을 담을 만큼 크다 (만 줄짜리가 보통이다)")

        let keepID = "selftest-jam-keep"
        JamShelf.remove(keepID)
        JamShelf.update(keepID) { d in
            for i in 0..<2000 { d.put("source line number \(i) in the game", .init(t: "게임 안 \(i)번째 줄", by: .nmt)) }
            return true
        }
        check(JamShelf.flush(keepID) == 1, "2천 줄짜리 사전이 파일로 저장된다")
        check(JamShelf.load(keepID).lines.count == 2000, "저장한 줄이 그대로 있다")
        JamShelf.remove(keepID)

        // MARK: 덧붙이기 기록 — 앱이 예고 없이 죽어도 그 줄까지는 남는다 (PIPELINE 3장)
        //
        // 사전 전체를 다시 쓰는 방식은 **자주 저장할수록 더 나빠진다**(만 줄이면 수 MB).
        // 그래서 드물게 저장했고, 드물게 저장하니 죽을 때 날아갔다. 한 줄만 덧붙이는 길을 둔다
        let jid = "selftest-jam-jrnl"
        JamShelf.remove(jid)
        JamJournal.append(jid, "The seal is broken!", "봉인이 깨졌다!")
        JamJournal.append(jid, "Line\twith\ttabs", "탭\t있는\t줄")
        JamJournal.append(jid, "Two\nlines", "두\n줄")
        let rows = JamJournal.replay(jid)
        check(rows.count == 3, "덧붙인 세 줄이 그대로 읽힌다")
        check(rows.first?.1 == "봉인이 깨졌다!", "번역이 그대로")
        check(rows.contains { $0.0 == "Line\twith\ttabs" && $0.1 == "탭\t있는\t줄" }, "탭이 든 줄도 왕복한다")
        check(rows.contains { $0.0 == "Two\nlines" && $0.1 == "두\n줄" }, "줄바꿈이 든 줄도 왕복한다")

        // 쓰다 죽은 반 줄은 버린다
        if let h = try? FileHandle(forWritingTo: JamJournal.url(jid)) {
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: Data("Half a row with no tab".utf8))   // 줄바꿈 없이 끝
            try? h.close()
        }
        check(JamJournal.replay(jid).count == 3, "쓰다 만 마지막 줄은 버린다")

        // 사전을 켤 때 기록이 덮어 읽힌다 → 이어하기
        check(JamShelf.load(jid).lookup("The seal is broken!") == "봉인이 깨졌다!",
              "앱을 다시 켜면 기록이 사전으로 들어온다")
        // 접고 나면 기록은 비워진다 (사전에 들어갔으므로)
        _ = JamShelf.flush(jid)
        check(JamJournal.replay(jid).isEmpty, "접은 뒤에는 기록이 비어 있다")
        JamShelf.remove(jid)

        // 어디까지 갔는지 — 도착 언어가 바뀌면 이어가지 않는다 (처음부터 다시 번역해야 한다)
        let sid2 = "selftest-jam-state"
        let here = URL(fileURLWithPath: NSTemporaryDirectory())
        JamProgress.clear(sid2)
        JamProgress.save(sid2, game: here, JamState(stage: 3, done: 120, total: 800, target: "ko"))
        check(JamProgress.load(sid2, game: here, target: "ko")?.done == 120, "어디까지 갔는지 남는다")
        check(JamProgress.load(sid2, game: here, target: "ja") == nil, "도착 언어가 다르면 이어가지 않는다")
        JamProgress.clear(sid2)

        // MARK: 받침 조사 (5-B)
        check(JamJosa.jongseong("돌") == 8, "ㄹ 받침을 가린다")
        check(JamJosa.jongseong("드") == 0, "받침 없음을 가린다")
        check(JamJosa.jongseong("A") == nil, "한글이 아니면 손대지 않는다")
        check(JamJosa.join("천둥의 돌", JamJosa.all[2]) == "천둥의 돌을", "받침 있으면 을")
        check(JamJosa.join("에메랄드", JamJosa.all[2]) == "에메랄드를", "받침 없으면 를")
        check(JamJosa.join("칼", JamJosa.all[4]) == "칼로", "ㄹ 받침은 으로가 아니라 로")
        check(JamJosa.join("손", JamJosa.all[4]) == "손으로", "다른 받침은 으로")
        check(JamJosa.replace("에메랄드를 주세요", "에메랄드", "천둥의 돌") == "천둥의 돌을 주세요",
              "바꿔 끼우며 조사를 고친다")
        check(JamJosa.replace("칼으로 베었다", "칼", "칼") == "칼로 베었다", "틀린 조사를 바로잡는다")

        // MARK: 골든 테스트 — 지난 실험에서 실제로 깨졌던 네 줄 (PIPELINE 1단계)
        func golden(_ n: Int, _ raw: String, _ ko: String, terms: [String: String] = [:]) -> String {
            let st = JamCode.strip(raw)
            check(!st.text.contains("\\"), "#\(n) 번역기에 역슬래시를 넘기지 않는다: \(st.text)")
            return JamCode.restore(ko, st, terms: terms)
        }

        // #1 화자 이름이 증발했었다
        let g1raw = "\\c[1]Prof. Oak\\c[0]: Hello there, \\n[1]!"
        let g1 = JamCode.strip(g1raw, speakerLead: true)
        check(g1.lead == "\\c[1]Prof. Oak\\c[0]: ", "#1 문두 화자 태그를 떼어 둔다: \(g1.lead)")
        check(g1.text == "Hello there, Emma!", "#1 이름은 대리 이름으로: \(g1.text)")
        let g1out = JamCode.restore("안녕하세요, 에마!", g1)
        check(g1out == "\\c[1]Prof. Oak\\c[0]: 안녕하세요, \\n[1]!", "#1 되돌림: \(g1out)")

        // #2 주어가 증발했었다
        let g2 = JamCode.strip("\\PN hesitated for a moment.\\.")
        check(g2.text == "Emma hesitated for a moment.", "#2 주어가 남는다: \(g2.text)")
        check(g2.tail == "\\.", "#2 문미 기호를 떼어 둔다: \(g2.tail)")
        let g2out = JamCode.restore("에마는 잠시 망설였다.", g2)
        check(g2out == "\\PN은(는) 잠시 망설였다.\\.", "#2 되돌림: \(g2out)")

        // #3 진짜 개행이 끼어들고 순서가 뒤집혔었다
        let g3 = JamCode.strip("\\n[1] is thinking...\\wt[20]")
        check(g3.text == "Emma is thinking...", "#3 본문만 남는다: \(g3.text)")
        check(g3.tail == "\\wt[20]", "#3 대기 기호를 떼어 둔다: \(g3.tail)")
        let g3out = JamCode.restore("에마는 생각 중이다...", g3)
        check(!g3out.contains("\n"), "#3 진짜 개행이 섞이지 않는다")
        check(g3out == "\\n[1]은(는) 생각 중이다...\\wt[20]", "#3 되돌림: \(g3out)")

        // #4 의문문이 명령문이 되고 태그가 깨졌었다
        let g4 = JamCode.strip("Give \\c[6]Thunder Stone\\c[0] to \\n[2]?", colorAvatars: true)
        check(g4.text == "Give emerald to Emma?", "#4 색 구간과 이름이 대리 이름으로: \(g4.text)")
        let g4out = JamCode.restore("에마에게 에메랄드를 줄까요?", g4, terms: ["emerald": "천둥의 돌"])
        check(g4out == "\\n[2]에게 \\c[6]천둥의 돌\\c[0]을 줄까요?", "#4 되돌림 + 조사 교정: \(g4out)")

        // MARK: 못 찾으면 알려 준다 — **조용히 틀리는 것이 가장 나쁘다**
        //
        // 실기기 측정(2026-12-02): 대리 이름의 한국어 꼴을 짐작으로 적었더니(`에마`)
        // 번역기는 `에마` 를 내놓았고 되돌리기가 조용히 실패했다. 결과는 `안녕, 에마!` —
        // 플레이어 이름 자리에 모르는 이름이 박히는데 문장은 멀쩡해 보인다
        let miss = JamCode.strip("\\n[1] is thinking...\\wt[20]")
        let found = JamCode.checked("에마는 생각 중이다...", miss, forms: ["Emma": "에마"])
        check(found.missing.isEmpty, "찾으면 빈 목록")
        check(found.text == "\\n[1]은(는) 생각 중이다...\\wt[20]", "찾으면 제자리로: \(found.text)")

        // 일부러 **다른 꼴**을 넣는다 — 번역기가 `엠마` 를 내놓았는데 우리가 `에마` 를 찾는 상황
        let lost = JamCode.checked("엠마는 생각 중이다...", miss, forms: ["Emma": "에마"])
        check(lost.missing == ["Emma"], "못 찾으면 이름을 알려 준다: \(lost.missing)")

        // MARK: Essentials 번역 파일 — 읽고, 같은 칸 구조로 쓴다 (docs/translate/patch-plan.md 3.2·3.3)
        //
        // 자료는 **진짜 Ruby 가 `Marshal.dump` 한 것**이다. `msgTop` 은 기본 파일 꼴(열쇠와 값이 같다),
        // `msgWant` 는 같은 번역을 넣어 Ruby 가 지은 정답이다 — 우리가 쓴 것과 **바이트까지** 견준다
        let msgTop = Data(base64Encoded: "BAhbCVsJMHsHSSIfSGVsbG8gdGhlcmUhXG5Ib3cgYXJlIHlvdT8GOgZFVEkiH0hlbGxvIHRoZXJlIVxuSG93IGFyZSB5b3U/BjsAVEkiEFNoYXJlZCBsaW5lBjsAVEkiEFNoYXJlZCBsaW5lBjsAVDB7B0AKQAtJIhMgIHNwYWNlZCAga2V5IAY7AFRJIhMgIHNwYWNlZCAga2V5IAY7AFR7B0kiDkJ1bGJhc2F1cgY7AFRJIg5CdWxiYXNhdXIGOwBUSSILUG90aW9uBjsAVEkiC1BvdGlvbgY7AFQwewdJIhFZb3UgZ290IHsxfSEGOwBUSSIRWW91IGdvdCB7MX0hBjsAVEkiAAY7AFRJIgAGOwBU")
        let msgWant = Data(base64Encoded: "BAhbCVsJMHsGSSIfSGVsbG8gdGhlcmUhXG5Ib3cgYXJlIHlvdT8GOgZFVEkiGeyViOuFlSFcbuyemCDsp4DrgrQ/BjsAVDAwewZJIg5CdWxiYXNhdXIGOwBUSSIR7J207IOB7ZW07JSoBjsAVDB7BkkiEVlvdSBnb3QgezF9IQY7AFRJIht7MX3snYQo66W8KSDslrvsl4jri6QhBjsAVA==")
        let msgOld = Data(base64Encoded: "BAhbB1sHMHsGSSIJSG9sYQY6BkVUSSIJSG9sYQY7AFRbCEkiAAY7AFRJIg5CdWxiYXNhdXIGOwBUSSIMSXZ5c2F1cgY7AFQ=")
        if let msgTop, let top = JamMarshal.read(msgTop) {
            check(JamMessages.looksRight(top), "새 꼴 번역 파일을 알아본다")
            var keys: [String: Int] = [:]
            JamMessages.keys(in: top, into: &keys)
            check(keys["Hello there!\\nHow are you?"] == 1, "이벤트 글을 이어 붙인 꼴 그대로 줍는다")
            check(keys["Shared line"] == 2, "두 맵에 나온 글은 둘로 센다 (이어 가리킴을 풀었다)")
            check(keys["  spaced  key "] == 1, "열쇠의 공백을 다듬지 않는다 — 게임이 찾는 꼴 그대로여야 한다")
            check(keys["Bulbasaur"] == 1 && keys["You got {1}!"] == 1, "이름과 스크립트 글도 줍는다")
            check(keys[""] == nil, "빈 열쇠는 줍지 않는다")

            let table = ["Hello there!\\nHow are you?": "안녕!\\n잘 지내?", "Bulbasaur": "이상해씨",
                         "You got {1}!": "{1}을(를) 얻었다!", "Potion": "Potion"]
            if let built = JamMessages.build(like: top, translate: { table[$0] }) {
                check(built.total == 7 && built.filled == 3, "번역이 있는 자리만 넣는다: \(built.filled)/\(built.total)")
                check(built.data == msgWant, "Ruby 가 지은 것과 바이트까지 같다")
                if case .array(let slots)? = JamMarshal.read(built.data) {
                    check(slots.count == 4, "맨 위 칸 수를 지킨다 (칸 번호 = 글 갈래)")
                    if case .array(let maps) = slots[0] {
                        check(maps.count == 4, "맵 칸 수를 지킨다 (칸 번호 = 맵 번호)")
                        if case .hash(let kv) = maps[1] {
                            check(kv.count == 1 && kv[0].value.asString == "안녕!\\n잘 지내?", "번역이 제자리에 들어간다")
                        } else { check(false, "맵 1 은 해시다") }
                        if case .none = maps[3] {} else { check(false, "번역이 하나도 없는 맵은 nil 이다") }
                    } else { check(false, "0번 칸은 맵 배열이다") }
                    if case .none = slots[2] {} else { check(false, "빈 칸은 nil 로 남는다") }
                } else { check(false, "쓴 파일을 다시 읽는다") }
            } else { check(false, "번역 파일을 짓는다") }
            // 원문과 같은 번역만 있으면 아무것도 넣지 않는다 — 게임이 원문으로 떨어뜨린다
            check(JamMessages.build(like: top, translate: { $0 })?.filled == 0, "원문 그대로인 번역은 넣지 않는다")
        } else {
            check(false, "번역 파일 시험 자료를 읽는다")
        }
        if let msgOld, let old = JamMarshal.read(msgOld) {
            check(!JamMessages.looksRight(old), "옛 꼴(번호로 찾는 글자열 배열)은 새 꼴로 보지 않는다")
            check(JamMessages.build(like: old, translate: { $0 + "!" }) == nil, "옛 꼴에는 쓰지 않는다")
        }
        check(JamMessages.isOurs("messages_bingsu_core.dat") && JamMessages.isOurs("messages_bingsu_game.dat"),
              "우리가 쓴 파일을 알아본다")
        check(!JamMessages.isOurs("messages_core.dat") && !JamMessages.isOurs("messages_kor_game.dat"),
              "게임의 파일은 우리 것이 아니다")

        // 이름만 있는 줄은 번역할 줄에서 뺀다. 문장 안에 이름이 든 줄은 남긴다
        let nounWords: [String: JamDict.Word] = ["Bulbasaur": .init(t: "Bulbasaur", kind: "포켓몬", canon: true, by: .auto)]
        let thinned = JamPrep.withoutNouns(["Bulbasaur": 3, "Bulbasaur used Tackle!": 1, "Potion": 1], words: nounWords)
        check(thinned["Bulbasaur"] == nil, "이름만 있는 줄은 뺀다")
        check(thinned["Bulbasaur used Tackle!"] == 1 && thinned["Potion"] == 1, "이름이 든 문장과 등록 안 된 말은 남긴다")
        check(JamPrep.withoutNouns(["Bulbasaur": 1], words: [:]).count == 1, "고유명사 사전이 비어 있으면 그대로다")

        // 번역 진행 기록 — 폰 안에 줄마다 시각을 붙여 남긴다
        let trailID = "selftest-jam-trail"
        JamTrail.remove(trailID)
        JamTrail.note(trailID, "시작 · 남은 3줄")
        JamTrail.note(trailID, "끝 · 번역 3줄")
        let trail = (try? String(contentsOf: JamTrail.url(trailID), encoding: .utf8)) ?? ""
        let trailLines = trail.split(separator: "\n")
        check(trailLines.count == 2, "기록을 줄마다 덧붙인다: \(trailLines.count)줄")
        check(trailLines.first?.hasSuffix("시작 · 남은 3줄") == true && trailLines.first?.first?.isNumber == true,
              "줄 앞에 시각이 붙는다")
        for i in 0..<400 { JamTrail.note(trailID, "지나간 \(i)줄 · 채우는 글 채우는 글 채우는 글 채우는 글") }
        JamTrail.trim(trailID, over: 10_000, keep: 4_000)
        let trimmed = (try? String(contentsOf: JamTrail.url(trailID), encoding: .utf8)) ?? ""
        check(trimmed.utf8.count <= 4_000 && trimmed.hasSuffix("채우는 글\n"), "커지면 뒤쪽만 남긴다: \(trimmed.utf8.count)바이트")
        check(trimmed.split(separator: "\n").first?.first?.isNumber == true, "잘린 첫 줄은 버린다")
        JamTrail.remove(trailID)

        // 진행 — 최근 줄들의 시각으로 한 줄 걸리는 시간을 낸다
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        check(JamPrep.Progress.pace(from: (0..<5).map { t0.addingTimeInterval(Double($0)) }) == nil, "표본이 적으면 속도를 말하지 않는다")
        let steady = JamPrep.Progress.pace(from: (0..<40).map { t0.addingTimeInterval(Double($0) * 0.5) })
        check(steady.map { abs($0 - 0.5) < 0.001 } == true, "고르게 돈 속도를 낸다: \(steady ?? -1)")
        let p57 = JamPrep.Progress(total: 17_060, made: 5_686, pace: 0.5)
        check(Int(p57.ratio * 100) == 33 && Int(p57.plan.seconds) == 5_687, "진행률과 남은 시간: \(Int(p57.ratio * 100))% · \(Int(p57.plan.seconds))초")

        // 타입 이름 — 표로 넣고, 타입 이름 칸에서만 쓴다
        let ko = JamMessages.types(for: "ko")
        check(ko.count == 18 && ko["Fairy"] == "페어리" && ko["Psychic"] == "에스퍼", "타입 이름 표 18개")
        check(JamMessages.types(for: "ko-KR")["Dark"] == "악" && JamMessages.types(for: "fr").isEmpty, "지역이 붙어도 찾고, 없는 언어는 빈 표")
        func str(_ s: String) -> RubyValue { .string(s) }
        let typeSlot: [(key: RubyValue, value: RubyValue)] = (Array(ko.keys) + ["???"]).map { (key: str($0), value: str($0)) }
        let otherSlot: [(key: RubyValue, value: RubyValue)] = ["Normal", "Slow", "Fast", "Water"].map { (key: str($0), value: str($0)) }
        check(JamMessages.isTypeSlot(typeSlot, ko), "타입 이름 칸을 내용으로 알아본다")
        check(!JamMessages.isTypeSlot(otherSlot, ko), "타입 이름이 몇 개 섞인 다른 칸은 타입 칸이 아니다")
        let typeTop = RubyValue.array([.array([.none]), .hash(otherSlot), .hash(typeSlot)])
        if let b = JamMessages.build(like: typeTop, types: ko, translate: { $0 == "Water" ? "물을 싣다" : nil }),
           case .array(let ts)? = JamMarshal.read(b.data), ts.count == 3,
           case .hash(let o) = ts[1], case .hash(let ty) = ts[2] {
            let got = Dictionary(uniqueKeysWithValues: ty.compactMap { p in p.key.asString.flatMap { k in p.value.asString.map { (k, $0) } } })
            check(got["Water"] == "물" && got["Fairy"] == "페어리" && got["???"] == nil, "타입 칸에는 번역 대신 표가 들어간다")
            check(o.count == 1 && o[0].value.asString == "물을 싣다", "다른 칸의 Water 는 표를 쓰지 않는다 (Normal 도 그대로)")
        } else { check(false, "타입 이름이 든 번역 파일을 짓는다") }

        // 게임 폴더에 끼우기 — 기존 파일을 건드리지 않고, 지문도 그대로다
        let fm = FileManager.default
        let play = fm.temporaryDirectory.appendingPathComponent("bingsu-jam-msg-test", isDirectory: true)
        try? fm.removeItem(at: play)
        let playData = play.appendingPathComponent("Data", isDirectory: true)
        if let msgTop, (try? fm.createDirectory(at: playData, withIntermediateDirectories: true)) != nil,
           (try? msgTop.write(to: playData.appendingPathComponent("messages_game.dat"))) != nil {
            let before = JamHarvestCache.Mark.of(play)
            check(JamMessages.keys(play)?.count == 6, "게임 폴더에서 열쇠를 읽는다")
            let got = JamHarvest.rgss(play)
            check(got["Hello there!\\nHow are you?"] == 1 && got["Shared line"] == 2, "수확이 번역 파일의 열쇠를 쓴다")
            let report = JamMessages.install(play) { $0 == "Bulbasaur" ? "이상해씨" : nil }
            check(report?.files == 1 && report?.filled == 1, "번역 파일을 써 넣는다")
            check(fm.fileExists(atPath: playData.appendingPathComponent("messages_bingsu_game.dat").path), "우리 파일이 생긴다")
            check((try? Data(contentsOf: playData.appendingPathComponent("messages_game.dat"))) == msgTop, "게임의 파일은 그대로다")
            check(JamHarvestCache.Mark.of(play) == before, "끼워도 게임 폴더 지문이 그대로다")
            JamMessages.uninstall(play)
            check(!fm.fileExists(atPath: playData.appendingPathComponent("messages_bingsu_game.dat").path), "치우면 없어진다")
        } else {
            check(false, "번역 파일 시험 폴더를 만든다")
        }
        try? fm.removeItem(at: play)


        // MARK: 말투 고치기 — 한국어 문장 끝 · 화자의 종류 · 줄마다 할 일
        let wrong = JamKoreanCases.failures()
        wrong.prefix(5).forEach { NSLog("[Jam] selftest 말투 \($0)") }
        check(wrong.isEmpty, "한국어 문장 끝 본보기 \(JamKoreanCases.count)개")
        check(JamKorean.honorificLine("Sir! Yes, sir!") && !JamKorean.honorificLine("Sir Turon is here."), "부르는 sir 와 칭호 Sir 를 가른다")
        check(JamKorean.honorificTerms("네, 폐하?", source: "Yes, Your Highness?") == "네, 전하?", "Highness 는 전하로 맞춘다")
        check(JamTone.key("  Hello   there \n") == "Hello there", "열쇠를 게임과 같은 규칙으로 다듬는다")
        if let cues = JamToneStore.cues {
            let clerk = JamTone.judge(["Welcome to the Poké Mart!", "Would you like anything else?", "Thank you for your purchase!"], sprite: "trainer/clerk", cues: cues)
            check(clerk.verdict == .polite && clerk.kind == "점원", "점원을 알아본다")
            let thug = JamTone.judge(["Get lost, you little brat!", "You'll pay for that, fool!"], sprite: "", cues: cues)
            check(thug.verdict == .casual && thug.kind == "적대", "싸움 거는 사람을 알아본다")
            let plain = JamTone.judge(["The weather is nice today.", "I live in this town."], sprite: "", cues: cues)
            check(plain.verdict == .unknown && plain.kind == "모름", "단서가 없으면 모름이다")
            check(JamTone.act(kind: plain.kind, line: .init(source: "I live in this town.", toPlayer: true)) == .casual, "모르면 반말이다")
            check(JamTone.act(kind: "격식", line: .init(source: "We move at dawn.", toPlayer: false)) == .keep, "격식 화자가 다른 인물에게 한 줄은 두다")
            check(JamTone.act(kind: "또래", line: .init(source: "Yes, Your Highness?", toPlayer: true)) == .honor, "경칭이 든 줄은 화자의 말투로 바꾸지 않는다")
            let two = JamTone.plan([.init(key: "a", name: "a", sprite: "", events: [], lines: [.init(source: "Welcome to the shop! Would you like to buy something?", toPlayer: true)]),
                                    .init(key: "b", name: "b", sprite: "", events: [], lines: [.init(source: "Welcome to the shop! Would you like to buy something?", toPlayer: true),
                                                                                             .init(source: "Get lost, you little brat! You fool!", toPlayer: true)])], cues: cues)
            check(two.acts["Welcome to the shop! Would you like to buy something?"] == .keep && two.clashes == 1, "말투가 다른 두 사람이 같은 글을 말하면 그대로 둔다")
        } else {
            check(false, "말투 낱말 표(tone-en.json)를 읽는다")
        }
        check(JamTone.apply(.casual, source: "I'll help you.", to: "도와드리겠습니다.") == "도와주겠어.", "반말로 고친다")
        check(JamToneStore.fits(source: "en", target: "ko") && !JamToneStore.fits(source: "ja", target: "ko") && !JamToneStore.fits(source: "en", target: "ja"),
              "영어 → 한국어에서만 한다")

        NSLog("[Jam] selftest \(checks - fails)/\(checks) \(fails == 0 ? "OK" : "FAIL")")
    }

    /// 진짜 번역기로 한 번 돌려 본다. **통과·실패를 세지 않는다** — 기기·지역마다 다른 환경 정보이고,
    /// 시뮬레이터에서 Translation 이 되는지는 기기마다 다르다.
    /// 로그만 남긴다
    static func runLive() async {
        // 후보 목록을 **이 기기에 물어** 다시 만든다 (4.11). 실기기에서 몇 개가 되는지 여기서 찍힌다 —
        // 맥에서는 25개가 전부 `installed` 였지만 아이폰은 `supported`(받아야 함)가 섞일 수 있다
        let got = await JamLang.refresh()
        NSLog("[Jam] live 후보 \(got.detectable)개 · 번역 가능 \(got.translatable)개 — \(got.asked ? "기기에 물어서 만듦" : "**기기가 답하지 않아 기본값 유지**")")
        NSLog("[Jam] live 번역 가능 목록: \(JamLang.translatable.joined(separator: " "))")

        // 시뮬레이터에서는 **짧은 이름(`en`)도 프레임워크가 주는 이름(`en-Latn-IN`)도 모두 unsupported** 다.
        // 이름 모양 탓이 아니라 시뮬레이터에 번역 자료가 아예 없다 — 재서 가렸다

        // **25개 가운데 자료를 받아야 하는 것이 있는가.** 하나라도 `supported` 면
        // 첫 내려받기 흐름이 필요하다(8장 2번: `installedSource:` 로는 내려받기를 못 띄운다)
        var needDownload: [String] = [], unsupported: [String] = []
        for code in JamLang.translatable {
            switch await AppleNMT.status(from: code) {
            case .installed: break
            case .supported: needDownload.append(code)
            case .unsupported: unsupported.append(code)
            @unknown default: break
            }
        }
        NSLog("[Jam] live 자료: 바로 됨 \(JamLang.translatable.count - needDownload.count - unsupported.count)"
              + " · 받아야 함 \(needDownload.isEmpty ? "없음" : needDownload.joined(separator: " "))"
              + " · 안 됨 \(unsupported.isEmpty ? "없음" : unsupported.joined(separator: " "))")

        // **한 줄 몇 ms 인가** (맥은 947ms). 미리 번역 시간 계산의 바탕이다
        if case .installed = await AppleNMT.status(from: "en") {
            let lines = ["The party is full, you cannot store the Pokémon there.",
                         "Welcome to the traveling Gym of Sunshine Circus, young Trainer!",
                         "I have reason to believe that it came to be when X Species started coming.",
                         "Are you the one who helped Aster with his research on X Pokémon?",
                         "These are the secret rooms of the Cardinal's sanctuary, daddy and I only."]
            let nmt = AppleNMT(from: "en")
            let began = Date()
            var done = 0
            for l in lines where (try? await nmt.translate(l)) != nil { done += 1 }
            let each = Date().timeIntervalSince(began) / Double(max(1, done))
            NSLog("[Jam] live 속도: \(done)줄 · 한 줄 \(Int(each * 1000))ms (맥은 947ms)")
        }

        for code in ["en", "ja", "es", "zh-Hans"] {
            let s = await AppleNMT.status(from: code)
            let name: String
            switch s {
            case .installed: name = "installed (바로 쓸 수 있음)"
            case .supported: name = "supported (자료를 받아야 함)"
            case .unsupported: name = "unsupported (안 됨)"
            @unknown default: name = "모르는 값"
            }
            NSLog("[Jam] live \(code)→ko: \(name)")
        }

        // 대리 이름이 이 기기·이 언어에서 실제로 어떻게 나오는지. **짐작하면 조용히 틀린다**
        let forms = await JamCode.learn { try await AppleNMT(from: "en").translate($0) }
        NSLog("[Jam] live 배운 대리 이름 \(forms.count)개: \(forms.sorted { $0.key < $1.key }.map { "\($0.key)→\($0.value)" }.joined(separator: " "))")

        var d = JamDict()
        d.put(word: "Repels", .init(t: "Repels", kind: "도구", canon: true, by: .auto))
        d.put(word: "Poké Balls", .init(t: "몬스터볼", kind: "도구", canon: false, by: .user))
        let lines = ["Hmm. Let me see...Poké Balls, check...Repels,", "check...I only need medicine now!"]
        switch await JamMill.run(lines, dict: d, using: AppleNMT(from: "en")) {
        case .ok(let out):
            NSLog("[Jam] live 번역 OK")
            for l in out { NSLog("[Jam] live   \(l)") }
        case .unsure(let out, let why):
            NSLog("[Jam] live 번역 미심쩍음(\(why)) — 그래도 쓴다")
            for l in out { NSLog("[Jam] live   \(l)") }
        case .keepSource(let why):
            NSLog("[Jam] live 원문 유지 — \(why)")
        case .nothingToDo:
            NSLog("[Jam] live 번역할 것 없음")
        }
    }
}
#endif
