// 어나더 스페이스 Gulls.swift(BeachGulls)를 그대로 가져옴 (0.13.6) — 모양·날갯짓·내려앉기·서 있기·날아오르기·장애물 비키기·
// 미리 계산해 RealityKit 에 맡기는 날기(두 겹으로 보이지 않게)까지 같음. 바뀐 것: 둥근 집 둘레 대신 어나더 팸 바닷가(곧은 물가)라
// 내려앉을 자리는 env.sand(), 내려오고 날아오르는 쪽은 바다 쪽(env.sea). 울음은 call 로. 팸도 2m 안이면 날아오름(others)
import Foundation
import UIKit
import RealityKit
import simd

/// 바다: 가까이 오는 검은머리갈매기 몇 마리 (멀리 도는 무리는 Scenery.addBirds 그대로).
/// 집 둘레 가까이(6~14m, 4~9m 높이)를 날다가, 바깥 쪽에서 낮게 내려와 가까운 모래사장(어느 방에서든 1.5m 넘게 밖)에 내려앉고,
/// 서서 고개를 돌리거나 몇 걸음 걷다가 다시 날아오름. 내가(2.5m)·블랭키씨가(2m) 다가오면 바로 날아오름.
/// 서 있는 모습은 사용자가 준 사진 기준: 흰 몸·가슴, 검은 두건 머리(흰 눈테), 붉은 부리·다리, 옅은 잿빛 접은 날개, 꼬리 너머로 검은 날개 끝.
/// 좌표는 세계(저장 좌표). 몸 길이 38cm, 날개 편 폭 1m
@MainActor
final class BeachGulls {
    let root = Entity()
    struct Env {
        let center: SIMD3<Float>                             // 걸을 수 있는 곳 가운데 (땅 높이)
        let ground: Float
        let inner: Float                                     // 걸을 수 있는 곳을 감싼 반지름 (나는 둘레를 이만큼 키움)
        let sea: SIMD3<Float>                                // 바다 쪽 (수평 단위 벡터) — 내려오고 날아오르는 쪽
        let free: @MainActor (SIMD3<Float>, Float) -> Bool   // 걸을 수 있는 곳에서 r m 넘게 밖 + 모래 위 + 파라솔 피함
        let sand: @MainActor () -> SIMD3<Float>                         // 내려앉을 만한 모래 자리 하나 (무작위, 땅 높이)
        let look: LookMode
        let light: SIMD3<Float>                              // 시간·날씨 빛 (밤에 하얗게 빛나 보이지 않게 — 블랭키씨와 같은 safe 0.45)
    }
    private enum State { case fly, approach, land, stand, takeoff }
    private final class Gull {
        let e = Entity()                                     // 몸 (머리 = -z)
        let wingsUp = Entity()                               // 편 날개 둘 (날 때)
        let wingL = Entity(), wingR = Entity()
        let handL = Entity(), handR = Entity()               // 날개 바깥쪽(손목부터 끝) — 날갯짓 때 살짝 늦게 따라와 휘어짐
        let folded = Entity()                                // 접은 날개 (설 때)
        let legs = Entity()
        let head = Entity()
        var state: State = .fly
        var p = SIMD3<Float>(0, 0, 0)
        var v = SIMD3<Float>(0, 0, 0)
        var yaw: Float = 0, bank: Float = 0, pitch: Float = 0
        var orbitA: Float = 0, orbitR: Float = 10, orbitH: Float = 6, orbitDir: Float = 1
        var spot = SIMD3<Float>(0, 0, 0)                      // 내려앉을 자리
        var entry = SIMD3<Float>(0, 0, 0)                     // 내려오기 시작할 자리 (바깥 쪽 위)
        var timer: Float = 0
        var flapPh: Float = 0
        var flapAmp: Float = 0.6                             // 바라는 날갯짓 크기
        var amp: Float = 0.3                                 // 지금 날갯짓 크기 (바라는 크기로 천천히 — 갑자기 바뀌면 딱딱해 보임)
        var rate: Float = 10                                 // 지금 날갯짓 빠르기 (rad/s)
        var landT: Float = 9                                 // 내려앉은 뒤 지난 시간 (날개 접기)
        var headYaw: Float = 0, headWant: Float = 0
        var walkTo: SIMD3<Float>?
        var phase: Float = 0
        var callT: Float = Float.random(in: 3...12)
        var glideT: Float = 0
        var segEnd: Float = -1                               // 지금 맡긴 나는 애니메이션이 끝나는 때 (그 전엔 보이는 새가 계산보다 뒤에 있음)
        static let wrist = SIMD3<Float>(0.2, 0.01, 0)
    }
    private var gulls: [Gull] = []
    private let env: Env
    private var t: Float = 0
    var viewer: SIMD3<Float>?
    var others: [SIMD3<Float>] = []                          // 블랭키씨·팸 자리 (2m 안이면 날아오름)
    /// 울음 소리 내기 (이름, 자리, 크기 dB) — WalkEnv 가 걷는 곳 소리 길로 냄
    var call: ((String, SIMD3<Float>, Double) -> Void)?
    /// 비켜 날 것 (RoomWorld.flyCaps·flyBlobs): 나무 줄기, 야자 잎·나무 수관·바위·텐트 덩어리 — 0.5.62는 나무를 뚫고 지나갔음
    var caps: [(SIMD3<Float>, SIMD3<Float>, Float)] = []
    var blobs: [(SIMD3<Float>, Float, Float)] = []

