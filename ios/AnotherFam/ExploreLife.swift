import Foundation
import RealityKit
import UIKit
import simd

// MARK: - 고양이 탐험 속 생물 (0.13.40)
// 온실 정원에 사는 작은 사냥감: 낮엔 배추흰나비·호랑나비·주홍 나비(나는 것)와 메뚜기(바닥에서 뜀), 밤엔 나방(등불 곁)과 귀뚜라미(울음).
// 모두 저장 좌표에서 움직이고(맞춤 fit 을 따라 지금 방에 겹침), 자기 방(문 줄로 나눈 덩어리) 안에서만 — 벽을 지나지 않음.
// 고양이가 잡으면 게임에서 아이템을 먹은 것처럼 반짝 튀어 오르며 사라지고(별·고리·띠링), 시야 밖에서 다시 나타남.
// 손가락으로 가리키기: 검지만 펴고(가운데·약지·새끼는 접음) 0.35초 — 눈→손끝 줄 또는 손가락 방향에서 12° 안의 가장 가까운 것

@MainActor
final class ExploreLife {
    enum Kind: Int { case white, swallowtail, orange, moth, hopper, cricket
        var flies: Bool { rawValue <= 3 }
        var name: String { ["배추흰나비", "호랑나비", "주홍나비", "나방", "메뚜기", "귀뚜라미"][rawValue] }
    }
    enum State { case fly, rest, hop, caught }
    @MainActor final class Prey {
        let id: Int
        let kind: Kind
        let e = Entity()
        var wings: [Entity] = []
        var antennae: [Entity] = []
        var p: SIMD3<Float>
        var v = SIMD3<Float>(0, 0, 0)
        var yaw: Float = 0
        var region: Int
        var state: State
        var goal: SIMD3<Float>
        var t: Float = 0
        var until: Double = 0
        var flap: Float = 0
        var glide: Float = 0
        var hop: (from: SIMD3<Float>, to: SIMD3<Float>, t: Float, dur: Float, h: Float)?
        var heading = SIMD2<Float>(1, 0)
        var lean: Float = 0
        var chirpAt: Double = 0
        var song = 0
        /// 내려앉으려는 꽃 자리
        var landAt: SIMD3<Float>?
        init(id: Int, kind: Kind, p: SIMD3<Float>, region: Int) {
            self.id = id; self.kind = kind; self.p = p; self.region = region
            state = kind.flies ? .fly : .rest
            goal = p
        }
    }
    struct FX { let root: Entity; let stars: [(e: ModelEntity, d: SIMD3<Float>, spin: Float)]; let ring: ModelEntity; let prey: Entity; let p: SIMD3<Float>; var t: Float }

    let root = Entity()
    unowned let env: WalkEnv
    private(set) var prey: [Prey] = []
    private var fxs: [FX] = []
    private var nextId = 0
    private var respawnAt: [(Kind, Double)] = []
    private var rng = SystemRandomNumberGenerator()
    let night: Bool
    /// 가리킨 사냥감 (id, 가리킨 때)
    private(set) var pointed: (id: Int, at: Double)?
    private var pointCand: (id: Int, since: Double)?
    /// 오늘 잡은 수 (이번 탐험)
    private(set) var caught = 0
    private var head = SIMD3<Float>(0, 1.6, 0), look = SIMD3<Float>(0, 0, -1)
    private var lastCat: SIMD3<Float>?

    init(env: WalkEnv) {
        self.env = env
        night = env.night
        root.name = "exploreLife"
        env.root.addChild(root)
        // 수: 집 안 넓이에 맞춰 — 0.13.46: 20m² 마다 다섯(많아야 아홉)은 넓은 집에 한두 마리꼴이라 '할 게 없었음' → 20m² 마다 열둘, 10~22
        let area = Float(env.gh.inside.filter { $0 == 1 }.count) * env.map.res * env.map.res
        let n = max(10, min(22, Int(area / 20 * 12)))
        for i in 0..<n {
            let k: Kind
            if night { k = i % 5 < 2 ? .moth : .cricket }
            else if env.time == .dawn || env.time == .dusk { k = [.white, .hopper, .moth, .orange, .cricket][i % 5] }
            else { k = [.white, .hopper, .swallowtail, .white, .orange, .hopper][i % 6] }
            spawn(k, hidden: false)
        }
    }

    // MARK: 생김
    private func spawn(_ k: Kind, hidden: Bool) {
        // 자리: 날벌레는 집 안(가구 위 포함) 0.4~1.8m, 바닥 벌레는 걸을 수 있는 바닥. 다시 나타날 땐 내 시야 밖에서
        let m = env.map
        let fy = m.floorY
        for tries in 0..<120 {
            let i = Int.random(in: 0..<m.W, using: &rng), j = Int.random(in: 0..<m.H, using: &rng)
            let c = j * m.W + i
            guard env.gh.inside.count > c, env.gh.inside[c] != 0 else { continue }
            if !k.flies && env.gh.inside[c] != 1 { continue }
            let p2 = env.ghCellCenter(c)
            let fh = furnTop(p2)
            var y: Float = k.flies ? Float.random(in: 0.4...1.8, using: &rng) : 0.004
            if k.flies { y = max(y, fh + 0.25) }
            if k.flies && y > env.gh.roofH - 0.4 { continue }
            let p = SIMD3<Float>(m.flat(p2).x, fy + y, m.flat(p2).y)
            if hidden && seen(p) { continue }
            let r = env.ghRegion(p2)
            guard r >= 0 else { continue }
            if !k.flies && !groundOK(p2, region: r) { continue }           // 바닥 벌레는 가구 기둥 밖 바닥에만 (0.13.64)
            // 0.13.44: 다시 나타날 땐 대개 고양이 둘레(1.5~5m, 같은 방)에 — 집 저편에만 나타나 고양이가 할 일이 없었음
            if hidden, let c = lastCat, tries < 60 {
                let d = simd_distance(SIMD2<Float>(p.x, p.z), SIMD2<Float>(c.x, c.z))
                if d < 1.5 || d > 5 || env.ghRegion(m.plane(SIMD2<Float>(c.x, c.z))) != r { continue }
            }
            let pr = Prey(id: nextId, kind: k, p: p, region: r)
            nextId += 1
            build(pr)
            pr.yaw = Float.random(in: 0...6.28, using: &rng)
            pr.heading = SIMD2<Float>(cos(pr.yaw), sin(pr.yaw))
            pr.goal = p
            pr.until = CACurrentMediaTime() + Double.random(in: 2...8, using: &rng)
            pr.chirpAt = CACurrentMediaTime() + Double.random(in: 2...12, using: &rng)
            place(pr)
            root.addChild(pr.e)
            prey.append(pr)
            return
        }
    }

    /// 내가 보는 곳 (앞 53°·4.2m 안) — 나타나기는 늘 시야 밖에서
    private func seen(_ p: SIMD3<Float>) -> Bool {
        let d = p - head
        let l = simd_length(d)
        return l < 4.2 && simd_dot(d / max(l, 1e-4), look) > 0.6
    }

