// 어나더 스페이스 Blanky.swift 에서 그대로 가져옴 (0.13.6): 그물·휘기·자세 계산(BK·BlankyMesh·BlankySkin·BKSkinJob·BlankyFigure).
// 바뀐 것은 이름뿐 — Geo→BKGeo, Tex→BKTex, Ink→BKInk, Sorting→BKSort, Worlds.safe→BKTex.safe (어나더 팸의 같은 이름과 겹치지 않게),
// 그물 폴더 model/ → Model/ (어나더 팸 CI 가 지우지 않는 폴더). 실외 무리는 WalkBlankys(WalkBlanky.swift) 가 맡음
import Foundation
import UIKit
import RealityKit
import simd

/// 블랭키씨 (Blanky C Works 캐릭터) — 테마마다 숨어 있는 이스터에그.
/// 모습(사용자 피규어 사진 기준): 머리부터 몸통까지 목·어깨·허리 없이 하나로 이어진 세로로 긴 알약(캡슐) 몸 — 머리 쪽이 조금 좁고
/// 배·엉덩이 쪽이 조금 넓음, 아래 끝은 다리로 좁아지며 이어짐. 몸 옆에서 바로 뻗어 나온 가늘고 긴 팔(무릎 아래까지), 몸 아래에서 바로 이어진
/// 가는 다리와 앞으로 뻗은 발. 마디가 드러나지 않음. 매트한 딥 다크 차콜, 머리 쪽 정면에 점 눈 둘 + 사이 작은 일자.
/// 배 가운데 앞뒤로 뚫린 세로 타원 구멍, 그 안에 떠 있는 빛 구슬 0~여러 개.
/// (0.5.46 첫 모습은 목·어깨·허리가 따로 있는 로봇 같은 모양이라 사진과 전혀 달랐음 → 0.5.47에서 몸통을 한 덩어리로 다시 만듦)
/// 움직임은 천천히 흐느적 (골반·등·고개가 느리게 기울고, 팔뚝이 한 박자 늦게 따라옴).
/// - 바깥(하늘 세계): BlankyCrowd — 세계마다 2~3명, 실제 크기(멀면 작게). 집(어느 방이든) 밖 1.5m 넘게만 다님(기준서 1·5-0)
/// - 실내(방 안): BlankyIndoor — 지금 방 하나에 1명, 방 크기에 맞춘 키 (카페·도시·전시관)
/// 그늘은 빛 계산 없이 그물 uv 에 미리 구운 밝기(차콜 그라데이션 그림)로 — 세계·방 안·흑백 어디서나 같은 질감. 선 그림은 흰 몸 + 외곽선

// MARK: - 공통 계산
@MainActor
enum BK {
    static func rx(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: [1, 0, 0]) }
    static func ry(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: [0, 1, 0]) }
    static func rz(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: [0, 0, 1]) }
    /// a - b 를 -π~π 로
    static func adiff(_ a: Float, _ b: Float) -> Float {
        var d = a - b
        while d > .pi { d -= 2 * .pi }
        while d < -.pi { d += 2 * .pi }
        return d
    }
    /// 0→1→0 부드러운 올림 (x0~x1 오름, x1~x2 머묾, x2~x3 내림)
    static func bump(_ x: Float, _ x0: Float, _ x1: Float, _ x2: Float, _ x3: Float) -> Float {
        func ss(_ v: Float) -> Float { let c = min(1, max(0, v)); return c * c * (3 - 2 * c) }
        if x < x0 || x > x3 { return 0 }
        if x < x1 { return ss((x - x0) / max(1e-3, x1 - x0)) }
        if x <= x2 { return 1 }
        return 1 - ss((x - x2) / max(1e-3, x3 - x2))
    }
    /// 배 구멍 속 빛: 모두 하나씩 (빛깔만 저마다)
    static func orbCount<G: RandomNumberGenerator>(_ g: inout G) -> Int { 1 }
}

// MARK: - 그물
/// 블랭키씨 모양 (키 1 기준 — 엔티티 크기로 키를 맞춤).
/// 몸·팔·다리·손·발이 하나로 이어진 매끈한 껍데기(Resources/model/blanky_mesh.bin)를 씀 — 사용자가 준 정면 그림에서 줄마다 잰 윤곽으로
/// 몸통(구멍 포함)·팔·다리를 부드럽게 녹여 붙인 모양을 앱 밖(tools 의 계산)에서 한 번 만들어 둔 것. 0.5.48 까지는 몸통과 팔다리를 따로 만들어
/// 붙여 이음매(구분선)가 보였고 어깨 비탈 옆이 불룩했음.
/// 껍데기 점마다 '어느 팔다리를 얼마나 따르는지'(무게)가 있어, 팔다리를 휘면 그 곡선을 따라 점이 옮겨 감 (마디 없이 둥글게 휨, 이음매 없음).
/// 팔다리를 전혀 따르지 않는 점(몸 대부분)은 움직이지 않는 그물 하나로 모든 블랭키씨가 같이 씀
@MainActor
enum BlankyMesh {
    static let hipY: Float = 0.44                               // 엉덩이 마디 (다리 뿌리, 몸 아래 끝 0.40 위)
    static let legX: Float = 0.0455                             // 다리 가운데
    static let armRoot = SIMD2<Float>(0.046, 0.765)             // 팔 뿌리 (어깨 비탈 속 — 바닥에서)
    static let hollowY: Float = 0.199                           // 배 구멍 가운데 (등뼈 = 엉덩이 마디 기준, 바닥에서 0.639)
    // 머리 (눈·일자를 앞면에 붙일 때만 씀 — 껍데기와 같은 식): 0.5.66 부터 사진처럼 둥근 기둥 머리에 반구 꼭대기.
    // 반지름 headR, 앞뒤 = 좌우의 0.98배, 단면 초타원 2.4제곱 (0.5.65 까지: 반폭 0.0645, 앞뒤 0.059, 3제곱 — 앞뒤가 납작했음)
    static let headR: Float = 0.0635                            // 0.5.67: 0.07 은 머리가 몸통만큼 커 무거워 보였음 (사진: 머리 폭 ≈ 배 폭의 3/4)
    static let bodyPow: Float = 2.4
    // 팔: 뿌리에서 손목까지 길이 s 마다 몸 바깥쪽 기울기(라디안) — 그림처럼 어깨 비탈을 따라 벌어졌다 손 쪽에서 살짝 안으로 (껍데기 계산과 같은 표)
    static let armLen: Float = 0.357
    static let armS: [Float] = [0, 0.072, 0.176, 0.227, 0.277, 0.317, 0.357]
    static let armTh: [Float] = [0.44, 0.355, 0.31, 0.225, 0.115, 0.065, 0.03]
    static let legLen: Float = 0.405
    static let thigh: Float = 0.21, shin: Float = 0.23           // 앉기 계산용 (무릎이 휘는 곳 가운데까지 / 그 아래 발바닥까지)
    /// 앉을 때 엉덩이 마디를 앉는 면보다 이만큼 위에 (키 1 기준). 껍데기에서 잰 값: 엉덩이(움직이지 않는 몸) 아래 끝 0.425 (0.5.67 껍데기; 0.5.66 0.4287, 0.5.65 까지 0.432),
    /// 눕힌 허벅지 아랫면은 마디에서 0.035~0.043 아래. 0.5.63 0.045 는 엉덩이가 떴고, 0.5.64 0.012 는 허벅지가 파묻혔음 →
    /// 엉덩이를 면에 닿게 두고, 면 아래로 내려가는 허벅지 살은 Pose.seatY 로 면 위에 눌러 폄 (앉은 사람 허벅지가 눌려 펴지듯)
    static let sitOn: Float = 0.0115
    static let M = 24                                            // 팔다리 곡선 점 수

