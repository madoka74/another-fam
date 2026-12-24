import XCTest
import Foundation
@testable import FamCore

/// [0.14.48] 형선님 12/25 4번: 마신 그릇의 물만 줄어야 함
final class FeedTests: XCTestCase {
    /// 400 기록 07:30:51 장면 12 — 타샤 몸 (0.44, -2.40), 목표 분수 (-0.78, -2.19): 1.24m 떨어져 마심. 어느 크기에서도 닿지 않는 거리
    func testFarFountainIsNotReached() {
        let d = ((0.44 + 0.78) * (0.44 + 0.78) + (2.40 - 2.19) * (2.40 - 2.19) as Float).squareRoot()
        for spec in Specs.all { if let rim = spec.feedRim {
            for g: Float in [0.3, 0.8, 1.0, 1.6] {
                let stand = rim + 0.10 * g
                XCTAssertFalse(Feed.reaches(d, stand: stand), "\(spec.base) 크기 \(g)")
                XCTAssertTrue(Feed.reaches(stand, stand: stand)); XCTAssertTrue(Feed.reaches(stand + 0.05, stand: stand))
            }
        } }
    }

    /// 정확히 서야 하는 자리는 막힌 길이라도 1m 밖에서 '도착'이 아님, 사람·돌아다니기는 가장 가까운 데면 도착
    func testArrivedOnlyWhenThere() {
        for r: Float in [0.02, 0.04, 0.05, 0.08] {
            XCTAssertFalse(Feed.arrived(1.0, reach: r, short: true)); XCTAssertFalse(Feed.arrived(0.4, reach: r, short: true))
            XCTAssertTrue(Feed.arrived(0.2, reach: r, short: true)); XCTAssertTrue(Feed.arrived(r + 0.1, reach: r, short: false))
        }
        XCTAssertTrue(Feed.arrived(1.0, reach: 0.55, short: true)); XCTAssertFalse(Feed.arrived(1.0, reach: 0.55, short: false))
    }

    /// 안 켠 동안: 줄어든 물 = 마신 물 (분수든 제 물그릇이든 같은 비율), 꺼내 두지 않은 그릇은 그대로
    func testAwayDrinksOnlyWhatIsDrunk() {
        let cal = Calendar.current
        let now = cal.date(bySettingHour: 14, minute: 0, second: 0, of: Date())!.timeIntervalSince1970
        func run(_ sp: String, water: Float, placed: [String]) -> (gain: Float, fountain: Float, bowl: Float) {
            var p = PetState()
            p.species = sp; p.id = "w-" + sp; p.born = now - 800 / p.breed.rate * 86400
            p.lastSim = now - 60; p.water = water; p.food = 0.9; p.potty = 0.9; p.energy = 0.9; p.asleep = false
            p.waterBowl = 1; p.fountain = 1; p.placed = placed
            p.catchUp(now, risk: false)
            return (p.water - water, 1 - p.fountain, 1 - p.waterBowl)
        }
        for sp in Breeds.all.map(\.id) {
            for w: Float in [0.1, 0.3, 0.49] {
                let a = run(sp, water: w, placed: ["fountain", "bowl_water"])
                XCTAssertEqual(a.bowl, 0, "\(sp): 분수에서 마셨으면 제 그릇은 그대로")
                XCTAssertEqual(a.fountain, a.gain * 0.34 / 0.6, accuracy: 0.01, "\(sp) 물 \(w): 분수가 마신 만큼만 줄어야")
                let b = run(sp, water: w, placed: ["bowl_water"])
                XCTAssertEqual(b.fountain, 0, "\(sp): 제 그릇에서 마셨으면 분수는 그대로")
                XCTAssertEqual(b.bowl, b.gain * 0.34 / 0.6, accuracy: 0.01, "\(sp) 물 \(w): 제 그릇이 마신 만큼만 줄어야")
            }
        }
    }
}
