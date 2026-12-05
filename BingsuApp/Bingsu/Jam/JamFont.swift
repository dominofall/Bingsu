import Foundation
import CoreText

/// 번역한 글이 **화면에 보이게** 글꼴을 돌린다 (docs/translate/PLAN.md 5.5).
///
/// 번역이 맞아도 게임 글꼴에 그 글자가 없으면 네모(두부)가 나온다. 실제로 겪었다 —
/// 어떤 게임은 Galmuri11 에서 영문만 남겨 12KB 로 줄여 넣는다.
///
/// ## 엔진이 주는 것과 주지 않는 것 (mkxp-z `src/display/font.cpp`, 재서 확인)
///
/// | | |
/// |---|---|
/// | `fontSub` 형식 | `"from>to"` 문자열 배열. 읽을 때 **전부 소문자로** 바뀐다(`config.cpp:415`) |
/// | 가족 이름 | SFNT 가족 이름을 소문자로 한 것이 키다(`font.cpp:229`) |
/// | 겹치면 | `BoostHash.insert` 가 `p[key] = value` 라 **뒤에 넣은 것이 이긴다** |
/// | 못 찾으면 | 조용히 `liberation.ttf`(한글·한자 0자)로 간다(`font.cpp:558`) |
/// | **글자별 폴백** | **없다.** 돌린 글꼴에 글자가 없으면 그냥 두부 |
///
/// 글자별 폴백이 없다는 것이 설계를 정한다 — **한 게임에 글꼴 한 벌**이고,
/// 그래서 "도착 언어 글자가 있는 글꼴"로 돌리는 수밖에 없다.
///
/// ## 왜 이름 표가 필요한가
///
/// 엔진은 윈도 글꼴 이름 22개를 **기본값으로 `liberation` 에 묶어 둔다**(`font.cpp:134`).
/// 한글이 0자인 글꼴이다. 즉 Arial 을 쓰는 게임은 지금 구조로는 한글이 절대 안 나오고,
/// 게임이 지정한 이름 하나만 돌려서는 모자란다. 우리 항목을 **뒤에** 붙여 그 기본값을 덮는다.
enum JamFont {

    /// 돌려 보낼 글꼴. 엔진이 이미 들고 다니는 것이라 **앱에 더 넣는 것이 없다**.
    /// 11개 도착 언어가 실제로 쓰는 글자를 전부 덮는다(측정: 한글 음절 11,172 전부,
    /// 라틴 확장 192, 키릴 64, 한자 20,932, `、。「」¡¿` 전부)
    static let fallback = "wenquanyi micro hei"

    /// 엔진이 `liberation` 으로 강제 치환하는 이름들(`font.cpp:134~157`).
    /// 라틴만 있는 글꼴이라 한국어·일본어·중국어·러시아어에서는 전부 돌려야 한다
    static let windowsNames = [
        "tahoma", "verdana", "arial", "arial black", "arial narrow",
        "times new roman", "times", "courier new", "courier",
        "ms sans serif", "ms serif", "microsoft sans serif",
        "segoe ui", "calibri", "cambria", "consolas", "georgia",
        "impact", "lucida console", "lucida sans unicode",
        "palatino linotype", "trebuchet ms",
    ]

    /// 게임이 자주 적는, 기기에 없는 글꼴 이름. 엔진 기본표에 없어서 조용히 `liberation` 으로 간다.
    /// RPG Maker 기본값(XP `MS PGothic`·VX `ＭＳ Ｐゴシック`·Ace `VL Gothic`)이 여기 들어 있다
    static let localNames = [
        "ms pgothic", "ms gothic", "ms mincho", "ms pmincho",
        "ｍｓ ｐゴシック", "ｍｓ ゴシック", "ｍｓ 明朝", "ｍｓ ｐ明朝",
        "meiryo", "meiryo ui", "yu gothic", "yu mincho", "hiragino kaku gothic pro",
        "vl gothic", "ipagothic", "ipamincho", "sazanami gothic",
        "simsun", "simhei", "nsimsun", "fangsong", "kaiti", "microsoft yahei", "microsoft jhenghei",
        "mingliu", "pmingliu",
        "gulim", "dotum", "batang", "gungsuh", "malgun gothic",
        "굴림", "굴림체", "돋움", "돋움체", "바탕", "궁서", "맑은 고딕",
        "nanumgothic", "나눔고딕",
    ]

