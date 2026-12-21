import XCTest
import simd
@testable import FamCore

/// [0.14.33] 형선님 12/21 4번: 장난감은 입·앞발·몸에 실제로 닿을 때만 밀림 — 장풍처럼 5~10cm 앞에서 밀리지 않음
final class ToyTouchTests: XCTestCase {
    /// 장난감 실제 모양 (반 크기, 바닥에 놓였을 때 가운데 높이) — Props.half 와 같은 값
    let ball = SIMD3<Float>(0.027, 0.027, 0.027)
    let rope = SIMD3<Float>(0.105, 0.018, 0.018)
    let squeak = SIMD3<Float>(0.06, 0.013, 0.022)

    private func touched(_ b: PetBody, _ half: SIMD3<Float>, at q: SIMD2<Float>, yaw: Float = 0) -> Bool {
        let parts = ToyTouch.standingParts(b, at: .zero, fwd: SIMD2<Float>(0, 1), floorY: 0)
        let c = SIMD3<Float>(q.x, half.y, q.y)
        return ToyTouch.hit(parts, dist: { ToyTouch.boxDist($0, center: c, half: half, yaw: yaw) }) != nil
    }

    /// 몸 옆 겉에서 5cm 떨어진 장난감(긴 쪽을 몸과 나란히)은 어떤 크기 몸도 밀지 않음 (아기 0.3 ~ 다 큰 코카 1.55)
    func testNoPushFromAside() {
        for b in PetBody.samples + [PetBody(cat: false, g: 0.3), PetBody(cat: true, g: 0.3)] {
            for (name, h) in [("공", ball), ("로프", rope), ("삑삑이", squeak)] {
                let side = b.halfW + 0.05 + h.z
                XCTAssertFalse(touched(b, h, at: SIMD2<Float>(side, 0), yaw: .pi / 2), "\(b) · \(name): 몸 옆 5cm 에서 밀림")
                // 몸 앞: 코끝에서 5cm
                XCTAssertFalse(touched(b, h, at: SIMD2<Float>(0, b.nose + 0.05 + h.z)), "\(b) · \(name): 코 앞 5cm 에서 밀림")
            }
        }
    }

    /// 앞발 바로 앞·몸통 밑에 들어온 장난감은 밈
    func testPushOnContact() {
        for b in PetBody.samples + [PetBody(cat: false, g: 0.3)] {
            let pawFront = SIMD2<Float>(0.035 * b.g, b.chest - 0.01 * b.g + 0.016 * b.g + ball.z)
            XCTAssertTrue(touched(b, ball, at: pawFront), "\(b): 앞발에 닿은 공이 안 밀림")
        }
    }

    /// 선 몸의 고개 든 입 밑(바닥) 장난감은 입에 닿지 않음 — 높이를 봄
    func testHeadHeightMatters() {
        let b = PetBody(cat: false, g: 1)
        let parts = ToyTouch.standingParts(b, at: .zero, fwd: SIMD2<Float>(0, 1), floorY: 0)
        let mouth = parts.first { $0.kind == .mouth }!
        let c = SIMD3<Float>(0, ball.y, mouth.p.z)
        XCTAssertNil(ToyTouch.hit(parts.filter { $0.kind != .paw }, dist: { ToyTouch.boxDist($0, center: c, half: self.ball, yaw: 0) }), "고개 든 입 밑 바닥의 공이 입에 닿음")
        // 입을 바닥까지 숙이면 닿음
        var low = parts; low[0].p.y = 0.02
        XCTAssertNotNil(ToyTouch.hit(low, dist: { ToyTouch.boxDist($0, center: c, half: self.ball, yaw: 0) }))
    }

    /// 돌린 상자: 로프를 몸과 나란히 두면 옆 틈만 봄 (긴 쪽 길이로 밀지 않음)
    func testOrientedBox() {
        XCTAssertEqual(ToyTouch.boxDist(SIMD3<Float>(0.2, 0, 0), center: .zero, half: rope, yaw: 0), 0.095, accuracy: 1e-4)
        XCTAssertEqual(ToyTouch.boxDist(SIMD3<Float>(0.2, 0, 0), center: .zero, half: rope, yaw: .pi / 2), 0.182, accuracy: 1e-3)
    }
}
