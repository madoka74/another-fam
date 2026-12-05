// AnotherSpaceShared.swift — 어나더 스페이스 공간 데이터 공유 형식 (v1)
//
// 이 파일 하나를 그대로 다른 앱(어나더 팸 등)에 복사해 같이 컴파일하면, 어나더 스페이스가 앱 그룹 폴더에 써 둔
// '최종 공간 데이터'(사용자가 다듬은 방·문 구성, 손으로 고친 가구까지 반영한 가구 높이, 벽 지도)를 읽고,
// 저장 좌표를 지금(그 앱의) 좌표로 맞출 수 있음. Foundation·simd 만 씀 (RealityKit·ARKit 의존 없음).
//
// - 쓰는 쪽: 어나더 스페이스 (ShareExport.swift) — 공간 저장·가구 고침·탐험 뒤 가구 저장 때, 앱을 켤 때 모두 다시 씀
// - 읽는 쪽: ASShare.load…  (메인 스레드 밖에서 읽기를 권함 — 파일 읽기·벽 지도 계산)
// - 형식이 바뀌면 v 를 올림. 읽는 쪽은 v 가 자기가 아는 것보다 크면 읽지 말고 '어나더 스페이스/이 앱을 업데이트' 안내
//
// 좌표 (모두 m):
// - 저장 좌표 (x, y, z): 스캔한 그때 어나더 스페이스의 세계 좌표. y 는 위. 바닥 높이 = space.floorY
// - 평면 좌표 (u, v): 벽과 나란하게 돌린 집 평면. 저장 (x, z) = (ox, oz) + u·ex + v·ez,  ex = (cos a, sin a), ez = (−sin a, cos a)
//   방·문 사각형, 가구 칸, 벽 지도(kind)가 모두 평면 좌표 위에 있음
// - 지금 좌표: 읽는 앱이 지금 실행 중인 세계 좌표. ASFit 으로 저장 ↔ 지금 (월드 앵커는 앱마다 따로라 어나더 스페이스의 것을 쓸 수 없음)

import Foundation
import simd

enum ASShare {
    static let group = "group.com.blankishworks.shared"
    static let folderName = "another-space"
    static let version = 1

