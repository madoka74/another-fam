import Foundation

/// 0.14.31 나이·종·몸 꼴에 맞는 행동 표 (형선님 12/20 5번).
///
/// '이제 고작 3주차인(2주차까지 눈도 못 뜬) 아기들이 스크래처에 가 발톱을 비비고, 장난감을 치고 다니고, 어른 팸과 대치해 으르렁거리고,
/// 뒷발로 서고, 하우스 입구 앞에서 잠. 닥스훈트가 어떻게 뒷다리로 서? 비율이 그게 안 될 비율인데.'
///
/// 원인: 아기 막음이 '생후 21일 전(신생아기·이행기)' 하나뿐이었고, 21일이 되면(사회화기) 어른의 일 대부분을 그대로 했음.
/// 뒷발로 서기는 몸 비율을 보지 않았고, 닥스훈트는 말티즈 동작을 같이 써 뒷발로 서는 동작을 모두 가졌음.
///
/// 이제 팸이 일을 시작하는 곳(Dog.begin)과 동작을 트는 곳(DogAnimator.play·hold·setPosture)이 모두 이 표 하나를 봄 —
/// 어느 코드 길로 와도 나이·몸 꼴에 안 맞는 일은 시작되지 않음. 새 종은 몸 비율(Proportion)만 넣으면 됨 (없으면 자동 검사 BehaveTests 가 실패).
/// 그 안에서 무엇을 할지는 전처럼 무작위·확률.
///
/// 나이는 그 종의 나이(날). 실제 발달 (강아지·새끼 고양이 공통 줄기):
/// 2주 눈 뜸 · 3주 비틀비틀 걷기 · 4주 장난감을 코·발로 건드림 · 5주 엎드려 노리기·덮치기, 놀자 인사, 뒹굴기 ·
/// 6주 형제끼리 쫓고 맞붙기, 스크래처·긁기, 등 세워 옆걸음 · 7주 우다다 · 8주 땅 파기, 오르기, 일어서서 앞발 치기(고양이) ·
/// 9주(사회화기 끝) 다른 팸과 맞서기 · 4달 뒷발로 서서 조르기·반기기(개)
enum Behave: String, CaseIterable, Sendable {
    case toyPlay        // 장난감을 건드리고 쫓고 치기
    case toyCarry       // 장난감을 물어 나르기 · 물어 오기 · 던진 것 쫓기
    case scratchPost    // 스크래처에 발톱 긁기
    case zoom           // 우다다
    case hunt           // 사냥 놀이 (엎드려 노리기·덮치기·치기)
    case crab           // 등 세워 옆걸음 (고양이)
    case chasePlay      // 다른 팸과 쫓기·맞붙기 놀이
    case quarrel        // 다른 팸과 대치·으르렁·하악 (하는 쪽이든 받는 쪽이든)
    case hindStand      // 뒷발로 서기 (조르기·반기며 뛰어오르기·위로 치기·일어서 재주)
    case climb          // 가구·캣타워·해먹 오르기
    case wheel          // 캣휠
    case tunnel         // 터널 놀이
    case toybox         // 장난감 바구니 뒤지기
    case house          // 하우스 드나들기
    case catnip         // 캣닢
    case dig            // 땅 파기
    case playBow        // 놀자 인사
    case roll           // 뒹굴기·배 보이기
    case patrol         // 둘러보기·문 앞 냄새

    /// 시작해도 되는 나이 (그 종의 날)
    func minAge(cat: Bool) -> Double {
        switch self {
        case .toyPlay: return 28
        case .toyCarry: return cat ? 56 : 42
        case .scratchPost: return 42
        case .zoom: return 49
        case .hunt: return 35
        case .crab: return 42
        case .chasePlay: return 42
        case .quarrel: return 63
        case .hindStand: return cat ? 56 : 120
        case .climb: return cat ? 63 : 56
        case .wheel: return cat ? 63 : 56
        case .tunnel: return 35
        case .toybox: return 42
        case .house: return 28
        case .catnip: return 180
        case .dig: return 56
        case .playBow: return 35
        case .roll: return 35
        case .patrol: return 42
        }
    }

    /// 이 팸이 지금 해도 되는지 (나이 + 뒷발로 서기는 몸 비율)
    static func allowed(_ b: Behave, cat: Bool, age: Double, breed: String) -> Bool {
        guard age >= b.minAge(cat: cat) else { return false }
        if b == .hindStand { return Proportion.hindOK(breed) }
        return true
    }

