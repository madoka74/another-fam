import Foundation
import UIKit
import RealityKit
import simd

// MARK: - 산책 블랭키씨 (0.13.6)
// 모양·휘기·자세는 어나더 스페이스 그대로(Blanky.swift — BlankyFigure.walk/idle), 다니는 규칙도 어나더 스페이스 BlankyCrowd·BlankyIndoor 를 따름:
// · 모든 장소(집 앞·공원·바닷가)에 바깥 3~4명 + 안쪽(내가 걷는 곳) 0~2명 (안쪽이 좁으면 줄임). 자리·방향·키·빛깔은 산책마다 무작위
// · 바깥: 그 장소의 길(보도·오솔길·젖은 모래)을 따라 거닐다 서서 두리번, 끝에 닿으면 돌아섬. 걸을 수 있는 곳에서 1.5m 넘게 밖만
// · 안쪽: 팸과 같은 길찾기(현실 벽·가구를 가상 벽·사물과 같은 자리로)로, 나에게서 1.5m 넘게 떨어진 곳을 골라 감. 길이 내 곁 1m 안을 지나면 고르지 않음
// · 서로·나·팸을 뚫고 지나가지 않음: 가는 쪽 ±70° 앞 90cm(나는 1m) 안에 누가 있으면 서서 기다림 → 1.2초 넘으면 비켜 가거나 돌아섬
// · 블랭키씨마다 따로 무작위로 자기 팸(말티즈·코카스패니얼)과 줄을 매고 산책함 — 장소마다 모두일 수도, 아무도 아닐 수도 있음
// · 팸은 블랭키씨가 지나온 길을 따라와서(블랭키씨 길은 몸 둘레까지 비어 있음) 벽·가구·사물에 묻히지 않음. 블랭키씨가 서면 곁에 앉거나 냄새를 맡음
// 좌표는 모두 저장 좌표 (WalkEnv.root 아래)
@MainActor
final class WalkBlankys {
    let root = Entity()
    /// 바깥 곧은 길: a→b, 옆으로 half 만큼 비켜 걸을 수 있음
    struct Lane { let a: SIMD3<Float>; let b: SIMD3<Float>; let half: Float }
    struct Env {
        let ground: Float
        let light: SIMD3<Float>
        let lanes: [Lane]
        let outN: Int
        let inN: Int
        let inHeight: Float
        let inRandom: @MainActor () -> SIMD3<Float>?                                   // 안쪽 빈 바닥 자리 하나
        let inPath: @MainActor (SIMD3<Float>, SIMD3<Float>) -> [SIMD3<Float>]?          // 안쪽 길 (팸 길찾기)
        let inFree: @MainActor (SIMD3<Float>, Float) -> Bool                            // 안쪽 r 둘레까지 벽·가구 없음
    }
    private final class Agent {
        let fig: BlankyFigure
        let inside: Bool
        var pos: SIMD3<Float>
        var yaw: Float
        var path: [SIMD3<Float>] = []
        let speed: Float
        var wait: Float
        var phase: Float = 0
        var t: Float
        var blend: Float = 0
        var blockT: Float = 0
        var lane = 0, laneS: Float = 0, dir: Float = 1, laneOff: Float = 0
        var face: Float?
        var stuckT: Float = 0
        var dog: WalkDog?
        var rope: [ModelEntity] = []
        var ropeLen: Float = 1.3
        var trail: [SIMD3<Float>] = []                                      // 지나온 길 (5cm 마다, 팸이 따라옴)
        var turnWait: Float = 0                                             // 돌아서기 전 팸이 곁으로 올 때까지
        var greetT: Float = -1                                              // 손 인사 중 (0 → 1.8초), -1 = 안 함
        var greetNext: Float = 0                                            // 다음 인사를 할 수 있는 때 (a.t 기준)
        var greetNod = false                                                // 이번 인사: 고개 끄덕임(참) / 손 흔들기(거짓)
        var greeted = false                                                 // 이번 만남에 인사했음 (3m 넘게 멀어지면 다시)
        var greetTurn: Float = -1
        var handle: Entity?                                                 // 팸 줄 손잡이 (자동줄 통)                                           // 인사하려고 나를 향해 도는 중 (지난 시간), -1 = 아님
        init(_ f: BlankyFigure, inside: Bool, at p: SIMD3<Float>, yaw y: Float, speed s: Float, t t0: Float, wait w: Float) {
            fig = f; self.inside = inside; pos = p; yaw = y; speed = s; t = t0; wait = w
        }
    }
    private var agents: [Agent] = []
    private let env: Env
    private var g: SeededRNG
    /// 나(머리 자리 — 바닥으로 내려 씀)와 팸 자리 (매 화면 WalkWorld 가 넣음)
    var user: SIMD3<Float>?
    var userFwd = SIMD3<Float>(0, 0, -1)                                    // 내가 보는 쪽 (저장 좌표) — 인사는 내가 그 블랭키씨를 볼 때
    var pets: [SIMD3<Float>] = []
    /// 보이는 블랭키씨·그 팸 자리 (갈매기가 놀라 날아오르게)
    var walkers: [SIMD3<Float>] { agents.map { $0.pos } + agents.compactMap { $0.dog?.pos } }
    /// 안쪽(내가 걷는 곳)에 있는 몸 (팸 길찾기에서 비켜 가게): 자리·반지름
    var insideBodies: [(SIMD3<Float>, Float)] {
        agents.filter { $0.inside }.flatMap { a -> [(SIMD3<Float>, Float)] in
            var r: [(SIMD3<Float>, Float)] = [(a.pos, 0.3)]
            if let d = a.dog { r.append((d.pos, 0.2)) }
            return r
        }
    }

