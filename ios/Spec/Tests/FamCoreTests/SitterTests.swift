import XCTest
import Foundation
@testable import FamCore

/// [0.14.32] 펫시터 (형선님 12/20): 아이폰에서 부탁 → 비전이 부탁한 때에 맞춰 반영. 포인트·보관함 물건을 쓰고, 한 부탁은 한 번만
final class SitterTests: XCTestCase {
    private func dogFamily(pads: Int = 2, points: Int = 500, padUses: Int = 0) -> Family {
        var f = Family()
        var p = PetState()
        p.born = 1_000_000 - 200 * 86400; p.lastSim = 1_000_000; p.id = "dog-1"; p.potty = 0.9; p.asleep = false; p.train = 1
        f.pets = [p]
        f.home.points = points
        f.home.padUses = padUses; f.home.placed = ["pad"]; f.home.inv["pad"] = pads
        return f
    }

    /// 서비스 표: 아이디가 겹치지 않고, 값이 있고, 쓰는 물건·꺼내 둘 물건이 상점에 있어야 — 새 서비스를 더할 때 빠뜨림을 잡음
    func testServicesWellFormed() {
        let ids = Sitter.services.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "서비스 아이디가 겹침")
        for s in Sitter.services {
            XCTAssertGreaterThan(s.cost, 0, s.id)
            XCTAssertFalse(s.title.isEmpty || s.note.isEmpty || s.done.isEmpty, s.id)
            if let sp = s.supply { XCTAssertNotNil(Catalog.item(sp), "\(s.id): 쓰는 물건 \(sp) 가 상점에 없음") }
            if let n = s.needs { XCTAssertNotNil(Catalog.item(n), "\(s.id): 꺼내 둘 물건 \(n) 가 상점에 없음") }
            // apply 가 이 서비스를 실제로 반영하는지 (모르는 부탁으로 떨어지지 않는지)
            var f = dogFamily(); f.home.placed = [s.needs ?? ""]; if let sp = s.supply { f.home.inv[sp] = 1 }
            let line = Sitter.apply(.init(id: "t-" + s.id, service: s.id, at: 1_000_000), to: &f)
            XCTAssertFalse(line.contains("모르는"), line)
            XCTAssertEqual(f.home.points, 500 - s.cost, "\(s.id): 포인트를 값만큼 씀")
        }
    }

    /// 패드 갈기: 다 쓴 패드 → 새 패드(3번), 보관함 하나·30P 씀. 같은 부탁을 두 번 받아도 한 번만
    func testPadOnceAndCharged() {
        var f = dogFamily()
        let r = Sitter.Request(id: "a1", service: "pad", at: 1_000_000)
        f.catchUp(1_000_000, risk: false, sitter: [r])
        XCTAssertEqual(f.home.padUses, 3)
        XCTAssertEqual(f.home.inv["pad"], 1)
        XCTAssertEqual(f.home.points, 470)
        XCTAssertEqual(f.pets[0].points, 470, "팸 쪽 포인트도 같이")
        f.catchUp(1_000_000, risk: false, sitter: [r])
        XCTAssertEqual(f.home.inv["pad"], 1, "같은 부탁 두 번 — 한 번만 함")
        XCTAssertEqual(f.home.points, 470)
    }

    /// 다 찼는지와 관계없이 누르면 늘 갊 (형선님: '다 참 여부와 관계없이 무조건 교체')
    func testReplacesEvenIfNotFull() {
        var f = dogFamily(padUses: 2)
        f.catchUp(1_000_000, risk: false, sitter: [.init(id: "b", service: "pad", at: 1_000_000)])
        XCTAssertEqual(f.home.padUses, 3)
        XCTAssertEqual(f.home.inv["pad"], 1)
    }

    /// 막힌 까닭: 여분 없음 · 포인트 모자람 · 꺼내 둔 곳 없음 · 함께하는 중 · 나눠 받은 소식
    func testBlockedReasons() {
        let pad = Sitter.service("pad")!
        XCTAssertNil(Sitter.blocked(pad, dogFamily(), together: false, owner: true))
        XCTAssertNotNil(Sitter.blocked(pad, dogFamily(pads: 0), together: false, owner: true), "여분 없음")
        XCTAssertNotNil(Sitter.blocked(pad, dogFamily(points: 29), together: false, owner: true), "포인트 모자람")
        var none = dogFamily(); none.home.placed = []
        XCTAssertNotNil(Sitter.blocked(pad, none, together: false, owner: true), "패드를 꺼내 두지 않음")
        XCTAssertNotNil(Sitter.blocked(pad, dogFamily(), together: true, owner: true), "함께하는 중")
        XCTAssertNotNil(Sitter.blocked(pad, dogFamily(), together: false, owner: false), "나눠 받은 소식")
        // 그 사이 여분이 없어졌으면 반영 때 하지 않고 포인트도 쓰지 않음
        var f = dogFamily(pads: 0)
        let line = Sitter.apply(.init(id: "c", service: "pad", at: 1_000_000), to: &f)
        XCTAssertTrue(line.contains("못 함"), line)
        XCTAssertEqual(f.home.points, 500)
    }

    /// 부탁한 때에 맞춰: 앞서 다 쓴 패드로 바닥에 본 뒤 갈았으면, 그 뒤로는 새 패드에 봄 — 부탁을 늦게 받아도(비전을 나중에 켬) 같은 답
    func testAppliedAtRequestTime() {
        let t0 = 1_000_000.0, ask = t0 + 2 * 3600, now = t0 + 10 * 3600
        var a = dogFamily(pads: 1)
        a.catchUp(now, risk: false, sitter: [.init(id: "d", service: "pad", at: ask)])
        XCTAssertLessThan(a.home.padUses, 3, "갈아 준 뒤로 새 패드를 씀")
        XCTAssertEqual(a.home.inv["pad"], 0)
        // 부탁 없이 같은 시간: 패드는 다 쓴 채
        var b = dogFamily(pads: 1)
        b.catchUp(now, risk: false)
        XCTAssertEqual(b.home.padUses, 0)
        XCTAssertEqual(b.home.inv["pad"], 1, "안 켠 동안 저절로 갈지 않음")
        // 아이폰(부탁 바로 반영 후 지금까지) 과 비전(나중에 한꺼번에) 이 같은 답
        var c = dogFamily(pads: 1)
        c.catchUp(ask, risk: false)
        c.catchUp(now, risk: false, sitter: [.init(id: "d", service: "pad", at: ask)])
        XCTAssertEqual(c.home.padUses, a.home.padUses)
        XCTAssertEqual(c.pets[0].clean, a.pets[0].clean, accuracy: 0.0001)
    }

    /// 모래 갈기: 고양이 화장실을 새 모래로 (8번), 모래 한 포·40P
    func testLitter() {
        var f = Family()
        var p = PetState(); p.species = "persian_chinchilla"; p.born = 1_000_000 - 200 * 86400; p.lastSim = 1_000_000
        f.pets = [p]; f.home.points = 100; f.home.placed = ["litterbox"]; f.home.inv["litter"] = 1; f.home.litterUses = 0
        f.catchUp(1_000_000, risk: false, sitter: [.init(id: "e", service: "litter", at: 1_000_000)])
        XCTAssertEqual(f.home.litterUses, Catalog.litterPer)
        XCTAssertEqual(f.home.inv["litter"], 0)
        XCTAssertEqual(f.home.points, 60)
    }

    /// 저장했다 다시 읽어도 한 부탁 목록이 남아야 (두 번 하지 않게)
    func testDoneSurvivesSave() throws {
        var h = Household(); h.sitterDone = ["x", "y"]
        let back = try JSONDecoder().decode(Household.self, from: JSONEncoder().encode(h))
        XCTAssertEqual(back.sitterDone, ["x", "y"])
        let old = try JSONDecoder().decode(Household.self, from: Data("{}".utf8))
        XCTAssertEqual(old.sitterDone, [], "예전 저장 파일도 읽힘")
    }

    /// [0.14.33] 형선님 12/21 1번: 펫시터 줄은 비전처럼 '쓴 번 / 전체' — 새 패드는 사용 0번, 다 쓴 패드는 사용 3번
    func testStatusShowsUsedCount() {
        var f = dogFamily(padUses: 3)
        let pad = Sitter.service("pad")!
        XCTAssertTrue(Sitter.status(pad, f.home).hasPrefix("사용 0번 / 3번"), Sitter.status(pad, f.home))
        f.home.padUses = 1
        XCTAssertTrue(Sitter.status(pad, f.home).hasPrefix("사용 2번 / 3번"), Sitter.status(pad, f.home))
        f.home.placed = ["litterbox"]; f.home.litterUses = Catalog.litterPer - 2
        XCTAssertTrue(Sitter.status(Sitter.service("litter")!, f.home).hasPrefix("사용 2번 / \(Catalog.litterPer)번"))
        XCTAssertFalse(Sitter.status(pad, f.home).contains("남은"))
    }
}
