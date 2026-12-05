#if DEBUG
import Foundation
import UIKit

/// 디버그 자가 테스트 (`BINGSU_SELFTEST=1`, 앱을 켤 때 한 번). 결과는 `[Spoon] selftest …` 로그.
/// - 배치 왕복: 다섯 종류 × 가로·세로 × iPhone·iPad × 크기 3단계 × 손 두 가지의 기본 배치를 사용자 배치로 바꾸고(JSON 왕복 포함)
///   다시 풀면 요소마다 1pt 안에서 같은 자리인지
/// - 호환: 빌드 23 의 패드 설정 JSON 이 그대로 읽히고 기본 배치·얼음 스킨이 되는지, 새 필드가 든 JSON 을 빌드 23 모양으로 읽어도 깨지지 않는지
/// - 깨진 배치: layouts 가 엉망이어도 나머지 패드 설정은 남는지
/// - 스킨: 앱에 든 7종이 경고 없이 읽히는지, 내보낸 .bingsuskin 을 다시 가져오면 파일이 바이트까지 같은지
enum SpoonSelfTest {
    static func run() {
        roundTrip()
        compatibility()
        skins()
        exportRoundTrip()
        padCode()
        presets()
        MainActor.assumeIsolated { padSystem() }
    }

    /// 패드 구조 (docs/pad-system/DESIGN.md): 빙수 기본을 고치면 복제, 내 패드 고침·스킨은 패드로, 바깥 값은 저장값으로,
    /// 종류만 바꾸면 빙수 기본, 다른 기기 배치는 남고, 이 기기에 없는 패드는 예전 값으로 그리고, 전역 옮기기
    @MainActor static func padSystem() {
        var ok = true
        func check(_ c: Bool, _ what: String) { if !c { ok = false; log("FAIL pads \(what)") } }
        let lib = PadLibrary.shared
        let saved = lib.presets
        defer { lib.testRestore(saved) }
        let k = "phone.landscape.simple"
        var a = PadCode.reference(kind: .simple, portrait: false, pad: false); a.elements[0].x += 20
        var b = a; b.elements[0].x += 15
        let other = PadCode.reference(kind: .simple, portrait: false, pad: true)

        // 1. 빙수 기본(아직 고르지 않음)의 배치를 고치면 복제한 내 패드를 가리킨다
        var s0 = PadPrefs(); s0.layouts = ["pad.landscape.simple": other]
        var n = lib.resolve(s0, idiom: .phone); n.layouts = (n.layouts ?? [:]).merging([k: a]) { $1 }
        let s1 = lib.absorb(n, into: s0, idiom: .phone)
        let mine = lib.mine(s1.pad, idiom: .phone)
        check(mine?.layouts == [k: a] && mine?.kind == .simple && mine?.name == "기본 (내 배치)", "복제 \(String(describing: mine?.name))")
        check(s1.layouts == nil, "저장값 배치는 비움")
        check(lib.resolve(s1, idiom: .phone).layouts?[k] == a, "복제본으로 그림")

        // 2. 내 패드의 배치를 고치면 그 패드에 (iPad 창에서 고친 것은 iPad 배치로 따로)
        n = lib.resolve(s1, idiom: .phone); n.layouts?[k] = b
        let s2 = lib.absorb(n, into: s1, idiom: .phone)
        check(s2.pad == s1.pad && lib.mine(s1.pad, idiom: .phone)?.layouts == [k: b], "내 패드 고침")
        n = lib.resolve(s2, idiom: .pad); n.layouts?["pad.landscape.simple"] = other
        _ = lib.absorb(n, into: s2, idiom: .pad)
        check(lib.mine(s1.pad)?.layouts == [k: b, "pad.landscape.simple": other], "iPad 배치 같이 담음")
        n = lib.resolve(s2, idiom: .pad); n.layouts?["pad.landscape.simple"] = nil
        _ = lib.absorb(n, into: s2, idiom: .pad)
        check(lib.mine(s1.pad)?.layouts == [k: b], "iPad 배치 되돌림")

        // 3. 스킨은 내 패드에, 크기는 저장값에
        n = lib.resolve(s2, idiom: .phone); n.skin = "neon"; n.scale = 1.2
        let s3 = lib.absorb(n, into: s2, idiom: .phone)
        check(s3.skin == nil && s3.scale == 1.2 && lib.mine(s1.pad, idiom: .phone)?.skin == "neon", "스킨·크기")
        check(lib.resolve(s3, idiom: .phone).skin == "neon", "스킨 풀기")

        // 4. 종류만 바꾸면 그 종류의 빙수 기본
        n = lib.resolve(s3, idiom: .phone); n.kind = .retro
        let s4 = lib.absorb(n, into: s3, idiom: .phone)
        let r4 = lib.resolve(s4, idiom: .phone)
        check(s4.pad == PadLibrary.builtinID(.retro) && r4.kind == .retro && r4.skin == nil && r4.layouts?[k] == nil, "종류 → 빙수 기본")
        check(lib.mine(s1.pad, idiom: .phone)?.layouts == [k: b], "바꿔도 내 패드는 그대로")

        // 5. 빙수 기본의 스킨은 바깥 스킨
        n = r4; n.skin = "retro-gray"
        let s5 = lib.absorb(n, into: s4, idiom: .phone)
        check(s5.skin == "retro-gray" && s5.pad == PadLibrary.builtinID(.retro), "빙수 기본 스킨")

        // 6. 내 패드로 돌아가면 그 패드의 스킨·배치, 바깥 스킨은 그대로
        n = lib.resolve(s5, idiom: .phone); n.pad = s1.pad; n.kind = .simple
        let s6 = lib.absorb(n, into: s5, idiom: .phone)
        let r6 = lib.resolve(s6, idiom: .phone)
        check(s6.skin == "retro-gray" && r6.skin == "neon" && r6.layouts?[k] == b && r6.kind == .simple, "돌아가기")

        // 7. 이 기기에 없는 패드: 저장값 그대로
        var s7 = PadPrefs(); s7.kind = .standard; s7.pad = "nope"; s7.layouts = ["phone.landscape.standard": a]
        check(lib.resolve(s7, idiom: .phone).layouts?["phone.landscape.standard"] == a, "없는 패드")

        // 8. 아직 고르지 않음 + 크기만 바꿈: nil 그대로
        n = lib.resolve(PadPrefs(), idiom: .phone); n.scale = 0.9
        check(lib.absorb(n, into: PadPrefs(), idiom: .phone).pad == nil, "nil 유지")

        // 9. 전역 옮기기 (따로 만든 UserDefaults)
        let suite = "bingsu.selftest.pads"
        if let d = UserDefaults(suiteName: suite) {
            d.removePersistentDomain(forName: suite)
            var g = PadPrefs(); g.kind = .standard
            g.layouts = ["phone.landscape.standard": a, "phone.landscape.retro": b, "pad.landscape.simple": other]
            PadPrefs.setGlobal(g, d)
            let before = lib.presets.count
            lib.migrateGlobal(defaults: d)
            let m = PadPrefs.global(d)
            check(lib.presets.count == before + 3, "옮긴 패드 수 \(lib.presets.count - before)")
            check(lib.mine(m.pad)?.layouts.keys.sorted() == ["phone.landscape.standard"], "전역은 내 스틱")
            check(m.layouts == nil, "옮긴 뒤 저장값 \(m.layouts?.keys.sorted() ?? [])")
            check(lib.presets.contains { $0.kind == .simple && $0.layouts.keys.sorted() == ["pad.landscape.simple"] }, "iPad 배치도 패드로")
            check(lib.presets.contains { $0.kind == .retro && $0.layouts == ["phone.landscape.retro": b] }, "숨은 레트로도 패드로")
            d.removePersistentDomain(forName: suite)
        }
        log("selftest pads \(ok ? "ok" : "FAIL")")
    }

