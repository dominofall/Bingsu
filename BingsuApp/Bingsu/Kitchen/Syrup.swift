import Foundation
import CryptoKit

/// 시럽: 게임별 보정 값. 자동으로 못 맞추는 것을 코드가 아니라 파일로 맞춘다. 명세 docs/engines/IMPLEMENTATION-web3.md §4.2,
/// 형식 설명은 docs/compat/README.md.
///
/// - 앱에 묶어 싣는 파일: `Resources/Compat/<아무 이름>.json` = `{ "match": {…}, "values": {…} }` (`SyrupShelf.library`)
/// - 게임 zip 안의 `bingsu.json` 에 `values` 가 있으면 가져올 때 그대로 옮겨 두고, 그것이 앱의 파일보다 우선한다(필수 아님)
/// - 사용자가 이 게임 설정에서 바꾼 값은 둘 다보다 우선한다 (읽는 곳: `DishPrefs`·`BowlContainerView` 의 기본값 자리)
///
/// 파일은 저장소에 PR 로 들어오는 외부 데이터이고 게임 zip 의 것은 더더욱 믿지 않는다: 아는 키·값만 받고 나머지는 무시하고 로그만 남긴다.
struct Syrup: Equatable {
    enum Orientation: String { case landscape, portrait, auto }
    /// pad = 가상 패드, pointer = 터치(손가락 → 마우스), both = 터치 + 가상 패드도 처음부터 보임
    enum Input: String { case pad, pointer, both }
    /// 해상도 힌트 (§5): 배율 상한(1~3) 또는 도트 게임(정수 배율)
    enum RenderHint: Equatable { case cap(Double), pixel }

    var orientation: Orientation?
    var inputStyle: Input?
    /// 키 줄에 넣을 키 (`KeyboardEvent.code`)
    var keyStrip: [String]?
    /// 프레임 제한 자동일 때의 값 (30 이면 30, 60 이면 제한 없음)
    var fpsCap: Int?
    var renderScale: RenderHint?
    /// 이 게임 설정·일시정지 화면에서 숨길 항목 (`Syrup.hideable`)
    var hideSettings: Set<String> = []

    static let none = Syrup()
    /// 숨길 수 있는 항목 이름
    static let hideable: Set<String> = ["inputStyle", "keyStrip", "pixelSharp", "fps", "quality"]

    var isEmpty: Bool { self == .none }

    /// `values` 객체를 읽는다. 모르는 키·잘못된 값은 버리고 `ignored` 에 이름을 모은다
    static func parse(_ v: [String: Any], ignored: inout [String]) -> Syrup {
        var s = Syrup()
        for (k, raw) in v {
            switch k {
            case "orientation":
                if let o = (raw as? String).flatMap(Orientation.init(rawValue:)) { s.orientation = o } else { ignored.append(k) }
            case "inputStyle":
                if let i = (raw as? String).flatMap(Input.init(rawValue:)) { s.inputStyle = i } else { ignored.append(k) }
            case "keyStrip":
                // 키 줄은 6개까지 (StrawKeys.pick 과 같게)
                if let keys = StrawKeys.sanitize(raw as? [Any]), !keys.isEmpty { s.keyStrip = Array(keys.prefix(6)) } else { ignored.append(k) }
            case "fpsCap":
                if let n = (raw as? NSNumber)?.intValue, n == 30 || n == 60 { s.fpsCap = n } else { ignored.append(k) }
            case "renderScale":
                if let t = raw as? String, t == "pixel" { s.renderScale = .pixel }
                else if let n = (raw as? NSNumber)?.doubleValue, n.isFinite, (1...3).contains(n) { s.renderScale = .cap(n) }
                else { ignored.append(k) }
            case "hideSettings":
                if let a = raw as? [Any] {
                    let names = a.compactMap { $0 as? String }
                    s.hideSettings = Set(names.filter(hideable.contains))
                    if names.count != s.hideSettings.count { ignored.append(k + "(일부)") }
                } else { ignored.append(k) }
            default:
                ignored.append(String(k.prefix(40)))
            }
        }
        return s
    }

    /// 이 값(우선) 위에 빈 자리만 `base` 로 채운다
    func over(_ base: Syrup) -> Syrup {
        Syrup(orientation: orientation ?? base.orientation, inputStyle: inputStyle ?? base.inputStyle, keyStrip: keyStrip ?? base.keyStrip,
              fpsCap: fpsCap ?? base.fpsCap, renderScale: renderScale ?? base.renderScale,
              hideSettings: hideSettings.isEmpty ? base.hideSettings : hideSettings)
    }

    func hides(_ item: String) -> Bool { hideSettings.contains(item) }
}

/// 보정 파일 하나 (`match` + `values`)
struct SyrupCard: Equatable {
    struct Match: Equatable {
        /// package.json 의 name (Electron·NW.js·MV·MZ)
        var packageName: String?
        /// 게임 목록에 보이는 제목 (가져올 때 정한 것)
        var title: String?
        /// 주소로 넣은 웹 게임의 호스트 (하위 도메인 포함)
        var host: String?
        /// 게임 폴더 안에 있어야 하는 파일 (상대 경로)
        var files: [String] = []
        /// 파일 → SHA-256 (소문자 16진수)
        var hashes: [String: String] = [:]

        var isEmpty: Bool { packageName == nil && title == nil && host == nil && files.isEmpty && hashes.isEmpty }
    }

    var name: String
    var match: Match
    var values: Syrup

