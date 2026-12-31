import Foundation
import simd

/// 방에 놓인 물건 하나 (세계 바닥 좌표): 정의서 + 놓인 자리(가운데 x z) + 물건 x·z 축(수평) + 바닥 높이
struct Placed: Sendable {
    var spec: ItemSpec
    var o: SIMD2<Float>
    var ax: SIMD2<Float>
    var az: SIMD2<Float>
    var y: Float
    init(_ spec: ItemSpec, at o: SIMD2<Float>, yaw: Float = 0, y: Float = 0) {
        self.spec = spec; self.o = o; self.y = y
        // 물건 +z 가 yaw 방향 (세계 x = sin, z = cos)
        az = SIMD2<Float>(sin(yaw), cos(yaw)); ax = SIMD2<Float>(cos(yaw), -sin(yaw))
    }
    init(_ spec: ItemSpec, o: SIMD2<Float>, ax: SIMD2<Float>, az: SIMD2<Float>, y: Float) {
        self.spec = spec; self.o = o; self.ax = ax; self.az = az; self.y = y
    }
    func local(_ w: SIMD2<Float>) -> SIMD2<Float> { SIMD2<Float>(simd_dot(w - o, ax), simd_dot(w - o, az)) }
    func world(_ l: SIMD2<Float>) -> SIMD2<Float> { o + ax * l.x + az * l.y }
    func worldDir(_ l: SIMD2<Float>) -> SIMD2<Float> { ax * l.x + az * l.y }
}

/// 몸과 물건의 맞물림 — 공통 규칙 (0.13.90). 앱(Dog·PlaySession)과 자동 검사가 같은 함수를 씀
enum Fit {
    /// 몸 자세
    struct Pose {
        var at: SIMD2<Float>
        var yaw: Float
        var footY: Float
        var lying = false
    }

    /// 몸(엉덩이 ~ 가슴 또는 코, 반폭)이 물건 조각들에 들어간 깊이의 합과 밀어낼 쪽.
    /// · 위아래: 몸(발 + 5mm ~ 키)과 높이가 겹치는 조각만 — 발 높이 5mm 아래 조각(딛고 선 면)은 넘어감 (0.13.96: 4cm 였음)
    /// · 앞 끝: 조각 꼭대기가 키의 3/4 보다 낮으면 머리가 위로 넘어가 가슴까지만, 높으면 코끝까지
    /// · 밀어낼 쪽: 몸 가운데가 있는 쪽 (얇은 벽에서 끝점마다 반대로 밀려 벽을 넘거나 갇히지 않게)
    /// · 뒤 끝: 조각 꼭대기가 엉덩이 높이(키의 60%)보다 낮으면 엉덩이가 위로 넘어가 뒷발까지만 (계단 윗칸 앞에 선 몸)
    /// · 몸 끝은 잰 길이 그대로 (끝 원의 반지름만큼 안쪽에서 시작)
    /// noseCap: 코 대신 가슴까지만 (길찾기 검사 — 앞은 걸음 판정이 봄)
    /// headDown: 고개를 숙여 입을 바닥에 댄 몸 — 앞 끝은 입 (코끝이 앞으로 나가지 않음)
    /// step: 발밑에서 이만큼 높이까지의 조각은 디딘 면으로 봄 (걸을 땐 5mm — 올라선 판·발판, 공중에선 2cm — 발을 접음).
    /// 0.13.96: 걸을 때 4cm → 5mm. 높이 4.5cm 그릇이 4cm 넘기와 5mm 차이뿐이라, 스캔 바닥이 자리마다 1~3cm 다른 곳에서 팸 발이 그릇 놓인 바닥보다
    /// 5mm 만 높아도 그릇이 통째로 '넘는 것'이 되어 몸이 그릇을 뚫고 지나갔음. 실제 팸은 그릇을 넘어 다니지 않음 — 올라서는 면(발판·바퀴 받침)은
    /// 발 높이가 그 면까지 오르므로(supportY) 그대로 디딤
    /// 머리·엉덩이 높이는 자세대로 (0.13.93): 서 있으면 턱이 키의 75%·엉덩이 60%, 누우면 턱이 누운 키의 30%·엉덩이 35% —
    /// 0.13.92 까지는 누워도 선 자세 높이로 봐, 낮은 계단 칸에 누운 코카의 머리가 칸 옆면에 묻혀도 겹침으로 세지 않았음
    static func overlap(_ b: PetBody, _ p: Pose, _ items: [Placed], noseCap: Bool = false, headDown: Bool = false, step: Float = 0.005) -> (pen: Float, push: SIMD2<Float>) {
        let f = SIMD2<Float>(sin(p.yaw), cos(p.yaw))
        let wid = p.lying ? b.lyingHalfW : b.halfW
        let top = p.footY + (p.lying ? b.lyingHeight : b.height)
        var pen: Float = 0, push = SIMD2<Float>(0, 0)
        for it in items {
            if simd_distance(it.o, p.at) > 1.6 { continue }
            for k in it.spec.blocks {
                let y0 = it.y + k.y0, y1 = it.y + k.y1
                if y1 <= p.footY + step || y0 >= top { continue }
                let chin = p.lying ? 0.3 * b.lyingHeight : 0.75 * b.height
                let hip = p.lying ? 0.35 * b.lyingHeight : 0.6 * b.height
                let front = (y1 < p.footY + chin || noseCap) ? b.chest : (headDown ? b.mouth : b.nose)
                // 0.14.0: 낮은 물건(엉덩이 아래)에 닿는 뒤 끝은 뒷발 (전엔 몸 가운데에서 0.10 — 실제 뒷발끝은 0.124 라 뒷다리가
                // 바구니·계단·그릇 속으로 2~4cm 들어가도 겹침으로 보지 않았음: 코카(크기 1.55)는 4cm 넘게)
                let back = y1 < p.footY + hip ? b.hindPaw : b.rear
                let r0 = max(0, back - wid), r1 = max(0, front - wid)
                let lc = it.local(p.at) - k.c
                var best: Float = 0, bdir = SIMD2<Float>(0, 0)
                for s in 0..<5 {
                    let w = p.at - f * r0 + f * ((r0 + r1) * Float(s) / 4)
                    let l = it.local(w) - k.c
                    var pp: Float = 0, dl = SIMD2<Float>(0, 0)
                    if k.round {
                        let d = simd_length(l), need = k.h.x + wid
                        if d < need { pp = need - d; dl = d > 1e-4 ? l / d : (simd_length(lc) > 1e-4 ? simd_normalize(lc) : SIMD2<Float>(1, 0)) }
                    } else {
                        let ox = k.h.x + wid - abs(l.x), oz = k.h.y + wid - abs(l.y)
                        if ox > 0 && oz > 0 {
                            let cx = k.h.x + wid - abs(lc.x), cz = k.h.y + wid - abs(lc.y)
                            let useX = (cx > 0 && cz > 0) ? cx < cz : ox < oz
                            if useX { pp = ox; dl = SIMD2<Float>(lc.x < 0 ? -1 : 1, 0) } else { pp = oz; dl = SIMD2<Float>(0, lc.y < 0 ? -1 : 1) }
                        }
                    }
                    if pp > best { best = pp; bdir = it.worldDir(dl) }
                }
                pen += best
                push += bdir * best
            }
        }
        return (pen, push)
    }

