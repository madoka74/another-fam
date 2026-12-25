import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.51 문 물건의 자리: 앱 셈(Hold.swift)이 tools/hold_check.py 와 같은지 (그 도구가 모든 장난감 × 종 × 나이 × 자세의 닿음·뚫음을 잼), 내려놓아야 할 때, 기록
final class HoldTests: XCTestCase {
    static let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    static let doll: [SIMD3<Float>] = {
        let u = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AnotherFam/Model/blanky_toy.bin")
        guard let d = try? Data(contentsOf: u) else { return [] }
        let b = [UInt8](d)
        func u32(_ o: Int) -> UInt32 { UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24 }
        func f(_ o: Int) -> Float { Float(bitPattern: u32(o)) }
        return (0..<Int(u32(4))).map { SIMD3<Float>(f(12 + $0 * 24) * 0.2, f(16 + $0 * 24) * 0.2 - 0.1, f(20 + $0 * 24) * 0.2) }
    }()
    static func item(_ k: String) -> Hold.Item {
        switch k {
        case "blanky": return Hold.Item(points: doll)
        case "rope": return Hold.Item(half: SIMD3<Float>(0.105, 0.02, 0.02), thick: 0.022)
        case "squeak": return Hold.Item(half: SIMD3<Float>(0.06, 0.013, 0.022), thick: 0.018)
        case "ball": return Hold.Item(half: SIMD3<Float>(repeating: 0.027), thick: 0.054)
        case "rope_ring": return Hold.Item(half: SIMD3<Float>(0.068, 0.0125, 0.068), thick: 0.025, off: 0.055)
        default: return Hold.Item(half: SIMD3<Float>(0.092, 0.007, 0.092), center: SIMD3<Float>(0, 0.0065, 0), thick: 0.014, off: 0.082)
        }
    }
    struct Row: Decodable { var item, look, clip: String; var apex, bis, hq, m, at, ori: [Float]; var jaw, want: Float }

    func testSameAsTool() throws {
        XCTAssertGreaterThan(Self.doll.count, 3000)
        let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: Self.here.appendingPathComponent("hold_cases.json")))
        XCTAssertGreaterThan(rows.count, 100)
        for r in rows {
            let it = Self.item(r.item), who = "\(r.look) \(r.item) \(r.clip)"
            func v(_ a: [Float]) -> SIMD3<Float> { SIMD3<Float>(a[0], a[1], a[2]) }
            // 고개 회전 행렬(행 우선) → 회전: 앞(z)·위(y) 축을 맞춤
            let x = SIMD3<Float>(r.hq[0], r.hq[3], r.hq[6]), y = SIMD3<Float>(r.hq[1], r.hq[4], r.hq[7])
            let a = Hold.from(SIMD3<Float>(1, 0, 0), to: x, 1)
            let hq = Hold.from(a.act(SIMD3<Float>(0, 1, 0)), to: y, 1) * a
            let m = Hold.Mouth(apex: v(r.apex), bis: v(r.bis), head: hq, th: r.m[0], len: r.m[1], corner: r.m[2], cheek: r.m[3])
            XCTAssertEqual(Hold.jaw(it, it.s0, len: m.len, corner: m.corner, cheek: m.cheek, w: Hold.endWeight(it, head: hq)), r.jaw, accuracy: 0.01, who)
            let p = Hold.place(it, it.s0, m, flip: false, floor: 0)
            XCTAssertLessThan(simd_distance(p.at, v(r.at)), 0.0015, who)
            XCTAssertEqual(p.want, r.want, accuracy: 0.002, who)
            for (k, e) in [SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 1, 0), SIMD3<Float>(0, 0, 1)].enumerated() {
                XCTAssertLessThan(simd_distance(p.rot.act(e), SIMD3<Float>(r.ori[k], r.ori[3 + k], r.ori[6 + k])), 0.02, who)
            }
        }
    }

    /// 물어 드는 크기: 물건·종마다 예외 없이 크기에서
    func testTooBigToLift() {
        let d = Self.item("blanky")
        XCTAssertTrue(Hold.canLift(d, bodyLen: PetBody(cat: true, g: 1).length), "다 큰 고양이는 인형을 물어 듦")
        XCTAssertTrue(Hold.canLift(d, bodyLen: PetBody(cat: false, g: 1).length))
        XCTAssertFalse(Hold.canLift(d, bodyLen: PetBody(cat: true, g: 0.61).length), "60일 고양이는 제 몸만 한 인형을 못 듦")
        XCTAssertFalse(Hold.canLift(d, bodyLen: PetBody(cat: false, g: 0.53).length), "60일 말티즈도")
        XCTAssertTrue(Hold.canLift(Self.item("squeak"), bodyLen: PetBody(cat: true, g: 0.61).length))
    }

    /// 어느 길로 바뀌든 물고 노는 일이 아니면 내려놓음
    func testMay() {
        func ok(_ a: String, _ p: Int = 2, box: Bool = false, _ post: String = "stand", cat: Bool = true, _ t: Double = 3) -> Bool { Hold.may(act: a, phase: p, box: box, posture: post, cat: cat, held: t) }
        for a in ["toy", "fetch", "tug"] { XCTAssertTrue(ok(a)) }
        XCTAssertTrue(ok("scratch", 5, box: true)); XCTAssertFalse(ok("scratch", 5)); XCTAssertFalse(ok("scratch", 0, box: true))
        for a in ["idle", "wander", "sleep", "eat", "drink", "potty", "greet", "come", "ask", "petted", "held", "hand", "trick", "nurse", "perch", "watch", "zoom", "heel", "fall", "social", "hunt", "prey", "gate"] { XCTAssertFalse(ok(a), a) }
        XCTAssertTrue(ok("toy", 3, "side")); XCTAssertFalse(ok("toy", 3, "side", cat: false))
        XCTAssertFalse(ok("toy", 3, Hold.maxSec + 1 as Double))
    }
    private func ok(_ a: String, _ p: Int, _ t: Double) -> Bool { Hold.may(act: a, phase: p, box: false, posture: "stand", cat: true, held: t) }

    /// 기록: 문 물건 이름·시간·거리가 남고, 떨어져 있거나 너무 오래면 이상으로 셈
    func testWatch() {
        func run(gap: Float, from: Double) -> (AnomalyWatch, [String]) {
            let w = AnomalyWatch(); var out: [String] = []
            for i in 0..<120 {
                var s = AnomalyWatch.Sample(id: "a", name: "타샤", act: "idle", phase: 0, clip: "down", posture: "down", gait: nil, pos: .zero, yaw: 0, g: 1)
                s.support = 0; s.item = "blanky"; s.itemSec = from + Double(i) / 60; s.itemGap = gap; s.restful = true
                out += w.feed([s], t: Double(i) / 60).map(\.line)
            }
            return (w, out)
        }
        XCTAssertNil(run(gap: 0.004, from: 0).0.counts[.hold])
        let far = run(gap: 0.03, from: 0); XCTAssertEqual(far.0.counts[.hold], 1); XCTAssertTrue(far.1.contains { $0.contains("blanky") && $0.contains("3cm") }, "\(far.1)")
        let long = run(gap: 0, from: 60); XCTAssertEqual(long.0.counts[.hold], 1); XCTAssertTrue(long.1.contains { $0.contains("60초") }, "\(long.1)")
    }
}