    /// 바닥 벌레가 디딜 수 있는 곳 (평면 좌표, 0.13.64): 집 안 걸을 수 있는 칸 + 몸 둘레 6cm 안에 가구 기둥이 없음.
    /// 온실 칸 표(ghWalk)는 방 안 가구 칸도 '걸을 수 있음'으로 둬서, 벽 곁 벌레가 가구 기둥 속으로 뛰어들어 갔고 고양이는 그 앞에서 못 다가가 멈춰 있었음
    private func groundOK(_ q: SIMD2<Float>, region: Int) -> Bool {
        guard env.ghWalk(q), env.ghRegion(q) == region else { return false }
        for o in [SIMD2<Float>(0, 0), SIMD2<Float>(0.06, 0), SIMD2<Float>(-0.06, 0), SIMD2<Float>(0, 0.06), SIMD2<Float>(0, -0.06)] {
            if furnTop(q + o) >= 0.04 || !env.ghWalk(q + o) { return false }
        }
        return true
    }
    private func furnTop(_ p2: SIMD2<Float>) -> Float {
        let fc = env.map.furnCell
        return env.gh.furn[SIMD2<Int32>(Int32((p2.x / fc).rounded(.down)), Int32((p2.y / fc).rounded(.down)))] ?? 0
    }

    /// 몸 만들기 (앞 +z, 위 +y)
    private func build(_ pr: Prey) {
        let L = env.light
        func mat(_ c: SIMD3<Float>) -> UnlitMaterial { WTex.plain(safeK(c)) }
        switch pr.kind {
        case .white, .swallowtail, .orange, .moth:
            let span: Float = [0.052, 0.082, 0.062, 0.042][pr.kind.rawValue]
            let bodyL: Float = span * 0.42
            var body = WMesh()
            body.blob(SIMD3<Float>(0, 0, -bodyL * 0.1), SIMD3<Float>(bodyL * 0.11, bodyL * 0.11, bodyL * 0.5), seg: 8, rings: 5, wob: 0, tile: 0.02)
            body.blob(SIMD3<Float>(0, 0, bodyL * 0.45), SIMD3<Float>(bodyL * 0.12, bodyL * 0.12, bodyL * 0.12), seg: 8, rings: 5, wob: 0, tile: 0.02)
            let bc: SIMD3<Float> = pr.kind == .white ? SIMD3<Float>(0.22, 0.22, 0.2) : (pr.kind == .moth ? SIMD3<Float>(0.42, 0.36, 0.3) : SIMD3<Float>(0.12, 0.1, 0.08))
            if let b = body.entity(mat(bc), "preyBody") { pr.e.addChild(b) }
            // 더듬이: 끝이 곤봉 모양 (나방은 굵고 짧은 깃털)
            for sx: Float in [-1, 1] {
                var a = WMesh()
                let base = SIMD3<Float>(sx * bodyL * 0.05, bodyL * 0.08, bodyL * 0.55)
                let tip = base + SIMD3<Float>(sx * bodyL * 0.35, bodyL * 0.45, bodyL * (pr.kind == .moth ? 0.35 : 0.6))
                a.tube(base, tip, r: pr.kind == .moth ? 0.0008 : 0.0004, seg: 4)
                if pr.kind != .moth { a.blob(tip, SIMD3<Float>(0.0012, 0.0012, 0.002), seg: 6, rings: 4, wob: 0, tile: 0.01) }
                if let e = a.entity(mat(bc * 0.8), "preyAnt") { pr.e.addChild(e); pr.antennae.append(e) }
            }
            // 날개 (오른쪽 +x, 왼쪽 −x — 몸 축(z)을 축으로 접고 폄). 무늬는 그림으로 (PreyArt)
            let tex = PreyArt.wing(pr.kind)
            for sx: Float in [1, -1] {
                var w = WMesh()
                let hw = span / 2, z0 = -span * 0.42, z1 = span * 0.36
                let u0: Float = 0, u1: Float = 1
                let a = SIMD3<Float>(0, 0, z1), b = SIMD3<Float>(sx * hw, 0, z1), c = SIMD3<Float>(sx * hw, 0, z0), d = SIMD3<Float>(0, 0, z0)
                // 윗면·아랫면 (두 면) — 그림 위 줄(v=1) = 날개 앞쪽
                w.quad(a, b, c, d, normal: SIMD3<Float>(0, 1, 0), uv: (SIMD2<Float>(u0, 1), SIMD2<Float>(u1, 1), SIMD2<Float>(u1, 0), SIMD2<Float>(u0, 0)))
                w.quad(d, c, b, a, normal: SIMD3<Float>(0, -1, 0), uv: (SIMD2<Float>(u0, 0), SIMD2<Float>(u1, 0), SIMD2<Float>(u1, 1), SIMD2<Float>(u0, 1)))
                var m = UnlitMaterial(color: WTex.color(safeK(SIMD3<Float>(1, 1, 1))))
                if let t = tex {
                    var tp = MaterialParameters.Texture(t); tp.sampler = WTex.clamp
                    m.color = .init(tint: WTex.color(safeK(SIMD3<Float>(1, 1, 1))), texture: tp)
                    m.blending = .transparent(opacity: .init(scale: 1, texture: tp))
                    m.opacityThreshold = 0.5
                }
                if let we = w.entity(m, "preyWing") {
                    let hinge = Entity()
                    hinge.addChild(we)
                    pr.e.addChild(hinge)
                    pr.wings.append(hinge)
                }
            }
            _ = L
        case .hopper, .cricket:
            let hop = pr.kind == .hopper
            let len: Float = hop ? 0.042 : 0.03
            let c1: SIMD3<Float> = hop ? SIMD3<Float>(0.42, 0.62, 0.2) : SIMD3<Float>(0.2, 0.15, 0.1)
            let c2: SIMD3<Float> = hop ? SIMD3<Float>(0.3, 0.48, 0.15) : SIMD3<Float>(0.1, 0.08, 0.06)
            var body = WMesh(), wing = WMesh(), legs = WMesh(), eye = WMesh()
            let y0: Float = len * 0.2
            body.blob(SIMD3<Float>(0, y0, -len * 0.1), SIMD3<Float>(len * 0.13, len * 0.14, len * 0.42), seg: 10, rings: 6, wob: 0.03, tile: 0.02)
            body.blob(SIMD3<Float>(0, y0 + len * 0.04, len * 0.36), SIMD3<Float>(len * 0.12, len * 0.15, len * 0.14), seg: 10, rings: 6, wob: 0, tile: 0.02)
            wing.blob(SIMD3<Float>(0, y0 + len * 0.1, -len * 0.12), SIMD3<Float>(len * 0.11, len * 0.05, len * 0.42), part: 1, seg: 10, rings: 6, wob: 0, tile: 0.02)
            for sx: Float in [-1, 1] {
                eye.blob(SIMD3<Float>(sx * len * 0.1, y0 + len * 0.1, len * 0.42), SIMD3<Float>(len * 0.04, len * 0.05, len * 0.04), seg: 6, rings: 4, wob: 0, tile: 0.01)
                // 큰 뒷다리: 넓적다리는 몸 옆에서 뒤로 비스듬히 올라가고, 정강이는 무릎에서 앞쪽 아래로 접혀 땅에 닿음
                let hip = SIMD3<Float>(sx * len * 0.12, y0, len * 0.02)
                let knee = SIMD3<Float>(sx * len * 0.2, y0 + len * 0.26, -len * 0.42)
                let foot = SIMD3<Float>(sx * len * 0.22, 0.001, -len * 0.18)
                legs.tube(hip, knee, r: len * 0.035, seg: 5)
                legs.tube(knee, foot, r: len * 0.015, seg: 4)
                for (zz, out) in [(Float(0.22), Float(0.25)), (Float(0.34), Float(0.22))] {
                    let a = SIMD3<Float>(sx * len * 0.1, y0, len * zz)
                    let k = a + SIMD3<Float>(sx * len * out, len * 0.05, len * 0.04)
                    legs.tube(a, k, r: len * 0.012, seg: 4)
                    legs.tube(k, SIMD3<Float>(k.x + sx * len * 0.05, 0.001, k.z + len * 0.05), r: len * 0.01, seg: 4)
                }
            }
            if let e = body.entity(mat(c1), "preyBody") { pr.e.addChild(e) }
            if let e = wing.entity(mat(c2), "preyBody") { pr.e.addChild(e) }
            if let e = legs.entity(mat(c1 * 0.9), "preyBody") { pr.e.addChild(e) }
            if let e = eye.entity(mat(SIMD3<Float>(0.08, 0.07, 0.05)), "preyBody") { pr.e.addChild(e) }
            for sx: Float in [-1, 1] {
                var a = WMesh()
                let base = SIMD3<Float>(sx * len * 0.05, y0 + len * 0.15, len * 0.48)
                let tip = base + SIMD3<Float>(sx * len * 0.25, len * (hop ? 0.35 : 0.2), len * (hop ? 0.6 : 1.3))
                a.tube(base, tip, r: 0.0003, seg: 3)
                if let e = a.entity(mat(c2), "preyAnt") { pr.e.addChild(e); pr.antennae.append(e) }
            }
            if !hop {
                // 귀뚜라미 꼬리털 둘
                var a = WMesh()
                for sx: Float in [-1, 1] { a.tube(SIMD3<Float>(sx * len * 0.03, y0, -len * 0.5), SIMD3<Float>(sx * len * 0.12, y0 + len * 0.05, -len * 0.85), r: 0.0004, seg: 3) }
                if let e = a.entity(mat(c2), "preyAnt") { pr.e.addChild(e) }
            }
        }
    }
    /// 밤에도 알아볼 수 있게 (방 안 것: 가장 밝은 색 0.3 밑으로 안 내림 — Worlds.safe)
    private func safeK(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let v = env.light * c, m = max(v.x, max(v.y, v.z)), m0 = max(c.x, max(c.y, c.z)) * 0.42
        return m < m0 && m > 1e-4 ? v * (m0 / m) : v
    }

