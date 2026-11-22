import Foundation

/// 발열 사다리: 화질·프레임 "자동"인 웹 게임을 열 상태로 한 단계씩 내리고 올린다. 명세 docs/engines/IMPLEMENTATION-web3.md §5-3.
///
/// - fair 이상이 `warmAfter`(1분) 넘게 이어지면 한 단계 내린다. 다음 단계도 다시 1분 뒤
/// - serious 이상이면 프레임 단계(60 → 30)는 기다리지 않고 바로 (빌드 10 의 자동 30 그대로)
/// - nominal 이 `coolAfter`(3분) 이어지면 한 단계 되돌린다 (오르내림 반복 방지)
/// - 단계는 게임마다 고를 수 있는 것만: 프레임(제한이 자동이고 처음부터 제한이 없을 때) → 해상도(화질이 자동이고 더 낮출 수 있을 때)
/// 순수 값이라 자가 테스트가 시각을 넘겨 확인한다.
struct HeatLadder: Equatable {
    enum Step: String, Equatable { case fps, resolution }
    enum Change: Equatable { case down(Step), up(Step) }

    let steps: [Step]
    /// 지금 내린 단계 수 (0 = 원래대로)
    private(set) var level = 0
    private var warmSince: Date?
    private var coolSince: Date?
    var warmAfter: TimeInterval = 60
    var coolAfter: TimeInterval = 180

    init(steps: [Step], warmAfter: TimeInterval = 60, coolAfter: TimeInterval = 180) {
        self.steps = steps; self.warmAfter = warmAfter; self.coolAfter = coolAfter
    }

    /// 지금 적용 중인 단계들
    var applied: [Step] { Array(steps.prefix(level)) }
    func isApplied(_ s: Step) -> Bool { applied.contains(s) }

    /// 열 상태(rawValue 0 nominal … 3 critical)를 넣는다. 바뀔 때만 무엇을 할지 돌려준다
    mutating func update(thermal t: Int, now: Date) -> Change? {
        if t >= 1 {
            coolSince = nil
            // serious 이상: 프레임 단계는 바로
            if t >= 2, level == 0, steps.first == .fps {
                level = 1; warmSince = now
                return .down(.fps)
            }
            let since = warmSince ?? now
            warmSince = since
            if level < steps.count, now.timeIntervalSince(since) >= warmAfter {
                level += 1; warmSince = now
                return .down(steps[level - 1])
            }
            return nil
        }
        warmSince = nil
        guard level > 0 else { coolSince = nil; return nil }
        let since = coolSince ?? now
        coolSince = since
        if now.timeIntervalSince(since) >= coolAfter {
            level -= 1; coolSince = now
            return .up(steps[level])
        }
        return nil
    }
}

/// 디버그: 가짜 열 상태 순서 (`BINGSU_FAKE_HEAT`). 시뮬레이터는 열이 안 나므로 이것으로 사다리·기록을 확인한다
/// - 숫자 하나 `<초>`: 그 초 뒤 serious, 두 배 뒤 nominal (빌드 10 과 같음)
/// - 순서 `fair@5,nominal@80,serious@300`: 연 뒤 그 초마다 그 상태로
enum FakeHeat {
    static func plan(_ raw: String?) -> [(at: TimeInterval, state: ProcessInfo.ThermalState)] {
        guard let raw, !raw.isEmpty else { return [] }
        if let s = Double(raw), s > 0 { return [(s, .serious), (s * 2, .nominal)] }
        let names: [String: ProcessInfo.ThermalState] = ["nominal": .nominal, "fair": .fair, "serious": .serious, "critical": .critical]
        return raw.split(separator: ",").compactMap { part in
            let kv = part.split(separator: "@").map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2, let st = names[kv[0].lowercased()], let t = Double(kv[1]), t >= 0 else { return nil }
            return (t, st)
        }.sorted { $0.at < $1.at }
    }
}
