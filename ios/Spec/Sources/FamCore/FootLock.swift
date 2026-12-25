import Foundation
import simd

/// 0.14.6 발 고정 + 다리 IK (강아지·고양이 모두, 비전 앱 Dog 가 씀 — 계산만 여기 두어 자동 검사가 같은 함수를 검사함).
///
/// 까닭: 걸음 동작의 디딘 발은 동작 자료에서 정확히 '몸이 동작 빠르기로 곧게 나갈 때' 땅에 붙어 있음(0.14.5 분석 — 1% 안). 그런데 실제 몸은
/// ① 걸으며 돌고(초당 4.5 라디안까지) ② 비키기·밀림(poseGuard·turnClear·clearBody·slideAlongSolid)으로 옆으로도 나가고 ③ 발 박자는
/// 0.3~1.5배까지만 따라가, 그 차이만큼 디딘 발이 바닥을 미끄러졌음 (제자리에서 몸만 돌거나 밀려도 네 발이 같이 미끄러짐).
///
/// 방법: 동작이 설명하지 못한 몸 움직임만 발이 받음 — 동작 자체를 바꾸지 않으므로 몸이 가만있으면(제자리 동작 포함) 결과는 전과 똑같음.
/// · 걸음(loco): 디딘 발(바닥 위 3mm 밑으로 내려온 발)의 세계 자리를 그대로 붙잡고, 발이 들릴 때(6mm 위)까지 둠. 떨어진 만큼은
///   두 마디 IK(어깨·팔꿈치·손목, 뒷다리는 엉덩이·무릎·발목)로 다리를 굽혀·펴 채움. 디딜 땐 그동안 밀린 쪽 반대로 미리 내디뎌(lead)
///   디딘 동안 가운데를 지나게 함 (안 그러면 돌며 걸을 때 디딘 끝 무렵 한도에 닿아 다시 미끄러짐)
/// · 서 있음(still): 디딘 발은 동작이 움직인 만큼만 따라감(기지개처럼 일부러 발을 옮기는 동작은 그대로). 몸이 돌거나 밀려 발이
///   2.2cm(다리 크기 비례) 넘게 어긋나면 그 발을 0.17초 동안 살짝 들어(1.8cm) 옮겨 디딤 — 두 발까지 함께, 같은 쪽·같은 앞뒤 두 발은 같이 안 듦
/// · 끔(off): 뛰기·들림·떨어짐·덮치기·캣휠·자세 바꾸는 중·앉고 누운 자세 — 어긋남을 0.1초 남짓에 0으로 되돌림
/// 한도: 어긋남 4cm(다리 크기 비례), 다리를 원래보다 더 펴야 하면 99.5% 폄까지만 (발이 공중에 뜨지 않게 — 그 너머는 그만큼 미끄러짐)
struct FootLock {
    enum Mode: Sendable { case off, loco, still }

    struct Leg: Sendable {
        var o = SIMD3<Float>.zero          // 손목(발)을 옮길 만큼 (개 기준, 성견 단위 × 나이 비율 — fk 좌표)
        var planted = false
        var W = SIMD3<Float>.zero          // 디딘 발 세계 자리
        var aPrev = SIMD3<Float>.zero
        var have = false
        var stepT: Float = -1              // 서 있을 때 옮겨 딛는 중 (0~1), 아니면 -1
        var o0 = SIMD3<Float>.zero
        var vo = SIMD3<Float>.zero         // 디딘 동안 어긋남이 늘어난 빠르기 (lead 에 씀)
        var Ts: Float = 0.3                // 한 번 딛는 시간 (최근 값)
        var tPl: Float = 0
        var lead = SIMD3<Float>.zero
    }

    static let lo: Float = 0.003, hi: Float = 0.006        // 디딤·들림 높이 (× 다리 크기)
    static let cap: Float = 0.04                           // 어긋남 한도
    static let stepAt: Float = 0.022, stepDur: Float = 0.17, stepLift: Float = 0.018
    static let reach: Float = 0.995