    init(_ env: Env, seed: UInt64) {
        self.env = env
        g = SeededRNG(seed: seed)
        // 바깥: 길마다 고르게
        if !env.lanes.isEmpty {
            for i in 0..<env.outN {
                let li = i % env.lanes.count
                let L = env.lanes[li]
                let len = simd_distance(L.a, L.b)
                for _ in 0..<10 {
                    let s = Float.random(in: 0...len, using: &g)
                    let off = Float.random(in: -L.half...L.half, using: &g)
                    let p = lanePoint(L, s, off)
                    if agents.contains(where: { simd_distance($0.pos, p) < 3 }) { continue }
                    let dir: Float = Bool.random(using: &g) ? 1 : -1
                    let d = simd_normalize(L.b - L.a) * dir
                    if let a = add(inside: false, at: p, yaw: atan2(d.x, d.z), height: Float.random(in: 1.62...1.86, using: &g)) {
                        a.lane = li; a.laneS = s; a.dir = dir; a.laneOff = off
                    }
                    break
                }
            }
        }
        // 안쪽: 둘레 30cm 까지 빈 바닥에, 서로 2m 넘게
        for _ in 0..<env.inN {
            for _ in 0..<30 {
                guard let p = env.inRandom(), env.inFree(p, 0.3) else { continue }
                if agents.contains(where: { $0.inside && simd_distance($0.pos, p) < 2 }) { continue }
                _ = add(inside: true, at: p, yaw: Float.random(in: -.pi...(.pi), using: &g), height: env.inHeight)
                break
            }
        }
    }

    private func lanePoint(_ L: Lane, _ s: Float, _ off: Float) -> SIMD3<Float> {
        let len = max(0.01, simd_distance(L.a, L.b))
        let d = (L.b - L.a) / len
        let side = SIMD3<Float>(-d.z, 0, d.x)
        var p = L.a + d * s + side * off
        p.y = env.ground
        return p
    }

