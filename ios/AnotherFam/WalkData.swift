import Foundation
import RealityKit
import ARKit
import simd
import UIKit

// MARK: - 산책 공간 데이터 (0.13.0)
// 가상 산책(집 앞·공원·바닷가)은 '집 안에서 실제로 걸을 수 있는 곳'·벽·가구 자리를 알아야 함.
// 두 가지로 얻음: ① 어나더 팸에서 직접 스캔 ② 어나더 스페이스가 앱 그룹 폴더에 써 둔 공간을 가져옴.
// 둘 다 같은 모양(WalkMap)으로 바꿔 앱 문서 폴더(walkspaces/)에 저장 — 산책은 이것만 읽음.

/// 그물 면 분류 (MeshAnchor.MeshClassification 의 rawValue)
enum MeshCls {
    static let none: UInt8 = 0, wall: UInt8 = 1, floor: UInt8 = 2, ceiling: UInt8 = 3
    static let table: UInt8 = 4, seat: UInt8 = 5, window: UInt8 = 6, door: UInt8 = 7
}

/// 비전프로가 준 그물 덩어리를 계산하기 좋게 복사 (세계 좌표 삼각형 + 분류) — 메인 밖으로 넘김
struct MeshCopy: Sendable {
    let id: UUID
    let tris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt8)]

    @MainActor init(_ a: MeshAnchor) {
        id = a.id
        let g = a.geometry
        let m = a.originFromAnchorTransform
        let vs = g.vertices
        var v: [SIMD3<Float>] = []
        v.reserveCapacity(vs.count)
        let vb = vs.buffer.contents()
        for i in 0..<vs.count {
            let o = vs.offset + vs.stride * i
            let p = SIMD3<Float>(vb.loadUnaligned(fromByteOffset: o, as: Float.self), vb.loadUnaligned(fromByteOffset: o + 4, as: Float.self), vb.loadUnaligned(fromByteOffset: o + 8, as: Float.self))
            v.append(simd_make_float3(m * SIMD4<Float>(p, 1)))
        }
        let fs = g.faces
        let fb = fs.buffer.contents()
        let nf = fs.count
        var cls = [UInt8](repeating: 0, count: nf)
        if let cs = g.classifications {
            let cb = cs.buffer.contents()
            for i in 0..<min(nf, cs.count) { cls[i] = cb.loadUnaligned(fromByteOffset: cs.offset + cs.stride * i, as: UInt8.self) }
        }
        var out: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt8)] = []
        out.reserveCapacity(nf)
        let two = fs.bytesPerIndex == 2
        func idx(_ t: Int) -> Int { two ? Int(fb.loadUnaligned(fromByteOffset: t * 2, as: UInt16.self)) : Int(fb.loadUnaligned(fromByteOffset: t * 4, as: UInt32.self)) }
        for f in 0..<nf {
            let i0 = idx(f * 3), i1 = idx(f * 3 + 1), i2 = idx(f * 3 + 2)
            guard i0 < v.count, i1 < v.count, i2 < v.count else { continue }
            out.append((v[i0], v[i1], v[i2], cls[f]))
        }
        tris = out
    }
}

/// 스캔하는 동안 본 그물을 '줄지 않게' 모아 둠 (어나더 스페이스 MeshStore 와 같은 방식).
/// 비전프로는 멀어진 그물 덩어리를 지우고, 남은 덩어리도 멀리 있는 부분이 빠진 채로 다시 보냄 →
/// 삼각형을 4cm 칸마다 보관하고, 예전 삼각형은 바로 옆(한 칸 안)에 새 삼각형이 왔을 때만 바꿈
@MainActor
final class MeshKeeper {
    struct Tri: Sendable { var a, b, c: SIMD3<Float>; var cls: UInt8; var owner: UUID }
    static let vox: Float = 0.04
    private(set) var tris: [Int64: [Tri]] = [:]
    private var owned: [UUID: Set<Int64>] = [:]
    private(set) var count = 0

    static func key(_ p: SIMD3<Float>) -> Int64 {
        let x = Int64((p.x / vox).rounded(.down)) + (1 << 20)
        let y = Int64((p.y / vox).rounded(.down)) + (1 << 20)
        let z = Int64((p.z / vox).rounded(.down)) + (1 << 20)
        return (x << 42) | (y << 21) | z
    }

