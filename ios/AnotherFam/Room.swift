import Foundation
import ARKit
import RealityKit
import simd
import QuartzCore

/// 손 하나의 지금 모습 (세계 좌표)
struct HandState {
    var seen = false
    var right = false
    var wrist = SIMD3<Float>(0, 0, 0), palm = SIMD3<Float>(0, 0, 0), palmN = SIMD3<Float>(0, -1, 0)
    var index = SIMD3<Float>(0, 0, 0), thumb = SIMD3<Float>(0, 0, 0), middle = SIMD3<Float>(0, 0, 0)
    var fingers = SIMD3<Float>(0, 0, -1)            // 손목 → 손가락 방향
    var vel = SIMD3<Float>(0, 0, 0)
    var pinch = false, fist = false
    /// 가리키는 손 (0.13.40): 검지만 곧게 펴고 가운데·약지·새끼손가락은 접음 — 검지 방향
    var pointing = false
    var pointDir = SIMD3<Float>(0, 0, -1)
    var lastT: Double = 0
    /// 집은 자리 (엄지·검지 사이)
    var grip: SIMD3<Float> { (index + thumb) * 0.5 }
    /// 손바닥이 위를 봄
    var palmUp: Bool { palmN.y > 0.55 }
}

/// 개가 올라갈 수 있는 평평한 면 (소파·낮은 의자)
struct Perch {
    var center: SIMD3<Float>
    var ax: SIMD3<Float>, az: SIMD3<Float>          // 면의 가로·세로 방향 (수평)
    var half: SIMD2<Float>
    var lap = false                                   // 앉아 있는 내 무릎 (0.13.6 고양이)
    var body = false                                  // 내가 직접 내 몸(다리·무릎) 위에 내려놓은 자리 (0.13.11 — 높이·자리는 내려놓은 손으로 잰 값)
    var shelf = false                                 // 탐험 온실의 가상 선반·창턱 (0.13.40): ax = 벽을 따라, az = 벽에서 안쪽 — 올라서면 벽을 따라 몸을 돌림
    var window = false                                //   창가 (창밖 구경)
    /// 방에 놓은 물건(계단·캣타워)의 면 (0.13.83) — 스캔 면 확인 대신 물건이 그 자리에 있는지로 봄
    var prop = false
    /// 방에 놓은 계단의 칸 (0.13.83): 1 아랫칸 · 2 윗칸 — 지나가는 디딤돌 (쉬지 않음). 0 이면 계단 아님
    var stair = 0
    /// 계단 앞 바닥 (아랫칸 앞)·계단 뒤 윗면 끝 (소파에 닿는 쪽) — 세계
    var stairFront = SIMD3<Float>(0, 0, 0), stairBack = SIMD3<Float>(0, 0, 0)
}

/// 바닥 길찾기 격자 (8cm 칸). 스캔 그물에서 '바닥이 보인 칸'과 '개 키 높이 안에 물건이 있는 칸'을 모음
final class NavGrid {
    static let cell: Float = 0.08
    static let n = 160
    var ox: Float = 0, oz: Float = 0                // 격자 한가운데의 세계 자리
    var seen = [UInt8](repeating: 0, count: n * n)
    var block = [UInt16](repeating: 0, count: n * n)
    private var byAnchor: [UUID: [Int32]] = [:]
    /// 공간 인식을 못 쓸 때: 시작한 곳 둘레를 빈 바닥으로 봄
    var open = false
    /// 열린 바닥의 반지름 (m). 기기는 2.5m, 화면 없는 시뮬레이션 방(14×14m 바닥판)은 6m — 0.14.11 (19): 2.5m 원이면 던진 공이 원 밖으로
    /// 굴러 멈춰 '길 없음'으로 3초 만에 그만뒀음(시뮬레이션 fetch 12번 모두). 실제 방에선 벽·가구가 공을 멈춤
    var openR: Float = 2.5
    /// 바닥에 놓인 물건(그릇·계단) — 그 둘레로는 지나가지 않음
    var extra: [(c: SIMD2<Float>, r: Float)] = []
    var ready: Bool { open || seenCount > 40 || (savedOnly && mask != nil) }
    private(set) var seenCount = 0

    func reset(x: Float, z: Float) {
        ox = x; oz = z
        for i in 0..<seen.count { seen[i] = 0; block[i] = 0 }
        byAnchor.removeAll()
        tallBy.removeAll(); tallFirst.removeAll(); tallN.removeAll(); liveBlock.removeAll()
        seenCount = 0
    }

    func index(_ x: Float, _ z: Float) -> Int? {
        let i = Int(((x - ox) / NavGrid.cell).rounded(.down)) + NavGrid.n / 2
        let j = Int(((z - oz) / NavGrid.cell).rounded(.down)) + NavGrid.n / 2
        guard i >= 0, j >= 0, i < NavGrid.n, j < NavGrid.n else { return nil }
        return j * NavGrid.n + i
    }

    func center(_ c: Int) -> SIMD2<Float> {
        let i = c % NavGrid.n, j = c / NavGrid.n
        return SIMD2<Float>(ox + (Float(i - NavGrid.n / 2) + 0.5) * NavGrid.cell, oz + (Float(j - NavGrid.n / 2) + 0.5) * NavGrid.cell)
    }

