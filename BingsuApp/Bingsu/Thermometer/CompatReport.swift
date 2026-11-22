import Foundation

/// 호환 보고서: 흉내 계층(Node·Electron·NW.js)에 없는 기능을 게임이 쓰려던 기록. 명세 docs/engines/IMPLEMENTATION-web3.md §4.1.
///
/// 주입 스크립트가 `bowl` `{ event: "compat", msg }` 로 보낸 글자(게임이 보낸 것이라 믿지 않음)를 짧은 이름 하나로 바꾼다:
/// `require:child_process`, `addon:steamworks`, `electron:BrowserView`, `nw:Window.capturePage`, `node:fs.watch` …
/// 게임 코드·경로·주소·사용자 정보는 넣지 않는다. 바꿀 수 없는 글자는 버린다(nil).
enum CompatReport {
    /// 한 항목 (성능 기록 파일에 같이 둔다, `PerfRecord.compat`)
    struct Item: Codable, Equatable, Identifiable {
        var key: String
        /// 이 기능을 쓰려던 실행 수 (한 번 켤 때 한 번만 센다)
        var count: Int
        var first: Date
        var last: Date
        var id: String { key }
    }

    static let maxItems = 100

    /// 짧은 이름에 쓸 수 있는 글자 (영문·숫자·`_.$#-` 와 괄호·공백 조금)
    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.$#-()' ")

    private static func clean(_ s: Substring, max: Int = 60) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= max, t.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return t
    }

    /// 주입 스크립트의 글자 → 짧은 이름. 예전 글자 모양(`require('x')`·`native addon /app/x.node`·`electron.X`·`second BrowserWindow` …)도 받는다
    static func key(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count <= 200 else { return nil }
        // 이미 짧은 이름 (nw:Window.capturePage 등)
        for p in ["nw:", "electron:", "node:", "require:", "addon:"] where s.hasPrefix(p) {
            return clean(s.dropFirst(p.count)).map { p + $0 }
        }
        // require('x') · require('x') in sandbox
        if s.hasPrefix("require('"), let end = s.range(of: "')") {
            let name = s[s.index(s.startIndex, offsetBy: 9)..<end.lowerBound]
            let rest = s[end.upperBound...].trimmingCharacters(in: .whitespaces)
            // 상대·절대 경로는 이름을 넣지 않는다 (게임 안 파일 이름)
            if name.hasPrefix(".") || name.hasPrefix("/") || name.contains("\\") { return rest == "in sandbox" ? "require:파일(sandbox)" : "require:파일" }
            guard let n = clean(name.replacingOccurrences(of: "node:", with: "")[...], max: 60) else { return nil }
            return "require:" + n + (rest == "in sandbox" ? "(sandbox)" : "")
        }
        // native addon /app/native/steam.node → addon:steam
        if s.hasPrefix("native addon ") {
            let file = s.dropFirst(13).split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
            let base = file.lowercased().hasSuffix(".node") ? String(file.dropLast(5)) : file
            return clean(base[...], max: 40).map { "addon:" + $0 } ?? "addon:?"
        }
        if s == "second BrowserWindow" { return "electron:BrowserWindow(두 번째 창)" }
        if s.hasPrefix("loadURL ") { return "electron:loadURL(다른 주소)" }
        if s.hasPrefix("loadFile other page") { return "electron:loadFile(다른 화면)" }
        if s.hasPrefix("ES module") { return "node:ES module" }
        if s.hasPrefix("second preload") { return "electron:preload(두 번째)" }
        if s.hasPrefix("nodeIntegration hint differs") { return nil }   // 빙수 쪽 판별 기록이지 게임이 쓰려던 기능이 아님
        if s == "fs write outside save folder" { return "node:fs.write(게임 폴더)" }
        // fs.watch · fs.promises.open
        if s.hasPrefix("fs.") { return clean(s[...]).map { "node:" + $0 } }
        // new BrowserView · new electron.X
        if s.hasPrefix("new ") {
            let name = s.dropFirst(4).replacingOccurrences(of: "electron.", with: "")
            return clean(name[...]).map { "electron:new " + $0 }
        }
        // electron.desktopCapturer.getSources() · webContents.print · dialog.showOpenDialog · app.setPath userData · contextBridge.exposeInIsolatedWorld
        var e = s
        if e.hasPrefix("electron.") { e.removeFirst(9) }
        // "app.setPath userData" 같은 뒤 설명은 첫 낱말만
        if let sp = e.firstIndex(of: " ") { e = String(e[..<sp]) }
        return clean(e[...]).map { "electron:" + $0 }
    }

    /// 목록에 한 번 더한다 (있으면 횟수만). 오래된 것부터 지워 100개까지
    static func add(_ key: String, to list: inout [Item], now: Date = Date()) {
        if let i = list.firstIndex(where: { $0.key == key }) {
            list[i].count += 1; list[i].last = now
        } else {
            list.append(Item(key: key, count: 1, first: now, last: now))
        }
        if list.count > maxItems {
            list.sort { $0.last < $1.last }
            list.removeFirst(list.count - maxItems)
        }
    }

    /// "복사" 단추의 글자 (Q&A 에 붙여 넣기용). 게임 제목·기기·앱 버전과 항목들
    @MainActor static func text(title: String, items: [Item]) -> String {
        var lines = ["게임이 쓰려던 기능 — \(title)", "\(PerfLogStore.deviceModel) · \(PerfLogStore.osVersion) · 빙수 \(PerfLogStore.appVersion)"]
        for i in items.sorted(by: { $0.last > $1.last }) { lines.append("- \(i.key) (\(i.count)번)") }
        return lines.joined(separator: "\n")
    }
}
