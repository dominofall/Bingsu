#if DEBUG
import Foundation

/// 디버그 자가 테스트 (`BINGSU_SELFTEST=1`, 앱을 켤 때 한 번). 결과는 `[Syrup] selftest …` 로그. 명세 IMPLEMENTATION-web3.md §6·§8.
/// - 일반 NW.js·sandbox preload 판별 (`tools/compat-fixtures/`, 소스 경로에서 읽는다. 시뮬레이터에서만)
/// - 호환 보고서 짧은 이름, 목록 100개·횟수
/// - 보정 파일 읽기·맞추기·우선순위
/// - 화질 배율 표, 발열 사다리, 가짜 발열 순서
enum SyrupSelfTest {
    static func run() {
        var fails = 0, checks = 0
        func check(_ c: Bool, _ what: String) { checks += 1; if !c { fails += 1; NSLog("[Syrup] selftest FAIL \(what)") } }

        // ---- 호환 보고서 짧은 이름 ----
        let keys: [(String, String?)] = [
            ("require('child_process')", "require:child_process"),
            ("require('node:net')", "require:net"),
            ("require('./lib/x')", "require:파일"),
            ("require('fs') in sandbox", "require:fs(sandbox)"),
            ("native addon /app/native/steamworks.node", "addon:steamworks"),
            ("electron.BrowserView", "electron:BrowserView"),
            ("electron.desktopCapturer.getSources()", "electron:desktopCapturer.getSources()"),
            ("new electron.BrowserView", "electron:new BrowserView"),
            ("second BrowserWindow", "electron:BrowserWindow(두 번째 창)"),
            ("loadURL https://example.com/secret?token=1", "electron:loadURL(다른 주소)"),
            ("loadFile other page /app/a/b.html", "electron:loadFile(다른 화면)"),
            ("app.setPath userData", "electron:app.setPath"),
            ("fs.watch", "node:fs.watch"),
            ("fs write outside save folder", "node:fs.write(게임 폴더)"),
            ("nw:Window.capturePage", "nw:Window.capturePage"),
            ("nw:App.<script>", nil),
            ("nodeIntegration hint differs (false at runtime)", nil),
            ("", nil),
            ("electron.\u{0}evil", nil),
            ("C:\\Users\\name\\x", nil),
        ]
        for (raw, want) in keys { check(CompatReport.key(raw) == want, "compat key \(raw) → \(want ?? "nil") (got \(CompatReport.key(raw) ?? "nil"))") }
        var list: [CompatReport.Item] = []
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        CompatReport.add("require:net", to: &list, now: t0)
        CompatReport.add("require:net", to: &list, now: t0.addingTimeInterval(10))
        check(list.count == 1 && list[0].count == 2 && list[0].first == t0, "같은 항목은 횟수만")
        for i in 0..<120 { CompatReport.add("electron:x\(i)", to: &list, now: t0.addingTimeInterval(Double(100 + i))) }
        check(list.count == CompatReport.maxItems && !list.contains { $0.key == "require:net" } && list.contains { $0.key == "electron:x119" }, "100개까지, 오래된 것부터 지움")

        // ---- 보정 파일 ----
        let good = #"{"match":{"packageName":"p","files":["data/a.json"]},"values":{"orientation":"landscape","fpsCap":30,"keyStrip":["Space","Nope","KeyS"],"renderScale":2,"hideSettings":["fps","bogus"],"what":1}}"#
        let card = SyrupCard.parse(Data(good.utf8), name: "t", log: { _ in })
        check(card?.values.orientation == .landscape && card?.values.fpsCap == 30 && card?.values.keyStrip == ["Space", "KeyS"]
              && card?.values.renderScale == .cap(2) && card?.values.hideSettings == ["fps"], "보정 파일 읽기 \(String(describing: card?.values))")
        check(SyrupCard.parse(Data(#"{"match":{},"values":{"fpsCap":30}}"#.utf8), name: "e", log: { _ in }) == nil, "빈 match 거부")
        check(SyrupCard.parse(Data(#"{"match":{"title":"x"},"values":{"fpsCap":45}}"#.utf8), name: "e", log: { _ in }) == nil, "모르는 값만 있으면 거부")
        check(SyrupCard.parse(Data(#"{"match":{"files":["../etc/passwd"]},"values":{"fpsCap":30}}"#.utf8), name: "e", log: { _ in }) == nil, "폴더 밖 파일 match 거부")
        let pixel = SyrupCard.parse(Data(#"{"match":{"host":"Example.com"},"values":{"renderScale":"pixel","inputStyle":"both"}}"#.utf8), name: "h", log: { _ in })
        check(pixel?.matches(title: "x", packageName: nil, host: "play.example.com", folder: nil) == true
              && pixel?.matches(title: "x", packageName: nil, host: "badexample.com", folder: nil) == false, "host 맞추기")
        var ignored: [String] = []
        let own = Syrup.parse(["fpsCap": 60], ignored: &ignored)
        let merged = own.over(card!.values)
        check(merged.fpsCap == 60 && merged.orientation == .landscape, "게임 bingsu.json 값이 앱 파일보다 우선")
        check(Syrup.parse(["inputStyle": "both"], ignored: &ignored).inputStyle == .both, "both")
        check(!SyrupShelf.library.isEmpty, "앱에 묶은 보정 파일 \(SyrupShelf.library.count)개")

        // ---- 화질 배율 (§5-1) ----
        check(Quality.high.renderScale(device: 3) == nil && Quality.medium.renderScale(device: 3) == 2 && Quality.low.renderScale(device: 3) == 1.5,
              "iPhone 배율 높음·보통·낮음 = 3·2·1.5")
        check(Quality.high.renderScale(device: 2) == nil && Quality.medium.renderScale(device: 2) == nil && Quality.low.renderScale(device: 2) == 1.5,
              "iPad 배율 높음·보통·낮음 = 2·2·1.5")
        check(Quality.low.renderScale(device: 3, pixel: true) == 1 && Quality.medium.renderScale(device: 3, pixel: true) == 2, "도트 게임 정수 배율")
        check(Quality.high.renderScale(device: 3, extraCap: 2) == 2 && Quality.low.renderScale(device: 1) == nil, "보정 상한·기기가 더 작으면 그대로")
        check(Quality.high.lower == .medium && Quality.low.lower == nil, "한 단계 낮은 화질")

        // ---- 발열 사다리 (§5-3) ----
        var l = HeatLadder(steps: [.fps, .resolution])
        let s = Date(timeIntervalSince1970: 0)
        check(l.update(thermal: 1, now: s) == nil && l.update(thermal: 1, now: s.addingTimeInterval(59)) == nil, "fair 1분 전에는 그대로")
        check(l.update(thermal: 1, now: s.addingTimeInterval(60)) == .down(.fps), "fair 1분 → 프레임")
        check(l.update(thermal: 1, now: s.addingTimeInterval(90)) == nil && l.update(thermal: 1, now: s.addingTimeInterval(120)) == .down(.resolution), "다시 1분 → 해상도")
        check(l.update(thermal: 2, now: s.addingTimeInterval(500)) == nil && l.level == 2, "끝까지 내리면 그대로")
        check(l.update(thermal: 0, now: s.addingTimeInterval(600)) == nil && l.update(thermal: 0, now: s.addingTimeInterval(779)) == nil, "nominal 3분 전에는 그대로")
        check(l.update(thermal: 0, now: s.addingTimeInterval(780)) == .up(.resolution), "nominal 3분 → 해상도 되돌림")
        check(l.update(thermal: 1, now: s.addingTimeInterval(800)) == nil && l.update(thermal: 0, now: s.addingTimeInterval(810)) == nil
              && l.update(thermal: 0, now: s.addingTimeInterval(989)) == nil, "fair 가 끼면 3분을 다시 센다")
        check(l.update(thermal: 0, now: s.addingTimeInterval(990)) == .up(.fps) && l.level == 0, "다시 3분 → 프레임 되돌림")
        var sv = HeatLadder(steps: [.fps, .resolution])
        check(sv.update(thermal: 2, now: s) == .down(.fps), "serious → 바로 30")
        var only = HeatLadder(steps: [.resolution])
        check(only.update(thermal: 2, now: s) == nil && only.update(thermal: 2, now: s.addingTimeInterval(60)) == .down(.resolution), "프레임을 고른 게임은 해상도만, 1분 뒤")
        // 웹 프로세스가 꺼진 이유 어림 (빌드 64, Thermometer/MemoryWatch.swift)
        check(RestartCause.guess(hidden: true, recentWarnings: 3, gaugeMB: 2000, limitMB: 1000) == .background, "cause: hidden wins")
        check(RestartCause.guess(hidden: false, recentWarnings: 1, gaugeMB: nil, limitMB: nil) == .memory, "cause: warning → memory")
        check(RestartCause.guess(hidden: false, recentWarnings: 0, gaugeMB: 1200, limitMB: 1000) == .memory, "cause: gauge over → memory")
        check(RestartCause.guess(hidden: false, recentWarnings: 0, gaugeMB: 300, limitMB: 1000) == .unknown, "cause: gauge under → unknown")
        check(RestartCause.guess(hidden: false, recentWarnings: 0, gaugeMB: nil, limitMB: nil) == .unknown, "cause: no clue → unknown")
        var none = HeatLadder(steps: [])
        check(none.update(thermal: 3, now: s) == nil && none.update(thermal: 3, now: s.addingTimeInterval(600)) == nil, "둘 다 고른 게임은 건드리지 않음")
        check(FakeHeat.plan("30").map(\.at) == [30, 60] && FakeHeat.plan("30").map(\.state) == [.serious, .nominal], "가짜 발열 숫자")
        check(FakeHeat.plan("nominal@80,fair@5,bogus@1").map(\.state) == [.fair, .nominal], "가짜 발열 순서")

        // ---- 판별 (시험용 게임) ----
        let fixtures = DevEnv["BINGSU_FIXTURES"].map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("tools/compat-fixtures")
        if FileManager.default.fileExists(atPath: fixtures.path) {
            func probe(_ name: String) -> RedBeanProbe.Result? {
                let f = fixtures.appendingPathComponent(name)
                guard RecipeDetector.detect(folder: f) == .electron, case .success(let r)? = RedBeanProbe.probe(folder: f) else { return nil }
                return r
            }
            let nw = probe("nwjs-plain")
            check(nw?.info.nw == true && nw?.info.entry == "index.html" && nw?.info.backgroundScript == nil && nw?.info.nodeIntegration == true
                  && nw?.title == "빙수 시험 NW" && nw?.packageName == "bingsu-fixture-nwjs", "NW.js 판별 \(String(describing: nw?.info))")
            check(nw.map { ElectronInfo(manifest: $0.info.manifest) == $0.info } == true, "NW.js bingsu.json 왕복")
            check(nw?.keys.contains("Space") == true && nw?.keys.contains("KeyS") == true, "NW.js 키 \(nw?.keys ?? [])")
            let heat = probe("heat-lab")
            check(heat?.info.nw == true && heat?.title == "빙수 시험 발열", "heat-lab 판별")
            let sb = probe("electron-preload-sandbox")
            check(sb?.info.nw == false && sb?.info.sandbox == true && sb?.info.contextIsolation == true && sb?.info.preload == "src/preload.js",
                  "sandbox preload 판별 \(String(describing: sb?.info))")
            check(sb.map { ElectronInfo(manifest: $0.info.manifest) == $0.info } == true, "sandbox bingsu.json 왕복")
            let miss = probe("compat-missing")
            check(miss?.info.nw == false && miss?.info.nodeIntegration == true && miss?.info.contextIsolation == false
                  && miss?.info.nativeAddons == ["native/fake.node"], "compat-missing 판별 \(String(describing: miss?.info))")
            // 예전 Electron 시험 게임은 NW.js 로 보지 않는다
            check(probe("electron-node")?.info.nw == false && probe("electron-preload")?.info.nw == false, "Electron 은 NW.js 아님")
            // 시험용 보정 파일이 nwjs-plain 에 맞는다
            let fx = SyrupShelf.library.first { $0.matches(title: "빙수 시험 NW", packageName: "bingsu-fixture-nwjs", host: nil, folder: fixtures.appendingPathComponent("nwjs-plain")) }
            check(fx?.values.orientation == .landscape && fx?.values.fpsCap == 30 && fx?.values.keyStrip?.first == "Space", "시험용 보정 파일 맞추기")
            check(SyrupShelf.library.first { $0.matches(title: "x", packageName: "bingsu-fixture-nwjs", host: nil, folder: fixtures.appendingPathComponent("heat-lab")) } == nil,
                  "파일이 없으면 안 맞음")
        } else {
            NSLog("[Syrup] selftest fixtures not found at \(fixtures.path) (skipped)")
        }

        NSLog("[Syrup] selftest \(fails == 0 ? "OK" : "FAIL") checks=\(checks) fails=\(fails)")
    }
}
#endif
