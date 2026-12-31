import Foundation
import UIKit
import RealityKit
import simd

/// 공간에 꺼내 놓는 물건 (그릇·잠자리·패드·장난감·손에 쥐는 도구·치울 것)
/// - 장난감·도구는 현실 가구·바닥(스캔 그물)에 부딪히고 구름 (RealityKit 물리)
/// - 손으로 직접 집어야 잡힘 (엄지·검지로 집거나 주먹 — 어나더 스페이스 0.5.68 방식). 놓으면 손 빠르기 그대로 날아감
struct PropTag: Component {
    var id: String = ""
}

struct DogTag: Component {}
/// 가상 산책 중 더블탭 받는 상자 (0.13.5)
struct WalkTapTag: Component {}

enum PropKind {
    case fixed          // 바닥에 놓아 두는 것 (그릇·잠자리·패드·계단)
    case toy            // 굴러다니는 장난감
    case tool           // 손에 쥐고 쓰는 것 (젖병·빗·간식·샴푸)
    case mess           // 치울 것 (똥·오줌)
}

/// 손에 든 도구로 하는 일의 이어지는 값 (붓기·닦기)
struct ToolWork {
    var soundAt: Double = 0
    var fullTold = false
    var wipeT: Float = 0
    var wipeOf = ""                // 닦고 있는 패드 (새 패드를 꺼내면 처음부터)
    var litterT: Float = 0         // 모래를 부은 시간 (0.12.0)
    var careT: Float = 0           // 건강 관리 물건을 팸에게 댄 시간 (0.13.9)
    var careOf = ""
    var careTold = ""              // 이 물건을 이 팸에게 '아직 아님'을 알린 적 있음 (물건 uid + 팸 id — 같은 걸 계속 알리지 않게)
    var careOn = ""                // 0.14.12: 지금 대고 있는 팸 (다른 팸으로 옮기면 댄 시간을 처음부터)
    var denyAt: Double = 0         // 0.14.12: '안 됨' 소리를 낸 때 (경계에서 닿았다 떨어졌다 해도 자꾸 나지 않게)
    var pourDenied = false         // 0.14.12: 빈 통으로 붓기를 '안 됨' 소리로 알렸음 (기울이기를 멈추면 다시)
}

@MainActor
final class Prop {
    let id: String              // 물건 종류 (Catalog id) — 치울 것은 "poop"/"pee", 손 도구는 "foodbag"(사료 봉지)·"jug"(물병)·"padsheet"(새 패드 한 장)·"bag"(배변 봉투)
    /// 쓰는 방식이 같은 바탕 종류 (새 물건 0.10.7: 작은 고무공·원반 → "ball", 삑삑이 공 → "squeak", 링 터그 → "rope",
    /// 사슴뿔 → "chewbone", 육포·치즈 → "treat", 쿠션 매트 → "blanket"). 강아지 행동은 이것으로, 생김새·보관함 수는 id 로
    let base: String
    /// 물건 종류 (팸 열쇠를 뗀 Catalog id) — 생김새는 이것으로 (0.11.0: 팸마다 따로 쓰는 물건은 id 가 "bowl_food:ab12cd")
    let item: String
    /// 따로 쓰는 물건의 주인 팸 열쇠 (공용이면 nil)
    let owner: String?
    let uid = Rng.uid()
    let kind: PropKind
    let entity = Entity()
    private(set) var radius: Float = 0.06           // 잡히는 둘레
    var heldBy: Int?            // 쥔 손 (0 왼, 1 오른)
    var droppedAt: Double = -99 // 0.14.93 바닥 물건을 바닥에 놓은 때 (그 자리에 있던 팸이 비켜서게)
    var grabRel = Transform()   // 쥔 순간 손목 기준 자리
    var inMouth = false
    var thrownAt: Double = 0
    var kickAt: Double = 0                          // 팸 몸에 마지막으로 밀린 때 (0.13.55)
    var messBy = ""                                // 똥: 누가 싼 것인지 (0.13.55)
    /// 노즈워크 매트에 숨긴 간식 수 (0.13.83) — 술 사이로 간식 조각이 살짝 보임
    private(set) var hiddenTreats = 0
    private var treatBits: [Entity] = []
    /// 숨긴 간식 자리 (물건 기준 x z) · 간식 종류(아이템 id, 모르면 "") · 찾아서 겉으로 꺼낸 것 (0.13.86)
    /// 노즈워크 매트: 놓은 자리에서 가장 가까운 술 방울 위에 간식이 살짝 얹혀 보임 — 몇 개를 어디에 숨겼는지, 팸이 어느 것을 찾았는지 보임.
    /// 0.13.85 까지는 개수만 세고 자리는 늘 가운데 둘레였음
    private(set) var hideSpots: [SIMD2<Float>] = []
    private(set) var hideItems: [String] = []
    private(set) var hideUp: [Bool] = []
    /// 노즈워크 매트 술 방울 (x, 꼭대기 높이, z)
    private var balls: [SIMD3<Float>] = []
    func setHiddenTreats(_ n: Int) {
        hiddenTreats = max(0, n)
        // 공 안의 간식·옛 저장(개수만): 모자란 자리는 매트 안 아무 방울 / 공 안
        var h: UInt64 = UInt64(hideSpots.count) &* 2654435761 &+ 97
        func r() -> Float { h = h &* 6364136223846793005 &+ 1442695040888963407; return Float((h >> 33) % 10000) / 10000 }
        while hideSpots.count < hiddenTreats {
            let q = SIMD2<Float>((r() - 0.5) * 0.38, (r() - 0.5) * 0.26)
            hideSpots.append(base == "snuffle" ? freeBall(near: q) : q); hideItems.append(""); hideUp.append(false)
        }
        if hideSpots.count > hiddenTreats { hideSpots.removeLast(hideSpots.count - hiddenTreats); hideItems.removeLast(hideItems.count - hiddenTreats); hideUp.removeLast(hideUp.count - hiddenTreats) }
        layTreatBits()
    }
    /// 저장해 둔 자리·종류로 되살림
    func restoreHidden(at flat: [Float], items: [String], count n: Int) {
        hideSpots = []; hideItems = []; hideUp = []
        var k = 0
        while k + 1 < flat.count && hideSpots.count < n { hideSpots.append(SIMD2<Float>(flat[k], flat[k + 1])); hideItems.append(""); hideUp.append(false); k += 2 }
        for (i, it) in items.enumerated() where i < hideItems.count { hideItems[i] = it }
        setHiddenTreats(n)
        for (i, it) in items.enumerated() where i < hideItems.count { hideItems[i] = it }
    }
    var hiddenFlat: [Float] { hideSpots.flatMap { [$0.x, $0.y] } }
    /// 놓은 자리(세계)에 하나 숨김 — 매트는 가장 가까운 빈 방울 위, 공은 안
    func hideTreat(at w: SIMD3<Float>, item: String) {
        let l = entity.convert(position: w, from: nil)
        let q = SIMD2<Float>(max(-0.20, min(0.20, l.x)), max(-0.14, min(0.14, l.z)))
        hideSpots.append(base == "snuffle" ? freeBall(near: q) : q)
        hideItems.append(item); hideUp.append(false)
        hiddenTreats = hideSpots.count
        layTreatBits()
    }
    private func freeBall(near q: SIMD2<Float>) -> SIMD2<Float> {
        var best: SIMD2<Float> = q, bd: Float = 99
        for b in balls {
            let p = SIMD2<Float>(b.x, b.z)
            if hideSpots.contains(where: { simd_distance($0, p) < 0.01 }) { continue }
            let d = simd_distance(p, q)
            if d < bd { bd = d; best = p }
        }
        return best
    }
    /// 숨긴 자리 하나를 꺼냄 (먹음)
    func takeHidden(_ i: Int) {
        guard hideSpots.indices.contains(i) else { return }
        hideSpots.remove(at: i); hideItems.remove(at: i); hideUp.remove(at: i)
        hiddenTreats = hideSpots.count
        layTreatBits()
    }
    /// 찾았음: 숨은 간식이 술 위로 올라와 또렷이 보임 (팸이 보고 집어 먹기 전)
    func revealHidden(_ i: Int) {
        guard hideUp.indices.contains(i) else { return }
        hideUp[i] = true
        layTreatBits()
    }
    /// 이 팸이 먹을 수 있는 간식이 든 자리 번호들 (종류를 모르는 옛 것은 누구나)
    func hiddenFor(_ k: Kind) -> [Int] { hideItems.indices.filter { hideItems[$0].isEmpty || Catalog.forKind(hideItems[$0], k) } }
    /// 숨긴 자리 (세계 — 간식 조각이 있는 곳)
    func hiddenWorld(_ i: Int) -> SIMD3<Float> {
        let b = treatBits.indices.contains(i) ? treatBits[i].position : SIMD3<Float>(hideSpots[i].x, 0.012, hideSpots[i].y)
        return entity.convert(position: b, to: nil)
    }
    private func layTreatBits() {
        while treatBits.count < min(12, hiddenTreats) {
            let e = ModelEntity(mesh: .generateSphere(radius: 0.0085), materials: [Geo.mat(SIMD3<Float>(0.50, 0.30, 0.15), rough: 0.75)])
            e.scale = SIMD3<Float>(1.15, 0.7, 1)
            entity.addChild(e)
            treatBits.append(e)
        }
        for (k, e) in treatBits.enumerated() {
            e.isEnabled = k < hiddenTreats
            guard k < hideSpots.count else { continue }
            if base == "snuffle" {
                let q = hideSpots[k]
                let top = balls.first(where: { simd_distance(SIMD2<Float>($0.x, $0.z), q) < 0.01 })?.y ?? 0.03
                if hideUp[k] {
                    // 꺼내진 간식: 방울 옆 술 위로 올라와 앉음 (크게, 또렷이)
                    e.position = SIMD3<Float>(q.x + 0.012, top + 0.012, q.y + 0.01)
                    e.scale = SIMD3<Float>(1.5, 1.0, 1.3)
                } else {
                    // 숨긴 간식: 방울 꼭대기에 반쯤 묻혀 살짝 보임
                    e.position = SIMD3<Float>(q.x, top - 0.002, q.y)
                    e.scale = SIMD3<Float>(1.15, 0.7, 1)
                }
            } else if base == "treatball" {
                e.scale = SIMD3<Float>(1.0, 0.7, 0.9)            // 공 안 (자리는 settleTreats 가 화면마다 아래쪽으로)
            } else {
                let a = Float(k) * 2.4
                e.position = SIMD3<Float>(cos(a) * (0.05 + 0.02 * Float(k)), 0.017, sin(a) * (0.04 + 0.015 * Float(k)))
            }
        }
        if base == "treatball" { settleTreats() }
    }
    /// 0.14.36 간식 공의 구멍 둘 (공 기준 바깥쪽 방향)
    static let treatballHoles: [SIMD3<Float>] = [SIMD3<Float>(cos(0.6), 0.3, sin(0.6)), SIMD3<Float>(cos(2.7), -0.3, sin(2.7))]
    /// 0.14.36 공 안 간식은 공이 굴러도 늘 공 안 아래쪽에 모여 있음 (세계 아래 방향을 공 기준으로 바꿔 놓음 — 공과 같이 돌지 않음)
    func settleTreats() {
        guard base == "treatball", hiddenTreats > 0 else { return }
        let down = simd_normalize(entity.convert(direction: SIMD3<Float>(0, -1, 0), from: nil))
        var side = simd_cross(down, SIMD3<Float>(0, 0, 1))
        if simd_length(side) < 1e-3 { side = simd_cross(down, SIMD3<Float>(1, 0, 0)) }
        side = simd_normalize(side)
        let fwd2 = simd_cross(side, down)
        for (k, e) in treatBits.enumerated() where e.isEnabled {
            let a = Float(k) * 2.4, r: Float = k == 0 ? 0 : 0.014
            e.position = down * (k < 4 ? 0.031 : 0.024) + side * (cos(a) * r) + fwd2 * (sin(a) * r)
        }
    }
    /// 0.14.36 간식이 나올 구멍 (세계): 지금 바닥에 가장 가까운 구멍
    var treatballMouth: SIMD3<Float> {
        let ws = Prop.treatballHoles.map { entity.convert(position: simd_normalize($0) * 0.045, to: nil) }
        return ws.min { $0.y < $1.y } ?? pos
    }

    // MARK: 물건 정의서 (0.13.90)
    /// 이 물건의 정의서(조각·면·입구·쓰는 팸)를 지금 놓인 자리·방향으로 — 몸 겹침·곁에 서기·드나들기·오르내리기·길찾기가 모두 이것 하나를 씀.
    /// 0.13.89 까지는 물건마다 모양을 여러 곳(Prop.solids·길찾기 원·하우스 크기·해먹 높이·캣타워 발판)에 따로 적어, 새 물건을 넣거나 고칠 때마다
    /// 한쪽만 바뀌어 겹침·끼임·허공 딛기가 되풀이됐음
    var placed: Placed? {
        guard let sp = Specs.of(base) else { return nil }
        var ax3 = entity.convert(direction: SIMD3<Float>(1, 0, 0), to: nil); ax3.y = 0
        let ax = simd_normalize(SIMD2<Float>(ax3.x, ax3.z) + SIMD2<Float>(1e-6, 0))
        return Placed(sp, o: SIMD2<Float>(pos.x, pos.z), ax: ax, az: SIMD2<Float>(-ax.y, ax.x), y: pos.y)
    }
    static var hammockTop: Float { Specs.hammockTop }
    static var hammockSagEmpty: Float { Specs.hammockSagEmpty }
    static var hammockSagFull: Float { Specs.hammockSagFull }
    static var hammockBed: Float { Specs.hammockBed }
    /// 캣타워 방울 (0.13.91): 매단 고리 · 흔들림 각(x축·z축) · 각속도
    /// 캣휠 바퀴 (0.13.93): 도는 바퀴 · 지금 돈 각 · 각속도(rad/s) — 고양이 걸음 빠르기 / 안쪽 반지름, 내리면 천천히 멈춤
    private var wheelE: Entity?
    private var wheelA: Float = 0
    var wheelW: Float = 0
    var wheelDriven = false
    func animateWheel(dt: Float) {
        guard let e = wheelE else { return }
        let h = min(dt, 0.05)
        if !wheelDriven { wheelW *= max(0, 1 - 0.8 * h); if abs(wheelW) < 0.02 { wheelW = 0 } }      // 0.13.95: 1.4 → 0.8 (혼자 돌 땐 천천히 섬)
        wheelA += wheelW * h
        e.orientation = simd_quatf(angle: wheelA, axis: SIMD3<Float>(1, 0, 0))
    }
    private var pomE: Entity?
    private var pomA = SIMD2<Float>(0, 0), pomV = SIMD2<Float>(0, 0)
    /// 방울 가운데 (세계)
    var pomWorld: SIMD3<Float>? { pomE?.convert(position: SIMD3<Float>(0, -Specs.towerPomLen, 0), to: nil) }
    var pomSwinging: Bool { simd_length(pomV) > 0.6 || simd_length(pomA) > 0.12 }
    /// 앞발로 침: 세계 방향 d 쪽으로 빠르기 v(m/s)를 줌
    func batPom(_ d: SIMD2<Float>, _ v: Float) {
        guard let e = pomE else { return }
        var l3 = e.parent?.convert(direction: SIMD3<Float>(d.x, 0, d.y), from: nil) ?? SIMD3<Float>(d.x, 0, d.y)
        l3.y = 0
        let l = simd_length(l3) > 1e-4 ? simd_normalize(l3) : SIMD3<Float>(1, 0, 0)
        // z축으로 +a 돌면 방울이 +x 쪽으로, x축으로 +b 돌면 방울이 −z 쪽으로
        pomV.y += l.x * v / Specs.towerPomLen
        pomV.x -= l.z * v / Specs.towerPomLen
    }
    /// 매 화면: 줄에 매달린 진자 (주기 0.74초, 천천히 잦아듦)
    func animatePom(dt: Float) {
        guard let e = pomE else { return }
        let h = min(dt, 0.05)
        pomV += (-(9.8 / Specs.towerPomLen) * pomA - 1.1 * pomV) * h
        pomA += pomV * h
        pomA = simd_clamp(pomA, SIMD2<Float>(repeating: -1.0), SIMD2<Float>(repeating: 1.0))
        e.orientation = simd_quatf(angle: pomA.x, axis: SIMD3<Float>(1, 0, 0)) * simd_quatf(angle: pomA.y, axis: SIMD3<Float>(0, 0, 1))
    }
    private var slingE: ModelEntity?
    private var slingSag: Float = 0.04, slingVel: Float = 0
    private var slingLoaded = false
    /// 해먹 천 처짐 (매 화면): 누가 누워 있으면 깊게, 올라탄 순간(빈 → 누움)엔 아래로 툭 쳐서 몇 번 출렁이다 가라앉음 (용수철)
    func animateHammock(loaded: Bool, dt: Float, sag: Float? = nil) {
        guard let e = slingE else { return }
        if loaded && !slingLoaded { slingVel -= 0.22 }              // 내려앉는 무게
        if !loaded && slingLoaded { slingVel += 0.12 }              // 뛰어내릴 때 튀어 오름
        slingLoaded = loaded
        let want = loaded ? (sag ?? Prop.hammockSagFull) : Prop.hammockSagEmpty
        let k: Float = 90, damp: Float = 7
        // 0.14.5: 되돌리는 힘의 부호가 거꾸로였음 — slingVel 은 천이 오르는 빠르기(+ 위)라, 처짐이 바라는 값보다 크면(천이 너무 낮으면)
        // 위로(+) 밀어야 함. 전엔 반대로 밀어 처짐이 바라는 값에서 멀어져 늘 가장 얕은 0.02(거의 판판)에 붙어 있었음 —
        // 팸이 올라 있어도 천이 몸 둘레로 처지지 않아 몸 아랫부분이 천을 뚫고 보였음. 0.13.94·0.13.98·0.14.1 은 바라는 처짐(want)과
        // 털 받침만 고쳐, 천이 그 값까지 가지 못해 되풀이됐음 (파이썬으로 이 식을 돌려 확인: 고치기 전 0.02 고정, 고친 뒤 want 로 감)
        slingVel += ((slingSag - want) * k - slingVel * damp) * min(dt, 0.05)
        slingSag = max(0.02, min(0.2, slingSag - slingVel * min(dt, 0.05)))
        e.scale = SIMD3<Float>(1, slingSag, 1)
    }

    /// 해먹 천 위 높이 (세계, 누웠을 때 처짐) — 가운데 둘레는 누운 팸이 딛는 높이(hammockBed), 가장자리로 갈수록 천을 따라 오름 (0.13.88)
    func hammockSurface(_ w: SIMD2<Float>) -> Float {
        let l = entity.convert(position: SIMD3<Float>(w.x, pos.y, w.y), from: nil)
        return entity.convert(position: SIMD3<Float>(l.x, Specs.slingTop(SIMD2<Float>(l.x, l.z)), l.z), to: nil).y
    }