    static func lerp(_ t: [(Float, Float)], _ y: Float) -> Float {
        guard let f = t.first, let l = t.last else { return 0 }
        if y <= f.0 { return f.1 }
        if y >= l.0 { return l.1 }
        var i = 0
        while i + 1 < t.count && t[i + 1].0 < y { i += 1 }
        let a = t[i], b = t[i + 1]
        return a.1 + (b.1 - a.1) * (y - a.0) / max(1e-6, b.0 - a.0)
    }
    static func lerp(_ xs: [Float], _ vs: [Float], _ x: Float) -> Float {
        if x <= xs[0] { return vs[0] }
        var i = 0
        while i + 2 < xs.count && xs[i + 1] < x { i += 1 }
        return vs[i] + (vs[i + 1] - vs[i]) * min(1, (x - xs[i]) / max(1e-6, xs[i + 1] - xs[i]))
    }
    static func ss(_ t: Float) -> Float { let c = min(1, max(0, t)); return c * c * (3 - 2 * c) }
    /// 머리 앞면 깊이 (정면 x, y) — 껍데기 계산(tools 의 거리장)과 같은 식 (눈 자리에서 0.01mm 안으로 맞춰 봄)
    static func zf(_ x: Float, _ y: Float) -> Float {
        let y0 = 1 - headR
        let w = y <= y0 ? headR : sqrt(max(0, headR * headR - (y - y0) * (y - y0)))
        guard w > 1e-6 else { return 0 }
        let d = 0.98 * w
        return d * pow(max(0, 1 - pow(abs(x / w), bodyPow)), 1 / bodyPow)
    }

    static let light = simd_normalize(SIMD3<Float>(0.35, 0.85, 0.45))
    /// 빛 받는 정도 (몸 기준 법선) — 움직이지 않는 그물과 휘는 그물이 같은 식이어야 이음매가 안 보임
    nonisolated static func shadeOf(_ n: SIMD3<Float>, _ lt: SIMD3<Float>) -> Float {
        let x = max(0, (simd_dot(n, lt) + 0.4) / 1.4)
        return min(0.98, max(0.02, 0.14 + 0.86 * x * sqrt(sqrt(x))))
    }
    static func shade(_ n: SIMD3<Float>) -> Float { shadeOf(n, light) }

    /// 팔다리 곡선 (뿌리 기준 M+1 점의 자리·돌림). f: 뿌리에서 앞으로, o: 몸 바깥으로, bend: 팔꿈치(앞으로)·무릎(뒤로) 굽힘, twist: 굽는 면 돌림.
    /// 굽힘은 한 점이 아니라 구간(팔 0.13~0.23 — 팔이 몸에서 떨어져 나오는 곳 아래, 다리 0.14~0.28)에 나눠 둥글게
    static func frames(arm: Bool, side: Float, f: Float, o: Float, bend: Float, twist: Float) -> ([SIMD3<Float>], [simd_float3x3]) {
        let L = arm ? armLen : legLen
        let base = simd_quatf(angle: side * o, axis: [0, 0, 1]) * simd_quatf(angle: -f, axis: [1, 0, 0]) * simd_quatf(angle: side * twist, axis: [0, 1, 0])
        var P: [SIMD3<Float>] = [], R: [simd_float3x3] = []
        P.reserveCapacity(M + 1); R.reserveCapacity(M + 1)
        var p = SIMD3<Float>(0, 0, 0)
        var prev = SIMD3<Float>(0, -1, 0)
        for i in 0...M {
            let s = L * Float(i) / Float(M)
            let q: simd_quatf
            if arm {
                q = base * simd_quatf(angle: side * lerp(armS, armTh, s), axis: [0, 0, 1]) * simd_quatf(angle: -bend * ss((s - 0.13) / 0.10), axis: [1, 0, 0])
            } else {
                q = base * simd_quatf(angle: bend * ss((s - 0.14) / 0.14), axis: [1, 0, 0])
            }
            let m = simd_matrix3x3(q)
            let d = m * SIMD3<Float>(0, -1, 0)
            if i > 0 { p += (prev + d) * (0.5 * L / Float(M)) }
            prev = d
            P.append(p); R.append(m)
        }
        return (P, R)
    }
    static let limbArm: [Bool] = [true, true, false, false]
    static let limbSide: [Float] = [1, -1, 1, -1]
    /// 팔다리 뿌리 (등뼈·골반 기준 = 엉덩이 마디 원점)
    static func limbRoot(_ k: Int) -> SIMD3<Float> {
        limbArm[k] ? SIMD3<Float>(limbSide[k] * armRoot.x, armRoot.y - hipY, 0) : SIMD3<Float>(limbSide[k] * legX, 0, 0)
    }

    /// 껍데기 (모든 블랭키씨가 같이 씀)
    final class Skin {
        let still: MeshResource                     // 움직이지 않는 몸 (등뼈 기준)
        let stillPos: [SIMD3<Float>], stillNrm: [SIMD3<Float>], stillIdx: [UInt32]
        let face: MeshResource
        // 휘는 쪽 (점마다)
        let idx: [UInt32]
        let limb: [Int8]                            // -1 몸만, 0 왼팔·1 오른팔·2 왼다리·3 오른다리
        let w: [Float]                              // 그 팔다리를 따르는 정도
        let seg: [Int32], segT: [Float]             // 곡선 칸 번호·사이
        let rel: [SIMD3<Float>], nrm: [SIMD3<Float>]    // 몸 기준 자리·법선 (등뼈 원점)
        let loc: [SIMD3<Float>], locN: [SIMD3<Float>]   // 쉬는 곡선 기준 자리·법선
        init(still: MeshResource, stillPos: [SIMD3<Float>], stillNrm: [SIMD3<Float>], stillIdx: [UInt32], face: MeshResource, idx: [UInt32], limb: [Int8], w: [Float],
             seg: [Int32], segT: [Float], rel: [SIMD3<Float>], nrm: [SIMD3<Float>], loc: [SIMD3<Float>], locN: [SIMD3<Float>]) {
            self.still = still; self.stillPos = stillPos; self.stillNrm = stillNrm; self.stillIdx = stillIdx; self.face = face
            self.idx = idx; self.limb = limb; self.w = w; self.seg = seg; self.segT = segT; self.rel = rel; self.nrm = nrm; self.loc = loc; self.locN = locN
        }
    }
    private static var skinCache: Skin?
    private static var tried = false
    static var skin: Skin? {
        if !tried { tried = true; skinCache = load() }
        return skinCache
    }

    /// 곡선 칸 사이 자리·돌림 (쉬는 곡선과 지금 곡선 모두 같은 식)
    static func at(_ P: [SIMD3<Float>], _ R: [simd_float3x3], _ i: Int, _ t: Float) -> (SIMD3<Float>, simd_float3x3) {
        let p = P[i] + (P[i + 1] - P[i]) * t
        let a = R[i], b = R[i + 1]
        return (p, simd_float3x3(a.columns.0 + (b.columns.0 - a.columns.0) * t, a.columns.1 + (b.columns.1 - a.columns.1) * t, a.columns.2 + (b.columns.2 - a.columns.2) * t))
    }

