import Foundation
import RealityKit
import UIKit
import simd

/// 가상 산책 중 길찾기: 저장한 공간의 걸을 수 있는 칸 + 가구 없는 곳만 (지금 좌표 → 저장 좌표로 바꿔 봄)
struct WalkNavMask: Sendable {
    let map: WalkMap
    let furn: [SIMD2<Int32>: Float]
    let fit: ASFit
    func ok(_ x: Float, _ z: Float) -> Bool {
        let sp = fit.toSaved(SIMD3<Float>(x, 0, z))
        let p = map.plane(SIMD2<Float>(sp.x, sp.z))
        guard map.walkable(p) else { return false }
        let k = SIMD2<Int32>(Int32((p.x / map.furnCell).rounded(.down)), Int32((p.y / map.furnCell).rounded(.down)))
        return (furn[k] ?? 0) < 0.04
    }
}

/// 가상 산책 한 번 (0.13.0): 공간 읽기 → 지금 방에 맞추기 → 들어가는 연출 → 산책 → 나오는 연출.
/// 맞추기: 직접 스캔한 공간은 그때 만든 공간 고정점으로, 아니면(또는 8초 안에 못 찾으면) 벽 모양 맞추기(어나더 스페이스 방식).
/// 높이는 고정점·벽이 아니라 지금 바닥 높이로 (어나더 스페이스 0.4.2 교훈).
@MainActor
final class WalkWorld {
    enum Phase { case loading, aligning, entering, on, leaving, done }
    let place: WalkPlace
    let spaceId: String
    weak var s: PlaySession?
    let root = Entity()                       // 저장 좌표 → 지금 좌표 (fit)
    private(set) var phase: Phase = .loading
    private(set) var map: WalkMap?
    private var alignMap: ASAlign.Map?
    private(set) var fit: ASFit?
    private(set) var env: WalkEnv?
    private(set) var note: String?
    private var t: Float = 0
    private var solving = false
    private var solveAt: Double = 0, pinWaitFrom: Double = 0, refineAt: Double = 0
    private(set) var envOpacity: Float = 0
    private var fx: ScanFX?
    private var doors: [(closed: Bool, ev: Float, at: Double)] = []
    private let circle = Entity()
    private var circleK: Float = 0
    var manualWindow = false
    private var amb: [Entity] = []
    private var ambPool: [AmbientEntry] = []
    private var ambAt: Double = 0
    private let seed = UInt64.random(in: 1...UInt64.max)

    init(place: WalkPlace, spaceId: String, session: PlaySession) {
        self.place = place
        self.spaceId = spaceId
        s = session
        root.isEnabled = false
        // 현실 원: 가림 원판(뒤의 가상을 지워 현실이 보임) + 가는 빛 테
        let occ = MeshResource.generatePlane(width: 0.6, height: 0.6, cornerRadius: 0.3)
        let disc = ModelEntity(mesh: occ, materials: [OcclusionMaterial()])
        circle.addChild(disc)
        if let rm = Geo.lathe(Prop.ringProfile(R: 0.302, r: 0.0035), seg: 64) {
            let ring = ModelEntity(mesh: rm, materials: [UnlitMaterial(color: UIColor(white: 1, alpha: 1))])
            ring.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
            circle.addChild(ring)
        }
        circle.isEnabled = false
        session.root.addChild(circle)
    }

    /// 들어가는 연출이 끝나 가상 환경이 다 보이는 중
    var hidesReal: Bool { phase == .on || ((phase == .entering || phase == .leaving) && envOpacity > 0.5) }
    var navMask: WalkNavMask? {
        guard let m = map, let f = fit, phase == .entering || phase == .on else { return nil }
        return WalkNavMask(map: m, furn: furnCache, fit: f)
    }
    private var furnCache: [SIMD2<Int32>: Float] = [:]

    func start() {
        let id = spaceId
        note = "산책 공간을 읽는 중…"
        Task {
            let r = await Task.detached(priority: .utility) { () -> (WalkMap, [UInt8], ASAlign.Map?)? in
                guard let r = WalkStore.load(id) else { return nil }
                let m = r.0, k = r.1
                let am = k.isEmpty ? nil : ASAlign.map(m.asSpace, kind: k)
                return (m, k, am)
            }.value
            guard let r else { note = "산책 공간을 읽지 못했어요 — 설정 > 산책 공간에서 다시 스캔하거나 가져와 주세요"; phase = .done; return }
            map = r.0
            alignMap = r.2
            furnCache = r.0.furnMap
            phase = .aligning
            pinWaitFrom = CACurrentMediaTime()
            note = "공간을 맞추는 중…"
        }
    }

