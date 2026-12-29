import XCTest
import Foundation
@testable import FamCore

/// 0.14.73 (형선님 12/28 '알림은 당연히 의미있는걸 최대한 정확하게 줘야 가치가 있는건데'): 폰이 울린 것과 비전이 같은 때 따라잡은 집을 견줌.
/// 무엇이 맞는지는 Forecast 의 판단을 쓰지 않고 여기서 따로 셈함(truth). 앞으로 시간 흐름·알림 규칙을 고쳐 둘이 갈리면 빌드 전에 멈춤
final class ForecastTests: XCTestCase {
    /// 2026-12-<d> h:m (이 기계의 시간대)
    static func at(_ d: Int, _ h: Int, _ m: Int) -> Double {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!.timeIntervalSince1970
    }
    /// 손으로 더 많이 돌릴 때: FAM_HOMES=300 FAM_SEED=7 (빌드 전 검사는 1분 안에 끝나는 만큼만)
    static func homes(_ n: Int) -> Int { ProcessInfo.processInfo.environment["FAM_HOMES"].flatMap(Int.init) ?? n }
    static func seed(_ n: UInt64) -> UInt64 { ProcessInfo.processInfo.environment["FAM_SEED"].flatMap(UInt64.init).map { $0 &* 7919 &+ n } ?? n }
    static func hm(_ t: Double) -> String { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: Date(timeIntervalSince1970: t)) }
    static let six = [("깨몽", "maltese"), ("타샤", "persian_chinchilla"), ("도카", "cocker"), ("스타", "siamese"), ("은비", "bengal"), ("쿤스", "dachshund")]

    /// 다 챙긴 여섯 팸
    static func fam(_ t: Double, poops: [String] = [], n: Int = 6) -> Family {
        var f = Family()
        for (name, b) in six.prefix(n) {
            var p = PetState()
            p.id = "id" + name; p.name = name; p.species = b; p.rate = p.breed.rate; p.lastSim = t
            p.born = t - 300 / p.rate * 86400
            p.food = 0.8; p.water = 0.8; p.fun = 0.9; p.love = 0.9; p.potty = 0.7; p.energy = 0.8; p.train = 0.8
            p.vaccines = 9; p.dewormAge = 299; p.heartwormAge = 299; p.teethAge = 299; p.checkupAge = 299; p.nailAge = 299; p.earAge = 299
            p.foodBowl = 1; p.waterBowl = 1
            f.pets.append(p)
            f.home.placed += ["bowl_food:" + p.key, "bowl_water:" + p.key]
        }
        f.home.placed += ["pad", "litterbox"]
        f.home.padUses = 3; f.home.litterUses = 8; f.home.inv = ["pad": 5, "litter": 3]
        f.home.poops = poops.count; f.home.poopBy = poops.map { "id" + $0 }
        return f
    }

    // MARK: 12/28 그대로

    /// 00:41 비전 앱을 켬(치우기 전, 바닥에 스타 똥 하나) → 치우고 갈고 나옴 → 폰은 켠 순간의 소식만 받음.
    /// 전엔 01:11 깨몽 · 01:21 타샤 · 01:31 도카 · 01:41 스타 '실수를 했어요' (받으신 네 개와 이름·차례·때가 같음)
    func testDec28() {
        let t = Self.at(28, 0, 41)
        var f = Self.fam(t, poops: ["스타"])
        f.open = true
        for night in [true, false] {
            XCTAssertEqual(Forecast.alerts(f, [], t + 20, night).filter { $0.at < Self.at(28, 2, 34) }.map(\.text), [], "치우기 전 소식으로 울림")
        }
        // 치우지 않고 나왔어도 울리지 않음: 보고 나온 것이고 아직 있는지 폰은 모름 (0.14.78)
        f.open = false
        XCTAssertFalse(Forecast.alerts(f, [], t + 20, true).contains { $0.pet == Forecast.homeKey && $0.kind == "mess" })
    }

    /// 나오기 직전(10분 안)에 돌본 일이 키-값에만 있어도 그것을 씀. 돌본 것이 없으면 가족 폰과 같은 클라우드킷
    func testPickSeesLastMinuteCare() {
        let t = Self.at(28, 0, 41)
        let c = Self.fam(t, poops: ["스타"])
        var idle = c
        idle.catchUp(t + 480, risk: false)
        XCTAssertEqual(Forecast.pick(cloud: c, kv: idle)?.from, "클라우드킷")
        var cleaned = idle; cleaned.home.poops = 0; cleaned.home.poopBy = []
        XCTAssertEqual(Forecast.pick(cloud: c, kv: cleaned)?.fam.home.poops, 0)
        var sand = c; sand.home.litterUses = 2
        var sandNew = sand; sandNew.catchUp(t + 480, risk: false); sandNew.home.litterUses = 8
        XCTAssertEqual(Forecast.pick(cloud: sand, kv: sandNew)?.fam.home.litterUses, 8)
        XCTAssertEqual(Forecast.pick(cloud: cleaned, kv: c)?.fam.home.poops, 0, "더 새것인 클라우드킷")
        XCTAssertNil(Forecast.pick(cloud: nil, kv: Family()))
    }

    /// 어디서 나눠 셈해도 같은 집 (폰은 여러 번, 비전은 한꺼번에) — 패드·모래·똥 주인·게이지
    func testCatchUpSplitsAgree() {
        var g = G(s: 7)
        for k in 0..<30 {
            let t = Self.at(28, 0, 0) + g.f(0, 86400), end = t + g.f(6, 40) * 3600
            let f = g.home(t)
            var a = f, b = f, x = t
            a.catchUp(end, risk: false)
            while x < end { x = PetState.nextGrid(x); b.catchUp(min(x, end), risk: false) }
            XCTAssertEqual(a.home.poopBy, b.home.poopBy, "\(k)")
            XCTAssertEqual([a.home.padUses, a.home.litterUses], [b.home.padUses, b.home.litterUses], "\(k)")
            for (p, q) in zip(a.pets, b.pets) { XCTAssertEqual(p.food, q.food, accuracy: 0.001); XCTAssertEqual(p.potty, q.potty, accuracy: 0.001) }
        }
    }

    /// 밤 알림을 껐으면 23~7시에 하나도 없음 (전엔 간격을 벌리다 밤으로 밀려 들어갔음) · 10분 안에 둘 없음 · 64개 한도
    func testNightAndSpacing() {
        var g = G(s: 11)
        for _ in 0..<25 {
            let t = Self.at(27, 0, 0) + g.f(0, 86400), f = g.home(t)
            let l = Forecast.alerts(f, [], t + 60, false)
            for a in l { let h = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: a.at)); XCTAssertTrue(h >= 7 && h < 23, Self.hm(a.at)) }
            for (a, b) in zip(l, l.dropFirst()) { XCTAssertGreaterThanOrEqual(b.at - a.at, 599) }
            XCTAssertLessThanOrEqual(l.count, 60)
        }
    }

    /// 같은 소식을 받은 두 폰: 언제 셈해도 앞으로의 알림이 같음 (0.13.65)
    func testTwoPhonesAgree() {
        var g = G(s: 13)
        for _ in 0..<12 {
            let t = Self.at(27, 0, 0) + g.f(0, 86400), f = g.home(t), later = t + 5 * 3600
            let a = Forecast.alerts(f, [], t + 30, true).filter { $0.at > later && $0.at < t + 24 * 3600 }, b = Forecast.alerts(f, [], later, true).filter { $0.at < t + 24 * 3600 }
            if a.count + b.count < 60 { XCTAssertEqual(a.map { "\($0.id) \($0.text)" }, b.map { "\($0.id) \($0.text)" }) }
        }
    }

    // MARK: 모든 종류 견줌

    /// 소식을 받은 뒤 아무도 돌보지 않은 집: 틀린 알림 0, 빠진 알림 0
    func testUntouchedHomes() {
        let r = Compare.untouched(homes: Self.homes(25), seed: Self.seed(101), plan: { Forecast.alerts($0, $1, $2, $3) })
        r.log("돌보지 않은 집")
        XCTAssertEqual(r.wrong, 0, r.why.prefix(5).joined(separator: "\n"))
        XCTAssertEqual(r.missed, 0, r.lost.prefix(5).joined(separator: "\n"))
        XCTAssertGreaterThan(r.rang, 300, "견줄 알림이 너무 적음 — 알림이 통째로 사라졌는지 볼 것")
    }

    /// 들어가 돌보고 나온 집, 소식이 늦거나 빠지는 폰까지: 폰이 마지막 소식을 받은 뒤에 울린 것은 틀린 것이 없어야.
    /// 마지막 소식을 끝내 못 받은 동안 울린 것은 막을 길이 없어 수만 남김 (iOS 가 폰을 깨우지 않은 때)
    func testVisitedHomes() {
        let r = Compare.visited(homes: Self.homes(15), seed: Self.seed(202), plan: { Forecast.alerts($0, $1, $2, $3) }, pick: { Forecast.pick(cloud: $0, kv: $1)?.fam })
        r.log("돌보고 나온 집")
        XCTAssertEqual(r.wrong, 0, r.why.prefix(5).joined(separator: "\n"))
        XCTAssertEqual(r.missedKnowing, 0, "나온 소식을 바로 받았는데 빠짐: " + r.lost.prefix(5).joined(separator: ", "))
        XCTAssertGreaterThan(r.rang, 200)
    }

    /// 방문 알림 확장이 기다리는 소식: 방금 나온 뒤의 것만 (직전 '함께하는 중'이나 지난 방문 것으로 맞추지 않게)
    func testVisitWaitsForFinalNews() {
        let t = Self.at(29, 3, 50)
        var f = Self.fam(t - 5)
        XCTAssertTrue(VisitText.fresh(f, now: t))
        f.pets[0].together = true; XCTAssertFalse(VisitText.fresh(f, now: t))
        f = Self.fam(t - 5); f.open = true; XCTAssertFalse(VisitText.fresh(f, now: t))
        XCTAssertFalse(VisitText.fresh(Self.fam(t - 3 * 3600), now: t))
        XCTAssertFalse(VisitText.fresh(Family(), now: t))
    }

    /// 폰 앱이 한 번도 안 깨는 폰(앱을 밀어서 끔 · 저전력 등): 방문 알림이 없을 때와 있을 때
    func testSleepingPhone() {
        for (name, push, wake, visit) in [("푸시로도 안 깨는 폰 · 방문 알림 없음", 0.0, false, 0.0), ("푸시로도 안 깨는 폰 · 방문 알림 있음", 0.0, false, 1.0),
                                          ("푸시 60% · 방문 알림 없음", 0.6, true, 0.0), ("푸시 60% · 방문 알림 있음", 0.6, true, 1.0)] {
            let r = Compare.visited(homes: Self.homes(12), seed: Self.seed(303), push: push, wake: wake, visit: visit, plan: { Forecast.alerts($0, $1, $2, $3) }, pick: { Forecast.pick(cloud: $0, kv: $1)?.fam })
            print("FORECAST \(name): 울림 \(r.rang) · 틀림 \(r.wrong + r.blind) · 빠짐 \(r.missed)/\(r.due)")
            XCTAssertEqual(r.wrong, 0)
        }
    }

    /// 0.14.80 (형선님 12/29 '마지막에 패드랑 모래랑 다 새로 바꾸고 나왔는데 1시간 정도 후에 폰으로 모래 교체하라고'): 들어가기 전 소식으로 걸어 둔 모래 알림은
    /// 돌보고 나온 뒤에도 폰이 안 깨면 그대로 남음. 나온 뒤 소식으로는 한 시간 뒤 모래 알림이 나올 수 없음 → 방문 알림(FamNotify)이 폰 앱 없이도 바꿔 걺
    func testDec29Litter() {
        let visit = Self.at(29, 3, 30), out = visit + 1200
        // 세 시간 전 소식: 모래가 거의 다 참 → 04:40 쯤 모래 알림이 걸림
        var hit: PlannedAlert?, before = Family()
        for left in 1...4 where hit == nil {
            before = Self.fam(visit - 3 * 3600); before.home.litterUses = left
            for i in before.pets.indices { before.pets[i].potty = 0.5 }
            hit = Forecast.alerts(before, [], visit - 3 * 3600 + 5, true).first { $0.kind == "litter" && $0.at > out && $0.at < out + 2 * 3600 }
        }
        print("FORECAST 12/29 옛 소식으로 걸린 모래 알림:", hit.map { Self.hm($0.at) + " " + $0.text } ?? "없음", "· 나온 때", Self.hm(out))
        XCTAssertNotNil(hit, "옛 소식이면 이렇게 울림 (재현)")
        var after = before
        after.catchUp(out, risk: false)
        after.home.litterUses = 8; after.home.padUses = 3
        XCTAssertFalse(Forecast.alerts(after, [], out + 5, true).contains { $0.kind == "litter" && $0.at < out + 3 * 3600 }, "새 모래인데 곧 다 찬다고 셈함")
    }

    /// 0.14.78 (형선님 12/28 16:58 '들어가보면 처리할 일이 아무것도 없거든'): 폰이 비전을 **켠 순간**의 소식만 받고 다음 소식을 못 받은 채
    /// 하루가 가도 울리지 않음 — 그 뒤 다 돌보고 나왔을 수 있음. 전엔 여섯 시간 뒤부터 치우기 전 모습으로 울렸음
    func testOpeningNewsOnly() {
        var g = G(s: 17), n = 0, wrong: [String: Int] = [:]
        for _ in 0..<40 {
            let t = Self.at(27, 0, 0) + g.f(0, 86400)
            var seen = g.home(t), home = seen
            seen.open = true
            // 실제로는 20분 동안 다 돌보고 나옴
            home.catchUp(t + 1200, risk: false)
            home.home.poops = 0; home.home.poopBy = []; home.home.padUses = 3; home.home.litterUses = 8
            for i in home.pets.indices { home.pets[i].food = 1; home.pets[i].water = 1; home.pets[i].foodBowl = 1; home.pets[i].waterBowl = 1; home.pets[i].fun = 1; home.pets[i].love = 1 }
            for a in Forecast.alerts(seen, [], t + 5, true) where a.at < t + 12 * 3600 {
                var f = home; f.catchUp(a.at, risk: false)
                n += 1
                if !Compare.truth(a.kind, a.pet, f, a.at) { wrong[a.pet == "home" && a.kind == "mess" ? "mess(집)" : a.kind, default: 0] += 1 }
            }
        }
        print("FORECAST 켠 순간의 소식만 받은 폰, 12시간: 울림 \(n) · 틀림 \(wrong.values.reduce(0, +)) \(wrong.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" })")
        XCTAssertEqual(n, 0)
    }

    /// 폰 기록: 받은 소식과 울린 알림의 근거가 남음
    func testAlertLog() {
        let ud = UserDefaults(suiteName: "alertlog-test")!
        for k in [AlertLog.key, AlertLog.armedKey, AlertLog.key + ".news"] { ud.removeObject(forKey: k) }
        let t = Self.at(28, 0, 41), f = Self.fam(t, poops: ["스타"])
        AlertLog.news(f, from: "클라우드킷", now: t + 20, ud)
        AlertLog.arm([PlannedAlert(kind: "mess", at: t + 1800, text: "", pet: "id스타", name: "스타")], f, from: "클라우드킷", now: t + 20, ud)
        AlertLog.news(f, from: "클라우드킷", now: t + 60, ud)
        XCTAssertEqual(AlertLog.lines(ud).count, 1, "같은 소식은 한 번만")
        AlertLog.news(Self.fam(t + 600), from: "키-값", now: t + 3600, ud)
        let l = AlertLog.lines(ud)
        XCTAssertEqual(l.count, 3)
        XCTAssertTrue(l[1].hasPrefix("12-28 01:11 울림 · 스타 mess") && l[1].contains("똥 1(스타)"), l[1])
    }
}

