import Foundation
import simd

/// 0.14.38 화면 확인용 본보기 (CI '화면 찍기' .github/workflows/screens.yml 이 시뮬레이터에서 실행 인자 `-afScreens <이름>` 으로 켬).
/// 인자가 없으면(기기·TestFlight 는 늘) 아무것도 하지 않음 — 팸·공간을 건드리지 않음.
/// 이름: settings(설정 첫 화면) · pet(팸 화면) · spaces(공간 목록) · space(공간 화면) · edit(가구 편집 창) · floor(바닥 편집 창)
@MainActor enum ScreenDemo {
    static let name: String? = {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-afScreens"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }()
    static let spaceId = "scan-demo0001"
    static var opensEditor: Bool { name == "edit" || name == "floor" }

    /// 설정을 열 때 바로 들어가 있을 화면
    static var settingsPath: [SettingsTab.Route] {
        switch name {
        case "pet": return AppModel.shared.family.pets.first.map { [.pet($0.id)] } ?? []
        case "spaces": return [.spaces]
        case "space": return [.spaces, .space(spaceId)]
        default: return []
        }
    }

    /// 편집 창을 열었을 때 해 둘 것 (가구 하나 고르고 옮김 / 바닥 넓히고 막음)
    static var edit: ((SpaceEditModel) -> Void)? {
        switch name {
        case "edit":
            return { m in
                m.tap(at: SIMD2<Float>(1.5, 0.7))                 // 소파 → 상자
                if let i = m.sel {
                    m.beginDrag()
                    var b = m.boxes[i]
                    b.cz += 0.6
                    m.setBox(i, b)
                    m.endDrag(moved: true)
                }
                m.addBox(near: SIMD2<Float>(4.6, 3.4))
                m.tap(at: SIMD2<Float>(1.5, 1.3))
            }
        case "floor":
            return { m in
                m.mode = .floor
                m.floorAdd = true
                m.addFloor(SIMD2<Float>(5.2, 3.0), SIMD2<Float>(7.5, 4.4))
                m.floorAdd = false
                m.addFloor(SIMD2<Float>(0.2, 3.4), SIMD2<Float>(1.4, 4.7))
            }
        default: return nil
        }
    }

    /// 앱을 켤 때 (App init): 본보기 팸 여섯·본보기 공간 — 저장된 팸 대신 (시뮬레이터에서만)
    static func setUp() {
        guard name != nil else { return }
        let now = Date().timeIntervalSince1970
        func pet(_ species: String, _ name: String, _ male: Bool, days: Double, tricks: [String: Float], words: [String: [String: Float]]) -> PetState {
            var p = PetState()
            p.species = species; p.name = name; p.male = male
            p.born = now - days / p.breed.rate * 86400
            p.tricks = tricks; p.words = words
            return p
        }
        var f = Family()
        f.pets = [
            pet("maltese", "도카", true, days: 400, tricks: ["sit": 1, "down": 0.8, "paw": 0.6, "roll": 0.3], words: ["앉아": ["sit": 0.9], "엎드려": ["down": 0.7]]),
            pet("cocker", "깨몽", false, days: 160, tricks: ["sit": 0.7, "speak": 0.4], words: ["앉아": ["sit": 0.6]]),
            pet("dachshund", "소시", true, days: 90, tricks: ["sit": 0.3], words: [:]),
            pet("persian_chinchilla", "타샤", false, days: 280, tricks: ["sit": 0.9, "five": 0.5], words: ["하이파이브": ["five": 0.5]]),
            pet("siamese", "은비", false, days: 120, tricks: [:], words: [:]),
            pet("bengal", "호두", true, days: 60, tricks: ["spin": 0.2], words: [:]),
        ]
        f.active = f.pets[0].id
        AppModel.shared.family = f
        AppModel.shared.tab = MenuTab.settings.rawValue
        // 본보기 공간: 거실(5m × 4.5m) + 오른쪽 방, 사이 벽에 문 자리. 소파·탁자·책장·침대
        let (m, k) = demoSpace()
        _ = WalkStore.write(m, kind: k)
        WalkStore.saveEdits(m.id, SpaceEdits())
        Task { @MainActor in
            _ = await WalkStore.shared.add(m, kind: k)
            WalkStore.shared.selected = m.id
        }
    }

    static func demoSpace() -> (WalkMap, [UInt8]) {
        let res: Float = 0.05, W = 160, H = 110          // 8m × 5.5m
        var walk = [UInt8](repeating: 0, count: W * H)
        func fill(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float, _ v: UInt8) {
            for j in 0..<H { for i in 0..<W {
                let p = SIMD2<Float>((Float(i) + 0.5) * res, (Float(j) + 0.5) * res)
                if p.x > x0 && p.x < x1 && p.y > z0 && p.y < z1 { walk[j * W + i] = v }
            } }
        }
        fill(0.3, 0.3, 5.0, 4.8, 1)             // 거실
        fill(5.1, 0.3, 7.6, 3.2, 1)             // 방
        fill(4.95, 1.4, 5.15, 2.3, 1)           // 문 자리
        var furn: [Int32] = []
        func box(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float, _ h: Int32) {
            for a in Int32(x0 * 10)..<Int32(x1 * 10) { for b in Int32(z0 * 10)..<Int32(z1 * 10) {
                furn += [a, b, h]
                let p = SIMD2<Float>((Float(a) + 0.5) * 0.1, (Float(b) + 0.5) * 0.1)
                let i = Int(p.x / res), j = Int(p.y / res)
                for dj in -1...0 { for di in -1...0 where i + di >= 0 && j + dj >= 0 && i + di < W && j + dj < H { walk[(j + dj) * W + (i + di)] = 0 } }
            } }
        }
        box(1.0, 0.4, 2.0, 1.0, 5)               // 소파 50cm
        box(2.6, 1.8, 3.4, 2.6, 7)               // 탁자 70cm
        box(0.4, 3.9, 0.8, 4.7, 18)              // 책장 1.8m
        box(5.8, 0.4, 7.4, 1.6, 5)               // 침대
        // 벽: 걸을 칸(+ 곁 가구 칸) 경계 (FamCore 의 같은 계산 — 전체를 '고친 곳'으로)
        var fm: [SIMD2<Int32>: Float] = [:]
        var k = 0
        while k + 2 < furn.count { fm[SIMD2<Int32>(furn[k], furn[k + 1])] = Float(furn[k + 2]) * 0.1; k += 3 }
        let g = SpaceEdit.Grid(W: W, H: H, res: res, u0: 0, v0: 0, walk: walk, furnCell: 0.1, furn: fm, walls: [])
        let walls = SpaceEdit.rewall(g, old: [], edited: [SpaceEdits.Rect(SIMD2<Float>(-1, -1), SIMD2<Float>(9, 7))])
        let m = WalkMap(id: spaceId, name: "본보기 집", source: "scan", srcId: nil, at: Date().timeIntervalSince1970,
                        angle: 0, ox: 0, oz: 0, floorY: 0, res: res, u0: 0, v0: 0, W: W, H: H, walk: Data(walk),
                        walls: walls.map { WalkMap.Seg(a: $0.a, b: $0.b, n: $0.n) },
                        doors: [WalkMap.DoorSeg(a: SIMD2<Float>(5.0, 1.4), b: SIMD2<Float>(5.0, 2.3), n: SIMD2<Float>(-1, 0), glass: false)],
                        furnCell: 0.1, furn: furn, kindCell: 0.1, kindW: 0, kindH: 0, pins: [])
        return (m, [])
    }
}
