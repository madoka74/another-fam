import Foundation
import RealityKit
import UIKit
import simd

/// 가상 산책 중 길찾기: 저장한 공간의 걸을 수 있는 칸 + 가구 없는 곳만 (지금 좌표 → 저장 좌표로 바꿔 봄)
struct WalkNavMask: Sendable {
    let map: WalkMap
    let furn: [SIMD2<Int32>: Float]
    let fit: ASFit
    /// 몸 둘레 여유를 둔 갈 수 있는 칸 (map 칸마다 1) — 없으면 가운데 한 점만 봄
    var clear: [UInt8] = []
    /// 닫힌(또는 아직 열린 것을 확인하지 못한) 실제 문 자리 — 지금 좌표 (0.13.61). 문 줄 앞뒤 22cm 는 못 지나감
    var closedDoors: [(a: SIMD2<Float>, dir: SIMD2<Float>, nrm: SIMD2<Float>, len: Float, ht: Float)] = []
    func inClosedDoor(_ x: Float, _ z: Float) -> Bool {
        let q = SIMD2<Float>(x, z)
        for d in closedDoors {
            let r = q - d.a
            let al = simd_dot(r, d.dir), of = simd_dot(r, d.nrm)
            if al > -0.05 && al < d.len + 0.05 && abs(of) < 0.22 + d.ht { return true }      // 0.13.78: 벽 두께(문 자리 가운데 줄 ± 반 두께)까지
        }
        return false
    }
    func ok(_ x: Float, _ z: Float) -> Bool {
        if inClosedDoor(x, z) { return false }
        let sp = fit.toSaved(SIMD3<Float>(x, 0, z))
        let p = map.plane(SIMD2<Float>(sp.x, sp.z))
        if clear.count == map.W * map.H, let c = map.cell(p) { return clear[c] != 0 }
        guard map.walkable(p) else { return false }
        let k = SIMD2<Int32>(Int32((p.x / map.furnCell).rounded(.down)), Int32((p.y / map.furnCell).rounded(.down)))
        return (furn[k] ?? 0) < 0.04
    }
    /// 0.13.44: 가운데 한 점만 '걸을 수 있는 곳·가구 아님'을 봐서, 몸(반 폭 약 15cm)이 가상 가구·벽에 반쯤 묻힌 채 지나가고 섰음
    /// (탐험 고양이가 가구 속에 파묻힘) → 걸을 수 없는 칸·가구 칸에서 r 안쪽 칸은 모두 막음 (불러올 때 한 번)
    /// 두 점 사이에 저장한 벽(바닥이 아닌 칸)이 끼어 있나 — 뛰어내리기·뛰어오르기가 벽 너머 옆방에 내려앉지 않게 (0.13.46)
    /// 한 걸음(a → b)이 저장한 벽 줄이나 닫힌 실제 문 줄(두께 가운데)을 건너는지 (0.13.89 — 모든 움직임에 거는 마지막 막이)
    /// 칸 판정 없이 줄 건넘만 봄 — 문 자리 띠(앞뒤 22cm) 안에서 움직이는 것은 막지 않고, 문을 '건너는' 순간만 막음
    func stepCrosses(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
        for d in closedDoors {
            let sa = simd_dot(a - d.a, d.nrm), sb = simd_dot(b - d.a, d.nrm)
            guard (sa < 0) != (sb < 0) else { continue }
            let t = sa / (sa - sb)
            let q = a + (b - a) * t
            let al = simd_dot(q - d.a, d.dir)
            if al > -0.1 && al < d.len + 0.1 { return true }
        }
        let sa = fit.toSaved(SIMD3<Float>(a.x, 0, a.y)), sb = fit.toSaved(SIMD3<Float>(b.x, 0, b.y))
        let pa = map.plane(SIMD2<Float>(sa.x, sa.z)), pb = map.plane(SIMD2<Float>(sb.x, sb.z))
        func cr(_ o: SIMD2<Float>, _ p: SIMD2<Float>, _ q: SIMD2<Float>) -> Float { (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x) }
        for w in map.walls {
            if max(w.a.x, w.b.x) < min(pa.x, pb.x) || min(w.a.x, w.b.x) > max(pa.x, pb.x)
                || max(w.a.y, w.b.y) < min(pa.y, pb.y) || min(w.a.y, w.b.y) > max(pa.y, pb.y) { continue }
            let d1 = cr(pa, pb, w.a), d2 = cr(pa, pb, w.b), d3 = cr(w.a, w.b, pa), d4 = cr(w.a, w.b, pb)
            if d1 * d2 < 0 && d3 * d4 < 0 { return true }
        }
        return false
    }
    func crossesWall(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
        // 0.13.81: 저장한 벽 줄을 가로지르나 (방 사이 두께 없는 벽 — 걸을 수 있는 칸끼리 맞닿아 아래 칸 검사로는 안 잡힘)
        let sa = fit.toSaved(SIMD3<Float>(a.x, 0, a.y)), sb = fit.toSaved(SIMD3<Float>(b.x, 0, b.y))
        let pa = map.plane(SIMD2<Float>(sa.x, sa.z)), pb = map.plane(SIMD2<Float>(sb.x, sb.z))
        func cr(_ o: SIMD2<Float>, _ p: SIMD2<Float>, _ q: SIMD2<Float>) -> Float { (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x) }
        for w in map.walls {
            if max(w.a.x, w.b.x) < min(pa.x, pb.x) || min(w.a.x, w.b.x) > max(pa.x, pb.x)
                || max(w.a.y, w.b.y) < min(pa.y, pb.y) || min(w.a.y, w.b.y) > max(pa.y, pb.y) { continue }
            let d1 = cr(pa, pb, w.a), d2 = cr(pa, pb, w.b), d3 = cr(w.a, w.b, pa), d4 = cr(w.a, w.b, pb)
            if d1 * d2 < 0 && d3 * d4 < 0 { return true }
        }
        let n = max(2, Int((simd_distance(a, b) / (map.res * 0.5)).rounded(.up)))
        for k in 0...n {
            let q = a + (b - a) * (Float(k) / Float(n))
            if inClosedDoor(q.x, q.y) { return true }
            let sp = fit.toSaved(SIMD3<Float>(q.x, 0, q.y))
            if let c = map.cell(map.plane(SIMD2<Float>(sp.x, sp.z))), map.walk[c] == 0 { return true }
        }
        return false
    }
    /// 두 점 사이(양 끝 12cm 빼고)에 뛰는 높이(top, 바닥 위 m)보다 높은 저장 가구(기둥·책장·냉장고…)가 있나 (0.13.72).
    /// 전엔 벽(바닥 아닌 칸)만 봐서, 오른쪽 면에서 왼쪽 면으로 둘 사이 큰 기둥을 뚫고 뛰었음
    func tallBetween(_ a: SIMD2<Float>, _ b: SIMD2<Float>, top: Float) -> Bool {
        let L = simd_distance(a, b)
        guard L > 0.25 else { return false }
        let n = max(2, Int((L / (map.furnCell * 0.5)).rounded(.up)))
        for k in 0...n {
            let t = Float(k) / Float(n)
            guard t * L > 0.12, (1 - t) * L > 0.12 else { continue }
            let q = a + (b - a) * t
            let sp = fit.toSaved(SIMD3<Float>(q.x, 0, q.y))
            let p = map.plane(SIMD2<Float>(sp.x, sp.z))
            let kk = SIMD2<Int32>(Int32((p.x / map.furnCell).rounded(.down)), Int32((p.y / map.furnCell).rounded(.down)))
            if (furn[kk] ?? 0) > top { return true }
        }
        return false
    }
    static func clearGrid(_ m: WalkMap, furn: [SIMD2<Int32>: Float], r: Float) -> [UInt8] {
        let W = m.W, H = m.H
        guard m.walk.count == W * H else { return [] }
        var bad = [Bool](repeating: false, count: W * H)
        for j in 0..<H { for i in 0..<W {
            let c = j * W + i
            if m.walk[c] == 0 { bad[c] = true; continue }
            let p = SIMD2<Float>(m.u0 + (Float(i) + 0.5) * m.res, m.v0 + (Float(j) + 0.5) * m.res)
            let k = SIMD2<Int32>(Int32((p.x / m.furnCell).rounded(.down)), Int32((p.y / m.furnCell).rounded(.down)))
            if (furn[k] ?? 0) >= 0.04 { bad[c] = true }
        } }
        // 0.13.81: 저장한 벽 줄도 막음 — 어나더 스페이스의 방과 방 사이 벽은 두 방 바닥 칸이 맞닿은 경계 줄(두께 없음)이라, 걸을 수 있는 칸만 보면
        // 그 줄을 그냥 지나갈 수 있었음 (바닥이 이어 스캔되는 통유리 벽: 팸이 벽을 뚫고 건너갔다 돌아옴). 문으로 뚫린 곳은 벽 줄이 없어 그대로 지나감
        for w in m.walls {
            let L = simd_distance(w.a, w.b)
            let k = max(1, Int((L / (m.res * 0.5)).rounded(.up)))
            for t in 0...k {
                let q = w.a + (w.b - w.a) * (Float(t) / Float(k))
                // 양쪽이 다 걸을 수 있는 칸일 때만 (바깥벽은 이미 걸을 수 없는 칸과 맞닿아 막혀 있음 — 통로를 더 좁히지 않게)
                guard let c1 = m.cell(q + w.n * (m.res * 0.5)), let c2 = m.cell(q - w.n * (m.res * 0.5)), m.walk[c1] != 0, m.walk[c2] != 0 else { continue }
                bad[c1] = true; bad[c2] = true
            }
        }
        let n = max(1, Int((r / m.res).rounded(.up)))
        var offs: [(Int, Int)] = []
        for dj in -n...n { for di in -n...n where Float(di * di + dj * dj) * m.res * m.res <= r * r { offs.append((di, dj)) } }
        var out = [UInt8](repeating: 1, count: W * H)
        for j in 0..<H { for i in 0..<W where bad[j * W + i] {
            for (di, dj) in offs {
                let a = i + di, b = j + dj
                if a >= 0, b >= 0, a < W, b < H { out[b * W + a] = 0 }
            }
        } }
        return out
    }
}

