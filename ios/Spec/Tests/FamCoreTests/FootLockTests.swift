import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.6 발 고정 + 다리 IK (FamCore/FootLock.swift — 앱 Dog.plantFeet 가 같은 함수를 씀).
/// 동작 자료 대신 단순한 네 발 걸음(앞왼·앞오·뒤왼·뒤오, 디딘 동안 발이 동작 빠르기로 뒤로 감)과 단순한 다리 세 마디로 흉내 냄
final class FootLockTests: XCTestCase {
    private let dt: Float = 1 / 90
    private let home: [SIMD3<Float>] = [SIMD3(0.05, 0, 0.1), SIMD3(-0.05, 0, 0.1), SIMD3(0.05, 0, -0.1), SIMD3(-0.05, 0, -0.1)]

    private func ry(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: SIMD3<Float>(0, 1, 0)) }

    /// 걸음 동작 흉내: t 초에 발 넷 (fk 좌표, y = 바닥 위 높이). 디딤 60%, 디딘 동안 vc 로 뒤로
    private func gait(_ t: Float, vc: Float = 0.4, period: Float = 0.5) -> [SIMD3<Float>] {
        let duty: Float = 0.6, offs: [Float] = [0, 0.5, 0.75, 0.25]
        let len = vc * period * duty
        return (0..<4).map { (k: Int) -> SIMD3<Float> in
            var s = (t / period + offs[k]).truncatingRemainder(dividingBy: 1)
            if s < 0 { s += 1 }
            var a = home[k]
            if s < duty { a.z += len / 2 - vc * period * s }
            else {
                let w = (s - duty) / (1 - duty)
                a.z += -len / 2 + len * w * w * (3 - 2 * w)
                a.y = 0.02 * sin(.pi * w)
            }
            return a
        }
    }

    /// 몸을 움직이며 발 고정을 돌림 — 디딘 발의 세계 미끄러짐 빠르기 평균(m/s)과 가장 큰 어긋남
    private func run(lock on: Bool, mode: FootLock.Mode, secs: Float, v: Float, omega: Float, side: Float = 0,
                     paws: (Float) -> [SIMD3<Float>]) -> (slide: Float, maxO: Float, stepped: Bool) {
        var fl = FootLock()
        var p = SIMD3<Float>.zero, yaw: Float = 0
        var prevW: [SIMD3<Float>?] = [nil, nil, nil, nil]
        var sum: Float = 0, n = 0, maxO: Float = 0, stepped = false
        let frames = Int(secs / dt)
        for i in 0..<frames {
            let t = Float(i) * dt
            yaw += omega * dt
            let q = ry(yaw)
            p += q.act(SIMD3<Float>(side, 0, v)) * dt
            let a = paws(t)
            let o = on ? fl.step(dt: dt, pos: p, rot: q, g: 1, paws: a, mode: mode, u: 1) : [SIMD3<Float>](repeating: .zero, count: 4)
            for k in 0..<4 {
                maxO = max(maxO, simd_length(SIMD2<Float>(o[k].x, o[k].z)))
                if o[k].y > 0.001 { stepped = true }
                let planted = on ? (fl.legs[k].planted && fl.legs[k].stepT < 0) : a[k].y < FootLock.lo
                if planted {
                    let w = p + q.act(a[k] + o[k])
                    if let pw = prevW[k], t > 0.5 {
                        sum += simd_length(SIMD2<Float>(w.x - pw.x, w.z - pw.z)) / dt; n += 1
                    }
                    prevW[k] = w
                } else { prevW[k] = nil }
            }
        }
        return (n > 0 ? sum / Float(n) : 0, maxO, stepped)
    }

    func testStandStillIsUnchanged() {
        let r = run(lock: true, mode: .still, secs: 2, v: 0, omega: 0) { _ in self.home }
        XCTAssertLessThan(r.maxO, 1e-6, "몸이 가만있으면 발은 동작 그대로")
        XCTAssertFalse(r.stepped)
    }

    func testStandPushedFeetStayAndStep() {
        let off = run(lock: false, mode: .still, secs: 2, v: 0, omega: 0, side: 0.15) { _ in self.home }
        let on = run(lock: true, mode: .still, secs: 2, v: 0, omega: 0, side: 0.15) { _ in self.home }
        XCTAssertGreaterThan(off.slide, 0.14, "고치기 전: 밀린 만큼 네 발이 미끄러짐")
        XCTAssertLessThan(on.slide, 0.03, "디딘 발은 거의 미끄러지지 않음 (\(on.slide))")
        XCTAssertTrue(on.stepped, "어긋나면 발을 들어 옮겨 디딤")
        XCTAssertLessThanOrEqual(on.maxO, FootLock.cap + 1e-4)
    }

    func testStandRotateFeetStay() {
        let off = run(lock: false, mode: .still, secs: 2, v: 0, omega: 1.5) { _ in self.home }
        let on = run(lock: true, mode: .still, secs: 2, v: 0, omega: 1.5) { _ in self.home }
        XCTAssertGreaterThan(off.slide, 0.1)
        XCTAssertLessThan(on.slide, off.slide * 0.25, "제자리에서 몸만 돌 때 발 미끄러짐 (\(off.slide) → \(on.slide))")
    }

    func testWalkTurnSlideReduced() {
        let off = run(lock: false, mode: .loco, secs: 4, v: 0.4, omega: 1.8) { self.gait($0) }
        let on = run(lock: true, mode: .loco, secs: 4, v: 0.4, omega: 1.8) { self.gait($0) }
        XCTAssertGreaterThan(off.slide, 0.05, "고치기 전: 돌며 걸으면 디딘 발이 미끄러짐 (\(off.slide))")
        XCTAssertLessThan(on.slide, off.slide * 0.4, "돌며 걸을 때 발 미끄러짐 (\(off.slide) → \(on.slide))")
        XCTAssertLessThanOrEqual(on.maxO, FootLock.cap + 1e-4)
    }

    func testWalkFasterThanClipSlideReduced() {
        // 앱처럼 발 박자는 1.5배까지만 따라감 (DogAnimator stepK) — 나머지 1.2배만큼이 미끄러짐
        let off = run(lock: false, mode: .loco, secs: 4, v: 0.4 * 1.8, omega: 0) { self.gait($0 * 1.5) }
        let on = run(lock: true, mode: .loco, secs: 4, v: 0.4 * 1.8, omega: 0) { self.gait($0 * 1.5) }
        XCTAssertGreaterThan(off.slide, 0.08)
        XCTAssertLessThan(on.slide, off.slide * 0.3, "동작보다 빨리 나갈 때 발 미끄러짐 (\(off.slide) → \(on.slide))")
    }

    func testWalkStraightMatchesClip() {
        // 몸이 동작 빠르기로 곧게 가면 어긋남이 생기지 않음 (원래도 맞았던 경우는 그대로)
        let on = run(lock: true, mode: .loco, secs: 3, v: 0.4, omega: 0) { self.gait($0) }
        XCTAssertLessThan(on.maxO, 0.012)
        XCTAssertLessThan(on.slide, 0.02)
    }

    func testOffDecaysAndTeleportResets() {
        var fl = FootLock()
        var p = SIMD3<Float>.zero
        for _ in 0..<60 { p.x += 0.15 * dt; _ = fl.step(dt: dt, pos: p, rot: ry(0), g: 1, paws: home, mode: .loco, u: 1) }
        XCTAssertGreaterThan(fl.legs.map { simd_length($0.o) }.max()!, 0.01)
        var o: [SIMD3<Float>] = []
        for _ in 0..<45 { o = fl.step(dt: dt, pos: p, rot: ry(0), g: 1, paws: home, mode: .off, u: 1) }
        XCTAssertLessThan(o.map { simd_length($0) }.max()!, 0.002, "끄면 0.5초 안에 동작대로 돌아감")
        for _ in 0..<60 { p.x += 0.15 * dt; _ = fl.step(dt: dt, pos: p, rot: ry(0), g: 1, paws: home, mode: .loco, u: 1) }
        p.x += 1
        o = fl.step(dt: dt, pos: p, rot: ry(0), g: 1, paws: home, mode: .loco, u: 1)
        XCTAssertLessThan(o.map { simd_length($0) }.max()!, 1e-6, "순간 이동하면 처음부터")
    }

    func testTwoBoneReachesTarget() {
        let T0 = SIMD3<Float>(0, 0, 0), T1 = SIMD3<Float>(0, -0.1, 0.02), T2 = SIMD3<Float>(0, -0.2, 0)
        for d in [SIMD3<Float>(0.03, 0, 0.02), SIMD3<Float>(0, 0.05, -0.03), SIMD3<Float>(-0.02, 0.01, 0.04)] {
            let t = T2 + d
            let (qa, qb) = FootLock.twoBone(T0, T1, T2, t)
            let E = T0 + qa.act(T1 - T0)
            let W = E + (qb * qa).act(T2 - T1)
            XCTAssertLessThan(simd_distance(W, t), 1e-4, "손목이 목표에 닿음 \(d)")
            XCTAssertEqual(simd_distance(E, T0), simd_distance(T1, T0), accuracy: 1e-5)
            XCTAssertEqual(simd_distance(W, E), simd_distance(T2, T1), accuracy: 1e-5)
            XCTAssertGreaterThan(E.z, 0, "원래 굽은 쪽으로 굽음")
        }
    }

    /// 지역 돌림을 고친 뒤 다시 계산하면 손목이 그만큼 옮겨지고, 발(손목) 세계 돌림과 몸은 그대로
    func testSolveMovesWristKeepsPaw() {
        let parent = [-1, 0, 1, 2]
        let off: [SIMD3<Float>] = [.zero, SIMD3(0.05, -0.02, 0.1), SIMD3(0, -0.1, 0.01), SIMD3(0, -0.1, -0.01)]
        func fk(_ q: [simd_quatf]) -> (T: [SIMD3<Float>], W: [simd_quatf]) {
            var T = [SIMD3<Float>](repeating: .zero, count: 4), W = q
            for i in 0..<4 where parent[i] >= 0 {
                W[i] = W[parent[i]] * q[i]
                T[i] = T[parent[i]] + W[parent[i]].act(off[i])
            }
            return (T, W)
        }
        var q = [ry(0.4), simd_quatf(angle: 0.5, axis: SIMD3<Float>(1, 0, 0)), simd_quatf(angle: -1.0, axis: SIMD3<Float>(1, 0, 0)), simd_quatf(angle: 0.1, axis: SIMD3<Float>(0, 0, 1))]
        let before = fk(q)
        let o = SIMD3<Float>(0.02, 0, -0.015)
        let used = FootLock.solve(&q, parent: parent, T: before.T, starts: [1], offs: [o])
        let after = fk(q)
        XCTAssertLessThan(simd_distance(used[0], o), 1e-6, "닿는 거리 안이면 줄이지 않음")
        XCTAssertLessThan(simd_distance(after.T[3], before.T[3] + o), 1e-4)
        XCTAssertLessThan(simd_distance(after.T[1], before.T[1]), 1e-6, "어깨는 그대로")
        XCTAssertGreaterThan(abs(simd_dot(after.W[3].vector, before.W[3].vector)), 1 - 1e-5, "발 세계 돌림은 그대로")
        XCTAssertGreaterThan(abs(simd_dot(after.W[0].vector, before.W[0].vector)), 1 - 1e-6)
    }

    /// 0.14.11: 발바닥 자리(tips)를 주면 발목도 둘째 마디가 돈 만큼의 반을 같이 돌아 발목 꺾임이 반쯤으로 줄고, 발바닥은 그대로 목표에 감
    func testSolveSharesHockBend() {
        let parent = [-1, 0, 1, 2]
        let off: [SIMD3<Float>] = [.zero, SIMD3(0.04, -0.02, -0.12), SIMD3(0, -0.12, 0.06), SIMD3(0, -0.12, -0.07)]
        let tipL = SIMD3<Float>(0, -0.035, 0.025)
        func fk(_ q: [simd_quatf]) -> (T: [SIMD3<Float>], W: [simd_quatf]) {
            var T = [SIMD3<Float>](repeating: .zero, count: 4), W = q
            for i in 0..<4 where parent[i] >= 0 {
                W[i] = W[parent[i]] * q[i]
                T[i] = T[parent[i]] + W[parent[i]].act(off[i])
            }
            return (T, W)
        }
        let id = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        for o in [SIMD3<Float>(0.04, 0, 0), SIMD3<Float>(0.03, 0, 0.03), SIMD3<Float>(0, 0, -0.04), SIMD3<Float>(-0.03, 0.01, 0)] {
            let q0 = [ry(0.3), id, id, id]
            let b = fk(q0)
            let tip = b.W[3].act(tipL)
            var qp = q0, qs = q0
            FootLock.solve(&qp, parent: parent, T: b.T, starts: [1], offs: [o])
            FootLock.solve(&qs, parent: parent, T: b.T, starts: [1], offs: [o], tips: [tip])
            let p = fk(qp), s = fk(qs)
            let want = b.T[3] + tip + o
            XCTAssertLessThan(simd_distance(s.T[3] + s.W[3].act(tipL), want), 1e-3, "발바닥은 목표에 \(o)")
            func bend(_ q: simd_quatf) -> Float { 2 * acos(min(1, abs(q.vector.w))) }
            XCTAssertLessThan(bend(qs[3]), bend(qp[3]) * 0.65 + 1e-4, "발목 꺾임이 줄어듦 \(o)")
            XCTAssertLessThan(2 * acos(min(1, abs(simd_dot(s.W[3].vector, b.W[3].vector)))), 0.25, "발 기울기는 15° 안 \(o)")
            _ = p
        }
    }

    /// 12/25: 일어서는 동안 발을 올릴 수 있는 높이 — 그만큼 올리면 안쪽 각이 꼭 foldMin, 이미 접힌 다리는 0
    func testFoldRoom() {
        func inner(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Float {
            acos(max(-1, min(1, simd_dot(simd_normalize(a - b), simd_normalize(c - b)))))
        }
        let T0 = SIMD3<Float>(0, 0.18, 0), T1 = SIMD3<Float>(0, 0.10, 0.02), T2 = SIMD3<Float>(0, 0.02, 0)
        let r = FootLock.foldRoom(T0, T1, T2)
        XCTAssertGreaterThan(r, 0.02); XCTAssertLessThan(r, 0.16)
        let up = T2 + SIMD3<Float>(0, r, 0)
        let (a, _) = FootLock.twoBone(T0, T1, T2, up)
        XCTAssertEqual(inner(T0, T0 + a.act(T1 - T0), up), FootLock.foldMin, accuracy: 0.01)
        let folded = SIMD3<Float>(0, 0.15, 0.0)
        XCTAssertLessThan(inner(T0, T1, folded), FootLock.foldMin)
        XCTAssertEqual(FootLock.foldRoom(T0, T1, folded), 0, accuracy: 1e-6)
    }

    func testReachLimitKeepsLegLength() {
        let T0 = SIMD3<Float>(0, 0, 0), T1 = SIMD3<Float>(0, -0.1, 0.03), T2 = SIMD3<Float>(0, -0.19, 0)
        let full = simd_length(T1 - T0) + simd_length(T2 - T1)
        let o = FootLock.reachLimit(T0, T1, T2, SIMD3<Float>(0, 0, 0.08))
        XCTAssertLessThanOrEqual(simd_length(T2 + o - T0), FootLock.reach * full + 1e-5, "다 편 다리보다 더 멀리 두지 않음 (발이 뜨지 않게)")
        XCTAssertGreaterThan(simd_length(o), 0.03, "닿는 데까지는 옮김")
        // 이미 그 한도까지 편 다리는 더 펴지 않음
        let straight = FootLock.reachLimit(T0, SIMD3<Float>(0, -0.1, 0.005), SIMD3<Float>(0, -0.2, 0), SIMD3<Float>(0, 0, 0.08))
        XCTAssertLessThan(simd_length(straight), 1e-4)
        let back = FootLock.reachLimit(T0, T1, T2, SIMD3<Float>(0, 0.03, 0.02))      // 다리가 짧아지는 쪽은 그대로
        XCTAssertLessThan(simd_distance(back, SIMD3<Float>(0, 0.03, 0.02)), 1e-6)
    }
}
