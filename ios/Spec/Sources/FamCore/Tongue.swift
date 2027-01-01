import Foundation
import simd

/// 0.14.87 혀 모양 (형선님 12/31 '혀를 길게 내밀 때 아래 입의 테두리가 혀 위로 겹쳐지네').
/// 전엔 납작한 공 하나를 입바닥 높이에 눕혀 앞으로만 밀어, 내민 혀가 아랫입술 테두리(입바닥보다 2~5mm 높음) 속을 지나가 테두리가 혀 위로 겹쳐 보였음.
/// 이제 혀는 휘는 판: 입 안에선 입바닥에 누웠다가 아랫입술 테두리를 타고 넘고, 나온 끝은 아래로 처짐. 테두리 높이는 종마다 몸 그물에서 잼
/// (종마다 적은 값 없음). 좌표는 모두 쉬는 자세 턱 뼈 좌표. tools/tongue.py 와 같은 셈.
struct TongueShape: Sendable {
    static let ns = 22, nc = 16                                 // 길이 마디, 둘레 점
    static var count: Int { (ns + 1) * nc }

    /// 아랫입술 테두리 옆모습 (z0 부터 dz 칸마다 가장 높은 살, 살이 없는 칸은 -9)
    struct Rim: Sendable { var z0: Float; var dz: Float; var h: [Float] }

    let p: SIMD3<Float>, s: SIMD3<Float>                         // 혀 가운데, 반지름 (폭·두께·길이의 반)
    let floorTop: Float, lipFront: Float
    let rim: Rim
    /// 0.15.0 혀뿌리가 목구멍 쪽으로 솟는 높이 (몸 파일 tongueArch, 0 = 평평): 크게 벌린 입에서 혀가 짧은 덩어리로 안 보이게. 0 보다 크면 뿌리 쪽 폭도 그대로 이어짐
    var arch: Float = 0

    /// jawV: 턱 뼈 무게가 반을 넘는 점들 (쉬는 자세)
    static func measure(_ jawV: [SIMD3<Float>], p: SIMD3<Float>, s: SIMD3<Float>) -> Rim {
        let dz = max(1e-4, s.z * 0.12)
        let near = jawV.filter { abs($0.x) < s.x * 1.1 && $0.z > p.z && $0.y > p.y - s.y * 2 }
        guard let far = near.map({ $0.z }).max() else { return Rim(z0: p.z, dz: dz, h: []) }
        var h = [Float](repeating: -9, count: min(200, Int((far - p.z) / dz) + 1))
        for v in near {
            let k = min(h.count - 1, Int((v.z - p.z) / dz))
            h[k] = max(h[k], v.y)
        }
        return Rim(z0: p.z, dz: dz, h: h)
    }

    /// 삼각형 (모양과 상관없이 같음)
    static func triangles() -> [UInt32] {
        var t: [UInt32] = []
        t.reserveCapacity(ns * nc * 6)
        for i in 0..<ns {
            for j in 0..<nc {
                let a = UInt32(i * nc + j), b = UInt32(i * nc + (j + 1) % nc)
                let c = a + UInt32(nc), d = b + UInt32(nc)
                t += [a, b, c, b, d, c]
            }
        }
        return t
    }