    /// 물어뜯은 자국 (0.13.55): 패드를 물어뜯을 때마다 한 군데씩 — 찢긴 구멍(속 솜이 보이는 짙은 자리) + 둘레에 흩어진 조각. 새 패드로 갈면 없어짐
    private var tearE: [Entity] = []
    func setTears(_ n: Int) {
        for e in tearE { e.removeFromParent() }
        tearE = []
        guard base == "pad", n > 0 else { return }
        var h: UInt64 = 1469598103934665603
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        func r(_ a: Float, _ b: Float) -> Float { h = h &* 6364136223846793005 &+ 1442695040888963407; return a + (b - a) * Float(h >> 40) / Float(1 << 24) }
        // 0.13.97: 한눈에 '물어뜯겨 못 씀'으로 보이게 — 겉 천이 크게 찢겨 속 흡수솜(잿빛 푸른 솜)이 드러나 부풀어 나오고, 찢긴 천 가장자리가
        // 말려 들리고, 뜯겨 나간 천 조각과 솜뭉치가 패드 둘레 바닥에 흩어짐. 전엔 흰 패드 위 연한 베이지 작은 얼룩(4~6cm)과 흰 부스러기뿐이라
        // 거의 보이지 않아 글로만 알 수 있었음
        let core = Geo.mat(SIMD3<Float>(0.70, 0.76, 0.82), rough: 1)
        let coreDark = Geo.mat(SIMD3<Float>(0.52, 0.58, 0.66), rough: 1)
        let sheet = Geo.mat(SIMD3<Float>(0.96, 0.96, 0.94), rough: 0.85)
        let rim = Geo.mat(SIMD3<Float>(0.36, 0.60, 0.86), rough: 0.8)
        let holes = min(3, max(1, n + 1))
        for k in 0..<holes {
            let g = Entity()
            // 한 곳은 가장자리를 물어 뜯어 낸 자리 (모서리 쪽), 나머지는 안쪽
            let edge = k == 0
            let px = edge ? (r(0, 1) > 0.5 ? 1 : -1) * r(0.13, 0.19) : r(-0.13, 0.13)
            let pz = edge ? r(-0.11, 0.11) : r(-0.09, 0.09)
            g.position = SIMD3<Float>(px, 0.0046, pz)
            g.orientation = simd_quatf(angle: r(0, 6.28), axis: SIMD3<Float>(0, 1, 0))
            let w = r(0.10, 0.15), d = r(0.07, 0.11)
            g.addChild(ModelEntity(mesh: .generatePlane(width: w, depth: d, cornerRadius: min(w, d) * 0.4), materials: [coreDark]))
            // 부풀어 나온 솜뭉치
            for _ in 0..<7 {
                let lump = ModelEntity(mesh: .generateSphere(radius: 1), materials: [Bool.random(using: &Rng.g) ? core : coreDark])
                let rr = r(0.012, 0.024)
                lump.scale = SIMD3<Float>(rr * r(1.0, 1.6), rr * 0.55, rr)
                lump.position = SIMD3<Float>(r(-w * 0.38, w * 0.38), rr * 0.3, r(-d * 0.38, d * 0.38))
                g.addChild(lump)
            }
            // 찢긴 겉 천 자락 — 가장자리에서 말려 들림
            for j in 0..<5 {
                let a = Float(j) / 5 * 6.28 + r(-0.3, 0.3)
                let flap = ModelEntity(mesh: .generateBox(width: r(0.03, 0.05), height: 0.0012, depth: r(0.018, 0.03)), materials: [sheet])
                flap.position = SIMD3<Float>(cos(a) * w * 0.5, 0.004, sin(a) * d * 0.5)
                flap.orientation = simd_quatf(angle: -a, axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: r(0.35, 0.8), axis: SIMD3<Float>(1, 0, 0))
                g.addChild(flap)
            }
            entity.addChild(g)
            tearE.append(g)
        }
        // 뜯겨 나간 천 조각·솜뭉치가 패드 둘레 바닥에 흩어짐 (패드에 딸려 함께 치워짐)
        let bits = Entity()
        for j in 0..<10 {
            let a = r(0, 6.28)
            let rad = r(0.25, 0.42)
            let q = SIMD3<Float>(cos(a) * rad, 0.0012, sin(a) * rad * 0.8)
            if j % 3 == 0 {
                let lump = ModelEntity(mesh: .generateSphere(radius: 1), materials: [core])
                let rr = r(0.01, 0.018)
                lump.scale = SIMD3<Float>(rr * 1.3, rr * 0.6, rr)
                lump.position = q + SIMD3<Float>(0, rr * 0.3, 0)
                bits.addChild(lump)
            } else {
                let piece = ModelEntity(mesh: .generateBox(width: r(0.025, 0.06), height: 0.0012, depth: r(0.015, 0.035)), materials: [j % 4 == 1 ? rim : sheet])
                piece.position = q
                piece.orientation = simd_quatf(angle: r(0, 6.28), axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: r(0, 0.4), axis: SIMD3<Float>(1, 0, 0))
                bits.addChild(piece)
            }
        }
        bits.position = SIMD3<Float>(0, 0.0005, 0)
        entity.addChild(bits)
        tearE.append(bits)
    }
    var releasePos = SIMD3<Float>(0, 0, 0)   // 놓은 자리 (0.13.42)
    var landPending = false                 // 놓은 뒤 아직 바닥에 멈추지 않음 — 멈추면 근처 팸에게 알림 (0.13.67)
    var throwSpeed: Float = 0               // 놓을 때 손 빠르기
    var chaseSent = false                    // 놓은 뒤 팸에게 '던졌다'를 알렸는지
    var dropWatch = 0                        // 0.14.12: 놓은 뒤 바닥에 닿는 소리를 기다림 (1 = 떨어지기를 기다림, 2 = 떨어지는 중)
    var fill: Float = 0 { didSet { if fill != oldValue { showFill() } } }
    var foodId = "" { didSet { if foodId != oldValue { paintBag() } } }
    var used = false { didSet { if used != oldValue { showUsed() } } }
    /// 붓는 입구 (물건 기준)
    private(set) var spout = SIMD3<Float>(0, 0.1, 0)
    /// 건강 관리 물건 (0.13.9): 보관함에서 그 팸 몫으로 하나 꺼내 손에 들고 팸에게 직접 씀 — 주사·청진기·물티슈는 몸에, 약·칫솔은 입에
    static let careItems: Set<String> = ["vaccine", "checkup", "deworm", "heartworm", "joint", "probiotic", "toothpaste", "wipes", "nailclip", "earclean"]
    static let careMouth: Set<String> = ["deworm", "heartworm", "joint", "probiotic", "toothpaste"]
    /// 팸에게 닿는 끝 (물건 좌표): 주삿바늘 끝·청진기 판·칫솔 머리 — 약·물티슈는 한가운데
    private(set) var careTip = SIMD3<Float>(0, 0, 0)
    /// 모서리 입구면 그 쪽이 아래로 기울었는지 (반대쪽으로 기울이면 안 쏟아짐 — 위로 간 입구에서 쏟아지는 그림이 안 나오게, 0.13.9)
    var spoutSideDown: Bool {
        guard abs(spout.x) > 0.01 else { return true }
        let d = entity.convert(direction: SIMD3<Float>(spout.x > 0 ? 1 : -1, 0, 0), to: nil)
        return d.y < -0.25
    }
    private var content: ModelEntity?
    private var kib: [Entity] = []                  // 사료 알갱이 층 (밥그릇)
    private var padStains: [ModelEntity] = []       // 패드: 쓸 때마다 하나씩 생기는 얼룩
    private var padDots: [ModelEntity] = []         // 패드: 흡수 표시 점 3개
    // 0.14.13 한 통 남은 번 표시 (showCan): 통 크기만큼의 눈금·점 + 남은 양
    private var canPer = -1, canLeft = -1
    private var canLevel: ModelEntity?              // 사료 봉지 창의 사료·샴푸 병의 물비누·칫솔 손잡이의 치약
    private var canMarks: [ModelEntity] = []        // 눈금 (통 크기가 바뀌면 다시 만듦)
    private var canDots: [ModelEntity] = []         // 귀 세정제 띠의 점 · 모래 화장실 스티커의 점
    /// 패드를 쓴 횟수 (0~3)
    var padUsed: Int { Int((min(1, max(0, fill)) * 3).rounded()) }
    static func litterDotMat(_ used: Bool) -> RealityKit.Material {
        used ? Geo.mat(SIMD3<Float>(0.52, 0.42, 0.30), rough: 0.8) : Geo.mat(SIMD3<Float>(0.80, 0.83, 0.86), rough: 0.6)
    }
    /// 비치는 플라스틱 (0.14.13 샴푸 병·치약 통·사료 봉지 창)
    static func clearMat(_ c: SIMD3<Float>, _ a: Float) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1))
        m.roughness = .init(floatLiteral: 0.12)
        m.clearcoat = .init(scale: 0.6)
        m.blending = .transparent(opacity: .init(floatLiteral: a))
        return m
    }
    static func padDotMat(_ wet: Bool) -> RealityKit.Material {
        wet ? Geo.mat(SIMD3<Float>(0.93, 0.74, 0.22), rough: 0.6) : Geo.mat(SIMD3<Float>(0.95, 0.96, 0.97), rough: 0.6)
    }
    private var waterLine: ModelEntity?             // 물그릇 벽에 닿은 물 높이 선
    private var waterBuilt: Float = -1              // 물 덩어리를 마지막으로 만든 양
    private var foodBuilt: Float = -1               // 사료 더미를 마지막으로 만든 양

    /// 물 재질: 양이 많을수록 더 푸르고 진함 (실제 물도 깊을수록 그릇 바닥이 덜 보이고 푸르게 보임)
    static func waterMat(_ f: Float, line: Bool) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        let a = SIMD3<Float>(0.66, 0.84, 0.93), b = SIMD3<Float>(0.18, 0.47, 0.72)
        let c = line ? b * 0.85 : a + (b - a) * f
        m.baseColor = .init(tint: UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1))
        m.roughness = .init(floatLiteral: 0.03)
        m.clearcoat = .init(scale: 1)
        m.clearcoatRoughness = .init(scale: 0.02)
        m.blending = .transparent(opacity: .init(floatLiteral: line ? 0.8 : 0.32 + 0.4 * f))
        return m
    }
    private var label: ModelEntity?
    private var streamE: ModelEntity?
    private var bagEmpty: Entity?, bagFull: Entity?                 // 배변 봉투: 빈 것 / 똥을 담아 묶은 것 (0.12.8)
    /// 손에 든 패드·봉투의 생김새 묶음 — 닦을 때 구겨지게 (0.12.8)
    private(set) var look: Entity?
    private var wipeStain: ModelEntity?
    private var streamSegs: [ModelEntity] = []                      // 물줄기 마디 (포물선, 0.12.8)
    private var splash: [ModelEntity] = []                          // 물이 떨어지는 자리: 물결 고리 + 튀는 물방울
    /// 고리 단면 (회전체로 고리를 만듦): 가운데 반지름 R, 굵기 r
    static func ringProfile(R: Float, r: Float) -> [(Float, Float)] {
        (0...12).map { k in let a = Float(k) / 12 * 2 * .pi; return (R + r * cos(a), r * sin(a)) }
    }
    private var drops: [ModelEntity] = []
    private var dropPh: Float = 0
    var restAt: Double = 0
    /// 0.13.55: 바닥에 멈춰 있는 장난감은 물리를 재워 둠 — 스캔 그물이 고쳐질 때마다 부딪힘 면이 바뀌어 팸이 다 자는데도
    /// 장난감들이 혼자 슬금슬금 움직였음. 누가 건드리면(팸·손·던짐) 바로 깸
    var resting = false
    /// 놓였을 때 균형을 따지는 물건 반 크기 (물건 좌표, 처음 한 번 잼) — 0.13.75
    private var restHalfV: SIMD3<Float>?
    var restHalf: SIMD3<Float> {
        if let h = restHalfV { return h }
        let b = entity.visualBounds(relativeTo: entity)
        let h = simd_max(b.extents / 2, SIMD3<Float>(repeating: 0.003))
        restHalfV = h
        return h
    }
    /// 설 수 없는 자세인가 (0.13.75): 길쭉한 것·납작한 것이 끝·가장자리로 선 채 — 세운 높이가 가장 얇은 쪽의 2.2배를 넘으면.
    /// 물리 모양이 상자라 고리(납작한 상자 옆면)·로프(가는 상자 끝)가 딱 세워진 채 멈추면 넘어지지 않고 서 있었음.
    /// 돌려줌: 넘어뜨릴 방향(수평) — 설 수 있으면 nil
    func unstableTip() -> SIMD3<Float>? {
        let h = restHalf
        let q = entity.orientation(relativeTo: nil)
        let ax = [q.act(SIMD3<Float>(1, 0, 0)), q.act(SIMD3<Float>(0, 1, 0)), q.act(SIMD3<Float>(0, 0, 1))]
        let hs = [h.x, h.y, h.z]
        var vy: Float = 0
        var top = 0, topV: Float = -1
        for i in 0..<3 { let c = abs(ax[i].y) * hs[i]; vy += c; if c > topV { topV = c; top = i } }
        let mn = min(h.x, min(h.y, h.z))
        guard vy > max(2.2 * mn, mn + 0.02) else { return nil }
        var d = SIMD3<Float>(ax[top].x, 0, ax[top].z)
        if simd_length(d) < 0.05 { let a = Float.random(in: 0...(2 * .pi), using: &Rng.g); d = SIMD3<Float>(cos(a), 0, sin(a)) }
        return simd_normalize(d) * (ax[top].y >= 0 ? 1 : -1)
    }
    /// 0.14.88 누가 언제 건드렸는지와 받치던 것 (FamCore ToyRest). 켬/끔은 시험에서 견주려고 둠
    static var stillOn = true
    var rest = ToyRest()
    var restOn = ToyBase()
    /// 공중에 멎어 있는 것을 앱이 직접 떨어뜨리는 중 (0.14.94) — 떨어지는 빠르기. nil 이면 물리에 맡김
    var fallV: Float?
    var hangN = 0
    /// 지금 자세에서 가운데부터 가로·세로·앞뒤 끝까지 (방 좌표)
    var worldHalf: SIMD3<Float> {
        let h = restHalf, q = entity.orientation(relativeTo: nil)
        return simd_abs(q.act(SIMD3<Float>(h.x, 0, 0))) + simd_abs(q.act(SIMD3<Float>(0, h.y, 0))) + simd_abs(q.act(SIMD3<Float>(0, 0, h.z)))
    }
    var stillT: Float = 0
    var tipChecked = false                  // 재운 뒤 '선 채인지' 한 번 봤음 (0.13.75)

    /// 따로 쓰는 물건에 주인 이름을 붙임 (0.11.0): 그릇은 바깥 앞쪽 벽, 잠자리는 앞 가장자리, 젖병은 옆
    private var nameE: ModelEntity?
    func setName(_ name: String) {
        nameE?.removeFromParent()
        let bg = UIColor(red: 0.98, green: 0.96, blue: 0.90, alpha: 1), fg = UIColor(red: 0.30, green: 0.22, blue: 0.16, alpha: 1)
        var e: ModelEntity
        switch base {
        case "bowl_food", "bowl_water":
            // 바깥 벽은 위로 갈수록 바깥으로 기욺 (높이 2.6cm 에서 반지름 7.6cm, 24°)
            e = NameTag.plate(name, width: 0.056, height: 0.02, bg: bg, fg: fg)
            e.position = SIMD3<Float>(0, 0.025, 0.0795)
            e.orientation = simd_quatf(angle: 0.42, axis: SIMD3<Float>(1, 0, 0))
        case "bed":
            e = NameTag.plate(name, width: 0.09, height: 0.03, bg: bg, fg: fg)
            e.position = SIMD3<Float>(0, 0.052, 0.276)
        case "blanket":
            // 담요·쿠션 매트: 앞쪽 가장자리 위에 눕혀
            let top: Float = item == "cushion" ? 0.031 : 0.019
            e = NameTag.plate(name, width: 0.09, height: 0.032, bg: bg, fg: fg)
            e.position = SIMD3<Float>(0.15, top, 0.17)
            e.orientation = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
        case "bottle":
            e = NameTag.plate(name, width: 0.03, height: 0.013, bg: bg, fg: fg)
            e.position = SIMD3<Float>(0, 0.035, 0.0205)
        default: return
        }
        entity.addChild(e)
        nameE = e
    }

    /// 캣타워 기둥 (x, z, 아래, 위) · 발판 (가운데 x z, 윗면 높이, 크기) — 물건 기준 (0.13.83)
    /// 0.13.86: 발판을 엇갈리게 — 실제 캣타워처럼 위 발판이 아래 발판 바로 위를 덮지 않아, 옆에서 비스듬히 뛰어오름.
    /// 0.13.85 는 세 발판이 거의 같은 자리에 겹쳐 쌓여, 아래층에서 위층으로 오를 때 발판 한가운데를 뚫고 올라갔고 꼭대기는 그렇게밖에 못 갔음.
    /// 기둥도 저마다 제 발판만 받침 (다른 발판을 뚫지 않게)
    static var towerPosts: [(Float, Float, Float, Float)] { Specs.towerPosts }
    static var towerDecks: [(c: SIMD2<Float>, y: Float, size: SIMD2<Float>)] { Specs.towerDecks }

    /// 그릇 안쪽 반지름 (높이 y 에서) — 바닥 r 0.060(높이 0.008) → 입구 r 0.077(높이 0.044)
    static func bowlR(_ y: Float) -> Float { 0.060 + max(0, min(1, (y - 0.008) / 0.036)) * 0.017 }

    init(_ id: String) {
        self.id = id
        self.item = Own.item(id)
        self.owner = Own.pet(id)
        self.base = Catalog.base(id)
        switch base {
        case "ball", "rope", "squeak", "chewbone", "blanky", "treatball", "catnip": kind = .toy      // 0.13.86 캣닢 쿠션도 장난감 (0.14.9: 고양이는 물어 나르지 않고 곁에서 뒹굶)
        case "laser": kind = .tool
        case "bottle", "brush", "treat", "shampoo", "dental", "foodbag", "jug", "padsheet", "bag", "litterbag", "wand": kind = .tool
        case _ where Prop.careItems.contains(Own.item(id)): kind = .tool
        case "poop", "pee": kind = .mess
        default: kind = .fixed
        }
        var r: Float = 0.06
        var shape: ShapeResource = .generateSphere(radius: 0.03)
        var shapes: [ShapeResource]?
        var mass: Float = 0.05
        var bounce: Float = 0.3
        switch item {
        // ---- 0.10.7 새 물건 (생김새) ----
        case "cushion":
            // 도톰한 누빔 쿠션 매트 (담요와 같은 크기, 3cm 두께)
            add(.generateBox(width: 0.54, height: 0.03, depth: 0.44, cornerRadius: 0.012), Geo.fabric("quilt", SIMD3<Float>(0.60, 0.68, 0.58)), at: SIMD3<Float>(0, 0.015, 0))
            add(.generateBox(width: 0.545, height: 0.008, depth: 0.445, cornerRadius: 0.004), Geo.fabric("weave", SIMD3<Float>(0.45, 0.52, 0.44)), at: SIMD3<Float>(0, 0.004, 0))
            r = 0.27
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.54, 0.03, 0.44)).offsetBy(translation: SIMD3<Float>(0, 0.015, 0))
        case "ball_mini":
            add(.generateSphere(radius: 0.02), Geo.mat(SIMD3<Float>(0.86, 0.17, 0.14), rough: 0.35))
            r = 0.02; shape = .generateSphere(radius: 0.02); mass = 0.02; bounce = 0.78
        case "frisbee":
            // 말랑한 천 원반: 가장자리가 도톰하고 가운데가 얇음
            add(Geo.lathe([(0, 0.004), (0.07, 0.003), (0.085, 0.0), (0.092, 0.006), (0.088, 0.013), (0.075, 0.011), (0, 0.009)], seg: 36), Geo.fabric("weave", SIMD3<Float>(0.24, 0.50, 0.86)))
            r = 0.09; shape = .generateBox(size: SIMD3<Float>(0.184, 0.014, 0.184)); mass = 0.035; bounce = 0.12
        case "squeak_ball":
            add(.generateSphere(radius: 0.03), Geo.mat(SIMD3<Float>(0.96, 0.56, 0.16), rough: 0.45))
            for k in 0..<6 {
                let a = Float(k) / 6 * 2 * .pi
                add(.generateSphere(radius: 0.006), Geo.mat(SIMD3<Float>(0.98, 0.80, 0.30), rough: 0.5), at: SIMD3<Float>(cos(a) * 0.028, sin(a * 2) * 0.008, sin(a) * 0.028))
            }
            r = 0.032; shape = .generateSphere(radius: 0.031); mass = 0.035; bounce = 0.55
        case "rope_ring":
            // 두 가지 색 줄을 꼬아 만든 고리
            let a1 = Geo.fabric("rope", SIMD3<Float>(0.30, 0.55, 0.80)), a2 = Geo.fabric("rope", SIMD3<Float>(0.92, 0.90, 0.86))
            for k in 0..<16 {
                let a = Float(k) / 16 * 2 * .pi
                add(.generateSphere(radius: 0.0125), k % 2 == 0 ? a1 : a2, at: SIMD3<Float>(cos(a) * 0.055, 0, sin(a) * 0.055))
            }
            r = 0.07; shape = .generateBox(size: SIMD3<Float>(0.136, 0.025, 0.136)); mass = 0.05; bounce = 0.15
        case "jerky":
            add(.generateBox(width: 0.046, height: 0.005, depth: 0.014, cornerRadius: 0.002), Geo.mat(SIMD3<Float>(0.56, 0.30, 0.18), rough: 0.8))
            r = 0.04; mass = 0.01; bounce = 0.1
        case "cheese":
            add(.generateBox(width: 0.014, height: 0.014, depth: 0.014, cornerRadius: 0.002), Geo.mat(SIMD3<Float>(0.98, 0.82, 0.36), rough: 0.6))
            r = 0.04; mass = 0.006; bounce = 0.1
        case "bowl_food", "bowl_water":
            let water = item == "bowl_water"
            // 밥그릇 = 스테인리스(금속 광택), 물그릇 = 유약 바른 도자기. 둘 다 말린 입구 테두리 + 고무 받침
            let wall: [(Float, Float)] = [(0.066, 0.002), (0.069, 0.004), (0.079, 0.040), (0.084, 0.043), (0.085, 0.0465), (0.082, 0.049), (0.078, 0.047),
                                          (0.077, 0.044), (0.060, 0.008), (0, 0.006)]
            add(Geo.lathe(wall, seg: 40), water ? Geo.mat(SIMD3<Float>(0.86, 0.90, 0.93), rough: 0.12, coat: 1) : Geo.mat(SIMD3<Float>(0.80, 0.81, 0.82), rough: 0.2, metal: 1))
            add(Geo.lathe([(0, 0), (0.066, 0), (0.068, 0.002), (0.066, 0.0035), (0, 0.003)], seg: 32), Geo.mat(SIMD3<Float>(0.08, 0.08, 0.09), rough: 0.9))
            if water {
                // 물: 비치는 물 면 (그릇 바닥이 보임) — 0.9 는 색만 다른 불투명 원판이라 사료와 구별이 안 됐음
                // 0.10.2: 물 덩어리(바닥~물 높이)로 — 얇은 물 면 하나는 흰 도자기에서 얼마나 찼는지 구분이 어려웠음
                let c = ModelEntity(mesh: .generateBox(size: 0.001), materials: [Prop.waterMat(0.5, line: false)])
                entity.addChild(c)
                content = c
                let line = ModelEntity(mesh: .generateBox(size: 0.001), materials: [Prop.waterMat(0.5, line: true)])
                c.addChild(line)
                waterLine = line
            } else {
                // 사료: 그릇 모양대로 쌓인 더미 + 맨 위 알갱이 두 겹(두 가지 색) + 바닥에 남은 몇 알
                let pile = ModelEntity(mesh: Geo.lathe([(0, 0), (1, 0), (0.97, 0.004), (0.7, 0.007), (0, 0.009)], seg: 32) ?? .generateBox(size: 0.001),
                                       materials: [Geo.mat(SIMD3<Float>(0.30, 0.18, 0.09), rough: 0.95)])
                entity.addChild(pile)
                content = pile
                for (k, col) in [SIMD3<Float>(0.50, 0.31, 0.16), SIMD3<Float>(0.40, 0.24, 0.12), SIMD3<Float>(0.46, 0.28, 0.14)].enumerated() {
                    let e = ModelEntity(mesh: Geo.kibble(k), materials: [Geo.mat(col, rough: 0.85)])
                    entity.addChild(e)
                    kib.append(e)
                }
            }
            r = 0.09
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.17, 0.05, 0.17)).offsetBy(translation: SIMD3<Float>(0, 0.025, 0))
            // 부딪힘은 바닥 + 둘레 벽 (속이 꽉 찬 상자면 장난감이 그릇 위에 떠서 얹힘)
            var cs: [ShapeResource] = [ShapeResource.generateBox(size: SIMD3<Float>(0.13, 0.010, 0.13)).offsetBy(translation: SIMD3<Float>(0, 0.005, 0))]
            for i in 0..<12 {
                let a = Float(i) / 12 * 2 * .pi
                cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.012, 0.047, 0.046))
                    .offsetBy(rotation: simd_quatf(angle: a, axis: SIMD3<Float>(0, 1, 0)), translation: SIMD3<Float>(sin(a) * 0.076, 0.0235, cos(a) * 0.076)))
            }
            shapes = cs
        // ---- 고양이 살림 (0.12.0) ----
        case "litterbox":
            // 모래 화장실: 얕은 플라스틱 통(46×36cm, 벽 11cm) + 안에 깔린 모래 (깨끗하면 밝은 모래, 다 쓰면 짙고 덩어리)
            let pm = Geo.mat(SIMD3<Float>(0.62, 0.80, 0.78), rough: 0.45)
            add(.generateBox(width: 0.46, height: 0.012, depth: 0.36, cornerRadius: 0.005), pm, at: SIMD3<Float>(0, 0.006, 0))
            for sx: Float in [-1, 1] { add(.generateBox(width: 0.012, height: 0.11, depth: 0.36, cornerRadius: 0.004), pm, at: SIMD3<Float>(sx * 0.224, 0.055, 0)) }
            for sz: Float in [-1, 1] { add(.generateBox(width: 0.46, height: sz > 0 ? 0.075 : 0.11, depth: 0.012, cornerRadius: 0.004), pm, at: SIMD3<Float>(0, sz > 0 ? 0.0375 : 0.055, sz * 0.174)) }
            let sand = ModelEntity(mesh: .generateBox(width: 0.43, height: 0.03, depth: 0.33, cornerRadius: 0.004), materials: [Geo.fabric("plush", SIMD3<Float>(0.86, 0.80, 0.68))])
            sand.position = SIMD3<Float>(0, 0.027, 0)
            entity.addChild(sand)
            content = sand
            // 0.13.86: 덩어리 = 쓴 번 수 그대로 (모래 한 번 = 8번 → 8개, 4×2 줄). 전엔 5개를 비율로 켜 8번 다 써도 5개까지만 보였음
            for k in 0..<PlaySession.litterPer {
                let e = ModelEntity(mesh: .generateSphere(radius: 0.012), materials: [Geo.mat(SIMD3<Float>(0.55, 0.48, 0.38), rough: 0.95)])
                e.position = SIMD3<Float>(Float(k % 4) * 0.09 - 0.135 + Float(k / 4) * 0.02, 0.044, Float(k / 4) * 0.13 - 0.065 + Float(k % 2) * 0.012)
                e.scale = SIMD3<Float>(1, 0.55, 1.2)
                entity.addChild(e)
                padStains.append(e)
            }
            // 0.14.13: 낮은 쪽(드나드는 쪽) 벽 바깥에 흰 스티커 + 모래 한 번에 쓸 수 있는 만큼(8) 점 — 쓸 때마다 하나씩 모래색으로 짙어짐.
            // 덩어리는 쓴 번을, 점은 그 가운데 몇 번째인지(최대 몇 번인지)를 보임 (패드 모서리 점과 같은 방식)
            add(.generateBox(width: 0.116, height: 0.024, depth: 0.0008, cornerRadius: 0.0004), Geo.mat(SIMD3<Float>(0.97, 0.97, 0.96), rough: 0.7), at: SIMD3<Float>(0, 0.05, 0.1806))
            for k in 0..<PlaySession.litterPer {
                let d = ModelEntity(mesh: .generateCylinder(height: 0.0008, radius: 0.0042), materials: [Prop.litterDotMat(false)])
                d.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
                d.position = SIMD3<Float>((Float(k) - Float(PlaySession.litterPer - 1) / 2) * 0.0128, 0.05, 0.1812)
                entity.addChild(d)
                canDots.append(d)
            }
            r = 0.24
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.46, 0.04, 0.36)).offsetBy(translation: SIMD3<Float>(0, 0.02, 0))
            var cs: [ShapeResource] = [shape]
            for sx: Float in [-1, 1] { cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.012, 0.11, 0.36)).offsetBy(translation: SIMD3<Float>(sx * 0.224, 0.055, 0))) }
            for sz: Float in [-1, 1] { cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.46, 0.11, 0.012)).offsetBy(translation: SIMD3<Float>(0, 0.055, sz * 0.174))) }
            shapes = cs
        case "scratcher":
            // 골판지 스크래처: 45×22cm, 두께 5cm 판 — 위는 골판지 결(줄무늬), 옆은 갈색 종이
            add(.generateBox(width: 0.22, height: 0.05, depth: 0.45, cornerRadius: 0.004), Geo.mat(SIMD3<Float>(0.62, 0.45, 0.28), rough: 0.9), at: SIMD3<Float>(0, 0.025, 0))
            add(.generateBox(width: 0.205, height: 0.002, depth: 0.435), Geo.fabric("cardboard", SIMD3<Float>(0.80, 0.64, 0.44)), at: SIMD3<Float>(0, 0.0505, 0))
            r = 0.2
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.22, 0.05, 0.45)).offsetBy(translation: SIMD3<Float>(0, 0.025, 0))
        case "litterbag":
            // 고양이 모래 봉지: 회색 큰 봉지 + 모래색 띠, 위 모서리 입구 (기울여 부음)
            add(.generateBox(width: 0.14, height: 0.19, depth: 0.06, cornerRadius: 0.014), Geo.mat(SIMD3<Float>(0.72, 0.74, 0.76), rough: 0.6))
            add(.generateBox(width: 0.12, height: 0.06, depth: 0.062, cornerRadius: 0.006), Geo.mat(SIMD3<Float>(0.86, 0.78, 0.62), rough: 0.7), at: SIMD3<Float>(0, -0.03, 0))
            // 입구는 왼쪽 위 모서리 (0.13.9): 오른손으로 쥐고 왼쪽으로 기울여 붓는 게 자연스러움 — 전엔 오른쪽이라 왼쪽으로 기울이면 위에서 쏟아졌음
            add(.generateSphere(radius: 0.012), Geo.mat(SIMD3<Float>(0.55, 0.50, 0.42), rough: 0.9), at: SIMD3<Float>(-0.052, 0.09, 0))
            spout = SIMD3<Float>(-0.058, 0.098, 0)
            r = 0.11; mass = 0.5; bounce = 0.05
        // ---- 건강 관리 (0.13.9): 손에 들고 팸에게 직접 씀. 앞(-z)이 팸 쪽 ----
        case "vaccine":
            // 주사기: 비치는 통 + 안의 약(연한 호박색) + 바늘 + 뒤의 누르개. y 축 회전체를 눕혀 바늘이 앞(-z)으로
            let lay = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
            var clear = PhysicallyBasedMaterial()
            clear.baseColor = .init(tint: UIColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 1))
            clear.roughness = .init(floatLiteral: 0.12)
            clear.blending = .transparent(opacity: .init(floatLiteral: 0.38))
            add(Geo.lathe([(0, -0.046), (0.0075, -0.044), (0.0075, 0), (0, 0)], seg: 20), clear, rot: lay)
            add(Geo.lathe([(0, -0.042), (0.0062, -0.042), (0.0062, -0.016), (0, -0.016)], seg: 16), Geo.mat(SIMD3<Float>(0.98, 0.80, 0.40), rough: 0.3), rot: lay)
            add(Geo.lathe([(0, -0.052), (0.0026, -0.05), (0.0026, -0.044), (0, -0.044)], seg: 12), Geo.mat(SIMD3<Float>(0.30, 0.62, 0.90), rough: 0.4), rot: lay)
            add(Geo.lathe([(0, -0.074), (0.0009, -0.073), (0.0009, -0.05), (0, -0.05)], seg: 8), Geo.mat(SIMD3<Float>(0.85, 0.86, 0.88), rough: 0.15, metal: 1), rot: lay)
            add(.generateBox(width: 0.026, height: 0.003, depth: 0.004, cornerRadius: 0.001), Geo.mat(SIMD3<Float>(0.95, 0.95, 0.95), rough: 0.4), at: SIMD3<Float>(0, 0, 0.001))
            add(Geo.lathe([(0, -0.016), (0.0058, -0.016), (0.0058, -0.013), (0.002, -0.013), (0.002, 0.018), (0.008, 0.018), (0.008, 0.021), (0, 0.021)], seg: 16),
                Geo.mat(SIMD3<Float>(0.95, 0.95, 0.95), rough: 0.5), rot: lay)
            careTip = SIMD3<Float>(0, 0, -0.074)
            r = 0.06; shape = .generateBox(size: SIMD3<Float>(0.02, 0.02, 0.1)); mass = 0.02; bounce = 0.1
        case "checkup":
            // 청진기 (0.13.72 실제 모양으로): 은빛 가슴판(진동판 + 검은 테) → 짧은 금속 목 → 손 뒤로 늘어진 고무관(하나) → 금속 Y 이음 →
            // 두 갈래 고무관 → 은빛 귀꽂이 관 + 검은 귀마개. 전엔 판 하나에 검은 공 10개를 줄지어 놓아 구슬을 꿴 것 같았음
            let lay = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
            let chrome = Geo.mat(SIMD3<Float>(0.84, 0.85, 0.87), rough: 0.14, metal: 1)
            let rubber = Geo.mat(SIMD3<Float>(0.08, 0.08, 0.09), rough: 0.55)
            let cp = SIMD3<Float>(0, 0, -0.03)
            // 가슴판: 앞(-z)이 팸 쪽. 얇은 진동판(흰 회색) + 은빛 몸통 + 검은 테
            add(Geo.lathe([(0, -0.004), (0.0175, -0.004), (0.0185, -0.002), (0.0185, 0.004), (0.016, 0.007), (0.006, 0.008), (0.005, 0.012), (0, 0.012)], seg: 32), chrome, at: cp, rot: lay)
            add(Geo.lathe([(0, -0.0045), (0.0165, -0.0045), (0.0165, -0.0040), (0, -0.0040)], seg: 32), Geo.mat(SIMD3<Float>(0.90, 0.91, 0.92), rough: 0.35), at: cp, rot: lay)
            add(Geo.lathe([(0.0168, -0.0048), (0.0198, -0.0045), (0.0202, 0.0005), (0.0186, 0.001), (0.0172, -0.002)], seg: 32), rubber, at: cp, rot: lay)
            // 금속 목 (판 뒤에서 위로 꺾여 관으로)
            add(Geo.tube([cp + SIMD3<Float>(0, 0, 0.010), cp + SIMD3<Float>(0, 0.004, 0.018), cp + SIMD3<Float>(0, 0.010, 0.024)], radius: 0.0028, seg: 12, per: 6), chrome)
            // 고무관 하나: 손을 지나 뒤아래로 늘어짐
            let yJ = SIMD3<Float>(0.008, -0.095, 0.075)
            add(Geo.tube([cp + SIMD3<Float>(0, 0.010, 0.024), SIMD3<Float>(0, 0.012, 0.012), SIMD3<Float>(0.004, -0.004, 0.035), SIMD3<Float>(0.010, -0.040, 0.055),
                          SIMD3<Float>(0.010, -0.075, 0.066), yJ], radius: 0.0036, seg: 12), rubber)
            // Y 이음 (은빛 작은 마디)
            add(.generateSphere(radius: 0.0052), chrome, at: yJ)
            // 두 갈래 고무관 → 은빛 귀꽂이 관 → 검은 귀마개
            for sx: Float in [-1, 1] {
                let e0 = yJ + SIMD3<Float>(sx * 0.026, -0.022, 0.030)      // 고무관 끝 = 귀꽂이 관 시작
                add(Geo.tube([yJ, yJ + SIMD3<Float>(sx * 0.010, -0.014, 0.010), yJ + SIMD3<Float>(sx * 0.020, -0.022, 0.020), e0], radius: 0.0030, seg: 10, per: 6), rubber)
                let e1 = e0 + SIMD3<Float>(sx * 0.006, 0.030, 0.012), e2 = e1 + SIMD3<Float>(-sx * 0.010, 0.016, 0.004)
                add(Geo.tube([e0, e0 + SIMD3<Float>(sx * 0.004, 0.014, 0.006), e1, e2], radius: 0.0016, seg: 10, per: 6), chrome)
                let tip = ModelEntity(mesh: .generateSphere(radius: 1), materials: [rubber])
                tip.scale = SIMD3<Float>(0.0045, 0.0055, 0.0045)
                tip.position = e2 + SIMD3<Float>(-sx * 0.003, 0.004, 0)
                entity.addChild(tip)
            }
            careTip = cp
            r = 0.07; shape = ShapeResource.generateBox(size: SIMD3<Float>(0.07, 0.15, 0.17)).offsetBy(translation: SIMD3<Float>(0, -0.055, 0.045)); mass = 0.08; bounce = 0.1
        case "deworm", "heartworm", "joint", "probiotic":
            // 약 한 알: 구충제 = 흰 둥근 알, 심장사상충 예방약 = 고기맛 갈색 네모 츄어블, 관절 영양제 = 연갈색 뼈 모양, 유산균 = 노르스름한 둥근 알
            switch item {
            case "heartworm":
                add(.generateBox(width: 0.016, height: 0.010, depth: 0.016, cornerRadius: 0.003), Geo.mat(SIMD3<Float>(0.45, 0.26, 0.16), rough: 0.85))
            case "joint":
                let m = Geo.mat(SIMD3<Float>(0.78, 0.62, 0.42), rough: 0.8)
                add(.generateBox(width: 0.018, height: 0.006, depth: 0.007, cornerRadius: 0.002), m)
                for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { add(.generateSphere(radius: 0.004), m, at: SIMD3<Float>(sx * 0.009, 0, sz * 0.0032)) } }
            default:
                let m = item == "deworm" ? Geo.mat(SIMD3<Float>(0.96, 0.96, 0.94), rough: 0.5) : Geo.mat(SIMD3<Float>(0.96, 0.88, 0.62), rough: 0.6)
                let e = ModelEntity(mesh: .generateSphere(radius: 1), materials: [m])
                e.scale = SIMD3<Float>(0.008, 0.004, 0.008)
                entity.addChild(e)
            }
            r = 0.03; mass = 0.004; bounce = 0.1
        case "toothpaste":
            // 칫솔에 치약을 짠 것: 손잡이 + 머리의 흰 솔 + 파르스름한 치약 (머리를 입에 대고 문지름)
            // 0.13.72: 상자 셋이던 것을 실제 칫솔처럼 — 살짝 휜 손잡이(목이 가늘어짐) + 솔 다발(작은 원기둥 여러 개) + 둥글게 짠 치약
            let handle = Geo.mat(SIMD3<Float>(0.35, 0.70, 0.62), rough: 0.35, coat: 0.6)
            // 0.14.13: 손잡이 뒤쪽은 치약이 든 비치는 통(치약 넣는 칫솔) + 끝의 돌리는 마개 — 통 속 치약 길이와 눈금으로 남은 번을 봄 (showCan)
            add(Geo.tube([SIMD3<Float>(0, -0.0006, 0.026), SIMD3<Float>(0, 0, 0.02), SIMD3<Float>(0, 0.002, -0.02), SIMD3<Float>(0, 0.002, -0.05)], radius: 0.0042, seg: 12), handle)
            let along = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
            add(.generateCylinder(height: 0.046, radius: 0.0057), Prop.clearMat(SIMD3<Float>(0.82, 0.94, 0.92), 0.32), at: SIMD3<Float>(0, -0.001, 0.047), rot: along)
            add(.generateCylinder(height: 0.005, radius: 0.0059), handle, at: SIMD3<Float>(0, -0.001, 0.0725), rot: along)
            add(.generateBox(width: 0.011, height: 0.005, depth: 0.026, cornerRadius: 0.0024), handle, at: SIMD3<Float>(0, 0.002, -0.042))
            let bristle = Geo.mat(SIMD3<Float>(0.97, 0.97, 0.97), rough: 0.8)
            for ix in -1...1 { for iz in -3...3 {
                add(.generateCylinder(height: 0.008, radius: 0.0013), bristle, at: SIMD3<Float>(Float(ix) * 0.0032, 0.0085, -0.042 + Float(iz) * 0.0034))
            } }
            add(Geo.tube([SIMD3<Float>(0, 0.0145, -0.051), SIMD3<Float>(0.001, 0.0150, -0.044), SIMD3<Float>(-0.001, 0.0148, -0.037), SIMD3<Float>(0, 0.0146, -0.032)], radius: 0.0022, seg: 10, per: 6),
                Geo.mat(SIMD3<Float>(0.72, 0.90, 0.97), rough: 0.25))
            careTip = SIMD3<Float>(0, 0.01, -0.04)
            r = 0.07; shape = .generateBox(size: SIMD3<Float>(0.012, 0.02, 0.13)); mass = 0.015; bounce = 0.1
        case "wipes":
            // 물티슈 한 장 (접힌 것)
            add(.generateBox(width: 0.07, height: 0.004, depth: 0.05, cornerRadius: 0.0015), Geo.mat(SIMD3<Float>(0.92, 0.96, 0.98), rough: 0.85))
            add(.generateBox(width: 0.07, height: 0.003, depth: 0.05, cornerRadius: 0.0015), Geo.mat(SIMD3<Float>(0.88, 0.93, 0.96), rough: 0.85), at: SIMD3<Float>(0.002, 0.0035, 0.002))
            r = 0.05; shape = .generateBox(size: SIMD3<Float>(0.07, 0.008, 0.05)); mass = 0.005; bounce = 0.05
        // ---- 0.13.84 새 살림 ----
        case "nailclip":
            // 발톱깎이: 빨간 손잡이 둘 + 은빛 둥근 날 (앞 -z 가 날)
            let red = Geo.mat(SIMD3<Float>(0.80, 0.22, 0.24), rough: 0.5), steel = Geo.mat(SIMD3<Float>(0.82, 0.83, 0.85), rough: 0.2, metal: 1)
            for sx: Float in [-1, 1] {
                let h = ModelEntity(mesh: .generateBox(width: 0.012, height: 0.008, depth: 0.075, cornerRadius: 0.004), materials: [red])
                h.position = SIMD3<Float>(sx * 0.008, 0, 0.02); h.orientation = simd_quatf(angle: sx * 0.12, axis: SIMD3<Float>(0, 1, 0))
                entity.addChild(h)
            }
            add(.generateBox(width: 0.016, height: 0.007, depth: 0.03, cornerRadius: 0.004), steel, at: SIMD3<Float>(0, 0, -0.028))
            add(.generateSphere(radius: 0.005), steel, at: SIMD3<Float>(0, 0.004, -0.01))
            careTip = SIMD3<Float>(0, 0, -0.045)
            r = 0.06; shape = .generateBox(size: SIMD3<Float>(0.03, 0.012, 0.11)); mass = 0.03; bounce = 0.1
        case "earclean":
            // 귀 세정제: 흰 병 + 파란 띠 + 가는 주둥이 (앞 -z)
            let lay = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
            add(Geo.lathe([(0, 0.0), (0.019, 0.0), (0.02, 0.06), (0.012, 0.072), (0.004, 0.09), (0, 0.092)], seg: 20), Geo.mat(SIMD3<Float>(0.95, 0.95, 0.96), rough: 0.35), rot: lay)
            // 0.14.13: 파란 띠를 이름표 크기로 넓힘(1.8 → 4.6cm) — 위쪽에 한 통 횟수만큼 흰 점, 쓸 때마다 하나씩 짙게 (showCan)
            add(.generateBox(width: 0.041, height: 0.041, depth: 0.046, cornerRadius: 0.02), Geo.mat(SIMD3<Float>(0.30, 0.58, 0.88), rough: 0.4), at: SIMD3<Float>(0, 0, -0.03))
            careTip = SIMD3<Float>(0, 0, -0.092)
            r = 0.06; shape = .generateBox(size: SIMD3<Float>(0.04, 0.04, 0.09)); mass = 0.05; bounce = 0.1
        case "laser":
            // 레이저 포인터: 은빛 펜 + 앞의 빨간 창 (앞 -z 로 비춤)
            let lay = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
            add(Geo.lathe([(0, 0.06), (0.0065, 0.058), (0.0065, -0.05), (0.005, -0.06), (0, -0.06)], seg: 16), Geo.mat(SIMD3<Float>(0.72, 0.74, 0.78), rough: 0.25, metal: 1), rot: lay)
            add(.generateSphere(radius: 0.004), UnlitMaterial(color: UIColor(red: 1, green: 0.15, blue: 0.1, alpha: 1)), at: SIMD3<Float>(0, 0, -0.06))
            add(.generateBox(width: 0.005, height: 0.003, depth: 0.012, cornerRadius: 0.001), Geo.mat(SIMD3<Float>(0.15, 0.15, 0.16), rough: 0.5), at: SIMD3<Float>(0, 0.0065, -0.01))
            careTip = SIMD3<Float>(0, 0, -0.064)
            r = 0.06; shape = .generateBox(size: SIMD3<Float>(0.014, 0.014, 0.12)); mass = 0.03; bounce = 0.1
        case "treatball":
            // 간식 굴리는 공 (지름 9cm). 0.14.36 (형선님 12/21 5번): 비치는 주황 껍데기 + 흰 이음 띠 + 간식이 나오는 구멍 둘 — 안에 든 간식이 껍데기 너머로
            // 보임(아래쪽에 모여 있고 공이 굴러도 늘 아래로 — settleTreats). 전엔 '반은 하양'을 공을 가로지르는 납작한 흰 판(9.2cm)으로 만들어 공이
            // 구르면 판이 공 밖으로 비스듬히 튀어나와 보였고, 간식 조각은 공 겉(가운데에서 5~9cm, 공 반지름 4.5cm)에 붙어 공과 함께 돌았음
            var shell = PhysicallyBasedMaterial()
            shell.baseColor = .init(tint: UIColor(red: 0.98, green: 0.58, blue: 0.22, alpha: 1))
            shell.roughness = .init(floatLiteral: 0.25)
            shell.clearcoat = .init(floatLiteral: 1)
            shell.blending = .transparent(opacity: .init(floatLiteral: 0.55))
            add(.generateSphere(radius: 0.045), shell)
            add(Geo.lathe([(0.0446, -0.0024), (0.0462, -0.0016), (0.0462, 0.0016), (0.0446, 0.0024)], seg: 32), Geo.mat(SIMD3<Float>(0.96, 0.95, 0.92), rough: 0.35))
            for a in Prop.treatballHoles {
                let n = simd_normalize(a)
                let h = ModelEntity(mesh: .generateCylinder(height: 0.002, radius: 0.009), materials: [Geo.mat(SIMD3<Float>(0.14, 0.10, 0.07), rough: 0.9)])
                h.position = n * 0.0445
                h.orientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: n)
                entity.addChild(h)
            }
            r = 0.045; shape = .generateSphere(radius: 0.045); mass = 0.12; bounce = 0.25
        case "catnip":
            // 캣닢 쿠션: 연두 바탕 손바닥만 한 베개(16×11cm) + 짙은 잎 무늬
            add(.generateBox(width: 0.16, height: 0.035, depth: 0.11, cornerRadius: 0.016), Geo.fabric("plush", SIMD3<Float>(0.62, 0.78, 0.46)), at: SIMD3<Float>(0, 0.0175, 0))
            for (x, z, a) in [(Float(-0.04), Float(-0.02), Float(0.5)), (0.03, 0.025, -0.7), (0.05, -0.03, 1.4)] {
                let lf = ModelEntity(mesh: .generateBox(width: 0.03, height: 0.002, depth: 0.012, cornerRadius: 0.005), materials: [Geo.mat(SIMD3<Float>(0.25, 0.48, 0.22), rough: 0.8)])
                lf.position = SIMD3<Float>(x, 0.0355, z); lf.orientation = simd_quatf(angle: a, axis: SIMD3<Float>(0, 1, 0))
                entity.addChild(lf)
            }
            r = 0.09; shape = ShapeResource.generateBox(size: SIMD3<Float>(0.16, 0.035, 0.11)).offsetBy(translation: SIMD3<Float>(0, 0.0175, 0)); mass = 0.05
        case "toybox":
            // 장난감 바구니: 40×30cm 짠 바구니(위가 열림). 0.13.96: 벽 18cm → 9cm (Specs.toyboxWall — 팸이 고개를 넘겨 꺼낼 수 있게)
            let wv = Geo.fabric("weave", SIMD3<Float>(0.72, 0.58, 0.40))
            let H = Specs.toyboxWall, T = Specs.toyboxWallT
            add(.generateBox(width: 0.40, height: Specs.toyboxFloor, depth: 0.30, cornerRadius: 0.006), wv, at: SIMD3<Float>(0, Specs.toyboxFloor / 2, 0))
            for sx: Float in [-1, 1] { add(.generateBox(width: T, height: H, depth: 0.30, cornerRadius: 0.006), wv, at: SIMD3<Float>(sx * (0.20 - T / 2), H / 2, 0)) }
            for sz: Float in [-1, 1] { add(.generateBox(width: 0.40, height: H, depth: T, cornerRadius: 0.006), wv, at: SIMD3<Float>(0, H / 2, sz * (0.15 - T / 2))) }
            r = 0.24; mass = 1
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.40, Specs.toyboxFloor, 0.30)).offsetBy(translation: SIMD3<Float>(0, Specs.toyboxFloor / 2, 0))
            var cs: [ShapeResource] = [shape]
            for sx: Float in [-1, 1] { cs.append(ShapeResource.generateBox(size: SIMD3<Float>(T, H, 0.30)).offsetBy(translation: SIMD3<Float>(sx * (0.20 - T / 2), H / 2, 0))) }
            for sz: Float in [-1, 1] { cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.40, H, T)).offsetBy(translation: SIMD3<Float>(0, H / 2, sz * (0.15 - T / 2)))) }
            shapes = cs
        case "fountain":
            // 흐르는 물그릇: 흰 둥근 받침(지름 24cm, 높이 6cm) + 물 담긴 넓은 그릇 + 가운데 꽃잎 모양 꼭지에서 물이 퐁퐁 넘쳐 흐름
            let wh = Geo.mat(SIMD3<Float>(0.94, 0.95, 0.96), rough: 0.3)
            // 0.13.97: 물 담는 그릇을 3.6cm 깊이의 비탈 그릇으로 — 물이 줄면 물 면이 내려가며 좁아지고(흰 비탈이 드러남) 빛도 옅어짐.
            // 전엔 얕은 접시(물 높이 8mm 차이)라 가득일 때와 거의 빈 때가 거의 같아 보였음
            add(Geo.lathe([(0, 0), (0.12, 0), (0.12, 0.05), (0.112, 0.06), (0.104, 0.058), (0.045, 0.022), (0, 0.022)], seg: 48), wh)
            add(Geo.lathe([(0, 0.022), (0.028, 0.022), (0.024, 0.075), (0.012, 0.085), (0, 0.086)], seg: 24), Geo.mat(SIMD3<Float>(0.70, 0.86, 0.92), rough: 0.25))
            var wm = PhysicallyBasedMaterial()
            wm.baseColor = .init(tint: UIColor(red: 0.62, green: 0.84, blue: 0.98, alpha: 1))
            wm.roughness = .init(floatLiteral: 0.03)
            wm.clearcoat = .init(floatLiteral: 1)
            wm.blending = .transparent(opacity: .init(floatLiteral: 0.62))
            let w = ModelEntity(mesh: .generateCylinder(height: 0.004, radius: 0.098), materials: [Prop.waterMat(1, line: false)])
            entity.addChild(w)
            content = w
            let wl = ModelEntity(mesh: .generateSphere(radius: 0.001), materials: [Prop.waterMat(1, line: true)])
            entity.addChild(wl)
            waterLine = wl
            // 꼭지에서 넘친 물이 물 면에 퍼지는 물결 고리 둘 (animateFlow)
            var rm = UnlitMaterial(color: UIColor(white: 1, alpha: 1))
            rm.blending = .transparent(opacity: .init(floatLiteral: 0.45))
            for _ in 0..<2 {
                let rg = ModelEntity(mesh: Geo.lathe([(0.96, -0.0006), (1.0, 0.0006), (1.04, -0.0006)], seg: 40) ?? .generateSphere(radius: 0.001), materials: [rm])
                entity.addChild(rg)
                ripples.append(rg)
            }
            let fl = ModelEntity(mesh: Geo.lathe([(0, 0.086), (0.010, 0.088), (0.026, 0.072), (0.03, 0.05), (0.027, 0.05), (0.022, 0.07), (0, 0.083)], seg: 24) ?? .generateSphere(radius: 0.01), materials: [wm])
            entity.addChild(fl)
            flowE = fl
            // 꼭지 위로 퐁퐁 솟는 물방울 머리 (흰 물보라 빛)
            var dm = PhysicallyBasedMaterial()
            dm.baseColor = .init(tint: UIColor(red: 0.86, green: 0.95, blue: 1, alpha: 1))
            dm.roughness = .init(floatLiteral: 0.02)
            dm.blending = .transparent(opacity: .init(floatLiteral: 0.75))
            let dome = ModelEntity(mesh: .generateSphere(radius: 0.011), materials: [dm])
            dome.position = SIMD3<Float>(0, 0.089, 0)
            entity.addChild(dome)
            flowDome = dome
            r = 0.13; mass = 1.5; bounce = 0.05
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.24, 0.06, 0.24)).offsetBy(translation: SIMD3<Float>(0, 0.03, 0))
        case "tunnel":
            // 바스락 터널: 길이 1m 부스럭 천 관 (철사 고리로 둥글게) — 축은 z.
            // 0.13.86: 바닥에 놓인 터널처럼 아래가 판판(바닥 폭 22cm)하고 위는 둥근 단면(높이 29cm). 전엔 완전한 원통이라 바닥이 한 줄로만 닿아,
            // 안을 걷는 고양이 발(가운데서 양옆 4~6cm)이 둥근 바닥 천을 뚫고 터널 밖으로 비쳐 나왔음
            let cl = Geo.fabric("weave", SIMD3<Float>(0.42, 0.58, 0.80)), ring = Geo.mat(SIMD3<Float>(0.30, 0.42, 0.62), rough: 0.6)
            let prof = Specs.tunnelProfile(0)
            let tube = ModelEntity(mesh: Geo.extrude(prof, z0: -0.5, z1: 0.5) ?? .generateSphere(radius: 0.01), materials: [cl])
            entity.addChild(tube)
            for k in 0..<6 {
                let z = -0.5 + Float(k) * 0.2
                let rg = ModelEntity(mesh: Geo.extrude(Specs.tunnelProfile(0.005), z0: z - 0.006, z1: z + 0.006) ?? .generateSphere(radius: 0.01), materials: [ring])
                entity.addChild(rg)
            }
            r = 0.5; mass = 0.4; bounce = 0.05
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.24, 0.01, 1.0)).offsetBy(translation: SIMD3<Float>(0, 0.005, 0))
            var cs: [ShapeResource] = [shape]
            for sx: Float in [-1, 1] { cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.02, 0.22, 1.0)).offsetBy(translation: SIMD3<Float>(sx * 0.155, 0.13, 0))) }
            cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.22, 0.02, 1.0)).offsetBy(translation: SIMD3<Float>(0, 0.28, 0)))
            shapes = cs
        case "hammock":
            // 창가 해먹 (0.13.86 다시 만듦): 나무 틀(52×42cm, 위 막대 47cm) 네 귀퉁이에 끈으로 매단 천이 가운데로 축 처짐(빈 채 4.5cm).
            // 팸이 올라 누우면 더 깊이 처지고(7cm) 내려앉는 순간 출렁였다 가라앉음 (animateHammock). 0.13.85 는 판판한 천 판이라 의자와 다를 게 없었음
            let wood = Geo.mat(SIMD3<Float>(0.62, 0.46, 0.30), rough: 0.7), cloth = Geo.fabric("plush", SIMD3<Float>(0.90, 0.86, 0.78))
            let cord = Geo.mat(SIMD3<Float>(0.80, 0.74, 0.62), rough: 0.9)
            for sx: Float in [-1, 1] { for sz: Float in [-1, 1] {
                add(.generateBox(width: 0.03, height: 0.48, depth: 0.03, cornerRadius: 0.008), wood, at: SIMD3<Float>(sx * 0.245, 0.24, sz * 0.195))
            } }
            for sz: Float in [-1, 1] { add(.generateBox(width: 0.52, height: 0.025, depth: 0.025, cornerRadius: 0.008), wood, at: SIMD3<Float>(0, 0.47, sz * 0.195)) }
            for sx: Float in [-1, 1] { add(.generateBox(width: 0.025, height: 0.025, depth: 0.42, cornerRadius: 0.008), wood, at: SIMD3<Float>(sx * 0.245, 0.47, 0)) }
            // 천: 위 막대 높이에 매단 모양(가운데 1 만큼 처짐)을 세로로 늘려 처짐 깊이를 바꿈
            let sl = ModelEntity(mesh: Geo.sling(halfW: Specs.slingHalf.x, halfD: Specs.slingHalf.y) ?? .generateBox(width: 0.4, height: 0.01, depth: 0.3), materials: [cloth])
            sl.position = SIMD3<Float>(0, Prop.hammockTop, 0)
            sl.scale = SIMD3<Float>(1, Prop.hammockSagEmpty, 1)
            entity.addChild(sl)
            slingE = sl
            // 네 귀퉁이 끈: 틀 모서리 → 천 귀퉁이
            for sx: Float in [-1, 1] { for sz: Float in [-1, 1] {
                let a = SIMD3<Float>(sx * 0.235, 0.47, sz * 0.185), b = SIMD3<Float>(sx * 0.20, Prop.hammockTop, sz * 0.15)
                let len = simd_distance(a, b)
                let cE = ModelEntity(mesh: .generateBox(width: 0.006, height: len, depth: 0.006), materials: [cord])
                cE.position = (a + b) / 2
                cE.orientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(a - b))
                entity.addChild(cE)
            } }
            r = 0.3; mass = 3; bounce = 0.02
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.40, 0.03, 0.30)).offsetBy(translation: SIMD3<Float>(0, Prop.hammockTop - Prop.hammockSagFull, 0))
            var cs: [ShapeResource] = [shape]
            for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.03, 0.48, 0.03)).offsetBy(translation: SIMD3<Float>(sx * 0.245, 0.24, sz * 0.195))) } }
            shapes = cs
        case "catwheel":
            // 캣휠 (0.13.93, 0.13.95 크기): 바깥 지름 84cm 바퀴(안쪽 반지름 39cm, 폭 28cm, 축 x)가 받침 위 바퀴 받이 둘에 얹혀 돎. 안쪽 바닥엔 미끄럼 막는
            // 가로 띠가 촘촘히 붙어 있어 돌 때 보임. 옆(±x)이 트여 고양이가 옆에서 올라탐
            let shell = Geo.mat(SIMD3<Float>(0.93, 0.91, 0.87), rough: 0.45)
            let track = Geo.mat(SIMD3<Float>(0.42, 0.30, 0.22), rough: 0.9)
            let stand = Geo.mat(SIMD3<Float>(0.90, 0.88, 0.84), rough: 0.5)
            add(.generateBox(width: 0.40, height: 0.05, depth: 2 * Specs.wheelR + 0.10, cornerRadius: 0.02), stand, at: SIMD3<Float>(0, 0.025, 0))
            for sz: Float in [-1, 1] { add(.generateBox(width: 0.32, height: 0.035, depth: 0.08, cornerRadius: 0.015), Geo.mat(SIMD3<Float>(0.85, 0.82, 0.76), rough: 0.6), at: SIMD3<Float>(0, 0.068, sz * 0.3 * Specs.wheelR)) }
            let spin = Entity()
            spin.position = SIMD3<Float>(0, Specs.wheelCY, 0)
            entity.addChild(spin)
            let ri = Specs.wheelR, hw = Specs.wheelHalfW
            if let m = Geo.lathe([(ri + 0.03, -hw), (ri + 0.03, hw), (ri, hw), (ri, -hw), (ri + 0.03, -hw)], seg: 64) {
                let ring = ModelEntity(mesh: m, materials: [shell])
                ring.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1))
                spin.addChild(ring)
            }
            // 바깥 테 (양옆 입술)
            for sx: Float in [-1, 1] {
                if let m = Geo.lathe([(ri + 0.04, -0.006), (ri + 0.04, 0.006), (ri - 0.01, 0.006), (ri - 0.01, -0.006), (ri + 0.04, -0.006)], seg: 64) {
                    let lip = ModelEntity(mesh: m, materials: [shell])
                    lip.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1))
                    lip.position = SIMD3<Float>(sx * hw, 0, 0)
                    spin.addChild(lip)
                }
            }
            for k in 0..<30 {
                let a = Float(k) / 30 * 2 * .pi
                let sl = ModelEntity(mesh: .generateBox(width: 2 * hw - 0.03, height: 0.006, depth: 0.045, cornerRadius: 0.002), materials: [track])
                sl.position = SIMD3<Float>(0, -cos(a) * (ri - 0.003), sin(a) * (ri - 0.003))
                sl.orientation = simd_quatf(angle: -a, axis: SIMD3<Float>(1, 0, 0))
                spin.addChild(sl)
            }
            wheelE = spin
            r = 0.46; mass = 7; bounce = 0.02
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.40, 0.05, 2 * ri + 0.10)).offsetBy(translation: SIMD3<Float>(0, 0.025, 0))
            var cs: [ShapeResource] = [shape]
            for k in 0..<12 {
                let a = Float(k) / 12 * 2 * .pi
                cs.append(ShapeResource.generateBox(size: SIMD3<Float>(2 * hw, 0.03, 0.22))
                    .offsetBy(rotation: simd_quatf(angle: -a, axis: SIMD3<Float>(1, 0, 0)), translation: SIMD3<Float>(0, Specs.wheelCY - cos(a) * (ri + 0.015), sin(a) * (ri + 0.015))))
            }
            shapes = cs
        case "wand":
            // 낚싯대 장난감: 손잡이 + 가는 막대(앞으로 45cm). 끝의 줄·깃털은 swingWand 가 매단 채 흔듦
            let st = Geo.mat(SIMD3<Float>(0.92, 0.86, 0.55), rough: 0.5)
            add(.generateBox(width: 0.016, height: 0.016, depth: 0.10, cornerRadius: 0.006), Geo.mat(SIMD3<Float>(0.85, 0.35, 0.45), rough: 0.6), at: SIMD3<Float>(0, 0, 0.02))
            add(.generateBox(width: 0.006, height: 0.006, depth: 0.40, cornerRadius: 0.002), st, at: SIMD3<Float>(0, 0.0, -0.21))
            r = 0.08; mass = 0.06; bounce = 0.1
        case "cat_treat":
            // 생선 모양 간식
            let m = Geo.mat(SIMD3<Float>(0.80, 0.55, 0.32), rough: 0.85)
            let fish = ModelEntity(mesh: .generateSphere(radius: 1), materials: [m])
            fish.scale = SIMD3<Float>(0.008, 0.006, 0.014)
            entity.addChild(fish)
            add(.generateBox(width: 0.012, height: 0.004, depth: 0.008, cornerRadius: 0.002), m, at: SIMD3<Float>(0, 0, -0.016))
            r = 0.04; mass = 0.01; bounce = 0.1
        case "blanket":
            // 보들보들한 극세사 담요: 잔결 무늬 + 둥근 모서리 + 한쪽 끝 띠
            add(.generateBox(width: 0.54, height: 0.016, depth: 0.44, cornerRadius: 0.008), Geo.fabric("fleece", SIMD3<Float>(0.80, 0.72, 0.62)), at: SIMD3<Float>(0, 0.008, 0))
            add(.generateBox(width: 0.54, height: 0.004, depth: 0.09, cornerRadius: 0.002), Geo.fabric("fleece", SIMD3<Float>(0.62, 0.48, 0.40)), at: SIMD3<Float>(0, 0.0165, 0.155))
            r = 0.27
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.54, 0.016, 0.44)).offsetBy(translation: SIMD3<Float>(0, 0.008, 0))
        case "bed":
            // 둥근 방석: 바닥 + 통통한 둘레 쿠션(도넛) + 가운데 푹신한 방석
            let fab = Geo.fabric("weave", SIMD3<Float>(0.58, 0.55, 0.53))
            add(Geo.lathe([(0, 0), (0.27, 0), (0.275, 0.012), (0, 0.012)], seg: 40), fab)
            var ring: [(Float, Float)] = []
            for i in 0...18 {
                let t = Float(i) / 18 * 2 * .pi
                ring.append((0.22 + 0.052 * cos(t), 0.052 + 0.048 * sin(t)))
            }
            add(Geo.lathe(ring, seg: 40), fab)
            add(Geo.lathe([(0, 0.03), (0.175, 0.03), (0.18, 0.04), (0.17, 0.048), (0.1, 0.053), (0, 0.054)], seg: 36), Geo.fabric("plush", SIMD3<Float>(0.93, 0.90, 0.85)))
            r = 0.28
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.54, 0.05, 0.54)).offsetBy(translation: SIMD3<Float>(0, 0.025, 0))
            // 부딪힘도 실제 모양대로: 바닥판 + 가운데 방석 + 둘레 쿠션(16조각). 0.10.0 은 높이 5cm 납작한 상자라
            // 공이 그 위에 올라가 둘레 쿠션(10cm)을 뚫고 굴러다녔음
            var cs: [ShapeResource] = [ShapeResource.generateBox(size: SIMD3<Float>(0.54, 0.012, 0.54)).offsetBy(translation: SIMD3<Float>(0, 0.006, 0)),
                                       ShapeResource.generateBox(size: SIMD3<Float>(0.32, 0.05, 0.32)).offsetBy(translation: SIMD3<Float>(0, 0.027, 0))]
            for i in 0..<16 {
                let a = Float(i) / 16 * 2 * .pi
                cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.10, 0.10, 0.092))
                    .offsetBy(rotation: simd_quatf(angle: a, axis: SIMD3<Float>(0, 1, 0)), translation: SIMD3<Float>(sin(a) * 0.22, 0.05, cos(a) * 0.22)))
            }
            shapes = cs
        case "pad", "padsheet":
            // 배변 패드: 파란 방수 테두리 + 누빔 무늬 흡수면
            add(.generateBox(width: 0.46, height: 0.004, depth: 0.34, cornerRadius: 0.002), Geo.mat(SIMD3<Float>(0.50, 0.70, 0.88), rough: 0.6), at: SIMD3<Float>(0, 0.002, 0))
            add(.generateBox(width: 0.41, height: 0.003, depth: 0.29), Geo.fabric("quilt", SIMD3<Float>(0.97, 0.97, 0.96)), at: SIMD3<Float>(0, 0.0052, 0))
            // 쓸 때마다 자기 자리에 얼룩 하나씩 (3번 쓰면 3개) + 테두리 모서리의 흡수 표시 점 3개(쓸 때마다 하나씩 노랗게)
            // — 실제 패드의 '젖으면 색이 바뀌는 표시선'처럼. 몇 번 썼고 몇 번 남았는지 패드만 봐도 알 수 있게 (0.10.3)
            var sm = PhysicallyBasedMaterial()
            sm.baseColor = .init(tint: UIColor(red: 0.90, green: 0.80, blue: 0.40, alpha: 1))
            sm.roughness = .init(floatLiteral: 0.7)
            sm.blending = .transparent(opacity: .init(floatLiteral: 0.7))
            for (k, (at, r)) in [(SIMD3<Float>(0.03, 0.0072, -0.02), Float(0.06)), (SIMD3<Float>(-0.09, 0.0073, 0.05), 0.052), (SIMD3<Float>(0.10, 0.0074, 0.06), 0.048)].enumerated() {
                let c = ModelEntity(mesh: Geo.puddle(r, seed: 3 + 5 * k) ?? .generateBox(size: 0.001), materials: [sm])
                c.position = at
                c.isEnabled = false
                entity.addChild(c)
                padStains.append(c)
            }
            content = padStains.first
            for k in 0..<3 {
                let d = ModelEntity(mesh: .generateCylinder(height: 0.0008, radius: 0.0065), materials: [Prop.padDotMat(false)])
                d.position = SIMD3<Float>(0.185 - 0.02 * Float(k), 0.0044, 0.1575)
                entity.addChild(d)
                padDots.append(d)
            }
            r = 0.24
            mass = 0.03; bounce = 0
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.46, 0.012, 0.34)).offsetBy(translation: SIMD3<Float>(0, 0.006, 0))
        case "steps":
            let m = Geo.fabric("weave", SIMD3<Float>(0.80, 0.76, 0.70))
            add(.generateBox(width: 0.36, height: 0.14, depth: 0.50, cornerRadius: 0.012), m, at: SIMD3<Float>(0, 0.07, 0))
            add(.generateBox(width: 0.36, height: 0.14, depth: 0.25, cornerRadius: 0.012), m, at: SIMD3<Float>(0, 0.21, -0.125))
            r = 0.3
            // 0.13.83: 두 칸 그대로 (전엔 통짜 28cm 상자라 아랫칸 위에 놓아도 윗칸 높이에 떴음)
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.36, 0.14, 0.5)).offsetBy(translation: SIMD3<Float>(0, 0.07, 0))
            shapes = [shape, ShapeResource.generateBox(size: SIMD3<Float>(0.36, 0.14, 0.25)).offsetBy(translation: SIMD3<Float>(0, 0.21, -0.125))]
        case "snuffle":
            // 노즈워크 매트 (0.13.83): 46×34cm 회색 펠트 판 위에 여러 빛깔 플리스 술(촘촘한 몽글몽글) — 간식을 놓으면 술 사이로 숨음
            add(.generateBox(width: 0.46, height: 0.01, depth: 0.34, cornerRadius: 0.004), Geo.fabric("plush", SIMD3<Float>(0.42, 0.43, 0.45)), at: SIMD3<Float>(0, 0.005, 0))
            let cols: [SIMD3<Float>] = [SIMD3<Float>(0.62, 0.74, 0.58), SIMD3<Float>(0.93, 0.88, 0.78), SIMD3<Float>(0.90, 0.58, 0.50), SIMD3<Float>(0.58, 0.72, 0.86)]
            let mats = cols.map { Geo.fabric("fleece", $0) }
            var h: UInt64 = 7
            func rnd() -> Float { h = h &* 6364136223846793005 &+ 1442695040888963407; return Float((h >> 33) % 10000) / 10000 }
            for i in 0..<10 {
                for j in 0..<7 {
                    let x = -0.205 + Float(i) * 0.0455 + (rnd() - 0.5) * 0.012, z = -0.144 + Float(j) * 0.048 + (rnd() - 0.5) * 0.012
                    let rr = 0.016 + 0.005 * rnd()
                    let e = ModelEntity(mesh: .generateSphere(radius: rr), materials: [mats[(i * 3 + j * 5 + Int(rnd() * 2)) % mats.count]])
                    e.position = SIMD3<Float>(x, 0.01 + rr * 0.55, z)
                    let sy = 0.8 + 0.3 * rnd()
                    e.scale = SIMD3<Float>(1, sy, 1)
                    entity.addChild(e)
                    balls.append(SIMD3<Float>(x, 0.01 + rr * 0.55 + rr * sy, z))
                }
            }
            r = 0.24
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.46, 0.03, 0.34)).offsetBy(translation: SIMD3<Float>(0, 0.015, 0))
        case "house":
            // 하우스 (0.13.83): 62×56cm, 높이 52cm 천 집 — 바닥 방석, 뒤·옆 벽, 박공지붕, 앞은 둥근 입구(36×40cm). 앞(+z)이 입구
            let wall = Geo.fabric("weave", SIMD3<Float>(0.86, 0.82, 0.74)), roof = Geo.fabric("weave", SIMD3<Float>(0.52, 0.58, 0.62))
            let cush = Geo.fabric("plush", SIMD3<Float>(0.80, 0.70, 0.62))
            add(.generateBox(width: 0.60, height: 0.04, depth: 0.54, cornerRadius: 0.015), cush, at: SIMD3<Float>(0, 0.02, 0))
            add(.generateBox(width: 0.62, height: 0.42, depth: 0.03, cornerRadius: 0.01), wall, at: SIMD3<Float>(0, 0.21, -0.265))
            for sx: Float in [-1, 1] { add(.generateBox(width: 0.03, height: 0.42, depth: 0.56, cornerRadius: 0.01), wall, at: SIMD3<Float>(sx * 0.295, 0.21, 0)) }
            for sx: Float in [-1, 1] {
                add(.generateBox(width: 0.13, height: 0.42, depth: 0.03, cornerRadius: 0.01), wall, at: SIMD3<Float>(sx * 0.245, 0.21, 0.265))
            }
            // 0.14.33 (형선님 12/21 6번): 입구 위 상인방과 앞 세모 벽을 뺌 — 드나들 때 머리 위를 가려 걸리적거려 보였음. 앞은 지붕 밑까지 트인 입구,
            // 뒤 세모 벽·지붕은 그대로라 조립식 장난감 집 모양은 남음
            // 박공: 양쪽으로 기운 두 판 + 뒤 세모 벽 (상자를 돌려 세모로)
            for sx: Float in [-1, 1] {
                let pl = ModelEntity(mesh: .generateBox(width: 0.38, height: 0.03, depth: 0.62, cornerRadius: 0.012), materials: [roof])
                pl.position = SIMD3<Float>(sx * 0.15, 0.49, 0)
                pl.orientation = simd_quatf(angle: -sx * 0.55, axis: SIMD3<Float>(0, 0, 1))
                entity.addChild(pl)
            }
            for sz: Float in [-1] {
                let tri = ModelEntity(mesh: .generateBox(width: 0.30, height: 0.30, depth: 0.028), materials: [wall])
                tri.position = SIMD3<Float>(0, 0.42, sz * 0.265)
                tri.orientation = simd_quatf(angle: .pi / 4, axis: SIMD3<Float>(0, 0, 1))
                tri.scale = SIMD3<Float>(1, 0.62, 1)
                entity.addChild(tri)
            }
            r = 0.36; mass = 2; bounce = 0.05
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.62, 0.04, 0.56)).offsetBy(translation: SIMD3<Float>(0, 0.02, 0))
            var cs: [ShapeResource] = [shape, ShapeResource.generateBox(size: SIMD3<Float>(0.62, 0.42, 0.03)).offsetBy(translation: SIMD3<Float>(0, 0.21, -0.265))]
            for sx: Float in [-1, 1] {
                cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.03, 0.42, 0.56)).offsetBy(translation: SIMD3<Float>(sx * 0.295, 0.21, 0)))
                cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.13, 0.42, 0.03)).offsetBy(translation: SIMD3<Float>(sx * 0.245, 0.21, 0.265)))
            }
            cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.64, 0.14, 0.60)).offsetBy(translation: SIMD3<Float>(0, 0.49, 0)))
            shapes = cs
        case "cattower":
            // 캣타워 (0.13.83 · 0.13.91 한 층 더): 50×50cm 받침, 삼줄 감은 기둥 넷, 발판 셋(40·74·108cm) + 꼭대기 둥지(142cm, 둘레 턱). 첫 발판 끝에 매달린 방울 술
            let carpet = Geo.fabric("plush", SIMD3<Float>(0.84, 0.78, 0.68)), sisal = Geo.fabric("rope", SIMD3<Float>(0.80, 0.70, 0.52))
            add(.generateBox(width: 0.50, height: 0.03, depth: 0.50, cornerRadius: 0.01), carpet, at: SIMD3<Float>(0, 0.015, 0))
            for (x, z, y0, y1) in Prop.towerPosts {
                add(Geo.lathe([(0, 0), (0.045, 0), (0.045, y1 - y0), (0, y1 - y0)], seg: 16), sisal, at: SIMD3<Float>(x, y0, z))
            }
            for (k, pl) in Prop.towerDecks.enumerated() {
                add(.generateBox(width: pl.size.x, height: 0.035, depth: pl.size.y, cornerRadius: 0.012), carpet, at: SIMD3<Float>(pl.c.x, pl.y - 0.0175, pl.c.y))
                if k == Prop.towerDecks.count - 1 {
                    // 꼭대기 둥지: 둘레 5cm 턱
                    for sx: Float in [-1, 1] { add(.generateBox(width: 0.035, height: 0.05, depth: pl.size.y, cornerRadius: 0.012), carpet, at: SIMD3<Float>(pl.c.x + sx * (pl.size.x / 2 - 0.0175), pl.y + 0.025, pl.c.y)) }
                    for sz: Float in [-1, 1] { add(.generateBox(width: pl.size.x, height: 0.05, depth: 0.035, cornerRadius: 0.012), carpet, at: SIMD3<Float>(pl.c.x, pl.y + 0.025, pl.c.y + sz * (pl.size.y / 2 - 0.0175))) }
                }
            }
            // 방울: 첫 발판 밑 고리에 줄로 매달려 흔들림 (고양이가 앞발로 침 — animatePom)
            let piv = Entity()
            piv.position = Specs.towerPom
            entity.addChild(piv)
            let str = ModelEntity(mesh: .generateBox(width: 0.002, height: Specs.towerPomLen - 0.02, depth: 0.002), materials: [Geo.mat(SIMD3<Float>(0.9, 0.9, 0.9), rough: 0.6)])
            str.position = SIMD3<Float>(0, -(Specs.towerPomLen - 0.02) / 2, 0)
            piv.addChild(str)
            let ball = ModelEntity(mesh: .generateSphere(radius: 0.022), materials: [Geo.fabric("fleece", SIMD3<Float>(0.92, 0.50, 0.62))])
            ball.position = SIMD3<Float>(0, -Specs.towerPomLen, 0)
            piv.addChild(ball)
            pomE = piv
            r = 0.34; mass = 8; bounce = 0.02
            shape = ShapeResource.generateBox(size: SIMD3<Float>(0.5, 0.03, 0.5)).offsetBy(translation: SIMD3<Float>(0, 0.015, 0))
            var cs: [ShapeResource] = [shape]
            for (x, z, y0, y1) in Prop.towerPosts { cs.append(ShapeResource.generateBox(size: SIMD3<Float>(0.09, y1 - y0, 0.09)).offsetBy(translation: SIMD3<Float>(x, (y0 + y1) / 2, z))) }
            for pl in Prop.towerDecks { cs.append(ShapeResource.generateBox(size: SIMD3<Float>(pl.size.x, 0.035, pl.size.y)).offsetBy(translation: SIMD3<Float>(pl.c.x, pl.y - 0.0175, pl.c.y))) }
            shapes = cs
        case "ball":
            // 테니스공: 연둣빛 펠트 + 흰 곡선 솔기
            add(.generateSphere(radius: 0.027), Geo.fabric("tennis", SIMD3<Float>(0.84, 0.90, 0.28)))
            r = 0.027; shape = .generateSphere(radius: 0.027); mass = 0.03; bounce = 0.62
        case "rope":
            let m = Geo.fabric("rope", SIMD3<Float>(0.88, 0.82, 0.68)), k = Geo.fabric("rope", SIMD3<Float>(0.78, 0.32, 0.30))
            add(Geo.lathe([(0, -0.09), (0.011, -0.088), (0.011, 0.088), (0, 0.09)], seg: 12), m, rot: simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1)))
            add(.generateSphere(radius: 0.02), k, at: SIMD3<Float>(0.085, 0, 0))
            add(.generateSphere(radius: 0.02), k, at: SIMD3<Float>(-0.085, 0, 0))
            r = 0.1; shape = .generateBox(size: SIMD3<Float>(0.21, 0.036, 0.036)); mass = 0.06; bounce = 0.15
        case "squeak", "chewbone", "antler":
            let col = item == "squeak" ? SIMD3<Float>(0.35, 0.70, 0.86) : (item == "antler" ? SIMD3<Float>(0.56, 0.44, 0.32) : SIMD3<Float>(0.90, 0.84, 0.70))
            let m = Geo.mat(col, rough: item == "squeak" ? 0.45 : 0.8)
            add(Geo.lathe([(0, -0.045), (0.009, -0.044), (0.009, 0.044), (0, 0.045)], seg: 12), m, rot: simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1)))
            for sx: Float in [-1, 1] {
                for sz: Float in [-1, 1] { add(.generateSphere(radius: 0.013), m, at: SIMD3<Float>(sx * 0.047, 0, sz * 0.009)) }
            }
            r = 0.062; shape = .generateBox(size: SIMD3<Float>(0.12, 0.026, 0.044)); mass = 0.04; bounce = 0.3
        case "blanky":
            buildBlanky()
            r = 0.11; shape = .generateBox(size: SIMD3<Float>(0.075, 0.20, 0.05)); mass = 0.06; bounce = 0.05
        case "bottle":
            add(Geo.lathe([(0, 0), (0.019, 0), (0.020, 0.07), (0.013, 0.082), (0.013, 0.09), (0.006, 0.10), (0.004, 0.112), (0, 0.114)], seg: 20),
                Geo.mat(SIMD3<Float>(0.96, 0.95, 0.90), rough: 0.25), at: SIMD3<Float>(0, -0.05, 0))
            add(Geo.lathe([(0, 0.082), (0.0145, 0.082), (0.0145, 0.092), (0, 0.092)], seg: 20), Geo.mat(SIMD3<Float>(0.45, 0.70, 0.85), rough: 0.5), at: SIMD3<Float>(0, -0.05, 0))
            r = 0.06; shape = .generateBox(size: SIMD3<Float>(0.04, 0.115, 0.04)); mass = 0.08; bounce = 0.1
        case "brush":
            add(.generateBox(width: 0.045, height: 0.014, depth: 0.085, cornerRadius: 0.005), Geo.mat(SIMD3<Float>(0.62, 0.45, 0.30), rough: 0.6))
            add(.generateBox(width: 0.038, height: 0.012, depth: 0.075), Geo.mat(SIMD3<Float>(0.12, 0.12, 0.12), rough: 1), at: SIMD3<Float>(0, -0.012, 0))
            add(.generateBox(width: 0.02, height: 0.012, depth: 0.09, cornerRadius: 0.005), Geo.mat(SIMD3<Float>(0.62, 0.45, 0.30), rough: 0.6), at: SIMD3<Float>(0, 0, -0.085))
            r = 0.07; shape = .generateBox(size: SIMD3<Float>(0.045, 0.028, 0.17)); mass = 0.06; bounce = 0.1
        case "treat":
            // 뼈다귀 모양 비스킷
            let m = Geo.mat(SIMD3<Float>(0.72, 0.48, 0.27), rough: 0.9)
            add(.generateBox(width: 0.024, height: 0.008, depth: 0.009, cornerRadius: 0.003), m)
            for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { add(.generateSphere(radius: 0.0055), m, at: SIMD3<Float>(sx * 0.013, 0, sz * 0.0045)) } }
            r = 0.04; mass = 0.01; bounce = 0.1
        case "cat_dental":
            // 고양이 덴탈 트릿: 작고 바삭한 알갱이 (겉이 오톨도톨)
            let m = Geo.mat(SIMD3<Float>(0.62, 0.45, 0.30), rough: 0.95)
            let b = ModelEntity(mesh: .generateSphere(radius: 1), materials: [m])
            b.scale = SIMD3<Float>(0.009, 0.006, 0.009)
            entity.addChild(b)
            for k in 0..<5 { let a = Float(k) / 5 * 2 * .pi; add(.generateSphere(radius: 0.0022), m, at: SIMD3<Float>(cos(a) * 0.006, 0.003, sin(a) * 0.006)) }
            r = 0.03; mass = 0.005; bounce = 0.1
        case "dental":
            let m = Geo.mat(SIMD3<Float>(0.55, 0.78, 0.50), rough: 0.8)
            add(Geo.lathe([(0, -0.037), (0.006, -0.035), (0.0065, 0.035), (0, 0.037)], seg: 6), m, rot: simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1)))
            r = 0.04; mass = 0.015; bounce = 0.1
        case "shampoo":
            // 0.14.13: 비치는 병 — 안의 물비누 높이와 옆 눈금(한 번 = 한 칸)으로 남은 번을 봄 (showCan). 뚜껑은 그대로 불투명
            add(Geo.lathe([(0, 0), (0.024, 0), (0.024, 0.09), (0.010, 0.10), (0.010, 0.106), (0, 0.106)], seg: 24), Prop.clearMat(SIMD3<Float>(0.88, 0.94, 0.98), 0.34), at: SIMD3<Float>(0, -0.055, 0))
            add(Geo.lathe([(0, 0.104), (0.0105, 0.104), (0.0105, 0.118), (0, 0.118)], seg: 20), Geo.mat(SIMD3<Float>(0.80, 0.90, 0.96), rough: 0.3), at: SIMD3<Float>(0, -0.055, 0))
            r = 0.06; shape = .generateBox(size: SIMD3<Float>(0.048, 0.12, 0.048)); mass = 0.1; bounce = 0.1
        case "foodbag":
            // 지퍼 달린 사료 봉지 (세워 두는 봉지): 사료 종류에 따라 띠 색, 위 왼쪽 모서리를 뜯어 입구 (0.13.9 — 오른손으로 쥐고 왼쪽으로 기울여 부음)
            add(.generateBox(width: 0.12, height: 0.17, depth: 0.05, cornerRadius: 0.012), Geo.mat(SIMD3<Float>(0.93, 0.91, 0.86), rough: 0.55), at: SIMD3<Float>(0, 0, 0))
            add(.generateBox(width: 0.12, height: 0.012, depth: 0.012, cornerRadius: 0.003), Geo.mat(SIMD3<Float>(0.75, 0.73, 0.70), rough: 0.5), at: SIMD3<Float>(0, 0.088, 0))
            // 0.14.13: 띠를 왼쪽으로 좁히고(10 → 6.8cm) 오른쪽에 남은 사료가 보이는 세로 창 (showCan)
            let l = ModelEntity(mesh: .generateBox(width: 0.068, height: 0.07, depth: 0.052, cornerRadius: 0.006), materials: [Geo.mat(SIMD3<Float>(0.85, 0.50, 0.20), rough: 0.6)])
            l.position = SIMD3<Float>(-0.018, -0.02, 0)
            entity.addChild(l)
            label = l
            add(.generateSphere(radius: 0.012), Geo.mat(SIMD3<Float>(0.32, 0.20, 0.10), rough: 0.9), at: SIMD3<Float>(-0.044, 0.08, 0))
            spout = SIMD3<Float>(-0.05, 0.088, 0)
            r = 0.1; mass = 0.35; bounce = 0.05
        case "jug":
            // 물병: 비치는 파란 플라스틱 + 안의 물 + 손잡이 + 주둥이
            var pm = PhysicallyBasedMaterial()
            pm.baseColor = .init(tint: UIColor(red: 0.70, green: 0.84, blue: 0.95, alpha: 1))
            pm.roughness = .init(floatLiteral: 0.1)
            pm.blending = .transparent(opacity: .init(floatLiteral: 0.55))
            add(Geo.lathe([(0, -0.09), (0.038, -0.09), (0.04, -0.085), (0.04, 0.05), (0.03, 0.075), (0.014, 0.085), (0.014, 0.105), (0, 0.105)], seg: 28), pm)
            var wm = PhysicallyBasedMaterial()
            wm.baseColor = .init(tint: UIColor(red: 0.50, green: 0.70, blue: 0.86, alpha: 1))
            wm.roughness = .init(floatLiteral: 0.05)
            wm.blending = .transparent(opacity: .init(floatLiteral: 0.45))
            add(Geo.lathe([(0, -0.086), (0.035, -0.086), (0.035, 0.03), (0, 0.03)], seg: 24), wm)
            add(Geo.lathe([(0, 0.098), (0.016, 0.098), (0.016, 0.112), (0, 0.112)], seg: 20), Geo.mat(SIMD3<Float>(0.25, 0.50, 0.85), rough: 0.4))
            spout = SIMD3<Float>(0, 0.112, 0)
            r = 0.1; mass = 0.5; bounce = 0.05
        case "bag":
            // 배변 봉투 한 장 (0.12.8 다시 만듦): 실제 배변 봉투처럼 납작한 반투명 초록 비닐 주머니 — 아래는 둥글고 위는 살짝 벌어진 입구,
            // 입구 양쪽에 묶는 손잡이(얇은 비닐 고리). 0.10.10 은 둥근 컵 모양 + 구슬로 이은 고리라 여전히 이상해 보였음.
            // 똥을 담으면(used) 아래가 불룩해지고 똥이 비쳐 보이며 입구를 묶은 매듭 (bagFull)
            var pm = PhysicallyBasedMaterial()
            pm.baseColor = .init(tint: UIColor(red: 0.36, green: 0.68, blue: 0.40, alpha: 1))
            pm.roughness = .init(floatLiteral: 0.28)
            pm.clearcoat = .init(scale: 0.7)
            pm.blending = .transparent(opacity: .init(floatLiteral: 0.62))
            pm.faceCulling = .none                                   // 열린 봉투 안쪽도 보이게
            let empty = Entity()
            // 손에 들린 부드러운 비닐: 아래는 둥글고 몸통은 구김(지름이 들쭉날쭉), 위는 손이 쥔 쪽으로 좁아졌다 살짝 벌어진 입구
            let pouch = ModelEntity(mesh: Geo.lathe([(0, -0.096), (0.016, -0.095), (0.030, -0.088), (0.039, -0.075), (0.043, -0.058), (0.041, -0.046), (0.044, -0.034),
                                                     (0.042, -0.020), (0.038, -0.006), (0.034, 0.006), (0.031, 0.016), (0.033, 0.024), (0.036, 0.030)], seg: 32) ?? .generateBox(size: 0.01), materials: [pm])
            pouch.scale = SIMD3<Float>(1, 1, 0.30)                   // 납작한 비닐 (앞뒤 두께 2.6cm 쯤)
            empty.addChild(pouch)
            for sx: Float in [-1, 1] {
                // 손잡이: 입구 양쪽 위로 솟은 길쭉한 비닐 고리 (단면 원을 돌린 고리 → 세워서 납작·길쭉하게, 바깥으로 살짝 벌어짐)
                let ring = ModelEntity(mesh: Geo.lathe(Prop.ringProfile(R: 0.011, r: 0.0022), seg: 24) ?? .generateBox(size: 0.01), materials: [pm])
                ring.orientation = simd_quatf(angle: -sx * 0.25, axis: SIMD3<Float>(0, 0, 1)) * simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
                ring.scale = SIMD3<Float>(0.85, 0.35, 1.5)
                ring.position = SIMD3<Float>(sx * 0.021, 0.046, 0)
                empty.addChild(ring)
            }
            entity.addChild(empty)
            let full = Entity()
            let fp = ModelEntity(mesh: Geo.lathe([(0, -0.080), (0.020, -0.079), (0.036, -0.071), (0.046, -0.055), (0.048, -0.036), (0.040, -0.012),
                                                  (0.026, 0.010), (0.012, 0.026), (0.006, 0.034)], seg: 32) ?? .generateBox(size: 0.01), materials: [pm])
            fp.scale = SIMD3<Float>(1, 1, 0.62)                      // 아래가 똥으로 불룩
            full.addChild(fp)
            let pmat = Geo.mat(SIMD3<Float>(0.22, 0.14, 0.08), rough: 0.5)
            for (c, sc) in [(SIMD3<Float>(-0.012, -0.058, 0), SIMD3<Float>(0.017, 0.011, 0.012)), (SIMD3<Float>(0.010, -0.054, 0.002), SIMD3<Float>(0.015, 0.012, 0.011)),
                            (SIMD3<Float>(0.001, -0.044, -0.002), SIMD3<Float>(0.013, 0.010, 0.010))] {
                let e = ModelEntity(mesh: .generateSphere(radius: 1), materials: [pmat])
                e.position = c; e.scale = sc
                full.addChild(e)                                     // 비닐 너머로 비쳐 보이는 똥
            }
            let knot = ModelEntity(mesh: .generateSphere(radius: 0.0085), materials: [pm])
            knot.position = SIMD3<Float>(0, 0.038, 0); knot.scale = SIMD3<Float>(1.2, 0.9, 1)
            full.addChild(knot)
            for sx: Float in [-1, 1] {
                // 묶고 남은 손잡이 두 귀
                let ear = ModelEntity(mesh: Geo.lathe(Prop.ringProfile(R: 0.010, r: 0.0024), seg: 20) ?? .generateBox(size: 0.01), materials: [pm])
                ear.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0)) * simd_quatf(angle: sx * 0.5, axis: SIMD3<Float>(0, 1, 0))
                ear.scale = SIMD3<Float>(1, 0.45, 1.3)
                ear.position = SIMD3<Float>(sx * 0.010, 0.050, 0)
                full.addChild(ear)
            }
            full.isEnabled = false
            entity.addChild(full)
            bagEmpty = empty; bagFull = full
            r = 0.06; mass = 0.01; bounce = 0
        case "poop":
            // 굽은 통나무 모양 세 마디 (윤기 있는 짙은 갈색)
            let m = Geo.mat(SIMD3<Float>(0.27, 0.17, 0.09), rough: 0.45)
            let segs: [(SIMD3<Float>, SIMD3<Float>, Float)] = [(SIMD3<Float>(0, 0.008, -0.014), SIMD3<Float>(0.0085, 0.0075, 0.012), 0.3),
                                                               (SIMD3<Float>(0.004, 0.0085, 0.004), SIMD3<Float>(0.009, 0.008, 0.013), -0.2),
                                                               (SIMD3<Float>(-0.002, 0.0075, 0.02), SIMD3<Float>(0.0075, 0.0068, 0.010), -0.7)]
            for (c, sc, yw) in segs {
                let e = ModelEntity(mesh: .generateSphere(radius: 1), materials: [m])
                e.position = c; e.scale = sc; e.orientation = Q.ry(yw)
                entity.addChild(e)
            }
            r = 0.05; shape = ShapeResource.generateBox(size: SIMD3<Float>(0.09, 0.05, 0.09)).offsetBy(translation: SIMD3<Float>(0, 0.02, 0))
        default: // pee: 고르지 않은 테두리의 비치는 웅덩이
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: UIColor(red: 0.93, green: 0.84, blue: 0.42, alpha: 1))
            m.roughness = .init(floatLiteral: 0.03)
            m.clearcoat = .init(scale: 1)
            m.blending = .transparent(opacity: .init(floatLiteral: 0.5))
            let c = ModelEntity(mesh: Geo.puddle(0.075, seed: Int.random(in: 0...99, using: &Rng.g)) ?? .generateBox(size: 0.001), materials: [m])
            c.position = SIMD3<Float>(0, 0.0015, 0)
            entity.addChild(c)
            content = c
            r = 0.08; shape = ShapeResource.generateBox(size: SIMD3<Float>(0.16, 0.03, 0.16)).offsetBy(translation: SIMD3<Float>(0, 0.015, 0))
        }
        if item == "bag" || item == "padsheet" {
            let l = Entity()
            for c in Array(entity.children) { l.addChild(c) }
            entity.addChild(l)
            look = l
        }
        radius = r
        // 손에 쥐는 것·장난감은 부딪힘 모양을 실제 그린 모양의 상자에 맞춤 (0.5.x: 어림한 상자가 모양보다 커서 블랭키씨 등이 바닥·담요 위에 떠 있었음)
        if kind == .toy || kind == .tool {
            let vb = entity.visualBounds(relativeTo: entity)
            let e = vb.extents
            if e.x > 0.003 && e.y > 0.003 && e.z > 0.003 && e.x < 1 && e.y < 1 && e.z < 1 {
                if item == "ball" || item == "ball_mini" || item == "squeak_ball" {
                    shape = ShapeResource.generateSphere(radius: max(e.x, e.y, e.z) / 2).offsetBy(translation: vb.center)
                } else {
                    shape = ShapeResource.generateBox(size: e).offsetBy(translation: vb.center)
                }
                halfV = e / 2
                centerV = vb.center
            }
        }
        entity.components.set(PropTag(id: uid))
        entity.components.set(CollisionComponent(shapes: shapes ?? [shape]))
        entity.components.set(InputTargetComponent())
        if kind == .toy || kind == .tool {
            // 무게·도는 무게(관성)를 실제 모양으로 계산 — 0.4.0 은 무게만 주어 관성이 기본값(수십 g 물건에 너무 큼)이라
            // 부딪혀도 잘 돌지 않고 풍선처럼 둥둥 떠다니듯 움직였음
            var b = PhysicsBodyComponent(massProperties: PhysicsMassProperties(shape: shape, mass: mass),
                                         material: PhysicsMaterialResource.generate(friction: item == "blanky" || item == "padsheet" || item == "bag" ? 0.95 : 0.7, restitution: bounce), mode: .dynamic)
            b.linearDamping = item == "padsheet" ? 0.9 : 0.05             // 패드는 종이처럼 천천히 내려앉음
            b.isContinuousCollisionDetectionEnabled = true        // 빨리 던져도 소파·벽(얇은 스캔 면)을 뚫고 지나가지 않게
            b.angularDamping = item == "ball" || item == "ball_mini" || item == "squeak_ball" ? 0.15 : 0.6
            entity.components.set(b)
            entity.components.set(PhysicsMotionComponent())
        } else if kind == .fixed {
            // 바닥에 놓아 두는 것도 부딪힘 몸을 가짐 (0.4.0: 부딪힘 모양만 있고 물리 몸이 없어 장난감이 담요·그릇을 뚫고 바닥까지 묻혔음)
            // 손으로 옮기므로 '움직이게 놓는 몸'(kinematic) — 중력·밀림은 받지 않음
            entity.components.set(PhysicsBodyComponent(massProperties: .default,
                                                       material: PhysicsMaterialResource.generate(friction: 0.9, restitution: 0.05), mode: .kinematic))
        }
        if item == "pee" { fill = 1 }
        showFill()
    }

    private var halfV: SIMD3<Float>?
    private var centerV = SIMD3<Float>(0, 0, 0)
    /// 작아서 손이 조금 빗나가도 잡혀야 하는 것
    /// 물 자리가 가운데에서 떨어진 거리 (0.13.10): 원반은 가장자리를 묾 — 가운데를 물면 입이 원반 한가운데에 꽂혀 얼굴이 원반에 파묻혔음
    /// 링 터그도 테를 묾 (0.14.49: 가운데를 물어 뒤쪽 테가 목 속을 지나갔음)
    var biteOff: Float { item == "frisbee" ? 0.082 : (item == "rope_ring" ? 0.055 : 0) }
    /// 그쪽(from)에서 다가갈 때 물 자리
    func bitePoint(from q: SIMD3<Float>) -> SIMD3<Float> {
        guard biteOff > 0 else { return pos }
        var d = SIMD3<Float>(q.x - pos.x, 0, q.z - pos.z)
        let l = simd_length(d)
        d = l > 1e-3 ? d / l : SIMD3<Float>(0, 0, 1)
        return pos + d * biteOff
    }
    var small: Bool { ["treat", "dental", "ball", "bag", "deworm", "heartworm", "joint", "probiotic"].contains(base) }

    private func add(_ mesh: MeshResource?, _ m: RealityKit.Material, at p: SIMD3<Float> = .zero, rot: simd_quatf? = nil) {
        guard let mesh else { return }
        let e = ModelEntity(mesh: mesh, materials: [m])
        e.position = p
        if let rot { e.orientation = rot }
        entity.addChild(e)
    }

    /// 사료 봉지 띠 색: 퍼피 주황, 어덜트 초록, 시니어 파랑
    private func paintBag() {
        guard let l = label else { return }
        var c: SIMD3<Float> = foodId.contains("senior") ? SIMD3<Float>(0.30, 0.50, 0.80) : (foodId.contains("adult") ? SIMD3<Float>(0.35, 0.62, 0.35) : SIMD3<Float>(0.88, 0.52, 0.20))
        // 고양이 사료 (0.12.0): 키튼 분홍, 어덜트 청록, 시니어 보라
        if foodId == "food_kitten" { c = SIMD3<Float>(0.90, 0.55, 0.65) }
        else if foodId.hasPrefix("food_cat") { c = foodId.contains("senior") ? SIMD3<Float>(0.55, 0.45, 0.78) : SIMD3<Float>(0.25, 0.62, 0.65) }
        l.model?.materials = [Geo.mat(c, rough: 0.6)]
    }

    /// 닦은 패드는 누렇게, 똥을 담은 봉투는 불룩하게
    private func showUsed() {
        guard used else { return }
        if item == "padsheet" {
            wiping(1, ph: 0)                                         // 다 닦은 패드: 오줌을 머금고 구겨진 채
        } else if item == "bag" {
            bagEmpty?.isEnabled = false
            bagFull?.isEnabled = true
        }
    }

    /// 패드로 닦는 중 (0.12.8): k = 닦은 정도 0~1. 손바닥에 뭉쳐 쥔 듯 구겨지고(손이 움직이면 조금씩 일렁임) 아랫면부터 노랗게 젖어 듦.
    /// 0.12.7 까지는 판판한 패드가 그대로 오줌 위를 지나가기만 해서 닦는 느낌이 없었음
    func wiping(_ k: Float, ph: Float) {
        guard let l = look else { return }
        let c = min(1, k * 1.6)
        l.scale = SIMD3<Float>(1 - 0.50 * c + 0.03 * sin(ph), 1 + 5 * c, 1 - 0.55 * c + 0.03 * cos(ph * 1.3))
        l.orientation = simd_quatf(angle: 0.25 * c * sin(ph * 0.5), axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: 0.18 * c, axis: SIMD3<Float>(1, 0, 0))
        if wipeStain == nil {
            var sm = PhysicallyBasedMaterial()
            sm.baseColor = .init(tint: UIColor(red: 0.88, green: 0.76, blue: 0.36, alpha: 1))
            sm.roughness = .init(floatLiteral: 0.75)
            sm.blending = .transparent(opacity: .init(floatLiteral: 0.75))
            let e = ModelEntity(mesh: Geo.puddle(0.08, seed: 7) ?? .generateBox(size: 0.001), materials: [sm])
            e.position = SIMD3<Float>(0, 0.0068, 0)
            l.addChild(e)
            let u = ModelEntity(mesh: Geo.puddle(0.08, seed: 9) ?? .generateBox(size: 0.001), materials: [sm])
            u.position = SIMD3<Float>(0, -0.0072, 0)
            u.orientation = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
            e.addChild(u)
            wipeStain = e
        }
        wipeStain?.scale = SIMD3<Float>(repeating: max(0.01, min(1, k)))
    }

    /// 붓는 입구에서 나온 것이 v0 로 나가 떨어져 높이 y 에 닿는 때와 자리 (포물선, 0.12.8)
    nonisolated static func arc(_ a: SIMD3<Float>, _ v0: SIMD3<Float>, toY y: Float) -> (t: Float, at: SIMD3<Float>) {
        let h = a.y - y
        guard h > 0.001 else { return (0, a) }
        // a.y + v0.y·t − 4.9t² = y  →  t = (v0.y + √(v0.y² + 19.6h)) / 9.8
        let t = (v0.y + (v0.y * v0.y + 19.6 * h).squareRoot()) / 9.8
        return (t, SIMD3<Float>(a.x + v0.x * t, y, a.z + v0.z * t))
    }

    /// 붓는 줄기 (0.12.8 다시 만듦): 입구에서 기운 쪽으로 나가 포물선으로 떨어짐(v0).
    /// 물 = 떨어질수록 빨라져 가늘어지는 물줄기(마디 12개, 출렁임) + 떨어지는 자리의 물결 고리·튀는 물방울,
    /// 사료 = 하나씩 굴러 떨어지며 퍼지는 알갱이, 모래 = 더 잘고 많은 알갱이.
    /// 0.12.7 까지는 입구에서 그릇까지 곧은 원통 하나(그냥 줄처럼 보였음)·같은 자리로 떨어지는 알갱이 9개였음.
    /// to = 떨어지는 자리(높이만 씀 — 가로 자리는 포물선으로 정함). from 이 nil 이면 숨김
    func showStream(_ from: SIMD3<Float>?, _ to: SIMD3<Float>?, water: Bool, litter: Bool = false, v0: SIMD3<Float> = .zero, dt: Float = 1.0 / 90) {
        guard let a = from, let b = to else {
            streamE?.isEnabled = false
            for d in drops where d.isEnabled { d.isEnabled = false }
            for d in streamSegs where d.isEnabled { d.isEnabled = false }
            for d in splash where d.isEnabled { d.isEnabled = false }
            return
        }
        let (T, land) = Prop.arc(a, v0, toY: b.y)
        func at(_ t: Float) -> SIMD3<Float> { a + v0 * t + SIMD3<Float>(0, -4.9 * t * t, 0) }
        dropPh += dt
        if water {
            if streamSegs.isEmpty {
                var m = PhysicallyBasedMaterial()
                m.baseColor = .init(tint: UIColor(red: 0.80, green: 0.89, blue: 0.97, alpha: 1))
                m.roughness = .init(floatLiteral: 0.02)
                m.clearcoat = .init(scale: 1)
                m.clearcoatRoughness = .init(scale: 0.01)
                m.blending = .transparent(opacity: .init(floatLiteral: 0.55))
                m.faceCulling = .none
                let cyl = MeshResource.generateCylinder(height: 1, radius: 1)
                for _ in 0..<12 { let e = ModelEntity(mesh: cyl, materials: [m]); entity.addChild(e); streamSegs.append(e) }
                let ring = ModelEntity(mesh: Geo.lathe(Prop.ringProfile(R: 1, r: 0.12), seg: 28) ?? cyl, materials: [m])
                entity.addChild(ring); splash.append(ring)
                for _ in 0..<6 { let e = ModelEntity(mesh: .generateSphere(radius: 1), materials: [m]); entity.addChild(e); splash.append(e) }
            }
            streamE?.isEnabled = false
            let n = streamSegs.count
            let v0l = max(0.15, simd_length(v0))
            for (i, e) in streamSegs.enumerated() {
                let t0 = T * Float(i) / Float(n), t1 = T * Float(i + 1) / Float(n)
                let p0 = at(t0), p1 = at(t1)
                let d = p1 - p0, l = max(0.0005, simd_length(d))
                let tm = (t0 + t1) / 2
                let vm = simd_length(v0 + SIMD3<Float>(0, -9.8 * tm, 0))
                // 떨어질수록 빨라져 가늘어짐 (흐르는 양이 같으니 단면 ∝ 1/빠르기) + 출렁임
                let r: Float = 0.0055 * (v0l / max(v0l, vm)).squareRoot() * (1 + 0.14 * sin(dropPh * 31 + Float(i) * 1.7))
                e.isEnabled = true
                e.setPosition((p0 + p1) / 2, relativeTo: nil)
                e.setOrientation(simd_quatf(from: SIMD3<Float>(0, 1, 0), to: d / l), relativeTo: nil)
                e.setScale(SIMD3<Float>(r, l * 1.08, r), relativeTo: nil)
            }
            // 물결 고리: 떨어지는 자리에서 퍼짐
            let ph = (dropPh * 2.2).truncatingRemainder(dividingBy: 1)
            splash[0].isEnabled = true
            splash[0].setPosition(land + SIMD3<Float>(0, 0.0015, 0), relativeTo: nil)
            splash[0].setOrientation(simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), relativeTo: nil)
            let rr: Float = 0.008 + 0.028 * ph
            splash[0].setScale(SIMD3<Float>(rr, 0.25 * rr, rr), relativeTo: nil)
            // 튀는 물방울: 떨어지는 자리 둘레로 작게 튀어 올랐다 떨어짐
            for k in 1..<splash.count {
                let q = (dropPh * 3.1 + Float(k) * 0.37).truncatingRemainder(dividingBy: 1)
                let ang = Float(k) * 2.1 + floor(dropPh * 3.1 + Float(k) * 0.37) * 1.3
                let off = SIMD3<Float>(cos(ang), 0, sin(ang)) * (0.006 + 0.020 * q) + SIMD3<Float>(0, 0.022 * sin(.pi * q), 0)
                splash[k].isEnabled = true
                splash[k].setPosition(land + off, relativeTo: nil)
                splash[k].setScale(SIMD3<Float>(repeating: 0.0022 * (1 - 0.5 * q)), relativeTo: nil)
            }
        } else {
            let count = litter ? 30 : 24
            if drops.count != count {
                for d in drops { d.removeFromParent() }
                drops = []
                let m = litter ? Geo.mat(SIMD3<Float>(0.84, 0.81, 0.75), rough: 0.95) : Geo.mat(SIMD3<Float>(0.47, 0.29, 0.15), rough: 0.85)
                for _ in 0..<count {
                    let e = ModelEntity(mesh: .generateSphere(radius: 1), materials: [m])
                    entity.addChild(e)
                    drops.append(e)
                }
            }
            let cyc = T + 0.06                                       // 한 알이 입구에서 바닥까지
            for (i, d) in drops.enumerated() {
                let fi = Float(i)
                let q = (dropPh / max(0.08, cyc) + fi / Float(count) + 0.13 * sin(fi * 7.3)).truncatingRemainder(dividingBy: 1)
                let t = q * cyc
                d.isEnabled = t <= T + 0.0001
                // 떨어질수록 조금씩 퍼짐 (알갱이마다 다른 쪽으로)
                let spread = (litter ? 0.022 : 0.014) * (t / max(0.05, T))
                let j = SIMD3<Float>(sin(fi * 2.3), 0, cos(fi * 1.7)) * spread
                d.setPosition(at(min(t, T)) + j, relativeTo: nil)
                let sz: Float = litter ? 0.0016 + 0.0010 * abs(sin(fi * 3.1)) : 0.0042 + 0.0008 * abs(sin(fi * 1.9))
                d.setScale(litter ? SIMD3<Float>(repeating: sz) : SIMD3<Float>(sz, sz * 0.72, sz * 1.05), relativeTo: nil)
                d.setOrientation(simd_quatf(angle: dropPh * (4 + fi), axis: simd_normalize(SIMD3<Float>(sin(fi), 1, cos(fi)))), relativeTo: nil)
            }
        }
    }

    /// 그릇 속 내용물 윗면 높이 (그릇 밑면 기준)
    var contentY: Float { item == "fountain" ? 0.024 + 0.031 * min(1, fill) : 0.008 + 0.034 * min(1, fill) }
    /// 흐르는 물그릇 비탈 그릇의 물 면 반지름 (0.13.97 — 바닥 4.5cm, 위 10.4cm)
    static func fountainR(_ y: Float) -> Float { 0.045 + max(0, y - 0.022) * (0.059 / 0.036) }
    private var ripples: [ModelEntity] = [], flowDome: ModelEntity?
    /// 흐르는 물그릇 꼭지에서 넘쳐 흐르는 물 (0.13.84)
    private var flowE: ModelEntity?
    /// 흐르는 물: 꼭지 물이 살짝 부풀었다 가라앉고, 물 면이 미세하게 일렁임 (물이 없으면 멈춤)
    /// 0.13.97: 꼭지 위 물방울 머리가 퐁퐁 솟고(크게), 넘친 물이 물 면에 고리로 퍼짐. 물이 적으면(30% 아래) 펌프가 공기를 먹어 꿀럭꿀럭 끊기고
    /// 약해짐, 없으면 멈춤. 전엔 꼭지 물이 4~6% 부푸는 것뿐이라 흐르는지 거의 안 보였음
    func animateFlow(_ t: Double) {
        guard let f = flowE else { return }
        let on = fill > 0.05
        f.isEnabled = on
        flowDome?.isEnabled = on
        for r in ripples { r.isEnabled = on }
        guard on else { return }
        let weak = fill < 0.3
        // 약할 땐 1.3초 중 0.5초는 거의 멎음
        let gate: Float = weak ? (fmod(t, 1.3) < 0.5 ? 0.25 : 1) : 1
        let k = Float(sin(t * 7.3) * 0.5 + sin(t * 11.1) * 0.3 + sin(t * 17.9) * 0.2)
        f.scale = SIMD3<Float>(1 + 0.05 * k, 1 + 0.08 * k, 1 + 0.05 * k)
        if let d = flowDome {
            let h = (0.75 + 0.25 * k) * gate * (weak ? 0.6 : 1)
            d.scale = SIMD3<Float>(1 + 0.12 * k, max(0.15, h * 1.25), 1 + 0.12 * k)
            d.position = SIMD3<Float>(0, 0.086 + 0.004 * h, 0)
        }
        let y = contentY, rEdge = Prop.fountainR(y) - 0.002
        for (i, r) in ripples.enumerated() {
            let ph = Float(fmod(t * (weak ? 0.45 : 0.8) + Double(i) * 0.5, 1))
            let rad = 0.03 + (rEdge - 0.03) * ph
            r.position = SIMD3<Float>(0, y + 0.0008, 0)
            r.scale = SIMD3<Float>(rad, 1, rad) * (gate < 1 && ph < 0.3 ? 0.001 : 1)
        }
    }
    /// 블랭키씨 인형: 어나더 스페이스의 블랭키씨 모델을 20cm 봉제 인형으로 (Model/blanky_toy.bin — tools/blanky_toy.py)
    private func buildBlanky() {
        let H: Float = 0.20
        let holder = Entity()
        holder.position = SIMD3<Float>(0, -H / 2, 0)
        entity.addChild(holder)
        guard let url = Bundle.main.url(forResource: "blanky_toy", withExtension: "bin", subdirectory: "Model"),
              let d = try? Foundation.Data(contentsOf: url), d.count > 12 else {
            let e = ModelEntity(mesh: .generateBox(width: 0.06, height: H, depth: 0.04, cornerRadius: 0.02), materials: [Geo.mat(SIMD3<Float>(0.10, 0.09, 0.09), rough: 1)])
            entity.addChild(e)
            return
        }
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], idx: [UInt32] = [], parts: [Float] = []
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            func u(_ o: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))) }
            func f(_ o: Int) -> Float { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))) }
            let nv = u(4), nt = u(8)
            guard raw.count >= 12 + nv * 24 + nt * 12 + 96 else { return }
            for v in 0..<nv {
                let o = 12 + v * 24
                pos.append(SIMD3<Float>(f(o), f(o + 4), f(o + 8)) * H)
                nrm.append(SIMD3<Float>(f(o + 12), f(o + 16), f(o + 20)))
            }
            let o = 12 + nv * 24
            for i in 0..<(nt * 3) { idx.append(UInt32(u(o + i * 4))) }
            let q = o + nt * 12
            for i in 0..<24 { parts.append(f(q + i * 4)) }
        }
        guard !idx.isEmpty, parts.count == 24 else { return }
        meshPts = pos.map { $0 + holder.position }
        var md = MeshDescriptor(name: "blankyToy")
        md.positions = MeshBuffers.Positions(pos)
        md.normals = MeshBuffers.Normals(nrm)
        md.primitives = .triangles(idx)
        // 봉제 인형: 매트한 딥 다크 차콜 천
        var body = PhysicallyBasedMaterial()
        body.baseColor = .init(tint: UIColor(red: 0.086, green: 0.078, blue: 0.075, alpha: 1))
        body.roughness = .init(floatLiteral: 1)
        body.faceCulling = .none
        if let mesh = try? MeshResource.generate(from: [md]) { holder.addChild(ModelEntity(mesh: mesh, materials: [body])) }
        func box(_ i: Int) -> (c: SIMD3<Float>, h: SIMD3<Float>) {
            (SIMD3<Float>(parts[i * 6], parts[i * 6 + 1], parts[i * 6 + 2]) * H, SIMD3<Float>(parts[i * 6 + 3], parts[i * 6 + 4], parts[i * 6 + 5]) * H)
        }
        let dark = Geo.mat(SIMD3<Float>(0.012, 0.012, 0.012), rough: 0.4)
        for i in 0..<3 {
            let b = box(i)
            let e = ModelEntity(mesh: .generateSphere(radius: 1), materials: [dark])
            e.position = b.c
            e.scale = simd_max(b.h, SIMD3<Float>(repeating: 0.0006))
            holder.addChild(e)
        }
        // 배 구멍 속 빛 하나: 블랭키씨 기준(어나더 스페이스·비전 드럼)과 같이 7색 중 무작위 — 꺼낼 때마다·앱을 열 때마다 새로 고름
        // 숨 쉬듯 2.2초에 커졌다 작아짐 + 빛무리(반투명, 깊이 안 씀)
        let ob = box(3)
        let cols: [SIMD3<Float>] = [[0.2, 0.78, 0.86], [0.84, 0.58, 0.16], [1.0, 0.36, 0.72], [0.62, 1.0, 0.38], [1.0, 0.88, 0.35], [0.45, 0.6, 1.0], [0.75, 0.5, 1.0]]
        let c = cols.randomElement(using: &Rng.g) ?? cols[0]
        let col = UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        let r = max(0.002, ob.h.x * 0.8)
        let sph = MeshResource.generateSphere(radius: 1)
        let core = ModelEntity(mesh: sph, materials: [UnlitMaterial(color: col)])
        core.position = ob.c
        core.scale = SIMD3<Float>(repeating: r)
        holder.addChild(core)
        var hm = UnlitMaterial(color: col)
        hm.blending = .transparent(opacity: .init(scale: 0.3))
        hm.writesDepth = false
        let halo = ModelEntity(mesh: sph, materials: [hm])
        halo.position = ob.c
        halo.scale = SIMD3<Float>(repeating: r * 1.5)
        holder.addChild(halo)
        glow = (core, halo, ob.c, r)
    }

    private var glow: (core: Entity, halo: Entity, c: SIMD3<Float>, r: Float)?

    /// 공간에 놓인 뒤 한 번: 빛 숨쉬기를 RealityKit 되풀이 움직임으로 맡김
    func started() {
        guard let g = glow else { return }
        let id = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        func loop(_ e: Entity, _ a: Float, _ b: Float) {
            let anim = FromToByAnimation<Transform>(from: Transform(scale: SIMD3<Float>(repeating: a), rotation: id, translation: g.c),
                                                    to: Transform(scale: SIMD3<Float>(repeating: b), rotation: id, translation: g.c),
                                                    duration: 2.2, timing: .easeInOut, bindTarget: .transform, repeatMode: .autoReverse)
            if let r = try? AnimationResource.generate(with: anim) { e.playAnimation(r) }
        }
        loop(g.core, g.r * 0.9, g.r * 1.06)
        loop(g.halo, g.r * 1.15, g.r * 2.0)
    }

    /// 그릇에 담긴 양·패드 얼룩·닦이는 오줌
    private func showFill() {
        guard let c = content else { return }
        switch item {
        case "pad", "padsheet":
            // 새 패드는 깨끗하게 (0.10.0: 꺼낸 패드에 쓰던 패드의 얼룩이 그대로 보였음). 쓴 횟수 = fill·3
            _ = c
            let n = padUsed
            for (k, e) in padStains.enumerated() { e.isEnabled = n > k }
            for (k, e) in padDots.enumerated() { e.model?.materials = [Prop.padDotMat(k < n)] }
        case "litterbox":
            // 깨끗할수록 밝은 모래, 쓸수록 짙어지고 덩어리가 보임 (남은 번 = fill·8)
            let used = 1 - min(1, max(0, fill))
            let fresh = SIMD3<Float>(0.86, 0.80, 0.68), dirty = SIMD3<Float>(0.70, 0.62, 0.50)
            c.model?.materials = [Geo.fabric("plush", fresh + (dirty - fresh) * used)]
            let usedN = Int((used * Float(PlaySession.litterPer)).rounded())
            for (k, e) in padStains.enumerated() { e.isEnabled = usedN > k }
            for (k, e) in canDots.enumerated() { e.model?.materials = [Prop.litterDotMat(k < usedN)] }
        case "fountain":
            // 물 = 그릇 바닥부터 물 높이까지 찬 덩어리 (물그릇과 같은 방식): 줄면 면이 내려가며 좁아지고 옅어짐, 벽에 닿은 자리에 물 선
            c.isEnabled = fill > 0.02
            waterLine?.isEnabled = c.isEnabled
            guard c.isEnabled else { waterBuilt = -1; return }
            guard waterBuilt < 0 || abs(fill - waterBuilt) > 0.012 else { return }
            waterBuilt = fill
            let f = min(1, fill)
            let y = contentY, r = Prop.fountainR(y) - 0.0008
            c.position = .zero
            c.scale = SIMD3<Float>(repeating: 1)
            if let m = Geo.lathe([(0, 0.0225), (0.044, 0.0225), (r, y), (0, y)], seg: 48) { c.model?.mesh = m }
            c.model?.materials = [Prop.waterMat(0.35 + 0.65 * f, line: false)]
            if let l = waterLine {
                if let m = Geo.lathe([(r - 0.0004, y - 0.0022), (r + 0.0002, y + 0.0004)], seg: 48) { l.model?.mesh = m }
                l.model?.materials = [Prop.waterMat(0.35 + 0.65 * f, line: true)]
            }
        case "pee":
            c.isEnabled = fill > 0.02
            c.scale = SIMD3<Float>(0.35 + 0.65 * fill, 1, 0.35 + 0.65 * fill)
        case "bowl_water":
            // 물 = 그릇 바닥부터 물 높이까지 찬 덩어리: 많을수록 진하고 푸르게, 벽에 닿은 물 높이에 진한 물 선
            // (0.10.1 까지: 비치는 얇은 물 면 하나(불투명도 0.42)라 흰 그릇에서 반쯤인지 가득인지 구분이 어려웠음)
            c.isEnabled = fill > 0.02
            guard c.isEnabled else { waterBuilt = -1; return }
            guard waterBuilt < 0 || abs(fill - waterBuilt) > 0.012 else { return }
            waterBuilt = fill
            let f = min(1, fill)
            let y = contentY, r = Prop.bowlR(y) - 0.0008
            let y0: Float = 0.0065, r0: Float = 0.0595
            c.position = .zero
            c.scale = SIMD3<Float>(repeating: 1)
            if let m = Geo.lathe([(0, y0), (r0, y0), (r, y), (0, y)], seg: 40) { c.model?.mesh = m }
            c.model?.materials = [Prop.waterMat(f, line: false)]
            if let l = waterLine {
                if let m = Geo.lathe([(r - 0.0004, y - 0.0022), (r + 0.0002, y + 0.0004)], seg: 48) { l.model?.mesh = m }
                l.model?.materials = [Prop.waterMat(f, line: true)]
            }
        case "bowl_food":
            // 사료: 가득일수록 더미가 높고 넓음. 아주 적으면 바닥에 몇 알만
            // 0.10.15: 더미를 그릇 안쪽 벽(아래로 갈수록 좁아짐)을 따라 만듦 — 전엔 맨 위 넓이(7.4cm)의 원기둥을 바닥까지 늘려
            // 그릇 아래쪽(안쪽 6cm)에서 벽 밖으로 삐져나와, 그릇 바깥 아래가 사료 색으로 보였음
            let y = contentY
            let r = Prop.bowlR(y) - 0.003
            c.isEnabled = fill > 0.12
            if c.isEnabled && (foodBuilt < 0 || abs(fill - foodBuilt) > 0.012) {
                foodBuilt = fill
                let y0: Float = 0.0075
                let prof: [(Float, Float)] = [(0, y0), (Prop.bowlR(y0) - 0.0025, y0), (Prop.bowlR(y - 0.002) - 0.0025, y - 0.002),
                                              (r * 0.97, y - 0.0005), (r * 0.7, y + 0.002), (0, y + 0.003)]
                if let m = Geo.lathe(prof, seg: 40) { c.model?.mesh = m }
            }
            c.position = .zero
            c.scale = SIMD3<Float>(repeating: 1)
            for (k, e) in kib.enumerated() {
                if k == 2 {
                    e.isEnabled = fill > 0.005 && fill <= 0.12
                    e.position = SIMD3<Float>(0, 0.009, 0)
                    e.scale = SIMD3<Float>(repeating: 1)
                } else {
                    e.isEnabled = fill > 0.12
                    e.position = SIMD3<Float>(0, y - 0.003, 0)
                    let k2 = r / 0.074
                    e.scale = SIMD3<Float>(k2, 1, k2)
                }
            }
        default: break
        }
    }

    var pos: SIMD3<Float> { entity.position(relativeTo: nil) }

    /// 0.14.36 입에 물었을 때 위아래 이 사이에 드는 두께 (m) — 턱을 이만큼 벌림 (형선님 12/21 7번: 물건 크기만큼 입을 벌려 묾).
    /// 물 때 물건은 긴 쪽을 고개 좌우로 무니(biteTurn) 세로 두께, 인형처럼 그물이 있는 것은 실제 모양에서 잼(hold), 원반은 가장자리 테 두께
    /// 0.14.52: 물건 이름(item)으로 — 전엔 갈래(base)로 봐, 삑삑이 공(지름 6cm)을 삑삑이 뼈다귀 자루(1.8cm)로 알고 거의 다문 입에 공이 파묻혔고
    /// 작은 고무공은 테니스공 굵기로 벌렸음 (앱 시뮬레이션 testHoldAllToys 가 찾음). 자루가 매듭·마디보다 가는 것만 적고 나머지는 실제 크기
    var biteThick: Float {
        switch item {
        case "rope": return 0.022
        case "squeak", "chewbone", "antler": return 0.018
        default: return max(0.008, 2 * half.y)
        }
    }


    /// 0.14.51 물었을 때의 자리를 정하는 값 (FamCore Hold) — 그물이 있는 것(인형)은 실제 점에서, 나머지는 크기·자루 굵기에서
    private(set) lazy var hold: Hold.Item = {
        if !meshPts.isEmpty { return Hold.Item(points: meshPts) }
        let h = half
        return Hold.Item(half: h, center: halfV == h ? centerV : .zero, thick: biteThick, off: biteOff)
    }()
    private var meshPts: [SIMD3<Float>] = []

    /// 시뮬레이션 검사 (testItemSizes): 코드가 쓰는 반 크기 · 화면에 그리는 그물 삼각형의 점들(물건 좌표, 4mm 마다)
    var simHalf: SIMD3<Float> { half }
    func simSurface() -> [SIMD3<Float>] {
        var out: [SIMD3<Float>] = []
        func walk(_ e: Entity) {
            if e.isEnabled, let m = (e as? ModelEntity)?.model?.mesh.contents {
                let t = e.transformMatrix(relativeTo: entity)
                for inst in m.instances {
                    guard let md = m.models[inst.model] else { continue }
                    let tt: simd_float4x4 = t * inst.transform
                    for part in md.parts {
                        let ps: [SIMD3<Float>] = part.positions.elements.map { q in let w = tt * SIMD4<Float>(q.x, q.y, q.z, 1); return SIMD3<Float>(w.x, w.y, w.z) }
                        guard let ix = part.triangleIndices?.elements else { out += ps; continue }
                        var k = 0
                        while k + 2 < ix.count {
                            let a = ps[Int(ix[k])], b = ps[Int(ix[k + 1])], c = ps[Int(ix[k + 2])]
                            let far: Float = max(simd_distance(a, b), simd_distance(b, c), simd_distance(c, a))
                            let n = min(40, max(1, Int(far / 0.004)))
                            for i in 0...n { for j in 0...(n - i) {
                                let u = Float(i) / Float(n), v = Float(j) / Float(n)
                                let ab: SIMD3<Float> = (b - a) * u, ac: SIMD3<Float> = (c - a) * v
                                out.append(a + ab + ac)
                            } }
                            k += 3
                        }
                    }
                }
            }
            for c in e.children { walk(c) }
        }
        walk(entity)
        return out
    }

    /// 물건의 대략적인 상자 (절반 크기). 바닥에 놓는 것은 밑면이 원점
    private var half: SIMD3<Float> {
        switch item {
        case "bowl_food", "bowl_water": return SIMD3<Float>(0.078, 0.022, 0.078)
        case "blanket": return SIMD3<Float>(0.27, 0.008, 0.22)
        case "cushion": return SIMD3<Float>(0.27, 0.015, 0.22)
        case "bed": return SIMD3<Float>(0.275, 0.05, 0.275)
        case "pad", "padsheet": return SIMD3<Float>(0.23, 0.003, 0.17)
        case "litterbox": return SIMD3<Float>(0.23, 0.055, 0.18)
        case "scratcher": return SIMD3<Float>(0.11, 0.025, 0.225)
        case "steps": return SIMD3<Float>(0.18, 0.14, 0.25)
        case "fountain": return SIMD3<Float>(0.12, 0.045, 0.12)
        case "toybox": return SIMD3<Float>(0.20, Specs.toyboxWall / 2, 0.15)
        case "catnip": return SIMD3<Float>(0.08, 0.018, 0.055)
        case "tunnel": return SIMD3<Float>(0.16, 0.16, 0.5)
        case "hammock": return SIMD3<Float>(0.25, 0.23, 0.2)
        case "treatball": return SIMD3<Float>(0.045, 0.045, 0.045)
        case "snuffle": return SIMD3<Float>(0.23, 0.015, 0.17)
        case "house": return SIMD3<Float>(0.31, 0.26, 0.28)
        case "cattower": return SIMD3<Float>(0.25, 0.735, 0.25)
        case "catwheel": return SIMD3<Float>(0.20, 0.46, 0.44)
        case "ball": return SIMD3<Float>(0.027, 0.027, 0.027)
        case "rope": return SIMD3<Float>(0.105, 0.02, 0.02)
        case "squeak", "chewbone": return SIMD3<Float>(0.06, 0.013, 0.022)
        case "blanky": return SIMD3<Float>(0.030, 0.10, 0.016)          // 0.14.52 그물에서 잰 값 (전엔 어림 3.5·10·2.5cm)
        case "bottle": return SIMD3<Float>(0.02, 0.057, 0.02)
        case "brush": return SIMD3<Float>(0.023, 0.014, 0.085)
        case "shampoo": return SIMD3<Float>(0.024, 0.06, 0.024)
        case "poop": return SIMD3<Float>(0.012, 0.009, 0.03)
        case "pee": return SIMD3<Float>(0.07, 0.002, 0.07)
        default: return halfV ?? SIMD3<Float>(0.03, 0.008, 0.01)
        }
    }

    /// 세계의 한 점에서 물건 겉까지 거리 (집을 때 — 둘레 원이 아니라 실제 모양 기준)
    /// 입으로 물 자리 (0.12.7, 세계): 손에 든 장난감의 '손에서 먼 쪽 끝' — 긴 막대(로프·뼈다귀·인형)는 긴 쪽 축의 두 끝 중,
    /// 고리(링 터그)는 테 둘레 여덟 곳 중 손에서 멀고 입에서 가까운 곳. 0.12.6 까지는 물건 한가운데(손이 쥔 곳 근처)를 기준으로
    /// 몸을 세워, 입이 물건에서 15cm 가까이 떨어진 채 '문 모습'만 했음
    func bitePoint(hand: SIMD3<Float>?, mouth m: SIMD3<Float>) -> SIMD3<Float> {
        let h = half
        let c: SIMD3<Float> = halfV != nil ? centerV : .zero
        var cand: [SIMD3<Float>] = []
        let ring = abs(h.x - h.z) < 0.2 * max(h.x, h.z) && h.y < 0.5 * max(h.x, h.z)
        if ring {
            for k in 0..<8 { let a = Float(k) / 8 * 2 * .pi; cand.append(c + SIMD3<Float>(cos(a) * h.x * 0.85, 0, sin(a) * h.z * 0.85)) }
        } else {
            var ax = SIMD3<Float>(1, 0, 0), len = h.x
            if h.y > len { ax = SIMD3<Float>(0, 1, 0); len = h.y }
            if h.z > len { ax = SIMD3<Float>(0, 0, 1); len = h.z }
            cand = [c + ax * len * 0.8, c - ax * len * 0.8]
        }
        var best = pos, bs = -Float.infinity
        for l in cand {
            let w = entity.convert(position: l, to: nil)
            let sc = (hand.map { simd_distance(w, $0) } ?? 0) - 0.6 * simd_distance(w, m)
            if sc > bs { bs = sc; best = w }
        }
        return best
    }

    /// 0.14.33 물건 실제 모양(상자) 겉까지 거리 — 점은 frame 좌표(팸 자리·장난감 자리와 같은 좌표, 보통 방 뿌리). grabDist 와 같은 상자를
    /// 쓰되 세계 원점이 아니라 frame 에서 바꿈 (시뮬레이션 창처럼 뿌리가 원점에 있지 않아도 맞음). 장난감 밀기(Dog.kickToys)가 씀
    func shapeDist(_ p: SIMD3<Float>, frame: Entity?) -> Float {
        var l = entity.convert(position: p, from: frame)
        let h = half
        if kind == .fixed || kind == .mess { l.y -= h.y }
        else if halfV != nil { l -= centerV }
        let d: SIMD3<Float> = simd_max(simd_abs(l) - h, SIMD3<Float>(repeating: 0))
        return simd_length(d)
    }

    func grabDist(_ w: SIMD3<Float>) -> Float {
        var l = entity.convert(position: w, from: nil)
        let h = half
        if kind == .fixed || kind == .mess { l.y -= h.y }
        else if halfV != nil { l -= centerV }
        let d: SIMD3<Float> = simd_max(simd_abs(l) - h, SIMD3<Float>(repeating: 0))
        return simd_length(d)
    }

    /// 이 물건 위에 올라선 자리의 높이 (물건 밑면에서). 올라서는 물건(담요·방석·패드)이 아니거나 밖이면 nil
    /// 올라설 수 있는 면의 크기 (물건 기준 가로·세로 반, m) — top(at:) 과 같은 크기 (0.13.39 털 눌림 범위)
    var footHalf: SIMD2<Float>? {
        switch item {
        case "blanket", "cushion": return SIMD2<Float>(0.27, 0.22)
        case "pad": return SIMD2<Float>(0.23, 0.17)
        case "litterbox": return SIMD2<Float>(0.21, 0.16)
        case "scratcher": return SIMD2<Float>(0.11, 0.225)
        case "snuffle": return SIMD2<Float>(0.23, 0.17)
        case "house": return SIMD2<Float>(0.27, 0.24)
        case "bed": return SIMD2<Float>(0.28, 0.28)
        default: return nil
        }
    }

    func top(at w: SIMD3<Float>) -> Float? {
        let l = entity.convert(position: w, from: nil)
        switch item {
        case "blanket": return abs(l.x) < 0.27 && abs(l.z) < 0.22 ? 0.012 : nil       // 살짝 눌림
        case "cushion": return abs(l.x) < 0.27 && abs(l.z) < 0.22 ? 0.024 : nil       // 3cm 매트가 살짝 눌림
        case "pad": return abs(l.x) < 0.23 && abs(l.z) < 0.17 ? 0.005 : nil
        case "litterbox": return abs(l.x) < 0.21 && abs(l.z) < 0.16 ? 0.04 : nil          // 모래 위 (고양이가 들어가 섬)
        case "scratcher": return abs(l.x) < 0.11 && abs(l.z) < 0.225 ? 0.05 : nil
        case "snuffle": return abs(l.x) < 0.23 && abs(l.z) < 0.17 ? 0.022 : nil             // 술 위 (0.13.83)
        case "house": return abs(l.x) < 0.27 && abs(l.z) < 0.25 ? 0.035 : nil              // 안쪽 방석 (0.13.83)
        case "cattower": return abs(l.x) < 0.25 && abs(l.z) < 0.25 ? 0.03 : nil            // 받침만 — 발판은 오를 면(propPerches)으로
        case "catwheel":                                                                    // 0.13.93: 바퀴 안쪽 바닥 · 받침
            if abs(l.x) < Specs.wheelHalfW && abs(l.z) < 0.16 { return Specs.wheelTrackY }
            return abs(l.x) < 0.20 && abs(l.z) < Specs.wheelR + 0.05 ? 0.05 : nil
        case "steps":                                                                       // 0.13.83: 앞(+z) 아랫칸 14cm · 뒤 윗칸 28cm
            guard abs(l.x) < 0.18 && abs(l.z) < 0.25 else { return nil }
            return l.z >= 0 ? 0.14 : 0.28
        case "bed":
            // 실제 모양대로: 가운데 방석 5.4cm, 둘레 도넛 쿠션은 가장 높은 곳 10cm (0.9 는 둘레를 7.5cm 로 봐 강아지 몸이 쿠션에 반쯤 묻혀 지나갔음)
            let r = (l.x * l.x + l.z * l.z).squareRoot()
            if r < 0.17 { return 0.052 }
            if r < 0.272 { let d = (r - 0.22) / 0.052; return max(0.052, 0.052 + 0.048 * max(0, 1 - d * d).squareRoot()) - 0.006 }
            return r < 0.28 ? 0.012 : nil
        default: return nil
        }
    }

    // MARK: 낚싯대 깃털 (0.12.0)
    /// 깃털 자리·빠르기 (세계) — 막대 끝에 28cm 줄로 매달려 무게로 처지고 흔들림
    private(set) var tip = SIMD3<Float>(0, 0, 0)
    private(set) var tipV = SIMD3<Float>(0, 0, 0)
    private var tipE: Entity?, strE: ModelEntity?, tipStarted = false

    func swingWand(_ dt: Float, floor: Float) {
        guard item == "wand", let parent = entity.parent else { return }
        let end = entity.convert(position: SIMD3<Float>(0, 0, -0.41), to: nil)
        if tipE == nil {
            let t = Entity()
            let fm = Geo.mat(SIMD3<Float>(0.95, 0.45, 0.60), rough: 0.9), fm2 = Geo.mat(SIMD3<Float>(0.40, 0.75, 0.95), rough: 0.9)
            for k in 0..<5 {
                let e = ModelEntity(mesh: .generateSphere(radius: 1), materials: [k % 2 == 0 ? fm : fm2])
                let a = Float(k) / 5 * 2 * .pi
                e.position = SIMD3<Float>(cos(a) * 0.008, -0.02, sin(a) * 0.008)
                e.scale = SIMD3<Float>(0.006, 0.03, 0.004)
                e.orientation = simd_quatf(angle: 0.35, axis: SIMD3<Float>(cos(a + .pi / 2), 0, sin(a + .pi / 2)))
                t.addChild(e)
            }
            parent.addChild(t)
            tipE = t
            let line = ModelEntity(mesh: .generateBox(width: 0.0015, height: 1, depth: 0.0015), materials: [Geo.mat(SIMD3<Float>(0.95, 0.95, 0.95), rough: 0.6)])
            parent.addChild(line)
            strE = line
        }
        // 줄·깃털은 막대와 따로(같은 부모에) 달려 있어, 막대가 숨겨질 때 함께 숨김 (0.13.21: 산책 테마에서 줄·깃털만 보였음)
        if tipE?.isEnabled != entity.isEnabled { tipE?.isEnabled = entity.isEnabled; strE?.isEnabled = entity.isEnabled }
        if !tipStarted { tipStarted = true; tip = end - SIMD3<Float>(0, 0.28, 0); tipV = .zero }
        let L: Float = 0.28
        let h = max(0.001, min(0.05, dt))
        tipV.y -= 9.8 * h
        tipV *= max(0, 1 - 1.4 * h)
        tip += tipV * h
        let d = tip - end
        let len = simd_length(d)
        if len > L {
            let n = d / len
            tip = end + n * L
            let vn = simd_dot(tipV, n)
            if vn > 0 { tipV -= n * vn }
        }
        if tip.y < floor + 0.012 { tip.y = floor + 0.012; tipV.y = max(0, tipV.y); tipV.x *= 0.85; tipV.z *= 0.85 }
        tipE?.setPosition(tip, relativeTo: nil)
        if let s = strE {
            let a = end, b = tip + SIMD3<Float>(0, 0.005, 0)
            let v = b - a
            let l = max(0.001, simd_length(v))
            s.setPosition((a + b) / 2, relativeTo: nil)
            s.scale = SIMD3<Float>(1, l, 1)
            s.setOrientation(simd_quatf(from: SIMD3<Float>(0, 1, 0), to: v / l), relativeTo: nil)
        }
    }

    /// 물건을 치울 때 깃털·줄도 함께
    func showExtras(_ on: Bool) { tipE?.isEnabled = on; strE?.isEnabled = on }
    func removeExtras() { tipE?.removeFromParent(); strE?.removeFromParent(); tipE = nil; strE = nil; tipStarted = false }

    func setMode(_ m: PhysicsBodyMode) {
        guard var b = entity.components[PhysicsBodyComponent.self] else { return }
        if b.mode != m { b.mode = m; entity.components.set(b) }
    }

    /// by: 움직이게 한 것 (0.14.88) — 팸 코드가 가장 많이 불러 안 적으면 팸. 앱 시각은 clock
    func setVelocity(_ v: SIMD3<Float>, spin: SIMD3<Float> = .zero, by: ToyRest.Cause = .pet, led: Bool = false) {
        if simd_length(v) >= 1e-4 || simd_length(spin) >= 1e-4 {
            rest.wake(by, t: Prop.clock, led: led)
            if fallV != nil { fallV = nil; setMode(.dynamic) }
        }
        // 0.13.58: '멈춰라'(속도 0)는 재운 장난감을 깨우지 않음 — 고정점 맞춤(followHome)이 모든 장난감에 속도 0 을 넣을 때마다
        // 깨워 물리로 되돌려, 재워 둔 장난감이 다시 슬금슬금 움직였음
        if simd_length(v) < 1e-4 && simd_length(spin) < 1e-4 {
            if resting { return }
        } else if resting { resting = false; stillT = 0; setMode(.dynamic) }
        entity.components.set(PhysicsMotionComponent(linearVelocity: v, angularVelocity: spin))
    }

    static var clock: Double = 0            // PlaySession.now (화면마다)
    var dynamicNow: Bool { entity.components[PhysicsBodyComponent.self]?.mode == .dynamic }
    var velocity: SIMD3<Float> { entity.components[PhysicsMotionComponent.self]?.linearVelocity ?? .zero }

    /// 바닥에서 구르는 공의 구름 저항 (0.14.11): 물리 엔진엔 구름 마찰이 없어(공 속도 감쇠 0.05·회전 감쇠 0.15), 팸 몸에 살짝 밀린 공도
    /// 몇 m 를 굴러가 팸이 공 20cm 앞에서 따라가기만 하다 그만뒀음(시뮬레이션 fetch). 바닥에 닿아 구르는 동안만 수평 속도를 decel(m/s²)씩 줄이고
    /// 회전도 같은 비율로 — 날아가는 동안·튀는 동안(바닥에서 뜸)은 그대로
    func rollDrag(_ dt: Float, decel: Float) {
        guard let b = entity.components[PhysicsBodyComponent.self], b.mode == .dynamic,
              var m = entity.components[PhysicsMotionComponent.self] else { return }
        let v = m.linearVelocity
        let h = SIMD2<Float>(v.x, v.z)
        let sp = simd_length(h)
        guard sp > 1e-3, abs(v.y) < 0.3 else { return }
        let k = max(0, sp - decel * dt) / sp
        m.linearVelocity = SIMD3<Float>(v.x * k, v.y, v.z * k)
        m.angularVelocity *= k
        entity.components.set(m)
    }
}