    private func place(_ pr: Prey) {
        pr.e.position = pr.p
        let fly = pr.state == .fly
        let pitch: Float = fly ? max(-0.5, min(0.5, -pr.v.y * 0.8)) : 0
        pr.e.orientation = simd_quatf(angle: pr.yaw, axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0)) * simd_quatf(angle: pr.lean, axis: SIMD3<Float>(0, 0, 1))
    }

    // MARK: 매 화면
    /// cat: 탐험하는 고양이 (저장 좌표 자리, 살금살금 노리는 중인지, 빠르기)
    func tick(_ dt: Float, now: Double, head h: SIMD3<Float>, look l: SIMD3<Float>, cat: (p: SIMD3<Float>, stalking: Bool, speed: Float)?, sound: (String, SIMD3<Float>, Double) -> Void) {
        head = h; look = l
        lastCat = cat?.p
        for pr in prey where pr.state != .caught {
            pr.t += dt
            // 고양이가 가까우면 놀람 (살금살금이면 덜)
            if let c = cat {
                let d = simd_distance(SIMD2<Float>(c.p.x, c.p.z), SIMD2<Float>(pr.p.x, pr.p.z))
                let near: Float = c.stalking ? 0.28 : (c.speed > 0.6 ? 0.7 : 0.45)
                if d < near && pr.p.y - env.map.floorY < 0.6 {
                    let chance = (c.stalking ? 0.25 : 1.2) * dt          // 0.13.60: 0.6·2.2 → 덜 예민하게 (거의 늘 먼저 달아났음)
                    if Float.random(in: 0...1, using: &rng) < chance { startle(pr, from: c.p) }
                }
            }
            switch pr.kind {
            case .white, .swallowtail, .orange, .moth: flyer(pr, dt, now)
            case .hopper, .cricket: crawler(pr, dt, now, sound: sound, catNear: cat.map { simd_distance($0.p, pr.p) < 1.0 } ?? false)
            }
            place(pr)
        }
        // 다시 나타남
        respawnAt.removeAll { r in
            if now > r.1 { spawn(r.0, hidden: true); return true }
            return false
        }
        // 잡힌 효과
        for i in fxs.indices.reversed() {
            fxs[i].t += dt
            let f = fxs[i], t = f.t
            // 사냥감: 0.08초 동안 1.5배로 부풀었다가 0.2초에 걸쳐 작아지며 위로 떠오름
            let k: Float = t < 0.08 ? 1 + 0.5 * t / 0.08 : max(0.001, 1.5 * (1 - (t - 0.08) / 0.2))
            f.prey.scale = SIMD3<Float>(repeating: k)
            f.prey.position = f.p + SIMD3<Float>(0, min(0.06, t * 0.25), 0)
            if t > 0.3 { f.prey.isEnabled = false }
            // 고리: 0.5초에 걸쳐 4cm → 28cm, 흐려짐 · 별: 바깥·위로 퍼지며 돌고 0.75초에 사라짐 — 늘 나를 봄
            let toMe = simd_normalize(head - f.p + SIMD3<Float>(0, 1e-4, 0))
            let face = simd_quatf(from: SIMD3<Float>(0, 0, 1), to: toMe)
            let ru = min(1, t / 0.5)
            f.ring.scale = SIMD3<Float>(repeating: 0.04 + 0.24 * (1 - (1 - ru) * (1 - ru)))
            f.ring.orientation = face
            f.ring.components.set(OpacityComponent(opacity: max(0, 1 - ru)))
            for s in f.stars {
                let su = min(1, t / 0.75)
                s.e.position = f.p + s.d * (0.22 * (1 - (1 - su) * (1 - su))) + SIMD3<Float>(0, 0.08 * su, 0)
                s.e.orientation = face * simd_quatf(angle: s.spin * t, axis: SIMD3<Float>(0, 0, 1))
                s.e.scale = SIMD3<Float>(repeating: max(0.001, su < 0.2 ? su / 0.2 : 1 - (su - 0.2) / 0.8))
            }
            if t > 0.8 { f.root.removeFromParent(); fxs.remove(at: i) }
        }
    }

    /// 나는 것: 목표 자리를 향해 흔들리며 날고(배추흰나비는 팔랑팔랑, 호랑나비는 날갯짓 사이 미끄러짐, 나방은 빠르고 어지럽게),
    /// 가끔 꽃 자리에 내려앉아 날개를 접고 쉼(가끔 천천히 폄). 밤 나방은 등불 둘레를 돎
    private func flyer(_ pr: Prey, _ dt: Float, _ now: Double) {
        let m = env.map
        let fy = m.floorY
        let speed: Float = [0.75, 0.95, 0.8, 1.15][pr.kind.rawValue]
        let freq: Float = [10, 6.5, 8, 14][pr.kind.rawValue]
        switch pr.state {
        case .rest:
            // 쉬기: 날개를 위로 모아 접음, 4~9초마다 천천히 폈다 접음
            let open: Float = (sin(pr.t * 0.9) > 0.75 && pr.kind != .moth) ? 0.25 : (pr.kind == .moth ? -0.1 : 1.45)
            pr.flap += (open - pr.flap) * min(1, dt * 3)
            setWings(pr, pr.flap)
            if now > pr.until { takeOff(pr) }
        default:
            // 날기
            let toG = pr.goal - pr.p
            let dg = simd_length(toG)
            if dg < 0.12 || pr.t > 9 {
                if let la = pr.landAt, simd_distance(pr.goal, la) < 1e-4 {
                    pr.state = .rest; pr.t = 0; pr.v = .zero
                    pr.until = now + Double.random(in: 4...14, using: &rng)
                    pr.landAt = nil
                    return
                }
                newGoal(pr, now)
            }
            // 흔들리는 방향 (몇 초마다 바뀌는 바람 같은 흔들림)
            let wob = SIMD3<Float>(sin(pr.t * 2.3 + Float(pr.id)) * 0.5, sin(pr.t * 3.1 + Float(pr.id) * 1.7) * 0.35, cos(pr.t * 1.9 + Float(pr.id) * 0.7) * 0.5)
            let erratic: Float = pr.kind == .moth ? 1.4 : (pr.kind == .white ? 1.0 : 0.6)
            var want = (dg > 1e-3 ? toG / dg : SIMD3<Float>(0, 0, 0)) * speed + wob * speed * erratic
            if pr.landAt != nil && dg < 0.4 { want = toG / max(dg, 1e-3) * min(speed, dg * 2) }
            pr.v += (want - pr.v) * min(1, dt * 2.5)
            var np = pr.p + pr.v * dt
            // 방 안·지붕 밑·가구 위에서만 (벽·가구를 지나지 않음)
            let q2 = m.plane(SIMD2<Float>(np.x, np.z))
            let ft = furnTop(q2)
            // 가구 옆면도 벽처럼: 가구 윗면보다 낮게 그 칸으로 들어가면 튕기고 위로 (순간이동처럼 솟지 않게)
            // 0.13.60: 몸 가운데 한 점만 보던 것을 날개 끝(앞·옆 8cm)까지 — 가운데만 비켜 가면 날개·몸 반이 기둥·가구·벽을 뚫고 지나갔음.
            // 가구 윗면 위로는 10cm 넉넉히
            func clear(_ p: SIMD3<Float>) -> Bool {
                let c2 = m.plane(SIMD2<Float>(p.x, p.z))
                guard env.ghInside(c2), env.ghRegion(c2) == pr.region, p.y >= fy + furnTop(c2) + 0.1 else { return false }
                for o in [SIMD2<Float>(0.08, 0), SIMD2<Float>(-0.08, 0), SIMD2<Float>(0, 0.08), SIMD2<Float>(0, -0.08)] {
                    let qq = c2 + o
                    if !env.ghInside(qq) || env.ghRegion(qq) != pr.region || p.y < fy + furnTop(qq) + 0.06 { return false }
                }
                return true
            }
            _ = ft
            // 몸·날개 끝 다섯 점 중 벽·가구 밖인 점 수 (몸 가운데가 벽·가구 속이면 0)
            func room(_ p: SIMD3<Float>) -> Int {
                let c2 = m.plane(SIMD2<Float>(p.x, p.z))
                guard env.ghInside(c2), env.ghRegion(c2) == pr.region, p.y >= fy + furnTop(c2) + 0.02 else { return 0 }
                var n = 1
                for o in [SIMD2<Float>(0.08, 0), SIMD2<Float>(-0.08, 0), SIMD2<Float>(0, 0.08), SIMD2<Float>(0, -0.08)] {
                    let qq = c2 + o
                    if env.ghInside(qq) && env.ghRegion(qq) == pr.region && p.y >= fy + furnTop(qq) + 0.06 { n += 1 }
                }
                return n
            }
            // 0.13.61: 지금 자리부터 벽·가구 곁(여유 안)이면 그 자리에 붙들지 않고 그대로 날아 나오게 — 0.13.60 에 날개 끝 여유를 넣자
            // 벽 곁 꽃·내려앉은 자리에서 날아오른 나비가 '갈 수 없는 곳'으로만 판정돼 벽에 반쯤 묻힌 채 멈춰 있었음.
            // 0.13.80: 단, 빠져나오는 쪽으로만 — 전엔 '지금 자리가 여유 안이면 어디로든'이라 벽 곁에서 벽 속으로 더 날아 들어가 사라졌음
            let r0 = clear(pr.p) ? 5 : room(pr.p)
            let ok = clear(np) || (r0 < 5 && (room(np) >= max(1, r0) || (r0 == 0 && simd_distance(np, pr.goal) < simd_distance(pr.p, pr.goal))))
            if !ok {
                pr.v = SIMD3<Float>(-pr.v.x * 0.6, abs(pr.v.y) + 0.2, -pr.v.z * 0.6)
                np = pr.p
                newGoal(pr, now)
            }
            np.y = max(fy + 0.12, min(fy + env.gh.roofH - 0.3, np.y))
            pr.p = np
            if simd_length(SIMD2<Float>(pr.v.x, pr.v.z)) > 0.05 {
                let yw = atan2(pr.v.x, pr.v.z)
                var d = yw - pr.yaw
                while d > .pi { d -= 2 * .pi }
                while d < -.pi { d += 2 * .pi }
                pr.yaw += d * min(1, dt * 6)
            }
            // 날갯짓 (호랑나비는 미끄러지듯 쉬는 틈)
            if pr.kind == .swallowtail {
                pr.glide -= dt
                if pr.glide < -1.2 { pr.glide = Float.random(in: 0.4...0.9, using: &rng) }
            }
            if pr.glide > 0 { pr.flap += (0.35 - pr.flap) * min(1, dt * 8) }
            else { pr.flap = 0.55 + 0.75 * sin(pr.t * freq * 2 * .pi) }
            setWings(pr, pr.flap)
        }
    }
    private func setWings(_ pr: Prey, _ a: Float) {
        guard pr.wings.count == 2 else { return }
        pr.wings[0].orientation = simd_quatf(angle: a, axis: SIMD3<Float>(0, 0, 1))
        pr.wings[1].orientation = simd_quatf(angle: -a, axis: SIMD3<Float>(0, 0, 1))
    }
    private func takeOff(_ pr: Prey) {
        pr.state = .fly; pr.t = 0
        pr.v = SIMD3<Float>(0, 0.4, 0)
        pr.goal = pr.p + SIMD3<Float>(Float.random(in: -0.6...0.6, using: &rng), Float.random(in: 0.3...0.7, using: &rng), Float.random(in: -0.6...0.6, using: &rng))
    }
    private func newGoal(_ pr: Prey, _ now: Double) {
        pr.t = 0
        let m = env.map
        // 밤 나방: 등불 둘레
        if pr.kind == .moth, night, let l = env.gh.lamps.filter({ env.ghRegion(m.plane(SIMD2<Float>($0.x, $0.z))) == pr.region }).randomElement() {
            pr.goal = l + SIMD3<Float>(Float.random(in: -0.3...0.3, using: &rng), Float.random(in: -0.35...0.1, using: &rng), Float.random(in: -0.3...0.3, using: &rng))
            return
        }
        // 낮 나비: 셋에 하나는 꽃 자리에 내려앉으러
        if pr.kind != .moth, Float.random(in: 0...1, using: &rng) < 0.33,
           let f = env.gh.flowers.filter({ env.ghRegion(m.plane(SIMD2<Float>($0.x, $0.z))) == pr.region && simd_distance($0, pr.p) < 4 }).randomElement() {
            pr.goal = f; pr.landAt = f
            return
        }
        for _ in 0..<20 {
            let a = Float.random(in: 0...6.28, using: &rng), r = Float.random(in: 0.5...2.2, using: &rng)
            let q = m.plane(SIMD2<Float>(pr.p.x, pr.p.z)) + SIMD2<Float>(cos(a), sin(a)) * r
            guard env.ghInside(q), env.ghRegion(q) == pr.region else { continue }
            let w = m.flat(q)
            let lowBias: Float = Float.random(in: 0...1, using: &rng) < 0.45 ? Float.random(in: 0.25...0.7, using: &rng) : Float.random(in: 0.7...1.9, using: &rng)
            pr.goal = SIMD3<Float>(w.x, m.floorY + max(lowBias, furnTop(q) + 0.2), w.y)
            pr.landAt = nil
            return
        }
    }

    /// 바닥 벌레: 대부분 가만히(더듬이 까딱), 가끔 조금 기어가고, 놀라거나 몇 초마다 포물선으로 톡 뜀. 귀뚜라미는 밤에 울음(고양이가 1m 안이면 멈춤)
    private func crawler(_ pr: Prey, _ dt: Float, _ now: Double, sound: (String, SIMD3<Float>, Double) -> Void, catNear: Bool) {
        let m = env.map
        for (i, a) in pr.antennae.enumerated() {
            a.orientation = simd_quatf(angle: 0.12 * sin(pr.t * 3 + Float(i) * 1.3), axis: SIMD3<Float>(0, 1, 0))
        }
        if var h = pr.hop {
            h.t += dt
            let u = min(1, h.t / h.dur)
            pr.p = h.from + (h.to - h.from) * u + SIMD3<Float>(0, h.h * 4 * u * (1 - u), 0)
            pr.hop = u >= 1 ? nil : h
            if u >= 1 { pr.state = .rest; pr.until = now + Double.random(in: 3...12, using: &rng) }
            return
        }
        if now > pr.until {
            if Float.random(in: 0...1, using: &rng) < 0.55 { jump(pr, away: nil) }
            else {
                // 조금 기어감 (3~6cm)
                pr.yaw += Float.random(in: -0.8...0.8, using: &rng)
                let to = pr.p + SIMD3<Float>(sin(pr.yaw), 0, cos(pr.yaw)) * Float.random(in: 0.03...0.06, using: &rng)
                if groundOK(m.plane(SIMD2<Float>(to.x, to.z)), region: pr.region) {
                    pr.hop = (pr.p, to, 0, 0.6, 0.0)
                }
                pr.until = now + Double.random(in: 2...8, using: &rng)
            }
        }
        // 귀뚜라미 울음: 밤, 15초 남짓 울고 20~40초 쉼
        if pr.kind == .cricket && night && !catNear && now > pr.chirpAt {
            if pr.song > 0 {
                sound("ex_cricket", pr.p + SIMD3<Float>(0, 0.02, 0), -20)
                pr.song -= 1
                pr.chirpAt = now + Double.random(in: 1.4...2.2, using: &rng)
            } else {
                pr.song = Int.random(in: 6...10, using: &rng)
                pr.chirpAt = now + Double.random(in: 20...40, using: &rng)
            }
        }
    }
    private func jump(_ pr: Prey, away from: SIMD3<Float>?) {
        let m = env.map
        for _ in 0..<12 {
            var a = Float.random(in: 0...6.28, using: &rng)
            if let f = from { let d = pr.p - f; a = atan2(d.x, d.z) + Float.random(in: -0.8...0.8, using: &rng) }
            let r = Float.random(in: pr.kind == .hopper ? 0.35...0.9 : 0.25...0.6, using: &rng)
            let to = pr.p + SIMD3<Float>(sin(a), 0, cos(a)) * r
            let q = m.plane(SIMD2<Float>(to.x, to.z))
            // 뛰는 길 가운데도 방 안 (벽 너머로 넘지 않게)
            let mid = m.plane(SIMD2<Float>((to.x + pr.p.x) / 2, (to.z + pr.p.z) / 2))
            guard groundOK(q, region: pr.region), env.ghInside(mid) else { continue }
            // 뛰는 길 위에 높은 가구가 없게 (뛰는 높이보다 높은 기둥은 넘지 못함)
            var over = false
            for f in [Float(0.25), 0.5, 0.75] {
                let w = m.plane(SIMD2<Float>(pr.p.x + (to.x - pr.p.x) * f, pr.p.z + (to.z - pr.p.z) * f))
                if furnTop(w) > 0.12 { over = true; break }
            }
            if over { continue }
            pr.yaw = a
            pr.state = .hop
            pr.hop = (pr.p, SIMD3<Float>(to.x, m.floorY + 0.004, to.z), 0, Float.random(in: 0.32...0.48, using: &rng), Float.random(in: 0.1...0.28, using: &rng))
            return
        }
        pr.until = CACurrentMediaTime() + 2
    }

    /// 고양이가 다가와 놀람: 앉은 나비는 날아오르고 낮게 나는 것은 위로, 바닥 벌레는 반대쪽으로 뜀
    private func startle(_ pr: Prey, from c: SIMD3<Float>) {
        switch pr.state {
        case .rest where pr.kind.flies: takeOff(pr); pr.goal.y = max(pr.goal.y, env.map.floorY + 1.0)
        case .fly: pr.goal = pr.p + simd_normalize(SIMD3<Float>(pr.p.x - c.x, 0, pr.p.z - c.z) + SIMD3<Float>(1e-4, 0, 0)) * 0.6 + SIMD3<Float>(0, 0.6, 0); pr.landAt = nil; pr.t = 0
        case .rest: jump(pr, away: c)
        default: break
        }
        pr.until = CACurrentMediaTime() + 1.5
    }

    // MARK: 고양이가 쓰는 것 (지금 좌표는 부르는 쪽이 fit 으로 바꿈)
    func alive(_ id: Int) -> Prey? { prey.first { $0.id == id && $0.state != .caught } }
    /// 앞발이 닿아 잡을 수 있으면 잡힘 (나는 것은 쉬는 중·낮게 나는 중일 때 더 잘 잡힘). 반환: 잡았는지
    func strike(_ id: Int, paw: SIMD3<Float>, reach: Float, skill: Float, sound: (String, SIMD3<Float>, Double) -> Void) -> Bool {
        guard let pr = alive(id) else { return false }
        let d = simd_distance(paw, pr.p)
        guard d < reach else { startle(pr, from: paw); return false }
        var p: Float = 0.42 + 0.25 * skill
        if pr.state == .rest { p += 0.15 }
        if pr.state == .hop { p -= 0.2 }
        if pr.kind == .moth { p -= 0.08 }
        guard Float.random(in: 0...1, using: &rng) < p else { startle(pr, from: paw); return false }
        catchFX(pr, sound: sound)
        return true
    }

    private func catchFX(_ pr: Prey, sound: (String, SIMD3<Float>, Double) -> Void) {
        pr.state = .caught
        caught += 1
        sound("ex_catch", pr.p, -6)
        let r = Entity()
        root.addChild(r)
        // 금빛 고리
        var rm = WMesh()
        for k in 0..<40 {
            let a0 = 2 * Float.pi * Float(k) / 40, a1 = 2 * Float.pi * Float(k + 1) / 40
            let d0 = SIMD3<Float>(cos(a0), sin(a0), 0), d1 = SIMD3<Float>(cos(a1), sin(a1), 0)
            rm.quad(d0 * 0.86, d1 * 0.86, d1, d0, normal: SIMD3<Float>(0, 0, 1))
        }
        var gm = UnlitMaterial(color: UIColor(red: 1, green: 0.86, blue: 0.4, alpha: 1))
        gm.blending = .transparent(opacity: .init(floatLiteral: 1))
        gm.writesDepth = false
        let ring = rm.entity(gm, "fxRing") ?? ModelEntity()
        ring.position = pr.p
        r.addChild(ring)
        // 네 끝 별 여덟
        var sm = WMesh()
        let pts: [SIMD3<Float>] = (0..<8).map { k in
            let a = Float(k) * .pi / 4
            let rr: Float = k % 2 == 0 ? 1 : 0.32
            return SIMD3<Float>(cos(a) * rr, sin(a) * rr, 0)
        }
        for k in 0..<8 { sm.tri(.zero, pts[k], pts[(k + 1) % 8], normal: SIMD3<Float>(0, 0, 1), uv: (SIMD2<Float>(0.5, 0.5), SIMD2<Float>(0, 0), SIMD2<Float>(1, 0))) }
        var stars: [(e: ModelEntity, d: SIMD3<Float>, spin: Float)] = []
        let cols: [UIColor] = [UIColor(red: 1, green: 0.95, blue: 0.6, alpha: 1), UIColor(red: 1, green: 0.8, blue: 0.35, alpha: 1), .white]
        for k in 0..<8 {
            let a = Float(k) * .pi / 4 + Float.random(in: -0.2...0.2, using: &rng)
            let d = simd_normalize(SIMD3<Float>(cos(a), 0.6 + Float.random(in: 0...0.6, using: &rng), sin(a)))
            var mm = UnlitMaterial(color: cols[k % 3])
            mm.writesDepth = false
            guard let e = sm.entity(mm, "fxStar") else { continue }
            e.scale = SIMD3<Float>(repeating: 0.001)
            let s0 = Float.random(in: 0.014...0.024, using: &rng)
            let holder = ModelEntity()
            holder.addChild(e)
            e.scale = SIMD3<Float>(repeating: s0)
            holder.position = pr.p
            r.addChild(holder)
            stars.append((holder, d, Float.random(in: -6...6, using: &rng)))
        }
        fxs.append(FX(root: r, stars: stars, ring: ring, prey: pr.e, p: pr.p, t: 0))
        let k = pr.kind
        prey.removeAll { $0 === pr }
        let e = pr.e
        Task { @MainActor in try? await Task.sleep(for: .seconds(0.9)); e.removeFromParent() }
        respawnAt.append((k, CACurrentMediaTime() + Double.random(in: 3...8, using: &rng)))
    }

    // MARK: 가리키기
    /// 손 (지금 좌표 → 저장 좌표는 부르는 쪽이 바꿔 줌): 검지만 펴고 다른 손가락을 접은 손 — 눈→손끝 또는 손가락 방향에서 12° 안 6m 안의 가장 가까운 것
    func point(eye: SIMD3<Float>, tip: SIMD3<Float>?, dir: SIMD3<Float>?, now: Double) {
        guard let tip, let dir else { pointCand = nil; return }
        let rays = [(tip, simd_normalize(tip - eye)), (tip, dir)]
        var best: (Int, Float)?
        for pr in prey where pr.state != .caught {
            for (o, d) in rays {
                let v = pr.p - o
                let l = simd_length(v)
                guard l > 0.05, l < 6 else { continue }
                let c = simd_dot(v / l, d)
                guard c > 0.978 else { continue }                 // 12°
                let score = (1 - c) * 10 + l * 0.05
                if best == nil || score < best!.1 { best = (pr.id, score) }
            }
        }
        guard let b = best else { pointCand = nil; return }
        if pointCand?.id != b.0 { pointCand = (b.0, now) }
        if let c = pointCand, now - c.since > 0.35, pointed?.id != c.id || now - (pointed?.at ?? 0) > 3 { pointed = (c.id, now) }
    }
    func clearPointed() { pointed = nil }

    // MARK: 문 앞 (고양이가 못 가는 곳으로 가고 싶을 때)
    /// 저장한 공간(문·통로 포함)으로 이은 길을 따라가다 '지금 길찾기로 갈 수 있는 곳'이 끝나는 자리 — 그 앞(30cm)과 막힌 쪽.
    /// 닫힌 문·아직 스캔되지 않은 옆방 앞에서 기다리게. 저장 좌표로 받고 돌려줌
    /// kind: 0 갈 수 있음 · 1 아직 안 보인 바닥 · 2 막힘(그물). '문 앞'은 막힌 곳이 아직 안 보인 바닥이거나, 짧게(80cm 안) 막혔다가
    /// 그 너머가 다시 트였거나 아직 안 보인 곳(닫힌 문 같은 얇은 막)일 때만 — 방 안 가구 어긋남 같은 것은 문으로 치지 않음
    func gate(from a: SIMD3<Float>, to b: SIMD3<Float>, kind: (SIMD3<Float>) -> Int) -> (stand: SIMD3<Float>, toward: SIMD3<Float>)? {
        let m = env.map
        let W = m.W, H = m.H
        guard env.gh.inside.count == W * H, let s0 = nearWalk(m.plane(SIMD2<Float>(a.x, a.z))), let g0 = nearWalk(m.plane(SIMD2<Float>(b.x, b.z))) else { return nil }
        var prev = [Int32](repeating: -1, count: W * H)
        var q = [Int32(s0)], qi = 0
        prev[s0] = Int32(s0)
        while qi < q.count {
            let c = Int(q[qi]); qi += 1
            if c == g0 { break }
            let i = c % W, j = c / W
            for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let x = i + di, y = j + dj
                guard x >= 0, y >= 0, x < W, y < H else { continue }
                let n = y * W + x
                if prev[n] < 0 && env.gh.inside[n] == 1 { prev[n] = Int32(c); q.append(Int32(n)) }
            }
        }
        guard prev[g0] >= 0 else { return nil }
        var path: [Int] = [g0]
        while path.last! != s0 { path.append(Int(prev[path.last!])) }
        path.reverse()
        func w(_ c: Int) -> SIMD3<Float> { let p = m.flat(env.ghCellCenter(c)); return SIMD3<Float>(p.x, m.floorY, p.y) }
        // 내가 선 자리부터 길찾기로 못 가는 칸이면 '문 앞'이 아님 (0.13.42: 제자리에 앉아 몇 분씩 기다렸음) — 부른 쪽이 먼저 빠져나옴
        guard (kind(w(path[0])) == 0) else { return nil }
        var lastOK = 0
        var k = 0
        while k < path.count {
            if !(kind(w(path[k])) == 0) { break }
            lastOK = k
            k += 2
        }
        guard k < path.count else { return nil }                 // 끝까지 갈 수 있음 (막힌 곳 없음)
        if kind(w(path[k])) != 1 {
            var j = k
            let lim = min(path.count - 1, k + Int(0.8 / m.res))
            var reopened = false
            while j <= lim { if kind(w(path[j])) != 2 { reopened = true; break }; j += 1 }      // 너머가 트였거나 아직 안 보임
            guard reopened else { return nil }
        }
        let back = max(0, lastOK - Int(0.3 / m.res))
        let ahead = min(path.count - 1, k + Int(0.4 / m.res))
        return (w(path[back]), w(path[ahead]))
    }
    private func nearWalk(_ p: SIMD2<Float>) -> Int? {
        let m = env.map
        guard let c0 = m.cell(p) else { return nil }
        if env.gh.inside.count > c0, env.gh.inside[c0] == 1 { return c0 }
        let i0 = c0 % m.W, j0 = c0 / m.W
        var best: Int?, bd = Int.max
        let r = Int(0.5 / m.res)
        for dj in -r...r { for di in -r...r {
            let i = i0 + di, j = j0 + dj
            guard i >= 0, j >= 0, i < m.W, j < m.H, env.gh.inside[j * m.W + i] == 1 else { continue }
            let d = di * di + dj * dj
            if d < bd { bd = d; best = j * m.W + i }
        } }
        return best
    }

    /// 아무 데나 집 안 바닥 한 곳 (저장 좌표) — 고양이가 '저쪽 방도 가 보고 싶을' 때
    func randomFloor(awayFrom p: SIMD3<Float>, min r: Float) -> SIMD3<Float>? {
        let m = env.map
        for _ in 0..<60 {
            let c = Int.random(in: 0..<(m.W * m.H), using: &rng)
            guard env.gh.inside.count > c, env.gh.inside[c] == 1 else { continue }
            let q = m.flat(env.ghCellCenter(c))
            let w = SIMD3<Float>(q.x, m.floorY, q.y)
            if simd_distance(w, p) > r { return w }
        }
        return nil
    }

    func remove() { root.removeFromParent() }
}

