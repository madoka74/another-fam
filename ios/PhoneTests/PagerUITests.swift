import XCTest

/// 0.14.60 아이폰 넘기기 재기: 진짜 손가락 끌기로 넘기고(아래 고리 칸), 이름표도 누름. 시간은 앱(PagerProbe)이 적음
final class PagerUITests: XCTestCase {
    func testPager() {
        let app = XCUIApplication()
        let n = ProcessInfo.processInfo.environment["PAGER_PETS"] ?? "6"
        app.launchArguments = ["-afPager", n]
        app.launch()
        sleep(8)
        func swipe(_ dir: CGFloat, _ v: XCUIGestureVelocity, _ far: CGFloat = 0.30) {
            let y: CGFloat = 0.86
            let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5 - dir * far, dy: y)), b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5 + dir * far, dy: y))
            a.press(forDuration: 0.01, thenDragTo: b, withVelocity: v, thenHoldForDuration: 0)
        }
        if n == "1" { swipe(-1, .default); sleep(1); return }
        for _ in 0..<7 { swipe(-1, .default); usleep(1_500_000) }           // 한 바퀴 + 하나 (처음 넘길 때)
        for _ in 0..<4 { swipe(-1, .fast) }                                  // 이어서 빨리
        for _ in 0..<4 { swipe(1, .fast) }
        usleep(1_000_000)
        swipe(-1, .slow); usleep(1_000_000)                                  // 천천히
        swipe(1, .slow, 0.08); usleep(1_000_000)                             // 조금만 밀었다 놓기 (제자리)
        for name in ["도카", "깨몽", "소시", "타샤"].prefix(Int(n) ?? 4) {
            let b = app.buttons[name]
            if b.exists, b.isHittable { b.tap(); usleep(1_200_000) }
        }
        sleep(2)
    }
}
