import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.45 장소마다 배치 (FamCore/Places.swift — 앱 PlaySession 이 같은 함수를 씀).
/// 형선님 12/24: 다른 집에서 앱을 써도 집 배치가 지워지지 않고, 돌아오면 원래 자리 그대로. 다른 집도 다시 가면 그대로
final class PlacesTests: XCTestCase {
    typealias Bag = FamPlaces.Bag
    typealias P = ItemPlace.Pose
    private let home = UUID(), other = UUID(), split = UUID()
    private let bowl = "bowl_water:ab12cd", bed = "bed:ab12cd"
    private var pins: [String: UUID] = [:]
    private var layout: [String: [Float]] = [:]
    private var bag = Bag(placed: [], poops: 0, poopBy: [], pets: [])

    override func setUp() {
        pins = [bowl: UUID(), bed: UUID(), "cattower": UUID(), "pad": UUID()]
        layout = [bowl: [1, 0, 2, 0.3], bed: [-1, 0, 1, 0], "cattower": [4, 0, -2, 1], "pad": [0.5, 0, 3, 0], "ball": [2, 0.03, 2, 0],
                  "_rel:\(bowl)|\(bed)": [2, 0, 1, 0.3], "_dog:ab12cd": [-1, 0, 1, 0], "_poop0": [3, 0, 3, 0]]
        bag = Bag(placed: [bowl, bed, "cattower", "pad", "ball"], poops: 1, poopBy: ["p1"], pets: ["ab12cd"])
    }

    /// 0.14.43 까지의 저장(집 하나)을 읽은 상태
    private func migrated() -> (FamPlaces, UserDefaults, String) {
        let suite = "fam.places.test." + UUID().uuidString
        let ud = UserDefaults(suiteName: suite)!
        ud.set(home.uuidString, forKey: "af.home")
        ud.set(pins.mapValues { $0.uuidString }, forKey: "af.anchors.home")
        return (PlaceStore.load(ud, bag: bag, layout: layout), ud, suite)
    }

    /// 업데이트하면 지금 집 배치가 첫 장소로 그대로 옮겨지고, 저장했다 다시 읽어도 같음
    func testOldSaveMovesToFirstPlace() {
        let (p, ud, suite) = migrated()
        defer { ud.removePersistentDomain(forName: suite) }
        XCTAssertEqual(p.list.count, 1)
        XCTAssertEqual(p.now, home)
        XCTAssertEqual(p.place(home)?.pins, pins)
        XCTAssertEqual(p.place(home)?.layout, layout)
        XCTAssertEqual(p.place(home)?.out, bag.placed)
        // 켜서 들어가면 가족 살림은 그대로
        var q = p
        XCTAssertEqual(q.enter(home, bag, owned: { _ in true }, t: 10), bag)
        XCTAssertEqual(q.place(home)?.layout, layout)
        PlaceStore.save(q, ud)
        XCTAssertEqual(PlaceStore.load(ud, bag: Bag(placed: [], poops: 0, poopBy: [], pets: []), layout: [:]), q, "다시 읽으면 새 저장을 씀")
        // 새 저장이 깨져도 예비(집 하나)로 되살아남
        ud.set(Foundation.Data([1, 2, 3]), forKey: PlaceStore.key)
        XCTAssertEqual(PlaceStore.load(ud, bag: bag, layout: layout).place(home)?.pins, pins)
        PlaceStore.wipe(ud)
        XCTAssertTrue(PlaceStore.load(ud, bag: bag, layout: layout).list.isEmpty)
    }

    /// 처음 쓰는 사람: 저장이 없으면 빈 목록 (앱이 처음 자리를 만듦), 첫 장소에선 살림이 그대로
    func testFirstPlaceKeepsBag() {
        var p = FamPlaces()
        XCTAssertEqual(p.make(home, bag, t: 1), bag)
        XCTAssertEqual(p.now, home)
    }

