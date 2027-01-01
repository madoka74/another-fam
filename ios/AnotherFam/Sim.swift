import Foundation
import SwiftUI

/// 시간·나이·욕구·포인트 (화면·공간과 상관없는 계산만)
/// - 하루는 현실과 같은 24시간 (밥·물·잠·배변·놀이는 현실 시간으로 흐름)
/// - 나이는 현실 하루에 13일씩 먹음: 13년(4,745일) ÷ 13 = 365일 = 현실 1년 (현실 한 달 ≈ 강아지 1년).
///   0.10.7 까지 26배(6달)였음 — 초반에 너무 빨리 자라 1년으로 늘림 (PetState.rate 로 이미 키우던 팸의 나이는 그대로 이어 감)
///   13살이 되면 그 모습 그대로 머묾
/// 0.14.35 팸 행동의 무작위 (형선님 12/21: 시뮬레이션 판마다 결과가 크게 갈려 고친 전·후를 견줄 수 없었음).
/// 팸·물건·방이 쓰는 무작위는 모두 이 생성기 하나에서 나옴. 앱에서는 씨앗 없이 시스템 무작위 그대로이고,
/// 시뮬레이션이 `Rng.seed(_:)` 로 씨앗을 주면 같은 씨앗 = 같은 고르기 (판끼리 견주기). 소리·풍경(산책 세상)은 따로 시스템 무작위를 씀
struct FamRng: RandomNumberGenerator {
    var state: UInt64 = 0
    var seeded = false
    mutating func next() -> UInt64 {
        guard seeded else { var g = SystemRandomNumberGenerator(); return g.next() }
        state &+= 0x9E3779B97F4A7C15                // splitmix64
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
enum Rng {
    static var g = FamRng()
    static func seed(_ s: UInt64) { g = FamRng(state: s, seeded: true); uidN = 0 }
    static func unseed() { g = FamRng() }
    /// 이름표: 앱에서는 UUID, 씨앗 판에서는 차례 번호 (사전 순서가 판마다 같게)
    private static var uidN = 0
    static func uid() -> String {
        guard g.seeded else { return UUID().uuidString }
        uidN += 1
        return String(format: "%06d-seed", uidN)      // 팸 열쇠(PetState.key)가 앞 여섯 글자라 번호가 앞 — 전엔 모든 팸이 'seed00' 로 그릇을 함께 썼음 (시험에서만)
    }
}

enum Sim {
    /// 말티즈 기준 (종마다 다르면 Breed.rate·maxAge 를 씀 — 평균 수명이 현실 1년이 되게)
    static let ageRate: Double = 13
    static let maxAge: Double = 4745
    /// 입양할 때마다 가족 지갑에 들어오는 포인트
    static let startPoints = 1500
    /// 한 번에 키울 수 있는 팸 수 (성능 — 나중에 이 숫자만 바꾸면 됨)
    /// 0.14.14: 새 종(샴 등) 시험하려고 **임시로 6** (전엔 3). 시험이 끝나면 되돌릴지 형선님이 정함
    static let maxPets = 6
    /// 포인트: 쓴 시간 12초에 1 (0.13.99: 한 마리 30분 = 150P = 사료 한 봉지(이틀치 남짓). 전엔 6초 — 30분에 나흘치였음).
    /// 하루 35분(산책·탐험 5분)이면 성견 한 마리 밥·패드(모래)·건강 관리를 다 하고 하루 70P 안팎이 남아 사흘에 한 번쯤 장난감을 삼
    static let secPerPoint: Double = 12
}

enum Stage: Int, CaseIterable {
    case neonatal, transitional, social, juvenile, adolescent, adult, mature, senior

    /// 나이(그 종의 나이, 날) → 시기. 고양이(0.12.0): 사회화기 3~9주, 청소년기 6개월~1살 반(페르시안은 늦게 자람), 7살부터 중년, 11살부터 노묘
    static func of(_ age: Double, _ k: Kind = .dog) -> Stage {
        if k == .cat {
            if age < 14 { return .neonatal }
            if age < 21 { return .transitional }
            if age < 63 { return .social }
            if age < 180 { return .juvenile }
            if age < 548 { return .adolescent }
            if age < 2555 { return .adult }
            if age < 4015 { return .mature }
            return .senior
        }
        if age < 14 { return .neonatal }
        if age < 21 { return .transitional }
        if age < 56 { return .social }
        if age < 180 { return .juvenile }
        if age < 365 { return .adolescent }
        if age < 2555 { return .adult }
        if age < 3650 { return .mature }
        return .senior
    }

    func title(_ k: Kind) -> String {
        switch self {
        case .neonatal: return "신생아기"
        case .transitional: return "눈 뜨는 시기"
        case .social: return k == .cat ? "아기 고양이" : "아기 강아지"
        case .juvenile: return k == .cat ? "어린 고양이" : "어린 강아지"
        case .adolescent: return "청소년기"
        case .adult: return k == .cat ? "성묘" : "성견"
        case .mature: return "중년"
        case .senior: return k == .cat ? "노묘" : "노견"
        }
    }

    /// 하루 중 자는 비율 — 고양이는 하루 12~16시간을 자서 강아지보다 많이 잠
    func sleepShare(_ k: Kind) -> Float {
        if k == .cat {
            switch self {
            case .neonatal: return 0.9
            case .transitional: return 0.86
            case .social: return 0.78
            case .juvenile: return 0.7
            case .adolescent: return 0.62
            case .adult: return 0.62
            case .mature: return 0.66
            case .senior: return 0.72
            }
        }
        return dogSleepShare
    }

    /// 하루 중 자는 비율 (갓난 강아지는 거의 하루 종일)
    private var dogSleepShare: Float {
        switch self {
        case .neonatal: return 0.9
        case .transitional: return 0.85
        case .social: return 0.75
        case .juvenile: return 0.65
        case .adolescent: return 0.55
        case .adult: return 0.5
        case .mature: return 0.58
        case .senior: return 0.68
        }
    }

    /// 시간당 줄어드는 양 (밥, 물, 배변 참기, 놀이, 사랑). 고양이는 물을 적게 마시고(사막 동물), 혼자 있는 시간을 잘 견딤
    func decay(_ k: Kind) -> (food: Float, water: Float, potty: Float, fun: Float, love: Float) {
        let d = dogDecay
        if k == .cat { return (d.food, d.water * 0.6, d.potty * 0.9, d.fun * 0.85, d.love * 0.7) }
        return d
    }

    private var dogDecay: (food: Float, water: Float, potty: Float, fun: Float, love: Float) {
        switch self {
        case .neonatal: return (0.30, 0, 0.5, 0, 0.10)                 // 2~3시간마다 젖, 물은 안 마심
        case .transitional: return (0.25, 0, 0.45, 0.02, 0.10)
        case .social: return (0.16, 0.10, 0.40, 0.10, 0.09)            // 하루 4끼
        case .juvenile: return (0.12, 0.12, 0.30, 0.14, 0.08)          // 하루 3~4끼
        case .adolescent: return (0.085, 0.12, 0.22, 0.13, 0.07)
        case .adult: return (0.0625, 0.11, 0.17, 0.09, 0.06)           // 하루 2끼
        case .mature: return (0.0625, 0.11, 0.19, 0.07, 0.06)
        case .senior: return (0.0625, 0.10, 0.24, 0.05, 0.06)
        }
    }

    /// 깨어 있을 때 시간당 줄어드는 기운: 하루 중 자는 비율(sleepShare)에 맞게 — 밤잠(8시간)을 뺀 낮 동안 그 비율만큼 낮잠을 잠.
    /// (0.9 까지는 모든 나이가 시간당 0.06 이라, 7주 강아지도 낮에 13시간을 깨어 있어 하루 대부분 멀쩡했음)
    func awakeDrain(_ k: Kind) -> Float {
        let day = max(0.08, min(0.8, (sleepShare(k) * 24 - 8) / 16))
        return 0.22 * day / (1 - day)
    }

    /// 한 끼에 차는 양
    /// 0.14.33 (형선님 12/21 8번): 젖을 뗀 뒤로는 모든 종·나이가 '빈 그릇 가득 = 한 끼 = 배고플 때(밥 45%) 한 번에 다 먹는 양'.
    /// 하루에 몇 끼인지는 나이마다 배고파지는 빠르기(decay)가 정함 — 어른 2끼·어린 시기 3끼·아기 4끼라 봉지 '이틀치'가 실제로 이틀.
    /// 전엔 어른이 그릇 3/4 만 먹고 남겨(0.75) 4끼 봉지가 2.7일 갔고, 어린 시기(0.5)는 한 그릇으로 모자랐음. 젖병(갓난·눈 뜨는 시기)은 그대로
    var meal: Float {
        switch self {
        case .neonatal, .transitional: return 0.7
        default: return 0.55
        }
    }
}

// MARK: - 팸 종류 (0.10.15): 새 팸(강아지·고양이·다른 동물)은 여기 한 줄과 그 몸(모델·움직임)만 더하면 보금자리에 나와 바로 입양·함께하기가 됨
enum Kind: String, Codable {
    case dog                    // 몸·움직임·행동 = DogData/DogSkin/DogAnimator/Dog (말티즈 모델)
    case cat                    // 같은 몸·움직임 코드에 고양이 모델(cat.bin·cat_anim.bin)과 고양이 행동 (0.12.0 페르시안 친칠라)
    var title: String {
        switch self {
        case .dog: return "강아지"
        case .cat: return "고양이"
        }
    }
    /// 모델 파일 이름 (Model/<이름>.bin, <이름>_anim.bin)
    var model: String { rawValue }
}

struct Breed: Identifiable {
    let id: String              // PetState.species 에 저장되는 값
    let name: String
    let kind: Kind
    let icon: String
    let note: String            // 한 줄 소개 (카드) — 몸무게 뒤에 붙음 (0.14.13)
    /// 다 자란 몸무게 kg (수컷·암컷, 0.14.13). 앱 속 다 자란 몸(크기 1)은 수컷. 암컷은 몸무게 비의 세제곱근만큼 작게 자람(키·몸길이 비)
    let kgMale: Double
    let kgFemale: Double
    let about: String           // 보금자리에서 고르면 보이는 설명 (0.14.13: 한 줄)
    let lifeYears: Double       // 평균 수명 — 이만큼이 현실 1년 (0.11.0)
    /// 몸 모델 파일 이름 (Model/<이름>.bin·<이름>_anim.bin, 0.12.6) — 같은 종류(강아지)라도 품종마다 모양이 다름.
    /// 0.14.16: 품종마다 modelFile 로 (없으면 종류 기본 모델 dog·cat) — 전엔 id == "cocker" 하나만 따로 봤음
    var model: String { modelFile ?? kind.model }
    /// 나이 빠르기: 현실 하루에 먹는 나이(일)
    var rate: Double { lifeYears }
    var maxAge: Double { lifeYears * 365 }
    /// 다 자란 나이 (0.14.13 보금자리 카드): 몸·긴 털이 다 자라고 아직 늙지 않은 때 — 2살, 수명이 짧은 종은 수명의 1/5
    var adultAge: Double { min(730, maxAge * 0.2) }
    /// 성별 크기 (0.14.13, 형선님 '크기 차이 넣기'): 수컷 1, 암컷 (암컷kg/수컷kg)^(1/3). 종마다 몸무게 두 값뿐이라 새 종도 같은 규칙.
    /// 수컷을 지금 크기로 둬서 어떤 팸도 지금까지 검사한 가장 큰 몸보다 커지지 않음(가구·캣휠·해먹 맞춤 검사 범위 안)
    // 0.14.16 품종마다 다른 값 (새 종은 이 값들만 정하면 같은 몸·행동 코드로 움직임 — 종마다 따로 쓴 앱 코드 없이). 기본 1 = 지금까지와 같음
    /// 몸 모델 파일 이름 (없으면 종류 기본 모델)
    var modelFile: String? = nil
    /// 혼잣소리 잦기 (샴 2: 말이 많은 고양이)
    var vocal: Double = 1
    /// 사람 좋아하는 정도 — 사람 곁에서 하는 일과(바라보기·배 보이기)와 부르면 오는 확률에 곱함 (샴 1.5)
    var people: Float = 1
    /// 활발함 — 사냥·옆걸음·뒤쫓기·순찰 일과에 곱함 (샴 1.4)
    var active: Float = 1
    /// 목소리 높낮이 (코카 0.84: 큰 몸이라 낮게, 샴 0.94: 낮고 굵게 우는 샴 울음)
    var voice: Double = 1
    // 0.14.20 강아지 성향 (형선님 '종마다 성격·움직임 속도도 다 다를 테니'): 말티즈 0 · 코카 1 사이 값으로 적어, 말티즈·코카는 지금 그대로이고
    // 새 종은 값만 정하면 됨 (전엔 앱 곳곳에서 '코카인가'만 봐 닥스훈트가 말티즈와 똑같이 굴었음)
    /// 냄새 맡기 — 킁킁 걷기·돌아다니기·땅 파기·순찰·문 앞 (코카 1, 닥스훈트 1)
    var scent: Float = 0
    /// 물어 오기·배우기 — 장난감 좋아함·물어 옴·재주 배우는 빠르기 (코카 1)
    var retrieve: Float = 0
    /// 짖음 — 놀 때·반길 때·혼잣소리 (코카 1, 닥스훈트 1)
    var bark: Float = 0
    /// 들뜸 — 뛰어다니기·꼬리·반기기·나이 들어도 늦게 차분해짐, 무릎에 덜 앉음 (코카 1)
    var romp: Float = 0
    // 0.14.20 모든 종
    /// 움직임 빠르기 — 걸음·동작이 이만큼 빠름 (보폭은 그대로라 발이 미끄러지지 않음). 벵갈 1.12 · 페르시안 0.86
    var pace: Float = 1
    /// 느긋함 — 한 가지 일·자리·잠에 머무는 시간에 곱함. 페르시안 1.3 · 벵갈 0.8
    var linger: Double = 1
    /// 고양이가 다 자라 한 번에 뛰어오르는 높이 m (0.14.38, Dog.catLeap — 나이·늙음·기운을 곱함). 0 이면 1m
    var leap: Float = 0
    /// 늘어진 귀 (0.14.22) — 귀를 자주 닦아야 하고(7일) 안 닦으면 외이염이 잘 생김. 코카·닥스훈트
    var dropEars: Bool = false
    func sizeMul(male: Bool) -> Float { male || kgMale <= 0 ? 1 : Float(pow(kgFemale / kgMale, 1.0 / 3.0)) }
    func adultNote(male: Bool) -> String {
        let kg = male ? kgMale : kgFemale
        let t = kg == kg.rounded() ? String(Int(kg)) : String(format: "%.1f", kg)
        return "다 자라면 \(t)kg · \(note)"
    }
}

enum Breeds {
    static let all: [Breed] = [
        Breed(id: "maltese", name: "말티즈", kind: .dog, icon: "dog.fill", note: "하얀 털", kgMale: 3.5, kgFemale: 3,
              about: "하얀 털이 보송한 작은 강아지 · 애교가 많고 곁에 붙어 있기를 좋아해요 · 13살까지",
              lifeYears: 13),
        Breed(id: "cocker", name: "코카스패니얼", kind: .dog, icon: "dog.fill", note: "황금빛 긴 귀", kgMale: 14, kgFemale: 12,
              about: "황금빛 긴 귀의 중형견 · 명랑하고 냄새 맡기·물어 오기를 즐겨요 · 13살까지",
              lifeYears: 13, modelFile: "cocker", voice: 0.84, scent: 1, retrieve: 1, bark: 1, romp: 1, dropEars: true),
        // 0.14.20 페르시안: 조용하고(혼잣소리 반) 덜 뛰어다니며(활발함 0.6) 움직임이 느릿하고(0.86) 한 자리에 오래 머묾(1.3)
        Breed(id: "persian_chinchilla", name: "페르시안 친칠라", kind: .cat, icon: "cat.fill", note: "은빛 끝털", kgMale: 5, kgFemale: 4,
              about: "은빛 끝털의 긴 털 고양이 · 느긋하고 조용히 곁에 머물기를 좋아해요 · 14살까지",
              lifeYears: 14, vocal: 0.5, active: 0.6, pace: 0.86, linger: 1.3, leap: 0.8),
        // 0.14.16 샴: 크림빛 몸에 짙은 밤색 얼굴·귀·발·꼬리, 파란 아몬드 눈, 아주 짧은 털. 말이 많고 사람을 따르며 활발함
        Breed(id: "siamese", name: "샴", kind: .cat, icon: "cat.fill", note: "짙은 포인트 무늬", kgMale: 5, kgFemale: 3.5,
              about: "파란 눈에 얼굴·귀·발이 짙은 짧은 털 고양이 · 수다스럽고 사람을 졸졸 따라요 · 15살까지",
              lifeYears: 15, modelFile: "siamese", vocal: 2, people: 1.5, active: 1.4, voice: 0.9, leap: 1.2),
        // 0.14.18 닥스훈트 (미니어처, 블랙 앤 탄): 짧은 다리에 긴 허리, 길고 곧은 주둥이, 높게 붙어 늘어진 둥근 귀 · 몸집에 비해 굵은 목소리.
        // 0.14.20: 냄새 사냥개라 코카만큼 킁킁·땅 파기·짖음, 물어 오기는 덜(0.25), 들뜸은 중간(0.4), 짧은 다리로 종종 빠르게(1.08)
        Breed(id: "dachshund", name: "닥스훈트", kind: .dog, icon: "dog.fill", note: "블랙 앤 탄 긴 허리", kgMale: 5, kgFemale: 4.5,
              about: "짧은 다리에 허리가 긴 블랙 앤 탄 강아지 · 냄새 맡기를 좋아하고 씩씩해요 · 14살까지",
              lifeYears: 14, modelFile: "dachshund", voice: 0.84, scent: 1, retrieve: 0.25, bark: 1, romp: 0.4, pace: 1.08, dropEars: true),
        // 0.14.20 벵갈: 짧고 윤기 나는 금빛 털에 로제트·마블 무늬, 길고 가는 몸, 초록빛 눈. 가장 활발하고(1.8) 빠르며(1.12) 한곳에 오래 있지 않음(0.8),
        // 사람과 잘 놀고(1.2) 샴보다는 덜 수다스러움(1.3)
        Breed(id: "bengal", name: "벵갈", kind: .cat, icon: "cat.fill", note: "로제트 무늬", kgMale: 6, kgFemale: 4.5,
              about: "금빛 털에 표범 같은 로제트 무늬가 있는 날렵한 고양이 · 아주 활발하고 높은 곳·사냥 놀이를 좋아해요 · 15살까지",
              lifeYears: 15, modelFile: "bengal", vocal: 1.3, people: 1.2, active: 1.8, voice: 0.97, pace: 1.12, linger: 0.8, leap: 1.4),
    ]
    static func of(_ id: String) -> Breed { all.first { $0.id == id } ?? all[0] }
    /// 보금자리 카드 줄 (0.14.22): 종류(강아지·고양이 …)마다 perRow 칸씩 끊어 줄을 만듦 — 한 종류가 perRow 보다 많으면 그 종류 줄이 하나 더 생김
    /// (전엔 한 종류가 한 줄이라 넷째 강아지가 생기면 줄이 창 밖으로 나갔음). 빈 칸은 nil. 자동 검사(LayoutLintTests)가 모든 줄이 perRow 칸인지 봄
    static func adoptRows(perRow: Int) -> [[Breed?]] { rows(all, perRow: perRow) }
    static func rows(_ list: [Breed], perRow: Int) -> [[Breed?]] {
        var kinds: [Kind] = []
        for b in list where !kinds.contains(b.kind) { kinds.append(b.kind) }
        return kinds.flatMap { k -> [[Breed?]] in
            let l = list.filter { $0.kind == k }
            return stride(from: 0, to: max(1, l.count), by: perRow).map { i in (i..<i + perRow).map { $0 < l.count ? l[$0] : nil } }
        }
    }
}

/// 0.14.33 아기 얼굴·귀 비율 (형선님: 새 세 종 아기 얼굴이 비현실적 — 닥스훈트 얼굴이 몸 절반, 샴 귀가 아주 큼).
/// 원인: 아기는 머리뼈 묶음을 세 방향 모두 같은 배율(1.3~1.45)로 키우는데(말티즈·페르시안에 맞춘 곡선), 코끝까지 머리뼈 하나에 붙어 있어
/// 다 자란 얼굴이 긴 종(닥스훈트·샴·벵갈)은 긴 주둥이 모양 그대로 커져 아기도 길고 가는 얼굴이 됨. 귀가 큰 종(샴)은 큰 귀가 그대로 커짐.
/// 실제 새끼는 종이 달라도 서로 닮음 (둥근 머리·짧은 얼굴) — 품종 특징(긴 얼굴·큰 귀)은 자라며 드러남.
/// 규칙: 아기 때 '얼굴 길이 / 머리 폭'과 '귀 높이 / 머리 폭'은 그 동물의 기준 품종(개 말티즈, 고양이 페르시안) 값에서 시작해
/// 아기 정도(머리 배율이 태어날 때 1 → 다 자라면 0)가 줄어드는 만큼 그 품종 다 자란 값으로 옮겨감. 기준 품종은 그대로.
/// 값은 몸 그물(Model/*.bin 쉬는 자세)에서 잰 것 — MeshTests.testBabyShapeTableMatchesMesh 가 그물과 같은지 검사 (새 종은 여기 넣어야 통과)
enum BabyShape {
    /// look → (머리·주둥이 앞뒤 길이 / 머리 폭, 귀 높이 / 머리 폭) — 다 자란 품종 그물
    static let adult: [String: (lw: Float, ear: Float)] = [
        "dog": (0.9327, 0.4350), "cocker": (1.1042, 0.2912), "dachshund": (1.2188, 0.4760),      // 0.14.44 다시 잼 (귀가 밑에서부터 귀 뼈를 따름 · 닥스 귀 각도)      // 0.14.43 몸 비율 변형(고개 들기·머리 .95배)으로 다시 잼 · 0.14.42 닥스 머리 아래를 좁히고 귀 판을 앞으로 기울임 (머리 폭이 넓어 보이던 것 · 0.14.41 말티즈 귀 .535 → .415)
        "cat": (0.7186, 0.3534), "siamese": (1.2842, 0.6908), "bengal": (1.2842, 0.6908),     // 0.14.44 다시 잼 (귀가 밑에서부터 귀 뼈를 따라 귀 높이가 커지고, 귀 밑동이 머리 폭에서 빠짐)       // 0.14.43 몸 비율 변형(고개 들기·머리 크기)으로 다시 잼 · 0.14.42 샴 귀를 크게·앞으로, 볼을 안으로 · 벵갈 얼굴을 짧게·귀를 곧게
    ]
    /// 0.14.44 갓난 아기 목표 비율 — 귀 무게를 고치며 잰 값(adult)이 바뀌어도 아기 얼굴·귀는 394 와 같게 (전엔 기준 품종 값). 없는 종은 기준 품종 값
    static let born: [String: (lw: Float, ear: Float)] = [
        "dachshund": (0.5242, 0.3598), "siamese": (0.8062, 0.3754), "bengal": (0.8062, 0.3754),
    ]
    /// 0.14.98 새끼 때 더하는 다리 굵기를 줄이는 몫 (tools/dogrig.py BABY_LEGW 와 같음): 다 큰 다리를 사진대로 굵게 한 샴·벵갈은 접은 발이 팔·넓적다리에 묻혔음
    static let legw: [String: Float] = ["siamese": 0.46, "bengal": 0.46]
    static func ref(_ cat: Bool) -> String { cat ? "cat" : "dog" }
    /// head: 지금 머리 배율(곡선), head0: 태어날 때 머리 배율, ear: 지금 귀 곡선 값(머리 배율 곱하기 전)
    /// 반환: 머리 앞뒤 배율, 귀 배율 (머리 배율 곱한 값). 기준 품종·표에 없는 종은 그대로 (head, ear·head)
    static func scale(look: String, cat: Bool, head h: Float, head0 h0: Float, ear e: Float) -> (headZ: Float, ear: Float, legW: Float) {
        guard let b = adult[look], let r = born[look] ?? adult[ref(cat)], look != ref(cat), h0 > 1 else { return (h, e * h, 1) }
        let beta = max(0, min(1, (h - 1) / (h0 - 1)))          // 아기 정도 1 → 0
        let headZ = h * (r.lw + (b.lw - r.lw) * (1 - beta)) / b.lw
        let ear = h * (r.ear * e + (b.ear - r.ear) * (1 - beta)) / b.ear
        return (headZ, ear, 1 - (legw[look] ?? 0) * beta)
    }
}

/// 팸마다 따로 쓰는 물건의 열쇠: "bowl_food:ab12cd" (물건:팸 열쇠). 공용 물건은 물건 이름 그대로 (0.11.0)
enum Own {
    static func key(_ item: String, _ pk: String) -> String { item + ":" + pk }
    static func item(_ key: String) -> String { key.split(separator: ":", maxSplits: 1).first.map(String.init) ?? key }
    static func pet(_ key: String) -> String? {
        let parts = key.split(separator: ":", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : nil
    }
}

/// 가족 살림 (0.11.0): 포인트·보관함·꺼내 둔 물건과 자리·바닥의 똥·패드 — 팸 모두가 함께 씀.
/// 팸마다 따로 쓰는 물건(그릇·잠자리·줄·젖병)은 열쇠에 팸 열쇠가 붙음 (Own)
struct Household: Codable, Equatable {
    var points = 0
    var pointFrac: Double = 0
    var usedSec: Double = 0
    var inv: [String: Int] = [:]
    var placed: [String] = []
    var layout: [String: [Float]] = [:]
    var poops = 0
    var poopBy: [String] = []                                        // 0.13.55: 치울 똥마다 누구 것인지 (팸 id, 생긴 차례) — 문구는 그 팸에만
    var padTears = 0                                                 // 0.13.55: 지금 깔린 패드를 물어뜯은 자국 수 (0.13.91: 하나라도 있으면 못 씀 — 남은 번 수와 따로)
    var padUses = 0
    var padLaidAt: Double = 0                                        // 0.13.91: 지금 패드를 깐 때 (갓 깐 패드는 코카가 바로 뜯지 않음)
    var litterUses = 0                                               // 모래 화장실에 남은 쓸 수 있는 번 (0.12.0 고양이)
    var fountain: Float = 0                                          // 흐르는 물그릇에 든 물 (0.13.84)
    var snuffle = 0                                                  // 노즈워크 매트에 숨긴 간식 수 (0.13.84 — 다시 켜도 남음)
    var treatball = 0                                                // 간식 굴리는 공에 든 간식 수 (0.13.84)
    var snuffleAt: [Float] = []                                      // 0.13.86: 노즈워크 매트에 숨긴 자리 (매트 기준 x, z 차례로)
    var snuffleOf: [String] = []                                     // 0.13.86: 숨긴 간식 종류 (강아지·고양이 간식 — 제 것만 찾아 먹음)
    var treatballOf: [String] = []                                   // 0.13.86: 공에 든 간식 종류
    var cans: [String: Int] = [:]                                    // 0.14.12: 뜯어 쓰는 한 통에 남은 번 (보관함 열쇠 → 번, inv 안에 듦)
    var sitterDone: [String] = []                                    // 0.14.32: 이미 해 준 펫시터 부탁 (부탁 id, 최근 60개 — 두 번 하지 않게)
    /// 0.14.33 (형선님 12/21 8번): 사료 봉지마다 지금 붓고 있는 한 끼 중 이미 부은 양 (빈 그릇 가득 = 1). 1 이 되면 그 한 끼를 다 쓴 것(보관함 −1).
    /// 전엔 기울이기 시작할 때 한 끼를 통째로 빼고 남은 양을 손에 들고 있어, 반만 부은 나머지가 종이 다른 팸 그릇에도 부어졌음
    var pourUsed: [String: Float] = [:]

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func g<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        points = g(.points, 0); pointFrac = g(.pointFrac, 0); usedSec = g(.usedSec, 0)
        inv = g(.inv, [:]); placed = g(.placed, []); layout = g(.layout, [:]); poops = g(.poops, 0); padUses = g(.padUses, 0)
        litterUses = g(.litterUses, 0)
        poopBy = g(.poopBy, [])
        padTears = g(.padTears, 0)
        padLaidAt = g(.padLaidAt, 0)
        fountain = g(.fountain, 0); snuffle = g(.snuffle, 0); treatball = g(.treatball, 0)
        snuffleAt = g(.snuffleAt, []); snuffleOf = g(.snuffleOf, []); treatballOf = g(.treatballOf, [])
        cans = g(.cans, [:])
        sitterDone = g(.sitterDone, [])
        pourUsed = g(.pourUsed, [:])
    }

    func has(_ k: String) -> Bool { (inv[k] ?? 0) > 0 }
    func count(_ k: String) -> Int { inv[k] ?? 0 }
    mutating func use(_ k: String, _ n: Int = 1) -> Bool {
        guard count(k) >= n else { return false }
        inv[k] = count(k) - n
        return true
    }
    /// 0.14.12 한 통: 뜯은 통에 남은 번 (보관함 수보다 많을 수 없음)
    func left(_ k: String) -> Int { min(cans[k] ?? 0, count(k)) }
    /// 0.14.33 사료 붓기: 부은 양(빈 그릇 가득 = 1)을 그 봉지의 지금 한 끼에 더하고, 한 끼를 다 부으면 그 한 끼를 씀. 붓기 전에 left > 0 을 볼 것
    mutating func pour(_ k: String, _ add: Float) {
        var u = (pourUsed[k] ?? 0) + add
        if u >= 0.999 { _ = useOpen(k); u = 0 }
        pourUsed[k] = u
    }
    /// 꺼낼 때: 뜯은 통이 비었으면 새 통을 뜯음 (한 통 = per 번, 보관함에 그보다 적으면 남은 만큼). 없으면 false
    mutating func openCan(_ k: String, per: Int) -> Bool {
        if left(k) > 0 { return true }
        guard count(k) > 0 else { return false }
        cans[k] = min(max(1, per), count(k))
        return true
    }
    /// 한 번 씀: 뜯은 통과 보관함에서 하나씩. 통이 비었으면 false (새 통은 넣었다 다시 꺼내야 함)
    mutating func useOpen(_ k: String) -> Bool {
        guard left(k) > 0 else { return false }
        cans[k] = left(k) - 1
        inv[k] = count(k) - 1
        return true
    }
}

/// 이름 뒤 토씨: 받침 있는 이름은 부를 때 '이'를 붙임 (깨몽 → 깨몽이와, 몽이 → 몽이와)
enum Josa {
    static func batchim(_ name: String) -> Bool {
        guard let c = name.unicodeScalars.last, c.value >= 0xAC00, c.value <= 0xD7A3 else { return false }
        return (c.value - 0xAC00) % 28 != 0
    }
    static func wa(_ name: String) -> String { batchim(name) ? "이와" : "와" }
    static func ga(_ name: String) -> String { batchim(name) ? "이가" : "가" }
    /// 을/를 (종 이름 등 부르는 말이 아닌 것)
    static func eul(_ w: String) -> String { batchim(w) ? "을" : "를" }
    /// 이/가 (부르는 말이 아닌 것 — '패드가', '모래 화장실이')
    static func iga(_ w: String) -> String { batchim(w) ? "이" : "가" }
}

struct PetState: Codable, Equatable {
    var id = UUID().uuidString                                       // 팸마다 다른 이름표 (0.10.15 여러 팸)
    var species = "maltese"
    var name = "몽이"
    var male = false
    var born: Double = Date().timeIntervalSince1970
    // 욕구 (1 = 충분, 0 = 바닥)
    var food: Float = 0.6, water: Float = 0.8, energy: Float = 0.7, potty: Float = 0.8, fun: Float = 0.6, love: Float = 0.7, clean: Float = 1
    var health: Float = 1, bond: Float = 0.1, train: Float = 0
    var tricks: [String: Float] = [:]
    var words: [String: [String: Float]] = [:]                          // 들은 낱말 → 재주 → 익힘 (0~1). 사람마다 다른 말도 각각 배움
    var lastSim: Double = Date().timeIntervalSince1970
    var points = Sim.startPoints
    var pointFrac: Double = 0
    var usedSec: Double = 0
    var inv: [String: Int] = ["bowl_water": 1, "blanket": 1]         // 입양 키트
    var placed: [String] = []                                        // 공간에 꺼내 둔 것
    var layout: [String: [Float]] = [:]                              // 꺼내 둔 자리 (집 기준 x, y, z, 방향)
    var foodBowl: Float = 0, waterBowl: Float = 0
    var foodKind = ""
    var poops = 0
    var myPoops = 0                                                  // 그중 이 팸이 싼 것 (0.13.55, with(home) 으로 비춤)
    var padUses = 0
    var padTears = 0                                                 // 0.13.91: 깔린 패드를 물어뜯은 자국 (with(home) 으로 비춤 — 있으면 못 씀)
    var litterUses = 0                                               // 가족 살림의 모래 화장실 (with(home) 으로 비춤)
    var fountain: Float = 0                                          // 0.14.11: 가족 살림의 흐르는 물그릇 물 (with(home) 으로 비춤 — 안 켠 동안에도 마심)
    var vaccines = 0
    var checkupAge: Double = -1
    var jointUntil: Double = 0
    // 건강 관리 (0.13.8): 마지막으로 챙긴 나이(일, -1 = 아직) · 지금 앓는 병("" 없음) · 앓기 시작한 나이
    var heartwormAge: Double = -1
    var dewormAge: Double = -1
    var teethAge: Double = -1
    var nailAge: Double = -1                                         // 발톱 깎은 나이 (0.13.84)
    var earAge: Double = -1                                          // 귀 닦은 나이 (0.13.84)
    var ill = ""
    var illSince: Double = 0
    var careFrom: Double = 0                                         // 건강 관리를 셈하기 시작한 나이 (0.13.8 전 팸은 업데이트한 날부터)
    var asleep = false
    var walkM: Float = 0                                             // 오늘 산책한 거리
    var walkDay = ""
    var meals = 0
    var poopDue = false                                              // 0.14.73: 안 켠 동안 밥을 먹어 다음 볼일이 대변인지 (따라잡기를 나눠 해도 이어지게 — 폰은 10분씩 나눠 셈해 대변을 거의 못 봤음)
    var bottle: Float = 0                                            // 젖병에 타 둔 분유 (1회분 = 1)
    var together = false                                             // 비전에서 함께하는 중 (아이폰은 이 동안 알림을 멈춤)
    var rate: Double = Sim.ageRate                                   // born 을 셈한 나이 빠르기 (바뀌면 지금 나이를 그대로 두고 born 을 다시 셈)

    init() {}

    /// 팸 열쇠 (물건 열쇠·자리 열쇠에 붙는 짧은 이름표)
    var key: String { String(id.replacingOccurrences(of: "-", with: "").lowercased().prefix(6)) }
    var breed: Breed { Breeds.of(species) }
    var maxAge: Double { breed.maxAge }
    /// 이 팸 몫으로 보이는 살림: 공용 물건 + 이 팸 물건(열쇠를 떼고) — 화면·알림 셈(NeedInfo·Forecast·catchUp)이 예전처럼 has("bowl_food") 로 볼 수 있게
    func with(_ h: Household) -> PetState {
        var p = self
        var inv: [String: Int] = [:]
        for (k, v) in h.inv {
            if let pk = Own.pet(k) { if pk == key { inv[Own.item(k)] = v } } else { inv[k] = v }
        }
        p.inv = inv
        p.placed = h.placed.compactMap { k in
            if let pk = Own.pet(k) { return pk == key ? Own.item(k) : nil }
            return k
        }
        p.points = h.points
        p.poops = h.poops
        p.myPoops = h.poopBy.isEmpty ? 0 : h.poopBy.filter { $0 == p.id }.count
        p.padUses = h.padUses
        p.padTears = h.padTears
        p.litterUses = h.litterUses
        p.fountain = h.fountain
        return p
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func g<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        let z = PetState()
        id = g(.id, z.id)
        species = g(.species, z.species); name = g(.name, z.name); male = g(.male, z.male); born = g(.born, z.born)
        food = g(.food, z.food); water = g(.water, z.water); energy = g(.energy, z.energy); potty = g(.potty, z.potty)
        fun = g(.fun, z.fun); love = g(.love, z.love); clean = g(.clean, z.clean)
        health = g(.health, z.health); bond = g(.bond, z.bond); train = g(.train, z.train); tricks = g(.tricks, z.tricks); words = g(.words, z.words)
        lastSim = g(.lastSim, z.lastSim); points = g(.points, z.points); pointFrac = g(.pointFrac, z.pointFrac); usedSec = g(.usedSec, z.usedSec)
        inv = g(.inv, z.inv); placed = g(.placed, z.placed); layout = g(.layout, z.layout)
        foodBowl = g(.foodBowl, z.foodBowl); waterBowl = g(.waterBowl, z.waterBowl); foodKind = g(.foodKind, z.foodKind)
        poops = g(.poops, z.poops); padUses = g(.padUses, z.padUses); litterUses = g(.litterUses, z.litterUses); vaccines = g(.vaccines, z.vaccines)
        checkupAge = g(.checkupAge, z.checkupAge); jointUntil = g(.jointUntil, z.jointUntil); asleep = g(.asleep, z.asleep)
        heartwormAge = g(.heartwormAge, z.heartwormAge); dewormAge = g(.dewormAge, z.dewormAge); teethAge = g(.teethAge, z.teethAge)
        nailAge = g(.nailAge, z.nailAge); earAge = g(.earAge, z.earAge)
        ill = g(.ill, z.ill); illSince = g(.illSince, z.illSince); careFrom = g(.careFrom, z.careFrom)
        walkM = g(.walkM, z.walkM); walkDay = g(.walkDay, z.walkDay); meals = g(.meals, z.meals)
        bottle = g(.bottle, z.bottle); poopDue = g(.poopDue, false); together = g(.together, z.together)
        // 나이 빠르기가 바뀜(0.10.8: 26배 → 13배): 지금 나이는 그대로 두고 그 나이가 되는 born 으로 옮김
        // (그대로 두면 이미 키우던 팸의 나이가 절반으로 줄어 다시 젖병을 먹는 아기가 됨)
        let r = g(.rate, 26.0)
        let br = Breeds.of(species)
        if r != br.rate {
            let now = Date().timeIntervalSince1970
            let a = min(br.maxAge, max(0, (now - born) / 86400 * r))
            born = now - a / br.rate * 86400
        }
        rate = br.rate
        // 0.13.8 전에 키우던 팸: 약·양치는 지금 챙긴 것으로 두고, 접종·검진은 알리되 병은 오늘부터 셈 (갑자기 아프지 않게)
        if (try? c.decodeIfPresent(Double.self, forKey: .heartwormAge)) == nil {
            let a = age()
            heartwormAge = a; dewormAge = a; teethAge = a; careFrom = a
        }
        // 0.13.84 전에 키우던 팸: 발톱·귀는 오늘 챙긴 것으로 (업데이트하자마자 늦었다고 하지 않게)
        if (try? c.decodeIfPresent(Double.self, forKey: .nailAge)) == nil { nailAge = age(); earAge = age() }
    }

    // MARK: 나이 — 종마다 평균 수명이 현실 1년 (말티즈 13년 → 현실 하루에 13일)
    func age(_ now: Double = Date().timeIntervalSince1970) -> Double {
        let b = breed
        return min(b.maxAge, max(0, (now - born) / 86400 * b.rate))
    }
    var stage: Stage { Stage.of(age(), breed.kind) }
    var stageTitle: String { stage.title(breed.kind) }
    /// 정보 표시 (0.14.15, 형선님 2번): '♂ 말티즈 · 성견' — 성별 기호(글자 모양으로, 그림 문자가 아님)와 종·자람을 한 테두리 안에
    var sexMark: String { male ? "\u{2642}\u{FE0E}" : "\u{2640}\u{FE0E}" }
    var tagText: String { breed.name + " · " + stageTitle }

    static func ageText(_ a: Double) -> String {
        if a < 14 { return "생후 \(Int(a))일" }
        if a < 84 { return "생후 \(Int(a / 7))주" }
        if a < 365 { return "\(Int(a / 30.4))개월" }
        let y = Int(a / 365), m = Int((a - Double(y) * 365) / 30.4)
        return m > 0 ? "\(y)살 \(m)개월" : "\(y)살"
    }

    func has(_ id: String) -> Bool { (inv[id] ?? 0) > 0 }
    func count(_ id: String) -> Int { inv[id] ?? 0 }
    mutating func use(_ id: String, _ n: Int = 1) -> Bool {
        guard count(id) >= n else { return false }
        inv[id] = count(id) - n
        return true
    }

    private static func clamp(_ v: Float) -> Float { min(1, max(0, v)) }

    /// 지금이 잘 시간인지 (현실 시각 + 나이). 밤 23~7시는 누구나 자고, 낮잠은 나이에 따라
    static func sleepy(hour: Double, stage: Stage, energy: Float) -> Bool {
        let night = hour >= 23 || hour < 7
        if night { return true }
        if stage == .neonatal { return true }
        return energy < 0.22
    }

    /// 0.14.29: 안 켠 동안 바닥에 본 볼일 (소변·대변 따로)과 바닥에 본 까닭 — 기록용
    struct AwayPotty: Sendable { var floorPee = 0, floorPoop = 0, why: [String] = [] }

    /// 0.14.32 같은 팸·같은 15분이면 어느 기기에서 셈해도 같은 0~1 값 (안 켠 동안의 주사위 — 아이폰 알림 계획과 비전 따라잡기가 갈리지 않게)
    static func det(_ id: String, _ t: Double) -> Float {
        var h: UInt64 = 1469598103934665603
        for b in (id + "|" + String(Int(t / 900))).utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        h ^= h >> 29; h = h &* 0xBF58476D1CE4E5B9; h ^= h >> 32
        return Float(h % 1_000_000) / 1_000_000
    }

    /// 0.14.73 안 켠 동안의 시간은 시계의 15분 눈금(0·15·30·45분)에서 끊어 셈 — 폰(알림 계획)과 비전(따라잡기)이 어디서 나눠 셈해도 같은 때 같은 일이 생김.
    /// 전엔 셈을 시작한 때부터 끊어, 폰은 10분씩·비전은 한꺼번에 셈하면 볼일 때·패드를 쓴 팸이 서로 달랐음
    static let grid = 900.0
    static func nextGrid(_ t: Double) -> Double { ((t / grid).rounded(.down) + 1) * grid }

    /// 앱을 안 켠 동안 흐른 시간을 따라잡음 (밥그릇·물그릇·패드가 있으면 알아서 먹고 싸고, 없으면 배고프고 실수함)
    @discardableResult
    mutating func catchUp(_ now: Double = Date().timeIntervalSince1970, risk: Bool = true) -> AwayPotty {
        var out = AwayPotty()
        var t = max(lastSim, now - 14 * 86400)
        lastSim = now
        guard now - t > 1 else { return out }
        while t < now {
            let e = min(now, PetState.nextGrid(t))
            step(t, e - t, risk: risk, &out)
            t = e
        }
        endDay(now)
        return out
    }

    mutating func endDay(_ now: Double) {
        let day = PetState.dayKey(now)
        if walkDay != day { walkDay = day; walkM = 0 }
    }

    /// 한 토막(15분까지)의 시간 흐름
    // 0.14.29 (형선님: '모래는 일찍 찼는데 패드는 안 찼고, 강아지는 소변 없이 대변만 세 군데'): 안 켠 동안 바닥에 본 볼일은 소변이든 대변이든
    // 모두 똥(대변) 하나로 세어 그렸음 — 공간에서처럼 밥을 먹은 뒤 첫 볼일만 대변, 나머지는 소변(바닥 자국은 남기지 않음 — 공간의 소변 자국도
    // 저장되지 않아 다시 켜면 없음 · 청결만 줄어듦)
    mutating func step(_ t: Double, _ dt: Double, risk: Bool, _ out: inout AwayPotty) {
        let h = Float(dt / 3600)
        let kd = breed.kind
        let st = Stage.of(age(t), kd)
        let d = st.decay(kd)
        let cal = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: t))
        let hour = Double(cal.hour ?? 12) + Double(cal.minute ?? 0) / 60
        let ag = age(t)
        // 건강 관리 (0.13.8): 때를 놓치면 병이 생길 수 있고, 앓는 동안 밥·기운·놀이·건강에 실제로 드러남
        if risk { Care.risk(&self, ag: ag, h: h, month: Calendar.current.component(.month, from: Date(timeIntervalSince1970: t))) }
        let fx = Care.effect(self, ag: ag, now: t)
        let sleeping = PetState.sleepy(hour: hour, stage: st, energy: energy) || (energy < 0.9 && asleep) || (fx.lethargic && energy < 0.6)
        asleep = sleeping
        let k: Float = sleeping ? 0.45 : 1
        food = PetState.clamp(food - d.food * h * k * fx.hunger)
        water = PetState.clamp(water - d.water * h * k)
        potty = PetState.clamp(potty - d.potty * h * k)
        energy = min(fx.energyCap, PetState.clamp(energy + (sleeping ? 0.22 : -st.awakeDrain(kd) * fx.drain) * h))
        if !sleeping {
            fun = PetState.clamp(fun - d.fun * h)
            love = PetState.clamp(love - d.love * h)
        }
        // 0.13.55 게이지가 뜻을 갖게: 청결은 저절로 줄어듦 (강아지 하루 30%, 스스로 그루밍하는 고양이 하루 15%) — 빗질·샴푸·물티슈로만 채움.
        // 전엔 하루 10% 남짓이라 아무것도 안 해도 거의 가득했음. 꼬질꼬질하면(30% 아래) 건강 회복이 더디고 기분이 처짐
        clean = PetState.clamp(clean - PetState.cleanDecay(kd) * h)
        // 그릇에 남은 밥·물: 배고프거나 목마르면 자다가도(밤에도) 일어나 먹고 마심. 필요한 만큼만 먹고 남김 (젖먹이는 혼자 못 먹음)
        // (0.9: 자는 동안엔 먹지 않아, 밤새 그릇이 가득한데 배고프다는 알림이 왔음 / 한 번 먹으면 그릇을 통째로 비웠음)
        if st.rawValue >= Stage.social.rawValue {
            if food < (sleeping ? 0.3 : 0.45) * fx.appetite, placed.contains("bowl_food"), foodBowl > 0.05 {
                let take = min(foodBowl, (1 - food) / st.meal)
                food = PetState.clamp(food + st.meal * take); foodBowl = max(0, foodBowl - take); meals += 1; potty = PetState.clamp(potty - 0.2)
                poopDue = true
            }
            // 0.14.11: 물은 공간에서와 같은 차례 — 꺼내 둔 흐르는 물그릇(가족 것)을 먼저(고양이 62%·강아지 55% 아래면), 그다음 꺼내 둔 제 물그릇.
            // 전엔 안 켠 동안 흐르는 물그릇은 전혀 줄지 않았고, 보관함에 넣어 둔 물그릇에서도 마셨음
            let ft = placed.contains("fountain") && fountain > 0.05
            if ft, water < (sleeping ? 0.3 : (kd == .cat ? 0.62 : 0.55)) {
                let d = Feed.sip(water: water, left: fountain, fountain: true)          // 0.14.61: 흐르는 물그릇 한 통 = 물그릇 두 통
                water = PetState.clamp(water + d.gain); fountain = max(0, fountain - d.take)
            } else if water < (sleeping ? 0.3 : 0.5), placed.contains("bowl_water"), waterBowl > 0.05 {
                let d = Feed.sip(water: water, left: waterBowl, fountain: false)
                water = PetState.clamp(water + d.gain); waterBowl = max(0, waterBowl - d.take)
            }
        }
        // 0.14.27 (형선님 6번 '새벽에 모래를 갈았는데 오후에 8번 다 참 — 고양이는 한 마리'): 갓난·눈 뜨는 시기(생후 3주 전) 팸도
        // 안 켠 동안 혼자 모래 화장실·패드를 써서, 아기 고양이 둘(스타·은비)이 어른 고양이보다 두 배 넘게 자주 모래를 썼음.
        // 실제로 이 시기 새끼는 혼자 볼일을 못 봄(어미가 핥아 도와줌) — 함께하는 동안에도 아기는 볼일 보러 가지 않으므로 같게: 아기는 배변 게이지가 줄지 않음
        if st.rawValue < Stage.social.rawValue { potty = 1 }
        if potty < 0.12 {
            potty = 1
            let poopNow = poopDue
            poopDue = false
            // 0.14.29: 다 쓴 패드(남은 0번)가 깔린 채면 새 패드가 있을 때 먼저 갈아 끼움 — 전엔 남은 번 수가 0이면 갈아 끼우는 곳(쓴 뒤)에 닿지 못해
            // 새 패드가 있어도 계속 바닥에 봤음
            // 0.14.32 (형선님 12/20 결정): 안 켠 동안 다 찬 패드를 저절로 갈지 않음 — 갈기는 아이폰 펫시터에게 부탁 (Sitter).
            // 0.14.29 의 '다 쓴 패드면 새 패드로 먼저 갊'은 뺌
            var why = ""
            if kd == .cat {
                // 고양이: 깨끗한 모래 화장실이 있으면 거기, 없거나 더러우면 바닥에 실수 (패드는 쓰지 않음)
                if placed.contains("litterbox") && litterUses > 0 { litterUses -= 1 }
                else { why = !placed.contains("litterbox") ? "화장실 안 꺼내 둠" : "모래 다 씀" }
            } else if placed.contains("pad") && padUses > 0 && padTears == 0 {
                // 0.14.29 (형선님: '훈련만큼'): 안 켠 동안도 공간에서와 같은 규칙 — 400일 전 강아지는 배변 훈련만큼(훈련 0 이면 4번에 1번) 패드로,
                // 패드에 볼 때마다 훈련 +0.06 (Dog.pottyStep 과 같음). 전엔 안 켠 동안만 늘 패드를 써서 두 때가 앞뒤가 안 맞았음
                let padP: Float = ag > 400 ? 1 : 0.25 + 0.75 * train
                // 0.14.32: 주사위 대신 팸·시각으로 정해지는 값 — 아이폰(알림 계획)과 비전(따라잡기)이 같은 답을 냄 (PetState.det)
                if PetState.det(id, t) < padP {
                    padUses -= 1
                    train = min(1, train + 0.06)
                } else { why = String(format: "배변 훈련 %ld%%라 패드에 안 감", Int(train * 100)) }
            }
            else { why = !placed.contains("pad") ? "패드 안 깔아 둠" : (padTears > 0 ? "패드 뜯김" : "패드 다 씀") }
            if !why.isEmpty {
                if poopNow { poops = max(poops, min(3, poops + 1)); out.floorPoop += 1 }          // 0.14.78: 이미 4개 넘게 있으면 줄이지 않음
                else { out.floorPee += 1 }
                clean = PetState.clamp(clean - 0.05)
                if !out.why.contains(why) { out.why.append(why) }
            }
        }
        if food < 0.08 || (water < 0.08 && d.water > 0) { health = max(0.25, health - 0.02 * h) }
        else if fx.healthLoss > 0 { health = max(fx.floor, health - fx.healthLoss * h) }
        else { health = min(1, health + 0.012 * h * fx.recover * (clean < 0.3 ? 0.4 : 1) * (love < 0.2 ? 0.7 : 1)) }
        if fx.messy > 0 { clean = PetState.clamp(clean - fx.messy * h) }
        if love < 0.15 { bond = max(0, bond - 0.004 * h) }
    }

