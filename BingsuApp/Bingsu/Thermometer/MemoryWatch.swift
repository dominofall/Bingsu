import UIKit

/// 앱이 받은 메모리 경고를 기억한다. 웹 프로세스가 꺼졌을 때 원인을 가르는 단서 하나 (docs/memory/PLAN.md 1장).
///
/// 웹 콘텐츠 프로세스가 자기 한도에 닿아 꺼질 때는 앱이 경고를 못 받을 수도 있다 — 경고가 없다고 메모리가 아니라고 단정하지 않는다
@MainActor final class MemoryWatch {
    static let shared = MemoryWatch()

    private var warnings: [Date] = []
    private var token: NSObjectProtocol?

    private init() {
        token = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                       object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MemoryWatch.shared.note() }
        }
    }

    /// 앱이 켜질 때 한 번 불러 관찰을 시작한다
    func start() {}

    func note(at now: Date = Date()) {
        warnings.append(now)
        warnings.removeAll { now.timeIntervalSince($0) > 600 }
        NSLog("[Bowl] memory warning (\(warnings.count) in 10 min)")
    }

    /// 지금부터 `seconds` 초 안에 받은 경고 수
    func recent(within seconds: TimeInterval, now: Date = Date()) -> Int {
        warnings.filter { now.timeIntervalSince($0) <= seconds }.count
    }
}

/// 웹 프로세스가 꺼진 이유를 단서로 어림한다. 순수 함수라 자가 테스트로 확인한다
enum RestartCause: String, Codable, Equatable {
    /// 앱이 안 보이던 중 (iOS 가 백그라운드 앱을 정리)
    case background
    /// 직전에 메모리 경고가 있었거나, 계기 합이 기준을 넘었다
    case memory
    /// 단서가 없다
    case unknown

    static func guess(hidden: Bool, recentWarnings: Int, gaugeMB: Double?, limitMB: Double?) -> RestartCause {
        if hidden { return .background }
        if recentWarnings > 0 { return .memory }
        if let g = gaugeMB, let l = limitMB, l > 0, g >= l { return .memory }
        return .unknown
    }

    /// 진단 화면에 쓰는 짧은 이름
    var label: String {
        switch self {
        case .background: return "안 보일 때 정리됨"
        case .memory: return "메모리 부족 추정"
        case .unknown: return "원인 모름"
        }
    }
}