    /// 0.14.33 (형선님 12/21 3번 '발이나 몸의 일부가 안으로 파묻혀'): 한 점(발바닥·발목 둘레 반지름 r)이 물건 조각 속으로 들어간 깊이 (가장 깊은 것).
    /// 조각 꼭대기 위에 선 발(올라선 면)은 0 — 몸 상자(overlap)는 다리를 몸 아래 가슴~엉덩이 사이로만 봐, 앞으로 뻗은 앞발·뒤로 뺀 뒷발은 재지 않았음
    static func pointPen(_ p: SIMD3<Float>, r: Float, _ items: [Placed]) -> Float {
        var best: Float = 0
        for it in items {
            let l2 = it.local(SIMD2<Float>(p.x, p.z))
            for k in it.spec.blocks {
                let y0 = it.y + k.y0, y1 = it.y + k.y1
                guard p.y - r * 0.5 < y1 - 0.004, p.y + r > y0 else { continue }
                let l = l2 - k.c
                var d: Float
                if k.round { d = k.h.x + r - simd_length(l) }
                else { d = min(k.h.x + r - abs(l.x), k.h.y + r - abs(l.y)) }
                // 위에서 눌린 깊이(조각 꼭대기 − 발 밑)와 옆으로 들어간 깊이 중 작은 쪽 — 그만큼 옮기면 빠져나옴
                d = min(d, y1 - (p.y - r * 0.5))
                best = max(best, d)
            }
        }
        return best
    }