/// 간단한 그물·재질
/// 이름표 (0.11.0): 팸 목의 이름표, 팸마다 따로 쓰는 물건(그릇·잠자리·젖병)에 붙는 이름 — 글자를 그림으로 그려 판에 입힘
/// 테스트 모드 글 판 (0.13.68): 어두운 반투명 바탕에 작은 고정폭 글자
@MainActor
enum TestTag {
    // 0.13.72: 글이 바뀔 때마다(0.33초마다) 새 텍스처·새 판 그물을 만들던 것을, 크기가 고정된 그림 한 장을 그 자리에서 바꿔 그리는 방식으로
    // (가상 산책처럼 그래픽 메모리를 많이 쓰는 곳에서 자원이 쉬지 않고 새로 생겼다 버려지는 일을 없앰)
    static let W: CGFloat = 640, LH: CGFloat = 28, LINES = 9     // 0.13.78: 문 판정 두 줄
    static var H: CGFloat { CGFloat(LINES) * LH + 16 }
    static var aspect: Float { Float(H / W) }

    static func image(_ text: String) -> CGImage? {
        let lines = Array(text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).prefix(LINES))
        let fs: CGFloat = 22
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let size = CGSize(width: W, height: H)
        let used = CGFloat(lines.count) * LH + 16
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            // 글 줄 수만큼만 바탕을 칠하고 아래는 투명 (판 크기는 늘 같음)
            UIColor(white: 0, alpha: 0.55).setFill()
            UIBezierPath(roundedRect: CGRect(x: 0, y: H - used, width: W, height: used), cornerRadius: 14).fill()
            for (i, ln) in lines.enumerated() {
                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: i == 0 ? fs + 2 : fs, weight: i == 0 ? .semibold : .regular),
                                                            .foregroundColor: UIColor(white: 1, alpha: i == 0 ? 0.95 : 0.85)]
                (ln as NSString).draw(at: CGPoint(x: 14, y: H - used + 8 + CGFloat(i) * LH), withAttributes: attrs)
            }
        }
        return img.cgImage
    }

    static func make(_ text: String) -> (ModelEntity, TextureResource)? {
        guard let cg = image(text), let t = try? TextureResource(image: cg, options: .init(semantic: .color)) else { return nil }
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(t))
        m.blending = .transparent(opacity: 0.85)
        let w: Float = 0.23       // 0.13.78: 그림 폭 560 → 640 (글자 크기 그대로)
        let e = ModelEntity(mesh: .generatePlane(width: w, height: w * aspect), materials: [m])
        e.components.set(BillboardComponent())
        return (e, t)
    }

    static func update(_ t: TextureResource, _ text: String) {
        guard let cg = image(text) else { return }
        try? t.replace(withImage: cg, options: .init(semantic: .color))
    }
}

