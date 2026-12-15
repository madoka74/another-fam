import Foundation
import simd

// MARK: 물건 정의서 (0.13.90 — 물건 모양에 관한 하나뿐인 기준)
// 바닥에 놓는 살림마다 한 장: 몸이 들어가지 못하는 조각(Block), 오르는 면(Deck), 드나드는 입구(Doorway), 쓸 수 있는 팸.
// 생김새(Props), 길찾기 원(PlaySession), 몸 겹침·다가설 자리·드나들기·뛰는 길(Dog), 자동 검사(Spec/Tests)가 모두 이것에서 계산함 —
// 다른 곳에 크기 숫자를 따로 두지 않음. 새 살림은 여기에 한 장을 더하고, 쓰는 동작은 Fit 의 공통 단계(곁에 서기·입 대기·
// 입구로 드나들기·면에 오르내리기)를 엮어 만듦. 검사(FamCoreTests)가 모든 몸 크기로 통과해야 배포됨

/// 몸이 들어가지 못하는 조각 (물건 기준): 바닥면 가운데·반 크기(둥글면 반지름 = h.x), 높이 y0 ~ y1
struct Block: Sendable {
    var c: SIMD2<Float>
    var h: SIMD2<Float>
    var y0: Float
    var y1: Float
    var round = false
}

/// 오르는 면 (물건 기준): 가운데·높이·선 자리 반 크기(가장자리에서 안쪽), 판 실제 깊이(네 발이 서는지), 계단 칸 번호, 처지는 천
struct Deck: Sendable {
    var c: SIMD2<Float>
    var y: Float
    var half: SIMD2<Float>
    var depth: Float
    var stair = 0
    var sling = false
}

/// 드나드는 입구 (물건 기준): 입구 바깥 면 가운데, 안쪽 방향, 폭, 문틀 높이, 안 바닥 높이.
/// rest = 들어가 쉬는 몸 가운데 (막힌 집), exit = 반대쪽 입구 (꿰뚫린 터널 — 지나감)
struct Doorway: Sendable {
    var c: SIMD2<Float>
    var inward: SIMD2<Float>
    var width: Float
    var height: Float
    var floor: Float = 0
    var rest: SIMD2<Float>?
    var exit: SIMD2<Float>?
}

struct ItemSpec: Sendable {
    let base: String
    var blocks: [Block] = []
    var decks: [Deck] = []
    var doors: [Doorway] = []
    var forCat = true
    var forDog = true
    /// 몸이 들어가 쓰는 동안(잠자리에 눕기·화장실 안) 겹침을 보지 않는 물건 — 그 밖엔 늘 막음
    var useInside = false
    /// 먹고 마시는 그릇: 앞발이 설 테두리 (가운데에서) — 몸 가운데는 여기 + 앞발(0.10 × 크기), 고개를 숙이면 입이 그릇 가운데 둘레
    var feedRim: Float? = nil
    /// 먹고 마시는 곳 반지름 (입이 이 안에 닿아야)
    var feedR: Float = 0
    func feedStand(_ b: PetBody) -> Float? { feedRim.map { $0 + 0.10 * b.g } }
}

enum Specs {
    // 해먹 (0.13.86~): 매단 높이 · 빈 채 처짐 · 누웠을 때 처짐 · 천 반 크기
    static let hammockTop: Float = 0.455, hammockSagEmpty: Float = 0.04, hammockSagFull: Float = 0.085
    static let slingHalf = SIMD2<Float>(0.20, 0.15)
    /// 누운 팸이 딛는 높이 (가장 깊은 곳보다 조금 위 — 발·배 둘레 천 높이)
    static var hammockBed: Float { hammockTop - hammockSagFull * 0.62 }
    /// 해먹 천 모양: 귀퉁이 0, 가운데 1 만큼 처짐 (u, v = 천 반 크기로 나눈 자리, -1…1)
    static func slingDepth(_ u: Float, _ v: Float) -> Float {
        let u = max(-1, min(1, u)), v = max(-1, min(1, v))
        return (1 - u * u * v * v) * (1 - 0.35 * u * u * u * u) * (1 - 0.35 * v * v * v * v)
    }
    /// 천 위 높이 (물건 기준 x z, 누웠을 때 처짐): 가운데 둘레는 hammockBed, 가장자리로 갈수록 천을 따라 오름
    static func slingTop(_ l: SIMD2<Float>) -> Float {
        hammockTop - hammockSagFull * min(slingDepth(l.x / slingHalf.x, l.y / slingHalf.y), 0.62)
    }

