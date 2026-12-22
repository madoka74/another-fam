import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.38 공간·가구 편집 (FamCore/SpaceEdit.swift — 앱 WalkStore.load·편집 화면·산책 중 가구 맞추기가 같은 함수를 씀)
/// 방 하나(4m × 3m, 5cm 칸)를 흉내 냄: 소파(1m × 0.5m, 45cm)·탁자(0.6m × 0.6m, 72cm). 스캔처럼 가구 밑은 걸을 칸이 아님
final class SpaceEditTests: XCTestCase {
    typealias V2 = SIMD2<Float>
    typealias Key = SIMD2<Int32>

    /// sofaWalk: 가구 밑도 걸을 칸인지 (어나더 스페이스에서 가져온 공간은 방 사각형 전체가 걸을 칸, 가구는 따로)
    func room(sofaWalk: Bool = false) -> SpaceEdit.Grid {
        let res: Float = 0.05, W = 80, H = 60
        var walk = [UInt8](repeating: 0, count: W * H)
        // 둘레 0.2m 는 벽 밖 (걸을 수 없음)
        for j in 4..<(H - 4) { for i in 4..<(W - 4) { walk[j * W + i] = 1 } }
        var furn: [Key: Float] = [:]
        // 소파: u 1.0~2.0, v 0.4~0.9 (10cm 칸 10~19, 4~8)
        for a in 10...19 { for b in 4...8 { furn[Key(Int32(a), Int32(b))] = 0.45 } }
        // 탁자: u 2.6~3.2, v 1.6~2.2
        for a in 26...31 { for b in 16...21 { furn[Key(Int32(a), Int32(b))] = 0.72 } }
        if !sofaWalk {
            for j in 0..<H { for i in 0..<W {
                let p = V2((Float(i) + 0.5) * res, (Float(j) + 0.5) * res)
                if furn[Key(Int32((p.x / 0.1).rounded(.down)), Int32((p.y / 0.1).rounded(.down)))] != nil { walk[j * W + i] = 0 }
            } }
        }
        let walls = [SpaceEdit.Wall(a: V2(0.2, 0.2), b: V2(3.8, 0.2), n: V2(0, 1)),
                     SpaceEdit.Wall(a: V2(0.2, 2.8), b: V2(3.8, 2.8), n: V2(0, -1)),
                     SpaceEdit.Wall(a: V2(0.2, 0.2), b: V2(0.2, 2.8), n: V2(1, 0)),
                     SpaceEdit.Wall(a: V2(3.8, 0.2), b: V2(3.8, 2.8), n: V2(-1, 0))]
        return SpaceEdit.Grid(W: W, H: H, res: res, u0: 0, v0: 0, walk: walk, furnCell: 0.1, furn: furn, walls: walls)
    }

    func testEmptyEditsChangeNothing() {
        let g = room()
        XCTAssertEqual(SpaceEdit.apply(SpaceEdits(), to: g), g)
    }

    /// 소파를 눌러 상자로 → 1m 옮김: 옛 자리는 가구 없고 걸을 수 있음, 새 자리는 45cm 가구
    func testPickAndMoveSofa() {
        let g = room()
        guard let pk = SpaceEdit.pick(at: V2(1.5, 0.65), edits: SpaceEdits(), base: g), case .scan(let b, let cells) = pk else { return XCTFail("소파를 못 고름") }
        XCTAssertEqual(cells.count, 50)
        XCTAssertEqual(b.w, 1.0, accuracy: 0.001)
        XCTAssertEqual(b.d, 0.5, accuracy: 0.001)
        XCTAssertEqual(b.h, 0.45, accuracy: 0.001)
        var e = SpaceEdits()
        guard let i = SpaceEdit.adopt(pk, into: &e, cell: g.furnCell) else { return XCTFail() }
        // 상자로 바꾸기만 하면 모양 그대로
        let same = SpaceEdit.apply(e, to: g)
        XCTAssertEqual(same.furn, g.furn)
        e.adds[i].cz += 1.0
        let r = SpaceEdit.apply(e, to: g)
        XCTAssertEqual(r.furnTop(V2(1.5, 0.65)), 0)
        XCTAssertTrue(r.walkable(V2(1.5, 0.65)), "가구를 옮긴 자리는 걸을 수 있어야")
        XCTAssertEqual(r.furnTop(V2(1.5, 1.65)), 0.45, accuracy: 0.001)
        XCTAssertFalse(SpaceEdit.overlaps(i, edits: e, base: g))
        // 탁자는 그대로
        XCTAssertEqual(r.furnTop(V2(2.9, 1.9)), 0.72, accuracy: 0.001)
    }