/// 가상 산책 한 번 (0.13.0): 공간 읽기 → 지금 방에 맞추기 → 들어가는 연출 → 산책 → 나오는 연출.
/// 맞추기: 직접 스캔한 공간은 그때 만든 공간 고정점으로, 아니면(또는 8초 안에 못 찾으면) 벽 모양 맞추기(어나더 스페이스 방식).
/// 높이는 고정점·벽이 아니라 지금 바닥 높이로 (어나더 스페이스 0.4.2 교훈).
@MainActor
final class WalkWorld {
    enum Phase { case loading, aligning, entering, on, leaving, done }
    private(set) var place: WalkPlace
    let spaceId: String
    weak var s: PlaySession?
    let root = Entity()                       // 저장 좌표 → 지금 좌표 (fit)
    private(set) var phase: Phase = .loading
    private(set) var map: WalkMap?
    private var alignMap: ASAlign.Map?
    private(set) var fit: ASFit?
    private var fitGoal: ASFit?
    private(set) var env: WalkEnv?
    private(set) var note: String?
    private var t: Float = 0
    private var solving = false
    private var solveAt: Double = 0, pinWaitFrom: Double = 0, refineAt: Double = 0
    private(set) var envOpacity: Float = 0
    private var fx: ScanFX?
    private let circle = Entity()
    private var circleK: Float = 0
    private var amb: [Entity] = []
    private var ambPool: [AmbientEntry] = []
    private var ambAt: Double = 0
    private let seed = UInt64.random(in: 1...UInt64.max)
    /// 지금 계신 곳의 날씨 (산책을 시작할 때 받아 둠)
    private(set) var wx: WalkWX = .clear
    private(set) var wxNote: String?
    /// 날씨를 받았는지 (받기 전엔 환경을 만들지 않음 — 맑음으로 만들었다가 바뀌지 않게. 위치 8초 + 받기 안에 끝남)
    private var wxReady = false

    init(place: WalkPlace, spaceId: String, session: PlaySession) {
        self.place = place
        self.spaceId = spaceId
        s = session
        root.isEnabled = false
        // 현실 원 (어나더 스페이스 placePeek 과 같음): 가림 재질 원판(반지름 1 — 뒤의 가상을 지워 현실이 보임) + 바깥 금빛 테(1.0~1.1배, 64조각).
        // 크기는 엔티티 scale = 거리 × 0.25 로 (보이는 크기가 늘 같게)
        var disc = WMesh(), rim = WMesh()
        for k in 0..<64 {
            let a0 = 2 * Float.pi * Float(k) / 64, a1 = 2 * Float.pi * Float(k + 1) / 64
            let d0 = SIMD3<Float>(cos(a0), sin(a0), 0), d1 = SIMD3<Float>(cos(a1), sin(a1), 0)
            disc.tri(.zero, d0, d1, normal: SIMD3<Float>(0, 0, 1), uv: (V2(0.5, 0.5), V2(0, 0), V2(1, 0)))
            rim.quad(d0, d1, d1 * 1.1, d0 * 1.1, normal: SIMD3<Float>(0, 0, 1))
        }
        if let d = disc.entity(OcclusionMaterial(), "peek") { circle.addChild(d) }
        if let r = rim.entity(UnlitMaterial(color: UIColor(red: 0.95, green: 0.78, blue: 0.40, alpha: 1)), "peekRim") { circle.addChild(r) }
        circle.isEnabled = false
        session.root.addChild(circle)
    }

    /// 들어가는 연출이 끝나 가상 환경이 다 보이는 중
    var hidesReal: Bool { phase == .on || ((phase == .entering || phase == .leaving) && envOpacity > 0.5) }
    var navMask: WalkNavMask? {
        guard let m = map, let f = fit, phase == .entering || phase == .on else { return nil }
        return WalkNavMask(map: m, furn: furnCache, fit: f, clear: clearCache, closedDoors: closedDoors)
    }
    /// 0.13.61 문 시나리오: 실제 문 자리는 내가 가서 열린 것을 확인한 문만 팸이 지나감 — 처음엔 모두 '닫힘'(모름), 문 자리에 서거나
    /// 곁에서 문틀이 비어 있음을 보면 열림, 다시 닫히면 닫힘 (현실 원 띄우기와 같은 판정 doorSt). 전엔 0.13.55 부터 저장 공간만 보고 길을 찾아
    /// 닫힌 문도 그냥 지나 옆방으로 들어갔음
    private var closedDoors: [(a: SIMD2<Float>, dir: SIMD2<Float>, nrm: SIMD2<Float>, len: Float, ht: Float)] = []
    /// 모든 문 (지금 좌표 — 가운데·방향·두께 줄 법선·길이·팸이 지나갈 수 있나·판정 글) — 팸이 문을 건넌 자리를 기억하는 데 (0.13.88)
    private(set) var doorLines: [(c: SIMD2<Float>, dir: SIMD2<Float>, nrm: SIMD2<Float>, len: Float, open: Bool, why: String)] = []
    private var doorBeyondSeen = Set<Int>()
    private var furnCache: [SIMD2<Int32>: Float] = [:]
    private var clearCache: [UInt8] = []
    /// 저장한 가구 기둥 높이 (평면 점) — 없으면 0
    func furnTop(_ p: SIMD2<Float>) -> Float {
        guard let m = map else { return 0 }
        return furnCache[SIMD2<Int32>(Int32((p.x / m.furnCell).rounded(.down)), Int32((p.y / m.furnCell).rounded(.down)))] ?? 0
    }

    /// 0.13.45: 가상 공간이 다 보이는 동안(VR) 그 자리의 '디딜 면' 높이 — 저장한 가구 기둥(없으면 바닥). AR(현실이 보임)이면 nil (지금 스캔을 씀)
    func savedSurface(_ p: SIMD3<Float>, floor fy: Float) -> Float? {
        guard hidesReal, let f = fit, let m = map else { return nil }
        let sp = f.toSaved(p)
        return fy + furnTop(m.plane(SIMD2<Float>(sp.x, sp.z)))
    }

    func start() {
        let id = spaceId
        note = "산책 공간을 읽는 중…"
        Task { let r = await WalkWeather.shared.now(); wx = r.0; wxNote = r.1; wxReady = true; pinWaitFrom = CACurrentMediaTime() }
        Task {
            let r = await Task.detached(priority: .utility) { () -> (WalkMap, [UInt8], ASAlign.Map?, [UInt8])? in
                guard let r = WalkStore.load(id) else { return nil }
                let m = r.0, k = r.1
                let am = k.isEmpty ? nil : ASAlign.map(m.asSpace, kind: k)
                // 몸 반 폭 15cm 여유 (고양이 설 자리 반경보다 작게 — 좁은 통로·문은 그대로 지나감)
                return (m, k, am, WalkNavMask.clearGrid(m, furn: m.furnMap, r: 0.2))   // 0.13.55: 15→20cm (몸 앞뒤가 가상 가구·선반에 묻혔음)
            }.value
            guard let r else { note = "산책 공간을 읽지 못했어요 · 설정 › 산책 및 탐험 공간에서 다시 스캔해 주세요"; phase = .done; return }
            map = r.0
            alignMap = r.2
            furnCache = r.0.furnMap
            clearCache = r.3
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
            s?.room.setShelves([])
            shelfFit = nil
            t = 0
            startFX()
            WalkWorld.sfx("scan", in: root, at: headSaved, gain: -10)
            fadeAmbience()
        default: break
        }
    }

    /// 산책 중 다른 가상 장소로 곧바로 (0.13.9): 현실로 나왔다 다시 들어가지 않고 — 새 장소를 뒤에 다 만들어 두고
    /// 지금 장소가 1초 동안 걷히듯 사라짐(그 사이에도 현실은 보이지 않음). 맞춘 자리·날씨는 그대로
    func morph(to np: WalkPlace) -> Bool {
        guard np != .real, np != place, phase == .on || phase == .entering, let m = map, let old = env else { return false }
        if phase == .entering { phase = .on; fx?.root.removeFromParent(); fx = nil; envOpacity = 1; applyOpacity() }
        place = np
        oldEnv = old
        morphT = 0
        env = WalkEnv(map: m, place: np, seed: seed &+ UInt64(np.hashValue & 0xffff), time: WalkTime.at(s?.hour ?? 14, sun: WalkWeather.shared.sun), wx: wx)
        if let e = env {
            makeBlankys(e, m)
            root.addChild(e.root)                                 // 이전 블랭키씨·갈매기는 이전 장소와 함께 걷힘
        }
        old.root.components.set(OpacityComponent(opacity: 1))
        WalkWorld.sfx("scan", in: root, at: headSaved, gain: -10)
        fadeAmbience()
        startAmbience()
        return true
    }
    private var oldEnv: WalkEnv?
    private var morphT: Float = 0
    // 0.14.38 공간·가구 편집 (아래 extension — 편집 창이 열린 동안)
    private(set) var editing = false
    private let editRoot = Entity()
    private var editScanFurn: [SIMD2<Int32>: Float]?
    private var editScanEnt: Entity?
    private var editBoxEnts: [ModelEntity] = []
    private var editBoxShown: [SpaceEdits.Box] = []
    private var editStyle: [Int] = []
    private var editDrag: (i: Int, b: SpaceEdits.Box, p: SIMD2<Float>, moved: Bool)?

