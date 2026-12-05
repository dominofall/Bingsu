import Foundation

/// **누가 누구에게 말하는가**를 게임 파일에서 읽어 줄마다 말투를 정한다 (docs/translate/style-vector-plan.md 범위 3).
///
/// 번역기는 줄마다 말투를 따로 고른다 — 같은 사람이 "합니다" 와 "해" 를 오간다. 여기서는
///
/// 1. 맵 파일에서 **말하는 사람**을 묶고 (대사 앞 스크립트 명령의 초상화 이름)
/// 2. 줄마다 **듣는 사람이 주인공인지** 가르고
/// 3. 그 사람의 영어 대사에 든 **낱말**로 종류를 정한다 (점원 · 격식 · 가족 · 손윗사람 · 또래 · 적대 · 모름)
/// 4. 종류에 맞춰 줄마다 **무엇을 할지** 적어 둔다 → `JamKorean` 이 번역된 한국어의 문장 끝을 고친다
///
/// LLM 은 쓰지 않는다. 기기 LLM 은 이 일에서 한쪽으로 쏠리고 거부가 많았다 (실험 3 · 4, lab/2026-12-03-llm/README.md).
/// **표가 모르면 반말이다** (사용자 결정 2026-12-04) — 모르는 화자는 대사가 적어 지장이 작다.
///
/// 사전(번역 결과)은 건드리지 않는다. 게임에 번역 파일을 끼울 때 그 자리에서 고친다 —
/// 규칙을 고치면 다시 번역하지 않아도 바로 달라지고, 꺼도 원래 번역이 남아 있다.
///
/// ## 아직 이 게임들만
///
/// 화자를 꺼내는 명령은 **Xenoverse eX 에서 본 것**이다 (`fbNewMugshot` · `Rf.set_speaker` …).
/// 다른 게임은 다른 이름을 쓴다 — 그런 게임에서는 화자를 못 찾고, 못 찾으면 아무것도 바꾸지 않는다.
///
/// 실험 코드(`docs/translate/lab/2026-12-03-llm/extract.rb` · `score2.py` · `restyle.py`)를 그대로 옮긴 것이다.
enum JamTone {

    // MARK: - 낱말 표

    /// 영어 대사의 표면 단서 표. `Resources/Translate/tone-en.json`
    struct Table: Decodable {
        struct Group: Decodable {
            var name: String
            var pts: Double
            var words: [String]
            var kind: String?
            /// 얕잡거나 적대하는 말. 하나라도 걸리면 `soft` 갈래는 세지 않는다 — 악당과 노인은 격식 있는 영어로 반말을 한다
            var down: Bool?
            var soft: Bool?
        }
        struct Uncontracted: Decodable {
            var pts: Double
            var least: Int
            var full: String
            var short: String
        }
        var threshold: Double
        var groups: [Group]
        var sprites: [Group]
        var uncontracted: Uncontracted
    }

    /// 읽어서 정규식까지 만들어 둔 표
    final class Cues {
        let table: Table
        let groups: [NSRegularExpression]
        let sprites: [NSRegularExpression]
        let full: NSRegularExpression
        let short: NSRegularExpression

        init?(_ data: Data) {
            guard let t = try? JSONDecoder().decode(Table.self, from: data) else { return nil }
            table = t
            var gs: [NSRegularExpression] = [], ss: [NSRegularExpression] = []
            for g in t.groups {
                guard let r = try? NSRegularExpression(pattern: "(?<![\\w'])(?:" + g.words.joined(separator: "|") + ")(?![\\w])",
                                                       options: [.caseInsensitive]) else { return nil }
                gs.append(r)
            }
            for g in t.sprites {
                guard let r = try? NSRegularExpression(pattern: g.words.joined(separator: "|"), options: [.caseInsensitive]) else { return nil }
                ss.append(r)
            }
            guard let f = try? NSRegularExpression(pattern: t.uncontracted.full, options: [.caseInsensitive]),
                  let s = try? NSRegularExpression(pattern: t.uncontracted.short, options: [.caseInsensitive]) else { return nil }
            groups = gs; sprites = ss; full = f; short = s
        }
    }

    // MARK: - 화자의 종류