    @discardableResult
    private func add(inside: Bool, at p0: SIMD3<Float>, yaw: Float, height h: Float) -> Agent? {
        guard let f = BlankyFigure(height: h, look: .color, tint: env.light, orbs: 1, seed: g.next(), pen: 0.004, order: 6) else { return nil }
        var p = p0; p.y = env.ground
        // 걷는 빠르기 (0.13.8): 사람이 천천히 산책하는 빠르기(바깥 0.65~0.9m/s, 안쪽 0.5~0.65m/s) — 0.13.7 의 0.34~0.48m/s 는
        // 보폭(키의 62%로 두 걸음)에 비해 너무 느려 걸음 수가 적고 미끄러져 가는 듯 보였음
        let a = Agent(f, inside: inside, at: p, yaw: yaw, speed: inside ? Float.random(in: 0.5...0.65, using: &g) : Float.random(in: 0.65...0.9, using: &g),
                      t: Float.random(in: 0...50, using: &g), wait: Float.random(in: 1...6, using: &g))
        f.root.position = p
        f.root.orientation = BK.ry(yaw)
        f.apply(BlankyFigure.idle(t: a.t))
        root.addChild(f.root)
        a.trail = [p]
        // 자기 팸과 산책 (블랭키씨마다 따로 정함 — 모두일 수도, 아무도 아닐 수도). 안쪽은 둘레 50cm 까지 비었을 때만
        if Float.random(in: 0...1, using: &g) < 0.45 && (!inside || env.inFree(p, 0.5)) {
            let dogBreeds = Breeds.all.filter { $0.kind == .dog }
            if let br = dogBreeds.randomElement(using: &g),
               let d = WalkDog(br, age: Double(Float.random(in: 300...2600, using: &g)), seed: g.next()) {
                let back = SIMD3<Float>(-sin(yaw), 0, -cos(yaw))
                d.pos = p + back * 0.9
                if inside && !env.inFree(d.pos, 0.15) { d.pos = p + SIMD3<Float>(cos(yaw), 0, -sin(yaw)) * 0.5 }
                d.yaw = yaw
                d.place()
                root.addChild(d.entity)
                a.dog = d
                a.ropeLen = Float.random(in: 1.2...1.6, using: &g)
                a.trail = [d.pos, p]
                let cols: [SIMD3<Float>] = [[0.75, 0.2, 0.18], [0.15, 0.3, 0.7], [0.2, 0.2, 0.22], [0.85, 0.6, 0.15], [0.2, 0.55, 0.35]]
                let c = cols[Int(g.next() % UInt64(cols.count))]
                let mat = UnlitMaterial(color: BKTex.color(c * BKTex.safe(env.light, min: 0.45)))
                let seg = MeshResource.generateBox(size: SIMD3<Float>(0.009, 0.009, 1))
                for _ in 0..<12 {
                    let e = ModelEntity(mesh: seg, materials: [mat])
                    root.addChild(e)
                    a.rope.append(e)
                }
                d.setCollar(c)
                // 자동줄 손잡이 (0.13.26): 손에 쥔 줄 통 — 우리 손잡이를 줄인 모양 (통·손잡이 막대), 블랭키씨 키에 맞춤
                let hd = Entity()
                let shell = UnlitMaterial(color: BKTex.color(c * 0.85 * BKTex.safe(env.light, min: 0.45)))
                let dark = UnlitMaterial(color: BKTex.color(SIMD3<Float>(0.13, 0.13, 0.14) * BKTex.safe(env.light, min: 0.45)))
                let reel = ModelEntity(mesh: .generateCylinder(height: 0.028, radius: 0.036), materials: [shell])
                reel.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1))      // 통 면이 옆을 봄 (손등과 같은 쪽)
                reel.position = SIMD3<Float>(0, -0.02, 0.045)
                let grip = ModelEntity(mesh: .generateCylinder(height: 0.09, radius: 0.012), materials: [dark])
                hd.addChild(reel); hd.addChild(grip)
                root.addChild(hd)
                a.handle = hd
            }
        }
        agents.append(a)
        return a
    }

    // MARK: 매 화면
    func tick(_ dt: Float) {
        guard dt > 0 else { return }
        for a in agents { step(a, dt) }
    }

    private func turn(_ a: Agent, _ want: Float, _ dt: Float) {
        let d = BK.adiff(want, a.yaw)
        a.yaw += max(-1.8 * dt, min(1.8 * dt, d))
    }

    /// 가는 길 앞(±70°)을 막은 것: 다른 블랭키씨·그 팸 90cm, 나 1m, 우리 팸 70cm
    private func blocked(_ a: Agent, _ mv: SIMD2<Float>) -> SIMD3<Float>? {
        guard simd_length(mv) > 1e-5 else { return nil }
        let f = simd_normalize(mv)
        func ahead(_ q: SIMD3<Float>, _ r: Float) -> Bool {
            let ab = SIMD2<Float>(q.x - a.pos.x, q.z - a.pos.z)
            let d = simd_length(ab)
            return d < r && d > 1e-3 && simd_dot(f, ab / d) > 0.34
        }
        for b in agents where b !== a {
            if ahead(b.pos, 0.9) { return b.pos }
            if let d = b.dog, ahead(d.pos, 0.7) { return d.pos }
        }
        if let u = user, ahead(u, 1.0) { return u }
        for p in pets where ahead(p, 0.7) { return p }
        return nil
    }

    private func step(_ a: Agent, _ dt: Float) {
        a.t += dt
        a.fig.tick()
        var walking = false
        greetCheck(a)
        if a.greetTurn >= 0 || a.greetT >= 0, let u = user {
            // 0.13.26: 인사는 멈춰 서서 나를 정면에 둔 뒤에 (0.13.21 은 걸으며 고개만 돌리거나 돌기 전에 시작해, 엉뚱한 쪽을 보고 인사했음).
            // 도는 동안·인사하는 동안 내가 움직여도 계속 나를 향함. 하던 길은 그대로 두었다가 인사가 끝나면 이어 감
            let want = atan2(u.x - a.pos.x, u.z - a.pos.z)
            let dd = BK.adiff(want, a.yaw)
            a.yaw += max(-2.6 * dt, min(2.6 * dt, dd))
            if a.greetTurn >= 0 {
                a.greetTurn += dt
                if abs(dd) < 0.12 && a.blend < 0.3 { a.greetTurn = -1; a.greetT = 0 }        // 정면이 되고 걸음이 멈춘 뒤 시작
                else if a.greetTurn > 4 { a.greetTurn = -1 }                                 // 4초 안에 못 마주 보면(내가 계속 돌아감) 그만
            }
        } else if a.turnWait > 0 {
            // 돌아서기 전: 팸이 곁으로 올 때까지 잠깐 섬 (돌아선 블랭키씨가 뒤따르던 팸을 밟고 지나가지 않게)
            a.turnWait -= dt
            if let w = a.path.first { turn(a, atan2(w.x - a.pos.x, w.z - a.pos.z), dt) }
            if a.turnWait <= 0, let d = a.dog { a.trail = [d.pos, a.pos] }
        } else if let w = a.path.first {
            var v = w - a.pos
            v.y = 0
            let d = simd_length(v)
            if d < 0.05 {
                a.pos.x = w.x; a.pos.z = w.z
                a.path.removeFirst()
                if a.path.isEmpty { arrived(a) }
            } else {
                let want = atan2(v.x, v.z)
                turn(a, want, dt)
                if abs(BK.adiff(want, a.yaw)) < 0.7 {
                    // 꺾일 때는 느리게 (멈추지 않고 돌며 걸음)
                    let k = max(0.35, cos(BK.adiff(want, a.yaw)))
                    let stepLen = min(d, a.speed * k * dt)
                    let np = a.pos + v * (stepLen / d)
                    let mv = SIMD2<Float>(np.x - a.pos.x, np.z - a.pos.z)
                    if let bk = blocked(a, mv) {
                        a.blockT += dt
                        if a.blockT > 1.2 {
                            a.blockT = 0
                            if !a.inside, let det = detour(a, around: bk) { a.path = det }
                            else {
                                a.path = []
                                if !a.inside { a.dir = -a.dir }
                                a.wait = Float.random(in: 0.4...1.8, using: &g)
                                a.face = nil
                            }
                        }
                    } else {
                        a.blockT = 0
                        a.pos.x = np.x; a.pos.z = np.z
                        a.phase += 2 * .pi * stepLen / (0.62 * a.fig.H)
                        walking = true
                        if let l = a.trail.last, simd_distance(l, a.pos) > 0.05 {
                            a.trail.append(a.pos)
                            if a.trail.count > 200 { a.trail.removeFirst(a.trail.count - 200) }
                        }
                    }
                } else {
                    a.phase += dt * 2.2
                    walking = true
                }
                // 안쪽: 길이 갑자기 막혀(내가 옮겨 섬 등) 오래 못 가면 다시 찾음
                a.stuckT = walking ? 0 : a.stuckT + dt
                if a.inside && a.stuckT > 4 { a.stuckT = 0; a.path = []; a.wait = 1 }
            }
        } else {
            if let f = a.face { turn(a, f, dt) }
            a.wait -= dt
            if a.wait <= 0 { plan(a) }
        }
        a.blend = min(1, max(0, a.blend + (walking ? dt : -dt) * 2.5))
        var p = BlankyFigure.Pose.mix(BlankyFigure.idle(t: a.t), BlankyFigure.walk(a.phase, t: a.t), a.blend)
        if a.dog != nil {
            // 줄 쥔 오른손: 허리 앞으로 조금 내밀고 팔꿈치를 굽혀 쥠 (걸을 때 흔들지 않음)
            BlankyFigure.setArm(&p, 1, SIMD4<Float>(0.32, 0.12, 0.55, 0))
        }
        greetPose(a, &p, dt)
        a.fig.apply(p)
        a.fig.root.position = a.pos
        a.fig.root.orientation = BK.ry(a.yaw)
        if let d = a.dog { dogStep(a, d, dt, walking: walking) }
    }

    /// 가볍게 인사: 안쪽 블랭키씨가 50cm~2m 안에서, 내가 그 블랭키씨 쪽을 볼 때(시선 ±40°) 만날 때마다 한 번.
    /// 멈춰 서서 나를 정면으로 돌아본 뒤(step 의 greetTurn) 손 흔들기·고개 끄덕임 중 하나. 3m 넘게 멀어지면 다음 만남에 다시
    private func greetCheck(_ a: Agent) {
        guard a.inside, let u = user else { a.greetT = -1; a.greetTurn = -1; return }
        let v = SIMD2<Float>(u.x - a.pos.x, u.z - a.pos.z)
        let d = max(1e-3, simd_length(v))
        if d > 3.0 { a.greeted = false; a.greetTurn = -1 }
        guard a.greetT < 0, a.greetTurn < 0, !a.greeted, d > 0.5, d < 2.0 else { return }
        let uf = SIMD2<Float>(userFwd.x, userFwd.z)
        guard simd_length(uf) > 0.1, simd_dot(simd_normalize(uf), -v / d) > 0.76 else { return }
        a.greeted = true
        a.greetTurn = 0
        a.greetNod = Bool.random(using: &g)
    }

    private func greetPose(_ a: Agent, _ p: inout BlankyFigure.Pose, _ dt: Float) {
        guard a.greetT >= 0 else { return }
        a.greetT += dt
        if a.greetNod {
            // 고개 끄덕임 한 번 (0.13.26: 0.8초에 두 번은 빠르고 어색했음) — 1.4초에 천천히 숙였다 들기. 머리가 몸과 한 덩어리라 윗몸째 약 25도
            let T: Float = 1.4
            guard a.greetT < T else { a.greetT = -1; return }
            let u = a.greetT / T
            p.headPitch += 0.45 * pow(sin(.pi * u), 1.5)
        } else {
            let T: Float = 2.2
            guard a.greetT < T else { a.greetT = -1; return }
            let w = BlankyMesh.ss(a.greetT / 0.45) * BlankyMesh.ss((T - a.greetT) / 0.45)    // 들고 내림 0.45초
            let k = a.dog != nil ? 0 : 1                                   // 줄을 쥔 손(오른손)이면 왼손으로
            // 0.13.26: 위팔은 몸 옆에 거의 그대로(앞 0.20·옆 0.15) 두고 팔꿈치만 굽혀 손을 가슴 앞 위로, 흔들기는 팔 축 돌림(와이퍼처럼).
            // 팔 위쪽은 어깨 비탈에 녹아 붙어 있어 위팔을 앞·옆으로 들면(0.13.21: 앞 0.58·옆 0.36) 어깨와 옆구리 껍질이 함께 끌려 늘어났음 —
            // 팔꿈치 굽힘은 팔이 몸에서 떨어진 아래(0.13~0.23)에서만 일어나 몸 껍질을 건드리지 않음
            let wave = SIMD4<Float>(0.20, 0.15, 2.6, 0.26 * sin((a.greetT - 0.45) * 8.5))   // 손 = 가슴 위 앞 12cm (tools 식으로 잰 자리)
            let base = SIMD4<Float>(p.arm[k].x, p.arm[k].y, p.arm[k].z, p.armTwist[k])
            BlankyFigure.mixArm(&p, k, base, wave, w)
        }
    }

    private func arrived(_ a: Agent) {
        a.wait = a.inside ? Float.random(in: 3...10, using: &g) : Float.random(in: 1...7, using: &g)
        // 서서 둘러봄: 가끔 내 쪽을 바라봄
        if let u = user, Float.random(in: 0...1, using: &g) < 0.35, simd_distance(u, a.pos) < 12 {
            a.face = atan2(u.x - a.pos.x, u.z - a.pos.z)
        } else { a.face = nil }
    }

    private func plan(_ a: Agent) {
        if a.inside {
            for _ in 0..<12 {
                guard let q = env.inRandom(), env.inFree(q, 0.38) else { continue }
                if simd_distance(q, a.pos) < 1 { continue }
                if let u = user, simd_distance(SIMD2<Float>(u.x, u.z), SIMD2<Float>(q.x, q.z)) < 1.5 { continue }
                if agents.contains(where: { $0 !== a && simd_distance($0.pos, q) < 1.5 }) { continue }
                guard let path = env.inPath(a.pos, q), !path.isEmpty else { continue }
                // 몸 둘레(22cm)까지 빈 길만, 내 곁 1m 안을 지나지 않게
                var ok = true
                var prev = a.pos
                for w in path {
                    let n = max(1, Int(simd_distance(prev, w) / 0.1))
                    for i in 1...n {
                        let x = prev + (w - prev) * (Float(i) / Float(n))
                        if !env.inFree(x, 0.3) { ok = false; break }      // 0.13.55: 22→30cm (팔·몸이 벽 담·가구 기둥에 겹쳤음)
                        if let u = user, simd_distance(SIMD2<Float>(u.x, u.z), SIMD2<Float>(x.x, x.z)) < 1 { ok = false; break }
                    }
                    if !ok { break }
                    prev = w
                }
                guard ok else { continue }
                a.path = path.map { SIMD3<Float>($0.x, env.ground, $0.z) }
                return
            }
            a.wait = 2
            return
        }
        guard a.lane < env.lanes.count else { return }
        let L = env.lanes[a.lane]
        let len = simd_distance(L.a, L.b)
        var s = a.laneS + a.dir * Float.random(in: 4...14, using: &g)
        if s < 0.5 || s > len - 0.5 {
            s = min(len - 0.5, max(0.5, s))
            if abs(s - a.laneS) < 1 {
                // 길 끝: 돌아섬
                a.dir = -a.dir
                s = min(len - 0.5, max(0.5, a.laneS + a.dir * Float.random(in: 4...14, using: &g)))
                if a.dog != nil { a.turnWait = 1.2 }
            }
        }
        a.laneOff = min(L.half, max(-L.half, a.laneOff + Float.random(in: -0.3...0.3, using: &g)))
        a.laneS = s
        a.path = [lanePoint(L, s, a.laneOff)]
    }

    /// 앞을 막은 것을 오른쪽(안 되면 왼쪽)으로 1~1.4m 비켜 지나감 — 길 폭 안에서만, 못 비키면 nil (돌아섬)
    private func detour(_ a: Agent, around q: SIMD3<Float>) -> [SIMD3<Float>]? {
        guard a.lane < env.lanes.count else { return nil }
        let L = env.lanes[a.lane]
        let len = simd_distance(L.a, L.b)
        let d = simd_normalize(L.b - L.a)
        let side = SIMD3<Float>(-d.z, 0, d.x)
        let qs = simd_dot(q - L.a, d), qo = simd_dot(q - L.a, side)
        for sgn: Float in [1, -1] {
            let off = qo + sgn * a.dir * 0.8
            guard abs(off) <= L.half + 0.35 else { continue }
            let s1 = qs - a.dir * 0.3, s2 = qs + a.dir * 1.2
            guard s2 > 0.3, s2 < len - 0.3 else { continue }
            let p1 = lanePoint(L, s1, off), p2 = lanePoint(L, s2, off)
            if agents.contains(where: { $0 !== a && (simd_distance($0.pos, p1) < 0.8 || simd_distance($0.pos, p2) < 0.8) }) { continue }
            a.laneS = s2; a.laneOff = off
            return [p1, p2]
        }
        return nil
    }

    // MARK: 블랭키씨의 팸
    /// 팸: 블랭키씨가 지나온 길 위 '줄 길이 - 20cm' 뒤 자리로 (지나온 길은 블랭키씨 몸 둘레까지 비어 있어 가구·사물에 묻히지 않음)
    private func dogStep(_ a: Agent, _ d: WalkDog, _ dt: Float, walking: Bool) {
        let follow = a.ropeLen - 0.25
        // 지나온 길을 끝에서부터 follow 만큼 거슬러 간 자리
        var target = a.trail.first ?? d.pos
        var acc: Float = 0
        var i = a.trail.count - 1
        var prev = a.pos
        while i >= 0 {
            let q = a.trail[i]
            let l = simd_distance(prev, q)
            if acc + l >= follow { target = prev + (q - prev) * ((follow - acc) / max(l, 1e-4)); break }
            acc += l
            prev = q
            i -= 1
        }
        if i < 0 { target = a.trail.first ?? d.pos }
        var v = target - d.pos
        v.y = 0
        let dist = simd_length(v)
        var sp: Float = 0
        var mv = SIMD3<Float>(0, 0, 0), mvMax: Float = 0              // 이번 화면에 갈 쪽·최대 거리 (다리 동작 빠르기만큼 감 — 아래)
        if a.turnWait > 0 {
            // 돌아서려는 블랭키씨 곁으로 (옆 45cm)
            let side = SIMD3<Float>(cos(a.yaw), 0, -sin(a.yaw))
            var to = a.pos + side * 0.45 - d.pos
            to.y = 0
            let l = simd_length(to)
            if l > 0.05 && (!a.inside || env.inFree(d.pos + to / l * 0.1, 0.12)) {
                sp = d.gaitSpeed(min(0.6, l * 2))
                d.yaw += BK.adiff(atan2(to.x, to.z), d.yaw) * min(1, dt * 4)
                let fwd = SIMD3<Float>(sin(d.yaw), 0, cos(d.yaw))
                mv = fwd * max(0, simd_dot(fwd, to / l)); mvMax = l
            }
        } else if walking && dist > 0.02 && simd_dot(SIMD3<Float>(sin(d.yaw), 0, cos(d.yaw)), v) > -0.02 {
            // 0.13.31: 블랭키씨가 걷는 동안은 멈추지 않고 블랭키씨 빠르기에 맞춘 한 걸음새(걷기 또는 종종걸음)로 따라감 — 거리 차이는 그 걸음새
            // 빠르기 안에서 ±로만 맞춤. 예전엔 거리로 빠르기를 골라, 블랭키씨 빠르기가 걷기 최고와 종종걸음 최저 사이면 걷다(뒤처짐)
            // 종종걸음(따라잡아 멈춤)을 2초마다 되풀이해 걷다 끌리다 하는 리듬이 됐음
            sp = d.steady(a.speed, 1 + max(-0.2, min(0.25, dist * 0.6)))
            let turn = BK.adiff(atan2(v.x, v.z), d.yaw)
            d.yaw += max(-3 * dt, min(3 * dt, turn))
            if abs(turn) < 1.2 {
                let fwd = SIMD3<Float>(sin(d.yaw), 0, cos(d.yaw))
                mv = fwd * max(0, simd_dot(fwd, v / dist)); mvMax = dist + 0.05
            }
        } else if dist > (d.moving ? 0.08 : 0.3) {
            // 다리 놀림과 맞는 빠르기로만 움직임 (0.13.8 — 거리에 비례해 아무 빠르기로나 끌려가 미끄러져 보였음):
            // 걷기·종종걸음 동작의 빠르기 범위 안에서 고르고, 가까워지면 멈춤(30cm 넘게 벌어져야 다시 걸음 — 찔끔찔끔 미끄러지지 않게)
            let want = min(max(a.speed, dist * 1.3), a.speed * 1.6)
            sp = d.gaitSpeed(want)
            let turn = BK.adiff(atan2(v.x, v.z), d.yaw)
            d.yaw += max(-3 * dt, min(3 * dt, turn))
            if abs(turn) < 1.2 {
                let fwd = SIMD3<Float>(sin(d.yaw), 0, cos(d.yaw))
                // 앞으로만 걸음 (옆걸음으로 미끄러지지 않게): 몸이 향한 쪽으로, 목표 쪽 성분만큼
                mv = fwd * max(0, simd_dot(fwd, v / dist)); mvMax = dist
            }
        }
        d.tick(dt, speed: sp, owner: walking || a.turnWait > 0)
        var np = d.pos + mv * min(mvMax, d.curSpeed * dt)
        // 안쪽: 몸이 향한 쪽이 가구 가까이로 빗나가면 지나온 길 쪽 그대로 (가구에 묻히지 않게)
        if a.inside && simd_length(mv) > 0 && !env.inFree(np, 0.1) && dist > 1e-3 { np = d.pos + v / dist * min(dist, d.curSpeed * dt) }
        d.pos = np
        d.pos.y = env.ground
        d.place()
        // 줄: 블랭키씨 손 → 팸 목 (가까우면 늘어짐 — 짧은 현수선)
        var hand = a.fig.hand.position(relativeTo: root)
        if let hd = a.handle {
            // 손잡이 막대는 주먹 속(세로), 줄은 통 앞 주둥이에서 나옴
            hd.position = hand
            hd.orientation = BK.ry(a.yaw)
            hd.scale = SIMD3<Float>(repeating: a.fig.H / 1.65)
            hand = hd.convert(position: SIMD3<Float>(0, -0.02, 0.08), to: root)
        }
        let neck = d.neck(relativeTo: root)
        let span = simd_distance(hand, neck)
        let sag = max(0, a.ropeLen - span) * 0.45 + 0.02
        let n = a.rope.count
        var pts: [SIMD3<Float>] = []
        for k in 0...n {
            let u = Float(k) / Float(n)
            var p = hand + (neck - hand) * u
            p.y -= sag * 4 * u * (1 - u)
            p.y = max(env.ground + 0.01, p.y)
            pts.append(p)
        }
        for k in 0..<n {
            let p0 = pts[k], p1 = pts[k + 1]
            let l = simd_distance(p0, p1)
            let e = a.rope[k]
            e.position = (p0 + p1) / 2
            if l > 1e-4 {
                let dir = (p1 - p0) / l
                e.orientation = simd_quatf(from: SIMD3<Float>(0, 0, 1), to: dir)
            }
            e.scale = SIMD3<Float>(1, 1, max(0.001, l * 1.04))
        }
    }
}