    /// 혀 값 tv (0 입 안 ~ 1 다 내밂)·턱 벌림 jaw (라디안) → 점·법선
    func build(tv tv0: Float, jaw: Float) -> (pos: [SIMD3<Float>], nrm: [SIMD3<Float>]) {
        let tv = min(1, max(0, tv0))
        let W = s.x, H = s.y, L = s.z
        let out = max(0, tv - 0.4) / 0.6                         // 내밀기는 0.4 넘어서부터 (하품 0.5 는 입 안에 누운 채)
        let up = min(1, tv * 2)
        let base = p.y + max(0, floorTop + H * 0.3 - p.y) * up
        let back = p.z - L
        let reach = max(0, lipFront + L * 0.75 - (p.z + L)) * out
        let total = 2 * L + reach
        var tops: [(z: Float, y: Float)] = []
        for (i, h) in rim.h.enumerated() where h > -1 {
            tops.append((rim.z0 + rim.dz * (Float(i) + 0.5), h + H * 1.15))
        }
        let half = rim.dz * 0.5
        // 가운데 선 높이: 입바닥, 테두리 살이 있는 곳은 그 위 (비탈 0.45 로 이어 오름)
        func yc(_ z: Float) -> Float {
            var y = base
            for t in tops { y = max(y, t.y - 0.45 * max(0, abs(z - t.z) - half)) }
            let k: Float = max(0, min(1, (back + L * 1.3 - z) / (L * 1.3)))
            return base + (y - base) * up + arch * k * k
        }
        let bend = out * min(0.95, 0.35 + 1.2 * max(0, jaw))      // 입술을 넘은 끝이 처지는 각
        let n = TongueShape.ns * 4
        let ds = total / Float(n)
        let over = rim.h.isEmpty ? lipFront : rim.z0 + rim.dz * Float(rim.h.count)
        var c = [SIMD2<Float>](repeating: .zero, count: n + 1)    // (z, y)
        c[0] = SIMD2<Float>(back, yc(back))
        var ang: Float = 0
        for i in 0..<n {
            let q = c[i]
            if q.x < over { ang = atan((yc(q.x + ds) - q.y) / ds) }
            else { ang = max(-bend, ang - bend * ds / (L * 0.75) * 1.6) }
            c[i + 1] = q + SIMD2<Float>(cos(ang), sin(ang)) * ds
        }
        for _ in 0..<3 {                                          // 모난 곳 고르기
            let b = c
            for i in 1..<n {
                let e: SIMD2<Float> = b[i - 1] + b[i + 1]
                c[i] = (e + b[i] * 2) / 4
            }
        }
        let nc = TongueShape.nc, ns = TongueShape.ns
        var pos: [SIMD3<Float>] = []
        pos.reserveCapacity(TongueShape.count)
        for i in 0...ns {
            let u: Float = 0.5 - 0.5 * cos(Float.pi * Float(i) / Float(ns))      // 양 끝에 촘촘히
            let f = u * Float(n)
            let k = min(n - 1, Int(f))
            let m: SIMD2<Float> = c[k] + (c[k + 1] - c[k]) * (f - Float(k))
            var t: SIMD2<Float> = c[min(n, k + 3)] - c[max(0, k - 2)]
            t /= max(1e-9, simd_length(t))
            let x = 2 * u - 1
            let e: Float = x < 0 ? (arch > 0 ? 5 : 2) : 2 + 1.2 * out              // 나온 혀 끝은 뾰족하지 않고 둥글넓적하게
            let w = pow(max(0, 1 - pow(abs(x), e)), 1 / e)
            let th = max(0, 1 - x * x).squareRoot()
            for j in 0..<nc {
                let a = 2 * Float.pi * Float(j) / Float(nc)
                let cx = cos(a), sy = sin(a)
                var yy = H * th * sy
                if sy > 1e-6 { yy -= H * 0.30 * out * th * exp(-(cx / 0.22) * (cx / 0.22)) }      // 가운데 얕은 골
                pos.append(SIMD3<Float>(W * w * cx, m.y + yy * t.x, m.x - yy * t.y))
            }
        }
        var nrm = [SIMD3<Float>](repeating: .zero, count: pos.count)
        for i in 0..<ns {
            for j in 0..<nc {
                let a = i * nc + j, b = i * nc + (j + 1) % nc, d = a + nc, e = b + nc
                let f1 = simd_cross(pos[b] - pos[a], pos[d] - pos[a])
                let f2 = simd_cross(pos[e] - pos[b], pos[d] - pos[b])
                nrm[a] += f1; nrm[b] += f1 + f2; nrm[d] += f1 + f2; nrm[e] += f2
            }
        }
        for i in nrm.indices {
            let l = simd_length(nrm[i])
            nrm[i] = l > 1e-14 ? nrm[i] / l : SIMD3<Float>(0, 0, 1)
        }
        for j in 0..<nc { nrm[j] = SIMD3<Float>(0, 0, -1) }
        return (pos, nrm)
    }
}
