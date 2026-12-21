import XCTest
import Foundation
@testable import FamCore

/// [0.14.33] 형선님 12/21 7·8번: 자라는 시간은 빠르게(수명이 현실 1년), 하루 일과(밥·볼일)는 현실 하루. 한 끼 = 빈 그릇 가득
final class DayTests: XCTestCase {
    /// 젖을 뗀 뒤 모든 나이: 배고플 때(밥 45%) 빈 그릇 하나를 먹으면 배가 참 — 그릇 3/4 만 먹고 남기거나(어른) 한 그릇으로 모자라지(어린 시기) 않음
    func testOneBowlIsOneMeal() {
        for st in Stage.allCases where st.rawValue >= Stage.social.rawValue {
            let eaten = (1 - 0.45) / st.meal
            XCTAssertEqual(eaten, 1, accuracy: 0.05, "\(st): 배고플 때 먹는 그릇 수 \(eaten)")
        }
    }

    /// 사료 붓기: 반 그릇씩 두 번 = 한 끼 (봉지에서 하나만 줄어듦), 반만 부은 나머지는 봉지에 남음
    func testPourCountsBowls() {
        var h = Household()
        h.inv["food_adult"] = 4
        XCTAssertTrue(h.openCan("food_adult", per: 4))
        h.pour("food_adult", 0.5)
        XCTAssertEqual(h.left("food_adult"), 4, "반 그릇은 아직 한 끼를 다 쓴 게 아님")
        h.pour("food_adult", 0.5)
        XCTAssertEqual(h.left("food_adult"), 3, "반 그릇 두 번 = 한 끼")
        h.pour("food_adult", 0.3)
        XCTAssertEqual(h.pourUsed["food_adult"] ?? 0, 0.3, accuracy: 1e-4)
        let back = try! JSONDecoder().decode(Household.self, from: JSONEncoder().encode(h))
        XCTAssertEqual(back.pourUsed["food_adult"] ?? 0, 0.3, accuracy: 1e-4, "부은 양이 저장됨")
    }

    /// 현실 사흘 동안(밥그릇이 늘 차 있음): 어른 강아지 하루 2끼 안팎, 볼일 3~6번 — 나이가 13배 빨라도 하루에 39끼를 먹지 않음
    func testAdultDayIsRealDay() {
        let cal = Calendar.current
        let start = cal.date(bySettingHour: 7, minute: 0, second: 0, of: Date())!.timeIntervalSince1970
        for (sp, born) in [("maltese", 800.0), ("persian_chinchilla", 800.0)] {
            var p = PetState()
            p.species = sp; p.id = "t-" + sp
            p.born = start - born / p.breed.rate * 86400
            p.lastSim = start
            p.placed = ["bowl_food", "bowl_water", "pad", "litterbox"]
            p.padUses = 999; p.litterUses = 999; p.train = 1
            var t = start
            var meals0 = 0, uses0 = 0
            for day in 0..<4 {
                if day == 1 { meals0 = p.meals; uses0 = 1998 - p.padUses - p.litterUses }
                for _ in 0..<24 { p.foodBowl = 1; p.waterBowl = 1; t += 3600; p.catchUp(t, risk: false) }
            }
            let meals = Double(p.meals - meals0) / 3, uses = Double(1998 - p.padUses - p.litterUses - uses0) / 3
            print(String(format: "SIMDAY %@ 하루 밥 %.1f끼 볼일 %.1f번", sp, meals, uses))
            XCTAssertGreaterThan(meals, 1.4, sp); XCTAssertLessThan(meals, 3.0, sp)
            XCTAssertGreaterThan(uses, 2.0, sp); XCTAssertLessThan(uses, 7.0, sp)
        }
    }

    /// 1안 (형선님 12/21): 손질·매달 약은 현실 날짜로 되풀이 — 늘어진 귀 1주·다른 귀 4주·양치 이틀·발톱 3주·심장사상충 한 달. 모든 종 같은 규칙
    func testGroomingFollowsRealDays() {
        for b in Breeds.all {
            var p = PetState()
            p.species = b.id
            let a0 = 800.0
            p.earAge = a0; p.teethAge = a0; p.nailAge = a0; p.heartwormAge = a0; p.careFrom = 0
            p.vaccines = 9; p.dewormAge = a0; p.checkupAge = a0
            func due(afterRealDays d: Double) -> Set<String> { Set(Care.dues(p, ag: a0 + d * b.rate).map(\.id)) }
            XCTAssertTrue(due(afterRealDays: 1).isDisjoint(with: ["ears", "teeth", "nails", "heartworm"]), "\(b.id): 현실 하루 만에 손질 때가 옴 \(due(afterRealDays: 1))")
            XCTAssertTrue(due(afterRealDays: 2.05).contains("teeth"), "\(b.id): 양치는 이틀마다")
            XCTAssertEqual(due(afterRealDays: 6.9).contains("ears"), false, b.id)
            XCTAssertEqual(due(afterRealDays: 7.05).contains("ears"), b.dropEars, "\(b.id): 늘어진 귀만 한 주마다")
            XCTAssertTrue(due(afterRealDays: 28.1).contains("ears"), "\(b.id): 다른 귀도 4주면")
            XCTAssertFalse(due(afterRealDays: 20.9).contains("nails"), b.id)
            XCTAssertTrue(due(afterRealDays: 21.1).contains("nails"), "\(b.id): 발톱 3주")
            if b.kind == .dog {
                XCTAssertFalse(due(afterRealDays: 29.9).contains("heartworm"), b.id)
                XCTAssertTrue(due(afterRealDays: 30.1).contains("heartworm"), "\(b.id): 심장사상충 한 달")
            }
        }
    }

    /// 자람에 묶인 의료는 팸 나이 그대로: 기초 접종 6·9·12주
    func testMedicalFollowsAge() {
        var p = PetState()
        p.species = "maltese"; p.vaccines = 0; p.careFrom = 0
        XCTAssertFalse(Care.dues(p, ag: 41).contains { $0.id == "vaccine" })
        XCTAssertTrue(Care.dues(p, ag: 42).contains { $0.id == "vaccine" }, "1차 접종은 생후 42일 (팸 나이)")
    }
}
