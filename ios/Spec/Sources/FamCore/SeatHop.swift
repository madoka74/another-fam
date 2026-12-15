import Foundation
import simd

/// 0.14.10 앉은 내 곁(소파·스툴·의자 면 위)으로 뛰어오를 계획 — 앱 Dog(툭툭·이리와로 부른 자리, 혼자 내 곁에 오르기)가 쓰고,
/// 계산만 여기 두어 자동 검사(SeatHopTests)가 여러 자리·여러 몸 어림으로 같은 함수를 돌려 봄.
///
/// 0.14.2~0.14.9 까지 (형선님 영상 두 개: 깨몽·타샤 모두 '툭툭: 자리 위로' 바로 그 화면에 '그 자리로 뛸 길이 내 몸에 걸림 → 내 곁으로'):
/// · 뛸 자리를 '면 사각형 네 가장자리 앞 바닥'에서만 찾음. 면 사각형은 인식된 평면의 둘레 사각형이라 소파+스툴·방석처럼 모양이 고르지 않으면
///   빈 바닥까지 덮어, 가장자리 앞 바닥이 실제 소파 앞과 수십 cm 어긋났음.
/// · 내려앉을 자리를 뛸 자리마다 '그 줄 위 몇 cm 안쪽'으로 따로 셈한 뒤, 다른 함수(landing)가 스캔 면을 보고 면 가운데 쪽(흔히 내가 앉은 쪽)으로
///   옮기면 그것이 내 몸 어림에 걸려 버려졌음. 디딜 면은 '평면 높이 −3cm ~ +6cm' 띠에서만 찾아, 평면 높이가 실제 방석과 몇 cm 어긋나면 디딜 곳이 아예 없었음.
/// · 실제로 뛰기 직전에는 또 다른 식으로 내려앉을 자리를 다시 재서, 찾은 계획과 다른 검사를 했음.
/// · 실패하면 까닭이 무엇이든 '뛸 길이 내 몸에 걸림' 한 가지 글만 남았음.
///
/// 이번 방법 (내려앉을 자리부터):
/// 1. 두드린 자리(손이 실제로 닿은 곳) 둘레 50cm 안의 면 위 점(5cm 간격)을 가까운 차례로. 바닥(갈 수 있는 칸)이거나 내 몸 어림에 걸리면 뺌.
/// 2. 그 점마다 16 방향으로 4cm씩 나가며 처음 만나는 '갈 수 있는 바닥'을 뛸 자리로 (면 사각형 모양과 상관없이 실제 바닥 칸으로).
/// 3. 내려앉은 몸(가운데·머리·엉덩이)·뛰는 길 가운데가 내 몸 어림과 떨어져 있고, 뛰는 길에 더 높은 것(팔걸이·등받이·벽)이 없고,
///    면이 네 발을 받치면 그 계획(뛸 자리·내려앉을 자리)을 끝까지 씀. 뛰기 직전엔 같은 jumpClear 로 '지금 선 자리 → 그 자리'만 다시 봄.
/// · 손이 닿은 자리엔 내 몸이 없음: 두드린 곳이 내 몸 어림 안이면 몸 어림을 두드린 곳에서 멀어지게 옮김 (12cm 까지 — 앉은 몸 어림은
///   숙이고 기대는 머리 움직임으로 10~30cm 어긋남). 혼자 의자에 앉아 바로 옆 의자 끝을 두드리면 12cm 로는 자리가 안 생겨 무릎으로.
/// · 못 찾으면 까닭별 수를 남김 (자리 · 바닥 · 내 몸 · 뛸 바닥 · 가림 · 디딜 면).
enum SeatHop {
    /// 내 몸 어림 (PlaySession.userCaps 와 같은 것): 선분 a–b 둘레 반지름 r
    struct Cap: Sendable {
        var a: SIMD2<Float>, b: SIMD2<Float>, r: Float
        init(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ r: Float) { self.a = a; self.b = b; self.r = r }
    }
    /// 오를 면 (Perch 와 같은 사각형, 수평 방향 ax·az 는 단위 벡터)
    struct Rect: Sendable {
        var c: SIMD2<Float>, ax: SIMD2<Float>, az: SIMD2<Float>, half: SIMD2<Float>
        init(c: SIMD2<Float>, ax: SIMD2<Float>, az: SIMD2<Float>, half: SIMD2<Float>) {
            self.c = c
            self.ax = simd_length(ax) > 1e-5 ? simd_normalize(ax) : SIMD2<Float>(1, 0)
            self.az = simd_length(az) > 1e-5 ? simd_normalize(az) : SIMD2<Float>(0, 1)
            self.half = half
        }
        func local(_ p: SIMD2<Float>) -> SIMD2<Float> { let d = p - c; return SIMD2<Float>(simd_dot(d, ax), simd_dot(d, az)) }
        func world(_ l: SIMD2<Float>) -> SIMD2<Float> { c + ax * l.x + az * l.y }
        func inside(_ p: SIMD2<Float>, inset: Float = 0) -> Bool {
            let l = local(p)
            return abs(l.x) <= half.x - inset && abs(l.y) <= half.y - inset
        }
        /// 긴 쪽 방향
        var long: SIMD2<Float> { half.x >= half.y ? ax : az }
    }
    struct Plan: Sendable {
        var takeoff: SIMD2<Float>      // 뛸 자리 (바닥)
        var land: SIMD2<Float>         // 내려앉을 자리 (면 위)
    }
    /// 못 찾았을 때 어디서 막혔는지 (로그에 그대로)
    struct Tally: Sendable {
        var spots = 0, floor = 0, body = 0, noFloor = 0, path = 0, surface = 0
        var text: String { "자리 \(spots) · 바닥 \(floor) · 내 몸 \(body) · 뛸 바닥 없음 \(noFloor) · 가림 \(path) · 디딜 면 \(surface)" }
    }

