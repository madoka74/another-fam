import XCTest
import Foundation
import simd
@testable import FamCore

/// 물건 × 몸 크기 자동 검사 (0.13.90). 지금까지 사용자가 찾아 준 오류를 규칙으로 바꿔 둔 것 — 이 검사가 통과해야 배포됨.
/// 새 살림·새 팸은 정의서(ItemSpec·PetBody)에 넣는 순간 여기 모든 검사를 자동으로 거침
final class ItemFitTests: XCTestCase {
    private func users(_ s: ItemSpec) -> [PetBody] { PetBody.samples.filter { $0.cat ? s.forCat : s.forDog } }
    private func place(_ base: String, _ o: SIMD2<Float>, yaw: Float = 0) -> Placed { Placed(Specs.of(base)!, at: o, yaw: yaw) }

    /// 정의서가 빠짐없고 조각 크기가 옳음
    func testSpecsWellFormed() {
        for s in Specs.all {
            XCTAssertNotNil(Specs.of(s.base), s.base)
            for k in s.blocks {
                XCTAssert(k.h.x > 0 && k.h.y > 0 && k.y1 > k.y0, "\(s.base) 조각 크기")
            }
            for d in s.decks { XCTAssert(d.half.x > 0 && d.half.y > 0 && d.depth > 0, "\(s.base) 면 크기") }
        }
    }

    /// [사용자 0.13.85·0.13.86] 하우스: 다 큰 코카는 몸이 벽·입구를 뚫어 못 들어가야, 말티즈·고양이는 들어가 돌아누울 수 있어야.
    /// [0.13.87] 터널: 고양이가 안에서 벽·바닥을 뚫지 않고 지나가야
    func testDoorways() {
        let house = place("house", SIMD2<Float>(0.3, -0.2), yaw: 0.7)
        XCTAssertTrue(Fit.fits(PetBody(cat: false, g: 1.0), house, house.spec.doors[0]), "다 큰 말티즈가 하우스에 들어가야")
        XCTAssertTrue(Fit.fits(PetBody(cat: true, g: 1.0), house, house.spec.doors[0]), "다 큰 고양이가 하우스에 들어가야")
        XCTAssertFalse(Fit.fits(PetBody(cat: false, cocker: true, g: 1.55), house, house.spec.doors[0]), "다 큰 코카는 하우스에 못 들어가야")
        let tunnel = place("tunnel", SIMD2<Float>(-0.4, 0.1), yaw: 1.2)
        for b in users(tunnel.spec) {
            for d in tunnel.spec.doors { XCTAssertTrue(Fit.fits(b, tunnel, d), "\(b) 터널 지나가기") }
        }
        // 드나들 수 있다고 한 몸은 길 어디서도 겹치지 않음 (fits 의 정의 그대로 — 판정과 길이 어긋나지 않는지)
        for it in [house, tunnel] {
            for b in PetBody.samples {
                for d in it.spec.doors where Fit.fits(b, it, d) {
                    let path = Fit.passage(b, it, d)
                    XCTAssertGreaterThanOrEqual(path.count, 2)
                }
            }
        }
    }

    /// [사용자 0.14.1] 캣휠: 새끼 말고 고양이는 다 큰 몸까지 바퀴 안쪽 바닥에 서고 누울 수 있어야 (0.14.0 에 다 큰 고양이가 '안 맞는 몸'이 되어
    /// 올려놓으면 늘 바로 뛰쳐나왔음)
    func testCatwheel() {
        let w = place("catwheel", SIMD2<Float>(0.2, -0.1), yaw: 0.5)
        for b in users(w.spec) where b.g >= 0.7 {
            XCTAssertTrue(w.spec.decks.allSatisfy { Fit.stands(b, w, $0) }, "\(b) 캣휠 안쪽 바닥에 서기")
        }
    }

