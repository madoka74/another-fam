import Foundation
import simd

/// 똥·오줌 자국이 놓이는 자리 — 하나뿐인 규칙 (0.14.65, 형선님 12/27 '여러번 잠자는 쿠션에는 대소변을 보지 않게 하라고 했는데 또 나왔네').
/// 전엔 팸이 직접 볼일 볼 때만 쉬는 곳을 피했고, 앱을 끈 동안 생긴 똥·저장된 자리로 되살린 똥·잠자리가 나중에 옮겨진 경우는 저마다 다른 코드가
/// 잠자리를 보지 않고 놓았음. 이제 자국을 놓거나 옮기는 모든 길이 place 를 지나고(PlaySession.addMessProp), 놓인 뒤에도 물건이나 자국의 자리가
/// 달라질 때마다 다시 봄(PlaySession.keepMessOff). 물건 이름·종·나이를 보지 않음 — 바닥 살림은 볼일 보는 곳(패드·화장실)만 빼고 모두 '자국 금지'
enum Mess {
    /// 바닥 살림 하나가 바닥에서 차지하는 네모 (놓인 방향대로)
    struct Area: Sendable {
        var c: SIMD2<Float>
        var ax: SIMD2<Float>
        var az: SIMD2<Float>
        var h: SIMD2<Float>
        init(c: SIMD2<Float>, ax: SIMD2<Float>, az: SIMD2<Float>, h: SIMD2<Float>) { self.c = c; self.ax = ax; self.az = az; self.h = h }
        init(c: SIMD2<Float>, yaw: Float, h: SIMD2<Float>) {
            self.init(c: c, ax: SIMD2<Float>(cos(yaw), -sin(yaw)), az: SIMD2<Float>(sin(yaw), cos(yaw)), h: h)
        }
        /// 네모 둘레까지 거리 (안이면 0)
        func dist(_ q: SIMD2<Float>) -> Float {
            let v = q - c
            let dx = max(0, abs(simd_dot(v, ax)) - h.x), dz = max(0, abs(simd_dot(v, az)) - h.y)
            return (dx * dx + dz * dz).squareRoot()
        }
    }

    /// 바닥 똥은 '보이는 것'이 맞는 수 (0.14.78). 저장된 수(count·by)가 공간에 보이는 똥(shown = 똥마다 주인)과 다르면 고친 값, 같으면 nil.
    /// 수만 남고 똥이 안 보이면 치울 길이 없어 폰이 계속 알리고, 다시 켤 때마다 되살아났을 것
    static func settle(count: Int, by: [String], shown: [String]) -> (count: Int, by: [String])? {
        count == shown.count ? nil : (shown.count, shown.filter { !$0.isEmpty })
    }

    /// 자국의 바닥 반지름 (웅덩이 7.5cm · 똥 3cm)
    static func radius(_ id: String) -> Float { id == "pee" ? 0.085 : 0.035 }

    /// 살림이 있는 구역 (0.14.81): 바닥 살림 어느 것에서든 이 거리 안. 그 밖(복도 끝·다른 방)의 똥은 치울 사람 눈에 띄지 않음
    static let homeR: Float = 2
    static func inHome(_ q: SIMD2<Float>, _ items: [Area]) -> Bool { items.isEmpty || items.contains { $0.dist(q) < homeR } }