    /// q에서 가장 가까운 장애물까지 거리(안이면 음수)와 바깥쪽 방향
    private func clearance(_ q: SIMD3<Float>) -> (Float, SIMD3<Float>) {
        var best: Float = 1e9
        var n = SIMD3<Float>(0, 1, 0)
        for (a, b, r) in caps {
            let ab = b - a
            let k = max(0, min(1, simd_dot(q - a, ab) / max(1e-4, simd_length_squared(ab))))
            let v = q - (a + ab * k)
            let l = simd_length(v)
            if l - r < best { best = l - r; n = l > 1e-4 ? v / l : SIMD3<Float>(1, 0, 0) }
        }
        for (c, rx, ry) in blobs {
            let d = q - c
            let sc = SIMD3<Float>(d.x / rx, d.y / ry, d.z / rx)
            let l = simd_length(sc)
            let sd = (l - 1) * min(rx, ry)                                // 타원 둘레까지 (짧은 반지름 기준 — 조금 일찍 비킴)
            if sd < best {
                best = sd
                let gr = SIMD3<Float>(d.x / (rx * rx), d.y / (ry * ry), d.z / (rx * rx))
                n = simd_length(gr) > 1e-6 ? simd_normalize(gr) : SIMD3<Float>(0, 1, 0)
            }
        }
        return (best, n)
    }

    /// a→b 곧은 길이 장애물에서 m 넘게 떨어져 있는지
    private func pathClear(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ m: Float) -> Bool {
        let n = max(2, Int(simd_distance(a, b) / 0.4))
        for i in 0...n where clearance(a + (b - a) * (Float(i) / Float(n))).0 < m { return false }
        return true
    }
    /// 지금 보이는 자리 (해파리가 비켜 가게)
    var positions: [SIMD3<Float>] { gulls.map { $0.e.position(relativeTo: root) } }