    /// 앱 그룹 안 공유 폴더 (그 앱의 엔타이틀먼트에 앱 그룹이 없으면 nil)
    static var root: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent(folderName, isDirectory: true)
    }
    static func folder(_ id: String) -> URL? { root?.appendingPathComponent(id, isDirectory: true) }

    // MARK: 형식

    /// index.json — 공간 목록. current = 어나더 스페이스에서 마지막으로 탐험한 공간
    struct Index: Codable, Sendable {
        var v: Int
        var at: Double                      // 쓴 시각 (1970 기준 초)
        var current: String?
        var spaces: [Entry]
    }
    struct Entry: Codable, Sendable {
        var id: String
        var name: String
        var at: Double                      // 공간을 만든(스캔한) 시각
        var rooms: Int
        var furniture: Bool                 // furniture.json 이 있음 (탐험을 한 번 이상 해서 가구가 확인됨)
    }

    /// space.json — 방·문 구성 (사용자가 다듬은 최종)
    struct Space: Codable, Sendable {
        var v: Int
        var id: String
        var name: String
        var at: Double
        var cell: Float                     // 벽 지도 칸 크기 (m, 보통 0.1)
        var angle: Float                    // 평면 방향 (라디안)
        var ox: Float, oz: Float            // 평면 원점의 저장 좌표
        var w: Int, h: Int                  // 벽 지도 칸 수 (평면 좌표 0…w·cell, 0…h·cell)
        var floorY: Float                   // 바닥 높이 (저장 좌표 y)
        var rooms: [Room]
        var shapes: [Shape]                 // room > 0: 그 방 바닥, room == 0: 문·통로 (두 방을 잇는 걸을 수 있는 곳)
        var glassDoors: [Int]               // 통창·유리문으로 표시한 문 사각형 id — 센서에 안 잡혀 늘 '닫힌 문'으로 다뤄야 함
        var unified: Bool                   // 모든 방이 같은 세계(테마)

        var ex: SIMD2<Float> { SIMD2<Float>(cos(angle), sin(angle)) }
        var ez: SIMD2<Float> { SIMD2<Float>(-sin(angle), cos(angle)) }
        /// 저장 (x, z) → 평면 (u, v)
        func plane(_ x: Float, _ z: Float) -> SIMD2<Float> {
            let d = SIMD2<Float>(x - ox, z - oz)
            return SIMD2<Float>(simd_dot(d, ex), simd_dot(d, ez))
        }
        /// 평면 (u, v) → 저장 (x, z)
        func flat(_ u: Float, _ v: Float) -> SIMD2<Float> { SIMD2<Float>(ox, oz) + ex * u + ez * v }
        func room(_ id: Int) -> Room? { rooms.first { $0.id == id } }
        /// 평면 점이 든 사각형 (나중 것이 위). nil 이면 집 밖(벽 속 포함)
        func shape(at p: SIMD2<Float>) -> Shape? { shapes.last { $0.contains(p) } }
        /// 평면 점의 방 id (문·통로면 0, 집 밖이면 nil)
        func roomId(at p: SIMD2<Float>) -> Int? { shape(at: p)?.room }
        var doors: [Shape] { shapes.filter { $0.room == 0 } }
    }
    struct Room: Codable, Sendable {
        var id: Int
        var name: String
        var ceil: Float                     // 천장 높이 (바닥에서 m)
        var place: String                   // 어나더 스페이스 테마 (cafe·forest·sea… — 다른 앱은 참고만)
        var weather: String
        var time: String
        var look: String                    // color·mono·line
    }
    struct Shape: Codable, Sendable {
        var id: Int
        var room: Int
        var u0: Float, v0: Float, u1: Float, v1: Float
        func contains(_ p: SIMD2<Float>) -> Bool { p.x >= u0 && p.x < u1 && p.y >= v0 && p.y < v1 }
        var center: SIMD2<Float> { SIMD2<Float>((u0 + u1) / 2, (v0 + v1) / 2) }
    }

    /// layout.json — 방·문 사각형을 5cm 칸으로 그린 '탐험용 배치' (어나더 스페이스가 실제로 벽·문을 세우는 바로 그 결과)
    /// - walk: 칸마다 0 걸을 수 없음(벽 속·집 밖) · 1 방 · 2 문·통로 (W·H 바이트, 칸 (iu, iv) = [iv·W + iu])
    /// - owner: 칸마다 방 id (문·통로 칸은 그 문이 잇는 두 방 중 가까운 쪽)
    /// - 칸 (iu, iv) 의 평면 범위 = (u0 + iu·res … +res, v0 + iv·res … +res)
    /// - walls: 벽 한 줄씩 (평면 a→b, n = 방 안쪽을 향함). 걸을 수 있는 곳과 없는 곳 사이 + 서로 다른 방이 맞닿은 곳(inner, 양쪽 방이 각자 하나씩)
    ///          — 문·통로 사각형이 두 방을 잇는 곳만 뚫림. window: 그 벽 바로 밖 40cm 안에 스캔이 창으로 본 칸이 있음
    /// - doors: 문·통로 하나 = 두 방(roomA·roomB, 같으면 '한 방 안의 문')을 잇는 자리. 건너가는 축(alongU면 u)에서 방 A 입구 줄 pA·방 B 입구 줄 pB,
    ///          다른 축 폭 s0…s1, nA = 방 A 쪽 방향. glass = 통창·유리문 (늘 닫힌 문으로)
    struct LayoutFile: Codable, Sendable {
        var v: Int
        var res: Float
        var u0: Float, v0: Float
        var W: Int, H: Int
        var walk: Data
        var owner: Data
        var walls: [Wall]
        var doors: [Door]

        private func idx(_ p: SIMD2<Float>) -> Int? {
            let iu = Int(((p.x - u0) / res).rounded(.down)), iv = Int(((p.y - v0) / res).rounded(.down))
            guard iu >= 0, iv >= 0, iu < W, iv < H else { return nil }
            return iv * W + iu
        }
        /// 평면 점이 걸을 수 있는 곳(방·문·통로)인지
        func walkable(_ p: SIMD2<Float>) -> Bool { idx(p).map { walk.count == W * H && walk[$0] != 0 } ?? false }
        /// 평면 점의 방 (걸을 수 없는 곳이면 0)
        func room(_ p: SIMD2<Float>) -> Int {
            guard let i = idx(p), walk.count == W * H, owner.count == W * H, walk[i] != 0 else { return 0 }
            return Int(owner[i])
        }
    }
    struct Wall: Codable, Sendable {
        var a: [Float]          // [u, v]
        var b: [Float]
        var n: [Float]
        var room: Int
        var window: Bool
        var inner: Bool
    }
    struct Door: Codable, Sendable {
        var roomA: Int, roomB: Int
        var alongU: Bool
        var nA: [Float]
        var pA: Float, pB: Float
        var s0: Float, s1: Float
        var glass: Bool
        var lo: SIMD2<Float> { alongU ? SIMD2<Float>(min(pA, pB), s0) : SIMD2<Float>(s0, min(pA, pB)) }
        var hi: SIMD2<Float> { alongU ? SIMD2<Float>(max(pA, pB), s1) : SIMD2<Float>(s1, max(pA, pB)) }
        var mid: SIMD2<Float> { (lo + hi) / 2 }
        /// 한 방 안의 문 (방을 나누지 않은 실제 문 자리)
        var single: Bool { roomA == roomB }
        /// 방 A 입구 줄에서 방 B 입구 줄까지 (평면) — 벽 두께 (어나더 팸 0.13.78)
        var toB: SIMD2<Float> { alongU ? SIMD2<Float>(pB - pA, 0) : SIMD2<Float>(0, pB - pA) }
        /// 방 r 쪽 입구 변 (a, b, 그 방을 향한 방향) — 문짝을 세울 줄 (양옆 벽과 같은 줄)
        func edge(for r: Int) -> (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>) {
            let n0 = SIMD2<Float>(nA[0], nA[1])
            let n = r == roomA ? n0 : -n0
            let p = r == roomA ? pA : pB
            return alongU ? (SIMD2<Float>(p, s0), SIMD2<Float>(p, s1), n) : (SIMD2<Float>(s0, p), SIMD2<Float>(s1, p), n)
        }
    }

    /// furniture.json — 가구 (어나더 스페이스 탐험에서 확인한 가구 기둥 + '가구 맞추기'로 손으로 고친 것까지 반영한 최종 모습)
    /// cols: 평면 10cm 칸마다 [u칸, v칸, 높이(10cm 단위)] 를 이어 붙인 배열. 칸 (iu, iv) 의 가운데 = 평면 ((iu+0.5)·0.1, (iv+0.5)·0.1).
    ///       가구는 '바닥에서 그 높이까지 솟은 기둥' (밑이 빈 탁자도 꽉 찬 기둥 — 그 밑으로 들어가면 안 되는 곳으로 다룸)
    /// boxes: 손으로 넣은 상자 원본 (평면 가운데·폭·깊이·높이·밑면 높이) — 위에 올린 상자는 밑면(y)이 있음
    struct Furniture: Codable, Sendable {
        var v: Int
        var at: Double
        var cell: Float                     // 0.1
        var cols: [Int32]
        var boxes: [Box]
    }
    struct Box: Codable, Sendable {
        var cx: Float, cz: Float, w: Float, d: Float, h: Float
        var y: Float                        // 밑면 높이 (바닥에서)
    }

    // MARK: 읽기

    static func loadIndex() -> Index? { read(root?.appendingPathComponent("index.json")) }
    static func loadSpace(_ id: String) -> Space? {
        guard let s: Space = read(folder(id)?.appendingPathComponent("space.json")), s.v <= version else { return nil }
        return s
    }
    static func loadLayout(_ id: String) -> LayoutFile? {
        guard let l: LayoutFile = read(folder(id)?.appendingPathComponent("layout.json")), l.v <= version else { return nil }
        return l
    }
    static func loadFurniture(_ id: String) -> Furniture? {
        guard let f: Furniture = read(folder(id)?.appendingPathComponent("furniture.json")), f.v <= version else { return nil }
        return f
    }
    /// 벽 지도 (w·h 바이트, 칸 (iu, iv) = [iv·w + iu]): 0 없음 · 1 바닥 · 2 벽 — 스캔에서 알아본 그대로(사용자가 다듬기 전)
    static func loadKind(_ id: String, _ s: Space) -> [UInt8]? { bytes(folder(id)?.appendingPathComponent("kind.bin"), s.w * s.h) }
    /// 창으로 알아본 칸 (1)
    static func loadWindows(_ id: String, _ s: Space) -> [UInt8]? { bytes(folder(id)?.appendingPathComponent("win.bin"), s.w * s.h) }

    private static func read<T: Decodable>(_ u: URL?) -> T? {
        guard let u, let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
    private static func bytes(_ u: URL?, _ n: Int) -> [UInt8]? {
        guard let u, let d = try? Data(contentsOf: u), d.count == n else { return nil }
        return [UInt8](d)
    }

    // MARK: 가구 높이 찾기

    /// 평면 10cm 칸 → 가구 높이(m). 칸 키 = (iu, iv)
    struct FurnitureMap: Sendable {
        let cell: Float
        let h: [SIMD2<Int32>: Float]
        init(_ f: Furniture) {
            cell = f.cell
            var m: [SIMD2<Int32>: Float] = [:]
            var i = 0
            while i + 2 < f.cols.count {
                m[SIMD2<Int32>(f.cols[i], f.cols[i + 1])] = Float(f.cols[i + 2]) * f.cell
                i += 3
            }
            h = m
        }
        /// 평면 점의 가구 높이 (없으면 0)
        func height(at p: SIMD2<Float>) -> Float {
            h[SIMD2<Int32>(Int32((p.x / cell).rounded(.down)), Int32((p.y / cell).rounded(.down)))] ?? 0
        }
        /// 평면 점 둘레 r 안 가장 높은 가구 (몸이 겹치는지 볼 때)
        func maxHeight(around p: SIMD2<Float>, r: Float) -> Float {
            let n = Int((r / cell).rounded(.up))
            let cu = Int32((p.x / cell).rounded(.down)), cv = Int32((p.y / cell).rounded(.down))
            var m: Float = 0
            for du in -n...n { for dv in -n...n {
                let c = SIMD2<Float>((Float(cu) + Float(du) + 0.5) * cell, (Float(cv) + Float(dv) + 0.5) * cell)
                guard simd_distance(c, p) <= r + cell * 0.71 else { continue }
                m = max(m, h[SIMD2<Int32>(cu + Int32(du), cv + Int32(dv))] ?? 0)
            } }
            return m
        }
    }
}