/// 블랭키씨가 데리고 걷는 팸 — 우리 팸과 같은 몸·털·움직임(DogData·DogSkin·DogAnimator), 행동만 '줄 매고 따라 걷기'
@MainActor
final class WalkDog {
    let entity = Entity()
    private let anim: DogAnimator
    private let skin: DogSkin
    private let walkSpeed: Float, trotSpeed: Float
    var pos = SIMD3<Float>(0, 0, 0)
    var yaw: Float = 0
    private var idleT: Float = 0
    private(set) var moving = false
    /// 지금 다리 동작이 내는 빠르기 (걸음이 빨라지고 느려지는 사이에도 발과 땅이 맞게 — 이만큼만 옮김)
    var curSpeed: Float { anim.speed }
    /// 주인 빠르기에 맞춘 걸음새 하나(걷기 또는 종종걸음)를 정하고, 그 걸음새 빠르기 범위 안에서 k 배 (0.13.31)
    func steady(_ owner: Float, _ k: Float) -> Float {
        let gg = anim.growth.g
        let w = walkSpeed * gg, t = trotSpeed * gg
        let trot = owner > w * 1.3
        let lo = trot ? t * 0.75 : w * 0.75, hi = trot ? t * 1.3 : w * 1.3
        return min(hi, max(lo, max(lo, min(hi, owner)) * k))
    }
    /// 원하는 빠르기 → 걷기/종종걸음 동작으로 낼 수 있는 빠르기 (동작 빠르기 0.75~1.3배 안)
    func gaitSpeed(_ want: Float) -> Float {
        let gg = anim.growth.g
        let w = walkSpeed * gg, t = trotSpeed * gg
        if want <= w * 1.3 { return min(max(want, w * 0.75), w * 1.3) }
        return min(max(want, t * 0.75), t * 1.3)
    }
    private var rest = "stand"
    private var g: SeededRNG
    private let collar: ModelEntity
    /// 목걸이 띠 색 (블랭키씨 줄과 같은 색)
    func setCollar(_ c: SIMD3<Float>) { collar.model?.materials = [Geo.fabric("weave", c)] }

