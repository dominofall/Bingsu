import Foundation

/// 스크립트가 폴더로 나뉜 RPG Maker **소스 배포본**을 가져올 수 있게 한다.
///
/// 깃랩·깃허브에 올린 RPG Maker 프로젝트는 `Data/Scripts/` 에 `.rb` 파일을 번호 순서로 두고
/// 합쳐진 `Data/Scripts.rxdata` 는 올리지 않는다(RPG Maker 로 열어 저장할 때 만들어지는 파일이라서다).
/// 그런데 `Game.ini` 는 그 합쳐진 파일을 가리키므로, 엔진은 "스크립트가 없다"며 시작하지 못하고
/// 빙수도 가져올 때 "지원하지 않는 게임"으로 본다 (실측: gitlab.com/weedleteam/Xenoverse-Source, 2026-11-29).
///
/// 그래서 가져올 때 `.rb` 들을 번호 순서로 묶어 ini 가 가리키는 파일을 만들어 준다.
/// 형식은 RPG Maker 가 쓰는 것과 같다 — Marshal 4.8 의 `[[번호, 이름, zlib 코드], ...]` (`RubyScriptScan.decodeScripts` 의 역방향).
/// 게임 코드는 한 줄도 바꾸지 않는다. 만들어 둔 표시(`Data/.bingsu-scripts`)를 남겨, 패치가 `.rb` 를 바꾸면 다시 묶는다.
enum ScriptFolder {
    /// 묶었다는 표시. 이 파일이 있을 때만 다시 묶는다 (게임이 가져온 진짜 Scripts 파일을 덮지 않게)
    static let markerName = ".bingsu-scripts"
    static let maxFiles = 5_000
    static let maxBytes = 64 << 20

    /// ini 가 가리키는 스크립트 파일이 없고 `.rb` 폴더가 있으면 묶는다. 묶었으면 true
    @discardableResult
    static func buildIfNeeded(_ folder: URL) -> Bool {
        guard let plan = plan(folder), !FileManager.default.fileExists(atPath: plan.target.path) else { return false }
        return run(plan, folder: folder)
    }

    /// 이미 있어도 다시 묶는다 (패치로 `.rb` 가 바뀐 뒤). 빙수가 묶어 둔 게임에서만 한다
    @discardableResult
    static func rebuild(_ folder: URL) -> Bool {
        let marker = folder.appendingPathComponent("Data/\(markerName)")
        guard FileManager.default.fileExists(atPath: marker.path), let plan = plan(folder) else { return false }
        return run(plan, folder: folder)
    }

    /// 이 게임이 폴더로 나뉜 스크립트를 쓰는가 (가져올 때 판별용)
    static func looksLikeSource(_ folder: URL) -> Bool {
        guard let plan = plan(folder) else { return false }
        return !FileManager.default.fileExists(atPath: plan.target.path)
    }

    // MARK: - 안쪽

    private struct Plan {
        /// 만들 파일 (`Data/Scripts.rxdata`)
        let target: URL
        /// `.rb` 들 (번호 순서)
        let files: [URL]
    }

