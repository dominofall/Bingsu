import SwiftUI
import UIKit
import GameController

/// 접히는 iPhone(iPhone Duo)의 경첩 상태. 경첩이 없는 기기나 iOS 27.1 미만이면 `available == false`
struct HingePose: Equatable {
    var available = false
    /// 경첩 각도(도). 0 = 닫힘, 180 = 다 폄
    var degrees: CGFloat = 0

    /// 텐트 모양(뒤집은 V 로 세움): 바깥 화면이 켜진 채 경첩이 벌어져 있다.
    /// 시뮬레이터(iOS 27.2, 2026-11-18)에서 잰 것:
    /// - 반쯤 열면 iOS 가 켤 화면을 고른다 — 약 110° 아래면 바깥 화면(180° 돌아 카메라가 오른쪽 아래), 위면 안쪽 화면
    /// - 바깥 화면이 켜져 있는 동안 `UIHinge.status` 는 82° 에서도 `.closed` 다. 그래서 상태가 아니라 각도로 판단한다
    /// 바깥 화면인지는 카메라 띠(좌우 안전 영역이 한쪽에만)로 안다
    func isTent(insets: UIEdgeInsets) -> Bool {
        available && degrees >= Self.tentMinDegrees && GameFrame.hasCameraStrip(insets)
    }
    /// 이보다 덜 벌어졌으면 손에 쥔 닫힌 폰으로 본다
    static let tentMinDegrees: CGFloat = 25

    /// 반 접기(노트북 모양): 안쪽 화면이 세로로 켜진 채 경첩이 벌어져 있다. 경첩은 화면 가운데를 가로지르므로
    /// 위 절반은 세운 화면, 아래 절반은 책상에 닿는 쪽. 접히는 선의 y(화면 전체 좌표)를 돌려준다, 아니면 nil.
    /// 시뮬레이터에서 안쪽 화면은 반쯤 열면 669×951(세로), 다 펴면 951×669(가로)
    func halfFoldLine(size: CGSize, insets: UIEdgeInsets) -> CGFloat? {
        guard available, degrees >= Self.tentMinDegrees, degrees <= Self.halfFoldMaxDegrees,
              size.height > size.width, !GameFrame.hasCameraStrip(insets) else { return nil }
        return size.height / 2
    }
    /// 이보다 더 펴졌으면 다 편 화면으로 본다
    static let halfFoldMaxDegrees: CGFloat = 165
}

/// 앱 전체가 함께 보는 경첩 상태. `HingeReader` 를 앱 맨 아래 뷰에 하나 두고 여기에 쓴다
final class HingeStore: ObservableObject {
    static let shared = HingeStore()
    @Published var pose = HingePose()
}

/// 경첩 상태를 읽어 `pose` 에 넣는 보이지 않는 뷰 (`UIHingeInteraction`, iOS 27.1+)
struct HingeReader: UIViewRepresentable {
    @Binding var pose: HingePose

    final class Coordinator { var pose: Binding<HingePose>; init(_ p: Binding<HingePose>) { pose = p } }
    func makeCoordinator() -> Coordinator { Coordinator($pose) }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        if #available(iOS 27.1, *) {
            let c = context.coordinator
            v.addInteraction(UIHingeInteraction { _, update in
                var p = HingePose()
                if let h = update.hinge {
                    // 화면 배치에 쓰므로 5° 단위로 (각도 갱신마다 다시 그리지 않게)
                    p = HingePose(available: true, degrees: (h.angle * 180 / .pi / 5).rounded() * 5)
                    #if DEBUG
                    print("[Hinge] status \(h.status.rawValue) \(Int(h.angle * 180 / .pi))°")
                    #endif
                }
                if c.pose.wrappedValue != p { c.pose.wrappedValue = p }
            })
        }
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.pose = $pose }
}

/// 반 접기(노트북 모양)로 세워 두고 컨트롤러로 할 때 접히는 선 아래 절반 (가상 패드 대신).
/// 컨트롤러 상태와 저장·불러오기·일시정지 단추. 바탕은 패드 바탕과 같은 남색 눈송이
struct HalfFoldStandPanel: View {
    let fold: CGFloat
    let screen: CGSize
    /// nil 이면 저장 단추를 안 보인다 (빠른 저장을 못 하는 게임)
    var onSave: (() -> Void)?
    var onLoad: (() -> Void)?
    let onPause: () -> Void
    @State private var pad = PadInfo.read()