    /// 한 그물 조각의 표본으로 갱신 (그 조각이 전에 막았던 칸은 풀고 새로 막음)
    /// 지금 스캔에 보인 바닥 아닌 것 (0.13.61, 가상 세계에서 저장 공간에 없는 현실 사물 채우기): 칸마다 가장 높은 곳·처음 본 때·본 횟수.
    /// 한 번 굳으면(2번 넘게 2초 넘게 보임) 그 동안 지우지 않음 — 어나더 스페이스처럼 나타났다 사라졌다 하지 않게
    /// 0.13.63: 그물 조각(앵커)마다 마지막으로 온 것만 — 전엔 본 적 있는 높이를 계속 쌓아, 바닥에 앉아 있던 내 다리·무릎(사람 몸이 잠깐
    /// 그물에 잡힘)이 내가 떠난 뒤에도 '사물'로 남아 팸이 내 곁(간식 주던 자리)에 오지 못했음. 지금 그물에 없는 칸은 세기도 처음부터
    private var tallBy: [UUID: [Int32: Float]] = [:]
    private var tallFirst: [Int32: Double] = [:], tallN: [Int32: Int] = [:]
    func updateTall(_ id: UUID, _ cells: [Int32], _ hs: [Float], now: Double) {
        var m: [Int32: Float] = [:]
        for (k, c) in cells.enumerated() {
            m[c] = max(m[c] ?? 0, hs[k])
            if tallFirst[c] == nil { tallFirst[c] = now }
            tallN[c, default: 0] += 1
        }
        tallBy[id] = m
    }
    func removeTall(_ id: UUID) { tallBy[id] = nil }
    /// 굳은 칸 (칸 → 높이): 지금 그물에 있고 4초 넘게·3번 넘게 보인 것
    func tallConfirmed(now: Double) -> [Int32: Float] {
        var u: [Int32: Float] = [:]
        for (_, m) in tallBy { for (c, h) in m { u[c] = max(u[c] ?? 0, h) } }
        for c in Array(tallFirst.keys) where u[c] == nil { tallFirst[c] = nil; tallN[c] = nil }
        var out: [Int32: Float] = [:]
        // 0.13.78: 그물 조각은 다 훑고 나면 더 오지 않음 — 들어서며 한두 번만 온 가구는 '3번' 을 끝내 못 채워, 돌아서거나 물러나
        // 그 조각이 다시 올 때(현실 원을 띄우려 움직일 때)야 생겼음. 지금 그물에 8초 넘게 그대로 있으면 횟수 없이 굳힘
        // (그물에서 빠지면 처음부터 다시 세므로, 떠난 내 다리가 남던 0.13.63 문제는 그대로 막힘)
        for (c, h) in u {
            let age = now - (tallFirst[c] ?? now)
            if ((tallN[c] ?? 0) >= 3 && age >= 4) || age >= 8 { out[c] = h }
        }
        return out
    }
    /// 가상 세계에서 저장 공간에 없는 현실 사물이 있는 칸 (몸 여유 포함) — 길찾기가 피함
    var liveBlock = Set<Int>()

    func update(_ id: UUID, floorCells: [Int32], blockCells: [Int32]) {
        if let old = byAnchor[id] { for c in old where block[Int(c)] > 0 { block[Int(c)] -= 1 } }
        var uniq = Set<Int32>()
        for c in blockCells where uniq.insert(c).inserted { block[Int(c)] = block[Int(c)] &+ 1 }
        byAnchor[id] = Array(uniq)
        for c in floorCells where seen[Int(c)] == 0 { seen[Int(c)] = 1; seenCount += 1 }
    }

    /// 내 몸(앉은 다리 어림 포함) — 길찾기에서 비켜 감. 간식을 따라 기는 걸음은 이것을 보지 않음 (0.13.1)
    var body: [(c: SIMD2<Float>, r: Float)] = []

    func free(_ c: Int, body useBody: Bool = true) -> Bool {
        if open {
            // 0.14.11: 열린 바닥(공간 인식 없음)에서도 바닥에 놓은 물건·다른 팸 둘레(extra)와 내 몸(body)은 비켜 감 — 전엔 원 안이면 다 '빈 칸'이라
            // 길이 다른 팸을 곧장 가로질러, 걷다 그 팸 앞에서 '비켜 기다림'만 했음(시뮬레이션 fetch: 공 3~4m 앞에서 계속 기다림)
            let p = center(c)
            let dx: Float = p.x - ox, dz: Float = p.y - oz
            guard dx * dx + dz * dz < openR * openR else { return false }
        } else {
            guard savedOnly || (seen[c] == 1 && block[c] == 0) else { return false }
        }
        if savedOnly && liveBlock.contains(c) { return false }
        if !extra.isEmpty {
            let p = center(c)
            for e in extra where simd_distance(p, e.c) < e.r { return false }
        }
        if useBody && !body.isEmpty {
            let p = center(c)
            for e in body where simd_distance(p, e.c) < e.r { return false }
        }
        return true
    }

    /// 가상 산책 중: 저장한 공간의 '걸을 수 있는 곳'(가구·경계 밖은 못 감) — 0.13.0
    var mask: WalkNavMask?
    /// 가상 공간이 다 보이는 동안(VR 탐험·산책): 걸을 수 있는 곳은 저장한 공간(mask)만으로 정함 — 지금 스캔(본 칸·막힌 칸)은 안 봄 (0.13.55).
    /// 전엔 지금 스캔과 저장 공간을 둘 다 봐서, 오늘 아직 둘러보지 않은(내가 멀리 있는) 곳은 모두 '못 감'이라 탐험 고양이가 가려는 곳마다
    /// 문·벽 앞에서 나를 기다리며 앉아 있었음(거의 안 움직이고 벽에서 쉬는 것처럼 보인 까닭). 보이는 세계 = 저장한 공간이니 그것만 따름
    var savedOnly = false

    /// 화면 없는 시뮬레이션 (0.14.25 다시 돌리기): 기기에서 남긴 둘레 칸 조각을 그대로 씀 — '.' 바닥 · '#' 막힘 · '_' 안 본 곳.
    /// 조각 밖은 안 본 곳(못 감)이라, 좁은 방·가구 사이를 기기와 같게 흉내 냄. 격자 크기가 다르면 false
    func simPatch(_ v: ReplayCase.Nav) -> Bool {
        guard v.n == NavGrid.n, abs(v.cell - NavGrid.cell) < 1e-4 else { return false }
        open = false
        reset(x: v.ox, z: v.oz)
        for (dj, row) in v.rows.enumerated() {
            for (di, ch) in row.enumerated() where ch != "_" {
                let i = v.i0 + di, j = v.j0 + dj
                guard i >= 0, j >= 0, i < NavGrid.n, j < NavGrid.n else { continue }
                let c = j * NavGrid.n + i
                if seen[c] == 0 { seen[c] = 1; seenCount += 1 }
                if ch == "#" { block[c] = 1 }
            }
        }
        return true
    }

    /// 몸이 지나갈 수 있는 칸 (둘레 한 칸까지 빔)
    func walkable(_ c: Int, body useBody: Bool = true) -> Bool {
        guard free(c, body: useBody) else { return false }
        if let m = mask { let p = center(c); if !m.ok(p.x, p.y) { return false } }
        if open || (savedOnly && mask != nil) { return true }
        let i = c % NavGrid.n, j = c / NavGrid.n
        for dj in -1...1 {
            for di in -1...1 {
                let a = i + di, b = j + dj
                if a < 0 || b < 0 || a >= NavGrid.n || b >= NavGrid.n { continue }
                if block[b * NavGrid.n + a] > 0 { return false }
            }
        }
        return true
    }

