#if DEBUG
import Foundation
import ZIPFoundation

/// 디버그 자가 테스트 (`BINGSU_SELFTEST=1`, 앱을 켤 때 한 번). 결과는 `[Topping] selftest …` 로그.
/// 패치 경로 맞추기·건너뛰기·경로 탈출 막기·적용 뒤 되돌리기가 원래 바이트로 돌아오는지를 가짜 게임으로 본다.
enum ToppingSelfTest {
    static func run() {
        var fails = 0, checks = 0
        func check(_ c: Bool, _ what: String) { checks += 1; if !c { fails += 1; NSLog("[Topping] selftest FAIL \(what)") } }
        let fm = FileManager.default
        let id = "selftest-topping-\(UUID().uuidString.prefix(8).lowercased())"
        let game = MenuBoardStore.gamesDir.appendingPathComponent(id, isDirectory: true)
        let scratch = fm.temporaryDirectory.appendingPathComponent("topping-selftest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: game); try? fm.removeItem(at: scratch); Topping.forget(id) }
        func put(_ base: URL, _ rel: String, _ text: String) {
            let u = base.appendingPathComponent(rel)
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: u)
        }
        func read(_ base: URL, _ rel: String) -> String? { (try? Data(contentsOf: base.appendingPathComponent(rel))).map { String(decoding: $0, as: UTF8.self) } }

        // 가짜 RPG Maker 게임
        for (rel, text) in [("Game.ini", "[Game]\nTitle=T\nScripts=Data\\Scripts.rxdata"), ("mkxp.json", "{\n\"dataPathApp\": \"T\"\n}"),
                            ("Data/Scripts.rxdata", "orig-scripts"), ("Data/System.rxdata", "sys"), ("Data/Map001.rxdata", "map1"),
                            ("Graphics/Pictures/bag1.png", "orig-bag"), ("Fonts/pkmnem.ttf", "orig-font"), ("bingsu.json", "{\"title\":\"T\",\"recipe\":\"mkxp\"}")] {
            put(game, rel, text)
        }
        let dish = Dish(id: id, title: "T", recipe: .mkxp, location: game, dataPathApp: "T")
        check(Topping.isImported(dish), "Games/<id> 게임은 가져온 게임")
        check(!Topping.isImported(Dish(id: "x", title: "x", recipe: .mkxp, location: scratch, dataPathApp: "x")), "Games 밖 폴더는 아님")

        // 이름 조각
        check(Topping.safeComponent("..") == nil && Topping.safeComponent(".") == nil && Topping.safeComponent("a/b") == nil
              && Topping.safeComponent("a\\b") == nil && Topping.safeComponent("C:") == nil && Topping.safeComponent("") == nil
              && Topping.safeComponent("a\u{0}b") == nil && Topping.safeComponent("Map001.rxdata") == "Map001.rxdata", "안전한 이름 조각")
        check(!Topping.inside(game.appendingPathComponent("../other/x"), game) && Topping.inside(game.appendingPathComponent("Data/new/x"), game)
              && !Topping.inside(game, game), "게임 폴더 안 판정")

        // 1) 최상위 폴더 한 겹 + 대소문자 다름 + 영수증·저장 파일은 건너뜀
        let p1 = scratch.appendingPathComponent("p1/staged", isDirectory: true)
        put(p1, "Pokemon Z KR/data/scripts.rxdata", "kr-scripts")
        put(p1, "Pokemon Z KR/Graphics/Pictures/bag1.png", "kr-bag")
        put(p1, "Pokemon Z KR/Fonts/kr-dp.ttf", "kr-font")
        put(p1, "Pokemon Z KR/data/korean.dat", "kr-dat")
        put(p1, "Pokemon Z KR/mkxp.json", "{\n\"dataPathApp\": \"T\"\n}")
        put(p1, "Pokemon Z KR/bingsu.json", "{\"title\":\"evil\"}")
        put(p1, "Pokemon Z KR/Save01.rvdata2", "save")
        put(p1, "Pokemon Z KR/번역표/README.md", "doc")
        put(p1, "Pokemon Z KR/mod.json", "{\"name\":\"테스트 한글 패치 v1\"}")
        check(Topping.looksLikeRGSSPatch(p1.appendingPathComponent("Pokemon Z KR")), "mkxp.json 이 있어도 System 데이터가 없으면 패치")
        check(!Topping.looksLikeRGSSPatch(game), "게임 본체는 패치가 아님")
        let a1 = Topping.align(p1, to: dish)
        check(a1?.root.lastPathComponent == "Pokemon Z KR", "맨 위 폴더 한 겹 벗김 \(a1?.root.lastPathComponent ?? "nil")")
        do {
            let plan = try Topping.plan(work: scratch.appendingPathComponent("p1"), staged: p1, dish: dish, sourceName: "kr.zip")
            let targets = Set(plan.items.map(\.target))
            check(plan.name == "테스트 한글 패치 v1", "이름은 mod.json \(plan.name)")
            check(targets.contains("Data/Scripts.rxdata") && targets.contains("Graphics/Pictures/bag1.png"), "게임 쪽 대소문자로 맞춤 \(targets.sorted())")
            check(!targets.contains("bingsu.json") && !targets.contains("Save01.rvdata2"), "영수증·저장 파일 건너뜀")
            check(plan.replacedCount == 3 && plan.addedCount == 4, "바꿈 3 · 새로 4 \(plan.items.map { ($0.replaces ? "R:" : "A:") + $0.target }) 건너뜀 \(plan.skipped)")
            let r = try Topping.apply(plan)
            check(read(game, "Data/Scripts.rxdata") == "kr-scripts" && read(game, "Fonts/kr-dp.ttf") == "kr-font"
                  && read(game, "번역표/README.md") == "doc", "적용됨")
            check(read(game, "bingsu.json")?.contains("evil") == false, "영수증 그대로")
            check(!fm.fileExists(atPath: game.appendingPathComponent("data").path) || read(game, "Data/Map001.rxdata") == "map1", "Data 폴더 하나로 (맵 그대로)")
            check(Topping.records(for: id).count == 1 && r.complete, "기록 1개")

            // 2) 두 번째 패치: Data/ 하나뿐인 zip (맨 위 폴더를 벗기면 안 된다)
            let p2 = scratch.appendingPathComponent("p2/staged", isDirectory: true)
            put(p2, "Data/Scripts.rxdata", "pad-scripts")
            let a2 = Topping.align(p2, to: dish)
            check(a2?.root == p2, "Data 하나뿐인 패치는 맨 위 그대로")
            let plan2 = try Topping.plan(work: scratch.appendingPathComponent("p2"), staged: p2, dish: dish, sourceName: "pad.zip")
            try Topping.apply(plan2)
            check(read(game, "Data/Scripts.rxdata") == "pad-scripts", "두 번째 패치 적용")

            // 되돌리기: 마지막부터
            try Topping.revertLast(dish)
            check(read(game, "Data/Scripts.rxdata") == "kr-scripts", "두 번째만 되돌림")
            try Topping.revertLast(dish)
            check(read(game, "Data/Scripts.rxdata") == "orig-scripts" && read(game, "Graphics/Pictures/bag1.png") == "orig-bag"
                  && read(game, "Fonts/pkmnem.ttf") == "orig-font", "원본으로 돌아옴")
            check(!fm.fileExists(atPath: game.appendingPathComponent("Fonts/kr-dp.ttf").path)
                  && !fm.fileExists(atPath: game.appendingPathComponent("번역표").path), "새 파일·새 폴더 지움")
            check(Topping.records(for: id).isEmpty, "기록 없음")
            do { try Topping.revertLast(dish); check(false, "되돌릴 것 없으면 오류") } catch { check(true, "") }
        } catch {
            check(false, "적용·되돌리기 \(error.localizedDescription)")
        }

        // 3) 다른 게임의 패치: 겹치는 곳 없음
        let p3 = scratch.appendingPathComponent("p3/staged", isDirectory: true)
        put(p3, "www/js/plugins.js", "x")
        check(Topping.align(p3, to: dish) == nil, "겹치는 곳 없으면 거절")

        // 4) 게임 폴더 안 링크: 그 길로는 쓰지 않는다
        let outside = scratch.appendingPathComponent("outside", isDirectory: true)
        try? fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try? fm.createSymbolicLink(at: game.appendingPathComponent("Audio"), withDestinationURL: outside)
        let p4 = scratch.appendingPathComponent("p4/staged", isDirectory: true)
        put(p4, "Audio/SE/x.ogg", "evil")
        put(p4, "Data/Map001.rxdata", "m")
        do {
            _ = try Topping.plan(work: scratch.appendingPathComponent("p4"), staged: p4, dish: dish, sourceName: "evil.zip")
            check(false, "링크 길 거절")
        } catch { check(true, "") }
        check(!fm.fileExists(atPath: outside.appendingPathComponent("SE/x.ogg").path), "게임 밖에 쓰지 않음")

        // 5) 조작된 기록(경로 탈출)으로 되돌리기 → 거절, 밖의 파일 그대로
        if let shelf = Topping.folder(for: id) {
            let dir = shelf.appendingPathComponent("001", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            put(scratch, "victim.txt", "keep")
            let evil = "{\"id\":\"001\",\"name\":\"x\",\"sourceName\":\"x\",\"appliedAt\":\"2026-11-14T00:00:00Z\",\"base\":\"\",\"replaced\":[],\"added\":[\"../../../../tmp/victim.txt\"],\"createdDirs\":[],\"complete\":true}"
            try? Data(evil.utf8).write(to: dir.appendingPathComponent(Topping.recordName))
            do { try Topping.revertLast(dish); check(false, "탈출 기록 거절") } catch { check(true, "") }
            check(read(scratch, "victim.txt") == "keep", "밖의 파일 그대로")
        }
        check(Topping.folder(for: "../x") == nil, "id 에 경로 문자 거절")

        // 6) "업데이트"로 고른 zip 이 게임 전체인지, 게임 이름(ini)은 있지만 일부만 든 패치인지
        let part = scratch.appendingPathComponent("p6/staged", isDirectory: true)
        put(part, "Game.ini", "[Game]\nTitle=T")
        put(part, "Data/Scripts.rxdata", "new-scripts")
        check(Topping.isPartial(part, comparedTo: game), "ini 는 있어도 System 데이터가 없으면 일부")
        let full = scratch.appendingPathComponent("p7/staged", isDirectory: true)
        for rel in ["Game.ini", "Data/Scripts.rxdata", "Data/system.rxdata", "Data/Map001.rxdata"] { put(full, rel, "x") }
        check(!Topping.isPartial(full, comparedTo: game), "System 데이터가 있으면 게임 전체 (대소문자 무관)")
        let packed = scratch.appendingPathComponent("p8/staged", isDirectory: true)
        put(packed, "Game.rgssad", "x")
        put(game, "Game.rgssad", "x")
        check(!Topping.isPartial(packed, comparedTo: game), "암호화 아카이브로 묶은 새 버전은 게임 전체")
        check(!Topping.isPartial(part, comparedTo: scratch.appendingPathComponent("outside")), "본체를 모르는 게임은 판단하지 않음")

        // 7) 이 게임용 패치인가: 지문 없는 패치 — 같은 파일이 있으면 맞음, 크기가 전혀 다르면 경고
        let a100 = String(repeating: "a", count: 100)
        for i in 0..<12 { put(game, "Graphics/Fit/f\(i).png", a100) }
        for i in 0..<25 { put(game, "Graphics/Man/m\(i).png", String(repeating: "m", count: 50 + i)) }
        func warnings(_ name: String, _ files: [(String, String)]) -> [String] {
            let st = scratch.appendingPathComponent("\(name)/staged", isDirectory: true)
            for (rel, text) in files { put(st, rel, text) }
            return (try? Topping.plan(work: scratch.appendingPathComponent(name), staged: st, dish: dish, sourceName: "\(name).zip"))?.warnings ?? ["plan 실패"]
        }
        let fitWord = "이 게임용 패치가 아닌"
        let right = warnings("p9", (0..<12).map { ("Graphics/Fit/f\($0).png", $0 < 6 ? a100 : String(repeating: "b", count: 110)) })
        check(right.isEmpty, "같은 파일이 섞인 패치는 경고 없음 \(right)")
        let wrong = warnings("p10", (0..<12).map { ("Graphics/Fit/f\($0).png", String(repeating: "z", count: 2000)) })
        check(wrong.contains { $0.hasPrefix(fitWord) }, "크기가 전혀 다른 패치는 경고 \(wrong)")
        let few = warnings("p11", [("Graphics/Fit/f0.png", "x")] + (0..<11).map { ("Other/n\($0).png", "n") })
        check(few.contains { $0.hasPrefix(fitWord) }, "게임에 있는 파일이 적으면 경고 \(few)")
        // 바꿀 파일이 여럿이면 새 파일이 많아도 경고하지 않는다 (번역 데이터·글꼴·문서를 함께 넣는 한글 패치)
        let many = warnings("p11b", [("mkxp.json", "{}"), ("Data/System.rxdata", "s"), ("Data/Map001.rxdata", "m"),
                                     ("Graphics/Pictures/bag1.png", "b"), ("Fonts/pkmnem.ttf", "f")]
                            + (0..<26).map { ("Translation/d\($0).md", "n") })
        check(!many.contains { $0.hasPrefix(fitWord) }, "바꿀 파일이 여럿이면 경고 없음 \(many)")

        // 8) 지문(modkit manifest.json): 패치가 바꾸지 않는 원본 파일 크기가 맞으면 경고 없음, 다르면 경고
        func manifest(_ delta: Int) -> String {
            let rows = (0..<25).map { "\"Graphics/Man/m\($0).png\": [\(50 + $0 + delta), 0]" } + ["\"Data/Map001.rxdata\": [9, 0]"]
            return "{\"modkit_manifest\": 1, \"game\": \"T\", \"exclude\": [\"mod.json\"], \"files\": {\(rows.joined(separator: ", "))}}"
        }
        let mOK = warnings("p12", [("Data/Map001.rxdata", "map1-kr-x"), ("manifest.json", manifest(0))])
        check(!mOK.contains { $0.hasPrefix(fitWord) }, "지문 크기가 맞으면 경고 없음 \(mOK)")
        let mBad = warnings("p13", [("Data/Map001.rxdata", "map1-kr-x"), ("manifest.json", manifest(7))])
        check(mBad.contains { $0.hasPrefix(fitWord) }, "지문 크기가 다르면 경고 \(mBad)")

        // 9) 스크립트 파일을 풀 수 없는 패치 → 시작되지 않을 수 있다는 경고
        let broken = warnings("p14", [("Data/Scripts.rxdata", "not marshal")])
        check(broken.contains { $0.hasPrefix("이 패치를 적용하면 게임이 시작되지 않을 수 있어요") }, "깨진 스크립트 경고 \(broken)")

        // 10) 자동 압축 `.exe`: 앞에 윈도우 실행 파일이 붙은 zip 을 떼어 내 푼다 (한글 패치가 .exe 로 오는 경우)
        do {
            let dir = scratch.appendingPathComponent("sfx", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let zipURL = dir.appendingPathComponent("patch.zip")
            let archive = try Archive(url: zipURL, accessMode: .create)
            let body = Data("kr-scripts-from-exe".utf8)
            try archive.addEntry(with: "Data/Scripts.rxdata", type: .file, uncompressedSize: Int64(body.count),
                                 provider: { pos, size in body.subdata(in: Int(pos)..<Int(pos) + size) })
            // 실제 패치와 같은 모양: "MZ" 로 시작하는 껍데기 6188 바이트 뒤에 평범한 zip
            let stub = Data([0x4D, 0x5A] + [UInt8](repeating: 0x90, count: 6188 - 2))
            let exe = dir.appendingPathComponent("한글패치.exe")
            try (stub + (try Data(contentsOf: zipURL))).write(to: exe)
            check(!SelfExtracting.startsAsZip(exe) && SelfExtracting.startsAsZip(zipURL), "zip 으로 시작하는지 판정")
            if case .zipTail(let prefix) = SelfExtracting.peek(exe) { check(prefix == UInt64(stub.count), "앞에 붙은 크기 \(prefix)") }
            else { check(false, "자동 압축 .exe 를 못 알아봄") }
            let out = dir.appendingPathComponent("out")
            try SafeUnzip.unzip(exe, to: out, progress: { _ in })
            check(read(out, "Data/Scripts.rxdata") == "kr-scripts-from-exe", "exe 에서 떼어 낸 zip 이 풀림")
            check(!fm.fileExists(atPath: dir.appendingPathComponent("한글패치-unwrapped.zip").path), "떼어 낸 임시 zip 은 지워짐")
            // 뒤에 zip 이 없는 설치 프로그램: 무엇인지 알려 주고 멈춘다
            let inno = dir.appendingPathComponent("setup.exe")
            try (stub + Data("... Inno Setup 6 ...".utf8)).write(to: inno)
            if case .installer(let what) = SelfExtracting.peek(inno) { check(what.contains("Inno"), "설치 프로그램 알아봄 \(what)") }
            else { check(false, "설치 프로그램인데 못 알아봄") }
            do {
                try SafeUnzip.unzip(inno, to: dir.appendingPathComponent("out2"), progress: { _ in })
                check(false, "설치 프로그램인데 풀렸다")
            } catch {
                if case .installer(let w)? = error as? SafeUnzip.UnzipError { check(true, "설치 프로그램은 안내하고 멈춤: \(w)") }
                else { check(false, "설치 프로그램인데 다른 오류: \(error.localizedDescription)") }
            }
        } catch { check(false, "자동 압축 시험 실패: \(error.localizedDescription)") }

        // 11) 패치가 Data/Scripts 폴더에 .rb 를 넣는데 게임은 Scripts.rxdata 한 파일로 도는 경우 (Xenoverse 한글 패치)
        //     그 .rb 들은 아무도 읽지 않으니, 적용해도 바뀌지 않는다고 미리 알려야 한다
        if let real = Data(base64Encoded: "BAhbClsIaQZJIglTZWMxBjoGRVQiFHicKzNUsFUw5AIABscBYFsIaQdJIglTZWMyBjsAVCIUeJwrM1KwVTDiAgAGzwFiWwhpCEkiCVNlYzMGOwBUIhR4nCszVrBVMOYCAAbXAWRbCGkJSSIJU2VjNAY7AFQiFHicKzNRsFUw4QIABt8BZlsIaQpJIglTZWM1BjsAVCIUeJwrM1WwVTDlAgAG5wFo") {
            try? real.write(to: game.appendingPathComponent("Data/Scripts.rxdata"))   // 섹션 5개짜리 진짜 스크립트 파일
            let folder = warnings("p15", [("Data/Scripts/001_Settings.rb", "x = 1"), ("Data/Scripts/038_KoreanSupport.rb", "y = 2"),
                                          ("Data/Scripts/994_KoreanSpeed.rb", "z = 3"), ("Data/korean.dat", "dat")])
            check(folder.contains { $0.hasPrefix("패치의 스크립트가 이 게임에서는 읽히지 않아요") }, "읽히지 않는 스크립트 폴더 경고 \(folder)")
            // 게임 쪽에 이미 Data/Scripts 폴더가 있으면(폴더로 도는 게임) 알리지 않는다
            put(game, "Data/Scripts/000_Main.rb", "main")
            let ownFolder = warnings("p16", [("Data/Scripts/001_Settings.rb", "x = 1"), ("Data/Scripts/038_KoreanSupport.rb", "y = 2"),
                                             ("Data/Scripts/994_KoreanSpeed.rb", "z = 3")])
            check(!ownFolder.contains { $0.hasPrefix("패치의 스크립트가 이 게임에서는 읽히지 않아요") }, "폴더로 도는 게임은 경고 없음 \(ownFolder)")
            try? fm.removeItem(at: game.appendingPathComponent("Data/Scripts"))
        } else { check(false, "시험용 스크립트 파일을 만들지 못함") }

        // 12) 스크립트가 폴더로 나뉜 소스 배포본: .rb 를 묶어 Scripts.rxdata 를 만든다 (깃랩 Xenoverse 소스 꼴)
        do {
            let src = scratch.appendingPathComponent("source-game", isDirectory: true)
            put(src, "Game.ini", "[Game]\nLibrary=RGSS102E.dll\nScripts=Data\\Scripts.rxdata\nTitle=Src\n")
            put(src, "Data/System.rxdata", "sys")
            for (n, body) in [("001_Settings.rb", "A = 1\n"), ("002_Game_Temp.rb", "B = 2\n"), ("038_KoreanSupport.rb", "# 한국어 \u{d55c}\n"),
                              ("109_PScreen_Pokedex.rb", "C = 3\n"), ("195_NewMenu_Scene.rb", "D = 4\n"), ("240_Misc.rb", "E = 5\n")] {
                put(src, "Data/Scripts/\(n)", body)
            }
            check(ScriptFolder.looksLikeSource(src), "합쳐진 스크립트가 없는 소스 배포본으로 봄")
            check(RecipeDetector.detect(folder: src) == .unknown, "묶기 전에는 지원하지 않는 게임")
            check(ScriptFolder.buildIfNeeded(src), "묶기 성공")
            check(RecipeDetector.detect(folder: src) == .mkxp, "묶은 뒤에는 RPG Maker 게임으로 봄")
            // 읽기 코드로 왕복 확인
            if let data = try? Data(contentsOf: src.appendingPathComponent("Data/Scripts.rxdata")),
               let code = RubyScriptScan.decodeScripts(data) {
                check(code.count == 6, "섹션 6개 \(code.count)")
                check(code.map(\.name) == ["Settings", "Game_Temp", "KoreanSupport", "PScreen_Pokedex", "NewMenu_Scene", "Misc"],
                      "번호 순서·이름에서 번호 떼기 \(code.map(\.name))")
                check(code.first?.code == "A = 1\n", "코드 그대로 \(code.first?.code ?? "nil")")
                check(code[2].code.contains("한국어"), "한국어 글자 왕복 \(code[2].code)")
            } else { check(false, "묶은 파일을 다시 읽지 못함") }
            // 악센트만 다른 같은 내용 파일은 한 번만 (한글 패치의 198_PokeWES.rb)
            put(src, "Data/Scripts/198_Pok\u{e9}WES.rb", "F = 6\n")
            put(src, "Data/Scripts/198_PokeWES.rb", "F = 6\n")
            check(ScriptFolder.rebuild(src), "다시 묶기")
            if let data = try? Data(contentsOf: src.appendingPathComponent("Data/Scripts.rxdata")),
               let code = RubyScriptScan.decodeScripts(data) {
                check(code.count == 7, "같은 내용 둘은 한 섹션 \(code.count)")
            } else { check(false, "다시 묶은 파일을 읽지 못함") }
            // 빙수가 묶은 게임에서는 "읽히지 않는 스크립트" 경고를 내지 않는다
            let dish2 = Dish(id: id, title: "Src", recipe: .mkxp, location: src, dataPathApp: "Src")
            let st = scratch.appendingPathComponent("p17/staged", isDirectory: true)
            for n in ["001_Settings.rb", "038_KoreanSupport.rb", "994_KoreanSpeed.rb"] { put(st, "Data/Scripts/\(n)", "x = 1") }
            let w = (try? Topping.plan(work: scratch.appendingPathComponent("p17"), staged: st, dish: dish2, sourceName: "kr.zip"))?.warnings ?? []
            check(!w.contains { $0.hasPrefix("패치의 스크립트가 이 게임에서는 읽히지 않아요") }, "묶어 주는 게임은 경고 없음 \(w)")
        }

        // 13) 최상위 @@ (Ruby 1.8 전용): 1.9 부터는 실행할 때 멈추므로 이런 게임은 옛 Ruby 로 돌려야 한다
        //     실측: Xenoverse 1.5.5 의 004_Win32API.rb 가 `if !$MKXP … else @@RGSSWINDOW=nil` 꼴이다
        do {
            let topLevel = RubyScriptScan.analyze([("Win32API", """
            if !$MKXP
              class Win32API
                @@RGSSWINDOW=nil
              end
            else
              @@RGSSWINDOW=nil
              def Win32API.find
                return @@RGSSWINDOW if @@RGSSWINDOW
              end
            end
            """)])
            check(topLevel.legacyCount >= 1 && topLevel.legacyOnly, "최상위 @@ 를 옛 Ruby 신호로 봄 \(topLevel.legacyCount) \(topLevel.legacyHits)")
            // 클래스·모듈 안의 @@ 는 신호가 아니다. `class << self` 를 세지 않으면 end 가 모듈을 닫아 잘못 잡힌다
            let inside = RubyScriptScan.analyze([("Graphics", """
            module Graphics
              @@transition = nil
              unless defined?(x)
                class << Graphics
                  alias a b
                end
              end
              def self.update
                @@transition = nil
              end
            end
            """)])
            check(inside.legacyCount == 0, "클래스·모듈 안의 @@ 는 신호 아님 \(inside.legacyHits)")
        }

        // 14) 합쳐진 스크립트가 폴더를 읽는 로더뿐인 게임(Essentials 꼴): 폴더의 .rb 까지 봐야 옛 Ruby 인 줄 안다
        //     실측: Xenoverse 1.5.5 는 Scripts.rxdata 가 1,074바이트짜리 `load_scripts_from_folder` 한 쪽뿐이다
        do {
            let g = scratch.appendingPathComponent("loader-game", isDirectory: true)
            put(g, "Game.ini", "[Game]\nLibrary=RGSS102E.dll\nScripts=Data\\Scripts.rxdata\nTitle=L\n")
            put(g, "Data/Scripts/004_Win32API.rb", "if !$MKXP\n  class Win32API\n  end\nelse\n  @@RGSSWINDOW=nil\nend\n")
            put(g, "Data/Scripts/005_Other.rb", "X = 1\n")
            // 로더 한 쪽짜리 Scripts.rxdata 를 손으로 만든다
            func str(_ bytes: [UInt8]) -> [UInt8] { [0x22] + ScriptFolder.wLong(bytes.count) + bytes }
            let body = ScriptFolder.zlib(Data("load_scripts_from_folder('Data/Scripts')\n".utf8))
            var pack = Data([0x04, 0x08, 0x5B])
            pack.append(contentsOf: ScriptFolder.wLong(1) + [0x5B] + ScriptFolder.wLong(3) + [0x69] + ScriptFolder.wLong(1))
            pack.append(contentsOf: str(Array("Main".utf8)))
            pack.append(contentsOf: str([UInt8](body)))
            try? pack.write(to: g.appendingPathComponent("Data/Scripts.rxdata"))
            if let r = RubyScriptScan.scan(folder: g) {
                check(r.legacyOnly && r.legacyCount >= 1, "로더 + 폴더 .rb 를 함께 보고 옛 Ruby 로 판단 \(r.legacyCount)/\(r.modernCount) \(r.legacyHits)")
            } else { check(false, "로더짜리 게임을 읽지 못함") }
            check(RubyProfile.detect(folder: g, rgss: .xp).ruby == "18", "이 게임은 Ruby 1.8 로 \(RubyProfile.detect(folder: g, rgss: .xp))")
        }

        NSLog("[Topping] selftest \(checks - fails)/\(checks) \(fails == 0 ? "OK" : "FAIL")")
    }
}
#endif