    /// 뒷발로 서는 동작·자세 이름 (DogAnimator 가 이 이름을 틀려 할 때 allowed(.hindStand) 를 봄).
    /// 고양이의 greet_jump 는 다리에 몸 비비기라 뒷발 동작이 아님 (tools/dog_anim.py)
    static func isHindClip(_ name: String, cat: Bool) -> Bool {
        if name == "swat_up" || name == "hind" || name == "hind_paw" { return true }
        if name.hasSuffix(">hind") { return true }          // 일어서는 이음 동작 (내려서는 hind>stand 는 됨)
        if !cat && (name == "greet_jump" || name.hasSuffix(">greet_jump")) { return true }
        return false
    }

    /// 0.14.36 (형선님 12/21 3번 '저 비율로 어떻게 앞다리를 둘 다 들어?'): 앉은 채 몸을 세워 앞발 둘을 드는 조르기(beg·beg_paws·sit>beg).
    /// 뒷발 서기와 같은 몸 꼴(긴 허리를 세움)이라 몸 비율(Proportion.hindOK)로만 막음 — 나이 한도는 그대로(재주 '애교'는 Info.from).
    /// 전엔 재주 '애교'만 막혀, 간식을 머리 위로 들 때(lure)·사람 곁에서 조를 때(beg_paws) 닥스훈트도 몸을 세웠음. 내려오는 beg>sit 은 됨.
    /// tools/pose_audit.py '두 발로 세운 몸'(몸통이 40° 넘게 서고 앞발 둘이 뜸)과 같은 동작들
    static func isSitUpClip(_ name: String) -> Bool {
        name == "beg" || name == "beg_paws" || name.hasSuffix(">beg")
    }

    /// 0.14.32 사람이 시키는 재주 가운데 몸 꼴을 보는 것 — 애교(앞발 들고 앉아 조르기)·일어서는 뒷다리로 몸을 세우므로 뒷발 서기와 같은 몸 꼴 (닥스훈트는 안 함).
    /// 나이는 재주마다 배우는 나이(Info.from)를 따로 봄. 화면 재주 칩·팸이 말을 듣는 곳·자동 검사가 모두 이것을 봄
    static let trickNeeds: [String: Behave] = ["beg": .hindStand, "hind": .hindStand]
    static func trickOK(_ key: String, breed: String) -> Bool {
        guard let b = trickNeeds[key] else { return true }
        return b != .hindStand || Proportion.hindOK(breed)
    }

    /// 일과(Dog.pickRoutine 의 이름) → 필요한 행동 (nil = 나이와 상관없이 늘 해도 됨: 냄새 맡기·털 고르기·기지개·바라보기·낮잠 등).
    /// 새 일과를 넣으면 여기에 적어야 자동 검사가 통과함 (BehaveTests 가 Dog.swift 의 일과 이름을 모두 읽어 견줌)
    static let routines: [String: Behave?] = [
        "sniff": nil, "door": .patrol, "patrol": .patrol, "hunt": .hunt, "crab": .crab, "chase": .chasePlay,
        "knead": nil, "roll": .roll, "eyes": nil, "groom": nil, "stretch": nil, "nap": nil,
        "dig": .dig, "beg": .hindStand, "bow": .playBow, "stare": nil, "itch": nil,
    ]
}

/// 0.14.31 몸 비율 (tools/dogrig.py 의 다 자란 뼈대 쉬는 자리, m): 엉덩이 관절 높이(HL0 y) · 등 길이(엉덩이 root → 가슴 chest 의 z).
/// 뒷발로 서려면 뒷다리가 등에 견줘 충분히 길어야 함 — 비율 0.7 아래(닥스훈트 0.58: 짧은 다리·긴 허리)는 뒷발로 서지 않음
/// (닥스훈트는 서면 허리 디스크에 무리가 가 실제로도 서지 않게 함). 새 종은 여기에 넣어야 함 (BehaveTests 가 모든 종을 봄)
enum Proportion {
    static let table: [String: (hip: Float, back: Float)] = [
        "maltese": (0.137, 0.160),
        "cocker": (0.137, 0.160),               // 말티즈와 같은 뼈대를 크게 (0.14.15 꼬리만 다름)
        "dachshund": (0.097, 0.166),            // 0.14.28 닥스훈트 뼈대 (앱이 1.3배로 키움 — 비율은 같음)
        "persian_chinchilla": (0.128, 0.152),
        "siamese": (0.162, 0.134),
        "bengal": (0.154, 0.154),
    ]
    static let hindMin: Float = 0.7
    static func ratio(_ breed: String) -> Float? { table[breed].map { $0.hip / $0.back } }
    /// 모르는 종은 서지 않음 (넣는 것을 잊어도 이상한 동작은 나오지 않게)
    static func hindOK(_ breed: String) -> Bool { (ratio(breed) ?? 0) >= hindMin }
}
