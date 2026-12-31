import Foundation
import simd

/// 0.14.85 (형선님 12/31 '장애물을 만날 때까지 그냥 가다가 만나면 움찔하고 다른 길로'): 걸으며 앞을 봄.
/// 전엔 길을 찾을 때 비켜 가는 여유와 걸음을 막는 몸 여유가 서로 달랐고(길은 '갈 수 있다', 걸음은 '막힘'), 길을 정한 뒤 끼어든 것은 닿아서야 알았음.
/// 여기 셈은 길찾기와 앞 보기가 같은 몸 모양(엉덩이~머리 선분 + 반폭)을 쓰게 함. 팸·물건 종류마다 따로 둔 값 없음
enum WalkAhead {
    /// 움직이거나 서 있는 다른 몸: 엉덩이 끝 a, 머리 끝 b, 반폭 w, 걷는 빠르기 v (서 있으면 0)
    struct Mover: Sendable, Equatable {
        var a: SIMD2<Float>
        var b: SIMD2<Float>
        var w: Float
        var v: SIMD2<Float>
        var mid: SIMD2<Float> { (a + b) / 2 }
    }
    static func segDist(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let ab = b - a
        let t = max(0, min(1, simd_dot(p - a, ab) / max(1e-6, simd_dot(ab, ab))))
        return simd_distance(p, a + ab * t)
    }

    /// 길찾기에서 비켜 갈 원들: 내가 그 몸 곁에 닿을 무렵 있을 자리에 몸 모양대로. 서 있으면 지금 자리.
    /// 마주 오면 원을 내 왼쪽으로 조금 옮겨 둠 → 둘 다 제 오른쪽으로 비켜 서로 같은 쪽으로 피하지 않음
    /// me 내 자리, vel 내 걸음(방향 × 빠르기), half 내 반폭 + 여유
    static func circles(_ m: Mover, me: SIMD2<Float>, vel: SIMD2<Float>, half: Float) -> [(c: SIMD2<Float>, r: Float)] {
        var shift = SIMD2<Float>(0, 0)
        let to = m.mid - me, d = simd_length(to)
        if simd_length(m.v) > 0.05, d > 1e-3 {
            let closing = simd_dot(vel - m.v, to / d)
            // 나보다 빨리 멀어지는 몸은 닿지 않음 (바로 곁이면 지금 자리만)
            if closing < 0.03 { if d > 0.5 { return [] } }
            else {
                shift = m.v * min(1.5, max(0, d - 0.25) / closing)
                let sp = simd_length(vel)
                if sp > 0.05, simd_dot(m.v, vel) < -0.5 * sp * simd_length(m.v) {
                    let f = vel / sp
                    shift += SIMD2<Float>(f.y, -f.x) * 0.06            // 내 왼쪽
                }
            }
        }
        let r = m.w + half
        return [m.a, m.mid, m.b].compactMap { q in
            let c = q + shift
            let rr = min(r, simd_distance(me, c) - 0.04)              // 이미 곁이면 지금 거리만큼 줄임 (시작 자리가 막히지 않게)
            return rr > 0.05 ? (c: c, r: rr) : nil
        }
    }

    /// 지금 자리에서 길을 따라 look 미터까지 가는 동안 처음 막히는 곳까지의 거리 (없으면 nil).
    /// 다른 몸은 내가 그 자리에 닿을 때 있을 자리로 봄. half 는 내 반폭 + 여유 — 이미 그보다 가까이 있는 몸은 지금 틈에서 더 가까워질 때만 막힘
    static func blocked(from p0: SIMD2<Float>, path: [SIMD2<Float>], look: Float, speed: Float, half: Float, movers: [Mover],
                        step: Float = 0.05, ok: (SIMD2<Float>) -> Bool) -> (at: Float, body: Int?)? {
        let near = movers.map { min($0.w + half, segDist(p0, $0.a, $0.b) - 0.01) }
        var s: Float = 0, p = p0
        for q in path {
            let seg = simd_distance(p, q)
            if seg < 1e-4 { continue }
            let u = (q - p) / seg
            var k: Float = min(step, seg)
            while true {
                let x = p + u * k, at = s + k
                if at > look { return nil }
                let t = at / max(0.1, speed)
                for (i, m) in movers.enumerated() where t < 2.5 {
                    let o = m.v * t
                    if segDist(x, m.a + o, m.b + o) < near[i] { return (at, i) }
                }
                if !ok(x) { return (at, nil) }
                if k >= seg - 1e-4 { break }
                k = min(seg, k + step)
            }
            s += seg; p = q
        }
        return nil
    }

