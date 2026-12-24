import Foundation
import simd

/// 0.14.45 장소마다 배치를 따로 기억 (형선님 12/24 '장소마다 기억하게 해 줘').
///
/// 전엔 집 고정점·물건 고정점·저장 자리가 하나뿐이라, 다른 집에서 '여기에 새로 자리 잡기'를 누르면 원래 집 배치가 지워졌음.
/// 이제 자리 잡은 곳마다 한 벌씩(FamPlace) 갖고, 켰을 때 고정점이 보이는 곳의 것을 씀. 새로 자리 잡기는 한 벌을 더할 뿐 다른 곳을 건드리지 않음.
///
/// 규칙:
/// 1. 못 찾았다고 저절로 새 곳을 만들지 않음 (앱이 사람에게 물음 — 0.4~0.7 에서 켤 때마다 물건이 밀리던 까닭).
/// 2. 꺼내 둔 물건 목록도 곳마다: 다른 집에서 치운 물건은 집에 그대로 있고, 다른 집에서 새로 꺼낸 물건은 집에선 보관함에 있음.
///    패드만은 한 장이 함께 다님 (쓴 횟수·뜯김이 가족에 하나뿐이라 두 장이 되면 안 됨). 사료·물·모래 양은 원래 가족에 하나라 그대로 따라다님.
/// 3. 똥은 눈 곳에 남음. 앱을 끈 동안 생긴 것은 마지막에 있던 곳의 것.
/// 4. 두 곳의 고정점이 함께 보이면 같은 곳이 둘로 갈라진 것 → 먼저 만든 쪽으로 합침. 물건마다 사람이 더 나중에 손댄 쪽의 자리를 쓰고,
///    아무도 손대지 않은 물건은 먼저 만든 쪽(원래 배치) 자리.
struct FamPlace: Codable, Equatable {
    var id: UUID                                  // 그 곳의 집 고정점
    var pins: [String: UUID] = [:]                // 바닥 물건마다 제 고정점
    var layout: [String: [Float]] = [:]           // Household.layout 과 같은 꼴 (그 곳 집 고정점 기준)
    var out: [String] = []                        // 그 곳에 꺼내 둔 물건
    var pets: [String] = []                       // 마지막으로 있었을 때의 팸 열쇠 (그 뒤 입양한 팸의 물건을 알아보려고)
    var poops = 0
    var poopBy: [String] = []
    var touch: [String: Double] = [:]             // 사람이 그 곳에서 그 물건을 마지막으로 놓거나 치운 때
    var made: Double = 0
    var seen: Double = 0

    init(id: UUID) { self.id = id }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func g<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        id = try c.decode(UUID.self, forKey: .id)
        pins = g(.pins, [:]); layout = g(.layout, [:]); out = g(.out, []); pets = g(.pets, [])
        poops = g(.poops, 0); poopBy = g(.poopBy, []); touch = g(.touch, [:])
        made = g(.made, 0); seen = g(.seen, 0)
    }
}

struct FamPlaces: Codable, Equatable {
    /// 가족 살림 가운데 곳마다 다른 것 (지금 있는 곳의 것이 Household 에 들어 있음)
    struct Bag: Equatable {
        var placed: [String]
        var poops: Int
        var poopBy: [String]
        var pets: [String]
    }
    /// 집 고정점의 지금 세계 자리 (y 는 높이)
    struct Spot { var pose: ItemPlace.Pose; var y: Float }
    struct Merged {
        var keep: UUID                            // 남은 곳
        var drop: [UUID]                          // 더는 안 쓰는 고정점 (기기에서 지움)
        var bag: Bag                              // 합친 뒤 이 곳의 살림 (now == keep 일 때만 가족에 넣음)
        var fromNewer: Set<String>                // 나중에 만든 쪽 자리를 쓴 물건
        var keys: Set<String>
        var newer: UUID
    }

    var list: [FamPlace] = []
    /// 가족 살림(Household)에 지금 들어 있는 것이 어느 곳의 것인지 = 마지막에 있던 곳
    var now: UUID?

    /// 늘 하나뿐이라 장소와 상관없이 함께 다니는 물건
    static let travels: Set<String> = ["pad"]

    func index(_ id: UUID) -> Int? { list.firstIndex { $0.id == id } }
    func has(_ id: UUID) -> Bool { index(id) != nil }
    func place(_ id: UUID) -> FamPlace? { index(id).map { list[$0] } }
    func ownsPin(_ id: UUID) -> Bool { list.contains { $0.pins.values.contains(id) } }

    /// 고정점이 보이는 곳들 가운데 이번에 쓸 곳: 마지막에 있던 곳, 아니면 가장 최근에 간 곳
    func choose(_ found: Set<UUID>) -> UUID? {
        if let n = now, found.contains(n), has(n) { return n }
        return list.filter { found.contains($0.id) }.max { ($0.seen, $0.id.uuidString) < ($1.seen, $1.id.uuidString) }?.id
    }