    // 값 (g = 몸 크기, 다 큰 몸 1)
    static let reach: Float = 0.50             // 겨눈 자리(두드린 곳)에서 이만큼 안의 면 위 자리만
    static let grid: Float = 0.05              // 내려앉을 자리 후보 간격
    static let dirs = 16                       // 뛸 자리를 찾는 방향 수
    static let march: Float = 0.04             // 뛸 자리 찾기 걸음
    static let maxLen: Float = 0.70            // 뛸 자리 ↔ 내려앉을 자리 가로 거리 한도
    static func minLen(_ g: Float) -> Float { 0.10 * g + 0.20 }       // 가장자리(바닥 칸은 가구에서 8~12cm 떨어짐) 안쪽 몸 반 남짓
    static let landClear: Float = -0.03        // 내려앉은 몸이 내 몸 어림과 이만큼(3cm)은 떨어져야
    static let pathClear: Float = -0.02        // 뛰는 길 가운데
    static let maxFit: Float = 0.12            // 손 자리로 몸 어림을 옮기는 한도

    static func segDist(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let ab = b - a, l2 = simd_dot(ab, ab)
        let t = l2 < 1e-8 ? 0 : max(0, min(1, simd_dot(p - a, ab) / l2))
        return simd_distance(p, a + ab * t)
    }
    /// 반지름 r 인 점이 내 몸 어림 안으로 들어간 깊이 (음수면 그만큼 떨어져 있음)
    static func depth(_ caps: [Cap], _ p: SIMD2<Float>, _ r: Float) -> Float {
        var d: Float = -1
        for c in caps { d = max(d, c.r + r - segDist(p, c.a, c.b)) }
        return d
    }
    /// 손이 닿은 자리엔 몸이 없음 — 두드린 곳(팸 몸 반지름 + 3cm)이 몸 어림에 걸리면 몸 어림 전체를 두드린 곳에서 멀어지게 옮김 (maxFit 까지)
    static func fitCaps(_ caps: [Cap], tap: SIMD2<Float>?, g: Float) -> [Cap] {
        guard let t = tap, let c0 = caps.first else { return caps }
        let need = 0.10 * g + 0.03
        let hip = (c0.a + c0.b) * 0.5
        guard simd_distance(hip, t) > 1e-3 else { return caps }
        let away = simd_normalize(hip - t)
        func moved(_ s: Float) -> [Cap] { caps.map { Cap($0.a + away * s, $0.b + away * s, $0.r) } }
        var s: Float = 0
        while s < maxFit - 1e-4 && depth(moved(s), t, need) > landClear { s += 0.02 }
        return moved(s)
    }
    /// 내려앉은 몸(뛰는 쪽 dir 을 봄: 가운데·머리·엉덩이)이 내 몸 어림에서 떨어져 있나
    static func landClearOf(_ caps: [Cap], land w: SIMD2<Float>, dir: SIMD2<Float>, g: Float) -> Bool {
        depth(caps, w, 0.10 * g) <= landClear
            && depth(caps, w + dir * (0.13 * g), 0.05 * g) <= landClear
            && depth(caps, w - dir * (0.11 * g), 0.06 * g) <= landClear
    }
    /// 이 바닥 자리에서 이 내려앉을 자리로 뛰면 내 몸에 걸리지 않나 — 계획할 때와 뛰기 직전(지금 선 자리)에 같은 함수를 씀
    static func jumpClear(_ caps: [Cap], from q: SIMD2<Float>, land w: SIMD2<Float>, g: Float) -> Bool {
        let v = w - q, l = simd_length(v)
        let dir = l > 1e-4 ? v / l : SIMD2<Float>(0, 1)
        return landClearOf(caps, land: w, dir: dir, g: g) && depth(caps, (q + w) * 0.5, 0.08 * g) <= pathClear
    }

