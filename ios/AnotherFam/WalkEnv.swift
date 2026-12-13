import Foundation
import RealityKit
import UIKit
import simd

// MARK: - 산책 환경 만들기 (0.13.0)
// 모든 것은 '저장 좌표'(공간을 스캔·저장할 때의 좌표)로 만들고, 뿌리에 맞춤 변환(fit)을 줘서 지금 방에 겹침.
// 안전 규칙 (어나더 스페이스 교훈): 현실 장애물(벽·가구)은 같은 자리·같은 크기의 가상 사물로. 세계 물건(집·나무·바다)은
// 걸을 수 있는 곳 + 1.5m 밖에만. 문 자리에는 아무것도 세우지 않음(닫힌 문은 현실 원으로 보여 줌).

/// 산책 환경 뿌리와 움직이는 것들
@MainActor
final class WalkEnv {
    let root = Entity()
    let place: WalkPlace
    let map: WalkMap
    /// 장면 틀: 걸을 수 있는 곳 가운데 C, 긴 쪽 A, 가로 B (평면 좌표), 반 길이 LA·반 폭 LB
    let C: SIMD2<Float>, A: SIMD2<Float>, B: SIMD2<Float>
    let LA: Float, LB: Float
    var rng: WRng
    let light: SIMD3<Float>            // 시간에 따른 밝기·빛깔 (unlit 그림에 곱함)
    let night: Bool
    let skyName: String
    // 움직이는 것
    var cars: [Car] = []
    var carAt: Double = 0
    var yachts: [(e: Entity, v: Float, s: Float, t: Float)] = []
    /// 검은머리갈매기 (어나더 스페이스 BeachGulls 그대로, 0.13.6)
    var gullFlock: BeachGulls?
    /// 블랭키씨가 걸을 바깥 길 (장소마다) · 피할 것(파라솔 등 둘레)
    var lanes: [WalkBlankys.Lane] = []
    var parasols: [SIMD3<Float>] = []
    var flyCaps: [(SIMD3<Float>, SIMD3<Float>, Float)] = []
    var surf: [(e: Entity, ph: Float)] = []
    var sea: Entity?, swell: Entity?
    var seaT: Float = 0
    /// 장면 '가로 거리' (B 쪽): 차도·물가
    var roadT: (Float, Float) = (0, 0)
    var shoreT: Float = 0
    /// 온실 (0.13.40): 창가·고양이 선반·꽃 자리·참새 (WalkGreenhouse.swift)
    var gh = Greenhouse()

    struct Car { let e: Entity; var s: Float; let dir: Float; let lane: Float; let v: Float; let snd: Entity? }

    let time: WalkTime, wx: WalkWX
    /// 비·눈 (안쪽 1m 칸은 머리 둘레 90cm 에서 끔 — 눈앞을 지나는 송이가 큰 얼룩처럼 번쩍이지 않게)
    var precipCells: [(e: Entity, c: SIMD3<Float>, r: Float)] = []        // r = 칸 가운데에서 모서리까지

    init(map: WalkMap, place: WalkPlace, seed: UInt64, time: WalkTime, wx: WalkWX) {
        self.map = map
        self.place = place
        self.time = time
        self.wx = wx
        rng = WRng(seed: seed)
        let (lo, hi) = map.bounds
        C = (lo + hi) / 2
        let size = hi - lo
        if size.x >= size.y { A = V2(1, 0); B = V2(0, 1); LA = size.x / 2; LB = size.y / 2 }
        else { A = V2(0, 1); B = V2(-1, 0); LA = size.y / 2; LB = size.x / 2 }
        // 시간·날씨 (어나더 스페이스 Worlds.swift 값): 빛 색 × 날씨 밝기, 하늘 그림은 sky_<시간>_<맑음·구름·흐림·폭우>
        skyName = "sky_\(time.rawValue)_\(wx.sky)"
        light = time.tint * wx.dim
        night = time == .night
        build()
        precipitation()
    }

    // MARK: 좌표 도우미
    /// 장면 좌표 (s: A 쪽, t: B 쪽, y: 바닥에서) → 저장 좌표
    func P(_ s: Float, _ t: Float, _ y: Float) -> SIMD3<Float> {
        let q = map.flat(C + A * s + B * t)
        return V3(q.x, map.floorY + y, q.y)
    }
    /// 평면 좌표 → 저장 좌표
    func Q(_ p: SIMD2<Float>, _ y: Float) -> SIMD3<Float> { let q = map.flat(p); return V3(q.x, map.floorY + y, q.y) }
    /// 저장 좌표 → 장면 좌표 (s: A 쪽, t: B 쪽)
    func st(_ q: SIMD3<Float>) -> SIMD2<Float> {
        let p = map.plane(V2(q.x, q.z)) - C
        return V2(simd_dot(p, A), simd_dot(p, B))
    }
    var dA: SIMD3<Float> { let d = map.ex * A.x + map.ez * A.y; return V3(d.x, 0, d.y) }
    var dB: SIMD3<Float> { let d = map.ex * B.x + map.ez * B.y; return V3(d.x, 0, d.y) }
    func tint(_ k: Float) -> SIMD3<Float> { light * k }
    /// 걸어 다니는 실제 방에 겹치는 것(바닥·경계·가구 자리 사물)은 밤·폭우에도 알아볼 수 있게 가장 밝은 색 0.34 밑으로 안 내림 (Worlds.safe)
    func safe(_ k: Float) -> SIMD3<Float> {
        let c = light * k, m = max(c.x, max(c.y, c.z))
        return m < 0.34 && m > 1e-4 ? c * (0.34 / m) : c
    }
    func add(_ m: WMesh, _ mat: RealityKit.Material, _ name: String = "walk") {
        if let e = m.entity(mat, name) { root.addChild(e) }
    }

    // MARK: 만들기
    private func build() {
        sky()
        addClouds()
        addMoon()
        insideGround()
        fences()
        props()
        switch place {
        case .alley: alley()
        case .park: park()
        case .beach: beach()
        case .greenhouse: greenhouse()
        case .real: break
        }
    }

    /// 하늘 반구 (4096×1024 그림: 맨 위 줄 = 꼭대기, 맨 아래 줄 = 지평선) + 지평선 아래 치마
    private func sky() {
        var m = WMesh()
        let R: Float = 290, seg = 160, rings = 40               // 촘촘하게 (64분할은 꼭대기가 늘어나 보였음 — 어나더 스페이스 2-1)
        let c = P(0, 0, 0)
        for k in 0..<seg {
            let a0 = 2 * Float.pi * Float(k) / Float(seg), a1 = 2 * Float.pi * Float(k + 1) / Float(seg)
            let u0 = Float(k) / Float(seg), u1 = Float(k + 1) / Float(seg)
            for r in 0..<rings {
                let e0 = Float.pi / 2 * Float(r) / Float(rings), e1 = Float.pi / 2 * Float(r + 1) / Float(rings)
                func pt(_ a: Float, _ e: Float) -> SIMD3<Float> { c + V3(cos(a) * cos(e), sin(e), sin(a) * cos(e)) * R }
                m.quad(pt(a0, e0), pt(a1, e0), pt(a1, e1), pt(a0, e1), normal: -simd_normalize(pt(a0, e0) - c),
                       uv: (V2(u0, e0 / (.pi / 2)), V2(u1, e0 / (.pi / 2)), V2(u1, e1 / (.pi / 2)), V2(u0, e1 / (.pi / 2))))
            }
            // 치마: 지평선 아래 60m 까지 (지평선 줄 색)
            let p0 = c + V3(cos(a0), 0, sin(a0)) * R, p1 = c + V3(cos(a1), 0, sin(a1)) * R
            m.quad(p0 - V3(0, 60, 0), p1 - V3(0, 60, 0), p1, p0, normal: -simd_normalize(V3(cos(a0), 0, sin(a0))),
                   uv: (V2(u0, 0.002), V2(u1, 0.002), V2(u1, 0.002), V2(u0, 0.002)))
        }
        add(m, WTex.unlit(skyName, V3(1, 1, 1), folder: "sky", sampler: WTex.band), "sky")
    }