    /// 물건 가운데에서 d(세계 방향) 쪽 바깥 가장자리까지 거리 (모든 조각 중 가장 먼 곳)
    static func edge(_ it: Placed, _ d: SIMD2<Float>) -> Float {
        let dl = simd_normalize(SIMD2<Float>(simd_dot(d, it.ax), simd_dot(d, it.az)))
        var far: Float = 0
        var blocks = it.spec.blocks.filter { $0.y0 < 0.1 }
        // 입구가 있는 물건(하우스·터널)은 바깥 둘레 전체 — 입구 쪽으로 반직선이 빈 입구를 지나 가장자리를 0 으로 재지 않게
        if !it.spec.doors.isEmpty, !blocks.isEmpty {
            var lo = SIMD2<Float>(9, 9), hi = SIMD2<Float>(-9, -9)
            for k in blocks { lo = simd_min(lo, k.c - k.h); hi = simd_max(hi, k.c + k.h) }
            blocks = [Block(c: (lo + hi) / 2, h: (hi - lo) / 2, y0: 0, y1: 1)]
        }
        for k in blocks {
            // 반직선 c→dl 이 조각을 벗어나는 거리
            if k.round {
                let oc = -k.c, bq = simd_dot(oc, dl), cq = simd_dot(oc, oc) - k.h.x * k.h.x
                let disc = bq * bq - cq
                if disc >= 0 { far = max(far, -bq + disc.squareRoot()) }
            } else {
                var tmin: Float = -1e9, tmax: Float = 1e9
                for a in 0..<2 {
                    let o = -k.c[a], dd = dl[a]
                    if abs(dd) < 1e-6 { if abs(o) > k.h[a] { tmin = 1; tmax = 0 }; continue }
                    let t1 = (-k.h[a] - o) / dd, t2 = (k.h[a] - o) / dd
                    tmin = max(tmin, min(t1, t2)); tmax = min(tmax, max(t1, t2))
                }
                if tmax >= max(0, tmin) { far = max(far, tmax) }
            }
        }
        return far
    }

    /// 물건 곁에 다가가 설 자리 (공통 단계 '곁에 서기'): 지금 쪽에서 가까운 차례로 둘레 16 방향 — 물건을 바라보고 선 몸이
    /// 다른 물건(이 물건은 dist 가 정한 거리라 봐 줌 — 머리를 넣는 그릇·바구니)·갈 수 없는 곳·다른 팸과 겹치지 않는 곳.
    /// dist: 그 방향으로 물건 가운데에서 몸 가운데까지 거리
    static func approach(_ b: PetBody, target: Placed, dist: (SIMD2<Float>) -> Float, from: SIMD2<Float>, footY: Float,
                         others: [Placed], ok: (SIMD2<Float>) -> Bool) -> SIMD2<Float>? {
        var here = from - target.o
        here = simd_length(here) > 0.01 ? simd_normalize(here) : SIMD2<Float>(0, 1)
        let a0 = atan2(here.x, here.y)
        var best: (q: SIMD2<Float>, sc: Float)?
        for k in 0..<16 {
            let a = a0 + Float(k) * .pi / 8
            let d = SIMD2<Float>(sin(a), cos(a))
            let q = target.o + d * dist(d)
            if !ok(q) { continue }
            if overlap(b, Pose(at: q, yaw: atan2(-d.x, -d.y), footY: footY), others).pen > 0.004 { continue }
            var da = a - a0
            while da > .pi { da -= 2 * .pi }
            while da < -.pi { da += 2 * .pi }
            let sc = simd_distance(from, q) + 0.12 * abs(da)
            if best == nil || sc < best!.sc { best = (q, sc) }
        }
        return best?.q
    }

    /// 곁에 설 자리가 하나도 없을 때(다른 물건 틈에 끼인 그릇): 코로 밀어낼 쪽 — 가까운 물건들에서 멀어지는 쪽 (가까울수록 세게).
    /// 실제 강아지·고양이처럼 그릇을 12cm 씩(세 번까지) 밀어 틈을 만든 뒤 먹음
    static func nudge(_ target: Placed, others: [Placed]) -> SIMD2<Float>? {
        var v = SIMD2<Float>(0, 0)
        for o in others {
            let d = target.o - o.o, l = simd_length(d)
            if l < 1e-3 || l > 1.0 { continue }
            v += d / (l * l)
        }
        return simd_length(v) > 1e-6 ? simd_normalize(v) : nil
    }
    static let nudgeStep: Float = 0.12

    /// 낮은 물건(머리가 넘어가는) 곁에 앞발이 가장자리에 닿게 설 거리: 가장자리 + 가슴 + 반폭 + 1cm
    /// 물건 곁에 서기 (공통 단계): 물건 가운데를 바라보며 d 쪽에 섰을 때 몸(코·가슴·옆구리)이 물건에 묻히지 않는 가장 가까운 거리.
    /// 둥근 물건은 가슴 앞이 닿는 자리, 모난 물건은 비스듬히 서면 옆구리가 모서리에 걸리므로 겹침이 없어질 때까지 1cm씩 물러남
    static func standOff(_ b: PetBody, _ it: Placed, _ d: SIMD2<Float>) -> Float {
        let dn = simd_normalize(d)
        var r = edge(it, dn) + b.chest + 0.01
        let yaw = atan2(-dn.x, -dn.y)
        for _ in 0..<40 {
            if overlap(b, Pose(at: it.o + dn * r, yaw: yaw, footY: it.y), [it]).pen <= 0.001 { return r }
            r += 0.01
        }
        return r
    }

