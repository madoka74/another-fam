import Foundation
import CloudKit
import UIKit

/// 비전 앱 → 아이폰 앱 '바로' 알리기 (0.8.0).
/// 키-값 저장소(CloudPet)는 아이폰 앱이 켜져 있을 때만 읽혀서, 비전에서 밥을 준 뒤에도 아이폰은 예전 예약대로 '배고파해요'를 울렸음.
/// 비전 앱이 상태를 클라우드킷(개인 데이터베이스의 전용 구역)에 올리면, 아이폰 앱은 그 구역 구독으로 '조용한 푸시'를 받아
/// 백그라운드에서 깨어나 새 상태로 알림을 다시 맞춤. 서버 없음 (애플 아이클라우드만)
enum CloudSync {
    static let containerID = "iCloud.com.blankishworks.another-fam"
    static let zoneID = CKRecordZone.ID(zoneName: "Pet", ownerName: CKCurrentUserDefaultName)
    static let recordID = CKRecord.ID(recordName: "pet", zoneID: zoneID)
    static let subID = "pet-changes"
    /// 0.14.38 화면 찍기(시뮬레이터, 서명 없는 빌드 — 아이클라우드 권한이 없어 클라우드킷을 부르면 앱이 멈춤)일 때는 올리지 않음
    static let screens = ProcessInfo.processInfo.arguments.contains("-afScreens")

    private static var db: CKDatabase { CKContainer(identifier: containerID).privateCloudDatabase }
    nonisolated(unsafe) private static var zoneReady = false
    nonisolated(unsafe) private static var lastPush: Double = 0
    nonisolated(unsafe) private static var lastSig = ""
    nonisolated(unsafe) private static var count = 0
    nonisolated(unsafe) private static var lastBusy = false

    private static func ensureZone() async -> Bool {
        if zoneReady { return true }
        do {
            _ = try await db.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
            zoneReady = true
        } catch { return false }
        return true
    }

    /// 비전 앱: 알림에 영향을 주는 값이 바뀌었거나(10초 간격) 5분이 지났거나 force(공간을 닫을 때)면 올림
    /// 0.10.15: 가족(여러 팸) 전체를 올림 — 어느 팸이든 알림에 영향을 주는 값이 바뀌면
    static func push(_ f: Family, data: Foundation.Data, force: Bool = false) {
        if screens { return }
        let r = { (x: Float) in Int((x * 10).rounded()) }
        let sig = f.pets.map { p in
            "\(p.id.prefix(4))\(r(p.food))\(r(p.water))\(r(p.fun))\(r(p.love))\(r(p.potty))\(p.poops)\(p.asleep)\(r(p.bottle))\(p.together)\(r(p.foodBowl))\(r(p.waterBowl))"
        }.joined(separator: "|")
            // 0.14.31 (형선님 12/20 '알림 동기화가 잘 안 됨'): 가족 살림(패드·모래·바닥 똥·뜯긴 패드·흐르는 물)도 — 전엔 팸 값만 봐서, 비전에서
            // 패드를 갈거나 모래를 붓거나 똥을 치워도 5분(또는 공간을 닫을 때)까지 아이폰에 올라가지 않아, 폰이 이미 치운 것을 알렸음
            + (f.open ? "*" : "") + "#\(f.home.padUses)\(f.home.padTears)\(f.home.litterUses)\(f.home.poops)\(r(f.home.fountain))"
        let now = Date().timeIntervalSince1970
        let changed = sig != lastSig
        guard force || (changed && now - lastPush > 10) || now - lastPush > 300 else { return }
        lastPush = now
        lastSig = sig
        count += 1
        let no = count
        // 0.14.80 방문 알림: 비전을 쓰기 시작함·그만둠이 바뀐 소식이면 폰에 보이는 알림도 (폰 앱이 꺼져 있어도 옛 예약을 바꾸게)
        let busy = f.open || f.pets.contains { $0.together }
        let visit = busy != lastBusy
        lastBusy = busy
        Task.detached(priority: force ? .userInitiated : .utility) {
            // 공간을 닫거나 앱이 뒤로 갈 때(force)는 올리기가 끝날 때까지 앱이 멈추지 않게 시간을 빌림
            // (0.9: 닫는 순간 올리던 것이 끊겨, 아이폰은 계속 '지금 함께 있어요'로 보였음)
            let bg: UIBackgroundTaskIdentifier = force ? await MainActor.run { UIApplication.shared.beginBackgroundTask(withName: "af.push", expirationHandler: nil) } : .invalid
            await line.send(data, no: no, visit: visit ? busy : nil)
            if bg != .invalid { await MainActor.run { UIApplication.shared.endBackgroundTask(bg) } }
        }
    }