    /// 내 배치: 저장 → 다른 설정에 끼우면 종류·배치·스킨이 같아지고 "쓰는 중"으로 보이는지, 기본 배치 한 벌은 바꾼 배치를 지우는지
    static func presets() {
        var ok = true
        func check(_ c: Bool, _ what: String) { if !c { ok = false; log("FAIL preset \(what)") } }
        var a = PadCode.reference(kind: .standard, portrait: false, pad: false)
        a.elements[0].x += 20
        var src = PadPrefs(); src.kind = .standard; src.skin = "neon"
        src.layouts = ["phone.landscape.standard": a, "phone.landscape.simple": PadCode.reference(kind: .simple, portrait: false, pad: false)]
        let preset = PadPreset.capture(src, name: "시험", idiom: .phone)
        check(preset.layouts.keys.sorted() == ["phone.landscape.standard"], "담은 키 \(preset.layouts.keys.sorted())")
        var dst = PadPrefs(); dst.kind = .retro
        dst.layouts = ["phone.portrait.standard": a, "phone.landscape.retro": a]
        preset.apply(to: &dst, idiom: .phone)
        check(dst.kind == .standard && dst.skin == "neon", "종류·스킨")
        check(dst.layouts?["phone.landscape.standard"] == a && dst.layouts?["phone.portrait.standard"] == nil, "가로·세로 바꿈")
        check(dst.layouts?["phone.landscape.retro"] == a, "다른 종류는 그대로")
        check(preset.matches(dst, idiom: .phone), "쓰는 중")
        var plain = PadPrefs(); plain.kind = .standard
        let empty = PadPreset.capture(plain, name: "기본", idiom: .phone)
        empty.apply(to: &dst, idiom: .phone)
        check(dst.layouts?["phone.landscape.standard"] == nil && dst.skin == nil, "기본 한 벌")
        check(!preset.matches(dst, idiom: .phone), "다르면 쓰는 중 아님")
        log("selftest preset \(ok ? "ok" : "FAIL")")
    }

