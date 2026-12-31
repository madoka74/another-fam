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

    /// 길 위에서 지금 자리 뒤 look 미터 앞 점 (길 끝이면 끝점)
    static func point(from p0: SIMD2<Float>, path: [SIMD2<Float>], at look: Float) -> SIMD2<Float> {
        var left = look, p = p0
        for q in path {
            let seg = simd_distance(p, q)
            if seg >= left, seg > 1e-5 { return p + (q - p) / seg * left }
            left -= seg; p = q
        }
        return p
    }
}