    private static func petOf(_ key: String) -> String? {
        let p = key.split(separator: ":", maxSplits: 1)
        return p.count == 2 ? String(p[1]) : nil
    }

    /// 가족 살림을 마지막에 있던 곳의 기록에 담아 둠
    private mutating func stash(_ g: Bag) {
        guard let n = now, let i = index(n) else { return }
        list[i].out = g.placed
        list[i].poops = g.poops
        list[i].poopBy = g.poopBy
        list[i].pets = g.pets
    }

    /// 지금 있는 곳의 기록 고침 (앱이 자리를 저장할 때마다)
    mutating func update(_ id: UUID, pins: [String: UUID], layout: [String: [Float]], _ g: Bag, t: Double) {
        guard now == id, let i = index(id) else { return }
        stash(g)
        list[i].pins = pins
        list[i].layout = layout
        list[i].seen = t
    }

    /// 사람이 물건을 놓거나 치움
    mutating func touched(_ id: UUID, _ key: String, t: Double) {
        guard let i = index(id) else { return }
        list[i].touch[key] = t
    }

    /// 아는 곳에 들어감. 반환: 가족에 넣을 그 곳의 살림. 마지막에 있던 곳이면 그대로 (앱을 끈 동안 생긴 똥·입양 키트도 이 곳 것)
    mutating func enter(_ id: UUID, _ g: Bag, owned: (String) -> Bool, t: Double) -> Bag {
        guard let i = index(id) else { return g }
        list[i].seen = t
        if now == id || now == nil { now = id; return g }
        stash(g)
        now = id
        let p = list[i]
        // 그 사이 없어진 물건(헤어진 팸 것)은 뺌
        var out = p.out.filter { !FamPlaces.travels.contains($0) && owned($0) }
        for k in g.placed where !out.contains(k) {
            if FamPlaces.travels.contains(k) { out.append(k) }
            else if let pk = FamPlaces.petOf(k), !p.pets.contains(pk) { out.append(k) }        // 이 곳에 온 적 없는 팸의 그릇·잠자리
        }
        return Bag(placed: out, poops: p.poops, poopBy: p.poopBy, pets: g.pets)
    }

    /// 새 곳 (사람이 '여기에 새로 자리 잡기'를 누름 · 맨 처음). 꺼내 둔 물건은 함께 가져오고, 똥은 있던 곳에 둠
    mutating func make(_ id: UUID, _ g: Bag, t: Double) -> Bag {
        guard !has(id) else { return g }
        stash(g)
        var b = g
        if now != nil { b.poops = 0; b.poopBy = [] }
        var p = FamPlace(id: id)
        p.made = t
        p.seen = t
        list.append(p)
        now = id
        stash(b)
        return b
    }

    /// 헤어진 팸의 물건 자리를 모든 곳에서 뺌
    mutating func forget(pet pk: String) {
        func mine(_ k: String) -> Bool { FamPlaces.petOf(k) == pk || k.contains(":" + pk) }
        for i in list.indices {
            list[i].pins = list[i].pins.filter { !mine($0.key) }
            list[i].layout = list[i].layout.filter { !mine($0.key) }
            list[i].touch = list[i].touch.filter { !mine($0.key) }
            list[i].out.removeAll(where: mine)
            list[i].pets.removeAll { $0 == pk }
        }
    }

    /// 저장 자리 [x, y, z, 방향] 을 다른 집 고정점 기준으로
    static func convert(_ l: [Float], from s: Spot, to d: Spot) -> [Float] {
        guard l.count >= 4 else { return l }
        let r = ItemPlace.relative(ItemPlace.world(ItemPlace.Pose(l[0], l[2], l[3]), from: s.pose), to: d.pose)
        return [r.x, l[1] + s.y - d.y, r.z, r.yaw]
    }