    /// 배치 코드 BS2: 기본에서 몇 개만 바꾼 배치가 짧은 코드로 같은 배치가 되는지, 띄어쓰기·줄바꿈·앞뒤 글·대시 바뀜을 견디는지,
    /// 잘리거나 한 글자 바뀐 코드는 거절하는지, 꽉 채운 배치 길이, 예전 BINGSU1- 도 읽는지
    static func padCode() {
        var ok = true
        func check(_ c: Bool, _ what: String) { if !c { ok = false; log("FAIL code \(what)") } }
        func reason(_ t: String) -> String { do { _ = try PadCode.read(t); return "" } catch { return (error as? SkinShelf.Rejection)?.reason ?? "?" } }

        // 흔한 경우: 기본(가로·기본)에서 A 를 옮기고 Y 를 빼고 키보드 5 를 더함
        var a = PadCode.reference(kind: .simple, portrait: false, pad: false)
        if let i = a.elements.firstIndex(where: { $0.id == "button.a" }) { a.elements[i].x = -88.5; a.elements[i].y = -140; a.elements[i].radius = 30 }
        a.elements.removeAll { $0.id == "button.y" }
        a.elements.append(.init(type: .custom, send: "key:Digit5", anchor: .bottomCenter, x: 0, y: -60.5, radius: 22, label: "스킬"))
        let layouts = ["phone.landscape.simple": a]
        guard let code = PadCode.make(layouts: layouts, skin: "neon") else { check(false, "make"); log("selftest code FAIL"); return }
        check(code.hasPrefix("BS2-") && code.dropFirst(4).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }, "글자")
        if let r = try? PadCode.read("이거 써 봐 " + code + " nice") {
            check(r.layouts == layouts, "배치가 다름")
            check(r.skin == "neon", "스킨 \(r.skin ?? "nil")")
        } else { check(false, "앞뒤 글") }
        // 줄바꿈·띄어쓰기·폭 없는 공백이 끼고, 머리말이 소문자 + 긴 대시
        var mangled = "bs2–" + code.dropFirst(4)
        for at in [30, 18, 7] where at < mangled.count { mangled.insert(contentsOf: at % 2 == 0 ? "\n" : " \u{200B}", at: mangled.index(mangled.startIndex, offsetBy: at)) }
        check((try? PadCode.read(mangled))?.layouts == layouts, "띄어쓰기·줄바꿈")
        check(reason(String(code.dropLast(3))).contains("잘렸"), "잘린 코드: \(reason(String(code.dropLast(3))))")
        var flipped = Array(code)
        let at = flipped.count - 6; flipped[at] = flipped[at] == "a" ? "b" : "a"
        check(reason(String(flipped)).contains("바뀌었"), "바뀐 글자: \(reason(String(flipped)))")
        check(!reason("hello").isEmpty, "코드 아닌 글을 읽음")
        check(PadCode.make(layouts: layouts, skin: "my-own-skin").flatMap { try? PadCode.read($0).skin } == nil, "내 스킨이 실림")
        check(PadCode.make(layouts: [:], skin: nil) == nil, "빈 배치")
        // 기본 그대로면 아주 짧다
        let plain = PadCode.make(layouts: ["phone.landscape.simple": PadCode.reference(kind: .simple, portrait: false, pad: false)], skin: nil) ?? ""
        check((try? PadCode.read(plain))?.layouts.count == 1, "기본 그대로")