/// 시험용 무작위 집
struct G {
    var s: UInt64
    mutating func f(_ a: Double, _ b: Double) -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return a + (b - a) * Double((s >> 33) & 0xffffff) / Double(0x1000000) }
    mutating func yes(_ p: Double) -> Bool { f(0, 1) < p }
    mutating func home(_ t: Double) -> Family {
        var f = Family()
        let n = Int(self.f(1, 7))
        for i in 0..<n {
            var p = PetState()
            p.id = "g\(i)x\(Int(self.f(1000, 9999)))"; p.name = ["가", "나", "다", "라", "마", "바"][i]
            p.species = Breeds.all[Int(self.f(0, Double(Breeds.all.count)))].id; p.rate = p.breed.rate; p.lastSim = t
            let age = yes(0.15) ? self.f(5, 60) : self.f(60, 4500)
            p.born = t - age / p.rate * 86400
            p.food = Float(self.f(0.1, 1)); p.water = Float(self.f(0.1, 1)); p.fun = Float(self.f(0.1, 1)); p.love = Float(self.f(0.1, 1))
            p.potty = Float(self.f(0.15, 1)); p.energy = Float(self.f(0.2, 1)); p.health = Float(self.f(0.35, 1)); p.train = Float(self.f(0, 1))
            p.foodBowl = Float(self.f(0, 1)); p.waterBowl = Float(self.f(0, 1)); p.poopDue = false
            p.vaccines = 20; p.checkupAge = age - 10
            p.dewormAge = age - self.f(0, 100); p.teethAge = age - self.f(0, 60); p.nailAge = age - self.f(0, 200); p.earAge = age - self.f(0, 200); p.heartwormAge = age - self.f(0, 300)
            p.jointUntil = t + self.f(-5, 5) * 86400
            f.pets.append(p)
            if yes(0.9) { f.home.placed.append("bowl_food:" + p.key) }
            if yes(0.9) { f.home.placed.append("bowl_water:" + p.key) }
        }
        if yes(0.9) { f.home.placed.append("pad") }
        if yes(0.9) { f.home.placed.append("litterbox") }
        if yes(0.4) { f.home.placed.append("fountain"); f.home.fountain = Float(self.f(0, 1)) }
        f.home.padUses = Int(self.f(0, 4)); f.home.litterUses = Int(self.f(0, 9)); f.home.inv = ["pad": Int(self.f(0, 3)), "litter": Int(self.f(0, 3))]
        f.home.poops = Int(self.f(0, 3)); f.home.poopBy = (0..<f.home.poops).map { _ in f.pets[Int(self.f(0, Double(n)))].id }
        return f
    }
    /// 비전에서 돌봄: 치우고 갈고 먹이고 놀아 줌 (저마다 할 수도, 안 할 수도)
    mutating func care(_ f: inout Family) {
        if yes(0.9) { f.home.poops = 0; f.home.poopBy = [] }
        if yes(0.7) { f.home.padUses = 3 }
        if yes(0.7) { f.home.litterUses = 8 }
        for i in f.pets.indices {
            if yes(0.8) { f.pets[i].food = 0.95; f.pets[i].foodBowl = 1 }
            if yes(0.8) { f.pets[i].water = 0.95; f.pets[i].waterBowl = 1 }
            if yes(0.7) { f.pets[i].fun = 0.9; f.pets[i].love = 0.95 }
        }
    }
}

