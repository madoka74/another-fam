import Foundation
import RealityKit
import simd

/// 강아지 한 마리: 몸(DogSkin) + 움직임(DogAnimator) + 길찾기 이동 + 행동 고르기.
/// 행동은 욕구(배고픔·목마름·잠·배변·놀이·사랑), 현실 시각, 나이 단계, 손·물건·사람 자리로 정함.
/// 규칙(어나더 스페이스 기준서 5와 같음): 이동은 늘 길찾기, 막히면 곧 다른 행동, 가구·벽과 겹치지 않게, 동작이 끊길 때 이어지는 값은 초기화
@MainActor
final class Dog {
    enum Act: Hashable {
        case idle, wander, sleep, eat, drink, potty, greet, come, ask, fetch, toy, tug, petted, held, hand, trick, nurse, perch, watch, zoom, heel, fall, social
        case hunt, scratch               // 고양이 (0.12.0): 낚싯대 깃털 사냥 · 스크래처 긁기
        case prey, gate                  // 고양이 탐험 (0.13.40): 온실 벌레 사냥 · 갈 수 없는 곳(닫힌 문·아직 안 보인 방) 앞에서 기다리며 나를 부름
    }

    let entity = Entity()
    let mouth = Entity()                 // 소리 나는 자리 (입)
    private let hit = Entity()           // 바라보고 집는 자리 (갓난 강아지는 작아서 넉넉히 키움)
    private let body = Entity()          // 몸 부딪힘 (장난감이 몸을 뚫고 지나가지 않게 — 몸통을 따라 움직임)
    let anim: DogAnimator
    let skin: DogSkin
    unowned let s: PlaySession

    var pos = SIMD3<Float>(0, 0, 0)
    var yaw: Float = 0
    private var path: [SIMD2<Float>] = []
    private var pathGoal = SIMD2<Float>(9e9, 9e9)
    private var repathAt: Double = 0
    private var stuckN = 0
    /// 시험에서만 끔 (고치기 전과 견주기) · 좁은 틈 길을 고른 번 수와 그 길을 걷는 동안 물건에 걸친 가장 깊은 값
    static var tightOn = true
    /// 0.14.83 시험에서만 끔 (고치기 전과 견주기): 설 자리·나가는 길에 다른 팸이 있는지 보기
    static var packSpotOn = true      // 견줌 시험(testPackSpots) 통과로 켬 (12/31, 터널 씨앗 16 · 바구니 8)
    /// 0.14.85 걸으며 앞 보기 (FamCore WalkAhead): 가는 길 앞이 막히면 닿기 전에 길을 다시 찾아 걸음을 멈추지 않고 휘어 감. 끄면 예전 그대로
    static var aheadOn = true         // 견줌 시험(testWalkAhead · testAheadErrands) 뒤 켬 (12/31)
    /// 0.14.85 다듬기: 휘어 갈 길은 갈 수 있는 칸만 보고 물건의 실제 모양은 몰라, 물건 사이에서 옆으로 휘다 막혔음 → 고른 길에 물건이 닿으면 찾은 길 그대로 걷고,
    /// 돌아 나서는 쪽과 나서기 전 돌 쪽도 실제 모양으로 고름. 좁은 틈 길에선 예전 걸음으로
    static var aheadSolid = false      // 쿤스 장면을 못 고쳐 끔 (53016628495 · 53021641247)
    /// 그냥 돌아다니는 걸음만 휘어 가고, 갈 곳이 있는 걸음(밥·물·볼일·잠자리·부름 등)은 예전 걸음 — 좁은 틈에서 쿤스가 패드에 못 가던 것 (1/1)
    static var aheadRoam = true        // 견줌 시험(testTightGaps) 통과로 켬
    /// 갈 곳이 있는 걸음: 걷는 법은 예전 그대로 두고, 길 앞이 막히면 닿기 전에 걸으면서 길만 다시 찾음 (제자리 돌기·휘어 가기·돌아 나서기 안 씀)
    static var aheadPlan = false       // 견줌 시험 전이라 꺼 둠
    /// 걷는 사람과 도는 팸까지 앞 보기에 넣고, 부딪히기 전에 걸음을 늦추고, 막히면 굳지 않고 발을 디디며 돌아 나섬 (갈 곳이 있는 걸음도)
    static var aheadEase = false       // 견줌 시험 전이라 꺼 둠
    private var easeGoal: Float = 1, easeUntil: Double = 0, easeNow: Float = 1
    private var aheadAt: Double = 0, aheadTryAt: Double = 0, aheadFail = 0, aheadSlow: Double = 0, reGoalN = 0
    private var steerAt: Double = 0, steerK: Float = 0, steerClear: Float?
    private var outYaw: Float?, outLeft = true, outAt: Double = 0, outN = 0, outTryAt: Double = 0          // 막혀서 걸음을 이어 돌아 나서는 쪽
    /// 시험용(simWhy): 걷다 선 것 셈 — 걸은 거리, 선 까닭마다 번 수, 2초 안에 다시 걸은 것(움찔), 물건·벽을 스치며 걸은 시간, 길 찾은 번 수
    struct WalkStat { var m: Float = 0, stop: [String: Int] = [:], twitch: [String: Int] = [:], rub: Float = 0, plans = 0, early = 0, regoal = 0, arrive = 0, turn: Float = 0, walkT: Float = 0
        var froze: [String: Int] = [:], frozeT: Float = 0, turnOut = 0, block: [String] = [], turned: [String] = [] }        // 같은 일로 걷다 발까지 멈춰 섰다가 2초 안에 다시 걸은 것 · 그 시간 · 걸음을 이어 돌아 나선 번 수
    var walkStat = WalkStat()
    private var wsRun: Float = 0, wsStop: (at: Double, why: String)?, wsRub = false
    /// 시험용: 앞 보기가 지금 막힘을 처음 본 때와 그때까지의 거리 · 마지막 화면의 뼈 자리(세계)
    private var hitSince: (at: Double, d: Float)?
    static var simBones = false
    private var aheadOut = "-"                 // 시험용: 앞 보기가 마지막으로 새 길을 찾은 결과
    private(set) var simJoints: [SIMD3<Float>] = []
    var simParents: [Int] { anim.D.parent.map { Int($0) } }
    /// 막혀 선 순간 한 줄: 무엇이(움직이던 중인지), 얼마나 앞에서 알아챘는지
    private func noteBlock(_ kind: String) {
        guard Dog.simWhy, fzRun > 0.08 else { return }
        var what = "", v: Float = 0
        if kind == "팸" {
            let o = others.filter { $0.act != .held || heldInMyWay($0) }.min { gap(to: $0) < gap(to: $1) }
            guard let o else { return }
            if o.walkingBy { v = abs(o.anim.speed); what = "걷는 팸" }
            else if o.anim.moving { what = "도는 팸" }
            else if o.anim.posture == "stand" { what = "선 팸" }
            else { what = "앉거나 누운 팸" }
            if v > 0 {
                let c: Float = cos(Q.adiff(o.yaw, yaw))
                if c < -0.5 { what += "(마주)" } else if c > 0.5 { what += "(같은 쪽)" } else { what += "(옆)" }
            }
        } else if kind == "물건" {
            let f = SIMD2<Float>(sin(yaw), cos(yaw)), at = Fit.Pose(at: xz + f * 0.03, yaw: yaw, footY: pos.y)
            let hit = solidItems(near: xz).filter { Fit.overlap(petBody, at, [$0]).pen > 0.003 }.map { $0.spec.base }
            what = "물건 " + (hit.isEmpty ? "칸만 막힘" : hit.joined(separator: "+"))
        } else { v = simd_length(s.userVel); what = v > 0.05 ? "걷는 사람" : "선 사람" }
        let seen = hitSince.map { String(format: "%.0fcm 앞 %.1f초 전", $0.d * 100, s.now - $0.at) } ?? "못 봄"
        // 몸이 보는 쪽과 갈 길의 쪽이 얼마나 다른지 (돌면서 닿은 것인지)
        let off = path.first.map { String(format: "%.0f°", abs(Q.adiff(atan2($0.x - xz.x, $0.y - xz.y), yaw)) * 57.3) } ?? "-"
        let left = String(format: "%.0fcm", simd_distance(xz, goalRef) * 100)
        walkStat.block.append("\(what) · \(seen) · \(aheadOut) · 길과 \(off) · 목표까지 \(left) · \(act) · 내 걸음 \(anim.gait ?? "-")")
    }
    private var fzRun: Float = 0, fz: (at: Double, why: String)?
    /// 시험용: '길없음'이 나온 번 수
    private(set) var noWayN = 0
    private(set) var tightN = 0, tightPen: Float = 0
    private var tightPen0: Float = 0
    /// 좁은 틈 길은 꼭 가야 할 때만 (0.14.69): 볼일·밥·물. 놀이·어울리기·돌아다니기는 길이 없으면 전처럼 다른 일을 고름 —
    /// 모든 일에 쓰니(빌드 427) 팸들이 서로 바짝 붙어 겹침 2→6 · 발 묻힘 4→8 · 미끄러짐 0→3 (기기 장면 50판, 같은 씨앗 끔→켬)
    private var needsWay: Bool { act == .potty || act == .eat || act == .drink }
    private var pathPad: Float?            // 0.14.66 지금 길이 좁은 틈 길이면 그 여유 (몸 폭에서 셈, 보통 여유면 nil)
    private var pathFailAt: Double = -9, pathFailFrom = SIMD2<Float>(0, 0), pathFailTo = SIMD2<Float>(0, 0)
    private var pathShort = false                    // 길이 목표에 못 미쳐 끝남 (목표 자리가 막힘)
    private var pathOut = false                      // 0.14.48: 막힌 칸에서 빠져나오기만 하는 길 (목표로 가는 길이 아님)
    private var goalRef = SIMD2<Float>(9e9, 9e9), bestD: Float = 0, bestAt: Double = 0   // 다가가는지 감시
    private var clipName = "", clipSince: Double = 0                                       // 같은 되풀이 동작 감시
    private var turnSince: Double = 0, travelSeen: Double = 0
    private var mvRef = SIMD2<Float>(0, 0), mvYaw: Float = 0, mvAt: Double = 0
    private var lastDt: Float = 1.0 / 90
    private var lastPos = SIMD3<Float>(0, 0, 0)
    private var velo = SIMD3<Float>(0, 0, 0)

    private(set) var act: Act = .idle
    private var actT: Float = 0
    private var perchCrowdT: Float = 0             // 0.14.11 perch 4: 같은 자리에서 다른 팸과 겹친 시간
    /// 0.14.11 (20): 지금 자리(perch)에 올라온 때 — 누가 나중에 왔는지는 이것으로 봄 (actT 는 단계마다 0 으로 돌아가 먼저 쉬던 팸이 '나중'이 되기도 했음)
    private var perchSince: Double = 0, perchSinceAt: SIMD3<Float>?, perchCrowdLogAt: Double = 0
    var perchAge: Double { perchedAt == nil ? 0 : s.now - perchSince }
    private var phase = 0
    private var until: Double = 0
    private var target: Prop?
    /// 0.14.27 이 캣휠을 지금 타고 있는지 (캣휠 일 중이고 그 바퀴가 목표) — 형선님 7번 '빈 캣휠이 혼자 계속 돎'
    func ridesWheel(_ w: Prop) -> Bool { act == .scratch && target === w && entity.isEnabled }
    private var spot = SIMD2<Float>(0, 0)
    private var carry: Prop?
    private var trickName = ""
    private var needPoop = false
    private var onPerch: Perch?
    /// 올라 있는 면 가운데 (해먹 처짐 등, 0.13.86)
    var perchedAt: SIMD3<Float>? { onPerch?.center }
    private var vy: Float = 0
    private var nextVoice: Double = 0
    private var mealFail: [String: Double] = [:]  // 0.14.12: 그릇 곁까지 못 간 뒤 스스로 다시 안 가는 때까지 · 0.14.48: 그릇마다 따로 (분수에 못 가면 제 물그릇으로)
    private func mealOK(_ b: Prop) -> Bool { s.now > (mealFail[b.uid] ?? 0) }
    // 0.14.58 입이 닿지 않는 물: 마셔 보니 다 숙여도 입술이 물에 못 닿은 그릇 (그때 물 높이·내 몸 크기). 종·나이로 나누지 않고 실제로 닿았는지로 봄 —
    // 물을 더 붓거나(5% 넘게) 몸이 자라면(4%) 다시 마셔 봄
    private var waterFar: [String: (fill: Float, g: Float)] = [:]
    private var lipLow: Float = 9, lipT: Float = 0
    private func waterReach(_ b: Prop) -> Bool { waterFar[b.uid].map { b.fill > $0.fill + 0.05 || g > $0.g * 1.04 } ?? true }
    /// 마실 물: 닿는 흐르는 물그릇(일찍) → 닿는 제 물그릇 → (제 물은 있는데 닿지 않을 때) 닿는 다른 물그릇 → 닿는 물이 없으면 전처럼 흐르는 물그릇·제 물그릇
    private func waterPick(_ p: PetState, now thirsty: Bool = false) -> Prop? {
        guard age >= 21 else { return nil }
        let free = { (b: Prop) -> Bool in
            b.heldBy == nil && b.fill > 0.05 && self.mealOK(b) && simd_distance(b.pos, self.pos) < 8 && !self.others.contains(where: { $0.act == .drink && $0.drinkingFrom === b })
        }
        let founts = s.props.filter { $0.base == "fountain" && free($0) }
        if thirsty || p.water < (cat ? 0.62 : 0.55), let f = founts.first(where: { waterReach($0) }) { return f }
        guard thirsty || p.water < 0.5 else { return nil }
        let own = s.own("bowl_water", pid).flatMap { mealOK($0) && $0.fill > 0.05 ? $0 : nil }
        if let b = own, waterReach(b) { return b }
        if !founts.isEmpty || own != nil,
           let b = s.props.filter({ $0.base == "bowl_water" && $0 !== own && free($0) && waterReach($0) }).min(by: { simd_distance($0.pos, pos) < simd_distance($1.pos, pos) }) { return b }
        return founts.first ?? own
    }
    private var mealFrom: (b: Prop, fill: Float)?  // 0.14.48 기록: 입을 댄 그릇과 그때 양
    private var pottyHoldUntil: Double = 0, pottyMiss = 0   // 0.14.48: 패드·화장실이 있는데 길이 막혀 못 갔을 때 참는 때까지·못 간 번 수
    private var nextFidget: Double = 0
    private var nextChat: Double = 0                 // 혼잣소리 (가만있을 때도 소리를 냄)
    private var idleFidgetAt: Double = 0
    private var sniffy = false, prancy = false        // 이번 걸음: 냄새 맡으며 / 신나서 깡총
    private var sniffEnd: Double = 0                   // 냄새 걸음은 이때까지만 (0.13.98)
    private var aboveT: Float = 0                     // 머리 위에 손을 들고 있는 시간
    private var heldToyT: Float = 0
    private var holdStopAt: Double = 0                // 가만있을 때 잠깐 붙든 되풀이 동작을 끝낼 때
    private var greeted = false
    private var lureT: Float = 0
    private var lureKind = ""
    // 손
    private(set) var touching = false
    private(set) var lastTouchAt: Double = -9
    private var touchRegion = ""
    private var touchT: Float = 0, untouchT: Float = 9
    private var heldT: Float = 0, unheldT: Float = 0
    private var offerT: Float = 0
    private var strokes: Float = 0
    var foam: Float = 0                  // 샴푸 거품 (0~1)
    // 다른 팸 (0.11.0): 함께 사는 팸끼리 인사·놀기·맞붙기·다툼·모른 척
    enum Social { case sniff, chase, wrestle, quarrel, ignore }
    weak var mate: Dog?
    private(set) var social: Social = .sniff
    private var leadSocial = false
    private var socialRest: Double = 0
    private var socialNext: Double = 0
    private var packWaitUntil: Double = 0
    /// 시뮬레이션 기록용 (0.14.11): 마지막 걷기 결과와 '가는 중(0)'으로 선 까닭
    private var lastTravR = 0, travWhy = ""
    /// 고양이가 화장실까지 못 간 까닭 (0.14.28, 돌봄 기록용 — 길 결과·막힌 까닭)
    var litterMiss = ""
    /// 고양이가 화장실에 들어가는 쪽 (0.14.29): 0 앞(낮은 벽) · 1 왼쪽 · 2 오른쪽 · 3 뒤 — 앞이 막혀 갈 수 없으면 차례로 다른 쪽으로
    var litterSide = 0
    private let tag: ModelEntity                // 목 이름표
    /// 산책 목걸이 (0.12.10): 산책하는 동안만 목에 — 이름표 바로 위(머리 쪽)를 목둘레를 따라 지나는 납작한 띠.
    /// 띠 자리(목걸이 자리 기준): y 축 = 목 방향, θ=90°(+z) = 목 앞 아래(이름표 쪽), x = 왼쪽. 줄 고리는 PlaySession 이 이 둘레 위에서 끌리는 쪽으로 옮김
    let collar: ModelEntity
    static let collarW: Float = 0.012, collarT: Float = 0.003
    /// 목걸이 반지름 (성견 크기, 털 없을 때): 목 단면을 재서 정함 — 옆 4.4~5cm · 목 앞 3.4~4cm · 목 뒤 5~6cm (가운데가 목 관절보다 위)
    var collarR0: Float { cat ? 0.052 : 0.050 }

    /// 이 몸이 맡은 팸 (0.11.0 여러 팸)
    let pid: String
    /// 종류 (0.12.0): 같은 몸·행동 엔진에 고양이 모델·고양이다운 행동 (Dog+Cat 확장)
    let kind: Kind
    var cat: Bool { kind == .cat }
    /// 품종 모양 (0.12.6: "cocker" 코카스패니얼은 몸이 커서 목소리가 조금 낮음)
    let look: String
    var cocker: Bool { look == "cocker" }
    /// 품종 (0.14.16): 품종마다 다른 값(울음 잦기·사람 좋아함·활발함·목소리)을 여기서 읽음 — 종마다 따로 쓴 코드 없이
    let breed: Breed
    // 고양이
    var purrUntil: Double = 0, nextPurr: Double = 0
    var escapeUntil: Double = 0                     // 안긴 채 버둥거려 빠져나온 뒤 잠깐은 다시 안기지 않음
    var huntNext: Double = 0, huntSeenAt: Double = 0, huntTip = SIMD3<Float>(0, 0, 0)
    var stalking = false
    var tellAt2: Double = 0
    // 탐험 (0.13.40)
    var preyId = -1, preyPointed = false, preyStrikes = 0, preyStrikeAt: Double = 0, preyClip = "", wantPrey = -1
    /// 제 빠르기 — 어릴수록 빠르고(짧게), 나이 들수록·고양이는 느긋하게, 그리고 팸마다 타고난 몫(0.8~1.25) (0.13.46)
    /// 0.13.99 사랑이 모자란 정도 (0~1): 사랑 45% 아래로 내려갈수록 덜 다가오고(반기기·무릎·따라오기) 와도 멀찍이 멈춤
    var aloof: Float { max(0, 0.45 - pet.love) / 0.45 }
    private lazy var nature: Double = { Double(pid.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % 1000) / 1000 }()
    private var tempo: Double {
        let st: Double = stage == .senior ? 1.3 : (stage.rawValue >= Stage.adult.rawValue ? 1.0 : 0.8)
        return st * (cat ? 1.15 : 1.0) * (0.8 + 0.45 * nature) * breed.linger      // 0.14.20 품종 느긋함 (페르시안 1.3 · 벵갈 0.8)
    }
    /// 0.14.20 강아지 성향 값(Breed.scent·retrieve·bark·romp, 말티즈 0 · 코카 1)만큼 코카 값 a 와 말티즈 값 b 사이 — 종마다 따로 쓴 코드 없이
    private func by(_ t: Float, _ a: Float, _ b: Float) -> Float { b + (a - b) * t }
    private func byD(_ t: Float, _ a: Double, _ b: Double) -> Double { b + (a - b) * Double(t) }
    /// 들뜸이 큰 종 (코카): 다 자라서도 어린 강아지처럼 뛰놀고 반김
    private var romps: Bool { breed.romp >= 0.5 }
    private var greetStyle = 0                                        // 반기는 모습 (0.13.55)
    private var exFaceTo: SIMD3<Float>?, exIdleSeen = false         // 탐험 쉬는 동안 트인 쪽으로 돌기 (0.13.45)
    private var preyLaunch: Float = 0.3, preyRush = false, preyWiggle: Float = 0.5, preyAgain = false          // 이번에 덮칠 거리(앞발~벌레)·살금살금 대신 곧장 달려듦 (0.13.45)
    var gateStand = SIMD3<Float>(0, 0, 0), gateToward = SIMD3<Float>(0, 0, 0), gateTarget = SIMD3<Float>(0, 0, 0)
    enum GateWhy { case prey(Int), user, spot }
    var gateWhy: GateWhy = .spot
    var gateLookUserUntil: Double = 0, gateNextAsk: Double = 0, gateCheckAt: Double = 0
    /// 기다리는 문 (지금 좌표 가운데·문 면 법선) — 0.13.81
    var gateDoorC = SIMD2<Float>(0, 0), gateDoorN = SIMD2<Float>(0, 1), gateOpenSeenAt: Double = 0
    private var preyRear = false                                     // 위에서 나는 벌레에 뒷발로 일어서 지켜보는 중 (0.13.80)
    private var perchPose: String?                                   // 탐험 중 가구에 내려앉은 뒤 자세 (선 채·앉기·식빵 — 0.13.80)
    private var gateAsks = 0, gateAskMax = 3, gateUserD0: Float = 0, gateComing = false       // 문 앞에서 나를 부른 횟수·처음 내 거리·내가 오는 중 (0.13.80)
    var exploreVoiceAt: Double = 0
    var watchOut: SIMD3<Float>?
    /// 몸이 바닥에서 움직이는 빠르기 (벌레가 놀라는지에 씀)
    var moveSpeed: Float { simd_length(SIMD2<Float>(velo.x, velo.z)) }

    init?(_ session: PlaySession, pid: String) {
        let br = session.fam.pet(pid)?.breed ?? Breeds.all[0]
        let k = br.kind
        guard let d = DogData.of(br), let sk = DogSkin(d) else { return nil }
        kind = k
        look = d.look
        breed = br
        s = session
        self.pid = pid
        anim = DogAnimator(d)
        anim.sizeMul = session.fam.pet(pid).map { $0.breed.sizeMul(male: $0.male) } ?? 1     // 0.14.13 암컷은 조금 작게
        skin = sk
        tag = NameTag.collar(session.fam.pet(pid)?.name ?? "")
        collar = ModelEntity(mesh: Dog.collarMesh(k == .cat ? 0.052 : 0.050) ?? .generateBox(size: 0.01), materials: [Geo.fabric("weave", SIMD3<Float>(0.75, 0.25, 0.22))])
        collar.isEnabled = false
        entity.addChild(sk.entity)
        entity.addChild(mouth)
        entity.addChild(tag)
        entity.addChild(collar)
        // 눌러서 메뉴 보기
        hit.position = SIMD3<Float>(0, 0.16, 0.02)
        // 0.14.11: 누르는 상자는 누르기만 (trigger) — 물리 몸이 없는 부딪힘 상자는 움직이지 않는 벽으로 쳐져, 팸이 다가갈 때마다 화면마다
        // 순간 이동하는 42cm 상자가 공을 쳐 날렸음(시뮬레이션: 팸 30cm 앞 공이 초속 2~4.6m 로 튐 → 던진 공을 한 번도 못 묾, 0.14.10 기기 같은 증상).
        // 장난감과 실제로 부딪히는 몸은 아래 body(움직이는 물리 몸)가 맡음
        hit.components.set(CollisionComponent(shapes: [.generateBox(size: SIMD3<Float>(0.2, 0.3, 0.42))], mode: .trigger))
        hit.components.set(InputTargetComponent())
        hit.components.set(DogTag())
        entity.addChild(hit)
        body.components.set(CollisionComponent(shapes: [.generateBox(size: SIMD3<Float>(0.13, 0.12, 0.30))]))
        var pb = PhysicsBodyComponent(massProperties: .default, material: PhysicsMaterialResource.generate(friction: 0.8, restitution: 0.1), mode: .kinematic)
        pb.isAffectedByGravity = false
        body.components.set(pb)
        body.components.set(InputTargetComponent())         // 몸을 바라보고 집어도 메뉴 (부딪힘 상자가 누르는 상자를 가리지 않게)
        body.components.set(DogTag())
        entity.addChild(body)
    }

    // MARK: 값
    private var pet: PetState {
        get { s.idx(pid).map { s.fam.pets[$0] } ?? PetState() }
        set { if let i = s.idx(pid) { s.fam.pets[i] = newValue } }
    }
    private var patHold: Double = 0
    // 0.14.7 '이리와'·툭툭 부르기 (Recall): 마지막으로 부른 때 · 그때 정한 결과 · 반쯤 올 때 멈출 거리 · 툭툭으로 부른 자리로 오르는 중
    private var recallAt: Double = -99
    private var recallRes: Recall.Result = .ignore
    private var recallResAt: Double = -99
    private var comeStop: Float?
    private var perchCalled = false
    /// 0.14.10 앉은 내 곁 자리로 뛸 계획 (seatHop — FamCore/SeatHop): 면 가운데·뛸 자리·내려앉을 자리(실제 면 높이)·두드린 곳
    /// 0.14.89 사물을 상황에 맞게 다르게 쓰기 (형선님 12/31 — FamCore ItemUse). 견줌 시험(testFreeUse) 통과
    static var freeUse = true
    /// 이번에 고른 계단 방식 · 둘레 물건을 뚫지 않게 고른 뛸 자리 · 계단에 올라설 바닥 · 윗칸에서 바로 바닥으로 · 내려가려는 쪽 · 면 위를 걸을 시간 한도
    private(set) var stairWay: ItemUse.Stair?
    private var leapPlan: (pc: SIMD3<Float>, takeoff: SIMD2<Float>, land: SIMD3<Float>, rim: Float)?
    private var stairBoard: SIMD2<Float>?, stairTopOff = false, downToward: SIMD2<Float>?, edgeWalk: Float = 3
    private var towerAll: [Perch] = []
    private var wokeAt: Double = -999
    private var tunnelLv = 2, tunnelOther = false, tunnelFrom: Float?, nipDeep: Float = 1
    /// 고른 방식을 세어 둠 (시험에서 비율을 봄 — 앱에선 simLog 가 없어 아무것도 안 함)
    private(set) var useCount: [String: Int] = [:]
    private func used(_ k: String, _ way: String) { if s.simLog != nil { useCount[k + "." + way, default: 0] += 1 }; dbg("\(k): \(way)") }
    private func rnd() -> Float { Float.random(in: 0...1, using: &Rng.g) }
    /// 고르는 까닭: 지금 몸·나이·기운·서두름과 이 사물을 쓰는 버릇
    private func useWhy(_ key: String) -> ItemUse.Why {
        ItemUse.Why(cat: cat, kid: stage.rawValue <= Stage.juvenile.rawValue, senior: stage == .senior, longBack: !Proportion.hindOK(breed.id),
                    energy: max(0, min(1, pet.energy)), sick: !pet.ill.isEmpty, hurry: needGo ? 1 : (perchCalled || pet.food < 0.25 ? 0.6 : 0), habit: ItemUse.habit(pid, key))
    }
    private var hopPlan: (pc: SIMD3<Float>, takeoff: SIMD2<Float>, land: SIMD3<Float>, tap: SIMD2<Float>?)?
    private var hopRetried = false                  // 뛰기 직전 검사에 걸려 그 자리에서 다시 계획했나 (한 번만)
    private var perchTapY: Float?                   // 툭툭 두드린 곳 아래 실제 면(스캔 그물) 높이
    /// 지금 정 (0.13.98 — 톡톡 부름에 누가 올지)
    var bondNow: Float { pet.bond }
    /// 공용 살림까지 보이는 내 상태 (보관함 수 등 읽기용)
    private var mine: PetState { s.view(pid) ?? pet }
    var age: Double { anim.age }
    var stage: Stage { anim.stage }
    private var g: Float { anim.growth.g }
    private var xz: SIMD2<Float> { SIMD2<Float>(pos.x, pos.z) }
    var fwd: SIMD3<Float> { SIMD3<Float>(sin(yaw), 0, cos(yaw)) }
    private var baby: Bool { stage == .neonatal || stage == .transitional }
    private var standName: String { baby ? "newborn" : "stand" }
    /// 목소리 높이 (어릴수록 높고 가늘게, 늙으면 조금 낮게)
    private var pitch: Double { Double(Q.interp(Float(age), [0, 30, 90, 365, 3650, 4745], [1.75, 1.5, 1.28, 1.0, 0.95, 0.9])) }

    /// 입·머리 자리 — 팸 자리(pos)·물건·간식과 같은 좌표(팸이 붙은 부모 = 방 뿌리 기준).
    /// 0.14.11 (26): 전엔 세계 좌표(to: nil)로 바꿔, 방 뿌리가 세계 원점에 있지 않으면(시뮬레이션 창의 RealityView) 입 자리가 물건과 다른
    /// 좌표로 비교됐음 — 시뮬레이션 기록에서 몸 기준 입은 몸 앞 18cm 인데 '세계' 입은 몸 가운데 위로 나왔음. 기기 몰입 공간에선 뿌리가
    /// 원점이라 값이 같음 (내 팸은 늘 PlaySession.root 에 붙음 — 산책 길 강아지는 WalkDog 라 이 코드를 안 씀)
    var mouthWorld: SIMD3<Float> {
        let l: SIMD3<Float> = skin.T[J.jaw] + skin.R[J.jaw] * (skin.S[J.jaw] * anim.D.bitePoint)
        return entity.convert(position: l, to: entity.parent)
    }
    /// 0.14.56 실제 입술 앞 끝 (그 종 입 그물 자리, 몸 기준 · 방 기준). 위 입 점은 모든 종이 턱 관절 앞 4cm 한 점이라, 주둥이가 긴 개는 입술보다 1~2.5cm 위,
    /// 납작한 고양이는 얼굴 앞 허공이었음 → 먹을 것에 닿았는지는 이 자리의 높이로 봄
    private var lipLocal: SIMD3<Float> {
        let D = anim.D
        return skin.T[J.jaw] + skin.R[J.jaw] * (skin.S[J.jaw] * (D.mouthP + SIMD3<Float>(0, 0, D.mouthS.z) - D.rest[J.jaw]))
    }
    var lipY: Float { entity.convert(position: lipLocal, to: entity.parent).y }
    var headWorld: SIMD3<Float> { entity.convert(position: skin.T[J.head], to: entity.parent) }
    var neckWorld: SIMD3<Float> { entity.convert(position: skin.T[J.neck], to: entity.parent) }

    // MARK: 산책 목걸이·줄 (0.12.10)
    /// 쉬는 자세의 목 방향 (목 관절 → 머리 관절)
    static func neckAxis(_ cat: Bool) -> SIMD3<Float> { cat ? simd_normalize(SIMD3<Float>(0, 0.028, 0.026)) : simd_normalize(SIMD3<Float>(0, 0.040, 0.032)) }
    /// 납작한 띠 (단면: 너비 collarW × 두께 collarT 의 네모) 를 목 둘레로 돌림
    static func collarMesh(_ r0: Float) -> MeshResource? {
        let w = collarW / 2, t = collarT / 2
        return Geo.lathe([(r0 + t, -w), (r0 + t, w), (r0 - t, w), (r0 - t, -w), (r0 + t, -w)], seg: 40)
    }
    /// 목걸이 띠 겉 위 θ 자리 (월드)
    func collarPoint(_ th: Float) -> SIMD3<Float> {
        collar.convert(position: SIMD3<Float>(cos(th), 0, sin(th)) * (collarR0 + Dog.collarT / 2), to: nil)
    }
    /// 목걸이 둘레를 따라가는 방향 (θ 가 커지는 쪽, 월드)
    func collarTangent(_ th: Float) -> SIMD3<Float> {
        let a = collar.convert(position: SIMD3<Float>(cos(th), 0, sin(th)) * collarR0, to: nil)
        let b = collar.convert(position: SIMD3<Float>(cos(th + 0.05), 0, sin(th + 0.05)) * collarR0, to: nil)
        let d = b - a, l = simd_length(d)
        return l > 1e-6 ? d / l : SIMD3<Float>(1, 0, 0)
    }
    /// 월드 점이 목걸이 둘레의 어느 쪽(θ)에 있나
    func collarAngle(toward w: SIMD3<Float>) -> Float {
        let l = collar.convert(position: w, from: nil)
        return atan2(l.z, l.x)
    }
    /// 줄이 몸을 뚫지 않게 걸리는 공들 (월드 xyz + 반지름): 머리·주둥이·목·가슴·등·엉덩이. 몸 단면을 재서 정한 크기 + 털 겉 쪽 절반
    func ropeBlockers() -> [SIMD4<Float>] {
        let gg = entity.scale.x
        let fur: Float = (cat ? 0.03 : 0.015) * anim.growth.coatBody
        func ball(_ j: Int, _ off: SIMD3<Float>, _ r: Float) -> SIMD4<Float> {
            let q = entity.convert(position: skin.T[j] + skin.R[j] * (skin.S[j] * off), to: nil)
            return SIMD4<Float>(q.x, q.y, q.z, (r * max(skin.S[j].x, skin.S[j].y) + fur) * gg)
        }
        var o = [ball(J.head, SIMD3<Float>(0, 0.005, 0.025), 0.050), ball(J.chest, .zero, 0.056), ball(J.spine, .zero, 0.060), ball(J.root, .zero, 0.060)]
        if !cat { o.append(ball(J.jaw, SIMD3<Float>(0, 0, 0.02), 0.030)); o.append(ball(J.head, SIMD3<Float>(0, -0.004, 0.075), 0.018)) }     // 주둥이·코끝
        // 목: 목걸이 안쪽 (고리는 띠 바깥이라 이 공 밖)
        if collar.isEnabled {
            let c = collar.convert(position: .zero, to: nil)
            let r = simd_distance(c, collar.convert(position: SIMD3<Float>(collarR0, 0, 0), to: nil))
            o.append(SIMD4<Float>(c.x, c.y, c.z, r - 0.004 * gg))
        }
        return o
    }
    var bodyWorld: SIMD3<Float> { entity.convert(position: (skin.T[J.root] + skin.T[J.chest]) * 0.5, to: nil) }

    func place(at p: SIMD3<Float>, yaw y: Float) {
        pos = p; yaw = y; lastPos = p
        crumbs.removeAll()
        entity.position = p
        entity.orientation = Q.ry(y)
    }

    /// 공간 고정점이 고쳐져 방 전체가 조금 옮겨짐: 강아지·가던 곳도 같이 옮기고 길은 새로 찾음 (0.10.0)
    func shift(_ d: simd_float4x4) {
        func mv(_ p: SIMD3<Float>) -> SIMD3<Float> { let w = d * SIMD4<Float>(p.x, p.y, p.z, 1); return SIMD3<Float>(w.x, w.y, w.z) }
        func mv2(_ p: SIMD2<Float>) -> SIMD2<Float> { let w = mv(SIMD3<Float>(p.x, 0, p.y)); return SIMD2<Float>(w.x, w.z) }
        let p0 = pos
        pos = mv(pos)
        yaw += atan2(d.columns.2.x, d.columns.2.z)
        dbg("공간 고정점 고침으로 옮겨짐 \(Int(simd_distance(p0, pos) * 100))cm")
        lastPos = pos
        spot = mv2(spot)
        crumbs = crumbs.map(mv2)
        perchSpot = mv2(perchSpot)
        fromP = mv(fromP); toP = mv(toP)
        if var pc = onPerch { pc.center = mv(pc.center); onPerch = pc }
        if var pc = perchGoal { pc.center = mv(pc.center); perchGoal = pc }
        path.removeAll()
        pathGoal = SIMD2<Float>(9e9, 9e9)
        entity.position = pos
        entity.orientation = Q.ry(yaw)
    }

    /// 사람이 사료·물을 붓는 중: 배가 고프면(또는 먹보면) 그릇 앞으로 와서 기다렸다 먹음
    func foodComing(_ b: Prop) {
        let eat = b.base == "bowl_food"
        guard !baby, act != .eat, act != .drink, act != .held, act != .fall, act != .potty, act != .nurse else { return }
        if act == .sleep && (eat ? pet.food > 0.4 : pet.water > 0.4) { return }
        guard eat ? pet.food < 0.9 : pet.water < 0.8, simd_distance(b.pos, pos) < 4 else { return }
        if act == .sleep { pet.asleep = false; anim.stop() }
        target = b
        begin(eat ? .eat : .drink)
        anim.overlay("ear_perk")
    }

    // MARK: 소리
    /// 목소리: 나이에 맞게 녹음한 소리를 고름 (아기 강아지 '_pup', 노견 '_old' 가 있으면 그것) — 0.9.0 부터 일레븐랩스로 만든 실제 같은 소리.
    /// 높이를 억지로 바꾸지 않고 ±4% 만 흔들어 같은 소리도 매번 조금씩 다르게
    func say(_ base0: String, gain: Double = -8, head head0: String? = nil) {
        var base = base0, head = head0
        // 0.13.75 테스트 모드: 어떤 소리를 왜(어느 일·동작 중) 냈는지 — 장난감을 물 때 나는 '깽깽' 소리의 출처를 찾으려고
        if ["yip", "whimper", "whine", "bark", "bark_double", "woof", "growl_play"].contains(base0) { dbg("소리 \(base0) · \(String(describing: act)) \(anim.current)") }
        if cat {
            // 고양이 목소리로 바꿔 냄 (짖음·낑낑 → 야옹, 아기 → 가는 울음). 고양이에게 없는 소리(장난 으르렁·하품 소리)는 입 모양만
            if let h = head, ["bark", "bark2", "whine"].contains(h) { head = "meow" }
            guard let v = Dog.catVoice(base0, age: age) else { if let head { anim.overlay(head) }; return }
            base = v
        }
        let bank = SoundBank.shared
        var name = base
        if age < 90, bank.has(base + "_pup") { name = base + "_pup" }
        else if stage == .senior, bank.has(base + "_old") { name = base + "_old" }
        // 0.14.36 (형선님 12/21 6번): 다 큰 팸은 그 종 목소리가 있으면 그것으로 (tools/breed_voices.py — 닥스훈트 굵고 큰 짖음, 샴 길고 거친 야옹,
        // 페르시안 조용하고 짧은 야옹, 벵갈 짧고 밝은 소리·짹짹, 코카 가슴 울림). 아기·노견 소리는 그대로
        else if age >= 90 {
            let plain = base.hasPrefix("cat/") ? String(base.dropFirst(4)) : base
            if bank.has(breed.id + "/" + plain) { name = breed.id + "/" + plain }
        }
        let young = base == "yip" || base == "mewl" || base == "cat/mew" || name.hasSuffix("_pup")
        var sp = !young && age < 90 ? min(1.12, pitch) * Double.random(in: 0.97...1.03, using: &Rng.g) : Double.random(in: 0.96...1.04, using: &Rng.g)
        if cat && stage == .senior { sp *= 0.93 }                   // 늙은 고양이는 조금 낮고 쉰 목소리
        sp *= breed.voice                                            // 품종 목소리 (코카 0.84: 말티즈보다 큰 몸이라 낮게 · 샴 0.94, 0.14.16 Breed.voice)
        // 0.13.64: 소리가 실제로 날 때만 짖는·으르렁 머리 동작 — 동시에 나는 소리 한도에 걸려 소리가 안 나도 입·머리만 움직여,
        // 동작과 소리가 따로 노는 것처럼 보였음
        if let n = bank.play(name, on: mouth, gain: gain, speed: sp) {
            anim.speak(bank.envelope(n), rate: Float(sp))
            if let head { anim.overlay(head) }
        }
    }

    func fx(_ base: String, gain: Double) {
        // 고양이는 헐떡이지 않고 한숨도 거의 쉬지 않음 (만족은 골골송으로 — Dog+Cat)
        if cat && (base == "pant" || base == "sigh") { return }
        // 킁킁은 어디서 불러도 4초에 한 번까지 (여러 곳에서 겹쳐 울려 잡음처럼 들렸음)
        if base == "sniff" { guard s.now > fxGap["sniffAny", default: 0] else { return }; fxGap["sniffAny"] = s.now + 4 }
        let bank = SoundBank.shared
        let name = stage == .senior && bank.has(base + "_old") ? base + "_old" : base
        bank.play(name, on: mouth, gain: gain, speed: Double.random(in: 0.97...1.03, using: &Rng.g))
    }

    func bark() {
        if cat { say("bark", gain: baby ? -14 : -9, head: "meow"); return }
        if baby { say("mewl", gain: -14, head: "whine"); return }
        if age < 56 { say("yip", gain: -8, head: "bark"); return }
        let k = Int.random(in: 0..<3, using: &Rng.g)
        say(k == 0 ? "bark_double" : "bark", gain: -5, head: k == 0 ? "bark2" : "bark")
        if anim.posture == "stand" && !anim.moving && !anim.busy { anim.play("bark_body") }
    }

    /// 혼잣소리: 깨어 있으면 나이·기분·하는 일에 맞춰 이따금 소리를 냄 (0.5.x 는 가만있을 때 거의 조용했음)
    private func chatter() {
        if cat { catChatter(); return }
        guard s.now > nextChat else { return }
        // 0.13.55: 강아지답게 더 자주 — 코카(잘 짖는 활동견) 6~15초, 말티즈 8~20초, 노견 18~35초 (전엔 10~28초에 그마저 곁에 있을 때 위주)
        nextChat = s.now + (baby ? Double.random(in: 6...14, using: &Rng.g) : (stage == .senior ? Double.random(in: 18...35, using: &Rng.g) : Double.random(in: byD(breed.bark, 6, 8)...byD(breed.bark, 15, 20), using: &Rng.g)) * tempo)
        guard act != .sleep, act != .eat, act != .drink, act != .nurse, act != .potty, act != .tug, act != .fall else { return }
        let p = pet
        if baby { say("mewl", gain: -17, head: "whine"); return }
        if p.food < 0.3 || (p.water < 0.3 && age >= 21) || p.love < 0.3 { whine(); return }
        switch act {
        case .fetch, .toy, .zoom: if Float.random(in: 0...1, using: &Rng.g) < by(breed.bark, 0.7, 0.5) { bark() } else { fx("pant", gain: -22) }   // 0.13.55: 놀 때 코카가 더 짖음
        case .greet, .come: say(age < 56 ? "yip" : "woof", gain: -14, head: "bark")
        case .petted, .held: return
        default:
            // 혼잣소리는 '강아지 목소리' 위주로 (0.10.9): 0.10.8 까지 킁킁·숨·머리 털기 같은 효과음이 절반 넘게 차지해
            // 무슨 소리인지 알 수 없었음. 곁에 있으면 반가운 짧은 소리·관심 끄는 가는 소리, 졸리면 하품, 누워 있으면 한숨
            let near = simd_distance(pos, s.userPos) < 2.2
            let lying = anim.posture == "down" || anim.posture == "rest" || anim.posture == "side" || anim.posture == "curl"
            let r = Float.random(in: 0...1, using: &Rng.g)
            // 0.13.55: 떨어져 있어도 짖음 — 밖에서 난 소리·움직임에 귀를 세우고 짖기(경계), 놀자고 짖기
            if !near && !lying && r < by(breed.bark, 0.55, 0.45) {
                anim.overlay("ear_perk")
                if Float.random(in: 0...1, using: &Rng.g) < 0.6 { bark() } else { say(age < 56 ? "yip" : "woof", gain: -12, head: "bark") }
                return
            }
            if near && p.mood > 0.45 && r < 0.45 { if Float.random(in: 0...1, using: &Rng.g) < by(breed.bark, 0.5, 0.3) { bark() } else { say(age < 56 ? "yip" : "woof", gain: -14, head: "bark") } }
            else if near && r < 0.7 { say(p.love < 0.5 ? "whine" : "whimper", gain: -20, head: p.love < 0.5 ? "whine" : nil) }
            else if p.energy < 0.5 && !lying { say("yawn", gain: -18, head: "yawn") }
            else if lying { fx("sigh", gain: -20) }
            else if r < 0.85 { say(age < 56 ? "yip" : "woof", gain: -18, head: "bark") }
        }
    }

    private func whine() {
        if baby { say("mewl", gain: -14, head: "whine") } else { say("whine", gain: -12, head: "whine") }
    }

    /// 창·문 앞 구경 자리 (0.12.7): 창 가운데에서 30cm~1m, '내가 있는 쪽'의 갈 수 있는 바닥 중 가장 가까운 곳, 지금 자리에서 길이 있어야 함.
    /// 0.12.6 까지: 창 가운데에서 가장 가까운 바닥 칸으로 가서, 유리 너머(베란다) 바닥이 보이면 그쪽으로 넘어가 버릴 수 있었음
    func watchSpot(_ w: SIMD3<Float>) -> SIMD2<Float>? {
        let nav = s.room.nav
        let wc = SIMD2<Float>(w.x, w.z), u = SIMD2<Float>(s.userPos.x, s.userPos.z)
        var toU = u - wc
        let lu = simd_length(toU)
        guard lu > 0.3 else { return nil }
        toU /= lu
        var best: SIMD2<Float>?
        var r: Float = 0.3
        while r <= 1.0 && best == nil {
            var bd: Float = -2
            for k in 0..<24 {
                let a = Float(k) / 24 * 2 * .pi
                let dir = SIMD2<Float>(cos(a), sin(a))
                let c = simd_dot(dir, toU)
                guard c > 0.2, nav.walkable(wc.x + dir.x * r, wc.y + dir.y * r) else { continue }
                if c > bd { bd = c; best = wc + dir * r }
            }
            r += 0.1
        }
        guard let b = best, nav.open || nav.path(from: xz, to: b) != nil else { return nil }
        return b
    }

    // MARK: 이동
    private func gaitName(_ level: Int) -> String {
        if cat { return catGait(level) }
        switch stage {
        case .neonatal: return "crawl"
        case .transitional: return age < 17 ? "crawl" : "army"
        // 0.13.35: 어린 강아지가 조금만 빨리 가도(1단) 두 뒷발을 함께 차는 '바운드'로 가 늘 깡충깡충 뛰는 것처럼 보였음 →
        // 1단은 종종걸음(신나면 껑충), 바운드는 가장 빠를 때(2단)만 — 고양이와 같은 나눔
        case .social: return age < 35 ? "toddle" : (level >= 2 ? "bound" : (level == 1 ? (prancy ? "prance" : "trot") : "walk"))
        case .senior: return level >= 1 ? "walk" : (sniffy ? "walk_sniff" : "walk_senior")
        default:
            if pet.health < 0.4 { return "walk" }
            if level == 0 && sniffy { return "walk_sniff" }
            if level == 1 && prancy && stage != .mature { return "prance" }
            return level >= 2 ? "run" : (level == 1 ? "trot" : "walk")
        }
    }

    // MARK: 온 길 (0.12.7)
    /// 걸어온 자리 (15cm 마다, 최근 약 45m). 길찾기 칸이 바뀌어(유리창·문틈 둘레 그물이 나중에 채워짐 등) 지금 자리에서 길을 못 찾으면
    /// 온 길을 되짚어 길이 이어지는 곳까지 돌아간 뒤 거기서 감. 0.12.6 까지: 베란다 쪽 큰 창 너머로 넘어간 팸이 길을 못 찾아
    /// 불러도·손뼉 쳐도 오지 못했음 (가까이 가서 불러야 넘어옴)
    private var crumbs: [SIMD2<Float>] = []
    private var crumbTail = Int.max
    /// 지금 따라가는 길의 앞부분이 '온 길 되짚기'인지 (그 동안은 길찾기 칸이 막혀 있어도 감 — 실제로 지나온 자리라서)
    private var retracing: Bool { path.count > crumbTail }

    private func dropCrumb() {
        guard !retracing, act != .held, act != .fall, act != .perch, onPerch == nil else { return }
        if let l = crumbs.last, simd_distance(l, xz) < 0.15 { return }
        // 0.13.80: 자국이 끊긴 곳(가구에 뛰어올랐다 반대편으로 내려옴·옮겨짐 — 45cm 넘게 떨어짐)에선 새로 시작. 전엔 오르기 전 자국과 내려온 뒤
        // 자국이 바로 이어져, 온 길 되짚기가 그 둘 사이를 곧게(가구를 가로질러) 걸어 가구 속을 바닥에서 천천히 지나갔음
        if let l = crumbs.last, simd_distance(l, xz) > 0.45 { crumbs.removeAll() }
        crumbs.append(xz)
        if crumbs.count > 300 { crumbs.removeFirst(crumbs.count - 300) }
    }

    /// 온 길을 거꾸로 따라가다 목표까지 길이 이어지는 첫 자리를 찾음 (길찾기 8번까지). 아는 바닥 밖이면 온 길 끝까지 되짚음
    private func retrace(to t: SIMD2<Float>) -> (path: [SIMD2<Float>], tail: Int)? {
        let nav = s.room.nav
        var i = crumbs.count - 1
        while i > 0 && simd_distance(crumbs[i], xz) < 0.2 { i -= 1 }
        guard i >= 1 else { return nil }
        var j = i, checks = 0
        while j >= 0 && checks < 8 {
            if let p = nav.path(from: crumbs[j], to: t) {
                let back = Array(crumbs[j...i].reversed())
                crumbs.removeSubrange(j...)                         // 되짚을 길은 지움 (돌아가며 다시 쌓지 않음)
                return (back + p, p.count)
            }
            checks += 1
            j -= 4
        }
        guard nav.nearest(xz.x, xz.y, r: 6) == nil else { return nil }
        let back = Array(crumbs[0...i].reversed())
        crumbs.removeAll()
        return (back, 0)
    }

    /// 가상 세계(저장 공간만 따르는 동안)의 가구·벽 칸인지 (0.13.80) — 온 길 되짚기도 여긴 지나지 않음 (보이는 세계 = 저장 공간)
    private func inSavedFurniture(_ q: SIMD2<Float>) -> Bool {
        let nav = s.room.nav
        guard nav.savedOnly, let m = nav.mask else { return false }
        return !m.ok(q.x, q.y)
    }

    /// 온 길을 되짚어 목표까지 갈 수 있나 (자국은 지우지 않음) — 탐험의 '문 앞에서 기다리기'는 이것도 안 될 때만 (0.13.53)
    private func canRetrace(to t: SIMD2<Float>) -> Bool {
        let nav = s.room.nav
        var i = crumbs.count - 1
        while i > 0 && simd_distance(crumbs[i], xz) < 0.2 { i -= 1 }
        guard i >= 1 else { return false }
        var j = i, checks = 0
        while j >= 0 && checks < 8 {
            if nav.path(from: crumbs[j], to: t) != nil { return true }
            checks += 1
            j -= 4
        }
        return false
    }

    /// 지금 막힌 칸(가구 둘레·가구 속)에 서 있을 때 허락하는 걸음 (0.13.55): 가장 가까운 걸을 수 있는 칸 쪽으로 다가가는 걸음만.
    /// 전엔 '지금 칸이 막혔으면 어느 걸음이든' 허락해, 가구 가장자리에 한 번 닿으면 그대로 가구를 가로질러 지나가거나(소파 스툴 통과)
    /// 가구 사이·속으로 들어가 묻혔음
    private func escapes(_ np: SIMD2<Float>) -> Bool {
        let nav = s.room.nav
        guard !nav.walkable(pos.x, pos.z) else { return false }
        guard let c = nav.nearest(pos.x, pos.z, r: 15) else { return true }
        let e = nav.center(c)
        return simd_distance(np, e) < simd_distance(xz, e) - 1e-4
    }

    private func stopMoving() {
        if anim.moving { anim.setGait(nil) }
        path.removeAll()
        pivoting = false
        pathGoal = SIMD2<Float>(9e9, 9e9)
    }

    /// target 으로 감. 반환: 0 가는 중, 1 닿음, -1 못 감
    /// 가지 못한 일 기억 (0.12.2): 같은 일이 30초 안에 두 번 막히면 20초 동안 스스로는 다시 고르지 않음.
    /// 0.12.1 까지: 사람·다른 팸·그릇 둘레에 막혀 '다가가기 → 막힘 → 1~2초 쉼 → 또 다가가기'를 제자리에서 수십 번 되풀이했음
    private var failN: [Act: (n: Int, at: Double)] = [:]
    private var blockedUntil: [Act: Double] = [:]
    private var thinking = false

    /// 바닥에 놓인, 비켜 가야 하는 물건 (0.13.45 — 한 규칙): 모래 화장실(벽 7.5~11cm)·둥근 잠자리(쿠션 둘레 10cm).
    /// 강아지·고양이 모두, 모든 걸음(길찾기 걸음·줄 산책·물고 당기기·기기·덮치기)이 같은 둘레를 비켜 감 — 가려는 곳이 그 안이거나 이미 안에 있을 때만 들어감.
    /// 0.13.44 까지는 길찾기에만 넣어, 강아지가 줄 산책·당기기·덮치기로 움직일 땐 화장실을 그대로 뚫고 지나갔음 (고양이는 주로 길찾기로 다녀 피함).
    /// 둘레 = 물건 반 대각선 + 몸 반 폭 (큰 팸일수록 넓게)
    private func fixedRings(goal t: SIMD2<Float>) -> [(c: SIMD2<Float>, r: Float)] {
        var out: [(c: SIMD2<Float>, r: Float)] = []
        if s.walkWorld?.hidesReal == true { return out }          // VR: 방 물건은 안 보이니 비켜 가지도 않음 (0.13.46)
        for b in s.props where (b.base == "litterbox" || b.base == "bed") && b.heldBy == nil {
            let c = SIMD2<Float>(b.pos.x, b.pos.z)
            let r: Float = b.base == "litterbox" ? 0.22 + 0.06 * g : 0.28 + 0.05 * g
            if simd_distance(xz, c) > r + 0.03 && simd_distance(t, c) > r + 0.01 { out.append((c: c, r: r)) }
        }
        return out
    }
    private func intoFixed(_ np: SIMD2<Float>, goal: SIMD2<Float>) -> Bool {
        if fixedRings(goal: goal).contains(where: { simd_distance(np, $0.c) < $0.r }) { return true }
        // 0.13.86: 모든 바닥 물건의 실제 모양(정의서 Specs 조각 — Fit.overlap)과 몸 — 더 깊이 들어가는 걸음은 안 디딤 (빠져나오는 걸음은 됨)
        // 0.13.88: 들어가는 걸음만 막음 — 이미 몸이 걸쳐 있으면(돌다가 걸침·물건을 몸 위에 놓음) 막지 않고 clearBody 가 밀어냄.
        // 전엔 걸친 채로 '더 깊이 들어가는' 걸음을 다 막아, 터널 벽에 걸친 타샤가 어느 쪽으로도 못 나가고 갇혀 꼼지락거렸음
        let a = solidScan(at: xz, yaw: yaw, goal: goal).pen
        // 0.14.66: 좁은 틈 길에선 걸친 채로 더 깊이 들어가는 걸음은 안 디딤 (나오는 걸음은 됨) — 틈에선 몸을 돌리다 살짝 걸치기 쉬운데, 그때부터
        // 막지 않으면 물건을 그대로 뚫고 지나감 (앱 안 시험: 쿤스 21~26cm)
        if a > 0.003 { return pathPad != nil && solidScan(at: np, yaw: yaw, goal: goal).pen > a + 0.0001 }
        return solidScan(at: np, yaw: yaw, goal: goal).pen > 0.003
    }
    /// 물건 모양에 막힌 걸음을 그 면을 따라 미끄러지는 걸음으로 (0.13.88) — 막히면 멈춰 0.35초 쉬고 다시 찾기를 되풀이해(세 번 움찔)
    /// 살림 곁에서 렉 걸린 듯 보였음. 막는 면의 바깥쪽(밀어낼 쪽)을 빼고 남은 쪽으로 걸음
    private func slideAlongSolid(_ dir: SIMD2<Float>, _ step: Float, goal: SIMD2<Float>) -> SIMD2<Float>? {
        let np = xz + dir * step
        let push = solidScan(at: np, yaw: yaw, goal: goal).push
        guard simd_length(push) > 1e-5 else { return nil }
        let n = simd_normalize(push)
        var tdir = dir - n * simd_dot(dir, n)
        guard simd_length(tdir) > 0.25 else { return nil }          // 거의 정면으로 막힘 — 길을 다시 찾음
        tdir = simd_normalize(tdir)
        let q = xz + tdir * step
        if intoFixed(q, goal: goal) { return nil }
        let nav = s.room.nav
        if nav.ready && !nav.open && !nav.walkable(q.x, q.y) { return nil }
        return q
    }

    /// 지금 이 물건과는 몸이 닿아도 되는지 (쓰는 중) — clearBody·걸음·누울 자리 모두 같은 규칙 (0.13.86)
    private func solidFree(_ p: Prop) -> Bool {
        let c = SIMD2<Float>(p.pos.x, p.pos.z)
        switch p.base {
        case "bowl_food", "bowl_water", "fountain": return (act == .eat || act == .drink) && p === target       // 입을 그릇 위로 (mealStep 이 자리 잡음)
        case "bed":
            let inBed = { (q: Prop?) -> Bool in q.map { simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), c) < 0.30 } ?? false }
            return act == .sleep || simd_distance(xz, c) < 0.30 || simd_distance(spot, c) < 0.30 || target === p || inBed(target) || inBed(pickTarget)
        case "litterbox":
            let l = p.entity.convert(position: SIMD3<Float>(xz.x, p.pos.y, xz.y), from: nil)
            return (act == .potty && target === p) || (abs(l.x) < 0.23 && abs(l.z) < 0.18)
        case "steps", "cattower", "hammock": return onPerch != nil || (act == .perch && ![0, 1, 2].contains(phase))     // 올라 있거나 뛰는 중
        // 0.13.96: 장난감 바구니는 늘 막음 — 전엔 고르는 동안 바구니 전체를 봐 줘 몸이 벽을 뚫고 들어갔음 (고개만 넘김 — Fit.boxReach 자리)
        case "catwheel": return act == .scratch && target === p && phase >= 2     // 올라타는 중·타는 중 (0.13.93)
        case "tunnel", "house": return act == .scratch && target === p      // 드나드는 중 (길은 tunnelStep·houseStep 이 축을 따라)
        default: return false
        }
    }

    /// 이 팸의 몸 치수 (정의서 PetBody — 물건 검사와 같은 값)
    var petBody: PetBody {
        // 0.14.33 아기 몸 비율 (PetBody.Shape) — 나이(날)가 바뀔 때만 다시 잼
        let day = Int(age)
        if shapeDay != day { shapeDay = day; bodyShape = anim.D.babyShape(age: Float(age)) }
        var b = PetBody(cat: cat, cocker: cocker, g: g)
        b.k = bodyShape
        return b
    }
    private var shapeDay = -1
    private var bodyShape = PetBody.Shape()
    /// 바닥 물건 중 지금 몸이 닿으면 안 되는 것들의 정의서 (q 둘레)
    private func solidItems(near q: SIMD2<Float>, goal: SIMD2<Float>? = nil) -> [Placed] {
        var out: [Placed] = []
        let b = petBody
        for p in s.props where p.heldBy == nil && !p.inMouth && p.kind != .toy && p.kind != .tool {
            guard var pl = p.placed, !pl.spec.blocks.isEmpty, !solidFree(p) else { continue }
            if simd_distance(pl.o, q) > 1.6 { continue }
            // 지금 쓰려는 물건 곁으로 다가가는 걸음: 머리가 위로 넘어가는 낮은 조각(그릇 테·바구니 벽)은 봐 줌 — 높은 벽·기둥은 늘 막음
            // 0.13.96: 먹고 마시는 그릇만 (입을 그릇 위로) — 전엔 바구니 벽도 봐 줘 몸이 바구니 안으로 들어갔음
            if let gq = goal, p === target || p === pickTarget, pl.spec.feedRim != nil {
                let dg = gq - pl.o
                if simd_length(dg) < 0.01 || simd_length(dg) < Fit.edge(pl, dg) + b.nose + 0.06 {
                    var sp = pl.spec
                    sp.blocks = sp.blocks.filter { $0.y1 >= 0.75 * b.height }
                    pl.spec = sp
                }
            }
            out.append(pl)
        }
        return out
    }
    /// 몸이 물건 조각에 들어간 깊이의 합과 밀어낼 쪽 — 정의서의 공통 규칙(Fit.overlap) 그대로 (0.13.90)
    private func solidScan(at q: SIMD2<Float>, yaw y: Float, wide: Bool = false, goal: SIMD2<Float>? = nil) -> (pen: Float, push: SIMD2<Float>) {
        guard s.walkWorld?.hidesReal != true else { return (0, .zero) }
        let lying = wide || ["side", "belly", "curl", "down", "rest", "sleep"].contains(anim.posture)
        return Fit.overlap(petBody, Fit.Pose(at: q, yaw: y, footY: pos.y, lying: lying), solidItems(near: q, goal: goal))
    }
    /// 이 자리·방향으로 누워도 물건과 겹치지 않는지 (0.13.86)
    private func roomToLie() -> Bool { solidScan(at: xz, yaw: yaw, wide: true).pen < 0.01 }

    // MARK: 0.14.33 누울 자리 (형선님 12/21 3번)
    private var lyingClipMemo: [String: Bool] = [:]
    private var lieEscape: SIMD2<Float>?
    private var lieGoal: SIMD2<Float>?
    private var lieBlockAt: Double = -99
    /// 이 동작(자세)이 누운 몸인지 — 동작 한가운데 엉덩이(몸 뿌리)와 가슴이 모두 선 자세보다 5cm 넘게(다 큰 몸 단위) 낮으면 (엎드림·옆으로 누움·식빵·
    /// 웅크림·누워 발 핥기·털 고르기…). 앉기·조르기는 가슴이 높아 아님, 걷는 동작(낮은 포복)은 뺌. 여섯 종 모두 같은 값으로 가름 (tools 로 잰 값:
    /// 누운 자세 엉덩이 −7~−13cm·가슴 −6.7~−13cm, 앉기 가슴 −0.4~−3cm)
    private func lyingClip(_ n: String) -> Bool {
        if let v = lyingClipMemo[n] { return v }
        var v = false
        let D = anim.D
        if let c = D.clips[n], let st = D.clips["stand"], !["jump", "held", "nb", "loco", "turn"].contains(c.tag) {
            let gr = Growth.at(800, D.kind, look: D.look)
            let p = D.sample(c, c.dur * 0.5)
            let chest = D.fk(p, gr).T[J.chest].y - D.fk(D.sample(st, 0), gr).T[J.chest].y
            v = p.root.y < -0.05 && chest < -0.055
        }
        lyingClipMemo[n] = v
        return v
    }
    /// 누울 자리를 볼 때 — 들림·떨어짐·젖 먹기·산책 줄·문 앞, 높은 자리 위(해먹·캣타워), 물건 안에서 쉬는 일(하우스·터널·캣휠 등)은 그 일이 자리를 맞춤.
    /// 시킨 재주(엎드려·기어 등)도 뺌 — 재주가 자리를 봄(0.14.23 기어: 앞이 막히면 트인 쪽으로 돌아 김). 시뮬레이션 첫 판에서 코카가 상자 앞에서
    /// '기어'를 받고 엎드리려다 이 검사에 막혀 딴 데로 걸어가 재주를 못 함 (testTricksAllBreeds '기어(앞 막힘)')
    private var mayCheckLie: Bool {
        onPerch == nil && !baby && ![Act.held, .fall, .nurse, .heel, .gate, .perch, .scratch, .trick].contains(act)
            && !(act == .ask && phase >= 20)          // 0.14.62: 말로 시킨 재주는 .ask 20 — 여기 빠져 있어, 트인 쪽으로 돌아선 코카가 엎드리지 못해 기지 않았음 (420 전체 시험)
            && s.walkWorld?.hidesReal != true
    }
    /// 누우려는데 자리가 없음: 가까운(몸 크기 비례 40cm 안) 누워도 닿지 않는 자리를 찾아 다음 화면에 그리로 옮겨 감. 15초 안에 또 막히면 선 채로 둠
    private func lieBlocked(_ n: String) {
        dbg("누울 자리 없음 — \(n) 안 함")
        s.simLog?.append("\(pet.name) 누울 자리 없음 \(n) · \(String(describing: act))")
        guard s.now - lieBlockAt > 15 else { return }
        lieBlockAt = s.now
        lieEscape = freeSpot(wide: true)
    }
    /// 가까운(몸 크기 비례 42cm 안) 걸을 수 있고 몸(wide: 누운 몸)이 물건에 닿지 않는 자리
    private func freeSpot(wide: Bool) -> SIMD2<Float>? {
        let nav = s.room.nav
        for d in Swift.stride(from: Float(0.06), through: 0.42, by: 0.06) {
            for k in 0..<12 {
                let a = yaw + Float(k) * .pi / 6
                let q = xz + SIMD2<Float>(sin(a), cos(a)) * d * max(0.6, g)
                if nav.ready && !nav.open && !nav.walkable(q.x, q.y) { continue }
                if intoUser(q) || intoPack(q) { continue }
                if solidScan(at: q, yaw: yaw, wide: wide).pen < 0.004 { return q }
            }
        }
        return nil
    }
    /// 0.14.34 서 있거나 앉은 채 물건 속에 몸이 든 때 (형선님 12/21 기록 4번: 앉기·선 채 묻힘 — 시뮬레이션 다시 돌리기 07 에서 깨몽이 분수 속 14cm 에
    /// 선 채로 몇 초씩 그대로 있었음, #63 부터 판마다): 할 일 없이 서 있을 때(멍때림·지켜봄) 1초마다 몸을 보고, 3cm 넘게 들어 있으면 가까운 빈자리로 걸어 나감.
    /// 먹기·마시기·물건 안에서 하는 일·높은 자리 위는 그 일이 자리를 맞추므로 보지 않음
    private var outCheckAt: Double = 0
    private func standOutOfItems() {
        guard s.now > outCheckAt, mayCheckLie, act == .idle || act == .watch, lieGoal == nil, !anim.busy else { return }
        outCheckAt = s.now + 1
        guard solidScan(at: xz, yaw: yaw).pen > 0.03, let q = freeSpot(wide: false) else { return }
        s.simLog?.append("\(pet.name) 물건 속에 서 있어 비켜 섬 · \(anim.posture)")
        dbg("물건 속에 서 있음 — 비켜 섬")
        begin(.wander); lieGoal = q
    }
    /// 0.14.93 팸이 있는 자리에 바닥 물건을 놓거나 낮게 들고 있을 때 걸어서 비켜섬 (시험에서 계단을 팸 뒷발 위에 놓자 묻힘 — 앱도 같은 길).
    /// 전엔 멍하니 서 있을 때만 1초 안에 비켰고, 자거나 누워 있거나 놀던 팸은 물건 속에 그대로 있었음. 놓은 자리는 바꾸지 않음(놓는 사람 마음).
    /// 손에 든 것은 낮게(30cm 아래) 멈춰 있을 때만(0.6초 동안 0.2m/s 아래) 그 자리 바닥에 놓인 것처럼 봄 — 들고 지나가기만 하는 것엔 안 비키고 자던 팸도 안 깸.
    /// 자리를 차지하는 바닥 물건만: 간식·장난감·빗·봉지는 kind 가 달라 여기 안 옴. 그릇은 밥 주려고 드는 것이라 든 동안엔 안 비키고, 몸 한가운데 놓였을 때만 비킴
    static var stepAsideOn = true           // 견줌 시험(testDropOnPet) 통과: 물건 속에 남은 팸 42 → 0번
    private var asideNext: Double = 0, asideN = 0, asideFast = false, asideSeen: [String: SIMD3<Float>] = [:]
    private func stepAside() {
        guard Dog.stepAsideOn, s.now > asideNext, mayCheckLie, !touching, lieGoal == nil, let fy = s.room.floorY else { return }
        asideNext = s.now + 0.2
        var near: [Placed] = [], held = false, seen: [String: SIMD3<Float>] = [:]
        for p in s.props where p.kind == .fixed && !solidFree(p) {
            let bowl = ["bowl_food", "bowl_water", "fountain"].contains(p.base)
            if p.heldBy != nil {
                seen[p.uid] = p.pos
                guard !bowl, let was = asideSeen[p.uid], simd_distance(was, p.pos) < 0.04 else { continue }
            } else if bowl && simd_distance(SIMD2<Float>(p.pos.x, p.pos.z), xz) > 0.10 * g { continue }
            guard p.heldBy != nil || s.now - p.droppedAt < 4, var pl = p.placed, !pl.spec.blocks.isEmpty, simd_distance(pl.o, xz) < 1.4 else { continue }
            if p.heldBy != nil {
                if p.pos.y - fy > 0.30 { continue }
                pl.y = pos.y
            }
            let lying = ["side", "belly", "curl", "down", "rest", "sleep"].contains(anim.posture)
            guard Fit.overlap(petBody, Fit.Pose(at: xz, yaw: yaw, footY: pos.y, lying: lying), [pl]).pen > 0.01 else { continue }
            near.append(pl)
            if p.heldBy != nil { held = true }
        }
        asideSeen = seen
        guard !near.isEmpty else { asideN = 0; return }
        asideN += 1
        if (held || (anim.busy && act != .sleep)) && asideN < 3 { return }
        guard let q = asideSpot(near) else { return }
        asideN = 0; asideNext = s.now + 1.5
        s.simLog?.append("\(pet.name) 물건 자리에서 비켜섬 (\(held ? "든 것" : "놓은 것")) · \(String(describing: act)) \(anim.posture)")
        dbg("물건 자리에서 비켜섬")
        if anim.busy { anim.stop() }          // 자는 자세·털 고르기처럼 이어지는 동작을 끝내고 일어남
        begin(.wander); lieGoal = q; asideFast = !held && stage != .senior && pet.ill.isEmpty
    }
    /// 못 걷는 갓난 새끼의 몸이 이 자리에 놓인 물건에 닿는지 (PlaySession.clearOfBabies — 새끼는 못 비키니 물건을 곁에 놓음)
    func babyUnder(_ pl: Placed) -> Bool {
        guard baby, entity.isEnabled, act != .held, onPerch == nil else { return false }
        return Fit.overlap(petBody, Fit.Pose(at: xz, yaw: yaw, footY: pos.y, lying: true), [pl]).pen > 0.005
    }
    /// 그 물건들과 다른 물건에 몸이 안 닿는 가장 가까운 자리 (걸어간 방향 그대로 섬)
    private func asideSpot(_ new: [Placed]) -> SIMD2<Float>? {
        let nav = s.room.nav, b = petBody
        for d in Swift.stride(from: Float(0.10), through: 1.0, by: 0.08) {
            for k in 0..<16 {
                // 앞쪽부터 좌우로 번갈아 (되도록 덜 돌고 나섬)
                let a = yaw + Float((k + 1) / 2) * (k % 2 == 0 ? 1 : -1) * .pi / 8
                let u = SIMD2<Float>(sin(a), cos(a)), q = xz + u * d
                if nav.ready && !nav.open && !nav.walkable(q.x, q.y) { continue }
                if intoUser(q) || intoPack(q) { continue }
                let all = new + solidItems(near: q)
                // 걸음은 4cm 앞에서 '닿음' — 거기 서도 안 닿아야 함
                if Fit.overlap(b, Fit.Pose(at: q - u * 0.05, yaw: a, footY: pos.y), all).pen > 0.002 { continue }
                return q
            }
        }
        return nil
    }

    /// 시험용: 네 발바닥 자리(cm)·높이와 그 밑 면 높이
    var simPaws: String { pawNow.map { String(format: "%.0f,%.0f/%.1f-%.1f", $0.x * 100, $0.z * 100, $0.y * 100, supportY($0.x, $0.z) * 100) }.joined(separator: " ") }
    /// 시험용: 지금 네 발바닥이 그 자리 면(바닥·물건 윗면) 밑으로 든 깊이 가운데 가장 깊은 것
    var simPawDeep: Float { pawNow.map { max(0, supportY($0.x, $0.z) - $0.y) }.max() ?? 0 }
    private(set) var ruleN = 0             // 시험용: 0.14.71 규칙(noWayRest)이 쓰인 번 수

    private func travel(_ dt: Float, to t0: SIMD2<Float>, reach: Float, fast: Int) -> Int {
        let tz = xz
        defer { travMoved += simd_distance(xz, tz) }
        travWhy = "걷는중"
        let walking0 = walkingBy, yaw00 = yaw, step0 = anim.moving
        wsRub = false
        var r = travelCore(dt, to: t0, reach: reach, fast: fast)
        defer { if Dog.simWhy { countWalk(r, walking0, step0, simd_distance(xz, tz), abs(Q.adiff(yaw, yaw00)), dt) } }
        lastTravR = r
        if r == 0 && jammed {
            dbg("길: 몸이 끼어 못 감")
            jamSince = s.now; jamLast = -9
            stopMoving(); r = -1
        }
        // 0.13.98 못 다가감 지킴이 (모든 걸음 공통): 같은 목표로 3.5초 동안 4cm 도 못 다가갔고 실제로 걸은 길도 25cm 가 안 되면(제자리에서
        // 걷다 서다·돌다 막힘) 그 목표는 못 감(-1) — 부른 쪽이 다른 자리·다른 일을 고름. 전엔 길은 있다고 보는데 실제 방(탁자 다리·벽)이나
        // 물건에 막히면 '가는 중'(0)만 돌려, 바구니·계단 앞에서 렉 걸린 듯한 걸음을 몇 초~몇십 초 되풀이했음
        let dGoal = simd_distance(xz, t0)
        if simd_distance(t0, travGoal) > 0.05 || s.now - travSeen > 0.5 { travGoal = t0; travBest = dGoal; travBestAt = s.now; travWalked = 0 }
        travSeen = s.now
        travWalked += simd_distance(xz, travLast); travLast = xz
        if dGoal < travBest - 0.04 { travBest = dGoal; travBestAt = s.now; travWalked = 0 }
        if r == 0 && s.now - travBestAt > 3.5 && travWalked < 0.25 {
            dbg("길: 3.5초 못 다가감")
            travBestAt = s.now; travWalked = 0
            stopMoving()
            r = -1
            if travWhy == "걷는중" { travWhy = "3.5초 못 다가감" }
        }
        if r == -1 {
            blockedLog.append(s.now)
            let now = s.now
            var f = failN[act] ?? (n: 0, at: now)
            if now - f.at > 30 { f = (n: 0, at: now) }
            f.n += 1; f.at = now
            failN[act] = f
            if f.n >= 2 { blockedUntil[act] = now + 20; failN[act] = nil }
        } else if r == 1 { failN[act] = nil }
        return r
    }

    private func countWalk(_ r: Int, _ was: Bool, _ step0: Bool, _ moved: Float, _ turned: Float, _ dt: Float) {
        let now = walkingBy
        walkStat.m += moved
        if now { walkStat.walkT += dt; walkStat.turn += turned }
        if wsRub { walkStat.rub += dt }
        if was || now { wsRun += moved }
        if r != 0 { fz = nil; fzRun = 0 }
        else if anim.moving {
            if !step0, let z = fz { if s.now - z.at < 2 && s.now > z.at { walkStat.froze[z.why, default: 0] += 1; walkStat.frozeT += Float(s.now - z.at) }; fz = nil }
            fzRun += moved
        } else if step0 { if fzRun > 0.08 { fz = (s.now, travWhy) }; fzRun = 0 }
        if r == 1 { walkStat.arrive += 1; wsRun = 0; wsStop = nil; return }
        if now, let w = wsStop, w.at == s.now { walkStat.stop[w.why, default: 1] -= 1; wsStop = nil }      // 같은 화면에서 다른 자리로 이어 걸음 — 선 것이 아님
        if now, let w = wsStop, wsRun > 0.03 { if s.now - w.at < 2 { walkStat.twitch[w.why, default: 0] += 1; if w.why == "제자리 돎" || w.why == "돌아 나섬" { walkStat.turned.append(w.why) } }; wsStop = nil }
        guard was, !now else { return }
        if wsRun > 0.08 { walkStat.stop[travWhy, default: 0] += 1; wsStop = (s.now, travWhy) }
        wsRun = 0
    }

    // MARK: 0.14.85 걸으며 앞 보기
    /// 비켜 가야 할 다른 팸들의 몸 (걸음을 막는 몸 — intoPack 과 같은 모양) + 걷는 빠르기
    private func movers() -> [WalkAhead.Mover] {
        others.compactMap { o in
            if act == .social && mate === o { return nil }
            if o.act == .fall || (o.act == .held && !heldInMyWay(o)) { return nil }
            let c = o.capsule()
            return WalkAhead.Mover(a: c.0, b: c.1, w: c.2, v: o.walkingBy ? SIMD2<Float>(sin(o.yaw), cos(o.yaw)) * abs(o.anim.speed) : .zero)
        }
    }
    private var walkVel: SIMD2<Float> { SIMD2<Float>(sin(yaw), cos(yaw)) * (walkingBy ? abs(anim.speed) : 0) }
    /// 길찾기에 넣을 다른 팸 둘레 (몸 모양 + 내 반폭 + 여유 margin)
    /// 앞 보기가 보는 몸: 다른 팸 + (aheadEase) 사람 몸을 걷는 빠르기째, 제자리에서 도는 팸은 몸이 쓸고 갈 둥근 자리
    private func aheadMovers() -> [WalkAhead.Mover] {
        var ms = movers()
        guard Dog.aheadEase else { return ms }
        for o in others where o.anim.gait?.hasPrefix("pivot") == true && !(act == .social && mate === o) {
            let c = o.capsule(), m = (c.0 + c.1) / 2
            ms.append(WalkAhead.Mover(a: m, b: m, w: 0.17 * o.size, v: .zero))
        }
        if simd_length(s.userVel) > 0.05 {
            for c in s.userCaps { ms.append(WalkAhead.Mover(a: c.a, b: c.b, w: c.r, v: s.userVel)) }
        }
        return ms
    }
    private func aheadRings(_ margin: Float) -> [(c: SIMD2<Float>, r: Float)] {
        let v = walkVel
        return aheadMovers().flatMap { WalkAhead.circles($0, me: xz, vel: v, half: 0.06 * size + margin) }
    }
    /// 사람 몸 둘레도 걸음을 막는 몸 폭(bodyPts)만큼 — 전엔 뿌리 + 5cm 라 길은 있는데 옆구리가 닿아 '사람에 막힘'으로 섰음
    private func wideBody(_ list: [(c: SIMD2<Float>, r: Float)]) -> [(c: SIMD2<Float>, r: Float)] {
        let w = max(0, 0.055 * g + 0.028 - 0.05)
        return list.map { (e: (c: SIMD2<Float>, r: Float)) -> (c: SIMD2<Float>, r: Float) in (c: e.c, r: max(e.r, min(e.r + w, simd_distance(xz, e.c) - 0.04))) }
    }
    /// 이 길로 가면 처음 막히는 곳
    private func aheadHit(_ p: [SIMD2<Float>]) -> (at: Float, body: Int?)? {
        let nav = s.room.nav, v = max(0.2, abs(anim.speed)), me = xz
        return WalkAhead.blocked(from: me, path: p, look: min(1.6, 0.4 + 1.3 * v), speed: v, half: 0.06 * size + 0.02, movers: aheadMovers()) {
            simd_distance($0, me) < 0.12 || nav.walkable($0.x, $0.y)
        }
    }
    /// 걷는 동안 0.1초마다 가는 길 앞을 봄. 막히면 닿기 전에 새 길로 바꿈 (걸음은 그대로). 돌려주는 값: true 면 다른 자리로 바꿈 (다음 화면에 그리로)
    private func watchAhead(_ t: SIMD2<Float>) -> Bool {
        guard s.now >= aheadAt else { return false }
        aheadAt = s.now + 0.1
        guard let hit = aheadHit(path) else { aheadFail = 0; hitSince = nil; aheadOut = "-"; return false }
        if hitSince == nil { hitSince = (s.now, hit.at); aheadOut = "안 찾음" }
        let ms = aheadMovers()
        let moving = hit.body.map { simd_length(ms[$0].v) > 0.05 } ?? false
        if hit.at < 0.6 { aheadSlow = s.now + 0.4 }
        if Dog.aheadEase && hit.at < 0.5 { easeGoal = max(0.45, hit.at / 0.5); easeUntil = s.now + 0.25 }
        guard s.now >= aheadTryAt else { return false }
        aheadTryAt = s.now + 0.35
        let nav = s.room.nav, ex = nav.extra, bd = nav.body
        nav.body = wideBody(bd)
        nav.extra = ex + aheadRings(0.05) + fixedRings(goal: t)
        var p = nav.path(from: xz, to: t)
        if p == nil {                                       // 넉넉히는 못 지나가면 바짝 (몸에 닿는지는 걸음 고르기가 봄)
            nav.body = bd; nav.extra = ex + aheadRings(0.02) + fixedRings(goal: t)
            p = nav.path(from: xz, to: t)
        }
        nav.extra = ex; nav.body = bd
        walkStat.plans += 1
        if let p {
            let h2 = aheadHit(p)
            if h2 == nil || h2!.at > hit.at + 0.15 {
                path = p; pathGoal = t; crumbTail = Int.max; pathOut = false; repathAt = s.now + 4
                pathShort = simd_distance(p.last ?? t, t) > 0.15
                aheadFail = 0; walkStat.early += 1; aheadOut = "새 길로 바꿈"
                return false
            }
            aheadOut = "나은 길 없음"
            return false
        }
        aheadOut = "길 없음"
        // 길이 정말 없음: 지나가는 팸이면 비킬 때까지 천천히, 멈춰 있는 것이고 그냥 돌아다니는 중이면 닿기 전에 다른 자리로
        aheadFail += 1
        if !moving && aheadFail >= 2 && hit.at < 0.9 {
            aheadFail = 0
            if strolling, let q = otherWander() { reGoalN += 1; walkStat.regoal += 1; spot = q; stuckN = 0; path = []; return true }
        }
        return false
    }
    /// 그냥 돌아다니려고 고른 걸음인지: 그런 걸음을 고르는 곳만 켬 (begin 이 끔) — 밥·물·볼일·부름·잠자리·비켜 서기 등 갈 곳이 있는 걸음은 바꾸지 않음
    private var roaming = false
    /// 정한 볼일 없이 돌아다니는 중 (다른 자리로 바꿔도 되는 걸음)
    private var strolling: Bool { act == .wander && roaming && routine == nil && lieGoal == nil && escapeGoal == nil && !mischiefPad && !mischiefBed && s.explorePid != pid && reGoalN < 3 && onPerch == nil && !baby }
    /// 걸음 고르기에 넣을 내 몸과 걸음
    private func aheadMe() -> WalkAhead.Me {
        let v = max(abs(anim.speed), 0.25 * g)
        let rad: Float = (0.2 + 0.1 * min(1.5, max(0, v / max(0.3, g) - 0.5))) * g
        return WalkAhead.Me(at: xz, yaw: yaw, size: size, v: v, om: min(4.5, max(0.5, v / rad)))
    }
    /// 그 자리·방향으로 t 초 뒤 섰을 때 사람 몸에 더 들어가는지 (사람은 걷던 대로 간다고 봄)
    private func personIn() -> (SIMD2<Float>, Float, Float) -> Bool {
        guard !s.userCaps.isEmpty else { return { _, _, _ in false } }
        let now: Float = userDepth(xz), uv: SIMD2<Float> = s.userVel, room = s, k: Float = g
        return { (q: SIMD2<Float>, y: Float, t: Float) -> Bool in
            let f = SIMD2<Float>(sin(y), cos(y)), c: SIMD2<Float> = q - uv * min(t, 1.5), r: Float = 0.055 * k + 0.008
            var d = room.userDepth(c + f * (0.16 * k), 0.04 * k + 0.006)
            d = max(d, room.userDepth(c + f * (0.06 * k), r))
            d = max(d, room.userDepth(c - f * (0.04 * k), r))
            d = max(d, room.userDepth(c - f * (0.12 * k), r * 0.9))
            return d > 0 && d > now + 0.002
        }
    }
    /// 고른 휘는 길로 12·24cm 갔을 때 물건의 실제 모양에 (지금보다 더) 닿는지
    private func steerIntoSolid(_ t: SIMD2<Float>) -> Bool {
        let m = aheadMe(), w = steerK * m.om, now = solidScan(at: xz, yaw: yaw, goal: t).pen
        var q = xz, y = yaw
        for _ in 0..<2 {
            let dtS = 0.12 / max(0.05, m.v)
            let mid = y + w * dtS * 0.5
            q += SIMD2<Float>(sin(mid), cos(mid)) * 0.12
            y += w * dtS
            if solidScan(at: q, yaw: y, goal: t).pen > max(0.003, now + 0.001) { return true }
        }
        return false
    }
    /// 그쪽을 보고 곧게 나서면 24cm 안에서 물건의 실제 모양에 (지금보다 더) 닿는지 — 갈 수 있는 칸은 비었어도 몸이 물건에 걸리는 쪽이 있음
    private func outIntoSolid(_ y: Float, _ now: Float, _ t: SIMD2<Float>) -> Bool {
        let f = SIMD2<Float>(sin(y), cos(y))
        for k in 0..<4 where solidScan(at: xz + f * (0.03 + 0.07 * Float(k)), yaw: y, goal: t).pen > max(0.003, now + 0.001) { return true }
        return false
    }
    /// 코앞이 막혔을 때: 서서 기다리지 않고 걸음을 이어 트인 쪽으로 돌아 나섬. 트인 쪽이 없거나 한 일에 네 번 넘으면 false (예전처럼 기다림)
    private func turnOut(_ t: SIMD2<Float>) -> Bool {
        guard Dog.aheadOn, outN < 4, s.now >= outTryAt, !baby, stage.rawValue >= Stage.social.rawValue, !retracing, onPerch == nil else { return false }
        let nav = s.room.nav
        var a = path.first ?? t
        if path.count > 1 && simd_distance(a, xz) < 0.1 { a = path[1] }
        let pen0 = solidScan(at: xz, yaw: yaw).pen
        guard let r = WalkAhead.openHeading(aheadMe(), want: atan2(a.x - xz.x, a.y - xz.y), movers: movers(), ok: { nav.walkable($0.x, $0.y) }, person: personIn(),
                                            solid: { self.solidScan(at: self.xz, yaw: $0).pen > max(0.002, pen0 + 0.001) },
                                            out: { (Dog.aheadSolid || Dog.aheadEase) && self.outIntoSolid($0, pen0, t) }) else { outTryAt = s.now + 0.4; return false }
        outYaw = r.yaw; outLeft = r.left; outAt = s.now; outN += 1
        path = []; repathAt = 0
        if Dog.simWhy { walkStat.turnOut += 1 }
        return true
    }
    /// 돌아다니다 갈 길이 막혔을 때: 멈춰 서지 않고 가던 쪽 둘레의 다른 자리로 (길이 이어지는 곳만)
    /// 0.14.100 제자리에서 그쪽으로 돌면 내 몸(엉덩이·머리)이 곁의 팸 몸에 닿는지 — 돌기는 다른 팸을 안 봐서, 도카가 돌아다니려고 돌다 뒤에 엎드린 스타 얼굴에
    /// 엉덩이를 4cm 들이밀었음 (12/20 기기 장면). 비켜 디디지 않고(0.14.62 에서 더 나빴음) 돌아다닐 자리를 처음부터 안 닿는 쪽으로 고르는 데만 씀
    static var turnPackOn = false           // 견줌 시험(testTurnByPack) 통과 전까지 끔
    private func turnHitsPack(_ want: Float) -> Bool {
        let dy = Q.adiff(want, yaw)
        guard Dog.turnPackOn, abs(dy) > 1.4 else { return false }
        let end = want - (dy > 0 ? 0.9 : -0.9), ahead = xz + SIMD2<Float>(sin(want), cos(want)) * (0.08 * g)
        return others.contains { o in
            guard o.act != .held, abs(o.pos.y - pos.y) < 0.15, simd_distance(o.xz, xz) < 0.8 * (g + o.size) else { return false }
            let now = min(0, gap(to: o))
            return min(gap(to: o, yaw: end), gap(to: o, at: ahead, yaw: want)) < now - 0.01
        }
    }
    private func otherWander() -> SIMD2<Float>? {
        let nav = s.room.nav
        let ex = nav.extra, bd = nav.body
        nav.body = wideBody(bd); nav.extra = ex + aheadRings(0.05)
        defer { nav.extra = ex; nav.body = bd }
        var tries = 0
        for i in 0..<14 where tries < 5 {
            guard let q = nav.randomSpot(near: xz, rMin: 0.6, rMax: 2.0) else { return nil }
            if abs(Q.adiff(atan2(q.x - xz.x, q.y - xz.y), yaw)) > 1.35 && i < 5 { continue }           // 가던 쪽 먼저, 없으면 어느 쪽이든
            tries += 1
            guard let p = nav.path(from: xz, to: q), let f = p.first else { continue }
            if turnHitsPack(atan2(f.x - xz.x, f.y - xz.y)) { continue }
            if abs(Q.adiff(atan2(f.x - xz.x, f.y - xz.y), yaw)) < 1.35 || i >= 5 { return q }
        }
        return nil
    }

    private func travelCore(_ dt: Float, to t0: SIMD2<Float>, reach: Float, fast: Int) -> Int {
        // 0.13.81: 이미 들어와 있는 비켜 갈 둘레(가상 산책의 블랭키씨·그 팸 몸)는 지금 거리만큼 줄여서 봄 — 길찾기뿐 아니라 한 걸음씩 디딜 때도.
        // 전엔 길찾기(다른 팸 둘레만 줄임)와 걸음(둘레 그대로)이 엇갈려, 산책을 시작한 자리(소파 곁) 바로 옆에 블랭키씨가 서 있으면
        // 길은 있는데 첫 걸음부터 '갈 수 없는 칸'이라 막혀, 줄을 당겨도·앞에 서도 꼼짝 못 했음 (안아 옮겨야 했음)
        let navX = s.room.nav
        let exSaved = navX.extra
        let me = xz
        // 0.14.66: 좁은 틈 길을 걷는 동안(pathPad)은 걸음마다 보는 여유도 그 길과 같은 몸 폭 여유로
        func mine(_ list: [(c: SIMD2<Float>, r: Float)]) -> [(c: SIMD2<Float>, r: Float)] {
            let tg = outsidePack(outsideUser(t0))
            return list.map { (e: (c: SIMD2<Float>, r: Float)) -> (c: SIMD2<Float>, r: Float) in
                var r = e.r
                let a = simd_distance(me, e.c), b = simd_distance(tg, e.c)
                if a < r { r = max(0, a - 0.04) }
                if b < r { r = max(0, b - 0.03) }
                return (c: e.c, r: r)
            }
        }
        if path.isEmpty { pathPad = nil }
        navX.extra = (pathPad.map { s.navTight($0) } ?? exSaved).map { (e: (c: SIMD2<Float>, r: Float)) -> (c: SIMD2<Float>, r: Float) in
            let d = simd_distance(me, e.c)
            return d < e.r ? (c: e.c, r: max(0, d - 0.04)) : e
        }
        defer { navX.extra = exSaved }
        // 0.13.90: 목표 자리가 물건 둘레 길찾기 원 안이면(물건 곁에 서기·입구 앞) 그 원을 목표까지 줄임 — 원은 몸 반폭 + 걸음 여유라
        // 곁에 설 자리(몸이 물건에 안 묻히는 가장 가까운 자리)가 늘 원 안에 들어, 길이 그 앞에서 끝나 닿지 못하고 맴돌았음.
        // 몸이 실제로 물건에 들어가는지는 걸음마다 Fit.overlap 이 봄
        do {
            let tg = outsidePack(outsideUser(t0))
            navX.extra = navX.extra.map { (e: (c: SIMD2<Float>, r: Float)) -> (c: SIMD2<Float>, r: Float) in
                let d = simd_distance(tg, e.c)
                return d < e.r ? (c: e.c, r: max(0, d - 0.03)) : e
            }
        }
        // 목표가 내 몸 안이면(손에 든 간식·줄·내민 손 등) 몸 바깥 가장 가까운 곳으로 (0.10.9)
        let t = outsidePack(outsideUser(t0))
        let d = simd_distance(xz, t)
        if d <= reach { stopMoving(); return 1 }
        if s.now < packWaitUntil { travWhy = "비켜기다림"; if anim.moving { anim.setGait(nil) }; return 0 }      // 다른 팸에게 길을 비켜 주는 중
        if let ex = houseExit {
            let d = simd_distance(xz, ex)
            if d > 0.05 && act != .held && act != .fall {
                if anim.posture != standName { anim.setPosture(standName); return 0 }
                if !face(SIMD3<Float>(ex.x, pos.y, ex.y), dt, rate: 4) { return 0 }
                if !anim.moving { anim.setGait(gaitName(0)) }
                let st = min(d, abs(anim.speed) * dt)
                pos.x += (ex.x - xz.x) / d * st; pos.z += (ex.y - xz.y) / d * st
                return 0
            }
            houseExit = nil
        }
        if let pc = onPerch {
            // 높은 곳 위에서 다른 데로 가려 할 때 (0.13.32): 꼭 가야 하는 일(볼일·밥·물·산책)이면 내려가고, 그 밖(부름·손뼉·놀이·돌아다니기)은
            // 쉬던 자리를 떠날 만큼 마음이 갈 때만 — 강아지는 유대만큼, 고양이는 더 드물게. 한 번 안 내려가기로 하면 20초는 그대로 (다시 묻지 않음).
            // 0.13.31 은 무엇이든 가려 하면 곧바로 뛰어내려, 손뼉 한 번·다른 팸 건드리기에도 올라가 있던 팸이 모두 내려왔음
            let hi = (cat ? 1.1 : 0.62) * g + 0.25 + (stairDown(pc) != nil ? 0.3 : 0)
            guard !pc.lap && !baby && pos.y - (s.room.floorY ?? pos.y) <= hi, s.now > perchStayUntil else { return -1 }
            let must = [Act.potty, .eat, .drink, .heel].contains(act)
            let want: Float = must ? 1 : (act == .come || act == .greet ? (cat ? 0.15 + 0.3 * pet.bond : 0.3 + 0.45 * pet.bond) : (cat ? 0.25 : 0.4))
            if Float.random(in: 0...1, using: &Rng.g) < want { startDown(toward: t); return 0 }
            perchStayUntil = s.now + 20
            return -1
        }
        if anim.posture != standName { travWhy = "일어남"; anim.setPosture(standName); return 0 }
        if !anim.moving && anim.busy { travWhy = "동작중"; return 0 }
        if hopMove != nil { travWhy = "뛰는중"; return 0 }
        let nav = s.room.nav
        // 다가가지 못하는 채 4초: 포기 (0.10.3 까지: 가구 가장자리에서 길 점을 맴돌거나 막힌 걸음을 되풀이하며
        // 제자리에서 빙글빙글 돌았고, 손뼉 등으로 할 일이 바뀌어야 멈췄음)
        if s.now - travelSeen > 0.5 { bestD = d; bestAt = s.now }   // 동작을 기다리느라 쉰 시간은 세지 않음
        travelSeen = s.now
        if simd_distance(goalRef, t) > 0.2 { goalRef = t; bestD = d; bestAt = s.now }
        if d < bestD - 0.08 { bestD = d; bestAt = s.now }
        if retracing { bestAt = s.now; bestD = d }             // 온 길을 되짚는 동안은 목표와 멀어져도 포기하지 않음
        if s.now - bestAt > 4 { bestAt = s.now; bestD = d; stopMoving(); stuckN = 0; travWhy = "4초 못 다가감"; return -1 }
        let aheadMay = Dog.aheadOn && !baby && stage.rawValue >= Stage.social.rawValue && (!Dog.aheadRoam || (roaming && act == .wander))
        let ahead = aheadMay && !(Dog.aheadSolid && pathPad != nil)
        let planOnly = (Dog.aheadPlan || Dog.aheadEase) && Dog.aheadOn && !aheadMay && !baby && stage.rawValue >= Stage.social.rawValue && onPerch == nil
        let turnsOut = ahead || (planOnly && Dog.aheadEase && pathPad == nil)      // 막히면 발을 디디며 돌아 나설 걸음
        if let oy = outYaw {
            let dy = Q.adiff(oy, yaw)
            if !(aheadMay || (planOnly && Dog.aheadEase)) || abs(dy) < 0.2 || s.now - outAt > 1.6 {
                outYaw = nil; steerAt = 0; steerK = 0
                anim.setGait(gaitName(0)); gaitSwitchAt = s.now; travelLevel = 0
            } else {
                travWhy = "돌아 나섬"
                anim.setGait(outLeft ? "pivot_l" : "pivot_r")
                let r = (anim.pivotRate ?? 0) * dt
                yaw += outLeft == (dy > 0) ? max(-r, min(r, dy)) : (outLeft ? r : -r)
                return 0
            }
        }
        if ahead || planOnly, !path.isEmpty, !retracing, pathPad == nil, !pathOut, walkingBy, nav.ready, watchAhead(t) {
            return 0
        }
        if !retracing && (path.isEmpty || simd_distance(pathGoal, t) > 0.2 || s.now > repathAt) {
            walkStat.plans += 1
            let bodySaved = nav.body
            let sameBody = ahead || planOnly                     // 길을 처음 고를 때도 걸음을 막는 몸 모양으로 (다르면 걷다 찾은 길을 몇 초 뒤 예전 여유로 되돌림)
            if sameBody { nav.body = wideBody(bodySaved) }
            defer { nav.body = bodySaved }
            // 다른 팸 몸은 길찾기에서 비켜 감 (지금 붙어 있는 팸은 빼고 — 시작 자리가 막혀 길을 못 찾지 않게)
            if pathPad != nil { nav.extra = mine(exSaved) }          // 다시 찾을 땐 보통 여유부터
            let saved = nav.extra
            // 0.13.71: 이미 그 팸 둘레 안에 들어와 있으면 둘레를 지금 거리만큼 줄여서라도 넣음 — 전엔 아예 빼서, 바로 곁의 팸을
            // 가로지르는 길이 나왔고 한 걸음 만에 그 팸 몸에 막혀 기다렸다 같은 길을 또 찾기를 되풀이했음(잠자리 곁에서 한참 못 감)
            if sameBody { nav.extra += aheadRings(0.05) }           // 0.14.85: 걸음을 막는 몸 모양 그대로, 닿을 무렵의 자리로
            else {
                for o in others where !(act == .social && mate === o) {
                    let r = min(0.17 * o.size + 0.12 * g, simd_distance(xz, o.xz) - 0.04)
                    if r > 0.06 { nav.extra.append((c: o.xz, r: r)) }
                }
            }
            // 모래 화장실(벽 높이 7.5~11cm)은 비켜 감 — 고양이도 볼일 볼 땐 들어가는 자리(앞 낮은 벽 앞)까지 걸어가 뛰어 들어감 (0.12.8:
            // 0.12.7 까지 고양이는 화장실 한가운데로 그냥 걸어 들어가 벽을 뚫고 지나갔음)
            // 둥근 잠자리(둘레 쿠션 높이 10cm)도 비켜 감 — 그 잠자리로 가거나 이미 안에 있을 때만 들어감 (0.13.10: 길찾기가 잠자리를 몰라
            // 다른 팸이 누워 있는 잠자리를 그대로 겹쳐 지나갔음 — 몸 높이는 뿌리 한 점만 재서 쿠션 둘레를 뚫고 지나감)
            nav.extra += fixedRings(goal: t)
            // 0.14.3: 바로 전(0.6초 안)에 같은 자리에서 같은 목표로 길을 못 찾았으면 다시 찾지 않음 — 길이 없을 때 길찾기는 갈 수 있는 칸을 다
            // 뒤져(최대 3만 칸) 무거운데, 산책 따라가기는 못 감(-1)을 받고도 매 화면 다시 불러 화면마다 다 뒤졌음 (테스트 표시: 산책 중 막힘 수가
            // 화면마다 1씩 늘어 200 넘게, 끊김 18/5초 — 그동안 제자리에 서 있었음 = '렉 걸린 듯')
            let failFresh = s.now - pathFailAt < 0.6 && simd_distance(pathFailFrom, xz) < 0.05 && simd_distance(pathFailTo, t) < 0.2
            var found = nav.ready && !failFresh ? nav.path(from: xz, to: t) : nil
            var tail = Int.max, out = false
            // 0.14.66: 모든 물건 둘레 14cm(가장 큰 몸 기준)로 길이 없으면, 제 몸 폭 + 5 · 3.5 · 2cm 로 차례로 더 — 실제로 지나갈 수 있는 틈은 지나감.
            // 전엔 밥그릇 줄·캣휠·담요 사이에 있는 팸이 '길없음'만 되풀이하며 패드·화장실·장난감에 못 가고 그 자리 바닥에 봤음 (12/25·27 로그 장면으로 확인).
            // 몸이 물건에 들어가는지는 걸음마다 실제 모양으로 봄 (intoFixed)
            var tight: Float?
            if found == nil && nav.ready && !nav.open && !failFresh && needsWay {
                let wide = nav.extra
                for pad in Fit.tightPads(petBody) where found == nil && Dog.tightOn {
                    nav.extra = mine(s.navTight(pad)) + packTight()
                    nav.extra += fixedRings(goal: t)
                    found = nav.path(from: xz, to: t)
                    if found != nil { tight = pad }
                }
                nav.extra = wide
            }
            if found == nil && nav.ready && !nav.open && !failFresh, let r = retrace(to: t) { found = r.path; tail = r.tail }
            // 0.13.42: 이미 갈 수 없는 칸 안에 서 있으면(가구 기둥·저장 공간 밖으로 잡힌 자리 등) 길찾기 시작점(48cm 안)이 없어 늘 실패했음 —
            // 가장 가까운 갈 수 있는 칸(1.2m 안)으로 먼저 걸어 나옴 (어나더 스페이스 3-2: 이미 안에 들어간 경우 빠져나오는 길)
            if found == nil && nav.ready && !nav.open && !nav.walkable(pos.x, pos.z), let c = nav.nearest(pos.x, pos.z, r: 15) { found = [nav.center(c)]; out = true }
            // 0.14.3: 산책 따라가기는 사람 곁 자리에 이어진 길이 없으면(사람이 저장 공간의 가구 자리·벽 너머에 섬) 가장 가까이 갈 수 있는 데까지 감 —
            // 전엔 길 없음만 되풀이하며 그 자리에 서 있었음
            if found == nil && nav.ready && !failFresh && act == .heel { found = nav.path(from: xz, to: t, partial: true) }
            nav.extra = saved
            if found == nil && nav.ready && !failFresh { pathFailAt = s.now; pathFailFrom = xz; pathFailTo = t }
            guard let p = found else {
                travWhy = "길없음"
                if !failFresh { noWayN += 1 }
                stuckN += 1
                stopMoving()
                return stuckN > 2 ? -1 : 0
            }
            path = p; pathGoal = t; repathAt = s.now + (ahead && tight == nil ? 4 : 1.5); crumbTail = tail
            if let pad = tight { navX.extra = mine(s.navTight(pad)); if pathPad == nil { tightN += 1; tightPen0 = Dog.simWhy ? solidScan(at: xz, yaw: yaw, goal: t).pen : 0; dbg("길: 좁은 틈으로") } }
            pathPad = tight
            pathOut = out
            pathShort = !out && (p.last.map { simd_distance($0, t) } ?? 0) > reach + 0.05
        }
        // 이미 지나친 길 점은 건너뜀 (다음 점 쪽으로 넘어섰으면 되돌아가 맴돌지 않게)
        // 0.14.48: 다음 점까지 곧게 갈 수 있을 때만 — 막힌 칸에 걸쳐 섰으면 첫 점(가장 가까운 빈 칸)으로 먼저 나와야 함
        if path.count > 1, simd_dot(path[1] - path[0], xz - path[0]) > 0, simd_distance(xz, path[0]) < (ahead ? 0.5 : 0.3), nav.open || nav.clearStart(xz, path[1]) { path.removeFirst() }
        guard let wp = path.first else { return 1 }
        let dv = wp - xz
        let dw = simd_length(dv)
        if dw < 0.06 * max(0.5, g) || (path.count == 1 && dw <= reach) {
            path.removeFirst()
            // 목표 자리가 막혀 있으면(사람 몸·다리 둘레 등) 갈 수 있는 가장 가까운 곳에 닿은 것으로 끝냄 —
            // 0.10.6 까지: 그 자리에서 길을 다시 찾고 또 닿기를 되풀이하며 발만 움직이고 자리는 그대로였음
            // 0.14.48 (형선님 12/25 4번 '제 물그릇에서 마셔도 분수 물이 줄어듦'): 막힌 칸에서 빠져나오기만 한 길은 도착이 아님 — 목표로 가는 길을 다시 찾음.
            // 전엔 목표까지 1.4m 안이면 '도착'으로 쳐, 물건·다른 팸 사이에 낀 타샤가 5cm 나온 자리에서 1.2m 떨어진 분수 물을 마셨음
            if path.isEmpty && pathOut { pathOut = false; stopMoving(); stuckN += 1; return stuckN > 4 ? -1 : 0 }
            if path.isEmpty {
                stopMoving()
                if Feed.arrived(simd_distance(xz, t), reach: reach, short: pathShort) { return 1 }
                travWhy = "목표 앞에서 길이 끝남"
                return -1
            }
            return 0
        }
        // 0.13.66 앞 길 보며 가기: 다음 길 점이 도는 반경 안으로 들어오면 그 너머 점 쪽으로 미리 휘어 듦 (사이가 막히지 않았을 때만).
        // 전엔 길 점에 6cm 안까지 다가간 뒤에야 다음 점을 봐서, 길이 꺾이는 곳(가구 모서리·구석)마다 한자리에서 크게(80° 넘게) 틀어져
        // 제자리 돌기로 발을 구르며 돌았음 — 실제 동물처럼 꺾이는 곳 앞에서부터 둥글게 돎
        var aim = wp
        if path.count > 1 && !retracing {
            let look = 0.2 * g + 0.1
            if dw < look {
                let seg = path[1] - wp
                let sl = simd_length(seg)
                if sl > 1e-3 {
                    let c = wp + seg / sl * min(sl, look - dw)
                    if nav.open || nav.clearLine(xz, c) { aim = c }
                }
            }
        }
        // 0.14.85: 걷는 동안은 0.1초마다 걸어갈 둥근 길들을 미리 그려 보고 닿지 않는 쪽으로 휨 (WalkAhead.steer). 바로 앞(10cm)이 막혔으면 아래 예전 걸음으로
        var steering = false
        // 갈 길이 몸 옆·뒤(80° 넘게)면 휘어 돌지 않고 아래 규칙대로 돌고 나섬 — 휘어 돌면 그 반경만큼 엉뚱한 쪽으로 걸어, 좁은 데선 곁의 것에 막혔음 (쿤스 장면)
        let behind = Dog.aheadSolid && abs(Q.adiff(atan2(aim.x - xz.x, aim.y - xz.y), yaw)) > 1.4
        if ahead && !retracing && !pathOut && walkingBy && !pivoting && !behind {
            if s.now >= steerAt {
                steerAt = s.now + 0.1
                let me = aheadMe()
                let r = WalkAhead.steer(me, path: path, last: steerK, tight: me.v < 0.6 * g, movers: movers(), ok: { nav.walkable($0.x, $0.y) }, person: personIn())
                steerK = r.k; steerClear = r.clear
            }
            steering = (steerClear ?? 9) > 0.1
            if let c = steerClear, c < 0.35 { aheadSlow = s.now + 0.3 }
            if !steering && turnOut(t) { travWhy = "돌아 나섬"; return 0 }
            if steering && Dog.aheadSolid && steerIntoSolid(t) { steering = false }
        } else { steerK = 0; steerAt = 0 }
        let av = aim - xz
        let want = steering ? yaw + steerK * aheadMe().om * 0.3 : atan2(av.x, av.y)
        let dy = Q.adiff(want, yaw)
        // 0.13.45 걷기·돌기 규칙 하나 (모든 팸·AR/VR 같음) — 발과 몸이 따로 놀던 까닭과 고친 것:
        // ① 크게 틀어져 있으면(55° 넘음, 17° 안으로 들어올 때까지) 앞으로 가지 않고 제자리 돌기 걸음으로 돎 — 그 걸음이 발을 붙인 채 도는 빠르기(pivotW)로.
        //    전엔 걷기 걸음을 튼 채 초당 4.5 라디안으로 몸만 돌려(앞발이 초당 30cm 넘게 옆으로 쓸림) 돌 때 미끄러짐이 가장 심했음
        // ② 걸으며 돌 땐 도는 빠르기 ≤ 걸음 빠르기 ÷ 돌기 반경(몸 길이 25cm × 크기) — 걸을수록 크게, 뛸수록 빨리 돎
        // ③ 몸은 늘 그 걸음의 제 빠르기로 (전엔 틀어진 만큼·가까운 만큼 몸만 느리게 해 발이 몸보다 빨리 뒤로 쓸렸음) — 가까운 점엔 느린 걸음을 고름
        // 갓난·기는 팸(제자리 돌기 걸음 없음)은 기면서 천천히 돎
        let crawler = baby || stage.rawValue < Stage.social.rawValue
        // 0.13.48: 제자리 돌기는 크게(80° 넘게) 틀어졌을 때만, 50° 안으로 들어오면 걸으며 작게 휘어 돎 — 내려오거나 일어나 뒤로 갈 때마다
        // 제자리에서 끝까지 한 바퀴 도는 모습이 늘 같아 어색했음 (실제 강아지·고양이는 반쯤 돌고 나머지는 걸으며 휨)
        // 0.13.66: 0.13.65 에서 걷는 중엔 크게 꺾여도 제자리 돌기 대신 걸음을 1/4 까지 줄이며 휘어 돌게 했더니, 다리 박자는 0.5 아래로
        // 안 내려가 몸보다 두 배 빨리 움직여 '제자리에서 발 동동'이 훨씬 잦아졌음(가구·구석·출발마다) — 되돌림.
        // 대신 꺾이는 일 자체를 줄임: 아래 '앞 길 보며 가기' (다음 길 점이 가까우면 미리 그쪽으로 휘어 듦)
        if !crawler && (abs(dy) > 1.4 || (pivoting && abs(dy) > 0.9)) {
            if !pivoting, strolling, turnHitsPack(want) { travWhy = "돌면 팸에 닿음"; return -1 }       // .wander 가 다른 자리를 고름
            pivoting = true
            travWhy = "제자리 돎"
            let side = pivotSide(dy)
            anim.setGait(side > 0 ? "pivot_l" : "pivot_r")
            let r = (anim.pivotRate ?? 0) * dt
            yaw += (side > 0) == (dy > 0) ? max(-r, min(r, dy)) : side * r
            return 0
        }
        // 0.14.85: 서 있다 나설 때 휘어 나서는 길이 곁의 것을 스치면, 그쪽으로 마저 돌고 나서 걸음
        // (다 돌아 곧게 나서는 쪽이 물건에 걸리면 돌지 않음 — 쿤스가 물건을 정면으로 보고 서서 못 나서던 것, 53043049496)
        if ahead && !crawler && !walkingBy && !retracing && abs(dy) > 0.12,
           WalkAhead.arcHits(aheadMe(), to: aim, look: 0.45, movers: movers(), ok: { nav.walkable($0.x, $0.y) }, person: personIn()),
           !(Dog.aheadSolid && outIntoSolid(want, solidScan(at: xz, yaw: yaw, goal: t).pen, t)) {
            travWhy = "돌고 나섬"
            anim.setGait(dy > 0 ? "pivot_l" : "pivot_r")
            let r = (anim.pivotRate ?? 0) * dt
            yaw += max(-r, min(r, dy))
            return 0
        }
        pivoting = false
        // 가까운 목표·좁은 곳(길 점이 가까움)에선 걷기
        // 0.13.80: 거리로 고르는 걸음에 여유(되돌이)를 둠 — 지금 걸음보다 빠른 걸음은 경계 + 20cm 넘게, 느린 걸음은 경계 − 20cm 밑일 때만.
        // 또 '다음 길 점까지 25cm 안이면 걷기'를 뺌: 길 점은 몇십 cm 마다 있어, 길 점마다 걷기 ↔ 종종걸음이 0.7초마다 번갈아 바뀌어
        // 다리는 섞는 중인데 몸은 빠르기대로 나가 미끄러지듯 보였음 (테스트 표시: 달리기·종종걸음·걷기가 0.5초마다 바뀜). 꺾이는 곳은 아래 turnCap 이 줄임
        let up: Float = 0.2
        let lv2: Float = 2.0 + (travelLevel >= 2 ? -up : up), lv1: Float = 0.8 + (travelLevel >= 1 ? -up : up)
        var level = d > lv2 ? fast : (d > lv1 ? min(fast, 1) : 0)
        // 0.13.63: 꺾을 땐 속도를 줄임 — 뛰는 채 초당 4.5 라디안으로 꺾어 디딘 발이 옆으로 쓸려 미끄러지듯(스케이트) 보였음.
        // 지금 30° 넘게 틀어져 있거나, 1m 안 다음 길 점에서 35° 넘게 꺾이면 한 단계(50°·60° 넘으면 걷기까지) — 줄일 땐 0.7초 기다리지 않음
        var turnCap = 2
        if abs(dy) > 0.5 { turnCap = abs(dy) > 0.9 ? 0 : 1 }
        if path.count > 1, dw < 1.0 {
            let a1 = path[1] - wp
            if simd_length(a1) > 0.05 {
                let tturn = abs(Q.adiff(atan2(a1.x, a1.y), want))
                if tturn > 0.6 { turnCap = min(turnCap, tturn > 1.05 ? 0 : 1) }
            }
        }
        if ahead && s.now < aheadSlow { turnCap = 0 }
        let slowForTurn = level > turnCap
        level = min(level, turnCap)
        // 0.13.48: 걸음 바꾸기는 0.7초에 한 번까지 — 거리·살금살금 경계(1.2m 등)에서 걸음이 매 화면 바뀌면 섞는 중인 다리는 거의 안 움직이는데
        // 몸은 빠르기대로 나가 미끄러지듯 보였음 (탐험 사냥에서 벌레가 움직일 때 특히)
        let gn = gaitName(level)
        if gn != anim.gait {
            if anim.gait == nil || anim.gait!.hasPrefix("pivot") || s.now - gaitSwitchAt > 0.7 || slowForTurn { anim.setGait(gn); gaitSwitchAt = s.now; travelLevel = level }
        }
        let v = anim.speed
        // 도는 반경: 걷기 몸 길이(20cm × 크기), 빠를수록 넓게(뛰기 35cm) — 디딘 발이 옆으로 쓸리지 않는 만큼 (0.13.63)
        let rad: Float = (0.2 + 0.1 * min(1.5, max(0, v / max(0.3, g) - 0.5))) * g
        let omega: Float = crawler ? 1.2 : min(4.5, max(0.5, v / rad, anim.pivotCarry))
        let yaw0 = yaw
        if steering { yaw += steerK * omega * dt } else { yaw += max(-omega * dt, min(omega * dt, dy)) }
        let step: Float = min(dw, v * dt)
        let dir = SIMD2<Float>(sin(yaw), cos(yaw))
        let np = xz + dir * step
        if intoPack(np) {
            // 다른 팸 몸으로 들어가는 걸음: 그 자리에 멈춰 잠깐 기다렸다가 비켜 가는 길을 다시 찾음 (0.11.0)
            // 0.13.71: 못 디딘 걸음이면 돌린 몸도 되돌림 — 전엔 걸음은 막혔는데 몸만 그 화면만큼 돌아, 막힐 때마다(0.3~0.7초) 발 없이
            // 조금씩 돌았음(다른 팸 곁에서 시계·반시계로 번갈아 천천히 도는 모습)
            yaw = yaw0
            travWhy = "팸에 막힘"
            if turnsOut && simd_distance(xz, t) >= reach + 0.25 && turnOut(t) { return 0 }
            noteBlock("팸")
            stopMoving(); path.removeAll()
            packWaitUntil = s.now + Double.random(in: 0.3...0.7, using: &Rng.g)
            repathAt = 0
            if simd_distance(xz, t) < reach + 0.25 { return 1 }
            // 0.13.76: 막힘으로 셈 — 전엔 다른 팸·내 몸에 막힌 걸음은 세지 않아, 길찾기가 같은 길을 다시 주면 '한 걸음 → 막힘 → 다시 찾기'를
            // 끝없이 되풀이하며 그 자리에서 서성였음(내 다리 곁 잠자리로 가던 도카). 다른 팸은 비켜 줄 수 있으니 8번까지
            stuckN += 1
            return stuckN > 8 ? -1 : 0
        } else if intoUser(np) {
            // 내 몸 안으로 들어가는 걸음은 하지 않음 (바깥에서 멈춤)
            yaw = yaw0
            travWhy = "사람에 막힘"
            if turnsOut && simd_distance(xz, t) >= reach + 0.35 && turnOut(t) { return 0 }
            noteBlock("사람")
            stopMoving(); path.removeAll()
            if simd_distance(xz, t) < reach + 0.35 { return 1 }
            // 0.13.76: 위와 같음 — 길찾기의 내 몸 원(몸 + 5cm)은 팸 몸통 가운데만 막고, 이 판정은 팸 머리 끝(크기 1.5 코카면 24cm 앞)까지 봐서
            // 길은 '갈 수 있다'·걸음은 '막힘'이 엇갈렸음. 0.35초 서서 기다렸다 다시 찾고, 네 번 막히면 그만둠
            stuckN += 1
            if stuckN > 4 { return -1 }
            packWaitUntil = s.now + 0.35
            return 0
        } else if (nav.open || nav.walkable(np.x, np.y) || escapes(np) || (retracing && !inSavedFurniture(np))) && !intoFixed(np, goal: t) {
            pos.x = np.x; pos.z = np.y
            stuckN = 0
            if pathPad != nil, Dog.simWhy { tightPen = max(tightPen, solidScan(at: xz, yaw: yaw, goal: t).pen - tightPen0) }
        } else if step > 0, !intoPack(np), let q = slideAlongSolid(dir, step, goal: t) {
            wsRub = true
            slideFace(q - xz, dt, omega)
            pos.x = q.x; pos.z = q.y
        } else if step > 0, nav.walkable(xz.x + dir.x * step, xz.y), !intoFixed(SIMD2<Float>(xz.x + dir.x * step, xz.y), goal: t), abs(dv.x) > 0.01 {
            wsRub = true
            pos.x += dir.x * step                              // 막힌 쪽은 미끄러지듯 비켜 감 (모서리에 걸리지 않게)
            slideFace(SIMD2<Float>(dir.x, 0), dt, omega)
        } else if step > 0, nav.walkable(xz.x, xz.y + dir.y * step), !intoFixed(SIMD2<Float>(xz.x, xz.y + dir.y * step), goal: t), abs(dv.y) > 0.01 {
            wsRub = true
            pos.z += dir.y * step
            slideFace(SIMD2<Float>(0, dir.y), dt, omega)
        } else if step > 0 {
            // 막힌 걸음: 걸음 동작을 멈추고(제자리 걸음 없이) 길을 다시 찾음.
            // 0.13.66: 막힌 뒤 바로(다음 화면) 다시 걸으면 같은 자리에서 또 막혀 '걷기 시작 → 멈춤'이 화면마다 되풀이돼(최대 20번) 가구·구석 앞에서
            // 발을 동동 굴렀음 → 0.35초 서서 기다렸다 다시 찾고, 네 번 막히면 그 일을 그만둠
            yaw = yaw0
            travWhy = "막힌 걸음"
            if turnsOut && turnOut(t) { return 0 }
            noteBlock("물건")
            path.removeAll()
            stopMoving()
            stuckN += 1
            if stuckN > 4 { return -1 }
            packWaitUntil = s.now + 0.35
        }
        return 0
    }

    /// 벽·가구를 따라 비켜 갈 땐 몸도 실제로 나가는 쪽으로 돌림 (0.13.60) — 전엔 막힌 쪽을 비스듬히 본 채 옆으로 밀려,
    /// 빨리 갈수록(종종걸음·뛰기) 다리는 앞으로 뛰는데 몸은 벽을 따라 옆으로 미끄러지는 '스케이트' 처럼 보였음
    private func slideFace(_ d: SIMD2<Float>, _ dt: Float, _ omega: Float) {
        guard simd_length(d) > 1e-4 else { return }
        let want = atan2(d.x, d.y)
        let dy = Q.adiff(want, yaw)
        yaw += max(-omega * 1.5 * dt, min(omega * 1.5 * dt, dy))
    }

    /// 몸 돌리기 (0.10.0): 서 있으면 발을 디디며 돎(제자리 걸음), 조금 벗어난 것은 고개로만 봄.
    /// 앉거나 엎드려 있으면 몸은 그대로 두고 고개로 보다가, 크게 벗어나면 일어나서 돎
    /// (0.9: 손·사람이 조금만 움직여도 앉은 채·선 채로 몸 전체가 빙글 돌아 통째로 좌우로 미끄러지는 것처럼 보였음)
    /// follow (0.13.75): 손에 든 간식을 따라 몸을 돌릴 때 — 아래 '멈춘 뒤 1.5초 쉼'·'1.5초 따라 돈 뒤 멈춤'을 쓰지 않음.
    /// 그 둘(0.13.63·0.13.67, 움직이는 것을 볼 때 발 구르기를 줄이려 넣음)이 간식 이끌기에도 걸려, 원을 그리는 간식을 1.5초 따라 돌다 멈추고
    /// 1.5초 쉬기를 되풀이해 돌아를 이끌 수 없었음 (0.13.69 에 돌아 판정만 0.13.61 로 되돌리고 이 둘은 남아 있었음)
    private func face(_ p: SIMD3<Float>, _ dt: Float, rate: Float = 3, follow: Bool = false) -> Bool {
        let want = atan2(p.x - pos.x, p.z - pos.z)
        let dy = Q.adiff(want, yaw)
        if act == .held {
            // 안겨 있을 땐 다리를 디딜 일이 없음 — 그냥 몸을 돌림
            yaw += max(-rate * dt, min(rate * dt, dy))
            return abs(dy) < 0.25
        }
        // 0.14.0: 물건 사이에 끼어 도는 것이 줄곧 되돌려지면 그만 돎 (제자리에서 발만 구르며 떨지 않게) — 고개로만 봄
        if jammed {
            if turnGait { turnGait = false; if path.isEmpty { anim.setGait(nil) } }
            return true
        }
        // 이음 동작(일어서는 중)이 끝나야 선 것으로 침 — 그 전에 돌면 다리를 구부린 채 빙글빙글 돌았음 (0.10.7)
        let standing = (anim.posture == standName && !anim.inTransition) || anim.moving
        if !standing {
            if abs(dy) < 1.1 { return abs(dy) < 0.6 }
            if !anim.busy && !baby { anim.setPosture(standName) }
            return false
        }
        // 0.13.67: 맞춤 정도를 거리에 맞춤 — 가까운 것(코앞 간식·바로 앞 사람)은 손이 2~3cm 만 흔들려도 각도가 크게 바뀌어, '6° 안까지 돌기'를
        // 끝내지 못하고 제자리 돌기 걸음을 끝없이 이어 갔음(돌아 뒤 정면에서·사람을 볼 때 발을 종종 구름). 옆으로 6cm 안이면 맞은 것으로 침
        let fd = simd_length(SIMD2<Float>(p.x - pos.x, p.z - pos.z))
        let tolA = atan2(0.06 * max(0.6, g), max(fd, 0.05))
        let doneA = max(0.1, tolA)
        // 0.13.76: 움직이는 간식을 따라 돌 땐(follow) 작게 어긋나도 곧바로 이어 돌고, 간식이 움직이는 동안엔 다 돌았다고 걸음을 내리지 않음 —
        // 전엔 26° 어긋나야 돌기 시작하고 6° 안이면 걸음을 내려, 원을 그리는 간식을 '돌다 멈추다'로 따라가 뚝뚝 끊겼음
        let startA = follow ? max(0.2, doneA * 1.5) : max(0.45, tolA * 2.2)
        if !turning && abs(dy) < startA {
            if turnGait { turnGait = false; if path.isEmpty { anim.setGait(nil) } }
            return true
        }
        // 0.13.63 제자리 발 구르기(종종종) 정리: 한 번 돌기 시작하면 거의 끝까지(6° 안) 돌고 멈춤, 멈춘 뒤 1초는 50° 안이면 새로 돌지 않고
        // 고개·몸을 천천히(발 없이 무게 옮기듯) 맞춤. 전엔 30° 에서 멈췄다 45° 에서 다시 돌아, 보는 대상(나·쿠션·벌레)이 조금씩 움직이면
        // 한 발 디디고 멈추고를 되풀이했음 (걸음이 붙는 데 0.2초라 한 번에 한 발씩만 디딤)
        // 0.13.67: 멈춘 뒤 맞추기는 고개로만 (바라보기) — 0.13.63 부터 발 없이 몸을 초당 0.5 라디안으로 돌려, 움직이는 것(다른 팸·사람)을
        // 보는 동안 발도 안 구르고 몸이 조금씩 빙그르 도는 이상한 모습이었음
        if !follow && !turning && s.now < turnRestAt && abs(dy) < 0.9 { return abs(dy) < 0.45 }
        // 움직이는 것을 1.5초 넘게 따라 돌았으면 50° 안에서 멈추고 고개로 봄 (끝없이 발 구르며 따라 돌지 않게)
        if turning && !follow && (abs(dy) < doneA || (s.now - turnStartAt > 1.5 && abs(dy) < 0.45)) {
            if turnGait { turnGait = false; if path.isEmpty { anim.setGait(nil) } }
            turning = false
            turnRestAt = s.now + 1.5
            return true
        }
        // 0.13.61: 다른 동작(냄새 맡기·짖기 등)을 하는 중이라 발을 디딜 수 없으면 몸을 돌리지 않고 기다림 — 전엔 동작을 하며 발은 그대로 둔 채
        // 몸만 초당 2.8 라디안으로 빙글 돌았음 ('발 안 움직이면서 회전'). 걸어가는 중(길이 있고 걷는 걸음)이면 걸음이 돌림
        if anim.busy && !anim.moving { if anim.holding { anim.stop() }; return false }
        if !path.isEmpty && anim.moving && !(anim.gait?.hasPrefix("pivot") ?? false) && !turnGait {
            yaw += max(-1.5 * dt, min(1.5 * dt, dy))
            return abs(dy) < 0.25
        }
        if !turning { turnStartAt = s.now }
        turning = true
        // 0.13.45: 제자리 돌기 걸음 중엔 그 걸음이 디딘 발을 붙인 채 도는 빠르기로만 (전엔 초당 2.8 라디안으로 돌려 발이 옆으로 미끄러졌음)
        // 0.13.55: 걸음이 아직 섞여 들어오는 중이어도 초당 0.9 라디안은 돎 (자세를 바꾸는 중이라 걸음이 늦게 붙으면 발만 구르고 안 돌았음)
        // 0.13.61: 제자리 돌기 걸음이 붙는 만큼만 돎 (섞여 들어오는 동안 최소 0.25) — 걸음이 아직 안 붙었는데 초당 0.9 로 돌아 발이 미끄러졌음.
        // 제자리 돌기 걸음이 없으면(아기·걸음이 안 걸린 때) 돌지 않음 (발 없이 도는 것 없앰)
        // 0.13.75: 같은 화면에서 stopMoving() 으로 막 꺼진 제자리 돌기 걸음은 그 빠르기로 (아래에서 곧 되살림) — 전엔 0 으로 읽어,
        // 매 화면 stopMoving() 뒤 face() 를 부르는 일(간식 따라가기·고양이 화장실 앞·물기 전·당기기 전 등)에서 몸은 안 돌고 발만 굴렀음
        let pr = anim.pivotRate ?? (turnGait ? anim.stashedPivotRate : nil)
        let r = pr.map { max($0, 0.25) } ?? ((anim.gait == gaitName(0) && anim.moving) ? min(rate, baby ? 1.2 : 1.8) : 0)
        let side = pivotSide(dy)
        yaw += (side > 0) == (dy > 0) ? max(-r * dt, min(r * dt, dy)) : side * r * dt
        turnClear(dt)
        let young = baby || stage.rawValue < Stage.social.rawValue
        if !anim.busy && (path.isEmpty || !anim.moving) {
            // 제자리에서 돌 땐 '걷기' 대신 제자리 돌기 걸음(앞발은 도는 쪽, 뒷발은 반대쪽으로 옮겨 디딤) — 0.10.13. 도는 쪽이 바뀌면 걸음도 바꿈
            let want = young ? gaitName(0) : (side > 0 ? "pivot_l" : "pivot_r")
            // 0.13.64: 길 없이(제자리) 걷는 걸음이 남아 있으면 제자리 돌기 걸음으로 바꿈 — 전엔 걷는 걸음이 걸려 있으면 바꾸지 않아,
            // 그 걸음이 '걷기'가 아니면(냄새 걷기·살금 걷기 등) 도는 빠르기 0 으로 제자리에서 발만 구르다(가구 위 가장자리로 걷기 3초)
            // 시간이 다 돼서야 돌고 뛰어내렸음 — 가구 위에서 내려오기 전 '한참 발 구르고 반 바퀴 돌고 뜀'의 원인
            let walkingInPlace = path.isEmpty && anim.moving && !(anim.gait?.hasPrefix("pivot") ?? false)
            if !anim.moving || (turnGait && anim.gait != want) || walkingInPlace { anim.setGait(want); turnGait = true }
        } else if turnGait && !turning {
            turnGait = false
            if path.isEmpty { anim.setGait(nil) }
        }
        return abs(dy) < 0.25
    }
    /// 제자리 돌기 방향 (+1 왼쪽): 이미 한쪽으로 도는 중이면 거의 뒤(150° 넘게)를 볼 때까진 그 방향 그대로 (0.13.59) — 바로 뒤를 볼 땐
    /// 목표가 조금만 움직이거나 길 점이 바뀌어도 왼쪽↔오른쪽이 번갈아 바뀌어, 바뀔 때마다 걸음이 처음부터 섞여 돌다가 갑자기 느려졌음
    private func pivotSide(_ dy: Float) -> Float {
        let s0: Float = dy > 0 ? 1 : -1
        if let gn = anim.gait, gn.hasPrefix("pivot") {
            let cur: Float = gn == "pivot_l" ? 1 : -1
            if cur != s0 && abs(dy) > 2.6 { return cur }
        }
        return s0
    }
    private var turning = false, turnGait = false
    private var pullV: Float = 0
    private var gaitSwitchAt: Double = 0
    private var travelLevel = 0                                       // 지금 걸음 단계 (거리 경계 되돌이용, 0.13.80)
    private var earYawPrev: Float = 0
    private var turnRestAt: Double = 0
    /// 뛰기 전·자리 잡기 전에 그쪽으로 몸을 돌림 (0.13.63): 제자리 돌기 걸음으로 발을 디디며, 다 돌 때까지 (시간 다 됐다고 옆·뒤를 본 채 뛰지 않게).
    /// 다른 동작 중이면 기다림(붙들어 둔 동작은 멈춤). 8초가 지나도 못 돌면 마지막으로 그쪽을 보게 맞춤 — 옆·뒤로 뛰는 일은 없게
    @discardableResult
    private func turnTo(_ t: SIMD3<Float>, _ dt: Float, tol: Float = 0.3, giveUp: Bool = false) -> Bool {
        let want = atan2(t.x - pos.x, t.z - pos.z)
        let dy = Q.adiff(want, yaw)
        if abs(dy) < tol || giveUp {
            if giveUp { yaw = want }
            if turnGait { turnGait = false; anim.setGait(nil) }
            return true
        }
        if anim.busy && !anim.moving { if anim.holding { anim.stop() }; return false }
        if anim.posture != standName && !anim.moving { if !anim.inTransition { anim.setPosture(standName) }; return false }
        let young = baby || stage.rawValue < Stage.social.rawValue
        let g0 = young ? gaitName(0) : (dy > 0 ? "pivot_l" : "pivot_r")
        if anim.gait != g0 { anim.setGait(g0) }
        turnGait = true
        let r = max(0.6, anim.pivotRate ?? 1.0) * dt
        yaw += max(-r, min(r, dy))
        turnClear(dt)
        return false
    }

    /// 제자리에서 돌 때 몸 앞·뒤가 둘레 물건에 들어가면 그 반대쪽으로 조금씩 비켜 디딤 (0.13.70).
    /// 전엔 몸 가운데를 축으로 돌리기만 해서, 벽·가구·토분 곁에서 돌면 몸 앞이나 엉덩이 1/3 이 그 속으로 들어갔음.
    /// 비킬 자리도 막혀 있으면 그대로 둠(돌기를 막지는 않음 — 막으면 다 못 돌고 시간이 다 돼 옆·뒤로 뛰었음)
    private func turnClear(_ dt: Float) {
        let sp = standSurface
        guard let np = Fit.turnNudge(at: xz, yaw: yaw, g: g, dt: dt, free: { self.bodyFree($0) }, inside: { q in
            guard let pc = sp else { return true }
            let w = SIMD3<Float>(q.x, pc.center.y, q.y) - pc.center
            return !(abs(simd_dot(w, pc.ax)) > pc.half.x - 0.04 || abs(simd_dot(w, pc.az)) > pc.half.y - 0.04)
        }) else { return }
        pos.x = np.x; pos.z = np.y
    }
    /// 0.14.4: 이어 뛰기(hopShelf) 직전 서 있던 면 — hopShelf 가 뛰기 전에 onPerch 를 비워, 뛸 자리로 걷기(12)·뛸 쪽으로 돌기(9) 동안
    /// 면 위에 서 있는데도 곁의 더 높은 면 검사(bodyFree·turnClear)가 꺼져 있었음 (영상: 낮은 블록에서 곁의 높은 블록 쪽으로 돌 때 몸이 블록에 묻힘)
    private var hopFrom: Perch?
    /// 지금 딛고 선 면: 올라 있는 면, 가상세계에선 이어 뛰기 직전(9·12 단계)의 떠날 면도 (현실 모드는 전과 같음)
    private var standSurface: Perch? {
        if let p = onPerch { return p }
        guard act == .perch, phase == 9 || phase == 12, s.walkWorld?.hidesReal == true else { return nil }
        return hopFrom
    }
    /// 몸 한 점이 물건 속이 아닌지: 바닥이면 갈 수 있는 칸·벽 안쪽, 온실 토분 밖, 다른 팸 몸 밖
    private func bodyFree(_ p: SIMD2<Float>) -> Bool {
        if s.walkWorld?.nearPot(SIMD3<Float>(p.x, pos.y, p.y), 0.02) ?? false { return false }
        if standSurface != nil && tallerAt(p) { return false }     // 0.13.80: 가구 위에선 곁의 더 높은 면(벽처럼 솟은 기둥) 속으로 돌아 들어가지 않게
        let nav = s.room.nav
        if nav.mask?.crossesWall(xz, p) ?? false { return false }
        if onPerch == nil && nav.ready && !nav.open && !nav.walkable(p.x, p.y) && nav.walkable(pos.x, pos.z) { return false }
        return true
    }
    /// 그 점에 지금 선 면보다 5cm 넘게 높은 것(곁의 더 높은 가구 기둥 등)이 있나 (0.13.80) — VR 은 저장한 가구 기둥, AR 은 몸 높이(35cm) 안의 면
    private func tallerAt(_ q: SIMD2<Float>) -> Bool {
        let fy = s.room.floorY ?? pos.y
        if let v = s.walkWorld?.savedSurface(SIMD3<Float>(q.x, pos.y, q.y), floor: fy) { return v > pos.y + 0.05 }
        if let v = s.surfaceBelow(SIMD3<Float>(q.x, pos.y, q.y), from: pos.y + 0.35) { return v > pos.y + 0.05 }
        return false
    }
    /// 가구 위에서 그 방향(y)으로 돌아앉아도 몸(코끝~엉덩이·옆구리)이 곁의 더 높은 면에 묻히지 않는지 (0.13.80).
    /// 전엔 내려앉을 때 뛰어든 방향으로만 네 발 자리를 재고, 내려앉은 뒤 트인 쪽·긴 쪽으로 돌아앉을 땐 재지 않아 곁에 솟은 기둥 속에 몸이 크게 묻힌 채 식빵을 했음
    private func perchBodyFits(_ y: Float) -> Bool {
        let f = SIMD2<Float>(sin(y), cos(y)), sd = SIMD2<Float>(f.y, -f.x)
        let vr = s.walkWorld?.hidesReal == true
        for o in [f * (0.2 * g), -f * (0.17 * g), sd * (0.07 * g), -sd * (0.07 * g), f * (0.1 * g) + sd * (0.06 * g), f * (0.1 * g) - sd * (0.06 * g)] {
            if tallerAt(xz + o) { return false }
            // 0.14.4: 가상세계는 토분도 (전엔 기둥·더 높은 면만 재서, 토분 곁 면에서 돌아앉으면 몸이 토분에 묻혔음)
            if vr, s.walkWorld?.nearPot(SIMD3<Float>(xz.x + o.x, pos.y, xz.y + o.y), 0.02) ?? false { return false }
        }
        return true
    }
    /// 뛰는 길이 막혔나 (0.13.72): 벽 너머 + 두 점 사이의 더 높은 가구(기둥 등 — 높은 쪽 끝보다 10cm 넘게 높은 것)
    private func jumpBlocked(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool {
        guard let m = s.room.nav.mask else { return false }
        let a2 = SIMD2<Float>(a.x, a.z), b2 = SIMD2<Float>(b.x, b.z)
        if m.crossesWall(a2, b2) { return true }
        let fy = s.room.floorY ?? min(a.y, b.y)
        return m.tallBetween(a2, b2, top: max(a.y, b.y) - fy + 0.1)
    }
    private var begBarked = false                    // 물어 온 뒤 조르는 짖음을 이번에 냈나 (0.13.78)
    private var moveRate: Float = 0, moveXZPrev = SIMD2<Float>(0, 0)
    private var slideAcc: Float = 0, slideLogAt: Double = 0
    private var fastAcc: Float = 0, fastRatio: Float = 0
    private var nailsLong = false, nailCheckAt: Double = 0, nailClickAt: Double = 0
    /// 화면 사이가 33ms 넘게 벌어진 때 (최근 5초, 0.13.81 테스트 표시 — 움직임이 뚝뚝 끊겨 보일 때 화면이 끊긴 건지 보려고)
    private var hitchAt: [Double] = []
    private var pivoting = false                     // 길 가다 크게 틀어져 제자리에서 도는 중 (0.13.45)

    /// 몸이 얹힐 높이 (바닥·방석·매트 위, 걸음·멈춤 공통 — 0.14.23 에 이상 동작 감시도 같은 셈을 쓰도록 떼어 냄)
    private func bodyRestY() -> Float { bodyRest().y }
    /// 몸을 얹는 높이와 앞뒤 기울기 (라디안, + = 앞이 높음).
    /// 0.14.36 (형선님 12/21 4번 '방석 같은 곳에 오를 때 앞은 괜찮은데 뒤쪽 절반·뒷다리가 묻힘, 내려올 때 뒤가 겹침 — 모든 종, 특히 아기'):
    /// ① 앞·뒤 높이를 실제 발바닥 자리(그 종 선 자세의 앞발·뒷발 앞뒤 자리 × 몸 크기)에서 잼. 전엔 모든 종을 몸 자리 앞뒤 12cm(× 크기)로 재,
    ///    앞발(실제 +7~10cm)보다 4cm 앞에서 높이가 바뀌어, 높은 면 가장자리를 지날 때 몸의 기울기·높이가 실제 디딘 발과 어긋났음.
    /// ② 선 자세에서 앞발과 뒷발 사이 몸통 밑에 발 디딘 면보다 솟은 것(잠자리 둘레 쿠션 9.4cm·스크래처·화장실 턱)이 있으면, 몸통 밑(뿌리·등·가슴
    ///    뼈 자리 − 몸통 반지름, 털 눌림만큼은 봐줌)이 그 위에 오도록 몸을 올림. 다리가 짧은 아기는 앞발·뒷발이 둘 다 바닥에 있어도 둘레 쿠션이
    ///    배 밑을 지나 몸통이 쿠션 속을 지나갔음 (어른은 배가 높아 드러나지 않음). 평평한 곳(엎드려 절하기 등)은 그대로
    private func bodyRest() -> (y: Float, tilt: Float) {
        let D = anim.D
        let Lf = max(0.04, D.pawZ.x) * g, Lb = max(0.04, -D.pawZ.y) * g
        let fp = pos + fwd * Lf, bp = pos - fwd * Lb
        let yf = supportY(fp.x, fp.z), yb = supportY(bp.x, bp.z), yc = supportY(pos.x, pos.z)
        let slope = (yf - yb) / (Lf + Lb)
        let tilt = max(-0.45, min(0.45, atan(slope)))
        // 0.13.81: 서서 걷는 동안엔 앞·뒷발이 디딘 높이로만 — 전엔 몸 가운데가 면 위면 그 높이(max)로 받쳐, 스크래처(5cm)·화장실을 길이로
        // 걸어 나갈 때 앞발은 이미 바닥으로 내려섰는데 몸 가운데가 면을 벗어날 때까지 네 발이 다 면 높이에 떠서 걸었음(사용자: 떠서 움직이다 나중에 내려옴).
        // 앉거나 누운 자세는 그대로 (몸 가운데가 방석·잠자리에 얹힘)
        let lying = anim.posture != standName || anim.current.hasPrefix("sleep")
        let plane0 = yb + slope * Lb                       // 앞발·뒷발 디딘 높이를 잇는 선의 몸 자리 높이
        var sy = lying ? max(yc, plane0) : plane0
        if !lying {
            let tn = tan(tilt)
            var lift: Float = 0
            for j in [J.root, J.spine, J.chest] where j < skin.T.count {
                let l = skin.T[j]
                let w = pos + fwd * (l.z * g)
                let over = supportY(w.x, w.z) - (plane0 + l.z * g * tn)          // 디딘 선보다 솟은 높이
                guard over > 0.005 else { continue }
                let r = (cat ? 0.052 : 0.05) * skin.S[j].x
                let clear = max(0, (l.y - r * 0.85 - D.groundSquash) * g)        // 몸통 밑이 디딘 선 위로 뜬 높이
                lift = max(lift, over - clear)
            }
            sy += lift
        }
        // 0.13.71: 누운 자세는 배·옆구리가 몸 자리보다 2cm 남짓 아래까지 내려옴(눌린 살) — 맨바닥에선 바닥에 가려 안 보이지만, 방석·매트·담요
        // 위에선 그 면이 몸을 가려 몸이 매트 속으로 가라앉아 보였음 → 면 위에 누우면 그만큼 올려 면에 얹힘 (1cm 는 눌린 채로)
        let pn = anim.posture
        if ["down", "rest", "side", "curl", "belly", "loaf"].contains(pn) || anim.current.hasPrefix("sleep") {
            let fl = s.room.floorAt(pos.x, pos.z) ?? (s.room.floorY ?? pos.y)
            // 0.15.1 (형선님 1/2 '쿤스 … 잘 때 몸이 떠'): 올리는 높이를 그 종이 실제로 눌리는 깊이(groundSquash)에서 셈. 1.3cm 은 모든 종이 2.5cm 눌리던 때의
            // 값이라, 털이 짧아 0.3~0.6cm 만 눌리는 닥스훈트·샴·벵갈·페르시안은 방석·매트 위에서 오히려 1cm 가까이 떴음
            let press: Float = min(0.013, max(0, anim.D.groundSquash - 0.010))
            if yc > fl + 0.004 { sy += press * g }
        }
        return (sy + riseNeed, tilt)
    }

    private func supportY(_ x: Float, _ z: Float) -> Float {
        let fy = s.room.floorY ?? pos.y
        if let p = onPerch { return p.center.y }
        // 0.13.55: 가상 공간이 다 보이는 동안(탐험·산책 VR)엔 방에 놓은 물건이 안 보이므로 그 위로 올라서지 않음 — 바닥 그대로.
        // (0.13.46 에서 '디딜 면 찾기'만 고쳐, 걸음마다 쓰는 이 높이는 그대로 스크래처·담요 높이를 따라 허공으로 올라갔다 내려왔음)
        if s.walkWorld?.hidesReal == true { return fy }
        // 담요·방석·패드 위에서는 그 높이만큼 올라섬 (0.1.x 는 바닥 높이만 봐서 묻혔음)
        // 0.13.58: 바닥은 그 자리 바닥 면 높이로 (방·자리마다 1~3cm 다른 것을 맞춤)
        return groundTop(x, z)
    }
    /// 그 자리 바닥(과 그 위 매트·방석)의 높이 — 지금 높은 곳에 있어도 바닥 쪽을 봄 (0.14.81 뛰어내릴 자리)
    private func groundTop(_ x: Float, _ z: Float) -> Float {
        let fy = s.room.floorY ?? pos.y
        if s.walkWorld?.hidesReal == true { return fy }
        let fyl = s.room.floorAt(x, z) ?? fy
        var y = fyl
        let w = SIMD3<Float>(x, fy, z)
        for p in s.props where p.kind == .fixed && p.heldBy == nil {
            if let t = p.top(at: w) { y = max(y, p.pos.y + t) }
        }
        return y
    }

    /// 몸이 그릇·계단·똥을 뚫고 서지 않게: 몸통(엉덩이~가슴 선분 + 반폭)이 겹치면 겹친 만큼 바깥으로 밀어냄.
    /// 길찾기는 몸 가운데 한 점만 피해서, 멈춰 선 자리·돌 때·먹는 그릇 옆 다른 그릇·사람을 따라올 때 몸이 그릇을 걸쳤음 (0.10.3)
    /// 다른 팸과 몸이 겹쳐 있으면 풀기 (0.13.55): 들었다 내려놓거나 같은 자리에 눕다 겹치면, 전엔 '더 들어가는 걸음'만 막고
    /// 이미 겹친 것은 그대로 두어 몇 분이고 한 몸처럼 겹쳐 있었음. 둘 중 한 팸만(깨어 있는 쪽, 같으면 정해진 순서) 비켜남 —
    /// 깨어 있고 한가하면 걸어서 곁으로, 아니면(자는 중·높은 곳) 몸을 조금씩(초당 6cm) 옮겨 맞닿을 만큼만
    private var unstackAt: Double = 0
    // 0.14.35 (0.14.84 부터 기기에서도 — 스타 먹는 동안·도카 서 있다 미끄러진 까닭을 다음 기록에서 가리려고): 몸을 옮긴 곳별 거리 — 장면 기록 '옮김'. '발 없이 미끄러짐'이
    // 걸음·일·몸 풀기(unstack)·물건 비키기(clearBody)·사람 비키기·틱 밖(세션) 중 어디서 오는지 가르려고
    private var moveLog: [(t: Double, src: String, d: Float)] = []
    private var travMoved: Float = 0
    private var tickEndXZ: SIMD2<Float>?
    private var tailXZ: SIMD2<Float>?
    private func noteMove(_ src: String, from p: SIMD2<Float>) {
        let d = simd_distance(xz, p)
        if d > 0.0002 { moveLog.append((s.now, src, d)) }
        if moveLog.count > 600 { moveLog.removeFirst(300) }
    }
    func movedLately(_ within: Double = 0.5) -> String? {
        var by: [String: Float] = [:]
        for m in moveLog where s.now - m.t <= within { by[m.src, default: 0] += m.d }
        let a = by.filter { $0.value > 0.002 }.sorted { $0.value > $1.value }
        return a.isEmpty ? nil : "옮김 " + a.map { String(format: "%@ %.1f", $0.key, $0.value * 100) }.joined(separator: " ")
    }
    private func unstack(_ dt: Float) {
        guard act != .held, act != .fall, s.now > unstackAt else { return }
        for o in others where o.act != .held && o.act != .fall && abs(o.pos.y - pos.y) < 0.12 {
            if act == .social && mate === o { continue }
            let gp = gap(to: o)
            guard gp < -0.02 else { continue }
            let meAwake = !(act == .sleep || pet.asleep), oAwake = !(o.act == .sleep || o.asleepNow)
            guard meAwake != oAwake ? meAwake : pid < o.pid else { continue }
            if meAwake && onPerch == nil && [.idle, .watch, .ask, .zoom].contains(act) {
                spot = outsidePack(xz + simd_normalize(xz - o.xz + SIMD2<Float>(1e-3, 0)) * 0.25)
                begin(.wander)
                unstackAt = s.now + 3
                return
            }
            var d = xz - o.xz
            if simd_length(d) < 1e-3 { d = SIMD2<Float>(-fwd.z, fwd.x) }
            let np = xz + simd_normalize(d) * min(-gp, 0.06 * dt)
            if let pc = onPerch {
                let l = SIMD3<Float>(np.x, pc.center.y, np.y) - pc.center
                guard abs(simd_dot(l, pc.ax)) < pc.half.x - 0.04, abs(simd_dot(l, pc.az)) < pc.half.y - 0.04 else { continue }
            } else if !s.room.nav.open && !s.room.nav.walkable(np.x, np.y) { continue }
            pos.x = np.x; pos.z = np.y
            return
        }
    }
    var asleepNow: Bool { act == .sleep || pet.asleep }

    /// 바닥 장난감을 몸으로 밀어냄 (0.13.55 — 한 규칙, 모든 팸·모든 장난감): 걷거나 돌다 몸(엉덩이~가슴 줄, 폭 7cm × 크기)에 닿으면
    /// 움직이는 빠르기만큼 굴러 비켜남. 전엔 물리 몸이 맞물릴 때만 밀려 어떤 건 건드려지고 대부분은 없는 듯 통과했음.
    /// 입에 문 것은 빼고, 지금 노는 장난감(target)은 몸통 밑에 들어간 때만 밀고, 가만히 누워 있을 땐 밀지 않음
    private func kickToys() {
        guard act != .held, act != .fall, onPerch == nil, s.walkWorld?.hidesReal != true, let fy = s.room.floorY else { return }
        // 0.13.59: 도는 중인지는 실제로 몸이 도는 빠르기로 — '돌기' 표시(turning)는 다른 일로 바뀐 뒤에도 남아 있을 수 있어, 가만 서 있는
        // 팸 곁의 장난감이 0.25초마다 밀려 슬금슬금 미끄러졌음. 미는 세기도 움직임만큼 (가만 돌 땐 살짝)
        let mv = moveRate
        let tr = abs(anim.turnRate)
        let turningNow = (turning || pivoting) && tr > 0.4
        guard mv > 0.04 || turningNow else { return }
        let f = SIMD2<Float>(fwd.x, fwd.z)
        // 0.14.33 (형선님 12/21 4번 '장풍·염력도 아니고'): 몸 줄에서 '7cm × 크기 + 장난감 잡히는 둘레(로프 10cm)'를 닿음으로 봐, 아기일수록
        // 몸 겉에서 5~10cm 떨어진 장난감이 밀렸음. 이제 그 순간 뼈 자리의 입·머리·네 발·몸통 마디를 작은 공으로 보고, 장난감 실제 모양 상자까지
        // 3차원 틈이 6mm 안일 때만 밈 (FamCore ToyTouch — 높이도 봄: 고개 든 입 밑 바닥 장난감은 입에 안 닿음). 모든 종·나이 같은 식
        let parts = toyParts()
        let frame = entity.parent
        // 0.14.9: 놀고 있는 장난감(target)은 지금 그 장난감으로 노는 일(장난감·가져오기·당기기·캣닢 등) 동안은 몸통 밑에 들어갔을 때만 밀어냄 —
        // 입·앞발이 닿는 앞쪽은 노는 동작이 맡음
        let playing = [Act.toy, .fetch, .tug, .scratch].contains(act)
        for t in s.props where t.kind == .toy && t.heldBy == nil && !t.inMouth && t !== carry {
            guard t.pos.y - fy < 0.15, s.now - t.kickAt > 0.25, simd_distance(SIMD2<Float>(t.pos.x, t.pos.z), xz) < 0.6 * g + t.radius else { continue }
            let mine = t === target && playing
            guard let h = ToyTouch.hit(parts, dist: { t.shapeDist($0, frame: frame) }, trunkOnly: mine) else { continue }
            if mine { dbg("놀던 장난감이 몸 밑 — 밀어냄") }
            // 닿은 부위에서 장난감 쪽으로 (닿은 곳이 장난감 속이면 몸 가운데에서)
            var dv = SIMD2<Float>(t.pos.x - h.part.p.x, t.pos.z - h.part.p.z)
            if simd_length(dv) < 1e-3 { dv = SIMD2<Float>(t.pos.x, t.pos.z) - xz }
            let dd = simd_length(dv)
            let n = dd > 1e-3 ? dv / dd : SIMD2<Float>(-f.y, f.x)
            let push = n * (min(0.25, 0.06 + mv * 0.5 + (turningNow ? tr * 0.05 : 0)) + mv * 0.6) + f * mv * 0.5
            t.kickAt = s.now
            s.simLog?.append(String(format: "%@ 장난감 밂 %@ · %@ 틈 %.1fcm", pet.name, t.base, "\(h.part.kind)", h.gap * 100))
            t.setVelocity(SIMD3<Float>(push.x, 0.04, push.y), spin: SIMD3<Float>(push.y, 0, -push.x) * 8)
        }
    }

    /// 0.14.33 장난감에 닿는 몸 부위 (방 뿌리 좌표): 입·머리·네 발바닥·몸통 세 마디. 반지름은 뼈대 단위(다 큰 말티즈 몸 기준)에 그 마디 굵기와
    /// 몸 크기를 곱함 — 아기는 머리가 크고 몸통이 굵은 것(Growth)도 그대로 따라감
    private func toyParts() -> [ToyPart] {
        let fr = entity.parent
        let gg = entity.scale.x
        func w(_ l: SIMD3<Float>) -> SIMD3<Float> { entity.convert(position: l, to: fr) }
        var a: [ToyPart] = []
        a.append(ToyPart(kind: .mouth, p: mouthWorld, r: 0.016 * skin.S[J.head].x * gg))
        a.append(ToyPart(kind: .head, p: headWorld, r: (cat ? 0.036 : 0.034) * skin.S[J.head].x * gg))
        let D = anim.D
        for (k, j) in J.paws.enumerated() where j < skin.T.count {
            let l = skin.T[j] + skin.R[j] * ((k < 2 ? D.pawFront : D.pawHind) * skin.S[j])
            a.append(ToyPart(kind: .paw, p: w(l), r: 0.015 * gg))
        }
        for j in [J.root, J.spine, J.chest] where j < skin.T.count {
            a.append(ToyPart(kind: .trunk, p: w(skin.T[j]), r: (cat ? 0.052 : 0.05) * skin.S[j].x * gg))
        }
        return a
    }

    /// 0.13.93 갇힘에서 빠져나오기 (모든 팸 · 모든 곳): 12초 넘게 15cm 도 못 움직였는데 그 사이 길이 세 번 넘게 막혔으면(살림·벽·잠든 팸 사이
    /// 구석에 끼어 '가려다 막힘'만 되풀이 — 렉 걸린 듯 보였음) 여러 쪽으로 몸이 실제로 지나갈 수 있는지(물건 모양·벽·사람·다른 팸·닫힌 문)
    /// 재어 가장 멀리 트인 쪽으로 걸어 나옴
    private func watchStuck() {
        let now = s.now
        if posLog.last.map({ now - $0.t >= 3 }) ?? true { posLog.append((now, xz)); if posLog.count > 6 { posLog.removeFirst() } }
        blockedLog.removeAll { now - $0 > 15 }
        // 0.14.0: 선 채로 걸으려다 막혔을 때만 (엎드려 쉬는 팸은 갇힌 게 아님 — 영상: 엎드린 채 '걷기'로 50cm 끌려 나갔음)
        // 0.14.11: 돌아다니기·부름만이 아니라 모든 일 — 구석(캣타워 뒤·살림 사이)에 내려앉아 고르는 일마다 길이 없으면 일만 바뀌고
        // (밥·물·놀이·쉬기 …) 돌아다니기는 안 골라 영영 못 나왔음 (0.14.10 기기, 타샤). 안김·떨어짐·잠·젖 먹이기·산책 줄·문 앞 기다림만 뺌
        guard escapeGoal == nil, onPerch == nil, ![Act.held, .fall, .sleep, .nurse, .heel, .gate].contains(act), anim.posture == standName, posLog.count >= 5,
              let first = posLog.first, now - first.t >= 12, blockedLog.count >= 3 else { return }
        guard posLog.allSatisfy({ simd_distance($0.p, first.p) < 0.15 }) else { return }
        let nav = s.room.nav
        let exSaved = nav.extra
        nav.extra = []
        defer { nav.extra = exSaved }
        let pen0 = solidScan(at: xz, yaw: yaw).pen
        var best: (q: SIMD2<Float>, d: Float)?
        var open = 0
        for k in 0..<16 {
            let a = Float(k) * .pi / 8
            let d = SIMD2<Float>(sin(a), cos(a))
            var far: Float = 0, prev = xz
            var dd: Float = 0.05
            while dd <= 0.6 {
                let q = xz + d * dd
                if nav.ready && !nav.open && !nav.walkable(q.x, q.y) { break }
                if solidScan(at: q, yaw: atan2(d.x, d.y)).pen > max(0.003, pen0) { break }
                if intoUser(q) || intoPack(q) { break }
                if let m = nav.mask, m.stepCrosses(prev, q) { break }
                far = dd; prev = q
                dd += 0.05
            }
            if far >= 0.3 { open += 1 }
            if far >= 0.2 && (best == nil || far > best!.d) { best = (xz + d * far, far) }
        }
        posLog.removeAll(); blockedLog.removeAll()
        // 0.14.0: 사방이 트였으면 갇힌 게 아님 (목표가 막혔을 뿐 — 다른 일을 고르면 됨). 전엔 사람 앞·넓은 바닥에서도 '갇힘'으로 보고
        // 0.5m 를 뒷걸음·게걸음으로 걸어 나갔음 (0.13.98 못 다가감 지킴이가 막힘을 더 자주 세면서 자주 나옴)
        guard open < 8, let b = best else { return }
        dbg("갇힘 — 트인 쪽으로 \(String(format: "%.2f", b.d))m")
        begin(.wander)
        escapeGoal = b.q
    }

    /// 0.14.2 멈춤 지킴이 (모든 팸 · 모든 일 · 모든 곳 — 매 화면 끝에 실제 몸 자리로 한 번에 봄): 걸음(걷기·자리 맞추기·제자리 돌기 무엇이든)이
    /// 걸려 있는데 같은 일을 하는 4초 동안 몸이 처음 자리에서 몇 cm(6cm + 크기×4cm)도 못 벗어나고 20° 도 못 돌았으면, 그 일은 막힌 것 —
    /// 걸음만 내리지 않고 하던 일을 그만둠(잠깐 쉬었다 다른 일을 고름).
    /// 전엔 막힘 지킴이가 함수마다 따로였음: 걷기(travel) 3.5초 · 돌기(face)·몸 막기(poseGuard) 0.6초 · 제자리 걸음(watchLoops) 1.2초 ·
    /// 갇힘(watchStuck) 12초(돌아다니기·부름만). 한 일 안에서 걷기 → 자리 맞추기(shuffle) → 돌기(face)를 오가거나, 지킴이가 걸음만 내리면
    /// 다음 화면에 그 일이 걸음을 다시 걸어, 서로의 시계를 되돌리며 어느 지킴이도 끝나지 않았음 (영상: 도카 장난감 바구니 2단계에서
    /// walk ↔ pivot_r 을 오가며 제자리). 걸음이 1초 넘게 내려가 있으면(정말 멈춤) 새로 셈
    private var noProgP = SIMD2<Float>(0, 0), noProgYaw: Float = 0, noProgAt: Double = 0, noProgTry: Double = -9, noProgAct: Act = .idle
    private func watchNoProgress() {
        let now = s.now
        let exempt: [Act] = [.held, .fall, .sleep, .heel, .hand, .trick, .tug, .social, .nurse, .petted]
        let wheel = act == .scratch && target?.base == "catwheel"
        let tunnelOut = act == .scratch && target?.base == "tunnel" && phase == 6       // 0.14.8: 터널 나가기는 스스로 막힘을 봄
        let young = baby || stage.rawValue < Stage.social.rawValue
        if anim.moving && !exempt.contains(act) && !wheel && !tunnelOut && !young && hopMove == nil && lunge == nil { noProgTry = now }
        // 0.14.3: 느린 걸음(살금살금 0.06m/s 남짓)은 1.2초에 몇 cm 만 가므로, 걸음 빠르기의 40% 를 '움직였다'로 봄 (돌기 걸음은 그대로)
        var reach: Float = 0.06 + 0.04 * g
        if let gn = anim.gait, !gn.hasPrefix("pivot") { reach = min(reach, max(0.02, 0.4 * abs(anim.gaitSpeed(gn)) * 1.2)) }
        let gap = max(0, now - noProgLast)
        noProgLast = now
        if now - noProgTry > 1 || act != noProgAct || simd_distance(xz, noProgP) > reach || abs(Q.adiff(yaw, noProgYaw)) > 0.35 {
            noProgP = xz; noProgYaw = yaw; noProgAt = now; noProgAct = act
            noProgRevert = 0; noProgPush = 0
            return
        }
        // 0.14.5: 걸음이 걸려 있던 시간만 셈 — 전엔 걸음이 내려진 뒤 1초 동안도 '제자리' 시간에 넣어, 걷거나 돌기를 마치고 곧바로
        // 가만히 하는 동작(패드 위 쉬 자세·냄새 맡기·먹기 등)을 1.2초 만에 끊었음. 깨몽이 패드에서 쉬 자세·소리만 내고 흔적 없이
        // 돌아섰다 다시 오기를 대여섯 번 되풀이한 원인 (영상 로그: '멈춤 지킴이: potty 3 - 1.2초 제자리', 걸음 없음)
        if !anim.moving { noProgAt = min(now, noProgAt + gap); return }
        // 0.14.3: 4초 → 1.2초 (사용자: 4초 동안 움찔거리며 서 있는 것은 너무 김). 걸음은 1.2초면 가장 느린 걸음으로도 10cm 넘게, 제자리 돌기는 20° 넘게 감
        guard now - noProgAt > 1.2 else { return }
        // 다음 영상에서 까닭을 바로 짚게: 돌기 빠르기·몸 막기 되돌림·밀려남 화면 수를 함께 남김
        let pr = anim.pivotRate.map { String(format: "%.1f", $0) } ?? "-"
        // 0.14.5: 테스트 표시 글상자 폭에 잘리지 않게 짧게, 숫자를 앞에 (영상에서 '되돌림' 수가 잘려 원인을 못 읽었음)
        dbg("멈춤: \(String(describing: act)) \(phase) \(anim.gait ?? "-") 되돌림\(noProgRevert) 밀림\(noProgPush) 돌기\(pr)")
        // 0.14.11 (24) 시뮬레이션 기록만: 높은 자리(해먹·가구 위)에서 끊겼는지 — 해먹 위 두 팸이 겹친 채 50초 남았던 까닭을 가리려고
        if onPerch != nil { s.simLog?.append("\(pet.name) 자리 위 멈춤: \(String(describing: act)) \(phase) \(anim.gait ?? "-") 되돌림\(noProgRevert) 밀림\(noProgPush)") }
        noProgAt = now; noProgTry = -9; noProgRevert = 0; noProgPush = 0
        stopMoving()
        turnGait = false; turning = false
        // 못 감과 같이 셈 — 같은 일이 30초 안에 두 번 막히면 20초 동안 스스로 다시 고르지 않음 (곧바로 같은 자리로 가 또 막히지 않게)
        var f = failN[act] ?? (n: 0, at: now)
        if now - f.at > 30 { f = (n: 0, at: now) }
        f.n += 1; f.at = now
        failN[act] = f
        if f.n >= 2 { blockedUntil[act] = now + 20; failN[act] = nil }
        begin(.idle, for: Double.random(in: 1...2, using: &Rng.g))
    }
    private var noProgRevert = 0, noProgPush = 0
    private var noProgLast: Double = 0

    /// 0.13.97 몸 막기 (모든 일 공통): 이 화면에 한 일(걷기·돌기·제자리 돌기·자리 맞추기·놀이 등 어떤 동작이든)이 몸을 물건 속으로
    /// 더 들어가게 했으면 되돌림. 돌기가 막히면 앞발(가슴) 또는 엉덩이를 축으로 돌아 봄 (벽 곁 개·고양이처럼 엉덩이를 돌려 방향을 바꿈).
    /// 전엔 걷는 길(travel)만 막아, 제자리 돌기·사람 쪽 보기·자리 맞추기가 몸을 바구니·계단 속으로 돌려 넣었고, 그 뒤 clearBody 가
    /// 걸음 없이 옆으로 밀어내 게걸음처럼 미끄러지거나(옆으로 걷기) 막혔다 밀렸다를 되풀이했음(렉 걸린 듯한 떨림·머리부터 꼬리까지 들락날락)
    /// 0.13.98: 물건 곁에 설 자리가 실제 방(스캔한 가구·벽·사람)에서 설 수 있는 곳인지 — 물건끼리만 보고 정한 자리가 실제 탁자 밑·벽 속이면
    /// 거기로 가려다 막혀 제자리에서 걷다 서다를 되풀이했음 (도카가 장난감 바구니 곁 탁자 앞에서)
    func roomStandOK(_ q: SIMD2<Float>) -> Bool {
        let nav = s.room.nav
        let ex = nav.extra
        nav.extra = []
        defer { nav.extra = ex }
        return (!nav.ready || nav.open || nav.walkable(q.x, q.y)) && !intoUser(q)
    }
    /// 이 움직임이 실제 방(스캔한 가구·벽·사람)의 설 수 없는 곳으로 더 들어가는지 (0.14.1 — 밀려남·걸어 비킴에 씀).
    /// 지금 자리도 설 수 없는 곳이면(가구 곁에 누워 있음 등) 가장 가까운 설 수 있는 칸에서 멀어지는 움직임만 막음
    func intoRoomSolid(_ from: SIMD2<Float>, _ to: SIMD2<Float>) -> Bool {
        if roomStandOK(to) { return false }
        if roomStandOK(from) { return true }
        let nav = s.room.nav
        guard nav.ready, !nav.open else { return false }
        let ex = nav.extra
        nav.extra = []
        defer { nav.extra = ex }
        guard let c = nav.nearest(from.x, from.y) else { return false }
        let t = nav.center(c)
        return simd_distance(to, t) > simd_distance(from, t) + 1e-5
    }
    /// 높은 곳으로 가는 일 중 아직 바닥을 걷는 단계 (0·1·2·10 — 뛰기 전) (0.13.97)
    private var onGroundForPerch: Bool { act == .perch && onPerch == nil && [0, 1, 2, 10].contains(phase) }
    /// 0.14.0 동작 자리 (모든 팸 · 모든 한 번 하는 동작): 그 동작에서 발이 선 자세보다 뻗는 만큼(ClipReach — tools/clip_reach.py 가 뼈로 잼)
    /// 앞·뒤·옆으로 몸을 늘려 물건·벽에 닿으면 그 동작을 하지 않음. 전엔 걸음·돌기만 막아, 바구니·계단 바로 앞에서 놀자 인사·앞으로 기지개·
    /// 덮치기·구르기를 해 앞발·몸이 물건 속으로 들어갔음. 물건에 닿으려고 하는 동작(앞발 치기·긁기·물기·파기·뛰기)은 뺌
    private static let contactClips: Set<String> = ["bat", "swat_up", "scratch_pad", "paw_at", "dig", "knead", "nose_push", "box_reach", "box_far",
                                                    "pick_up", "drop_toy", "tug", "chew", "lick_paw", "wake", "eat", "eat_lift", "drink",
                                                    "jump_up", "jump_down", "step_up", "step_down"]
    static var clipStep = true          // 0.14.76 (시험에서만 끔). 묻힘이 나온 자리 그대로 견줘 켬: 발 묻힘 12→0 (여섯 종 앞·뒤, 판 52329480118)
    func roomForClip(_ n: String) -> Bool {
        // 0.14.27 (형선님 3번 '젖병을 빨 때 소리도 움직임도 없을 때가 훨씬 많음'): 갓난 팸 동작(nb_ — 젖병 빨기·꼬물거림·젖 찾기)은 늘 제자리에서
        // 앞발만 조금 꼼지락거림. 갓난 팸은 거의 늘 제 잠자리(침대·담요) 위에 있어, 발이 뻗는 만큼 늘린 자리가 잠자리 테두리·곁 물건에 닿아
        // '물건·벽에 닿아 하지 않음'으로 빨기 동작(nb_nurse)이 막혔음 — 동작이 안 나오니 동작에 붙은 빠는 소리도 안 났음 (바닥 가운데선 됐음)
        if n.hasPrefix("nb_") { return true }
        guard !Dog.contactClips.contains(n), act != .held, act != .fall, onPerch == nil, hopMove == nil, s.walkWorld?.hidesReal != true,
              let r = (cat ? ClipReach.cat : ClipReach.dog)[n] else { return true }
        let e = r * g
        guard max(e.x, max(e.y, e.z)) > 0.015 else { return true }
        let f = SIMD2<Float>(fwd.x, fwd.z), sd = SIMD2<Float>(f.y, -f.x)
        let p0 = solidScan(at: xz, yaw: yaw).pen
        var qs: [SIMD2<Float>] = []
        if e.x > 0.015 { qs.append(xz + f * e.x) }
        if e.y > 0.015 { qs.append(xz - f * e.y) }
        if e.z > 0.015 { qs += [xz + sd * e.z, xz - sd * e.z] }
        let nav = s.room.nav
        let ex = nav.extra
        nav.extra = []
        defer { nav.extra = ex }
        // 0.14.76: 뻗는 발이 지금 디딘 곳보다 높은 것(쿠션 매트·담요·방석 둘레·스크래처) 위로 들어가도 하지 않음. 이런 낮은 것은 '몸이 부딪히는 조각'이
        // 없어 위 검사에 안 걸리는데, 다 뻗은 다리는 발을 그 높이로 올릴 수 없어 발이 속에 묻혔음 (깨몽 뒷다리 기지개 — 쿠션 매트 옆면으로 3cm)
        if Dog.clipStep {
            let side: Float = 0.04 * g
            let zf = max(0.04, anim.D.pawZ.x) * g, zb = min(-0.04, anim.D.pawZ.y) * g
            for (z, reach) in [(zf, e.x), (zb, -e.y)] {
                for x in [-side, side] {
                    let a = xz + f * z + sd * x
                    let y0 = supportY(a.x, a.y)
                    var to: [SIMD2<Float>] = []
                    if abs(reach) > 0.015 { to += [a + f * (reach * 0.5), a + f * reach] }
                    if e.z > 0.015 { to.append(a + sd * (x < 0 ? -e.z : e.z)) }
                    // 0.14.81: 뜨는 동작(깡충·덮치기)은 그동안 발을 면에 맞추지 않아, 발이 1~2cm 벌어지기만 해도 바로 곁 매트 속으로 들어감
                    // (439 기록 깨몽: 뒷발이 쿠션 매트 가장자리에서 1cm, 깡충마다 6cm 묻힘) → 네 발 둘레 2.5cm 도 봄
                    if n == "hop" || n == "pounce" {
                        let df: SIMD2<Float> = f * 0.025, ds: SIMD2<Float> = sd * 0.025
                        to.append(a + df); to.append(a - df); to.append(a + ds); to.append(a - ds)
                    }
                    for b in to where supportY(b.x, b.y) > y0 + 0.015 {
                        dbg("동작 \(n): 뻗는 발 자리에 높은 것이 있어 하지 않음")
                        return false
                    }
                }
            }
        }
        for q in qs where solidScan(at: q, yaw: yaw).pen > max(0.003, p0 + 0.001) || (nav.ready && !nav.open && !nav.walkable(q.x, q.y)) {
            dbg("동작 \(n): 물건·벽에 닿아 하지 않음")
            return false
        }
        return true
    }

    private func poseGuard(_ x0: SIMD2<Float>, _ y0: Float, _ post0: String) {
        guard act != .held, act != .fall, act != .perch || onGroundForPerch, onPerch == nil, hopMove == nil, post0 == anim.posture else { return }
        if act == .scratch && target?.base == "catwheel" && phase >= 2 { return }
        let moved = simd_distance(x0, xz) > 1e-5, turned = abs(Q.adiff(yaw, y0)) > 1e-5
        guard moved || turned else { return }
        let p1 = solidScan(at: xz, yaw: yaw).pen
        guard p1 > 0.002 else { return }
        let p0 = solidScan(at: x0, yaw: y0).pen
        guard p1 > p0 + 0.0005 else { return }
        if turned {
            // 같은 돌기를 가슴 또는 엉덩이를 축으로 — 그 자리에서 덜 묻히면 그쪽으로
            let f0 = SIMD2<Float>(sin(y0), cos(y0)), f1 = SIMD2<Float>(sin(yaw), cos(yaw))
            let base = moved ? xz - x0 : .zero
            for (k, r) in [(Float(1), 0.12 * g), (-1, 0.13 * g)] {
                let q = x0 + base + (f0 - f1) * (k * r)
                if solidScan(at: q, yaw: yaw).pen <= max(0.002, p0 + 0.0005) && !intoUser(q) { pos.x = q.x; pos.z = q.y; return }
            }
            // 0.13.98: 그래도 막히면 물건에서 비켜 나며 돌기 (호를 그리며 돎) — 전엔 여기서 돌기를 통째로 되돌려, 바구니 곁에서 돌아서려던
            // 팸이 돌다 멈추다를 되풀이(렉 걸린 듯)했음. 한 화면에 몸 크기 따라 1cm 안팎만
            let sc = solidScan(at: xz, yaw: yaw)
            if simd_length(sc.push) > 1e-4 {
                let u = simd_normalize(sc.push)
                for step: Float in [0.6, 1.2] {
                    let q = xz + u * min(sc.pen + 0.004, 0.35 * lastDt * step)
                    if solidScan(at: q, yaw: yaw).pen <= max(0.002, p0 + 0.0005) && !intoUser(q) && roomStandOK(q) { pos.x = q.x; pos.z = q.y; return }
                }
            }
        }
        pos.x = x0.x; pos.z = x0.y; yaw = y0
        noProgRevert += 1
        // 0.14.0: 되돌린 화면 수를 셈 — 0.6초 넘게 화면마다 되돌려지면(물건 사이에 끼어 돌지도 걷지도 못함) 걸음은 막힘으로 끝내고 돌기는 그만둠.
        // 전엔 travel 이 3.5초(못 다가감 지킴이) 동안 화면마다 돌기·걷기를 시도하고 되돌려져 발만 구르는 '렉 걸린 듯한' 떨림이 보였음
        if s.now - jamLast > 0.25 { jamSince = s.now }
        jamLast = s.now
    }
    private var jamSince: Double = 0, jamLast: Double = -9
    /// 몸 막기가 0.6초 넘게 줄곧 되돌리는 중 (끼어 있음)
    private var jammed: Bool { s.now - jamLast < 1.5 && jamLast - jamSince > 0.6 }

    private func clearBody() {
        guard act != .held && act != .fall && (act != .perch || onGroundForPerch) && onPerch == nil, s.walkWorld?.hidesReal != true else { return }
        let f2 = SIMD2<Float>(fwd.x, fwd.z)
        let a = xz - f2 * (0.13 * g), b = xz + f2 * (0.14 * g)
        let wid: Float = 0.055 * g
        var push = SIMD2<Float>(0, 0)
        // 0.13.86: 바닥 물건은 모두 실제 모양(정의서 Specs 조각 — Fit.overlap)으로 — 그릇·잠자리·화장실·계단·하우스 벽·터널 벽·캣타워 기둥·바구니·해먹·흐르는 물그릇
        let sp = solidScan(at: xz, yaw: yaw)
        // 0.13.93: 누운·앉은 채 물건에 몸이 묻혀 있으면(엎드리거나 돌다가 머리가 계단 옆면에 들어감) 미끄러뜨리지 않고 —
        // 묻히지 않는 쪽으로 몸을 조금 틀고(90° 안), 그래도 안 되면 일어나 걸어서 비킴
        let lowPose = ["side", "belly", "curl", "down", "rest", "sleep", "sit", "loaf"].contains(anim.posture)
        if sp.pen > 0.008 && lowPose && !anim.busy && !anim.moving {
            if let ty = lieTurn {
                let dy = Q.adiff(ty, yaw)
                if abs(dy) < 0.02 { lieTurn = nil } else { yaw += max(-1.2 * lastDt, min(1.2 * lastDt, dy)) }
                return
            }
            for dy: Float in [0.4, -0.4, 0.8, -0.8, 1.2, -1.2, 1.57, -1.57] where solidScan(at: xz, yaw: yaw + dy).pen < 0.002 {
                lieTurn = yaw + dy; return
            }
            if act != .sleep || sp.pen > 0.03 { anim.setPosture(standName) }
            return
        }
        lieTurn = nil
        // 0.14.12: 자세가 바뀌는 중(선 채→엎드림 등)이나 짧은 동작(냄새 맡기 등)을 하는 동안은 물건에 밀어내지 않음 — 그동안 초당 15cm로
        // 발 없이 밀려, 엎드리던 도카가 18cm·산책 중 냄새 맡던 도카가 13cm 미끄러졌음(0.14.11 로그). 동작이 끝나면 위 '누운 채 묻힘'
        // 처리(몸 틀기·일어서기)나 걸어서 비키기가 맡음. 다른 팸과 겹침은 그대로 떼어 놓음
        if !anim.busy { push += sp.push }
        for p in s.props where p.heldBy == nil && !p.inMouth && p.id == "poop" {
            let c = SIMD2<Float>(p.pos.x, p.pos.z)
            let ab = b - a
            let t = max(0, min(1, simd_dot(c - a, ab) / max(1e-6, simd_dot(ab, ab))))
            let q = a + ab * t
            let d = q - c, dl = simd_length(d), need = 0.035 + wid
            if dl < need {
                let n = dl > 1e-4 ? d / dl : SIMD2<Float>(-f2.y, f2.x)
                push += n * (need - dl)
            }
        }
        // 다른 팸과 몸이 겹쳐 있으면(둘 다 멈춰 있는 동안 자세가 바뀌어 커진 경우 등) 천천히 떼어 놓음 — 맞붙어 노는 짝은 조금 허용
        // 0.14.1: 누운·앉은 팸은 선 팸에게 밀리지 않음 — 선(걷는) 쪽이 다 비킴. 전엔 둘이 반씩 밀려, 가운데서 자던 타샤가 곁을 지나가는
        // 도카에게 걸음 없이 미끄러져 스캔한 가구 속까지 들어갔음
        let lowPoses: Set<String> = ["side", "belly", "curl", "down", "rest", "sleep", "sit", "loaf"]
        var petPush = SIMD2<Float>(0, 0)
        for o in others where (o.act != .held || heldInMyWay(o)) && o.act != .fall {
            let gp = gap(to: o)
            let allow: Float = (act == .social && mate === o && social == .wrestle) ? -0.025 * g : 0
            guard gp < allow else { continue }
            var n = xz - o.xz
            let nl = simd_length(n)
            n = nl > 1e-4 ? n / nl : SIMD2<Float>(-f2.y, f2.x)
            let meLow = lowPose, oLow = lowPoses.contains(o.anim.posture)
            let share: Float = o.act == .held ? 1 : (meLow == oLow ? 0.5 : (meLow ? 0 : 1))     // 안긴 팸은 안 밀림 — 내가 다 비킴 (0.14.11)
            push += n * (allow - gp) * share            // 둘이 반씩 (누운 쪽은 그대로, 선 쪽이 다)
            petPush += n * (allow - gp) * share
        }
        let pl = simd_length(push)
        // 0.13.97: 선 채 한가할 때(서기·둘러보기·돌아다니다 멈춤)는 걸어서 비킴 — 밀 쪽이 앞이면 걸어 나가고, 뒤면 뒷걸음, 옆이면 먼저 그쪽으로
        // 몸을 틂. 전엔 걸음 없이 옆으로 미끄러져 게걸음처럼 보였음. 다른 일 중엔 느리게(초당 15cm) 밀어냄
        let calm: Set<Act> = [.idle, .watch]
        // 0.14.35 (어울리기 중 '발 없이 미끄러짐' — 씨앗 고정 시뮬레이션 #74 에서 '옮김 clearBody' 로 확인): 어울리기(냄새·다툼·맞붙기)
        // 중에도 선 채 다른 팸 몸과 겹치면, 서로 마주 보거나 등진 겹침(미는 쪽이 앞·뒤)은 걸어서(뒷걸음) 떨어짐.
        // 전엔 한가할 때만 걸어 비키고 다른 일 중엔 초당 15cm 로 발 없이 밀려, 다가가 마주 서거나 돌아선 두 팸이 1초 넘게 미끄러져 벌어졌음.
        // 옆으로 미는 겹침은 몸을 틀어야 해서(어울리는 상대를 보던 고개가 돌아감) 예전처럼 천천히 밂
        let pp = simd_length(petPush)
        // 어울리기(.social)에서만 — 캣휠·노즈워크처럼 그 일이 몸 자리를 스스로 잡는 일에서도 걸어 비키게 했더니(#77) 그 일의 걸음과 엇갈려 겹침이 늘었음
        let byPets = act == .social && pp > 0.004 && pp > 0.5 * pl && (clearWalking || abs(simd_dot(push / max(pl, 1e-6), f2)) >= 0.5)
        if pl > 0.004, calm.contains(act) || byPets, anim.posture == standName, !anim.busy, !anim.moving || clearWalking {
            let u = push / pl, f = SIMD2<Float>(fwd.x, fwd.z)
            let c = simd_dot(u, f)
            if abs(c) < 0.5 && !clearWalking {
                let want = atan2(c >= 0 ? u.x : -u.x, c >= 0 ? u.y : -u.y)
                yaw += max(-1.6 * lastDt, min(1.6 * lastDt, Q.adiff(want, yaw)))
                return
            }
            let gait = c >= 0 ? gaitName(0) : "backup"
            if anim.gait != gait { anim.setGait(gait) }
            clearWalking = true
            // 0.14.0: 바라보는 쪽(앞·뒤)으로만 — 전엔 미는 쪽 그대로 옮겨 비스듬히 미끄러졌음
            let m = min(pl * abs(c), max(0.04 * g, abs(anim.speed)) * lastDt)
            let mv = f * (c >= 0 ? 1 : -1)
            let q = xz + mv * m
            if intoRoomSolid(xz, q) { return }        // 0.14.1: 가구·벽 속으로 걸어 비키지 않음
            pos.x = q.x; pos.z = q.y
            return
        }
        if clearWalking { clearWalking = false; if anim.gait == gaitName(0) || anim.gait == "backup" { anim.setGait(nil) } }
        if pl > 1e-4 {
            let m = min(pl, 0.15 * lastDt)                 // 조금씩만 (0.10.7 까지 한 화면에 25cm 까지 밀려 미끄러지듯 보였음)
            // 0.14.1: 밀려 가는 자리가 실제 방(스캔한 가구·벽·사람)에서 설 수 없는 곳이면 밀지 않음 — 전엔 물건·팸 겹침만 보고 밀어,
            // 가구 속으로 들어갔음. 이미 가구 곁(설 수 없는 칸)이면 가장 가까운 설 수 있는 칸에서 멀어지는 쪽만 막음
            let q = xz + push / pl * m
            if intoRoomSolid(xz, q) { return }
            pos.x = q.x
            pos.z = q.y
            noProgPush += 1
        }
    }

    /// 몸 점 (0.12.8): 뿌리(pos) 기준 앞뒤로 머리·가슴·허리·엉덩이 — 내 몸과 겹침은 이 점들로 셈 (도구로 잰 뼈 자리: 입 +0.19, 꼬리뿌리 −0.15)
    /// 0.12.7 까지는 뿌리 한 점에 '몸 반 길이(0.15g)'를 더한 원으로만 봐서, 옆에 붙은 팸도 막히고(다리 쪽 원이 커서) 머리는 못 셌음
    private func bodyPts(_ q: SIMD2<Float>) -> [(SIMD2<Float>, Float)] {
        let f = SIMD2<Float>(sin(yaw), cos(yaw)), r = 0.055 * g + 0.008
        return [(q + f * 0.16 * g, 0.04 * g + 0.006), (q + f * 0.06 * g, r), (q - f * 0.04 * g, r), (q - f * 0.12 * g, r * 0.9)]
    }
    /// 몸이 내 몸 안으로 들어간 깊이 (+ 면 겹침)
    private func userDepth(_ q: SIMD2<Float>) -> Float {
        guard !s.userCaps.isEmpty else { return -1 }
        var d: Float = -1
        for (p, r) in bodyPts(q) { d = max(d, s.userDepth(p, r)) }
        return d
    }
    /// 머리를 뺀 몸통(가슴·허리·엉덩이)만의 겹침 — 비켜날지 정할 때 (0.12.9: 머리가 다리에 닿는 건 자연스러운데(다리에 턱 괴기·비비기)
    /// 0.12.8 은 머리까지 세어, 내게 다가와 선 팸이 1.5초 뒤 비켜났다가 다시 오기를 되풀이했음)
    private func trunkDepth(_ q: SIMD2<Float>) -> Float {
        guard !s.userCaps.isEmpty else { return -1 }
        var d: Float = -1
        for (p, r) in bodyPts(q).dropFirst() { d = max(d, s.userDepth(p, r)) }
        return d
    }
    /// 이 자리로 옮기면 내 몸에 더 깊이 들어가는지 (지금보다 깊어질 때만 참 — 이미 겹친 팸이 밖으로 나가는 걸음은 막지 않음)
    private func intoUser(_ q: SIMD2<Float>) -> Bool {
        let b = userDepth(q)
        return b > 0.004 && b > userDepth(xz) + 1e-4
    }
    /// 내 몸통(엉덩이 — userCaps 첫째)에만 더 깊이 들어가는지 (다리 어림 자리는 셈하지 않음)
    private func intoUserHip(_ q: SIMD2<Float>) -> Bool {
        guard let c = s.userCaps.first else { return false }
        func dep(_ x: SIMD2<Float>) -> Float {
            var d: Float = -1
            for (p, r) in bodyPts(x) { d = max(d, c.r + r - PlaySession.segNear(p, c.a, c.b).0) }
            return d
        }
        let b = dep(q)
        return b > 0.004 && b > dep(xz) + 1e-4
    }
    /// 목표가 내 몸 안이면 몸 바깥 가장 가까운 곳 (팸이 있는 쪽으로)
    private func outsideUser(_ t: SIMD2<Float>) -> SIMD2<Float> {
        s.outsideUser(t, 0.12 * g + 0.03, side: xz)          // 가슴(뿌리 앞 0.06g, 두께 0.055g)까지 몸 밖에 서도록
    }

    /// 내가 선 채로 팸이 있는 자리에 1초 넘게 머물면 팸이 '걸어서' 비켜남 (0.10.8).
    /// 0.10.7 은 내 몸 둘레에 들어온 팸을 걸음 없이 밀어내서, 다가가거나 손을 뻗기만 해도(머리가 앞으로 나가면)
    /// 발도 안 움직이고 스케이트 타듯 미끄러져 멀어졌음 → 밀어내기를 없애고, 손을 뻗는 중·앉아 있을 때·만지는 중엔 그대로 둠
    static var yieldFarOn = true           // 견줌 시험(testYieldUser) 통과: 되풀이 5 → 0
    private var yieldFrom = SIMD2<Float>(9e9, 9e9), yieldNext: Double = 0
    private func yieldToUser() {
        guard act == .idle || act == .watch || act == .wander, !touching, !baby, onPerch == nil, s.room.floorY != nil else { overT = 0; return }
        if s.userMode == 0 {
            // 서 있는 나: 1초 넘게 제자리인데 팸 몸이 내 발 둘레와 겹치면 비켜남
            let u = SIMD2<Float>(s.userPos.x, s.userPos.z)
            guard simd_distance(u, userRef) < 0.1 else { userRef = u; userStillAt = s.now; return }
            guard s.now - userStillAt > 1.0 else { return }
        } else {
            // 앉은 나 (0.12.8): 앉은 지 3초 넘었고, 팸 몸이 다리·엉덩이와 1.5초 넘게 겹쳐 있으면 걸어서 비켜남
            // (0.12.7 까지는 앉아 있으면 비키지 않아, 뻗은 다리 위에 그대로 서 있거나 누워 있었음)
            guard s.now - s.userModeAt > 3 else { return }
        }
        if s.room.hands.contains(where: { $0.seen && simd_distance($0.palm, bodyWorld) < 0.5 }) { overT = 0; return }
        if trunkDepth(xz) > 0.03 { overT += lastDt } else { overT = 0; return }
        guard overT > (s.userMode == 0 ? 0.01 : 1.5) else { return }
        overT = 0
        var out = s.outsideUser(xz, 0.16 * g + 0.08, side: xz)
        if Dog.yieldFarOn {
            // 0.14.86 (443 기록 깨몽: 선 내 발치에서 1.07초마다 일어섰다 엎드리기를 56초): 비킬 자리가 11cm 앞인데 걸음은 10cm 앞이면 '닿음'으로 끝나
            // 한 발도 안 비켰고, 1초 뒤 또 비키라 했음 → 닿음 거리만큼 더 간 자리로 (거기도 내 몸이면 전처럼). 그래도 못 비켰으면 6초 뒤에 다시
            if s.now < yieldNext { return }
            if simd_distance(xz, yieldFrom) < 0.03 { yieldNext = s.now + 6 }
            yieldFrom = xz
            let v = out - xz, l = simd_length(v), far = l > 1e-3 ? xz + v / l * (l + 0.1) : out
            let nav = s.room.nav
            if s.userDepth(far, 0.12 * g) <= 0, nav.open || !nav.ready || nav.walkable(far.x, far.y) { out = far }
        }
        spot = out
        userStillAt = s.now
        begin(.wander)
    }
    private var overT: Float = 0
    private var userRef = SIMD2<Float>(0, 0), userStillAt: Double = 0

    /// 같은 되풀이 동작이 비현실적으로 길게 이어지지 않게 (0.10.4):
    /// ① 걸음 없이 제자리에서 몸만 도는 걸음(turnGait)이 3초 넘으면 멈춤
    /// ② 놀이·조르기·땅 파기 같은 되풀이 동작이 정한 시간보다 길면 끝내고 다른 일을 고름
    ///    (잠·먹기·마시기·씹기·안기기·쓰다듬기처럼 끝나는 때가 따로 있는 것은 제외)
    private func watchLoops() {
        // 제자리 걸음: 걸음 동작인데 1.2초 동안 걸음 빠르기의 30% 도 못 움직이고 돌지도 않았으면 걸음을 멈춤 (0.10.7)
        if anim.moving && !turnGait {
            if simd_distance(xz, mvRef) > max(0.02, 0.3 * anim.speed * 1.2) || abs(Q.adiff(yaw, mvYaw)) > 0.5 { mvRef = xz; mvYaw = yaw; mvAt = s.now }
            else if s.now - mvAt > 1.2 { stopMoving(); path.removeAll(); mvAt = s.now }
        } else { mvRef = xz; mvYaw = yaw; mvAt = s.now }
        if turnGait && path.isEmpty {
            if turnSince == 0 { turnSince = s.now }
            else if s.now - turnSince > 3 { turnSince = 0; turnGait = false; turning = false; anim.setGait(nil) }
        } else { turnSince = 0 }
        let c = anim.current
        if c != clipName { clipName = c; clipSince = s.now; return }
        let limit: Double
        switch c {
        case "shake_toy", "bow_wiggle", "greet_jump", "dig", "spin_l", "spin_r", "alert", "belly_wriggle": limit = 8
        case "wiggle", "beg_paws", "sniff_ground", "nb_root", "nb_squirm": limit = 12
        case "lick_paw", "tug": limit = 25
        default: return
        }
        guard s.now - clipSince > limit, act != .held, act != .petted else { return }
        clipSince = s.now
        anim.stop()
        if act != .sleep && act != .eat && act != .drink && act != .potty { begin(.idle, for: Double.random(in: 1...3, using: &Rng.g)) }
    }

    /// 삑삑이: 무는 대로 삑삑 (한 번 물 때 1~3번) + 입도 그만큼 깨묾
    private func squeakBurst(_ n: Int) {
        var env: [Float] = []
        for k in 0..<n {
            squeakQ.append(s.now + Double(k) * 0.17 + Double.random(in: 0...0.04, using: &Rng.g))
            env += [0.3, 0.8, 1, 0.9, 0.5, 0.2, 0, 0, 0, 0]
        }
        anim.speak(env, rate: 1)
    }
    private var squeakQ: [Double] = []
    private var fxGap: [String: Double] = [:]          // 같은 효과음 사이 최소 간격
    private var nextSqueak: Double = 0
    private var ballNudges = 0

    /// 사람이 손으로 삑삑이를 쥠: 귀 쫑긋하고 돌아봄, 놀 기분이면 달려옴
    /// 건강 관리 물건을 받음 (0.13.9 — 보관함에서 이 팸 몫으로 꺼내 손으로 씀): 효과를 적용하고 작게 반응 (약은 냠냠)
    func cared(_ item: String) {
        var p = pet
        switch item {
        case "wipes": p.clean = min(1, p.clean + 0.2)
        case "probiotic": p.health = min(1, p.health + 0.03)
        default: Care.apply(item, to: &p)
        }
        pet = p
        if Prop.careMouth.contains(item) && item != "toothpaste" { fx("chomp", gain: -12); anim.overlay("chew_head") }
        else if item == "vaccine" { fx(cat ? "mewl" : "whimper", gain: -20) }     // 따끔해서 작게 낑
        else if item == "nailclip" {
            // 발톱 깎기 (0.13.84): 똑똑 소리. 덜 친하면 싫어서 움찔하고 사랑이 조금 줄어듦 (간식을 함께 주면 좋음)
            fx("clink", gain: -14)
            if p.bond < 0.4 { anim.overlay("ear_back"); pet.love = max(0, pet.love - 0.03) }
        } else if item == "earclean" {
            // 귀 닦기: 다 닦고 나면 머리를 털어 냄
            if anim.posture == standName || anim.posture == "sit" { anim.overlay("shake_head") }
        }
    }

    func heardSqueak(_ p: Prop) {
        if baby || stage.rawValue < Stage.social.rawValue { if act != .sleep { anim.overlay("ear_perk") }; return }
        if act == .sleep { if pet.energy > 0.5 && Float.random(in: 0...1, using: &Rng.g) < 0.3 { begin(.idle, for: 1.5); anim.play("wake", then: "down"); pet.asleep = false }; return }
        guard act == .idle || act == .wander || act == .watch || act == .ask || act == .come else { return }
        anim.overlay(Bool.random(using: &Rng.g) ? "tilt_l" : "tilt_r")
        if simd_distance(p.pos, pos) > 1.2 && pet.energy > 0.25 && Float.random(in: 0...1, using: &Rng.g) < 0.5 + 0.4 * pet.bond {
            begin(.come); phase = 0
        }
    }

    /// 안겨 있는지 (손이 강아지를 가리지 않게 화면에서 손 보이기를 끔)
    var holding: Bool { act == .held }
    /// 이 물건 위에 있는지 (강아지가 올라가 있는 잠자리는 손으로 옮겨지지 않게)
    func isOn(_ p: Prop) -> Bool { p.top(at: pos) != nil }

    /// 손이 몸에 닿은 자리 (세계, 닿지 않았으면 nil)
    private(set) var touchPointW: SIMD3<Float>?
    /// 거품을 마지막으로 문지른 때 (0.13.81 — 문지르는 동안 거품이 출렁이고 손 둘레로 비눗방울이 피어오름, PlaySession.foamShow)
    private(set) var foamRubAt: Double = 0
    private var latherAt: Double = 0
    /// 거품 문지르는 소리 (0.13.81): 전엔 샴푸를 짤 때 한 번만 소리가 나고 문지르는 동안은 조용했음
    private func lather() {
        foamRubAt = s.now
        guard s.now > latherAt else { return }
        latherAt = s.now + Double.random(in: 0.34...0.46, using: &Rng.g)
        let bank = SoundBank.shared
        bank.play(bank.has("lather") ? "lather" : "brush", on: entity, gain: -14, speed: Double.random(in: 0.92...1.08, using: &Rng.g))
    }

    /// 볼일 자리(배변 패드·모래 화장실) 위에서 쉬지 않기 (0.13.81 — 모든 팸, 강아지·고양이): 볼일이 아닌데 몸(가운데·앞·뒤)이 그 위에 걸친 채
    /// 멈춰 서면 곁 바닥으로 비켜 섬. 전엔 걷다 멈춘 자리가 패드면 그 위에 그대로 앉고·엎드리고·쉬었음 (실제 강아지·고양이는 볼일 자리에서 쉬지 않음)
    private var toiletOffAt: Double = 0
    private func stepOffToilet() -> Bool {
        guard s.now > toiletOffAt, onPerch == nil, !baby, !s.hiddenForWalk, s.walkWorld?.hidesReal != true else { return false }
        let f = SIMD3<Float>(fwd.x, 0, fwd.z) * (0.12 * g)
        guard let t = s.props.first(where: { ($0.base == "pad" || $0.base == "litterbox") && $0.heldBy == nil && $0.entity.isEnabled
            && ($0.top(at: pos) != nil || $0.top(at: pos + f) != nil || $0.top(at: pos - f) != nil) }), let h = t.footHalf else { return false }
        toiletOffAt = s.now + 6
        let c = SIMD2<Float>(t.pos.x, t.pos.z)
        let r = simd_length(h) + 0.16 * g + 0.08
        var d = xz - c
        d = simd_length(d) > 0.02 ? simd_normalize(d) : SIMD2<Float>(fwd.x, fwd.z)
        let nav = s.room.nav
        for k in [0, 1, -1, 2, -2, 3, -3, 4] {
            let a = Float(k) * .pi / 4
            let q = c + SIMD2<Float>(d.x * cos(a) - d.y * sin(a), d.x * sin(a) + d.y * cos(a)) * r
            guard nav.open || !nav.ready || nav.walkable(q.x, q.y), s.userDepth(q, 0.12 * g) <= 0,
                  !s.props.contains(where: { ($0.base == "pad" || $0.base == "litterbox") && $0.heldBy == nil && $0.top(at: SIMD3<Float>(q.x, $0.pos.y, q.y)) != nil }) else { continue }
            if anim.posture != standName && !anim.busy { anim.setPosture(standName) }
            spot = q
            begin(.wander)
            return act == .wander
        }
        return false
    }

    /// 이 점(세계 좌표)이 강아지 몸(관절들을 감싼 상자 + 털 두께) 가까이인지 — pad 는 세계 m (0.10.15 탭 거르기)
    func nearBody(_ w: SIMD3<Float>, pad: Float) -> Bool {
        guard entity.isEnabled else { return false }
        let l = entity.convert(position: w, from: nil)
        var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
        for t in skin.T { lo = simd_min(lo, t); hi = simd_max(hi, t) }
        let g = max(0.2, entity.scale.x)
        let m = SIMD3<Float>(repeating: 0.07 + pad / g)          // 털 7cm(모델 크기 1 기준) + 여유
        let a = lo - m, b = hi + m
        return l.x >= a.x && l.y >= a.y && l.z >= a.z && l.x <= b.x && l.y <= b.y && l.z <= b.z
    }

    // MARK: 행동 바꾸기
    /// 물건 곁에 다가가 설 자리 (0.13.86): 지금 쪽에서 가까운 차례로 둘레 16 방향을 보고, 물건을 바라보고 선 몸이 다른 물건·가구·다른 팸·내 몸과
    /// 겹치지 않는 곳. 0.13.85 까지는 늘 '물건 → 지금 내 쪽' 한 방향이라, 그쪽에 잠자리·다른 그릇이 있으면 그 자리에 닿지 못한 채
    /// 다가가기 → 밀려남을 되풀이하며 제자리에서 움찔거렸음 (물그릇 옆 잠자리)
    private var apSpot: SIMD2<Float>?, apFor = SIMD2<Float>(0, 0)
    /// 그릇 밀기 (0.13.90): 그릇 곁 어디에도 몸이 겹치지 않고 설 자리가 없으면(살림 틈에 끼임) 가장 덜 막힌 쪽에 서서 코로 밀어
    /// 둘레 살림에서 먼 쪽으로 12cm 옮김 — 정의서 검사(testFeedApproach)와 같은 규칙(Fit.nudge), 한 그릇에 세 번까지
    private var bowlPush: (p: Prop, stand: SIMD2<Float>, from: SIMD2<Float>, to: SIMD2<Float>, t: Float)?
    private var bowlPushN: [ObjectIdentifier: Int] = [:]
    private func nudgeBowl(_ b: Prop, _ rim: Float) -> SIMD2<Float>? {
        let id = ObjectIdentifier(b)
        guard (bowlPushN[id] ?? 0) < 3, let pl = b.placed else { return nil }
        let others = s.props.filter { $0 !== b && $0.heldBy == nil && !$0.inMouth && $0.kind != .toy && $0.kind != .tool }.compactMap { $0.placed }
        guard let v = Fit.nudge(pl, others: others) else { return nil }
        let to = pl.o + v * Fit.nudgeStep
        let nav = s.room.nav
        if nav.ready && !nav.open && !nav.walkable(to.x, to.y) { return nil }
        // 밀 자리: 그릇 둘레에서 몸이 가장 덜 겹치는 쪽
        var best: (q: SIMD2<Float>, pen: Float)?
        for k in 0..<16 {
            let a = Float(k) * .pi / 8, d = SIMD2<Float>(sin(a), cos(a))
            let q = pl.o + d * rim
            if nav.ready && !nav.open && !nav.walkable(q.x, q.y) { continue }
            let pen = solidScan(at: q, yaw: atan2(-d.x, -d.y)).pen
            if best == nil || pen < best!.pen { best = (q, pen) }
        }
        guard let st = best?.q else { return nil }
        bowlPushN[id, default: 0] += 1
        bowlPush = (b, st, pl.o, to, 0)
        return st
    }
    private func approachSpot(_ p: Prop, dist: (SIMD2<Float>) -> Float, prefer: SIMD2<Float>? = nil, clear: Bool = false) -> SIMD2<Float>? {
        let c = SIMD2<Float>(p.pos.x, p.pos.z)
        if let q = apSpot, simd_distance(apFor, c) < 0.03 { return q }
        let nav = s.room.nav
        let from = prefer ?? xz                 // 0.13.91: 이쪽에 가까운 자리를 먼저 (노즈워크: 냄새 나는 간식 쪽)
        var here = from - c
        here = simd_length(here) > 0.01 ? simd_normalize(here) : SIMD2<Float>(-fwd.x, -fwd.z)
        let a0 = atan2(here.x, here.y)
        var best: (q: SIMD2<Float>, sc: Float)?
        // 0.13.90: 설 자리는 길찾기 원(물건 둘레 여유)이 아니라 몸과 물건 조각의 실제 겹침(Fit.overlap)으로 봄 — 원은 길을 낼 때만.
        // 전엔 원 안이면 버려, 원이 넉넉한 물건(바구니) 곁엔 설 자리가 하나도 없거나 먼 쪽 모서리만 남았음
        let exSaved = nav.extra
        nav.extra = []
        defer { nav.extra = exSaved }
        for k in 0..<16 {
            let a = a0 + Float(k) * .pi / 8
            let d = SIMD2<Float>(sin(a), cos(a))
            let q = c + d * dist(d)
            if nav.ready && !nav.open && !nav.walkable(q.x, q.y) { continue }
            if solidScan(at: q, yaw: atan2(-d.x, -d.y)).pen > 0.004 { continue }
            if others.contains(where: { $0.act != .held && simd_distance($0.xz, q) < 0.2 * $0.size + 0.15 * g }) { continue }
            if intoUser(q) { continue }
            if clear && !spotFree(q, yaw: atan2(-d.x, -d.y)) { continue }
            let turn = abs(Q.adiff(a, a0))
            let sc = simd_distance(from, q) + 0.12 * turn
            if best == nil || sc < best!.sc { best = (q, sc) }
        }
        guard let b = best else { return nil }
        apSpot = b.q; apFor = c
        return b.q
    }
    /// 0.14.68 시킨 재주가 하기 전에 다른 일로 바뀌면 무엇이 끊었는지 (바꾼 줄 번호) — '알아들었는데 하지 않음' 기록의 '앞서'에 함께 나옴
    private var toyFrom: Double = 0
    private func begin(_ a: Act, for dur: Double = 0, ln: Int = #line) {
        if act == .ask, phase >= 20, let c = cmdCheck, a != .ask, (trickDone[c.k] ?? -99) < c.at {
            dbg("재주 끊김: \(anim.posture) → \(String(describing: a)) (줄 \(ln))")
        }
        if s.simLog != nil {
            if act != .toy, a == .toy { toyFrom = s.now }
            if act == .toy, a != .toy {
                s.simLog?.append(String(format: "%@ 장난감 놀이 끝: %@ %ld단계 → %@ (줄 %ld) · %.1f초 · 거리 %.0fcm %@ · 물려던 기록 %@", pet.name, target?.base ?? "-", phase, String(describing: a), ln, s.now - toyFrom,
                                        target.map { simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), xz) * 100 } ?? -1, travWhy, pickLog))
            }
        }
        // 0.14.11 (24) 시뮬레이션 기록만: 높은 자리 위에서 쉬기(perch)가 다른 일로 바뀌는 때 (해먹 겹침 까닭 가리기)
        if act == .perch, a != .perch, a != .held, a != .fall, onPerch != nil, s.simLog != nil {
            s.simLog?.append("\(pet.name) 자리 위 perch \(phase) → \(String(describing: a))")
        }
        if act == .nurse, a != .nurse { nurseEnd("끊김 → \(String(describing: a))") }
        apSpot = nil; bowlPush = nil; escapeGoal = nil; lieGoal = nil; asideFast = false
        comeStop = nil; perchCalled = false          // 0.14.7: 부르기로 정한 값은 그 일을 시작한 뒤에 다시 넣음
        hopPlan = nil; hopRetried = false; perchTapY = nil
        stairWay = nil; leapPlan = nil; stairBoard = nil; edgeWalk = 3
        tunnelOther = false; tunnelFrom = nil; towerAll = []
        // 0.14.8: 노리며 살금살금(stalk, 0.07m/s) 걷던 표시는 새 일마다 끔 — 노리던 일(장난감·벌레·깃털)이 그 일 안의 길로 끝나지 않고
        // 다른 데서 끊기면(부름·멈춤 지킴이·다른 일 고르기 등) 켜진 채 남아, 그 뒤 모든 느린 걸음이 살금살금이 됐음
        // (영상: 타샤 'scratch(scratcher) 0 · 걸음 stalk · 0.07m/s'로 스크래처까지 아주 천천히). 노리는 일은 단계마다 다시 켬
        stalking = false
        if let t = target, t.base == "catwheel" { t.wheelDriven = false }          // 캣휠에서 다른 일로 — 바퀴는 천천히 멈춤
        plannedRim = 0; plannedVy = 0.8
        if a != .perch { upPlan = nil }
        if a != .scratch { kibble?.isEnabled = false }
        // 0.13.80: 벌레를 보며 뒷발로 일어서 있다가 다른 일로 넘어가면 내려섬 (선 자세로 이어 감)
        if act == .prey && a != .prey && preyRear { preyRear = false; if anim.posture == "hind" { anim.setPosture(standName) } }
        // 스스로 고른 일이 요즘 계속 막혔으면 대신 그 자리에서 쉬며 다른 작은 행동 (사람이 시킨 일은 그대로)
        if thinking, a != .idle, a != .potty, a != .sleep, let b = blockedUntil[a], s.now < b {
            thinking = false
            // 0.13.60: 탐험 중엔 짧게(1~2초) 서서 둘러보고 다른 일 — 전엔 3~7초 쉬며 엎드리기도 해, 길이 막힌 벌레·선반을 고를 때마다
            // 멈춰 쉬는 것처럼 보였음(탐험 중 '가만있다가 한참 뒤에야 조금 움직임')
            if s.explorePid == pid && cat { begin(.idle, for: Double.random(in: 1...2, using: &Rng.g)); return }
            begin(.idle, for: Double.random(in: 3...7, using: &Rng.g))
            fidget()
            return
        }
        // 0.14.31 (형선님 5번): 나이·몸 꼴에 안 맞는 일은 어느 길로 와도 시작하지 않음 (FamCore Behave — 사람이 시킨 일·안김·떨어짐은 그대로)
        if let b = behaveOf(a), !may(b) {
            tallyUp("bh_block_" + b.rawValue)
            if s.simLog != nil, s.now > bhNoteAt { bhNoteAt = s.now + 5; s.simLog?.append("\(pet.name) 나이·몸 꼴로 안 함: \(b.rawValue) (\(Int(age))일)") }
            target = nil
            begin(.idle, for: Double.random(in: 2...4, using: &Rng.g))
            return
        }
        // 0.14.51: 하던 일이 무엇이었든 물고 노는 일이 아닌 것으로 바뀌면 내려놓음 — 전엔 장난감 놀이·물어 오기·당기기에서 바뀔 때만 내려놓아,
        // 장난감 바구니에서 꺼내 옮기는 중(scratch)에 딴 일로 바뀌면 문 채로 끝없이 있었음. 이 함수를 거치지 않는 길은 holdCheck 가 화면마다 봄
        if a != .toy && a != .fetch && a != .tug { dropCarry(soft: dropAt > 0 || act == .scratch) }
        if act == .eat || act == .drink || act == .nurse { anim.stop() }
        noteMeal()
        // 0.13.66: 붙든 되풀이 동작(조르기 엉덩이 들기·꾹꾹이·배 비비기 등)은 그 일이 끝나면 함께 끝냄 — 전엔 다음 일로 넘어가도 계속 붙들고 있어
        // 걸음이 '바쁨'으로 막혔음: 공을 든 손을 보며 엉덩이를 들고 조르던 강아지는 공을 던져도 14초 동안 그 자세로 꼼짝 않다가 그만뒀음
        // (던진 공에 아무도 반응하지 않던 까닭 — 조르던 팸이 가장 하고 싶어 하니 늘 그 팸이 맡았음)
        if anim.holding { anim.stop() }
        holdStopAt = 0
        anim.overlay(nil)
        if act == .sleep && a != .sleep { pet.asleep = false }
        script = []; scriptFace = nil; routine = nil
        if a != .sleep { bedWaitUntil = 0; bedWhined = false; bedWaitSpot = nil }
        if [.sleep, .eat, .drink, .toy, .fetch, .trick, .petted, .held, .tug, .potty, .nurse].contains(a) { calmStreak = 0 }      // 가라앉기 셈 다시 (0.13.77)
        if a == .trick && act != .trick { approachDone = false }
        if a == .held || a == .fall { houseExit = nil }            // 들어 올리면 하우스 밖 (0.13.83)
        if act == .scratch && a != .scratch, target?.base == "snuffle" { anim.stop() }
        landThumped = false
        act = a
        actT = 0
        phase = 0
        watchOut = nil
        if kneadState == 2 { anim.stop() }
        kneadState = 0; kneadNext = 0
        // 코카스패니얼(냄새로 사냥하던 조렵견)은 돌아다닐 때 대부분 코를 땅에 대고 냄새를 따라감 (0.13.6)
        // 0.13.69: 냄새 맡으며 걷기(고개를 바닥까지 숙임)는 가끔만 — 0.13.65 에 넣은 일과(순찰·문 냄새·땅 파기·물건 냄새)가 가는 길 내내
        // 고개를 숙이게 해, 원래 잦던 비율(코카 75%)과 겹쳐 걸을 때 90% 가까이 바닥만 보고 다녔음. 냄새는 닿은 곳에서 맡음
        sniffy = a == .wander && Float.random(in: 0...1, using: &Rng.g) < by(breed.scent, 0.3, 0.15)
        sniffEnd = s.now + Double.random(in: 2...5, using: &Rng.g)
        prancy = (a == .come || a == .greet) && pet.mood > 0.6 && Float.random(in: 0...1, using: &Rng.g) < 0.5
        // 0.13.46: 팸마다 제 빠르기(tempo) — 정해진 시간(조르기 6초 등)이 모두 같아 여러 팸이 같은 때 와서 같은 때 툭툭 치고 같은 때 돌아섰음.
        // 종·나이·제 성격(아이디로 정해진 값)마다 머무는 시간이 다르고, 매번도 조금씩 다르게
        until = dur > 0 ? s.now + dur * tempo * Double.random(in: 0.75...1.3, using: &Rng.g) : 0
        stuckN = 0; reGoalN = 0; roaming = false; aheadFail = 0; hitSince = nil; outYaw = nil; outN = 0; fz = nil; fzRun = 0
        turning = false; turnGait = false
        // 0.14.5: 오르는 중이 아닌 일로 바뀌면 남은 이어 오를 면은 버림 (그만둔 오르기의 다음 칸으로 나중에 엉뚱하게 뛰지 않게)
        if a != .perch { stairQ = [] }
        pickTarget = nil
        if a != .wander && a != .come && a != .fetch && a != .zoom && a != .heel { stopMoving() }
    }

    private func dropCarry(soft: Bool = false) {
        dropAt = 0
        guard let c = carry else { return }
        carry = nil
        c.inMouth = false
        c.setMode(.dynamic)
        c.setVelocity(soft ? fwd * 0.04 + SIMD3<Float>(0, -0.05, 0) : fwd * 0.3 + SIMD3<Float>(0, 0.2, 0))
        anim.overlay(nil)
    }

    // 물기·내려놓기 (0.10.0): 고개를 숙여 입이 물건에 닿는 순간 묾 / 고개를 숙여 바닥 가까이에서 입을 벌려 내려놓음
    // (0.9: 다가가자마자 장난감이 입으로 순간 이동했고, 내려놓을 때는 서 있는 채로 입에서 툭 튀어 나갔음)
    private var pickTarget: Prop?
    private var pickAt: Double = 0
    private var dropAt: Double = 0

    /// 물기 (0.10.13): 먼저 입이 물건 바로 위에 오도록 걸어서 자리를 맞추고(몸이 물건과 겹치지 않게) 고개를 숙여 입을 물건까지
    /// 내린 뒤 물음. 물건은 순간이동 없이 입으로 0.15초에 걸쳐 들어옴.
    /// 0.10.12 까지: 몸 가운데가 10cm 남짓 거리에 오면 고개 숙이는 동작과 함께 물건이 입으로 휙 옮겨 붙었음
    /// 입 크기 (0.14.37): 몸 파일의 입 가른 면(입천장 덩어리 mouthP·mouthS)에서 — 턱 관절에서 입 앞끝까지 길이, 입술 선 높이 (지금 크기, m)
    private var mouthLenW: Float { let D = anim.D; return max(0.01, (D.mouthP.z + D.mouthS.z + 0.0016) - D.rest[J.jaw].z) * skin.S[J.head].z * g }
    private var lipYW: Float { let D = anim.D; return ((D.mouthP.y - D.mouthS.y * 0.5) - D.rest[J.jaw].y) * skin.S[J.head].y * g }
    /// 입에 물 수 있는지 (0.14.37 → 0.14.51 물건마다 예외 없음): 무는 자리 굵기가 가장 크게 벌린 이 사이에 들어가고(Hold.fits),
    /// 물건 길이가 제 몸길이의 75% 를 넘지 않을 것(Hold.canLift — 새끼 고양이가 제 몸만 한 인형을 통째로 들고 다녔음). 못 물면 앞발·코로 치고 놂
    /// 0.14.38 (형선님 12/22 2번): 고양이는 공처럼 둥근 것은 물지 않음 (앞발·몸으로 침)
    func fitsMouth(_ p: Prop) -> Bool {
        if cat && pawOnly(p) { return false }
        return Hold.fits(p.hold, len: mouthLenW) && Hold.canLift(p.hold, bodyLen: petBody.length)
    }
    private var cheekW: Float { anim.D.cheekZ * skin.S[J.head].z * g }
    private var cornerW: Float { let D = anim.D; return max(0, D.mouthP.z - D.mouthS.z - D.rest[J.jaw].z) * skin.S[J.head].z * g }
    /// 지금 물고 있는 긴 쪽 자리 · 좌우 뒤집어 물었는지 · 문 때 · 입에서 떨어진 거리 (0.14.51)
    private var holdS: Float = 0, holdFlip: Bool?, holdSince: Double = 0, holdGap: Float = 0
    /// 문 것 (이름, 문 시간, 입에서 떨어진 거리) — 이상 동작 기록·시뮬레이션이 씀
    var mouthItem: (item: String, sec: Double, gap: Float)? { carry.map { ($0.item, s.now - holdSince, holdGap) } }

    /// 화면마다: 물고 있어도 되는 때가 아니면 어느 길로 왔든 내려놓음 (Hold.may — 하는 일·자세·문 시간)
    private func holdCheck() {
        guard let c = carry else { return }
        if c.heldBy != nil || !c.inMouth || !s.props.contains(where: { $0 === c }) {
            // 사람이 가져갔거나 치워진 것: 놓기만
            carry = nil; dropAt = 0
            if c.heldBy == nil { c.inMouth = false }
            anim.overlay(nil); return
        }
        if dropAt > 0 && s.now < dropAt + 0.5 { return }           // 내려놓는 동작 중
        let sec = s.now - holdSince
        if Hold.may(act: String(describing: act), phase: phase, box: target?.base == "toybox", posture: anim.posture, cat: cat, held: sec) { return }
        s.simLog?.append("\(pet.name) 문 것 내려놓음: \(c.item) \(Int(sec))초 · \(act) \(phase) · \(anim.posture)")
        dbg("문 것 내려놓음 \(c.item) \(Int(sec))초")
        dropCarry(soft: true)
        if sec > Hold.maxSec && (act == .toy || act == .fetch) { anim.stop(); begin(.idle, for: 2) }
    }
    /// 고양이가 물지 않고 앞발로만 치는 둥근 장난감 (toyCatStep 과 같은 목록)
    static let catRound: Set<String> = ["ball", "treatball", "chewbone"]
    /// 0.14.52: 길쭉하지 않은 것(공·고리·원반)은 모두 — 전엔 갈래 이름만 봐, 고양이가 삑삑이 공·링 터그를 물어 들었음
    func pawOnly(_ p: Prop) -> Bool { !p.hold.long || Self.catRound.contains(p.base) }

    private func pickUp(_ p: Prop) {
        if !fitsMouth(p) {
            // 입보다 큰 것: 물지 않고 코로 툭 밀고 그만 (부른 쪽은 문 것이 없으니 다음 일로 넘어감) — 고양이는 앞발로 툭 (0.14.38)
            var d = p.pos - pos; d.y = 0
            let dir = simd_length(d) > 1e-3 ? simd_normalize(d) : fwd
            if cat && anim.D.clips["paw_at"] != nil { anim.play("paw_at", then: standName) }
            else if anim.D.clips["nose_push"]?.mask == true { anim.overlay("nose_push") } else { anim.play("nose_push", then: "stand") }
            p.setVelocity(dir * Float.random(in: 0.35...0.7, using: &Rng.g) + SIMD3<Float>(0, 0.05, 0))
            pet.fun = min(1, pet.fun + 0.03)
            pickTarget = nil
            return
        }
        pickTarget = p
        pickStarted = false
        pickAt = s.now + 99
        pickGiveUp = s.now + 8
        pickTries = 0; pickCorr = nil; pickFixGoal = nil
        pickStand = nil; pickStandFor = nil
        pickArrived = false; pickLog = ""
    }
    /// 물기 다시 하기 (0.13.93): 몇 번째 · 지난번 입이 어긋난 만큼
    private var pickTries = 0, pickCorr: SIMD2<Float>?, pickFixGoal: SIMD2<Float>?
    private var pickStarted = false, pickByClip = false, pickGiveUp: Double = 0
    /// 0.14.11 (20): 설 자리에 한 번 닿았는지 — 닿은 뒤엔 8cm 넘게 벗어나야 다시 걸어감 · 시뮬레이션 기록용 마지막 단계
    private var pickArrived = false
    /// 0.14.11 (23): 고개를 바닥 쪽으로 숙였을 때 실제로 잰 '몸 가운데 → 입' 거리 (물기·간식 매트 입 맞추기에서 잼). 한 번 재면 이 팸은
    /// 물건·간식 앞 설 자리를 이것으로 잡음 (Fit.mouthStand reach)
    private var downReach: Float?
    private var pickReach: Float?                    // 0.14.11 (27): 물기 자세에서 잰 '몸 가운데 → 입' (없으면 몸 모양 입 거리)
    private var pickBest: (dm: Float, bp: SIMD3<Float>, mw: SIMD3<Float>)?   // 무는 동작 동안 입이 물건에 가장 가까웠던 때
    var pickLog = ""
    private var pickStand: SIMD2<Float>?, pickStandFor: Prop?, pickStandKey = SIMD2<Float>(0, 0)
    private var shufGoal = SIMD2<Float>(9e9, 9e9), shufTurn: Float = 0
    private var travGoal = SIMD2<Float>(0, 0), travBest: Float = 0, travBestAt: Double = 0, travSeen: Double = 0, travWalked: Float = 0, travLast = SIMD2<Float>(0, 0)
    /// 몸이 물건에 묻혀 걸어서 비키는 중 (0.13.97)
    private var clearWalking = false
    /// 닿지 못한 물건 (uid → 이때까지 다시 노리지 않음) — 0.12.9: 내 다리 둘레에 놓인 장난감을 줍지 못한 채 다가가기·덮치기를 끝없이 되풀이했음
    private var unreachable: [String: Double] = [:]
    /// 몸이 들어갈 자리가 없어 입이 닿지 않던 물건과 그때 자리 (0.13.97) — 그 물건이 5cm 넘게 옮겨지기 전(최대 15분)엔 다시 노리지 않음.
    /// 0.13.96 까지: '20초 동안만' 안 노려, 계단에 붙은 공을 20초마다 다시 다가가 물기·냄새·덮치기를 끝없이 되풀이했음
    private var noReach: [String: (at: SIMD3<Float>, until: Double)] = [:]
    private func markNoReach(_ p: Prop) {
        noReach[p.uid] = (p.pos, s.now + 900)
        markUnreachable(p, until: s.now + 20)
    }
    /// 0.14.11 (22): 못 닿는다고 본 때도 같이 둠 — 그 뒤 다시 던져진 장난감은 잊음 (canReach)
    private var unreachSince: [String: Double] = [:]
    private func markUnreachable(_ p: Prop, until: Double) { unreachable[p.uid] = until; unreachSince[p.uid] = s.now }
    /// 0.14.68 걸어갈 길이 없던 물건(장난감·장난감 바구니): 그 물건도 나도 그 자리 그대로면 2분 동안 고르지 않음 — 물건이 10cm 넘게 옮겨지거나 내가
    /// 1m 넘게 옮겨 가면(적어도 20초 뒤) 다시 고를 수 있음. 전엔 바구니까지 길이 없어도 바구니에는 아무 표시가 없어, 그 안의 장난감을 하나씩
    /// 다시 골라 돌아섰다 그만두기를 되풀이했음 (기록 'idle 0→toy 0 8번/60초': 삑삑이·로프·씹는 뼈·간식 공이 모두 한 바구니 안). 종·나이 구분 없음
    private var noWay: [String: (item: SIMD3<Float>, me: SIMD2<Float>, at: Double)] = [:]
    private func markNoWay(_ p: Prop) { noWay[p.uid] = (p.pos, xz, s.now) }
    private func wayBlocked(_ p: Prop) -> Bool {
        guard let n = noWay[p.uid] else { return false }
        if s.now - n.at < 120, simd_distance(n.item, p.pos) < 0.10, p.thrownAt <= n.at, s.now - n.at < 20 || simd_distance(n.me, xz) < 1 { return true }
        noWay[p.uid] = nil
        return false
    }
    /// 놀 수 있는 장난감: 닿지 못했던 것·내 몸 안(앉은 다리 위 등)에 있는 것은 뺌
    private func canReach(_ p: Prop) -> Bool {
        if let u = unreachable[p.uid], u > s.now {
            // 0.14.11 (22): 못 닿는다고 본 뒤 내가 다시 던졌으면 잊음 — 전엔 20초 동안 그 장난감을 '못 닿음'으로 봐, 한 번 못 문 공을 곧 다시
            // 던지면 쫓아 나섰다가 1~2m 앞에서 바로 그만뒀음(시뮬레이션 fetch: '닿음 아니오 · 공까지 1.4~1.7')
            if p.thrownAt > (unreachSince[p.uid] ?? .infinity) { unreachable[p.uid] = nil } else { return false }
        }
        if let n = noReach[p.uid] {
            if s.now < n.until && simd_distance(n.at, p.pos) < 0.05 && p.thrownAt <= n.until - 900 { return false }
            noReach[p.uid] = nil
        }
        if wayBlocked(p) { return false }
        if p.kind == .toy, let bx = s.props.first(where: { $0.base == "toybox" && $0.heldBy == nil && inBox(p, $0) }),
           wayBlocked(bx), p.thrownAt <= (noWay[bx.uid]?.at ?? 0) { return false }
        return s.userDepth(SIMD2<Float>(p.pos.x, p.pos.z), 0.02) <= 0
    }
    private var carryFrom = SIMD3<Float>(0, 0, 0), carryBlend: Float = 1

    // MARK: 닿음 (0.13.93 공통 규칙)
    // 물건은 팸의 실제 입·앞발 관절이 닿을 때만 반응함 — 굴러가기·흔들리기·입에 들어가기·먹기 모두.
    // 0.13.92 까지는 '동작을 시작하고 몇 초 뒤'·'몸 가운데가 14cm 안'처럼 시간·대충 거리로 효과를 내, 공이 닿지도 않았는데 굴러가고
    // 방울이 저절로 흔들리고 입이 가지 않은 간식을 먹었음. 자리는 열린 고리(모델로 셈한 입 자리)로만 맞춰, 실제 입이 몇 cm 어긋나면
    // '이미 왔음'으로 보고 같은 동작을 끝없이 되풀이했음(노즈워크 매트) → 멈춰 실제 관절 자리를 다시 재고 그 오차만큼 몸을 옮김(닫힌 고리)
    var pawWorlds: [SIMD3<Float>] { [entity.convert(position: skin.T[J.FL2], to: entity.parent), entity.convert(position: skin.T[J.FR2], to: entity.parent)] }   // 0.14.11 (26): mouthWorld 와 같은 좌표
    /// 지난 화면의 입·앞발 자리 (닿는 순간의 빠르기)
    private var lastEff: [SIMD3<Float>] = []
    private var effVel: [SIMD3<Float>] = [.zero, .zero, .zero]
    /// 매 화면 (tick 끝): 입·두 앞발의 빠르기
    private func trackEffectors(_ dt: Float) {
        let now = [mouthWorld] + pawWorlds
        if lastEff.count == 3, dt > 1e-4 { for i in 0..<3 { effVel[i] = (now[i] - lastEff[i]) / dt } }
        lastEff = now
    }
    /// 입(0)·왼앞발(1)·오른앞발(2) 중 p 에 r 안으로 닿은 것과 그 빠르기 — 없으면 nil
    func touching(_ p: SIMD3<Float>, r: Float, mouth: Bool = true, paws: Bool = true) -> (i: Int, v: SIMD3<Float>)? {
        let e = [mouthWorld] + pawWorlds
        var best: (Int, Float)?
        for i in 0..<3 where (i == 0 && mouth) || (i > 0 && paws) {
            let d = simd_distance(e[i], p)
            if d < r && (best == nil || d < best!.1) { best = (i, d) }
        }
        return best.map { ($0.0, effVel[$0.0]) }
    }
    /// 몇 cm 만 걸음으로 옮김 (뒤로면 뒷걸음): 1 닿음 · 0 가는 중 · -1 막힘 (물건·벽·사람·다른 팸)
    private func shuffle(_ dt: Float, to g2: SIMD2<Float>) -> Int {
        let d = g2 - xz, l = simd_length(d)
        if l < 0.01 { stopMoving(); return 1 }
        let f = SIMD2<Float>(fwd.x, fwd.z)
        let ang = Q.adiff(atan2(d.x, d.y), yaw)
        // 0.14.0 몸은 언제나 바라보는 쪽(앞·뒤)으로만 옮김: 몇 cm(몸 크기 따라 5cm 안팎) 넘는 자리 맞추기는 먼저 제자리에서 그쪽으로 돌고 걸어감.
        // 뒷걸음은 바로 뒤 15cm 안만. 전엔 어느 쪽이든 곧장 옮겨, 옆이면 앞걸음 동작으로 옆으로(게걸음), 뒤면 50cm 넘게 뒷걸음쳤음
        // 앉거나 엎드려 있으면 먼저 일어섬 (누운 채 걸음 동작으로 끌려가지 않게)
        if anim.posture != standName && !anim.moving { if !anim.busy { anim.setPosture(standName) }; return 0 }
        let tiny = l < 0.05 * max(0.7, g)
        let back = abs(ang) > 2.4 && l < 0.15
        if simd_distance(g2, shufGoal) > 0.03 { shufGoal = g2; shufTurn = 0 }
        if !tiny && !back && abs(ang) > 0.35 {
            shufTurn += dt
            if shufTurn > 3 { shufTurn = 0; stopMoving(); return -1 }      // 돌 수 없는 자리 (물건에 막힘)
            if anim.gait == gaitName(0) || anim.gait == "backup" { anim.setGait(nil) }
            _ = face(SIMD3<Float>(pos.x + d.x / l, pos.y, pos.z + d.y / l), dt)
            return 0
        }
        let gait = back ? "backup" : gaitName(0)
        if anim.gait != gait { anim.setGait(gait) }
        let st = min(l, max(0.04 * g, abs(anim.speed)) * dt)
        let mv = tiny ? d / l : (back ? -f : f)
        let np = xz + mv * min(st, tiny ? st : abs(simd_dot(d, f)))
        let nav = s.room.nav
        let exSaved = nav.extra
        nav.extra = []
        let walk = !nav.ready || nav.open || nav.walkable(np.x, np.y)
        nav.extra = exSaved
        if !walk || intoFixed(np, goal: g2) || intoUser(np) || intoPack(np) {
            if Dog.simWhy { reachLog += !walk ? " 길밖" : intoFixed(np, goal: g2) ? " 물건" : intoUser(np) ? " 사람" : " 팸" }
            stopMoving(); return -1
        }
        pos.x = np.x; pos.z = np.y
        return 0
    }
    /// 입을 바닥의 한 점에 대기 (닫힌 고리): 그 점을 보고 고개를 숙인 채 실제 입 자리를 재어, 어긋난 만큼 걸어서 맞춤 — 다섯 번까지.
    /// .there 닿음 · .going 맞추는 중 · .blocked 몸이 들어갈 수 없거나 다섯 번에도 안 닿음
    enum Reach { case there, going, blocked }
    private var reachKey = SIMD2<Float>(9e9, 9e9), reachN = 0, reachGoal = SIMD2<Float>(0, 0), reachMoving = false, reachSettle: Double = 0
    private var reachLowAt: Double = 0, lowering = false      // 0.14.56 몸을 낮추는 중 (다 낮춘 뒤 입 자리를 잼)
    private var reachYaw: Float?
    /// 0.14.64 매트 돌기를 켜는 곳 하나. 앱 안 매트 시험 통과로 켬 (12/27, 여섯 종 24번)
    private static let reachBigTurn = true
    private var reachTurn = false, reachTurned = false         // 0.14.64 크게 어긋난 만큼 제자리 돌기 걸음으로 도는 중 · 이 점에 한 번 돌았음
    /// 0.14.11 (20): 숙인 고개(sniff_ground)가 흔들리는 동안 잰 입 자리를 모아 평균 (한 화면만 재면 2~10cm 씩 달라 맞추기가 헛돌았음)
    private var reachAcc = SIMD2<Float>(0, 0), reachAccN = 0
    /// 시뮬레이션 기록용: 마지막으로 잰 입 어긋남(m)·입 방향과 점 방향 차(rad)·고른 맞춤(돌기 r · 앞뒤 f · 그대로 e · 걸음 결과 -1/1)
    private var reachLog = ""
    /// 시뮬레이션 기록용: 한 자리에 입을 맞추는 동안의 맞춤마다 (어긋남·각·고른 맞춤·걸음 결과·숙임·몸 낮춤·몸 방향) — 다섯 번에도 안 맞는 까닭을 가리려고 (12/26)
    private(set) var reachHist: [String] = []
    /// 0.14.11 먹을 것 높이 — 이번 화면에 입을 이 높이까지 숙임 (mouthOn 이 둠, tick 이 쓰고 지움)
    private var eatDipY: Float?
    private func reachMouth(_ t: SIMD2<Float>, y: Float? = nil, tol: Float, dt: Float) -> Reach {
        if simd_distance(reachKey, t) > 0.008 { reachKey = t; reachN = 0; reachMoving = false; reachSettle = 0; reachYaw = nil; reachAccN = 0; reachLowAt = s.now; reachTurn = false; reachTurned = false; if Dog.simWhy { reachHist = [] } }
        // 0.14.11 (20): 맞추는 동안에도 먹을 때와 같은 높이(y)로 고개를 숙임 — 전엔 맞출 땐 냄새 맡는 고개(입이 바닥 위 8~25cm, 몸 앞 24~34cm)로
        // 재고, 먹을 땐(mouthOn) 간식 높이까지 숙여, 숙이면 입이 몸 쪽으로 몇 cm 들어와 '맞췄는데 안 닿음'·'입이 너무 앞 → 뒷걸음'이 되풀이됐음
        if let y { eatDipY = y }
        if reachTurn {
            turning = true                         // face 가 '이만하면 됐다'며 시작을 안 하지 않게 (가까운 점은 60° 어긋나도 다 본 것으로 침)
            if !face(SIMD3<Float>(t.x, pos.y, t.y), dt, rate: 4) { return .going }
            reachTurn = false; turning = false
            anim.hold("sniff_ground")
            reachSettle = s.now + 0.5; reachAccN = 0; reachLowAt = s.now
            return .going
        }
        // 0.14.11: 입이 옆으로 어긋난 만큼 몸을 제자리에서 조금 돌림 (고개 숙인 채, 디딘 발은 발 고정이 옮겨 디딤)
        if let ry = reachYaw {
            let dy = Q.adiff(ry, yaw)
            if abs(dy) > 0.01 { yaw += max(-1.4 * dt, min(1.4 * dt, dy)); return .going }
            reachYaw = nil
            reachSettle = s.now + 0.5; reachAccN = 0; reachLowAt = s.now
            return .going
        }
        if reachMoving {
            let r = shuffle(dt, to: reachGoal)
            if r == 0 { return .going }
            reachLog += " 걸음\(r)"
            if Dog.simWhy { reachHist.append(String(format: "→걸음%ld 남음 %.3f", r, simd_distance(xz, reachGoal))) }
            reachMoving = false
            anim.hold("sniff_ground")
            reachSettle = s.now + 0.5; reachAccN = 0; reachLowAt = s.now
            if r == -1 { return .blocked }
            return .going
        }
        if s.now < reachSettle {
            // 멈춘 뒤 0.2초부터 입 자리를 모음 (고개가 숙여지는 동안은 빼고)
            if s.now > reachSettle - 0.3 { reachAcc = (reachAccN == 0 ? .zero : reachAcc) + SIMD2<Float>(mouthWorld.x, mouthWorld.z); reachAccN += 1 }
            return .going
        }
        // 0.14.11 (19): 점을 '보기'(face)는 처음 한 번만. 몸 가운데에서 점 쪽으로 몸을 맞추면, 숙인 입은 몸 방향에서 0.4 rad 남짓 옆에 있어
        // 아래 '입 어긋난 만큼 돌기'가 돌려 놓은 것을 다음 번 보기가 되돌렸음 — 다섯 번 내내 '각 0.36~0.52 · 돌기'만 되풀이하다 막힘
        // (시뮬레이션 snuffle 기록: 몸-매트 거리 그대로, 간식 10개 남음)
        if reachN == 0 && !face(SIMD3<Float>(t.x, pos.y, t.y), dt, rate: 4) { return .going }
        if anim.current != "sniff_ground" { anim.hold("sniff_ground"); reachSettle = s.now + 0.5; reachAccN = 0; reachLowAt = s.now; return .going }
        // 0.14.56: 몸을 낮추는 동안엔 입이 앞으로 2~3cm 나가므로 다 낮춘 뒤 잼 (2초까지)
        if y != nil && lowering && s.now - reachLowAt < 2 { reachSettle = s.now + 0.3; reachAccN = 0; return .going }
        let cur = SIMD2<Float>(mouthWorld.x, mouthWorld.z)
        let mo = reachAccN > 0 ? (reachAcc + cur) / Float(reachAccN + 1) : cur
        reachAccN = 0
        let err = t - mo
        reachLog = String(format: "어긋남 %.3f", simd_length(err))
        if Dog.simWhy {
            let mm = mo - xz, vv = t - xz
            reachHist.append(String(format: "%.1f초 어긋 %.3f 입 %.3f 점 %.3f 각 %.2f 입옆 %.2f 숙임 %.2f 낮춤 %.2f 높이 %.3f", actT, simd_length(err), simd_length(mm), simd_length(vv),
                                    Q.adiff(atan2(vv.x, vv.y), atan2(mm.x, mm.y)), Q.adiff(atan2(mm.x, mm.y), yaw), anim.dip, anim.crouch, y ?? -1))
        }
        if simd_length(err) <= tol { return .there }
        reachN += 1
        if reachN > 5 { return .blocked }
        // 0.14.11: 어긋남을 옆과 앞뒤로 나눠 맞춤 — 옆은 몸을 뿌리 둘레로 돌려(입이 그만큼 옆으로 감), 앞뒤만 걸음으로.
        // 전엔 어긋남 그대로 몸을 옮겼는데, 위 '보기'(face)가 코앞 점은 40° 남짓 어긋나도 다 본 것으로 쳐 입이 옆으로 10cm 넘게
        // 어긋난 채 재고 → 옆으로 가려고 그쪽으로 돌았다 걷고 → 다시 점 쪽으로 돌기(pivot_l·pivot_r 되풀이)를 하다 3초 돌기 한도나
        // 다섯 번 한도에 걸려 '막힘' — 간식 매트에서 간식 몇 cm 앞에서 냄새만 맡다 두고 가던 것(시뮬레이션: 간식 12개 중 0개 먹음)
        let m = mo - xz, v = t - xz
        let ml = simd_length(m), vl = simd_length(v)
        if ml > 0.03 && vl > 0.03 {
            let dA = Q.adiff(atan2(v.x, v.y), atan2(m.x, m.y))
            reachLog += String(format: " 각 %.2f 입 %.2f 점 %.2f", dA, ml, vl)
            if y != nil && ml > 0.08 && ml < 0.7 { downReach = ml }     // 0.14.11 (23): 숙인 입 거리를 재어 둠 (다음 설 자리에 씀)
            // 0.14.64: 46°(0.8) 넘게 옆이면 제자리 돌기 걸음으로 먼저 돎. 전엔 그때 '앞뒤'로만 옮겨, 점이 입과 비슷한 거리에 비스듬히 있으면
            // 옮길 거리가 0 이라 다섯 번 내내 제자리 → '막힘' (가까운 점은 face 가 60°까지 다 본 것으로 쳐 그대로 남음. 기록: 각 0.96 입 9cm 점 8cm
            // '앞뒤' → 어긋남 6~8cm 그대로 — 넉 달 샴이 매트 간식을 두고 간 까닭. 모든 종·나이 같은 셈)
            if Dog.reachBigTurn && abs(dA) >= 0.8 && !reachTurned {
                reachTurned = true; reachTurn = true; turnStartAt = s.now
                reachLog += " 크게 돌기"
                return .going
            }
            if abs(dA) * ml > tol * 0.6 && (Dog.reachBigTurn || abs(dA) < 0.8) {
                reachYaw = yaw + dA
                reachLog += " 돌기"
                return .going
            }
            reachGoal = xz + m / ml * (vl - ml)
            reachLog += " 앞뒤"
        } else {
            reachGoal = xz + err
        }
        reachMoving = true
        return .going
    }
    /// 0.14.11: 먹을 것에 입이 닿았나 — 옆으로 r 안이고 입이 그 높이(+r)까지 내려와 있으면. 부르는 동안은 고개를 그 높이까지 숙임
    /// (eatDipY). 전엔 공 모양 거리(r 안)만 보고 고개는 eat_lift 동작만큼만 숙여, 입이 간식 1cm 옆까지 가도 높이가 5cm 넘게 떠 있어
    /// 늘 '안 닿음' — 두 번 실패 후 두고 감(시뮬레이션에서 간식 하나도 못 먹음)
    private func mouthOn(_ p: SIMD3<Float>, r: Float) -> Bool {
        eatDipY = p.y + 0.004                       // 닿을 때까지 그 높이로 고개를 숙임 (tick 의 고개 높이 맞추기)
        var m = mouthWorld
        m.y = lipY                                  // 0.14.56: 높이는 실제 입술로
        guard simd_distance(SIMD2<Float>(m.x, m.z), SIMD2<Float>(p.x, p.z)) < r, m.y > p.y - 0.10 else { eatLowKey = nil; return false }
        if m.y < p.y + min(r, 0.025) { eatLowKey = nil; return true }
        // 고개를 끝까지 숙였는데도(입 점이 0.4초 동안 5mm 넘게 안 내려감) 남은 높이가 주둥이 털·턱 두께 남짓(9cm 안)이면 닿은 것.
        // 입 점은 턱 속 한 점이라, 주둥이가 바닥에 닿아도 바닥 위 8~9cm(긴 털 고양이)에 있음 — 바닥 가까이 놓인 간식은 이 높이까지만
        // 보면 영영 '안 닿음'이었음. 종·팸마다 따로 두지 않고 실제로 더 못 내려가는지를 봄
        let k = SIMD2<Float>(p.x, p.z)
        if eatLowKey == nil || simd_distance(eatLowKey!, k) > 0.01 || m.y < eatLowY - 0.005 {
            eatLowKey = k; eatLowY = m.y; eatLowAt = s.now
            return false
        }
        // 0.14.11: 고개 숙임으로 입이 더 못 내려가면(dipLowest — (25) 전엔 '숙임 한도 0.9에 닿음') 입 점이 14cm 안이어도 닿은 것 — 몸이 큰 팸(코카)은 끝까지 숙여도
        // 턱 속 입 점이 간식 위 10~12cm 에 머물러(시뮬레이션: 간식 2cm 옆까지 가고도) 9cm 기준에 늘 걸려 두 번 실패 후 두고 갔음
        return s.now - eatLowAt > 0.4 && (m.y < p.y + 0.09 || (dipLowest && m.y < p.y + 0.14))
    }
    private var eatLowKey: SIMD2<Float>?, eatLowY: Float = 0, eatLowAt: Double = 0
    private var dipLowest = false                    // 고개 숙이기로 입이 더 못 내려감 (0.14.11 (25))

    /// 물건 앞 자리 잡기 → 고개 숙여 물기. 이 동안은 다른 할 일을 멈춤
    private func pickApproach(_ dt: Float) {
        guard let t = pickTarget, s.props.contains(where: { $0 === t }), t.heldBy == nil, !t.inMouth || carry === t, s.now < pickGiveUp else {
            if let t = pickTarget, s.now >= pickGiveUp { markNoReach(t); s.simLog?.append("\(pet.name) 물기 8초 넘어 그만둠: \(pickLog)") }
            pickTarget = nil; return
        }
        let bp = t.bitePoint(from: pos)                                // 원반은 가장자리 (0.13.10)
        let tp = SIMD2<Float>(bp.x, bp.z)
        var dv = SIMD2<Float>(t.pos.x, t.pos.z) - xz
        let dl = simd_length(dv)
        if dl > 1e-3 { dv /= dl } else { dv = SIMD2<Float>(sin(yaw), cos(yaw)) }
        let reach: Float = 0.17 * g                                   // 고개를 숙였을 때 몸 가운데 → 입
        // 0.13.97: 설 자리는 둘레 물건(계단·바구니·그릇 등)에 몸이 묻히지 않고 입이 닿는 곳 (Fit.mouthStand — 16 방향) — 처음 한 번 정함.
        // 그런 자리가 없으면 물러남(그 물건이 옮겨지기 전엔 다시 노리지 않음). 전엔 물건 쪽 곧은 자리로만 가, 계단 곁 공 앞에서
        // 몸을 계단에 묻은 채 물기·냄새·덮치기를 되풀이했음
        if pickStand == nil || pickStandFor !== t || simd_distance(pickStandKey, tp) > 0.03 {
            let nav = s.room.nav
            let exSaved = nav.extra
            nav.extra = []
            let ok = { (q: SIMD2<Float>) -> Bool in (!nav.ready || nav.open || nav.walkable(q.x, q.y)) && !self.intoUser(q) }
            let st = Fit.mouthStand(petBody, at: tp, items: solidItems(near: tp), from: xz, footY: pos.y, reach: pickReach, ok: ok)
            nav.extra = exSaved
            guard let st else { markNoReach(t); pickTarget = nil; stopMoving(); dbg("입 닿을 자리 없음"); return }
            pickStand = st.at; pickStandFor = t; pickStandKey = tp
        }
        let standAt = pickStand ?? (tp - dv * reach)
        if baby || anim.posture != standName {
            pickStarted = true; pickByClip = false; pickBest = nil; pickAt = s.now + 0.1; return
        }
        // 지난번에 입이 어긋났으면 그만큼 옮겨 섬 (닫힌 고리)
        if let c = pickCorr {
            if pickFixGoal == nil { pickFixGoal = xz + c }
            let r = pickFixGoal.map { simd_distance(xz, $0) < 0.01 ? 1 : shuffle(dt, to: $0) } ?? 1
            if r == 0 { return }
            if r == -1 { pickCorr = nil; pickFixGoal = nil; markNoReach(t); pickTarget = nil; return }
            pickFixGoal = xz
            stopMoving()
            if !face(bp, dt, rate: 4) { return }
            pickCorr = nil; pickFixGoal = nil
            pickStarted = true; pickByClip = true; pickBest = nil
            pickAt = s.now + 0.34
            anim.play("pick_up", then: standName)
            return
        }
        let ds = simd_distance(xz, standAt)
        // 0.14.11 (20): 설 자리에 한 번 닿은 뒤엔 8cm 넘게 벗어나야 다시 걸어감 — 물건 쪽으로 돌면(제자리 돌기 걸음·몸 비키기) 몸 가운데가
        // 3cm 남짓 움직여, 다시 걸어가기 → 돌기 → 걸어가기를 8초 되풀이하다 '못 닿음'으로 그만뒀음(시뮬레이션 fetch: 공 20~30cm 앞에서
        // pivot·walk·stand 만 오가다 0/12). 남은 어긋남은 물어 본 뒤 입이 어긋난 만큼 고쳐 서기(pickCorr)가 맞춤
        if ds > (pickArrived ? 0.08 : 0.03) {
            pickLog = String(format: "자리로 %.2f", ds)
            // 0.13.68: 길 칸(8cm)에 맞춰 멈추면 무는 자리에서 6cm 넘게 떨어지는 일이 흔해 '못 닿음'으로 포기했음(공 앞까지 가서 그냥 돌아옴) —
            // 14cm 안이면 그 자리에서 고개 숙여 묾 (무는 동작이 고개를 뻗어 닿음). 더 멀면 4초 동안 다시 다가감 (굴러간 공 따라가기)
            let r = travel(dt, to: standAt, reach: 0.02, fast: 0)
            if r == -1 { markNoReach(t); pickTarget = nil; dbg("물러 못 감"); return }
            if r == 0 { return }
            pickLog += " 걸음"
            // 남은 몇 cm 는 걸음으로 (길 칸에 맞춰 멈춘 어긋남)
            if ds > 0.012 { let q = shuffle(dt, to: standAt); if q == 0 { return }; if q == -1 && ds > 0.06 { markNoReach(t); pickTarget = nil; return } }
        }
        pickArrived = true
        stopMoving()
        if !face(bp, dt, rate: 4) { pickLog = String(format: "보기 자리 %.2f", ds); return }
        pickLog = String(format: "묾 자리 %.2f 번 %d", ds, pickTries)
        pickStarted = true; pickByClip = true; pickBest = nil
        pickAt = s.now + 0.34
        anim.play("pick_up", then: standName)
    }

    private func putDown() {
        guard carry != nil else { return }
        if anim.posture == standName && !anim.moving { anim.play("drop_toy", then: standName); dropAt = s.now + 0.38 }
        else { dropCarry(soft: true) }
    }

    /// 머리의 세계 방향 (물고 있는 것이 고개를 따라 움직이게)
    private var headRotWorld: simd_quatf { entity.orientation(relativeTo: entity.parent) * simd_quatf(skin.R[J.head]) }

    private func grab(_ p: Prop) {
        carry = p
        holdSince = s.now; holdFlip = nil; holdS = p.hold.s0; holdGap = 0
        p.inMouth = true
        p.heldBy = nil
        p.setMode(.kinematic)
        anim.overlay("carry", hold: true)
        if p.base == "squeak" { fx("squeak", gain: -8) }
    }

    /// 화면 없는 시뮬레이션 (0.14.51): 장난감을 바로 물림 / 어느 길(begin)도 거치지 않고 하는 일만 바꿈 — 문 것을 꼭 내려놓는지
    func simHold(_ p: Prop, posture: String) { grab(p); target = p; act = .toy; phase = cat ? 3 : 2; shakeIt = false; until = s.now + 90; spot = xz; carryBlend = 1; anim.stop(); anim.setPosture(posture) }
    /// 화면 찍기 (SceneDemo): 한 자리에 정한 자세로 세워 두고 하는 일을 멈춤
    func simStand(_ p: SIMD3<Float>, yaw y: Float, posture: String) { simPlace(p, yaw: y, act: "", goal: nil); anim.setPosture(posture) }
    func simFreeze(hold: Bool, at p: SIMD3<Float>, yaw y: Float, posture: String) {
        if !hold && act != .idle { begin(.idle, for: 60) }
        until = s.now + 60; actT = 0; holdSince = s.now; pos = p; yaw = y
        if hold { spot = xz }
        if anim.posture != posture { anim.stop(); anim.setPosture(posture) }
    }
    /// 0.14.83 testPackSpots 에서만: 그 물건으로 바로 그 단계부터
    func simAt(_ p: Prop, _ a: Act, phase ph: Int, at q: SIMD2<Float>, yaw y: Float, posture: String? = nil) {
        simPlace(SIMD3<Float>(q.x, s.room.floorY ?? 0, q.y), yaw: y, act: "", goal: nil)
        target = p; begin(a); if target == nil { target = p }
        phase = ph; actT = 0
        if a == .scratch, p.base == "toybox", ph == 10 { boxAskEnd = s.now + 60; boxLookAt = s.now + 1; boxCallAt = s.now + 1; boxFaced = true }
        if a == .scratch, p.base == "tunnel", ph == 6 {
            var az3 = p.entity.convert(direction: SIMD3<Float>(0, 0, 1), to: nil); az3.y = 0
            tunnelSide = simd_dot(SIMD2<Float>(sin(y), cos(y)), SIMD2<Float>(az3.x, az3.z)) >= 0 ? 1 : -1
            tunnelFlip = false; tunnelBest = 9; tunnelBestAt = s.now; tunnelWait = 0; tunnelHold = 0
        }
        if let v = posture { anim.setPosture(v) }
    }
    var simStage: Int { phase }
    var simOnFeet: Bool { anim.gait != nil }
    /// 0.14.85 시험용: 지금 선 자리에서 그 자리로 걸어가기 시작
    func simGo(_ q: SIMD2<Float>) { spot = q; begin(.wander); roaming = true; sniffy = false }
    /// 0.14.85 시험용: 갈 곳이 있는 볼일을 지금 선 자리에서 시작 (스스로 정했을 때와 같은 길로). 할 수 없으면 false
    func simErrand(_ k: String) -> Bool {
        greeted = true
        switch k {
        case "밥": guard let b = s.own("bowl_food", pid) else { return false }; b.fill = 1; target = b; begin(.eat)
        case "물": guard let b = s.own("bowl_water", pid) else { return false }; b.fill = 1; target = b; begin(.drink)
        case "볼일": pottyHoldUntil = 0; begin(.potty)
        case "잠자리": guard s.bed(pid) != nil else { return false }; sleepTries = 0; bedWaitUntil = 0; begin(.sleep)
        default: begin(.come)
        }
        return true
    }
    /// 그 볼일의 자리에 닿았는지 (그릇 앞·패드나 모래·잠자리·부른 사람 앞)
    func simThere(_ k: String) -> Bool {
        func near(_ p: Prop?, _ r: Float) -> Bool { p.map { simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), xz) < r } ?? false }
        switch k {
        case "밥": return act == .eat && phase >= 1
        case "물": return act == .drink && phase >= 1
        case "볼일": return act == .potty && phase >= 2 && near(cat ? s.propBase("litterbox") : s.prop("pad"), 0.3)
        case "잠자리": return act == .sleep && phase >= 1 && near(s.bed(pid), 0.35)
        default: return act == .ask
        }
    }
    var simFree: Bool { !baby && onPerch == nil && act != .held && act != .fall }
    /// 하던 일을 멈추고 잠깐 섬
    func simRest(_ sec: Double) { anim.stop(); pet.asleep = false; if anim.posture != standName { anim.setPosture(standName) }; begin(.idle, for: sec) }
    var simSpot: SIMD2<Float> { spot }
    var simIdle: Bool { (act == .idle || act == .watch) && !baby && onPerch == nil }
    func simForce(_ a: Act, phase p: Int = 0) { act = a; phase = p; actT = 0; until = s.now + 90 }
    func simUntil(_ sec: Double) { until = s.now + sec }
    /// 화면 없는 시뮬레이션 (0.14.11): 손으로 안아 올렸다가 그 자리(p)에서 놓은 것과 같게 — 안김 → 떨어짐 → 아래 면에 내려앉음
    func simDrop(at p: SIMD3<Float>) {
        onPerch = nil
        begin(.held)
        anim.setPosture("held")
        pos = p
        begin(.fall)
        vy = 0
        anim.setPosture(standName)
    }

    /// 처음 만났을 때·다시 왔을 때
    func arrive() {
        greeted = false
        // 사람이 오면(앱을 열면) 낮잠은 깨서 반김. 밤잠·갓난 강아지·아주 지친 때는 계속 잠
        let night = s.hour >= 23 || s.hour < 7
        let sleepy = PetState.sleepy(hour: s.hour, stage: stage, energy: pet.energy) || pet.asleep
        if sleepy && (night || baby || pet.energy < 0.3) { begin(.sleep); phase = 1 }
        else {
            if pet.asleep { pet.asleep = false; anim.setPosture("down"); anim.overlay("yawn") }
            begin(.idle, for: 1.2)
        }
    }

    /// 시험용으로 나이를 바꿨을 때: 하던 일을 그만두고 그 나이의 기본 자세에서 다시 시작
    func ageChanged() {
        anim.age = pet.age(Date().timeIntervalSince1970)        // 자세 고르기 전에 새 나이로 (standName 이 나이를 봄)
        dropCarry()
        onPerch = nil
        anim.stop()
        anim.overlay(nil)
        anim.setPosture(standName)
        begin(.idle, for: 1)
    }

    func heard(_ loud: Bool) {
        // 손뼉: 자고 있으면 깸, 깨어 있으면 쳐다보고 옴
        if baby { return }
        if act == .sleep {
            // 0.13.99: 손뼉에 모두가 한 화면에 깨지 않음 — 강아지는 대개(노견은 귀가 어두워 덜), 고양이는 귀만 쫑긋하고 그냥 자기도 함.
            // 깨는 팸도 저마다 0.2~1.4초 뒤에
            guard loud, phase == 2 else { return }
            let p: Float = cat ? 0.5 : (stage == .senior ? 0.55 : 0.88)
            if Float.random(in: 0...1, using: &Rng.g) < p { pendingWake = s.now + Double.random(in: 0.2...1.4, using: &Rng.g) } else { anim.overlay("ear_perk") }
            return
        }
        if act == .eat || act == .potty || act == .held { return }
        anim.overlay("ear_perk")
        // 고양이는 불러도 늘 오지는 않음 (마음이 내키면 · 유대가 깊을수록). 높은 곳에서 쉬는 중이면 내려올지는 travel 에서 한 번 더 정함
        if onPerch != nil && act == .perch { return }       // 높은 곳에 쉬는 중: 귀만 쫑긋 (손뼉마다 내려오지 않음 — 0.13.32)
        if Float.random(in: 0...1, using: &Rng.g) < (cat ? 0.15 + 0.45 * pet.bond : 0.35 + 0.6 * pet.bond) { begin(.come); phase = 0 }
    }

    func thrown(_ p: Prop) { toyLaunched(p, thrown: true) }

    // MARK: 테스트 모드 (0.13.68) — 설정에서 켜면 머리 위에 지금 하는 일·자세·걸음·최근 판단을 작게 보여 줌 (문제 영상에서 원인을 바로 짚게)
    private var dbgEvents: [(String, Double)] = []
    /// 시뮬레이션 시험에서만 켬 (testEatAllBreeds): 간식 매트에서 막힌 까닭을 모두 적음
    static var simWhy = false
    var simBites: [Float] = []                       // 매트 간식을 집은 순간 입술 높이 (시험에서만)
    func dbg(_ t: String) {
        dbgEvents.append((t, s.now))
        if Dog.simWhy, t.hasPrefix("간식 매트") { s.simLog?.append(String(format: "%@ %.0f초 %@ · 맞춤 %ld [%@] · 두고 감 %ld", pet.name, s.now, t, reachN, reachLog, sniffSkip.count)) }
        if Dog.simWhy, reachN > 5, t.hasPrefix("간식 매트"), !reachHist.isEmpty { s.simLog?.append("\(pet.name) 간식 매트 맞춤 기록: " + reachHist.joined(separator: " / ")); reachHist = [] }
        if dbgEvents.count > 3 { dbgEvents.removeFirst() }
    }
    /// 0.14.13: 이상 동작 기록에 함께 적을 이 팸의 최근 까닭 글(8초 안, 같은 글은 한 번, '이상:' 표시는 뺌) — 테스트 모드(머리 위 글)를
    /// 없앴으므로 '길: 3.5초 못 다가감'·'멈춤: …'·'툭툭: …' 같은 글은 이제 기록으로만 봄
    func recentWhy(within: Double = 8) -> String? {
        var seen: [String] = []
        for (t, at) in dbgEvents.reversed() where s.now - at < within && !t.hasPrefix("이상:") && !seen.contains(where: { $0.hasPrefix(t + " (") }) {
            seen.append(t + String(format: " (%.1f초 전)", s.now - at))
        }
        return seen.isEmpty ? nil : seen.reversed().joined(separator: " / ")
    }
    var dbgText: String {
        var l: [String] = []
        l.append("\(pet.name) · \(String(describing: act))\(act == .scratch ? "(\(target?.base ?? "-"))" : "") \(phase)")
        l.append("자세 \(anim.posture) · 동작 \(anim.current)")
        l.append("걸음 \(anim.gait ?? "-") · 길 \(path.count) · 막힘 \(stuckN)\(turning ? " · 도는 중" : "")"
                 + " · \(String(format: "%.2f", moveRate))/\(String(format: "%.2f", abs(anim.speed)))m/s\(hitchAt.isEmpty ? "" : " · 끊김 \(hitchAt.count)/5초")")
        if act == .trick {
            l.append("간식 \(lureStill ? "멈춤" : "움직임") · 돈 각도 \(Int(spinAcc * 57.3))°\(s.now - spunAt < 10 ? " · 돌아 한 지 \(Int(max(0, s.now - spunAt)))초" : "")")
        }
        if s.outPid == pid, let w = s.walkWorld, !w.doorDbg.isEmpty { l.append(w.doorDbg) }     // 0.13.78: 가장 가까운 문 판정
        for e in dbgEvents where s.now - e.1 < 10 { l.append("· \(e.0) (\(Int(s.now - e.1))초 전)") }
        return l.joined(separator: "\n")
    }

    // MARK: 장난감 들기·던지기·떨어짐 (0.13.67)
    // 실제 모습대로: 사람이 장난감을 드는 순간 가까이 있던 팸 가운데 몇이(종·나이·기운·놀이 배부름에 따라 확률로) 눈여겨봄 — 멀리 있거나
    // 다른 데 정신 팔린 팸은 모름. 던지면 눈여겨보던 팸이 바로 쫓아가기도 하고, 떨어져 멈추면 떨어진 곳 둘레 팸들이 저마다 확률로
    // 쫓아가거나(여럿일 수도, 아무도 아닐 수도) 쳐다보기만 함. 먼저 문 팸이 가지고, 나머지는 그만둠
    private var toyEye: (uid: String, until: Double, eager: Bool)?

    /// 이 장난감을 얼마나 좋아하나 (대략 0~1)
    func toyInterest(_ p: Prop) -> Float {
        let b: Float
        // 0.14.37 (형선님 12/22 '가까이서 장난감을 10번은 주고 던졌는데 거의 반응을 안 함 — 한낮이라 체력도 좋을 텐데'): 전 값으로 셈하면
        // 기운 찬 강아지가 던진 공을 쫓을 확률 약 40%, 아기 고양이 약 28%, 그냥 내려놓은 장난감은 17~25% — 실제 어린 강아지·고양이는 눈앞에 던진
        // 공을 대부분 쫓음. 바탕 값을 올리고(고양이 공 .5 → .8, 강아지 .6 → .85), 기운이 반만 있어도 크게 줄지 않게(0.3+0.7e → 0.5+0.5e)
        if cat { b = p.item == "frisbee" ? 0.3 : (p.base == "ball" ? 0.8 : 0.65) }       // 고양이: 굴러가는 작은 것엔 잘 반응, 원반은 덜
        else { b = by(breed.retrieve, 1.0, p.item == "frisbee" ? 0.65 : 0.85) }           // 코카(물어 오기 1): 사냥·회수견 — 쫓아가 물어 옴 · 말티즈(0): 공은 좋아하나 코카보다 덜
        let ageK: Float
        switch stage {
        case .social: ageK = 0.9
        case .juvenile: ageK = 1.1
        case .adolescent: ageK = 1.15
        case .adult: ageK = 1.0
        case .mature: ageK = 0.75
        case .senior: ageK = 0.4
        default: ageK = 0
        }
        return b * ageK * (0.5 + 0.5 * pet.energy) * (1.25 - 0.4 * pet.fun) * (0.8 + 0.3 * pet.mood)
    }

    /// 0.14.89 혼자 놀 장난감: 좋아하는 정도 · 가까움 · 제 버릇(아끼는 것) · 방금 논 것은 덜 (전엔 둘레 것 가운데 아무거나 같은 확률)
    private func pickToy(_ l: [Prop]) -> Prop? {
        guard Dog.freeUse else { return l.randomElement(using: &Rng.g) }
        var c: [(Prop, Float)] = []
        for t in l {
            var w: Float = max(0.05, toyInterest(t))
            w *= 0.5 + ItemUse.habit(pid, t.item)
            w *= max(0.3, 1 - simd_distance(t.pos, pos) / 7)
            w *= 0.3 + 0.7 * fresh("toy:" + t.uid, 180)
            c.append((t, w))
        }
        guard let t = ItemUse.pick(c, rnd()) else { return nil }
        lastDid["toy:" + t.uid] = s.now
        return t
    }

    /// 지금 하던 일을 두고 장난감에 마음을 줄 수 있나 (자거나 먹거나 안겨 있거나 재주·쓰다듬기 중이면 아님)
    private var toyFree: Bool {
        // 0.14.37: 반기는 중(greet)에도 — 사람이 가까이 오면 대부분 반기러 오는데, 전엔 그동안 던진 장난감을 아예 보지 않았음 ('가까이서 줘도 반응 없음')
        canPlay && act != .petted && s.explorePid != pid && !(act == .fetch && target != nil)
    }

    /// 사람이 장난감을 집어 듦
    func toyLifted(_ p: Prop) {
        guard p.item != "wand", toyFree else { return }
        let d = simd_distance(SIMD2<Float>(p.pos.x, p.pos.z), xz)
        let R: Float = cat ? 3.0 : 4.0
        guard d < R else { return }
        let k = toyInterest(p)
        let notice = min(0.95, 0.35 + k) * (1 - 0.4 * d / R)
        guard Float.random(in: 0...1, using: &Rng.g) < notice else { dbg("장난감 듦: 못 봄 (\(Int(notice * 100))%)"); return }
        let eager = Float.random(in: 0...1, using: &Rng.g) < k * (1.1 - d / R)
        dbg("장난감 듦: 봄\(eager ? "·조름" : "") (\(Int(notice * 100))%)")
        toyEye = (p.uid, s.now + 30, eager)
        anim.overlay("ear_perk")
        if !cat && eager && Float.random(in: 0...1, using: &Rng.g) < 0.3 { bark() }
    }

    /// 사람이 장난감을 놓음 (thrown: 손 빠르기로 던짐)
    private var chaseGo: (p: Prop, at: Double)?
    private func chaseGoCheck() {
        guard let c = chaseGo, s.now >= c.at else { return }
        chaseGo = nil
        guard toyFree, c.p.heldBy == nil, !c.p.inMouth, c.p.entity.isEnabled, s.claim(c.p, pid) else { return }
        target = c.p
        if cat { ballNudges = 0; pomMiss = 0; begin(.toy) } else { begin(.fetch) }
        if !cat && Float.random(in: 0...1, using: &Rng.g) < 0.5 { bark() }
    }
    func toyLaunched(_ p: Prop, thrown: Bool) {
        guard let e = toyEye, e.uid == p.uid, e.until > s.now, toyFree, !(act == .fetch && target === p) else { return }
        toyEye = (p.uid, s.now + 8, e.eager)
        guard thrown else { return }
        // 눈여겨보던 팸: 던지는 걸 보고 바로 달려감 (좋아할수록·조르던 팸일수록)
        let k = toyInterest(p) * (cat ? 0.75 : 1.2) + (e.eager ? 0.25 : 0)
        let go = Float.random(in: 0...1, using: &Rng.g) < min(0.95, k)
        dbg("던짐 봄: \(go ? "쫓음" : "안 쫓음") (\(Int(min(0.95, k) * 100))%)")
        anim.overlay("ear_perk")
        // 0.13.99: 쫓아 나서는 때를 팸마다 (눈으로 좇다 0.15~0.7초 뒤, 고양이는 엉덩이를 씰룩이느라 더 늦게) — 여럿이 한 화면에 함께 튀어 나갔음
        if go { chaseGo = (p, s.now + Double.random(in: 0.15...0.7, using: &Rng.g) * (cat ? 1.6 : 1) * (0.8 + 0.4 * nature)) }
    }

    /// 놓은 장난감이 바닥에 멈춤 — 떨어진 곳 둘레 팸이 확률로 반응
    func toyLanded(_ p: Prop, thrown: Bool) {
        guard toyFree, !(act == .fetch && target === p), !(act == .toy && target === p) else { return }
        let watched = toyEye.map { $0.uid == p.uid && $0.until > s.now } ?? false
        let d = simd_distance(SIMD2<Float>(p.pos.x, p.pos.z), xz)
        let R: Float = (cat ? 2.5 : 3.5) * (watched ? 1.6 : 1)
        guard d < R, canReach(p) else { return }
        let k = min(0.95, toyInterest(p) * (watched ? 1.5 : 1.15) * (thrown ? 1 : 0.7) * (1 - 0.4 * d / R))
        let r = Float.random(in: 0...1, using: &Rng.g)
        dbg("장난감 떨어짐 \(String(format: "%.1f", d))m: \(r < k ? "쫓음" : (r < k * 2.2 ? "봄" : "무시")) (\(Int(k * 100))%)")
        if r < k, s.claim(p, pid) {
            target = p
            if thrown && !cat { begin(.fetch) } else { ballNudges = 0; pomMiss = 0; begin(.toy) }       // 0.13.98: 고양이는 던진 것도 쫓아가 앞발로 놂 (물어 오지 않음)
            anim.overlay("ear_perk")
            if !cat && Float.random(in: 0...1, using: &Rng.g) < 0.3 { bark() }
        } else if r < k * 2.2 {
            toyEye = (p.uid, s.now + 4, false)         // 쳐다보기만
            anim.overlay("ear_perk")
        }
    }

    /// 장난감을 쫓을 수 있는 때 (던진 장난감을 맡을 팸 고르기)
    var canPlay: Bool {
        !baby && stage.rawValue >= Stage.social.rawValue && act != .sleep && act != .held && act != .potty && act != .eat
            && act != .drink && act != .nurse && act != .fall && act != .tug && act != .trick
    }
    func playScore(_ p: Prop) -> Float {
        // 0.13.65: 종마다 던진 것을 좋아하는 정도 — 코카(사냥·회수견)는 공·원반을 가장 좋아하고, 고양이는 굴러가는 작은 것엔 반응하지만 원반은 덜
        let fond: Float = cat ? (p.item == "frisbee" ? 0.5 : 0.8) : by(breed.retrieve, 1.5, 1.0)
        return fond * (1.3 - 0.6 * pet.fun) * (0.4 + pet.energy) * (0.6 + pet.bond * 0.6) - simd_distance(p.pos, pos) * 0.12 + (act == .fetch || act == .toy ? -0.3 : 0)
    }

    // MARK: 손
    /// 0.14.36 세계 점 w 가 몸에 닿은 자리 ("head"·"chin"·"back"·"side"·"belly", 아니면 nil). pad: 손·도구 두께 (세계 m) — FamCore TouchZone
    func bodyRegion(_ w: SIMD3<Float>, pad: Float) -> String? {
        guard entity.isEnabled else { return nil }
        let l = entity.convert(position: w, from: nil)
        let hc: SIMD3<Float> = skin.T[J.head] + skin.R[J.head] * (skin.S[J.head] * TouchZone.headOff)
        let girth = (skin.S[J.root].x + skin.S[J.chest].x) * 0.5
        return anim.D.touch.region(l, a: skin.T[J.root], b: skin.T[J.chest], hc: hc, girth: girth, headS: skin.S[J.head].x,
                                   g: max(0.2, entity.scale.x), pad: pad)
    }
    /// 0.14.36 빗이 몸에 닿아 있는지 — 전엔 '빗이 팸 발밑 한 점에서 35cm 안'이라 몸과 상관없었음 (다리 곁·몸 밖 허공도 빗질)
    private var brushOnBody: Bool {
        s.props.contains { $0.base == "brush" && $0.heldBy != nil && bodyRegion($0.pos, pad: 0.02) != nil }
    }
    private func senseHands(_ dt: Float) {
        var touch = false
        var region = ""
        var fastHit = false
        // 0.14.36 닿는 자리를 그 종 몸 굵기(몸 그물에서 잰 털 끝까지)와 손·든 도구 두께(세계 m)로 — FamCore TouchZone 설명.
        // 전엔 모든 종·나이 같은 모델 좌표 값(머리 8.5cm·몸통 9.8cm)이라, 작은 아기는 빗을 든 손이 등·옆구리에 닿지 않고 다리 곁에서만 닿았음
        var touchPt: SIMD3<Float>?
        for (hi, h) in s.room.hands.enumerated() where h.seen {
            let tool = s.props.contains { $0.heldBy == hi && $0.kind == .tool }
            let pad = TouchZone.handPad + (tool ? TouchZone.toolPad : 0)
            for pt in [h.palm, h.index, h.middle, h.thumb] {          // 쓰다듬을 땐 가운뎃손가락·엄지가 먼저 닿기도 함 (0.10.9)
                guard let r = bodyRegion(pt, pad: pad) else { continue }
                touch = true
                if r == "head" || r == "chin" { touchPt = pt; region = r }
                else { touchPt = touchPt ?? pt; if region.isEmpty { region = r } }
            }
            if touch && simd_length(h.vel - velo) > 2.2 { fastHit = true }
        }
        if touch { touchT += dt; untouchT = 0; touchRegion = region } else { untouchT += dt; if untouchT > 0.4 { touchT = 0 } }
        touching = touch
        touchPointW = touch ? touchPt : nil
        if touch || act == .held { lastTouchAt = s.now }
        // 0.13.72: 자는(또는 쓰다듬기 말고 다른 일을 하는) 팸의 거품도 문지르면 줄어듦 — 전엔 쓰다듬기 동작 안에서만 줄어, 자는 팸에게 샴푸를 쓰면
        // 아무리 문질러도 거품이 그대로였음. 자는 팸은 깨우지 않고 거품만 줄고, 다 헹궈지면 반짝임만 (몸 털기는 깨어 있을 때)
        if touch && foam > 0 && act != .petted && act != .held {
            lather()
            foam = max(0, foam - 0.09 * dt)
            pet.clean = min(1, pet.clean + 0.12 * dt)
            if foam == 0 {
                s.careFX(self, kind: 2)
                if act != .sleep { begin(.idle, for: 2); anim.setPosture(standName); anim.play("shake") }
            }
        }
        if fastHit && touchT < 0.12 && act != .held && act != .sleep && !baby && pet.bond < 0.6 {
            begin(.idle, for: 2)
            anim.play("startle")
            say("yip", gain: -8)
            pet.love = max(0, pet.love - 0.03)
            return
        }
        // 안기: 두 손바닥이 몸 아래를 받침 (갓난 강아지는 한 손으로도)
        var hold = false
        var mid = SIMD3<Float>(0, 0, 0)
        let hs = s.room.hands
        let bodyC = entity.convert(position: (skin.T[J.root] + skin.T[J.chest]) * 0.5, to: nil)
        let reachR: Float = 0.10 + 0.16 * g
        if hs[0].seen && hs[1].seen && hs[0].palmN.y > 0.25 && hs[1].palmN.y > 0.25 {
            let m: SIMD3<Float> = (hs[0].palm + hs[1].palm) * 0.5
            let apart = simd_distance(hs[0].palm, hs[1].palm)
            let horiz = simd_distance(SIMD2<Float>(m.x, m.z), SIMD2<Float>(bodyC.x, bodyC.z))
            if apart < 0.34 && horiz < reachR && m.y < bodyC.y + 0.05 && m.y > bodyC.y - 0.22 * g - 0.06 { hold = true; mid = m }
        }
        if !hold && g < 0.5 {
            for h in hs where h.seen && h.palmUp {
                let horiz = simd_distance(SIMD2<Float>(h.palm.x, h.palm.z), SIMD2<Float>(bodyC.x, bodyC.z))
                if horiz < 0.09 && h.palm.y < bodyC.y + 0.03 && h.palm.y > bodyC.y - 0.1 { hold = true; mid = h.palm }
            }
        }
        if hold { heldT += dt; unheldT = 0 } else { unheldT += dt; if unheldT > 0.35 { heldT = 0 } }
        if act == .held {
            if hold {
                var want = SIMD3<Float>(mid.x, mid.y + 0.012 - 0.105 * g * anim.growth.legY, mid.z)
                // 최근 1초 동안 받친 손바닥 높이 (내려놓기: 다리에 닿아 손이 가장 낮게 내려간 높이 — 0.13.20)
                holdPalms.append((s.now, mid.y))
                holdPalms.removeAll { s.now - $0.0 > 1.0 }
                // 눈에 너무 가까이 오지 않게 (비전프로는 눈앞 아주 가까운 것을 잘라 그려서, 얼굴 앞에 바짝 들면
                // 털·살갗이 잘려 나가고 그보다 안쪽의 눈알·혀만 보였음 — 0.10.0 의 가림 끄기로는 안 고쳐짐)
                let minD: Float = 0.30 + 0.12 * g
                let off = want - s.userPos
                if simd_length(off) < minD { want = s.userPos + simd_normalize(off + SIMD3<Float>(s.userFwd.x, 0, s.userFwd.z) * 1e-3) * minD }
                pos += (want - pos) * min(1, dt * 14)
                _ = face(s.userPos, dt, rate: 2)
            } else if unheldT > 0.35 {
                // 내 몸(다리·무릎) 위에 내려놓음: 스캔 그물에는 사람 몸이 없어 다리 위에 놓아도 뚫고 바닥까지 떨어졌음.
                // 앉아 있을 때 내 둘레(머리에서 90cm 안)에서, 스캔된 면(바닥·소파·의자)보다 5~90cm 위에 놓으면 내 다리·무릎 위로 봄 —
                // 높이는 놓기 전 1초 동안 받친 손바닥이 가장 낮게 내려간 높이(다리에 닿은 높이) - 손 두께 2cm.
                // (0.13.11~19 는 '손을 0.5초 멈춤'이 있어야 했는데, 손을 빼는 동안 손이 움직여 거의 늘 실패해 바닥까지 떨어졌음 → 뺌)
                // 0.13.44: 놓은 손 높이 그대로 머물게 하던 것(0.13.11~)을 뺌 — 손을 공중에서 놓으면 그 높이에 떠 있었음.
                // 놓으면 늘 떨어지고, 떨어질 곳은 '몸 밑에서 디딜 수 있는 가장 높은 면' 한 곳(fall)에서 정함:
                // 스캔한 면(바닥·소파·탁자) 또는 앉아 있는 내 허벅지(바닥에 앉으면 약 10~16cm, 의자면 앉은 면 + 12cm) — 서 있으면 내 몸은 없음
                begin(.fall)
                vy = 0
                anim.setPosture(standName)
                holdPalms.removeAll()
            }
        } else if heldT > 0.3 && act != .potty && act != .fall {
            let liftable = (g < 0.75 || pet.bond > 0.25) && s.now > escapeUntil
            if liftable {
                onPerch = nil
                begin(.held)
                anim.setPosture("held")
                if act == .sleep { pet.asleep = false }
            }
        }
    }

    /// 0.14.95 든 팸을 물건에 반쯤 걸치게 놓을 때 (형선님이 계단 앞에 내려놓으면 몸 뒤쪽이 계단 속): 그 바닥에 선 몸이 곁 물건에 닿으면
    /// 보던 방향 그대로 40cm 안의 가장 가까운 빈자리. 닿지 않거나 자리가 없으면 nil (놓은 자리 그대로).
    /// 몸 가운데가 물건 안이면 거기 넣으려는 것(화장실·잠자리·하우스·캣휠·바구니)이라 그 물건은 안 봄
    static var dropClearOn = true           // 견줌 시험 testPutDownPet 통과 (실행 53042381429)
    private func seekClear(_ fy: Float) {
        guard Dog.dropClearOn, !landBody, landY < fy + 0.02 else { return }
        guard let q = clearLanding(landY) else { return }
        fallTo = q; fallFrom = pos; fallT0 = actT
        fallDur = max(0.22, sqrt(2 * max(0, pos.y - landY) / 9.8), simd_distance(q, xz) / 0.9)
    }
    static var dropReach: Float = 0.40      // 이 안에 빈자리가 없으면 놓은 자리 그대로
    private var fallTo: SIMD2<Float>?
    private var fallFrom = SIMD3<Float>(0, 0, 0), fallT0: Float = 0, fallDur: Float = 0.22
    /// 내려앉을 때 보는 몸 크기: 걸음이 쓰는 몸(petBody)과 지금 모델을 잰 값 중 큰 쪽 — 종 모양이 바뀌어도 여기 적은 값 없이 따라감
    private var landBodySize: PetBody {
        var b = petBody
        let m = anim.D.standSize(age: Float(age))
        guard m.x > 0.01, g > 0.01 else { return b }
        b.k.nose = max(b.k.nose, b.k.nose * m.x * g / b.nose)
        b.k.halfW = max(b.k.halfW, b.k.halfW * m.y * g / b.halfW)
        b.k.rear = max(b.k.rear, b.k.rear * m.w * g / b.rear)
        return b
    }
    private func clearLanding(_ y: Float) -> SIMD2<Float>? {
        guard s.walkWorld?.hidesReal != true else { return nil }
        let c = xz
        // 다른 팸 위에 놓으면 그 뜻 그대로 (전과 같이 둠)
        if others.contains(where: { $0.act != .held && gap(to: $0) < -0.02 }) { return nil }
        let b = landBodySize, nav = s.room.nav
        let near = s.props.filter { $0.kind == .fixed && !["bed", "blanket", "cushion"].contains($0.base) && $0.heldBy == nil && $0.entity.isEnabled && !solidFree($0) }.compactMap { $0.placed }.filter { pl in
            guard !pl.spec.blocks.isEmpty, simd_distance(pl.o, c) < 1.8 else { return false }
            let l = pl.local(c)
            let hx = pl.spec.blocks.map { abs($0.c.x) + $0.h.x }.max() ?? 0, hz = pl.spec.blocks.map { abs($0.c.y) + $0.h.y }.max() ?? 0
            return abs(l.x) > hx || abs(l.y) > hz
        }
        func pen(_ q: SIMD2<Float>) -> Float { Fit.overlap(b, Fit.Pose(at: q, yaw: yaw, footY: y, lying: baby), near).pen }
        guard !near.isEmpty, pen(c) > 0.01 else { return nil }
        for d in Swift.stride(from: Float(0.03), through: Dog.dropReach, by: 0.03) {
            for k in 0..<16 {
                let a = Float(k) * .pi / 8, q = c + SIMD2<Float>(sin(a), cos(a)) * d
                if pen(q) > 0.002 || intoUser(q) || intoPack(q) { continue }
                if nav.ready && !nav.open && !nav.walkable(q.x, q.y) { continue }
                if let ly = s.surfaceBelow(SIMD3<Float>(q.x, pos.y, q.y), from: pos.y + 0.06), abs(ly - y) > 0.03 { continue }
                s.simLog?.append("\(pet.name) 내려놓은 자리가 물건에 걸쳐 \(Int(d * 100))cm 곁에 내려앉음")
                return q
            }
        }
        return nil
    }

    // MARK: 매 화면
    func tick(_ dt: Float) {
        guard dt > 0 else { return }
        if let e = tickEndXZ { noteMove("틱 밖", from: e) }
        defer {
            if let t = tailXZ { noteMove("뒷부분", from: t); tailXZ = nil }
            tickEndXZ = xz
        }
        // 맡은 물건은 붙들고 있는 동안 계속 맡음 (다른 팸이 같은 간식·장난감으로 몰려오지 않게)
        // (.ask 는 손에 든 장난감을 조를 때만 — 그 밖의 .ask(부르면 와서 봄 등)는 예전 할 일의 target 이 남아 있어,
        //  그 물건(간식 등)을 다른 팸이 못 쓰게 계속 붙들 수 있었음 — 0.12.9)
        if let t = target, act == .trick || act == .tug || act == .fetch || act == .toy || (act == .ask && phase >= 10) {
            // 0.14.11: 다른 팸이 먼저 맡은 장난감이면 다가가던 팸은 멈춰 지켜봄 — 전엔 맡기 결과를 버려, 던진 장난감에 여럿이 함께 몰려가
            // 서로 길을 막고 엉켜 멈칫거렸음(물어 오기가 끝나지 않던 까닭 하나). 이미 물었거나 물고 있는 중이면 그대로
            if !s.claim(t, pid), act == .fetch || act == .toy, carry !== t, pickTarget == nil {
                dbg("다른 팸이 먼저 맡음 — 지켜봄")
                target = nil; begin(.idle, for: 1.5); anim.overlay("ear_perk")
            }
        }
        lastDt = min(0.1, dt)
        let now = s.now
        anim.age = pet.age(Date().timeIntervalSince1970)
        actT += dt
        if let c = onPerch?.center { if perchSinceAt.map({ simd_distance($0, c) > 0.1 }) ?? true { perchSinceAt = c; perchSince = now } } else { perchSinceAt = nil }
        if anim.canPlay == nil { anim.canPlay = { [weak self] n in self?.roomForClip(n) ?? true } }
        if anim.allowClip == nil {
            anim.allowClip = { [weak self] n in
                guard let self else { return true }
                if Behave.isHindClip(n, cat: self.cat), !self.may(.hindStand) {
                    self.tallyUp("bh_block_hindclip")
                    return false
                }
                if Behave.isSitUpClip(n), !Proportion.hindOK(self.breed.id) {      // 0.14.36 닥스훈트 조르기 (몸 비율)
                    self.tallyUp("bh_block_situp")
                    return false
                }
                // 0.14.33 (형선님 12/21 3번 · 기기 기록 묻힘 10번 중 8번이 '서 있다 엎드리기·앉았다 눕기·누워 발 핥기·털 고르기'): 선 자리에서 그대로
                // 엎드리거나 누우면 몸이 앞뒤·옆으로 늘어나는데(누운 몸 폭·길이), 그 자세의 몸 자리를 보지 않아 곁의 그릇·바구니·분수·스크래처 속으로
                // 몸이나 발이 들어갔음 (보던 곳은 대본 두 군데뿐). 이제 누운 자세로 바뀌는 모든 길(자세·동작)에서 같은 검사 — 자리가 없으면 눕지 않고
                // 가까운 트인 자리로 옮겨 감 (다음 화면). 누운 자세인지는 그 동작의 몸 높이로 정함 — 종·동작마다 따로 적은 이름 없음
                if self.lyingClip(n), !self.lyingClip(self.anim.posture), self.mayCheckLie, !self.roomToLie() {
                    self.tallyUp("lie_block")
                    self.lieBlocked(n)
                    return false
                }
                return true
            }
        }
        stepAside()
        standOutOfItems()
        if let q = lieEscape {
            lieEscape = nil
            // 0.14.34: 할 일 없이 쉬려던 때만 옮겨 감 (멍때림·어슬렁·지켜봄, 서 있다 잠들려던 때). 어울리기·인사 등 다른 일 중엔 눕지만 않음 —
            // 0.14.33 은 어떤 일 중이든 옮겨 가 어울리던 상대를 두고 떠났음. 옮겨 가는 걸음도 갇힘 빠져나오기(shuffle)가 아닌 보통 걸음(travel):
            // shuffle 은 자세가 바뀌는 중(앉았다 일어남 등)에도 몸을 옮겨 시뮬레이션 #65·#66 에서 '발 없이 미끄러짐'이 판마다 6~7번으로 늘었음 (#63 은 1번)
            if mayCheckLie, [Act.idle, .wander, .watch].contains(act) || (act == .sleep && anim.posture == standName) { begin(.wander); lieGoal = q }
        }
        senseHands(dt)
        chaseGoCheck()
        // 0.14.23 알아듣고 시작한 재주가 9초 안에 되지 않았으면 이상 동작 기록에 까닭과 함께 한 줄 (도카 '낮은포복')
        if let c = cmdCheck, (trickDone[c.k] ?? -99) >= c.at {
            cmdCheck = nil
            s.noteVoice(String(format: "%@ · 재주 '%@' 함 (%.1f초)", pet.name, Dog.trickTitle(c.k, cat: cat), (trickDone[c.k] ?? now) - c.at))
        }
        if let c = cmdCheck, now > c.at + 9 {
            cmdCheck = nil
            if (trickDone[c.k] ?? -99) < c.at {
                s.noteTrickMiss("\(pet.name) · 재주 '\(Dog.trickTitle(c.k, cat: cat))' 알아들었는데 하지 않음 · \(String(describing: act)) \(anim.posture)"
                                + (recentWhy(within: 10).map { " · 앞서: " + $0 } ?? ""))
            }
        }
        let g0 = (xz, yaw, anim.posture)
        react(dt)
        noteMove("react", from: g0.0)
        let m1 = xz
        travMoved = 0
        step(dt)
        do {
            let sd = simd_distance(xz, m1)
            if travMoved > 0.0002 { moveLog.append((s.now, "걸음", travMoved)) }
            if sd - travMoved > 0.0002 { moveLog.append((s.now, "일(\(act))", sd - travMoved)) }
        }
        let m2 = xz
        poseGuard(g0.0, g0.1, g0.2)
        noteMove("poseGuard", from: m2)
        let m3 = xz
        leashPull(dt)
        noteMove("leash", from: m3)
        // 심장사상충: 움직이다 이따금 기침 (0.13.8 — 재채기 소리로)
        if pet.ill == "heartworm" && act != .sleep && s.now > coughAt {
            coughAt = s.now + Double.random(in: 25...70, using: &Rng.g)
            fx("sneeze", gain: -16)
        }
        chatter()
        if s.explorePid == pid { exploreTick(dt) }
        // 높이: 디딘 면에 붙음 (안겼을 때·떨어질 때 빼고)
        // 앞발·뒷발 아래 높이를 따로 봄: 방석 둘레 쿠션처럼 높이가 다른 곳에선 몸을 기울여 넘어감
        // (0.9: 가운데 한 점 높이만 봐서 쿠션을 몸 반쯤 파묻힌 채 지나가다 끝에서 갑자기 올라섰음)
        // 올라가 있던 면(소파 등) 밖으로 끌려 나오면 떨어짐 — 0.10.2 까지: 소파 위에서 장난감을 문 채 끌려 나와,
        // 높이를 '올라가 있는 면 높이'로만 셈해 소파 밖 공중을 바닥처럼 딛고 섰음
        if let pc = onPerch, act != .held && act != .fall && act != .perch {
            let d = pos - pc.center
            // 무릎 위(0.13.6)에서 다른 일(쓰다듬기 등)을 하는 중에 내가 일어서거나 옮겨 앉으면 그 자리에 떠 있지 않고 떨어져 내려옴
            let lapGone = pc.lap && !lapStill(pc)
            if lapGone || abs(simd_dot(d, pc.ax)) > pc.half.x + 0.04 || abs(simd_dot(d, pc.az)) > pc.half.y + 0.04 {
                onPerch = nil
                if carry != nil { dropCarry(soft: true) }
                vy = 0
                begin(.fall)
                anim.setPosture(standName)
            }
        }
        // 0.13.44: 높은 면(소파·스툴) 위에 있는 동안 몸 밑에 실제 면(스캔 그물)이 있는지 0.3초마다 확인 — 없으면 떨어짐.
        // 인식된 면 사각형이 'ㄱ'자 소파처럼 빈 바닥 위까지 덮으면 그 사각형 안을 걸어 공중으로 나가 떠 있었음
        if let pc = onPerch, pc.prop, act != .held, act != .fall, !(act == .perch && [3, 6, 9].contains(phase)),
           !s.propPerches.contains(where: { simd_distance($0.center, pc.center) < 0.05 }) {
            // 계단·캣타워를 들어 옮기거나 치웠으면 아래로 떨어짐 (방 물건의 면은 아래 스캔 면 확인에서 빠짐 — 0.13.83)
            onPerch = nil; vy = 0; begin(.fall); anim.setPosture(standName)
        }
        if let pc = onPerch, !pc.lap, !pc.shelf, !pc.prop, act != .held, act != .fall, !(act == .perch && [3, 5, 6, 9].contains(phase)), s.now > perchCheckAt {
            perchCheckAt = s.now + 0.3
            // 0.13.60: 몸 가운데·앞·뒤 세 점 중 하나라도 면이 있으면 그대로 (스캔 그물 구멍·쿠션 굴곡 한 점 때문에 떨어지지 않게), 견주는 높이도 8cm
            let fw = SIMD3<Float>(fwd.x, 0, fwd.z) * (0.1 * g)
            let ys = [pos, pos + fw, pos - fw].map { s.surfaceBelow(SIMD3<Float>($0.x, pc.center.y, $0.z), from: pc.center.y + 0.06, roomOnly: true) ?? -99 }
            if ys.allSatisfy({ $0 < pc.center.y - 0.08 }) {
                onPerch = nil
                if carry != nil { dropCarry(soft: true) }
                vy = 0
                begin(.fall)
                anim.setPosture(standName)
            }
        }
        var mk = xz
        clearBody()
        noteMove("clearBody", from: mk); mk = xz
        kickToys()
        unstack(dt)
        noteMove("unstack", from: mk); mk = xz
        yieldToUser()
        noteMove("yieldToUser", from: mk); mk = xz
        watchLoops()
        noteMove("watchLoops", from: mk)
        if var h = hopMove {
            // 짧게 뛰어넘기: 동작(hop)이 땅을 박차는 동안 몸을 포물선으로 옮김
            h.t += dt
            let u = min(1, max(0, (h.t - h.start) / h.dur))
            let su = Q.ss(u)
            pos.x = h.from.x + (h.to.x - h.from.x) * su
            pos.z = h.from.z + (h.to.z - h.from.z) * su
            pos.y = h.from.y + (h.to.y - h.from.y) * su + h.arc * sin(.pi * u)
            hopMove = h.t > h.start + h.dur ? nil : h
        }
        tailXZ = xz
        var tilt: Float = 0
        let wheelAir = act == .scratch && target?.base == "catwheel" && (phase == 3 || phase >= 8)        // 캣휠 오르내리며 나는 중 (0.13.93)
        // 0.13.97: 높은 곳으로 가는 일(perch)도 바닥을 걸어 뛸 자리로 가는 동안(0·1·2·10, 아직 면에 오르지 않음)은 발밑 높이를 따름 — 전엔 perch 일 전체를
        // 빼, 잠자리 테두리(10cm) 위에서 일어나 소파 쪽으로 걸어 나가면 그 높이 그대로 공중을 걸었음(뛰어오를 때에야 내려옴)
        let perchGround = onGroundForPerch
        if act != .held && act != .fall && (act != .perch || perchGround) && hopMove == nil && !wheelAir {
            let br = bodyRest()
            pos.y += (br.y - pos.y) * min(1, dt * 10)
            tilt = br.tilt
        }
        bodyTilt += (tilt - bodyTilt) * min(1, dt * 8)
        // 0.13.89 마지막 막이 (모든 움직임 — 걷기·밀려남·덮치기·뛰기·되짚기·빠져나오기 모두): 이번 화면의 움직임이 닫힌 실제 문이나 저장한 벽 줄을
        // 건너면 건너기 전 자리로 되돌림. 전엔 길찾기만 닫힌 문을 막고, 막힌 칸에서 빠져나오기(escapes)·온 길 되짚기·덮치기·곧게 걷기(터널·하우스·문 앞)
        // 같은 길찾기 밖의 움직임은 문을 그대로 지나가, 닫힌 문 너머 방에 들어가 갇혔음 (사람이 따라가면 실제 문에 부딪힐 수 있어 위험)
        if act != .held, let m = s.room.nav.mask, simd_distance(SIMD2<Float>(pos.x, pos.z), SIMD2<Float>(lastPos.x, lastPos.z)) > 1e-5,
           m.stepCrosses(SIMD2<Float>(lastPos.x, lastPos.z), SIMD2<Float>(pos.x, pos.z)) {
            pos.x = lastPos.x; pos.z = lastPos.z
            if !path.isEmpty { path.removeAll() }
            pounceDist = 0
        }
        velo = (pos - lastPos) / dt
        watchStuck()
        watchNoProgress()
        watchDoors(SIMD2<Float>(lastPos.x, lastPos.z))
        lastPos = pos
        dropCrumb()
        entity.position = pos
        entity.orientation = Q.ry(yaw) * Q.rx(-bodyTilt)
        trackEffectors(lastDt)
        if let t = pickTarget, pickStarted, s.now >= pickAt {
            // 0.13.93: 실제 입이 무는 자리에 닿았을 때만 묾 (전엔 몸 가운데 기준 14cm 안이면 물건이 입으로 휙 붙었음).
            // 닿지 않았으면 어긋난 만큼 고쳐 서서 다시 (세 번까지) — 그래도 안 되면 그 물건은 잠시 포기
            let bp = t.bitePoint(from: pos)
            let mw = mouthWorld
            let dm = simd_distance(bp, mw)
            // 0.14.11 (21): 옆과 높이를 나눠 봄 — 먹기(mouthOn)와 같은 규칙. 옆은 예전 한도 그대로, 높이는 그 한도(5cm 이상) 안이거나 고개를
            // 끝까지 숙였는데(더 숙여도 입이 안 내려감, dipLowest) 턱 속 입 점이 14cm 안이면 닿은 것. 숙여 무는 동작 0.34초 한 순간만 재지 않고 0.8초 동안 기다림
            // (고개 숙이기가 아직 덜 됐을 수 있음). 전엔 그 한 순간의 공 모양 거리만 봐 '입 어긋남 26~31cm'로 세 번 실패 → 그 공은 포기
            // (시뮬레이션 fetch: 공 앞까지 가서 12번 모두 못 묾)
            let tolH: Float = pickByClip ? 0.035 + 0.02 * g : 0.06 + 0.04 * g
            let dh = simd_distance(SIMD2<Float>(bp.x, bp.z), SIMD2<Float>(mw.x, mw.z))
            let low = mw.y < bp.y + max(tolH, 0.05) || (dipLowest && mw.y < bp.y + 0.14)
            let alive = s.props.contains(where: { $0 === t }) && t.heldBy == nil
            if alive && dh < tolH && low {
                s.simLog?.append(String(format: "%@ 물기 %ld번째 닿음 (옆 %.3f 높이 %.3f 숙임 %.2f)", pet.name, pickTries + 1, dh, mw.y - bp.y, anim.dip))
                pickTarget = nil; pickBest = nil
                carryFrom = t.pos; carryBlend = 0
                grab(t)
            } else if alive && s.now < pickAt + (dh < tolH ? 0.8 : 0.25) {
                // 옆은 맞고 고개가 아직 덜 숙여짐 — 더 숙일 때까지 기다림.
                // 0.14.11 (27): 옆이 어긋나도 0.25초 더 봄 — 무는 동작이 가장 낮은 때(0.30~0.38초)를 지나는 동안. 큰 팸·늙은 팸은 동작이 느려
                // 0.34초엔 아직 고개를 들고 있었음(시뮬레이션: 그때 몸 기준 입 높이 15~18cm = 선 자세). 그동안 가장 가까웠던 때를 고칠 값으로 씀
                if pickBest == nil || dm < pickBest!.dm { pickBest = (dm, bp, mw) }
            } else if pickByClip && pickTries < 3 && alive {
                pickTries += 1
                let bq = (pickBest.map { $0.dm < dm } ?? false) ? pickBest!.bp : bp
                let mq = (pickBest.map { $0.dm < dm } ?? false) ? pickBest!.mw : mw
                pickBest = nil
                let dq = simd_distance(bq, mq), hq = simd_distance(SIMD2<Float>(bq.x, bq.z), SIMD2<Float>(mq.x, mq.z))
                pickCorr = SIMD2<Float>(bq.x - mq.x, bq.z - mq.z)
                pickLog = String(format: "입 어긋남 %.3f (옆 %.3f 높이 %.3f 숙임 %.2f)", dq, hq, mq.y - bq.y, anim.dip)
                // 0.14.11 (24) 시뮬레이션 기록만: 몸이 보는 쪽 기준으로 공·입이 어디 있었는지 (앞+ 뒤−, 오른쪽+) — 입이 공 너머인지 옆인지 가리려고
                if s.simLog != nil {
                    let f = SIMD2<Float>(sin(yaw), cos(yaw)), sd = SIMD2<Float>(f.y, -f.x)
                    let b = SIMD2<Float>(bq.x, bq.z) - xz, m = SIMD2<Float>(mq.x, mq.z) - xz
                    s.simLog?.append(String(format: "%@ 물기 %ld번째 안 닿음: %@ · 공 앞 %.2f 옆 %.2f · 입 앞 %.2f 옆 %.2f · 공빠르기 %.2f · 설 자리 %@", pet.name, pickTries, pickLog,
                        simd_dot(b, f), simd_dot(b, sd), simd_dot(m, f), simd_dot(m, sd), simd_length(t.velocity),
                        pickStand.map { String(format: "%.2f", simd_distance($0, xz)) } ?? "-"))
                    // (25) 기록만: 그때 동작 이름과 몸 기준(크기 1) 입 자리 — 뼈 계산(물기 자세 입 앞 8~13cm)과 실제가 다른지 보려고
                    let jl: SIMD3<Float> = skin.T[J.jaw] + skin.R[J.jaw] * (skin.S[J.jaw] * anim.D.bitePoint)
                    s.simLog?.append(String(format: "%@ 물기 자세: 동작 %@ · 몸 기준 입 앞 %.3f 높이 %.3f · 엉덩이 앞 %.3f 가슴 앞 %.3f · 크기 %.2f · 가장 낮음 %@", pet.name, anim.current,
                        jl.z, jl.y, skin.T[J.root].z, skin.T[J.chest].z, entity.scale.x, dipLowest ? "예" : "아니오"))
                    let w0 = entity.convert(position: .zero, to: nil), wm = entity.convert(position: jl, to: nil)
                    let mm: SIMD3<Float> = pos + entity.orientation.act(entity.scale * jl)
                    s.simLog?.append(String(format: "%@ 좌표: 몸 세계-자리 %.3f %.3f %.3f · 세계 입-부모 입 %.3f %.3f %.3f · 손셈 입-부모 입 %.3f %.3f %.3f", pet.name,
                        w0.x - pos.x, w0.y - pos.y, w0.z - pos.z, wm.x - mw.x, wm.y - mw.y, wm.z - mw.z, mm.x - mw.x, mm.y - mw.y, mm.z - mw.z))
                }
                // 0.14.11 (23): 옆으로 10cm 넘게 어긋났으면 걸음으로 고치지 않고, 지금 잰 '몸 가운데 → 숙인 입' 거리로 설 자리를 다시 잡음.
                // 설 자리는 몸 모양의 입 거리(18.5cm × 크기, 서서 고개 든 입)로 잡았는데, 바닥까지 숙이면 목이 앞으로 뻗어 입이 몸 앞 30cm 남짓 —
                // 몸이 공에 너무 다가서 공이 가슴 밑에 들고 입은 공 너머 21~36cm 에 내려왔음(시뮬레이션 fetch 기록 '옆 0.21~0.36').
                // 고친다고 그 자리에서 뒤로 옮겨도 뒷걸음 한도(15cm)·돌기 3초에 걸려 더 어긋났음. 종·팸마다 따로 두지 않고 재어서 씀
                if simd_length(pickCorr!) > 0.1 {
                    let mr = simd_distance(SIMD2<Float>(mq.x, mq.z), xz)
                    if mr > 0.08 && mr < 0.7 { pickReach = mr }          // (27) 물기 자세의 입 거리는 간식 매트(먹는 자세)와 따로
                    pickCorr = nil; pickStand = nil; pickArrived = false
                }
                pickStarted = false
                pickAt = s.now + 99
            } else {
                pickTarget = nil; pickBest = nil
                if pickTries >= 3 { markNoReach(t) }
            }
        }
        // 고개 높이 맞추기: 먹고 마실 땐 입을 그릇 속 사료·물 높이까지, 물 땐 물건 높이까지 (동작만으론 큰 강아지 입이 그릇 위 10cm 에 떠 있었음)
        var dipY: Float?
        if (act == .eat || act == .drink) && phase == 2, let b = target { dipY = b.pos.y + b.contentY + 0.006 + rimLift }
        if let t = pickTarget, pickStarted { dipY = t.pos.y + (t.biteOff > 0 ? 0.008 : 0.004) }
        if act == .tug && phase == 1, let b = tugBite { dipY = b.y }                 // 물고 당길 땐 입을 장난감 높이로 (0.12.7)
        // 0.14.11 먹기 한 규칙: 입이 먹을 것에 닿아야 하는 동작(간식 매트·간식 공 알갱이 …)은 step 이 그 높이를 eatDipY 에 둠 — 그릇·물기와 같은
        // 고개 숙이기. 전엔 eat_lift 동작만으로 숙여, 입이 바닥 위 8~11cm 에 멈춰 3~5cm 높이 간식에 한 번도 닿지 않았음(시뮬레이션 SIMPROBE)
        if dipY == nil, let y = eatDipY { dipY = y }
        eatDipY = nil
        if let y = dipY {
            // 0.14.11 (25): 더 숙이면 입이 실제로 내려가는 쪽으로만 숙임. 고개를 가슴 쪽으로 만 동작(물기·냄새·먹기)에선 더 숙일수록
            // 머리가 가슴 밑으로 말려 입이 위·뒤로 감(동작 데이터 뼈 계산: 물기 자세 숙임 0 → 0.9 에 입 높이 7.7 → 11.1cm, 앞 11.3 → 7.9cm).
            // 전엔 입이 높으면 늘 더 숙여, 입이 가장 높고 가장 뒤인 한도(0.9)까지 갔음(시뮬레이션 물기 실패 '숙임 0.86~0.90'). 지금 자세에서
            // 숙임을 조금 바꿀 때 입이 오르는지 내리는지를 목·머리 관절 돌림으로 바로 계산해(뼈 위치만 씀, 종·팸마다 값 없음) 그쪽으로만 감 —
            // 고개를 든 자세처럼 더 숙이면 입이 내려가는 때는 전과 같음. 가장 낮은 곳에 닿으면 '더 못 내려감'(dipLowest)
            // 0.14.56: 먹고 마시고 맡을 땐 실제 입술 높이로 (물기·당기기는 전과 같은 입 점)
            let biting = (pickTarget != nil && pickStarted) || act == .tug
            let my = biting ? mouthWorld.y : lipY
            let jl: SIMD3<Float> = biting ? skin.T[J.jaw] + skin.R[J.jaw] * (skin.S[J.jaw] * anim.D.bitePoint) : lipLocal
            let dn: SIMD3<Float> = simd_cross(skin.R[J.neck].columns.0, jl - skin.T[J.neck])
            let dhd: SIMD3<Float> = simd_cross(skin.R[J.head].columns.0, jl - skin.T[J.head])
            let dm: SIMD3<Float> = dn * 0.55 + dhd * 0.45
            let slope = entity.orientation.act(dm).y                      // 숙임 1 당 입 높이 변화 (몸 크기 1 기준, − 면 숙이면 내려감)
            let k = -slope / max(abs(slope), 0.03)
            // 0.14.57 먹고 마실 땐 턱이 그릇 벽에 닿으면 고개를 더 들 수 있게 (새끼는 선 채로도 입이 테두리보다 낮음)
            let dipMin: Float = (act == .eat || act == .drink) && phase == 2 ? -0.8 : -0.25
            if let t = pickTarget, pickStarted {
                // 0.14.11 (28) 물기: 높이만 맞추지 않고 입과 무는 자리 사이 거리(높이·앞뒤)가 줄어드는 쪽으로 — 목을 뻗은 무는 자세에서 더 숙이면
                // 입이 몇 mm 내려가는 대신 4~5cm 뒤로 와, 높이만 보면 공 앞 6~7cm 에 멈췄음(시뮬레이션 (27) '입 앞 0.12~0.14 · 공 앞 0.18~0.20')
                let e: SIMD3<Float> = mouthWorld - t.bitePoint(from: pos)
                let dw: SIMD3<Float> = entity.orientation.act(dm)
                anim.dip = max(-0.25, min(0.9, anim.dip - simd_dot(e, dw) / max(simd_length(dw), 0.03) * 9 * dt))
            } else {
                anim.dip = max(dipMin, min(0.9, anim.dip + (my - y) * 9 * dt * k))
            }
            dipLowest = my > y + 0.005 && (abs(slope) < 0.012 || (anim.dip > 0.89 && slope < 0) || (anim.dip < dipMin + 0.01 && slope > 0))
            // 0.14.56 몸 낮추기: 목·머리로 더 못 내려가는데 입술이 아직 먹을 것 위에 떠 있으면 앞가슴을 낮춰 마저 내려감 (넘치면 되돌아감).
            // 전엔 목·머리만 숙여, 다 큰 여섯 종 모두 입술이 매트·그릇·바닥 위 6~13cm 에 멈췄음 (코카가 가장 높음 — tools/mouth_check.py)
            let can = !biting && anim.posture == "stand" && !anim.moving && !anim.inTransition
            let e = my - y - 0.004
            let bottom = abs(slope) < 0.03 || (anim.dip > 0.89 && slope < 0) || (anim.dip < dipMin + 0.01 && slope > 0)
            if !can { anim.crouch *= max(0, 1 - 5 * dt) }
            else if e < 0 || bottom { anim.crouch = max(0, min(DogAnimator.crouchMax, anim.crouch + max(-1.2, min(1.2, e * 20)) * dt)) }
            if can, act == .eat || act == .drink, phase == 2 {
                if anim.crouch < crouchMin { anim.crouch = min(crouchMin, anim.crouch + 1.2 * dt) }
                anim.crouch = min(anim.crouch, crouchCap)
            }
            lowering = can && e > 0.008 && anim.crouch < DogAnimator.crouchMax - 0.01
            if lowering { dipLowest = false }
        } else { anim.dip *= max(0, 1 - 5 * dt); anim.crouch *= max(0, 1 - 5 * dt); dipLowest = false; lowering = false }
        if dropAt > 0 && s.now >= dropAt { dropCarry(soft: true) }
        // 0.13.45 덮치기 한 규칙: 덮치기 동작(pounce)은 제자리 동작이고, 몸이 앞으로 나가는 것은 여기서 실제 자리로 — 뛰어오르는 때(.38초)부터
        // 내려앉는 때(.56초)까지. 얼마나 나갈지는 부른 쪽이 정하고(벌레·깃털까지), 정하지 않았으면 몸 길이 반(12cm × 크기)
        if anim.current == "pounce" {
            if !pounceSeen {
                pounceSeen = true
                let dist = pounceDist ?? 0.12 * g
                let dir = pounceDir ?? SIMD2<Float>(fwd.x, fwd.z)
                if dist > 0.005 && simd_length(dir) > 1e-4 { lunge = (simd_normalize(dir), dist, dist / (0.18 / max(0.3, anim.rate))); lungeAt = s.now + 0.38 / Double(max(0.3, anim.rate)) }
                pounceDist = nil; pounceDir = nil
            }
        } else { pounceSeen = false }
        if let lg = lunge, s.now >= lungeAt {
            // 덮치기 앞으로 나감 (몸 안·다른 팸·막힌 곳으로는 안 감)
            let m = min(lg.left, lg.rate * dt)
            let np = xz + lg.dir * m
            if m > 0 && !intoUser(np) && !intoPack(np) && !intoFixed(np, goal: xz) && (s.room.nav.open || s.room.nav.walkable(np.x, np.y)) { pos.x = np.x; pos.z = np.y; lunge = (lg.dir, lg.left - m, lg.rate) } else { lunge = nil }
            if (lunge?.left ?? 0) <= 0 { lunge = nil }
        }
        entity.scale = SIMD3<Float>(repeating: g)
        hit.scale = SIMD3<Float>(repeating: max(1, 0.55 / g))
        // 기분에 따른 꼬리·숨
        let p = pet
        anim.asleep = act == .sleep && phase >= 2
        // 코카스패니얼은 '늘 꼬리를 흔드는 개' — 기분이 보통이어도 흔듦 (0.13.6)
        // 이름을 들은 0.5~0.9초 뒤: 고개 갸웃(늘 같지 않게) · 가끔 짧게 짖거나(강아지, 기분 좋을 때) 그냥 바라봄
        if nameFollowAt > 0 && s.now > nameFollowAt {
            nameFollowAt = 0
            if act != .sleep && act != .eat && act != .drink && act != .potty && act != .held {
                let r = Float.random(in: 0...1, using: &Rng.g)
                if r < 0.55 { anim.overlay(Bool.random(using: &Rng.g) ? "tilt_l" : "tilt_r") }
                else if !cat && r < 0.75 && pet.mood > 0.5 && !s.userSpeaking { bark() }
            }
        }
        anim.wagBoost = act == .sleep ? 0 : (by(breed.romp, 0.8, 0.35) + 1.1 * p.mood + (touching ? 0.6 : 0) + (act == .greet ? 0.8 : 0) + (s.now - nameHeardAt < 3 ? 0.7 : 0))
        if cat { catTailMood(); purrTick() }
        // 사람 곁에 머문 시간 / 떨어져 지낸 시간 (곁에 있고 싶은 마음에 씀)
        if simd_distance(xz, SIMD2<Float>(s.userPos.x, s.userPos.z)) < 1.4 && act != .sleep { nearT += dt; awayT = max(0, awayT - dt * 2) }
        else { awayT += dt; nearT = max(0, nearT - dt * 0.6) }
        anim.breathRate = (act == .zoom || act == .fetch) ? 1.6 : 0.38
        // 부딪히기 전에 늦춘 걸음 (다리 박자도 함께 느려져 발이 미끄러지지 않음)
        let easeTo: Float = Dog.aheadEase && s.now < easeUntil && walkingBy ? easeGoal : 1
        easeNow += (easeTo - easeNow) * min(1, dt * 8)
        anim.rate = (stage == .social ? 1.1 : (stage == .juvenile ? 1.05 : 1 - 0.22 * Growth.old(Float(age), kind))) * breed.pace * easeNow     // 0.14.20 품종 빠르기 (벵갈 1.12 · 페르시안 0.86)
        // 바라볼 곳: 손에 든 것 > 쓰다듬는 손 > 사람 얼굴 > 장난감
        var look: SIMD3<Float>?
        if let t = lookTarget() { look = entity.convert(position: t, from: nil) }
        anim.look = look
        // 먹고 마실 때는 그릇 속을 내려다봄 (입이 사료·물에 닿게)
        anim.lookOn = (act == .eat || act == .drink) ? (phase == 2 ? 0.8 : 1) : ((act == .sleep || act == .potty) ? 0 : 1)
        anim.turnRate = dt > 1e-4 ? Q.adiff(yaw, earYawPrev) / dt : 0          // 몸 도는 빠르기 (코카 귀 흔들림)
        earYawPrev = yaw
        moveRate = dt > 1e-4 ? min(2, simd_distance(xz, moveXZPrev) / dt) : 0          // 실제로 옮겨 간 빠르기 (장난감 밀기)
        moveXZPrev = xz
        anim.groundSpeed = beltSpeed ?? moveRate
        anim.beltLock = beltSpeed != nil
        beltSpeed = nil
        wheelUnderfoot(dt)
        // 0.13.80 테스트 표시: 걸음·뛰기 동작 없이 몸이 바닥을 미끄러져 나가면 무슨 일 중이었는지 남김 (앉은 채 1m 미끄러진 것의 출처 찾기)
        if !anim.moving && act != .perch && act != .fall && act != .held && hopMove == nil && lunge == nil && moveRate > 0.12 && moveRate < 1.9 {
            slideAcc += moveRate * dt
        } else { slideAcc = max(0, slideAcc - dt * 0.2) }
        // 0.13.81 테스트 표시: 걸음은 하는데 몸이 그 걸음 빠르기보다 35% 넘게 빨리 나가면(발 박자는 1.5배까지만 따라감 — 그 너머는 미끄러져 보임)
        // 무슨 일·걸음이었는지 남김 (사용자: 축지법·스케이팅처럼 보임). 거꾸로 화면 사이가 길게 벌어진 때(끊김)도 셈
        if anim.moving, !(anim.gait?.hasPrefix("pivot") ?? false), hopMove == nil, lunge == nil {
            let ex = abs(anim.speed)
            if ex > 0.05 && moveRate > ex * 1.35 { fastAcc += (moveRate - ex) * dt; fastRatio = max(fastRatio, moveRate / ex) } else { fastAcc = max(0, fastAcc - dt * 0.1) }
            if fastAcc > 0.08 && s.now > slideLogAt {
                slideLogAt = s.now + 3
                dbg("걸음보다 빨리 \(Int(fastRatio * 100))% · \(String(describing: act)) \(phase) \(anim.gait ?? "-")")
                fastAcc = 0; fastRatio = 0
            }
        }
        if dt > 0.03 { hitchAt.append(s.now) }
        // 긴 발톱 (0.13.84): 발톱 깎을 때가 많이 지나면 딱딱한 바닥을 걸을 때 딸깍딸깍 (방석·담요 위나 높은 곳에선 안 남)
        if s.now > nailCheckAt { nailCheckAt = s.now + 5; nailsLong = Care.dues(pet).contains { $0.id == "nails" && $0.late } }
        if nailsLong, anim.moving, onPerch == nil, act != .held, moveRate > 0.08, s.walkWorld?.hidesReal != true,
           abs(pos.y - (s.room.floorY ?? pos.y)) < 0.01, s.now > nailClickAt {
            nailClickAt = s.now + Double(max(0.16, 0.42 - 0.12 * moveRate))
            SoundBank.shared.play("clink", on: entity, gain: -34, speed: Double.random(in: 2.0...2.6, using: &Rng.g))
        }
        hitchAt.removeAll { s.now - $0 > 5 }
        if slideAcc > 0.12 && s.now > slideLogAt {
            slideLogAt = s.now + 3
            dbg("발 없이 미끄러짐 \(Int(slideAcc * 100))cm · \(String(describing: act)) \(phase) \(anim.current)")
            slideAcc = 0
        }
        var job = anim.tick(dt)
        plantFeet(&job, dt)
        if Dog.simBones {
            let f = anim.D.fk(job.pose, job.growth, lift: job.lift), p = entity.position, q = entity.orientation
            simJoints = f.1.map { p + q.act($0 * g) } + pawNow
        }
        let lv: SIMD3<Float> = simd_quatf(angle: -yaw, axis: SIMD3<Float>(0, 1, 0)).act(velo)
        job.sway = simd_clamp(lv * (-0.22), SIMD3<Float>(repeating: -0.5), SIMD3<Float>(repeating: 0.5))
        let dist = simd_distance(pos, s.userPos)
        job.shells = dist > 3.5 ? 9 : (dist > 2 ? 12 : SkinK.N)
        if act == .held || act == .fall { job.floorD = -9 }
        // 0.13.39: 털을 눌러 주는 바닥은 올라선 면(높은 곳·방석·침대·담요) 안에서만 — 가장자리 밖으로 나간 엉덩이·배 털까지
        // 그 면 높이로 눌려 허공에 납작한 판(맨살 같은 조각)이 보였음. 면 밖은 방 바닥에서 눌림
        if act != .held && act != .fall {
            var foot: (c: SIMD3<Float>, ax: SIMD3<Float>, az: SIMD3<Float>, half: SIMD2<Float>)?
            if let pc = onPerch {
                foot = (pc.center, pc.ax, pc.az, pc.half)
                // 0.14.1: 해먹은 천 전체(40×30cm)를 받치는 면으로 — 전엔 누울 자리(24×16cm)만 면으로 보고 그 밖은 방 바닥(45cm 아래)에서
                // 눌러, 그 자리 밖으로 나간 몸 둘레 털이 처져 천 밑으로 비쳐 나왔음 (천 처짐만 고친 0.13.94·0.13.98 뒤에도 되풀이된 까닭)
                if pc.prop, hammockAt(pc.center) != nil { foot = (pc.center, pc.ax, pc.az, Specs.slingHalf) }
            }
            else if let fy = s.room.floorY, pos.y - fy > 0.003,
                    let p = s.props.first(where: { $0.kind == .fixed && $0.heldBy == nil && $0.footHalf != nil && $0.top(at: SIMD3<Float>(pos.x, fy, pos.z)) != nil }),
                    let h = p.footHalf {
                let ax = p.entity.convert(direction: SIMD3<Float>(1, 0, 0), to: nil), az = p.entity.convert(direction: SIMD3<Float>(0, 0, 1), to: nil)
                foot = (SIMD3<Float>(p.pos.x, pos.y, p.pos.z), simd_normalize(SIMD3<Float>(ax.x, 0, ax.z)), simd_normalize(SIMD3<Float>(az.x, 0, az.z)), h)
            }
            if let f = foot {
                let c = entity.convert(position: f.c, from: nil)
                let ex = entity.convert(position: f.c + f.ax * f.half.x, from: nil) - c
                let ez = entity.convert(position: f.c + f.az * f.half.y, from: nil) - c
                let lx = simd_length(SIMD2<Float>(ex.x, ex.z)), lz = simd_length(SIMD2<Float>(ez.x, ez.z))
                if lx > 1e-4 && lz > 1e-4 {
                    job.floorC = SIMD2<Float>(c.x, c.z)
                    job.floorAx = SIMD2<Float>(ex.x, ex.z) / lx
                    job.floorHalf = SIMD2<Float>(lx, lz)
                    if let fy = s.room.floorY { job.floorOut = entity.convert(position: SIMD3<Float>(pos.x, fy, pos.z), from: nil).y }
                }
            }
        }
        // 0.14.9 터널 안: 몸 가운데가 터널 안(또는 입구에 걸침)이면 어떤 일을 하든 털·몸을 터널 안쪽 단면 안으로 누름 (DogSkin · Specs.tunnelClamp).
        // 0.14.1 은 터널 놀이(scratch) 동안만, 몸이 어디 있든 켜져 — 입구로 걸어가는 동안 온몸이 터널 쪽으로 납작하게 끌려가 길게 늘어났고(영상),
        // 세로 판으로 옆만 눌러 위쪽에서 등 털이 천 위로 나왔음
        if act != .held && act != .fall, let t = s.props.first(where: { pr in
            guard pr.base == "tunnel", pr.heldBy == nil else { return false }
            let l = pr.entity.convert(position: pos, from: nil)
            return abs(l.x) < Specs.tunnelR && abs(l.z) < Specs.tunnelHalfLen + 0.2 * g && l.y > -0.05 && l.y < 0.12
        }) {
            let o = entity.convert(position: .zero, to: t.entity)
            let m = simd_float3x3(columns: (entity.convert(position: SIMD3<Float>(1, 0, 0), to: t.entity) - o,
                                            entity.convert(position: SIMD3<Float>(0, 1, 0), to: t.entity) - o,
                                            entity.convert(position: SIMD3<Float>(0, 0, 1), to: t.entity) - o))
            if abs(m.determinant) > 1e-6 {
                job.tunOn = true; job.tunM = m; job.tunO = o; job.tunMinv = m.inverse
                job.tunCY = 0.002 + (Specs.tunnelR * Specs.tunnelR - Specs.tunnelFloorHalf * Specs.tunnelFloorHalf).squareRoot()
                job.tunR = Specs.tunnelR - 0.008; job.tunHalfLen = Specs.tunnelHalfLen
                if !tunSkinOn { tunSkinOn = true; dbg("터널 안 — 털 누름 켬") }
            }
        } else if tunSkinOn { tunSkinOn = false; dbg("터널 밖 — 털 누름 끔") }
        skin.update(job)
        let old = Growth.old(Float(age), kind)
        skin.setTone(clean: p.clean, thin: old, age: age)
        skin.setEyeAge(old, age: age)
        mouth.position = skin.T[J.head] + SIMD3<Float>(0, 0, 0.04)
        // 목 이름표: 목 앞 아래(턱 밑 목둘레 털 바깥)에 목을 따라 — 몸 크기(g)대로 저절로 작아지고 커짐
        // 털 길이만큼 바깥에 (아기는 털이 짧아 몸에 가깝게) — 목 굵기(S)도 따름
        let nr = skin.R[J.neck]
        let coat = anim.growth.coatBody
        tag.position = skin.T[J.neck] + nr * (skin.S[J.neck] * SIMD3<Float>(0, -0.032, 0.04 + 0.02 * coat))
        tag.orientation = simd_quatf(nr) * simd_quatf(angle: 0.3, axis: SIMD3<Float>(1, 0, 0))
        // 산책 목걸이: 목 관절에서 목 방향으로 8mm(이름표 윗가장자리 높이) — 이름표는 띠 바로 아래에 매달린 듯 겹치지 않음.
        // 털 속에 조금 묻히게 (털 길이의 1/3쯤: 0.01·coat 만큼 둘레가 커짐) — 목을 감싸 보이고 털 위로 훌라후프처럼 뜨지 않음
        collar.isEnabled = s.walkPid == pid
        if collar.isEnabled {
            let ax = Dog.neckAxis(cat), up = SIMD3<Float>(0, ax.z, -ax.y)
            let sn = skin.S[J.neck], k = (collarR0 + 0.010 * coat) / collarR0
            collar.position = skin.T[J.neck] + nr * (sn * (ax * 0.008 + up * (cat ? 0.010 : 0.005)))
            collar.orientation = simd_quatf(nr) * simd_quatf(from: SIMD3<Float>(0, 1, 0), to: ax)
            collar.scale = SIMD3<Float>(sn.x * k, sn.z, sn.x * k)
        }
        let ra = skin.T[J.root], ch = skin.T[J.chest]
        body.position = (ra + ch) * 0.5 + SIMD3<Float>(0, -0.01, 0)
        let ax = ch - ra
        body.orientation = simd_length(ax) > 1e-4 ? simd_quatf(from: SIMD3<Float>(0, 0, 1), to: simd_normalize(ax)) : Q.ry(0)
        // 동작 속 사건 → 소리
        for e in anim.events {
            tallyUp("ev_" + e)
            // 동작에 붙은 소리 (0.10.9): 실제로 귀에 들리는 것만 — 발소리(걸음마다 '틱' 소리)·눕는 '쿵'·귀 펄럭·앞발 톡은
            // 무슨 소리인지 알 수 없는 잡음으로 가장 자주 났음 → 없앰. 핥기·씹기·킁킁은 간격을 둬 덜 잦게
            switch e {
            // 0.14.15: 입에 문 삑삑이만 삑 — 전엔 target 이 삑삑이면(사람이 손에 든 삑삑이로 당기기에 다가가는 중 등) 물지 않았는데도 났음
            case "squeak": if carry?.base == "squeak" || (act == .tug && phase >= 1 && target?.base == "squeak") || (act == .toy && phase == 3 && target?.base == "squeak") { fx("squeak", gain: -8) }
            case "whimper": if !cat { say("whimper", gain: -16) }
            case "yawn": say("yawn", gain: -18)
            case "sneeze": say("sneeze", gain: -14)
            case "lap", "suck":
                if e == "suck" { suckHeardAt = s.now; if act == .nurse { nurseSucks += 1 } }
                if s.now > fxGap[e, default: 0] { fxGap[e] = s.now + 0.3; fx(e, gain: -20) }      // 빠는·핥아 먹는 소리가 겹쳐 쌓이지 않게
            case "shake", "scratch": fx(e, gain: -24)
            case "lick": if s.now > fxGap["lick", default: 0] { fxGap["lick"] = s.now + 0.5; fx("lick", gain: -22) }
            case "chew", "chomp": if s.now > fxGap["chew", default: 0] { fxGap["chew"] = s.now + 0.35; fx(e, gain: -22) }
            case "sniff": if s.now > fxGap["sniff", default: 0] { fxGap["sniff"] = s.now + 4; fx("sniff", gain: -26) }
            default: break
            }
        }
        // 삑삑이를 물고 있는 동안(들고 다니기·흔들기·당기기·물어 오기) 씹을 때마다 삑 (0.10.2 까지: 주울 때 한 번만 났음)
        // 0.14.15 (형선님 5번): 당기기는 실제로 문 뒤(phase 1)부터만. 전엔 사람이 삑삑이를 들고 있으면 다가가는 중·닿게 내려 주길 기다리며
        // 깡충거리는 중(phase 0)에도 1~3초마다 삑삑 소리와 그에 맞춘 입 벌림이 나, 짖을 때 장난감 무는 소리가 나는 것처럼 들렸음
        let squeaky = carry?.base == "squeak" || (act == .tug && phase >= 1 && target?.base == "squeak")
        if squeaky && s.now > nextSqueak {
            let rough = anim.current == "shake_toy" || act == .tug
            nextSqueak = s.now + Double.random(in: rough ? 0.5...1.4 : 1.0...3.0, using: &Rng.g)
            squeakBurst(Int.random(in: 1...(rough ? 3 : 2), using: &Rng.g))
        }
        // 헐떡이는 입 모양엔 헐떡임 소리 (0.10.9: 입만 벌리고 소리가 없었음)
        if anim.overlayName == "pant" && s.now > fxGap["pant", default: 0] { fxGap["pant"] = s.now + Double.random(in: 1.3...1.8, using: &Rng.g); fx("pant", gain: -24) }
        while let t = squeakQ.first, s.now >= t { squeakQ.removeFirst(); fx("squeak", gain: -8 - Double.random(in: 0...5, using: &Rng.g)) }
        // 물고 있는 것: 입에 물린 채 고개를 따라 기울고 돎 (길쭉한 것은 가로로 묾, 인형은 옆으로 늘어뜨림)
        // 0.14.36 (형선님 12/21 7번 '물 때 물건 크기만큼 입이 벌어지게, 물건이 입을 대신하거나 입에 붙어 있지 않게'): 무는 물건 두께만큼 턱을 벌림 —
        // 이 사이 거리(아래턱 무는 자리까지 길이 × 벌린 각)가 두께의 90% 가 되게, 하품만큼(0.85 rad)까지. 전엔 무엇을 물든 늘 0.24 rad(14°)라 공(지름 5.4cm)이
        // 입보다 커서 공이 입 자리를 덮었음. 물러 가는 동안(물기 동작)은 그보다 조금 더 벌림
        // 0.14.37 (형선님 12/22 5번 '물었을 때 위턱이 물건 위로 오게 · 원반은 가로로'): 입을 갈라 만든 몸 파일(위 조각 = 머리, 아래 조각 = 턱)의
        // 입 길이(mouthLenW)·입술 선(lipYW)으로 — 물건이 위·아래 턱 사이에 끼도록 벌릴 각을 정하고, 실제로 벌어진 턱 사이 가운데 선을 따라 둠.
        // 공처럼 둥근 것: 두 턱에 15% 눌려 닿는 자리(입 안 70% 깊이를 목표로, 입보다 크면 앞으로) · 길쭉한 것: 가로로 · 원반: 가장자리를
        // 입 안 55% 깊이로 물고 원반 면은 두 턱 사이 가운데 면을 따라 가로로. 전엔 무엇이든 아래턱 한 점 앞 + 두께의 1/4 앞에 두어
        // 공이 코 앞에 걸렸고, 원반은 세로로 세워 아래로 늘어뜨렸음
        let Lm = mouthLenW
        // 0.14.51 문 자리·벌림은 모든 물건이 같은 셈 (FamCore/Hold.swift). 전엔 인형만 입보다 3cm 아래·몸통 폭만큼 앞에 두었고, 엎드리면
        // 바닥에 안 닿게 통째로 들어 올려 입 앞에 떠 있었음 (형선님 12/25 409 타샤)
        holdCheck()
        let corner = cornerW, cheek = cheekW, headNow = headRotWorld
        func jawFor(_ p: Prop) -> Float {
            let it = p.hold
            return Hold.jaw(it, carry === p ? holdS : it.s0, len: Lm, corner: corner, cheek: cheek, w: carry === p ? Hold.endWeight(it, head: headNow) : 0)
        }
        if let c = carry { anim.jawOpen = max(0, jawFor(c) - 0.24) }
        else if let t = pickTarget, pickStarted { anim.jawOpen = max(0, jawFor(t) + 0.1 - 0.38) }
        else if act == .tug && phase >= 1, let t = target { anim.jawOpen = max(0, jawFor(t) - 0.22) }
        else { anim.jawOpen = 0 }
        if let c = carry {
            let hq = headRotWorld
            let fwdH = hq.act(SIMD3<Float>(0, 0, 1)), upH = hq.act(SIMD3<Float>(0, 1, 0))
            let jq = entity.orientation(relativeTo: entity.parent) * simd_quatf(skin.R[J.jaw])
            let jawDir = jq.act(SIMD3<Float>(0, 0, 1))
            let th = max(0.05, acos(min(1, max(-1, simd_dot(fwdH, jawDir)))))       // 지금 실제로 벌어진 각
            let bis = simd_normalize(fwdH + jawDir)
            let apex = entity.convert(position: skin.T[J.jaw], to: entity.parent) + upH * lipYW
            let it = c.hold
            let m = Hold.Mouth(apex: apex, bis: bis, head: hq, th: th, len: Lm, corner: corner, cheek: cheek)
            if holdFlip == nil {
                // 두 방향(좌우 뒤집힘) 중 물 때 놓여 있던 쪽에 가까운 것으로 — 물면서 돌지 않게
                let now0 = c.entity.orientation(relativeTo: entity.parent)
                let a = Hold.place(it, it.s0, m, flip: false, floor: pos.y).rot, b = Hold.place(it, it.s0, m, flip: true, floor: pos.y).rot
                holdFlip = it.long && abs(simd_dot(now0, b)) > abs(simd_dot(now0, a))
                holdS = it.s0
            }
            let pl = Hold.place(it, holdS, m, flip: holdFlip ?? false, floor: pos.y)
            holdS += max(-0.35 * dt, min(0.35 * dt, pl.want - holdS))          // 문 자리 옮기기 (바닥·옆으로 눕기): 초당 35cm
            var at = pl.at
            if carryBlend < 1 { carryBlend = min(1, carryBlend + dt / 0.15); at = carryFrom + (at - carryFrom) * carryBlend }   // 입으로 들어오는 0.15초
            c.entity.setPosition(at, relativeTo: entity.parent)
            c.entity.setOrientation(pl.rot, relativeTo: entity.parent)
            var gap: Float = 9
            for k: Float in [0.5, 0.7, 0.85, 1] {
                let q: SIMD3<Float> = apex + bis * (Lm * k)
                gap = min(gap, c.shapeDist(q, frame: entity.parent))
            }
            holdGap = gap
        }
        _ = now
    }

    private var bodyTilt: Float = 0

    private func lookTarget() -> SIMD3<Float>? {
        if act == .hunt { return huntTip }                      // 고양이: 낚싯대 깃털을 눈으로 쫓음
        if act == .scratch, let t = target, t.base == "toybox", phase >= 9 { return boxLookUser ? s.userPos : SIMD3<Float>(t.pos.x, t.pos.y + 0.05, t.pos.z) }   // 꺼내 달라 조름 (0.13.96)
        if act == .tug, let b = tugBite { return b }             // 물고 당기기: 무는 끝을 봄 (0.12.7)
        if (act == .eat || act == .drink), let b = target, phase >= 1 { return SIMD3<Float>(b.pos.x, b.pos.y + b.contentY - 0.004, b.pos.z) }
        // 0.13.39: 이름을 들으면 2.8초는 어디서 무얼 하든(멀리서도·높은 곳에서도·장난감을 쫓다가도) 고개를 돌려 나를 봄.
        // 전엔 3.2m 안에서 쉬거나 부르는 중일 때만 쳐다봐, 귀만 살짝 세워 들었는지 알 수 없었음
        if !baby && s.now - nameHeardAt < 2.8 && act != .eat && act != .drink && act != .sleep && act != .potty { return s.userPos }
        if let t = exploreLook() { return t }
        if let e = toyEye, e.until > s.now, act != .sleep, let t = s.props.first(where: { $0.uid == e.uid }), t.heldBy != nil || t.landPending { return t.pos }
        if act == .social, let m = mate { return social == .ignore && !leadSocial ? nil : m.headWorld }
        if let t = s.props.first(where: { $0.heldBy != nil && ($0.base == "treat" || $0.base == "dental" || $0.kind == .toy || $0.base == "bottle") }),
           simd_distance(t.pos, pos) < 1.6, !baby { return t.pos }
        if touching, let h = s.room.hands.first(where: { $0.seen }) { return h.palm }
        if act == .fetch || act == .toy, let t = target, carry == nil { return t.pos }
        if act == .hand, let h = s.room.hands.first(where: { $0.seen }) { return h.palm }
        if baby { return nil }
        let d = simd_distance(pos, s.userPos)
        if d < 3.2 && (act == .idle || act == .ask || act == .greet || act == .come || act == .trick || act == .petted || act == .held || act == .watch) { return s.userPos }
        return nil
    }

    /// 손·물건에 대한 반응 (하던 일을 끊고 들어옴)
    private func react(_ dt: Float) {
        guard act != .held, act != .fall, act != .potty else { return }
        // 젖병: 젖꼭지가 입 가까이. 자고 있어도 배고프면 깨어 먹음
        // (0.4.0: 갓난 강아지는 늘 자는 상태라 자는 중엔 젖병을 대도 안 먹었음)
        // 0.14.22: 다른 팸 이름이 붙은 젖병을 입에 대면 아무 반응이 없었음 — 배고픈 젖먹이면 누구 젖병인지 알려 줌
        if act != .nurse, age < Double(Catalog.weanAge), pet.food < 0.95,
           let o = s.props.first(where: { $0.base == "bottle" && $0.heldBy != nil && $0.owner != nil && $0.owner != s.petKey(pid) }),
           !s.props.contains(where: { $0.base == "bottle" && $0.heldBy != nil && $0.owner == s.petKey(pid) }),
           simd_distance(o.pos, mouthWorld) < 0.10 {
            let who = s.fam.pets.first { $0.key == o.owner }?.name ?? "다른 팸"
            tell("\(who) 젖병이에요 · \(pet.name) 젖병으로 주세요", cue: .wrongBottle)
        }
        if act != .nurse, let b = s.props.first(where: { $0.base == "bottle" && $0.heldBy != nil && ($0.owner == nil || $0.owner == s.petKey(pid)) }),
           simd_distance(b.pos, mouthWorld) < 0.10 {
            // 젖떼기: 5주가 지나면 젖병을 거절 (0.9: 7주차에도 젖병을 먹어 게이지가 찼음 — 젖병은 4주까지)
            if age >= Double(Catalog.weanAge) {
                if s.now > tellAt { anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "look_r") }
                tell("이제 젖병은 안 먹어요 · 밥그릇에 사료를 주세요", cue: .weaned)
            }
            else if pet.food >= 0.95 { tell("배불러해요", cue: .fullAgain) }
            else if pet.bottle > 0.01 || mine.count(Catalog.formula(kind)) > 0 {
                if act == .sleep { pet.asleep = false }
                begin(.nurse)
                return
            } else { tell("분유가 없어요", cue: .noFormula) }
        }
        // 쓰다듬기
        if touching && touchT > 0.25 {
            if act == .sleep {
                // 자는 중: 살살 만지면 계속 자고, 오래 만지면 깸 (갓난 강아지는 꼬물거림)
                if baby { if anim.current != "nb_squirm" && phase >= 2 { anim.hold("nb_squirm") } }
                else if touchT > 3.5 { pet.asleep = false; begin(.petted); anim.play("wake", then: "down") }
                return
            }
            if act != .petted && act != .nurse && act != .trick {
                begin(.petted)
                // 손이 닿자마자 소리로 반김
                if baby { say("mewl", gain: -18) }
                else if pet.bond < 0.1 && Float.random(in: 0...1, using: &Rng.g) < 0.5 { anim.overlay("ear_back") }
                else if Bool.random(using: &Rng.g) { fx("sigh", gain: -20) } else { say("whimper", gain: -22) }
            }
        }
        if act == .sleep { return }
        if s.now > smellAt { smellAt = s.now + Double.random(in: 1.5...3, using: &Rng.g); smellTreats() }
        // 손에 든 간식: 장난감을 갖고 놀거나 물어 오던 중이어도 간식이 먼저 (물고 있던 것은 내려놓음) — 0.12.8 까지는 물어 오기(fetch)
        // 중이면 간식을 아예 보지 않아, 장난감 놀이가 맴돌던 강아지는 간식을 들어도 반응하지 않았음(기어 영상)
        if !baby && act != .trick && act != .eat && act != .nurse && act != .petted && act != .tug,
           let t = s.props.first(where: { $0.heldBy != nil && ($0.base == "treat" || $0.base == "dental") && Catalog.forKind($0.item, kind) }),
           simd_distance(SIMD2<Float>(t.pos.x, t.pos.z), xz) < 1.8, t.pos.y - pos.y < 2.2, s.claim(t, pid) {
            // 0.12.3: 바닥과의 거리(3D)가 아니라 수평 거리로 — 간식을 얼굴 높이로 들면(짖어 가르치기) 3D 거리가 1.8m 를 넘어 아예 쳐다보지 않았음
            if carry != nil { putDown() }
            if anim.current == "bow_wiggle" { anim.stop() }
            target = t
            begin(.trick)
            return
        }
        if !baby && act != .trick && act != .eat && act != .nurse && act != .petted && act != .tug && act != .fetch {
            if cat {
                catToyReact(dt)                       // 고양이: 당기기·조르기 대신 손에 든 낚싯대·장난감을 노림 (Dog+Cat)
            } else if let t = s.props.first(where: { $0.heldBy != nil && ["rope", "blanky", "squeak", "chewbone"].contains($0.base) }),
                      simd_distance(t.pos, pos) < 1.2, pet.energy > 0.2, t.pos.y - pos.y < 0.5, stage.rawValue >= Stage.social.rawValue, s.claim(t, pid) {
                // 손에 든 인형·장난감을 입 가까이 → 물고 당기기 (0.5.x 는 줄만 했음)
                target = t
                begin(.tug)
            } else if let t = s.props.first(where: { $0.heldBy != nil && $0.kind == .toy }), let e = toyEye, e.uid == t.uid, e.eager, simd_distance(t.pos, pos) < 3,
                      act == .idle || act == .wander || act == .watch || act == .come, stage.rawValue >= Stage.social.rawValue {
                // 0.13.67: 들었을 때 눈여겨본, 조르고 싶은 팸만 (전엔 2.2m 안 한 팸이 무조건)
                // 손에 든 공 등: 던져 주길 기다리며 엎드려 엉덩이 들기·짖기
                heldToyT += dt
                if heldToyT > 0.6 { heldToyT = 0; target = t; begin(.ask, for: 8); phase = 10 }
            } else { heldToyT = 0 }
        }
        // 머리 위에 손을 들고 가만히: 올려다보며 앉음 (유대가 깊은 큰 강아지는 두 발 들고 조름)
        if !baby && (act == .idle || act == .wander || act == .ask) && !touching {
            var above = false
            let hc = headWorld
            for h in s.room.hands where h.seen && simd_length(h.vel) < 0.2 {
                let dy = h.palm.y - hc.y
                if dy > 0.08 && dy < 0.5 && simd_distance(SIMD2<Float>(h.palm.x, h.palm.z), SIMD2<Float>(hc.x, hc.z)) < 0.3 { above = true }
            }
            aboveT = above ? aboveT + dt : 0
            if aboveT > 0.8 {
                aboveT = -6
                begin(.ask, for: 5)
                if !cat && stage.rawValue >= Stage.juvenile.rawValue && pet.bond > 0.5 && stage != .senior { anim.setPosture("sit"); anim.hold("beg_paws") }
                else { anim.setPosture("sit"); anim.overlay("tilt_lr") }
                if Float.random(in: 0...1, using: &Rng.g) < 0.5 { say(age < 56 ? "yip" : "woof", gain: -16, head: "bark") }
            }
        }
        // 내민 손: 낮게 가만히 내민 빈 손에 다가와 냄새 맡고 핥음
        if !baby && (act == .idle || act == .wander || act == .watch) && s.now > patHold {
            var offered = false
            for h in s.room.hands where h.seen {
                let low = h.palm.y - pos.y < 0.45 * max(0.6, g) + 0.2
                // 0.13.72: 방금 맡고 핥은 그 손이 그 자리에 그대로 있으면(무릎·바닥에 얹어 둔 손) 한동안 다시 '내민 손'으로 보지 않음 —
                // 전엔 쉬는 손에 1초마다 다시 다가가 '손 → 쉬기 → 손'을 되풀이하며 제자리에서 좌우로 조금씩 돌고 걸었음
                if s.now < handCoolUntil && simd_distance(h.palm, handLastPalm) < 0.2 { continue }
                if low && simd_length(h.vel) < 0.15 && simd_distance(h.palm, pos) < 1.3 && !h.fist { offered = true }
            }
            offerT = offered ? offerT + dt : 0
            if offerT > 1.0 { offerT = 0; begin(.hand) }
        }
    }

    private var tellAt: Double = 0
    /// 짧은 알림 (같은 말이 계속 뜨지 않게 6초에 한 번)
    /// 팸이 띄우는 알림 — 0.14.30: 알림마다 그에 맞는 소리를 꼭 함께 냄 (FamCore Cue 표, 자동 검사 CueTests)
    private func tell(_ t: String, cue c: Cue) {
        guard s.now > tellAt else { return }
        tellAt = s.now + 6
        s.toast(t)
        cue(c)
    }

    /// 사건 소리 (FamCore CueSound — 종류·젖먹이에 맞춤). 시뮬레이션은 사건 수와 소리가 실제로 났는지를 셈 (testCuesAllBreeds)
    func cue(_ c: Cue) {
        let k = CueSound.of(c, cat: cat, baby: age < Catalog.weanAge)
        tallyUp("cue_" + c.rawValue)
        if SoundBank.shared.play(k.name, on: mouth, gain: k.gain, speed: Double.random(in: 0.97...1.03, using: &Rng.g) * breed.voice) != nil { tallyUp("cue_sound") }
    }

    // MARK: 문 건넘·갇힘 (0.13.88)
    /// 마지막으로 건넌 실제 문 (가운데·두께 줄 법선·건너기 전 쪽 ±1)
    private var doorCross: (c: SIMD2<Float>, n: SIMD2<Float>, from: Float, at: Double)?
    private var trapCheckAt: Double = 0, trapSince: Double = 0
    /// 갇혔을 때 들어온 문으로 되나감: 문 이쪽 앞 → 문 저쪽 (길찾기 없이 곧게)
    private var escapeDoor: (a: SIMD2<Float>, b: SIMD2<Float>)?
    private var escapePhase = 0
    /// 탐험 중 닫힌 실제 문 너머 방에 들어가 나오지 못하던 것 (사용자 0.13.87): 어떻게 지나갔는지는 아직 모름 → 지날 때 그 순간의 문 판정을
    /// 기록에 남기고(원인 찾기), 내게 오는 길이 8초 넘게 없으면(온 길 되짚기로도) 들어온 그 문으로 되나감 — 잘못 들어간 곳에 계속 갇히지 않게
    private func watchDoors(_ prev: SIMD2<Float>) {
        guard act != .held, act != .fall, let w = s.walkWorld else { return }
        for d in w.doorLines {
            let s0 = simd_dot(prev - d.c, d.nrm), s1 = simd_dot(xz - d.c, d.nrm)
            guard (s0 < 0) != (s1 < 0), abs(simd_dot(xz - d.c, d.dir)) < d.len / 2 + 0.15, abs(s0) < 0.8 else { continue }
            doorCross = (d.c, d.nrm, s0 < 0 ? -1 : 1, s.now)
            if !d.open { dbg("닫힌 문을 지나감: \(d.why) · \(act) \(phase)\(retracing ? " · 온 길 되짚기" : "")\(path.isEmpty ? " · 길 없음" : "")") }
        }
    }
    /// 내게 오는 길이 없는 채 8초 → 들어온 문으로 (2초마다 봄)
    private func checkTrapped() -> Bool {
        let now = s.now
        guard now > trapCheckAt else { return false }
        trapCheckAt = now + 2
        guard escapeDoor == nil, act != .held, act != .fall, act != .perch, onPerch == nil, hopMove == nil,
              let dc = doorCross, now - dc.at < 1800 else { trapSince = 0; return false }
        let nav = s.room.nav
        let u = SIMD2<Float>(s.userPos.x, s.userPos.z)
        guard nav.ready, !nav.open else { trapSince = 0; return false }
        if nav.path(from: xz, to: u) != nil || canRetrace(to: u) { trapSince = 0; return false }
        if trapSince == 0 { trapSince = now; return false }
        guard now - trapSince > 8 else { return false }
        let side = simd_dot(xz - dc.c, dc.n) < 0 ? Float(-1) : 1
        guard side != dc.from, simd_distance(xz, dc.c) < 6 else { return false }      // 문 너머(들어온 쪽 반대)에 있을 때만
        // 0.13.89: 닫힌 문을 뚫고 나가지 않음 — 들어온 문 앞으로 가서 앉아 문을 보며 울어 열어 달라고 함 (문이 열려 길이 생기면 나옴)
        escapeDoor = (dc.c + dc.n * (side * 0.45), dc.c + dc.n * (dc.from * 0.7))
        escapePhase = 0
        trapSince = 0
        dbg("갇힘: 내게 오는 길 없음 → 들어온 문 앞에서 기다림")
        stopMoving(); anim.stop()
        begin(.idle, for: 30)
        return true
    }
    private func escapeStep(_ dt: Float) {
        guard let e = escapeDoor else { return }
        if act == .held || act == .fall { escapeDoor = nil; return }
        if escapePhase == 0 {
            let r = travel(dt, to: e.a, reach: 0.12, fast: 0)
            if r == -1 || actT > 20 { escapePhase = 1 }               // 문 앞까지 못 가도 그 자리에서 곧게
            if r == 1 { escapePhase = 1 }
            return
        }
        // 문 앞: 문 쪽을 보고 앉아, 몇 초마다 울며 기다림. 길이 생기면(문이 열림) 끝 — 2분 넘게 안 열리면 그 자리에서 쉼
        if anim.moving { anim.setGait(nil) }
        if !face(SIMD3<Float>(e.b.x, pos.y, e.b.y), dt, rate: 4) && actT < 3 { return }
        if anim.posture != "sit" && !anim.busy { anim.setPosture("sit") }
        if s.now > escapeAskAt {
            escapeAskAt = s.now + Double.random(in: 4...7, using: &Rng.g)
            if cat { say("meow", gain: -12) } else { whine() }
            anim.overlay("look_back")
        }
        if s.now > trapCheckAt {
            trapCheckAt = s.now + 1.5
            let u = SIMD2<Float>(s.userPos.x, s.userPos.z)
            if s.room.nav.path(from: xz, to: u) != nil || actT > 120 { escapeDoor = nil; begin(.idle, for: 1) }
        }
    }
    private var escapeAskAt: Double = 0

    // MARK: 행동 한 걸음
    private func step(_ dt: Float) {
        if escapeDoor != nil { escapeStep(dt); return }
        tunnelRescue()
        if checkTrapped() { return }
        if pickTarget != nil && !pickStarted { pickApproach(dt); if pickTarget != nil { return } }
        let now = s.now
        switch act {
        case .idle:
            if holdStopAt > 0 && now > holdStopAt { holdStopAt = 0; anim.stop() }
            if (!script.isEmpty || scriptFace != nil) && now < until && scriptTick(dt) { return }
            if script.isEmpty && scriptFace == nil && stepOffToilet() { return }
            if until > 0 && now < until {
                if until - now > 1.5 && now > idleFidgetAt && !anim.busy { idleFidgetAt = now + Double.random(in: stage == .senior ? 4...8 : 2...4.5, using: &Rng.g); fidget() }
                return
            }
            if anim.busy { return }
            thinking = true
            think()
            thinking = false
        case .wander:
            if sniffy && routine == nil && s.now > sniffEnd { sniffy = false }      // 냄새 걸음은 잠깐 (0.13.98)
            if let lg = lieGoal {
                // 0.14.34 누울 자리로 걸어감 — 보통 걸음(동작이 끝난 뒤에야 몸이 움직임). 닿거나 8초가 지나면 그 자리에서 쉼
                let r = travel(dt, to: lg, reach: 0.04, fast: asideFast ? 1 : 0)
                if r != 0 || actT > 8 { lieGoal = nil; stopMoving(); begin(.idle, for: Double.random(in: 2...4, using: &Rng.g)) }
                return
            }
            if let eg = escapeGoal {
                // 갇힘에서 빠져나옴 (0.13.93): 트인 쪽으로 곧게 걸어 나옴
                let r = shuffle(dt, to: eg)
                if r != 0 || actT > 6 { escapeGoal = nil; stopMoving(); begin(.idle, for: Double.random(in: 1...2.5, using: &Rng.g)) }
                return
            }
            var r = travel(dt, to: spot, reach: 0.1, fast: exFast(spot))
            // 0.14.85: 그냥 돌아다니다 길이 막힌 것이면 서서 쉬지 않고 가던 걸음 그대로 다른 자리로
            if r == -1, Dog.aheadOn, !baby, strolling, let q = otherWander() {
                reGoalN += 1; walkStat.regoal += 1
                spot = q; stuckN = 0; failN[.wander] = nil
                r = travel(dt, to: spot, reach: 0.1, fast: exFast(spot))
            }
            if r != 0 && (mischiefPad || mischiefBed) {
                // 도착: 앞발로 파헤치고 물어 흔듦 → 패드면 못 쓰게 됨 (알림)
                let pad = mischiefPad
                mischiefPad = false; mischiefBed = false
                // 0.13.55: 실제로 그 패드·잠자리 위에 닿았을 때만 (전엔 길이 막혀 엉뚱한 곳(자기 쿠션 등)에서 멈춰도 '패드를 물어뜯었어요'가 떴음)
                let kinds: [String] = pad ? ["pad"] : ["bed", "blanket", "cushion"]
                guard r == 1, !s.hiddenForWalk, s.props.contains(where: { kinds.contains($0.base) && $0.entity.isEnabled && simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), xz) < 0.35 }) else { begin(.idle, for: 1); return }
                begin(.idle, for: 4)
                anim.play("dig", then: standName)
                fx("rustle", gain: -12)
                // 0.13.97: 한 일은 물건 모양으로 보이게(뜯긴 패드 조각·밀리고 돌아간 잠자리), 글은 해 줄 일만 짧게
                if pad {
                    s.tearPad(pid)
                    PetNote.set(pid, "fun", canWalkOut ? "산책이 부족해요" : "놀이가 부족해요")
                } else {
                    if let b = s.props.filter({ kinds.contains($0.base) && $0.entity.isEnabled }).min(by: { simd_distance($0.pos, pos) < simd_distance($1.pos, pos) }) {
                        let from = pos
                        s.later(0.9) { [weak self] in self?.s.messBed(b, from: from) }
                    }
                    PetNote.set(pid, "fun", canWalkOut ? "산책이 부족해요" : "놀이가 부족해요")
                }
                return
            }
            if r != 0, let rt = routine {
                routine = nil
                if r == 1 { arrive(rt); return }
                // 톡톡 부른 자리: 내 몸 곁이라 끝까지 못 가도 가까이(60cm) 왔으면 그 자리에서 앉음 (0.13.99)
                if rt == "pat" && simd_distance(xz, spot) < 0.6 { arrive(rt); return }
            }
            if r != 0 {
                begin(.idle, for: s.explorePid == pid ? Double.random(in: 0.6...2.0, using: &Rng.g) : Double.random(in: 1.5...5, using: &Rng.g))
                // 코카: 냄새를 따라온 곳에서 한참 킁킁 (0.13.6)
                if breed.scent > 0 && r == 1 && Float.random(in: 0...1, using: &Rng.g) < 0.55 * min(1, breed.scent) && anim.posture == standName && !anim.busy { if !leavingItem() { anim.play("sniff_ground", then: standName) } } else { fidget() }
            }
        case .sleep: sleepStep(dt)
        case .eat, .drink: mealStep(dt)
        case .potty: pottyStep(dt)
        case .greet: greetStep(dt)
        case .come:
            let u = SIMD2<Float>(s.userPos.x, s.userPos.z)
            // 0.13.99: 사랑이 모자라면 멀찍이(최대 80cm 더) 멈춤
            // 0.14.7: '이리와'에 반쯤만 오기로 했으면 그 거리에서 멈춰 앉아 봄 (comeStop)
            let r = travel(dt, to: u, reach: comeStop ?? (0.55 + 0.25 * g + 0.8 * aloof), fast: aloof > 0.5 ? 0 : 1)
            if r == 1 { begin(.ask, for: 6); anim.setPosture(baby ? "newborn" : "sit") }
            else if r == -1 { begin(.idle, for: 2); whine() }
        case .ask:
            if phase >= 20 {
                // 말로 시킨 재주: 사람을 보며 자세를 잡고, 이어 할 동작(굴러·손)이 있으면 함
                // 앉아·엎드려 등 자세를 잡은 뒤엔 고개로만 사람을 봄 (0.12.0 까지: 사람이 옆에 있으면 몸을 돌리려고 시킨 자세에서 일어섰음)
                // 0.14.23 기어: 앞이 막혀(앉은 내 다리·물건·벽·다른 팸) 못 기면 일어서 트인 쪽으로 돌아 다시 엎드려 김 (crawlTurn)
                if let cf = crawlFace {
                    if anim.posture != standName { if anim.settled && !anim.busy { anim.setPosture(standName) } }
                    else if face(cf, dt, rate: 4) && anim.settled {
                        crawlFace = nil
                        anim.setPosture("down"); pendingTrick = "crawl"
                        until = max(until, now + 3)
                    }
                } else if anim.posture == standName { _ = face(s.userPos, dt, rate: 4) }
                // 0.14.23 시킨 자세 재주가 실제로 됐는지 (기록·시뮬레이션 testTricksAllBreeds)
                if ["sit", "down", "beg", "hind"].contains(commandTrick), anim.posture == commandTrick, anim.settled, trickDone[commandTrick].map({ $0 < commandAt }) ?? true {
                    trickDone[commandTrick] = now
                }
                if let k = pendingTrick, anim.settled, crawlFace == nil {
                    pendingTrick = nil
                    if k == "roll" { anim.play("roll_over", then: "down"); rolledAt = now + 1.6 }
                    if k == "paw" { anim.play(Bool.random(using: &Rng.g) ? "paw_l" : "paw_r", then: "sit"); pawAt = now }
                    if k == "spin" { anim.play(Bool.random(using: &Rng.g) ? "spin_l" : "spin_r", then: "stand"); spunAt = now + 2.6 }
                    if k == "speak" { bark(); barkedAt = now }
                    if k == "crawl" { startCmdCrawl() }
                    if k == "five" { anim.play(Bool.random(using: &Rng.g) ? "five_l" : "five_r", then: "sit"); fiveAt = now }
                    if k != "crawl" { trickDone[k] = now }
                }
                if commandCrawl(dt) { return }
                if now > until { begin(.idle, for: 1) }
                return
            }
            if phase >= 10 {
                // 손에 든 장난감을 보며 던져 달라고 조름
                guard let t = target, t.heldBy != nil else { anim.stop(); begin(.idle, for: 1); return }
                _ = face(t.pos, dt, rate: 4)
                if phase == 10 && anim.settled { phase = 11; anim.setPosture("stand"); anim.hold("bow_wiggle"); bark() }
                if now > nextVoice { nextVoice = now + Double.random(in: 2.5...5, using: &Rng.g); if Bool.random(using: &Rng.g) { bark() } else { say("whine", gain: -16, head: "whine") } }
                if now > until { anim.stop(); begin(.idle, for: 1) }
                return
            }
            _ = face(s.userPos, dt)
            if actT > 1.5 && phase == 0 { phase = 1; if pet.food < 0.3 { whine() } else { anim.overlay(Bool.random(using: &Rng.g) ? "tilt_l" : "tilt_r") } }
            if actT > 3.5 && phase == 1 { phase = 2; if !baby && anim.posture == "sit" { anim.play("paw_at", then: "sit") } }
            if now > until { anim.stop(); begin(.idle, for: 1) }
        case .fetch, .toy:
            // 0.13.86: 가지러 가는 장난감이 장난감 바구니 안에 있으면 — 바구니 벽 앞에 서서 머리를 넣어 그것을 물어 꺼냄(toyboxStep).
            // 0.13.86 첫 판은 바구니를 몸이 못 들어가는 물건으로만 막아, 안의 장난감에 입이 닿지 않아 다가가다 멈춰 낑낑대기만 했음
            if phase == 0, carry == nil, let t = target, let bx = s.props.first(where: { $0.base == "toybox" && $0.heldBy == nil && inBox(t, $0) }) {
                // 0.13.96: 조금 전 꺼내 달라 했다 포기한 바구니면(몇 분) 혼자 놀 장난감으로는 다시 고르지 않음 — 던져 준 것(물어 오기)은 다시 해 봄
                if act == .toy && s.now < boxAskCool { markUnreachable(t, until: boxAskCool); begin(.idle, for: 1); return }
                boxWant = t; boxThen = act
                begin(.scratch); target = bx
                return
            }
            if act == .fetch { fetchStep(dt) } else { toyStep(dt) }
        case .tug: tugStep(dt)
        case .petted: pettedStep(dt)
        case .held:
            if cat { heldCatStep(dt); return }
            if phase == 0 && anim.settled {
                phase = 1
                anim.hold(pet.bond > 0.3 || baby ? "held_calm" : "held_wiggle")
                if baby { say("mewl", gain: -18) }
            }
            pet.love = min(1, pet.love + 0.005 * dt)
            pet.bond = min(1, pet.bond + 0.0015 * dt)
            if actT > 2 && now > nextVoice {
                nextVoice = now + Double.random(in: 3...7, using: &Rng.g)
                if baby { say("mewl", gain: -18) }
                else if pet.bond > 0.4 && Bool.random(using: &Rng.g) { anim.overlay("lick"); fx("lick", gain: -20) }
                else if pet.bond < 0.2 { whine() }
                else { Bool.random(using: &Rng.g) ? fx("sigh", gain: -20) : say("whimper", gain: -22) }
            }
        case .fall:
            // 내려놓은 자리 아래 처음 닿는 면(소파·탁자·바닥)에 내려앉음 — 0.5.x 까지는 늘 바닥까지 떨어져 소파 속으로 사라졌음
            let fy = s.room.floorY ?? pos.y
            let first = phase == 0
            if first { fallTo = nil }
            if fallTo == nil && (first || Int(actT * 10) % 3 == 0) {
                phase = 1
                landY = s.surfaceBelow(pos, from: pos.y + 0.06) ?? fy
                landBody = false
                // 앉아 있는 내 허벅지 위면 그 높이에 내려앉음 (허벅지 둘레 밖이면 아래 면까지) — 무릎에 올라오는 고양이와 같은 높이(bodyTop)
                // 0.13.46: 견주는 높이는 '뿌리(발끝)'가 아니라 '받친 손(배 밑)' — 안고 있을 땐 다리가 손 아래로 10cm 남짓 늘어져, 손을 허벅지에 대고 놓아도
                // 뿌리는 허벅지보다 낮아 몸 위로 안 봤음(바짝 붙여 손을 높이 들고 놓아야만 됐음). 손 높이 + 8cm 까지면 허벅지 위
                if let bt = s.bodyTop(xz), bt > landY + 0.03, bt < pos.y + 0.105 * g * anim.growth.legY + 0.08 { landY = bt; landBody = true }
                // 0.14.9: 해먹 틀 안에 내려놓으면 천 위로 (전엔 틀 기둥 꼭대기·충돌 상자 윗면 등 그 자리의 아무 면에 내려앉았음)
                if !landBody, let hm = hammockBelow() { landY = hm.hammockSurface(xz) }
                // 0.14.95: 바닥에 내려앉는데 몸이 곁 물건에 걸치면 내려가며 곁 빈자리로
                // (소파·침대·계단 칸·방석처럼 무엇 위에 놓는 것은 그 뜻 그대로 둠)
                if first { seekClear(fy) }
            }
            if let q = fallTo {
                // 튀지 않게: 놓은 높이에서 빈자리까지 한 번에 부드러운 곡선으로 (처음·끝이 느림). 거의 바닥에서 놓아도 발이 끌리지 않게 살짝 들어 옮김
                let u = min(1, max(0, actT - fallT0) / fallDur), e = u * u * (3 - 2 * u)
                let lift = min(0.04, simd_distance(q, SIMD2<Float>(fallFrom.x, fallFrom.z)) * 0.15) * 4 * u * (1 - u)
                pos.x = fallFrom.x + (q.x - fallFrom.x) * e
                pos.z = fallFrom.z + (q.y - fallFrom.z) * e
                pos.y = fallFrom.y + (landY - fallFrom.y) * u * u + lift
                vy = -2 * max(0, fallFrom.y - landY) / fallDur
                if u < 1 { break }
                fallTo = nil; pos.y = landY
            } else {
                vy -= 9.8 * dt
                pos.y += vy * dt
            }
            if (pos.y <= landY || landY > pos.y) && landBody {
                pos.y = landY
                fx("thump", gain: -30)
                if s.placeOnBody(pos, measured: false) { placedOnBody() }
                else { landBody = false; landY = s.surfaceBelow(pos, from: pos.y + 0.06) ?? fy; pos.y += 0.001 }      // 몸 자리로 못 쓰면 아래 면까지 계속
                return
            }
            if pos.y <= landY {
                // 0.13.94: 캣휠 안에 내려놓으면 — 고양이는 그 자리에서 달릴 쪽으로 몸을 돌려 타고, 강아지는 옆으로 내려섬
                // (전엔 바퀴 바닥을 소파 같은 '높은 면'으로 보고 그 위에서 놓인 방향 그대로 앉았다 섰다만 되풀이했음)
                if let w = s.props.first(where: { $0.base == "catwheel" && $0.heldBy == nil && $0.entity.isEnabled
                        && abs(($0.pos.y + Specs.wheelTrackY) - landY) < 0.04 && $0.top(at: pos).map { abs($0 - Specs.wheelTrackY) < 0.01 } == true }) {
                    pos.y = landY
                    fx("thump", gain: -28)
                    onPerch = nil
                    target = w
                    begin(.scratch)
                    wheelPlaced = true
                    // 0.14.20: 다른 팸이 이 바퀴를 쓰고 있으면(타는 중·오르는 중) 고양이도 타지 않고 옆으로 내려섬 — 전엔 바퀴에서 달리는 벵갈 위에
                    // 페르시안을 내려놓으면 같이 타기 시작해 두 몸이 10cm 겹친 채 26초 (시뮬레이션 catwheel)
                    let busy = others.contains { $0.usingProp === w }
                    phase = cat && fitsIn("catwheel") && !busy ? 4 : 6; actT = 0
                    return
                }
                let hard = vy < -1.6
                if let hm = hammockBelow(), landOnHammock(hm, hard: hard) { return }
                let onStair = s.propPerches.contains { abs($0.center.y - landY) < 0.05 && simd_distance(SIMD2<Float>($0.center.x, $0.center.z), xz) < 0.3 }
                if landY > fy + 0.12, !onStair, let q = wholeOn(SIMD3<Float>(pos.x, landY, pos.z), toward: nil) {
                    // 0.13.31: 몸이 면 가장자리에 반쯤 걸치면 면 안쪽으로 (몸 네 귀가 다 면 위에 오게). 안쪽으로 못 들이면(면이 몸보다 좁음) 바깥으로 비켜 바닥까지
                    if q.y < 0 {
                        pos.x = q.x; pos.z = q.z; phase = 0; return
                    }
                    pos = q
                } else { pos.y = landY }
                fx("thump", gain: hard ? -16 : -26)
                if landY > fy + 0.12 { landUp(landY) } else { begin(.idle, for: 1.5) }
                if hard { anim.play(g < 0.7 ? "plop" : "startle"); say(baby ? "mewl" : "yip", gain: -10); pet.love = max(0, pet.love - 0.05) }
            }
        case .hand: handStep(dt)
        case .social: socialStep(dt)
        case .hunt: huntStep(dt)
        case .prey: preyStep(dt)
        case .gate: gateStep(dt)
        case .scratch: scratchStep(dt)
        case .trick: trickStep(dt)
        case .nurse: nurseStep(dt)
        case .perch: perchStep(dt)
        case .watch:
            if cat { watchCatStep(dt); return }
            let r = travel(dt, to: spot, reach: 0.25, fast: 0)
            if r == 1 && phase == 0 { phase = 1; anim.play("alert", then: "sit"); until = now + Double.random(in: 8...20, using: &Rng.g) }
            if r == -1 || (phase == 1 && now > until) { begin(.idle, for: 1) }
            if phase == 1 && now > nextVoice { nextVoice = now + Double.random(in: 6...14, using: &Rng.g); if Float.random(in: 0...1, using: &Rng.g) < 0.3 { say("woof", gain: -10, head: "bark") } else { anim.overlay("sniff_air") } }
        case .zoom:
            let r = travel(dt, to: spot, reach: 0.2, fast: 2)
            if r != 0 {
                phase += 1
                if phase > 5 || now > until { begin(.idle, for: 2); if !cat { anim.overlay("pant", hold: true) }; until = now + 4; pet.energy = max(0, pet.energy - 0.05) }
                else if let q = s.room.nav.randomSpot(near: xz, rMin: 0.8, rMax: 2.4) { spot = q }
                else { begin(.idle, for: 1) }
            }
        case .heel:
            // 산책: 사람 왼쪽 옆 조금 앞을 따라가고, 멈추면 냄새를 맡음.
            // 0.13.8: 지쳐도(기운 25% 아래) 멈추지 않고 천천히 걸어서 따라옴. 밖(가상 산책)에서는 신이 나서 더 활발 —
            // 떨어지면 빨리 따라붙고(종종걸음), 냄새를 더 자주 맡고, 꼬리를 더 흔들고, 기분·놀이가 차오름. 줄을 홱 당기면 바로 붙음
            guard (s.walkPid == pid) else { begin(.idle, for: 1); return }
            let outside = s.walkPlace != .real
            let tired = pet.energy < 0.25
            let f = s.userFwd, side = SIMD3<Float>(f.z, 0, -f.x)
            let hp: SIMD3<Float> = s.userPos + f * 0.45 + side * 0.4
            let dh = simd_distance(xz, SIMD2<Float>(hp.x, hp.z))
            let jerked = s.now - s.leashJerkAt < 1.5
            let lvl = tired ? (jerked || s.leashTaut ? 1 : 0) : ((dh > (outside ? 0.9 : 1.6) || jerked || s.leashTaut) ? 1 : 0)
            // 0.13.60: 블랭키씨·그 팸을 가까이(1.6m 안) 만나면 경계 — 멈춰 서서 그쪽을 보고 짖거나 으르렁(팸 쪽엔 더 자주), 잠깐(2~4초) 뒤 다시 따라감.
            // 만날 때마다 늘 그러지 않게 성격(겁·대담)·기분에 따라, 같은 상대에겐 한동안 다시 안 함
            // 0.14.1: 팸(블랭키씨가 데려온 강아지)을 만나면 늘 반응하고 더 세게 — 더 길게(3.5~6초) 멈춰 서서 그 팸을 눈으로 따라가며 더 자주 짖음.
            // 블랭키씨만 만나면 전처럼 성격만큼 이따금. 전엔 팸도 굴림(45~90%)으로 정했고, 굴림이 빗나가도 12~25초 동안 다시 보지 않아 곁을 스쳐
            // 지나가는 팸에게 아무 반응이 없기 일쑤였음. 가장 가까운 몸이 블랭키씨면 바로 곁의 팸을 블랭키씨로 보기도 했음(이제 팸을 먼저 봄)
            if jerked { meetUntil = 0 }
            if outside, now > meetNext, !jerked, let all = s.walkWorld?.blankyBodies {
                let near = all.filter { simd_distance($0.c, xz) < 1.6 }
                let byDist = { (a: (c: SIMD2<Float>, r: Float), b: (c: SIMD2<Float>, r: Float)) -> Bool in simd_distance(a.c, self.xz) < simd_distance(b.c, self.xz) }
                if let w = near.filter({ $0.r < 0.25 }).min(by: byDist) ?? near.min(by: byDist) {
                    let isPet = w.r < 0.25
                    if isPet || (!tired && Float.random(in: 0...1, using: &Rng.g) < 0.45 * (0.6 + 0.6 * Float(nature))) {
                        meetNext = now + (isPet ? Double.random(in: 8...14, using: &Rng.g) : Double.random(in: 12...25, using: &Rng.g))
                        meetPet = isPet
                        meetUntil = now + (isPet ? Double.random(in: 3.5...6, using: &Rng.g) : Double.random(in: 2...4, using: &Rng.g)) * (tired ? 0.6 : 1)
                        meetAt = SIMD3<Float>(w.c.x, pos.y, w.c.y)
                        nextVoice = now
                        stopMoving()
                    } else {
                        meetNext = now + 3          // 빗나가면 잠깐 뒤 다시 봄
                    }
                }
            }
            if now < meetUntil {
                // 팸은 움직이는 대로 눈으로 따라감
                if meetPet, let all = s.walkWorld?.blankyBodies,
                   let w = all.filter({ $0.r < 0.25 }).min(by: { simd_distance($0.c, meetAt2) < simd_distance($1.c, meetAt2) }),
                   simd_distance(w.c, meetAt2) < 0.6 {
                    meetAt = SIMD3<Float>(w.c.x, pos.y, w.c.y)
                }
                _ = face(meetAt, dt, rate: meetPet ? 5 : 4)
                if now > nextVoice {
                    nextVoice = now + (meetPet ? Double.random(in: 0.4...0.9, using: &Rng.g) : Double.random(in: 0.7...1.4, using: &Rng.g))
                    if Float.random(in: 0...1, using: &Rng.g) < (meetPet ? 0.3 : 0.45) { anim.overlay("growl"); say("growl", gain: -14) } else { bark() }
                }
                return
            }
            let r = travel(dt, to: SIMD2<Float>(hp.x, hp.z), reach: 0.3, fast: lvl)
            if r == 1 && !anim.busy && now > nextFidget {
                nextFidget = now + (outside ? Double.random(in: 2.5...6, using: &Rng.g) : Double.random(in: 4...9, using: &Rng.g))
                anim.play(outside && Float.random(in: 0...1, using: &Rng.g) < 0.3 ? "sniff_air" : "sniff_ground", then: "stand")
            }
            if outside {
                pet.love = min(1, pet.love + Float(dt) * 0.0008)
                pet.fun = min(1, pet.fun + Float(dt) * 0.003)
            }
        }
    }

    // MARK: 산책 줄 (0.13.8)
    /// 줄을 맴: 자고 있으면 깨서(하품·기지개) 산책을 시작, 소파 위면 내려와서
    func leashOn() {
        if pet.asleep || act == .sleep {
            pet.asleep = false
            awakeUntil = s.now + 1800
            anim.overlay("yawn")
        }
        if let pc = onPerch { perchGoal = pc; begin(.perch); phase = 5; return }
        if act == .held || act == .fall { return }
        begin(.heel)
    }

    /// 줄 끝: 다 풀린 줄(leashMax)보다 멀어지면 줄에 끌려 따라옴 — 목이 손잡이에서 줄 길이 안으로 오도록 몸을 옮기고,
    /// 다른 일을 하던 중이면(자다가·놀다가도) 산책 따라가기로. 끌려오는 동안은 걷는 모습으로 (미끄러지지 않게 걸음 맞춤)
    private func leashPull(_ dt: Float) {
        guard s.walkPid == pid, let h = s.leashTip, act != .held, act != .fall, onPerch == nil || act == .perch else { return }
        let hx = SIMD2<Float>(h.x, h.z)
        let d = simd_distance(xz, hx)
        let lim = s.leashMax - 0.08
        // 0.13.31: 높은 곳 위에서 줄이 1.2m 넘게 풀리면(내가 멀어지며 줄이 당겨지기 시작) 미리 뛰어내려 걸어옴 — 예전엔 줄이 다 풀린 뒤에야
        // 끌려 내려와 순간이동처럼 보였음
        if act == .perch && phase >= 6 { return }                 // 이미 내려가는 중
        if onPerch != nil && d > 1.2 && d <= lim {
            perchPullT += dt
            if perchPullT > 0.5 { perchPullT = 0; jumpDown(toward: hx) }
            return
        }
        guard d > lim else { perchPullT = 0; pullV = 0; return }
        if onPerch != nil {
            // 0.13.26: 높은 곳(스툴·소파) 위에서 줄이 다 풀린 채 당겨지면 끌려 내려옴 — 예전엔 그 자리 바닥이 걸을 수 없는 곳(가구)이라
            // 끌림이 막혀 아예 안 움직였고, 줄만 한도 너머로 늘어나 보였음
            perchPullT += dt
            if perchPullT > 0.6 { perchPullT = 0; jumpDown(toward: hx) }
            return
        }
        if act != .heel && act != .perch {
            if pet.asleep { pet.asleep = false; awakeUntil = s.now + 1800 }
            begin(.heel)
        }
        let dir = (hx - xz) / max(d, 1e-4)
        let ex = min(d - lim, 1.2 * dt)                          // 한 화면에 끌리는 만큼 (초당 1.2m 까지 — 순간이동처럼 튀지 않게)
        let np = xz + dir * ex
        // 0.13.81: 이미 갈 수 없는 칸(가구 곁·블랭키씨 둘레 등)에 서 있으면 줄이 끄는 쪽(손잡이 = 내가 선 곳)으로 끌려 나옴 — 벽 너머만 아니면.
        // 전엔 끌린 자리도 갈 수 있는 칸이어야만 옮겨, 산책 시작 자리가 막혀 있으면 줄이 한도를 넘게 당겨져도 꼼짝 않았음
        let nav = s.room.nav
        let stuckHere = !nav.open && nav.ready && !nav.walkable(pos.x, pos.z) && !(nav.mask?.crossesWall(xz, np) ?? false)
        if (nav.walkable(np.x, np.y) || stuckHere) && !intoFixed(np, goal: hx) { pos.x = np.x; pos.z = np.y }
        // 0.13.45: 끌리는 빠르기에 맞는 걸음으로 (전엔 늘 '걷기'(초당 37cm)인 채 초당 1.2m 까지 끌려 발은 느린데 몸만 빨리 미끄러졌음)
        pullV += (ex / max(dt, 1e-4) - pullV) * min(1, dt * 5)
        let lv = pullV > anim.gaitSpeed(gaitName(1)) * 1.1 ? 2 : (pullV > anim.gaitSpeed(gaitName(0)) * 1.1 ? 1 : 0)
        anim.setGait(gaitName(lv))
    }

    // MARK: 무엇을 할지
    private func think() {
        if firstThink == 0 { firstThink = s.now }
        if cat { thinkCat(); return }
        var p = pet
        let now = s.now
        let sleepy = (PetState.sleepy(hour: s.hour, stage: stage, energy: p.energy) || (p.ill == "infect" && p.energy < 0.6)) && (s.now > awakeUntil || p.energy < 0.1)      // 이름 불러 깨운 뒤 한동안은 깨어 있음 (0.12.8). 전염병을 앓으면 축 처져 자꾸 잠 (0.13.8)
        if let pc = onPerch {
            // 소파 위에서 다른 일을 하다 돌아옴: 조금 더 쉬다가 내려감
            perchGoal = pc
            begin(.perch)
            phase = 4
            until = now + Double.random(in: 10...40, using: &Rng.g)
            return
        }
        if (s.walkPid == pid) && !baby { begin(.heel); return }
        if baby {
            if p.food < 0.35 && now > nextVoice { nextVoice = now + Double.random(in: 4...9, using: &Rng.g); say("mewl", gain: -12, head: "whine"); anim.play("nb_root", then: "newborn"); begin(.idle, for: 3); return }
            // 0.14.23: 배고파 깬 아기는(잠에서 깨는 셈 food < 0.3) 젖을 먹을 때까지 깨어 꼬물거리며 보챔 — 전엔 깨자마자 다시 '기운 < 0.8 → 잠'으로
            // 들어가 곧바로 또 배고파 깨기를 되풀이 (스타 0.14.20 기록: idle↔sleep 95초). 기운이 바닥(0.15)이면 그대로 잠
            if p.food < 0.3 && p.energy > 0.15 { anim.play(Bool.random(using: &Rng.g) ? "nb_squirm" : "nb_root", then: "newborn"); begin(.idle, for: 4); return }
            if sleepy || p.energy < 0.8 { begin(.sleep); return }
            // 따뜻한 곳(담요·손) 쪽으로 꼬물꼬물
            if let b = s.bed(pid), simd_distance(b.pos, pos) > 0.15 { spot = SIMD2<Float>(b.pos.x, b.pos.z); begin(.wander); return }
            if stage == .transitional && Bool.random(using: &Rng.g) { anim.play("wobble", then: "newborn") }      // 눈 뜨는 시기: 비틀비틀 일어서 보기
            else { anim.play(Bool.random(using: &Rng.g) ? "nb_squirm" : "nb_root", then: "newborn") }
            begin(.idle, for: 4)
            return
        }
        if !greeted, others.contains(where: { $0.doingKey == "greet" && s.now - $0.doingAt < 3 }), s.now - firstThink < 20 {
            begin(.idle, for: Double.random(in: 1.5...4, using: &Rng.g)); return          // 0.13.93: 다른 팸이 막 반기러 갔으면 조금 뒤에 (모두 한꺼번에 달려오지 않게)
        }
        if !greeted {
            greeted = true
            // 0.13.64: 모두 늘 달려오지 않음 — 친한 정도·성격·나이·기운에 따라 (코카는 더 반기고 노견·기운 없는 팸은 덜)
            let wantG = byD(breed.romp, 0.85, 0.65) * (0.5 + 0.5 * Double(p.bond)) * (stage == .senior ? 0.6 : 1) * (p.energy < 0.35 ? 0.5 : 1) * (0.75 + 0.5 * nature) * Double(0.35 + 0.65 * (1 - aloof))
            if simd_distance(pos, s.userPos) < 6 && p.bond > 0.03 && Double.random(in: 0...1, using: &Rng.g) < wantG { didNow("greet"); begin(.greet); return }
        }
        if p.potty < 0.22 || (needPoop && p.potty < 0.6), now > pottyHoldUntil { begin(.potty); return }
        // 배고프거나 목마른데 그릇에 있으면 먹고 나서 잠 (0.9: 밤엔 그릇에 사료가 가득해도 굶은 채 계속 잤음)
        let foodThere = (s.own("bowl_food", pid)?.fill ?? 0) > 0.05, waterThere = (s.own("bowl_water", pid)?.fill ?? 0) > 0.05 && age >= 21
        if sleepy && !(p.food < 0.45 && foodThere) && !(p.water < 0.45 && waterThere) { p.asleep = true; pet = p; freshSleep(); begin(.sleep); return }
        if p.food < 0.5, let b = s.own("bowl_food", pid), mealOK(b) {
            if b.fill > 0.05 { target = b; begin(.eat); return }
            if p.food < 0.3 && now > nextVoice { nextVoice = now + 25; target = b; begin(.eat); return }       // 빈 그릇 앞에서 조름
        }
        // 흐르는 물그릇 (0.13.84): 있으면 거기서 — 흐르는 물을 좋아해 더 일찍(고양이 62%·강아지 55%) 마시러 감 (고양이가 물을 더 마시게 하는 까닭)
        if let b = waterPick(p) { target = b; begin(.drink); return }                 // 0.14.58 입이 닿는 물부터
        // 0.13.85: 목마른데 물그릇이 비었으면 밥그릇처럼 빈 그릇 앞에 가서 코로 밀고 사람을 보며 조름 (전엔 그냥 사람에게 와서 낑낑만)
        if p.water < 0.3, age >= 21, now > nextVoice, let b = s.own("bowl_water", pid), b.fill <= 0.05,
           !s.props.contains(where: { $0.base == "fountain" && $0.fill > 0.05 && mealOK($0) }) { nextVoice = now + 25; target = b; begin(.drink); return }
        // 0.13.50: 사랑이 모자라 오는 문턱을 팸마다 다르게 (0.22~0.38) — 게이지가 같은 빠르기로 줄어 여럿이 같은 때 몰려왔음
        // 0.13.99 사랑이 모자라면 오지 않음 (전엔 사랑이 낮을수록 와서 조름 — 사랑은 산책·탐험·안기·쓰다듬기로만 차고, 낮으면 덜 다가오고 거리를 둠)
        if (p.food < 0.25 || (p.water < 0.25 && age >= 21)) && simd_distance(pos, s.userPos) > 0.9 { begin(.come); return }
        if useHomeThings(p) { return }
        // ── 곁에 있고 싶은 마음 (0.12.3) ──────────────────────────────────────────────
        // 0.12.2 까지: 사람이 옮기면 85% 따라오고, 혼자 할 일 대부분이 '곁에서 1.5~4초 서성이기'였고, 떨어지면 24% 로 바로 돌아와
        // 깨어 있는 시간 대부분(사용자 관찰 90% 넘게)을 사람 곁에서 보냄. 실제 강아지는(사람을 좋아하는 말티즈도) 사람이 있어도
        // 냄새 맡으며 돌아다니고, 혼자 장난감을 갖고 놀고, 창밖을 보고, 떨어진 곳에서 쉬다가 이따금 와서 붙음.
        // → 곁에 오래 있을수록 마음이 줄고(약 1~2분이면 혼자 놀러 감), 떨어져 있을수록 늘며, 사랑(관심)이 고프면 더 붙음
        let me = SIMD2<Float>(s.userPos.x, s.userPos.z)
        if simd_distance(me, userAnchor) > 0.6 { userAnchor = me; userMovedAt = now }
        let dUser = simd_distance(pos, s.userPos)
        let ageNear: [Stage: Float] = [.social: 0.12, .juvenile: 0.05, .adolescent: -0.05, .adult: 0, .mature: 0.05, .senior: 0.1]
        // 코카(0.13.8 자료): 사람을 좋아하고 관심받기를 무척 좋아함 — 곁에 오려는 마음이 더 큼
        // 0.13.55 종마다 뚜렷하게: 말티즈 = 사람 껌딱지(곁에 오려는 마음 가장 큼), 코카 = 사람도 좋지만 돌아다니고 노는 게 먼저
        let nearBase: Float = 0.32 + by(breed.romp, 0.04, 0.16) + (ageNear[stage] ?? 0)
        let nearLove: Float = 0.5 * (p.love - 0.55) + 0.15 * p.bond
        let nearTime: Float = min(0.35, awayT / 150) - min(0.45, nearT / 100)
        let want: Float = max(0.05, min(0.9, nearBase + nearLove + nearTime))
        // 내가 움직이면 따라옴 — 알아채는 때를 팸마다 다르게 (0.3~2.8초 뒤부터 4초 동안) (0.13.50: 다 같이 동시에 왔음)
        let noticeAt = 0.3 + 2.5 * nature
        if now - userMovedAt > noticeAt && now - userMovedAt < noticeAt + 4 && dUser > 1.1 && p.energy > 0.2 && Float.random(in: 0...1, using: &Rng.g) < want * (0.4 + 0.4 * p.bond) { begin(.come); return }
        // 놀이: 말티즈는 깨어 있으면 장난이 많음 — 나이마다 다르게 (어린 강아지·청소년기가 가장, 노견은 덜)
        // 코카스패니얼(0.13.6): 운동량이 많은 사냥개라 다 자라서도 잘 놀고(성견 1.0·중년 0.8), 물어 오기를 무척 좋아함
        // 0.13.55: 코카(3대 활동견)는 말티즈보다 확연히 더 들뜨고 뛰어다님 — 나이 들어도 늦게 차분해짐
        let livelyA: [Stage: Float] = [.social: 1.25, .juvenile: 1.5, .adolescent: 1.55, .adult: 1.35, .mature: 1.05, .senior: 0.55]     // 들뜸 1 (코카)
        let livelyB: [Stage: Float] = [.social: 0.95, .juvenile: 1.05, .adolescent: 0.95, .adult: 0.7, .mature: 0.55, .senior: 0.3]      // 들뜸 0 (말티즈)
        let livelyMap: [Stage: Float] = livelyB.reduce(into: [:]) { m, kv in m[kv.key] = by(breed.romp, livelyA[kv.key] ?? kv.value, kv.value) }
        // 코카(0.13.8 자료 — '활동량이 넘쳐 에너지를 못 풀면 사고를 쳐 악마견'): 오후가 되도록 오늘 산책이 300m 에 못 미치면
        // 기운이 남아돌아 더 들뜨고(뛰어다니기·짖기), 이따금 사고를 침(패드를 물어뜯음). 산책을 넉넉히(800m 넘게) 한 날은 차분함
        let restless = romps && stage.rawValue >= Stage.juvenile.rawValue && stage != .senior && s.hour >= 10 && p.walkM < 500 && p.energy > 0.4
        let walkedWell = romps && p.walkM >= 800
        if restless && now > mischiefAt && Float.random(in: 0...1, using: &Rng.g) < 0.2 {
            mischiefAt = now + Double.random(in: 240...600, using: &Rng.g)
            if mischief() { return }
        }
        // 앓는 동안은 잘 놀지 않음 (0.13.8)
        let lively: Float = (livelyMap[stage] ?? 0.8) * (pet.ill.isEmpty ? 1 : (pet.ill == "teeth" ? 0.8 : 0.35)) * (restless ? 1.35 : (walkedWell ? 0.8 : 1))
        let playful: Float = min(1, 0.3 + 0.7 * (1 - p.fun)) * lively * (p.energy > 0.25 ? 1 : 0.25)
        if Float.random(in: 0...1, using: &Rng.g) < playful * 0.6 {
            // 0.14.31: 이 종류가 쓰는 장난감만 (강아지가 고양이 전용 캣닢 쿠션을 골라 다가가다 그만두곤 했음 — 기록 장면 8·9)
            let toys = s.props.filter { $0.kind == .toy && $0.heldBy == nil && simd_distance($0.pos, pos) < 5 && $0.pos.y - (s.room.floorY ?? 0) < 0.25 && canReach($0)
                && (Catalog.item($0.item)?.kinds?.contains(kind) ?? true) }
            if let t = pickToy(toys), s.claim(t, pid) {
                target = t
                bringToUser = p.bond > 0.2 && dUser < 5 && Float.random(in: 0...1, using: &Rng.g) < by(breed.retrieve, 0.45 + 0.4 * p.bond, (0.15 + 0.4 * p.bond) * (0.4 + want))     // 물어 와서 놀자고 내려놓음 (코카는 물어 오기 본능)
                ballNudges = 0; begin(.toy)
                return
            }
            if stage.rawValue >= Stage.social.rawValue && stage != .senior && Float.random(in: 0...1, using: &Rng.g) < by(breed.romp, 0.6, 0.3) * lively,
               let q = s.room.nav.randomSpot(near: xz, rMin: by(breed.romp, 1.2, 0.8), rMax: by(breed.romp, 3.5, 2.2)) {
                spot = q; begin(.zoom); until = now + byD(breed.romp, 12, 7)
                if Float.random(in: 0...1, using: &Rng.g) < by(breed.bark, 0.75, 0.45) { bark() }
                return
            }
            if dUser < 3 && p.bond > 0.1 && Float.random(in: 0...1, using: &Rng.g) < want * 0.6 { begin(.come); return }      // 사람에게 와서 놀자고 조름
        }
        // 그 밖: 마음(want)에 따라 고름 — 곁에 머물기 / 오기 · 냄새 맡으며 돌아다니기 · 창밖 구경 · 소파 · 떨어진 곳에서 쉬기
        let near = dUser < 1.4
        let opening = (Array(s.room.windows.values) + Array(s.room.doors.values)).filter { simd_distance($0, pos) < 6 }
        // 0.13.30: 어린 강아지(생후 9주~)부터, 오를 수 있는 높이의 면 중에서 (예전: 6개월부터·가장 가까운 면 하나만 — 그게 높으면 못 오름)
        let fyy = s.room.floorY ?? pos.y
        let perchNear = stage.rawValue >= Stage.juvenile.rawValue
            ? goodPerches.filter { simd_distance($0.center, pos) < 4 && canClimb($0, fyy) }.randomElement(using: &Rng.g) : nil
        // 내가 소파·의자에 앉아 있으면 곁으로 (곁에 있고 싶을수록 자주)
        if seatedInvite(p) { return }
        if joinSeat(0.25 + 0.5 * want) { return }
        if Float.random(in: 0...1, using: &Rng.g) < (stage.rawValue <= Stage.adolescent.rawValue ? 0.4 : 0.32) && pickRoutine(dUser: dUser) { return }
        let tired: Float = p.energy < 0.6 ? 1 : 0.35
        // 0.13.77 가라앉기: 쉬지 않고 짧은 일(곁에 서 있기·잠깐 돌아다니기·몸짓)을 고를수록 엎드려 쉬기를 더 고름.
        // 전엔 이 셋을 고를 확률이 늘 같아, 곁에서 3~7초 서서 몸짓 → 1~3m 돌아다님 → 다시 와서 서서 몸짓…을 몇 분씩 되풀이했음(모든 팸).
        // 실제 개는 한동안 둘레를 살피다 이내 자리를 잡고 엎드림
        let settle = Float(min(6, calmStreak))
        var opts: [(String, Float)] = [
            (near ? "stay" : "come", near ? want : want * 0.8),
            ("roam", by(breed.scent, 1.0, 0.4) * (near ? 1 - want : 0.8) / (1 + 0.25 * settle)),            // 코카: 냄새 따라 돌아다니기를 훨씬 즐김 (0.13.55)
            ("rest", 0.22 * tired * (near ? 1 - want : 1) + 0.12 * settle),
        ]
        if !opening.isEmpty { opts.append(("watch", 0.15 * (0.3 + 0.7 * fresh("watch", 120)))) }
        if perchNear != nil { opts.append(("perch", by(breed.scent, 0.08, 0.16) * (0.3 + 0.7 * fresh("perch", 120)))) }          // 말티즈는 소파에 올라 사람 곁 자리를 좋아함
        opts = opts.map { ($0.0, $0.1 * ($0.0 == "rest" || $0.0 == "stay" ? 1 : crowd($0.0))) }      // 0.13.93 다른 팸이 막 고른 일은 덜
        let total = opts.reduce(Float(0)) { $0 + $1.1 }
        var r = Float.random(in: 0...total, using: &Rng.g)
        var pick = "stay"
        for o in opts { r -= o.1; if r <= 0 { pick = o.0; break } }
        didNow(pick)
        calmStreak = pick == "rest" ? 0 : calmStreak + 1
        let young = stage == .social || stage == .juvenile || stage == .adolescent
        switch pick {
        case "come": begin(.come); return
        case "roam":
            // 곁에 오래 있었으면 사람에게서 먼 쪽으로 (몇 군데 골라 가장 먼 곳)
            var best: SIMD2<Float>?
            let farRoam = Float.random(in: 0...1, using: &Rng.g) < by(breed.scent, 0.4, 0.3)          // 0.13.93: 가끔은 방 저쪽까지
            for _ in 0..<(near ? 4 : 1) {
                guard let q = s.room.nav.randomSpot(near: xz, rMin: farRoam ? 2.0 : (near ? 1.0 : 0.5), rMax: farRoam ? 6.0 : (near ? 3.5 : 2.6)) else { continue }
                if best == nil || simd_distance(q, me) > simd_distance(best!, me) { best = q }
            }
            // 0.13.98: 냄새 맡으며 걷기는 가까운 데서 잠깐만(2~5초) — 방 저쪽까지(2~6m) 고개를 숙인 채 걷는 일은 없음 (실제 개는 냄새 자리마다
            // 멈칫하며 맡고 고개를 들어 걸음). 0.13.93 의 먼 돌아다니기에 35% 냄새 걸음이 겹쳐, 방을 가로질러 20초 넘게 고개를 숙이고 다녔음
            if let q = best { spot = q; begin(.wander); roaming = true; sniffy = !farRoam && Float.random(in: 0...1, using: &Rng.g) < by(breed.scent, 0.35, 0.2); sniffEnd = s.now + Double.random(in: 2...5, using: &Rng.g); return }
        case "watch":
            if let w = opening.randomElement(using: &Rng.g), let q = watchSpot(w) { spot = q; begin(.watch); return }
        case "perch":
            if let pc = perchNear { onPerch = nil; perchGoal = pc; perchAim = nil; begin(.perch); return }
        case "rest":
            // 그 자리에 엎드려 한동안 쉼 (잠은 아님 — 눈 뜨고 둘레를 봄)
            let dur = young ? Double.random(in: 8...20, using: &Rng.g) : Double.random(in: 15...40, using: &Rng.g)
            anim.setPosture(stage == .senior ? "rest" : "down")
            begin(.idle, for: dur)
            idleFidgetAt = now + dur * 0.5
            return
        default: break
        }
        // 곁에 머물기(stay): 이어 고를수록 앉고 → 엎드리고, 더 오래 머물고, 몸짓은 드물게 (0.13.77)
        let base = young ? Double.random(in: 2...5, using: &Rng.g) : (stage == .senior ? Double.random(in: 4...10, using: &Rng.g) : Double.random(in: 3...7, using: &Rng.g))
        begin(.idle, for: base * (1 + 0.5 * Double(settle)))
        if settle >= 4 && anim.posture != "down" && anim.posture != "rest" { anim.setPosture(stage == .senior ? "rest" : "down") }
        else if settle >= 2 && anim.posture == standName { anim.setPosture("sit") }
        else if Float.random(in: 0...1, using: &Rng.g) < 1 / (1 + 0.6 * settle) { fidget() }
    }
    private var calmStreak = 0                   // 쉬지 않고 짧은 일을 고른 횟수 (0.13.77)
    private var perchGoal: Perch?
    private var mischiefAt: Double = 0
    private var padOut = SIMD2<Float>(0, 1)
    private var perchStandAt: Double = 0         // 가구 위에서 선 채로 가만히 있기 시작한 때 (0.13.75)
    private var litterFaceAtV: Double = 0          // 고양이 화장실 앞에서 돌기 시작한 때 (0.13.75)
    private var handCoolUntil: Double = 0, handLastPalm = SIMD3<Float>(0, -9, 0)
    /// 사고 치기 (코카, 산책 부족): 깔린 패드로 가서 물어뜯어 못 쓰게 함 — 없으면 잠자리(방석·담요)를 파헤치고 물고 흔듦
    private func mischief() -> Bool {
        // 0.13.72: 숨겨진(가상 공간 중) 물건엔 사고 치지 않음
        if s.hiddenForWalk { return false }
        // 0.13.91: 이미 물어뜯은 패드는 또 뜯지 않고, 새로 간 패드는 3시간 안엔 뜯지 않음 (0.13.90 까지는 새 패드를 깔고 몇 분 만에도 뜯어,
        // 다녀오면 갓 간 패드가 '다 쓴 패드'로 보였음 — 뜯긴 패드가 3번 다 쓴 것과 같게 보였음)
        let padFresh = Date().timeIntervalSince1970 - s.home.padLaidAt < 3 * 3600
        if s.home.padTears == 0, !padFresh, let pad = s.props.first(where: { $0.base == "pad" && $0.entity.isEnabled && simd_distance($0.pos, pos) < 6 }) {
            spot = SIMD2<Float>(pad.pos.x, pad.pos.z)
            mischiefPad = true
            begin(.wander); sniffy = false
            return true
        }
        if let bed = s.props.first(where: { ["bed", "blanket", "cushion"].contains($0.base) && simd_distance($0.pos, pos) < 6 }) {
            spot = SIMD2<Float>(bed.pos.x, bed.pos.z)
            mischiefPad = false
            begin(.wander); sniffy = false
            mischiefBed = true
            return true
        }
        return false
    }
    /// 이름 + 이/가 (받침 있으면 '깨몽이가')
    private var nameGa: String {
        guard let c = pet.name.unicodeScalars.last, c.value >= 0xAC00, c.value <= 0xD7A3 else { return pet.name + "가" }
        return pet.name + ((c.value - 0xAC00) % 28 == 0 ? "가" : "이가")
    }
    private var mischiefPad = false
    private var mischiefBed = false
    private var bringToUser = false
    private var shakeIt = false
    private var userAnchor = SIMD2<Float>(0, 0)
    private var userMovedAt: Double = -99
    private var nearT: Float = 0, awayT: Float = 0
    private var sleepTries = 0
    /// 0.14.71 길이 없는 곳으로 되풀이해 나서지 않음 (기기 기록 12/27 21:25 — 스타 idle↔sleep 161초): 잠자리에 두 번 못 가면 그 자리에서 자는 규칙이
    /// 있었지만, 못 가서 잠깐 쉰 뒤 다시 자러 갈 때 센 것을 0 으로 되돌려 끝내 세 번째가 오지 않았음. 이제 2분 안의 일은 이어서 셈.
    /// 그릇은 같은 그릇에 잇달아 못 가면 쉬는 시간을 20·40·80·120초로 늘림 (사람이 부어 주거나 내가 1m 넘게 옮겨 가면 처음부터)
    static var noWayRest = true
    private var sleepFailAt: Double = -999
    private func freshSleep() { if !Dog.noWayRest || s.now - sleepFailAt > 120 { sleepTries = 0 } else { ruleN += 1 } }
    private var mealFailN: [String: (n: Int, me: SIMD2<Float>, at: Double)] = [:]
    private func mealRest(_ b: Prop) -> Double {
        guard Dog.noWayRest else { return 20 }
        var f = mealFailN[b.uid] ?? (n: 0, me: xz, at: s.now)
        if s.now - f.at > 240 || simd_distance(f.me, xz) > 1 { f = (n: 0, me: xz, at: s.now) }
        f.n += 1; f.at = s.now
        if f.n > 1 { ruleN += 1 }
        mealFailN[b.uid] = f
        return min(120, 20 * pow(2, Double(f.n - 1)))
    }
    private var bedWaitUntil: Double = 0, bedWhined = false
    private var bedWaitSpot: SIMD2<Float>?
    /// 다른 팸이 자러 와서 내가 그 팸 잠자리에 있으면 비켜 줌 (깨어 있을 때) — 자러 갈 때면 내 잠자리로, 아니면 곁으로 (0.13.71)
    func yieldBed(_ b: Prop) {
        guard !asleepNow, act != .held, act != .petted, act != .eat, act != .drink, act != .potty else { return }
        let night = s.hour >= 22 || s.hour < 7
        if (night || pet.energy < 0.35), s.bed(pid) != nil, s.bed(pid) !== b { begin(.sleep); phase = 0; return }
        let c = SIMD2<Float>(b.pos.x, b.pos.z)
        if let q = s.room.nav.randomSpot(near: c, rMin: 0.7, rMax: 1.6) { spot = q; begin(.wander); roaming = true }
    }

    // MARK: 일과 (0.13.65)
    // 한 시간 남짓 지켜봐도 몇 가지 동작만 보였던 까닭: 스스로 고르는 일이 오기·곁에 있기·돌아다니기·쉬기·창밖·소파 여섯 가지뿐이고,
    // 가만있을 때의 작은 동작은 절반 가까이가 '서 있을 때만' 하는 것이라 앉거나 엎드린 뒤엔 골라도 아무것도 안 했음(앉기·엎드리기만 되풀이).
    // → 종·품종·나이·기분·기운·때에 맞는 짧은 일과(냄새 따라가기·문 틈 냄새·땅 파기·뒷발로 서서 조르기·놀자 절·꼬리 쫓기·등 비비기·
    //   기지개·사람 바라보기·창가 낮잠 / 고양이: 사냥 놀이·옆걸음 깡충·꾹꾹이·몸 비비기·뒹굴기·그루밍·눈인사·순찰)를 더하고,
    //   방금 한 일은 한동안 덜 고르게(새로움) 함
    private var lastDid: [String: Double] = [:]
    private var routine: String?
    private var routineN = 0
    private var routineAim: SIMD3<Float>?
    private var script: [String] = []
    private var scriptWait: Double = 0
    private var scriptFace: SIMD3<Float>?

    /// 방금 한 일일수록 0, cool 초가 지나면 1
    private func fresh(_ k: String, _ cool: Double) -> Float {
        guard let t = lastDid[k] else { return 1 }
        return Float(max(0, min(1, (s.now - t) / cool)))
    }

    /// 그 자리에서 짧은 동작 잇기 (앞 동작이 끝나야 다음). face 가 있으면 먼저 그쪽으로 몸을 돌림
    private func runScript(_ cmds: [String], face f: SIMD3<Float>? = nil, max d: Double = 25) {
        begin(.idle, for: 1)
        until = s.now + d
        script = cmds; scriptWait = 0; scriptFace = f
    }

    private func goRoutine(_ k: String, to q: SIMD2<Float>, aim: SIMD3<Float>? = nil, sniff: Bool = false) {
        spot = q
        begin(.wander)
        guard act == .wander else { return }
        routine = k; routineAim = aim
        sniffy = sniff
    }

    /// 쉬는 중 매 화면: 동작 잇기를 한 걸음. 진행 중이면 true
    private func scriptTick(_ dt: Float) -> Bool {
        if script.isEmpty && scriptFace == nil { return false }
        if let f = scriptFace {
            if face(f, dt, rate: 3) || actT > 6 { scriptFace = nil; turning = false; if turnGait { turnGait = false; anim.setGait(nil) } }
            return true
        }
        if s.now < scriptWait || anim.busy || anim.moving { return true }
        let c = script.removeFirst().split(separator: ":").map(String.init)
        let a = c.count > 1 ? c[1] : ""
        switch c[0] {
        case "pose":
            // 0.13.86: 눕는 자세는 그 자리에 몸을 뉘일 만큼 비어 있을 때만 (그릇·바구니에 몸이 걸쳐 눕지 않게) — 아니면 이 잇기를 그만둠
            if ["down", "side", "belly", "curl", "rest"].contains(a) && !roomToLie() { script.removeAll(); return true }
            anim.setPosture(a)
        case "play": anim.play(a, then: c.count > 2 ? c[2] : nil)
        case "hold": anim.hold(a); holdStopAt = s.now + (Double(c.count > 2 ? c[2] : "2") ?? 2)
        case "ov": anim.overlay(a)
        case "say": say(a, gain: -16, head: c.count > 2 ? c[2] : nil)
        case "bark": bark()
        case "fx": fx(a, gain: -20)
        case "wait": scriptWait = s.now + (Double(a) ?? 1)
        case "purr": purrUntil = s.now + (Double(a) ?? 3)
        case "stay":
            let d = Double(a) ?? 10
            until = s.now + d; idleFidgetAt = s.now + d * 0.6
            script = []
            return false
        case "zoom":
            script = []
            if let q = s.room.nav.randomSpot(near: xz, rMin: 0.8, rMax: 2.4) { spot = q; begin(.zoom); until = s.now + byD(breed.romp, 10, 7) }
            return true
        case "scratch":
            script = []
            if let sc = s.propBase("scratcher"), sc.heldBy == nil, simd_distance(sc.pos, pos) < 5 { target = sc; begin(.scratch) }
            return true
        case "go":
            // 순찰: 다음 자리로
            script = []
            routineN -= 1
            if routineN > 0, let q = s.room.nav.randomSpot(near: xz, rMin: 1.0, rMax: 3.2) { goRoutine("patrol", to: q, sniff: breed.scent > 0 && Float.random(in: 0...1, using: &Rng.g) < 0.35 * breed.scent) }
            return true
        default: break
        }
        if script.isEmpty { until = min(until, s.now + 2.5) }
        return true
    }

    /// 일과 고르기 (서서 쉬다가 스스로 할 일을 고를 때). 시작했으면 true
    private func pickRoutine(dUser: Float) -> Bool {
        guard !baby, s.explorePid != pid, s.walkPid != pid, onPerch == nil, !anim.busy else { return false }
        let p = pet
        let st = stage
        let senior = st == .senior
        let kid = st == .social || st == .juvenile
        let young = kid || st == .adolescent
        let e = p.energy
        let fy = s.room.floorY ?? pos.y
        let day = s.hour >= 8 && s.hour < 18
        let doors = Array(s.room.doors.values).filter { simd_distance($0, pos) < 6 }
        let wins = Array(s.room.windows.values).filter { simd_distance($0, pos) < 6 }
        var c: [(String, Float)] = []
        // 0.14.31: 일과마다 나이·몸 꼴 표(FamCore Behave.routines)를 봄 — 표에 없는 일과는 하지 않음(자동 검사가 표에 다 있는지 봄)
        func add(_ k: String, _ w: Float, _ cool: Double) {
            guard w > 0, let need = Behave.routines[k] else { return }
            if let b = need, !may(b) { return }
            c.append((k, w * fresh(k, cool)))
        }
        // 0.13.85: 더러울수록(청결 15/20 단계 아래) 몸을 긁고 터는 일과·그루밍이 잦아짐, 외로우면 사람을 바라보는 일과가 잦아짐
        let dirty = max(0, 0.75 - p.clean) / 0.75
        let lonely: Float = 1 + 2 * max(0, 0.5 - p.love) / 0.5
        // 0.13.99: 사랑이 모자라면 사람 곁에서 하는 일(조르기·놀자 인사·배 보이기)은 줄고, 멀찍이서 바라보기만 늚
        let warm: Float = 1 - 0.75 * aloof
        if cat {
            add("sniff", 0.8, 60)
            if !doors.isEmpty { add("door", 0.35, 180) }
            // 0.14.16 품종 값: 활발함(Breed.active)은 사냥·옆걸음·뒤쫓기·순찰에, 사람 좋아함(Breed.people)은 사람 곁 일과에 곱함 (샴 1.4·1.5, 다른 종 1)
            let actv = breed.active, ppl = breed.people
            if !senior && st.rawValue <= Stage.adult.rawValue && e > 0.4 { add("hunt", (young ? 0.9 : 0.5) * actv, 120) }
            if young && e > 0.5 { add("crab", 0.5 * actv, 200) }
            if kid && e > 0.5 { add("chase", 0.35 * actv, 240) }
            if p.mood > 0.55 && s.bed(pid) != nil { add("knead", 0.35, 300) }
            if p.mood > 0.6 && p.bond > 0.35 && dUser < 3 && !senior { add("roll", 0.35 * warm * ppl, 240) }
            if p.bond > 0.3 && dUser < 3.5 { add("eyes", 0.5 * lonely * ppl, 90) }
            add("groom", 0.6 * (1 + 3 * dirty), dirty > 0.3 ? 45 : 120)
            add("stretch", senior ? 0.5 : 0.35, 180)
            if day && !wins.isEmpty { add("nap", senior ? 0.6 : 0.35, 300) }
            if e > 0.35 { add("patrol", 0.3 * actv, 150) }
        } else {
            let maltese = breed.romp < 0.5                    // 0.14.20: 들뜸이 작은 종(말티즈·닥스훈트)은 조르기·배 보이기·바라보기가 잦음
            add("sniff", by(breed.scent, 1.0, 0.55) * (senior ? 0.6 : 1), 60)
            if !doors.isEmpty { add("door", by(breed.scent, 0.4, 0.3), 180) }
            if !senior && e > 0.35 { add("patrol", st.rawValue >= Stage.adolescent.rawValue ? by(breed.scent, 0.8, 0.25) : 0.25, 150) }
            if !senior { add("dig", by(breed.scent, 0.35, 0.12), 240) }
            if st.rawValue >= Stage.juvenile.rawValue && !senior && p.bond > 0.3 && dUser < 3 && p.mood > 0.35 { add("beg", (maltese ? 0.55 : 0.15) * warm, 200) }
            if (young || (romps && st != .senior && st != .mature)) && e > 0.45 && dUser < 3.5 { add("bow", (young ? 0.6 : 0.35) * warm, 120) }
            if (kid || (romps && st == .adolescent)) && e > 0.5 { add("chase", kid ? 0.45 : 0.3, 200) }
            if p.mood > 0.55 && !senior { add("roll", (maltese ? 0.45 : 0.35) * warm, 240) }
            add("stretch", senior ? 0.6 : 0.3, 150)
            if dUser < 3 && p.bond > 0.2 { add("stare", (maltese ? 0.5 : 0.3) * lonely, 90) }
            if dirty > 0.2 { add("itch", 1.4 * dirty, 60) }
            if day && e < 0.7 && !wins.isEmpty { add("nap", senior ? 0.6 : 0.3, 300) }
        }
        let total = c.reduce(Float(0)) { $0 + $1.1 }
        guard total > 0.05 else { return false }
        var r = Float.random(in: 0...total, using: &Rng.g)
        var k = c[0].0
        for o in c { r -= o.1; if r <= 0 { k = o.0; break } }
        lastDid[k] = s.now
        let u = s.userPos
        let ux = SIMD2<Float>(u.x, u.z)
        switch k {
        case "sniff":
            // 놓인 것(그릇·잠자리·장난감·스크래처 등) 하나에 다가가 냄새를 맡음
            let cand = s.props.filter { $0.heldBy == nil && $0.kind != .mess && $0.pos.y - fy < 0.5 && simd_distance($0.pos, pos) > 0.5 && simd_distance($0.pos, pos) < 4 }
            guard let pr = cand.randomElement(using: &Rng.g) else { return false }
            let pc = SIMD2<Float>(pr.pos.x, pr.pos.z)
            var d = xz - pc
            if simd_length(d) < 1e-3 { d = SIMD2<Float>(0, 1) }
            let q = pc + simd_normalize(d) * (0.14 + 0.12 * g)
            guard let q2 = s.clearSpot(near: q, half: 0.06, within: 0.3) else { return false }
            goRoutine("sniff", to: q2, aim: pr.pos)
        case "door":
            guard let w = doors.randomElement(using: &Rng.g), let q = watchSpot(w) else { return false }
            goRoutine("door", to: q, aim: w)
        case "patrol":
            guard let q = s.room.nav.randomSpot(near: xz, rMin: 1.2, rMax: 3.5) else { return false }
            routineN = cat ? 2 : (romps ? 3 : 2)
            goRoutine("patrol", to: q, sniff: breed.scent > 0 && Float.random(in: 0...1, using: &Rng.g) < 0.35 * breed.scent)
        case "dig":
            guard let q = s.room.nav.randomSpot(near: xz, rMin: 0.5, rMax: 2.0) else { return false }
            goRoutine("dig", to: q)
        case "nap":
            guard let w = wins.randomElement(using: &Rng.g), let q = watchSpot(w) else { return false }
            goRoutine("nap", to: q, aim: w)
        case "knead":
            guard let q = bedSpot() else { return false }
            goRoutine("knead", to: q)
        case "beg":
            if dUser > 1.1 {
                var d = xz - ux
                if simd_length(d) < 1e-3 { d = SIMD2<Float>(0, 1) }
                goRoutine("beg", to: ux + simd_normalize(d) * (0.5 + 0.2 * g), aim: u)
            } else { arrive("beg") }
        case "bow":
            runScript(["hold:bow_wiggle:1.4", "bark", Bool.random(using: &Rng.g) ? "zoom" : "play:hop:stand", "ov:pant"], face: u)
        case "chase":
            var cm = ["play:spin_l:stand", "play:spin_l:stand", cat ? "ov:ear_back" : "say:yip:bark", "play:spin_r:stand"]
            cm.append(cat ? "play:pounce:stand" : (Bool.random(using: &Rng.g) ? "play:tumble:sit" : "play:plop:sit"))
            runScript(cm)
        case "roll":
            if cat { runScript(["pose:side", "wait:1.5", "play:side_stretch:side", "ov:blink_slow", "wait:3", "pose:loaf"]) }
            else { runScript(["pose:belly", "hold:belly_wriggle:3", "pose:stand", "play:shake:stand"]) }
        case "stretch":
            var cm = ["pose:stand", "play:stretch_front:stand", "play:stretch_back:stand", "ov:yawn"]
            if cat { if Bool.random(using: &Rng.g) && may(.scratchPost) { cm.append("scratch") } } else { cm.append(senior ? "fx:sigh" : "play:shake:stand") }
            runScript(cm)
        case "stare":
            var cm = ["pose:sit", "ov:tilt_l", "wait:1.5", "ov:tilt_r", "wait:1.2", "ov:lick_lips"]
            if p.love < 0.6 { cm.append("say:whine:whine") }
            cm.append("stay:5")
            runScript(cm, face: u)
        case "eyes":
            runScript(["pose:loaf", "ov:blink_slow", "wait:2.5", "ov:blink_slow", "stay:8"], face: u)
        case "groom":
            runScript(["pose:sit", "play:groom_face:sit", "pose:down", "hold:groom_body:4", "hold:lick_paw:3"])
        case "itch":
            // 꼬질꼬질한 강아지: 앉아 뒷발로 양쪽을 긁고, 일어나 몸을 털고, 가끔 바닥에 등을 비빔 (0.13.85)
            var cm = ["pose:sit", "play:scratch_l:sit", "fx:scratch", "play:scratch_r:sit", "pose:stand", "play:shake:stand"]
            if p.clean < 0.35 && !senior { cm += ["pose:belly", "hold:belly_wriggle:2", "pose:stand", "play:shake:stand"] }
            runScript(cm)
        case "hunt":
            // 보이지 않는 벌레를 노리듯: 몸을 낮춰 엉덩이를 씰룩이다 덮치고 앞발로 톡톡
            guard let q = s.room.nav.randomSpot(near: xz, rMin: 0.4, rMax: 1.0) else { return false }
            runScript(["pose:stand", "hold:bow_wiggle:1.5", "play:pounce:stand", "play:bat:stand", Bool.random(using: &Rng.g) ? "ov:look_l" : "ov:look_r"], face: SIMD3<Float>(q.x, pos.y, q.y))
        case "crab":
            var cm = ["ov:ear_back", "play:arch_hop:stand", "play:arch_hop:stand"]
            if Bool.random(using: &Rng.g) { cm.append("zoom") }
            runScript(cm)
        default: return false
        }
        return true
    }

    /// 일과 자리에 닿음
    private func arrive(_ rt: String) {
        let aim = routineAim
        let u = s.userPos
        switch rt {
        case "pat":
            // 두드린 자리에 와서 나를 보고 앉음
            stopMoving()
            begin(.ask, for: Double.random(in: 4...7, using: &Rng.g))
            anim.setPosture(cat ? "sit" : (pet.bond > 0.5 && Bool.random(using: &Rng.g) ? "down" : "sit"))
            return
        case "sniff":
            if cat {
                var cm = ["play:sniff_ground:stand", "ov:sniff_air"]
                let k = Float.random(in: 0...1, using: &Rng.g)
                if k < 0.45 { cm += ["purr:2.5", "hold:greet_jump:1.8"] }          // 얼굴·몸을 비벼 냄새를 묻힘
                else if k < 0.7 { cm += ["pose:sit", "ov:blink_slow"] }
                runScript(cm, face: aim)
            } else {
                var cm = ["play:sniff_ground:stand", "fx:sniff"]
                let k = Float.random(in: 0...1, using: &Rng.g)
                if k < 0.3 { cm.append("ov:sniff_air") } else if k < 0.5 { cm.append("play:paw_at:stand") } else if k < 0.65 && breed.scent >= 0.5 { cm.append("play:dig:stand") } else { cm.append("ov:look_up") }
                runScript(cm, face: aim)
            }
        case "door":
            if cat { runScript(["play:sniff_ground:stand", "pose:sit", "ov:ear_perk", "wait:3", "ov:look_up", "stay:6"], face: aim) }
            else {
                var cm = ["play:sniff_ground:stand", "fx:sniff", "ov:ear_perk"]
                if Float.random(in: 0...1, using: &Rng.g) < 0.3 { cm.append("say:whine:whine") }
                cm += ["pose:sit", "stay:5"]
                runScript(cm, face: aim)
            }
        case "patrol":
            if cat { runScript(["ov:look_l", "wait:1.2", "ov:look_r", "wait:1", "go"]) }
            else { runScript(["play:sniff_ground:stand", "fx:sniff", "go"]) }
        case "dig":
            var cm = ["play:sniff_ground:stand", "play:dig:stand", "fx:scratch", "play:dig:stand", "play:sniff_ground:stand"]
            if Bool.random(using: &Rng.g) { cm.append("play:shake:stand") }
            runScript(cm)
        case "nap":
            if cat { runScript(["pose:loaf", "ov:blink_slow", "wait:3", pet.energy < 0.5 ? "pose:curl" : "pose:loaf", "stay:\(Int.random(in: 25...45, using: &Rng.g))"], face: aim) }
            else { runScript(["pose:down", "fx:sigh", "wait:2", "pose:rest", "stay:\(Int.random(in: 25...45, using: &Rng.g))"], face: aim) }
        case "knead":
            runScript(["purr:5", "hold:knead:4", "pose:loaf", "ov:blink_slow", "stay:20"])
        case "beg":
            // 뒷발로 서서 앞발을 휘저으며 조름 (말티즈가 잘 함)
            runScript(["pose:hind", "hold:hind_paw:2.2", "say:whine:whine", "pose:sit", "ov:tilt_l", "stay:4"], face: u)
        default: break
        }
    }

    /// 가만있을 때의 작은 행동들 (나이·기분·자세에 맞게)
    /// 최근 몸짓 (0.13.81 — 같은 몸짓을 잇달아 되풀이하지 않게)
    private var fidgetHist: [Int] = []
    /// 무게대로 하나 고르기 (최근 몸짓은 15%)
    private func pickFidget(_ w0: [Float], set: Int) -> Int {
        var w = w0
        for h in fidgetHist where h / 100 == set && h % 100 < w.count { w[h % 100] *= 0.15 }
        var rr = Float.random(in: 0...max(0.001, w.reduce(0, +)), using: &Rng.g), k = w.count - 1
        for (i, x) in w.enumerated() { rr -= x; if rr <= 0 { k = i; break } }
        fidgetHist.append(set * 100 + k); if fidgetHist.count > 3 { fidgetHist.removeFirst() }
        return k
    }
    /// 0.14.70 물건에서 비켜나는 중엔 몸짓을 시작하지 않음 (기기 장면 12/21-03 — 깨몽 4cm · 2.8초): 선 채 물건에 걸치면 clearBody 가 몸을 틀어
    /// 걸어 나가는데, 그 도중에 냄새 맡기 같은 몸짓이 시작되면 끝날 때까지 그대로 묻혀 서 있었음(몸짓 중엔 밀지 않으므로 — 0.14.12).
    /// 한가할 때의 몸짓만 미룸 — 시킨 일·먹기 등은 그대로. 못 빠져나오는 자리면 두 번까지만 미루고 그다음엔 평소처럼 함(가만히 굳지 않게)
    static var outFirst = false
    private(set) var outSkips = 0          // 이어서 미룬 횟수
    private(set) var outSkipN = 0          // 시험용: 미룬 횟수 모두
    private func leavingItem() -> Bool {
        guard Dog.outFirst, act == .idle || act == .watch, onPerch == nil, anim.posture == standName, solidScan(at: xz, yaw: yaw).pen > 0.01 else { outSkips = 0; return false }
        guard outSkips < 2 else { outSkips = 0; return false }
        outSkips += 1; outSkipN += 1
        return true
    }

    private func fidget() {
        guard !baby, !leavingItem() else { return }
        if cat { fidgetCat(); return }
        let p = pet
        // 0.13.55: 품종마다 자주 하는 버릇이 다르게 (전엔 30가지 중 똑같은 확률이라 말티즈·코카가 구분이 안 갔음)
        // 코카: 냄새 맡기(후각 사냥개)·제자리 빙글·덮치기·털기 — 다 자라서도 장난스러움 / 말티즈: 앉기·고개 갸웃·핥기·느긋하게 앉기
        var w = [Float](repeating: 1, count: 33)
        w[31] = 0; w[32] = 0                                   // 31 헐떡임(목마름) · 32 엎드려 한숨(심심함) — 상태가 그럴 때만 (0.13.85)
        if romps { for (k, x) in [(10, 3.5), (9, 2.0), (24, 2.0), (12, 2.5), (26, 2.5), (4, 1.8), (25, 1.5), (5, 1.5), (0, 0.6), (3, 0.6), (15, 0.6)] { w[k] = Float(x) } }
        else { for (k, x) in [(0, 2.2), (16, 2.5), (23, 1.8), (11, 1.8), (3, 1.8), (27, 1.5), (8, 1.5), (12, 0.6), (26, 0.5), (10, 0.7)] { w[k] = Float(x) } }
        let young = stage == .social || stage == .juvenile || (romps && stage != .senior && stage != .mature)
        // 0.13.65: 지금 자세로 할 수 없는 것은 고르지 않음 — 전엔 앉거나 엎드린 뒤 '서서 하는' 동작(털기·기지개·냄새·빙글·덮치기·뒤돌아보기)을
        // 고르면 아무것도 안 해, 한 번 앉으면 쉬는 내내 앉기·엎드리기만 되풀이하는 것처럼 보였음. 앉거나 누워 있으면 가끔 일어남(29)
        let standing = anim.posture == "stand"
        func ok(_ k: Int) -> Bool {
            switch k {
            case 4, 5, 10, 17: return standing
            case 12, 14, 26: return standing && young
            case 13: return p.mood > 0.6 && stage != .senior
            case 21: return stage != .senior
            case 29: return !standing
            default: return true
            }
        }
        w[29] = standing ? 0 : 1.6
        // 0.13.81 몸짓 고르기 공통 규칙 (강아지·고양이): ① 방금(최근 3번) 한 몸짓은 덜(15%) 골라 같은 몸짓을 잇달아 되풀이하지 않음
        // ② 아프거나 기운이 없으면 장난스러운 몸짓(빙글·구르기·덮치기·배 뒤집기·옆으로 기지개)은 드물게, 하품·졸기·눕기는 더 자주
        let sick = !p.ill.isEmpty
        let playK: Float = sick ? 0.1 : (0.3 + min(1, p.energy * 1.4) * 0.7)
        for k in [12, 13, 14, 21, 26] { w[k] *= playK }
        if sick || p.energy < 0.3 { for k in [1, 2, 7, 15, 23] { w[k] *= 1.8 } }
        if p.ill == "ear" { w[25] *= 4; w[20] *= 4 }          // 외이염: 머리를 털고 귀를 긁음 (0.13.84)
        stateWeights(&w, p)
        for h in fidgetHist where h / 100 == 0 && h < w.count { w[h] *= 0.15 }
        var r = 30
        for _ in 0..<6 {
            var rr = Float.random(in: 0...w.reduce(0, +), using: &Rng.g), k = 30
            for (i, x) in w.enumerated() { rr -= x; if rr <= 0 { k = i; break } }
            if ok(k) { r = k; break }
        }
        fidgetHist.append(r); if fidgetHist.count > 3 { fidgetHist.removeFirst() }
        switch r {
        case 0: anim.setPosture("sit")
        case 1: anim.setPosture(stage == .senior ? "rest" : "down")
        case 2: anim.setPosture(p.energy < 0.4 ? "rest" : "down_alert")
        case 3: anim.setPosture(young ? "sploot" : "sit_lazy")
        case 4: if anim.posture == "stand" { anim.play("shake") }
        case 5: if anim.posture == "stand" { anim.play(Bool.random(using: &Rng.g) ? "stretch_front" : "stretch_back") }
        case 6: anim.setPosture("sit"); anim.play(Bool.random(using: &Rng.g) ? "scratch_l" : "scratch_r", then: "sit")
        case 7: anim.overlay("yawn")
        case 8: anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "look_r")
        case 9: anim.overlay("sniff_air")
        case 10: if anim.posture == "stand" { anim.play("sniff_ground", then: "stand") }
        case 11: anim.setPosture("down"); anim.hold("lick_paw"); until = s.now + 6; holdStopAt = s.now + 5.8
        case 12: if young && anim.posture == "stand" { anim.play(Bool.random(using: &Rng.g) ? "spin_l" : "spin_r", then: "stand"); until = s.now + 3.2 }
        case 13: if p.mood > 0.6 && stage != .senior { anim.setPosture("belly"); anim.hold("belly_wriggle"); until = s.now + 4; holdStopAt = s.now + 3.8 }
        case 14: if young && anim.posture == "stand" { anim.play(Bool.random(using: &Rng.g) ? "tumble" : "plop", then: "sit") }
        case 15: if stage == .senior { anim.setPosture("sit"); anim.hold("doze_sit"); until = s.now + 8; holdStopAt = s.now + 7.8 } else { anim.overlay("lick_lips") }
        case 16: anim.overlay("tilt_lr")
        case 17: if anim.posture == "stand" { anim.play("look_back", then: "stand") }
        case 18: anim.overlay("sneeze")
        case 19: if anim.posture == "sit" { anim.play("shake_sit", then: "sit") } else { anim.overlay("shake_head") }
        case 20: if anim.posture == "sit" { anim.play(Bool.random(using: &Rng.g) ? "scratch_l" : "scratch_r", then: "sit") } else { anim.overlay("ear_perk") }
        case 21: if stage != .senior { anim.setPosture("side"); anim.play("side_stretch", then: "side"); until = s.now + 5 }
        case 22: anim.overlay("look_down")
        case 23: if p.energy < 0.5 { anim.overlay("sleepy") } else { anim.overlay("tilt_l") }
        case 24: anim.overlay("sniff_air")
        case 25: if anim.posture == "stand" { anim.play("shake") } else { anim.overlay("ear_back") }
        case 26: if young && anim.posture == "stand" { anim.play("pounce", then: "stand"); say("yip", gain: -16) }
        case 27: anim.overlay("nod")
        case 28: if anim.posture == "stand" { anim.play("look_back", then: "stand") } else { anim.overlay("look_l") }
        case 29: anim.setPosture("stand")
        case 31: anim.overlay("pant")
        case 32: if roomToLie() { anim.setPosture(stage == .senior ? "rest" : "down"); fx("sigh", gain: -22) }; anim.overlay("look_down"); until = s.now + 5
        default: anim.overlay(Bool.random(using: &Rng.g) ? "ear_perk" : "look_up")
        }
    }

    /// 0.13.85 상태가 몸짓에 드러나게 (강아지 몸짓 무게): 게이지를 보지 않아도 무엇이 필요한지 알 수 있게, 모자랄수록 더 자주
    /// 더러움 → 긁기·몸 털기 / 배고픔 → 입맛 다시기·냄새 / 목마름 → 헐떡임·입맛 다시기 / 심심함 → 엎드려 한숨 / 외로움 → 사람 쪽 갸웃
    private func stateWeights(_ w: inout [Float], _ p: PetState) {
        let d = max(0, 0.75 - p.clean) / 0.75                       // 15/20 단계부터 조금씩, 가장 더러우면 가장 자주
        if d > 0 { for k in [6, 20] { w[k] *= 1 + 5 * d }; for k in [4, 19, 25] { w[k] *= 1 + 3 * d } }
        let hungry = max(0, 0.4 - p.food) / 0.4
        if hungry > 0 && stage != .senior { w[15] *= 1 + 4 * hungry; w[9] *= 1 + 2 * hungry; w[10] *= 1 + 2 * hungry }
        let thirsty = age >= 21 ? max(0, 0.4 - p.water) / 0.4 : 0
        if thirsty > 0 { w[31] = 4 * thirsty; if stage != .senior { w[15] *= 1 + 2 * thirsty } }
        if p.fun < 0.3 && p.ill.isEmpty && stage.rawValue >= Stage.social.rawValue { w[32] = 3 * (0.3 - p.fun) / 0.3 + 0.5 }
        if p.love < 0.4 { w[16] *= 2; w[27] *= 0.5 }
    }

    // MARK: 잠
    private func sleepStep(_ dt: Float) {
        let now = s.now
        switch phase {
        case 0:
            // 잠자리로: 방석·담요 위, 그릇을 피한 자리. 못 가면 조금 뒤 다시 (세 번 못 가면 그 자리에서)
            // (0.9: 담요 가운데에 그릇이 있으면 길을 못 찾아 그릇 옆 맨바닥에서 잤음)
            // 0.13.71: 내 잠자리에 다른 팸이 있으면 곁에서 앉아 기다림 — 깨어 있는 팸이면 비켜 주고(자기 잠자리로·다른 곳으로),
            // 자고 있으면 40초까지 기다렸다 그래도 안 비면 그 곁에서 잠. 전엔 곧장 그 곁 맨바닥에 누워 버려, 잠자리를 차지했던 팸이
            // 곧 자기 자리로 간 뒤에도 엉뚱한 곳에서 잤음
            if let b = s.bed(pid), let o = others.first(where: { $0.act != .held && simd_distance($0.xz, SIMD2<Float>(b.pos.x, b.pos.z)) < 0.24 + 0.06 * g }) {
                if bedWaitUntil == 0 {
                    bedWaitUntil = now + (o.asleepNow ? 40 : 25)
                    o.yieldBed(b)
                    dbg("잠자리에 \(o.pet.name) — 기다림")
                }
                if now < bedWaitUntil {
                    let c = SIMD2<Float>(b.pos.x, b.pos.z)
                    // 0.13.76: 기다릴 자리를 처음 한 번만 정함 — 전엔 '잠자리 → 지금 내 자리' 쪽으로 매 화면 다시 잡아, 길이 돌아가면(사람 다리·가구)
                    // 걷는 만큼 자리도 따라 돌아 닿지 못하고 그 둘레를 왔다갔다 서성였음. 갈 수 있고 사람 몸 밖인 자리 중 가장 가까운 곳
                    if bedWaitSpot == nil {
                        let rr: Float = 0.42 + 0.12 * g
                        let nav = s.room.nav
                        var best: (SIMD2<Float>, Float)?
                        for k in 0..<12 {
                            let a = Float(k) / 12 * 2 * .pi
                            let q = c + SIMD2<Float>(cos(a), sin(a)) * rr
                            guard nav.open || !nav.ready || nav.walkable(q.x, q.y), s.userDepth(q, 0.12 * g) <= 0 else { continue }
                            let dq = simd_distance(q, xz)
                            if best == nil || dq < best!.1 { best = (q, dq) }
                        }
                        bedWaitSpot = best?.0 ?? xz
                    }
                    let r = travel(dt, to: bedWaitSpot!, reach: 0.1, fast: 0)
                    if r == -1 { bedWaitSpot = xz }                                  // 못 가면 지금 자리에서 기다림
                    if r != 0 {
                        stopMoving()
                        if face(b.pos, dt, rate: 3) && anim.posture == standName && !anim.busy && actT > 2 { anim.setPosture("sit") }
                    }
                    if !bedWhined && now > bedWaitUntil - 12 { bedWhined = true; whine() }
                    return
                }
            } else if bedWaitUntil > 0 {
                // 비었음 — 일어나 들어감
                bedWaitUntil = 0; bedWhined = false; bedWaitSpot = nil
                if anim.posture != standName { anim.setPosture(standName); return }
            }
            if let q = bedSpot() {
                let r = travel(dt, to: q, reach: 0.06, fast: 0)
                if r == 0 { return }
                if r == -1 && sleepTries < 2 && pet.energy > 0.08 {
                    sleepTries += 1; sleepFailAt = now
                    pet.asleep = false
                    begin(.idle, for: 2.5)
                    return
                }
            }
            phase = 1
            if baby { anim.setPosture("newborn") }
            else if cat {
                // 고양이: 잠자리를 앞발로 꾹꾹 누른 뒤(꾹꾹이) 몸을 말고 누움
                if !anim.busy && anim.posture == standName && Float.random(in: 0...1, using: &Rng.g) < 0.6 { anim.hold("knead"); purrUntil = now + 3.5; until = now + Double.random(in: 2.5...4.5, using: &Rng.g) }
                else { until = now + 0.8 }
            } else {
                // 0.13.64: 눕기 전 제자리 한 바퀴(spin_l)는 뺌 — 잠자리에서 늘 빙글 도는 게 어색했음. 가끔 잠자리를 앞발로 긁기만
                if !anim.busy && Float.random(in: 0...1, using: &Rng.g) < 0.25 { anim.play("dig", then: "stand") }
                until = now + 1.6
            }
        case 1:
            if cat && anim.current == "knead" && now >= until { anim.stop() }
            if now < until || anim.busy { return }
            var poses = baby ? ["nb_sleep"] : (stage == .senior ? ["sleep_side", "sleep_rest"] : (age > 180 && pet.bond > 0.5 ? ["sleep_curl", "sleep_side", "sleep_rest", "sleep_belly"] : ["sleep_curl", "sleep_side", "sleep_rest"]))
            // 고양이: 동그랗게 말기·식빵 자세로 졸기가 가장 흔함, 배를 보이고 자는 건 아주 믿을 때만
            if cat && !baby { poses = stage == .senior ? ["sleep_curl", "sleep_loaf", "sleep_side"] : (pet.bond > 0.7 ? ["sleep_curl", "sleep_curl", "sleep_loaf", "sleep_side", "sleep_belly"] : ["sleep_curl", "sleep_curl", "sleep_loaf", "sleep_side"]) }
            // 0.13.46: 팸마다 즐겨 자는 자세가 있음 (절반은 그 자세) — 셋이 늘 같은 자세로 자던 것
            // 0.13.71: 둥근 방석(둘레 쿠션) 안에선 배를 보이고 다리를 든 자세로 자지 않음 — 몸이 길게 펴져 둘레 쿠션에 걸쳐 비스듬히
            // 누운 채 다리를 쳐든 모습이 됐음. 그런 자세는 넓은 담요·매트·바닥에서만
            // 0.13.72: 둥근 방석 안(가운데 방석 지름 34cm)엔 몸을 말거나 엎드린 자세만 — 옆으로 길게 눕는 자세(45cm 남짓)는 둘레 쿠션에 걸쳐 떴음
            let inRound = s.bed(pid)?.base == "bed" && s.bed(pid).map { simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), xz) < 0.3 } == true
            if inRound { poses.removeAll { $0 == "sleep_belly" || $0 == "sleep_side" }; if poses.isEmpty { poses = ["sleep_curl"] } }
            let fav = poses[min(poses.count - 1, Int(nature * Double(poses.count)))]
            let name = Bool.random(using: &Rng.g) ? fav : (poses.randomElement(using: &Rng.g) ?? "sleep_curl")
            let via = name == "sleep_side" ? "side" : (name == "sleep_curl" ? "curl" : (name == "sleep_belly" ? "belly" : (name == "sleep_loaf" ? "loaf" : "rest")))
            if baby { anim.hold("nb_sleep") } else { anim.setPosture(via); sleepPose = name }
            phase = 2
            until = now + 3
            bedCenterUntil = inRound ? now + 9 : 0
            pet.asleep = true
            wakeAt = 0; pendingWake = 0
        case 2:
            if !baby && anim.settled && anim.current != sleepPose && now > until { anim.hold(sleepPose) }
            // 0.13.72: 둥근 방석 — 누운 몸의 가운데(뿌리가 아니라 몸통·머리·다리 뿌리의 평균)를 방석 가운데로 천천히 옮김.
            // 전엔 뿌리 자리만 방석 안(7cm)에 맞춰, 말린 몸이 한쪽으로 치우쳐 둘레 쿠션에 걸쳐 뜬 채 잤음
            if now < bedCenterUntil, let b = s.bed(pid) {
                let js = [J.root, J.spine, J.chest, J.neck, J.head, J.FL0, J.HL0]
                var c = SIMD3<Float>(0, 0, 0)
                for j in js { c += entity.convert(position: skin.T[j], to: nil) }
                c /= Float(js.count)
                let d = SIMD2<Float>(b.pos.x - c.x, b.pos.z - c.z)
                let l = simd_length(d)
                if l > 0.015 && l < 0.35 { let m = min(l - 0.01, 0.06 * dt); pos.x += d.x / l * m; pos.z += d.y / l * m }
            }
            // 가끔 꿈
            if now > nextFidget {
                nextFidget = now + Double.random(in: 25...70, using: &Rng.g)
                if !baby && sleepPose == "sleep_side" && Float.random(in: 0...1, using: &Rng.g) < 0.5 { anim.hold("dream"); until = now + 6; say("whimper", gain: -22) }
                else if Float.random(in: 0...1, using: &Rng.g) < 0.3 { fx("sigh", gain: -24) }
            }
            // 깰 때: 잘 시간이 지났고 기운이 참 (갓난 강아지는 배고프면)
            let p = pet
            let sleepy = PetState.sleepy(hour: s.hour, stage: stage, energy: p.energy)
            let hungryBaby = baby && p.food < 0.3
            // 배고프거나 목마르거나 급하면 깨어 그릇·패드로 (그릇에 있을 때) — 밤에도
            // 0.13.99: 문턱도 팸마다 조금씩 (함께 먹은 팸들이 같은 빠르기로 배고파져 밤에 동시에 깼음)
            let hungry = !baby && ((p.food < 0.24 + 0.12 * Float(nature) && (s.own("bowl_food", pid)?.fill ?? 0) > 0.05) || (p.water < 0.2 + 0.1 * Float(nature) && age >= 21 && (s.own("bowl_water", pid)?.fill ?? 0) > 0.05))
            let urgent = !baby && p.potty < 0.15 && s.now > pottyHoldUntil
            // 0.13.64: 깨는 때는 팸마다 다르게 — 앱을 켜면 모두 같은 때 자기 시작해, 기운이 찬 팸들이 20초에 한꺼번에 깨어 동시에 달려왔다
            // 동시에 돌아가 잤음. 성격(nature)·나이·종(고양이는 더 오래)·잠마다 흔들림으로 20초~2분 남짓
            if sleepMinFor == 0 { sleepMinFor = (15 + 45 * nature + Double.random(in: 0...40, using: &Rng.g)) * tempo * (cat ? 1.4 : 1) }
            // 0.13.99: 깰 까닭이 생겨도 곧바로 깨지 않고 팸마다 따로 뒤척이다 깸 (잠 깊이 = 성격·나이·종·그때그때) — 깰 까닭이 같은 때 생긴
            // 팸들(같이 먹은 밥, 아침 7시, 같은 기운)이 한 화면에 함께 눈을 떴음. 급한 것(배고픔·배변)은 짧게, 그냥 잠이 깨는 건 길게
            let wakeWhy = (!sleepy && p.energy > 0.85 && actT > Float(sleepMinFor)) || hungryBaby || ((hungry || urgent) && actT > 6)
            if !wakeWhy { wakeAt = 0 }
            else if wakeAt == 0 {
                let deep = (cat ? 1.4 : 1) * (stage == .senior ? 1.3 : 1) * (0.7 + 0.6 * nature)
                wakeAt = now + (hungryBaby || urgent ? Double.random(in: 1...8, using: &Rng.g) : (hungry ? Double.random(in: 3...20, using: &Rng.g) : Double.random(in: 4...45, using: &Rng.g))) * deep
                if Float.random(in: 0...1, using: &Rng.g) < 0.5 && !baby { anim.overlay(Bool.random(using: &Rng.g) ? "ear_perk" : "blink_slow") }     // 먼저 뒤척임
            }
            if pendingWake > 0 && now >= pendingWake { pendingWake = 0; wakeAt = now }
            if wakeAt > 0 && now >= wakeAt {
                wakeAt = 0
                sleepMinFor = 0
                pet.asleep = false
                anim.stop()
                if baby { begin(.idle, for: 1) }
                else {
                    wokeAt = now
                    anim.setPosture("down")
                    begin(.idle, for: 4)
                    anim.overlay("yawn")
                    nextFidget = 0
                }
            }
        default: break
        }
    }
    private var sleepPose = "sleep_curl"
    private var bedCenterUntil: Double = 0
    private var sleepMinFor: Double = 0
    private var wakeAt: Double = 0
    private var pendingWake: Double = 0
    private var vocalNext: Double = 0
    private var landThumped = false

    /// 잠자리 위 누울 자리: 가운데에 가깝고 그릇과 떨어진 곳
    private func bedSpot() -> SIMD2<Float>? {
        guard let b = s.bed(pid), b.heldBy == nil else { return nil }
        let c = SIMD2<Float>(b.pos.x, b.pos.z)
        let bowls = s.props.filter { ($0.base == "bowl_food" || $0.base == "bowl_water") && $0.heldBy == nil }.map { SIMD2<Float>($0.pos.x, $0.pos.z) }
        var best = c
        var bs: Float = -99
        var offs: [SIMD2<Float>] = [SIMD2<Float>(0, 0)]
        // 둥근 방석은 가운데 방석 안(7cm)에서만 — 13cm 면 몸이 둘레 쿠션에 걸쳐 기울어 누웠음 (0.13.71)
        for k in 0..<8 { let a = Float(k) / 8 * 2 * .pi; offs.append(SIMD2<Float>(cos(a), sin(a)) * 0.07); if b.base != "bed" { offs.append(SIMD2<Float>(cos(a), sin(a)) * 0.13) } }
        for o in offs {
            let q = c + o
            guard b.top(at: SIMD3<Float>(q.x, b.pos.y, q.y)) != nil else { continue }
            let gap = bowls.map { simd_distance($0, q) }.min() ?? 1
            let sc = min(0.22, gap) * 2 - simd_length(o)
            if sc > bs { bs = sc; best = q }
        }
        return best
    }

    // MARK: 밥·물
    /// 그릇 앞에 서서 고개를 그릇 속으로 숙이고, 입이 사료·물 위에 오도록 발을 조금씩 옮겨 맞춤.
    /// 사료는 몇 입 먹고 고개를 들어 씹다가 다시, 물은 혀로 떠 마시며 가끔 숨을 돌림. 빈 그릇이면 사람이 붓는 동안 앉아 기다림 (0.10.0)
    private func mealStep(_ dt: Float) {
        guard let b = target else { begin(.idle, for: 1); return }
        let eat = act == .eat
        let bc = SIMD2<Float>(b.pos.x, b.pos.z)
        switch phase {
        case 0:
            if let bp = bowlPush, bp.p === b {
                // 그릇을 코로 밀어 빈 쪽으로 옮김 (0.13.90 — 둘레가 살림으로 막혀 설 자리가 없을 때)
                if simd_distance(xz, bp.stand) > 0.05 {
                    let r = travel(dt, to: bp.stand, reach: 0.04, fast: 0)
                    if r == -1 { bowlPush = nil; begin(.idle, for: 3) }
                    return
                }
                if !face(b.pos, dt, rate: 4) { return }
                if bp.t == 0 { anim.play("nose_push", then: standName); fx("clink", gain: -16) }
                let t = bp.t + dt
                let k = max(0, min(1, (t - 0.25) / 0.5))
                let e = k * k * (3 - 2 * k)
                let w = bp.from + (bp.to - bp.from) * e
                b.entity.setPosition(SIMD3<Float>(w.x, b.pos.y, w.y), relativeTo: nil)
                bowlPush = (bp.p, bp.stand, bp.from, bp.to, t)
                if t > 1.0 { bowlPush = nil; apSpot = nil }
                return
            }
            let d = b.pos - pos
            let l = max(1e-3, simd_length(SIMD2<Float>(d.x, d.z)))
            // 앞발(몸 가운데에서 0.10g 앞)이 그릇 테두리(반지름 7.5cm) 밖, 고개를 숙이면 입(0.185g 앞)이 그릇 안에 닿는 자리
            // 0.13.86: 둘레에서 몸이 다른 것과 겹치지 않는 쪽을 골라 (approachSpot) — 내 쪽이 막혔으면 비어 있는 쪽으로 돌아감
            // 0.13.90: 설 거리는 정의서(feedStand — 검사가 입이 그릇 안에 닿는지 봄). 둘레 어디에도 설 자리가 없으면(그릇이 살림 틈에 끼임)
            // 그릇을 코로 밀어 빈 쪽으로 옮긴 뒤(nudgeBowl) 다시
            let rim = feedRim(b)
            let found = approachSpot(b, dist: { _ in rim })
            if found == nil, nudgeBowl(b, rim) != nil { return }
            let stand = found ?? (bc - SIMD2<Float>(d.x, d.z) / l * rim)
            let r = travel(dt, to: stand, reach: 0.05, fast: pet.food < 0.3 ? 1 : 0)
            // 0.14.12: 그릇 곁까지 못 가면 20초 동안은 스스로 다시 그 그릇에 가지 않음 — 전엔 3초 쉬고 곧 다시 가다 막히길 되풀이
            // (0.14.11 로그: 도카 'eat 0→idle 0 8번/60초', 48초). 사람이 부어 주면(foodComing) 그대로 다시 감
            // 0.14.48: 걷기가 '도착'이라 해도(내 몸·다른 팸 앞에서 멈춤 등) 입이 닿을 거리가 아니면 못 간 것 — 그 그릇만 20초 쉬고 다른 그릇은 바로 감
            if r == -1 || (r == 1 && !Feed.reaches(simd_distance(xz, bc), stand: rim)) {
                if r == 1 { dbg(String(format: "그릇까지 못 미침 %.0fcm", simd_distance(xz, bc) * 100)) }
                if Dog.simWhy { s.simLog?.append(String(format: "%@ 못 감 %@ %.0fcm · %@", pet.name, b.item, simd_distance(xz, bc) * 100, r == 1 ? "못 미침" : travWhy)) }
                mealFail[b.uid] = s.now + mealRest(b); begin(.idle, for: 3); return
            }
            if r == 1 { phase = 1; mealFailN[b.uid] = nil }
        case 1:
            if mealAway(b, bc) { return }
            if !face(b.pos, dt, rate: 3) { return }
            if b.fill <= 0.05 {
                // 빈 그릇: 사람이 붓고 있으면 앉아 기다리고, 아니면 냄새 맡고 밀어 보고 사람을 보며 낑낑
                if s.props.contains(where: { ($0.id == (eat ? "foodbag" : "jug")) && $0.heldBy != nil }) {
                    if anim.posture != "sit" && !anim.busy { anim.setPosture("sit") }
                    if s.now > nextVoice { nextVoice = s.now + Double.random(in: 2...4, using: &Rng.g); if Bool.random(using: &Rng.g) { say(age < 56 ? "yip" : "woof", gain: -16, head: "bark") } else { anim.overlay("lick_lips") } }
                    if actT > 40 { begin(.idle, for: 1) }
                    return
                }
                anim.play("nose_push", then: "sit")
                fx("clink", gain: -14)
                phase = 9; until = s.now + 2.2
                return
            }
            if anim.posture != standName { anim.setPosture(standName); return }
            if !anim.settled && anim.busy { return }
            anim.hold(eat ? "eat" : "drink")
            nextChewAt = s.now + Double.random(in: 2.5...5, using: &Rng.g)
            phase = 2; rimLift = 0; bowlDeep = 0; crouchMin = 0; crouchCap = DogAnimator.crouchMax; lipT = 0; lipLow = 9
            mealFrom = (b, b.fill)
        case 2, 3:
            if mealAway(b, bc) { return }
            tallyUp(eat ? "eat_frames" : "drink_frames")
            if anim.current == (eat ? "eat" : "drink") || anim.current == (eat ? "eat_lift" : "drink_lift") { tallyUp(eat ? "eat_moving" : "drink_moving") }
            // 입을 그릇 가운데(조금 앞쪽) 위로: 몸을 살짝씩 당기거나 물림
            // 입은 그릇 안 가까운 쪽(가운데에서 5cm 앞쪽 — 0.14.56: 2.5cm 는 앞가슴을 낮추면 가슴이 테두리에 닿았음)으로, 몸은 가슴이 테두리 밖인 거리 안쪽으로는 들어가지 않음
            let m = mouthWorld
            let toDog = simd_normalize(SIMD2<Float>(pos.x, pos.z) - bc + SIMD2<Float>(1e-4, 0))
            let fount = b.base == "fountain"
            let want = bc + toDog * ((fount ? 0.07 : 0.05) - bowlDeep)       // 흐르는 물그릇은 가장자리 물에 (가운데는 꼭지) · 턱이 가까운 벽에 닿으면 더 안쪽으로
            if phase == 2 {
                let minD: Float = (fount ? 0.12 : 0.075) + 0.10 * g                   // 앞발이 테두리 안으로 들어가지 않게
                let far = simd_distance(xz, bc)
                let slack = min(clearBowl(b, bc, far - minD, dt), far - minD)          // 가슴·앞발이 그릇에 닿기까지 남은 거리 (− 면 닿음)
                let off = want - SIMD2<Float>(m.x, m.z), step: Float = 0.05 * dt
                let inward = -simd_dot(off, toDog)                                     // + 면 그릇 쪽으로 더 가야 함
                let side = off + toDog * inward
                let sl = simd_length(side)
                var np = xz
                if sl > 0.006 { np += side / sl * min(sl, step) }
                if slack < 0 { np += toDog * min(step, -slack) }
                else if inward > 0.003 { np -= toDog * min(step, min(inward, slack)) }
                else if inward < -0.003 { np += toDog * min(step, -inward) }
                if simd_distance(np, bc) < minD { np = bc + simd_normalize(np - bc + SIMD2<Float>(1e-5, 0)) * min(minD, max(far, 0.02)) }
                // 물러나는 쪽에 물건·벽·다른 팸·사람이 있으면 그대로 섬
                if simd_distance(np, bc) <= far || !(intoFixed(np, goal: bc) || intoPack(np) || intoUser(np)) { pos.x = np.x; pos.z = np.y }
            }
            if phase == 3 {
                // 고개 들고 씹기 → 다시 그릇으로
                if !anim.busy { anim.hold(eat ? "eat" : "drink"); phase = 2; nextChewAt = s.now + Double.random(in: 2.5...5.5, using: &Rng.g) }
                return
            }
            // 0.14.58 입이 물에 닿는지: 고개·가슴을 다 낮춘 뒤(1.8초부터) 가장 낮았던 입술 높이로 봄
            if !eat && anim.current == "drink" {
                lipT += dt
                if lipT > 1.8 { lipLow = min(lipLow, lipY - (b.pos.y + b.contentY)) }
            }
            if s.now > nextChewAt {
                if !eat {
                    let far = lipT > 2.3 && lipLow > 0.015
                    if Dog.simWhy, lipT > 2.3 { s.simLog?.append(String(format: "%@ 물 입술 최저 %.1fcm %@ 물 %ld%% %@", pet.name, lipLow * 100, b.item, Int(b.fill * 100), far ? "안 닿음" : "닿음")) }
                    lipT = 0; lipLow = 9
                    if far {
                        waterFar[b.uid] = (b.fill, g)
                        // 닿는 다른 물이 있을 때만 그리로 감 — 없으면 여기서 그대로 마심 (목마른 채 두지 않고, 오가지도 않음)
                        if pet.water < 0.95, let o = waterPick(pet, now: true), o !== b, waterReach(o) {
                            noteMeal()
                            dbg("물에 입이 안 닿음 → 다른 물그릇")
                            s.simLog?.append("\(pet.name) 물에 입이 안 닿음 \(b.item) → \(o.item)")
                            anim.stop()
                            target = o; begin(.drink); return
                        }
                    }
                }
                nextChewAt = s.now + 99
                phase = 3
                anim.play(eat ? "eat_lift" : "drink_lift", then: standName)
                if eat { fx("chew", gain: -20) }
                return
            }
            let rate: Float = dt / (eat ? 38 : 16)
            var p = pet
            if eat {
                let take = min(b.fill, rate)
                b.fill -= take
                p.foodBowl = b.fill
                p.food = min(1, p.food + stage.meal * take)
            } else {
                let d = Feed.drink(rate, left: b.fill, fountain: b.base == "fountain")          // 0.14.61: 흐르는 물그릇 한 통 = 물그릇 두 통
                b.fill -= d.take
                if b.base != "fountain" {
                    if let o = s.ownerPet(b), o.id != pid, let i = s.idx(o.id) { s.fam.pets[i].waterBowl = b.fill }       // 다른 팸 물그릇이면 그 팸 것이 줄어듦
                    else { p.waterBowl = b.fill }
                }
                p.water = min(1, p.water + d.gain)
            }
            let done = b.fill <= 0.01 || (eat ? p.food >= 0.99 : p.water >= 0.99)
            if done {
                if eat { p.meals += 1; p.potty = max(0, p.potty - 0.25); needPoop = true }
                else { p.potty = max(0, p.potty - 0.15) }
            }
            pet = p
            if done {
                anim.stop()
                anim.overlay("lick_lips")
                begin(.idle, for: 2.5)
            }
        default:
            // 고양이(페르시안): 원하는 것이 있으면(배고픔·목마름·관심) 집사를 따라다니며 울어서 알림 (0.13.6)
            if cat && !baby && (pet.food < 0.25 || (pet.water < 0.25 && age >= 21)) && simd_distance(pos, s.userPos) > 1.4 {
                whine(); begin(.come); return
            }
            _ = face(s.userPos, dt)
            if s.now > until {
                whine()
                begin(.ask, for: 5)
            }
        }
    }
    private var nextChewAt: Double = 0
    /// 그릇 가운데에서 설 자리까지 거리 (정의서 feedStand)
    private func feedRim(_ b: Prop) -> Float { b.placed?.spec.feedStand(petBody) ?? ((b.base == "fountain" ? 0.125 : 0.085) + 0.10 * g) }
    /// 0.14.48: 먹고 마시는 중에 그릇과 멀어졌으면(그릇을 옮김·몸이 밀림) 그만 먹고 다시 다가감, 손에 들렸으면 그만둠 — 입이 닿은 그릇만 줄어듦
    /// 0.14.57 그릇 벽 비켜 먹기 (모든 종·나이·그릇 한 규칙 — tools/mouth_check.py 와 같은 셈). 0.14.56 은 겉면 점이 테두리 둘레(바깥 1cm 까지)에 들면 가슴이든
    /// 턱이든 입 높이만 올려, 가슴이 낮은 닥스는 입을 아무리 들어도 가슴이 그대로라 4cm 까지 헛올라갔음(120일 물 4.5cm 뜸). 이제 실제 벽(안쪽 비탈 ~ 바깥 면)으로 보고
    ///  · 가슴·몸통이 닿으면 몸을 물리고(돌려주는 값 −) · 턱·머리가 닿으면 입을 더 안쪽으로 뻗고(bowlDeep) · 앞발 때문에 더 못 다가가면 가슴을 낮추며 앞으로 뻗고
    /// (crouchMin) · 그래도 닿을 때만 입 높이를 올림(rimLift)
    private var rimLift: Float = 0, bowlDeep: Float = 0, crouchMin: Float = 0, crouchCap: Float = DogAnimator.crouchMax
    private func clearBowl(_ b: Prop, _ bc: SIMD2<Float>, _ room: Float, _ dt: Float) -> Float {
        let w = Dog.bowlWall(b)
        let m = entity.transformMatrix(relativeTo: entity.parent)
        var slack: Float = 0.05, need: Float = -0.01, touch = false
        anim.D.eachGround(skin.R, skin.T, skin.S) { q, head in
            let p = m * SIMD4<Float>(q.x, q.y, q.z, 1)
            let h = p.y - b.pos.y
            if h >= w.top + 0.001 { return }
            let d = simd_distance(SIMD2<Float>(p.x, p.z), bc)
            if !head { slack = min(slack, d - w.out); return }
            let inn = w.inner(h) - 0.003
            if d > inn && d < w.out + 0.001 { touch = true; need = max(need, w.top + 0.001 - h) }
            else if d <= inn { need = max(need, 0.007 - h) }                       // 그릇 바닥 밑으로는 안 들어감
        }
        let deepMax: Float = b.base == "fountain" ? 0.015 : 0.03
        bowlDeep = max(0, min(deepMax, bowlDeep + (touch ? 0.03 : -0.01) * dt))
        let stuck = bowlDeep > deepMax - 0.001 || min(slack, room) < 0.002
        let gap = lipY - (b.pos.y + b.contentY)
        crouchMin = max(0, min(0.6, crouchMin + (touch && stuck && gap > 0.001 ? 0.6 : gap < -0.003 ? -0.6 : -0.05) * dt))
        // 가슴도 턱도 닿으면(더 낮추면 가슴이 앞으로 나와 몸이 밀려나고 입이 다시 벽에 걸려 들었다 내렸다 함) 낮춤을 조금 줄여 거기서 멈춤
        crouchCap = touch && slack < 0.001 ? max(1.1, min(crouchCap, anim.crouch) - 0.3 * dt) : min(DogAnimator.crouchMax, crouchCap + 0.03 * dt)
        let up: Float = need < 0 || (stuck && (crouchMin > 0.59 || gap < 0.001 || !touch)) ? need : 0
        rimLift = max(0, min(0.06, rimLift + max(-0.03, min(0.08, up * 6)) * dt))
        return slack
    }
    /// 그릇 벽: 바깥 반지름·테두리 높이·그 높이의 안쪽 반지름
    static func bowlWall(_ b: Prop) -> (out: Float, top: Float, inner: (Float) -> Float) {
        b.base == "fountain" ? (0.120, 0.060, Prop.fountainR) : (0.080, 0.046, Prop.bowlR)
    }
    private func mealAway(_ b: Prop, _ bc: SIMD2<Float>) -> Bool {
        if b.heldBy == nil && Feed.reaches(simd_distance(xz, bc), stand: feedRim(b)) { return false }
        noteMeal()
        anim.stop()
        if b.heldBy != nil { begin(.idle, for: 2) } else { phase = 0; apSpot = nil }
        return true
    }
    /// 0.14.48 기록 (돌봄·배변 칸): 누가 어느 그릇에서 얼마나 먹고 마셨는지 — 줄어든 그릇이 마신 그릇인지 다음 기록에서 바로 보이게
    private func noteMeal() {
        guard let m = mealFrom else { return }
        mealFrom = nil
        guard m.fill - m.b.fill > 0.02 else { return }
        let what = m.b.base == "fountain" ? "물 · 흐르는 물그릇" : (m.b.base == "bowl_water" ? (s.own("bowl_water", pid) === m.b ? "물 · 제 물그릇" : "물 · 다른 물그릇") : "밥 · 제 밥그릇")
        s.noteCare(String(format: "%@ · %@ %ld%% → %ld%%", pet.name, what, Int((m.fill * 100).rounded()), Int((m.b.fill * 100).rounded())))
    }

    // MARK: 배변
    /// 실수로 볼일 볼 바닥 (0.13.91): 위가 트인 빈 바닥 중 쉬는 곳·먹는 곳(잠자리·쿠션·담요·하우스·캣타워·해먹·그릇·노즈워크) 둘레 밖.
    /// 가까운 데에 없으면 더 멀리
    private var pottyRetry = 0
    private var pottyPlan = ""
    private func accidentSpot() -> SIMD2<Float> {
        let m = 0.10 * g + 0.12
        // 0.14.81: 살림이 있는 구역 안에서 (장난감을 따라 복도 끝에 가 있던 팸이 거기 누면 사람이 못 보고 남음)
        let ok = { (q: SIMD2<Float>) -> Bool in self.s.pottyOK(q, margin: m) && self.s.nearHome(q) }
        for k in 0..<8 {
            let r = s.room.nav.randomSpot(near: xz, rMin: 0.4, rMax: k < 4 ? 1.6 : 3.0) ?? xz
            if let q = s.clearSpot(near: r, half: 0.08, within: 0.8, also: ok) { return q }
        }
        // 0.14.1: 마지막에도 쉬는 곳·먹는 곳 둘레 밖에서 고름 (전엔 여기서 둘레 검사 없이 골라, 담요·쿠션 위가 볼일 자리가 되기도 했음)
        if let q = s.pottySpot(near: xz, margin: m, maxR: 3) { return q }
        // 0.14.65: 여기서도 둘레를 안 보고 고르던 마지막 줄을 없앰 — 더 멀리 찾고, 없으면 지금 자리 (쉬는 곳 곁이면 볼일을 시작하지 않고,
        // 흔적은 어떤 경우에도 PlaySession.messPlace 가 쉬는 곳 밖에 놓음)
        return s.pottySpot(near: xz, margin: m, maxR: 8) ?? xz
    }
    /// 볼일 볼 엉덩이 자리 (몸 가운데에서 뒤로 10cm × 크기)
    private var pottyRear: SIMD2<Float> { SIMD2<Float>(pos.x - fwd.x * 0.10 * g, pos.z - fwd.z * 0.10 * g) }
    /// 다다른 자리가 쉬는 곳·먹는 곳 위·곁일 때 (0.14.1): 다시 고르고(여섯 번까지, 넷째부터는 지금 자리에서 가장 가까운 괜찮은 바닥),
    /// 그래도 안 되면 거기서 보지 않고 잠깐 참음 (false = 이번엔 볼일을 보지 않음).
    /// 전엔 세 번 다시 고르고 나면 그 자리에 그냥 봤음 — 0.13.98 의 '3.5초 못 다가감' 뒤로 걸음이 자주 중간에 끊겨(-1) 세 번이 금방 차서,
    /// 담요·쿠션 곁에서 끊긴 걸음이 그대로 그 위 볼일이 됐음
    private func pottyRepick() -> Bool {
        if pottyRetry < 6 {
            pottyRetry += 1; target = nil
            let m = 0.10 * g + 0.12
            spot = pottyRetry > 3 ? (s.pottySpot(near: xz, margin: m) ?? accidentSpot()) : accidentSpot()
            phase = 1
            return true
        }
        dbg("볼일: 쉬는 곳 곁이라 참음")
        stopMoving()
        anim.stop()
        begin(.idle, for: 4)
        return false
    }
    /// 0.14.48 (400 기록: 도카·스타가 바닥에 봄): 쓸 수 있는 패드·화장실이 있는데 길이 막혀 못 갔으면 바로 바닥에 보지 않고 참았다가 25초 뒤 다시 —
    /// 네 번 못 가거나 더 못 참으면(게이지 4% 아래) 바닥. 켠 직후 방을 아직 덜 훑었거나 다른 팸·물건에 잠깐 막힌 때가 많았음.
    /// 전엔 한 번 막히면 그 자리에서 봤음 (고양이는 0.1초 사이에 네 쪽을 다 '못 감'으로 침)
    /// 0.14.66 기록만: 길이 없을 때 여유·다른 팸 둘레를 바꾸면 걸어서 닿는 칸이 몇인지 — 무엇이 막았는지(물건 사이가 좁음 · 곁의 팸 · 방 칸) 가림
    private func noWayNote() -> String {
        let nav = s.room.nav
        guard nav.ready, !nav.open else { return "" }
        let keep = nav.extra, me = xz
        defer { nav.extra = keep }
        func cells(_ pad: Float?, _ pack: Bool) -> Int {
            var ex: [(c: SIMD2<Float>, r: Float)] = []
            if let pad {
                for e in s.navTight(pad) {
                    let r: Float = min(e.r, max(0, simd_distance(me, e.c) - 0.04))
                    ex.append((c: e.c, r: r))
                }
            }
            if pack { ex += packTight() }
            nav.extra = ex
            return nav.flood(from: me).count
        }
        let low = Fit.tightPads(petBody).last ?? Fit.navPad
        return String(format: " · 닿는 칸 14cm %d · %.1fcm %d · 팸 빼고 %d · 물건도 빼고 %d", cells(Fit.navPad, true), low * 100, cells(low, true), cells(low, false), cells(nil, false))
    }
    /// 0.14.81 (형선님 439 기록: 쿤스 네 번 못 가고 바닥): 가려야 하는 팸(훈련 90% 넘음·400일 넘은 강아지·석 달 넘은 고양이)은 못 간 번 수로 포기하지 않고
    /// 더 못 참을 때(게이지 4%, 다 큰 팸 약 한 시간)까지 길이 트이기를 기다림. 실제 강아지·고양이도 길이 막혔다고 2분 만에 바닥에 누지 않음.
    /// 그날은 패드가 벽과 가구 사이 폭 50cm 막다른 자리에 있고 사람이 그 입구에 앉아 있어 길이 없었음 (방 칸 기록으로 계산해 확인)
    private func pottyHold(_ why: String) -> Bool {
        let person = personInWay()
        pottyMiss += 1
        let trained = cat ? age > 90 : (pet.train >= 0.9 || age > 400)
        guard trained || pottyMiss < 4, pet.potty > 0.04 else { return false }
        pottyHoldUntil = s.now + (pottyMiss < 4 ? 25 : 60)
        if pottyMiss <= 4 || pottyMiss % 10 == 0 {
            s.noteCare("\(pet.name) · \(cat ? "화장실" : "패드")까지 못 감(\(why)\(person ? " · 사람이 길목에 있음" : "")) → 참았다 다시 (\(pottyMiss)번째)\(why.contains("길없음") ? noWayNote() : "")")
        }
        target = nil
        stopMoving()
        begin(.idle, for: 3)
        return true
    }
    /// 볼일 볼 자리까지 길이 내 몸 때문에 막혔는지: 내 몸을 빼면 그 자리까지 길이 이어지는데 넣으면 안 이어짐
    private func personInWay() -> Bool {
        if travWhy == "사람에 막힘" { return true }
        let nav = s.room.nav
        guard nav.ready, !nav.open, !nav.body.isEmpty else { return false }
        func gap() -> Float { nav.path(from: xz, to: spot)?.last.map { simd_distance($0, spot) } ?? 9 }
        let with = gap(), bd = nav.body
        nav.body = []
        defer { nav.body = bd }
        return with > 0.2 && gap() < 0.15
    }
    /// 엉덩이가 패드 위인지 — 흔적이 놓이는 자리가 패드 네모(가장자리 2cm 안쪽) 안이거나, 예전처럼 몸 가운데가 패드 가운데 24cm 안 (0.14.81:
    /// 전엔 몸 가운데만 봐, 패드 끝에 앉아 엉덩이는 패드 위인 도카가 '30cm 벗어남'으로 바닥에 본 것이 됐음)
    private func onPad(_ pad: Prop) -> Bool {
        if simd_distance(SIMD2<Float>(pad.pos.x, pad.pos.z), xz) < 0.24 { return true }
        let l = pad.entity.convert(position: SIMD3<Float>(pottyRear.x, pad.pos.y, pottyRear.y), from: nil)
        return abs(l.x) < 0.21 && abs(l.z) < 0.15
    }
    /// 급해서 하던 쉼을 그만둘 때 (참는 동안엔 그대로 쉼 — 0.14.81)
    private var needGo: Bool { pet.potty < 0.25 && s.now > pottyHoldUntil }
    private func pottyStep(_ dt: Float) {
        if cat { pottyCatStep(dt); return }
        let now = s.now
        switch phase {
        case 0:
            // 패드를 아는 만큼(배변 훈련) 패드로, 아니면 가까운 구석으로
            // 0.13.72: 숨겨진 패드(가상 산책·탐험 중 집 물건을 숨긴 동안)는 쓰지 않음 — 전엔 보이지 않는 패드 자리에 가서 싸서
            // 갈아 끼운 지 얼마 안 된 패드가 쓴 적도 없이 '3번 다 썼어요'가 됐음
            // 0.13.91: 물어뜯긴 패드는 쓰지 않음 (흡수가 안 됨 — 갈아 줄 때까지)
            let pad = s.prop("pad").flatMap { $0.entity.isEnabled && !s.hiddenForWalk && s.home.padTears == 0 ? $0 : nil }
            // 0.14.27 돌봄 기록: 패드로 갈지 정한 까닭 (형선님 6번 '강아지가 패드를 한 번도 안 쓰고 바닥 세 군데')
            let padP = age > 400 ? 1 : 0.25 + 0.75 * pet.train
            if pad == nil {
                pottyPlan = s.prop("pad") == nil ? "패드 없음" : (s.home.padTears > 0 ? "패드 뜯김" : "패드 숨김")
            } else { pottyPlan = String(format: "패드 갈 확률 %ld%% (훈련 %ld%%%@)", Int(padP * 100), Int(pet.train * 100), age > 400 ? ", 400일 넘음" : "") }
            // 배변 훈련(pet.train)만큼 패드로: 처음엔 25%, 패드에서 쌀 때마다 훈련 +0.06, 400일 넘으면 늘 패드 (사용자 확인: 원래대로)
            if let pad, Float.random(in: 0...1, using: &Rng.g) < padP {
                // 0.13.9: 패드 가운데에 엉덩이가 오게 — 들어온 쪽으로 몸 반 길이만큼 앞에 서서 바깥을 보고 앉음
                // (전엔 가장자리에서 안쪽을 보고 앉아, 흔적이 앞쪽 가운데에 남아 어색했음)
                let c = SIMD2<Float>(pad.pos.x, pad.pos.z)
                var out = xz - c
                out = simd_length(out) > 0.01 ? simd_normalize(out) : SIMD2<Float>(0, 1)
                // 0.14.81: 그쪽에 서면 내 몸(앉은 다리)에 걸리면 돌려 가며 안 걸리는 쪽으로 — 패드 한쪽을 다리가 덮고 있어도 다른 쪽으로 앉음
                let off: Float = 0.10 * g
                for a: Float in [0, 0.5, -0.5, 1, -1, 1.6, -1.6, 2.4, -2.4, .pi] {
                    let o = SIMD2<Float>(out.x * cos(a) - out.y * sin(a), out.x * sin(a) + out.y * cos(a))
                    if s.userDepth(c + o * off, 0.06 * g) < 0, s.userDepth(c + o * (off + 0.16 * g), 0.05 * g) < 0, s.userDepth(c, 0.05 * g) < 0 { out = o; break }
                }
                padOut = out
                spot = c + out * (0.10 * g); target = pad
            } else {
                target = nil
                // 위가 트인 빈 바닥 (가구 밑에 싸서 보이지 않았음) · 쉬는 곳·먹는 곳 둘레는 피함 (0.13.91)
                spot = accidentSpot()
            }
            pottyRetry = 0
            phase = 1
        case 1:
            var r = travel(dt, to: spot, reach: target != nil ? 0.05 : 0.09, fast: 1)
            if r == 0 { return }
            // 0.14.48: '도착'이라 해도 패드 위가 아니면 못 간 것 (전엔 패드 밖에서 패드에 온 줄 알고 봐, 까닭도 안 적힘 — 400 기록 도카)
            if r == 1, let pad = target, simd_distance(SIMD2<Float>(pad.pos.x, pad.pos.z), xz) >= 0.24 { r = -1; travWhy = "못 미침" }
            if target != nil && r != 1 {
                if pottyHold(travWhy) { return }
                pottyPlan += " · 패드까지 못 감(\(travWhy)\(personInWay() ? " · 사람이 길목에 있음" : ""))"
                target = nil                // 0.14.81: 패드에 못 갔으면 바닥 볼일 — 전엔 패드를 쥔 채라 기록이 '패드에 앉았다가 309cm 벗어남'으로 틀리게 남았음
            }
            // 다다른 곳이 쉬는 곳·먹는 곳 위·곁이면(길이 막혀 못 미침 등) 다른 빈 바닥으로 다시 (세 번까지)
            if !(target != nil && r == 1), !s.pottyOK(pottyRear, margin: 0.04) { _ = pottyRepick(); return }
            anim.play("sniff_ground", then: "stand")
            fx("sniff", gain: -22)
            phase = target != nil && r == 1 ? 5 : 2; until = now + 1.6
        case 5:
            // 패드 위: 냄새를 맡고 나서 바깥쪽으로 돌아섬 (엉덩이가 가운데)
            if anim.busy { return }
            let o = SIMD3<Float>(pos.x + padOut.x, pos.y, pos.z + padOut.y)
            if face(o, dt, rate: 2.5) { phase = 2; until = now + 0.4 }
        case 2:
            if now < until { return }
            // 0.14.1: 냄새 맡는 동안 밀려 쉬는 곳 위로 올라갔으면 다시 고름
            if target == nil, !s.pottyOK(pottyRear, margin: 0.02) { anim.stop(); _ = pottyRepick(); return }
            // 0.14.81: 냄새 맡고 돌아서는 사이 밀려 엉덩이가 패드 밖이면 다시 올라감 (세 번까지)
            if let pad = target, !onPad(pad), pottyRetry < 3 { pottyRetry += 1; anim.stop(); phase = 1; return }
            let poop = needPoop
            let clip = poop ? "poop" : ((pet.male && age > 240) ? "pee_leg" : "pee_squat")
            anim.hold(clip)
            let shown = anim.current == clip || anim.current.hasSuffix(">" + clip)
            tallyUp(shown ? "potty_clip" : "potty_noclip")
            if !shown { dbg("볼일 동작 \(clip): 물건·벽에 닿아 못 함") }
            if !poop { fx("pee", gain: -20) }
            phase = 3; until = now + (poop ? 5 : 3.2)
        case 3:
            if now < until { return }
            anim.stop()
            var p = pet
            let poop = needPoop
            let back: SIMD3<Float> = pos - fwd * (0.10 * g)
            if let pad = target, pad.entity.isEnabled, !s.hiddenForWalk, onPad(pad) {
                p.train = min(1, p.train + 0.06)
                dbg(poop ? "패드에 똥" : "패드에 쉬 (남은 \(max(0, s.home.padUses - 1))번)")
                if poop { s.addMess("poop", at: back, by: pid) }
                else {
                    pad.fill = min(1, pad.fill + 0.34)
                    // 0.13.46: 집 공용 패드 횟수에 바로 셈 (전엔 이 팸 사본에만 줄여, 다시 불러올 때 집 기록이 옛 값이라 패드 상태가 틀어졌음)
                    s.home.padUses = max(0, s.home.padUses - 1); p.padUses = s.home.padUses
                    if pad.fill >= 0.99 { s.padFull(pad) }
                }
            } else {
                s.addMess(poop ? "poop" : "pee", at: back, by: pid)
                p.clean = max(0, p.clean - 0.03)
            }
            let onPad = target.map { self.onPad($0) } ?? false
            if !onPad, let t = target { pottyPlan += String(format: " · 패드에 앉았다가 %.0fcm 벗어남", simd_distance(SIMD2<Float>(t.pos.x, t.pos.z), xz) * 100) }      // 0.14.66 까닭이 비던 것 (12/26 깨몽)
            s.noteCare("\(pet.name) · \(poop ? "똥" : "쉬") · \(onPad ? "패드" : "바닥") · \(pottyPlan)")
            pottyMiss = 0
            if poop { needPoop = false; p.potty = max(p.potty, 0.6) } else { p.potty = 1 }
            pet = p
            phase = 4
            if !baby && Float.random(in: 0...1, using: &Rng.g) < 0.5 { anim.play("kick_back", then: "stand"); fx("scratch", gain: -20) }
            until = now + 1.4
        default:
            if now > until { begin(.idle, for: 1) }
        }
    }

    // MARK: 반기기
    private func greetStep(_ dt: Float) {
        if cat { greetCatStep(dt); return }
        let u = SIMD2<Float>(s.userPos.x, s.userPos.z)
        switch phase {
        case 0:
            // 먼저 알아채고(귀 쫑긋·돌아봄) 종종걸음으로 옴 — 0.10.6 까지: 나오자마자 달리기(초당 3.4m)로 날아오듯 왔음
            // 0.13.55: 알아채는 때가 팸마다 다름(0.5~2.6초) · 코카는 달려옴, 말티즈는 종종걸음 — 전엔 모두 같은 때 같은 걸음으로 왔음
            let notice = 0.5 + 2.1 * Float(nature)
            if actT < notice { if actT < 0.05 { anim.overlay("ear_perk") }; _ = face(s.userPos, dt); return }
            let r = travel(dt, to: u, reach: by(breed.romp, 0.45, 0.6) + 0.2 * g + 0.15 * Float(nature), fast: romps && stage != .senior ? 2 : 1)
            if r == -1 { begin(.idle, for: 1); return }
            if r == 1 {
                phase = 1; until = s.now + Double.random(in: 3.5...6.5, using: &Rng.g) * tempo
                greetStyle = romps ? (Bool.random(using: &Rng.g) ? 0 : 2) : (Bool.random(using: &Rng.g) ? 1 : 3)
                if Float.random(in: 0...1, using: &Rng.g) < 0.5 + 0.5 * breed.bark { bark() } else { say(age < 56 ? "yip" : "whimper", gain: -14, head: "bark") }
            }
        default:
            _ = face(s.userPos, dt, rate: 5)
            // 반기는 모습도 품종마다: 코카 = 뛰어오르기·빙글 돌기, 말티즈 = 앉아 꼬리 흔들기·몸 흔들기 (노견·아기는 몸 흔들기)
            if !anim.busy && (anim.posture == "stand" || anim.posture == "sit") {
                if stage == .senior || age < 60 { anim.hold("wiggle") }
                else {
                    switch greetStyle {
                    case 0: if anim.posture == "stand" { anim.hold(pet.bond > 0.4 ? "greet_jump" : "wiggle") }
                    case 2: if anim.posture == "stand" { anim.play(Bool.random(using: &Rng.g) ? "spin_l" : "spin_r", then: "stand"); greetStyle = 0 }
                    case 1: if anim.posture != "sit" { anim.setPosture("sit") } else { anim.overlay("tilt_lr"); greetStyle = 4 }
                    case 4: break                                                    // 앉아서 꼬리만
                    default: if anim.posture == "stand" { anim.hold("wiggle") }
                    }
                }
            }
            if s.now > until {
                anim.stop()
                begin(.idle, for: 1)
            }
        }
    }

    // MARK: 장난감
    private func fetchStep(_ dt: Float) {
        guard let t = target, s.props.contains(where: { $0 === t }) else { begin(.idle, for: 1); return }
        switch phase {
        case 0:
            if t.heldBy != nil { begin(.idle, for: 1); return }
            if t.inMouth && carry !== t { begin(.idle, for: 1.5); anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "ear_perk"); return }   // 다른 팸이 먼저 묾
            let tp = SIMD2<Float>(t.pos.x, t.pos.z)
            // 0.13.65: 던진 직후·날아가는 동안(구르는 중 포함)은 '닿을 수 없음'으로 보지 않음 — 놓는 순간 장난감은 아직 내 손(몸 둘레) 안이라
            // 첫 화면에 '못 감'으로 그만두고 그 장난감을 20초 동안 쳐다보지도 않았음 (던져도 거의 반응이 없던 까닭)
            let flying = s.now - t.thrownAt < 2.0 || simd_length(t.velocity) > 0.3 || t.pos.y > (s.room.floorY ?? pos.y) + 0.15
            // 0.14.11: 다가가는 거리는 혼자 놀 때(toyStep)와 같게 16cm + 10cm × 크기 — 전엔 10cm + 8cm × 크기라, 몸(충돌 상자 앞끝이 몸 가운데
            // 앞 15cm × 크기 남짓)이 공을 밀어 공이 그 거리 안으로 들어오지 않았음: 공이 굴러 멀어지고 팸은 20cm 앞에서 따라가다 14초에 그만둠
            // (시뮬레이션 fetch: 12번 던져 0번 물어 옴). 입 맞추기는 물기(pickApproach)가 함
            let near: Float = 0.16 + 0.1 * g
            let r = travel(dt, to: tp, reach: near, fast: 2)
            // 걷기가 '가는 중'으로 섰어도(다른 팸 비켜 기다림·제자리 돌기·동작 중) 거의 멈춘 장난감이 이미 그 거리 안팎이면 바로 물기로
            let close = r == 0 && simd_length(t.velocity) < 0.3 && t.pos.y - pos.y < 0.3 && simd_distance(tp, xz) <= near + 0.06
            if flying && actT < 14 && !close {
                if r == -1 { _ = face(t.pos, dt, rate: 4); return }      // 날아가는 동안 길이 아직 안 나오면 그쪽을 보며 기다림 (그만두지 않음)
                if r == 1 && simd_length(t.velocity) > 0.3 { return }
            }
            else if r == -1 || actT > 14 || !canReach(t) || (r == 1 && simd_distance(tp, xz) > 0.30 + 0.08 * g) {
                // 시뮬레이션 기록: 왜 그만뒀는지 (앱에선 simLog 가 없어 아무것도 안 함)
                s.simLog?.append(String(format: "%@ 물어 오기 그만둠: 걷기 %ld %@ · %.1f초 · 닿음 %@ · 공까지 %.2f", pet.name, r, travWhy, actT, canReach(t) ? "예" : "아니오", simd_distance(tp, xz)))
                if r != -1 && actT <= 14 { markUnreachable(t, until: s.now + 20) }
                begin(.idle, for: 2); anim.overlay("confused"); return
            }
            if (r == 1 || close) && simd_length(t.velocity) < 1.2 && t.pos.y - pos.y < 0.3 {
                // 0.14.9: 고양이는 던져 준 캣닢 쿠션을 물어 나르지 않음 — 다가가서 캣닢 쿠션 놀이로 (전엔 물고 다른 곳으로 가져감)
                if cat && t.base == "catnip" { nipPhase = 0; begin(.scratch); return }
                if r == 1 && !face(t.pos, dt, rate: 5) { return }
                dbg("장난감 앞 — 물기")
                pickUp(t)
                phase = 5; until = s.now + 1.2
            }
        case 5:
            // 고개 숙여 무는 중
            if carry != nil {
                pet.fun = min(1, pet.fun + 0.12)
                pet.energy = max(0, pet.energy - 0.02)
                // 유대가 깊을수록 물어 옴, 아니면 물고 달아나 흔듦
                // 0.14.31 (형선님 8번 '가져오는 경우가 거의 없어'): 강아지가 물어 오는 확률을 올림 — 친함 0.6 에서 코카 84%→90%, 말티즈 63%→72%
                phase = Float.random(in: 0...1, using: &Rng.g) < (cat ? 0.12 + 0.3 * pet.bond : by(breed.retrieve, 0.7 + 0.3 * pet.bond, 0.45 + 0.45 * pet.bond)) ? 1 : 3      // 0.13.67: 코카는 물어 옴이 본능
                s.simLog?.append("\(pet.name) 물었음 → \(phase == 1 ? "가져옴" : "물고 놂")")      // 0.14.11 (28) 시뮬레이션 기록만
                until = s.now + 4
                // 고양이: 물어 오지 않으면 잡은 것을 물고 조금 떨어진 곳으로 가져가 내려놓음 (사냥감을 옮기듯)
                if cat && phase == 3, let q = s.room.nav.randomSpot(near: xz, rMin: 0.5, rMax: 1.4) { spot = q }
            } else if pickTarget != nil {
                // 0.14.11: 무는 중(다가가 입 맞추기·숙여 물기·어긋나면 고쳐 다시 물기, 8초까지)이면 기다림. 전엔 1.2초 뒤 아직 못 물었으면 다시
                // 다가가기(phase 0)로 돌아가, 숙여 무는 동작을 끊고 처음부터 다시 무는 것을 되풀이하다 14초에 그만둠 — 던진 장난감을 한 번도 못 문 까닭.
                // 혼자 놀 때(toyStep)는 무는 동안 3~6초를 기다려 물었음
            } else if s.now > until {
                if !canReach(t) { begin(.idle, for: 2); anim.overlay("confused"); return }
                phase = 0
            }
        case 1:
            let u = SIMD2<Float>(s.userPos.x, s.userPos.z)
            let r = travel(dt, to: u, reach: 0.55 + 0.2 * g, fast: 1)
            if r == 1 {
                if !face(s.userPos, dt, rate: 4) { return }
                fetchDelivered()
            } else if r == -1 {
                // 0.14.31 (형선님 8번 '물다가 다시 놓음'): 오는 길이 막히면(-1) 그 자리에 내려놓고 '가져옴'으로 셌음 — 기록 12/19 22:38 도카가
                // 내게서 137cm 앞에서 내려놓음. 이제 가까우면(1.3m) 거기서 내려놓고 조르고, 멀면 내 곁 빈 바닥으로 한 번 더 가 봄
                let du = simd_distance(xz, u)
                s.simLog?.append(String(format: "%@ 가져오다 길 막힘: %@ · 내게서 %.2fm", pet.name, travWhy, du))
                if du < 1.3 { fetchDelivered() }
                else if let q = s.room.nav.randomSpot(near: u, rMin: 0.5, rMax: 1.0) { spot = q; phase = 6; actT = 0 }
                else { putDown(); begin(.idle, for: 2) }
            }
        case 6:
            // 내 곁 빈 바닥으로 다시 (0.14.31)
            let u = SIMD2<Float>(s.userPos.x, s.userPos.z)
            let r = travel(dt, to: spot, reach: 0.15, fast: 1)
            if r != 0 || actT > 8 {
                if simd_distance(xz, u) < 1.5 { _ = face(s.userPos, dt, rate: 4); fetchDelivered() }
                else { s.simLog?.append("\(pet.name) 가져오기 못 함 (길 막힘 두 번)"); putDown(); begin(.idle, for: 2) }
            }
        case 2:
            _ = face(s.userPos, dt)
            // 0.13.78: 조르는 짖음은 내려놓은 뒤 한 번만. 전엔 나를 따라 제자리 돌 때마다(pivot 걸음이 bow_wiggle 을 끊음) 다시 bow_wiggle + 50% 짖음이라
            // 0.3초마다 짖어 '이상한 깽깽 소리'로 들렸음(테스트 표시: 도카 fetch 2 · 도는 중 · 소리 bark/bark_double 연달아). 도는 동안엔 다시 잡지 않음
            if carry == nil && !anim.busy && !anim.moving && !turning && anim.current != "bow_wiggle" && s.now < until - 1 {
                anim.hold("bow_wiggle")
                if !begBarked { begBarked = true; if Bool.random(using: &Rng.g) { bark() } }
            }
            if s.now > until { anim.stop(); anim.setPosture("stand"); begin(.idle, for: 1) }
        default:
            if cat {
                if carry == nil { begin(.idle, for: 1); return }
                if travel(dt, to: spot, reach: 0.12, fast: 0) != 0 || s.now > until { putDown(); begin(.idle, for: 2) }
                return
            }
            if anim.posture == "stand" && !anim.busy { anim.hold("shake_toy") }
            if s.now > until { anim.stop(); dropCarry(); anim.overlay(nil); begin(.idle, for: 1) }
        }
    }

    /// 물어 온 장난감을 내 곁에 내려놓고 놀자고 조름 (0.14.31 — 걷기가 막혀 멀리서 내려놓은 것은 세지 않음)
    private func fetchDelivered() {
        putDown()
        s.simFetched += 1
        pet.bond = min(1, pet.bond + 0.004)
        phase = 2; until = s.now + 4.5; begBarked = false
    }

    /// 장난감 덮치기가 나갈 거리·쪽 (0.14.9): 입(몸 가운데에서 0.185 × 크기 앞)이 장난감 가장자리에 닿는 데까지만.
    /// 전엔 강아지 장난감 놀이의 덮치기가 정하지 않아 늘 몸 길이 반(12cm × 크기)을 나가, 이미 곁(16cm + 10cm × 크기)에 선 몸이
    /// 공을 넘어가 공이 앞다리 사이·가슴 밑에 들어갔고, 그 뒤 물려고 자리를 맞추다 멈춰 공이 없는 것처럼 보였음 (영상: 도카 toy 1 pounce → fetch 5)
    private func aimPounce(at t: Prop) {
        let v = SIMD2<Float>(t.pos.x, t.pos.z) - xz
        pounceDir = simd_length(v) > 1e-3 ? v : SIMD2<Float>(fwd.x, fwd.z)
        pounceDist = min(max(0, simd_length(v) - (petBody.mouth + t.radius)), 0.55 * g + 0.1)
    }

    private func toyStep(_ dt: Float) {
        guard let t = target, s.props.contains(where: { $0 === t }), t.heldBy == nil else { begin(.idle, for: 1); return }
        if cat { toyCatStep(dt, t); return }
        switch phase {
        case 0:
            let r = travel(dt, to: SIMD2<Float>(t.pos.x, t.pos.z), reach: 0.16 + 0.1 * g, fast: 1)
            if r == -1 || !canReach(t) || (r == 1 && simd_distance(SIMD2<Float>(t.pos.x, t.pos.z), xz) > 0.3 + 0.1 * g) {
                // 못 닿음(내 몸에 막혀 '도착'으로 끝남 등) → 그만둠. 0.12.8: 여기서 다가가기 → 멀다 → 다시 다가가기를 끝없이 되풀이했음(영상 1)
                // 0.14.31 (형선님 12/20 8번, 기록 'idle 0→toy 0 8번/60초'): 길을 못 찾아(-1) 그만둔 장난감도 20초 동안 다시 고르지 않음 —
                // 전엔 길 실패만 표시하지 않아 같은 장난감을 곧장 다시 골라 다가가다 그만두기를 되풀이했음('가서 쳐다보다 딴 데로')
                markUnreachable(t, until: s.now + 20)
                if r == -1 { markNoWay(t) }
                s.simLog?.append(String(format: "%@ 장난감 그만둠: 걷기 %ld %@ · 닿음 %@", pet.name, r, travWhy, canReach(t) ? "예" : "아니오"))
                begin(.idle, for: 2); return
            }
            if r == 1 {
                phase = 1
                if stage != .senior && Float.random(in: 0...1, using: &Rng.g) < (Dog.freeUse ? 0.15 + 0.6 * pet.energy : 0.6) { aimPounce(at: t); anim.play("pounce", then: "stand") }
                until = s.now + 0.9
            }
        case 1:
            _ = face(t.pos, dt)
            if s.now < until { return }
            if simd_distance(SIMD2<Float>(t.pos.x, t.pos.z), xz) > 0.3 + 0.1 * g { phase = 0; return }
            // 장난감마다 그 물건다운 놀이 (0.10.3):
            // 공 = 코·앞발로 툭 쳐서 굴리고 쫓아감, 로프 = 물고 머리를 세게 흔들며 으르렁,
            // 삑삑이 = 엎드려 씹으며 계속 삑삑 / 물고 흔들며 삑삑, 씹는 뼈 = 앞발로 붙잡고 오래 씹음, 블랭키씨 = 잠자리로 물고 가 껴안음
            // 0.14.31: 공을 코·앞발로 치는 것은 두 번까지, 물어 오기를 좋아할수록 덜 침 (코카 35% · 말티즈 55%) — 전엔 세 번까지 65% 라
            // 공은 거의 늘 굴리기만 하고 물거나 가져오는 데까지 가지 못했음 (형선님 8번 '물다가 다시 놓고 가져오는 경우가 거의 없음')
            if t.base == "ball" && ballNudges < 2 && Float.random(in: 0...1, using: &Rng.g) < by(breed.retrieve, 0.35, 0.55) {
                ballNudges += 1
                let clip = Bool.random(using: &Rng.g) ? "paw_at" : "pounce"
                if clip == "pounce" { aimPounce(at: t) }
                anim.play(clip, then: "stand")
                var d = t.pos - pos; d.y = 0
                let dir = simd_length(d) > 1e-3 ? simd_normalize(d) : fwd
                let side = SIMD3<Float>(-dir.z, 0, dir.x) * Float.random(in: -0.35...0.35, using: &Rng.g)
                t.setVelocity(simd_normalize(dir + side) * Float.random(in: 0.7...1.5, using: &Rng.g) + SIMD3<Float>(0, 0.25, 0))
                fx("bounce", gain: -20)
                pet.fun = min(1, pet.fun + 0.04)
                phase = 0; until = s.now + 0.6
                return
            }
            ballNudges = 0
            let chewy = t.base == "chewbone" || t.base == "blanky" || t.base == "squeak"
            let calm: Float = Dog.freeUse ? 0.35 * (0.6 - pet.energy) : 0          // 0.14.89 고단하면 엎드려 씹고, 기운차면 물고 뜀
            let chewP: Float = (t.base == "chewbone" ? 0.85 : (t.base == "squeak" ? 0.45 : 0.6)) + calm
            if bringToUser && stage != .senior {
                // 물어 와서 사람 발치에 내려놓고 놀자고 조름 (던져 주면 쫓아감)
                bringToUser = false
                pickUp(t)
                target = t
                act = .fetch; phase = 5; until = s.now + 1.2
                pet.bond = min(1, pet.bond + 0.002)
                return
            }
            if t.base == "blanky" && Float.random(in: 0...1, using: &Rng.g) < (Dog.freeUse ? 0.25 + 0.6 * (1 - pet.energy) : 0.55), let bed = s.bed(pid), simd_distance(bed.pos, t.pos) > 0.25 {
                // 애착 인형: 물고 잠자리로 가서 껴안고 엎드림
                pickUp(t)
                spot = SIMD2<Float>(bed.pos.x, bed.pos.z)
                phase = 4
                pet.fun = min(1, pet.fun + 0.06)
                return
            }
            if chewy && Float.random(in: 0...1, using: &Rng.g) < chewP {
                if t.base == "blanky" {
                    // 인형: 곁에 엎드려 껴안고 핥기
                    anim.setPosture("down")
                    anim.hold("lick_paw")
                    phase = 3; until = s.now + Double.random(in: 8...18, using: &Rng.g)
                } else {
                    // 씹는 뼈·삑삑이: 다가가 입으로 물어 든 뒤 엎드려 앞발 사이에 두고 씹음 (0.10.13: 바닥에 둔 채 떨어진 곳에서 허공을 씹었음)
                    pickUp(t)
                    phase = 7; until = s.now + 6
                }
                nextVoice = s.now + 0.6
            } else {
                pickUp(t)
                phase = 2; until = s.now + Double.random(in: 3...6, using: &Rng.g)
                shakeIt = ((t.base == "rope" || t.base == "squeak") && (!Dog.freeUse || rnd() < 0.35 + 0.6 * pet.energy)) || (t.base == "ball" && Float.random(in: 0...1, using: &Rng.g) < 0.3)
                if !shakeIt, let q = s.room.nav.randomSpot(near: xz, rMin: 0.6, rMax: 1.8) { spot = q }
            }
            pet.fun = min(1, pet.fun + 0.08)
        case 2:
            // 0.14.13: 물기가 입이 안 닿아 끝났으면(pickTarget 비고 문 것도 없음) 바로 그만두고 이 장난감은 20초 동안 스스로 다시 고르지 않음.
            // 전엔 정한 시간(3~6초)까지 서 있다가 쉬기로 넘어가고, 쉬기에서 곧 같은 장난감을 다시 골라 '다가감 → 못 묾 → 쉼'을 되풀이했음
            // (기록 '도카 idle 0→toy 0 8번/60초'). 밥그릇 (0.14.12 (다))과 같은 20초. 다시 던져 주면 바로 잊음 (canReach)
            if carry == nil {
                if pickTarget == nil { markUnreachable(t, until: s.now + 20); begin(.idle, for: 1) }
                else if s.now > until { begin(.idle, for: 1) }       // 아직 무는 중
                return
            }
            if shakeIt {
                if !anim.busy { anim.hold("shake_toy") }

            } else if !anim.busy { _ = travel(dt, to: spot, reach: 0.15, fast: 1) }
            pet.fun = min(1, pet.fun + 0.0025 * dt)
            if s.now > until { anim.stop(); putDown(); phase = 6; until = s.now + 0.8 }
        case 6:
            if s.now > until { begin(.idle, for: 1.5) }
        case 4:
            if carry == nil && pickTarget == nil { markUnreachable(t, until: s.now + 20); begin(.idle, for: 1); return }      // 0.14.13 못 묾 (2단계와 같게)
            if carry == nil { return }
            let r = travel(dt, to: spot, reach: 0.12, fast: 0)
            if r != 0 {
                dropCarry(soft: true)
                anim.setPosture(Bool.random(using: &Rng.g) ? "down" : "curl")
                anim.hold("lick_paw")
                fx("sigh", gain: -20)
                phase = 3; until = s.now + Double.random(in: 12...30, using: &Rng.g)
            }
        case 7:
            // 물 때까지 기다렸다가 엎드려 씹기
            if carry != nil {
                anim.setPosture("down")
                anim.hold("chew")
                phase = 3; until = s.now + (t.base == "chewbone" ? Double.random(in: 15...30, using: &Rng.g) : Double.random(in: 8...18, using: &Rng.g))
            } else if pickTarget == nil || s.now > until {
                markUnreachable(t, until: s.now + 20)          // 0.14.13 못 묾 → 20초 동안 다시 안 고름 (2단계와 같게)
                begin(.idle, for: 1)
            }
        default:
            pet.fun = min(1, pet.fun + 0.003 * dt)
            if s.now > nextVoice && t.base == "squeak" { nextVoice = s.now + Double.random(in: 0.7...2.2, using: &Rng.g); anim.overlay("squeak_bite") }
            if s.now > until { anim.stop(); if carry != nil { dropCarry(soft: true) }; begin(.idle, for: 2) }
        }
    }

    /// 곁에 장난감을 내려놓음: 다가와 냄새 맡고 놀기 (갓난 강아지는 인형 곁으로 꼬물꼬물)
    func noticed(_ p: Prop) {
        guard act != .sleep, act != .held, act != .potty, act != .eat, act != .nurse, simd_distance(p.pos, pos) < 2.5 else { return }
        if baby {
            if p.base == "blanky" && age >= 7 { spot = SIMD2<Float>(p.pos.x, p.pos.z); begin(.wander); say("mewl", gain: -18) }
            return
        }
        guard act == .idle || act == .wander || act == .watch || act == .ask || act == .come, canReach(p) else { return }
        anim.overlay("ear_perk")
        target = p
        ballNudges = 0; begin(.toy)
        if !cat && Float.random(in: 0...1, using: &Rng.g) < 0.35 { bark() }
    }

    /// 물고 당기기 (0.12.7 다시 씀): 입이 장난감의 '손에서 먼 끝'(bitePoint)에 닿게 몸을 세우고, 장난감이 움직이면 발을 디뎌 따라감.
    /// · 다가가기: 당기는 자세에서 입이 물 자리에 오는 몸 자리(물 자리 − 바라보는 쪽 × 입까지 거리)로 걸어감
    /// · 문 동안: 장난감이 멀어지면 걸어서(빠르면 종종걸음) 끌려오고, 밀려오면 뒷걸음, 옆으로 돌아가면 제자리 돌기 걸음 —
    ///   몸은 그 걸음의 빠르기만큼만 옮김. 걸음으로 못 따라갈 만큼 홱 잡아채면 놓침(다시 다가와 묾)
    /// 0.12.6 까지: 몸 가운데가 장난감 한가운데에서 21cm 안이면 문 것으로 쳐서 입이 15cm 떨어진 채 '문 모습'을 했고,
    /// 당기면 발 동작 없이 초당 1.2m 까지 몸만 미끄러져 끌려왔음
    private var tugBite: SIMD3<Float>?
    /// 짧게 뛰어넘기 (0.12.8) — 모래 화장실 테두리 넘기
    private var hopMove: (from: SIMD3<Float>, to: SIMD3<Float>, t: Float, start: Float, dur: Float, arc: Float)?
    private func hopTo(_ to: SIMD3<Float>, arc: Float) {
        defer { anim.play("hop", then: standName) }      // 뛰어넘기를 먼저 정해, 자리 검사(roomForClip)가 넘어갈 턱 때문에 막지 않게 (0.14.81)
        hopMove = (pos, to, 0, 0.14, 0.28, arc)        // 동작이 땅을 박차는 0.14초부터 0.42초 사이 (tools 로 잰 발 높이)
    }
    private var lunge: (dir: SIMD2<Float>, left: Float, rate: Float)?

    // MARK: 발 고정 + 다리 IK (0.14.6)
    // 걸으며 돌기·비키기·밀림·발 박자 한계(0.3~1.5배)로 몸이 동작보다 더(또는 다르게) 움직일 때 디딘 발이 바닥을 미끄러지던 것(0.14.5 분석)을
    // 고침: 디딘 발은 바닥 자리를 붙잡고 다리를 굽혀·펴(두 마디 IK) 몸을 따라가게 함. 계산은 FamCore/FootLock.swift (자동 검사 FootLockTests).
    // 동작 자체는 그대로라 몸이 가만있으면(제자리 동작 포함) 전과 똑같음
    private var footLock = FootLock()

    private func footMode() -> FootLock.Mode {
        if feetLoose() { return .off }
        if anim.inTransition { return .off }                                         // 자세 바꾸는 중 (앉기·일어서기 등) — 앞뒤로는 붙잡지 않고, 일어서는 동안 면 높이만 맞춤(plantFeet)
        if anim.moving { return .loco }
        if anim.posture == "stand" && !anim.current.hasPrefix("sleep") { return .still }
        return .off
    }
    /// 발이 바닥을 딛는 때가 아님 (안김·뛰기·높은 곳 오르내리기·움직이는 면) — 발을 아무것에도 맞추지 않음
    private func feetLoose() -> Bool {
        if baby || act == .held || act == .fall || hopMove != nil || lunge != nil || anim.airborne || anim.beltLock { return true }
        if act == .perch && !onGroundForPerch { return true }                       // 높은 곳 오르내리기 (뛰기 앞뒤 돌아앉기 포함)
        if act == .scratch && target?.base == "catwheel" { return true }             // 캣휠: 바퀴가 발밑에서 움직임
        if let pc = onPerch, pc.lap || pc.body || (pc.prop && hammockAt(pc.center) != nil) { return true }   // 내 무릎·몸 위, 해먹: 받친 면이 움직임
        return false
    }

    /// 0.14.36 발마다 디딘 면 높이 맞춤 (세계 높이, m) — 앞발·뒷발 한 쌍씩만 보는 몸 기울기로는 다 못 맞추는 것(왼발만 쿠션 위, 둥근 잠자리 둘레)
    private var pawTerrain = [Float](repeating: 0, count: 4)
    private var sinkFaceAt: Double = -9, sinkLogAt: Double = 0
    /// 일어서는 동안 몸을 올릴 높이 (바라는 값 · 지금 값, m). 앉거나 엎드려 다리를 접은 채로는 발만 면 위로 올릴 자리가 없어(FootLock.foldRoom),
    /// 모자란 만큼 몸을 올리고 다른 발은 펴서 디딤
    private var riseNeed: Float = 0, riseNow: Float = 0
    /// 시뮬레이션 기록용: 지난 화면 발 맞춤 (모드, 발마다 바랐던 높이 → 맞춘 높이 cm)
    private var footDbg = "-"
    /// 0.14.36 이번 화면 자세(발 IK 까지 넣은 것)의 발바닥 넷·몸통 세 점 (팸 부모 좌표) — 묻힘 감시가 씀. 몸 그물(skin)은 따로 셈해 한두 화면,
    /// 화면 없는 시뮬레이션에선 0.3초 남짓 늦게 와, 걷는 동안 그 늦은 발 자리를 지금 몸 자리에 붙이면 아직 바닥에 있는 발이 곁 물건(스크래처 5cm) 속으로 잡혔음
    private(set) var pawNow: [SIMD3<Float>] = [], trunkNow: [(p: SIMD3<Float>, r: Float)] = []
    private func plantFeet(_ job: inout SkinJob, _ dt: Float) {
        let mode = footMode()
        let D = anim.D
        let (R, T, S) = D.fk(job.pose, job.growth, lift: job.lift)
        var paws: [SIMD3<Float>] = []
        for (k, j) in J.paws.enumerated() { paws.append(T[j] + R[j] * ((k < 2 ? D.pawFront : D.pawHind) * S[j])) }
        let p = entity.position, q = entity.orientation, gg = g
        pawNow = paws.map { p + q.act($0 * gg) }
        trunkNow = [J.root, J.spine, J.chest].map { j -> (p: SIMD3<Float>, r: Float) in (p: p + q.act(T[j] * gg), r: (cat ? 0.052 : 0.05) * S[j].x * gg) }
        // 12/25: 앉기·엎드리기에서 일어서는 동안에도 발 높이를 면에 맞춤. 전엔 이 1초 남짓만 꺼 둬서, 몸은 벌써 선 자세 높이(앞·뒤 가운데)로
        // 내려갔는데 방석·스크래처에 걸친 발이 물건 높이만큼(3~5cm) 그대로 속에 들었음 (기기 기록 400 · 다시 돌리기 12/25-02 도카)
        let rising = mode == .off && anim.inTransition && anim.posture == standName && !feetLoose() && onPerch == nil
        riseNow += (riseNeed - riseNow) * min(1, dt * 10)                              // pos.y 와 같은 빠르기로 따라감
        riseNeed = 0
        if mode == .off && !rising && footLock.legs.allSatisfy({ simd_length($0.o) < 1e-5 }) && pawTerrain.allSatisfy({ abs($0) < 1e-4 }) {
            footLock.reset(); pawTerrain = [0, 0, 0, 0]; footDbg = "꺼짐"; return
        }
        var offs = footLock.step(dt: dt, pos: p, rot: q, g: gg, paws: paws, mode: mode, u: job.growth.legY)
        // 0.14.36 (형선님 12/21 4번): 디딘 발바닥이 그 발 밑 면(바닥·방석·잠자리 둘레·스크래처·계단 칸) 높이에 오게 다리를 굽히거나 폄.
        // 전엔 발 자리 IK 가 앞뒤·옆으로만 붙잡아, 몸 기울기(앞·뒤 한 쌍씩)와 다른 높이를 디딘 발은 면 속으로 들어가거나 떴음.
        // 다리를 더 펼 수 없으면(reachLimit) 거기까지만 — 뜰지언정 묻히지 않음. 서서 걷거나 선 동안만 (뛰기·앉기·눕기·높은 곳은 그대로)
        let terrain = (mode != .off || rising) && onPerch == nil && anim.posture == standName && act != .held && act != .fall
        var vterm = [SIMD3<Float>](repeating: .zero, count: 4)
        let cap = 0.09 * gg * job.growth.legY
        var wantLog = [Float](repeating: 0, count: 4)
        for k in 0..<4 {
            var want: Float = 0
            if terrain {
                let w = p + q.act((paws[k] + offs[k]) * gg)
                want = supportY(w.x, w.z) + max(0, paws[k].y) * gg - w.y
                if rising {
                    let j0 = [J.FL0, J.FR0, J.HL0, J.HR0][k]
                    let room = min(cap, FootLock.foldRoom(T[j0], T[j0 + 1], T[j0 + 2]) * gg)
                    if want + riseNow > 0 { riseNeed = min(0.06, max(riseNeed, want + riseNow - room)) }
                    want = min(want, room)
                    pawTerrain[k] = min(pawTerrain[k], room)
                }
                want = max(-cap, min(cap, want))
            }
            wantLog[k] = want
            // 올라설 땐 빨리(초당 30), 내려설 땐 천천히(14) — 걸음 중 발이 면 가장자리를 넘을 때 늦게 따라가 몇 화면 면 속을 지났음 (시뮬레이션 climb 기록)
            pawTerrain[k] += (want - pawTerrain[k]) * min(1, dt * (want > pawTerrain[k] ? 30 : 14))
            if abs(pawTerrain[k]) > 1e-4 {
                vterm[k] = q.inverse.act(SIMD3<Float>(0, pawTerrain[k], 0)) / max(1e-4, gg)
                offs[k] += vterm[k]
            }
        }
        if s.simLog != nil { footDbg = "\(mode) \(terrain ? "면맞춤" : "면맞춤꺼짐") " + (0..<4).map { String(format: "%.1f→%.1f", wantLog[$0] * 100, pawTerrain[$0] * 100) }.joined(separator: " ") }
        if offs.allSatisfy({ simd_length($0) < 1e-5 }) { return }
        let tips = J.paws.enumerated().map { paws[$0.offset] - T[$0.element] }
        let used = FootLock.solve(&job.pose.q, parent: D.parent, T: T, starts: [J.FL0, J.FR0, J.HL0, J.HR0], offs: offs, tips: tips)
        if s.simLog != nil { footDbg += " 쓴높이 " + (0..<4).map { String(format: "%.1f", q.act(used[$0] * gg).y * 100) }.joined(separator: " ") }
        footLock.accept((0..<4).map { used[$0] - vterm[$0] }, pos: p, rot: q, g: gg, paws: paws)
        pawNow = (0..<4).map { p + q.act((paws[$0] + used[$0]) * gg) }
    }
    private var lungeAt: Double = 0
    private var pounceSeen = false
    private var pounceDist: Float?, pounceDir: SIMD2<Float>?        // 다음 덮치기가 나갈 거리·쪽 (덮치기 동작이 시작될 때 씀)
    private var tugGait: String?
    private var tugFwd: Float { 0.157 * g }          // 당기는 자세(tug)에서 몸 자리 → 입 (앞쪽, 도구 tools/dog_anim.py 로 잰 값)
    private var tugMouthH: Float { 0.187 * g }       //   〃 입 높이

    private func tugStep(_ dt: Float) {
        guard let t = target, t.heldBy != nil, simd_distance(t.pos, pos) < 1.6 else {
            tugBite = nil; tugGait = nil
            if anim.moving { anim.setGait(nil) }
            anim.stop()
            // 0.14.12 (6): 물고 당기던 장난감을 사람이 놓았을 때 — 입이 실제로 그 장난감에 닿아 있고 그냥 놓은 것(던지지 않음)일 때만 물고 있음.
            // 전엔 30cm 안이면 놓는 순간 무조건 입으로 붙여(옮겨 오는 시간도 없이) 가까이 있는 팸에게 던진 장난감이 날아가지 않고 바로 입에
            // '자석처럼' 붙었음. 던졌으면 날아가게 두고, 이 팸은 그대로 쫓아감(물어 오기)
            if phase == 1, let t = target, t.heldBy == nil, !t.inMouth {
                let thrown = s.now - t.thrownAt < 0.6 && t.throwSpeed > 1.1
                if !thrown && fitsMouth(t) && simd_distance(t.bitePoint(from: pos), mouthWorld) < 0.05 + 0.04 * g {
                    carryFrom = t.pos; carryBlend = 0
                    grab(t); target = t; act = .toy; phase = 2; until = s.now + 3; anim.hold("shake_toy"); return
                }
                if thrown && !cat && s.claim(t, pid) { target = t; begin(.fetch); return }
            }
            begin(.idle, for: 1)
            return
        }
        let hand: SIMD3<Float>? = t.heldBy.flatMap { $0 < s.room.hands.count && s.room.hands[$0].seen ? s.room.hands[$0].grip : nil }
        let bite = t.bitePoint(hand: hand, mouth: mouthWorld)
        tugBite = bite
        let bxz = SIMD2<Float>(bite.x, bite.z)
        let tooHigh = bite.y - pos.y > tugMouthH + 0.06 * g + 0.03          // 고개를 들어도 입이 닿지 않는 높이
        switch phase {
        case 0:
            // 물 자리 앞으로 걸어감 (입이 물 자리에 오는 몸 자리)
            var dv = bxz - xz
            let dl = simd_length(dv)
            dv = dl > 1e-3 ? dv / dl : SIMD2<Float>(sin(yaw), cos(yaw))
            let standAt = bxz - dv * tugFwd
            if simd_distance(xz, standAt) > 0.035 {
                let r = travel(dt, to: standAt, reach: 0.025, fast: 1)
                if r == -1 || actT > 10 { tugBite = nil; begin(.idle, for: 1) }
                if r != 1 { return }
            }
            stopMoving()
            if !face(bite, dt, rate: 4) { return }
            if tooHigh { if !anim.busy && Float.random(in: 0...1, using: &Rng.g) < dt * 0.8 { anim.play("hop", then: "stand") }; if actT > 10 { tugBite = nil; begin(.idle, for: 2) }; return }   // 닿게 내려 주길 기다리며 깡충
            phase = 1; tugGait = nil; anim.hold("tug"); nextVoice = s.now + Double.random(in: 3...8, using: &Rng.g)
            // 0.13.75: 문 순간을 알 수 있게 — 앙 무는 소리 + 짧은 장난 으르렁 (전엔 문 순간에 아무 표시가 없어 물었는지 알기 어려웠음)
            fx("chomp", gain: -14)
            if Float.random(in: 0...1, using: &Rng.g) < 0.6 { say("growl_play", gain: -20, head: "growl") }
            dbg("물고 당기기 시작")
        default:
            let fw = SIMD2<Float>(sin(yaw), cos(yaw))
            let want = bxz - fw * tugFwd                      // 지금 바라보는 쪽으로 입이 물 자리에 오는 몸 자리 (자세와 무관한 기준)
            let e = want - xz
            let ef = simd_dot(e, fw)
            let ang = Q.adiff(atan2(bite.x - pos.x, bite.z - pos.z), yaw)
            // 걸음으로 따라잡을 수 없을 만큼 멀어짐 → 놓침, 다시 다가가 묾
            if simd_length(e) > 0.30 * max(0.6, g) || tooHigh {
                if anim.moving { anim.setGait(nil) }
                tugGait = nil; anim.stop(); phase = 0
                anim.overlay("look_up")
                return
            }
            var gw: String?
            let on = tugGait != nil
            if abs(ang) > (on && tugGait!.hasPrefix("pivot") ? 0.15 : 0.45) { gw = ang > 0 ? "pivot_l" : "pivot_r" }
            else if ef > (on ? 0.012 : 0.035) { gw = age < 35 ? "toddle" : (ef > 0.12 && stage != .senior ? "trot" : "walk") }
            else if ef < -(on ? 0.012 : 0.035) { gw = "backup" }
            if let gw {
                anim.setGait(gw)
                tugGait = gw
                if gw.hasPrefix("pivot") {
                    let r = anim.pivotRate ?? (stage == .senior ? 1.8 : 2.4)     // 0.13.45: 디딘 발이 붙어 있는 빠르기
                    yaw += max(-r * dt, min(r * dt, ang))
                } else {
                    yaw += max(-1.8 * dt, min(1.8 * dt, ang))
                    let v = abs(anim.speed)                       // 그 걸음의 실제 빠르기만큼만 몸을 옮김 (발과 몸이 따로 놀지 않게)
                    let step = gw == "backup" ? max(ef, -v * dt) : min(ef, v * dt)
                    let np = xz + fw * step
                    if (s.room.nav.ready && !s.room.nav.open && !s.room.nav.walkable(np.x, np.y) && s.room.nav.walkable(pos.x, pos.z)) || intoPack(np) || intoUser(np) || intoFixed(np, goal: xz) {
                        anim.setGait(nil); tugGait = nil; anim.hold("tug")      // 막힘: 그 자리에서 버팀 (계속 멀어지면 위에서 놓침)
                    } else { pos.x = np.x; pos.z = np.y }
                }
            } else if on {
                anim.setGait(nil); tugGait = nil
                anim.hold("tug")
            } else if anim.current != "tug" && !anim.busy { anim.hold("tug") }
            pet.fun = min(1, pet.fun + 0.03 * dt)
            pet.energy = max(0, pet.energy - 0.004 * dt)
            pet.bond = min(1, pet.bond + 0.0006 * dt)
            // 당기기 중 장난 으르렁은 가끔만 (0.10.9: 2.5~6초마다라 으르렁이 가장 자주 나는 소리였음)
            if s.now > nextVoice { nextVoice = s.now + Double.random(in: 7...14, using: &Rng.g); if Bool.random(using: &Rng.g) { say("growl_play", gain: -18, head: "growl") } }
        }
    }

    // MARK: 쓰다듬기
    private func pettedStep(_ dt: Float) {
        if cat && !baby { pettedCatStep(dt); return }
        var p = pet
        if baby {
            // 갓난 강아지: 어른 동작(서서 기대기·배 보이기)은 못 함 — 엎드린 채 손 쪽으로 꼬물거리고 가늘게 욺
            if touching {
                p.love = min(1, p.love + 0.012 * dt)
                p.bond = min(1, p.bond + 0.0012 * dt)
                pet = p
                if anim.posture != "newborn" { anim.setPosture("newborn") }
                else if anim.current != "nb_root" && anim.current != "nb_squirm" { anim.hold(Bool.random(using: &Rng.g) ? "nb_root" : "nb_squirm") }
                if s.now > nextVoice { nextVoice = s.now + Double.random(in: 2.5...5, using: &Rng.g); say("mewl", gain: -18, head: "whine") }
            } else if untouchT > 1.3 {
                anim.stop()
                begin(.idle, for: 2)
            }
            return
        }
        if touching {
            let brush = brushOnBody
            p.love = min(1, p.love + 0.012 * dt)
            p.bond = min(1, p.bond + 0.0012 * dt)
            strokes += dt
            if brush { p.clean = min(1, p.clean + 0.03 * dt); if s.now > nextVoice { nextVoice = s.now + 0.7; fx("brush", gain: -18) } }
            if foam > 0 { lather(); foam = max(0, foam - 0.09 * dt); p.clean = min(1, p.clean + 0.12 * dt); if foam == 0 { pet = p; begin(.idle, for: 2); anim.setPosture("stand"); anim.play("shake"); s.careFX(self, kind: 2); return } }
            // 한 번 쓰다듬는 동안의 '받는 모습'을 그때그때 정함 (0.10.1: 0.10.0 까지는 닿은 곳으로만 정해 늘 같은 몇 가지였고,
            // 옆구리도 배로 쳐서 몇 초면 거의 매번 배를 보였음). 나이·유대·기운·기분에 따라 다르고, 배 보이기는 드물게
            if petStyle.isEmpty { petStyle = pickPetStyle(p) }
            let want: String
            switch anim.posture {
            case "belly": want = "belly_rub"
            case "side": want = "pet_side"
            case "down", "rest", "curl", "sploot", "down_alert": want = "pet_down"
            case "sit", "sit_lazy":
                want = touchRegion == "chin" ? "pet_chin" : (petStyle == "sit_lean" ? "pet_sit_lean" : "pet_head")
            default:
                switch petStyle {
                case "sit", "sit_lean": want = "sitdown"
                case "down": want = "liedown"
                case "side": want = "sidedown"
                case "belly" where touchRegion == "belly" || strokes > 5: want = "belly"
                case "wiggle": want = "wiggle"
                default:
                    if touchRegion == "head" { want = "pet_head" }
                    else if touchRegion == "chin" { want = "pet_chin" }
                    else { want = strokes > 4 && p.bond > 0.3 ? "lean" : "pet_back" }
                }
            }
            switch want {
            case "belly": strokes = 0; lastBellyAt = s.now; anim.stop(); anim.setPosture("belly")
            case "sitdown": if strokes > 1.2 && !anim.busy { anim.setPosture("sit") }
            case "liedown": if strokes > 2 && !anim.busy { anim.setPosture("down") }
            case "sidedown": if strokes > 2.5 && !anim.busy { anim.setPosture("side") }
            default:
                if anim.settled || (anim.busy && anim.current != want && anim.current.hasPrefix("pet_")) || (anim.current == "lean" && want != "lean") {
                    if anim.current != want { anim.hold(want) }
                }
            }
            if s.now > nextVoice && strokes > 1.5 {
                nextVoice = s.now + Double.random(in: 2.5...5.5, using: &Rng.g)
                let r = Float.random(in: 0...1, using: &Rng.g)
                let young = stage == .social || stage == .juvenile
                if (touchRegion == "head" || touchRegion == "chin") && young && r < 0.25 { anim.overlay("nibble"); fx("chew", gain: -26) }      // 어린 강아지는 손가락을 살살 깨묾
                else if (touchRegion == "head" || touchRegion == "chin") && p.bond > 0.3 && r < 0.45 { anim.overlay("lick"); fx("lick", gain: -20) }  // 손을 핥음
                else if r < 0.6 { fx("sigh", gain: -20); anim.overlay("blink_slow") }
                // 옆으로·배를 보이고 누워 있으면 머리가 바닥에 있어 고개 동작 대신 눈만 가늘게 (0.10.6)
                else if r < 0.84 && (anim.posture == "belly" || anim.posture == "side") { anim.overlay("blink_slow") }
                else if r < 0.7 { anim.overlay(Bool.random(using: &Rng.g) ? "tilt_l" : "tilt_r") }
                else if r < 0.78 { anim.overlay("nuzzle") }                  // 손에 얼굴을 비빔
                else if r < 0.84 { anim.overlay("look_up") }
                else if r < 0.88 { anim.overlay("yawn") }
                else { say("whimper", gain: -22) }        // 좋아서 내는 가는 소리
            }
        } else if untouchT > 1.3 {
            pet = p
            let was = anim.posture
            anim.stop()
            strokes = 0
            petStyle = ""
            begin(.idle, for: 1.5)
            // 끝나는 모습도 여러 가지: 몸 털기·기지개·손 쪽으로 더 비비기·더 해 달라고 앞발·그대로 쉬기
            let r = Float.random(in: 0...1, using: &Rng.g)
            if was == "belly" || was == "side" { if r < 0.5 { anim.setPosture("down") } }
            else if r < 0.22 && was == standName { anim.play("shake", then: standName) }
            else if r < 0.36 && was == standName { anim.play("stretch_front", then: standName) }
            else if r < 0.5 && p.bond > 0.3 && (was == "sit" || was == standName) { anim.play("paw_at", then: standName) }
            else if r < 0.7 && p.love < 0.8 { anim.overlay("nuzzle") }
            else if r < 0.8 { anim.overlay("lick_lips") }
            return
        }
        pet = p
    }

    private var petStyle = ""
    private var lastBellyAt: Double = -999

    /// 이번 쓰다듬기를 받는 모습 (서서 기댐·앉음·앉아 기댐·엎드림·옆으로 누움·꼬리 치며 꼼지락·배 보이기)
    private func pickPetStyle(_ p: PetState) -> String {
        var w: [(String, Float)] = [("stand", 1.0), ("sit", 1.0), ("sit_lean", 0.8 * p.bond + 0.2), ("down", 0.6 + (1 - p.energy))]
        if stage == .social || stage == .juvenile || stage == .adolescent { w.append(("wiggle", 0.8 * p.energy)) }
        if stage != .senior { w.append(("side", 0.25 + 0.5 * p.bond)) }
        else { w.append(("down", 1.0)) }
        // 배 보이기: 유대가 깊고, 배를 만지고 있고, 최근 8분 안에 하지 않았을 때만 드물게
        if stage != .senior && p.bond > 0.5 && touchRegion == "belly" && s.now - lastBellyAt > 480 { w.append(("belly", 0.35)) }
        let total = w.reduce(0) { $0 + $1.1 }
        var r = Float.random(in: 0..<max(0.01, total), using: &Rng.g)
        for (k, v) in w { r -= v; if r <= 0 { return k } }
        return "stand"
    }

    // MARK: 내민 손
    private func handStep(_ dt: Float) {
        guard let h = s.room.hands.first(where: { $0.seen && simd_distance($0.palm, pos) < 1.8 }) else { begin(.idle, for: 1); return }
        handLastPalm = h.palm
        handCoolUntil = s.now + Double.random(in: 20...40, using: &Rng.g)      // 끝난 뒤에도 같은 자리 손엔 한동안 다시 오지 않음 (위 '내민 손')
        switch phase {
        case 0:
            // 손 바로 앞까지 (코가 손에 닿을 만큼)
            let d = SIMD2<Float>(h.palm.x - pos.x, h.palm.z - pos.z)
            let l = max(1e-3, simd_length(d))
            let stand: SIMD2<Float> = SIMD2<Float>(h.palm.x, h.palm.z) - d / l * (0.16 * g + 0.05)
            // 0.13.72: 이미 거의 그 자리면 걷지 않고 고개만 — 손 추적이 조금씩 흔들릴 때마다 몇 cm 씩 걷고 돌았음
            if simd_distance(xz, stand) < 0.12 { stopMoving(); phase = 1; until = s.now + 2; anim.overlay("sniff_hand"); fx("sniff", gain: -20); return }
            let r = travel(dt, to: stand, reach: 0.07, fast: 0)
            if r == -1 || actT > 8 { begin(.idle, for: 1); return }
            if r == 1 { phase = 1; until = s.now + 2; anim.overlay("sniff_hand"); fx("sniff", gain: -20) }
        case 1:
            _ = face(h.palm, dt)
            if s.now > until {
                phase = 2; until = s.now + 3
                if anim.posture == "sit" && pet.bond > 0.35 && stage.rawValue >= Stage.juvenile.rawValue && Float.random(in: 0...1, using: &Rng.g) < 0.4 {
                    anim.play(Bool.random(using: &Rng.g) ? "paw_l" : "paw_r", then: "sit")             // 내민 손에 앞발을 올림
                    pawAt = s.now
                } else if pet.bond > 0.15 && !cat { anim.overlay("lick", hold: true); fx("lick", gain: -18) }
                else { anim.overlay("nuzzle"); if cat && pet.bond > 0.15 { purrUntil = s.now + 4 } }        // 고양이: 손에 머리를 비빔 + 골골
                if Float.random(in: 0...1, using: &Rng.g) < 0.4 { fx("sniff", gain: -20) }
            }
        default:
            _ = face(h.palm, dt)
            pet.bond = min(1, pet.bond + 0.001 * dt)
            let gone = simd_distance(h.palm, mouthWorld) > 0.3
            if gone && actT < 20 && simd_length(h.vel) < 0.6 && h.palm.y - pos.y < 0.45 * max(0.6, g) + 0.25 && !h.fist {
                phase = 0; anim.overlay(nil)                      // 손을 천천히 옮기면 코로 따라옴
            } else if s.now > until || gone { anim.overlay(nil); begin(.idle, for: 1.5) }
        }
    }

    // MARK: 간식으로 가르치기
    /// 손에 든 간식의 자리로 동작을 끌어냄: 머리 위 = 앉아, 바닥 = 엎드려, 높이 = 두 발로, 옆으로 돌리기 = 굴러. 해내면 간식을 먹고 그 재주가 늚
    private func trickStep(_ dt: Float) {
        guard let t = target, s.props.contains(where: { $0 === t }), t.heldBy != nil else {
            if let t = target, s.props.contains(where: { $0 === t }), t.heldBy == nil, simd_distance(t.pos, pos) < 2.5 { phase = 5 } else { begin(.idle, for: 1); return }
            guard let t2 = target else { return }
            // 떨어뜨린 간식은 가서 고개 숙여 먹음 (0.12.7: 물기와 같게 — 입이 간식 위에 오는 자리에 서서 고개를 숙인 뒤 먹음.
            // 0.12.6 까지는 몸 가운데가 간식에서 12cm 안에 오면 입이 닿기도 전에 간식이 사라졌음)
            if anim.current == "pick_up" { if s.now > until { eatTreat(t2, learned: nil) }; return }
            let tp2 = SIMD2<Float>(t2.pos.x, t2.pos.z)
            var dv = tp2 - xz
            let dl = simd_length(dv)
            dv = dl > 1e-3 ? dv / dl : SIMD2<Float>(sin(yaw), cos(yaw))
            let standAt = tp2 - dv * 0.17 * g
            if simd_distance(xz, standAt) > 0.03 {
                let r = travel(dt, to: standAt, reach: 0.02, fast: 1)
                if r == -1 { begin(.idle, for: 1) }
                return
            }
            stopMoving()
            if anim.posture != standName || baby { eatTreat(t2, learned: nil); return }
            if !face(t2.pos, dt, rate: 4) { return }
            anim.play("pick_up", then: standName); until = s.now + 0.34
            return
        }
        // ── 간식으로 이끌기 ──────────────────────────────────────────────────────────
        // 실제로 하는 모습: 사람은 바닥이나 소파에 앉아 있고, 팸은 곁에 바싹 붙어 있으며, 간식은 한 손에 들고 팸 머리 둘레에서 움직임.
        // 자리 재기는 0.12.3 까지(잘 되던 것)처럼 '팸이 선 자리 바닥'과 '몸 가운데'를 기준으로 함 — 자세가 바뀌어도 기준이 움직이지 않음.
        // (0.12.4 는 움직이는 코를 기준으로 바꿔, 앉거나 애교·일어서로 코가 올라가면 간식 자리가 다른 재주 자리가 되어
        //  자세가 되돌아가고 익힘 시간이 매번 0 이 되어 아무것도 배우지 못했음 — 되돌림)
        let tp = t.pos
        let d = SIMD2<Float>(tp.x - pos.x, tp.z - pos.z)
        let l = simd_length(d)
        let headH: Float = 0.26 * g
        let h = tp.y - pos.y
        let side = SIMD2<Float>(cos(yaw), -sin(yaw))
        let nose = mouthWorld
        let toN = SIMD2<Float>(tp.x - nose.x, tp.z - nose.z)
        // 간식이 멈춰 있는 시간 (초당 4cm 아래)
        if simd_distance(tp, lastTreatP) < 0.04 * dt { treatStillT += dt } else { treatStillT = 0 }
        lastTreatP = tp
        if simd_distance(tp, lureRef) > 0.04 { lureRef = tp; lureMovedAt = s.now }
        if commandCrawl(dt) || crawlStep(dt, toN: toN, low: h) { lureT = 0; return }      // 간식을 든 채 '기어'라고 해도 김 (0.12.6 까지 이 경우 기지 않았음)
        // 간식 앞까지 옴 — 단, 사람 몸에 막혀 더 못 오면 그 자리에서 그대로 이어 함 (0.12.4: 앉은 사람이 제 앞에 든 간식에
        // 다가가려다 막혀 아래 이끌기가 하나도 돌지 않던 것)
        if l > 0.9 { approachDone = false }
        if l > 0.42 * g + 0.12 && anim.posture == "stand" && !approachDone {
            let stand: SIMD2<Float> = SIMD2<Float>(tp.x, tp.z) - d / max(1e-3, l) * (0.3 * g + 0.08)
            let r = travel(dt, to: stand, reach: 0.06, fast: 1)
            if r == 0 { lureT = 0; return }
            approachDone = true
        }
        stopMoving()
        // 간식이 머리 바로 위(몸 가운데에서 가까움)면 몸을 돌리지 않음 — 조금만 흔들려도 방향이 크게 바뀌어
        // 앉거나 애교 중에 일어나 돌아 버림 (0.12.7)
        // 돌아 따라가기 중(0.13.62)엔 아래 '돌아' 쪽에서 몸을 돌림
        // 0.13.76: 간식이 움직이는 동안만 '따라 돌기'(follow) — 멈추면 보통 바라보기처럼 다 돌고 걸음을 내림
        if l > 0.12 * g + 0.05 { _ = face(tp, dt, rate: 4, follow: !lureStill) }
        else if turnGait { turnGait = false; turning = false; if anim.gait?.hasPrefix("pivot") ?? false { anim.setGait(nil) } }    // 머리 위 간식: 돌던 걸음은 내림
        // 0.13.76 돌아 = 간식을 따라 몸이 실제로 한 바퀴(300°) 돈 것도 — 0.13.69 에 0.13.61 판정(간식이 몸 둘레를 240° 빨리 돎)만 남겨,
        // 천천히 원을 그려 팸이 몸으로 따라 다 돌아도(간식 각도는 초당 0.6씩 줄어 240°에 못 미침) 돌아로 치지 않았음(영상).
        // 0.13.68 에도 이렇게 쳤고 그때는 돌아로 배웠음 — 셈만 되살림(그때의 '따로 도는 걸음'은 쓰지 않음, 도는 건 위 face)
        let dYaw = Q.adiff(yaw, lureYawPrev)
        lureYawPrev = yaw
        if turnGait && !lureStill && abs(dYaw) < 0.3 {
            if followYaw * dYaw < 0 && abs(followYaw) > 0.5 { followYaw = 0 }        // 반대로 돌기 시작하면 처음부터
            followYaw += dYaw
            if abs(followYaw) > 5.3 && s.now > spunAt {
                followYaw = 0; spinAcc = 0
                spunAt = s.now
                dbg("돌아 함 (따라 한 바퀴)")
            }
        } else if s.now - lureMovedAt > 1.2 { followYaw = 0 }
        // 입에 닿으면 먹음 — 자세 재주는 1초 넘게 그 자세였던 것(입으로 가져오는 동안 다른 자리를 지나도 3초 안이면 그대로)
        // 기어 온 뒤 간식을 멈춰 주면(0.4초) 엎드린 채 턱을 내려 바닥의 간식을 받아먹음.
        // 0.12.7 은 '엎드려를 1초 지킨 뒤'에도 받아먹게 해서, 엎드리자마자 코앞의 간식을 먹어 버려 기어를 시작할 틈이 없었음(실수 — 되돌림)
        let toMouthH = simd_length(SIMD2<Float>(tp.x - nose.x, tp.z - nose.z))
        let lyingTake = s.now - crawledAt < 4 && treatStillT > 0.4 && (anim.posture == "down" || anim.current == "army") && toMouthH < 0.05 + 0.02 * g && tp.y > nose.y - 0.10 * g - 0.03 && tp.y < nose.y + 0.04
        if simd_distance(tp, nose) < 0.045 + 0.02 * g || lyingTake {
            let held: String? = lureT > 0.8 ? lureKind : (s.now - poseHeldAt < 3 && anim.posture == poseHeld ? poseHeld : nil)
            eatTreat(t, learned: held)
            return
        }
        // 짖어 (생후 2개월~): 간식을 팸 머리 바로 위가 아닌 곳(내 얼굴·어깨 앞)으로 번쩍 — 팸 머리보다 30cm 넘게 위, 몸 가운데에서 22cm 넘게.
        // 앉아 올려다보다 1.5초 뒤 '달라고' 짖음 → 6초 안에 내려서 주면 배움. (머리 바로 위로 높이 들면 '일어서')
        if h > headH + 0.30 && l >= (anim.posture == "hind" && lureKind == "hind" ? 0.28 : 0.22) {
            if anim.posture == "stand" && !anim.busy && actT > 0.6 { anim.setPosture(baby ? "newborn" : "sit") }
            demandT += dt
            // 사람이 말하는 동안엔 짖지 않고 말이 끝나길 기다림 (0.12.7: 짖는 소리가 '짖어' 같은 말과 겹쳐 엉뚱한 말로 알아듣고 배웠음)
            if demandT > (barkedAt > 0 && s.now - barkedAt < 8 ? 2.5 : 1.5) && !anim.busy && age >= 56 && !s.userSpeaking { demandT = 0; bark(); barkedAt = s.now }
            lureT = 0
            return
        }
        demandT = max(0, demandT - dt * 2)          // 손이 잠깐 흔들려 벗어나도 처음부터 다시 세지 않음
        // 자세 자리 (0.12.7 다시 정리) — 기준(바닥·몸 가운데)은 자세와 무관하고, 한 번 그 자세가 되면 경계에서 6cm 더 벗어나야 바뀜.
        // 0.12.6 까지: '애교'는 '앉아 있을 때만' 애교 자리로 쳐서, 애교를 하는 순간(앉음이 아니게 됨) 같은 간식 자리가 '앉아'로 바뀌어
        // 앉음 ↔ 애교를 1초 남짓마다 되풀이했고(영상), 그 자세를 1초 지키지 못해 배우지 못했음 — 판정이 판정 결과(자세)에 따라 바뀌던 되먹임
        // 또 그 자세를 지킨 뒤 간식을 입으로 가져오는 동안(애교·일어서 입은 그 자리보다 아래) 다른 자세 자리를 지나 자세가 바뀌었음 → 지킴
        var want = lureWant(h: h, l: l, headH: headH, m: 0)
        if !lureKind.isEmpty && anim.posture == lureKind && lureWant(h: h, l: l, headH: headH, m: 0.06, keep: lureKind) == lureKind { want = lureKind }
        if lureT > 0.8 && anim.posture == lureKind && simd_distance(tp, nose) < 0.07 + 0.05 * g { want = lureKind }      // 입으로 가져오는 중
        // 엎드려 있는데 간식이 바닥 쪽으로 멀리(55cm 넘게) 가면 일어나서 다가감
        if anim.posture == "down" && want.isEmpty && h < 0.15 && l > 0.55 && !inCrawlZone && !anim.busy && s.now - commandAt > 4 { anim.setPosture(standName); approachDone = false; lureT = 0; return }
        // 엎드린 채 간식을 어깨 옆으로 돌리면 굴러 (엎드려를 조금 익힌 뒤). 코보다 앞쪽(기어 자리)은 굴러가 아님
        if anim.posture == "down" && h < 0.14 && l < 0.4 {
            let lx = simd_dot(d, side)
            if abs(lx) > 0.08 * g + 0.05 && simd_dot(toN, SIMD2<Float>(sin(yaw), cos(yaw))) < 0.03 {
                if !anim.busy && s.now > rolledAt + 1 && (pet.tricks["down"] ?? 0) > 0.25 { anim.play("roll_over", then: "down"); rolledAt = s.now + 1.6 }
                return
            }
        }
        // 돌아: 선 채로 간식을 머리 높이에서 몸 둘레로 빙 돌리면(240° 넘게) 한 바퀴 돎 (생후 3개월부터)
        // 0.13.69: 잘 되던 0.13.61 방식으로 되돌림 — 팸은 위의 face() 로 간식을 따라 몸을 돌리고, 간식이 몸 둘레를 240° 넘게 돌면 돌기 동작.
        // 0.13.62~0.13.68 에 덧댄 '따라 돌기' 장치(방향 고정·따로 도는 걸음·각도×거리 거르기·따라 한 바퀴)를 모두 뺌 — 그 장치 때문에
        // 처음 돌린 쪽으로는 제자리에서 발만 구르고, 앉은 채 각도를 세 다른 재주 학습을 막고, 간식을 왔다갔다만 해도 돌았음.
        // 0.13.61 의 불편(머리 높이 앞 간식은 '앉아' 자리라 돌리기 시작하자마자 앉아 버림)은 아래 '간식이 멈췄을 때만 자세를 바꿈'으로 풂
        // 0.13.75: 몸 둘레 범위를 크기에 맞춤 (0.45m 고정은 다 큰 코카의 얼굴 둘레를 도는 간식이 자주 벗어나 각도가 끊겼음)
        if anim.posture == "stand" && age >= 90 && l < 0.3 + 0.15 * max(1, g) && h > 0.05 && h < headH + 0.2 * g {
            let a = atan2(d.x, d.y)
            if let la = lastLureAng { var da = a - la; if da > .pi { da -= 2 * .pi } else if da < -.pi { da += 2 * .pi }; spinAcc += da }
            lastLureAng = a
            if abs(spinAcc) > 4.2 && !anim.busy {
                if turnGait { turnGait = false; anim.setGait(nil) }
                anim.play(spinAcc > 0 ? "spin_l" : "spin_r", then: "stand"); spunAt = s.now + 2.6; spinAcc = 0; dbg("돌아 함"); return
            }
        } else { lastLureAng = nil }
        spinAcc *= max(0, 1 - dt * 0.6)
        if abs(spinAcc) > 2.0 || s.now < spunAt { lureT = 0; return }      // 크게 돌리는 중(115° 넘게)엔 앉지 않고 따라 돎
        // 손 (0.10.12): 간식은 한 손에 든 채, 다른 빈 손을 내밂 — 간식을 들고 있으면 팸이 간식만 보고 있어서
        // 0.10.11 까지의 '빈 손 내밀고 앞발 올리면 간식'은 간식을 꺼내 오는 동안 시간이 지나 배울 수 없었음
        //  손: 앉아 있는 팸 가슴 앞에 빈 손바닥을 낮게(턱 아래) 0.6초 → 앞발을 올림 (생후 8주부터)
        //  코: 서 있는 팸 코앞(10cm 안, 코 높이)에 빈 손바닥을 0.6초 → 코를 댐
        if let hnd = s.room.hands.enumerated().first(where: { $0.offset != t.heldBy && $0.element.seen && !$0.element.fist })?.element,
           simd_length(hnd.vel) < 0.25, !anim.busy {
            let nose = mouthWorld
            let hp = SIMD2<Float>(hnd.palm.x - pos.x, hnd.palm.z - pos.z)
            let ahead = simd_dot(hp, SIMD2<Float>(sin(yaw), cos(yaw)))
            if anim.posture == "sit" && hnd.palm.y < nose.y - 0.03 && hnd.palm.y > pos.y && ahead > 0.05 && simd_length(hp) < 0.18 + 0.15 * g && age >= 56 {
                offerHandT += dt
                if offerHandT > 0.6 && s.now > pawAt + 2 { offerHandT = 0; anim.play(Bool.random(using: &Rng.g) ? "paw_l" : "paw_r", then: "sit"); pawAt = s.now; return }
            } else { offerHandT = 0 }
        } else { offerHandT = 0 }
        // 하이파이브 (0.12.3, 고양이 2개월~ — '코' 대신): 앉은 고양이 머리 위 조금 앞에 간식을 가만히 1초 → 앞발을 높이 들어 톡 침
        if cat && age >= 56 && anim.posture == "sit" && !anim.busy && h > headH + 0.08 * g && h < headH + 0.3 * g && l < 0.25 * g + 0.1 && (t.heldBy.flatMap { $0 < s.room.hands.count ? simd_length(s.room.hands[$0].vel) : nil } ?? 0) < 0.1 {
            fiveT += dt
            if fiveT > 1.0 && s.now > fiveAt + 2 { fiveT = 0; anim.play(Bool.random(using: &Rng.g) ? "five_l" : "five_r", then: "sit"); fiveAt = s.now; return }
        } else { fiveT = 0 }
        if want.isEmpty { lureT = 0; return }
        if want != lureKind { lureKind = want; lureT = 0 }
        let skill = pet.tricks[want] ?? 0
        // 0.13.68: 간식이 옆·뒤에 있으면 자세를 바꾸지 않고 먼저 그쪽으로 몸을 돌림 — 전엔 바닥 가까이 옆·뒤에 든 간식에 '엎드려'를 시키는 동시에
        // 몸 돌리기는 '일어서서 돌기'를 시켜, 엎드리려다 일어서다를 화면마다 되풀이하며 제자리에서 발만 굴렀음
        let inFront = l < 0.12 * g + 0.05 || abs(Q.adiff(atan2(d.x, d.y), yaw)) < 0.7
        if !inFront { lureT = 0; return }
        // 0.13.69: 간식이 멈춰 있을 때(0.25초 동안 4cm 안)만 그 자리의 자세로 바꿈 — 실제로 '앉아'는 머리 위에 간식을 들고 기다려 가르침.
        // 움직이는 간식(돌리는 중·옮기는 중)에 바로 자세를 바꾸면 돌아를 시작하자마자 앉아 버렸음(0.13.61)
        if !lureStill && anim.posture != want { lureT = 0; return }
        if anim.posture != want && !anim.busy && s.now - commandAt > 4 {      // 말로 시킨 자세는 4초 동안 간식 자리로 바꾸지 않음
            // 처음엔 서툴러서 가끔 딴짓 (짖거나 뛰어오름)
            if Float.random(in: 0...1, using: &Rng.g) < 0.012 * (1 - skill) { anim.play("hop", then: anim.posture); bark() }
            else if actT > 0.6 { anim.setPosture(want) }
        }
        if anim.posture == want && anim.settled {
            lureT += dt
            if lureT > 0.8 { poseHeld = want; poseHeldAt = s.now }       // 1초 가까이 그 자세였음 — 입으로 가져오는 3초 동안 기억
        }
    }

    /// 간식 자리 → 이끌 자세. m: 경계를 넓히는 양(지금 자세를 지킬 때), keep: 지키려는 자세(애교는 앉음·애교에서만 시작)
    private func lureWant(h: Float, l: Float, headH: Float, m: Float, keep: String = "") -> String {
        if !cat && h < 0.09 + m && l < 0.4 * g + 0.1 + m { return "down" }              // 고양이는 엎드려·굴러·애교·기어를 배우지 않음
        if h > headH + 0.26 * g - m && l < 0.22 + m { return age > 150 && stage != .senior && may(.hindStand) ? "hind" : "sit" }
        if h > headH + 0.04 - m && l < 0.3 * g + 0.08 + m {
            let sitting = anim.posture == "sit" || anim.posture == "beg" || keep == "beg"
            return !cat && sitting && h > headH + 0.16 * g - m && age > 120 ? "beg" : "sit"
        }
        return ""
    }

    private func eatTreat(_ t: Prop, learned lured: String?) {
        var p = pet
        // 방금 한 재주에 대한 상: 굴러·손(앞발)·말로 시킨 재주·간식으로 이끈 자세 차례로
        var learned = lured
        // 동작 재주(굴러·돌아·손·코·짖어)는 한 직후 간식, 자세(앉아·엎드려·애교·일어서)는 1초 유지 뒤 간식
        // 동작 재주는 '가장 최근에 한 것' 하나만 (0.10.12: 코를 댄 뒤 앞발을 올렸는데 '코'로 배우던 것)
        let acts: [(String, Double, Double)] = [("roll", rolledAt, 5), ("spin", spunAt, 8), ("paw", pawAt, 6), ("crawl", crawledAt, 4), ("five", fiveAt, 4), ("speak", barkedAt, 6)]
        if let a = acts.filter({ s.now - $0.1 < $0.2 }).max(by: { $0.1 < $1.1 }) { learned = a.0 }
        else if learned == nil && s.now - commandAt < 8 && !commandTrick.isEmpty { learned = commandTrick }
        if let k = learned, !k.isEmpty { associate(k, &p) }
        dbg("간식 먹음 → \(learned.map { $0.isEmpty ? "배운 것 없음" : "'\($0)' 상" } ?? "배운 것 없음")")
        commandAt = -99; pawAt = -99; rolledAt = -99; spunAt = -99; crawledAt = -99; fiveAt = -99; barkedAt = -99; poseHeldAt = -99
        p.food = min(1, p.food + 0.04)
        p.fun = min(1, p.fun + 0.05)
        p.bond = min(1, p.bond + 0.006)
        let dental = t.base == "dental" || t.base == "cat_dental"
        if dental { p.clean = min(1, p.clean + 0.05); Care.apply("dental", to: &p) }    // 덴탈 껌 = 양치 (0.13.8)
        pet = p
        s.removeProp(t)
        target = nil
        fx("chomp", gain: -12)
        anim.overlay("chew_head", hold: true)
        // 0.13.55: 덴탈 껌은 오래 씹고(5~7초) 다 씹으면 입 둘레에 흰 반짝임 — 먹었는지·양치가 됐는지 보이게
        begin(.idle, for: dental ? Double.random(in: 5...7, using: &Rng.g) : 2.5)
        if dental { s.later(5) { [weak self] in guard let self else { return }; self.s.careFX(self, kind: 1) } }
        anim.overlay("chew_head", hold: true)
        lureT = 0
    }

    // MARK: 말 알아듣기
    private var heardWords: [(String, Double)] = []
    private var lastAssocAt: Double = -99
    private var pendingTrick: String?
    private var commandAt: Double = -99, pawAt: Double = -99, rolledAt: Double = -99
    private var turnStartAt: Double = 0                // 제자리 돌기를 시작한 때 (0.13.67)
    private var followYaw: Float = 0                   // 돌아: 간식을 따라 몸이 실제로 돈 각도 (0.13.68, 0.13.76 다시 씀)
    private var lureYawPrev: Float = 0
    private var lureRef = SIMD3<Float>(0, 0, 0), lureMovedAt: Double = 0
    private var lureStill: Bool { s.now - lureMovedAt > 0.25 }
    private var spinFollow = false                    // 돌아: 간식을 따라 도는 중 (0.13.62)
    private var spinArc: Float = 0                    // 돌아: 간식이 몸 둘레로 돈 길이(m, 방향 있음) — 손 떨림 거르기 (0.13.66)
    private var spunAt: Double = -99, crawledAt: Double = -99, fiveAt: Double = -99, barkedAt: Double = -99
    private var fiveT: Float = 0, crawlT: Float = 0, crawlCmdT: Float = 0, crawlDist: Float = 0
    private var approachDone = false
    private var poseHeld = "", poseHeldAt: Double = -99

    /// 기어 (0.12.4, 강아지 3개월~, 엎드려를 25% 익힌 뒤 — '뒤로' 대신): 엎드린 팸 코앞 바닥에 간식을 대고, 바닥을 따라 앞으로 끌면
    /// 일어서지 않고 엎드린 채 배를 끌며 따라옴. 8cm 넘게 기면 '기어' 한 것 → 4초 안에 간식. 앉은 사람이 자기 앞 바닥에서 할 수 있음
    /// 0.12.7: 0.12.6 까지는 간식이 코앞 5~35cm·좌우 10cm 안에 있어야만 기었고 기는 동안 방향을 틀지 않아, 간식을 끌어오면 금세
    /// 그 칸을 벗어나 한 발쯤 나오고 멈췄음 → 코앞 3~45cm·좌우는 거리만큼 넓게(약 ±45°), 기면서 간식 쪽으로 몸을 틀고,
    /// 빠르기는 기는 걸음 동작의 실제 빠르기. 잠깐 끊겨도(2초 안) 기어 온 거리를 이어서 셈
    /// 반환: 기는 중이면 true
    private func crawlStep(_ dt: Float, toN: SIMD2<Float>, low: Float) -> Bool {
        let fw = SIMD2<Float>(sin(yaw), cos(yaw)), side = SIMD2<Float>(cos(yaw), -sin(yaw))
        let ahead = simd_dot(toN, fw), lat = abs(simd_dot(toN, side))
        let going = anim.current == "army"
        let place = !cat && anim.posture == "down" && low < 0.13 && ahead > (going ? 0.015 : 0.03) && ahead < 0.45 && lat < 0.06 + 1.0 * ahead
        let ready = age >= 90 && (pet.tricks["down"] ?? 0) >= 0.25
        // 자리는 맞는데 아직 기어를 배울 때가 아니면 알려 줌 (0.13.0 — 조건이 안 보여 '아무 반응이 없다'로만 보였음)
        if place && !ready && s.now - crawlHintAt > 30 {
            crawlHintAt = s.now
            s.toast(age < 90 ? "기어는 생후 3개월부터 배워요" : "'엎드려' 재주를 25% 넘게 익히면 기어를 배워요 (지금 \(Int((pet.tricks["down"] ?? 0) * 100))%)")
        }
        inCrawlZone = place && ready
        let ok = place && ready
        if !ok || (anim.busy && !anim.moving) {
            if crawlT > 0 { crawlT = 0; if anim.moving { anim.setGait(nil) } }
            return false
        }
        crawlT += dt
        if crawlT < 0.15 { return false }                        // 잠깐 머물러야 (지나가는 손짓에 움찔하지 않게)
        if s.now - lastCrawlAt > 2 { crawlDist = 0 }
        // 기면서 간식 쪽으로 몸을 틂 (걸음 중이라 발을 디디며 돎)
        let dy = Q.adiff(atan2(toN.x, toN.y), yaw)
        yaw += max(-0.9 * dt, min(0.9 * dt, dy))
        return crawlMove(dt, limit: ahead, lured: true)
    }
    private var lastCrawlAt: Double = -99, crawlHintAt: Double = -99
    private var inCrawlZone = false
    private var awakeUntil: Double = -99
    private var treatStillT: Float = 0
    private var lastTreatP = SIMD3<Float>(0, 0, 0)

    /// 말로 시킨 '기어'가 기는 시간 (0.13.62): 기는 걸음 2.5번(양쪽 발 2~3번씩) + 걸음이 붙는 0.3초. 1.6초는 한 발씩만 내딛고 멈춰 무슨 재주인지 몰랐음
    private var crawlCmdDur: Float { max(1.6, anim.clipDur("army") * 2.5 + 0.3) }
    /// 말로 시킨 '기어': 엎드린 채 앞으로 김
    private func commandCrawl(_ dt: Float) -> Bool {
        guard crawlCmdT > 0 else { return false }
        crawlCmdT -= dt
        if crawlCmdT <= 0 || anim.posture != "down" {
            crawlCmdT = 0; if anim.moving { anim.setGait(nil) }
            if crawlDist - crawlFrom > 0.08 { trickDone["crawl"] = s.now }
            return false
        }
        let moved = crawlMove(dt, limit: 1)
        if crawlDist - crawlFrom > 0.08 { trickDone["crawl"] = s.now }
        if !moved && crawlCmdT == 0 {
            // 0.14.23: 막혀 멈춤 — 거의 못 기었으면 (8cm 안) 트인 쪽으로 돌아 다시 (두 번까지). 전엔 엎드린 채 그대로 끝나 '알아듣고도 안 함'으로 보였음
            let gone = crawlDist - crawlFrom
            if gone < 0.08 && crawlTries < 2, let h = crawlHeading(), abs(Q.adiff(h, yaw)) > 0.35 {
                crawlTries += 1
                crawlFace = SIMD3<Float>(pos.x + sin(h), pos.y, pos.z + cos(h))
                until = max(until, s.now + 5)
                dbg("기어: \(crawlBlock)에 막혀 \(Int(gone * 100))cm → 트인 쪽으로 돌아 다시")
            } else if gone < 0.08 {
                dbg("기어: \(crawlBlock)에 막혀 \(Int(gone * 100))cm · 돌 곳도 없어 못 함")
            }
        }
        return moved
    }

    /// 배를 바닥에 붙이고 앞으로 김 — 걸음 동작(army)의 실제 빠르기만큼만 몸을 옮김(미끄러지지 않게). 막히면 멈춤
    /// lured: 손에 든 간식을 따라 김 — 바닥에 앉은 내 다리 자리(뻗은 다리·책상다리를 다 덮는 넉넉한 어림, 반지름 16cm)는 막지 않고
    /// 엉덩이(몸통)만 막음. 간식을 든 손이 거기 바닥께에 있다는 것 자체가 그 자리가 비어 있다는 뜻 (0.13.0: 앞에 앉은 내 쪽으로
    /// 간식을 끌어오면 팸 코가 다리 어림 자리에 닿는 순간 '내 몸 안으로 들어간다'로 막혀, 0.3초마다 다시 시작했다 바로 멈춤 → 기지 않았음)
    private func crawlMove(_ dt: Float, limit: Float, lured: Bool = false) -> Bool {
        anim.setGait("army")
        let v = min(abs(anim.speed) * dt, max(0, limit - 0.01))
        let np = xz + SIMD2<Float>(sin(yaw), cos(yaw)) * v
        let blockedByMe = lured ? intoUserHip(np) : intoUser(np)
        // 길 칸도 간식을 따라 길 때는 내 몸 어림 자리를 빼고 봄 (0.13.1: 0.12.12 는 몸 겹침만 풀고, 길찾기 칸에 넣어 둔 내 다리 어림 원(반지름 21cm)이
        // 그대로 남아 앉은 내 쪽으로는 여전히 첫 걸음에 막혔음 — 20번에 1번꼴로만 기던 원인)
        let nav = s.room.nav
        let navBlock = nav.ready && !nav.open && !nav.walkable(np.x, np.y, body: !lured) && nav.walkable(pos.x, pos.z, body: !lured)
        let packBlock = !navBlock && intoPack(np)
        let fixBlock = !navBlock && !packBlock && intoFixed(np, goal: xz)
        if navBlock || packBlock || fixBlock || blockedByMe {
            crawlBlock = navBlock ? "벽·바닥 끝" : packBlock ? "다른 팸" : fixBlock ? "물건" : "내 몸·다리"
            anim.setGait(nil); crawlT = 0; crawlCmdT = 0; return false
        }
        pos.x = np.x; pos.z = np.y
        crawlDist += v
        lastCrawlAt = s.now
        if crawlDist > 0.08 { crawledAt = s.now }
        return true
    }
    private var spinAcc: Float = 0, lastLureAng: Float?, demandT: Float = 0, offerHandT: Float = 0
    private var commandTrick = ""

    /// 들은 말에 팸이 어떻게 했는지 (PlaySession 이 짧은 알림으로 보여 줌 — 0.12.1)
    /// 0.14.27 들은 말 기록용 글
    static func heardText(_ h: Heard) -> String {
        switch h {
        case .stirred: return "자다가 귀만 쫑긋"
        case .woke: return "깸"
        case .named: return "돌아봄"
        case .busy(let w): return "못 함(\(w))"
        case .young: return "아직 어려 못 알아들음"
        case .doing(let t): return "'\(t)' 시작"
        case .unsure: return "배우는 중이라 갸웃(이번엔 안 함)"
        case .unknown: return "모르는 말"
        }
    }
    enum Heard: Equatable {
        case stirred                 // 자다가 이름을 들음 — 귀만 쫑긋 (한 번 더 부르면 깸)
        case woke                    // 이름을 듣고 깸
        case named                   // 이름을 듣고 돌아봄 (마음 내키면 옴)
        case busy(String)            // 지금 하는 일 때문에 못 함 (이유)
        case young                   // 아직 말을 배울 나이가 아님
        case doing(String)           // 재주를 함 (재주 이름)
        case unsure                  // 배우는 중 — 알아들을 듯 말 듯 갸웃
        case unknown                 // 모르는 말
    }
    private var nameCallAt: Double = -99
    private var nameHeardAt: Double = -99
    private var nameFollowAt: Double = 0

    /// 사람이 한 낱말 (0.12.1 원칙):
    /// · 이름 — 깨어 있으면 귀를 쫑긋하고 돌아봄(마음 내키면 옴). 자고 있으면 처음엔 귀만 쫑긋, 8초 안에 한 번 더 부르면 깸
    /// · 익힌 말(80% 넘음) — 할 수 있는 상태면 꼭 함 / 배우는 중(20~80%) — 익힌 만큼의 확률로 함, 못 하면 갸웃
    /// · 간식을 든 채 말해도 알아들음 (말한 재주를 하고, 그 간식으로 상을 받음)
    @discardableResult
    func hear(_ w: String) -> Heard {
        let now = s.now
        heardWords.append((w, now))
        heardWords.removeAll { now - $0.1 > 15 }
        dbg("들음 '\(w)'")
        let name = pet.name.lowercased().replacingOccurrences(of: " ", with: "")
        if name.count >= 2 && w.contains(name) {
            // 자는 중 (0.12.8): 한 번 부르면 고개를 들고 엎드린 채 나를 봄(4~6초, 다시 안 부르면 도로 잠). 그때 또 부르면 일어나 오거나
            // 앉아서 봄(유대만큼). 깨운 뒤 1~2분은 다시 자러 가지 않음. 거리와는 상관없음(집 안이면 들림).
            // 0.12.7 까지: 8초 안에 두 번 불러야 깼고, 깨도 엎드린 채 1.5초 뒤 바로 다시 자러 가서 '일어나지도 않는' 것처럼 보였음
            if act == .sleep {
                if baby { return .busy("자는 중") }
                pet.asleep = false
                anim.play("wake", then: "down")
                begin(.ask, for: Double.random(in: 4...6, using: &Rng.g))
                phase = 0
                nameCallAt = now
                awakeUntil = now + 2
                return .woke
            }
            let recall = now - nameCallAt < 12            // 방금 이름으로 깨웠거나 불렀음 → 두 번째 부름엔 더 잘 옴
            nameCallAt = now
            if act == .held || act == .eat || act == .nurse || act == .drink || act == .potty {
                anim.overlay("ear_perk")
                return .busy(busyWhy)
            }
            // 0.12.3: 이름을 들으면 눈에 띄게 — 하던 일(돌아다니기·구경·혼자 놀기 등)을 멈추고 몸을 돌려 나를 보며 귀를 세우고 꼬리를 흔듦.
            // 마음이 내키면(유대만큼) 다가오고, 아니면 2~3초 바라보다 하던 일로. 0.12.2 까지는 귀만 살짝 세우고 가끔 와서 반응이 없어 보였음
            anim.overlay("ear_perk")
            nameHeardAt = now
            nameFollowAt = now + Double.random(in: 0.5...0.9, using: &Rng.g)
            // 0.13.45: 이름을 들었는데 '아무 반응 없음'의 까닭 — ① 옆으로·배를 보이고 누운 자세에선 머리가 바닥에 있어 고개를 들지 않았고
            // ② 내가 등 뒤(130° 넘음)에 있으면 고개만으론 못 봐 그대로였고 ③ 스크래처 긁기·탐험 사냥 중엔 귀만 살짝 세웠음.
            // 규칙 하나로: 깨어 있고 손에 안겨 있거나 먹는 중이 아니면 늘 눈에 띄게 — 누워 있으면 엎드린 채 고개를 들고, 하던 일(긁기·사냥 포함)을 멈춰 몸을 돌려 나를 봄.
            // (높은 곳·낚싯대 놀이·물고 당기기·재주 중엔 그 자리에서 고개로 봄)
            let pn = anim.posture
            if pn == "side" || pn == "belly" || pn == "curl" || pn.hasPrefix("sleep") { anim.setPosture("down") }
            if [.idle, .wander, .watch, .zoom, .ask, .social, .scratch, .prey].contains(act) || ((act == .toy || act == .fetch) && carry == nil) {
                if act == .scratch || act == .prey { stalking = false; anim.stop() }        // 긁던 자세·웅크린 자세를 풀고
                var comeP: Float = cat ? 0.15 + 0.45 * pet.bond : 0.45 + 0.5 * pet.bond
                if recall { comeP = min(1, comeP + (cat ? 0.25 : 0.35)); awakeUntil = max(awakeUntil, now + Double.random(in: 60...120, using: &Rng.g)) }
                if Float.random(in: 0...1, using: &Rng.g) < comeP && simd_distance(pos, s.userPos) > 1.0 { begin(.come); phase = 0 }
                else { begin(.ask, for: Double.random(in: 2.5...3.5, using: &Rng.g)); phase = 0 }
            }
            // 0.13.46: 소파·스툴 등 높은 곳에 누워 있을 때도 귀만 움직이지 않게 — 일어나 앉아 나를 보고, 부르는 대로(친할수록) 내려와 옴
            if act == .perch, let pc = onPerch, !pc.lap, !pc.body, phase == 4 {
                anim.setPosture("sit")
                let comeP: Float = (cat ? 0.25 + 0.45 * pet.bond : 0.5 + 0.45 * pet.bond) + (recall ? 0.2 : 0)
                if Float.random(in: 0...1, using: &Rng.g) < comeP { until = now + Double.random(in: 0.6...1.2, using: &Rng.g); perchSpot = SIMD2<Float>(s.userPos.x, s.userPos.z) }
            }
            // 0.13.45: begin() 이 겹친 동작을 지우므로 귀 세우기는 맨 뒤에 (전엔 begin 이 바로 지워 귀도 안 섰음)
            anim.overlay("ear_perk")
            return .named
        }
        if baby || stage.rawValue < Stage.social.rawValue { return pet.words[w] == nil ? .unknown : .young }
        guard let m = pet.words[w], let best = m.max(by: { $0.value < $1.value }), best.value >= 0.2 else { return .unknown }
        if [.sleep, .eat, .drink, .nurse, .potty, .held, .fall, .perch].contains(act) { return .busy(busyWhy) }
        guard simd_distance(pos, s.userPos) < 5 else { return .busy("멀리 있음") }
        let chance: Float = best.value >= 0.8 ? 1 : best.value
        guard Float.random(in: 0...1, using: &Rng.g) < chance else {
            anim.overlay(Bool.random(using: &Rng.g) ? "tilt_l" : "tilt_r")          // 알아들을 듯 말 듯
            return .unsure
        }
        // 0.14.32: 몸 꼴로 하지 않는 재주(닥스훈트의 애교·일어서)는 알아들어도 하지 않고 고개만 갸웃 — 까닭을 알림에 (전엔 하려다 못 하고 딴 일로 감)
        if !Behave.trickOK(best.key, breed: pet.species) {
            anim.overlay(Bool.random(using: &Rng.g) ? "tilt_l" : "tilt_r")
            s.noteVoice("\(pet.name) · 재주 '\(Dog.trickTitle(best.key, cat: cat))' 몸 꼴로 하지 않음")
            return .busy("몸 꼴로 하지 않는 재주")
        }
        if act == .trick || act == .tug { return obeyHolding(best.key) }
        obey(best.key)
        return .doing(Dog.trickTitle(best.key, cat: cat))
    }

    /// 부르기 결과를 까닭 글과 들은 말 기록에 함께 (0.14.27)
    private func recallNote(_ t: String) { dbg(t); s.noteVoice("\(pet.name) · " + t) }

    // MARK: 부르기·툭툭 (0.14.7)
    /// 0.14.7 '이리와' 부르기 (이름을 붙였든 아니든 — 이름 없이 부르면 화면 가운데에 가까운 팸이 들음, PlaySession.callWord).
    /// 기운·애정·기분·나와 친한 정도·종(말티즈·코카·고양이)·나이·하던 일·거리로 확률(Recall.chance)을 내고, 그 안에서도 무작위로
    /// 끝까지 옴 · 반쯤 와서 멈춰 봄 · 돌아보기만 함 · 귀만 쫑긋. 무조건은 없음.
    /// 0.14.6 까지는 '이리와'를 가르쳐야 하는 재주 말로만 봐서, 배우지 않은 팸은 말만으로는 아무 반응이 없었고 툭툭을 함께 해야만 불렀음 (영상)
    @discardableResult
    func recall(named: Bool) -> Recall.Result {
        let now = s.now
        let again = now - recallAt < 12
        recallAt = now
        if baby || stage.rawValue < Stage.social.rawValue { anim.overlay("ear_perk"); recallNote("이리와: 아직 어려 귀만 쫑긋"); return .ignore }
        if act == .sleep {
            // 자는 팸은 이름을 붙여 불러야 깸 (이름만 부를 때와 같음: 처음엔 고개만 들고, 또 부르면 그때 올지 정함)
            let nm = pet.name.lowercased().replacingOccurrences(of: " ", with: "")
            if named && nm.count >= 2 { _ = hear(nm) } else { anim.overlay("ear_perk") }
            recallNote("이리와: 자는 중")
            return .ignore
        }
        let st = recallState(named: named, patted: false, again: again, to: s.userPos)
        let res = Recall.decide(st, roll: Float.random(in: 0..<1, using: &Rng.g), roll2: Float.random(in: 0..<1, using: &Rng.g))
        recallRes = res; recallResAt = now
        if st.busy == .hard { recallNote("이리와: \(busyWhy) → 모른 척") }
        else { recallNote("이리와: \(Int((Recall.chance(st) * 100).rounded()))% → \(Dog.recallWord(res))") }
        // 부르며 내민 손을 '냄새 맡을 손'으로 보고 그리 가지 않게
        patHold = now + 8
        applyRecall(res, dist: st.dist)
        return res
    }

    /// 0.13.98 → 0.14.7 손바닥으로 곁을 툭툭 두드리며 부름 (두 번 두드리거나, 두드리며 '이리와'). 가르치지 않아도 알아듣는 몸짓.
    /// 올지는 부르기와 같은 셈(Recall)에 '툭툭'을 더해 — 부르기보다 잘 오지만 역시 무조건은 아님. 오기로 하면 가능하면 그 자리로:
    /// 바닥이면 그 자리로 와서 앉고, 소파·스툴처럼 올라설 면이면 그 위 내 곁으로 뛰어오름. 좁거나 오를 수 없다고 보면 무릎으로 오르거나 내 곁으로 (seatFallback)
    @discardableResult
    func patCall(at q: SIMD3<Float>, onFloor: Bool, named: Bool = false) -> Recall.Result {
        let now = s.now
        if baby || stage.rawValue < Stage.social.rawValue { anim.overlay("ear_perk"); dbg("툭툭: 아직 어려 귀만 쫑긋"); return .ignore }
        var res: Recall.Result
        if now - recallResAt < 4 && (recallRes == .come || recallRes == .partway) && (act == .come || act == .ask) {
            // 방금 '이리와'에 오기로 해 오는 중이면 다시 정하지 않음 — 툭툭은 와서 있을 자리를 알려 줌
            res = .come
            dbg("툭툭: 오던 길에 그 자리로")
        } else {
            let again = now - recallAt < 12
            recallAt = now
            let st = recallState(named: named, patted: true, again: again, to: q)
            res = Recall.decide(st, roll: Float.random(in: 0..<1, using: &Rng.g), roll2: Float.random(in: 0..<1, using: &Rng.g))
            if st.busy == .hard { dbg("툭툭: \(busyWhy) → 모른 척") }
            else { dbg("툭툭: \(Int((Recall.chance(st) * 100).rounded()))% → \(Dog.recallWord(res))") }
        }
        recallRes = res; recallResAt = now
        // 두드린 손이 곁에 있어도 '내민 손'으로 보고 냄새 맡으러 가지 않게 (0.13.99)
        patHold = now + 8
        switch res {
        case .ignore, .look:
            applyRecall(res, dist: 0)
        case .partway:
            // 두드린 자리 쪽으로 반쯤 와서 멈춰 앉아 봄
            let d = SIMD2<Float>(q.x, q.z) - xz
            let l = simd_length(d)
            if onPerch != nil || l < 0.9 {
                applyRecall(.look, dist: 0)
            } else {
                let stop = Recall.partwayStop(dist: l, roll: Float.random(in: 0..<1, using: &Rng.g))
                goRoutine("pat", to: xz + d / l * (l - stop))
                if act != .wander { begin(.come); phase = 0; comeStop = stop }
                anim.overlay("ear_perk")
            }
        case .come:
            patGo(q, onFloor: onFloor)
            anim.overlay("ear_perk")
        }
        return res
    }

    /// 0.14.7 툭툭에 오기로 했을 때 그 자리로: 바닥이면 걸어와 앉고, 올라설 면(소파·스툴·의자, 무릎)이면 그 위로.
    /// 면이 몸에 비해 좁거나, 내 곁에 설 틈이 없거나, 오를 수 없는 높이면 seatFallback (무릎 또는 내 곁)
    private func patGo(_ q: SIMD3<Float>, onFloor: Bool) {
        let q2 = SIMD2<Float>(q.x, q.z)
        if onFloor {
            if onPerch != nil {
                // 높은 곳에서 쉬던 중이면 그 쪽으로 내려옴 (쉬는 중이 아니면 그대로)
                if act == .perch && phase == 4 { anim.setPosture("sit"); perchSpot = q2; until = s.now + 0.5; dbg("툭툭: 내려와 그 자리로") }
                return
            }
            goRoutine("pat", to: q2)
            if act != .wander { begin(.come); phase = 0 }
            dbg("툭툭: 바닥 그 자리로")
            return
        }
        let fy = s.room.floorAt(q.x, q.z) ?? s.room.floorY ?? pos.y
        let inside = { (pc: Perch) -> Bool in
            let d = q - pc.center
            return abs(simd_dot(d, pc.ax)) < pc.half.x + 0.05 && abs(simd_dot(d, pc.az)) < pc.half.y + 0.05 && abs(d.y) < 0.12
        }
        let list = goodPerches + (s.lapPerch.map { [$0] } ?? [])
        if let op = onPerch {
            if list.first(where: inside).map({ simd_distance(op.center, $0.center) < 0.05 }) == true {
                anim.setPosture("sit"); dbg("툭툭: 이미 그 자리 위"); return      // 이미 그 면 위
            }
            // 다른 면 위에 있으면 내려와 내 곁으로 (면에서 면으로 바로 건너뛰지는 않음)
            if act == .perch && phase == 4 { anim.setPosture("sit"); perchSpot = SIMD2<Float>(s.userPos.x, s.userPos.z); until = s.now + 0.5; dbg("툭툭: 내려와 내 곁으로") }
            return
        }
        guard let pc = list.first(where: inside) else { seatFallback("툭툭: 두드린 곳에 올라설 면을 못 찾음"); return }
        guard canClimb(pc, fy) else { seatFallback("툭툭: 그 자리는 못 오를 높이"); return }
        if pc.lap {
            if lapTaken(pc) { seatFallback("툭툭: 무릎에 다른 팸"); return }
            onPerch = nil; perchGoal = pc; perchAim = SIMD3<Float>(q.x, pc.center.y, q.z)
            begin(.perch)
            dbg("툭툭: 무릎 위로")
            return
        }
        // 면이 몸에 비해 좁으면 (앉을 만큼도 안 되면) 오르지 않음
        let w = 2 * min(pc.half.x, pc.half.y), l = 2 * max(pc.half.x, pc.half.y)
        guard w >= 0.18 * g + 0.02, l >= 0.26 * g + 0.04 else { seatFallback("툭툭: 그 자리는 좁음"); return }
        // 0.14.10: 내게서 비킨 내려앉을 자리·뛸 자리는 perch 0단계 seatHop 이 한꺼번에 정함 (손이 닿은 자리로 몸 어림을 맞춰서).
        // 0.14.2~0.14.9 는 여기서 겨눈 자리를 내 몸 밖으로 밀어 두고(못 밀면 '자리 위 내 곁에 설 틈 없음') 뛸 자리는 따로 찾았음.
        // 디딜 면 높이는 두드린 곳 아래 실제 스캔 그물로 잼 — 인식된 평면 높이와 몇 cm 어긋나면 전엔 디딜 곳을 못 찾았음
        let tapY = s.surfaceBelow(q, from: q.y + 0.10)
        onPerch = nil; perchGoal = pc; perchAim = SIMD3<Float>(q.x, pc.center.y, q.z)
        begin(.perch)
        guard act == .perch else { return }
        perchCalled = true
        perchTapY = tapY.flatMap { abs($0 - pc.center.y) < 0.14 ? $0 : nil }
        dbg("툭툭: 자리 위로" + (perchTapY.map { String(format: " (면 높이 차 %+.0fcm)", ($0 - pc.center.y) * 100) } ?? " (두드린 곳 면 높이 못 잼)"))
    }

    /// 0.14.7 툭툭으로 부른 자리로 못 갈 때 (좁음·못 오름·뛸 길이 내 몸에 걸림 등): 그만두지 않고 — 내가 앉아 있고 무릎에 오를 수 있으면
    /// 확률로 무릎으로(고양이 75% · 말티즈 65% · 코카 45%), 아니면 내 곁으로 와서 앉음. 0.14.6 까지는 '뛰는 길이 내 몸에 걸려 그만둠' 뒤 그 자리에서 쉬었음 (영상)
    private func seatFallback(_ why: String) {
        perchCalled = false
        upPlan = nil; stairQ = []
        if onPerch != nil {
            if act == .perch && phase == 4 { perchSpot = SIMD2<Float>(s.userPos.x, s.userPos.z); until = s.now + 0.5 }
            dbg("\(why) → 내려와 곁으로")
            return
        }
        let fy = s.room.floorY ?? pos.y
        var lapNote: String
        if let lap = s.lapPerch {
            if !canClimb(lap, fy) { lapNote = " (무릎은 못 오를 높이)" }
            else if lapTaken(lap) { lapNote = " (무릎에 다른 팸)" }
            else if Float.random(in: 0..<1, using: &Rng.g) < (cat ? 0.75 : by(breed.romp, 0.45, 0.65)) {
                perchGoal = lap; perchAim = nil
                begin(.perch)
                if act == .perch { dbg("\(why) → 무릎으로"); return }
                lapNote = ""
            } else { lapNote = " (이번엔 무릎 안 고름)" }
        } else { lapNote = " (무릎 자리 없음: \(s.lapWhyNot ?? "?"))" }        // 0.14.10: 영상에서 한 번도 무릎으로 안 와서 까닭을 남김
        perchGoal = nil; perchAim = nil
        begin(.come); phase = 0
        dbg("\(why) → 내 곁으로\(lapNote)")
    }

    /// 0.14.10 앉은 내 곁 자리로 뛸 계획 — 계산은 FamCore SeatHop.plan (자동 검사 SeatHopTests 가 같은 함수를 여러 자리로 돌림).
    /// 여기선 이 방의 길찾기 칸(갈 수 있는 바닥)·스캔 그물(디딜 면, 뛰는 길의 팔걸이·등받이)·벽과 내 몸 어림을 넣어 줌.
    /// 0.14.7~0.14.9 의 calledTakeoff(면 사각형 가장자리 앞 바닥에서 뛸 자리부터 찾고 내려앉을 자리는 다른 함수로 다시 셈)를 바꿈
    private func seatHop(_ pc: Perch, aim: SIMD3<Float>, tap: Bool, tally: inout SeatHop.Tally) -> (pc: SIMD3<Float>, takeoff: SIMD2<Float>, land: SIMD3<Float>, tap: SIMD2<Float>?)? {
        let nav = s.room.nav
        let ex0 = nav.extra
        nav.extra = []
        defer { nav.extra = ex0 }
        let fy = s.room.floorY ?? pos.y
        let a2 = SIMD2<Float>(aim.x, aim.z)
        let rect = SeatHop.Rect(c: SIMD2<Float>(pc.center.x, pc.center.z), ax: SIMD2<Float>(pc.ax.x, pc.ax.z), az: SIMD2<Float>(pc.az.x, pc.az.z), half: pc.half)
        let tap2: SIMD2<Float>? = tap ? a2 : nil
        let caps = hopCaps(tap2)
        // 디딜 면 높이: 두드린 곳(혼자 오를 땐 겨눈 자리) 아래 실제 스캔 높이와 인식된 평면 높이 사이를 모두 받아 줌
        let py = pc.center.y
        let measured: Float? = tap ? perchTapY : s.surfaceBelow(SIMD3<Float>(aim.x, py, aim.z), from: py + 0.12).flatMap { abs($0 - py) < 0.12 ? $0 : nil }
        let refY = measured ?? py
        let lo = min(refY, py) - 0.04, top = max(refY, py) + 0.09
        func surf(_ p: SIMD2<Float>) -> Float? { s.surfaceBelow(SIMD3<Float>(p.x, top, p.y), from: top) }
        func on(_ p: SIMD2<Float>) -> Bool { (surf(p) ?? -99) > lo }
        let scanned = nav.ready && !nav.open
        func floorCell(_ p: SIMD2<Float>) -> Bool { scanned ? nav.walkable(p.x, p.y) : !rect.inside(p, inset: -0.10) }
        let around = Dog.freeUse ? itemsBy(pc) : []
        func hopOK(_ q: SIMD2<Float>, _ w: SIMD2<Float>) -> Bool {
            // 0.14.89: 둘레 물건(계단 등) 속에 서거나 뚫고 뛰지 않음
            if !around.isEmpty {
                let v = w - q
                if Fit.overlap(petBody, Fit.Pose(at: q, yaw: atan2(v.x, v.y), footY: fy), around).pen > 0.004 { return false }
                if !Fit.clear(petBody, around, { Fit.hopUp(SIMD3<Float>(q.x, fy, q.y), SIMD3<Float>(w.x, refY, w.y), $0, rim: 0) }) { return false }
            }
            if jumpBlocked(SIMD3<Float>(q.x, fy, q.y), SIMD3<Float>(w.x, refY, w.y)) { return false }
            // 팔걸이·등받이처럼 내려앉을 면보다 18cm 넘게 높은 것을 넘어 뛰지 않음
            for t: Float in [0.35, 0.65] {
                let p = q + (w - q) * t
                if let y = s.surfaceBelow(SIMD3<Float>(p.x, refY + 0.6, p.y), from: refY + 0.6, roomOnly: true), y > refY + 0.18 { return false }
            }
            return true
        }
        func supportOK(_ w: SIMD2<Float>, _ d: SIMD2<Float>, _ nearTap: Bool) -> Bool {
            guard on(w), landFree(SIMD3<Float>(w.x, refY, w.y)) else { return false }
            for ax in [d, rect.long] {
                let n = SeatHop.paws(w, dir: simd_normalize(ax), g: g).filter(on).count
                if n == 4 || (nearTap && n >= 3) { return true }
            }
            return false
        }
        guard let p = SeatHop.plan(rect: rect, aim: a2, tap: tap2, g: g, pet: xz, caps: caps,
                                   floor: floorCell, hop: hopOK, support: supportOK, tally: &tally) else { return nil }
        let ly = surf(p.land).map { max($0, lo) } ?? refY
        return (pc.center, p.takeoff, SIMD3<Float>(p.land.x, ly, p.land.y), tap2)
    }
    /// 내 몸 어림 (툭툭이면 손이 닿은 자리로 맞춤 — SeatHop.fitCaps)
    private func hopCaps(_ tap: SIMD2<Float>?) -> [SeatHop.Cap] {
        SeatHop.fitCaps(s.userCaps.map { SeatHop.Cap($0.a, $0.b, $0.r) }, tap: tap, g: g)
    }

    /// 0.14.7 부르기·툭툭 결과대로 움직임 (patCall 의 반쯤 오기·옴은 따로)
    private func applyRecall(_ res: Recall.Result, dist: Float) {
        let onTop = act == .perch && onPerch != nil && phase == 4
        switch res {
        case .ignore:
            break
        case .look:
            lookBack(onTop)
        case .partway, .come:
            if onTop {
                anim.setPosture("sit")
                // 높은 곳에서 쉬던 중: 끝까지 오기로 했으면 내려와 내게로, 반쯤이면 앉아 봄
                if res == .come { until = s.now + Double.random(in: 0.6...1.2, using: &Rng.g); perchSpot = SIMD2<Float>(s.userPos.x, s.userPos.z) }
            } else if onPerch != nil {
                lookBack(false)
            } else if dist < 0.9 {
                let pn = anim.posture
                if act == .scratch || act == .prey { stalking = false; anim.stop() }
                if pn == "side" || pn == "belly" || pn == "curl" || pn.hasPrefix("sleep") { anim.setPosture("down") }
                begin(.ask, for: Double.random(in: 4...6, using: &Rng.g)); phase = 0
                anim.setPosture("sit")
            } else {
                if act == .scratch || act == .prey { stalking = false; anim.stop() }
                begin(.come); phase = 0
                if res == .partway && act == .come { comeStop = Recall.partwayStop(dist: dist, roll: Float.random(in: 0..<1, using: &Rng.g)) }
            }
        }
        // begin() 이 겹친 동작을 지우므로 귀 세우기는 맨 뒤에
        anim.overlay("ear_perk")
    }
    /// 돌아보기만 함: 누운 자세면 엎드린 채 고개를 들고, 하던 일(돌아다니기·긁기·사냥 등)을 멈춰 몸을 돌려 나를 2~3초 봄
    private func lookBack(_ onTop: Bool) {
        if onTop { anim.setPosture("sit"); return }
        let pn = anim.posture
        if pn == "side" || pn == "belly" || pn == "curl" || pn.hasPrefix("sleep") { anim.setPosture("down") }
        if [.idle, .wander, .watch, .zoom, .ask, .social, .scratch, .prey, .hand].contains(act) || ((act == .toy || act == .fetch) && carry == nil) {
            if act == .scratch || act == .prey { stalking = false; anim.stop() }
            begin(.ask, for: Double.random(in: 2.5...3.5, using: &Rng.g)); phase = 0
        }
    }
    /// 하던 일이 부름을 들을 틈이 있는지: hard 면 듣지 못함(자기·먹기·볼일·안김 등), light 면 덜 옴
    private var recallBusy: Recall.Busy {
        switch act {
        case .sleep, .eat, .drink, .nurse, .potty, .held, .fall, .trick, .tug, .petted, .heel: return .hard
        case .idle, .wander, .watch, .ask, .come, .greet, .hand: return .free
        // 0.14.8: 아직 바닥을 걸어 오를 자리로 가는 중(0·1·2·10 단계)이면 바닥에 있는 것과 같음 — 0.14.7 은 perch 일이면 바닥에 앉아 있어도
        // '높은 곳에 있음 → 모른 척'으로 툭툭·이리와를 다 무시했음 (영상: 깨몽이 내 곁 바닥에 앉은 채 perch 2, 툭툭 할 때마다 모른 척)
        case .perch: return onGroundForPerch ? .free : ((onPerch != nil && phase == 4) ? .light : .hard)        // 오르내리는 중엔 듣지 못함
        default: return .light
        }
    }
    private func recallState(named: Bool, patted: Bool, again: Bool, to q: SIMD3<Float>) -> Recall.State {
        var st = Recall.State(breed: cat ? .cat : (cocker ? .cocker : .maltese), energy: pet.energy, love: pet.love, bond: pet.bond)
        st.people = breed.people
        st.mood = pet.mood
        st.young = stage.rawValue <= Stage.juvenile.rawValue
        st.senior = stage == .senior
        st.busy = recallBusy
        st.dist = simd_distance(xz, SIMD2<Float>(q.x, q.z))
        st.again = again
        st.named = named
        st.patted = patted
        st.nature = Float(nature)
        return st
    }
    static func recallWord(_ r: Recall.Result) -> String {
        switch r {
        case .come: return "옴"
        case .partway: return "반쯤 옴"
        case .look: return "쳐다봄"
        case .ignore: return "모른 척"
        }
    }

    /// 이 말을 조금이라도 익혔는지 (바라보는 팸에게 보낼지 정할 때)
    func knows(_ w: String) -> Bool { (pet.words[w]?.values.max() ?? 0) >= 0.2 }
    /// 손에 든 간식을 보고 있는 중 (그땐 모르는 말도 '들었어요' 알림)
    var holdingTreatNear: Bool { act == .trick }

    private var busyWhy: String {
        switch act {
        case .sleep: return "자는 중"
        case .eat, .drink, .nurse: return "먹는 중"
        case .potty: return "볼일 보는 중"
        case .held: return "안겨 있음"
        case .perch: return "높은 곳에 있음"
        case .fall: return "떨어지는 중"
        default: return "다른 일 하는 중"
        }
    }

    /// 간식(또는 장난감)을 든 채 시킨 재주 (0.12.1): 간식 쪽으로 이끄는 중이어도 말한 재주를 함.
    /// 0.12.0 까지는 손에 간식을 들면 말을 아예 듣지 않았음
    private func obeyHolding(_ k: String) -> Heard {
        if act == .tug { begin(.idle, for: 0.5) }
        cmdCheck = nil          // 간식을 든 채 시킨 재주는 간식 쪽 셈이 따로라 '안 함' 기록에서 뺌
        commandAt = s.now
        commandTrick = k
        switch k {
        case "sit", "down", "beg", "hind": anim.setPosture(k)
        case "roll":
            if anim.posture == "down" && !anim.busy { anim.play("roll_over", then: "down"); rolledAt = s.now + 1.6 } else { anim.setPosture("down") }
        case "paw":
            if anim.posture == "sit" && !anim.busy { anim.play(Bool.random(using: &Rng.g) ? "paw_l" : "paw_r", then: "sit"); pawAt = s.now } else { anim.setPosture("sit") }
        case "spin":
            if anim.posture == "stand" && !anim.busy { anim.play(Bool.random(using: &Rng.g) ? "spin_l" : "spin_r", then: "stand"); spunAt = s.now + 2.6 } else { anim.setPosture("stand") }
        case "speak": bark(); barkedAt = s.now
        case "crawl":
            crawlTries = 0; crawlFace = nil
            if anim.posture == "down" { startCmdCrawl() } else { anim.setPosture("down") }
        case "five":
            if anim.posture == "sit" && !anim.busy { anim.play(Bool.random(using: &Rng.g) ? "five_l" : "five_r", then: "sit"); fiveAt = s.now } else { anim.setPosture("sit") }
        default: break
        }
        return .doing(Dog.trickTitle(k, cat: cat))
    }

    /// 0.14.23 시뮬레이션: 말로 시킨 것과 같은 길로 재주를 시킴 (말 알아듣기는 건너뜀)
    func simCommand(_ k: String) { commandAt = s.now; obey(k) }
    /// 시킨 재주가 되었는지 볼 것 (재주, 시킨 때)
    private var cmdCheck: (k: String, at: Double)?

    private func obey(_ k: String) {
        cmdCheck = (k, s.now)
        begin(.ask, for: 6)
        phase = 20
        commandAt = s.now
        commandTrick = k
        switch k {
        case "sit": anim.setPosture("sit")
        case "down": anim.setPosture("down")
        case "beg", "hind": anim.setPosture(k)
        case "roll": anim.setPosture("down"); pendingTrick = "roll"
        case "paw": anim.setPosture("sit"); pendingTrick = "paw"
        case "spin": anim.setPosture("stand"); pendingTrick = "spin"
        case "speak": pendingTrick = "speak"
        case "crawl":
            // 0.14.23: 엎드리기 전에 앞이 트였는지 봄 — 막혔으면 먼저 트인 쪽으로 돌아섬 (도카 '낮은포복' 여러 번에 한 번도 안 김)
            crawlTries = 0; crawlFace = nil
            if let h = crawlHeading(), abs(Q.adiff(h, yaw)) > 0.35 {
                crawlFace = SIMD3<Float>(pos.x + sin(h), pos.y, pos.z + cos(h))
                until = max(until, s.now + 9)
                dbg("기어: 앞이 막힘 (\(crawlWhy(yaw))) → 트인 쪽으로 돌아서 김")
            } else { anim.setPosture("down"); pendingTrick = "crawl" }
        case "five": anim.setPosture("sit"); pendingTrick = "five"
        default: break
        }
    }

    /// 0.14.23 시킨 재주가 실제로 된 때 (재주 → 시각). 자세 재주는 그 자세를 잡았을 때, 동작 재주는 그 동작을 했을 때, 기어는 8cm 넘게 기었을 때.
    /// 이상 동작 기록·시뮬레이션(FamSimTests.testTricksAllBreeds)이 '알아듣고도 안 함'을 찾는 데 씀
    private(set) var trickDone: [String: Double] = [:]
    private var crawlFace: SIMD3<Float>?
    private var crawlTries = 0
    private var crawlFrom: Float = 0
    private var crawlBlock = ""

    /// 말로 시킨 기어 시작 (엎드린 뒤)
    private func startCmdCrawl() {
        crawlCmdT = crawlCmdDur; crawledAt = s.now + Double(crawlCmdDur); until = max(until, s.now + Double(crawlCmdDur) + 0.4)
        crawlFrom = crawlDist
    }

    /// 이 방향으로 기면 처음 막히는 까닭 ("" = 트임). 기는 길이(약 25cm)를 3cm 마다, crawlMove 와 같은 막는 셈
    /// (길 칸·다른 팸·물건·내 몸 — 모두 몸 방향을 쓰므로 잠깐 그 방향으로 돌려 놓고 봄)
    private func crawlWhy(_ h: Float, len: Float = 0.25) -> String {
        let y0 = yaw
        yaw = h
        defer { yaw = y0 }
        let f = SIMD2<Float>(sin(h), cos(h))
        let nav = s.room.nav
        var d: Float = 0.03
        while d <= len + 1e-4 {
            let np = xz + f * d
            if nav.ready && !nav.open && !nav.walkable(np.x, np.y, body: true) && nav.walkable(pos.x, pos.z, body: true) { return "벽·바닥 끝" }
            if intoPack(np) { return "다른 팸" }
            if intoFixed(np, goal: xz) { return "물건" }
            if intoUser(np) { return "내 몸·다리" }
            d += 0.03
        }
        return ""
    }
    /// 기어로 김 방향: 지금 방향이 트였으면 그대로, 아니면 덜 돌아도 되는 트인 쪽 (돌 곳이 없으면 nil)
    private func crawlHeading() -> Float? {
        if crawlWhy(yaw).isEmpty { return yaw }
        for o: Float in [0.6, -0.6, 1.2, -1.2, 1.8, -1.8, .pi] {
            let h = yaw + o
            if crawlWhy(h).isEmpty { return h }
        }
        return nil
    }

    /// 재주를 해서 간식을 받음: 그 재주를 더 익히고, 6초 안에 들은 낱말을 그 재주와 짝지음 (다른 재주와의 짝은 조금 약해짐)
    private func associate(_ k: String, _ p: inout PetState) {
        // 코카(0.13.8 자료): 지능이 높고 호기심이 많아 재주를 더 빨리 익힘
        let v = min(1, (p.tricks[k] ?? 0) + by(breed.retrieve, 0.15, 0.12))
        p.tricks[k] = v
        let name = p.name.lowercased().replacingOccurrences(of: " ", with: "")
        // 간식을 먹기 전 15초 안에 들은 말 (0.10.4 까지 6초 — 엎드린 뒤 말하고 간식을 주기까지 넘기 쉬웠음)
        // 칭찬하는 말('옳지'·'잘했어' 등)은 재주 말로 짝짓지 않음 (0.12.7: 간식을 주며 늘 하는 칭찬이 모든 재주에 붙어 엉뚱한 말로 배웠음)
        // 0.13.69: 내가 받은 말 + 함께하기가 들은 말 기록(다른 팸 이름으로 부른 말 빼고, 지난 짝짓기 뒤의 것만) — 산책에서 '돌아'를 스무 번 말해도
        // 말 짝이 0% 였음(들은 말 목록엔 '돌아'). 말이 이 팸에게 전해지는 길이 어디서 끊겼는지 코드로는 못 찾아, 짝짓기가 그 길에 기대지 않게 함
        let others = s.fam.pets.filter { $0.id != pid }.map { $0.name.lowercased().replacingOccurrences(of: " ", with: "") }.filter { $0.count >= 2 }
        let logged = s.heardLog.filter { s.now - $0.t < 15 && $0.t > lastAssocAt && ($0.to == nil || $0.to == pid) && !others.contains(where: $0.w.contains) }.map { $0.w }
        let ws = Set(heardWords.filter { s.now - $0.1 < 15 }.map { $0.0 } + logged).filter { (name.isEmpty || !$0.contains(name)) && !Dog.praise.contains($0) }
        lastAssocAt = s.now
        dbg(ws.isEmpty ? "말 짝: 들은 말 없음" : "말 짝: \(ws.sorted().joined(separator: ","))")
        for w in ws {
            var m = p.words[w] ?? [:]
            let before = m[k] ?? 0
            m[k] = min(1, before + by(breed.retrieve, 0.25, 0.2))
            for (o, x) in m where o != k { m[o] = max(0, x - 0.08) }
            p.words[w] = m
            // 배우는 만큼 바로 보여 줌 (0.9: 20%·80% 넘을 때만 알려 줘 배우는지 알 수 없었음)
            let v2 = m[k] ?? 0
            // 자세(재주)와 말을 구분해 보여 줌 — 0.10.4 까지는 자세 이름도 '엎드려'라 자세 100% 가 말을 익힌 것처럼 보였음
            if before < 0.8 && v2 >= 0.8 { s.toast("'\(w)' 하면 이제 '\(Dog.trickTitle(k, cat: cat))'을 해요") }
            else { s.toast("'\(w)' → '\(Dog.trickTitle(k, cat: cat))' 배우는 중 \(Int(v2 * 100))%") }
        }
        if ws.isEmpty { s.toast("'\(Dog.trickTitle(k, cat: cat))' \(Int(v * 100))% · 말은 못 들었어요") }
        // 너무 많아지면 약한 짝부터 버림
        if p.words.count > 80 {
            let keep = p.words.sorted { ($0.value.values.max() ?? 0) > ($1.value.values.max() ?? 0) }.prefix(60)
            p.words = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        heardWords.removeAll()
    }

    /// 인식기에 미리 알려 줄 흔한 재주 말 (어떤 말로 가르칠지는 사람 마음 — 이것은 알아듣기 쉽게 돕는 것일 뿐)
    nonisolated static let cueWords = ["앉아", "엎드려", "손", "굴러", "일어서", "서", "애교", "돌아", "짖어", "기어", "하이파이브", "기다려", "이리와", "앉자", "옳지", "잘했어", "야옹"]

    /// 칭찬하는 말 — 들어도 재주 말로 배우지 않음
    nonisolated static let praise: Set<String> = ["옳지", "옳지옳지", "잘했어", "잘했다", "잘한다", "잘했네", "착하지", "착해", "착하다", "그렇지", "좋아", "좋아좋아",
                                                   "굿", "굿보이", "굿걸", "최고", "예쁘다", "이쁘다", "예뻐", "이뻐", "아이고", "오구오구", "그래", "옳거니"]

    nonisolated static func trickTitle(_ k: String, cat: Bool = false) -> String {
        if cat && k == "speak" { return "야옹" }
        switch k {
        case "sit": return "앉아"
        case "down": return "엎드려"
        case "beg": return "애교"
        case "hind": return "일어서"
        case "spin": return "돌아"
        case "speak": return "짖어"
        case "crawl": return "기어"
        case "five": return "하이파이브"
        case "roll": return "굴러"
        case "paw": return "손"
        default: return k
        }
    }

    // MARK: 젖병
    /// 젖병 한 번 = 분유 1회분(pet.bottle 1). 한 번 탄 분유는 다 먹을 때까지 남아 있어 다시 대면 이어 먹음.
    /// (0.4.0: 젖병이 입에서 조금만 떨어졌다 닿아도 새 분유를 써서 8회분이 금방 없어졌고, 다 먹은 뒤에도 게이지가 다 차지 않았음)
    private func nurseStep(_ dt: Float) {
        guard let b = s.props.first(where: { $0.base == "bottle" && $0.heldBy != nil }), simd_distance(b.pos, mouthWorld) < 0.16 else {
            nurseEnd("젖병이 입에서 멀어짐")
            anim.stop()
            begin(.idle, for: 2)
            return
        }
        var p = pet
        if phase == 0 {
            phase = 1
            nurseFood0 = p.food; nurseSucks = 0; nurseFrames = 0; nurseMoveFrames = 0; nurseFallbacks = 0
            suckHeardAt = s.now
            if baby { anim.setPosture("newborn"); anim.hold("nb_nurse") } else { anim.overlay("suckle", hold: true) }
            // 아기 고양이는 젖병을 빨며 앞발로 꾹꾹 누름 (0.12.8: 분유 먹는 모습이 소리 말고는 거의 안 보였음)
            if cat && !baby && anim.posture == standName && !anim.busy { anim.hold("knead") }
        }
        // 0.14.27: 빠는 동작이 무슨 까닭으로든(다른 동작에 끊김 등) 멎어 있으면 다시 틂 — 전엔 처음 한 번만 틀어, 막히거나 끊기면 먹는 내내 가만있었음
        let moving = baby ? (anim.current == "nb_nurse") : (anim.overlayName == "suckle")
        nurseFrames += 1
        tallyUp("nurse_frames")
        if moving { nurseMoveFrames += 1; tallyUp("nurse_moving") }
        else if baby { anim.hold("nb_nurse") } else { anim.overlay("suckle", hold: true) }
        // 빠는 소리는 동작에 붙은 사건으로 남 — 동작이 0.8초 넘게 소리를 내지 않으면(동작이 막힘·소리 한도 등) 여기서 직접 냄
        if s.now - suckHeardAt > 0.8 {
            suckHeardAt = s.now; nurseFallbacks += 1
            tallyUp("suck_fallback")
            fx("suck", gain: -20)
        }
        if cat { purrUntil = s.now + 0.5 }
        if p.bottle <= 0.001 {
            // 0.14.22: 분유는 집 보관함(공용 살림 home)에서 꺼냄 — 전엔 팸 몫(pet.inv, 그릇·잠자리 같은 그 팸 물건만 있음)에서 꺼내려 해,
            // 분유를 사 두어도 젖병을 대자마자 '분유가 없어요'로 멈췄음 (먹기 시작은 공용 살림까지 보는 mine 으로 봐서 시작은 했음).
            // 형선님 '샴 아기에게 젖병을 대도 안 먹음' — 모든 종 아기가 같았음 (시뮬레이션 testNurseAllBreeds)
            guard s.home.use(Catalog.formula(kind)) else { anim.stop(); begin(.idle, for: 2); tell("분유가 없어요", cue: .noFormula); return }
            p.bottle = 1
        }
        // 1회분을 40초쯤에 먹음. 1회분 = 한 끼(갓난 0.7) — 바닥에서 먹이면 게이지가 70% 참
        let sip = min(p.bottle, dt / 40)
        p.bottle -= sip
        p.food = min(1, p.food + sip * stage.meal)
        p.love = min(1, p.love + 0.01 * dt)
        p.bond = min(1, p.bond + 0.002 * dt)
        let done = p.bottle <= 0.001
        if done { p.bottle = 0; p.meals += 1; p.potty = max(0, p.potty - 0.3) }
        pet = p
        if done || p.food >= 0.99 {
            nurseEnd(done ? "한 번 다 먹음" : "배부름")
            anim.stop()
            begin(.idle, for: 2)
            // 0.14.30 (형선님 6번): 배부름 알림과 함께 들리는 소리 — 전엔 −22dB 한숨이라 거의 안 들렸고, 고양이는 한숨이 막혀 있어(fx) 아무 소리가 없었음
            if p.food >= 0.99 { tellAt = 0; tell("배불러해요", cue: .full) } else { cue(.bottleDone) }
        }
    }
    /// 0.14.27 젖병 한 번 먹은 것을 돌봄 기록에 한 줄 (동작이 나온 비율 · 빠는 소리 수) — 형선님 '젖병 소리·움직임'이 다시 생기면 기록으로 봄
    private var nurseFood0: Float = 0
    private var nurseFrames = 0, nurseMoveFrames = 0, nurseFallbacks = 0
    var nurseSucks = 0
    /// 0.14.27 시뮬레이션 돌봄 시험(FamSimTests.testCareAllBreeds)이 보는 수: 동작이 실제로 나온 화면 수·소리 사건 수 (앱에선 세지 않음)
    private(set) var tally: [String: Int] = [:]
    func tallyUp(_ k: String) { if s.simLog != nil { tally[k, default: 0] += 1 } }

    // MARK: 0.14.31 나이·종·몸 꼴 (FamCore Behave · Proportion)
    /// 이 팸이 지금 이 행동을 해도 되는지
    func may(_ b: Behave) -> Bool { Behave.allowed(b, cat: cat, age: age, breed: breed.id) }
    /// 시뮬레이션 시험용: 지금 하는 일의 대상 물건 바탕 이름
    var targetBase: String? { target?.base }
    private var bhNoteAt: Double = 0
    /// 일(Act)을 시작할 때 필요한 행동. 놀이·탐색 일만 — 먹기·자기·볼일·안김·재주(사람이 시킴)는 늘 됨
    private func behaveOf(_ a: Act) -> Behave? {
        switch a {
        case .toy: return .toyPlay
        case .fetch, .tug: return .toyCarry
        case .zoom: return .zoom
        case .hunt: return .hunt                         // 낚싯대 깃털 사냥
        case .scratch:
            switch target?.base {
            case "scratcher": return .scratchPost
            case "catwheel": return .wheel
            case "tunnel": return .tunnel
            case "toybox": return .toybox
            case "house": return .house
            case "catnip": return .catnip
            case "cattower": return .toyPlay              // 캣타워 방울 치기 (일어서 치기는 동작에서 따로 막음)
            default: return nil
            }
        default: return nil
        }
    }
    private var suckHeardAt: Double = 0
    private func nurseEnd(_ why: String) {
        guard act == .nurse, nurseFrames > 0 else { return }
        let share = Int((Float(nurseMoveFrames) / Float(max(1, nurseFrames)) * 100).rounded())
        let line = String(format: "%@ · 젖병 %@ · 빠는 동작 %ld%% · 빠는 소리 %ld번 (동작 없이 낸 것 %ld번) · 배 %ld→%ld%%", pet.name, why, share, nurseSucks + nurseFallbacks, nurseFallbacks,
                          Int(nurseFood0 * 100), Int(pet.food * 100))
        s.noteCare(line)
        nurseFrames = 0
    }

    // MARK: 소파
    private func perchStep(_ dt: Float) {
        guard let pc = perchGoal else { begin(.idle, for: 1); return }
        let fy = s.room.floorY ?? pos.y
        switch phase {
        case 0:
            // 0.14.89: 계단이 붙은 면 — 한 칸씩·한 칸 건너·계단 없이 가운데 이번 방식을 먼저 고름 (전엔 소파 앞까지 간 뒤 늘 계단으로 돌아갔음)
            if Dog.freeUse, stairWay == nil, pc.stair == 0, pos.y - fy < 0.1, let st = stairUp(pc) {
                let w = chooseStairUp(pc, st, fy)
                stairWay = w; used("계단 오르기", w.rawValue)
                if w != .leap { startStairs(pc, st, w); return }
            }
            // 0.13.90: 방에 놓은 물건의 면(캣타워 발판·해먹 천)은 정의서 공통 단계 '오르기'(Fit.planUp)로 — 뛰는 길이 위 발판·틀 막대·천 가장자리를
            // 뚫지 않는 뛸 자리와 더 띄울 높이를 검사와 같은 식으로 골라 둠 (0.13.88 까지는 해먹만 '20cm 더 띄움'처럼 물건마다 따로 맞춰 왔음)
            if pc.prop && pc.stair == 0 {
                let nav = s.room.nav
                let exSaved = nav.extra
                nav.extra = []
                let plan = Fit.planUp(petBody, items: propItems(), land: pc.center, from: xz, floorY: fy) { q in
                    (!nav.ready || nav.open || nav.walkable(q.x, q.y)) && !self.intoUser(q)
                }
                nav.extra = exSaved
                if plan == nil, Dog.freeUse, let f = towerAll.first, simd_distance(f.center, pc.center) > 0.05 {      // 0.14.89 곧장 못 뛰면 맨 아래 발판부터
                    perchGoal = f; stairQ = Array(towerAll.dropFirst()); towerAll = []; return
                }
                guard let pl = plan else { badPerches.append((pc.center, s.now + 120)); perchGoal = nil; perchAim = nil; begin(.idle, for: 1); return }
                perchSpot = pl.takeoff; upPlan = (pc.center, pl.rim)
                phase = 1
                return
            }
            // 0.14.10: 앉은 내 곁 자리 (툭툭으로 부른 자리, 혼자 내 곁에 오를 때) — 내려앉을 자리부터 정하는 seatHop. 정한 계획은 뛸 때까지 그대로 씀.
            // 툭툭은 못 찾으면 까닭별 수와 함께 무릎이나 내 곁으로. 혼자 오르기는 못 찾으면 전과 같은 길(아래)로
            if pc.stair == 0, !pc.lap, let a = perchAim, perchCalled || s.userDepth(SIMD2<Float>(a.x, a.z), 0.6) > -0.1 {
                var t = SeatHop.Tally()
                if let hp = seatHop(pc, aim: a, tap: perchCalled, tally: &t) {
                    hopPlan = hp
                    perchSpot = hp.takeoff
                    phase = 1
                    return
                }
                if perchCalled { seatFallback("툭툭: 뛸 자리 못 찾음 (\(t.text))"); return }
                dbg("오르기: 내 곁 뛸 자리 못 찾음 (\(t.text)) — 전 방법으로")
            }
            // 0.14.89: 소파 곁에 놓은 물건(계단·캣타워 등)이 있으면 뛰는 길이 그것을 뚫지 않는 자리에서만 뜀. 그런 자리가 없으면 계단으로, 계단도 없으면 그만둠
            // (전엔 물건을 안 보고 가장 가까운 가장자리에서 뛰어, 계단을 안 쓰는 팸이 계단을 뚫고 지나갔음)
            if Dog.freeUse, pc.stair == 0, !pc.prop, !pc.lap, !pc.body, !pc.shelf {
                let near = itemsBy(pc)
                if !near.isEmpty {
                    if let p = leapSpot(pc, near, fy) { leapPlan = (pc.center, p.takeoff, p.land, p.rim); perchSpot = p.takeoff; phase = 1; return }
                    if let st = stairUp(pc) { stairWay = .step; used("계단 오르기", "leap→step"); startStairs(pc, st, .step); return }
                    dbg("오르기: 둘레 물건을 안 뚫고 뛸 자리 없음")
                    if perchCalled { seatFallback("툭툭: 둘레 물건에 막힘"); return }
                    badPerches.append((pc.center, s.now + 60)); perchGoal = nil; perchAim = nil; begin(.idle, for: 1); return
                }
            }
            // 면 가장자리 앞 바닥으로 — 오를 자리(내 곁)가 있으면 그 자리에서 가장 가까운 가장자리 앞
            var want: SIMD2<Float>
            if let a = perchAim {
                let d = a - pc.center
                let lx = simd_dot(d, pc.ax), lz = simd_dot(d, pc.az)
                let ex = pc.half.x - abs(lx), ez = pc.half.y - abs(lz)
                let out3 = ex < ez ? pc.ax * (lx < 0 ? -1 : 1) : pc.az * (lz < 0 ? -1 : 1)
                let o = SIMD2<Float>(out3.x, out3.z) * (max(0, min(ex, ez)) + 0.22)
                want = SIMD2<Float>(a.x, a.z) + o
                // 0.14.0: 두드린 자리 바로 앞이 내 다리(앉은 사람 몸 어림) 자리면, 가장자리를 따라 옆으로 비켜 선 곳에서 뜀 — 전엔 내 무릎 앞으로만
                // 가려다 막혀(3.5초 못 다가감) 그만두고 앞에 서서 쳐다보기만 했음 (이리와·톡톡으로 소파 위로 부를 때)
                let tan = simd_normalize(SIMD2<Float>(-o.y, o.x))
                let nav = s.room.nav
                let ex0 = nav.extra
                nav.extra = []
                let okAt = { (q: SIMD2<Float>) -> Bool in self.userDepth(q) <= 0 && (!nav.ready || nav.open || nav.walkable(q.x, q.y)) }
                if !okAt(want) {
                    for k in 1...8 {
                        let d = Float(k) * 0.08
                        let pick = [want + tan * d, want - tan * d].filter(okAt).min { simd_distance($0, xz) < simd_distance($1, xz) }
                        if let p = pick { want = p; break }
                    }
                }
                nav.extra = ex0
            } else {
                // 0.13.61: 면에서 내게 가장 가까운 가장자리 바로 앞 (긴 가구는 '가운데에서 짧은 반폭만큼'이 가구 안쪽이라 설 자리를 못 찾았음)
                let c = SIMD2<Float>(pc.center.x, pc.center.z)
                let q = nearestOn(pc), q2 = SIMD2<Float>(q.x, q.z)
                var o = xz - q2
                if simd_length(o) < 1e-3 { o = q2 - c }
                if simd_length(o) < 1e-3 { o = SIMD2<Float>(1, 0) }
                want = q2 + simd_normalize(o) * 0.22
            }
            if pc.stair > 0, let b = stairBoard { want = b }        // 0.14.89 다가온 쪽에서 올라섬
            guard let cell = s.room.nav.nearest(want.x, want.y, r: 8) else { perchAim = nil; begin(.idle, for: 1); return }
            perchSpot = s.room.nav.center(cell)
            // 0.13.46: 뛰어오를 자리와 면 사이에 벽이 있으면(벽 건너편 옆방 선반·가구) 면의 네 가장자리 앞 중 벽을 안 넘는 곳으로 — 없으면 안 오름
            if let m = s.room.nav.mask {
                let c2 = SIMD2<Float>(pc.center.x, pc.center.z)
                if m.crossesWall(perchSpot, c2) {
                    var alt: SIMD2<Float>?
                    for (ax, ex) in [(pc.ax, pc.half.x), (-pc.ax, pc.half.x), (pc.az, pc.half.y), (-pc.az, pc.half.y)] {
                        let w = c2 + SIMD2<Float>(ax.x, ax.z) * (ex + 0.22)
                        if let cl = s.room.nav.nearest(w.x, w.y, r: 2) {
                            let q = s.room.nav.center(cl)
                            if !m.crossesWall(q, c2) && (alt == nil || simd_distance(q, xz) < simd_distance(alt!, xz)) { alt = q }
                        }
                    }
                    guard let a = alt else { badPerches.append((c: pc.center, until: s.now + 120)); perchGoal = nil; perchAim = nil; begin(.idle, for: 1); return }
                    perchSpot = a
                }
            }
            phase = 1
        case 1:
            let r = travel(dt, to: perchSpot, reach: 0.08, fast: exFast(perchSpot))
            if r == -1 {
                if perchCalled && pc.stair == 0 { seatFallback("툭툭: 뛸 자리로 못 감"); return }      // 0.14.7
                // 0.14.89: 계단 없이 뛰려던 자리로 못 가면 계단으로
                if stairWay == .leap, pc.stair == 0, let st = stairUp(pc) { stairWay = .step; leapPlan = nil; used("계단 오르기", "leap→step"); startStairs(pc, st, .step); return }
                dbg("오르기: 뛸 자리로 못 감"); perchGoal = nil; perchAim = nil; begin(.idle, for: 1); return
            }
            if r == 1 { phase = 2; actT = 0 }
        case 2:
            // 0.14.8: 앉은 채 이 단계에 오면 face() 는 34~63° 어긋남에서 일어서지도 돌지도 않고 '아직'만 돌려줘 끝없이 앉아 있었음
            // (영상: 깨몽 perch 2 · sit 로 9초 넘게 그대로). 먼저 일어서고, 3초 안에 못 맞추면 그대로 다음 단계(10 — 뛰기 전 turnTo 가 마저 돎)
            if anim.posture != standName && !anim.moving {
                if !anim.busy && !baby { anim.setPosture(standName) }
                if actT < 3 { return }
            }
            if !face(leapPlan?.land ?? hopPlan?.land ?? perchAim ?? pc.center, dt, rate: 4) && actT < 3 { return }
            let h = pc.center.y - fy
            // 0.13.83: 붙여 둔 계단 — 뛰기엔 높거나 노견·강아지(계단이 있으면 늘)면 계단 앞으로 가서 한 칸씩
            if pc.stair == 0, h > jumpUpMax() || (stairWay == nil && (!cat || stage == .senior)), let st = stairUp(pc) {
                stairQ = Dog.stairSkipOn && stairTucked(pc, st, limit: jumpUpMax()) ? [pc] : [st.hi, pc]      // 0.14.86 윗칸이 소파 면에 덮였으면 아랫칸에서 바로
                perchGoal = st.lo; perchAim = st.lo.center
                phase = 0
                return
            }
            if h > jumpUpMax() {
                perchGoal = nil
                if perchAim != nil && !cat {
                    // 내 곁에 오르고 싶은데 아직 못 오르는 높이 (어린 강아지): 앉아 올려다보며 낑낑 — 안아 올려 달라고 (0.13.30)
                    anim.setPosture("sit"); anim.overlay("look_up"); whine()
                    perchAim = nil
                    begin(.idle, for: Double.random(in: 4...7, using: &Rng.g))
                } else { perchAim = nil; anim.overlay("look_up"); begin(.idle, for: 2) }
                return
            }
            if let up = upPlan, simd_distance(up.c, pc.center) < 0.01 {
                // 정의서로 고른 뛸 자리에 왔음 — 지금 선 자리에서 다시 재어(몇 cm 비켜 섰을 수 있음) 뚫지 않는 높이로
                if others.contains(where: { simd_distance($0.pos, pc.center) < 0.16 * $0.size + 0.14 * g }) {
                    upPlan = nil; perchGoal = nil; perchAim = nil; begin(.idle, for: 2); return       // 다른 팸이 그 면에 있음
                }
                fromP = pos; toP = pc.center
                plannedRim = Fit.hopRim(petBody, from: pos, to: toP, items: propItems()) ?? up.rim
                upPlan = nil
                phase = 10; actT = 0
                return
            }
            // 0.14.89: 둘레 물건을 비켜 고른 자리 — 지금 선 자리에서 다시 재어 뜀
            if let lp = leapPlan, simd_distance(lp.pc, pc.center) < 0.01 {
                leapPlan = nil
                guard let rim = Fit.hopRim(petBody, from: pos, to: lp.land, items: itemsBy(pc)), landFree(lp.land), !jumpBlocked(pos, lp.land) else {
                    dbg("오르기: 뛰기 직전 자리가 막힘"); perchGoal = nil; perchAim = nil; begin(.idle, for: 1.5); return
                }
                plannedRim = rim
                fromP = pos; toP = lp.land
                phase = 10; actT = 0
                return
            }
            // 0.14.10: seatHop 으로 정한 계획대로 — 지금 선 자리에서 같은 검사(SeatHop.jumpClear)·다른 팸·벽만 다시 봄. 걸리면 이 자리에서 한 번 다시 계획
            if let hp = hopPlan, simd_distance(hp.pc, pc.center) < 0.01, !pc.lap, pc.stair == 0 {
                hopPlan = nil
                var why: String?
                if !SeatHop.jumpClear(hopCaps(hp.tap), from: xz, land: SIMD2<Float>(hp.land.x, hp.land.z), g: g) { why = "뛰는 길이 내 몸에 걸림" }
                else if !landFree(hp.land) { why = "내려앉을 자리에 다른 팸·물건" }
                else if jumpBlocked(pos, hp.land) { why = "뛰는 길이 벽·가구에 막힘" }
                if let why {
                    if !hopRetried { hopRetried = true; phase = 0; dbg("오르기: 뛰기 직전 \(why) → 이 자리에서 다시 계획"); return }
                    if perchCalled { seatFallback("툭툭: 뛰기 직전 \(why)"); return }
                    dbg("오르기: 뛰기 직전 \(why) — 그만둠")
                    perchGoal = nil; perchAim = nil; begin(.idle, for: 2); return
                }
                fromP = pos; toP = hp.land
                phase = 10; actT = 0
                return
            }
            fromP = pos
            let c = perchAim ?? SIMD3<Float>(pc.center.x, pc.center.y, pc.center.z)
            let v = c - pos
            let hl = max(1e-3, simd_length(SIMD2<Float>(v.x, v.z)))
            let dir = SIMD2<Float>(v.x, v.z) / hl
            if pc.lap {
                let inset: Float = min(hl, 0.30)
                toP = SIMD3<Float>(pos.x + dir.x * inset, pc.center.y, pos.z + dir.y * inset)
                // 0.14.12 (2): 무릎에 다른 팸이 있으면 오르지 않음 (내 곁으로)
                if lapTaken(pc) || !landFree(toP) {
                    dbg("오르기: 무릎에 다른 팸이 있어 그만둠")
                    perchGoal = nil; perchAim = nil; perchCalled = false
                    begin(.come); phase = 0
                    return
                }
            } else {
                // 0.13.31: 면 가장자리에서 몸 길이 반 + 10cm 안쪽에 내려앉음 (예전엔 가장자리 앞 바닥에서 30cm 만 들어가, 면 경계에 반쯤 걸쳤음).
                // 네 발이 다 면 위인지 스캔 면으로 확인해 모자라면 더 안쪽으로
                var edgeK = hl
                var k: Float = 0
                while k < hl {
                    let q = SIMD3<Float>(pos.x + dir.x * k, pc.center.y, pos.z + dir.y * k) - pc.center
                    if abs(simd_dot(q, pc.ax)) < pc.half.x && abs(simd_dot(q, pc.az)) < pc.half.y { edgeK = k; break }
                    k += 0.02
                }
                let land = min(hl, edgeK + 0.13 * g + 0.10)
                var t = SIMD3<Float>(pos.x + dir.x * land, pc.center.y, pos.z + dir.y * land)
                // 0.13.42: 실제로 디딜 면(스캔 그물)이 있고 다른 팸이 없는 자리에만 내려앉음. 면 사각형(인식된 평면의 둘레 사각형)은
                // 소파+스툴처럼 'ㄱ'자 면이면 빈 바닥 위까지 덮어, 예전엔 디딜 곳을 못 찾아도 그대로 뛰어 허공에 섰음 (wholeOn 실패를 무시)
                if pc.stair > 0 {
                    t = pc.center                                   // 계단 칸 가운데 (칸이 몸보다 짧아 네 발 확인은 하지 않음)
                    if stairWay == .top, pc.stair == 2 { plannedRim = Fit.hopRim(petBody, from: pos, to: t, items: propItems()) ?? 0 }      // 0.14.89 아랫칸을 넘는 높이
                } else if pc.shelf {
                    if !landFree(t) { dbg("오르기: 내려앉을 자리에 다른 팸·물건이 있어 그만둠"); perchGoal = nil; perchAim = nil; begin(.idle, for: 2); return }
                } else if let w = landing(pc, near: t) {
                    if simd_distance(SIMD2<Float>(w.x, w.z), xz) > 0.75 && perchAim == nil {
                        // 디딜 곳이 멀면 그 곁 가장자리 앞으로 다시 걸어감 (한 번만)
                        perchAim = w; phase = 0; return
                    }
                    t = w
                } else {
                    if perchCalled { seatFallback("툭툭: 그 자리에 디딜 면이 없음"); return }      // 0.14.7
                    dbg("오르기: 디딜 면을 못 찾아 그만둠")
                    badPerches.append((pc.center, s.now + 180))
                    perchGoal = nil; perchAim = nil; anim.overlay("look_up"); begin(.idle, for: 2); return
                }
                // 내 몸을 지나거나 내 몸 자리에 내려앉게 되면 오르지 않음 (0.13.31: 바닥에 앉은 내 뒤 스툴로 뛰어올라 내 몸 속 어깨 높이에 섰음)
                let mid = (SIMD2<Float>(pos.x, pos.z) + SIMD2<Float>(t.x, t.z)) * 0.5
                if s.userDepth(SIMD2<Float>(t.x, t.z), 0.10 * g) > -0.02 || s.userDepth(mid, 0.08 * g) > 0 {
                    if perchCalled { seatFallback("툭툭: 뛰는 길이 내 몸에 걸림"); return }      // 0.14.7: 그만두지 않고 무릎이나 내 곁으로
                    dbg("오르기: 내려앉을 자리·뛰는 길이 내 몸에 걸려 그만둠")
                    perchGoal = nil; perchAim = nil; begin(.idle, for: 2); return
                }
                if jumpBlocked(pos, t) {     // 벽·높은 가구를 뚫고 뛰지 않음 (0.13.46, 0.13.72 기둥)
                    if perchCalled { seatFallback("툭툭: 뛰는 길이 벽·가구에 막힘"); return }      // 0.14.7
                    dbg("오르기: 뛰는 길이 벽·가구에 막혀 그만둠")
                    badPerches.append((pc.center, s.now + 120)); perchGoal = nil; perchAim = nil; begin(.idle, for: 1); return
                }
                toP = t
            }
            // 0.13.63: 디딜 자리(가운데에서 비켜 났을 수 있음)를 바라본 뒤 뜀 — 옆으로 뛰어오르지 않게
            phase = 10; actT = 0
        case 10:
            // 0.13.64: 벽 너머로는 뛰지 않음 (마지막 확인 — 면이 벽 너머에 걸쳐 있어도)
            if jumpBlocked(pos, toP) {
                badPerches.append((pc.center, s.now + 300)); onPerch = nil; perchGoal = nil; perchAim = nil; begin(.idle, for: 0.5); return
            }
            if !turnTo(toP, dt, tol: 0.25, giveUp: actT > 6) { return }
            // 0.14.12 (2): 뛰기 바로 전에 내려앉을 자리를 한 번 더 — 돌아서는 사이 다른 팸이 그 자리로 왔을 수 있음 (계단 칸은 칸이 좁아 따로 안 봄)
            if pc.stair == 0 && !landFree(toP) {
                dbg("오르기: 뛰기 직전 내려앉을 자리에 다른 팸")
                perchGoal = nil; perchAim = nil; perchCalled = false; begin(.idle, for: 1.5); return
            }
            if pos.y - (s.room.floorY ?? pos.y) < 0.1 { floorRef = xz }     // 0.13.81: 바닥에서 뛰어오른 자리 — 내려앉을 바닥이 이어져 있는지 볼 기준
            playHop(toP.y - pos.y)
            phase = 3; actT = 0
        case 3:
            let u = min(1, max(0, (actT - hopLift) / hopAir))     // 0.13.81: 웅크려 힘 모으는 .34초 뒤 떠서 .78초에 닿음 (jump_up·jump_down 과 맞춤). 0.13.83: 계단 한 칸은 짧게
            // 0.13.63 뛰는 길: 오를 땐 먼저 높이 오르고(빨리 올라 늦게 멈춤) 면 높이보다 조금(높이의 12% + 5cm) 더 떴다가 내려앉음 —
            // 전엔 높이를 고르게(smoothstep) 올려, 가로로 면 가장자리를 지날 때 아직 면 높이보다 낮아 가장자리를 뚫고 지나갔음.
            // 내려갈 땐 거꾸로 위에서 머물다 나중에 떨어짐 (위 면 가장자리를 뚫지 않게)
            let dh = toP.y - fromP.y
            let e: Float = dh >= 0 ? 1 - (1 - u) * (1 - u) * (1 - u) : u * u * u
            // 0.13.90: 더 띄울 높이는 정의서 검사로 고른 값(plannedRim — 물건 면으로 뛸 때만, 그 밖엔 0). 0.13.88 해먹 '20cm' 따로 맞춤은 없앰
            let rim: Float = plannedRim
            let arc: Float = ((dh >= 0 ? 0.05 + 0.12 * dh : 0.04) + rim) * sin(.pi * u)
            // 0.13.90: 내릴 땐 앞으로 먼저 나간 뒤 떨어짐 (정의서 Fit.hopUp 과 같은 식) — 가로를 고르게 옮기면 엉덩이가 떠난 발판 위에 남은 채
            // 내려가 그 발판을 뚫었음 (캣타워 위 발판 → 아래 발판)
            let hz: Float = dh >= 0 ? u : 1 - (1 - u) * (1 - u)
            pos = fromP + (toP - fromP) * hz
            pos.y = fromP.y + dh * e + arc
            // 0.13.64: 발이 닿는 순간(뛰는 길 끝 0.7초)에 쿵 — 전엔 0.9초(닿고 0.2초 뒤)에 나서 무게감이 덜했음
            if u >= 1 && !landThumped { landThumped = true; fx("thump", gain: pc.lap ? -32 : -26) }
            if actT > hopEnd {     // 0.13.81: 닿은 뒤 웅크려 힘 죽이고 일어설 때까지
                landThumped = false
                // 계단 오르는 중: 다음 칸(또는 소파)으로 이어 오름 (0.13.83)
                if !stairQ.isEmpty {
                    onPerch = pc; perchAim = nil
                    var q = stairQ
                    let nx = q.removeFirst()
                    stairQ = []
                    if hopShelf(nx) { stairQ = q; return }
                    if Dog.freeUse, pc.stair == 1, nx.stair == 0, let up = stairMate(pc, 2), hopShelf(up) { stairQ = [nx]; return }      // 0.14.89 건너뛰기가 막히면 윗칸을 거침
                    // 0.14.5: 캣타워 발판 사다리 — 다음 칸으로 못 뛰면(뛰는 길이 다른 발판·기둥에 막힘) 그 위 칸을 봄 (계단 칸은 전처럼 그 자리에서 멈춤)
                    if nx.prop && nx.stair == 0 {
                        while !q.isEmpty {
                            let n2 = q.removeFirst()
                            if n2.center.y - pc.center.y <= jumpUpMax(), hopShelf(n2) { stairQ = q; return }
                        }
                    }
                }
                if pc.stair > 0 {
                    // 계단 칸: 쉬지 않고 곧 다음 칸으로 (서서 잠깐)
                    onPerch = pc; phase = 4; perchAim = nil
                    anim.setPosture(standName)
                    until = s.now + Double.random(in: 0.15...0.45, using: &Rng.g)
                    return
                }
                onPerch = pc; phase = 4; perchAim = nil
                perchVisits.removeAll { s.now - $0.at > 300 }; perchVisits.append((pc.center, s.now))
                if pc.shelf {
                    // 가상 선반·창턱 (0.13.40): 좁은 선반 위에서 벽을 따라 몸을 돌린 뒤 앉음 (벽을 향해 선 채 머리가 벽에 묻히지 않게)
                    phase = 8; actT = 0
                    until = s.now + Double.random(in: pc.window ? 12...30 : (s.explorePid == pid ? 3...8 : 8...20), using: &Rng.g)   // 탐험 중 선반은 잠깐 둘러보고 이어 감 (0.13.45)
                    return
                }
                if pc.lap {
                    // 무릎 위: 식빵 자세나 웅크려 오래 (2~7분), 골골. 친한 고양이는 먼저 꾹꾹이 (0.13.44)
                    if !startLapKnead() { anim.setPosture(Bool.random(using: &Rng.g) ? "loaf" : "curl") }
                    until = s.now + Double.random(in: 120...420, using: &Rng.g)
                } else {
                    if s.explorePid == pid {
                        // 탐험 중 가구 위 (0.13.45): 오래 눕지 않고 앉아 둘러봄 4~12초 — 그다음 이어 뛰거나 내려옴 (전엔 1~3분 누워 있었음)
                        // 0.13.63: 앉기 전에 트인 쪽(방 안쪽·벌레 쪽)으로 돌아섬 — 내려앉은 방향 그대로 벽을 보고 멍하니 앉아 있었음
                        // 0.13.80: 내려앉은 뒤 늘 앉지 않음 — 기운·나이만큼 선 채 둘러보다(1~3초) 곧 이어 뛰거나 내려감, 아니면 앉기·식빵.
                        // 전엔 탐험 중 가구에 오르면 100% 앉거나 식빵이었음
                        let pep = min(1, pet.energy * 2) * (stage == .senior ? 0.5 : 1)
                        if Float.random(in: 0...1, using: &Rng.g) < 0.2 + 0.35 * pep {
                            perchPose = "stand"; until = s.now + Double.random(in: 1.2...3.2, using: &Rng.g)
                        } else {
                            perchPose = Bool.random(using: &Rng.g) ? "sit" : "loaf"; until = s.now + Double.random(in: 4...12, using: &Rng.g)
                        }
                        perchLook = openDir(onPerch: true)
                        if min(pc.half.x, pc.half.y) < 0.14 {             // 좁은 면: 긴 쪽을 따라 (지금 보는 쪽에 가까운 방향)
                            let la = pc.half.x >= pc.half.y ? pc.ax : pc.az
                            perchLook = pos + la * ((simd_dot(fwd, la) >= 0 ? 1 : -1) * 0.5)
                        }
                        if perchLook != nil { phase = 11; actT = 0; return }
                        if let pp = perchPose, pp != "stand" { anim.setPosture(pp) }
                    } else if pc.prop, let hm = hammockAt(pc.center) {
                        // 해먹 (0.14.9): 천 긴 쪽으로 돌아앉은 뒤 웅크림 — 뛰어온 방향 그대로 누워 몸이 천 짧은 쪽(30cm)으로 걸쳐 천 밖으로 나갔고,
                        // 처짐이 몸 테두리에 맞춰 깊어져 가운데가 3cm 남짓 떠 보였음 (긴 쪽이면 1cm 남짓)
                        // 창가 해먹 (0.13.84): 햇볕 쬐며 바깥 구경 → 웅크려 낮잠 (3~10분)
                        until = s.now + Double.random(in: pc.window && cat ? 180...600 : (cat ? 60...200 : 30...120), using: &Rng.g) * (Dog.freeUse ? ItemUse.stay(useWhy("hammock")) : 1)
                        if Dog.freeUse && cat { perchPose = useWhy("hammock").tired || rnd() < 0.35 + 0.3 * (1 - pet.energy) ? "curl" : "loaf"; used("해먹", perchPose!) }
                        else { perchPose = cat ? (Bool.random(using: &Rng.g) ? "loaf" : "curl") : (Bool.random(using: &Rng.g) ? "rest" : "curl") }
                        perchLook = pos + hammockLong(hm) * 0.5
                        phase = 11; actT = 0
                        return
                    } else if Dog.freeUse {
                        // 0.14.89: 고단하면 말고 누워 오래, 말똥하면 앉아 둘러보다 금방
                        let y = useWhy("perch")
                        anim.setPosture(ItemUse.pick(ItemUse.restPose(y, look: pc.window), rnd()) ?? "sit")
                        until = s.now + Double.random(in: cat ? 60...200 : 30...120, using: &Rng.g) * ItemUse.stay(y)
                    } else {
                        anim.setPosture((cat ? ["loaf", "curl", "sit", "down"] : ["rest", "curl", "sit", "sploot"]).randomElement(using: &Rng.g) ?? "rest"); until = s.now + Double.random(in: cat ? 60...200 : 30...120, using: &Rng.g)
                    }
                }
            }
        case 4:
            // 0.13.75: 쉬는 자리(가구 위)에서 선 채 4초 넘게 가만히 있으면 앉거나 엎드림 — 내려앉으며 정한 자세가 다른 일(바라보기 등)로
            // 서기로 바뀐 뒤 그대로 남아, 소파 위에 1분 넘게 선 채 아무것도 안 했음(테스트 모드 'perch 4 · stand')
            if !pc.lap, anim.posture == standName, anim.settled, !baby {
                if perchStandAt == 0 { perchStandAt = s.now }
                if s.now - perchStandAt > 4 {
                    perchStandAt = 0
                    let ex = s.explorePid == pid
                    anim.setPosture(cat ? ((ex ? ["loaf", "sit"] : ["loaf", "curl", "sit"]).randomElement(using: &Rng.g) ?? "loaf") : ((ex ? ["sit", "down"] : ["rest", "sit", "down"]).randomElement(using: &Rng.g) ?? "sit"))
                }
            } else { perchStandAt = 0 }
            if pc.lap {
                // 무릎: 내가 일어서거나 자리를 옮기면 바로 내려옴. 있는 동안 골골
                let still = lapStill(pc)
                if !still {
                    // 내 몸 위에 내려놓인 팸: 내가 일어서거나 옮겨 앉으면 몸이 사라진 자리에 떠 있지 않게 바로 떨어져 내려옴 (0.13.11)
                    if pc.body { onPerch = nil; perchGoal = nil; vy = 0; begin(.fall); anim.setPosture(standName); return }
                    anim.setPosture("stand"); phase = 5; return
                }
                if cat { purrUntil = max(purrUntil, s.now + 1.5) }
                lapKneadTick()
            }
            // 0.14.11: 같은 높이 자리(해먹·선반·소파 등 perch)에서 다른 팸과 몸이 3cm 넘게 겹친 채 1.5초 넘으면 둘 중 하나(이름표 순)가 내려감.
            // 팸이 이미 있는 해먹에 다른 팸을 내려놓으면 둘이 14~17cm 겹친 채 1분 가까이 누워 있었음 (화면 없는 시뮬레이션 hammock 장면).
            // 무릎·내 몸 자리는 빼고, 종·자리마다 따로 두지 않음
            if !pc.lap && !pc.body {
                // 0.14.11 (15): 나중에 온 팸이 0.5초 안에 비킴 — 전엔 이름표 순으로 1.5초를 기다려, 먼저 쉬던 팸이 일어나 내려가기도 하고 내려가는 동작까지
                // 겹침이 3~7초 이어졌음 (시뮬레이션 hammock: 겹침 5번, 이어진 시간 20초)
                // 0.14.11 (19): 같은 높이인지는 몸 높이 띠(발~키)가 3cm 넘게 겹치는지로 (감시·안긴 팸 막기와 같은 셈). 전엔 발 높이 차 8cm 안만 봐,
                // 해먹은 무거운 팸 쪽이 더 처져 말티즈·코카가 19cm 겹친 채 45초 누워 있어도 '같은 자리'로 안 봤음 (시뮬레이션 hammock)
                // 0.14.11 (20): 다른 팸이 자리에 있기만 하면(perch 가 아닌 일 — 쉬기·바라보기 등 — 이어도) 봄, 나중에 왔는지는 자리에 오른 때로.
                // 전엔 상대가 perch 일 때만, 하는 일 시간(actT, 단계마다 0)으로 봐 해먹 위 두 팸이 14cm 겹친 채 15초 (시뮬레이션 hammock)
                let near = others.filter { $0.perchedAt != nil && gap(to: $0) < -0.03
                    && min(pos.y + 0.28 * size, $0.pos.y + 0.28 * $0.size) - max(pos.y, $0.pos.y) > 0.03 }
                let crowd = near.contains { $0.perchAge > perchAge + 0.5 || (abs($0.perchAge - perchAge) <= 0.5 && $0.pid < pid) }
                if let o = near.first, !crowd, s.now > perchCrowdLogAt {
                    perchCrowdLogAt = s.now + 10
                    s.simLog?.append(String(format: "%@ 자리 겹침, 그대로: %@ %@ · 오른 지 %.1f초 / 나 %.1f초", pet.name, o.pet.name, String(describing: o.act), o.perchAge, perchAge))
                }
                perchCrowdT = crowd ? perchCrowdT + dt : 0
                if perchCrowdT > 0.5 { perchCrowdT = 0; until = min(until, s.now); dbg("자리: 다른 팸과 겹침 → 내려감"); s.simLog?.append("\(pet.name) 자리 겹침 → 내려감") }
            }
            if pc.stair > 0 && s.now > until { stairStepOff(pc); return }
            if s.now > until || needGo || (pet.food < 0.3 && s.own("bowl_food", pid)?.fill ?? 0 > 0.05) {
                // 0.13.60: 내려가기 전, 지금 선 면 기준으로 곁에 더 높은 면(한 번에 뛰는 높이 안)이 있으면 마음 내키는 만큼 이어 뛰어오름 —
                // 탐험·현실, 선반·가구 모두. 내려올 땐 곁에 낮은 면이 있으면 계단처럼 한 칸씩 (뛰어내리기엔 높으면 꼭 그쪽으로)
                if s.now > until, !pc.lap, !pc.body, act == .perch {
                    let fy0 = s.room.floorY ?? pos.y
                    let ex = s.explorePid == pid
                    let hops = perchHops(pc)
                    let upP: Float = ex ? 0.75 : (cat ? 0.3 : 0.08)        // 탐험: 곁에 더 높은 면이 있으면 대개 이어 오름 (0.13.63)
                    if Float.random(in: 0...1, using: &Rng.g) < upP, let up = pickHop(hops.up), hopShelf(up) { return }
                    let tooHigh = pos.y - fy0 > jumpDownMax()
                    if tooHigh || Float.random(in: 0...1, using: &Rng.g) < (cat ? 0.6 : 0.4), let dn = pickHop(hops.down), hopShelf(dn) { return }
                }
                anim.setPosture("stand"); phase = 5
            }
        case 5:
            // 0.13.70: '자리 잡힘'(settled)은 걸음이 없어야 참인데, 아래 face() 가 제자리 돌기 걸음을 거는 순간 다음 화면부터 거짓이 돼
            // 여기서 돌아가 버려, 도는 걸음만 남은 채 몸은 안 돌고 끝없이 발을 굴렀음(테스트 모드 'perch 5 · pivot_r · 도는 중')
            if !anim.settled && !turnGait { return }
            let hi = (cat ? 1.1 : 0.62) * g + 0.25 + (stairDown(onPerch ?? pc) != nil ? 0.3 : 0)
            // 0.13.26: 너무 높아도 세 번 낑낑댄 뒤(약 1분)엔, 뛰어내릴 만한 높이(한도의 1.6배 안)면 조심스럽게 내려옴 —
            // 예전엔 안아 내려 줄 때까지 끝없이 기다려, 놓아 둔 지 오래돼도 아예 안 내려온다고 보였음
            // 0.13.45: 탐험 중엔 낑낑대며 기다리지 않음 (높은 가구에서 시작해 1분 넘게 안 내려왔음)
            // 0.13.60: 바닥까지 뛰어내리기엔 높으면 먼저 곁의 낮은 면을 거쳐 내려옴 (올라온 길로 — 탁자 → 의자 → 바닥)
            if pos.y - fy > hi && !baby, let dn = pickHop(perchHops(onPerch ?? pc).down), hopShelf(dn) { return }
            if pos.y - fy > hi && !baby && (perchWhines >= 3 || s.explorePid == pid) && pos.y - fy < hi * 1.6 { jumpDown(toward: perchSpot); return }
            if pos.y - fy > hi || baby {
                // 너무 높음: 내려다보며 낑낑, 안아 내려 주길 기다림
                perchWhines += 1
                anim.setPosture(baby ? "newborn" : "sit")
                anim.overlay("look_down")
                whine()
                phase = 4
                until = s.now + Double.random(in: 15...30, using: &Rng.g)
                return
            }
            // 뛰어내릴 쪽으로 돌기 — 2.5초 안에 못 돌면(바로 아래라 방향이 흔들리는 등) 그대로 뛰어내림 (0.13.31: 제자리걸음 무한 반복)
            // 면 위면 내려갈 자리 고르기·가장자리까지 걷기·그쪽으로 돌기를 아래(jumpDown → 7)에서 한 번에 — 여기서 먼저 옛 자리 쪽으로 돌고
            // 7 에서 새로 고른 자리 쪽으로 또 돌아 두 번 발을 굴렀음
            if let pc2 = onPerch { onPerch = pc2; phaseT = 0; if turnGait { turnGait = false; anim.setGait(nil) }; jumpDown(toward: perchSpot); return }
            if phaseT == 0 { phaseT = s.now }
            if !face(SIMD3<Float>(perchSpot.x, pos.y, perchSpot.y), dt, rate: 4) && s.now - phaseT < 2.5 { return }
            phaseT = 0
            anim.play("jump_down", then: "stand")
            fromP = pos
            toP = SIMD3<Float>(perchSpot.x, fy, perchSpot.y)
            onPerch = nil
            phase = 6; actT = 0
        case 13:
            // 0.14.9 해먹에 내려놓임: 처진 천을 따라 천 가운데로 미끄러져 들어가며(0.8초 남짓) 천 긴 쪽으로 돌아누움 — 높이는 천을 따라
            guard let hg = hamGoal, let hm = hammockAt(pc.center) else { hamGoal = nil; phase = 4; return }
            let k = min(1, dt * 3.5)
            let dv = hg.c - xz, da = Q.adiff(hg.yaw, yaw)
            pos.x += dv.x * k; pos.z += dv.y * k
            yaw += da * k
            pos.y = hm.hammockSurface(xz)
            if (simd_length(dv) < 0.005 && abs(da) < 0.03) || actT > 2.5 {
                pos.x = hg.c.x; pos.z = hg.c.y; yaw = hg.yaw; pos.y = hm.hammockSurface(xz)
                hamGoal = nil
                phase = 4
            }
        case 11:
            // 가구 위에서 트인 쪽으로 돌아선 뒤 앉음 (0.13.63)
            if let t = perchLook, actT < 0.05, !perchBodyFits(atan2(t.x - pos.x, t.z - pos.z)) { perchLook = nil }     // 0.13.80: 돌아앉으면 곁 기둥에 묻힘 → 그대로
            if let t = perchLook, !turnTo(t, dt, giveUp: actT > 4) { return }
            perchLook = nil
            let pp = perchPose ?? (Bool.random(using: &Rng.g) ? "sit" : "loaf")
            if pp != "stand" { anim.setPosture(pp) }
            perchPose = nil
            phase = 4
        case 8:
            // 선반 위: 벽을 따라 (지금 바라보는 쪽에 가까운 방향으로) 돌고 앉음 — 창턱이면 바깥을 보며 식빵·앉기
            var sg: Float = simd_dot(fwd, pc.ax) >= 0 ? 1 : -1
            // 0.13.80: 그쪽으로 돌면 몸이 곁 기둥·벽에 묻히면 반대쪽으로 (둘 다 안 되면 돌지 않음)
            let ya = atan2(pc.ax.x * sg, pc.ax.z * sg)
            if actT < 0.05 && !perchBodyFits(ya) { sg = -sg }
            if perchBodyFits(atan2(pc.ax.x * sg, pc.ax.z * sg)) && !turnTo(pos + pc.ax * (sg * 0.5), dt, giveUp: actT > 5) { return }
            // 탐험 중엔 웅크려 자는 듯한 자세(curl·down) 없이 앉거나 식빵으로 둘러봄 (0.13.60: 선반에 올라 자는 것처럼 보였음)
            // 0.13.80: 탐험 중 선반에선 선 채 잠깐 둘러보고 이어 가기도 (기운만큼) — 늘 앉지 않게
            if s.explorePid == pid && !pc.window && Float.random(in: 0...1, using: &Rng.g) < 0.15 + 0.3 * min(1, pet.energy * 2) {
                until = min(until, s.now + Double.random(in: 1.2...3, using: &Rng.g))
            } else {
                anim.setPosture(pc.window || s.explorePid == pid ? (Bool.random(using: &Rng.g) ? "loaf" : "sit") : (["loaf", "sit", "curl", "down"].randomElement(using: &Rng.g) ?? "loaf"))
            }
            phase = 4
        case 12:
            // 물건 면 위를 걸어 정의서로 고른 뛸 자리까지 (0.13.90) — 3초 넘으면 그 자리에서
            let e2 = SIMD2<Float>(edgeP.x, edgeP.z), d = simd_distance(xz, e2)
            if d > 0.03 && actT < 3 {
                if !face(SIMD3<Float>(edgeP.x, pos.y, edgeP.z), dt, rate: 4) { return }
                if !anim.moving { anim.setGait(gaitName(0)) }
                let st = min(d, abs(anim.speed) * dt)
                pos.x += (e2.x - xz.x) / d * st; pos.z += (e2.y - xz.y) / d * st
                return
            }
            if anim.moving { anim.setGait(nil) }
            fromP = pos
            phase = 9; actT = 0
        case 9:
            // 선반 → 더 높은 선반 (0.13.40): 오를 쪽을 보고 뛰어오름
            if !turnTo(toP, dt, giveUp: actT > 8) { return }
            // 0.14.86 (443 기록 타샤·은비: 캣타워에서 타샤가 돌아서는 1초 사이 은비가 그 발판에 내려앉았는데 그 위로 뛰어내려 13cm 겹침)
            if Dog.perchWayOn, let back = hopFrom, !pc.lap, spotTaken(toP) {
                stairQ = []
                onPerch = back; perchGoal = back; phase = 4; actT = 0
                until = s.now + Double.random(in: 2...4, using: &Rng.g)
                return
            }
            if s.walkWorld?.hidesReal == true { fromP = pos }     // 0.14.4: 돌며 곁의 높은 면에서 비켜 디딘 자리에서 뜀 (전 자리로 순간 이동하지 않게)
            playHop(toP.y - pos.y)     // 한 칸 아래 선반으로는 뛰어내리는 동작 (0.13.45), 계단 한 칸은 디뎌 오르내리기 (0.13.83)
            phase = 3; actT = 0
        case 7:
            // 면 위를 걸어 가장자리 안쪽까지 (걸음 빠르기만큼 — 미끄러지지 않게), 3초 넘으면 그 자리에서
            let e2 = SIMD2<Float>(edgeP.x, edgeP.z), d = simd_distance(xz, e2)
            if d > 0.03 && actT < edgeWalk {
                if !face(SIMD3<Float>(edgeP.x, pos.y, edgeP.z), dt, rate: 4) { return }
                if !anim.moving { anim.setGait(gaitName(0)) }
                let st = min(d, abs(anim.speed) * dt)
                pos.x += (e2.x - xz.x) / d * st; pos.z += (e2.y - xz.y) / d * st
                if let hm = hammockAt(pc.center) { pos.y = hm.hammockSurface(xz) }       // 해먹: 천을 따라 (0.13.88)
                return
            }
            if anim.moving { anim.setGait(nil) }
            // 계단 쪽 가장자리에 왔으면 윗칸으로 내려섬 (0.13.83)
            if let h = stairPend {
                stairPend = nil
                onPerch = pc
                if hopShelf(h) { stairQ = []; return }
                onPerch = nil
            }
            // 내려다보고 뛰어내릴 쪽으로
            // 0.13.63: 다 돌 때까지 (전엔 4.5초가 지나면 보던 쪽 그대로 — 옆·뒤로 뛰어내렸음)
            if !turnTo(SIMD3<Float>(perchSpot.x, pos.y, perchSpot.y), dt, tol: 0.25, giveUp: actT > 10) { return }
            // 0.14.81 (439 기록 타샤: 꾹꾹이하던 스타 위로 뛰어내려 10cm 겹침): 자리를 고른 뒤 걷고 도는 2~3초 사이 다른 팸이 그 자리로 왔으면 다시 고름.
            // 세 번 골라도 차 있으면 위에서 잠깐 더 쉬었다 내려옴 (뛰어오를 때는 0.14.12 부터 이렇게 봄)
            if others.contains(where: { $0.entity.isEnabled && $0.act != .held && abs($0.pos.y - toP.y) < 0.25 && simd_distance($0.xz, perchSpot) < 0.16 * $0.size + 0.14 * g }) {
                onPerch = pc
                if pc.stair == 2 { downWait = 0; stairStepOff(pc); return }        // 0.14.89 윗칸에서 바로 내리려던 바닥이 차 있음 → 아랫칸으로
                if downWait < 3 { downWait += 1; jumpDown(toward: perchSpot); return }
                downWait = 0
                phase = 4; actT = 0; until = s.now + Double.random(in: 3...6, using: &Rng.g)
                return
            }
            downWait = 0
            fromP = pos
            // 0.14.81: 내려앉는 높이는 발이 닿을 바닥(매트 위면 매트 윗면) — 전엔 늘 맨바닥 높이라 매트 위로 내리면 발이 묻혔다 올라왔음
            let lh = landHeights(perchSpot, from: xz)
            let low = min(toP.y, min(lh.x, lh.y)), topY = (lh.x + lh.y) / 2
            toP = SIMD3<Float>(perchSpot.x, topY - low < 0.06 ? max(toP.y, topY) : toP.y, perchSpot.y)
            onPerch = nil
            anim.play("jump_down", then: "stand")
            phase = 6; actT = 0
        default:
            // 무게대로 떨어지는 포물선 (0.2초 웅크렸다 살짝 앞으로 뛰어 떨어짐). 가로는 고르게, 세로는 위로 0.8m/s 로 뜬 뒤 중력
            // 0.13.90: 위로 뜨는 빠르기는 정의서 검사로 고른 값(plannedVy — 물건 면에서 내릴 때, 그 밖엔 0.8). 0.13.88 해먹 '1.7' 따로 맞춤은 없앰
            let h = max(0.05, fromP.y - toP.y), vy0: Float = plannedVy
            let air = (vy0 + (vy0 * vy0 + 2 * 9.8 * h).squareRoot()) / 9.8
            let t = max(0, actT - 0.38)     // 0.13.81: 내려다보며 웅크렸다(.25초) 밀어 나감 — jump_down 과 맞춤
            let u = min(1, t / air)
            pos.x = fromP.x + (toP.x - fromP.x) * u
            pos.z = fromP.z + (toP.z - fromP.z) * u
            pos.y = max(toP.y, fromP.y + vy0 * min(t, air) - 4.9 * min(t, air) * min(t, air))
            if t >= air && !landThumped { landThumped = true; fx("thump", gain: -24) }          // 닿는 순간 (0.13.64: 0.3초 늦었음)
            if t > air + 0.5 { landThumped = false; perchGoal = nil; perchAim = nil; begin(.idle, for: 1) }
        }
    }
    private var fromP = SIMD3<Float>(0, 0, 0), toP = SIMD3<Float>(0, 0, 0)
    /// 냄새 맡을 때 (0.13.91 smellTreats) · 캣타워 방울 놀이 (pomStep)
    private var smellAt: Double = 0
    /// 캣휠 한 번 타기 (0.14.0): 사람이 올려놓았는지 · 이번에 내달릴 수 있는지(기운·나이로 뽑음)
    private var wheelPlaced = false, wheelRun = false
    private var wheelSign: Float = 1, wheelEnd: Double = 0, wheelLv = 0, wheelLvAt: Double = 0, wheelTO = SIMD3<Float>(0, 0, 0)
    /// 캣휠 위 다리 빠르기 (m/s, 0.13.95) — 바퀴 바닥이 발밑으로 지나가는 빠르기와 같음. 걸음 단계 사이를 천천히 오르내림
    private var wheelV: Float = 0, wheelGait: Int = -1
    /// 0.13.96: 바퀴 위 목표 빠르기(m/s, 이어진 값) · 지금 가속도(급히 바뀌지 않게 가속도도 천천히) · 그만하려 늦추는 중
    private var wheelGoal: Float = 0, wheelAcc: Float = 0, wheelWinding = false, wheelDbgAt: Double = 0
    /// 발밑 바닥이 움직이는 빠르기 (캣휠) — 있으면 걸음 박자를 몸이 나간 빠르기 대신 여기에 맞춤 (매 화면 비움)
    private var beltSpeed: Float?
    /// 지금 하는 일 (다른 팸이 같은 일을 덜 고르게 — crowd) · 캣휠 다시 탈 때
    private(set) var doingKey = "", doingAt: Double = 0
    private var wheelCool: Double = 0
    private var firstThink: Double = 0
    /// 갇힘 지킴 (0.13.93): 막힌 걸음 때 · 3초마다 자리 · 빠져나갈 곳
    private var blockedLog: [Double] = [], posLog: [(t: Double, p: SIMD2<Float>)] = [], escapeGoal: SIMD2<Float>?
    /// 누운 채 물건에 묻혀 몸을 트는 중 (0.13.93 clearBody)
    private var lieTurn: Float?
    /// 찾다 포기한 물건 (uid → 이때까지 냄새로 다시 오지 않음) — 0.13.93
    private var giveUpOn: [String: Double] = [:]
    private var pomN = 0, pomHits = 0, pomNext: Double = 0, pomStand: SIMD2<Float>?
    private var pomMiss = 0, pomSwingHit = false, pomNear: Float = 9, pomNearV = SIMD3<Float>(0, 0, 0), pomFix = SIMD2<Float>(0, 0), pomCool: Double = 0
    /// 정의서 공통 단계로 고른 뛰기 (0.13.90): 오를 면 · 더 띄울 높이 · 내릴 때 위로 뜨는 빠르기
    private var upPlan: (c: SIMD3<Float>, rim: Float)?
    private var plannedRim: Float = 0, plannedVy: Float = 0.8
    /// 몸이 닿으면 안 되는 바닥 물건 전부의 정의서 (뛰는 길 검사용 — 쓰는 중인 물건도 넣음: 뛰는 길은 제 물건의 다른 발판·막대도 피해야)
    private func propItems() -> [Placed] {
        s.props.filter { $0.heldBy == nil && !$0.inMouth && $0.kind != .toy && $0.kind != .tool && $0.entity.isEnabled }.compactMap { $0.placed }
    }
    /// 이 자리가 해먹 천 위인지 (그 해먹) — 0.13.88
    private func hammockAt(_ c: SIMD3<Float>) -> Prop? {
        s.props.first { p in
            guard p.base == "hammock", p.heldBy == nil else { return false }
            let b = p.entity.convert(position: SIMD3<Float>(0, Prop.hammockBed, 0), to: nil)
            return simd_distance(SIMD2<Float>(b.x, b.z), SIMD2<Float>(c.x, c.z)) < 0.24 && abs(b.y - c.y) < 0.1
        }
    }
    /// 떨어지는 몸 아래에 있는 해먹 (틀 52×42cm 안, 천보다 위) — 0.14.9
    private func hammockBelow() -> Prop? {
        s.props.first { p in
            guard p.base == "hammock", p.heldBy == nil, p.entity.isEnabled else { return false }
            let l = p.entity.convert(position: pos, from: nil)
            return abs(l.x) < 0.26 && abs(l.z) < 0.21 && l.y > Specs.hammockBed - 0.06
        }
    }
    /// 해먹 천의 긴 쪽 (세계, 수평) — 지금 보는 쪽에 가까운 방향
    private func hammockLong(_ hm: Prop) -> SIMD3<Float> {
        var ax = hm.entity.convert(direction: SIMD3<Float>(Specs.slingHalf.x >= Specs.slingHalf.y ? 1 : 0, 0, Specs.slingHalf.x >= Specs.slingHalf.y ? 0 : 1), to: nil)
        ax.y = 0
        ax = simd_length(ax) > 1e-4 ? simd_normalize(ax) : SIMD3<Float>(1, 0, 0)
        return simd_dot(ax, fwd) >= 0 ? ax : -ax
    }
    /// 사람이 해먹 위에 내려놓음 (0.14.9): 천에 내려앉은 뒤, 처진 천을 따라 몸이 천 가운데로 미끄러져 들어가며 천의 긴 쪽으로 돌아누움 (perch 13).
    /// 전엔 놓인 자리·방향 그대로(가장자리에 반쯤 걸치면 면 안쪽으로 몇 cm만) 앉아, 몸이 천 가장자리·틀 위로 비스듬히 나가 보였음.
    /// 천 가운데 누운 자리가 이미 다른 팸 차지면 그 자리에서 (앉기만)
    private func landOnHammock(_ hm: Prop, hard: Bool) -> Bool {
        let bed = hm.entity.convert(position: SIMD3<Float>(0, Specs.hammockBed, 0), to: nil)
        guard let pc = s.propPerches.first(where: { $0.prop && $0.stair == 0 && simd_distance($0.center, bed) < 0.1 }) else { return false }
        let taken = others.contains { o in o.perchedAt.map { simd_distance($0, pc.center) < 0.12 } ?? false }
        pos.y = hm.hammockSurface(xz)
        fx("thump", gain: hard ? -18 : -28)
        onPerch = pc; perchGoal = pc; perchWhines = 0
        if let cell = s.room.nav.nearest(pos.x, pos.z, r: 10) { perchSpot = s.room.nav.center(cell) }
        else {
            let u = SIMD2<Float>(s.userPos.x, s.userPos.z) - xz
            perchSpot = xz + (simd_length(u) > 0.01 ? simd_normalize(u) : SIMD2<Float>(0, 1)) * 0.45
        }
        begin(.perch)
        let la = hammockLong(hm)
        hamGoal = taken ? nil : (SIMD2<Float>(pc.center.x, pc.center.z), atan2(la.x, la.z))
        phase = 13; actT = 0
        until = s.now + Double.random(in: cat && pc.window ? 120...400 : 30...120, using: &Rng.g)
        // 0.14.25: 먼저 쉬던 팸 몸 위에 놓였으면(몸 높이 띠가 3cm 넘게 겹치고 몸 사이가 −3cm 아래 — 자리 겹침 셈과 같음) 앉지 않고 곧 내려감.
        // 전엔 그 자리에 앉았다가 0.5초 겹침을 센 뒤 일어나 돌아 뛰어내려, 놓을 때마다 두 몸이 10~14cm 2.2~2.4초 겹쳤음 (시뮬레이션 hammock 장면 기록)
        let onTop = taken && !baby && others.contains { $0.perchedAt != nil && gap(to: $0) < -0.03
            && min(pos.y + 0.28 * size, $0.pos.y + 0.28 * $0.size) - max(pos.y, $0.pos.y) > 0.03 }
        anim.setPosture(baby ? "newborn" : (onTop ? "stand" : (taken ? "sit" : (cat ? (Bool.random(using: &Rng.g) ? "loaf" : "curl") : (Bool.random(using: &Rng.g) ? "rest" : "down")))))
        if onTop { until = s.now }
        if hard { anim.play(g < 0.7 ? "plop" : "startle"); say(baby ? "mewl" : "yip", gain: -10); pet.love = max(0, pet.love - 0.05) }
        dbg("해먹에 놓임 — \(onTop ? "다른 팸 위라 곧 내려감" : (taken ? "자리 있음, 그대로" : "가운데로"))")
        return true
    }
    /// 해먹 가운데로 미끄러져 들어갈 자리·방향 (perch 13)
    private var hamGoal: (c: SIMD2<Float>, yaw: Float)?
    /// 뛰는 몸 옮김 시각 (뜨기 시작·공중·끝) — 뛰어오르기 .34/.44/1.2, 계단 한 칸 .10/.22/.55 (0.13.83)
    private var hopLift: Float = 0.34, hopAir: Float = 0.44, hopEnd: Float = 1.2
    /// 높이 차에 맞는 뛰기 동작: 20cm 안은 계단 한 칸 디디기, 그 위는 뛰어오르기·뛰어내리기
    private func playHop(_ dy: Float) {
        // 0.13.86: 계단 한 칸도 보통 뛰어오르기·내리기 동작으로 (오르기·내리기가 다름). 0.13.83 의 '한 칸 딛기' 동작은 오를 때·내릴 때가 거의 같고
        // 앞발을 옆으로 벌리며 디뎌 어색했음
        anim.play(dy >= 0 ? "jump_up" : "jump_down", then: "stand")
        hopLift = 0.34; hopAir = 0.44; hopEnd = 1.2
    }
    private var perchLook: SIMD3<Float>?
    private var perchSpot = SIMD2<Float>(0, 0)
    private var perchPullT: Float = 0
    private var perchStayUntil: Double = 0
    private var phaseT: Double = 0
    /// 몸(앞·뒤·양옆 네 점)이 높이 y 의 면 위에 다 올라가는 자리: 그대로면 그 자리, 걸치면 받쳐진 쪽(또는 toward 쪽)으로 옮긴 자리.
    /// 안쪽으로 30cm 옮겨도 안 되면 바깥으로 비킨 자리(y = -1: 바닥으로 마저 떨어짐). 면이 아예 없으면 nil
    func wholeOn(_ c: SIMD3<Float>, toward: SIMD2<Float>?, alongAxis: SIMD3<Float>? = nil) -> SIMD3<Float>? {
        let y = c.y
        let f = SIMD2<Float>(fwd.x, fwd.z), sd = SIMD2<Float>(f.y, -f.x)
        let offs = [f * (0.13 * g), -f * (0.13 * g), sd * (0.06 * g), -sd * (0.06 * g)]
        func on(_ q: SIMD2<Float>) -> Bool { (s.surfaceBelow(SIMD3<Float>(q.x, y, q.y), from: y + 0.06) ?? -99) > y - 0.03 }
        let q0 = SIMD2<Float>(c.x, c.z)
        let ok = offs.map { on(q0 + $0) }
        if ok.allSatisfy({ $0 }) { return c }
        // 0.13.64: 좁은 면 — 지금 방향으론 안 맞아도 면의 긴 쪽을 따라 서면 맞으면 그 자리 (내려앉은 뒤 긴 쪽으로 돌아앉음)
        if let ax = alongAxis {
            let f2 = simd_normalize(SIMD2<Float>(ax.x, ax.z)), s2 = SIMD2<Float>(f2.y, -f2.x)
            let o2 = [f2 * (0.13 * g), -f2 * (0.13 * g), s2 * (0.06 * g), -s2 * (0.06 * g)]
            if on(q0) && o2.allSatisfy({ on(q0 + $0) }) { return c }
        }
        var dir = toward.map { $0 - q0 } ?? offs.enumerated().reduce(SIMD2<Float>(0, 0)) { ok[$1.offset] ? $0 + $1.element : $0 }
        if simd_length(dir) < 1e-4 { dir = -offs.enumerated().reduce(SIMD2<Float>(0, 0)) { ok[$1.offset] ? $0 : $0 + $1.element } }
        guard simd_length(dir) > 1e-4 else { return nil }
        dir = simd_normalize(dir)
        var k: Float = 0.03
        while k <= 0.30 {
            let q = q0 + dir * k
            if on(q) && offs.allSatisfy({ on(q + $0) }) { return SIMD3<Float>(q.x, y, q.y) }
            k += 0.03
        }
        let out = q0 - dir * (0.16 * g + 0.06)
        return SIMD3<Float>(out.x, -1, out.y)
    }
    /// 지금 산책을 나갈 수 있는 팸인지 (0.13.42: 아직 산책 못 하는 어린 강아지에게 '산책이 필요해요' 안내가 나왔음 — 홈 카드 조건과 같게)
    private var canWalkOut: Bool { !cat && mine.has("leash") && age >= 70 }
    private var perchWhines = 0
    /// 디딜 면을 못 찾은 면 (가운데·그때까지) — 한동안 다시 고르지 않음 (0.13.42)
    private var badPerches: [(c: SIMD3<Float>, until: Double)] = []
    /// 올라 있던 면 (가운데·때) — 요즘 간 곳은 덜 고름 (0.13.60)
    private var perchVisits: [(c: SIMD3<Float>, at: Double)] = []
    private var exNoticeAt: Double = 0
    private var meetNext: Double = 0, meetUntil: Double = 0, meetAt = SIMD3<Float>(0, 0, 0)
    private var meetPet = false                                         // 0.14.1: 이번 만남이 팸 (블랭키씨가 데려온 강아지)
    private var meetAt2: SIMD2<Float> { SIMD2<Float>(meetAt.x, meetAt.z) }
    /// 사냥이 나아가지 않을 때 그만두기 (0.13.61): 가장 가까웠던 거리·그때, 한동안 다시 안 고를 벌레
    private var preyBestD: Float = 99, preyProgAt: Double = 0, preyStartAt: Double = 0, preyMark = SIMD2<Float>(0, 0)
    private var preyIgnore: [Int: Double] = [:]
    func preyIgnored(_ id: Int) -> Bool { (preyIgnore[id] ?? 0) > s.now }
    /// 벌레가 벽·유리 너머인지 (0.13.88) — 너머의 벌레는 곁에서 사냥할 벌레로 고르지 않음 (멀리 있는 벌레 쪽으로 가기·문 앞 기다리기로만).
    /// 전엔 유리 너머 1.9m 벌레를 골라 길이 없어 선 채로 8초를 보다 관두기를 자주 했음
    private func preyBehindWall(_ q: SIMD3<Float>) -> Bool {
        guard let m = s.room.nav.mask else { return false }
        return m.crossesWall(xz, SIMD2<Float>(q.x, q.z))
    }
    private var goodPerches: [Perch] {
        let now = s.now
        badPerches.removeAll { now > $0.until }
        return s.room.perches.values.filter { p in !badPerches.contains { simd_distance($0.c, p.center) < 0.25 } && s.perchFitsWorld(p) }
            // 캣타워는 고양이만. 계단은 네 발이 한 칸에 서는 몸만 (0.14.93: 다 큰 닥스훈트가 소파에서 '곁의 낮은 면'으로 아랫칸을 골라 뒷발이 윗칸 속 14cm — stairPair 와 같은 검사가 여기만 빠져 있었음)
            + s.propPerches.filter { $0.stair > 0 ? fitsIn("steps") : cat }
    }

    // MARK: 반려동물 계단 (0.13.83)
    // 실제 모습대로: 소파·침대 곁에 계단을 붙여 두면, 한 번에 뛰어오르기엔 높은 팸(어린 강아지·노견·작은 몸)이 계단 앞으로 가서 아랫칸 → 윗칸 →
    // 소파로 한 칸씩 올라가고, 내려올 땐 소파 위를 걸어 계단 쪽으로 가서 윗칸 → 아랫칸 → 바닥으로 내려옴. 강아지는 계단이 있으면 늘 계단으로
    // (관절 보호 — 계단을 두는 까닭), 고양이는 노묘·어린 고양이·뛰기엔 높을 때 말고는 대개 그냥 뜀. 계단 칸은 지나가는 디딤돌이라 그 위에서 쉬지 않음.
    // 전엔 계단을 '가지고 있으면 20cm 더 뛴다'는 숫자만 있었고 놓은 계단은 쓰이지 않았으며, 계단에 내려놓으면 충돌 상자(통짜 28cm) 위에 떠서
    // 면 확인(방 물건을 빼고 봄)에 '면 없음'으로 떨어졌다가 다시 계단에 내려앉기를 0.3초마다 되풀이했음 ('stand>down' 끝없이)
    private var stairQ: [Perch] = []
    /// 0.13.84 살림: 간식 공 민 횟수·떨어진 간식 자리 · 캣닢 다음 때·가라앉는 때 · 터널 들어간 쪽·숨기
    private var ballPushes = 0, ballDrop = SIMD2<Float>(0, 0)
    /// 간식 공 (0.13.93 닿음): 이번에 쳤는지 · 가장 가까이 간 관절과 그 어긋남 · 헛친 수 · 고쳐 설 자리 · 떨어진 간식 먹기 다시 한 수
    private var ballHit = false, ballNear: Float = 9, ballNearV = SIMD3<Float>(0, 0, 0), ballMiss = 0, ballFix = SIMD2<Float>(0, 0), kibTries = 0
    private var nipNext: Double = 0, nipCalmUntil: Double = 0, nipPhase = 0
    /// 터널 안 털 누름이 켜져 있음 (0.14.9, 기록용)
    private var tunSkinOn = false
    /// 캣닢: 쿠션 곁 누울 자리 · 앞발로 쿠션을 민 때 (0.14.9)
    private var nipLie: SIMD2<Float>?, nipTapAt: Double = 0
    private var tunnelSide: Float = 1, tunnelHide = false
    private var tunnelFlip = false, tunnelBest: Float = 9, tunnelBestAt: Double = 0
    private var tunnelWait: Double = 0, tunnelHold: Double = 0       // 0.14.83 입구 밖 다른 팸을 기다린 시간 · 이때까지 서 있음

    /// 0.14.8 터널 안에 몸이 든 채 터널 일이 아닌 다른 일이 되면(드나들다 시간이 다 됨·멈춤 지킴이·부름 등) 터널 벽이 다시 '단단한 물건'이 되어
    /// 모든 걸음·동작이 '몸이 끼어 못 감'·'물건·벽에 닿아 하지 않음'으로 막혀 꺼내 줄 때까지 꼼짝 못 했음
    /// (영상: 타샤가 터널 입구 안에서 perch 1 → toy 0 → social 0 으로 일만 바뀌며 0.00 m/s, 로그 '길: 몸이 끼어 못 감'·'오르기: 뛸 자리로 못 감').
    /// 몸 가운데가 터널 통 안이면 터널 일로 되돌려 머리가 향한 쪽 입구 밖까지 곧게 걸어 나옴 (안에선 돌지 않음)
    private func tunnelRescue() {
        guard act != .held, act != .fall, onPerch == nil, hopMove == nil else { return }
        if act == .scratch, let t = target, t.base == "tunnel" { return }
        for t in s.props where t.base == "tunnel" && t.heldBy == nil && t.placed != nil {
            guard abs(pos.y - t.pos.y) < 0.1 else { continue }
            var az3 = t.entity.convert(direction: SIMD3<Float>(0, 0, 1), to: nil); az3.y = 0
            guard simd_length(az3) > 1e-3 else { continue }
            let az = simd_normalize(SIMD2<Float>(az3.x, az3.z)), ax = SIMD2<Float>(az.y, -az.x)
            let d = xz - SIMD2<Float>(t.pos.x, t.pos.z)
            let lz = simd_dot(d, az), lx = simd_dot(d, ax)
            guard abs(lx) < Specs.tunnelFloorHalf + 0.06, abs(lz) < Specs.tunnelHalfLen + 0.04 else { continue }
            let sd = simd_dot(SIMD2<Float>(sin(yaw), cos(yaw)), az)
            let side: Float = abs(sd) > 0.3 ? (sd >= 0 ? 1 : -1) : (lz >= 0 ? 1 : -1)
            if !pickStarted { pickTarget = nil }
            thinking = false
            target = t
            begin(.scratch)
            guard act == .scratch else { return }
            tunnelSide = side; tunnelFlip = false; tunnelBest = 9; tunnelBestAt = s.now; tunnelWait = 0; tunnelHold = 0
            phase = 6; actT = 0
            dbg("터널: 안에서 멈춰 있어 앞으로 나감")
            return
        }
    }
    /// 하우스에서 머물 시간 (0 이면 들어가면서 정함) · 노즈워크 다음 찾는 때 · 찾은 수 (0.13.83)
    private var houseStay: Double = 0
    private var snuffleNext: Double = 0, snuffleFound = 0
    /// 노즈워크: 다음에 코를 댈 곳(세계 x z) · 이번에 몇 군데 맡았나 · 찾은 간식 번호 (0.13.86)
    private var sniffAt = SIMD2<Float>(0, 0), sniffN = 0, sniffHit = -1
    /// 냄새 맡으며 설 몸 자리 · 입이 닿지 않아 두고 가는 간식 자리 · 그 자리로 못 간 수 (0.13.91)
    private var sniffStand: SIMD2<Float>?, sniffSkip: [SIMD2<Float>] = [], sniffFails = 0
    private var sniffBest: Float = 9, sniffStall = 0, sniffEating = false, sniffNear = false, sniffEatT: Float = 0, sniffEatTries = 0
    /// 0.14.56: 간식 매트 찾기의 기억 (어느 매트·마지막으로 찾던 때·그만둘 때) — 중간에 끊겼다 1분 안에 같은 매트로 돌아오면 이어서 찾음
    private var sniffMat = "", sniffSeen: Double = -999, sniffMatEnd: Double = 0
    /// 하우스 안에 있다가 다른 일(부름·밥 등)로 바뀌면 먼저 입구로 걸어 나옴 (벽을 뚫고 길찾기로 나가지 않게)
    private var houseExit: SIMD2<Float>?
    private var stairPend: Perch?
    /// 공에서 떨어진 간식 조각 (0.13.87) — 바닥을 데굴데굴 구르다 멈춤
    private var kibble: ModelEntity?, kibPos = SIMD3<Float>(0, 0, 0), kibVel = SIMD2<Float>(0, 0)
    /// 바구니 안에서 꺼내려는 장난감 · 꺼낸 뒤 이어 할 일 (0.13.86)
    private var boxWant: Prop?, boxThen: Act?
    /// 바구니에서 꺼내기 (0.13.96): 노리는 장난감 · 설 자리·방향 · 입 맞추기 횟수 · 못 닿은 장난감 · 꺼내 달라 조르기 끝 · 다시 조를 때 · 소리 낼 때 · 사람을 보나
    private var boxToy: Prop?, boxAt = SIMD2<Float>(0, 0), boxYaw: Float = 0, boxTries = 0, boxSwaps = 0, boxMiss: Set<String> = [], boxFar = false, boxFaced = false
    private var boxAskEnd: Double = 0, boxAskCool: Double = 0, boxCallAt: Double = 0, boxLookUser = false, boxLookAt: Double = 0, boxOutside: Set<String> = []
    /// 이 몸으로 이 물건을 쓸 수 있는지 (0.13.90 — 정의서와 자동 검사의 같은 판정): 쓰는 팸 종류 · 모든 입구로 드나들고 안에서 돌아누움(Fit.fits) ·
    /// 모든 면에 네 발로 섬(Fit.stands). 크기는 자라며 바뀌므로 크기별로 한 번 계산
    private var fitCache: [String: (g: Float, ok: Bool)] = [:]
    func fitsIn(_ base: String) -> Bool {
        if let c = fitCache[base], abs(c.g - g) < 0.005 { return c.ok }
        guard let sp = Specs.of(base) else { return false }
        let pl = Placed(sp, at: .zero), b = petBody
        let ok = (cat ? sp.forCat : sp.forDog) && sp.doors.allSatisfy { Fit.fits(b, pl, $0) } && sp.decks.allSatisfy { Fit.stands(b, pl, $0) }
        fitCache[base] = (g, ok)
        return ok
    }
    /// 이 면(소파 등)에 붙여 둔 계단 — 윗칸 뒤 끝이 면 가장자리에서 30cm 안이고 면이 윗칸보다 높을 때
    private func stairPair(_ pc: Perch) -> (lo: Perch, hi: Perch)? {
        guard pc.stair == 0, !pc.prop, !pc.lap, !pc.body, !pc.shelf else { return nil }
        // 0.13.86: 네 발이 한 칸(깊이 25cm)에 다 올라서는 팸만 (앞뒤 발 사이 20cm × 크기) — 다 큰 코카는 발이 칸 밖으로 나가 몸이 계단에 박혀 보였음.
        // 큰 팸은 계단 없이 바로 뛰어오름
        // 0.13.90: 정의서 검사(Fit.stands — 몸을 8 방향으로 돌려 보며 네 발이 칸 안·몸이 윗칸에 안 박힘)와 같은 판정
        guard fitsIn("steps") else { return nil }
        let sp = s.stairPerches
        var best: (lo: Perch, hi: Perch, gap: Float)?
        for hi in sp where hi.stair == 2 {
            guard let lo = sp.first(where: { $0.stair == 1 && simd_distance($0.stairBack, hi.stairBack) < 0.02 }) else { continue }
            let d = hi.stairBack - pc.center
            let ex = max(0, abs(simd_dot(d, pc.ax)) - pc.half.x), ez = max(0, abs(simd_dot(d, pc.az)) - pc.half.y)
            let gap = (ex * ex + ez * ez).squareRoot()
            guard gap < 0.3, pc.center.y - hi.center.y > 0.04 else { continue }
            if best == nil || gap < best!.gap { best = (lo, hi, gap) }
        }
        return best.map { ($0.lo, $0.hi) }
    }
    private func stairUp(_ pc: Perch) -> (lo: Perch, hi: Perch)? {
        guard let p = stairPair(pc), pc.center.y - p.hi.center.y <= jumpUpMax() else { return nil }
        return p
    }
    private func stairDown(_ pc: Perch) -> (lo: Perch, hi: Perch)? {
        guard let p = stairPair(pc), pc.center.y - p.hi.center.y <= jumpDownMax() else { return nil }
        return p
    }
    /// 0.14.86 (443 기록 깨몽·쿤스·은비 다섯 번: 계단을 오르내릴 때마다 몸통이 소파 면 속 8~11cm): 인식된 소파 면이 계단 윗칸을 덮고 있으면
    /// (계단을 소파 밑으로 조금 밀어 넣었거나 인식된 면이 실제보다 넓음) 윗칸에는 설 자리가 없음 — 아랫칸 ↔ 소파를 바로 뜀.
    /// 그 높이를 한 번에 못 뛰는 팸은 전과 같음. 견줌 시험(testSofaStairs) 통과: 묻힘 3 → 0번 (재현한 깊이 9cm = 기록과 같음)
    static var stairSkipOn = true
    /// 0.14.86 높은 곳에서 다른 팸을 지나치거나 겹치지 않기: 계단 → 소파는 누운 팸을 넘지 않는 자리로만, 계단 쪽 길에 팸이 있으면 계단으로 안 내려옴,
    /// 면 → 면은 돌아서는 사이 그 자리에 다른 팸이 왔으면 안 뜀. 견줌 시험(testSofaStairs) 통과: 캣타워 9.4 → 0초, 소파 위 0.5 → 0.2초
    static var perchWayOn = true
    private func stairTucked(_ pc: Perch, _ st: (lo: Perch, hi: Perch), limit: Float) -> Bool {
        guard pc.center.y - st.lo.center.y <= limit else { return false }
        let rect = Fit.Rect(c: SIMD2<Float>(pc.center.x, pc.center.z), ax: simd_normalize(SIMD2<Float>(pc.ax.x, pc.ax.z)), az: simd_normalize(SIMD2<Float>(pc.az.x, pc.az.z)), half: pc.half, y: pc.center.y)
        return Fit.underPlate(petBody, at: SIMD2<Float>(st.hi.center.x, st.hi.center.z), y: st.hi.center.y, along: SIMD2<Float>(st.hi.az.x, st.hi.az.z), plate: rect)
    }
    /// 같은 면 위에서 a → b 로 갈 때 몸이 다른 팸을 지나는지
    private func wayTaken(_ a: SIMD3<Float>, _ b: SIMD3<Float>, y: Float) -> Bool {
        let p = SIMD2<Float>(a.x, a.z), v = SIMD2<Float>(b.x - a.x, b.z - a.z)
        let l2 = max(1e-6, simd_length_squared(v))
        return others.contains { o in
            guard o.entity.isEnabled, o.act != .held, abs(o.pos.y - y) < 0.15 else { return false }
            let k = max(0, min(1, simd_dot(o.xz - p, v) / l2))
            return simd_distance(o.xz, p + v * k) < 0.12 * o.size + 0.09 * g
        }
    }
    /// 뛰어 내려앉을 자리에 다른 팸이 있거나 지금 그리로 뛰는 중인지
    private func spotTaken(_ q: SIMD3<Float>) -> Bool {
        others.contains { o in
            guard o.entity.isEnabled, o.act != .held else { return false }
            let r = 0.16 * o.size + 0.14 * g
            return simd_distance(o.pos, q) < r || (o.act == .perch && o.phase == 3 && simd_distance(o.toP, q) < r)
        }
    }
    /// 시험용 (testSofaStairs): 그 면에 오르기 시작 · 그 면 위에 놓기 · 거기서 다른 면으로 뛰기 · 내려오기
    func simClimb(_ pc: Perch) { perchGoal = pc; perchAim = nil; begin(.perch); phase = 0; actT = 0 }
    func simOn(_ pc: Perch, at p: SIMD3<Float>? = nil, yaw y: Float = 0, posture: String = "stand", for sec: Double = 60) {
        begin(.perch)
        pos = p ?? pc.center; yaw = y; perchGoal = pc; onPerch = pc; perchAim = nil; phase = 4; actT = 0; until = s.now + sec
        anim.setPosture(posture)
    }
    @discardableResult func simHop(_ to: Perch) -> Bool { hopShelf(to) }
    func simDown(_ q: SIMD2<Float>) { jumpDown(toward: q) }
    var simPerched: Bool { onPerch != nil }
    var simTrunkY: Float { trunkNow.map { $0.p.y }.min() ?? 0 }
    func simStairs(_ pc: Perch) -> String {
        let st = stairPair(pc)
        return String(format: "크기 %.2f 뛰는 높이 %.2f · 계단 %@ · 윗칸 가운데 z %.2f · 덮임 %@", g, jumpUpMax(), st == nil ? "안 씀" : "씀", st?.hi.center.z ?? 0, st.map { stairTucked(pc, $0, limit: jumpUpMax()) ? "예" : "아니오" } ?? "-")
    }
    /// 오를 수 있는 면인지 (한 번에 뛰거나 붙여 둔 계단으로). 노견은 계단으로만 (관절)
    private func canClimb(_ pc: Perch, _ fy: Float) -> Bool {
        guard pc.stair == 0 else { return false }          // 계단 칸 자체를 가려고 오르지는 않음
        if stage == .senior && !cat { return stairUp(pc) != nil }
        return pc.center.y - fy <= jumpUpMax() || stairUp(pc) != nil
    }
    // MARK: 0.14.89 계단·소파를 상황에 맞게 (고르기는 FamCore ItemUse)
    /// 이 면 둘레(90cm 안)에 놓인 물건의 정의서
    private func itemsBy(_ pc: Perch) -> [Placed] {
        propItems().filter { it in
            guard !it.spec.blocks.isEmpty else { return false }
            let d = it.o - SIMD2<Float>(pc.center.x, pc.center.z)
            let ex = max(0, abs(d.x * pc.ax.x + d.y * pc.ax.z) - pc.half.x), ez = max(0, abs(d.x * pc.az.x + d.y * pc.az.z) - pc.half.y)
            return ex * ex + ez * ez < 0.81
        }
    }
    /// 그 바닥에 내려앉아도 되는지: 갈 수 있는 칸 · 다른 팸·사람 없음 · 벽 너머 아님
    private func floorOK(_ q: SIMD2<Float>) -> Bool {
        // 물건은 길찾기 원(넉넉함)이 아니라 정의서의 실제 겹침으로 봄 (계단 바로 앞 바닥에도 내려설 수 있게)
        let nav = s.room.nav, ex0 = nav.extra
        nav.extra = []
        defer { nav.extra = ex0 }
        let v = q - xz
        if Fit.overlap(petBody, Fit.Pose(at: q, yaw: atan2(v.x, v.y), footY: s.room.floorY ?? pos.y), propItems()).pen > 0.004 { return false }
        return (!nav.ready || nav.open || nav.walkable(q.x, q.y)) && !intoUser(q) && !jumpBlocked(pos, SIMD3<Float>(q.x, s.room.floorY ?? pos.y, q.y))
            && !others.contains { $0.entity.isEnabled && $0.act != .held && simd_distance($0.xz, q) < 0.16 * $0.size + 0.14 * g }
    }
    /// 면 가장자리 점들 (10cm 마다): 점 · 바깥쪽
    private func rimPoints(_ pc: Perch) -> [(e: SIMD2<Float>, n: SIMD2<Float>)] {
        let c = SIMD2<Float>(pc.center.x, pc.center.z), ax = SIMD2<Float>(pc.ax.x, pc.ax.z), az = SIMD2<Float>(pc.az.x, pc.az.z)
        var out: [(e: SIMD2<Float>, n: SIMD2<Float>)] = []
        for (n, hn, u, hu) in [(ax, pc.half.x, az, pc.half.y), (-ax, pc.half.x, az, pc.half.y), (az, pc.half.y, ax, pc.half.x), (-az, pc.half.y, ax, pc.half.x)] {
            let m = max(0, hu - 0.10)
            var k = -m
            while k <= m + 1e-4 { out.append((c + n * hn + u * k, n)); k += 0.10 }
        }
        return out
    }
    /// 바닥에서 그 면으로, 둘레 물건을 뚫지 않고 뛸 자리 — 지금 자리(와 내 곁 자리)에서 가까운 차례로
    private func leapSpot(_ pc: Perch, _ items: [Placed], _ fy: Float) -> (takeoff: SIMD2<Float>, land: SIMD3<Float>, rim: Float)? {
        let b = petBody, nav = s.room.nav
        let aim = perchAim.map { SIMD2<Float>($0.x, $0.z) }
        var c: [(q: SIMD2<Float>, t: SIMD2<Float>, sc: Float)] = []
        for p in rimPoints(pc) {
            for off: Float in [0.06, 0.16] {
                let q = p.e + p.n * (b.nose + off), t = p.e - p.n * (0.13 * g + 0.10)
                c.append((q, t, simd_distance(q, xz) + off + (aim.map { 1.5 * simd_distance($0, t) } ?? 0)))
            }
        }
        c.sort { $0.sc < $1.sc }
        var tried = 0
        for o in c {
            guard !nav.ready || nav.open || nav.walkable(o.q.x, o.q.y), !intoUser(o.q) else { continue }
            let v = o.t - o.q
            if Fit.overlap(b, Fit.Pose(at: o.q, yaw: atan2(v.x, v.y), footY: fy), items).pen > 0.004 { continue }
            let a = SIMD3<Float>(o.q.x, fy, o.q.y), l0 = SIMD3<Float>(o.t.x, pc.center.y, o.t.y)
            guard let r0 = Fit.hopRim(b, from: a, to: l0, items: items), r0 <= 0.12 else { continue }
            tried += 1
            if tried > 12 { return nil }
            guard let w = landing(pc, near: l0), simd_distance(SIMD2<Float>(w.x, w.z), o.t) < 0.25, !jumpBlocked(a, w),
                  s.userDepth(SIMD2<Float>(w.x, w.z), 0.10 * g) <= -0.02, s.userDepth((o.q + SIMD2<Float>(w.x, w.z)) * 0.5, 0.08 * g) <= 0,
                  let rim = Fit.hopRim(b, from: a, to: w, items: items), rim <= 0.12 else { continue }
            return (o.q, w, rim)
        }
        return nil
    }
    /// 그 면에서 바닥으로, 둘레 물건을 뚫지 않고 뛰어내릴 자리 — 면 위로 1.2m 안에서, 가려는 쪽에 가까운 곳
    private func dropSpot(_ pc: Perch, _ items: [Placed], _ fy: Float, toward to: SIMD2<Float>) -> (takeoff: SIMD3<Float>, land: SIMD2<Float>, vy: Float)? {
        let b = petBody
        var c: [(e: SIMD2<Float>, l: SIMD2<Float>, sc: Float)] = []
        for p in rimPoints(pc) {
            let e = p.e - p.n * (0.13 * g + 0.04), l = p.e + p.n * (0.16 * g + 0.15)
            let d = simd_distance(e, xz)
            if d < 1.2 { c.append((e, l, d + 0.6 * simd_distance(l, to))) }
        }
        c.sort { $0.sc < $1.sc }
        for o in c {
            guard floorOK(o.l), floorRef.map({ s.room.nav.open || s.room.nav.path(from: o.l, to: $0) != nil }) ?? true else { continue }
            let a = SIMD3<Float>(o.e.x, pos.y, o.e.y), v = o.l - o.e
            guard (s.surfaceBelow(a, from: pos.y + 0.06) ?? -99) > pos.y - 0.04, !wayTaken(pos, a, y: pos.y),
                  Fit.overlap(b, Fit.Pose(at: o.l, yaw: atan2(v.x, v.y), footY: fy), items).pen <= 0.004,
                  let vy = Fit.dropVy(b, from: a, to: SIMD3<Float>(o.l.x, fy, o.l.y), items: items), vy <= 1.4 else { continue }
            return (a, o.l, vy)
        }
        return nil
    }
    /// 같은 계단의 다른 칸
    private func stairMate(_ pc: Perch, _ n: Int) -> Perch? { s.stairPerches.first { $0.stair == n && simd_distance($0.stairBack, pc.stairBack) < 0.02 } }
    /// 계단에서 떨어진 정도: 계단 바로 앞 0 ~ 1.2m 넘게 떨어짐 1
    private func stairFar(_ st: (lo: Perch, hi: Perch), _ q: SIMD2<Float>) -> Float {
        max(0, min(1, (simd_distance(q, SIMD2<Float>(st.lo.stairFront.x, st.lo.stairFront.z)) - 0.3) / 0.9))
    }
    private func chooseStairUp(_ pc: Perch, _ st: (lo: Perch, hi: Perch), _ fy: Float) -> ItemUse.Stair {
        let leap = jumpUpMax()
        let tucked = Dog.stairSkipOn && stairTucked(pc, st, limit: leap)
        var l = ItemUse.stairs(h: pc.center.y - fy, lo: st.lo.center.y - fy, hi: st.hi.center.y - fy, leap: leap, far: stairFar(st, xz), useWhy("steps"))
        // 소파 면이 윗칸을 덮고 있으면 윗칸은 못 씀 (0.14.86) · 아랫칸 → 소파는 많이 띄워야 넘으면(큰 몸) 안 고름
        let back = SIMD3<Float>(st.hi.stairBack.x, pc.center.y, st.hi.stairBack.z) - SIMD3<Float>(st.hi.az.x, 0, st.hi.az.z) * (0.13 * g + 0.06)
        let lowOK = Fit.hopRim(petBody, from: st.lo.center, to: back, items: propItems()).map { $0 <= 0.1 } ?? false
        l = l.map { o -> (ItemUse.Stair, Float) in
            switch o.0 {
            case .top: return (o.0, tucked ? 0 : o.1)
            case .low: return (o.0, tucked || lowOK ? o.1 : 0)
            case .step: return (o.0, tucked ? 0 : o.1)
            case .leap: return o
            }
        }
        return ItemUse.pick(l, rnd()) ?? (tucked ? .low : .step)
    }
    private func chooseStairDown(_ pc: Perch, _ st: (lo: Perch, hi: Perch), _ fy: Float) -> ItemUse.Stair {
        let leap = jumpDownMax()
        let tucked = Dog.stairSkipOn && stairTucked(pc, st, limit: leap)
        // 멀리 있는 계단까지 일부러 가지 않는 정도는 면 위 거리로
        let far = max(0, min(1, simd_distance(xz, SIMD2<Float>(st.hi.stairBack.x, st.hi.stairBack.z)) / 1.2))
        let e = SIMD3<Float>(st.hi.stairBack.x, pos.y, st.hi.stairBack.z) - SIMD3<Float>(st.hi.az.x, 0, st.hi.az.z) * (0.13 * g + 0.06)
        let lowOK = Fit.hopRim(petBody, from: e, to: st.lo.center, items: propItems()).map { $0 <= 0.1 } ?? false
        var y = useWhy("steps")
        if baby { y.senior = true }
        let l = ItemUse.stairs(h: pos.y - fy, lo: st.lo.center.y - fy, hi: st.hi.center.y - fy, leap: leap, far: far, y).map { o -> (ItemUse.Stair, Float) in
            if tucked && (o.0 == .top || o.0 == .step) { return (o.0, 0) }
            return o.0 == .low && !tucked && !lowOK ? (o.0, 0) : o
        }
        return ItemUse.pick(l, rnd()) ?? (tucked ? .low : .step)
    }
    /// 고른 방식으로 계단에 올라서기 시작 — 다가온 쪽(앞·옆)에서
    private func startStairs(_ pc: Perch, _ st: (lo: Perch, hi: Perch), _ w: ItemUse.Stair) {
        let first = w == .top ? st.hi : st.lo
        stairQ = w == .step ? [st.hi, pc] : [pc]
        perchGoal = first; perchAim = first.center
        stairBoard = nil; stairTopOff = false
        phase = 0
        let b = petBody, nav = s.room.nav, items = propItems()
        let c = SIMD2<Float>(first.center.x, first.center.z), ax = SIMD2<Float>(first.ax.x, first.ax.z), az = SIMD2<Float>(first.az.x, first.az.z)
        let front = SIMD2<Float>(first.stairFront.x, first.stairFront.z) + az * (b.nose + 0.06)
        var best: (q: SIMD2<Float>, d: Float)?
        let fy = s.room.floorY ?? pos.y
        let sideOff: SIMD2<Float> = ax * (0.18 + b.nose + 0.08)
        let spots: [SIMD2<Float>] = [front, c + sideOff, c - sideOff]
        for q in spots {
            let v = c - q
            guard !nav.ready || nav.open || nav.walkable(q.x, q.y), !intoUser(q),
                  Fit.overlap(b, Fit.Pose(at: q, yaw: atan2(v.x, v.y), footY: fy), items).pen <= 0.004,
                  let r = Fit.hopRim(b, from: SIMD3<Float>(q.x, fy, q.y), to: first.center, items: items), r <= 0.1 else { continue }
            let d = simd_distance(q, xz)
            if best == nil || d < best!.d { best = (q, d) }
        }
        stairBoard = best?.q
    }
    /// 캣타워 발판까지 갈 길을 고름 (이어 오를 발판은 stairQ)
    private func startTower(_ pc: Perch, _ decks: [Perch], _ fy: Float) {
        onPerch = nil; perchAim = nil; perchGoal = pc
        let up = decks.filter { $0.center.y <= pc.center.y + 0.01 }.sorted { $0.center.y < $1.center.y }
        guard let ti = up.lastIndex(where: { simd_distance($0.center, pc.center) < 0.05 }) else { begin(.perch); return }
        let way = ItemUse.ladder(up.map { $0.center.y - fy }, to: ti, leap: jumpUpMax(), useWhy("tower"), { self.rnd() }).map { up[$0] }
        perchGoal = way.first ?? pc
        used("캣타워", way.map { String(Int(($0.center.y - fy) * 100)) }.joined(separator: "→"))
        begin(.perch)
        guard act == .perch else { return }
        stairQ = Array(way.dropFirst())
        towerAll = Array(up.prefix(ti + 1))
    }
    /// 이 발판과 같은 캣타워의 발판들
    private func towerDecks(_ pc: Perch) -> [Perch]? {
        guard pc.prop, pc.stair == 0, let t = s.props.first(where: { $0.base == "cattower" && $0.heldBy == nil && simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), SIMD2<Float>(pc.center.x, pc.center.z)) < 0.4 }) else { return nil }
        return s.propPerches.filter { $0.prop && $0.stair == 0 && simd_distance(SIMD2<Float>($0.center.x, $0.center.z), SIMD2<Float>(t.pos.x, t.pos.z)) < 0.4 }
    }
    /// 계단 칸에서 내려섬: 윗칸이면 아랫칸으로, 아랫칸이면 계단 앞 바닥으로
    private func stairStepOff(_ pc: Perch) {
        // 0.14.89: 윗칸에서 아랫칸을 거치지 않고 바로 바닥으로 (뛰는 길이 계단을 뚫지 않고 그 바닥이 비었을 때만)
        if pc.stair == 2, stairTopOff {
            stairTopOff = false
            let fy = s.room.floorY ?? pos.y
            let l2 = SIMD2<Float>(pc.stairFront.x, pc.stairFront.z) + SIMD2<Float>(pc.az.x, pc.az.z) * (petBody.rear + 0.10)
            let land = SIMD3<Float>(l2.x, fy, l2.y)
            if floorOK(l2), let vy = Fit.dropVy(petBody, from: pos, to: land, items: propItems()) {
                onPerch = pc; perchGoal = pc
                begin(.perch)
                guard act == .perch else { return }
                edgeP = pos; perchSpot = l2; fromP = pos; toP = land; plannedVy = vy; stairPend = nil
                phase = 7; actT = 0
                return
            }
        }
        if pc.stair == 2, let lo = s.stairPerches.first(where: { $0.stair == 1 && simd_distance($0.stairBack, pc.stairBack) < 0.02 }), hopShelf(lo) { return }
        let f = SIMD2<Float>(pc.stairFront.x, pc.stairFront.z), az = SIMD2<Float>(pc.az.x, pc.az.z)
        // 0.14.89: 가려는 쪽이 옆이면 아랫칸 옆으로 내려섬 (전엔 늘 앞으로)
        if Dog.freeUse, pc.stair == 1, let to = downToward {
            let c = SIMD2<Float>(pc.center.x, pc.center.z), ax = SIMD2<Float>(pc.ax.x, pc.ax.z), v = to - c
            let sd: Float = simd_dot(v, ax) >= 0 ? 1 : -1
            let l = c + ax * (sd * (0.18 + petBody.rear + 0.10))
            if abs(simd_dot(v, ax)) > simd_dot(v, az) + 0.1, floorOK(l),
               let vy = Fit.dropVy(petBody, from: pos, to: SIMD3<Float>(l.x, s.room.floorY ?? pos.y, l.y), items: propItems()), vy <= 1.3 {
                jumpDown(toward: l + ax * (sd * 0.2)); plannedVy = max(plannedVy, vy); return
            }
        }
        jumpDown(toward: f + az * 0.35)
    }
    /// 그 자리에 다른 팸이 없는지 (같은 높이 둘레)
    /// 0.14.12 (2): 무릎 자리에 다른 팸이 이미 있는지 (안긴 팸 포함 — 무릎 위에 안고 있을 수 있음). 전엔 무릎으로 오를 때 다른 팸을 보지 않아,
    /// 무릎에서 쓰다듬받던 도카 위로 깨몽이 그대로 뛰어올라 18~19cm 겹친 채 10~18초 있었음 (0.14.11 기기 기록)
    func lapTaken(_ lap: Perch) -> Bool {
        others.contains { o in
            o.entity.isEnabled && abs(o.pos.y - lap.center.y) < 0.2
                && simd_distance(o.xz, SIMD2<Float>(lap.center.x, lap.center.z)) < 0.2 * o.size + 0.17 * size + 0.05
        }
    }
    private func landFree(_ q: SIMD3<Float>) -> Bool {
        // 온실 작업대 토분은 피해 내려앉음 (0.13.64). 0.13.70: 몸 길이까지 — 전엔 몸 가운데만 재서(반지름 10cm×크기+4cm) 뛰어든 쪽으로
        // 길게 놓인 몸 앞·뒤 1/3 이 토분과 겹쳤음. 뛰는 방향(지금 자리 → 내려앉을 곳)으로 놓일 몸의 앞·가운데·뒤를 봄
        var jd = SIMD2<Float>(q.x - pos.x, q.z - pos.z)
        jd = simd_length(jd) > 0.01 ? simd_normalize(jd) : SIMD2<Float>(fwd.x, fwd.z)
        for k: Float in [-0.15, 0, 0.13] {
            if s.walkWorld?.nearPot(SIMD3<Float>(q.x + jd.x * k * g, q.y, q.z + jd.y * k * g), 0.06 * g + 0.03) ?? false { return false }
        }
        // 0.14.12 (2): 같은 높이(15cm 안)만 보던 것을 '몸 높이 띠가 겹치는 팸'까지 — 소파 가장자리 아래 바닥에 선 큰 팸의 머리·등이
        // 내려앉을 자리 높이까지 올라와 있으면 그 위로 내려앉지 않음 (이상 동작 감시가 겹침을 세는 기준과 같음: 띠가 3cm 넘게 겹침)
        // 안긴 팸은 내려앉을 자리 높이에서 몸 띠가 겹칠 때만 (무릎 위에 안긴 팸 위로 내려앉지 않게)
        for o in others where o.entity.isEnabled {
            let band = min(q.y + 0.28 * size, o.pos.y + 0.28 * o.size) - max(q.y, o.pos.y)
            guard (o.act != .held && abs(o.pos.y - q.y) < 0.15) || band > 0.03 else { continue }
            if simd_distance(o.xz, SIMD2<Float>(q.x, q.z)) < 0.2 * o.size + 0.17 * size { return false }
        }
        return true
    }
    /// 면 위 내려앉을 자리: 먼저 t, 안 되면 면 안쪽 점들을 t 에서 가까운 차례로 — 네 발 밑에 실제 면이 있고(wholeOn) 다른 팸이 없는 곳
    /// over: 지금 자리에서 뛰어 다른 팸을 지나지 않는 자리만 (0.14.86)
    private func landing(_ pc: Perch, near t: SIMD3<Float>, over: Bool = false) -> SIMD3<Float>? {
        let landFree = { (q: SIMD3<Float>) -> Bool in self.landFree(q) && !(over && self.wayTaken(self.pos, q, y: pc.center.y)) }
        let c2 = SIMD2<Float>(pc.center.x, pc.center.z)
        let long: SIMD3<Float>? = pc.shelf ? nil : (pc.half.x >= pc.half.y ? pc.ax : pc.az)
        if landFree(t), let w = wholeOn(t, toward: c2, alongAxis: long), w.y >= 0, landFree(w) { return w }
        let ix = max(0, pc.half.x - 0.06), iz = max(0, pc.half.y - 0.06)
        var pts: [SIMD3<Float>] = []
        var a = -ix
        while a <= ix + 1e-4 {
            var b = -iz
            while b <= iz + 1e-4 { pts.append(pc.center + pc.ax * a + pc.az * b); b += 0.08 }
            a += 0.08
        }
        pts.sort { simd_distance($0, t) < simd_distance($1, t) }
        let y = pc.center.y
        for q in pts.prefix(160) where landFree(q) {
            // 가운데 한 점부터 (빠르게) — 면이 있으면 네 발까지
            guard let sy = s.surfaceBelow(SIMD3<Float>(q.x, y, q.z), from: y + 0.06), sy > y - 0.03 else { continue }
            if let w = wholeOn(SIMD3<Float>(q.x, y, q.z), toward: c2, alongAxis: long), w.y >= 0, landFree(w) { return w }
        }
        return nil
    }
    private var perchAim: SIMD3<Float>?            // 오를 면 위의 자리 (내 곁) — 없으면 면 가운데 쪽
    private var joinNext: Double = 0
    /// 뛰어오를 수 있는 높이 (0.13.30 다시 봄): 다 큰 말티즈·코카 약 52cm(소파 앉는 면 40~45cm 넉넉), 어린 강아지는 몸 크기만큼 낮게,
    /// 고양이는 몸 크기의 거의 두 배까지. 계단이 있으면 20cm 더
    /// 한 번에 뛰어오를 수 있는 높이 (0.13.55): 고양이는 몸길이의 몇 배(다 자라면 1.3m 남짓 — 탁자·선반·창턱), 강아지는 소파 높이까지
    /// (말티즈 0.5m · 코카 0.55m × 크기). 전엔 고양이 0.95m 라 셋 다 소파·낮은 탁자에만 올라 겉모습 말고는 구분이 안 갔음
    private func jumpUpMax() -> Float {     // 0.13.83: 계단은 놓인 자리에서 실제로 밟고 오름 (가진 것만으로 더 뛰지 않음)
        guard cat else { return (cocker ? 0.55 : 0.5) * g }
        return catLeap(breed: breed, ageDays: Float(age), energy: pet.energy)
    }
    /// 시뮬레이션 시험용 (0.14.39 FamSimTests.testCatLeap): 지금 한 번에 뛰어오를 수 있는 높이 — 셈만 읽음, 동작은 바꾸지 않음
    var simLeapMax: Float { jumpUpMax() }
    /// 고양이가 한 번에 뛰어오르는 높이 (m, 0.14.38 — 형선님 12/22 3번 '어린 샴이 캣타워 2단을 뛰어오름 · 타샤도 한 번에 너무 높이 뜀 —
    /// 나이·종·체력에 맞게, 뛰기 어려운 나이부터 뛰지도 않게'): 전엔 모든 고양이가 몸 크기 × 1.45m (6주 아기 0.8m, 다 큰 페르시안 1.45m).
    /// 다 자란 높이는 품종 값(Breed.leap: 페르시안 0.8 · 샴 1.2 · 벵갈 1.4 — 무겁고 다리가 짧은 페르시안은 낮게, 날렵한 벵갈은 높게) ×
    /// 나이(4주까지 못 뜀 → 5주 8% · 7주 15% · 9주 25% · 12주 40% · 4달 60% · 6달 85% · 9달 다 자람) × 늙음(10살부터 줄어 14살 55%) ×
    /// 기운(지쳐 있으면 75%까지). 6주 샴 약 15cm(방석·낮은 턱), 3달 약 50cm(소파), 9달 페르시안 약 70~80cm
    private func catLeap(breed: Breed, ageDays a: Float, energy e: Float) -> Float {
        let adult = breed.leap > 0 ? breed.leap : 1.0
        let grow = Q.interp(a, [0, 28, 35, 49, 63, 84, 120, 180, 270], [0, 0, 0.08, 0.15, 0.25, 0.40, 0.60, 0.85, 1])
        let old = Q.interp(a, [3650, 4380, 5110], [1, 0.8, 0.55])
        return adult * grow * old * (0.75 + 0.25 * max(0, min(1, e)))
    }
    /// 높은 곳을 더 좋아하게 고름: 높이에 비례한 무게로
    private func pickHigh(_ list: [Perch], _ fy: Float) -> Perch? {
        guard !list.isEmpty else { return nil }
        let w = list.map { max(0.1, $0.center.y - fy) * ($0.center.y - fy > 0.6 ? 1.6 : 1) }
        var r = Float.random(in: 0...w.reduce(0, +), using: &Rng.g)
        for (i, x) in w.enumerated() { r -= x; if r <= 0 { return list[i] } }
        return list.last
    }
    /// 내가 소파·의자에 앉아 있으면 그 면 위 내 곁으로 (강아지·고양이 모두 — 곁에 있고 싶을 때)
    /// 0.13.98 앉은 사람에게 올라가기 (강아지·고양이 공통): 내가 바닥·스툴·소파에 앉아 있고 곁(2.5m)에 있으면 20~45초마다 한 번씩 —
    /// 무릎(오를 수 있는 높이면) 또는 앉은 자리 곁으로. 전엔 고양이만, 90~240초에 한 번 50% 라, 곁에 와서 칭얼대다가도 올라오는 일이 드물었음.
    /// 정을 붙인 만큼(bond)·보고 싶은 만큼(love 낮을수록) 잦음
    private func seatedInvite(_ p: PetState) -> Bool {
        guard s.now > lapNext, stage.rawValue >= Stage.juvenile.rawValue, p.bond > 0.2, p.energy > 0.2, onPerch == nil else { return false }
        let dUser = simd_distance(SIMD2<Float>(s.userPos.x, s.userPos.z), xz)
        guard dUser < 2.5, s.lapPerch != nil || s.seatBeside(xz) != nil else { return false }
        lapNext = s.now + Double.random(in: 20...45, using: &Rng.g)
        let want = (0.2 + 0.4 * p.bond + 0.25 * p.love) * (0.3 + 0.7 * (1 - aloof))
        guard Float.random(in: 0...1, using: &Rng.g) < want else { return false }
        if let lap = s.lapPerch, !lapTaken(lap), canClimb(lap, s.room.floorY ?? pos.y), Float.random(in: 0...1, using: &Rng.g) < (cat ? 0.7 : 0.6) {
            lapNext = s.now + Double.random(in: 60...150, using: &Rng.g)
            onPerch = nil; perchGoal = lap
            begin(.perch)
            return true
        }
        joinNext = 0
        if joinSeat(1) { lapNext = s.now + Double.random(in: 60...150, using: &Rng.g); return true }
        return false
    }
    private func joinSeat(_ chance: Float) -> Bool {
        guard s.now > joinNext, stage.rawValue >= Stage.juvenile.rawValue, stage != .senior || !s.stairPerches.isEmpty,
              simd_distance(pos, s.userPos) < 5, let seat = s.seatBeside(xz) else { return false }
        let pc = seat.0, aim = seat.1
        joinNext = s.now + Double.random(in: 45...120, using: &Rng.g)
        guard Float.random(in: 0...1, using: &Rng.g) < chance else { return false }
        onPerch = nil; perchGoal = pc; perchAim = aim
        begin(.perch)
        return true
    }
    /// 지금 높은 곳에서 q 쪽 바닥으로 뛰어내림 (줄에 끌리거나, 너무 높아 낑낑대다 끝내 내려올 때)
    /// 내려가기 시작 (0.13.32): 면 위를 걸어 가장자리까지 간 뒤(phase 7) 가장자리에서 뛰어내림(phase 6, 무게대로 떨어지는 포물선).
    /// 예전엔 면 가운데서 바깥 바닥까지 0.4초 만에 곧게 옮겨, 소파 옆면을 통과하는 순간이동처럼 보였음
    private func startDown(toward q: SIMD2<Float>) { jumpDown(toward: q) }
    private func jumpDown(toward q: SIMD2<Float>) {
        guard let pc = onPerch else { return }
        let fy = s.room.floorY ?? pos.y
        let u = q - xz
        let l = simd_length(u)
        let dir = l > 0.01 ? u / l : SIMD2<Float>(fwd.x, fwd.z)
        // 0.13.31: 면 밖으로 몸 길이 반 + 12cm 지난 바로 앞 바닥 (뛰어내리는 거리 70cm 까지). 예전엔 길찾기 칸을 80cm 반경에서 찾아
        // 멀리 떨어진 칸으로 0.4초 만에 날아가 순간이동처럼 보였음
        var k: Float = 0.05
        while k < 0.7 {
            let w = SIMD3<Float>(pos.x + dir.x * k, pc.center.y, pos.z + dir.y * k) - pc.center
            if abs(simd_dot(w, pc.ax)) > pc.half.x || abs(simd_dot(w, pc.az)) > pc.half.y { break }
            k += 0.03
        }
        // 가장자리 안쪽 자리(몸 길이 반 + 4cm 안) — 거기까지 걸어감
        let edgeK = max(0, k - 0.03 - 0.13 * g - 0.04)
        edgeP = SIMD3<Float>(pos.x + dir.x * edgeK, pos.y, pos.z + dir.y * edgeK)
        var want = xz + dir * (k + 0.13 * g + 0.15)
        // 다른 팸이 있는 자리엔 내려앉지 않음 — 가장자리를 따라 옆으로 비킴
        let side = SIMD2<Float>(dir.y, -dir.x)
        for off: Float in [0, 0.3, -0.3, 0.55, -0.55] {
            let c = want + side * off
            if !others.contains(where: { simd_distance($0.xz, c) < 0.16 * $0.size + 0.14 * g }) { want = c; break }
        }
        // 0.13.44: 내려앉을 바닥이 갈 수 있는 칸(현실 가구·가상 가구·벽 밖이 아닌 곳)이어야 — 아니면 옆으로 돌려 가며 찾음.
        // 예전엔 둘레 2칸에 없으면 그 자리 그대로 뛰어내려 (탐험 중) 가상 가구 속에 파묻혔음
        let nav = s.room.nav
        let wall = { (c: SIMD2<Float>) in self.jumpBlocked(self.pos, SIMD3<Float>(c.x, self.s.room.floorY ?? self.pos.y, c.y)) }   // 0.13.72: 높은 가구 너머도      // 0.13.46: 벽 너머(옆방)엔 내려앉지 않음
        // 0.13.70: 내려앉을 바닥은 몸 앞·뒤(뛰는 쪽으로 놓임)까지 갈 수 있는 칸 — 전엔 몸 가운데 칸만 봐서 엉덩이·머리가 가구 속에 내려앉았음
        let fits = { (c: SIMD2<Float>) -> Bool in
            var d = c - self.xz
            d = simd_length(d) > 0.01 ? simd_normalize(d) : dir
            let a = c + d * (0.14 * self.g), b = c - d * (0.16 * self.g)
            return !nav.ready || nav.open || (nav.walkable(a.x, a.y) && nav.walkable(b.x, b.y))
        }
        // 0.13.81: 내려앉을 바닥에서 바닥에서 뛰어올랐던 자리까지 걸어갈 길이 있어야 — 갈 수 있는 칸이어도 선반·가구·벽 사이에 갇힌
        // 작은 칸(다른 데와 이어지지 않음)에 내려앉으면, 거기서는 어디로 가는 길도 없어 탐험 중 고르는 일마다 '길 없음'으로 떨어져
        // 그 자리에서 둘러보기·앉기·그루밍만 몇 분씩 되풀이했음(손뼉 칠 때까지). 몇 번 이어 뛰어 처음 자리와 멀어져도 바닥은 이어져 있음
        let linked = { (c: SIMD2<Float>) -> Bool in
            guard nav.ready, !nav.open, let r = self.floorRef else { return true }
            return nav.path(from: c, to: r) != nil
        }
        if let cell = nav.nearest(want.x, want.y, r: 2), simd_distance(nav.center(cell), want) < 0.2, !wall(nav.center(cell)), fits(nav.center(cell)), linked(nav.center(cell)) { perchSpot = nav.center(cell) }
        else {
            let reach = k + 0.13 * g + 0.15
            var found: SIMD2<Float>?
            for a: Float in [0.5, -0.5, 1.0, -1.0, 1.6, -1.6, 2.4, -2.4, .pi] {
                let d = SIMD2<Float>(dir.x * cos(a) - dir.y * sin(a), dir.x * sin(a) + dir.y * cos(a))
                let c = xz + d * reach
                if nav.walkable(c.x, c.y), !wall(c), fits(c), linked(c), !others.contains(where: { simd_distance($0.xz, c) < 0.16 * $0.size + 0.14 * g }) { found = c; break }
            }
            if found == nil, let cell = nav.nearest(want.x, want.y, r: 8), !wall(nav.center(cell)), linked(nav.center(cell)) { found = nav.center(cell) }
            if found == nil {
                // 이어진 바닥을 조금 더 멀리(뛸 수 있는 거리 1.4배까지)
                for a in stride(from: Float(0), to: 2 * .pi, by: .pi / 8) {
                    let c = xz + SIMD2<Float>(cos(a), sin(a)) * reach * 1.4
                    if nav.walkable(c.x, c.y), !wall(c), linked(c) { found = c; break }
                }
            }
            if found == nil {
                // 둘레 어디에도 벽을 안 넘는 바닥이 없으면 올라온 자리(옛 perchSpot)로
                for a in stride(from: Float(0), to: 2 * .pi, by: .pi / 8) {
                    let c = xz + SIMD2<Float>(cos(a), sin(a)) * reach
                    if nav.walkable(c.x, c.y), !wall(c) { found = c; break }
                }
            }
            perchSpot = found ?? want
        }
        // 0.13.90: 방에 놓은 물건의 면(캣타워 발판·해먹)에서는 정의서 공통 단계 '내리기'(Fit.planDown)로 — 가장자리 자리·내려앉을 바닥·
        // 위로 뜨는 빠르기를 뛰는 길이 아래 발판·틀 막대·천을 뚫지 않게 검사와 같은 식으로 고름
        var downVy: Float = 0.8
        if pc.prop && pc.stair == 0 {
            let exSaved = nav.extra
            nav.extra = []
            let rect = Fit.Rect(c: SIMD2<Float>(pc.center.x, pc.center.z), ax: simd_normalize(SIMD2<Float>(pc.ax.x, pc.ax.z)), az: simd_normalize(SIMD2<Float>(pc.az.x, pc.az.z)), half: pc.half, y: pc.center.y)
            let downOK = { (c: SIMD2<Float>) -> Bool in
                guard (!nav.ready || nav.open || nav.walkable(c.x, c.y)) && !wall(c) && !self.others.contains(where: { simd_distance($0.xz, c) < 0.16 * $0.size + 0.14 * self.g }) else { return false }
                // 0.14.11: 이어진 바닥인지는 방에 놓은 물건(캣타워 발판·다리 둘레)도 넣고 봄 — 전엔 물건을 뺀 칸으로 봐, 캣타워와 살림·벽 사이
                // 막힌 구석도 '이어짐'이라 그리로 뛰어내려 못 나왔음 (0.14.10 기기, 타샤)
                let cur = nav.extra
                nav.extra = exSaved
                defer { nav.extra = cur }
                return linked(c)
            }
            // 0.14.81 (439 기록 은비·스타: 캣타워에서 내려앉으며 뒷발이 노즈워크 매트 가장자리 속 3cm): 앞발·뒷발 자리 높이가 같은(1.5cm 안) 바닥을 먼저,
            // 없으면 전처럼
            let level = { (c: SIMD2<Float>) -> Bool in
                let h = self.landHeights(c, from: rect.c)
                return abs(h.x - h.y) < 0.015
            }
            let plan = Fit.planDown(petBody, items: propItems(), from: rect, floorY: fy, toward: q, ok: { level($0) && downOK($0) })
                ?? Fit.planDown(petBody, items: propItems(), from: rect, floorY: fy, toward: q, ok: downOK)
            nav.extra = exSaved
            if let pl = plan {
                edgeP = SIMD3<Float>(pl.takeoff.x, pos.y, pl.takeoff.z)
                perchSpot = pl.land
                downVy = pl.vy
            }
        }
        fromP = pos
        toP = SIMD3<Float>(perchSpot.x, fy, perchSpot.y)
        perchGoal = pc
        begin(.perch)
        plannedVy = downVy
        phase = 7; actT = 0
        perchWhines = 0
        // 0.13.83: 붙여 둔 계단이 있으면 면 위를 걸어 계단 쪽 가장자리로 간 뒤 한 칸씩 내려옴 (강아지는 늘, 고양이는 노묘·어린 고양이·높을 때)
        stairPend = nil
        stairTopOff = false; downToward = q
        var viaStairs: ItemUse.Stair?
        if Dog.freeUse, pc.stair == 0, !pc.prop, !pc.lap, !pc.body, !pc.shelf {
            let near = itemsBy(pc)
            if let st = stairDown(pc) { viaStairs = chooseStairDown(pc, st, fy) }
            // 계단 없이 (또는 계단이 없는 면): 뛰어내리는 길이 둘레 물건을 뚫으면 가장자리를 따라 트인 자리로. 그런 자리가 없고 계단이 있으면 계단으로
            if viaStairs == nil || viaStairs == .leap, !near.isEmpty,
               Fit.dropVy(petBody, from: SIMD3<Float>(edgeP.x, pos.y, edgeP.z), to: SIMD3<Float>(perchSpot.x, fy, perchSpot.y), items: near) == nil
                || Fit.overlap(petBody, Fit.Pose(at: perchSpot, yaw: atan2(perchSpot.x - edgeP.x, perchSpot.y - edgeP.z), footY: fy), near).pen > 0.004 {
                if let p = dropSpot(pc, near, fy, toward: q) {
                    edgeP = p.takeoff; perchSpot = p.land; plannedVy = p.vy
                    toP = SIMD3<Float>(p.land.x, fy, p.land.y)
                    edgeWalk = max(3, simd_distance(SIMD2<Float>(edgeP.x, edgeP.z), xz) / 0.12)
                } else if viaStairs != nil { viaStairs = .step }
            }
            if let w = viaStairs { used("계단 내려오기", w.rawValue) }
        }
        if let st = stairDown(pc), viaStairs != nil ? viaStairs != .leap : !cat || stage == .senior || stage.rawValue < Stage.adolescent.rawValue || pos.y - fy > jumpDownMax() || Float.random(in: 0...1, using: &Rng.g) < 0.25 {
            let inw = -SIMD3<Float>(st.hi.az.x, 0, st.hi.az.z)
            let tucked = Dog.stairSkipOn && stairTucked(pc, st, limit: jumpDownMax())
            let skip = tucked || viaStairs == .low
            var from = st.hi.stairBack
            if tucked {
                // 소파 면이 시작하는 곳에서 (계단 뒤 끝은 소파 면 안쪽이라 거기서 아랫칸까지는 멂)
                from = st.lo.center
                for _ in 0..<60 {
                    let w = from - pc.center
                    if abs(simd_dot(w, pc.ax)) <= pc.half.x && abs(simd_dot(w, pc.az)) <= pc.half.y { break }
                    from += inw * 0.01
                }
            }
            var e = from + inw * (0.13 * g + 0.06)
            let d = e - pc.center
            let lx = max(-pc.half.x, min(pc.half.x, simd_dot(d, pc.ax))), lz = max(-pc.half.y, min(pc.half.y, simd_dot(d, pc.az)))
            e = pc.center + pc.ax * lx + pc.az * lz
            e.y = pos.y
            // 계단 쪽 길에 다른 팸이 있고 그냥 뛰어내릴 만하면 계단으로 안 감 (443 기록 쿤스: 계단 머리에 누운 깨몽을 밟고 지나가 14cm 겹침)
            if !(Dog.perchWayOn && stage != .senior && pos.y - fy <= jumpDownMax() && wayTaken(pos, e, y: pos.y)) {
                edgeP = e
                stairPend = skip ? st.lo : st.hi
                stairTopOff = viaStairs == .top && !skip
                if Dog.freeUse { edgeWalk = max(3, simd_distance(SIMD2<Float>(e.x, e.z), xz) / 0.12) }
            } else if viaStairs != nil, let p = dropSpot(pc, itemsBy(pc), fy, toward: q) {
                // 계단으로 못 가 그냥 뛰어내릴 때도 곁 물건을 안 뚫는 자리에서
                edgeP = p.takeoff; perchSpot = p.land; plannedVy = p.vy
                toP = SIMD3<Float>(p.land.x, fy, p.land.y)
                edgeWalk = max(3, simd_distance(SIMD2<Float>(edgeP.x, edgeP.z), xz) / 0.12)
            }
        }
    }
    /// 뛰어내려 앉을 때 앞발·뒷발이 닿을 바닥 높이 (from 에서 c 쪽을 보고 내려앉음)
    private func landHeights(_ c: SIMD2<Float>, from a: SIMD2<Float>) -> SIMD2<Float> {
        let v = c - a, l = simd_length(v)
        let d = l > 0.01 ? v / l : SIMD2<Float>(fwd.x, fwd.z)
        let p = c + d * (max(0.04, anim.D.pawZ.x) * g), b = c - d * (max(0.04, -anim.D.pawZ.y) * g)
        return SIMD2<Float>(groundTop(p.x, p.y), groundTop(b.x, b.y))
    }
    private var downWait = 0                 // 내려앉을 자리에 다른 팸이 있어 다시 고른 번 수
    private var edgeP = SIMD3<Float>(0, 0, 0)
    /// 마지막으로 바닥에서 뛰어오른 자리 (0.13.81)
    private var floorRef: SIMD2<Float>?
    private var lapNext: Double = 0
    private var coughAt: Double = 0
    private var landY: Float = 0
    private var landBody = false
    private var perchCheckAt: Double = 0
    /// 무릎·몸 위 꾹꾹이 (0.13.44): 0 안 함 · 1 일어서는 중 · 2 꾹꾹 누르는 중
    private var kneadState = 0, kneadUntil: Double = 0, kneadNext: Double = 0
    /// 친한 고양이(친밀도 50% 넘게)가 내 몸 위에 오르거나 놓이면 대개 먼저 꾹꾹이 — 앞발을 번갈아 눌러 골골
    private func startLapKnead() -> Bool {
        guard cat, !baby, pet.bond > 0.5, Float.random(in: 0...1, using: &Rng.g) < 0.4 + 0.5 * pet.bond else { return false }
        kneadState = 1
        anim.setPosture("stand")
        return true
    }
    private func lapKneadTick() {
        let now = s.now
        switch kneadState {
        case 1:
            if anim.posture == "stand" && anim.settled && !anim.busy {
                anim.hold("knead"); kneadState = 2
                kneadUntil = now + Double.random(in: 4...9, using: &Rng.g)
            }
        case 2:
            purrUntil = max(purrUntil, now + 1.5)
            if now > kneadUntil {
                anim.stop(); kneadState = 0
                anim.setPosture(Bool.random(using: &Rng.g) ? "loaf" : "curl")
                kneadNext = now + Double.random(in: 60...150, using: &Rng.g)
            }
        default:
            // 오래 머무는 동안 가끔 다시 (1~2분 남짓마다, 마음 내킬 때)
            if kneadNext == 0 { kneadNext = now + Double.random(in: 60...150, using: &Rng.g) }
            if now > kneadNext {
                kneadNext = now + Double.random(in: 60...150, using: &Rng.g)
                _ = startLapKnead()
            }
        }
    }
    private var holdPalms: [(Double, Float)] = []
    /// 무릎·몸 위 자리가 아직 그대로인지: 내가 직접 놓은 자리면 같은 자세로 같은 자리에 앉아 있는지, 고양이가 스스로 오른 무릎이면 무릎 자리
    private func lapStill(_ pc: Perch) -> Bool {
        if pc.body { return s.bodyStill(pc.center) }
        return s.lapPerch.map { simd_distance($0.center, pc.center) < 0.2 } ?? false
    }
    /// 지금 올라가 있는 내 몸 자리 (PlaySession 이 그 자리를 다른 팸 길에서 비킬 몸으로 세지 않게)
    var bodyPerch: SIMD3<Float>? { onPerch.flatMap { $0.body ? $0.center : nil } }
    /// 내 몸 위에 내려놓임 (0.13.11): 무릎처럼 쉬다가(강아지 20~60초, 고양이 1~4분) 바닥으로 뛰어내림.
    /// 내가 일어서거나 자리를 옮겨 앉으면 그 자리에 떠 있지 않고 바로 떨어져 내려옴
    private func placedOnBody() {
        let pc = Perch(center: pos, ax: SIMD3<Float>(1, 0, 0), az: SIMD3<Float>(0, 0, 1), half: SIMD2<Float>(0.12, 0.12), lap: true, body: true)
        onPerch = pc
        perchGoal = pc
        if let cell = s.room.nav.nearest(pos.x, pos.z, r: 12) { perchSpot = s.room.nav.center(cell) }
        else {
            let u = xz - SIMD2<Float>(s.userPos.x, s.userPos.z)
            perchSpot = xz + (simd_length(u) > 0.01 ? simd_normalize(u) : SIMD2<Float>(0, 1)) * 0.45
        }
        fx("thump", gain: -32)
        begin(.perch)
        phase = 4
        // 강아지 20~40초, 고양이 40~90초 쉬다가 바닥으로 뛰어내림 (내가 자세를 바꾸면 그 전에 내려옴)
        until = s.now + (cat ? Double.random(in: 40...90, using: &Rng.g) : Double.random(in: 20...40, using: &Rng.g))
        if baby || !startLapKnead() { anim.setPosture(baby ? "newborn" : ((cat ? ["loaf", "curl", "sit"] : ["sit", "down", "rest"]).randomElement(using: &Rng.g) ?? "sit")) }
    }
    /// 소파·탁자 위에 내려놓임: 그 면 위에서 쉬다가, 뛰어내릴 만한 높이면 스스로 내려옴 (너무 높으면 낑낑대며 안아 주길 기다림)
    private func landUp(_ y: Float) {
        let c = SIMD3<Float>(pos.x, y, pos.z)
        let match = { (p: Perch) -> Bool in
            let d = c - p.center
            return abs(simd_dot(d, p.ax)) < p.half.x + 0.06 && abs(simd_dot(d, p.az)) < p.half.y + 0.06 && abs(d.y) < 0.12
        }
        var pc = s.propPerches.first(where: { match($0) && abs($0.center.y - y) < 0.04 }) ?? s.room.perches.values.first(where: match)
            ?? Perch(center: c, ax: SIMD3<Float>(1, 0, 0), az: SIMD3<Float>(0, 0, 1), half: SIMD2<Float>(0.15, 0.15))
        pc.center.y = y
        onPerch = pc
        perchGoal = pc
        perchWhines = 0
        if let cell = s.room.nav.nearest(pos.x, pos.z, r: 10) { perchSpot = s.room.nav.center(cell) }
        else {
            let u = SIMD2<Float>(s.userPos.x, s.userPos.z) - xz
            perchSpot = xz + (simd_length(u) > 0.01 ? simd_normalize(u) : SIMD2<Float>(0, 1)) * 0.45
        }
        begin(.perch)
        phase = 4
        if pc.stair > 0 && !baby {
            // 계단에 내려놓음: 둘러보고(1~2초) 한 칸씩 내려옴 (0.13.83)
            until = s.now + Double.random(in: 0.8...2, using: &Rng.g)
            anim.setPosture(standName)
            return
        }
        until = s.now + Double.random(in: 20...80, using: &Rng.g)
        anim.setPosture(baby ? "newborn" : ((cat ? ["sit", "loaf", "down"] : ["sit", "down", "rest"]).randomElement(using: &Rng.g) ?? "sit"))
    }
}

// MARK: - 함께 사는 팸들 (0.11.0)
// 몸이 겹치지 않게: 길찾기에서 서로 비켜 감 + 다른 팸 몸으로 들어가는 걸음은 멈추고 기다림 + 겹치면 천천히 떼어 놓음.
// 어울림: PlaySession.pack 이 둘을 골라 짝을 지어 줌 — 냄새 맡기(인사)·쫓고 쫓기·맞붙기(가벼운 놀이 싸움)·다툼(으르렁)·모른 척
extension Dog {
    /// 0.14.66 좁은 틈 길을 찾을 때 비켜 갈 다른 팸 둘레: 두 몸의 실제 반폭 + 2cm (평소 원은 이보다 넓어, 한 팸이 틈 곁에 서 있기만 해도 길이 없었음).
    /// 정말 닿는 걸음은 걸음마다 몸 모양으로 막고 기다림 (intoPack)
    private func packTight() -> [(c: SIMD2<Float>, r: Float)] {
        var out: [(c: SIMD2<Float>, r: Float)] = []
        let me: Float = petBody.halfW + 0.02
        for o in others where !(act == .social && mate === o) {
            let r: Float = min(o.petBody.halfW + me, simd_distance(xz, o.xz) - 0.04)
            if r > 0.06 { out.append((c: o.xz, r: r)) }
        }
        return out
    }
    var others: [Dog] { s.dogs.filter { $0 !== self && $0.entity.isEnabled } }
    /// 몸 크기 (성견 = 1)
    var size: Float { anim.growth.g }

    /// 몸 캡슐 (바닥 위 선분 엉덩이~머리 앞 + 반폭). 옆으로 누우면 폭이 넓어짐
    private func capsule(at q: SIMD2<Float>? = nil, yaw yq: Float? = nil) -> (SIMD2<Float>, SIMD2<Float>, Float) {
        let c = q ?? xz, y = yq ?? yaw
        let f = SIMD2<Float>(sin(y), cos(y))
        let gg = size
        let wide = anim.posture == "side" || anim.posture == "belly" || anim.posture == "curl"
        return (c - f * (0.15 * gg), c + f * (0.19 * gg), (wide ? 0.09 : 0.06) * gg)
    }

    private static func segDist(_ a0: SIMD2<Float>, _ a1: SIMD2<Float>, _ b0: SIMD2<Float>, _ b1: SIMD2<Float>) -> Float {
        func pt(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
            let ab = b - a
            let t = max(0, min(1, simd_dot(p - a, ab) / max(1e-6, simd_dot(ab, ab))))
            return simd_distance(p, a + ab * t)
        }
        // 교차하면 0
        func cross(_ u: SIMD2<Float>, _ v: SIMD2<Float>) -> Float { u.x * v.y - u.y * v.x }
        let r = a1 - a0, sv = b1 - b0, den = cross(r, sv)
        if abs(den) > 1e-8 {
            let t = cross(b0 - a0, sv) / den, u = cross(b0 - a0, r) / den
            if t >= 0 && t <= 1 && u >= 0 && u <= 1 { return 0 }
        }
        return min(pt(a0, b0, b1), pt(a1, b0, b1), pt(b0, a0, a1), pt(b1, a0, a1))
    }

    /// 다른 팸 몸과의 틈 (음수 = 겹침). q 를 주면 내가 그 자리로 옮겼을 때
    func gap(to o: Dog, at q: SIMD2<Float>? = nil, yaw yq: Float? = nil) -> Float {
        let a = capsule(at: q, yaw: yq), b = o.capsule()
        return Dog.segDist(a.0, a.1, b.0, b.1) - a.2 - b.2
    }

    /// 안긴 팸이 내 몸 높이에 있는지 (0.14.11): 사람이 안거나 무릎에 올린 팸도 내 몸과 높이 띠(발~키)가 3cm 넘게 겹치면 몸으로 봄.
    /// 전엔 안긴 팸은 늘 없는 것으로 봐, 바닥에 앉은 내 무릎 위 도카에게 깨몽이 달려와 머리가 그대로 겹쳤음 (0.14.9).
    /// 높이 띠가 안 겹치면(서서 안음·소파 위 무릎) 예전처럼 지나감. 종·팸마다 따로 두지 않고 몸 크기만 씀
    func heldInMyWay(_ o: Dog) -> Bool {
        guard o.act == .held else { return false }
        return min(pos.y + 0.28 * size, o.pos.y + 0.28 * o.size) - max(pos.y, o.pos.y) > 0.03
    }

    /// 이 걸음이 다른 팸 몸으로 더 들어가는지 (멀어지는 걸음은 막지 않음)
    func intoPack(_ np: SIMD2<Float>) -> Bool {
        for o in others where o.act != .held || heldInMyWay(o) {
            let allow: Float = (act == .social && mate === o && social == .wrestle) ? -0.02 * size : 0.012
            let now = gap(to: o), next = gap(to: o, at: np)
            if next < allow && next < now - 1e-4 { return true }
        }
        return false
    }

    /// 0.14.83 그 자리에 그 방향으로 섰을 때 머물러 있는 다른 팸 몸과 안 겹치는지 (걸어서 지나가는 팸은 뺌 — 곧 비킴).
    /// 전엔 물건 곁에 설 자리를 고를 때 물건·방만 보고 다른 팸이 앉아 있는지는 안 봐, 그 자리까지 가서 앉은 팸 위로 몸을 돌렸음 (439 기록: 바구니 앞 스타·쿤스 12cm)
    func spotFree(_ q: SIMD2<Float>, yaw y: Float) -> Bool {
        guard Dog.packSpotOn else { return true }
        for o in others where (o.act != .held || heldInMyWay(o)) && !o.walkingBy && gap(to: o, at: q, yaw: y) < 0.005 { return false }
        return true
    }
    /// 걸어서 지나가는 중 (제자리 돌기는 아님)
    var walkingBy: Bool { anim.moving && !(anim.gait?.hasPrefix("pivot") ?? false) }

    /// 목표 자리가 다른 팸 몸 위면 그 둘레 바깥으로 (내가 있는 쪽)
    func outsidePack(_ t: SIMD2<Float>) -> SIMD2<Float> {
        var q = t
        for o in others where (o.act != .held || heldInMyWay(o)) && !(act == .social && mate === o) {
            let c = o.xz, r = 0.2 * o.size + 0.17 * size
            let d = q - c, dl = simd_length(d)
            if dl < r {
                let side = dl > 1e-3 ? d / dl : (simd_length(xz - c) > 1e-3 ? simd_normalize(xz - c) : SIMD2<Float>(1, 0))
                q = c + side * (r + 0.01)
            }
        }
        return q
    }

    /// 어울릴 수 있는 때: 깨어 있고, 혼자 쉬거나 돌아다니는 중, 아기(3주 전) 아님, 사람이 만지는 중 아님
    var socialReady: Bool {
        (act == .idle || act == .wander || act == .watch) && !baby && stage.rawValue >= Stage.social.rawValue && !touching
            && onPerch == nil && !pet.asleep && s.now > socialRest && pet.energy > 0.15
    }

    /// 먼저 다가갈 마음 (기운 × 심심함)
    var eagerness: Float { pet.energy * (1.25 - pet.fun) * (stage == .senior ? 0.5 : 1) }
    var mood: Float { pet.mood }
    var isSenior: Bool { stage == .senior }
    var energy: Float { pet.energy }

    /// 무엇을 할지: 아직 서먹하면 냄새부터, 사이가 나쁘거나 상대가 언짢으면 다툼, 지치면 모른 척, 크기가 비슷하면 맞붙기
    /// 0.14.31: 둘 다 그 나이·몸 꼴에 맞아야 맞서기(대치·으르렁·하악)·쫓기·맞붙기 — 아니면 코 인사 (FamCore Behave).
    /// 형선님 12/20 '3주차 아기가 어른 팸과 대치해 으르렁' — 전엔 어른이 아기를, 아기가 어른을 상대로도 다툼을 골랐음
    static func chooseSocial(_ a: Dog, _ b: Dog, rel: Float) -> Social {
        let k = chooseSocialRaw(a, b, rel: rel)
        let need: Behave? = k == .quarrel ? .quarrel : (k == .chase || k == .wrestle ? .chasePlay : nil)
        if let n = need, !(a.may(n) && b.may(n)) { return .sniff }
        return k
    }

    private static func chooseSocialRaw(_ a: Dog, _ b: Dog, rel: Float) -> Social {
        let r = Float.random(in: 0...1, using: &Rng.g)
        // 고양이와 강아지 (0.12.0): 서먹하면 고양이가 하악질하거나 자리를 피하고, 친해지면 코 인사·가끔 쫓기 놀이
        if a.cat != b.cat {
            if rel < 0.3 { return r < 0.35 ? .quarrel : (r < 0.7 ? .ignore : .sniff) }
            return r < 0.45 ? .sniff : (r < 0.7 ? .ignore : .chase)
        }
        // 고양이끼리: 혼자를 좋아해 모른 척이 잦고, 친하면 맞붙어 노는 장난 싸움
        if a.cat && b.cat {
            if rel < 0.2 && r < 0.5 { return .sniff }
            if b.mood < 0.35 || rel < -0.25 { return Float.random(in: 0...1, using: &Rng.g) < 0.6 ? .quarrel : .ignore }
            if min(a.energy, b.energy) < 0.35 || r < 0.3 { return .ignore }
            return Bool.random(using: &Rng.g) ? .wrestle : .chase
        }
        if rel < 0.2 && r < 0.6 { return .sniff }
        let grumpy = b.mood < 0.35 || (b.isSenior && r < 0.5) || rel < -0.25 || b.energy < 0.25
        if grumpy && Float.random(in: 0...1, using: &Rng.g) < (rel < -0.25 ? 0.8 : 0.5) { return .quarrel }
        if min(a.energy, b.energy) < 0.35 { return Bool.random(using: &Rng.g) ? .sniff : .ignore }
        if Float.random(in: 0...1, using: &Rng.g) < 0.12 { return .ignore }
        let similar = min(a.size, b.size) / max(a.size, b.size) > 0.6
        return similar && Bool.random(using: &Rng.g) ? .wrestle : .chase
    }

    /// 0.14.64 어울릴 자리가 있나: 처음부터 머리가 안 닿을 만큼 떨어져 있고(두 몸 앞 길이의 합), 다가가 설 자리가 물건·벽에 안 닿을 때만.
    /// 이미 코앞에 붙어 있거나 물건 사이에 끼어 있으면 서로 보며 도는 것만으로 겹치거나 물건으로 밀림 (12/21-08 씨앗 4: 27cm 앞 물그릇 곁)
    func socialRoom(with o: Dog, _ k: Social) -> Bool {
        guard simd_distance(xz, o.xz) > 0.25 * (size + o.size) + 0.02 else { return false }
        guard k != .chase else { return true }
        let q = spotNear(o, k == .sniff || k == .ignore ? 0 : 1), v = o.xz - q
        let nav = s.room.nav
        return (!nav.ready || nav.open || nav.walkable(q.x, q.y)) && solidScan(at: q, yaw: atan2(v.x, v.y)).pen < 0.005
    }

    func startSocial(with o: Dog, _ k: Social, lead: Bool) {
        begin(.social)
        mate = o
        social = k
        leadSocial = lead
        until = s.now + (k == .chase ? 10 : (k == .wrestle ? 9 : (k == .quarrel ? 6 : 6)))
        socialNext = s.now + 0.3
        anim.setPosture(standName)
    }

    private func endSocial(rest: Double = 10) {
        if let m = mate, m.mate === self, m.act == .social { m.until = min(m.until, s.now + 0.4) }
        mate = nil
        socialRest = s.now + rest + Double.random(in: 0...6, using: &Rng.g)
        anim.stop()
        begin(.idle, for: Double.random(in: 1.5...3, using: &Rng.g))
    }

    /// 짝 둘레의 자리: 옆구리 곁(냄새 맡기) · 정면(맞붙기) · 뒤(쫓기)
    private func spotNear(_ o: Dog, _ where_: Int) -> SIMD2<Float> {
        let f = SIMD2<Float>(sin(o.yaw), cos(o.yaw)), side = SIMD2<Float>(f.y, -f.x)
        let sgn: Float = simd_dot(xz - o.xz, side) >= 0 ? 1 : -1
        switch where_ {
        // 0.14.64: 거리를 몸 캡슐(앞 0.19 + 반폭 0.06)에서 셈 — 코끝이 상대 옆구리·코끝에 닿을락 말락. 전엔 옆 0.23·앞 0.41(두 몸 크기 1 일 때)이라,
        // 그 자리에서 상대를 보면 코가 옆구리로 8cm, 마주 보면 머리끼리 9cm 들어가는 거리였음 (꼭 겹치는 자리로 보냈음)
        case 0: return o.xz + side * sgn * (0.06 * o.size + 0.25 * size + 0.01) - f * (0.06 * o.size)       // 옆구리 곁 (머리를 상대 엉덩이 쪽으로)
        case 1: return o.xz + f * (0.25 * (o.size + size) + 0.01)                                      // 정면, 코끝이 거의 닿게
        default: return o.xz - f * (0.2 * o.size + 0.28 * size)                                       // 뒤따라
        }
    }

    /// 0.14.64 짝을 볼 때: 제자리에서 그쪽으로 도는 동안 내 머리·몸이 짝에게 들어가면 몸은 그대로 두고 고개로만 봄 (바라보기는 lookTarget 이 짝 머리로).
    /// 비켜서지 않음 — 다가가는 쪽이 처음부터 안 닿는 거리(spotNear)에 섬
    private func faceMate(_ o: Dog, _ p: SIMD3<Float>, _ dt: Float, rate: Float) -> Bool {
        let dy = Q.adiff(atan2(p.x - pos.x, p.z - pos.z), yaw)
        let ok = min(gap(to: o), social == .wrestle ? -0.025 * g : 0) - 0.005
        var a: Float = 0.2
        while a < abs(dy) + 0.2 {
            let y = yaw + (dy > 0 ? 1 : -1) * min(a, abs(dy))
            if gap(to: o, yaw: y) < ok {
                if turnGait { turnGait = false; if path.isEmpty { anim.setGait(nil) } }
                turning = false
                return true
            }
            a += 0.2
        }
        return face(p, dt, rate: rate)
    }

    private func socialStep(_ dt: Float) {
        guard let o = mate, o.entity.isEnabled, o.act == .social, o.mate === self else { endSocial(rest: 6); return }
        let now = s.now
        if now > until { finishSocial(o); return }
        switch social {
        case .sniff:
            if leadSocial {
                if phase == 0 {
                    let r = travel(dt, to: spotNear(o, 0), reach: 0.05, fast: 0)
                    if r != 0 { phase = 1; socialNext = now + 2.6; fx("sniff", gain: -20); anim.overlay("sniff_air") }
                } else {
                    _ = faceMate(o, o.pos - SIMD3<Float>(sin(o.yaw), 0, cos(o.yaw)) * (0.1 * o.size), dt, rate: 2)
                    if now > socialNext { finishSocial(o) }
                }
            } else {
                _ = faceMate(o, o.pos, dt, rate: 2)
                if phase == 0 && simd_distance(xz, o.xz) < 0.45 * max(size, o.size) + 0.1 { phase = 1; anim.overlay(o.pet.bond > 0 ? "sniff_air" : "ear_back") }
            }
        case .chase:
            if phase == 0 {
                // 둘 다 서로 보며 엎드려 엉덩이 들기(같이 놀자) → 앞선 팸이 달아나고 다른 팸이 쫓음
                if faceMate(o, o.pos, dt, rate: 3) && anim.settled && !anim.busy { phase = 1; anim.play("bow_wiggle", then: standName); if leadSocial && !cat { bark() } }
                return
            }
            if phase == 1 && anim.busy { return }
            if leadSocial {
                if phase == 1 || simd_distance(xz, spot) < 0.25 {
                    phase = 2
                    if let q = s.room.nav.randomSpot(near: xz, rMin: 0.9, rMax: 2.2) { spot = q } else { finishSocial(o); return }
                }
                if travel(dt, to: spot, reach: 0.2, fast: 2) == -1 { spot = xz }
            } else {
                phase = 2
                _ = travel(dt, to: spotNear(o, 2), reach: 0.12, fast: 2)
                if !cat && now > nextVoice { nextVoice = now + Double.random(in: 1.5...3, using: &Rng.g); if Bool.random(using: &Rng.g) { bark() } else { fx("pant", gain: -22) } }
            }
        case .wrestle:
            // 가벼운 맞붙기: 마주 보고 코끝이 닿을 만큼 다가가 앞발 툭·덮치는 척·엎드려 엉덩이 들기·장난 으르렁, 가끔 한쪽이 배를 보이며 져 줌
            if leadSocial && phase == 0 {
                if travel(dt, to: spotNear(o, 1), reach: 0.06, fast: 1) != 0 { phase = 1 }
                return
            }
            if !leadSocial && phase == 0 { _ = faceMate(o, o.pos, dt, rate: 3); if simd_distance(xz, o.xz) < 0.5 * max(size, o.size) + 0.12 { phase = 1 }; return }
            _ = faceMate(o, o.pos, dt, rate: 3)
            if now > socialNext && !anim.busy && anim.settled {
                socialNext = now + Double.random(in: 0.7...1.4, using: &Rng.g)
                let r = Float.random(in: 0...1, using: &Rng.g)
                if r < 0.28 { anim.play("paw_at", then: standName) }
                else if r < 0.5 && leadSocial { anim.play("pounce", then: standName) }
                else if r < 0.7 { anim.play("bow_wiggle", then: standName) }
                else if r < 0.82 { anim.overlay("growl"); say("growl_play", gain: -16) }
                else if r < 0.9 && !leadSocial && pet.bond >= 0 { anim.play("roll_over", then: "down"); socialNext = now + 2.2 }
                else { anim.play("hop", then: standName) }
            }
        case .quarrel:
            // 다툼: 다가간 팸에게 상대가 으르렁·짖음 → 다가간 팸이 몸을 낮추고 뒷걸음질쳐 물러남 (몸은 닿지 않음)
            if leadSocial {
                if phase == 0 {
                    if travel(dt, to: spotNear(o, 1) + (xz - o.xz) * 0.25, reach: 0.12, fast: 0) != 0 { phase = 1; socialNext = now + 1.4 }
                } else if phase == 1 {
                    _ = faceMate(o, o.pos, dt, rate: 2)
                    if now > socialNext { phase = 2; anim.play("cower", then: standName); socialNext = now + 1.2; if cat { anim.overlay("ear_back") } }
                } else if phase == 2 && now > socialNext {
                    phase = 3
                    let away = xz + simd_normalize(xz - o.xz + SIMD2<Float>(0.001, 0)) * 1.1
                    spot = s.room.nav.walkable(away.x, away.y) ? away : (s.room.nav.randomSpot(near: xz, rMin: 0.8, rMax: 1.6) ?? xz)
                } else if phase == 3 {
                    if travel(dt, to: spot, reach: 0.15, fast: 1) != 0 { finishSocial(o) }
                }
            } else {
                _ = faceMate(o, o.pos, dt, rate: 3)
                if phase == 0 && simd_distance(xz, o.xz) < 0.55 * max(size, o.size) + 0.25 {
                    phase = 1
                    if cat {
                        // 고양이: 등을 둥글게 세우고 귀를 젖힌 채 하악
                        anim.hold("arch")
                        anim.overlay("hiss", hold: true)
                        say("hiss", gain: -10)
                    } else {
                        anim.overlay("growl", hold: true)
                        say("growl", gain: -12)
                    }
                    socialNext = now + 1.2
                    vocalNext = now + 1.1
                } else if phase == 1 && now > socialNext {
                    phase = 2
                    if cat { say("growl", gain: -14) } else { bark() }
                } else if phase >= 1 && now > vocalNext {
                    // 0.13.64: 으르렁·하악 자세를 붙들고 있는 동안 소리도 이어서 (전엔 첫 1초만 소리가 나고 나머지는 입만 벌린 채 조용했음)
                    vocalNext = now + Double.random(in: 0.9...1.5, using: &Rng.g)
                    if phase == 1 { say(cat ? "hiss" : "growl", gain: cat ? -12 : -13) }
                    else if Float.random(in: 0...1, using: &Rng.g) < 0.5 { if cat { say("growl", gain: -15) } else { say("growl", gain: -14, head: "growl") } }
                }
            }
        case .ignore:
            // 모른 척: 다가가 냄새를 맡으려 하면 상대가 고개를 돌리고 자리를 뜸
            if leadSocial {
                if phase == 0 && travel(dt, to: spotNear(o, 0), reach: 0.08, fast: 0) != 0 { phase = 1; socialNext = now + 1.5; anim.overlay("sniff_air") }
                if phase == 1 && now > socialNext { anim.overlay(Bool.random(using: &Rng.g) ? "tilt_l" : "tilt_r"); finishSocial(o) }
            } else {
                if phase == 0 && simd_distance(xz, o.xz) < 0.5 * max(size, o.size) + 0.15 {
                    phase = 1
                    anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "look_r")
                    let away = xz + simd_normalize(xz - o.xz + SIMD2<Float>(0.001, 0)) * 0.9
                    spot = s.room.nav.walkable(away.x, away.y) ? away : xz
                }
                if phase == 1 { if travel(dt, to: spot, reach: 0.15, fast: 0) != 0 { phase = 2 } }
            }
        }
    }

    /// 끝: 사이가 달라지고(놀면 가까워지고 다투면 멀어짐) 놀이·사랑·기운이 바뀜. 둘 다 끝냄
    private func finishSocial(_ o: Dog) {
        guard act == .social else { return }
        let k = social
        if leadSocial {
            let dv: Float = k == .chase ? 0.05 : (k == .wrestle ? 0.06 : (k == .sniff ? 0.03 : (k == .quarrel ? -0.05 : -0.01)))
            s.relate(pid, o.pid, dv)
            for d in [self, o] {
                if k == .chase || k == .wrestle {
                    d.pet.fun = min(1, d.pet.fun + 0.18)
                    d.pet.energy = max(0, d.pet.energy - 0.05)
                }
            }
        }
        let tired = k == .chase || k == .wrestle
        endSocial(rest: tired ? 14 : 9)
        if tired { if !cat { anim.overlay("pant", hold: true) }; until = s.now + 3 }
        if o.act == .social, o.mate === self { o.endSocial(rest: tired ? 14 : 9); if tired { if !o.cat { o.anim.overlay("pant", hold: true) }; o.until = s.now + 3 } }
    }
}

// MARK: - 고양이 (0.12.0 페르시안 친칠라)
// 같은 몸·움직임·길찾기·손 감지에, 고양이다운 마음을 얹음: 혼자 있는 시간을 즐기고(식빵 자세·그루밍·창밖 구경·높은 곳),
// 마음이 내킬 때 다가와 몸을 비빔(꼬리를 세움). 쓰다듬으면 골골, 배는 아주 믿을 때만. 놀이는 사냥(노리기·엉덩이 씰룩·덮치기·앞발 톡),
// 볼일은 모래 화장실에서 파고 덮음, 발톱은 스크래처. 목소리는 야옹·가는 울음·트릴·골골·하악
extension Dog {
    /// 강아지 소리 이름 → 고양이 소리 (Sounds/cat). nil = 소리 없이 입 모양만
    nonisolated static func catVoice(_ base: String, age: Double) -> String? {
        let kitten = age < 70
        switch base {
        case "mewl": return "cat/mew"
        case "yip", "woof", "bark", "bark_double", "whine": return kitten ? "cat/mew" : "cat/meow"
        case "whimper": return kitten ? "cat/mew" : "cat/trill"
        case "growl": return "cat/growl"
        case "hiss", "purr", "chirp", "trill", "meow", "mew": return "cat/" + base
        case "sneeze": return "sneeze"
        default: return nil                      // 장난 으르렁·하품 소리 등
        }
    }

    /// 혼잣소리: 고양이는 강아지보다 조용함 — 사람 곁에서 기분이 좋으면 트릴·짧은 야옹, 배고프거나 외로우면 야옹
    func catChatter() {
        guard s.now > nextChat else { return }
        // 0.13.55: 고양이도 제 울음으로 — 12~30초마다(전엔 25~60초에 곁에 있을 때만, 그래서 골골 소리만 들렸음)
        nextChat = s.now + (baby ? Double.random(in: 6...14, using: &Rng.g) : Double.random(in: 12...30, using: &Rng.g) * tempo / max(0.5, breed.vocal))      // 0.14.16 말 많은 종(샴 vocal 2)은 6~15초마다
        guard act != .sleep, act != .eat, act != .drink, act != .nurse, act != .potty, act != .fall, act != .hunt, act != .petted, act != .held else { return }
        let p = pet
        if baby { say("mewl", gain: -17, head: "meow"); return }
        if p.food < 0.3 || (p.water < 0.3 && age >= 21) { say("meow", gain: -10, head: "meow"); return }      // 바라는 게 있으면 크게 야옹
        let near = simd_distance(pos, s.userPos) < 2.2
        let r = Float.random(in: 0...1, using: &Rng.g)
        if near && p.mood > 0.45 && r < 0.4 { say("trill", gain: -15, head: "meow") }
        else if near && r < 0.75 { say("meow", gain: -15, head: "meow") }
        else if !near && r < 0.45 { say("meow", gain: -12, head: "meow") }                 // 다른 데서 부르듯 야옹
        else if !near && r < 0.6 { say("chirp", gain: -16) }
    }

    /// 걸음: 아기는 기기·아장아장, 놀 땐 깡총(어린 고양이)·뛰기, 노릴 땐 낮게 살금살금
    func catGait(_ level: Int) -> String {
        if stalking && level == 0 { return "stalk" }
        switch stage {
        case .neonatal: return "crawl"
        case .transitional: return age < 17 ? "crawl" : "army"
        case .social: return age < 35 ? "toddle" : (level >= 2 ? "bound" : (level == 1 ? "trot" : "walk"))
        case .senior: return level >= 1 ? "walk" : "walk_senior"
        default:
            if pet.health < 0.4 { return "walk" }
            return level >= 2 ? "run" : (level == 1 ? "trot" : "walk")
        }
    }

    /// 꼬리로 마음을 보임: 반가우면 세우고, 노리거나 언짢으면 휘저음
    func catTailMood() {
        var up: Float = 0, sw: Float = 0
        let near = simd_distance(pos, s.userPos) < 2.5
        switch act {
        case .greet, .come: up = 1
        case .petted: up = anim.posture == standName ? 1 : 0
        case .idle, .wander, .ask: up = pet.mood > 0.6 && near ? 0.7 : 0
        case .eat: up = 0.4
        case .hunt: sw = 1
        case .watch: sw = 0.35
        case .social: sw = social == .quarrel ? 0.8 : (social == .wrestle || social == .chase ? 0.5 : 0); up = social == .sniff && pet.mood > 0.5 ? 0.6 : 0
        default: break
        }
        if touching && touchRegion == "belly" && pet.bond < 0.6 { sw = 0.7; up = 0 }
        anim.tailUp = up
        anim.swish = sw
    }

    /// 골골송: 만져 주거나 안길 때·꾹꾹이할 때 (소리 한 토막 ≈ 2초를 이어 냄)
    func purrTick() {
        guard s.now < purrUntil, s.now > nextPurr, !baby || age > 10 else { return }
        // 0.13.18: 골골 한 토막 = 숨 한 번(들숨·날숨, 2.3초 안팎 — 숨이 바뀌는 조용한 때에서 자름)이라, 토막 길이에 맞춰 바로 이어 냄
        // (0.13.15 는 2초씩 아무 데서나 자른 토막을 1.9초마다 겹쳐 내 숨 도중에 끊기고 크기가 튀었음)
        // 0.13.59: 소리 바꿈 — 예전 녹음(449926)은 100~200Hz 낮은 울림뿐이라 경계하며 그르렁대는 소리처럼 들렸음 → 650575(숨 들고 나는 게 또렷한
        //  부드러운 골골, 100~400Hz)에서 숨 한 번씩(2.7~3.2초) 6토막, 70Hz 아래 웅웅거림은 덜어 냄 (tools 없이 직접 자름)
        let n = SoundBank.shared.play("cat/purr", on: mouth, gain: -19)    // 골골은 입을 벌리지 않음 (say 는 입을 맞춰 벌림)
        nextPurr = s.now + Double(max(1.2, (n.map { SoundBank.shared.duration($0) } ?? 1.94) - 0.04))
    }

    /// 손에 든 낚싯대·장난감을 봄 → 사냥 (Dog.react 에서 고양이일 때)
    /// 0.13.96: 알아채기를 '빠르기 0.15 넘음 + 한가함'의 문턱 하나에서 초당 확률로 — 가까울수록·빠를수록·갓 나타난 점일수록·어리고 심심할수록 잘
    /// 알아채고, 장난감을 갖고 놀거나 다른 팸과 노는 중에도 (덜) 끌림. 전엔 점을 바로 옆에서 살살 움직이면(빠르기가 문턱 아래) 아예 보지 않았고,
    /// 돌아다니기·쉬기 밖의 일(장난감·스크래처)을 하던 중이면 늘 무시했음 (여러 고양이가 같은 순간에 달려들지 않게 확률로)
    func catToyReact(_ dt: Float) {
        let free: Set<Act> = [.idle, .wander, .watch, .come, .ask]
        let lightBusy = act == .toy || act == .social || act == .zoom || (act == .scratch && target?.base == "scratcher")
        guard free.contains(act) || lightBusy, stage.rawValue >= Stage.social.rawValue, pet.energy > 0.12, carry == nil else { return }
        guard s.now > huntNext, let w = s.wandTip() else { return }
        let d = simd_distance(SIMD2<Float>(w.tip.x, w.tip.z), xz)
        guard d < 3.0, w.tip.y - pos.y < 1.6 else { return }
        guard let t = s.props.first(where: { ($0.item == "wand" || $0.item == "laser") && $0.heldBy != nil }) else { return }
        let fresh = t.item == "laser" && s.now - s.laserOnAt < 1.5
        guard w.speed > 0.05 || fresh else { return }
        var rate: Float = (d < 0.8 ? 3.5 : (d < 1.6 ? 1.6 : 0.7)) * min(1.8, 0.7 + w.speed) * (fresh ? 1.5 : 1)
        rate *= stage.rawValue <= Stage.adolescent.rawValue ? 1.3 : (stage == .senior ? 0.45 : 1)
        rate *= 0.6 + 0.8 * (1 - pet.fun)
        if pet.energy < 0.3 { rate *= 0.4 }
        if lightBusy { rate *= 0.35 }
        guard Float.random(in: 0...1, using: &Rng.g) < rate * dt, s.claim(t, pid) else { return }
        if carry != nil { putDown() }
        target = t
        huntTip = w.tip
        huntSeenAt = s.now
        begin(.hunt)
        anim.overlay("ear_perk")
        until = s.now + Double.random(in: 30...60, using: &Rng.g)
    }

    /// 사냥: 깃털을 눈으로 쫓다가 가까이 살금살금 → 몸을 낮추고 엉덩이 씰룩 → 덮치기, 낮게 있으면 앞발로 톡톡, 머리 위면 뒷발로 서서 낚아챔
    func huntStep(_ dt: Float) {
        guard let t = target, t.heldBy != nil, let w = s.wandTip(), s.now < until, pet.energy > 0.08 else {
            stalking = false; anim.stop()
            // 레이저 (0.13.84): 점이 사라지면 잡은 게 없어 그 둘레를 찾음 — 곁(1.6m)에 장난감이 있으면 그걸 덮쳐 '잡고' 개운해함,
            // 없으면 두리번거리다 귀를 젖히고 그만둠 (실제로 레이저 놀이 끝엔 진짜 장난감을 잡게 해 줘야 함)
            if target?.item == "laser" {
                if let toy = s.props.first(where: { $0.kind == .toy && $0.heldBy == nil && !$0.inMouth && simd_distance($0.pos, pos) < 1.6 && Catalog.forKind($0.item, kind) }),
                   s.claim(toy, pid) {
                    pounceDist = min(max(0, simd_distance(SIMD2<Float>(toy.pos.x, toy.pos.z), xz) - 0.18 * g), 0.55 * g + 0.1)
                    pounceDir = SIMD2<Float>(toy.pos.x, toy.pos.z) - xz
                    anim.play("pounce", then: standName)
                    pet.fun = min(1, pet.fun + 0.08)
                    target = toy; ballNudges = 0; begin(.toy); huntNext = s.now + 4
                    return
                }
                anim.play("sniff_ground", then: standName)
                anim.overlay("ear_back")
                begin(.idle, for: 3); huntNext = s.now + 4
                return
            }
            begin(.idle, for: 2); huntNext = s.now + 4; return
        }
        if s.claim(t, pid) == false { stalking = false; begin(.idle, for: 1); return }
        huntTip = w.tip
        if w.speed > 0.1 { huntSeenAt = s.now }
        if s.now - huntSeenAt > 6 { stalking = false; anim.stop(); begin(.idle, for: 2); huntNext = s.now + 3; return }       // 깃털이 오래 가만있으면 흥미를 잃음
        let fy = s.room.floorY ?? pos.y
        let tipXZ = SIMD2<Float>(w.tip.x, w.tip.z)
        let d = simd_distance(xz, tipXZ)
        let h = w.tip.y - fy
        let reach: Float = 0.16 + 0.12 * g
        // 0.13.96: 점·깃털이 가는 쪽을 앞질러 봄 (0.3초 뒤 자리) — 전엔 지금 자리로만 가고 덮쳐, 움직이는 점을 늘 한 박자 늦게 뒤쫓았음
        let vel = s.wandVel()
        let lead = SIMD2<Float>(vel.x, vel.z) * 0.3
        let aimXZ = tipXZ + (simd_length(lead) > 0.6 ? simd_normalize(lead) * 0.6 : lead)
        let da = simd_distance(xz, aimXZ)
        switch phase {
        case 0:
            // 다가감: 멀면 걸어서, 가까워지면 살금살금. 점이 빨리 움직이면 달려감(멀면 뛰기)
            stalking = d < 1.1 && w.speed < 0.5
            if d < reach + 0.12 {
                stopMoving()
                // 가까이서 점이 빨리 움직이면 숨 고를 새 없이 곧장 덮침 — 멈춘 점만 몸을 낮춰 노림
                if w.speed > 0.35 && s.now > huntNext { phase = 2 } else { phase = 1 }
                actT = 0; return
            }
            let to = aimXZ - simd_normalize(aimXZ - xz + SIMD2<Float>(1e-4, 0)) * reach
            let fast = w.speed > 0.4 && da > 0.6 ? (da > 1.4 && stage != .senior ? 2 : 1) : 0
            if travel(dt, to: to, reach: 0.08, fast: fast) == -1 { begin(.idle, for: 1) }
        case 1:
            // 노림: 점 쪽을 보고 몸을 낮춘 채 엉덩이 씰룩 — 점이 달아나면 바로 다시 쫓음
            stalking = false
            if d > reach + 0.35 || (w.speed > 0.5 && d > reach) { phase = 0; anim.stop(); return }
            if !face(w.tip, dt, rate: 5) { return }
            if anim.current != "bow_wiggle" && !anim.busy { anim.hold("bow_wiggle") }
            if (actT > Float.random(in: 0.5...1.4, using: &Rng.g) || w.speed > 0.35) && s.now > huntNext { phase = 2 }
        default:
            // 덮치기·톡톡·낚아채기 → 잠깐 숨 고르고 다시 노림
            if !face(SIMD3<Float>(aimXZ.x, pos.y, aimXZ.y), dt, rate: 8) && actT < 0.4 { return }
            huntNext = s.now + (target?.item == "laser" ? Double.random(in: 0.4...1.0, using: &Rng.g) : Double.random(in: 0.9...2.0, using: &Rng.g))
            anim.stop()
            if h > 0.24 * g + 0.08 && h < 0.62 * g + 0.15 && d < reach + 0.1 && stage.rawValue >= Stage.juvenile.rawValue && stage != .senior {
                anim.play("swat_up", then: standName)
            } else if d < reach && h < 0.2 {
                anim.play("bat", then: standName)
            } else {
                anim.play("pounce", then: standName)
                // 덮치는 만큼 앞으로 (깃털 쪽) — 앞발 끝(몸 앞 18cm × 크기)이 깃털 아래에 닿게, 몸 길이 2배 남짓까지
                pounceDist = min(max(0, da - 0.18 * g), 0.55 * g + 0.1)
                pounceDir = aimXZ - xz
            }
            var p = pet
            p.fun = min(1, p.fun + 0.05)
            p.energy = max(0, p.energy - 0.012)
            p.bond = min(1, p.bond + 0.002)
            pet = p
            phase = 1; actT = 0
        }
    }

    /// 스크래처: 앞에 서서 앞발로 번갈아 긁음 (기분 전환·발톱 손질)
    /// 마시고 있는 그릇 (흐르는 물그릇을 둘이 함께 쓰지 않게)
    var drinkingFrom: Prop? { act == .drink ? target : nil }
    /// 지금 쓰고 있는 방 물건 (스크래처·노즈워크 매트·하우스) — 다른 팸이 같은 것을 고르지 않게
    var usingProp: Prop? { act == .scratch || houseExit != nil ? target : nil }

    // MARK: 방 살림 쓰기 (0.13.83)
    /// 노즈워크 매트에 간식이 숨어 있으면 냄새로 찾아가 코를 박고 찾아 먹음 (강아지는 거의 늘, 고양이는 덜 — 음식 동기 차이),
    /// 하우스는 쉬고 싶을 때(기운이 처지거나 아플 때, 아직 낯선 집이 무서울 때, 고양이는 숨고 싶을 때) 들어가 쉼. 한 물건은 한 팸씩
    // MARK: 냄새 (0.13.91)
    /// 숨긴 제 간식(노즈워크 매트·간식 공)의 냄새는 할 일을 고를 때만이 아니라 쉬거나 돌아다니는 동안에도 맡음 — 가까이(강아지 3m·고양이 2.2m) 있으면
    /// 1.5~3초마다 맡아 보고 찾으러 감(높은 곳에서 쉬던 고양이는 내려와서). 0.13.90 까지는 '다음 할 일 고르기' 때 한 번 주사위만 굴려,
    /// 고양이는 바로 앞 매트의 제 간식에도 한참 관심이 없었고(높은 곳·창가·쉬기가 길면 고를 때 자체가 드묾), 간식을 숨겨도 알아채지 못했음
    /// 사람이 간식을 숨긴 순간 (바스락 소리·냄새): 바로 맡아 봄
    func smellNow() { smellAt = 0 }
    /// 냄새가 나는 제 간식 자리 — 다른 팸이 쓰는 중이어도 내 간식이 그 팸 곁(30cm)이 아니면 같이 (간식 공은 한 팸씩)
    private func treatSource(within r: Float) -> Prop? {
        let list = s.props.filter { m in
            guard m.base == "snuffle" || m.base == "treatball", m.heldBy == nil, !m.inMouth, m.entity.isEnabled, simd_distance(m.pos, pos) < r else { return false }
            if let u = giveUpOn[m.uid], u > s.now { return false }
            // 0.14.56: 멈춤 지킴이가 둔 '20초 동안 다시 고르지 않음'을 냄새로 찾아가는 길도 지킴 (전엔 할 일 고르기만 봐, 막힌 매트로 1~2초 뒤 곧바로 다시 갔음)
            if let b = blockedUntil[.scratch], s.now < b { return false }
            let mine = m.hiddenFor(kind)
            guard !mine.isEmpty else { return false }
            let users = others.filter { $0.usingProp === m }
            if m.base == "treatball" { return users.isEmpty }
            return users.count < 2 && users.allSatisfy { o in !mine.contains { i in let w = m.hiddenWorld(i); return simd_distance(SIMD2<Float>(w.x, w.z), o.xz) < 0.3 } }
        }
        return list.min { simd_distance($0.pos, pos) < simd_distance($1.pos, pos) }
    }
    private func goSniff(_ m: Prop) {
        target = m
        if m.base == "treatball" { ballPushes = 0 }
        begin(.scratch)
    }
    private func smellTreats() {
        guard !baby, stage.rawValue >= Stage.social.rawValue, s.walkWorld?.hidesReal != true, s.explorePid != pid else { return }
        let resting = act == .perch && phase == 4 && onPerch.map { !$0.lap && !$0.body } == true
        guard [Act.idle, .wander, .watch, .social].contains(act) || resting else { return }
        if act == .wander && (mischiefPad || mischiefBed) { return }
        let r: Float = (cat ? 2.2 : 3.0) * (stage == .senior ? 0.7 : 1)
        guard let m = treatSource(within: r) else { return }
        let want: Float = (cat ? 0.55 : 0.85) * (pet.ill.isEmpty ? 1 : 0.4) * (pet.food > 0.92 ? 0.6 : 1)
        guard Float.random(in: 0...1, using: &Rng.g) < want else { return }
        anim.overlay("ear_perk")
        fx("sniff", gain: -22)
        if resting {
            // 높은 곳에서: 그쪽으로 뛰어내림 → 내려와 서면(idle) 바로 다시 맡아 찾으러 감
            jumpDown(toward: SIMD2<Float>(m.pos.x, m.pos.z))
            smellAt = 0
            return
        }
        goSniff(m)
    }

    /// 다른 팸이 지금(40초 안) 같은 일을 하고 있으면 덜 고름 (0.13.93 — 여럿이 동시에 와서 같은 일을 하는 모습이 잦았음)
    private func crowd(_ k: String) -> Float { others.contains { $0.doingKey == k && s.now - $0.doingAt < 40 } ? 0.3 : 1 }
    /// 고른 일 기록 (얼마나 오래 안 했는지 · 다른 팸이 보는 지금 하는 일)
    private func didNow(_ k: String) { lastDid[k] = s.now; doingKey = k; doingAt = s.now }
    /// 얼마나 오래 안 했는지 (막 했으면 0.25, 10분 넘으면 1, 한 번도 안 했으면 1.3)
    private func novelty(_ k: String) -> Float { lastDid[k] == nil ? 1.3 : 0.25 + 0.75 * fresh(k, 600) }

    /// 집 살림 쓰기 (0.13.93 다시 짬): 방에 있는 살림을 모두 후보로 놓고 무게로 하나 고름 — 종·나이·상태(기운·아픔·친함·시간)에 따른 바탕 무게 ×
    /// 오래 안 쓴 것일수록 · 다른 팸이 지금 쓰지 않을수록 · 가까울수록(8m 안). 0.13.92 까지는 정해진 차례로 하나씩 주사위를 굴려 앞 차례(매트·
    /// 방울·하우스)가 늘 먼저 걸리고, 해먹은 '창가 1.3m 안 · 낮 9~17시'일 때만 후보라 한 번도 가지 않았음
    private func useHomeThings(_ p: PetState) -> Bool {
        guard !baby, stage.rawValue >= Stage.social.rawValue, s.walkWorld?.hidesReal != true, s.explorePid != pid, onPerch == nil else { return false }
        // 숨긴 간식 냄새는 먹을 것이라 먼저 (냄새 규칙 하나 — treatSource)
        if let m = treatSource(within: 6) {
            let near = simd_distance(m.pos, pos) < (cat ? 2.2 : 3.0)
            if Float.random(in: 0...1, using: &Rng.g) < (near ? (cat ? 0.75 : 0.9) : (cat ? 0.3 : 0.65)) * (p.ill.isEmpty ? 1 : 0.4) { didNow("treat"); goSniff(m); return act == .scratch }
        }
        let young = stage.rawValue <= Stage.adolescent.rawValue
        let senior = stage == .senior
        let sick = !p.ill.isEmpty
        let free = { (q: Prop) -> Bool in q.heldBy == nil && !q.inMouth && !self.others.contains(where: { $0.usingProp === q }) && simd_distance(q.pos, self.pos) < 8 }
        let near = { (q: SIMD3<Float>) -> Float in max(0.3, 1 - simd_distance(q, self.pos) / 8) }
        var c: [(w: Float, key: String, go: () -> Void)] = []
        func add(_ w: Float, _ k: String, _ at: SIMD3<Float>, _ go: @escaping () -> Void) {
            let x = w * novelty(k) * crowd(k) * near(at)
            if x > 0.001 { c.append((x, k, go)) }
        }
        // 하우스: 숨어 쉬기 — 고단하거나 아프거나 낯가릴 때 더
        if fitsIn("house"), let h = s.props.first(where: { $0.base == "house" && free($0) }) {
            add((cat ? 0.08 : 0.04) + (p.energy < 0.5 ? 0.1 : 0) + (sick ? 0.2 : 0) + (p.bond < 0.15 ? 0.12 : 0), "house", h.pos) { self.target = h; self.houseStay = 0; self.begin(.scratch) }
        }
        // 캣타워 방울 (고양이): 어릴수록·기운 있을수록, 한 번 놀면 몇 분은 안 함
        if cat, s.now > pomCool, p.energy > 0.25, let t = s.props.first(where: { $0.base == "cattower" && free($0) && $0.pomWorld != nil }) {
            add((young ? 0.12 : (senior ? 0.02 : 0.05)) * (sick ? 0.3 : 1), "pom", t.pos) { self.target = t; self.pomN = 0; self.pomHits = 0; self.begin(.scratch) }
        }
        // 캣타워 오르기 (고양이): 발판 중 하나 — 높은 곳일수록 조금 더 (가장 높은 곳만 고르지 않음)
        if cat, stage.rawValue >= Stage.juvenile.rawValue, p.energy > 0.3, let t = s.props.first(where: { $0.base == "cattower" && $0.heldBy == nil && simd_distance($0.pos, self.pos) < 8 }) {
            let fy = s.room.floorY ?? pos.y
            let decks = s.propPerches.filter { pc in
                pc.prop && pc.stair == 0 && simd_distance(SIMD2<Float>(pc.center.x, pc.center.z), SIMD2<Float>(t.pos.x, t.pos.z)) < 0.5 && self.canClimb(pc, fy)
                    && !self.others.contains(where: { o in o.onPerch.map { simd_distance($0.center, pc.center) < 0.1 } ?? false })
            }
            let favor = ItemUse.habit(pid, "tower")          // 0.14.89 즐겨 가는 층 (버릇) · 고단하면 낮은 층
            var deckW: [(Perch, Float)] = []
            for d in decks {
                let h: Float = d.center.y - fy
                let like: Float = max(0, 1 - abs(favor * 1.2 + 0.3 - h) * 1.6), low: Float = (1 - p.energy) * max(0, 1 - h)
                deckW.append((d, 0.4 + like + low))
            }
            let deck: Perch? = Dog.freeUse ? ItemUse.pick(deckW, rnd()) : decks.randomElement(using: &Rng.g)
            if let pc = deck {
                add(Float(young ? 0.14 : (senior ? 0.03 : 0.09)) * (Float(0.6) + (pc.center.y - fy)), "tower", t.pos) {
                    if Dog.freeUse { self.startTower(pc, decks, fy); return }
                    self.onPerch = nil; self.perchAim = nil; self.perchGoal = pc
                    // 0.14.5: 높은 발판(바닥에서 60cm 넘게)은 맨 아래 발판부터 한 칸씩 이어 오름 — 전엔 고른 발판으로 바닥에서 곧장 뛰어,
                    // 바로 앞에 낮은 발판이 있는데도 1m 넘는 곳으로 한 번에 뛰는 일이 잦았음. 이어 뛰기가 막히면(Fit.planHop) 그 칸에서 쉼
                    let steps = decks.filter { $0.center.y < pc.center.y - 0.05 }.sorted { $0.center.y < $1.center.y }
                    if pc.center.y - fy > 0.6, let first = steps.first {
                        self.perchGoal = first
                        self.stairQ = Array(steps.dropFirst()) + [pc]
                    }
                    self.begin(.perch)
                }
            }
        }
        // 해먹 (고양이): 올라가 쉬기 — 창가면·낮이면 더 (햇볕·바깥 구경)
        if cat, stage.rawValue >= Stage.juvenile.rawValue,
           let hm = s.propPerches.first(where: { $0.prop && $0.stair == 0 && abs($0.center.y - (s.room.floorY ?? 0) - Prop.hammockBed) < 0.05 }),
           simd_distance(hm.center, pos) < 8, !others.contains(where: { $0.onPerch.map { simd_distance($0.center, hm.center) < 0.1 } ?? false }) {
            let day = (9..<17).contains(Int(s.hour))
            add(Float(0.1) * Float(hm.window ? 1.5 : 1) * Float(day ? 1.4 : 1) * Float(p.energy < 0.6 ? 1.3 : 1), "hammock", hm.center) { self.onPerch = nil; self.perchAim = nil; self.perchGoal = hm; self.begin(.perch) }
        }
        // 캣닢 쿠션 (고양이): 6개월 넘고 반응하는 고양이만, 한 번 하면 5~10분 쉼
        if cat, s.now > nipNext, let n = s.props.first(where: { $0.base == "catnip" && free($0) }) {
            add(0.15, "catnip", n.pos) { self.nipNext = self.s.now + Double.random(in: 300...600, using: &Rng.g); self.target = n; self.nipPhase = 0; self.begin(.scratch) }
        }
        // 바스락 터널 (고양이): 어릴수록·기운 있을수록 — 뛰어 지나가거나 숨었다 튀어나옴
        if cat, fitsIn("tunnel"), p.energy > 0.35, let t = s.props.first(where: { $0.base == "tunnel" && free($0) }) {
            add(young ? 0.14 : (senior ? 0.02 : 0.06), "tunnel", t.pos) { self.target = t; self.begin(.scratch) }
        }
        // 장난감 바구니: 심심한데 둘레에 갖고 놀 게 없으면 하나 골라 물고 나옴
        if let bx = s.props.first(where: { $0.base == "toybox" && free($0) && !wayBlocked($0) }), p.fun < 0.65, p.energy > 0.25, s.now > boxAskCool,
           !s.props.contains(where: { $0.kind == .toy && $0.heldBy == nil && !$0.inMouth && !inBox($0, bx) && simd_distance($0.pos, pos) < 3 }),
           s.props.contains(where: { $0.kind == .toy && inBox($0, bx) && Catalog.forKind($0.item, kind) }) {
            add(0.3, "toybox", bx.pos) { self.target = bx; self.begin(.scratch) }
        }
        // 캣휠 (고양이): 기운이 남을수록 — 어린·젊은 고양이, 저녁·밤에 더 (0.13.93)
        if cat, stage.rawValue >= Stage.juvenile.rawValue, !senior, p.energy > 0.45, s.now > wheelCool, let w = s.props.first(where: { $0.base == "catwheel" && free($0) }), fitsIn("catwheel") {
            let evening = s.hour >= 18 || s.hour < 1
            add((young ? 0.2 : 0.12) * (evening ? 1.5 : 1) * (sick ? 0.2 : 1), "wheel", w.pos) { self.target = w; self.begin(.scratch) }
        }
        guard !c.isEmpty else { return false }
        let total = c.reduce(Float(0)) { $0 + $1.w }
        // 살림을 쓸지 자체도 무게의 합으로 (살림이 많고 오래 안 썼을수록 자주) — 그 밖엔 돌아다니기·쉬기 등 다른 일로
        guard Float.random(in: 0...1, using: &Rng.g) < min(0.65, total) else { return false }
        var r = Float.random(in: 0...total, using: &Rng.g)
        for x in c {
            r -= x.w
            if r <= 0 { didNow(x.key); x.go(); return act == .scratch || act == .perch }
        }
        return false
    }
    /// 바구니 안에 든 장난감인지 (바구니 둘레 안·높이 25cm 아래)
    private func inBox(_ t: Prop, _ bx: Prop) -> Bool {
        guard t.kind == .toy, t.heldBy == nil, !t.inMouth else { return false }
        let l = bx.entity.convert(position: t.pos, from: nil)
        return abs(l.x) < 0.19 && abs(l.z) < 0.14 && l.y < 0.25
    }

    /// 간식 굴리는 공: 공 뒤로 가서 코로 밀거나 앞발로 툭 → 공이 굴러가고, 몇 번에 한 번 간식이 떨어지면 주워 먹음. 다 나오면 냄새 한 번 맡고 떠남
    private func treatballStep(_ dt: Float, _ b: Prop) {
        let c = SIMD2<Float>(b.pos.x, b.pos.z)
        let br: Float = 0.045                                 // 공 반지름
        switch phase {
        case 0:
            // 공 앞으로: 강아지는 코끝, 고양이는 앞발이 공에 닿을 만한 자리 (닿았는지는 치는 동안 실제 관절로 봄)
            var d = xz - c
            d = simd_length(d) > 0.01 ? simd_normalize(d) : SIMD2<Float>(-fwd.x, -fwd.z)
            let reachE: Float = cat ? 0.17 * g : 0.185 * g
            let r = travel(dt, to: c + d * (reachE + br * 0.6), reach: 0.04, fast: 0)
            if r == -1 { begin(.idle, for: 1); return }
            if r == 1 { phase = 1; ballMiss = 0 }
            if actT > 15 { begin(.idle, for: 1) }
        case 1:
            if !face(SIMD3<Float>(b.pos.x, pos.y, b.pos.z), dt, rate: 4) { return }
            if b.hiddenFor(kind).isEmpty { anim.play("sniff_ground", then: standName); begin(.idle, for: 2); return }
            // 0.14.89: 코로 미는 강아지, 앞발로 치는 강아지 — 버릇대로 (헛치면 다른 쪽으로)
            let pawP: Float = Dog.freeUse ? (ItemUse.habit(pid, "treatball") > 0.5) == (ballMiss % 2 == 0) ? 0.85 : 0.15 : 0.5
            anim.play(cat || rnd() < pawP ? "paw_at" : "nose_push", then: standName)
            ballHit = false; ballNear = 9; ballNearV = .zero
            phase = 2; actT = 0
        case 2:
            // 0.13.93: 코·앞발이 실제로 공에 닿는 순간에만 굴러감 — 닿은 관절이 움직이던 쪽·빠르기로 (전엔 0.3초에 무조건 굴렀음)
            let bc = b.pos
            if !ballHit {
                let eff = [mouthWorld] + pawWorlds
                for (i, e) in eff.enumerated() where i > 0 || !cat {
                    let v = bc - e, dl = simd_length(v)
                    if dl < ballNear { ballNear = dl; ballNearV = v }
                }
                if let t = touching(bc, r: br + 0.015, mouth: !cat, paws: true) {
                    ballHit = true
                    var dir = SIMD2<Float>(bc.x - xz.x, bc.z - xz.y)
                    let ev = SIMD2<Float>(t.v.x, t.v.z)
                    if simd_length(ev) > 0.05 { dir = simd_normalize(simd_normalize(dir + SIMD2<Float>(1e-4, 0)) + simd_normalize(ev) * 0.6) }
                    else { dir = simd_normalize(dir + SIMD2<Float>(1e-4, 0)) }
                    let sp = max(0.3, min(0.8, simd_length(ev) * 0.8 + 0.25))
                    b.setMode(.dynamic)
                    b.setVelocity(SIMD3<Float>(dir.x * sp, 0.05, dir.y * sp), spin: SIMD3<Float>(dir.y, 0, -dir.x) * sp / br)
                    fx("thump", gain: -30)
                    ballPushes += 1
                }
            }
            if actT < 1.1 { return }
            if !ballHit {
                // 헛침: 가장 가까이 갔던 만큼 고쳐 서서 다시 (세 번까지)
                ballMiss += 1
                if ballMiss > 3 { begin(.idle, for: 1); return }
                let v = SIMD2<Float>(ballNearV.x, ballNearV.z), l = simd_length(v)
                ballFix = l > 0.01 ? xz + v / l * max(0, l - br * 0.7) : xz
                phase = 7; actT = 0
                return
            }
            // 세 번에 한 번쯤(처음 몇 번은 안 나옴) 간식이 공 구멍으로 툭 떨어져 바닥에 데굴데굴 (0.13.86: 보이는 간식 조각) →
            // 팸이 소리에 귀를 쫑긋하고 그쪽을 본 뒤 → 다가가 → 고개를 숙여 집어 먹음. 전엔 나오는 순간 이미 입에 들어가 있었음
            let mineIdx = b.hiddenFor(kind)
            if ballPushes >= 2 && Float.random(in: 0...1, using: &Rng.g) < 0.45, let i = mineIdx.first {
                b.takeHidden(i)
                s.syncHidden(b)
                fx("kibble", gain: -22)
                // 0.14.36 (형선님 12/21 5번): 공 안에서 보이던 바로 그 간식이 지금 아래쪽 구멍으로 나와 바깥으로 굴러감 (전엔 공 앞 5cm 에서 생겨남)
                let hole = b.treatballMouth
                var v = SIMD2<Float>(hole.x - b.pos.x, hole.z - b.pos.z)
                if simd_length(v) < 0.01 { v = SIMD2<Float>(b.pos.x, b.pos.z) - xz }
                v = simd_length(v) > 0.01 ? simd_normalize(v) : SIMD2<Float>(fwd.x, fwd.z)
                v = simd_normalize(v + SIMD2<Float>(-v.y, v.x) * Float.random(in: -0.3...0.3, using: &Rng.g))
                let fy = s.room.floorY ?? pos.y
                if kibble == nil {
                    let e = ModelEntity(mesh: .generateSphere(radius: 0.0085), materials: [Geo.mat(SIMD3<Float>(0.50, 0.30, 0.15), rough: 0.75)])
                    e.scale = SIMD3<Float>(1.2, 0.75, 1)
                    s.root.addChild(e)
                    kibble = e
                }
                guard let k = kibble else { return }
                k.isEnabled = true
                kibPos = SIMD3<Float>(b.pos.x, fy + 0.007, b.pos.z) + SIMD3<Float>(v.x, 0, v.y) * 0.05      // 구멍 바로 밖 (공 반지름 4.5cm)
                kibVel = v * Float.random(in: 0.25...0.45, using: &Rng.g)
                k.position = kibPos
                phase = 3; actT = 0
            } else { phase = mineIdx.isEmpty ? 1 : 0; actT = 0 }
        case 3:
            // 떨어진 간식을 봄 (굴러가는 동안)
            if actT < 0.15 { anim.overlay("ear_perk") }
            _ = face(SIMD3<Float>(kibPos.x, pos.y, kibPos.z), dt, rate: 4)
            if actT < 0.9 { return }
            phase = 5; actT = 0
        case 7:
            // 헛친 만큼 고쳐 섬
            let r = shuffle(dt, to: ballFix)
            if r == 0 && actT < 2 { return }
            stopMoving()
            phase = 1; actT = 0
        case 5:
            // 간식 앞으로 → 실제 입 자리를 재며 맞춤 (닫힌 고리)
            var d = SIMD2<Float>(kibPos.x, kibPos.z) - xz
            let l = simd_length(d)
            d = l > 0.01 ? d / l : SIMD2<Float>(fwd.x, fwd.z)
            if l > 0.32 && reachN == 0 && !reachMoving {
                let stand = SIMD2<Float>(kibPos.x, kibPos.z) - d * (0.17 * g)
                let r = travel(dt, to: stand, reach: 0.04, fast: 0)
                if r == 0 && actT < 6 { return }
                if r == -1 { begin(.idle, for: 1); return }
            }
            switch reachMouth(SIMD2<Float>(kibPos.x, kibPos.z), y: kibPos.y + 0.004, tol: 0.03, dt: dt) {
            case .going: if actT > 10 { begin(.idle, for: 1) }; return
            case .blocked: begin(.idle, for: 1); return
            case .there: anim.play("eat_lift", then: standName); phase = 6; actT = 0
            }
        case 6:
            // 고개를 숙여 입이 실제로 닿는 순간 간식이 사라짐 → 씹음 (닿지 않으면 다시 맞춤)
            if kibble?.isEnabled == true && !mouthOn(kibPos, r: 0.035) {
                if actT < 1.8 { return }
                kibTries += 1
                if kibTries > 2 { begin(.idle, for: 1); return }
                reachKey = SIMD2<Float>(9e9, 9e9)
                phase = 5; actT = 0
                return
            }
            if kibble?.isEnabled == true {
                kibTries = 0
                kibble?.isEnabled = false
                fx(cat ? "chew" : "chomp", gain: -18)
                pet.food = min(1, pet.food + 0.015)
                pet.fun = min(1, pet.fun + 0.06)
                pet.energy = max(0, pet.energy - 0.01)
                ballPushes = 0
            }
            if actT < 1.4 { return }
            phase = 4; actT = 0
        default:
            if actT < 0.6 { return }
            if !b.hiddenFor(kind).isEmpty && actT < 60 { phase = 0; actT = 0 } else { anim.overlay("lick_lips"); begin(.idle, for: 2) }
        }
    }
    private func rollKibble(_ dt: Float) {
        guard let k = kibble, k.isEnabled else { return }
        if act != .scratch { k.isEnabled = false; return }       // 다른 일로 바뀌면(먹지 못함) 치움
        guard simd_length(kibVel) > 0.005 else { return }
        kibPos.x += kibVel.x * dt; kibPos.z += kibVel.y * dt
        kibVel *= max(0, 1 - 3.2 * dt)
        k.position = kibPos
        k.orientation = simd_quatf(angle: simd_length(kibVel) * dt / 0.0085, axis: simd_normalize(SIMD3<Float>(kibVel.y, 0, -kibVel.x) + SIMD3<Float>(0, 1e-5, 0))) * k.orientation
    }

    /// 캣닢 쿠션 (0.13.86 다시 씀, 0.14.9 고침):
    /// 입이 쿠션에 닿게 다가가 → 코를 대고 킁킁(2~3초) → 쿠션을 핥고 씹음(쿠션이 들썩) → 볼을 쿠션에 비빔 → 코끝이 쿠션 가장자리에 오게 조금 물러나
    /// 쿠션 곁에서 벌렁 누워 등을 비비며 뒹굶(4~6초, 그르렁) → 옆으로 누워 뒷발 차기(3~5초) → 일어나 우다다(65%) 또는 멍하니 식빵(35%).
    /// 쿠션은 바닥에 그대로 두고, 뒹구는 동안 실제 앞발이 쿠션에 닿을 때만 조금 밀림. 한 번 하면 1~2시간은 냄새만 맡음(차분).
    /// 0.14.9: 전엔 쿠션을 입에 물고 누웠는데, 이 일이 중간에 끊기면(부름·다른 일) 쿠션을 문 채 돌아다녔음 — 16cm 쿠션을 입에 물고 다니는 고양이는 없음.
    /// 실제 고양이는 캣닢 쿠션을 냄새 맡고 핥고 씹고 볼·몸을 비비며 곁에서 뒹굶 (물어 나르지 않음)
    /// 생후 6개월 전 고양이는 취하지 않고 장난감처럼 앞발로 툭툭 치고 덮침
    private func catnipStep(_ dt: Float, _ n: Prop) {
        let c = SIMD2<Float>(n.pos.x, n.pos.z)
        let grown = age >= 180
        switch phase {
        case 0:
            var d = xz - c
            d = simd_length(d) > 0.01 ? simd_normalize(d) : SIMD2<Float>(-fwd.x, -fwd.z)
            // 고개를 숙이면 입(몸 가운데에서 0.185 × 크기 앞)이 쿠션 가운데에 닿는 자리
            let r = travel(dt, to: c + d * (0.17 * g), reach: 0.04, fast: 0)
            if r == -1 { begin(.idle, for: 1); return }
            if r == 1 { phase = 1 }
            if actT > 15 { begin(.idle, for: 1) }
        case 1:
            if !face(SIMD3<Float>(n.pos.x, pos.y, n.pos.z), dt, rate: 4) { return }
            anim.setPosture(standName)
            anim.hold("sniff_ground")
            fx("sniff", gain: -20)
            until = s.now + Double.random(in: 2...3, using: &Rng.g)
            phase = 2
        case 2:
            if s.now < until { return }
            anim.stop()
            if !grown {
                // 어린 고양이: 앞발로 툭툭 → 덮침 (쿠션이 밀려남)
                anim.play("paw_at", then: standName)
                phase = 10; actT = 0
                return
            }
            guard s.now > nipCalmUntil else { anim.overlay("ear_perk"); begin(.idle, for: 1.5); return }     // 얼마 전에 취했음 — 냄새만
            nipCalmUntil = s.now + Double.random(in: 3600...7200, using: &Rng.g)
            // 0.14.89: 취하는 세기만큼 — 약하면 볼만 비비고, 보통이면 뒹굴고, 세면 뒷발 차기·우다다까지 (전엔 모든 고양이가 늘 같은 차례를 끝까지)
            nipDeep = Dog.freeUse ? ItemUse.catnip(useWhy("catnip"), rnd()) : 1
            if Dog.freeUse {
                used("캣닢", nipDeep < 0.3 ? "약함" : (nipDeep < 0.6 ? "보통" : "셈"))
                if nipDeep < 0.3 || rnd() < 0.25 { anim.overlay("nuzzle"); until = s.now + 2.5; phase = 4; actT = 0; return }
            }
            // 핥고 씹기: 고개를 숙여 쿠션을 씹는 움직임 + 쿠션이 들썩
            anim.hold("eat")
            fx("lick", gain: -22)
            until = s.now + Double.random(in: 3...5, using: &Rng.g)
            phase = 3; actT = 0
        case 3:
            if Float.random(in: 0...1, using: &Rng.g) < dt * 2 { fx(Bool.random(using: &Rng.g) ? "lick" : "chew", gain: -24); n.setVelocity(SIMD3<Float>(Float.random(in: -0.04...0.04, using: &Rng.g), 0.03, Float.random(in: -0.04...0.04, using: &Rng.g))) }
            if s.now < until { return }
            anim.stop()
            anim.overlay("nuzzle")                                                // 볼을 쿠션에 비빔
            until = s.now + 2
            phase = 4
        case 4:
            if s.now < until { return }
            anim.overlay(nil)
            if nipDeep < 0.3 {
                pet.fun = min(1, pet.fun + 0.08)
                begin(.idle, for: Double.random(in: 4...9, using: &Rng.g)); if rnd() < 0.6 { anim.setPosture(rnd() < 0.5 ? "sit" : "loaf") }
                return
            }
            // 누울 자리: 코끝(0.178 × 크기)이 쿠션 가장자리 바로 앞 — 고개·앞발이 쿠션 곁에 오고 몸이 쿠션 위에 겹치지 않게
            let lf = n.entity.convert(direction: SIMD3<Float>(fwd.x, 0, fwd.z), from: nil)
            let ext = abs(lf.x) * 0.08 + abs(lf.z) * 0.055
            let f2 = simd_length(SIMD2<Float>(fwd.x, fwd.z)) > 1e-3 ? simd_normalize(SIMD2<Float>(fwd.x, fwd.z)) : SIMD2<Float>(0, 1)
            nipLie = c - f2 * (0.178 * g + ext + 0.01)
            phase = 5; actT = 0
        case 5:
            if let b = nipLie, simd_distance(xz, b) > 0.012, actT < 2.5, shuffle(dt, to: b) == 0 { return }
            stopMoving()
            dbg("캣닢: 곁에서 뒹굶")
            anim.setPosture("belly")
            anim.hold("belly_wriggle")
            purrUntil = s.now + 14
            until = s.now + Double.random(in: 4...6, using: &Rng.g)
            phase = 6; actT = 0
        case 6, 7:
            if Float.random(in: 0...1, using: &Rng.g) < dt * 1.5 { fx("rustle", gain: -24) }
            // 실제 앞발이 쿠션에 닿아 휘두를 때만 쿠션이 조금 밀림 (0.13.93 닿음 규칙)
            if s.now > nipTapAt, let h = touching(n.pos, r: 0.07, mouth: false, paws: true) {
                var v = SIMD3<Float>(h.v.x, 0, h.v.z)
                if simd_length(v) > 0.15 {
                    v = simd_normalize(v)
                    n.setMode(.dynamic)
                    n.setVelocity(v * 0.12 + SIMD3<Float>(0, 0.03, 0))
                    nipTapAt = s.now + 0.4
                }
            }
            if s.now < until { return }
            anim.stop()
            if phase == 6 && nipDeep >= 0.45 {
                // 옆으로 누워 뒷발로 참
                anim.setPosture("side")
                anim.hold("bunny_kick")
                until = s.now + Double.random(in: 3...5, using: &Rng.g)
                phase = 7
                return
            }
            anim.setPosture(standName)
            pet.fun = min(1, pet.fun + 0.25)
            if Float.random(in: 0...1, using: &Rng.g) < (Dog.freeUse ? max(0, nipDeep - 0.35) * 1.5 * (0.4 + 0.6 * pet.energy) : 0.65), let q = s.room.nav.randomSpot(near: xz, rMin: 1.0, rMax: 2.6) {
                // 신나서 우다다
                spot = q; begin(.zoom); until = s.now + Double.random(in: 6...10, using: &Rng.g)
            } else {
                // 멍하니 식빵 자세로 쉼 (가라앉는 고양이도 많음)
                begin(.idle, for: Double.random(in: 5...10, using: &Rng.g))
                anim.setPosture("loaf")
            }
        case 10:
            // 어린 고양이: 툭 친 순간 쿠션이 밀려나고, 한 번 더 덮침
            if actT > 0.3 && actT - dt <= 0.3 {
                var v = c - xz
                v = simd_length(v) > 0.01 ? simd_normalize(v) : SIMD2<Float>(fwd.x, fwd.z)
                n.setMode(.dynamic)
                n.setVelocity(SIMD3<Float>(v.x * 0.35, 0.05, v.y * 0.35))
                fx("thump", gain: -30)
            }
            if actT < 1.2 { return }
            pet.fun = min(1, pet.fun + 0.08)
            if Bool.random(using: &Rng.g) { phase = 0; actT = 0 } else { begin(.idle, for: 1.5) }
        default: begin(.idle, for: 1)
        }
    }

    /// 바스락 터널: 한쪽 입구 앞에서 안을 들여다보고 → 뛰어 들어가 반대쪽으로 빠져나가거나(바스락바스락), 가운데 멈춰 웅크리고 숨었다가
    /// (3~8초, 꼬리 끝만 씰룩) 튀어나와 덮침. 어린 고양이일수록 숨기를 더 자주
    private func tunnelStep(_ dt: Float, _ t: Prop) {
        var az3 = t.entity.convert(direction: SIMD3<Float>(0, 0, 1), to: nil); az3.y = 0
        let az = simd_normalize(SIMD2<Float>(az3.x, az3.z) + SIMD2<Float>(1e-5, 0))
        let c = SIMD2<Float>(t.pos.x, t.pos.z)
        let sg: Float = simd_dot(xz - c, az) >= 0 ? 1 : -1            // 가까운 입구 쪽
        // 0.13.90: 입구 앞·반대쪽 입구 밖은 정의서 공통 단계 '드나들기'(Fit.passage — 검사가 이 길로 몸이 터널 벽·천장에 안 닿는지 봄)
        guard let pl = t.placed else { begin(.idle, for: 1); return }
        let way = { (side: Float) -> [SIMD2<Float>] in
            guard let dw = pl.spec.doors.first(where: { $0.c.y * side > 0 }) ?? pl.spec.doors.first else { return [c, c, c, c] }
            let w = Fit.passage(self.petBody, pl, dw)
            return w.count >= 4 ? w : [w[0], w[0], c, c]
        }
        switch phase {
        case 0:
            if tunnelFrom == nil { tunnelFrom = sg }                   // 처음 가까웠던 입구 (걷는 동안 바뀌지 않게)
            let side0: Float = Dog.freeUse ? (tunnelFrom ?? sg) * (tunnelOther ? -1 : 1) : sg
            let r = travel(dt, to: way(side0)[0], reach: 0.06, fast: 0)
            // 0.14.89: 가까운 입구가 막혔으면 반대쪽 입구로 한 번 더 (전엔 그대로 그만둠)
            if r == -1, Dog.freeUse, !tunnelOther { tunnelOther = true; actT = 0; return }
            if r == -1 { tunnelOther = false; begin(.idle, for: 1); return }
            if r == 1 { tunnelSide = side0; tunnelOther = false; tunnelFrom = nil; phase = 1 }
        case 1:
            let inside = c - az * tunnelSide * 0.0
            if !face(SIMD3<Float>(inside.x, pos.y, inside.y), dt, rate: 4) { return }
            anim.overlay("ear_perk")
            anim.setPosture(standName)
            tunnelHide = Float.random(in: 0...1, using: &Rng.g) < (stage.rawValue <= Stage.adolescent.rawValue ? 0.5 : 0.3)
            tunnelLv = 2
            if Dog.freeUse {
                // 0.14.89: 뛰어 지나가기 · 걸어 지나가기 · 숨기 · 들여다보기만
                let w = ItemUse.pick(ItemUse.tunnel(useWhy("tunnel"), fresh: fresh("tunnelIn", 600)), rnd()) ?? .dash
                used("터널", w.rawValue)
                tunnelHide = w == .hide; tunnelLv = w == .walk ? 0 : 2
                if w == .peek { anim.play("sniff_ground", then: standName); fx("rustle", gain: -28); phase = 5; actT = 0; return }
                lastDid["tunnelIn"] = s.now
            }
            phase = 2; actT = 0
        case 2:
            // 안으로: 숨을 거면 가운데까지 살금, 아니면 반대쪽 입구 밖까지 뜀
            let goal = tunnelHide ? c : way(tunnelSide)[3]
            let d = simd_distance(xz, goal)
            if d > 0.04 && actT < (tunnelLv == 0 ? 14 : 5) {
                if !face(SIMD3<Float>(goal.x, pos.y, goal.y), dt, rate: 5) { return }
                if !anim.moving { anim.setGait(gaitName(tunnelHide ? 0 : tunnelLv)) }
                let st = min(d, abs(anim.speed) * dt)
                pos.x += (goal.x - xz.x) / d * st; pos.z += (goal.y - xz.y) / d * st
                if simd_distance(xz, c) < 0.5 && s.now > fxGap["tunnel", default: 0] { fxGap["tunnel"] = s.now + 0.35; fx("rustle", gain: -22) }
                return
            }
            if anim.moving { anim.setGait(nil) }
            if tunnelHide {
                anim.setPosture("loaf")
                until = s.now + Double.random(in: 3...8, using: &Rng.g)
                phase = 3
            } else {
                pet.fun = min(1, pet.fun + 0.05); pet.energy = max(0, pet.energy - 0.01)
                if Dog.freeUse ? rnd() < 0.7 * pet.energy * (tunnelLv == 0 ? 0.4 : 1) : Bool.random(using: &Rng.g), pet.energy > 0.4 { phase = 0; actT = 0 }                   // 한 번 더
                else { begin(.idle, for: 1.5) }
            }
        case 5:
            if actT < 1 || (anim.busy && actT < 4) { return }
            begin(.idle, for: 1)
        case 6:
            // 0.14.8 나가기 (tunnelRescue): 머리가 향한 쪽 입구 밖(몸이 다 나오는 자리)까지 곧게. 2초 동안 3cm 도 못 나가면(그쪽 끝이 실제 벽 등에 막힘)
            // 반대쪽으로, 그래도 못 나가면 가까운 입구 밖으로 옮겨 놓음 (터널 안에 갇혀 있지 않게)
            let goal = c + az * tunnelSide * (Specs.tunnelHalfLen + petBody.rear + 0.08)
            let d = simd_distance(xz, goal)
            if d < 0.04 { if anim.moving { anim.setGait(nil) }; begin(.idle, for: 1); return }
            if d < tunnelBest - 0.03 { tunnelBest = d; tunnelBestAt = s.now }
            if s.now - tunnelBestAt > 2 {
                if !tunnelFlip { tunnelFlip = true; tunnelSide = -tunnelSide; tunnelBest = 9; tunnelBestAt = s.now; return }
                let o1 = c + az * (Specs.tunnelHalfLen + petBody.rear + 0.08), o2 = c - az * (Specs.tunnelHalfLen + petBody.rear + 0.08)
                let cand = [o1, o2].filter { roomStandOK($0) }.min { simd_distance($0, xz) < simd_distance($1, xz) } ?? (simd_distance(o1, xz) < simd_distance(o2, xz) ? o1 : o2)
                pos.x = cand.x; pos.z = cand.y
                if anim.moving { anim.setGait(nil) }
                dbg("터널: 못 나와 입구 밖으로 옮김")
                begin(.idle, for: 1); return
            }
            if anim.posture != standName { anim.setPosture(standName); return }
            if anim.inTransition { return }
            let want = atan2(goal.x - pos.x, goal.y - pos.z)
            let dy = Q.adiff(want, yaw)
            yaw += max(-2.5 * dt, min(2.5 * dt, dy))
            if abs(dy) > 0.7 {
                let young = baby || stage.rawValue < Stage.social.rawValue
                let gp = young ? gaitName(0) : (dy > 0 ? "pivot_l" : "pivot_r")
                if anim.gait != gp { anim.setGait(gp) }
                return
            }
            // 0.14.83: 나가는 길 앞에 다른 팸이 있으면 서서 기다림 (8초까지 — 그래도 안 비키면 전처럼 나감). 전엔 나가는 걸음이 다른 팸을 안 봐
            // 입구 앞에 선 팸 몸 속으로 걸어 들어갔음 (439 기록: 은비·쿤스 11cm)
            let ahead: SIMD2<Float> = xz + (goal - xz) * (min(d, 0.02) / d)
            if Dog.packSpotOn, tunnelWait < 8, s.now < tunnelHold || intoPack(ahead) {
                if s.now >= tunnelHold { tunnelHold = s.now + 0.5 }
                tunnelWait += Double(dt); tunnelBestAt = s.now
                if anim.moving { anim.setGait(nil) }
                return
            }
            if anim.gait != gaitName(0) { anim.setGait(gaitName(0)) }
            let st = min(d, abs(anim.speed) * dt)
            pos.x += (goal.x - xz.x) / d * st; pos.z += (goal.y - xz.y) / d * st
            if s.now > fxGap["tunnel", default: 0] { fxGap["tunnel"] = s.now + 0.35; fx("rustle", gain: -24) }
        case 3:
            if Float.random(in: 0...1, using: &Rng.g) < dt * 0.5 { fx("rustle", gain: -28) }
            if s.now < until { return }
            // 튀어나와 덮침: 들어온 반대쪽(바라보던 쪽) 입구 밖으로 — 0.13.88: 전엔 아무 쪽이나 골라, 터널 가운데서 몸을 돌리느라
            // 몸이 터널 벽을 뚫고 가로로 걸쳤고 그대로 갇혔음 (터널 안에선 돌지 않음)
            anim.setPosture(standName)
            let out = c - az * tunnelSide * (0.5 + 0.18 * g + 0.15)
            if !face(SIMD3<Float>(out.x, pos.y, out.y), dt, rate: 6) { return }
            anim.play("pounce", then: standName)
            pounceDist = simd_distance(xz, out)
            pounceDir = out - xz
            fx("rustle", gain: -18)
            pet.fun = min(1, pet.fun + 0.08)
            phase = 4; actT = 0
        default:
            if actT < 1.2 { return }
            begin(.idle, for: 1.5)
        }
    }

    /// 캣타워 방울 (0.13.91 · 0.13.93): 방울이 앞발 닿는 거리에 오게 다가가 올려다보며 노리다가 앞발로 침 — 머리보다 높으면 일어서서 침(swat_up),
    /// 아니면 앞발 휘두르기(bat). 방울은 실제 앞발이 닿는 순간에만 그 앞발이 움직이던 쪽으로 흔들림(헛치면 가만있고, 헛친 만큼 고쳐 섬).
    /// 0.13.92 는 20cm 넘게 떨어져 앞발을 살짝 들기만 해도 방울이 저절로 흔들렸고, 근처에 가면 이것만 했음 → 두세 번 치면 그만, 몇 분은 다시 안 함
    private func pomStep(_ dt: Float, _ t: Prop) {
        guard let pw = t.pomWorld else { begin(.idle, for: 1); return }
        let p2 = SIMD2<Float>(pw.x, pw.z)
        let fy = s.room.floorY ?? pos.y
        let h = pw.y - fy
        // 0.13.98: 앞발이 실제로 지나가는 길(뼈로 잰 고양이 bat·swat_up 앞발 끝 — 몸 크기 1 기준)로 설 거리를 정함. 전엔 어림값(몸 가운데에서
        // 20cm 남짓)이라, 23cm 높이 방울을 바닥 높이로 휘두르는 bat(앞발이 6.5cm 까지만 오름)로 치거나 swat_up(일어서면 앞발이 몸 위로 감)을
        // 20cm 떨어져 휘둘러, 떨어진 채 헛치기를 되풀이했음
        let hb = h / max(0.3, g)
        let up = hb > 0.07
        let tooHigh = hb > 0.42 || (up && (stage.rawValue < Stage.juvenile.rawValue || stage == .senior))
        // swat_up 앞발 길 (높이 → 몸 가운데에서 앞으로): (0, .079) (.162, .162) (.283, .14) (.407, .008)
        let reachPaw: Float = (up ? Q.interp(hb, [0.07, 0.162, 0.283, 0.407], [0.125, 0.162, 0.14, 0.008]) : 0.18) * g
        switch phase {
        case 0:
            if tooHigh { pomCool = s.now + 600; begin(.idle, for: 1); return }      // 앞발이 닿지 않는 높이 — 올려다보기만
            if pomStand == nil || actT < 0.05 {
                // 방울 둘레 여덟 쪽 중 몸이 기둥·발판에 묻히지 않는 가까운 자리
                var best: (q: SIMD2<Float>, d: Float)?
                let nav = s.room.nav
                let exSaved = nav.extra
                nav.extra = []
                for k in 0..<8 {
                    let a = Float(k) * .pi / 4
                    let dd = SIMD2<Float>(sin(a), cos(a))
                    let q = p2 + dd * reachPaw
                    if nav.ready && !nav.open && !nav.walkable(q.x, q.y) { continue }
                    if intoUser(q) { continue }
                    if Fit.overlap(petBody, Fit.Pose(at: q, yaw: atan2(-dd.x, -dd.y), footY: pos.y), solidItems(near: q)).pen > 0.003 { continue }
                    let sc = simd_distance(q, xz)
                    if best == nil || sc < best!.d { best = (q, sc) }
                }
                nav.extra = exSaved
                guard let b = best else { pomCool = s.now + 300; begin(.idle, for: 1); return }
                pomStand = b.q
            }
            let r = travel(dt, to: pomStand!, reach: 0.03, fast: 0)
            if r == -1 { pomStand = nil; pomCool = s.now + 300; begin(.idle, for: 1); return }
            if r == 1 {
                // 남은 몇 cm 는 걸어서 맞춤 (설 거리가 앞발 길 그대로여야 닿음)
                if simd_distance(xz, pomStand!) > 0.012, shuffle(dt, to: pomStand!) == 0 { return }
                pomStand = nil; pomMiss = 0; phase = 1; actT = 0
            }
        case 1:
            // 올려다보며 노림 (흔들리는 동안은 눈으로 좇음)
            if !face(SIMD3<Float>(pw.x, pos.y, pw.z), dt, rate: 4) && actT < 3 { return }
            if pomNext < s.now - 30 || actT < Float(dt) * 1.5 { pomNext = s.now + Double.random(in: 0.5...1.4, using: &Rng.g); anim.setPosture(standName); anim.overlay("ear_perk") }
            if pomN == 0 { pomN = Int.random(in: 2...4, using: &Rng.g) }
            if (s.now < pomNext || t.pomSwinging) && actT < 6 { return }
            // 0.14.31: 방울이 높아 일어서야 닿는데 아직 일어서지 못하는 나이·몸 꼴이면 올려다보기만 하고 그만둠 (FamCore Behave)
            if up && !may(.hindStand) { anim.overlay("look_up"); begin(.idle, for: Double.random(in: 2...4, using: &Rng.g)); return }
            pomSwingHit = false; pomNear = 9; pomNearV = .zero
            anim.play(up ? "swat_up" : "bat", then: standName)
            phase = 2; actT = 0
        case 2:
            // 휘두르는 동안 실제 앞발이 방울에 닿는지 (닿은 순간 한 번)
            if !pomSwingHit {
                for e in pawWorlds {
                    let v = pw - e, dl = simd_length(v)
                    if dl < pomNear { pomNear = dl; pomNearV = v }
                }
                if let c = touching(pw, r: 0.022 + 0.02, mouth: false, paws: true) {
                    pomSwingHit = true
                    var d = SIMD2<Float>(c.v.x, c.v.z)
                    if simd_length(d) < 0.05 { d = p2 - xz }
                    t.batPom(simd_normalize(d + SIMD2<Float>(1e-4, 0)), max(0.25, min(0.8, simd_length(SIMD2<Float>(c.v.x, c.v.z)) * 0.5 + 0.2)))
                    fx("rustle", gain: -28)
                }
            }
            if actT < 1.0 || anim.busy && actT < 1.6 { return }
            if pomSwingHit {
                pomHits += 1
                if pomHits >= pomN {
                    pet.fun = min(1, pet.fun + 0.06); pet.energy = max(0, pet.energy - 0.01)
                    pomCool = s.now + Double.random(in: 240...600, using: &Rng.g)
                    pomHits = 0; pomN = 0
                    begin(.idle, for: Double.random(in: 1...2, using: &Rng.g)); return
                }
                phase = 1; actT = 0
            } else {
                pomMiss += 1
                if pomMiss > 3 { pomCool = s.now + 300; pomHits = 0; pomN = 0; begin(.idle, for: 1); return }
                // 헛친 만큼 고쳐 섬 (앞발이 가장 가까이 갔던 자리 → 방울)
                let v = SIMD2<Float>(pomNearV.x, pomNearV.z), l = simd_length(v)
                pomFix = l > 0.01 ? xz + v / l * max(0, l - 0.02) : xz
                phase = 3; actT = 0
            }
        default:
            let r = shuffle(dt, to: pomFix)
            if r == 0 && actT < 2 { return }
            stopMoving()
            phase = 1; actT = 0
        }
    }

    /// 캣휠 (0.13.93): 옆에서 뛰어 올라(정의서 공통 단계 '오르기' — 바퀴 테를 뚫지 않는 뛸 자리·높이) 안쪽 바닥에 서서 달리는 쪽(바퀴 축에 직각)으로
    /// 몸을 돌리고 걷거나 달림 — 몸은 제자리, 바퀴가 걸음 빠르기(다리 동작의 빠르기 그대로) ÷ 안쪽 반지름으로 돎(발밑 바닥이 뒤로 감).
    /// 이따금 빠르기를 바꾸거나 멈춰 둘러봄. 다 타면 옆으로 내려섬(정의서 '내리기'), 바퀴는 천천히 멈춤
    /// 0.13.96: 바퀴 안쪽 바닥에 서 있는데 직접 굴리지 않을 때(다른 일로 바뀜·손으로 올려놓음·멈춰 둘러봄 등) — 디딘 발이 바퀴를 붙잡아
    /// 바퀴가 곧(0.3초 남짓) 섬. 전엔 아무도 안 탄 바퀴처럼 천천히 혼자 돌아, 발은 섰는데 바퀴만 계속 돌았음
    private func wheelUnderfoot(_ dt: Float) {
        guard act != .held, act != .fall else { return }
        for w in s.props where w.base == "catwheel" && !w.wheelDriven && abs(w.wheelW) > 0 {
            guard abs(pos.y - (w.pos.y + Specs.wheelTrackY)) < 0.04, w.top(at: pos).map({ abs($0 - Specs.wheelTrackY) < 0.01 }) == true else { continue }
            // 0.14.8: 빠르게 돌던 바퀴는 발로 붙잡아도 한 번에 서지 않음 — 줄어드는 빠르기를 바닥 기준 2.5m/s² 까지로 (느릴 땐 전처럼 0.3초 남짓에 섬).
            // 전엔 달리던 중 다른 일로 바뀌면 바퀴가 0.3초 만에 서 급정거처럼 보였음
            let cut = min(abs(w.wheelW) * 9, 2.5 / Specs.wheelR) * min(dt, 0.05)
            w.wheelW = w.wheelW >= 0 ? max(0, w.wheelW - cut) : min(0, w.wheelW + cut)
            if abs(w.wheelW) < 0.03 { w.wheelW = 0 }
        }
    }

    /// 캣휠 걸음 단계의 다리 빠르기 (m/s, 몸 크기·다리 길이까지) — 걸음 박자가 바퀴 바닥과 맞는 빠르기
    private func lvSpeed(_ lv: Int) -> Float {
        lv < 0 ? 0 : abs(anim.gaitSpeed(gaitName(lv))) * anim.growth.legY
    }

    private func wheelStep(_ dt: Float, _ w: Prop) {
        guard let pl = w.placed, let dk = pl.spec.decks.first else { begin(.idle, for: 1); return }
        let fy = s.room.floorY ?? pos.y
        let deck = SIMD3<Float>(pl.o.x, pl.y + dk.y, pl.o.y)
        let nav = s.room.nav
        let walkOK = { (q: SIMD2<Float>) -> Bool in (!nav.ready || nav.open || nav.walkable(q.x, q.y)) && !self.intoUser(q) }
        let leave = { (cool: Double) in w.wheelDriven = false; self.wheelCool = self.s.now + cool; self.begin(.idle, for: 1) }
        switch phase {
        case 0:
            let exSaved = nav.extra
            nav.extra = []
            let plan = Fit.planUp(petBody, items: propItems(), land: deck, from: xz, floorY: fy, ok: walkOK)
            nav.extra = exSaved
            guard let up = plan else { leave(600); return }
            wheelPlaced = false
            wheelTO = SIMD3<Float>(up.takeoff.x, fy, up.takeoff.y); plannedRim = up.rim
            phase = 1; actT = 0
        case 1:
            let r = travel(dt, to: SIMD2<Float>(wheelTO.x, wheelTO.z), reach: 0.03, fast: 0)
            if r == -1 { leave(300); return }
            if r == 1 { phase = 2; actT = 0 }
        case 2:
            if !turnTo(deck, dt, tol: 0.25, giveUp: actT > 5) { return }
            fromP = pos; toP = deck
            plannedRim = Fit.hopRim(petBody, from: pos, to: deck, items: propItems()) ?? plannedRim
            playHop(toP.y - pos.y)
            phase = 3; actT = 0
        case 3:
            let u = min(1, max(0, (actT - hopLift) / hopAir))
            pos = Fit.hopUp(fromP, toP, u, rim: plannedRim)
            if u >= 1 && !landThumped { landThumped = true; fx("thump", gain: -30); w.wheelW += Float.random(in: -0.15...0.15, using: &Rng.g) }
            if actT > hopEnd { landThumped = false; pos = deck; phase = 4; actT = 0 }
        case 4:
            // 달릴 쪽 (바퀴 축에 직각인 두 쪽 중 지금 보는 쪽에 가까운 쪽)으로 돎 — 바닥 가운데로 천천히 (손으로 비껴 놓았어도)
            pos += (deck - pos) * min(1, 4 * dt)
            let az = pl.az
            let d = simd_dot(SIMD2<Float>(fwd.x, fwd.z), az) >= 0 ? az : -az
            wheelSign = d == az ? 1 : -1
            // 0.14.11: face 대신 turnTo — 제자리 돌기 걸음으로 달릴 쪽(±12°)까지 돌고, 4초가 지나도 못 돌면 그쪽을 보게 맞춤.
            // 전엔 face 가 3초 안에 못 돌면(끼임 판정이면 돌지 않고 '맞음', 앉은 채면 60° 안이면 '맞음') 옆을 본 채 달리기를 시작해,
            // 바퀴에 직각으로 서서 제자리 걸음만 하고 바퀴는 안 돌았음 (0.14.9 타샤)
            if !turnTo(SIMD3<Float>(deck.x + d.x, pos.y, deck.z + d.y), dt, tol: 0.12, giveUp: actT > 4) { return }
            let young = stage.rawValue <= Stage.adolescent.rawValue
            // 0.14.0 한 번 타기를 그때그때 뽑음 (기운·나이·스스로 올랐는지):
            // · 사람이 올려놓았으면 — 기운이 없을수록 그냥 내려오기도 하고(10~45%), 타도 짧게(5~25초)
            // · 스스로 올랐으면 — 바로 내려오지 않고 10~60초 (어리고 기운 많을수록 길게)
            // · 이번에 내달릴지(달리기까지) — 어리면 55%, 다 크면 30% × 기운. 아니면 걷기·종종걸음까지
            let e = Double(pet.energy)
            if wheelPlaced && Double.random(in: 0...1, using: &Rng.g) < 0.1 + 0.35 * (1 - e) {
                dbg("바퀴: 올려놓았지만 그냥 내려옴")
                w.wheelDriven = false; phase = 6; actT = 0; return
            }
            let base = wheelPlaced ? Double.random(in: 5...25, using: &Rng.g) : (young ? Double.random(in: 15...60, using: &Rng.g) : Double.random(in: 10...40, using: &Rng.g))
            wheelEnd = s.now + base * (0.6 + 0.8 * e)
            wheelRun = Float.random(in: 0...1, using: &Rng.g) < (young ? 0.55 : 0.3) * Float(0.4 + e)
            dbg("바퀴: \(Int(wheelEnd - s.now))초\(wheelRun ? " · 내달림" : "")")
            wheelLv = 0; wheelLvAt = s.now + Double.random(in: 3...7, using: &Rng.g)
            wheelV = 0; wheelGait = -1; wheelAcc = 0; wheelWinding = false   // 서서 디딘 발이 바퀴를 붙잡고 시작 (wheelUnderfoot)
            wheelGoal = lvSpeed(0) * Float.random(in: 0.5...0.9, using: &Rng.g)
            w.wheelDriven = true
            phase = 5; actT = 0
        case 5:
            // 0.13.96: 빠르기는 단계가 아니라 이어진 값 — 목표 빠르기(wheelGoal)가 몇 초마다 조금씩 바뀌고(걷기 절반 ~ 어리면 빠른 달리기),
            // 다리 빠르기(wheelV)는 가속도까지 천천히 바뀌며 따라감. 바퀴는 언제나 다리 빠르기 그대로 돌고(발이 바닥에 붙어 있음), 걸음 박자도
            // 바퀴 바닥 빠르기에 묶임(beltLock) — 그래서 바퀴가 발보다 먼저 돌거나, 발이 섰는데 바퀴만 도는 일이 없음.
            // 걸음 모양(걷기·종종걸음·달리기)은 지금 빠르기에 가장 맞는 것으로, 그 사이 빠르기는 박자로 이어짐
            pos += (deck - pos) * min(1, 4 * dt)
            // 0.14.11: 달리는 동안에도 몸을 바퀴 도는 쪽에 맞춰 둠 (초당 1 라디안까지 — 걸음 중이라 발 미끄러짐으로 안 보임)
            do {
                let rd = pl.az * wheelSign
                let dyw = Q.adiff(atan2(rd.x, rd.y), yaw)
                if abs(dyw) > 0.05 { yaw += max(-1.0 * dt, min(1.0 * dt, dyw)) }
            }
            // 0.13.97: 다리가 실제로 걷고 있는지는 동작에서 직접 봄 — 다른 짧은 동작(소리에 놀람·두리번·털기 등 anim.play)이 걸음을 끊으면
            // 0.13.96 은 '걷는 중'이라 기억한 채 다리 빠르기로 바퀴를 계속 돌려, 발은 서 있는데 바퀴만 몇십 초 돌았음.
            // 이제 걸음이 끊기면 발이 바닥을 디딘 것 — 다리 빠르기 0(바퀴도 바로 섬), 끊긴 동작이 끝나면 걷기부터 다시
            // 0.13.98: 0.13.97 은 걸음이 끊긴 그 화면에 다리 빠르기를 0 으로 놓고 걷기부터 다시 올려, 무언가가 걸음을 자주 끊으면
            // 걷다 서다를 되풀이(뚝뚝 끊김)하고 달리기까지 오르지 못했음. 이제: 짧은 동작이 끼면 그동안만 발을 디뎌 바퀴를 빠르게 늦추고
            // (초당 2.5m/s), 걸음이 다른 것으로 바뀌었거나 꺼졌으면 그 화면에 바로 다시 걸음(박자 그대로 이어 감 — gaitStash)
            let interrupted = anim.busy
            if interrupted {
                wheelV = max(0, wheelV - 2.5 * dt); wheelAcc = 0
                if s.now > wheelDbgAt { wheelDbgAt = s.now + 2; dbg("바퀴: \(anim.current) 끼어듦") }
            } else if wheelGait >= 0 && anim.gait != gaitName(wheelGait) {
                if s.now > wheelDbgAt { wheelDbgAt = s.now + 2; dbg("바퀴: 걸음 끊김(\(anim.gait ?? "없음")) → 다시") }
                anim.setGait(gaitName(wheelGait))
            }
            let young = stage.rawValue <= Stage.adolescent.rawValue
            let walkV = lvSpeed(0), topLv = wheelRun ? 2 : 1
            let maxV = wheelRun ? lvSpeed(2) * (young ? 0.95 : 0.85) : lvSpeed(1) * 1.15
            var ending = false
            if s.now > wheelEnd || pet.energy < 0.2 {
                // 그만할 때: 빠르면 먼저 걷기 빠르기로 늦춰 2~3초 걸은 뒤 멈춤 (기운이 바닥이면 바로 늦춰 멈춤)
                if !wheelWinding && wheelV > walkV * 1.1 && pet.energy >= 0.2 {
                    wheelWinding = true; wheelGoal = walkV * 0.8
                    wheelEnd = s.now + Double(max(0, wheelV - walkV) / 0.3) + Double.random(in: 2...3, using: &Rng.g)
                } else { ending = true; wheelGoal = 0 }
            }
            if !ending && !wheelWinding && s.now > wheelLvAt {
                let r = Float.random(in: 0...1, using: &Rng.g)
                if wheelGoal <= 0 { wheelGoal = walkV * Float.random(in: 0.5...1.0, using: &Rng.g) }                 // 쉬었다 다시 걸음
                else if wheelV < walkV * 1.1 && r < 0.2 { wheelGoal = 0 }                              // 천천히 걷다가 멈춰 둘러봄
                else {
                    // 0.14.0: 다음 빠르기를 걸음 단계로 뽑음 (걷기·종종걸음·내달리기) — 기운이 많을수록 빠른 쪽. 전엔 지금 빠르기에 몇 배를 곱해
                    // 다 큰 고양이는 종종걸음이 끝이고 달리기는 거의 나오지 않았음
                    let e = pet.energy
                    var wts: [Float] = [1.2 - 0.6 * e, 0.6 + 0.6 * e]
                    if wheelRun { wts.append(0.15 + 1.1 * e * (young ? 1.3 : 1)) }
                    var x = Float.random(in: 0..<wts.reduce(0, +), using: &Rng.g), lv = 0
                    for (i, wv) in wts.enumerated() { if x < wv { lv = i; break }; x -= wv; lv = i }
                    wheelGoal = max(walkV * 0.5, min(maxV, lvSpeed(lv) * Float.random(in: 0.8...1.05, using: &Rng.g)))
                }
                wheelLvAt = s.now + Double(wheelGoal <= 0 ? Float.random(in: 1.5...3.5, using: &Rng.g) : Float.random(in: 2.5...7, using: &Rng.g))
            }
            // 가속도: 목표와의 차이만큼 (오를 땐 0.35, 내릴 땐 0.45 m/s² 까지), 가속도 자체도 천천히 바뀜 — 출발·멈춤이 부드럽게 휘어짐
            let wantA = max(-0.5, min(young ? 0.55 : 0.4, (wheelGoal - wheelV) * 1.2))
            wheelAcc += (wantA - wheelAcc) * min(1, 3 * dt)
            wheelV = max(0, min(maxV, wheelV + wheelAcc * dt))
            if wheelGoal <= 0 && wheelV < 0.02 { wheelV = 0; wheelAcc = 0 }
            // 걸음 모양: 지금 빠르기에 가장 가까운 걸음 (바꾸면 15% 넘게 나을 때만 — 경계에서 왔다 갔다 하지 않게)
            var gl = wheelGait
            if wheelV <= 0 && wheelGoal <= 0 { gl = -1 }
            else {
                func miss(_ l: Int) -> Float { abs(log(max(0.01, wheelV) / max(0.05, lvSpeed(l)))) }
                if gl < 0 { gl = 0 }
                var best = gl
                for l in 0...topLv where miss(l) < miss(best) - 0.14 { best = l }
                gl = best
            }
            if interrupted { gl = wheelGait }               // 짧은 동작 중엔 걸음을 새로 걸지 않음 (끝나면 다시)
            if gl != wheelGait {
                wheelGait = gl
                if gl < 0 { anim.setGait(nil); if !ending { anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "look_r") } }
                else { anim.setGait(gaitName(gl)) }
            }
            w.wheelDriven = true
            // 발밑 바닥이 몸 반대쪽으로 감: 바퀴 각속도 = 실제로 굴리는 다리 빠르기 / 안쪽 반지름 (+x 축으로 + 돌면 바닥이 −z 로).
            // 다리가 걷지 않으면(걸음 없음·짧은 동작 중) 발이 디디고 있으니 0 — 바퀴는 다리보다 앞서지도, 혼자 돌지도 않음
            let foot: Float = anim.moving && !interrupted ? wheelV : 0
            // 0.14.8: 짧은 동작이 끼면 바퀴를 그 화면에 세우지 않고 다리 빠르기(위에서 초당 2.5m/s 씩 줄어듦)를 따라 늦춤 — 발로 미끄러지며 붙잡는 모양.
            // 전엔 0 으로 놓아 빨리 달리던 바퀴가 한 화면에 서 급정거로 보였음 (영상: 타샤가 내달리다 뚝 멈춤)
            w.wheelW = wheelSign * (interrupted ? wheelV : foot) / Specs.wheelR
            beltSpeed = foot
            if wheelV > 0.05 {
                pet.energy = max(0, pet.energy - 0.0009 * dt * (1 + wheelV))
                pet.fun = min(1, pet.fun + 0.004 * dt)
                if wheelGait == 2 && Float.random(in: 0...1, using: &Rng.g) < dt * 0.5 { fx("rustle", gain: -34) }
            }
            if ending && wheelV <= 0 {
                // 다 멈춘 뒤에 내려섬 (돌고 있는 바퀴에서 뛰어내리지 않음)
                anim.setGait(nil); wheelGait = -1; w.wheelDriven = false; w.wheelW = 0; phase = 6; actT = 0
            }
        case 6:
            // 바퀴가 거의 멈추면 옆으로 내려섬 (정의서 '내리기')
            pos += (deck - pos) * min(1, 4 * dt)
            if abs(w.wheelW) > 0.4 && actT < 3 { return }
            let exSaved = nav.extra
            nav.extra = []
            let rect = Fit.Rect(c: pl.o, ax: pl.ax, az: pl.az, half: dk.half, y: deck.y)
            let side = pl.o + pl.ax * (Bool.random(using: &Rng.g) ? 0.8 : -0.8)
            let plan = Fit.planDown(petBody, items: propItems(), from: rect, floorY: fy, toward: side, ok: walkOK)
            nav.extra = exSaved
            guard let dn = plan else {
                // 0.14.11: 내릴 길을 8초 동안 못 찾아도 그 자리 바닥 높이로 몸만 내리지 않음 — 바퀴 안에 반쯤 걸친 채 앉아 있었음 (0.14.9).
                // 바퀴 양옆(축 쪽)·앞뒤 바닥 중 갈 수 있는 곳을 보고 돌아서 뛰어내림 (7단계부터 — 걷지 않고 그 자리에서)
                if actT > 8 {
                    let pad = 0.18 * g + 0.05
                    let dirs = [pl.ax, -pl.ax, pl.az, -pl.az]
                    let cands = dirs.map { pl.o + $0 * (Fit.edge(pl, $0) + pad) }
                    let land = cands.first(where: walkOK) ?? cands[0]
                    dbg("바퀴: 내릴 길 못 찾음 → 옆 바닥으로 뛰어내림")
                    fromP = pos; toP = SIMD3<Float>(land.x, fy, land.y); plannedVy = 0.8
                    wheelTO = pos
                    phase = 7; actT = 0
                }
                return
            }
            fromP = SIMD3<Float>(dn.takeoff.x, deck.y, dn.takeoff.z); toP = SIMD3<Float>(dn.land.x, fy, dn.land.y)
            plannedVy = dn.vy
            wheelTO = fromP
            phase = 7; actT = 0
        case 7:
            // 뛸 자리로 (바닥 위 몇 cm) → 내려다보고
            pos.y = deck.y
            let e2 = SIMD2<Float>(wheelTO.x, wheelTO.z), d = simd_distance(xz, e2)
            if d > 0.02 && actT < 2 {
                if !face(SIMD3<Float>(wheelTO.x, pos.y, wheelTO.z), dt, rate: 4) { return }
                if !anim.moving { anim.setGait(gaitName(0)) }
                let st = min(d, abs(anim.speed) * dt)
                pos.x += (e2.x - xz.x) / d * st; pos.z += (e2.y - xz.y) / d * st
                w.wheelW -= wheelSign * st / Specs.wheelR * 0.5
                return
            }
            if anim.moving { anim.setGait(nil) }
            if !turnTo(toP, dt, tol: 0.25, giveUp: actT > 6) { return }
            fromP = pos
            anim.play("jump_down", then: "stand")
            phase = 8; actT = 0
        default:
            let h = max(0.05, fromP.y - toP.y), vy0 = plannedVy
            let air = (vy0 + (vy0 * vy0 + 2 * 9.8 * h).squareRoot()) / 9.8
            let t = max(0, actT - 0.38)
            let u = min(1, t / air)
            pos.x = fromP.x + (toP.x - fromP.x) * u
            pos.z = fromP.z + (toP.z - fromP.z) * u
            pos.y = max(toP.y, fromP.y + vy0 * min(t, air) - 4.9 * min(t, air) * min(t, air))
            if t >= air && !landThumped { landThumped = true; fx("thump", gain: -26) }
            if t > air + 0.5 { landThumped = false; leave(Double.random(in: 300...900, using: &Rng.g)) }
        }
    }

    /// 장난감 바구니: 바구니 곁으로 가서 머리를 넣고 킁킁 고른 뒤 하나를 물고 나와(바구니에서 50cm) 내려놓고 갖고 놂
    static var boxShiftOn = false          // 443 겹침이 다시 돌리기에서 안 나와 확인 못 함 — 꺼 둠
    private func toyboxStep(_ dt: Float, _ bx: Prop) {
        // 0.13.96 다시 씀 — 실제로 되는 만큼만: 가슴을 바구니 벽에 대고 목을 넘겨(box_reach) 입이 실제로 장난감에 닿아야 묾(Fit.boxReach 자리 +
        // 실제 입 자리로 닫힌 고리). 몸은 바구니를 뚫지 않음. 머리가 벽을 못 넘는 몸(어린 팸)이거나 장난감이 벽에서 멀어 닿지 않으면, 바구니를
        // 킁킁·앞발로 건드려 본 뒤 사람을 보며 낑낑·야옹 — 꺼내 주면 그걸로 놀고, 반응이 없으면 포기하고 밖에 있는 장난감을 찾거나 다른 일.
        // 0.13.95 까지: 고르는 동안 바구니 전체를 봐 줘 몸이 벽을 뚫었고, 테두리 앞에서 고개만 숙여도(입이 닿지 않아도) 장난감이 입에 들어왔음
        guard let pl = bx.placed else { begin(.idle, for: 1); return }
        let c = SIMD2<Float>(bx.pos.x, bx.pos.z)
        let then = boxThen
        func mine() -> [Prop] { s.props.filter { inBox($0, bx) && Catalog.forKind($0.item, kind) && $0.heldBy == nil && !$0.inMouth } }
        func choose() {
            boxToy = nil
            let list = mine().filter { !boxMiss.contains($0.uid) && fitsMouth($0) }     // 0.14.38: 입에 들어가는 것만 물어 꺼냄 (고양이 공·아기에게 큰 것 X)
            var opts: [(Prop, (at: SIMD2<Float>, yaw: Float, err: Float, far: Bool), Float)] = []
            for t in list {
                guard let r = Fit.boxReach(petBody, box: pl, toy: t.bitePoint(from: pos), footY: pos.y), roomStandOK(r.at) else { continue }
                // 둘레 다른 물건에 몸이 묻히는 자리는 못 씀
                if solidScan(at: r.at, yaw: r.yaw).pen > 0.004 { continue }
                if !spotFree(r.at, yaw: r.yaw) { continue }          // 0.14.83 다른 팸이 앉아 있는 자리
                opts.append((t, r, max(0.05, toyInterest(t))))
            }
            if let w = boxWant, let o = opts.first(where: { $0.0 === w }) { boxToy = o.0; boxAt = o.1.at; boxYaw = o.1.yaw; boxFar = o.1.far; return }
            var r = Float.random(in: 0...max(0.001, opts.reduce(Float(0)) { $0 + $1.2 }), using: &Rng.g)
            for o in opts { r -= o.2; if r <= 0 { boxToy = o.0; boxAt = o.1.at; boxYaw = o.1.yaw; boxFar = o.1.far; return } }
            if let o = opts.first { boxToy = o.0; boxAt = o.1.at; boxYaw = o.1.yaw; boxFar = o.1.far }
        }
        switch phase {
        case 0:
            if actT < 0.05 { boxMiss = []; boxTries = 0; boxSwaps = 0; boxOutside = Set(s.props.filter { $0.kind == .toy && !inBox($0, bx) }.map { $0.uid }) }
            choose()
            if boxToy == nil {
                // 닿는 장난감이 없음 — 그래도 바구니 곁까지 가서 들여다보고 건드려 봄 (바로 조르지 않음)
                guard let st = approachSpot(bx, dist: { d in Fit.standOff(self.petBody, pl, d) }, clear: true) else { markNoWay(bx); begin(.idle, for: 1); return }
                boxAt = st; boxYaw = atan2(c.x - st.x, c.y - st.y)
                phase = 1
            } else { phase = 2 }
            actT = 0
        case 1, 2:
            // 1: 못 꺼낼 바구니 곁으로 · 2: 꺼낼 자리로
            // 0.14.83: 가는 사이 다른 팸이 그 자리에 앉았으면 다른 자리·장난감으로 다시 고르고, 두 번 그러면 다음에
            let left = simd_distance(xz, boxAt)
            if left > 0.1 && left < 0.7 && !spotFree(boxAt, yaw: boxYaw) {
                boxSwaps += 1; stopMoving(); apSpot = nil
                dbg("바구니: 설 자리에 다른 팸이 있음")
                if boxSwaps > 2 { markNoWay(bx); begin(.idle, for: 1.5) } else { phase = 0; actT = 0.1 }
                return
            }
            let r = travel(dt, to: boxAt, reach: phase == 2 ? 0.02 : 0.05, fast: 0)
            if r == -1 { if phase == 2, let t = boxToy { boxMiss.insert(t.uid); phase = 0; actT = 0.1 } else { markNoWay(bx); begin(.idle, for: 1) }; return }
            if r == 0 { return }
            if phase == 1 {
                if !face(SIMD3<Float>(c.x, pos.y, c.y), dt, rate: 4) { return }
                anim.play(Bool.random(using: &Rng.g) ? "paw_at" : "sniff_ground", then: standName)
                fx("sniff", gain: -22)
                phase = 9; actT = 0; return
            }
            // 남은 몇 cm 는 그대로 걸어서 맞춤
            if simd_distance(xz, boxAt) > 0.012, shuffle(dt, to: boxAt) == 0 { return }
            stopMoving()
            if !face(SIMD3<Float>(pos.x + sin(boxYaw), pos.y, pos.z + cos(boxYaw)), dt, rate: 4) { return }
            anim.hold(boxFar ? "box_far" : "box_reach")
            phase = 3; actT = 0
        case 3:
            // 목을 넘겨 입을 장난감에 댐 → 실제 입 자리가 닿았는지 (자세가 자리 잡은 뒤 0.7초)
            guard let t = boxToy, inBox(t, bx), t.heldBy == nil, !t.inMouth else { anim.stop(); phase = 0; actT = 0.1; return }
            if actT < 0.7 { return }
            let bp = t.bitePoint(from: pos)
            let err = bp - mouthWorld
            if simd_length(err) < 0.03 + 0.01 * g, s.claim(t, pid) {
                grab(t)
                fx("rustle", gain: -24)
                phase = 4; actT = 0; return
            }
            // 벽을 따라 어긋난 만큼만 옆으로 고쳐 섬 (깊이는 벽에 막혀 못 고침) — 두 번까지, 그래도 안 되면 그 장난감은 못 닿음
            anim.stop()
            let side = SIMD2<Float>(cos(boxYaw), -sin(boxYaw))
            let e = simd_dot(SIMD2<Float>(err.x, err.z), side)
            boxTries += 1
            if boxTries > 2 || abs(e) < 0.01 { boxMiss.insert(t.uid); boxTries = 0; phase = 0; actT = 0.1; return }
            // 0.14.86 (443 기록 도카: 옆으로 고쳐 서며 바구니 귀퉁이 속 7cm · 옆 쿤스와 11cm): 고쳐 설 자리도 처음 고를 때와 같은 검사 — 방·물건·다른 팸
            let to = xz + side * e
            if Dog.boxShiftOn, !roomStandOK(to) || solidScan(at: to, yaw: boxYaw).pen > 0.004 || !spotFree(to, yaw: boxYaw) {
                boxMiss.insert(t.uid); boxTries = 0; phase = 0; actT = 0.1; return
            }
            boxAt = to
            phase = 2; actT = 0
        case 4:
            // 문 채 고개를 듦 (벽 위로 들어 올린 뒤 돌아섬)
            if actT < 0.2 { return }
            if anim.current == "box_reach" || anim.current == "box_far" { anim.stop() }
            if actT < 0.7 { return }
            boxWant = nil; boxThen = nil
            if then == .fetch, let t = carry {
                target = t; begin(.fetch); phase = 5; until = s.now + 1.2
                return
            }
            // 0.14.89: 함께 놀고 싶으면 사람에게 물고 가고, 아니면 가까이서·조금 떨어져서 놂 (전엔 늘 바구니에서 70cm 앞에 내려놓음)
            let du = simd_distance(SIMD2<Float>(s.userPos.x, s.userPos.z), xz)
            if Dog.freeUse, !cat, let t = carry, du > 0.8, du < 4, rnd() < (0.12 + 0.5 * pet.bond) * by(breed.retrieve, 1.1, 0.6) * (0.4 + 0.6 * pet.energy) {
                used("바구니", "사람에게"); target = t; begin(.fetch); phase = 5; until = s.now + 1.2
                return
            }
            used("바구니", "혼자")
            var d = xz - c
            d = simd_length(d) > 0.01 ? simd_normalize(d) : SIMD2<Float>(-fwd.x, -fwd.z)
            spot = c + d * ((Dog.freeUse ? 0.42 + 0.7 * rnd() * pet.energy : 0.6) + 0.16 * g)
            if Dog.freeUse, let q = s.clearSpot(near: spot, half: 0.08, within: 0.4) { spot = q }
            phase = 5; actT = 0
        case 5:
            let r = travel(dt, to: spot, reach: 0.1, fast: 0)
            if r == 0 && actT < 6 { return }
            stopMoving()
            let t = carry
            putDown()
            if let t { target = t; ballNudges = 0; begin(.toy) } else { begin(.idle, for: 1) }
        case 9:
            // 못 꺼냄: 바구니를 건드려 본 뒤 → 사람이 곁(4m)에 있으면 꺼내 달라고 봄, 없으면 포기
            if anim.busy && actT < 2 { return }
            let ud = simd_distance(SIMD2<Float>(s.userPos.x, s.userPos.z), xz)
            if ud > 4 || baby { boxGiveUp(bx); return }
            boxAskEnd = s.now + Double.random(in: 10...18, using: &Rng.g)
            boxCallAt = s.now + Double.random(in: 0.3...1.0, using: &Rng.g)
            boxLookUser = true; boxLookAt = s.now + Double.random(in: 1.5...3, using: &Rng.g)
            boxFaced = false
            phase = 10; actT = 0
        default:
            // 꺼내 달라고 조름: 사람과 바구니를 번갈아 보며 이따금 낑낑(고양이는 야옹)
            if let t = s.props.first(where: { $0.kind == .toy && $0.heldBy != nil && Catalog.forKind($0.item, kind) }) {
                // 사람이 장난감을 집어 듦 — 그걸 봄 (던지면 물어 오기·사냥은 원래 하던 대로)
                toyLifted(t)
                begin(.idle, for: 0.5); boxAskCool = s.now + 30; return
            }
            if let t = s.props.first(where: { $0.kind == .toy && $0.heldBy == nil && !$0.inMouth && !inBox($0, bx) && !boxOutside.contains($0.uid)
                                              && Catalog.forKind($0.item, kind) && simd_distance($0.pos, pos) < 3 }) {
                // 꺼내 준 장난감 (바닥에 놓아 줌) — 갖고 놂
                target = t; ballNudges = 0; begin(.toy); boxAskCool = s.now + 30; return
            }
            if s.now > boxAskEnd || simd_distance(SIMD2<Float>(s.userPos.x, s.userPos.z), xz) > 4.5 { boxGiveUp(bx); return }
            if s.now > boxLookAt {
                boxLookUser.toggle()
                boxLookAt = s.now + Double(boxLookUser ? Float.random(in: 1.5...3, using: &Rng.g) : Float.random(in: 0.8...1.6, using: &Rng.g))
            }
            // 0.13.98: 몸은 한 번만 사람 쪽(바구니가 곁에 보이게 반쯤)으로 돌린 뒤 앉아서, 사람·바구니는 고개로만 번갈아 봄 (lookTarget).
            // 0.13.96 은 볼 때마다 몸 전체를 제자리에서 돌려, 바구니 앞에서 같은 돌기를 되풀이했음
            if !boxFaced {
                let u = SIMD2<Float>(s.userPos.x, s.userPos.z) - xz, b2 = c - xz
                let mid = simd_length(u) > 0.01 && simd_length(b2) > 0.01 ? simd_normalize(simd_normalize(u) * 0.65 + simd_normalize(b2) * 0.35) : SIMD2<Float>(fwd.x, fwd.z)
                if !face(SIMD3<Float>(pos.x + mid.x, pos.y, pos.z + mid.y), dt, rate: 3) && actT < 2.5 { return }
                boxFaced = true
                anim.setPosture(cat ? "sit" : (Bool.random(using: &Rng.g) ? "sit" : standName))
            }
            if s.now > boxCallAt && !anim.busy {
                boxCallAt = s.now + Double.random(in: 2.5...5, using: &Rng.g)
                if cat { say("meow", gain: -16) } else { say(Bool.random(using: &Rng.g) ? "whine" : "whimper", gain: -18) }
                if !cat && Float.random(in: 0...1, using: &Rng.g) < 0.3 { anim.play("paw_at", then: anim.posture) }
            }
        }
    }
    /// 꺼내 달라 했는데 반응이 없음 — 포기: 밖에 있는 장난감이 곁(4m)에 있으면 그걸로, 아니면 다른 일 (몇 분은 바구니로 다시 조르지 않음)
    private func boxGiveUp(_ bx: Prop) {
        boxAskCool = s.now + Double.random(in: 180...420, using: &Rng.g)
        boxWant = nil; boxThen = nil
        if Bool.random(using: &Rng.g), let t = s.props.filter({ $0.kind == .toy && $0.heldBy == nil && !$0.inMouth && !inBox($0, bx) && Catalog.forKind($0.item, kind)
                                                    && simd_distance($0.pos, pos) < 4 && canReach($0) }).min(by: { simd_distance($0.pos, pos) < simd_distance($1.pos, pos) }) {
            target = t; ballNudges = 0; begin(.toy); return
        }
        anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "look_r")
        begin(.idle, for: Double.random(in: 1...3, using: &Rng.g))
    }

    /// 노즈워크 매트 (0.13.86 다시 씀): 매트 가장자리로 가서 코를 술 속에 박고, 냄새가 짙은 쪽으로 코를 몇 cm 씩 옮겨 가며 킁킁(한 곳에 1~2초) —
    /// 냄새는 정확하지 않아 이리저리 헤매다(옆으로 ±60°) 간식을 숨긴 자리에 코가 닿으면, 코로 술을 헤집고 꺼내 씹어 먹음. 남았으면 다시 찾고,
    /// 다 먹으면 한 번 더 훑고 입맛을 다시며 떠남. 매트는 판판해 몸이 매트 위로 올라서기도 함.
    /// 0.13.85 까지는 숨긴 자리를 몰라(개수만) 매트 앞 한 자리에서 몇 초 냄새 맡고 바로 먹었음
    private func snuffleStep(_ dt: Float, _ m: Prop) {
        let c = SIMD2<Float>(m.pos.x, m.pos.z)
        var ax3 = m.entity.convert(direction: SIMD3<Float>(1, 0, 0), to: nil); ax3.y = 0
        let ax = simd_normalize(SIMD2<Float>(ax3.x, ax3.z) + SIMD2<Float>(1e-6, 0)), az = SIMD2<Float>(-ax.y, ax.x)
        let mouth = SIMD2<Float>(mouthWorld.x, mouthWorld.z)
        func onMat(_ q: SIMD2<Float>) -> SIMD2<Float> {
            let l = q - c
            let lx = max(-0.20, min(0.20, simd_dot(l, ax))), lz = max(-0.14, min(0.14, simd_dot(l, az)))
            return c + ax * lx + az * lz
        }
        // 가장 가까운 숨긴 간식 (번호·세계 자리)
        func nearest(_ q: SIMD2<Float>) -> (i: Int, w: SIMD2<Float>, d: Float)? {
            var b: (Int, SIMD2<Float>, Float)?
            for i in m.hiddenFor(kind) {
                let w3 = m.hiddenWorld(i), w = SIMD2<Float>(w3.x, w3.z), d = simd_distance(q, w)
                if sniffSkip.contains(where: { simd_distance($0, w) < 0.03 }) { continue }      // 입이 닿을 자리가 없는 간식 (0.13.91)
                if b == nil || d < b!.2 { b = (i, w, d) }
            }
            return b.map { (i: $0.0, w: $0.1, d: $0.2) }
        }
        // 0.14.11: 코가 간식 곁(5cm)을 지나는 순간 찾음 — 전엔 한 곳에서 킁킁을 마칠 때(1~2초마다)만 봐, 코를 옮기는 동안 간식 3cm 위를
        // 지나가도 못 알아채고 다음 곳으로 헤맸음 (시뮬레이션 기록: 입-간식 0.029~0.038 을 여러 번 지나고도 '찾음' 없이 수십 초)
        func foundHere() -> Bool {
            guard sniffN >= 1, let n = nearest(mouth), n.d < 0.05 else { return false }
            sniffHit = n.i
            stopMoving()
            reachKey = SIMD2<Float>(9e9, 9e9); reachMoving = false; reachYaw = nil
            anim.stop()
            anim.play(cat || Bool.random(using: &Rng.g) ? "paw_at" : "nose_push", then: standName)
            fx("rustle", gain: -16)
            phase = 4; actT = 0
            return true
        }
        // 0.14.56: 끊겼다(멈춤 지킴이 등) 1분 안에 같은 매트로 돌아오면, 두고 가기로 한 간식과 120초 한도를 그대로 이어 감. 전엔 다시 올 때마다
        // 둘 다 지워, 못 먹는 간식을 처음부터 다시 맡아 스스로 그만두는 장치가 하나도 듣지 않았음 (시뮬레이션 snuffle_restart: 두고 간 간식 2 → 0,
        // 80초 동안 세 번 다시 시작, '짧은 동작 되풀이' 55초). 종·팸마다 따로 둔 값 없음
        // 곁에 다른 팸이 붙어 있어 못 닿은 것일 수 있으면 30초만, 아니면 3분 (멀쩡한 간식을 오래 피하지 않게)
        let leaveFor: Double = others.contains(where: { simd_distance($0.xz, c) < 0.55 }) ? 30 : 180
        if phase == 0 {
            if sniffMat != m.uid || s.now - sniffSeen > 60 {
                sniffMat = m.uid; sniffSkip = []; sniffFails = 0; sniffEatTries = 0; sniffMatEnd = 0
            }
            sniffStand = nil; sniffEating = false
        }
        sniffSeen = s.now
        switch phase {
        case 0:
            // 남은 것이 모두 두고 가기로 한 간식이면 다시 맡지 않고 둠
            if nearest(c) == nil, !m.hiddenFor(kind).isEmpty { giveUpOn[m.uid] = s.now + leaveFor; begin(.idle, for: 1); return }
            // 매트 가장자리 바로 바깥(앞발이 매트 끝) — 내 쪽에서 가까운 빈 곳
            guard let st = approachSpot(m, dist: { d in self.edgeDistMat(m, d) + 0.10 * self.g }, prefer: nearest(c)?.w) else { begin(.idle, for: 1); return }
            let r = travel(dt, to: st, reach: 0.05, fast: 0)
            if r == -1 { begin(.idle, for: 1); return }
            if r == 1 { phase = 1 }
        case 1:
            if !face(SIMD3<Float>(m.pos.x, pos.y, m.pos.z), dt, rate: 3) { return }
            anim.setPosture(standName)
            anim.hold("sniff_ground")
            snuffleFound = 0; sniffN = 0; sniffHit = -1; sniffBest = 9; sniffStall = 0
            sniffAt = onMat(mouth)
            snuffleNext = s.now + Double.random(in: 1.0...1.8, using: &Rng.g)
            if sniffMatEnd == 0 { sniffMatEnd = s.now + 120 }
            phase = 2; until = sniffMatEnd
        case 2:
            // 한 곳에서 킁킁
            pet.fun = min(1, pet.fun + 0.006 * dt)
            pet.energy = max(0, pet.energy - 0.0008 * dt)
            if Float.random(in: 0...1, using: &Rng.g) < dt * 2.2 { fx("sniff", gain: -20) }
            // 0.14.11: 킁킁 땐 코를 술 끝(간식 높이 +2cm)까지 숙임 — 동작만으론 코가 매트 위 5~8cm 에 떠 '냄새 맡는 흉내'로 보였음
            if let n = nearest(mouth) { eatDipY = m.hiddenWorld(n.i).y + 0.02 }
            if s.now > until { dbg("간식 매트: 120초 넘어 그만둠"); anim.stop(); giveUpOn[m.uid] = s.now + 180; begin(.idle, for: 2); return }
            if foundHere() { return }
            guard s.now > snuffleNext else { return }
            sniffN += 1
            if let n = nearest(mouth), n.d < 0.06, sniffN >= 2 {
                // 찾았다: 코로 술을 헤집어 꺼냄
                sniffHit = n.i
                anim.stop()
                anim.play(cat || Bool.random(using: &Rng.g) ? "paw_at" : "nose_push", then: standName)
                fx("rustle", gain: -16)
                phase = 4; actT = 0
                return
            }
            guard let n = nearest(mouth) else {
                // 다 먹었음: 두세 곳 더 훑고 떠남
                if sniffN >= 3 {
                    anim.stop(); anim.overlay("lick_lips")
                    if !m.hiddenFor(kind).isEmpty { dbg("간식 매트: 남은 간식 두고 감"); giveUpOn[m.uid] = s.now + leaveFor }      // 닿지 않는 간식만 남음 — 그동안은 냄새로 다시 오지 않음
                    begin(.idle, for: Double.random(in: 1.5...3, using: &Rng.g)); return
                }
                sniffAt = onMat(mouth + SIMD2<Float>(Float.random(in: -0.12...0.12, using: &Rng.g), Float.random(in: -0.12...0.12, using: &Rng.g)))
                phase = 3; actT = 0
                return
            }
            // 0.13.93 진행 지킴: 가장 가까운 간식에 여섯 번 맡는 동안 1cm 도 가까워지지 않으면 그 간식은 두고 감 (몇 분씩 같은 동작만 되풀이했음)
            if n.d < sniffBest - 0.01 { sniffBest = n.d; sniffStall = 0 } else { sniffStall += 1 }
            if sniffStall >= 6 { sniffSkip.append(n.w); sniffStall = 0; sniffBest = 9; dbg("간식 매트: 여섯 번 맡아도 안 가까워짐 → 그 간식 둠"); return }
            // 냄새 쪽으로 6~12cm (가까울수록 조금씩), 방향은 ±60° 헤맴 — 멀리서는 더 헤맴
            let to = n.w - mouth
            // 여러 번 헤맸으면(6번째부터) 냄새가 또렷해져 곧장 다가감
            let wob = sniffN >= 6 ? 0 : Float.random(in: -1...1, using: &Rng.g) * (n.d > 0.15 ? 1.05 : 0.6)
            let a = atan2(to.x, to.y) + wob
            let stp = min(n.d, Float.random(in: 0.06...0.12, using: &Rng.g))
            sniffAt = onMat(mouth + SIMD2<Float>(sin(a), cos(a)) * stp)
            phase = 3; actT = 0
        case 3:
            // 코를 다음 곳으로: 입이 그 자리에 닿게 서는 몸 자리(정의서 공통 단계 '입 대기' — Fit.mouthStand)로 냄새 맡으며 걸음.
            // 0.13.90 까지는 몸을 코가 갈 만큼 그대로 옮기려 해, 그쪽이 캣타워 기둥·살림에 막히면 길을 못 찾고 그 앞에서 킁킁만 되풀이했음 —
            // 이제 매트 둘레·위 어디든 몸이 들어갈 수 있는 쪽으로 돌아가 닿음. 어디에서도 입이 닿지 않는 간식은 두고 다른 것을 찾음
            sniffy = true
            if !reachMoving && reachYaw == nil && foundHere() { return }
            // 0.14.11: 냄새 맡기 붙듦(sniff_ground, 그 이음 동작)은 멈추지 않음 — 아래 '입 맞추기'(reachMouth)가 고개를 숙이려 붙든 것을
            // 이 줄이 다음 화면에 바로 풀어, 숙였다 섰다만 되풀이하다 10초 뒤 다시 처음으로(테두리에서 킁킁 흉내만 끝없이 — 0.14.9 영상
            // '깨몽 · scratch(snuffle) 3 · 동작 stand'). 다른 동작만 풀고, 몸 자리로 걸어가야 할 때는 그 앞에서 풂
            if anim.busy && !anim.moving && anim.current != "sniff_ground" && !anim.current.hasSuffix(">sniff_ground") { anim.stop() }
            let settle = {
                self.stopMoving()
                self.anim.hold("sniff_ground")
                self.snuffleNext = self.s.now + Double.random(in: 0.9...1.9, using: &Rng.g) * (self.cat || self.stage == .senior ? 1.3 : 1)
                self.sniffStand = nil
                self.phase = 2
            }
            if actT > 10 { settle(); return }
            if sniffStand == nil {
                let nav = s.room.nav
                let exSaved = nav.extra
                nav.extra = []
                let ok = { (q: SIMD2<Float>) -> Bool in
                    // 0.14.11: 다른 팸은 실제 몸끼리 겹치는지(gap)로 봄 — 전엔 둘레 원(다른 팸 크기 20cm + 내 크기 15cm, 30~40cm)으로 빼,
                    // 두세 팸이 매트(46×34cm)에 함께 오면 설 자리가 거의 다 빠져 '입 닿게 설 자리 없음'만 되풀이했음
                    (!nav.ready || nav.open || nav.walkable(q.x, q.y)) && !self.intoUser(q)
                        && !self.others.contains(where: { $0.act != .held && self.gap(to: $0, at: q) < 0.012 })
                }
                let items = solidItems(near: sniffAt)
                let st = Fit.mouthStand(petBody, at: sniffAt, items: items, from: xz, footY: pos.y, reach: downReach, ok: ok)
                if st == nil, let n = nearest(sniffAt), Fit.mouthStand(petBody, at: n.w, items: items, from: xz, footY: pos.y, reach: downReach, ok: ok) == nil {
                    sniffSkip.append(n.w)
                }
                nav.extra = exSaved
                guard let st else { dbg("간식 매트: 입 닿게 설 자리 없음"); settle(); return }
                sniffStand = st.at
            }
            guard let stand = sniffStand else { settle(); return }
            // 매트 다른 쪽이면 몸 자리(물건에 안 묻히는 쪽)로 걸어가고, 가까우면 실제 입 자리를 재며 맞춤 (닫힌 고리)
            if simd_distance(xz, stand) > 0.12 && reachN == 0 && !reachMoving {
                if anim.busy && !anim.moving { anim.stop() }
                // 0.14.11: 35cm 안이면 길찾기 없이 걸음으로 곧장 (shuffle — 벽·물건·사람·다른 팸은 그대로 막음). 길찾기는 매트·다른 팸 둘레 원을
                // 넣어 바로 곁 자리로도 길이 안 나와 '설 자리로 못 감'(14cm 앞에 선 채 몇 초)이 잦았음 (시뮬레이션 snuffle_restart)
                let r = simd_distance(xz, stand) < 0.35 ? shuffle(dt, to: stand) : travel(dt, to: stand, reach: 0.04, fast: 0)
                if r == 0 { return }
                if r == -1 {
                    dbg("간식 매트: 설 자리로 못 감")
                    sniffFails += 1
                    if sniffFails >= 3, let n = nearest(sniffAt) { sniffSkip.append(n.w); sniffFails = 0 }
                    settle(); return
                }
            }
            // 0.14.11: 킁킁 자리 옮기기는 3.5cm 안이면 닿은 것 (전엔 2.5cm). 이 자리는 냄새 쪽으로 6~12cm 를 ±60° 헤매며 고른 곳이라 그보다
            // 정확할 까닭이 없고, 숙인 고개(sniff_ground)가 흔들리며 입 점이 2~3cm 씩 움직여 다섯 번 재도 2.5cm 안에 못 들어 '막힘'이 잦았음
            // (시뮬레이션 snuffle: 몸-매트 거리는 그대로인데 맞추기 1→5번 뒤 막힘, 세 번 막히면 그 간식은 두고 감 → 12개 다 남음).
            // 다섯 번 뒤에도 입이 6cm 안이면(킁킁해서 찾는 거리와 같음) 실패로 치지 않고 그 자리에서 킁킁
            switch reachMouth(sniffAt, y: nearest(sniffAt).map { m.hiddenWorld($0.i).y + 0.02 }, tol: 0.035, dt: dt) {
            case .going: return
            case .there: settle()
            case .blocked where simd_distance(SIMD2<Float>(mouthWorld.x, mouthWorld.z), sniffAt) < 0.06:
                settle()
            case .blocked:
                // 0.14.26: 장면 기록에서 무엇이 막았는지 보이게 — 입과 냄새 자리 사이, 가장 가까운 다른 팸까지 (몸 사이)
                let gapN = others.map { gap(to: $0) }.min() ?? 9
                dbg(String(format: "간식 매트: 입 맞추기 막힘 (입-냄새 %.0fcm, 곁 팸 몸 사이 %.0fcm)", simd_distance(SIMD2<Float>(mouthWorld.x, mouthWorld.z), sniffAt) * 100, gapN * 100))
                sniffFails += 1
                if sniffFails >= 3, let n = nearest(sniffAt) { sniffSkip.append(n.w); sniffFails = 0 }
                settle()
            }
        case 4:
            // 0.13.86 찾음: 코·앞발로 술을 헤집으면(.5초) 숨었던 간식이 술 위로 올라와 또렷이 보이고 → 팸이 그것을 보고(귀 쫑긋) → 고개를 숙여
            // 집어 먹음. 전엔 찾는 순간 바로 입에 들어가 무엇을 찾았는지 알 수 없었음
            guard sniffHit >= 0 && sniffHit < m.hideSpots.count else { phase = 5; actT = 0; return }
            if actT > 0.5 && !m.hideUp[sniffHit] { m.revealHidden(sniffHit); fx("rustle", gain: -18) }
            if actT < 0.5 { return }
            let w = m.hiddenWorld(sniffHit)
            if actT < 1.4 { _ = face(SIMD3<Float>(w.x, pos.y, w.z), dt, rate: 3); if actT - Float(dt) < 0.6 { anim.overlay("ear_perk") }; return }
            // 0.14.56 기록: 찾은 간식을 왜 못 먹는지 (입이 옆으로 어긋남 / 높이 / 고개를 더 못 숙임) — 코카가 간식 1~2cm 옆까지 가고도 못 먹는 까닭을 가리려고
            let noBite = { (why: String) in
                let q = self.mouthWorld
                self.dbg(String(format: "간식 매트: 못 먹음 · %@ (옆 %.1fcm 입술 높이 %.1fcm 숙임 %.2f 몸 낮춤 %.2f 더 못 내려감 %@)", why,
                                simd_distance(SIMD2<Float>(q.x, q.z), SIMD2<Float>(w.x, w.z)) * 100, (self.lipY - w.y) * 100, self.anim.dip, self.anim.crouch, self.dipLowest ? "예" : "아니오"))
            }
            // 0.13.93: 입을 간식에 대고(닫힌 고리) → 고개를 숙여 → 실제 입이 간식에 닿는 순간 먹음
            if !sniffEating {
                // 0.14.11: 꺼낸 간식은 술 위로 올라와 있어 입이 4.5cm 안이면 닿음 (전엔 3cm — 맞추기를 여러 번 되풀이하다 막힘이 잦았음)
                switch reachMouth(SIMD2<Float>(w.x, w.z), y: w.y + 0.004, tol: 0.045, dt: dt) {
                case .going: return
                // 0.14.56: 다 맞추고도 1cm 남짓 모자란 채 막히면(곁 팸·물건에 걸음이 막힘) 두고 가지 않고 그 자리에서 고개를 숙여 집음 —
                // 냄새로 찾는 거리(6cm)와 같음. 전엔 5.2cm 앞(기준 4.5)에서 막혔다고 그 간식을 3분 동안 두고 갔음 (앱 안 시험의 '맞추기 막힘' 8번 모두)
                case .blocked where simd_distance(mouth, SIMD2<Float>(w.x, w.z)) < 0.06:
                    sniffEating = true; sniffEatT = 0; sniffEatTries += 1; sniffNear = true
                case .blocked where sniffEatTries < 1:
                    // 0.14.57: 한 번 막혔다고 바로 두고 가지 않고 처음부터 한 번 더 맞춤 ('안 닿음'이 두 번인 것과 같게) — 두 달 페르시안이 7.5cm 앞에서 막혀 하나를 남겼음
                    noBite("맞추기 막힘, 한 번 더"); sniffEatTries += 1; reachKey = SIMD2<Float>(9e9, 9e9); return
                case .blocked: noBite("맞추기 막힘"); sniffEatTries = 0; sniffSkip.append(SIMD2<Float>(w.x, w.z)); sniffHit = -1; phase = 5; actT = 0; return
                case .there: sniffEating = true; sniffEatT = 0; sniffEatTries += 1; sniffNear = false     // 코를 댄 채(냄새 맡기 붙듦) 고개를 더 숙여 집음
                }
            }
            sniffEatT += dt
            if !mouthOn(w, r: sniffNear ? 0.065 : 0.045) {
                if sniffEatT < 1.8 { return }
                noBite("안 닿음 \(sniffEatTries)번째")
                sniffEating = false                     // 고개를 숙여도 닿지 않음 — 다시 맞춤 (두 번까지, 그래도 안 되면 두고 감)
                if sniffEatTries >= 2 { sniffSkip.append(SIMD2<Float>(w.x, w.z)); sniffHit = -1; sniffEatTries = 0; phase = 5; actT = 0 }
                else { reachKey = SIMD2<Float>(9e9, 9e9) }
                return
            }
            sniffEating = false; sniffEatTries = 0
            // 입이 간식에 닿는 순간 사라짐 (먹음) → 고개를 들어 씹음. 0.14.11: 전엔 eat_lift(숙였다 드는 동작)를 먼저 틀고 그 사이에 닿기를
            // 봐, 고개가 올라가는 동안만 재다 못 닿음 — 이제 숙인 채 닿고, 든 뒤 씹음
            anim.play("eat_lift", then: standName)
            if Dog.simWhy { simBites.append(lipY - w.y) }
            m.takeHidden(sniffHit)
            s.syncHidden(m)
            snuffleFound += 1
            fx(cat ? "chew" : "chomp", gain: -16)
            pet.food = min(1, pet.food + 0.015)
            sniffHit = -1
            phase = 5; actT = 0
        default:
            // 씹은 뒤 다시 코를 박음
            if actT < 1.4 { return }
            anim.hold("sniff_ground")
            sniffN = 0
            // 0.14.56: 다음 간식은 '얼마나 가까워졌나'를 새로 잼 — 전엔 앞 간식에 1cm 까지 갔던 기록이 남아, 다음 간식에는 아무리 다가가도
            // '여섯 번 맡아도 안 가까워짐'이 되어 마지막 간식을 두고 갔음 (앱 안 시험: 남긴 다섯 번 모두 이 까닭)
            sniffBest = 9; sniffStall = 0
            snuffleNext = s.now + Double.random(in: 1.0...1.8, using: &Rng.g)
            phase = 2
        }
    }
    /// 노즈워크 매트 가장자리까지 거리 (d 방향)
    private func edgeDistMat(_ m: Prop, _ d: SIMD2<Float>) -> Float {
        var ax3 = m.entity.convert(direction: SIMD3<Float>(1, 0, 0), to: nil); ax3.y = 0
        let ax = simd_normalize(SIMD2<Float>(ax3.x, ax3.z) + SIMD2<Float>(1e-6, 0)), az = SIMD2<Float>(-ax.y, ax.x)
        let lx = abs(simd_dot(d, ax)), lz = abs(simd_dot(d, az))
        return min(lx > 1e-4 ? 0.23 / lx : 9, lz > 1e-4 ? 0.17 / lz : 9)
    }

    /// 하우스: 입구 앞으로 가서 머리부터 들어가 안쪽 끝까지 → 안에서 돌아 입구를 보고 엎드려(고양이는 식빵·웅크림) 쉼. 졸리면 잠듦.
    /// 다 쉬면 입구로 걸어 나옴. 안에 있는 동안은 지붕·벽에 가려 입구로만 보임
    private func houseStep(_ dt: Float, _ h: Prop) {
        // 0.13.90: 입구 앞·안 쉬는 자리·안 바닥 높이는 정의서 공통 단계 '드나들기'(Fit.passage — 검사가 이 길로 몸이 벽·문틀에 안 닿고 안에서 돌아눕는지 봄)
        guard let pl = h.placed, let dw = pl.spec.doors.first else { begin(.idle, for: 1); return }
        let way = Fit.passage(petBody, pl, dw)
        let door = way[0]                                     // 입구 앞 (코끝이 입구에서 6cm)
        let inside = way.last ?? way[0]
        let floorIn = pl.y + dw.floor
        switch phase {
        case 0:
            let r = travel(dt, to: door, reach: 0.06, fast: 0)
            if r == -1 { begin(.idle, for: 1); return }
            if r == 1 { phase = 1 }
        case 1:
            if !face(SIMD3<Float>(inside.x, pos.y, inside.y), dt, rate: 3) { return }
            anim.setPosture(standName)
            if Dog.freeUse, houseStay == 0, rnd() < ItemUse.housePeek(useWhy("house"), shy: pet.bond < 0.15) {
                // 0.14.89: 쉬러 온 게 아니면 들여다보고 냄새만 맡고 가기도 함
                used("하우스", "peek"); anim.play("sniff_ground", then: standName); fx("sniff", gain: -24)
                phase = 6; actT = 0; return
            }
            used("하우스", "rest")
            phase = 2; actT = 0
        case 6:
            if actT < 1 || (anim.busy && actT < 4) { return }
            begin(.idle, for: 1)
        case 2:
            // 걸어 들어감 (길찾기 없이 — 하우스는 길찾기에서 비켜 가는 곳)
            houseExit = door
            let d = simd_distance(xz, inside)
            // 0.14.31 (형선님 12/20 첨부: 하우스 입구 앞에서 잠): 4초 안에 안까지 못 들어가면 그 자리(입구)에 누웠음 — 걸음이 느린 아기·작은 팸은
            // 4초에 안까지 닿지 못했음. 이제 10초까지 걸어 들어가고, 그래도 안(8cm 안)에 못 닿으면 입구에 눕지 않고 도로 나옴
            if d > 0.03 && actT < 10 {
                if !anim.moving { anim.setGait(gaitName(0)) }
                let st = min(d, abs(anim.speed) * dt)
                let u = (inside - xz) / max(1e-4, d)
                pos.x += u.x * st; pos.z += u.y * st
                pos.y += (floorIn - pos.y) * min(1, dt * 8)
                return
            }
            if anim.moving { anim.setGait(nil) }
            if d > 0.08 {
                dbg("하우스: 안까지 못 들어감 (\(Int(d * 100))cm 남음) → 입구에 눕지 않고 나옴")
                s.simLog?.append("\(pet.name) 하우스: 안까지 못 들어감 (\(Int(d * 100))cm 남음)")
                markUnreachable(h, until: s.now + 120)
                anim.setPosture(standName)
                phase = 5; actT = 0
                return
            }
            phase = 3; actT = 0
        case 3:
            // 안에서 돌아 입구 쪽을 봄
            // 0.14.89: 아프거나 아주 고단하면 돌아서지 않고 그대로 웅크림 (나올 때 돌아 나옴)
            if !(Dog.freeUse && (!pet.ill.isEmpty || pet.energy < 0.25)), !turnTo(SIMD3<Float>(door.x, pos.y, door.y), dt, giveUp: actT > 4) { return }
            let tired = pet.energy < 0.4 || PetState.sleepy(hour: s.hour, stage: stage, energy: pet.energy)
            anim.setPosture(cat ? (tired ? "curl" : (Bool.random(using: &Rng.g) ? "loaf" : "down")) : (tired ? "curl" : (Bool.random(using: &Rng.g) ? "down" : "rest")))
            if houseStay == 0 { houseStay = Double.random(in: tired ? 120...420 : 30...120, using: &Rng.g) }
            until = s.now + houseStay
            phase = 4
        case 4:
            pos.y = floorIn
            pet.energy = min(1, pet.energy + (pet.ill.isEmpty ? 0.0008 : 0.0015) * dt)     // 아늑한 곳에서 쉬면 기운이 조금씩
            if Float.random(in: 0...1, using: &Rng.g) < dt * 0.08 { anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : (cat ? "blink_slow" : "sleepy")) }
            // 부르거나(손뼉·이름은 come 으로 바뀜) 쉴 만큼 쉬었으면 나옴
            if s.now > until || needGo || pet.food < 0.25 || pet.water < 0.25 {
                anim.setPosture(standName)
                phase = 5; actT = 0
            }
        default:
            // 입구로 걸어 나옴
            let out = door
            let d = simd_distance(xz, out)
            if !anim.settled && actT < 1 { return }
            if d > 0.04 && actT < 5 {
                if !face(SIMD3<Float>(out.x, pos.y, out.y), dt, rate: 3) { return }
                if !anim.moving { anim.setGait(gaitName(0)) }
                let st = min(d, abs(anim.speed) * dt)
                let u = (out - xz) / max(1e-4, d)
                pos.x += u.x * st; pos.z += u.y * st
                return
            }
            if anim.moving { anim.setGait(nil) }
            houseExit = nil
            if Bool.random(using: &Rng.g) { anim.play(cat ? "stretch_front" : "shake", then: standName) }
            begin(.idle, for: 2)
        }
    }


    func scratchStep(_ dt: Float) {
        guard let sc = target, s.props.contains(where: { $0 === sc }), sc.heldBy == nil else { begin(.idle, for: 1); return }
        if sc.base == "snuffle" { snuffleStep(dt, sc); return }
        if sc.base == "house" { houseStep(dt, sc); return }
        if sc.base == "treatball" { treatballStep(dt, sc); rollKibble(dt); return }
        if sc.base == "catnip" { catnipStep(dt, sc); return }
        if sc.base == "tunnel" { tunnelStep(dt, sc); return }
        if sc.base == "toybox" { toyboxStep(dt, sc); return }
        if sc.base == "cattower" { pomStep(dt, sc); return }
        if sc.base == "catwheel" { wheelStep(dt, sc); return }
        let ax = sc.entity.convert(direction: SIMD3<Float>(0, 0, 1), to: nil)
        let a2 = simd_normalize(SIMD2<Float>(ax.x, ax.z) + SIMD2<Float>(1e-4, 0))
        let c = SIMD2<Float>(sc.pos.x, sc.pos.z)
        // 스크래처 한쪽 끝(내가 가까운 쪽)에 서서 길이 방향을 봄
        let sgn: Float = simd_dot(xz - c, a2) >= 0 ? 1 : -1
        switch phase {
        case 0:
            // 0.13.44: 네 발이 다 판 위에 오게 (판 가운데에서 6cm 만 내 쪽) — 예전엔 판 끝(21cm)에 서서 뒷발은 바닥, 앞은 판 위라
            // 몸이 앞으로 들려 기울고 앞발 대신 팔꿈치가 판을 끌었음
            let r = travel(dt, to: c + a2 * sgn * 0.06, reach: 0.04, fast: 0)
            if r == -1 { begin(.idle, for: 1); return }
            if r == 1 { phase = 1 }
        case 1:
            let lookAt = sc.pos - SIMD3<Float>(ax.x, 0, ax.z) * sgn * 0.3
            if !face(lookAt, dt, rate: 3) { return }
            anim.hold("scratch_pad")
            phase = 2; until = s.now + (Dog.freeUse ? ItemUse.scratch(useWhy("scratcher"), woke: s.now - wokeAt < 120, rnd()) : Double.random(in: 3.5...6.5, using: &Rng.g))
        default:
            pet.fun = min(1, pet.fun + 0.004 * dt)
            if s.now > until {
                anim.stop()
                // 0.14.89: 긁은 뒤 — 고단하면 골판지 위에 그대로 식빵, 막 깼으면 기지개, 아니면 그냥 감 (전엔 둘 중 하나를 동전 던지기)
                if Dog.freeUse {
                    let y = useWhy("scratcher"), woke = s.now - wokeAt < 120
                    let w = ItemUse.pick([("눕기", (y.tired ? 0.9 : 0.15) * (0.5 + y.habit)), ("기지개", woke ? 1.2 : 0.35), ("가기", 0.6)], rnd()) ?? "가기"
                    used("스크래처", w)
                    begin(.idle, for: w == "눕기" ? Double.random(in: 15...45, using: &Rng.g) : 1.5)
                    if w == "눕기" { anim.setPosture("loaf") } else if w == "기지개" { anim.play("stretch_front", then: standName) }
                    return
                }
                begin(.idle, for: 2)
                if Bool.random(using: &Rng.g) { anim.play("stretch_front", then: standName) }
            }
        }
    }

    /// 안기기: 믿는 만큼 편히 안겨 골골, 서먹하면 버둥거리다 빠져나감
    func heldCatStep(_ dt: Float) {
        let now = s.now
        if phase == 0 && anim.settled {
            phase = 1
            anim.hold(pet.bond > 0.35 || baby ? "held_calm" : "held_wiggle")
            if baby { say("mewl", gain: -18) } else if pet.bond <= 0.35 { say("meow", gain: -14, head: "meow") }
        }
        pet.love = min(1, pet.love + (pet.bond > 0.35 ? 0.005 : 0.002) * dt)
        pet.bond = min(1, pet.bond + 0.0012 * dt)
        if pet.bond > 0.35 && !baby { purrUntil = now + 1 }
        if actT > 2 && now > nextVoice {
            nextVoice = now + Double.random(in: 3...7, using: &Rng.g)
            if baby { say("mewl", gain: -18) }
            else if pet.bond > 0.35 { anim.overlay(Bool.random(using: &Rng.g) ? "blink_slow" : "nuzzle") }
            else { say("whine", gain: -14, head: "meow") }
        }
        // 서먹한 고양이는 4~6초 버둥거리다 빠져나가 내려섬 (바로 다시 안기지 않게 잠깐 피함)
        if !baby && pet.bond < 0.2 && actT > Float.random(in: 4...6, using: &Rng.g) {
            escapeUntil = now + 5
            vy = 0
            begin(.fall)
            anim.setPosture(standName)
        }
    }

    /// 창밖 구경: 창가에 앉아 꼬리 끝을 까딱이며 바깥을 보고, 가끔 이를 딱딱(채터링)
    func watchCatStep(_ dt: Float) {
        let now = s.now
        let r = travel(dt, to: spot, reach: 0.25, fast: exFast(spot))
        if r == 1 && phase == 0, let o = watchOut, !face(o, dt, rate: 4) && actT < 20 { return }      // 탐험: 유리 너머 바깥을 보고 앉음
        if r == 1 && phase == 0 { phase = 1; anim.setPosture(Bool.random(using: &Rng.g) ? "sit" : "loaf"); until = now + (s.explorePid == pid ? Double.random(in: 8...20, using: &Rng.g) : Double.random(in: 15...40, using: &Rng.g)) }
        if r == -1 || (phase == 1 && now > until) { begin(.idle, for: 1); return }
        if phase == 1 && now > nextVoice {
            // 탐험 온실 창가(0.13.40): 바깥 참새·나무를 보며 채터링이 잦음
            let ex = s.explorePid == pid
            nextVoice = now + (ex ? Double.random(in: 3...8, using: &Rng.g) : Double.random(in: 6...14, using: &Rng.g))
            if Float.random(in: 0...1, using: &Rng.g) < (ex ? 0.6 : 0.35) { anim.overlay("chatter"); say("chirp", gain: -16) } else { anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "look_r") }
        }
    }

    /// 무엇을 할지 (고양이): 배·목마름·볼일·잠이 먼저, 그 밖엔 혼자만의 시간(식빵·그루밍·높은 곳·창밖)을 즐기고 가끔 놀거나 다가옴
    func thinkCat() {
        if s.explorePid == pid && thinkExplore() { return }
        var p = pet
        let now = s.now
        let sleepy = (PetState.sleepy(hour: s.hour, stage: stage, energy: p.energy) || (p.ill == "infect" && p.energy < 0.6)) && (s.now > awakeUntil || p.energy < 0.1)      // 이름 불러 깨운 뒤 한동안은 깨어 있음 (0.12.8). 전염병을 앓으면 축 처져 자꾸 잠 (0.13.8)
        if let pc = onPerch {
            perchGoal = pc
            begin(.perch)
            phase = 4
            until = now + Double.random(in: 20...60, using: &Rng.g)
            return
        }
        if baby {
            if p.food < 0.35 && now > nextVoice { nextVoice = now + Double.random(in: 4...9, using: &Rng.g); say("mewl", gain: -12, head: "meow"); anim.play("nb_root", then: "newborn"); begin(.idle, for: 3); return }
            // 0.14.23: 배고파 깬 아기는(잠에서 깨는 셈 food < 0.3) 젖을 먹을 때까지 깨어 꼬물거리며 보챔 — 전엔 깨자마자 다시 '기운 < 0.8 → 잠'으로
            // 들어가 곧바로 또 배고파 깨기를 되풀이 (스타 0.14.20 기록: idle↔sleep 95초). 기운이 바닥(0.15)이면 그대로 잠
            if p.food < 0.3 && p.energy > 0.15 { anim.play(Bool.random(using: &Rng.g) ? "nb_squirm" : "nb_root", then: "newborn"); begin(.idle, for: 4); return }
            if sleepy || p.energy < 0.8 { begin(.sleep); return }
            if let b = s.bed(pid), simd_distance(b.pos, pos) > 0.15 { spot = SIMD2<Float>(b.pos.x, b.pos.z); begin(.wander); return }
            if stage == .transitional && Bool.random(using: &Rng.g) { anim.play("wobble", then: "newborn") }
            else { anim.play(Bool.random(using: &Rng.g) ? "nb_squirm" : "nb_root", then: "newborn") }
            begin(.idle, for: 4)
            return
        }
        if !greeted, others.contains(where: { $0.doingKey == "greet" && s.now - $0.doingAt < 3 }), s.now - firstThink < 20 {
            begin(.idle, for: Double.random(in: 1.5...4, using: &Rng.g)); return
        }
        if !greeted {
            greeted = true
            // 반기기: 고양이는 늘 달려오지 않음 — 친할수록 와서 몸을 비빔
            if simd_distance(pos, s.userPos) < 6 && p.bond > 0.05 && Float.random(in: 0...1, using: &Rng.g) < (0.3 + 0.6 * p.bond) * (0.35 + 0.65 * (1 - aloof)) { didNow("greet"); begin(.greet); return }
        }
        if p.potty < 0.22 || (needPoop && p.potty < 0.6), now > pottyHoldUntil { begin(.potty); return }
        let foodThere = (s.own("bowl_food", pid)?.fill ?? 0) > 0.05, waterThere = (s.own("bowl_water", pid)?.fill ?? 0) > 0.05 && age >= 21
        if sleepy && !(p.food < 0.45 && foodThere) && !(p.water < 0.45 && waterThere) { p.asleep = true; pet = p; freshSleep(); begin(.sleep); return }
        if p.food < 0.5, let b = s.own("bowl_food", pid), mealOK(b) {
            if b.fill > 0.05 { target = b; begin(.eat); return }
            if p.food < 0.3 && now > nextVoice { nextVoice = now + 25; target = b; begin(.eat); return }
        }
        // 흐르는 물그릇 (0.13.84): 있으면 거기서 — 흐르는 물을 좋아해 더 일찍(고양이 62%·강아지 55%) 마시러 감 (고양이가 물을 더 마시게 하는 까닭)
        if let b = waterPick(p) { target = b; begin(.drink); return }                 // 0.14.58 입이 닿는 물부터
        // 0.13.85: 목마른데 물그릇이 비었으면 밥그릇처럼 빈 그릇 앞에 가서 코로 밀고 사람을 보며 조름 (전엔 그냥 사람에게 와서 낑낑만)
        if p.water < 0.3, age >= 21, now > nextVoice, let b = s.own("bowl_water", pid), b.fill <= 0.05,
           !s.props.contains(where: { $0.base == "fountain" && $0.fill > 0.05 && mealOK($0) }) { nextVoice = now + 25; target = b; begin(.drink); return }
        let dUser = simd_distance(pos, s.userPos)
        if (p.food < 0.25 || (p.water < 0.25 && age >= 21)) && dUser > 0.9 { begin(.come); return }
        if useHomeThings(p) { return }
        // 사람이 자리를 옮기면 가끔 따라감 (강아지보다 덜)
        let me = SIMD2<Float>(s.userPos.x, s.userPos.z)
        if simd_distance(me, userAnchor) > 0.6 { userAnchor = me; userMovedAt = now }
        if now - userMovedAt > 0.5 + 3 * nature && now - userMovedAt < 4.5 + 3 * nature && dUser > 1.3 && p.energy > 0.3 && Float.random(in: 0...1, using: &Rng.g) < 0.1 + 0.4 * p.bond { begin(.come); return }
        // 놀이: 아기·어린 고양이는 장난꾸러기, 다 자란 페르시안은 느긋함
        let livelyMap: [Stage: Float] = [.social: 1.1, .juvenile: 1.15, .adolescent: 0.9, .adult: 0.55, .mature: 0.4, .senior: 0.2]
        let lively: Float = min(1.4, (livelyMap[stage] ?? 0.5) * breed.active)     // 0.14.20 품종 활발함 (페르시안 0.6 · 샴 1.4 · 벵갈 1.8)
        let playful: Float = min(1, 0.3 + 0.7 * (1 - p.fun)) * lively * (p.energy > 0.3 ? 1 : 0.2)
        if Float.random(in: 0...1, using: &Rng.g) < playful * 0.6 {
            let toys = s.props.filter { $0.kind == .toy && $0.heldBy == nil && simd_distance($0.pos, pos) < 4 && $0.pos.y - (s.room.floorY ?? 0) < 0.25 && canReach($0) }
            if let t = pickToy(toys), s.claim(t, pid) { target = t; ballNudges = 0; pomMiss = 0; didNow("toy"); begin(.toy); return }
            // 우다다: 갑자기 방을 이리저리 내달림 (어린 고양이, 저녁·밤에 잦음)
            let evening = s.hour >= 19 || s.hour < 1
            if stage.rawValue >= Stage.social.rawValue && stage.rawValue <= Stage.adult.rawValue && Float.random(in: 0...1, using: &Rng.g) < (evening ? 0.45 : 0.2) * lively * crowd("zoom"),
               let q = s.room.nav.randomSpot(near: xz, rMin: 0.8, rMax: 2.5) {
                spot = q; didNow("zoom"); begin(.zoom); until = now + 7
                return
            }
        }
        // 집사 무릎 (0.13.6): 페르시안은 집사 무릎에 누워 있기를 좋아함 — 내가 바닥·의자에 앉아 있으면 다가와 무릎에 올라 식빵·웅크려 쉬며 골골
        if seatedInvite(p) { return }
        if Float.random(in: 0...1, using: &Rng.g) < 0.3 && pickRoutine(dUser: dUser) { return }
        let r = Float.random(in: 0...1, using: &Rng.g)
        // 스크래처: 자고 일어난 뒤나 심심할 때
        if r < (Dog.freeUse ? (s.now - wokeAt < 120 ? 0.35 : 0.10) : 0.14), stage.rawValue >= Stage.social.rawValue, let sc = s.propBase("scratcher"), sc.heldBy == nil, simd_distance(sc.pos, pos) < 5 {
            target = sc; begin(.scratch); return
        }
        // 내가 소파·의자에 앉아 있으면 그 위 내 곁으로 (무릎은 위에서 따로)
        if joinSeat(0.2 + 0.4 * p.bond) { return }
        // 높은 곳(소파 등): 고양이는 높은 자리를 좋아함 — 오를 수 있는 높이의 면 중에서 (0.13.30: 예전엔 가장 가까운 면 하나만)
        let fyc = s.room.floorY ?? pos.y
        // 0.13.55: 고양이는 오르기가 일상 — 더 자주(30%), 더 높은 곳을 더 좋아함 (탁자·선반·창턱까지, 높을수록 고를 확률이 큼)
        if r < 0.44, stage.rawValue >= Stage.juvenile.rawValue,
           Float.random(in: 0...1, using: &Rng.g) < crowd("perch") + 0.3,
           let pc = pickHigh(goodPerches.filter({ simd_distance($0.center, pos) < 6 && canClimb($0, fyc) }), fyc) {
            didNow("perch")
            if Dog.freeUse, let ds = towerDecks(pc) { startTower(pc, ds, fyc); return }      // 0.14.89 캣타워는 어느 길로 골라도 같은 방식 (전엔 여기선 늘 곧장 뜀)
            onPerch = nil
            perchAim = nil
            perchGoal = pc
            begin(.perch)
            return
        }
        // 창밖 구경
        if r < 0.56, Float.random(in: 0...1, using: &Rng.g) < crowd("watch") + 0.3, let w = (Array(s.room.windows.values) + Array(s.room.doors.values)).randomElement(using: &Rng.g), simd_distance(w, pos) < 6,
           let q = watchSpot(w) {
            spot = q; didNow("watch"); begin(.watch); return
        }
        // 0.13.77 가라앉기 (강아지와 같음): 쉬지 않고 짧게 돌아다니거나 몸짓을 할수록 돌아다니기는 줄고 식빵·웅크리기로 오래 쉼
        let settle = Float(min(6, calmStreak))
        // 0.13.93: 셋에 하나는 방 저쪽까지 (2~6m) — 전엔 늘 2.2m 안이라 매트·타워·화장실 둘레만 오갔음
        let farRoam = Float.random(in: 0...1, using: &Rng.g) < 0.35
        if r < 0.56 + 0.16 / (1 + 0.4 * settle), let q = s.room.nav.randomSpot(near: xz, rMin: farRoam ? 2.0 : 0.5, rMax: farRoam ? 6.0 : 2.2) { calmStreak += 1; spot = q; didNow("wander"); begin(.wander); roaming = true; return }
        if r < 0.78 && dUser > 1.3 && p.bond > 0.3 && Float.random(in: 0...1, using: &Rng.g) < crowd("come") + 0.2 { didNow("come"); begin(.come); return }
        // 그 밖: 그 자리에서 쉬며 그루밍·식빵 (고양이는 가만히 있는 시간이 김)
        let baseC = stage == .senior ? Double.random(in: 6...14, using: &Rng.g) : Double.random(in: 4...10, using: &Rng.g)
        begin(.idle, for: baseC * (1 + 0.5 * Double(settle)))
        if settle >= 3 && anim.posture != "loaf" && anim.posture != "curl" { anim.setPosture(Bool.random(using: &Rng.g) ? "loaf" : "curl"); calmStreak = 0 }
        else { calmStreak += 1; if Float.random(in: 0...1, using: &Rng.g) < 1 / (1 + 0.6 * settle) { fidgetCat() } }
    }

    /// 가만있을 때의 작은 행동 (고양이): 그루밍이 가장 잦고, 식빵·앉기·눈 천천히 깜빡이기·하품·기지개
    func fidgetCat() {
        guard !baby else { return }
        // 0.13.55: 탐험 중엔 눕거나 웅크려 자는 듯한 자세(식빵·옆으로·둥글게)를 하지 않음 — 짧게 서서·앉아 둘러보기만
        // (전엔 쉬는 틈마다 집에서처럼 식빵·둥글게를 골라 '탐험 가서 그냥 자고 있는' 모습이었음)
        let p = pet
        let sick = !p.ill.isEmpty
        let standing = anim.posture == "stand"
        if s.explorePid == pid {
            // 0.13.81: 여섯 가지를 같은 확률로 고르던 것 → 무게 + 최근 것 덜 + 지금 자세로 할 수 있는 것만. 탐험 중엔 둘러보기·냄새·귀 쫑긋이 주이고
            // 앉기·그루밍은 드물게 (뛰어내린 뒤 앉기 → 그루밍 → 둘러보기를 그 자리에서 되풀이하던 모습 줄임), 서 있으면 꼬리 살랑·기지개도
            var w: [Float] = [2.2, standing ? 1.2 : 0, 1.4, standing ? 0.6 : 0, anim.posture == "sit" ? 0.5 : 0, 1.6, standing ? 0.5 : 0, 0.8, anim.posture == "sit" ? 1.2 : 0]
            if sick || p.energy < 0.3 { w[3] *= 2; w[7] *= 2 }
            switch pickFidget(w, set: 2) {
            case 0: anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "look_r")
            case 1: anim.play("look_back", then: "stand")
            case 2: anim.overlay("ear_perk")
            case 3: anim.setPosture("sit")
            case 4: anim.play("groom_face", then: "sit")
            case 5: anim.overlay("sniff_air")
            case 6: anim.play(Bool.random(using: &Rng.g) ? "stretch_front" : "stretch_back")
            case 7: anim.overlay("blink_slow")
            default: anim.setPosture("stand")
            }
            return
        }
        let young = stage == .social || stage == .juvenile
        // 0.13.81: 24가지를 같은 확률로 → 같은 무게에서 최근 것 덜·아프거나 기운 없으면 장난(덮치기·옆으로 눕기) 드물게·하품·졸림 자주
        var cw = [Float](repeating: 1, count: 24)
        let playK: Float = sick ? 0.1 : (0.3 + min(1, p.energy * 1.4) * 0.7)
        cw[18] *= playK; cw[19] *= playK
        if sick || p.energy < 0.3 { for k in [2, 3, 4, 11, 12, 20] { cw[k] *= 1.8 } }
        // 0.13.85 상태가 몸짓에 드러나게 (고양이): 더러울수록 그루밍·긁기가 잦고(그루밍으로 청결이 오르지는 않음 — 씻겨 줘야 함),
        // 배고프거나 목마르면 입맛 다시기, 심심하면 식빵 자세로 멍하니
        cw += [0, 0]                                                // 24 입맛 다시기 · 25 멍하니
        let d = max(0, 0.75 - p.clean) / 0.75
        if d > 0 { for k in [5, 6, 7, 8, 9] { cw[k] *= 1 + 3 * d }; cw[17] *= 1 + 3 * d }
        let want = max(max(0, 0.4 - p.food), age >= 21 ? max(0, 0.4 - p.water) : 0) / 0.4
        if want > 0 { cw[24] = 3 * want }
        if p.fun < 0.3 && !sick && stage.rawValue >= Stage.social.rawValue { cw[25] = 2.5 * (0.3 - p.fun) / 0.3 + 0.5 }
        switch pickFidget(cw, set: 1) {
        case 0, 1: anim.setPosture("sit")
        case 2, 3: anim.setPosture("loaf")
        case 4: anim.setPosture(p.energy < 0.5 ? "curl" : "down")
        case 5, 6:
            if anim.posture == "sit" { anim.play("groom_face", then: "sit") } else { anim.setPosture("sit") }
        case 7, 8: anim.setPosture("down"); anim.hold("groom_body"); until = s.now + 6; holdStopAt = s.now + Double.random(in: 4...5.8, using: &Rng.g)
        case 9: anim.setPosture("down"); anim.hold("lick_paw"); until = s.now + 5; holdStopAt = s.now + 4.8
        case 10: if anim.posture == "stand" { anim.play(Bool.random(using: &Rng.g) ? "stretch_front" : "stretch_back") } else { anim.overlay("yawn") }
        case 11: anim.overlay("yawn")
        case 12, 13: anim.overlay("blink_slow")
        case 14: anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "look_r")
        case 15: anim.overlay("ear_perk")
        case 16: anim.overlay("sniff_air")
        case 17: if anim.posture == "sit" { anim.play(Bool.random(using: &Rng.g) ? "scratch_l" : "scratch_r", then: "sit") } else { anim.overlay("tilt_l") }
        case 18: if p.mood > 0.6 && stage != .senior { anim.setPosture("side") } else { anim.overlay("blink_slow") }
        case 19: if young && anim.posture == "stand" { anim.play("pounce", then: "stand") } else { anim.overlay("look_down") }
        case 20: if p.energy < 0.5 { anim.overlay("sleepy") } else { anim.overlay("tilt_r") }
        case 21: if anim.posture == "stand" { anim.play("look_back", then: "stand") } else { anim.overlay("look_l") }
        case 22: anim.overlay("sneeze")
        case 24: anim.overlay("lick_lips")
        case 25: anim.setPosture("loaf"); anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "look_down"); until = s.now + 5
        default: anim.overlay("shake_head")
        }
    }

    /// 볼일: 깨끗한 모래 화장실이 있으면 들어가 앞발로 파고 앉았다가 모래를 덮음. 없거나 더러우면 구석에 실수 (Dog.pottyStep 고양이판)
    func pottyCatStep(_ dt: Float) {
        let now = s.now
        let box = s.propBase("litterbox")
        let clean = box != nil && s.home.litterUses > 0
        // 화장실 앞 낮은 벽(앞쪽 +z, 7.5cm) 바깥 = 들어가고 나오는 자리, 모래 가운데 = 볼일 자리 (0.12.8)
        // 0.14.29 (형선님 6번 · 시뮬레이션 #55): 들어가는 자리가 앞 낮은 벽 바깥 한 곳뿐이라, 화장실 앞을 벽·가구·다른 물건 쪽으로 놓으면
        // 길을 못 찾고(길 −1) 그 자리 바닥에 봤음 — 혼자 사는 고양이도 앞이 트이면 늘 모래에, 앞을 막으면 셋 다 바닥에. 이제 앞이 막히면
        // 왼쪽·오른쪽·뒤 벽(11cm) 바깥에서 조금 더 높이 뛰어 들어감. 나올 때도 들어온 쪽으로
        func entry(_ b: Prop) -> SIMD3<Float> {
            let off: Float = 0.10 * g + 0.06
            let l: SIMD3<Float>
            switch litterSide {
            case 1: l = SIMD3<Float>(0.23 + off, 0, 0)
            case 2: l = SIMD3<Float>(-(0.23 + off), 0, 0)
            case 3: l = SIMD3<Float>(0, 0, -(0.174 + off))
            default: l = SIMD3<Float>(0, 0, 0.174 + off)
            }
            let w = b.entity.convert(position: l, to: nil); return SIMD3<Float>(w.x, s.room.floorY ?? pos.y, w.z)
        }
        func arc() -> Float { (litterSide == 0 ? 0.10 : 0.15) - 0.03 * g }
        func inside(_ b: Prop) -> SIMD3<Float> { let w = b.entity.convert(position: SIMD3<Float>(0, 0.04, 0), to: nil); return w }
        if hopMove != nil { return }
        switch phase {
        case 0:
            litterFaceAtV = 0
            litterSide = 0
            if let b = box, clean, age >= 21 { target = b; let e = entry(b); spot = SIMD2<Float>(e.x, e.z) }
            else {
                target = nil
                _ = box; _ = tellAt2      // 0.13.98: 더러운 모래는 덩어리로 보임 — 알림 없음
                spot = accidentSpot()
            }
            pottyRetry = 0
            phase = 1
        case 1:
            var r = travel(dt, to: spot, reach: target != nil ? 0.04 : 0.09, fast: pet.potty < 0.1 ? 1 : 0)
            if r == 0 { return }
            if r == 1 && target != nil && simd_distance(xz, spot) > 0.17 { r = -1; travWhy = "못 미침" }      // 0.14.48: 화장실 앞이 아니면 못 간 것
            // 0.14.36 (시뮬레이션 testPottyAlone: 벵갈이 화장실 앞이 막히자 바닥에 봄): 화장실 쪽을 바꿔 보기를 '지금 선 자리가 볼일 봐도 되는 곳인가'보다
            // 먼저 함. 전엔 이 순서가 반대라, 막힌 앞자리 곁(장난감 상자·화장실 곁 — 볼일 보면 안 되는 곳)에서 길이 끊기면 다른 쪽을 보지 않고
            // 바로 바닥 볼일 자리 고르기(pottyRepick, 화장실을 잊음)로 갔음. 몸이 작은 샴은 끊긴 자리가 물건에서 조금 떨어져 다른 쪽으로 갔고,
            // 벵갈은 엉덩이가 상자 곁에 걸려 바닥에 봤음 (기록: '화장실까지 못 감'에 까닭이 비어 있고 '다른 쪽으로' 기록이 없음)
            if let b = target, r != 1 {
                litterMiss = "길 \(r) · \(travWhy)"      // 0.14.28: 화장실까지 못 간 까닭 (기록용)
                // 0.14.29: 이 쪽으로 못 가면 다음 쪽으로 (앞 → 왼쪽 → 오른쪽 → 뒤). 네 쪽 다 못 가면 그때 바닥에
                if litterSide < 3 {
                    litterSide += 1; stuckN = 0      // 0.14.48: 앞쪽에서 막힌 수를 다음 쪽에 넘기지 않음
                    let e = entry(b); spot = SIMD2<Float>(e.x, e.z)
                    s.noteCare("\(pet.name) · 화장실 앞으로 못 감(\(travWhy)) → \(["앞", "왼쪽", "오른쪽", "뒤"][litterSide])으로")
                    return
                }
                litterMiss += " · 네 쪽 다"
                if pottyHold(travWhy) { return }
            }
            if !(target != nil && r == 1), !s.pottyOK(pottyRear, margin: 0.04) { _ = pottyRepick(); return }
            if let b = target, r == 1 {
                // 화장실을 보고 섬 → 앞 낮은 벽을 깡충 넘어 모래 위로
                // 0.13.75: 4초 안에 다 못 돌면 그대로 넘어감 (화장실 앞에서 몇 분씩 제자리 돌기 걸음만 하다 그 자리에 볼일을 봤음 — 원인은 face 의 빠르기 0, 위에서 고침)
                if litterFaceAtV == 0 { litterFaceAtV = now }
                if !face(b.pos, dt, rate: 4) && now - litterFaceAtV < 4 { return }
                if turnGait { turnGait = false; turning = false; anim.setGait(nil) }
                if anim.busy { return }
                litterFaceAtV = 0
                hopTo(inside(b), arc: arc())
                phase = 10; until = now + 0.7
                return
            }
            target = nil
            anim.play("dig", then: "stand")
            fx("scratch", gain: -22)
            phase = 2; until = now + 1.4
        case 10:
            if now < until || anim.busy { return }
            // 모래 위: 냄새 맡고 앞발로 판 뒤 앉음
            anim.play("dig", then: "stand")
            fx("scratch", gain: -22)
            phase = 2; until = now + 1.4
        case 2:
            if now < until { return }
            if target == nil, !s.pottyOK(pottyRear, margin: 0.02) { anim.stop(); _ = pottyRepick(); return }      // 0.14.1
            let poop = needPoop
            anim.hold(poop ? "poop" : "pee_squat")
            phase = 3; until = now + (poop ? 4.5 : 3.0)
        case 3:
            if now < until { return }
            anim.stop()
            var p = pet
            let poop = needPoop
            if let b = target, simd_distance(SIMD2<Float>(b.pos.x, b.pos.z), xz) < 0.25, s.home.litterUses > 0 {
                s.useLitter(b)                      // 모래 속이라 치울 것이 바닥에 생기지 않음
                s.noteCare("\(pet.name) · \(poop ? "똥" : "쉬") · 모래 화장실 (남은 \(s.home.litterUses)번)")
            } else {
                s.addMess(poop ? "poop" : "pee", at: pos - fwd * (0.10 * g), by: pid)
                p.clean = max(0, p.clean - 0.03)
                s.noteCare("\(pet.name) · \(poop ? "똥" : "쉬") · 바닥 · " + (s.propBase("litterbox") == nil ? "화장실 없음" : (s.home.litterUses <= 0 ? "모래 더러움" : "화장실까지 못 감" + (litterMiss.isEmpty ? "" : " (\(litterMiss))"))))
                litterMiss = ""
            }
            pottyMiss = 0
            if poop { needPoop = false; p.potty = max(p.potty, 0.6) } else { p.potty = 1 }
            pet = p
            phase = 4
            anim.play("kick_back", then: "stand")            // 고양이: 앞발로 모래를 긁어 덮음
            until = now + 1.7
        case 4:
            if now < until { return }
            if let b = target, simd_distance(SIMD2<Float>(b.pos.x, b.pos.z), xz) < 0.25 {
                // 나가는 자리 쪽으로 몸을 돌린 뒤(모래 위에서 디디며 돎) 앞 벽을 넘어 나옴
                let e = entry(b)
                if !face(e, dt, rate: 3.5) { return }
                if anim.busy { return }
                hopTo(e, arc: arc())
                phase = 5; until = now + 0.7
                return
            }
            phase = 5; until = now
        default:
            if now > until && !anim.busy {
                target = nil
                // 볼일 뒤 우다다 (고양이에게 흔한 일)
                if !baby && pet.energy > 0.4 && Float.random(in: 0...1, using: &Rng.g) < 0.25, let q = s.room.nav.randomSpot(near: xz, rMin: 0.8, rMax: 2.2) { spot = q; begin(.zoom); until = now + 5 }
                else { begin(.idle, for: 1) }
            }
        }
    }

    /// 반기기 (고양이): 알아채고 꼬리를 세운 채 걸어와 다리에 몸을 비비며 트릴
    func greetCatStep(_ dt: Float) {
        let u = SIMD2<Float>(s.userPos.x, s.userPos.z)
        switch phase {
        case 0:
            if actT < 1.0 { if actT < 0.05 { anim.overlay("ear_perk") }; _ = face(s.userPos, dt); return }
            let r = travel(dt, to: u, reach: 0.45 + 0.15 * g, fast: 0)
            if r == -1 { begin(.idle, for: 1); return }
            if r == 1 { phase = 1; until = s.now + Double.random(in: 3.5...5.5, using: &Rng.g); say("trill", gain: -12, head: "meow") }
        default:
            _ = face(s.userPos, dt, rate: 3)
            if !anim.busy && anim.posture == standName && stage.rawValue >= Stage.social.rawValue { anim.hold("greet_jump") }      // 고양이판: 몸 비비기
            if pet.bond > 0.4 { purrUntil = s.now + 1 }                    // 0.13.55: 골골은 친한 고양이가 몸을 비빌 때만
            if s.now > until {
                anim.stop()
                begin(.idle, for: 1.5)
                anim.setPosture("sit")
            }
        }
    }

    /// 장난감 (고양이): 공은 앞발로 톡 쳐서 굴리고 쫓아 덮침, 인형·씹는 것은 물어 들고 옆으로 누워 끌어안고 뒷발로 차기, 로프는 앞발로 툭툭
    func toyCatStep(_ dt: Float, _ t: Prop) {
        // 0.14.9: 캣닢 쿠션은 공·쥐처럼 물고 노는 장난감이 아님 — 캣닢 쿠션 놀이(냄새·핥기·비비기·곁에서 뒹굴기)로 넘김.
        // 전엔 쥐·로프처럼 '물 만한 것'으로 봐 물어 들고 옆으로 누웠고, 그 뒤 끊기면 문 채 돌아다녔음
        if t.base == "catnip" { nipPhase = 0; begin(.scratch); return }
        // 0.13.98 고양이답게: 장난감 앞에서 몸을 낮춰 엉덩이를 씰룩이다가 앞발로 톡 쳐서(실제 앞발이 닿을 때만 굴러감) 굴러가면 쫓아가 다시 침.
        // 공처럼 둥근 것은 거의 늘 앞발로만, 쥐·로프처럼 물 만한 것만 가끔 물어 옆으로 누워 뒷발 차기. 사람에게 물어 오지는 않음.
        // 전엔 강아지처럼 다가가 25% 는 바로 물었고, 앞발로 친다면서 앞발이 닿기 전에 공이 먼저 굴러갔음(닿지 않은 반응)
        let tp = SIMD2<Float>(t.pos.x, t.pos.z)
        let round = pawOnly(t)
        let tr = min(0.06, t.radius * 0.7)
        let pawReach: Float = 0.17 * g                                   // 몸 가운데 → bat 앞발 끝 (뼈로 잰 값, 0.13.98)
        switch phase {
        case 0:
            let moving = simd_length(t.velocity) > 0.4
            stalking = !moving && simd_distance(tp, xz) < 0.9
            var dir = tp - xz
            dir = simd_length(dir) > 1e-3 ? simd_normalize(dir) : SIMD2<Float>(fwd.x, fwd.z)
            let stand = tp - dir * (pawReach + tr * 0.5)
            let r = travel(dt, to: moving ? tp : stand, reach: moving ? 0.25 + 0.1 * g : 0.03, fast: moving ? 2 : 0)
            if r == -1 || !canReach(t) { if r == -1 { markNoReach(t); markNoWay(t) }; stalking = false; begin(.idle, for: 2); return }
            if r == 1 && !moving {
                if simd_distance(xz, stand) > 0.012, shuffle(dt, to: stand) == 0 { return }
                stalking = false
                phase = 1; actT = 0
                // 노림: 몸을 낮추고 엉덩이 씰룩 (노견은 그냥 봄)
                if stage != .senior, !Dog.freeUse || ballNudges == 0 || rnd() < 0.45 { anim.hold("bow_wiggle"); until = s.now + Double.random(in: 0.6...1.4, using: &Rng.g) } else { until = s.now + 0.4 }
            }
        case 1:
            _ = face(t.pos, dt, rate: 5)
            if s.now < until { return }
            if simd_distance(tp, xz) > pawReach + tr + 0.1 { if anim.current == "bow_wiggle" { anim.stop() }; phase = 0; return }
            if !round && ballNudges >= 1 && Float.random(in: 0...1, using: &Rng.g) < (Dog.freeUse ? 0.15 + 0.4 * ItemUse.habit(pid, "bite") : 0.35) {
                // 물 만한 것: 물어 들고 옆으로 누워 뒷발 차기
                if anim.current == "bow_wiggle" { anim.stop() }
                ballNudges = 0
                pickUp(t)
                phase = 7; until = s.now + 5
                pet.fun = min(1, pet.fun + 0.06)
                return
            }
            if ballNudges >= (Dog.freeUse ? 2 + Int(6 * pet.energy * (1.3 - 0.6 * pet.fun)) : 6) { anim.stop(); ballNudges = 0; pet.fun = min(1, pet.fun + 0.04); begin(.idle, for: 2); if Bool.random(using: &Rng.g) { anim.setPosture("down") }; return }
            anim.play("bat", then: standName)
            pomSwingHit = false; pomNear = 9; pomNearV = .zero
            phase = 2; actT = 0
        case 2:
            // 휘두르는 동안 실제 앞발이 장난감에 닿는 순간 굴림 (앞발 빠르기 쪽으로)
            if !pomSwingHit {
                for e in pawWorlds { let v = t.pos - e, dl = simd_length(v); if dl < pomNear { pomNear = dl; pomNearV = v } }
                if let c = touching(t.pos, r: tr + 0.02, mouth: false, paws: true) {
                    pomSwingHit = true
                    var d = SIMD3<Float>(c.v.x, 0, c.v.z)
                    if simd_length(d) < 0.05 { d = SIMD3<Float>(tp.x - xz.x, 0, tp.y - xz.y) }
                    let side = SIMD3<Float>(-d.z, 0, d.x) * Float.random(in: -0.3...0.3, using: &Rng.g)
                    t.setVelocity(simd_normalize(simd_normalize(d) + side) * Float.random(in: 0.5...1.1, using: &Rng.g) + SIMD3<Float>(0, 0.1, 0))
                    if t.base == "ball" { fx("bounce", gain: -20) }
                    pet.fun = min(1, pet.fun + 0.04)
                }
            }
            if actT < 0.7 && (anim.busy || actT < 0.4) { return }
            if pomSwingHit { ballNudges += 1; phase = 0; until = s.now + 0.3; return }
            // 헛침: 앞발이 가장 가까이 간 만큼 고쳐 섬 — 세 번 헛치면 흥미를 잃음
            pomMiss += 1
            if pomMiss > 3 { pomMiss = 0; markNoReach(t); begin(.idle, for: 2); return }
            let v = SIMD2<Float>(pomNearV.x, pomNearV.z), l = simd_length(v)
            pomFix = l > 0.01 ? xz + v / l * max(0, l - tr) : xz
            phase = 3; actT = 0
        case 3:
            let r = shuffle(dt, to: pomFix)
            if r == 0 && actT < 2 { return }
            stopMoving(); phase = 1; until = s.now + 0.3
        case 7:
            if carry != nil {
                anim.setPosture("side")
                anim.hold("bunny_kick")
                phase = 3; until = s.now + Double.random(in: 4...9, using: &Rng.g)
            } else if pickTarget == nil || s.now > until { begin(.idle, for: 1) }
        default:
            pet.fun = min(1, pet.fun + 0.003 * dt)
            if s.now > until { anim.stop(); if carry != nil { dropCarry(soft: true) }; begin(.idle, for: 2); if Bool.random(using: &Rng.g) { anim.setPosture("down") } }
        }
    }

    /// 쓰다듬기 (고양이): 머리·턱·볼을 가장 좋아함(손에 머리를 비비고 골골), 등을 쓸면 엉덩이를 들고 꼬리를 세움,
    /// 배는 아주 믿을 때만 — 아니면 귀를 젖히고 앞발로 톡 친 뒤 자리를 뜸. 다 받고 나면 흔히 털을 고름
    func pettedCatStep(_ dt: Float) {
        var p = pet
        if touching {
            let brush = brushOnBody
            p.love = min(1, p.love + 0.011 * dt)
            p.bond = min(1, p.bond + 0.001 * dt)
            strokes += dt
            if brush { p.clean = min(1, p.clean + 0.04 * dt); if s.now > nextVoice { nextVoice = s.now + 0.7; fx("brush", gain: -18) } }     // 긴 털 고양이는 빗질이 더 중요
            if foam > 0 { lather(); foam = max(0, foam - 0.09 * dt); p.clean = min(1, p.clean + 0.12 * dt); if foam == 0 { pet = p; begin(.idle, for: 2); anim.setPosture("stand"); anim.play("shake"); s.careFX(self, kind: 2); return } }
            // 배: 믿음이 깊지 않으면 싫어함
            if touchRegion == "belly" && p.bond < 0.6 && strokes > 0.8 {
                pet = p
                anim.overlay("ear_back")
                if anim.posture == "side" || anim.posture == "belly" { anim.play("bunny_kick", then: "side") } else { anim.play("bat", then: standName) }
                strokes = 0; petStyle = ""
                p.love = max(0, p.love - 0.01)
                pet = p
                begin(.idle, for: 2)
                if let q = s.room.nav.randomSpot(near: xz, rMin: 0.6, rMax: 1.4) { spot = q; begin(.wander); roaming = true }
                return
            }
            if p.bond > 0.08 { purrUntil = s.now + 2.5 }
            if petStyle.isEmpty {
                var w: [(String, Float)] = [("stand", 1.0), ("sit", 0.9), ("loaf", 1.0), ("down", 0.5 + (1 - p.energy))]
                if stage != .senior { w.append(("side", 0.2 + 0.5 * p.bond)) }
                if p.bond > 0.75 && touchRegion == "belly" && s.now - lastBellyAt > 600 { w.append(("belly", 0.25)) }
                let total = w.reduce(0) { $0 + $1.1 }
                var r = Float.random(in: 0..<max(0.01, total), using: &Rng.g)
                petStyle = "stand"
                for (k, v) in w { r -= v; if r <= 0 { petStyle = k; break } }
            }
            let want: String
            switch anim.posture {
            case "belly": want = "belly_rub"
            case "side": want = "pet_side"
            case "down", "rest", "curl", "loaf", "sploot": want = "pet_down"
            case "sit": want = touchRegion == "chin" ? "pet_chin" : "pet_head"
            default:
                switch petStyle {
                case "sit": want = "sitdown"
                case "loaf": want = "loafdown"
                case "down": want = "liedown"
                case "side": want = "sidedown"
                case "belly" where touchRegion == "belly": want = "belly"
                default: want = touchRegion == "back" || touchRegion == "side" ? "pet_back" : (touchRegion == "chin" ? "pet_chin" : "pet_head")
                }
            }
            switch want {
            case "belly": strokes = 0; lastBellyAt = s.now; anim.stop(); anim.setPosture("belly")
            case "sitdown": if strokes > 1.2 && !anim.busy { anim.setPosture("sit") }
            case "loafdown": if strokes > 1.8 && !anim.busy { anim.setPosture("loaf") }
            case "liedown": if strokes > 2 && !anim.busy { anim.setPosture("down") }
            case "sidedown": if strokes > 2.5 && !anim.busy { anim.setPosture("side") }
            default:
                if anim.settled || (anim.busy && anim.current != want && anim.current.hasPrefix("pet_")) {
                    if anim.current != want { anim.hold(want) }
                }
            }
            if s.now > nextVoice && strokes > 1.5 {
                nextVoice = s.now + Double.random(in: 2.5...5.5, using: &Rng.g)
                let r = Float.random(in: 0...1, using: &Rng.g)
                if (touchRegion == "head" || touchRegion == "chin") && r < 0.4 && anim.posture != "belly" && anim.posture != "side" { anim.overlay("nuzzle") }    // 손에 머리 비비기
                else if r < 0.7 { anim.overlay("blink_slow") }                  // 천천히 눈 깜빡임 (고양이의 '좋아')
                else if r < 0.82 { say("trill", gain: -20) }
                else if r < 0.9 && (stage == .social || stage == .juvenile) { anim.overlay("nibble") }
                else { anim.overlay("yawn") }
            }
        } else if untouchT > 1.3 {
            pet = p
            let was = anim.posture
            anim.stop()
            strokes = 0
            petStyle = ""
            begin(.idle, for: 2)
            // 끝: 쓰다듬은 자리를 혀로 고르기(그루밍), 그대로 식빵, 자리를 뜨기, 손 쪽으로 머리 한 번 더
            let r = Float.random(in: 0...1, using: &Rng.g)
            if was == "belly" || was == "side" { if r < 0.5 { anim.setPosture("loaf") } }
            else if r < 0.4 { anim.setPosture("sit"); anim.play("groom_face", then: "sit"); until = s.now + 6 }
            else if r < 0.55 && was == standName { anim.play("stretch_front", then: standName) }
            else if r < 0.7 { anim.overlay("nuzzle") }
            else if r < 0.85, let q = s.room.nav.randomSpot(near: xz, rMin: 0.6, rMax: 1.6) { spot = q; begin(.wander); roaming = true }
            return
        }
        pet = p
    }
}

// MARK: - 고양이 탐험 (0.13.40): 온실 정원
// 고양이가 스스로 움직이고 나는 따라다니며 구경 — 벌레 사냥(나는 것은 뒷발로 서서 낚아채기), 창턱·선반 오르기(높은 선반으로 이어 뛰기),
// 창가 채터링. 이름을 부르고(나를 보면) 손가락으로 벌레를 가리키면 마음이 내키는 만큼 그 벌레를 노림.
// 집 전체가 한 세계라 다른 방에도 가고 싶어 하지만, 지금 길찾기로 갈 수 없는 곳(닫힌 문·아직 안 보인 방) 앞에서는 앉아 기다리며
// 나를 돌아보고 야옹 — 내가 가서 문을 열어 그쪽이 보이면(길이 생기면) 그때 들어감. 정해진 반응 없이 모두 확률·상태로 (기준 13)
extension Dog {
    private var exWorld: WalkWorld? { s.walkWorld.flatMap { $0.phase == .on ? $0 : nil } }
    private var exLife: ExploreLife? { exWorld?.life }
    private func exCur(_ p: SIMD3<Float>) -> SIMD3<Float> { exWorld?.fit?.toCurrent(p) ?? p }
    private func exSav(_ p: SIMD3<Float>) -> SIMD3<Float> { exWorld?.fit?.toSaved(p) ?? p }
    private var preySkill: Float {
        let k: Float
        switch stage {
        case .social: k = 0.35
        case .juvenile: k = 0.6
        case .adolescent: k = 0.85
        case .senior: k = 0.55
        default: k = 1
        }
        return k * (0.6 + 0.4 * pet.energy)
    }

    /// 탐험 중 무엇을 할지. false 면 보통 고양이 생각으로 (몹시 졸릴 때)
    func thinkExplore() -> Bool {
        guard let life = exLife else { begin(.idle, for: 1.5); return true }
        let now = s.now
        let p = pet
        if baby || stage.rawValue < Stage.social.rawValue { return false }
        // 갈 수 없는 칸(가상 가구·벽 둘레) 안에 서 있으면 먼저 빠져나옴 (0.13.44)
        if onPerch == nil, !s.room.nav.walkable(pos.x, pos.z), let c = s.room.nav.nearest(pos.x, pos.z, r: 15) {
            spot = s.room.nav.center(c)
            if exBegin(.wander) { return true }
        }
        // 가리킨 벌레를 쫓으려고 내려온 참
        if wantPrey >= 0 {
            let id = wantPrey
            wantPrey = -1
            if life.alive(id) != nil { startPrey(id, pointed: true); return true }
        }
        if let pc = onPerch {
            // 0.13.55: 높은 곳에 있어도 3m 안 땅 가까운 벌레가 보이면 뛰어내려 쫓음 (전엔 선반 위에서 곁의 벌레를 그냥 보고만 있었음)
            if !pc.window, let pr = life.prey.filter({ $0.state != .caught && simd_distance(exCur($0.p), pos) < 3 && exCur($0.p).y - (s.room.floorY ?? 0) < 0.6 }).randomElement(using: &Rng.g),
               Float.random(in: 0...1, using: &Rng.g) < 0.7 {
                wantPrey = pr.id
                let q = exCur(pr.p)
                jumpDown(toward: SIMD2<Float>(q.x, q.z))
                return true
            }
            // 수직으로: 지금 선 면 기준 곁의 더 높은 면으로 이어 뜀 (0.13.60 — 선반만이 아니라 가구 면 모두)
            let hops = perchHops(pc)
            if Float.random(in: 0...1, using: &Rng.g) < 0.55, let up = pickHop(hops.up), hopShelf(up) { return true }
            if Float.random(in: 0...1, using: &Rng.g) < 0.35, let dn = pickHop(hops.down), hopShelf(dn) { return true }
            perchGoal = pc
            if exBegin(.perch) {
                phase = 4
                // 0.13.45: 탐험 중엔 오래 머물지 않음 — 선반·가구 위 3~8초 둘러보고 이어 뛰거나 내려옴, 창턱만 길게(바깥 구경)
                until = now + Double.random(in: pc.window ? 12...30 : 3...8, using: &Rng.g)
            }
            return true
        }
        // 0.13.44: 졸려도 탐험 중엔 잠자리로 가서 자지 않음 (산책과 같음) — 기운이 없으면 걸음이 느리고 쉬는 틈이 길 뿐
        // 0.13.45: 할 일 고르기를 '앞에서부터 차례로 확률'에서 → 한 번에 무게로 고르기. 전엔 벌레가 둘레에 있으면 거의 늘 사냥(70%)이고
        // 나머지는 창가가 먼저 가져가, 고양이다운 '높은 곳 오르기'는 4% 남짓이라 거의 없었음. 고양이 탐험의 두 줄기 = 사냥 · 오르기
        let fy = s.room.floorY ?? pos.y
        // 0.13.55: 사냥할 벌레는 앞발이 닿는 높이(바닥 위 70cm 안)만 — 전엔 벽 높이 앉은 벌레도 골라, 그 밑에 앉아 8~16초씩 벽을 올려다봤음
        let near = life.prey.filter { $0.state != .caught && !preyIgnored($0.id) && simd_distance(exCur($0.p), pos) < 4.5 && exCur($0.p).y - (s.room.floorY ?? pos.y) < 0.7 && !preyBehindWall(exCur($0.p)) }
        let lively: Float = stage == .senior ? 0.55 : (stage == .adult || stage == .mature ? 0.8 : 0.95)
        let dUser = simd_distance(xz, SIMD2<Float>(s.userPos.x, s.userPos.z))
        // 오를 곳: 온실 선반(낮은 계단부터 — 높은 칸은 선반 위에서 이어 뜀)·가구 위(VR 은 저장한 가구와 맞는 면만). 한 번에 뛸 수 있는 높이, 6m 안
        let climbs = stage.rawValue >= Stage.juvenile.rawValue
            ? goodPerches.filter { !$0.lap && !$0.body && !$0.window && $0.center.y - fy > 0.2 && canClimb($0, fy) && simd_distance($0.center, pos) < 6 } : []
        let sills = s.room.perches.values.filter { $0.window && simd_distance($0.center, pos) < 6 && $0.center.y - fy <= jumpUpMax() }
        let e = min(1, p.energy * 3)
        var opts: [(w: Float, k: Int)] = [
            (near.isEmpty ? 0 : 0.42 * lively + 0.08 * e, 0),          // 사냥
            (climbs.isEmpty ? 0 : (0.5 + 0.2 * lively) * (0.5 + 0.5 * e), 1),     // 오르기 (0.13.63: 더 자주 — 바닥에서만 돌아다녔음)
            (0.10, 2),                                                   // 창가 구경
            (dUser > 3.2 ? 0.15 + 0.3 * p.bond : 0, 3),                  // 멀리 간 나를 따라옴
            (near.isEmpty ? 0.3 : 0, 4),                                 // 먼 벌레 쪽으로 (다른 방이면 문 앞에서 기다림)
            (0.25 + 0.1 * e, 5),                                         // 다른 곳 둘러보기 (0.13.60: 0.12 → 더 자주 — 돌아다니지 않았음)
            (p.energy < 0.25 ? 0.15 : 0.04, 6)                           // 잠깐 쉼
        ]
        if !sills.isEmpty { opts[2].w += 0.05 }
        var pickK = 6
        var roll = Float.random(in: 0...max(0.001, opts.reduce(0) { $0 + $1.w }), using: &Rng.g)
        for o in opts where o.w > 0 { if roll < o.w { pickK = o.k; break }; roll -= o.w }
        switch pickK {
        case 0:
            let pick = near.min { simd_distance(exCur($0.p), pos) * Float.random(in: 0.6...1.4, using: &Rng.g) < simd_distance(exCur($1.p), pos) * Float.random(in: 0.6...1.4, using: &Rng.g) }!
            startPrey(pick.id, pointed: false)
            return true
        case 1:
            // 가까운 것·낮은 것을 더 자주 (계단처럼 이어 오르게)
            // 0.13.60: 요즘(2분) 올랐던 곳은 뒤로 (같은 두 곳만 오가던 것), 고르는 데 흔들림을 넣어 늘 같은 순서가 아니게
            func cost(_ p: Perch) -> Float { (simd_distance(p.center, pos) + 1.0 * (p.center.y - fy)) * Float.random(in: 0.7...1.3, using: &Rng.g) + (recentlyOn(p) ? 4 : 0) }
            let sorted = climbs.map { ($0, cost($0)) }.sorted { $0.1 < $1.1 }.map { $0.0 }
            // 0.13.61: 길은 면 가운데가 아니라 내 쪽 가장자리까지로 봄 (큰 가구는 가운데가 걸을 수 있는 칸에서 1m 넘게 멀어 '못 감'이 됐음)
            for sh in sorted.prefix(5).shuffled(using: &Rng.g) where s.room.nav.path(from: xz, to: { let q = nearestOn(sh); return SIMD2<Float>(q.x, q.z) }()) != nil {
                onPerch = nil; perchAim = nil; perchGoal = sh
                begin(.perch)
                return true
            }
        case 2:
            // 창가: 창턱 의자에 오르거나 유리 앞 바닥에 앉아 바깥 구경
            if let sill = sills.randomElement(using: &Rng.g), Bool.random(using: &Rng.g),
               s.room.nav.path(from: xz, to: SIMD2<Float>(sill.center.x, sill.center.z)) != nil {
                onPerch = nil; perchAim = nil; perchGoal = sill
                begin(.perch)
                return true
            }
            if let w = exWorld, let f = w.fit, let env = w.env,
               let spot0 = env.gh.windowSpots.map({ (p: env.Q($0.p, 0), o: $0.out) }).filter({ simd_distance(f.toCurrent($0.p), pos) < 7 }).randomElement(using: &Rng.g) {
                let c = f.toCurrent(spot0.p)
                let out2 = env.map.ex * spot0.o.x + env.map.ez * spot0.o.y
                let o = f.toCurrent(spot0.p + SIMD3<Float>(out2.x, 0, out2.y) * 3 + SIMD3<Float>(0, 0.3, 0))
                if s.room.nav.path(from: xz, to: SIMD2<Float>(c.x, c.z)) != nil {
                    spot = SIMD2<Float>(c.x, c.z)
                    if exBegin(.watch) { watchOut = o }
                    return true
                }
                goExplore(c, why: .spot)
                return true
            }
        case 3:
            goExplore(SIMD3<Float>(s.userPos.x, fy, s.userPos.z), why: .user)
            return true
        case 4:
            if let far = life.prey.filter({ $0.state != .caught && !preyIgnored($0.id) }).min(by: { simd_distance(exCur($0.p), pos) < simd_distance(exCur($1.p), pos) }) {
                goExplore(exCur(far.p), why: .prey(far.id))
                return true
            }
        case 5:
            if let q = life.randomFloor(awayFrom: exSav(pos), min: 2.5) {
                goExplore(exCur(q), why: .spot)
                return true
            }
        default: break
        }
        // 0.13.72: 고른 일(오르기·창가·먼 벌레…)의 길이 없으면 그냥 쉬기로 떨어져, 막힌 구석에서 '쉬기 → 다시 고르기 → 또 쉬기'를 되풀이하며
        // 벽을 오래 바라봤음 → 쉬기를 고른 게 아니면 가까운 다른 바닥 자리(1.2m 넘게)로 옮겨 봄
        if pickK != 6, let q = life.randomFloor(awayFrom: exSav(pos), min: 1.2) {
            let c = exCur(q)
            if s.room.nav.path(from: xz, to: SIMD2<Float>(c.x, c.z)) != nil { spot = SIMD2<Float>(c.x, c.z); if exBegin(.wander) { return true } }
        }
        begin(.idle, for: p.energy < 0.25 ? Double.random(in: 1.5...3, using: &Rng.g) : Double.random(in: 0.6...1.5, using: &Rng.g))
        exFaceOpen()
        // 0.13.72: 트인 쪽으로 돌 참이면 앉는 몸짓을 하지 않음 — 몸짓(앉기)이 도는 걸 막아(anim.busy) 벽을 본 채 앉았다 일어서기만 되풀이했음
        if exFaceTo == nil { fidgetCat() }
        return true
    }

    /// 탐험 중 쉴 때 벽·가구 코앞(50cm 안이 막힘)을 보고 서 있지 않게 — 가장 트인 쪽(여덟 방향 중 2m 안에서 가장 멀리 갈 수 있는 쪽)으로 몸을 돌림 (0.13.45)
    private func exFaceOpen() {
        guard onPerch == nil else { return }
        exFaceTo = openDir(onPerch: false)
    }
    /// 트인 쪽 (0.13.63 — 바닥·가구 위 모두): 지금 보는 쪽이 50cm 안에서 막혀 있으면 8방향 중 가장 멀리 트인 쪽. 가구 위면 가장자리 너머
    /// (70cm 안의 걸을 수 없는 칸은 건너뜀) 바닥이 트인 쪽. 곁(3m 안)에 움직이는 벌레가 있으면 그쪽
    private func openDir(onPerch up: Bool) -> SIMD3<Float>? {
        let nav = s.room.nav
        guard nav.ready, !nav.open else { return nil }
        if up, let l = exLife, let pr = l.prey.filter({ $0.state != .caught && $0.state != .rest && simd_distance(exCur($0.p), pos) < 3 }).first {
            let p = exCur(pr.p); return SIMD3<Float>(p.x, pos.y, p.z)
        }
        func free(_ d: SIMD2<Float>) -> Float {
            var k: Float = 0.1
            if up { while k < 0.7 { let q = xz + d * k; if nav.walkable(q.x, q.y) { break }; k += 0.1 } }
            let k0 = k
            while k < 3.0 { let q = xz + d * k; if !nav.walkable(q.x, q.y) { break }; k += 0.1 }
            return k - k0
        }
        let f = SIMD2<Float>(fwd.x, fwd.z)
        // 0.13.72: 바닥에선 80cm 안이 막혀도 돎 (전엔 50cm — 60~80cm 앞 벽·기둥을 보고 서 있는 건 그대로였음)
        guard simd_length(f) > 0.1, free(simd_normalize(f)) < (up ? 1.0 : 0.8) else { return nil }
        var best: (d: SIMD2<Float>, k: Float)?
        for i in 0..<8 {
            let a = Float(i) * .pi / 4
            let d = SIMD2<Float>(sin(a), cos(a))
            let k = free(d)
            if best == nil || k > best!.k { best = (d, k) }
        }
        if let b = best, b.k > 0.6 { return SIMD3<Float>(pos.x + b.d.x, pos.y, pos.z + b.d.y) }
        return nil
    }

    /// 탐험 중 이동 빠르기: 1.5m 넘게 멀면 종종걸음 (기운 20% 밑이면 걸음). 탐험이 아니면 늘 걸음
    private func exFast(_ t: SIMD2<Float>) -> Int {
        guard s.explorePid == pid, !baby else { return 0 }
        // 0.13.55: 탐험은 활발하게 — 1m 넘으면 종종걸음, 3m 넘고 기운이 있으면 달림 (전엔 1.5m 넘어야 종종걸음이라 거의 천천히 걸었음)
        let d = simd_distance(t, xz)
        if d > 3 && pet.energy > 0.3 && stage != .senior { return 2 }
        return d > 1.0 && pet.energy > 0.15 ? 1 : 0
    }

    /// 그곳으로: 길이 있으면 걸어가고, 없으면(닫힌 문·안 보인 방) 그 앞에서 기다림
    private func goExplore(_ t: SIMD3<Float>, why: GateWhy) {
        let t2 = SIMD2<Float>(t.x, t.z)
        // 0.13.53: 걸어서 들어온 방이면 온 길(발자국)을 되짚어 나올 수 있음 — 전엔 길찾기 칸만 보고(멀리 있으면 문턱 둘레 스캔이 막힘으로 잡힘)
        // 문 앞에서 나를 기다렸고, 내가 문 바로 앞까지 와 스캔이 고쳐져야 나왔음. 걸음(travel)은 이미 되짚기를 하는데 이 판단만 안 했음
        if s.room.nav.path(from: xz, to: t2) != nil || canRetrace(to: t2) {
            switch why {
            case .user: begin(.come)
            case .prey(let id): startPrey(id, pointed: preyPointed)
            case .spot: spot = t2; begin(.wander)
            }
            return
        }
        guard let life = exLife,
              let g0 = life.gate(from: exSav(pos), to: exSav(t), kind: { [weak self] q in
                  guard let self else { return 2 }
                  let c = self.exCur(q)
                  let nav = self.s.room.nav
                  if nav.walkable(c.x, c.z, body: false) { return 0 }
                  guard let i = nav.index(c.x, c.z) else { return 1 }
                  return nav.seen[i] == 0 ? 1 : 2
              }) else { begin(.idle, for: Double.random(in: 2...5, using: &Rng.g)); fidgetCat(); return }
        gateStand = exCur(g0.stand)
        gateToward = exCur(g0.toward)
        // 0.13.81: 문 앞 기다리기는 막힌 곳 곁(1.2m 안)에 정말 닫힌 문이 있을 때만. 전엔 길이 없기만 하면 막힌 자리 앞에서 기다려,
        // 문이 없는 주방 안쪽 벽·통유리 벽 앞에서도 앉아 '문 열어 달라'고 울었음 → 문이 없으면 그곳은 못 가는 곳으로 치고 다른 일
        let gs2 = SIMD2<Float>(gateStand.x, gateStand.z)
        guard let door = (s.room.nav.mask?.closedDoors ?? []).map({ d -> (c: SIMD2<Float>, n: SIMD2<Float>, dd: Float) in
            let al = max(0, min(d.len, simd_dot(gs2 - d.a, d.dir)))
            let q = d.a + d.dir * al
            return (d.a + d.dir * (d.len / 2), d.nrm, simd_distance(gs2, q))
        }).min(by: { $0.dd < $1.dd }), door.dd < 1.2 else {
            if case .prey(let id) = why { preyIgnore[id] = s.now + 60 }
            dbg("길 없음 · 문 없음 — 다른 일")
            begin(.idle, for: Double.random(in: 0.8...1.6, using: &Rng.g)); fidgetCat(); return
        }
        gateDoorC = door.c; gateDoorN = door.n; gateOpenSeenAt = 0
        gateTarget = t
        gateWhy = why
        guard exBegin(.gate) else { return }
        dbg("문 앞 기다림: 길 없음")
        // 0.13.46: 문 앞에서 기다리는 건 15~30초까지 — 그 뒤엔 다른 일을 찾음 (옆방에서 나오다 길이 막혀 내가 갈 때까지 1분 넘게 서 있었음)
        until = s.now + Double.random(in: 15...30, using: &Rng.g)
    }

    /// 이번에 덮칠 거리 (앞발 끝 ~ 벌레): 15cm ~ 최대 덮치기 사이 아무 데 — 가까이 붙어 짧게 / 멀리서 길게 (0.13.45)
    private func newLaunch() { preyLaunch = Float.random(in: 0.15...(0.55 * g + 0.1), using: &Rng.g) }
    private func startPrey(_ id: Int, pointed: Bool) {
        preyId = id
        preyPointed = pointed
        preyStrikes = 0
        newLaunch()
        preyRush = Float.random(in: 0...1, using: &Rng.g) < 0.5
        preyBestD = 99; preyProgAt = s.now; preyStartAt = s.now; preyMark = xz
        // begin 이 '요즘 자꾸 막힌 일'이라 쉬기로 바꿨으면 그 쉬기에 사냥 시간을 덮어쓰지 않음 (0.13.42: 40~80초 멈춰 있었음)
        guard exBegin(.prey) else { return }
        until = s.now + Double.random(in: 40...80, using: &Rng.g)
        anim.overlay("ear_perk")
    }
    /// 탐험에서 일을 시작 — 실제로 그 일이 시작됐는지 (막힌 일이라 쉬기로 바뀌었으면 false)
    private func exBegin(_ a: Act) -> Bool {
        begin(a)
        return act == a
    }

    /// 지금 올라선 면에서 이어 뛸 수 있는 면 (0.13.60 — 모든 팸, 현실·가상 모두): 높이는 '지금 선 면' 기준.
    /// 위로: 지금 면보다 12cm ~ 한 번에 뛰는 높이(jumpUpMax) 더 높은 면, 아래로: 12cm ~ 뛰어내릴 수 있는 높이 낮은 면(바닥에서 15cm 넘는 면).
    /// 가로로는 지금 자리에서 그 면 가장자리까지 뛸 수 있는 거리(고양이 0.9 × 크기 + 15cm, 강아지 0.5 × 크기 + 15cm) 안, 벽 너머는 뺌.
    /// 전엔 바닥 기준 한 번에 뛰는 높이 안의 면만 골라, 1m 뛰는 고양이는 몇 번을 거쳐도 바닥에서 1m 안만 올랐고
    /// 이어 뛰기는 탐험 온실 선반끼리만 됐음 (탁자 위에서 곁의 더 높은 선반·찬장 위로 가지 않았음)
    private func perchHops(_ pc: Perch) -> (up: [Perch], down: [Perch]) {
        let fy = s.room.floorY ?? pos.y
        let reachH: Float = (cat ? 0.9 : 0.5) * g + 0.15
        let downMax = jumpDownMax()
        var up: [Perch] = [], down: [Perch] = []
        for p in goodPerches where !p.lap && !p.body {
            let dy = p.center.y - pc.center.y
            guard abs(dy) > 0.12 else { continue }
            let q = nearestOn(p)
            guard simd_distance(SIMD2<Float>(q.x, q.z), xz) < reachH else { continue }
            if jumpBlocked(pos, q) { continue }     // 0.13.72: 벽 + 사이의 높은 가구(기둥)
            if dy > 0 { if dy <= jumpUpMax() { up.append(p) } }
            else if -dy <= downMax && p.center.y - fy > 0.15 { down.append(p) }
        }
        return (up, down)
    }
    /// 뛰어내릴 수 있는 높이 (바닥이든 아래 면이든 같은 기준)
    private func jumpDownMax() -> Float {
        // 0.14.38: 고양이는 뛰어오르는 높이(catLeap)에 맞춰 — 내려오기는 오르기보다 쉬워 1.5배 + 12cm, 전 한도(크기 × 1.1 + 25cm)는 넘지 않음
        if cat { return min(1.1 * g + 0.25, 0.12 + 1.5 * jumpUpMax()) }
        return 0.62 * g + 0.25
    }
    /// 면 위에서 내 자리에 가장 가까운 점
    private func nearestOn(_ p: Perch) -> SIMD3<Float> {
        let d = pos - p.center
        let lx = max(-p.half.x, min(p.half.x, simd_dot(d, p.ax))), lz = max(-p.half.y, min(p.half.y, simd_dot(d, p.az)))
        return p.center + p.ax * lx + p.az * lz
    }
    /// 둘 중 고르기: 요즘(2분) 가 본 면은 덜, 높은 곳은 더(고양이)
    private func pickHop(_ list: [Perch]) -> Perch? {
        guard !list.isEmpty else { return nil }
        let w = list.map { p -> Float in (recentlyOn(p) ? 0.25 : 1) * (cat ? 1 + max(0, p.center.y - pos.y) : 1) }
        var r = Float.random(in: 0...w.reduce(0, +), using: &Rng.g)
        for (i, x) in w.enumerated() { r -= x; if r <= 0 { return list[i] } }
        return list.last
    }
    /// 요즘(2분 안) 올라 있던 면인지 — 같은 두 곳만 오가지 않게 (0.13.60)
    func recentlyOn(_ p: Perch) -> Bool {
        perchVisits.contains { s.now - $0.at < 120 && simd_distance($0.c, p.center) < 0.35 }
    }

    /// 지금 면에서 다른 면으로 이어 뜀 (위·아래 모두). 디딜 자리(네 발 밑 실제 면)가 없으면 안 뜀
    @discardableResult
    private func hopShelf(_ to: Perch) -> Bool {
        var q = nearestOn(to)
        if to.stair > 0 {
            q = to.center                    // 계단 칸 가운데 (0.13.83)
        } else if to.shelf {
            let d = pos - to.center
            let m = max(0, to.half.x - 0.13 * g)
            let lx = max(-m, min(m, simd_dot(d, to.ax)))
            q = to.center + to.ax * lx
        } else {
            // 가장자리에서 몸 길이 반 + 6cm 안쪽
            let c2 = SIMD2<Float>(to.center.x, to.center.z), q2 = SIMD2<Float>(q.x, q.z)
            let l = simd_distance(c2, q2)
            if l > 1e-3 { let k = min(l, 0.13 * g + 0.06); let n = q2 + (c2 - q2) / l * k; q.x = n.x; q.z = n.y }
            q.y = to.center.y
            let over = Dog.perchWayOn && (onPerch?.stair ?? 0) > 0
            guard let w = landing(to, near: q, over: over) else {
                if over, landing(to, near: q) != nil { return false }        // 자리는 있는데 누운 팸을 넘어야 함 — 되돌아 내려감
                badPerches.append((to.center, s.now + 120)); return false
            }
            q = w
        }
        // 0.13.90: 물건 면 → 같은 물건의 다른 면(캣타워 발판끼리): 정의서 공통 단계 '이어 뛰기'(Fit.planHop) — 지금 발판 위 뛸 자리와 더 띄울 높이를
        // 뛰는 길이 다른 발판·기둥을 뚫지 않게 골라, 그 자리로 걸어간 뒤 뜀
        var hop: (takeoff: SIMD3<Float>, rim: Float)?
        if to.prop && to.stair == 0, let cur = onPerch, cur.prop && cur.stair == 0 {
            q = to.center
            if others.contains(where: { simd_distance($0.pos, q) < 0.16 * $0.size + 0.14 * g }) { return false }
            let rect = Fit.Rect(c: SIMD2<Float>(cur.center.x, cur.center.z), ax: simd_normalize(SIMD2<Float>(cur.ax.x, cur.ax.z)), az: simd_normalize(SIMD2<Float>(cur.az.x, cur.az.z)), half: cur.half, y: cur.center.y)
            guard let h = Fit.planHop(petBody, items: propItems(), from: rect, land: q) else { return false }      // 이 두 발판 사이는 못 뜀 (다른 발판을 거쳐 감)
            hop = h
        }
        if jumpBlocked(pos, q) { return false }   // 벽 너머·사이의 높은 가구(기둥) 너머로는 안 뜀 (0.13.46, 0.13.72)
        let prev = onPerch
        hopFrom = prev
        fromP = pos
        toP = q
        onPerch = nil
        perchAim = nil
        perchGoal = to
        begin(.perch)
        guard act == .perch else { onPerch = prev; return false }       // 쉬기로 바뀌었으면 지금 면 그대로
        phase = 9
        if Dog.freeUse, hop == nil, (prev?.stair ?? 0) > 0 || to.stair > 0, abs(toP.y - fromP.y) > 0.2 {
            plannedRim = Fit.hopRim(petBody, from: fromP, to: toP, items: propItems()) ?? 0      // 0.14.89 한 칸을 건너뛸 때 그 칸을 넘는 높이
        }
        if let h = hop {
            plannedRim = h.rim
            edgeP = SIMD3<Float>(h.takeoff.x, pos.y, h.takeoff.z)
            phase = 12
        }
        actT = 0
        return true
    }

    /// 매 화면 (탐험하는 고양이): 가리키기 받기 · 창턱 채터링
    func exploreTick(_ dt: Float) {
        pet.love = min(1, pet.love + dt * 0.0008)         // 0.13.99: 함께 나간 탐험도 산책과 같은 빠르기로 사랑이 참
        guard let life = exLife else { return }
        let now = s.now
        // 가리킨 벌레: 이름을 듣고(나를 본 뒤) 8초 안이거나 곁(1.8m)에 있을 때만 알아챔
        if let pt = life.pointed, now - pt.at < 0.4, life.alive(pt.id) != nil,
           now - nameHeardAt < 15 || simd_distance(pos, s.userPos) < 3,
           ([.idle, .wander, .watch, .ask, .gate, .come, .perch, .prey] as [Act]).contains(act), !(act == .perch && phase != 4 && phase != 8) {
            life.clearPointed()
            let keen = 0.8 + 0.2 * pet.bond            // 0.13.60: 0.55~0.9 → 0.8~1 (불러서 가리켜도 반응이 드물었음)
            if pet.energy > 0.1 && Float.random(in: 0...1, using: &Rng.g) < keen && !(act == .prey && preyId == pt.id) {
                if onPerch != nil {
                    wantPrey = pt.id
                    if let pr = life.alive(pt.id) { let c = exCur(pr.p); jumpDown(toward: SIMD2<Float>(c.x, c.z)) }
                } else { startPrey(pt.id, pointed: true) }
            } else {
                // 쳐다보기만 하고 하던 일로
                anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "blink_slow")
            }
        }
        // 0.13.60: 스스로 알아채기 — 쉬거나 돌아다니는 중 곁(2.5m)의 앞발 닿는 높이 벌레가 움직이면(날거나 뜀) 그쪽으로 사냥.
        // 전엔 할 일을 다 마치고 다음 할 일을 고를 때만 벌레를 봐서, 바로 앞에서 벌레가 날아도 하던 일(쉬기·걷기)을 끝까지 했음
        if now > exNoticeAt, onPerch == nil, ([.idle, .wander, .watch] as [Act]).contains(act), pet.energy > 0.12 {
            exNoticeAt = now + 0.6
            let fy = s.room.floorY ?? pos.y
            if let pr = life.prey.filter({ $0.state != .caught && !preyIgnored($0.id) && simd_distance(exCur($0.p), pos) < ($0.state == .rest ? 1.6 : 2.6) && exCur($0.p).y - fy < 0.7 && !preyBehindWall(exCur($0.p)) })
                .min(by: { simd_distance(exCur($0.p), pos) < simd_distance(exCur($1.p), pos) }),
               Float.random(in: 0...1, using: &Rng.g) < 0.45 + 0.35 * min(1, pet.energy * 2) {     // 0.13.61: 눈앞 벌레를 자주 무시했음 → 더 자주
                startPrey(pr.id, pointed: false)
                return
            }
        }
        // 쉬는 동안 벽·가구 코앞을 보고 있으면 트인 쪽으로 돎 (0.13.45 — 내려오거나 걸어와 멈춘 그 방향 그대로 벽을 멍하니 봤음)
        if act == .idle {
            if !exIdleSeen { exIdleSeen = true; exFaceOpen() }
            if let t = exFaceTo, !anim.busy, face(t, dt, rate: 3) { exFaceTo = nil }
        } else { exIdleSeen = false; exFaceTo = nil }
        // 0.13.63 채터링: 바닥이든 가구 위든, 쉬거나 둘러보는 중 곁(2.5m)에서 벌레가 날거나 뛰는데 앞발이 닿지 않는(높거나 멀리 있는) 동안
        // 이빨을 딱딱거리며 짹짹 (실제 고양이가 창밖 새·날벌레를 볼 때). 전엔 창턱·높은 벌레 사냥 때만 해서 거의 들을 수 없었음
        if (act == .idle || act == .watch || (act == .perch && (phase == 4 || phase == 8))), now > exploreVoiceAt, !anim.busy,
           let pr = life.prey.first(where: { $0.state == .fly || $0.state == .hop }),
           simd_distance(exCur(pr.p), pos) < 2.5 {
            exploreVoiceAt = now + Double.random(in: 4...9, using: &Rng.g)
            if Float.random(in: 0...1, using: &Rng.g) < 0.55 { anim.overlay("chatter"); say("chirp", gain: -16) }
        }
        // 창턱 위: 바깥 참새·나무를 보며 채터링
        if act == .perch && phase == 4, let pc = onPerch, pc.window, now > exploreVoiceAt {
            exploreVoiceAt = now + Double.random(in: 4...10, using: &Rng.g)
            if Float.random(in: 0...1, using: &Rng.g) < 0.55 { anim.overlay("chatter"); say("chirp", gain: -16) }
            else { anim.overlay(Bool.random(using: &Rng.g) ? "look_l" : "look_r") }
        }
    }

    /// 탐험 중 바라볼 곳
    func exploreLook() -> SIMD3<Float>? {
        guard s.explorePid == pid else { return nil }
        if act == .prey, let pr = exLife?.alive(preyId) { return exCur(pr.p) }
        if act == .gate { return s.now < gateLookUserUntil ? s.userPos : gateToward + SIMD3<Float>(0, 0.3, 0) }
        if act == .watch, phase == 1, let o = watchOut { return birdNear(o) ?? o }
        if act == .perch, let pc = onPerch, pc.window {
            let out = pos - pc.az * 3 + SIMD3<Float>(0, 0.3, 0)       // 창턱 az = 벽에서 안쪽 → 반대가 바깥
            return birdNear(out) ?? out
        }
        return nil
    }
    private func birdNear(_ o: SIMD3<Float>) -> SIMD3<Float>? {
        guard let w = exWorld, let f = w.fit, let env = w.env else { return nil }
        return env.gh.birds.map { f.toCurrent($0.p) + SIMD3<Float>(0, 0.05, 0) }.filter { simd_distance($0, o) < 3.5 && simd_distance($0, pos) < 7 }.min { simd_distance($0, pos) < simd_distance($1, pos) }
    }

    /// 사냥: 다가감(가까우면 살금살금) → 몸을 낮추고 엉덩이 씰룩 → 덮치기·톡톡·뒷발로 서서 낚아채기. 높이 날면 아래에서 올려다보며 기다림.
    /// 앞발이 닿으면 잡힐 수도(솜씨·벌레 상태만큼), 놓치면 벌레가 달아나고 다시 노림. 여러 번 놓치면 그만둠
    func preyStep(_ dt: Float) {
        let now = s.now
        guard let life = exLife, let pr = life.alive(preyId), now < until, pet.energy > 0.06 else {
            stalking = false; anim.stop(); begin(.idle, for: Double.random(in: 1.5...4, using: &Rng.g)); return
        }
        let fy = s.room.floorY ?? pos.y
        let tp = exCur(pr.p)
        let t2 = SIMD2<Float>(tp.x, tp.z)
        let d = simd_distance(xz, t2)
        let h = tp.y - fy
        let reach: Float = 0.16 + 0.12 * g
        let upMax = 0.62 * g + 0.15                   // 뒷발로 서서 닿는 높이
        let canSwatUp = stage.rawValue >= Stage.juvenile.rawValue && stage != .senior
        // 0.13.45 덮치기 규칙 (사용자: 30cm 뛰는 듯한데 5cm 앞에 떨어지고, 늘 다가감→웅크림→짧게 덮침→놓침만 되풀이):
        // · 덮치기는 앞발(몸 앞 18cm × 크기)이 벌레에 닿는 거리만큼 실제로 나감 — 몸 길이 2배 남짓(최대 55cm × 크기 + 10cm)까지.
        //   그래서 다가가는 것은 덮칠 거리(이번엔 launch: 15cm~최대 사이 아무 데)까지만, 바로 앞까지 가서 웅크리지 않음
        // · 판정은 내려앉는 때(.56초)에, 나간 뒤의 자리에서
        // · 늘 같지 않게: 살금살금 다가가기 / 곧장 달려들기(30%) · 웅크려 엉덩이 흔들기 길이 0.2~0.9초, 가끔(움직이는 벌레) 없이 바로 ·
        //   놓치면 벌레가 덮칠 거리 안이면 곧바로 한 번 더(55%), 바로 앞이면 앞발로 톡
        // 0.13.61: 나아가지 않으면 그만둠 — 8초 넘게 5cm 도 더 다가가지 못하거나(벽·가구에 반쯤 묻힌 벌레, 갈 수 없는 곳), 한 벌레에 30초 넘게 매달리면
        // 다른 일로 (그 벌레는 45초 동안 다시 안 고름). 전엔 40~80초 동안 그 자리에서 벌레만 바라보며 서 있었고 불러야 움직였음
        if d < preyBestD - 0.05 { preyBestD = d; preyProgAt = now }
        // 0.13.89: 쫓아 움직이고 있으면(5cm 넘게 옮김) 나아감 — 전엔 '벌레와 가장 가까웠던 거리'만 봐서, 날아다니는 벌레를 거실 한가운데서
        // 잘 따라가도 거리가 줄지 않으면 4~8초 만에 '다가가지 못함'으로 관뒀음
        if simd_distance(xz, preyMark) > 0.05 { preyMark = xz; preyProgAt = now }
        // 0.13.81: '다가가지 못함'은 다가가는 중(0)에만 셈 — 전엔 웅크려 노리기·놓친 뒤 다시 노리기·높은 벌레 올려다보기(벌레 곁 30cm)도
        // 8초 지나면 '다가가지 못해 관둠'이 돼, 코앞 벌레를 한참 보다 갑자기 돌아섰고 그 벌레는 45초 동안 무시해 눈앞에 있어도 지나쳤음
        if phase != 0 { preyProgAt = now }
        // 0.13.88: 다가가지 못함은 4초(벽·유리 너머가 되면 1.5초)에 — 전엔 8초라 서서 한참 보다 관두는 일이 잦고 길었음
        let stuckLimit: Double = preyBehindWall(tp) ? 1.5 : 4
        if (now - preyProgAt > stuckLimit && phase == 0) || now - preyStartAt > 30 {
            preyIgnore[preyId] = now + 45
            preyIgnore = preyIgnore.filter { $0.value > now }
            stalking = false; anim.stop()
            dbg("벌레에 다가가지 못해 관둠")
            // 곁(2m 안)에 닿을 수 있는 다른 벌레가 있으면 그쪽으로 고개를 돌려 곧 노림 (눈앞 벌레를 못 본 척 지나가지 않게)
            let fy0 = s.room.floorY ?? pos.y
            if let other = life.prey.filter({ $0.id != preyId && $0.state != .caught && !preyIgnored($0.id) && simd_distance(exCur($0.p), pos) < 2 && exCur($0.p).y - fy0 < 0.7 && !preyBehindWall(exCur($0.p)) })
                .min(by: { simd_distance(exCur($0.p), pos) < simd_distance(exCur($1.p), pos) }), Float.random(in: 0...1, using: &Rng.g) < 0.7 {
                startPrey(other.id, pointed: false)
                return
            }
            // 0.13.80: 그만둘 땐 휙 돌아서지 않고 관심을 거두는 몸짓(앉아 핥기·두리번 등) 뒤에 — 전엔 한참 보다 아무 변화 없이 곧장 돌아섰음
            begin(.idle, for: Double.random(in: 1.2...2.2, using: &Rng.g)); fidgetCat()
            return
        }
        let pawAhead: Float = 0.18 * g
        let pounceMax: Float = 0.55 * g + 0.1
        let low = h <= (canSwatUp ? upMax : 0.22 * g + 0.1)
        let ground = h < 0.24 * g + 0.08
        switch phase {
        case 0:
            stalking = !preyRush && d < 0.8 && (pr.state == .rest || !pr.kind.flies)      // 0.13.55: 살금살금은 80cm 안에서만 (전엔 1.2m 부터 기어 대부분을 기어다녔음)
            let launchD = pawAhead + preyLaunch
            if !low && d < reach + 0.12 { stopMoving(); phase = 3; actT = 0; return }
            if low && (d < launchD || d < reach + 0.05) {
                stopMoving()
                phase = 1; actT = 0
                preyWiggle = (preyRush || pr.state != .rest) && Float.random(in: 0...1, using: &Rng.g) < 0.5 ? 0 : Float.random(in: 0.2...0.9, using: &Rng.g)
                return
            }
            var to = t2 - simd_normalize(t2 - xz + SIMD2<Float>(1e-4, 0)) * min(launchD, max(reach, d - 0.05))
            if !s.room.nav.walkable(to.x, to.y), let c = s.room.nav.nearest(to.x, to.y, r: 5) { to = s.room.nav.center(c) }
            // 0.13.80: 갈 수 있는 가장 가까운 자리에서도 덮칠 거리가 안 되면(닫힌 문 너머·가구 속 벌레) 그 자리까지 가서 멍하니 서 있지 않음 —
            // 문 너머면 문 앞에서 나를 부르고(gate), 아니면 그 벌레는 한동안 두고 다른 일로. 전엔 문 앞까지 가서 8초 동안 벌레 쪽만 보고 서 있다
            // 갑자기 돌아섰음 (테스트 표시 'prey 0 · 길 0 · 문 … 너머 못 봄')
            if low && simd_distance(to, t2) > launchD + pounceMax * 0.5 + 0.1 && simd_distance(xz, to) < 0.25 {
                stalking = false
                preyIgnore[preyId] = now + 45
                if s.room.nav.path(from: xz, to: t2) == nil && !canRetrace(to: t2) {
                    dbg("벌레에 닿을 수 없음 → 문 앞으로")
                    goExplore(SIMD3<Float>(tp.x, fy, tp.z), why: .prey(preyId))
                } else {
                    dbg("벌레에 닿을 수 없음 → 다른 일")
                    begin(.idle, for: Double.random(in: 0.8...1.6, using: &Rng.g))
                }
                return
            }
            // 멀면 종종걸음·달리기로, 1.2m 안은 살금살금 (곧장 달려들 땐 끝까지 종종걸음)
            let lowE = pet.energy < 0.2
            let fast = d > 1.2 ? (pr.kind.flies && pr.state == .fly && d > 1.8 && !lowE ? 2 : (lowE ? 0 : 1)) : (preyRush && !lowE ? 1 : 0)
            if travel(dt, to: to, reach: 0.08, fast: fast) == -1 {
                stalking = false
                if s.room.nav.path(from: xz, to: to) == nil { goExplore(SIMD3<Float>(tp.x, fy, tp.z), why: .prey(preyId)) }
                else { begin(.idle, for: 1.5) }
            }
        case 1:
            stalking = true                       // 웅크려 노리는 동안은 낮게 숨죽임 (벌레가 덜 놀람 — 전엔 웅크린 채 '걸어 다가오는 고양이'로 쳐 자주 날아갔음)
            if d > pawAhead + pounceMax + 0.2 { stalking = false; phase = 0; anim.stop(); return }
            if !low { anim.stop(); phase = 3; actT = 0; return }
            if !face(tp, dt, rate: 4) { return }
            if preyWiggle > 0 && anim.current != "bow_wiggle" && !anim.busy { anim.hold("bow_wiggle") }
            if actT > preyWiggle { phase = 2 }
        case 2:
            // 0.13.60: 덮치는 동안(뛰어 앞발이 닿을 때까지 0.3~0.6초)은 '살금살금'으로 침 — 전엔 덮치기 시작에 살금살금을 풀어,
            // 빠르게 다가오는 고양이로 보고 벌레가 앞발이 닿기 전에 열에 일곱은 먼저 날아가거나 뛰어 달아나 거의 잡지 못했음
            stalking = true
            preyProgAt = now                      // 덮치기도 나아감으로 침
            anim.stop()
            if !ground && canSwatUp && d < reach + 0.1 { preyClip = "swat_up" }
            else if d < reach && ground && Float.random(in: 0...1, using: &Rng.g) < 0.6 { preyClip = "bat" }
            else {
                preyClip = "pounce"
                pounceDist = min(max(0, d - pawAhead), pounceMax)
                pounceDir = t2 - xz
            }
            anim.play(preyClip, then: standName)
            preyStrikeAt = now + (preyClip == "pounce" ? 0.56 : 0.28) / Double(max(0.3, anim.rate))
            pet.energy = max(0, pet.energy - 0.01)
            phase = 4
        case 4:
            guard now > preyStrikeAt else { return }
            // 앞발 끝: 벌레 쪽으로 동작이 닿는 만큼 (뒷발로 서서 뻗기 30cm 남짓 · 톡톡 25cm · 덮치기는 몸이 나간 뒤 몸 앞 18cm 남짓)
            // 0.13.55: 앞발 높이 = 벌레 높이까지(덮치기·톡톡은 몸을 세워 15cm × 크기 남짓) — 전엔 늘 바닥 3cm 로 재서, 풀잎·꽃·화분에 앉은
            // 벌레(바닥 위 20~40cm)는 앞발이 바로 밑에 닿아도 '빗나감'이라 한 번도 잡지 못했음
            let pawY: Float = preyClip == "swat_up" ? min(h, upMax) : min(max(0.03, h), 0.15 * g + 0.06)
            let reachPaw: Float = preyClip == "swat_up" ? 0.3 * g + 0.05 : (preyClip == "bat" ? 0.25 * g + 0.05 : pawAhead + 0.03)
            let toward = d > 1e-3 ? (t2 - xz) / d : SIMD2<Float>(fwd.x, fwd.z)
            let pd2 = xz + toward * min(d, reachPaw)
            let paw = SIMD3<Float>(pd2.x, fy + pawY, pd2.y)
            let caught = life.strike(preyId, paw: exSav(paw), reach: 0.12 + 0.06 * g, skill: preySkill) { [weak self] n, q, gn in
                guard let self, let w = self.exWorld else { return }
                ExploreSound.play(n, in: w.root, at: q, gain: gn)
            }
            if caught {
                var p = pet
                p.fun = min(1, p.fun + 0.15)
                p.energy = max(0, p.energy - 0.02)
                if preyPointed { p.bond = min(1, p.bond + 0.03); p.love = min(1, p.love + 0.04) }
                pet = p
                stalking = false
                begin(.idle, for: Double.random(in: 2.5...5, using: &Rng.g))
                // 잡은 뒤: 앉아 앞발을 핥거나 꼬리를 세우고 나를 돌아봄 (늘 같지 않게)
                switch Int.random(in: 0..<3, using: &Rng.g) {
                case 0: if anim.posture == "sit" { anim.play("groom_face", then: "sit") } else { anim.setPosture("sit") }
                case 1: if anim.posture == "stand" { anim.play("look_back", then: "stand") } else { anim.overlay("look_l") }
                default: say("trill", gain: -16, head: "meow")
                }
                return
            }
            stalking = false
            preyStrikes += 1
            if preyStrikes >= Int.random(in: 4...7, using: &Rng.g) { stalking = false; begin(.idle, for: 2); if Bool.random(using: &Rng.g) { fidgetCat() }; return }
            newLaunch()
            preyRush = Float.random(in: 0...1, using: &Rng.g) < 0.5
            phase = 5; actT = 0
            preyWiggle = Float.random(in: 0.15...0.4, using: &Rng.g)
            preyAgain = Float.random(in: 0...1, using: &Rng.g) < 0.55
        case 5:
            // 놓침: 벌레가 덮칠 거리 안이면 곧바로 한 번 더(55%), 아니면 잠깐 두리번 → 다시 노림
            guard !anim.busy, actT > preyWiggle else { return }
            if preyAgain && low && d < pawAhead + pounceMax && d > reach * 0.5 && actT < preyWiggle + 1.5 {
                if face(tp, dt, rate: 5) { phase = 2 }
                return
            }
            if actT > preyWiggle + 0.45 { phase = 0 }
        default:
            // 높이 있음: 아래에서 올려다보며 꼬리 휘휘, 가끔 채터링 — 내려오면 낚아챔, 멀어지면 따라감
            stalking = false
            if d > reach + 0.6 { if anim.posture == "hind" { anim.setPosture(standName) }; phase = 0; return }
            if h <= (canSwatUp ? upMax : 0.22 * g + 0.1) && d < reach + 0.2 { if anim.posture == "hind" { anim.setPosture(standName) }; phase = 1; actT = 0; return }
            if !face(tp, dt, rate: 3) { return }
            // 0.13.80: 앞발이 닿을 듯 말 듯(닿는 높이 위 40cm 안) 곁에서 날고 있는 벌레엔 — 어리고 기운 있을수록 자주 — 뒷발로 일어서서 지켜보다,
            // 내려오면 그대로 앞발로 침(위 1 → 2 의 swat_up). 늘 그러지 않음: 그 밖(쉬는 벌레·더 높음·기운 없음·늙음)은 앉아 올려다보며 채터링.
            // 전엔 위에 있는 벌레엔 늘 앉아 올려다보기만 해, 일어설 줄 아는데도 나는 벌레 앞에서 한 번도 일어서지 않았음
            if actT < 0.05 {
                let keen: Float = (stage == .senior ? 0.1 : (stage == .adult || stage == .mature ? 0.35 : 0.55)) * min(1, pet.energy * 2.5)
                preyRear = canSwatUp && age > 150 && pr.state != .rest && h < upMax + 0.4 && d < reach + 0.4 && Float.random(in: 0...1, using: &Rng.g) < keen
            }
            if preyRear {
                if anim.posture != "hind" && !anim.busy { anim.setPosture("hind") }
                if actT > 3.0 { anim.setPosture(standName); begin(.idle, for: 1.0) }
                return
            }
            if anim.posture != "sit" && !anim.busy && actT > 0.6 { anim.setPosture("sit") }
            if now > exploreVoiceAt { exploreVoiceAt = now + Double.random(in: 3...7, using: &Rng.g); if Float.random(in: 0...1, using: &Rng.g) < 0.5 { anim.overlay("chatter"); say("chirp", gain: -18) } }
            if actT > 3.5 { begin(.idle, for: 0.8) }                              // 0.13.55: 높은 벌레는 잠깐만 올려다봄 (전엔 8~16초)
        }
    }

    /// 문 앞 기다리기: 갈 수 없는 곳 앞(30cm)에 앉아 그쪽을 보고, 몇 초마다 나를 돌아보며 야옹(와서 열어 달라는 듯).
    /// 1.2초마다 길을 다시 찾아 길이 생기면(문이 열려 그쪽이 보임) 하려던 일로. 오래 안 열리면 그만둠
    func gateStep(_ dt: Float) {
        let now = s.now
        if now > until { begin(.idle, for: 2); return }
        switch phase {
        case 0:
            let r = travel(dt, to: SIMD2<Float>(gateStand.x, gateStand.z), reach: 0.15, fast: exFast(SIMD2<Float>(gateStand.x, gateStand.z)))
            if r == -1 { begin(.idle, for: 2); return }
            if r == 1 { phase = 1; actT = 0; gateNextAsk = now + Double.random(in: 1.0...2.5, using: &Rng.g) }
        case 1:
            if !face(gateToward, dt, rate: 3) && actT < 3 { return }
            anim.setPosture("sit")
            phase = 2
            // 0.13.80: 문 앞 신호 — 앉자마자(1초 남짓) 나를 보고 또렷이 야옹, 3.5~5.5초 간격으로 2~3번. 전엔 4.5~9초마다 75% 로 작게(−15)만,
            // 그것도 내가 1.2m 넘게 떨어졌을 때만 울어, 문 앞에 가만히 서 있는 것처럼만 보였음(사냥감을 보는지·막혀서인지·쉬는지 알 수 없음)
            gateAsks = 0; gateAskMax = Int.random(in: 2...3, using: &Rng.g); gateComing = false
            gateUserD0 = simd_distance(SIMD2<Float>(s.userPos.x, s.userPos.z), xz)
            gateNextAsk = now + Double.random(in: 0.8...1.5, using: &Rng.g)
            until = now + 40
        case 3:
            // 나를 돌아보기 (등 뒤에 있으면 몸을 돌려) → 앉아 부름
            if !face(s.userPos, dt, rate: 3) && actT < 3 { return }
            anim.setPosture("sit")
            phase = 2
            gateNextAsk = now
        default:
            if now > gateCheckAt {
                gateCheckAt = now + 1.2
                let gt = SIMD2<Float>(gateTarget.x, gateTarget.z)
                if s.room.nav.path(from: xz, to: gt) != nil || canRetrace(to: gt) {
                    // 열렸음: 일어나 하려던 일로
                    anim.overlay("ear_perk")
                    dbg("문 앞: 열려서 들어감")
                    switch gateWhy {
                    case .prey(let id): if exLife?.alive(id) != nil { startPrey(id, pointed: preyPointed) } else { spot = SIMD2<Float>(gateTarget.x, gateTarget.z); begin(.wander) }
                    case .user: begin(.come)
                    case .spot: spot = SIMD2<Float>(gateTarget.x, gateTarget.z); begin(.wander)
                    }
                    return
                }
                // 0.13.81: 기다리던 문이 열렸는데(닫힌 문 목록에서 빠짐) 하려던 곳으로는 여전히 길이 없음 — 문 너머(문 가운데에서 내 반대쪽 70cm)로
                // 들어가 보고, 그것도 못 가면 다른 일. 전엔 문을 열어 줘도 그 목표 길만 보며 20~30초를 그 자리에 앉아 있었음
                let stillClosed = (s.room.nav.mask?.closedDoors ?? []).contains { simd_distance($0.a + $0.dir * ($0.len / 2), gateDoorC) < 0.5 }
                if !stillClosed {
                    if gateOpenSeenAt == 0 { gateOpenSeenAt = now }
                    let side: Float = simd_dot(xz - gateDoorC, gateDoorN) >= 0 ? -1 : 1
                    let beyond = gateDoorC + gateDoorN * (side * 0.7)
                    if s.room.nav.path(from: xz, to: beyond) != nil {
                        anim.overlay("ear_perk")
                        dbg("문 앞: 열려서 너머로")
                        spot = beyond; begin(.wander)
                        return
                    }
                    if now - gateOpenSeenAt > 2.5 {
                        dbg("문 앞: 열렸지만 길 없음 — 다른 일")
                        if case .prey(let id) = gateWhy { preyIgnore[id] = now + 60 }
                        begin(.idle, for: 1)
                        return
                    }
                } else { gateOpenSeenAt = 0 }
            }
            let dUser = simd_distance(SIMD2<Float>(s.userPos.x, s.userPos.z), xz)
            // 내가 알아채고 다가옴(1.6m 안, 또는 처음보다 80cm 넘게 가까워짐): 부르기를 멈추고 문을 열어 스캔할 시간만큼(20~30초) 더 기다림
            if !gateComing && (dUser < 1.6 || dUser < gateUserD0 - 0.8) {
                gateComing = true
                until = max(until, now + Double.random(in: 20...30, using: &Rng.g))
                anim.overlay("ear_perk")
                gateLookUserUntil = now + 1.5
                say("trill", gain: -12, head: "meow")
                gateNextAsk = now + Double.random(in: 4...7, using: &Rng.g)
                dbg("문 앞: 내가 오는 걸 보고 기다림")
            } else if gateComing && dUser > max(2.5, gateUserD0 + 0.5) {
                // 다가왔다가 다시 멀어짐: 한 번 더 부를 수 있게
                gateComing = false
                gateUserD0 = dUser
                gateAsks = max(0, gateAskMax - 1)
                gateNextAsk = now + Double.random(in: 1...2, using: &Rng.g)
            }
            if gateComing {
                // 곁에서: 문 쪽을 보며 가끔 짧게 (내가 문 앞에 있으니 크게 부르지 않음)
                if now > gateNextAsk {
                    gateNextAsk = now + Double.random(in: 4.5...8, using: &Rng.g)
                    if dUser < 1.2 && Float.random(in: 0...1, using: &Rng.g) < 0.5 { say("trill", gain: -16, head: "meow") } else { gateLookUserUntil = now + 1.2 }
                }
            } else if gateAsks < gateAskMax {
                if now > gateNextAsk {
                    // 내가 몸 뒤쪽(90° 넘게)이면 몸을 돌려 나를 보고 부름
                    let u = SIMD2<Float>(s.userPos.x - pos.x, s.userPos.z - pos.z)
                    let ang = abs(Q.adiff(atan2(u.x, u.y), yaw))
                    if ang > 1.6 && actT > 0.5 { phase = 3; actT = 0; return }
                    gateAsks += 1
                    gateLookUserUntil = now + Double.random(in: 2.0...2.8, using: &Rng.g)
                    say("meow", head: "meow")
                    gateNextAsk = now + Double.random(in: 3.5...5.5, using: &Rng.g)
                    dbg("문 앞: 나를 부름 \(gateAsks)/\(gateAskMax)")
                }
            } else if now > gateNextAsk + 2 {
                // 2~3번 불러도 내가 오지 않음: 다른 일을 찾음 (그 벌레는 한동안 고르지 않음 — 같은 문 앞으로 또 오지 않게)
                dbg("문 앞: 반응 없어 다른 일")
                if case .prey(let id) = gateWhy { preyIgnore[id] = now + 60 }
                begin(.idle, for: Double.random(in: 1...2, using: &Rng.g))
                return
            }
        }
    }

    /// 탐험 시작: 자고 있으면 깨어 하품, 하던 일은 마치고 둘러보기
    func exploreBegin() {
        if pet.asleep || act == .sleep {
            pet.asleep = false
            awakeUntil = s.now + 1800
            anim.overlay("yawn")
            begin(.idle, for: 2)
        }
        greeted = true
        // 0.13.81: 하던 쉬기는 곧(1~3초) 마치고 탐험으로 — 전엔 소파 스툴 위에서 쉬던(perch 4 · 엎드림) 고양이가 그 쉬기 시간(수십 초~분)을
        // 다 채울 때까지 탐험을 시작하지 않고 그 자리에 내내 있었음. 높은 곳에서 '안 내려가기로 한 20초'도 지움
        perchStayUntil = 0
        if (act == .perch && phase == 4) || act == .idle || act == .watch {
            until = min(until, s.now + Double.random(in: 1...3, using: &Rng.g))
            if holdStopAt > 0 { holdStopAt = min(holdStopAt, s.now + 0.5) }
        }
    }

    /// 탐험이 끝날 때 (나오는 연출이 시작될 때): 가상 선반 위면 내려오고, 사냥·문 앞 기다리기는 그만
    func exploreLeaving() {
        if let pc = onPerch, pc.shelf {
            let u = SIMD2<Float>(s.userPos.x, s.userPos.z)
            jumpDown(toward: u)
            return
        }
        if act == .perch, let pc = perchGoal, pc.shelf, onPerch == nil {
            // 오르는 중·선반 사이를 뛰는 중: 바닥으로
            vy = 0
            begin(.fall)
            anim.setPosture(standName)
            return
        }
        if act == .prey || act == .gate || act == .watch { stalking = false; anim.stop(); begin(.idle, for: 1) }
    }

    /// 0.14.38 산책·탐험 중 공간·가구를 고침 (편집 창 '완료'): 가구 위(내 무릎·몸·방에 놓은 물건 말고)에 있으면 먼저 내려오고,
    /// 서 있는 자리가 새 가구 속·막은 바닥이면 가장 가까운 갈 수 있는 곳(1.2m 안)으로 걸어 나옴 — 미끄러지거나 순간 이동하지 않게 걸어서
    func spaceChanged(_ ok: (SIMD2<Float>) -> Bool) {
        if let pc = onPerch, !pc.lap, !pc.body, !pc.prop {
            let u = SIMD2<Float>(s.userPos.x, s.userPos.z)
            jumpDown(toward: u)
            return
        }
        if act == .perch, onPerch == nil, let pc = perchGoal, !pc.lap, !pc.body, !pc.prop {
            vy = 0
            begin(.fall)
            anim.setPosture(standName)
            return
        }
        guard act != .held, act != .fall, !ok(xz) else { return }
        var r: Float = 0.1
        while r <= 1.2 {
            for k in 0..<16 {
                let a = Float(k) * .pi / 8
                let q = xz + SIMD2<Float>(sin(a), cos(a)) * r
                if ok(q) {
                    dbg("공간을 고침 — 가구 속이라 \(String(format: "%.2f", r))m 걸어 나옴")
                    if anim.posture != standName { anim.setPosture(standName) }
                    begin(.wander)
                    escapeGoal = q
                    return
                }
            }
            r += 0.05
        }
    }
}

// MARK: - 이상 동작 감시 (0.14.11 — FamCore/Anomaly.swift)
// 팸마다 같은 값으로 잼 (종·팸마다 따로 정한 것 없음 — 몸 크기 g 와 하는 일·동작만): 새 종을 넣어도 그대로 감시됨
extension Dog {
    /// 시뮬레이션 시험에서만 부름 (testEatAllBreeds): 먹고 마시는 지금 — 입술이 먹을 것 위로 뜬 높이, 겉면이 그릇 테두리·매트(디딘 면)에 묻힌 깊이 (m)
    var simEat: (lip: Float, sunk: Float)? {
        let m = entity.transformMatrix(relativeTo: entity.parent)
        var sunk: Float = -1
        if act == .eat || act == .drink, phase == 2, anim.current == (act == .eat ? "eat" : "drink"), let b = target {
            let bc = SIMD2<Float>(b.pos.x, b.pos.z), wl = Dog.bowlWall(b)
            anim.D.eachGround(skin.R, skin.T, skin.S) { q, _ in
                let w = m * SIMD4<Float>(q.x, q.y, q.z, 1)
                let h = w.y - b.pos.y, d = simd_distance(SIMD2<Float>(w.x, w.z), bc)
                if h < wl.top { sunk = max(sunk, min(wl.top - h, min(d - wl.inner(h), wl.out - d))) }      // 벽 속으로 든 깊이
            }
            return (lipY - (b.pos.y + b.contentY), sunk)
        }
        if act == .scratch, phase == 4, sniffEating, let mat = target, mat.base == "snuffle", mat.hideSpots.indices.contains(sniffHit) {
            anim.D.eachGround(skin.R, skin.T, skin.S) { q, _ in
                let w = m * SIMD4<Float>(q.x, q.y, q.z, 1)
                sunk = max(sunk, supportY(w.x, w.z) - w.y)
            }
            return (lipY - mat.hiddenWorld(sniffHit).y, sunk)
        }
        return nil
    }
    /// 시뮬레이션 시험에서만 부름: 간식 매트에서 지금 어디쯤인지 한 줄 (앱 동작에는 쓰지 않음)
    var simProbe: String {
        if act == .fetch, let t = target {
            // 물어 오기: 단계·장난감까지 거리·무는 중인지 (0.14.11 fetch 장면)
            let d = simd_distance(SIMD2<Float>(t.pos.x, t.pos.z), xz)
            return "\(pet.name) fetch p\(phase) t\(String(format: "%.1f", actT)) 장난감까지 \(String(format: "%.2f", d)) 입에 \(carry === t ? "물음" : (t.inMouth ? "남이 묾" : "-")) 무는중 \(pickTarget != nil ? "예 [\(pickLog)]" : "-") 동작 \(anim.current) 걷기 \(lastTravR) \(travWhy) 공빠르기 \(String(format: "%.2f", simd_length(t.velocity))) 공높이 \(String(format: "%.2f", t.pos.y - (s.room.floorY ?? 0))) 쉼 \(t.resting ? "예" : "-") | \(dbgEvents.map { $0.0 }.joined(separator: " / "))"
        }
        guard act == .scratch, let m = target, m.base == "snuffle" else { return "" }
        let mouth = SIMD2<Float>(mouthWorld.x, mouthWorld.z)
        let ds = m.hiddenFor(kind).map { i -> Float in let w = m.hiddenWorld(i); return simd_distance(mouth, SIMD2<Float>(w.x, w.z)) }
        func f(_ v: Float?) -> String { v.map { String(format: "%.3f", $0) } ?? "-" }
        let mc = SIMD2<Float>(m.pos.x, m.pos.z)
        return "\(pet.name) p\(phase) t\(String(format: "%.1f", actT)) n\(sniffN) best \(f(sniffBest)) stall \(sniffStall) skip \(sniffSkip.count) 간식까지 \(f(ds.min())) 남음 \(ds.count)/\(m.hiddenTreats)"
            + " 입높이 \(f(mouthWorld.y - pos.y)) 입술 \(f(lipY - pos.y)) 숙임 \(f(anim.dip)) 낮춤 \(f(anim.crouch)) 간식높이 \(f(m.hiddenFor(kind).first.map { m.hiddenWorld($0).y - pos.y }))" + " 몸-매트 \(f(simd_distance(xz, mc))) 입-매트 \(f(simd_distance(mouth, mc))) 설자리 \(f(sniffStand.map { simd_distance(xz, $0) })) reach \(reachN)\(reachMoving ? "+" : "") [\(reachLog)] 걷기 \(lastTravR) \(travWhy) 동작 \(anim.current) 걸음 \(anim.gait ?? "-") | \(dbgEvents.map { $0.0 }.joined(separator: " / "))"
    }
}

extension Dog {
    /// 이번 화면의 감시 표본. 물건 묻힘은 measure 일 때만 잼 (1초에 5번)
    func watchSample(measure: Bool) -> AnomalyWatch.Sample {
        let actName = String(describing: act) + (act == .scratch ? "(\(target?.base ?? "-"))" : "")
        var w = AnomalyWatch.Sample(id: pid, name: pet.name, act: actName, phase: phase, clip: anim.current, posture: anim.posture,
                                    gait: anim.gait, pos: pos, yaw: yaw, g: g)
        let lying = ["side", "belly", "curl", "down", "rest", "sleep", "sploot"].contains(anim.posture)
        w.lying = lying
        w.wide = ["side", "belly", "curl"].contains(anim.posture)      // 0.14.11: 겹침은 몸 막기(capsule·gap)와 같은 몸 너비로 잼
        w.held = act == .held
        w.touchOK = act == .nurse || (act == .social && (social == .wrestle || social == .sniff))
        w.airborne = anim.airborne || act == .fall || hopMove != nil || lunge != nil
        let wheel = act == .scratch && target?.base == "catwheel" && phase >= 2
        let hammock = onPerch != nil && hammockBelow() != nil
        w.carried = anim.beltLock || wheel || hammock || (onPerch.map { $0.lap || $0.body } ?? false)
        w.treadmill = anim.beltLock && anim.groundSpeed > 0.05
        let virtual = s.walkWorld?.hidesReal == true
        if w.carried || w.held || w.airborne || virtual {
            w.support = nil
        } else if let p = onPerch {
            w.support = p.center.y
        } else if act == .perch && (phase == 9 || phase == 12), let p = hopFrom {
            // 0.14.11: 발판 → 발판 이어 뛰기 전(걸어가기·돌기)엔 onPerch 를 비워 두지만 몸은 아직 지금 발판 위 — 전엔 바닥 높이와 견줘
            // '뜸 105cm'로 잘못 셈 (0.14.10 기기 기록, 타샤 캣타워)
            w.support = p.center.y
        } else {
            // 0.14.23: 몸을 얹는 셈(bodyRestY — 서 있으면 앞·뒷발 자리 높이)과 같게. 전엔 몸 가운데 아래 높이와 견줘, 선 채 몸 가운데가
            // 낮은 물건 위에 있으면(발은 바닥) 실제로는 바닥에 바로 선 몸을 '가라앉음 6~7cm'로 셈 (깨몽 0.14.20 먹기 43.8초·어울리기)
            w.support = bodyRestY()
        }
        // 0.14.36 발바닥·몸통 밑이 바로 밑 면 속으로 든 깊이 (선 채·걷기·뛰는 중 — 앉고 누운 자세는 자세 검사 tools/pose_audit.py 가 봄)
        if !w.held && !w.carried && !virtual && (anim.posture == standName || w.airborne) {
            var faces: [Perch] = []
            if let p = onPerch { faces.append(p) }
            if act == .perch { if let p = hopFrom { faces.append(p) }; if let p = perchGoal { faces.append(p) } }
            func under(_ q: SIMD3<Float>) -> Float {
                var y = s.room.floorAt(q.x, q.z) ?? (s.room.floorY ?? q.y)
                for p in s.props where p.kind == .fixed && p.heldBy == nil {
                    if let t = p.top(at: q) { y = max(y, p.pos.y + t) }
                }
                for f in faces {
                    let d = q - f.center
                    // 0.14.37 (기기 기록 375, 깨몽 '앞발 면 속 39cm' — 계단·가구로 뛰어오르기 전 바닥에 선 때): 오르는 면(가구 윗면)은 판일 뿐 덩어리가 아님 —
                    // 윗면 사각형이 뛰기 전 선 자리 위까지 걸쳐(가구 앞 턱·스캔한 면이 조금 넓음) 바닥에 선 발이 '윗면 37cm 아래'로 셈됐음.
                    // 윗면보다 6cm(몸 크기 비례) 넘게 아래인 점은 그 면 '밑'(탁자 밑과 같음)이지 속이 아님
                    guard q.y > f.center.y - 0.06 * max(0.5, g) else { continue }
                    if abs(simd_dot(d, f.ax)) < f.half.x && abs(simd_dot(d, f.az)) < f.half.y { y = max(y, f.center.y) }
                }
                return y
            }
            // 바닥보다 솟은 것(방석·둘레 쿠션·턱·오르는 면) 밑에서만 — 맨바닥(방 바닥 칸마다 1~3cm 다름)은 땅 맞춤과 '뜸·가라앉음'이 봄
            var deep: Float = 0, part = ""
            var pawN = 0
            var parts: [ToyPart] = toyParts()
            if pawNow.count == 4 && trunkNow.count == 3 {
                let gg = g
                parts = pawNow.map { ToyPart(kind: .paw, p: $0, r: 0.015 * gg) }
                parts += trunkNow.map { ToyPart(kind: .trunk, p: $0.p, r: $0.r) }
            }
            var deepAt = SIMD3<Float>(0, 0, 0)
            for q in parts {
                let u = under(q.p), fl = s.room.floorAt(q.p.x, q.p.z) ?? (s.room.floorY ?? u)
                switch q.kind {
                case .paw:
                    defer { pawN += 1 }
                    guard u > fl + 0.005 else { break }
                    let d = u - q.p.y
                    if d > deep { deep = d; deepAt = q.p; part = pawN < 2 ? "앞발" : "뒷발" }
                case .trunk:
                    guard u > fl + 0.005 else { break }
                    let d = u - (q.p.y - q.r * 0.85) - anim.D.groundSquash * g
                    if d > deep { deep = d; deepAt = q.p; part = "몸통" }
                default: break
                }
            }
            w.sink = deep; w.sinkPart = part
            // 0.14.83 기록: 높은 곳에 오르내리다 묻히면 어느 면(높이·크기·가장자리에서 들어간 깊이)에 묻혔는지 — 계단에서 소파로 오를 때 몸통 9~10cm 의 까닭을 가리려고
            if deep > AnomalyWatch.sinkDepth && act == .perch && s.now - sinkFaceAt > 1 {
                sinkFaceAt = s.now
                let fy = s.room.floorY ?? 0
                let on = faces.map { (f: Perch) -> String in
                    let d = deepAt - f.center
                    let ex: Float = f.half.x - abs(simd_dot(d, f.ax)), ez: Float = f.half.y - abs(simd_dot(d, f.az))
                    let h: Float = (f.center.y - fy) * 100, w0: Float = f.half.x * 200, w1: Float = f.half.y * 200
                    return String(format: "%.0f(%.0fx%.0f 안쪽%.0f)", h, w0, w1, min(ex, ez) * 100)
                }.joined(separator: " ")
                dbg(String(format: "묻힌 면: %@ 높이%.0f · 면 %@", part, (deepAt.y - fy) * 100, on))
            }
            // 시뮬레이션 기록만: 묻힘이 보일 때 발 맞춤 속 값 (원인 가리기 — 1초에 한 번)
            if s.simLog != nil && deep > AnomalyWatch.sinkDepth && s.now - sinkLogAt > 1 {
                sinkLogAt = s.now
                s.simLog?.append(String(format: "%@ 묻힘 %@ %.1fcm · 일 %@ %ld · 동작 %@ · 발맞춤 %@ · %@", pet.name, part, deep * 100, actName, phase, anim.current,
                                        footDbg, w.airborne ? "뛰는 중" : (onPerch != nil ? "높은 곳" : "바닥")))
            }
        }
        if measure && !w.held && !w.airborne && onPerch == nil && !virtual {
            w.objPen = solidScan(at: xz, yaw: yaw, wide: lying).pen
            // 0.14.33: 네 발도 잼 — 몸 상자 밖으로 뻗은 앞발·뒷발이 바구니·분수·스크래처 속으로 들어간 것 (형선님 12/21 3번)
            if !w.carried {
                let items = solidItems(near: xz)
                // 0.14.34: 어느 발인지도 적음 (앞 둘 · 뒤 둘 차례) — 기록·시뮬레이션에서 '앞발'·'뒷발' 묻힘을 몸 묻힘과 가름
                for (i, q) in toyParts().filter({ $0.kind == .paw }).enumerated() {
                    let pp = Fit.pointPen(q.p, r: q.r, items)
                    if pp > (w.objPen ?? 0) { w.objPen = pp; w.objPart = i < 2 ? "앞발" : "뒷발" }
                }
            }
        }
        let restActs: [Act] = [.idle, .sleep, .eat, .drink, .petted, .held, .hand, .nurse, .perch, .watch, .ask, .gate, .potty, .trick, .heel, .greet, .come]
        w.restful = restActs.contains(act) || anim.posture != standName
        // 0.14.12: 사람이 이끄는 일은 되풀이로 세지 않음 (쓰다듬기·당기기·내민 손·간식 재주·안기·깃털 사냥)
        w.userLed = [.petted, .tug, .hand, .trick, .held, .hunt].contains(act)
        if let h = mouthItem { w.item = h.item; w.itemSec = h.sec; w.itemGap = h.gap }       // 0.14.51 문 물건
        return w
    }
}

// MARK: - 이상 장면 기록 (0.14.25 — FamCore/AnomalyScene.swift)
// 이상이 생긴 순간 앞뒤를 다시 볼 수 있게 0.25초마다 팸마다 한 줄 (종·팸마다 따로 정한 것 없음 — 새 종도 그대로 기록됨)
extension Dog {
    /// 시험 기록용: 지금 걸음이 어떤지 한 줄 (0.14.66)
    /// 시험용: 휘어 가기가 지금 무엇을 고르고 있는지 한 줄
    var simAheadNow: String {
        let ps = path.prefix(4).map { String(format: "(%.2f,%.2f)", $0.x, $0.y) }.joined(separator: "")
        return String(format: "방향 %.0f° · 휨 %.1f · 앞 %.2f · 돌아나섬 %@ · 막힘 %ld · 목표 (%.2f,%.2f) · 길 %@ · %@ · %@ · %@", yaw * 57.3, steerK, steerClear ?? 9, outYaw.map { String(format: "%.0f°", $0 * 57.3) } ?? "-", stuckN, spot.x, spot.y, ps, travWhy, anim.gait ?? "-", stuckN > 0 || outYaw != nil ? simWhyNow : "")
    }
    var simWhyNow: String {
        let at = Fit.Pose(at: xz, yaw: yaw, footY: pos.y)
        let hit = solidItems(near: xz).filter { Fit.overlap(petBody, at, [$0]).pen > 0.003 }.map { $0.spec.base }
        let pen = solidScan(at: xz, yaw: yaw).pen * 100
        let gap = pathPad.map { String(format: " 좁은 틈 %.1fcm", $0 * 100) } ?? ""
        let why = dbgEvents.map { $0.0 }.joined(separator: " / ")
        return "\(phase)단계 \(travWhy)\(gap) · \(anim.gait ?? anim.current) · 걸침 \(Int(pen))cm \(hit.joined(separator: "·")) · \(why)"
    }

    /// 이번 표본. detail 이면(장면을 만드는 중인 팸) 곁 물건마다 몸이 들어간 깊이를 하나하나 잼
    func sceneFrame(_ w: AnomalyWatch.Sample, t: Double, detail: Bool) -> SceneRecorder.Frame {
        var f = SceneRecorder.Frame(t: t, id: pid, name: pet.name, act: w.act, phase: phase, clip: anim.current, posture: anim.posture,
                                    gait: anim.gait, pos: pos, yaw: yaw, floor: s.room.floorAt(pos.x, pos.z), support: w.support)
        f.lying = w.lying
        let onFeet = !w.held && !w.airborne && !w.carried && onPerch == nil
        if onFeet {
            let D = anim.D
            let fp = pos + fwd * (max(0.04, D.pawZ.x) * g), bp = pos - fwd * (max(0.04, -D.pawZ.y) * g)
            f.footY = SIMD2<Float>(supportY(fp.x, fp.z), supportY(bp.x, bp.z))
        }
        f.planted = footLock.legs.map { (l: FootLock.Leg) -> SIMD3<Float>? in (l.planted && l.have) ? l.W : nil }
        if !f.planted.contains(where: { $0 != nil }) { f.planted = [] }
        // 가려는 곳: 지난 0.5초 안에 걸음(travel)이 받은 목표
        if s.now - travSeen < 0.5 {
            f.goal = travGoal
            if let tg = target, simd_distance(SIMD2<Float>(tg.pos.x, tg.pos.z), travGoal) < 0.7 { f.goalWhat = tg.item }
            else if act == .social, let m = mate { f.goalWhat = m.pet.name }
        } else if let tg = target {
            f.goalWhat = tg.item
        } else if act == .social, let m = mate {
            f.goalWhat = m.pet.name
        }
        var why: [String] = []
        if s.now - travSeen < 0.5 && travWhy != "걷는중" { why.append("걷기 \(lastTravR) \(travWhy)") }
        if stuckN > 0 { why.append("막힘 \(stuckN)") }
        if let e = dbgEvents.last, s.now - e.1 < 3, !e.0.hasPrefix("이상:") { why.append(e.0) }
        if s.simLog != nil || !anim.moving, let m = movedLately() { why.append(m) }
        if !w.itemText.isEmpty { why.append(w.itemText) }
        f.why = why.joined(separator: " / ")
        // 곁: 1.2m 안 물건 (가까운 차례), 막힌 칸(가구·벽), 1m 안 다른 팸
        var near: [SceneRecorder.Near] = []
        let pose = Fit.Pose(at: xz, yaw: yaw, footY: pos.y, lying: w.lying)
        for p in s.props where p.heldBy == nil && !p.inMouth && p.kind != .tool {
            let c = SIMD2<Float>(p.pos.x, p.pos.z)
            let d = simd_distance(c, xz)
            guard d < 1.2 else { continue }
            var n = SceneRecorder.Near(what: p.item, d: d, ok: solidFree(p))
            if detail, let pl = p.placed, !pl.spec.blocks.isEmpty { n.pen = Fit.overlap(petBody, pose, [pl]).pen }
            near.append(n)
        }
        let nav = s.room.nav
        if nav.ready && !nav.open, let c0 = nav.index(pos.x, pos.z) {
            var best: (d: Float, v: SIMD2<Float>)?
            let i0 = c0 % NavGrid.n, j0 = c0 / NavGrid.n
            for dj in -8...8 {
                for di in -8...8 {
                    let i = i0 + di, j = j0 + dj
                    guard i >= 0, j >= 0, i < NavGrid.n, j < NavGrid.n else { continue }
                    let c = j * NavGrid.n + i
                    if nav.free(c, body: false) { continue }
                    let v = nav.center(c) - xz
                    let d = simd_length(v)
                    if d < 0.65 && (best == nil || d < best!.d) { best = (d, v) }
                }
            }
            if let b = best {
                let fw = SIMD2<Float>(sin(yaw), cos(yaw))
                let ahead = simd_dot(b.v, fw), left = -(b.v.x * fw.y - b.v.y * fw.x)
                let side = abs(ahead) > abs(left) ? (ahead > 0 ? "앞" : "뒤") : (left > 0 ? "왼쪽" : "오른쪽")
                near.append(SceneRecorder.Near(what: "막힌 칸(\(side))", d: b.d))
            }
        }
        for o in s.dogs where o !== self && o.entity.isEnabled {
            let d = simd_distance(SIMD2<Float>(o.pos.x, o.pos.z), xz)
            if d < 1.0 { near.append(SceneRecorder.Near(what: o.pet.name, d: d)) }
        }
        near.sort { $0.d < $1.d }
        f.near = near
        return f
    }

    /// 화면 없는 시뮬레이션 (0.14.25 다시 돌리기): 그 자리·방향에 세우고, 걷던 중이었으면 같은 목표로 걷기 시작
    func simPlace(_ p: SIMD3<Float>, yaw y: Float, act a: String, goal: SIMD2<Float>?) {
        onPerch = nil
        begin(.idle, for: 0.5)
        pos = p
        yaw = y
        lastPos = p
        path = []
        pathGoal = SIMD2<Float>(9e9, 9e9)
        footLock.reset()
        anim.setPosture(standName)
        if let q = goal, ["wander", "zoom", "social", "come"].contains(a) {
            spot = q
            begin(.wander)
        }
        if a == "potty-now" { begin(.potty) }           // testTightGaps 에서만 (0.14.66)
    }
}

// MARK: - 0.14.33 아기 몸 비율 (형선님 12/21 3번)
extension DogData {
    /// 선 자세를 지금 나이 비율(Growth)로 앱과 같은 셈(fkAll + 점 무게)으로 옮겨, 다 큰 몸(800일)과 견준 배수 — 코끝(머리·주둥이 점 가장 앞),
    /// 몸통 폭(몸통 점), 키(꼬리 빼고 가장 높은 곳 − 가장 낮은 곳). 크기(g)는 fk 밖에서 곱하므로 여기 값은 비율만. 종·모델마다 따로 적은 값 없음
    func babyShape(age: Float) -> PetBody.Shape {
        func m(_ gr: Growth) -> SIMD4<Float> { standSize(gr) }
        let b = m(Growth.at(800, kind, look: look))
        guard b.x > 0.01, b.y > 0.005, b.z > 0.01, b.w > 0.01 else { return PetBody.Shape() }
        // 0.14.43 다 큰 몸의 엉덩이 끝이 기본 값(PetBody.rear)보다 뒤면 그만큼 (짧으면 기본 값 그대로 — 지금 종들 그대로)
        // 0.14.98 코끝·폭도 같은 규칙으로 모델에서 (종 모양을 사진대로 바꾸는 중이라 정해 둔 값은 곧 틀림). 폭은 몸통 살 + 털 1cm.
        // 지금 여섯 종은 모두 기본 값 안 (코끝 .92 ~ 1.001배, 폭 .58 ~ 1.003배)이라 걸음은 전과 같음
        let base = PetBody(cat: kind == .cat, g: 1)
        func over(_ v: Float, _ b0: Float) -> Float { max(1, min(1.3, v / b0)) }
        let rear0 = over(b.w, base.rear), nose0 = over(b.x, base.nose), wide0 = over(b.y + 0.010, base.halfW)
        guard age < 700 else { return PetBody.Shape(nose: nose0, halfW: wide0, rear: rear0) }
        let a = m(Growth.at(age, kind, look: look))
        func cl(_ v: Float) -> Float { max(0.7, min(1.4, v)) }
        return PetBody.Shape(nose: cl(a.x / b.x) * nose0, halfW: cl(a.y / b.y) * wide0, height: cl(a.z / b.z), rear: cl(a.w / b.w) * rear0)
    }
    /// 0.14.95 지금 나이의 선 몸을 모델에서 잰 값 (코끝 · 반폭 · 키 · 엉덩이 끝, 크기 g 곱하기 전)
    func standSize(age: Float) -> SIMD4<Float> { standSize(Growth.at(age, kind, look: look)) }
    private func standSize(_ gr: Growth) -> SIMD4<Float> {
            guard let c = clips["stand"] else { return .zero }
            let p = sample(c, 0)
            let (R, T, S) = fkAll(p, gr)
            var nose: Float = -9, w: Float = 0, top: Float = -9, lo: Float = 9, rear: Float = 0
            for v in 0..<nv {
                var q = SIMD3<Float>(0, 0, 0), bestW: Float = -1, best = 0
                for k in 0..<4 {
                    let wt = bw[v * 4 + k]
                    if wt <= 0 { continue }
                    let b = Int(bi[v * 4 + k])
                    if b >= T.count { continue }
                    q += wt * (T[b] + R[b] * ((pos[v] - restAll[b]) * S[b]))
                    if wt > bestW { bestW = wt; best = b }
                }
                let gp = best < group.count ? group[best] : (best - J.count < extras.count ? extras[best - J.count].group : 0)
                lo = min(lo, q.y)
                if gp == 1 || gp == 2 { nose = max(nose, q.z) }
                if gp == 0 { w = max(w, abs(q.x)); rear = max(rear, -q.z) }
                if gp != 4 { top = max(top, q.y) }
            }
            return SIMD4<Float>(nose, w, top - lo, rear)
    }
}