        // 꽉 채움: 스틱 배치 + 키보드 키 12개, 모든 요소를 옮김
        var full = PadCode.reference(kind: .full, portrait: false, pad: false)
        for i in full.elements.indices { full.elements[i].x += 7.5; full.elements[i].y -= 3 }
        for (n, k) in ["Digit1","Digit2","Digit3","Digit4","Digit5","KeyQ","KeyW","KeyE","KeyR","Escape","Enter","Space"].enumerated() {
            full.elements.append(.init(type: .custom, send: "key:" + k, anchor: .bottomCenter, x: Double(n * 20 - 120), y: -100, radius: 22))
        }
        let fullCode = PadCode.make(layouts: ["phone.landscape.full": full], skin: nil) ?? ""
        check((try? PadCode.read(fullCode))?.layouts["phone.landscape.full"]?.elements.count == full.elements.count, "꽉 채움")

        // 예전 코드
        let legacy = "BINGSU1-pZLBboQgEED_Zc5qFK3beO11T3ttekCdraYIBDFZY_j3DrvW2NimJL0BM_PeDLDAVZmBW6iyCASf1WRHqBbQnZKYCC7bseEak7EftEAfQYEDSp_1ugCXTacMVFAra9VwxquFCAxv-4kSTmkEdtZUBq3mLUVu5GF0OkMVZ0-piw6IS__eeUY90U7SMd8B82IDrvE7Mi5XJEuDkHUAMiu-2mRBzNuOyco_mKwMYs4BTLZd5_N3plV6fY6NJ_zggtcoaHOmte4FLa2ZcCfKIxitQdt09FhJ_qP29JAWB-VhBrN3Xv7jjH-VvtB_RANblbpLqeRRkKfuzTkyfPS-I4lEdJ8"
        check((try? PadCode.read(legacy))?.skin == "neon", "BINGSU1-")