    /// 지우는 사각형은 고른 칸만 — 바로 곁의 다른 높이 가구는 남음
    func testEraseOnlyPickedCells() {
        var g = room()
        g.furn[Key(20, 4)] = 0.9           // 소파 오른쪽 끝에 붙은 높은 스탠드
        guard let pk = SpaceEdit.pick(at: V2(1.2, 0.5), edits: SpaceEdits(), base: g) else { return XCTFail() }
        var e = SpaceEdits()
        let i = SpaceEdit.adopt(pk, into: &e, cell: g.furnCell)!
        e.adds.remove(at: i)                // 소파 지우기
        let r = SpaceEdit.apply(e, to: g)
        XCTAssertEqual(r.furnTop(V2(2.05, 0.45)), 0.9, accuracy: 0.001, "곁 스탠드는 남아야")
        XCTAssertEqual(r.furnTop(V2(1.95, 0.45)), 0)
        XCTAssertEqual(r.furnTop(V2(1.05, 0.85)), 0)
    }

    /// 어나더 스페이스에서 가져온 공간: 가구 밑도 원래 걸을 칸 — 비워도 그대로 걸을 칸
    func testImportedSpaceWalkUnderFurniture() {
        let g = room(sofaWalk: true)
        var e = SpaceEdits()
        let pk = SpaceEdit.pick(at: V2(1.5, 0.65), edits: e, base: g)!
        let i = SpaceEdit.adopt(pk, into: &e, cell: g.furnCell)!
        e.adds[i].cx += 0.5
        let r = SpaceEdit.apply(e, to: g)
        XCTAssertEqual(r.walk, g.walk)
        XCTAssertEqual(r.furnTop(V2(2.4, 0.65)), 0.45, accuracy: 0.001)
    }

    /// 새 가구(빈 바닥)와 겹침: 벽 밖으로 나가면·탁자와 겹치면 겹침, 탁자 위에 얹으면 겹침 아님
    func testOverlapAndRest() {
        let g = room()
        var e = SpaceEdits()
        e.adds.append(.init(cx: 2.0, cz: 2.0, w: 0.4, d: 0.4, h: 0.3))
        XCTAssertFalse(SpaceEdit.overlaps(0, edits: e, base: g))
        e.adds[0].cx = 0.15                 // 벽 밖에 걸침
        XCTAssertTrue(SpaceEdit.overlaps(0, edits: e, base: g))
        e.adds[0].cx = 2.9; e.adds[0].cz = 1.9   // 탁자와 겹침
        XCTAssertTrue(SpaceEdit.overlaps(0, edits: e, base: g))
        // 탁자 위에 얹기 (밑면 = 탁자 윗면)
        let y = SpaceEdit.restHeight(for: 0, edits: e, base: g)
        XCTAssertEqual(y, 0.72, accuracy: 0.001)
        e.adds[0].y = y
        XCTAssertFalse(SpaceEdit.overlaps(0, edits: e, base: g))
        let r = SpaceEdit.apply(e, to: g)
        XCTAssertEqual(r.furnTop(V2(2.9, 1.9)), 1.02, accuracy: 0.001)
        // 탁자 가장자리만 걸치면 바닥
        e.adds[0].cx = 3.35
        XCTAssertEqual(SpaceEdit.restHeight(for: 0, edits: e, base: g), 0)
    }

