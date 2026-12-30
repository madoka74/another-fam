import XCTest
import Foundation
import simd
@testable import FamCore

/// 똥·오줌 자국은 어떤 길로 놓여도 쉬는 곳·먹는 곳 위에 없어야 (0.14.65)
final class MessTests: XCTestCase {
    /// 놓일 때 크기 (물건 이름은 규칙에 안 쓰임 — 크기만 여러 가지로)
    static let sizes: [SIMD2<Float>] = [SIMD2(0.28, 0.28), SIMD2(0.27, 0.22), SIMD2(0.25, 0.28), SIMD2(0.25, 0.20), SIMD2(0.30, 0.18), SIMD2(0.08, 0.08), SIMD2(0.12, 0.12), SIMD2(0.35, 0.35)]
    struct R { var s: UInt64; mutating func f(_ a: Float, _ b: Float) -> Float { s = s &* 6364136223846793005 &+ 1442695040888963407; return a + (b - a) * Float((s >> 33) & 0xffffff) / Float(0xffffff) } }

    /// 무작위 방 × 물건 수 × 놓는 길마다: 놓은 뒤 물건 위 0번, 두 번째 볼 때 더 안 움직임(오락가락하지 않음)
    func testNeverOnRestingPlaces() {
        var g = R(s: 20261227)
        var n = 0, moved = 0, tight = 0
        for room in [Float(0.6), 1.2, 2.0, 3.5] {
            for count in [0, 6, 18, 42] {
                for _ in 0..<60 {
                    var rest: [Mess.Area] = []
                    for k in 0..<count {
                        rest.append(Mess.Area(c: SIMD2(g.f(-room, room), g.f(-room, room)), yaw: g.f(0, 6.28), h: Self.sizes[k % Self.sizes.count]))
                    }
                    let pad = [Mess.Area(c: SIMD2(g.f(-room, room), g.f(-room, room)), yaw: 0, h: SIMD2(0.3, 0.22))]
                    let walk = { (q: SIMD2<Float>) -> Bool in abs(q.x) < room && abs(q.y) < room }
                    var others: [SIMD2<Float>] = []
                    for id in ["poop", "pee"] {
                        let r = Mess.radius(id)
                        // 바로 물건 한가운데(잠자리를 똥 위에 놓음·되살림이 어긋남) · 아무 데나 (끈 동안·팸이 직접)
                        for want in [rest.first?.c ?? SIMD2(0, 0), rest.last?.c ?? SIMD2(0, 0), SIMD2(g.f(-room, room), g.f(-room, room))] {
                            for keep in [true, false] {
                                let q = Mess.place(want, r: r, rest: rest, avoid: pad, others: others, keep: keep, walk: walk, open: { _ in true })
                                n += 1
                                if simd_distance(q, want) > 0.001 { moved += 1 }
                                if !walk(q) { tight += 1 }
                                XCTAssertTrue(Mess.clear(q, r: r, rest), "방 \(room) 물건 \(count) \(id): 쉬는 곳 위")
                                let q2 = Mess.place(q, r: r, rest: rest, avoid: pad, others: others, walk: walk, open: { _ in true })
                                XCTAssertEqual(simd_distance(q, q2), 0, "다시 보면 또 옮겨짐")
                                others.append(q)
                                if others.count > 6 { others.removeFirst() }
                            }
                        }
                    }
                }
            }
        }
        print("MESS \(n)번 놓음 · 옮김 \(moved) · 방 안에 자리가 없어 방 밖 \(tight)")
        XCTAssertGreaterThan(moved, n / 5, "옮길 일이 있는 배치가 충분히 있어야 시험이 됨")
    }

    /// 걸을 수 있는 자리·트인 자리가 하나도 없어도 쉬는 곳 위로 돌아가지 않음
    func testNoFallbackOntoRest() {
        let bed = [Mess.Area(c: SIMD2(0, 0), yaw: 0.4, h: SIMD2(2, 2))]
        let q = Mess.place(SIMD2(0.1, 0), r: 0.035, rest: bed, walk: { _ in false }, open: { _ in false })
        XCTAssertTrue(Mess.clear(q, r: 0.035, bed))
        // 이미 괜찮은 자리는 그대로 (치우러 온 똥이 저절로 옮겨 다니지 않음)
        let far = SIMD2<Float>(5, 5)
        XCTAssertEqual(Mess.place(far, r: 0.035, rest: bed, walk: { _ in false }, open: { _ in false }), far)
    }

    /// 가까운 빈 바닥으로 옮김: 방석(반 28cm) 한가운데의 똥은 50cm 안으로
    func testMovesNearby() {
        let bed = [Mess.Area(c: SIMD2(1, 1), yaw: 0.7, h: SIMD2(0.28, 0.28))]
        let q = Mess.place(SIMD2(1, 1), r: 0.035, rest: bed, walk: { _ in true }, open: { _ in true })
        XCTAssertLessThan(simd_distance(q, SIMD2(1, 1)), 0.5)
    }

