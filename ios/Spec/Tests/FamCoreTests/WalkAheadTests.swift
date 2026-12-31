import XCTest
import simd
@testable import FamCore

/// 0.14.85 걸으며 앞 보기
final class WalkAheadTests: XCTestCase {
    typealias V = SIMD2<Float>
    private func body(_ c: V, _ f: V, v: Float = 0) -> WalkAhead.Mover { .init(a: c - f * 0.15, b: c + f * 0.19, w: 0.06, v: f * v) }

    /// 길 앞에 누운 팸은 닿기 훨씬 전에 보이고, 옆으로 비켜난 팸은 막힘이 아님
    func testSeesAhead() {
        let path = [V(0, 2)]
        let hit = WalkAhead.blocked(from: .zero, path: path, look: 1.5, speed: 0.4, half: 0.08, movers: [body(V(0, 1), V(1, 0))]) { _ in true }
        XCTAssertNotNil(hit); XCTAssertEqual(hit?.at ?? 0, 0.86, accuracy: 0.08)
        XCTAssertNil(WalkAhead.blocked(from: .zero, path: path, look: 1.5, speed: 0.4, half: 0.08, movers: [body(V(0.5, 1), V(0, 1))]) { _ in true })
        // 벽 칸
        XCTAssertEqual(WalkAhead.blocked(from: .zero, path: path, look: 1.5, speed: 0.4, half: 0.08, movers: []) { $0.y < 0.7 }?.at ?? 0, 0.7, accuracy: 0.06)
    }
    /// 지나가는 팸: 내가 닿을 때 이미 지나갔으면 막힘이 아니고, 그때 내 앞에 오면 막힘
    func testMoving() {
        let path = [V(0, 2)]
        let gone = body(V(0.1, 1), V(1, 0), v: 0.4), comes = body(V(-0.9, 1), V(1, 0), v: 0.4)
        XCTAssertNil(WalkAhead.blocked(from: .zero, path: path, look: 1.6, speed: 0.4, half: 0.08, movers: [gone]) { _ in true })
        XCTAssertNotNil(WalkAhead.blocked(from: .zero, path: path, look: 1.6, speed: 0.4, half: 0.08, movers: [comes]) { _ in true })
    }
    /// 길찾기 원 밖을 스치는 곧은 길은 앞 보기에서도 막히지 않음 (두 셈이 엇갈리지 않음)
    func testAgree() {
        for k in 0..<36 {
            let a = Float(k) * .pi / 18, m = body(V(0, 1), V(sin(a), cos(a)))
            let cs = WalkAhead.circles(m, me: .zero, vel: V(0, 0.4), half: 0.11)
            let x = cs.map { $0.c.x + $0.r }.max()!
            XCTAssertNil(WalkAhead.blocked(from: V(x, -0.5), path: [V(x, 3)], look: 3, speed: 0.4, half: 0.08, movers: [m]) { _ in true }, "\(k)")
        }
    }
    /// 마주 오면 둘 다 제 오른쪽으로, 앞서 멀어지는 팸은 비켜 갈 것 없음
    func testHeadOn() {
        let c = WalkAhead.circles(body(V(0, 2), V(0, -1), v: 0.4), me: .zero, vel: V(0, 0.4), half: 0.11)
        XCTAssertTrue(c.allSatisfy { $0.c.x > 0 })          // +z 를 볼 때 왼쪽은 +x
        XCTAssertTrue(WalkAhead.circles(body(V(0, 2), V(0, 1), v: 0.5), me: .zero, vel: V(0, 0.4), half: 0.11).isEmpty)
    }
    /// 이미 붙어 선 팸에게서 멀어지는 길은 막지 않음
    func testLeaving() {
        XCTAssertNil(WalkAhead.blocked(from: .zero, path: [V(0, 1)], look: 1, speed: 0.4, half: 0.08, movers: [body(V(0.08, -0.05), V(1, 0))]) { _ in true })
    }
}
