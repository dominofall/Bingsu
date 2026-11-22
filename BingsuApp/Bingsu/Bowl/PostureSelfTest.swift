#if DEBUG
import Foundation
import UIKit

/// 디버그 자가 테스트 (`BINGSU_SELFTEST=1`). iPhone Duo 자세 판별(docs/duo/POSTURE.md §2) 의 경계값과 1초 이어짐.
/// 결과는 `[Posture] selftest …` 로그
enum PostureSelfTest {
    static func run() {
        var fails = 0, checks = 0
        func check(_ c: Bool, _ what: String) { checks += 1; if !c { fails += 1; NSLog("[Posture] selftest FAIL \(what)") } }
        let tall = CGSize(width: 669, height: 951), wide = CGSize(width: 951, height: 669)
        let flatUp = SIMD3<Double>(0, 0, -1)            // 화면이 위를 봄 (책상에 눕힘)
        let upright = SIMD3<Double>(0, -1, 0)           // 세운 화면
        func deg(_ d: Double) -> SIMD3<Double> {        // 수평에서 d° 기울인 아래 몸체
            let r = d * .pi / 180; return SIMD3(0, -sin(r), -cos(r))
        }
        func c(_ d: CGFloat, outer: Bool = false, size: CGSize = tall, lo: SIMD3<Double>? = nil, up: SIMD3<Double>? = nil,
               shaking: Bool = false, available: Bool = true) -> HingePosture? {
            HingePosture.classify(.init(available: available, degrees: d, outerScreen: outer, size: size, lower: lo, upper: up, shaking: shaking))
        }

        // 닫힘·펼침 경계 (25°·165°)
        check(c(20, lo: flatUp) == .closed && c(24.9, outer: true) == .closed, "25° 아래는 닫힘")
        check(c(25, lo: flatUp, up: upright) == .laptop, "25° 는 반 접기 쪽")
        check(c(165, lo: flatUp, up: upright) == .laptop && c(166, size: wide, lo: flatUp) == .open && c(180, size: wide) == .open, "165° 넘으면 펼침")
        check(c(0, available: false) == .unknown, "경첩 없음 = 모름")

        // 노트북 ↔ 손 (아래 몸체가 수평에서 15° 안)
        check(c(110, lo: deg(14.5), up: upright) == .laptop, "14.5° 기울면 노트북")
        check(c(110, lo: deg(15.5), up: upright) == .handheld, "15.5° 기울면 손")
        check(c(110, lo: deg(60), up: deg(10)) == .handheld, "손에 쥠")
        check(c(110, lo: flatUp * 9.8, up: upright * 9.8) == .laptop, "크기가 다른 중력도 방향만 본다")
        check(c(110, lo: nil, up: upright) == .unknown && c(110) == .unknown, "아래 몸체 중력이 없으면 모름")
        check(c(110, size: wide, lo: flatUp) == .handheld, "안쪽 가로 반 접기는 손 쪽")

        // 안쪽 어긋남: 위 몸체 화면이 아래(z > 0.5)이고 아래 몸체는 위
        check(c(60, lo: flatUp, up: SIMD3(0, 0.5, 0.86)) == .misaligned, "위 몸체가 뒤집힘 = 어긋남")
        check(c(60, lo: flatUp, up: SIMD3(0, 0.87, 0.49)) == .laptop, "z 0.49 는 어긋남 아님")
        check(c(60, lo: SIMD3(0, 0.5, 0.86), up: SIMD3(0, 0.5, 0.86)) == .handheld, "누워서 머리 위로 듦 = 어긋남 아님")

        // 텐트: 바깥 화면 켜짐, 25° 이상. 켜진 화면이 아래(z > 0.8) 면 어긋남
        check(c(25, outer: true) == .tent && c(80, outer: true, lo: SIMD3(0, -0.7, -0.7)) == .tent, "텐트")
        check(c(80, outer: true, lo: SIMD3(0, 0.5, 0.86)) == .misaligned, "바깥 화면이 책상 쪽 = 어긋남")
        check(c(80, outer: true, lo: SIMD3(0, 0.62, 0.79)) == .tent, "z 0.79 는 텐트")
        check(c(170, outer: true) == .tent, "바깥 화면이면 많이 벌어져도 텐트")

        // 흔들림: 판별 미룸 (닫힘은 그래도 안다)
        check(c(110, lo: flatUp, shaking: true) == nil && c(10, shaking: true) == .closed, "흔들림")

        // 1초 이어져야 바뀜
        var d = HingePosture.Debounce()
        check(!d.feed(.laptop, at: 0) && !d.feed(.laptop, at: 0.5) && d.feed(.laptop, at: 1.0) && d.current == .laptop, "처음도 1초 뒤")
        check(!d.feed(.misaligned, at: 2) && !d.feed(.handheld, at: 2.5) && !d.feed(.misaligned, at: 3) && !d.feed(.misaligned, at: 3.5)
              && d.feed(.misaligned, at: 4.0) && d.current == .misaligned, "깜빡이면 처음부터 다시 셈")
        check(!d.feed(nil, at: 4.5) && !d.feed(.tent, at: 5) && !d.feed(nil, at: 5.5) && d.feed(.tent, at: 6) && d.current == .tent, "흔들림(nil) 은 건너뜀")
        check(!d.feed(.tent, at: 9) && !d.feed(.laptop, at: 9.5) && !d.feed(.tent, at: 10) && d.current == .tent, "같은 값으로 돌아오면 후보를 버림")

        // 성능 기록: 옛 파일(자세 필드 없음)을 읽을 수 있다
        let old = #"{"start":"2026-11-01T00:00:00Z","end":"2026-11-01T00:10:00Z","playSeconds":600,"avgFps":60,"minFps":50,"p95ms":17,"stutters":0,"thermalMax":0,"memoryPeakMB":300,"device":"x","os":"y","app":"z","quality":"high","samples":10}"#
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let s = try? dec.decode(PerfSession.self, from: Data(old.utf8))
        check(s != nil && s?.postureSeconds == nil, "옛 성능 기록 읽기")

        NSLog("[Posture] selftest \(fails == 0 ? "OK" : "FAIL") checks=\(checks) fails=\(fails)")
    }
}
#endif