    static func dayKey(_ t: Double) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: t))
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    /// 기분 (0~1): 욕구가 고루 찼을수록
    /// 0.13.85 청결이 저절로 줄어드는 빠르기 (시간당) — 공간에서 함께하는 동안(PlaySession.live)과 안 켠 동안(catchUp)·아이폰이 모두 이 값 하나를 씀.
    /// 전엔 공간에서는 시간당 0.004, 안 켠 동안은 강아지 0.0125·고양이 0.006 으로 달라, 아이폰이 비전 소식(공간 값)과 클라우드킷 소식(따라잡은 값)을
    /// 번갈아 받을 때마다 게이지가 저절로 올랐다 내렸다 했음
    static func cleanDecay(_ kd: Kind) -> Float { kd == .cat ? 0.006 : 0.0125 }
    /// 청결 20단계 (0 = 가장 더러움 … 20 = 가장 깨끗함) — 털 빛깔이 씀 (화면에 숫자로 보이지 않음)
    static func cleanStep(_ c: Float) -> Int { Int((max(0, min(1, c)) * 20).rounded()) }

    var mood: Float {
        let v = [food, water, energy, potty, fun, love].min() ?? 0.5
        let avg = (food + water + energy + fun + love + clean) / 6
        return PetState.clamp(0.45 * v + 0.55 * avg) * (0.6 + 0.4 * health)
    }
}

