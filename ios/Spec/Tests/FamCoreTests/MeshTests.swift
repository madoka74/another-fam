import XCTest
import Foundation

/// 팸 몸 그물 검사 (0.14.22) — Model/*.bin (AFD1) 모든 종
/// 닥스훈트(0.14.18)는 머리를 들어 올리며 머리뼈 꼭대기가 만들기 상자 밖으로 나가 머리 위가 평평하게 잘려 구멍이 났음
/// (형선님 '머리 안이 비어 보임'). 몸·턱·귀 그물이 모두 닫혀 있는지(가장자리 모서리 0), 뼈 무게가 모든 점에 있는지 봄.
/// 새 종을 넣으면 .bin 만 있으면 저절로 검사됨.
final class MeshTests: XCTestCase {
    struct Mesh { var name: String; var nv: Int; var nt: Int; var pos: [SIMD3<Float>]; var rec: [Float]; var stride: Int; var tri: [UInt32]; var joints = 24 }

    static var modelDir: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("AnotherFam/Model")
    }

    static func load(_ url: URL) throws -> Mesh? {
        let d = try Data(contentsOf: url)
        guard d.count > 8, d.prefix(4) == Data("AFD1".utf8) else { return nil }
        let jl = Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
        let js = try JSONSerialization.jsonObject(with: d.subdata(in: 8..<(8 + jl))) as? [String: Any] ?? [:]
        guard let nv = js["nv"] as? Int, let nt = js["nt"] as? Int else { return nil }
        let body = 8 + jl
        let stride = (d.count - body - nt * 12) / (nv * 4)
        var rec = [Float](repeating: 0, count: nv * stride)
        var tri = [UInt32](repeating: 0, count: nt * 3)
        _ = rec.withUnsafeMutableBytes { d.copyBytes(to: $0, from: body..<(body + nv * stride * 4)) }
        _ = tri.withUnsafeMutableBytes { d.copyBytes(to: $0, from: (body + nv * stride * 4)..<(body + nv * stride * 4 + nt * 12)) }
        let pos = (0..<nv).map { SIMD3(rec[$0 * stride], rec[$0 * stride + 1], rec[$0 * stride + 2]) }
        let nj = ((js["joints"] as? [Any])?.count ?? 24) + ((js["extra"] as? [Any])?.count ?? 0)
        return Mesh(name: url.lastPathComponent, nv: nv, nt: nt, pos: pos, rec: rec, stride: stride, tri: tri, joints: nj)
    }

    func meshes() throws -> [Mesh] {
        let files = try FileManager.default.contentsOfDirectory(at: Self.modelDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "bin" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let ms = try files.compactMap { try Self.load($0) }
        XCTAssertGreaterThanOrEqual(ms.count, 6, "몸 그물(.bin)을 찾지 못함: \(Self.modelDir.path)")
        return ms
    }

    /// 그물이 닫혀 있어야 — 한 삼각형에만 쓰인 모서리(구멍 가장자리)가 없어야 함. 같은 자리 점은 하나로 봄 (무늬 펼침으로 갈라진 점)
    func testEveryBodyMeshIsClosed() throws {
        for m in try meshes() {
            var weld = [SIMD3<Int32>: Int32](); var id = [Int32](repeating: 0, count: m.nv)
            for i in 0..<m.nv {
                let k = SIMD3<Int32>((m.pos[i] * 1e5).rounded(.toNearestOrEven))
                if let w = weld[k] { id[i] = w } else { let w = Int32(weld.count); weld[k] = w; id[i] = w }
            }
            var edges = [Int64: Int]()
            for t in 0..<m.nt {
                let a = id[Int(m.tri[t * 3])], b = id[Int(m.tri[t * 3 + 1])], c = id[Int(m.tri[t * 3 + 2])]
                for (p, q) in [(a, b), (b, c), (c, a)] {
                    let e = Int64(min(p, q)) << 32 | Int64(max(p, q))
                    edges[e, default: 0] += 1
                }
            }
            let open = edges.filter { $0.value == 1 }
            var ys = [Float]()
            for (e, _) in open.prefix(40) { ys.append(m.pos[id.firstIndex(of: Int32(e >> 32))!].y) }
            XCTAssertEqual(open.count, 0, "\(m.name): 그물에 구멍 — 가장자리 모서리 \(open.count)개 (높이 \(ys.min() ?? 0)~\(ys.max() ?? 0)m). 만들기 상자가 몸을 자르지 않는지 보기")
        }
    }

    /// 모든 점에 뼈 무게가 있어야 (무게 합 1) — 무게 없는 점은 움직일 때 제자리에 남아 몸이 찢어져 보임
    func testEveryVertexIsSkinned() throws {
        for m in try meshes() where m.stride >= 21 {
            var bad = 0
            for i in 0..<m.nv {
                let o = i * m.stride + 17
                let s = m.rec[o] + m.rec[o + 1] + m.rec[o + 2] + m.rec[o + 3]
                if abs(s - 1) > 0.01 { bad += 1 }
            }
            XCTAssertEqual(bad, 0, "\(m.name): 뼈 무게 합이 1이 아닌 점 \(bad)개")
        }
    }

    /// 점 무게의 뼈 번호가 뼈(24) + 덧뼈(0.14.28 닥스훈트 등뼈 7마디·귀 3마디) 안에 있어야 — 벗어나면 앱이 그 몸 파일을 못 읽음
    func testBoneIndicesInRange() throws {
        for m in try meshes() where m.stride >= 21 {
            var bad = 0
            for i in 0..<m.nv {
                for k in 0..<4 {
                    let b = Int(m.rec[i * m.stride + 13 + k].rounded()), w = m.rec[i * m.stride + 17 + k]
                    if w > 0 && (b < 0 || b >= m.joints) { bad += 1 }
                }
            }
            XCTAssertEqual(bad, 0, "\(m.name): 뼈 번호가 뼈 수(\(m.joints)) 밖인 무게 \(bad)개")
        }
    }
}