    /// 바닥 넓히기(칸 밖까지)·막기: 걸을 칸과 벽 줄이 따라옴, 고치지 않은 벽은 그대로
    func testFloorEditsAndWalls() {
        let g = room()
        var e = SpaceEdits()
        // 오른쪽 벽 밖으로 1m 넓힘 (u 3.8 → 5.0) — 원래 칸은 4m 까지
        e.floor.append(.init(r: .init(V2(3.7, 1.0), V2(5.0, 2.0)), add: true))
        let r = SpaceEdit.apply(e, to: g)
        XCTAssertTrue(r.walkable(V2(4.6, 1.5)))
        XCTAssertGreaterThan(r.W, g.W)
        XCTAssertFalse(r.walkable(V2(4.6, 2.5)))
        // 넓힌 곳 끝(u 5.0)에 새 벽, 그 사이 옛 오른쪽 벽 조각(v 1.0~2.0)은 빠짐
        XCTAssertTrue(r.walls.contains { abs($0.a.x - 5.0) < 0.03 && abs($0.b.x - 5.0) < 0.03 && $0.n.x < 0 })
        let oldRight = r.walls.filter { abs($0.a.x - 3.8) < 0.001 && abs($0.b.x - 3.8) < 0.001 }
        XCTAssertFalse(oldRight.contains { min($0.a.y, $0.b.y) < 1.5 && max($0.a.y, $0.b.y) > 1.5 }, "넓힌 곳 가운데 옛 벽이 남음")
        XCTAssertTrue(oldRight.contains { min($0.a.y, $0.b.y) < 0.5 }, "고치지 않은 옛 벽은 남아야")
        XCTAssertTrue(r.walls.contains { abs($0.a.y - 0.2) < 0.001 && abs($0.b.y - 0.2) < 0.001 }, "위쪽 벽 그대로")
        // 막기: 왼쪽 아래 1m × 1m
        var e2 = SpaceEdits()
        e2.floor.append(.init(r: .init(V2(0.0, 1.8), V2(1.0, 3.0)), add: false))
        let r2 = SpaceEdit.apply(e2, to: g)
        XCTAssertFalse(r2.walkable(V2(0.5, 2.4)))
        XCTAssertTrue(r2.walkable(V2(1.5, 2.4)))
        XCTAssertTrue(r2.walls.contains { abs($0.a.x - 1.0) < 0.03 && abs($0.b.x - 1.0) < 0.03 && $0.n.x > 0 }, "막은 곳 가장자리에 벽")
        // 그린 차례: 넓혔다가 그 안을 막으면 막힘
        var e3 = e
        e3.floor.append(.init(r: .init(V2(4.2, 1.0), V2(5.0, 2.0)), add: false))
        let r3 = SpaceEdit.apply(e3, to: g)
        XCTAssertFalse(r3.walkable(V2(4.6, 1.5)))
        XCTAssertTrue(r3.walkable(V2(3.95, 1.5)))
    }

    /// 큰 가구(1m 넘는 침대) 곁 바닥을 고쳐도 가구 가운데에 벽이 서지 않음 (0.14.38 화면 확인에서 본 것)
    func testNoWallsInsideBigFurniture() {
        var g = room()
        for a in 5...20 { for b in 12...26 { g.furn[Key(Int32(a), Int32(b))] = 0.5 } }       // 1.6m × 1.5m
        for j in 0..<g.H { for i in 0..<g.W where g.furnTop(g.center(i, j)) >= 0.04 { g.walk[j * g.W + i] = 0 } }
        var e = SpaceEdits()
        // 침대 가운데(가장자리에서 50cm 넘게 안쪽)를 막기 — 이미 걸을 칸이 아닌 곳이라 바뀌는 칸은 없고, 벽도 서지 않아야 함
        e.floor.append(.init(r: .init(V2(1.0, 1.6), V2(1.4, 2.0)), add: false))
        let r = SpaceEdit.apply(e, to: g)
        let inBed = r.walls.filter { w in
            let m = (w.a + w.b) / 2
            return m.x > 0.6 && m.x < 2.0 && m.y > 1.3 && m.y < 2.6
        }
        XCTAssertTrue(inBed.isEmpty, "가구 안 벽 \(inBed.count)줄")
    }

    func testCodableRoundTrip() throws {
        var e = SpaceEdits()
        e.adds.append(.init(cx: 1, cz: 2, w: 0.5, d: 0.4, h: 0.3, y: 0.7))
        e.erases.append(.init(V2(0, 0), V2(1, 1)))
        e.floor.append(.init(r: .init(V2(2, 2), V2(1, 1)), add: false))
        let d = try JSONEncoder().encode(e)
        XCTAssertEqual(try JSONDecoder().decode(SpaceEdits.self, from: d), e)
        XCTAssertEqual(e.floor[0].r.x0, 1)
        XCTAssertEqual(e.summary, "가구 1개 · 바닥 1곳")
    }

    /// 넓히기는 원래 칸 둘레 4m 까지만 (실수로 크게 그려도 칸이 끝없이 커지지 않게)
    func testGrowLimit() {
        let g = room()
        var e = SpaceEdits()
        e.floor.append(.init(r: .init(V2(3.5, 1.0), V2(40, 2.0)), add: true))
        let r = SpaceEdit.apply(e, to: g)
        XCTAssertLessThanOrEqual(Float(r.W) * r.res, Float(g.W) * g.res + SpaceEdit.growMax + 0.06)
    }
}
