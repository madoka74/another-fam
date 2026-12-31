import XCTest
import simd
@testable import FamCore

/// 0.14.88 장난감은 건드려야만 움직임 (FamCore ToyRest — 앱 PlaySession.restToys 가 같은 셈을 씀)
final class ToyRestTests: XCTestCase {
    private let dt = 1.0 / 60

    /// 기울거나 떠는 면 위에서도, 건드린 힘이 다하면 잠들고 그 사이 간 거리가 짧음
    private func run(slope: Float, shake: Float, v0: Float, friction: Float) -> (slept: Double?, went: Float) {
        var r = ToyRest(), x: Float = 0, v = v0, t = 100.0
        r.wake(.hand, t: t)
        var g = SystemRandomNumberGenerator()
        for _ in 0..<(60 * 60) {
            t += dt
            v += slope * 9.8 * Float(dt)
            let f = friction * Float(dt)
            v = abs(v) <= f ? 0 : v - (v > 0 ? f : -f)
            let j = shake > 0 ? Float.random(in: -shake...shake, using: &g) : 0
            x += v * Float(dt)
            switch r.step(pos: SIMD3<Float>(x + j * 0.01, 0.02, 0), v: SIMD3<Float>(v + j, 0, 0), t: t) {
            case .sleep: return (t - 100, x)
            case .drag(let a): let k = a * Float(dt); v = abs(v) <= k ? 0 : v - (v > 0 ? k : -k)
            case .none: break
            }
        }
        return (nil, x)
    }

    func testAlwaysFallsAsleep() {
        let flat = run(slope: 0, shake: 0, v0: 0, friction: 7)
        XCTAssertLessThan(flat.slept ?? 99, 1.2)
        // 스캔 그물이 떨려 순간 빠르기가 늘 3cm/s 를 넘어도 (전 규칙은 영영 안 잠들었음)
        XCTAssertLessThan(run(slope: 0, shake: 0.12, v0: 0, friction: 7).slept ?? 99, 3)
        // 3° 기운 면 위의 공 (구름 저항 없음)
        let ball = run(slope: 0.05, shake: 0, v0: 0, friction: 0.1)
        XCTAssertNotNil(ball.slept); XCTAssertLessThan(ball.slept ?? 99, 9)
        // 던진 공은 굴러가도 됨
        XCTAssertGreaterThan(run(slope: 0, shake: 0, v0: 2.5, friction: 0.8).went, 2)
    }

    /// 물리가 밀려 자리가 그대로여도, 빠르기가 남았거나 공중이면 재우지 않음 (공중에 떠서 잠들던 것)
    func testStalledPhysicsDoesNotFreezeInAir() {
        var r = ToyRest(), t = 0.0; r.wake(.hand, t: 0)
        for _ in 0..<600 { t += dt; XCTAssertNotEqual(r.step(pos: SIMD3<Float>(0, 1, 0), v: SIMD3<Float>(0.3, 0.8, 1.6), t: t), .sleep) }
        r.wake(.support, t: t); let t0 = t
        var slept = false
        for _ in 0..<150 { t += dt; if r.step(pos: SIMD3<Float>(0, 0.43, 0), v: SIMD3<Float>(0, -0.05, 0), t: t) == .sleep, r.maySleep(inAir: true, t: t) { slept = true } }
        XCTAssertLessThan(t - t0, 3); XCTAssertFalse(slept)
        XCTAssertTrue(r.maySleep(inAir: false, t: t))
    }

    /// 떨림(자리는 조금씩 바뀌는데 3cm 안)은 4초면 재움 — 물리가 도는 중이므로
    func testJitterStillSleeps() {
        var r = ToyRest(), t = 0.0, n = 0
        r.wake(.hand, t: 0)
        for k in 0..<600 { t += dt; n += 1; if r.step(pos: SIMD3<Float>(k % 2 == 0 ? 0 : 0.004, 0.03, 0), v: SIMD3<Float>(0.35, 0, 0), t: t) == .sleep { break } }
        XCTAssertLessThan(n, 300)
    }

    func testTipTwiceThenLeave() {
        var r = ToyRest(), t = 10.0, n = 0
        r.wake(.hand, t: t)
        for _ in 0..<3600 {
            t += dt
            if r.mayTip(t) { r.wake(.tip, t: t); n += 1; continue }
            if r.step(pos: .zero, v: .zero, t: t) == .sleep { break }
        }
        XCTAssertEqual(n, ToyRest.maxTips, "벽에 기대 선 것을 끝없이 넘어뜨리면 안 됨")
        XCTAssertEqual(r.cause, .hand)
    }