    var legs = [Leg](repeating: Leg(), count: 4)
    private var prevP = SIMD3<Float>.zero, prevQ = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), prevG: Float = 0, hasPrev = false

    mutating func reset() {
        for k in 0..<4 { legs[k].o = .zero; legs[k].planted = false; legs[k].stepT = -1; legs[k].have = false }
    }

    private static func ease(_ t: Float) -> Float { let c = min(1, max(0, t)); return c * c * (3 - 2 * c) }
    private static func flat(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3<Float>(v.x, 0, v.z) }

    /// 한 화면. pos·rot·g: 몸(엔티티) 자리·돌림·크기. paws: 동작대로 둔 발바닥 넷(앞왼·앞오·뒤왼·뒤오, fk 좌표 — 땅 맞춤 lift 포함, y 가 바닥 위 높이).
    /// u: 다리 크기(Growth.legY). 돌려주는 것: 발마다 손목을 옮길 만큼 (fk 좌표)
    mutating func step(dt: Float, pos p: SIMD3<Float>, rot q: simd_quatf, g: Float, paws a: [SIMD3<Float>], mode: Mode, u: Float) -> [SIMD3<Float>] {
        if hasPrev {
            let ang = 2 * acos(min(1, abs(simd_dot(prevQ.vector, q.vector))))
            if simd_length(p - prevP) > 0.3 || ang > 0.8 || abs(g - prevG) > 0.05 { reset() }    // 순간 이동·크기 바뀜
        }
        prevP = p; prevQ = q; prevG = g; hasPrev = true
        let gs = max(1e-4, g)
        func toW(_ l: SIMD3<Float>) -> SIMD3<Float> { p + q.act(l * gs) }
        func toL(_ w: SIMD3<Float>) -> SIMD3<Float> { q.inverse.act(w - p) / gs }
        let cap = Self.cap * u, lo = Self.lo * u, hi = Self.hi * u
        for k in 0..<4 {
            var L = legs[k]
            let ak = a[k]
            if mode == .off {
                L.o *= exp(-12 * dt); L.planted = false; L.stepT = -1; L.aPrev = ak; L.have = true
                legs[k] = L; continue
            }
            let h = ak.y
            var ld = Self.flat(-L.vo * (mode == .loco ? L.Ts : 0.25) * 0.5)
            let nl = simd_length(ld)
            if nl > 0.8 * cap { ld *= 0.8 * cap / nl }
            L.lead = ld
            if !L.planted && L.stepT < 0 { L.vo *= exp(-2 * dt) }
            if L.stepT < 0 {
                if L.planted && h > hi {
                    L.planted = false
                    L.Ts += (min(1, max(0.08, L.tPl)) - L.Ts) * 0.5
                } else if !L.planted && h < lo {
                    L.planted = true; L.tPl = 0
                    L.W = toW(ak + Self.flat(L.o))
                }
            }
            if L.stepT >= 0 {
                L.stepT += dt / Self.stepDur
                let sg = min(1, L.stepT)
                L.o = L.o0 + (L.lead - L.o0) * Self.ease(sg)
                L.o.y = Self.stepLift * u * sin(.pi * sg)
                if sg >= 1 {
                    L.stepT = -1; L.o = L.lead; L.planted = h < hi
                    if L.planted { L.W = toW(ak + L.o); L.tPl = 0 }
                }
            } else if L.planted {
                var Ww = L.W
                if mode == .still && L.have { Ww += Self.flat(q.act((ak - L.aPrev) * gs)) }     // 동작이 발을 옮긴 만큼은 따라감
                var o = Self.flat(toL(Ww) - ak)
                let n = simd_length(o)
                if n > cap { o *= cap / n; Ww = toW(ak + o) }
                if dt > 0 { L.vo += ((o - L.o) / dt - L.vo) * min(1, dt * 6) }
                L.tPl += dt
                L.o = o; L.W = Ww
            } else {
                L.o = L.lead + (L.o - L.lead) * exp(-16 * dt)
            }
            L.aPrev = ak; L.have = true
            legs[k] = L
        }
        if mode == .still {
            var busy = (0..<4).filter { legs[$0].stepT >= 0 }
            if busy.count < 2 {
                let cand = (0..<4).filter { legs[$0].planted && legs[$0].stepT < 0 }
                    .map { (simd_length(legs[$0].o - legs[$0].lead), $0) }
                    .sorted { $0.0 > $1.0 }
                for (n, k) in cand {
                    if n < Self.stepAt * u { break }
                    if busy.contains(where: { $0 % 2 == k % 2 || $0 / 2 == k / 2 }) { continue }
                    legs[k].stepT = 0; legs[k].o0 = Self.flat(legs[k].o); legs[k].planted = false
                    busy.append(k)
                    if busy.count >= 2 { break }
                }
            }
        }
        return legs.map { $0.o }
    }

    /// 다리가 닿지 못하게 줄인 어긋남을 받아들임 (디딘 발은 그 자리로 다시 붙잡음 — 줄어든 만큼은 미끄러짐)
    mutating func accept(_ offs: [SIMD3<Float>], pos p: SIMD3<Float>, rot q: simd_quatf, g: Float, paws a: [SIMD3<Float>]) {
        for k in 0..<4 where simd_length(offs[k] - legs[k].o) > 1e-7 {
            legs[k].o = offs[k]
            if legs[k].planted { legs[k].W = p + q.act((a[k] + offs[k]) * max(1e-4, g)) }
        }
    }

    // MARK: 다리 IK

    /// a → b 로 돌리는 가장 짧은 돌림
    static func fromTo(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> simd_quatf {
        let la = simd_length(a), lb = simd_length(b)
        guard la > 1e-8, lb > 1e-8 else { return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
        let x = a / la, y = b / lb
        let d = simd_dot(x, y)
        if d < -0.9999 {
            var ax = simd_cross(x, SIMD3<Float>(1, 0, 0))
            if simd_length(ax) < 1e-4 { ax = simd_cross(x, SIMD3<Float>(0, 1, 0)) }
            return simd_quatf(angle: .pi, axis: simd_normalize(ax))
        }
        let c = simd_cross(x, y)
        return simd_normalize(simd_quatf(ix: c.x, iy: c.y, iz: c.z, r: 1 + d))
    }

    /// 다리가 닿는 데까지만 (어깨·엉덩이 T0 에서 손목 T2 + o 까지가 원래 길이 또는 다 편 길이의 reach 배를 넘지 않게 o 를 줄임)
    static func reachLimit(_ T0: SIMD3<Float>, _ T1: SIMD3<Float>, _ T2: SIMD3<Float>, _ o: SIMD3<Float>) -> SIMD3<Float> {
        let v = T2 - T0
        let full = simd_length(T1 - T0) + simd_length(T2 - T1)
        let dm = max(simd_length(v), reach * full)
        if simd_length(v + o) <= dm { return o }
        let A = simd_dot(o, o), B = 2 * simd_dot(v, o), C = simd_dot(v, v) - dm * dm
        guard A > 1e-12 else { return .zero }
        let s = (-B + sqrt(max(0, B * B - 4 * A * C))) / (2 * A)
        return o * max(0, min(1, s))
    }

    /// 발을 위로 얼마까지 올려도 팔꿈치·무릎 안쪽 각이 foldMin 아래로 접히지 않는지 (fk 좌표). 이미 그보다 접힌 자세면 0 — 다리를 더 접지 않음
    static let foldMin: Float = 35 * .pi / 180
    static func foldRoom(_ T0: SIMD3<Float>, _ T1: SIMD3<Float>, _ T2: SIMD3<Float>) -> Float {
        let a = simd_length(T1 - T0), b = simd_length(T2 - T1)
        let v = T2 - T0, d2 = simd_dot(v, v)
        let m2 = min(d2, a * a + b * b - 2 * a * b * cos(foldMin))
        let D = v.y * v.y - (d2 - m2)
        if v.y >= 0 || D <= 0 { return .greatestFiniteMagnitude }                      // 올려도 어깨 쪽으로 더 가까워지지 않음
        return max(0, -v.y - sqrt(D))
    }

    /// 두 마디 IK: 어깨 T0·팔꿈치 T1·손목 T2 를 손목이 t 에 오게 (원래 굽은 쪽으로 굽힘).
    /// 돌려주는 것: qa 첫 마디에 더할 세계 돌림, qb 둘째 마디에 (qa 다음에) 더할 세계 돌림
    static func twoBone(_ T0: SIMD3<Float>, _ T1: SIMD3<Float>, _ T2: SIMD3<Float>, _ t: SIMD3<Float>) -> (simd_quatf, simd_quatf) {
        let one = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        let L1 = simd_length(T1 - T0), L2 = simd_length(T2 - T1)
        let v = t - T0
        let lv = simd_length(v)
        guard lv > 1e-6, L1 > 1e-6, L2 > 1e-6 else { return (one, one) }
        let d = min(max(lv, abs(L1 - L2) + 1e-4), L1 + L2 - 1e-4)
        let ah = v / lv
        let e = T1 - T0
        var pp = e - simd_dot(e, ah) * ah                       // 굽는 쪽 (원래 팔꿈치 쪽)
        if simd_length(pp) < 1e-6 {
            let s = simd_cross(ah, e)
            pp = simd_cross(simd_length(s) > 1e-6 ? s : simd_cross(ah, SIMD3<Float>(1, 0, 0)), ah)
            if simd_length(pp) < 1e-6 { pp = simd_cross(simd_cross(ah, SIMD3<Float>(0, 0, 1)), ah) }
        }
        let ph = simd_normalize(pp)
        let x = (L1 * L1 - L2 * L2 + d * d) / (2 * d)
        let y = sqrt(max(0, L1 * L1 - x * x))
        let E = T0 + ah * x + ph * y
        let qa = fromTo(e, E - T0)
        let w = qa.act(T2 - T1)
        let qb = fromTo(w, (T0 + ah * d) - E)
        return (qa, qb)
    }

    /// 다리마다 손목을 offs 만큼 옮기도록 지역 돌림(q)을 고침. starts: 다리 첫 마디 번호(둘째·손목은 +1·+2),
    /// parent: 뼈마다 부모 (부모 번호가 늘 더 작음), T: q 로 구한 뼈 자리(fk). 손목(발) 세계 돌림은 그대로 둠.
    /// 돌려주는 것: 실제로 쓴 어긋남 (다리가 닿는 데까지로 줄인 것)
    /// tips (0.14.11): 손목 뼈 자리 → 발바닥 (fk 좌표, 다리마다). 주면 손목(발목) 뼈도 둘째 마디가 돈 만큼의 반(hockShare)을 함께 돌고,
    /// 발바닥은 그대로 목표에 오게 손목 자리를 다시 맞춤. 0.14.6 은 손목 세계 돌림을 그대로 둬 둘째 마디가 돈 만큼(제자리 돌기에서 뒷다리가
    /// 옆으로 20° 남짓) 모두 발목 한 곳에서 꺾였고, 그 자리 살이 접혀 코카·말티즈 뒷다리 아랫부분이 갑자기 가늘어 보였음
    static let hockShare: Float = 0.5
    @discardableResult
    static func solve(_ q: inout [simd_quatf], parent: [Int], T: [SIMD3<Float>], starts: [Int], offs: [SIMD3<Float>], tips: [SIMD3<Float>] = []) -> [SIMD3<Float>] {
        var used = offs
        var Wq = [simd_quatf](repeating: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), count: q.count)
        for i in 0..<q.count { Wq[i] = parent[i] < 0 ? q[i] : Wq[parent[i]] * q[i] }
        for (k, j0) in starts.enumerated() where k < offs.count {
            let j1 = j0 + 1, j2 = j0 + 2
            let o = reachLimit(T[j0], T[j1], T[j2], offs[k])
            used[k] = o
            if simd_length(o) < 1e-6 { continue }
            let one = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            var t = T[j2] + o, share = one
            if k < tips.count, simd_length(tips[k]) > 1e-6 {
                let P = T[j2] + tips[k] + o, d1 = T[j2] - T[j1]
                for _ in 0..<3 {
                    let (a, b) = twoBone(T[j0], T[j1], T[j2], t)
                    share = simd_slerp(one, fromTo(d1, (b * a).act(d1)), hockShare)
                    t = P - share.act(tips[k])
                }
            }
            let (qa, qb) = twoBone(T[j0], T[j1], T[j2], t)
            let pa = parent[j0]
            let Wpa = pa < 0 ? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) : Wq[pa]
            let R0 = simd_normalize(qa * Wq[j0])
            let R1 = simd_normalize(qb * qa * Wq[j1])
            q[j0] = simd_normalize(Wpa.inverse * R0)
            q[j1] = simd_normalize(R0.inverse * R1)
            q[j2] = simd_normalize(R1.inverse * (share * Wq[j2]))
        }
        return used
    }
}