/// 폰이 울린 것 ↔ 비전이 같은 때 따라잡은 집
struct Compare {
    typealias Plan = (Family, [Sitter.Request], Double, Bool) -> [PlannedAlert]
    var missedKnowing = 0                      // 나온 소식을 바로 받은 폰인데 빠짐
    var due = 0                                // 알렸어야 할 일의 수
    var rang = 0, wrong = 0, missed = 0, blind = 0
    var by: [String: [Int]] = [:]             // 종류 → [울림, 틀림, 빠짐, 소식 못 받아 틀림]
    var why: [String] = [], lost: [String] = []

    mutating func count(_ k: String, _ i: Int) { by[k, default: [0, 0, 0, 0]][i] += 1 }
    func log(_ s: String) {
        print("FORECAST \(s): 울림 \(rang) · 틀림 \(wrong) · 빠짐 \(missed)/\(due) · 소식을 못 받아 틀림 \(blind)")
        for (k, v) in by.sorted(by: { $0.key < $1.key }) { print("FORECAST   \(k): 울림 \(v[0]) · 틀림 \(v[1]) · 빠짐 \(v[2]) · 소식 못 받음 \(v[3])") }
    }

    /// 비전이 지금 켜지면 정말 그런지 (Forecast 와 따로 적은 것)
    static func truth(_ kind: String, _ pet: String, _ f: Family, _ t: Double) -> Bool {
        let h = f.home
        if pet == "home" {
            switch kind {
            case "pad": return h.padUses == 0 || h.padTears > 0
            case "litter": return h.litterUses == 0
            default: return h.poops > 0
            }
        }
        guard let p = f.pet(pet) else { return false }
        let weaned = Stage.of(p.age(t), p.breed.kind).rawValue >= Stage.social.rawValue
        switch kind {
        case "food": return p.food < 0.25
        case "water": return weaned && p.water < 0.25
        case "fun": return weaned && !p.asleep && p.fun < 0.2
        case "love": return !p.asleep && p.love < 0.2
        case "mess": return h.poopBy.contains(pet)
        case "health": return p.health < 0.5
        default: return !Care.dues(p, ag: p.age(t), now: t).isEmpty || !p.ill.isEmpty
        }
    }