    /// 새 길이 생겨도 걸리게: 자국을 만드는 코드는 한 곳(addMessProp)뿐이고, 그 안에서 규칙을 지나며, 화면마다 다시 보는 검사가 살아 있어야
    func testEveryPathGoesThroughTheRule() throws {
        let dir = LayoutLintTests.iosDir.appendingPathComponent("AnotherFam")
        var makers: [String] = []
        for f in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) where f.pathExtension == "swift" {
            let t = try String(contentsOf: f, encoding: .utf8)
            for (i, line) in t.components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//")[0]
                if code.contains("Prop(\"poop\")") || code.contains("Prop(\"pee\")") || code.contains("simAdd(\"poop\"") { makers.append("\(f.lastPathComponent):\(i + 1)") }
            }
        }
        XCTAssertEqual(makers, [], "자국을 addMessProp 밖에서 만듦")
        let s = try String(contentsOf: dir.appendingPathComponent("PlaySession.swift"), encoding: .utf8)
        func body(_ head: String) -> String {
            guard let r = s.range(of: head) else { XCTFail("\(head) 가 없음"); return "" }
            return String(s[r.upperBound...].prefix(1400))
        }
        XCTAssertTrue(body("private func addMessProp(").contains("messPlace("), "놓을 때 규칙을 지나지 않음")
        XCTAssertTrue(body("func messPlace(").contains("Mess.place("), "규칙이 다른 셈으로 바뀜")
        XCTAssertTrue(body("private func keepMessOff(").contains("Mess.clear("), "놓인 뒤 다시 보는 검사가 없음")
        XCTAssertTrue(s.contains("\n        keepMessOff()"), "화면마다 다시 보는 검사를 부르지 않음")
    }

    /// 0.14.78 똥의 수 = 공간에 보이는 똥. 다르면 보이는 쪽으로, 안 켠 동안 셈은 이미 있던 똥을 줄이지 않음
    func testCountFollowsWhatIsSeen() throws {
        XCTAssertNil(Mess.settle(count: 2, by: ["a", "b"], shown: ["b", "a"]))
        let gone = try XCTUnwrap(Mess.settle(count: 2, by: ["a", "b"], shown: []))
        XCTAssertEqual(gone.count, 0); XCTAssertEqual(gone.by, [])
        let more = try XCTUnwrap(Mess.settle(count: 0, by: [], shown: ["a", ""]))
        XCTAssertEqual(more.count, 2); XCTAssertEqual(more.by, ["a"])
        var p = PetState()
        p.born = 1_000_000 - 200 * 86400; p.lastSim = 1_000_000; p.poops = 5; p.poopDue = true; p.potty = 0.13; p.asleep = false
        p.catchUp(1_000_000 + 3600, risk: false)
        XCTAssertEqual(p.poops, 5, "안 켠 동안 똥 하나를 더 누자 다섯 개가 세 개로 줄었음")
    }

    /// 0.14.81 (439 기록: 쿤스 똥이 6~7m 떨어진 곳에 며칠씩): 벽 너머·살림 구역 밖에 남은 똥은 치울 수 있는 자리로, 제대로 있는 똥은 그대로
    func testFarPoopComesBack() throws {
        // 방 x 0...3, z 0...4 · 문 밖 복도 x 1...2, z 4...8 (걸어서 닿음) · 벽 너머 x > 3.1 은 닿지 않음
        func reach(_ q: SIMD2<Float>) -> Bool { (q.x > 0 && q.x < 3 && q.y > 0 && q.y < 4) || (q.x > 1 && q.x < 2 && q.y >= 4 && q.y < 8) }
        let bed = Mess.Area(c: SIMD2(2.5, 1), yaw: 0.4, h: SIMD2(0.28, 0.28)), bowl = Mess.Area(c: SIMD2(1.5, 3), yaw: 0, h: SIMD2(0.08, 0.08))
        let pad = Mess.Area(c: SIMD2(0.4, 0.5), yaw: 0, h: SIMD2(0.23, 0.17))
        func go(_ q: SIMD2<Float>) -> SIMD2<Float>? {
            Mess.rescue(q, r: 0.035, items: [bed, bowl, pad], rest: [bed, bowl], avoid: [pad], reach: { reach($0) }, near: { reach($0) }, open: { _ in true })
        }
        XCTAssertNil(go(SIMD2(1.2, 1.5)), "방 안의 똥을 옮김")
        XCTAssertNil(go(SIMD2(1.5, 4.8)), "살림 곁 문 앞의 똥을 옮김")
        for far in [SIMD2<Float>(1.5, 7.5), SIMD2(5.7, 1), SIMD2(3.4, 1), SIMD2(-4, -4)] {
            let q = try XCTUnwrap(go(far), "\(far) 의 똥을 그대로 둠")
            XCTAssertTrue(reach(q), "\(far) → \(q): 닿지 않는 곳")
            XCTAssertTrue(Mess.inHome(q, [bed, bowl, pad]))
            XCTAssertTrue(Mess.clear(q, r: 0.035, [bed, bowl]), "쉬는 곳 위")
            XCTAssertNil(go(q), "옮긴 자리를 또 옮김")
        }
    }

    /// 바닥 살림은 볼일 보는 곳만 빼고 모두 자국 금지 (새 살림도 저절로)
    func testNoPottyCoversAllFurniture() {
        for id in Catalog.placeable where !Catalog.pottyPlaces.contains(id) && Specs.of(Catalog.base(id)) != nil {
            XCTAssertTrue(Catalog.noPotty.contains(id), "\(id) 위에 자국이 놓일 수 있음")
        }
        for id in Catalog.pottyPlaces { XCTAssertFalse(Catalog.noPotty.contains(id)) }
    }
}