    func walkable(_ x: Float, _ z: Float, body useBody: Bool = true) -> Bool {
        guard let c = index(x, z) else { return false }
        return walkable(c, body: useBody)
    }

    /// 가장 가까운 갈 수 있는 칸 (r 칸 안)
    func nearest(_ x: Float, _ z: Float, r: Int = 10) -> Int? {
        guard let c0 = index(x, z) else { return nil }
        if walkable(c0) { return c0 }
        let i0 = c0 % NavGrid.n, j0 = c0 / NavGrid.n
        var best: Int?
        var bd = Int.max
        for dj in -r...r {
            for di in -r...r {
                let a = i0 + di, b = j0 + dj
                if a < 0 || b < 0 || a >= NavGrid.n || b >= NavGrid.n { continue }
                let d = di * di + dj * dj
                if d < bd && walkable(b * NavGrid.n + a) { bd = d; best = b * NavGrid.n + a }
            }
        }
        return best
    }

    /// 0.14.66 이 자리에서 걸어서 닿을 수 있는 칸 모두 (지금의 extra·body 로)
    func flood(from a: SIMD2<Float>) -> Set<Int> {
        guard let s = nearest(a.x, a.y, r: 6) else { return [] }
        var got: Set<Int> = [s], todo = [s]
        while let c = todo.popLast() {
            let i = c % NavGrid.n, j = c / NavGrid.n
            for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let u = i + di, v = j + dj
                if u < 0 || v < 0 || u >= NavGrid.n || v >= NavGrid.n { continue }
                let k = v * NavGrid.n + u
                if !got.contains(k) && walkable(k) { got.insert(k); todo.append(k) }
            }
        }
        return got
    }

    /// 두 점 사이를 곧게 갈 수 있는지
    func clearLine(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
        let d = simd_distance(a, b)
        let steps = max(1, Int(d / (NavGrid.cell * 0.5)))
        for s in 0...steps {
            let p = a + (b - a) * (Float(s) / Float(steps))
            if !walkable(p.x, p.y) { return false }
        }
        return true
    }

    /// 지금 자리 a 에서 b 로 곧게 나설 수 있는지: 전체는 4cm 마다(clearLine), 첫 12cm 는 1cm 마다 — 칸 모서리를 스치는 첫 걸음도 막히므로
    func clearStart(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
        guard clearLine(a, b) else { return false }
        let d = simd_distance(a, b)
        guard d > 1e-4 else { return true }
        for k in 0...12 {
            let p = a + (b - a) * min(1, Float(k) * 0.01 / d)
            if !walkable(p.x, p.y) { return false }
        }
        return true
    }

    /// 길 (세계 x·z 점들). 못 가면 nil
    /// partial (0.14.3): 목표까지 이어진 길이 없으면 목표에 가장 가까이 갈 수 있는 칸까지의 길 (산책 따라가기만 씀). 그 칸이 지금 칸이면 nil
    func path(from a: SIMD2<Float>, to b: SIMD2<Float>, body useBody: Bool = true, partial: Bool = false) -> [SIMD2<Float>]? {
        guard let s = nearest(a.x, a.y, r: 6) else { return nil }
        let gNear = nearest(b.x, b.y, r: 12)
        guard let g = gNear ?? (partial ? index(b.x, b.y) : nil) else { return nil }
        if gNear != nil {
            if s == g { return [center(g)] }
            if clearLine(center(s), center(g)) { return fromHere(a, s, [center(g)]) }
        }
        let N = NavGrid.n
        var cost = [Float](repeating: .infinity, count: N * N)
        var prev = [Int32](repeating: -1, count: N * N)
        var heap: [(f: Float, c: Int)] = []
        func push(_ f: Float, _ c: Int) {
            heap.append((f, c))
            var i = heap.count - 1
            while i > 0 {
                let p = (i - 1) / 2
                if heap[p].f <= heap[i].f { break }
                heap.swapAt(p, i); i = p
            }
        }
        func pop() -> (f: Float, c: Int) {
            let top = heap[0]
            let last = heap.removeLast()
            if !heap.isEmpty {
                heap[0] = last
                var i = 0
                while true {
                    let l = 2 * i + 1, r = l + 1
                    var m = i
                    if l < heap.count && heap[l].f < heap[m].f { m = l }
                    if r < heap.count && heap[r].f < heap[m].f { m = r }
                    if m == i { break }
                    heap.swapAt(m, i); i = m
                }
            }
            return top
        }
        let gi = g % N, gj = g / N
        func hcost(_ c: Int) -> Float {
            let di = Float(abs(c % N - gi)), dj = Float(abs(c / N - gj))
            return max(di, dj) + 0.41 * min(di, dj)
        }
        cost[s] = 0
        push(hcost(s), s)
        var found = false
        var guardN = 0
        var near = s, nearH = hcost(s)
        while !heap.isEmpty && guardN < 30000 {
            guardN += 1
            let (_, c) = pop()
            if c == g { found = true; break }
            if partial { let h = hcost(c); if h < nearH { nearH = h; near = c } }
            let ci = c % N, cj = c / N
            for dj in -1...1 {
                for di in -1...1 where di != 0 || dj != 0 {
                    let a2 = ci + di, b2 = cj + dj
                    if a2 < 0 || b2 < 0 || a2 >= N || b2 >= N { continue }
                    let nc = b2 * N + a2
                    if !walkable(nc, body: useBody) { continue }
                    if di != 0 && dj != 0 && (!walkable(cj * N + a2, body: useBody) || !walkable(b2 * N + ci, body: useBody)) { continue }
                    let step: Float = (di != 0 && dj != 0) ? 1.41 : 1
                    let nv = cost[c] + step
                    if nv < cost[nc] { cost[nc] = nv; prev[nc] = Int32(c); push(nv + hcost(nc), nc) }
                }
            }
        }
        var end = g
        if !found {
            // 목표에 이어진 길이 없음: partial 이면 가장 가까이 간 칸(지금 칸보다 한 칸 넘게 가까울 때만)까지
            guard partial, near != s, nearH < hcost(s) - 1 else { return nil }
            end = near
        }
        var cells: [Int] = [end]
        var c = end
        while c != s, prev[c] >= 0 { c = Int(prev[c]); cells.append(c) }
        cells.reverse()
        // 곧게 갈 수 있는 데까지 건너뛰어 길을 폄
        var pts: [SIMD2<Float>] = []
        var i = 0
        while i < cells.count - 1 {
            var j = cells.count - 1
            while j > i + 1 && !clearLine(center(cells[i]), center(cells[j])) { j -= 1 }
            pts.append(center(cells[j]))
            i = j
        }
        return fromHere(a, s, pts)
    }
    /// 0.14.48 (400 기록: 은비가 장난감 109cm 앞에서 34초 동안 '막힌 걸음' 되풀이): 길은 가장 가까운 빈 칸(s)에서 시작하는데 그 첫 칸을 빼고 돌려줘,
    /// 막힌 칸에 살짝(4mm) 걸쳐 선 팸은 다음 점으로 곧장 가려다 첫 걸음부터 막히고, 다시 찾아도 같은 길이라 끝없이 되풀이했음.
    /// 지금 자리에서 첫 점까지 곧게 못 가면 그 빈 칸을 먼저 디딤
    private func fromHere(_ a: SIMD2<Float>, _ s: Int, _ pts: [SIMD2<Float>]) -> [SIMD2<Float>] {
        guard let f = pts.first, !clearStart(a, f) else { return pts }
        return [center(s)] + pts
    }

    /// p 에 가장 가까운 '둘레 clear 미터가 모두 빈 바닥'인 자리 (물건·강아지를 처음 놓을 곳). 없으면 nil
    func openSpot(near p: SIMD2<Float>, clear: Float, within: Float = 1.6) -> SIMD2<Float>? {
        if open { return p }
        guard let c0 = index(p.x, p.y) else { return nil }
        let N = NavGrid.n
        let rc = Int((clear / NavGrid.cell).rounded(.up)), rs = Int(within / NavGrid.cell)
        let i0 = c0 % N, j0 = c0 / N
        var best: Int?
        var bd = Int.max
        for dj in -rs...rs {
            for di in -rs...rs {
                let d = di * di + dj * dj
                if d >= bd || d > rs * rs { continue }
                let a = i0 + di, b = j0 + dj
                if a < rc || b < rc || a >= N - rc || b >= N - rc { continue }
                var ok = true
                for v in -rc...rc where ok {
                    for u in -rc...rc where u * u + v * v <= rc * rc {
                        if !free((b + v) * N + a + u) { ok = false; break }
                    }
                }
                if ok { bd = d; best = b * N + a }
            }
        }
        guard let best else { return nil }
        return center(best)
    }

    /// 둘레에서 아무 갈 수 있는 자리 (거닐 때)
    func randomSpot(near p: SIMD2<Float>, rMin: Float, rMax: Float) -> SIMD2<Float>? {
        for _ in 0..<24 {
            let a = Float.random(in: 0..<(2 * .pi), using: &Rng.g), r = Float.random(in: rMin...rMax, using: &Rng.g)
            let q = p + SIMD2<Float>(cos(a), sin(a)) * r
            if walkable(q.x, q.y) && walkable(q.x + 0.12, q.y) && walkable(q.x - 0.12, q.y) && walkable(q.x, q.y + 0.12) && walkable(q.x, q.y - 0.12) { return q }
        }
        return nil
    }
}

