import Foundation

/// 아이폰 알림 한 개 (예약)
struct PlannedAlert: Identifiable {
    let kind: String
    var at: Double
    var text: String
    var n = 0
    var pet = ""                         // 어느 팸의 알림인지 (0.10.15 여러 팸), 가족 살림은 Forecast.homeKey
    var name = ""
    var id: String { "\(pet).\(kind).\(Int(at))" }
}

/// 방문 알림 (0.14.80): 비전에 들어가고 나올 때 폰에 오는 조용한 한 줄의 글 — 확장(FamNotify)은 이 글로 어느 쪽인지 앎
enum VisitText {
    static let title = "어나더 팸"
    static let come = "비전에서 함께하는 동안 알림을 쉬어요"
    static let out = "비전에서 나와 알림을 맞추는 중이에요"
    static let done = "비전에서 돌본 대로 알림을 맞췄어요"
    /// 이 소식이 방금 나온 뒤의 것인지 (나오기 직전 '함께하는 중' 소식이나 지난 방문 것이 아님)
    static func fresh(_ f: Family, now: Double) -> Bool {
        !f.pets.isEmpty && !f.open && !f.pets.contains { $0.together } && Forecast.newest(f) > now - 180
    }
}

/// 아이폰 알림 계획 (0.14.73 에 FamPhoneApp 에서 옮김 — 빌드 전 검사 ForecastTests 가 이 파일을 그대로 돌려 비전의 셈과 견줌).
///
/// 폰은 비전이 올린 소식(Family)으로 앞으로 30시간을 미리 흘려 보고 로컬 알림을 걸어 둠. 규칙은 하나:
/// **울리는 바로 그때, 비전이 켜져 있어도 같은 것이 보여야 함.**
/// 1. 셈은 비전의 따라잡기(Family.catchUp)를 가족 전체 하나로 — 패드·모래·흐르는 물·똥 주인이 비전과 같음.
///    전엔 팸마다 혼자 흘려 함께 쓰는 것이 빠졌고, 똥은 집 전체 수(poops)를 봐 하나만 있어도 모든 팸이 '실수를 했어요'(12/28 형선님).
/// 2. 울릴 때(쉬기·밤 미룸·간격 벌리기까지 다 정한 뒤)를 그때의 셈으로 한 번 더 봐서, 이미 아니면 울리지 않음. 문구도 그때의 모습으로.
/// 3. 비전을 쓰는 중에 온 소식(together·open)은 곧 바뀜 → 다음 소식을 기다리고, 끊긴 채 하루가 지나야 다시 울림.
///    (0.14.73 의 6시간은 틀렸음: 나온 뒤 소식을 폰이 못 받으면 돌보기 전 모습으로 울렸음 — 0.14.78 testOpeningNewsOnly)
/// 4. 소식 때 이미 그랬던 것은 방금 보고 나온 것 → 바로 울리지 않고 다시 알리는 간격 뒤에도 그대로일 때만.
/// 5. 같은 소식이면 어느 폰에서 언제 셈해도 같은 계획 (0.13.65 가족 폰).
enum Forecast {
    static let kinds = ["food", "water", "fun", "love", "health", "care"]
    /// 다시 알리는 간격 (시간)
    static let again: [String: Double] = ["food": 3, "water": 3, "fun": 4, "love": 4, "mess": 3, "health": 6, "care": 12, "pad": 5, "litter": 5]
    /// 그대로일 때 알리는 횟수 (처음 포함)
    private static let most: [String: Int] = ["pad": 3, "litter": 3]
    /// 가족 살림 알림의 이름표 (PlannedAlert.pet)
    static let homeKey = "home"
    /// '밤에도 알림' 설정 — 방문 알림 확장도 읽게 키-값 저장소에 (0.14.80)
    static let nightKey = "af.night"
    /// 비전에서 막 나온 뒤 쉬는 시간 / 쓰는 중에 온 소식이 끊겼을 때 다시 울리기까지
    static let rest = 1800.0, lost = 24 * 3600.0

    // MARK: 그런지 보기 (울릴 때·이미 울린 알림 거두기·검사가 모두 이것 하나를 씀)

