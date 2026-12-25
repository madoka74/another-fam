import Foundation
import simd

/// 0.14.51 입에 문 물건의 자리 (형선님 12/25 409: '입에 문 것도 아니고 저렇게 앞이야', '꽤 오래 있었어').
/// 전엔 인형만 입보다 3cm 아래·몸통 가로 폭(7cm)만큼 앞에 두는 예외값이 있었고, 엎드리면 물건을 바닥 위로 '들어 올려' 입에서 떨어졌음.
/// 이제 모든 물건이 같은 셈: 실제 모양에서 물 자리를 고르고, 이가 닿는 자리는 어떤 자세에서도 입 안. 바닥에 닿으면 떼어 올리지 않고
/// 긴 쪽을 따라 미끄러뜨리거나(문 자리가 끝 쪽으로) 문 자리를 축으로 들어 올림. 옆으로 누우면 끝을 물고 물건은 앞으로.
/// tools/hold_check.py 가 같은 셈으로 물 수 있는 장난감 전부 × 모든 종 × 나이 × 자세를 잼 (두 셈이 같은지는 HoldTests).
enum Hold {
    /// 긴 쪽을 따라 자른 한 자리: s 가운데에서 거리, thick 굵기(위아래), up·fw 그 자리 가운데(위아래·앞뒤 축), flat 앞뒤 반
    struct Section: Sendable { var s, thick, up, fw, flat: Float }

    struct Item: Sendable {
        var half: SIMD3<Float>, center: SIMD3<Float>
        var thick: Float                // 무는 자리 굵기 (그물이 없는 물건)
        var off: Float                  // 고리·원반: 가운데에서 무는 가장자리까지
        var long: Bool
        var turn: simd_quatf            // 물건 → 고개 (긴 축 = 좌우, 얇은 축 = 위아래)
        var L = 0, t = 1, f = 2         // 긴·얇은·남은 축
        var fwd: Float                  // 문 채 앞뒤 반 크기
        var sections: [Section] = []
        var s0: Float = 0               // 보통 무는 자리
        var soft: Bool { !sections.isEmpty }        // 천 인형 (그물)

        init(half h: SIMD3<Float>, center c: SIMD3<Float> = .zero, thick: Float, off: Float = 0) {
            self.init(half: h, center: c, thick: thick, off: off, points: [])
        }
        /// 그물이 있는 물건 — 점에서 크기·굵기를 잼
        init(points p: [SIMD3<Float>]) {
            var lo = p.first ?? .zero, hi = lo
            for q in p { lo = simd_min(lo, q); hi = simd_max(hi, q) }
            self.init(half: (hi - lo) / 2, center: (hi + lo) / 2, thick: 0, off: 0, points: p)
        }
        private init(half h: SIMD3<Float>, center c: SIMD3<Float>, thick: Float, off: Float, points: [SIMD3<Float>]) {
            half = h; center = c; self.thick = thick; self.off = off
            let m = max(h.x, h.y, h.z), n = min(h.x, h.y, h.z)
            long = off == 0 && m > 1.5 * (h.x + h.y + h.z - m - n)
            turn = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            fwd = h.z
            if long {
                L = h.x >= h.y && h.x >= h.z ? 0 : (h.y >= h.z ? 1 : 2)
                let rest = [0, 1, 2].filter { $0 != L }
                t = h[rest[0]] <= h[rest[1]] + 1e-6 ? rest[0] : rest[1]
                if abs(h[rest[0]] - h[rest[1]]) < 1e-4 { t = rest.contains(1) ? 1 : rest[0] }
                f = 3 - L - t
                turn = Item.turn(L, t, f)
                fwd = h[f]
            }
            guard !points.isEmpty else { return }
            let k0 = max(1, Int(h[L] * 0.9 / 0.005))
            for k in -k0...k0 {
                let s = Float(k) * 0.005
                var a: Float = 9, b: Float = -9, d: Float = 9, e: Float = -9, cnt = 0
                for q in points where abs(q[L] - c[L] - s) < 0.006 { a = min(a, q[t]); b = max(b, q[t]); d = min(d, q[f]); e = max(e, q[f]); cnt += 1 }
                if cnt >= 4 { sections.append(Section(s: s, thick: b - a, up: (a + b) / 2, fw: (d + e) / 2, flat: (e - d) / 2)) }
            }
            // 가운데 둘레에서 얇고, 앞뒤로 몸통만큼 넓은 자리를 묾 (좁은 자리를 물면 나머지 몸통이 볼에 묻힘)
            var best: Float = 9
            for x in sections where abs(x.s) <= 0.45 * m {
                let v = x.thick + 2 * (fwd - x.flat)
                if v < best - 5e-5 { best = v; s0 = x.s }
            }
        }
        /// 축을 바꾸는 회전 (긴 → x, 얇은 → y, 남은 → z; 왼손 좌표가 되면 긴 쪽을 뒤집음)
        private static func turn(_ L: Int, _ t: Int, _ f: Int) -> simd_quatf {
            func e(_ i: Int) -> SIMD3<Float> { SIMD3<Float>(i == 0 ? 1 : 0, i == 1 ? 1 : 0, i == 2 ? 1 : 0) }
            let sg: Float = simd_dot(simd_cross(e(L), e(t)), e(f))
            let a = Hold.from(e(L), to: SIMD3<Float>(sg, 0, 0), 1)
            let b = Hold.from(a.act(e(t)), to: SIMD3<Float>(0, 1, 0), 1)
            return simd_normalize(b * a)
        }
        func at(_ s: Float) -> (thick: Float, p: SIMD3<Float>, flat: Float) {
            var p = center
            p[L] += long ? s : 0
            guard let x = sections.min(by: { abs($0.s - s) < abs($1.s - s) }) else { return (thick, p, 0) }
            p[t] = x.up; p[f] = x.fw
            return (x.thick, p, x.flat)
        }
    }