    /// 집 → 다른 집(새로) → 집 → 다른 집: 두 곳 모두 자리·고정점·꺼내 둔 물건·똥이 그대로, 두 배도 되지 않음
    func testHomeOtherHome() {
        var (p, ud, suite) = migrated()
        defer { ud.removePersistentDomain(forName: suite) }
        // 앱을 끈 동안 똥이 하나 더 생긴 채 다른 집에서 켬
        var g = bag
        g.poops = 2; g.poopBy = ["p1", "p1"]
        g = p.make(other, g, t: 100)
        XCTAssertEqual(g.placed, bag.placed, "꺼내 둔 물건은 함께 가져옴")
        XCTAssertEqual(g.poops, 0, "똥은 집에 둠")
        XCTAssertEqual(p.place(other)?.layout, [:])
        // 다른 집: 캣타워를 치우고, 방석을 새로 꺼내고, 똥 하나
        g.placed.removeAll { $0 == "cattower" }
        g.placed.append("cushion")
        g.poops = 1; g.poopBy = ["p1"]
        let pins2 = [bowl: UUID(), bed: UUID(), "cushion": UUID(), "pad": UUID()]
        let lay2: [String: [Float]] = [bowl: [0.5, 0, 0, 0], bed: [0, 0, 0, 0], "cushion": [1, 0, 1, 0], "pad": [2, 0, 0, 0], "_poop0": [1, 0, 0, 0]]
        p.touched(other, "cattower", t: 110); p.touched(other, "cushion", t: 111)
        p.update(other, pins: pins2, layout: lay2, g, t: 120)
        XCTAssertEqual(p.place(home)?.pins, pins, "다른 집에서 무엇을 해도 집 고정점은 그대로")
        XCTAssertEqual(p.place(home)?.layout, layout)
        // 집으로
        XCTAssertEqual(p.choose([home]), home)
        g = p.enter(home, g, owned: { _ in true }, t: 200)
        XCTAssertEqual(Set(g.placed), Set(bag.placed), "치웠던 캣타워는 집에 그대로, 방석은 보관함에")
        XCTAssertEqual(g.placed.count, Set(g.placed).count)
        XCTAssertEqual(g.poops, 2)
        XCTAssertEqual(p.place(home)?.layout, layout)
        XCTAssertEqual(p.place(home)?.pins, pins)
        p.update(home, pins: pins, layout: layout, g, t: 210)
        // 다시 다른 집
        g = p.enter(other, g, owned: { _ in true }, t: 300)
        XCTAssertEqual(Set(g.placed), [bowl, bed, "cushion", "pad", "ball"])
        XCTAssertEqual(g.poops, 1)
        XCTAssertEqual(p.place(other)?.layout, lay2)
        XCTAssertEqual(p.place(other)?.pins, pins2)
        XCTAssertEqual(p.list.count, 2)
    }