    // MARK: 입을 한 점에 대기 (공통 단계)
    /// 고개 숙인 입(몸 가운데에서 mouth 앞)이 바닥의 한 점 p 에 닿게 서는 몸 자리와 방향: 둘레 16 방향 중 몸이 물건에 묻히지 않고(ok 도)
    /// from 에서 가까운 곳 — 노즈워크 매트의 간식·바닥에 떨어진 간식처럼 몸이 그 위·곁 어디에 서도 되는 것. 없으면 nil
    /// reach: 몸 가운데 → 숙인 입 (바닥 쪽) 거리. 없으면 몸 모양의 입 거리(b.mouth) — 0.14.11 (23): 실제로 재어 본 값을 넘길 수 있음
    static func mouthStand(_ b: PetBody, at p: SIMD2<Float>, items: [Placed], from: SIMD2<Float>, footY: Float, reach: Float? = nil,
                           ok: (SIMD2<Float>) -> Bool) -> (at: SIMD2<Float>, yaw: Float)? {
        var best: (q: SIMD2<Float>, yaw: Float, sc: Float)?
        for k in 0..<16 {
            let a = Float(k) * .pi / 8
            let f = SIMD2<Float>(sin(a), cos(a))
            let q = p - f * (reach ?? b.mouth)
            if !ok(q) { continue }
            if overlap(b, Pose(at: q, yaw: a, footY: footY), items, headDown: true).pen > 0.003 { continue }
            let sc = simd_distance(q, from)
            if best == nil || sc < best!.sc { best = (q, a, sc) }
        }
        return best.map { ($0.q, $0.yaw) }
    }

    // MARK: 입구로 드나들기 (공통 단계)
    /// 입구로 드나드는 길 (세계): 입구 바깥 앞(몸이 다 바깥 — 코끝이 입구에서 6cm) → 입구 → 쉬는 자리(집) 또는 반대 입구 바깥(터널)
    static func passage(_ b: PetBody, _ it: Placed, _ d: Doorway) -> [SIMD2<Float>] {
        let inw = it.worldDir(d.inward)
        let outside = it.world(d.c) - inw * (b.nose + 0.06)
        if let r = d.rest { return [outside, it.world(d.c), it.world(r)] }
        if let e = d.exit { return [outside, it.world(d.c), it.world(e), it.world(e) + inw * (b.rear + 0.08)] }
        return [outside, it.world(d.c)]
    }
    /// 그 길의 발 높이 (입구 안쪽은 안 바닥)
    static func floorAt(_ it: Placed, _ d: Doorway, _ q: SIMD2<Float>) -> Float {
        let inw = it.worldDir(d.inward)
        return simd_dot(q - it.world(d.c), inw) > 0.01 ? it.y + d.floor : it.y
    }
    /// 이 몸이 이 입구로 드나들 수 있나: 길을 따라 1cm 마다 몸을 옮기며(입구 쪽을 바라봄) 겹침 0, 문틀 높이 안,
    /// 막힌 집이면 쉬는 자리에서 돌아누워(8 방향) 겹침 0
    static func fits(_ b: PetBody, _ it: Placed, _ d: Doorway) -> Bool {
        if b.height > d.height - 0.005 { return false }
        let path = passage(b, it, d)
        let inw = it.worldDir(d.inward)
        let yaw = atan2(inw.x, inw.y)
        for i in 1..<path.count {
            let a = path[i - 1], c = path[i]
            let n = max(2, Int(simd_distance(a, c) / 0.01))
            for s in 0...n {
                let q = a + (c - a) * (Float(s) / Float(n))
                if overlap(b, Pose(at: q, yaw: yaw, footY: floorAt(it, d, q)), [it]).pen > 0.002 { return false }
            }
        }
        if let r = d.rest {
            let q = it.world(r)
            let y0 = atan2(it.az.x, it.az.y)
            for k in 0..<8 {
                let y = y0 + Float(k) * .pi / 4
                if overlap(b, Pose(at: q, yaw: y, footY: it.y + d.floor), [it]).pen > 0.002 { return false }
                if overlap(b, Pose(at: q, yaw: y, footY: it.y + d.floor, lying: true), [it]).pen > 0.002 { return false }
            }
        }
        return true
    }

    // MARK: 면에 오르내리기 (공통 단계)
    /// 이 몸이 이 면에 설 수 있나: 네 발이 판 깊이 안(앞뒤 발 사이 ≤ 깊이), 면 가운데에서 8 방향으로 서도·누워도 같은 물건의 다른 조각과 겹침 0
    static func stands(_ b: PetBody, _ it: Placed, _ dk: Deck) -> Bool {
        if b.pawSpan > dk.depth + 0.005 { return false }
        let q = it.world(dk.c)
        let y0 = atan2(it.az.x, it.az.y)
        for k in 0..<8 {
            let y = y0 + Float(k) * .pi / 4
            if overlap(b, Pose(at: q, yaw: y, footY: it.y + dk.y), [it]).pen > 0.002 { return false }
            // 누워 쉬는 건 쉬는 면에서만 (계단 칸은 오르내리는 곳 — 큰 개가 아래 칸에 누우면 머리가 윗칸 옆면에 닿음)
            if dk.stair == 0, overlap(b, Pose(at: q, yaw: y, footY: it.y + dk.y, lying: true), [it]).pen > 0.002 { return false }
        }
        return true
    }

