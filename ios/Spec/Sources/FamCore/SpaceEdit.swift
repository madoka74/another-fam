import Foundation
import simd

/// 0.14.38 공간·가구 편집 (형선님 12/22: '어나더 스페이스처럼 가져온 공간이든 직접 스캔한 공간이든 공간과 가구를 편집')
///
/// 어나더 스페이스는 '방 구성'(위에서 본 지도에 사각형으로 방·문)과 탐험 중 '가구 맞추기'(가구 상자를 옮기고 크기를 바꿈)가 따로 있음.
/// 팸의 산책·탐험 공간은 방 사각형이 없고 '걸을 수 있는 칸 + 벽 줄 + 가구 기둥(10cm 칸마다 높이)'이라, 같은 생각을 이 꼴에 맞춤:
/// · 가구: 스캔으로 알아낸 가구 기둥 중 '비운 곳'(erases)은 없는 것으로, '넣은 상자'(adds)는 그 높이의 가구로 — 어나더 스페이스 FurnEdits 와 같은 규칙
///   (가구를 누르면 그 평평한 면이 상자가 됨 → 옮기기·크기·돌리기·지우기)
/// · 바닥: 사각형으로 '넓히기'(스캔이 놓친 바닥) · '막기'(스캔에 잘못 들어온 곳) — 그린 차례대로. 바뀐 곳 가장자리에는 벽 줄을 새로 세움
///
/// 원본(map.json)은 그대로 두고 이 편집(edits.json)을 얹어 씀 → '처음 상태로'가 언제나 되고, 어나더 스페이스에서 다시 가져와도 편집이 남음.
/// 팸이 쓰는 모든 것(길찾기 칸·몸 둘레 여유·오를 면·가상 세계 모양)이 같은 결과(apply)를 쓰므로, 편집한 대로 다니고 오름
struct SpaceEdits: Codable, Equatable, Sendable {
    /// 가구 상자: 평면 가운데(cx, cz)·폭(w, 평면 가로)·깊이(d, 평면 세로)·높이(h), 밑면 높이(y — 다른 가구 위에 올려 둔 것)
    struct Box: Codable, Equatable, Sendable {
        var cx: Float, cz: Float, w: Float, d: Float, h: Float
        var y: Float = 0
        var top: Float { y + h }
        func contains(_ p: SIMD2<Float>, margin m: Float = 0) -> Bool { abs(p.x - cx) <= w / 2 - m && abs(p.y - cz) <= d / 2 - m }
    }
    struct Rect: Codable, Equatable, Sendable {
        var x0: Float, z0: Float, x1: Float, z1: Float
        init(_ a: SIMD2<Float>, _ b: SIMD2<Float>) { x0 = min(a.x, b.x); z0 = min(a.y, b.y); x1 = max(a.x, b.x); z1 = max(a.y, b.y) }
        func contains(_ p: SIMD2<Float>, pad: Float = 0) -> Bool { p.x >= x0 - pad && p.x <= x1 + pad && p.y >= z0 - pad && p.y <= z1 + pad }
        var w: Float { x1 - x0 }
        var d: Float { z1 - z0 }
    }
    /// 바닥 한 번 그림 (넓히기 · 막기)
    struct Floor: Codable, Equatable, Sendable {
        var r: Rect
        var add: Bool
    }
    var v = 1
    var adds: [Box] = []
    var erases: [Rect] = []
    var floor: [Floor] = []

    var isEmpty: Bool { adds.isEmpty && erases.isEmpty && floor.isEmpty }
    /// 고친 것 한 줄 (설정 화면)
    var summary: String {
        var out: [String] = []
        if !adds.isEmpty { out.append("가구 \(adds.count)개") }
        if !erases.isEmpty && adds.isEmpty { out.append("가구 비움") }
        if !floor.isEmpty { out.append("바닥 \(floor.count)곳") }
        return out.isEmpty ? "고친 것 없음" : out.joined(separator: " · ")
    }
}