/// 현실 공간 인식: 머리·손 추적, 바닥·가구 면, 스캔 그물(길찾기·가림·장난감 부딪힘)
@MainActor
final class Room {
    let root = Entity()
    private let ar = ARKitSession()
    private var world: WorldTrackingProvider?
    private var handsP: HandTrackingProvider?
    private var planesP: PlaneDetectionProvider?
    private var sceneP: SceneReconstructionProvider?
    private var ended = false
    private(set) var floorY: Float?
    private(set) var floorFromPlane = false
    private var floorPlanes: [UUID: (y: Float, area: Float)] = [:]
    /// 바닥 면마다 자리·넓이 (0.13.58) — 방마다 바닥 높이가 1~3cm 씩 다를 수 있어, 한 높이(가장 넓은 면)만 쓰면 다른 방·다른 자리의
    /// 팸·물건이 실제 바닥보다 조금 뜨거나 묻혀, 고개를 좌우로 움직일 때 바닥에서 미끄러지듯 따라 움직여 보였음(깊이가 어긋난 시차)
    private var floorRects: [UUID: (c: SIMD3<Float>, ax: SIMD3<Float>, az: SIMD3<Float>, half: SIMD2<Float>, area: Float)] = [:]
    /// 그 자리 바닥 높이: 그 자리를 덮는 바닥 면(가장자리 15cm 여유) 중 가장 넓은 것의 높이, 없으면 전체 바닥 높이
    func floorAt(_ x: Float, _ z: Float) -> Float? {
        guard let fy = floorY else { return nil }
        var best: (y: Float, a: Float)?
        for r in floorRects.values {
            let d = SIMD3<Float>(x, r.c.y, z) - r.c
            guard abs(simd_dot(d, r.ax)) < r.half.x + 0.15, abs(simd_dot(d, r.az)) < r.half.y + 0.15 else { continue }
            if best == nil || r.area > best!.a { best = (r.c.y, r.area) }
        }
        guard let b = best, abs(b.y - fy) < 0.06 else { return fy }
        return b.y
    }
    let nav = NavGrid()
    private(set) var perches: [UUID: Perch] = [:]
    /// 탐험 온실의 가상 선반 (0.13.40) — perches 에 함께 넣고 탐험이 끝나면 뺌
    private var shelfIds: [UUID] = []
    func setShelves(_ list: [Perch]) {
        while shelfIds.count < list.count { shelfIds.append(UUID()) }
        for (i, id) in shelfIds.enumerated() { perches[id] = i < list.count ? list[i] : nil }
    }
    private(set) var windows: [UUID: SIMD3<Float>] = [:]
    private(set) var doors: [UUID: SIMD3<Float>] = [:]
    var hands = [HandState(), HandState()]
    private var meshCache: [UUID: MeshAnchor] = [:]
    private var vertCache: [UUID: [SIMD3<Float>]] = [:]
    /// 그물 조각이 새로 올 때마다 (산책 공간 스캔 중에 씀 — 0.13.0)
    var onMesh: (@MainActor (MeshAnchor) -> Void)?
    /// 지금까지 받은 그물 조각 모두 (세계 좌표 삼각형으로 복사 — 벽 맞추기·스캔 시작에 씀)
    func meshCopies() -> [MeshCopy] { meshCache.values.map { MeshCopy($0) } }
    /// p 둘레 r 안에 원점이 있는 그물 조각만 (문 검사 — 매번 모두 복사하지 않게)
    func meshCopies(near p: SIMD3<Float>, r: Float) -> [MeshCopy] {
        meshCache.values.filter { a in
            let o = a.originFromAnchorTransform.columns.3
            return simd_distance(SIMD2<Float>(o.x, o.z), SIMD2<Float>(p.x, p.z)) < r
        }.map { MeshCopy($0) }
    }
    var meshAnchors: [MeshAnchor] { Array(meshCache.values) }
    /// p 둘레 r 안의 그물 꼭짓점 (세계 좌표) — 닫힌 문 알아보기에 씀
    func meshPoints(near p: SIMD3<Float>, r: Float) -> [SIMD3<Float>] {
        var out: [SIMD3<Float>] = []
        for (id, a) in meshCache {
            let o = simd_make_float3(a.originFromAnchorTransform.columns.3)
            guard simd_distance(SIMD2<Float>(o.x, o.z), SIMD2<Float>(p.x, p.z)) < r + 6 else { continue }
            let vs: [SIMD3<Float>]
            if let c = vertCache[id] { vs = c } else {
                let g = a.geometry.vertices, m = a.originFromAnchorTransform
                let b = g.buffer.contents()
                var l: [SIMD3<Float>] = []
                l.reserveCapacity(g.count)
                for i in 0..<g.count {
                    let q = g.offset + g.stride * i
                    let v = SIMD3<Float>(b.loadUnaligned(fromByteOffset: q, as: Float.self), b.loadUnaligned(fromByteOffset: q + 4, as: Float.self), b.loadUnaligned(fromByteOffset: q + 8, as: Float.self))
                    l.append(simd_make_float3(m * SIMD4<Float>(v, 1)))
                }
                vertCache[id] = l
                vs = l
            }
            for v in vs where simd_distance(v, p) < r { out.append(v) }
        }
        return out
    }
    private var occluders: [UUID: ModelEntity] = [:]
    private var colliders: [UUID: Entity] = [:]
    private var meshAt: [UUID: Double] = [:], shapeAt: [UUID: Double] = [:]
    /// 그물 조각마다 마지막으로 새로 온 때 (산책 문 닫힘 판단: 문이 열린 뒤 새로 온 그물만 닫힘 증거로 — 늦게 오는 예전 문짝 그물로 다시 닫지 않게)
    private(set) var meshUpdated: [UUID: Double] = [:]
    private let floorSlab = Entity()
    var occlusion = true { didSet { for e in occluders.values { e.isEnabled = occlusion } } }
    var onAnchor: ((WorldAnchor, Bool) -> Void)?
    private(set) var handsOK = false, sensingOK = false
    private(set) var startAt: Double = 0