    struct PadInfo: Equatable {
        var name: String?
        var battery: Int?
        static func read() -> PadInfo {
            let c = GCController.current ?? GCController.controllers().first { $0.extendedGamepad != nil }
            guard let c else { return PadInfo() }
            var b: Int?
            if let bat = c.battery, bat.batteryState != .unknown || bat.batteryLevel > 0 { b = Int((bat.batteryLevel * 100).rounded()) }
            return PadInfo(name: c.vendorName ?? "컨트롤러", battery: b)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            HalfFoldPadBase(fold: fold, screen: screen)
            VStack(spacing: 22) {
                HStack(spacing: 8) {
                    Image(systemName: pad.name == nil ? "gamecontroller" : "gamecontroller.fill")
                    Text(pad.name ?? "컨트롤러 없음").lineLimit(1)
                    if let b = pad.battery {
                        Image(systemName: b > 60 ? "battery.75" : b > 25 ? "battery.50" : "battery.25")
                        Text("\(b)%").monospacedDigit()
                    }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.7))

                HStack(spacing: 14) {
                    if let onSave { tile("저장", "square.and.arrow.down", onSave) }
                    if let onLoad { tile("불러오기", "arrow.uturn.backward", onLoad) }
                    tile("일시정지", "pause.fill", onPause)
                }
            }
            .padding(.horizontal, 24)
            .frame(width: screen.width, height: screen.height - fold)
            .offset(y: fold)
        }
        .frame(width: screen.width, height: screen.height, alignment: .top)
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidBecomeCurrent)) { _ in pad = PadInfo.read() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in pad = PadInfo.read() }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in pad = PadInfo.read() }
    }

    private func tile(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title2)
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: 150).frame(height: 96)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 자세 판별 (빌드 53, docs/duo/POSTURE.md)

/// iPhone Duo 를 어떻게 들고·세웠는지. 화면 배치(`isTent`·`halfFoldLine`)와는 따로, 기록과 어긋남 안내에만 쓴다
enum HingePosture: String, Codable, CaseIterable {
    case closed, open, laptop, handheld, tent, misaligned, unknown

    var label: String {
        switch self {
        case .closed: return "닫힘"
        case .open: return "펼침"
        case .laptop: return "노트북"
        case .handheld: return "손에 쥔 반 접기"
        case .tent: return "텐트"
        case .misaligned: return "어긋남"
        case .unknown: return "모름"
        }
    }

    /// 판별에 넣는 값. 중력은 몸체마다 그 몸체의 켜진 화면 기준(z 가 화면 밖으로; 화면이 위를 보면 z ≈ -1)
    struct Input: Equatable {
        var available: Bool
        var degrees: CGFloat
        /// 켜진 화면이 바깥 화면인가 (카메라 띠)
        var outerScreen: Bool
        var size: CGSize
        /// 안쪽 화면: 아래 절반 몸체. 바깥 화면: 켜진 몸체
        var lower: SIMD3<Double>?
        /// 안쪽 화면: 위 절반 몸체
        var upper: SIMD3<Double>?
        /// 움직임(중력 뺀 가속도)이 커서 판별을 미룬다
        var shaking = false
    }

    /// 아래 몸체가 수평이라고 볼 기울기 (도)
    static let laptopFlatDegrees: Double = 15
    /// 텐트 어긋남: 켜진 바깥 화면의 z 가 이보다 크면 아래(책상 쪽)를 본다 (약 37° 안)
    static let tentDownZ: Double = 0.8
    /// 안쪽 어긋남: 위 몸체 z 가 이보다 크고(화면이 아래로) 아래 몸체 z 가 -이것보다 작을(화면이 위로) 때
    static let innerFlipZ: Double = 0.5

    /// 판별. nil 이면 이번 값은 버린다(흔들림 — 앞 판별을 그대로 둔다)
    static func classify(_ i: Input) -> HingePosture? {
        guard i.available else { return .unknown }
        if i.degrees < HingePose.tentMinDegrees { return .closed }
        if i.shaking { return nil }
        if i.outerScreen {
            guard let g = unit(i.lower ?? i.upper) else { return .tent }
            return g.z > tentDownZ ? .misaligned : .tent
        }
        if i.degrees > HingePose.halfFoldMaxDegrees { return .open }
        guard let lo = unit(i.lower) else { return .unknown }
        if let up = unit(i.upper), up.z > innerFlipZ, lo.z < -innerFlipZ { return .misaligned }
        // 안쪽 화면이 가로로 켜진 25°~165° 는 표에 없다: 책상에 눕힌 노트북 모양이 아니니 손에 쥔 쪽으로 센다
        guard i.size.height > i.size.width else { return .handheld }
        return -lo.z >= cos(laptopFlatDegrees * .pi / 180) ? .laptop : .handheld
    }

    private static func unit(_ v: SIMD3<Double>?) -> SIMD3<Double>? {
        guard let v else { return nil }
        let n = (v * v).sum().squareRoot()
        return n > 0.3 ? v / n : nil
    }

    /// 같은 판별이 1초 이어져야 바꾼다 (손떨림·들어 올리는 순간의 깜빡임 방지)
    struct Debounce {
        static let hold: TimeInterval = 1
        private(set) var current: HingePosture?
        private var candidate: HingePosture?
        private var since: TimeInterval = 0

        /// 바뀌었으면 true
        mutating func feed(_ p: HingePosture?, at t: TimeInterval) -> Bool {
            guard let p else { return false }
            if p == current { candidate = nil; return false }
            if p != candidate { candidate = p; since = t }
            guard t - since >= Self.hold else { return false }
            current = p; candidate = nil
            return true
        }
    }
}