    // MARK: 걸을 둥근 길 미리 그려 보기
    /// 걷는 내 몸: 자리·방향·크기, 걸음 빠르기 v, 도는 빠르기 om (걸음이 디딘 발을 끌지 않는 만큼)
    struct Me: Sendable {
        var at: SIMD2<Float>, yaw: Float, size: Float, v: Float, om: Float
        /// 걸음을 막는 몸 (Dog.capsule 과 같은 모양)
        func body(_ q: SIMD2<Float>, _ y: Float) -> (a: SIMD2<Float>, b: SIMD2<Float>, w: Float) {
            let f = SIMD2<Float>(sin(y), cos(y))
            return (q - f * (0.15 * size), q + f * (0.19 * size), 0.06 * size)
        }
    }
    static func segSeg(_ a0: SIMD2<Float>, _ a1: SIMD2<Float>, _ b0: SIMD2<Float>, _ b1: SIMD2<Float>) -> Float {
        let r = a1 - a0, s = b1 - b0, d = r.x * s.y - r.y * s.x, q = b0 - a0
        if abs(d) > 1e-8 {
            let t = (q.x * s.y - q.y * s.x) / d, u = (q.x * r.y - q.y * r.x) / d
            if t >= 0 && t <= 1 && u >= 0 && u <= 1 { return 0 }
        }
        return min(segDist(a0, b0, b1), segDist(a1, b0, b1), segDist(b0, a0, a1), segDist(b1, a0, a1))
    }
    private static func gap(_ me: Me, _ q: SIMD2<Float>, _ y: Float, _ m: Mover, _ t: Float) -> Float {
        let c = me.body(q, y), o = m.v * t
        return segSeg(c.a, c.b, m.a + o, m.b + o) - c.w - m.w
    }
    /// 그 자리·방향의 몸이 t 초 뒤 무엇에 닿는지. 돌려주는 값: nil 닿음, 아니면 다른 몸에 바짝 붙은 만큼(m)
    private static func touch(_ me: Me, _ q: SIMD2<Float>, _ y: Float, _ t: Float, _ far: Float, _ movers: [Mover], _ g0: [Float], _ in0: Bool,
                              _ ok: (SIMD2<Float>) -> Bool, _ person: (SIMD2<Float>, Float, Float) -> Bool) -> Float? {
        var near: Float = 0
        for i in movers.indices {
            let g = gap(me, q, y, movers[i], t)
            if g < 0.02 && g < g0[i] - 0.002 { return nil }
            if g < 0.08 { near += 0.08 - g }
        }
        if (in0 || far > 0.14) && !ok(q) { return nil }
        if person(q, y, t) { return nil }
        return near
    }
    /// 서 있다 나설 때: 그 점까지 휘어 가는 길이 look 안에서 무엇에 닿는지
    static func arcHits(_ me: Me, to aim: SIMD2<Float>, look: Float, movers: [Mover], ok: (SIMD2<Float>) -> Bool, person: (SIMD2<Float>, Float, Float) -> Bool) -> Bool {
        let g0 = movers.map { gap(me, me.at, me.yaw, $0, 0) }, in0 = ok(me.at)
        var q = me.at, y = me.yaw, s: Float = 0
        let ds: Float = 0.04, dt = ds / me.v
        while s < look {
            let d = aim - q
            if simd_length(d) < 0.06 { return false }
            y += max(-me.om * dt, min(me.om * dt, turn(atan2(d.x, d.y), y)))
            q += SIMD2<Float>(sin(y), cos(y)) * ds; s += ds
            if touch(me, q, y, s / me.v, s, movers, g0, in0, ok, person) == nil { return true }
        }
        return false
    }
    private static func turn(_ a: Float, _ b: Float) -> Float {
        var d = (a - b).truncatingRemainder(dividingBy: 2 * .pi)
        if d > .pi { d -= 2 * .pi }
        if d < -.pi { d += 2 * .pi }
        return d
    }