    func ingest(_ m: MeshCopy) {
        var fresh: [Int64: [Tri]] = [:]
        for (a, b, c, k) in m.tris {
            fresh[Self.key((a + b + c) / 3), default: []].append(Tri(a: a, b: b, c: c, cls: k, owner: m.id))
        }
        guard !fresh.isEmpty else { return }
        var keep = Set<Int64>()
        for k in owned[m.id] ?? [] {
            guard let t = tris[k]?.first, t.owner == m.id else { continue }
            if fresh[k] != nil { continue }
            var replaced = false
            outer: for dx in -1...1 { for dy in -1...1 { for dz in -1...1 where !(dx == 0 && dy == 0 && dz == 0) {
                if fresh[k + (Int64(dx) << 42) + (Int64(dy) << 21) + Int64(dz)] != nil { replaced = true; break outer }
            } } }
            if replaced { if let p = tris.removeValue(forKey: k) { count -= p.count } } else { keep.insert(k) }
        }
        for (k, ts) in fresh {
            if let prev = tris[k] {
                if let o = prev.first?.owner, o != m.id { owned[o]?.remove(k) }
                count -= prev.count
            }
            tris[k] = ts
            count += ts.count
            keep.insert(k)
        }
        owned[m.id] = keep
    }

    var all: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt8)] {
        var o: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt8)] = []
        o.reserveCapacity(count)
        for l in tris.values { for t in l { o.append((t.a, t.b, t.c, t.cls)) } }
        return o
    }
}

/// 산책 공간 하나 — 평면(벽과 나란히 돌린 집 평면) 위의 걸을 수 있는 칸·벽 줄·문·가구 기둥 + 벽 맞추기 지도
struct WalkMap: Codable, Sendable {
    struct Seg: Codable, Sendable { var a: SIMD2<Float>; var b: SIMD2<Float>; var n: SIMD2<Float> }
    /// a·b = 방 A 쪽 입구 줄(벽 한쪽 면), toB = 그 줄에서 방 B 쪽 입구 줄(벽 반대쪽 면)까지 (평면, 0.13.78).
    /// 문짝은 벽 두께 안 어디에든 있을 수 있어, 어나더 스페이스처럼 두 줄 사이 전체(+앞뒤 12cm)를 문 자리로 봄. 예전 저장본엔 없음(nil)
    struct DoorSeg: Codable, Sendable { var a: SIMD2<Float>; var b: SIMD2<Float>; var n: SIMD2<Float>; var glass: Bool; var toB: SIMD2<Float>? = nil }
    /// 이 앱의 공간 고정점 (스캔한 공간만): 저장할 때의 앵커 변환 (열 순서 16개)
    struct Pin: Codable, Sendable { var id: UUID; var m: [Float] }

    var v = 1
    var id: String
    var name: String
    var source: String                  // "scan" (어나더 팸 스캔) · "as" (어나더 스페이스에서 가져옴)
    var srcId: String?
    var at: Double
    // 평면 틀 (저장 좌표): 저장 (x, z) = (ox, oz) + u·ex + v·ez
    var angle: Float, ox: Float, oz: Float, floorY: Float
    // 걸을 수 있는 칸 (res m 칸, 평면 u0·v0 부터 W×H)
    var res: Float, u0: Float, v0: Float, W: Int, H: Int
    var walk: Data
    var walls: [Seg]
    var doors: [DoorSeg]
    // 가구 기둥: 평면 furnCell 칸 [iu, iv, 높이(furnCell 단위)] 이어 붙임 — 바닥부터 꽉 찬 기둥
    var furnCell: Float
    var furn: [Int32]
    // 벽 맞추기 지도 (평면 0…kindW·kindCell): 0 없음 · 1 바닥 · 2 벽
    var kindCell: Float, kindW: Int, kindH: Int
    var pins: [Pin]

