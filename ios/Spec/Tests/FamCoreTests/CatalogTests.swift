import XCTest
import Foundation
@testable import FamCore

/// 상점·보관함·저장 규칙 검사 (0.13.90) — 앱의 Sim.swift 를 CI 가 복사해 넣어 그대로 검사함
final class CatalogTests: XCTestCase {
    /// [0.13.86] 산 물건은 모두 보관함에서 쓸 길(단추)이 있어야 — 레이저 포인터·발톱깎이·귀 세정제는 사 놓고 꺼낼 수 없었음
    func testEveryItemHasStorageRoute() {
        for it in Catalog.items where !it.personal {
            XCTAssertNotNil(Catalog.storageRoute(it.id), "\(it.id)(\(it.name)) 보관함에서 꺼낼 단추가 없음")
        }
    }

    /// 바닥에 꺼내 놓는 살림 중 몸이 부딪히는 것은 정의서가 있어야 (새 살림을 넣고 정의서를 빠뜨리면 몸이 그대로 뚫고 지나감)
    func testPlaceablesHaveSpecs() {
        // 판판해 밟고 지나가는 것·장난감·패드처럼 몸이 막히지 않는 것
        let flat: Set<String> = ["blanket", "cushion", "pad", "ball", "rope", "squeak", "chewbone", "blanky", "frisbee", "squeak_ball", "rope_ring",
                                 "antler", "ball_mini", "snuffle", "scratcher", "catnip", "treatball", "wand", "laser", "mat", "toy_mouse", "feather"]
        for id in Catalog.placeable {
            if flat.contains(id) { continue }
            XCTAssertNotNil(Specs.of(id), "\(id) 정의서(ItemSpec)가 없음 — 몸이 들어가지 않는 모양·면·입구를 넣어야")
        }
        // 정의서의 쓸 수 있는 팸 = 상점의 쓸 수 있는 종류
        for s in Specs.all {
            guard let ks = Catalog.kindsOf[s.base] else { continue }
            XCTAssertEqual(s.forCat, ks.contains(.cat), "\(s.base) 고양이 쓰임이 상점과 다름")
            XCTAssertEqual(s.forDog, ks.contains(.dog), "\(s.base) 강아지 쓰임이 상점과 다름")
        }
    }

    /// [0.13.84·0.13.86] 살림 기록은 저장 → 불러오기에 그대로 남아야 (숨긴 간식 자리·종류, 물그릇 물, 모래)
    func testHouseholdRoundTrip() throws {
        var h = Household()
        h.fountain = 0.6; h.snuffle = 2; h.snuffleAt = [0.1, -0.05, -0.12, 0.08]; h.snuffleOf = ["treat", "treat_cat"]
        h.treatball = 1; h.treatballOf = ["treat"]; h.litterUses = 5
        let d = try JSONEncoder().encode(h)
        let back = try JSONDecoder().decode(Household.self, from: d)
        XCTAssertEqual(back, h)
        // 옛 저장(새 칸이 없음)도 기본값으로 읽힘
        let old = try JSONDecoder().decode(Household.self, from: Data("{\"points\": 3}".utf8))
        XCTAssertEqual(old.points, 3)
        XCTAssertTrue(old.snuffleAt.isEmpty)
    }

    /// [0.13.87] 모래 화장실 덩어리 = 한 번 깔고 쓰는 번 (8)
    func testLitterCount() {
        XCTAssertEqual(Catalog.litterPer, 8)
    }

    /// [0.13.91] 패드 번 수: 물어뜯긴 패드는 '못 씀'일 뿐 남은 번 수가 줄지 않고(갓 간 패드가 '3번 다 씀'으로 보였음),
    /// 안 켠 동안에도 뜯긴 패드엔 싸지 않음. 멀쩡한 패드는 한 번 쌀 때 한 번만 줆
    func testPadUses() {
        func fam(tears: Int) -> Family {
            var f = Family()
            var p = PetState()
            p.born = 1_000_000 - 200 * 86400; p.lastSim = 1_000_000; p.potty = 0.13; p.asleep = false
            f.pets = [p]
            f.home.padUses = 3; f.home.padTears = tears; f.home.placed = ["pad"]
            return f
        }
        var a = fam(tears: 0)
        a.catchUp(1_000_000 + 1800, risk: false)
        XCTAssertEqual(a.home.padUses, 2, "30분 동안 한 번 쌌으면 한 번만 줄어야")
        var b = fam(tears: 1)
        b.catchUp(1_000_000 + 1800, risk: false)
        XCTAssertEqual(b.home.padUses, 3, "뜯긴 패드엔 싸지 않음 (번 수 그대로)")
        XCTAssertGreaterThan(b.home.poops, 0, "뜯긴 패드 대신 바닥에 실수")
        XCTAssertEqual(PetState().with(b.home).padTears, 1, "팸 상태 문구도 뜯긴 패드를 앎")
    }

    /// [0.13.91] 쉬는 곳·먹는 곳에는 볼일을 보지 않음 — 쿠션 위에 쌌음. 잠자리로 쓰는 살림은 모두 이 목록에 있어야, 볼일 보는 곳(패드·화장실)은 없어야
    func testNoPottyPlaces() {
        let ids = Set(Catalog.items.map { $0.id })
        for id in Catalog.noPotty { XCTAssertTrue(ids.contains(id), "\(id) 상점에 없는 물건") }
        for id in ["bed", "blanket", "cushion", "house", "bowl_food", "bowl_water"] { XCTAssertTrue(Catalog.noPotty.contains(id), "\(id) 위에 볼일을 볼 수 있음") }
        for id in ["pad", "litterbox"] { XCTAssertFalse(Catalog.noPotty.contains(id), "\(id) 는 볼일 보는 곳") }
    }
}
