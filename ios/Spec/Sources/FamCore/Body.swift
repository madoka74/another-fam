import Foundation
import simd

/// 팸 몸 치수 (0.13.90 — 팸 몸에 관한 하나뿐인 기준).
/// 물건 곁에 서기·물건과 겹침·하우스·터널에 들어갈 수 있나·계단 한 칸에 서나·뛰는 길 검사가 모두 이것 하나를 씀.
/// 값은 모델(dog.bin·cat.bin)을 선 자세로 재서 얻은 크기(크기 g = 1 일 때)에 크기를 곱한 것 — 꼬리는 뺌.
/// 코카스패니얼은 말티즈 뼈대 × 크기(다 크면 1.55)라 같은 비율을 씀.
/// 새 팸 종류를 넣을 땐 여기에 그 모델의 잰 값을 넣으면 모든 물건 규칙·검사가 그대로 따라감
struct PetBody: Sendable, Equatable, CustomStringConvertible {
    var cat: Bool
    var cocker: Bool = false
    var g: Float
    /// 0.14.33 (형선님 12/21 3번 '대부분 신생아들에서'): 아기 몸 비율. 위 값은 다 큰 몸 비율 × 크기라, 머리가 크고(1.3~1.4배) 다리가 짧고(0.5배)
    /// 몸통이 통통한(1.12배) 아기는 실제 코끝이 11~17%, 몸 폭이 12~15% 더 나와 있고 키는 6~20% 낮았음 (모델 6종을 앱과 같은 셈으로 잰 값).
    /// 앱은 그 팸의 모델을 지금 나이 비율로 재서 다 큰 몸 대비 배수를 넣음 (DogData.babyShape) — 다 크면 모두 1 이라 전과 같음
    struct Shape: Sendable, Equatable {
        var nose: Float = 1, halfW: Float = 1, height: Float = 1
        /// 0.14.43 엉덩이 끝 배수 — 아기 비율 × (다 큰 몸이 기본 값보다 길면 그만큼, 1 ~ 1.3). 몸을 사진대로 늘린 닥스훈트(.171)·벵갈(.154)·샴(.148)은
        /// 엉덩이 끝이 기본 값(개 .157·고양이 .146)보다 뒤라 뒤로 물러설 때 엉덩이가 물건에 들어갔음. 모델을 재서 넣으므로 종마다 적은 값 없음
        var rear: Float = 1
    }
    var k = Shape()

    /// 몸 가운데 → 엉덩이 끝
    var rear: Float { (cat ? 0.146 : 0.157) * g * k.rear }
    /// 몸 가운데 → 코끝 (서서 앞을 볼 때)
    var nose: Float { (cat ? 0.178 : 0.222) * g * k.nose }
    /// 몸 가운데 → 가슴·앞발 앞 (머리가 위로 넘어가는 낮은 물건에 닿는 앞 끝)
    var chest: Float { 0.12 * g }
    /// 몸 가운데 → 뒷발 뒤끝 (낮은 물건에 닿는 뒤 끝 — 엉덩이는 넘어가도 뒷발은 바닥에 있음). 뼈로 잰 선 자세 뒷발끝 0.124 + 발·털 (0.14.0)
    var hindPaw: Float { 0.14 * g }
    /// 몸 가운데 → 고개 숙인 입
    var mouth: Float { 0.185 * g * k.nose }
    /// 선 몸 반폭 (털 포함)
    var halfW: Float { (cat ? 0.083 : 0.075) * g * k.halfW }
    /// 누운 몸 반폭 (다리·배가 퍼짐)
    var lyingHalfW: Float { (cat ? 0.105 : 0.10) * g * k.halfW }
    /// 선 키 (귀·털 끝까지)
    var height: Float { 0.28 * g * k.height }
    /// 누운 키
    var lyingHeight: Float { 0.17 * g * k.height }
    /// 앞발 ~ 뒷발 (네 발이 한 면에 서려면 그 면이 이만큼 깊어야)
    var pawSpan: Float { 0.20 * g }
    var length: Float { rear + nose }
    /// 바구니에 고개 넣기 자세(box_reach — tools/dog_anim.py 의 뼈로 잰 값, 0.13.96): 몸 가운데에서 머리 관절·입까지 앞·높이.
    /// 가슴을 벽에 대고 목을 빼 넘길 때 머리 관절이 벽 위를 넘고 입은 벽 안쪽 바닥 가까이로 내려감
    var reachHead: SIMD2<Float> { SIMD2<Float>(cat ? 0.141 : 0.151, cat ? 0.117 : 0.122) * g }
    var reachMouth: SIMD2<Float> { SIMD2<Float>(cat ? 0.154 : 0.159, cat ? 0.055 : 0.058) * g }
    /// 바구니 안쪽 멀리(box_far, 0.13.98): 목을 앞으로 뻗고 머리를 든 자세 — 입이 벽에서 5~7cm 안쪽, 머리 관절·목은 벽 위
    var reachMouthFar: SIMD2<Float> { SIMD2<Float>(cat ? 0.184 : 0.194, cat ? 0.069 : 0.064) * g }
    var reachHeadFar: SIMD2<Float> { SIMD2<Float>(cat ? 0.132 : 0.150, cat ? 0.103 : 0.110) * g }
    /// 한 번에 뛰어오르는 높이 · 뛰어내리는 높이 (Dog.jumpUpMax · jumpDownMax 와 같은 값)
    var jumpUp: Float { (cat ? 1.45 : (cocker ? 0.55 : 0.5)) * g }
    var jumpDown: Float { (cat ? 1.1 : 0.62) * g + 0.25 }

    var description: String { "\(cat ? "고양이" : (cocker ? "코카" : "말티즈")) g\(String(format: "%.2f", g))" }

    /// 검사에 쓰는 대표 몸 — 새끼·어린·다 큰 몸 (Growth.at 의 크기 곡선에서)
    static let samples: [PetBody] = [
        PetBody(cat: true, g: 0.45), PetBody(cat: true, g: 0.78), PetBody(cat: true, g: 1.0),
        PetBody(cat: false, g: 0.42), PetBody(cat: false, g: 0.64), PetBody(cat: false, g: 1.0),
        PetBody(cat: false, cocker: true, g: 0.65), PetBody(cat: false, cocker: true, g: 1.0), PetBody(cat: false, cocker: true, g: 1.33), PetBody(cat: false, cocker: true, g: 1.55),
    ]
}