    enum Verdict: String { case casual, polite, unknown, notAPerson }

    struct Judged {
        var verdict: Verdict
        /// 점원 · 격식 · 가족 · 손윗사람 · 또래 · 적대 · 모름
        var kind: String
        var score: Double
    }

    private static func rx(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: p, options: o)
    }
    private static func count(_ r: NSRegularExpression, _ s: String) -> Int {
        r.numberOfMatches(in: s, range: NSRange(s.startIndex..., in: s))
    }
    private static func found(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
    private static func strip(_ r: NSRegularExpression, _ s: String, _ t: String = "") -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }

    /// 줄 전체가 기울임 — 속마음 · 지문이다 (앞에 제어 기호가 붙어 있어도)
    private static let italicLine = rx("^\\s*(\\\\[A-Za-z]+(\\[[^\\]]*\\])?\\s*)*<i>.*</i>\\s*$", [.dotMatchesLineSeparators])
    /// 제어 기호와 태그
    private static let codes = rx("\\\\[A-Za-z]+(\\[[^\\]]*\\])?|</?[a-zA-Z][^>]*>")
    /// Raaah · Shyy · Bzzt 같은 울음소리
    private static let cry = rx("^[\\W\\d]*(\\w)\\1*(\\w)?\\2{1,}\\w{0,3}[\\W\\d]*$")

    /// 한 사람의 영어 대사로 말투와 종류를 가른다.
    /// - `sprite`: 초상화 그림 이름. 그림만으로는 판정이 나지 않게 점수가 낮다
    static func judge(_ lines: [String], sprite: String, cues: Cues) -> Judged {
        let t = cues.table
        let spoken = lines.filter { !found(italicLine, $0) }.map { strip(codes, $0) }
        let words = spoken.filter { !found(cry, $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if spoken.isEmpty || spoken.count * 2 <= lines.count || words.count * 2 < spoken.count {
            return Judged(verdict: .notAPerson, kind: "모름", score: 0)
        }
        let text = words.joined(separator: "\n")
        // 갈래마다 몇 번 나왔나. 점수에는 세 번까지만 넣는다
        var hits: [(Int, Int)] = []          // (갈래 번호, 횟수)
        var raw: [String: Int] = [:]
        for (i, g) in t.groups.enumerated() {
            let n = count(cues.groups[i], text)
            if let k = g.kind { raw[k, default: 0] += n }
            if n > 0 { hits.append((i, min(n, 3))) }
        }
        let down = hits.contains { t.groups[$0.0].down == true }
        var total = 0.0
        for (i, n) in hits {
            let g = t.groups[i]
            if down, g.soft == true { continue }
            total += g.pts * Double(n)
        }
        let full = count(cues.full, text), short = count(cues.short, text)
        if !down, full >= t.uncontracted.least, full > short { total += t.uncontracted.pts }
        for (i, g) in t.sprites.enumerated() where found(cues.sprites[i], sprite) { total += g.pts }

        let verdict: Verdict = total >= t.threshold ? .polite : total <= -t.threshold ? .casual : .unknown
        // 종류: 대사가 많은 인물은 낱말 하나로 종류가 갈리지 않게, 나온 횟수가 대사 수에 견줘 충분할 때만 붙인다.
        // 반말 쪽은 적대 > 가족 > 손윗사람 차례로 보고, 어느 것도 아니면 또래
        let n = words.count
        func enough(_ k: String, _ share: Double) -> Bool {
            let c = raw[k] ?? 0
            return c >= (n <= 6 ? 1 : 2) && Double(c) >= share * Double(n)
        }
        var kind = "모름"
        switch verdict {
        case .polite:
            // 점수가 아니라 나온 횟수로 견준다 (접객 말 한 번 + 격식 낱말 네 번인 귀족이 점원이 되던 것)
            kind = (raw["점원"] ?? 0) > 0 && (raw["점원"] ?? 0) >= (raw["격식"] ?? 0) ? "점원" : "격식"
        case .casual:
            kind = enough("적대", 0.05) ? "적대" : enough("가족", 0.05) ? "가족" : enough("손윗사람", 0.03) ? "손윗사람" : "또래"
        default:
            break
        }
        return Judged(verdict: verdict, kind: kind, score: total)
    }

    // MARK: - 나레이션

    /// 줄 전체가 기울임인가 — 지문 · 속마음 · 팻말이다. 화자의 말투가 아니라 한다체로 적는다
    static func isAside(_ source: String) -> Bool { found(italicLine, source) }

    private static let firstPerson = rx("\\b(I|I'm|I'll|I've|I'd|me|my|we|we're|our)\\b")

    /// 번역 파일의 한 칸(이벤트 글이 아닌 것)이 **화자 없는 글**인가 — 시스템 알림 · 도감 · 기술과 도구 설명.
    /// 칸 번호는 Essentials 판마다 달라 내용으로 가린다: 누가 하는 말이면 "나" 가 나온다.
    /// Xenoverse eX 에서 재 보니 말하는 칸(전화 · 트레이너 대사 · 일기)은 42~62%, 나머지는 전부 3% 아래였다 (2026-12-04)
    static func isNarration(_ keys: [String]) -> Bool {
        guard !keys.isEmpty else { return false }
        let mine = keys.reduce(0) { $0 + (found(firstPerson, $1) ? 1 : 0) }
        return Double(mine) < 0.2 * Double(keys.count)
    }

    /// 번역 쪽에서 보이는 "말하는 사람" — 저는 · 제가 · 네, · 아니요,
    private static let selfWords = rx("(^|[\\s\"“<>(])(저는|제가|저도|저를|저의|저희|제|네,|아니요,|아뇨,)(\\s|$)")

    /// 화자 없는 글 한 줄을 한다체로. 누가 하는 말로 보이면(원문에 "나", 번역에 "저는") 그대로 둔다
    static func narrate(source: String, _ t: String) -> String {
        guard !found(firstPerson, source), !found(selfWords, t) else { return t }
        return JamKorean.toPlain(t).text
    }

    // MARK: - 말하는 사람 묶기

    /// 초상화 명령이 알려 준 화자 (이름, 그림)
    private struct Who: Equatable {
        var name: String
        var sprite: String
    }

    private static let player = "\u{1}PLAYER"

    struct Line {
        var source: String
        /// 듣는 사람이 주인공인가
        var toPlayer: Bool
    }

    struct Speaker {
        var key: String
        var name: String
        var sprite: String
        /// "맵:이벤트"
        var events: [String]
        var lines: [Line]
    }

    private static let speakCall = rx("\\b(fbNewDoubleMugshot|fbNewMugshot|fbPlayerMugshot|fbRivalMugshot|fbStarterMugshot|fbSwitch|fbDispose|Rf\\.set_speaker|Rf\\.new_portrait|Rf\\.close_portrait|Rf\\.clear_speaker)\\b\\s*(?:\\(([^)]*)\\))?")

    /// 스크립트 한 덩어리(355 + 뒤따르는 655)를 읽어 **지금 말하는 사람**을 바꾼다.
    ///
    ///     fbNewMugshot(이름, 그림[, 표정])        한 사람이 말한다. 이름 자리의 $player.name 은 주인공
    ///     fbNewDoubleMugshot(이름1, 그림1, 표정1, 이름2, 그림2, 표정2) + fbSwitch(0|1)   둘이 번갈아 말한다
    ///     fbPlayerMugshot / fbRivalMugshot / fbStarterMugshot   주인공 · 라이벌 · 첫 포켓몬
    ///     Rf.set_speaker(이름) · Rf.new_portrait(그림)
    ///     fbDispose · Rf.close_portrait · Rf.clear_speaker     초상화를 내린다 (그 뒤는 화자 모름)
    private static func speak(_ script: String, _ who: inout Who?, _ pair: inout [Who]?) {
        let ns = script as NSString
        for m in speakCall.matches(in: script, range: NSRange(location: 0, length: ns.length)) {
            let fn = ns.substring(with: m.range(at: 1))
            let rawArgs = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
            let a = rawArgs.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            func arg(_ i: Int) -> String { i < a.count ? a[i] : "" }
            /// 따옴표 안의 글. `$player…` 는 주인공. 그 밖(변수 · 식)은 모른다
            func str(_ x: String) -> String? {
                if x.count >= 2, x.hasPrefix("\""), x.hasSuffix("\"") { return String(x.dropFirst().dropLast()) }
                return x.contains("$player") ? player : nil
            }
            switch fn {
            case "fbNewMugshot":
                pair = nil
                who = Who(name: str(arg(0)) ?? "?", sprite: str(arg(1)) ?? "")
            case "fbNewDoubleMugshot":
                let two = [Who(name: str(arg(0)) ?? "?", sprite: str(arg(1)) ?? ""),
                           Who(name: str(arg(3)) ?? "?", sprite: str(arg(4)) ?? "")]
                pair = two
                who = two[0]
            case "fbSwitch":
                let i = Int(arg(0).prefix { $0.isNumber }) ?? 0
                if let p = pair, i < p.count { who = p[i] }
            case "fbPlayerMugshot": pair = nil; who = Who(name: player, sprite: "")
            case "fbRivalMugshot": pair = nil; who = Who(name: "\u{1}RIVAL", sprite: "")
            case "fbStarterMugshot": pair = nil; who = Who(name: "\u{1}STARTER", sprite: "")
            case "Rf.set_speaker":
                pair = nil
                who = Who(name: str(arg(0)) ?? "?", sprite: who?.sprite ?? "")
            case "Rf.new_portrait":
                who = Who(name: who?.name ?? "?", sprite: str(arg(0)) ?? "")
            case "fbDispose", "Rf.close_portrait", "Rf.clear_speaker":
                pair = nil; who = nil
            default: break
            }
        }
    }

    private struct Said {
        var text: String
        var who: Who?
        /// 둘이 뜨는 초상화의 상대
        var other: Who?
    }

    /// 이벤트 한 쪽의 명령 목록에서 대사를 **게임이 화면에 띄우는 단위로** 이어 붙이고(101 + 뒤따르는 401),
    /// 줄마다 그때 말하던 사람을 붙인다
    private static func messages(_ list: [RubyValue]) -> [Said] {
        var out: [Said] = []
        var cur: String?
        var at: Who?, other: Who?
        var who: Who?, pair: [Who]?
        var script: String?
        func flush() { if let c = cur { out.append(Said(text: c, who: at, other: other)) }; cur = nil }
        func run() { if let s = script { speak(s, &who, &pair) }; script = nil }
        for c in list {
            guard let code = c["code"]?.asInt else { run(); flush(); continue }
            let p0 = c["parameters"]?.asArray?.first?.asString
            if code == 655, script != nil { script! += "\n" + (p0 ?? ""); continue }
            run()
            if code == 355 {
                flush(); script = p0 ?? ""
            } else if code == 101, let t = p0 {
                flush()
                cur = t; at = who
                other = pair?.first { $0 != who }
            } else if code == 401, cur != nil, let t = p0 {
                if !t.isEmpty, cur!.last != " " { cur! += " " }
                cur! += t
            } else {
                flush()
            }
        }
        run(); flush()
        return out
    }

    private static let leadSpace = rx("^[ \\t\\r\\n\\f\\x0B]+", [.anchorsMatchLines])
    private static let trailSpace = rx("[ \\t\\r\\n\\f\\x0B]+$", [.anchorsMatchLines])
    private static let manySpace = rx("[ \\t\\r\\n\\f\\x0B]{2,}")

    /// 게임이 번역을 찾을 때 열쇠를 다듬는 규칙 (Essentials 의 `Translation.stringToKey`)
    static func key(_ s: String) -> String {
        strip(manySpace, strip(trailSpace, strip(leadSpace, s)), " ")
    }

    private static let wholeItalic = rx("\\A<i>.*</i>\\z", [.dotMatchesLineSeparators])
    private static let playerName = rx("\\\\PN\\b", [.caseInsensitive])
    private static let threeLetters = rx("[a-z]{3}")
    /// 이름 있는 인물의 그림과 포켓몬 그림. 이런 그림은 이름만으로 묶는다 — 한 사람이 여러 이벤트에 나온다
    private static let ownSprite = rx("\\A(?:people|pokemon)/", [.caseInsensitive])
    /// 여러 사람이 함께 쓰는 이름. 그림으로 가른다
    private static let sharedName = rx("\\A(?:\\?+|Girl|Boy|Man|Woman|Guy|Lady|Kid|Old .*|.*Grunt.*)\\z", [.caseInsensitive, .dotMatchesLineSeparators])
    private static let mapFile = rx("^Map(\\d+)\\.rxdata$", [.caseInsensitive])

    private static func label(_ w: Who) -> String {
        switch w.name {
        case player: return "(주인공)"
        case "\u{1}RIVAL": return "(라이벌)"
        case "\u{1}STARTER": return "(첫 포켓몬)"
        default: return w.name
        }
    }

    /// 자료 폴더의 맵 파일에서 **초상화로 화자를 아는** 사람과 그 대사를 꺼낸다.
    /// - `include`: 이 열쇠를 셀 것인가. 실험과 맞춰 볼 때만 쓴다 (실험은 번역이 있는 줄만 봤다)
    static func speakers(inDataFolder data: URL, include: ((String) -> Bool)? = nil) -> [Speaker] {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: data.path)) ?? []).filter { found(mapFile, $0) }.sorted()
        var order: [String] = []
        var people: [String: Speaker] = [:]

        for file in names {
            guard let map = JamMarshal.read(contentsOf: data.appendingPathComponent(file)),
                  case .hash(let events)? = map["events"] else { continue }
            let id = Int(file.dropFirst(3).prefix { $0.isNumber }) ?? 0
            for ev in events {
                guard let eid = ev.key.asInt else { continue }
                for page in ev.value["pages"]?.asArray ?? [] {
                    let msgs = messages(page["list"]?.asArray ?? [])
                    guard msgs.contains(where: { $0.who != nil }) else { continue }

                    // 듣는 사람을 줄마다 가른다 (코드만으로). 차례대로:
                    //   대사에 주인공 이름 기호(\PN)가 있다 → 주인공 · 둘이 뜨는 초상화 → 그 상대 ·
                    //   이 쪽에 말하는 인물이 하나뿐이다 → 주인공 · 앞뒤 줄을 다른 인물이 말한다 → 그 인물 · 그래도 모르면 모름
                    let said = msgs.filter { $0.who != nil && !found(wholeItalic, $0.text) }
                    var npcs: [String] = []
                    for s in said { if let n = s.who?.name, n != player, !npcs.contains(n) { npcs.append(n) } }
                    var toPlayer: [String: Bool] = [:]
                    for (i, s) in said.enumerated() {
                        guard let sp = s.who else { continue }
                        var near: [Who] = []
                        if i > 0, let w = said[i - 1].who { near.append(w) }
                        if i + 1 < said.count, let w = said[i + 1].who { near.append(w) }
                        near = near.filter { $0.name != sp.name }
                        let yes: Bool
                        if found(playerName, s.text) { yes = true }
                        else if let o = s.other { yes = o.name == player }
                        else if sp.name == player { yes = false }
                        else if npcs.count <= 1 { yes = true }
                        else { yes = !near.isEmpty && near.allSatisfy { $0.name == player } }
                        toPlayer[s.text] = yes
                    }

                    for s in msgs {
                        guard let sp = s.who else { continue }
                        let k = key(s.text)
                        if let include, !include(k) { continue }
                        guard found(threeLetters, k), !k.contains("[old]"), !found(wholeItalic, k) else { continue }
                        let nm = label(sp), spr = sp.sprite
                        // 일반 트레이너 그림(trainer/…)은 **이름이 같아도 다른 사람**일 수 있어 그림까지 본다
                        // (Arthur 가 청소부 · 아이 · 기사 셋이었다). 한 이벤트 안에서 그림을 바꾼 것은 아래에서 다시 합친다
                        let own = (spr.isEmpty || found(ownSprite, spr)) && !found(sharedName, nm)
                        let pk = "화자:" + nm + (own || sp.name.hasPrefix("\u{1}") ? "" : "|" + spr.lowercased())
                        var w = people[pk] ?? Speaker(key: pk, name: nm, sprite: "", events: [], lines: [])
                        if people[pk] == nil { order.append(pk) }
                        if w.sprite.isEmpty { w.sprite = spr }
                        let evKey = "\(id):\(eid)"
                        if !w.events.contains(evKey) { w.events.append(evKey) }
                        if !w.lines.contains(where: { $0.source == k }) {
                            w.lines.append(Line(source: k, toPlayer: toPlayer[s.text] ?? false))
                        }
                        people[pk] = w
                    }
                }
            }
        }

        // 이름이 같고 그림만 다른 화자가 **같은 이벤트에 함께** 나오면 한 사람이 옷 · 표정을 바꾼 것으로 보고 합친다
        var byName: [String: [String]] = [:]
        for k in order { if let w = people[k] { byName[w.name, default: []].append(k) } }
        for (_, group) in byName where group.count > 1 {
            var ks = group
            merging: while true {
                for i in 0..<ks.count {
                    for j in (i + 1)..<ks.count {
                        guard let a = people[ks[i]], let b = people[ks[j]],
                              a.events.contains(where: { b.events.contains($0) }) else { continue }
                        var m = a
                        for e in b.events where !m.events.contains(e) { m.events.append(e) }
                        for l in b.lines where !m.lines.contains(where: { $0.source == l.source }) { m.lines.append(l) }
                        people[ks[i]] = m
                        people[ks[j]] = nil
                        ks.remove(at: j)
                        continue merging
                    }
                }
                break
            }
        }
        return order.compactMap { people[$0] }
    }

    // MARK: - 줄마다 무엇을 할지

    /// 번역된 줄에 할 일
    enum Act: Int, Codable {
        /// 그대로 둔다 (같은 글을 말투가 다른 두 사람이 말할 때도)
        case keep = 0
        /// 원문에 경칭이 있다 — 말투는 두고 경칭 번역만 맞춘다
        case honor
        case casual
        /// 반말 + 가족이 부르는 말
        case family
        /// 해요체 (점원)
        case polite
        /// 합쇼체는 두고 섞인 반말만 해요체로 (격식)
        case formal
    }

    struct Plan {
        /// 번역 열쇠(원문) → 할 일
        var acts: [String: Act] = [:]
        var speakers = 0
        /// 종류마다 몇 명
        var kinds: [String: Int] = [:]
        /// 같은 글을 말투가 다른 사람들이 말해 그대로 두는 줄
        var clashes = 0
    }

    /// 화자의 종류와 줄에서 할 일을 정한다
    static func act(kind: String, line: Line) -> Act {
        if JamKorean.honorificLine(line.source) { return .honor }      // 병사가 대장에게 한 Sir! — 화자의 기본 말투로 바꾸지 않는다
        switch kind {
        case "점원": return .polite
        // 격식 화자도 동료끼리는 반말을 한다 (병사들의 "젠장, 선장이…") — 주인공에게 하는 줄만
        case "격식": return line.toPlayer ? .formal : .keep
        // 다른 인물에게 한 honey(여보)는 건드리지 않는다
        case "가족": return line.toPlayer ? .family : .casual
        default: return .casual                                        // 손윗사람 · 또래 · 적대 · 모름
        }
    }

    static func plan(_ speakers: [Speaker], cues: Cues) -> Plan {
        var p = Plan()
        for w in speakers {
            let j = judge(w.lines.map(\.source), sprite: w.sprite, cues: cues)
            guard j.verdict != .notAPerson else { continue }
            p.speakers += 1
            p.kinds[j.kind, default: 0] += 1
            for l in w.lines {
                let a = act(kind: j.kind, line: l)
                if let had = p.acts[l.source], had != a {
                    if had != .keep { p.clashes += 1 }
                    p.acts[l.source] = .keep
                } else {
                    p.acts[l.source] = a
                }
            }
        }
        return p
    }

    /// 번역된 한 줄을 고친다
    static func apply(_ act: Act, source: String, to text: String) -> String {
        switch act {
        case .keep: return text
        case .honor: return JamKorean.honorificTerms(text, source: source)
        case .casual: return JamKorean.toCasual(text).text
        case .family: return JamKorean.familyAddress(JamKorean.toCasual(text).text, source: source)
        case .polite: return JamKorean.toPolite(text).text
        case .formal: return JamKorean.toFormal(text).text
        }
    }
}