    // 캣타워 (0.13.86 엇갈린 발판): 기둥 (x, z, 아래, 위) · 발판 (가운데, 높이, 크기)
    // 0.13.90: 검사(뛰는 길이 위 발판에 부딪히지 않음)로 다시 잡음 — 발판끼리 옆으로 겹치지 않게(2cm 틈), 위아래 36cm (다 큰 고양이 키 28cm + 뛰는 여유)
    // 0.13.91: 한 층 더 (네 발판, 꼭대기 둥지 1.42m) — 발판이 받침 네 귀를 차례로 돌며 오름(위아래 34cm). 기둥은 저마다 제 발판만 받쳐 다른 발판을 뚫지 않음
    static let towerPosts: [(Float, Float, Float, Float)] = [(0.15, 0.15, 0.03, 0.385), (-0.15, 0.15, 0.03, 0.725), (-0.15, -0.15, 0.03, 1.065), (0.15, -0.15, 0.03, 1.405)]
    static let towerDecks: [(c: SIMD2<Float>, y: Float, size: SIMD2<Float>)] = [
        (SIMD2<Float>(0.13, 0.13), 0.40, SIMD2<Float>(0.24, 0.24)),
        (SIMD2<Float>(-0.13, 0.13), 0.74, SIMD2<Float>(0.24, 0.24)),
        (SIMD2<Float>(-0.13, -0.13), 1.08, SIMD2<Float>(0.24, 0.24)),
        (SIMD2<Float>(0.13, -0.13), 1.42, SIMD2<Float>(0.24, 0.24)),
    ]
    static let towerPostR: Float = 0.045
    /// 캣휠 (0.13.95): 안쪽 바닥 높이 · 안쪽 반지름 · 바퀴 가운데 높이 · 폭 반
    static let wheelTrackY: Float = 0.10, wheelR: Float = 0.39, wheelCY: Float = 0.49, wheelHalfW: Float = 0.14
    /// 캣휠 조각: 받침 · 바닥 밑 · 둥근 안쪽 벽(3cm 마다, 그 자리 안쪽 면 높이까지 — 옆까지 오르면 바퀴 꼭대기까지) · 바퀴 받이 · 윗부분
    static var wheelBlocks: [Block] {
        let R = wheelR, T = wheelTrackY, hw = wheelHalfW
        var b = [Block(c: .zero, h: SIMD2<Float>(0.20, R + 0.05), y0: 0, y1: 0.05),
                 Block(c: .zero, h: SIMD2<Float>(hw, 0.15), y0: T - 0.04, y1: T)]
        // 0.14.2: 둥근 벽은 15cm 부터 (안쪽 바닥 판 ±15cm 끝 — 바닥 높이 top(at:) 도 ±16cm 까지 평평). 0.14.0 에 뒷발끝을 0.10 → 0.14 로
        // 바로잡자 12cm 부터 솟던 첫 조각(1.9cm)에 다 큰 고양이(크기 0.9 넘음) 뒷발이 닿아 '캣휠에 안 맞는 몸'이 되어, 올려놓으면 늘 바로
        // 내려오고 스스로는 타지 않았음
        var z: Float = 0.15
        while z < R {
            let rise = R - (max(0, R * R - z * z)).squareRoot()
            for sz: Float in [-1, 1] {
                b.append(Block(c: SIMD2<Float>(0, sz * (z + R + 0.04) / 2), h: SIMD2<Float>(hw, (R + 0.04 - z) / 2),
                               y0: T - 0.03, y1: z < R * 0.93 ? T + rise : T + 2 * R + 0.04))
            }
            z += 0.03
        }
        for sz: Float in [-1, 1] { b.append(Block(c: SIMD2<Float>(0, sz * 0.3 * R), h: SIMD2<Float>(0.16, 0.05), y0: 0.05, y1: T)) }
        b.append(Block(c: .zero, h: SIMD2<Float>(hw, R * 0.93), y0: T + R + R * 0.35, y1: T + 2 * R + 0.04))
        return b
    }
    /// 첫 발판 밑에 매단 방울 (0.13.91): 매단 자리(물건 기준) · 줄 길이(방울 가운데까지) — 고양이가 앞발로 쳐서 흔들며 놂
    static let towerPom = SIMD3<Float>(0.22, 0.365, 0.20), towerPomLen: Float = 0.135

