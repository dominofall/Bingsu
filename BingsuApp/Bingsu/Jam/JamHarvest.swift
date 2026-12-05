import Foundation

/// 게임 파일에서 **사람이 보는 글을 통째로 긁어온다** (docs/translate/PLAN.md 5.4).
///
/// 왜 필요한가 — 지금까지는 게임을 켜고 돌아다녀야만 글이 모였다. 처음 만나는 대사는 원문으로
/// 지나가고 다시 만나야 한국어가 된다. 사용자가 **"차라리 전체 번역"** 이라고 한 이유다(2026-12-01).
///
/// 게임을 켜지 않고 파일만 읽는다. 그래서 `JamMarshal` 이 먼저 있어야 했다 —
/// 대사는 전부 맵 파일 안 `RPG::EventCommand` 에 들어 있고, 그건 객체와 해시다.
enum JamHarvest {

    /// 긁어온 글과 **몇 번 나왔는가**. 빈도가 높은 것부터 번역하면 적은 양으로 화면이 먼저 한국어가 된다
    typealias Counts = [String: Int]

    /// **`name` 이 편집기에서만 쓰이는** 클래스. 이벤트 이름(`EV001`)·대열 이름은 화면에 안 나온다.
    /// 안 거르면 사전이 `EV001`·`EV002` 로 가득 찬다 — 자가 점검이 잡았다
    private static let editorOnlyName: Set<String> = [
        "RPG::Event", "RPG::CommonEvent", "RPG::Troop", "RPG::Map",
    ]

    /// 사람이 보는 글이 담기는 변수 이름. `note`(제작자 메모)·파일 이름은 뺀다
    private static let textIvars: Set<String> = [
        "name", "description", "message1", "message2", "message3", "message4",
        "nickname", "profile", "message", "text",
    ]

    /// 이벤트 명령에서 글을 꺼내는 규칙. **세대마다 다르다**
    private static func fromCommand(_ cmd: RubyValue, into out: inout Counts) {
        guard let code = cmd["code"]?.asInt, let params = cmd["parameters"]?.asArray else { return }
        switch code {
        case 101:
            // XP 는 `101` 자체가 대사이고 인자가 하나다.
            // VX·VXAce 는 `101` 이 얼굴 그림 정보(인자 4개)이고 글은 `401` 에 있다 — 그래서 **개수로 가른다**
            if params.count == 1, let s = params.first?.asString { add(s, &out) }
        case 401, 405, 408:
            // 401 이어지는 대사 · 405 흐르는 글 · 408 (일부 게임이 쓰는 덧글 표시)
            if let s = params.first?.asString { add(s, &out) }
        case 102:
            // 선택지: 인자 0번이 글 배열
            for v in params.first?.asArray ?? [] { if let s = v.asString { add(s, &out) } }
        case 402:
            // 선택지 가지 이름
            if params.count > 1, let s = params[1].asString { add(s, &out) }
        case 320, 324:
            // 이름·별명 바꾸기 — 화면에 그대로 나온다
            if params.count > 1, let s = params[1].asString { add(s, &out) }
        default:
            break
        }
    }

    /// 값을 걸어 다니며 글을 줍는다
    private static func walk(_ v: RubyValue, into out: inout Counts, depth: Int = 0) {
        guard depth < 64 else { return }
        switch v {
        case .array(let a):
            for x in a { walk(x, into: &out, depth: depth + 1) }
        case .hash(let pairs):
            for p in pairs { walk(p.value, into: &out, depth: depth + 1) }
        case .object(let name, let ivars):
            if name == "RPG::EventCommand" {
                fromCommand(v, into: &out)
                return   // 인자 안을 또 걸어 다니며 파일 이름까지 줍지 않는다
            }
            // 시스템 용어(`RPG::System::Words`·`Terms`)는 변수 전부가 화면에 나오는 말이다
            let allText = name.hasSuffix("::Words") || name.hasSuffix("::Terms")
            let hideName = editorOnlyName.contains(name)
            for (key, value) in ivars {
                if hideName, key == "name" { continue }
                if allText || textIvars.contains(key), let s = value.asString { add(s, &out) }
                else { walk(value, into: &out, depth: depth + 1) }
            }
        default:
            break
        }
    }

