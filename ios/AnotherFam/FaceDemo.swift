import SwiftUI
import RealityKit
import simd

/// 0.14.40 얼굴·입 화면 확인 (CI '화면 찍기' -afScreens faces — 시뮬레이터에서만 열림).
/// 여섯 종의 머리를 다문 입·벌린 입(짖기·울기 0.55 rad)으로, 아래 줄은 새끼(45일) 벌린 입 — 기기 RealityKit 이 실제로 그린 털 빛깔 그림·입 모양을 사진으로 남김.
/// 빛깔 그림 재질(FurPaint)을 읽었는지도 왼쪽 위 글로 (못 읽었으면 그 까닭)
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
                let rows: [(age: Double, jaw: Float)] = [(400, 0), (400, 0.55), (45, 0.55)]
                for (ri, r) in rows.enumerated() {
                    for (ci, b) in Breeds.all.prefix(6).enumerated() {
                        guard let d = DogData.of(b), let sk = DogSkin(d), let c = d.clips["stand"] else { continue }
                        var p = d.sample(c, 0)
                        p.q[J.jaw] = Q.rx(r.jaw)
                        p.lid = 0; p.tongue = 0
                        let g = Growth.at(Float(r.age), b.kind, look: d.look)
                        sk.setTone(clean: 1, thin: 0, age: r.age)
                        sk.setEyeAge(0, age: r.age)
                        var job = SkinJob()
                        job.pose = p; job.growth = g; job.shells = 18
                        sk.update(job)
                        FaceDemoView.keep.append(sk)
                        let holder = Entity()
                        let head = d.rest[J.head] * g.g
                        // 머리가 칸 가운데에 오게, 앞에서 조금 비스듬히 (입 옆모습도 보이게)
                        sk.entity.position = -SIMD3<Float>(0, head.y - 0.01 * g.g, head.z)
                        holder.addChild(sk.entity)
                        holder.orientation = Q.ry(ri == 0 ? 0.35 : -0.35)
                        let s: Float = 1.9 / max(0.6, g.g * (b.kind == .cat ? 1.0 : 1.15))
                        holder.scale = SIMD3<Float>(repeating: s)
                        holder.position = SIMD3<Float>(-0.62 + Float(ci) * 0.248, 0.24 - Float(ri) * 0.25, 0.02)
                        root.addChild(holder)
                    }
                }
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