    /// 나가기 (나오는 연출 뒤 done)
    func leave() {
        switch phase {
        case .loading, .aligning: phase = .done
        case .entering, .on:
            phase = .leaving
            t = 0
            startFX()
            WalkWorld.sfx("scan", in: root, at: headSaved, gain: -10)
            fadeAmbience()
        default: break
        }
    }

    func remove() {
        root.removeFromParent()
        circle.removeFromParent()
        for e in amb { e.removeFromParent() }
        amb.removeAll()
        WTex.release()
    }

    private var head: simd_float4x4?
    private var headSaved: SIMD3<Float> { guard let h = head, let f = fit else { return .zero }; return f.toSaved(simd_make_float3(h.columns.3)) }

    // MARK: 매 화면
    func tick(_ dt: Float) {
        guard let s else { return }
        head = s.room.head()
        let now = CACurrentMediaTime()
        switch phase {
        case .loading, .done: break
        case .aligning: align(now)
        case .entering:
            t += dt
            fx?.tick(t)
            envOpacity = smooth((t - ScanFX.reveal) / 1.0)
            if t >= ScanFX.reveal && env?.root.parent == nil, let e = env { root.addChild(e.root) }
            applyOpacity()
            if t > ScanFX.reveal + 1.1 && (fx?.done(t) ?? true) {
                phase = .on
                fx?.root.removeFromParent(); fx = nil
                note = nil
            }
            if t > ScanFX.reveal && amb.isEmpty { startAmbience() }
        case .on:
            if now > refineAt { refineAt = now + 10; refine() }
        case .leaving:
            t += dt
            fx?.tick(t)
            envOpacity = 1 - smooth((t - 0.3) / 1.0)
            applyOpacity()
            if t > 1.4 && (fx?.done(t) ?? true) {
                phase = .done
                fx?.root.removeFromParent(); fx = nil
            }
        }
        // 바닥 높이는 늘 지금 바닥에 맞춤
        if var f = fit, let m = map, let fy = s.room.floorY, abs(f.y - (fy - m.floorY)) > 0.003 {
            f.y = fy - m.floorY
            setFit(f)
        }
        if phase == .on || phase == .entering || phase == .leaving {
            env?.tick(dt, now: now) { [weak self] name, p, g in
                guard let self else { return }
                WalkWorld.sfx(name, in: self.root, at: p, gain: g)
            }
            doorsTick(dt, now: now)
            ambienceTick(now)
        }
        circleTick(dt)
    }

    private func smooth(_ x: Float) -> Float { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }

    private func applyOpacity() {
        guard let e = env?.root else { return }
        e.isEnabled = envOpacity > 0.001
        if envOpacity >= 0.999 { if e.components[OpacityComponent.self] != nil { e.components.remove(OpacityComponent.self) } }
        else { e.components.set(OpacityComponent(opacity: max(0, envOpacity))) }
    }

    private func setFit(_ f: ASFit) {
        fit = f
        root.transform = Transform(scale: SIMD3<Float>(repeating: 1), rotation: simd_quatf(angle: f.yaw, axis: SIMD3<Float>(0, 1, 0)), translation: f.translation)
        root.isEnabled = true
    }