enum SpaceEdit {
    typealias V2 = SIMD2<Float>
    typealias Key = SIMD2<Int32>

    /// 공간의 칸 (WalkMap 에서 편집에 쓰는 것만): 걸을 수 있는 칸(res m, 평면 u0·v0 부터 W×H) + 가구 기둥(furnCell m 칸 → 윗면 높이 m) + 벽 줄
    struct Grid: Equatable, Sendable {
        var W: Int, H: Int
        var res: Float, u0: Float, v0: Float
        var walk: [UInt8]
        var furnCell: Float
        var furn: [Key: Float]
        var walls: [Wall]

        func center(_ i: Int, _ j: Int) -> V2 { V2(u0 + (Float(i) + 0.5) * res, v0 + (Float(j) + 0.5) * res) }
        func cell(_ p: V2) -> Int? {
            let i = Int(((p.x - u0) / res).rounded(.down)), j = Int(((p.y - v0) / res).rounded(.down))
            guard i >= 0, j >= 0, i < W, j < H else { return nil }
            return j * W + i
        }
        func walkable(_ p: V2) -> Bool { cell(p).map { walk[$0] != 0 } ?? false }
        func key(_ p: V2) -> Key { Key(Int32((p.x / furnCell).rounded(.down)), Int32((p.y / furnCell).rounded(.down))) }
        func furnTop(_ p: V2) -> Float { furn[key(p)] ?? 0 }
        func keyCenter(_ k: Key) -> V2 { V2((Float(k.x) + 0.5) * furnCell, (Float(k.y) + 0.5) * furnCell) }
        /// 칸 밖으로 나가지 않게 (편집 지도의 끝)
        var lo: V2 { V2(u0, v0) }
        var hi: V2 { V2(u0 + Float(W) * res, v0 + Float(H) * res) }
    }
    /// 벽 줄 (WalkMap.Seg 와 같음 — n 은 집 안 쪽)
    struct Wall: Equatable, Sendable {
        var a: V2, b: V2, n: V2
    }

    /// 가구 기둥으로 칠 가장 낮은 높이 (앱 길찾기와 같은 4cm)
    static let minFurn: Float = 0.04
    /// 넓히기로 칸을 늘릴 수 있는 한도 (원래 칸 둘레로 m)
    static let growMax: Float = 4

    // MARK: 적용

    /// 원본 칸에 편집을 얹은 결과. 가구 → 바닥 차례 (바닥을 막은 곳의 가구는 그대로 두지만 걸을 칸이 아니라 팸이 가지 않음)
    static func apply(_ e: SpaceEdits, to g0: Grid) -> Grid {
        guard !e.isEmpty else { return g0 }
        var g = g0
        // 1) 비운 곳: 그 안(칸 가운데)의 스캔 가구 기둥을 지움. 가구 밑이라 바닥이 안 보여 '걸을 수 없는 칸'이던 곳(가구 기둥이 있던 칸)은 걸을 수 있게
        if !e.erases.isEmpty {
            var gone: [Key] = []
            for (k, h) in g.furn where h >= minFurn {
                let c = g.keyCenter(k)
                if e.erases.contains(where: { $0.contains(c) }) { gone.append(k) }
            }
            for k in gone { g.furn[k] = nil }
            if !gone.isEmpty {
                let goneSet = Set(gone)
                for j in 0..<g.H { for i in 0..<g.W where g.walk[j * g.W + i] == 0 {
                    if goneSet.contains(g.key(g.center(i, j))) { g.walk[j * g.W + i] = 1 }
                } }
            }
        }
        // 2) 넣은 상자: 칸 가운데가 상자 안인 가구 칸은 그 윗면 높이 (겹치면 높은 쪽 — 어나더 스페이스 setEdits 와 같음)
        for b in e.adds {
            let top = b.top
            guard top >= minFurn, b.w > 0.01, b.d > 0.01 else { continue }
            for k in keys(in: SpaceEdits.Rect(V2(b.cx - b.w / 2, b.cz - b.d / 2), V2(b.cx + b.w / 2, b.cz + b.d / 2)), cell: g.furnCell) {
                if let o = g.furn[k], o >= top { continue }
                g.furn[k] = top
            }
        }
        // 3) 바닥 (그린 차례대로)
        if !e.floor.isEmpty {
            grow(&g, to: e.floor.filter(\.add).map(\.r))
            for f in e.floor {
                let i0 = max(0, Int(((f.r.x0 - g.u0) / g.res).rounded(.down))), i1 = min(g.W - 1, Int(((f.r.x1 - g.u0) / g.res).rounded(.down)))
                let j0 = max(0, Int(((f.r.z0 - g.v0) / g.res).rounded(.down))), j1 = min(g.H - 1, Int(((f.r.z1 - g.v0) / g.res).rounded(.down)))
                guard i0 <= i1, j0 <= j1 else { continue }
                for j in j0...j1 { for i in i0...i1 where f.r.contains(g.center(i, j)) { g.walk[j * g.W + i] = f.add ? 1 : 0 } }
            }
            g.walls = rewall(g, old: g0.walls, edited: e.floor.map(\.r))
        }
        return g
    }