/// 우리 집 팸들 (0.10.15 → 0.11.0): 입양한 팸(최대 Sim.maxPets)과 가족 살림(home).
/// 0.11.0 부터 '함께하기'를 누르면 모든 팸이 함께 나옴. active 는 메뉴에서 먼저 보여 줄 팸
struct Family: Codable, Equatable {
    var pets: [PetState] = []
    var active = ""
    /// 0.13.55: 집 살림(패드·똥·모래)이 바뀌면 팸마다 들고 있는 사본도 바로 같게 — 전엔 다음 '시간 따라잡기' 때까지 옛 값이라,
    /// 패드를 새로 갈아도 상태 고리·문구·폰은 '가득 찼어요'(갈기 전 값)를 보였음 (탐험·산책 다녀온 뒤에도 그대로 남아 보였던 까닭)
    var home = Household() {
        didSet {
            guard home.padUses != oldValue.padUses || home.padTears != oldValue.padTears || home.poops != oldValue.poops || home.litterUses != oldValue.litterUses || home.poopBy != oldValue.poopBy else { return }
            for i in pets.indices {
                pets[i].padUses = home.padUses; pets[i].padTears = home.padTears; pets[i].poops = home.poops; pets[i].litterUses = home.litterUses
                pets[i].myPoops = home.poopBy.filter { $0 == pets[i].id }.count
            }
        }
    }
    var rel: [String: Float] = [:]          // 팸 둘 사이 사이 좋음 (−1 앙숙 ~ 1 단짝). 열쇠 = 두 팸 열쇠를 정렬해 '|'
    var v = 2                               // 2 = 가족 살림 (0.11.0)
    /// 0.14.73: 비전 앱을 켜 두고(공간은 열기 전·닫은 뒤) 쓰는 중에 올린 소식 — 곧 돌볼 수 있으니 폰은 이 소식으로 알림을 울리지 않음.
    /// 앱을 나갈 때(sleep·stop) 내림. '지금 함께 있어요'(together)와는 다름
    var open = false

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        pets = (try? c.decodeIfPresent([PetState].self, forKey: .pets)) ?? []
        active = (try? c.decodeIfPresent(String.self, forKey: .active)) ?? ""
        home = (try? c.decodeIfPresent(Household.self, forKey: .home)) ?? Household()
        rel = (try? c.decodeIfPresent([String: Float].self, forKey: .rel)) ?? [:]
        let ver = (try? c.decodeIfPresent(Int.self, forKey: .v)) ?? 1
        if ver < 2 { migrate() }
        v = 2
        open = (try? c.decodeIfPresent(Bool.self, forKey: .open)) ?? false
    }

    var current: PetState? { pets.first { $0.id == active } ?? pets.first }
    func pet(_ id: String) -> PetState? { pets.first { $0.id == id } }
    func petByKey(_ k: String) -> PetState? { pets.first { $0.key == k } }
    /// 이 팸 몫으로 보이는 상태 (공용 살림 + 이 팸 물건)
    func view(_ p: PetState) -> PetState { p.with(home) }
    var full: Bool { pets.count >= Sim.maxPets }

    mutating func put(_ p: PetState) {
        if let i = pets.firstIndex(where: { $0.id == p.id }) { pets[i] = p } else { pets.append(p) }
    }

    static func pair(_ a: String, _ b: String) -> String { a < b ? a + "|" + b : b + "|" + a }
    func relation(_ a: String, _ b: String) -> Float { rel[Family.pair(a, b)] ?? 0.1 }

    /// 공간에 나와 있지 않은 동안 흐른 시간: 팸마다 셈하되 패드·똥·패드 재고는 함께 씀
    /// risk: 병이 생길 수 있음(확률) — 아이폰은 끔 (0.13.65: 폰마다 따로 주사위를 굴려 한 폰만 '아픈 것 같아요'를 울렸음)
    /// 0.14.32 sitter: 아이폰에서 펫시터에게 부탁한 일 — 부탁한 때에 맞춰 그때까지 따라잡은 뒤 함(패드를 갈았으면 그 뒤로는 새 패드).
    /// 이미 한 부탁(home.sitterDone)은 건너뜀. 지금보다 뒤의 때가 적힌 부탁은 지금 함
    @discardableResult
    mutating func catchUp(_ now: Double = Date().timeIntervalSince1970, except: Set<String> = [], risk: Bool = true, sitter: [Sitter.Request] = []) -> [String] {
        var notes: [String] = []
        for r in sitter.filter({ !home.sitterDone.contains($0.id) }).sorted(by: { $0.at < $1.at }) {
            notes += catchUpPets(min(r.at, now), except: except, risk: risk)
            notes.append(Sitter.apply(r, to: &self))
        }
        notes += catchUpPets(now, except: except, risk: risk)
        return notes
    }

    /// 0.14.73: 팸을 하나씩 끝까지 셈하지 않고 15분 눈금마다 모두 함께 — 함께 쓰는 패드·모래·흐르는 물을 먼저 간 팸이 먼저 씀.
    /// 전엔 목록 첫 팸이 밤새 쓸 패드를 먼저 다 써, 누가 바닥에 봤는지가 실제 차례와 달랐고 폰 셈과도 갈렸음
    private mutating func catchUpPets(_ now: Double, except: Set<String>, risk: Bool) -> [String] {
        // 0.14.32: 이미 그 뒤까지 셈한 팸은 건너뜀 (전엔 앞선 때를 주면 lastSim 이 뒤로 돌아가 같은 시간을 두 번 셈할 수 있었음)
        let who = pets.indices.filter { !except.contains(pets[$0].id) && pets[$0].lastSim < now }
        guard !who.isEmpty else { return [] }
        struct Use { var from = 0.0, litter = 0, pad = 0, fountain: Float = 0, bowl: Float = 0, away = PetState.AwayPotty() }
        var h = home
        var v = who.map { pets[$0].with(h) }
        var use = v.map { p in Use(from: p.lastSim, bowl: p.waterBowl) }
        var at = v.map { max($0.lastSim, now - 14 * 86400) }
        var t = at.min() ?? now
        while t < now {
            let e = min(now, PetState.nextGrid(t))
            for i in v.indices where at[i] < e {
                v[i].padUses = h.padUses; v[i].litterUses = h.litterUses; v[i].fountain = h.fountain; v[i].poops = h.poops
                v[i].step(at[i], e - at[i], risk: risk, &use[i].away)
                at[i] = e
                use[i].pad += h.padUses - v[i].padUses; use[i].litter += h.litterUses - v[i].litterUses; use[i].fountain += h.fountain - v[i].fountain
                h.padUses = v[i].padUses; h.litterUses = v[i].litterUses; h.fountain = v[i].fountain
                if v[i].poops > h.poops { h.poopBy += Array(repeating: v[i].id, count: v[i].poops - h.poops) }
                h.poops = v[i].poops
                if h.poopBy.count > h.poops { h.poopBy.removeFirst(h.poopBy.count - h.poops) }
            }
            t = e
        }
        var notes: [String] = []
        for (i, k) in who.enumerated() {
            v[i].lastSim = now
            v[i].endDay(now)
            v[i].padUses = h.padUses; v[i].litterUses = h.litterUses; v[i].fountain = h.fountain; v[i].poops = h.poops
            v[i].myPoops = h.poopBy.filter { $0 == v[i].id }.count
            pets[k] = v[i]
            // 0.14.27 안 켠 동안 누가 어디에 볼일을 봤는지 (이상 동작 기록 '돌봄·배변'에 한 줄 — 형선님 6번)
            let u = use[i], hours = (now - u.from) / 3600
            guard hours >= 0.25 else { continue }
            var w: [String] = []
            if u.litter != 0 { w.append("모래 \(u.litter)번") }
            if u.pad > 0 { w.append("패드 \(u.pad)번") }
            if u.away.floorPee + u.away.floorPoop > 0 { w.append("바닥 소변 \(u.away.floorPee)번·대변 \(u.away.floorPoop)번 (\(u.away.why.joined(separator: ", ")))") }
            // 0.14.48: 어느 그릇 물을 마셨는지
            if u.fountain > 0.01 { w.append("흐르는 물그릇 물 \(Int((u.fountain * 100).rounded()))%") }
            if u.bowl - v[i].waterBowl > 0.01 { w.append("제 물그릇 물 \(Int(((u.bowl - v[i].waterBowl) * 100).rounded()))%") }
            if !w.isEmpty { notes.append(String(format: "%@ · 안 켠 동안(%.1f시간) %@", v[i].name, hours, w.joined(separator: ", "))) }
        }
        home = h
        return notes
    }

    /// 입양 때 함께 오는 물건 (팸 이름이 붙음) — 헤어지면 이것과 입양 포인트는 사라짐 (0.12.6)
    static let adoptKit = ["bowl_water", "blanket"]
    /// 주인과 헤어진 물건의 열쇠 몫: '@종' (예: '@maltese') — 같은 종을 새로 입양하면 그 팸 것이 됨
    static func orphan(_ breedId: String) -> String { "@" + breedId }
    static func isOrphan(_ pk: String?) -> Bool { pk?.hasPrefix("@") ?? false }

    /// 입양: 가족 지갑에 1,500P + 이 팸의 입양 키트(물그릇·담요, 이름 붙음).
    /// 예전에 같은 종 팸과 헤어지며 남겨 둔 물건(따로 산 것)이 있으면 이 팸 것으로 넘겨받음 (0.12.6). 반환: 넘겨받은 물건 이름들
    @discardableResult
    mutating func adopt(_ p: PetState) -> [String] {
        pets.append(p)
        home.points += Sim.startPoints
        for it in Family.adoptKit {
            let k = Own.key(it, p.key)
            home.inv[k] = 1
            if !home.placed.contains(k) { home.placed.append(k) }
        }
        var got: [String] = []
        let o = Family.orphan(p.species)
        for (k, n) in home.inv where Own.pet(k) == o {
            let it = Own.item(k)
            let mine = Own.key(it, p.key)
            guard home.count(mine) == 0 else { continue }        // 입양 키트와 같은 물건이면 남겨 둠 (다음 팸 몫)
            home.inv[mine] = n
            home.inv[k] = nil
            got.append(Catalog.item(it)?.name ?? it)
        }
        return got.sorted()
    }

    /// 헤어짐 (0.12.6): 입양 때 함께 온 것(입양 포인트 1,500P·이름 붙은 물그릇·담요)은 사라지고,
    /// 따로 산 그 팸 물건은 '종 이름' 몫(@종)으로 보관함에 남아 같은 종을 새로 입양하면 그 팸이 넘겨받음.
    /// 공간에 꺼내 둔 것은 보관함으로 넣음. 공용 살림은 그대로. 반환: 남겨 둔 물건 이름들
    @discardableResult
    mutating func remove(_ id: String) -> [String] {
        guard let p = pet(id) else { return [] }
        pets.removeAll { $0.id == id }
        let mine = { (k: String) in Own.pet(k) == p.key }
        home.points = max(0, home.points - Sim.startPoints)
        var kept: [String] = []
        let o = Family.orphan(p.species)
        for (k, n) in home.inv where mine(k) {
            home.inv[k] = nil
            let it = Own.item(k)
            if Family.adoptKit.contains(it) { continue }
            let ok = Own.key(it, o)
            home.inv[ok] = max(home.count(ok), n)                  // 같은 종 몫에 이미 있으면 하나만 (따로 쓰는 물건은 하나씩)
            kept.append(Catalog.item(it)?.name ?? it)
        }
        home.placed.removeAll(where: mine)
        home.layout = home.layout.filter { !mine($0.key) }
        rel = rel.filter { !$0.key.contains(p.id) }
        if active == id { active = pets.first?.id ?? "" }
        return kept.sorted()
    }

    /// 0.10.15 까지(팸마다 살림을 따로 가짐) → 가족 살림 하나로: 포인트는 모두 더하고, 따로 쓰는 물건은 팸 이름을 붙이고,
    /// 공용 물건은 개수를 더함. 꺼내 둔 물건·자리는 고른 팸(active) 것을 씀
    mutating func migrate() {
        guard !pets.isEmpty else { return }
        var h = Household()
        let main = current ?? pets[0]
        for p in pets {
            h.points += p.points
            h.usedSec += p.usedSec
            for (k, n) in p.inv where n > 0 {
                if Catalog.personal(k) { h.inv[Own.key(k, p.key)] = 1 } else { h.inv[k, default: 0] += n }
            }
        }
        let ren = { (k: String) -> String in
            if k == "_dog" { return "_dog:" + main.key }
            return Catalog.personal(k) ? Own.key(k, main.key) : k
        }
        h.placed = main.placed.map(ren)
        // 한 번도 함께하지 않은 팸: 입양 키트(물그릇·담요)를 처음 한 번 꺼내 둠 (예전엔 공간을 열 때 했음)
        if main.placed.isEmpty && main.layout.isEmpty {
            h.placed = ["bowl_water", "blanket"].map { Own.key($0, main.key) }
        }
        for (k, v) in main.layout { h.layout[ren(k)] = v }
        h.poops = main.poops
        h.padUses = main.padUses
        home = h
        // 물건 고정점 목록도 같은 열쇠로 (0.10.15 의 팸마다 목록, 그 전의 한 목록)
        let ud = UserDefaults.standard
        if ud.dictionary(forKey: "af.anchors.home") == nil,
           let pins = (ud.dictionary(forKey: "af.anchors." + main.id) ?? ud.dictionary(forKey: "af.anchors")) as? [String: String] {
            var m: [String: String] = [:]
            for (k, v) in pins { m[ren(k)] = v }
            ud.set(m, forKey: "af.anchors.home")
        }
    }

    /// 저장된 글 → 가족. 예전(0.10.14 까지) 한 마리 글이면 그 팸 하나뿐인 가족으로
    static func decode(_ d: Foundation.Data) -> Family? {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        if o["pets"] != nil {
            guard var f = try? JSONDecoder().decode(Family.self, from: d) else { return nil }
            // 0.12.3~0.12.4: '코' 재주를 '기어'(강아지)·'하이파이브'(고양이)로 바꿈 — 예전 '코'·'뒤로' 익힘과 그 말 짝을 지움
            for i in f.pets.indices {
                f.pets[i].tricks["touch"] = nil; f.pets[i].tricks["back"] = nil
                for (w, m) in f.pets[i].words where m["touch"] != nil || m["back"] != nil {
                    var m2 = m; m2["touch"] = nil; m2["back"] = nil
                    f.pets[i].words[w] = m2.isEmpty ? nil : m2
                }
            }
            return f
        }
        guard o["name"] != nil, let p = try? JSONDecoder().decode(PetState.self, from: d) else { return nil }
        var f = Family()
        f.pets = [p]
        f.active = p.id
        f.migrate()
        return f
    }
}