    /// 계획 세우기.
    /// - aim: 겨눈 자리 (두드린 자리, 또는 내 곁 자리) · tap: 손이 실제로 두드린 자리 (있으면 그 곁은 네 발 중 셋만 받쳐도 됨)
    /// - pet: 지금 팸 자리 (가까운 뛸 자리 먼저) · caps: 내 몸 어림 (툭툭이면 fitCaps 한 것)
    /// - floor(p): p 가 팸이 설 수 있는 바닥 칸이면 참 (앱: 길찾기 칸)
    /// - hop(takeoff, land): 뛰는 길에 벽·더 높은 것이 없으면 참
    /// - support(land, 몸 방향, 두드린 곳 곁인지): 면이 네 발을 받치고 다른 팸이 없으면 참 (앱은 스캔 그물로 봄 — 비싸므로 마지막에, 적게)
    static func plan(rect: Rect, aim: SIMD2<Float>, tap: SIMD2<Float>?, g: Float, pet: SIMD2<Float>, caps: [Cap],
                     floor: (SIMD2<Float>) -> Bool,
                     hop: (SIMD2<Float>, SIMD2<Float>) -> Bool,
                     support: (SIMD2<Float>, SIMD2<Float>, Bool) -> Bool,
                     tally: inout Tally) -> Plan? {
        // 1. 내려앉을 자리 후보: 면 안(6cm 안쪽), 겨눈 자리에서 reach 안, 가까운 차례
        let inset: Float = 0.06
        var spots: [SIMD2<Float>] = []
        let la = rect.local(aim)
        let n = Int(ceil(reach / grid))
        for i in -n...n {
            for j in -n...n {
                let l = SIMD2<Float>(la.x + Float(i) * grid, la.y + Float(j) * grid)
                guard abs(l.x) <= rect.half.x - inset, abs(l.y) <= rect.half.y - inset else { continue }
                let w = rect.world(l)
                guard simd_distance(w, aim) <= reach else { continue }
                spots.append(w)
            }
        }
        spots.sort { simd_distance($0, aim) < simd_distance($1, aim) }

        // 2. 자리마다 뛸 자리 (싼 검사 먼저). 점수: 겨눈 자리에 가까이 내려앉는 것 먼저, 그다음 팸에게 가까운 뛸 자리, 짧게 뜀
        struct Cand { var q: SIMD2<Float>; var w: SIMD2<Float>; var dir: SIMD2<Float>; var sc: Float }
        var cands: [Cand] = []
        var used = 0
        for w in spots {
            guard used < 60 else { break }
            if floor(w) { tally.floor += 1; continue }                         // 사각형 안이어도 실제로는 바닥 (고르지 않은 면)
            if depth(caps, w, 0.10 * g) > landClear { tally.body += 1; continue }
            used += 1
            tally.spots += 1
            for k in 0..<dirs {
                let a = 2 * Float.pi * Float(k) / Float(dirs)
                let d = SIMD2<Float>(sin(a), cos(a))                             // w 에서 바깥 쪽
                var q: SIMD2<Float>?
                var kk: Float = 0.10
                while kk <= maxLen + 1e-4 {
                    let p = w + d * kk
                    if floor(p) { q = p; break }
                    kk += march
                }
                guard let qq = q, kk >= minLen(g) else { tally.noFloor += 1; continue }
                guard depth(caps, qq, 0.09 * g) <= -0.01, jumpClear(caps, from: qq, land: w, g: g) else { tally.body += 1; continue }
                let sc = 2.0 * simd_distance(w, aim) + 0.6 * simd_distance(qq, pet) + 0.3 * kk
                cands.append(Cand(q: qq, w: w, dir: -d, sc: sc))
            }
        }
        cands.sort { $0.sc < $1.sc }
        // 3. 비싼 검사 (가림·면 받침) 는 점수 차례로 적게
        var tried = 0
        var badSpots: [SIMD2<Float>] = []
        for c in cands {
            guard tried < 40 else { break }
            if badSpots.contains(where: { simd_distance($0, c.w) < 0.01 }) { continue }
            tried += 1
            guard hop(c.q, c.w) else { tally.path += 1; continue }
            let nearTap = tap.map { simd_distance($0, c.w) < 0.15 } ?? false
            guard support(c.w, c.dir, nearTap) else { tally.surface += 1; badSpots.append(c.w); continue }
            return Plan(takeoff: c.q, land: c.w)
        }
        return nil
    }

    /// 네 발 자리 (가운데에서 몸 방향 앞뒤 0.13g, 옆 0.06g) — support 가 쓰는 점
    static func paws(_ w: SIMD2<Float>, dir: SIMD2<Float>, g: Float) -> [SIMD2<Float>] {
        let sd = SIMD2<Float>(dir.y, -dir.x)
        return [w + dir * (0.13 * g), w - dir * (0.13 * g), w + sd * (0.06 * g), w - sd * (0.06 * g)]
    }
}