    /// 터널 단면: 반지름 16.5cm 원의 아래를 바닥(폭 22cm)에서 자른 모양, 바깥으로 grow 만큼 키움 (시계 반대 차례)
    static let tunnelHalfLen: Float = 0.5, tunnelFloorHalf: Float = 0.11, tunnelR: Float = 0.165
    static var tunnelInnerTop: Float { 0.002 + (tunnelR * tunnelR - tunnelFloorHalf * tunnelFloorHalf).squareRoot() + tunnelR }
    static func tunnelProfile(_ grow: Float) -> [SIMD2<Float>] {
        let R = tunnelR + grow, w = tunnelFloorHalf + grow * 0.5
        let cy = 0.002 - grow * 0.2 + (tunnelR * tunnelR - tunnelFloorHalf * tunnelFloorHalf).squareRoot()
        let a0 = atan2(0.002 - grow * 0.2 - cy, w)
        var out: [SIMD2<Float>] = []
        let n = 30
        for k in 0...n {
            let a = a0 + (Float.pi - 2 * a0) * Float(k) / Float(n)
            out.append(SIMD2<Float>(R * cos(a), cy + R * sin(a)))
        }
        out[0] = SIMD2<Float>(w, 0.002 - grow * 0.2); out[n] = SIMD2<Float>(-w, 0.002 - grow * 0.2)
        return out
    }
    /// 터널 안쪽 단면 안으로 점을 넣음 (0.14.9, 터널 기준 좌표: x 옆 · y 위 · z 길이). 단면은 반지름 16.5cm 원(가운데 높이 cy)을
    /// 바닥(폭 22cm)에서 자른 모양 — 원 밖의 점은 원 가운데 쪽으로 (안쪽 면에서 margin 만큼 안) 옮김. 길이 밖(입구 너머)이나
    /// 벽에서 reach 넘게 떨어진 점은 터널 안의 몸이 아니므로 그대로. 크기·털 길이와 상관없이 실제 천 모양 그대로 누름
    /// (0.14.1 은 바닥 폭 ±10.4cm 세로 판이라, 높이 25cm 위에서는 판이 원보다 넓어 등 털이 천 위로 나왔음)
    static func tunnelClamp(_ p: SIMD3<Float>, margin m: Float = 0.008, reach: Float = 0.08) -> SIMD3<Float> {
        guard abs(p.z) <= tunnelHalfLen else { return p }
        let cy = 0.002 + (tunnelR * tunnelR - tunnelFloorHalf * tunnelFloorHalf).squareRoot()
        let v = SIMD2<Float>(p.x, p.y - cy), l = simd_length(v)
        let r = tunnelR - m
        guard l > r, l < tunnelR + reach else { return p }
        let k = v * (r / l)
        return SIMD3<Float>(k.x, cy + k.y, p.z)
    }
    /// 터널 안에서 몸 가운데가 놓일 수 있는 높이 y 에서의 안쪽 반폭 (단면 원)
    static func tunnelHalfWidth(at y: Float) -> Float {
        let cy = 0.002 + (tunnelR * tunnelR - tunnelFloorHalf * tunnelFloorHalf).squareRoot()
        let d = y - cy
        guard abs(d) < tunnelR else { return 0 }
        return (tunnelR * tunnelR - d * d).squareRoot() - 0.004
    }

    // 하우스 (0.13.83): 62×56cm, 벽 42cm, 박공지붕, 앞(+z) 입구 36×39cm, 안 방석 4cm
    /// 장난감 바구니 (0.13.96): 벽 높이 · 벽 두께 · 바닥 두께 · 바깥 반 크기
    static let toyboxWall: Float = 0.09, toyboxWallT: Float = 0.015, toyboxFloor: Float = 0.015
    static let toyboxHalf = SIMD2<Float>(0.20, 0.15)

    static let houseHalf = SIMD2<Float>(0.31, 0.28), houseWall: Float = 0.42, houseDoorHalf: Float = 0.18, houseDoorTop: Float = 0.39, houseFloor: Float = 0.04

