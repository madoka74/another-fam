import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.30 바닥 물건 자리 (FamCore/ItemPlace.swift — 앱 PlaySession.spawnAll · saveLayout 이 같은 함수를 씀).
/// 형선님 12/20 4번 '나갔다 들어올 때 일부 물건 자리가 바뀜 — 팸 종을 늘린 뒤부터'. 기기 기록: 캣타워·계단이 제 고정점을 못 찾고 집 기준 자리(1.0·1.5m 어긋남)에 놓임
final class ItemPlaceTests: XCTestCase {
    typealias P = ItemPlace.Pose

    private func err(_ a: P, _ b: P) -> Float { simd_distance(a.p, b.p) }

    /// 다른 물건 기준으로 바꿨다 되돌리면 같은 자리 (방향 포함)
    func testRelativeRoundTrip() {
        let a = P(1.2, -0.7, 0.9), b = P(-2.5, 3.1, -2.4)
        let r = ItemPlace.relative(b, to: a)
        let w = ItemPlace.world(r, from: a)
        XCTAssertLessThan(err(w, b), 1e-5)
        XCTAssertLessThan(abs(ItemPlace.wrap(w.yaw - b.yaw)), 1e-5)
    }

    /// 12/19 기록과 같은 상황: 집 고정점에서 4.5m 떨어진 캣타워가 제 고정점을 못 찾고, 다시 켠 집 고정점이 13° 돌아가 있음.
    /// 집 기준 자리는 1m 넘게 어긋나지만, 60cm 곁 계단(제 고정점 찾음) 기준 자리는 제자리
    func testNeighborBeatsTurnedHome() {
        let homeTrue = P(0, 0, 0)
        let tower = P(4.2, 1.6, 1.0), bowl = P(3.7, 1.2, 0.2)
        let homeSaved = ItemPlace.relative(tower, to: homeTrue)
        let relSaved = ItemPlace.relative(tower, to: bowl)
        let homeNow = P(0.05, -0.04, 13 * .pi / 180)            // 다시 켰을 때 집 고정점 (조금 돌아감)
        let viaHome = ItemPlace.world(homeSaved, from: homeNow)
        XCTAssertGreaterThan(err(viaHome, tower), 0.8, "시험 조건: 집 기준 자리가 크게 어긋나야 함")
        guard let got = ItemPlace.resolve(anchor: nil, rel: ("steps", relSaved), found: ["steps": bowl], home: viaHome) else { return XCTFail("자리 없음") }
        XCTAssertEqual(got.1, .neighbor("steps"))
        XCTAssertLessThan(err(got.0, tower), 0.001)
        // 기준 물건도 못 찾으면 그때만 집 기준
        XCTAssertEqual(ItemPlace.resolve(anchor: nil, rel: ("steps", relSaved), found: [:], home: viaHome)?.1, .home)
        // 제 고정점이 있으면 언제나 그 자리
        XCTAssertEqual(ItemPlace.resolve(anchor: tower, rel: ("steps", relSaved), found: ["steps": bowl], home: viaHome)?.1, .anchor)
    }

    /// 예비 자리(이웃·집 기준)에 놓인 채 아무도 안 건드린 물건은 저장 값을 바꾸지 않음. 고정점·새로 꺼낸 것·사람이 옮긴 것은 저장
    func testFallbackIsNotSaved() {
        XCTAssertTrue(ItemPlace.keepsSaved(.home, touched: false))
        XCTAssertTrue(ItemPlace.keepsSaved(.neighbor("x"), touched: false))
        XCTAssertFalse(ItemPlace.keepsSaved(.home, touched: true))
        XCTAssertFalse(ItemPlace.keepsSaved(.anchor, touched: false))
        XCTAssertFalse(ItemPlace.keepsSaved(.fresh, touched: false))
    }

    /// 기준 물건은 자기가 아니고, 제 고정점을 찾은 것 중 가장 가까운 것
    func testNearestRef() {
        let refs = ["a": P(0, 0, 0), "b": P(1, 0, 0), "c": P(5, 5, 0)]
        XCTAssertEqual(ItemPlace.nearestRef("a", at: P(0, 0, 0), refs: refs), "b")
        XCTAssertEqual(ItemPlace.nearestRef("z", at: P(0.9, 0, 0), refs: refs), "b")
        XCTAssertNil(ItemPlace.nearestRef("z", at: P(20, 20, 0), refs: refs))
    }