    func remove() {
        s?.room.setShelves([])
        life?.remove(); life = nil
        oldEnv?.root.removeFromParent(); oldEnv = nil
        blankys = nil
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
        case .aligning:
            if wxReady { align(now) } else { note = "지금 계신 곳의 날씨를 확인하는 중…" }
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
            editTick(dt)
            if now > refineAt { refineAt = now + 10; refine() }
            if let o = oldEnv {
                morphT += dt
                let k = 1 - smooth(morphT / 1.0)
                o.root.components.set(OpacityComponent(opacity: k))
                if morphT >= 1.0 { o.root.removeFromParent(); oldEnv = nil }
            }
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
        // 바닥 높이는 늘 지금 바닥에 맞춤 — 0.13.55: 바로 옮기지 않고 목표로만 (아래에서 천천히)
        if let f = fit, let m = map, let fy = s.room.floorY, abs((fitGoal ?? f).y - (fy - m.floorY)) > 0.003 {
            var g = fitGoal ?? f
            g.y = fy - m.floorY
            fitGoal = g
        }
        // 0.13.55 어지러움: 가상 세계 전체를 맞춤 고침(10초마다 30%씩 한 번에, 바닥 높이 바뀔 때마다 한 번에)으로 순간 옮겨,
        // 가상 모드에서 세계가 드문드문 툭툭 흔들렸음 → 고칠 자리는 목표로만 두고, 느끼기 힘든 빠르기(초당 1.5cm·0.5°·위아래 0.8cm)로 다가감
        if let g = fitGoal, var f = fit {
            let lim = Float(dt)
            let dT = g.t - f.t, dl = simd_length(dT)
            if dl > 1e-5 { f.t += dT * min(1, (0.015 * lim) / dl) }
            let a0 = atan2(f.s, f.c), a1 = atan2(g.s, g.c)
            var da = a1 - a0
            while da > .pi { da -= 2 * .pi }
            while da < -.pi { da += 2 * .pi }
            let a = a0 + max(-0.0087 * lim, min(0.0087 * lim, da))
            f.c = cos(a); f.s = sin(a)
            f.y += max(-0.008 * lim, min(0.008 * lim, g.y - f.y))
            if dl < 1e-4 && abs(da) < 1e-4 && abs(g.y - f.y) < 1e-4 { f = g; fitGoal = nil }
            setFit(f)
        }
        if phase == .on || phase == .entering || phase == .leaving {
            if let e = env { e.precipHead(headSaved) }
            // 블랭키씨·갈매기가 나와 팸을 알게 (저장 좌표)
            let pets = (fit.map { f in s.dogs.map { f.toSaved($0.pos) } }) ?? []
            if let b = blankys {
                b.user = head == nil ? nil : headSaved
                if let h = head, let f = fit {
                    let p = simd_make_float3(h.columns.3), fw = -simd_make_float3(h.columns.2)
                    b.userFwd = f.toSaved(p + fw) - f.toSaved(p)
                }
                b.pets = pets
                b.tick(dt)
            }
            if let gf = env?.gullFlock {
                gf.viewer = head == nil ? nil : headSaved
                gf.others = (blankys?.walkers ?? []) + pets
            }
            env?.tick(dt, now: now) { [weak self] name, p, g in
                guard let self else { return }
                WalkWorld.sfx(name, in: self.root, at: p, gain: g)
            }
            doorsTick(dt, now: now)
            liveTick(now)
            ambienceTick(now)
            exploreTick(dt, now: now)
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
                note = "벽을 찾는 중 \(r.1)/150 · 벽을 하나씩 천천히 바라봐 주세요"
            } else {
                note = "저장된 공간과 맞추는 중 · 다른 벽과 모서리도 바라봐 주세요"
            }
            if waited > 40 { note! += " · 안 되면 설정 › 산책 및 탐험 공간에서 다시 스캔" }
        }
    }

    private func accept(_ f: ASFit) {
        guard let m = map else { return }
        fitGoal = nil
        setFit(f)
        env = WalkEnv(map: m, place: place, seed: seed, time: WalkTime.at(s?.hour ?? 14, sun: WalkWeather.shared.sun), wx: wx)
        if let e = env { makeBlankys(e, m) }
        if place == .greenhouse, let e = env { life = ExploreLife(env: e) }
        doorSt = []
        phase = .entering
        t = 0
        note = nil
        startFX()
        WalkWorld.sfx("scan", in: root, at: headSaved, gain: -8)
    }

    // MARK: 고양이 탐험 (0.13.40)
    /// 온실의 벌레·가리키기·가상 선반
    private(set) var life: ExploreLife?
    private var shelfFit: ASFit?
    private func exploreTick(_ dt: Float, now: Double) {
        guard let s, let l = life, let f = fit, let e = env else { return }
        if let h = head {
            let hp = simd_make_float3(h.columns.3), fw = -simd_make_float3(h.columns.2)
            let hs = f.toSaved(hp)
            let ls = simd_normalize(f.toSaved(hp + fw) - hs)
            let cat = s.explorePid.flatMap { id in s.dogs.first { $0.pid == id } }
            let c = cat.map { (p: f.toSaved($0.pos), stalking: $0.stalking, speed: $0.moveSpeed) }
            l.tick(dt, now: now, head: hs, look: ls, cat: c) { [weak self] n, p, g in
                guard let self else { return }
                ExploreSound.play(n, in: self.root, at: p, gain: g)
            }
            // 손가락으로 가리키기 (검지만 편 손)
            if phase == .on, let hand = s.room.hands.first(where: { $0.seen && $0.pointing }) {
                l.point(eye: hs, tip: f.toSaved(hand.index), dir: simd_normalize(f.toSaved(hp + hand.pointDir) - hs), now: now)
            } else { l.point(eye: hs, tip: nil, dir: nil, now: now) }
        }
        // 가상 선반 → 고양이가 오르는 면 (맞춤이 바뀌면 다시)
        if phase == .on && shelfFit != f {
            shelfFit = f
            let list: [Perch] = e.gh.shelves.map { sh in
                let c = e.Q(sh.c, sh.h)
                let a = e.Q(sh.c + sh.ax, sh.h) - c, n = e.Q(sh.c + sh.n, sh.h) - c
                let cc = f.toCurrent(c)
                return Perch(center: cc, ax: simd_normalize(f.toCurrent(c + a) - cc), az: simd_normalize(f.toCurrent(c + n) - cc), half: sh.half, shelf: true, window: sh.window)
            }
            s.room.setShelves(list + furnPerches(e, f) + livePerches)
        }
    }

    /// 가구 위 토분(온실) 곁인지 — 지금 좌표, 토분 둘레 + r (0.13.64: 고양이가 토분과 겹쳐 내려앉았음)
    func nearPot(_ p: SIMD3<Float>, _ r: Float) -> Bool {
        guard let e = env, let f = fit, !e.gh.pots.isEmpty else { return false }
        let sp = f.toSaved(p)
        return e.gh.pots.contains { abs($0.c.y - sp.y) < 0.25 && simd_distance(SIMD2<Float>($0.c.x, $0.c.z), SIMD2<Float>(sp.x, sp.z)) < $0.r + r }
    }

    /// 0.13.61: 저장한 가구 기둥 윗면 → 오를 수 있는 면 (VR 에서 보이는 가구 = 오를 수 있는 가구).
    /// 전엔 가상 선반과 '지금 스캔한 평면 중 저장 가구와 맞는 것'만 오를 면이라, 평면이 잡히지 않은 가구(대부분의 기둥)는 보여도 오르지 못했음.
    /// 같은 높이 칸을 욕심껏 큰 사각형으로 묶음(가로·세로 25cm 넘는 것, 바닥 위 20cm~1.8m)
    private func furnPerches(_ e: WalkEnv, _ f: ASFit) -> [Perch] {
        let m = e.map
        let fc = m.furnCell
        let furn = furnCache
        var used = Set<SIMD2<Int32>>()
        var out: [Perch] = []
        // 평면 좌표 두 점 사이에 저장 벽 줄이 있는지
        func wallBetween(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
            func cr(_ o: SIMD2<Float>, _ p: SIMD2<Float>, _ q: SIMD2<Float>) -> Float { (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x) }
            for w in m.walls {
                let d1 = cr(w.a, w.b, a), d2 = cr(w.a, w.b, b), d3 = cr(a, b, w.a), d4 = cr(a, b, w.b)
                if (d1 > 0) != (d2 > 0) && (d3 > 0) != (d4 > 0) { return true }
            }
            return false
        }
        for k in furn.keys.sorted(by: { $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }) where !used.contains(k) {
            guard let h = furn[k], h >= 0.2, h <= 1.8 else { continue }
            // 0.13.64: 벽(저장 벽 줄)을 사이에 둔 칸은 잇지 않음 — 벽을 사이에 둔 같은 높이 가구(주방 조리대와 화장실 세면대 등)가
            // 한 면으로 묶여, 고양이가 이쪽에서 뛰어 벽 너머 쪽에 내려앉았음(벽을 뚫고 닫힌 문 너머 방으로)
            let k0 = SIMD2<Float>((Float(k.x) + 0.5) * fc, (Float(k.y) + 0.5) * fc)
            func inRoom(_ q: SIMD2<Int32>) -> Bool {
                let p = SIMD2<Float>((Float(q.x) + 0.5) * fc, (Float(q.y) + 0.5) * fc)
                return !wallBetween(k0, p)
            }
            func same(_ q: SIMD2<Int32>) -> Bool { !used.contains(q) && abs((furn[q] ?? -9) - h) < 0.01 && inRoom(q) }
            var w: Int32 = 1
            while same(SIMD2<Int32>(k.x + w, k.y)) && w < 40 { w += 1 }
            var d: Int32 = 1
            rows: while d < 40 {
                for i in 0..<w where !same(SIMD2<Int32>(k.x + i, k.y + d)) { break rows }
                d += 1
            }
            for j in 0..<d { for i in 0..<w { used.insert(SIMD2<Int32>(k.x + i, k.y + j)) } }
            let sx = Float(w) * fc, sz = Float(d) * fc
            // 0.13.64: 좁은 선반·작은 탁자도 (한 변 16cm 넘고 다른 변 30cm 넘거나 둘 다 22cm 넘으면) — 25cm × 25cm 는 커서 넓은 곳만 올랐음.
            // 좁은 면은 내려앉은 뒤 긴 쪽을 따라 돌아앉음 (Dog)
            guard (min(sx, sz) >= 0.16 && max(sx, sz) >= 0.3) || min(sx, sz) >= 0.22, out.count < 200 else { continue }
            let c2 = SIMD2<Float>(Float(k.x) * fc + sx / 2, Float(k.y) * fc + sz / 2)
            let c = e.Q(c2, h)
            let a = e.Q(c2 + SIMD2<Float>(1, 0), h) - c, n = e.Q(c2 + SIMD2<Float>(0, 1), h) - c
            let cc = f.toCurrent(c)
            out.append(Perch(center: cc, ax: simd_normalize(f.toCurrent(c + a) - cc), az: simd_normalize(f.toCurrent(c + n) - cc),
                             half: SIMD2<Float>(sx / 2 - 0.02, sz / 2 - 0.02)))
        }
        return out
    }

    // MARK: 블랭키씨 (0.13.6)
    private(set) var blankys: WalkBlankys?
    /// 안쪽 블랭키씨·그 팸 몸 (지금 좌표, 팸 길찾기에서 비켜 가게)
    var blankyBodies: [(c: SIMD2<Float>, r: Float)] {
        guard let b = blankys, let f = fit, phase == .entering || phase == .on else { return [] }
        return b.insideBodies.map { let q = f.toCurrent($0.0); return (c: SIMD2<Float>(q.x, q.z), r: $0.1) }
    }

    /// 장소의 바깥 길 + 안쪽(걸을 수 있는 곳, 가구 자리 빼고)에 블랭키씨. 안쪽 길찾기는 팸과 같은 길찾기(지금 좌표)를 저장 좌표로 바꿔 씀
    private func makeBlankys(_ e: WalkEnv, _ m: WalkMap) {
        guard place != .real else { return }
        let furn = furnCache, fc = m.furnCell
        func open(_ p: SIMD2<Float>) -> Bool {
            guard m.walkable(p) else { return false }
            let k = SIMD2<Int32>(Int32((p.x / fc).rounded(.down)), Int32((p.y / fc).rounded(.down)))
            return (furn[k] ?? 0) < 0.04
        }
        // 안쪽 빈 바닥 칸 (평면 좌표)
        var cells: [SIMD2<Float>] = []
        if m.walk.count == m.W * m.H {
            for j in 0..<m.H { for i in 0..<m.W where m.walk[j * m.W + i] != 0 {
                let p = SIMD2<Float>(m.u0 + (Float(i) + 0.5) * m.res, m.v0 + (Float(j) + 0.5) * m.res)
                if open(p) { cells.append(p) }
            } }
        }
        let area = Float(cells.count) * m.res * m.res
        var rng = SeededRNG(seed: seed &+ 77)
        let inN = place == .greenhouse ? 0 : (area < 5 ? 0 : (area < 12 ? 1 : Int.random(in: 1...2, using: &rng)))      // 온실: 블랭키씨는 바깥 길에서만
        let outN = Int.random(in: 3...4, using: &rng)
        let fy = m.floorY
        func saved(_ p: SIMD2<Float>) -> SIMD3<Float> { let q = m.flat(p); return SIMD3<Float>(q.x, fy, q.y) }
        let benv = WalkBlankys.Env(
            ground: fy, light: e.light, lanes: e.lanes, outN: outN, inN: inN,
            inHeight: max(1.3, min(1.74, 1.25 + 0.06 * area)),
            inRandom: { cells.isEmpty ? nil : saved(cells[Int.random(in: 0..<cells.count)]) },
            inPath: { [weak self] a, b in
                guard let self, let f = self.fit, let s = self.s, s.room.nav.ready else { return nil }
                let ca = f.toCurrent(a), cb = f.toCurrent(b)
                let a2 = SIMD2<Float>(ca.x, ca.z)
                // 자기 몸(안쪽 블랭키씨 둘레)은 빼고 찾음 — 시작 자리가 막혀 길을 못 찾지 않게
                let keep = s.room.nav.extra
                s.room.nav.extra.removeAll { simd_distance($0.c, a2) < 0.45 }
                let r = s.room.nav.path(from: a2, to: SIMD2<Float>(cb.x, cb.z))
                s.room.nav.extra = keep
                return r?.map { let q = f.toSaved(SIMD3<Float>($0.x, ca.y, $0.y)); return SIMD3<Float>(q.x, fy, q.z) }
            },
            inFree: { q, r in
                let c = m.plane(SIMD2<Float>(q.x, q.z))
                guard open(c) else { return false }
                for k in 0..<8 {
                    let a = Float(k) * .pi / 4
                    if !open(c + SIMD2<Float>(cos(a), sin(a)) * r) { return false }
                }
                return true
            })
        let b = WalkBlankys(benv, seed: seed &+ 1234)
        e.root.addChild(b.root)
        blankys = b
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
            g.y = (fitGoal ?? cur).y
            fitGoal = g                                       // 0.13.55: 한 번에 옮기지 않고 천천히 (위에서)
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

    // MARK: 문 (어나더 스페이스 문서 3-4·3-5 — 산책은 사람이 실제로 걸어 다니므로 "모르면 닫힘")
    /// 문마다 상태 하나(실제 문 닫힘). 기본은 닫힘 — 열림 증거(문 자리에 섬, 문틀 그물이 비어 있음 1.5초)가 와야 열림.
    /// 닫힘은 새 증거(문틀 그물 55%↑)가 1초 이어져야. 늦게 아는 문제가 '부딪힘'이 아니라 '현실이 조금 더 오래 보임'이 되게
    /// 0.13.9 — 문을 건너갈 때 현실 원이 깜빡이던 것 (어나더 스페이스에서 이미 겪고 고친 것과 같은 원인):
    /// ① 문 자리에 서서 '열림'이 된 뒤 2초가 지나면, 비전프로가 아직 고쳐 보내지 않은 예전(닫힌 문짝) 그물로 다시 '닫힘'이 됨
    ///    → 문을 막 지난 자리에서 닫힘·열림이 오가며 원이 켜졌다 꺼졌다 함. 이제 닫힘은 '열린 뒤 3초 넘어 새로 온 그물'로만 판단
    /// ② 문을 건너가면(문 면 12cm 넘게 반대편) 6초 동안 닫힘으로 바뀌지 않음
    /// ③ 문이 열림이 되면 원을 바로 거둠 (예전엔 '시선이 잠깐 벗어나도 0.7초 유지'가 열린 문에도 걸려 원이 남았다가 다시 켜짐)
    private struct DoorSt { var closed = true; var openEv: Float = 0; var closeEv: Float = 0; var openUntil: Double = 0; var near = false; var ratio: Float = 1; var checks = 0
        var openedAt: Double = -100; var side: Float = 0; var byMesh = false
        var seenJ: Float = 0; var why = "처음(모름)"
        var viewT: Float = 0; var peak: Float = 0 }       // 0.13.78 (어나더 스페이스): 열린 뒤 곁에서 문 자리를 바라본 시간 · 닫혀 있는 동안 가장 많이 막혔던 비율       // 0.13.78 테스트 표시: 문 양옆 벽 스캔 비율, 마지막으로 열림/닫힘이 된 까닭
    /// 0.13.78 테스트 모드 표시: 내게 가장 가까운 문의 판정 (닫힌 문을 팸이 지나가고 현실 원이 안 뜬 원인을 로그로 찾기 위함)
    private(set) var doorDbg = ""
    private func doorLog(_ t: String) { if let s, let p = s.outPid { s.dog(p)?.dbg(t) } }
    private var doorSt: [DoorSt] = []
    private var doorAt: Double = 0
    private var doorWant: SIMD3<Float>?
    private var doorWantAt: Double = 0
    private var dismissedDoor: Int?           // 더블탭으로 닫은 자동 현실 원 (그 문에서 벗어날 때까지 다시 안 켬)
    private var autoDoor: Int?
    private var freePeek = false              // 더블탭으로 연 현실 원

    // MARK: 지금 스캔으로 찾은 현실 사물 (0.13.61, 0.13.62 다시)
    // 기본은 저장 공간(어나더 스페이스 가구). 그 위에 '저장 가구에 없는데 지금 스캔에 보이는 가구'만 덧붙임 — 새로 들인 가구·옮긴 의자·바닥에 둔 짐.
    // 0.13.62: 0.13.61 은 세운 면(벽·문짝)까지 2m 높이 칸으로 쳐, 맞춤이 몇 cm만 어긋나도 벽마다·저장 가구 둘레마다·문 자리까지 8cm 기둥이
    // 하늘 높이로 빽빽이 섰고 계속 바뀌었음(고양이가 묻힘). 이제:
    //  - 가구 윗면(누운 면)만, 바닥 위 10cm~1.3m (Room 래스터)
    //  - 벽 30cm·문 자리(앞뒤 60cm·양옆 40cm)·저장 가구 둘레 20cm·내 몸 둘레는 뺌 (맞춤 어긋남으로 생기는 가는 조각)
    //  - 붙은 칸 덩어리가 24cm × 24cm(9칸) 넘어야, 덩어리 하나는 한 높이(가운데 값, 10cm 단위)로 — 조각나지 않게
    //  - 한 번 보이면 이번 동안 그대로 (높이도 안 바뀜), 다시 그리기는 4초에 한 번까지
    //  - 큰 사각형으로 묶어 장소 사물(온실은 화단·작업대·선반)로 그리고, 윗면은 고양이가 오르는 면으로도 씀
    private var liveAt: Double = 0, liveDrawAt: Double = 0
    private var liveShown: [Int32: Float] = [:]
    private var liveDirty = false
    private var liveEnt: Entity?
    private var liveOrigin = SIMD2<Float>(.nan, .nan)
    private(set) var liveBlock = Set<Int>()
    private(set) var liveVer = 0
    private var livePerches: [Perch] = []
    private func liveTick(_ now: Double) {
        guard now > liveAt, let s, let m = map, let f = fit, let e = env else { return }
        liveAt = now + 1
        let nav = s.room.nav
        if liveOrigin != SIMD2<Float>(nav.ox, nav.oz) {               // 길찾기 격자가 새로 잡히면 칸 번호가 달라짐 → 처음부터
            liveOrigin = SIMD2<Float>(nav.ox, nav.oz)
            liveShown.removeAll(); liveBlock.removeAll(); liveVer &+= 1; livePerches.removeAll(); liveEnt?.removeFromParent(); liveEnt = nil
        }
        if !liveShown.isEmpty && liveEnt?.parent !== e.root { liveDirty = true }     // 장소를 바꿔 세계가 새로 지어졌으면 다시 그림
        let conf = nav.tallConfirmed(now: now)
        let body = head.map { bodyPoint($0) }
        let N = NavGrid.n
        // 1) 넣을 만한 칸
        var cand: [Int32: Float] = [:]
        for (c, h) in conf where liveShown[c] == nil {
            let p = nav.center(Int(c))
            // 내 몸 둘레 1m (앉으면 다리·무릎이 앞으로 나와 그물에 잠깐 잡힘) — 0.13.63: 0.5m 는 앉아서 간식을 줄 때 내 다리가 사물이 되어 팸이 못 왔음
            // 0.13.78: 서 있을 땐 35cm 만 — 1m 를 늘 비워, 닫힌 문을 열고 들어가 가구 바로 앞(1m 안)에 서 있으면 그 가구가 끝내 생기지 않다가
            // 물러서는 순간 생겼음(현실 원을 띄우려 물러설 때 '그 순간' 생긴 것). 앉았을 때만 다리·무릎이 앞으로 나오니 1m
            if let b = body, simd_distance(SIMD2<Float>(b.x, b.z), p) < (s.userMode == 0 ? 0.35 : 1.0) { continue }
            let sp = f.toSaved(SIMD3<Float>(p.x, 0, p.y))
            let pl = m.plane(SIMD2<Float>(sp.x, sp.z))
            guard m.walkable(pl) else { continue }
            let offs: [SIMD2<Float>] = [SIMD2(0.3, 0), SIMD2(-0.3, 0), SIMD2(0, 0.3), SIMD2(0, -0.3)]
            if offs.contains(where: { !m.walkable(pl + $0) }) { continue }                                   // 벽 30cm
            let fo: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(0.2, 0), SIMD2(-0.2, 0), SIMD2(0, 0.2), SIMD2(0, -0.2)]
            if fo.contains(where: { furnTop(pl + $0) > 0.05 }) { continue }                                  // 저장 가구 둘레 20cm
            var nearDoor = false
            for d in m.doors {
                let pa = m.flat(d.a), pb = m.flat(d.b)
                let ab = SIMD2<Float>(pb.x - pa.x, pb.y - pa.y), L = simd_length(ab)
                guard L > 0.1 else { continue }
                let r = SIMD2<Float>(sp.x - pa.x, sp.z - pa.y), dir = ab / L
                let al = simd_dot(r, dir), of = abs(simd_dot(r, SIMD2<Float>(-dir.y, dir.x)))
                if al > -0.4 && al < L + 0.4 && of < 0.6 { nearDoor = true; break }
            }
            if nearDoor { continue }
            cand[c] = h
        }
        // 2) 덩어리 (네 방향 이웃)
        var seen = Set<Int32>()
        for (c0, _) in cand where !seen.contains(c0) {
            var comp: [Int32] = [], q = [c0]
            seen.insert(c0)
            var touch: Float?
            while let c = q.popLast() {
                comp.append(c)
                for n in [c - Int32(N), c + Int32(N), c - 1, c + 1] {
                    if let sh = liveShown[n] { touch = touch ?? sh }
                    if cand[n] != nil && !seen.contains(n) { seen.insert(n); q.append(n) }
                }
            }
            if let t = touch {                                                  // 이미 보인 덩어리에 이어지면 그 높이로 덧붙임
                guard comp.count >= 3 else { continue }
                for c in comp { liveShown[c] = t }
                liveDirty = true
            } else if comp.count >= 9 {
                let hs = comp.compactMap { cand[$0] }.sorted()
                let h = max(0.1, (hs[hs.count / 2] / 0.1).rounded() * 0.1)
                for c in comp { liveShown[c] = h }
                liveDirty = true
            }
        }
        guard liveDirty, now > liveDrawAt else { return }
        liveDirty = false
        liveDrawAt = now + 4
        // 팸 길찾기: 사물 칸 + 둘레 20cm (0.13.80: 저장 가구와 같은 몸 여유 — 전엔 둘레 한 칸(8cm)만 막아, 지금 스캔으로 생긴 가구 곁을
        // 지날 때 몸 앞뒤·옆이 가구 속에 크게 묻혔음)
        var lb = Set<Int>()
        for (c, _) in liveShown {
            let ci = Int(c), i0 = ci % N, j0 = ci / N
            for dj in -3...3 { for di in -3...3 where di * di + dj * dj <= 6 {
                let a = i0 + di, b = j0 + dj
                if a >= 0, b >= 0, a < N, b < N { lb.insert(b * N + a) }
            } }
        }
        if lb != liveBlock { liveBlock = lb; liveVer &+= 1 }
        // 같은 높이 칸을 큰 사각형으로
        var used = Set<Int32>()
        var rects: [(i0: Int, j0: Int, w: Int, d: Int, h: Float)] = []
        for c in liveShown.keys.sorted() where !used.contains(c) {
            let h = liveShown[c]!
            let ci = Int(c), i0 = ci % N, j0 = ci / N
            func same(_ i: Int, _ j: Int) -> Bool { let k = Int32(j * N + i); return !used.contains(k) && liveShown[k] == h }
            var w = 1
            while i0 + w < N && same(i0 + w, j0) { w += 1 }
            var d = 1
            rows: while j0 + d < N { for i in i0..<(i0 + w) where !same(i, j0 + d) { break rows }; d += 1 }
            for j in j0..<(j0 + d) { for i in i0..<(i0 + w) { used.insert(Int32(j * N + i)) } }
            rects.append((i0, j0, w, d, h))
        }
        liveEnt?.removeFromParent()
        let holder = Entity()
        var tops = [WMesh(), WMesh(), WMesh()], sides = [WMesh(), WMesh(), WMesh()]
        var perches: [Perch] = []
        let cell = NavGrid.cell
        for r in rects {
            let k = r.h < 0.6 ? 0 : (r.h < 1.0 ? 1 : 2)
            let c0 = nav.center(r.j0 * N + r.i0) - SIMD2<Float>(cell / 2, cell / 2)
            let x0 = c0.x, z0 = c0.y, x1 = x0 + Float(r.w) * cell, z1 = z0 + Float(r.d) * cell
            let cs = [SIMD2<Float>(x0, z0), SIMD2<Float>(x1, z0), SIMD2<Float>(x1, z1), SIMD2<Float>(x0, z1)].map { q -> SIMD3<Float> in
                let w = f.toSaved(SIMD3<Float>(q.x, 0, q.y)); return SIMD3<Float>(w.x, m.floorY, w.z)
            }
            let up = SIMD3<Float>(0, r.h, 0)
            func uv(_ p: SIMD3<Float>) -> SIMD2<Float> { SIMD2<Float>(p.x, p.z) / 0.8 }
            tops[k].quad(cs[0] + up, cs[1] + up, cs[2] + up, cs[3] + up, normal: SIMD3<Float>(0, 1, 0), uv: (uv(cs[0]), uv(cs[1]), uv(cs[2]), uv(cs[3])))
            let ctr = (cs[0] + cs[2]) / 2
            for (i0, i1) in [(0, 1), (1, 2), (2, 3), (3, 0)] {
                let a = cs[i0], b = cs[i1], L = simd_distance(a, b)
                let out = simd_normalize((a + b) / 2 - ctr)
                sides[k].quad(a, b, b + up, a + up, normal: out,
                              uv: (SIMD2<Float>(0, 0), SIMD2<Float>(L / 0.8, 0), SIMD2<Float>(L / 0.8, r.h / 0.8), SIMD2<Float>(0, r.h / 0.8)))
            }
            let sx = Float(r.w) * cell, sz = Float(r.d) * cell
            if r.h >= 0.2 && sx >= 0.24 && sz >= 0.24 {
                perches.append(Perch(center: SIMD3<Float>((x0 + x1) / 2, (s.room.floorY ?? 0) + r.h, (z0 + z1) / 2),
                                     ax: SIMD3<Float>(1, 0, 0), az: SIMD3<Float>(0, 0, 1), half: SIMD2<Float>(sx / 2 - 0.02, sz / 2 - 0.02)))
            }
        }
        for k in 0..<3 {
            let (tm, sm) = e.liveMats([0.4, 0.8, 1.2][k])
            if let t = tops[k].entity(tm, "live") { holder.addChild(t) }
            if let sd = sides[k].entity(sm, "live") { holder.addChild(sd) }
        }
        e.root.addChild(holder)
        liveEnt = holder
        livePerches = perches
        shelfFit = nil                                                     // 오를 면 다시 (탐험)
    }

    /// 몸 자리 (눈이 아니라 목 뒤: 눈에서 9cm 뒤·7cm 아래) — 고개만 숙이거나 돌려도 '문 자리 안'으로 잘못 알지 않게
    private func bodyPoint(_ h: simd_float4x4) -> SIMD3<Float> {
        var f = -simd_make_float3(h.columns.2); f.y = 0
        f = simd_length(f) > 1e-3 ? simd_normalize(f) : SIMD3<Float>(0, 0, -1)
        return simd_make_float3(h.columns.3) - f * 0.09 - SIMD3<Float>(0, 0.07, 0)
    }

    private func doorsTick(_ dt: Float, now: Double) {
        guard let s, let m = map, let f = fit, let h = head else { doorWant = nil; return }
        if doorSt.count != m.doors.count { doorSt = m.doors.map { _ in DoorSt() } }
        let eye = simd_make_float3(h.columns.3)
        let body = bodyPoint(h)
        let look = simd_normalize(-simd_make_float3(h.columns.2))
        let fy = s.room.floorY ?? (eye.y - 1.6)
        let check = now > doorAt
        if check { doorAt = now + 0.25 }
        var best: (Int, Float)?
        var cd: [(a: SIMD2<Float>, dir: SIMD2<Float>, nrm: SIMD2<Float>, len: Float, ht: Float)] = []
        defer { closedDoors = cd }
        var dl: [(c: SIMD2<Float>, dir: SIMD2<Float>, nrm: SIMD2<Float>, len: Float, open: Bool, why: String)] = []
        defer { doorLines = dl }
        var meshTris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt8, Double)]?     // 마지막 값 = 그 그물 조각이 새로 온 때
        var dbgBest: (Int, Float)?, dbgLine = ""
        for (i, d) in m.doors.enumerated() {
            let pa = m.flat(d.a), pb = m.flat(d.b)
            var a = f.toCurrent(SIMD3<Float>(pa.x, 0, pa.y))
            let b = f.toCurrent(SIMD3<Float>(pb.x, 0, pb.y))
            let ab = SIMD2<Float>(b.x - a.x, b.z - a.z), len = simd_length(ab)
            guard len > 0.2 else { continue }
            let dir = ab / len, nrm = SIMD2<Float>(-dir.y, dir.x)
            // 0.13.78 (어나더 스페이스 최종 규칙): 문 자리 = 방 A 입구 줄 ~ 방 B 입구 줄(벽 두께) 사이. 전엔 방 A 쪽 벽 면 한 줄 ±12cm 만 봐서
            // 두꺼운 벽에서 반대쪽 면 가까이 달린 닫힌 문짝은 그물에 잡히지 않아 '빈 문틀 = 열림'이 되고(현실 원 안 뜸, 팸이 지나감),
            // 닫힌 문 바로 앞(벽 면 8cm 안)에 서도 '문 자리에 섬 = 열림'이 됐음. 이제 두 줄 사이 가운데 줄을 기준으로 반 두께(ht)를 더해 봄
            var ht: Float = 0
            if let tb = d.toB {
                let qb = m.flat(d.a + tb)
                let cb = f.toCurrent(SIMD3<Float>(qb.x, 0, qb.y))
                let offB = simd_dot(SIMD2<Float>(cb.x - a.x, cb.z - a.z), nrm)
                ht = min(0.4, abs(offB) / 2)
                let sh = nrm * (offB / 2)
                a.x += sh.x; a.z += sh.y
            }
            let rel = SIMD2<Float>(body.x - a.x, body.z - a.z)
            let along = simd_dot(rel, dir), off = simd_dot(rel, nrm)
            let dist = simd_length(SIMD2<Float>(max(0, max(-along, along - len)), max(0, abs(off) - ht)))
            var st = doorSt[i]
            st.near = st.near ? dist < 1.2 : dist < 1.0                 // 곁: 1m 안, 1.2m 밖으로 나가야 멀어짐
            // 열림 증거 ① 문 자리에 섬 → 바로 열림, 2초 동안 닫힘 판정 막음.
            // 0.13.78 (어나더 스페이스 규칙): 몸(목 뒤)이 벽 두께 안 깊숙이(양 면에서 2cm 안쪽, 폭 양옆 10cm 안쪽) — 얇은 벽(10cm 밑)·두께 모름은 가운데 ±3cm.
            // 전엔 한쪽 면 ±8cm 라, 닫힌 문 바로 앞에 서거나 고개를 숙이기만 해도 '열림'이 되었음
            let standHalf: Float = 2 * ht >= 0.1 ? ht - 0.02 : 0.03
            let standing = along > 0.1 && along < len - 0.1 && abs(off) < standHalf
            if standing {
                if st.closed { doorLog("문\(i) 열림: 문 자리에 섬") }
                st.viewT = 0; st.peak = 0
                st.closed = false; st.openUntil = max(st.openUntil, now + 2); st.openEv = 0; st.closeEv = 0; st.openedAt = now; st.byMesh = false; st.why = "문 자리에 섬"
            }
            // 어느 쪽에 있는지 (문 면 12cm 밖에서만 바꿈 — 문턱에서 오락가락하지 않게). 열린 문을 건너가면 6초 동안 닫힘으로 안 바뀜
            if abs(off) > ht + 0.12 {
                let sd: Float = off > 0 ? 1 : -1
                if st.side != 0 && sd != st.side && !st.closed { st.openUntil = max(st.openUntil, now + 6) }
                st.side = sd
            }
            // 0.13.78 (어나더 스페이스 최종 규칙): 열린 뒤 3초 넘어 곁(1m)에서 문 자리를 바라본 시간 — 정말 열렸다면 바라보는 동안 비전프로가
            // 문틀 그물을 고쳐 보냄. 그대로 막혀 있으면 닫힌 문(잘못 열림으로 안 것을 되돌림). 전엔 '새로 온 그물'만 닫힘 증거라,
            // 잘못 열림이 된 닫힌 문은 문짝이 움직이지 않아 그물이 다시 오지 않으면 끝내 닫힘으로 못 돌아갔음
            if !st.closed && st.near && now - st.openedAt > 3,
               let hy = gazeHitsDoor(eye: eye, look: look, a: a, dir: dir, nrm: nrm, len: len, ht: ht, fy: fy), hy > 0.05, hy < 2.3 {
                st.viewT += Float(dt)
            }
            // 문틀 그물 검사 (곁의 문, 0.25초마다): 문 자리를 가로지르는 쪽을 향한 면(법선 성분 > 0.75)만, 바닥·천장 분류 뺌,
            // 문틀 안쪽(양옆 8cm 뺀 폭 × 높이 0.3~1.9m)을 10cm 칸으로, 면 전체를 4cm 격자로 찍어 덮인 칸을 셈
            if check && !d.glass && dist < 4 {
                if meshTris == nil {
                    var t: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt8, Double)] = []
                    for c in s.room.meshCopies(near: SIMD3<Float>(eye.x, fy, eye.z), r: 6) {
                        let at = s.room.meshUpdated[c.id] ?? 0
                        t += c.tris.map { ($0.0, $0.1, $0.2, $0.3, at) }
                    }
                    meshTris = t
                }
                let cols = max(1, Int((len - 0.16) / 0.1)), rows = 16
                var hit = Set<Int>(), fresh = Set<Int>(), jamb = Set<Int>()
                let freshFrom = st.openedAt + 3
                let n3 = SIMD3<Float>(nrm.x, 0, nrm.y)
                for (p0, p1, p2, cl, isNew) in meshTris ?? [] where cl != MeshCls.floor && cl != MeshCls.ceiling {
                    let newer = isNew > freshFrom
                    let c = (p0 + p1 + p2) / 3
                    let rc = SIMD2<Float>(c.x - a.x, c.z - a.z)
                    guard abs(simd_dot(rc, nrm)) < ht + 0.2, simd_dot(rc, dir) > -0.45, simd_dot(rc, dir) < len + 0.45 else { continue }   // 양옆 벽 칸(35cm)까지
                    let cr = simd_cross(p1 - p0, p2 - p0), l = simd_length(cr)
                    guard l > 1e-8, abs(simd_dot(cr / l, n3)) > 0.75 else { continue }
                    let e = max(simd_distance(p0, p1), simd_distance(p1, p2), simd_distance(p2, p0))
                    let k = min(8, max(1, Int(e / 0.04)))
                    for ii in 0...k { for jj in 0...(k - ii) {
                        let q = p0 + (p1 - p0) * (Float(ii) / Float(k)) + (p2 - p0) * (Float(jj) / Float(k))
                        let rq = SIMD2<Float>(q.x - a.x, q.z - a.z)
                        let al = simd_dot(rq, dir) - 0.08, hh = q.y - fy
                        guard abs(simd_dot(rq, nrm)) < ht + 0.12, hh > 0.3, hh < 1.9 else { continue }      // 어나더 스페이스: 두 입구 줄 사이 + 앞뒤 12cm
                        // 문 양옆 벽(문틀 밖 5~35cm): 둘레가 스캔됐는지 보는 칸 (10cm, 한쪽 3칸 × 16줄)
                        let ra = al + 0.08
                        if ra > -0.35 && ra < -0.05 { jamb.insert(min(rows - 1, Int((hh - 0.3) / 0.1)) * 6 + min(2, Int((ra + 0.35) / 0.1))) }
                        if ra > len + 0.05 && ra < len + 0.35 { jamb.insert(min(rows - 1, Int((hh - 0.3) / 0.1)) * 6 + 3 + min(2, Int((ra - len - 0.05) / 0.1))) }
                        guard al >= 0, al < len - 0.16 else { continue }
                        let cell = min(rows - 1, Int((hh - 0.3) / 0.1)) * cols + min(cols - 1, Int(al / 0.1))
                        hit.insert(cell)
                        if newer { fresh.insert(cell) }
                    } }
                }
                st.ratio = Float(hit.count) / Float(cols * rows)
                st.checks += 1
                if st.closed {
                    // 열림 증거 ② 문틀 그물이 30% 밑으로 1.5초 넘게, 검사 2번 넘게 — 0.13.21: 그리고 문 양옆 벽이 60% 넘게 스캔돼 있을 때만.
                    // (문짝이 아직 스캔되지 않아 그물이 비어 있는 것을 '열림'으로 봐서, 닫힌 문인데도 현실 원이 한참 안 떠 부딪혔음 —
                    //  비어 있음은 둘레가 스캔됐을 때만 열림의 증거. 모르면 닫힘)
                    //  (한쪽만 봐도 됨: 문이 구석 벽에 붙어 반대쪽 벽이 없을 수 있음)
                    let l = jamb.filter { $0 % 6 < 3 }.count, r = jamb.count - l
                    let seen = Float(max(l, r)) / Float(3 * rows)
                    st.seenJ = seen
                    // 0.13.78 (어나더 스페이스): 닫혀 있는 동안 가장 많이 막혔던 때(55%↑)보다 15% 넘게 줄면 문짝이 움직이기 시작한 것 → 열림 증거
                    st.peak = max(st.peak, st.ratio)
                    // 0.13.80: 줄어든 뒤에도 절반 넘게 막혀 있으면 열림이 아님 — 0.13.79 는 '15% 넘게 줄면'만 봐서, 닫힌 문(98%)이 그물 흔들림으로
                    // 80% 로 읽히자 열림이 돼 현실 원이 사라지고 고양이는 너머를 못 봐 문 앞에 멍하니 서 있었음(테스트 표시 '문틀 줄어듦 98→80%').
                    // 어나더 스페이스는 덮임을 쌓아 둔 값(쉽게 줄지 않음)으로 재지만 여기는 그 순간의 그물로 재므로, 열리는 문짝처럼 크게(45% 밑까지) 줄 때만
                    let dropped = st.peak > 0.55 && st.ratio < min(st.peak - 0.15, 0.45)
                    if (st.ratio < 0.30 && seen > 0.6) || dropped { st.openEv += 0.25; if st.openEv >= 1.5 && st.checks >= 2 {
                        st.closed = false; st.openUntil = now + 5; st.openEv = 0; st.openedAt = now; st.byMesh = true; st.viewT = 0
                        st.why = dropped ? "문틀 줄어듦 \(Int(st.peak * 100))→\(Int(st.ratio * 100))%" : "빈 문틀 \(Int(st.ratio * 100))%·둘레 \(Int(seen * 100))%"
                        st.peak = 0; doorLog("문\(i) 열림: \(st.why)")
                    } } else { st.openEv = 0 }
                } else if now > st.openUntil {
                    // 닫힘 증거: 열린 뒤 3초 넘어 새로 온 그물이 문틀을 55%↑ 덮음이 1초 이어짐
                    // 0.13.21: 그물이 '비어서' 열림으로 본 문은 그때 문틀에 옛 그물이 없었으니, 지금 덮인 그물은 모두 새것 → 전체 비율로 봄.
                    // (새로 온 그물만 세면, 열림 판정 직후 3초 안에 문짝이 스캔된 경우 그 뒤 그물 조각이 안 바뀌어 영영 닫힘으로 못 돌아갔음)
                    let fr = st.byMesh ? st.ratio : Float(fresh.count) / Float(cols * rows)
                    let viewed = st.viewT > 2.5 && st.ratio > 0.55                  // 바라봤는데도 그대로 막혀 있음 (어나더 스페이스)
                    if (fr > 0.55 || viewed) && !standing { st.closeEv += 0.25; if st.closeEv >= 1 {
                        st.closed = true; st.closeEv = 0; st.checks = 0; st.viewT = 0; st.peak = st.ratio
                        st.why = viewed && fr <= 0.55 ? "바라봐도 막힘 \(Int(st.ratio * 100))%" : "문틀 덮임 \(Int(fr * 100))%"; doorLog("문\(i) 닫힘: \(st.why)")
                    } } else { st.closeEv = 0 }
                }
            }
            if d.glass && !standing { st.closed = true }       // 유리문·통창: 늘 닫힘
            doorSt[i] = st
            // 팸이 지나가려면 (0.13.63): 문이 열림 + 문 양쪽 바닥(문에서 35·60·85cm)이 지금 스캔으로 보였어야 — 조금 열린 문을 '열림'으로 알아도
            // 너머를 본 적이 없으면(스캔 안 된 방) 지나가지 않음. 한 번 보이면 그대로
            var petOpen = !st.closed
            if petOpen && !doorBeyondSeen.contains(i) {
                let nav = s.room.nav
                let c2 = SIMD2<Float>(a.x, a.z) + dir * (len / 2)
                var ok = true
                for sg: Float in [-1, 1] {
                    var n = 0
                    for k: Float in [0.35, 0.6, 0.85] { let q = c2 + nrm * (sg * (k + ht)); if let ix = nav.index(q.x, q.y), nav.seen[ix] == 1 { n += 1 } }
                    if n < 2 { ok = false }
                }
                if ok { doorBeyondSeen.insert(i) } else { petOpen = false }
            }
            if !petOpen { cd.append((SIMD2<Float>(a.x, a.z), dir, nrm, len, ht)) }
            dl.append((SIMD2<Float>(a.x, a.z) + dir * (len / 2), dir, nrm, len, petOpen, "문\(i) \(st.closed ? "닫힘" : "열림")(\(st.why))\(d.glass ? " 유리" : "")"))
            if dbgBest == nil || dist < dbgBest!.1 {
                dbgBest = (i, dist)
                dbgLine = "문\(i) \(st.closed ? "닫힘" : "열림")(\(st.why)) · 팸 \(petOpen ? "지나감" : "못 지나감")\(!st.closed && !petOpen ? "(너머 못 봄)" : "")"
                    + "\n\(String(format: "%.1f", dist))m\(st.near ? " 곁" : "") · 문틀 \(Int(st.ratio * 100))% 둘레 \(Int(st.seenJ * 100))% · 벽 \(d.toB == nil ? "?" : "\(Int(ht * 200))")cm\(d.glass ? " · 유리" : "")"
            }
            // 바라봄: 시선(3D)이 문 자리 상자(양옆 35cm·앞뒤 15cm 여유)에 닿는 곳의 높이가 바닥 5cm~2.3m
            guard st.closed && st.near else { continue }
            if let hitY = gazeHitsDoor(eye: eye, look: look, a: a, dir: dir, nrm: nrm, len: len, ht: ht, fy: fy), hitY > 0.05, hitY < 2.3 {
                if best == nil || dist < best!.1 { best = (i, dist) }
            }
        }
        if let i = best?.0 {
            let hb = (m.doors[i].toB ?? .zero) / 2                          // 문 자리 가운데 (벽 두께 반)
            let pa = m.flat(m.doors[i].a + hb), pb = m.flat(m.doors[i].b + hb)
            let c = f.toCurrent(SIMD3<Float>((pa.x + pb.x) / 2, 0, (pa.y + pb.y) / 2))
            doorWant = SIMD3<Float>(c.x, eye.y, c.z)
            doorWantAt = now
            autoDoor = i
        } else if let a = autoDoor, a < doorSt.count, !doorSt[a].closed || !doorSt[a].near {
            doorWant = nil                                                   // 문이 열림이 되었거나 멀어짐 → 바로 거둠 (유지 시간 없이)
        } else if now - doorWantAt > 0.7 {                                 // 한 번 보면 0.7초 동안은 시선이 잠깐 벗어나도 유지
            doorWant = nil
        }
        if let d = dismissedDoor, d < doorSt.count, !doorSt[d].near || !doorSt[d].closed { dismissedDoor = nil }
        if let b = dbgBest?.0 {
            var g = ""
            if doorSt[b].closed && doorSt[b].near { g = best?.0 == b ? " · 바라봄" : " · 시선 안 닿음" }
            if dismissedDoor == b { g += " · 더블탭으로 닫음" }
            doorDbg = dbgLine + g
        } else { doorDbg = m.doors.isEmpty ? "문 없음(저장 공간)" : "" }
    }

    /// 시선이 문 자리 상자에 닿으면 그 높이(바닥에서), 아니면 nil. 바닥에 먼저 닿으면 nil (아래를 보면 켜지지 않게)
    private func gazeHitsDoor(eye: SIMD3<Float>, look: SIMD3<Float>, a: SIMD3<Float>, dir: SIMD2<Float>, nrm: SIMD2<Float>, len: Float, ht: Float = 0, fy: Float) -> Float? {
        // 문 면까지 (앞뒤 15cm 여유 안에서 가장 가까운 면)
        let o = SIMD2<Float>(eye.x - a.x, eye.z - a.z)
        let vn = look.x * nrm.x + look.z * nrm.y
        let on = simd_dot(o, nrm)
        guard abs(vn) > 1e-3 else { return nil }
        var tHit: Float = -1
        for plane: Float in [0, -(ht + 0.15), ht + 0.15] { let t = (plane - on) / vn; if t > 0 && (tHit < 0 || t < tHit) { tHit = t } }
        guard tHit > 0, tHit < 4 else { return nil }
        // 바닥에 먼저 닿으면 아님
        if look.y < -1e-3 { let tf = (fy - eye.y) / look.y; if tf > 0 && tf < tHit { return nil } }
        let p = eye + look * tHit
        let al = (p.x - a.x) * dir.x + (p.z - a.z) * dir.y
        guard al > -0.35, al < len + 0.35 else { return nil }
        return p.y - fy
    }

    /// 더블탭: 현실 원 켜고 끔. 닫힌 문 앞 자동 현실 원을 닫으면 그 문에서 벗어날 때까지 다시 안 켬
    func doubleTapped() {
        guard phase == .on || phase == .entering else { return }
        if autoPeekOn { dismissedDoor = autoDoor; freePeek = false; return }
        freePeek.toggle()
    }
    private var autoPeekOn: Bool { doorWant != nil && autoDoor != nil && dismissedDoor != autoDoor }

    private func circleTick(_ dt: Float) {
        guard let h = head else { return }
        let hp = simd_make_float3(h.columns.3)
        let look = simd_normalize(-simd_make_float3(h.columns.2))
        let on = (phase == .on || phase == .entering) && (freePeek || autoPeekOn)
        // 켜질 때 6/초, 꺼질 때 16/초 (빨리 사라짐), 부드러운 곡선
        circleK += ((on ? 1 : 0) - circleK) * min(1, dt * (on ? 6 : 16))
        circle.isEnabled = circleK > 0.02
        guard circle.isEnabled else { return }
        // 자리: 시선 정면 60cm (닫힌 문이 더 가까우면 그 앞 8cm, 최소 18cm). 시선에 거의 붙어 따라감(30/초)
        var dist: Float = 0.6
        if autoPeekOn, let w = doorWant {
            let dd = simd_distance(SIMD2<Float>(w.x, w.z), SIMD2<Float>(hp.x, hp.z))
            dist = max(0.18, min(0.6, dd - 0.08))
        }
        let want = hp + look * dist
        let k = min(1, dt * 30)
        circle.position = circle.position + (want - circle.position) * k
        circle.orientation = simd_slerp(circle.orientation, simd_quatf(from: SIMD3<Float>(0, 0, 1), to: -look), k)
        let sm = circleK * circleK * (3 - 2 * circleK)
        circle.scale = SIMD3<Float>(repeating: max(0.001, dist * 0.25 * sm))
    }

    // MARK: 소리
    private func startAmbience() {
        guard let s else { return }
        let time = WalkTime.at(s.hour, sun: WalkWeather.shared.sun).rawValue
        let w = wx.rawValue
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
            for p in places { let pool = await lib.eventPool(p, w, time); if !pool.isEmpty { ambPool = pool; break } }
            // 날씨 소리 겹 (비·바람·눈 등)
            if w != "clear", let place0 = places.first, let wl = await lib.weatherLayer(w, place: place0), let wu = await lib.loopFile(wl),
               let wr = try? AudioFileResource.load(contentsOf: wu, withName: nil, configuration: .init(loadingStrategy: .stream, shouldLoop: true)) {
                let c2 = holder.playAudio(wr)
                c2.gain = -60
                c2.fade(to: -7, duration: 2.5)
            }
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


// MARK: - 공간·가구 편집 (0.14.38)

/// 편집 중 공간 안 가구 상자 (손으로 집어 끌면 옮겨짐 — PlayView)
struct EditBoxTag: Component { var index: Int = 0 }

extension WalkWorld {
    /// 편집 창에서 고친 것을 공간 안에 보임 (어나더 스페이스 '가구 맞추기'처럼): 가상 세계를 잠시 걷어 현실이 보이게 하고,
    /// 스캔 가구(비운 곳 뺀)는 옅은 회색, 손으로 놓은 가구는 노란 반투명 상자 (고른 것 주황, 겹치면 빨강). 상자는 손으로 집어 끌 수 있음
    func showEdit(_ e: SpaceEdits, scan g: SpaceEdit.Grid, sel: Int?, overlap: Bool) {
        guard phase == .on, let m = map else { return }
        if !editing {
            editing = true
            EditBoxTag.registerComponent()
            root.addChild(editRoot)
        }
        let ex3 = SIMD3<Float>(m.ex.x, 0, m.ex.y), ez3 = SIMD3<Float>(m.ez.x, 0, m.ez.y)
        // 스캔 가구 (바뀔 때만 다시 — 윗면 + 낮은 이웃 쪽 옆면만)
        if editScanFurn != g.furn {
            editScanFurn = g.furn
            editScanEnt?.removeFromParent()
            var w = WMesh()
            let fc = g.furnCell, hc = fc / 2
            for (k, top) in g.furn where top >= SpaceEdit.minFurn {
                let c2 = m.flat(g.keyCenter(k))
                let c = SIMD3<Float>(c2.x, m.floorY, c2.y)
                func P(_ a: Float, _ y: Float, _ b: Float) -> SIMD3<Float> { c + ex3 * a + ez3 * b + SIMD3<Float>(0, y, 0) }
                w.quad(P(-hc, top, -hc), P(hc, top, -hc), P(hc, top, hc), P(-hc, top, hc), normal: SIMD3<Float>(0, 1, 0))
                for (d, a0, b0, a1, b1) in [(SIMD2<Int32>(1, 0), hc, -hc, hc, hc), (SIMD2<Int32>(-1, 0), -hc, hc, -hc, -hc),
                                            (SIMD2<Int32>(0, 1), hc, hc, -hc, hc), (SIMD2<Int32>(0, -1), -hc, -hc, hc, -hc)] {
                    let nb = g.furn[k &+ d] ?? 0
                    guard nb < top - 0.01 else { continue }
                    w.quad(P(a0, nb, b0), P(a1, nb, b1), P(a1, top, b1), P(a0, top, b0))
                }
            }
            var mat = UnlitMaterial(color: UIColor(white: 0.88, alpha: 1))
            mat.blending = .transparent(opacity: .init(floatLiteral: 0.32))
            mat.writesDepth = false
            mat.faceCulling = .none
            if let ent = w.entity(mat, "editScan") { editRoot.addChild(ent); editScanEnt = ent } else { editScanEnt = nil }
        }
        // 손으로 놓은 상자 (수가 같으면 엔티티를 그대로 두고 모양·자리만 — 끄는 동안 손이 잡은 상자가 사라지지 않게)
        if editBoxEnts.count != e.adds.count {
            for b in editBoxEnts { b.removeFromParent() }
            editBoxEnts = e.adds.indices.map { _ in ModelEntity() }
            editBoxShown = []
            editStyle = []
            for b in editBoxEnts { editRoot.addChild(b) }
        }
        for (i, b) in e.adds.enumerated() {
            let ent = editBoxEnts[i]
            ent.components.set(EditBoxTag(index: i))
            if i >= editBoxShown.count || editBoxShown[i].w != b.w || editBoxShown[i].d != b.d || editBoxShown[i].h != b.h {
                ent.model = ModelComponent(mesh: .generateBox(width: b.w, height: b.h, depth: b.d), materials: [])
                ent.components.set(CollisionComponent(shapes: [.generateBox(width: b.w, height: b.h, depth: b.d)]))
                ent.components.set(InputTargetComponent())
                ent.components.set(HoverEffectComponent())
            }
            let c2 = m.flat(SIMD2<Float>(b.cx, b.cz))
            ent.transform = Transform(scale: .one, rotation: simd_quatf(from: SIMD3<Float>(1, 0, 0), to: simd_normalize(ex3)),
                                      translation: SIMD3<Float>(c2.x, m.floorY + b.y + b.h / 2, c2.y))
            let style = sel == i ? (overlap ? 2 : 1) : 0
            if i >= editStyle.count || editStyle[i] != style || i >= editBoxShown.count || editBoxShown[i].w != b.w || editBoxShown[i].d != b.d || editBoxShown[i].h != b.h {
                let col: UIColor = style == 2 ? UIColor(red: 1, green: 0.3, blue: 0.25, alpha: 1) : (style == 1 ? UIColor(red: 1, green: 0.6, blue: 0.2, alpha: 1) : UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1))
                var mat = UnlitMaterial(color: col)
                mat.blending = .transparent(opacity: .init(floatLiteral: style == 0 ? 0.45 : 0.6))
                mat.writesDepth = false
                ent.model?.materials = [mat]
            }
        }
        editBoxShown = e.adds
        editStyle = e.adds.indices.map { sel == $0 ? (overlap ? 2 : 1) : 0 }
    }

    /// 편집 중엔 가상 세계를 걷고(현실 + 가구 상자), 끝나면 다시 나타남 (0.6초)
    fileprivate func editTick(_ dt: Float) {
        let goal: Float = editing ? 0 : 1
        guard abs(envOpacity - goal) > 0.001 else { return }
        envOpacity = goal > envOpacity ? min(goal, envOpacity + dt / 0.6) : max(goal, envOpacity - dt / 0.6)
        applyOpacity()
    }

    /// 편집 창을 닫음: 상자를 걷고, 고친 공간(nm)이 있으면 그 모습으로 가상 세계를 새로 만들어 다시 보임.
    /// 팸 길찾기·몸 둘레 여유·오를 면이 새 공간을 쓰고, 가구 위에 있던 팸은 먼저 내려오고 새 가구 속에 선 팸은 트인 쪽으로 걸어 나옴
    func endEdit(_ nm: WalkMap?) {
        let was = editing
        editing = false
        editDrag = nil
        editRoot.removeFromParent()
        editRoot.children.removeAll()
        editBoxEnts = []; editBoxShown = []; editStyle = []
        editScanFurn = nil; editScanEnt = nil
        guard let nm, phase == .on, let old = env else { return }
        // 바뀐 것이 없으면 세계를 그대로 (걷었던 것만 다시 나타남)
        if let cur = map, cur.walk == nm.walk, cur.furn == nm.furn, cur.W == nm.W, cur.H == nm.H, cur.walls.count == nm.walls.count { return }
        map = nm
        furnCache = nm.furnMap
        clearCache = WalkNavMask.clearGrid(nm, furn: furnCache, r: 0.2)
        oldEnv?.root.removeFromParent(); oldEnv = nil
        old.root.removeFromParent()
        let e = WalkEnv(map: nm, place: place, seed: seed, time: WalkTime.at(s?.hour ?? 14, sun: WalkWeather.shared.sun), wx: wx)
        env = e
        makeBlankys(e, nm)
        root.addChild(e.root)
        if place == .greenhouse { life?.remove(); life = ExploreLife(env: e) }
        shelfFit = nil
        if !was { envOpacity = 0 }
        applyOpacity()
        if let s, let nav = navMask {
            for d in s.dogs where d.pid == s.walkPid || d.pid == s.explorePid { d.spaceChanged { nav.ok($0.x, $0.y) } }
        }
    }

    /// 지도에 그릴 나와 팸 자리 (평면 좌표) — 편집 창
    func editMarks() -> (me: (SIMD2<Float>, SIMD2<Float>)?, pets: [SIMD2<Float>]) {
        guard let s, let f = fit, let m = map else { return (nil, []) }
        func pl(_ p: SIMD3<Float>) -> SIMD2<Float> { let q = f.toSaved(p); return m.plane(SIMD2<Float>(q.x, q.z)) }
        var me: (SIMD2<Float>, SIMD2<Float>)?
        if let h = s.room.head() {
            let p = simd_make_float3(h.columns.3), fw = -simd_make_float3(h.columns.2)
            let a = pl(p), d = pl(p + SIMD3<Float>(fw.x, 0, fw.z)) - a
            if simd_length(d) > 1e-3 { me = (a, simd_normalize(d)) }
        }
        let pets = s.dogs.filter { $0.pid == s.walkPid || $0.pid == s.explorePid }.map { pl($0.pos) }
        return (me, pets)
    }

    /// 공간 안에서 상자를 손으로 집어 끎 (지금 좌표 → 평면, 5cm 단위)
    func dragEditBox(_ ent: Entity, to p: SIMD3<Float>) {
        guard editing, let tag = ent.components[EditBoxTag.self], let f = fit, let m = map, let model = SpaceEditLive.model else { return }
        let q = f.toSaved(p)
        let pl = m.plane(SIMD2<Float>(q.x, q.z))
        if editDrag == nil {
            guard tag.index < model.boxes.count else { return }
            model.sel = tag.index
            model.beginDrag()
            editDrag = (tag.index, model.boxes[tag.index], pl, false)
        }
        guard var d = editDrag else { return }
        var b = d.b
        b.cx = SpaceEditModel.snap(d.b.cx - d.b.w / 2 + (pl.x - d.p.x)) + d.b.w / 2
        b.cz = SpaceEditModel.snap(d.b.cz - d.b.d / 2 + (pl.y - d.p.y)) + d.b.d / 2
        if simd_distance(pl, d.p) > 0.02 { d.moved = true; editDrag = d }
        model.setBox(d.i, b)
    }

    func dropEditBox() {
        guard let d = editDrag else { return }
        editDrag = nil
        SpaceEditLive.model?.endDrag(moved: d.moved)
    }
}
