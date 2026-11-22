import SwiftUI
import UIKit
import CoreMotion
import Combine

/// iPhone Duo 자세 판별을 게임 화면이 떠 있는 동안만 돌린다 (빌드 53, docs/duo/POSTURE.md).
/// - 모션은 Duo(경첩 있음)이고 게임이 보일 때만 켠다. `PerfRecorder.setActive` 가 부른다
/// - 몸체별 중력: `CMMotionManager.deviceMotionBody`(iOS 27) 에 창의 위·아래 절반에 둔 보이지 않는 뷰를 넘긴다
///   (UIView 가 `CMBodyIdentifiable`). 바깥 화면이 켜지면 둘 다 같은 몸체를 가리킨다
/// - 자세가 바뀌면 진단 정보(ReceiptDesk)·DiagLog 에 한 줄, 한 판의 성능 기록에 자세별 머문 시간
/// - 어긋남이 1초 넘게 이어지면 `notice` 를 켠다. 게임 화면이 멈추고 안내를 띄운다
@MainActor
final class PostureWatch: ObservableObject {
    static let shared = PostureWatch()

    /// 어긋남 안내를 띄울지
    @Published private(set) var notice = false
    @Published private(set) var posture: HingePosture?

    private weak var owner: PerfRecorder?
    /// 경첩 값이 오기 전에 켜 달라고 한 게임 (앱을 켜자마자 게임을 열 때)
    private weak var waiting: PerfRecorder?
    private var hingeSub: AnyCancellable?
    /// 이번 판에 "계속하기" 를 눌렀으면 다시 묻지 않는다
    private var suppressed = false
    private var timer: Timer?
    private var debounce = HingePosture.Debounce()
    private var lastTick: Date?
    private var enteredAt = Date()
    private var lastLog = Date.distantPast
    private var lastOuter: Bool?
    private var upperMotion: CMMotionManager?
    private var lowerMotion: CMMotionManager?
    private let upperMark = PostureWatch.marker()
    private let lowerMark = PostureWatch.marker()

    static let tick: TimeInterval = 0.5
    /// 중력 뺀 가속도가 이보다 크면(g) 흔들림으로 보고 판별을 미룬다
    static let shakeG: Double = 0.35