    /// 0.14.86 디딤 칸(높이 y) 한가운데 선 몸(앞뒤 어느 쪽을 보든)의 몸통이 더 높은 면(plate) 밑·속으로 드는지 — 그 칸엔 설 자리가 없음.
    /// 몸통 끝(가슴·엉덩이 뼈)은 11cm × 크기. 면이 배보다 낮거나 키보다 높으면 걸리지 않음
    static func underPlate(_ b: PetBody, at c: SIMD2<Float>, y: Float, along: SIMD2<Float>, plate: Rect) -> Bool {
        guard plate.y > y + 0.05, plate.y < y + b.height, simd_length(along) > 1e-3 else { return false }
        let d = simd_normalize(along), reach = 0.11 * b.g      // 12/31 시험: 긴 몸(닥스)을 더 길게 잡으면 꼭 붙인 계단까지 걸렸음 — 그때도 묻힘은 0번
        for k in stride(from: Float(-1), through: 1, by: 0.25) {
            let w = c + d * (reach * k) - plate.c
            if abs(simd_dot(w, plate.ax)) < plate.half.x && abs(simd_dot(w, plate.az)) < plate.half.y { return true }
        }
        return false
    }

    /// 뛰는 길 (Dog 의 뛰기 phase 3 과 같은 식): u 0→1, 오를 땐 먼저 높이 오르고 면 높이보다 조금(높이 12% + 5cm + rim) 더 떴다 내려앉음,
    /// 내릴 땐 앞으로 먼저 나가 위에서 머물다 나중에 떨어짐
    static func hopUp(_ from: SIMD3<Float>, _ to: SIMD3<Float>, _ u: Float, rim: Float) -> SIMD3<Float> {
        let dh = to.y - from.y
        let e: Float = dh >= 0 ? 1 - (1 - u) * (1 - u) * (1 - u) : u * u * u
        let arc: Float = ((dh >= 0 ? 0.05 + 0.12 * dh : 0.04) + rim) * sin(.pi * u)
        // 내릴 땐 앞으로 먼저 나간 뒤 떨어짐 (가로는 빨리 나가 늦게 멈춤) — 가로를 고르게 옮기면 엉덩이가 떠난 면 위에 남은 채 내려가 그 면을 뚫었음
        let h: Float = dh >= 0 ? u : 1 - (1 - u) * (1 - u)
        var p = from + (to - from) * h
        p.y = from.y + dh * e + arc
        return p
    }
    /// 뛰어내리는 길 (무게대로 떨어지는 포물선): 위로 vy0 로 뜬 뒤 중력 — 떠 있는 시간
    static func dropAir(_ from: SIMD3<Float>, _ to: SIMD3<Float>, vy0: Float) -> Float {
        let h = max(0.05, from.y - to.y)
        return (vy0 + (vy0 * vy0 + 2 * 9.8 * h).squareRoot()) / 9.8
    }
    static func drop(_ from: SIMD3<Float>, _ to: SIMD3<Float>, t: Float, vy0: Float) -> SIMD3<Float> {
        let air = dropAir(from, to, vy0: vy0)
        let u = min(1, t / air), tt = min(t, air)
        var p = from + (to - from) * u
        p.y = max(to.y, from.y + vy0 * tt - 4.9 * tt * tt)
        return p
    }
    /// 뛰는 길이 물건들을 뚫지 않나 (시작·끝 6% 는 디딘 면 둘레라 뺌): 몸을 길 따라 옮기며 겹침 0
    static func clear(_ b: PetBody, _ items: [Placed], _ pos: (Float) -> SIMD3<Float>) -> Bool {
        let f0 = pos(0), f1 = pos(1)
        var d = SIMD2<Float>(f1.x - f0.x, f1.z - f0.z)
        if simd_length(d) < 1e-4 { d = SIMD2<Float>(0, 1) }
        let yaw = atan2(d.x, d.y)
        for s in 3...47 {
            let p = pos(Float(s) / 50)
            // 공중: 발은 접으니 2cm 까지만 넘음, 털·몸 휨 1cm 까지 (0.13.93 — 걸을 때처럼 4cm 를 봐 줘, 해먹에서 나올 때 발이 틀 막대를 뚫었음)
            if overlap(b, Pose(at: SIMD2<Float>(p.x, p.z), yaw: yaw, footY: p.y), items, step: 0.02).pen > 0.01 { return false }
        }
        return true
    }
    /// 뛰어오를 때 더 띄울 높이: 물건을 뚫지 않는 가장 작은 값 (0 ~ 40cm, 2cm 마다) — 없으면 nil (그 길로는 못 오름)
    static func hopRim(_ b: PetBody, from: SIMD3<Float>, to: SIMD3<Float>, items: [Placed]) -> Float? {
        var r: Float = 0
        while r <= 0.4 + 1e-4 {
            if clear(b, items, { hopUp(from, to, $0, rim: r) }) { return r }
            r += 0.02
        }
        return nil
    }
    /// 뛰어내릴 때 위로 뜨는 빠르기: 물건을 뚫지 않는 가장 작은 값 (0.8 ~ 2.2 m/s) — 없으면 nil
    static func dropVy(_ b: PetBody, from: SIMD3<Float>, to: SIMD3<Float>, items: [Placed]) -> Float? {
        var v: Float = 0.8
        while v <= 2.2 + 1e-4 {
            let air = dropAir(from, to, vy0: v)
            if clear(b, items, { drop(from, to, t: $0 * air, vy0: v) }) { return v }
            v += 0.1
        }
        return nil
    }