// MARK: - 저장 ↔ 지금 좌표

/// 지금 = R(β)·저장 + t (위에서 본 회전·이동) + 높이 y.  c = cos β, s = sin β
struct ASFit: Equatable, Sendable {
    var c: Float = 1
    var s: Float = 0
    var t = SIMD2<Float>(0, 0)
    var y: Float = 0

    func toCurrent(_ p: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(c * p.x - s * p.z + t.x, p.y + y, s * p.x + c * p.z + t.y)
    }
    func toSaved(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let qx = p.x - t.x, qz = p.z - t.y
        return SIMD3<Float>(c * qx + s * qz, p.y - y, -s * qx + c * qz)
    }
    /// 저장 좌표에 둔 것들을 지금 좌표로 옮기는 변환 (뿌리 엔티티의 transform 으로): 회전(y축 각도), 이동
    var yaw: Float { atan2(-s, c) }
    var translation: SIMD3<Float> { SIMD3<Float>(t.x, y, t.y) }
}

// MARK: - 벽 모양으로 맞추기 (어나더 스페이스 Align 과 같은 방법)

/// 저장해 둔 벽 지도와 지금 기기가 보는 '벽' 분류 그물 면을 맞춰 저장 ↔ 지금 좌표를 찾음.
/// 1) 지금 벽 방향을 평면 축(90°마다 4가지 ± 3°)에 맞춰 보고, 위치를 20cm 간격으로 모두 훑음 → 2) 좋은 후보 6개를 촘촘히 다듬음
/// 3) 가장 좋은 자리의 점 60% 넘게가 벽 12cm 안이어야 하고, 1m·10° 넘게 다른 자리가 거의 똑같이 맞으면(비슷한 방) 쓰지 않음 → 더 둘러본 뒤 다시
/// 무거운 계산이라 반드시 메인 스레드 밖에서. 벽 점이 150개(10cm 칸) 넘게 모여야 시도함 (방을 한 바퀴 둘러보면 됨)
enum ASAlign {
    struct Map: Sendable {
        let W: Int, H: Int
        let res: Float
        let dist: [Float]
        let angle: Float
        let o: SIMD2<Float>
        let floorY: Float
        func d(_ p: SIMD2<Float>) -> Float {
            let u = Int((p.x / res).rounded(.down)), v = Int((p.y / res).rounded(.down))
            guard u >= 0, v >= 0, u < W, v < H else { return 0.5 }
            return dist[v * W + u]
        }
    }