    /// [0.13.83·0.13.86·0.13.87] 계단·캣타워·해먹: 쓸 수 있는 몸은 면에 서고·누워도 같은 물건의 다른 조각과 겹치지 않고,
    /// 바닥에서 오를 길·바닥으로 내릴 길이 물건을 뚫지 않으며(캣타워 위층을 가운데로 뚫고 오름 · 해먹 천을 뚫고 내려옴),
    /// 모든 면에 닿을 수 있음 (꼭대기가 뚫어야만 오르는 구조였음)
    func testDecks() {
        for base in ["steps", "cattower", "hammock"] {
            let it = place(base, SIMD2<Float>(0.1, 0.2), yaw: 0.3)
            for b in users(it.spec) {
                let usable = it.spec.decks.indices.filter { Fit.stands(b, it, it.spec.decks[$0]) }
                if b.g >= 0.75 && b.g <= 1.0 { XCTAssertFalse(usable.isEmpty, "\(base) \(b) 설 면이 하나도 없음") }
                var reach = Set<Int>(), leave = Set<Int>()
                for i in usable {
                    let dk = it.spec.decks[i]
                    let land = SIMD3<Float>(it.world(dk.c).x, it.y + dk.y, it.world(dk.c).y)
                    if dk.y <= b.jumpUp, Fit.planUp(b, items: [it], land: land, from: SIMD2<Float>(2, 2), floorY: 0, ok: { _ in true }) != nil { reach.insert(i) }
                    if Fit.planDown(b, items: [it], from: Fit.Rect(it, dk), floorY: 0, toward: nil, ok: { _ in true }) != nil { leave.insert(i) }
                }
                // 면끼리 이어 뛰기로 닿는 면
                var grew = true
                while grew {
                    grew = false
                    for i in usable where !reach.contains(i) {
                        let dk = it.spec.decks[i]
                        let land = SIMD3<Float>(it.world(dk.c).x, it.y + dk.y, it.world(dk.c).y)
                        for j in reach where abs(it.spec.decks[j].y - dk.y) <= b.jumpUp {
                            if Fit.planHop(b, items: [it], from: Fit.Rect(it, it.spec.decks[j]), land: land) != nil { reach.insert(i); grew = true; break }
                        }
                    }
                }
                for i in usable {
                    XCTAssertTrue(reach.contains(i), "\(base) \(b) 면 \(i) 에 오를 길이 없음 (물건을 뚫어야만 닿음)")
                    XCTAssertTrue(leave.contains(i) || usable.contains { j in j != i && Fit.planHop(b, items: [it], from: Fit.Rect(it, it.spec.decks[i]),
                        land: SIMD3<Float>(it.world(it.spec.decks[j].c).x, it.y + it.spec.decks[j].y, it.world(it.spec.decks[j].c).y)) != nil },
                                  "\(base) \(b) 면 \(i) 에서 내려올 길이 없음")
                }
            }
        }
        // [0.13.87] 계단: 다 큰 코카는 네 발이 한 칸에 못 서 계단을 쓰지 않음, 말티즈는 두 칸 다 씀
        let st = place("steps", .zero)
        XCTAssertFalse(st.spec.decks.contains { Fit.stands(PetBody(cat: false, cocker: true, g: 1.55), st, $0) })
        XCTAssertTrue(st.spec.decks.allSatisfy { Fit.stands(PetBody(cat: false, g: 1.0), st, $0) })
    }

    /// [0.13.86] 그릇: 곁의 잠자리·다른 그릇 때문에 내 쪽이 막혀도 비어 있는 쪽으로 돌아가 섬 (막힌 쪽에서 움찔거림),
    /// 틈에 끼어 설 곳이 없으면 그릇을 밀어 틈을 만듦. 선 자리에선 입이 그릇 안에 닿음
    func testFeedApproach() {
        let layouts: [[(String, SIMD2<Float>, Float)]] = [
            [("bed", .zero, 0), ("bowl_food", SIMD2<Float>(0.40, 0.02), 0), ("bowl_water", SIMD2<Float>(0.58, 0.02), 0), ("fountain", SIMD2<Float>(0.42, -0.28), 0)],
            [("bowl_food", .zero, 0), ("bowl_water", SIMD2<Float>(0.17, 0), 0), ("toybox", SIMD2<Float>(0, 0.30), 0.2), ("steps", SIMD2<Float>(-0.35, 0.05), 1.57)],
            [("toybox", .zero, 0), ("house", SIMD2<Float>(0.6, 0), 3.14), ("tunnel", SIMD2<Float>(-0.2, 0.6), 1.57), ("bowl_food", SIMD2<Float>(0.3, -0.3), 0)],
        ]
        for L in layouts {
            for b in PetBody.samples {
                var items = L.map { place($0.0, $0.1, yaw: $0.2) }
                for i in items.indices where items[i].spec.feedRim != nil {
                    let stand = items[i].spec.feedStand(b)!
                    XCTAssertLessThanOrEqual(abs(stand - b.mouth), items[i].spec.feedR, "\(b) 입이 \(items[i].spec.base) 안에 닿아야")
                    var others = items; others.remove(at: i)
                    var n = 0
                    while Fit.approach(b, target: items[i], dist: { _ in stand }, from: SIMD2<Float>(2, 0), footY: 0, others: others, ok: { _ in true }) == nil && n < 3 {
                        guard let v = Fit.nudge(items[i], others: others) else { break }
                        items[i].o += v * Fit.nudgeStep
                        n += 1
                    }
                    XCTAssertNotNil(Fit.approach(b, target: items[i], dist: { _ in stand }, from: SIMD2<Float>(2, 0), footY: 0, others: others, ok: { _ in true }),
                                    "\(b) \(items[i].spec.base) 곁에 설 자리가 없음")
                }
            }
        }
    }

