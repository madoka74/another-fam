import Foundation
import UIKit
import RealityKit
import simd

// 블랭키씨(어나더 스페이스에서 가져온 Blanky.swift)가 쓰는 도움 타입 — 어나더 스페이스 Common/WorldGeo/Docent/Worlds 의 같은 동작만 옮김.
// 어나더 팸은 컬러 표시 하나라 선 그림(.line)·흑백(.mono) 갈래는 컴파일만 되게 둠 (쓰지 않음)

enum LookMode: String, Sendable { case color, mono, line }

/// 씨앗 난수 (어나더 스페이스 SeededRNG 와 같음 — 같은 씨앗이면 같은 모습)
struct SeededRNG: RandomNumberGenerator {
    private var st: UInt64
    init(seed: UInt64) { st = seed == 0 ? 0x1234_5678 : seed }
    mutating func next() -> UInt64 {
        st &+= 0x9E3779B97F4A7C15
        var z = st
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// 그물 만들기 (어나더 스페이스 Geo 중 블랭키씨가 쓰는 부분)
struct BKGeo {
    var pos: [SIMD3<Float>] = []
    var uv: [SIMD2<Float>] = []
    var idx: [UInt32] = []
    mutating func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
                       _ ua: SIMD2<Float>, _ ub: SIMD2<Float>, _ uc: SIMD2<Float>, _ ud: SIMD2<Float>, twoSided: Bool = true) {
        let base = UInt32(pos.count)
        pos += [a, b, c, d]
        uv += [ua, ub, uc, ud]
        idx += [base, base + 1, base + 2, base, base + 2, base + 3]
        if twoSided { idx += [base, base + 2, base + 1, base, base + 3, base + 2] }
    }
    /// 가는 네모 막대 (선·줄·난간)
    mutating func stroke(_ a: SIMD3<Float>, _ b: SIMD3<Float>, width w: Float) {
        let d = b - a
        let l = simd_length(d)
        guard l > 1e-4 else { return }
        let dir = d / l
        var p1 = simd_cross(dir, SIMD3<Float>(0, 1, 0))
        if simd_length(p1) < 0.1 { p1 = simd_cross(dir, SIMD3<Float>(1, 0, 0)) }
        p1 = simd_normalize(p1) * (w / 2)
        let p2 = simd_normalize(simd_cross(dir, p1)) * (w / 2)
        let a2 = a - dir * (w / 2), b2 = b + dir * (w / 2)
        let c = [p1 + p2, p1 - p2, -p1 - p2, -p1 + p2]
        for k in 0..<4 {
            let o0 = c[k], o1 = c[(k + 1) % 4]
            quad(a2 + o0, b2 + o0, b2 + o1, a2 + o1, .zero, .zero, .zero, .zero)
        }
    }
    /// 작은 팔면체 (둥근 창·등)
    mutating func bulb(at c: SIMD3<Float>, r: Float) {
        let pts: [SIMD3<Float>] = [c + SIMD3<Float>(r, 0, 0), c + SIMD3<Float>(-r, 0, 0), c + SIMD3<Float>(0, r, 0),
                                   c + SIMD3<Float>(0, -r, 0), c + SIMD3<Float>(0, 0, r), c + SIMD3<Float>(0, 0, -r)]
        let base = UInt32(pos.count)
        pos += pts
        uv += Array(repeating: SIMD2<Float>(0.5, 0.5), count: 6)
        let f: [UInt32] = [0, 2, 4, 4, 2, 1, 1, 2, 5, 5, 2, 0, 0, 4, 3, 4, 1, 3, 1, 5, 3, 5, 0, 3]
        let tri = f.map { base + $0 }
        idx += tri
        idx += Array(tri.reversed())
    }
    func mesh(_ name: String) -> MeshResource? {
        guard !idx.isEmpty else { return nil }
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(pos)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }
    @MainActor
    func entity(_ name: String, _ m: RealityKit.Material) -> ModelEntity? {
        guard let mesh = mesh(name) else { return nil }
        return ModelEntity(mesh: mesh, materials: [m])
    }
}

@MainActor
enum BKTex {
    private static var look: LookMode = .color
    static func with<T>(_ l: LookMode, _ f: () -> T) -> T {
        let o = look
        look = l
        defer { look = o }
        return f()
    }
    static let clamp: MaterialParameters.Texture.Sampler = {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear
        d.magFilter = .linear
        d.mipFilter = .linear
        d.sAddressMode = .clampToEdge
        d.tAddressMode = .clampToEdge
        d.maxAnisotropy = 8
        return MaterialParameters.Texture.Sampler(d)
    }()
    static func color(_ v: SIMD3<Float>, alpha: CGFloat = 1) -> UIColor {
        switch look {
        case .line: return UIColor(white: 1, alpha: alpha)
        case .mono:
            let l = CGFloat(min(1, max(0, v.x * 0.3 + v.y * 0.59 + v.z * 0.11)))
            return UIColor(white: l, alpha: alpha)
        case .color:
            return UIColor(red: CGFloat(min(1, max(0, v.x))), green: CGFloat(min(1, max(0, v.y))), blue: CGFloat(min(1, max(0, v.z))), alpha: alpha)
        }
    }
    /// 아무리 어두운 빛에서도 이 밝기 아래로는 안 내려가게 (Worlds.safe)
    static func safe(_ c: SIMD3<Float>, min m: Float = 0.34) -> SIMD3<Float> {
        let l = max(c.x, max(c.y, c.z))
        return l >= m ? c : c * (m / max(l, 0.01))
    }
}

/// 선 그림 (어나더 팸은 쓰지 않음 — 컴파일용)
@MainActor
enum BKInk {
    static let w: Float = 0.004
    static let line: UnlitMaterial = UnlitMaterial(color: UIColor(white: 0.07, alpha: 1))
    static func width(at d: Float) -> Float { w * max(1, d / 2.5) }
    static var hullMat: UnlitMaterial {
        var m = UnlitMaterial(color: UIColor(white: 0.07, alpha: 1))
        m.faceCulling = .front
        return m
    }
    static func hull(_ e: ModelEntity, width w: Float = BKInk.w) {}
    static func paper(_ shade: Int) -> UnlitMaterial { UnlitMaterial(color: UIColor(white: 1, alpha: 1)) }
}

/// 그리는 순서 묶음 (Sorting)
@MainActor
enum BKSort {
    static let group = ModelSortGroup(depthPass: nil)
    static func apply(_ e: Entity, _ order: Int) {
        if e is ModelEntity { e.components.set(ModelSortGroupComponent(group: group, order: Int32(order))) }
        for c in e.children { apply(c, order) }
    }
}