    /// 번역할 값어치가 있는 글만 센다
    private static func add(_ s: String, _ out: inout Counts) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2 else { return }                       // 한두 글자는 건드리지 않는다 (Ruby 쪽과 같은 규칙)
        guard t.rangeOfCharacter(from: .letters) != nil else { return }   // 숫자·기호만 있는 줄
        guard worthTranslating(t) else { return }                // 0단계 추리기
        out[s, default: 0] += 1
    }

    // MARK: - 0단계 · 추리기

    /// 번역기에 보낼 값이 있는 줄인가. **없는 줄에 1.2초를 내지 않는다.**
    ///
    /// 기기 로그(2026-12-02 Xenoverse eX)에서 자주 나오는 글 30개 중 13개가 이런 것이었다:
    /// `{1}  Lv.{2}  {3}` · `{1:02d}m {2:02d}s` · `[GLOBAL METADATA]` · `[Play user's cry]`.
    /// 서식 문자열과 Essentials PBS 구역 머리다 — 화면에 안 나오고 번역해도 그대로 돌아온다.
    ///
    /// **애매하면 남긴다.** 놓치는 것보다 한 번 더 내는 쪽이 싸다
    static func worthTranslating(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        // 통째로 대괄호 하나면 PBS 의 구역 머리다
        if t.hasPrefix("[") && t.hasSuffix("]") && !t.dropFirst().dropLast().contains("[") { return false }
        // 자리표가 없는 평범한 글은 그대로 통과시킨다 — "Hi" 같은 짧은 말도 살린다
        guard t.contains("{") || t.contains("[") || t.contains("<") else { return true }
        // 자리표를 지우고 **말이 될 만한 낱말**이 남는지 본다
        let bare = t.replacingOccurrences(of: "\\{[^}]*\\}|\\[[^\\]]*\\]|<[^>]*>",
                                          with: " ", options: .regularExpression)
        return bare.split { !$0.isLetter }.contains { $0.count >= 3 }
    }

    /// 자가 점검용: 읽어 둔 값 하나에서 바로 긁는다 (파일을 거치지 않는다)
    static func countsForTest(_ v: RubyValue) -> Counts {
        var out: Counts = [:]
        walk(v, into: &out)
        return out
    }

    // MARK: - RGSS

    /// 맵·공통 이벤트·데이터베이스·스크립트를 다 읽는다. **파일 하나가 깨져도 나머지는 긁는다**
    static func rgss(_ game: URL) -> Counts {
        var out: Counts = [:]
        // **Essentials 는 번역 파일의 열쇠를 그대로 읽는다** (docs/translate/patch-plan.md 3.2).
        // 게임이 실제로 찾는 글이 거기 있다 — 이벤트 대사는 여러 줄을 이어 붙인 덩어리로 찾는데,
        // 아래처럼 명령 하나를 한 줄로 주우면 절반 넘게 안 맞는다 (Xenoverse eX: 6,182개 중 2,836개만 맞음).
        // 스크립트 안 `_INTL` 글도 제작 도구가 이미 그 파일에 뽑아 두었다
        if let found = JamMessages.keys(game), !found.isEmpty {
            for (s, n) in found {
                add(s, &out)
                if out[s] != nil { out[s] = n }     // 몇 개 맵에 나오나 — 자주 나오는 글부터 번역한다
            }
            if !out.isEmpty { return out }
        }
        guard let data = dataFolder(game) else { return out }
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: data, includingPropertiesForKeys: nil)) ?? []
        for f in files {
            let ext = f.pathExtension.lowercased()
            guard ["rxdata", "rvdata", "rvdata2"].contains(ext) else { continue }
            let stem = f.deletingPathExtension().lastPathComponent
            if stem.lowercased().hasPrefix("scripts") {
                scripts(f, into: &out)
                continue
            }
            // 저장 파일·타일셋·애니메이션은 글이 없고 크기만 크다
            let skip = ["tilesets", "animations", "mapinfos", "areas"]
            if skip.contains(stem.lowercased()) { continue }
            guard let v = JamMarshal.read(contentsOf: f) else { continue }
            walk(v, into: &out)
        }
        return out
    }

    // MARK: - 구조에서 꺼내는 고유명사

    /// 데이터베이스가 이미 들고 있는 이름. **LLM 에게 물을 일이 아니다** —
    /// 게임 파일에 이름과 갈래가 구조로 들어 있다 (사용자 2026-12-02: "이미 이런 게임에는
    /// 고유명사 사전이 있지 않나?"). 공짜이고 정확하고 빠짐이 없다.
    ///
    /// 갈래는 **파일 이름이 아니라 객체 종류**로 가린다 — 게임마다 파일 이름을 바꿔도 맞는다
    static func nouns(_ game: URL) -> [String: String] {        // 낱말 → 갈래
        var out: [String: String] = [:]
        #if DEBUG
        var seen: [String: Int] = [:]
        #endif
        guard let data = dataFolder(game) else { return out }
        let files = (try? FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil)) ?? []
        for f in files {
            // Essentials 는 자체 자료를 `.dat` 로 둔다 — RPG Maker 확장자만 보면 통째로 놓친다
            guard ["rxdata", "rvdata", "rvdata2", "dat"].contains(f.pathExtension.lowercased()) else { continue }
            let stem = f.deletingPathExtension().lastPathComponent.lowercased()
            // 맵·스크립트·타일셋은 이름이 편집기용이거나 글이 없다
            if stem.hasPrefix("map") || stem.hasPrefix("scripts") { continue }
            if ["tilesets", "animations", "mapinfos", "areas", "troops", "commonevents"].contains(stem) { continue }
            guard let v = JamMarshal.read(contentsOf: f) else { continue }
            names(v, into: &out)
            #if DEBUG
            survey(v, into: &seen)
            #endif
        }
        #if DEBUG
        // **무엇이 들어 있는지 찍어 본다.** 짐작으로 갈래표를 쓰면 또 1개가 나온다
        let top = seen.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(14)
        if !top.isEmpty {
            NSLog("[Jam] 자료에 든 객체: " + top.map { "\($0.key)×\($0.value)" }.joined(separator: " "))
        }
        #endif
        // RGSS 자료가 없으면 MV·MZ 다. 같은 데이터베이스가 JSON 으로 들어 있다
        if out.isEmpty { webNouns(data, into: &out) }
        return out
    }

    /// MV·MZ 는 JSON 이라 객체 종류가 없다 — **파일 이름이 갈래를 알려 준다**.
    /// `Actors.json`·`Skills.json`… 은 편집기가 만드는 이름이라 게임마다 같다
    static func nounKind(forFile stem: String) -> String? {
        switch stem.lowercased() {
        case "actors": return "인물"
        case "classes": return "직업"
        case "skills": return "기술"
        case "items", "weapons", "armors": return "도구"
        case "states": return "상태"
        case "enemies": return "적"
        default: return nil
        }
    }

    private static func webNouns(_ data: URL, into out: inout [String: String]) {
        let files = (try? FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension.lowercased() == "json" {
            guard let kind = nounKind(forFile: f.deletingPathExtension().lastPathComponent) else { continue }
            guard let d = try? Data(contentsOf: f),
                  let arr = try? JSONSerialization.jsonObject(with: d) as? [Any] else { continue }
            // 첫 칸은 `null` 이다 (MV·MZ 는 1번부터 쓴다)
            for x in arr {
                guard let o = x as? [String: Any], let n = o["name"] as? String else { continue }
                let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.count >= 2, worthTranslating(t) { out[t] = kind }
            }
        }
    }

    #if DEBUG
    /// 이름 같은 칸을 가진 객체 종류를 센다 (갈래표를 짐작하지 않으려고)
    private static func survey(_ v: RubyValue, into out: inout [String: Int], depth: Int = 0) {
        guard depth < 32 else { return }
        switch v {
        case .array(let a): for x in a { survey(x, into: &out, depth: depth + 1) }
        case .hash(let pairs): for p in pairs { survey(p.value, into: &out, depth: depth + 1) }
        case .object(let cls, let ivars):
            for key in ["name", "real_name"] where ivars[key]?.asString?.isEmpty == false {
                out["\(cls).\(key)", default: 0] += 1
            }
            for (_, value) in ivars { survey(value, into: &out, depth: depth + 1) }
        default: break
        }
    }
    #endif

    /// 객체 종류 → 갈래. 모르는 종류는 꺼내지 않는다 — 편집기용 이름(`RPG::Tileset` 등)을
    /// 주우면 사전이 더러워진다.
    ///
    /// **Essentials 는 `name` 이 아니라 `real_name` 을 쓴다** — 번역 대상을 그렇게 표시한다.
    /// 그걸 몰라서 처음엔 1개밖에 못 꺼냈다. 기기에서 종류를 세어 보고 맞췄다
    /// (2026-12-02 Xenoverse eX: Species 1602 · Move 934 · Item 879 · Ability 356 ·
    /// Trainer 199 · TrainerType 139 · Type 20 · TownMap 3).
    ///
    /// 업적·기록·리본은 이름이 아니라 문장에 가까워 넣지 않는다
    private static let nounKinds: [String: String] = [
        // Essentials (`GameData::*`, `real_name`)
        "GameData::Species": "포켓몬", "GameData::Move": "기술", "GameData::Item": "도구",
        "GameData::Ability": "특성", "GameData::Trainer": "인물", "GameData::TrainerType": "인물",
        "GameData::Type": "타입", "GameData::TownMap": "지명",
        // 순정 RPG Maker (`RPG::*`, `name`)
        "RPG::Actor": "인물", "RPG::Class": "직업", "RPG::Skill": "기술",
        "RPG::Item": "도구", "RPG::Weapon": "도구", "RPG::Armor": "도구",
        "RPG::State": "상태", "RPG::Enemy": "적",
    ]

    private static func names(_ v: RubyValue, into out: inout [String: String], depth: Int = 0) {
        guard depth < 32 else { return }
        switch v {
        case .array(let a):
            for x in a { names(x, into: &out, depth: depth + 1) }
        case .hash(let pairs):
            for p in pairs { names(p.value, into: &out, depth: depth + 1) }
        case .object(let cls, let ivars):
            if let kind = nounKinds[cls],
               let s = (ivars["real_name"] ?? ivars["name"])?.asString {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.count >= 2, worthTranslating(t) { out[t] = kind }
            }
            for (_, value) in ivars { names(value, into: &out, depth: depth + 1) }
        default:
            break
        }
    }

    /// Essentials 는 메뉴·전투 글을 **스크립트 안 `_INTL("...")`** 로 들고 있다.
    /// 맵만 긁으면 그게 통째로 빠진다
    private static func scripts(_ url: URL, into out: inout Counts) {
        guard let data = try? Data(contentsOf: url),
              let list = RubyScriptScan.decodeScripts(data) else { return }
        for (_, code) in list {
            for s in intlStrings(code) { add(s, &out) }
        }
    }

    /// `_INTL("...")` · `_ISPRINTF("...")` 의 첫 인자만 꺼낸다. 이어붙인 식은 건너뛴다
    static func intlStrings(_ code: String) -> [String] {
        var out: [String] = []
        let chars = Array(code)
        var i = 0
        let marks = ["_INTL(\"", "_ISPRINTF(\"", "_MAPINTL(\""]
        while i < chars.count {
            var hit: Int? = nil
            for m in marks {
                let n = m.count
                if i + n <= chars.count, String(chars[i..<(i + n)]) == m { hit = n; break }
            }
            guard let n = hit else { i += 1; continue }
            var j = i + n
            var s = ""
            var esc = false
            while j < chars.count {
                let c = chars[j]
                if esc {
                    switch c {
                    case "n": s.append("\n")
                    case "t": s.append("\t")
                    default: s.append(c)
                    }
                    esc = false
                } else if c == "\\" {
                    esc = true
                } else if c == "\"" {
                    break
                } else {
                    s.append(c)
                }
                j += 1
            }
            if !s.isEmpty { out.append(s) }
            i = j + 1
        }
        return out
    }

    private static func dataFolder(_ game: URL) -> URL? {
        let fm = FileManager.default
        for name in ["Data", "data"] {
            let u = game.appendingPathComponent(name, isDirectory: true)
            var dir: ObjCBool = false
            if fm.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue { return u }
        }
        return nil
    }

    // MARK: - 웹 (MV·MZ)

    /// MV·MZ 는 `data/*.json` 이라 그냥 읽는다
    static func web(_ game: URL) -> Counts {
        var out: Counts = [:]
        guard let data = dataFolder(game) else { return out }
        let files = (try? FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension.lowercased() == "json" {
            guard let d = try? Data(contentsOf: f),
                  let any = try? JSONSerialization.jsonObject(with: d) else { continue }
            json(any, into: &out)
        }
        return out
    }

    private static func json(_ any: Any, into out: inout Counts, depth: Int = 0) {
        guard depth < 64 else { return }
        if let arr = any as? [Any] {
            // 이벤트 명령은 {"code": 401, "parameters": [...]} 꼴이다
            for x in arr { json(x, into: &out, depth: depth + 1) }
        } else if let obj = any as? [String: Any] {
            if let code = obj["code"] as? Int, let params = obj["parameters"] as? [Any] {
                switch code {
                case 401, 405, 408:
                    if let s = params.first as? String { add(s, &out) }
                case 102:
                    for v in (params.first as? [Any]) ?? [] { if let s = v as? String { add(s, &out) } }
                case 402, 320, 324:
                    if params.count > 1, let s = params[1] as? String { add(s, &out) }
                default:
                    break
                }
                return
            }
            for (key, value) in obj {
                if textIvars.contains(key), let s = value as? String { add(s, &out) }
                else { json(value, into: &out, depth: depth + 1) }
            }
        }
    }
}