// MARK: - 날개 그림 (직접 그림)
@MainActor
enum PreyArt {
    private static var cache: [Int: TextureResource] = [:]
    /// 오른쪽 날개 한 장 그림 (512×512, 왼쪽 끝 = 몸, 위 = 앞): 앞날개(위·크게) + 뒷날개(아래)
    static func wing(_ k: ExploreLife.Kind) -> TextureResource? {
        if let t = cache[k.rawValue] { return t }
        let S: CGFloat = 512
        let r = UIGraphicsImageRenderer(size: CGSize(width: S, height: S), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false; return f }())
        let img = r.image { ctx in
            let g = ctx.cgContext
            func col(_ r: CGFloat, _ gg: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { UIColor(red: r, green: gg, blue: b, alpha: a).cgColor }
            // 앞날개: 몸 앞쪽에서 바깥 위로 뻗은 둥근 세모 / 뒷날개: 몸 뒤쪽 둥근 부채
            let fore = UIBezierPath()
            let hind = UIBezierPath()
            switch k {
            case .swallowtail:
                fore.move(to: CGPoint(x: 6, y: 250)); fore.addCurve(to: CGPoint(x: 470, y: 40), controlPoint1: CGPoint(x: 150, y: 150), controlPoint2: CGPoint(x: 330, y: 20))
                fore.addCurve(to: CGPoint(x: 420, y: 230), controlPoint1: CGPoint(x: 500, y: 110), controlPoint2: CGPoint(x: 470, y: 190))
                fore.addCurve(to: CGPoint(x: 6, y: 270), controlPoint1: CGPoint(x: 300, y: 270), controlPoint2: CGPoint(x: 120, y: 280)); fore.close()
                hind.move(to: CGPoint(x: 6, y: 262)); hind.addCurve(to: CGPoint(x: 330, y: 300), controlPoint1: CGPoint(x: 140, y: 250), controlPoint2: CGPoint(x: 280, y: 250))
                hind.addCurve(to: CGPoint(x: 250, y: 420), controlPoint1: CGPoint(x: 360, y: 350), controlPoint2: CGPoint(x: 310, y: 400))
                hind.addLine(to: CGPoint(x: 205, y: 505)); hind.addLine(to: CGPoint(x: 180, y: 430))          // 꼬리 (호랑나비 뒷날개 돌기)
                hind.addCurve(to: CGPoint(x: 6, y: 300), controlPoint1: CGPoint(x: 100, y: 430), controlPoint2: CGPoint(x: 30, y: 360)); hind.close()
            case .moth:
                fore.move(to: CGPoint(x: 6, y: 230)); fore.addCurve(to: CGPoint(x: 440, y: 110), controlPoint1: CGPoint(x: 150, y: 160), controlPoint2: CGPoint(x: 330, y: 90))
                fore.addCurve(to: CGPoint(x: 400, y: 290), controlPoint1: CGPoint(x: 480, y: 180), controlPoint2: CGPoint(x: 450, y: 260))
                fore.addCurve(to: CGPoint(x: 6, y: 280), controlPoint1: CGPoint(x: 280, y: 320), controlPoint2: CGPoint(x: 110, y: 300)); fore.close()
                hind.move(to: CGPoint(x: 6, y: 270)); hind.addCurve(to: CGPoint(x: 300, y: 320), controlPoint1: CGPoint(x: 120, y: 270), controlPoint2: CGPoint(x: 260, y: 280))
                hind.addCurve(to: CGPoint(x: 6, y: 380), controlPoint1: CGPoint(x: 300, y: 390), controlPoint2: CGPoint(x: 100, y: 410)); hind.close()
            default:
                fore.move(to: CGPoint(x: 6, y: 240)); fore.addCurve(to: CGPoint(x: 440, y: 60), controlPoint1: CGPoint(x: 140, y: 140), controlPoint2: CGPoint(x: 320, y: 40))
                fore.addCurve(to: CGPoint(x: 430, y: 250), controlPoint1: CGPoint(x: 500, y: 110), controlPoint2: CGPoint(x: 480, y: 210))
                fore.addCurve(to: CGPoint(x: 6, y: 275), controlPoint1: CGPoint(x: 320, y: 290), controlPoint2: CGPoint(x: 120, y: 290)); fore.close()
                hind.move(to: CGPoint(x: 6, y: 262)); hind.addCurve(to: CGPoint(x: 360, y: 300), controlPoint1: CGPoint(x: 140, y: 250), controlPoint2: CGPoint(x: 300, y: 250))
                hind.addCurve(to: CGPoint(x: 6, y: 420), controlPoint1: CGPoint(x: 400, y: 380), controlPoint2: CGPoint(x: 120, y: 470)); hind.close()
            }
            let base: CGColor, vein: CGColor
            switch k {
            case .white: base = col(0.97, 0.97, 0.92); vein = col(0.55, 0.57, 0.5, 0.5)
            case .swallowtail: base = col(0.98, 0.86, 0.38); vein = col(0.1, 0.08, 0.06)
            case .orange: base = col(0.96, 0.5, 0.12); vein = col(0.12, 0.08, 0.05)
            default: base = col(0.58, 0.5, 0.42); vein = col(0.32, 0.26, 0.2, 0.8)
            }
            for p in [hind, fore] {
                g.saveGState()
                g.addPath(p.cgPath); g.clip()
                g.setFillColor(base); g.fill(CGRect(x: 0, y: 0, width: S, height: S))
                // 몸 쪽 털빛 (안쪽이 조금 짙음)
                let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [col(0, 0, 0, k == .white ? 0.18 : 0.35), col(0, 0, 0, 0)] as CFArray, locations: [0, 1])!
                g.drawRadialGradient(grad, startCenter: CGPoint(x: 0, y: 265), startRadius: 0, endCenter: CGPoint(x: 0, y: 265), endRadius: 160, options: [])
                // 날개맥: 몸에서 바깥으로 퍼지는 가는 선
                g.setStrokeColor(vein); g.setLineWidth(k == .swallowtail || k == .orange ? 7 : 3)
                for i in 0..<8 {
                    let a = -1.15 + CGFloat(i) * 0.32
                    g.move(to: CGPoint(x: 10, y: 265)); g.addLine(to: CGPoint(x: 10 + cos(a) * 520, y: 265 + sin(a) * 520))
                }
                g.strokePath()
                switch k {
                case .white:
                    // 앞날개 끝 검은 무늬 + 검은 점 하나(둘)
                    g.setFillColor(col(0.18, 0.18, 0.18, 0.9)); g.fillEllipse(in: CGRect(x: 360, y: 20, width: 140, height: 120))
                    g.fillEllipse(in: CGRect(x: 270, y: 150, width: 34, height: 34))
                case .swallowtail:
                    // 굵은 검은 줄무늬 + 검은 가장자리 띠 + 뒷날개 파란 반달·붉은 눈 무늬
                    g.setFillColor(col(0.1, 0.08, 0.06))
                    for x in [CGFloat(90), 170, 250] { g.fill(CGRect(x: x, y: 0, width: 26, height: S)) }
                    g.setStrokeColor(col(0.1, 0.08, 0.06)); g.setLineWidth(48); g.addPath(p.cgPath); g.strokePath()
                    g.setFillColor(col(0.3, 0.45, 0.9)); for i in 0..<4 { g.fillEllipse(in: CGRect(x: 40 + CGFloat(i) * 60, y: 380 - CGFloat(i) * 10, width: 30, height: 18)) }
                    g.setFillColor(col(0.9, 0.3, 0.15)); g.fillEllipse(in: CGRect(x: 30, y: 395, width: 34, height: 30))
                case .orange:
                    // 검은 가장자리에 흰 점 줄 + 앞날개 끝 검은 바탕 흰 점
                    g.setStrokeColor(col(0.1, 0.07, 0.05)); g.setLineWidth(40); g.addPath(p.cgPath); g.strokePath()
                    g.setFillColor(col(0.1, 0.07, 0.05)); g.fillEllipse(in: CGRect(x: 330, y: 20, width: 190, height: 150))
                    g.setFillColor(col(1, 1, 1)); for i in 0..<5 { g.fillEllipse(in: CGRect(x: 360 + CGFloat(i % 3) * 38, y: 50 + CGFloat(i / 3) * 40, width: 18, height: 18)) }
                default:
                    // 나방: 물결 띠 둘 + 작은 눈 점
                    g.setStrokeColor(col(0.3, 0.24, 0.18, 0.7)); g.setLineWidth(10)
                    for off in [CGFloat(180), 300] {
                        g.move(to: CGPoint(x: off, y: 90)); g.addCurve(to: CGPoint(x: off - 20, y: 300), control1: CGPoint(x: off + 40, y: 160), control2: CGPoint(x: off - 50, y: 230))
                    }
                    g.strokePath()
                    g.setFillColor(col(0.2, 0.16, 0.12)); g.fillEllipse(in: CGRect(x: 230, y: 190, width: 20, height: 20))
                }
                g.restoreGState()
            }
        }
        guard let cg = img.cgImage, let t = try? TextureResource.generate(from: cg, options: .init(semantic: .color)) else { return nil }
        cache[k.rawValue] = t
        return t
    }
}