/// 아이클라우드 키-값 저장소의 가족 (0.3.0, 0.10.15 부터 여러 팸): 비전 앱이 저장할 때마다 올리고, 아이폰 앱이 읽어 알림을 계산함.
/// 두 앱이 같은 번들 ID 라 같은 저장소를 씀. 앱을 지웠다 다시 깔면 여기서 되살림
enum CloudPet {
    static let key = "family.v1"
    static let legacy = "pet.v1"

    static func push(_ d: Foundation.Data) {
        NSUbiquitousKeyValueStore.default.set(d, forKey: key)
    }

    static func pull() -> Family? {
        if let d = NSUbiquitousKeyValueStore.default.data(forKey: key), let f = Family.decode(d) { return f }
        if let d = NSUbiquitousKeyValueStore.default.data(forKey: legacy), let f = Family.decode(d) { return f }
        return nil
    }
}

/// 0.14.32 펫시터 부탁 전달: 아이폰이 부탁 한 건을 키-값 저장소에 따로(af.sitter.<id>) 올림 — 가족 상태 전체를 덮어쓰지 않으므로
/// 비전이 그 사이 저장해도 부탁이 사라지지 않음. 비전은 따라잡을 때 부탁한 때에 맞춰 반영(Family.catchUp sitter:)하고, 저장한 뒤 그 키를 지움.
/// 이 폰이 보낸 것은 폰에도 따로 둠(mine) — 키-값이 늦게 돌아와도 화면·알림이 바로 맞게, 비전이 반영한 것(sitterDone)을 보면 지움
enum SitterBox {
    static let prefix = "af.sitter."
    private static var kv: NSUbiquitousKeyValueStore { .default }
    private static let mineKey = "af.sitter.mine"

