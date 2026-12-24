import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.11 이상 동작 감시 (FamCore/Anomaly.swift — 앱 PlaySession 이 같은 감시를 씀).
/// 0.14.9 에서 본 증상을 숫자로 흉내 내어 잡히는지, 보통 걸음·쉬기·뛰기는 잡히지 않는지 봄
final class AnomalyTests: XCTestCase {
    private let dt = 1.0 / 60

    private func smp(_ id: String, _ p: SIMD3<Float>, yaw: Float = 0, act: String = "wander", phase: Int = 0,
                     clip: String = "stand", gait: String? = nil, g: Float = 1) -> AnomalyWatch.Sample {
        var s = AnomalyWatch.Sample(id: id, name: id, act: act, phase: phase, clip: clip, posture: "stand", gait: gait, pos: p, yaw: yaw, g: g)
        s.support = 0
        return s
    }

    /// 걸음 동작으로 0.4m/s 걸음: 아무것도 안 잡힘
    func testNormalWalkIsQuiet() {
        let w = AnomalyWatch()
        var t = 0.0
        for i in 0..<600 {
            let x = Float(i) * Float(dt) * 0.4
            _ = w.feed([smp("a", SIMD3(x, 0, 0), yaw: .pi / 2, clip: "walk", gait: "walk")], t: t)
            t += dt
        }
        XCTAssertEqual(w.total, 0, "\(w.summary())")
    }

    /// 0.14.9 타샤: 다리 안 움직이고 1m 가까이 쭉 미끄러짐 — 끝날 때 간 거리로 남김
    func testSlideWithoutLegs() {
        let w = AnomalyWatch()
        var t = 0.0, lines: [String] = []
        for i in 0..<240 {
            let x = min(0.9, Float(i) * Float(dt) * 0.5)
            lines += w.feed([smp("타샤", SIMD3(x, 0, 0), act: "perch", phase: 3)], t: t).map(\.line)
            t += dt
        }
        XCTAssertEqual(w.counts[.slide], 1)
        XCTAssertTrue(lines.contains { $0.contains("미끄러짐 90cm") }, "\(lines)")
        // 뛰는 중·안김은 세지 않음
        let w2 = AnomalyWatch()
        t = 0
        for i in 0..<240 {
            var s = smp("b", SIMD3(Float(i) * 0.01, 0, 0))
            s.airborne = i < 120
            s.held = i >= 120
            _ = w2.feed([s], t: t); t += dt
        }
        XCTAssertNil(w2.counts[.slide])
    }

    /// 0.14.9 깨몽·도카: 무릎 위에 안긴 도카 몸으로 달려온 깨몽 머리가 들어감 — 높이 띠가 겹치면 안긴 팸도 셈
    func testOverlapWithHeldPet() {
        let w = AnomalyWatch()
        var t = 0.0
        for _ in 0..<60 {
            var doka = smp("도카", SIMD3(0, 0.12, 0), yaw: 0, act: "held", g: 0.8)
            doka.held = true
            let kkae = smp("깨몽", SIMD3(0.02, 0, 0.22), yaw: .pi, act: "come", phase: 1, g: 1)
            _ = w.feed([doka, kkae], t: t); t += dt
        }
        XCTAssertEqual(w.counts[.overlap], 1)
        // 높이가 다르면 (소파 위 무릎 — 50cm 위) 겹침이 아님
        let w2 = AnomalyWatch()
        t = 0
        for _ in 0..<60 {
            var doka = smp("도카", SIMD3(0, 0.55, 0), act: "held", g: 0.8)
            doka.held = true
            _ = w2.feed([doka, smp("깨몽", SIMD3(0.02, 0, 0.22), yaw: .pi)], t: t); t += dt
        }
        XCTAssertNil(w2.counts[.overlap])
        // 맞붙어 노는 중은 뺌
        let w3 = AnomalyWatch()
        t = 0
        for _ in 0..<60 {
            var a = smp("a", SIMD3(0, 0, 0)), b = smp("b", SIMD3(0.03, 0, 0.1))
            a.touchOK = true; b.touchOK = true
            _ = w3.feed([a, b], t: t); t += dt
        }
        XCTAssertNil(w3.counts[.overlap])
    }

