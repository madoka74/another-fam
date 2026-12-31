import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.4: 가상세계에서 낮은 면 위에 서서 곁의 더 높은 면(블록·가구 기둥) 쪽으로 돌 때 몸이 그 속에 묻히지 않는지.
/// 앱(Dog.turnClear)과 같은 식(Fit.turnNudge)으로 돌기를 흉내 냄 — 낮은 블록 60cm, 그 오른쪽(x > 30cm)에 바로 붙은 높은 블록,
/// 오른쪽 가장자리 가까이(22cm)에 앞(+z)을 보고 선 몸이 오를 쪽(+x)으로 돌기 (앱처럼 0.3 rad 안이면 다 돈 것)
final class PerchTurnTests: XCTestCase {
    private func turn(g: Float, checkTaller: Bool) -> (c: SIMD2<Float>, worst: Float) {
        let tallerX: Float = 0.30
        let free: (SIMD2<Float>) -> Bool = { p in !checkTaller || p.x <= tallerX }
        let inside: (SIMD2<Float>) -> Bool = { p in abs(p.x) <= 0.26 && abs(p.y) <= 0.26 }   // 면 반폭 30cm − 4cm (앱과 같음)
        var c = SIMD2<Float>(0.22, 0), yaw: Float = 0, worst: Float = 0
        let want = Float.pi / 2, dt: Float = 1 / 60
        var n = 0
        while abs(want - yaw) >= 0.3 && n < 600 {
            yaw += min(1.0 * dt, want - yaw); n += 1
            if let np = Fit.turnNudge(at: c, yaw: yaw, g: g, dt: dt, free: free, inside: inside) { c = np }
            let nose = c.x + sin(yaw) * 0.14 * g
            worst = max(worst, nose - tallerX)
        }
        return (c, worst)
    }

    func testTurnBesideTallerBlock() {
        for g: Float in [0.7, 0.87, 0.91, 1.0] {                 // 0.91 = 타샤 9개월
            let old = turn(g: g, checkTaller: false)
            XCTAssertGreaterThan(old.worst, 0.01, "검사 없이는 몸 앞이 높은 블록에 묻힘 (g \(g))")
            let now = turn(g: g, checkTaller: true)
            XCTAssertLessThanOrEqual(now.worst, 0.001, "높은 블록 쪽으로 돌아도 몸 앞이 블록 밖 (g \(g))")
            XCTAssertLessThanOrEqual(abs(now.c.x), 0.26, "선 면 밖으로 비키지 않음 (g \(g))")
            XCTAssertLessThanOrEqual(abs(now.c.y), 0.26)
        }
    }

    /// 둘 다 트였거나 둘 다 막혔으면 비키지 않음 (전과 같음 — 돌기 자체는 막지 않음)
    func testNoNudgeWhenBothEndsSame() {
        XCTAssertNil(Fit.turnNudge(at: .zero, yaw: 0, g: 1, dt: 1 / 60, free: { _ in true }, inside: { _ in true }))
        XCTAssertNil(Fit.turnNudge(at: .zero, yaw: 0, g: 1, dt: 1 / 60, free: { _ in false }, inside: { _ in true }))
    }

    /// 0.14.86 소파 면이 계단 윗칸을 덮으면 설 자리 없음 (443 기록: 윗칸 28cm · 소파 43cm, 면이 윗칸 가운데 4cm 앞부터). 꼭 붙인 계단은 전과 같음
    func testTreadUnderSofa() {
        func hit(_ cover: Float, g: Float = 0.87, y: Float = 0.43) -> Bool {
            let plate = Fit.Rect(c: SIMD2<Float>(0, cover - 0.685), ax: SIMD2<Float>(1, 0), az: SIMD2<Float>(0, 1), half: SIMD2<Float>(1.15, 0.685), y: y)
            return Fit.underPlate(PetBody(cat: false, g: g), at: .zero, y: 0.28, along: SIMD2<Float>(0, 1), plate: plate)
        }
        XCTAssertTrue(hit(0.04))
        for g: Float in [0.5, 0.7, 0.87, 1.0, 1.08] { XCTAssertFalse(hit(-0.125, g: g), "꼭 붙인 계단 (g \(g))") }
        XCTAssertFalse(hit(0.04, y: 0.31), "배보다 낮은 면")
        XCTAssertFalse(hit(0.04, y: 0.75), "머리 위 면")
    }
}