    /// 아이폰: 부탁 보내기
    static func send(_ r: Sitter.Request) {
        guard let d = try? JSONEncoder().encode(r) else { return }
        kv.set(d, forKey: prefix + r.id)
        kv.synchronize()
        mine = mine + [r]
    }

    /// 키-값 저장소에 와 있는 부탁 (때 순서)
    static func inbox() -> [Sitter.Request] {
        kv.dictionaryRepresentation.compactMap { k, v -> Sitter.Request? in
            guard k.hasPrefix(prefix), let d = v as? Foundation.Data else { return nil }
            return try? JSONDecoder().decode(Sitter.Request.self, from: d)
        }.sorted { $0.at < $1.at }
    }

    /// 이 폰이 보낸 부탁 (아직 비전이 반영했다는 소식이 안 온 것)
    static var mine: [Sitter.Request] {
        get { UserDefaults.standard.data(forKey: mineKey).flatMap { try? JSONDecoder().decode([Sitter.Request].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: mineKey) }
    }

    /// 아직 반영 안 된 부탁 모두 (키-값 + 이 폰 것, 겹치면 하나)
    static func pending(_ f: Family) -> [Sitter.Request] {
        var seen = Set<String>()
        return (inbox() + mine).filter { !f.home.sitterDone.contains($0.id) && seen.insert($0.id).inserted }.sorted { $0.at < $1.at }
    }

    /// 비전: 저장한 뒤 반영한 부탁의 키를 지움
    static func clear(_ f: Family) {
        var any = false
        for r in inbox() where f.home.sitterDone.contains(r.id) { kv.removeObject(forKey: prefix + r.id); any = true }
        if any { kv.synchronize() }
    }

    /// 아이폰: 비전이 반영했다는 소식(sitterDone)이 온 것·사흘 지난 것은 이 폰 목록에서 뺌
    static func prune(_ f: Family) {
        let now = Date().timeIntervalSince1970
        let keep = mine.filter { !f.home.sitterDone.contains($0.id) && now - $0.at < 3 * 86400 }
        if keep.count != mine.count { mine = keep }
    }
}

/// 저장: 앱 지원 폴더의 family.json (업데이트해도 그대로 — 항목이 늘어도 예전 파일을 읽음) + 아이클라우드.
/// 0.10.14 까지의 pet.json(한 마리)은 처음 읽을 때 가족으로 옮김
enum Store {
    /// 마지막으로 읽거나 저장한 가족 (공간·메인 창이 저마다 고친 팸을 여기에 모아 저장)
    nonisolated(unsafe) static var family = Family()
    /// 화면 없는 시뮬레이션 동안(0.14.11): 저장·아이클라우드 올리기를 하지 않음 (시험용 가족이 기기·폰에 남지 않게)
    nonisolated(unsafe) static var frozen = false

    private static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("anotherfam", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }
    private static var file: URL { dir.appendingPathComponent("family.json") }

    static func load() -> Family {
        for name in ["family.json", "family.bak.json"] {
            if let d = try? Foundation.Data(contentsOf: dir.appendingPathComponent(name)), let f = Family.decode(d) { family = f; return f }
        }
        // 예전 한 마리 파일 → 가족으로 옮김 (지난 물건 고정점 목록도 그 팸 것으로)
        for name in ["pet.json", "pet.bak.json"] {
            if let d = try? Foundation.Data(contentsOf: dir.appendingPathComponent(name)), let f = Family.decode(d), f.current != nil {
                family = f
                write(f, force: false)
                return f
            }
        }
        // 기기에 없으면(다시 설치) 아이클라우드에서
        NSUbiquitousKeyValueStore.default.synchronize()
        if let f = CloudPet.pull() {
            family = f
            if let d = try? JSONEncoder().encode(f) { try? d.write(to: file, options: .atomic) }
            return f
        }
        return Family()
    }

    /// 한 팸을 고쳐 저장 (그 팸만 바꾸고 나머지는 그대로)
    static func save(_ p: PetState, force: Bool = false) {
        family.put(p)
        write(family, force: force)
    }

    /// 가족 전체 저장 (입양·고르기·헤어지기·시간 따라잡기). 같은 팸이 양쪽에 있으면 더 나중에 셈한 것(lastSim)을 씀
    static func save(family f: Family, force: Bool = false) {
        var m = f
        for i in m.pets.indices {
            if let mine = family.pet(m.pets[i].id), mine.lastSim > m.pets[i].lastSim { m.pets[i] = mine }
        }
        family = m
        write(m, force: force)
    }

    private static func write(_ f: Family, force: Bool) {
        guard !frozen else { return }
        guard let d = try? JSONEncoder().encode(f) else { return }
        if FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("family.bak.json"))
            try? FileManager.default.copyItem(at: file, to: dir.appendingPathComponent("family.bak.json"))
        }
        try? d.write(to: file, options: .atomic)
        CloudPet.push(d)
        CloudSync.push(f, data: d, force: force)           // 아이폰 앱을 바로 깨워 알림을 다시 맞추게 (Cloud.swift)
    }

    /// 공간을 닫거나 앱이 뒤로 갈 때: 저장 + 아이클라우드에 바로 올림 (앱이 멈추기 전에 올라가도록 시간을 빌려서)
    static func saveFinal(_ p: PetState) {
        save(p, force: true)
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    static func saveFinal(family f: Family) {
        save(family: f, force: true)
        NSUbiquitousKeyValueStore.default.synchronize()
    }
}

// MARK: - 펫시터 (0.14.32)
/// 형선님 12/20: 패드·모래가 다 차면 아이폰에 알림 → 아이폰 펫시터 화면에서 갈아 달라고 부탁(포인트가 듦) → 비전이 그 때에 맞춰 반영.
/// 안 켠 동안 저절로 갈지 않음. 보관함에 여분이 없거나 포인트가 모자라면 부탁할 수 없음(그대로 두면 바닥에 볼일).
///
/// 서비스 표 하나: 새 서비스는 services 에 한 줄 + apply 의 한 갈래만 더하면 아이폰 화면(목록·단추·막힌 까닭)·전달·비전 반영·자동 검사(SitterTests)가 따라옴.
/// 값 (0.14.32, 1분 = 5P 기준): 패드 갈기 30P (6분 놀이 값, 패드 한 장 값 10P 의 세 배) · 모래 갈기 40P (모래 한 포 40P 와 같음) — 부탁 값은 물건 값과 따로,
/// 물건(패드 한 장·모래 한 포)은 보관함에서 씀
enum Sitter {
    struct Service: Identifiable, Sendable {
        let id: String
        let title: String
        let icon: String              // SF Symbol
        let cost: Int                 // 포인트
        let note: String              // 무엇을 해 주는지
        let done: String              // 해 준 뒤 알림
        let supply: String?           // 보관함에서 쓰는 물건 (없으면 nil)
        let unit: String              // 그 물건 셈 단위
        let needs: String?            // 꺼내 두어야 하는 물건 (패드·모래 화장실)
        let kind: Kind?               // 이 종류 팸이 있어야 보임 (nil = 늘)
    }
    static let services: [Service] = [
        Service(id: "pad", title: "패드 갈기", icon: "square.stack.fill", cost: 30, note: "다 쓴 패드를 걷고 보관함의 새 패드를 깔아요",
                done: "펫시터가 패드를 새로 깔았어요", supply: "pad", unit: "장", needs: "pad", kind: .dog),
        Service(id: "litter", title: "모래 갈기", icon: "aqi.medium", cost: 40, note: "더러운 모래를 버리고 보관함의 새 모래를 부어요",
                done: "펫시터가 모래를 새로 부었어요", supply: "litter", unit: "포", needs: "litterbox", kind: .cat),
    ]
    static func service(_ id: String) -> Service? { services.first { $0.id == id } }

    /// 부탁 한 건 (아이폰 → 아이클라우드 키-값 → 비전). id 로 한 번만 함
    struct Request: Codable, Equatable, Sendable {
        let id: String
        let service: String
        let at: Double
    }

    /// 지금 부탁할 수 없는 까닭 (nil = 부탁할 수 있음)
    static func blocked(_ s: Service, _ f: Family, together: Bool, owner: Bool) -> String? {
        if !owner { return "가족이 나눠 준 소식에서는 부탁할 수 없어요" }
        if together { return "비전에서 함께하는 중이에요 · 직접 갈아 주세요" }
        if let n = s.needs, !f.home.placed.contains(n) { return "\(Catalog.item(n)?.name ?? n)\(Josa.eul(Catalog.item(n)?.name ?? n)) 꺼내 둔 곳이 없어요" }
        if let sp = s.supply, f.home.count(sp) == 0 { return "보관함에 \(Catalog.item(sp)?.name ?? sp)\(Josa.iga(Catalog.item(sp)?.name ?? sp)) 없어요 · 상점에서 미리 사 두세요" }
        if f.home.points < s.cost { return "포인트가 모자라요 (\(s.cost)P 필요)" }
        return nil
    }

    /// 화면에 보일 지금 상태 한 줄 (남은 번·보관함 여분) — 새 서비스는 여기 한 갈래
    /// 쓴 번 = 한 번에 쓸 수 있는 번 − 남은 번 (0 ~ per)
    static func used(_ left: Int, of per: Int) -> Int { max(0, min(per, per - left)) }
    static func status(_ s: Service, _ h: Household) -> String {
        var a: String
        switch s.id {
        // 0.14.33 (형선님 12/21 1번): 비전(패드 얼룩·모래 스티커 점이 쓴 만큼 짙어짐)과 같게 '쓴 번 / 한 번에 쓸 수 있는 번' — 전엔 남은 번이라 헷갈렸음
        case "pad": a = !h.placed.contains("pad") ? "패드를 깔아 두지 않았어요" : (h.padTears > 0 ? "깔린 패드가 뜯겼어요" : "사용 \(Sitter.used(h.padUses, of: 3))번 / 3번")
        case "litter": a = !h.placed.contains("litterbox") ? "화장실을 꺼내 두지 않았어요" : "사용 \(Sitter.used(h.litterUses, of: Catalog.litterPer))번 / \(Catalog.litterPer)번"
        default: a = ""
        }
        if let sp = s.supply { a += (a.isEmpty ? "" : " · ") + "보관함 \(h.count(sp))\(s.unit)" }
        return a
    }

    /// 지금 갈아야 하는지 (다 찼거나 못 쓰게 됨) — 화면에서 눈에 띄게
    static func due(_ s: Service, _ h: Household) -> Bool {
        switch s.id {
        case "pad": return h.placed.contains("pad") && (h.padUses == 0 || h.padTears > 0)
        case "litter": return h.placed.contains("litterbox") && h.litterUses == 0
        default: return false
        }
    }

    /// 부탁을 함: 보관함 물건 하나·포인트를 쓰고 그 물건을 새것으로. 할 수 없으면(그 사이 여분·포인트가 없어짐) 하지 않음. 반환: 기록 한 줄
    static func apply(_ r: Request, to f: inout Family) -> String {
        f.home.sitterDone.append(r.id)
        if f.home.sitterDone.count > 60 { f.home.sitterDone.removeFirst(f.home.sitterDone.count - 60) }
        guard let s = service(r.service) else { return "펫시터 · 모르는 부탁 '\(r.service)'" }
        if let n = s.needs, !f.home.placed.contains(n) { return "펫시터 · \(s.title) 못 함 (꺼내 둔 곳 없음)" }
        guard f.home.points >= s.cost else { return "펫시터 · \(s.title) 못 함 (포인트 모자람)" }
        if let sp = s.supply { guard f.home.use(sp) else { return "펫시터 · \(s.title) 못 함 (보관함에 없음)" } }
        f.home.points -= s.cost
        switch s.id {
        case "pad":
            f.home.padUses = 3; f.home.padTears = 0; f.home.padLaidAt = r.at
        case "litter":
            f.home.litterUses = Catalog.litterPer
        default: break
        }
        for i in f.pets.indices { f.pets[i].padUses = f.home.padUses; f.pets[i].litterUses = f.home.litterUses; f.pets[i].points = f.home.points }
        return "펫시터 · \(s.title) (−\(s.cost)P)"
    }
}

// MARK: - 상점
enum ItemCat: String, CaseIterable {
    case food = "먹을 것", care = "돌봄", toy = "장난감", living = "살림", health = "건강"
    var icon: String {
        switch self {
        case .food: return "fork.knife"
        case .care: return "sparkles"
        case .toy: return "tennisball"
        case .living: return "house"
        case .health: return "cross.case"
        }
    }
}

struct Item: Identifiable {
    let id: String
    let name: String
    let cat: ItemCat
    let price: Int
    let qty: Int                 // 살 때 들어오는 수 (0 = 한 번 사면 계속 쓰는 것)
    let unit: String
    let icon: String
    let note: String
    var ageMin: Double = 0
    var ageMax: Double = 99999
    var permanent: Bool { qty == 0 }
    /// 팸마다 따로 쓰는 것 (이름표가 붙고, 살 때 어느 팸 것인지 고름) — 0.11.0
    var personal: Bool { Catalog.personal(id) }
    /// 쓸 수 있는 종류 (nil = 모두) · 품종 (nil = 그 종류 모두)
    var kinds: [Kind]? { Catalog.kindsOf[id] }
    var breeds: [String]? { Catalog.breedsOf[id] }
    func fits(_ p: PetState) -> Bool {
        if let k = kinds, !k.contains(p.breed.kind) { return false }
        if let b = breeds, !b.contains(p.species) { return false }
        return true
    }
    /// 쓰는 범위 이름 (메뉴 갈래 표시)
    var scopeText: String {
        if personal { return "개별" }
        if let b = breeds { return b.map { Breeds.of($0).name }.joined(separator: "·") + " 전용" }
        if let k = kinds { return k.map(\.title).joined(separator: "·") + " 전용" }
        return "공용"
    }
}

