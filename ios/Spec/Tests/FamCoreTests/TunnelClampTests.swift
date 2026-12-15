import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.9 터널 안 털 누르기 (Specs.tunnelClamp — 앱 DogSkin 이 같은 함수를 씀)
final class TunnelClampTests: XCTestCase {
    private let cy = 0.002 + (Specs.tunnelR * Specs.tunnelR - Specs.tunnelFloorHalf * Specs.tunnelFloorHalf).squareRoot()

    private func inside(_ p: SIMD3<Float>, _ m: Float = 0.008) -> Bool {
        simd_length(SIMD2<Float>(p.x, p.y - cy)) <= Specs.tunnelR - m + 1e-4
    }

    /// 안쪽 점은 그대로
    func testInsideUnchanged() {
        for p in [SIMD3<Float>(0, 0.1, 0), SIMD3<Float>(0.08, 0.02, 0.3), SIMD3<Float>(-0.1, 0.2, -0.45)] {
            XCTAssertEqual(Specs.tunnelClamp(p), p)
        }
    }

    /// 천 위로 나온 등 털 · 옆으로 나온 옆구리 털 · 바닥 모서리 털은 안쪽 면 안으로
    func testOutsideComesIn() {
        let top = Specs.tunnelInnerTop
        for p in [SIMD3<Float>(0, top + 0.02, 0.1), SIMD3<Float>(0.06, top - 0.01, -0.2), SIMD3<Float>(0.19, cy, 0),
                  SIMD3<Float>(-0.12, 0.005, 0.4), SIMD3<Float>(0.15, 0.26, 0)] {
            let q = Specs.tunnelClamp(p)
            XCTAssertTrue(inside(q), "\(p) → \(q)")
            XCTAssertEqual(q.z, p.z)
            XCTAssertLessThan(q.y, top)
            XCTAssertGreaterThanOrEqual(q.y, 0)
        }
    }

    /// 입구 너머(길이 밖)와 벽에서 멀리 떨어진 점은 터널 안의 몸이 아니므로 건드리지 않음 — 터널 곁을 걷는 팸이 터널 안으로 빨려 들지 않게
    func testOutsideLengthOrFarUnchanged() {
        let far: [SIMD3<Float>] = [SIMD3(0.3, 0.1, Specs.tunnelHalfLen + 0.01), SIMD3(0.5, 0.1, 0), SIMD3(0, Specs.tunnelInnerTop + 0.2, 0), SIMD3(2, 0.1, 0.2)]
        for p in far { XCTAssertEqual(Specs.tunnelClamp(p), p) }
    }

    /// 몸이 커져도(털이 더 멀리 나가도) 결과는 늘 안쪽 — 크기와 상관없이 천 모양 그대로
    func testAnySizeStaysInside() {
        for k in 0..<200 {
            let a = Float(k) * 0.157, r = Specs.tunnelR - 0.02 + Float(k % 10) * 0.009
            let p = SIMD3<Float>(r * cos(a), cy + r * sin(a), Float(k % 9) * 0.1 - 0.4)
            let q = Specs.tunnelClamp(p)
            if simd_length(SIMD2<Float>(p.x, p.y - cy)) < Specs.tunnelR + 0.08 { XCTAssertTrue(inside(q), "\(p) → \(q)") }
        }
    }
}
