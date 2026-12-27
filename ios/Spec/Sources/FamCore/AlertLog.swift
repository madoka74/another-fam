import Foundation

/// 0.14.73 아이폰 알림 기록: 폰이 언제 어떤 소식을 받아 무엇을 울렸는지 짧게 남김. 폰에는 화면을 더하지 않고, 아이클라우드 키-값에 올려
/// 비전의 '이상 동작 기록'(AnomalyLog) 끝에 '폰 알림' 칸으로 함께 나옴 — 틀린 알림이 오면 이 칸에서 바로 까닭을 봄
enum AlertLog {
    static let key = "af.alertlog", armedKey = "af.armed"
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
        let rang = armed.filter { $0.at <= now }
        var add = rang.map { "\(stamp($0.at)) 울림 · \($0.name) \($0.kind) · 근거: \($0.basis)" }
        if !rang.isEmpty { store(armed.filter { $0.at > now }, ud) }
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
        store(l.map { Armed(at: $0.at, name: $0.name, kind: $0.kind, basis: b) }, ud)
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
        guard let d = NSUbiquitousKeyValueStore.default.data(forKey: key), let s = String(data: d, encoding: .utf8) else { return [] }
        return s.split(separator: "\n").map(String.init)
    }
}