    /// 입: apex 턱 관절에서 입술 높이, bis 벌어진 두 턱 가운데 방향, head 고개 회전, th 벌어진 각, len 입 길이, corner 입꼬리, cheek 볼 앞 (모두 실제 크기 m)
    struct Mouth: Sendable {
        var apex: SIMD3<Float>, bis: SIMD3<Float>, head: simd_quatf
        var th: Float, len: Float, corner: Float, cheek: Float
    }

    struct Place: Sendable { var at: SIMD3<Float>, rot: simd_quatf, want: Float }

    static func gape(_ thick: Float, _ dc: Float) -> Float { 2 * asin(min(0.999, 0.85 * thick * 0.5 / max(0.005, dc))) }

    /// 고개가 옆으로 누운 만큼 (0 = 가로로 묾, 1 = 끝을 물고 물건은 앞으로)
    static func endWeight(_ it: Item, head: simd_quatf) -> Float {
        guard it.long else { return 0 }
        let t = max(0, min(1, (abs(head.act(SIMD3<Float>(1, 0, 0)).y) - 0.35) / 0.4))
        return t * t * (3 - 2 * t)
    }

    /// 물 깊이 목표: 입 길이 70%, 물건 뒤가 볼 앞 — 단 문 자리 뒤 가장자리는 늘 입술 안
    static func depth(_ it: Item, _ s: Float, len: Float, corner: Float, cheek: Float, w: Float) -> Float {
        if it.off > 0 { return len * 0.55 }
        let x = it.at(s), r = x.thick / 2
        var d = len * 0.7
        if w > 0.5 { return d }
        if x.flat > 1.3 * r { d = max(d, corner + x.flat) } else if it.long { d = max(d, corner + r) }
        if it.long { d = max(d, min(cheek + it.fwd, len * (it.soft ? 0.72 : 0.88) + max(x.flat, r))) }
        return d
    }

    /// 물건 굵기만큼 벌릴 턱 각 (하품만큼 0.95 rad 까지)
    static func jaw(_ it: Item, _ s: Float, len: Float, corner: Float, cheek: Float, w: Float) -> Float {
        min(0.95, max(it.soft ? 0.06 : 0.12, gape(it.at(s).thick, min(len, depth(it, s, len: len, corner: corner, cheek: cheek, w: w)))))
    }

    /// 입에 들어가는 굵기인지 (턱을 가장 크게 벌렸을 때 이 사이) — 물건마다 예외 없음
    static func fits(_ it: Item, len: Float) -> Bool { 0.85 * it.at(it.s0).thick * 0.5 <= len * 0.4573 * 1.4 }

    /// 물고 다닐 수 있는 크기인지: 물건의 가장 긴 쪽이 제 몸길이(코~엉덩이)의 75% 까지 — 물건·종마다 예외 없음
    static func canLift(_ it: Item, bodyLen: Float) -> Bool { 2 * max(it.half.x, it.half.y, it.half.z) <= 0.75 * bodyLen }