    /// 0.14.73 올리는 줄 하나: 차례대로, 늘 가장 새것만. 전엔 올리기마다 따로 돌아 늦게 끝난 옛 상태가 새 상태를 덮을 수 있었고,
    /// 실패해도(기기를 벗는 순간 통신이 끊김 등) 그대로 버려 폰에는 치우기 전 소식이 남았음 → 실패하면 네 번까지 다시, 그래도 안 되면 다음 저장 때 다시 올림
    private actor Line {
        private var want: Foundation.Data?
        private var task: Task<Void, Never>?

        private var top = 0
        private var bell: Bool?                              // 상태가 올라간 뒤 방문 알림을 보낼 것
        private var nap: Task<Void, Never>?

        /// no = 올리라고 한 차례 — 늦게 닿은 옛것이 새것을 덮지 않게
        func send(_ d: Foundation.Data, no: Int, visit: Bool?) async {
            if let visit, no > top { bell = visit }
            if no > top { top = no; want = d; nap?.cancel() }         // 0.14.78: 다시 올리려고 쉬는 중이면 깨워 새것을 바로 (나가는 순간의 소식이 16초까지 기다리다 못 올라갔을 수 있음)
            if task == nil { task = Task { await self.drain() } }
            await task?.value
        }

        private func drain() async {
            var miss = 0
            while let d = want {
                want = nil
                if await CloudSync.upload(d) {
                    miss = 0
                    if let b = bell, want == nil { bell = nil; if !(await CloudSync.ring(b)), bell == nil { bell = b } }
                    continue
                }
                miss += 1
                if want == nil { want = d }
                if miss >= 4 { CloudSync.lastSig = ""; break }
                let n = Task<Void, Never> { try? await Task.sleep(nanoseconds: UInt64(1 << miss) * 1_000_000_000) }
                nap = n
                await n.value
                nap = nil
            }
            task = nil
        }
    }
    private static let line = Line()

    private static func upload(_ data: Foundation.Data) async -> Bool {
        guard await ensureZone() else { return false }
        let rec = CKRecord(recordType: "Pet", recordID: recordID)
        rec["state"] = data as CKRecordValue
        rec["at"] = Date() as CKRecordValue
        // 덮어쓰기 (읽어 오지 않고 늘 새 값으로)
        guard let r = try? await db.modifyRecords(saving: [rec], deleting: [], savePolicy: .allKeys, atomically: false),
              !r.saveResults.isEmpty else { return false }
        // 0.14.78: 이름표(recordID)로 찾지 않음 — 돌아온 이름표의 구역 주인이 다르게 적히면 올라갔는데도 실패로 보고 헛되이 다시 올렸을 것
        return r.saveResults.values.allSatisfy { if case .success = $0 { return true }; return false }
    }

    // MARK: 방문 알림 (0.14.80)
    /// 상태(Pet 구역)와 따로 둔 구역 둘 — 여기가 바뀔 때만 보이는 알림이 감 (비전에 들어갈 때·나올 때 한 번씩). 기록 꼴은 있는 것(Pet)을 그대로 써 새 표가 필요 없음
    static func visitZone(_ inside: Bool) -> CKRecordZone.ID { CKRecordZone.ID(zoneName: inside ? "VisitIn" : "VisitOut", ownerName: CKCurrentUserDefaultName) }

    /// 비전: 상태가 다 올라간 뒤 한 번 울림
    private static func ring(_ inside: Bool) async -> Bool {
        let rec = CKRecord(recordType: "Pet", recordID: CKRecord.ID(recordName: "visit", zoneID: visitZone(inside)))
        rec["at"] = Date() as CKRecordValue
        for _ in 0..<2 {
            if let r = try? await db.modifyRecords(saving: [rec], deleting: [], savePolicy: .allKeys, atomically: false), !r.saveResults.isEmpty,
               r.saveResults.values.allSatisfy({ if case .success = $0 { return true }; return false }) { return true }
            _ = try? await db.modifyRecordZones(saving: [CKRecordZone(zoneID: visitZone(inside))], deleting: [])          // 처음엔 구역이 없음
        }
        return false
    }

