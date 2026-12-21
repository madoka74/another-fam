import XCTest
import Foundation
@testable import FamCore

/// 상점·보관함·저장 규칙 검사 (0.13.90) — 앱의 Sim.swift 를 CI 가 복사해 넣어 그대로 검사함
final class CatalogTests: XCTestCase {
    /// [0.13.86] 산 물건은 모두 보관함에서 쓸 길(단추)이 있어야 — 레이저 포인터·발톱깎이·귀 세정제는 사 놓고 꺼낼 수 없었음
    func testEveryItemHasStorageRoute() {
        for it in Catalog.items where !it.personal {
            XCTAssertNotNil(Catalog.storageRoute(it.id), "\(it.id)(\(it.name)) 보관함에서 꺼낼 단추가 없음")
        }
    }

    /// 바닥에 꺼내 놓는 살림 중 몸이 부딪히는 것은 정의서가 있어야 (새 살림을 넣고 정의서를 빠뜨리면 몸이 그대로 뚫고 지나감)
    func testPlaceablesHaveSpecs() {
        // 판판해 밟고 지나가는 것·장난감·패드처럼 몸이 막히지 않는 것
        let flat: Set<String> = ["blanket", "cushion", "pad", "ball", "rope", "squeak", "chewbone", "blanky", "frisbee", "squeak_ball", "rope_ring",
                                 "antler", "ball_mini", "snuffle", "scratcher", "catnip", "treatball", "wand", "laser", "mat", "toy_mouse", "feather"]
        for id in Catalog.placeable {
            if flat.contains(id) { continue }
            XCTAssertNotNil(Specs.of(id), "\(id) 정의서(ItemSpec)가 없음 — 몸이 들어가지 않는 모양·면·입구를 넣어야")
        }
        // 정의서의 쓸 수 있는 팸 = 상점의 쓸 수 있는 종류
        for s in Specs.all {
            guard let ks = Catalog.kindsOf[s.base] else { continue }
            XCTAssertEqual(s.forCat, ks.contains(.cat), "\(s.base) 고양이 쓰임이 상점과 다름")
            XCTAssertEqual(s.forDog, ks.contains(.dog), "\(s.base) 강아지 쓰임이 상점과 다름")
        }
    }

    /// [0.13.84·0.13.86] 살림 기록은 저장 → 불러오기에 그대로 남아야 (숨긴 간식 자리·종류, 물그릇 물, 모래)
    func testHouseholdRoundTrip() throws {
        var h = Household()
        h.fountain = 0.6; h.snuffle = 2; h.snuffleAt = [0.1, -0.05, -0.12, 0.08]; h.snuffleOf = ["treat", "treat_cat"]
        h.treatball = 1; h.treatballOf = ["treat"]; h.litterUses = 5
        h.cans = ["food_adult": 3, "shampoo": 2]
        let d = try JSONEncoder().encode(h)
        let back = try JSONDecoder().decode(Household.self, from: d)
        XCTAssertEqual(back, h)
        // 옛 저장(새 칸이 없음)도 기본값으로 읽힘
        let old = try JSONDecoder().decode(Household.self, from: Data("{\"points\": 3}".utf8))
        XCTAssertEqual(old.points, 3)
        XCTAssertTrue(old.snuffleAt.isEmpty)
        XCTAssertTrue(old.cans.isEmpty)
    }

    /// [0.13.87] 모래 화장실 덩어리 = 한 번 깔고 쓰는 번 (8)
    func testLitterCount() {
        XCTAssertEqual(Catalog.litterPer, 8)
    }

