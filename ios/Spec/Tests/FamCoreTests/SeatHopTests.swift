import XCTest
import Foundation
import simd
@testable import FamCore

/// 0.14.10 툭툭·이리와로 앉은 내 곁 자리에 오르기 (FamCore/SeatHop.swift — 앱 Dog.seatHop 이 같은 함수를 씀).
/// 방을 단순하게 흉내 냄: 가구 = 높이 있는 사각형, 길찾기 칸 = 8cm (가구·내 몸 둘레 칸은 못 감, 앱 NavGrid 처럼 둘레 한 칸 더 막음),
/// 앉은 몸 어림은 앱 PlaySession.updateBody 와 같은 모양(의자: 엉덩이 + 종아리·발 / 바닥: 엉덩이 + 다리 + 책상다리)을 일부러 어긋나게(자리·방향·키) 둠.
/// 면 사각형도 실제 가구와 어긋나게(돌아감·작음·방석과 합쳐진 둘레 사각형·높이 어긋남) 줌. 자리마다 수백 번 무작위로 돌려 성공률을 셈.
final class SeatHopTests: XCTestCase {
    typealias V2 = SIMD2<Float>

    // MARK: 정해진 무작위 (돌릴 때마다 같은 수)
    struct RNG {
        var s: UInt64
        mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
        mutating func u(_ a: Float, _ b: Float) -> Float { a + (b - a) * Float(next() >> 40) / Float(1 << 24) }
        mutating func sign() -> Float { next() & 1 == 0 ? -1 : 1 }
        mutating func gauss(_ sd: Float) -> Float { let a = max(1e-6, u(0, 1)), b = u(0, 1); return sd * sqrt(-2 * log(a)) * cos(2 * .pi * b) }
        mutating func pick(_ xs: [Float]) -> Float { xs[Int(next() % UInt64(xs.count))] }
    }

    // MARK: 방
    struct Box { var r: SeatHop.Rect; var top: Float }
    final class World {
        var furn: [Box] = []
        var legs: [(V2, Float)] = []                    // 스캔 그물에 잡힌 내 다리 (바닥 칸만 막음)
        var sag: (V2, Float)?                           // 앉은 자리 방석 꺼짐
        let cell: Float = 0.08
        var body: [(V2, Float)] = []
        var cache: [Int: Bool] = [:]
        func surf(_ p: V2) -> Float {
            var y: Float = 0
            for f in furn where f.r.inside(p) { y = max(y, f.top) }
            if let sg = sag, y > 0.2 { y -= sg.1 * max(0, 1 - simd_distance(p, sg.0) / 0.35) }
            return y
        }
        func blocked(_ c: V2) -> Bool {
            if furn.contains(where: { $0.top > 0.03 && $0.r.inside(c) }) { return true }
            return legs.contains { simd_distance(c, $0.0) < $0.1 }
        }
        /// 앱 NavGrid.walkable 처럼: 바닥이고, 둘레 3×3 칸에 막힌 것이 없고, 내 몸 둘레(반지름 + 5cm) 밖
        func walk(_ p: V2) -> Bool {
            let i = Int(floor(p.x / cell)), j = Int(floor(p.y / cell))
            let key = (i + 5000) * 10000 + (j + 5000)
            if let v = cache[key] { return v }
            let c = V2((Float(i) + 0.5) * cell, (Float(j) + 0.5) * cell)
            var ok = surf(c) < 0.03 && !body.contains { simd_distance(c, $0.0) < $0.1 }
            if ok {
                outer: for di in -1...1 { for dj in -1...1 where blocked(c + V2(Float(di), Float(dj)) * cell) { ok = false; break outer } }
            }
            cache[key] = ok
            return ok
        }
        func setBody(_ caps: [SeatHop.Cap]) {
            body = []
            for c in caps {
                let n = max(1, Int(ceil(simd_distance(c.a, c.b) / 0.1)))
                for k in 0...n { body.append((c.a + (c.b - c.a) * (Float(k) / Float(n)), c.r + 0.05)) }
            }
            cache = [:]
        }
    }
    struct Scene { var w: World; var rect: SeatHop.Rect; var planeY: Float; var tap: V2; var hip: V2; var caps: [SeatHop.Cap] }

