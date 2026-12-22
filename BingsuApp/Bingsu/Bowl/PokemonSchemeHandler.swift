import Foundation
import WebKit

/// Electron main.cjs 의 `pokemon://game/...` 프로토콜을 WKWebView 에서 재현한다.
/// storage.cjs resolveGameFile 규칙: assets/ 는 <game>/assets, 그 외는 <game>/dist.
/// 미디어 재생을 위해 Range 요청(206)을 지원한다 (SchemeFile).
final class PokemonSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "pokemon"
    static let origin = "pokemon://game"

    private let root: URL
    private let rootReal: String
    private var stopped: Set<ObjectIdentifier> = []
    private let queue = DispatchQueue(label: "bingsu.scheme", qos: .userInitiated, attributes: .concurrent)

    /// 넘기기 전에 게임 파일 한 곳을 고친다 (어댑터, docs/memory/ADAPTERS.md).
    /// 이름이 `file` 로 시작하는 .js 에 `find` 가 정확히 한 번 있을 때만 `put` 으로 바꾸고, 아니면 그대로 넘긴다.
    /// 웹 보기를 띄우기 전에만 채운다
    struct Patch { let file: String; let find: String; let put: String; let label: String }
    var patches: [Patch] = []

    init(gameRoot: URL) {
        self.root = gameRoot
        rootReal = gameRoot.resolvingSymlinksInPath().standardizedFileURL.path
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        let request = task.request
        queue.async { [weak self] in
            guard let self else { return }
            let respond: (URLResponse, Data?) -> Void = { resp, data in
                DispatchQueue.main.async {
                    guard !self.stopped.contains(id) else { self.stopped.remove(id); return }
                    task.didReceive(resp)
                    if let data { task.didReceive(data) }
                    task.didFinish()
                }
            }
            guard let url = request.url, ["GET", "HEAD"].contains(request.httpMethod ?? "GET") else {
                respond(HTTPURLResponse(url: request.url ?? URL(string: Self.origin)!, statusCode: 405, httpVersion: nil, headerFields: nil)!, nil); return
            }
            guard let file = self.resolve(url) else {
                respond(HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!, nil); return
            }
            guard var data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
                respond(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, nil); return
            }
            if !self.patches.isEmpty, file.pathExtension == "js" { data = self.patched(data, name: file.lastPathComponent) }
            #if DEBUG
            // 자동 조작(`BINGSU_DRIVE`) 중이면 게임이 감춰 둔 디버그 장치(globalThis.__game)를 연다 — 시뮬레이터 메모리 측정용
            if DevEnv["BINGSU_DRIVE"] != nil, file.lastPathComponent.hasPrefix("index-"), file.pathExtension == "js",
               let s = String(data: data, encoding: .utf8), s.contains("expose:!1") {
                data = Data(s.replacingOccurrences(of: "expose:!1", with: "expose:!0").utf8)
                NSLog("[Bowl] drive: game debug exposed")
            }
            #endif
            let (resp, body) = SchemeFile.response(url: url, data: data, mime: SchemeFile.mime(for: file), request: request)
            respond(resp, body)
        }
    }

    private func patched(_ data: Data, name: String) -> Data {
        var out = data
        for p in patches where name.hasPrefix(p.file) {
            guard let s = String(data: out, encoding: .utf8) else { break }
            let parts = s.components(separatedBy: p.find)
            guard parts.count == 2 else { NSLog("[Bowl] patch \(p.label): not found (\(parts.count - 1)) in \(name)"); continue }
            out = Data(parts.joined(separator: p.put).utf8)
            NSLog("[Bowl] patch \(p.label): applied to \(name)")
        }
        return out
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(task))
    }

    /// storage.cjs resolveGameFile 이식
    func resolve(_ url: URL) -> URL? {
        guard url.scheme == Self.scheme, url.host == "game", url.port == nil, url.user == nil else { return nil }
        var rel = url.path.removingPercentEncoding ?? url.path
        while rel.hasPrefix("/") { rel.removeFirst() }
        if rel.isEmpty { rel = "index.html" }
        if rel.contains("\\") || rel.contains(":") || rel.contains("\0") { return nil }
        if rel.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { return nil }
        let isAsset = rel.hasPrefix("assets/")
        let base = root.appendingPathComponent(isAsset ? "assets" : "dist", isDirectory: true).standardizedFileURL
        var file = base.appendingPathComponent(isAsset ? String(rel.dropFirst(7)) : rel).standardizedFileURL
        guard file.path.hasPrefix(base.path + "/") else { return nil }
        if !FileManager.default.fileExists(atPath: file.path),
           rel.range(of: #"^assets/Graphics/Characters/Followers( shiny)?/[^/]+\.png$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            file = base.appendingPathComponent("Graphics/Characters/Followers/000.png")
        }
        // 게임 폴더 안의 링크가 밖을 가리키면 읽지 않는다
        guard file.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(rootReal + "/") else { return nil }
        return file
    }
}