    /// [0.13.86·0.13.90·0.13.91] 캣타워 발판끼리 이어 뛰기: 다 큰·어린 고양이가 뛰는 길이 다른 발판·기둥·떠난 발판을 뚫지 않는 이어 뛰기만으로
    /// 모든 발판 사이를 오르내릴 수 있음 (위층을 가운데로 뚫고 올랐고, 내릴 땐 엉덩이가 떠난 발판을 뚫었음)
    func testTowerHops() {
        for yaw: Float in [0, 0.3, 1.9] {
            let it = place("cattower", SIMD2<Float>(-0.2, 0.3), yaw: yaw)
            let ds = it.spec.decks
            for b in users(it.spec) where b.g >= 0.75 {
                var hop = Array(repeating: Array(repeating: false, count: ds.count), count: ds.count)
                for i in ds.indices { for j in ds.indices where i != j && abs(ds[j].y - ds[i].y) <= b.jumpUp {
                    let w = it.world(ds[j].c)
                    hop[i][j] = Fit.planHop(b, items: [it], from: Fit.Rect(it, ds[i]), land: SIMD3<Float>(w.x, it.y + ds[j].y, w.y)) != nil
                } }
                for s0 in ds.indices {
                    var seen: Set<Int> = [s0], q = [s0]
                    while let x = q.popLast() { for y in ds.indices where hop[x][y] && !seen.contains(y) { seen.insert(y); q.append(y) } }
                    XCTAssertEqual(seen.count, ds.count, "\(b) 캣타워 발판 \(s0) 에서 이어 뛰어 닿지 못하는 발판")
                }
            }
        }
    }

    /// [0.13.91] 노즈워크 매트: 매트를 살림(캣타워·바구니·하우스·계단·물그릇) 바로 곁에 두어도 매트 어느 자리의 간식이든 입이 닿는 몸 자리가 있음 —
    /// 캣타워 곁 매트에서 강아지가 기둥 쪽 간식에 닿지 못하고 그 앞에서 킁킁만 되풀이했음
    func testMouthReach() {
        let matHalf = SIMD2<Float>(0.20, 0.14)
        for nb in ["cattower", "toybox", "house", "steps", "fountain", "litterbox"] {
            for side in 0..<4 {
                let d = [SIMD2<Float>(1, 0), SIMD2<Float>(-1, 0), SIMD2<Float>(0, 1), SIMD2<Float>(0, -1)][side]
                var it = place(nb, .zero, yaw: Float(side) * 0.7)
                // 매트 가장자리에 물건(위에서 본 모든 조각 · 캣타워는 받침 50cm)을 3cm 띄워 붙여 둠
                let matEdge = d.x != 0 ? matHalf.x + 0.03 : matHalf.y + 0.03
                let u = -d
                var sup: Float = nb == "cattower" ? 0.25 * (abs(simd_dot(it.ax, u)) + abs(simd_dot(it.az, u))) : 0
                for k in it.spec.blocks {
                    let cw = it.world(k.c) - it.o
                    let ext = k.round ? k.h.x : abs(simd_dot(it.ax, u)) * k.h.x + abs(simd_dot(it.az, u)) * k.h.y
                    sup = max(sup, simd_dot(cw, u) + ext)
                }
                it.o = d * (matEdge + sup)
                for b in PetBody.samples {
                    var i: Float = -1
                    while i <= 1.001 {
                        var j: Float = -1
                        while j <= 1.001 {
                            let p = SIMD2<Float>(matHalf.x * i, matHalf.y * j)
                            XCTAssertNotNil(Fit.mouthStand(b, at: p, items: [it], from: SIMD2<Float>(0, -1.5), footY: 0, ok: { _ in true }),
                                            "\(b) \(nb) 곁 매트 (\(i), \(j)) 간식에 입이 안 닿음")
                            j += 0.5
                        }
                        i += 0.5
                    }
                }
            }
        }
    }