    /// 시작. 반환: 알릴 말 (없으면 nil)
    func start() async -> String? {
        startAt = CACurrentMediaTime()
        var note: String?
        var want: [ARKitSession.AuthorizationType] = [.worldSensing]
        if HandTrackingProvider.isSupported { want.append(.handTracking) }
        let auth = await ar.requestAuthorization(for: want)
        sensingOK = auth[.worldSensing] == .allowed
        handsOK = HandTrackingProvider.isSupported && auth[.handTracking] == .allowed
        var providers: [any DataProvider] = []
        if WorldTrackingProvider.isSupported {
            let w = WorldTrackingProvider()
            world = w; providers.append(w)
        }
        if handsOK {
            let h = HandTrackingProvider()
            handsP = h; providers.append(h)
        } else { note = "손 추적을 허락하면 쓰다듬고 안아 줄 수 있어요." }
        if sensingOK && PlaneDetectionProvider.isSupported {
            let p = PlaneDetectionProvider(alignments: [.horizontal, .vertical])
            planesP = p; providers.append(p)
        }
        if sensingOK && SceneReconstructionProvider.isSupported {
            let s = SceneReconstructionProvider(modes: [.classification])     // 면 분류(벽·바닥·문…) — 가상 산책 벽 맞추기·공간 스캔에 필요 (0.13.4)
            sceneP = s; providers.append(s)
        } else {
            nav.open = true
            note = "주변 공간 인식을 허락하면 가구를 피해 다니고 소파에도 올라가요."
        }
        guard !providers.isEmpty else { nav.open = true; return "이 기기에서는 공간 인식을 쓸 수 없어요." }
        do { try await ar.run(providers) } catch { nav.open = true; return "공간 인식을 시작하지 못했어요." }
        startAt = CACurrentMediaTime()          // 허락 창에서 기다린 시간은 빼고 셈
        if let w = world { Task { await self.watchWorld(w) } }
        if let p = planesP { Task { await self.watchPlanes(p) } }
        if let s = sceneP { Task { await self.watchScene(s) } }
        floorSlab.components.set(CollisionComponent(shapes: [.generateBox(size: SIMD3<Float>(14, 0.2, 14))], isStatic: true))
        floorSlab.components.set(PhysicsBodyComponent(mode: .static))
        floorSlab.isEnabled = false
        root.addChild(floorSlab)
        return note
    }

    func stop() {
        ended = true
        ar.stop()
    }

    /// 화면 없는 시뮬레이션 (0.14.11): 공간 인식 없이 바닥 높이만 정함 — 가구 스캔이 없으니 바닥 전체가 다닐 수 있는 곳
    func simFloor(_ y: Float) {
        nav.open = true
        nav.openR = 6
        floorSlab.components.set(CollisionComponent(shapes: [.generateBox(size: SIMD3<Float>(14, 0.2, 14))], isStatic: true))
        floorSlab.components.set(PhysicsBodyComponent(mode: .static))
        root.addChild(floorSlab)
        setFloor(y, plane: true)
    }

