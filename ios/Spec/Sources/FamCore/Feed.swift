import Foundation

/// 먹고 마시기 공통 규칙 (0.14.48, 형선님 12/25 4번 '제 물그릇에서 마셔도 분수 물이 줄어듦') — 입이 닿은 그릇만 줄어듦. 모든 종·모든 그릇 같음
enum Feed {
    /// 설 자리(그릇 가운데에서 stand)에서 이만큼까지는 고개를 숙이며 조금씩 당겨 입을 맞춤 (걷기의 닿음 5cm + 길 끝 어긋남 12cm)
    static let slack: Float = 0.17
    /// 몸 가운데가 그릇 가운데에서 d 떨어져 있을 때 그 그릇에서 먹고 마실 수 있는지
    static func reaches(_ d: Float, stand: Float) -> Bool { d <= stand + slack }
    /// 길이 끝난 곳을 '도착'으로 볼지 — 모든 걸음 공통. d 목표까지 남은 거리, short 목표 자리가 막혀 가장 가까운 빈 칸에서 끝난 길.
    /// 정확한 자리에 서야 하는 일(reach 8cm 까지: 그릇·패드·화장실·간식·잠자리·뛰어오를 자리·스크래처…)은 25cm 까지만,
    /// 근처면 되는 일(사람·돌아다니기·장난감 쪽으로)은 1.4m 까지. 전엔 모두 1.4m 라, 멀리 선 채 물건을 쓰는 것으로 칠 수 있었음
    static func arrived(_ d: Float, reach: Float, short: Bool) -> Bool {
        d <= reach + 0.12 || (short && d < (reach <= 0.08 ? reach + 0.25 : 1.4))
    }
    /// 앱을 안 켠 동안 한 번에 마시는 양 (그릇 기준): 물 게이지 0.6 이 그릇의 0.34. 목마른 만큼만, 남은 만큼만.
    /// 전엔 얼마나 목마르든 0.34 를 비워, 물 60% 인 고양이도 마신 것보다 많이 줄였음
    static func sip(water: Float, left: Float) -> Float { min(left, 0.34 * min(1, max(0, (1 - water) / 0.6))) }
}