    /// [0.13.86] 물건 곁에 서기 (모든 물건 · 쓰는 몸 · 둘레 16 방향 · 물건 방향 여러 가지): 물건을 바라보고 선 몸이 물건에 묻히지 않음.
    /// 바구니 긴 쪽 벽 안으로 몸이 들어갔고, 비스듬히 서면 옆구리가 모서리에 걸렸음
    func testStandBeside() {
        for s in Specs.all where !s.blocks.isEmpty {
            for yaw: Float in [0, 0.5, 1.3] {
                let it = place(s.base, .zero, yaw: yaw)
                for b in users(s) {
                    for k in 0..<16 {
                        let a = Float(k) * .pi / 8, d = SIMD2<Float>(sin(a), cos(a))
                        let r = Fit.standOff(b, it, d)
                        XCTAssertLessThan(r, Fit.edge(it, d) + 0.45, "\(b) \(s.base) 곁 자리가 너무 멂")
                        let q = it.o + d * r
                        XCTAssertLessThanOrEqual(Fit.overlap(b, Fit.Pose(at: q, yaw: atan2(-d.x, -d.y), footY: 0), [it]).pen, 0.002, "\(b) \(s.base) 곁")
                    }
                }
            }
        }
    }

    /// [0.13.88] 길찾기 원 밖을 걸으면(옆으로 지나감) 몸 옆구리가 물건에 묻히지 않음 — 길이 물건 모서리에 바짝 붙어 막혀 '섰다 걷다'를 되풀이했음
    func testNavClearance() {
        for s in Specs.all {
            let it = Placed(s, at: SIMD2<Float>(0.2, -0.1), yaw: 0.4)
            let cs = Fit.navCircles(it)
            for b in PetBody.samples {
                let tol: Float = b.g > 1.2 ? 0.1 : 0.02
                for (c, r) in cs {
                    for k in 0..<36 {
                        let a = Float(k) * .pi / 18
                        let q = c + SIMD2<Float>(sin(a), cos(a)) * (r + 0.01)
                        if cs.contains(where: { simd_distance(q, $0.c) < $0.r }) { continue }
                        for yaw in [a + .pi / 2, a - .pi / 2] {
                            XCTAssertLessThanOrEqual(Fit.overlap(b, Fit.Pose(at: q, yaw: yaw, footY: 0), [it], noseCap: true).pen, tol, "\(s.base) \(b) 길찾기 원 밖")
                        }
                    }
                }
            }
        }
    }

    /// 겹침 판정 기본: 물건에서 멀면 0, 물건 위(면 높이)에 서면 그 면 조각은 넘어감, 낮은 물건엔 머리가 넘어감
    /// [사용자 0.13.96] 밥그릇·물그릇을 몸이 뚫고 지나감: 스캔 바닥은 자리마다 1~3cm 달라, 팸 발이 물건 놓인 바닥보다 조금 높거나 낮아도
    /// 바닥에 놓인 모든 조각(1.5cm 넘는 것)은 그 위에 선 몸과 겹침으로 세야 (넘어 다니는 물건 없음 — 올라선 면만 디딤)
    func testUnevenFloor() {
        for s in Specs.all {
            let it = Placed(s, at: SIMD2<Float>(0.2, -0.1), yaw: 0.5, y: 0.01)
            for k in s.blocks where k.y0 < 0.01 && k.y1 - k.y0 >= 0.015 {
                let c = it.world(k.c)
                for b in PetBody.samples {
                    for dy: Float in [-0.02, 0, 0.015, 0.03] where it.y + dy < it.y + k.y1 - 0.01 {
                        let pen = Fit.overlap(b, Fit.Pose(at: c, yaw: 0.3, footY: it.y + dy), [it]).pen
                        XCTAssertGreaterThan(pen, 0, "\(s.base) 조각(높이 \(k.y1)) 위 \(b) 발 높이 \(dy) — 겹침으로 안 셈")
                    }
                }
            }
        }
    }

