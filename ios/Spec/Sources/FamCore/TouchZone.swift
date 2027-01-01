import Foundation
import simd

/// 0.14.36 손·빗이 몸에 닿았는지 (형선님 12/22 '샴 빗질 영역이 이상해 — 몸이 아니라 다리 쪽을 쓰다듬어야 된다').
///
/// 까닭: 전엔 팸 모델 좌표에서 '머리 점 8.5cm 안' · '엉덩이~가슴 선 9.8cm 안' 을 모든 종·모든 나이 같은 값으로 봤음.
/// 모델 좌표는 몸 크기(g)로 줄어드니, 6주 아기 고양이(크기 약 0.5)는 세계에서 등뼈 선 4.9cm 안이어야 닿음 — 그런데 손(손바닥 점)과
/// 손에 든 빗의 두께는 아기라고 줄지 않음. 몸 겉(등뼈 선 위 2cm)에 빗을 대면 손바닥은 그 위 5~6cm 라 등·옆구리에선 닿지 않고,
/// 몸 아래 다리 곁으로 손을 내려야 겨우 닿았음. 빗질이 되는지도 '빗이 팸 발밑 한 점에서 35cm 안'으로 따로 봐서 몸과 상관없었음.
/// 또 몸 굵기(9.8cm)는 말티즈 털 기준이라 털이 거의 없고 가는 샴·벵갈·닥스훈트는 몸 겉에서 5cm 넘게 떨어진 손도 닿은 셈이었음.
///
/// 방법: 몸통·머리 굵기를 그 종 몸 그물에서 잼(털 끝까지) — 모델 좌표라 나이에 따라 몸과 같이 줄고 늚.
/// 손·도구 두께는 세계 크기(m)로 따로 더함 (몸 크기로 나눠 모델 좌표로). 새 종도 몸 그물만 있으면 그대로 맞음.
/// 검사: FamCoreTests TouchZoneTests (여섯 종 × 몸 크기 0.35~1.0 — 빗을 든 손을 몸 겉에 대면 닿고, 12cm 떨어지면 안 닿음)
public struct TouchZone: Sendable {
    /// 몸통 겉(털 끝)까지 거리 — 엉덩이~가슴 뼈 선에서 (모델 좌표, 다 큰 몸)
    public let bodyR: Float
    /// 머리 겉(털 끝)까지 거리 — 머리 점(head 뼈 + headOff)에서
    public let headR: Float
    /// 머리 점: head 뼈 자리에서 이만큼 (뼈 좌표)
    public static let headOff = SIMD3<Float>(0, 0.02, 0.03)
    /// 손이 몸 겉에 닿았을 때 손 점(손바닥·손가락 마디)이 털 끝에서 떨어져 있을 수 있는 거리 (세계, m)
    public static let handPad: Float = 0.02
    /// 손에 빗·물티슈 같은 도구를 들었을 때 더 (빗 몸 두께 + 솔 — 손바닥이 그만큼 더 떨어짐)
    public static let toolPad: Float = 0.03

    public init(bodyR: Float, headR: Float) { self.bodyR = bodyR; self.headR = headR }

    /// 몸 그물에서 잼. dom: 점마다 무게가 가장 큰 뼈, torso: 그 뼈가 몸통(엉덩이·허리·가슴과 등 덧뼈)인지, head: 머리 뼈 번호
    public static func measure(pos: [SIMD3<Float>], fur: [Float], dom: [Int], torso: (Int) -> Bool, head: Int,
                               root: SIMD3<Float>, chest: SIMD3<Float>, headP: SIMD3<Float>) -> TouchZone {
        var body: [Float] = [], hd: [Float] = []
        let ab = chest - root
        let hc = headP + headOff
        for v in 0..<min(pos.count, dom.count) {
            let f = v < fur.count ? fur[v] : 0
            if torso(dom[v]) {
                let t = simd_dot(pos[v] - root, ab) / max(1e-8, simd_dot(ab, ab))
                guard t > 0.1 && t < 0.9 else { continue }
                let c = root + ab * t
                let hangs = pos[v].y < c.y - 0.03          // 0.15.0 배·가슴 밑으로 늘어진 긴 털(코카 장식털)은 몸 굵기가 아님 — 넣으면 등에서 12cm 떨어진 손도 닿은 것이 됨
                if !hangs { body.append(simd_distance(pos[v], c) + f) }
            } else if dom[v] == head {
                hd.append(simd_distance(pos[v], hc) + f)
            }
        }
        func pct(_ a: [Float], _ q: Float, _ d: Float) -> Float {
            guard !a.isEmpty else { return d }
            let s = a.sorted(); return s[min(s.count - 1, Int(Float(s.count - 1) * q))]
        }
        // 몸통은 가장 굵은 쪽(가슴·엉덩이 둘레)까지 닿게 97 번째 (0.15.0 등·옆구리 점만 잼, 전 90), 머리는 주둥이 끝 같은 튀어나온 곳 빼고 85 번째
        return TouchZone(bodyR: pct(body, 0.97, 0.08), headR: pct(hd, 0.85, 0.06))
    }

    /// 모델 좌표 점 l 이 닿은 자리 (없으면 nil). a·b: 엉덩이·가슴 뼈 자리, hc: 머리 점, girth·headS: 지금 몸통·머리 굵기 배율(나이),
    /// g: 몸 크기(세계 m 를 모델 좌표로), pad: 손·도구 두께 (세계 m)
    public func region(_ l: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>, hc: SIMD3<Float>, girth: Float, headS: Float,
                       g: Float, pad: Float) -> String? {
        let gs = max(0.15, g)
        let dh = simd_distance(l, hc)
        if dh < headR * headS + pad / gs { return l.y < hc.y - 0.015 ? "chin" : "head" }
        let ab = b - a
        let t = min(1, max(0, simd_dot(l - a, ab) / max(1e-6, simd_dot(ab, ab))))
        let c = a + ab * t
        let db = simd_distance(l, c)
        guard db < bodyR * girth + pad / gs else { return nil }
        // 배는 몸 아래로 손이 들어갔을 때만 (0.10.0: 옆구리를 쓰다듬어도 배로 쳐서 매번 배를 보였음)
        return l.y > c.y + 0.01 ? "back" : (l.y < c.y - 0.03 ? "belly" : "side")
    }
}