    static func map(_ s: ASShare.Space, kind: [UInt8]) -> Map? {
        let W = s.w, H = s.h
        guard W > 4, H > 4, kind.count == W * H else { return nil }
        let cap: Float = 0.5
        var dd = [Float](repeating: cap, count: W * H)
        var any = false
        for i in 0..<(W * H) where kind[i] == 2 { dd[i] = 0; any = true }
        guard any else { return nil }
        let c = s.cell, cd = c * 1.414
        for v in 0..<H { for u in 0..<W {
            let i = v * W + u
            var m = dd[i]
            if u > 0 { m = min(m, dd[i - 1] + c) }
            if v > 0 { m = min(m, dd[i - W] + c) }
            if u > 0 && v > 0 { m = min(m, dd[i - W - 1] + cd) }
            if u + 1 < W && v > 0 { m = min(m, dd[i - W + 1] + cd) }
            dd[i] = m
        } }
        for v in stride(from: H - 1, through: 0, by: -1) { for u in stride(from: W - 1, through: 0, by: -1) {
            let i = v * W + u
            var m = dd[i]
            if u + 1 < W { m = min(m, dd[i + 1] + c) }
            if v + 1 < H { m = min(m, dd[i + W] + c) }
            if u + 1 < W && v + 1 < H { m = min(m, dd[i + W + 1] + cd) }
            if u > 0 && v + 1 < H { m = min(m, dd[i + W - 1] + cd) }
            dd[i] = min(cap, m)
        } }
        return Map(W: W, H: H, res: c, dist: dd, angle: s.angle, o: SIMD2<Float>(s.ox, s.oz), floorY: s.floorY)
    }