/// 값 기준 (0.13.99, 1분 = 5P): 한 마리 30분(150P)이면 사료 한 봉지. 물은 무료(물그릇은 입양 키트).
/// 건강 관리는 팸 시간(현실 하루 = 13일)으로 돌아오므로 한 번 값을 '현실 하루에 드는 값'으로 맞춤 — 심장사상충(팸 한 달 = 현실 2.3일) 30P,
/// 구충 40P, 접종 120P, 검진 100P, 치약·귀 세정제 10회 60P, 관절 영양제 60P → 성견 하루 건강비 20~45P (전엔 하루 140P 남짓으로 밥값의 두 배였음)
/// 처음 1,500P 로 젖병·분유·밥그릇·패드·봉투·방석·공·빗·이유식을 갖출 수 있음
enum Catalog {
    static let items: [Item] = [
        Item(id: "formula", name: "강아지 분유", cat: .food, price: 80, qty: 8, unit: "회", icon: "drop.fill", note: "생후 4주까지 · 하루치", ageMax: 35),
        Item(id: "food_puppy", name: "퍼피 사료", cat: .food, price: 150, qty: 8, unit: "끼", icon: "takeoutbag.and.cup.and.straw.fill", note: "3주~1살 · 이틀치", ageMin: 21, ageMax: 400),
        Item(id: "food_adult", name: "어덜트 사료", cat: .food, price: 150, qty: 4, unit: "끼", icon: "takeoutbag.and.cup.and.straw.fill", note: "1~7살 · 이틀치", ageMin: 300, ageMax: 2700),
        Item(id: "food_adult_l", name: "어덜트 사료 대용량", cat: .food, price: 700, qty: 20, unit: "끼", icon: "shippingbox.fill", note: "1~7살 · 열흘치", ageMin: 300, ageMax: 2700),
        Item(id: "food_senior", name: "시니어 사료", cat: .food, price: 160, qty: 4, unit: "끼", icon: "takeoutbag.and.cup.and.straw.fill", note: "7살부터 · 이틀치", ageMin: 2400),
        Item(id: "food_salmon", name: "연어 어덜트 사료", cat: .food, price: 170, qty: 4, unit: "끼", icon: "fish.fill", note: "1~7살 · 이틀치 · 털 윤기", ageMin: 300, ageMax: 2700),
        Item(id: "treat", name: "간식", cat: .food, price: 120, qty: 10, unit: "개", icon: "star.fill", note: "손으로 주기 · 훈련", ageMin: 42),
        Item(id: "jerky", name: "닭가슴살 육포", cat: .food, price: 140, qty: 8, unit: "개", icon: "flame.fill", note: "손으로 주기 · 좋아하는 간식", ageMin: 70),
        Item(id: "cheese", name: "치즈 큐브", cat: .food, price: 100, qty: 12, unit: "개", icon: "square.grid.2x2.fill", note: "작은 한입 간식 · 훈련", ageMin: 56),
        Item(id: "dental", name: "덴탈 껌", cat: .food, price: 150, qty: 5, unit: "개", icon: "mouth.fill", note: "이갈이 · 치아 관리", ageMin: 90),
        Item(id: "pad", name: "배변 패드", cat: .care, price: 100, qty: 10, unit: "장", icon: "square.fill", note: "한 장에 세 번"),
        Item(id: "bag", name: "배변 봉투", cat: .care, price: 60, qty: 20, unit: "장", icon: "bag.fill", note: "치울 때 한 장"),
        Item(id: "shampoo", name: "거품 샴푸", cat: .care, price: 150, qty: 5, unit: "회", icon: "bubbles.and.sparkles.fill", note: "물 없이 씻기기", ageMin: 56),
        Item(id: "brush", name: "빗", cat: .care, price: 150, qty: 0, unit: "", icon: "comb.fill", note: "손에 쥐고 빗겨 주기"),
        Item(id: "wipes", name: "반려동물 물티슈", cat: .care, price: 80, qty: 20, unit: "장", icon: "hand.raised.fill", note: "발·얼굴 닦기 · 청결 조금", ageMin: 21),
        Item(id: "nailclip", name: "발톱깎이", cat: .care, price: 200, qty: 0, unit: "", icon: "scissors", note: "3주쯤마다 · 길면 걸을 때 딸깍딸깍 · 손에 들고 몸(발 쪽)에 대고 잠깐", ageMin: 56),
        Item(id: "earclean", name: "귀 세정제", cat: .care, price: 60, qty: 10, unit: "회", icon: "ear", note: "손에 들고 머리(귀)에 대고 문지르기 · 늘어진 귀(코카·닥스훈트)는 한 주, 다른 팸은 4주마다 · 안 하면 귀가 탐", ageMin: 56),
        Item(id: "toothpaste", name: "반려동물 치약", cat: .care, price: 60, qty: 10, unit: "회", icon: "mouth", note: "이틀에 한 번 양치 · 안 하면 치주염", ageMin: 90),
        Item(id: "bottle", name: "젖병", cat: .living, price: 100, qty: 0, unit: "", icon: "waterbottle.fill", note: "분유 먹일 때", ageMax: 60),
        Item(id: "bowl_food", name: "밥그릇", cat: .living, price: 80, qty: 0, unit: "", icon: "circle.circle.fill", note: "사료를 담는 그릇"),
        Item(id: "bowl_water", name: "물그릇", cat: .living, price: 0, qty: 0, unit: "", icon: "drop.circle.fill", note: "입양 키트 · 물은 무료"),
        Item(id: "blanket", name: "담요", cat: .living, price: 0, qty: 0, unit: "", icon: "rectangle.fill", note: "입양 키트 · 첫 잠자리"),
        Item(id: "bed", name: "방석", cat: .living, price: 350, qty: 0, unit: "", icon: "bed.double.fill", note: "푹신한 잠자리"),
        Item(id: "cushion", name: "쿠션 매트", cat: .living, price: 280, qty: 0, unit: "", icon: "square.fill.on.square.fill", note: "도톰한 누빔 매트 · 잠자리"),
        Item(id: "leash", name: "하네스와 줄", cat: .living, price: 400, qty: 0, unit: "", icon: "figure.walk", note: "산책", ageMin: 70),
        Item(id: "steps", name: "반려동물 계단", cat: .living, price: 450, qty: 0, unit: "", icon: "stairs", note: "소파·침대 곁에 붙여 두면 한 칸씩 오르내림 · 관절 보호", ageMin: 56),
        Item(id: "snuffle", name: "노즈워크 매트", cat: .living, price: 320, qty: 0, unit: "", icon: "leaf.fill", note: "매트 위에서 간식을 놓으면 털 속에 숨음 · 냄새로 찾아 먹으며 심심함을 풂", ageMin: 56),
        Item(id: "house", name: "하우스", cat: .living, price: 450, qty: 0, unit: "", icon: "house.fill", note: "들어가 쉬는 아늑한 굴 · 낮잠·놀랐을 때 숨는 곳", ageMin: 21),
        Item(id: "ball", name: "공", cat: .toy, price: 120, qty: 0, unit: "", icon: "tennisball.fill", note: "던지면 물어 옴", ageMin: 28),
        Item(id: "ball_mini", name: "작은 고무공", cat: .toy, price: 90, qty: 0, unit: "", icon: "circle.fill", note: "잘 튀는 빨간 공 · 굴리기", ageMin: 28),
        Item(id: "frisbee", name: "말랑 원반", cat: .toy, price: 180, qty: 0, unit: "", icon: "circle.dashed", note: "던지면 날아감 · 물어 옴", ageMin: 120),
        Item(id: "squeak_ball", name: "삑삑이 공", cat: .toy, price: 160, qty: 0, unit: "", icon: "speaker.wave.1.fill", note: "물면 삑 · 굴러감", ageMin: 28),
        Item(id: "rope", name: "터그 로프", cat: .toy, price: 150, qty: 0, unit: "", icon: "lasso", note: "당기기 놀이", ageMin: 42),
        Item(id: "rope_ring", name: "링 터그", cat: .toy, price: 170, qty: 0, unit: "", icon: "circle.circle", note: "둥근 고리 · 당기기 놀이", ageMin: 60),
        Item(id: "squeak", name: "삑삑이 뼈다귀", cat: .toy, price: 180, qty: 0, unit: "", icon: "speaker.wave.2.fill", note: "물면 소리가 남", ageMin: 28),
        Item(id: "chewbone", name: "씹는 뼈", cat: .toy, price: 200, qty: 0, unit: "", icon: "capsule.fill", note: "오래 씹기", ageMin: 60),
        Item(id: "antler", name: "사슴뿔 개껌", cat: .toy, price: 260, qty: 0, unit: "", icon: "leaf.fill", note: "단단해 오래 씹음", ageMin: 180),
        Item(id: "blanky", name: "블랭키씨 인형", cat: .toy, price: 300, qty: 0, unit: "", icon: "figure.stand", note: "물고 다니는 애착 인형", ageMin: 21),
        Item(id: "vaccine", name: "예방 접종", cat: .health, price: 120, qty: 1, unit: "회", icon: "syringe.fill", note: "6·9·12주, 그 뒤 해마다 · 놓치면 전염병", ageMin: 42),
        Item(id: "checkup", name: "건강 검진", cat: .health, price: 100, qty: 1, unit: "회", icon: "stethoscope", note: "해마다 한 번 · 아플 때 치료", ageMin: 21),
        Item(id: "joint", name: "관절 영양제", cat: .health, price: 60, qty: 1, unit: "달", icon: "pills.fill", note: "7살부터 · 한 달", ageMin: 2400),
        Item(id: "heartworm", name: "심장사상충 예방약", cat: .health, price: 30, qty: 1, unit: "달", icon: "heart.text.square.fill", note: "한 달에 한 번 · 놓치면 모기 철에 감염", ageMin: 56),
        Item(id: "deworm", name: "구충제", cat: .health, price: 40, qty: 1, unit: "회", icon: "cross.vial.fill", note: "4·8·12주, 그 뒤 석 달마다", ageMin: 21),
        Item(id: "probiotic", name: "유산균", cat: .health, price: 180, qty: 10, unit: "회", icon: "leaf.circle.fill", note: "장 건강 · 건강 조금", ageMin: 42),
        // ---- 고양이 (0.12.0) ----
        Item(id: "formula_cat", name: "고양이 분유", cat: .food, price: 80, qty: 8, unit: "회", icon: "drop.fill", note: "생후 4주까지 · 하루치", ageMax: 35),
        Item(id: "food_kitten", name: "키튼 사료", cat: .food, price: 150, qty: 8, unit: "끼", icon: "takeoutbag.and.cup.and.straw.fill", note: "3주~1살 · 이틀치", ageMin: 21, ageMax: 400),
        Item(id: "food_cat", name: "어덜트 고양이 사료", cat: .food, price: 150, qty: 4, unit: "끼", icon: "takeoutbag.and.cup.and.straw.fill", note: "1~7살 · 이틀치", ageMin: 300, ageMax: 2700),
        Item(id: "food_cat_l", name: "어덜트 고양이 사료 대용량", cat: .food, price: 700, qty: 20, unit: "끼", icon: "shippingbox.fill", note: "1~7살 · 열흘치", ageMin: 300, ageMax: 2700),
        Item(id: "food_cat_senior", name: "시니어 고양이 사료", cat: .food, price: 160, qty: 4, unit: "끼", icon: "takeoutbag.and.cup.and.straw.fill", note: "7살부터 · 이틀치", ageMin: 2400),
        Item(id: "cat_treat", name: "고양이 간식", cat: .food, price: 120, qty: 10, unit: "개", icon: "fish.fill", note: "참치 트릿 · 손으로 주기 · 훈련", ageMin: 56),
        // 0.13.20: 고양이가 먹는 덴탈 간식 (강아지 덴탈 껌은 강아지 전용이라 고양이는 안 먹음 — 양치 때라고 알려 놓고 고양이용이 없었음)
        Item(id: "cat_dental", name: "고양이 덴탈 트릿", cat: .food, price: 150, qty: 8, unit: "개", icon: "mouth.fill", note: "바삭한 알갱이 · 치아 관리 · 손으로 주기", ageMin: 90),
        Item(id: "litterbox", name: "모래 화장실", cat: .living, price: 300, qty: 0, unit: "", icon: "tray.fill", note: "고양이 화장실 · 모래를 부어 씀", ageMin: 21),
        Item(id: "litter", name: "고양이 모래", cat: .care, price: 120, qty: 3, unit: "포", icon: "aqi.medium", note: "화장실에 부으면 8번 · 더러워지면 새로", ageMin: 21),
        Item(id: "scratcher", name: "골판지 스크래처", cat: .living, price: 220, qty: 0, unit: "", icon: "rectangle.split.3x1.fill", note: "발톱 긁기 · 기분 전환", ageMin: 42),
        Item(id: "fountain", name: "흐르는 물그릇", cat: .living, price: 500, qty: 0, unit: "", icon: "drop.circle.fill", note: "물이 흘러 더 자주 마심(고양이는 특히) · 모두 함께 씀 · 물병으로 채움", ageMin: 35),
        Item(id: "toybox", name: "장난감 바구니", cat: .living, price: 280, qty: 0, unit: "", icon: "tray.full.fill", note: "장난감을 담아 두면 심심할 때 스스로 하나 골라 물고 나와 놂", ageMin: 56),
        Item(id: "treatball", name: "간식 굴리는 공", cat: .toy, price: 260, qty: 0, unit: "", icon: "circle.dotted", note: "공 위에서 간식을 놓으면 안에 들어감 · 코·앞발로 굴리면 하나씩 떨어짐", ageMin: 70),
        Item(id: "catnip", name: "캣닢 쿠션", cat: .toy, price: 240, qty: 0, unit: "", icon: "leaf.circle.fill", note: "냄새 맡고 핥고 물고 뒹굴다 신나게 뜀 · 한 번 하면 1~2시간 쉼 · 6개월 전엔 장난감처럼 툭툭 침", ageMin: 42),
        Item(id: "tunnel", name: "바스락 터널", cat: .toy, price: 300, qty: 0, unit: "", icon: "capsule.fill", note: "뛰어 지나가고, 안에 숨었다 튀어나와 덮침 · 어릴수록 좋아함", ageMin: 42),
        Item(id: "hammock", name: "창가 해먹", cat: .living, price: 400, qty: 0, unit: "", icon: "sun.max.fill", note: "창가에 두면 낮에 올라가 햇볕을 쬐며 바깥 구경·낮잠", ageMin: 90),
        Item(id: "laser", name: "레이저 포인터", cat: .toy, price: 150, qty: 0, unit: "", icon: "smallcircle.filled.circle", note: "손에 들고 바닥을 비추면 쫓아감 · 끝엔 진짜 장난감을 잡게 해 줘야 개운해함", ageMin: 90),
        Item(id: "cattower", name: "캣타워", cat: .living, price: 700, qty: 0, unit: "", icon: "building.2.fill", note: "층마다 뛰어 오르내리고 꼭대기 둥지에서 내려다보며 쉼", ageMin: 42),
        Item(id: "catwheel", name: "캣휠", cat: .living, price: 900, qty: 0, unit: "", icon: "circle.circle", note: "옆으로 올라타 걷거나 달리면 바퀴가 돎 · 기운 넘치는 어린·젊은 고양이, 저녁에 특히", ageMin: 120),
        Item(id: "wand", name: "낚싯대 장난감", cat: .toy, price: 180, qty: 0, unit: "", icon: "wand.and.rays", note: "손에 들고 깃털을 흔들기", ageMin: 35),
    ]
    static func item(_ id: String) -> Item? { let i = Own.item(id); return items.first { $0.id == i } }
    /// 팸마다 따로 쓰는 물건 (0.11.0): 그릇·잠자리·줄·젖병 — 이름표가 붙음
    static let personalIds: Set<String> = ["bowl_food", "bowl_water", "bed", "blanket", "cushion", "leash", "bottle"]
    static func personal(_ id: String) -> Bool { personalIds.contains(Own.item(id)) }
    /// 종류 전용 (그 밖은 모두 공용): 강아지 = 사료·분유·간식·개껌·줄, 고양이 = 사료·분유·간식·모래 화장실·모래·스크래처·낚싯대
    static let kindsOf: [String: [Kind]] = {
        var m: [String: [Kind]] = [:]
        for id in ["formula", "food_puppy", "food_adult", "food_adult_l", "food_senior", "food_salmon", "treat", "jerky", "cheese", "dental",
                   "chewbone", "antler", "leash", "heartworm"] { m[id] = [.dog] }
        for id in ["formula_cat", "food_kitten", "food_cat", "food_cat_l", "food_cat_senior", "cat_treat", "cat_dental", "litterbox", "litter", "scratcher", "wand", "cattower",
                   "catnip", "tunnel", "hammock", "laser", "catwheel"] { m[id] = [.cat] }
        return m
    }()
    /// 그 종류의 분유
    static func formula(_ k: Kind) -> String { k == .cat ? "formula_cat" : "formula" }
    static func isFormula(_ id: String) -> Bool { let i = Own.item(id); return i == "formula" || i == "formula_cat" }
    static let breedsOf: [String: [String]] = [:]
    /// 젖떼기: 이 나이(생후 5주)부터는 젖병을 먹지 않음 (분유는 4주까지, 3~5주는 젖병과 사료를 함께)
    static let weanAge: Double = 35