    /// 파일 내용 → 카드. 판별 규칙이 하나도 없거나 values 가 비면 nil
    static func parse(_ data: Data, name: String, log: (String) -> Void = { NSLog("[Syrup] %@", $0) }) -> SyrupCard? {
        guard data.count <= 64 * 1024, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let m = o["match"] as? [String: Any], let v = o["values"] as? [String: Any] else { log("\(name): 읽지 못함"); return nil }
        var match = Match()
        match.packageName = (m["packageName"] as? String).flatMap { $0.isEmpty || $0.count > 200 ? nil : $0 }
        match.title = (m["title"] as? String).flatMap { $0.isEmpty || $0.count > 200 ? nil : $0 }
        match.host = (m["host"] as? String).flatMap { $0.isEmpty || $0.count > 200 ? nil : $0.lowercased() }
        match.files = ((m["files"] as? [Any]) ?? []).compactMap { ($0 as? String).flatMap(RedBeanProbe.cleanRelative) }.prefix(10).map { $0 }
        for (f, h) in ((m["hashes"] as? [String: Any]) ?? [:]).prefix(5) {
            guard let rel = RedBeanProbe.cleanRelative(f), let hex = (h as? String)?.lowercased(), hex.count == 64,
                  hex.allSatisfy({ $0.isHexDigit }) else { continue }
            match.hashes[rel] = hex
        }
        guard !match.isEmpty else { log("\(name): match 가 비어 버림"); return nil }
        var ignored: [String] = []
        let values = Syrup.parse(v, ignored: &ignored)
        if !ignored.isEmpty { log("\(name): 모르는 값 무시 \(ignored.sorted().joined(separator: ","))") }
        guard !values.isEmpty else { log("\(name): values 가 비어 버림"); return nil }
        return SyrupCard(name: name, match: match, values: values)
    }

    /// 이 게임에 맞는가 (적힌 규칙이 모두 맞아야 함). `packageName` 은 게임 폴더의 package.json name
    func matches(title: String, packageName: String?, host: String?, folder: URL?) -> Bool {
        if let p = match.packageName, p != packageName { return false }
        if let t = match.title, t != title { return false }
        if let h = match.host {
            guard let host = host?.lowercased(), host == h || host.hasSuffix("." + h) else { return false }
        }
        if !match.files.isEmpty || !match.hashes.isEmpty {
            guard let folder else { return false }
            for f in match.files where !FileManager.default.fileExists(atPath: folder.appendingPathComponent(f).path) { return false }
            for (f, want) in match.hashes where SyrupShelf.sha256(folder.appendingPathComponent(f)) != want { return false }
        }
        return true
    }
}

/// 보정 파일 모음과 게임별 결과
enum SyrupShelf {
    /// 앱에 묶은 파일 (`Compat/*.json`, 이름 순)
    static let library: [SyrupCard] = load(from: Bundle.main.url(forResource: "Compat", withExtension: nil))

    static func load(from dir: URL?) -> [SyrupCard] {
        guard let dir, let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension.lowercased() == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.prefix(500)
            .compactMap { f in (try? Data(contentsOf: f)).flatMap { SyrupCard.parse($0, name: f.lastPathComponent) } }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Syrup] = [:]

    /// 이 게임의 보정 값: 게임 zip 의 bingsu.json `values` → 앱의 파일(처음 맞는 것). 게임마다 한 번 계산해 둔다
    static func forDish(_ dish: Dish) -> Syrup {
        lock.lock(); if let hit = cache[dish.id] { lock.unlock(); return hit }; lock.unlock()
        let s = compute(dish, library: library)
        lock.lock(); cache[dish.id] = s; lock.unlock()
        if !s.isEmpty { NSLog("[Syrup] \(dish.id): \(describe(s))") }
        return s
    }

    /// 게임을 다시 가져오면(업데이트) 다시 계산하게 지운다
    static func forget(_ id: String) { lock.lock(); cache[id] = nil; lock.unlock() }

    static func compute(_ dish: Dish, library: [SyrupCard]) -> Syrup {
        let folder: URL? = dish.isRemote ? nil : dish.location
        let pkgName = folder.flatMap { packageName($0) ?? (dish.gameRoot != $0 ? packageName(dish.gameRoot) : nil) }
        let bundled = library.first { $0.matches(title: dish.title, packageName: pkgName, host: dish.isRemote ? dish.location.host : nil, folder: folder) }?.values ?? .none
        return (folder.map(ownValues) ?? .none).over(bundled)
    }

    /// 가져올 때 옮겨 둔 게임 자신의 values (bingsu.json 의 `values`)
    static func ownValues(_ folder: URL) -> Syrup {
        guard let m = MVMZProbe.json(folder, Delivery.manifestName), let v = m["values"] as? [String: Any] else { return .none }
        var ignored: [String] = []
        let s = Syrup.parse(v, ignored: &ignored)
        if !ignored.isEmpty { NSLog("[Syrup] 게임 bingsu.json: 모르는 값 무시 \(ignored.sorted().joined(separator: ","))") }
        return s
    }

    private static func packageName(_ folder: URL) -> String? {
        (MVMZProbe.json(folder, "package.json")?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// 파일 SHA-256 (64MB 넘으면 nil)
    static func sha256(_ url: URL) -> String? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 64 * 1024 * 1024,
              let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    static func describe(_ s: Syrup) -> String {
        var out: [String] = []
        if let o = s.orientation { out.append("orientation=\(o.rawValue)") }
        if let i = s.inputStyle { out.append("input=\(i.rawValue)") }
        if let k = s.keyStrip { out.append("keys=\(k.joined(separator: ","))") }
        if let f = s.fpsCap { out.append("fps=\(f)") }
        switch s.renderScale { case .cap(let n)?: out.append("scale≤\(n)"); case .pixel?: out.append("scale=pixel"); case nil: break }
        if !s.hideSettings.isEmpty { out.append("hide=\(s.hideSettings.sorted().joined(separator: ","))") }
        return out.joined(separator: " ")
    }
}