        log("selftest code \(ok ? "ok" : "FAIL") · 흔한 \(code.count)자 · 기본 그대로 \(plain.count)자 · 꽉 채움 \(full.elements.count)개 \(fullCode.count)자")
        log("selftest code 예 \(code)")
    }

    /// blocks 를 사용자 스킨으로 복제 → 권하는 배치와 함께 내보내기 → 지우기 → 그 zip 가져오기 → 파일·배치가 같은지. 끝나면 지운다
    static func exportRoundTrip() {
        let id = "selftest-blocks", fm = FileManager.default
        var ok = true
        func check(_ c: Bool, _ what: String) { if !c { ok = false; log("FAIL export \(what)") } }
        func files() -> [String: Data] {
            guard let f = SkinShelf.folder(for: id), let names = try? fm.contentsOfDirectory(atPath: f.path) else { return [:] }
            return Dictionary(uniqueKeysWithValues: names.compactMap { n in (try? Data(contentsOf: f.appendingPathComponent(n))).map { (n, $0) } })
        }
        defer { SkinShelf.removeUser(id) }
        do {
            guard let src = SkinShelf.folder(for: "blocks") else { check(false, "blocks 없음"); return }
            var raw = try SkinShelf.load(folder: src, strict: true).raw
            raw.id = id; raw.name = "자가 테스트"
            try SkinShelf.saveUser(raw, copyingImagesFrom: src)
            let before = files()
            let size = CGSize(width: 393, height: 852), safe: SpoonLayout.Insets = (59, 0, 34, 0)
            let base = SpoonLayout.make(prefs: PadPrefs(kind: .retro), size: size, safe: safe, idiom: .phone)
            let layouts = ["phone.portrait.retro": SpoonLayout.arrangement(from: base, size: size, safe: safe, k: 1)]
            let zip = try SkinShelf.exportZip(id: id, layouts: layouts)
            defer { try? fm.removeItem(at: zip) }
            SkinShelf.removeUser(id)
            check(SkinShelf.folder(for: id) == nil, "지운 뒤에도 남음")
            let r = try SkinShelf.importZip(at: zip)
            check(r.id == id && r.installed && !r.replaced && r.warnings.isEmpty, "결과 \(r)")
            check(r.layouts == layouts, "배치가 다름")
            var after = files()
            after["layouts.json"] = nil
            check(before.count == 11 && after == before, "파일 \(before.count)개 → \(after.count)개, 같음 \(after == before)")
            check(SkinShelf.skin(id: id).images.count == 6, "그림 수")
        } catch {
            check(false, error.localizedDescription)
        }
        log("selftest export \(ok ? "ok" : "FAIL")")
    }

    /// 앱에 든 스킨이 전부 경고 없이 읽히는지
    static func skins() {
        let list = SkinShelf.list()
        var bad: [String] = []
        for s in list where s.isBundled {
            guard let folder = SkinShelf.folder(for: s.id), let r = try? SkinShelf.load(folder: folder, strict: true) else { bad.append(s.id); continue }
            if !r.warnings.isEmpty { bad.append("\(s.id)(\(r.warnings.joined(separator: "; ")))") }
            log("skin \(s.id) \(r.skin.name) 그림 \(r.skin.images.count)")
        }
        log("selftest skins \(list.filter(\.isBundled).count)/\(SkinShelf.bundledIDs.count) \(bad.isEmpty ? "ok" : "FAIL " + bad.joined(separator: ", "))")
    }

    private static let screens: [(UIUserInterfaceIdiom, CGSize, SpoonLayout.Insets)] = [
        (.phone, CGSize(width: 852, height: 393), (0, 59, 21, 59)),
        (.phone, CGSize(width: 393, height: 852), (59, 0, 34, 0)),
        (.pad, CGSize(width: 1376, height: 1032), (24, 0, 20, 0)),
        (.pad, CGSize(width: 1032, height: 1376), (24, 0, 20, 0)),
    ]

    static func roundTrip() {
        var pass = 0, fail = 0, worst: CGFloat = 0
        for (idiom, size, safe) in screens {
            for kind in PadKind.allCases {
                for scale in [0.8, 1.0, 1.3] {
                    for left in [false, true] where kind == .oneHand || !left {
                        let prefs = PadPrefs(kind: kind, scale: scale, leftHanded: left)
                        let base = SpoonLayout.make(prefs: prefs, size: size, safe: safe, idiom: idiom)
                        let k = CGFloat(scale) * SpoonLayout.deviceFactor(idiom)
                        let a = SpoonLayout.arrangement(from: base, size: size, safe: safe, k: k, orbCenter: base.betweenViewMenu)
                        // 파일로 저장했다 읽는 것까지
                        guard let data = try? JSONEncoder().encode(a), let back = try? JSONDecoder().decode(PadArrangement.self, from: data) else {
                            fail += 1; log("FAIL encode \(kind) \(size)"); continue
                        }
                        let out = SpoonLayout.resolve(back, size: size, safe: safe, k: k, floatingStick: prefs.floatingStick)
                        let err = difference(base, out)
                        worst = max(worst, err.value)
                        if err.value <= 1, err.problem == nil { pass += 1 } else {
                            fail += 1
                            log("FAIL \(idiom == .pad ? "pad" : "phone") \(Int(size.width))x\(Int(size.height)) \(kind.rawValue) ×\(scale)\(left ? " 왼손" : "") err=\(err.value) \(err.problem ?? "")")
                        }
                    }
                }
            }
        }
        log("selftest roundtrip pass=\(pass) fail=\(fail) maxErr=\(String(format: "%.3f", worst))pt")
    }

    /// 두 배치의 요소별 최대 차이(pt). 요소가 빠졌거나 모양이 다르면 problem
    private static func difference(_ a: SpoonLayout, _ b: SpoonLayout) -> (value: CGFloat, problem: String?) {
        var m: CGFloat = 0
        func d(_ p: CGPoint, _ q: CGPoint) { m = max(m, abs(p.x - q.x), abs(p.y - q.y)) }
        func r(_ x: CGFloat, _ y: CGFloat) { m = max(m, abs(x - y)) }
        guard a.buttons.count == b.buttons.count else { return (m, "buttons \(a.buttons.count)≠\(b.buttons.count)") }
        for s in a.buttons {
            guard let t = b.buttons.first(where: { $0.button == s.button }) else { return (m, "missing \(s.button.name)") }
            d(s.center, t.center); r(s.radius, t.radius)
            if s.pill != t.pill || s.label != t.label || abs(s.stretch - t.stretch) > 0.001 { return (m, "shape \(s.button.name)") }
        }
        if (a.dpadCenter == nil) != (b.dpadCenter == nil) { return (m, "dpad") }
        if let p = a.dpadCenter, let q = b.dpadCenter { d(p, q); r(a.dpadRadius, b.dpadRadius) }
        for (s, t) in [(a.leftStick, b.leftStick), (a.rightStick, b.rightStick)] {
            if (s == nil) != (t == nil) { return (m, "stick") }
            if let s, let t {
                d(s.restCenter, t.restCenter); r(s.baseRadius, t.baseRadius)
                if s.floating != t.floating { return (m, "floating") }
            }
        }
        if (a.betweenViewMenu == nil) != (b.betweenViewMenu == nil) { return (m, "orb") }
        if let p = a.betweenViewMenu, let q = b.betweenViewMenu { d(p, q) }
        return (m, nil)
    }

    /// 빌드 23 의 PadPrefs 모양 (새 필드 없이 합성 Decodable — 모르는 키는 무시한다)
    private struct Build23Pad: Decodable {
        var kind: PadKind, scale: Double, opacity: Double, floatingStick: Bool, showLabels: Bool, haptics: Bool, leftHanded: Bool
    }
    private struct Build23Dish: Decodable { var pad: Build23Pad?; var coverFile: String? }

    static func compatibility() {
        var ok = true
        func check(_ c: Bool, _ what: String) { if !c { ok = false; log("FAIL compat \(what)") } }
        // 1) 빌드 23 이 쓴 게임별 설정 → 새 필드 nil, 기본 배치 그대로
        let old = #"{"pad":{"kind":"standard","scale":1.1,"opacity":0.5,"floatingStick":false,"showLabels":true,"haptics":true,"leftHanded":false},"fpsLimit":"fps30"}"#
        if let p = try? JSONDecoder().decode(DishPrefs.self, from: Data(old.utf8)), let pad = p.pad {
            check(pad.skin == nil && pad.layouts == nil && pad.effectiveSkin == SpoonSkin.defaultID, "old fields")
            check(pad.kind == .standard && pad.scale == 1.1 && !pad.floatingStick, "old values")
            let size = CGSize(width: 852, height: 393), safe: SpoonLayout.Insets = (0, 59, 21, 59)
            let a = SpoonLayout.make(prefs: pad, size: size, safe: safe, idiom: .phone)
            let b = SpoonLayout.make(size: size, safe: safe, kind: .standard, scale: 1.1, floatingStick: false, idiom: .phone)
            check(difference(a, b).value == 0 && difference(a, b).problem == nil, "old layout")
        } else { check(false, "decode build 23 json") }
        // 2) 새 빌드가 쓴 설정을 빌드 23 모양으로 읽기
        var pad = PadPrefs(kind: .simple, skin: "retro-gray")
        let size = CGSize(width: 852, height: 393), safe: SpoonLayout.Insets = (0, 59, 21, 59)
        let base = SpoonLayout.make(prefs: pad, size: size, safe: safe, idiom: .phone)
        pad.layouts = ["phone.landscape.simple": SpoonLayout.arrangement(from: base, size: size, safe: safe, k: 1)]
        if let d = try? JSONEncoder().encode(DishPrefs(pad: pad)) {
            check((try? JSONDecoder().decode(Build23Dish.self, from: d))?.pad?.kind == .simple, "new json read by build 23")
            check((try? JSONDecoder().decode(DishPrefs.self, from: d))?.pad == pad, "new json round trip")
            check(d.count < 8 * 1024, "size \(d.count)")
        } else { check(false, "encode") }
        // 3) 깨진 배치·스킨 값: 패드 설정은 남고 그 값만 버림
        let broken = #"{"pad":{"kind":"retro","scale":0.9,"opacity":0.5,"floatingStick":true,"showLabels":false,"haptics":false,"leftHanded":false,"skin":42,"layouts":{"phone.landscape.retro":{"elements":[{"type":"button","button":"zz","anchor":"topLeft","x":1,"y":2,"radius":3},{"type":"dpad","anchor":"bottomLeft","x":90,"y":-90,"radius":60}]},"bad.key":{"elements":[]},"pad.portrait.full":"nope"}}}"#
        if let p = try? JSONDecoder().decode(DishPrefs.self, from: Data(broken.utf8)), let pad = p.pad {
            check(pad.kind == .retro && !pad.haptics && pad.skin == nil, "broken keeps others")
            check(pad.layouts?.keys.sorted() == ["phone.landscape.retro"] && pad.layouts?["phone.landscape.retro"]?.elements.count == 1, "broken layouts filtered")
        } else { check(false, "decode broken json") }
        log("selftest compat \(ok ? "ok" : "FAIL")")
    }

    private static func log(_ m: String) { NSLog("[Spoon] \(m)") }
}
#endif