    /// 아이폰 앱: 방문 알림을 받겠다고 등록. 확장(FamNotify)이 예약을 맞추고 그 줄을 바로 지움
    static func subscribeVisit() async {
        let subs = [true, false].map { inside -> CKSubscription in
            let sub = CKRecordZoneSubscription(zoneID: visitZone(inside), subscriptionID: inside ? "visit-in" : "visit-out")
            let info = CKSubscription.NotificationInfo()
            info.title = VisitText.title
            info.alertBody = inside ? VisitText.come : VisitText.out
            info.shouldSendMutableContent = true
            info.shouldSendContentAvailable = true             // 0.14.82: 폰 앱도 함께 깨워, 확장이 못 지운 줄을 앱이 지우게
            sub.notificationInfo = info
            return sub
        }
        _ = try? await db.modifyRecordZones(saving: [true, false].map { CKRecordZone(zoneID: visitZone($0)) }, deleting: [])
        _ = try? await db.modifySubscriptions(saving: subs, deleting: [])
    }

    /// 아이폰 앱: 마지막으로 올라온 상태
    static func pull() async -> Foundation.Data? {
        guard let rec = try? await db.record(for: recordID) else { return nil }
        return rec["state"] as? Foundation.Data
    }

    // MARK: 가족 공유 (0.13.37) — 비전 프로는 한 대(주인 계정)인데 가족도 각자 아이폰으로 소식·알림을 받게.
    // 주인 아이폰이 이 구역(Pet) 전체를 클라우드킷 공유로 내어 주고(읽기만), 가족은 받은 링크로 수락 → 가족 폰은 '공유 받은 데이터베이스'에서
    // 같은 기록을 읽고, 같은 구독으로 조용한 푸시를 받아 알림을 다시 맞춤. 서버 없음
    static var container: CKContainer { CKContainer(identifier: containerID) }

    /// 주인 아이폰: 구역 전체 공유를 가져오거나(이미 있으면) 새로 만듦
    static func zoneShare() async throws -> CKShare {
        guard await ensureZone() else { throw CKError(.zoneNotFound) }
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)
        if let s = try? await db.record(for: shareID) as? CKShare { return s }
        let share = CKShare(recordZoneID: zoneID)
        share[CKShare.SystemFieldKey.title] = "어나더 팸" as CKRecordValue
        share.publicPermission = .none
        let res = try await db.modifyRecords(saving: [share], deleting: [])
        if case .success(let rec)? = res.saveResults[share.recordID], let s = rec as? CKShare { return s }
        if case .failure(let e)? = res.saveResults[share.recordID] { throw e }
        return share
    }

    /// 가족 아이폰: 받은 초대 수락
    static func accept(_ meta: CKShare.Metadata) async -> Bool {
        do { _ = try await container.accept(meta); return true } catch { return false }
    }

    /// 가족 아이폰: 공유 받은 팸 상태 (여러 집에서 받았으면 가장 최근 것)
    static func pullShared() async -> Foundation.Data? {
        let sdb = container.sharedCloudDatabase
        guard let zones = try? await sdb.allRecordZones() else { return nil }
        var best: (at: Date, data: Foundation.Data)?
        for z in zones where z.zoneID.zoneName == zoneID.zoneName {
            guard let rec = try? await sdb.record(for: CKRecord.ID(recordName: recordID.recordName, zoneID: z.zoneID)),
                  let d = rec["state"] as? Foundation.Data else { continue }
            let at = rec["at"] as? Date ?? .distantPast
            if best == nil || at > best!.at { best = (at, d) }
        }
        return best?.data
    }

    /// 아이폰 앱: 공유 받은 데이터베이스가 바뀌어도 조용한 푸시로 깨워 달라고 등록
    static func subscribeShared() async {
        let sub = CKDatabaseSubscription(subscriptionID: subID + "-shared")
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        sub.notificationInfo = info
        _ = try? await container.sharedCloudDatabase.modifySubscriptions(saving: [sub], deleting: [])
    }

    /// 아이폰 앱: 구역이 바뀌면 조용한 푸시로 깨워 달라고 등록 (한 번 등록하면 남지만 켤 때마다 다시 해도 됨)
    static func subscribe() async {
        guard await ensureZone() else { return }
        let sub = CKDatabaseSubscription(subscriptionID: subID)
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        sub.notificationInfo = info
        _ = try? await db.modifySubscriptions(saving: [sub], deleting: [])
    }
}