    var ex: SIMD2<Float> { SIMD2<Float>(cos(angle), sin(angle)) }
    var ez: SIMD2<Float> { SIMD2<Float>(-sin(angle), cos(angle)) }
    func flat(_ p: SIMD2<Float>) -> SIMD2<Float> { SIMD2<Float>(ox, oz) + ex * p.x + ez * p.y }
    func plane(_ q: SIMD2<Float>) -> SIMD2<Float> {
        let d = q - SIMD2<Float>(ox, oz)
        return SIMD2<Float>(simd_dot(d, ex), simd_dot(d, ez))
    }
    func cell(_ p: SIMD2<Float>) -> Int? {
        let i = Int(((p.x - u0) / res).rounded(.down)), j = Int(((p.y - v0) / res).rounded(.down))
        guard i >= 0, j >= 0, i < W, j < H else { return nil }
        return j * W + i
    }
    /// 평면 점이 걸을 수 있는 칸인가
    func walkable(_ p: SIMD2<Float>) -> Bool { cell(p).map { walk.count == W * H && walk[$0] != 0 } ?? false }
    /// 걸을 수 있는 넓이 (m²)
    var area: Float { Float(walk.reduce(0) { $0 + ($1 != 0 ? 1 : 0) }) * res * res }
    /// 걸을 수 있는 칸을 둘러싼 평면 사각형
    var bounds: (SIMD2<Float>, SIMD2<Float>) {
        var lo = SIMD2<Float>(.greatestFiniteMagnitude, .greatestFiniteMagnitude), hi = -lo
        for j in 0..<H { for i in 0..<W where walk[j * W + i] != 0 {
            let p = SIMD2<Float>(u0 + (Float(i) + 0.5) * res, v0 + (Float(j) + 0.5) * res)
            lo = simd_min(lo, p); hi = simd_max(hi, p)
        } }
        if lo.x > hi.x { return (SIMD2<Float>(0, 0), SIMD2<Float>(1, 1)) }
        return (lo - res / 2, hi + res / 2)
    }
    /// 가구 기둥 표
    var furnMap: [SIMD2<Int32>: Float] {
        var m: [SIMD2<Int32>: Float] = [:]
        var i = 0
        while i + 2 < furn.count { m[SIMD2<Int32>(furn[i], furn[i + 1])] = Float(furn[i + 2]) * furnCell; i += 3 }
        return m
    }
    /// 0.14.38 공간·가구 편집에 쓰는 칸 (FamCore SpaceEdit)
    var editGrid: SpaceEdit.Grid {
        SpaceEdit.Grid(W: W, H: H, res: res, u0: u0, v0: v0, walk: walk.count == W * H ? [UInt8](walk) : [UInt8](repeating: 0, count: W * H),
                       furnCell: furnCell, furn: furnMap, walls: walls.map { SpaceEdit.Wall(a: $0.a, b: $0.b, n: $0.n) })
    }
    /// 0.14.38 손으로 고친 것(편집)을 얹은 공간 — 걸을 칸·가구 기둥·벽 줄만 바뀜 (평면 틀·문·벽 맞추기 지도·고정점은 그대로)
    func applying(_ e: SpaceEdits) -> WalkMap {
        guard !e.isEmpty else { return self }
        let g = SpaceEdit.apply(e, to: editGrid)
        var m = self
        m.W = g.W; m.H = g.H; m.u0 = g.u0; m.v0 = g.v0
        m.walk = Data(g.walk)
        var f: [Int32] = []
        f.reserveCapacity(g.furn.count * 3)
        for k in g.furn.keys.sorted(by: { $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }) {
            guard let h = g.furn[k], h >= SpaceEdit.minFurn else { continue }
            f += [k.x, k.y, Int32(min(30, max(1, (h / furnCell).rounded())))]
        }
        m.furn = f
        m.walls = g.walls.map { Seg(a: $0.a, b: $0.b, n: $0.n) }
        return m
    }

    /// 벽 맞추기에 쓰는 어나더 스페이스 모양의 공간 (ASAlign.map 이 받는 꼴)
    var asSpace: ASShare.Space {
        ASShare.Space(v: 1, id: id, name: name, at: at, cell: kindCell, angle: angle, ox: ox, oz: oz, w: kindW, h: kindH,
                      floorY: floorY, rooms: [], shapes: [], glassDoors: [], unified: true)
    }
}

/// 저장된 산책 공간 목록 (앱 문서 폴더 walkspaces/)
@MainActor @Observable
final class WalkStore {
    static let shared = WalkStore()
    struct Entry: Codable, Identifiable, Sendable {
        var id: String
        var name: String
        var source: String
        var at: Double
        var area: Float
        var furniture: Bool
        var pins: [UUID]?
    }
    /// 직접 스캔한 공간들의 공간 고정점 (PlaySession 이 지우지 않고 지켜 둠)
    var pinIds: Set<UUID> { Set(list.flatMap { $0.pins ?? [] }) }
    private(set) var list: [Entry] = []
    var selected: String? {
        didSet { UserDefaults.standard.set(selected, forKey: "af.walkSpace") }
    }
    var busy: String?                     // 가져오는 중·저장 중 안내
    var lastNote: String?