    /// 패드는 한 장이 함께 다님 · 헤어진 팸 물건은 빠지고 · 그 사이 입양한 팸의 물그릇·담요는 처음 가는 곳에도 나옴
    func testThingsThatTravel() {
        var (p, ud, suite) = migrated()
        defer { ud.removePersistentDomain(forName: suite) }
        var g = p.make(other, bag, t: 100)
        g.placed.removeAll { $0 == "pad" }                              // 다른 집에서 패드를 걷음
        g.placed += ["bowl_water:new111", "blanket:new111"]             // 입양
        g.pets.append("new111")
        g = p.enter(home, g, owned: { $0 != "ball" }, t: 200)
        XCTAssertFalse(g.placed.contains("pad"))
        XCTAssertFalse(g.placed.contains("ball"), "이제 없는 물건")
        XCTAssertTrue(g.placed.contains("bowl_water:new111"))
        XCTAssertTrue(g.placed.contains("blanket:new111"))
        p.update(home, pins: pins, layout: layout, g, t: 210)
        // 집에서 그 팸 담요를 치우고 다른 집에 다녀와도 다시 나오지 않음
        g.placed.removeAll { $0 == "blanket:new111" }
        p.update(home, pins: pins, layout: layout, g, t: 220)
        g = p.enter(other, g, owned: { _ in true }, t: 300)
        XCTAssertTrue(g.placed.contains("blanket:new111"))
        g.placed.append("pad")                                           // 다른 집에서 새 패드를 깖
        g = p.enter(home, g, owned: { _ in true }, t: 400)
        XCTAssertFalse(g.placed.contains("blanket:new111"))
        XCTAssertEqual(g.placed.filter { $0 == "pad" }.count, 1)
        // 헤어짐
        p.forget(pet: "ab12cd")
        for q in p.list {
            XCTAssertFalse(q.out.contains(bowl))
            XCTAssertNil(q.pins[bowl])
            XCTAssertTrue(q.layout.keys.allSatisfy { !$0.contains("ab12cd") })
        }
        XCTAssertNotNil(p.place(home)?.pins["cattower"])
    }

    private func world(_ l: [Float], _ s: P) -> P { ItemPlace.world(P(l[0], l[2], l[3]), from: s) }

    /// 같은 집에서 잠깐 못 찾아 새로 자리 잡음 → 원래 배치는 남아 있고, 두 고정점이 함께 보이면 합쳐짐:
    /// 손대지 않은 물건은 원래 자리로, 새 자리에서 사람이 옮긴 물건은 옮긴 자리에
    func testSplitHomeMergesBack() {
        for here in [split, home] {                                      // 새로 잡은 쪽에 있을 때 · 원래 쪽을 먼저 찾았을 때
            var (p, ud, suite) = migrated()
            defer { ud.removePersistentDomain(forName: suite) }
            var g = p.make(split, bag, t: 100)
            let pins2 = [bowl: UUID(), bed: UUID(), "cattower": UUID(), "pad": UUID(), "cushion": UUID()]
            let lay2: [String: [Float]] = [bowl: [0, 0, 1, 0.5], bed: [0, 0, 0, 0], "cattower": [1, 0, 0, 0], "pad": [1, 0, 1, 0], "cushion": [2, 0, 0.5, 0.2],
                                           "ball": [0, 0, 0.4, 0], "_rel:\(bowl)|\(bed)": [0, 0, 1, 0.5], "_rel:cushion|\(bowl)": [2, 0, -0.5, -0.3], "_poop0": [0.2, 0, 0.2, 0]]
            g.placed.append("cushion")
            g.poops = 1; g.poopBy = ["p2"]
            p.touched(split, bowl, t: 110); p.touched(split, "cushion", t: 111)
            p.update(split, pins: pins2, layout: lay2, g, t: 120)
            XCTAssertEqual(p.place(home)?.layout, layout, "합치기 전에도 원래 배치는 그대로")
            if here == home { g = p.enter(home, g, owned: { _ in true }, t: 150) }

            let sh = P(1, -2, 0.7), ss = P(-0.5, 3, -1.1)                // 두 집 고정점의 지금 세계 자리
            let spots: [UUID: FamPlaces.Spot] = [home: .init(pose: sh, y: 0), split: .init(pose: ss, y: 0.02)]
            guard let r = p.merge(here, here == split ? home : split, spots: spots, g, t: 200) else { return XCTFail("합치지 못함") }
            XCTAssertEqual(r.keep, home)
            XCTAssertEqual(p.list.count, 1)
            XCTAssertEqual(p.now, home)
            XCTAssertEqual(r.fromNewer, [bowl, "cushion"])
            let m = p.place(home)!
            XCTAssertEqual(m.pins["cattower"], pins["cattower"])
            XCTAssertEqual(m.pins[bed], pins[bed])
            XCTAssertEqual(m.pins[bowl], pins2[bowl])
            XCTAssertEqual(m.layout["cattower"]!, layout["cattower"]!)
            XCTAssertEqual(m.layout["ball"]!, layout["ball"]!, "장난감도 원래 자리")
            // 옮긴 물건은 세계에서 같은 자리
            for k in [bowl, "cushion"] {
                let a = world(m.layout[k]!, sh), b = world(lay2[k]!, ss)
                XCTAssertLessThan(simd_distance(a.p, b.p), 1e-4)
                XCTAssertLessThan(abs(ItemPlace.wrap(a.yaw - b.yaw)), 1e-4)
            }
            XCTAssertNil(m.layout["_rel:\(bowl)|\(bed)"], "서로 다른 쪽 자리를 쓰는 두 물건 사이 거리는 버림")
            XCTAssertNotNil(m.layout["_rel:cushion|\(bowl)"])
            XCTAssertEqual(Set(r.bag.placed), [bowl, bed, "cattower", "pad", "ball", "cushion"])
            XCTAssertEqual(r.bag.poops, 2)
            XCTAssertEqual(r.bag.poopBy, ["p1", "p2"])
            XCTAssertNotNil(m.layout["_poop1"])
            // 버린 고정점: 갈라진 집 고정점과 쓰지 않는 쪽 물건 고정점만 — 쓰는 것은 하나도 없음
            let drop = Set(r.drop)
            XCTAssertTrue(drop.contains(split) && drop.contains(pins[bowl]!) && drop.contains(pins2["cattower"]!))
            XCTAssertTrue(drop.isDisjoint(with: Set(m.pins.values)) && !drop.contains(home))
            // 다음에 켤 때 그대로
            XCTAssertEqual(p.enter(home, r.bag, owned: { _ in true }, t: 300), r.bag)
        }
    }

