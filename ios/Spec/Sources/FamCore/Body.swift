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

    /// 몸 가운데 → 엉덩이 끝
    var rear: Float { (cat ? 0.146 : 0.157) * g }
    /// 몸 가운데 → 코끝 (서서 앞을 볼 때)
    var nose: Float { (cat ? 0.178 : 0.222) * g }
    /// 몸 가운데 → 가슴·앞발 앞 (머리가 위로 넘어가는 낮은 물건에 닿는 앞 끝)
    var chest: Float { 0.12 * g }
    /// 몸 가운데 → 고개 숙인 입
    var mouth: Float { 0.185 * g }
    /// 선 몸 반폭 (털 포함)
    var halfW: Float { (cat ? 0.083 : 0.075) * g }
    /// 누운 몸 반폭 (다리·배가 퍼짐)
    var lyingHalfW: Float { (cat ? 0.105 : 0.10) * g }
    /// 선 키 (귀·털 끝까지)
    var height: Float { 0.28 * g }
    /// 누운 키
    var lyingHeight: Float { 0.17 * g }
    /// 앞발 ~ 뒷발 (네 발이 한 면에 서려면 그 면이 이만큼 깊어야)
    var pawSpan: Float { 0.20 * g }
    var length: Float { rear + nose }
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
