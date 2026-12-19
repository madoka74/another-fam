import Foundation

/// 0.14.27 팸을 바라보고 집어(탭) 메뉴 카드를 띄울지 — 쓰다듬기와 가르는 규칙 (앱 PlaySession.tapDog 이 쓰고, 자동 검사 TapGateTests 가 같은 함수를 검사함).
///
/// 형선님 (12/19): '팸이 하나라도 바로 근처에 있으면, 다른 팸을 가운데 두고 보며 탭해도 메뉴가 안 뜸 — 쓰다듬기와 탭은 완전히 다른데'.
/// 원인: 0.10.15 의 '손이 팸 몸 상자 안에 들어왔던 뒤 0.8초는 탭을 받지 않음'이 **어느 팸이든** 손 곁에 있으면 모든 팸의 탭을 막았음.
/// 내 곁(무릎·발치·소파 옆)에 팸이 있으면 손을 내리고 집는 동안 손이 늘 그 팸 몸 상자 안에 있어, 다른 팸을 보고 집어도 늘 버려졌음.
/// 이제 그 막음은 **탭한 그 팸** 몸에 손이 닿았던 때만. 쓰다듬기를 거르는 나머지 규칙(0.10.7~0.10.15)은 그대로:
/// ① 탭한 팸을 지금 만지고 있거나 1.2초 안에 만졌음 ② 손이 탭한 팸 몸 상자 안에 들어왔던 뒤 0.8초 ③ 탭 자리에 손가락·손바닥이 닿아 있음(직접 만짐)
/// ④ 손이 보이는데 탭 직전 0.5초 안에 엄지·검지를 모으지 않았음 ⑤ 모은 자리(집은 자리)가 탭 자리 5cm 안(털을 직접 집음)
enum TapGate {
    struct Input: Sendable {
        var touchingTapped = false          // 탭한 팸을 지금 만지는 중
        var sinceTouchTapped: Double = 99   // 탭한 팸을 마지막으로 만진 뒤 (초)
        var sinceHandNearTapped: Double = 99   // 손이 탭한 팸 몸 상자(털 + 3cm) 안에 있었던 뒤 (초)
        var sinceHandNearOther: Double = 99    // 손이 다른 팸 몸 상자 안에 있었던 뒤 (초) — 판단에 쓰지 않음 (검사가 이것이 막지 않는지 봄)
        var fingerOnTapPoint = false        // 탭 자리에 손가락·손바닥이 닿아 있음
        var sinceHandSeen: Double = 99      // 손이 보인 뒤 (초)
        var sincePinch: Double = 99         // 엄지·검지를 모은 뒤 (초)
        var pinchToTap: Float = 1           // 모은 자리와 탭 자리 사이 (m)
        init() {}
    }
    enum Verdict: String, Sendable { case open, touching, recentTouch, handNear, direct, noPinch, furPinch }

    static func decide(_ i: Input) -> Verdict {
        if i.touchingTapped { return .touching }
        if i.sinceTouchTapped < 1.2 { return .recentTouch }
        if i.sinceHandNearTapped < 0.8 { return .handNear }
        if i.fingerOnTapPoint { return .direct }
        if i.sinceHandSeen < 1.0 {
            if i.sincePinch >= 0.5 { return .noPinch }
            if i.pinchToTap < 0.05 { return .furPinch }
        }
        return .open
    }

    static func why(_ v: Verdict) -> String {
        switch v {
        case .open: return "메뉴 뜸"
        case .touching: return "그 팸을 만지는 중"
        case .recentTouch: return "그 팸을 1.2초 안에 만짐"
        case .handNear: return "손이 그 팸 몸에 닿아 있었음(0.8초 안)"
        case .direct: return "탭 자리에 손가락이 닿음(직접 만짐)"
        case .noPinch: return "집기(엄지·검지 모음) 없이 온 탭"
        case .furPinch: return "털을 직접 집음"
        }
    }
}