    /// 그물은 앱 안 model/ 에 (tex/ 는 빌드할 때 지우고 새로 만드는 폴더라 0.5.50에 넣었더니 지워져 블랭키씨가 안 나왔음)
    private static func load() -> Skin? {
        guard let url = Bundle.main.url(forResource: "blanky_mesh", withExtension: "bin", subdirectory: "Model"),
              let data = try? Foundation.Data(contentsOf: url), data.count > 20 else { return nil }
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Skin? in
            guard raw.count > 20, raw.load(fromByteOffset: 0, as: UInt32.self) == 0x314D_4B42 else { return nil }     // 'BKM1'
            func u32(_ o: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))) }
            func f32(_ o: Int) -> Float { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))) }
            let ns = u32(4), fs = u32(8), nd = u32(12), fd = u32(16)
            var o = 20
            guard raw.count >= 20 + ns * 24 + fs * 12 + nd * 36 + fd * 12 else { return nil }
            let off = SIMD3<Float>(0, hipY, 0)
            var sp: [SIMD3<Float>] = [], sn: [SIMD3<Float>] = []
            sp.reserveCapacity(ns); sn.reserveCapacity(ns)
            for _ in 0..<ns {
                sp.append(SIMD3<Float>(f32(o), f32(o + 4), f32(o + 8)) - off)
                sn.append(SIMD3<Float>(f32(o + 12), f32(o + 16), f32(o + 20)))
                o += 24
            }
            var si: [UInt32] = []
            si.reserveCapacity(fs * 3)
            for _ in 0..<(fs * 3) { si.append(UInt32(u32(o))); o += 4 }
            // 쉬는 자세 곡선
            var restP: [[SIMD3<Float>]] = [], restR: [[simd_float3x3]] = []
            for k in 0..<4 {
                let (P, R) = frames(arm: limbArm[k], side: limbSide[k], f: 0, o: 0, bend: 0, twist: 0)
                restP.append(P); restR.append(R)
            }
            var lim: [Int8] = [], ww: [Float] = [], sg: [Int32] = [], st: [Float] = []
            var rl: [SIMD3<Float>] = [], rn: [SIMD3<Float>] = [], lc: [SIMD3<Float>] = [], ln: [SIMD3<Float>] = []
            for _ in 0..<nd {
                let p = SIMD3<Float>(f32(o), f32(o + 4), f32(o + 8)) - off
                let n = SIMD3<Float>(f32(o + 12), f32(o + 16), f32(o + 20))
                let k = Int(f32(o + 24).rounded()), s = f32(o + 28), wv = f32(o + 32)
                o += 36
                rl.append(p); rn.append(n)
                if k >= 0 && k < 4 && wv > 0 {
                    let L = limbArm[k] ? armLen : legLen
                    let u = min(Float(M), max(0, s / L * Float(M)))
                    let i = min(M - 1, Int(u))
                    let t = u - Float(i)
                    let (P0, R0) = at(restP[k], restR[k], i, t)
                    let RT = R0.transpose
                    lim.append(Int8(k)); ww.append(wv); sg.append(Int32(i)); st.append(t)
                    lc.append(RT * (p - limbRoot(k) - P0)); ln.append(RT * n)
                } else {
                    lim.append(-1); ww.append(0); sg.append(0); st.append(0)
                    lc.append(.zero); ln.append(.zero)
                }
            }
            var di: [UInt32] = []
            di.reserveCapacity(fd * 3)
            for _ in 0..<(fd * 3) { di.append(UInt32(u32(o))); o += 4 }
            // 움직이지 않는 몸 그물 (그늘 구움)
            var g = BKGeo()
            g.pos = sp
            g.uv = sn.map { SIMD2<Float>(shade($0), 0.5) }
            g.idx = si
            // 얼굴: 머리 앞면에 점 눈 둘 + 두 눈 사이 작은 일자 (그림에서 잰 자리)
            var face = BKGeo()
            var nn: [SIMD3<Float>] = []
            for sx: Float in [1, -1] {
                let x = sx * 0.0268, y: Float = 0.9097
                ellipsoid(&face, c: SIMD3<Float>(x, y, zf(x, y) - 0.002) - off, r: SIMD3<Float>(0.0055, 0.0055, 0.0035), lat: 6, lon: 10, nOut: &nn)
            }
            ellipsoid(&face, c: SIMD3<Float>(0, 0.9097, zf(0, 0.9097) - 0.0006) - off, r: SIMD3<Float>(0.0065, 0.0011, 0.0022), lat: 4, lon: 10, nOut: &nn)
            guard let still = g.mesh("bkStill"), let fc = face.mesh("bkFace") else { return nil }
            return Skin(still: still, stillPos: sp, stillNrm: sn, stillIdx: si, face: fc, idx: di, limb: lim, w: ww, seg: sg, segT: st,
                        rel: rl, nrm: rn, loc: lc, locN: ln)
        }
    }

    /// 격자 점(줄 × 칸, 칸은 둘레로 이어짐)을 삼각형으로 (눈 같은 작은 타원체용). 법선 쪽이 앞면이 되게 감음
    static func emit(_ g: inout BKGeo, _ rows: [[SIMD3<Float>]], wrapRows: Bool, inside: (Int, Int) -> SIMD3<Float>,
                     dim: (Int, Int) -> Float = { _, _ in 1 }, nOut: inout [SIMD3<Float>]) {
        let nr = rows.count
        guard nr > 1, let nc = rows.first?.count, nc > 2 else { return }
        let base = g.pos.count
        var nrm = [SIMD3<Float>](repeating: .zero, count: nr * nc)
        for i in 0..<nr {
            for j in 0..<nc {
                let p = rows[i][j]
                let du = rows[i][(j + 1) % nc] - rows[i][(j + nc - 1) % nc]
                let i0 = wrapRows ? (i + nr - 1) % nr : max(0, i - 1)
                let i1 = wrapRows ? (i + 1) % nr : min(nr - 1, i + 1)
                let dv = rows[i1][j] - rows[i0][j]
                let out = p - inside(i, j)
                var n = simd_cross(du, dv)
                if simd_length(n) < 1e-9 { n = out }
                n = simd_length(n) > 1e-9 ? simd_normalize(n) : SIMD3<Float>(0, 1, 0)
                if simd_dot(n, out) < 0 { n = -n }
                nrm[i * nc + j] = n
                g.pos.append(p)
                g.uv.append(SIMD2<Float>(shade(n) * dim(i, j), 0.5))
            }
        }
        nOut += nrm
        let pairs = wrapRows ? nr : nr - 1
        for i in 0..<pairs {
            let i2 = (i + 1) % nr
            for j in 0..<nc {
                let j2 = (j + 1) % nc
                let a = i * nc + j, b = i * nc + j2, c = i2 * nc + j2, d = i2 * nc + j
                for (x, y, z) in [(a, b, c), (a, c, d)] {
                    let px = g.pos[base + x], py = g.pos[base + y], pz = g.pos[base + z]
                    let fn = simd_cross(py - px, pz - px)
                    if simd_length(fn) < 1e-12 { continue }
                    let vn = nrm[x] + nrm[y] + nrm[z]
                    let ux = UInt32(base + x), uy = UInt32(base + y), uz = UInt32(base + z)
                    if simd_dot(fn, vn) >= 0 { g.idx += [ux, uy, uz] } else { g.idx += [ux, uz, uy] }
                }
            }
        }
    }

    static func ellipsoid(_ g: inout BKGeo, c: SIMD3<Float>, r: SIMD3<Float>, lat: Int = 12, lon: Int = 20, nOut: inout [SIMD3<Float>]) {
        var rows: [[SIMD3<Float>]] = []
        for i in 0...lat {
            let v = Float.pi / 2 - Float.pi * Float(i) / Float(lat)
            var row: [SIMD3<Float>] = []
            for j in 0..<lon {
                let u = 2 * Float.pi * Float(j) / Float(lon)
                row.append(c + SIMD3<Float>(r.x * cos(v) * cos(u), r.y * sin(v), r.z * cos(v) * sin(u)))
            }
            rows.append(row)
        }
        emit(&g, rows, wrapRows: false, inside: { _, _ in c }, nOut: &nOut)
    }

    /// 매트한 딥 다크 차콜 그라데이션 (그늘 → 빛 받는 쪽). 무채색이라 흑백에서도 그대로
    private static var rampTex: TextureResource?
    static func ramp() -> TextureResource? {
        if let r = rampTex { return r }
        let w = 64
        guard let ctx = CGContext(data: nil, width: w, height: 1, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: w * 4)
        for i in 0..<w {
            let s = Float(i) / Float(w - 1)
            let v = UInt8(min(255, max(0, (0.04 + 0.3 * s) * 255)))
            px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v; px[i * 4 + 3] = 255
        }
        guard let cg = ctx.makeImage() else { return nil }
        rampTex = try? TextureResource.generate(from: cg, options: .init(semantic: .color))
        return rampTex
    }

    static func bodyMat(_ look: LookMode, tint: SIMD3<Float>) -> RealityKit.Material {
        if look == .line { return BKInk.paper(0) }
        let tc = BKTex.with(look) { BKTex.color(BKTex.safe(tint, min: 0.45)) }
        var m = UnlitMaterial(color: tc)
        if let t = ramp() {
            var p = MaterialParameters.Texture(t)
            p.sampler = BKTex.clamp
            m.color = .init(tint: tc, texture: p)
        }
        // 양면: 팔을 앞으로 내밀면 겨드랑이 접히는 곳의 작은 삼각형들이 뒤집혀(뒷면) 안 그려져 그 틈으로 뒤가 하얗게 비쳤음
        m.faceCulling = .none
        return m
    }
}