    /// 그때의 가족에서 이 알림이 맞는지
    static func holds(_ kind: String, _ pet: String, _ f: Family, _ t: Double) -> Bool {
        if pet == homeKey {
            let h = f.home
            switch kind {
            case "pad": return f.pets.contains { $0.breed.kind != .cat } && h.placed.contains("pad") && (h.padUses == 0 || h.padTears > 0)
            case "litter": return f.pets.contains { $0.breed.kind == .cat } && h.placed.contains("litterbox") && h.litterUses == 0
            default: return false                            // 0.14.73 의 '치울 것이 아직 남아 있을 거예요' — 이미 울려 남은 것은 거둠
            }
        }
        if kind == "mess" { return f.home.poopBy.contains(pet) && f.home.poops > 0 }
        guard let p = f.pet(pet) else { return false }
        return low(kind, p, t) && !(p.asleep && (kind == "fun" || kind == "love"))
    }

    /// 모자란 채인지 (자는 동안에도 이어짐 — 자고 깼다고 처음부터 다시 알리지 않게)
    private static func low(_ kind: String, _ p: PetState, _ t: Double) -> Bool {
        let grown = Stage.of(p.age(t), p.breed.kind).rawValue >= Stage.social.rawValue
        switch kind {
        case "food": return p.food < 0.25
        case "water": return grown && p.water < 0.25
        case "fun": return grown && p.fun < 0.2
        case "love": return p.love < 0.2
        case "health": return p.health < 0.5
        case "care": return Care.summary(p, now: t) != nil          // 접종·약·양치·검진 때 / 앓는 병 (0.13.8)
        default: return false
        }
    }

    // MARK: 소식 고르기

    static func newest(_ f: Family) -> Double { f.pets.map(\.lastSim).max() ?? 0 }

    /// 클라우드킷 소식과 키-값 소식 가운데 쓸 것. 가족 폰과 같은 계획이 나오게 클라우드킷이 먼저지만(0.13.65),
    /// 키-값이 더 새것이고 **그 사이 누가 돌봤으면**(클라우드킷 소식을 그때까지 흘린 것과 다르면) 키-값.
    /// 전엔 10분 넘게 새것일 때만 써서, 나오기 직전 10분 안에 치우고 갈아 준 일이 빠질 수 있었음
    static func pick(cloud: Family?, kv: Family?) -> (fam: Family, from: String)? {
        let c = cloud.flatMap { $0.pets.isEmpty ? nil : $0 }, k = kv.flatMap { $0.pets.isEmpty ? nil : $0 }
        guard let c else { return k.map { ($0, "키-값") } }
        guard let k, newest(k) > newest(c) else { return (c, "클라우드킷") }
        if newest(k) > newest(c) + 600 { return (k, "키-값") }
        var x = c
        x.catchUp(newest(k), risk: false)
        return untouched(x, k) ? (c, "클라우드킷") : (k, "키-값")
    }

    /// 흘려 본 것과 실제 소식이 같은지 = 그 사이 아무도 돌보지 않음
    private static func untouched(_ a: Family, _ b: Family) -> Bool {
        guard a.open == b.open, a.pets.map(\.id) == b.pets.map(\.id) else { return false }
        let h = a.home, g = b.home
        guard h.poops == g.poops, h.padUses == g.padUses, h.padTears == g.padTears, h.litterUses == g.litterUses, h.placed == g.placed,
              h.count("pad") == g.count("pad"), h.count("litter") == g.count("litter"), abs(h.fountain - g.fountain) < 0.1 else { return false }
        return zip(a.pets, b.pets).allSatisfy { p, q in
            p.together == q.together && p.ill == q.ill && p.vaccines == q.vaccines && p.dewormAge == q.dewormAge && p.heartwormAge == q.heartwormAge
                && p.teethAge == q.teethAge && p.checkupAge == q.checkupAge && p.nailAge == q.nailAge && p.earAge == q.earAge && p.jointUntil == q.jointUntil
                && [(p.food, q.food), (p.water, q.water), (p.fun, q.fun), (p.love, q.love), (p.health, q.health), (p.foodBowl, q.foodBowl), (p.waterBowl, q.waterBowl)]
                .allSatisfy { abs($0 - $1) < 0.1 }
        }
    }

    // MARK: 계획