    /// 게임 화면이 보이게 됨/안 보이게 됨. 경첩이 없는 기기에서는 아무것도 하지 않는다
    func setActive(_ on: Bool, recorder: PerfRecorder) {
        if on {
            guard HingeStore.shared.pose.available else {
                // 경첩 값이 아직 안 왔을 수 있다(앱을 켜자마자 게임을 엶): 오면 그때 켠다. Duo 가 아니면 끝내 안 온다
                waiting = recorder
                if hingeSub == nil {
                    hingeSub = HingeStore.shared.$pose.receive(on: RunLoop.main).sink { [weak self] p in
                        MainActor.assumeIsolated {
                            guard p.available, let self, let w = self.waiting else { return }
                            self.waiting = nil
                            self.setActive(true, recorder: w)
                        }
                    }
                }
                return
            }
            waiting = nil
            if owner !== recorder {
                // 새 판: 계속하기·자세 기록을 처음부터
                owner = recorder; suppressed = false; debounce = HingePosture.Debounce(); posture = nil; notice = false
                enteredAt = Date(); lastOuter = nil
            }
            lastTick = Date()
            guard timer == nil else { return }
            timer = Timer.scheduledTimer(withTimeInterval: Self.tick, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.step() }
            }
            NSLog("[Posture] on")
        } else {
            if waiting === recorder { waiting = nil }
            guard owner === recorder, timer != nil else { return }
            step()   // 마지막 구간 시간을 넣는다
            timer?.invalidate(); timer = nil; lastTick = nil
            stopMotion()
            NSLog("[Posture] off")
        }
    }

    /// 어긋남 안내의 "계속하기": 이번 판 동안 다시 묻지 않는다
    func continueAnyway() {
        suppressed = true
        notice = false
        NSLog("[Posture] 계속하기 — 이번 판은 다시 묻지 않음")
    }

    // MARK: 한 번 보기

    private func step() {
        let now = Date()
        // 머문 시간: 지금 판별된 자세에 지난 틱부터 더한다
        if let last = lastTick, let p = debounce.current { owner?.addPostureSeconds(p, now.timeIntervalSince(last)) }
        lastTick = now

        let pose = HingeStore.shared.pose
        guard pose.available, let win = Self.window() else { return }
        let ins = win.safeAreaInsets
        let size = win.bounds.size
        let outer = GameFrame.hasCameraStrip(ins)
        placeMarkers(in: win)
        if outer != lastOuter { lastOuter = outer; restartMotion() }

        let (lo, up, shaking) = gravity(outer: outer)
        let input = HingePosture.Input(available: true, degrees: pose.degrees, outerScreen: outer, size: size,
                                       lower: lo, upper: outer ? nil : up, shaking: shaking)
        let prev = debounce.current
        guard debounce.feed(HingePosture.classify(input), at: now.timeIntervalSinceReferenceDate),
              let p = debounce.current else { return }
        let stayed = now.timeIntervalSince(enteredAt)
        enteredAt = now
        posture = p
        log(p, prev: prev, stayed: stayed, input: input, at: now)
        if p == .misaligned { if !suppressed { notice = true } } else if notice { notice = false }
    }

    private func log(_ p: HingePosture, prev: HingePosture?, stayed: TimeInterval, input i: HingePosture.Input, at now: Date) {
        // 같은 줄이 1초에 여러 번 쌓이지 않게 (판별은 1초 이어져야 바뀌므로 거의 안 걸린다)
        guard now.timeIntervalSince(lastLog) >= 1 else { return }
        lastLog = now
        func g(_ v: SIMD3<Double>?) -> String { v.map { String(format: "%.2f,%.2f,%.2f", $0.x, $0.y, $0.z) } ?? "-" }
        var line = "\(p.label) · \(Int(i.degrees))° · \(i.outerScreen ? "바깥" : "안쪽") \(Int(i.size.width))×\(Int(i.size.height))"
        line += i.outerScreen ? " · 중력 \(g(i.lower))" : " · 중력 아래 \(g(i.lower)) 위 \(g(i.upper))"
        if let prev { line += " · 앞 \(prev.label) \(String(format: "%.1f", stayed))초" }
        if Self.fakeSource != nil { line += " · 가짜 중력" }
        guard let id = owner?.dishID else { return }
        ReceiptDesk.shared.notePosture(dishID: id, line: line)
        NSLog("[Posture] \(line)")
        #if DEBUG
        DiagLog.current?.write("posture " + line)
        #endif
    }

    // MARK: 모션

    /// 몸체별 중력. 시뮬레이터처럼 모션이 없으면 nil (디버그: 가짜 중력)
    private func gravity(outer: Bool) -> (SIMD3<Double>?, SIMD3<Double>?, Bool) {
        #if DEBUG
        if let fake = Self.fakeGravity() { return (fake.0, fake.1, false) }
        #endif
        func read(_ m: CMMotionManager?) -> (SIMD3<Double>?, Double) {
            guard let d = m?.deviceMotion else { return (nil, 0) }
            let a = d.userAcceleration
            return (SIMD3(d.gravity.x, d.gravity.y, d.gravity.z), (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot())
        }
        let (lo, sa) = read(lowerMotion)
        let (up, sb) = read(lowerMotion === upperMotion ? nil : upperMotion)
        return (lo, up, max(sa, sb) > Self.shakeG)
    }

    /// 켜진 화면이 바뀌면(안쪽 ↔ 바깥) 몸체를 다시 정한다
    private func restartMotion() {
        stopMotion()
        lowerMotion = Self.motion(body: lowerMark)
        upperMotion = Self.motion(body: upperMark)
    }

    private func stopMotion() {
        lowerMotion?.stopDeviceMotionUpdates(); upperMotion?.stopDeviceMotionUpdates()
        lowerMotion = nil; upperMotion = nil
    }

    private static func motion(body: UIView) -> CMMotionManager? {
        let m = CMMotionManager()
        guard m.isDeviceMotionAvailable else { return nil }
        m.deviceMotionUpdateInterval = 0.1
        if #available(iOS 27.0, *) { m.deviceMotionBody = body }
        m.startDeviceMotionUpdates()
        return m
    }

    /// 몸체를 가리키는 보이지 않는 뷰. 창의 위 ¼·아래 ¾ 자리에 둔다
    private static func marker() -> UIView {
        let v = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        v.isUserInteractionEnabled = false
        v.isHidden = false
        v.alpha = 0.011   // 숨기면(isHidden) 몸체를 못 정할 수 있어 거의 투명하게
        return v
    }

    private func placeMarkers(in win: UIWindow) {
        let b = win.bounds
        for (v, y) in [(upperMark, b.height * 0.25), (lowerMark, b.height * 0.75)] {
            if v.superview !== win { win.addSubview(v) }
            v.center = CGPoint(x: b.midX, y: y)
        }
    }

    private static func window() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState != .unattached }.flatMap(\.windows).filter { !$0.isHidden }
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    // MARK: 디버그: 가짜 중력 (시뮬레이터는 기울기를 흉내 내지 못한다)

    /// `Documents/fake-gravity.txt`(있으면, 틱마다 다시 읽음) 또는 `BINGSU_FAKE_GRAVITY`.
    /// "x,y,z" 또는 "아래x,y,z;위x,y,z" (바깥 화면이면 앞의 것이 켜진 몸체)
    static var fakeSource: String? {
        #if DEBUG
        let f = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("fake-gravity.txt")
        if let s = try? String(contentsOf: f, encoding: .utf8) { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        return DevEnv["BINGSU_FAKE_GRAVITY"]
        #else
        return nil
        #endif
    }

    static func fakeGravity() -> (SIMD3<Double>?, SIMD3<Double>?)? {
        guard let s = fakeSource, !s.isEmpty else { return nil }
        let parts = s.split(separator: ";").map { p -> SIMD3<Double>? in
            let n = p.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            return n.count == 3 ? SIMD3(n[0], n[1], n[2]) : nil
        }
        guard let a = parts.first ?? nil else { return nil }
        return (a, parts.count > 1 ? parts[1] : a)
    }
}

/// 어긋남 안내: 켜진 화면 가운데에. 게임은 이미 멈춰 있다(일시정지 화면 위에 뜬다)
struct PostureNotice: View {
    let onContinue: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "iphone").font(.largeTitle).foregroundStyle(.white.opacity(0.85))
                Text("보이지 않는 화면에 게임이 나와 있어요. 한 번 닫았다 여세요.")
                    .font(.headline).multilineTextAlignment(.center).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onContinue) {
                    Text("계속하기").font(.headline).frame(maxWidth: 220).frame(height: 48)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(28)
            .frame(maxWidth: 360)
            .background(Color(red: 0.063, green: 0.094, blue: 0.153), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.14)))
            .padding(24)
        }
        .transition(.opacity)
    }
}