    /// 머리(기기) 자리·방향
    func head() -> simd_float4x4? {
        guard let w = world, w.state == .running, let d = w.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), d.isTracked else { return nil }
        return d.originFromAnchorTransform
    }

    // MARK: 집 자리 (방에 고정)
    func addAnchor(_ t: simd_float4x4) async -> UUID? { await addAnchorWhy(t).id }
    /// 0.14.27: 고정점을 못 만들었을 때 그 까닭 글도 (이상 동작 기록 '물건 자리' — 형선님 5번 '새로 놓거나 옮긴 물건이 켤 때마다 움직임')
    func addAnchorWhy(_ t: simd_float4x4) async -> (id: UUID?, why: String?) {
        guard let w = world else { return (nil, "공간 추적이 없음") }
        guard w.state == .running else { return (nil, "공간 추적이 아직 안 돎(\(String(describing: w.state)))") }
        let a = WorldAnchor(originFromAnchorTransform: t)
        do { try await w.addAnchor(a) } catch { return (nil, String(describing: error)) }
        return (a.id, nil)
    }

    /// 기기에 저장돼 있는 이 앱의 공간 고정점 id 들 (앱을 다시 켜도 남음). 못 읽으면 nil
    func savedAnchorIds() async -> Set<UUID>? {
        guard let w = world else { return nil }
        guard let all = try? await w.allAnchors else { return nil }
        return Set(all.map { $0.id })
    }

    func removeAnchor(_ id: UUID) async {
        guard let w = world else { return }
        try? await w.removeAnchor(forID: id)
    }

    private func watchWorld(_ w: WorldTrackingProvider) async {
        for await u in w.anchorUpdates {
            if ended { break }
            var removed = false
            if case .removed = u.event { removed = true }
            onAnchor?(u.anchor, removed)
        }
    }

    // MARK: 면 (바닥·앉는 면·창·문)
    private func watchPlanes(_ p: PlaneDetectionProvider) async {
        for await u in p.anchorUpdates {
            if ended { break }
            let a = u.anchor
            var removed = false
            if case .removed = u.event { removed = true }
            let m = a.originFromAnchorTransform
            let ext = a.geometry.extent
            let em = m * ext.anchorFromExtentTransform
            let c = simd_make_float3(em.columns.3)
            if removed {
                floorPlanes[a.id] = nil; floorRects[a.id] = nil; perches[a.id] = nil; windows[a.id] = nil; doors[a.id] = nil
                continue
            }
            if a.alignment == .horizontal {
                if a.classification == .floor {
                    floorPlanes[a.id] = (c.y, ext.width * ext.height)
                    var ax = simd_make_float3(em.columns.0), az = simd_make_float3(em.columns.1)
                    ax.y = 0; az.y = 0
                    if simd_length(ax) > 0.1 && simd_length(az) > 0.1 {
                        floorRects[a.id] = (c, simd_normalize(ax), simd_normalize(az), SIMD2<Float>(ext.width / 2, ext.height / 2), ext.width * ext.height)
                    }
                    refreshFloor()
                } else if let fy = floorY {
                    let h = c.y - fy
                    // 0.13.55: 높은 면도 오를 곳으로 — 앉는 면(0.2~0.6m)뿐 아니라 탁자·선반·창턱 등 수평 면 1.4m 까지 (고양이용 — 강아지는
                    // 뛸 수 있는 높이(jumpUpMax)에서 걸러짐). 전엔 0.52m 아래만이라 고양이도 소파·낮은 탁자밖에 오를 곳이 없었음
                    let seat = a.classification == .seat || a.classification == .table
                    let highOK = h >= 0.52 && h < 1.4 && ext.width > 0.3 && ext.height > 0.3 && a.classification != .ceiling
                    if (seat && h > 0.2 && h < 0.6 && ext.width > 0.4 && ext.height > 0.4) || highOK {
                        var ax = simd_make_float3(em.columns.0), az = simd_make_float3(em.columns.1)
                        ax.y = 0; az.y = 0
                        if simd_length(ax) > 0.1 && simd_length(az) > 0.1 {
                            perches[a.id] = Perch(center: c, ax: simd_normalize(ax), az: simd_normalize(az), half: SIMD2<Float>(ext.width / 2, ext.height / 2))
                        }
                    } else { perches[a.id] = nil }
                }
            } else if let fy = floorY {
                if a.classification == .window { windows[a.id] = SIMD3<Float>(c.x, fy, c.z) }
                if a.classification == .door { doors[a.id] = SIMD3<Float>(c.x, fy, c.z) }
            }
        }
    }

    private func refreshFloor() {
        // 가장 넓은 바닥 면의 높이
        guard let best = floorPlanes.values.max(by: { $0.area < $1.area }) else { return }
        setFloor(best.y, plane: true)
    }

    private func setFloor(_ y: Float, plane: Bool) {
        if let f = floorY, abs(f - y) < 0.02, floorFromPlane || !plane { return }
        floorY = y
        floorFromPlane = plane
        floorSlab.position = SIMD3<Float>(nav.ox, y - 0.115, nav.oz)     // 0.13.58: 1.5cm 낮춤 — 장난감은 실제 바닥 그물 위에 놓이게 (이 판은 그물이 없는 곳의 받침)
        floorSlab.isEnabled = true
        let cx = nav.ox, cz = nav.oz
        nav.reset(x: cx, z: cz)
        epoch += 1
        // 모든 조각을 다시 계산 — 차례로, 화면 밖 줄에서 (0.9: 여기서 전부를 한 번에 계산해 몇 초씩 멈췄음)
        for id in meshCache.keys { enqueue(id) }
    }

    // MARK: 그물 → 길찾기 칸 (계산은 메인 밖에서 차례로)
    private var rasterQ: [UUID] = []
    private var rasterBusy = 0
    private var epoch = 0
    private var occAt: [UUID: Double] = [:]
    private var occLater: Set<UUID> = []

    private func enqueue(_ id: UUID) {
        if !rasterQ.contains(id) { rasterQ.append(id) }
        pump()
    }

    private func pump() {
        while rasterBusy < 2, !rasterQ.isEmpty {
            let id = rasterQ.removeFirst()
            guard let a = meshCache[id], let fy = floorY else { continue }
            let job = RasterJob(a, fy: fy, ox: nav.ox, oz: nav.oz, epoch: epoch)
            rasterBusy += 1
            Task.detached(priority: .utility) {
                let r = job.run()
                await self.finish(id, r, job.epoch)
            }
        }
    }

    private func finish(_ id: UUID, _ r: RasterOut, _ ep: Int) {
        rasterBusy -= 1
        defer { pump() }
        guard !ended else { return }
        if ep != epoch { enqueue(id); return }
        nav.update(id, floorCells: r.floor, blockCells: r.block)
        nav.updateTall(id, r.tall, r.tallH, now: CACurrentMediaTime())
        // 가림 그물은 1.5초에 한 번만 새로 (그물 만들기는 메인에서 해야 함) — 처음 스캔된 조각은 바로
        let now = CACurrentMediaTime()
        guard occluders[id] == nil || now - (occAt[id] ?? 0) > 1.5 else {
            // 건너뛴 마지막 모양이 묵지 않게 잠시 뒤 한 번 더 (0.10.3 까지는 3초 안에 온 마지막 모양을 버려 옛 가림이 남았음)
            if !occLater.contains(id) {
                occLater.insert(id)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_700_000_000)
                    self.occLater.remove(id)
                    if !self.ended { self.enqueue(id) }
                }
            }
            return
        }
        occAt[id] = now
        guard r.occIdx.count >= 3 else { occluders[id]?.isEnabled = false; return }
        var d = MeshDescriptor(name: "occ")
        d.positions = MeshBuffers.Positions(r.occPos)
        d.primitives = .triangles(r.occIdx)
        guard let mesh = try? MeshResource.generate(from: [d]) else { return }
        if let e = occluders[id] {
            e.model?.mesh = mesh
            e.isEnabled = occlusion
        } else {
            let e = ModelEntity(mesh: mesh, materials: [OcclusionMaterial()])
            e.isEnabled = occlusion
            occluders[id] = e
            root.addChild(e)
        }
    }

    // MARK: 스캔 그물
    private func watchScene(_ s: SceneReconstructionProvider) async {
        for await u in s.anchorUpdates {
            if ended { break }
            let a = u.anchor
            if case .removed = u.event {
                // 멀어져서 지워진 조각은 그대로 둠 (길·가림이 비지 않게) — 어나더 스페이스 교훈
                continue
            }
            meshCache[a.id] = a
            vertCache[a.id] = nil
            onMesh?(a)
            let now = CACurrentMediaTime()
            meshUpdated[a.id] = now
            if now - (meshAt[a.id] ?? 0) > 1.2 {
                meshAt[a.id] = now
                enqueue(a.id)
            }
            if now - (shapeAt[a.id] ?? 0) > 2.5 {
                shapeAt[a.id] = now
                let id = a.id, t = a.originFromAnchorTransform
                Task {
                    guard let shape = try? await ShapeResource.generateStaticMesh(from: a) else { return }
                    let e = self.colliders[id] ?? Entity()
                    e.transform = Transform(matrix: t)
                    e.components.set(CollisionComponent(shapes: [shape], isStatic: true))
                    e.components.set(PhysicsBodyComponent(mode: .static))
                    if self.colliders[id] == nil { self.colliders[id] = e; self.root.addChild(e) }
                }
            }
        }
    }

    // MARK: 매 화면
    func tick(now: Double, dt: Float) {
        // 바닥을 아직 모르면: 3초 뒤 눈높이 - 1.5m 로 어림 (0 으로 두면 높이 판정이 틀어짐)
        if let h = head() {
            let p = simd_make_float3(h.columns.3)
            if nav.ox == 0 && nav.oz == 0 { nav.reset(x: p.x, z: p.z) }
            if floorY == nil && (now - startAt > 3 || !sensingOK) { setFloor(p.y - 1.5, plane: false) }
        } else if floorY == nil && now - startAt > 4 {
            setFloor(0, plane: false)
        }
        guard let hp = handsP, hp.state == .running else { return }
        let la = hp.handAnchors(at: now + 0.02)
        update(0, la.leftHand, now, dt)
        update(1, la.rightHand, now, dt)
    }

    private func update(_ i: Int, _ a: HandAnchor?, _ now: Double, _ dt: Float) {
        guard let a, a.isTracked, let sk = a.handSkeleton else {
            if now - hands[i].lastT > 0.3 { hands[i].seen = false; hands[i].pinch = false; hands[i].fist = false; hands[i].pointing = false }
            return
        }
        let m = a.originFromAnchorTransform
        func p(_ j: HandSkeleton.JointName) -> SIMD3<Float> { simd_make_float3((m * sk.joint(j).anchorFromJointTransform).columns.3) }
        var h = hands[i]
        let wrist = p(.wrist), ik = p(.indexFingerKnuckle), lk = p(.littleFingerKnuckle), mk = p(.middleFingerKnuckle)
        let palm: SIMD3<Float> = (wrist + mk) * 0.5 + (mk - wrist) * 0.15
        var n = simd_cross(ik - wrist, lk - wrist)
        if simd_length(n) > 1e-6 { n = simd_normalize(n) }
        if a.chirality == .left { n = -n }
        if h.seen && dt > 0 {
            let v: SIMD3<Float> = (palm - h.palm) / dt
            h.vel += (v - h.vel) * min(1, dt * 12)
        } else { h.vel = .zero }
        h.right = a.chirality == .right
        h.wrist = wrist; h.palm = palm; h.palmN = n
        h.index = p(.indexFingerTip); h.thumb = p(.thumbTip); h.middle = p(.middleFingerTip)
        let fd = mk - wrist
        if simd_length(fd) > 1e-4 { h.fingers = simd_normalize(fd) }
        let pd = simd_distance(h.index, h.thumb)
        if pd < 0.02 { h.pinch = true } else if pd > 0.04 { h.pinch = false }
        let curl: Float = (simd_distance(h.index, palm) + simd_distance(h.middle, palm) + simd_distance(p(.ringFingerTip), palm) + simd_distance(p(.littleFingerTip), palm)) / 4
        if curl < 0.055 { h.fist = true } else if curl > 0.075 { h.fist = false }
        let ib = p(.indexFingerIntermediateBase)
        let seg1 = ib - ik, seg2 = h.index - ib
        let straight = simd_length(seg1) > 1e-4 && simd_length(seg2) > 1e-4 && simd_dot(simd_normalize(seg1), simd_normalize(seg2)) > 0.8
        let others = [h.middle, p(.ringFingerTip), p(.littleFingerTip)].map { simd_distance($0, palm) }.max() ?? 1
        let ext = simd_distance(h.index, palm)
        h.pointing = h.pointing ? (straight && ext > 0.075 && others < 0.08 && pd > 0.03) : (straight && ext > 0.085 && others < 0.07 && pd > 0.035)
        if simd_length(h.index - ik) > 1e-4 { h.pointDir = simd_normalize(h.index - ik) }
        h.seen = true
        h.lastT = now
        hands[i] = h
    }
}

