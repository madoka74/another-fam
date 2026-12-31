import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.87 내민 혀가 아랫입술 테두리 위로 넘어가는지 — 모든 종의 진짜 몸 그물로 (형선님 12/31 '아래 입의 테두리가 혀 위로 겹쳐지네')
final class TongueTests: XCTestCase {
    private func v3(_ a: Any?) -> SIMD3<Float>? {
        guard let l = (a as? [Any])?.compactMap({ ($0 as? NSNumber)?.floatValue }), l.count == 3 else { return nil }
        return SIMD3<Float>(l[0], l[1], l[2])
    }

    func testTongueClearsLowerLip() throws {
        let files = try FileManager.default.contentsOfDirectory(at: MeshTests.modelDir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "bin" }
        var seen = 0
        for url in files {
            guard let m = try MeshTests.load(url), m.isPet, m.stride >= 21 else { continue }
            let d = try Data(contentsOf: url)
            let jl = Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
            let js = try JSONSerialization.jsonObject(with: d.subdata(in: 8..<(8 + jl))) as? [String: Any] ?? [:]
            guard let tp = v3(js["tongue"]), let ts = v3(js["tongueS"]), let lp = v3(js["mouthLow"]), let ls = v3(js["mouthLowS"]),
                  let mp = v3(js["mouth"]), let ms = v3(js["mouthS"]) else { continue }
            let names = ((js["joints"] as? [[String: Any]]) ?? []).map { ($0["n"] as? String) ?? "" }
            let jaw = names.firstIndex(of: "jaw") ?? 5
            var jv: [SIMD3<Float>] = []
            for v in 0..<m.nv {
                var w: Float = 0
                for k in 0..<4 where Int(m.rec[v * m.stride + 13 + k].rounded()) == jaw { w += m.rec[v * m.stride + 17 + k] }
                if w > 0.5 { jv.append(m.pos[v]) }
            }
            XCTAssertGreaterThan(jv.count, 50, "\(m.name): 턱 살을 못 찾음")
            let sh = TongueShape(p: tp, s: ts, floorTop: lp.y + ls.y, lipFront: mp.z + ms.z + 0.0016, rim: TongueShape.measure(jv, p: tp, s: ts))
            XCTAssertFalse(sh.rim.h.isEmpty, "\(m.name): 아랫입술 테두리를 못 잼")
            for (tv, jw) in [(0.5, 0.85), (0.8, 0.32), (0.9, 0.1), (1.0, 0.12), (1.0, 0.3)] as [(Float, Float)] {
                let g = sh.build(tv: tv, jaw: jw)
                XCTAssertEqual(g.pos.count, TongueShape.count)
                XCTAssertTrue(g.pos.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite } && g.nrm.allSatisfy { abs(simd_length($0) - 1) < 0.01 })
                let top = (0...TongueShape.ns).map { g.pos[$0 * TongueShape.nc + TongueShape.nc / 4] }
                let tip = top.map { $0.z }.max() ?? 0
                var cover: Float = 0
                for v in jv where abs(v.x) < ts.x * 0.85 && v.z > tp.z && v.z < tip {
                    guard let t = top.min(by: { abs($0.z - v.z) < abs($1.z - v.z) }) else { continue }
                    if v.y < t.y + 0.02 { cover = max(cover, v.y - t.y) }
                }
                XCTAssertLessThan(cover, 0.0002, "\(m.name) 혀 \(tv) 턱 \(jw): 아랫입술이 혀 위로 \(cover * 1000)mm")
            }
            seen += 1
        }
        XCTAssertGreaterThanOrEqual(seen, 6)
    }
}