    /// 0.14.9 간식 매트: 숙였다 섰다(sniff_ground ↔ stand)만 끝없이 — 되풀이로 한 번
    func testSnuffleLoop() {
        let w = AnomalyWatch()
        var t = 0.0, lines: [String] = []
        for i in 0..<(60 * 40) {
            let c = (i / 25) % 2 == 0 ? "sniff_ground" : "stand"
            lines += w.feed([smp("깨몽", SIMD3(0, 0, 0), act: "scratch(snuffle)", phase: 3, clip: c)], t: t).map(\.line)
            t += dt
        }
        XCTAssertEqual(w.counts[.loop], 1, "\(w.summary())")
        XCTAssertTrue(lines.contains { $0.contains("sniff_ground") }, "\(lines)")
        // 한 번이지만 끝까지 이어짐 — 이어진 시간으로 잡음 (화면 없는 시뮬레이션이 견줌)
        XCTAssertGreaterThan(w.duration(.loop), 15, "\(w.duration(.loop))")
        XCTAssertEqual(w.duration(.float), 0)
    }

    /// 0.14.12 사람이 쓰다듬을 때 pet_head 가 손질마다 새로 시작 — 되풀이로 세지 않음. 같은 되풀이가 혼자 하는 일이면 그대로 잡음
    func testUserLedNotLoop() {
        let w = AnomalyWatch()
        var t = 0.0
        for i in 0..<(60 * 40) {
            let c = (i / 25) % 2 == 0 ? "pet_head" : "stand"
            var a = smp("깨몽", SIMD3(0, 0, 0), act: "petted", clip: c)
            a.userLed = true
            _ = w.feed([a], t: t)
            t += dt
        }
        XCTAssertNil(w.counts[.loop], "\(w.summary())")
        // 쓰다듬기가 끝난 뒤 혼자 같은 짓을 되풀이하면 잡음
        for i in 0..<(60 * 40) {
            let c = (i / 25) % 2 == 0 ? "sniff_ground" : "stand"
            _ = w.feed([smp("깨몽", SIMD3(0, 0, 0), act: "scratch(snuffle)", phase: 3, clip: c)], t: t)
            t += dt
        }
        XCTAssertEqual(w.counts[.loop], 1, "\(w.summary())")
    }

    /// 0.14.47 한 끼 먹는 동안 숙임 ↔ 씹기는 정상. 다가가다 그만두기(eat 0 ↔ idle)는 그대로 잡음
    func testEatingIsNotLoop() {
        let w = AnomalyWatch()
        var t = 0.0
        for i in 0..<(60 * 60) {
            let lift = (i / 60) % 4 == 3
            _ = w.feed([smp("타샤", SIMD3(0, 0, 0), act: "eat", phase: lift ? 3 : 2, clip: lift ? "eat_lift" : "eat")], t: t); t += dt
        }
        XCTAssertNil(w.counts[.loop], "\(w.summary())")
        let w2 = AnomalyWatch()
        t = 0
        for i in 0..<(60 * 60) {
            let go = (i / 90) % 2 == 0
            _ = w2.feed([smp("쿤스", SIMD3(0, 0, 0), act: go ? "eat" : "idle", phase: 0)], t: t); t += dt
        }
        XCTAssertEqual(w2.counts[.loop], 1, "\(w2.summary())")
    }

    /// 0.14.9 캣휠: 휠에 옆으로 서서 발만 움직임 — 제자리 걸음 (휠을 돌리며 달리는 것은 뺌)
    func testWalkInPlace() {
        let w = AnomalyWatch()
        var t = 0.0
        for _ in 0..<(60 * 10) {
            var s = smp("타샤", SIMD3(0, 0.05, 0), act: "scratch(catwheel)", phase: 5, clip: "walk", gait: "walk", g: 0.9)
            s.support = 0.05
            _ = w.feed([s], t: t); t += dt
        }
        XCTAssertEqual(w.counts[.stuck], 1)
        let w2 = AnomalyWatch()
        t = 0
        for _ in 0..<(60 * 10) {
            var s = smp("타샤", SIMD3(0, 0.05, 0), act: "scratch(catwheel)", phase: 5, clip: "trot", gait: "trot", g: 0.9)
            s.support = 0.05; s.treadmill = true
            _ = w2.feed([s], t: t); t += dt
        }
        XCTAssertNil(w2.counts[.stuck])
    }