    static let all: [ItemSpec] = [
        ItemSpec(base: "bowl_food", blocks: [Block(c: .zero, h: SIMD2<Float>(0.078, 0.078), y0: 0, y1: 0.045, round: true)], feedRim: 0.085, feedR: 0.07),
        ItemSpec(base: "bowl_water", blocks: [Block(c: .zero, h: SIMD2<Float>(0.078, 0.078), y0: 0, y1: 0.045, round: true)], feedRim: 0.085, feedR: 0.07),
        ItemSpec(base: "fountain", blocks: [Block(c: .zero, h: SIMD2<Float>(0.12, 0.12), y0: 0, y1: 0.09, round: true)], feedRim: 0.125, feedR: 0.11),
        ItemSpec(base: "bed", blocks: [Block(c: .zero, h: SIMD2<Float>(0.28, 0.28), y0: 0, y1: 0.10, round: true)], useInside: true),
        ItemSpec(base: "litterbox", blocks: [Block(c: .zero, h: SIMD2<Float>(0.23, 0.18), y0: 0, y1: 0.11)], forDog: false, useInside: true),
        // 계단: 아랫칸(앞뒤 50cm 통짜, 14cm) 위 뒤쪽 반에 윗칸(25cm, 28cm). 앞(+z)으로 오름
        ItemSpec(base: "steps",
                 blocks: [Block(c: .zero, h: SIMD2<Float>(0.18, 0.25), y0: 0, y1: 0.14),
                          Block(c: SIMD2<Float>(0, -0.125), h: SIMD2<Float>(0.18, 0.125), y0: 0.14, y1: 0.28)],
                 decks: [Deck(c: SIMD2<Float>(0, 0.155), y: 0.14, half: SIMD2<Float>(0.16, 0.08), depth: 0.25, stair: 1),
                         Deck(c: SIMD2<Float>(0, -0.125), y: 0.28, half: SIMD2<Float>(0.16, 0.10), depth: 0.25, stair: 2)]),
        // 장난감 바구니: 40×30cm, 벽 9cm (0.13.96: 18cm → 9cm) — 가슴을 벽에 대고 목을 넘겨 벽 곁 장난감을 물어 꺼냄 (Fit.boxReach).
        // 몸이 작아 머리가 벽을 못 넘거나 장난감이 벽에서 멀면 꺼내 달라고 사람을 봄
        ItemSpec(base: "toybox", blocks: [Block(c: .zero, h: SIMD2<Float>(0.20, 0.15), y0: 0, y1: toyboxWall)]),
        // 하우스: 뒤·옆 벽(지붕까지), 입구 양옆 벽, 입구 위 상인방, 지붕 (안은 비어 입구로만 드나듦)
        ItemSpec(base: "house",
                 blocks: [Block(c: SIMD2<Float>(0, -0.265), h: SIMD2<Float>(0.31, 0.015), y0: 0, y1: 0.6),
                          Block(c: SIMD2<Float>(-0.295, 0), h: SIMD2<Float>(0.015, 0.28), y0: 0, y1: 0.6),
                          Block(c: SIMD2<Float>(0.295, 0), h: SIMD2<Float>(0.015, 0.28), y0: 0, y1: 0.6),
                          Block(c: SIMD2<Float>(-0.245, 0.265), h: SIMD2<Float>(0.065, 0.015), y0: 0, y1: 0.6),
                          Block(c: SIMD2<Float>(0.245, 0.265), h: SIMD2<Float>(0.065, 0.015), y0: 0, y1: 0.6),
                          Block(c: SIMD2<Float>(0, 0.265), h: SIMD2<Float>(0.18, 0.015), y0: houseDoorTop, y1: 0.6),
                          Block(c: .zero, h: SIMD2<Float>(0.31, 0.28), y0: houseWall, y1: 0.6)],
                 doors: [Doorway(c: SIMD2<Float>(0, 0.28), inward: SIMD2<Float>(0, -1), width: 2 * houseDoorHalf, height: houseDoorTop, floor: houseFloor, rest: SIMD2<Float>(0, 0))]),
        // 바스락 터널 (고양이): 길이 1m, 판판한 바닥 22cm, 높이 29cm — 양쪽 입구로 꿰뚫림
        ItemSpec(base: "tunnel",
                 blocks: [Block(c: SIMD2<Float>(-(tunnelFloorHalf + 0.03), 0), h: SIMD2<Float>(0.03, tunnelHalfLen), y0: 0, y1: 0.3),
                          Block(c: SIMD2<Float>(tunnelFloorHalf + 0.03, 0), h: SIMD2<Float>(0.03, tunnelHalfLen), y0: 0, y1: 0.3),
                          Block(c: .zero, h: SIMD2<Float>(tunnelR, tunnelHalfLen), y0: tunnelInnerTop - 0.005, y1: 0.31)],
                 doors: [Doorway(c: SIMD2<Float>(0, tunnelHalfLen), inward: SIMD2<Float>(0, -1), width: 2 * tunnelFloorHalf, height: tunnelInnerTop, exit: SIMD2<Float>(0, -tunnelHalfLen)),
                         Doorway(c: SIMD2<Float>(0, -tunnelHalfLen), inward: SIMD2<Float>(0, 1), width: 2 * tunnelFloorHalf, height: tunnelInnerTop, exit: SIMD2<Float>(0, tunnelHalfLen))],
                 forDog: false),
        // 캣타워 (고양이): 기둥 셋(제 발판만 받침) + 엇갈린 발판 셋 (판 두께 3.5cm), 받침은 밟고 지나감
        ItemSpec(base: "cattower",
                 blocks: towerPosts.map { (p: (Float, Float, Float, Float)) -> Block in Block(c: SIMD2<Float>(p.0, p.1), h: SIMD2<Float>(towerPostR, towerPostR), y0: 0, y1: p.3, round: true) }
                    + towerDecks.map { (d: (c: SIMD2<Float>, y: Float, size: SIMD2<Float>)) -> Block in Block(c: d.c, h: d.size * 0.5, y0: d.y - 0.035, y1: d.y) },
                 decks: towerDecks.map { (d: (c: SIMD2<Float>, y: Float, size: SIMD2<Float>)) -> Deck in Deck(c: d.c, y: d.y, half: d.size * 0.5 - 0.03, depth: min(d.size.x, d.size.y)) },
                 forDog: false),
        // 창가 해먹 (고양이): 다리 넷·위 막대 넷 + 처진 천 밑(가장 깊은 곳 아래 7cm — 큰 몸은 그 밑으로 못 지나감)
        ItemSpec(base: "hammock",
                 blocks: [Float(-1), 1].flatMap { (sx: Float) -> [Block] in [Float(-1), 1].map { (sz: Float) -> Block in Block(c: SIMD2<Float>(sx * 0.245, sz * 0.195), h: SIMD2<Float>(0.015, 0.015), y0: 0, y1: 0.485) } }
                    + [Float(-1), 1].map { (sz: Float) -> Block in Block(c: SIMD2<Float>(0, sz * 0.195), h: SIMD2<Float>(0.26, 0.0125), y0: 0.4575, y1: 0.4825) }
                    + [Float(-1), 1].map { (sx: Float) -> Block in Block(c: SIMD2<Float>(sx * 0.245, 0), h: SIMD2<Float>(0.0125, 0.21), y0: 0.4575, y1: 0.4825) }
                    + [Block(c: .zero, h: slingHalf, y0: hammockTop - hammockSagFull - 0.07, y1: hammockTop - hammockSagFull)],
                 decks: [Deck(c: .zero, y: hammockBed, half: SIMD2<Float>(0.12, 0.08), depth: 2 * slingHalf.y, sling: true)],
                 forDog: false),
        // 캣휠 (고양이, 0.13.93 · 0.13.95 크기 다시): 바퀴 축은 x — 옆(±x)이 트여 옆에서 뛰어 올라 안쪽 바닥에 서고, 앞뒤(±z)로 달리면 바퀴가 돎.
        // 안쪽 지름 78cm(바깥 84cm, 폭 28cm) — 다 큰 고양이 몸(코~엉덩이 32cm, 털까지 40cm 남짓)의 두 배 남짓 (참고 사진 비율).
        // 0.13.93 은 안쪽 지름 96cm 라 고양이에 비해 너무 컸음. 둥근 안쪽 벽은 3cm 마다 그 자리 높이까지 차오르는 조각으로
        ItemSpec(base: "catwheel", blocks: wheelBlocks,
                 decks: [Deck(c: .zero, y: wheelTrackY, half: SIMD2<Float>(0.05, 0.07), depth: 0.30)],
                 forDog: false),
    ]

    private static let byBase: [String: ItemSpec] = Dictionary(uniqueKeysWithValues: all.map { ($0.base, $0) })
    static func of(_ base: String) -> ItemSpec? { byBase[base] }
}
