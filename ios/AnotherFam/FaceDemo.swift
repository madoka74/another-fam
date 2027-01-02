import SwiftUI
import RealityKit
import simd

/// 0.14.40 얼굴·입 화면 확인 (CI '화면 찍기' -afScreens faces — 시뮬레이터에서만 열림).
/// 여섯 종의 머리를 다문 입·벌린 입(짖기·울기 0.55 rad)으로, 아래 줄은 새끼(45일) 벌린 입 — 기기 RealityKit 이 실제로 그린 털 빛깔 그림·입 모양을 사진으로 남김.
/// 빛깔 그림 재질(FurPaint)을 읽었는지도 왼쪽 위 글로 (못 읽었으면 그 까닭)
/// 0.14.46 눈꺼풀 확인 (형선님 12/24 398 '사진 올린 거 말고 모두 다 체크해봐'): -afScreens lid-<감은 정도>_<돌림 rad>_<숙임 rad>_<나이 일>_<늙음>
/// 여섯 종 한 줄 — 감은 정도 · 앞/옆/위 비스듬히 · 갓난/어린/노년을 찍을 때마다 바꿈
struct FaceDemoView: View {
    #if targetEnvironment(simulator)
    /// 0.14.91 어두운 방 빛으로 바꿈 (화면 찍기만): 굴곡 그늘이 짙게 드러나는지 봄
    static func dim(_ root: Entity) async {
        let w = 256, h = 128
        guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        for y in 0..<h {                                    // CGContext 는 아래가 0
            let u = Double(y) / Double(h - 1), t = max(0, min(1, (u - 0.35) / 0.5)), v = 0.03 + 0.52 * t * t * (3 - 2 * t)
            cg.setFillColor(red: v, green: v, blue: v, alpha: 1); cg.fill(CGRect(x: 0, y: y, width: w, height: 1))
        }
        guard let im = cg.makeImage(), let env = try? await EnvironmentResource(equirectangular: im, withName: nil) else { say("FACEDEMO 어두운 빛 못 만듦"); return }
        root.components.set(ImageBasedLightComponent(source: .single(env)))
        func on(_ e: Entity) { e.components.set(ImageBasedLightReceiverComponent(imageBasedLight: root)); e.children.forEach(on) }
        on(root); say("FACEDEMO 어두운 빛")
    }
    #endif
    @State private var status = "빛깔 그림 재질 읽는 중"
    static var keep: [DogSkin] = []
    /// 화면 찍기 기록에 바로 남게 (표준 출력은 파일로 보내면 모였다가 앱이 꺼질 때 사라짐)
    static func say(_ t: String) { FileHandle.standardError.write(Data((t + "\n").utf8)) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RealityView { content in
                let root = Entity()
                content.add(root)
                await FurPaint.warm()                       // 빛깔 그림을 구울 때까지 기다림
                let rows: [(age: Double, jaw: Float, lid: Float, yaw: Float, pitch: Float, old: Float)]
                let nm = ScreenDemo.name ?? ""
                if nm.hasPrefix("lid-") {
                    // 0.14.46 한 줄씩 (몸 30개를 한 창에 지으면 시뮬레이터 바탕 프로그램이 1분 반쯤에 죽음): lid-<감은 정도>_<돌림>_<숙임>_<나이 일>_<늙음>
                    let v = nm.dropFirst(4).split(separator: "_").compactMap { Float($0) }
                    if v.count == 5 { rows = [(Double(v[3]), 0, v[0], v[1], v[2], v[4])] } else { rows = [(400, 0, 1, 0.3, 0, 0)] }
                } else {
                    rows = [(400, 0, 0, 0.35, 0, 0), (400, 0.55, 0, -0.35, 0, 0), (45, 0.55, 0, -0.35, 0, 0)]
                }
                if nm.hasPrefix("coat-"), !nm.hasPrefix("coat-cut-") {
                    // 0.14.91 페르시안 털·얼굴: coat-<자세>_<돌림>_<나이 일>_<감음>_<턱> — 왼쪽 얼굴 가까이, 오른쪽 온몸
                    let v = nm.dropFirst(5).split(separator: "_").map(String.init)
                    let f = v.dropFirst().compactMap { Float($0) }
                    guard v.count >= 5, f.count == v.count - 1, let b = Breeds.all.first(where: { $0.model == "cat" }),
                          let d = DogData.of(b), let c = d.clips[v[0]] else { FaceDemoView.say("FACEDEMO 못 읽음 \(nm)"); return }
                    let age = Double(f[1])
                    let g = Growth.at(Float(age), b.kind, look: d.look)
                    for (i, big) in [Float(2.1), 1.15].enumerated() {
                        guard let sk = DogSkin(d) else { continue }
                        var p = d.sample(c, 0.1)
                        p.q[J.jaw] = p.q[J.jaw] * Q.rx(f[3]); p.lid = f[2]
                        sk.setTone(clean: 1, thin: 0, age: age); sk.setEyeAge(0, age: age)
                        var job = SkinJob()
                        job.pose = p; job.growth = g; job.shells = 18
                        sk.update(job)
                        FaceDemoView.keep.append(sk)
                        let holder = Entity()
                        sk.entity.position = i == 0 ? -sk.T[J.head] - SIMD3<Float>(0, 0.01, 0) : SIMD3<Float>(0, -0.14, 0)
                        holder.addChild(sk.entity)
                        holder.orientation = Q.rx(0.12) * Q.ry(f[0])
                        holder.scale = SIMD3<Float>(repeating: big)
                        holder.position = SIMD3<Float>(i == 0 ? -0.24 : 0.24, 0, 0.02)
                        root.addChild(holder)
                    }
                    #if targetEnvironment(simulator)
                    if f.count == 5, f[4] > 0 { await FaceDemoView.dim(root) }      // 끝에 _1: 어두운 방 (위만 흐리게 밝고 아래는 거의 검음)
                    #endif
                    FaceDemoView.say("FACEDEMO 다 지음 \(nm)")
                    return
                }
                if nm.hasPrefix("coat-cut-") {
                    // 0.14.102 털 겹 덜기 견줌: coat-cut-<종 모양>_<나이 일>_<턱>_<감음> — 왼쪽 전(모든 삼각형 18겹), 오른쪽 지금. 셈한 시간도 적음
                    let v = nm.dropFirst(9).split(separator: "_").map(String.init)
                    guard v.count == 4 || v.count == 5, let age = Float(v[1]), let jaw = Float(v[2]), let lid = Float(v[3]), let b = Breeds.all.first(where: { $0.model == v[0] }) else { FaceDemoView.say("FACEDEMO 못 읽음 \(nm)"); return }
                    for (i, on) in [false, true].enumerated() where v.count == 4 || (v[4] != "0") == on {
                        if v.count == 5 { ShellCut.tryv = Int(v[4]) ?? 1 }
                        ShellCut.on = on
                        guard let d = DogData.fresh(b), let c = d.clips["stand"], let sk = DogSkin(d) else { continue }
                        var p = d.sample(c, 0.1)
                        p.q[J.jaw] = p.q[J.jaw] * Q.rx(jaw); p.lid = lid
                        sk.setTone(clean: 1, thin: 0, age: Double(age)); sk.setEyeAge(0, age: Double(age))
                        var job = SkinJob()
                        job.pose = p; job.growth = Growth.at(age, b.kind, look: d.look); job.shells = 18
                        sk.update(job)
                        FaceDemoView.keep.append(sk)
                        let holder = Entity()
                        sk.entity.position = -sk.T[J.head] - SIMD3<Float>(0, 0.01, 0)
                        holder.addChild(sk.entity)
                        holder.orientation = Q.rx(0.05) * Q.ry(0.35)
                        holder.scale = SIMD3<Float>(repeating: 2.0)
                        holder.position = SIMD3<Float>(v.count == 5 ? 0 : (i == 0 ? -0.26 : 0.26), 0, 0.02)
                        root.addChild(holder)
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        FurTime.clear()
                        for _ in 0..<12 { sk.update(job); try? await Task.sleep(nanoseconds: 120_000_000) }
                        let n = Double(max(1, FurTime.moves))
                        FaceDemoView.say("FACEDEMO 겹 \(on ? "덜어 냄" : "전부") \(v[0]) 점 \((0..<18).reduce(0) { $0 + d.cut.verts($1) }) 셈 \(String(format: "%.2f", FurTime.skin / n * 1000))ms 옮기기 \(String(format: "%.2f", FurTime.move / n * 1000))ms (\(FurTime.moves)번)")
                    }
                    ShellCut.on = true
                    FaceDemoView.say("FACEDEMO 다 지음 \(nm)")
                    return
                }
                if nm.hasPrefix("cats-") {
                    // 0.14.90 고양이 셋 얼굴을 서로 가리지 않게 나란히: cats-<돌림>_<숙임>_<나이 일>_<감음>_<턱>
                    let f = nm.dropFirst(5).split(separator: "_").compactMap { Float($0) }
                    guard f.count == 5 else { FaceDemoView.say("FACEDEMO 못 읽음 \(nm)"); return }
                    for (i, look) in ["cat", "siamese", "bengal"].enumerated() {
                        guard let b = Breeds.all.first(where: { $0.model == look }), let d = DogData.of(b), let c = d.clips["stand"], let sk = DogSkin(d) else { continue }
                        let g = Growth.at(f[2], b.kind, look: d.look)
                        var p = d.sample(c, 0.1)
                        p.q[J.jaw] = p.q[J.jaw] * Q.rx(f[4]); p.lid = f[3]
                        sk.setTone(clean: 1, thin: 0, age: Double(f[2])); sk.setEyeAge(0, age: Double(f[2]))
                        var job = SkinJob()
                        job.pose = p; job.growth = g; job.shells = 18
                        sk.update(job)
                        FaceDemoView.keep.append(sk)
                        let holder = Entity()
                        sk.entity.position = -sk.T[J.head] - SIMD3<Float>(0, 0.01, 0)
                        holder.addChild(sk.entity)
                        holder.orientation = Q.rx(f[1]) * Q.ry(f[0])
                        holder.scale = SIMD3<Float>(repeating: 1.5)
                        holder.position = SIMD3<Float>(-0.36 + Float(i) * 0.36, 0, 0.02)
                        root.addChild(holder)
                        try? await Task.sleep(nanoseconds: 1_500_000_000)          // 한 마리씩: 몸 셋을 한 화면에 한꺼번에 올리면 가상 맥 그래픽 명령이 실패해 시뮬레이터 배경이 꺼지곤 함
                    }
                    FaceDemoView.say("FACEDEMO 다 지음 \(nm)")
                    return
                }
                let rowH: Float = 0.75 / Float(rows.count)
                let t0 = Date()
                FaceDemoView.say("FACEDEMO 시작 \(ScreenDemo.name ?? "") 재질 \(FurPaint.status ?? "없음")")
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
                        let holder = Entity()                                         // 창 끝(가운데서 0.57m 쯤)에서 잘리지 않게 여섯이 ±0.52m 안에
                        let head = d.rest[J.head] * g.g
                        // 머리가 칸 가운데에 오게, 앞에서 조금 비스듬히 (입 옆모습도 보이게)
                        sk.entity.position = -SIMD3<Float>(0, head.y - 0.01 * g.g, head.z)
                        holder.addChild(sk.entity)
                        holder.orientation = Q.rx(r.pitch) * Q.ry(r.yaw)
                        let s: Float = 1.42 * (min(rowH, 0.3) / 0.25) / max(0.6, g.g * (b.kind == .cat ? 1.0 : 1.15))
                        holder.scale = SIMD3<Float>(repeating: s)
                        holder.position = SIMD3<Float>(-0.45 + Float(ci) * 0.18, 0.375 - rowH * 0.5 - Float(ri) * rowH, 0.02)
                        root.addChild(holder)
                    }
                    FaceDemoView.say("FACEDEMO 줄 \(ri + 1)/\(rows.count) \(String(format: "%.1f", Date().timeIntervalSince(t0)))초")
                }
                FaceDemoView.say("FACEDEMO 다 지음 \(String(format: "%.1f", Date().timeIntervalSince(t0)))초")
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