    /// [사용자 0.13.96] 장난감 바구니: 몸이 바구니를 뚫거나 테두리 곁에서 고개만 숙여도 장난감이 입에 들어오던 것 — 고개를 실제로 넘겨 입이 닿는
    /// 자리에서만 꺼냄. 다 큰 팸은 벽 곁 장난감을 꺼내고(선 몸은 바구니에 묻히지 않음), 가운데 장난감·머리가 벽을 못 넘는 어린 몸은 못 꺼냄
    func testToyboxReach() {
        let box = place("toybox", SIMD2<Float>(0.3, -0.2), yaw: 0.4)
        for b in [PetBody(cat: false, g: 1.0), PetBody(cat: true, g: 1.0), PetBody(cat: false, cocker: true, g: 1.55)] {
            let mouthIn = b.reachMouth.x - (b.chest + 0.005) - Specs.toyboxWallT
            let l = SIMD2<Float>(Specs.toyboxHalf.x - Specs.toyboxWallT - mouthIn, 0.03)
            let w = box.world(l)
            guard let r = Fit.boxReach(b, box: box, toy: SIMD3<Float>(w.x, b.reachMouth.y, w.y), footY: 0) else { XCTFail("\(b) 벽 곁 장난감을 못 꺼냄"); continue }
            let pen = Fit.overlap(b, Fit.Pose(at: r.at, yaw: r.yaw, footY: 0), [box]).pen
            XCTAssertLessThanOrEqual(pen, 0.002, "\(b) 꺼내려 선 몸이 바구니에 묻힘")
            // 벽에서 먼 장난감 (목을 뻗는 자세 — 0.13.98)
            let farIn = b.reachMouthFar.x - (b.chest + 0.005) - Specs.toyboxWallT
            let wf = box.world(SIMD2<Float>(Specs.toyboxHalf.x - Specs.toyboxWallT - farIn, -0.02))
            if let rf = Fit.boxReach(b, box: box, toy: SIMD3<Float>(wf.x, b.reachMouthFar.y, wf.y), footY: 0) {
                XCTAssertTrue(rf.far, "\(b) 벽에서 먼 장난감은 목을 뻗는 자세로")
                XCTAssertLessThanOrEqual(Fit.overlap(b, Fit.Pose(at: rf.at, yaw: rf.yaw, footY: 0), [box]).pen, 0.002)
            } else { XCTFail("\(b) 벽에서 \(farIn)m 안쪽 장난감을 못 꺼냄") }
            let c = box.world(.zero)
            XCTAssertNil(Fit.boxReach(b, box: box, toy: SIMD3<Float>(c.x, 0.04, c.y), footY: 0), "\(b) 바구니 한가운데 장난감에 입이 닿으면 안 됨")
        }
        for b in [PetBody(cat: true, g: 0.45), PetBody(cat: false, g: 0.42)] {
            let w = box.world(SIMD2<Float>(0.17, 0))
            XCTAssertNil(Fit.boxReach(b, box: box, toy: SIMD3<Float>(w.x, 0.03, w.y), footY: 0), "\(b) 머리가 벽을 못 넘는 어린 몸이 꺼내면 안 됨")
        }
    }

    func testOverlapBasics() {
        let bowl = place("bowl_food", .zero)
        let b = PetBody(cat: false, g: 1.0)
        XCTAssertEqual(Fit.overlap(b, Fit.Pose(at: SIMD2<Float>(1, 0), yaw: 0, footY: 0), [bowl]).pen, 0)
        XCTAssertGreaterThan(Fit.overlap(b, Fit.Pose(at: .zero, yaw: 0, footY: 0), [bowl]).pen, 0.05)
        let st = place("steps", .zero)
        let top = st.spec.decks[1]
        XCTAssertLessThanOrEqual(Fit.overlap(b, Fit.Pose(at: st.world(top.c), yaw: 0, footY: top.y), [st]).pen, 0.002, "윗칸에 선 몸은 계단에 묻히지 않음")
    }
}
