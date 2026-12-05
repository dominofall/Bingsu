import Foundation
import Translation

/// 번역기를 갈아끼울 수 있게 하는 자리 (docs/translate/PLAN.md 3.1).
/// 1단계 구현체는 `AppleNMT` 하나다. 서버 AI(빙수 플러스)는 나중에 여기 더한다(3.5).
protocol JamTranslator: Sendable {
    /// 원문 한 덩어리를 한국어로. 못 하면 던진다
    func translate(_ text: String) async throws -> String
}

/// 기기 안 Apple Translation. **1단계 기본 경로**다 (
/// 거부 0 · 제어 기호 보존 · 무료·통신 없음 · 애플 인텔리전스 필요 없음 · iOS 18 까지 내려간다).
///
/// LLM 과 달리 **자리표 모양을 가리지 않고****거부가 없다**.
/// 그래서 번역 문장은 이쪽이 만들고, 애플 인텔리전스는 앞뒤(어투·칸 줄이기·검수)에만 쓴다(4.8 ⑫).
actor AppleNMT: JamTranslator {

    /// 왜 못 쓰는지. 화면에 그대로 보여 준다
    enum Trouble: LocalizedError {
        /// 이 기기·이 언어 쌍의 번역 자료가 아직 없다. 사용자가 받아야 한다
        case needsDownload(from: String)
        /// 번역기가 이 언어를 아예 모른다
        case unsupported(from: String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .needsDownload(let f): return "\(f) → 한국어 번역 자료를 아직 받지 않았어요"
            case .unsupported(let f): return "\(f) 는 한국어로 번역할 수 없어요"
            case .failed(let m): return "번역하지 못했어요 (\(m))"
            }
        }
    }

    let source: Locale.Language
    let target: Locale.Language
    private var session: TranslationSession?

    init(from source: String, to target: String = "ko") {
        self.source = Locale.Language(identifier: source)
        self.target = Locale.Language(identifier: target)
    }

    /// 이 언어 쌍을 바로 쓸 수 있나. `installed` 가 아니면 사용자가 자료를 받아야 한다.
    /// 자료 받기는 `TranslationSession(installedSource:target:)` 으로는 못 띄운다
    /// (`canRequestDownloads == false`) — SwiftUI `.translationTask` 쪽 흐름이 필요하다(8장 2).
    static func status(from source: String, to target: String = "ko") async -> LanguageAvailability.Status {
        await LanguageAvailability().status(from: Locale.Language(identifier: source),
                                           to: Locale.Language(identifier: target))
    }

    private func ready() throws -> TranslationSession {
        if let s = session { return s }
        let s = TranslationSession(installedSource: source, target: target)
        session = s
        return s
    }

    func translate(_ text: String) async throws -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "" }
        do {
            return try await ready().translate(text).targetText
        } catch {
            // 자료가 없는 것과 아예 안 되는 것을 갈라 준다 — 사용자에게 할 말이 다르다
            switch await Self.status(from: source.minimalIdentifier, to: target.minimalIdentifier) {
            case .installed:
                throw Trouble.failed(error.localizedDescription)
            case .supported:
                throw Trouble.needsDownload(from: source.minimalIdentifier)
            case .unsupported:
                throw Trouble.unsupported(from: source.minimalIdentifier)
            @unknown default:
                throw Trouble.failed(error.localizedDescription)
            }
        }
    }
}
