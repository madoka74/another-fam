import Foundation
import UserNotifications
import CloudKit

/// 0.14.80 방문 알림 (형선님 12/29 '마지막에 패드랑 모래랑 다 새로 바꾸고 나왔는데 1시간 정도 후에 폰으로 모래 교체하라고 알림이 왔어').
/// 비전에 들어가고 나올 때 클라우드킷이 보이는 알림을 하나 보냄 (Cloud.swift 의 Visit 구역). 조용한 푸시와 달리 iOS 가 미루지 않고, 폰 앱이 꺼져 있어도
/// (밀어서 끔 포함) 이 확장이 먼저 돎 → 옛 소식으로 걸어 둔 알림을 새 소식으로 다시 맞춤. 셈과 거는 코드는 폰 앱과 같은 파일.
/// 화면엔 소리·화면 켜짐 없는 한 줄만 남기고(passive), 늘 하나만 둠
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
        Task { @MainActor in
            c.body = await NotificationService.rearm()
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
        if let d, let c { d(c) }
    }

    @MainActor private static func rearm() async -> String {
        let kv = NSUbiquitousKeyValueStore.default
        kv.synchronize()
        let now = Date().timeIntervalSince1970
        let data = await CloudSync.pull()
        guard let data, let fam = Forecast.pick(cloud: Family.decode(data), kv: CloudPet.pull())?.fam else {
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            AlertLog.line("방문 알림 옴 · 새 소식을 못 읽어 옛 예약을 모두 지움", now: now)
            return "비전 소식을 받는 중이에요"
        }
        let asks = SitterBox.pending(fam)
        AlertLog.news(fam, from: "방문 알림", now: now)
        await AlertArm.tidy(fam, asks, now)
        await AlertArm.set(Forecast.alerts(fam, asks, now, kv.bool(forKey: Forecast.nightKey)), fam, from: "방문 알림", now: now)
        return fam.open || fam.pets.contains { $0.together } ? "비전에서 함께하는 동안 알림을 쉬어요" : "비전에서 돌본 대로 알림을 맞췄어요"
    }
}

/// 이 확장은 읽기만 함 (Cloud.swift 는 앱에서만 쓸 수 있는 기능이 있어 넣지 않음 — 이름표는 거기와 같아야 함)
enum CloudSync {
    static func push(_ f: Family, data: Foundation.Data, force: Bool = false) {}

    static func pull() async -> Foundation.Data? {
        let zone = CKRecordZone.ID(zoneName: "Pet", ownerName: CKCurrentUserDefaultName)
        let db = CKContainer(identifier: "iCloud.com.blankishworks.another-fam").privateCloudDatabase
        for _ in 0..<2 {
            if let rec = try? await db.record(for: CKRecord.ID(recordName: "pet", zoneID: zone)) { return rec["state"] as? Foundation.Data }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        return nil
    }
}
