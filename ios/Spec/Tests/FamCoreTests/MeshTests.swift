import XCTest
import Foundation
import simd
@testable import FamCore

/// 팸 몸 그물 검사 (0.14.22) — Model/*.bin (AFD1) 모든 종
/// 닥스훈트(0.14.18)는 머리를 들어 올리며 머리뼈 꼭대기가 만들기 상자 밖으로 나가 머리 위가 평평하게 잘려 구멍이 났음
/// (형선님 '머리 안이 비어 보임'). 몸·턱·귀 그물이 모두 닫혀 있는지(가장자리 모서리 0), 뼈 무게가 모든 점에 있는지 봄.
/// 새 종을 넣으면 .bin 만 있으면 저절로 검사됨.
final class MeshTests: XCTestCase {
    struct Mesh { var name: String; var nv: Int; var nt: Int; var pos: [SIMD3<Float>]; var rec: [Float]; var stride: Int; var tri: [UInt32]; var joints = 24
        var groups: [Int] = []; var look = ""; var cat = false; var isPet = false }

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
        let uv1 = (js["uv1"] as? Int) == 1 ? nv * 8 : 0          // 0.14.40 빛깔 그림 좌표 (삼각형 뒤 nv × 2 float)
        let stride = (d.count - body - nt * 12 - uv1) / (nv * 4)
        var rec = [Float](repeating: 0, count: nv * stride)
        var tri = [UInt32](repeating: 0, count: nt * 3)
        _ = rec.withUnsafeMutableBytes { d.copyBytes(to: $0, from: body..<(body + nv * stride * 4)) }
        _ = tri.withUnsafeMutableBytes { d.copyBytes(to: $0, from: (body + nv * stride * 4)..<(body + nv * stride * 4 + nt * 12)) }
        let pos = (0..<nv).map { SIMD3(rec[$0 * stride], rec[$0 * stride + 1], rec[$0 * stride + 2]) }
        let nj = ((js["joints"] as? [Any])?.count ?? 24) + ((js["extra"] as? [Any])?.count ?? 0)
        var m = Mesh(name: url.lastPathComponent, nv: nv, nt: nt, pos: pos, rec: rec, stride: stride, tri: tri, joints: nj)
        let jg = ((js["joints"] as? [[String: Any]]) ?? []).map { ($0["g"] as? Int) ?? 0 }
        let eg = ((js["extra"] as? [[String: Any]]) ?? []).map { ($0["g"] as? Int) ?? 0 }
        m.groups = jg + eg
        m.isPet = jg.count >= 24 && js["pawFront"] != nil
        m.look = (js["look"] as? String) ?? url.deletingPathExtension().lastPathComponent
        m.cat = (js["kind"] as? String) == "cat" || (js["species"] as? String) == "cat"
        return m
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

    /// 0.14.33 아기 얼굴·귀 비율 표 (Sim.swift BabyShape.adult) 가 몸 그물에서 잰 값과 같아야 — 그물을 고치거나 새 종을 넣으면 표도 고치라는 뜻.
    /// 잼: 점마다 무게가 가장 큰 뼈의 묶음(0 몸통 1 머리 2 주둥이 3 귀)으로 나눠, (머리+주둥이 앞뒤 길이)/(머리 가로 폭), (귀 세로 높이)/(머리 가로 폭)
    func testBabyShapeTableMatchesMesh() throws {
        var seen = 0
        for m in try meshes() where m.isPet && m.stride >= 21 {
            var lo = [Int: SIMD3<Float>](), hi = [Int: SIMD3<Float>]()
            for i in 0..<m.nv {
                var bk = 0
                for k in 1..<4 where m.rec[i * m.stride + 17 + k] > m.rec[i * m.stride + 17 + bk] { bk = k }
                let b = Int(m.rec[i * m.stride + 13 + bk].rounded())
                let gs = m.groups[b] == 2 ? [1, 2, 12] : (m.groups[b] == 1 ? [1, 12] : [m.groups[b]])   // 12 = 머리+주둥이
                for g in gs {
                    lo[g] = simd_min(lo[g] ?? m.pos[i], m.pos[i]); hi[g] = simd_max(hi[g] ?? m.pos[i], m.pos[i])
                }
            }
            guard let h0 = lo[12], let h1 = hi[12], let s0 = lo[1], let s1 = hi[1], let e0 = lo[3], let e1 = hi[3] else { XCTFail("\(m.name): 머리·귀 묶음 없음"); continue }
            let skullW = s1.x - s0.x
            let lw = (h1.z - h0.z) / skullW, ear = (e1.y - e0.y) / skullW
            guard let t = BabyShape.adult[m.look] else { XCTFail("\(m.name): BabyShape.adult 에 '\(m.look)' 없음 — 잰 값 (\(lw), \(ear)) 을 넣기"); continue }
            XCTAssertEqual(t.lw, lw, accuracy: 0.004, "\(m.name): 얼굴 길이/머리 폭 표 \(t.lw) ≠ 그물 \(lw)")
            XCTAssertEqual(t.ear, ear, accuracy: 0.004, "\(m.name): 귀 높이/머리 폭 표 \(t.ear) ≠ 그물 \(ear)")
            print("BABYSHAPE \(m.look) lw=\(lw) ear=\(ear)")
            seen += 1
        }
        XCTAssertGreaterThanOrEqual(seen, 6)
    }

    /// 규칙 자체: 기준 품종은 그대로, 다 자라면(머리 배율 1) 품종 그대로, 아기일수록 기준 품종 비율에 가까움
    func testBabyShapeConverges() {
        let r = BabyShape.scale(look: "dog", cat: false, head: 1.32, head0: 1.42, ear: 0.69)
        XCTAssertEqual(r.headZ, 1.32, accuracy: 1e-5); XCTAssertEqual(r.ear, 0.69 * 1.32, accuracy: 1e-5)
        for (look, cat) in [("dachshund", false), ("siamese", true), ("bengal", true)] {
            let a = BabyShape.scale(look: look, cat: cat, head: 1, head0: 1.42, ear: 1)
            XCTAssertEqual(a.headZ, 1, accuracy: 1e-5); XCTAssertEqual(a.ear, 1, accuracy: 1e-5)
            let b = BabyShape.scale(look: look, cat: cat, head: 1.42, head0: 1.42, ear: 0.5)
            let lwB = BabyShape.adult[look]!.lw * b.headZ / 1.42, lwR = (BabyShape.born[look] ?? BabyShape.adult[cat ? "cat" : "dog"]!).lw
            XCTAssertEqual(lwB, lwR, accuracy: 1e-4, "\(look): 갓난 아기 얼굴 길이/폭은 목표 비율(born, 없으면 기준 품종)과 같아야")
        }
    }
}