// MARK: - 휘는 껍데기
private struct BKVert {
    var p: SIMD3<Float>
    var uv: SIMD2<Float>
}

/// 한 명의 휘는 껍데기 (팔다리와 그 둘레 — 골반 기준). 매 화면 팔다리 곡선을 따라 점을 다시 놓음 (LowLevelMesh).
/// 몸 쪽 점은 등뼈 돌림을, 팔다리 쪽 점은 그 곡선을, 그 사이는 무게만큼 섞어 → 어깨·엉덩이가 끊김 없이 늘어남
@MainActor
final class BlankySkin {
    let entity: ModelEntity
    private let hull: (LowLevelMesh, ModelEntity)?             // 선 그림 외곽선 껍데기
    private let mesh: LowLevelMesh
    private let S: BlankyMesh.Skin
    private let grow: Float
    private(set) var hand = SIMD3<Float>(0, 0, 0)              // 오른손 쥐는 자리 (등뼈 기준)

    init?(_ S: BlankyMesh.Skin, material: RealityKit.Material, grow: Float) {
        self.S = S
        self.grow = grow
        func make(_ mat: RealityKit.Material) -> (LowLevelMesh, ModelEntity)? {
            let attrs = [LowLevelMesh.Attribute(semantic: .position, format: .float3, offset: MemoryLayout<BKVert>.offset(of: \BKVert.p) ?? 0),
                         LowLevelMesh.Attribute(semantic: .uv0, format: .float2, offset: MemoryLayout<BKVert>.offset(of: \BKVert.uv) ?? 16)]
            let desc = LowLevelMesh.Descriptor(vertexCapacity: S.rel.count, vertexAttributes: attrs,
                                               vertexLayouts: [LowLevelMesh.Layout(bufferIndex: 0, bufferStride: MemoryLayout<BKVert>.stride)],
                                               indexCapacity: S.idx.count)
            guard let m = try? LowLevelMesh(descriptor: desc) else { return nil }
            let ids = S.idx
            m.withUnsafeMutableIndices { raw in
                ids.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
            }
            m.parts.replaceAll([LowLevelMesh.Part(indexCount: ids.count, topology: .triangle,
                                                  bounds: BoundingBox(min: SIMD3<Float>(repeating: -0.9), max: SIMD3<Float>(repeating: 0.9)))])
            guard let res = try? MeshResource(from: m) else { return nil }
            return (m, ModelEntity(mesh: res, materials: [mat]))
        }
        guard let main = make(material) else { return nil }
        mesh = main.0
        entity = main.1
        hull = grow > 0 ? make(BKInk.hullMat) : nil
        if let h = hull { entity.addChild(h.1) }
    }

    /// spine: 등뼈 돌림 (골반 기준), limbs: 왼팔·오른팔·왼다리·오른다리 (앞으로, 바깥으로, 굽힘, 굽는 면 돌림)
    /// contact: 앉는 면 (골반 기준 높이, 앞 모서리 z, 세기) — 면보다 아래로 내려간 점을 면 위로 부드럽게 올려 폄 (모서리 앞쪽만)
    /// rig: 이 자세의 골반·등뼈·손 자리 놓기 — 휜 껍데기를 담을 때 함께 함 (따로 먼저 놓으면, 계산이 끝나기 전 한두 장 동안
    /// 등뼈에 붙은 몸(안 휘는 부분)과 휜 팔다리가 서로 다른 자세라 이음매가 벌어져 껍데기가 깨져 보였음 — 0.5.66)
    func update(spine: simd_quatf, limbs: [SIMD4<Float>], contact: SIMD3<Float>? = nil, rig rig0: @escaping (SIMD3<Float>) -> Void = { _ in }) {
        let Rs = simd_matrix3x3(spine), RsT = Rs.transpose
        var P: [[SIMD3<Float>]] = [], R: [[simd_float3x3]] = []
        for k in 0..<4 {
            let a = limbs[k]
            let (p, r) = BlankyMesh.frames(arm: BlankyMesh.limbArm[k], side: BlankyMesh.limbSide[k], f: a.x, o: a.y, bend: a.z, twist: a.w)
            P.append(p); R.append(r)
        }
        let roots = (0..<4).map { BlankyMesh.limbRoot($0) }
        // 오른손 쥐는 자리: 팔 끝에서 손바닥 가운데 (손은 손목에서 0.1 안으로 기움)
        let Re = R[1][BlankyMesh.M] * simd_matrix3x3(simd_quatf(angle: 0.1, axis: [0, 0, 1]))
        hand = roots[1] + P[1][BlankyMesh.M] + Re * SIMD3<Float>(0, -0.05, 0)
        let lt = BlankyMesh.light, gw = grow
        // 팔다리 곡선 칸마다 자리·돌림과 다음 칸까지의 차이를 한 번만 (점마다 다시 빼지 않게) — 0.5.58까지는 점마다 칸 둘을 꺼내 섞고
        // 배열을 새로 만들어 블랭키씨 한 명이 매 화면 1ms 넘게 걸렸음 (바다 세계 4ms의 대부분)
        let M = BlankyMesh.M
        var segP = [SIMD3<Float>](repeating: .zero, count: 4 * M), segDP = segP
        var segR = [simd_float3x3](repeating: simd_float3x3(1), count: 4 * M), segDR = segR
        for k in 0..<4 {
            for i in 0..<M {
                let j = k * M + i
                segP[j] = (k < 2 ? roots[k] : roots[k]) + P[k][i]
                segDP[j] = P[k][i + 1] - P[k][i]
                segR[j] = R[k][i]
                segDR[j] = R[k][i + 1] - R[k][i]
            }
        }
        let job = BKSkinJob(Rs: Rs, RsT: RsT, segP: segP, segDP: segDP, segR: segR, segDR: segDR, M: M, contact: contact, lt: lt, gw: gw,
                          hasHull: hull != nil && gw > 0, rel: S.rel, nrm: S.nrm, w: S.w, limb: S.limb, seg: S.seg, segT: S.segT, loc: S.loc, locN: S.locN)
        // 점 1만 5천 개를 휘는 계산은 메인 스레드 밖에서 (메인은 다 된 것을 껍데기에 옮겨 담기만). 0.5.58~0.5.63 은 메인에서 해서
        // 한 명마다 화면 한 장의 시간을 많이 먹었고, 그걸 줄이려 멀리 있는 블랭키씨 자세를 덜 자주 바꿨다가 움직임이 끊겼음.
        // 처음 한 번만 바로 (껍데기가 비어 보이지 않게). 계산 중이면 가장 최근 자세만 남겨 두었다가 끝나면 이어서
        let hv = hand
        let rig: () -> Void = { rig0(hv) }                              // 이 자세의 손 자리를 함께 넘김
        if !started {
            started = true
            let r = Self.compute(job)
            commit(r.0, r.1)
            rig()
            return
        }
        if busy { pendingJob = (job, rig); return }
        launch(job, rig)
    }

    private var started = false, busy = false
    private var pendingJob: (BKSkinJob, () -> Void)?

