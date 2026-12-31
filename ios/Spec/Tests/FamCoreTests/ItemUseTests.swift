import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.89 사물을 까닭으로 고르기 (ItemUse) — 여섯 종·나이별 계단 쓰는 비율과, 고른 길이 계단을 뚫지 않는지
final class ItemUseTests: XCTestCase {
    private func share(_ l: [(ItemUse.Stair, Float)]) -> [ItemUse.Stair: Float] {
        let t = l.reduce(Float(0)) { $0 + $1.1 }
        return Dictionary(uniqueKeysWithValues: l.map { ($0.0, $0.1 / t) })
    }
    private func up(_ leap: Float, _ y: ItemUse.Why, far: Float = 0.5) -> [ItemUse.Stair: Float] {
        share(ItemUse.stairs(h: 0.43, lo: 0.14, hi: 0.28, leap: leap, far: far, y))
    }

    func testStairShares() {
        // 다 큰 말티즈(50cm): 세 방식을 모두 씀, 어느 하나가 80% 를 넘지 않음
        let m = up(0.5, .init())
        for w in ItemUse.Stair.allCases { XCTAssertGreaterThan(m[w]!, 0.05, "말티즈 \(w)") ; XCTAssertLessThan(m[w]!, 0.8) }
        // 넉 달 강아지(35cm): 바로 못 뜀, 대개 한 칸씩
        let p = up(0.355, .init(kid: true))
        XCTAssertEqual(p[.leap], 0); XCTAssertGreaterThan(p[.step]!, 0.7)
        // 새끼(20cm): 늘 한 칸씩
        XCTAssertEqual(up(0.2, .init(kid: true))[.step], 1)
        // 노견: 바로 뛰지 않고 거의 한 칸씩
        let o = up(0.5, .init(senior: true, energy: 0.5))
        XCTAssertEqual(o[.leap], 0); XCTAssertGreaterThan(o[.step]!, 0.85)
        // 다 큰 고양이(1.2m): 대개 그냥 뜀, 계단도 가끔
        let c = up(1.2, .init(cat: true))
        XCTAssertGreaterThan(c[.leap]!, 0.55); XCTAssertGreaterThan(1 - c[.leap]!, 0.1)
        // 까닭이 방향을 정함
        XCTAssertLessThan(up(0.5, .init(energy: 1))[.step]!, up(0.5, .init(energy: 0.3))[.step]!)
        XCTAssertGreaterThan(up(0.6, .init(), far: 1)[.leap]!, up(0.6, .init(), far: 0)[.leap]!)
        XCTAssertLessThan(up(0.62, .init(longBack: true))[.leap]!, up(0.62, .init())[.leap]!)
    }

    /// 윗칸만 딛는 길(바닥 → 윗칸, 윗칸 → 바닥)과 아랫칸만 딛는 길(아랫칸 → 소파)이 계단 조각을 뚫지 않음 — 계단에 서는 모든 몸
    func testSkipClearsSteps() {
        let st = Placed(Specs.of("steps")!, at: .zero)
        for b in PetBody.samples where st.spec.decks.allSatisfy({ Fit.stands(b, st, $0) }) {
            let lo = SIMD3<Float>(0, 0.14, 0.155), hi = SIMD3<Float>(0, 0.28, -0.125)
            let front = SIMD3<Float>(0, 0, 0.25 + b.nose + 0.05)
            XCTAssertNotNil(Fit.hopRim(b, from: front, to: hi, items: [st]).flatMap { $0 <= 0.1 ? $0 : nil }, "\(b) 바닥 → 윗칸")
            XCTAssertNotNil(Fit.dropVy(b, from: hi, to: SIMD3<Float>(0, 0, 0.25 + b.rear + 0.1), items: [st]), "\(b) 윗칸 → 바닥")
            XCTAssertNotNil(Fit.hopRim(b, from: lo, to: SIMD3<Float>(0, 0.43, -0.31 - 0.13 * b.g), items: [st]), "\(b) 아랫칸 → 소파")
        }
    }

    func testLadder() {
        let ys: [Float] = [0.4, 0.74, 1.08, 1.42]
        var seed: UInt64 = 7
        let r: () -> Float = { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
        func routes(_ leap: Float, _ y: ItemUse.Why, to t: Int) -> [[Int]: Int] {
            var n: [[Int]: Int] = [:]
            for _ in 0..<600 { n[ItemUse.ladder(ys, to: t, leap: leap, y, r), default: 0] += 1 }
            return n
        }
        let b = routes(1.4, .init(cat: true, energy: 0.9), to: 2)
        XCTAssertGreaterThanOrEqual(b.filter { $0.value > 30 }.count, 3, "벵갈은 여러 길로 오름 \(b)")
        for k in b.keys { XCTAssertEqual(k.last, 2); XCTAssertEqual(k, k.sorted()) }
        XCTAssertLessThan(b[[2], default: 0], 150, "1m 넘게 한 번에 뛰는 일은 드묾")
        // 한도를 넘는 칸은 건너뛰지 않음
        XCTAssertEqual(routes(0.65, .init(cat: true), to: 1).keys.filter { $0 == [1] }.count, 0)
        let old = routes(0.9, .init(cat: true, senior: true, energy: 0.5), to: 1)
        XCTAssertGreaterThan(old[[0, 1], default: 0], 540, "노묘는 한 칸씩")
    }

    func testHabitStableAndSpread() {
        XCTAssertEqual(ItemUse.habit("a1", "steps"), ItemUse.habit("a1", "steps"))
        let v = (0..<200).map { ItemUse.habit("pet\($0)", "steps") }
        XCTAssertGreaterThan(v.filter { $0 > 0.66 }.count, 30); XCTAssertGreaterThan(v.filter { $0 < 0.33 }.count, 30)
        XCTAssertNil(ItemUse.pick([(1, Float(0))], 0.5))
        XCTAssertEqual(ItemUse.pick([(1, Float(0)), (2, 1)], 0), 2)
    }

    /// 고단하면 눕고 오래, 말똥하면 앉아 잠깐
    func testRest() {
        func w(_ e: Float, _ k: String) -> Float { let l = ItemUse.restPose(.init(cat: true, energy: e), look: false); return l.first { $0.0 == k }!.1 / l.reduce(0) { $0 + $1.1 } }
        XCTAssertGreaterThan(w(0.2, "curl"), w(0.9, "curl")); XCTAssertGreaterThan(w(0.9, "sit"), w(0.2, "sit"))
        XCTAssertGreaterThan(ItemUse.stay(.init(energy: 0.2)), ItemUse.stay(.init(energy: 0.9)))
        for e: Float in [0, 0.5, 1] { for cat in [true, false] { XCTAssertTrue(ItemUse.restPose(.init(cat: cat, energy: e), look: true).allSatisfy { $0.1 >= 0 }) } }
    }
}