    // MARK: 보관함 단추 규칙 (0.13.90 — 화면과 자동 검사가 같은 규칙을 씀)
    /// 보관함에서 물건을 쓰는 길: 손에 들고 팸에게 직접(건강 관리) · 사료/모래 봉지 · 패드 · 봉투 · 꺼내 놓기(살림·장난감·손 도구) · 없음(줄·분유 — 다른 곳에서)
    enum StorageRoute: Equatable { case instant, foodbag, litterbag, pad, bag, takeOut, elsewhere }
    /// 손에 들고 팸에게 직접 쓰는 건강 관리 (0.13.86 발톱깎이·귀 세정제)
    static let instantUse: Set<String> = ["vaccine", "checkup", "joint", "wipes", "toothpaste", "heartworm", "probiotic", "deworm", "nailclip", "earclean"]
    /// 손에 꺼내 드는 도구·간식 (0.13.86 레이저 포인터)
    static let handTools: Set<String> = ["bottle", "brush", "treat", "dental", "shampoo", "wand", "laser"]
    static func storageRoute(_ id: String) -> StorageRoute? {
        guard let it = item(id) else { return nil }
        if instantUse.contains(it.id) { return .instant }
        if it.id == "leash" || isFormula(it.id) { return .elsewhere }
        if it.id == "litter" { return .litterbag }
        if it.cat == .food && !isTreat(it.id) { return .foodbag }
        if it.id == "pad" { return .pad }
        if it.id == "bag" { return .bag }
        if placeable.contains(it.id) || handTools.contains(base(it.id)) { return .takeOut }
        return nil
    }
    /// 0.13.99 꺼내고 넣을 때 나는 소리 (글 알림 대신) — 새 물건은 종류(cat)·바탕(base)으로 저절로 정해지고, 다르게 낼 것만 여기 적음.
    /// 이름은 Sounds/<이름>1.wav (자동 검사가 모든 물건의 소리 파일이 있는지 봄). 공간 밖 물건 이름(사료 봉지·물병·패드 한 장·모래 봉지)도 받음
    static func handleSound(_ id: String) -> (name: String, gain: Double) {
        let i = Own.item(id)
        switch i {
        case "foodbag": return ("kibble", -14)
        case "jug": return ("trickle", -14)
        case "padsheet", "litterbag": return ("rustle", -14)
        default: break
        }
        let b = base(i)
        switch b {
        case "bottle", "bowl_food", "bowl_water", "fountain", "nailclip", "earclean", "toothpaste", "vaccine", "checkup": return ("clink", -18)
        case "brush": return ("brush", -16)
        case "shampoo": return ("lather", -18)
        case "squeak": return ("squeak", -20)
        case "ball", "treatball": return ("bounce", -20)
        case "pad", "bag", "litter", "wipes", "blanket", "bed", "catnip", "tunnel", "hammock", "blanky", "joint", "heartworm", "deworm", "probiotic": return ("rustle", -14)
        default: break
        }
        guard let it = item(i) else { return ("thump", -20) }
        if it.cat == .food { return isTreat(i) || isFormula(i) ? ("rustle", -16) : ("kibble", -14) }
        return ("thump", -20)
    }
    // MARK: 쓰임 갈래 (0.14.12 — 형선 원칙, 화면과 자동 검사가 같은 표를 씀)
    /// 비소모품: 한 번 꺼내면 넣기 전까지 그대로 (여러 팸에게 이어 씀) ·
    /// 패키지: 한 번 쓰면 끝 — 다 쓴 것은 놓으면 휴지통으로 (봉투·패드·물티슈·주사기·검진 도구·모래 봉지) ·
    /// 남는 것 없는 패키지: 효과만 (간식·약 — 먹으면 끝) ·
    /// 한 통: 한 통에 든 번만큼 이어 씀 (여러 팸에게도). 남았으면 놓으면 바닥에 떨어져 그대로, 다 쓴 통은 놓으면 휴지통으로. 새 통은 다시 꺼냄
    enum UseKind: String, Equatable { case durable, pack, packGone, can }
    static let packItems: Set<String> = ["pad", "bag", "wipes", "vaccine", "checkup", "litter"]
    static let packGoneItems: Set<String> = ["deworm", "heartworm", "joint", "probiotic"]
    static let canItems: Set<String> = ["shampoo", "earclean", "toothpaste"]
    static func useKind(_ id: String) -> UseKind {
        let i = Own.item(id)
        guard let it = item(i) else { return .durable }
        if it.permanent { return .durable }
        if isTreat(i) || packGoneItems.contains(i) { return .packGone }
        if packItems.contains(i) { return .pack }
        if canItems.contains(i) || it.cat == .food { return .can }        // 사료·분유: 한 봉지·한 통
        return .pack
    }
    /// 한 통에 든 번 (사료 = 끼, 샴푸·치약·귀 세정제 = 회)
    static func perCan(_ id: String) -> Int { max(1, item(Own.item(id))?.qty ?? 1) }

    /// 물건 소리 (0.14.12): 글 알림 대신 모든 쓰임에 소리 — 꺼낼 때(handleSound)·넣을 때·효과가 들 때·쓰는 중·마쳤을 때·안 될 때·휴지통·바닥에 떨어질 때.
    /// 이름은 Sounds/<이름>1.wav (자동 검사가 모든 물건·모든 때의 소리 파일이 있는지 봄)
    enum SoundAt: CaseIterable { case takeOut, putAway, apply, using, done, deny, trash, drop }
    static func sound(_ id: String, _ at: SoundAt) -> (name: String, gain: Double) {
        let i = Own.item(id), b = base(i)
        let food = item(i)?.cat == .food && !isTreat(i)
        switch at {
        case .takeOut: return handleSound(id)
        case .putAway: return ("stow", -16)
        case .deny: return ("deny", -12)
        case .trash: return ("rustle", -14)                 // 휴지통 뚜껑이 닫힐 땐 thump (discard)
        case .drop:
            if b == "ball" || b == "squeak" || b == "treatball" { return ("bounce", -18) }
            if i == "foodbag" || food || i == "padsheet" || i == "pad" || i == "bag" || i == "litterbag" || i == "litter" || i == "wipes" { return ("thump", -20) }
            return ("drop", -16)
        case .using:
            if i == "foodbag" || food { return ("kibble", -10) }
            if i == "jug" { return ("pour", -12) }
            if b == "shampoo" || i == "earclean" { return ("lather", -16) }
            if i == "nailclip" { return ("clink", -20) }
            if i == "litterbag" || i == "litter" { return ("kibble", -14) }
            return ("brush", -16)
        case .apply:
            if b == "shampoo" || i == "earclean" || i == "toothpaste" { return ("squirt", -14) }
            if isTreat(i) { return ("chomp", -14) }
            return ("chime", -14)
        case .done:
            if i == "foodbag" || i == "jug" || food { return ("clink", -14) }
            return ("chime", -14)
        }
    }

    /// 모래 한 번 깔면 쓰는 번 (화장실 덩어리 수와 같음)
    static let litterPer = 8
    /// 볼일을 보지 않는 곳 (0.13.91): 쉬는 곳(잠자리·담요·쿠션·하우스·캣타워·해먹)과 먹는 곳(그릇·물그릇·노즈워크) — 실제 개·고양이는 제 잠자리·밥자리를
    /// 더럽히지 않음. 화장실·패드 위에서 쉬지 않는 것(0.13.x)과 짝
    /// 0.14.65: 이름을 하나씩 적던 것(계단·터널이 빠져 있었음) → 꺼내 놓는 것 중 장난감·손 도구·볼일 보는 곳이 아닌 모든 바닥 살림
    static var noPotty: Set<String> { placeable.subtracting(toys).subtracting(["catnip", "wand", "laser"]).subtracting(pottyPlaces) }
    /// 볼일 보는 곳 — 바닥 살림 중 자국이 놓여도 되는 것은 이것뿐
    static let pottyPlaces: Set<String> = ["pad", "litterbox"]
    /// 공간에 꺼내 놓는 것
    static let placeable: Set<String> = ["bowl_food", "bowl_water", "blanket", "bed", "pad", "ball", "rope", "squeak", "chewbone", "blanky", "steps",
                                         "cushion", "ball_mini", "frisbee", "squeak_ball", "rope_ring", "antler", "litterbox", "scratcher", "wand",
                                         "snuffle", "house", "cattower",      // 0.13.83
                                         "fountain", "toybox", "treatball", "catnip", "tunnel", "hammock", "catwheel", "laser"]    // 0.13.84   // 0.13.26: 낚싯대도 장난감이라 꺼내 둔 자리에 그대로
    static let toys: [String] = ["ball", "rope", "squeak", "chewbone", "blanky", "ball_mini", "frisbee", "squeak_ball", "rope_ring", "antler", "treatball"]
    /// 같은 방식으로 쓰는 물건의 바탕 종류 (0.10.7 새 물건): 생김새는 저마다, 강아지와 노는 방식은 바탕 물건과 같음
    static let baseOf: [String: String] = ["jerky": "treat", "cheese": "treat", "ball_mini": "ball", "frisbee": "ball", "squeak_ball": "squeak",
                                           "rope_ring": "rope", "antler": "chewbone", "cushion": "blanket", "cat_treat": "treat", "cat_dental": "dental"]
    static func base(_ id: String) -> String { let i = Own.item(id); return baseOf[i] ?? i }
    /// 손으로 주는 간식 (사료 봉지로 붓는 것이 아님)
    /// 그 종류가 쓸 수 있는 물건인지 (종류 전용이 아니면 모두)
    static func forKind(_ id: String, _ k: Kind) -> Bool { kindsOf[Own.item(id)]?.contains(k) ?? true }
    static func isTreat(_ id: String) -> Bool { let b = base(id); return b == "treat" || b == "dental" }
    /// 나이·종류에 맞는 먹을 것 (앞이 먼저)
    static func foodFor(_ age: Double, _ k: Kind = .dog) -> [String] {
        if k == .cat {
            if age < 21 { return ["formula_cat"] }
            if age < 35 { return ["formula_cat", "food_kitten"] }
            if age < 330 { return ["food_kitten"] }
            if age < 2555 { return ["food_cat", "food_cat_l", "food_kitten"] }
            return ["food_cat_senior", "food_cat", "food_cat_l"]
        }
        if age < 21 { return ["formula"] }
        if age < 35 { return ["formula", "food_puppy"] }
        if age < 330 { return ["food_puppy"] }
        if age < 2555 { return ["food_adult", "food_salmon", "food_adult_l", "food_puppy"] }
        return ["food_senior", "food_adult", "food_salmon", "food_adult_l"]
    }
}

// MARK: - 욕구 고리 설명 (비전 카드·메인 메뉴·아이폰에서 고리를 누르면 같은 글)
enum NeedInfo {
    static func key(_ label: String) -> String {
        ["밥": "food", "물": "water", "기운": "energy", "배변": "potty", "놀이": "fun", "사랑": "love", "청결": "clean", "건강": "health"][label] ?? label
    }

    /// 앞으로 처음 그렇게 되는 때 (10분씩 흘려 봄, 최대 하루). 지금 이미 그러면 0
    static func first(_ p0: PetState, within h: Double = 24, _ f: (PetState) -> Bool) -> Double? {
        if f(p0) { return 0 }
        var p = p0
        let now = Date().timeIntervalSince1970
        var t = now
        while t < now + h * 3600 {
            t += 600
            p.catchUp(t, risk: false)
            if f(p) { return t - now }
        }
        return nil
    }

    static func later(_ sec: Double) -> String {
        if sec < 50 * 60 { return "\(max(10, Int(sec / 600) * 10))분쯤 뒤" }
        let h = sec / 3600
        if h < 10 { return "\(Int(h.rounded()))시간쯤 뒤" }
        let d = Date(timeIntervalSince1970: Date().timeIntervalSince1970 + sec)
        let c = Calendar.current.dateComponents([.hour], from: d)
        let today = Calendar.current.isDateInToday(d)
        return (today ? "오늘 " : "내일 ") + "\(c.hour ?? 0)시쯤"
    }

    /// 다음 예방 접종 때 (생후 6·9·12주, 그 뒤 해마다)
    static func nextVaccine(_ n: Int) -> Double { Care.vaccineAt(n) }

    static func text(_ p: PetState, _ key: String) -> String {
        // 그 팸 그 고리에 알릴 것(사고 등)이 있으면 맨 앞에 (0.13.9)
        // 0.13.97: 알릴 것만 (뒤에 '괜찮아요' 같은 평소 말을 붙이면 '산책이 부족해요 · 괜찮아요'처럼 앞뒤가 안 맞았음)
        if let n = PetNote.get(p, key) { return n }
        return body(p, key)
    }
    private static func body(_ p: PetState, _ key: String) -> String {
        let age = p.age()
        let cat = p.breed.kind == .cat
        let st = Stage.of(age, p.breed.kind)
        let grown = st.rawValue >= Stage.social.rawValue
        // 0.13.55 문구 정리 (사용자: 늘 같은 말·'내일 몇 시쯤'·훈련 %·'곧 볼일' 같은 할 일 없는 말은 빼고, 보고 무언가 할 말만):
        // 고리마다 '지금 상태' 한마디 + 내가 해 줄 것이 있을 때만 그 일. 시간 예고·늘 붙던 안내는 뺌
        switch key {
        case "food":
            if age < 21 { return p.food < 0.3 ? "젖을 찾아요 · 젖병을 입에 대 주세요" : "배불러요" }
            let bowl = p.foodBowl
            if bowl <= 0.05 { return p.food < 0.4 ? "배고파요 · 밥그릇에 사료를 부어 주세요" : "밥그릇이 비었어요 · 사료를 부어 두세요" }
            return p.food < 0.25 ? "배고파요" : "배불러요"
        case "water":
            if !grown || age < 21 { return "아직 젖만 먹어요" }
            if p.waterBowl <= 0.05 { return p.water < 0.4 ? "목말라요 · 물그릇에 물을 부어 주세요" : "물그릇이 비었어요 · 물을 부어 두세요" }
            return p.water < 0.25 ? "목말라요" : "괜찮아요"
        case "energy":
            return p.asleep ? "자고 있어요" : (p.energy > 0.6 ? "기운이 넘쳐요" : (p.energy > 0.3 ? "깨어 있어요" : "졸려 해요"))
        case "potty" where cat:
            var a: [String] = []
            if !p.placed.contains("litterbox") { a.append(p.has("litterbox") ? "모래 화장실을 꺼내 두세요" : "모래 화장실이 없어요 · 상점에서 살 수 있어요") }
            else if p.litterUses <= 0 { a.append(p.count("litter") > 0 ? "모래 화장실이 더러워요 · 모래를 갈아 주세요" : "모래 화장실이 더러워요 · 고양이 모래가 필요해요") }
            if p.myPoops > 0 { a.append("바닥에 실수했어요 · 치워 주세요") }
            return a.isEmpty ? "괜찮아요" : a.joined(separator: " · ")
        case "potty":
            var a: [String] = []
            if !p.placed.contains("pad") { a.append(p.count("pad") > 0 ? "패드를 깔아 주세요" : "패드가 없어요 · 상점에서 살 수 있어요") }
            else if p.padTears > 0 { a.append("새 패드로 갈아 주세요") }
            else if p.padUses <= 0 { a.append("패드가 가득 찼어요 · 새 패드로 갈아 주세요") }
            if p.myPoops > 0 { a.append("바닥에 실수했어요 · 치워 주세요") }
            return a.isEmpty ? "괜찮아요" : a.joined(separator: " · ")
        case "fun":
            if !grown { return "아직 놀기엔 어려요" }
            if p.fun < 0.3 { return cat ? "심심해해요 · 낚싯대로 놀아 주세요" : "심심해해요 · 장난감으로 놀아 주세요" }
            return p.fun > 0.7 ? "신나요" : "괜찮아요"
        case "love":
            if p.love < 0.3 { return "서먹해해요 · 쓰다듬고 안아 주거나 함께 나가 주세요" }
            return p.love > 0.7 ? "사랑받고 있어요" : "괜찮아요"
        case "clean":
            if p.clean > 0.7 { return "깨끗해요" }
            if age < 56 { return "꼬질꼬질해요 · 물티슈로 닦아 주세요" }
            return p.clean > 0.4 ? "꼬질꼬질해요 · 빗질해 주세요" : "많이 더러워요 · 거품 샴푸로 씻겨 주세요"
        default:
            // 0.13.8: 앓는 병·챙길 때가 된 것(늦은 것 먼저)을 모두 — 건강 고리를 누르지 않아도 알림·표시로 먼저 알려 줌
            // 0.14.8 (사용자): 할 일만 짧게 — 괄호 설명(치약이나 덴탈 껌·덮인 귀라 한 주마다·한 달에 한 번)·'해마다'·'다음 접종 …'은 뺌 (접종은 때가 되면 알림)
            var a: [String] = []
            if let i = Care.ills[p.ill] { a.append("\(i.name)에 걸렸어요 · \(i.sign) · \(i.cure)") }
            else { a.append(p.health > 0.7 ? "건강해요" : (p.health > 0.4 ? "기운이 없어요" : "아파요 · 밥·물을 챙겨 주세요")) }
            for d in Care.dues(p) { a.append(d.late ? d.text + " (늦었어요)" : d.text) }
            return a.joined(separator: " · ")
        }
    }
}