    mutating func check(_ a: PlannedAlert, _ home: Family, blind known: Bool) {
        var f = home
        f.catchUp(a.at, risk: false)
        let kind = a.pet == "home" && a.kind == "mess" ? "mess(집)" : a.kind
        rang += 1; count(kind, 0)
        if Compare.truth(a.kind, a.pet, f, a.at) { return }
        if known { blind += 1; count(kind, 3); return }
        wrong += 1; count(kind, 1)
        why.append("\(ForecastTests.hm(a.at)) \(a.name) \(a.kind) '\(a.text)' 똥 \(f.home.poopBy) 패드 \(f.home.padUses) 모래 \(f.home.litterUses)")
    }

    /// 빠진 것: 막 나온 뒤 30분을 지나 새로 그렇게 되어 두 시간 이어졌는데 알림이 없음 (여섯 팸이 아침에 한꺼번에 깨면 10분씩 줄을 서
    /// 늦어질 수 있어 네 시간까지 봄 · 한도 60개를 채운 뒤는 뺌)
    mutating func miss(_ f: Family, from t: Double, to stop: Double, _ l: [PlannedAlert]) {
        var x = PetState.nextGrid(t + 1800), was = f
        guard x < stop else { return }
        was.catchUp(x, risk: false)
        var since: [String: Double] = [:]
        let keys = f.pets.flatMap { p in ["food", "water", "fun", "love", "health", "mess"].map { ($0, p.id) } } + [("pad", "home"), ("litter", "home")]
        func has(_ k: (String, String), _ s: Family, _ x: Double) -> Bool {
            if k.0 == "pad", !s.home.placed.contains("pad") || !s.pets.contains(where: { $0.breed.kind != .cat }) { return false }
            if k.0 == "litter", !s.home.placed.contains("litterbox") || !s.pets.contains(where: { $0.breed.kind == .cat }) { return false }
            return Compare.truth(k.0, k.1, s, x)
        }
        var old = Set(keys.filter { has($0, was, x) }.map { $0.0 + "|" + $0.1 })
        while x < stop {
            x += 900
            was.catchUp(x, risk: false)                  // 나눠 셈해도 같은 집 (testCatchUpSplitsAgree)
            for k in keys {
                let id = k.0 + "|" + k.1, on = has(k, was, x)
                if on, !old.contains(id), since[id] == nil { since[id] = x }
                if !on { since[id] = nil; if k.0 != "fun" && k.0 != "love" { old.remove(id) } }
                if let s0 = since[id], x - s0 == 7200 {
                    due += 1
                    // 같은 종류를 조금 전에 알렸으면(잠깐 나아졌다 다시) 다시 알리지 않는 것이 맞음
                    if !l.contains(where: { $0.kind == k.0 && $0.pet == k.1 && $0.at > s0 - 4 * 3600 && $0.at <= s0 + 4 * 3600 }) {
                        missed += 1; count(k.0, 2); lost.append("\(ForecastTests.hm(s0)) \(id)")
                    }
                    old.insert(id)
                }
            }
        }
    }

