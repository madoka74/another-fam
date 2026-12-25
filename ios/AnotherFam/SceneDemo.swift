import SwiftUI
import RealityKit
import simd

/// 0.14.51 몸 자세·문 물건 화면 확인 (CI '화면 찍기' -afScreens scene-<이름> — 시뮬레이터에서만 열림). 진짜 팸 엔진(PlaySession)을 창 안에 줄여 돌려,
/// 기기 RealityKit 이 실제로 그린 모습을 사진으로 남김. 이름: scene-tower-down · scene-tower-sit(고양이 셋이 캣타워 아래 칸에) ·
/// scene-hold-<서기 stand / 엎드리기 down / 옆으로 side>-<물건 이름>(여섯 종이 그 물건을 묾, 나이 뒤에 -60 처럼)
struct SceneDemoView: View {
    static var keep: PlaySession?
    var body: some View {
        RealityView { content in
            let nm = (ScreenDemo.name ?? "").split(separator: "-").map(String.init)
            guard nm.count >= 3 else { return }
            let holder = Entity()
            content.add(holder)
            await FurPaint.warm()
            let s = PlaySession()
            SceneDemoView.keep = s
            let tower = nm[1] == "tower", post = nm[2], item = nm.count > 3 ? nm[3] : "blanky", age = nm.count > 4 ? Double(nm[4]) ?? 280 : 280
            var f = Family()
            let now = Date().timeIntervalSince1970
            for b in Breeds.all.prefix(6) where !tower || b.kind == .cat {
                var p = PetState()
                p.species = b.id; p.name = b.name; p.born = now - age / max(0.01, b.rate) * 86400; p.lastSim = now
                p.bond = 0.6; p.love = 0.8; p.energy = 0.9; p.fun = 0.5; p.food = 0.7; p.water = 0.8; p.potty = 0.9; p.together = true
                f.pets.append(p)
            }
            f.active = f.pets.first?.id ?? ""
            guard s.simBegin(f) else { FaceDemoView.say("SCENEDEMO 몸을 만들지 못함"); return }
            holder.addChild(s.root)
            let scale: Float = tower ? 0.62 : 0.5
            holder.scale = SIMD3<Float>(repeating: scale)
            holder.position = tower ? SIMD3<Float>(0, -0.42, 0.02) : SIMD3<Float>(0, -0.10, 0.02)
            let n = s.dogs.count
            func x(_ i: Int) -> Float { (Float(i) - Float(n - 1) / 2) * (tower ? 0.55 : 0.36) }
            var props: [Prop] = []
            for i in 0..<n {
                if tower { props.append(s.simAdd("cattower", at: SIMD3<Float>(x(i), 0, 0), yaw: 0)) }
                else { props.append(s.simAdd(item, at: SIMD3<Float>(x(i), 0.1, 0.3), yaw: 0)) }
            }
            for (i, d) in s.dogs.enumerated() {
                let q = Specs.towerDecks[0]
                if tower { d.simStand(SIMD3<Float>(x(i) + q.c.x, q.y, q.c.y), yaw: 0.6, posture: post) }
                else { d.simStand(SIMD3<Float>(x(i), 0, 0), yaw: 0.6, posture: post); if d.fitsMouth(props[i]) { d.simHold(props[i], posture: post) } else { props[i].entity.isEnabled = false } }
            }
            Task { @MainActor in
                for k in 0..<100_000 {
                    for (i, d) in s.dogs.enumerated() { d.simFreeze(hold: !tower && k > 0 && d.mouthItem != nil, at: tower ? SIMD3<Float>(x(i) + Specs.towerDecks[0].c.x, Specs.towerDecks[0].y, Specs.towerDecks[0].c.y) : SIMD3<Float>(x(i), 0, 0), yaw: 0.6, posture: post) }
                    s.simStep(1.0 / 30)
                    if k == 60 { for d in s.dogs { FaceDemoView.say("SCENEDEMO \(s.fam.pet(d.pid)?.name ?? d.pid) \(d.anim.posture) \(d.mouthItem.map { "문 것 \($0.item) 입에서 \(Int($0.gap * 1000))mm" } ?? "문 것 없음")") } }
                    try? await Task.sleep(nanoseconds: 33_000_000)
                }
            }
        }
    }
}