    /// 문 물건의 자리. s = 지금 물고 있는 긴 쪽 자리, 돌려주는 want = 있어야 할 자리 (앱이 천천히 옮김)
    static func place(_ it: Item, _ s: Float, _ m: Mouth, flip: Bool, floor: Float) -> Place {
        let fw = m.head.act(SIMD3<Float>(0, 0, 1))
        var rot = from(fw, to: m.bis, 1) * m.head
        if flip { rot = rot * simd_quatf(angle: .pi, axis: SIMD3<Float>(0, 1, 0)) }
        rot = rot * it.turn
        func e(_ i: Int) -> SIMD3<Float> { rot.act(SIMD3<Float>(i == 0 ? 1 : 0, i == 1 ? 1 : 0, i == 2 ? 1 : 0)) }
        func reach() -> Float { abs(e(0).y) * it.half.x + abs(e(1).y) * it.half.y + abs(e(2).y) * it.half.z }
        let w = endWeight(it, head: m.head)
        var u = e(it.L).y
        let sg: Float = u > 0 ? -1 : 1                   // 문 끝 (아래쪽)
        if w > 0 { rot = from(e(it.L) * (-sg), to: m.bis, w) * rot }
        let x = it.at(s), r = x.thick / 2, rr: Float = 0.85 * r
        let sn: Float = sin(m.th * 0.5), cs: Float = cos(m.th * 0.5)
        var d = m.len * 0.55 + it.off
        if it.off == 0 {
            let half: Float = m.len * sn
            let tip: Float = m.len * cs + max(0, rr * rr - half * half).squareRoot()
            d = min(rr / max(0.05, sn), tip)
            if it.long || x.flat > 1.3 * r { d = max(d, depth(it, s, len: m.len, corner: m.corner, cheek: m.cheek, w: w)) }
        }
        let edge = m.apex + m.bis * (d - it.off), bite = m.apex + m.bis * d
        var at = bite - rot.act(x.p)
        var want = it.s0
        if it.long {
            u = e(it.L).y
            let hL = it.half[it.L], other = reach() - abs(u) * hL
            if abs(u) > 0.05 {
                let lim = (bite.y - floor - 0.003 - other) / abs(u)       // 문 자리에서 아래쪽 끝까지 될 수 있는 길이
                want = u < 0 ? max(want, hL - lim) : min(want, lim - hL)
                want = max(-hL * 0.85, min(hL * 0.85, want))
            }
            if w > 0 { want += (sg * max(0.4 * hL, hL - max(0.004, m.len * 0.7 - m.corner)) - want) * w }
        }
        guard it.off > 0 || it.long else { return Place(at: at, rot: rot, want: want) }
        // 앞으로 긴 것(고리·원반)·남은 만큼: 문 자리를 축으로 앞쪽을 들어 올림 (입에서는 떨어지지 않음)
        let big = max(it.half.x, it.half.y, it.half.z)
        for _ in 0..<4 {
            let mid = at + rot.act(it.center)
            let need = floor + 0.003 - (mid.y - reach())
            if need <= 0.0005 { break }
            let arm = mid - edge
            let ax = simd_cross(simd_length(arm) > 0.005 ? arm : m.bis, SIMD3<Float>(0, 1, 0))
            if simd_length(ax) < 1e-4 { break }
            let far = (arm.x * arm.x + arm.z * arm.z).squareRoot() + big
            let q = simd_quatf(angle: min(0.35, need / far), axis: simd_normalize(ax))
            at = edge + q.act(at - edge); rot = q * rot
        }
        return Place(at: at, rot: simd_normalize(rot), want: want)
    }

    /// a 방향을 b 쪽으로 w 만큼 돌림
    static func from(_ a: SIMD3<Float>, to b: SIMD3<Float>, _ w: Float) -> simd_quatf {
        let c = simd_cross(a, b), n = simd_length(c), d = simd_dot(a, b)
        if n < 1e-5 {
            if d >= 0 { return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
            let p = simd_cross(a, abs(a.x) < 0.9 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 1, 0))
            return simd_quatf(angle: .pi * w, axis: simd_normalize(p))
        }
        return simd_quatf(angle: atan2(n, d) * w, axis: c / n)
    }

    // MARK: 물고 있어도 되는 때
    /// 문 채로 있을 수 있는 가장 긴 시간 (초) — 가장 긴 놀이(씹는 뼈 30초 + 물어 옮기기)보다 조금 김
    static let maxSec: Double = 45
    /// 하던 일이 무엇으로 어떻게 바뀌었든(어느 길로 와도) 이 일이 아니면 내려놓음. 앱이 화면마다 부름.
    /// act·phase 는 앱 Dog.Act 이름, box = 장난감 바구니에서 꺼내는 중
    static func may(act: String, phase: Int, box: Bool, posture: String, cat: Bool, held: Double) -> Bool {
        if held > maxSec { return false }
        let ok = act == "toy" || act == "fetch" || act == "tug" || (act == "scratch" && box && (phase == 3 || phase == 4 || phase == 5))
        if !ok { return false }
        // 강아지는 옆으로·배 보이고·웅크려 누우면 내려놓음 (고양이만 옆으로 누워 물고 뒷발 차기)
        return cat || !["side", "belly", "curl", "sleep"].contains(posture)
    }
}