    private func launch(_ job: BKSkinJob, _ rig: @escaping () -> Void) {
        busy = true
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let r = BlankySkin.compute(job)
            Task { @MainActor [weak self] in self?.finish(r, rig) }
        }
    }

    private func finish(_ r: ([BKVert], [BKVert]), _ rig: () -> Void) {
        commit(r.0, r.1)
        rig()
        busy = false
        if let p = pendingJob { pendingJob = nil; launch(p.0, p.1) }
    }

    private func commit(_ a: [BKVert], _ b: [BKVert]) {
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { raw in
            a.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
        }
        if let h = hull, !b.isEmpty {
            h.0.withUnsafeMutableBytes(bufferIndex: 0) { raw in
                b.withUnsafeBytes { src in raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[0..<min(src.count, raw.count)])) }
            }
        }
    }

    nonisolated private static func compute(_ job: BKSkinJob) -> ([BKVert], [BKVert]) {
        let n = job.rel.count
        var buf = [BKVert](repeating: BKVert(p: .zero, uv: .zero), count: n)
        var hbuf = [BKVert](repeating: BKVert(p: .zero, uv: .zero), count: job.hasHull ? n : 0)
        let Rs = job.Rs, RsT = job.RsT, M = job.M, lt = job.lt, gw = job.gw, hasHull = job.hasHull, contact = job.contact
        let segP = job.segP, segDP = job.segDP, segR = job.segR, segDR = job.segDR
        job.rel.withUnsafeBufferPointer { rel in
        job.nrm.withUnsafeBufferPointer { nrm in
        job.w.withUnsafeBufferPointer { wt in
        job.limb.withUnsafeBufferPointer { lb in
        job.seg.withUnsafeBufferPointer { sg in
        job.segT.withUnsafeBufferPointer { st in
        job.loc.withUnsafeBufferPointer { loc in
        job.locN.withUnsafeBufferPointer { locN in
        buf.withUnsafeMutableBufferPointer { out in
        hbuf.withUnsafeMutableBufferPointer { hout in
            for v in 0..<n {
                var pos = Rs * rel[v]
                var ns = nrm[v]                                   // 등뼈 기준 법선 (그늘은 이것으로 — 움직이지 않는 몸과 같게)
                let w = wt[v]
                if w > 0 {
                    let k = Int(lb[v])
                    let j = k * M + Int(sg[v])
                    let tt = st[v]
                    let rk = segR[j] + segDR[j] * tt
                    var lp = segP[j] + segDP[j] * tt + rk * loc[v]
                    var ln = rk * locN[v]
                    if k < 2 {
                        lp = Rs * lp                                // 팔: 등뼈 기준 → 골반 기준
                    } else {
                        ln = RsT * ln                               // 다리: 그늘용 등뼈 기준 법선
                    }
                    pos = pos * (1 - w) + lp * w
                    let nb = ns * (1 - w) + ln * w
                    let l = simd_length(nb)
                    if l > 1e-6 { ns = nb / l }
                }
                if let c = contact {
                    // 부드러운 최댓값 max(y, 면): 면 가까이에선 둥글게 이어져 접힌 자국이 나지 않음 (면에 닿은 곳은 면 위 5mm 안)
                    let d = pos.y - c.x
                    if d < 0.02 && pos.z < c.y + 0.03 {
                        let up = c.x + (d + (d * d + 1e-4).squareRoot()) * 0.5
                        let wz = max(0, min(1, (c.y + 0.03 - pos.z) / 0.03)) * c.z
                        pos.y += (up - pos.y) * wz
                    }
                }
                let sh = BlankyMesh.shadeOf(ns, lt)
                out[v] = BKVert(p: pos, uv: SIMD2<Float>(sh, 0.5))
                if hasHull { hout[v] = BKVert(p: pos + Rs * ns * gw, uv: SIMD2<Float>(sh, 0.5)) }
            }
        }}}}}}}}}}
        return (buf, hbuf)
    }
}

/// 휘는 계산 한 번에 필요한 것 (모두 값 — 메인 스레드 밖에서 써도 되게)
private struct BKSkinJob {
    let Rs: simd_float3x3, RsT: simd_float3x3
    let segP: [SIMD3<Float>], segDP: [SIMD3<Float>]
    let segR: [simd_float3x3], segDR: [simd_float3x3]
    let M: Int
    let contact: SIMD3<Float>?
    let lt: SIMD3<Float>, gw: Float
    let hasHull: Bool
    let rel: [SIMD3<Float>], nrm: [SIMD3<Float>], w: [Float], limb: [Int8], seg: [Int32], segT: [Float], loc: [SIMD3<Float>], locN: [SIMD3<Float>]
}

// MARK: - 한 명
@MainActor
final class BlankyFigure {
    let root = Entity()                 // 발바닥 자리, 바라보는 쪽(+z)
    let H: Float                        // 키 (m)
    private let pelvis = Entity(), spine = Entity()
    private var skin: BlankySkin?                       // 팔다리·어깨·엉덩이 둘레 (휘는 껍데기)
    let hand = Entity()                 // 오른손 쥐는 자리 (자리만 따라감 — 잔·담배는 몸과 같은 방향으로 바로 섬)
    let chest = Entity()                // 가슴 앞 (펼친 책)
    private var orbs: [(e: Entity, base: SIMD3<Float>, amp: Float, period: Float, core: Entity, glow: Entity?, r: Float)] = []
    private var orbsGo = false
    private let look: LookMode
    private let tint: SIMD3<Float>
    private let pen: Float
    private let order: Int32

    /// 몸 자세 (키 1 기준 거리, 라디안). 팔다리는 그림의 선 자세(팔이 어깨 비탈을 따라 벌어져 늘어진 모양)에서 더하는 값
    struct Pose {
        var lift: Float = 0                         // 엉덩이 마디 높이 더함
        var sway = SIMD2<Float>(0, 0)               // 골반 옆(x)·앞(z) 밀림
        var pelvisYaw: Float = 0, pelvisRoll: Float = 0
        var lean: Float = 0, twist: Float = 0, side: Float = 0          // 몸 숙임(앞 +)·비틂·옆 기울임
        var headPitch: Float = 0, headYaw: Float = 0, headRoll: Float = 0  // 머리가 몸과 한 덩어리 → 몸을 조금 더 숙이고·돌리고·기울여 나타냄
        var arm: [SIMD3<Float>] = [SIMD3<Float>(0, 0, 0.03), SIMD3<Float>(0, 0, 0.03)]   // 앞으로·바깥으로·팔꿈치 굽힘
        var armTwist: [Float] = [0, 0]                                                  // 팔 굽는 면 돌림
        var leg: [SIMD3<Float>] = [SIMD3<Float>(0, 0, 0), SIMD3<Float>(0, 0, 0)]      // 엉덩이 앞으로·옆으로·무릎 굽힘
        /// 앉는 면 (발바닥 기준 높이, 키 1 기준)과 엉덩이 마디에서 앞 모서리까지 거리: 있으면 면보다 아래로 내려간 살(엉덩이·허벅지)을
        /// 면 위로 눌러 펴서 닿게 함 — 엉덩이와 눕힌 허벅지 아랫면 높이가 껍데기에서 3.7% 달라, 엉덩이 마디 높이만으로는
        /// 어느 한쪽이 뜨거나(0.5.63) 파묻혔음(0.5.64)
        var seatY: Float? = nil
        var seatEdge: Float = 9

        static func mix(_ a: Pose, _ b: Pose, _ k: Float) -> Pose {
            func l(_ x: Float, _ y: Float) -> Float { x + (y - x) * k }
            var p = Pose()
            p.lift = l(a.lift, b.lift); p.sway = a.sway + (b.sway - a.sway) * k
            p.pelvisYaw = l(a.pelvisYaw, b.pelvisYaw); p.pelvisRoll = l(a.pelvisRoll, b.pelvisRoll)
            p.lean = l(a.lean, b.lean); p.twist = l(a.twist, b.twist); p.side = l(a.side, b.side)
            p.headPitch = l(a.headPitch, b.headPitch); p.headYaw = l(a.headYaw, b.headYaw); p.headRoll = l(a.headRoll, b.headRoll)
            for i in 0..<2 {
                p.arm[i] = a.arm[i] + (b.arm[i] - a.arm[i]) * k
                p.armTwist[i] = l(a.armTwist[i], b.armTwist[i])
                p.leg[i] = a.leg[i] + (b.leg[i] - a.leg[i]) * k
            }
            p.seatY = b.seatY ?? a.seatY
            p.seatEdge = b.seatY != nil ? b.seatEdge : a.seatEdge
            return p
        }
    }

