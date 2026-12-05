import Foundation

/// 얼음 단지: 웹 게임의 **웹 저장소**(save.json 이 담지 않는 localStorage 키 + IndexedDB)를 한 파일로 담는다.
/// `Saves/<게임>/webstore.json` — save.json(레조넌스 PC 백업과 같은 모양의 localStorage 묶음)은 건드리지 않는다.
///
/// - 대상: 기기 안에서 도는 웹·Electron 게임만. **원격 웹 게임은 대상이 아니다**(로그인 토큰이 파일로 새지 않게, PLAN 8.2).
/// - 기기 안 백업·내보내기는 늘 무료, 클라우드로 **올리는 것만** `Plus` 를 거친다 (PLAN 9.0a).
/// - 웹 쪽에서 온 값은 믿지 않는다: 형식·크기만 보고 그대로 담고, 되돌릴 때는 그 게임의 웹뷰 안에만 쓴다.
enum IceJar {
    static let format = "bingsu-webstore"
    static let version = 1
    /// save.json 과 같은 상한
    static let maxBytes = Freezer.maxBytes
    static let fileName = "webstore.json"
    /// 백업 폴더에서 save 백업과 짝을 이루는 파일 이름 끝 (`<백업 이름>.web.json`)
    static let backupSuffix = ".web.json"
    /// 웹뷰 안에 두는 "마지막으로 맞춘 webstore.json 시각" 표식
    static let markerKey = "__bingsuWebAt"

    static func file(for dish: Dish) -> URL {
        Freezer(dish: dish).directory.appendingPathComponent(fileName)
    }

    // MARK: 쓰기

    /// 웹뷰가 보낸 묶음(`at`·`local`·`idb`)을 검사해 파일로 쓴다. 쓴 시각(ms)을 돌려준다
    @discardableResult
    static func save(_ body: [String: Any], for dish: Dish) -> Double? {
        guard !dish.isRemote else { return nil }
        guard let at = (body["at"] as? NSNumber)?.doubleValue, at.isFinite, at > 0, at < 1e15 else { return nil }
        let local = (body["local"] as? [String: String]) ?? [:]
        let idb = (body["idb"] as? [[String: Any]]) ?? []
        guard !local.isEmpty || !idb.isEmpty else { return nil }
        let payload: [String: Any] = ["format": format, "version": version,
                                      "savedAt": at.rounded(), "local": local, "idb": idb]
        // JSON 으로 만들어지지 않는 값(함수·NaN 등)이 섞였으면 여기서 걸린다
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else {
            NSLog("[IceJar] \(dish.dataPathApp): 웹 저장소 묶음이 JSON 이 아니라 버림"); return nil
        }
        guard data.count <= maxBytes else {
            NSLog("[IceJar] \(dish.dataPathApp): 웹 저장소가 너무 커서 버림 (\(data.count / 1024)KB)"); return nil
        }
        do { try data.write(to: file(for: dish), options: .atomic) } catch {
            NSLog("[IceJar] \(dish.dataPathApp): 웹 저장소 쓰기 실패"); return nil
        }
        return at.rounded()
    }

    // MARK: 읽기

    /// 되돌려 넣을 묶음. 웹뷰에 그대로 넣을 JSON 글자와 그 시각
    static func load(for dish: Dish) -> (json: String, savedAt: Double)? {
        let url = file(for: dish)
        guard let data = try? Data(contentsOf: url), data.count <= maxBytes,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["format"] as? String == format,
              ((obj["version"] as? NSNumber)?.intValue ?? 0) <= version,
              let at = (obj["savedAt"] as? NSNumber)?.doubleValue, at.isFinite else { return nil }
        let local = (obj["local"] as? [String: String]) ?? [:]
        let idb = (obj["idb"] as? [[String: Any]]) ?? []
        guard !local.isEmpty || !idb.isEmpty else { return nil }
        let payload: [String: Any] = ["at": at, "local": local, "idb": idb]
        guard JSONSerialization.isValidJSONObject(payload),
              let out = try? JSONSerialization.data(withJSONObject: payload),
              let s = String(data: out, encoding: .utf8) else { return nil }
        return (s, at)
    }

    // MARK: 백업

    /// save 백업(`<이름>.json`) 옆에 웹 저장소를 같은 이름으로 둔다 (`<이름>.web.json`)
    static func freeze(alongside backup: URL, for dish: Dish) {
        let src = file(for: dish)
        guard FileManager.default.fileExists(atPath: src.path) else { return }
        let dest = pair(of: backup)
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.copyItem(at: src, to: dest)
    }

    /// 그 백업의 짝 파일 자리 (`2026-11-24 1930.json` → `2026-11-24 1930.web.json`)
    static func pair(of backup: URL) -> URL {
        backup.deletingPathExtension().appendingPathExtension("web").appendingPathExtension("json")
    }

    /// 짝 파일인가 (`<이름>.web.json`)
    static func isPair(_ name: String) -> Bool { name.hasSuffix(backupSuffix) }

    /// 그 백업 파일의 이름(시각) — save 백업이든 웹 짝이든 같은 이름이 나온다
    static func stamp(of url: URL) -> String {
        let n = url.lastPathComponent
        return isPair(n) ? String(n.dropLast(backupSuffix.count)) : url.deletingPathExtension().lastPathComponent
    }

    /// 웹 저장소만 쓰는 게임의 백업: save 백업 없이 짝 파일만 남긴다
    @discardableResult
    static func freezeAlone(stamp name: String, for dish: Dish) -> URL? {
        let src = file(for: dish)
        guard FileManager.default.fileExists(atPath: src.path) else { return nil }
        let dir = Freezer(dish: dish).backupsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(name + backupSuffix)
        try? FileManager.default.removeItem(at: dest)
        return (try? FileManager.default.copyItem(at: src, to: dest)) != nil ? dest : nil
    }

    /// 짝 파일 하나를 지금 웹 저장소로 되돌린다 (백업 목록에서 고른 것). 파일은 믿지 않고 형식을 본다
    @discardableResult
    static func restoreFile(_ src: URL, for dish: Dish) -> Bool {
        guard let data = try? Data(contentsOf: src), data.count <= maxBytes,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["format"] as? String == format else { return false }
        do { try data.write(to: file(for: dish), options: .atomic); return true } catch { return false }
    }

    /// 백업으로 되돌릴 때: 짝 파일이 있으면 웹 저장소도 그 시점으로 (없으면 지금 것을 지운다 — 그 백업에는 웹 저장이 없었다)
    static func restore(pairOf backup: URL, for dish: Dish) {
        let src = pair(of: backup)
        let dest = file(for: dish)
        let fm = FileManager.default
        guard fm.fileExists(atPath: src.path) else { try? fm.removeItem(at: dest); return }
        try? fm.removeItem(at: dest)
        try? fm.copyItem(at: src, to: dest)
    }

    /// 백업을 지울 때 짝도 지운다
    static func delete(pairOf backup: URL) {
        try? FileManager.default.removeItem(at: pair(of: backup))
    }
}
