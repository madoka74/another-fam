import Foundation
import UIKit
import RealityKit
import simd

/// 바다 요트 (어나더 스페이스 Scenery.makeYacht 그대로, 0.13.6): 뱃머리 = +z. 선체 색 6·돛 빛깔 5·돛대(알루미늄/나무)·슬루프/케치·폭이 배마다 다름.
/// 밤엔 돛대 꼭대기 흰 등·좌현 빨강/우현 초록 항해등·선실 창 불빛. 색은 시간·날씨 빛(light)을 곱함 (등불은 그대로 밝게)
@MainActor
enum WalkYacht {
    static func make<G: RandomNumberGenerator>(L: Float, night: Bool, light: SIMD3<Float>, using g: inout G) -> Entity {
        let root = Entity()
        let line = false
        func C(_ c: SIMD3<Float>) -> UIColor { BKTex.color(c * light) }
        // 배마다 다르게: 선체 색(흰·남색·짙은 초록·빨강·크림·하늘색), 줄무늬 색, 돛 빛깔(흰·크림·옛 갈색 돛·연회색), 돛대(알루미늄·니스 칠한 나무),
        // 돛 모양(한 돛대 슬루프 / 뒤에 작은 돛대가 하나 더 있는 케치), 폭(날씬한·통통한)
        let hulls: [(SIMD3<Float>, SIMD3<Float>)] = [([0.95, 0.95, 0.93], [0.12, 0.2, 0.42]), ([0.1, 0.16, 0.32], [0.86, 0.78, 0.5]),
                                                     ([0.1, 0.26, 0.2], [0.9, 0.86, 0.72]), ([0.62, 0.12, 0.1], [0.95, 0.95, 0.92]),
                                                     ([0.93, 0.89, 0.8], [0.45, 0.16, 0.12]), ([0.62, 0.78, 0.86], [0.95, 0.95, 0.95])]
        let sails: [SIMD3<Float>] = [[0.97, 0.96, 0.93], [0.95, 0.92, 0.84], [0.72, 0.42, 0.28], [0.86, 0.87, 0.88], [0.97, 0.96, 0.93]]
        let hc = hulls[Int.random(in: 0..<hulls.count, using: &g)]
        let sc = sails[Int.random(in: 0..<sails.count, using: &g)]
        let woodMast = Float.random(in: 0...1, using: &g) < 0.3
        let ketch = L > 11 && Float.random(in: 0...1, using: &g) < 0.5
        let B = L * Float.random(in: 0.15...0.19, using: &g)       // 반폭
        let hullM = line ? BKInk.paper(0) : UnlitMaterial(color: C(hc.0))
        let stripeM = line ? BKInk.line : UnlitMaterial(color: C(hc.1))
        let deckM = line ? BKInk.paper(1) : UnlitMaterial(color: C([0.6, 0.46, 0.3]))
        let sailM = line ? BKInk.paper(0) : UnlitMaterial(color: C(sc))
        let seamM = line ? BKInk.line : UnlitMaterial(color: C(sc * 0.82))
        let rigM = line ? BKInk.line : UnlitMaterial(color: C(woodMast ? [0.5, 0.33, 0.18] : [0.72, 0.74, 0.77]))
        let wireM = line ? BKInk.line : UnlitMaterial(color: C([0.32, 0.33, 0.35]))
        let winM = line ? BKInk.line : UnlitMaterial(color: night ? BKTex.color([1, 0.82, 0.5]) : C([0.12, 0.15, 0.2]))
        let canvasM = line ? BKInk.paper(1) : UnlitMaterial(color: C(hc.1 * 0.8 + SIMD3<Float>(repeating: 0.05)))
        // 선체: 고물(-L/2) → 뱃머리(+L/2) 단면들
        let n = 12
        func half(_ t: Float) -> Float { t < 0.6 ? B * (0.82 + 0.18 * sin(t / 0.6 * .pi / 2)) : B * cos((t - 0.6) / 0.4 * .pi / 2) }
        func sheer(_ t: Float) -> Float { L * (0.075 + 0.04 * t * t) }
        func zAt(_ t: Float) -> Float { -L / 2 + L * t }
        var hull = BKGeo(), deck = BKGeo(), stripe = BKGeo(), lines = BKGeo()
        for i in 0..<n {
            let t0 = Float(i) / Float(n), t1 = Float(i + 1) / Float(n)
            for side: Float in [-1, 1] {
                let a0 = SIMD3<Float>(side * half(t0), sheer(t0), zAt(t0)), a1 = SIMD3<Float>(side * half(t1), sheer(t1), zAt(t1))
                let c0 = SIMD3<Float>(side * half(t0) * 0.75, -L * 0.01, zAt(t0)), c1 = SIMD3<Float>(side * half(t1) * 0.75, -L * 0.01, zAt(t1))
                let k0 = SIMD3<Float>(0, -L * 0.05, zAt(t0)), k1 = SIMD3<Float>(0, -L * 0.05, zAt(t1))
                hull.quad(a0, a1, c1, c0, .zero, .zero, .zero, .zero)
                hull.quad(c0, c1, k1, k0, .zero, .zero, .zero, .zero)
                // 물에 닿는 짙은 띠 (옆면 아래쪽, 살짝 바깥)
                let s0 = c0 + (a0 - c0) * 0.18 + SIMD3<Float>(side * 0.01, 0, 0), s1 = c1 + (a1 - c1) * 0.18 + SIMD3<Float>(side * 0.01, 0, 0)
                stripe.quad(c0 + SIMD3<Float>(side * 0.01, 0, 0), c1 + SIMD3<Float>(side * 0.01, 0, 0), s1, s0, .zero, .zero, .zero, .zero)
                if line { lines.stroke(a0, a1, width: L * 0.006); lines.stroke(c0, c1, width: L * 0.004) }
            }
            let l0 = SIMD3<Float>(-half(t0), sheer(t0) - L * 0.004, zAt(t0)), r0 = SIMD3<Float>(half(t0), sheer(t0) - L * 0.004, zAt(t0))
            let l1 = SIMD3<Float>(-half(t1), sheer(t1) - L * 0.004, zAt(t1)), r1 = SIMD3<Float>(half(t1), sheer(t1) - L * 0.004, zAt(t1))
            deck.quad(l0, r0, r1, l1, .zero, .zero, .zero, .zero)
        }
        // 고물 판 (뒤를 막음)
        let tl = SIMD3<Float>(-half(0), sheer(0), zAt(0)), tr = SIMD3<Float>(half(0), sheer(0), zAt(0))
        hull.quad(tl, tr, SIMD3<Float>(half(0) * 0.75, -L * 0.01, zAt(0)), SIMD3<Float>(-half(0) * 0.75, -L * 0.01, zAt(0)), .zero, .zero, .zero, .zero)
        if line { lines.stroke(tl, tr, width: L * 0.006) }
        if let e = hull.entity("yachtHull", hullM) { root.addChild(e) }
        if let e = stripe.entity("yachtStripe", stripeM) { root.addChild(e) }
        if let e = deck.entity("yachtDeck", deckM) { root.addChild(e) }
        // 선실: 갑판 가운데 뒤쪽, 앞이 비스듬한 낮은 집 + 창 띠
        let cab = Entity()
        let cw = B * 1.1, ch = L * 0.055, cl = L * 0.3
        let cabin = ModelEntity(mesh: .generateBox(width: cw, height: ch, depth: cl, cornerRadius: ch * 0.3), materials: [hullM])
        cab.addChild(cabin)
        let win = ModelEntity(mesh: .generateBox(width: cw * 1.01, height: ch * 0.28, depth: cl * 0.7), materials: [winM])
        win.position = [0, ch * 0.08, 0]
        cab.addChild(win)
        cab.position = [0, sheer(0.35) + ch / 2, -L * 0.08]
        root.addChild(cab)
        // 선실 앞 바람막이 천(도저) + 선체 옆 둥근 창 + 갑판 둘레 난간 줄
        let dodger = ModelEntity(mesh: .generateBox(width: cw * 0.95, height: ch * 0.9, depth: cl * 0.22, cornerRadius: ch * 0.4), materials: [canvasM])
        dodger.position = [0, sheer(0.3) + ch * 1.1, -L * 0.08 - cl * 0.55]
        root.addChild(dodger)
        var dots = BKGeo(), rails = BKGeo()
        for side: Float in [-1, 1] {
            for k in 0..<3 {
                let t = 0.36 + Float(k) * 0.07
                dots.bulb(at: SIMD3<Float>(side * half(t) * 1.002, sheer(t) * 0.55, zAt(t)), r: L * 0.008)
            }
            var prev: SIMD3<Float>? = nil
            for k in 0...8 {
                let t = 0.08 + Float(k) / 8 * 0.8
                let p = SIMD3<Float>(side * half(t) * 0.96, sheer(t) + L * 0.045, zAt(t))
                if let q = prev { rails.stroke(q, p, width: L * 0.0015) }
                rails.stroke(p - SIMD3<Float>(0, L * 0.045, 0), p, width: L * 0.002)          // 난간 기둥
                prev = p
            }
        }
        if let e = dots.entity("yachtPorts", winM) { root.addChild(e) }
        if let e = rails.entity("yachtRails", wireM) { root.addChild(e) }
        // 돛대·붐
        let mastH = L * 1.25
        let mz = L * 0.08
        let deckY = sheer(0.58)
        let mast = ModelEntity(mesh: .generateCylinder(height: mastH, radius: L * 0.007), materials: [rigM])
        mast.position = [0, deckY + mastH / 2, mz]
        root.addChild(mast)
        let boomY = deckY + L * 0.13, boomL = L * 0.42
        let tack = Float.random(in: -0.35...0.35, using: &g)                // 바람 받는 쪽으로 돌린 붐
        let boomEnd = SIMD3<Float>(sin(tack) * boomL, boomY, mz - cos(tack) * boomL)
        var rig = BKGeo()
        rig.stroke(SIMD3<Float>(0, boomY, mz), boomEnd, width: L * 0.012)
        // 버팀줄: 뱃머리 → 돛대 꼭대기 → 고물
        let headT = SIMD3<Float>(0, deckY + mastH * 0.98, mz), bow = SIMD3<Float>(0, sheer(1), L / 2)
        var wires = BKGeo()
        wires.stroke(bow, headT, width: L * 0.003)
        wires.stroke(SIMD3<Float>(0, sheer(0), -L / 2), headT, width: L * 0.003)
        for side: Float in [-1, 1] { wires.stroke(SIMD3<Float>(side * half(0.58), deckY, mz), headT, width: L * 0.002) }   // 옆 버팀줄
        if let e = rig.entity("yachtRig", rigM) { root.addChild(e) }
        if let e = wires.entity("yachtWires", wireM) { root.addChild(e) }
        // 돛: 바람에 부푼 면 (가운데가 바깥으로 불룩) — 메인(돛대·붐 사이 세모), 지브(앞 버팀줄 쪽 세모)
        func sail(_ a: SIMD3<Float>, _ top: SIMD3<Float>, _ clew: SIMD3<Float>, belly: SIMD3<Float>) -> BKGeo {
            var s2 = BKGeo()
            let rows = 6
            for r in 0..<rows {
                let v0 = Float(r) / Float(rows), v1 = Float(r + 1) / Float(rows)
                // 아래 변(a→clew)에서 꼭대기로 좁아짐
                let l0 = a + (top - a) * v0, l1 = a + (top - a) * v1
                let e0 = clew + (top - clew) * v0, e1 = clew + (top - clew) * v1
                let w0: Float = (1 - v0) * 0.9, w1: Float = (1 - v1) * 0.9
                let c0: SIMD3<Float> = (l0 + e0) * Float(0.5), c1: SIMD3<Float> = (l1 + e1) * Float(0.5)
                let m0: SIMD3<Float> = c0 + belly * w0, m1: SIMD3<Float> = c1 + belly * w1
                s2.quad(l0, m0, m1, l1, .zero, .zero, .zero, .zero)
                s2.quad(m0, e0, e1, m1, .zero, .zero, .zero, .zero)
            }
            return s2
        }
        let side = SIMD3<Float>(cos(tack), 0, sin(tack)) * (tack >= 0 ? -1 : 1)
        let main = sail(SIMD3<Float>(0, boomY + 0.05, mz), SIMD3<Float>(0, deckY + mastH * 0.95, mz - L * 0.02), boomEnd + SIMD3<Float>(0, 0.05, 0),
                        belly: side * L * 0.06)
        let jA: SIMD3<Float> = bow + SIMD3<Float>(Float(0), L * Float(0.02), -L * Float(0.03))
        let jT: SIMD3<Float> = headT - SIMD3<Float>(Float(0), mastH * Float(0.18), -L * Float(0.01))
        let jx: Float = side.x * B * 0.9, jy: Float = deckY + L * 0.06, jz: Float = mz - L * 0.12
        let jib = sail(jA, jT, SIMD3<Float>(jx, jy, jz), belly: side * Float(L * 0.05))
        if let e = main.entity("yachtMain", sailM) { root.addChild(e) }
        if let e = jib.entity("yachtJib", sailM) { root.addChild(e) }
        // 돛 이음매 (가로 천 조각 선) — 실제 돛처럼
        var seams = BKGeo()
        let mainTop = SIMD3<Float>(0, deckY + mastH * 0.95, mz - L * 0.02), tackP = SIMD3<Float>(0, boomY + 0.05, mz)
        for k in 1..<6 {
            let v = Float(k) / 6
            let a2: SIMD3<Float> = tackP + (mainTop - tackP) * v
            let be2: SIMD3<Float> = boomEnd + SIMD3<Float>(0, 0.05, 0), bd2: SIMD3<Float> = (mainTop - boomEnd) * v
            let b2: SIMD3<Float> = be2 + bd2
            let bw2: Float = L * 0.06 * (1 - v) * 0.9
            let mc2: SIMD3<Float> = (a2 + b2) * Float(0.5)
            let m2: SIMD3<Float> = mc2 + side * bw2
            seams.stroke(a2 + side * 0.01, m2 + side * 0.012, width: L * 0.002)
            seams.stroke(m2 + side * 0.012, b2 + side * 0.01, width: L * 0.002)
        }
        if let e = seams.entity("yachtSeams", seamM) { root.addChild(e) }
        // 케치: 고물 쪽에 작은 돛대와 돛 하나 더
        if ketch {
            let mzz = -L * 0.32, mh = mastH * 0.55
            let mm = ModelEntity(mesh: .generateCylinder(height: mh, radius: L * 0.005), materials: [rigM])
            mm.position = [0, sheer(0.18) + mh / 2, mzz]
            root.addChild(mm)
            let mb = SIMD3<Float>(sin(tack) * L * 0.2, sheer(0.18) + L * 0.1, mzz - cos(tack) * L * 0.2)
            let miz = sail(SIMD3<Float>(0, sheer(0.18) + L * 0.1, mzz), SIMD3<Float>(0, sheer(0.18) + mh * 0.95, mzz), mb, belly: side * L * 0.035)
            if let e = miz.entity("yachtMizzen", sailM) { root.addChild(e) }
            var r2 = BKGeo()
            r2.stroke(SIMD3<Float>(0, sheer(0.18) + L * 0.1, mzz), mb, width: L * 0.008)
            if let e = r2.entity("yachtMizBoom", rigM) { root.addChild(e) }
        }
        if line {
            let mt = SIMD3<Float>(0, deckY + mastH * 0.95, mz - L * 0.02)
            for (p, q) in [(SIMD3<Float>(0, boomY + 0.05, mz), mt), (mt, boomEnd), (bow, headT - SIMD3<Float>(0, mastH * 0.18, -L * 0.01))] {
                lines.stroke(p, q, width: L * 0.005)
            }
            if let e = lines.entity("yachtLines", BKInk.line) { root.addChild(e) }
        }
        if night && !line {
            let top = ModelEntity(mesh: .generateSphere(radius: L * 0.018), materials: [UnlitMaterial(color: BKTex.color([1, 0.97, 0.9]))])
            top.position = headT + SIMD3<Float>(0, L * 0.02, 0)
            root.addChild(top)
            for (x, c) in [(Float(-1), SIMD3<Float>(1, 0.15, 0.1)), (1, SIMD3<Float>(0.2, 1, 0.35))] {
                let l = ModelEntity(mesh: .generateSphere(radius: L * 0.014), materials: [UnlitMaterial(color: BKTex.color(c))])
                l.position = [x * half(0.8), sheer(0.8) + L * 0.01, zAt(0.8)]
                root.addChild(l)
            }
        }
        return root
    }
}