    init(_ env: Env, count: Int) {
        self.env = env
        let line = env.look == .line
        func mat(_ c: SIMD3<Float>) -> RealityKit.Material { line ? (c.x < 0.3 ? BKInk.line : BKInk.paper(0)) : UnlitMaterial(color: BKTex.color(c * BKTex.safe(env.light, min: 0.45))) }
        let white = mat([0.96, 0.96, 0.95]), grey = mat([0.76, 0.78, 0.8]), black = mat([0.07, 0.07, 0.08]), red = mat([0.62, 0.12, 0.1])
        func ell(_ r: SIMD3<Float>, _ m: RealityKit.Material, at p: SIMD3<Float>, rot: simd_quatf = simd_quatf(angle: 0, axis: [0, 1, 0]), to parent: Entity) {
            let e = ModelEntity(mesh: .generateSphere(radius: 1), materials: [m])
            e.scale = r
            e.position = p
            e.orientation = rot
            parent.addChild(e)
        }
        // 안쪽 날개(어깨~손목 0.2m)와 바깥 날개(손목 기준 좌표: 잿빛 + 검은 끝)
        func wingMesh(_ part: Int) -> MeshResource? {
            var g = BKGeo()
            let h = SIMD3<Float>(0.2, 0.01, 0)
            switch part {
            case 0: g.quad(SIMD3<Float>(0.03, 0, -0.06), SIMD3<Float>(0.2, 0.01, -0.07), SIMD3<Float>(0.2, 0.01, 0.07), SIMD3<Float>(0.03, 0, 0.08), .zero, .zero, .zero, .zero)
            case 1: g.quad(SIMD3<Float>(0.2, 0.01, -0.07) - h, SIMD3<Float>(0.36, 0.0, -0.05) - h, SIMD3<Float>(0.36, 0.0, 0.05) - h, SIMD3<Float>(0.2, 0.01, 0.07) - h, .zero, .zero, .zero, .zero)
            default: g.quad(SIMD3<Float>(0.36, 0.0, -0.05) - h, SIMD3<Float>(0.5, -0.01, -0.01) - h, SIMD3<Float>(0.49, -0.01, 0.02) - h, SIMD3<Float>(0.36, 0.0, 0.05) - h, .zero, .zero, .zero, .zero)
            }
            return g.mesh(["gullWingIn", "gullWingHand", "gullWingTip"][part])
        }
        let wIn = wingMesh(0), wHand = wingMesh(1), wTip = wingMesh(2)
        for i in 0..<count {
            let gl = Gull()
            // 몸: 흰 몸통(가슴이 둥글게), 꼬리 쪽으로 가늘게
            ell([0.055, 0.058, 0.13], white, at: [0, 0, 0], to: gl.e)
            ell([0.035, 0.03, 0.07], white, at: [0, 0.008, 0.11], to: gl.e)
            // 가슴·목: 몸에서 머리까지 매끈하게 이어 올라감 (0.5.55는 머리 밑에 따로 붙인 흰 목이 불룩하게 보였음)
            ell([0.047, 0.046, 0.06], white, at: [0, 0.022, -0.075], to: gl.e)
            // 머리: 검은 두건이 목 위까지 넉넉히 덮음 (사진처럼) + 흰 눈테 + 짙은 부리
            gl.head.position = [0, 0.07, -0.1]
            gl.e.addChild(gl.head)
            ell([0.034, 0.034, 0.042], black, at: [0, 0, 0], to: gl.head)
            ell([0.039, 0.032, 0.04], black, at: [0, -0.03, 0.008], to: gl.head)
            for s: Float in [1, -1] {
                ell([0.004, 0.006, 0.006], white, at: [s * 0.029, 0.008, -0.014], to: gl.head)   // 눈 둘레 흰 테
                ell([0.002, 0.003, 0.003], black, at: [s * 0.0325, 0.008, -0.014], to: gl.head)
            }
            let bill = ModelEntity(mesh: .generateCone(height: 0.038, radius: 0.0055), materials: [mat([0.22, 0.06, 0.06])])
            bill.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            bill.position = [0, -0.004, -0.058]
            gl.head.addChild(bill)
            // 접은 날개: 옅은 잿빛이 등을 덮고 꼬리 너머로 검은 날개 끝
            for s: Float in [1, -1] {
                ell([0.03, 0.03, 0.14], grey, at: [s * 0.042, 0.025, 0.04], rot: simd_quatf(angle: s * 0.08, axis: [0, 1, 0]), to: gl.folded)
                ell([0.013, 0.01, 0.08], black, at: [s * 0.018, 0.03, 0.2], rot: simd_quatf(angle: s * 0.05, axis: [0, 1, 0]) * simd_quatf(angle: -0.12, axis: [1, 0, 0]), to: gl.folded)
            }
            gl.e.addChild(gl.folded)
            // 다리 (붉은 갈색) + 발
            for s: Float in [1, -1] {
                let leg = ModelEntity(mesh: .generateCylinder(height: 0.075, radius: 0.0045), materials: [red])
                leg.position = [s * 0.018, -0.075, 0.0]
                gl.legs.addChild(leg)
                ell([0.013, 0.003, 0.02], red, at: [s * 0.018, -0.112, -0.008], to: gl.legs)
            }
            gl.e.addChild(gl.legs)
            // 편 날개 (오른쪽 = +x, 왼쪽은 거울)
            for (w, hd, s) in [(gl.wingR, gl.handR, Float(1)), (gl.wingL, gl.handL, Float(-1))] {
                if let m = wIn { w.addChild(ModelEntity(mesh: m, materials: [grey])) }
                if let m = wHand { hd.addChild(ModelEntity(mesh: m, materials: [grey])) }
                if let m = wTip { hd.addChild(ModelEntity(mesh: m, materials: [black])) }
                hd.position = Gull.wrist
                w.addChild(hd)
                w.scale = [s, 1, 1]
                w.position = [s * 0.02, 0.03, -0.01]
                gl.wingsUp.addChild(w)
            }
            gl.e.addChild(gl.wingsUp)
            if line { for case let m as ModelEntity in gl.e.children { BKInk.hull(m, width: 0.004) } }
            gl.orbitA = Float(i) / Float(max(1, count)) * 2 * .pi + Float.random(in: 0...1)
            gl.orbitR = Float.random(in: 6...13) + env.inner * 0.5
            gl.orbitH = Float.random(in: 4.5...8.5)
            gl.orbitDir = Bool.random() ? 1 : -1
            gl.phase = Float.random(in: 0...10)
            gl.p = orbitPoint(gl)
            gl.timer = Float.random(in: 6...20)
            gl.e.position = gl.p
            root.addChild(gl.e)
            gulls.append(gl)
        }
    }

