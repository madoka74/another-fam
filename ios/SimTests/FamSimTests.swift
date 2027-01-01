import XCTest
import SwiftUI
import UIKit
import RealityKit
@testable import AnotherFam

// 화면 없는 시뮬레이션 (0.14.11): 비전프로 시뮬레이터에서 진짜 팸 엔진(Dog·Prop·길찾기·물리 면)을 그대로 돌리고,
// 앱 안 이상 동작 감시(FamCore/Anomaly — 기기에서 쓰는 것과 같은 계산)로 종류별 수를 셈.
// 팸은 Breeds.all 의 모든 종을 한 가족으로 넣음 — 새 종을 넣으면 따로 고치지 않아도 같은 시험에 들어감.
// 사람 손 대신 '안았다 그 자리에서 놓기(simDrop)'·'매트 위에서 간식 놓기(simHide)'만 함 (앱의 같은 길을 그대로 탐).
// 숫자는 SIM_OUT(없으면 임시 폴더)의 fam-sim.json 과 표준 출력 'SIMRESULT' 줄로 내고, 기준과 견주기는 tools/sim_compare.py 가 함.

private struct SimHost: View {
    let root: Entity
    var body: some View { RealityView { c in c.add(root) } }
}

/// 시험 장면의 물리 시계 (RealityKit 이 그릴 때마다 나아간 시간의 합)
final class SimPhysClock {
    var t: Double = 0
    var at = Date()
}

@MainActor
final class FamSimTests: XCTestCase {
    struct SimScene {
        let name: String
        let seconds: Double
        let every: Double
        let props: [(id: String, at: SIMD3<Float>, yaw: Float)]
        /// 0.14.36 이 장면 가족의 나이 (날, 종 차례로 돌려 씀 — 비우면 젊은 어른 280일)
        var ages: [Double] = []
        let poke: (@MainActor (PlaySession, [Prop], Int) -> Void)?
    }

    /// 던진 수 (fetch 장면)
    static var simThrows = 0

    /// 0.14.47 움직임을 세는 시험은 털 겹을 그리지 않음 (그림을 보지 않음 — 몸 셈은 같음). 그리는 것은 testDrawHold 가 따로 봄
    override func setUp() async throws { DogSkin.noDraw = true; Prop.stillOn = true }      // 0.14.88 장난감 재우기 켠 채로 시험

    /// 시험 가족: 모든 종 하나씩, 젊은 어른(약 280일)
    static func family(now: Double, ages: [Double] = []) -> Family {
        var f = Family()
        for (i, b) in Breeds.all.enumerated() {
            var p = PetState()
            p.species = b.id
            p.name = b.name
            let days = ages.isEmpty ? 280 : ages[i % ages.count]
            p.born = now - days / max(0.01, b.rate) * 86400
            p.lastSim = now
            p.bond = 0.6; p.love = 0.8; p.energy = 0.9; p.fun = 0.5; p.food = 0.7; p.water = 0.8; p.potty = 0.9
            p.together = true
            f.pets.append(p)
        }
        f.active = f.pets.first?.id ?? ""
        return f
    }