    nonisolated static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("walkspaces", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    init() {
        selected = UserDefaults.standard.string(forKey: "af.walkSpace")
        if let d = try? Data(contentsOf: Self.dir.appendingPathComponent("index.json")),
           let l = try? JSONDecoder().decode([Entry].self, from: d) { list = l }
        if let s = selected, !list.contains(where: { $0.id == s }) { selected = list.first?.id }
    }

    private func saveIndex() {
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: Self.dir.appendingPathComponent("index.json"), options: .atomic) }
    }

    /// 공간 하나 읽기 (메인 밖에서 부름) — 손으로 고친 것(edits.json, 0.14.38)을 얹은 모습. 산책·탐험·팸 길찾기는 모두 이것을 씀
    nonisolated static func load(_ id: String) -> (WalkMap, [UInt8])? {
        guard let r = loadRaw(id) else { return nil }
        return (r.0.applying(edits(id)), r.1)
    }

    /// 원본 공간 (스캔·가져온 그대로 — 편집 화면의 바탕, 이름 바꾸기 저장)
    nonisolated static func loadRaw(_ id: String) -> (WalkMap, [UInt8])? {
        let f = dir.appendingPathComponent(id, isDirectory: true)
        guard let d = try? Data(contentsOf: f.appendingPathComponent("map.json")),
              var m = try? JSONDecoder().decode(WalkMap.self, from: d), m.v <= 1 else { return nil }
        // 0.13.78: 예전에 가져온 공간은 문 두께(toB)가 없음 → 어나더 스페이스 원본 배치가 남아 있으면 같은 순서로 채움
        if m.source == "as", m.doors.contains(where: { $0.toB == nil }), let sid = m.srcId, let lay = ASShare.loadLayout(sid) {
            let ds = lay.doors.filter { $0.nA.count >= 2 }
            if ds.count == m.doors.count { for k in ds.indices { m.doors[k].toB = ds[k].toB } }
        }
        let k = (try? Data(contentsOf: f.appendingPathComponent("kind.bin"))).map { [UInt8]($0) } ?? []
        return (m, k.count == m.kindW * m.kindH ? k : [])
    }

    nonisolated static func write(_ m: WalkMap, kind: [UInt8]) -> Bool {
        let f = dir.appendingPathComponent(m.id, isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(m) else { return false }
        do {
            try d.write(to: f.appendingPathComponent("map.json"), options: .atomic)
            try Data(kind).write(to: f.appendingPathComponent("kind.bin"), options: .atomic)
            return true
        } catch { return false }
    }

    func add(_ m: WalkMap, kind: [UInt8]) async -> Bool {
        let ok = await Task.detached(priority: .utility) { WalkStore.write(m, kind: kind) }.value
        guard ok else { return false }
        let shown = m.applying(Self.edits(m.id))
        let e = Entry(id: m.id, name: m.name, source: m.source, at: m.at, area: shown.area, furniture: !shown.furn.isEmpty, pins: m.pins.map(\.id))
        list.removeAll { $0.id == m.id }
        list.insert(e, at: 0)
        if selected == nil || m.source == "scan" { selected = m.id }
        saveIndex()
        return true
    }

    func rename(_ id: String, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].name = n
        saveIndex()
        if let r = Self.loadRaw(id) { var m = r.0; m.name = n; _ = Self.write(m, kind: r.1) }
    }

    func delete(_ id: String) {
        try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(id, isDirectory: true))
        list.removeAll { $0.id == id }
        if selected == id { selected = list.first?.id }
        saveIndex()
    }

    // MARK: 손으로 고친 것 (0.14.38)

    nonisolated static func editsURL(_ id: String) -> URL { dir.appendingPathComponent(id, isDirectory: true).appendingPathComponent("edits.json") }
    /// 이 공간에 손으로 고친 것 (없으면 빈 것)
    nonisolated static func edits(_ id: String) -> SpaceEdits {
        guard let d = try? Data(contentsOf: editsURL(id)), let e = try? JSONDecoder().decode(SpaceEdits.self, from: d), e.v <= 1 else { return SpaceEdits() }
        return e
    }
    nonisolated static func saveEdits(_ id: String, _ e: SpaceEdits) {
        let u = editsURL(id)
        if e.isEmpty { try? FileManager.default.removeItem(at: u); return }
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(e) { try? d.write(to: u, options: .atomic) }
    }
    /// 고친 뒤 목록의 넓이·가구 있음 표시를 새로 (편집 화면이 저장할 때)
    func refresh(_ id: String, area: Float, furniture: Bool) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        guard list[i].area != area || list[i].furniture != furniture else { return }
        list[i].area = area
        list[i].furniture = furniture
        saveIndex()
    }

    // MARK: 어나더 스페이스에서 가져오기

    /// 어나더 스페이스가 공유 폴더에 써 둔 공간들 (앱 그룹이 안 켜졌거나 없으면 빈 목록과 이유)
    nonisolated static func sharedSpaces() -> (list: [ASShare.Entry], note: String?) {
        guard ASShare.root != nil else { return ([], "공유 폴더를 열 수 없어요 — 앱 그룹 설정을 확인해 주세요") }
        guard let idx = ASShare.loadIndex() else { return ([], "공유된 공간이 없어요 · 어나더 스페이스를 한 번 켜 주세요") }
        if idx.v > ASShare.version { return ([], "어나더 팸을 업데이트해 주세요 (더 새 형식)") }
        return (idx.spaces, nil)
    }

    func importAS(_ e: ASShare.Entry) async -> String {
        busy = "'\(e.name)' 가져오는 중…"
        defer { busy = nil }
        let r = await Task.detached(priority: .utility) { () -> (WalkMap, [UInt8])? in WalkStore.convertAS(e) }.value
        guard let r else { return "'\(e.name)'을 읽지 못했어요 — 어나더 스페이스에서 그 공간을 다시 열어 주세요" }
        // 같은 공간을 다시 가져오면 바꿔 넣음 — 0.14.38: 팸에서 손으로 고친 것(가구·바닥)은 새로 가져온 공간에 그대로 옮김 (같은 평면 좌표)
        var keep = SpaceEdits()
        if let old = list.first(where: { $0.source == "as" && WalkStore.srcOf($0.id) == e.id }) { keep = Self.edits(old.id); delete(old.id) }
        if !keep.isEmpty { Self.saveEdits(r.0.id, keep) }
        guard await add(r.0, kind: r.1) else { return "저장하지 못했어요" }
        selected = r.0.id
        return e.furniture ? "'\(e.name)'을 가져왔어요" : "'\(e.name)'을 가져왔어요. 가구는 어나더 스페이스에서 한 번 탐험해야 생겨요"
    }

    nonisolated static func srcOf(_ id: String) -> String? { loadRaw(id)?.0.srcId }

    nonisolated static func convertAS(_ e: ASShare.Entry) -> (WalkMap, [UInt8])? {
        guard let sp = ASShare.loadSpace(e.id), let lay = ASShare.loadLayout(e.id) else { return nil }
        let kind = ASShare.loadKind(e.id, sp) ?? []
        let fu = ASShare.loadFurniture(e.id)
        var walls: [WalkMap.Seg] = []
        for w in lay.walls where w.a.count >= 2 && w.b.count >= 2 && w.n.count >= 2 {
            walls.append(.init(a: SIMD2<Float>(w.a[0], w.a[1]), b: SIMD2<Float>(w.b[0], w.b[1]), n: SIMD2<Float>(w.n[0], w.n[1])))
        }
        var doors: [WalkMap.DoorSeg] = []
        for d in lay.doors where d.nA.count >= 2 {
            let (a, b, n) = d.edge(for: d.roomA)
            doors.append(.init(a: a, b: b, n: n, glass: d.glass, toB: d.toB))
        }
        let m = WalkMap(id: "as-" + String(UUID().uuidString.prefix(8)), name: e.name, source: "as", srcId: e.id, at: Date().timeIntervalSince1970,
                        angle: sp.angle, ox: sp.ox, oz: sp.oz, floorY: sp.floorY,
                        res: lay.res, u0: lay.u0, v0: lay.v0, W: lay.W, H: lay.H, walk: lay.walk,
                        walls: walls, doors: doors, furnCell: fu?.cell ?? 0.1, furn: fu?.cols ?? [],
                        kindCell: sp.cell, kindW: kind.isEmpty ? 0 : sp.w, kindH: kind.isEmpty ? 0 : sp.h, pins: [])
        return (m, kind)
    }

    // MARK: 직접 스캔한 그물 → 공간

    /// tris: 세계 좌표 삼각형(분류), path: 스캔하며 지나간 머리 자리(바닥 xz), floorY: 바닥 높이.
    /// 반환 nil = 걸을 수 있는 곳이 너무 작음(2m² 밑)
    nonisolated static func build(tris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt8)], path: [SIMD2<Float>], floorY: Float, name: String) -> (WalkMap, [UInt8])? {
        let live = ASAlign.live(triangles: tris)
        let ang = live.dir
        let ex = SIMD2<Float>(cos(ang), sin(ang)), ez = SIMD2<Float>(-sin(ang), cos(ang))
        func pl(_ q: SIMD2<Float>) -> SIMD2<Float> { SIMD2<Float>(simd_dot(q, ex), simd_dot(q, ez)) }
        // 1) 점 찍기 (삼각형 안 4cm 간격): 바닥 / 벽 / 그 밖(가구)
        var floorP: [SIMD2<Float>] = [], wallP: [SIMD2<Float>] = [], obstP: [(SIMD2<Float>, Float)] = []
        for (a, b, c, cls) in tris {
            let cr = simd_cross(b - a, c - a)
            let len = simd_length(cr)
            guard len > 1e-8 else { continue }
            let n = cr / len
            if cls == MeshCls.ceiling { continue }
            let edge = max(simd_distance(a, b), simd_distance(b, c), simd_distance(c, a))
            let k = min(10, max(1, Int(edge / 0.04)))
            let isWall = cls == MeshCls.wall || cls == MeshCls.window || cls == MeshCls.door
            for i in 0...k { for j in 0...(k - i) {
                let u = Float(i) / Float(k), v = Float(j) / Float(k)
                let p = a + (b - a) * u + (c - a) * v
                let h = p.y - floorY
                let q = pl(SIMD2<Float>(p.x, p.z))
                if (cls == MeshCls.floor || n.y > 0.8) && abs(h) < 0.08 { floorP.append(q) }
                else if isWall { if h > 0.15 && h < 2.1 { wallP.append(q) } }
                else if h > 0.04 && h < 2.0 { obstP.append((q, h)) }
            } }
        }
        guard floorP.count > 200 else { return nil }
        var lo = SIMD2<Float>(.greatestFiniteMagnitude, .greatestFiniteMagnitude), hi = -lo
        for q in floorP { lo = simd_min(lo, q); hi = simd_max(hi, q) }
        lo -= 0.4; hi += 0.4
        let res: Float = 0.05
        let W = min(500, Int(((hi.x - lo.x) / res).rounded(.up))), H = min(500, Int(((hi.y - lo.y) / res).rounded(.up)))
        guard W > 4, H > 4 else { return nil }
        func ci(_ q: SIMD2<Float>) -> Int? {
            let i = Int(((q.x - lo.x) / res).rounded(.down)), j = Int(((q.y - lo.y) / res).rounded(.down))
            return i >= 0 && j >= 0 && i < W && j < H ? j * W + i : nil
        }
        var fl = [UInt8](repeating: 0, count: W * H), wl = fl
        var ob = [Float](repeating: 0, count: W * H)
        for q in floorP { if let c = ci(q) { fl[c] = 1 } }
        for q in wallP { if let c = ci(q) { wl[c] = 1 } }
        for (q, h) in obstP { if let c = ci(q) { ob[c] = max(ob[c], h) } }
        // 2) 걸을 수 있는 칸 = 바닥이 보였고 벽·가구(4cm↑)가 없는 칸. 그물 구멍은 둘레 8칸 중 5칸이 걸을 수 있으면 메움
        var wk = [UInt8](repeating: 0, count: W * H)
        for c in 0..<(W * H) where fl[c] != 0 && wl[c] == 0 && ob[c] < 0.04 { wk[c] = 1 }
        for _ in 0..<2 {
            var nw = wk
            for j in 1..<(H - 1) { for i in 1..<(W - 1) {
                let c = j * W + i
                guard wk[c] == 0, wl[c] == 0, ob[c] < 0.04 else { continue }
                var s = 0
                for dj in -1...1 { for di in -1...1 where di != 0 || dj != 0 { s += Int(wk[c + dj * W + di]) } }
                if s >= 5 { nw[c] = 1 }
            } }
            wk = nw
        }
        // 부스러기 칸 지움 (둘레 8칸 중 2칸 이하)
        var nw = wk
        for j in 1..<(H - 1) { for i in 1..<(W - 1) {
            let c = j * W + i
            guard wk[c] != 0 else { continue }
            var s = 0
            for dj in -1...1 { for di in -1...1 where di != 0 || dj != 0 { s += Int(wk[c + dj * W + di]) } }
            if s <= 2 { nw[c] = 0 }
        } }
        wk = nw
        // 3) 지나간 자리에서 이어진 곳만 (집 밖·거울 속·다른 층 조각 버림)
        var seen = [UInt8](repeating: 0, count: W * H)
        var stack: [Int] = []
        for p in path {
            guard let c = ci(pl(p)) else { continue }
            // 머리 아래가 가구여도 가장 가까운 걸을 수 있는 칸에서 시작 (반경 40cm)
            let i0 = c % W, j0 = c / W
            var best: Int?, bd = Int.max
            for dj in -8...8 { for di in -8...8 {
                let i = i0 + di, j = j0 + dj
                guard i >= 0, j >= 0, i < W, j < H, wk[j * W + i] != 0 else { continue }
                let d = di * di + dj * dj
                if d < bd { bd = d; best = j * W + i }
            } }
            if let b = best, seen[b] == 0 { seen[b] = 1; stack.append(b) }
        }
        while let c = stack.popLast() {
            let i = c % W, j = c / W
            for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let a = i + di, b = j + dj
                guard a >= 0, b >= 0, a < W, b < H else { continue }
                let n = b * W + a
                if wk[n] != 0 && seen[n] == 0 { seen[n] = 1; stack.append(n) }
            }
        }
        wk = seen
        let walkN = wk.reduce(0) { $0 + Int($1) }
        guard Float(walkN) * res * res > 2 else { return nil }
        // 4) 벽 줄: '집 안'(걸을 수 있는 칸 + 그 곁 1.2m 안의 가구 칸)과 바깥 사이 경계 (곧은 줄로 합침). n = 집 안 쪽.
        //    가구 뒤 실제 벽에도 경계가 서도록 가구 칸을 집 안에 넣음 (가구 칸 자체는 가구 사물이 덮음)
        var inn = wk
        var dist = [Int](repeating: Int.max, count: W * H)
        var queue: [Int] = []
        for c in 0..<(W * H) where wk[c] != 0 { dist[c] = 0; queue.append(c) }
        var qi = 0
        while qi < queue.count {
            let c = queue[qi]; qi += 1
            guard dist[c] < 24 else { continue }
            let i = c % W, j = c / W
            for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let a = i + di, b = j + dj
                guard a >= 0, b >= 0, a < W, b < H else { continue }
                let n = b * W + a
                guard dist[n] == Int.max, ob[n] >= 0.04, wl[n] == 0 else { continue }
                dist[n] = dist[c] + 1
                inn[n] = 1
                queue.append(n)
            }
        }
        func isWalk(_ i: Int, _ j: Int) -> Bool { i >= 0 && j >= 0 && i < W && j < H && inn[j * W + i] != 0 }
        func isFurn(_ i: Int, _ j: Int) -> Bool { false }
        var walls: [WalkMap.Seg] = []
        // 가로 경계 (v = j·res 줄: 칸 (i, j-1) 과 (i, j) 사이)
        for j in 0...H {
            for side in 0..<2 {
                var run: Int? = nil
                for i in 0...W {
                    let e = i < W && (side == 0 ? (isWalk(i, j - 1) && !isWalk(i, j) && !isFurn(i, j))
                                                 : (isWalk(i, j) && !isWalk(i, j - 1) && !isFurn(i, j - 1)))
                    if e { if run == nil { run = i } }
                    else if let r = run {
                        let v = Float(j) * res
                        walls.append(.init(a: SIMD2<Float>(Float(r) * res, v), b: SIMD2<Float>(Float(i) * res, v), n: SIMD2<Float>(0, side == 0 ? -1 : 1)))
                        run = nil
                    }
                }
            }
        }
        // 세로 경계 (u = i·res 줄: 칸 (i-1, j) 과 (i, j) 사이)
        for i in 0...W {
            for side in 0..<2 {
                var run: Int? = nil
                for j in 0...H {
                    let e = j < H && (side == 0 ? (isWalk(i - 1, j) && !isWalk(i, j) && !isFurn(i, j))
                                                 : (isWalk(i, j) && !isWalk(i - 1, j) && !isFurn(i - 1, j)))
                    if e { if run == nil { run = j } }
                    else if let r = run {
                        let u = Float(i) * res
                        walls.append(.init(a: SIMD2<Float>(u, Float(r) * res), b: SIMD2<Float>(u, Float(j) * res), n: SIMD2<Float>(side == 0 ? -1 : 1, 0)))
                        run = nil
                    }
                }
            }
        }
        // 5) 가구 기둥 (10cm 칸, 걸을 수 있는 곳에서 30cm 안의 것만 — 벽 너머 다른 집·층 조각 버림)
        let fc: Float = 0.1
        let FW = Int((Float(W) * res / fc).rounded(.up)), FH = Int((Float(H) * res / fc).rounded(.up))
        var fh = [Float](repeating: 0, count: FW * FH)
        for j in 0..<H { for i in 0..<W where ob[j * W + i] >= 0.04 && wl[j * W + i] == 0 {
            let a = i / 2, b = j / 2
            fh[b * FW + a] = max(fh[b * FW + a], ob[j * W + i])
        } }
        var near = [UInt8](repeating: 0, count: FW * FH)
        for j in 0..<H { for i in 0..<W where wk[j * W + i] != 0 {
            let a = i / 2, b = j / 2
            for db in -3...3 { for da in -3...3 {
                let x = a + da, y = b + db
                if x >= 0, y >= 0, x < FW, y < FH { near[y * FW + x] = 1 }
            } }
        } }
        var furn: [Int32] = []
        for b in 0..<FH { for a in 0..<FW where fh[b * FW + a] >= 0.04 && near[b * FW + a] != 0 {
            furn += [Int32(a), Int32(b), Int32(min(20, max(1, (fh[b * FW + a] / fc).rounded(.up))))]
        } }
        // 6) 벽 맞추기 지도 (10cm): 2 벽 · 1 바닥
        var kind = [UInt8](repeating: 0, count: FW * FH)
        for j in 0..<H { for i in 0..<W {
            let c = (j / 2) * FW + i / 2
            if wl[j * W + i] != 0 { kind[c] = 2 } else if fl[j * W + i] != 0 && kind[c] == 0 { kind[c] = 1 }
        } }
        // 평면 원점 = lo (평면 좌표가 0 부터 시작하게)
        let o = ex * lo.x + ez * lo.y
        let m = WalkMap(id: "scan-" + String(UUID().uuidString.prefix(8)), name: name, source: "scan", srcId: nil, at: Date().timeIntervalSince1970,
                        angle: ang, ox: o.x, oz: o.y, floorY: floorY,
                        res: res, u0: 0, v0: 0, W: W, H: H, walk: Data(wk),
                        walls: walls, doors: [], furnCell: fc, furn: furn,
                        kindCell: fc, kindW: FW, kindH: FH, pins: [])
        return (m, kind)
    }
}