    private static func plan(_ folder: URL) -> Plan? {
        let fm = FileManager.default
        let top = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        // Game.ini 의 Scripts= (없으면 Data/Scripts.rxdata)
        var rel = "Data/Scripts.rxdata"
        if let ini = top.first(where: { $0.lowercased() == "game.ini" }),
           let s = RGSSProbe.iniFields(folder.appendingPathComponent(ini))["scripts"], !s.isEmpty {
            rel = s.replacingOccurrences(of: "\\", with: "/")
        }
        let target = folder.appendingPathComponent(rel)
        guard let comps = rel.split(separator: "/").last.map(String.init), comps.hasSuffix(".rxdata")
                || comps.hasSuffix(".rvdata") || comps.hasSuffix(".rvdata2") else { return nil }
        // `Data/Scripts.rxdata` 옆의 `Data/Scripts/` 폴더
        let dir = target.deletingPathExtension()
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        let rb = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .filter { $0.pathExtension.lowercased() == "rb" }
        guard rb.count >= 5, rb.count <= maxFiles else { return nil }
        let sorted = rb.sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: [.numeric, .caseInsensitive]) == .orderedAscending }
        return Plan(target: target, files: sorted)
    }

    private static func run(_ plan: Plan, folder: URL) -> Bool {
        let fm = FileManager.default
        var rows: [(id: Int, name: String, code: Data)] = []
        var total = 0
        var skipped = 0
        var prev: (num: String?, raw: Data)?
        for (i, f) in plan.files.enumerated() {
            guard let data = try? Data(contentsOf: f) else { continue }
            total += data.count
            guard total <= maxBytes else { NSLog("[ScriptFolder] 너무 큼, 멈춤 \(total)"); return false }
            let num = numberPrefix(f.lastPathComponent)
            // 번호가 같고 내용까지 같은 파일이 잇달아 있으면 뒤엣것은 건너뛴다
            // (한글 패치가 `198_PokéWES.rb` 를 악센트 빼고 `198_PokeWES.rb` 로 넣어 같은 코드가 두 벌 되는 경우)
            if let p = prev, let num, p.num == num, p.raw == data {
                skipped += 1
                continue
            }
            prev = (num, data)
            rows.append((i + 1, sectionName(f.lastPathComponent), zlib(data)))
        }
        guard !rows.isEmpty else { return false }
        var out = Data([0x04, 0x08, 0x5B])
        out.append(contentsOf: wLong(rows.count))
        for r in rows {
            out.append(contentsOf: [0x5B])
            out.append(contentsOf: wLong(3))
            out.append(0x69); out.append(contentsOf: wLong(r.id))
            out.append(contentsOf: wString(Array(r.name.utf8)))
            out.append(contentsOf: wString([UInt8](r.code)))
        }
        do {
            try fm.createDirectory(at: plan.target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try out.write(to: plan.target, options: .atomic)
            let marker = folder.appendingPathComponent("Data/\(markerName)")
            try? Data("\(rows.count)\n".utf8).write(to: marker)
        } catch {
            NSLog("[ScriptFolder] 쓰기 실패 \(error.localizedDescription)")
            return false
        }
        NSLog("[ScriptFolder] \(plan.target.lastPathComponent) 묶음: .rb \(plan.files.count)개 → 섹션 \(rows.count)개"
              + (skipped > 0 ? " (같은 내용 \(skipped)개 건너뜀)" : "") + " · \(out.count) 바이트")
        return true
    }

    /// `109_PScreen_Pokedex.rb` → `PScreen_Pokedex`
    static func sectionName(_ fileName: String) -> String {
        var s = fileName
        if s.lowercased().hasSuffix(".rb") { s = String(s.dropLast(3)) }
        if let r = s.range(of: #"^\d+[_\-\s]"#, options: .regularExpression) { s = String(s[r.upperBound...]) }
        return s
    }

    private static func numberPrefix(_ fileName: String) -> String? {
        guard let r = fileName.range(of: #"^\d+"#, options: .regularExpression) else { return nil }
        return String(fileName[r])
    }

    // MARK: Marshal 쓰기

    /// Ruby Marshal 의 정수 (w_long)
    static func wLong(_ n: Int) -> [UInt8] {
        if n == 0 { return [0] }
        if n > 0, n < 123 { return [UInt8(n + 5)] }
        if n < 0, n > -124 { return [UInt8(bitPattern: Int8(n - 5))] }
        var x = n
        var body: [UInt8] = []
        for k in 1...4 {
            body.append(UInt8(x & 0xFF))
            x >>= 8
            if x == 0 { return [UInt8(k)] + body }
            if x == -1 { return [UInt8(bitPattern: Int8(-k))] + body }
        }
        return [4] + body
    }

    private static func wString(_ bytes: [UInt8]) -> [UInt8] {
        [0x22] + wLong(bytes.count) + bytes
    }

    /// zlib 스트림(헤더 2바이트 + deflate + adler32). 애플의 `.zlib` 은 헤더 없는 deflate 라 직접 감싼다
    static func zlib(_ raw: Data) -> Data {
        guard let deflated = try? (raw as NSData).compressed(using: .zlib) as Data else { return Data() }
        var out = Data([0x78, 0x9C])
        out.append(deflated)
        let a = adler32(raw)
        out.append(contentsOf: [UInt8((a >> 24) & 0xFF), UInt8((a >> 16) & 0xFF), UInt8((a >> 8) & 0xFF), UInt8(a & 0xFF)])
        return out
    }

    static func adler32(_ data: Data) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        return (b << 16) | a
    }
}