    /// height: 키(m), orbs: 배 구멍 빛 구슬 수, pen: 선 그림 외곽선 굵기(m), order: 그리는 순서 (세계 6, 방 안 26)
    init?(height: Float, look: LookMode, tint: SIMD3<Float>, orbs n: Int, seed: UInt64, pen: Float, order: Int32) {
        guard let S = BlankyMesh.skin else { return nil }
        H = height
        self.look = look
        self.tint = tint
        self.pen = pen
        self.order = order
        root.scale = SIMD3<Float>(repeating: height)
        let body = BlankyMesh.bodyMat(look, tint: tint)
        let eye: RealityKit.Material = look == .line ? BKInk.line : UnlitMaterial(color: UIColor(white: 0.012, alpha: 1))
        pelvis.position = SIMD3<Float>(0, BlankyMesh.hipY, 0)
        root.addChild(pelvis)
        pelvis.addChild(spine)
        let w = pen / height
        // 움직이지 않는 몸 (등뼈를 따라 기울기만) + 얼굴
        let still = ModelEntity(mesh: S.still, materials: [body])
        spine.addChild(still)
        BKSort.apply(still, Int(order))
        if look == .line {
            // 외곽선: 법선 쪽으로 펜 굵기만큼 부풀린 껍데기의 뒷면 (몸과 휘는 껍데기가 같은 방식이라 이음매에서 선이 끊기지 않게)
            var g = BKGeo()
            g.pos = zip(S.stillPos, S.stillNrm).map { $0 + $1 * w }
            g.uv = S.stillPos.map { _ in SIMD2<Float>(0.5, 0.5) }
            g.idx = S.stillIdx
            if let e = g.entity("bkStillHull", BKInk.hullMat) { spine.addChild(e); BKSort.apply(e, Int(order)) }
        }
        let face = ModelEntity(mesh: S.face, materials: [eye])
        spine.addChild(face)
        BKSort.apply(face, Int(order))
        if let sk = BlankySkin(S, material: body, grow: look == .line ? w : 0) {
            pelvis.addChild(sk.entity)
            BKSort.apply(sk.entity, Int(order))
            skin = sk
        }
        spine.addChild(hand)
        chest.position = SIMD3<Float>(0, 0.225, 0.235)                  // 책: 읽는 자세에서 두 손(armBook, 몸 앞 23cm·몸 높이 0.217)이 양쪽 아래를 받치는 자리
        chest.orientation = BK.rx(0.9)
        spine.addChild(chest)
        // 배 구멍 속 빛 하나: 빛깔은 저마다(무작위), 천천히 떠오르내리며 은은하게 숨 쉬듯 커졌다 작아짐 (빛무리는 반투명, 깊이 안 씀)
        var g = SeededRNG(seed: seed)
        let cols: [SIMD3<Float>] = [[0.2, 0.78, 0.86], [0.84, 0.58, 0.16], [1.0, 0.36, 0.72], [0.62, 1.0, 0.38], [1.0, 0.88, 0.35], [0.45, 0.6, 1.0], [0.75, 0.5, 1.0]]
        let core = MeshResource.generateSphere(radius: 1)
        for _ in 0..<min(1, n) {
            let c = cols[Int(g.next() % UInt64(cols.count))]
            let r = Float.random(in: 0.021...0.026, using: &g)
            let holder = Entity()
            let base = SIMD3<Float>(Float.random(in: -0.006...0.006, using: &g), BlankyMesh.hollowY + Float.random(in: -0.02...0.02, using: &g), 0)
            holder.position = base
            spine.addChild(holder)
            let mat: RealityKit.Material = look == .line ? BKInk.paper(0) : BKTex.with(look) { UnlitMaterial(color: BKTex.color(c)) }
            let e = ModelEntity(mesh: core, materials: [mat])
            e.scale = SIMD3<Float>(repeating: r)
            holder.addChild(e)
            if look == .line { BKInk.hull(e, width: pen / height) }
            BKSort.apply(e, Int(order))
            var glow: Entity? = nil
            if look != .line {
                var hm = BKTex.with(look) { UnlitMaterial(color: BKTex.color(c)) }
                hm.blending = .transparent(opacity: .init(scale: 0.3))
                hm.writesDepth = false
                let h = ModelEntity(mesh: core, materials: [hm])
                h.scale = SIMD3<Float>(repeating: r * 1.5)
                BKSort.apply(h, 30)
                holder.addChild(h)
                glow = h
            }
            orbs.append((holder, base, Float.random(in: 0.006...0.01, using: &g), Float.random(in: 2.6...3.8, using: &g), e, glow, r))
        }
        apply(Pose())
    }

    /// 방 조명에 맞춰 어둡게 (음악감상실 — 방·가구와 같이). 배 속 빛은 그대로 (스스로 빛남)
    private var dimBase: [ObjectIdentifier: [RealityKit.Material]] = [:]
    private var dimNow: Float = 1
    func dim(_ k: Float) {
        guard abs(k - dimNow) > 0.01 else { return }
        dimNow = k
        let skip = Set(orbs.map { ObjectIdentifier($0.e) })
        func walk(_ e: Entity) {
            if skip.contains(ObjectIdentifier(e)) { return }
            if let m = e as? ModelEntity, var mc = m.model {
                let id = ObjectIdentifier(m)
                let base = dimBase[id] ?? mc.materials
                dimBase[id] = base
                mc.materials = base.map { mt in
                    guard var u = mt as? UnlitMaterial else { return mt }
                    var r: CGFloat = 0, gg: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    u.color.tint.getRed(&r, green: &gg, blue: &b, alpha: &a)
                    let q = CGFloat(k)
                    u.color.tint = UIColor(red: r * q, green: gg * q, blue: b * q, alpha: a)
                    return u
                }
                m.model = mc
            }
            for ch in e.children { walk(ch) }
        }
        walk(root)
    }

    private func part(_ m: MeshResource, _ mat: RealityKit.Material, _ parent: Entity, ink: Bool = true) {
        let e = ModelEntity(mesh: m, materials: [mat])
        parent.addChild(e)
        if look == .line && ink { BKInk.hull(e, width: pen / H) }
        BKSort.apply(e, Int(order))
    }

    private func propMat(_ c: SIMD3<Float>) -> RealityKit.Material {
        look == .line ? BKInk.paper(0) : BKTex.with(look) { UnlitMaterial(color: BKTex.color(c * BKTex.safe(tint, min: 0.5))) }
    }
    private func prop(_ m: MeshResource, _ mat: RealityKit.Material, _ parent: Entity, at p: SIMD3<Float>, rot: simd_quatf = simd_quatf(angle: 0, axis: [0, 1, 0])) -> ModelEntity {
        let e = ModelEntity(mesh: m, materials: [mat])
        e.position = p
        e.orientation = rot
        parent.addChild(e)
        if look == .line { BKInk.hull(e, width: pen / H) }
        BKSort.apply(e, Int(order))
        return e
    }

    /// 오른손 머그잔 (몸과 같은 방향으로 바로 섬)
    private(set) var cupBase = SIMD3<Float>.zero
    func addCup() -> Entity {
        let k = 1 / H
        let holder = Entity()
        hand.addChild(holder)
        // 잔 옆면이 손바닥에 닿게: 손(오른손)보다 몸 안쪽(+x)으로 잔 반지름 + 손바닥 두께만큼 — 0.5.46은 잔 가운데를 손 자리에 둬 손이 잔에 파묻혔음
        holder.position = SIMD3<Float>(0.04 * k + 0.013, 0.008, 0.004)
        cupBase = holder.position
        _ = prop(.generateCylinder(height: 0.095 * k, radius: 0.04 * k), propMat([0.93, 0.91, 0.87]), holder, at: .zero)
        let coffee: RealityKit.Material = look == .line ? BKInk.paper(1) : BKTex.with(look) { UnlitMaterial(color: BKTex.color(SIMD3<Float>(0.24, 0.14, 0.07) * BKTex.safe(tint, min: 0.5))) }
        _ = prop(.generateCylinder(height: 0.004 * k, radius: 0.034 * k), coffee, holder, at: SIMD3<Float>(0, 0.046 * k, 0))
        return holder
    }

    /// 가슴 앞에 펼친 책 (양쪽 장이 V자로 벌어짐)
    func addBook<G: RandomNumberGenerator>(using g: inout G) -> Entity {
        let k = 1 / H
        let holder = Entity()
        chest.addChild(holder)
        let covers: [SIMD3<Float>] = [[0.55, 0.16, 0.14], [0.14, 0.28, 0.5], [0.2, 0.4, 0.26], [0.75, 0.6, 0.3]]
        let cover = propMat(covers[Int(g.next() % UInt64(covers.count))])
        let page = propMat([0.95, 0.92, 0.84])
        for s: Float in [1, -1] {
            let half = Entity()
            half.orientation = BK.ry(s * 0.28)
            holder.addChild(half)
            _ = prop(.generateBox(width: 0.13 * k, height: 0.19 * k, depth: 0.012 * k), page, half, at: SIMD3<Float>(s * 0.066 * k, 0, 0))
            _ = prop(.generateBox(width: 0.135 * k, height: 0.195 * k, depth: 0.004 * k), cover, half, at: SIMD3<Float>(s * 0.066 * k, 0, 0.008 * k))
        }
        return holder
    }