    /// 지금 모습(팸마다·가족 살림)과 앞으로의 알림 (어느 스레드에서나)
    static func plan(_ fam: Family, _ asks: [Sitter.Request], _ now: Double, _ night: Bool) -> (list: [PetState], home: Household, res: [PlannedAlert]) {
        var caught = fam
        caught.catchUp(now, risk: false, sitter: asks.filter { $0.at <= now })
        let list = caught.pets.map { p -> PetState in
            var v = caught.view(p)
            if fam.pet(p.id)?.together == true { v.together = true }
            return v
        }
        return (list, caught.home, alerts(fam, asks, now, night))
    }

    static func alerts(_ fam: Family, _ asks: [Sitter.Request], _ now: Double, _ night: Bool) -> [PlannedAlert] {
        guard !fam.pets.isEmpty else { return [] }
        let base = newest(fam), end = now + 30 * 3600
        let busy = fam.open || fam.pets.contains { $0.together }
        let quiet = base + (busy ? lost : rest)
        let run = Run(fam, asks, base, now)
        let seed = String(Int(base))
        // 1) 언제 그렇게 되는지
        struct Want { var kind: String, pet: String, t: Double, n: Int, order: Int }
        var want: [Want] = []
        var keys: [(kind: String, pet: String)] = []
        for p in fam.pets { for k in kinds { keys.append((k, p.id)) } }
        keys += [("pad", homeKey), ("litter", homeKey)]
        for (o, key) in keys.enumerated() {
            let gap = (again[key.kind] ?? 3) * 3600, cap = most[key.kind] ?? 4
            var on = false, last = 0.0, n = 0
            for (i, s) in run.snaps.enumerated() where s.t < end {
                let bad = key.pet == homeKey ? holds(key.kind, homeKey, s.fam, s.t) : s.fam.pet(key.pet).map { low(key.kind, $0, s.t) } ?? false
                if !bad { on = false; continue }
                if !on {
                    on = true; last = s.t; n = i == 0 ? 1 : 0          // i == 0: 소식 때 이미 그랬음 (규칙 4)
                }
                // 심심함·보고 싶음은 자는 동안 울리지 않음 — 깨어난 뒤에
                guard n == 0 || (n < cap && s.t - last >= gap), key.pet == homeKey || holds(key.kind, key.pet, s.fam, s.t) else { continue }
                want.append(Want(kind: key.kind, pet: key.pet, t: s.t, n: n, order: o))
                last = s.t; n += 1
            }
        }
        // 똥: 새로 눈 때마다 그 팸 이름으로 한 번. 소식 때 이미 있던 것은 알리지 않음 — 보고 나온 것이고, 아직 남았는지 폰이 확인할 길이 없음
        // (0.14.78, 형선님 12/28: 0.14.73 의 '치울 것이 아직 남아 있을 거예요'가 들어가 보면 아무것도 없는데 울림 → 없앰)
        for (a, b) in zip(run.snaps, run.snaps.dropFirst()) where b.t < end {
            for p in fam.pets {
                let was = a.fam.home.poopBy.filter { $0 == p.id }.count, has = b.fam.home.poopBy.filter { $0 == p.id }.count
                if has > was { want.append(Want(kind: "mess", pet: p.id, t: b.t, n: 0, order: keys.count)) }
            }
        }

        // 2) 울릴 때를 정하고, 그때도 그런지 보고, 그때 모습으로 글을 씀
        var out: [PlannedAlert] = []
        var lastAt = -1e9
        var lastOf: [String: Double] = [:]
        let timed = want.map { w -> (w: Want, at: Double) in
            // 같은 때 몰리지 않게 0~10분 뒤 (앞당기지 않음 — 전엔 10분 먼저 울리기도 했음)
            (w, max(w.t + roll("\(seed)|\(w.pet)|\(w.kind)|\(Int(w.t))") * 600, quiet))
        }.sorted { ($0.at, $0.w.order, $0.w.t) < ($1.at, $1.w.order, $1.w.t) }
        for (w, t0) in timed {
            var at = max(t0, lastAt + 600)
            if !night { at = daytime(at, roll("\(seed)|\(w.pet)|\(w.kind)|m")) }
            let key = w.pet + "|" + w.kind
            // 밤새 미뤄진 같은 알림은 하나만
            if let l = lastOf[key], at - l < (again[w.kind] ?? 3) * 1800, w.kind != "mess" { continue }
            // 그때 마침 아니면(잠깐 낮잠 등) 두 시간 안에 다시 그럴 때로, 이미 풀렸으면 울리지 않음
            var hit = run.sure(w.kind, w.pet, at), slip = at
            while hit == nil, slip < at + 7200 {
                slip += 900
                if !night, daytime(slip, 0) != slip { break }
                hit = run.sure(w.kind, w.pet, slip)
            }
            guard let s = hit else { continue }
            at = slip
            let pet = s.pet(w.pet)
            let text = pet.map { say(w.kind, s.view($0), w.n, roll("\(seed)|\(key)|\(Int(at))"), at) } ?? homeSay(w.kind, s)
            lastAt = at
            lastOf[key] = at
            if at <= now { continue }
            out.append(PlannedAlert(kind: w.kind, at: at, text: text, n: w.n, pet: w.pet, name: pet?.name ?? "어나더 팸"))
            if out.count >= 60 { break }                       // iOS 예약 한도 64 안
        }
        return out
    }