    // MARK: 맞추기
    private func align(_ now: Double) {
        guard let s, let m = map, !solving else { return }
        // ① 직접 스캔한 공간: 그때 만든 고정점을 찾으면 바로
        if !m.pins.isEmpty {
            var got: [(SIMD2<Float>, SIMD2<Float>, Float)] = []         // (저장 xz, 지금 xz, x축 각 차)
            for p in m.pins {
                guard let cur = s.walkAnchorM[p.id], p.m.count == 16 else { continue }
                let ms = simd_float4x4(SIMD4<Float>(p.m[0], p.m[1], p.m[2], p.m[3]), SIMD4<Float>(p.m[4], p.m[5], p.m[6], p.m[7]),
                                       SIMD4<Float>(p.m[8], p.m[9], p.m[10], p.m[11]), SIMD4<Float>(p.m[12], p.m[13], p.m[14], p.m[15]))
                let T = cur * ms.inverse
                got.append((SIMD2<Float>(ms.columns.3.x, ms.columns.3.z), SIMD2<Float>(cur.columns.3.x, cur.columns.3.z), atan2(T.columns.0.z, T.columns.0.x)))
            }
            if !got.isEmpty {
                var f = ASFit()
                if got.count >= 2 {
                    // 위에서 본 점 맞춤: 회전 = atan2(Σcross, Σdot), 이동 = 무게중심 차
                    let cs = got.reduce(SIMD2<Float>(0, 0)) { $0 + $1.0 } / Float(got.count), cc = got.reduce(SIMD2<Float>(0, 0)) { $0 + $1.1 } / Float(got.count)
                    var sc: Float = 0, sd: Float = 0
                    for g in got { let a = g.0 - cs, b = g.1 - cc; sc += a.x * b.y - a.y * b.x; sd += simd_dot(a, b) }
                    let th = atan2(sc, sd)
                    f.c = cos(th); f.s = sin(th)
                    f.t = cc - SIMD2<Float>(f.c * cs.x - f.s * cs.y, f.s * cs.x + f.c * cs.y)
                } else {
                    let th = got[0].2
                    f.c = cos(th); f.s = sin(th)
                    let a = got[0].0
                    f.t = got[0].1 - SIMD2<Float>(f.c * a.x - f.s * a.y, f.s * a.x + f.c * a.y)
                }
                f.y = (s.room.floorY ?? m.floorY) - m.floorY
                accept(f)
                return
            }
            if now - pinWaitFrom < 8 { return }
        }
        // ② 벽 모양 맞추기 (3초마다, 메인 밖에서)
        guard let am = alignMap, now > solveAt else {
            if alignMap == nil && (m.pins.isEmpty || now - pinWaitFrom > 8) { note = "이 공간은 맞출 벽 정보가 없어요 — 다시 스캔해 주세요" }
            return
        }
        solveAt = now + 3
        solving = true
        let copies = s.room.meshCopies()
        let eye = head.map { $0.columns.3.y } ?? 1.6
        let fy = s.room.floorY
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> (ASFit?, Int) in
                var tris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt8)] = []
                for c in copies { tris += c.tris }
                let live = ASAlign.live(triangles: tris)
                return (ASAlign.solve(am, live, liveFloorFallback: eye - 1.6)?.fit, live.pts.count)
            }.value
            solving = false
            guard phase == .aligning else { return }
            if var f = r.0 {
                if let fy { f.y = fy - m.floorY }
                accept(f)
                return
            }
            // 무엇을 하면 되는지 숫자로 (0.13.4): 벽이 모자라면 벽을, 충분한데 못 정하면 다른 벽 쪽을 보게
            let waited = Int(now - pinWaitFrom)
            if r.1 < 150 {
                note = "벽을 찾는 중 — 지금까지 본 벽 \(r.1)/150칸. 방의 벽들을 하나씩 천천히 바라봐 주세요"
            } else {
                note = "벽은 충분한데(\(r.1)칸) 저장된 공간과 아직 딱 맞는 자리를 못 찾았어요 — 다른 쪽 벽과 모서리도 바라봐 주세요"
            }
            if waited > 40 { note! += ". 계속 안 되면 설정 > 산책 공간 > 공간 스캔하기로 어나더 팸에서 직접 스캔해 주세요" }
        }
    }

    private func accept(_ f: ASFit) {
        guard let m = map else { return }
        setFit(f)
        env = WalkEnv(map: m, place: place, seed: seed, hour: s?.hour ?? 14)
        doors = m.doors.map { d in (closed: d.glass, ev: Float(0), at: Double(0)) }
        phase = .entering
        t = 0
        note = nil
        startFX()
        WalkWorld.sfx("scan", in: root, at: headSaved, gain: -8)
    }

    /// 산책 중 다듬기: 벽 맞추기를 다시 해서 작은 차이(30cm·0.1rad 안)는 30%씩 섞음, 큰 차이는 무시 (공간이 튀지 않게)
    private func refine() {
        guard let s, let am = alignMap, let m = map, let cur = fit, !solving, m.pins.isEmpty else { return }
        solving = true
        let copies = s.room.meshCopies()
        let eye = head.map { $0.columns.3.y } ?? 1.6
        Task {
            let r = await Task.detached(priority: .utility) { () -> ASFit? in
                var tris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt8)] = []
                for c in copies { tris += c.tris }
                return ASAlign.solve(am, ASAlign.live(triangles: tris), liveFloorFallback: eye - 1.6)?.fit
            }.value
            solving = false
            guard var f = r, phase == .on else { return }
            f.y = cur.y
            let da = abs(atan2(f.s * cur.c - f.c * cur.s, f.c * cur.c + f.s * cur.s))
            let dd = simd_distance(f.t, cur.t)
            guard dd < 0.3, da < 0.1, dd > 0.04 || da > 0.015 else { return }
            var g = cur
            let a0 = atan2(cur.s, cur.c), a1 = atan2(f.s, f.c)
            var d = a1 - a0
            while d > .pi { d -= 2 * .pi }
            while d < -.pi { d += 2 * .pi }
            let a = a0 + d * 0.3
            g.c = cos(a); g.s = sin(a)
            g.t = cur.t + (f.t - cur.t) * 0.3
            setFit(g)
        }
    }

    // MARK: 들어가고 나오는 연출
    private func startFX() {
        guard let m = map else { return }
        fx?.root.removeFromParent()
        let hp = headSaved
        let f = ScanFX(map: m, head: m.plane(SIMD2<Float>(hp.x, hp.z)))
        root.addChild(f.root)
        fx = f
    }

    // MARK: 문
    /// 문 자리(어나더 스페이스에서 가져온 공간)마다 그물이 문 면을 얼마나 막는지 봄: 55% 넘게 1초 → 닫힘, 25% 밑 1.5초 → 열림.
    /// 통창·유리문은 센서에 안 잡혀 늘 닫힘. 닫힌 문 1.3m 안에서 그쪽을 보면 현실 원
    private var doorAt: Double = 0
    private var doorWant: SIMD3<Float>?
    private func doorsTick(_ dt: Float, now: Double) {
        guard let s, let m = map, let f = fit, let h = head else { doorWant = nil; return }
        let hp = simd_make_float3(h.columns.3)
        var look = -simd_make_float3(h.columns.2); look.y = 0
        if simd_length(look) > 1e-3 { look = simd_normalize(look) }
        let check = now > doorAt
        if check { doorAt = now + 0.25 }
        var want: SIMD3<Float>?
        let fy = s.room.floorY ?? (hp.y - 1.6)
        for (i, d) in m.doors.enumerated() where i < doors.count {
            let a = f.toCurrent(SIMD3<Float>(m.flat(d.a).x, 0, m.flat(d.a).y)), b = f.toCurrent(SIMD3<Float>(m.flat(d.b).x, 0, m.flat(d.b).y))
            let c = (a + b) / 2
            let dist = simd_distance(SIMD2<Float>(c.x, c.z), SIMD2<Float>(hp.x, hp.z))
            if check && !d.glass && dist < 2.5 {
                let ab = SIMD2<Float>(b.x - a.x, b.z - a.z), len = simd_length(ab)
                if len > 0.2 {
                    let dir = ab / len, nrm = SIMD2<Float>(-dir.y, dir.x)
                    let cols = max(1, Int(len / 0.1)), rows = 16
                    var hit = Set<Int>()
                    for p in s.room.meshPoints(near: SIMD3<Float>(c.x, fy + 1, c.z), r: len / 2 + 1.0) {
                        let rel = SIMD2<Float>(p.x - a.x, p.z - a.z)
                        let al = simd_dot(rel, dir), off = abs(simd_dot(rel, nrm)), hh = p.y - fy
                        guard al > 0.05, al < len - 0.05, off < 0.08, hh > 0.3, hh < 1.9 else { continue }
                        hit.insert(min(rows - 1, Int((hh - 0.3) / 0.1)) * cols + min(cols - 1, Int(al / 0.1)))
                    }
                    let ratio = Float(hit.count) / Float(cols * rows)
                    var st = doors[i]
                    if !st.closed && ratio > 0.55 { st.ev += 0.25; if st.ev >= 1 { st.closed = true; st.ev = 0 } }
                    else if st.closed && ratio < 0.25 { st.ev += 0.25; if st.ev >= 1.5 { st.closed = false; st.ev = 0 } }
                    else { st.ev = 0 }
                    doors[i] = st
                }
            }
            let closed = d.glass || doors[i].closed
            if closed && dist < 1.3 {
                let to = SIMD3<Float>(c.x - hp.x, 0, c.z - hp.z)
                if simd_length(to) < 1e-3 || simd_dot(simd_normalize(to), look) > 0.45 {
                    want = SIMD3<Float>(c.x, hp.y - 0.15, c.z)
                }
            }
        }
        doorWant = want
    }

    private func circleTick(_ dt: Float) {
        guard let h = head else { return }
        let hp = simd_make_float3(h.columns.3)
        let look = simd_normalize(-simd_make_float3(h.columns.2))
        let on = (phase == .on || phase == .entering) && (manualWindow || doorWant != nil)
        circleK += ((on ? 1 : 0) - circleK) * min(1, dt * 6)
        circle.isEnabled = circleK > 0.02
        guard circle.isEnabled else { return }
        var dir = look
        if !manualWindow, let w = doorWant { let d = w - hp; if simd_length(d) > 1e-3 { dir = simd_normalize(d) } }
        let p = hp + dir * 0.55
        circle.position = p
        circle.orientation = simd_quatf(from: SIMD3<Float>(0, 0, 1), to: -dir)
        circle.scale = SIMD3<Float>(repeating: max(0.01, circleK))
    }

    // MARK: 소리
    private func startAmbience() {
        guard let s else { return }
        let time: String
        switch s.hour {
        case 5..<7: time = "dawn"
        case 7..<11: time = "morning"
        case 11..<17: time = "afternoon"
        case 17..<19.5: time = "dusk"
        default: time = "night"
        }
        let places = place.ambient
        let holder = Entity()
        holder.components.set(ChannelAudioComponent())
        s.root.addChild(holder)
        amb.append(holder)
        Task {
            let lib = AmbientLibrary.shared
            guard await lib.load() else { return }
            var bed: AmbientEntry?
            for p in places { if let b = await lib.bed(p, time) { bed = b; break } }
            for p in places { let pool = await lib.eventPool(p, "clear", time); if !pool.isEmpty { ambPool = pool; break } }
            guard let bed, let u = await lib.loopFile(bed), phase == .entering || phase == .on else { return }
            let cfg = AudioFileResource.Configuration(loadingStrategy: .stream, shouldLoop: true)
            guard let r = try? AudioFileResource.load(contentsOf: u, withName: nil, configuration: cfg) else { return }
            let c = holder.playAudio(r)
            c.gain = -60
            c.fade(to: -4, duration: 2.5)
        }
        ambAt = CACurrentMediaTime() + Double.random(in: 6...14)
    }

    private func ambienceTick(_ now: Double) {
        guard phase == .on, now > ambAt, let e = ambPool.randomElement(), let s, let h = head else { return }
        ambAt = now + Double.random(in: 9...22)
        let hp = simd_make_float3(h.columns.3)
        let a = Float.random(in: 0...(2 * .pi)), d = Float.random(in: 8...25)
        let p = hp + SIMD3<Float>(cos(a) * d, Float.random(in: 0...4), sin(a) * d)
        Task {
            guard let u = await AmbientLibrary.shared.oneShot(e),
                  let r = try? AudioFileResource.load(contentsOf: u, withName: nil, configuration: .init(loadingStrategy: .preload, shouldLoop: false)) else { return }
            let ent = Entity()
            var sa = SpatialAudioComponent()
            sa.gain = Double.random(in: -10 ... -5)
            sa.distanceAttenuation = .rolloff(factor: 0.5)
            ent.components.set(sa)
            ent.position = p
            s.root.addChild(ent)
            ent.playAudio(r)
            try? await Task.sleep(for: .seconds(max(3, e.dur + 1)))
            ent.removeFromParent()
        }
    }

    private func fadeAmbience() {
        let list = amb
        amb.removeAll()
        Task {
            for e in list { e.stopAllAudio() }
            try? await Task.sleep(for: .seconds(0.1))
            for e in list { e.removeFromParent() }
        }
    }

    /// 효과음 (WalkAssets/sfx): 그 자리에서
    static func sfx(_ name: String, in parent: Entity, at p: SIMD3<Float>, gain: Double) {
        guard let u = Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "WalkAssets/sfx"),
              let r = try? AudioFileResource.load(contentsOf: u, withName: nil, configuration: .init(loadingStrategy: .preload, shouldLoop: false)) else { return }
        let e = Entity()
        var sa = SpatialAudioComponent()
        sa.gain = gain
        sa.distanceAttenuation = .rolloff(factor: 0.5)
        e.components.set(sa)
        e.position = p
        parent.addChild(e)
        e.playAudio(r)
        Task { try? await Task.sleep(for: .seconds(6)); e.removeFromParent() }
    }
}