    /// 면 (세계): 가운데·x z 축·선 자리 반 크기·높이
    struct Rect: Sendable {
        var c: SIMD2<Float>, ax: SIMD2<Float>, az: SIMD2<Float>, half: SIMD2<Float>, y: Float
        init(_ it: Placed, _ dk: Deck) { c = it.world(dk.c); ax = it.ax; az = it.az; half = dk.half; y = it.y + dk.y }
        init(c: SIMD2<Float>, ax: SIMD2<Float>, az: SIMD2<Float>, half: SIMD2<Float>, y: Float) { self.c = c; self.ax = ax; self.az = az; self.half = half; self.y = y }
        func at(_ i: Float, _ j: Float) -> SIMD2<Float> { c + ax * (half.x * i) + az * (half.y * j) }
        /// 가운데에서 d 쪽 선 자리 가장자리까지
        func edge(_ d: SIMD2<Float>) -> Float {
            let lx = abs(simd_dot(d, ax)), lz = abs(simd_dot(d, az))
            return min(lx > 1e-6 ? half.x / lx : 9, lz > 1e-6 ? half.y / lz : 9)
        }
    }
    /// 바닥에서 면(내려앉을 자리 land)으로 뛰어오를 자리 (공통 단계 '오르기'): 둘레 16 방향 × 거리(몸이 물건 밖 ~ +40cm) 중
    /// 서 있을 수 있고(겹침 없음·ok) 뛰는 길이 물건을 뚫지 않는 곳 — 지금 자리(from)에서 가깝고 덜 띄우는 곳. 없으면 nil (그 면엔 못 오름)
    static func planUp(_ b: PetBody, items: [Placed], land: SIMD3<Float>, from: SIMD2<Float>, floorY: Float,
                       ok: (SIMD2<Float>) -> Bool) -> (takeoff: SIMD2<Float>, rim: Float)? {
        let L = SIMD2<Float>(land.x, land.z)
        var best: (sc: Float, q: SIMD2<Float>, r: Float)?
        for k in 0..<16 {
            let a = Float(k) * .pi / 8
            let d = SIMD2<Float>(sin(a), cos(a))
            var base: Float = 0
            for it in items where simd_distance(it.o, L) < 0.8 { base = max(base, edge(it, d) - simd_dot(L - it.o, d)) }
            for off: Float in [0, 0.05, 0.10, 0.15, 0.20, 0.25, 0.30, 0.40] {
                let q = L + d * (max(0, base) + b.nose + 0.05 + off)
                if !ok(q) { continue }
                if overlap(b, Pose(at: q, yaw: atan2(-d.x, -d.y), footY: floorY), items).pen > 0.004 { continue }
                guard let r = hopRim(b, from: SIMD3<Float>(q.x, floorY, q.y), to: land, items: items) else { continue }
                let sc = simd_distance(q, from) + off * 0.5 + r
                if best == nil || sc < best!.sc { best = (sc, q, r) }
                break
            }
        }
        return best.map { ($0.q, $0.r) }
    }
    /// 면에서 다른 면으로 (공통 단계 '이어 뛰기'): 지금 면의 25 자리(가운데·가장자리) 중 뛰는 길이 물건을 뚫지 않는 곳과 더 띄울 높이.
    /// 오르든 내리든 Dog 의 이어 뛰기(phase 9 → 3)와 같은 길(hopUp — 내릴 땐 위에서 머물다 나중에 떨어짐)
    static func planHop(_ b: PetBody, items: [Placed], from r: Rect, land: SIMD3<Float>) -> (takeoff: SIMD3<Float>, rim: Float)? {
        var best: (sc: Float, q: SIMD3<Float>, rim: Float)?
        for i: Float in [-1, -0.5, 0, 0.5, 1] {
            for j: Float in [-1, -0.5, 0, 0.5, 1] {
                let q2 = r.at(i, j), q = SIMD3<Float>(q2.x, r.y, q2.y)
                guard let rim = hopRim(b, from: q, to: land, items: items) else { continue }
                let sc = rim + simd_distance(q2, r.c) * 0.3
                if best == nil || sc < best!.sc { best = (sc, q, rim) }
            }
        }
        return best.map { ($0.q, $0.rim) }
    }
    /// 면에서 바닥으로 (공통 단계 '내리기'): 선 자리 가장자리 16 방향 × 내려앉을 거리(25~65cm) 중 서 있을 수 있고(ok·겹침 없음)
    /// 뛰는 길이 물건을 뚫지 않는 곳 — toward 쪽에 가깝고 덜 띄우는 곳
    static func planDown(_ b: PetBody, items: [Placed], from r: Rect, floorY: Float, toward: SIMD2<Float>?,
                         ok: (SIMD2<Float>) -> Bool) -> (takeoff: SIMD3<Float>, land: SIMD2<Float>, vy: Float)? {
        var best: (sc: Float, q: SIMD3<Float>, l: SIMD2<Float>, v: Float)?
        for k in 0..<16 {
            let a = Float(k) * .pi / 8
            let d = SIMD2<Float>(sin(a), cos(a))
            let e = r.edge(d)
            let yaw = atan2(d.x, d.y)
            // 뛸 자리: 가장자리부터 안쪽으로 — 거기 서서 바깥을 본 몸이 물건(해먹 틀 막대 등)에 묻히지 않는 곳 (0.13.93)
            for f: Float in [1, 0.7, 0.4, 0] {
                let q2 = r.c + d * (e * f)
                if overlap(b, Pose(at: q2, yaw: yaw, footY: r.y), items).pen > 0.004 { continue }
                for off: Float in [0.25, 0.35, 0.5, 0.65] {
                    let l = r.c + d * (e + off)
                    if !ok(l) { continue }
                    if overlap(b, Pose(at: l, yaw: yaw, footY: floorY), items).pen > 0.004 { continue }
                    let q = SIMD3<Float>(q2.x, r.y, q2.y)
                    guard let v = dropVy(b, from: q, to: SIMD3<Float>(l.x, floorY, l.y), items: items) else { continue }
                    let sc = v * 0.2 + (toward.map { simd_distance(l, $0) } ?? 0)
                    if best == nil || sc < best!.sc { best = (sc, q, l, v) }
                    break
                }
            }
        }
        return best.map { ($0.q, $0.l, $0.v) }
    }