    static func rot(_ v: V2, _ a: Float) -> V2 { V2(v.x * cos(a) - v.y * sin(a), v.x * sin(a) + v.y * cos(a)) }
    static func chairCaps(_ h: V2, _ yaw: Float, _ k: Float = 1) -> [SeatHop.Cap] {
        let f = V2(sin(yaw), cos(yaw))
        return [SeatHop.Cap(h - f * 0.05 * k, h + f * 0.05 * k, 0.22 * k), SeatHop.Cap(h + f * 0.25 * k, h + f * 0.52 * k, 0.17 * k)]
    }
    static func floorCaps(_ h: V2, _ yaw: Float, _ k: Float = 1) -> [SeatHop.Cap] {
        let f = V2(sin(yaw), cos(yaw)), sd = V2(f.y, -f.x)
        return [SeatHop.Cap(h - f * 0.06 * k, h + f * 0.06 * k, 0.22 * k), SeatHop.Cap(h + f * 0.12 * k, h + f * 0.78 * k, 0.16 * k),
                SeatHop.Cap(h + (f * 0.30 - sd * 0.16) * k, h + (f * 0.30 + sd * 0.16) * k, 0.13 * k)]
    }
    static func box(_ c: V2, _ hx: Float, _ hz: Float, _ a: Float = 0) -> SeatHop.Rect {
        SeatHop.Rect(c: c, ax: rot(V2(1, 0), a), az: rot(V2(0, 1), a), half: V2(hx, hz))
    }

    struct SofaOpts { var rotErr: Float = 0; var shrink: Float = 0; var yawSd: Float = 20; var hipErr: Float = 0.10; var sag: Float = 0.04
        var table = false; var lean: Float = 0; var floorMode = false; var merge = false; var k: Float = 1; var planeDy: Float = 0 }
    /// 소파에 앉은 나, 옆 방석을 두드림 (소파 등받이는 −z 쪽, 앞이 +z)
    static func sofa(_ r: inout RNG, _ o: SofaOpts) -> Scene {
        let w = World()
        let depth = r.u(0.50, 0.65), hx = r.u(0.7, 1.1), y: Float = 0.42
        var rect = box(V2(0, 0), hx, depth / 2)
        w.furn.append(Box(r: rect, top: y))
        w.furn.append(Box(r: box(V2(0, -depth / 2 - 0.09), hx, 0.09), top: 0.80))
        let hip = V2(r.u(-hx + 0.35, hx - 0.35), -depth / 2 + r.u(0.16, 0.30))
        w.sag = (hip, o.sag)
        for sx: Float in [-0.1, 0.1] { w.legs.append((V2(hip.x + sx, depth / 2 + 0.12), 0.07)) }
        if o.table { w.furn.append(Box(r: box(V2(hip.x + r.u(-0.3, 0.3), depth / 2 + r.u(0.35, 0.5)), 0.5, 0.25), top: 0.42)) }
        let side = r.sign()
        let tap = V2(hip.x + side * r.u(0.25, 0.45), hip.y + r.u(-0.05, 0.25))
        var est = hip + V2(r.u(-o.hipErr, o.hipErr), r.u(-o.hipErr, o.hipErr))
        est.x += side * r.u(0, o.lean)                                          // 두드리느라 그쪽으로 숙여 엉덩이 어림이 끌려감
        let yaw = r.gauss(o.yawSd) * .pi / 180
        let caps = o.floorMode ? floorCaps(est, yaw, o.k) : chairCaps(est, yaw, o.k)
        let rr = o.rotErr * r.u(-1, 1)
        rect = box(V2(r.u(-o.shrink, o.shrink), r.u(-o.shrink, o.shrink)), hx - r.u(0, o.shrink), depth / 2 - r.u(0, o.shrink), rr)
        if o.merge {
            // 소파 앞 옆에 놓인 방석·스툴이 한 평면으로 합쳐져 둘레 사각형이 그 사이 바닥까지 덮음
            let ox = hip.x + r.u(-0.2, 0.8) * r.sign(), oz = depth / 2 + r.u(0.25, 0.6)
            w.furn.append(Box(r: box(V2(ox, oz), 0.25, 0.25), top: y - r.u(0, 0.05)))
            let x0 = min(-hx, ox - 0.25), x1 = max(hx, ox + 0.25), z0 = -depth / 2, z1 = oz + 0.25
            rect = box(V2((x0 + x1) / 2, (z0 + z1) / 2), (x1 - x0) / 2, (z1 - z0) / 2)
        }
        return Scene(w: w, rect: rect, planeY: y + r.u(-o.planeDy, o.planeDy), tap: tap, hip: hip, caps: caps)
    }
    /// 의자에 앉은 나, 곁 스툴을 두드림
    static func stool(_ r: inout RNG) -> Scene {
        let w = World(), y: Float = 0.45
        w.furn.append(Box(r: box(V2(0, 0), 0.22, 0.22), top: y))
        w.furn.append(Box(r: box(V2(0, -0.26), 0.22, 0.04), top: 0.9))
        let side = r.sign(), gap = r.u(0.08, 0.25), s = r.u(0.17, 0.22)
        let st = box(V2(side * (0.22 + gap + s), r.u(-0.1, 0.1)), s, s)
        let sy = r.u(0.40, 0.48)
        w.furn.append(Box(r: st, top: sy))
        let hip = V2(0, -0.05)
        w.legs = [(V2(-0.1, 0.35), 0.07), (V2(0.1, 0.35), 0.07)]
        let caps = chairCaps(hip + V2(r.u(-0.08, 0.08), r.u(-0.08, 0.08)), r.gauss(20) * .pi / 180)
        return Scene(w: w, rect: st, planeY: sy, tap: st.c + V2(r.u(-0.05, 0.05), r.u(-0.05, 0.05)), hip: hip, caps: caps)
    }
    /// 혼자 의자에 앉아 의자 바로 옆(허벅지 곁)을 두드림 — 자리가 없음 (무릎으로 가야 함)
    static func chairOnly(_ r: inout RNG) -> Scene {
        let w = World(), y: Float = 0.45
        let ch = box(V2(0, 0), 0.22, 0.22)
        w.furn.append(Box(r: ch, top: y))
        w.furn.append(Box(r: box(V2(0, -0.26), 0.22, 0.04), top: 0.9))
        let hip = V2(0, -0.05)
        return Scene(w: w, rect: ch, planeY: y, tap: V2(r.sign() * 0.17, 0), hip: hip, caps: chairCaps(hip, 0))
    }
    static func petPos(_ r: inout RNG, _ w: World, _ hip: V2) -> V2 {
        while true {
            let p = hip + rot(V2(0, 1), r.u(-2, 2)) * r.u(0.5, 2.0)
            if w.surf(p) < 0.05 { return p }
        }
    }