    /// 소식부터 앞으로를 비전과 같은 셈으로 15분 눈금마다 흘려 둔 것
    private struct Run {
        var snaps: [(t: Double, fam: Family)] = []

        init(_ fam: Family, _ asks: [Sitter.Request], _ base: Double, _ now: Double) {
            var f = fam
            var t = base
            f.catchUp(t, risk: false, sitter: asks.filter { $0.at <= base })
            // 너무 오래된 소식이면 (이틀 넘게) 하루 단위로 건너뛰어 따라잡은 뒤부터 (그 사이 알림은 이미 지났음)
            if now - t > 48 * 3600 { t += ((now - 36 * 3600 - t) / 86400).rounded(.down) * 86400; f.catchUp(t, risk: false, sitter: asks.filter { $0.at <= t }) }
            // 밤에 미뤄 아침에 울리는 것까지 볼 수 있게 조금 더
            let end = now + 40 * 3600
            snaps.append((t, f))
            while t < end {
                t = PetState.nextGrid(t)
                f.catchUp(t, risk: false, sitter: asks.filter { $0.at <= t })
                snaps.append((t, f))
            }
        }

        /// 그때 확실히 그런지: 앞뒤 눈금 모두 그래야 (그 15분 안에 밥을 먹는 등 바뀌는 중이면 울리지 않음)
        func sure(_ kind: String, _ pet: String, _ at: Double) -> Family? {
            guard let i = snaps.lastIndex(where: { $0.t <= at }), i + 1 < snaps.count else { return nil }
            let a = snaps[i], b = snaps[i + 1]
            return Forecast.holds(kind, pet, a.fam, a.t) && Forecast.holds(kind, pet, b.fam, b.t) ? a.fam : nil
        }
    }

    // MARK: 글

    private static func homeSay(_ k: String, _ f: Family) -> String {
        let h = f.home
        let spare = h.count(k == "pad" ? "pad" : "litter") > 0
        let what = k == "pad" ? (h.padTears > 0 && h.padUses > 0 ? "배변 패드가 뜯겨서 못 써요" : "배변 패드가 다 찼을 거예요") : "모래 화장실이 다 찼을 거예요"
        return what + " · " + (spare ? "펫시터에게 갈아 달라고 할 수 있어요" : "보관함에 새 \(k == "pad" ? "패드" : "모래")가 없어요 · 비전에서 미리 사 두세요")
    }

