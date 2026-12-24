import SwiftUI
import RealityKit
import simd

/// 0.14.40 얼굴·입 화면 확인 (CI '화면 찍기' -afScreens faces — 시뮬레이터에서만 열림).
/// 여섯 종의 머리를 다문 입·벌린 입(짖기·울기 0.55 rad)으로, 아래 줄은 새끼(45일) 벌린 입 — 기기 RealityKit 이 실제로 그린 털 빛깔 그림·입 모양을 사진으로 남김.
/// 빛깔 그림 재질(FurPaint)을 읽었는지도 왼쪽 위 글로 (못 읽었으면 그 까닭)
/// 0.14.46 눈꺼풀 확인 (형선님 12/24 398 '사진 올린 거 말고 모두 다 체크해봐'): -afScreens lids (앞 조금 비스듬히, 줄마다 감은 정도 0 · .3 · .5 · .8 · 1),
/// lidside (옆 · 위 비스듬히), lidages (갓난 · 어린 · 노년) — 같은 창에서 줄만 바꿈
struct FaceDemoView: View {
    @State private var status = "빛깔 그림 재질 읽는 중"
    static var keep: [DogSkin] = []

    var body: some View {
        ZStack(alignment: .topLeading) {
            RealityView { content in
                let root = Entity()
                content.add(root)
                FurPaint.load()
                // 재질을 읽을 때까지 기다림 (최대 10초)
                for _ in 0..<100 where FurPaint.material == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                let rows: [(age: Double, jaw: Float, lid: Float, yaw: Float, pitch: Float, old: Float)]
                switch ScreenDemo.name {
                case "lids": rows = ([0, 0.3, 0.5, 0.8, 1] as [Float]).map { (age: 400.0, jaw: Float(0), lid: $0, yaw: Float(0.3), pitch: Float(0), old: Float(0)) }
                case "lidside": rows = [(400, 0, 0, 1.15, 0, 0), (400, 0, 0.5, 1.15, 0, 0), (400, 0, 1, 1.15, 0, 0), (400, 0, 0.5, 0.3, 0.6, 0), (400, 0, 1, 0.3, 0.6, 0)]
                case "lidages": rows = [(6, 0, 0, 0.3, 0, 0), (12, 0, 0, 0.3, 0, 0), (45, 0, 0, 0.3, 0, 0), (45, 0, 1, 0.3, 0, 0), (400, 0, 0.22, 0.3, 0, 0.9)]
                default: rows = [(400, 0, 0, 0.35, 0, 0), (400, 0.55, 0, -0.35, 0, 0), (45, 0.55, 0, -0.35, 0, 0)]
                }
                let rowH: Float = 0.75 / Float(rows.count)
                let t0 = Date()
                print("FACEDEMO 시작 \(ScreenDemo.name ?? "") 재질 \(FurPaint.material != nil)")
                for (ri, r) in rows.enumerated() {
                    for (ci, b) in Breeds.all.prefix(6).enumerated() {
                        guard let d = DogData.of(b), let sk = DogSkin(d), let c = d.clips["stand"] else { continue }
                        var p = d.sample(c, 0)
                        p.q[J.jaw] = Q.rx(r.jaw)
                        p.lid = r.lid; p.tongue = 0
                        let g = Growth.at(Float(r.age), b.kind, look: d.look)
                        sk.setTone(clean: 1, thin: 0, age: r.age)
                        sk.setEyeAge(r.old, age: r.age)
                        var job = SkinJob()
                        job.pose = p; job.growth = g; job.shells = 18
                        job.eyeOpen = Float(min(1, max(0, (r.age - 10) / 4)))          // DogAnim 과 같은 셈 (갓난 눈 감김)
                        sk.update(job)
                        FaceDemoView.keep.append(sk)
                        let holder = Entity()
                        let head = d.rest[J.head] * g.g
                        // 머리가 칸 가운데에 오게, 앞에서 조금 비스듬히 (입 옆모습도 보이게)
                        sk.entity.position = -SIMD3<Float>(0, head.y - 0.01 * g.g, head.z)
                        holder.addChild(sk.entity)
                        holder.orientation = Q.rx(r.pitch) * Q.ry(r.yaw)
                        let s: Float = 1.9 * (rowH / 0.25) / max(0.6, g.g * (b.kind == .cat ? 1.0 : 1.15))
                        holder.scale = SIMD3<Float>(repeating: s)
                        holder.position = SIMD3<Float>(-0.62 + Float(ci) * 0.248, 0.375 - rowH * 0.5 - Float(ri) * rowH, 0.02)
                        root.addChild(holder)
                    }
                    print("FACEDEMO 줄 \(ri + 1)/\(rows.count) \(String(format: "%.1f", Date().timeIntervalSince(t0)))초")
                }
                print("FACEDEMO 다 지음 \(String(format: "%.1f", Date().timeIntervalSince(t0)))초")
            }
            Text(status).font(.title3).padding(24)
        }
        .task {
            for _ in 0..<120 {
                if let s = FurPaint.status { status = s; break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }
}