    static var scenes: [SimScene] {
        let scale = Double(ProcessInfo.processInfo.environment["SIM_SCALE"] ?? "") ?? 1
        func len(_ v: Double) -> Double { max(30, v * scale) }
        return [
            // 아무 물건 없이 노는 방 (걷기·돌기·서로 어울리기의 바탕 수)
            SimScene(name: "room", seconds: len(180), every: 999, props: [], poke: nil),
            // 캣휠: 40초마다 다음 팸을 바퀴 안에 내려놓음 (고양이는 타고, 강아지는 내려섬)
            SimScene(name: "catwheel", seconds: len(240), every: 40, props: [("catwheel", SIMD3<Float>(0, 0, -2.0), 0)]) { s, ps, k in
                guard let w = ps.first, !s.dogs.isEmpty else { return }
                let d = s.dogs[k % s.dogs.count]
                // 12/27: 누가 타고 있으면 이번엔 놓지 않음 — 달리는 샴 위에 시험이 다른 팸을 떨어뜨려 놓고 '팸끼리 겹침'으로 셌음 (같은 코드가 1~5번으로 흔들림)
                if s.dogs.contains(where: { $0 !== d && simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), SIMD2<Float>(w.pos.x, w.pos.z)) < 0.30 }) { return }
                d.simDrop(at: w.pos + SIMD3<Float>(0, Specs.wheelTrackY + 0.15, 0))
            },
            // 해먹: 40초마다 다음 팸을 해먹 위에 내려놓음
            SimScene(name: "hammock", seconds: len(240), every: 40, props: [("hammock", SIMD3<Float>(0.5, 0, -2.0), 0)]) { s, ps, k in
                guard let h = ps.first, !s.dogs.isEmpty else { return }
                let d = s.dogs[k % s.dogs.count]
                let top = h.top(at: h.pos) ?? 0.35
                d.simDrop(at: h.pos + SIMD3<Float>(0, top + 0.12, 0))
            },
            // 간식 매트: 60초마다 간식 셋(강아지용·고양이용 섞어)을 매트에 숨김
            SimScene(name: "snuffle", seconds: len(240), every: 60, props: [("snuffle", SIMD3<Float>(-0.4, 0, -1.9), 0.3)]) { s, ps, k in
                guard let m = ps.first else { return }
                let offs: [SIMD3<Float>] = [SIMD3<Float>(0.08, 0.1, 0.05), SIMD3<Float>(-0.1, 0.1, -0.04), SIMD3<Float>(0.02, 0.1, -0.08)]
                for (i, o) in offs.enumerated() { s.simHide(m, item: (k + i) % 2 == 0 ? "treat" : "cat_treat", at: m.pos + o) }
            },
            // 간식 매트, 다시 켠 뒤: 저장된 간식 셋을 되살리기만 함 (숨기는 소리·냄새 알림 없이) — 팸이 저절로 찾아 먹는지
            SimScene(name: "snuffle_restart", seconds: len(240), every: 999, props: [("snuffle", SIMD3<Float>(-0.4, 0, -1.9), 0.3)]) { s, ps, _ in
                guard let m = ps.first else { return }
                s.simRestore(m, spots: [0.08, 0.05, -0.10, -0.04, 0.02, -0.08], items: ["treat", "cat_treat", "treat"])
            },
            // 터널: 놓아 두고 저절로 드나드는 것 (어릴수록 좋아함)
            SimScene(name: "tunnel", seconds: len(240), every: 999, props: [("tunnel", SIMD3<Float>(0.4, 0, -1.8), 0.6)], poke: nil),
            // 던진 장난감 물어 오기: 20초마다 공을 집어 들고(둘레 팸이 눈여겨봄) 1.5초 뒤 왼쪽·오른쪽 앞 2m 남짓으로 번갈아 던짐.
            // 팸이 물고 있는 동안은 건너뜀. 물어 와 내 앞에 내려놓은 수(fetched)와 못 물어 온 수(fetch_missed)를 셈 — 0.14.10 '던진 건 한 번도 못 묾'
            SimScene(name: "fetch", seconds: len(240), every: 0.5, props: [("ball", SIMD3<Float>(0.2, 0.05, -0.7), 0)]) { s, ps, k in
                guard let b = ps.first else { return }
                let cyc = k % 40
                if cyc == 0 {
                    guard b.heldBy == nil, !b.inMouth else { return }
                    s.simLift(b, at: SIMD3<Float>(0.15, 1.1, -0.35))
                } else if cyc == 3, b.heldBy != nil {
                    let side: Float = (k / 40) % 2 == 0 ? 1 : -1
                    s.simThrow(b, vel: SIMD3<Float>(0.9 * side, 1.5, -2.4))
                    FamSimTests.simThrows += 1
                }
            },
            // 0.14.36 오르내리기 (형선님 12/21 4번 '방석 같은 곳에 오를 때 뒤쪽 절반·뒷다리 묻힘, 내려올 때 뒤가 겹침 — 모든 종, 특히 아기'):
            // 잠자리(둘레 쿠션 9.4cm)·방석·스크래처·화장실·계단을 놓고, 5초마다 다음 팸을 물건 하나 건너편 45cm 에 세워 물건을 가로질러 걸어가게 함.
            // 발바닥·몸통 밑이 그 밑 면 속으로 든 것(뜸·가라앉음 '… 묻힘')을 셈. 아기(40일)·어린(100일)·어른(280일) 세 번
            climbScene("climb_baby", ages: [40], len: len(200)),
            climbScene("climb_young", ages: [100], len: len(200)),
            climbScene("climb", ages: [280], len: len(200)),
            // 산책 (현실 모드): 사람이 방 안을 네모(2.4m × 1.6m)로 돌며 걷고(초당 0.6m, 10초마다 3초 섬) 강아지 종을 차례로 줄에 맴 —
            // 줄에 끌려가며 미끄러지는지·멈추는지·겹치는지. 가상 산책·고양이 탐험은 스캔한 산책 공간과 날씨가 있어야 해 여기서는 못 돌림
            SimScene(name: "walk", seconds: len(240), every: 0.05, props: []) { s, _, k in
                let t = Double(k) * 0.05
                let walkers = s.dogs.filter { $0.kind == .dog }
                guard !walkers.isEmpty else { return }
                let span = max(20, (len(240) - 3) / Double(walkers.count))
                let d = walkers[min(walkers.count - 1, Int(t / span))]
                if s.walkPid != d.pid {
                    if let o = s.walkPid { s.setWalking(o, false) }
                    s.setWalking(d.pid, true)
                }
                let cyc = t.truncatingRemainder(dividingBy: 10)
                let walked = Float(0.6 * ((t / 10).rounded(.down) * 7 + min(cyc, 7)))
                let hx: Float = 1.2, hz: Float = 0.8, cz: Float = -1.2
                let per = 4 * (hx + hz)
                var u = walked.truncatingRemainder(dividingBy: per)
                var p = SIMD2<Float>(-hx, -hz), dir = SIMD2<Float>(1, 0)
                for (len2, d2) in [(2 * hx, SIMD2<Float>(1, 0)), (2 * hz, SIMD2<Float>(0, 1)), (2 * hx, SIMD2<Float>(-1, 0)), (2 * hz, SIMD2<Float>(0, -1))] {
                    dir = d2
                    if u <= len2 { p += d2 * u; break }
                    p += d2 * len2; u -= len2
                }
                s.userPos = SIMD3<Float>(p.x, 1.55, cz + p.y)
                s.userFwd = SIMD3<Float>(dir.x, 0, dir.y)
            },
        ]
    }

    /// 0.14.36 오르내리기 장면: 물건을 가로질러 걷게 세움 (물건마다 차례로, 들어갈 쪽은 번갈아)
    static func climbScene(_ name: String, ages: [Double], len: Double) -> SimScene {
        // 처음 선 줄(앞 1.2m, 옆으로 45cm 마다)과 겹치지 않게 그 뒤·앞에 둠 (0.14.36 첫 판은 잠자리 둘레에 걸쳐 선 채 시작해 그 묻힘이 섞였음)
        let items: [(id: String, at: SIMD3<Float>, yaw: Float)] = [("bed", SIMD3<Float>(0, 0, -1.95), 0), ("cushion", SIMD3<Float>(0.85, 0, -1.85), 0.4),
                                                                     ("scratcher", SIMD3<Float>(-0.95, 0, -1.75), -0.3), ("litterbox", SIMD3<Float>(0.1, 0, -0.55), 0.2),
                                                                     ("steps", SIMD3<Float>(-0.6, 0, -2.3), 0)]
        return SimScene(name: name, seconds: len, every: 5, props: items, ages: ages) { s, ps, k in
            guard !s.dogs.isEmpty, !ps.isEmpty else { return }
            let d = s.dogs[k % s.dogs.count]
            let it = ps[(k / s.dogs.count) % min(4, ps.count)]
            let c = SIMD2<Float>(it.pos.x, it.pos.z)
            // 0.14.56: 다른 팸에게서 가장 먼 쪽에 내려놓음 — 416 뒤 판의 겹침 6번 가운데 5번이 다른 팸 바로 곁에 내려놓은 0.4초 뒤였음 (앱이 아니라 시험 탓)
            let others = s.dogs.filter { $0 !== d }.map { SIMD2<Float>($0.pos.x, $0.pos.z) }
            func room(_ q: SIMD2<Float>) -> Float { min(0.55, others.map { simd_distance($0, q) }.min() ?? 9) }
            let dirs = (0..<8).map { i -> SIMD2<Float> in let a = Float(k) * 2.4 + Float(i) * .pi / 4; return SIMD2<Float>(sin(a), cos(a)) }
            // 1/1: 내려놓는 자리의 몸이 곁 물건에 걸치는 쪽은 뺌 — 455 뒤 판에서 새끼 말티즈를 스크래처 앞에 놓으며 뒤가 계단에 걸친 채(6cm) 시작함 (앱이 아니라 시험 탓)
            let blocks = ps.compactMap { $0.placed }
            let body = d.petBody
            func free(_ t: SIMD2<Float>) -> Bool { Fit.overlap(body, Fit.Pose(at: c - t * 0.48, yaw: atan2(t.x, t.y), footY: 0), blocks).pen < 0.005 }
            let open = dirs.filter { free($0) }, cand = open.isEmpty ? dirs : open
            var dir = cand[0]
            for t in cand where room(c - t * 0.48) > room(c - dir * 0.48) + 0.01 { dir = t }
            let from = c - dir * 0.48, to = c + dir * 0.48
            d.simPlace(SIMD3<Float>(from.x, 0, from.y), yaw: atan2(dir.x, dir.y), act: "wander", goal: to)
        }
    }

    private func host(_ root: Entity) async throws {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let w = scenes.flatMap({ $0.windows }).first else { throw XCTSkip("앱 창이 없어 장면을 만들 수 없음") }
        w.rootViewController = UIHostingController(rootView: SimHost(root: root))
        w.makeKeyAndVisible()
        for _ in 0..<400 where root.scene == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertNotNil(root.scene, "RealityView 장면에 붙지 않음 (면 찾기·부딪힘이 안 됨)")
    }

    /// 0.14.47 그리기 버티기: 여섯 종을 털까지 다 그리며 실제 시간으로 90초 — 몸 재질이 시스템 화면 프로그램(backboardd)을 죽이지 않는지.
    /// 죽으면 이 시험이 끝나지 못해 실패 (샴·벵갈을 셰이더 그래프로 칠하던 398~400 은 10~20초에 죽었음). 5초마다 그린 수도 적음
    func testDrawHold() async throws {
        DogSkin.noDraw = false
        let s = PlaySession()
        guard s.simBegin(Self.family(now: Date().timeIntervalSince1970), t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
        try await host(s.root)
        // 빛깔 그림은 몸을 처음 그릴 때 굽기 시작함 → 엔진을 돌리며 기다림 (가만히 기다리면 영영 안 구워짐)
        for _ in 0..<900 where FurPaint.status == nil { s.simStep(0.02); try await Task.sleep(nanoseconds: 100_000_000) }
        func say(_ t: String) { FileHandle.standardError.write(Data((t + "\n").utf8)); print(t) }
        XCTAssertEqual(FurPaint.status, "빛깔 그림 구움", "샴·벵갈 빛깔 그림을 굽지 못함")
        say("SIMDRAW 시작 재질 \(FurPaint.status ?? "없음")")
        var frames = 0, worst = 0.0
        let sub = s.root.scene?.subscribe(to: SceneEvents.Update.self, on: nil) { e in frames += 1; worst = max(worst, e.deltaTime) }
        let t0 = Date(); var last = 0.0, next = 5.0
        let hold = Double(ProcessInfo.processInfo.environment["SIM_HOLD"] ?? "") ?? 90      // 메모리가 계속 느는지 볼 땐 길게
        while last < hold {
            let t = Date().timeIntervalSince(t0)
            s.simStep(Float(min(0.1, t - last))); last = t
            if t >= next { say(String(format: "SIMDRAW %.0f초 그림 %.1f/초 가장 긴 틈 %.0fms", t, Double(frames) / 5, worst * 1000)); frames = 0; worst = 0; next += 5 }
            try await Task.sleep(nanoseconds: 11_000_000)
        }
        sub?.cancel(); say("SIMDRAW 끝까지 삶"); s.simEnd()
    }

    func testScenes() async throws {
        var out: [String: [String: Int]] = [:]
        var lines: [String] = []
        // 0.14.56: SIM_REPLAY 에 장면 이름을 주면 그 장면만 (예: snuffle — 고친 것만 짧게 볼 때)
        let pick = (ProcessInfo.processInfo.environment["SIM_REPLAY"] ?? "").split(separator: ",").map(String.init).filter { n in Self.scenes.contains { $0.name.hasPrefix(n) } }
        for sc in Self.scenes where pick.isEmpty || pick.contains(where: { sc.name.hasPrefix($0) }) {
            let wall = Date()
            let s = PlaySession()
            let t0: Double = 1000
            guard s.simBegin(Self.family(now: Date().timeIntervalSince1970, ages: sc.ages), t0: t0) else {
                XCTFail("\(sc.name): 팸 몸을 만들지 못함"); continue
            }
            try await host(s.root)
            // 0.14.11: 공간 인식이 없는 시뮬레이션 방은 '시작한 곳 둘레 2.5m 원'만 걸을 수 있는 바닥(NavGrid.open) — 원 가운데가 사람 자리(0,0)라
            // 앞 2m 남짓으로 던진 공이 굴러 원 밖에서 멈추면 '길없음'으로 3초 만에 그만뒀음(실제 방에선 공이 벽·가구에서 멈춤). 던지는 장면은
            // 원 가운데를 집 자리(팸이 노는 곳, 앞 1.2m)로 옮겨 공이 걸을 수 있는 바닥에 떨어지게 함
            if sc.name == "fetch" { s.room.nav.oz = -1.2 }
            FamSimTests.simThrows = 0
            var ps: [Prop] = []
            for p in sc.props { ps.append(s.simAdd(p.id, at: p.at, yaw: p.yaw)) }
            // 장면이 물건 부딪힘 모양을 받도록 잠깐 그림
            try await Task.sleep(nanoseconds: 300_000_000)
            let dt: Float = 1.0 / 60
            var t = 0.0, next = 3.0, k = 0, n = 0
            // 0.14.11: 물리(공이 날고 구르고 멈추는 것)는 RealityKit 이 실제 시간으로 돌림 — 팸 엔진은 정해 준 시계로 실제보다 4배쯤 빨리 돌아,
            // 던진 공이 팸 시간으로 14초가 지나도 아직 2~4m/s 로 구르고 있었음(fetch 12번 중 0번은 시험이 잘못 잰 것). 던지는 장면은 실제 시간에 맞춤
            // 그래도 12번 모두 못 물어 옴 — 공이 던진 지 10초가 넘도록 30~60cm 높이로 초속 2~4.7m 로 튀었고(던진 빠르기 3m/s 보다 빠름) 그 모습이
            // 던질 때마다 거의 같았음: 화면 없는 시험 기기에선 RealityKit 이 한 번 그릴 때 나아가는 물리 시간에 한도가 있어 그리기가 느리면 물리가
            // 실제 시간보다 느리게(슬로모션) 감. 앱은 팸 엔진을 그 그리기 시간(SceneEvents.Update)으로 돌리니(PlayView) 시험도 같게: 던지는 장면은
            // 팸 엔진을 물리가 실제로 나아간 시간만큼만 나아가게 함. 그리기가 3초 넘게 멎으면 벽시계로
            let realtime = sc.name == "fetch"
            let wall0 = Date()
            let clock = SimPhysClock()
            let clockSub = realtime ? s.root.scene?.subscribe(to: SceneEvents.Update.self, on: nil) { e in clock.t += e.deltaTime; clock.at = Date() } : nil
            var nextClockLog = 20.0
            while t < sc.seconds {
                if realtime {
                    if clockSub != nil && Date().timeIntervalSince(clock.at) < 3 {
                        while t > clock.t + 0.002 && Date().timeIntervalSince(clock.at) < 3 { try await Task.sleep(nanoseconds: 2_000_000) }
                    } else {
                        let ahead = t - Date().timeIntervalSince(wall0); if ahead > 0.002 { try await Task.sleep(nanoseconds: UInt64(ahead * 1e9)) }
                    }
                    if t >= nextClockLog {
                        nextClockLog += 20
                        print("SIMPROBE clock \(sc.name) 팸 \(Int(t))초 물리 \(Int(clock.t))초 실제 \(Int(Date().timeIntervalSince(wall0)))초")
                    }
                }
                s.simStep(dt)
                t += Double(dt); n += 1
                if let poke = sc.poke, t >= next { poke(s, ps, k); k += 1; next += sc.every }
                // 간식 매트 장면: 2초마다 매트에 있는 팸의 상태 한 줄 (왜 못 먹는지 보려고)
                if sc.name.hasPrefix("snuffle") || sc.name == "fetch", n % 120 == 0 {
                    for d in s.dogs { let p = d.simProbe; if !p.isEmpty { print("SIMPROBE \(sc.name) \(Int(t)) \(p)") } }
                }
                if n % 20 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
            }
            clockSub?.cancel()
            var c: [String: Int] = [:]
            for kd in AnomalyWatch.Kind.allCases {
                c[kd.key] = s.watch.counts[kd] ?? 0
                c[kd.key + "_s"] = Int(s.watch.duration(kd).rounded())      // 이어진 시간 합 (한 번이라도 끝없이 이어지면 커짐)
            }
            c["treats_left"] = s.props.reduce(0) { $0 + $1.hiddenTreats }     // 매트·공에 남은 간식 (못 찾고 맴돌면 큼)
            if sc.name == "catwheel" {
                // 0.14.27 (형선님 7번): 아무도 안 탄 바퀴가 이어서 도는 가장 긴 시간 — 내린 뒤 천천히 멈추는 몇 초만 있어야 함 (끝없이 돌면 장면 길이만큼)
                c["wheel_free_max_s"] = Int(s.simWheelFreeMax.rounded())
                XCTAssertLessThan(s.simWheelFreeMax, 20, "아무도 타지 않은 캣휠이 \(Int(s.simWheelFreeMax))초 이어서 돎")
            }
            if sc.name == "fetch" {
                c["fetched"] = s.simFetched                                   // 물어 와 내 앞에 내려놓은 수 (많을수록 좋음)
                c["fetch_missed"] = max(0, FamSimTests.simThrows - s.simFetched)  // 던졌는데 물어 오지 못한 수 (늘면 안 좋음)
            }
            c["_seconds"] = Int(sc.seconds)
            out[sc.name] = c
            let ls = (s.simLog ?? []) + s.watch.openLines
            lines.append("== \(sc.name) (\(Int(sc.seconds))초, 실제 \(Int(Date().timeIntervalSince(wall)))초) ==")
            lines.append(contentsOf: s.watch.summary())
            lines.append(contentsOf: ls)
            print("SIMRESULT \(sc.name) " + c.keys.sorted().filter { !$0.hasPrefix("_") }.map { "\($0)=\(c[$0] ?? 0)" }.joined(separator: " "))
            // 0.14.25 이상 장면 (앞 4초·뒤 3초 + 다시 돌릴 자리 한 줄) — 고칠 때 보는 글. 장면 하나는 160줄까지, 시험 장면마다 6개까지
            var shown = 0
            for l in s.simScenes ?? [] {
                if l.hasPrefix("### ") { shown += 1 }
                if shown > 6 { break }
                print("SIMSCENE \(sc.name) " + l)
            }
            s.simEnd()
        }
        for l in lines { print("SIMLINE " + l) }
        let dir = ProcessInfo.processInfo.environment["SIM_OUT"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: dir.appendingPathComponent("fam-sim.json"))
        try lines.joined(separator: "\n").write(to: dir.appendingPathComponent("fam-sim.txt"), atomically: true, encoding: .utf8)
    }

    /// 0.14.25 이상 장면 다시 돌리기: ios/SimTests/replays/*.txt 안의 '@replay {…}' 줄(기기 이상 동작 기록의 장면 끝 줄을 그대로 붙여 넣음)마다
    /// 같은 팸·물건·길찾기 칸으로 25초씩 3번 돌려, 같은 종류의 이상이 그 팸에게 다시 생기는지 셈. 파일에 '@expect none' 이 있으면
    /// (고친 뒤 되돌아오지 않게 지키는 시험) 한 번이라도 생기면 실패. 장면 파일이 없으면 아무것도 안 함
    func testReplays() async throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("replays")
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let files = all.filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { print("SIMREPLAY 장면 파일 없음 (\(dir.path))"); return }
        // 0.14.35 씨앗 고정 견주기: SIM_SEEDS=N 이면 장면마다 씨앗 1…N 으로 N 번 (같은 씨앗 = 같은 고르기 — Rng), SIM_REPLAY 는 파일 이름 조각(쉼표)
        let env = ProcessInfo.processInfo.environment
        let seeds = Int(env["SIM_SEEDS"] ?? "") ?? 0
        let only = (env["SIM_REPLAY"] ?? "").split(separator: ",").map(String.init).filter { !$0.isEmpty }
        let runs = seeds > 0 ? seeds : 3
        defer { Rng.unseed() }
        for fu in files where only.isEmpty || only.contains(where: { fu.lastPathComponent.contains($0) }) {
            guard let text = try? String(contentsOf: fu, encoding: .utf8) else { continue }
            let cases = ReplayCase.parse(text)
            let guardNone = text.contains("@expect none")
            let name = fu.deletingPathExtension().lastPathComponent
            if cases.isEmpty { print("SIMREPLAY \(name) 읽은 장면 없음") }
            for (ci, rc) in cases.enumerated() {
                guard let kind = AnomalyWatch.Kind.allCases.first(where: { $0.key == rc.kind }) else { continue }
                let focus = rc.pets.filter { $0.focus }.map { $0.name }
                var hits = 0, counts: [String] = []
                var trace1: [String] = []
                for k in 0..<(runs + (seeds > 0 ? 1 : 0)) {
                    // 씨앗 판: 마지막 한 판은 씨앗 1 을 다시 — 같은 결과가 나오는지(결정성) 봄
                    let seed = seeds > 0 ? UInt64(k < runs ? k + 1 : 1) : 0
                    if seeds > 0 { Rng.seed(seed &* 7919) } else { Rng.unseed() }
                    let s = PlaySession()
                    guard s.simBeginReplay(rc) else { XCTFail("\(name)#\(ci): 팸 몸을 만들지 못함"); break }
                    try await host(s.root)
                    try await Task.sleep(nanoseconds: 300_000_000)
                    let dt: Float = 1.0 / 60
                    var t = 0.0, n = 0
                    // 0.14.35 결정성 추적: 씨앗 1 첫 판과 다시 판을 30 걸음마다 (무작위 상태 · 팸 행동 · 자리 · 물건 자리) 적어 처음 갈리는 곳을 찾음
                    let tracing = seeds > 0 && (k == 0 || k == runs)
                    var trace: [String] = []
                    func snap(_ n: Int) -> String {
                        "\(n) rng=\(Rng.g.state) | " + s.dogs.map { String(format: "%@ %@ %.4f,%.4f", s.fam.pet($0.pid)?.name ?? "?", "\($0.act)", $0.pos.x, $0.pos.z) }.joined(separator: "; ")
                            + " | 물건 " + s.props.map { String(format: "%@ %.4f,%.4f,%.4f", $0.id, $0.pos.x, $0.pos.y, $0.pos.z) }.joined(separator: "; ")
                    }
                    if tracing { trace.append(snap(n)) }
                    while t < 25 {
                        s.simStep(dt)
                        t += Double(dt); n += 1
                        if tracing && n % 30 == 0 { trace.append(snap(n)) }
                        if n % 20 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                    }
                    if tracing && k == 0 { trace1 = trace }
                    if tracing && k == runs {
                        if let i = trace.indices.first(where: { $0 >= trace1.count || trace[$0] != trace1[$0] }) {
                            print("SIMDET \(name)#\(ci) 씨앗 1 두 판이 갈림 — \(i * 30)걸음째")
                            if i > 0 { print("SIMDET \(name)#\(ci) 그 앞(같음) | " + trace1[i - 1]) }
                            if i < trace1.count { print("SIMDET \(name)#\(ci) 첫 판 | " + trace1[i]) }
                            print("SIMDET \(name)#\(ci) 다시 판 | " + trace[i])
                        } else { print("SIMDET \(name)#\(ci) 씨앗 1 두 판이 끝까지 같음") }
                    }
                    // 다시 돌리기가 제대로 됐는지: 이상에 든 팸이 어디서 어디로 갔는지 (걸은 거리) — 0번이어도 팸이 움직였는지 보려고
                    for d in s.dogs {
                        guard let rp = rc.pets.first(where: { $0.name == (s.fam.pet(d.pid)?.name ?? "") }), rp.focus, rp.p.count == 3 else { continue }
                        let a = SIMD2<Float>(rp.p[0], rp.p[2]), b = SIMD2<Float>(d.pos.x, d.pos.z)
                        print(String(format: "SIMREPLAY %@#%d %d번째 | %@ (%.0f,%.0f)cm → (%.0f,%.0f)cm, %.0fcm 옮김", name, ci, k + 1, rp.name, a.x * 100, a.y * 100, b.x * 100, b.y * 100, simd_distance(a, b) * 100))
                    }
                    let hit = focus.contains { (s.watch.byPet[$0]?[kind] ?? 0) > 0 }
                    if seeds > 0 {
                        // 씨앗마다 한 줄: 이상 수, 어울리기 중 발 없이 미끄러짐 수, 팸 자리 지문 (결정성 확인)
                        let socialSlide = (s.simLog ?? []).filter { $0.contains("발 없이 미끄러짐") && $0.contains("· social") }.count
                        let fp = s.dogs.map { String(format: "%.3f,%.3f", $0.pos.x, $0.pos.z) }.joined(separator: ";")
                        print("SIMSEED \(name)#\(ci) 씨앗 \(seed) \(k < runs ? "" : "(다시) ")| 다시 생김 \(hit ? 1 : 0) · 어울리기 미끄러짐 \(socialSlide) · " +
                              AnomalyWatch.Kind.allCases.map { "\($0.key)=\(s.watch.counts[$0] ?? 0)" }.joined(separator: " ") + " · 자리 " + fp)
                    }
                    if seeds > 0 && k < runs {
                        // 씨앗 판: 발 없이 미끄러짐 장면만 (어디서 몸이 옮겨졌는지 '옮김' 이 함께 찍힘)
                        var on = false, shown = 0
                        for l in s.simScenes ?? [] {
                            if l.hasPrefix("###") { on = l.contains("미끄러짐") }
                            if on && shown < 60 { print("SIMSLIDE \(name)#\(ci) 씨앗 \(seed) | " + l); shown += 1 }
                        }
                    }
                    if k >= runs { s.simEnd(); continue }
                    if hit { hits += 1 }
                    counts.append(AnomalyWatch.Kind.allCases.map { "\($0.key)=\(s.watch.counts[$0] ?? 0)" }.joined(separator: " "))
                    // 다시 생긴 일과 그 장면 머리 (처음 한 번만 자세히)
                    let mine = (s.simLog ?? []).filter { l in focus.contains { l.contains($0) } }
                    for l in mine.prefix(k == 0 ? 20 : 6) { print("SIMREPLAY \(name)#\(ci) \(k + 1)번째 | " + l) }
                    if k == 0 || hit { for l in (s.simScenes ?? []).prefix(120) { print("SIMREPLAY \(name)#\(ci) 장면 | " + l) } }
                    s.simEnd()
                }
                print("SIMREPLAY \(name)#\(ci) \(kind.title) (\(focus.joined(separator: "·"))) \(runs)번 중 \(hits)번 다시 생김 · " + counts.joined(separator: " / "))
                if guardNone && seeds == 0 { XCTAssertEqual(hits, 0, "\(name)#\(ci): 고친 \(kind.title)이(가) 다시 생김") }
            }
        }
    }

    /// 0.14.52 꺼내 놓는 물건 전부: 코드가 쓰는 크기(half)·무는 굵기가 화면에 그리는 그물과 맞는지 — 이름·갈래로 값을 잘못 고르면(삑삑이 공을 뼈다귀 굵기로)
    /// 여기서 걸림. 새 물건도 저절로 검사됨
    func testItemSizes() throws {
        var bad: [String] = []
        for id in Catalog.placeable.sorted() {
            let p = Prop(id), pts = p.simSurface()
            guard pts.count > 20 else { print("SIMLINE 크기 \(id) 그물 없음"); continue }
            var lo = pts[0], hi = lo
            for q in pts { lo = simd_min(lo, q); hi = simd_max(hi, q) }
            let real = (hi - lo) / 2, used = p.simHalf
            func mm(_ v: SIMD3<Float>) -> String { "\(Int(v.x * 1000 + 0.5))·\(Int(v.y * 1000 + 0.5))·\(Int(v.z * 1000 + 0.5))" }
            print("SIMLINE 크기 \(id) 그물 \(mm(real)) 코드 \(mm(used))mm")
            if p.kind == .toy {
                for k in 0..<3 where abs(real[k] - used[k]) > max(0.006, 0.15 * real[k]) { bad.append("\(id) 크기 그물 \(mm(real)) 코드 \(mm(used))"); break }
                // 무는 자리의 굵기
                let it = p.hold, at = it.at(it.s0)
                var a: Float = 9, b: Float = -9
                for q in pts {
                    let here: Bool
                    if it.off > 0 { here = abs((q.x * q.x + q.z * q.z).squareRoot() - it.off) < 0.006 }
                    else if it.long { here = abs(q[it.L] - at.p[it.L]) < 0.006 }
                    else { here = true }
                    if here { let y = it.long ? q[it.t] : q.y; a = min(a, y); b = max(b, y) }
                }
                print("SIMLINE 굵기 \(id) 그물 \(Int((b - a) * 1000 + 0.5)) 코드 \(Int(at.thick * 1000 + 0.5))mm")
                if abs((b - a) - at.thick) > 0.004 { bad.append("\(id) 무는 굵기 그물 \(Int((b - a) * 1000 + 0.5)) 코드 \(Int(at.thick * 1000 + 0.5))mm") }
            }
        }
        XCTAssertTrue(bad.isEmpty, "물건 크기 \(bad.joined(separator: " | "))")
    }

    /// 0.14.51 (형선님 12/25 409 '입에 문 것도 아니고 저렇게 앞이야 … 꽤 오래'): 앱이 실제로 그리는 자리로 — 모든 종 × 물 수 있는 장난감 전부 ×
    /// 서기·엎드리기(고양이는 옆으로 눕기도)에서 입에서 떨어진 거리를 화면마다 재고, 하던 일이 어느 길로 바뀌어도 내려놓는지, 끝없이 물고 있지 않는지
    func testHoldAllToys() async throws {
        var bad: [String] = [], n = 0, let_go = 0
        for age in [60.0, 280.0] {
            let s = PlaySession()
            guard s.simBegin(Self.family(now: Date().timeIntervalSince1970, ages: [age]), t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
            try await host(s.root)
            func nm(_ d: Dog) -> String { s.fam.pet(d.pid)?.name ?? d.pid }
            func run(_ sec: Double, _ each: () -> Void = {}) async throws {
                for k in 0..<Int(sec * 60) { s.simStep(1.0 / 60); each(); if k % 20 == 0 { try await Task.sleep(nanoseconds: 1_000_000) } }
            }
            try await run(1)
            for id in ["blanky", "rope", "rope_ring", "squeak", "squeak_ball", "chewbone", "antler", "ball", "ball_mini", "frisbee"] {
                let ps = s.dogs.map { s.simAdd(id, at: $0.pos + SIMD3<Float>(0, 0.05, 0), yaw: 0) }
                let who = zip(s.dogs, ps).filter { $0.0.fitsMouth($0.1) }
                for (d, p) in zip(s.dogs, ps) where !d.fitsMouth(p) { p.entity.isEnabled = false }
                for post in ["stand", "down", "side"] {
                    let ds = who.filter { post != "side" || $0.0.kind == .cat }
                    for (d, p) in ds { d.simHold(p, posture: post) }
                    try await run(1.2)                                   // 자세가 자리 잡음
                    var worst: [Float] = ds.map { _ in -1 }          // -1 = 재는 동안 물고 있지 않았음 (제 뜻으로 다른 일을 시작해 내려놓음 — 떠 있는 것이 아님)
                    try await run(0.8) { for (i, e) in ds.enumerated() { if let h = e.0.mouthItem { worst[i] = max(worst[i], h.gap) } } }
                    for (i, e) in ds.enumerated() { n += 1; if worst[i] < 0 { let_go += 1 }; if worst[i] > 0.012 { bad.append("\(nm(e.0)) \(Int(age))일 \(id) \(post) 입에서 \(Int(worst[i] * 1000))mm") } }
                }
                // 끊김: 하는 일을 바로 바꿈 → 0.7초 안에 내려놓아야
                for a: Dog.Act in [.idle, .wander, .petted, .scratch] {
                    for (d, p) in who { d.simHold(p, posture: "stand"); d.simForce(a) }
                    try await run(0.7)
                    for (d, p) in who { n += 1; if d.mouthItem != nil || p.inMouth { bad.append("\(nm(d)) \(id) \(a) 로 바뀌어도 물고 있음") } }
                }
                for p in ps { p.entity.isEnabled = false }
            }
            // 오래: 놀이가 끝나지 않아도 정한 시간이면 내려놓음
            let p = s.simAdd("blanky", at: s.dogs[0].pos + SIMD3<Float>(0, 0.05, 0), yaw: 0)
            if let d = s.dogs.first(where: { $0.fitsMouth(p) }) {
                d.simHold(p, posture: "stand"); var most = 0.0
                try await run(Hold.maxSec + 5) { most = max(most, d.mouthItem?.sec ?? 0); if d.mouthItem != nil { d.simForce(.toy, phase: 4) } }
                if most > Hold.maxSec + 1 { bad.append("\(nm(d)) \(Int(most))초 물고 있음") }
            }
            s.simEnd()
        }
        for b in bad.prefix(60) { print("SIMLINE 물기 " + b) }
        if let_go * 20 > n { bad.append("재는 동안 스스로 내려놓은 것이 너무 많음 \(let_go)/\(n)") }
        print("SIMRESULT hold n=\(n) let_go=\(let_go) bad=\(bad.count)")
        XCTAssertTrue(bad.isEmpty, "물기 실패 \(bad.count)/\(n): \(bad.prefix(8).joined(separator: " | "))")
    }

    /// 0.14.22 젖병 시험: 모든 종 아기(생후 20일, 배고픔)에게 차례로 제 젖병을 입에 대고 10초 — 분유는 집 보관함에만 있음(사서 받는 곳).
    /// 0.11.0 공용 살림 뒤로 젖병이 분유를 팸 몫에서 꺼내려 해 '젖병을 대도 안 먹음'(형선님, 샴 아기). 배가 차는지, 분유가 집 보관함에서 줄었는지 봄
    func testNurseAllBreeds() async throws {
        let now = Date().timeIntervalSince1970
        var f = Self.family(now: now)
        for i in f.pets.indices {
            f.pets[i].born = now - 20 / max(0.01, f.pets[i].breed.rate) * 86400
            f.pets[i].food = 0.2; f.pets[i].bottle = 0
        }
        f.home.inv["formula"] = 8; f.home.inv["formula_cat"] = 8
        let s = PlaySession()
        guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
        try await host(s.root)
        let dt: Float = 1.0 / 60
        var lines: [String] = []
        for d in s.dogs {
            guard let i = s.fam.pets.firstIndex(where: { $0.id == d.pid }) else { continue }
            let p0 = s.fam.pets[i]
            let fk = Catalog.formula(p0.breed.kind)
            let have0 = s.home.count(fk)
            let b = s.simAdd(Own.key("bottle", p0.key), at: d.mouthWorld + SIMD3<Float>(0, 0, 0.02), yaw: 0)
            try await Task.sleep(nanoseconds: 100_000_000)
            for n in 0..<600 {
                s.simLift(b, at: d.mouthWorld + SIMD3<Float>(0, 0.005, 0))
                s.simStep(dt)
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
            }
            b.heldBy = nil
            b.entity.setPosition(SIMD3<Float>(4, 0, 4), relativeTo: nil)
            for _ in 0..<120 { s.simStep(dt) }
            let p1 = s.fam.pets[i]
            let used = have0 - s.home.count(fk)
            let line = "\(p0.name)(\(p0.species)) 배 \(Int(p0.food * 100))→\(Int(p1.food * 100)) 집 분유 \(used)회 씀"
            lines.append(line); print("SIMNURSE " + line)
            XCTAssertGreaterThan(p1.food, p0.food + 0.05, "\(p0.name)(\(p0.species)): 젖병을 입에 대도 먹지 않음")
            XCTAssertGreaterThanOrEqual(used, 1, "\(p0.name)(\(p0.species)): 집 보관함 분유를 쓰지 않음")
        }
        XCTAssertEqual(lines.count, Breeds.all.count, "모든 종을 시험하지 못함")
        s.simEnd()
    }

    /// 0.14.30 알림 소리 시험 (형선님 12/20 6번 '아기가 분유를 다 먹어 배부르다는 팝업이 뜰 땐 아무 소리도 안 남'):
    /// 모든 종 아기(생후 20일, 배 90%)에게 제 젖병을 대 배가 다 차는 순간 '배부름' 사건(Cue.full)이 나는지 — 사건이 나면 Dog.cue 가 그 종·나이 소리를 냄
    /// (소리 이름·파일은 FamCore CueTests 가 봄). 새 종도 Breeds.all 로 저절로 들어감
    func testCuesAllBreeds() async throws {
        let now = Date().timeIntervalSince1970
        var f = Self.family(now: now)
        for i in f.pets.indices {
            f.pets[i].born = now - 20 / max(0.01, f.pets[i].breed.rate) * 86400
            f.pets[i].food = 0.9; f.pets[i].bottle = 0; f.pets[i].energy = 0.9
        }
        f.home.inv["formula"] = 8; f.home.inv["formula_cat"] = 8
        let s = PlaySession()
        guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
        try await host(s.root)
        let dt: Float = 1.0 / 60
        var fails: [String] = []
        for d in s.dogs {
            guard let p0 = s.fam.pet(d.pid) else { continue }
            let t0 = d.tally
            let b = s.simAdd(Own.key("bottle", p0.key), at: d.mouthWorld + SIMD3<Float>(0, 0, 0.02), yaw: 0)
            try await Task.sleep(nanoseconds: 50_000_000)
            for n in 0..<720 {
                s.simLift(b, at: d.mouthWorld + SIMD3<Float>(0, 0.005, 0))
                s.simStep(dt)
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
            }
            s.removeProp(b)
            for _ in 0..<30 { s.simStep(dt) }
            func dv(_ k: String) -> Int { (d.tally[k] ?? 0) - (t0[k] ?? 0) }
            let p1 = s.fam.pet(d.pid) ?? p0
            print("SIMCUE \(p0.name)(\(p0.species)) 배 \(Int(p0.food * 100))→\(Int(p1.food * 100)) · 배부름 사건 \(dv("cue_full")) · 다시 댐 \(dv("cue_fullAgain")) · 소리 낸 사건 \(dv("cue_sound"))")
            // 배부름 사건이 났는지만 봄 (젖병을 뗀 뒤 0.5초 사이에 배가 98% 로 조금 줄어, #61 에선 '다 차지 않음' 조건이 잘못 실패했음).
            // 소리 낸 사건(cue_sound)은 기록만 — 시뮬레이터에선 소리 묶음을 읽지 않아 늘 0
            if dv("cue_full") + dv("cue_fullAgain") == 0 { fails.append("\(p0.name)(\(p0.species)): 배가 다 찼는데 배부름 알림 소리 사건이 없음 (배 \(Int(p1.food * 100))%)") }
        }
        s.simEnd()
        XCTAssertTrue(fails.isEmpty, fails.joined(separator: "\n"))
    }

    /// 0.14.31 나이·종·몸 꼴 시험 (형선님 12/20 5번 '3주차 아기가 스크래처를 긁고 장난감을 치고 어른과 대치해 으르렁, 뒷발로 섬 · 닥스훈트가 뒷발로 섬'):
    /// ① 모든 종 아기(생후 24일)를 스크래처·공·삑삑이·하우스·장난감 바구니·캣타워가 있는 방에 어른 없이 150초 — 아기가 할 수 없는 일
    ///    (장난감 놀이·물어 오기·우다다·스크래처·맞서기·뒷발 서기 동작)을 한 화면이라도 하면 실패. 하우스에 들어가면 입구가 아닌 안에서 쉼
    /// ② 다 자란 팸들(생후 280일, 친함 0.9) 180초 — 닥스훈트가 뒷발로 서는 동작을 한 화면이라도 하면 실패.
    /// 무엇이 안 되는지는 FamCore Behave 표 하나 — 새 종도 Breeds.all 로 저절로 들어감
    func testAgeAndBodyBehaviour() async throws {
        let now = Date().timeIntervalSince1970
        var fails: [String] = []
        for (label, ageD, secs) in [("아기 24일", 24.0, 150), ("어른 280일", 280.0, 180)] {
            var f = Self.family(now: now)
            for i in f.pets.indices {
                f.pets[i].born = now - ageD / max(0.01, f.pets[i].breed.rate) * 86400
                f.pets[i].energy = 0.95; f.pets[i].fun = 0.15; f.pets[i].food = 0.9; f.pets[i].water = 0.9; f.pets[i].potty = 0.95
                f.pets[i].bond = 0.9; f.pets[i].love = 0.5
            }
            let s = PlaySession()
            guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
            try await host(s.root)
            for (id, at, yaw) in [("scratcher", SIMD3<Float>(-0.9, 0, -1.7), Float(0.3)), ("ball", SIMD3<Float>(0.3, 0.05, -1.0), 0), ("squeak", SIMD3<Float>(-0.3, 0.05, -1.1), 0),
                                  ("house", SIMD3<Float>(1.0, 0, -1.9), Float(-0.4)), ("toybox", SIMD3<Float>(-1.3, 0, -0.9), 0.6), ("cattower", SIMD3<Float>(1.5, 0, -1.1), 0)] {
                _ = s.simAdd(id, at: at, yaw: yaw)
            }
            let dt: Float = 1.0 / 60
            var seen: [String: Set<String>] = [:]
            var houseRest: [String: Int] = [:]
            for n in 0..<(secs * 60) {
                s.simStep(dt)
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                for d in s.dogs {
                    guard let p = s.fam.pet(d.pid) else { continue }
                    let who = "\(p.name)(\(p.species))"
                    func bad(_ b: Behave, _ what: String) { if !d.may(b) { seen[who, default: []].insert(what) } }
                    if Behave.isHindClip(d.anim.current, cat: d.cat) { bad(.hindStand, "뒷발 서기 동작 \(d.anim.current)") }
                    switch d.act {
                    case .toy: bad(.toyPlay, "장난감 놀이")
                    case .fetch, .tug: bad(.toyCarry, "물어 오기·당기기")
                    case .zoom: bad(.zoom, "우다다")
                    case .social: if d.social == .quarrel { bad(.quarrel, "맞서기") } else if d.social == .chase || d.social == .wrestle { bad(.chasePlay, "쫓기·맞붙기") }
                    case .scratch:
                        if d.targetBase == "scratcher" { bad(.scratchPost, "스크래처") }
                        if d.targetBase == "house" && ["curl", "loaf", "down", "rest"].contains(d.anim.posture) { houseRest[who, default: 0] += 1 }
                    default: break
                    }
                }
            }
            for (who, w) in seen.sorted(by: { $0.key < $1.key }) { fails.append("\(label) \(who): " + w.sorted().joined(separator: ", ")) }
            for d in s.dogs {
                guard let p = s.fam.pet(d.pid) else { continue }
                let t = d.tally
                let blocked = t.filter { $0.key.hasPrefix("bh_block_") }.map { "\($0.key.dropFirst(9)) \($0.value)" }.sorted().joined(separator: " · ")
                print("SIMAGE \(label) \(p.name)(\(p.species)) 막은 일: \(blocked.isEmpty ? "없음" : blocked) · 하우스에서 쉰 화면 \(houseRest["\(p.name)(\(p.species))"] ?? 0)")
            }
            for l in (s.simLog ?? []) where l.contains("하우스: 안까지 못 들어감") || l.contains("나이·몸 꼴로 안 함") { print("SIMAGE 기록 " + l) }
            s.simEnd()
        }
        XCTAssertTrue(fails.isEmpty, fails.joined(separator: "\n"))
    }

    /// 0.14.39 고양이 뛰어오르기 (형선님 12/22 20:36 3번 '어린 샴이 캣타워 2단을 한 번에 — 점프를 안 하면 안 되지만, 과하게 높아도, 뛰기 어려운 나이부터 뛰어도 안 됨'):
    /// 고양이 종만 한 가족으로 캣타워(발판 40·74·108cm, 둥지 142cm)와 함께 나이마다(4주·6주·12주·다 큼) 4분씩 돌리며, 혼자 뛰어오른 횟수와
    /// 한 번에 오른 높이(뛰기 동작 시작 → 끝의 몸 높이 차)·가장 높이 오른 곳을 셈. 지켜야 할 것: 4주 이하는 0번 · 한 번에 오른 높이가 그 순간
    /// 그 팸의 한도(Dog.jumpUpMax = 품종 × 나이 × 늙음 × 기운)를 5cm 넘지 않음. 다 큰 고양이가 실제로 오르는지는 SIMLEAP 줄로 봄(확률이라 실패로 치지 않음)
    func testCatLeap() async throws {
        let now = Date().timeIntervalSince1970
        var fails: [String] = []
        for (label, ageD, secs) in [("4주", 28.0, 180), ("6주", 42.0, 240), ("12주", 84.0, 240), ("다 큼", 280.0, 240)] {
            var f = Self.family(now: now)
            f.pets = f.pets.filter { $0.breed.kind == .cat }
            for i in f.pets.indices {
                f.pets[i].born = now - ageD / max(0.01, f.pets[i].breed.rate) * 86400
                f.pets[i].energy = 0.95; f.pets[i].fun = 0.2; f.pets[i].food = 0.9; f.pets[i].water = 0.9; f.pets[i].potty = 0.95
            }
            f.active = f.pets.first?.id ?? ""
            let s = PlaySession()
            guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
            try await host(s.root)
            _ = s.simAdd("cattower", at: SIMD3<Float>(0.6, 0, -1.6), yaw: 0)
            let dt: Float = 1.0 / 60
            var inJump: [String: (y0: Float, lim: Float)] = [:]
            var ups: [String: [(dy: Float, lim: Float)]] = [:]
            var top: [String: Float] = [:]
            for n in 0..<(secs * 60) {
                s.simStep(dt)
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                for d in s.dogs where d.cat {
                    let y = d.pos.y - (s.room.floorY ?? 0)
                    top[d.pid] = max(top[d.pid] ?? 0, y)
                    let j = d.anim.current == "jump_up"
                    if j, inJump[d.pid] == nil { inJump[d.pid] = (y, d.simLeapMax) }
                    if !j, let st = inJump[d.pid] {
                        inJump[d.pid] = nil
                        if y - st.y0 > 0.05 { ups[d.pid, default: []].append((y - st.y0, st.lim)) }
                    }
                }
            }
            for d in s.dogs where d.cat {
                guard let p = s.fam.pet(d.pid) else { continue }
                let u = ups[d.pid] ?? []
                let big = u.map(\.dy).max() ?? 0
                print(String(format: "SIMLEAP %@ %@(%@) 뛰어오름 %ld번 · 한 번에 가장 높이 %.0fcm · 가장 높이 있던 곳 %.0fcm · 지금 한도 %.0fcm · 오른 높이 %@",
                             label, p.name, p.species, u.count, big * 100, (top[d.pid] ?? 0) * 100, d.simLeapMax * 100,
                             u.map { String(format: "%.0f", $0.dy * 100) }.joined(separator: ",")))
                if ageD <= 28 && !u.isEmpty { fails.append("\(label) \(p.name): 4주 이하인데 \(u.count)번 뛰어오름") }
                for e in u where e.dy > e.lim + 0.05 {
                    fails.append(String(format: "%@ %@: 한 번에 %.0fcm 오름 (그때 한도 %.0fcm)", label, p.name, e.dy * 100, e.lim * 100))
                }
            }
            s.simEnd()
        }
        XCTAssertTrue(fails.isEmpty, fails.joined(separator: "\n"))
    }

    /// 0.14.27 돌봄 시험 (형선님 3번 '젖병 빠는 소리·움직임이 있다가 언젠가부터 없어짐 — 매번 전체 점검을 되풀이해야 해?'):
    /// 먹었는지(배가 찼는지)만 보던 시험을 넘어, 돌봄 중에 그 동작이 실제로 화면에 나왔는지(동작이 나온 화면 비율)와 동작에 붙은 소리 사건이
    /// 났는지를 셈. 모든 종으로 ① 갓난 아기(생후 10일)를 제 담요 위에서 젖병 ② 젖떼기 전 새끼(25일)를 바닥에서 젖병
    /// ③ 어른이 제 밥그릇·물그릇에서 먹고 마시기·패드/모래에 볼일 ④ 캣휠을 타던 고양이가 손에 든 간식을 보고 내려온 뒤 바퀴가 멈추는지(형선님 7번).
    /// 되던 것이 깨지면 이 시험이 실패해 알려 줌 — 새 종도 Breeds.all 로 저절로 들어감
    func testCareAllBreeds() async throws {
        let now = Date().timeIntervalSince1970
        var fails: [String] = []
        // ①② 젖병 — 아기는 제 담요 위(기기에서 늘 있는 자리), 새끼는 바닥
        for (ageD, onBed) in [(10.0, true), (25.0, false)] {
            var f = Self.family(now: now)
            for i in f.pets.indices {
                f.pets[i].born = now - ageD / max(0.01, f.pets[i].breed.rate) * 86400
                f.pets[i].food = 0.2; f.pets[i].bottle = 0; f.pets[i].energy = 0.9
            }
            f.home.inv["formula"] = 20; f.home.inv["formula_cat"] = 20
            if onBed {
                for p in f.pets { let k = Own.key("blanket", p.key); f.home.inv[k] = 1; f.home.placed.append(k) }
            }
            let s = PlaySession()
            guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
            try await host(s.root)
            let dt: Float = 1.0 / 60
            for _ in 0..<60 { s.simStep(dt) }
            for d in s.dogs {
                guard let p0 = s.fam.pet(d.pid) else { continue }
                let t0 = d.tally
                let b = s.simAdd(Own.key("bottle", p0.key), at: d.mouthWorld + SIMD3<Float>(0, 0, 0.02), yaw: 0)
                try await Task.sleep(nanoseconds: 50_000_000)
                for n in 0..<480 {
                    s.simLift(b, at: d.mouthWorld + SIMD3<Float>(0, 0.005, 0))
                    s.simStep(dt)
                    if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                }
                s.removeProp(b)
                for _ in 0..<60 { s.simStep(dt) }
                func dv(_ k: String) -> Int { (d.tally[k] ?? 0) - (t0[k] ?? 0) }
                let fr = dv("nurse_frames"), mv = dv("nurse_moving"), ev = dv("ev_suck"), fb = dv("suck_fallback")
                let p1 = s.fam.pet(d.pid) ?? p0
                let where_ = onBed ? "담요 위 아기" : "바닥 새끼"
                print("SIMCARE 젖병 \(where_) \(p0.name)(\(p0.species)) 먹은 화면 \(fr) · 빠는 동작 \(fr > 0 ? mv * 100 / fr : 0)% · 동작 소리 \(ev) · 대신 낸 소리 \(fb) · 배 \(Int(p0.food * 100))→\(Int(p1.food * 100))")
                if p1.food < p0.food + 0.03 { fails.append("\(where_) \(p0.name)(\(p0.species)): 젖병을 대도 안 먹음") }
                else if fr == 0 || mv * 10 < fr * 6 { fails.append("\(where_) \(p0.name)(\(p0.species)): 빠는 동작이 \(fr > 0 ? mv * 100 / fr : 0)%만 나옴") }
                else if ev < 3 { fails.append("\(where_) \(p0.name)(\(p0.species)): 빠는 동작의 소리 \(ev)번") }
            }
            for l in (s.simLog ?? []) where l.hasPrefix("돌봄 ") { print("SIMCARE 기록 " + l) }
            s.simEnd()
        }
        // ③ 어른: 밥·물·볼일 (제 그릇 · 패드 · 모래 화장실을 꺼내 둔 집)
        do {
            var f = Self.family(now: now)
            // 0.14.28: 밥이 고픈 팸과 목마른 팸을 번갈아 — 0.14.27 첫 시험에서 밥·물 둘 다 45%로 두니 먹는 데 100초 대부분을 써서
            // 고양이 셋이 물까지 가지 못했음 (먹고 나서 마실 차례가 시험 시간 밖). 종류마다 먹는 팸과 마시는 팸이 둘 다 있게
            for i in f.pets.indices {
                f.pets[i].food = i % 2 == 0 ? 0.40 : 0.80; f.pets[i].water = i % 2 == 0 ? 0.80 : 0.40
                f.pets[i].potty = 0.15; f.pets[i].foodBowl = 1; f.pets[i].waterBowl = 1; f.pets[i].energy = 0.9
            }
            for p in f.pets {
                for it in ["bowl_food", "bowl_water"] { let k = Own.key(it, p.key); f.home.inv[k] = 1; f.home.placed.append(k) }
            }
            f.home.inv["pad"] = 3; f.home.inv["litterbox"] = 1
            f.home.placed += ["pad", "litterbox"]
            f.home.padUses = 3; f.home.litterUses = 8
            let s = PlaySession()
            guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
            try await host(s.root)
            let dt: Float = 1.0 / 60
            for n in 0..<(100 * 60) {
                s.simStep(dt)
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
            }
            var ate = [Kind: Int](), drank = [Kind: Int](), went = 0
            for d in s.dogs {
                guard let p = s.fam.pet(d.pid) else { continue }
                let t = d.tally
                func v(_ k: String) -> Int { t[k] ?? 0 }
                print("SIMCARE 어른 \(p.name)(\(p.species)) 먹기 화면 \(v("eat_frames")) 동작 \(v("eat_moving")) 소리 \(v("ev_chomp") + v("ev_chew")) · 마시기 화면 \(v("drink_frames")) 동작 \(v("drink_moving")) 소리 \(v("ev_lap")) · 볼일 동작 \(v("potty_clip")) 못 함 \(v("potty_noclip"))")
                if v("eat_frames") > 60 {
                    ate[p.breed.kind, default: 0] += 1
                    if v("eat_moving") * 2 < v("eat_frames") { fails.append("어른 \(p.name): 먹는 동작이 반도 안 나옴") }
                    if v("ev_chomp") + v("ev_chew") == 0 { fails.append("어른 \(p.name): 먹는 소리 사건 없음") }
                }
                if v("drink_frames") > 60 {
                    drank[p.breed.kind, default: 0] += 1
                    if v("drink_moving") * 2 < v("drink_frames") { fails.append("어른 \(p.name): 마시는 동작이 반도 안 나옴") }
                    if v("ev_lap") == 0 { fails.append("어른 \(p.name): 마시는 소리 사건 없음") }
                }
                went += v("potty_clip") + v("potty_noclip")
                if v("potty_noclip") > 0 { print("SIMCARE 어른 \(p.name): 볼일 동작을 못 한 번 \(v("potty_noclip")) (물건·벽 곁)") }
            }
            for l in (s.simLog ?? []) where l.hasPrefix("돌봄 ") { print("SIMCARE 기록 " + l) }
            // 0.14.28: 100초 안에 '누가 먹었는지·마셨는지'는 시험마다 달라 (볼일·반기기 차례가 무작위 — #50·#52·#53 세 번 다 다른 팸이 먹고 마심)
            // 실패로 보지 않고 기록만 함. 시험이 보는 것은 형선님 3번 그대로 '먹고 마실 때 동작과 소리가 나는지' (위 줄들)
            for k in [Kind.dog, Kind.cat] {
                if (ate[k] ?? 0) == 0 { print("SIMCARE 참고 \(k == .dog ? "강아지" : "고양이") 어른이 100초 동안 아무도 밥그릇에서 먹지 않음") }
                if (drank[k] ?? 0) == 0 { print("SIMCARE 참고 \(k == .dog ? "강아지" : "고양이") 어른이 100초 동안 아무도 물그릇에서 마시지 않음") }
            }
            if ate.values.reduce(0, +) + drank.values.reduce(0, +) == 0 { fails.append("어른 여섯이 100초 동안 아무도 먹지도 마시지도 않음") }
            if went == 0 { fails.append("어른이 100초 동안 아무도 볼일을 보지 않음 (배변 게이지 15%)") }
            s.simEnd()
        }
        // ④ 캣휠을 타다 손에 든 간식을 보고 내려온 고양이 — 바퀴가 멈춰야 함 (형선님 7번)
        do {
            let f = Self.family(now: now)
            let s = PlaySession()
            guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
            try await host(s.root)
            let w = s.simAdd("catwheel", at: SIMD3<Float>(0, 0, -2.0), yaw: 0)
            try await Task.sleep(nanoseconds: 300_000_000)
            let dt: Float = 1.0 / 60
            func run(_ sec: Float) async throws { for n in 0..<Int(sec * 60) { s.simStep(dt); if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) } } }
            if let cat = s.dogs.first(where: { $0.kind == .cat }) {
                cat.simDrop(at: w.pos + SIMD3<Float>(0, Specs.wheelTrackY + 0.15, 0))
                try await run(10)
                let rode = abs(w.wheelW) > 0.05 || cat.ridesWheel(w)
                let t = s.simAdd("cat_treat", at: cat.headWorld + SIMD3<Float>(0, 0.25, 0.3), yaw: 0)
                for n in 0..<(12 * 60) {
                    s.simLift(t, at: cat.headWorld + SIMD3<Float>(0, 0.25, 0.3))
                    s.simStep(dt)
                    if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                }
                s.removeProp(t)
                try await run(8)
                // 0.14.28: 시험 끝 무렵 막 내려온 고양이의 바퀴는 아직 천천히 멈추는 중일 수 있음 (0.14.28 첫 시험: 내려온 직후 −0.44 rad/s 로 실패 —
                // 타는 팸 없이 돈 시간은 0.2초). 타는 팸이 없는 채로 10초까지 더 보아 멈추는지 봄 — 멈추지 않으면 실패 (끝없이 돎)
                // 0.14.35: 이 시험의 가족엔 고양이가 셋 — 내려놓은 고양이가 내려온 뒤 다른 고양이(샴·벵갈)가 스스로 올라타 굴리면 바퀴가 도는 게 맞음.
                // 전엔 내려놓은 고양이만 보고 '아무도 안 타는데 돎'으로 셈해 판마다 갈렸음 (0.14.33 1판 −3.1 rad/s · #67 −2.8 rad/s — 둘 다 '아무도 안 탄 채
                // 돈 시간'은 0~0.5초인데 바퀴는 10초 넘게 돌았음 → 그동안 다른 팸이 타고 있었던 것으로 보임). 이제 어느 팸도 타지 않을 때만 보고, 탄 팸 이름을 적어 확인함
                func riders() -> [String] { s.dogs.filter { $0.ridesWheel(w) }.map { s.fam.pet($0.pid)?.name ?? "?" } }
                var extra: Float = 0
                while abs(w.wheelW) > 0.05 && extra < 20 && (!riders().isEmpty || extra < 10) { try await run(0.5); extra += 0.5 }
                let rs = riders()
                print("SIMCARE 캣휠 \(s.fam.pet(cat.pid)?.name ?? "?") 탔음 \(rode) · 지금 타는 팸 \(rs.isEmpty ? "없음" : rs.joined(separator: "·")) · 바퀴 빠르기 \(w.wheelW) · 아무도 안 탄 채 가장 오래 돈 시간 \(String(format: "%.1f", s.simWheelFreeMax))초")
                if rs.isEmpty && abs(w.wheelW) > 0.05 { fails.append("캣휠: 아무도 타지 않는데 바퀴가 계속 돎 (\(w.wheelW) rad/s)") }
                if s.simWheelFreeMax > 12 { fails.append("캣휠: 아무도 안 탄 바퀴가 \(Int(s.simWheelFreeMax))초 이어서 돎") }
            }
            for l in (s.simLog ?? []) where l.contains("캣휠") { print("SIMCARE 기록 " + l) }
            s.simEnd()
        }
        for l in fails { print("SIMCARE 실패 " + l) }
        XCTAssertTrue(fails.isEmpty, "돌봄 시험: " + fails.joined(separator: " / "))
    }

    /// 0.14.28 혼자 사는 팸의 화장실·패드 (형선님 6번 — 고양이 1마리 · 강아지 패드). 돌봄 시험에서 고양이가 '화장실까지 못 감 (길 −1)'으로
    /// 바닥에 실수한 까닭을 가르려고: 물건 열네 개가 몰린 돌봄 장면이 아닌, 트인 바닥에 화장실·패드만 둔 장면.
    /// ① 고양이 혼자 + 앞이 트인 화장실 → 모래에 봐야 함 ② 같은 화장실 앞(들어가는 쪽)을 물건으로 막음 → 무엇을 하는지 기록만
    /// ③ 배변 훈련 다 된 강아지 혼자 + 패드 → 패드에 봐야 함
    func testPottyAlone() async throws {
        let now = Date().timeIntervalSince1970
        var fails: [String] = []
        let dt: Float = 1.0 / 60
        func scene(_ bid: String, blockFront: Bool) async throws {
            var f = Self.family(now: now)
            f.pets = f.pets.filter { $0.species == bid }
            guard !f.pets.isEmpty else { return }
            f.active = f.pets[0].id
            f.pets[0].potty = 0.12; f.pets[0].food = 0.9; f.pets[0].water = 0.9; f.pets[0].energy = 0.9; f.pets[0].train = 1
            f.home.litterUses = 8; f.home.padUses = 3
            let s = PlaySession()
            guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
            try await host(s.root)
            guard let d = s.dogs.first else { return }
            let cat = d.kind == .cat
            let box = s.simAdd(cat ? "litterbox" : "pad", at: SIMD3<Float>(0.7, 0, -1.9), yaw: 0.6)
            var blockName = ""
            if blockFront && cat {
                let gg = d.anim.growth.g
                let e = box.entity.convert(position: SIMD3<Float>(0, 0, 0.174 + 0.10 * gg + 0.06), to: nil)
                _ = s.simAdd("toybox", at: SIMD3<Float>(e.x, 0, e.z), yaw: 0.6)
                blockName = " · 앞을 장난감 상자로 막음"
            }
            d.simDrop(at: SIMD3<Float>(-0.5, 0, -1.2))
            let uses0 = s.home.litterUses, pad0 = s.home.padUses
            for n in 0..<(50 * 60) {
                s.simStep(dt)
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
            }
            let p = s.fam.pet(d.pid)
            let notes = (s.simLog ?? []).filter { $0.hasPrefix("돌봄 ") && ($0.contains(" 쉬 ") || $0.contains(" 똥 ") || $0.contains("화장실 앞으로 못 감")) }
            let gg = d.anim.growth.g
            let e = box.entity.convert(position: SIMD3<Float>(0, 0, 0.174 + 0.10 * gg + 0.06), to: nil)
            print("SIMPOTTY \(p?.name ?? bid)(\(bid)) 혼자\(blockName) · 볼일 \(notes.count)번 · 모래 \(uses0)→\(s.home.litterUses) · 패드 \(pad0)→\(s.home.padUses) · 배변 게이지 \(Int((p?.potty ?? 0) * 100))%"
                  + (cat ? String(format: " · 들어갈 자리 (%.2f, %.2f) 화장실에서 %.2fm", e.x, e.z, simd_distance(SIMD2<Float>(e.x, e.z), SIMD2<Float>(box.pos.x, box.pos.z))) : ""))
            for l in notes { print("SIMPOTTY   " + l) }
            for l in (s.simLog ?? []) where l.contains("길") && (l.contains("못") || l.contains("없")) { print("SIMPOTTY   길 " + l) }
            // 0.14.29: 앞을 막아도 옆·뒤로 들어가야 (시험 #55 에선 앞이 막히면 셋 다 바닥에 봤음)
            if blockFront && cat && !notes.isEmpty && s.home.litterUses >= uses0 { fails.append("\(bid): 화장실 앞이 막히자 옆·뒤로 들어가지 못하고 바닥에 봄") }
            if !blockFront {
                if notes.isEmpty { fails.append("\(bid): 50초 동안 볼일을 안 봄 (게이지 12%에서 시작)") }
                else if cat && s.home.litterUses >= uses0 { fails.append("\(bid): 혼자 사는 고양이가 앞이 트인 화장실을 두고 바닥에 봄") }
                else if !cat && s.home.padUses >= pad0 && !notes.contains(where: { $0.contains(" 패드 ·") }) { fails.append("\(bid): 훈련 다 된 강아지가 트인 패드를 두고 바닥에 봄") }
            }
            s.simEnd()
        }
        for b in Breeds.all { try await scene(b.id, blockFront: false) }
        for b in Breeds.all where b.kind == .cat { try await scene(b.id, blockFront: true) }
        for l in fails { print("SIMPOTTY 실패 " + l) }
        XCTAssertTrue(fails.isEmpty, "혼자 볼일 시험: " + fails.joined(separator: " / "))
    }

    /// 0.14.66 형선님 12/27 로그 '길없음 → 바닥': 기기 장면 그대로 — 밥그릇 줄·캣휠·담요 사이에 갇힌 셈이던 팸이 좁은 틈으로 나와 화장실·패드에 가는지.
    /// 화장실·패드는 14cm 여유로는 이어지지 않고 제 몸 폭 여유로는 이어지는 트인 자리에 둠 (계산으로 고른 자리)
    func testTightGaps() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("scenes/tight-20261227.txt")
        let cases = ReplayCase.parse(try String(contentsOf: url, encoding: .utf8))
        guard cases.count == 3 else { XCTFail("장면 셋이어야 함"); return }
        let plan: [(scene: Int, name: String, at: SIMD2<Float>)] = [(0, "은비", SIMD2<Float>(1.86, -2.78)), (1, "쿤스", SIMD2<Float>(0.12, -2.36)), (2, "쿤스", SIMD2<Float>(0.12, -2.2)), (2, "도카", SIMD2<Float>(0.12, -2.2))]
        var fails: [String] = [], got = [false: 0, true: 0], used = 0
        // 전(끔)에서 '길없음'이 나와야 기기 기록을 재현한 것. 도카 장면만 재현됨(12/27 시험) — 은비·쿤스는 끈 쪽도 바로 감, 함께 돌려 나빠지지 않는지만 봄
        var noWay: [Bool: [Int]] = [false: [0, 0, 0, 0], true: [0, 0, 0, 0]]
        var took: [Bool: Float] = [false: 0, true: 0]
        Dog.simWhy = true
        // 0.14.85 가름: SIM_REPLAY=aheadoff 면 미리 피하기를 끄고 같은 시험 (쿤스#1 이 443 의 13초에서 43~84초로 느려진 까닭)
        let aheadWas = Dog.aheadOn, solidWas = Dog.aheadSolid
        if ProcessInfo.processInfo.environment["SIM_REPLAY"] == "aheadoff" { Dog.aheadOn = false }
        if ["aheadnew", "aheadroam"].contains(ProcessInfo.processInfo.environment["SIM_REPLAY"] ?? "") { Dog.aheadSolid = true }
        let roamWas = Dog.aheadRoam, planWas = Dog.aheadPlan
        if ProcessInfo.processInfo.environment["SIM_REPLAY"] == "aheadplan" { Dog.aheadPlan = true }
        let easeWas = Dog.aheadEase
        if ProcessInfo.processInfo.environment["SIM_REPLAY"] == "aheadease" { Dog.aheadEase = true }
        if ["aheadnew", "aheadon"].contains(ProcessInfo.processInfo.environment["SIM_REPLAY"] ?? "") { Dog.aheadRoam = false }
        print("SIMPOTTY 미리 피하기 \(Dog.aheadOn ? "켬" : "끔") · 물건 모양 보기 \(Dog.aheadSolid ? "켬" : "끔") · 돌아다닐 때만 \(Dog.aheadRoam ? "켬" : "끔") · 길만 미리 바꾸기 \(Dog.aheadPlan ? "켬" : "끔")")
        defer { Dog.tightOn = true; Dog.simWhy = false; Dog.aheadOn = aheadWas; Dog.aheadSolid = solidWas; Dog.aheadRoam = roamWas; Dog.aheadPlan = planWas; Dog.aheadEase = easeWas }
        // 같은 씨앗으로 고치기 전(끔)과 뒤(켬)를 견줌
        for on in [false, true] {
        Dog.tightOn = on
        for ci in plan.indices {
            let rc = cases[plan[ci].scene]
            for k in 1...2 {
                Rng.seed(UInt64(k) &* 7919)
                let s = PlaySession()
                guard s.simBeginReplay(rc) else { XCTFail("팸 몸을 만들지 못함"); return }
                try await host(s.root)
                try await Task.sleep(nanoseconds: 300_000_000)
                guard let i = s.fam.pets.firstIndex(where: { $0.name == plan[ci].name }), let d = s.dogs.first(where: { $0.pid == s.fam.pets[i].id }) else { XCTFail("팸 없음"); return }
                let cat = d.kind == .cat
                s.fam.pets[i].potty = 0.12; s.fam.pets[i].train = 1
                s.home.litterUses = 8; s.home.padUses = 3; s.home.padTears = 0
                let from = d.pos, face = d.yaw
                s.simAdd(cat ? "litterbox" : "pad", at: SIMD3<Float>(plan[ci].at.x, 0, plan[ci].at.y), yaw: 0)
                // 기록이 남은 바로 그 자리에서 곧장 볼일을 시작 (먼저 서성이다 우연히 빠져나오지 않게)
                s.simStep(1.0 / 60)
                d.simPlace(from, yaw: face, act: "potty-now", goal: nil)
                var trail: [String] = [], fine: [String] = [], sec: Float = 90
                for n in 0..<(90 * 60) {
                    s.simStep(1.0 / 60)
                    if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                    if ci == 1 && n < 300 && n % 9 == 0 { fine.append(String(format: "%.2f초 (%.2f, %.2f) ", Float(n) / 60, d.pos.x, d.pos.z) + d.simAheadNow) }
                    if n % 90 == 0 { trail.append(String(format: "%.1f초 (%.2f, %.2f) %@ · %@", Float(n) / 60, d.pos.x, d.pos.z, "\(d.act)", d.simWhyNow)) }
                    if cat ? s.home.litterUses < 8 : s.home.padUses < 3 { sec = Float(n) / 60; break }
                }
                let ok = cat ? s.home.litterUses < 8 : s.home.padUses < 3
                let sunk = (s.simLog ?? []).filter { $0.contains(plan[ci].name) && $0.contains("물건에 묻힘") }.count
                if ok { got[on, default: 0] += 1 }
                used += d.tightN
                noWay[on]![ci] += d.noWayN; took[on]! += sec
                print("SIMPOTTY \(on ? "뒤" : "전") 좁은 틈 \(plan[ci].name)#\(ci) 씨앗 \(k): \(ok ? "갔음" : "못 감") \(Int(sec))초 · 길없음 \(d.noWayN)번 · 좁은 틈 길 \(d.tightN)번, 그 길에서 걸침 \(Int(d.tightPen * 1000))mm · 물건에 묻힘 \(sunk)")
                for l in (s.simLog ?? []) where l.hasPrefix("돌봄 \(plan[ci].name)") || (l.contains("물건에 묻힘") && l.contains(plan[ci].name)) { print("SIMPOTTY   " + l) }
                if !ok || d.tightPen > 0.03 || sec > 30 {
                    for l in fine { print("SIMPOTTY   잘게 " + l) }
                    for l in trail { print("SIMPOTTY   자취 " + l) }
                    for l in (s.simScenes ?? []).prefix(60) where !l.contains("@replay") { print("SIMPOTTY   장면 " + l) }
                }
                if on && (!ok || d.tightPen > 0.03) { fails.append("\(plan[ci].name)#\(ci)/\(k)") }
                s.simEnd()
            }
        }
        }
        print("SIMPOTTY 좁은 틈 견줌: 전 \(got[false]!) → 뒤 \(got[true]!) / \(plan.count * 2) · 좁은 틈 길 \(used)번")
        print("SIMPOTTY 좁은 틈 길없음 장면마다: 전 \(noWay[false]!) → 뒤 \(noWay[true]!) · 걸린 시간 모두 \(Int(took[false]!)) → \(Int(took[true]!))초")
        XCTAssertGreaterThan(noWay[false]![3], 0, "고치기 전 도카 장면에서 기록의 길없음이 재현되지 않음")
        XCTAssertGreaterThan(used, 0, "좁은 틈 길을 한 번도 안 썼으면 시험이 아님")
        XCTAssertTrue(fails.isEmpty, "좁은 틈을 못 지남: " + fails.joined(separator: ", "))
    }

    /// 0.14.83 (빌드 439 기기 기록 12/30): 다른 팸이 있는 자리로 들어가 겹침 (바구니 앞 스타·쿤스 12cm · 터널 입구 은비·쿤스 11cm). 같은 씨앗으로 고치기 전(끔)과 뒤(켬)를 견줌 — 전에서 재현돼야 시험이 됨
    func testPackSpots() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("scenes/box-20261230.txt")
        guard let rc = ReplayCase.parse(try String(contentsOf: url, encoding: .utf8)).first else { XCTFail("장면이 없음"); return }
        let was = Dog.packSpotOn
        defer { Dog.packSpotOn = was; Rng.unseed() }
        let dt: Float = 1.0 / 60
        let seeds = Int(ProcessInfo.processInfo.environment["SIM_SEEDS"] ?? "") ?? 8
        func odd(_ s: PlaySession) -> String { AnomalyWatch.Kind.allCases.compactMap { (k: AnomalyWatch.Kind) -> String? in (s.watch.counts[k] ?? 0) > 0 ? "\(k.key)=\(s.watch.counts[k] ?? 0)" : nil }.joined(separator: " ") }
        func dog(_ s: PlaySession, _ name: String) -> Dog? { s.dogs.first { s.fam.pet($0.pid)?.name == name } }
        // 겹침: 가장 깊은 값(cm)과 2cm 넘게 겹친 시간(초)
        var deep: [String: [Bool: [Float]]] = [:], long: [String: [Bool: Float]] = [:]
        // 터널: 기록처럼 잠깐(4초) 서 있다 갈 때 / 길막(90초) 은 끝까지 안 비킬 때 — 더 나빠지지만 않으면 됨
        // SIM_REPLAY=tunnel 이면 터널만 (다른 이상이 늘지 않는지 씨앗을 많이 볼 때)
        let onlyTunnel = ProcessInfo.processInfo.environment["SIM_REPLAY"] == "tunnel"
        var slides: [Bool: Int] = [:]
        for what in onlyTunnel ? ["터널"] : ["바구니", "터널", "길막"] {
            for on in [false, true] {
                Dog.packSpotOn = on
                for k in 1...max(1, what == "길막" ? 2 : seeds) {
                    Rng.seed(UInt64(k) &* 7919)
                    let s = PlaySession()
                    guard s.simBeginReplay(rc) else { XCTFail("팸 몸을 만들지 못함"); return }
                    try await host(s.root)
                    try await Task.sleep(nanoseconds: 300_000_000)
                    s.simStep(dt)
                    guard let mover = dog(s, what == "바구니" ? "쿤스" : "은비"), let still = dog(s, what == "바구니" ? "스타" : "쿤스"),
                          let p = s.props.first(where: { $0.base == (what == "바구니" ? "toybox" : "tunnel") }) else { XCTFail("팸·물건 없음"); return }
                    if what == "바구니" {
                        // 기록의 -1.5초: 스타는 바구니 앞에 앉아 조르는 중, 쿤스는 꺼내러 오는 중
                        still.simAt(p, .scratch, phase: 10, at: SIMD2<Float>(1.90, -1.22), yaw: -2.304, posture: "sit")
                        mover.simAt(p, .scratch, phase: 0, at: SIMD2<Float>(1.66, -1.75), yaw: 1.292)
                    } else {
                        var az3 = p.entity.convert(direction: SIMD3<Float>(0, 0, 1), to: nil); az3.y = 0
                        var az = simd_normalize(SIMD2<Float>(az3.x, az3.z))
                        if az.x > 0 { az = -az }                          // 트인 쪽(서쪽) 입구
                        let c = SIMD2<Float>(p.pos.x, p.pos.z), out = c + az * 0.62
                        mover.simAt(p, .scratch, phase: 6, at: c, yaw: atan2(az.x, az.y))
                        still.simPlace(SIMD3<Float>(out.x, s.room.floorY ?? 0, out.y), yaw: atan2(-az.y, az.x), act: "", goal: nil)
                        still.simForce(.idle)
                        if what == "터널" { still.simUntil(4) }
                    }
                    var worst: Float = 0, sec: Float = 0, stages: [Int] = []
                    for n in 0..<((what == "바구니" ? 25 : 18) * 60) {
                        s.simStep(dt)
                        if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                        if mover.act == .scratch, stages.last != mover.simStage { stages.append(mover.simStage) }
                        let gp = mover.gap(to: still)
                        if gp < 0 { worst = max(worst, -gp) }
                        if gp < -0.02 { sec += dt }
                    }
                    deep[what, default: [:]][on, default: []].append(worst * 100)
                    long[what, default: [:]][on, default: 0] += sec
                    let cnt = odd(s)
                    slides[on, default: 0] += s.watch.counts[.slide] ?? 0
                    for l in (s.simLog ?? []) where l.contains("미끄러짐") { print("SIMSPOT   \(on ? "뒤" : "전") \(what) \(k) | " + l) }
                    print("SIMSPOT \(on ? "뒤" : "전") \(what) 씨앗 \(k): 가장 깊은 겹침 \(String(format: "%.1f", worst * 100))cm · 2cm 넘게 \(String(format: "%.1f", sec))초 · 단계 \(stages.prefix(14)) · 끝 \(mover.act) (\(String(format: "%.2f, %.2f", mover.pos.x, mover.pos.z))) · 이상 \(cnt)")
                    s.simEnd()
                }
            }
            let a = deep[what]![false]!, b = deep[what]![true]!
            print(String(format: "SIMSPOT %@ 견줌: 가장 깊은 겹침 %.1f → %.1fcm · 겹친 시간 %.1f → %.1f초", what, a.max() ?? 0, b.max() ?? 0, long[what]![false]!, long[what]![true]!))
        }
        print("SIMSPOT 미끄러짐 모두: \(slides[false] ?? 0) → \(slides[true] ?? 0)번")
        if onlyTunnel { return }
        // 바구니 겹침은 고치기 전에도 씨앗 넷 중 하나쯤만 나와(씨앗 넷이면 안 나올 때도 있음) 재현은 적기만 함 — 고친 뒤가 5cm 를 안 넘는지는 그대로 봄
        if (deep["바구니"]![false]!.max() ?? 0) < 6 { print("SIMSPOT 바구니: 이번 씨앗들에선 고치기 전 겹침이 재현 안 됨") }
        XCTAssertLessThan(deep["바구니"]![true]!.max() ?? 99, 5, "바구니 앞에서 겹침")
        XCTAssertGreaterThan(deep["터널"]![false]!.max() ?? 0, 6, "고치기 전 터널 앞 겹침이 재현되지 않음")
        XCTAssertLessThan(deep["터널"]![true]!.max() ?? 99, 5, "터널 앞에서 겹침")
        XCTAssertLessThan(long["길막"]![true]!, long["길막"]![false]! + 0.5, "끝까지 안 비키는 팸과 더 오래 겹침")
    }

    /// 0.14.85 (형선님 12/31 '장애물 앞에서 움찔하다 다른 길로'): 기기 기록의 실제 방 칸·물건에서 여섯 팸이 이리저리 걸어 다니게 하고, 걷다 선 것·2초 안에
    /// 다시 걸은 것(움찔)을 까닭마다 셈. 같은 씨앗으로 고치기 전(끔)과 뒤(켬). 짝수 씨앗은 사람도 방을 오감. SIM_REPLAY=off|on 이면 한쪽만
    func testWalkAhead() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("scenes/walk-20261231.txt")
        let cases = ReplayCase.parse(try String(contentsOf: url, encoding: .utf8))
        guard !cases.isEmpty else { XCTFail("장면이 없음"); return }
        let env = ProcessInfo.processInfo.environment
        let seeds = Int(env["SIM_SEEDS"] ?? "") ?? 2, only = ["new", "roam", "ease"].contains(env["SIM_REPLAY"] ?? "") ? "on" : (env["SIM_REPLAY"] ?? ""), solidWas = Dog.aheadSolid, roamWas = Dog.aheadRoam
        if ["new", "roam"].contains(env["SIM_REPLAY"] ?? "") { Dog.aheadSolid = true; Dog.aheadRoam = env["SIM_REPLAY"] == "roam" }
        let easeWas = Dog.aheadEase
        if env["SIM_REPLAY"] == "ease" { Dog.aheadEase = true }
        defer { Dog.aheadEase = easeWas }
        print("SIMWALK 늦추고 돌아서기 \(Dog.aheadEase ? "켬" : "끔") · 물건 모양 보기 \(Dog.aheadSolid ? "켬" : "끔")")
        defer { Dog.aheadSolid = solidWas; Dog.aheadRoam = roamWas }
        let was = Dog.aheadOn
        Dog.simWhy = true
        defer { Dog.aheadOn = was; Dog.simWhy = false; Rng.unseed() }
        let dt: Float = 1.0 / 60, len = 45
        // got 처음 보낸 자리에 닿음, moved 길이 막혀 바꾼 자리에 닿음, other 바꿨지만 못 닿음, missed 못 감
        var goals: [Bool: (got: Int, moved: Int, other: Int, missed: Int, sec: Double)] = [false: (0, 0, 0, 0, 0), true: (0, 0, 0, 0, 0)]
        var sum: [Bool: Dog.WalkStat] = [:], odd: [Bool: [String: Int]] = [false: [:], true: [:]]
        func line(_ d: [String: Int]) -> String { d.filter { $0.value > 0 }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.key) \($0.value)" }.joined(separator: " · ") }
        // 움찔 장면을 눈으로 보려고: 선 때 앞뒤 1.5초의 뼈 자리를 적음 (까닭마다 두 장면)
        struct Clip { var why: String, left: Int, rows: [String] }
        var clipN: [String: Int] = [:]
        Dog.simBones = true
        defer { Dog.simBones = false }
        for on in [false, true] where only.isEmpty || only == (on ? "on" : "off") {
            Dog.aheadOn = on
            var all = Dog.WalkStat()
            for (ci, rc) in cases.enumerated() {
                for k in 1...max(1, seeds) {
                    Rng.seed(UInt64(k) &* 7919)
                    let s = PlaySession()
                    guard s.simBeginReplay(rc) else { XCTFail("팸 몸을 만들지 못함"); return }
                    try await host(s.root)
                    try await Task.sleep(nanoseconds: 300_000_000)
                    // 갈 자리: 방 칸에서 걸어 닿는 자리 (씨앗마다 같은 차례 — 켬·끔이 같은 곳들을 받음)
                    var g = SystemSeed(UInt64(ci * 100 + k))
                    let nav = s.room.nav
                    s.simStep(dt)
                    let from = s.dogs.first.map { SIMD2<Float>($0.pos.x, $0.pos.z) } ?? .zero
                    let cells = nav.flood(from: from).sorted()
                    guard cells.count > 30 else { print("SIMWALK 장면 \(ci) 걸을 칸 \(cells.count) — 건너뜀"); s.simEnd(); break }
                    var restAt = [Double](repeating: 0, count: s.dogs.count), t = 0.0
                    // 보낸 자리마다: 그 자리(30cm)에 닿았는지, 다른 자리로 바꿨는지, 못 갔는지
                    var sent = [SIMD2<Float>?](repeating: nil, count: s.dogs.count), sentAt = restAt, sentRe = [Int](repeating: 0, count: s.dogs.count)
                    let u0 = nav.center(cells[Int(g.next() % UInt64(cells.count))])
                    var uTo = nav.center(cells[Int(g.next() % UInt64(cells.count))]), uAt = u0
                    let wall = Date()
                    var ring = [[String]](repeating: [], count: s.dogs.count), seenT = [Int](repeating: 0, count: s.dogs.count), seenB = seenT, clip = [Clip?](repeating: nil, count: s.dogs.count)
                    for n in 0..<(len * 60) {
                        if k % 2 == 0 {                              // 사람: 초당 45cm 로 걸어 다님
                            let dv = uTo - uAt, dl = simd_length(dv)
                            if dl < 0.1 { uTo = nav.center(cells[Int(g.next() % UInt64(cells.count))]) } else { uAt += dv / dl * min(dl, 0.45 * dt) }
                            s.simStand(at: uAt, facing: dl > 0.01 ? dv / dl : SIMD2<Float>(0, 1))
                        }
                        s.simStep(dt); t += Double(dt)
                        if n % 20 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                        for (i, d) in s.dogs.enumerated() where on {
                            if n % 3 == 0, !d.simJoints.isEmpty {
                                let b = d.simJoints.map { String(format: "%.3f,%.3f,%.3f", $0.x, $0.y, $0.z) }.joined(separator: ";")
                                ring[i].append(String(format: "%.2f|", t) + "\(d.simAheadNow)|" + b)
                                if ring[i].count > 40 { ring[i].removeFirst() }
                                if clip[i] != nil {
                                    clip[i]!.rows.append(ring[i].last!); clip[i]!.left -= 1
                                    if clip[i]!.left <= 0 {
                                        let c = clip[i]!; clip[i] = nil
                                        print("SIMWALKCLIP == \(c.why) 장면 \(ci) 씨앗 \(k) 팸 \(i) \(d.pid) 뼈 " + d.simParents.map { "\($0)" }.joined(separator: ","))
                                        for l in c.rows { print("SIMWALKCLIP \(l)") }
                                    }
                                }
                            }
                            var why: String?
                            if d.walkStat.turned.count > seenT[i] { why = d.walkStat.turned.last }
                            if d.walkStat.block.count > seenB[i] { why = "막힘" }
                            seenT[i] = d.walkStat.turned.count; seenB[i] = d.walkStat.block.count
                            if let w = why, clip[i] == nil, clipN[w, default: 0] < 2, ring[i].count >= 40 {
                                clipN[w, default: 0] += 1
                                clip[i] = Clip(why: w, left: 30, rows: ring[i])
                            }
                        }
                        for (i, d) in s.dogs.enumerated() {
                            let at = SIMD2<Float>(d.pos.x, d.pos.z), re = d.walkStat.regoal > sentRe[i]
                            guard let q = sent[i] else { continue }
                            let hit = simd_distance(q, at) < 0.3, hit2 = re && simd_distance(d.simSpot, at) < 0.3
                            guard hit || hit2 || d.act != .wander else { continue }
                            sent[i] = nil
                            if hit { goals[on]!.got += 1; goals[on]!.sec += t - sentAt[i] }
                            else if hit2 { goals[on]!.moved += 1 }
                            else if re { goals[on]!.other += 1 }
                            else { goals[on]!.missed += 1 }
                        }
                        for (i, d) in s.dogs.enumerated() where d.simIdle {
                            if restAt[i] == 0 { restAt[i] = t + 0.8; continue }
                            guard t > restAt[i] else { continue }
                            restAt[i] = 0
                            let me = SIMD2<Float>(d.pos.x, d.pos.z)
                            for _ in 0..<20 {
                                let q = nav.center(cells[Int(g.next() % UInt64(cells.count))])
                                if simd_distance(q, me) > 0.8 { d.simGo(q); sent[i] = q; sentAt[i] = t; sentRe[i] = d.walkStat.regoal; break }
                            }
                        }
                    }
                    var one = Dog.WalkStat()
                    for d in s.dogs { one.add(d.walkStat) }
                    all.add(one)
                    for kd in AnomalyWatch.Kind.allCases { odd[on]![kd.key, default: 0] += s.watch.counts[kd] ?? 0 }
                    let tw: Int = one.twitch.values.reduce(0, +), st: Int = one.stop.values.reduce(0, +), sec: Double = Date().timeIntervalSince(wall)
                    let head = String(format: "장면 %d 씨앗 %d: %.0fm · 움찔 %d · 섬 %d", ci, k, one.m, tw, st)
                    print("SIMWALK \(on ? "뒤" : "전") " + head + " (" + line(one.stop) + ") · 길찾기 \(one.plans) · 실제 \(Int(sec))초")
                    s.simEnd()
                }
            }
            sum[on] = all
            let p = 100 / max(1, all.m)
            let tw = Float(all.twitch.values.reduce(0, +)) * p, st = Float(all.stop.values.reduce(0, +)) * p, pm = Float(all.plans) / max(1, all.walkT) * 60, deg = all.turn * 57.3 / max(1, all.m)
            print("SIMWALK == \(on ? "뒤" : "전") " + String(format: "%.0fm 걸음 · 100m 마다 움찔 %.1f · 섬 %.1f · 스침 %.1f초", all.m, tw, st, all.rub * p))
            print("SIMWALK    " + String(format: "닿음 %d · 길찾기 걸음 1분에 %.0f · 미리 바꿈 %d · 다른 자리로 %d · 돈 각 %.0f°/m", all.arrive, pm, all.early, all.regoal, deg))
            let gl = goals[on]!, fr = all.froze.values.reduce(0, +)
            print("SIMWALK    " + String(format: "발까지 멈췄다 다시 걸음 %d번 (100m 에 %.1f, 한 번에 %.2f초) · 걸음 이어 돌아 나섬 %d", fr, Float(fr) * p, all.frozeT / Float(max(1, fr)), all.turnOut))
            print("SIMWALK    " + String(format: "보낸 자리: 닿음 %d (평균 %.1f초) · 바꾼 자리에 닿음 %d · 바꿨지만 못 닿음 %d · 못 감 %d", gl.got, gl.sec / Double(max(1, gl.got)), gl.moved, gl.other, gl.missed))
            print("SIMWALK    멈춘 까닭: " + line(all.froze))
            print("SIMWALK    움찔 까닭: " + line(all.twitch))
            print("SIMWALK    선 까닭: " + line(all.stop))
            for l in all.block { print("SIMWALK    막힘 | " + l) }
            print("SIMWALK    이상: " + line(odd[on]!))
        }
        if let a = sum[false], let b = sum[true] {
            let fa = Float(a.froze.values.reduce(0, +)) / a.m, fb = Float(b.froze.values.reduce(0, +)) / b.m
            let ta = Float(a.twitch.values.reduce(0, +)) / a.m, tb = Float(b.twitch.values.reduce(0, +)) / b.m
            XCTAssertLessThan(fb, 0.5 * fa, "발까지 멈췄다 다시 걷는 것이 절반으로 줄지 않음")
            XCTAssertLessThan(tb, ta, "움찔이 늘어남")
            XCTAssertGreaterThanOrEqual(Float(goals[true]!.got + goals[true]!.moved), 0.95 * Float(goals[false]!.got), "보낸 자리에 닿는 수가 줄어듦")
        }
    }

    /// 0.14.85 갈 곳이 있는 걸음(밥·물·볼일·부름·잠자리)이 미리 피하기로 나빠지지 않는지: 기기 장면 네 곳에서 팸 모두가 저마다 다른 볼일을 차례로 함.
    /// 30초 안에 못 닿으면 못 간 것(30초로 셈), 그 사이 포기하면 1초 뒤 다시. 씨앗이 짝수면 사람도 걸어 다님
    func testAheadErrands() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("scenes/walk-20261231.txt")
        let cases = ReplayCase.parse(try String(contentsOf: url, encoding: .utf8))
        guard !cases.isEmpty else { XCTFail("장면이 없음"); return }
        let env = ProcessInfo.processInfo.environment
        let seeds = Int(env["SIM_SEEDS"] ?? "") ?? 2, only = ["new", "roam", "plan", "ease"].contains(env["SIM_REPLAY"] ?? "") ? "on" : (env["SIM_REPLAY"] ?? ""), solidWas = Dog.aheadSolid, roamWas = Dog.aheadRoam, planWas = Dog.aheadPlan
        if env["SIM_REPLAY"] == "plan" { Dog.aheadPlan = true }
        if ["new", "roam"].contains(env["SIM_REPLAY"] ?? "") { Dog.aheadSolid = true; Dog.aheadRoam = env["SIM_REPLAY"] == "roam" }
        let easeWas = Dog.aheadEase
        if env["SIM_REPLAY"] == "ease" { Dog.aheadEase = true }
        defer { Dog.aheadEase = easeWas }
        print("SIMWALK 늦추고 돌아서기 \(Dog.aheadEase ? "켬" : "끔") · 물건 모양 보기 \(Dog.aheadSolid ? "켬" : "끔")")
        defer { Dog.aheadSolid = solidWas; Dog.aheadRoam = roamWas; Dog.aheadPlan = planWas }
        let was = Dog.aheadOn
        Dog.simWhy = true
        defer { Dog.aheadOn = was; Dog.simWhy = false; Rng.unseed() }
        let kinds = (env["SIM_SCALE"] ?? "") == "0" ? ["밥", "물", "잠자리"] : ["밥", "부름", "물", "잠자리", "볼일"], dt: Float = 1.0 / 60, len = 60, limit = 30.0
        struct Got { var n = 0, ok = 0, sec = 0.0, tries = 0 }
        var sum: [Bool: [String: Got]] = [false: [:], true: [:]], odd: [Bool: [String: Int]] = [false: [:], true: [:]], moved = [false: 0, true: 0]
        var walk: [Bool: Dog.WalkStat] = [false: Dog.WalkStat(), true: Dog.WalkStat()]
        func line(_ d: [String: Int]) -> String { d.filter { $0.value > 0 }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.key) \($0.value)" }.joined(separator: " · ") }
        for on in [false, true] where only.isEmpty || only == (on ? "on" : "off") {
            Dog.aheadOn = on
            for (ci, rc) in cases.enumerated() {
                for k in 1...max(1, seeds) {
                    Rng.seed(UInt64(k) &* 7919)
                    let s = PlaySession()
                    guard s.simBeginReplay(rc) else { XCTFail("팸 몸을 만들지 못함"); return }
                    try await host(s.root)
                    try await Task.sleep(nanoseconds: 300_000_000)
                    var g = SystemSeed(UInt64(ci * 100 + k))
                    let nav = s.room.nav
                    s.simStep(dt)
                    let from = s.dogs.first.map { SIMD2<Float>($0.pos.x, $0.pos.z) } ?? .zero
                    let cells = nav.flood(from: from).sorted()
                    guard cells.count > 30 else { print("SIMWALK 볼일 장면 \(ci) 걸을 칸 \(cells.count) — 건너뜀"); s.simEnd(); break }
                    // 기록의 그릇·잠자리는 임자 이름이 기기의 것이라 여기 팸의 것이 아님 → 같은 자리에 여기 팸 차례대로 임자를 바꿔 놓음 (첫 실행에서 밥·물·잠자리가 0번이던 까닭)
                    for base in ["bowl_food", "bowl_water", "bed", "blanket"] {
                        let old = s.props.filter { $0.base == base }
                        var who: [String] = []
                        for w in s.fam.pets {
                            let hasBed: Bool = s.props.contains(where: { $0.id == Own.key("bed", w.key) })
                            if base != "blanket" || !hasBed { who.append(w.key) }
                        }
                        for (j, p) in old.enumerated() {
                            let q: SIMD3<Float> = p.pos, f = p.entity.convert(direction: SIMD3<Float>(0, 0, 1), to: nil)
                            s.removeProp(p)
                            guard j < who.count else { continue }
                            let made = s.simAdd(Own.key(base, who[j]), at: q, yaw: atan2(f.x, f.z))
                            made.fill = 1
                        }
                    }
                    // 패드·모래 화장실이 없는 장면엔 둘레가 가장 트인 자리에 놓음 (켬·끔 같은 자리)
                    func widest(_ avoid: [SIMD2<Float>]) -> SIMD2<Float> {
                        var best = nav.center(cells[0]), top: Float = -1
                        for c in cells {
                            let q = nav.center(c)
                            var n: Float = 0
                            for a in 0..<12 { let w = Float(a) * .pi / 6; for r: Float in [0.2, 0.35, 0.5] where nav.walkable(q.x + sin(w) * r, q.y + cos(w) * r) { n += 1 } }
                            for v in avoid where simd_distance(v, q) < 0.9 { n -= 30 }
                            if n > top { top = n; best = q }
                        }
                        return best
                    }
                    var put = s.props.filter { ["bowl_food", "bowl_water", "bed", "blanket"].contains($0.base) }.map { SIMD2<Float>($0.pos.x, $0.pos.z) }
                    for it in ["pad", "litterbox"] where !s.props.contains(where: { $0.base == it }) {
                        let q = widest(put); put.append(q)
                        s.simAdd(it, at: SIMD3<Float>(q.x, 0, q.y), yaw: 0)
                    }
                    for i in s.fam.pets.indices { s.fam.pets[i].train = 1 }
                    let u0 = nav.center(cells[Int(g.next() % UInt64(cells.count))])
                    var uTo = nav.center(cells[Int(g.next() % UInt64(cells.count))]), uAt = u0, t = 0.0
                    var turn = s.dogs.indices.map { $0 + k }, at = [Double](repeating: -1, count: s.dogs.count), rest = [Double](repeating: 0.5, count: s.dogs.count), re = [Int](repeating: 0, count: s.dogs.count)
                    for n in 0..<(len * 60) {
                        let dv = uTo - uAt, dl = simd_length(dv)
                        if k % 2 == 0 { if dl < 0.1 { uTo = nav.center(cells[Int(g.next() % UInt64(cells.count))]) } else { uAt += dv / dl * min(dl, 0.45 * dt) } }
                        s.simStand(at: uAt, facing: dl > 0.01 ? dv / dl : SIMD2<Float>(0, 1))
                        s.simStep(dt); t += Double(dt)
                        if n % 20 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                        for (i, d) in s.dogs.enumerated() {
                            let kd = kinds[turn[i] % kinds.count]
                            if at[i] >= 0 {
                                let there = d.simThere(kd)
                                if there || t - at[i] > limit {
                                    sum[on]![kd, default: Got()].n += 1
                                    if there { sum[on]![kd]!.ok += 1 }
                                    sum[on]![kd]!.sec += min(limit, t - at[i])
                                    moved[on]! += d.walkStat.regoal - re[i]
                                    at[i] = -1; turn[i] += 1; rest[i] = t + 1
                                    d.simRest(5)
                                } else if d.simIdle, t > rest[i] { rest[i] = t + 1; sum[on]![kd, default: Got()].tries += 1; _ = d.simErrand(kd) }
                                continue
                            }
                            guard t > rest[i], d.simFree else { continue }
                            s.home.padUses = 3; s.home.litterUses = 8; s.home.padTears = 0
                            if d.simErrand(kd) { at[i] = t; rest[i] = t + 1; re[i] = d.walkStat.regoal } else { turn[i] += 1 }
                        }
                    }
                    // 장난감이 저절로 움직인 것은 까닭까지, 바닥에 묻힘·물건 묻힘은 줄 그대로
                    for l in (s.simLog ?? []) where l.contains("저절로 움직임") { print("SIMWALK 장난감 \(on ? "뒤" : "전") 장면 \(ci) 씨앗 \(k) | " + l) }
                    let n0 = kinds.map { "\($0) \(sum[on]![$0]?.ok ?? 0)/\(sum[on]![$0]?.n ?? 0)" }.joined(separator: " · ")
                    print("SIMWALK 볼일 \(on ? "뒤" : "전") 장면 \(ci) 씨앗 \(k)까지: " + n0)
                    for d in s.dogs { walk[on]!.add(d.walkStat) }
                    for kd in AnomalyWatch.Kind.allCases { odd[on]![kd.key, default: 0] += s.watch.counts[kd] ?? 0 }
                    s.simEnd()
                }
            }
            var all = Got()
            for kd in kinds {
                let v = sum[on]![kd] ?? Got()
                all.n += v.n; all.ok += v.ok; all.sec += v.sec; all.tries += v.tries
                print("SIMWALK 볼일 \(on ? "뒤" : "전") \(kd): " + String(format: "닿음 %d / %d · 평균 %.1f초 · 포기하고 다시 %d", v.ok, v.n, v.sec / Double(max(1, v.n)), v.tries))
            }
            print("SIMWALK == 볼일 \(on ? "뒤" : "전") 모두: " + String(format: "닿음 %d / %d (%.1f%%) · 평균 %.1f초 · 포기하고 다시 %d · 볼일 중에 다른 자리로 바꿈 %d", all.ok, all.n, 100 * Float(all.ok) / Float(max(1, all.n)), all.sec / Double(max(1, all.n)), all.tries, moved[on]!))
            let w = walk[on]!, per = 100 / max(1, w.m), fr = w.froze.values.reduce(0, +), tw = w.twitch.values.reduce(0, +), st = w.stop.values.reduce(0, +)
            print("SIMWALK    볼일 걸음: " + String(format: "%.0fm · 100m 마다 발까지 멈춤 %.1f · 움찔 %.1f · 섬 %.1f · 스침 %.1f초 · 미리 바꿈 %d · 길찾기 걸음 1분에 %.0f", w.m, Float(fr) * per, Float(tw) * per, Float(st) * per, w.rub * per, w.early, Float(w.plans) / max(1, w.walkT) * 60))
            print("SIMWALK    볼일 멈춘 까닭: " + line(w.froze))
            print("SIMWALK    볼일 움찔 까닭: " + line(w.twitch))
            for l in w.block { print("SIMWALK    볼일 막힘 | " + l) }
            print("SIMWALK    볼일 이상: " + odd[on]!.filter { $0.value > 0 }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.key) \($0.value)" }.joined(separator: " · "))
            for kd in kinds { XCTAssertGreaterThan(sum[on]![kd]?.n ?? 0, 20, "\(kd): 거의 안 해 봐서 시험이 아님") }
            XCTAssertEqual(moved[on]!, 0, "볼일 보러 가다 다른 자리로 바꿈")
        }
    }

    /// 0.14.93 서 있거나 자는 팸 바로 위에 바닥 물건을 놓기 (천천히 내리기 · 한 번에 놓기) — 놓은 뒤 몸이 물건에 겹친 시간과 발이 묻힌 깊이, 끔/켬 견줌
    func testDropOnPet() async throws {
        let was = Dog.stepAsideOn
        defer { Dog.stepAsideOn = was; Rng.unseed() }
        let now = Date().timeIntervalSince1970, dt: Float = 1.0 / 60
        var total: [Bool: Float] = [false: 0, true: 0], stuck: [Bool: Int] = [false: 0, true: 0], n = 0
        for on in [false, true] {
            Dog.stepAsideOn = on
            for item in ["steps", "toybox"] { for pose in ["stand", "sleep", "bed", "baby"] { for slow in [false, true] {
                if pose == "bed" || pose == "baby", slow { continue }
                Rng.seed(77)
                let s = PlaySession()
                var f = Self.family(now: now, ages: [pose == "baby" ? 8 : 700])
                if pose != "stand" { for i in f.pets.indices { f.pets[i].energy = 0.3 } }
                guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
                try await host(s.root)
                try await Task.sleep(nanoseconds: 200_000_000)
                var ps: [Prop] = []
                for (i, d) in s.dogs.enumerated() {
                    let at = SIMD3<Float>((Float(i) - 2.5) * 1.4, 0, -2.2)
                    d.simPlace(at, yaw: Float(i) * 1.1, act: "", goal: nil)
                    if pose == "bed" { s.simAdd("blanket", at: at, yaw: 0) }          // 담요 위에서 자는 팸 (물건은 담요와 팸 위에)
                    if pose == "stand" { d.simUntil(20) } else { d.simForce(.sleep, phase: 1); d.simUntil(0) }
                    let p = Prop(item); s.simPut(p, at: SIMD3<Float>(at.x + 0.06, 1.2, at.z - 0.10)); ps.append(p)
                }
                func steps(_ sec: Float, _ each: (Int) -> Void) async throws {
                    for k in 0..<Int(sec * 60) { s.simStep(dt); each(k); if k % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) } }
                }
                try await steps(pose == "stand" ? 1 : 6) { _ in }
                // 놓는 자리는 지금 팸이 있는 곳
                let spots = s.dogs.map { SIMD2<Float>($0.pos.x + 0.06, $0.pos.z - 0.10) }
                if slow { try await steps(2) { k in for (p, q) in zip(ps, spots) { s.simCarry(p, at: SIMD3<Float>(q.x, 0.8 * (1 - Float(k) / 120), q.y)) } } }
                for (p, q) in zip(ps, spots) { s.simSetDown(p, at: q) }
                var sec = [Float](repeating: 0, count: 6), deep = [Float](repeating: 0, count: 6), last = [Float](repeating: 0, count: 6)
                try await steps(10) { _ in          // baby: 물건이 놓인 자리는 ps[i].placed 로 봄 (새끼 곁으로 비켜 놓였으면 그 자리)
                    for (i, d) in s.dogs.enumerated() where i < ps.count {
                        guard let pl = ps[i].placed else { continue }
                        let lie = ["side", "belly", "curl", "down", "rest", "sleep"].contains(d.anim.posture)
                        let pen = Fit.overlap(d.petBody, Fit.Pose(at: SIMD2<Float>(d.pos.x, d.pos.z), yaw: d.yaw, footY: d.pos.y, lying: lie), [pl]).pen
                        last[i] = pen
                        if pen > 0.02 { sec[i] += dt }
                        deep[i] = max(deep[i], d.simPawDeep)
                    }
                }
                let left = last.filter { $0 > 0.02 }.count
                total[on]! += sec.reduce(0, +); stuck[on]! += left; if on { n += 6 }
                print("SIMSPOT 팸 위에 놓기 \(on ? "뒤" : "전") \(item) \(pose) \(slow ? "천천히" : "한 번에"): 겹친 초 " + sec.map { String(format: "%.1f", $0) }.joined(separator: " ") + " · 발 묻힘 cm " + deep.map { String(format: "%.0f", $0 * 100) }.joined(separator: " ") + " · 10초 뒤에도 겹침 \(left) · " + AnomalyWatch.Kind.allCases.filter { (s.watch.counts[$0] ?? 0) > 0 }.map { "\($0.key) \(s.watch.counts[$0] ?? 0)" }.joined(separator: " "))
                for l in (s.simLog ?? []).filter({ $0.contains("비켜") }).prefix(8) { print("SIMSPOT    줄 \(l)") }
                s.simEnd()
            } } }
        }
        print(String(format: "SIMSPOT == 팸 위에 놓기 (%ld번): 겹친 시간 %.1f → %.1f초 · 10초 뒤에도 겹침 %ld → %ld", n, total[false]!, total[true]!, stuck[false]!, stuck[true]!))
        XCTAssertEqual(stuck[true]!, 0, "물건 속에 그대로 남은 팸이 있음")
        XCTAssertLessThan(total[true]!, 0.5 * total[false]!, "덜 비킴")
    }

    /// 0.14.100 돌아다니려고 제자리에서 돌다 엉덩이가 곁의 팸에 닿던 것 — ① 여섯 종이 저마다 뒤에 엎드린 팸을 두고 그 반대쪽으로 나섬 ② 기기 장면(12/20-01 · 12/21-08) 씨앗 여섯씩. 끔/켬
    func testTurnByPack() async throws {
        let was = Dog.turnPackOn
        defer { Dog.turnPackOn = was; Rng.unseed() }
        let now = Date().timeIntervalSince1970, dt: Float = 1.0 / 60
        var still: [Bool: Float] = [false: 0, true: 0], spun: [Bool: Float] = [false: 0, true: 0], first: [Bool: Float] = [false: 0, true: 0]
        var sec: [Bool: Float] = [false: 0, true: 0], n: [Bool: Int] = [false: 0, true: 0], went: [Bool: Int] = [false: 0, true: 0], dev: [Bool: Int] = [false: 0, true: 0]
        for on in [false, true] {
            Dog.turnPackOn = on
            for seed in 1...8 { for swap in [false, true] {
                Rng.seed(UInt64(seed) &* 7919)
                let s = PlaySession()
                guard s.simBegin(Self.family(now: now, ages: [700]), t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
                try await host(s.root)
                try await Task.sleep(nanoseconds: 200_000_000)
                var pairs: [(a: Dog, b: Dog, p: SIMD2<Float>)] = []
                for k in 0..<3 {
                    let a = s.dogs[swap ? k * 2 + 1 : k * 2], b = s.dogs[swap ? k * 2 : k * 2 + 1]
                    // 기기 장면 그대로의 놓임: 170° 로 선 팸이 -58° 쪽으로 나서고, 곁 팸은 나설 쪽의 반대편에서 이쪽(-97°)을 보고 엎드림. 거울로도.
                    // 시작할 때 두 몸 틈은 2cm 남짓 (겹치지 않게 떨어뜨림) — 첫 판(53079209661)은 1cm 겹쳐 놓아 놓은 자리의 겹침이 섞였음
                    let m: Float = seed % 2 == 0 ? 1 : -1, jig = Float(seed / 2) * 0.12 - 0.24
                    let p = SIMD2<Float>(Float(k - 1) * 3.2, -2.6), go: Float = m * (-1.01 + jig), face: Float = m * 2.97
                    let rear = SIMD2<Float>(sin(go + .pi), cos(go + .pi))
                    a.simPlace(SIMD3<Float>(p.x, 0, p.y), yaw: face, act: "", goal: nil)
                    var q = p + rear * 0.15
                    b.simPlace(SIMD3<Float>(q.x, 0, q.y), yaw: m * -1.69, act: "", goal: nil)
                    while a.gap(to: b) < 0.02, simd_distance(q, p) < 1.2 { q += rear * 0.01; b.simPlace(SIMD3<Float>(q.x, 0, q.y), yaw: m * -1.69, act: "", goal: nil) }
                    b.simUntil(60); b.anim.setPosture("down")
                    let t = p - rear * 1.2
                    a.simGo(t)
                    pairs.append((a, b, p))
                }
                // 겹침과 함께 나빠지면 안 되는 것도 셈: 서 있은 시간(10초 안에 안 움직이고 안 돈 시간), 돈 각도, 30cm 벗어나기까지 걸린 시간
                var ly = pairs.map { $0.a.yaw }, lp = pairs.map { $0.p }, out = [Float](repeating: 10, count: 3), ov = [Float](repeating: 0, count: 3)
                for k in 0..<600 {
                    s.simStep(dt)
                    for (i, x) in pairs.enumerated() {
                        let c = SIMD2<Float>(x.a.pos.x, x.a.pos.z), dy = abs(Q.adiff(x.a.yaw, ly[i]))
                        if x.a.gap(to: x.b) < -0.02 { sec[on]! += dt; ov[i] += dt }
                        if simd_distance(c, lp[i]) < 0.0003 && dy < 0.002 { still[on]! += dt }
                        spun[on]! += dy; ly[i] = x.a.yaw; lp[i] = c
                        if out[i] >= 10, simd_distance(c, x.p) > 0.3 { out[i] = Float(k) * dt }
                    }
                    if k % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                }
                for (i, x) in pairs.enumerated() where ov[i] > 0 { print(String(format: "SIMSPOT   돌기 겹침 %@ 씨앗 %ld %@ 곁 %@: %.1f초 · 벗어남 %.1f초", on ? "뒤" : "전", seed, s.fam.pet(x.a.pid)?.name ?? "", s.fam.pet(x.b.pid)?.name ?? "", ov[i], out[i])) }
                first[on]! += out.reduce(0, +)
                for x in pairs { n[on]! += 1; if simd_distance(SIMD2<Float>(x.a.pos.x, x.a.pos.z), x.p) > 0.3 { went[on]! += 1 } }
                s.simEnd()
            } }
            let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("replays")
            for f in ["device-20261220-01-overlap", "device-20261221-08-overlap"] {
                let cases = ReplayCase.parse(try String(contentsOf: dir.appendingPathComponent(f + ".txt"), encoding: .utf8))
                guard let rc = cases.first else { XCTFail("\(f) 장면 없음"); continue }
                for seed in 1...2 {
                    Rng.seed(UInt64(seed) &* 7919)
                    let s = PlaySession()
                    guard s.simBeginReplay(rc) else { XCTFail("팸 몸을 만들지 못함"); return }
                    try await host(s.root)
                    try await Task.sleep(nanoseconds: 300_000_000)
                    for k in 0..<(25 * 60) { s.simStep(dt); if k % 20 == 0 { try await Task.sleep(nanoseconds: 1_000_000) } }
                    let c = s.watch.counts[.overlap] ?? 0
                    dev[on]! += c
                    print("SIMSPOT 돌기 \(on ? "뒤" : "전") \(f) 씨앗 \(seed): " + AnomalyWatch.Kind.allCases.map { "\($0.key)=\(s.watch.counts[$0] ?? 0)" }.joined(separator: " ") + (s.simLog ?? []).filter { $0.contains("팸끼리 겹침 최대") }.prefix(3).map { " | " + $0 }.joined())
                    s.simEnd()
                }
            }
        }
        print(String(format: "SIMSPOT == 돌기 (%ld번): 겹친 시간 %.1f → %.1f초 · 나선 팸 %ld → %ld · 기기 장면 겹침 %ld → %ld", n[true]!, sec[false]!, sec[true]!, went[false]!, went[true]!, dev[false]!, dev[true]!))
        print(String(format: "SIMSPOT == 돌기 곁 영향: 서 있은 시간 %.0f → %.0f초 · 돈 각도 %.0f → %.0f바퀴 · 30cm 벗어나기까지 평균 %.1f → %.1f초", still[false]!, still[true]!, spun[false]! / (2 * .pi), spun[true]! / (2 * .pi), first[false]! / Float(max(1, n[false]!)), first[true]! / Float(max(1, n[true]!))))
        XCTAssertLessThan(still[true]!, 1.15 * still[false]! + 5, "더 오래 서 있음")
        XCTAssertLessThan(spun[true]!, 1.15 * spun[false]! + 6.3, "더 많이 돎")
        XCTAssertGreaterThan(sec[false]!, 1, "고치기 전 겹침이 재현되지 않음")
        XCTAssertLessThan(sec[true]!, 0.5 * sec[false]!, "덜 겹치지 않음")
        XCTAssertLessThanOrEqual(dev[true]!, dev[false]!, "기기 장면에서 겹침이 늘어남")
    }

    /// 0.14.98 걸음이 쓰는 몸 크기(PetBody)가 모델을 잰 값과 맞는지: 코끝·엉덩이 끝은 모델보다 1cm 넘게 짧지 않고, 폭은 몸통 살을 덮음. 종 모양을 바꾸면 여기서 바로 보임
    func testBodySize() throws {
        for b in Breeds.all {
            guard let D = DogData.of(b) else { XCTFail("\(b.id) 모델 없음"); continue }
            for age: Float in [60, 800] {
                var body = PetBody(cat: b.kind == .cat, g: 1)
                body.k = D.babyShape(age: age)
                let m = D.standSize(age: age)
                print(String(format: "SIMSPOT 몸 크기 %@ %.0f일: 코끝 모델 %.1f 걸음 %.1f · 반폭 %.1f %.1f · 엉덩이 %.1f %.1f cm · 배수 %.3f %.3f %.3f", b.id, age, m.x * 100, body.nose * 100, m.y * 100, body.halfW * 100, m.w * 100, body.rear * 100, body.k.nose, body.k.halfW, body.k.rear))
                XCTAssertGreaterThan(body.nose, m.x - 0.01, "\(b.id) 코끝")
                XCTAssertGreaterThan(body.halfW, m.y, "\(b.id) 폭")
                XCTAssertGreaterThan(body.rear, m.w - 0.01, "\(b.id) 엉덩이")
            }
        }
    }

    /// 0.14.95 팸을 들어 물건에 반쯤 걸치게 내려놓기 — 여섯 종 × 새끼·다 큼 × 계단·바구니·캣타워 × 네 쪽, 끔/켬. 물건 안에 넣는 것(화장실·캣휠)은 그 자리 그대로여야 함
    func testPutDownPet() async throws {
        let was = Dog.dropClearOn
        defer { Dog.dropClearOn = was; Rng.unseed() }
        let now = Date().timeIntervalSince1970, dt: Float = 1.0 / 60
        var total: [Bool: Float] = [false: 0, true: 0], worst: [Bool: Float] = [false: 0, true: 0], late: [Bool: Int] = [false: 0, true: 0], n = 0, hit = 0
        var hop: Float = 0, far: Float = 0        // 켰을 때 내려앉는 동안 한 화면(1/60초)에 가장 많이 옆으로 간 거리 · 놓은 자리에서 가장 멀리 앉은 거리
        for on in [false, true] {
            Dog.dropClearOn = on
            for age in [40.0, 700.0] { for item in ["steps", "toybox", "cattower", "litterbox", "catwheel"] {
                let inside = item == "litterbox" || item == "catwheel"
                Rng.seed(91)
                let s = PlaySession()
                guard s.simBegin(Self.family(now: now, ages: [age]), t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
                try await host(s.root)
                try await Task.sleep(nanoseconds: 200_000_000)
                var ps: [Prop] = []
                for i in s.dogs.indices { ps.append(s.simAdd(item, at: SIMD3<Float>((Float(i) - 2.5) * 1.6, 0, -2.4), yaw: 0)) }
                var sec: Float = 0, deep: Float = 0, stayed = 0, slow = 0
                for side in 0..<(inside ? 1 : 4) {
                    var at: [SIMD2<Float>] = []
                    for (i, d) in s.dogs.enumerated() {
                        let pl = ps[i].placed!, h = pl.spec.blocks.reduce(SIMD2<Float>(0, 0)) { simd_max($0, simd_abs($1.c) + $1.h) }
                        // 몸 가운데가 물건 가장자리 4cm 밖, 물건을 옆이나 뒤로 두고 놓음
                        let dir = [SIMD2<Float>(0, 1), SIMD2<Float>(1, 0), SIMD2<Float>(0, -1), SIMD2<Float>(-1, 0)][side]
                        let q = inside ? pl.o : pl.o + dir * (h + 0.04)
                        at.append(q)
                        d.simDrop(at: SIMD3<Float>(q.x, 0.30, q.y))
                    }
                    var over = [Float](repeating: 0, count: 6)
                    var prev = at, down = [Bool](repeating: false, count: 6)
                    var trail = [[String]](repeating: [], count: 6)
                    for k in 0..<180 {
                        s.simStep(dt)
                        for (i, d) in s.dogs.enumerated() where !inside {
                            if on, k % 3 == 0 { trail[i].append(String(format: "%.2f초 %@ %ld 높이 %.0fcm 면 위 %@", Float(k) * dt, "\(d.act)", d.simStage, d.pos.y * 100, d.simPerched ? "예" : "아니오")) }
                            let c = SIMD2<Float>(d.pos.x, d.pos.z)
                            if on, !down[i] { hop = max(hop, simd_distance(c, prev[i])); prev[i] = c }
                            guard d.act != .fall else { continue }
                            if on, !down[i] { down[i] = true; far = max(far, simd_distance(c, at[i])) }
                            // 키는 모델을 잰 값으로 — 걸음 몸의 키(28cm × 크기)는 다리 짧은 닥스훈트(잰 키 21.9)엔 커서, 캣타워 첫 발판(밑면 36.5cm) 밑에 그냥 선 것을 17cm 걸침으로 셌음
                            var body = d.petBody
                            let tall = d.anim.D.standSize(age: Float(age)).z * d.size
                            if tall > 0.01 { body.k.height *= min(1, tall / body.height) }
                            let pen = Fit.overlap(body, Fit.Pose(at: SIMD2<Float>(d.pos.x, d.pos.z), yaw: d.yaw, footY: d.pos.y), [ps[i].placed!]).pen
                            if pen > 0.02 { over[i] += dt; deep = max(deep, pen) }
                            // 켰는데도 남은 겹침의 까닭 찾기 (캣타워 곁 0.9초)
                            if on, pen > 0.02, over[i] <= dt * 1.5 { for e in trail[i].suffix(14) { print("SIMSPOT     그 앞 \(e)") } }
                            if on, pen > 0.02, k % 6 == 0 {
                                let l = ps[i].placed!.local(c)
                                print(String(format: "SIMSPOT   남은 겹침 %.0f일 %@ 쪽%ld %@ %.2f초 깊이 %.0fcm · 일 %@ %ld · 높이 %.0fcm · 물건 기준 %.0f,%.0f · 놓은 데서 %.0fcm · 면 위 %@ · 동작 %@", age, item, side, s.fam.pet(d.pid)?.name ?? "", Float(k) * dt, pen * 100, "\(d.act)", d.simStage, d.pos.y * 100, l.x * 100, l.y * 100, simd_distance(c, at[i]) * 100, d.simPerched ? "예" : "아니오", d.anim.posture))
                            }
                        }
                        if inside, k == 45 { for (i, d) in s.dogs.enumerated() where simd_distance(SIMD2<Float>(d.pos.x, d.pos.z), at[i]) < 0.12 { stayed += 1 } }
                        if k % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                    }
                    sec += over.reduce(0, +); slow += over.filter { $0 > 1 }.count
                    if !inside { n += on ? 6 : 0; hit += on ? 0 : over.filter { $0 > 0 }.count }
                }
                total[on]! += sec; worst[on]! = max(worst[on]!, deep); late[on]! += slow
                let l = (s.simLog ?? []).filter { $0.contains("곁에 내려앉음") }
                print(String(format: "SIMSPOT 내려놓기 %@ %.0f일 %@: 겹친 시간 %.1f초 · 가장 깊이 %.0fcm · 1초 넘게 %ld · 비켜 앉음 %ld%@", on ? "뒤" : "전", age, item, sec, deep * 100, slow, l.count, inside ? " · 0.75초 뒤 안에 있음 \(stayed)/6" : "") + (l.first.map { " | " + $0 } ?? ""))
                if inside && on { XCTAssertEqual(l.count, 0, "\(item): 넣으려는데 비켜 앉음") }
                s.simEnd()
            } }
        }
        print(String(format: "SIMSPOT == 내려놓기 (%ld번): 겹친 시간 %.1f → %.1f초 · 가장 깊이 %.0f → %.0fcm · 1초 넘게 %ld → %ld · 고치기 전 겹친 것 %ld", n, total[false]!, total[true]!, worst[false]! * 100, worst[true]! * 100, late[false]!, late[true]!, hit))
        print(String(format: "SIMSPOT == 내려놓기 부드러움: 한 화면에 가장 많이 %.1fcm · 가장 멀리 %.0fcm 곁", hop * 100, far * 100))
        XCTAssertLessThan(hop, 0.03, "튀어 보임")
        XCTAssertLessThan(far, 0.45, "너무 멀리 비킴")
        // 비키면 안 되는 것: 침대에 걸치게 · 계단 곁 다른 팸 위에 · 계단이 붙은 소파 위에 · 가까이 빈자리가 없을 때
        let reach = Dog.dropReach
        defer { Dog.dropReach = reach }
        for kind in ["침대", "다른 팸 위", "소파 위", "빈자리 없음"] {
            Rng.seed(92)
            let s = PlaySession()
            guard s.simBegin(Self.family(now: now, ages: [700]), t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
            try await host(s.root)
            try await Task.sleep(nanoseconds: 200_000_000)
            Dog.dropReach = kind == "빈자리 없음" ? 0 : reach
            if kind == "소파 위" {
                let size = SIMD3<Float>(10, 0.43, 1.2), e = Entity()
                e.position = SIMD3<Float>(0, 0.215, -2.4)
                e.components.set(CollisionComponent(shapes: [.generateBox(size: size)], isStatic: true))
                e.components.set(PhysicsBodyComponent(mode: .static))
                s.room.root.addChild(e)
                s.room.setShelves([Perch(center: SIMD3<Float>(0, 0.43, -2.4), ax: SIMD3<Float>(1, 0, 0), az: SIMD3<Float>(0, 0, 1), half: SIMD2<Float>(5, 0.6))])
                for _ in 0..<30 { s.simStep(dt) }
            }
            var ok = 0, seen = 0, highs: [Float] = []
            for (i, d) in s.dogs.enumerated() {
                let o = SIMD3<Float>((Float(i) - 2.5) * 1.6, 0, kind == "소파 위" ? -1.55 : -2.4)
                let p = s.simAdd(kind == "침대" ? "bed" : "steps", at: o, yaw: 0), pl = p.placed!
                let h = pl.spec.blocks.reduce(SIMD2<Float>(0, 0)) { simd_max($0, simd_abs($1.c) + $1.h) }
                let q = kind == "소파 위" ? SIMD2<Float>(o.x, -2.2) : SIMD2<Float>(o.x + h.x + 0.04, o.z)
                if kind == "다른 팸 위" {
                    if i % 2 == 1 { continue }
                    let under = s.dogs[i + 1]
                    under.simPlace(SIMD3<Float>(q.x + 0.06, 0, q.y), yaw: 0, act: "", goal: nil); under.simUntil(60)
                }
                seen += 1
                d.simDrop(at: SIMD3<Float>(q.x, kind == "소파 위" ? 0.65 : 0.30, q.y))
            }
            for k in 0..<60 { s.simStep(dt); if k % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) } }
            if kind == "소파 위" { highs = s.dogs.map { $0.pos.y }; ok = highs.filter { $0 > 0.35 }.count } else { ok = seen }
            let l = (s.simLog ?? []).filter { $0.contains("곁에 내려앉음") }
            print("SIMSPOT 내려놓기 그대로 둠 \(kind): 비켜 앉음 \(l.count) · 본 팸 \(seen) · 뜻대로 \(ok)" + (l.first.map { " | " + $0 } ?? ""))
            XCTAssertEqual(l.count, 0, "\(kind): 비키면 안 되는데 비켜 앉음")
            XCTAssertEqual(ok, seen, "\(kind): 놓은 곳에 있지 않음")
            s.simEnd()
        }
        XCTAssertGreaterThan(hit, 10, "고치기 전 겹침이 재현되지 않음")
        XCTAssertLessThan(total[true]!, 0.2 * total[false]!, "덜 비킴")
    }

    /// 0.14.93 비켜서면 안 되는 때: 자는 팸 위로 계단을 들고 지나가기 · 간식·장난감·빗·밥그릇을 팸 위에 낮게 들고 있기 · 소파 위에서 자는 팸 밑에 물건 놓기
    func testNoStepAside() async throws {
        let was = Dog.stepAsideOn
        defer { Dog.stepAsideOn = was; Rng.unseed() }
        Dog.stepAsideOn = true
        let now = Date().timeIntervalSince1970, dt: Float = 1.0 / 60
        for (kind, item, pose) in [("지나가기", "steps", "sleep"), ("들고 있기", "treat", "stand"), ("들고 있기", "ball", "stand"), ("들고 있기", "brush", "stand"), ("들고 있기", "bowl_food", "stand"), ("들고 있기", "bowl_food", "sleep"), ("높은 자리", "steps", "perch")] {
            Rng.seed(78)
            let s = PlaySession()
            var f = Self.family(now: now, ages: [700])
            for i in f.pets.indices { f.pets[i].energy = 0.3 }
            guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
            try await host(s.root)
            try await Task.sleep(nanoseconds: 200_000_000)
            var ps: [Prop] = [], at: [SIMD3<Float>] = [], shelves: [Perch] = []
            for (i, d) in s.dogs.enumerated() {
                let a = SIMD3<Float>((Float(i) - 2.5) * 1.4, 0, -2.2)
                if pose == "perch" {
                    shelves.append(Perch(center: SIMD3<Float>(a.x, 0.43, a.z), ax: SIMD3<Float>(1, 0, 0), az: SIMD3<Float>(0, 0, 1), half: SIMD2<Float>(0.4, 0.4)))
                    s.room.setShelves(shelves)
                    // 부딪히는 판도 있어야 머묾 — 앱은 0.3초마다 몸 밑에 실제 면이 있는지 보고 없으면 떨어뜨려(0.13.44), 면만 두면 볼 팸이 남지 않았음
                    let slab = SIMD3<Float>(0.8, 0.03, 0.8), e = Entity()
                    e.position = SIMD3<Float>(a.x, 0.415, a.z)
                    e.components.set(CollisionComponent(shapes: [.generateBox(size: slab)], isStatic: true))
                    e.components.set(PhysicsBodyComponent(mode: .static))
                    s.room.root.addChild(e)
                    d.simOn(Perch(center: SIMD3<Float>(a.x, 0.43, a.z), ax: SIMD3<Float>(1, 0, 0), az: SIMD3<Float>(0, 0, 1), half: SIMD2<Float>(0.4, 0.4)), posture: "down", for: 60)
                } else {
                    d.simPlace(a, yaw: 0, act: "", goal: nil)
                    if pose == "sleep" { d.simForce(.sleep, phase: 1); d.simUntil(0) } else { d.simUntil(60) }
                }
                let p = Prop(item); s.simPut(p, at: SIMD3<Float>(a.x, 1.2, a.z)); ps.append(p); at.append(a)
            }
            for n in 0..<360 { s.simStep(dt); if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) } }
            // 높은 자리: 놓는 때 아직 면 위에 있는 팸만 셈 (첫 판에서 둘은 그 전에 스스로 내려와 바닥에 있었음 — 비키는 게 맞음)
            let stay = Set(s.dogs.filter { pose != "perch" || $0.simPerched }.compactMap { s.fam.pet($0.pid)?.name })
            for n in 0..<240 {
                for (p, a) in zip(ps, at) {
                    if kind == "지나가기" { s.simCarry(p, at: SIMD3<Float>(a.x - 0.8 + 0.4 * Float(n) / 60, 0.2, a.z)) }          // 0.4m/s
                    else if kind == "들고 있기" { s.simCarry(p, at: SIMD3<Float>(a.x, 0.25, a.z)) }
                    else if n == 0 { s.simSetDown(p, at: SIMD2<Float>(a.x, a.z)) }
                }
                s.simStep(dt)
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
            }
            let l = (s.simLog ?? []).filter { l in l.contains("물건 자리에서 비켜섬") && stay.contains(where: { l.hasPrefix($0 + " ") }) }
            let awake = pose == "sleep" ? s.dogs.filter { !$0.asleepNow }.count : 0
            print("SIMSPOT 안 비켜야 함 \(kind) \(item) \(pose): 비킴 \(l.count) · 깬 팸 \(awake) · 본 팸 \(stay.count)" + l.prefix(3).map { " | " + $0 }.joined())
            XCTAssertEqual(l.count, 0, "\(kind) \(item): 비키면 안 되는데 비킴")
            XCTAssertGreaterThan(stay.count, 0, "\(kind) \(item): 볼 팸이 없어 시험이 아님")
            s.simEnd()
        }
    }

    /// 0.14.89 사물을 상황에 맞게 (형선님 12/31): 같은 씨앗으로 끔/켬 — ① 계단이 붙은 소파를 여섯 종 × 나이 다섯 × 다가오는 쪽 셋에서 오르내림:
    /// 방식 비율, 오르내림 성공, 몸이 계단 속에 든 깊이·시간, 이상 동작 ② 살림이 다 있는 방에서 여섯 팸이 저절로 지냄: 쓰는 방식·이상 동작
    func testFreeUse() async throws {
        let was = Dog.freeUse
        defer { Dog.freeUse = was; Rng.unseed() }
        let now = Date().timeIntervalSince1970, dt: Float = 1.0 / 60, fz: Float = -1.82, top: Float = 0.43
        let env = ProcessInfo.processInfo.environment
        let seeds = Int(env["SIM_SEEDS"] ?? "") ?? 2, only = env["SIM_REPLAY"] ?? ""
        func line(_ d: [String: Int]) -> String { d.filter { $0.value > 0 }.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: " · ") }
        func sofa(_ s: PlaySession) -> Perch {
            let size = SIMD3<Float>(2.31, top, 1.37)
            let e = Entity()
            e.position = SIMD3<Float>(0, top / 2, fz - size.z / 2)
            e.components.set(CollisionComponent(shapes: [.generateBox(size: size)], isStatic: true))
            e.components.set(PhysicsBodyComponent(mode: .static))
            s.room.root.addChild(e)
            let pc = Perch(center: SIMD3<Float>(0, top, fz - size.z / 2), ax: SIMD3<Float>(1, 0, 0), az: SIMD3<Float>(0, 0, 1), half: SIMD2<Float>(size.x / 2, size.z / 2))
            s.room.setShelves([pc])
            return pc
        }
        struct Sum { var ways: [String: Int] = [:], odd: [String: Int] = [:], n = 0, up = 0, down = 0, deep: Float = 0, sec: Float = 0 }
        var sum: [Bool: Sum] = [false: Sum(), true: Sum()], life: [Bool: Sum] = [false: Sum(), true: Sum()]
        let ages: [(String, Double, Double)] = [("새끼", 70, 80), ("넉 달", 120, 130), ("어린 어른", 280, 280), ("다 큼", 900, 900), ("노년", 4000, 4400)]
        for on in [false, true] where only.isEmpty || only.contains("stairs") {
            Dog.freeUse = on
            let tag = on ? "뒤" : "전"
            for (label, dogAge, catAge) in ages {
                for b in Breeds.all {
                    var one = Sum()
                    for k in 1...(seeds * 3) {
                        Rng.seed(UInt64(k) &* 7919)
                        var f = Self.family(now: now, ages: [b.kind == .cat ? catAge : dogAge])
                        f.pets = f.pets.filter { $0.species == b.id }
                        f.active = f.pets[0].id
                        let s = PlaySession()
                        guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
                        try await host(s.root)
                        try await Task.sleep(nanoseconds: 200_000_000)
                        guard let d = s.dogs.first else { return }
                        let pc = sofa(s)
                        let st = s.simAdd("steps", at: SIMD3<Float>(0, 0, fz + 0.25), yaw: 0)
                        for _ in 0..<20 { s.simStep(dt) }
                        let from: SIMD2<Float> = [SIMD2<Float>(0.1, fz + 1.2), SIMD2<Float>(1.0, fz + 0.7), SIMD2<Float>(-1.0, fz + 0.7)][k % 3]
                        d.simPlace(SIMD3<Float>(from.x, 0, from.y), yaw: .pi, act: "", goal: nil)
                        d.simClimb(pc)
                        func run(_ sec: Int, _ stop: () -> Bool) async throws {
                            for n in 0..<(sec * 60) {
                                s.simStep(dt)
                                if let pl = st.placed {
                                    let p = Fit.overlap(d.petBody, Fit.Pose(at: SIMD2<Float>(d.pos.x, d.pos.z), yaw: d.yaw, footY: d.pos.y), [pl], step: 0.03).pen
                                    one.deep = max(one.deep, p); if p > 0.02 { one.sec += dt }
                                }
                                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                                if stop() { break }
                            }
                        }
                        one.n += 1
                        try await run(25) { d.simPerched && d.pos.y > top - 0.03 && d.simStage == 4 }
                        if d.simPerched && d.pos.y > top - 0.03 {
                            one.up += 1
                            d.simDown(SIMD2<Float>(from.x, fz + 1.2))
                            try await run(25) { !d.simPerched && d.pos.y < 0.03 && d.act != .perch }
                            if d.pos.y < 0.05 { one.down += 1 }
                        }
                        try await run(1) { false }
                        for (w, n) in d.useCount { one.ways[w, default: 0] += n }
                        for kd in AnomalyWatch.Kind.allCases { one.odd[kd.key, default: 0] += s.watch.counts[kd] ?? 0 }
                        s.simEnd()
                    }
                    print(String(format: "SIMSPOT 계단 %@ %@ %@: 오름 %ld/%ld 내림 %ld · 계단 속 %.1fcm %.1f초 · ", tag, label, b.name, one.up, one.n, one.down, one.deep * 100, one.sec) + line(one.ways) + " | " + line(one.odd))
                    sum[on]!.n += one.n; sum[on]!.up += one.up; sum[on]!.down += one.down; sum[on]!.deep = max(sum[on]!.deep, one.deep); sum[on]!.sec += one.sec
                    sum[on]!.ways.merge(one.ways, uniquingKeysWith: +); sum[on]!.odd.merge(one.odd, uniquingKeysWith: +)
                }
            }
        }
        // replay=lifeon: 켠 쪽만 돌리며 발·몸통이 묻힌 순간마다 어느 물건·어느 자리인지 적음 (전후 여덟 판에서 페르시안이 늘 5~8cm)
        for on in [false, true] where (only.isEmpty || only.contains("life")) && (on || !only.contains("lifeon")) {
            Dog.freeUse = on
            for k in 1...(seeds * 2) {
                Rng.seed(UInt64(k) &* 104729)
                var f = Self.family(now: now, ages: [k % 2 == 0 ? 150 : 700])
                for i in f.pets.indices { f.pets[i].fun = 0.3; f.pets[i].energy = i % 2 == 0 ? 0.9 : 0.5 }
                let s = PlaySession()
                guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
                try await host(s.root)
                try await Task.sleep(nanoseconds: 300_000_000)
                _ = sofa(s)
                // 처음 서는 줄(z -1.2)에 계단이 겹쳐 놓임: 가운데 선 페르시안·샴 뒷발이 계단 칸 속에서 시작했음 → 40cm 앞으로 비켜 세우고 놓음.
                // lifeon 의 앞 두 판은 전처럼 두어 그것이 까닭인지 견줌
                if !(only.contains("lifeon") && k <= 2) { for d in s.dogs { d.simPlace(d.pos + SIMD3<Float>(0, 0, 0.4), yaw: d.yaw, act: "", goal: nil) } }
                s.simAdd("steps", at: SIMD3<Float>(0, 0, fz + 0.25), yaw: 0)
                s.simAdd("cattower", at: SIMD3<Float>(2.2, 0, -1.6), yaw: 0.3)
                s.simAdd("tunnel", at: SIMD3<Float>(-2.2, 0, -0.6), yaw: 0.5)
                s.simAdd("house", at: SIMD3<Float>(2.3, 0, 0.6), yaw: -1.2)
                s.simAdd("scratcher", at: SIMD3<Float>(-1.2, 0, 0.8), yaw: 0.2)
                s.simAdd("catnip", at: SIMD3<Float>(1.0, 0.05, 1.2), yaw: 0)
                s.simAdd("toybox", at: SIMD3<Float>(-0.6, 0, 1.6), yaw: 0)
                for (i, id) in ["ball", "squeak", "rope"].enumerated() { s.simAdd(id, at: SIMD3<Float>(-0.7 + Float(i) * 0.1, 0.1, 1.6), yaw: 0) }
                var sinkAt: [String: Int] = [:], sinkN = 0
                for n in 0..<(240 * 60) {
                    s.simStep(dt)
                    if n % 20 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                    guard only.contains("lifeon"), n % 6 == 0, sinkN < 60 else { continue }
                    for d in s.dogs {
                        let w = d.watchSample(measure: false)
                        guard let deep = w.sink, deep > 0.03, n - (sinkAt[d.pid] ?? -999) >= 30 else { continue }
                        sinkAt[d.pid] = n; sinkN += 1
                        var l = String(format: "SIMSINK %ld %.1f초 %@ %@/%ld %@ %@ %@ %.1fcm 발%.2f 뜀%ld", k, Float(n) * dt, s.fam.pet(d.pid)?.species ?? "", w.act, w.phase, w.clip, w.posture, w.sinkPart, deep * 100, d.pos.y, w.airborne ? 1 : 0)
                        for (i, q) in d.pawNow.enumerated() {
                            for p in s.props where p.kind == .fixed && p.heldBy == nil {
                                guard let tp = p.top(at: q), tp > 0.004 else { continue }
                                let lc = p.entity.convert(position: q, from: nil)
                                l += String(format: " | 발%ld %@ 윗면%.1f 발높이%.1f 자리(%.2f %.2f)", i, p.base, tp * 100, (q.y - p.pos.y) * 100, lc.x, lc.z)
                            }
                        }
                        print(l)
                    }
                }
                var one = Sum()
                for d in s.dogs { for (w, n) in d.useCount { one.ways[w, default: 0] += n } }
                for kd in AnomalyWatch.Kind.allCases { one.odd[kd.key, default: 0] += s.watch.counts[kd] ?? 0 }
                print("SIMSPOT 생활 \(on ? "뒤" : "전") 씨앗 \(k): " + line(one.ways) + " | " + line(one.odd))
                for l in s.watch.summary() { print("SIMSPOT    이상 \(on ? "뒤" : "전") \(k): \(l)") }          // 셈만 보면 까닭을 못 가림
                for l in s.watch.openLines.prefix(20) { print("SIMSPOT    이상 \(on ? "뒤" : "전") \(k): \(l)") }
                for l in (s.simLog ?? []).filter({ $0.contains("디딘 면 속") || $0.contains("저절로") || $0.contains("되풀이") }).prefix(20) { print("SIMSPOT    줄 \(on ? "뒤" : "전") \(k): \(l)") }
                life[on]!.ways.merge(one.ways, uniquingKeysWith: +); life[on]!.odd.merge(one.odd, uniquingKeysWith: +)
                s.simEnd()
            }
        }
        for on in [false, true] {
            let a = sum[on]!, l = life[on]!
            print(String(format: "SIMSPOT == 계단 %@: 오름 %ld/%ld 내림 %ld · 계단 속 가장 깊이 %.1fcm, 2cm 넘게 %.1f초 · ", on ? "뒤" : "전", a.up, a.n, a.down, a.deep * 100, a.sec) + line(a.ways) + " | " + line(a.odd))
            print("SIMSPOT == 생활 \(on ? "뒤" : "전"): " + line(l.ways) + " | " + line(l.odd))
        }
        if only.isEmpty || only.contains("stairs") {
            let a = sum[false]!, b = sum[true]!
            for w in ["step", "top", "low", "leap"] { XCTAssertGreaterThan(b.ways["계단 오르기." + w] ?? 0, 0, "계단 \(w) 를 한 번도 안 씀") }
            XCTAssertGreaterThanOrEqual(b.up + 3, a.up, "오르는 데 실패가 늘었음")
            XCTAssertLessThanOrEqual(b.sec, a.sec + 1, "몸이 계단 속에 드는 시간이 늘었음")
        }
    }

    /// 0.14.86 소파에 붙인 계단 (443 기록): ① 소파 면이 계단 윗칸을 덮은 때(기록처럼 윗칸 가운데 4cm 앞부터)와 꼭 붙인 때, 오르고 내릴 때 몸통이
    /// 소파 면 속에 드는지 ② 계단 머리에 누운 팸을 지나가는지 ③ 캣타워에서 돌아서는 사이 내려앉은 팸 위로 뛰는지 — 같은 씨앗으로 끔/켬
    func testSofaStairs() async throws {
        let w0 = Dog.stairSkipOn, w1 = Dog.perchWayOn, w2 = Dog.freeUse
        defer { Dog.stairSkipOn = w0; Dog.perchWayOn = w1; Dog.freeUse = w2; Rng.unseed() }
        Dog.freeUse = false          // 0.14.89 계단을 고르는 방식이 섞이면 이 두 스위치의 앞뒤가 안 가려짐 (고르기는 testFreeUse 가 봄)
        let now = Date().timeIntervalSince1970, dt: Float = 1.0 / 60, fz: Float = -1.82, top: Float = 0.43
        let diag = ProcessInfo.processInfo.environment["SIM_REPLAY"] == "diag"          // 까닭 볼 때: 로그와 같은 두 몸만, 지나는 자리를 다 적음
        let seeds = diag ? 1 : Int(ProcessInfo.processInfo.environment["SIM_SEEDS"] ?? "") ?? 2
        func odd(_ s: PlaySession) -> String { AnomalyWatch.Kind.allCases.compactMap { (k: AnomalyWatch.Kind) -> String? in (s.watch.counts[k] ?? 0) > 0 ? "\(k.key)=\(s.watch.counts[k] ?? 0)" : nil }.joined(separator: " ") }
        func room(_ ids: [String], _ age: Double) async throws -> PlaySession? {
            var f = Self.family(now: now, ages: [age])
            f.pets = f.pets.filter { ids.contains($0.species) }
            f.active = f.pets[0].id
            let s = PlaySession()
            guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return nil }
            try await host(s.root)
            try await Task.sleep(nanoseconds: 300_000_000)
            // 시험 창의 RealityView 가 뿌리를 세계에서 20cm 앞에 둠 — 물건 자리(세계로 셈)와 팸 자리(뿌리 안)가 어긋나 계단이 소파에서 떨어져 보였음
            let off = s.root.position(relativeTo: nil)
            if simd_length(off) > 0.001 { s.root.setPosition(.zero, relativeTo: nil) }
            print(String(format: "SIMSPOT   뿌리 어긋남 %.0f,%.0f,%.0fcm → %.0f", off.x * 100, off.y * 100, off.z * 100, simd_length(s.root.position(relativeTo: nil)) * 100))
            return s
        }
        var pin: () -> Void = {}
        func sofa(_ s: PlaySession, edge: Float) -> Perch {
            let size = SIMD3<Float>(2.31, top, 1.37)
            let e = Entity()
            e.position = SIMD3<Float>(0, top / 2, fz - size.z / 2)
            e.components.set(CollisionComponent(shapes: [.generateBox(size: size)], isStatic: true))
            e.components.set(PhysicsBodyComponent(mode: .static))
            s.room.root.addChild(e)
            let pc = Perch(center: SIMD3<Float>(0, top, fz - size.z / 2), ax: SIMD3<Float>(1, 0, 0), az: SIMD3<Float>(0, 0, 1), half: SIMD2<Float>(size.x / 2, size.z / 2))
            s.room.setShelves([pc])
            // edge: 소파 면 끝이 윗칸 가운데보다 앞으로 나온 만큼 (꼭 붙이면 -0.125)
            // 물리가 밀어내지 않게 그 자리에 붙들어 둠
            let at = SIMD3<Float>(0, 0, fz + 0.125 - edge), st = s.simAdd("steps", at: at, yaw: 0)
            pin = { st.entity.position = at }
            return pc
        }
        func dog(_ s: PlaySession, _ sp: String) -> Dog? { s.dogs.first { s.fam.pet($0.pid)?.species == sp } }
        func run(_ s: PlaySession, _ sec: Float, _ each: () -> Void, until stop: () -> Bool) async throws {
            for n in 0..<Int(sec * 60) {
                pin(); s.simStep(dt); each()
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                if stop() { break }
            }
        }
        var sinks: [String: Int] = [:], ups: [String: Int] = [:], downs: [String: Int] = [:], pass: [Bool: Float] = [:], tower: [Bool: Float] = [:]
        for on in [false, true] {
            Dog.stairSkipOn = on; Dog.perchWayOn = on
            let tag = on ? "뒤" : "전"
            for (place, edge) in [("덮임", Float(0.04)), ("붙임", Float(-0.125))] {
                for (sp, age) in diag ? [("maltese", 620.0), ("dachshund", 181)] : [("maltese", 620.0), ("dachshund", 181), ("maltese", 120), ("bengal", 100)] {
                    for k in 1...seeds {
                        Rng.seed(UInt64(k) &* 7919)
                        guard let s = try await room([sp], age), let d = s.dogs.first else { return }
                        let pc = sofa(s, edge: edge)
                        for _ in 0..<20 { s.simStep(dt) }
                        d.simPlace(SIMD3<Float>(0.15, 0, fz + 1.1), yaw: .pi, act: "", goal: nil)
                        d.simClimb(pc)
                        var peak: Float = 0, trail: [String] = [], was = ""
                        let see = {
                            peak = max(peak, d.pos.y)
                            let w = "\(d.act) \(d.simStage) \(Int((d.pos.y * 20).rounded()) * 5)"
                            if w != was { was = w; trail.append(String(format: "%@ (%.0f,%.0f)/%.0f 몸통%.0f", w, d.pos.x * 100, (d.pos.z - fz) * 100, d.pos.y * 100, d.simTrunkY * 100)) }
                        }
                        pin()
                        if k == 1 { print("SIMSPOT   " + d.simStairs(pc)) }
                        try await run(s, 25, see, until: { d.simPerched && d.pos.y > top - 0.03 && d.simStage == 4 })
                        let up = d.simPerched && d.pos.y > top - 0.03
                        let a = s.watch.counts[.sink] ?? 0
                        var down = false
                        if up {
                            d.simDown(SIMD2<Float>(0, fz + 0.9))
                            try await run(s, 25, see, until: { !d.simPerched && d.pos.y < 0.03 && d.act != .perch })
                            down = d.pos.y < 0.05
                        }
                        try await run(s, 2, {}, until: { false })
                        let b = (s.watch.counts[.sink] ?? 0) - a, key = tag + place
                        sinks[key, default: 0] += a + b; ups[key, default: 0] += up ? 1 : 0; downs[key, default: 0] += down ? 1 : 0
                        print("SIMSPOT 계단 \(tag) \(place) \(sp) \(Int(age))일 씨앗 \(k): 오름 \(up ? "됨" : "안 됨") (가장 높이 \(Int(peak * 100))cm) 묻힘 \(a) · 내림 \(down ? "됨" : "안 됨") 묻힘 \(b) · \(odd(s))")
                        if diag { print("SIMSPOT   길 " + trail.joined(separator: " → ")) }
                        if k == 1 { for l in (s.simLog ?? []) where l.contains("디딘 면 속") || l.contains("묻힘") { print("SIMSPOT   " + l) } }
                        s.simEnd()
                    }
                }
            }
            // ② 소파 위 계단 머리에 누운 말티즈, 닥스훈트가 오르고 내려옴
            for k in 1...(seeds * 2) {
                Rng.seed(UInt64(k) &* 7919)
                guard let s = try await room(["maltese", "dachshund"], 181), let still = dog(s, "maltese"), let d = dog(s, "dachshund") else { return }
                let pc = sofa(s, edge: 0.04)
                for _ in 0..<20 { s.simStep(dt) }
                still.simOn(pc, at: SIMD3<Float>(0.06, top, fz - 0.27), yaw: 1.2, posture: "curl")
                d.simPlace(SIMD3<Float>(-0.1, 0, fz + 1.1), yaw: .pi, act: "", goal: nil)
                d.simClimb(pc)
                var worst: Float = 0, sec: Float = 0
                let see = { if still.simPerched, abs(d.pos.y - still.pos.y) < 0.2 { let g = -d.gap(to: still); worst = max(worst, g); if g > 0.02 { sec += dt } } }
                try await run(s, 25, see, until: { d.simPerched && d.pos.y > top - 0.03 && d.simStage == 4 })
                let up = d.simPerched && d.pos.y > top - 0.03
                if up { d.simDown(SIMD2<Float>(0, fz + 0.9)); try await run(s, 25, see, until: { !d.simPerched && d.pos.y < 0.03 && d.act != .perch }) }
                pass[on, default: 0] += sec
                print(String(format: "SIMSPOT 소파 위 %@ 씨앗 %ld: 오름 %@ · 겹침 %.1fcm %.1f초 · 끝 자리 %.0f,%.0f/%.0f · ", tag, k, up ? "됨" : "안 됨", worst * 100, sec, d.pos.x * 100, d.pos.z * 100, d.pos.y * 100) + odd(s))
                s.simEnd()
            }
            // ③ 캣타워: 페르시안이 위 발판에서 아래 발판으로 뛰려고 도는 사이 벵갈이 거기 내려앉음
            for k in 1...seeds {
                Rng.seed(UInt64(k) &* 7919)
                guard let s = try await room(["persian_chinchilla", "bengal"], 280), let a = dog(s, "persian_chinchilla"), let b = dog(s, "bengal") else { return }
                pin = {}
                s.simAdd("cattower", at: SIMD3<Float>(0, 0, -1.8), yaw: 0)
                for _ in 0..<20 { s.simStep(dt) }
                let decks = s.propPerches.filter { $0.stair == 0 }.sorted { $0.center.y < $1.center.y }
                var went = false, worst: Float = 0, sec: Float = 0, pair = ""
                b.simPlace(SIMD3<Float>(1.5, 0, -0.5), yaw: 0, act: "", goal: nil)
                find: for (i, hi) in decks.enumerated().reversed() {
                    for lo in decks.prefix(i).reversed() where hi.center.y - lo.center.y > 0.2 {
                        a.simOn(hi, yaw: atan2(hi.center.x - lo.center.x, hi.center.z - lo.center.z))       // 등지고
                        for _ in 0..<30 { s.simStep(dt) }
                        if a.simHop(lo) { went = true; pair = String(format: "%.0f→%.0f", hi.center.y * 100, lo.center.y * 100); b.simOn(lo, yaw: 0.4); break find }
                    }
                }
                try await run(s, 6, { let g = -a.gap(to: b); if abs(a.pos.y - b.pos.y) < 0.15 { worst = max(worst, g); if g > 0.02 { sec += dt } } }, until: { false })
                tower[on, default: 0] += sec
                print(String(format: "SIMSPOT 캣타워 %@ 씨앗 %ld: %@ %@ · 겹침 %.1fcm %.1f초 · ", tag, k, went ? "뜀" : "못 뜀", pair, worst * 100, sec) + odd(s))
                s.simEnd()
            }
        }
        print("SIMSPOT 계단 견줌: 묻힘 \(sinks) · 오름 \(ups) · 내림 \(downs)")
        print(String(format: "SIMSPOT 소파 위 겹친 시간 %.1f → %.1f초 · 캣타워 %.1f → %.1f초", pass[false] ?? 0, pass[true] ?? 0, tower[false] ?? 0, tower[true] ?? 0))
        XCTAssertGreaterThan(sinks["전덮임"] ?? 0, 0, "고치기 전 묻힘이 재현되지 않음")
        XCTAssertLessThan(sinks["뒤덮임"] ?? 99, max(1, (sinks["전덮임"] ?? 0) / 5), "아직 묻힘")
        XCTAssertLessThanOrEqual(sinks["뒤붙임"] ?? 99, sinks["전붙임"] ?? 0, "꼭 붙인 계단이 나빠짐")
        for p in ["덮임", "붙임"] {
            XCTAssertGreaterThanOrEqual(ups["뒤" + p] ?? 0, ups["전" + p] ?? 0, "덜 오름")
            XCTAssertGreaterThanOrEqual(downs["뒤" + p] ?? 0, downs["전" + p] ?? 0, "덜 내려옴")
        }
        XCTAssertLessThanOrEqual(pass[true] ?? 9, (pass[false] ?? 0) + 0.1, "소파 위에서 더 겹침")
        XCTAssertLessThanOrEqual(tower[true] ?? 9, tower[false] ?? 0, "캣타워에서 더 겹침")
    }

    /// 0.14.86 가만히 선 내 발치에 걸친 팸이 한 번에 비켜서는지 (443 기록 깨몽: 1초마다 일어섰다 엎드리기를 56초). 같은 씨앗으로 끔/켬
    func testYieldUser() async throws {
        let y0 = Dog.yieldFarOn
        defer { Dog.yieldFarOn = y0; Rng.unseed() }
        let now = Date().timeIntervalSince1970, dt: Float = 1.0 / 60
        var tries: [Bool: Int] = [:], stay: [Bool: Float] = [:], loops: [Bool: Int] = [:], most: [Bool: Int] = [:]
        for on in [false, true] {
            Dog.yieldFarOn = on
            for (bi, b) in Breeds.all.enumerated() {
                for (di, dist) in [Float(0.18), 0.22, 0.26].enumerated() {
                    Rng.seed(UInt64(bi * 10 + di + 1) &* 7919)
                    var f = Self.family(now: now, ages: [620])
                    f.pets = f.pets.filter { $0.species == b.id }
                    f.active = f.pets[0].id
                    let s = PlaySession()
                    guard s.simBegin(f, t0: 1000), let d = s.dogs.first else { XCTFail("팸 몸을 만들지 못함"); return }
                    try await host(s.root)
                    try await Task.sleep(nanoseconds: 200_000_000)
                    for _ in 0..<10 { s.simStep(dt) }
                    let me = SIMD2<Float>(0, -1.5), a = Float(di) * 2.1 + Float(bi)
                    let u = me + SIMD2<Float>(sin(a), cos(a)) * dist
                    d.simPlace(SIMD3<Float>(me.x, 0, me.y), yaw: 0.4, act: "", goal: nil)
                    var n = 0, was = false, near: Float = 0
                    for k in 0..<(25 * 60) {
                        s.simStand(at: u, facing: SIMD2<Float>(0, 1))
                        s.simStep(dt)
                        if k % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                        let w = d.act == .wander
                        if w && !was { n += 1 }
                        was = w
                        if simd_distance(SIMD2<Float>(d.pos.x, d.pos.z), u) < dist + 0.03 { near += dt }
                    }
                    let lp = s.watch.counts[.loop] ?? 0
                    tries[on, default: 0] += n; stay[on, default: 0] += near; loops[on, default: 0] += lp; most[on] = max(most[on] ?? 0, n)
                    print(String(format: "SIMSPOT 발치 %@ %@ %.0fcm: 일어나 걸음 %ld번 · 발치에 %.1f초 · 되풀이 %ld", on ? "뒤" : "전", b.name, dist * 100, n, near, lp))
                    s.simEnd()
                }
            }
        }
        print(String(format: "SIMSPOT 발치 견줌: 걸음 %ld → %ld번 (가장 많은 판 %ld → %ld) · 발치 %.0f → %.0f초 · 되풀이 %ld → %ld", tries[false] ?? 0, tries[true] ?? 0, most[false] ?? 0, most[true] ?? 0, stay[false] ?? 0, stay[true] ?? 0, loops[false] ?? 0, loops[true] ?? 0))
        XCTAssertGreaterThan(loops[false] ?? 0, 0, "고치기 전 되풀이가 재현되지 않음")
        XCTAssertEqual(loops[true] ?? 9, 0, "아직 되풀이")
        // 발치에 있던 시간엔 인사하러 다시 온 때도 들어가 절반까지는 안 줆 (첫 판 237 → 205초) — 늘지 않는지만 봄
        XCTAssertLessThanOrEqual(stay[true] ?? 999, stay[false] ?? 0, "발치에서 덜 비킴")
        XCTAssertLessThan(tries[true] ?? 999, (tries[false] ?? 0) / 2, "아직 자꾸 일어섰다 앉음")
    }

    /// 443 기록의 되풀이·바구니 앞 겹침 장면을 씨앗마다 돌려 다시 생기는지와 그때 까닭만 적음 (판정 없음)
    func testLog1231() async throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("scenes")
        let seeds = Int(ProcessInfo.processInfo.environment["SIM_SEEDS"] ?? "") ?? 4
        Dog.simWhy = true
        defer { Dog.simWhy = false; Rng.unseed() }
        let y0 = Dog.yieldFarOn, y1 = Dog.boxShiftOn
        defer { Dog.yieldFarOn = y0; Dog.boxShiftOn = y1 }
        var loops: [Bool: Int] = [:], box: [Bool: Int] = [:]
        let pick = ProcessInfo.processInfo.environment["SIM_REPLAY"] ?? ""
        for (name, on) in [("01-loop", false), ("01-loop", true), ("02-overlap", false), ("02-overlap", true), ("03-loop", true), ("04-loop", true)] where pick.isEmpty || name.hasPrefix(pick) {
            Dog.yieldFarOn = on; Dog.boxShiftOn = on
            guard let rc = ReplayCase.parse(try String(contentsOf: dir.appendingPathComponent("device-20261231-\(name).txt"), encoding: .utf8)).first else { XCTFail("장면 없음 \(name)"); continue }
            for k in 1...seeds {
                Rng.seed(UInt64(k) &* 7919)
                let s = PlaySession()
                guard s.simBeginReplay(rc) else { XCTFail("팸 몸을 만들지 못함"); return }
                try await host(s.root)
                try await Task.sleep(nanoseconds: 300_000_000)
                var was: [String: String] = [:], trail: [String] = []
                let focus = Set(rc.pets.filter { $0.focus }.map { $0.name })
                for n in 0..<(90 * 60) {
                    s.simStep(1.0 / 60)
                    if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                    for d in s.dogs {
                        guard let nm = s.fam.pet(d.pid)?.name, focus.contains(nm) else { continue }
                        let now = "\(d.act) \(d.simStage) \(d.anim.posture)"
                        if was[nm] != now { was[nm] = now; trail.append(String(format: "%.1f초 %@ %@ (%.0f,%.0f)", Double(n) / 60, nm, now, d.pos.x * 100, d.pos.z * 100)) }
                    }
                }
                let c = AnomalyWatch.Kind.allCases.compactMap { (k: AnomalyWatch.Kind) -> String? in (s.watch.counts[k] ?? 0) > 0 ? "\(k.key)=\(s.watch.counts[k] ?? 0)" : nil }.joined(separator: " ")
                if name == "02-overlap" { box[on, default: 0] += (s.watch.counts[.object] ?? 0) + (s.watch.counts[.overlap] ?? 0) }
                if name == "01-loop" { loops[on, default: 0] += s.watch.counts[.loop] ?? 0 }
                print("SIMSPOT 443 \(name) \(on ? "뒤" : "전") 씨앗 \(k): \(c)")
                if (s.watch.counts[name.hasSuffix("loop") ? .loop : .overlap] ?? 0) > 0 {
                    for l in trail.prefix(70) { print("SIMSPOT   " + l) }
                    for l in (s.simLog ?? []).prefix(60) { print("SIMSPOT   기록 " + l.prefix(220)) }
                }
                s.simEnd()
            }
        }
        print("SIMSPOT 443 바구니 묻힘+겹침: \(box[false] ?? 0) → \(box[true] ?? 0)번 · 되풀이 \(loops[false] ?? 0) → \(loops[true] ?? 0)번")
    }

    /// 0.14.88 아무도 안 건드린 장난감은 그대로 있는지 (형선님 12/31 4번). 팸은 멀리 치워 멈춰 두고, 장난감만 물리에 맡겨 본 뒤 고치기 전·뒤를 견줌.
    /// · 기록: 기기 기록 세 자리 그대로 (물건·장난감·길찾기 칸)
    /// · 면: 2.5초마다 새로 오는 울퉁불퉁한 스캔 그물 (바닥 러그 3cm · 소파 42cm, 3° 기욺, ±4mm) 위와 맨바닥·쿠션·쿠션 가장자리에 모든 장난감 종류,
    ///   나란히 붙여 놓은 것, 벽에 기대 세운 것, 낚싯대. 도중에 바닥 높이 고침과 집 고정점 고침
    /// 뒤에서는 이어서: 받치던 것을 치우면 떨어지는지 · 던지면 굴러가는지 · 팸이 건드리면 밀리는지 · 소파가 없어지면 떨어지는지
    func testToyStill() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("scenes/toys-20261231.txt")
        let rcs = ReplayCase.parse(try String(contentsOf: url, encoding: .utf8))
        XCTAssertEqual(rcs.count, 3)
        let was = Prop.stillOn
        defer { Prop.stillOn = was; Rng.unseed() }
        let toys = ["ball", "ball_mini", "squeak_ball", "squeak", "rope", "rope_ring", "frisbee", "chewbone", "antler", "blanky", "treatball", "catnip"]
        var moved: [Bool: Int] = [:], seen: [Bool: Int] = [:]
        func bumpy(_ c: SIMD3<Float>, _ w: Float) async -> ShapeResource? {
            let n = 14
            var v: [SIMD3<Float>] = [], f: [UInt16] = []
            for j in 0...n { for i in 0...n {
                let x = (Float(i) / Float(n) - 0.5) * w, z = (Float(j) / Float(n) - 0.5) * w
                v.append(SIMD3<Float>(c.x + x, c.y + x * 0.052 + Float.random(in: -0.004...0.004), c.z + z))
            } }
            for j in 0..<n { for i in 0..<n {
                let a = UInt16(j * (n + 1) + i), b = a + 1, d = a + UInt16(n + 1), e = d + 1
                f += [a, d, b, b, d, e]
            } }
            return try? await ShapeResource.generateStaticMesh(positions: v, faceIndices: f)
        }
        // SIM_REPLAY=after 면 고친 뒤의 '면' 장면만 네 번 (받침 치우기·던지기만 빨리 볼 때)
        let quick = ProcessInfo.processInfo.environment["SIM_REPLAY"] == "after"
        for on in quick ? [true] : [false, true] {
            Prop.stillOn = on
            let order: [Int] = quick ? [3, 3, 3, 3] : [0, 1, 2, 3]
            for rep in order.indices {
                let sc = order[rep]
                let stall = quick && rep % 2 == 1      // 물리는 멈추고 앱만 가는 때를 일부러 만듦 (0.14.94)
                Rng.seed(UInt64(sc + 1) &* 7919)
                let s = PlaySession()
                let label = (on ? "뒤" : "전") + (sc < 3 ? " 기록\(sc + 1)" : " 면")
                guard sc < 3 ? s.simBeginReplay(rcs[sc]) : s.simBegin(Self.family(now: Date().timeIntervalSince1970), t0: 1000) else { XCTFail("시작 못 함"); return }
                try await host(s.root)
                s.simPetsAway()
                let rug = Entity(), sofa = Entity(), wall = Entity()
                let rc = SIMD3<Float>(-1.6, 0.03, -1.2), sf = SIMD3<Float>(1.6, 0.42, -1.2)
                var cushion: Prop?, onCushion: Prop?
                if sc == 3 {
                    for (e, c) in [(rug, rc), (sofa, sf)] {
                        if let sh = await bumpy(c, 1.4) { e.components.set(CollisionComponent(shapes: [sh], isStatic: true)); e.components.set(PhysicsBodyComponent(mode: .static)) } else { XCTFail("그물") }
                        s.root.addChild(e)
                    }
                    wall.components.set(CollisionComponent(shapes: [.generateBox(size: SIMD3<Float>(1.6, 1, 0.1))], isStatic: true))
                    wall.components.set(PhysicsBodyComponent(mode: .static))
                    wall.position = SIMD3<Float>(0, 0.5, -2.3)
                    s.root.addChild(wall)
                    // 켤 때처럼 3cm 위에서 놓음
                    for (k, t) in toys.enumerated() {
                        let gx = Float(k % 4) * 0.3 - 0.45, gz = Float(k / 4) * 0.35 - 0.35
                        s.simAdd(t, at: rc + SIMD3<Float>(gx, 0.09, gz), yaw: Float(k))
                        s.simAdd(t, at: sf + SIMD3<Float>(gx, 0.09, gz), yaw: Float(k) * 2)
                        s.simAdd(t, at: SIMD3<Float>(gx, 0.06, -0.7 + gz), yaw: Float(k) * 3)
                    }
                    for k in 0..<4 { s.simAdd(toys[3 + k], at: SIMD3<Float>(0.55 + Float(k) * 0.03, 0.07 + Float(k) * 0.03, -0.2), yaw: 0.4) }      // 겹쳐 쌓임
                    let c = s.simAdd("cushion", at: SIMD3<Float>(-0.3, 0, 0.6), yaw: 0.2); cushion = c
                    onCushion = s.simAdd("antler", at: SIMD3<Float>(-0.3, 0.07, 0.6), yaw: 1)
                    for (k, t) in ["squeak", "catnip", "ball"].enumerated() { s.simAdd(t, at: SIMD3<Float>(-0.3 + 0.27, 0.07, 0.45 + Float(k) * 0.15), yaw: 1.2) }   // 가장자리
                    for (k, t) in ["rope_ring", "frisbee", "blanky"].enumerated() {
                        let p = s.simAdd(t, at: SIMD3<Float>(-0.4 + Float(k) * 0.35, 0.11, -2.19), yaw: 0)
                        p.entity.orientation = simd_quatf(angle: -1.45, axis: SIMD3<Float>(1, 0, 0))
                    }
                    s.simAdd("wand", at: SIMD3<Float>(0.9, 0.06, 0.5), yaw: 0.3).setMode(.dynamic)
                }
                var corner: [String: SIMD3<Float>] = [:]
                if sc == 0 {
                    for k in 0..<4 { let p = s.simAdd(toys[k * 2], at: SIMD3<Float>(0, 0.06, 0), yaw: Float(k)); if s.simCorner(p, skip: k * 3) { corner[p.uid] = p.pos } else { s.removeProp(p) } }
                    print("SIMTOY \(label): 팸 입이 안 닿는 구석에 놓은 장난감 \(corner.count)")
                    XCTAssertGreaterThan(corner.count, 1)
                }
                s.simPinAll()
                try await Task.sleep(nanoseconds: 300_000_000)
                let clock = SimPhysClock()
                let sub = s.root.scene?.subscribe(to: SceneEvents.Update.self, on: nil) { e in clock.t += e.deltaTime; clock.at = Date() }
                let dt: Float = 1.0 / 60
                var t = 0.0
                func run(_ sec: Double, _ each: () -> Void = {}) async throws {
                    // 그물을 만드는 동안에도 물리 시계는 가므로, 부를 때마다 두 시계를 맞춤 (안 맞추면 앱만 한꺼번에 돌고 물리는 거의 안 감 — 첫 판이 그랬음)
                    let end = t + sec, lag = clock.t - t
                    while t < end {
                        let w0 = Date()
                        while t > clock.t - lag + 0.002 && Date().timeIntervalSince(w0) < 3 { try await Task.sleep(nanoseconds: 2_000_000) }
                        s.simStep(dt); t += Double(dt); each()
                    }
                }
                func ahead(_ sec: Double) { for _ in 0..<Int(sec * 60) { s.simStep(dt); t += Double(dt) } }
                var nextMesh = 2.5, from: [String: SIMD3<Float>] = [:], far: [String: Float] = [:]
                let loose = { s.props.filter { ($0.kind == .toy || $0.kind == .tool) && $0.entity.isEnabled } }
                try await run(8)
                if !corner.isEmpty {
                    let ds = loose().compactMap { p in corner[p.uid].map { simd_distance(SIMD2<Float>($0.x, $0.z), SIMD2<Float>(p.pos.x, p.pos.z)) * 100 } }
                    print("SIMTOY \(label): 구석에 놓아 둔 것이 8초 동안 간 거리 " + ds.map { String(format: "%.0f", $0) }.joined(separator: "·") + "cm")
                    if on { XCTAssertLessThan(ds.max() ?? 99, 6, "구석에 놓아 둔 것이 저절로 굴러 나옴") } else { XCTAssertGreaterThan(ds.max() ?? 0, 10, "고치기 전 구석 밀어내기가 재현되지 않음") }
                }
                // 놓은 뒤 처음 자리를 잡는 움직임까지 끝나고부터 잼 — 8초에 아직 구르던 것은 이름·자리·빠르기를 남김
                if on {
                    for p in loose() where !p.resting { print("SIMTOY   \(label) 8초에 아직 안 잠듦 \(p.item) \(p.pos) 빠르기 \(p.velocity) 까닭 \(p.rest.cause.rawValue)") }
                    var w = 0; while w < 24, loose().contains(where: { !$0.resting }) { try await run(0.5); w += 1 }
                    print("SIMTOY \(label): 다 잠들기까지 \(8 + Double(w) / 2)초"); nextMesh = t + 2.5
                }
                let cnt0 = on ? s.watch.counts[.toy] ?? 0 : 0
                for p in loose() { from[p.uid] = p.pos }
                s.toyWatch.rebase()
                var step = 0, early = 0
                while step < 80 {
                    try await run(0.5)
                    step += 1
                    for p in loose() { if let a = from[p.uid] { far[p.uid] = max(far[p.uid] ?? 0, simd_distance(SIMD2<Float>(a.x, a.z), SIMD2<Float>(p.pos.x, p.pos.z))) } }
                    if sc == 3, t > nextMesh {
                        nextMesh = t + 2.5
                        for (e, c) in [(rug, rc), (sofa, sf)] { if let sh = await bumpy(c, 1.4) { e.components.set(CollisionComponent(shapes: [sh], isStatic: true)) } }
                    }
                    if step == 29 { early = far.values.filter { $0 > 0.03 }.count }
                    if step == 30 { s.simHomeFix(SIMD3<Float>(0.025, 0, 0.01), yaw: 0.01) }
                    if sc == 3, step == 45 { s.room.simFloor(0.022) }
                    if sc == 3, step == 60 { s.room.simFloor(0) }
                }
                let bad = loose().filter { (far[$0.uid] ?? 0) > 0.03 }
                moved[on, default: 0] += bad.count
                seen[on, default: 0] += (s.watch.counts[.toy] ?? 0) - cnt0
                let awake = loose().filter { !$0.resting }.count
                print("SIMTOY \(label): 40초 동안 저절로 3cm 넘게 움직인 것 \(bad.count)/\(loose().count) (고정점 고침 전까지 \(early)) · 안 잠든 것 \(awake) · 감시가 센 것 \((s.watch.counts[.toy] ?? 0) - cnt0)")
                for p in bad.sorted(by: { far[$0.uid]! > far[$1.uid]! }) { print(String(format: "SIMTOY   %@ %@ %.0fcm (%.2f, %.2f, %.2f) 마지막 까닭 %@ 깸 %d", label, p.item, far[p.uid]! * 100, p.pos.x, p.pos.y, p.pos.z, p.rest.cause.rawValue, p.rest.wakes)) }
                for l in (s.simLog ?? []).filter({ $0.contains("저절로 움직임") }).prefix(12) { print("SIMTOY   \(label) 기록 | " + l) }
                if on {
                    XCTAssertEqual(bad.count, 0, "\(label): 저절로 움직임"); XCTAssertEqual(awake, 0, "\(label): 안 잠든 장난감")
                    XCTAssertEqual((s.watch.counts[.toy] ?? 0) - cnt0, 0, "\(label): 감시가 셈")
                }
                if on && sc == 3, let c = cushion, let a = onCushion {
                    let y0 = a.pos.y
                    s.removeProp(c)
                    try await run(3)
                    print("SIMTOY 쿠션 받침 적힌 수 \(a.restOn.on.count) · 깸 \(a.rest.wakes) · 까닭 \(a.rest.cause.rawValue)")
                    print(String(format: "SIMTOY 쿠션 치움: 뿔 높이 %.1f → %.1fcm · 잠 %@", y0 * 100, a.pos.y * 100, a.resting ? "예" : "아니오"))
                    XCTAssertLessThan(a.pos.y, y0 - 0.015, "받치던 쿠션을 치웠는데 떠 있음"); XCTAssertTrue(a.resting)
                    try await run(1)
                    let up = loose().filter { $0.pos.y > 0.35 }
                    s.simPetsAway(); sofa.removeFromParent()
                    if stall { try await run(0.1); ahead(8); print("SIMTOY 물리 멈춤 8초") } else { try await run(8) }
                    print("SIMTOY 소파 치움: \(up.count)개 가운데 떨어진 것 \(up.filter { $0.pos.y < 0.2 }.count)")
                    for p in up where p.pos.y >= 0.2 { print("SIMTOY   떠 있음 \(p.item) 높이 \(p.pos.y) 받침 \(p.restOn.on.count) 틈 \(String(describing: p.restOn.gap)) 헛깸 \(p.rest.falseLost) 잠 \(p.resting)") }
                    XCTAssertGreaterThan(up.count, 8); XCTAssertEqual(up.filter { $0.pos.y >= 0.2 }.count, 0, "소파가 없는데 떠 있음")
                    guard let b = s.props.first(where: { $0.item == "ball" && $0.resting }), let r = s.props.first(where: { $0.item == "squeak" && $0.resting && $0.pos.y < 0.06 && abs($0.pos.x) < 0.6 }) else { XCTFail("공·삑삑이 없음"); return }
                    let r0 = r.pos
                    r.setVelocity(SIMD3<Float>(0, 0.04, 0.5))          // 팸 발에 밀림
                    try await run(3)
                    print(String(format: "SIMTOY 팸이 건드림: %.0fcm · 잠 %@", simd_distance(r0, r.pos) * 100, r.resting ? "예" : "아니오"))
                    XCTAssertGreaterThan(simd_distance(r0, r.pos), 0.02); XCTAssertTrue(r.resting)
                    s.simLift(b, at: SIMD3<Float>(0, 1.0, 1.0)); try await run(0.5)
                    XCTAssertFalse(b.resting)
                    s.simThrow(b, vel: SIMD3<Float>(0.3, 0.8, 1.6)); let b0 = b.pos
                    if stall { try await run(0.35); ahead(3.5) }
                    try await run(10)
                    // 느린 맥에선 물리가 밀려 10초 뒤에도 아직 튀는 길 위일 수 있음(깨어 있음, 52990064727). 공중에서 잠든 것은 바로 실패, 깨어 있으면 내려올 때까지 봄
                    var late = 0; while late < 60, !b.resting { try await run(0.5); late += 1 }
                    if late > 0 { print("SIMTOY 던진 공이 잠들기까지 \(10 + Double(late) / 2)초") }
                    print(String(format: "SIMTOY 던짐: %.0fcm 굴러감 · 잠 %@", simd_distance(b0, b.pos) * 100, b.resting ? "예" : "아니오"))
                    if b.pos.y >= 0.1 { print("SIMTOY   던진 공이 높이 있음 \(b.pos) 받침 \(b.restOn.on.count) 틈 \(String(describing: b.restOn.gap)) 둘레 \(s.props.filter { $0 !== b && simd_distance($0.pos, b.pos) < 0.6 }.map(\.item))") }
                    XCTAssertGreaterThan(simd_distance(b0, b.pos), 0.6); XCTAssertTrue(b.resting)
                    XCTAssertLessThan(b.pos.y, 0.1)
                }
                sub?.cancel()
                s.simEnd()
            }
        }
        print("SIMTOY 견줌: 저절로 움직인 장난감 \(moved[false] ?? 0) → \(moved[true] ?? 0) · 감시가 센 것 \(seen[false] ?? 0) → \(seen[true] ?? 0)")
        if quick { return }
        XCTAssertGreaterThan(moved[false] ?? 0, 0, "고치기 전 증상이 재현되지 않음")
        XCTAssertGreaterThan(seen[false] ?? 0, 0, "감시가 고치기 전 움직임을 못 봄")
    }

    /// 0.14.66 좁은 틈 길이 다른 장면에서 묻힘·끼임을 늘리지 않는지: 기기 장면 전부를 켜고 돌려 좁은 틈 길을 쓴 판만 같은 씨앗으로 끄고 다시 돌려 견줌
    /// (안 쓴 판은 켬·끔이 같은 코드라 견줄 것이 없음)
    func testTightReplays() async throws {
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let dir = here.appendingPathComponent("replays")
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var files = all.filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        files.append(here.appendingPathComponent("scenes/tight-20261227.txt"))
        Dog.simWhy = true
        defer { Dog.tightOn = true; Dog.simWhy = false; Rng.unseed() }
        typealias Out = (used: Int, pen: Float, noWay: Int, counts: [String: Int])
        func play(_ rc: ReplayCase, _ seed: UInt64, _ on: Bool) async throws -> Out {
            Dog.tightOn = on
            Rng.seed(seed &* 7919)
            let s = PlaySession()
            guard s.simBeginReplay(rc) else { XCTFail("팸 몸을 만들지 못함"); return (0, 0, 0, [:]) }
            try await host(s.root)
            try await Task.sleep(nanoseconds: 200_000_000)
            // 0.14.69: 좁은 틈 길은 볼일·밥·물에만 쓰므로 모두 곧 마렵고 배고프고 목마르게
            for i in s.fam.pets.indices { s.fam.pets[i].potty = i % 2 == 0 ? 0.12 : 0.5; s.fam.pets[i].food = 0.2; s.fam.pets[i].water = 0.2; s.fam.pets[i].train = 1 }
            for n in 0..<(40 * 60) {
                s.simStep(1.0 / 60)
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
            }
            var o: Out = (0, 0, 0, [:])
            for d in s.dogs { o.used += d.tightN; o.pen = max(o.pen, d.tightPen); o.noWay += d.noWayN }
            for k in AnomalyWatch.Kind.allCases { o.counts[k.key] = s.watch.counts[k] ?? 0 }
            if on && o.used > 0 { for l in (s.simLog ?? []) where l.contains("묻힘") || l.contains("끼") { print("SIMPOTTY   켬 " + l) } }
            s.simEnd()
            return o
        }
        var runs = 0, usedRuns = 0, sumOn: [String: Int] = [:], sumOff: [String: Int] = [:], noOn = 0, noOff = 0, worst: Float = 0
        for fu in files {
            guard let text = try? String(contentsOf: fu, encoding: .utf8) else { continue }
            for (ci, rc) in ReplayCase.parse(text).enumerated() {
                for seed in 1...2 {
                    let a = try await play(rc, UInt64(seed), true)
                    runs += 1
                    guard a.used > 0 else { continue }
                    let b = try await play(rc, UInt64(seed), false)
                    usedRuns += 1; noOn += a.noWay; noOff += b.noWay; worst = max(worst, a.pen)
                    sumOn.merge(a.counts) { $0 + $1 }
                    sumOff.merge(b.counts) { $0 + $1 }
                    let diff = a.counts.keys.sorted().filter { a.counts[$0] != b.counts[$0] }.map { "\($0) \(b.counts[$0] ?? 0)→\(a.counts[$0] ?? 0)" }.joined(separator: " ")
                    print("SIMPOTTY 틈 견줌 \(fu.deletingPathExtension().lastPathComponent)#\(ci) 씨앗 \(seed): 좁은 틈 길 \(a.used)번 · 그 길에서 걸침 \(Int(a.pen * 1000))mm · 길없음 \(b.noWay)→\(a.noWay) · 이상(끔→켬) \(diff.isEmpty ? "같음" : diff)")
                }
            }
        }
        let sums = sumOn.keys.sorted().map { "\($0) \(sumOff[$0] ?? 0)→\(sumOn[$0] ?? 0)" }.joined(separator: " ")
        print("SIMPOTTY 틈 견줌 모두: \(runs)판 중 \(usedRuns)판에서 씀 · 길없음 \(noOff)→\(noOn) · 가장 깊이 걸침 \(Int(worst * 1000))mm · 이상(끔→켬) \(sums)")
        XCTAssertLessThan(worst, 0.03, "좁은 틈 길에서 물건에 3cm 넘게 걸침")
    }

    /// 0.14.70 물건에서 비켜나는 중엔 몸짓을 미루는 규칙(Dog.outFirst): 기기 장면 전부를 켜고 돌려 규칙이 쓰인 판만 같은 씨앗으로 끄고 다시 돌려 견줌
    /// (안 쓰인 판은 켬·끔이 같음). 까닭을 본 장면(12/21-03)은 씨앗 10개, 나머지는 둘. SIM_REPLAY 로 고를 수 있음
    func testOutFirst() async throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("replays")
        let pick = (ProcessInfo.processInfo.environment["SIM_REPLAY"] ?? "").split(separator: ",").map(String.init)
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { fu in fu.pathExtension == "txt" && (pick.isEmpty || pick.contains { fu.lastPathComponent.contains($0) }) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let f0 = (Dog.outFirst, Dog.noWayRest)
        defer { (Dog.outFirst, Dog.noWayRest) = f0; Rng.unseed() }
        typealias Out = (used: Int, sec: Double, deep: Double, counts: [String: Int])
        func play(_ rc: ReplayCase, _ seed: UInt64, _ on: Bool) async throws -> Out {
            Dog.outFirst = false; Dog.noWayRest = on
            Rng.seed(seed &* 7919)
            let s = PlaySession()
            guard s.simBeginReplay(rc) else { XCTFail("팸 몸을 만들지 못함"); return (0, 0, 0, [:]) }
            try await host(s.root)
            try await Task.sleep(nanoseconds: 200_000_000)
            for n in 0..<(25 * 60) {
                s.simStep(1.0 / 60)
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
            }
            var o: Out = (0, 0, 0, [:])
            for d in s.dogs { o.used += d.outSkipN + d.ruleN }
            for k in AnomalyWatch.Kind.allCases { o.counts[k.key] = s.watch.counts[k] ?? 0 }
            for l in s.simLog ?? [] where l.contains("물건에 묻힘 최대") {
                print("SIMLINE 비켜남 \(on ? "켬" : "끔") 씨앗 \(seed) | " + l)
                // "… 최대 4cm (2.8초) …"
                let a = l.components(separatedBy: "최대 ").last ?? ""
                o.deep = max(o.deep, Double(a.components(separatedBy: "cm").first ?? "") ?? 0)
                o.sec += Double(a.components(separatedBy: "(").dropFirst().first?.components(separatedBy: "초").first ?? "") ?? 0
            }
            s.simEnd()
            return o
        }
        var runs = 0, used = 0, on: [String: Int] = [:], off: [String: Int] = [:], secOn = 0.0, secOff = 0.0, deepOn = 0.0, deepOff = 0.0
        for fu in files {
            guard let text = try? String(contentsOf: fu, encoding: .utf8) else { continue }
            let name = fu.deletingPathExtension().lastPathComponent
            for (ci, rc) in ReplayCase.parse(text).enumerated() {
                for seed in 1...(name.contains("20261221-03") ? 10 : 2) {
                    let a = try await play(rc, UInt64(seed), true)
                    runs += 1
                    guard a.used > 0 else { continue }
                    let b = try await play(rc, UInt64(seed), false)
                    used += 1
                    on.merge(a.counts) { $0 + $1 }; off.merge(b.counts) { $0 + $1 }
                    secOn += a.sec; secOff += b.sec; deepOn = max(deepOn, a.deep); deepOff = max(deepOff, b.deep)
                    let diff = a.counts.keys.sorted().filter { a.counts[$0] != b.counts[$0] }.map { "\($0) \(b.counts[$0] ?? 0)→\(a.counts[$0] ?? 0)" }.joined(separator: " ")
                    print("SIMLINE 비켜남 견줌 \(name)#\(ci) 씨앗 \(seed): 미룸 \(a.used)번 · 묻힌 시간 \(b.sec)→\(a.sec)초 · 이상(끔→켬) \(diff.isEmpty ? "같음" : diff)")
                }
            }
        }
        let sums = on.keys.sorted().map { "\($0) \(off[$0] ?? 0)→\(on[$0] ?? 0)" }.joined(separator: " ")
        print("SIMLINE 비켜남 견줌 모두: \(runs)판 중 \(used)판에서 씀 · 묻힌 시간 \(secOff)→\(secOn)초 · 가장 깊이 \(deepOff)→\(deepOn)cm · 이상(끔→켬) \(sums)")
        XCTAssertLessThanOrEqual(on["object"] ?? 0, off["object"] ?? 0, "물건에 묻힘이 늘어남")
    }

    private func scenes1227() throws -> [ReplayCase] {
        ReplayCase.parse(try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("scenes/device-20261227.txt"), encoding: .utf8))
    }

    /// 0.14.71 기기 장면 12/27 의 '짧은 동작 되풀이'(길 없는 잠자리·그릇): 졸리거나 배고프게 해 두고 75초씩, 고치기 전(끔)과 뒤(켬)를 같은 씨앗으로 견줌
    func testNoWay1227() async throws {
        let f0 = Dog.noWayRest
        defer { Dog.noWayRest = f0; Rng.unseed() }
        var sum: [Bool: [String: Int]] = [true: [:], false: [:]], flips: [Bool: Int] = [true: 0, false: 0]
        // 기록의 물건엔 주인이 안 적혀 잠자리·그릇으로 나서지 않았음(첫 판) → 그 팸 것으로 하나씩, 길이 없는 칸에 놓음. 되풀이는 팸 하나로 충분
        for (ci, rc0) in try scenes1227().enumerated() where ci == 2 || ci == 7 {
            var rc = rc0
            rc.pets = rc0.pets.filter { $0.focus }
            for seed in 1...3 {
                for on in [false, true] {
                    Dog.noWayRest = on
                    Rng.seed(UInt64(seed) &* 7919)
                    let s = PlaySession()
                    guard s.simBeginReplay(rc) else { XCTFail("팸 몸을 만들지 못함"); return }
                    let who = Set(rc.pets.filter { $0.focus }.map { $0.name })
                    let eat = ci == 7
                    for id in eat ? ["bowl_food", "bowl_water"] : ["bed"] {
                        let q = eat ? SIMD3<Float>(2.92, 0, id == "bowl_food" ? -0.03 : 0.3) : SIMD3<Float>(0.81, 0, -2.18)
                        let b = s.simAdd(Own.key(id, s.petKey(s.dogs[0].pid)), at: q, yaw: 0)
                        if eat { b.fill = 1 }
                    }
                    for i in s.fam.pets.indices where who.contains(s.fam.pets[i].name) {
                        if eat { s.fam.pets[i].food = 0.2; s.fam.pets[i].water = 0.2 } else { s.fam.pets[i].energy = 0.15 }
                    }
                    try await host(s.root)
                    try await Task.sleep(nanoseconds: 200_000_000)
                    var n = 0, last: [String: String] = [:]
                    for k in 0..<(75 * 60) {
                        s.simStep(1.0 / 60)
                        if k % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                        for d in s.dogs where who.contains(s.fam.pet(d.pid)?.name ?? "") {
                            let a = "\(d.act)"
                            if let l = last[d.pid], l != a, (l == "idle" && ["sleep", "eat", "drink"].contains(a)) { n += 1 }
                            last[d.pid] = a
                        }
                    }
                    flips[on]! += n
                    for k in AnomalyWatch.Kind.allCases { sum[on]![k.key, default: 0] += s.watch.counts[k] ?? 0 }
                    print("SIMLINE 길없음 \(on ? "뒤" : "전") #\(ci) \(who.sorted().joined(separator: "·")) 씨앗 \(seed): 나섬 \(n)번 · 되풀이 \(s.watch.counts[.loop] ?? 0) · 규칙 \(s.dogs.reduce(0) { $0 + $1.ruleN })번 · 끝 "
                          + s.dogs.filter { who.contains(s.fam.pet($0.pid)?.name ?? "") }.map { "\($0.act)" }.joined(separator: "·"))
                    // 묻힘이 생기면 어디서 무엇을 하다인지 (0.14.74 견줌에서 바닥 묻힘 0→1 의 까닭 가리기)
                    for l in s.simLog ?? [] where l.contains("묻힘") || l.contains("디딘 면 속") { print("SIMLINE 길없음   \(on ? "뒤" : "전") #\(ci) 씨앗 \(seed) | " + l) }
                    if (s.watch.counts[.sink] ?? 0) > 0 { for l in (s.simScenes ?? []).prefix(60) where !l.contains("@replay") { print("SIMLINE 길없음   장면 " + l) } }
                    s.simEnd()
                }
            }
        }
        print("SIMLINE 길없음 모두: 쉬다 나섬 \(flips[false]!)→\(flips[true]!) · 이상(전→뒤) " + sum[true]!.keys.sorted().map { "\($0) \(sum[false]![$0] ?? 0)→\(sum[true]![$0] ?? 0)" }.joined(separator: " "))
        XCTAssertLessThanOrEqual(sum[true]!["loop"] ?? 0, sum[false]!["loop"] ?? 0, "되풀이가 늘어남")
    }

    /// 0.14.76 기지개로 뻗은 발이 곁의 낮은 물건 속으로 들어가던 것 — 묻힘이 실제로 나온 자리 그대로 (판 52166396173: 기기 장면 12/27 #7, 깨몽
    /// (19, -108)cm -147°, 뻗은 뒷발 자리 (31, -98)cm 가 쿠션 매트 위 3.9cm). 고치기 전(끔)·뒤(켬)
    /// ① 그 자리에 세우고 뒷다리 기지개를 바로 켬 — 여섯 종, 선 뒷발이 깨몽 뒷발과 같은 점에 오게 ② 그 판을 그대로(씨앗 1, 75초) 다시 돌려 이상 기록을 셈
    func testStretchEdge() async throws {
        let f0 = Dog.clipStep
        defer { Dog.clipStep = f0; Rng.unseed() }
        let rc0 = try scenes1227()[7]
        let yaw: Float = -147 * .pi / 180
        let f = SIMD2<Float>(sin(yaw), cos(yaw)), me = SIMD2<Float>(0.19, -1.08)
        var bad: [Bool: Int] = [true: 0, false: 0], went: [Bool: Int] = [true: 0, false: 0], n = 0
        for look in ["maltese", "cocker", "dachshund", "persian_chinchilla", "siamese", "bengal"] {
            for (clip, flat) in [("stretch_back", false), ("stretch_front", false), ("stretch_back", true)] {
                for on in [false, true] {
                    Dog.clipStep = on
                    Rng.seed(7919)
                    var rc = rc0
                    rc.pets = rc0.pets.filter { $0.focus }
                    rc.pets[0].species = look; rc.pets[0].act = "idle"; rc.pets[0].goal = nil
                    if flat { rc.props = [] }                                      // 물건이 없으면 전처럼 켜야 함
                    let s = PlaySession()
                    guard s.simBeginReplay(rc), let d = s.dogs.first else { XCTFail("팸 몸을 만들지 못함"); return }
                    try await host(s.root)
                    for _ in 0..<10 { s.simStep(1.0 / 60) }
                    let g = d.anim.growth.g, zb = d.anim.D.pawZ.y * g, zf = d.anim.D.pawZ.x * g
                    let foot = me - f * 0.105                                       // 깨몽이 섰을 때 뒷발
                    // 앞다리 기지개는 뒤돌아서, 앞발이 같은 점에 오게
                    let fr = clip == "stretch_front", y = fr ? yaw + .pi : yaw
                    let at = fr ? foot + f * zf : foot - f * zb
                    d.simPlace(SIMD3<Float>(at.x, 0, at.y), yaw: y, act: "idle", goal: nil)
                    for _ in 0..<12 { s.simStep(1.0 / 60) }
                    let p0 = d.pos, stand = d.simPaws
                    d.anim.play(clip)
                    let ran = d.anim.current == clip
                    var w: Float = 0, log = ""
                    for _ in 0..<130 {
                        s.simStep(1.0 / 60)
                        if d.anim.current == clip, d.simPawDeep > w { w = d.simPawDeep; log = d.simPaws }
                    }
                    n += 1; if ran { went[on]! += 1 }
                    if w > 0.015 { bad[on]! += 1 }
                    print("SIMLINE 기지개 \(on ? "뒤" : "전") \(look) \(clip)\(flat ? " 물건 없음" : ""): \(ran ? "켬" : "안 함") · 발 묻힘 \(String(format: "%.1f", w * 100))cm · 자리 \(Int(p0.x * 100)),\(Int(p0.z * 100)) · 선 발 \(stand) · 뻗은 발 \(log)")
                    if flat { XCTAssertTrue(ran, "\(look): 물건이 없는데 기지개를 안 켬") }
                    s.simEnd()
                }
            }
        }
        print("SIMLINE 기지개 모두: 묻힘 \(bad[false]!)→\(bad[true]!) / \(n / 2) · 기지개 켬 \(went[false]!)→\(went[true]!)")
        // ② 그 판 그대로
        for seed in 1...3 {
            for on in [false, true] {
                Dog.clipStep = on
                Rng.seed(UInt64(seed) &* 7919)
                var rc = rc0
                rc.pets = rc0.pets.filter { $0.focus }
                let s = PlaySession()
                guard s.simBeginReplay(rc) else { XCTFail("팸 몸을 만들지 못함"); return }
                for id in ["bowl_food", "bowl_water"] {
                    let b = s.simAdd(Own.key(id, s.petKey(s.dogs[0].pid)), at: SIMD3<Float>(2.92, 0, id == "bowl_food" ? -0.03 : 0.3), yaw: 0)
                    b.fill = 1
                }
                for i in s.fam.pets.indices { s.fam.pets[i].food = 0.2; s.fam.pets[i].water = 0.2 }
                try await host(s.root)
                try await Task.sleep(nanoseconds: 200_000_000)
                for k in 0..<(75 * 60) {
                    s.simStep(1.0 / 60)
                    if k % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                }
                print("SIMLINE 기지개 판 \(on ? "뒤" : "전") 씨앗 \(seed): " + AnomalyWatch.Kind.allCases.map { "\($0.key)=\(s.watch.counts[$0] ?? 0)" }.joined(separator: " "))
                for l in s.simLog ?? [] where l.contains("디딘 면 속") || l.contains("stretch") { print("SIMLINE 기지개 판   " + l) }
                s.simEnd()
            }
        }
        XCTAssertGreaterThan(bad[false]!, 0, "고치기 전에 묻힘이 재현되지 않으면 시험이 아님")
        XCTAssertEqual(bad[true]!, 0, "기지개 발이 아직 물건 속으로 들어감")
    }

    /// 0.14.65 형선님 12/27 1번 '쿠션 위에 또 똥': 앱 엔진 그대로, 자국이 놓이는 길마다 — 저장된 자리가 잠자리 위 · 앱을 끈 동안 · 팸이 직접 ·
    /// 잠자리를 똥 위에 놓음 · 새 살림을 그 위에 꺼냄 · 팸이 잠자리를 끎. 한 화면 뒤 바닥 살림(패드·화장실 빼고) 네모 위에 자국이 0번이어야
    func testMessOffBeds() async throws {
        let now = Date().timeIntervalSince1970
        let kinds = ["bed", "cushion", "blanket", "house", "hammock", "cattower", "steps", "tunnel", "snuffle", "toybox", "scratcher", "catwheel", "fountain", "bowl_food"]
        var bad: [String] = [], checks = 0, moved = 0
        func look(_ s: PlaySession, _ why: String) {
            for m in s.props where m.kind == .mess {
                checks += 1
                for p in s.props where p.kind == .fixed && !Catalog.pottyPlaces.contains(p.base) {
                    let b = p.entity.visualBounds(relativeTo: p.entity), l = p.entity.convert(position: m.pos, from: nil)
                    if l.x > b.min.x && l.x < b.max.x && l.z > b.min.z && l.z < b.max.z { bad.append("\(why): \(m.id) 가 \(p.id) 위") }
                }
            }
        }
        for k in 1...8 {
            Rng.seed(UInt64(k) &* 7919)
            var f = Self.family(now: now)
            f.home.poops = 4
            f.home.layout = ["_poop0": [0, 0, 0, 0], "_poop1": [0.1, 0, 0.1, 0]]       // 저장된 둘은 첫 잠자리 자리 위, 나머지 둘은 끈 동안 생긴 것
            let s = PlaySession()
            guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
            try await host(s.root)
            for (i, id) in kinds.enumerated() {
                let a = Float(i) * 2.4 + Float(k), r: Float = 0.3 + 0.12 * Float(i)
                s.simAdd(id, at: SIMD3<Float>(cos(a) * r, 0, -1.2 + sin(a) * r), yaw: a)
            }
            s.simStep(1.0 / 60); look(s, "켤 때")
            // 팸이 직접: 살림마다 그 한가운데에 봄
            for p in s.props where p.kind == .fixed { for id in ["poop", "pee"] { s.addMess(id, at: p.pos, by: s.dogs.first?.pid ?? "") } }
            s.simStep(1.0 / 60); look(s, "팸이 직접")
            // 살림을 자국 위로 옮김·끎·새로 꺼냄
            for (i, m) in s.props.filter({ $0.kind == .mess }).enumerated() {
                let was = m.pos
                let beds = s.props.filter { ["bed", "blanket", "house"].contains($0.base) }
                guard !beds.isEmpty else { break }
                let b = beds[i % beds.count]
                if i % 3 == 0 { s.messBed(b, from: b.pos + (b.pos - was)) } else { b.entity.setPosition(SIMD3<Float>(was.x, 0, was.z), relativeTo: nil) }
                s.simStep(1.0 / 60); look(s, "살림을 옮김")
                if simd_distance(was, m.pos) > 0.01 { moved += 1 }
            }
            s.simEnd()
        }
        print("SIMPOTTY 자국 자리: 본 것 \(checks) · 옮겨진 자국 \(moved) · 쉬는 곳 위 \(bad.count)")
        for l in Set(bad).prefix(20) { print("SIMPOTTY 실패 " + l) }
        XCTAssertGreaterThan(moved, 0, "살림이 자국 위로 온 적이 없으면 시험이 아님")
        XCTAssertTrue(bad.isEmpty, "쉬는 곳 위 자국 \(bad.count)번")
    }

    /// 0.14.48 형선님 12/25 4번 '제 물그릇에서 마셔도 분수 물이 줄어듦': 기기 장면(device-20261225-02) 그대로 — 제 그릇·쿠션·도카 사이에 낀 타샤가 목마름.
    /// 매 화면, 물이 줄어든 그릇마다 그 곁(설 자리 + 17cm)에서 마시는 팸이 있어야 함. 다른 팸도 모두 목마르게 두어 분수·제 그릇을 같이 씀
    func testWaterOnlyFromTouchedBowl() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("replays/device-20261225-02-sink.txt")
        guard let rc = ReplayCase.parse(try String(contentsOf: url, encoding: .utf8)).first else { XCTFail("장면을 못 읽음"); return }
        var fails: [String] = [], drank = 0, tashaDrank = 0
        for k in 1...4 {
            Rng.seed(UInt64(k) &* 7919)
            let s = PlaySession()
            guard s.simBeginReplay(rc) else { XCTFail("팸 몸을 만들지 못함"); return }
            try await host(s.root)
            try await Task.sleep(nanoseconds: 300_000_000)
            // 장면의 물그릇엔 주인이 적혀 있지 않음 — 팸마다 가장 가까운 물그릇을 제 것으로 바꿔 놓음
            for d in s.dogs {
                guard let p = s.fam.pet(d.pid), let b = s.props.filter({ $0.id == "bowl_water" }).min(by: { simd_distance($0.pos, d.pos) < simd_distance($1.pos, d.pos) }) else { continue }
                let at = b.pos
                s.removeProp(b)
                s.simAdd(Own.key("bowl_water", p.key), at: at, yaw: 0)
            }
            XCTAssertEqual(Set(s.fam.pets.map(\.key)).count, s.fam.pets.count, "팸 열쇠가 겹쳐 그릇을 함께 씀")
            for i in s.fam.pets.indices { s.fam.pets[i].water = 0.45; s.fam.pets[i].waterBowl = 1 }
            s.home.fountain = 1
            let bowls = s.props.filter { $0.base == "bowl_water" || $0.base == "fountain" }
            for b in bowls { b.fill = 1 }
            var last = bowls.map(\.fill)
            let doka = s.dogs.first { s.fam.pet($0.pid)?.name == "도카" }, at = doka?.pos ?? .zero
            let dt: Float = 1.0 / 60
            for n in 0..<(60 * 60) {
                if n < 20 * 60, n % 60 == 0 { doka?.simDrop(at: at) }          // 도카가 20초 동안 곁을 막고 있음 (기기 장면처럼)
                let was = bowls.map { b in s.dogs.filter { $0.drinkingFrom === b } }      // 다 마신 화면엔 물이 줄면서 곧바로 '쉬기' 로 바뀌므로 걸음 앞에서 마시던 팸도 봄
                s.simStep(dt)
                for (i, b) in bowls.enumerated() {
                    if b.fill < last[i] - 1e-6 {
                        drank += 1
                        let xz = SIMD2<Float>(b.pos.x, b.pos.z)
                        let by = s.dogs.filter { d in d.drinkingFrom === b || was[i].contains { $0 === d } }
                        if by.contains(where: { s.fam.pet($0.pid)?.name == "타샤" }) { tashaDrank += 1 }
                        let near = by.contains { d in Feed.reaches(simd_distance(SIMD2<Float>(d.pos.x, d.pos.z), xz), stand: b.placed?.spec.feedStand(d.petBody) ?? 0.2) }
                        if !near && fails.count < 5 {
                            fails.append("씨앗 \(k) \(n / 60)초: \(b.item) 물이 줄었는데 곁에서 마시는 팸이 없음 (" + by.map { String(format: "%@ %.2fm", s.fam.pet($0.pid)?.name ?? "?", simd_distance($0.pos, b.pos)) }.joined(separator: ", ") + ")")
                        }
                    }
                    last[i] = b.fill
                }
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
            }
            print("SIMWATER 씨앗 \(k) " + bowls.map { "\($0.item) \(Int($0.fill * 100))%" }.joined(separator: " · "))
            for l in (s.simLog ?? []) where l.hasPrefix("돌봄 ") { print("SIMWATER   " + l) }
            s.simEnd()
        }
        Rng.unseed()
        print("SIMWATER 물이 줄어든 화면 \(drank) · 타샤가 마신 화면 \(tashaDrank)")
        for l in fails { print("SIMWATER 실패 " + l) }
        XCTAssertGreaterThan(drank, 0, "아무도 마시지 않음")
        XCTAssertTrue(fails.isEmpty, fails.joined(separator: " / "))
    }

    /// 0.14.58 물이 적은 흐르는 물그릇: 두 달 여섯 종을 하나씩 — ① 흐르는 물그릇(물 20%)과 제 물그릇 ② 흐르는 물그릇만 ③ 가득 찬 흐르는 물그릇과 제 물그릇.
    /// 물이 끝내 차는지, 닿지 않으면 제 물그릇으로 한 번만 옮기고 다음엔 곧장 가는지(오가기 없음), 닿는 물이 없으면 그대로 마시는지
    func testLowFountain() async throws {
        let now = Date().timeIntervalSince1970
        let dt: Float = 1.0 / 60
        var fails: [String] = [], moved = 0
        Dog.simWhy = true
        defer { Dog.simWhy = false }
        // 1/1: 벵갈 1-2 가 120초 동안 한 번도 마시기를 시작하지 않은 까닭 찾기 — SIM_REPLAY=water 면 고양이만 '적은 분수+제 그릇'을 씨앗 여섯씩, 하는 일을 시간과 함께 적음
        let hunt = ProcessInfo.processInfo.environment["SIM_REPLAY"] == "water"
        for (bi, b) in Breeds.all.enumerated() where !hunt || b.kind == .cat {
            for pass in 1...(hunt ? 6 : 3) {
                let way = hunt ? 1 : pass
                Rng.seed(UInt64(bi * 10 + pass) &* 7919)
                var f = Self.family(now: now, ages: [60])
                f.pets = f.pets.filter { $0.species == b.id }
                guard !f.pets.isEmpty else { continue }
                f.active = f.pets[0].id
                f.pets[0].food = 0.95; f.pets[0].water = 0.4; f.pets[0].potty = 1; f.pets[0].energy = 1; f.pets[0].waterBowl = 0.8
                let key = f.pets[0].key
                let s = PlaySession()
                guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
                try await host(s.root)
                guard let d = s.dogs.first else { XCTFail("팸이 없음"); return }
                s.home.fountain = way == 3 ? 1 : 0.2
                let fo = s.simAdd("fountain", at: SIMD3<Float>(0.6, 0, -1.7), yaw: 0)
                fo.fill = way == 3 ? 1 : 0.2
                if way != 2 { let o = s.simAdd(Own.key("bowl_water", key), at: SIMD3<Float>(-0.6, 0, -1.7), yaw: 0); o.fill = 0.8 }
                var line = "\(b.name) \(["", "적은 분수+제 그릇", "적은 분수만", "가득 분수+제 그릇"][way])"
                var moves: [Int] = []
                for turn in 1...2 {
                    if let i = s.fam.pets.firstIndex(where: { $0.id == d.pid }) { s.fam.pets[i].water = 0.4; s.fam.pets[i].potty = 1; s.fam.pets[i].food = 0.95; s.fam.pets[i].energy = 1 }
                    var from: [String] = [], n = 0, ok = false, did: [String] = [], lastDo = ""
                    while n < 120 * 60 {
                        if way != 3, fo.fill < 0.17 { fo.fill = 0.2 }              // 적은 채로 둠 (다 마시면 못 채움)
                        s.simStep(dt); n += 1
                        if let w = d.simEat, w.lip < 9, let t = d.drinkingFrom, from.last != t.base { from.append(t.base) }
                        let w = "\(d.act) \(d.act == .drink ? "\(d.simStage) " + (d.targetBase ?? "") : "")"
                        if w != lastDo { lastDo = w; did.append(String(format: "%.0f초 %@(물 %.0f%%)", Float(n) * dt, w, (s.fam.pet(d.pid)?.water ?? 0) * 100)) }
                        if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                        if (s.fam.pet(d.pid)?.water ?? 0) >= 0.98 { ok = true; break }
                    }
                    line += " · \(turn)번째 \(ok ? "다 마심" : "못 채움") \(n / 60)초 [\(from.map { $0 == "fountain" ? "분수" : "그릇" }.joined(separator: "→"))]"
                    moves.append(max(0, from.count - 1))
                    if !ok || n > 55 * 60 { print("SIMWATER   늦음 \(b.name) \(pass)-\(turn) 그릇 \(s.props.map { "\($0.id) \(Int($0.fill * 100))%" }.joined(separator: " ")) · " + did.prefix(60).joined(separator: " → ")) }
                    if !ok { fails.append("\(b.name) \(way)-\(turn): 120초 안에 물을 못 채움") }
                    if from.count > 2 { fails.append("\(b.name) \(way)-\(turn): 물그릇 사이를 오감 \(from.count - 1)번") }
                    if way == 2, from.contains(where: { $0 != "fountain" }) { fails.append("\(b.name) 없는 그릇에서 마심") }
                    for _ in 0..<(4 * 60) { s.simStep(dt) }
                    try await Task.sleep(nanoseconds: 1_000_000)
                }
                moved += moves.first ?? 0
                if way == 1, moves.reduce(0, +) > 1 { fails.append("\(b.name): 안 닿는 줄 알면서 다시 분수부터 감") }      // 둘째 번에 처음 알게 된 것은 됨
                print("SIMWATER 낮은 분수 " + line)
                for l in (s.simLog ?? []) where l.contains("입술 최저") || l.contains("안 닿음") || l.contains("되풀이") || l.contains("못 감") { print("SIMWATER   " + l) }
                s.simEnd()
            }
        }
        Rng.unseed()
        if moved == 0 { fails.append("아무도 옮기지 않음 — 시험이 안 닿는 물을 못 만듦") }
        for l in fails { print("SIMWATER 실패 " + l) }
        XCTAssertTrue(fails.isEmpty, "낮은 분수: " + fails.joined(separator: " / "))
    }

    /// 0.14.56 먹는 자세 시험: 여섯 종을 어린 몸(120일)·다 큰 몸(900일)으로 하나씩 혼자 두고, 밥 → 물 → 간식 매트를 끝까지 먹는지, 걸린 시간,
    /// 먹는 동안 입술이 뜬 높이·겉면이 테두리나 매트에 묻힌 깊이(가운데값·가장 큼), 다가가기를 다시 한 수(되풀이)를 잼
    func testEatAllBreeds() async throws {
        let now = Date().timeIntervalSince1970
        var fails: [String] = []
        let dt: Float = 1.0 / 60
        func mid(_ a: [Float]) -> Float { a.isEmpty ? -1 : a.sorted()[a.count / 2] * 100 }
        // SIM_REPLAY=mat 이면 간식 매트만, 어린 몸 위주로 씨앗 셋씩 (까닭을 볼 때)
        let matOnly = ProcessInfo.processInfo.environment["SIM_REPLAY"] == "mat"
        Dog.simWhy = true
        defer { Dog.simWhy = false }
        let ages: [Double] = matOnly ? [120, 120, 120, 900] : [60, 120, 900]
        for (bi, b) in Breeds.all.enumerated() {
            for ai in ages.indices {
                let age: Double = ages[ai]
                let sd: Int = bi * 10 + (matOnly ? ai * 100 : 0) + (age < 100 ? 3 : age < 200 ? 1 : 2)
                Rng.seed(UInt64(sd) &* 7919)
                var f = Self.family(now: now, ages: [age])
                f.pets = f.pets.filter { $0.species == b.id }
                guard !f.pets.isEmpty else { continue }
                f.active = f.pets[0].id
                f.pets[0].food = 0.3; f.pets[0].water = 0.95; f.pets[0].potty = 1; f.pets[0].energy = 1; f.pets[0].foodBowl = 0.6; f.pets[0].waterBowl = 0.6
                let key = f.pets[0].key
                let s = PlaySession()
                guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
                try await host(s.root)
                guard let d = s.dogs.first else { XCTFail("팸이 없음"); return }
                let who = "\(b.name) \(Int(age))일"
                // 한 가지를 끝까지: 걸린 시간·입술 높이·묻힘·새로 다가간 수
                func run(_ what: String, _ limit: Int, done: () -> Bool, left: () -> String) async throws {
                    var lip: [Float] = [], sunk: [Float] = [], starts = 0, was = false, n = 0, t0 = -1, ok = false
                    while n < limit * 60 {
                        s.simStep(dt); n += 1
                        if let p = d.simEat {
                            if t0 < 0 { t0 = n }
                            if !was { starts += 1 }
                            was = true
                            if n % 6 == 0 { lip.append(p.lip); sunk.append(p.sunk) }
                        } else { was = false }
                        if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                        if done() { ok = true; break }
                    }
                    if !d.simBites.isEmpty { lip = d.simBites; starts = lip.count }      // 매트는 닿는 그 화면에 집으므로 집은 순간의 높이로
                    let t1: Float = Float(max(0, t0)) / 60, t2: Float = Float(n) / 60
                    let lo: Float = (lip.min() ?? -0.01) * 100, hi: Float = (sunk.max() ?? -0.01) * 100
                    var line: String = "\(who) \(what) \(ok ? "다 먹음" : "못 다 먹음")"
                    line += String(format: " · 첫 입까지 %.0f초 · 끝까지 %.0f초 · 먹기 시작 %ld번", t1, t2, starts)
                    line += String(format: " · 입술 뜸 가운데 %.1f 최소 %.1f cm · 묻힘 가운데 %.1f 최대 %.1f cm", mid(lip), lo, mid(sunk), hi)
                    line += " · 남음 \(left())"
                    print("SIMEAT " + line)
                    if !ok { fails.append("\(who) \(what): \(limit)초 안에 다 못 먹음 (남음 \(left()))") }
                    if !lip.isEmpty && mid(lip) > 4 { fails.append(String(format: "%@ %@: 입술이 %.1fcm 떠서 먹음", who, what, mid(lip))) }
                    if mid(sunk) > 2.5 { fails.append(String(format: "%@ %@: 몸이 %.1fcm 묻힌 채 먹음", who, what, mid(sunk))) }
                }
                if !matOnly {
                let food = s.simAdd(Own.key("bowl_food", key), at: SIMD3<Float>(0.6, 0, -1.7), yaw: 0)
                food.fill = 0.6
                try await run("밥", 150, done: { food.fill <= 0.011 || (s.fam.pet(d.pid)?.food ?? 0) >= 0.985 }, left: { "\(Int(food.fill * 100))% 배 \(Int((s.fam.pet(d.pid)?.food ?? 0) * 100))%" })
                s.removeProp(food)
                if let i = s.fam.pets.firstIndex(where: { $0.id == d.pid }) { s.fam.pets[i].water = 0.3; s.fam.pets[i].food = 0.8; s.fam.pets[i].potty = 1 }
                let water = s.simAdd(Own.key("bowl_water", key), at: SIMD3<Float>(-0.6, 0, -1.7), yaw: 0)
                water.fill = 0.6
                try await run("물", 120, done: { water.fill <= 0.011 || (s.fam.pet(d.pid)?.water ?? 0) >= 0.985 }, left: { "\(Int(water.fill * 100))% 목 \(Int((s.fam.pet(d.pid)?.water ?? 0) * 100))%" })
                s.removeProp(water)
                }
                if let i = s.fam.pets.firstIndex(where: { $0.id == d.pid }) { s.fam.pets[i].water = 0.9; s.fam.pets[i].food = 0.6; s.fam.pets[i].potty = 1; s.fam.pets[i].energy = 1 }
                let mat = s.simAdd("snuffle", at: SIMD3<Float>(-0.3, 0, -1.9), yaw: 0.3)
                let it = d.kind == .cat ? "cat_treat" : "treat"
                s.simRestore(mat, spots: [0.08, 0.05, -0.10, -0.04, 0.02, -0.08], items: [it, it, it])
                try await run("매트 간식", 150, done: { mat.hiddenFor(d.kind).isEmpty }, left: { "\(mat.hiddenFor(d.kind).count)/3" })
                for l in (s.simLog ?? []) where l.contains("되풀이") || l.contains("간식 매트") || l.contains("묻힘") { print("SIMEAT   " + l) }
                let p = d.simProbe; if !p.isEmpty { print("SIMEAT   끝 " + p) }
                s.simEnd()
            }
        }
        Rng.unseed()
        for l in fails { print("SIMEAT 실패 " + l) }
        XCTAssertTrue(fails.isEmpty, "먹기 시험: " + fails.joined(separator: " / "))
    }

    /// 0.14.23 재주 시험 (도카 '낮은포복' — 말은 알아들었는데 여러 번에 한 번도 기지 않음): 여섯 종 모두, 그 종이 배우는 재주마다
    /// 말로 시킨 것과 같은 길(simCommand → obey)로 시키고 10초 안에 그 재주가 실제로 됐는지(Dog.trickDone) 봄.
    /// 기어는 앞이 트인 바닥과, 코앞에 물건(모래 화장실)이 있어 곧장 기면 막히는 자리 둘 다 — 막히면 트인 쪽으로 돌아 기어야 함
    func testTricksAllBreeds() async throws {
        let now = Date().timeIntervalSince1970
        var f = Self.family(now: now)
        for i in f.pets.indices { f.pets[i].energy = 1; f.pets[i].food = 0.9; f.pets[i].water = 0.9; f.pets[i].potty = 1 }
        let s = PlaySession()
        guard s.simBegin(f, t0: 1000) else { XCTFail("팸 몸을 만들지 못함"); return }
        try await host(s.root)
        let dt: Float = 1.0 / 60
        func run(_ sec: Float, until done: () -> Bool = { false }) async throws {
            var n = 0
            while Float(n) * dt < sec {
                s.simStep(dt); n += 1
                if n % 30 == 0 { try await Task.sleep(nanoseconds: 1_000_000) }
                if done() { break }
            }
        }
        let spots: [SIMD3<Float>] = [SIMD3<Float>(-1.2, 0.05, -1.0), SIMD3<Float>(1.2, 0.05, -1.0), SIMD3<Float>(-1.2, 0.05, -2.4),
                                     SIMD3<Float>(1.2, 0.05, -2.4), SIMD3<Float>(0, 0.05, -2.8), SIMD3<Float>(0, 0.05, -0.6)]
        var fails: [String] = [], tested = 0
        for (di, d) in s.dogs.enumerated() {
            guard let p = s.fam.pets.first(where: { $0.id == d.pid }) else { continue }
            tested += 1
            let home = spots[di % spots.count]
            var ok: [String] = [], miss: [String] = []
            // 0.14.32: 몸 꼴로 하지 않는 재주(Behave.trickNeeds — 닥스훈트의 애교·일어서)는 시키지 않음 (화면 칩에도 없음)
            for t in TrickChips.list(d.kind) where !Behave.trickOK(t.key, breed: p.species) { ok.append(t.title + "(몸 꼴로 안 함)") }
            for t in TrickChips.list(d.kind) where Behave.trickOK(t.key, breed: p.species) {
                d.simDrop(at: home)
                try await run(1.5)
                let at = s.now
                d.simCommand(t.key)
                try await run(10, until: { (d.trickDone[t.key] ?? -1) >= at })
                if (d.trickDone[t.key] ?? -1) >= at { ok.append(t.title) } else { miss.append(t.title); fails.append("\(p.name)(\(p.species)) \(t.title)") }
                try await run(1)
            }
            // 기어: 코앞에 물건이 있어 곧장은 못 기는 자리
            if TrickChips.list(d.kind).contains(where: { $0.key == "crawl" }) {
                d.simDrop(at: home)
                try await run(1.5)
                let box = s.simAdd("litterbox", at: home + SIMD3<Float>(0, -0.05, 0.42), yaw: 0)
                d.yaw = 0
                try await run(0.2)
                let at = s.now
                d.simCommand("crawl")
                try await run(14, until: { (d.trickDone["crawl"] ?? -1) >= at })
                if (d.trickDone["crawl"] ?? -1) >= at { ok.append("기어(앞 막힘)") } else { miss.append("기어(앞 막힘)"); fails.append("\(p.name)(\(p.species)) 기어(앞 막힘)") }
                s.removeProp(box)
                try await run(1)
            }
            print("SIMTRICK \(p.name)(\(p.species)) 됨 \(ok.joined(separator: "·"))" + (miss.isEmpty ? "" : " · 안 됨 \(miss.joined(separator: "·"))"))
        }
        for l in (s.simLog ?? []) where l.contains("재주") || l.contains("기어") { print("SIMTRICK 기록 " + l) }
        XCTAssertEqual(tested, Breeds.all.count, "모든 종을 시험하지 못함")
        XCTAssertTrue(fails.isEmpty, "시켜도 하지 않은 재주: " + fails.joined(separator: ", "))
        s.simEnd()
    }

    /// 0.14.32 몸 꼴 검사 (형선님 12/20 '닥스훈트만 유독 공중부양'): 모든 종·모든 몸 동작을 앱과 같은 땅 맞춤(DogData.groundFit)으로 셈해,
    /// 같은 종류의 기본 모델(말티즈·페르시안 — 동작을 만든 몸)이 두 발 넘게 디딘 장면에서 이 종의 발이 모두 4cm 넘게 떠 있으면(몸 전체가 뜸) 실패,
    /// 꼬리(둘째 마디~끝)가 바닥 속 1cm 넘게 들어가도 실패. 원인이었던 것: 길게 뒤로 뻗은 꼬리가 앉을 때 바닥 밑으로 가 몸 전체를 들어 올림.
    /// 새 종은 Breeds.all 에 넣기만 하면 이 검사에 들어감 (종마다 따로 둔 값 없음)
    func testBodyOnGroundAllBreeds() throws {
        var fails: [String] = []
        var lines: [String] = []
        for b in Breeds.all {
            guard let D = DogData.of(b) else { fails.append("\(b.id): 모델을 못 읽음"); continue }
            guard let bb = Breeds.all.first(where: { $0.kind == b.kind && $0.modelFile == nil }), let B = DogData.of(bb) else { continue }
            let gr = Growth.at(800, D.kind, look: D.look), gb = Growth.at(800, B.kind, look: B.look)
            var hover: Float = 0, hoverAt = "-", tailLow: Float = 0, tailAt = "-", frames = 0
            for (name, c) in D.clips.sorted(by: { $0.key < $1.key }) where !c.mask && c.tag != "jump" {
                guard let cb = B.clips[name], !cb.mask else { continue }
                for f in Swift.stride(from: 0, to: min(c.n, cb.n), by: 2) {
                    let t = Float(f) / c.fps
                    let rb = B.groundFit(B.sample(cb, t), gb)
                    let r = D.groundFit(D.sample(c, t), gr)
                    frames += 1
                    if r.tail < tailLow { tailLow = r.tail; tailAt = "\(name)@\(f)" }
                    guard rb.paws.filter({ $0 < 0.01 }).count >= 2 else { continue }
                    // 0.14.36: 몸통이 바닥에 얹혀 있으면 뜬 것이 아님 — 다리가 짧은 닥스훈트는 구를 때(tumble) 몸통 옆구리가 바닥에 닿고 발은 5~6cm 위가
                    // 맞음. 말티즈는 털 눌림(2.5cm)만큼 몸이 바닥에 들어가 발이 닿았던 것. 몸 전체가 떠 있을 때만 셈
                    let h = min(r.paws.min() ?? 0, r.body)
                    if h > hover { hover = h; hoverAt = "\(name)@\(f)" }
                }
            }
            lines.append(String(format: "%@ 뜸 %.1fcm(%@) 꼬리 %.1fcm(%@) %ld장", b.id, hover * 100, hoverAt, tailLow * 100, tailAt, frames))
            if hover > 0.04 { fails.append(String(format: "%@: %@ 에서 네 발이 모두 %.1fcm 떠 있음 (기본 모델은 디딤)", b.id, hoverAt, hover * 100)) }
            if tailLow < -0.01 { fails.append(String(format: "%@: %@ 에서 꼬리가 바닥 속 %.1fcm", b.id, tailAt, -tailLow * 100)) }
            if frames == 0 { fails.append("\(b.id): 견줄 동작이 없음") }
        }
        print("SIMGROUND " + lines.joined(separator: " · "))
        XCTAssertTrue(fails.isEmpty, fails.joined(separator: "\n"))
    }

    /// 0.14.11 시간 흐름 시험: 꺼내 둔 밥그릇·물그릇·흐르는 물그릇·패드·모래 화장실이 있는 집에서 12시간을 앞당겨 셈(안 켠 동안·공간이 멈춘 동안과
    /// 같은 Family.catchUp). 그릇이 시간만큼 줄고, 흐르는 물그릇도 쓰고, 화장실도 쓰는지 — '반나절 뒤에 봐도 물이 그대로' 같은 것을 막음
    func testTimeLapse12h() {
        let cal = Calendar.current
        let start = cal.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!.timeIntervalSince1970
        var f = FamSimTests.family(now: start)
        f.home.placed = ["bowl_food", "bowl_water", "fountain", "pad", "litterbox"]
        // 0.14.32: 안 켠 동안 다 쓴 패드를 저절로 갈지 않음(갈기는 아이폰 펫시터 — SitterTests) — 이 시험은 '바닥에 안 쌈'을 보려고 패드가 모자라지 않게 둠
        f.home.fountain = 1; f.home.padUses = 40; f.home.litterUses = 20
        f.home.inv["pad"] = 10
        // 0.14.29: 안 켠 동안도 배변 훈련만큼 패드로 가므로(형선님 '훈련만큼') 이 시험의 강아지는 훈련을 다 마친 것으로 — 그래야 '바닥에 안 쌈'을 봄
        for i in f.pets.indices { f.pets[i].foodBowl = 1; f.pets[i].waterBowl = 1; f.pets[i].lastSim = start; f.pets[i].together = false; f.pets[i].train = 1 }
        let padsBefore = f.home.count("pad") * 3 + f.home.padUses, litterBefore = f.home.litterUses
        f.catchUp(start + 12 * 3600, risk: false)
        var line: [String] = []
        for p in f.pets {
            line.append("\(p.name) 밥\(Int(p.food * 100)) 물\(Int(p.water * 100)) 밥그릇\(Int(p.foodBowl * 100)) 물그릇\(Int(p.waterBowl * 100)) 화장실\(Int(p.potty * 100))")
            XCTAssertLessThan(p.foodBowl, 0.95, "\(p.name): 12시간 동안 밥을 먹음")
            XCTAssertGreaterThan(p.water, 0.2, "\(p.name): 물을 마셔 목마르지 않음")
        }
        let padsAfter = f.home.count("pad") * 3 + f.home.padUses
        line.append("흐르는 물그릇 \(Int(f.home.fountain * 100)) 패드 \(padsBefore - padsAfter)번 모래 \(litterBefore - f.home.litterUses)번 바닥 똥 \(f.home.poops)")
        print("TIMELAPSE " + line.joined(separator: " · "))
        XCTAssertLessThan(f.home.fountain, 0.9, "흐르는 물그릇도 마심")
        XCTAssertGreaterThan(padsBefore - padsAfter + litterBefore - f.home.litterUses, f.pets.count, "12시간에 한 마리 한 번 넘게 화장실을 씀")
        XCTAssertEqual(f.home.poops, 0, "패드·모래가 있으면 바닥에 싸지 않음")
    }
}

/// 시험용 정해진 무작위 (splitmix64)
struct SystemSeed {
    var x: UInt64
    init(_ s: UInt64) { x = s &* 0x9E3779B97F4A7C15 &+ 1 }
    mutating func next() -> UInt64 {
        x = x &+ 0x9E3779B97F4A7C15
        var z = x
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
extension Dog.WalkStat {
    mutating func add(_ o: Dog.WalkStat) {
        block += o.block
        m += o.m; rub += o.rub; plans += o.plans; early += o.early; regoal += o.regoal; arrive += o.arrive; turn += o.turn; walkT += o.walkT
        froze.merge(o.froze, uniquingKeysWith: +); frozeT += o.frozeT; turnOut += o.turnOut
        stop.merge(o.stop, uniquingKeysWith: +); twitch.merge(o.twitch, uniquingKeysWith: +)
    }
}