    /// 앱 Dog.seatHop 과 같은 순서: 손 자리로 몸 어림 맞춤 → 디딜 면 높이 = 두드린 곳 실제 높이 → 계획
    static func plan(_ sc: Scene, g: Float, pet: V2, tally: inout SeatHop.Tally) -> SeatHop.Plan? {
        let w = sc.w
        w.setBody(sc.caps)                                  // 길찾기 칸은 (어긋난) 몸 어림 그대로 막음
        let caps = SeatHop.fitCaps(sc.caps, tap: sc.tap, g: g)
        let tapY = w.surf(sc.tap)                           // 앱: 두드린 곳 아래 스캔 그물 높이
        let lo = min(tapY, sc.planeY) - 0.04, hi = max(tapY, sc.planeY) + 0.05
        func on(_ p: V2) -> Bool { let s = w.surf(p); return s > lo && s <= hi }
        func walkCell(_ p: V2) -> Bool { w.walk(p) }
        return SeatHop.plan(rect: sc.rect, aim: sc.tap, tap: sc.tap, g: g, pet: pet, caps: caps,
            floor: walkCell,
            hop: { q, l in [0.25, 0.5, 0.75].allSatisfy { (t: Float) in w.surf(q + (l - q) * t) <= tapY + 0.10 } },
            support: { l, d, nearTap in
                guard on(l) else { return false }
                for ax in [d, sc.rect.long] {
                    let n = SeatHop.paws(l, dir: simd_normalize(ax), g: g).filter(on).count
                    if n == 4 || (nearTap && n >= 3) { return true }
                }
                return false
            }, tally: &tally)
    }

    /// 성공률 (%) 과 계획 검사: 내려앉을 자리는 실제 면 위·실제 몸에서 떨어짐, 뛸 자리는 실제 바닥, 길이 한도 안
    static func rate(_ name: String, n: Int = 200, seed: UInt64 = 7, _ make: (inout RNG) -> Scene) -> Float {
        var r = RNG(s: seed)
        var ok = 0
        var t = SeatHop.Tally()
        for _ in 0..<n {
            let sc = make(&r)
            let g = r.pick([0.6, 0.8, 0.91, 1.0])
            let pet = petPos(&r, sc.w, sc.hip)
            var one = SeatHop.Tally()
            if let p = plan(sc, g: g, pet: pet, tally: &one) {
                ok += 1
                let ty = sc.w.surf(sc.tap)
                XCTAssert(sc.w.surf(p.land) > ty - 0.05, "\(name): 내려앉을 자리가 면 위가 아님")
                XCTAssert(sc.w.surf(p.takeoff) < 0.03, "\(name): 뛸 자리가 바닥이 아님")
                XCTAssertLessThanOrEqual(simd_distance(p.takeoff, p.land), SeatHop.maxLen + 0.01)
                XCTAssertLessThanOrEqual(simd_distance(p.land, sc.tap), SeatHop.reach + 0.01)
                // 실제 엉덩이(어림 아닌 진짜 자리)에 내려앉지 않음: 엉덩이 가운데에서 몸 반 + 12cm 넘게
                XCTAssertGreaterThan(simd_distance(p.land, sc.hip), 0.10 * g + 0.12, "\(name): 실제 엉덩이 자리에 내려앉음")
            } else {
                t.spots += one.spots; t.floor += one.floor; t.body += one.body; t.noFloor += one.noFloor; t.path += one.path; t.surface += one.surface
            }
        }
        let pct = Float(ok) / Float(n) * 100
        print("SeatHop \(name): \((pct * 10).rounded() / 10)% (\(ok)/\(n)) 못 찾은 까닭 합: \(t.text)")
        return pct
    }

