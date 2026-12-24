import Foundation

/// 먹고 마시기 공통 규칙 (0.14.47, 형선님 12/25 4번 '제 물그릇에서 마셔도 분수 물이 줄어듦') — 입이 닿은 그릇만 줄어듦. 모든 종·모든 그릇 같음
enum Feed {
    /// 설 자리(그릇 가운데에서 stand)에서 이만큼까지는 고개를 숙이며 조금씩 당겨 입을 맞춤 (걷기의 닿음 5cm + 길 끝 어긋남 12cm)
    static let slack: Float = 0.17
    /// 몸 가운데가 그릇 가운데에서 d 떨어져 있을 때 그 그릇에서 먹고 마실 수 있는지
    static func reaches(_ d: Float, stand: Float) -> Bool { d <= stand + slack }
    /// 앱을 안 켠 동안 한 번에 마시는 양 (그릇 기준): 물 게이지 0.6 이 그릇의 0.34. 목마른 만큼만, 남은 만큼만.
    /// 전엔 얼마나 목마르든 0.34 를 비워, 물 60% 인 고양이도 마신 것보다 많이 줄였음
    static func sip(water: Float, left: Float) -> Float { min(left, 0.34 * min(1, max(0, (1 - water) / 0.6))) }
}
