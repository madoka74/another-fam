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

    /// 앞에 누운 팸을 서지 않고 둥글게 돌아 지나감: 0.1초마다 고르며 걸어 목표에 닿고, 몸은 한 번도 닿지 않음 (크기마다)
    func testCurvesAround() {
        for size: Float in [0.6, 1.0, 1.5] {
            let other = body(V(0.02, 1), V(1, 0))
            var me = WalkAhead.Me(at: .zero, yaw: 0, size: size, v: 0.36 * size, om: 0.36 / 0.2)
            let goal = V(0, 2.2), side = V(0.55 * max(1, size), 1)
            var path = [side, goal], k: Float = 0, t = 0, worst: Float = 9
            while simd_distance(me.at, goal) > 0.12 && t < 2400 {
                if path.count > 1, simd_dot(path[1] - path[0], me.at - path[0]) > 0 { path.removeFirst() }
                if t % 6 == 0 {
                    let r = WalkAhead.steer(me, path: path, last: k, tight: true, movers: [other], ok: { _ in true }, person: { _, _, _ in false })
                    k = r.k
                    XCTAssertTrue(r.clear.map { $0 > 0.1 } ?? true, "크기 \(size) \(t)")
                }
                me.yaw += k * me.om / 60
                me.at += V(sin(me.yaw), cos(me.yaw)) * me.v / 60
                let c = me.body(me.at, me.yaw)
                worst = min(worst, WalkAhead.segSeg(c.a, c.b, other.a, other.b) - c.w - other.w)
                t += 1
            }
            XCTAssertLessThan(t, 2400, "크기 \(size) 못 닿음"); XCTAssertGreaterThan(worst, 0, "크기 \(size)")
        }
    }
    /// 바로 앞이 벽이면 막혔다고 하고, 서 있다 돌아 나설 때 곁의 팸을 스치면 알아챔
    func testBlockedNow() {
        let me = WalkAhead.Me(at: .zero, yaw: 0, size: 1, v: 0.36, om: 1.8)
        XCTAssertLessThan(WalkAhead.steer(me, path: [V(0, 1)], last: 0, tight: true, movers: [], ok: { $0.y < 0.03 && abs($0.x) < 0.05 }, person: { _, _, _ in false }).clear ?? 9, 0.1)
        let near = body(V(0.1, 0.38), V(1, 0))
        XCTAssertTrue(WalkAhead.arcHits(me, to: V(-0.8, -0.1), look: 0.45, movers: [near], ok: { _ in true }, person: { _, _, _ in false }))
        XCTAssertFalse(WalkAhead.arcHits(me, to: V(0, -1), look: 0.45, movers: [], ok: { _ in true }, person: { _, _, _ in false }))
    }

    /// 코앞이 막히면 트인 쪽을 고르고, 사방이 막히면 nil, 도는 길목의 물건은 반대로 돌아 피함
    func testOpenHeading() {
        let me = WalkAhead.Me(at: .zero, yaw: 0, size: 1, v: 0.36, om: 1.8)
        let r = WalkAhead.openHeading(me, want: 0, movers: [body(V(0, 0.36), V(1, 0))], ok: { _ in true }, person: { _, _, _ in false }, solid: { _ in false })
        XCTAssertNotNil(r); XCTAssertGreaterThan(cos(r?.yaw ?? 9), -0.6); XCTAssertGreaterThan(abs(r?.yaw ?? 0), 0.3)
        XCTAssertNil(WalkAhead.openHeading(me, want: 0, movers: [], ok: { simd_length($0) < 0.2 }, person: { _, _, _ in false }, solid: { _ in false }))
        let s = WalkAhead.openHeading(me, want: 1.6, movers: [], ok: { simd_length($0) < 0.16 || $0.x > 0.1 }, person: { _, _, _ in false }, solid: { $0 > 0.4 && $0 < 0.9 })
        XCTAssertEqual(s?.left, false)
    }
}