    private static func say(_ k: String, _ p: PetState, _ n: Int, _ r: Double, _ t: Double) -> String {
        let nm = p.name + Josa.ga(p.name)
        if k == "care" {
            // 앓으면 모습과 낫는 법, 아니면 챙길 것 (늦었으면 늦었다고)
            if let i = Care.ills[p.ill] { return "\(nm) \(i.name)에 걸린 것 같아요 · \(i.sign) · \(i.cure)이 필요해요" }
            let d = Care.dues(p, now: t)
            guard let f = d.first else { return "\(p.name) 건강 관리" }
            let more = d.count > 1 ? " 외 \(d.count - 1)가지" : ""
            return "\(p.name) · \(f.text)" + (f.late ? " (늦었어요)" : "") + more          // 0.14.8: 늘 붙던 '늦어지면 병에…' 뺌
        }
        let baby = Stage.of(p.age(t), p.breed.kind).rawValue < Stage.social.rawValue, cat = p.breed.kind == .cat
        // 같은 상황도 그때그때 다르게, 다시 알릴수록 더 간절하게
        var l: [String]
        switch k {
        case "food":
            if baby { l = n == 0 ? ["젖을 찾아요", cat ? "가늘게 울며 젖을 찾고 있어요" : "낑낑대며 젖을 찾고 있어요", "배가 고픈지 꼬물거려요"] : ["아직도 젖을 찾아요", "배고파서 크게 울어요"] }
            else if cat { l = n == 0 ? ["배고파해요", "밥그릇 앞에 앉아 기다리고 있어요", "야옹 하며 밥을 찾아요"] : ["아직 배고파해요", "빈 밥그릇 옆에서 기다리고 있어요", "배고파서 자꾸 야옹거려요"] }
            else { l = n == 0 ? ["배고파해요", "밥그릇 앞을 서성이고 있어요", "빈 밥그릇을 코로 밀고 있어요"] : ["아직 배고파해요", "빈 밥그릇 옆에서 기다리고 있어요", "배고파서 낑낑대요"] }
        case "water":
            if cat { l = n == 0 ? ["목말라해요", "빈 물그릇 앞에 앉아 있어요"] : ["아직 목말라해요", "물그릇을 앞발로 건드려요"] }
            else { l = n == 0 ? ["목말라해요", "빈 물그릇을 핥고 있어요", "물을 찾고 있어요"] : ["아직 목말라해요", "물그릇 앞에서 기다려요"] }
        case "fun":
            if cat { l = n == 0 ? ["심심해해요", "창밖을 보며 꼬리를 까딱여요", "장난감을 앞발로 툭 치다 멈췄어요"] : ["많이 심심해해요", "낚싯대를 기다리고 있어요"] }
            else { l = n == 0 ? ["심심해해요", "놀자고 엉덩이를 들고 있어요", "혼자 장난감을 굴리다 멈췄어요"] : ["많이 심심해해요", "장난감을 물고 문 앞에서 기다려요"] }
        case "love":
            l = n == 0 ? ["보고 싶어 해요", "문 쪽을 바라보며 기다려요", cat ? "작게 야옹 하며 기다리고 있어요" : "작게 낑낑대며 기다리고 있어요"] : ["아직 기다리고 있어요", "많이 보고 싶어 해요"]
        case "mess": l = ["바닥에 실수를 한 것 같아요", "실수를 한 것 같아요. 들어가면 치워 주세요"]
        default: l = n == 0 ? ["기운이 없어 보여요", cat ? "웅크린 채 꼼짝하지 않아요" : "축 처져 있어요"] : ["아직 기운이 없어요"]
        }
        // 그때 모습과 다른 글은 빼고 고름: 자는 중이면 첫 글만, 그릇을 안 꺼냈거나 비지 않았으면 그릇 이야기를 뺌
        if p.asleep { l = [l[0]] }
        if k == "food" || k == "water" {
            let bowl = k == "food" ? "bowl_food" : "bowl_water", left = k == "food" ? p.foodBowl : p.waterBowl
            l.removeAll { ($0.contains("그릇") && !p.placed.contains(bowl)) || ($0.contains("빈 ") && left > 0.05) }
        }
        return "\(nm) " + l[min(l.count - 1, Int(r * Double(l.count)))]
    }

    /// 같은 소식이면 어느 폰에서 셈해도 같은 값 (0.13.65)
    static func roll(_ key: String) -> Double {
        var h: UInt64 = 1469598103934665603
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        h ^= h >> 29; h = h &* 0xBF58476D1CE4E5B9; h ^= h >> 32
        return Double(h % 1_000_000) / 1_000_000
    }

    /// 밤 23시~7시면 아침 7시로 미룸
    private static func daytime(_ t: Double, _ r: Double) -> Double {
        let cal = Calendar.current
        let d = Date(timeIntervalSince1970: t)
        let h = cal.component(.hour, from: d)
        guard h >= 23 || h < 7 else { return t }
        var day = cal.startOfDay(for: d)
        if h >= 23 { day = cal.date(byAdding: .day, value: 1, to: day) ?? day }
        return (cal.date(bySettingHour: 7, minute: Int(r * 20.99), second: 0, of: day) ?? d).timeIntervalSince1970
    }
}