    /// 같은 곳이 둘로 갈라진 것을 합침 (두 집 고정점이 함께 보일 때만 부름)
    mutating func merge(_ a: UUID, _ b: UUID, spots: [UUID: Spot], _ g: Bag, t: Double) -> Merged? {
        guard a != b, has(a), has(b), let sa = spots[a], let sb = spots[b] else { return nil }
        stash(g)
        guard let pa = place(a), let pb = place(b) else { return nil }
        let aFirst = (pa.made, pa.id.uuidString) <= (pb.made, pb.id.uuidString)
        let old = aFirst ? pa : pb, new = aFirst ? pb : pa
        let so = aFirst ? sa : sb, sn = aFirst ? sb : sa
        let here = now == a || now == b

        var order = old.out
        for k in new.out where !order.contains(k) { order.append(k) }
        let keys = Set(order).union(old.touch.keys).union(new.touch.keys)
        var fromNewer = Set<String>()
        for k in keys {
            let to = old.touch[k] ?? -1, tn = new.touch[k] ?? -1
            if tn > to || (tn == to && !old.out.contains(k)) { fromNewer.insert(k) }
        }
        func win(_ k: String) -> FamPlace { fromNewer.contains(k) ? new : old }

        var m = old
        m.out = order.filter { k in
            if here && FamPlaces.travels.contains(k) { return g.placed.contains(k) }
            return win(k).out.contains(k)
        }
        let kept = Set(m.out)
        m.pins = [:]
        m.layout = [:]
        for k in m.out {
            let w = win(k)
            if let p = w.pins[k] { m.pins[k] = p }
            if let l = w.layout[k] { m.layout[k] = fromNewer.contains(k) ? FamPlaces.convert(l, from: sn, to: so) : l }
        }
        // 곁 물건 기준 자리: 두 물건이 모두 같은 쪽 자리를 쓸 때만 맞음
        for (src, isNew) in [(old, false), (new, true)] {
            for (k, v) in src.layout where k.hasPrefix("_rel:") {
                let q = k.dropFirst(5).split(separator: "|", maxSplits: 1).map(String.init)
                guard q.count == 2, kept.contains(q[0]), kept.contains(q[1]) else { continue }
                if fromNewer.contains(q[0]) == isNew && fromNewer.contains(q[1]) == isNew { m.layout[k] = v }
            }
        }
        for (k, v) in new.layout where k.hasPrefix("_dog:") { m.layout[k] = FamPlaces.convert(v, from: sn, to: so) }
        for (k, v) in old.layout where k.hasPrefix("_dog:") { m.layout[k] = v }
        // 똥: 두 쪽 것 모두 (많아야 6)
        m.poops = min(6, old.poops + new.poops)
        var by: [String] = []
        for i in 0..<m.poops {
            let isNew = i >= old.poops
            let j = isNew ? i - old.poops : i
            let src = isNew ? new : old
            by.append(j < src.poopBy.count ? src.poopBy[j] : "")
            if let l = src.layout["_poop\(j)"] { m.layout["_poop\(i)"] = isNew ? FamPlaces.convert(l, from: sn, to: so) : l }
        }
        m.poopBy = by
        m.pets = old.pets + new.pets.filter { !old.pets.contains($0) }
        m.touch = old.touch.merging(new.touch) { max($0, $1) }
        m.seen = t

        let used = Set(m.pins.values)
        var drop = [new.id]
        for p in Array(old.pins.values) + Array(new.pins.values) where !used.contains(p) { drop.append(p) }
        if let i = index(old.id) { list[i] = m }
        list.removeAll { $0.id == new.id }
        if here { now = old.id }
        return Merged(keep: old.id, drop: drop, bag: Bag(placed: m.out, poops: m.poops, poopBy: m.poopBy, pets: g.pets),
                      fromNewer: fromNewer, keys: keys, newer: new.id)
    }
}

/// 기기 안에만 저장 (공간 고정점이 기기마다 다름 — 아이클라우드·아이폰에는 지금 있는 곳의 살림만 Household 로 감)
enum PlaceStore {
    static let key = "af.places"
    /// 0.14.43 까지의 저장: 집 고정점 하나와 물건 고정점 목록. 지금 있는 곳의 것을 여기에도 계속 써 둠 (af.places 를 못 읽을 때의 예비)
    static let homeKey = "af.home", pinsKey = "af.anchors.home"

    /// 읽기. af.places 가 없으면 예전 저장(집 하나)을 첫 장소로 옮김 — 고정점·자리·꺼내 둔 물건 모두 그대로
    static func load(_ ud: UserDefaults = .standard, bag g: FamPlaces.Bag, layout: [String: [Float]]) -> FamPlaces {
        if let d = ud.data(forKey: key), let p = try? JSONDecoder().decode(FamPlaces.self, from: d), !p.list.isEmpty { return p }
        guard let s = ud.string(forKey: homeKey), let id = UUID(uuidString: s) else { return FamPlaces() }
        var p = FamPlace(id: id)
        for (k, v) in (ud.dictionary(forKey: pinsKey) as? [String: String]) ?? [:] { if let u = UUID(uuidString: v) { p.pins[k] = u } }
        p.layout = layout
        p.out = g.placed
        p.pets = g.pets
        p.poops = g.poops
        p.poopBy = g.poopBy
        return FamPlaces(list: [p], now: id)
    }

    static func save(_ p: FamPlaces, _ ud: UserDefaults = .standard) {
        guard let d = try? JSONEncoder().encode(p) else { return }
        ud.set(d, forKey: key)
        guard let n = p.now, let here = p.place(n) else { return }
        ud.set(n.uuidString, forKey: homeKey)
        ud.set(here.pins.mapValues { $0.uuidString }, forKey: pinsKey)
    }

    /// 마지막 팸과 헤어짐: 모든 곳을 지움 (기기에 남은 고정점은 앱이 다시 켜질 때 '모르는 고정점'으로 정리됨)
    static func wipe(_ ud: UserDefaults = .standard) {
        for k in [key, homeKey, pinsKey] { ud.removeObject(forKey: k) }
    }
}