    /// [0.13.91] 패드 번 수: 물어뜯긴 패드는 '못 씀'일 뿐 남은 번 수가 줄지 않고(갓 간 패드가 '3번 다 씀'으로 보였음),
    /// 안 켠 동안에도 뜯긴 패드엔 싸지 않음. 멀쩡한 패드는 한 번 쌀 때 한 번만 줆
    func testPadUses() {
        func fam(tears: Int) -> Family {
            var f = Family()
            var p = PetState()
            p.born = 1_000_000 - 200 * 86400; p.lastSim = 1_000_000; p.potty = 0.13; p.asleep = false; p.train = 1   // 0.14.29: 훈련만큼 패드로 — 다 마친 강아지
            f.pets = [p]
            f.home.padUses = 3; f.home.padTears = tears; f.home.placed = ["pad"]
            return f
        }
        var a = fam(tears: 0)
        a.catchUp(1_000_000 + 1800, risk: false)
        XCTAssertEqual(a.home.padUses, 2, "30분 동안 한 번 쌌으면 한 번만 줄어야")
        var b = fam(tears: 1)
        b.catchUp(1_000_000 + 1800, risk: false)
        XCTAssertEqual(b.home.padUses, 3, "뜯긴 패드엔 싸지 않음 (번 수 그대로)")
        // 0.14.29: 밥을 먹은 뒤가 아닌 볼일은 소변 — 바닥 똥(poops)은 늘지 않고 청결만 줄어듦 (전엔 안 켠 동안 바닥 볼일을 다 똥으로 셌음)
        XCTAssertLessThan(b.pets[0].clean, a.pets[0].clean - 0.04, "뜯긴 패드 대신 바닥에 실수 (청결이 줄어듦)")
        XCTAssertEqual(b.home.poops, 0, "밥 먹은 뒤가 아닌 볼일은 소변 — 바닥 똥으로 세지 않음")
        // 밥을 먹고 난 뒤의 볼일은 대변 — 바닥 똥
        var c = fam(tears: 1)
        c.pets[0].food = 0.2; c.home.placed.append("bowl_food"); c.pets[0].foodBowl = 1
        c.catchUp(1_000_000 + 1800, risk: false)
        XCTAssertEqual(c.home.poops, 1, "밥 먹은 뒤 볼일은 대변 하나")
        XCTAssertEqual(PetState().with(b.home).padTears, 1, "팸 상태 문구도 뜯긴 패드를 앎")
    }

    /// [0.14.32] 형선님 12/20 결정: 안 켠 동안 다 쓴 패드를 저절로 갈지 않음 (0.14.29 의 자동 갈기 뺌) — 보관함에 새 패드가 있어도 바닥에 봄.
    /// 갈기는 아이폰 펫시터에게 부탁 (SitterTests)
    func testAwayDoesNotReplaceUsedUpPad() {
        var f = Family()
        var p = PetState()
        p.born = 1_000_000 - 200 * 86400; p.lastSim = 1_000_000; p.potty = 0.13; p.asleep = false; p.train = 1
        f.pets = [p]
        f.home.padUses = 0; f.home.placed = ["pad"]; f.home.inv["pad"] = 2
        let notes = f.catchUp(1_000_000 + 1800, risk: false)
        XCTAssertEqual(f.home.padUses, 0, "저절로 갈지 않음")
        XCTAssertEqual(f.home.inv["pad"], 2, "보관함 패드 그대로")
        XCTAssertTrue(notes.joined().contains("패드 다 씀"), "\(notes)")
    }

    /// [0.13.91] 쉬는 곳·먹는 곳에는 볼일을 보지 않음 — 쿠션 위에 쌌음. 잠자리로 쓰는 살림은 모두 이 목록에 있어야, 볼일 보는 곳(패드·화장실)은 없어야
    func testNoPottyPlaces() {
        let ids = Set(Catalog.items.map { $0.id })
        for id in Catalog.noPotty { XCTAssertTrue(ids.contains(id), "\(id) 상점에 없는 물건") }
        for id in ["bed", "blanket", "cushion", "house", "bowl_food", "bowl_water"] { XCTAssertTrue(Catalog.noPotty.contains(id), "\(id) 위에 볼일을 볼 수 있음") }
        for id in ["pad", "litterbox"] { XCTAssertFalse(Catalog.noPotty.contains(id), "\(id) 는 볼일 보는 곳") }
    }