    /// 지금 보이는 벽 점들 (지금 좌표 xz, 10cm 칸마다 하나), 벽 방향(0~π/2), 바닥 높이
    struct Live: Sendable {
        var pts: [SIMD2<Float>] = []
        var dir: Float = 0
        var floorY: Float?
    }

    /// 그물 삼각형(세계 좌표 꼭짓점 a·b·c + ARKit 분류)에서. 분류: MeshAnchor.MeshClassification 의 rawValue (wall 1, floor 2)
    static func live(triangles: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt8)], wall: UInt8 = 1, floor: UInt8 = 2) -> Live {
        var floors: [Float] = []
        var walls: [(SIMD3<Float>, SIMD2<Float>, Float)] = []
        for (a, b, c, cls) in triangles {
            let cr = simd_cross(b - a, c - a)
            let len = simd_length(cr)
            guard len > 1e-7 else { continue }
            let n = cr / len
            let ctr = (a + b + c) / 3
            if cls == floor { floors.append(ctr.y); continue }
            if cls == wall && abs(n.y) < 0.3 { walls.append((ctr, SIMD2<Float>(n.x, n.z), len / 2)) }
        }
        var out = Live()
        if !floors.isEmpty { floors.sort(); out.floorY = floors[floors.count / 2] }
        var cells = Set<SIMD2<Int32>>()
        var sx: Float = 0, sy: Float = 0
        for (ctr, n, area) in walls {
            if let f = out.floorY, ctr.y - f < 0.3 || ctr.y - f > 2.0 { continue }
            let a = atan2(n.y, n.x) * 4
            sx += cos(a) * area; sy += sin(a) * area
            if cells.insert(SIMD2<Int32>(Int32((ctr.x / 0.1).rounded(.down)), Int32((ctr.z / 0.1).rounded(.down)))).inserted {
                out.pts.append(SIMD2<Float>(ctr.x, ctr.z))
            }
        }
        var d = atan2(sy, sx) / 4
        if d < 0 { d += .pi / 2 }
        out.dir = d
        return out
    }

    private static func rot(_ p: SIMD2<Float>, _ a: Float) -> SIMD2<Float> {
        let c = cos(a), s = sin(a)
        return SIMD2<Float>(c * p.x - s * p.y, s * p.x + c * p.y)
    }
    private static func score(_ P: [SIMD2<Float>], _ th: Float, _ d: SIMD2<Float>, _ M: Map) -> Float {
        let c = cos(th), s = sin(th)
        var sum: Float = 0
        for p in P { sum += M.d(SIMD2<Float>(c * p.x - s * p.y + d.x, s * p.x + c * p.y + d.y)) }
        return sum / Float(max(1, P.count))
    }

    /// 맞춘 결과 (inliers: 벽 12cm 안 점 비율). nil = 아직 확실하지 않음 → 더 둘러보고 다시
    static func solve(_ M: Map, _ L: Live, liveFloorFallback: Float) -> (fit: ASFit, inliers: Float)? {
        guard L.pts.count >= 150 else { return nil }
        // 같은 입력이면 같은 결과가 나오게 고정 순서로 덜어 냄
        let all: [SIMD2<Float>] = L.pts.count > 600 ? stride(from: 0, to: L.pts.count, by: max(1, L.pts.count / 600)).map { L.pts[$0] } : L.pts
        let few: [SIMD2<Float>] = stride(from: 0, to: all.count, by: max(1, all.count / 160)).map { all[$0] }
        let ext = SIMD2<Float>(Float(M.W), Float(M.H)) * M.res
        struct Cand { var th: Float; var d: SIMD2<Float>; var sc: Float }
        var cands: [Cand] = []
        for k in 0..<4 {
            for j in -6...6 {
                let th = -L.dir + Float(k) * .pi / 2 + Float(j) * 0.5 * .pi / 180
                let rp = few.map { rot($0, th) }
                let cen = rp.reduce(SIMD2<Float>(0, 0), +) / Float(rp.count)
                var best: Cand?
                var x: Float = 0
                while x <= ext.x {
                    var y: Float = 0
                    while y <= ext.y {
                        let d = SIMD2<Float>(x, y) - cen
                        var sum: Float = 0
                        for p in rp { sum += M.d(p + d) }
                        let sc = sum / Float(rp.count)
                        if sc < (best?.sc ?? .infinity) { best = Cand(th: th, d: d, sc: sc) }
                        y += 0.2
                    }
                    x += 0.2
                }
                if let best { cands.append(best) }
            }
        }
        cands.sort { $0.sc < $1.sc }
        var refined: [Cand] = []
        for c0 in cands.prefix(6) {
            var c = c0
            c.sc = score(all, c.th, c.d, M)
            var step: Float = 0.1, astep: Float = 0.25 * .pi / 180
            for _ in 0..<5 {
                var improved = true
                while improved {
                    improved = false
                    for (dth, dx, dy) in [(Float(0), step, Float(0)), (0, -step, 0), (0, 0, step), (0, 0, -step), (astep, 0, 0), (-astep, 0, 0)] {
                        let n = Cand(th: c.th + dth, d: c.d + SIMD2<Float>(dx, dy), sc: 0)
                        let sc = score(all, n.th, n.d, M)
                        if sc < c.sc - 1e-5 { c = Cand(th: n.th, d: n.d, sc: sc); improved = true }
                    }
                }
                step /= 2; astep /= 2
            }
            refined.append(c)
        }
        refined.sort { $0.sc < $1.sc }
        guard let best = refined.first else { return nil }
        func inl(_ c: Cand) -> Float {
            let cs = cos(c.th), sn = sin(c.th)
            var k = 0
            for p in all where M.d(SIMD2<Float>(cs * p.x - sn * p.y + c.d.x, sn * p.x + cs * p.y + c.d.y)) < 0.12 { k += 1 }
            return Float(k) / Float(all.count)
        }
        let bi = inl(best)
        for c in refined.dropFirst() {
            let far = simd_distance(c.d, best.d) > 1 || abs(remainder(c.th - best.th, 2 * .pi)) > 10 * .pi / 180
            if far && inl(c) > bi - 0.12 { return nil }
        }
        guard bi >= 0.6 else { return nil }
        let beta = -(M.angle + best.th)
        let q = rot(best.d, M.angle) + M.o
        var f = ASFit()
        f.c = cos(beta); f.s = sin(beta)
        f.t = -rot(q, beta)
        f.y = (L.floorY ?? liveFloorFallback) - M.floorY
        return (f, bi)
    }
}
