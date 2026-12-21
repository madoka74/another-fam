import XCTest
import Foundation
import simd

/// [0.14.33] 형선님 12/21 2번 '한 바퀴 돌거나 크게 돌 때 뒷발목이 갑자기 엄청 가늘어짐 (벌써 여러 번 고쳤다고 한 것)'.
/// 원인 (tools 로 앱과 같은 셈 — 뼈·점 무게로 몸 그물을 옮겨 잼): 동작 만들기(tools/dog_anim.py)의 다리 IK 가 발을 늘 동작 처음 쪽(0°)으로 두어,
/// 몸이 돌아서는 동작에서 발목·손목이 몸과 함께 돈 만큼 비틀렸음 — turn_back·spin 180°, turn_l·r 85~89°. 한 관절이 그만큼 비틀리면 점 무게 섞기에서
/// 그 둘레 살이 한 점으로 꼬여 발목 둘레가 처음의 2~7% 까지 줄었음 (여섯 종 모두, 코카가 털이 길어 가장 눈에 띔).
/// 0.14.6 발 고정(FootLock)·0.14.11 hockShare 는 앱에서 더 비트는 것을 막았지만 동작 파일 자체의 비틀림은 그대로였음.
/// 이 검사: 모든 종·모든 몸 동작·모든 장에서 손목·발목(과 그 위 마디)의 비틀림(뼈 축 둘레 돌림)이 90° 를 넘으면 실패
final class AnimTwistTests: XCTestCase {
    struct Anim { var name: String; var stride: Int; var frames: [Int16]; var clips: [[String: Any]] }

    static func chunk(_ url: URL, _ magic: String) throws -> (json: [String: Any], body: Data)? {
        let d = try Data(contentsOf: url)
        guard d.count > 8, d.prefix(4) == Data(magic.utf8) else { return nil }
        let jl = Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
        guard let js = try JSONSerialization.jsonObject(with: d.subdata(in: 8..<(8 + jl))) as? [String: Any] else { return nil }
        return (js, d.subdata(in: (8 + jl)..<d.count))
    }
    static func v3(_ a: Any?) -> SIMD3<Float> {
        let l = (a as? [NSNumber]) ?? []
        return l.count >= 3 ? SIMD3<Float>(l[0].floatValue, l[1].floatValue, l[2].floatValue) : .zero
    }

    /// 뼈 j 의 지역 돌림 q 에서 그 뼈 축(쉬는 자세의 다음 뼈 쪽, 발목·손목은 발바닥 쪽) 둘레 비틀림 (도)
    static func twist(_ q: simd_quatf, axis a: SIMD3<Float>) -> Float {
        let ax = simd_normalize(a)
        let p = simd_dot(q.imag, ax) * ax
        let t = simd_quatf(ix: p.x, iy: p.y, iz: p.z, r: q.real)
        let n = simd_length(t.vector)
        guard n > 1e-6 else { return 180 }
        let deg = simd_normalize(t).angle * 180 / .pi
        return deg > 180 ? 360 - deg : deg
    }