/// 산책 공간 스캔 중 (설정 > 산책 공간 > 공간 스캔하기): 집을 천천히 걸으며 바닥·벽·가구를 봄.
/// 본 바닥은 초록 칸으로 바닥에 깔아 보여 줌 (어디를 더 봐야 하는지 알 수 있게)
@MainActor @Observable
final class WalkScan {
    var area: Float = 0
    var walls: Float = 0
    var building = false
    var result: String?
    @ObservationIgnored let keeper = MeshKeeper()
    @ObservationIgnored var path: [SIMD2<Float>] = []
    @ObservationIgnored var pathAt: Double = 0
    @ObservationIgnored var overlayAt: Double = 0
    @ObservationIgnored var computing = false
    @ObservationIgnored let overlay = Entity()
    @ObservationIgnored private var tile: ModelEntity?

    /// 본 바닥 20cm 칸과 벽 칸 수 (메인 밖에서)
    nonisolated static func cells(_ tris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, UInt8)], floorY fy: Float) -> (floor: [SIMD2<Int32>], wall: Int) {
        var f = Set<SIMD2<Int32>>(), w = Set<SIMD2<Int32>>()
        for (a, b, c, k) in tris {
            let m = (a + b + c) / 3
            let n = simd_cross(b - a, c - a)
            let l = simd_length(n)
            guard l > 1e-9 else { continue }
            let key = SIMD2<Int32>(Int32((m.x / 0.2).rounded(.down)), Int32((m.z / 0.2).rounded(.down)))
            if (k == MeshCls.floor || n.y / l > 0.8) && abs(m.y - fy) < 0.08 { f.insert(key) }
            else if k == MeshCls.wall && m.y - fy > 0.3 && m.y - fy < 2 { w.insert(key) }
        }
        return (Array(f), w.count)
    }

    func show(_ floor: [SIMD2<Int32>], walls wc: Int, floorY fy: Float) {
        area = Float(floor.count) * 0.04
        walls = Float(wc) * 0.2
        var m = WMesh()
        for k in floor {
            let x0 = Float(k.x) * 0.2 + 0.01, z0 = Float(k.y) * 0.2 + 0.01, x1 = x0 + 0.18, z1 = z0 + 0.18
            m.quad(V3(x0, fy + 0.01, z0), V3(x1, fy + 0.01, z0), V3(x1, fy + 0.01, z1), V3(x0, fy + 0.01, z1), normal: V3(0, 1, 0))
        }
        tile?.removeFromParent()
        var mat = UnlitMaterial(color: UIColor(red: 0.45, green: 1, blue: 0.6, alpha: 1))
        mat.blending = .transparent(opacity: .init(floatLiteral: 0.28))
        tile = m.entity(mat, "scanfloor")
        if let t = tile { overlay.addChild(t) }
    }
}