    // MARK: 길찾기
    /// 길찾기에서 비켜 갈 원들 (세계): 바닥 가까운 조각(아래가 20cm 밑)을 몸 반폭 + 걸음 여유(pad)만큼 넓혀 원으로 덮음
    /// 입구가 있는 물건(하우스·터널)은 바깥 둘레 전체를 덮음 — 안으로 드나드는 건 입구 길(passage)로만.
    /// 높이: 아래가 45cm 밑인 조각 (가장 큰 팸 키 — 발판·해먹 천 밑으로 길을 내지 않음)
    static let navPad: Float = 0.14
    /// 0.14.66 (형선님 12/27 로그 '길없음 → 바닥에 봄'): 보통 여유로 길이 없을 때 쓰는 여유들 — 14cm 부터 1.5cm 씩, 그 몸의 실제 반폭 + 5mm 까지.
    /// 첫 단계(14cm 그대로)는 다른 팸 둘레만 실제 몸 폭으로 줄임. 코카(반폭 11.6cm)는 전엔 단계가 하나도 안 남아 아예 찾지 않았음
    /// 14cm 는 가장 큰 몸(코카) 기준이라, 물건이 많은 방에선 몸 폭 11cm 인 넉 달 고양이도 충분히 지나갈 틈이 모두 막힌 것으로 나와 갇힌 셈이 됐음
    /// 넓은 쪽부터 (꼭 필요한 만큼만 바짝 지나가게)
    static func tightPads(_ b: PetBody) -> [Float] { (0..<6).map { navPad - 0.015 * Float($0) }.filter { $0 == navPad || $0 >= b.halfW + 0.005 } }
    static func navCircles(_ it: Placed, pad: Float = navPad) -> [(c: SIMD2<Float>, r: Float)] {
        var out: [(c: SIMD2<Float>, r: Float)] = []
        var blocks = it.spec.blocks
        if !it.spec.doors.isEmpty, !blocks.isEmpty {
            var lo = SIMD2<Float>(9, 9), hi = SIMD2<Float>(-9, -9)
            for k in blocks { lo = simd_min(lo, k.c - k.h); hi = simd_max(hi, k.c + k.h) }
            blocks = [Block(c: (lo + hi) / 2, h: (hi - lo) / 2, y0: 0, y1: 1)]
        }
        for k in blocks where k.y0 < 0.45 {
            let c = it.world(k.c)
            if k.round { out.append((c, k.h.x + pad)); continue }
            let longX = k.h.x >= k.h.y
            let lh = max(k.h.x, k.h.y), sh = min(k.h.x, k.h.y)
            let n = max(1, min(10, Int(ceil(lh / max(sh, 0.06)))))
            let seg = 2 * lh / Float(n)
            let rr = (sh * sh + seg * seg / 4).squareRoot() + pad
            for i in 0..<n {
                let o = -lh + seg * (Float(i) + 0.5)
                out.append((c + it.worldDir(longX ? SIMD2<Float>(1, 0) : SIMD2<Float>(0, 1)) * o, rr))
            }
        }
        return out
    }