/// 그물 조각 하나를 길찾기 칸·가림 그물로 바꾸는 일 (메인에서 그물 값만 복사해 두고 계산은 밖에서)
struct RasterOut: Sendable {
    var floor: [Int32] = [], block: [Int32] = []
    var tall: [Int32] = [], tallH: [Float] = []           // 바닥 아닌 그물이 있는 칸과 그 칸의 가장 높은 곳 (바닥 위 6cm~2m) — 0.13.61
    var occPos: [SIMD3<Float>] = [], occIdx: [UInt32] = []
}

struct RasterJob: Sendable {
    let pos: [SIMD3<Float>], nrm: [SIMD3<Float>], idx: [UInt32]
    let fy: Float, ox: Float, oz: Float, epoch: Int

    @MainActor init(_ a: MeshAnchor, fy: Float, ox: Float, oz: Float, epoch: Int) {
        let g = a.geometry
        let vs = g.vertices, ns = g.normals, fs = g.faces
        let m = a.originFromAnchorTransform
        let rot = simd_float3x3(simd_make_float3(m.columns.0), simd_make_float3(m.columns.1), simd_make_float3(m.columns.2))
        let tr = simd_make_float3(m.columns.3)
        let vp = vs.buffer.contents().advanced(by: vs.offset)
        let np = ns.buffer.contents().advanced(by: ns.offset)
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = []
        p.reserveCapacity(vs.count); n.reserveCapacity(vs.count)
        for i in 0..<vs.count {
            let o = i * vs.stride
            p.append(rot * SIMD3<Float>(vp.loadUnaligned(fromByteOffset: o, as: Float.self), vp.loadUnaligned(fromByteOffset: o + 4, as: Float.self), vp.loadUnaligned(fromByteOffset: o + 8, as: Float.self)) + tr)
            if i < ns.count {
                let q = i * ns.stride
                n.append(rot * SIMD3<Float>(np.loadUnaligned(fromByteOffset: q, as: Float.self), np.loadUnaligned(fromByteOffset: q + 4, as: Float.self), np.loadUnaligned(fromByteOffset: q + 8, as: Float.self)))
            } else { n.append(SIMD3<Float>(0, 1, 0)) }
        }
        let fp = fs.buffer.contents()
        let bpi = fs.bytesPerIndex
        let nidx = fs.count * 3
        var ix: [UInt32] = []
        ix.reserveCapacity(nidx)
        for t in 0..<nidx {
            ix.append(bpi == 2 ? UInt32(fp.loadUnaligned(fromByteOffset: t * 2, as: UInt16.self)) : fp.loadUnaligned(fromByteOffset: t * 4, as: UInt32.self))
        }
        pos = p; nrm = n; idx = ix
        self.fy = fy; self.ox = ox; self.oz = oz; self.epoch = epoch
    }