// MARK: - 건강 관리 (0.13.8)
// 예방 접종·심장사상충 예방약·구충제·양치·건강 검진·관절 영양제. 때가 되면 알리고(비전 알림·아이폰 알림·건강 고리),
// 놓치면 실제처럼 병이 생길 수 있음. 앓는 동안은 밥을 덜 먹고 기운이 없어 잠이 늘고 건강이 떨어짐 — 동물병원(건강 검진)이나 약으로 나음.
// 제때 챙기면 건강이 더 잘 회복됨. 나이는 모두 '팸 나이(일)'
enum Care {
    struct Due: Equatable { let id: String; let item: String; let text: String; let late: Bool }
    /// 병: 이름 · 보이는 모습 · 낫는 법
    static let ills: [String: (name: String, sign: String, cure: String)] = [
        "infect": ("전염병", "열이 나고 밥을 거의 안 먹으며 축 처져 잠만 자요", "건강 검진(동물병원)에서 치료"),
        "heartworm": ("심장사상충", "조금만 움직여도 숨차 하고 기침을 하며 쉽게 지쳐요", "건강 검진(동물병원)에서 치료"),
        "worms": ("기생충", "밥을 먹어도 자꾸 배고파하고 배탈로 지저분해져요", "구충제"),
        "teeth": ("치주염", "입 냄새가 나고 딱딱한 걸 씹기 싫어해 밥을 덜 먹어요", "건강 검진(스케일링)"),
        "ear": ("외이염", "머리를 자주 털고 뒷발로 귀를 긁어요", "귀 세정제나 건강 검진"),
    ]
    // 0.14.33 (형선님 12/21 7번 — 1안 '손질은 현실, 의료는 나이'): 나이는 현실 하루에 수명(년)만큼(13~15일) 흐르는데, 귀·양치·발톱·심장사상충까지
    // 팸 나이로 세어 늘어진 귀는 현실 하루에 두 번, 양치는 날마다, 심장사상충 약은 2.3일마다 챙길 때가 왔음.
    // 규칙 하나: 며칠·몇 주마다 하는 손질과 매달 먹는 약은 **현실 날짜**로 되풀이 (처음 시작하는 때만 팸 나이 — 발톱 생후 60일 등).
    // 자람에 묶인 의료(기초 접종 6·9·12주, 구충 4·8·12주와 그 뒤 석 달, 해마다 추가 접종·검진, 노견 관절)는 그대로 팸 나이.
    // 나이로 바꿔 셈: 현실 n일 = 팸 나이 n × 그 종 나이 빠르기 (Breed.rate) — 그래서 저장 값(마지막으로 챙긴 나이)은 그대로 씀
    /// 현실 날짜 되풀이 (일): 발톱 3주 · 늘어진 귀 1주 · 다른 귀 4주 · 양치 이틀 · 심장사상충 한 달
    static let nailDays = 21.0, earDropDays = 7.0, earDays = 28.0, teethDays = 2.0, heartwormDays = 30.0
    /// 현실 n일이 팸 나이로 몇 날인지
    static func realDays(_ n: Double, rate: Double) -> Double { n * max(1, rate) }
    /// 발톱 (0.13.84): 생후 60일부터, 그 뒤 현실 3주마다 (0.14.33)
    static func nailAt(_ last: Double, rate: Double) -> Double { last < 0 ? 60 : max(60, last + realDays(nailDays, rate: rate)) }
    /// 귀: 늘어진 귀(코카·닥스훈트)는 현실 한 주, 다른 팸은 현실 4주마다 (0.14.33)
    static func earAt(_ last: Double, drop: Bool, rate: Double) -> Double { last < 0 ? 60 : max(60, last + realDays(drop ? earDropDays : earDays, rate: rate)) }

    /// 다음 예방 접종 나이: 생후 6·9·12주(기초 접종 세 번), 그 뒤 해마다 추가 접종
    static func vaccineAt(_ n: Int) -> Double { n < 3 ? [42, 63, 84][n] : 84 + 365 * Double(n - 2) }
    /// 다음 구충 나이: 4·8·12주, 그 뒤 석 달마다
    static func dewormAt(_ last: Double) -> Double {
        if last < 0 { return 28 }
        if last < 84 { return [56.0, 84.0].first { $0 > last + 14 } ?? last + 90 }
        return last + 90
    }
    /// 심장사상충 예방약: 생후 56일부터, 그 뒤 현실 한 달마다 (0.14.33 — 모기 철도 현실 달력이라 같이 맞음)
    static func heartwormAt(_ last: Double, rate: Double) -> Double { last < 0 ? 56 : last + realDays(heartwormDays, rate: rate) }
    static func checkupAt(_ last: Double) -> Double { last < 0 ? 180 : last + 365 }
    /// 첫 양치 알림은 생후 180일 (0.13.22: 0.13.8 전부터 키우던 팸은 그때 나이를 '양치한 때'로 두어, 아기 고양이도 2주 뒤에 알림이 떴음 → 언제든 180일 전엔 안 알림)
    /// 0.14.33: 그 뒤 현실 이틀마다
    static func teethAt(_ last: Double, rate: Double) -> Double { last < 0 ? 180 : max(180, last + realDays(teethDays, rate: rate)) }

    /// 지금 챙겨야 할 것 (늦은 것 먼저)
    static func dues(_ p: PetState, ag: Double? = nil, now: Double = Date().timeIntervalSince1970) -> [Due] {
        let a = ag ?? p.age(now)
        let dog = p.breed.kind == .dog
        let rt = p.breed.rate
        var r: [Due] = []
        func add(_ id: String, _ item: String, _ at: Double, _ grace: Double, _ txt: String) {
            // 0.13.22: 그 물건을 쓸 수 있는 나이 전엔 알리지 않음 — 알림은 떴는데 물건은 어려서 못 쓰는 일이 없게
            let at = max(at, Catalog.item(item)?.ageMin ?? 0)
            guard a >= at else { return }
            r.append(Due(id: id, item: item, text: txt, late: a >= at + grace))
        }
        add("vaccine", "vaccine", vaccineAt(p.vaccines), 7, p.vaccines < 3 ? "예방 접종 \(p.vaccines + 1)차를 맞힐 때예요" : "추가 접종 때예요")
        add("deworm", "deworm", dewormAt(p.dewormAge), 14, "구충제를 먹일 때예요")
        // 현실 날짜로 되풀이하는 것은 늦음도 현실 날짜로 (심장사상충 일주일 · 양치 이틀 · 발톱 일주일 · 귀 사흘·두 주)
        if dog { add("heartworm", "heartworm", heartwormAt(p.heartwormAge, rate: rt), realDays(7, rate: rt), "심장사상충 예방약을 먹일 때예요") }
        add("teeth", "toothpaste", teethAt(p.teethAge, rate: rt), realDays(2, rate: rt), "양치해 줄 때예요")
        add("checkup", "checkup", checkupAt(p.checkupAge), 30, "건강 검진 때예요")
        add("nails", "nailclip", nailAt(p.nailAge, rate: rt), realDays(7, rate: rt), "발톱을 깎아 줄 때예요")
        let ck = p.breed.dropEars           // 0.14.22: 늘어진 귀(코카·닥스훈트) — 전엔 코카만 봐 닥스훈트 귀 닦기가 30일마다였음
        add("ears", "earclean", earAt(p.earAge, drop: ck, rate: rt), realDays(ck ? 3 : 14, rate: rt), "귀를 닦아 줄 때예요")
        if Stage.of(a, p.breed.kind) == .senior && p.jointUntil < now {
            r.append(Due(id: "joint", item: "joint", text: "관절 영양제가 필요해요", late: true))
        }
        return r.sorted { $0.late && !$1.late }
    }

    /// 때를 놓친 만큼 병에 걸릴 수 있음 (h 시간 동안). 이미 앓으면 그대로
    static func risk(_ p: inout PetState, ag: Double, h: Float, month: Int) {
        guard p.ill.isEmpty, ag >= 21 else { return }
        let dog = p.breed.kind == .dog
        let rt = p.breed.rate
        let baby = ag < 120
        var c: [(String, Float)] = []
        // 접종을 놓치면: 전염병 (어릴수록 위험 — 어린 강아지 파보·홍역, 아기 고양이 범백)
        if ag >= max(vaccineAt(p.vaccines), p.careFrom) + 7 { c.append(("infect", (baby ? 0.0025 : 0.0008) * (p.vaccines == 0 ? 1.5 : 1))) }
        // 심장사상충: 모기 철(4~11월)에 예방약을 놓치면 (고양이는 드묾)
        let mosquito: Float = (4...11).contains(month) ? 1 : 0.15
        // 약을 쓸 수 있는 나이 전엔 놓친 게 아님 (0.13.23)
        // 0.14.33: 현실 날짜로 되풀이하는 것은 병이 생기기 시작하는 늦음도 현실 날짜 (심장사상충 두 주 · 양치 일주일 · 귀 일주일)
        if dog && ag >= max(heartwormAt(p.heartwormAge, rate: rt), p.careFrom, Catalog.item("heartworm")?.ageMin ?? 0) + realDays(14, rate: rt) { c.append(("heartworm", 0.0005 * mosquito)) }
        if ag >= max(dewormAt(p.dewormAge), p.careFrom) + 14 { c.append(("worms", baby ? 0.0015 : 0.0007)) }
        if ag >= max(teethAt(p.teethAge, rate: rt), p.careFrom) + realDays(7, rate: rt) && ag >= 365 { c.append(("teeth", 0.0004 * (ag > 2400 ? 2 : 1))) }
        // 귀: 덮인 귀(코카)는 닦지 않으면 외이염이 잘 생김, 다른 팸은 드묾 (0.13.84)
        let ck = p.breed.dropEars
        if ag >= max(earAt(p.earAge, drop: ck, rate: rt), p.careFrom) + realDays(7, rate: rt) { c.append(("ear", ck ? 0.0008 : 0.0001)) }
        for (id, perH) in c where Float.random(in: 0...1, using: &Rng.g) < perH * h {
            p.ill = id
            p.illSince = ag
            return
        }
    }

    struct Effect {
        var hunger: Float = 1       // 배고파지는 빠르기
        var appetite: Float = 1     // 그릇의 밥을 먹으러 가는 문턱 (작을수록 덜 먹음)
        var drain: Float = 1        // 깨어 있을 때 기운 닳는 빠르기
        var energyCap: Float = 1    // 기운 최대
        var healthLoss: Float = 0   // 시간당 건강 감소
        var floor: Float = 0.2      // 건강이 이 밑으로는 안 내려감
        var recover: Float = 1      // 건강 회복 빠르기
        var messy: Float = 0        // 시간당 청결 감소 (배탈)
        var lethargic = false       // 축 처져 잠이 늚
    }
    static func effect(_ p: PetState, ag: Double, now: Double = Date().timeIntervalSince1970) -> Effect {
        var e = Effect()
        switch p.ill {
        case "infect": e.hunger = 0.6; e.appetite = 0.35; e.drain = 2.0; e.energyCap = 0.4; e.healthLoss = 0.012; e.floor = 0.2; e.lethargic = true
        case "heartworm": e.drain = 1.8; e.energyCap = 0.7; e.healthLoss = 0.003; e.floor = 0.35
        case "worms": e.hunger = 1.5; e.healthLoss = 0.003; e.floor = 0.4; e.messy = 0.006
        case "teeth": e.appetite = 0.7; e.healthLoss = 0.002; e.floor = 0.5
        case "ear": e.healthLoss = 0.0015; e.floor = 0.55
        default:
            // 제때 다 챙기면 건강이 더 잘 회복되고, 늦은 게 많을수록 덜
            let late = dues(p, ag: ag, now: now).filter { $0.late }.count
            e.recover = late == 0 ? 1.3 : max(0.5, 1 - 0.15 * Float(late))
        }
        // 늙었는데 관절 영양제가 없으면 움직일 때 더 지침
        if Stage.of(ag, p.breed.kind) == .senior && p.jointUntil < now { e.drain *= 1.25 }
        return e
    }

    /// 물건을 썼을 때 (보관함에서 그 팸 몫으로 꺼내 손으로 씀 · 덴탈 껌을 먹음)
    static func apply(_ id: String, to p: inout PetState) {
        let a = p.age()
        switch id {
        case "vaccine": p.vaccines += 1; p.health = min(1, p.health + 0.05)
        case "deworm": p.dewormAge = a; if p.ill == "worms" { p.ill = "" }; p.health = min(1, p.health + 0.05)
        case "heartworm": p.heartwormAge = a; p.health = min(1, p.health + 0.03)
        case "toothpaste", "dental": p.teethAge = a; p.health = min(1, p.health + 0.02)
        case "checkup":
            // 동물병원: 앓던 병을 치료하고 (기생충은 구충제도 함께 처방), 이가 안 좋으면 스케일링
            p.checkupAge = a
            if p.ill == "worms" { p.dewormAge = a }
            if p.ill == "teeth" { p.teethAge = a }
            if p.ill == "ear" { p.earAge = a }
            p.ill = ""
            p.health = min(1, p.health + 0.15)
        case "joint": p.jointUntil = Date().timeIntervalSince1970 + 30 / p.breed.rate * 86400; p.health = min(1, p.health + 0.05)
        case "nailclip": p.nailAge = a; p.health = min(1, p.health + 0.01)
        case "earclean": p.earAge = a; if p.ill == "ear" { p.ill = "" }; p.health = min(1, p.health + 0.02)
        default: break
        }
    }

    /// 이 팸에게 지금 쓸 만한지 (0.13.10): 챙길 때가 된 것·앓는 병을 고치는 것·늘 써도 되는 것(물티슈·유산균)만.
    /// 아니면(때가 아직 아님·종류가 다름·아직 어림) 손에 든 채 대도 아무 일도 없고 물건도 그대로 — 필요한 팸에게 쓰면 됨
    static func needs(_ id: String, _ p: PetState) -> Bool {
        if let it = Catalog.item(id), !it.fits(p) { return false }
        let a = p.age()
        let due = Set(dues(p).map(\.id))
        switch id {
        case "vaccine": return due.contains("vaccine")
        case "deworm": return due.contains("deworm") || p.ill == "worms"
        case "heartworm": return due.contains("heartworm")
        case "toothpaste": return a >= (Catalog.item(id)?.ageMin ?? 90)     // 0.13.21: 상점(생후 90일부터)과 같게 — 예전 120일은 상점과 달랐음
        case "checkup": return due.contains("checkup") || !p.ill.isEmpty
        case "joint": return due.contains("joint")
        case "probiotic": return a >= 21
        case "wipes": return true
        case "nailclip": return due.contains("nails")
        case "earclean": return due.contains("ears") || p.ill == "ear"
        default: return false
        }
    }

    /// 0.13.21: 대도 아무 일 없을 때 이유 (예전엔 말없이 아무 일도 없어 되는지 안 되는지 알 수 없었음)
    static func whyNot(_ id: String, _ p: PetState) -> String {
        guard let it = Catalog.item(id) else { return "" }
        // 받침 있으면 앞 것, 없으면 뒤 것 (타샤는 / 치약은 / 구충제는)
        func j(_ w: String, _ yes: String, _ no: String) -> String {
            guard let c = w.unicodeScalars.last?.value, c >= 0xAC00, c <= 0xD7A3 else { return w + no }
            return w + ((c - 0xAC00) % 28 == 0 ? no : yes)
        }
        if !it.fits(p) { return "\(p.name)에게는 쓰지 않는 물건이에요" }
        if p.age() < it.ageMin { return "\(j(p.name, "은", "는")) 아직 어려요 — \(j(it.name, "은", "는")) 생후 \(Int(it.ageMin))일부터 (\(max(1, Int((it.ageMin - p.age()).rounded(.up))))일 남음)" }
        return "\(j(p.name, "은", "는")) 지금은 \(j(it.name, "이", "가")) 필요 없어요 — 때가 되면 알려 드려요"
    }

    /// 건강 고리·알림에 쓰는 한 줄
    static func summary(_ p: PetState, now: Double = Date().timeIntervalSince1970) -> String? {
        if let i = ills[p.ill] { return "\(i.name)에 걸렸어요 — \(i.sign) · \(i.cure)이 필요해요" }
        if let d = dues(p, now: now).first { return d.late ? d.text + " (늦었어요)" : d.text }
        return nil
    }
}


// MARK: - 팸 하나에 대한 알림 (0.13.9)
// 건강 관리(앓음·챙길 때)와 사고 같은 '이 팸 이야기'는 창 전체 알림으로 띄우지 않고 그 팸의 해당 고리에 점을 찍고,
// 고리를 누르면 내용이 나옴 (비전 메뉴·비전 공간 카드·아이폰 같은 규칙)
enum PetNote {
    nonisolated(unsafe) private static var all: [String: (text: String, until: Double)] = [:]
    static func set(_ pid: String, _ key: String, _ text: String, for sec: Double = 3600) {
        all[pid + "/" + key] = (text, Date().timeIntervalSince1970 + sec)
    }
    static func get(_ pid: String, _ key: String) -> String? {
        guard let n = all[pid + "/" + key], n.until > Date().timeIntervalSince1970 else { return nil }
        return n.text
    }
    /// 0.13.46: 그 고리 게이지가 이미 넉넉하면(75% 넘음) 알림은 끝난 것 — 놀이를 다 채웠는데 '놀이가 더 필요해요'가 남아 있었음
    static func get(_ p: PetState, _ key: String) -> String? {
        let v: Float? = ["food": p.food, "water": p.water, "energy": p.energy, "potty": p.potty, "fun": p.fun, "love": p.love, "clean": p.clean][key]
        if let v, v >= 0.75 { all[p.id + "/" + key] = nil; return nil }
        return get(p.id, key)
    }
    /// 고리 점 색: 건강 — 앓으면 빨강, 챙길 때가 되면 주황 / 그 밖 — 알릴 것이 있으면 주황
    static func badge(_ p: PetState, _ key: String) -> Color? {
        if key == "health" {
            if !p.ill.isEmpty { return .red }
            if !Care.dues(p).isEmpty { return .orange }
        }
        return get(p, key) != nil ? .orange : nil
    }
}


/// 성별 기호 + 종 · 자람 (0.14.15): 비전 홈 카드와 아이폰 정보에 같은 모양으로. 남자아이 파랑, 여자아이 분홍 기호
struct PetTag: View {
    let pet: PetState
    var font: Font = .callout
    var body: some View {
        HStack(spacing: 5) {
            Text(pet.sexMark).fontWeight(.heavy)
                .foregroundStyle(pet.male ? Color(red: 0.50, green: 0.74, blue: 1.0) : Color(red: 1.0, green: 0.58, blue: 0.74))
                .accessibilityLabel(pet.male ? "남자아이" : "여자아이")
            Text(pet.tagText).lineLimit(1).minimumScaleFactor(0.8)
        }
        .font(font)
    }
}