    /// 갈라진 쪽에서 치운 물건은 합친 뒤에도 치운 채, 원래 쪽에서 그보다 나중에 놓은 물건은 원래 쪽 자리
    func testMergeLastTouchWins() {
        var (p, ud, suite) = migrated()
        defer { ud.removePersistentDomain(forName: suite) }
        var g = p.make(split, bag, t: 100)
        g.placed.removeAll { $0 == "cattower" }
        p.touched(split, "cattower", t: 110); p.touched(split, bed, t: 111)
        p.update(split, pins: [bed: UUID()], layout: [bed: [0, 0, 0, 0]], g, t: 120)
        g = p.enter(home, g, owned: { _ in true }, t: 200)
        p.touched(home, bed, t: 210)
        p.update(home, pins: pins, layout: layout, g, t: 220)
        let s = FamPlaces.Spot(pose: P(0, 0, 0), y: 0)
        guard let r = p.merge(home, split, spots: [home: s, split: s], g, t: 230) else { return XCTFail("합치지 못함") }
        XCTAssertFalse(r.bag.placed.contains("cattower"))
        XCTAssertFalse(r.fromNewer.contains(bed))
        XCTAssertEqual(p.place(home)?.pins[bed], pins[bed])
    }

    /// 앱이 모르는 고정점으로 보고 지우면 안 되는 것: 모든 곳의 집·물건 고정점
    func testKnowsAllPlacesAnchors() {
        var (p, ud, suite) = migrated()
        defer { ud.removePersistentDomain(forName: suite) }
        let g = p.make(other, bag, t: 100)
        let far = UUID()
        p.update(other, pins: ["ball": far], layout: [:], g, t: 110)
        XCTAssertTrue(p.has(home) && p.has(other) && p.ownsPin(far))
        XCTAssertTrue(pins.values.allSatisfy { p.ownsPin($0) })
        XCTAssertFalse(p.ownsPin(UUID()))
        XCTAssertNil(p.choose([UUID()]))
        XCTAssertEqual(p.choose([home, other]), other, "함께 보이면 마지막에 있던 곳")
    }
}