    static func untouched(homes: Int, seed: UInt64, plan: Plan) -> Compare {
        var r = Compare(), g = G(s: seed)
        for _ in 0..<homes {
            let t = ForecastTests.at(27, 0, 0) + g.f(0, 86400), f = g.home(t)
            let l = plan(f, [], t + 60, true)
            for a in l { r.check(a, f, blind: false) }
            r.miss(f, from: t, to: l.count >= 48 ? min(t + 27 * 3600, (l.last?.at ?? t) - 7200) : t + 27 * 3600, l)
        }
        return r
    }

    /// 이틀 동안: 비전에 몇 번 들어가 돌보고 나옴. 폰은 소식 푸시를 놓치기도 하고(40%), 몇 시간마다 저절로 깨어 가장 새 소식을 읽음. 마지막 올리기가 실패하기도 함(15%, 키-값에는 있음)
    static func visited(homes: Int, seed: UInt64, push: Double = 0.6, wake: Bool = true, visit: Double = 0, plan: Plan, pick: (Family?, Family?) -> Family?) -> Compare {
        var r = Compare(), g = G(s: seed)
        for _ in 0..<homes {
            let t0 = ForecastTests.at(27, 0, 0) + g.f(0, 86400), end = t0 + 48 * 3600
            // 집의 실제 흐름: (때부터, 그때 상태, 비전을 쓰는 중) · 올린 소식: (때, 클라우드킷, 키-값, 푸시를 받음)
            var real: [(t: Double, f: Family, busy: Bool)] = [], news: [(t: Double, ck: Family?, kv: Family, push: Bool)] = []
            var f = g.home(t0), t = t0
            real.append((t0, f, false)); news.append((t0, f, f, true))
            while true {
                t += g.f(2, 14) * 3600
                if t > end { break }
                f.catchUp(t, risk: false)
                f.open = true
                real.append((t, f, true)); news.append((t, f, f, g.yes(push)))                      // 앱을 켠 순간 (돌보기 전)
                t += g.f(60, 600); f.catchUp(t, risk: false)
                f.open = false; for i in f.pets.indices { f.pets[i].together = true }
                real.append((t, f, true)); news.append((t, f, f, g.yes(push)))                      // 함께하기
                let mid = f
                t += g.f(120, 2400); f.catchUp(t, risk: false)
                g.care(&f)
                for i in f.pets.indices { f.pets[i].together = false }
                let up = g.yes(0.85)
                real.append((t, f, false)); news.append((t, up ? f : nil, f, up && g.yes(push)))     // 나옴
                if !up { news[news.count - 1].ck = mid }
            }
            var wakes = news.filter(\.push).map { $0.t + 5 }
            // 방문 알림(FamNotify): 들어갈 때·나올 때 — 폰 앱이 꺼져 있어도 옴
            for (i, n) in news.enumerated() where i > 0 && n.ck != nil && (n.kv.open || !n.kv.pets.contains { $0.together }) && g.yes(visit) { wakes.append(n.t + 6) }
            var w = t0
            while w < end { w += g.f(1, 7) * 3600; if wake { wakes.append(w) } }
            wakes.sort()
            var heard: [PlannedAlert] = []
            for (i, w) in wakes.enumerated() where w < end {
                guard let n = news.last(where: { $0.t < w }), let got = pick(n.ck, n.kv) else { continue }
                let until = i + 1 < wakes.count ? min(end, wakes[i + 1]) : end
                for a in plan(got, [], w, true) where a.at < until {
                    let now = real.last { $0.t <= a.at }!
                    r.check(a, now.f, blind: now.t > n.t)
                    heard.append(a)
                }
            }
            // 나온 뒤부터 다음에 들어가기 전까지, 네 시간 줄 서기를 볼 수 있는 만큼
            for (i, v) in real.enumerated() where !v.busy {
                let was = r.missed
                r.miss(v.f, from: v.t, to: (i + 1 < real.count ? real[i + 1].t : end) - 7200, heard)
                if wakes.contains(where: { $0 > v.t && $0 < v.t + 1800 }) { r.missedKnowing += r.missed - was }
            }
        }
        return r
    }
}
