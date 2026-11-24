import Foundation
import RealityKit
import UIKit
import simd

// MARK: - 산책 환경 그리기 재료·도형 (0.13.0)
// 그림 재료는 빌드 때 어나더 스페이스의 그림 만들기(tools/as/make_assets.py — Poly Haven CC0 실사 하늘·무늬 + 직접 그린 띠·울타리·나무)로
// 만들어 WalkAssets/tex·sky·sfx 에 담음 (tools/walk_assets.sh). 없는 그림은 단색으로 그림.

/// 산책 장소
enum WalkPlace: String, CaseIterable, Identifiable, Sendable {
    case real, alley, park, beach
    var id: String { rawValue }
    var title: String {
        switch self {
        case .real: return "현실"
        case .alley: return "집 앞"
        case .park: return "공원"
        case .beach: return "바닷가"
        }
    }
    var icon: String {
        switch self {
        case .real: return "house"
        case .alley: return "building.2"
        case .park: return "tree"
        case .beach: return "water.waves"
        }
    }
    var note: String {
        switch self {
        case .real: return "지금 이 집에서 그대로"
        case .alley: return "한쪽은 집들, 건너편은 좁은 차도와 집들이 있는 골목"
        case .park: return "나무와 잔디, 오솔길이 있는 공원"
        case .beach: return "모래사장과 파도, 요트와 갈매기"
        }
    }
    /// 엠비언트 서버의 장소 이름 (없으면 차례로 비슷한 곳)
    var ambient: [String] {
        switch self {
        case .real: return []
        case .alley: return ["street", "village", "city"]
        case .park: return ["park", "village", "forest"]
        case .beach: return ["beach", "sea"]
        }
    }
}

@MainActor
enum WTex {
    private static var cache: [String: TextureResource] = [:]
    private static var missing: Set<String> = []

    static func get(_ name: String, _ folder: String = "tex", raw: Bool = false) -> TextureResource? {
        let k = folder + "/" + name
        if let t = cache[k] { return t }
        if missing.contains(k) { return nil }
        let sub = "WalkAssets/" + folder
        guard let u = Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: sub) ?? Bundle.main.url(forResource: name, withExtension: "png", subdirectory: sub),
              let img = UIImage(contentsOfFile: u.path), let cg = img.cgImage,
              let t = try? TextureResource.generate(from: cg, options: .init(semantic: raw ? .raw : .color)) else {
            missing.insert(k)
            return nil
        }
        cache[k] = t
        return t
    }
    static func release() { cache.removeAll(); missing.removeAll() }

    private static func sampler(_ s: MTLSamplerAddressMode, _ t: MTLSamplerAddressMode) -> MaterialParameters.Texture.Sampler {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear; d.magFilter = .linear; d.mipFilter = .linear
        d.sAddressMode = s; d.tAddressMode = t
        d.maxAnisotropy = 8
        return MaterialParameters.Texture.Sampler(d)
    }
    static let tiling = sampler(.repeat, .repeat)
    static let band = sampler(.repeat, .clampToEdge)
    static let clamp = sampler(.clampToEdge, .clampToEdge)

    static func color(_ v: SIMD3<Float>, _ a: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat(min(1, max(0, v.x))), green: CGFloat(min(1, max(0, v.y))), blue: CGFloat(min(1, max(0, v.z))), alpha: a)
    }
    /// 빛 계산 없이 그대로 (tint 로 시간·그늘을 곱함)
    static func unlit(_ name: String, _ tint: SIMD3<Float>, folder: String = "tex", sampler: MaterialParameters.Texture.Sampler = tiling) -> UnlitMaterial {
        var m = UnlitMaterial(color: color(tint))
        if let t = get(name, folder) {
            var p = MaterialParameters.Texture(t)
            p.sampler = sampler
            m.color = .init(tint: color(tint), texture: p)
        }
        return m
    }
    /// 투명한 곳을 오려 냄 (울타리·나무·띠): 가림 그림 <이름>_a
    static func cutout(_ name: String, _ tint: SIMD3<Float>, sampler: MaterialParameters.Texture.Sampler = band) -> UnlitMaterial {
        var m = unlit(name, tint, sampler: sampler)
        if let a = get(name + "_a", raw: true) {
            var p = MaterialParameters.Texture(a)
            p.sampler = sampler
            m.blending = .transparent(opacity: .init(scale: 1, texture: p))
        }
        m.opacityThreshold = 0.5
        return m
    }
    static func plain(_ c: SIMD3<Float>) -> UnlitMaterial { UnlitMaterial(color: color(c)) }
}