    /// 사각형 안(칸 가운데)의 가구 칸들
    static func keys(in r: SpaceEdits.Rect, cell c: Float) -> [Key] {
        let a0 = Int((r.x0 / c - 0.5).rounded(.up)), a1 = Int((r.x1 / c - 0.5).rounded(.down))
        let b0 = Int((r.z0 / c - 0.5).rounded(.up)), b1 = Int((r.z1 / c - 0.5).rounded(.down))
        guard a0 <= a1, b0 <= b1, (a1 - a0 + 1) * (b1 - b0 + 1) < 400_000 else { return [] }
        var out: [Key] = []
        out.reserveCapacity((a1 - a0 + 1) * (b1 - b0 + 1))
        for a in a0...a1 { for b in b0...b1 { out.append(Key(Int32(a), Int32(b))) } }
        return out
    }

    /// 넓히기가 지금 칸 밖이면 칸을 늘림 (원래 둘레로 growMax 까지). 평면 좌표는 그대로 — u0·v0 만 바뀜
    static func grow(_ g: inout Grid, to rs: [SpaceEdits.Rect]) {
        guard !rs.isEmpty else { return }
        var lo = g.lo, hi = g.hi
        for r in rs {
            lo = simd_min(lo, V2(max(r.x0, g.lo.x - growMax), max(r.z0, g.lo.y - growMax)))
            hi = simd_max(hi, V2(min(r.x1, g.hi.x + growMax), min(r.z1, g.hi.y + growMax)))
        }
        let addL = Int(((g.lo.x - lo.x) / g.res).rounded(.up)), addT = Int(((g.lo.y - lo.y) / g.res).rounded(.up))
        let addR = Int(((hi.x - g.hi.x) / g.res).rounded(.up)), addB = Int(((hi.y - g.hi.y) / g.res).rounded(.up))
        guard addL > 0 || addT > 0 || addR > 0 || addB > 0 else { return }
        let W = g.W + max(0, addL) + max(0, addR), H = g.H + max(0, addT) + max(0, addB)
        var walk = [UInt8](repeating: 0, count: W * H)
        let dl = max(0, addL), dt = max(0, addT)
        for j in 0..<g.H { for i in 0..<g.W { walk[(j + dt) * W + (i + dl)] = g.walk[j * g.W + i] } }
        g.walk = walk
        g.u0 -= Float(dl) * g.res; g.v0 -= Float(dt) * g.res
        g.W = W; g.H = H
    }