    /// [0.13.99] 꺼내고 넣을 때 소리: 모든 물건(과 사료 봉지·물병·패드 한 장·모래 봉지)의 소리 파일이 앱에 있어야 — 새 물건을 넣고 소리를 빠뜨려도
    /// 종류로 정해지지만, 이름을 잘못 적으면 소리 없이 지나가므로
    func testHandleSoundsExist() {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../AnotherFam/Sounds").standardized
        for id in Catalog.items.map(\.id) + ["foodbag", "jug", "padsheet", "litterbag"] {
            let n = Catalog.handleSound(id).name
            XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(n + "1.wav").path), "\(id) 소리 '\(n)' 파일이 없음")
        }
    }

    /// [0.14.12] 쓰임 갈래 (형선 원칙): 한 번 사면 계속 쓰는 것 = 비소모품, 그 밖엔 패키지·남는 것 없는 패키지·한 통 중 하나.
    /// 한 통은 여러 번 든 것이어야(사료 끼·샴푸 회), 약·간식은 효과만, 봉투·패드·물티슈·주사기·검진 도구·모래는 패키지
    func testUseKinds() {
        for it in Catalog.items {
            let k = Catalog.useKind(it.id)
            XCTAssertEqual(k == .durable, it.permanent, "\(it.id): 비소모품은 한 번 사면 계속 쓰는 것과 같아야")
            if k == .can { XCTAssertGreaterThan(it.qty, 1, "\(it.id): 한 통엔 여러 번이 들어야") }
        }
        for id in ["food_puppy", "food_adult_l", "food_cat", "shampoo", "earclean", "toothpaste"] { XCTAssertEqual(Catalog.useKind(id), .can, id) }
        for id in ["treat", "jerky", "cat_dental", "deworm", "heartworm", "joint", "probiotic"] { XCTAssertEqual(Catalog.useKind(id), .packGone, id) }
        for id in ["pad", "bag", "wipes", "vaccine", "checkup", "litter"] { XCTAssertEqual(Catalog.useKind(id), .pack, id) }
        for id in ["nailclip", "brush", "bottle", "ball", "wand", "bowl_food"] { XCTAssertEqual(Catalog.useKind(id), .durable, id) }
        XCTAssertEqual(Catalog.perCan("food_adult"), 4)
        XCTAssertEqual(Catalog.perCan("shampoo"), 5)
    }

    /// [0.14.12] 한 통: 꺼낼 때 새 통을 뜯고(보관함에 세 봉지 = 21끼여도 한 봉지 7끼만), 쓸 때마다 통과 보관함에서 하나씩, 통이 비면 더 못 씀.
    /// 다시 꺼내면 새 통. 넣었다 꺼내면 뜯은 통 그대로 이어 씀
    func testCanContainer() {
        var h = Household()
        h.inv["food_x"] = 21
        XCTAssertTrue(h.openCan("food_x", per: 7))
        XCTAssertEqual(h.left("food_x"), 7)
        for _ in 0..<5 { XCTAssertTrue(h.useOpen("food_x")) }
        XCTAssertTrue(h.openCan("food_x", per: 7), "넣었다 다시 꺼냄: 뜯은 통 그대로")
        XCTAssertEqual(h.left("food_x"), 2)
        XCTAssertTrue(h.useOpen("food_x")); XCTAssertTrue(h.useOpen("food_x"))
        XCTAssertFalse(h.useOpen("food_x"), "통이 비면 더 못 씀 (보관함엔 남아도)")
        XCTAssertEqual(h.count("food_x"), 14)
        XCTAssertTrue(h.openCan("food_x", per: 7), "새 통")
        XCTAssertEqual(h.left("food_x"), 7)
        // 보관함이 통 하나보다 적으면 남은 만큼
        var g = Household()
        g.inv["shampoo"] = 3
        XCTAssertTrue(g.openCan("shampoo", per: 5))
        XCTAssertEqual(g.left("shampoo"), 3)
        g.inv["shampoo"] = 0
        XCTAssertEqual(g.left("shampoo"), 0, "보관함보다 많이 남을 수 없음")
        XCTAssertFalse(g.openCan("shampoo", per: 5))
    }

    /// [0.14.12] 모든 물건·모든 때(꺼냄·넣음·효과·쓰는 중·마침·안 됨·휴지통·떨어짐)의 소리 파일이 앱에 있고 소리 목록(index.txt)에 올라 있어야
    func testItemSoundsExist() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../AnotherFam/Sounds").standardized
        let index = Set(try String(contentsOf: dir.appendingPathComponent("index.txt"), encoding: .utf8).split(whereSeparator: \.isWhitespace).map(String.init))
        for id in Catalog.items.map(\.id) + ["foodbag", "jug", "padsheet", "litterbag"] {
            for at in Catalog.SoundAt.allCases {
                let n = Catalog.sound(id, at).name
                // 소리 이름 = 끝 번호를 뗀 이름 (chime 처럼 번호 없는 하나짜리도 있음)
                let file = [n + "1", n].first { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0 + ".wav").path) }
                XCTAssertNotNil(file, "\(id) \(at) 소리 '\(n)' 파일이 없음")
                if let file { XCTAssertTrue(index.contains(file), "\(id) \(at) 소리 '\(file)' 가 index.txt 에 없음") }
            }
        }
    }

    /// [0.13.99] 살림 셈 (사용자 규칙): 한 마리 30분 = 사료 이틀치 남짓, 하루 35분(산책·탐험 5분)이면 성체 한 마리 밥·패드(모래)·건강 관리를
    /// 다 하고도 사흘에 장난감 하나(150P)쯤 살 만큼 남아야. 값·빠르기·건강 관리 주기를 바꾸면 여기서 걸림
    func testDailyBudgetOnePet() {
        let perMin = 60 / Sim.secPerPoint
        // 30분 벌이 = 어덜트 사료 한 봉지(4끼) 값 ±20%
        let bag = Double(Catalog.item("food_adult")!.price)
        XCTAssertEqual(30 * perMin, bag, accuracy: bag * 0.2, "30분 벌이가 사료 이틀치와 맞지 않음")
        let income = 35 * perMin
        let R = 13.0                                       // 현실 하루 = 팸 13일
        func price(_ id: String) -> Double { Double(Catalog.item(id)!.price) / Double(max(1, Catalog.item(id)!.qty)) }
        for (kind, cocker) in [(Kind.dog, false), (Kind.dog, true), (Kind.cat, false)] {
            let d = Stage.adult.decay(kind)
            let awake = 14.0, asleep = 10.0
            let span = awake + asleep * 0.45
            let meals = Double(d.food) * span / Double(Stage.adult.meal)
            let elim = (Double(d.potty) * span + 0.2 * meals) / 0.88
            let food = meals * min(price("food_adult"), price("food_adult_l"))
            let potty = kind == .cat ? elim / Double(Catalog.litterPer) * Double(Catalog.item("litter")!.price) / Double(Catalog.item("litter")!.qty) : elim / 3 * price("pad")
            // 0.14.33 (형선님 12/21 1안): 양치·귀·심장사상충은 현실 날짜로 되풀이, 구충·접종·검진은 팸 나이
            var care = price("deworm") * R / 90 + price("vaccine") * R / 365 + price("checkup") * R / 365 + price("toothpaste") / Care.teethDays
            care += price("earclean") / (cocker ? Care.earDropDays : Care.earDays)
            if kind == .dog { care += price("heartworm") / Care.heartwormDays }
            let left = income - food - potty - care
            XCTAssertGreaterThan(left, 50, "\(kind)\(cocker ? " 코카" : "") 하루 남는 포인트 \(Int(left)) (밥 \(Int(food)) · 배변 \(Int(potty)) · 건강 \(Int(care)))")
        }
    }

    /// [0.14.29] 안 켠 동안도 배변 훈련만큼 패드로 (형선님 '훈련만큼') — 훈련 0 인 어린 강아지는 여러 번 중 일부만 패드, 400일 넘으면 늘 패드
    func testAwayPadFollowsTraining() {
        func run(ageDays: Double, train: Float) -> (pad: Int, floor: Int) {
            var pad = 0, floor = 0
            for k in 0..<200 {
                var f = Family()
                var p = PetState()
                // 나이(일)는 현실 하루에 breed.rate 일씩 먹음
                p.born = 1_000_000 - ageDays / p.breed.rate * 86400; p.lastSim = 1_000_000 + Double(k); p.potty = 0.13; p.asleep = false; p.train = train
                f.pets = [p]
                f.home.padUses = 3; f.home.placed = ["pad"]
                f.catchUp(1_000_000 + Double(k) + 1800, risk: false)
                if f.home.padUses == 2 { pad += 1 } else { floor += 1 }
            }
            return (pad, floor)
        }
        let young = run(ageDays: 200, train: 0)
        XCTAssertGreaterThan(young.pad, 20, "훈련 0 이어도 4번에 1번꼴은 패드")
        XCTAssertGreaterThan(young.floor, 100, "훈련 0 이면 대부분 바닥 (켜 둔 동안과 같은 규칙)")
        XCTAssertEqual(run(ageDays: 500, train: 0).floor, 0, "400일 넘으면 늘 패드")
    }
}