    private func orbitPoint(_ g: Gull) -> SIMD3<Float> {
        SIMD3<Float>(env.center.x + cos(g.orbitA) * g.orbitR, env.ground + g.orbitH + 0.8 * sin(g.orbitA * 2 + g.phase), env.center.z + sin(g.orbitA) * g.orbitR)
    }

    /// 내려앉을 모래사장 자리: 집 둘레 inner~outer, 어느 방에서든 1.5m 넘게 밖, 다른 갈매기와 1m 넘게
    private func pickSpot(_ g: Gull) -> SIMD3<Float>? {
        for _ in 0..<16 {
            let q = env.sand()
            guard env.free(q, 1.5) else { continue }
            if gulls.contains(where: { $0 !== g && $0.state != .fly && simd_distance($0.spot, q) < 1 }) { continue }
            if let me = viewer, simd_distance(SIMD2<Float>(me.x, me.z), SIMD2<Float>(q.x, q.z)) < 3 { continue }
            if others.contains(where: { simd_distance(SIMD2<Float>($0.x, $0.z), SIMD2<Float>(q.x, q.z)) < 3 }) { continue }
            // 내려앉는 자리 둘레·내려오는 길(바깥 위 → 자리)에 나무·바위가 없게
            let stand = q + SIMD3<Float>(0, 0.3, 0)
            guard clearance(stand).0 > 1.3, clearance(entryFor(q)).0 > 1.2, pathClear(entryFor(q), stand, 0.7) else { continue }
            return q
        }
        return nil
    }

    private func entryFor(_ s: SIMD3<Float>) -> SIMD3<Float> {
        return s + env.sea * 7 + SIMD3<Float>(0, 3.5, 0)                 // 바다 쪽 위에서 뭍 쪽을 보며 내려옴 (걸을 수 있는 곳 위를 지나지 않게)
    }