    /// 오래 튀는 공은 저절로가 아니고, 느려진 뒤 기어가는 것은 저절로
    func testLongBounceIsNotAlone() {
        var r = ToyRest(), t = 0.0
        r.wake(.hand, t: 0)
        for _ in 0..<600 { t += dt; _ = r.step(pos: SIMD3<Float>(Float(t), 0.2, 0), v: SIMD3<Float>(0.8, 0.5, 0), t: t) }
        XCTAssertFalse(r.alone(t))
        for _ in 0..<60 { t += dt; _ = r.step(pos: SIMD3<Float>(Float(t), 0.02, 0), v: SIMD3<Float>(0.1, 0, 0), t: t) }
        XCTAssertTrue(r.alone(t))
    }

    func testCornerOnlyWhileRolling() {
        var r = ToyRest(), t = 0.0
        r.wake(.hand, t: t)
        _ = r.step(pos: .zero, v: SIMD3<Float>(1, 0, 0), t: t)
        XCTAssertTrue(r.mayCorner(speed: 0.2))
        XCTAssertFalse(r.mayCorner(speed: 0.01), "멈춘 것은 굴리지 않음")
        t += 1; r.wake(.corner, t: t)
        XCTAssertFalse(r.mayCorner(speed: 0.2), "한 번만")
        var q = ToyRest(); q.wake(.hand, t: 0); _ = q.step(pos: .zero, v: SIMD3<Float>(0.1, 0, 0), t: 0)
        XCTAssertFalse(q.mayCorner(speed: 0.1), "살며시 내려놓은 것은 구석이어도 그 자리")
    }

    /// 받침: 셈이 처음부터 틀려 있어도(소파·러그) 깨우지 않고, 정말 달라질 때만
    func testWakesOnlyWhenBaseChanges() {
        var b = ToyBase(); b.gap = 0.05
        for k in 0..<500 { XCTAssertFalse(b.roomLost(0.05 + (k % 2 == 0 ? 0.03 : -0.03))) }
        XCTAssertFalse(b.roomLost(nil)); XCTAssertFalse(b.roomLost(nil)); XCTAssertFalse(b.roomLost(0.05))
        XCTAssertFalse(b.roomLost(0.4)); XCTAssertFalse(b.roomLost(0.4)); XCTAssertTrue(b.roomLost(0.4), "소파를 치우면 떨어져야 함")
        // 잠드는 순간 그물이 비어 바닥(45cm 밑)이 적혔어도, 곧 소파(3cm)가 보이면 그것을 기준으로
        var h = ToyBase(); h.gap = 0.45
        XCTAssertFalse(h.roomLost(0.03)); XCTAssertFalse(h.roomLost(0.45)); XCTAssertFalse(h.roomLost(0.45)); XCTAssertTrue(h.roomLost(0.45))
        // 가장자리에 걸쳐 헛깨움 두 번이면 그만
        var e = ToyRest(); e.wake(.hand, t: 0)
        for k in 0..<2 { XCTAssertTrue(e.mayRoomWake); e.roomWake(y: 0.45, t: Double(k + 1)); e.slept(y: 0.449) }
        XCTAssertFalse(e.mayRoomWake); e.wake(.pet, t: 9); XCTAssertTrue(e.mayRoomWake)
        var c = ToyBase(); c.on = [(id: "a", at: SIMD3<Float>(1, 0, 0))]
        XCTAssertNil(c.lost { _ in SIMD3<Float>(1.01, 0, 0) })
        XCTAssertEqual(c.lost { _ in nil }, "a")
        XCTAssertEqual(c.lost { _ in SIMD3<Float>(1.1, 0, 0) }, "a")
    }

    func testWatchSeesOnlyUntouched() {
        let w = ToyWatch()
        func go(_ alone: Bool, _ t0: Double, step: Float) -> [String] {
            var l: [String] = [], x: Float = 0
            for k in 0..<600 {
                if k < 120 { x += step }
                var s = ToyWatch.Sample(id: "b", name: "공", pos: SIMD3<Float>(x, 0.02, 0)); s.alone = alone; s.why = "까닭"
                l += w.feed([s], t: t0 + Double(k) * dt).map { $0.line }
            }
            return l
        }
        XCTAssertEqual(go(false, 0, step: 0.002).count, 0, "건드린 것은 세지 않음")
        w.rebase()
        XCTAssertEqual(go(true, 100, step: 0).count, 0)
        w.rebase()
        let got = go(true, 200, step: 0.001)
        XCTAssertEqual(got.count, 1); XCTAssertTrue(got.first?.contains("12cm") ?? false, got.first ?? "")
    }
}