    /// 바닥을 고친 곳의 벽 줄: 고친 사각형(한 칸 둘레까지) 안의 옛 벽 조각은 빼고, 그 안의 '집 안(걸을 칸·가구 칸) ↔ 바깥' 경계에 새 벽 줄.
    /// 고치지 않은 곳의 벽(어나더 스페이스의 방 사이 벽 등)은 그대로
    static func rewall(_ g: Grid, old: [Wall], edited: [SpaceEdits.Rect]) -> [Wall] {
        let pad = g.res * 1.01
        func touched(_ p: V2) -> Bool { edited.contains { $0.contains(p, pad: pad) } }
        var out: [Wall] = []
        // 옛 벽: 칸 길이 반 만큼씩 나눠, 고친 곳 밖인 조각만 이어 남김
        for w in old {
            let L = simd_distance(w.a, w.b)
            guard L > 1e-4 else { continue }
            let n = max(1, Int((L / (g.res * 0.5)).rounded(.up)))
            var runStart: V2? = nil, prev = w.a
            for k in 0..<n {
                let a = w.a + (w.b - w.a) * (Float(k) / Float(n)), b = w.a + (w.b - w.a) * (Float(k + 1) / Float(n))
                let keep = !touched((a + b) / 2)
                if keep { if runStart == nil { runStart = a }; prev = b }
                else if let s = runStart { out.append(Wall(a: s, b: prev, n: w.n)); runStart = nil }
            }
            if let s = runStart { out.append(Wall(a: s, b: prev, n: w.n)) }
        }
        // 새 경계 (고친 곳 안만)
        func inside(_ i: Int, _ j: Int) -> Bool {
            guard i >= 0, j >= 0, i < g.W, j < g.H else { return false }
            if g.walk[j * g.W + i] != 0 { return true }
            return g.furnTop(g.center(i, j)) >= minFurn && near(i, j)
        }
        // 가구 칸은 걸을 칸 곁(30cm)일 때만 집 안으로 (벽 너머 조각 막기 — 스캔 build 와 같은 생각)
        func near(_ i: Int, _ j: Int) -> Bool {
            let r = max(1, Int((0.3 / g.res).rounded(.up)))
            for dj in -r...r { for di in -r...r {
                let a = i + di, b = j + dj
                if a >= 0, b >= 0, a < g.W, b < g.H, g.walk[b * g.W + a] != 0 { return true }
            } }
            return false
        }
        // 가로 경계 (v = v0 + j·res: 칸 (i, j-1) 과 (i, j) 사이)
        for j in 0...g.H {
            for side in 0..<2 {
                var run: Int? = nil
                for i in 0...g.W {
                    var e = false
                    if i < g.W {
                        if touched(V2(g.u0 + (Float(i) + 0.5) * g.res, g.v0 + Float(j) * g.res)) {
                            let up = inside(i, j - 1), dn = inside(i, j)
                            e = side == 0 ? (up && !dn) : (dn && !up)
                        }
                    }
                    if e { if run == nil { run = i } }
                    else if let r = run {
                        let v = g.v0 + Float(j) * g.res
                        out.append(Wall(a: V2(g.u0 + Float(r) * g.res, v), b: V2(g.u0 + Float(i) * g.res, v), n: V2(0, side == 0 ? -1 : 1)))
                        run = nil
                    }
                }
            }
        }
        // 세로 경계 (u = u0 + i·res: 칸 (i-1, j) 과 (i, j) 사이)
        for i in 0...g.W {
            for side in 0..<2 {
                var run: Int? = nil
                for j in 0...g.H {
                    var e = false
                    if j < g.H {
                        if touched(V2(g.u0 + Float(i) * g.res, g.v0 + (Float(j) + 0.5) * g.res)) {
                            let lf = inside(i - 1, j), rt = inside(i, j)
                            e = side == 0 ? (lf && !rt) : (rt && !lf)
                        }
                    }
                    if e { if run == nil { run = j } }
                    else if let r = run {
                        let u = g.u0 + Float(i) * g.res
                        out.append(Wall(a: V2(u, g.v0 + Float(r) * g.res), b: V2(u, g.v0 + Float(j) * g.res), n: V2(side == 0 ? -1 : 1, 0)))
                        run = nil
                    }
                }
            }
        }
        return out
    }