    // MARK: 검사

    func testSofaBasic() { XCTAssertGreaterThanOrEqual(Self.rate("소파 기본") { Self.sofa(&$0, SofaOpts()) }, 92) }
    func testSofaPlaneTilted() {
        XCTAssertGreaterThanOrEqual(Self.rate("소파 면 사각형 25° 돌아감·10cm 작음") { Self.sofa(&$0, SofaOpts(rotErr: 25 * .pi / 180, shrink: 0.10)) }, 85)
    }
    /// 숙임: 엉덩이 어림은 5초 평균이라 두드리며 2~3초 숙이면 그쪽으로 15cm 남짓 끌림. (30cm 넘게 끌려 어림이 손보다 더 나가면
    /// 손 자리 맞춤이 거꾸로 실제 엉덩이 쪽을 비워 그 위에 내려앉을 수 있음 — 처음 돌린 검사에서 봄, 앱 전 방법도 같음)
    func testSofaLean() { XCTAssertGreaterThanOrEqual(Self.rate("소파 두드리는 쪽으로 숙임 (엉덩이 어림 15cm 까지 끌림)") { Self.sofa(&$0, SofaOpts(lean: 0.15)) }, 90) }
    func testSofaTallLean() { XCTAssertGreaterThanOrEqual(Self.rate("소파 큰 키 ×1.15 + 숙임 10cm") { Self.sofa(&$0, SofaOpts(lean: 0.10, k: 1.15)) }, 85) }
    func testSofaFloorMode() { XCTAssertGreaterThanOrEqual(Self.rate("소파인데 바닥 앉기로 봄") { Self.sofa(&$0, SofaOpts(floorMode: true)) }, 88) }
    func testSofaMergedPlane() { XCTAssertGreaterThanOrEqual(Self.rate("소파 + 앞 방석이 한 면 (둘레 사각형이 바닥 덮음)") { Self.sofa(&$0, SofaOpts(merge: true)) }, 88) }
    func testSofaPlaneHeightOff() { XCTAssertGreaterThanOrEqual(Self.rate("소파 평면 높이 ±10cm 어긋남") { Self.sofa(&$0, SofaOpts(planeDy: 0.10)) }, 92) }
    func testSofaTableFront() { XCTAssertGreaterThanOrEqual(Self.rate("소파 앞 낮은 탁자") { Self.sofa(&$0, SofaOpts(table: true)) }, 90) }
    func testStoolBesideChair() { XCTAssertGreaterThanOrEqual(Self.rate("의자 곁 스툴") { Self.stool(&$0) }, 95) }
    /// 의자 하나뿐: 곁에 자리가 없으니 계획이 없어야 (앱은 무릎·내 곁으로)
    func testChairOnlyNoRoom() { XCTAssertEqual(Self.rate("의자 하나뿐 (자리 없음이 맞음)", n: 60) { Self.chairOnly(&$0) }, 0) }

    /// 손 자리 맞춤은 12cm 까지만, 손이 몸 어림 밖이면 그대로
    func testFitCaps() {
        let caps = Self.chairCaps(V2(0, 0), 0)
        let far = SeatHop.fitCaps(caps, tap: V2(0.6, 0), g: 1)
        XCTAssertEqual(far[0].a.x, caps[0].a.x, accuracy: 1e-5)
        let near = SeatHop.fitCaps(caps, tap: V2(0.2, 0), g: 1)
        let moved = simd_distance(near[0].a, caps[0].a)
        XCTAssertGreaterThan(moved, 0.01)
        XCTAssertLessThanOrEqual(moved, SeatHop.maxFit + 1e-4)
        XCTAssertLessThan(near[0].a.x, caps[0].a.x)          // 두드린 곳(+x)에서 멀어지는 쪽
    }
    /// 뛰기 직전 검사: 엉덩이 위·다리를 가로지르는 길은 안 됨, 곁 자리는 됨
    func testJumpClear() {
        let caps = Self.chairCaps(V2(0, 0), 0)
        XCTAssertFalse(SeatHop.jumpClear(caps, from: V2(0, 0.9), land: V2(0.1, 0), g: 1))     // 엉덩이 위에 내려앉음
        XCTAssertFalse(SeatHop.jumpClear(caps, from: V2(-0.5, 0.45), land: V2(0.45, 0), g: 1)) // 다리 위를 가로질러
        XCTAssertTrue(SeatHop.jumpClear(caps, from: V2(0.55, 0.55), land: V2(0.5, 0), g: 1))   // 곁 앞에서 곧게
    }
}