    // MARK: 구름·달 (0.13.10)
    /// 하늘을 천천히 흐르는 구름 (어나더 스페이스 RoomWorld.addClouds 와 같은 구름 그림·높이·흐름): 지금 그곳 구름 양에 맞춰 수를 정함 —
    /// 맑음이어도 구름이 조금(20~55%) 있으면 두세 개, 구름 많음 6개, 거의 덮이면 8개, 비·눈 5개(비구름), 폭우 6개. 바람 불면 빠르게.
    /// 예전엔 하늘 그림 한 장뿐이라 구름이 많은 날도 하늘이 맑게 멈춰 보였음
    var cloudEs: [(e: Entity, v: SIMD3<Float>)] = []
    var cloudLeft: Float = 0
    private func addClouds() {
        let cover = WalkWeather.shared.cover ?? (wx == .clear ? 10 : 70)
        let n: Int
        switch wx {
        case .clear: n = cover >= 20 ? (cover >= 40 ? 3 : 2) : 0
        case .wind: n = 4
        case .cloudy: n = cover >= 85 ? 8 : 6
        case .storm: n = 6
        default: n = 5
        }
        guard n > 0 else { return }
        let kinds: [Int]
        switch wx {
        case .storm, .rain: kinds = [5, 5, 3, 0, 5, 2]
        case .wind: kinds = [4, 3, 4, 1, 0, 4]
        case .cloudy: kinds = [0, 1, 2, 3, 5, 1]
        default: kinds = [0, 3, 1, 4, 2, 0]
        }
        let dim: Float = wx == .storm ? 0.45 : ([.rain, .drizzle].contains(wx) ? 0.7 : 1)
        let wind: Float = wx == .wind || wx == .storm ? 6 : 2
        let da = rng.f(0...(2 * .pi))
        let dir = V3(cos(da), 0, sin(da))
        // 빛깔: 밝기만 시간·날씨에서, 색은 살짝 푸른 회색 (밤·흐린 날 먹구름이 갈색 얼룩처럼 보이지 않게 — 어나더 스페이스와 같음)
        let l0 = time.haze * 0.4 + light * 0.6
        let lum = l0.x * 0.3 + l0.y * 0.59 + l0.z * 0.11
        let col = V3(0.9, 0.93, 1.0) * lum * dim
        let c = P(0, 0, 0)
        for i in 0..<n {
            var m = UnlitMaterial(color: WTex.color(col))
            let k = kinds[i % kinds.count]
            if let t = WTex.get("cloud_\(k)", "sky") { m.color = .init(tint: WTex.color(col), texture: .init(t)) }
            if let a = WTex.get("cloud_\(k)_a", "sky", raw: true) {
                m.blending = .transparent(opacity: .init(scale: 0.92, texture: .init(a)))
            } else { m.blending = .transparent(opacity: .init(floatLiteral: 0.92)) }
            m.writesDepth = false                 // 반투명 판이 뒤의 것을 네모나게 지우지 않게
            let w = rng.f(70...160)
            let e = ModelEntity(mesh: .generatePlane(width: w, depth: w * rng.f(0.42...0.6)), materials: [m])
            e.name = "cloud"
            e.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0]) * simd_quatf(angle: rng.f(0...(2 * .pi)), axis: [0, 1, 0])
            e.position = c + V3(rng.f(-160...160), rng.f(55...110), rng.f(-160...160))
            root.addChild(e)
            cloudEs.append((e, dir * wind * rng.f(0.7...1.3)))
        }
    }

    /// 달 (0.13.10): 오늘 그곳의 실제 달 — 모양(차고 기욺)과 지금 높이를 날짜·시각·위치로 셈해, 지평선 위 4도 넘게 떠 있을 때만
    /// (밤·새벽·해질녘, 흐림·비·눈이 아닐 때). 방향(동서남북)은 가상 산책 세계가 실제 나침반과 맞춰져 있지 않아 산책마다 정함.
    /// 크기·그림은 어나더 스페이스 달과 같음(보이는 지름 2.2도, 달 모양 일곱 가지 그림 중 오늘에 가장 가까운 것)
    private func addMoon() {
        guard [.night, .dusk, .dawn].contains(time), [.clear, .cloudy, .wind].contains(wx) else { return }
        var lat = 37.57, lon = 126.98
        if let c = WalkWeather.shared.coord { lat = c.lat; lon = c.lon }
        else if let z = WalkWeather.zoneCity() { lat = z.lat; lon = z.lon }
        let m = WalkEnv.moonNow(lat: lat, lon: lon, at: Date())
        guard m.alt > 4 * .pi / 180, let ph = m.phase else { return }
        guard let tx = WTex.get("moon_ph\(ph)") else { return }
        var mat = UnlitMaterial(color: .white)
        var tp = MaterialParameters.Texture(tx); tp.sampler = WTex.clamp
        let k: Float = time == .night ? 1 : 0.8
        mat.color = .init(tint: WTex.color(V3(k, k, k * 0.97)), texture: tp)
        if let a = WTex.get("moon_ph\(ph)_a", raw: true) {
            var ap = MaterialParameters.Texture(a); ap.sampler = WTex.clamp
            mat.blending = .transparent(opacity: .init(scale: 1, texture: ap))
            mat.opacityThreshold = 0.5
        }
        let dist: Float = 270
        let az = rng.f(0...(2 * .pi))
        let v = V3(cos(m.alt) * cos(az), sin(m.alt), cos(m.alt) * sin(az))
        let c = P(0, 0, 1.6)
        let e = ModelEntity(mesh: .generatePlane(width: dist * 0.0384, height: dist * 0.0384), materials: [mat])
        e.name = "moon"
        let at = c + v * dist
        root.addChild(e)
        e.look(at: at + v, from: at, relativeTo: root)          // 판 앞면(+z)이 나를 봄
    }

    /// 지금 달의 높이(라디안)와 모양 번호 (0 초승 · 1 상현 · 2 차는 달 · 3 보름 · 4 기우는 달 · 5 하현 · 6 그믐달, 삭 무렵은 nil).
    /// 간단한 달·해 위치식(오차 1~2도) — 달 황경·황위 → 적경·적위 → 그곳 항성시로 고도
    static func moonNow(lat: Double, lon: Double, at d: Date) -> (alt: Float, phase: Int?) {
        let rad = Double.pi / 180
        let n = d.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545.0
        func norm(_ x: Double) -> Double { let y = x.truncatingRemainder(dividingBy: 360); return y < 0 ? y + 360 : y }
        // 해
        let gS = norm(357.528 + 0.9856003 * n) * rad
        let lS = norm(280.460 + 0.9856474 * n + 1.915 * sin(gS) + 0.020 * sin(2 * gS))
        // 달
        let L = norm(218.316 + 13.176396 * n), M = norm(134.963 + 13.064993 * n) * rad, F = norm(93.272 + 13.229350 * n) * rad
        let lam = norm(L + 6.289 * sin(M)) * rad, bet = 5.128 * sin(F) * rad
        let eps = 23.439 * rad
        let ra = atan2(sin(lam) * cos(eps) - tan(bet) * sin(eps), cos(lam))
        let dec = asin(sin(bet) * cos(eps) + cos(bet) * sin(eps) * sin(lam))
        let gmst = norm(280.46061837 + 360.98564736629 * n)
        let H = (gmst + lon) * rad - ra
        let p = lat * rad
        let alt = asin(sin(p) * sin(dec) + cos(p) * cos(dec) * cos(H))
        // 모양: 해와 달의 황경 차 (0 = 삭, 180 = 보름)
        let e = norm(lam / rad - lS)
        var ph: Int?
        switch e {
        case 15..<62: ph = 0
        case 62..<112: ph = 1
        case 112..<157: ph = 2
        case 157..<203: ph = 3
        case 203..<248: ph = 4
        case 248..<298: ph = 5
        case 298..<345: ph = 6
        default: ph = nil
        }
        return (Float(alt), ph)
    }

    /// 걸을 수 있는 칸 바닥 (5cm 칸을 큰 사각형으로 합쳐서)
    private func insideGround() {
        let W = map.W, H = map.H
        guard map.walk.count == W * H else { return }
        var open: [SIMD2<Int32>: (j0: Int, j1: Int)] = [:]      // (i0, i1) → 시작·끝 줄
        var rects: [(Int, Int, Int, Int)] = []
        for j in 0...H {
            var runs: [SIMD2<Int32>] = []
            if j < H {
                var i = 0
                while i < W {
                    if map.walk[j * W + i] != 0 { let a = i; while i < W && map.walk[j * W + i] != 0 { i += 1 }; runs.append(SIMD2<Int32>(Int32(a), Int32(i))) }
                    else { i += 1 }
                }
            }
            let rs = Set(runs)
            for (k, v) in open where !rs.contains(k) { rects.append((Int(k.x), Int(k.y), v.j0, j)); open[k] = nil }
            for r in runs where open[r] == nil { open[r] = (j, j) }
        }
        var m = WMesh()
        let tile: Float = place == .beach ? 2.4 : (place == .greenhouse ? 1.1 : 2.0)
        for (i0, i1, j0, j1) in rects {
            let u0 = map.u0 + Float(i0) * map.res, u1 = map.u0 + Float(i1) * map.res
            let v0 = map.v0 + Float(j0) * map.res, v1 = map.v0 + Float(j1) * map.res
            let a = Q(V2(u0, v0), 0.006), b = Q(V2(u1, v0), 0.006), c = Q(V2(u1, v1), 0.006), d = Q(V2(u0, v1), 0.006)
            m.quad(a, b, c, d, normal: V3(0, 1, 0), uv: (V2(a.x / tile, a.z / tile), V2(b.x / tile, b.z / tile), V2(c.x / tile, c.z / tile), V2(d.x / tile, d.z / tile)))
        }
        let name: String
        switch place {
        case .alley: name = "sidewalk"
        case .park: name = "dirt"
        case .beach: name = "planks"
        case .greenhouse: name = "brick"            // 온실 바닥: 벽돌 포장
        case .real: name = "sidewalk"
        }
        add(m, WTex.unlit(name, safe(place == .beach ? 0.95 : (place == .greenhouse ? 0.8 : 1))), "inside")
    }

    /// 벽 줄마다 경계 — 0.13.31: 그림 한 장(얇은 판) 대신 입체 (어나더 스페이스 규칙 '바깥 장소 = 그 테마의 입체 울타리').
    /// 집 앞: 낮은 벽돌 담 + 갓돌 · 공원: 나무 기둥·가로대 울타리 + 뒤 생울타리 덤불 · 바닷가: 말뚝·밧줄 + 모래 언덕 풀 무더기.
    /// 벽 앞면(걸을 수 있는 쪽)에서 바깥으로만 세움 — 걷는 곳을 좁히지 않음. 문 자리는 비움(벽 줄에 없음)
    /// 벽 끝 늘림 (0.13.81, 어나더 스페이스 '모서리 늘림'과 같은 규칙을 모든 벽에): 벽 wi 의 끝(a 또는 b)에서 같은 점을 나누는 다른 벽이
    /// 있고, 늘린 쪽이 그 벽의 뒤(바깥)면 th 만큼 늘림 — 두 벽이 모서리에서 딱 맞닿기만 해 생기는 틈(뒤가 비침)을 메움.
    /// 늘린 끝이 다른 벽 면과 같은 평면에 놓이지 않게 th 는 '그 벽 두께 + 1cm'. 반대로 방 안쪽(ㄱ자 안쪽 모서리)으로 튀어나가면 늘리지 않음
    func cornerExt(_ wi: Int, atB: Bool, _ th: Float) -> Float {
        let ws = map.walls
        guard wi < ws.count else { return 0 }
        let w = ws[wi]
        let len = simd_distance(w.a, w.b)
        guard len > 0.01 else { return 0 }
        let p = atB ? w.b : w.a
        let d = (w.b - w.a) / len * (atB ? 1 : -1)
        let x = p + d * 0.05
        var best: (Float, Int)?
        for (vi, v) in ws.enumerated() where vi != wi {
            let e = min(simd_distance(v.a, p), simd_distance(v.b, p))
            if e < 0.06, best == nil || e < best!.0 { best = (e, vi) }
        }
        guard let vi = best?.1 else { return gapExt(wi, p: p, d: d, th) }
        let v = ws[vi]
        let vl = simd_distance(v.a, v.b)
        guard vl > 0.01 else { return 0 }
        if abs(simd_dot((v.b - v.a) / vl, d)) > 0.95 { return 0 }          // 같은 줄로 이어지는 벽: 틈 없음
        return simd_dot(x - v.a, -v.n) > 0 ? th : 0
    }

    /// 끝을 나누는 벽이 없을 때 (0.14.1): 벽 끝 바로 앞(20cm 안)에서 다른 벽의 앞면을 가로지르면 그 벽 면까지 + th 늘림.
    /// 0.13.81 은 두 벽 끝점이 6cm 안에 붙어 있을 때만 늘려, 저장한 벽 줄 끝이 맞닿는 벽에서 조금 떨어져 있거나(스캔 오차) 다른 벽의
    /// 가운데에 와 닿는(ㅜ자) 모서리는 그대로 남아, 그 틈으로 뒤(바깥·하늘)가 세로 줄로 비쳤음
    private func gapExt(_ wi: Int, p: SIMD2<Float>, d: SIMD2<Float>, _ th: Float) -> Float {
        var bestT: Float?
        for (vi, v) in map.walls.enumerated() where vi != wi {
            let vl = simd_distance(v.a, v.b)
            guard vl > 0.01 else { continue }
            let vd = (v.b - v.a) / vl
            if abs(simd_dot(vd, d)) > 0.95 { continue }                     // 같은 줄로 이어지는 벽
            let den = simd_dot(d, v.n)
            guard den < -0.3 else { continue }                              // 늘리는 쪽이 그 벽의 뒤(바깥)로 갈 때만
            let t = -simd_dot(p - v.a, v.n) / den                            // 벽 끝에서 그 벽 앞면까지
            guard t > -0.02, t < 0.2 else { continue }
            let u = simd_dot(p + d * t - v.a, vd)                            // 닿는 자리가 그 벽 줄 안이어야
            guard u > -0.02, u < vl + 0.02 else { continue }
            if bestT == nil || t < bestT! { bestT = t }
        }
        guard let t = bestT else { return 0 }
        return max(0, t) + th
    }

    private func fences() {
        guard place != .real, place != .greenhouse else { return }          // 온실은 벽마다 유리벽·벽돌벽 (greenhouseWalls)
        var wall = WMesh(), cap = WMesh(), post = WMesh(), rail = WMesh(), rope = WMesh(), leafL = WMesh(), leafD = WMesh(), part = WMesh()
        // 0.13.55: 벽 너머 2m 안에 집 안(걸을 수 있는 곳·가구)이 있으면 '방과 방 사이 벽' — 그 벽은 담·울타리 대신 벽 줄 바깥 10cm 두께의
        // 낮은 칸막이로만 세움. 전엔 모든 벽을 '바깥 경계'로 봐서 방 사이 벽마다 덤불·풀 무더기(반지름 50~70cm)를 너머 방 바닥에
        // 줄지어 놓아(공원·바닷가) 옆방 길을 전부 막았음. 바깥 경계의 덤불도 벽 줄 안쪽으로는 넘어오지 않게 (가장 큰 반지름 + 5cm 밖에)
        let fm = map.furnMap, fc = map.furnCell
        func house(_ p: SIMD2<Float>) -> Bool {
            if let c = map.cell(p), map.walk.count > c, map.walk[c] != 0 { return true }
            let k = SIMD2<Int32>(Int32((p.x / fc).rounded(.down)), Int32((p.y / fc).rounded(.down)))
            return (fm[k] ?? 0) > 0.04
        }
        // 0.13.81: 방 사이 칸막이는 두 방이 각자 세우므로 벽 두께가 10cm 안팎이면 두 칸막이가 같은 자리에 겹쳐(앞뒤 면이 같은 평면) 깜빡였음 —
        // 이미 세운 칸막이 자리(평면, 바깥으로 10cm 띠)와 겹치는 구간은 건너뜀
        var partBands: [(a: SIMD2<Float>, d: SIMD2<Float>, o: SIMD2<Float>, L: Float)] = []
        func partCovered(_ q: SIMD2<Float>) -> Bool {
            for b in partBands {
                let r = q - b.a
                let al = simd_dot(r, b.d), of = simd_dot(r, b.o)
                if al > -0.02 && al < b.L + 0.02 && of > -0.03 && of < 0.13 { return true }
            }
            return false
        }
        for (wi, w) in map.walls.enumerated() {
            let len = simd_distance(w.a, w.b)
            guard len > 0.01 else { continue }
            let dir2 = (w.b - w.a) / len, out2 = -w.n
            let n2 = map.ex * w.n.x + map.ez * w.n.y
            let inw = simd_normalize(V3(n2.x, 0, n2.y)), out = -inw
            let dz = Float(wi % 5) * 0.002                     // 모서리에서 겹치는 윗면 높이를 조금씩 달리 (깜빡임 없게)
            let step: Float = 0.25
            let nseg = max(1, Int((len / step).rounded(.up)))
            var inner: [Bool] = []
            for k in 0..<nseg {
                let p = w.a + dir2 * (len * (Float(k) + 0.5) / Float(nseg))
                var d: Float = 0.25, hit = false
                while d <= 2.0 && !hit { if house(p + out2 * d) { hit = true }; d += 0.1 }
                inner.append(hit)
            }
            var k0 = 0
            while k0 < nseg {
                var k1 = k0
                while k1 + 1 < nseg && inner[k1 + 1] == inner[k0] { k1 += 1 }
                let a2 = w.a + dir2 * (len * Float(k0) / Float(nseg)), b2 = w.a + dir2 * (len * Float(k1 + 1) / Float(nseg))
                let a = Q(a2, 0), b = Q(b2, 0)
                let L = simd_distance(a, b)
                let dir = (b - a) / max(L, 1e-4)
                let mid = (a + b) / 2
                // 0.13.80: 벽 줄의 진짜 끝(모서리)에서만 늘림 — 어나더 스페이스 0.5.45 와 같은 원인: 같은 벽 줄 위에서 담 ↔ 칸막이가 바뀌는
                // 자리에서도 담을 12cm(갓돌 14cm) 늘려, 늘린 담 안쪽 면이 칸막이 안쪽 면과 같은 평면에 12cm 겹쳐 그 자리만 깜빡였음
                let atA = k0 == 0, atB = k1 == nseg - 1
                k0 = k1 + 1
                if inner[k1] {
                    // 방 사이 칸막이: 벽 줄에서 바깥으로 10cm 두께, 1.1m (공원: 다듬은 생울타리 · 바닷가: 판자 · 집 앞: 벽돌)
                    // 0.13.81: 이미 세운 칸막이와 겹치는 곳은 빼고, 모서리(벽 끝)에선 맞닿는 벽 뒤로 11cm 늘려 틈을 메움
                    let ea: Float = atA ? cornerExt(wi, atB: false, 0.11) : 0, eb: Float = atB ? cornerExt(wi, atB: true, 0.11) : 0
                    let n5 = max(1, Int((L / 0.05).rounded(.up)))
                    var free: [Bool] = []
                    for m in 0..<n5 { free.append(!partCovered(a2 + dir2 * (L * (Float(m) + 0.5) / Float(n5)) + out2 * 0.05)) }
                    var m0 = 0
                    while m0 < n5 {
                        var m1 = m0
                        while m1 + 1 < n5 && free[m1 + 1] == free[m0] { m1 += 1 }
                        if free[m0] {
                            let s0 = L * Float(m0) / Float(n5) - (m0 == 0 ? ea : 0), s1 = L * Float(m1 + 1) / Float(n5) + (m1 == n5 - 1 ? eb : 0)
                            let c = a + dir * ((s0 + s1) / 2)
                            part.box(c + out * 0.05 + V3(0, 0.55 + dz, 0), V3((s1 - s0) / 2, 0.55 + dz, 0.05), ax: dir, az: out, tile: 0.8)
                        }
                        m0 = m1 + 1
                    }
                    partBands.append((a2, dir2, out2, L))
                    continue
                }
                switch place {
                case .alley:
                    // 0.13.81: 모서리 늘림은 맞닿는 벽 뒤로 갈 때만, 담 두께(24cm) + 1cm — 전엔 늘 12cm 라 바깥 모서리 네모(24×24cm)가 반만 메워졌음
                    let ea: Float = atA ? cornerExt(wi, atB: false, 0.25) : 0, eb: Float = atB ? cornerExt(wi, atB: true, 0.25) : 0
                    let ca: Float = ea > 0 ? 0.28 : 0.02, cb: Float = eb > 0 ? 0.28 : 0.02
                    wall.box(mid + dir * ((eb - ea) / 2) + out * 0.12 + V3(0, 0.5, 0), V3(L / 2 + (ea + eb) / 2, 0.5 + dz, 0.12), ax: dir, az: out, tile: 0.8)
                    cap.box(mid + dir * ((cb - ca) / 2) + out * 0.12 + V3(0, 1.03 + dz, 0), V3(L / 2 + (ca + cb) / 2, 0.03, 0.15), ax: dir, az: out, tile: 0.8)
                case .park:
                    let np = max(1, Int(ceil(L / 1.3)))
                    for k in 0...np {
                        let q = a + dir * (L * Float(k) / Float(np)) + out * 0.06
                        post.box(q + V3(0, 0.56 + dz, 0), V3(0.05, 0.56 + dz, 0.05), ax: dir, az: out, tile: 0.5)
                    }
                    for y: Float in [0.45, 0.88] { rail.box(mid + out * 0.06 + V3(0, y + dz, 0), V3(L / 2, 0.035, 0.022), ax: dir, az: out, tile: 0.6) }
                    let nb = max(1, Int(L / 0.9))
                    for k in 0..<nb {
                        let rr = V3(rng.f(0.4...0.55), rng.f(0.45...0.75), rng.f(0.4...0.55))
                        let q = a + dir * (L * (Float(k) + 0.5) / Float(nb)) + out * (max(rr.x, rr.z) + 0.15)
                        let c = q + V3(0, rr.y * 0.75, 0), ph = rng.f(0...6.28)
                        leafL.blob(c, rr, part: 1, ph: ph, tile: 1); leafD.blob(c, rr, part: -1, ph: ph, tile: 1)
                    }
                case .beach:
                    let np = max(1, Int(ceil(L / 1.6)))
                    var tops: [SIMD3<Float>] = []
                    for k in 0...np {
                        let q = a + dir * (L * Float(k) / Float(np)) + out * 0.06
                        post.cylinder(q, r: 0.05, h: 0.9, seg: 7, tile: 0.5)
                        tops.append(q)
                    }
                    for k in 0..<(tops.count - 1) {
                        for y: Float in [0.45, 0.78] {
                            let p0 = tops[k] + V3(0, y, 0), p1 = tops[k + 1] + V3(0, y, 0)
                            rope.tube(p0, (p0 + p1) / 2 - V3(0, 0.05, 0), r: 0.012); rope.tube((p0 + p1) / 2 - V3(0, 0.05, 0), p1, r: 0.012)   // 밧줄은 가운데가 살짝 처짐
                        }
                    }
                    let nb = max(1, Int(L / 1.1))
                    for k in 0..<nb {
                        let rr = V3(rng.f(0.3...0.42), rng.f(0.22...0.35), rng.f(0.3...0.42))
                        let q = a + dir * (L * (Float(k) + 0.5) / Float(nb)) + out * (max(rr.x, rr.z) + 0.15)
                        leafL.blob(q, rr, part: 1, wob: 0.22, ph: rng.f(0...6.28), tile: 0.8)
                    }
                case .real, .greenhouse: break
                }
            }
        }
        add(wall, WTex.unlit("brick", safe(1)), "fence")
        add(cap, WTex.unlit("concrete", safe(1.05)), "fence")
        add(post, WTex.unlit("planks", safe(0.8)), "fence")
        add(rail, WTex.unlit("planks", safe(1)), "fence")
        add(rope, WTex.plain(safe(0.85) * V3(0.85, 0.75, 0.55)), "fence")
        add(leafL, WTex.unlit(place == .beach ? "grass" : "moss", safe(place == .beach ? 0.95 : 0.9)), "fence")
        add(leafD, WTex.unlit("moss", safe(0.6)), "fence")
        let pn: String = place == .park ? "moss" : (place == .beach ? "planks" : "brick")
        add(part, WTex.unlit(pn, safe(place == .park ? 0.75 : 0.9)), "fence")
    }

    /// 입체 나무 (0.13.31: 그림 두 장을 엇갈려 세운 십자 판 대신) — 활엽수: 줄기 + 잎 덩어리 4~6개(위는 밝게·아래는 그늘),
    /// 소나무: 줄기 + 원뿔 잎 층 넷 (어나더 스페이스 '나무는 얇은 판 말고 입체')
    struct Trees { var lit = WMesh(), dark = WMesh(), pine = WMesh(), pineDark = WMesh(), trunk = WMesh() }
    func tree3D(_ f: inout Trees, _ b: SIMD3<Float>, h: Float, pine: Bool) {
        let ph = rng.f(0...6.28)
        if pine {
            f.trunk.cylinder(b, r: h * 0.025, h: h * 0.32, seg: 7, cap: false, tile: 0.5)
            for k in 0..<4 {
                let y = h * (0.2 + 0.17 * Float(k)), r = h * (0.27 - 0.05 * Float(k)), ch = h * (0.36 - 0.04 * Float(k))
                f.pine.cone(b + V3(0, y, 0), r: r, h: ch, seg: 9, ph: ph + Float(k), tile: 1.2)
                f.pineDark.cone(b + V3(0, y, 0), r: r, h: ch, seg: 9, bottom: true, ph: ph + Float(k))
            }
        } else {
            f.trunk.cylinder(b, r: h * 0.035, h: h * 0.62, seg: 7, cap: false, tile: 0.5)
            let n = Int(rng.f(4...6.99))
            for k in 0..<n {
                let a = ph + Float(k) * 2.4
                let off = k == 0 ? V3(0, h * 0.1, 0) : V3(cos(a), 0, sin(a)) * h * rng.f(0.10...0.18)
                let c = b + V3(0, h * rng.f(0.6...0.76), 0) + off
                let rr = V3(1, 0.8, 1) * h * rng.f(0.16...0.24)
                f.lit.blob(c, rr, part: 1, ph: a, tile: 1.2)
                f.dark.blob(c, rr, part: -1, ph: a, tile: 1.2)
            }
        }
    }
    func addTrees(_ f: Trees) {
        add(f.lit, WTex.unlit("moss", tint(0.95)), "tree")
        add(f.dark, WTex.unlit("moss", tint(0.55)), "tree")
        add(f.pine, WTex.unlit("moss", tint(0.6)), "tree")
        add(f.pineDark, WTex.unlit("moss", tint(0.35)), "tree")
        add(f.trunk, WTex.plain(tint(1) * V3(0.33, 0.25, 0.18)), "tree")
    }

    /// 가구 자리 → 그 장소의 사물 (가구 기둥 그대로의 크기 — 덩어리마다 한 재질). 윗면·옆면 그늘을 나눠 입체감
    private func props() {
        let fm = map.furnMap
        guard !fm.isEmpty else { return }
        let fc = map.furnCell
        var seen = Set<SIMD2<Int32>>()
        for (k0, _) in fm where !seen.contains(k0) {
            // 붙은 기둥 덩어리
            var group: [SIMD2<Int32>] = [], stack = [k0]
            seen.insert(k0)
            while let k = stack.popLast() {
                group.append(k)
                for dx: Int32 in -1...1 { for dy: Int32 in -1...1 where dx != 0 || dy != 0 {
                    let n = SIMD2<Int32>(k.x + dx, k.y + dy)
                    if fm[n] != nil && !seen.contains(n) { seen.insert(n); stack.append(n) }
                } }
            }
            let maxH = group.map { fm[$0] ?? 0 }.max() ?? 0
            var top = WMesh(), side = WMesh()
            for k in group {
                let h = fm[k] ?? 0
                guard h >= 0.03 else { continue }           // 0.13.81: 바닥(0.6cm)과 거의 같은 높이의 얇은 깔개 기둥은 그리지 않음 (바닥과 겹쳐 깜빡임)
                let u0 = Float(k.x) * fc, v0 = Float(k.y) * fc
                let c = [Q(V2(u0, v0), 0), Q(V2(u0 + fc, v0), 0), Q(V2(u0 + fc, v0 + fc), 0), Q(V2(u0, v0 + fc), 0)]
                let up = V3(0, h, 0)
                let tile: Float = 0.8
                top.quad(c[0] + up, c[1] + up, c[2] + up, c[3] + up, normal: V3(0, 1, 0),
                         uv: (V2(c[0].x / tile, c[0].z / tile), V2(c[1].x / tile, c[1].z / tile), V2(c[2].x / tile, c[2].z / tile), V2(c[3].x / tile, c[3].z / tile)))
                // 옆면: 이웃 기둥이 더 낮은 만큼만
                let nbr: [(SIMD2<Int32>, Int, Int)] = [(SIMD2<Int32>(k.x, k.y - 1), 0, 1), (SIMD2<Int32>(k.x + 1, k.y), 1, 2), (SIMD2<Int32>(k.x, k.y + 1), 2, 3), (SIMD2<Int32>(k.x - 1, k.y), 3, 0)]
                for (nk, i0, i1) in nbr {
                    let nh = fm[nk] ?? 0
                    guard nh < h - 0.001 else { continue }
                    let a = c[i0], b = c[i1]
                    let along = simd_length(V2(a.x, a.z)) / tile
                    let ctr = (c[0] + c[2]) / 2
                    let out = simd_normalize((a + b) / 2 - ctr)
                    side.quad(a + V3(0, nh, 0), b + V3(0, nh, 0), b + up, a + up, normal: out,
                              uv: (V2(along, nh / tile), V2(along + fc / tile, nh / tile), V2(along + fc / tile, h / tile), V2(along, h / tile)))
                }
            }
            let (tName, sName, tk, sk) = propLook(maxH)
            add(top, WTex.unlit(tName, safe(tk)), "prop")
            add(side, WTex.unlit(sName, safe(sk)), "prop")
        }
    }

    /// 저장 공간에 없는 현실 사물(지금 스캔으로 찾은 것)을 덮을 무늬 — 저장 가구와 같은 장소·높이 규칙 (윗면, 옆면) — 0.13.61
    func liveMats(_ h: Float) -> (RealityKit.Material, RealityKit.Material) {
        let (t, sd, tk, sk) = propLook(h)
        return (WTex.unlit(t, safe(tk)), WTex.unlit(sd, safe(sk)))
    }

    /// 장소·높이에 맞는 사물 무늬 (윗면, 옆면, 밝기)
    private func propLook(_ h: Float) -> (String, String, Float, Float) {
        switch place {
        case .park: return h < 1.3 ? ("moss", "grass", 0.82, 0.62) : ("moss", "moss", 0.8, 0.6)                 // 다듬은 생울타리·덤불
        case .beach: return h < 0.75 ? ("rock", "rock", 1.0, 0.78) : ("house_wood", "house_wood", 0.95, 0.75)    // 바위 / 나무 판잣집·보관함
        case .alley: return h < 0.8 ? ("moss", "brick", 0.85, 0.78) : ("concrete", "house_stone", 0.95, 0.78)    // 꽃밭 화단 / 돌담·전기함
        case .greenhouse: return h < 0.55 ? ("moss", "brick", 0.8, 0.72) : (h < 1.3 ? ("planks", "house_wood", 0.9, 0.7) : ("house_wood", "house_wood", 0.85, 0.65))   // 낮은 화단 / 분갈이 작업대 / 화분 선반
        case .real: return ("concrete", "concrete", 1, 0.8)
        }
    }

    // MARK: 집 앞 골목
    private func alley() {
        let far: Float = 140
        // 바닥: 우리 쪽 골목 포장 → 보도 → 좁은 차도(5.4m) → 보도 → 건너편 집
        let t0 = LB + 1.6                       // 보도 시작 (걸을 수 있는 곳 + 1.5m 밖)
        let road0 = t0 + 1.6, road1 = road0 + 5.4, walk1 = road1 + 1.6
        roadT = (road0, road1)
        // 블랭키씨 길: 우리 쪽 보도(전봇대 안쪽) · 건너편 보도(가로등 바깥쪽)
        lanes = [WalkBlankys.Lane(a: P(-35, t0 + 0.55, 0), b: P(35, t0 + 0.55, 0), half: 0.2),
                 WalkBlankys.Lane(a: P(-35, road1 + 1.0, 0), b: P(35, road1 + 1.0, 0), half: 0.2)]
        // 0.13.81: 바깥 땅은 집 바닥(0.6cm)보다 1.8cm 넘게 아래로 — 같은 자리에 6mm 차이로 겹쳐 먼 곳·비스듬히 볼 때 바닥이 깜빡일 수 있었음
        groundStrip("city_ground", -far, far, -LB - 8, t0, y: -0.012, tile: 3, k: 0.95)
        groundStrip("sidewalk", -far, far, t0, road0, y: 0.012, tile: 2, k: 1)
        groundStrip("asphalt", -far, far, road0, road1, y: 0.004, tile: 4, k: 0.92)
        groundStrip("sidewalk", -far, far, road1, walk1, y: 0.012, tile: 2, k: 1)
        groundStrip("city_ground", -far, far, walk1, walk1 + 30, y: -0.012, tile: 3, k: 0.95)
        groundStrip("city_ground", -far, far, -LB - 60, -LB - 8, y: -0.012, tile: 3, k: 0.95)
        // 연석 (보도 가장자리 12cm 턱)
        var curb = WMesh()
        for t in [road0, road1] { curb.box(P(0, t, 0.06), V3(far, 0.06, 0.08), ax: dA, az: dB, tile: 0.5) }
        add(curb, WTex.unlit("concrete", tint(0.95)))
        // 차도 가장자리 흰 실선
        var line = WMesh()
        for t in [road0 + 0.25, road1 - 0.25] {
            line.quad(P(-far, t - 0.06, 0.014), P(far, t - 0.06, 0.014), P(far, t + 0.06, 0.014), P(-far, t + 0.06, 0.014), normal: V3(0, 1, 0))
        }
        add(line, WTex.plain(tint(0.92)))
        // 집 줄: 우리 쪽(뒤)과 건너편 — 담장 + 2~3층 집 + 지붕
        houseRow(t: -LB - 8, facing: 1, from: -far, to: far)
        houseRow(t: walk1 + 1.2, facing: -1, from: -far, to: far)
        // 전봇대·전선 (보도 바깥 가장자리)
        var pole = WMesh(), wire = WMesh()
        var s = -far + rng.f(0...8)
        var last: SIMD3<Float>?
        while s < far {
            let base = P(s, road0 - 0.35, 0)
            pole.cylinder(base, r: 0.17, h: 9.5, seg: 10, tile: 1)
            pole.box(base + V3(0, 8.6, 0), V3(0.7, 0.06, 0.06), ax: dB, az: dA, tile: 0.5)
            let top = base + V3(0, 8.4, 0)
            if let l = last {
                // 처진 전선 세 가닥
                for o: Float in [-0.55, 0, 0.55] {
                    let a = l + dB * o, b = top + dB * o
                    let mid = (a + b) / 2 - V3(0, 0.45, 0)
                    wire.tube(a, mid, r: 0.012, seg: 4); wire.tube(mid, b, r: 0.012, seg: 4)
                }
            }
            last = top
            s += rng.f(22...30)
        }
        add(pole, WTex.unlit("concrete", tint(0.85)))
        add(wire, WTex.plain(tint(0.12)))
        // 가로등 (건너편 보도)
        var lamp = WMesh(), head = WMesh()
        s = -far + 10
        while s < far {
            let b = P(s, road1 + 0.4, 0)
            lamp.cylinder(b, r: 0.06, h: 5.2, seg: 8)
            lamp.tube(b + V3(0, 5.2, 0), b + V3(0, 5.25, 0) - dB * 0.9, r: 0.045)
            head.box(b + V3(0, 5.18, 0) - dB * 0.95, V3(0.28, 0.06, 0.12), ax: dB, az: dA, tile: 1)
            s += 24
        }
        add(lamp, WTex.plain(tint(0.32)))
        add(head, WTex.plain(night ? V3(1, 0.92, 0.7) : tint(0.75)))
        // 화분 (우리 쪽 담장 앞) — 몇 개
        var pot = WMesh(), leaf = WMesh()
        for _ in 0..<10 {
            let ss = rng.f(-40...40)
            if abs(ss) < LA + 2 { continue }
            let b = P(ss, -LB - 7.5, 0)
            pot.cylinder(b, r: 0.22, h: 0.4, seg: 10, tile: 0.6)
            leaf.box(b + V3(0, 0.62, 0), V3(0.3, 0.25, 0.3), tile: 0.6)
        }
        add(pot, WTex.unlit("brick", tint(0.8)))
        add(leaf, WTex.unlit("moss", tint(0.85)))
        // 먼 도시 띠
        ring("far_city", r: 230, h: 34, y: -2, arcs: [0...(2 * .pi)], k: 0.95)
        carAt = CACurrentMediaTime() + Double(rng.f(2...8))
    }

    /// A 방향 띠 바닥 (s0…s1, t0…t1)
    func groundStrip(_ name: String, _ s0: Float, _ s1: Float, _ t0: Float, _ t1: Float, y: Float, tile: Float, k: Float) {
        var m = WMesh()
        let a = P(s0, t0, y), b = P(s1, t0, y), c = P(s1, t1, y), d = P(s0, t1, y)
        m.quad(a, b, c, d, normal: V3(0, 1, 0), uv: (V2(a.x / tile, a.z / tile), V2(b.x / tile, b.z / tile), V2(c.x / tile, c.z / tile), V2(d.x / tile, d.z / tile)))
        add(m, WTex.unlit(name, tint(k)), "ground")
    }

    /// 골목 집 한 줄: 길 쪽 담장(1.9m) + 대문 + 담장 뒤 3m 에 2~3층 집 + 박공지붕
    private func houseRow(t: Float, facing f: Float, from s0: Float, to s1: Float) {
        var wall = WMesh(), gate = WMesh(), roof = WMesh(), gable = WMesh()
        var facades: [String: WMesh] = [:]
        var s = s0
        let names = ["house_stucco", "house_plaster", "brick", "house_stone"]
        while s < s1 {
            let w = rng.f(8...12)
            let floors = Int(rng.f(2...3.99))
            let hgt = Float(floors) * 2.9 + 0.4
            let depth: Float = rng.f(8...10)
            let back = t - f * 3.2                       // 집 앞면 (담장에서 3.2m 뒤)
            let cs = s + w / 2
            // 담장 (길 쪽, 대문 자리는 비움)
            let gateS = cs + rng.f(-w / 4...w / 4)
            for (a, b) in [(s + 0.15, gateS - 1.1), (gateS + 1.1, s + w - 0.15)] where b > a {
                wall.box(P((a + b) / 2, t - f * 0.12, 0.95), V3((b - a) / 2, 0.95, 0.12), ax: dA, az: dB, tile: 1.2)
            }
            gate.box(P(gateS, t - f * 0.05, 1.0), V3(1.05, 1.0, 0.04), ax: dA, az: dB, tile: 1)
            // 집 몸: 앞면 무늬(창) + 옆·뒤
            let fName = names[Int(rng.f(0...3.99))]
            let c = P(cs, back - f * depth / 2, hgt / 2)
            var body = facades[fName] ?? WMesh()
            body.box(c, V3(w / 2 - 0.3, hgt / 2, depth / 2), ax: dA, az: dB, tile: 2.2, top: false)
            facades[fName] = body
            // 창: 층마다 창 2~3개 — 집 앞면 그림(townhouse)에서 창 하나(틀·유리)만 오려 씀
            var glass = WMesh()
            let nw = Int(w / 3.2)
            for fl in 0..<floors {
                for k in 0..<nw {
                    let ws = s + 0.3 + (w - 0.6) * (Float(k) + 0.5) / Float(nw)
                    let y0 = 0.9 + Float(fl) * 2.9
                    let o = back + f * 0.03
                    glass.quad(P(ws - 0.6, o, y0), P(ws + 0.6, o, y0), P(ws + 0.6, o, y0 + 1.3), P(ws - 0.6, o, y0 + 1.3), normal: dB * f,
                               uv: (V2(0.148, 0.786), V2(0.352, 0.786), V2(0.352, 0.953), V2(0.148, 0.953)))
                }
            }
            let lit: SIMD3<Float> = rng.chance(0.6) ? V3(1.6, 1.3, 0.85) : V3(0.5, 0.5, 0.55)
            add(glass, WTex.unlit("townhouse", night ? lit * 0.6 : tint(1), sampler: WTex.clamp))
            // 박공지붕 (A 쪽으로 마루)
            let ry = hgt, rh: Float = rng.f(1.6...2.4)
            let front = back + f * 0.4, rear = back - f * (depth + 0.4)
            let midT = (front + rear) / 2
            let l = s + 0.1, r = s + w - 0.1
            roof.quad(P(l, front, ry - 0.2), P(r, front, ry - 0.2), P(r, midT, ry + rh), P(l, midT, ry + rh), normal: simd_normalize(dB * f + V3(0, 1.3, 0)),
                      uv: (V2(0, 0), V2(w / 1.5, 0), V2(w / 1.5, 3), V2(0, 3)))
            roof.quad(P(r, rear, ry - 0.2), P(l, rear, ry - 0.2), P(l, midT, ry + rh), P(r, midT, ry + rh), normal: simd_normalize(-dB * f + V3(0, 1.3, 0)),
                      uv: (V2(0, 0), V2(w / 1.5, 0), V2(w / 1.5, 3), V2(0, 3)))
            for ss in [s + 0.3, s + w - 0.3] {
                let o: Float = ss < cs ? -1 : 1
                gable.tri(P(ss, back, ry), P(ss, back - f * depth, ry), P(ss, midT, ry + rh - 0.15), normal: dA * o, uv: (V2(0, 0), V2(depth / 2.2, 0), V2(depth / 4.4, rh / 2.2)))
            }
            s += w + rng.f(0.4...1.6)
        }
        add(wall, WTex.unlit("brick", tint(0.9)))
        add(gate, WTex.plain(tint(0.22)))
        add(roof, WTex.unlit("roof_tile", tint(0.85)))
        add(gable, WTex.unlit("house_plaster", tint(0.92)))
        for (n, m) in facades { add(m, WTex.unlit(n, tint(0.95))) }
    }

    // MARK: 공원
    private func park() {
        let far: Float = 150
        groundStrip("grass", -far, far, -far, far, y: -0.012, tile: 3, k: 0.95)
        // 0.13.58: 겹치는 바닥 띠 높이 차를 1~5mm → 8mm 넘게 (멀리서 풀밭·오솔길·차선이 번갈아 깜빡였음)
        // 오솔길: 걸을 수 있는 곳 양 끝에서 A 쪽으로 이어지고, 바깥에서 고리처럼 돎
        let pw: Float = 1.3
        // 블랭키씨 길: 가운데 오솔길 양쪽(걸을 수 있는 곳 끝에서 2m 밖부터) · 바깥 고리 오솔길 둘
        lanes = [WalkBlankys.Lane(a: P(LA + 2, 0, 0), b: P(48, 0, 0), half: 0.55),
                 WalkBlankys.Lane(a: P(-48, 0, 0), b: P(-LA - 2, 0, 0), half: 0.55),
                 WalkBlankys.Lane(a: P(-48, LB + 9, 0), b: P(48, LB + 9, 0), half: 0.55),
                 WalkBlankys.Lane(a: P(-48, -LB - 9, 0), b: P(48, -LB - 9, 0), half: 0.55)]
        groundStrip("dirt", LA + 0.5, 60, -pw, pw, y: 0.01, tile: 2, k: 1)
        groundStrip("dirt", -60, -LA - 0.5, -pw, pw, y: 0.01, tile: 2, k: 1)
        groundStrip("dirt", -60, 60, LB + 9 - pw, LB + 9 + pw, y: 0.018, tile: 2, k: 1)
        groundStrip("dirt", -60, 60, -LB - 9 - pw, -LB - 9 + pw, y: 0.018, tile: 2, k: 1)
        // 연못 (B 쪽 바깥, 둥근 물 + 돌 테두리)
        let pc = P(rng.f(-12...12), LB + 20, 0)
        var water = WMesh(), stones = WMesh()
        let pr: Float = 5.5
        for k in 0..<40 {
            let a0 = 2 * Float.pi * Float(k) / 40, a1 = 2 * Float.pi * Float(k + 1) / 40
            let e0 = dA * cos(a0) * pr + dB * sin(a0) * pr * 0.6, e1 = dA * cos(a1) * pr + dB * sin(a1) * pr * 0.6
            water.tri(pc + V3(0, 0.02, 0), pc + e0 + V3(0, 0.02, 0), pc + e1 + V3(0, 0.02, 0), normal: V3(0, 1, 0),
                      uv: (V2(pc.x / 6, pc.z / 6), V2((pc + e0).x / 6, (pc + e0).z / 6), V2((pc + e1).x / 6, (pc + e1).z / 6)))
            if k % 2 == 0 { stones.box(pc + e0 * 1.04 + V3(0, 0.12, 0), V3(rng.f(0.25...0.4), rng.f(0.12...0.2), rng.f(0.2...0.3)), ax: simd_normalize(e1 - e0), az: simd_normalize(e0), tile: 0.8) }
        }
        add(water, WTex.unlit("water", tint(0.8)))
        add(stones, WTex.unlit("rock", tint(0.9)))
        // 나무 (걸을 수 있는 곳 + 4m 밖, 오솔길·연못 피함): 십자 판 두 장
        var trees = Trees()
        var placed = 0, tries = 0
        while placed < 120 && tries < 1500 {
            tries += 1
            // 가까운 곳(8~30m)에 더 많이
            let ra = rng.f(0...(2 * .pi)), rr = rng.chance(0.55) ? rng.f(8...30) : rng.f(30...75)
            let s = cos(ra) * rr, t = sin(ra) * rr
            if abs(s) < LA + 4 && abs(t) < LB + 4 { continue }
            if abs(t) < pw + 1.8 && abs(s) < 62 { continue }
            if abs(abs(t) - (LB + 9)) < pw + 1.8 && abs(s) < 62 { continue }
            let b = P(s, t, 0)
            if simd_distance(V2(b.x, b.z), V2(pc.x, pc.z)) < pr + 2.5 { continue }
            let pine = !rng.chance(0.7)
            let h = pine ? rng.f(8...13) : rng.f(6...10)
            tree3D(&trees, b, h: h, pine: pine)
            placed += 1
        }
        addTrees(trees)
        // 벤치·가로등 (오솔길 가)
        var wood = WMesh(), iron = WMesh()
        for side: Float in [-1, 1] {
            var s = LA + 4
            while s < 55 {
                let ss = s * side
                if rng.chance(0.6) { bench(&wood, &iron, P(ss, pw + 0.9, 0), face: -dB) }
                if rng.chance(0.5) { bench(&wood, &iron, P(ss, -pw - 0.9, 0), face: dB) }
                let lb = P(ss + 3 * side, pw + 0.5, 0)
                iron.cylinder(lb, r: 0.05, h: 3.6, seg: 8)
                iron.box(lb + V3(0, 3.75, 0), V3(0.16, 0.2, 0.16), tile: 1)
                s += rng.f(10...16)
            }
        }
        add(wood, WTex.unlit("planks", tint(0.9)))
        add(iron, WTex.plain(tint(0.18)))
        // 둘레 숲 띠 + 먼 언덕
        ring("near_broad", r: 95, h: 26, y: -1, arcs: [0...(2 * .pi)], k: 0.95)
        ring("pano_hills", r: 220, h: 40, y: -3, arcs: [0...(2 * .pi)], k: 1)
    }

    /// 벤치 한 개 (앉는 판·등받이 나무, 다리 쇠)
    private func bench(_ wood: inout WMesh, _ iron: inout WMesh, _ b: SIMD3<Float>, face: SIMD3<Float>) {
        let side = simd_normalize(simd_cross(V3(0, 1, 0), face))
        for k in 0..<3 { wood.box(b + face * (Float(k) * 0.13 - 0.13) + V3(0, 0.44, 0), V3(0.8, 0.025, 0.05), ax: side, az: face, tile: 0.6) }
        for k in 0..<2 { wood.box(b - face * 0.24 + V3(0, 0.62 + Float(k) * 0.16, 0), V3(0.8, 0.05, 0.02), ax: side, az: face, tile: 0.6) }
        for x: Float in [-0.68, 0.68] {
            iron.box(b + side * x + V3(0, 0.22, 0), V3(0.025, 0.22, 0.22), ax: side, az: face, tile: 1)
            iron.box(b + side * x - face * 0.25 + V3(0, 0.6, 0), V3(0.025, 0.22, 0.025), ax: side, az: face, tile: 1)
        }
    }

    /// 나무 그림 십자 판 (밑 가운데 b)
    private func crossCard(_ m: inout WMesh, _ b: SIMD3<Float>, w: Float, h: Float, rot: Float) {
        for k in 0..<2 {
            let a = rot + Float(k) * .pi / 2
            let d = V3(cos(a), 0, sin(a)) * (w / 2)
            let n = V3(-sin(a), 0, cos(a))
            m.quad(b - d, b + d, b + d + V3(0, h, 0), b - d + V3(0, h, 0), normal: n, uv: (V2(0, 0), V2(1, 0), V2(1, 1), V2(0, 1)))
            m.quad(b + d, b - d, b - d + V3(0, h, 0), b + d + V3(0, h, 0), normal: -n, uv: (V2(1, 0), V2(0, 0), V2(0, 1), V2(1, 1)))
        }
    }

    /// 둥근 띠 (먼 풍경): 반지름 r, 높이 h, 각 범위(평면 B 쪽 기준 아님 — 저장 좌표 방위)
    /// once: 그림을 호 전체에 한 번만 펼침 (되풀이하지 않음 — 바닷가 섬)
    func ring(_ name: String, r: Float, h: Float, y: Float, arcs: [ClosedRange<Float>], k: Float, once: Bool = false) {
        guard WTex.get(name) != nil else { return }
        var m = WMesh()
        let c = P(0, 0, y)
        let seg = 96
        let reps = max(1, (2 * Float.pi * r / (h * 2.2)).rounded())
        for arc in arcs {
            for i in 0..<seg {
                let a0 = arc.lowerBound + (arc.upperBound - arc.lowerBound) * Float(i) / Float(seg)
                let a1 = arc.lowerBound + (arc.upperBound - arc.lowerBound) * Float(i + 1) / Float(seg)
                let p0 = c + V3(cos(a0), 0, sin(a0)) * r, p1 = c + V3(cos(a1), 0, sin(a1)) * r
                var u0 = a0 / (2 * .pi) * reps, u1 = a1 / (2 * .pi) * reps
                if once { u0 = Float(i) / Float(seg); u1 = Float(i + 1) / Float(seg) }
                m.quad(p0, p1, p1 + V3(0, h, 0), p0 + V3(0, h, 0), normal: -simd_normalize(V3(cos(a0), 0, sin(a0))), uv: (V2(u0, 0), V2(u1, 0), V2(u1, 1), V2(u0, 1)))
            }
        }
        add(m, WTex.cutout(name, tint(k)), "band")
    }

    // MARK: 바닷가
    private func beach() {
        let far: Float = 150
        // 모래사장 (B 쪽으로 물가까지) — 걸을 수 있는 곳은 해변 산책로 데크
        shoreT = LB + 10
        // 블랭키씨 길: 물가 젖은 모래 · 데크 가 마른 모래 (파라솔은 이 두 길을 비켜 꽂음)
        lanes = [WalkBlankys.Lane(a: P(-40, shoreT - 1.7, 0), b: P(40, shoreT - 1.7, 0), half: 0.6),
                 WalkBlankys.Lane(a: P(-30, LB + 2.0, 0), b: P(30, LB + 2.0, 0), half: 0.15)]
        groundStrip("sand", -far, far, -far, shoreT - 3, y: -0.012, tile: 3, k: 1)
        groundStrip("sand_wet", -far, far, shoreT - 3.2, shoreT + 0.4, y: -0.024, tile: 3, k: 0.9)
        // 바다: 물가부터 수평선(하늘 반구 안쪽)까지, 무늬가 천천히 흐름
        // 무늬 좌표는 장면 틀(s, t)로 — 바다를 A 쪽으로 무늬 한 칸만큼 옮겼다 되돌려도 이음이 보이지 않게
        func seaQuad(_ t0: Float, _ y: Float, _ tile: Float) -> WMesh {
            var m = WMesh()
            m.quad(P(-280, t0, y), P(280, t0, y), P(280, 280, y), P(-280, 280, y), normal: V3(0, 1, 0),
                   uv: (V2(-280 / tile, t0 / tile), V2(280 / tile, t0 / tile), V2(280 / tile, 280 / tile), V2(-280 / tile, 280 / tile)))
            return m
        }
        if let e = seaQuad(shoreT, -0.06, 12).entity(WTex.unlit("water", tint(0.9)), "sea") { root.addChild(e); sea = e }
        if let e = seaQuad(shoreT + 2, -0.04, 40).entity(WTex.cutout("water_swell", tint(0.95), sampler: WTex.tiling), "swell") { root.addChild(e); swell = e }
        // 밀려와 부서지는 물결 (물가를 오르내리는 흰 거품 띠 셋): t = 0 줄에 만들고 매 화면 B 쪽으로 옮김
        for k in 0..<3 {
            var fm = WMesh()
            fm.quad(P(-far, -1.2, 0), P(far, -1.2, 0), P(far, 1.2, 0), P(-far, 1.2, 0), normal: V3(0, 1, 0), uv: (V2(0, 0), V2(2 * far / 8, 0), V2(2 * far / 8, 1), V2(0, 1)))
            if let e = fm.entity(WTex.cutout("surf_foam", tint(1)), "surf") { root.addChild(e); surf.append((e, Float(k) / 3)) }
        }
        // 뭍 쪽: 사구 풀 + 해송 줄
        // 사구 풀: 낮은 풀 무더기 (0.13.31: 그림 판 대신 입체 덩어리)
        var grass = WMesh()
        for _ in 0..<90 {
            let s = rng.f(-90...90), t = -LB - rng.f(4...22)
            if abs(s) < LA + 2 && t > -LB - 3 { continue }
            let w: Float = rng.f(1.2...2.2)
            grass.blob(P(s, t, 0), V3(w * 0.4, w * rng.f(0.12...0.2), w * 0.32), part: 1, wob: 0.25, ph: rng.f(0...6.28), tile: 0.8)
        }
        add(grass, WTex.unlit("grass", tint(0.85)))
        var pines = Trees()
        for _ in 0..<45 {
            let s = rng.f(-110...110), t = -LB - rng.f(18...45)
            let w = rng.f(5...7), h = rng.f(9...14)
            tree3D(&pines, P(s, t, 0), h: h, pine: true)
            flyCaps.append((P(s, t, 0), P(s, t, h), w * 0.3))
        }
        addTrees(pines)
        // 파라솔 몇 개
        var pole = WMesh()
        let colors: [SIMD3<Float>] = [V3(0.9, 0.3, 0.25), V3(0.2, 0.45, 0.85), V3(0.95, 0.8, 0.25), V3(0.25, 0.7, 0.55)]
        for _ in 0..<7 {
            let s = rng.f(-60...60), t = rng.f((LB + 3)...(shoreT - 4.5))         // 물가 젖은 모래(블랭키씨 걷는 길)는 비움
            if abs(s) < LA + 3 { continue }
            let b = P(s, t, 0)
            parasols.append(b)
            pole.cylinder(b, r: 0.025, h: 2.2, seg: 6)
            var top = WMesh()
            for k in 0..<10 {
                let a0 = 2 * Float.pi * Float(k) / 10, a1 = 2 * Float.pi * Float(k + 1) / 10
                top.tri(b + V3(0, 2.45, 0), b + V3(cos(a0) * 1.1, 2.0, sin(a0) * 1.1), b + V3(cos(a1) * 1.1, 2.0, sin(a1) * 1.1),
                        normal: V3(0, 1, 0), uv: (V2(0.5, 1), V2(0, 0), V2(1, 0)))
                top.tri(b + V3(0, 2.43, 0), b + V3(cos(a1) * 1.1, 1.98, sin(a1) * 1.1), b + V3(cos(a0) * 1.1, 1.98, sin(a0) * 1.1),
                        normal: V3(0, -1, 0), uv: (V2(0.5, 1), V2(0, 0), V2(1, 0)))
            }
            add(top, WTex.plain(tint(1) * colors[Int(rng.f(0...3.99))]))
        }
        add(pole, WTex.plain(tint(0.85)))
        // 수평선 섬 띠 (바다 쪽 반만)
        let base = atan2(dB.z, dB.x)
        // 0.13.10: 섬 그림(크기·생김·간격이 다른 섬 몇 개)을 호에 한 번만 — 예전엔 작은 그림을 스무 번 넘게 되풀이해 똑같은 섬이 줄지어 섰음
        ring("far_islands", r: 260, h: 14, y: -2, arcs: [(base - 1.2)...(base + 1.2)], k: 0.95, once: true)
        // 요트 넷 (어나더 스페이스와 같은 모양 — 길이·선체 색·돛·돛대·슬루프/케치가 배마다 다름). 먼 바다(60~220m)를 0.6~1.4m/s 로 천천히
        var yg = SeededRNG(seed: rng.next())
        for i in 0..<4 {
            let L: Float = [rng.f(7...9), rng.f(10...13), rng.f(14...17), rng.f(8...12)][i]
            let y = WalkYacht.make(L: L, night: night, light: light, using: &yg)
            let t = rng.f(60...220), s = rng.f(-200...200)
            let v = rng.f(0.6...1.4) * (rng.chance(0.5) ? 1 : -1)
            let d = dA * (v > 0 ? 1 : -1)
            y.position = P(s, t, -0.05)
            y.orientation = simd_quatf(angle: atan2(d.x, d.z), axis: V3(0, 1, 0))
            root.addChild(y)
            yachts.append((y, v, s, t))
        }
        // 검은머리갈매기 넷 (어나더 스페이스와 같은 모델·움직임): 걸을 수 있는 곳 둘레를 날다가 바다 쪽에서 내려와
        // 가까운 모래사장(걸을 수 있는 곳에서 1.5m 넘게 밖)에 내려앉아 서성이다 날아오름 — 나·팸·블랭키씨가 다가오면 놀라 날아오름
        let sh = shoreT
        let gEnv = BeachGulls.Env(
            center: P(0, 0, 0), ground: map.floorY, inner: max(LA, LB), sea: dB,
            free: { [weak self] q, r in
                guard let self else { return false }
                let p = self.st(q)
                if abs(p.x) < self.LA + r && abs(p.y) < self.LB + r { return false }
                if p.y > sh - 0.2 || p.y < -self.LB - 3 || abs(p.x) > 70 { return false }
                return !self.parasols.contains { simd_distance(V2($0.x, $0.z), V2(q.x, q.z)) < 0.7 }
            },
            sand: { [weak self] in
                guard let self else { return .zero }
                return self.P(Float.random(in: -22...22), Float.random(in: (self.LB + 1.6)...(sh - 0.3)), 0)
            },
            look: .color, light: light)
        let gf = BeachGulls(gEnv, count: 4)
        gf.caps = flyCaps
        gf.blobs = parasols.map { ($0 + V3(0, 2.2, 0), Float(1.2), Float(0.35)) }
        root.addChild(gf.root)
        gullFlock = gf
    }

    // MARK: 비·눈 (어나더 스페이스 RoomWorld.precip 와 같은 규칙)
    /// 양은 '공기 1m³ 당 떠 있는 수'로: 내뿜는 수 = n × 넓이 × 밀도 × 빠르기, 수명 = (높이 - 5cm) ÷ 빠르기.
    /// 세계 하나 예산: 눈 5000·비 4000 개가 되게 밀도(최대 0.8), 밀도가 낮으면 송이를 √ 비율로 키움(최대 2배).
    /// 움직임 설정(가속·끌림·흔들림·회전·퍼짐·빛 받음)은 모두 0 — 끌림이 남으면 가운데 높이가 비고, 흔들림은 멀미를 일으킴.
    /// 입자 묶음 수: 걸을 수 있는 곳 둘레 1m 칸(머리 둘레는 끔) + 바깥 네 상자
    private func precipitation() {
        guard let pr = wx.precip else { return }
        let snow = pr.size > 0
        let top: Float = 6
        let (lo, hi) = map.bounds
        let inLo = lo - 1, inHi = hi + 1
        let outPad: Float = 6
        let vol = (inHi.x - inLo.x + 2 * outPad) * (inHi.y - inLo.y + 2 * outPad) * top
        let density = min(0.8, (snow ? 5000 : 4000) / max(1, pr.n * vol))
        let grow = min(2, max(1, (1 / max(density, 0.01)).squareRoot() * 0.6))
        func emitter(_ center2: SIMD2<Float>, _ size2: SIMD2<Float>, stopAt: Float = 0.05) -> Entity {
            // 어나더 스페이스처럼 기본 눈·비 설정에서 시작해 흔들림·끌림·회전·빛 받음을 모두 0 으로 (곧게 떨어짐)
            var p = snow ? ParticleEmitterComponent.Presets.snow : ParticleEmitterComponent.Presets.rain
            p.emitterShape = .box
            p.emitterShapeSize = SIMD3<Float>(size2.x, 0.05, size2.y)
            p.birthLocation = .volume
            p.birthDirection = .world
            p.emissionDirection = SIMD3<Float>(0, -1, 0)
            p.speed = pr.v
            p.speedVariation = 0
            p.mainEmitter.birthRate = pr.n * size2.x * size2.y * density * pr.v
            p.mainEmitter.lifeSpan = Double((top - stopAt) / pr.v)
            p.mainEmitter.lifeSpanVariation = 0
            p.mainEmitter.acceleration = .zero
            p.mainEmitter.dampingFactor = 0
            p.mainEmitter.vortexStrength = 0
            p.mainEmitter.attractionStrength = 0
            p.mainEmitter.noiseStrength = 0
            p.mainEmitter.spreadingAngle = 0
            p.mainEmitter.angularSpeed = 0
            p.mainEmitter.angularSpeedVariation = 0
            p.mainEmitter.isLightingEnabled = false
            p.spawnedEmitter = nil
            if snow { p.mainEmitter.size = pr.size * grow; p.mainEmitter.sizeMultiplierAtEndOfLifespan = 1 }
            let c: SIMD3<Float> = snow ? V3(0.95, 0.96, 1) * max(0.55, light.x) : V3(0.75, 0.8, 0.88) * max(0.45, light.x)
            p.mainEmitter.color = .constant(.single(WTex.color(c, snow ? 0.9 : 0.55)))
            p.mainEmitter.blendMode = .alpha
            let e = Entity()
            // 평면 → 저장 좌표: 상자는 평면 축에 맞춰 돌림
            let q = map.flat(center2)
            e.position = V3(q.x, map.floorY + top, q.y)
            e.orientation = simd_quatf(angle: -map.angle, axis: V3(0, 1, 0))
            e.components.set(p)
            root.addChild(e)
            return e
        }
        // 0.13.73 온실: 유리 지붕 위로도 내려 지붕에서 멈춤 (설계는 처음부터 '비·눈은 지붕 위에서 멈춤'이었는데 지붕 위 칸을 아예 만들지 않아,
        // 비가 와도 유리벽 너머 먼 띠에만 내려 탐험에선 날씨가 비로 보이지 않았음). 칸 수는 아래와 같은 한도(30개 남짓)
        if place == .greenhouse {
            // 0.13.77: 온실 지붕 위에는 비·눈을 내리지 않음 — 어나더 스페이스 0.5.43 에서 확인된 것과 같은 착시: 유리 지붕으로 올려다보면
            // 지붕 높이(보이지 않는 면)에서 사라지는 빗줄기가 방 안으로 내리는 것처럼 보임 → 그때 정한 규칙대로 실내 장소는 지붕 위에 안 내림.
            // 0.13.74(지붕 위에서 멈춤)·0.13.76(집 안/밖 나눔)은 이 규칙을 놓친 것이라 되돌림.
            // 집 둘레 1m 는 처마처럼 비움(0.5.42: 창 바로 밖 빗줄기가 창틀 안에 겹쳐 방 안에 내리는 것처럼 보였음) — 그 밖은 땅까지.
            // 집 경계 상자 안이라도 집 밖(ㄱ자 집의 빈 모서리 등)은 1m 줄마다 이어진 구간끼리 묶어 내림 (보통 묶음 30개 안팎)
            // 0.13.81: 집 자리(집 안 칸 + 그에 둘러싸인 빈 칸 — 두꺼운 벽 속·스캔 안 된 곳)를 1m 넓힌 칸 표로 판정. 전엔 집 안 칸만,
            // 그것도 1/3m 간격 점으로만 재서, 집 안 칸이 아닌 벽 두께·빈 곳 위 칸에 비가 내려 방 안(벽 앞)에 빗줄기가 보였음.
            // 어나더 스페이스는 방 윤곽(벽 포함)으로 재므로 이 문제가 없었음
            let GW = map.W, GH = map.H
            var eave = [UInt8](repeating: 0, count: GW * GH)
            if gh.footprint.count == GW * GH {
                let rr = Int((1.0 / map.res).rounded(.up))
                var dist = [Int](repeating: Int.max, count: GW * GH)
                var q: [Int] = []
                for c in 0..<(GW * GH) where gh.footprint[c] != 0 { dist[c] = 0; q.append(c) }
                var h = 0
                while h < q.count {
                    let c = q[h]; h += 1
                    let d0 = dist[c]
                    eave[c] = 1
                    if d0 >= rr { continue }
                    let i = c % GW, j = c / GW
                    for (a, b) in [(i - 1, j), (i + 1, j), (i, j - 1), (i, j + 1), (i - 1, j - 1), (i + 1, j + 1), (i - 1, j + 1), (i + 1, j - 1)] where a >= 0 && b >= 0 && a < GW && b < GH {
                        let n = b * GW + a
                        if dist[n] > d0 + 1 { dist[n] = d0 + 1; q.append(n) }
                    }
                }
            }
            func tileNearHouse(_ u: Float, _ v: Float, _ w: Float, _ d: Float) -> Bool {
                // 칸 안의 격자 칸 하나라도 집 자리 + 1m 면 내리지 않음 (격자 밖은 바깥)
                let i0 = Int(((u - map.u0) / map.res).rounded(.down)), i1 = Int(((u + w - map.u0) / map.res).rounded(.up))
                let j0 = Int(((v - map.v0) / map.res).rounded(.down)), j1 = Int(((v + d - map.v0) / map.res).rounded(.up))
                if i1 < 0 || j1 < 0 || i0 >= GW || j0 >= GH || eave.isEmpty { return false }
                for j in max(0, j0)...min(GH - 1, j1) { for i in max(0, i0)...min(GW - 1, i1) where eave[j * GW + i] != 0 { return true } }
                return false
            }
            var rv = inLo.y
            while rv < inHi.y {
                let d = min(1, inHi.y - rv)
                var runStart = inLo.x, runOut: Bool? = nil
                var ru = inLo.x
                while ru <= inHi.x {
                    var cls: Bool? = nil
                    if ru < inHi.x {
                        let w = min(1, inHi.x - ru)
                        cls = !tileNearHouse(ru, rv, w, d)
                    }
                    if cls != runOut {
                        if runOut == true, ru > runStart {
                            _ = emitter(V2((runStart + ru) / 2, rv + d / 2), V2(ru - runStart, d))
                        }
                        runStart = ru; runOut = cls
                    }
                    ru += 1
                }
                rv += 1
            }
        }
        // 안쪽 칸 (온실: 유리 지붕이 덮어 안쪽엔 내리지 않음 — 위에서 지붕까지만)
        // 0.13.72: 1m 칸 → 2m 칸. 1m 칸은 집 넓이만큼 입자 묶음이 생겨(12×10m 집이면 150개 넘게) 비·눈 오는 날 산책에 들어가면
        // 비전프로 화면 담당(backboardd)이 GPU 에서 멈춰 재부팅됐음 — 어나더 스페이스 0.5.31 과 같은 원인(입자 묶음 수가 공간 크기에 비례).
        // 탐험(온실)은 안쪽 칸이 없어(바깥 4개) 괜찮았음. 이제 집 넓이와 상관없이 최대 30개 남짓
        let cell: Float = max(2, ((inHi.x - inLo.x) * (inHi.y - inLo.y) / 30).squareRoot())
        var u = place == .greenhouse ? inHi.x : inLo.x
        while u < inHi.x {
            var v = inLo.y
            while v < inHi.y {
                let w = min(cell, inHi.x - u), d = min(cell, inHi.y - v)
                let c2 = V2(u + w / 2, v + d / 2)
                let e = emitter(c2, V2(w, d))
                let q = map.flat(c2)
                precipCells.append((e, V3(q.x, map.floorY, q.y), max(w, d) * 0.71))
                v += cell
            }
            u += cell
        }
        // 바깥 네 상자 (둘레 6m)
        let W = inHi.x - inLo.x, D = inHi.y - inLo.y
        _ = emitter(V2((inLo.x + inHi.x) / 2, inLo.y - outPad / 2), V2(W + 2 * outPad, outPad))
        _ = emitter(V2((inLo.x + inHi.x) / 2, inHi.y + outPad / 2), V2(W + 2 * outPad, outPad))
        _ = emitter(V2(inLo.x - outPad / 2, (inLo.y + inHi.y) / 2), V2(outPad, D))
        _ = emitter(V2(inHi.x + outPad / 2, (inLo.y + inHi.y) / 2), V2(outPad, D))
    }

    /// 머리(저장 좌표) 둘레 90cm 칸의 비·눈은 끔
    func precipHead(_ h: SIMD3<Float>) {
        for (e, c, r) in precipCells {
            let on = simd_distance(V2(c.x, c.z), V2(h.x, h.z)) > 0.9 + r
            if e.isEnabled != on { e.isEnabled = on }
        }
    }

    // MARK: 움직임 (매 화면)
    func tick(_ dt: Float, now: Double, sound: @escaping (String, SIMD3<Float>, Double) -> Void) {
        // 구름: 20초짜리 곧은 이동을 RealityKit 에 맡김 (어나더 스페이스: 매 화면 옮기면 띄엄띄엄 흐릿하게 보였음). 가운데에서 180m 넘으면 반대편으로
        cloudLeft -= dt
        if cloudLeft <= 0 && !cloudEs.isEmpty && root.scene != nil {
            cloudLeft = 20
            let c = P(0, 0, 0)
            for (e, v) in cloudEs {
                var p = e.position
                let off = p - c
                if abs(off.x) > 180 { p.x = c.x - copysign(170, off.x); e.position = p }
                if abs(off.z) > 180 { p.z = c.z - copysign(170, off.z); e.position = p }
                var tr = e.transform
                tr.translation = p + v * 20
                _ = e.move(to: tr, relativeTo: root, duration: 20, timingFunction: .linear)
            }
        }
        switch place {
        case .alley:
            if now > carAt { spawnCar(); carAt = now + Double(rng.f(14...38)) }
            for i in cars.indices.reversed() {
                cars[i].s += cars[i].dir * cars[i].v * dt
                cars[i].e.position = P(cars[i].s, cars[i].lane, 0)
                if abs(cars[i].s) > 150 { cars[i].e.removeFromParent(); cars.remove(at: i) }
            }
        case .beach:
            seaT += dt
            // 바다 무늬 흐름 (한 무늬 길이 12m 마다 되돌림 — 무늬가 같아 이음이 보이지 않음)
            if let s = sea { s.position = dA * (seaT * (wx == .storm ? 0.8 : wx == .wind ? 0.5 : 0.22)).truncatingRemainder(dividingBy: 12) }
            if let s = swell { s.position = -dA * (seaT * (wx == .storm ? 2.6 : wx == .wind ? 1.8 : 1.1)).truncatingRemainder(dividingBy: 40) }
            for (e, ph) in surf {
                // 밀려왔다(뭍 쪽) 빠져나감: 한 번 8초, 셋이 엇갈림
                let x = (seaT / 8 + ph).truncatingRemainder(dividingBy: 1)
                let t = shoreT + 2.5 - x * 4.5
                e.position = dB * t + V3(0, 0.015 + (1 - x) * 0.01, 0)
                if x < 0.02 || x > 0.97 { e.isEnabled = false } else if !e.isEnabled { e.isEnabled = true }
            }
            for i in yachts.indices {
                yachts[i].s += yachts[i].v * dt
                if yachts[i].s > 240 { yachts[i].s = -240 } else if yachts[i].s < -240 { yachts[i].s = 240 }
                // 물결: 위아래 0.12m, 옆 흔들림 0.04 rad (어나더 스페이스와 같음)
                let bob = sin(seaT * 0.8 + Float(i) * 1.7) * 0.12
                yachts[i].e.position = P(yachts[i].s, yachts[i].t, -0.05 + bob)
                let d = dA * (yachts[i].v > 0 ? 1 : -1)
                yachts[i].e.orientation = simd_quatf(angle: atan2(d.x, d.z), axis: V3(0, 1, 0)) * simd_quatf(angle: 0.04 * sin(seaT * 0.6 + Float(i)), axis: V3(0, 0, 1))
            }
            if let gf = gullFlock {
                gf.call = { n, p, g in sound(n, p, g) }
                gf.tick(dt)
                gf.call = nil
            }
        case .greenhouse: greenhouseTick(dt, now: now, sound: sound)
        default: break
        }
    }

    private func spawnCar() {
        let dir: Float = rng.chance(0.5) ? 1 : -1
        let lane = dir > 0 ? roadT.0 + 1.5 : roadT.1 - 1.5
        let e = car()
        let s0: Float = -dir * 140
        e.position = P(s0, lane, 0)
        let f = dA * dir
        e.orientation = simd_quatf(angle: atan2(-f.z, f.x), axis: V3(0, 1, 0))
        root.addChild(e)
        cars.append(Car(e: e, s: s0, dir: dir, lane: lane, v: rng.f(5.5...8.5), snd: nil))
        // 엔진·바퀴 소리 (차에 붙어 함께 지나감)
        if let r = WalkSound.engine() {
            let s = Entity()
            var sa = SpatialAudioComponent()
            sa.gain = -8
            sa.distanceAttenuation = .rolloff(factor: 0.6)
            s.components.set(sa)
            e.addChild(s)
            s.playAudio(r)
        }
    }

    /// 자동차 (앞 +x): 몸체·지붕·유리·바퀴
    private func car() -> Entity {
        let e = Entity()
        let palette: [SIMD3<Float>] = [V3(0.9, 0.9, 0.9), V3(0.12, 0.12, 0.14), V3(0.55, 0.57, 0.6), V3(0.6, 0.1, 0.1), V3(0.15, 0.25, 0.5), V3(0.85, 0.85, 0.8)]
        let col = palette[Int(rng.f(0...5.99))]
        var paint = PhysicallyBasedMaterial()
        paint.baseColor = .init(tint: WTex.color(col * light))
        paint.roughness = .init(floatLiteral: 0.3)
        paint.metallic = .init(floatLiteral: 0.4)
        paint.clearcoat = .init(scale: 1)
        let L = rng.f(3.9...4.6), Wd: Float = 1.75
        let body = ModelEntity(mesh: .generateBox(size: V3(L, 0.62, Wd), cornerRadius: 0.14), materials: [paint])
        body.position = V3(0, 0.6, 0)
        var glass = PhysicallyBasedMaterial()
        glass.baseColor = .init(tint: WTex.color(V3(0.08, 0.1, 0.12)))
        glass.roughness = .init(floatLiteral: 0.05)
        glass.metallic = .init(floatLiteral: 0.6)
        // 0.13.61: 지붕 칸을 상자 두 개(칠·유리)로 만들어 유리가 옆에만 보이고 앞·뒤 유리가 없었음 →
        // 아래가 넓고 위가 좁은 실제 차 지붕 칸: 앞 유리·뒤 유리는 비스듬히, 옆 창은 앞·가운데·뒤 기둥(칠)으로 나뉨, 창 아래 띠는 칠
        let y0: Float = 0.9, y1: Float = 1.36
        let xf0 = -0.1 + L * 0.27, xr0 = -0.1 - L * 0.28, xf1 = -0.25 + L * 0.16, xr1 = -0.25 - L * 0.17
        let wb = Wd * 0.46, wt = Wd * 0.39
        var cabP = WMesh(), cabG = WMesh()
        cabP.quad(V3(xf1, y1, -wt), V3(xf1, y1, wt), V3(xr1, y1, wt), V3(xr1, y1, -wt), normal: V3(0, 1, 0))                       // 지붕
        let fN = simd_normalize(V3(y1 - y0, xf0 - xf1, 0)), rN = simd_normalize(V3(-(y1 - y0), xr1 - xr0, 0))
        cabG.quad(V3(xf0, y0, -wb), V3(xf0, y0, wb), V3(xf1, y1, wt), V3(xf1, y1, -wt), normal: fN)                               // 앞 유리
        cabG.quad(V3(xr0, y0, -wb), V3(xr0, y0, wb), V3(xr1, y1, wt), V3(xr1, y1, -wt), normal: rN)                               // 뒤 유리
        for sd: Float in [1, -1] {
            let BF = V3(xf0, y0, wb * sd), BR = V3(xr0, y0, wb * sd), TF = V3(xf1, y1, wt * sd), TR = V3(xr1, y1, wt * sd)
            let nm = simd_normalize(V3(0, wb - wt, (y1 - y0) * sd))
            func pt(_ u: Float, _ v: Float) -> SIMD3<Float> { let b = BF + (BR - BF) * u, t = TF + (TR - TF) * u; return b + (t - b) * v }
            let belt: Float = 0.14
            cabP.quad(pt(0, 0), pt(1, 0), pt(1, belt), pt(0, belt), normal: nm)                                                  // 창 아래 띠
            let parts: [(Float, Float, Bool)] = [(0, 0.07, false), (0.07, 0.46, true), (0.46, 0.53, false), (0.53, 0.86, true), (0.86, 1, false)]
            for (u0, u1, isGlass) in parts {
                if isGlass { cabG.quad(pt(u0, belt), pt(u1, belt), pt(u1, 1), pt(u0, 1), normal: nm) }
                else { cabP.quad(pt(u0, belt), pt(u1, belt), pt(u1, 1), pt(u0, 1), normal: nm) }
            }
        }
        e.addChild(body)
        if let c = cabP.entity(paint, "carCab") { e.addChild(c) }
        if let g = cabG.entity(glass, "carGlass") { e.addChild(g) }
        let tire = WTex.plain(V3(0.05, 0.05, 0.05))
        for x in [L * 0.32, -L * 0.32] { for z in [Wd / 2 - 0.08, -Wd / 2 + 0.08] {
            let w = ModelEntity(mesh: .generateCylinder(height: 0.2, radius: 0.32), materials: [tire])
            w.orientation = simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0))
            w.position = V3(x, 0.32, z)
            e.addChild(w)
        } }
        // 불빛: 앞 흰빛·뒤 붉은빛
        let head = WTex.plain(night ? V3(1, 0.97, 0.85) : V3(0.85, 0.85, 0.8)), tail = WTex.plain(V3(0.7, 0.05, 0.05))
        for z in [Wd / 2 - 0.3, -Wd / 2 + 0.3] {
            let h = ModelEntity(mesh: .generateBox(size: V3(0.04, 0.12, 0.28), cornerRadius: 0.02), materials: [head]); h.position = V3(L / 2, 0.68, z)
            let t = ModelEntity(mesh: .generateBox(size: V3(0.04, 0.1, 0.3), cornerRadius: 0.02), materials: [tail]); t.position = V3(-L / 2, 0.72, z)
            e.addChild(h); e.addChild(t)
        }
        return e
    }
}

