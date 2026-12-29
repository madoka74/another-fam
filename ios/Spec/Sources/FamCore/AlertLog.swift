import Foundation

/// 0.14.73 아이폰 알림 기록: 폰이 언제 어떤 소식을 받아 무엇을 울렸는지 짧게 남김. 폰에는 화면을 더하지 않고, 아이클라우드 키-값에 올려
/// 비전의 '이상 동작 기록'(AnomalyLog) 끝에 '폰 알림' 칸으로 함께 나옴 — 틀린 알림이 오면 이 칸에서 바로 까닭을 봄
enum AlertLog {
    /// 쓰는 쪽: 폰 앱 "" · 방문 알림 확장 ".visit" (0.14.80 — 저장이 서로 따로라 칸도 따로)
    nonisolated(unsafe) static var side = ""
    static let base = "af.alertlog"
    static var key: String { base + side }
    static let armedKey = "af.armed"
    /// 마지막으로 알림을 건 때 (양쪽이 서로 봄 — 다른 쪽이 바꿔 건 뒤의 것은 울린 것으로 적지 않게)
    private static func armAt(_ s: String) -> String { "af.armat" + s }
    static let keep = 120

    struct Armed: Codable, Equatable { var at: Double; var name: String; var kind: String; var basis: String }

    static func stamp(_ t: Double) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: Date(timeIntervalSince1970: t))
    }

    /// 소식 한 줄: 셈한 때 · 온 곳 · 쓰는 중인지 · 똥과 주인 · 패드·모래 남은 번
    static func basis(_ f: Family, from: String) -> String {
        let who = f.home.poopBy.map { id in f.pet(id)?.name ?? "?" }.joined(separator: ",")
        let state = f.pets.contains { $0.together } ? " 함께하는 중" : (f.open ? " 앱 켜 둠" : "")
        return "소식 \(stamp(Forecast.newest(f))) \(from)\(state) 똥 \(f.home.poops)\(who.isEmpty ? "" : "(\(who))") 패드 \(f.home.padUses) 모래 \(f.home.litterUses)"
    }

    /// 새 소식을 받을 때마다 (같은 소식이면 남기지 않음). 그 전에 걸어 둔 것 가운데 때가 지난 것 = 울린 것을 먼저 적음
    static func news(_ f: Family, from: String, now: Double, _ ud: UserDefaults = .standard) {
        let armed = load(ud)
        let other = NSUbiquitousKeyValueStore.default.object(forKey: armAt(side.isEmpty ? ".visit" : "")) as? Double ?? 0
        let mine = NSUbiquitousKeyValueStore.default.object(forKey: armAt(side)) as? Double ?? 0
        let rang = armed.filter { $0.at <= now && (other < mine || $0.at <= other) }
        var add = rang.map { "\(stamp($0.at)) 울림 · \($0.name) \($0.kind) · 근거: \($0.basis)" }
        if armed.contains(where: { $0.at <= now }) { store(armed.filter { $0.at > now }, ud) }
        let b = basis(f, from: from)
        if ud.string(forKey: key + ".news") != b {
            ud.set(b, forKey: key + ".news")
            add.append("\(stamp(now)) 받음 · \(b)")
        }
        append(add, ud)
    }

    /// 지금 걸어 둔 알림 (아직 안 울린 것은 새 계획으로 바뀜)
    static func arm(_ l: [PlannedAlert], _ f: Family, from: String, now: Double, _ ud: UserDefaults = .standard) {
        let b = basis(f, from: from)
        NSUbiquitousKeyValueStore.default.set(now, forKey: armAt(side))
        store(l.map { Armed(at: $0.at, name: $0.name, kind: $0.kind, basis: b) }, ud)
    }

    /// 예약을 모두 지움 (방문 알림) — 다른 쪽이 걸어 둔 것이 울린 것으로 적히지 않게 때를 남김
    static func cleared(_ now: Double, _ ud: UserDefaults = .standard) {
        store([], ud)
        NSUbiquitousKeyValueStore.default.set(now, forKey: armAt(side))
    }

    static func line(_ s: String, now: Double, _ ud: UserDefaults = .standard) { append(["\(stamp(now)) \(s)"], ud) }

    static func lines(_ ud: UserDefaults = .standard) -> [String] { ud.stringArray(forKey: key) ?? [] }

    private static func load(_ ud: UserDefaults) -> [Armed] { ud.data(forKey: armedKey).flatMap { try? JSONDecoder().decode([Armed].self, from: $0) } ?? [] }
    private static func store(_ a: [Armed], _ ud: UserDefaults) { ud.set(try? JSONEncoder().encode(a), forKey: armedKey) }
    private static func append(_ l: [String], _ ud: UserDefaults) {
        guard !l.isEmpty else { return }
        let all = Array((lines(ud) + l).suffix(keep))
        ud.set(all, forKey: key)
        NSUbiquitousKeyValueStore.default.set(all.joined(separator: "\n").data(using: .utf8), forKey: key)
    }

    /// 비전: 폰이 올려 둔 기록
    static func fromPhone() -> [String] {
        let l = ["", ".visit"].flatMap { side -> [String] in
            guard let d = NSUbiquitousKeyValueStore.default.data(forKey: base + side), let s = String(data: d, encoding: .utf8) else { return [] }
            return s.split(separator: "\n").map(String.init)
        }
        // 줄 앞의 때(MM-dd HH:mm) 차례로 섞음 (같은 때면 적은 차례대로)
        return l.enumerated().sorted { ($0.element.prefix(11), $0.offset) < ($1.element.prefix(11), $1.offset) }.map(\.element)
    }
}
