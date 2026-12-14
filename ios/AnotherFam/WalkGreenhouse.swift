import Foundation
import RealityKit
import UIKit
import simd

// MARK: - 온실 정원 (0.13.40 — 고양이 탐험)
// 어나더 스페이스 '모든 방 한 테마'와 같음: 집 전체가 하나의 유리 온실. 규칙도 그대로 —
// · 창(유리벽) = 너머가 바깥일 때만. 벽 너머 2m 안에 집 안(걸을 수 있는 곳·가구)이 있으면 같은 세계 방이니 유리 없이 벽돌 벽(담쟁이)
// · 현실 벽·가구는 같은 자리·같은 크기의 가상 사물로 (벽 앞면 = 벽 줄 그대로, 띄우거나 늘리지 않음). 문 자리엔 아무것도 세우지 않음
// · 세계 물건(나무·집·생울타리)은 걸을 수 있는 곳 + 1.5m 밖. 유리 바로 밖 낮은 꽃밭만 60cm 밖부터
// · 지붕은 유리(흰 철골) — 하늘·구름·달·비·눈이 실제 그곳 시간·날씨 그대로 보이고, 비·눈은 지붕 위에서 멈춤
// 창밖은 어나더 스페이스 시골 테마(언덕 띠·먼 마을 띠·입체 시골집·넓은잎나무)를 따름. 블랭키씨는 바깥 길에서만 거닒

/// 온실에서 고양이·벌레·참새가 쓰는 자리 (저장 좌표·평면 좌표)
struct Greenhouse {
    var roofH: Float = 2.7
    /// 평면 칸(map.res)마다: 0 바깥 · 1 걸을 수 있는 곳 · 2 가구
    var inside: [UInt8] = []
    /// 칸마다 방 번호 (문 줄로 나눈 이어진 덩어리, -1 바깥)
    var region: [Int16] = []
    var regionN = 0
    /// 가구 기둥 표 (map.furnMap 은 부를 때마다 새로 만드니 한 번만)
    var furn: [SIMD2<Int32>: Float] = [:]
    /// 유리벽 줄 (평면: a·b, 안쪽 n)
    var glass: [(a: SIMD2<Float>, b: SIMD2<Float>, n: SIMD2<Float>)] = []
    /// 벽돌 벽 줄 (집 안끼리 맞댄 벽)
    var solid: [(a: SIMD2<Float>, b: SIMD2<Float>, n: SIMD2<Float>)] = []
    /// 창가 (평면: 유리 앞 바닥 자리, 바깥 방향)
    var windowSpots: [(p: SIMD2<Float>, out: SIMD2<Float>)] = []
    /// 작업대 위 토분 (저장 좌표 바닥 가운데, 반지름) — 고양이가 내려앉을 때 피함 (0.13.64)
    var pots: [(c: SIMD3<Float>, r: Float)] = []
    /// 고양이 선반·창턱 (평면 가운데·높이·길이 방향·안쪽 방향·반 크기·창가인지)
    struct Shelf { var c: SIMD2<Float>; var h: Float; var ax: SIMD2<Float>; var n: SIMD2<Float>; var half: SIMD2<Float>; var window: Bool }
    var shelves: [Shelf] = []
    /// 나비가 내려앉는 꽃 자리 (저장 좌표)
    var flowers: [SIMD3<Float>] = []
    /// 집 자리 (0.13.81): 집 안 칸 + 집 안 칸에 둘러싸인 빈 칸(스캔 안 된 벽장·두꺼운 벽 등) — 비·눈을 내리지 않는 기준.
    /// 벽 두께·스캔 안 된 곳은 집 안 칸이 아니라, 그 자리에 바깥 비가 내려 방 안에서 보였음
    var footprint: [UInt8] = []
    /// 밤 등불 (저장 좌표) — 나방이 모여듦
    var lamps: [SIMD3<Float>] = []
    /// 유리 밖 잔디의 참새 (저장 좌표)
    var birds: [Sparrow] = []
    struct Sparrow { var e: Entity; var p: SIMD3<Float>; var yaw: Float; var next: Double; var fly: (from: SIMD3<Float>, to: SIMD3<Float>, t: Float, dur: Float)?; var hopT: Float = 0; var hopFrom = SIMD3<Float>(0, 0, 0); var hopTo = SIMD3<Float>(0, 0, 0) }
    var birdArea: [SIMD2<Float>] = []           // 참새가 앉는 잔디 자리 (평면)
}

extension WalkEnv {
    // MARK: 칸
    func ghIdx(_ p: SIMD2<Float>) -> Int? { map.cell(p) }
    func ghInside(_ p: SIMD2<Float>) -> Bool { ghIdx(p).map { gh.inside.count > $0 && gh.inside[$0] != 0 } ?? false }
    func ghWalk(_ p: SIMD2<Float>) -> Bool { ghIdx(p).map { gh.inside.count > $0 && gh.inside[$0] == 1 } ?? false }
    func ghRegion(_ p: SIMD2<Float>) -> Int { ghIdx(p).map { gh.region.count > $0 ? Int(gh.region[$0]) : -1 } ?? -1 }
    /// 둘레 r 안에 집 안 칸이 있는지
    func ghNearInside(_ p: SIMD2<Float>, _ r: Float) -> Bool {
        if ghInside(p) { return true }
        var k: Float = 0.1
        while k <= r + 1e-4 {
            for i in 0..<12 { let a = Float(i) * .pi / 6; if ghInside(p + V2(cos(a), sin(a)) * k) { return true } }
            k += 0.1
        }
        return false
    }
    func ghCellCenter(_ c: Int) -> SIMD2<Float> { V2(map.u0 + (Float(c % map.W) + 0.5) * map.res, map.v0 + (Float(c / map.W) + 0.5) * map.res) }