    // MARK: 바구니에서 꺼내기 (0.13.96)
    /// 바구니 안 장난감(물 자리 p — 세계, 높이 포함)을 고개만 넣어 물 수 있는 선 자리·방향. 가슴을 벽 바깥 면에 대고(0.5cm) 목을 넘김.
    /// 머리 관절이 벽 위(1.2cm 여유)를 넘어야 하고, 입이 닿는 자리(입 높이·벽 안쪽으로 들어간 거리)가 장난감과 3cm 안이어야 함 — 네 벽 중 가장 맞는 곳.
    /// 몸이 작아 머리가 벽을 못 넘거나 장난감이 벽에서 멀면 nil (실제 팸처럼 못 꺼냄 — 사람에게 꺼내 달라고 함)
    static func boxReach(_ b: PetBody, box: Placed, toy p: SIMD3<Float>, footY: Float, tol: Float = 0.03) -> (at: SIMD2<Float>, yaw: Float, err: Float, far: Bool)? {
        let H = Specs.toyboxWall, T = Specs.toyboxWallT, hf = Specs.toyboxHalf
        let l = box.local(SIMD2<Float>(p.x, p.z))
        var best: (SIMD2<Float>, Float, Float, Bool)?
        // 두 자세: 벽 곁 깊이 (box_reach — 목을 넘겨 코를 아래로) · 벽에서 먼 곳 (box_far — 목을 앞으로 뻗음, 0.13.98). 머리 관절·목이 벽 위를 넘는 자세만
        for far in [false, true] {
            let head = far ? b.reachHeadFar : b.reachHead, mouth = far ? b.reachMouthFar : b.reachMouth
            guard footY + head.y >= box.y + H + 0.012 else { continue }
            let mouthIn = mouth.x - (b.chest + 0.005) - T          // 입이 벽 안쪽 면에서 들어간 거리
            guard mouthIn > 0.005 else { continue }
            let dy = abs(p.y - (footY + mouth.y))
            for (n, half, off) in [(SIMD2<Float>(1, 0), hf.y, hf.x), (SIMD2<Float>(-1, 0), hf.y, hf.x), (SIMD2<Float>(0, 1), hf.x, hf.y), (SIMD2<Float>(0, -1), hf.x, hf.y)] {
                let along = SIMD2<Float>(-n.y, n.x)
                let tIn = off - T - simd_dot(l, n)                          // 장난감이 이 벽 안쪽 면에서 들어간 거리
                let s = max(-(half - T - b.halfW * 0.5), min(half - T - b.halfW * 0.5, simd_dot(l, along)))
                let side = abs(simd_dot(l, along) - s)
                let e = ((tIn - mouthIn) * (tIn - mouthIn) + dy * dy + side * side).squareRoot()
                guard e <= tol else { continue }
                if best == nil || e < best!.2 {
                    let st = n * (off + b.chest + 0.005) + along * s          // 몸 가운데 (물건 기준)
                    let w = box.world(st), wn = box.worldDir(-n)
                    best = (w, atan2(wn.x, wn.y), e, far)
                }
            }
        }
        return best.map { (at: $0.0, yaw: $0.1, err: $0.2, far: $0.3) }
    }

}

extension Fit {
    /// 제자리에서 돌 때 비켜 딛기 한 걸음 (0.13.70 Dog.turnClear 에서 옮겨 둠, 0.14.4 — 앱과 자동 검사가 같은 식을 씀).
    /// 몸 앞(0.14g)·뒤(0.16g) 중 한쪽만 막혔으면 그 반대쪽으로 한 걸음(최대 6mm). 둘 다 막혔거나 둘 다 트였으면 그대로(nil).
    /// 비킨 자리와 그 자리의 반대쪽 끝이 트였고 서 있는 면 안(inside)일 때만. 돌기 자체는 막지 않음
    static func turnNudge(at c: SIMD2<Float>, yaw: Float, g: Float, dt: Float,
                          free: (SIMD2<Float>) -> Bool, inside: (SIMD2<Float>) -> Bool) -> SIMD2<Float>? {
        let f = SIMD2<Float>(sin(yaw), cos(yaw))
        let front = 0.14 * g, rear = 0.16 * g
        let fb = !free(c + f * front), rb = !free(c - f * rear)
        guard fb != rb else { return nil }
        let step = min(0.006, 0.25 * dt) * (fb ? -1 : 1)
        let np = c + f * step
        guard free(np), free(np + f * (fb ? -rear : front)), inside(np) else { return nil }
        return np
    }
}