    func apply(_ p: Pose) {
        // 자세는 매 화면 (0.5.59에 넣은 '멀수록 덜 자주(초당 15~30번)'는 걸음·몸짓을 끊어 보이게 해서 0.5.64에 뺌 — 화면 갱신 수와 상관 없었음)
        let pp = SIMD3<Float>(p.sway.x, BlankyMesh.hipY + p.lift, p.sway.y)
        let pq = BK.ry(p.pelvisYaw) * BK.rz(p.pelvisRoll)
        let sq = BK.ry(p.twist + 0.4 * p.headYaw) * BK.rx(p.lean + 0.5 * p.headPitch) * BK.rz(p.side + 0.5 * p.headRoll)
        guard let sk = skin else {
            pelvis.position = pp; pelvis.orientation = pq; spine.orientation = sq
            return
        }
        // 앉는 면: 골반 기준 높이로. 엉덩이가 앉는 높이(면 + sitOn)에 3cm 안으로 내려왔을 때만 (앉고 일어서는 동안 서 있는 다리를 펴지 않게)
        var contact: SIMD3<Float>? = nil
        if let sy = p.seatY {
            let hip = BlankyMesh.hipY + p.lift
            let w = max(0, min(1, 1 - (hip - sy - BlankyMesh.sitOn) / 0.03))
            if w > 0 { contact = SIMD3<Float>(sy - hip, p.seatEdge, w) }
        }
        sk.update(spine: sq, limbs: [SIMD4<Float>(p.arm[0], p.armTwist[0]), SIMD4<Float>(p.arm[1], p.armTwist[1]),
                                     SIMD4<Float>(p.leg[0], 0), SIMD4<Float>(p.leg[1], 0)], contact: contact) { [weak self] hv in
            // 휜 껍데기와 같은 때에 놓음 (위 update 설명)
            guard let self else { return }
            self.pelvis.position = pp; self.pelvis.orientation = pq; self.spine.orientation = sq
            self.hand.position = hv
        }
    }

    /// 빛 구슬 떠오르내림은 장면에 들어간 뒤 한 번 RealityKit 되풀이 움직임으로 맡김 (앱이 매 화면 옮기지 않게 — 기준서 5-0)
    func tick() {
        guard !orbsGo, root.scene != nil else { return }
        orbsGo = true
        let id = simd_quatf(angle: 0, axis: [0, 1, 0])
        func loop(_ e: Entity, _ a: Transform, _ b: Transform, _ d: Float) {
            let anim = FromToByAnimation<Transform>(from: a, to: b, duration: TimeInterval(d), timing: .easeInOut, bindTarget: .transform, repeatMode: .autoReverse)
            if let r = try? AnimationResource.generate(with: anim) { e.playAnimation(r) }
        }
        for o in orbs {
            loop(o.e, Transform(scale: .one, rotation: id, translation: o.base - SIMD3<Float>(0, o.amp, 0)),
                 Transform(scale: .one, rotation: id, translation: o.base + SIMD3<Float>(0, o.amp, 0)), o.period)
            // 숨 쉬는 빛 (들숨 2.2초·날숨 2.2초): 작고 어두울 때 → 크고 밝게, 다시 작고 어둡게 — 크기와 밝기를 한 묶음(같은 시간·같은 곡선)으로.
            // 0.5.80 까지는 크기만, 0.5.81 은 밝기만(크기 숨쉬기를 빼서 숨 쉬는 느낌이 사라졌고 밝기 차도 작았음).
            // 밝기는 투명도로: 빛 알은 배 구멍의 어두운 속을 비쳐 0.12 일 땐 거의 꺼진 듯, 빛무리는 사라졌다 퍼짐. 선 그림은 종이라 크기만
            func breathe(_ e: Entity, _ s0: Float, _ s1: Float, _ a0: Float?, _ a1: Float) {
                let tr = FromToByAnimation<Transform>(from: Transform(scale: SIMD3<Float>(repeating: s0), rotation: id, translation: .zero),
                                                      to: Transform(scale: SIMD3<Float>(repeating: s1), rotation: id, translation: .zero),
                                                      duration: 2.2, timing: .easeInOut, bindTarget: .transform, repeatMode: .autoReverse)
                guard let rt = try? AnimationResource.generate(with: tr) else { return }
                guard let a0 else { e.playAnimation(rt); return }
                e.components.set(OpacityComponent(opacity: a0))
                let op = FromToByAnimation<Float>(from: a0, to: a1, duration: 2.2, timing: .easeInOut, bindTarget: .opacity, repeatMode: .autoReverse)
                // 같은 엔티티에 따로 두 번 틀면 나중 것이 앞 것을 갈아치울 수 있어 한 묶음으로
                if let ro = try? AnimationResource.generate(with: op), let g = try? AnimationResource.group(with: [rt, ro]) {
                    e.playAnimation(g)
                } else {
                    e.playAnimation(rt)
                }
            }
            let lit = o.glow != nil                                         // 선 그림엔 빛무리가 없음
            breathe(o.core, o.r * 0.9, o.r * 1.06, lit ? 0.12 : nil, 1)
            if let gl = o.glow { breathe(gl, o.r * 1.15, o.r * 2.0, 0.1, 1) }
        }
    }

    // MARK: 자세
    /// 다리(무릎이 휘는 곳 가운데까지 0.21, 그 아래 발바닥까지 0.23)로 엉덩이 마디(바닥에서 h)에서 앞 z 의 바닥에 발을 둠 → (엉덩이 앞으로, 무릎 굽힘)
    static func legIK(h: Float, z: Float) -> (Float, Float) {
        let L1 = BlankyMesh.thigh, L2 = BlankyMesh.shin
        let d = min(L1 + L2 - 0.001, max(abs(L1 - L2) + 0.02, sqrt(h * h + z * z)))
        let th = atan2(z, h)
        let a = acos(min(1, max(-1, (L1 * L1 + d * d - L2 * L2) / (2 * L1 * d))))
        let b = acos(min(1, max(-1, (L1 * L1 + L2 * L2 - d * d) / (2 * L1 * L2))))
        return (th + a, Float.pi - b)
    }

    // 팔 자세 (손이 닿는 자리를 팔 길이로 풀어 둔 값 — 앞으로, 바깥으로, 굽힘, 굽는 면 돌림)
    // 서 있는 기본 자세(어깨 비탈을 따라 옆으로 늘어진 팔)에서 그대로 앞으로 내밀어 닿게: 어깨를 몸 쪽으로 당기지 않고(바깥으로 0 이상),
    // 팔 가운데 줄이 몸 속을 지나지 않게(몸 겉 + 팔 굵기 밖) 팔 길이로 풀어 둔 값. 굽힘은 팔이 몸에서 떨어져 나오는 곳 아래에서 둥글게.
    // (0.5.49 까지는 손 자리만 맞춰 어깨를 몸 쪽으로 당기고 굽는 면을 돌려, 팔이 몸 안으로 파고들거나 뒤에서 나오는 것처럼 보였음)
    static let armSip = SIMD4<Float>(0.55, 0.3, 2.6, 0)               // 손(잔)을 입 앞으로 (몸을 조금 숙여 마심)
    // 손이 닿는 자세는 모두 '서 있는 기본 자세(옆으로 늘어뜨림)'에서 위팔을 앞으로만 내밀고(f ≥ 0) 팔꿈치를 굽혀 풂.
    // 0.5.49는 위팔을 뒤로 젖힌(f < 0) 값이라 팔이 등 뒤에서 돌아 나오는 것처럼 보였음
    // 0.5.81: 팔 길이로 손 자리를 계산해 보니(몸 숙임 0.1 포함) 1.0·1.1 은 손바닥 가운데가 허벅지 윗면(마디 위 0.04)보다 1~3cm(키 1 기준) 아래 —
    // 손이 무릎에 파묻히고 잔 밑이 허벅지 속에 박혀 있었음 → 손바닥이 무릎 위에 얹히고(0.056), 잔 밑이 허벅지 윗면에 닿게(0.07)
    static let armLap = SIMD4<Float>(0, 0, 1.32, 0)                   // 앉아서 잔을 무릎 위에
    static let armKnee = SIMD4<Float>(0, 0, 1.25, 0)                  // 앉아서 손을 무릎에
    static let armBook = SIMD4<Float>(0, 0, 1.9, 0)                   // 가슴 앞 책 (위팔은 몸 옆에 내리고 아래팔만 앞으로)
    static let armWarm = SIMD4<Float>(0.45, 0, 0.9, 0)                // 모닥불에 손 쬠
    static let armWaist = SIMD4<Float>(0, 0.1, 1.1, 0)                // 손을 허리 앞에
    static let armGround = SIMD4<Float>(-1.15, 0.05, 0.9, 0)          // 뒤로 바닥 짚음 (몸 0.55 젖힘)
    static func setArm(_ p: inout Pose, _ k: Int, _ a: SIMD4<Float>) {
        p.arm[k] = SIMD3<Float>(a.x, a.y, a.z)
        p.armTwist[k] = a.w
    }
    static func mixArm(_ p: inout Pose, _ k: Int, _ a: SIMD4<Float>, _ b: SIMD4<Float>, _ t: Float) { setArm(&p, k, a + (b - a) * t) }