    /// 제자리 돌기 동작인데 몸이 안 돎 (0.14.5 부터 남은 '제자리 회전 멈춤')
    func testPivotStuck() {
        let w = AnomalyWatch()
        var t = 0.0
        for _ in 0..<(60 * 7) {
            _ = w.feed([smp("a", SIMD3(0, 0, 0), act: "perch", phase: 5, clip: "pivot_r", gait: "pivot_r")], t: t); t += dt
        }
        XCTAssertEqual(w.counts[.stuck], 1)
        // 1초에 반 바퀴씩 돌다 멈춤: 정상
        let w2 = AnomalyWatch()
        t = 0
        for i in 0..<(60 * 2) {
            _ = w2.feed([smp("a", SIMD3(0, 0, 0), yaw: Float(i) * Float(dt) * 3, clip: "pivot_r", gait: "pivot_r")], t: t); t += dt
        }
        XCTAssertNil(w2.counts[.stuck])
    }

    /// 면 위 4cm 뜬 채 1초 — 뜸. 뛰는 중은 뺌. 3cm 안은 봐 줌 (방석 오르내리기)
    func testFloat() {
        let w = AnomalyWatch()
        var t = 0.0, lines: [String] = []
        for i in 0..<120 {
            lines += w.feed([smp("a", SIMD3(0, i < 60 ? 0.045 : 0, 0))], t: t).map(\.line); t += dt
        }
        XCTAssertEqual(w.counts[.float], 1)
        XCTAssertTrue(lines.contains { $0.contains("뜸") && $0.contains("5cm") }, "\(lines)")
        let w2 = AnomalyWatch()
        t = 0
        for _ in 0..<120 {
            var s = smp("a", SIMD3(0, 0.02, 0)); _ = w2.feed([s], t: t)
            s.pos.y = 0.3; s.airborne = true; _ = w2.feed([s], t: t + dt / 2)
            t += dt
        }
        XCTAssertNil(w2.counts[.float])
    }

    /// 물건에 묻힘: 앱이 띄엄띄엄 잰 값으로도 이어짐
    func testObjectSparse() {
        let w = AnomalyWatch()
        var t = 0.0
        for i in 0..<90 {
            var s = smp("a", SIMD3(0, 0, 0))
            if i % 12 == 0 { s.objPen = 0.06 }
            _ = w.feed([s], t: t); t += dt
        }
        XCTAssertEqual(w.counts[.object], 1)
    }

    /// 쉬지 않는 일로 45초 넘게 그대로 — 멈춤. 자는 중은 아님
    func testActStuck() {
        let w = AnomalyWatch()
        var t = 0.0
        for _ in 0..<(10 * 50) { _ = w.feed([smp("a", SIMD3(0, 0, 0), act: "fetch", phase: 2)], t: t); t += 0.1 }
        XCTAssertEqual(w.counts[.stuck], 1)
        let w2 = AnomalyWatch()
        t = 0
        for _ in 0..<(10 * 50) {
            var s = smp("a", SIMD3(0, 0, 0), act: "sleep"); s.restful = true
            _ = w2.feed([s], t: t); t += 0.1
        }
        XCTAssertNil(w2.counts[.stuck])
    }

    /// 요약 글에 종류·팸·가장 큰 값이 들어감
    func testSummary() {
        let w = AnomalyWatch()
        var t = 0.0
        for i in 0..<240 { _ = w.feed([smp("타샤", SIMD3(min(0.5, Float(i) * 0.01), 0, 0))], t: t); t += dt }
        let s = w.summary().joined(separator: "\n")
        XCTAssertTrue(s.contains("발 없이 미끄러짐 1번 (타샤 1)"), s)
    }
}