    // MARK: 가구 고르기

    /// 누른 곳의 가구: 손으로 넣은 상자가 먼저(나중에 넣은 것·위에 올린 것 먼저), 없으면 스캔 가구 기둥의 '평평한 면'
    enum Pick: Equatable { case box(Int), scan(SpaceEdits.Box, [Key]) }

    static func pick(at p: V2, edits e: SpaceEdits, base g: Grid) -> Pick? {
        var bi: Int? = nil
        for i in e.adds.indices where e.adds[i].contains(p) {
            if let b = bi, e.adds[i].top < e.adds[b].top { continue }
            bi = i
        }
        if let bi { return .box(bi) }
        // 비운 곳을 뺀 스캔 기둥
        func h(_ k: Key) -> Float {
            guard let v = g.furn[k], v >= minFurn else { return 0 }
            let c = g.keyCenter(k)
            return e.erases.contains(where: { $0.contains(c) }) ? 0 : v
        }
        var k0 = g.key(p)
        if h(k0) < minFurn {
            // 기둥 칸 끝을 눌렀을 수 있음 — 둘레 한 칸에서 가장 가까운 것
            var best: (Key, Float)?
            for da in -1...1 { for db in -1...1 {
                let k = Key(k0.x + Int32(da), k0.y + Int32(db))
                guard h(k) >= minFurn else { continue }
                let d = simd_distance(g.keyCenter(k), p)
                if d < g.furnCell * 1.2 && (best == nil || d < best!.1) { best = (k, d) }
            } }
            guard let b = best else { return nil }
            k0 = b.0
        }
        let h0 = h(k0)
        // 같은 높이(±6cm)로 이어진 칸 (상하좌우) — 소파 방석·탁자 윗면처럼 한 면
        var seen: Set<Key> = [k0], stack = [k0], cells: [Key] = []
        while let k = stack.popLast(), cells.count < 6000 {
            cells.append(k)
            for d in [Key(1, 0), Key(-1, 0), Key(0, 1), Key(0, -1)] {
                let n = k &+ d
                guard !seen.contains(n) else { continue }
                let hn = h(n)
                if hn >= minFurn && abs(hn - h0) <= 0.06 { seen.insert(n); stack.append(n) }
            }
        }
        var lo = Key(Int32.max, Int32.max), hi = Key(Int32.min, Int32.min)
        var hs: [Float] = []
        for k in cells { lo = Key(min(lo.x, k.x), min(lo.y, k.y)); hi = Key(max(hi.x, k.x), max(hi.y, k.y)); hs.append(h(k)) }
        hs.sort()
        let c = g.furnCell
        let top = hs[hs.count / 2]
        let x0 = Float(lo.x) * c, x1 = Float(hi.x + 1) * c, z0 = Float(lo.y) * c, z1 = Float(hi.y + 1) * c
        let box = SpaceEdits.Box(cx: (x0 + x1) / 2, cz: (z0 + z1) / 2, w: x1 - x0, d: z1 - z0, h: max(0.05, top), y: 0)
        return .scan(box, cells)
    }

    /// 스캔 가구 칸들을 지울 사각형들 (줄마다 이어진 칸을 한 사각형, 위아래로 같으면 합침) — 그 칸들만 정확히 비움
    static func eraseRects(_ cells: [Key], cell c: Float) -> [SpaceEdits.Rect] {
        var rows: [Int32: [Int32]] = [:]
        for k in cells { rows[k.y, default: []].append(k.x) }
        var runs: [(a: Int32, b: Int32, y0: Int32, y1: Int32)] = []
        for y in rows.keys.sorted() {
            let xs = rows[y]!.sorted()
            var s = xs[0], p = xs[0]
            var mine: [(Int32, Int32)] = []
            for x in xs.dropFirst() { if x == p + 1 { p = x } else { mine.append((s, p)); s = x; p = x } }
            mine.append((s, p))
            for (a, b) in mine {
                if let i = runs.lastIndex(where: { $0.a == a && $0.b == b && $0.y1 == y - 1 }) { runs[i].y1 = y }
                else { runs.append((a, b, y, y)) }
            }
        }
        // 칸 가운데만 들어가게 조금 안쪽 (옆 칸을 건드리지 않음)
        let m = c * 0.25
        return runs.map { SpaceEdits.Rect(V2(Float($0.a) * c + m, Float($0.y0) * c + m), V2(Float($0.b + 1) * c - m, Float($0.y1 + 1) * c - m)) }
    }