    /// 걷는 동안 다음 걸음을 어느 쪽으로 얼마나 휠지: 짧은 둥근 걸음을 네 번 이어 붙인 길들을 그려 보고, 아무것에도 닿지 않으면서 찾은 길을 가장 잘
    /// 따라가는 것을 고름. k = 도는 빠르기 배수(+ 왼쪽), clear = 막히기 전까지 갈 수 있는 거리(nil 이면 끝까지 트임).
    /// 서지 않고 돌아 나올 수 있는지까지 함께 보므로, 막힌 뒤에야 서서 돌던 것이 줄어듦
    static func steer(_ me: Me, path: [SIMD2<Float>], last: Float, tight: Bool, movers: [Mover],
                      ok: (SIMD2<Float>) -> Bool, person: (SIMD2<Float>, Float, Float) -> Bool) -> (k: Float, clear: Float?) {
        var tree = Tree(me: me, poly: [me.at] + path, movers: movers.filter { simd_distance($0.mid, me.at) < 1.6 }, len: 0.14 * max(1, min(1.6, me.v / 0.5)),
                        ks: tight ? [0, -0.5, 0.5, -1, 1, -1.5, 1.5] : [0, -0.5, 0.5, -1, 1])
        tree.in0 = ok(me.at)
        tree.grow(me.at, me.yaw, 0, 0, 0, 0, last, ok, person)
        return (tree.k, tree.done ? nil : tree.clear)
    }
    /// 코앞이 막혔을 때 걸음을 끊지 않고 돌아 나설 쪽: 35cm 곧게 나설 수 있고, 그쪽으로 도는 동안 몸이 다른 몸·물건을 스치지 않는 방향 가운데
    /// 가려던 쪽(want)에 가깝고 덜 도는 것. 없으면 nil. solid 는 제자리에서 그 방향을 볼 때 물건에 (지금보다) 묻히는지
    static func openHeading(_ me: Me, want: Float, movers: [Mover], ok: (SIMD2<Float>) -> Bool, person: (SIMD2<Float>, Float, Float) -> Bool,
                            solid: (Float) -> Bool, out ahead: (Float) -> Bool = { _ in false }) -> (yaw: Float, left: Bool)? {
        let in0 = ok(me.at)
        var best: Float = .infinity, out: (yaw: Float, left: Bool)?
        let now = movers.map { gap(me, me.at, me.yaw, $0, 0) }
        for i in 0..<24 {
            let h = me.yaw + Float(i) * .pi / 12, f = SIMD2<Float>(sin(h), cos(h)), d = turn(h, me.yaw)
            let g0 = movers.map { gap(me, me.at, h, $0, 0) }
            var free = true, s: Float = 0
            while s < 0.35 && free { s += 0.04; free = touch(me, me.at + f * s, h, s / me.v, s, movers, g0, in0, ok, person) != nil }
            if !free || abs(turn(h, want)) >= best || ahead(h) { continue }
            for left in [true, false] {
                let td: Float = (d > 0) == left ? d : (left ? d + 2 * .pi : d - 2 * .pi)
                let sc = abs(turn(h, want)) + 0.35 * abs(td)
                if sc >= best { continue }
                let n = max(1, Int((abs(td) / 0.25).rounded(.up)))
                var clear = true
                for k in 1...n where clear {
                    let y = me.yaw + td * Float(k) / Float(n)
                    for j in movers.indices { let g = gap(me, me.at, y, movers[j], 0); if g < 0 && g < now[j] - 0.002 { clear = false } }
                    if clear && solid(y) { clear = false }
                }
                if clear { best = sc; out = (h, left) }
            }
        }
        return out
    }
    private struct Tree {
        let me: Me, poly: [SIMD2<Float>], movers: [Mover], len: Float, ks: [Float]
        var cum: [Float], g0: [Float], in0 = true
        var best: Float = .infinity, k: Float = 0, clear: Float = 0, done = false
        static let depth = 4, sub = 3
        init(me: Me, poly: [SIMD2<Float>], movers: [Mover], len: Float, ks: [Float]) {
            self.me = me; self.poly = poly; self.movers = movers; self.len = len; self.ks = ks
            cum = [Float](repeating: 0, count: poly.count)
            for i in stride(from: poly.count - 2, through: 0, by: -1) { cum[i] = cum[i + 1] + simd_distance(poly[i], poly[i + 1]) }
            g0 = movers.map { WalkAhead.gap(me, me.at, me.yaw, $0, 0) }
        }
        /// 그 점에서 목표까지 남은 거리: 길에서 벗어난 만큼(1.6배) + 길을 따라 남은 길이
        func remain(_ q: SIMD2<Float>) -> Float {
            var r = Float.infinity
            for i in 0..<(poly.count - 1) {
                let a = poly[i], b = poly[i + 1], ab = b - a
                let t = max(0, min(1, simd_dot(q - a, ab) / max(1e-6, simd_dot(ab, ab))))
                let c = a + ab * t
                r = min(r, simd_distance(q, c) * 1.6 + simd_distance(c, b) + cum[i + 1])
            }
            return r
        }
        mutating func grow(_ q: SIMD2<Float>, _ y: Float, _ s: Float, _ d: Int, _ cost: Float, _ k0: Float, _ prev: Float,
                           _ ok: (SIMD2<Float>) -> Bool, _ person: (SIMD2<Float>, Float, Float) -> Bool) {
            let rem = remain(q)
            if d == Tree.depth || rem < 0.08 {
                if !done || rem + cost < best { done = true; best = rem + cost; k = k0 }
                return
            }
            for K in ks {
                var x = q, yy = y, ss = s, near: Float = 0, free = true
                let ds = len / Float(Tree.sub), dt = ds / me.v
                for _ in 0..<Tree.sub {
                    yy += K * me.om * dt
                    x += SIMD2<Float>(sin(yy), cos(yy)) * ds
                    ss += ds
                    guard let n = WalkAhead.touch(me, x, yy, ss / me.v, ss, movers, g0, in0, ok, person) else { free = false; break }
                    near += n
                }
                let first = d == 0 ? K : k0
                let hard: Float = abs(K) > 1 ? 0.05 : 0, swing: Float = 0.04 * abs(K - prev)
                let c: Float = cost + near * 1.2 + 0.03 * abs(K) + swing + hard
                if !free {
                    if !done { let v = remain(x) - ss * 4; if v < best { best = v; k = first; clear = ss } }
                    continue
                }
                let least: Float = remain(x) - len * Float(Tree.depth - d - 1)
                if done && c + max(0, least) >= best { continue }
                grow(x, yy, ss, d + 1, c, first, K, ok, person)
            }
        }
    }
}
