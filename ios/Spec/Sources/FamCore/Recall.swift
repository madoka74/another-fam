import Foundation

/// 0.14.7 '이리와' 부르기 · 툭툭 부르기 — 부른 팸이 올지 말지 (계산만 여기 두어 자동 검사가 같은 함수를 검사함, 앱 Dog.recall · Dog.patCall 이 씀).
///
/// 형선님 시나리오 (2026-12-14):
/// · 부르기: 이름을 부르면 그 팸, 안 부르면 화면 가운데에 가장 가까운 팸. 부르면 상태(기운·애정)·종(강아지/고양이, 말티즈/코카)·나와 친한 정도에
///   따라 확률로 다가옴 — 그 와중에도 늘 무작위. 무조건은 없음.
/// · 툭툭: 곁을 손바닥으로 툭툭 치면 가능하면 그 자리로 오려고 함 (부르기보다 잘 옴). 자리가 소파·스툴처럼 올라설 면이면 그 위로,
///   좁아서 못 오른다고 보면 무릎으로 오를 수도 있음 (자리 고르기는 앱 Dog.patGo).
///
/// 결과 넷: 끝까지 옴 · 반쯤 와서 멈춰 봄 · 돌아보기만 함(갸웃) · 귀만 쫑긋.
struct Recall {
    enum Breed: Sendable { case maltese, cocker, cat }
    /// 하던 일: free 쉬기·돌아다니기·구경·조르기 / light 놀기·냄새·사냥·긁기·손 냄새·높은 곳에서 쉼 / hard 자기·먹기·볼일·안김·떨어짐·이끌기·쓰다듬기·산책 따라걷기
    enum Busy: Sendable { case free, light, hard }
    enum Result: Sendable, Equatable { case ignore, look, partway, come }

    struct State: Sendable {
        var breed: Breed
        var energy: Float               // 기운 0~1
        var love: Float                 // 애정(사랑 게이지) 0~1
        var bond: Float                 // 나와 친한 정도 0~1
        var mood: Float = 0.6           // 기분 0~1
        var young = false               // 청소년기까지 — 금방 딴 데 정신이 팔림
        var senior = false              // 노견·노묘 — 덜 움직임
        var busy: Busy = .free
        var dist: Float = 2             // 부른 곳(나 또는 두드린 자리)까지 m
        var again = false               // 12초 안에 다시 부름
        var named = false               // 이름을 불렀음 (자기를 부른 줄 앎)
        var patted = false              // 손바닥으로 곁을 툭툭
        var nature: Float = 0.5         // 팸마다 타고난 몫 0~1
        var people: Float = 1           // 0.14.16 종마다 사람 좋아하는 정도 (Breed.people — 샴 1.5, 다른 종 1). 종 기본 확률에 곱함
    }

    static let lo: Float = 0.03, hi: Float = 0.95

    /// 다가올 확률 (끝까지 오거나 반쯤 옴). 하던 일 hard 면 0, 아니면 늘 3~95% — 무조건은 없음
    static func chance(_ s: State) -> Float {
        if s.busy == .hard { return 0 }
        let bond = min(1, max(0, s.bond)), love = min(1, max(0, s.love))
        var p: Float
        switch s.breed {
        case .maltese: p = 0.30 + 0.30 * bond + 0.20 * love      // 사람 곁을 좋아하는 작은 반려견
        case .cocker:  p = 0.24 + 0.32 * bond + 0.16 * love      // 사람을 좋아하지만 코·호기심이 앞섬
        case .cat:     p = 0.06 + 0.30 * bond + 0.18 * love      // 마음 내킬 때
        }
        p *= min(2, max(0.3, s.people))                         // 0.14.16 사람을 따르는 종(샴)은 더 잘 옴 — 다른 종은 1 이라 그대로
        if s.patted { p += s.breed == .cat ? 0.16 : 0.12 }      // 손짓(자리)까지 보이면 더 잘 옴 — 고양이는 '여기 자리 있어'에 더 끌림
        if s.named { p += 0.05 }
        if s.again { p += s.breed == .cat ? 0.10 : 0.15 }
        p *= 0.3 + 0.7 * min(1, max(0, s.energy) / 0.5)         // 지치면 덜 옴 (기운 50% 위면 그대로, 0 이면 30%)
        p *= 0.75 + 0.5 * min(1, max(0, s.mood))                // 기분 0.75~1.25배
        if s.busy == .light { p *= s.breed == .cocker ? 0.5 : (s.breed == .cat ? 0.55 : 0.65) }
        if s.young { p *= 0.9 }
        if s.senior { p *= 0.85 }
        if s.dist > 3 { p *= max(0.6, 1 - 0.08 * (s.dist - 3)) }
        p *= 0.9 + 0.2 * min(1, max(0, s.nature))
        return min(hi, max(lo, p))
    }

    /// 오기로 한 것 가운데 반쯤 오다 멈춰 쳐다보는 몫
    static func partwayShare(_ s: State) -> Float {
        var q: Float = s.breed == .cat ? 0.35 : (s.breed == .cocker ? 0.25 : 0.15)
        if s.young { q += 0.1 }
        if s.patted { q *= 0.6 }
        if s.again { q *= 0.6 }
        q += 0.25 * max(0, 0.45 - s.love) / 0.45                // 애정이 모자라면 멀찍이
        return min(0.6, max(0.05, q))
    }

    /// 안 오기로 했을 때 돌아보기라도 할 몫 (나머지는 귀만 쫑긋)
    static func lookShare(_ s: State) -> Float { s.breed == .cat ? 0.45 : 0.7 }

    /// roll, roll2: 0..<1 무작위
    static func decide(_ s: State, roll: Float, roll2: Float) -> Result {
        if s.busy == .hard { return .ignore }
        if roll < chance(s) { return roll2 < partwayShare(s) ? .partway : .come }
        return roll2 < lookShare(s) ? .look : .ignore
    }

    /// 반쯤 올 때 부른 곳에서 멈출 거리: 지금 거리의 35~65% 만큼 다가오고, 적어도 0.9m 떨어져 멈춤
    static func partwayStop(dist: Float, roll: Float) -> Float {
        let k = 0.35 + 0.3 * min(1, max(0, roll))
        return max(0.9, dist * (1 - k))
    }

    /// 들은 말이 부르는 말인지 ('이리와'·'이리 와'·'일루 와'·'이리 온'·'여기 와' — 이름이 붙어도)
    static func isCall(_ w: String) -> Bool {
        let t = w.replacingOccurrences(of: " ", with: "")
        return ["이리와", "이리온", "일루와", "일로와", "여기와", "이리로와"].contains { t.contains($0) }
    }
}