    // MARK: - 글꼴 파일 읽기

    /// 글꼴 파일 하나에서 **그 글꼴을 부를 수 있는 모든 이름** → 가진 글자.
    ///
    /// 이름을 하나만 보면 안 된다. 실제로 겪었다 — 미노 게임의 `Galmuri11.ttf` 는
    /// SFNT 가족 이름(ID 1)이 `Galmuri11 Regular` 인데 CoreText 는 이를 `Galmuri11` 로
    /// 정규화해 돌려준다. 엔진은 ID 1 을 그대로 키로 쓰고(`font.cpp:229`), 게임은
    /// `Font.default_name = ["Galmuri11 Regular", "Galmuri11", ...]` 로 **ID 1 쪽을 먼저 부른다**.
    /// `galmuri11` 만 돌려 놓으면 게임이 부르는 이름과 어긋나 두부가 그대로 남는다.
    static func read(_ url: URL) -> [String: CharacterSet] {
        guard let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else {
            return [:]
        }
        var out: [String: CharacterSet] = [:]
        for d in descs {
            let font = CTFontCreateWithFontDescriptor(d, 0, nil)
            // 파일에서 만든 서술자는 글자 집합을 안 들고 있을 수 있다 — 그러면 글꼴을 열어 묻는다.
            // 여기서 빈 것을 넘기면 "글자가 없는 글꼴"로 보여 멀쩡한 글꼴을 돌려 버린다
            let cs = (CTFontDescriptorCopyAttribute(d, kCTFontCharacterSetAttribute) as? CharacterSet)
                ?? (CTFontCopyCharacterSet(font) as CharacterSet)

            func name(_ key: CFString) -> String? { CTFontCopyName(font, key) as String? }
            let family = name(kCTFontFamilyNameKey)
            var names = [family, name(kCTFontFullNameKey), name(kCTFontPostScriptNameKey)].compactMap { $0 }
            // `가족 + 하위` — 엔진이 ID 1 로 등록하는 이름이 이 모양인 글꼴이 있다
            if let family, let sub = name(kCTFontSubFamilyNameKey) { names.append("\(family) \(sub)") }

            for n in names {
                let key = n.lowercased()
                guard !key.isEmpty else { continue }
                out[key] = out[key].map { $0.union(cs) } ?? cs
            }
        }
        return out
    }