@MainActor
enum NameTag {
    private static var cache: [String: TextureResource] = [:]

    static func texture(_ text: String, bg: UIColor, fg: UIColor, w: Int = 320, h: Int = 128) -> TextureResource? {
        let key = "\(text)|\(w)x\(h)|\(bg.description)"
        if let t = cache[key] { return t }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let size = CGSize(width: w, height: h)
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            let r = CGRect(origin: .zero, size: size)
            bg.setFill()
            UIBezierPath(roundedRect: r.insetBy(dx: 2, dy: 2), cornerRadius: CGFloat(h) * 0.42).fill()
            fg.withAlphaComponent(0.35).setStroke()
            let edge = UIBezierPath(roundedRect: r.insetBy(dx: 8, dy: 8), cornerRadius: CGFloat(h) * 0.36)
            edge.lineWidth = 3
            edge.stroke()
            // 이름이 길면 글자를 줄여 판 안에 맞춤
            var fs = CGFloat(h) * 0.56
            var attrs: [NSAttributedString.Key: Any] = [:]
            var ts = CGSize.zero
            repeat {
                attrs = [.font: UIFont.systemFont(ofSize: fs, weight: .heavy), .foregroundColor: fg]
                ts = (text as NSString).size(withAttributes: attrs)
                fs -= 2
            } while ts.width > CGFloat(w) * 0.84 && fs > 12
            (text as NSString).draw(at: CGPoint(x: (CGFloat(w) - ts.width) / 2, y: (CGFloat(h) - ts.height) / 2), withAttributes: attrs)
        }
        guard let cg = img.cgImage, let t = try? TextureResource(image: cg, options: .init(semantic: .color)) else { return nil }
        cache[key] = t
        return t
    }

    /// 이름 판 (앞면이 +z, 뒷면도 보임)
    static func plate(_ text: String, width: Float, height: Float, bg: UIColor, fg: UIColor, metal: Float = 0) -> ModelEntity {
        var m = PhysicallyBasedMaterial()
        if let t = texture(text, bg: bg, fg: fg, w: 320, h: Int(320 * height / width)) { m.baseColor = .init(texture: .init(t)) }
        else { m.baseColor = .init(tint: bg) }
        m.roughness = .init(floatLiteral: metal > 0 ? 0.35 : 0.7)
        m.metallic = .init(floatLiteral: metal)
        m.faceCulling = .none
        m.blending = .transparent(opacity: .init(floatLiteral: 1))
        return ModelEntity(mesh: .generatePlane(width: width, height: height, cornerRadius: min(width, height) * 0.4), materials: [m])
    }

    /// 팸 목에 거는 이름표 (금빛 판)
    static func collar(_ name: String) -> ModelEntity {
        plate(name, width: 0.042, height: 0.022, bg: UIColor(red: 0.90, green: 0.74, blue: 0.40, alpha: 1), fg: UIColor(red: 0.32, green: 0.20, blue: 0.10, alpha: 1), metal: 0.6)
    }
}