// MARK: - 소리 (직접 만듦)
@MainActor
enum ExploreSound {
    private static var res: [String: AudioFileResource] = [:]
    /// ex_catch: 아이템 먹은 '띠링' (도·미·솔·높은 도 빠른 오름 + 반짝 여운) · ex_cricket: 귀뚜라미 한 번 울음 (4.6kHz 떨림 세 토막)
    static func resource(_ name: String) -> AudioFileResource? {
        if let r = res[name] { return r }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + "_v1.wav")
        if !FileManager.default.fileExists(atPath: url.path) {
            let sr = 44100.0
            var pcm: [Int16] = []
            switch name {
            case "ex_catch":
                let notes: [Double] = [1046.5, 1318.5, 1568.0, 2093.0]
                let n = Int(sr * 0.9)
                var buf = [Double](repeating: 0, count: n)
                for (k, f) in notes.enumerated() {
                    let st = Int(sr * 0.055 * Double(k))
                    for i in st..<n {
                        let t = Double(i - st) / sr
                        let env = min(1, t / 0.004) * exp(-t * (k == 3 ? 4.5 : 9))
                        buf[i] += (sin(2 * .pi * f * t) + 0.35 * sin(2 * .pi * f * 2 * t) + 0.12 * sin(2 * .pi * f * 3 * t)) * env * 0.22
                    }
                }
                // 반짝 여운 (높은 소리 작게 떨림)
                for i in 0..<n {
                    let t = Double(i) / sr
                    if t > 0.2 { buf[i] += sin(2 * .pi * 4186 * t) * 0.05 * exp(-(t - 0.2) * 6) * (0.5 + 0.5 * sin(2 * .pi * 18 * t)) }
                }
                pcm = buf.map { Int16(max(-1, min(1, $0)) * 30000) }
            default:
                let n = Int(sr * 0.32)
                pcm = (0..<n).map { i in
                    let t = Double(i) / sr
                    let pulse = Int(t / 0.1)
                    let pt = t - Double(pulse) * 0.1
                    let on = pt < 0.06 ? sin(.pi * pt / 0.06) : 0
                    let v = sin(2 * .pi * 4600 * t) * on * (0.6 + 0.4 * sin(2 * .pi * 30 * t))
                    return Int16(v * 0.5 * 30000)
                }
            }
            var d = Data()
            func u32(_ x: UInt32) { var v = x.littleEndian; d.append(Data(bytes: &v, count: 4)) }
            func u16(_ x: UInt16) { var v = x.littleEndian; d.append(Data(bytes: &v, count: 2)) }
            d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + pcm.count * 2)); d.append("WAVE".data(using: .ascii)!)
            d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(44100); u32(88200); u16(2); u16(16)
            d.append("data".data(using: .ascii)!); u32(UInt32(pcm.count * 2))
            pcm.withUnsafeBytes { d.append(contentsOf: $0) }
            try? d.write(to: url)
        }
        let r = try? AudioFileResource.load(contentsOf: url, withName: nil, configuration: .init(loadingStrategy: .preload, shouldLoop: false))
        res[name] = r
        return r
    }

    static func play(_ name: String, in parent: Entity, at p: SIMD3<Float>, gain: Double) {
        guard let r = resource(name) else { return }
        let e = Entity()
        var sa = SpatialAudioComponent()
        sa.gain = gain
        sa.distanceAttenuation = .rolloff(factor: 0.8)
        e.components.set(sa)
        e.position = p
        parent.addChild(e)
        e.playAudio(r)
        Task { @MainActor in try? await Task.sleep(for: .seconds(2)); e.removeFromParent() }
    }
}