    /// 집 안 칸 · 방 나누기
    private func ghGrid() {
        let W = map.W, H = map.H
        guard map.walk.count == W * H else { return }
        var ins = [UInt8](repeating: 0, count: W * H)
        for c in 0..<(W * H) where map.walk[c] != 0 { ins[c] = 1 }
        let fc = map.furnCell
        gh.furn = map.furnMap
        for (k, h) in gh.furn where h >= 0.04 {
            let u0 = Float(k.x) * fc, v0 = Float(k.y) * fc
            let i0 = Int(((u0 - map.u0) / map.res).rounded(.down)), i1 = Int(((u0 + fc - map.u0) / map.res - 1e-3).rounded(.down))
            let j0 = Int(((v0 - map.v0) / map.res).rounded(.down)), j1 = Int(((v0 + fc - map.v0) / map.res - 1e-3).rounded(.down))
            if i1 < 0 || j1 < 0 || i0 >= W || j0 >= H { continue }
            for j in max(0, j0)...min(H - 1, j1) { for i in max(0, i0)...min(W - 1, i1) where ins[j * W + i] == 0 { ins[j * W + i] = 2 } }
        }
        gh.inside = ins
        // 집 자리: 바깥(격자 가장자리)에서 집 안 칸을 지나지 않고 닿는 빈 칸만 바깥, 나머지(둘러싸인 빈 칸)는 집 자리
        var outside = [Bool](repeating: false, count: W * H)
        var stack: [Int] = []
        for i in 0..<W { for j in [0, H - 1] where ins[j * W + i] == 0 && !outside[j * W + i] { outside[j * W + i] = true; stack.append(j * W + i) } }
        for j in 0..<H { for i in [0, W - 1] where ins[j * W + i] == 0 && !outside[j * W + i] { outside[j * W + i] = true; stack.append(j * W + i) } }
        while let c = stack.popLast() {
            let i = c % W, j = c / W
            for (a, b) in [(i - 1, j), (i + 1, j), (i, j - 1), (i, j + 1)] where a >= 0 && b >= 0 && a < W && b < H {
                let n = b * W + a
                if !outside[n] && ins[n] == 0 { outside[n] = true; stack.append(n) }
            }
        }
        gh.footprint = outside.map { $0 ? 0 : 1 }
        // 방: 문 줄 칸을 막고 4방향 흐름 채우기 (문이 없는 공간은 이어진 곳 하나)
        var bar = [Bool](repeating: false, count: W * H)
        for d in map.doors {
            let L = simd_distance(d.a, d.b)
            let n = max(2, Int(L / (map.res * 0.5)))
            for k in 0...n {
                let p = d.a + (d.b - d.a) * (Float(k) / Float(n))
                if let c = map.cell(p) { bar[c] = true }
            }
        }
        var reg = [Int16](repeating: -1, count: W * H)
        var nreg: Int16 = 0
        for c0 in 0..<(W * H) where ins[c0] != 0 && !bar[c0] && reg[c0] < 0 {
            var st = [c0]
            reg[c0] = nreg
            while let c = st.popLast() {
                let i = c % W, j = c / W
                for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let a = i + di, b = j + dj
                    guard a >= 0, b >= 0, a < W, b < H else { continue }
                    let n = b * W + a
                    if ins[n] != 0 && !bar[n] && reg[n] < 0 { reg[n] = nreg; st.append(n) }
                }
            }
            nreg += 1
        }
        // 문 줄 칸은 곁의 방으로
        for c in 0..<(W * H) where bar[c] && ins[c] != 0 {
            let i = c % W, j = c / W
            for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let a = i + di, b = j + dj
                if a >= 0, b >= 0, a < W, b < H, reg[b * W + a] >= 0 { reg[c] = reg[b * W + a]; break }
            }
        }
        gh.region = reg
        gh.regionN = Int(nreg)
    }

    // MARK: 만들기
    func greenhouse() {
        ghGrid()
        let H = gh.roofH
        // 바깥 땅: 잔디 (집 둘레 정원 → 마을)
        groundStrip("grass", -150, 150, -150, 150, y: -0.01, tile: 3, k: 0.92)
        greenhouseWalls(H)
        greenhouseShelves()
        greenhouseRoof(H)
        greenhouseBenchPlants()
        greenhouseBaskets(H)
        greenhouseGarden()
        greenhouseVillage()
        // 먼 풍경 (어나더 스페이스 시골: 언덕 띠 + 먼 마을 띠)
        ring("pano_hills", r: 270, h: 68, y: -7, arcs: [0...(2 * .pi)], k: 1)
        ring(night ? "mid_village_night" : "mid_village", r: 100, h: 36, y: -4, arcs: [0...(2 * .pi)], k: night ? 1 : 0.95)
    }

    /// 벽 줄을 25cm 토막으로 나눠 '너머 2m 안에 집 안이 있는지'로 유리벽/벽돌벽을 정하고, 같은 종류 토막을 이어 곧은 줄로
    private func greenhouseWalls(_ H: Float) {
        var brick = WMesh(), cap = WMesh(), frame = WMesh(), glass = WMesh(), wallIn = WMesh(), ivyL = WMesh(), ivyD = WMesh(), lampM = WMesh()
        let step: Float = 0.25
        for (wi, w) in map.walls.enumerated() {
            let len = simd_distance(w.a, w.b)
            guard len > 0.01 else { continue }
            let dir = (w.b - w.a) / len, out = -w.n
            let n = max(1, Int((len / step).rounded(.up)))
            var kinds: [Bool] = []          // true = 유리 (너머가 바깥)
            for k in 0..<n {
                let p = w.a + dir * (len * (Float(k) + 0.5) / Float(n))
                var interior = false
                // 0.13.60: 토막 가운데 한 줄만 보던 것을 옆으로 ±35cm 세 줄로 — 문 옆·스캔 빈틈 앞 토막이 '너머가 바깥'으로 잘못 나와,
                // 방 사이 벽돌벽 중간에 유리 토막이 끼어 옆방이 훤히 비쳐 보였음
                for lat: Float in [0, -0.35, 0.35] where !interior {
                    var d: Float = 0.25
                    while d <= 2.0 && !interior { if ghInside(p + dir * lat + out * d) { interior = true }; d += 0.1 }
                }
                kinds.append(!interior)
            }
            // 벽돌벽 사이(또는 끝)에 낀 1.5m 안 유리 토막은 벽돌로 — 진짜 바깥 창은 그보다 길게 이어짐
            var r0 = 0
            while r0 < n {
                var r1 = r0
                while r1 + 1 < n && kinds[r1 + 1] == kinds[r0] { r1 += 1 }
                if kinds[r0] && r1 - r0 + 1 <= 6 && (r0 > 0 || r1 < n - 1) { for k in r0...r1 { kinds[k] = false } }
                r0 = r1 + 1
            }
            // 이어진 토막
            var k0 = 0
            let dz = Float(wi % 5) * 0.002
            while k0 < n {
                var k1 = k0
                while k1 + 1 < n && kinds[k1 + 1] == kinds[k0] { k1 += 1 }
                // 0.14.5: 벽 줄의 진짜 끝은 저장한 끝점 그대로 (곱해서 다시 구하면 소수점 끝자리가 달라져, 모서리에서 만나는 벽과 꼭짓점이 어긋날 수 있음)
                let a = k0 == 0 ? w.a : w.a + dir * (len * Float(k0) / Float(n)), b = k1 == n - 1 ? w.b : w.a + dir * (len * Float(k1 + 1) / Float(n))
                let L = simd_distance(a, b)
                let A = Q(a, 0), B = Q(b, 0)
                let d3 = simd_normalize(B - A)
                let o2 = map.ex * out.x + map.ez * out.y
                let o3 = simd_normalize(V3(o2.x, 0, o2.y))
                let mid = (A + B) / 2
                // 0.13.81: 모서리 틈 — 벽 끝이 맞닿는 벽 면에 딱 붙기만 해 그 줄 사이로 뒤(바깥·하늘)가 가늘게 비쳤음 (거의 모든 모서리).
                // 진짜 벽 끝에서, 맞닿는 벽 뒤로 갈 때만 그 부분 두께 + 1cm 늘림 (fences 와 같은 규칙)
                let atA = k0 == 0, atB = k1 == n - 1
                func ext(_ th: Float) -> (SIMD3<Float>, Float) {          // (가운데, 반 길이)
                    let ea = atA ? cornerExt(wi, atB: false, th) : 0, eb = atB ? cornerExt(wi, atB: true, th) : 0
                    return (mid + d3 * ((eb - ea) / 2), L / 2 + (ea + eb) / 2)
                }
                func ends(_ th: Float) -> (SIMD3<Float>, SIMD3<Float>) {
                    let ea = atA ? cornerExt(wi, atB: false, th) : 0, eb = atB ? cornerExt(wi, atB: true, th) : 0
                    return (A - d3 * ea, B + d3 * eb)
                }
                if kinds[k0] {
                    gh.glass.append((a, b, w.n))
                    // 벽돌 낮은 벽 (55cm) + 흰 나무 창턱 — 앞면 = 벽 줄
                    let (bm, bh) = ext(0.19), (cm, ch) = ext(0.21)
                    brick.box(bm + o3 * 0.09 + V3(0, 0.275, 0), V3(bh, 0.275 + dz, 0.09), ax: d3, az: o3, tile: 0.8)
                    cap.box(cm + o3 * 0.1 + V3(0, 0.57 + dz, 0), V3(ch, 0.02, 0.1), ax: d3, az: o3, tile: 1)
                    // 유리 (두 면) + 흰 철골: 세로 살 70cm 남짓마다, 가로 살 셋
                    let y0: Float = 0.59, y1 = H
                    let (ga, gb) = ends(0.07)
                    let g0 = ga + o3 * 0.06, g1 = gb + o3 * 0.06
                    glass.quad(g0 + V3(0, y0, 0), g1 + V3(0, y0, 0), g1 + V3(0, y1, 0), g0 + V3(0, y1, 0), normal: -o3)
                    glass.quad(g1 + V3(0, y0, 0), g0 + V3(0, y0, 0), g0 + V3(0, y1, 0), g1 + V3(0, y1, 0), normal: o3)
                    let nm = max(1, Int((L / 0.7).rounded()))
                    for m in 0...nm {
                        let q = A + d3 * (L * Float(m) / Float(nm)) + o3 * 0.06
                        frame.box(q + V3(0, (y0 + y1) / 2, 0), V3(0.016, (y1 - y0) / 2, 0.024), ax: d3, az: o3, tile: 1)
                    }
                    let (fm3, fh) = ext(0.09)
                    for y in [y0 + 0.02, Float(1.75), y1 - 0.03] {
                        frame.box(fm3 + o3 * 0.06 + V3(0, y + dz, 0), V3(fh, 0.016, 0.024), ax: d3, az: o3, tile: 1)
                    }
                    // 창가 (고양이 구경 자리): 유리 앞 30cm 바닥이 걸을 수 있는 곳이면 1m 마다
                    var s: Float = 0.4
                    while s < L - 0.3 {
                        let p = a + simd_normalize(b - a) * s + w.n * 0.3
                        if ghWalk(p) && ghWalk(p + w.n * 0.2) { gh.windowSpots.append((p, out)) }
                        s += 1.0
                    }
                } else {
                    // 벽돌 벽 (집 안끼리 맞댄 벽): 앞면 하나 + 위 갓돌. 담쟁이가 군데군데 타고 오름
                    gh.solid.append((a, b, w.n))
                    let (wa, wb) = ends(0.03)
                    // 0.14.5: 앞면을 벽 줄에 정확히 (어나더 스페이스 규칙: 벽은 칸 경계 줄에 정확히, 한쪽 면만). 전엔 벽마다 바깥으로 1mm 띄워,
                    // 늘림(cornerExt)이 걸리지 않는 모서리에서 두 벽 면 사이가 1~1.4mm 벌어져 그 틈으로 뒤(하늘·바깥)가 세로 점선처럼 비쳤음
                    let f0 = wa, f1 = wb
                    let u0 = -simd_distance(wa, A) / 0.8, u1 = (L + simd_distance(wb, B)) / 0.8
                    wallIn.quad(f0, f1, f1 + V3(0, H, 0), f0 + V3(0, H, 0), normal: -o3,
                                uv: (V2(u0, 0), V2(u1, 0), V2(u1, H / 0.8), V2(u0, H / 0.8)))
                    let (cm, ch) = ext(0.07)
                    cap.box(cm + o3 * 0.03 + V3(0, H - 0.02 + dz, 0), V3(ch, 0.03, 0.03), ax: d3, az: o3, tile: 1)
                    // 0.13.81: 같은 벽 줄에서 벽돌벽이 유리창으로 바뀌는 끝엔 벽 두께 마구리(13cm)를 세움 — 벽돌벽은 앞면 한 장뿐이라
                    // 그 끝 모서리와 유리 사이로 뒤가 가는 줄로 비쳤음
                    for (isEnd, e) in [(!atA, A), (!atB, B)] where isEnd {
                        let nd: SIMD3<Float> = e == A ? -d3 : d3
                        let p0 = e, p1 = e + o3 * 0.13          // 0.14.5: 앞면과 같은 줄에서 시작 (1mm 틈 없게)
                        wallIn.quad(p0, p1, p1 + V3(0, H, 0), p0 + V3(0, H, 0), normal: nd, uv: (V2(0, 0), V2(0.16, 0), V2(0.16, H / 0.8), V2(0, H / 0.8)))
                        wallIn.quad(p1, p0, p0 + V3(0, H, 0), p1 + V3(0, H, 0), normal: -nd, uv: (V2(0, 0), V2(0.16, 0), V2(0.16, H / 0.8), V2(0, H / 0.8)))
                    }
                    var s: Float = rng.f(0.2...0.9)
                    while s < L - 0.2 {
                        let base = A + d3 * s
                        let top = rng.f(0.9...2.3)
                        var y: Float = 0.05
                        var x: Float = 0
                        while y < top {
                            let r = V3(rng.f(0.1...0.2), rng.f(0.08...0.14), 0.035)
                            let c = base + d3 * x + V3(0, y + r.y * 0.6, 0) - o3 * 0.0
                            let ph = rng.f(0...6.28)
                            ivyL.blob(c, r, part: 1, ph: ph, tile: 0.5, ax: d3, az: o3); ivyD.blob(c, r, part: -1, ph: ph, tile: 0.5, ax: d3, az: o3)   // 0.13.61: 벽을 따라 납작하게 (세계 축이라 벽에 따라 10~20cm 방 쪽으로 튀어나와 바위 기둥처럼 보였고 고양이가 묻혔음)
                            y += r.y * rng.f(1.1...1.6)
                            x += rng.f(-0.08...0.08)
                        }
                        s += rng.f(1.1...2.6)
                    }
                }
                // 밤 등불: 벽 위쪽을 따라 1.2m 마다 (안쪽 5cm)
                if night {
                    var s: Float = 0.5
                    while s < L - 0.2 {
                        let q = A + d3 * s - o3 * 0.06 + V3(0, H - 0.18, 0)
                        lampM.blob(q, V3(0.035, 0.045, 0.035), seg: 8, rings: 5, wob: 0, tile: 1)
                        gh.lamps.append(q)
                        s += 1.2
                    }
                }
                k0 = k1 + 1
            }
        }
        add(brick, WTex.unlit("brick", safe(0.88)), "ghWall")
        add(cap, WTex.plain(safe(0.9) * V3(0.95, 0.95, 0.92)), "ghWall")
        add(frame, WTex.plain(safe(0.95) * V3(0.95, 0.96, 0.94)), "ghFrame")
        add(wallIn, WTex.unlit("brick", safe(0.8)), "ghWall")
        add(ivyL, WTex.unlit("moss", safe(0.85)), "ghIvy")
        add(ivyD, WTex.unlit("moss", safe(0.5)), "ghIvy")
        add(lampM, WTex.plain(V3(1, 0.86, 0.55)), "ghLamp")
        var gm = UnlitMaterial(color: WTex.color(V3(0.82, 0.93, 0.95) * max(0.5, light.x), 1))
        gm.blending = .transparent(opacity: .init(floatLiteral: 0.07))
        gm.writesDepth = false
        add(glass, gm, "ghGlass")
    }

    /// 고양이 선반 (실제로는 없는 가상 선반 — 고양이만 오름): 유리벽 앞 창턱 의자(45cm, 창밖 구경), 벽돌 벽에 계단처럼 엇갈린 선반 셋(50·85·120cm).
    /// 놓는 곳: 앞 70cm 바닥이 비어 있고(가구 없음) 문에서 1m 넘게 떨어진 벽. 사람이 지나는 자리는 피함(앞 바닥이 1.2m 넘게 트인 곳만)
    private func greenhouseShelves() {
        var wood = WMesh(), iron = WMesh()
        func clear(_ c: SIMD2<Float>, _ ax: SIMD2<Float>, _ n: SIMD2<Float>, _ halfL: Float, _ depth: Float, front: Float) -> Bool {
            var x = -halfL
            while x <= halfL + 1e-4 {
                var d: Float = 0.05
                while d <= depth + front {
                    if !ghWalk(c + ax * x + n * d) { return false }
                    d += 0.1
                }
                x += 0.1
            }
            if map.doors.contains(where: { simd_distance(($0.a + $0.b) / 2, c) < 1.0 + halfL }) { return false }
            if gh.shelves.contains(where: { simd_distance($0.c, c) < 1.4 }) { return false }
            return true
        }
        // 창턱 의자 (창가 셋까지)
        var sills = 0
        for g in gh.glass.shuffled(using: &rng) where sills < 3 {
            let L = simd_distance(g.a, g.b)
            guard L > 1.2 else { continue }
            let ax = (g.b - g.a) / L
            var s: Float = 0.6
            while s < L - 0.6 && sills < 3 {
                let c = g.a + ax * s
                if clear(c, ax, g.n, 0.4, 0.34, front: 0.8) {
                    gh.shelves.append(.init(c: c + g.n * 0.17, h: 0.45, ax: ax, n: g.n, half: V2(0.4, 0.17), window: true))
                    sills += 1
                    s += 2
                } else { s += 0.3 }
            }
        }
        // 벽돌 벽 계단 선반 (둘까지)
        var stairs = 0
        for w in gh.solid.shuffled(using: &rng) where stairs < 2 {
            let L = simd_distance(w.a, w.b)
            guard L > 2.0 else { continue }
            let ax = (w.b - w.a) / L
            var s: Float = 0.5
            while s < L - 1.5 && stairs < 2 {
                let c0 = w.a + ax * s
                let cs = [c0, c0 + ax * 0.55, c0 + ax * 1.1]
                if clear(c0 + ax * 0.55, ax, w.n, 0.85, 0.3, front: 0.9) {
                    for (k, h) in [Float(0.5), 0.85, 1.2].enumerated() {
                        gh.shelves.append(.init(c: cs[k] + w.n * 0.15, h: h, ax: ax, n: w.n, half: V2(0.26, 0.15), window: false))
                    }
                    stairs += 1
                    s += 3
                } else { s += 0.3 }
            }
        }
        // 그리기: 두께 3cm 나무 판 + 쇠 받침(벽 쪽 두 개). 창턱 의자는 다리 넷
        for sh in gh.shelves {
            let c = Q(sh.c, sh.h - 0.015)
            let a3 = simd_normalize(Q(sh.c + sh.ax, 0) - Q(sh.c, 0)), n3 = simd_normalize(Q(sh.c + sh.n, 0) - Q(sh.c, 0))
            wood.box(c, V3(sh.half.x, 0.015, sh.half.y), ax: a3, az: n3, tile: 0.6, bottom: true)
            if sh.window {
                for sx: Float in [-1, 1] { for sz: Float in [-1, 1] {
                    let q = Q(sh.c + sh.ax * (sx * (sh.half.x - 0.04)) + sh.n * (sz * (sh.half.y - 0.04)), 0)
                    wood.box(q + V3(0, (sh.h - 0.03) / 2, 0), V3(0.02, (sh.h - 0.03) / 2, 0.02), ax: a3, az: n3, tile: 0.6)
                } }
            } else {
                for sx: Float in [-0.7, 0.7] {
                    let wall = Q(sh.c + sh.ax * (sx * sh.half.x) - sh.n * sh.half.y, sh.h - 0.03)
                    iron.tube(wall, wall + n3 * (sh.half.y * 1.6), r: 0.006, seg: 4)
                    iron.tube(wall - V3(0, 0.16, 0), wall + n3 * (sh.half.y * 1.5), r: 0.006, seg: 4)
                }
            }
        }
        add(wood, WTex.unlit("planks", safe(0.85)), "ghShelf")
        add(iron, WTex.plain(safe(0.3)), "ghShelf")
    }

    /// 유리 지붕: 집 안(+30cm, 벽 두께) 칸을 큰 사각형으로 합쳐 유리 판 + 90cm 격자 흰 철골
    private func greenhouseRoof(_ H: Float) {
        let W = map.W, Hh = map.H
        guard gh.inside.count == W * Hh else { return }
        let r = max(1, Int((0.3 / map.res).rounded()))
        var cov = [UInt8](repeating: 0, count: W * Hh)
        for j in 0..<Hh { for i in 0..<W where gh.inside[j * W + i] != 0 {
            for dj in -r...r { for di in -r...r {
                let a = i + di, b = j + dj
                if a >= 0, b >= 0, a < W, b < Hh { cov[b * W + a] = 1 }
            } }
        } }
        var open: [SIMD2<Int32>: Int] = [:]
        var rects: [(Int, Int, Int, Int)] = []
        for j in 0...Hh {
            var runs: [SIMD2<Int32>] = []
            if j < Hh {
                var i = 0
                while i < W {
                    if cov[j * W + i] != 0 { let a = i; while i < W && cov[j * W + i] != 0 { i += 1 }; runs.append(SIMD2<Int32>(Int32(a), Int32(i))) } else { i += 1 }
                }
            }
            let rs = Set(runs)
            for (k, j0) in open where !rs.contains(k) { rects.append((Int(k.x), Int(k.y), j0, j)); open[k] = nil }
            for rr in runs where open[rr] == nil { open[rr] = j }
        }
        var pane = WMesh(), bars = WMesh()
        let g: Float = 0.9
        for (i0, i1, j0, j1) in rects {
            let u0 = map.u0 + Float(i0) * map.res, u1 = map.u0 + Float(i1) * map.res
            let v0 = map.v0 + Float(j0) * map.res, v1 = map.v0 + Float(j1) * map.res
            pane.quad(Q(V2(u0, v0), H), Q(V2(u1, v0), H), Q(V2(u1, v1), H), Q(V2(u0, v1), H), normal: V3(0, -1, 0))
            pane.quad(Q(V2(u0, v1), H), Q(V2(u1, v1), H), Q(V2(u1, v0), H), Q(V2(u0, v0), H), normal: V3(0, 1, 0))
            let ex3 = V3(map.ex.x, 0, map.ex.y), ez3 = V3(map.ez.x, 0, map.ez.y)
            var u = (u0 / g).rounded(.up) * g
            while u < u1 {
                let a = Q(V2(u, v0), H), b = Q(V2(u, v1), H)
                bars.box((a + b) / 2 + V3(0, -0.02, 0), V3(0.02, 0.02, simd_distance(a, b) / 2), ax: ex3, az: ez3, tile: 1)
                u += g
            }
            var v = (v0 / g).rounded(.up) * g
            while v < v1 {
                let a = Q(V2(u0, v), H), b = Q(V2(u1, v), H)
                bars.box((a + b) / 2 + V3(0, -0.025, 0), V3(simd_distance(a, b) / 2, 0.018, 0.02), ax: ex3, az: ez3, tile: 1)
                v += g
            }
        }
        add(bars, WTex.plain(safe(0.95) * V3(0.95, 0.96, 0.94)), "ghFrame")
        var gm = UnlitMaterial(color: WTex.color(V3(0.85, 0.94, 0.96) * max(0.5, light.x), 1))
        gm.blending = .transparent(opacity: .init(floatLiteral: 0.05))
        gm.writesDepth = false
        add(pane, gm, "ghGlass")
    }

    /// 작업대·선반(가구 윗면 55cm~1.35m) 위에 토분과 화초 — 둘레 8칸이 같은 높이인 윗면 안쪽에만 (가구 밖으로 삐져나오지 않게).
    /// 고양이가 오르는 낮은 면(55cm 밑)은 비워 둠
    private func greenhouseBenchPlants() {
        let fm = gh.furn, fc = map.furnCell
        var pot = WMesh(), soil = WMesh(), leafL = WMesh(), leafD = WMesh(), fern = WMesh(), stem = WMesh()
        var petals: [WMesh] = [WMesh(), WMesh(), WMesh(), WMesh()]
        var used = Set<SIMD2<Int32>>()
        for (k, h) in fm.sorted(by: { $0.key.x == $1.key.x ? $0.key.y < $1.key.y : $0.key.x < $1.key.x }) where h >= 0.55 && h <= 1.35 {
            var flat = true
            for dx: Int32 in -1...1 { for dy: Int32 in -1...1 { if abs((fm[SIMD2<Int32>(k.x + dx, k.y + dy)] ?? -1) - h) > 0.03 { flat = false } } }
            guard flat, !used.contains(k), rng.chance(0.22) else { continue }
            for dx: Int32 in -2...2 { for dy: Int32 in -2...2 { used.insert(SIMD2<Int32>(k.x + dx, k.y + dy)) } }
            let c = Q(V2((Float(k.x) + 0.5) * fc, (Float(k.y) + 0.5) * fc), h)
            let r = rng.f(0.06...0.11), ph = rng.f(0.1...0.17)
            gh.pots.append((c, r))
            pot.cylinder(c, r: r, h: ph, seg: 12, cap: false, tile: 0.4)
            pot.cylinder(c + V3(0, ph - 0.022, 0), r: r * 1.08, h: 0.022, seg: 12, cap: false, tile: 0.4)      // 토분 테두리
            soil.cylinder(c + V3(0, ph - 0.012, 0), r: r * 0.92, h: 0.01, seg: 12, tile: 0.3)
            let top = c + V3(0, ph, 0)
            switch Int(rng.f(0...2.99)) {
            case 0:
                // 고사리: 흙 한가운데에서 가는 잎줄기(잎이 양옆으로 달린 긴 잎) 여러 장이 비스듬히 솟아 바깥으로 휘어 늘어짐 (0.13.44: 잎만 공중에 떠 있었음)
                for i in 0..<9 {
                    let a = Float(i) * 0.7 + rng.f(0...0.4)
                    let d = V3(cos(a), 0, sin(a))
                    WalkEnv.leaf(&fern, top + d * 0.01 + V3(0, 0.003, 0), d, len: rng.f(0.18...0.28), wid: rng.f(0.035...0.05), lift: rng.f(0.7...1.1), droop: rng.f(0.6...0.9))
                }
            case 1:
                // 꽃 화분: 잎 덩어리 + 꽃송이
                let lr = V3(r * 1.3, r * 1.0, r * 1.3)
                let lc = top + V3(0, lr.y * 0.7, 0)
                leafL.blob(lc, lr, part: 1, ph: rng.f(0...6), tile: 0.3); leafD.blob(lc, lr, part: -1, ph: rng.f(0...6), tile: 0.3)
                let ci = Int(rng.f(0...3.99))
                for _ in 0..<6 {
                    let a = rng.f(0...6.28), rr = rng.f(0.2...0.9) * lr.x
                    let fp = lc + V3(cos(a) * rr, lr.y * rng.f(0.5...0.95), sin(a) * rr)
                    petals[ci].blob(fp, V3(0.018, 0.012, 0.018), seg: 6, rings: 4, wob: 0.2, tile: 0.1)
                }
                gh.flowers.append(lc + V3(0, lr.y + 0.01, 0))
            default:
                // 넓은 잎 (몬스테라 같은): 흙에서 잎자루가 비스듬히 올라가 그 끝에 넓은 잎이 바깥으로 기울어 달림 (0.13.44: 잎자루 없이 떠 있었음)
                // 0.13.80: 나비가 앉을 자리 = 가장 높은 잎 위 (잎 가운데쯤 실제 잎 면 + 1cm). 전엔 화분 한가운데 위(가장 높은 잎자루 + 4cm)라
                // 잎자루·잎은 모두 바깥으로 뻗어 있어 아무것도 없는 허공에 앉아 있었음
                var hi: Float = -1, rest = top
                for i in 0..<5 {
                    let a = Float(i) * 1.26 + rng.f(0...0.3)
                    let d = V3(cos(a), 0, sin(a))
                    let sh = rng.f(0.12...0.28)
                    let st = top + d * rng.f(0.03...0.07) + V3(0, sh, 0)
                    stem.tube(top + d * 0.008, st, r: 0.0045, seg: 5)
                    let ln = rng.f(0.13...0.19), lift = rng.f(0.15...0.45), droop = rng.f(0.15...0.3)
                    WalkEnv.leaf(&leafL, st, d, len: ln, wid: rng.f(0.09...0.12), lift: lift, droop: droop)
                    if sh > hi {
                        hi = sh
                        let t: Float = 0.45
                        rest = st + d * (ln * t * cos(lift)) + V3(0, ln * t * sin(lift) - droop * ln * t * t + 0.01, 0)
                    }
                }
                gh.flowers.append(rest)
            }
        }
        add(pot, WTex.plain(safe(0.8) * V3(0.66, 0.4, 0.3)), "ghPot")              // 토분 (덜 붉게)
        add(soil, WTex.unlit("dirt", safe(0.5)), "ghPot")
        add(stem, WTex.plain(safe(0.7) * V3(0.32, 0.46, 0.22)), "ghLeaf")
        add(leafL, WTex.plain(safe(0.75) * V3(0.2, 0.46, 0.18)), "ghLeaf")
        add(leafD, WTex.unlit("moss", safe(0.55)), "ghLeaf")
        add(fern, WTex.plain(safe(0.8) * V3(0.34, 0.58, 0.24)), "ghLeaf")
        let pc: [SIMD3<Float>] = [V3(0.95, 0.32, 0.38), V3(1, 0.85, 0.3), V3(0.72, 0.5, 0.95), V3(1, 0.97, 0.95)]
        for i in 0..<4 { add(petals[i], WTex.plain(safe(1) * pc[i]), "ghFlower") }
    }

    /// 잎 한 장: base 에서 수평 방향 dir 로 len 만큼, 들림 각 lift 로 올라갔다가 끝으로 갈수록 droop 만큼 처짐. 너비는 가운데가 가장 넓음 (두 면)
    static func leaf(_ m: inout WMesh, _ base: SIMD3<Float>, _ dir: SIMD3<Float>, len: Float, wid: Float, lift: Float, droop: Float) {
        let up = V3(0, 1, 0)
        let side = simd_normalize(simd_cross(dir, up))
        let n = 7
        var pts: [(SIMD3<Float>, Float)] = []
        for k in 0...n {
            let t = Float(k) / Float(n)
            let c = base + dir * (len * t * cos(lift)) + up * (len * t * sin(lift) - droop * len * t * t)
            let w = max(wid * 0.03, wid * 0.5 * pow(max(0, sin(Float.pi * min(1, t * 1.05))), 0.7))      // 끝이 완전히 0 이면 사각형이 그려지지 않음
            pts.append((c, w))
        }
        for k in 0..<n {
            let (c0, w0) = pts[k], (c1, w1) = pts[k + 1]
            let a = c0 - side * w0, b = c0 + side * w0, c = c1 + side * w1, d = c1 - side * w1
            m.quad(a, b, c, d, normal: up)
            m.quad(b, a, d, c, normal: -up)
        }
    }

    /// 매단 화분: 벽 곁(안쪽 40cm) 2.2m 마다, 바닥 2.05m 위 — 머리에 닿지 않는 높이. 줄 셋 + 바구니 + 늘어진 잎·꽃
    private func greenhouseBaskets(_ H: Float) {
        var chain = WMesh(), basket = WMesh(), leafL = WMesh(), leafD = WMesh(), flower = WMesh()
        var last: [SIMD2<Float>] = []
        for w in map.walls {
            let len = simd_distance(w.a, w.b)
            guard len > 1.2 else { continue }
            let dir = (w.b - w.a) / len
            var s: Float = rng.f(0.6...1.2)
            while s < len - 0.5 {
                let p = w.a + dir * s + w.n * 0.4
                s += rng.f(1.8...2.8)
                guard ghInside(p), !last.contains(where: { simd_distance($0, p) < 1.6 }) else { continue }
                guard !map.doors.contains(where: { simd_distance(($0.a + $0.b) / 2, p) < 1.0 }) else { continue }
                last.append(p)
                let c = Q(p, 2.2)
                let r: Float = rng.f(0.14...0.18)
                basket.blob(c, V3(r, 0.08, r), part: -1, seg: 12, rings: 6, wob: 0.05, tile: 0.2)
                for k in 0..<3 {
                    let a = Float(k) * 2.094
                    chain.tube(c + V3(cos(a) * r * 0.95, 0, sin(a) * r * 0.95), Q(p, H - 0.03), r: 0.004, seg: 4)
                }
                let lc = c + V3(0, 0.05, 0)
                leafL.blob(lc, V3(r * 1.15, 0.09, r * 1.15), part: 1, ph: rng.f(0...6), tile: 0.3)
                leafD.blob(lc, V3(r * 1.15, 0.05, r * 1.15), part: -1, ph: rng.f(0...6), tile: 0.3)
                // 늘어진 잎 줄기 (바닥 2.05m 위까지)
                for k in 0..<5 {
                    let a = Float(k) * 1.256 + rng.f(0...0.5)
                    let t0 = c + V3(cos(a) * r, 0, sin(a) * r)
                    let low = rng.f(2.05...2.14)
                    leafD.blob(V3(t0.x, (map.floorY + low + c.y) / 2, t0.z), V3(0.035, (c.y - map.floorY - low) / 2 + 0.02, 0.035), part: 0, seg: 6, rings: 4, wob: 0.3, tile: 0.2)
                }
                for _ in 0..<5 {
                    let a = rng.f(0...6.28), rr = rng.f(0.3...0.9) * r
                    flower.blob(lc + V3(cos(a) * rr, 0.07, sin(a) * rr), V3(0.02, 0.014, 0.02), seg: 6, rings: 4, tile: 0.1)
                }
                gh.flowers.append(lc + V3(0, 0.1, 0))
            }
        }
        add(chain, WTex.plain(safe(0.4)), "ghBasket")
        add(basket, WTex.unlit("house_wood", safe(0.75)), "ghBasket")
        add(leafL, WTex.unlit("moss", safe(0.9)), "ghLeaf")
        add(leafD, WTex.unlit("moss", safe(0.55)), "ghLeaf")
        add(flower, WTex.plain(safe(1) * V3(0.98, 0.55, 0.7)), "ghFlower")
    }

    /// 유리 밖 정원: 유리 바로 밖 낮은 꽃밭(60cm~1.4m), 흙길(+5m), 생울타리(+9m, 대문 자리 비움), 넓은잎나무, 참새
    private func greenhouseGarden() {
        var bedL = WMesh(), bedD = WMesh()
        var fl: [WMesh] = [WMesh(), WMesh(), WMesh(), WMesh()]
        for g in gh.glass {
            let len = simd_distance(g.a, g.b)
            let dir = (g.b - g.a) / max(len, 1e-4), out = -g.n
            var s: Float = 0.2
            while s < len - 0.1 {
                let p = g.a + dir * s + out * rng.f(0.75...1.2)
                s += rng.f(0.35...0.55)
                guard !ghNearInside(p, 0.6) else { continue }
                let c = Q(p, 0)
                let rr = V3(rng.f(0.2...0.3), rng.f(0.14...0.26), rng.f(0.18...0.26))
                let ph = rng.f(0...6.28)
                bedL.blob(c + V3(0, rr.y * 0.5, 0), rr, part: 1, ph: ph, tile: 0.6); bedD.blob(c + V3(0, rr.y * 0.5, 0), rr, part: -1, ph: ph, tile: 0.6)
                let ci = Int(rng.f(0...3.99))
                for _ in 0..<5 {
                    let a = rng.f(0...6.28), k = rng.f(0.2...0.85)
                    fl[ci].blob(c + V3(cos(a) * rr.x * k, rr.y * rng.f(1.0...1.4), sin(a) * rr.z * k), V3(0.03, 0.02, 0.03), seg: 6, rings: 4, tile: 0.1)
                }
                // 참새가 앉는 잔디: 꽃밭 더 바깥 1.8~3.5m
                let q = g.a + dir * s + out * rng.f(1.8...3.5)
                if !ghNearInside(q, 1.5) { gh.birdArea.append(q) }
            }
        }
        add(bedL, WTex.unlit("moss", tint(0.9)), "ghBed")
        add(bedD, WTex.unlit("moss", tint(0.5)), "ghBed")
        let fc: [SIMD3<Float>] = [V3(0.95, 0.25, 0.3), V3(1, 0.82, 0.25), V3(0.6, 0.45, 0.95), V3(1, 1, 1)]
        for i in 0..<4 { add(fl[i], WTex.plain(tint(1) * fc[i]), "ghFlower") }
        // 흙길 (집 둘레 +5m 고리)
        let pw: Float = 0.7, pr = (LA + 5, LB + 5)
        groundStrip("dirt", -pr.0 - pw, pr.0 + pw, pr.1 - pw, pr.1 + pw, y: 0.004, tile: 2, k: 0.95)
        groundStrip("dirt", -pr.0 - pw, pr.0 + pw, -pr.1 - pw, -pr.1 + pw, y: 0.004, tile: 2, k: 0.95)
        groundStrip("dirt", pr.0 - pw, pr.0 + pw, -pr.1 + pw, pr.1 - pw, y: 0.012, tile: 2, k: 0.95)
        groundStrip("dirt", -pr.0 - pw, -pr.0 + pw, -pr.1 + pw, pr.1 - pw, y: 0.012, tile: 2, k: 0.95)      // 0.13.81: 가로 길(0.4cm)과 모서리에서 겹침 — 1mm 차이였음
        // 마을 길 (정원 밖, 양쪽)
        groundStrip("dirt", -150, 150, LB + 22 - 1.6, LB + 22 + 1.6, y: 0.003, tile: 2.5, k: 0.9)
        groundStrip("dirt", -150, 150, -LB - 22 - 1.6, -LB - 22 + 1.6, y: 0.003, tile: 2.5, k: 0.9)
        lanes = [WalkBlankys.Lane(a: P(-pr.0, pr.1, 0), b: P(pr.0, pr.1, 0), half: 0.3),
                 WalkBlankys.Lane(a: P(-pr.0, -pr.1, 0), b: P(pr.0, -pr.1, 0), half: 0.3),
                 WalkBlankys.Lane(a: P(-40, LB + 22, 0), b: P(40, LB + 22, 0), half: 0.9),
                 WalkBlankys.Lane(a: P(-40, -LB - 22, 0), b: P(40, -LB - 22, 0), half: 0.9)]
        // 생울타리 (+9m 사각 고리, 네 변 가운데 대문 자리 2m 비움)
        var hedL = WMesh(), hedD = WMesh()
        let hr = (LA + 9, LB + 9)
        func hedge(_ a: SIMD2<Float>, _ b: SIMD2<Float>) {
            let L = simd_distance(a, b), d = (b - a) / max(L, 1e-4)
            var x: Float = 0
            while x < L {
                let q = a + d * x
                if abs(x - L / 2) < 1.0 { x += 0.8; continue }      // 대문 (변 가운데 2m)
                let c = P(q.x, q.y, 0)
                let rr = V3(rng.f(0.55...0.7), rng.f(0.55...0.7), rng.f(0.4...0.5))
                let ph = rng.f(0...6.28)
                hedL.blob(c + V3(0, rr.y * 0.9, 0), rr, part: 1, ph: ph, tile: 1); hedD.blob(c + V3(0, rr.y * 0.9, 0), rr, part: -1, ph: ph, tile: 1)
                x += 0.8
            }
        }
        hedge(V2(-hr.0, hr.1), V2(hr.0, hr.1)); hedge(V2(-hr.0, -hr.1), V2(hr.0, -hr.1))
        hedge(V2(hr.0, -hr.1), V2(hr.0, hr.1)); hedge(V2(-hr.0, -hr.1), V2(-hr.0, hr.1))
        add(hedL, WTex.unlit("moss", tint(0.8)), "ghHedge")
        add(hedD, WTex.unlit("moss", tint(0.45)), "ghHedge")
        // 넓은잎나무: 생울타리 밖 12~32m (마을 길·흙길 비켜)
        var trees = Trees()
        var placed = 0, tries = 0
        while placed < 16 && tries < 600 {
            tries += 1
            let a = rng.f(0...(2 * .pi)), d = rng.f(12...32)
            let s = cos(a) * (LA + d), t = sin(a) * (LB + d)
            if abs(abs(t) - (LB + 22)) < 3.5 { continue }
            tree3D(&trees, P(s, t, 0), h: rng.f(7...12), pine: rng.chance(0.15))
            placed += 1
        }
        addTrees(trees)
        // 참새 (낮, 비·눈 아닐 때)
        let wet = ([.rain, .storm, .snow, .heavysnow, .drizzle] as [WalkWX]).contains(wx)
        if !night && !wet && !gh.birdArea.isEmpty {
            for _ in 0..<min(4, max(2, gh.birdArea.count / 6)) {
                let p2 = gh.birdArea[Int(rng.f(0...Float(gh.birdArea.count) - 0.01))]
                let e = WalkEnv.sparrow(light)
                let p = Q(p2, 0)
                e.position = p
                let yaw = rng.f(0...6.28)
                e.orientation = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
                root.addChild(e)
                gh.birds.append(.init(e: e, p: p, yaw: yaw, next: CACurrentMediaTime() + Double(rng.f(0.5...3))))
            }
        }
    }

    /// 참새 한 마리 (앞 +z): 갈색 몸·밝은 배·검은 턱·짧은 부리·꽁지
    static func sparrow(_ light: SIMD3<Float>) -> Entity {
        let e = Entity()
        e.name = "sparrow"
        var body = WMesh(), belly = WMesh(), dark = WMesh(), beak = WMesh()
        body.blob(V3(0, 0.055, 0), V3(0.032, 0.03, 0.05), part: 1, seg: 10, rings: 6, wob: 0.03, tile: 0.05)
        belly.blob(V3(0, 0.055, 0), V3(0.032, 0.03, 0.05), part: -1, seg: 10, rings: 6, wob: 0.03, tile: 0.05)
        body.blob(V3(0, 0.085, 0.04), V3(0.022, 0.022, 0.024), seg: 10, rings: 6, wob: 0, tile: 0.05)
        dark.blob(V3(0, 0.072, 0.052), V3(0.012, 0.01, 0.01), seg: 6, rings: 4, wob: 0, tile: 0.05)
        beak.box(V3(0, 0.083, 0.068), V3(0.004, 0.004, 0.009))
        dark.box(V3(0, 0.06, -0.06), V3(0.016, 0.004, 0.03))
        for x: Float in [-0.008, 0.008] { dark.tube(V3(x, 0.03, 0), V3(x, 0.0, 0.005), r: 0.0015, seg: 4) }
        let t = light * 0.9
        if let m = body.entity(WTex.plain(t * V3(0.5, 0.36, 0.24)), "sp") { e.addChild(m) }
        if let m = belly.entity(WTex.plain(t * V3(0.8, 0.75, 0.66)), "sp") { e.addChild(m) }
        if let m = dark.entity(WTex.plain(t * V3(0.12, 0.1, 0.09)), "sp") { e.addChild(m) }
        if let m = beak.entity(WTex.plain(t * V3(0.3, 0.27, 0.22)), "sp") { e.addChild(m) }
        return e
    }

    /// 마을 (어나더 스페이스 시골 addVillageHouses 를 줄여 옮김): 34~60m 둘레에 집 다섯 — 돌 기단, 벽(회벽·칠한 회벽·돌·벽돌·나무 판자),
    /// 박공지붕(기와 색 다섯), 굴뚝, 문·창 (밤엔 창마다 켜지고 꺼진 것이 섞임)
    private func greenhouseVillage() {
        let wallKinds: [(String, SIMD3<Float>, Float)] = [("house_stucco", V3(1, 0.97, 0.92), 2.5), ("house_stucco", V3(1, 0.9, 0.78), 2.5),
                                                          ("house_plaster", V3(0.94, 0.97, 1), 2.5), ("house_stone", V3(1, 1, 1), 2.5),
                                                          ("brick", V3(0.85, 0.78, 0.74), 1.6), ("house_wood", V3(1, 1, 1), 2.0)]
        let roofCols: [SIMD3<Float>] = [V3(0.62, 0.26, 0.18), V3(0.34, 0.38, 0.44), V3(0.4, 0.28, 0.2), V3(0.3, 0.4, 0.3), V3(0.5, 0.2, 0.16)]
        var walls = [WMesh](repeating: WMesh(), count: wallKinds.count)
        var roofs = [WMesh](repeating: WMesh(), count: roofCols.count)
        var plinth = WMesh(), dark = WMesh(), chim = WMesh(), winOn = WMesh(), winOff = WMesh(), trim = WMesh()
        let up = V3(0, 1, 0)
        let n = 5
        let a0 = rng.f(0...1)
        var houses: [SIMD3<Float>] = []
        for i in 0..<n {
            for _ in 0..<10 {
                let Wd = rng.f(6...9.5), D = rng.f(5...7)
                let two = rng.chance(0.4)
                let Hw: Float = two ? rng.f(5.2...5.8) : rng.f(2.9...3.3)
                let ang = (a0 + (Float(i) + rng.f(0.15...0.85)) / Float(n)) * 2 * .pi
                let dd = rng.f(34...60)
                let p = P(cos(ang) * (LA + dd), sin(ang) * (LB + dd), -0.05)
                if houses.contains(where: { simd_distance($0, p) < 16 }) { continue }
                let sc = self.st(p)
                if abs(abs(sc.y) - (LB + 22)) < Wd / 2 + D / 2 + 2 { continue }       // 마을 길 비킴
                houses.append(p)
                let c0 = P(0, 0, 0)
                let to = c0 - p
                let yaw = atan2(to.x, to.z) + rng.f(-0.45...0.45)
                let fwd = V3(sin(yaw), 0, cos(yaw)), side = V3(cos(yaw), 0, -sin(yaw))
                let hw = Wd / 2, hd = D / 2
                let base: Float = 0.45
                plinth.box(p + V3(0, base / 2, 0), V3(hw + 0.06, base / 2, hd + 0.06), ax: side, az: fwd, tile: 1.2)
                let wk = Int(rng.f(0...Float(wallKinds.count) - 0.01)), rk = Int(rng.f(0...Float(roofCols.count) - 0.01))
                walls[wk].box(p + V3(0, (base + Hw) / 2, 0), V3(hw, (Hw - base) / 2, hd), ax: side, az: fwd, tile: wallKinds[wk].2, top: false)
                let pitch = rng.f(0.55...0.8), rh = hd * pitch
                // 박공 삼각형 (옆면)
                for sx: Float in [-1, 1] {
                    let a = p + side * (sx * hw) - fwd * hd + up * Hw, b = p + side * (sx * hw) + fwd * hd + up * Hw, m = p + side * (sx * hw) + up * (Hw + rh)
                    walls[wk].tri(a, b, m, normal: side * sx, uv: (V2(0, 0), V2(D / 2.5, 0), V2(D / 5, rh / 2.5)))
                }
                // 지붕 (처마 40cm·옆 30cm)
                let ov: Float = 0.4, sv: Float = 0.3
                let rL = p - side * (hw + sv) + up * (Hw + rh), rR = p + side * (hw + sv) + up * (Hw + rh)
                for s2: Float in [-1, 1] {
                    let eave = fwd * s2 * (hd + ov), drop = up * (Hw - ov * pitch)
                    let e0 = p - side * (hw + sv) + eave + drop, e1 = p + side * (hw + sv) + eave + drop
                    let sl = simd_distance(e0, rL)
                    let rn = simd_normalize(fwd * s2 + up * (1 / max(0.3, pitch)))
                    roofs[rk].quad(e0, e1, rR, rL, normal: rn, uv: (V2(0, 0), V2((Wd + 2 * sv) / 1.6, 0), V2((Wd + 2 * sv) / 1.6, sl / 1.6), V2(0, sl / 1.6)))
                    roofs[rk].quad(e1, e0, rL, rR, normal: -rn, uv: (V2(0, 0), V2(1, 0), V2(1, 1), V2(0, 1)))
                }
                // 굴뚝
                let cx = rng.f(-hw * 0.55...hw * 0.55), cz = rng.f(0.2...0.45) * hd
                let cb = p + side * cx - fwd * cz + up * (Hw + rh * (1 - cz / hd) - 0.3)
                let cH = rh * (cz / hd) + 1.2
                chim.box(cb + up * (cH / 2), V3(0.3, cH / 2, 0.3), ax: side, az: fwd, tile: 1.6)
                // 문 (앞면) + 흰 문틀
                let fo = fwd * (hd + 0.02)
                let dc = p + fo + side * rng.f(-hw * 0.35...hw * 0.35)
                dark.quad(dc - side * 0.48 + up * base, dc + side * 0.48 + up * base, dc + side * 0.48 + up * (base + 2.05), dc - side * 0.48 + up * (base + 2.05), normal: fwd)
                trim.quad(dc - side * 0.58 + up * (base + 2.05) + fwd * 0.005, dc + side * 0.58 + up * (base + 2.05) + fwd * 0.005,
                          dc + side * 0.58 + up * (base + 2.17) + fwd * 0.005, dc - side * 0.58 + up * (base + 2.17) + fwd * 0.005, normal: fwd)
                // 창: 앞·뒤 면, 층마다
                let floors = two ? 2 : 1
                for f2: Float in [-1, 1] {
                    let face = fwd * f2 * (hd + 0.02)
                    let nw = max(1, Int(Wd / 2.6))
                    for fl in 0..<floors {
                        for k in 0..<nw {
                            let x = -hw + Wd * (Float(k) + 0.5) / Float(nw)
                            let wc = p + face + side * x
                            if f2 > 0 && simd_distance(wc, dc) < 1.2 && fl == 0 { continue }
                            let y0 = base + 0.9 + Float(fl) * 2.5
                            let lit = night && rng.chance(0.55)
                            let q0 = wc - side * 0.45 + up * y0, q1 = wc + side * 0.45 + up * y0
                            if lit { winOn.quad(q0, q1, q1 + up * 1.1, q0 + up * 1.1, normal: fwd * f2) }
                            else { winOff.quad(q0, q1, q1 + up * 1.1, q0 + up * 1.1, normal: fwd * f2) }
                            trim.quad(q0 - side * 0.06 - up * 0.06 + fwd * f2 * 0.004, q1 + side * 0.06 - up * 0.06 + fwd * f2 * 0.004,
                                      q1 + side * 0.06 + fwd * f2 * 0.004, q0 - side * 0.06 + fwd * f2 * 0.004, normal: fwd * f2)
                        }
                    }
                }
                break
            }
        }
        for i in 0..<wallKinds.count { add(walls[i], WTex.unlit(wallKinds[i].0, tint(0.92) * wallKinds[i].1)) }
        for i in 0..<roofCols.count { add(roofs[i], WTex.unlit("roof_tile", tint(1.25) * roofCols[i])) }
        add(plinth, WTex.unlit("house_stone", tint(0.8)))
        add(chim, WTex.unlit("brick", tint(0.8)))
        add(dark, WTex.plain(tint(0.35) * V3(0.45, 0.3, 0.2)))
        add(trim, WTex.plain(tint(0.95)))
        add(winOff, WTex.plain(tint(0.25) * V3(0.6, 0.7, 0.8)))
        add(winOn, WTex.plain(V3(1, 0.82, 0.5)))
    }

    // MARK: 움직임
    func greenhouseTick(_ dt: Float, now: Double, sound: @escaping (String, SIMD3<Float>, Double) -> Void) {
        // 참새: 잔디에서 톡톡 뛰며 고개를 숙여 쪼다가, 가끔 다른 잔디 자리로 날아감
        for i in gh.birds.indices {
            var b = gh.birds[i]
            if var f = b.fly {
                f.t += dt
                let u = min(1, f.t / f.dur)
                let p = f.from + (f.to - f.from) * u + V3(0, sin(.pi * u) * 0.9, 0)
                b.p = p
                b.e.position = p
                b.fly = u >= 1 ? nil : f
                if u >= 1 { b.next = now + Double.random(in: 0.6...2.5) }
            } else if b.hopT > 0 {
                b.hopT = max(0, b.hopT - dt)
                let u = 1 - b.hopT / 0.14
                b.p = b.hopFrom + (b.hopTo - b.hopFrom) * u + V3(0, sin(.pi * u) * 0.03, 0)
                b.e.position = b.p
            } else if now > b.next {
                let r = Float.random(in: 0...1)
                // 0.13.44: 다른 잔디 자리로 곧게 날아가며 온실(집) 위·안을 가로질렀음 → 가는 길 전체가 집에서 1.2m 넘게 떨어진 자리만
                let from2 = map.plane(V2(b.p.x, b.p.z))
                let pick = { () -> SIMD2<Float>? in
                    self.gh.birdArea.shuffled().prefix(10).first { q in
                        let L = simd_distance(from2, q)
                        let n = max(1, Int(L / 0.3))
                        return (0...n).allSatisfy { !self.ghNearInside(from2 + (q - from2) * (Float($0) / Float(n)), 1.2) }
                    }
                }
                if r < 0.08, let q2 = pick() {
                    let to = Q(q2, 0)
                    let d = to - b.p
                    b.yaw = atan2(d.x, d.z)
                    b.e.orientation = simd_quatf(angle: b.yaw, axis: V3(0, 1, 0))
                    b.fly = (b.p, to, 0, max(0.5, simd_length(d) / 3.5))
                } else if r < 0.6 {
                    // 한두 번 톡 뛰기 (8cm)
                    b.yaw += Float.random(in: -0.9...0.9)
                    b.e.orientation = simd_quatf(angle: b.yaw, axis: V3(0, 1, 0))
                    let to = b.p + V3(sin(b.yaw), 0, cos(b.yaw)) * 0.08
                    if !ghNearInside(map.plane(V2(to.x, to.z)), 1.2) { b.hopFrom = b.p; b.hopTo = to; b.hopT = 0.14 }
                    b.next = now + Double.random(in: 0.2...1.2)
                } else {
                    // 쪼기 (몸을 앞으로 숙였다 듦)
                    b.e.orientation = simd_quatf(angle: b.yaw, axis: V3(0, 1, 0)) * simd_quatf(angle: 0.5, axis: V3(1, 0, 0))
                    b.next = now + Double.random(in: 0.3...0.7)
                    let e = b.e, yaw = b.yaw
                    Task { @MainActor in try? await Task.sleep(for: .seconds(0.18)); e.orientation = simd_quatf(angle: yaw, axis: V3(0, 1, 0)) }
                }
            }
            gh.birds[i] = b
        }
    }
}