@MainActor
enum Geo {
    static func mat(_ c: SIMD3<Float>, rough: Float, metal: Float = 0, coat: Float = 0) -> RealityKit.Material {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1))
        m.roughness = .init(floatLiteral: rough)
        m.metallic = .init(floatLiteral: metal)
        if coat > 0 {
            m.clearcoat = .init(scale: coat)
            m.clearcoatRoughness = .init(scale: 0.05)
        }
        return m
    }

    private static var texCache: [String: TextureResource] = [:]

    /// 천·표면 무늬 (그려서 만든 무늬를 색에 곱함): fleece 극세사 잔결, weave 짠 천, plush 보들한 방석, quilt 패드 누빔, tennis 테니스공, rope 꼰 줄
    static func fabric(_ kind: String, _ c: SIMD3<Float>) -> RealityKit.Material {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1))
        m.roughness = .init(floatLiteral: kind == "tennis" ? 0.95 : 1)
        if let t = pattern(kind) {
            var p = MaterialParameters.Texture(t)
            p.sampler = DogSkin.repeatSampler
            m.baseColor = .init(tint: UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1), texture: p)
        }
        return m
    }

    private static func pattern(_ kind: String) -> TextureResource? {
        if let t = texCache[kind] { return t }
        let n = 256
        var px = [UInt8](repeating: 255, count: n * n * 4)
        var seed: UInt32 = 12345
        func rnd() -> Float { seed = seed &* 1664525 &+ 1013904223; return Float(seed >> 8) / Float(1 << 24) }
        for y in 0..<n {
            for x in 0..<n {
                let u = Float(x) / Float(n), v = Float(y) / Float(n)
                var k: Float = 1
                switch kind {
                case "fleece": k = 0.90 + 0.10 * rnd() + 0.03 * sin(u * 80 + sin(v * 30) * 2)
                case "weave": k = 0.84 + 0.10 * (0.5 + 0.5 * sin(u * 2 * .pi * 48)) * (0.5 + 0.5 * sin(v * 2 * .pi * 48 + .pi / 2)) + 0.06 * rnd()
                case "plush": k = 0.92 + 0.08 * rnd()
                case "quilt":
                    // 마름모 누빔 줄 (흡수면이 눌린 선)
                    let a = abs(sin((u + v) * .pi * 9)), b = abs(sin((u - v) * .pi * 9))
                    k = (min(a, b) < 0.08 ? 0.86 : 1) - 0.03 * rnd()
                case "tennis":
                    // 펠트 + 공을 감는 흰 솔기 두 줄
                    let s1 = abs(v - 0.5 - 0.22 * sin(u * 4 * .pi))
                    k = s1 < 0.012 ? 2.0 : 0.88 + 0.12 * rnd()
                case "rope": k = 0.80 + 0.2 * (0.5 + 0.5 * sin((u * 3 + v) * 2 * .pi * 6)) + 0.05 * rnd()
                case "cardboard": k = 0.78 + 0.22 * (0.5 + 0.5 * sin(v * 2 * .pi * 40)) + 0.04 * rnd()        // 골판지 결
                default: break
                }
                let i = (y * n + x) * 4
                if kind == "tennis" && k > 1.5 {
                    px[i] = 255; px[i + 1] = 255; px[i + 2] = 255          // 솔기는 색을 곱해도 하얗게 보이도록 (연두색에 곱해 연한 연두가 됨)
                } else {
                    let g = UInt8(max(0, min(255, k * 255)))
                    px[i] = g; px[i + 1] = g; px[i + 2] = g
                }
                px[i + 3] = 255
            }
        }
        guard let prov = CGDataProvider(data: Foundation.Data(px) as CFData),
              let img = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let t = try? TextureResource.generate(from: img, options: .init(semantic: .color)) else { return nil }
        texCache[kind] = t
        return t
    }

    private static var kibCache: [Int: MeshResource] = [:]

    /// 사료 알갱이 한 겹 (둥근 납작 알갱이 여러 개를 한 그물로). k: 0·1 = 그릇을 덮는 위층 두 겹(더미 모양), 2 = 바닥에 남은 몇 알
    static func kibble(_ k: Int) -> MeshResource {
        if let m = kibCache[k] { return m }
        var seed: UInt32 = UInt32(77 + k * 31)
        func rnd() -> Float { seed = seed &* 1664525 &+ 1013904223; return Float(seed >> 8) / Float(1 << 24) }
        var items: [(c: SIMD3<Float>, r: SIMD3<Float>, q: simd_quatf)] = []
        let count = k == 2 ? 14 : 150
        let R: Float = k == 2 ? 0.05 : 0.072
        for _ in 0..<count {
            let a = rnd() * 2 * .pi, d = (rnd()).squareRoot() * R
            var y: Float = (k == 2 ? 0.002 : 0.004 * (1 - (d / R) * (d / R))) + rnd() * 0.002     // 가운데가 조금 봉긋
            if k == 1 { y -= 0.0015 }
            let c = SIMD3<Float>(cos(a) * d, y, sin(a) * d)
            let r = SIMD3<Float>(0.0042, 0.0029, 0.0042) * (0.85 + 0.3 * rnd())
            let q = simd_quatf(angle: rnd() * 1.2, axis: simd_normalize(SIMD3<Float>(rnd() - 0.5, 0.2, rnd() - 0.5)))
            items.append((c, r, q))
        }
        let m = blobs(items) ?? .generateBox(size: 0.001)
        kibCache[k] = m
        return m
    }

    /// 작은 타원 덩어리 여러 개를 한 그물로
    static func blobs(_ items: [(c: SIMD3<Float>, r: SIMD3<Float>, q: simd_quatf)], seg: Int = 7, rings: Int = 4) -> MeshResource? {
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], idx: [UInt32] = []
        for it in items {
            let base = UInt32(pos.count)
            for i in 0...rings {
                let v = Float(i) / Float(rings) * .pi
                for j in 0...seg {
                    let u = Float(j) / Float(seg) * 2 * .pi
                    let n = SIMD3<Float>(sin(v) * cos(u), cos(v), sin(v) * sin(u))
                    pos.append(it.q.act(n * it.r) + it.c)
                    nrm.append(simd_normalize(it.q.act(n / it.r)))
                }
            }
            for i in 0..<rings {
                for j in 0..<seg {
                    let a = base + UInt32(i * (seg + 1) + j), b = a + UInt32(seg + 1)
                    idx.append(contentsOf: [a, a + 1, b, a + 1, b + 1, b])
                }
            }
        }
        var d = MeshDescriptor(name: "blobs")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }

    /// 닫힌 단면을 z 로 늘인 얇은 껍데기 (양면, 0.13.86 터널)
    static func extrude(_ prof: [SIMD2<Float>], z0: Float, z1: Float) -> MeshResource? {
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        let n = prof.count
        var cx: Float = 0, cyy: Float = 0
        for p in prof { cx += p.x; cyy += p.y }
        let ctr = SIMD2<Float>(cx / Float(n), cyy / Float(n))
        var acc: Float = 0
        for side in 0..<2 {
            let base = UInt32(pos.count)
            acc = 0
            for k in 0...n {
                let p = prof[k % n], pp = prof[(k + n - 1) % n]
                if k > 0 { acc += simd_distance(p, pp) }
                var o = p - ctr
                o = simd_length(o) > 1e-5 ? simd_normalize(o) : SIMD2<Float>(0, 1)
                let nv = SIMD3<Float>(o.x, o.y, 0) * (side == 0 ? 1 : -1)
                for z in [z0, z1] {
                    pos.append(SIMD3<Float>(p.x, p.y, z)); nrm.append(nv); uv.append(SIMD2<Float>(acc * 6, (z - z0) * 6))
                }
            }
            for k in 0..<n {
                let a = base + UInt32(k * 2), b = a + 2
                if side == 0 { idx.append(contentsOf: [a, b, a + 1, a + 1, b, b + 1]) } else { idx.append(contentsOf: [a, a + 1, b, a + 1, b + 1, b]) }
            }
        }
        var d = MeshDescriptor(name: "extrude")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }

    /// 해먹 천 (0.13.86): 네 귀퉁이를 매단 천 — 귀퉁이 높이 0, 가운데가 1 만큼 아래로 처진 면 (y 로 늘려 깊이를 정함). 두께 없이 양면
    static func sling(halfW hw: Float, halfD hd: Float, n: Int = 16) -> MeshResource? {
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        func y(_ x: Float, _ z: Float) -> Float {
            // 0.13.90: 모양은 정의서(Specs.slingDepth) 하나 — 팸이 딛는 높이(slingTop)와 같은 식
            // 귀퉁이 넷만 매달려(0) 가장자리 가운데도 처지고(65%), 가운데가 가장 깊고 바닥이 넓게 둥긂 — 누운 팸의 발·배가 놓이는 곳(가운데에서
            // 긴 쪽 60%·짧은 쪽 80% 까지)이 가장 깊은 곳과 3cm 안쪽 (0.13.86 고침: 전엔 가운데만 뾰족하게 처져 누운 고양이 발·몸이 천 아래로 뚫고 나왔음)
            return -Specs.slingDepth(x / hw, z / hd)
        }
        for side in 0..<2 {
            let base = UInt32(pos.count)
            for i in 0...n {
                for j in 0...n {
                    let x = (Float(i) / Float(n) * 2 - 1) * hw, z = (Float(j) / Float(n) * 2 - 1) * hd
                    pos.append(SIMD3<Float>(x, y(x, z) + (side == 0 ? 0 : -0.06), z))
                    let e: Float = 0.01
                    let dx = (y(x + e, z) - y(x - e, z)) / (2 * e), dz = (y(x, z + e) - y(x, z - e)) / (2 * e)
                    let nn = simd_normalize(SIMD3<Float>(-dx * 0.05, 1, -dz * 0.05))
                    nrm.append(side == 0 ? nn : -nn)
                    uv.append(SIMD2<Float>(Float(i) / Float(n) * 3, Float(j) / Float(n) * 2.2))
                }
            }
            for i in 0..<n {
                for j in 0..<n {
                    let a = base + UInt32(i * (n + 1) + j), b = a + UInt32(n + 1)
                    if side == 0 { idx.append(contentsOf: [a, a + 1, b, a + 1, b + 1, b]) } else { idx.append(contentsOf: [a, b, a + 1, a + 1, b, b + 1]) }
                }
            }
        }
        var d = MeshDescriptor(name: "sling")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }

    /// 고르지 않은 테두리의 납작한 웅덩이 (오줌·얼룩)
    static func puddle(_ r: Float, seed s: Int) -> MeshResource? {
        let n = 36
        let p1 = Float(s % 7), p2 = Float(s % 11) * 0.7
        var pos: [SIMD3<Float>] = [SIMD3<Float>(0, 0.0006, 0)], nrm: [SIMD3<Float>] = [SIMD3<Float>(0, 1, 0)], idx: [UInt32] = []
        for i in 0...n {
            let t = Float(i) / Float(n) * 2 * .pi
            let k: Float = 1 + 0.22 * sin(3 * t + p1) + 0.12 * sin(5 * t + p2) + 0.06 * sin(9 * t)
            pos.append(SIMD3<Float>(cos(t) * r * k, 0, sin(t) * r * k * 0.85))
            nrm.append(SIMD3<Float>(0, 1, 0))
        }
        for i in 1...n { idx.append(contentsOf: [0, UInt32(i + 1), UInt32(i)]) }
        var d = MeshDescriptor(name: "puddle")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }

    /// 돌림체: (반지름, 높이) 꺾은선을 y축 둘레로 돌림. 꺾이는 곳마다 점을 따로 두어 모서리가 또렷함
    /// 관 (0.13.72): 조절점을 부드럽게 이은 곡선(캣멀롬)을 따라 둥근 관 — 청진기 줄처럼 휘는 고무관.
    /// 전엔 작은 공을 줄지어 놓아 구슬을 꿴 것처럼 보였음. 양면으로 그려 감김 방향과 상관없이 보임
    static func tube(_ ctrl: [SIMD3<Float>], radius r: Float, seg: Int = 10, per: Int = 8) -> MeshResource? {
        guard ctrl.count >= 2 else { return nil }
        var pts: [SIMD3<Float>] = []
        let c = [ctrl[0]] + ctrl + [ctrl[ctrl.count - 1]]
        for i in 1..<(c.count - 2) {
            let p0 = c[i - 1], p1 = c[i], p2 = c[i + 1], p3 = c[i + 2]
            for k in 0..<per {
                let t = Float(k) / Float(per), t2 = t * t, t3 = t2 * t
                // (한 줄에 다 셈하면 느린 맥에서 컴파일러가 시간을 넘김, 0.14.51)
                let a: SIMD3<Float> = p1 * 2, b: SIMD3<Float> = p2 - p0
                let c1: SIMD3<Float> = p0 * 2 - p1 * 5, c2: SIMD3<Float> = p2 * 4 - p3
                let d1: SIMD3<Float> = p1 * 3 - p0, d2: SIMD3<Float> = p3 - p2 * 3
                let lo: SIMD3<Float> = a + b * t
                let hi: SIMD3<Float> = (c1 + c2) * t2 + (d1 + d2) * t3
                pts.append((lo + hi) * 0.5)
            }
        }
        pts.append(ctrl[ctrl.count - 1])
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], idx: [UInt32] = []
        // 평행 이동 틀 (관이 꼬이지 않게)
        var tan = simd_normalize(pts[1] - pts[0])
        var n = abs(tan.y) < 0.9 ? simd_normalize(simd_cross(tan, SIMD3<Float>(0, 1, 0))) : simd_normalize(simd_cross(tan, SIMD3<Float>(1, 0, 0)))
        for i in 0..<pts.count {
            let nt = simd_normalize(i + 1 < pts.count ? pts[i + 1] - pts[max(0, i - 1)] : pts[i] - pts[i - 1])
            let ax = simd_cross(tan, nt)
            if simd_length(ax) > 1e-5 {
                let ang = acos(max(-1, min(1, simd_dot(tan, nt))))
                n = simd_quatf(angle: ang, axis: simd_normalize(ax)).act(n)
            }
            tan = nt
            let bn = simd_normalize(simd_cross(tan, n))
            for j in 0...seg {
                let th = 2 * Float.pi * Float(j) / Float(seg)
                let o = n * cos(th) + bn * sin(th)
                pos.append(pts[i] + o * r); nrm.append(o)
            }
        }
        let ring = UInt32(seg + 1)
        for i in 0..<(pts.count - 1) {
            for j in 0..<seg {
                let a = UInt32(i) * ring + UInt32(j), b = a + 1, c2 = a + ring, d = c2 + 1
                idx.append(contentsOf: [a, c2, b, b, c2, d])
                idx.append(contentsOf: [a, b, c2, b, d, c2])
            }
        }
        var d = MeshDescriptor(name: "tube")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }

    static func lathe(_ prof: [(Float, Float)], seg: Int) -> MeshResource? {
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], idx: [UInt32] = [], uv: [SIMD2<Float>] = []
        var run: Float = 0
        for k in 0..<(prof.count - 1) {
            let a = prof[k], b = prof[k + 1]
            let dr = b.0 - a.0, dy = b.1 - a.1
            let l = max(1e-6, (dr * dr + dy * dy).squareRoot())
            let nr = dy / l, ny = -dr / l
            let base = UInt32(pos.count)
            for j in 0...seg {
                let t = 2 * Float.pi * Float(j) / Float(seg)
                let c = cos(t), s = sin(t)
                let u = Float(j) / Float(seg) * 6
                pos.append(SIMD3<Float>(a.0 * c, a.1, a.0 * s)); nrm.append(SIMD3<Float>(nr * c, ny, nr * s)); uv.append(SIMD2<Float>(u, run * 8))
                pos.append(SIMD3<Float>(b.0 * c, b.1, b.0 * s)); nrm.append(SIMD3<Float>(nr * c, ny, nr * s)); uv.append(SIMD2<Float>(u, (run + l) * 8))
            }
            run += l
            for j in 0..<seg {
                let i0 = base + UInt32(j * 2), i1 = i0 + 1, i2 = i0 + 2, i3 = i0 + 3
                idx.append(contentsOf: [i0, i1, i2, i2, i1, i3])
            }
        }
        var d = MeshDescriptor(name: "lathe")
        d.positions = MeshBuffers.Positions(pos)
        d.normals = MeshBuffers.Normals(nrm)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }
}


