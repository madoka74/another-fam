import SwiftUI
import UIKit

/// 0.14.59 아이폰 넘기기 재기 (CI '아이폰 넘기기 재기' .github/workflows/pager.yml 이 시뮬레이터에서 실행 인자 `-afPager <팸 수>` 로 켬).
/// 인자가 없으면(기기·TestFlight 는 늘) 아무것도 하지 않음. 손가락이 닿은 때·첫 움직임·손 뗀 때·넘김 끝, 화면 사이가 벌어진 곳,
/// 메인 스레드가 쉬지 못한 토막을 Documents/pager.log 에 적음 → tools/pager_report.py 가 표로
@MainActor enum PagerProbe {
    nonisolated static let count: Int = {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-afPager"), i + 1 < a.count else { return 0 }
        return Int(a[i + 1]) ?? 0
    }()
    nonisolated static var on: Bool { count > 0 }
    static var now: Double { on ? CACurrentMediaTime() : 0 }

    private static var file: FileHandle?
    private static var clock: Clock?
    private static var buf = ""
    private static var bodies = 0

    static func mark(_ s: String) { if on { line(CACurrentMediaTime(), s) } }
    static func drag(_ x: CGFloat) { if on { line(CACurrentMediaTime(), "x \(Int(x))") } }
    static func body() { if on { bodies += 1 } }
    /// 걸린 시간 (4ms 넘을 때만)
    static func span(_ s: String, _ t0: Double) {
        guard on else { return }
        let t = CACurrentMediaTime()
        if t - t0 > 0.004 { line(t0, "span \(s) \(Int((t - t0) * 1000))") }
    }
    static func line(_ t: Double, _ s: String) { buf += String(format: "%.4f %@\n", t, s) }

    /// 본보기 팸 (여섯 종을 차례로)
    static func fill(_ m: PhoneModel) async {
        guard file == nil else { return }
        start()
        let now = Date().timeIntervalSince1970
        let six: [(String, String, Double)] = [("maltese", "도카", 400), ("cocker", "깨몽", 160), ("dachshund", "소시", 90),
                                               ("persian_chinchilla", "타샤", 280), ("siamese", "은비", 120), ("bengal", "호두", 60)]
        var f = Family()
        f.pets = six.prefix(count).map { s, n, days in
            var p = PetState()
            p.species = s; p.name = n
            p.born = now - days / p.breed.rate * 86400
            p.lastSim = now - 1800
            return p
        }
        f.active = f.pets[0].id
        m.sel = f.active
        let fam = f
        // 앱을 열 때와 1분마다 하던 셈이 얼마나 걸리는지 (전엔 메인 스레드에서)
        let ms = await Task.detached(priority: .userInitiated) { () -> Int in
            let t = CACurrentMediaTime()
            _ = PhoneModel.plan(fam, [], now, false)
            return Int((CACurrentMediaTime() - t) * 1000)
        }.value
        mark("plan \(ms)")
        await m.reckon(fam)
    }

    private static func start() {
        guard file == nil, let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let u = dir.appendingPathComponent("pager.log")
        FileManager.default.createFile(atPath: u.path, contents: nil)
        file = try? FileHandle(forWritingTo: u)
        clock = Clock()
        mark("start \(count)")
        // 메인 스레드가 쉬지 못한 토막 (17ms 넘게)
        var woke = CACurrentMediaTime()
        CFRunLoopAddObserver(CFRunLoopGetMain(), CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, -9_000_000) { _, _ in
            woke = CACurrentMediaTime()
        }, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 9_000_000) { _, _ in
            let t = CACurrentMediaTime()
            if t - woke > 0.017 { MainActor.assumeIsolated { line(woke, "busy \(Int((t - woke) * 1000))") } }
        }, .commonModes)
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            for s in UIApplication.shared.connectedScenes {
                for w in (s as? UIWindowScene)?.windows ?? [] { w.addGestureRecognizer(Finger()) }
            }
            while true {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                var use = task_vm_info_data_t()
                var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
                _ = withUnsafeMutablePointer(to: &use) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
                mark("mem \(use.phys_footprint / 1_048_576) body \(bodies)")
                bodies = 0
                if let d = buf.data(using: .utf8) { buf = ""; try? file?.write(contentsOf: d) }
            }
        }
    }

    private final class Clock: NSObject {
        var last = 0.0
        override init() {
            super.init()
            CADisplayLink(target: self, selector: #selector(tick)).add(to: .main, forMode: .common)
        }
        @objc func tick(_ l: CADisplayLink) {
            let t = CACurrentMediaTime()
            MainActor.assumeIsolated { PagerProbe.line(t, "f") }
        }
    }

    /// 손가락이 실제로 닿은 때 (다른 제스처를 막지 않음)
    private final class Finger: UIGestureRecognizer, UIGestureRecognizerDelegate {
        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
            delegate = self
        }
        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }
        override func canPrevent(_ r: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by r: UIGestureRecognizer) -> Bool { false }
        private func say(_ k: String, _ ts: Set<UITouch>, _ e: UIEvent) {
            guard let q = ts.first else { return }
            PagerProbe.line(e.timestamp, "\(k) \(Int(q.location(in: nil).x)) \(Int((CACurrentMediaTime() - e.timestamp) * 1000))")
        }
        override func touchesBegan(_ ts: Set<UITouch>, with e: UIEvent) { say("down", ts, e) }
        override func touchesMoved(_ ts: Set<UITouch>, with e: UIEvent) { say("move", ts, e) }
        override func touchesEnded(_ ts: Set<UITouch>, with e: UIEvent) { say("up", ts, e); state = .failed }
        override func touchesCancelled(_ ts: Set<UITouch>, with e: UIEvent) { say("up", ts, e); state = .failed }
    }
}