/// 직접 만드는 소리 (앱에 없는 것)
@MainActor
enum WalkSound {
    private static var eng: AudioFileResource?
    /// 지나가는 차: 낮은 엔진 웅웅 + 바퀴 쉬익 (8초, 되풀이)
    static func engine() -> AudioFileResource? {
        if let e = eng { return e }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("walk_engine_v1.wav")
        if !FileManager.default.fileExists(atPath: url.path) {
            let sr = 44100.0, dur = 8.0
            let n = Int(sr * dur)
            var pcm = [Int16](repeating: 0, count: n)
            var b = 0.0, lp = 0.0, hp = 0.0, prev = 0.0
            for i in 0..<n {
                let t = Double(i) / sr
                b = (b + Double.random(in: -1...1) * 0.02) * 0.997
                lp += 0.02 * (b - lp)
                let w = Double.random(in: -1...1)
                hp = 0.92 * (hp + w - prev); prev = w
                let rpm = 38 + 4 * sin(t * 0.9)
                let hum = sin(2 * .pi * rpm * t) * 0.35 + sin(2 * .pi * rpm * 2 * t) * 0.18 + sin(2 * .pi * rpm * 3.02 * t) * 0.08
                // 이음새가 매끄럽게: 앞뒤 0.2초를 겹쳐 페이드
                let edge = min(1, min(t / 0.2, (dur - t) / 0.2))
                let v = (hum * 0.5 + lp * 4 + hp * 0.05) * (0.6 + 0.4 * edge)
                pcm[i] = Int16(max(-1, min(1, v * 0.6)) * 32000)
            }
            var d = Data()
            func u32(_ x: UInt32) { var v = x.littleEndian; d.append(Data(bytes: &v, count: 4)) }
            func u16(_ x: UInt16) { var v = x.littleEndian; d.append(Data(bytes: &v, count: 2)) }
            d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 2)); d.append("WAVE".data(using: .ascii)!)
            d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(44100); u32(88200); u16(2); u16(16)
            d.append("data".data(using: .ascii)!); u32(UInt32(n * 2))
            pcm.withUnsafeBytes { d.append(contentsOf: $0) }
            try? d.write(to: url)
        }
        let cfg = AudioFileResource.Configuration(loadingStrategy: .preload, shouldLoop: true)
        eng = try? AudioFileResource.load(contentsOf: url, withName: nil, configuration: cfg)
        return eng
    }
}