    private func cellOf(_ x: Float, _ z: Float) -> Int? {
        let i = Int(((x - ox) / NavGrid.cell).rounded(.down)) + NavGrid.n / 2
        let j = Int(((z - oz) / NavGrid.cell).rounded(.down)) + NavGrid.n / 2
        guard i >= 0, j >= 0, i < NavGrid.n, j < NavGrid.n else { return nil }
        return j * NavGrid.n + i
    }

    func run() -> RasterOut {
        var out = RasterOut()
        var tallD: [Int32: Float] = [:]
        var t = 0
        while t + 2 < idx.count {
            let i0 = Int(idx[t]), i1 = Int(idx[t + 1]), i2 = Int(idx[t + 2])
            t += 3
            guard i0 < pos.count, i1 < pos.count, i2 < pos.count else { continue }
            let a0 = pos[i0], a1 = pos[i1], a2 = pos[i2]
            var fn = simd_cross(a1 - a0, a2 - a0)
            let fl = simd_length(fn)
            if fl < 1e-9 { continue }
            fn /= fl
            let hmid: Float = (a0.y + a1.y + a2.y) / 3 - fy
            let isFloor = abs(hmid) < 0.07 && fn.y > 0.8
            if !isFloor { out.occIdx.append(UInt32(i0)); out.occIdx.append(UInt32(i1)); out.occIdx.append(UInt32(i2)) }
            // 삼각형 안을 6cm 간격으로 찍어 칸에 담음
            let edge = max(simd_distance(a0, a1), simd_distance(a1, a2), simd_distance(a2, a0))
            let n = min(8, max(1, Int(edge / 0.06)))
            for i in 0...n {
                for j in 0...(n - i) {
                    let u = Float(i) / Float(n), v = Float(j) / Float(n)
                    let p: SIMD3<Float> = a0 + (a1 - a0) * u + (a2 - a0) * v
                    guard let c = cellOf(p.x, p.z) else { continue }
                    let h = p.y - fy
                    if isFloor { out.floor.append(Int32(c)) }
                    else if h > 0.06 && h < 0.40 { out.block.append(Int32(c)) }
                    // 0.13.62: 가구 '윗면'(누운 면)만, 바닥 위 10cm~1.3m — 벽·문짝·커튼 같은 세운 면과 천장·매단 것은 사물 높이로 치지 않음
                    // (0.13.61 은 세운 면까지 2m 높이로 쳐 벽마다·문 자리까지 하늘 높이 나무 기둥이 빽빽이 섰음)
                    if !isFloor && abs(fn.y) > 0.7 && h > 0.1 && h < 1.3 { tallD[Int32(c)] = max(tallD[Int32(c)] ?? 0, h) }
                }
            }
        }
        for (c, h) in tallD { out.tall.append(c); out.tallH.append(h) }
        // 가림: 현실 가구 뒤의 개·물건을 가림. 바닥은 뺌.
        // 위를 향한 면(소파 앉는 면 등, 강아지가 딛는 곳)만 2.5cm 물려 발·털이 잘리지 않게 하고, 옆·아래를 향한 면은 0.8cm 만 물림
        // (0.10.3 까지: 모든 면을 2.5cm 물려 가구 둘레 2.5cm 띠로 뒤의 것이 비쳐 보였음)
        if out.occIdx.count >= 3 {
            var op = pos
            for i in 0..<op.count { op[i] -= nrm[i] * (nrm[i].y > 0.7 ? 0.025 : 0.008) }
            out.occPos = op
        }
        return out
    }
}
