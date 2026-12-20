import Foundation
import simd

/// 0.14.30 바닥 물건(그릇·잠자리·캣타워·계단 등)을 켤 때 어디에 놓을지 · 무엇을 저장할지 (앱 PlaySession.spawnAll · saveLayout 이 같은 함수를 씀).
///
/// 형선님 12/20 4번 '나갔다 들어올 때 물건 자리가 바뀜 (어제는 신생아 쿠션 둘·분수·모래 화장실, 오늘은 캣타워·계단)'.
/// 기록(0.14.29)으로 본 것: 12/19 저녁 세 번 켤 때마다 캣타워·계단이 **제 공간 고정점을 기기에서 받지 못해**(아이디는 있는데 찾았다는 소식이 안 옴)
/// '집 기준 저장 자리'에 놓였고, 그 자리가 실제보다 1.0m·1.5m 떨어져 있었음 → 형선님이 손으로 되돌려 놓음.
/// 집 기준 자리는 집 고정점 하나에서 잰 자리라, 다시 켤 때 집 고정점이 조금만 돌아가도(5°) 4~5m 떨어진 물건은 수십 cm~1m 넘게 어긋남.
/// 그 어긋난 자리가 다시 저장돼(saveLayout) 다음에도 그 자리에 놓였음 — '나갔다 들어오면 바뀐 그 자리'.
///
/// 이제:
/// 1. 제 고정점을 찾은 물건은 그 자리 (전과 같음).
/// 2. 제 고정점을 못 찾으면 **가장 가까운, 제 고정점을 찾은 다른 바닥 물건 기준 자리**(지난번에 그 물건과의 거리·방향을 저장해 둠) — 집 고정점 하나에 기대지 않음.
///    가까운 물건끼리는 돌아감 오차가 거리만큼만 커지므로 수 cm.
/// 3. 그것도 없을 때만 집 기준 자리.
/// 4. 2·3(예비 자리)에 놓인 채 사람이 건드리지 않은 물건은 **저장 값을 바꾸지 않음** — 예비 자리가 틀렸어도 다음에 고정점을 찾으면 제자리로 돌아오고,
///    틀린 예비 자리가 저장으로 굳지 않음.
enum ItemPlace {
    /// 바닥 위 자리 (세계 x·z, 방향 = 앞(+z)이 향한 각)
    struct Pose: Equatable, Sendable {
        var x: Float, z: Float, yaw: Float
        init(_ x: Float, _ z: Float, _ yaw: Float) { self.x = x; self.z = z; self.yaw = yaw }
        var p: SIMD2<Float> { SIMD2<Float>(x, z) }
    }

    /// 어디서 온 자리인지
    enum Source: Equatable, Sendable {
        case anchor                 // 제 고정점
        case neighbor(String)       // 그 물건 기준 저장 자리 (그 물건은 제 고정점을 찾음)
        case home                   // 집 기준 저장 자리
        case fresh                  // 저장된 자리가 없음 (새로 꺼낸 것 — 앱이 빈 바닥을 고름)
    }

    /// 앱의 yaw (atan2(앞.x, 앞.z)) 와 같은 규칙으로 돌림: 앞 방향 (sin yaw, cos yaw)
    static func rotate(_ v: SIMD2<Float>, _ yaw: Float) -> SIMD2<Float> {
        let c = cos(yaw), s = sin(yaw)
        // 3D 의 y 축 돌림 (x' = x cos + z sin, z' = −x sin + z cos)
        return SIMD2<Float>(v.x * c + v.y * s, -v.x * s + v.y * c)
    }

    /// b 를 a 기준 자리로 (a 의 방향으로 돌려 놓은 좌표)
    static func relative(_ b: Pose, to a: Pose) -> Pose {
        let d = rotate(b.p - a.p, -a.yaw)
        return Pose(d.x, d.y, wrap(b.yaw - a.yaw))
    }
    /// a 기준 자리 r → 세계 자리
    static func world(_ r: Pose, from a: Pose) -> Pose {
        let d = rotate(r.p, a.yaw)
        return Pose(a.x + d.x, a.z + d.y, wrap(r.yaw + a.yaw))
    }
    static func wrap(_ a: Float) -> Float {
        var v = a
        while v > .pi { v -= 2 * .pi }
        while v < -.pi { v += 2 * .pi }
        return v
    }

    /// 켤 때 바닥 물건 하나의 자리.
    /// - anchor: 제 고정점을 찾았으면 그 자리
    /// - rel: 저장된 '다른 바닥 물건 기준' 자리 (기준 물건 열쇠, 그 기준의 자리)
    /// - found: 지금 제 고정점을 찾은 물건들의 세계 자리
    /// - home: 저장된 집 기준 자리를 지금 세계 자리로 바꾼 것 (집 고정점이 없으면 nil)
    static func resolve(anchor: Pose?, rel: (ref: String, r: Pose)?, found: [String: Pose], home: Pose?) -> (Pose, Source)? {
        if let a = anchor { return (a, .anchor) }
        if let r = rel, let ref = found[r.ref] { return (world(r.r, from: ref), .neighbor(r.ref)) }
        if let h = home { return (h, .home) }
        return nil
    }

    /// 저장할 때: 이 물건의 새 자리를 써도 되는지. 예비 자리(이웃·집 기준)에 놓인 채 아무도 옮기지 않았으면 예전 저장 값을 그대로 둠
    static func keepsSaved(_ src: Source, touched: Bool) -> Bool { !touched && (src != .anchor && src != .fresh) }

    /// 이 물건의 기준이 될 가장 가까운 물건 (자기 빼고 · 제 고정점을 찾은 것만). 너무 멀면(4m) 없음
    static func nearestRef(_ id: String, at p: Pose, refs: [String: Pose], within: Float = 4) -> String? {
        var best: (String, Float)?
        for (k, q) in refs where k != id {
            let d = simd_distance(p.p, q.p)
            if d <= within, best == nil || d < best!.1 || (d == best!.1 && k < best!.0) { best = (k, d) }
        }
        return best?.0
    }
}