    /// 0.14.81 (형선님 439 기록: 쿤스 똥 하나가 12/28 부터 내게서 6~7m 에 계속 남음): 남아 있던 똥이 치울 수 있는 자리인지 보고, 아니면 옮길 자리.
    /// 치울 수 있는 자리 = 지금 방에서 걸어서 닿고(reach) 살림이 있는 구역 안. 맞으면 nil (그 자리에 둠).
    /// 옮길 땐 그 똥에서 가장 가까운 살림 곁의 닿는 바닥. 마땅한 바닥이 없으면 nil (다음에 다시 봄)
    static func rescue(_ q: SIMD2<Float>, r: Float, items: [Area], rest: [Area], avoid: [Area] = [], others: [SIMD2<Float>] = [],
                       reach: (SIMD2<Float>) -> Bool, near: (SIMD2<Float>) -> Bool, open: (SIMD2<Float>) -> Bool) -> SIMD2<Float>? {
        if near(q) && inHome(q, items) { return nil }
        for a in items.sorted(by: { $0.dist(q) < $1.dist(q) }).prefix(8) {
            let w = place(a.c, r: r, rest: rest, avoid: avoid, others: others, keep: false, walk: reach, open: open)
            if reach(w) && open(w) && clear(w, r: r, rest) && inHome(w, items) { return w }
        }
        return nil
    }

    /// 이 자리(반지름 r)가 자국 금지 네모 어디에도 닿지 않나
    static func clear(_ q: SIMD2<Float>, r: Float, _ rest: [Area]) -> Bool {
        for a in rest where a.dist(q) < r { return false }
        return true
    }

    /// 자국을 놓을 자리. 돌려주는 자리는 어떤 경우에도 rest 에 닿지 않음.
    /// · keep: want 가 이미 정해진 자리(팸이 방금 본 자리·저장된 자리) — 쉬는 곳에 안 닿으면 그대로 둠. false 면 want 도 아래 1 의 조건으로 봄
    /// · 옮길 땐 가까운 데부터: 1) 걸을 수 있고 위가 트인 바닥(2.5m 안), 다른 자국·볼일 보는 곳(avoid)과도 안 겹침 → 2) 위가 트인 바닥
    ///   (방을 아직 덜 알아봤을 때) → 3) 1 을 6m 까지 → 4) 어디든 쉬는 곳 밖 (끝까지 넓혀 가므로 반드시 있음)
    static func place(_ want: SIMD2<Float>, r: Float, rest: [Area], avoid: [Area] = [], others: [SIMD2<Float>] = [], keep: Bool = true,
                      walk: (SIMD2<Float>) -> Bool, open: (SIMD2<Float>) -> Bool) -> SIMD2<Float> {
        if keep && clear(want, r: r, rest) { return want }
        let gap = r + 0.04                                                  // 옮길 땐 쉬는 곳에서 4cm 더 떨어지게
        func apart(_ q: SIMD2<Float>) -> Bool {
            for o in others where simd_distance(o, q) < 0.12 { return false }
            return clear(q, r: r + 0.02, avoid)
        }
        func good(_ q: SIMD2<Float>) -> Bool { clear(q, r: gap, rest) && apart(q) && walk(q) && open(q) }
        if let q = ring(want, 2.5, { good($0) }) { return q }
        if let q = ring(want, 1.5, { clear($0, r: gap, rest) && apart($0) && open($0) }) { return q }
        if let q = ring(want, 6, { good($0) }) { return q }
        // 모든 네모를 벗어나는 거리까지 넓히면 반드시 한 자리는 나옴
        var far: Float = 0
        for a in rest { far = max(far, simd_distance(a.c, want) + simd_length(a.h)) }
        far += gap + 0.2
        return ring(want, far, { clear($0, r: gap, rest) }) ?? (want + SIMD2<Float>(far, 0))
    }

    /// want 에서 6cm 씩(1.5m 밖은 12cm 씩) 넓혀 가며 처음 맞는 자리
    private static func ring(_ c: SIMD2<Float>, _ maxR: Float, _ ok: (SIMD2<Float>) -> Bool) -> SIMD2<Float>? {
        if ok(c) { return c }
        var d: Float = 0.06
        while d <= maxR + 0.12 {
            let step: Float = d < 1.5 ? 0.06 : 0.12
            let n = max(8, Int(2 * Float.pi * d / step))
            for i in 0..<n {
                let a = Float(i) / Float(n) * 2 * Float.pi
                let q = c + SIMD2<Float>(cos(a), sin(a)) * d
                if ok(q) { return q }
            }
            d += step
        }
        return nil
    }
}