    private func steer(_ g: Gull, to target: SIMD3<Float>, speed: Float, turn: Float, _ dt: Float) {
        let d = target - g.p
        var want = simd_length(d) > 0.01 ? simd_normalize(d) * speed : .zero
        // 앞을 내다보며(지금·0.6초·1.2초 뒤 자리) 나무·바위에 가까우면 바깥(옆·위)으로 비켜 돎.
        // 내려앉는 자리 가까이선 비키는 거리를 줄여 자리 앞에서 맴돌지 않게 (자리는 이미 1.3m 넘게 비어 있음)
        let m = min(1.4, max(0.3, simd_length(d) * 0.8))
        for la: Float in [0, 0.6, 1.2] {
            let (sd, n) = clearance(g.p + g.v * la)
            if sd < m {
                let k = (m - sd) / m
                want += n * speed * 1.6 * k
                // 옆으로도 돌아 감 (정면으로 다가가면 밀어내는 힘만으론 그 앞에 멈춰 버림): 지금 나는 쪽에 가까운 옆
                var side = simd_cross(SIMD3<Float>(0, 1, 0), n)
                if simd_length(side) > 1e-3 {
                    side = simd_normalize(side)
                    if simd_dot(side, g.v) < 0 { side = -side }
                    want += side * speed * 1.2 * k
                }
            }
        }
        let wl = simd_length(want)
        if wl > speed * 1.25 { want *= speed * 1.25 / wl }
        g.v += (want - g.v) * min(1, dt * turn)
        g.p += g.v * dt
        // 그래도 안으로 들어가면 밖으로 밀어 냄 (뚫고 지나가지 않게)
        let (sd0, n0) = clearance(g.p)
        if sd0 < 0.25 {
            g.p += n0 * (0.25 - sd0)
            let vn = simd_dot(g.v, n0)
            if vn < 0 { g.v -= n0 * vn }
        }
    }