@inline(__always) func V2(_ x: Float, _ y: Float) -> SIMD2<Float> { SIMD2<Float>(x, y) }
@inline(__always) func V3(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { SIMD3<Float>(x, y, z) }

/// 도형 모으기 (한 재질 = 한 그물). 면은 n 쪽에서 볼 때 반시계로 감기게 자동으로 맞춤
struct WMesh {
    var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], t: [SIMD2<Float>] = [], i: [UInt32] = []
    var isEmpty: Bool { i.isEmpty }

    mutating func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, normal: SIMD3<Float>? = nil,
                       uv: (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>, SIMD2<Float>) = (SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1))) {
        var nn = simd_cross(b - a, c - a)
        let l = simd_length(nn)
        guard l > 1e-9 else { return }
        nn /= l
        let want = normal ?? nn
        let base = UInt32(p.count)
        p += [a, b, c, d]; t += [uv.0, uv.1, uv.2, uv.3]
        n += [want, want, want, want]
        if simd_dot(nn, want) >= 0 { i += [base, base + 1, base + 2, base, base + 2, base + 3] }
        else { i += [base, base + 2, base + 1, base, base + 3, base + 2] }
    }

    mutating func tri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, normal: SIMD3<Float>, uv: (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>)) {
        let nn = simd_cross(b - a, c - a)
        guard simd_length(nn) > 1e-9 else { return }
        let base = UInt32(p.count)
        p += [a, b, c]; t += [uv.0, uv.1, uv.2]; n += [normal, normal, normal]
        if simd_dot(nn, normal) >= 0 { i += [base, base + 1, base + 2] } else { i += [base, base + 2, base + 1] }
    }

    /// 상자 (가운데 c, 반 크기 h, 수평 방향 ax·az) — 무늬는 세계 크기로 (tile m 마다 되풀이). bottom: 밑면도
    mutating func box(_ c: SIMD3<Float>, _ h: SIMD3<Float>, ax: SIMD3<Float> = SIMD3<Float>(1, 0, 0), az: SIMD3<Float> = SIMD3<Float>(0, 0, 1),
                      tile: Float = 1, top: Bool = true, bottom: Bool = false, sides: Bool = true) {
        let ay = SIMD3<Float>(0, 1, 0)
        func P(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { c + ax * (x * h.x) + ay * (y * h.y) + az * (z * h.z) }
        let wx = 2 * h.x / tile, wy = 2 * h.y / tile, wz = 2 * h.z / tile
        if top { quad(P(-1, 1, -1), P(1, 1, -1), P(1, 1, 1), P(-1, 1, 1), normal: ay, uv: (V2(0, 0), V2(wx, 0), V2(wx, wz), V2(0, wz))) }
        if bottom { quad(P(-1, -1, -1), P(1, -1, -1), P(1, -1, 1), P(-1, -1, 1), normal: -ay, uv: (V2(0, 0), V2(wx, 0), V2(wx, wz), V2(0, wz))) }
        guard sides else { return }
        quad(P(-1, -1, 1), P(1, -1, 1), P(1, 1, 1), P(-1, 1, 1), normal: az, uv: (V2(0, 0), V2(wx, 0), V2(wx, wy), V2(0, wy)))
        quad(P(1, -1, -1), P(-1, -1, -1), P(-1, 1, -1), P(1, 1, -1), normal: -az, uv: (V2(0, 0), V2(wx, 0), V2(wx, wy), V2(0, wy)))
        quad(P(1, -1, 1), P(1, -1, -1), P(1, 1, -1), P(1, 1, 1), normal: ax, uv: (V2(0, 0), V2(wz, 0), V2(wz, wy), V2(0, wy)))
        quad(P(-1, -1, -1), P(-1, -1, 1), P(-1, 1, 1), P(-1, 1, -1), normal: -ax, uv: (V2(0, 0), V2(wz, 0), V2(wz, wy), V2(0, wy)))
    }

    /// 세운 원기둥 (밑 가운데 c, 반지름 r, 높이 h)
    mutating func cylinder(_ c: SIMD3<Float>, r: Float, h: Float, seg: Int = 12, cap: Bool = true, tile: Float = 1) {
        for k in 0..<seg {
            let a0 = 2 * Float.pi * Float(k) / Float(seg), a1 = 2 * Float.pi * Float(k + 1) / Float(seg)
            let d0 = SIMD3<Float>(cos(a0), 0, sin(a0)), d1 = SIMD3<Float>(cos(a1), 0, sin(a1))
            let u0 = Float(k) / Float(seg) * 2 * .pi * r / tile, u1 = Float(k + 1) / Float(seg) * 2 * .pi * r / tile
            let up = SIMD3<Float>(0, h, 0)
            let nm = simd_normalize(d0 + d1)
            quad(c + d0 * r, c + d1 * r, c + d1 * r + up, c + d0 * r + up, normal: nm, uv: (V2(u0, 0), V2(u1, 0), V2(u1, h / tile), V2(u0, h / tile)))
            if cap { tri(c + up, c + d1 * r + up, c + d0 * r + up, normal: SIMD3<Float>(0, 1, 0), uv: (V2(0.5, 0.5), V2(0.5 + d1.x / 2, 0.5 + d1.z / 2), V2(0.5 + d0.x / 2, 0.5 + d0.z / 2))) }
        }
    }

    /// 두 점을 잇는 가는 관 (전선·난간)
    mutating func tube(_ a: SIMD3<Float>, _ b: SIMD3<Float>, r: Float, seg: Int = 5) {
        let d = b - a
        let l = simd_length(d)
        guard l > 1e-4 else { return }
        let f = d / l
        var u = simd_cross(f, SIMD3<Float>(0, 1, 0))
        if simd_length(u) < 1e-3 { u = simd_cross(f, SIMD3<Float>(1, 0, 0)) }
        u = simd_normalize(u)
        let v = simd_cross(f, u)
        for k in 0..<seg {
            let a0 = 2 * Float.pi * Float(k) / Float(seg), a1 = 2 * Float.pi * Float(k + 1) / Float(seg)
            let o0 = (u * cos(a0) + v * sin(a0)) * r, o1 = (u * cos(a1) + v * sin(a1)) * r
            quad(a + o0, a + o1, b + o1, b + o0, normal: simd_normalize(o0 + o1))
        }
    }

    func resource(_ name: String = "walk") -> MeshResource? {
        guard !i.isEmpty else { return nil }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(p)
        d.normals = MeshBuffers.Normals(n)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(t)
        d.primitives = .triangles(i)
        return try? MeshResource.generate(from: [d])
    }

    func entity(_ m: RealityKit.Material, _ name: String = "walk") -> ModelEntity? {
        guard let r = resource(name) else { return nil }
        return ModelEntity(mesh: r, materials: [m])
    }
}

/// 같은 씨앗이면 같은 결과가 나오는 난수 (환경을 매번 조금씩 다르게: 씨앗은 산책마다 새로)
struct WRng: RandomNumberGenerator {
    private var st: UInt64
    init(seed: UInt64) { st = seed == 0 ? 0x9E37_79B9 : seed }
    mutating func next() -> UInt64 {
        st &+= 0x9E3779B97F4A7C15
        var z = st
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func f(_ r: ClosedRange<Float>) -> Float { Float.random(in: r, using: &self) }
    mutating func chance(_ p: Float) -> Bool { Float.random(in: 0...1, using: &self) < p }
}