    init?(_ br: Breed, age: Double, seed: UInt64) {
        guard let d = DogData.of(br), let sk = DogSkin(d) else { return nil }
        anim = DogAnimator(d)
        skin = sk
        g = SeededRNG(seed: seed)
        walkSpeed = max(0.1, d.clips["walk"]?.speed ?? 0.5)
        trotSpeed = max(walkSpeed * 1.3, d.clips["trot"]?.speed ?? 0.9)
        collar = ModelEntity(mesh: Dog.collarMesh(0.050) ?? .generateBox(size: 0.01), materials: [Geo.fabric("weave", SIMD3<Float>(0.75, 0.25, 0.22))])
        anim.age = age
        anim.setPosture("stand")
        entity.addChild(sk.entity)
        entity.addChild(collar)
        skin.setTone(clean: 1, thin: 0, age: age)
        skin.setEyeAge(0, age: age)
    }

    func place() {
        entity.position = pos
        entity.orientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
    }

    /// 목 (줄 매는 자리)
    func neck(relativeTo e: Entity) -> SIMD3<Float> { entity.convert(position: skin.T[J.neck], to: e) }

    func tick(_ dt: Float, speed: Float, owner ownerMoving: Bool) {
        let gg = anim.growth.g
        moving = speed > 0.06
        if speed > 0.06 {
            idleT = 0
            let base = walkSpeed * gg
            if speed > base * 1.3 {
                anim.setGait("trot")
                anim.rate = min(1.3, max(0.75, speed / max(0.05, trotSpeed * gg)))
            } else {
                anim.setGait("walk")
                anim.rate = min(1.3, max(0.75, speed / max(0.05, base)))
            }
        } else {
            anim.setGait(nil)
            anim.rate = 1
            idleT += dt
            // 주인이 서 있으면: 잠깐 뒤 냄새 맡거나 곁에 앉음 (주인이 다시 걸으면 일어남)
            if !ownerMoving && idleT > 1.2 && rest == "stand" {
                rest = Float.random(in: 0...1, using: &g) < 0.55 ? "sit" : "sniff"
                if rest == "sit" { anim.setPosture("sit") } else { anim.play("sniff_ground", then: "stand") }
            }
            if ownerMoving && rest != "stand" { rest = "stand"; anim.setPosture("stand") }
        }
        if speed > 0.06 && rest != "stand" { rest = "stand" }
        anim.wagBoost = 0.8
        var job = anim.tick(dt)
        job.shells = 9
        skin.update(job)
        // 목걸이 (0.13.26): 우리 팸 산책 목걸이와 같은 띠·같은 자리 (Dog.collar 계산 그대로)
        let nr = skin.R[J.neck], sn = skin.S[J.neck], coat = anim.growth.coatBody
        let ax = Dog.neckAxis(false), up = SIMD3<Float>(0, ax.z, -ax.y), k = (0.050 + 0.010 * coat) / 0.050
        collar.position = skin.T[J.neck] + nr * (sn * (ax * 0.008 + up * 0.005))
        collar.orientation = simd_quatf(nr) * simd_quatf(from: SIMD3<Float>(0, 1, 0), to: ax)
        collar.scale = SIMD3<Float>(sn.x * k, sn.z, sn.x * k)
        entity.position = pos
        entity.orientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        entity.scale = SIMD3<Float>(repeating: gg)
    }
}