    private func step(_ g: Gull, _ dt: Float) {
        g.timer -= dt
        let flying = g.state != .stand
        switch g.state {
        case .fly:
            // 바닷바람을 타고 천천히 미끄러지듯(3m/s, 날갯짓은 가끔 느리게) — 화면이 초당 45번만 바뀌면 빠르게 지나는 것은 두 겹으로 보이므로
            // 눈으로 따라가도 한 장면 사이 움직임이 작게 (해파리·요트가 겹쳐 보이지 않는 것과 같은 까닭)
            g.orbitA += g.orbitDir * dt * 3.0 / max(4, g.orbitR)
            steer(g, to: orbitPoint(g), speed: 3.0, turn: 1.2, dt)
            g.glideT += dt
            g.flapAmp = sin(g.glideT * 0.35 + g.phase) > 0.1 ? 0.03 : 0.5               // 미끄러지다 몇 번 날갯짓 (크기는 천천히 바뀜)
            if g.timer <= 0 {
                if let s = pickSpot(g) {
                    g.spot = s
                    g.entry = entryFor(s)
                    g.state = .approach
                } else { g.timer = 5 }
            }
        case .approach:
            steer(g, to: g.entry, speed: 3.0, turn: 1.2, dt)
            g.flapAmp = 0.12                                                            // 거의 미끄러지며 내려옴
            if simd_distance(g.p, g.entry) < 1.2 { g.state = .land; g.timer = 0 }
            else if g.timer < -25 { g.state = .fly; g.timer = Float.random(in: 8...20) }     // 비켜 도느라 못 닿으면 다음에
        case .land:
            // 미끄러지듯 내려오다(점점 느리게), 2m 앞에서 몸을 세우고 날개를 크게 저어 멈추며 다리를 내림
            // (0.5.60은 내려앉는 중에 속도가 5m/s까지 빨라졌다 줄었음)
            let to = g.spot + SIMD3<Float>(0, 0.115, 0) - g.p
            let dist = simd_length(to)
            let sp = min(3.0, 0.15 + dist * 0.9)                                        // 땅에 닿을 땐 0.4m/s쯤
            steer(g, to: g.spot + SIMD3<Float>(0, 0.115, 0), speed: sp, turn: 3.0, dt)
            g.flapAmp = dist < 2 ? 0.85 : 0.1
            if g.timer < -20 && dist > 1 { g.state = .fly; g.timer = Float.random(in: 8...20) }   // 비켜 도느라 못 내리면 다시 날기
            if dist < 0.05 {
                g.p = g.spot + SIMD3<Float>(0, 0.115, 0)
                g.v = .zero
                g.state = .stand
                g.landT = 0
                g.timer = Float.random(in: 10...28)
            }
        case .stand:
            // 서서 고개를 돌리고, 가끔 몇 걸음
            g.landT += dt
            if abs(g.headYaw - g.headWant) < 0.05 && Float.random(in: 0...1) < dt * 0.5 { g.headWant = Float.random(in: -0.9...0.9) }
            g.headYaw += (g.headWant - g.headYaw) * min(1, dt * 5)
            if g.walkTo == nil && Float.random(in: 0...1) < dt * 0.12 {
                let a = Float.random(in: 0...(2 * .pi))
                let q = g.p + SIMD3<Float>(cos(a), 0, sin(a)) * Float.random(in: 0.2...0.5)
                if env.free(SIMD3<Float>(q.x, env.ground, q.z), 1.5) { g.walkTo = q }
            }
            if let w = g.walkTo {
                let d = w - g.p
                if simd_length(d) < 0.02 { g.walkTo = nil } else {
                    let want = atan2(-d.x, -d.z)
                    g.yaw += BK.adiff(want, g.yaw) * min(1, dt * 6)
                    g.p += simd_normalize(d) * min(simd_length(d), 0.35 * dt)
                    g.p.y = env.ground + 0.115 + 0.006 * abs(sin(t * 14))    // 걸음마다 살짝 오르내림
                }
            }
            var scared = false
            if let me = viewer, simd_distance(SIMD2<Float>(me.x, me.z), SIMD2<Float>(g.p.x, g.p.z)) < 2.5 { scared = true }
            if others.contains(where: { simd_distance(SIMD2<Float>($0.x, $0.z), SIMD2<Float>(g.p.x, g.p.z)) < 2 }) { scared = true }
            if g.timer <= 0 || scared {
                g.state = .takeoff
                if scared || Bool.random() { g.callT = 0.15 }                // 놀라 날아오르며 울음
                var out = env.sea
                // 바깥(물 쪽) 위로 날아오름 — 그 길에 나무·바위가 있으면 조금씩 옆으로 돌린 길, 다 막히면 곧장 높이
                g.entry = g.p + out * 2 + SIMD3<Float>(0, 6, 0)
                for da: Float in [0, 0.5, -0.5, 1, -1, 1.6, -1.6, 2.3, -2.3] {
                    let o = SIMD3<Float>(out.x * cos(da) - out.z * sin(da), 0, out.x * sin(da) + out.z * cos(da))
                    let e = g.p + o * 6 + SIMD3<Float>(0, 4, 0)
                    if pathClear(g.p + SIMD3<Float>(0, 0.3, 0), e, 0.6) { g.entry = e; out = o; break }
                }
                g.v = out * 0.5 + SIMD3<Float>(0, 1.2, 0)                  // 살짝 뛰어오르며
                g.amp = 0.95; g.flapAmp = 0.95
                g.flapPh = .pi / 2                                          // 날개를 높이 든 데서 첫 날갯짓
                g.headYaw = 0; g.headWant = 0
                g.timer = 0                                                 // 아래: 오래 못 닿으면 그냥 날기로
            }
        case .takeoff:
            steer(g, to: g.entry, speed: 3.2, turn: 1.5, dt)
            g.flapAmp = simd_distance(g.p, g.entry) > 2.5 ? 0.95 : 0.4                  // 힘차게 저어 오르다 높이 오르면 차분히
            if simd_distance(g.p, g.entry) < 1 || g.timer < -12 {
                g.state = .fly
                g.timer = Float.random(in: 12...35)
                // 지금 자리에서 가장 가까운 둘레 각도로 이어 돎
                g.orbitA = atan2(g.p.z - env.center.z, g.p.x - env.center.x)
            }
        }
        // 몸 방향: 나는 쪽(머리 = -z), 돌 때 기울임
        if flying, simd_length(SIMD2<Float>(g.v.x, g.v.z)) > 0.2 {
            let want = atan2(-g.v.x, -g.v.z)
            let dy = BK.adiff(want, g.yaw)
            g.yaw += dy * min(1, dt * 4)
            g.bank += (max(-0.6, min(0.6, -dy * 2)) - g.bank) * min(1, dt * 3)
            let climb = atan2(g.v.y, max(0.3, simd_length(SIMD2<Float>(g.v.x, g.v.z))))
            var wantP: Float = max(-0.35, min(0.45, climb * 0.6))
            if g.state == .land {
                // 멈출 때 몸을 세움 (가까울수록 더)
                let d = simd_length(g.spot + SIMD3<Float>(0, 0.115, 0) - g.p)
                if d < 2 { wantP = 0.15 + 0.5 * (1 - d / 2) }
            }
            g.pitch += (wantP - g.pitch) * min(1, dt * 3)
        } else if g.state == .land {
            g.pitch += (0.6 - g.pitch) * min(1, dt * 3)
        } else {
            g.bank *= max(0, 1 - dt * 4)
            g.pitch += (0.2 - g.pitch) * min(1, dt * 4)                        // 서면 가슴을 들고 꼬리를 내림 (사진처럼)
        }
        // 날갯짓: 크기와 빠르기 모두 천천히 바뀜 (0.5.61은 크기가 단번에 바뀌고 1초에 한 번뿐이라 딱딱했음).
        // 실제 갈매기처럼 저을 땐 1.6~2번/초, 멈추려 할 땐 조금 더 빨리, 미끄러질 땐 날개를 편 채 아주 살짝
        if flying {
            g.amp += (g.flapAmp - g.amp) * min(1, dt * 2.5)
            let wantRate: Float = g.flapAmp > 0.6 ? 12 : (g.flapAmp > 0.2 ? 10 : 3)
            g.rate += (wantRate - g.rate) * min(1, dt * 2)
            g.flapPh += dt * g.rate
        }
    }