    func testNoTwistedAnklesInAnyClip() throws {
        let dir = MeshTests.modelDir
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasSuffix("_anim.bin") }
        XCTAssertGreaterThanOrEqual(files.count, 6)
        var lines: [String] = []
        for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let model = String(f.lastPathComponent.dropLast("_anim.bin".count))
            guard let (am, ab) = try Self.chunk(f, "AFA1"), let (m, _) = try Self.chunk(dir.appendingPathComponent(model + ".bin"), "AFD1"),
                  let js = m["joints"] as? [[String: Any]], js.count == 24 else { XCTFail("\(model): 파일을 못 읽음"); continue }
            let rest = js.map { Self.v3($0["r"]) }
            let pawF = Self.v3(m["pawFront"]), pawH = Self.v3(m["pawHind"])
            let stride = (am["stride"] as? NSNumber)?.intValue ?? 103
            var fr = [Int16](repeating: 0, count: ab.count / 2)
            _ = fr.withUnsafeMutableBytes { ab.copyBytes(to: $0) }
            // 다리 아래 두 마디 (팔꿈치·손목, 무릎·발목)
            let joints: [(Int, SIMD3<Float>)] = [(13, rest[14] - rest[13]), (14, pawF), (16, rest[17] - rest[16]), (17, pawF),
                                                 (19, rest[20] - rest[19]), (20, pawH), (22, rest[23] - rest[22]), (23, pawH)]
            var worst: (Float, String) = (0, "-")
            for c in (am["clips"] as? [[String: Any]]) ?? [] {
                guard let name = c["name"] as? String, ((c["mask"] as? String) ?? "") != "head" else { continue }
                let n = (c["n"] as? NSNumber)?.intValue ?? 0, off = ((c["off"] as? NSNumber)?.intValue ?? 0) / 2
                for k in 0..<n {
                    let o = off + k * stride
                    guard o + 3 + 24 * 4 <= fr.count else { break }
                    for (j, ax) in joints {
                        let b = o + 3 + j * 4
                        let q = simd_quatf(ix: Float(fr[b + 1]) / 32767, iy: Float(fr[b + 2]) / 32767, iz: Float(fr[b + 3]) / 32767, r: Float(fr[b]) / 32767)
                        let t = Self.twist(q, axis: ax)
                        if t > worst.0 { worst = (t, "\(name)@\(k) 뼈\(j)") }
                    }
                }
            }
            lines.append(String(format: "%@ 가장 큰 비틀림 %.0f° (%@)", model, worst.0, worst.1))
            XCTAssertLessThanOrEqual(worst.0, 90, "\(model): \(worst.1) 에서 다리 끝 마디가 \(Int(worst.0))° 비틀림 — 그 둘레 살이 꼬여 가늘어짐")
        }
        print("ANIMTWIST " + lines.joined(separator: " · "))
    }

    /// [0.14.34] 형선님 12/21 2번 — 닥스훈트만 빙글 돌기·뒤돌기에서 발목이 여전히 가늘어짐 (0.14.33 뒤 남은 것).
    /// 원인: 동작 만들기가 몸을 돌린 발 자리에 다리 길이 비율(닥스훈트 0.71)을 한 번 더 곱해 발이 몸 밑에 못 닿음 → 몸이 4~5cm 주저앉고
    /// 손목·발목이 88~107° 꺾여(다른 종 33~59°) 그 둘레가 0.36~0.48 로 줄었음 (비틀림은 2~11° 뿐).
    /// 이 검사: 모든 종의 제자리 돌기·뒤돌기·빙글 돌기에서 손목·발목 꺾임이 70° 를 넘거나 몸이 3cm 넘게 주저앉으면 실패 (결과 ANIMTURN 줄)
    func testTurnsKeepLegsUnder() throws {
        let dir = MeshTests.modelDir
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasSuffix("_anim.bin") }
        XCTAssertGreaterThanOrEqual(files.count, 6)
        var lines: [String] = []
        for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let model = String(f.lastPathComponent.dropLast("_anim.bin".count))
            guard let (am, ab) = try Self.chunk(f, "AFA1") else { XCTFail("\(model): 파일을 못 읽음"); continue }
            let stride = (am["stride"] as? NSNumber)?.intValue ?? 103
            var fr = [Int16](repeating: 0, count: ab.count / 2)
            _ = fr.withUnsafeMutableBytes { ab.copyBytes(to: $0) }
            var bend: (Float, String) = (0, "-"), drop: (Float, String) = (0, "-")
            for c in (am["clips"] as? [[String: Any]]) ?? [] {
                guard let name = c["name"] as? String, ["turn_l", "turn_r", "turn_back", "spin_l", "spin_r"].contains(name) else { continue }
                let n = (c["n"] as? NSNumber)?.intValue ?? 0, off = ((c["off"] as? NSNumber)?.intValue ?? 0) / 2
                for k in 0..<n {
                    let o = off + k * stride
                    guard o + 3 + 24 * 4 <= fr.count else { break }
                    let y = -Float(fr[o + 1]) / 20000
                    if y > drop.0 { drop = (y, "\(name)@\(k)") }
                    for j in [14, 17, 20, 23] {
                        let b = o + 3 + j * 4
                        let q = simd_quatf(ix: Float(fr[b + 1]) / 32767, iy: Float(fr[b + 2]) / 32767, iz: Float(fr[b + 3]) / 32767, r: Float(fr[b]) / 32767)
                        var a = simd_normalize(q).angle * 180 / .pi
                        if a > 180 { a = 360 - a }
                        if a > bend.0 { bend = (a, "\(name)@\(k) 뼈\(j)") }
                    }
                }
            }
            lines.append(String(format: "%@ 꺾임 %.0f° (%@) 주저앉음 %.1fcm (%@)", model, bend.0, bend.1, drop.0 * 100, drop.1))
            XCTAssertLessThanOrEqual(bend.0, 70, "\(model): \(bend.1) 손목·발목이 \(Int(bend.0))° 꺾임 — 발이 몸 밑에 못 닿는 것")
            XCTAssertLessThanOrEqual(drop.0, 0.03, "\(model): \(drop.1) 몸이 \(drop.0 * 100)cm 주저앉음 — 발이 몸 밑에 못 닿는 것")
        }
        print("ANIMTURN " + lines.joined(separator: " · "))
    }
}
