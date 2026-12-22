import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.36 손·빗이 몸에 닿는 자리 (FamCore TouchZone — 앱 Dog.bodyRegion 이 같은 셈을 씀). 형선님 12/22: 샴 빗질이 몸이 아니라 다리 곁에서만 됨.
/// 모든 종(Model/*.bin) × 몸 크기 0.35(갓 태어남 무렵)~1.0(다 큼):
/// · 빗을 든 손을 등·옆구리 털 끝에 대면 닿음 (손바닥이 털 끝에서 도구·손 두께만큼 떨어져 있어도)
/// · 맨손 손가락을 털 끝에 대면 닿음
/// · 털 끝에서 12cm 떨어진 손은 닿지 않음
/// 몸 그물을 고치거나 새 종을 넣으면 저절로 다시 잼 — 종마다 따로 적은 값 없음
final class TouchZoneTests: XCTestCase {
    func testHandAndBrushReachBodyAtEverySize() throws {
        let dir = MeshTests.modelDir
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "bin" }
        var seen = 0
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let m = try MeshTests.load(url), m.isPet, m.stride >= 21 else { continue }
            let d = try Data(contentsOf: url)
            let jl = Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
            let js = try JSONSerialization.jsonObject(with: d.subdata(in: 8..<(8 + jl))) as? [String: Any] ?? [:]
            let joints = (js["joints"] as? [[String: Any]]) ?? []
            let extra = (js["extra"] as? [[String: Any]]) ?? []
            func vec(_ a: Any?) -> SIMD3<Float> { let r = (a as? [Double]) ?? [0, 0, 0]; return SIMD3<Float>(Float(r[0]), Float(r[1]), Float(r[2])) }
            let rest = joints.map { vec($0["r"]) }
            guard rest.count >= 24 else { continue }
            let root = 0, spine = 1, chest = 2, head = 4
            var dom = [Int](repeating: 0, count: m.nv), fur = [Float](repeating: 0, count: m.nv), nrm = [SIMD3<Float>](repeating: .zero, count: m.nv)
            for i in 0..<m.nv {
                let o = i * m.stride
                var bk = 0
                for k in 1..<4 where m.rec[o + 17 + k] > m.rec[o + 17 + bk] { bk = k }
                dom[i] = Int(m.rec[o + 13 + bk].rounded())
                fur[i] = m.rec[o + 11]
                nrm[i] = simd_normalize(SIMD3<Float>(m.rec[o + 3], m.rec[o + 4], m.rec[o + 5]))
            }
            let nj = rest.count
            let torso: (Int) -> Bool = { j in j == root || j == spine || j == chest || (j >= nj && j - nj < extra.count && (extra[j - nj]["k"] as? String) == "mid") }
            let z = TouchZone.measure(pos: m.pos, fur: fur, dom: dom, torso: torso, head: head, root: rest[root], chest: rest[chest], headP: rest[head])
            let a = rest[root], b = rest[chest], ab = b - a
            let hc = rest[head] + TouchZone.headOff
            // 등·옆구리 점 (몸통 가운데 60%, 아래를 보지 않는 면)
            var pts: [Int] = []
            for i in 0..<m.nv where torso(dom[i]) && nrm[i].y > -0.3 {
                let t = simd_dot(m.pos[i] - a, ab) / simd_dot(ab, ab)
                if t > 0.2 && t < 0.8 { pts.append(i) }
            }
            XCTAssertGreaterThan(pts.count, 50, "\(m.name): 몸통 점이 너무 적음")
            for g: Float in [0.35, 0.5, 0.75, 1.0] {
                var tool = 0, bare = 0, far = 0
                for i in pts {
                    let p = m.pos[i], n = nrm[i], f = fur[i]
                    if z.region(p + n * (f + (TouchZone.handPad + TouchZone.toolPad) * 0.95 / g), a: a, b: b, hc: hc, girth: 1, headS: 1, g: g, pad: TouchZone.handPad + TouchZone.toolPad) != nil { tool += 1 }
                    if z.region(p + n * (f + TouchZone.handPad * 0.9 / g), a: a, b: b, hc: hc, girth: 1, headS: 1, g: g, pad: TouchZone.handPad) != nil { bare += 1 }
                    if z.region(p + n * (f + 0.12 / g), a: a, b: b, hc: hc, girth: 1, headS: 1, g: g, pad: TouchZone.handPad + TouchZone.toolPad) == nil { far += 1 }
                }
                let N = Float(pts.count)
                XCTAssertGreaterThanOrEqual(Float(tool) / N, 0.95, "\(m.name) 크기 \(g): 빗을 든 손을 등·옆구리에 대도 \(Int(100 * (1 - Float(tool) / N)))% 는 안 닿음")
                XCTAssertGreaterThanOrEqual(Float(bare) / N, 0.95, "\(m.name) 크기 \(g): 맨손을 등·옆구리에 대도 \(Int(100 * (1 - Float(bare) / N)))% 는 안 닿음")
                XCTAssertGreaterThanOrEqual(Float(far) / N, 0.95, "\(m.name) 크기 \(g): 털 끝에서 12cm 떨어진 손이 \(Int(100 * (1 - Float(far) / N)))% 닿음")
            }
            print("TOUCHZONE \(m.look) bodyR=\(z.bodyR) headR=\(z.headR)")
            seen += 1
        }
        XCTAssertGreaterThanOrEqual(seen, 6)
    }
}