    /// 지금 몸 자세 (세계 기준)·날개 각도
    private func pose(_ g: Gull) -> (Transform, Float) {
        let q = simd_quatf(angle: g.yaw, axis: [0, 1, 0]) * simd_quatf(angle: g.pitch, axis: [1, 0, 0]) * simd_quatf(angle: g.bank, axis: [0, 0, 1])
        // 날개를 내려칠 때 몸이 살짝 떠오름
        let bob: Float = g.state == .stand ? 0 : -0.012 * g.amp * cos(g.flapPh)
        return (Transform(scale: .one, rotation: q, translation: g.p + SIMD3<Float>(0, bob, 0)), g.amp * sin(g.flapPh) + 0.1)
    }

    /// 바깥 날개 각도: 안쪽보다 조금 늦게 따라와 날개가 휘어 보임, 미끄러질 땐 끝이 살짝 처짐
    private func handAngle(_ g: Gull) -> Float {
        0.55 * g.amp * sin(g.flapPh - 0.7) - 0.06
    }

    /// 보이는 모양을 지금 상태에 맞춤 (편 날개·접은 날개·다리)
    private func look(_ g: Gull, as st: State? = nil) {
        let state = st ?? g.state
        let flying = state != .stand
        // 내려앉은 뒤 0.7초: 편 날개를 위로 들었다가 몸 쪽으로 접어 넣음 (곧바로 접은 날개로 바뀌면 툭 바뀌어 보임)
        let folding = state == .stand && g.landT < 0.7
        g.wingsUp.isEnabled = flying || folding
        g.folded.isEnabled = !flying && g.landT > 0.45
        if folding {
            let k = g.landT / 0.7
            let up = 0.1 + 1.1 * sin(min(1, k * 2) * .pi / 2)
            let sx = 1 - 0.8 * max(0, (k - 0.45) / 0.55)
            for (w, hd, s) in [(g.wingR, g.handR, Float(1)), (g.wingL, g.handL, Float(-1))] {
                w.stopAllAnimations(); hd.stopAllAnimations()
                w.transform = Transform(scale: [s * sx, 1, 1], rotation: simd_quatf(angle: s * up, axis: [0, 0, 1]), translation: w.position)
                hd.transform = Transform(scale: .one, rotation: simd_quatf(angle: -0.9 * k, axis: [0, 0, 1]), translation: Gull.wrist)
            }
        }
        g.legs.isEnabled = state == .stand || state == .land
        g.head.orientation = simd_quatf(angle: flying ? 0 : g.headYaw, axis: [0, 1, 0]) * simd_quatf(angle: flying ? 0 : -g.pitch, axis: [1, 0, 0])
        g.legs.orientation = simd_quatf(angle: -g.pitch, axis: [1, 0, 0])            // 다리는 곧게 아래로
    }