    /// 여러 번 켜고 끄기 (60번): 켤 때마다 집 고정점이 조금씩 다르고(±12°, ±10cm), 물건마다 25% 는 제 고정점을 못 찾음. 중간에 팸을 늘려 물건도 늘어남.
    /// 바라는 것: ① 제 고정점을 찾은 물건은 늘 제자리 ② 못 찾은 물건도 곁 물건 기준이면 3cm 안 ③ 어긋남이 켤 때마다 쌓이지 않음
    /// (저장된 자리가 예비 자리로 덮이지 않아, 다음에 고정점을 찾으면 다시 제자리) ④ 새 물건(새 팸 몫)이 생겨도 있던 물건은 그대로.
    /// 같은 상황을 0.14.29 규칙(예비 자리도 저장, 집 기준만)으로 돌리면 어긋남이 쌓임 — 견주어 기록
    func testManySessionsNoDrift() {
        var rng = SplitMix(seed: 20261220)
        var truth: [String: P] = [
            "bed:a": P(0.3, 0.2, 0), "bowl_food:a": P(0.9, 0.1, 0.3), "bowl_water:a": P(1.2, 0.1, 0.3),
            "litterbox": P(-1.5, 2.0, 1.5), "fountain": P(1.8, -0.6, 0), "cattower": P(4.2, 1.6, 1.0),
            "steps": P(3.6, 2.3, 1.0), "tunnel": P(2.5, 3.5, -0.4), "cushion:b": P(-0.6, -0.5, 0.2),
        ]
        let homeTrue = P(0, 0, 0)
        // 저장 (새 규칙 / 옛 규칙)
        var homeLay: [String: P] = [:], relLay: [String: (ref: String, r: P)] = [:]
        var oldLay: [String: P] = [:]
        for (k, t) in truth { homeLay[k] = ItemPlace.relative(t, to: homeTrue); oldLay[k] = homeLay[k] }
        var worstNeighbor: Float = 0, worstNew: Float = 0, worstOld: Float = 0
        var newcomers = 0
        for session in 0..<60 {
            // 팸을 늘림 (새 팸 몫 쿠션·그릇) — 저장된 자리가 없는 새 물건
            if session == 20 || session == 40 {
                newcomers += 1
                let k = "cushion:n\(newcomers)"
                truth[k] = P(Float(newcomers) * 0.7 - 2, 1.1, 0)
            }
            let homeNow = P(rng.f(-0.1, 0.1), rng.f(-0.1, 0.1), rng.f(-12, 12) * .pi / 180)
            var found: [String: P] = [:]
            // 차례를 늘 같게 (사전은 실행마다 도는 차례가 달라 난수를 쓰는 차례가 바뀜 — 0.14.30 첫 실행 #247 이 그래서 갈렸음)
            let keys = truth.keys.sorted()
            for k in keys where homeLay[k] != nil && rng.f(0, 1) < 0.75 { found[k] = truth[k]! }
            var placed: [String: (P, ItemPlace.Source)] = [:]
            for k in keys {
                let t = truth[k]!
                let home = homeLay[k].map { ItemPlace.world($0, from: homeNow) }
                if let got = ItemPlace.resolve(anchor: found[k], rel: relLay[k], found: found, home: home) {
                    placed[k] = got
                } else {
                    placed[k] = (t, .fresh)                        // 새로 꺼낸 것: 사람이 놓은 자리 그대로
                }
                // 옛 규칙: 제 고정점이 없으면 집 기준
                let old = found[k] ?? oldLay[k].map { ItemPlace.world($0, from: homeNow) } ?? t
                worstOld = max(worstOld, err(old, t))
                if found[k] == nil, oldLay[k] != nil { oldLay[k] = ItemPlace.relative(old, to: homeNow) }       // 옛 규칙은 예비 자리를 그대로 저장
                else { oldLay[k] = ItemPlace.relative(t, to: homeNow) }
            }
            for (k, v) in placed {
                let e = err(v.0, truth[k]!)
                switch v.1 {
                case .anchor, .fresh: XCTAssertLessThan(e, 1e-4, "\(session)번째: \(k) 제 고정점·새로 놓은 자리에서 어긋남")
                case .neighbor(_): worstNeighbor = max(worstNeighbor, e)
                case .home: break
                }
                worstNew = max(worstNew, e)
            }
            // 저장 (앱 saveLayout 과 같은 규칙)
            let refs = placed.filter { $0.value.1 == .anchor || $0.value.1 == .fresh }.mapValues { $0.0 }
            for (k, v) in placed where !ItemPlace.keepsSaved(v.1, touched: false) {
                homeLay[k] = ItemPlace.relative(v.0, to: homeNow)
                if let r = ItemPlace.nearestRef(k, at: v.0, refs: refs), let rp = refs[r] { relLay[k] = (ref: r, r: ItemPlace.relative(v.0, to: rp)) }
            }
            // 새로 놓은 물건은 이번에 고정점이 만들어짐 (앱 pinProp) — 다음부터 찾음
        }
        print("ITEMPLACE 이웃 기준 최대 어긋남 \(Int(worstNeighbor * 1000))mm · 새 규칙 전체 최대 \(Int(worstNew * 100))cm · 옛 규칙 최대 \(Int(worstOld * 100))cm")
        XCTAssertLessThan(worstNeighbor, 0.03, "곁 물건 기준 예비 자리가 3cm 넘게 어긋남")
        // 집 기준 예비 자리는 그날의 집 고정점 오차만큼만 (쌓이지 않음): 집에서 5m 안 물건 × 12°·10cm 의 두 배 안
        XCTAssertLessThan(worstNew, 2 * (5 * sin(12 * Float.pi / 180) + 0.15), "예비 자리 어긋남이 쌓임")
        // 옛 규칙과 견주기는 기록만 (가장 나쁜 한 번은 두 규칙이 같을 수 있음 — 곁 물건도 못 찾고 집 기준만 남은 때)
        XCTAssertLessThanOrEqual(worstNew, worstOld + 1e-4, "새 규칙이 옛 규칙보다 더 어긋남")
    }
}

/// 시험용 고른 난수 (같은 씨앗이면 늘 같은 순서)
struct SplitMix {
    var s: UInt64
    init(seed: UInt64) { s = seed }
    mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func f(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * Float(next() >> 11) / Float(1 << 53) }
}
