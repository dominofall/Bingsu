import Foundation

/// 빙수 플러스 잠금 자리 (PLAN 9.0a, 빌드 54). **유료가 될 기능은 모두 이 한곳을 거친다.**
/// 지금(베타)은 전부 열려 있다 — 빌드 55 에서 `purchased` 한 줄에 StoreKit 구매 상태를 이으면
/// 부르는 쪽 코드와 화면은 그대로 두고 잠금만 켜진다.
///
/// 원칙(9.0a): 게임 실행에는 제한을 두지 않는다. 편하게 하는 기능만 유료로 한다.
/// - 잠겨도 **이미 클라우드에 있는 저장은 잃지 않는다**: 올리기·자동 동기화만 멈추고 받아오기는 남긴다
///   (`canUploadSaves` / `canDownloadSaves`).
/// - 화면에 "나중에 유료" 같은 안내는 넣지 않는다 (사용자 2026-11-13·11-14).
/// - 이 잠금 자리는 '새로운 기능' 글·사이트 패치 노트에 적지 않는다 (사용자 2026-11-13).
enum Plus {
    /// 유료 대상 (9.0a 의 "유료" 목록). 아직 만들지 않은 기능도 자리를 먼저 둔다
    enum Feature: String, CaseIterable {
        /// 애플워치 컨트롤러
        case watchController
        /// iPhone 을 iPad 컨트롤러로 (빌드 56)
        case phoneController
        /// 게임 11개부터 (10개까지 무료)
        case gamesOverTen
        /// iCloud·Google Drive 로 **올리기**
        case syncUpload
        /// 패드 스킨·테마
        case skins
        /// 홈 배경·앱 아이콘 바꾸기
        case homeLook
        /// 연사(터보)·버튼 하나에 여러 키 묶기
        case turbo
        /// 화면 필터(CRT 등)
        case screenFilter
    }

    /// 무료로 둘 수 있는 게임 수 (11개부터 유료)
    static let freeGameLimit = 10

    /// 디버그로 잠가 둔 상태인가 (앱을 다시 켜도 이어진다). 디버그 빌드에서만 본다
    private static let lockedKey = "bingsu.debug.plusLocked"

    /// 앱이 켜질 때 한 번: `BINGSU_PLUS=0` 이면 잠그고, `BINGSU_PLUS=1` 이면 푼다.
    /// 한 번 잠그면 아이콘으로 다시 켜도 잠긴 채라 잠긴 화면을 천천히 볼 수 있다 (디버그 빌드만)
    static func applyDebugOverride() {
        #if DEBUG
        guard let v = DevEnv["BINGSU_PLUS"] else { return }
        UserDefaults.standard.set(v == "0", forKey: lockedKey)
        NSLog("[Plus] 디버그 잠금 \(v == "0" ? "켬 (안 산 것으로 봄)" : "끔")")
        #endif
    }

    /// 빙수 플러스를 샀는가. **빌드 55 에서 이 한 줄이 StoreKit 구매 상태로 바뀐다.**
    /// 지금은 베타라 늘 산 것으로 본다. 디버그: `BINGSU_PLUS=0` 으로 켜면 안 산 것으로 봐 잠긴 쪽을 확인할 수 있다
    static var purchased: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: lockedKey) { return false }
        #endif
        return true
    }

    /// 이 기능을 쓸 수 있는가. 유료가 될 기능은 모두 여기를 거친다
    static func isUnlocked(_ feature: Feature) -> Bool { purchased }

    /// 게임을 하나 더 넣을 수 있는가. `count` 는 지금 가지고 있는 게임 수
    static func canAddGame(current count: Int) -> Bool {
        isUnlocked(.gamesOverTen) || count < freeGameLimit
    }

    /// 게임 수 한도에 걸렸을 때 보여 줄 말 (베타 동안은 한도에 걸리지 않아 보이지 않는다)
    static var gameLimitMessage: String {
        "게임은 \(freeGameLimit)개까지 넣을 수 있어요. 더 넣으려면 빙수 플러스가 필요해요."
    }

    /// 저장을 클라우드로 **올리기** (잠기면 멈춘다)
    static var canUploadSaves: Bool { isUnlocked(.syncUpload) }

    /// 클라우드에서 **받아오기** — 잠겨도 막지 않는다. 이미 올라가 있는 저장을 잃지 않게 (9.0a (3))
    static var canDownloadSaves: Bool { true }
}