    /// 나는 동안: 앞으로 최대 4초(또는 상태가 바뀔 때까지)를 1/60초 간격으로 미리 계산해 RealityKit 애니메이션으로 맡김 —
    /// RealityKit이 화면마다 그 사이를 이어 그리므로 앱 갱신이 45번/초여도 두 겹으로 보이지 않음 (먼 새 무리와 같은 방식, 기준서 5-0).
    /// 0.5.56은 앱 갱신마다 move(to:)를 다시 맡겨, 맡길 때마다 앞 움직임이 끊겨 새로 시작하며 그대로 두 겹이었음
    private func flySegment(_ g: Gull) {
        let fdt: Float = 1.0 / 60
        let st0 = g.state
        var body: [Transform] = [pose(g).0]
        var wr: [Transform] = [], wl: [Transform] = [], hf: [Transform] = []
        func wings(_ a: Float) {
            wr.append(Transform(scale: [1, 1, 1], rotation: simd_quatf(angle: a, axis: [0, 0, 1]), translation: g.wingR.position))
            wl.append(Transform(scale: [-1, 1, 1], rotation: simd_quatf(angle: -a, axis: [0, 0, 1]), translation: g.wingL.position))
            // 바깥 날개는 거울 비친 날개 안에 있으므로 양쪽 같은 각도
            hf.append(Transform(scale: .one, rotation: simd_quatf(angle: handAngle(g), axis: [0, 0, 1]), translation: Gull.wrist))
        }
        wings(pose(g).1)
        var n = 0
        while n < 240 {
            step(g, fdt)
            n += 1
            let (tr, a) = pose(g)
            body.append(tr); wings(a)
            if g.state != st0 { break }
        }
        let dur = Float(n) * fdt
        func play(_ e: Entity, _ fr: [Transform]) {
            let anim = SampledAnimation<Transform>(frames: fr, name: "gull", tweenMode: .linear, frameInterval: fdt, isAdditive: false,
                                                   bindTarget: .transform, fillMode: .forwards)
            if let r = try? AnimationResource.generate(with: anim) { e.playAnimation(r) }
        }
        look(g, as: st0)
        play(g.e, body); play(g.wingR, wr); play(g.wingL, wl); play(g.handR, hf); play(g.handL, hf)
        g.segEnd = t + dur
    }

    func tick(_ dt: Float) {
        guard dt > 0 else { return }
        t += dt
        for g in gulls {
            // 나는 애니메이션은 계산을 미리 끝까지 해 두므로, 끝나기 전엔 g.state·g.p가 보이는 새보다 앞서 있음.
            // 0.5.61은 내려앉기 계산이 끝나 'stand'가 되자 애니메이션이 막 시작된 새를 곧바로 땅 위 자리로 옮겨, 날다가 갑자기 바닥에 나타났음
            if t >= g.segEnd {
                if g.state == .stand {
                    // 서 있을 땐 느리게(고개 돌림·몇 걸음·날개 접기) — 매 화면 바로
                    step(g, dt)
                    if g.state == .stand {
                        g.e.stopAllAnimations()
                        g.e.transform = pose(g).0
                        look(g)
                    } else {
                        flySegment(g)                                        // 날아오름
                    }
                } else {
                    flySegment(g)
                }
            }
            // 울음: 날 때 가끔(5~18초), 날아오를 때 놀라서, 서 있을 땐 드물게. 들리되 거슬리지 않게 (그 자리에서, 멀수록 작게)
            g.callT -= dt
            if g.callT <= 0 {
                let flying = g.state != .stand
                g.callT = flying ? Float.random(in: 5...18) : Float.random(in: 20...45)
                call?("gull_call\(Int.random(in: 1...4))", g.e.position(relativeTo: root), flying ? -9 : -13)
            }
        }
    }
}