// MARK: - 0.14.13 한 통 남은 번 표시
// 형선: 한 통으로 쓰는 물건에 최대 횟수와 지금 남은 횟수를, 물건 크기·생김새에 맞게 어렵지 않게 알아볼 수 있도록 (현실성 먼저).
// 사료 봉지 = 앞면 오른쪽 세로 창(비치는 필름)으로 보이는 남은 사료 + 창 옆 한 끼마다 눈금(5끼마다 길게)
// 샴푸 = 비치는 병 속 물비누 높이 + 병 둘레 네 곳의 눈금(한 번 = 한 칸)
// 칫솔(치약) = 손잡이 뒤 비치는 치약 통 속 치약 길이 + 위쪽 눈금(한 번 = 한 칸) — 실제 '치약 넣는 칫솔' 방식
// 귀 세정제 = 파란 이름표 위 흰 점(한 통 횟수만큼), 쓸 때마다 앞에서부터 하나씩 짙은 남색 (눕혀 쓰는 병이라 물 높이가 맞지 않음)
// 모래 화장실은 한 통 물건이 아니라 showFill 에서 (스티커 점)
extension Prop {
    static let canItems: Set<String> = ["foodbag", "shampoo", "earclean", "toothpaste"]

    /// 통 크기(per)와 남은 번(left). per 가 바뀌면(다른 사료 봉지) 눈금을 다시 만듦. per 0 = 아직 든 것이 없음(눈금 없음)
    func showCan(left left0: Int, of per0: Int) {
        guard Prop.canItems.contains(item) else { return }
        let per = max(0, per0), left = max(0, min(per, left0))
        if per != canPer {
            for e in canMarks { e.removeFromParent() }
            for e in canDots { e.removeFromParent() }
            canLevel?.removeFromParent()
            canMarks = []; canDots = []; canLevel = nil
            canPer = per; canLeft = -1
            if per > 0 { buildCan(per) }
        }
        guard per > 0, left != canLeft else { return }
        canLeft = left
        let f = Float(left) / Float(per)
        if let l = canLevel {
            l.isEnabled = left > 0
            let s = max(0.001, f)
            switch item {
            case "foodbag": l.scale = SIMD3<Float>(1, s, 1); l.position.y = -0.068 + 0.13 * s / 2
            case "shampoo": l.scale = SIMD3<Float>(1, s, 1)
            case "toothpaste": l.scale = SIMD3<Float>(1, s, 1); l.position.z = 0.025 + 0.042 * s / 2
            default: break
            }
        }
        let usedN = per - left
        for (k, d) in canDots.enumerated() { d.model?.materials = [Prop.canDotMat(k < usedN)] }
    }

