import Foundation
import UserNotifications

/// 걸어 둔 알림을 새 계획으로 바꾸고, 이미 울렸지만 지금은 아닌 것을 거둠 (0.14.80 — 폰 앱과 방문 알림 확장 FamNotify 가 같은 코드를 씀)
enum AlertArm {
    /// 방문 알림(비전에 들어가고 나올 때 오는 조용한 한 줄)인지
    static func isVisit(_ c: UNNotificationContent) -> Bool { c.userInfo["kind"] as? String == "visit" || c.userInfo["ck"] != nil }

    /// 0.14.82 (형선님 12/30 '재조정했으면 그냥 그대로 하면 되지 왜 나한테 알려??'): 방문 알림 줄이 알림 센터에 뜨는 대로 지움.
    /// 애플은 확장이 푸시를 아예 안 보이게 하는 것을 따로 허락(usernotifications.filtering)받은 앱에만 줌 → 넘긴 뒤 바로 거둠. 돌려줌: 지운 때까지 걸린 초 (못 봤으면 nil)
    static func hideVisits(for limit: Double) async -> Double? {
        let center = UNUserNotificationCenter.current(), t0 = Date().timeIntervalSince1970
        var hit: Double?
        while true {
            let ids = await center.deliveredNotifications().filter { isVisit($0.request.content) }.map(\.request.identifier)
            let t = Date().timeIntervalSince1970 - t0
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids); if hit == nil { hit = t } }
            else if let h = hit, t > h + 0.5 { return h }          // 지운 뒤 정말 없는지 한 번 더 봄
            if t > limit { return hit }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    /// 새 계획으로 바꿈. 이름(id)이 같은 알림은 자리를 바꾸므로 새 계획에 없는 것만 지우면 됨.
    /// 0.14.73: 새 계획이 다 나온 뒤에 바꿈 — 전엔 소식을 받기 전에 모두 지워, 도중에 iOS 가 앱을 멈추면 하나도 남지 않았음.
    /// still: 그 사이 더 새 셈이 시작됐으면 false (그쪽이 다시 맞춤)
    @MainActor static func set(_ res: [PlannedAlert], _ fam: Family, from: String, now: Double, still: () -> Bool = { true }) async {
        let center = UNUserNotificationCenter.current()
        let want = Set(res.map { "af." + $0.id })
        let old = await center.pendingNotificationRequests().map(\.identifier)
        guard still() else { return }
        center.removePendingNotificationRequests(withIdentifiers: old.filter { !want.contains($0) })
        AlertLog.arm(res, fam, from: from, now: now)
        for a in res {
            let c = UNMutableNotificationContent()
            c.title = a.name
            c.body = a.text
            c.sound = .default
            c.threadIdentifier = "pet." + a.pet
            c.userInfo = ["pet": a.pet, "kind": a.kind]
            if a.kind == "pad" || a.kind == "litter" { c.userInfo["open"] = "sitter" }          // 0.14.32: 누르면 펫시터 화면
            let left = a.at - Date().timeIntervalSince1970
            guard left > 1 else { continue }
            try? await center.add(UNNotificationRequest(identifier: "af." + a.id, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)))
            guard still() else { return }
        }
    }

    /// 0.14.73: 이미 울려 알림 센터에 남은 것 가운데 지금은 아닌 것(비전에서 치우거나 갈아 줌)을 거둠. 방문 알림도 늘 거둠
    @MainActor static func tidy(_ fam: Family, _ asks: [Sitter.Request], _ t: Double) async {
        let center = UNUserNotificationCenter.current()
        let shown = await center.deliveredNotifications().map(\.request)
        guard !shown.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: shown.filter { isVisit($0.content) }.map(\.identifier))
        var f = fam
        f.catchUp(t, risk: false, sitter: asks.filter { $0.at <= t })
        let gone = shown.filter { r in
            var pet = r.content.userInfo["pet"] as? String, kind = r.content.userInfo["kind"] as? String
            if kind == nil {                                 // 0.14.72 까지의 이름: af.<팸>.<종류>.<번호>
                let c = r.identifier.split(separator: ".").map(String.init)
                if c.count == 4, c[0] == "af" { pet = c[1]; kind = c[2] }
            }
            guard let pet, let kind else { return false }
            return !Forecast.holds(kind, pet, f, t)
        }
        guard !gone.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: gone.map(\.identifier))
        AlertLog.line("지금은 아닌 알림 \(gone.count)개 거둠", now: t)
    }
}