    /// 걷기: ph 걸음 위상(한 바퀴 = 두 걸음). 골반이 느리게 흔들리고 팔은 한 박자 늦게 둥글게 휘며 따라옴 (흐느적)
    static func walk(_ ph: Float, t: Float) -> Pose {
        var p = Pose()
        let s = sin(ph), c = cos(ph)
        p.leg[0] = SIMD3<Float>(0.3 * s, 0.01, 0.06 + 0.55 * max(0, c))
        p.leg[1] = SIMD3<Float>(-0.3 * s, 0.01, 0.06 + 0.55 * max(0, -c))
        p.lift = -0.012 + 0.01 * cos(2 * ph)
        p.pelvisYaw = 0.1 * s
        p.pelvisRoll = 0.04 * s
        p.sway = SIMD2<Float>(0.009 * s, 0)
        p.twist = -0.1 * s
        p.lean = 0.05
        p.side = -0.06 * s + 0.035 * sin(t * 0.37)
        let la = sin(ph - 0.6)
        p.arm[0] = SIMD3<Float>(-0.28 * la, 0.03 + 0.02 * s, 0.06 + 0.2 * (0.5 + 0.5 * sin(ph - 1.6)))
        p.arm[1] = SIMD3<Float>(0.28 * la, 0.03 - 0.02 * s, 0.06 + 0.2 * (0.5 - 0.5 * sin(ph - 1.6)))
        p.headPitch = 0.04 * sin(2 * ph - 0.9)
        p.headRoll = 0.1 * sin(t * 0.31) + 0.03 * s
        p.headYaw = 0.12 * sin(t * 0.23)
        return p
    }

    /// 서 있기: 숨 쉬듯 몸이 오르내리고, 무게를 이쪽저쪽으로 옮기며 기우뚱, 팔은 늘어져 흔들, 가끔 두리번·발 고쳐 딛기.
    /// 0.5.51까지는 움직임이 아주 느리고(두리번 한 번에 48초) 작아 가구처럼 우두커니 서 있는 것으로 보였음
    static func idle(t: Float) -> Pose {
        var p = Pose()
        let br = sin(t * 1.5)                                                   // 숨 (4초쯤)
        let w = sin(t * 0.7) + 0.35 * sin(t * 1.9 + 0.5)                        // 무게 옮김 (9초쯤 + 잔떨림)
        let fid = BK.bump(t.truncatingRemainder(dividingBy: 13), 4, 4.6, 5.4, 6)   // 13초마다 한쪽 발을 살짝 들어 고쳐 딛음
        let look = BK.bump(t.truncatingRemainder(dividingBy: 17), 8, 9, 11.5, 12.5)   // 17초마다 한쪽을 돌아봄
        p.sway = SIMD2<Float>(0.018 * w, 0.004 * br)
        p.pelvisRoll = 0.04 * w
        p.pelvisYaw = 0.06 * sin(t * 0.41)
        p.leg[0] = SIMD3<Float>(0.02 + 0.12 * fid, 0.0, 0.04 + 0.12 * max(0, -w) + 0.35 * fid)
        p.leg[1] = SIMD3<Float>(0.02, 0.0, 0.04 + 0.12 * max(0, w))
        p.lift = -0.004 - 0.007 * abs(w) + 0.004 * br
        p.side = -0.06 * w + 0.03 * sin(t * 0.29)
        p.lean = 0.03 + 0.025 * sin(t * 0.33) + 0.012 * br
        // 팔은 편하게 펴서 늘어뜨림 (굽힘은 아주 조금 흔들릴 만큼만 — 서 있는데 팔꿈치를 굽히고 있으면 어색함)
        p.arm[0] = SIMD3<Float>(0.07 * sin(t * 0.8 + 1), 0.03 + 0.03 * sin(t * 0.55), 0.03 + 0.04 * (0.5 + 0.5 * sin(t * 0.7)))
        p.arm[1] = SIMD3<Float>(0.07 * sin(t * 0.8 + 2.4), 0.03 + 0.03 * sin(t * 0.55 + 1), 0.03 + 0.04 * (0.5 + 0.5 * sin(t * 0.7 + 1)))
        p.headYaw = 0.3 * sin(t * 0.27) + 0.12 * sin(t * 0.71 + 1) + 0.5 * look * (sin(t * 0.05) > 0 ? 1 : -1)
        p.headPitch = 0.06 * sin(t * 0.37) - 0.01 * br
        p.headRoll = 0.12 * sin(t * 0.23)
        return p
    }

    /// 앉기: seat 엉덩이 마디 높이(바닥에서), foot 발 놓는 앞 거리 (키 1 기준). 손은 무릎에
    static func sit(seat: Float, foot: Float, t: Float) -> Pose {
        var p = Pose()
        p.lift = seat - BlankyMesh.hipY
        // 의자·통나무처럼 앉는 면이 있으면: 허벅지는 앉는 면 위에 눕히고(엉덩이에서 앞 모서리까지 면 위), 모서리 너머에서 무릎을 굽혀
        // 정강이를 늘어뜨림. 낮은 자리면 발이 바닥에 닿게 무릎을 들어 올림. 예전엔 발 자리만 맞춰 다리를 비스듬히 뻗어,
        // 높은 자리에서 허벅지가 가구 속으로 파묻혔음. 바닥에 앉을 때(seat 0.15 밑)만 발 자리로 풂
        var (a, b) = legIK(h: seat, z: foot)
        if seat > 0.15 {
            let L1 = BlankyMesh.thigh, L2 = BlankyMesh.shin + 0.02
            let up = asin(min(1, max(0, (L2 - seat) / L1)))            // 무릎을 드는 만큼 (발이 바닥에 닿게)
            a = .pi / 2 + up
            b = a - (seat > L2 ? 0.12 : 0)                               // 정강이: 바닥에 닿으면 곧게 아래로, 떠 있으면 살짝 앞으로
        }
        p.leg[0] = SIMD3<Float>(a, 0.07, b)
        p.leg[1] = SIMD3<Float>(a + 0.03 * sin(t * 0.2), 0.07, b)
        p.lean = 0.1 + 0.03 * sin(t * 0.23)
        p.side = 0.04 * sin(t * 0.17)
        setArm(&p, 0, armKnee)
        setArm(&p, 1, armKnee)
        p.headYaw = 0.3 * sin(t * 0.11)
        p.headPitch = 0.04 * sin(t * 0.15)
        p.headRoll = 0.12 * sin(t * 0.13)
        return p
    }
}

// MARK: - 바깥 (하늘 세계)
/// 세계 하나에 2~3명. 만들 때 바로 제자리에 두고(기준서 5-0), 움직임은 그 세계가 지금 방·대표 방일 때만(RoomWorld.tick)