    static func canDotMat(_ used: Bool) -> RealityKit.Material {
        used ? Geo.mat(SIMD3<Float>(0.12, 0.20, 0.40), rough: 0.5) : Geo.mat(SIMD3<Float>(0.97, 0.97, 0.97), rough: 0.5)
    }

    private func buildCan(_ per: Int) {
        let mark = Geo.mat(SIMD3<Float>(0.22, 0.25, 0.30), rough: 0.6)
        @discardableResult
        func put(_ mesh: MeshResource?, _ m: RealityKit.Material, _ p: SIMD3<Float>, _ rot: simd_quatf? = nil, mark keep: Bool = true) -> ModelEntity? {
            guard let mesh else { return nil }
            let e = ModelEntity(mesh: mesh, materials: [m])
            e.position = p
            if let rot { e.orientation = rot }
            entity.addChild(e)
            if keep { canMarks.append(e) }
            return e
        }
        switch item {
        case "foodbag":
            // 앞면(+z, 겉면 2.5cm) 오른쪽: 가로 2cm × 세로 13cm 창. 안쪽은 봉지 속 은박, 그 앞에 남은 사료, 맨 앞에 비치는 필름과 눈금
            let x0: Float = 0.036, y0: Float = -0.068, h: Float = 0.13
            put(.generateBox(width: 0.018, height: h + 0.002, depth: 0.0006), Geo.mat(SIMD3<Float>(0.78, 0.78, 0.77), rough: 0.35, metal: 0.4), SIMD3<Float>(x0, y0 + h / 2, 0.0251))
            canLevel = put(.generateBox(width: 0.017, height: h, depth: 0.0008), Geo.mat(SIMD3<Float>(0.55, 0.36, 0.19), rough: 0.95), SIMD3<Float>(x0, y0 + h / 2, 0.0254), mark: false)
            put(.generateBox(width: 0.02, height: h + 0.004, depth: 0.0006), Prop.clearMat(SIMD3<Float>(0.86, 0.93, 0.96), 0.28), SIMD3<Float>(x0, y0 + h / 2, 0.0262))
            for k in 1..<per {
                let w: Float = per > 6 && k % 5 == 0 ? 0.011 : 0.0065
                put(.generateBox(width: w, height: 0.0007, depth: 0.0004), mark, SIMD3<Float>(0.027 + w / 2, y0 + h * Float(k) / Float(per), 0.0267))
            }
        case "shampoo":
            // 병 몸통 안쪽(바닥 4mm ~ 어깨 아래 8.4cm)에 물비누, 바깥 네 곳에 한 번마다 눈금 (맨 위 눈금 = 가득)
            let y0: Float = -0.051, h: Float = 0.08
            canLevel = put(Geo.lathe([(0, 0), (0.0222, 0), (0.0222, h), (0, h)], seg: 24), Geo.mat(SIMD3<Float>(0.96, 0.78, 0.50), rough: 0.3, coat: 0.5), SIMD3<Float>(0, y0, 0), mark: false)
            for k in 1...per {
                for a in 0..<4 {
                    let t = Float(a) * .pi / 2
                    put(.generateBox(width: 0.008, height: 0.0008, depth: 0.0006), mark, SIMD3<Float>(sin(t) * 0.0243, y0 + h * Float(k) / Float(per), cos(t) * 0.0243),
                        simd_quatf(angle: t, axis: SIMD3<Float>(0, 1, 0)))
                }
            }
        case "toothpaste":
            // 손잡이 뒤 통(2.5 ~ 6.7cm): 치약은 머리 쪽부터 차 있고, 쓰면 뒤(마개 쪽)부터 비어 감. 통 위쪽에 한 번마다 눈금
            let z0: Float = 0.025, len: Float = 0.042
            canLevel = put(.generateCylinder(height: len, radius: 0.0044), Geo.mat(SIMD3<Float>(0.72, 0.90, 0.97), rough: 0.25), SIMD3<Float>(0, -0.001, z0 + len / 2),
                           simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0)), mark: false)
            for k in 1...per {
                put(.generateBox(width: 0.0042, height: 0.0006, depth: 0.0007), mark, SIMD3<Float>(0, -0.001 + 0.0059, z0 + len * Float(k) / Float(per)))
            }
        case "earclean":
            // 이름표(띠) 위쪽 둥근 면에 두 줄로 점 — 병 바닥 쪽부터 순서대로 (앞 -z 가 주둥이)
            let cols = (per + 1) / 2
            for k in 0..<per {
                let j = k / 2, x: Float = k % 2 == 0 ? -0.0055 : 0.0055
                let z: Float = cols > 1 ? -0.012 - 0.036 * Float(j) / Float(cols - 1) : -0.03
                let n = simd_normalize(SIMD2<Float>(x, 0.0199))
                if let d = put(.generateCylinder(height: 0.0008, radius: 0.0022), Prop.canDotMat(false), SIMD3<Float>(n.x * 0.0207, n.y * 0.0207, z),
                               simd_quatf(angle: -atan2(n.x, n.y), axis: SIMD3<Float>(0, 0, 1)), mark: false) { canDots.append(d) }
            }
        default: break
        }
    }
}
