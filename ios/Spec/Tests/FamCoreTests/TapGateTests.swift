import XCTest
@testable import FamCore

/// 0.14.27 탭(메뉴)과 쓰다듬기 가르기 — 형선님 '곁에 다른 팸이 있으면 보고 탭해도 메뉴가 안 뜸' + '쓰다듬다 메뉴가 뜨면 안 됨'
final class TapGateTests: XCTestCase {
    /// 바라보고 집은 탭: 손은 몸 곁, 0.2초 전에 엄지·검지를 모음, 탭 자리와 30cm
    private func lookPinch() -> TapGate.Input {
        var i = TapGate.Input()
        i.sinceHandSeen = 0; i.sincePinch = 0.2; i.pinchToTap = 0.3
        return i
    }

    func testTapOpensWithOtherPetRightNextToHand() {
        var i = lookPinch()
        i.sinceHandNearOther = 0          // 손 바로 곁(몸 상자 안)에 다른 팸
        XCTAssertEqual(TapGate.decide(i), .open, "다른 팸이 손 곁에 있어도, 보고 집은 팸의 메뉴는 떠야 함")
    }

    func testTapOpensWithNoHandsSeen() {
        var i = TapGate.Input()
        i.sinceHandNearOther = 0.1
        XCTAssertEqual(TapGate.decide(i), .open)
    }

    func testPettingNeverOpens() {
        var i = lookPinch(); i.touchingTapped = true
        XCTAssertNotEqual(TapGate.decide(i), .open, "쓰다듬는 중")
        i = lookPinch(); i.sinceTouchTapped = 0.5
        XCTAssertNotEqual(TapGate.decide(i), .open, "막 쓰다듬음")
        i = lookPinch(); i.sinceHandNearTapped = 0.3
        XCTAssertNotEqual(TapGate.decide(i), .open, "손이 그 팸 몸에 닿아 있었음")
        i = lookPinch(); i.fingerOnTapPoint = true
        XCTAssertNotEqual(TapGate.decide(i), .open, "탭 자리에 손가락")
        i = lookPinch(); i.sincePinch = 2
        XCTAssertNotEqual(TapGate.decide(i), .open, "엄지·검지를 모으지 않은 닿음")
        i = lookPinch(); i.pinchToTap = 0.02
        XCTAssertNotEqual(TapGate.decide(i), .open, "털을 직접 집음")
    }

    /// 다른 팸을 쓰다듬는 동안(그 팸에 손이 닿음) 보고 있던 팸을 탭 — 뜸. 쓰다듬는 팸 자체로 온 탭은 안 뜸
    func testPettingOneTappingAnother() {
        var i = lookPinch(); i.sinceHandNearOther = 0
        XCTAssertEqual(TapGate.decide(i), .open)
        i.sinceHandNearTapped = 0
        XCTAssertEqual(TapGate.decide(i), .handNear)
    }
}
