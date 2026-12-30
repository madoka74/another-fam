import Foundation
import UserNotifications

/// 0.14.80 방문 알림 (형선님 12/29 '마지막에 패드랑 모래랑 다 새로 바꾸고 나왔는데 1시간 정도 후에 폰으로 모래 교체하라고 알림이 왔어').
/// 비전에 들어가고 나올 때 클라우드킷이 보이는 알림을 하나 보냄 (Cloud.swift 의 VisitIn·VisitOut 구역). 조용한 푸시와 달리 iOS 가 미루지 않고, 폰 앱이 꺼져 있어도
/// (밀어서 끔 포함) 이 확장이 먼저 돎 → 들어갈 때는 걸어 둔 알림을 쉬고, 나올 때는 새 소식(키-값)으로 다시 맞춤. 셈과 거는 코드는 폰 앱과 같은 파일.
/// 0.14.82: 그 줄은 소리·화면 켜짐 없이(passive) 넘기고, 뜨는 대로 스스로 지움 (finish)
final class NotificationService: UNNotificationServiceExtension {
    private var done: ((UNNotificationContent) -> Void)?
    private var content: UNMutableNotificationContent?
    private let lock = NSLock()

    override func didReceive(_ request: UNNotificationRequest, withContentHandler handler: @escaping (UNNotificationContent) -> Void) {
        done = handler
        let c = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        c.sound = nil
        c.interruptionLevel = .passive
        c.relevanceScore = 0
        c.threadIdentifier = "visit"
        c.userInfo["kind"] = "visit"
        content = c
        AlertLog.side = ".visit"
        // 들어감: 곧 돌볼 테니 걸어 둔 것을 모두 지움. 나옴: 돌본 뒤의 소식으로 다시 맞춤
        let out = request.content.body == VisitText.out
        Task { @MainActor in
            if out { c.body = await NotificationService.rearm() }
            else {
                UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
                AlertLog.line("방문 알림 옴 · 비전에 들어감 → 예약을 모두 쉼", now: Date().timeIntervalSince1970)
                AlertLog.cleared(Date().timeIntervalSince1970)
                await NotificationService.dropOldVisits()
            }
            finish()
        }
    }

    /// 시간이 다 됨: 새 소식을 못 읽음 — 옛 예약은 틀렸을 수 있으니 모두 지움 (폰 앱이 깨어나면 다시 걺)
    override func serviceExtensionTimeWillExpire() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        finish()
    }

    private func finish() {
        lock.lock()
        let d = done, c = content
        done = nil
        lock.unlock()
        guard let d, let c else { return }
        // 0.14.82: 넘긴 뒤에도 잠깐 멈추지 않게 시간을 빌려(확장에 허락된 방법) 뜬 줄을 바로 지움. 시간을 못 빌려도 넘기는 것은 늘 함
        let began = DispatchSemaphore(value: 0), over = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "af.visit.hide") { expired in
            began.signal()
            if expired { over.signal() } else { _ = over.wait(timeout: .now() + 12) }
        }
        _ = began.wait(timeout: .now() + 0.5)
        // 이 줄 뒤에 지움/못 지움이 없으면, 넘기자마자 iOS 가 확장을 멈춘 것
        AlertLog.line("방문 알림 줄 넘김", now: Date().timeIntervalSince1970)
        NSUbiquitousKeyValueStore.default.synchronize()
        d(c)
        Task.detached {
            let s = await AlertArm.hideVisits(for: 8)
            await MainActor.run { AlertLog.line(s.map { String(format: "방문 알림 줄 지움 (뜬 뒤 %.1f초)", $0) } ?? "방문 알림 줄을 못 지움 (8초 안에 안 보임)", now: Date().timeIntervalSince1970); NSUbiquitousKeyValueStore.default.synchronize() }
            over.signal()
        }
    }

    @MainActor private static func dropOldVisits() async {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: await center.deliveredNotifications().filter { AlertArm.isVisit($0.request.content) }.map(\.request.identifier))
    }

    /// 키-값 저장소에 나온 뒤 소식이 올 때까지 기다림 (22초까지 — 확장에 주어진 때는 30초). 끝내 안 오면 옛 예약을 모두 지움
    @MainActor private static func rearm() async -> String {
        let kv = NSUbiquitousKeyValueStore.default
        let t0 = Date().timeIntervalSince1970
        var fam: Family?
        while Date().timeIntervalSince1970 - t0 < 22 {
            kv.synchronize()
            if let f = CloudPet.pull(), VisitText.fresh(f, now: t0) { fam = f; break }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        let now = Date().timeIntervalSince1970
        guard let fam else {
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            AlertLog.line("방문 알림 옴 · 나온 뒤 소식을 못 읽어 옛 예약을 모두 지움", now: now)
            AlertLog.cleared(now)
            await dropOldVisits()
            return VisitText.out
        }
        let asks = SitterBox.pending(fam)
        AlertLog.news(fam, from: "방문 알림(\(Int(now - t0))초)", now: now)
        await AlertArm.tidy(fam, asks, now)
        await AlertArm.set(Forecast.alerts(fam, asks, now, kv.bool(forKey: Forecast.nightKey)), fam, from: "방문 알림", now: now)
        return VisitText.done
    }
}

/// Sim.swift 가 부르는 이름만 (이 확장은 올리지 않음)
enum CloudSync {
    static func push(_ f: Family, data: Foundation.Data, force: Bool = false) {}
}
