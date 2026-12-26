import XCTest
import Foundation
@testable import FamCore

/// [0.14.48] 형선님 12/25 4번: 마신 그릇의 물만 줄어야 함
final class FeedTests: XCTestCase {
    /// 400 기록 07:30:51 장면 12 — 타샤 몸 (0.44, -2.40), 목표 분수 (-0.78, -2.19): 1.24m 떨어져 마심. 어느 크기에서도 닿지 않는 거리
    func testFarFountainIsNotReached() {
        let d: Float = 1.24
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

    /// 안 켠 동안: 줄어든 물 = 마신 물 (분수는 물그릇 두 통짜리라 절반만), 꺼내 두지 않은 그릇은 그대로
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
                XCTAssertEqual(a.fountain, a.gain * 0.17 / 0.6, accuracy: 0.01, "\(sp) 물 \(w): 분수가 마신 만큼만 줄어야")
                let b = run(sp, water: w, placed: ["bowl_water"])
                XCTAssertEqual(b.fountain, 0, "\(sp): 제 그릇에서 마셨으면 분수는 그대로")
                XCTAssertEqual(b.bowl, b.gain * 0.34 / 0.6, accuracy: 0.01, "\(sp) 물 \(w): 제 그릇이 마신 만큼만 줄어야")
            }
        }
    }

    /// 0.14.61 (형선님 12/26 '분수는 물그릇 2배 정도'): 흐르는 물그릇 한 통 = 물그릇 두 통 — 켠 동안(한 화면씩)
    func testFountainHoldsTwoBowlsOpen() {
        func total(_ fountain: Bool) -> Float {
            var left: Float = 1, sum: Float = 0
            for _ in 0..<100_000 where left > 0 {
                let d = Feed.drink(1.0 / 90 / 16, left: left, fountain: fountain)
                left -= d.take; sum += d.gain
            }
            XCTAssertEqual(left, 0, accuracy: 1e-5)
            return sum
        }
        let bowl = total(false), fount = total(true)
        XCTAssertEqual(bowl, 0.6 / 0.34, accuracy: 0.01)
        XCTAssertEqual(fount / bowl, 2, accuracy: 0.01)
        // 차는 빠르기는 어느 그릇이든 같음
        XCTAssertEqual(Feed.drink(0.01, left: 1, fountain: true).gain, Feed.drink(0.01, left: 1, fountain: false).gain, accuracy: 1e-6)
        // 조금 남은 물: 남은 만큼만 줄고, 그만큼만 참
        let low = Feed.drink(1, left: 0.06, fountain: true)
        XCTAssertEqual(low.take, 0.06, accuracy: 1e-6); XCTAssertEqual(low.gain, 0.6 * 0.06 / 0.17, accuracy: 1e-5)
        XCTAssertEqual(Feed.drink(1, left: 0, fountain: true).gain, 0)
    }

    /// 안 켠 동안(아이폰도 이 셈): 가득에서 바닥날 때까지 목마른 팸이 거듭 마셔 찬 물의 합이 두 배
    func testFountainHoldsTwoBowlsAway() {
        let cal = Calendar.current
        let now = cal.date(bySettingHour: 14, minute: 0, second: 0, of: Date())!.timeIntervalSince1970
        for sp in Breeds.all.map(\.id) {
            func total(_ item: String) -> Float {
                var fount: Float = 1, bowl: Float = 1, sum: Float = 0
                for _ in 0..<60 {
                    var p = PetState()
                    p.species = sp; p.id = "w2-" + sp; p.born = now - 800 / p.breed.rate * 86400
                    p.lastSim = now - 60; p.water = 0.4; p.food = 0.9; p.potty = 0.9; p.energy = 0.9; p.asleep = false
                    p.waterBowl = bowl; p.fountain = fount; p.placed = [item]
                    p.catchUp(now, risk: false)
                    if p.fountain == fount && p.waterBowl == bowl { break }
                    sum += p.water - 0.4; fount = p.fountain; bowl = p.waterBowl
                }
                XCTAssertLessThanOrEqual(item == "fountain" ? fount : bowl, 0.051, "\(sp): 끝까지 마심")
                return sum
            }
            XCTAssertEqual(total("fountain") / total("bowl_water"), 2, accuracy: 0.12, sp)
        }
    }

    /// 여섯 마리가 다 컸을 때 가득 찬 흐르는 물그릇이 몇 시간 가는지 (기록용) — 제 물그릇은 치워 둠
    func testFountainLastsForSix() {
        let cal = Calendar.current
        let start = cal.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!.timeIntervalSince1970
        func hours(_ sps: [String]) -> Double {
            var ps: [PetState] = sps.map { sp in
                var p = PetState()
                p.species = sp; p.id = "w3-" + sp; p.born = start - 800 / p.breed.rate * 86400
                p.lastSim = start; p.water = 0.8; p.food = 0.9; p.potty = 0.9; p.energy = 0.9; p.asleep = false; p.placed = ["fountain"]
                return p
            }
            var fount: Float = 1, t = start
            while fount > 0.05, t < start + 20 * 86400 {
                t += 600
                for i in ps.indices { ps[i].fountain = fount; ps[i].food = 0.9; ps[i].potty = 0.9; ps[i].catchUp(t, risk: false); fount = ps[i].fountain }
            }
            return (t - start) / 3600
        }
        let all = Breeds.all.map(\.id)
        let six = hours(all)
        print("FOUNTAIN 여섯 마리 \(six)시간 · 한 마리 " + all.map { "\($0) \(hours([$0]))" }.joined(separator: " · "))
        XCTAssertGreaterThan(six, 5)
    }
}