    /// 폴더 안 글꼴을 다 읽는다. 폴더가 없으면 빈 것 (게임에 `Fonts/` 가 없는 일이 흔하다)
    static func scan(_ dir: URL?) -> [String: CharacterSet] {
        guard let dir,
              let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [:] }
        var out: [String: CharacterSet] = [:]
        for f in items where ["ttf", "otf", "ttc", "otc"].contains(f.pathExtension.lowercased()) {
            let got = read(f)
            for (name, cs) in got {
                out[name] = out[name].map { $0.union(cs) } ?? cs
            }
            // 파일 이름으로 부르는 게임도 있다
            if let any = got.values.reduce(nil as CharacterSet?, { ($0?.union($1)) ?? $1 }) {
                let stem = f.deletingPathExtension().lastPathComponent.lowercased()
                out[stem] = out[stem].map { $0.union(any) } ?? any
            }
        }
        return out
    }

    /// 이 글꼴로 그 언어를 그릴 수 있는가. **한 글자만 없어도 안 된다** (폴백이 없으므로)
    static func covers(_ set: CharacterSet, _ probe: String) -> Bool {
        probe.unicodeScalars.allSatisfy { set.contains($0) }
    }

    // MARK: - 돌릴 목록 만들기

    /// 게임의 `mkxp.json` 에 덧씌울 `fontSub` 전체.
    ///
    /// **게임 자신의 항목을 먼저 두고 우리 것을 뒤에 붙인다** — 뒤가 이기므로
    /// 게임이 돌려 놓은 글꼴은 살아 있고, 그 중 도착 언어를 못 그리는 것만 우리가 다시 돌린다.
    ///
    /// - Parameters:
    ///   - game: 게임 폴더 (`Fonts/` 를 그 안에서 찾는다)
    ///   - shared: 엔진 공용 글꼴 폴더 (`Assets.bundle/Fonts`)
    ///   - own: 게임 `mkxp.json` 의 `fontSub` 그대로
    ///   - target: 도착 언어
    static func subs(game: URL, shared: URL?, own: [String], target: JamTarget) -> [String] {
        let probe = target.fontProbe
        // 영어는 아스키만 있으면 되고, 아스키가 없는 글꼴은 없다 — 돌릴 것이 없다
        guard !probe.isEmpty else { return own }
        let pool = scan(shared)
        guard let fb = pool[fallback], covers(fb, probe) else {
            NSLog("[Jam] 글꼴: \(fallback) 가 \(target.code) 를 못 그린다 — 글꼴 돌리기 건너뜀")
            return own
        }
        return plan(own: own, probe: probe,
                    mine: scan(game.appendingPathComponent("Fonts", isDirectory: true)), pool: pool)
    }

    /// `subs` 의 판단만 떼어낸 것 — 파일을 읽지 않으므로 자가 점검이 된다.
    ///
    /// - Parameters:
    ///   - mine: 게임 `Fonts/` 의 가족 이름 → 가진 글자
    ///   - pool: 엔진 공용 글꼴 폴더의 같은 것
    static func plan(own: [String], probe: String,
                     mine: [String: CharacterSet], pool: [String: CharacterSet]) -> [String] {
        // 게임 자신의 fontSub 를 먼저 푼다. 이걸 보지 않으면 이름 표(②)가
        // **게임이 이미 잘 돌려 놓은 이름까지 덮어써서** 게임의 글꼴 선택을 이유 없이 바꾼다
        var ownSub: [String: String] = [:]
        for raw in own {
            let parts = raw.lowercased().split(separator: ">", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 { ownSub[String(parts[0])] = String(parts[1]) }
        }

        /// 이 이름으로 그 언어를 그릴 수 있는가. **엔진이 모르는 이름은 `liberation` 으로 가므로 안 된다**
        func ok(_ name: String) -> Bool {
            // 엔진은 치환을 한 단계만 푼다(`font.cpp:553`) — 여기도 한 번만
            let resolved = ownSub[name] ?? name
            guard !resolved.isEmpty else { return false }   // 빈 쪽은 liberation
            guard let cs = mine[resolved] ?? pool[resolved] else { return false }
            return covers(cs, probe)
        }

        var out = own
        var seen = Set<String>()
        func add(_ raw: String) {
            let name = raw.lowercased()
            guard name != fallback, !name.isEmpty, seen.insert(name).inserted else { return }
            out.append("\(name)>\(fallback)")
        }

        // ① 게임이 들고 온 글꼴 중 도착 언어를 못 그리는 것 (12KB 로 줄인 글꼴이 여기 걸린다)
        for (name, cs) in mine.sorted(by: { $0.key < $1.key }) where !covers(cs, probe) { add(name) }
        // ② 기기에 없는 이름 — 엔진 기본표가 liberation 으로 묶어 둔 것과 게임이 자주 적는 것
        for name in windowsNames + localNames where !ok(name) { add(name) }
        // ③ 게임 자신의 fontSub 가 **못 그리는 글꼴**을 가리키면 그 이름도 다시 돌린다
        //    (빈 쪽 `"arial>"` 은 liberation 이라 늘 걸린다). 잘 돌려 놓은 것은 건드리지 않는다
        for from in ownSub.keys.sorted() where !ok(from) { add(from) }
        return out
    }
}