    /// 누른 스캔 가구를 손으로 고칠 상자로 바꿈 → 새 상자 번호
    static func adopt(_ pick: Pick, into e: inout SpaceEdits, cell c: Float) -> Int? {
        switch pick {
        case .box(let i): return i
        case .scan(let b, let cells):
            e.erases += eraseRects(cells, cell: c)
            e.adds.append(b)
            return e.adds.count - 1
        }
    }

    // MARK: 상자 다루기

    /// 상자가 벽·바깥(걸을 수 없는 곳)이나 다른 가구와 겹치나 (상자 안쪽 3cm 안, 5cm 간격). 가구 위에 올린 상자는 받침 가구와는 겹침이 아님
    static func overlaps(_ i: Int, edits e: SpaceEdits, base g: Grid) -> Bool {
        guard i >= 0, i < e.adds.count else { return false }
        let b = e.adds[i]
        var others = e
        others.adds.remove(at: i)
        let rest = apply(others, to: g)
        var x = b.cx - b.w / 2 + 0.03
        while x <= b.cx + b.w / 2 - 0.03 {
            var z = b.cz - b.d / 2 + 0.03
            while z <= b.cz + b.d / 2 - 0.03 {
                let p = V2(x, z)
                let top = rest.furnTop(p)
                // 벽·바깥: 걸을 수 없고 가구도 아닌 곳 (가구 밑이라 걸을 칸이 아니던 곳은 가구로 셈)
                if !rest.walkable(p) && top < minFurn { return true }
                // 다른 가구: 그 윗면이 이 상자 밑면보다 높음 (받침 위에 얹은 것은 겹침이 아님)
                if top >= minFurn && top > b.y + 0.02 { return true }
                z += 0.05
            }
            x += 0.05
        }
        return false
    }

    /// 상자를 옮길 때 받침 높이: 옮긴 자리 아래 다른 가구(넣은 상자·스캔 기둥) 윗면이 있으면 그 위에 얹음(밑면 = 받침 윗면), 없으면 바닥.
    /// '올려 두기'를 따로 누르지 않아도 선반·탁자 위에 놓임 (어나더 스페이스 가구 맞추기와 같음)
    static func restHeight(for i: Int, edits e: SpaceEdits, base g: Grid) -> Float {
        guard i >= 0, i < e.adds.count else { return 0 }
        let b = e.adds[i]
        var others = e
        others.adds.remove(at: i)
        let rest = apply(SpaceEdits(adds: others.adds, erases: others.erases, floor: []), to: g)
        // 상자 가운데 쪽 절반 넓이에서 가장 많이 받치는 높이 (가장자리만 걸친 건 받침이 아님)
        var tops: [Float] = []
        var x = b.cx - b.w / 4
        while x <= b.cx + b.w / 4 {
            var z = b.cz - b.d / 4
            while z <= b.cz + b.d / 4 { tops.append(rest.furnTop(V2(x, z))); z += 0.05 }
            x += 0.05
        }
        guard !tops.isEmpty else { return 0 }
        let under = tops.filter { $0 >= minFurn }
        guard Float(under.count) >= Float(tops.count) * 0.6 else { return 0 }
        let s = under.sorted()
        return s[s.count / 2]
    }
}
