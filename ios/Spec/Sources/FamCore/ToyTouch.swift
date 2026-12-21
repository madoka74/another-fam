import Foundation
import simd

/// 0.14.33 (형선님 12/21 4번): 팸 몸이 장난감에 '닿았을 때만' 밈.
/// 전엔 몸 가운데 줄(엉덩이 ~ 가슴 앞 17cm × 크기)에서 '7cm × 크기 + 장난감 잡히는 둘레'까지를 닿음으로 봤음. 잡히는 둘레는 손으로 집기 쉽게
/// 넉넉히 잡은 값이라(로프 10cm·삑삑이 6cm) 크기와 상관없이 그만큼 멀리서 밀렸고, 몸이 작은 아기일수록 몸 겉과 장난감 사이가 5~10cm 나 됐음.
/// 높이도 보지 않아 고개를 든 입 밑 장난감도 밀렸음.
/// 이제 몸의 실제 부위(입·머리·네 발·몸통 마디 — 앱은 그 순간 뼈 자리에서 가져옴)를 작은 공으로 보고, 장난감의 실제 모양 상자(돌린 상자)와
/// 3차원으로 잰 틈이 `slack` 안일 때만 닿음. 모든 종·나이가 같은 식 (부위 자리·크기는 몸이 정함)
struct ToyPart: Sendable, Equatable {
    enum Kind: Sendable { case mouth, head, paw, trunk }
    var kind: Kind
    var p: SIMD3<Float>
    var r: Float
}

enum ToyTouch {
    /// 닿음으로 보는 틈 (털 끝·한 화면 움직임)
    static let slack: Float = 0.006

    /// 점에서 돌린 상자 겉까지 거리 (상자 안이면 0). c 상자 가운데, h 반 크기, yaw 바닥에서 돈 각
    static func boxDist(_ p: SIMD3<Float>, center c: SIMD3<Float>, half h: SIMD3<Float>, yaw: Float) -> Float {
        let d = p - c
        let cs = cos(yaw), sn = sin(yaw)
        // 상자 기준 x = 세계 (cos, -sin), z = 세계 (sin, cos) 를 거꾸로
        let l = SIMD3<Float>(cs * d.x - sn * d.z, d.y, sn * d.x + cs * d.z)
        let o = simd_max(simd_abs(l) - h, SIMD3<Float>(repeating: 0))
        return simd_length(o)
    }

    /// 닿은 부위 (가장 깊게 닿은 것) — 없으면 nil. trunkOnly: 지금 갖고 노는 장난감은 몸통 밑에 들어갔을 때만 (입·발은 노는 동작이 맡음)
    static func hit(_ parts: [ToyPart], dist: (SIMD3<Float>) -> Float, trunkOnly: Bool = false) -> (part: ToyPart, gap: Float)? {
        var best: (ToyPart, Float)?
        for q in parts where !trunkOnly || q.kind == .trunk {
            let gap = dist(q.p) - q.r
            if gap <= slack && (best == nil || gap < best!.1) { best = (q, gap) }
        }
        return best
    }

    /// 몸 치수로 만든 대표 부위 (검사·뼈 자리가 없을 때): 선 자세, 몸 가운데 xz, 앞 방향 f, 바닥 y.
    /// 높이·앞뒤는 PetBody 와 같은 기준(크기 g 배)
    static func standingParts(_ b: PetBody, at xz: SIMD2<Float>, fwd f: SIMD2<Float>, floorY: Float) -> [ToyPart] {
        let g = b.g
        func at(_ ahead: Float, _ side: Float, _ y: Float) -> SIMD3<Float> {
            let q = xz + f * ahead + SIMD2<Float>(f.y, -f.x) * side
            return SIMD3<Float>(q.x, floorY + y, q.y)
        }
        var a: [ToyPart] = []
        a.append(ToyPart(kind: .mouth, p: at(b.nose - 0.02 * g, 0, 0.75 * b.height - 0.03 * g), r: 0.018 * g))
        a.append(ToyPart(kind: .head, p: at(b.nose - 0.07 * g, 0, 0.75 * b.height), r: 0.04 * g))
        for s: Float in [-1, 1] {
            a.append(ToyPart(kind: .paw, p: at(b.chest - 0.01 * g, s * 0.035 * g, 0.012 * g), r: 0.016 * g))
            a.append(ToyPart(kind: .paw, p: at(-b.hindPaw + 0.02 * g, s * 0.035 * g, 0.012 * g), r: 0.016 * g))
        }
        for k in 0..<3 {
            let z = -0.09 * g + Float(k) * 0.09 * g
            a.append(ToyPart(kind: .trunk, p: at(z, 0, 0.5 * b.height), r: 0.6 * b.halfW))
        }
        return a
    }
}