/// 들어가고 나오는 연출 (어나더 스페이스 탐험 시작과 같은 결): 서 있는 곳에서부터 바닥·벽에 초록 격자가 파도처럼 퍼져 나가고,
/// 두 번째 파도에 격자가 걷히며 그 자리에 가상 환경이 드러남 (나올 때는 반대로 가상이 걷히고 현실이 드러남)
@MainActor
final class ScanFX {
    let root = Entity()
    private var bands: [(ModelEntity, Float)] = []
    static let speed: Float = 5
    static let reveal: Float = 1.5
    private var maxDist: Float = 0

    func done(_ t: Float) -> Bool { t > Self.reveal + maxDist / Self.speed + 0.6 }

    init(map m: WalkMap, head: SIMD2<Float>) {
        let step: Float = 0.5
        var geos: [Int: WMesh] = [:]
        func band(_ p: SIMD2<Float>) -> Int { Int(simd_distance(p, head) / step) }
        func Q(_ p: SIMD2<Float>, _ y: Float) -> SIMD3<Float> { let q = m.flat(p); return SIMD3<Float>(q.x, m.floorY + y, q.y) }
        // 바닥: 50cm 칸마다 (걸을 수 있는 칸이 있는 곳)
        let (lo, hi) = m.bounds
        var u = lo.x
        while u < hi.x {
            var v = lo.y
            while v < hi.y {
                let c = SIMD2<Float>(u + step / 2, v + step / 2)
                var any = false
                for du: Float in [0.1, 0.25, 0.4] { for dv: Float in [0.1, 0.25, 0.4] where m.walkable(SIMD2<Float>(u + du, v + dv)) { any = true } }
                if any {
                    var g = geos[band(c)] ?? WMesh()
                    g.quad(Q(SIMD2<Float>(u, v), 0.012), Q(SIMD2<Float>(u + step, v), 0.012), Q(SIMD2<Float>(u + step, v + step), 0.012), Q(SIMD2<Float>(u, v + step), 0.012),
                           normal: SIMD3<Float>(0, 1, 0), uv: (V2(0, 0), V2(1, 0), V2(1, 1), V2(0, 1)))
                    geos[band(c)] = g
                }
                v += step
            }
            u += step
        }
        // 벽: 50cm 조각, 2.4m 높이
        for w in m.walls {
            let len = simd_distance(w.a, w.b)
            guard len > 0.01 else { continue }
            let dir = (w.b - w.a) / len
            let n2 = m.ex * w.n.x + m.ez * w.n.y
            let nn = SIMD3<Float>(n2.x, 0, n2.y)
            var a: Float = 0
            while a < len - 1e-4 {
                let b = min(len, a + step)
                let pa = w.a + dir * a, pb = w.a + dir * b
                var g = geos[band((pa + pb) / 2)] ?? WMesh()
                let p0 = Q(pa, 0.01), p1 = Q(pb, 0.01)
                g.quad(p0, p1, p1 + SIMD3<Float>(0, 2.4, 0), p0 + SIMD3<Float>(0, 2.4, 0), normal: nn, uv: (V2(0, 0), V2((b - a) / step, 0), V2((b - a) / step, 4.8), V2(0, 4.8)))
                geos[band((pa + pb) / 2)] = g
                a = b
            }
        }
        var mat = WTex.unlit("scan_grid", SIMD3<Float>(0.6, 1, 0.75))
        if let a = WTex.get("scan_grid_a", raw: true) {
            var p = MaterialParameters.Texture(a)
            p.sampler = WTex.tiling
            mat.blending = .transparent(opacity: .init(scale: 1, texture: p))
        } else {
            mat.blending = .transparent(opacity: .init(floatLiteral: 0.45))
        }
        for (k, g) in geos {
            guard let e = g.entity(mat, "scan\(k)") else { continue }
            e.isEnabled = false
            root.addChild(e)
            let d = Float(k) * step
            bands.append((e, d))
            maxDist = max(maxDist, d)
        }
    }

    func tick(_ t: Float) {
        for (e, d) in bands {
            let t0 = d / Self.speed, t1 = Self.reveal + d / Self.speed
            var o: Float = 0
            if t >= t0 {
                let up = min(1, (t - t0) / 0.18)
                let flash = max(0, 1 - (t - t0) / 0.35) * 0.4
                let down = t > t1 ? max(0, 1 - (t - t1) / 0.5) : 1
                o = min(1, up * (0.6 + flash)) * down
            }
            let on = o > 0.01
            if e.isEnabled != on { e.isEnabled = on }
            if on { e.components.set(OpacityComponent(opacity: o)) }
        }
    }
}
