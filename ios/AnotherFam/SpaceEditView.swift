import SwiftUI
import CoreGraphics
import simd

/// 0.14.38 공간·가구 편집 (형선님 12/22 '어나더 스페이스처럼 가져온 공간이든 직접 스캔한 공간이든 공간과 가구를 편집').
///
/// 어나더 스페이스의 두 가지를 한 창에:
/// · 메인의 '방 구성'(위에서 본 지도) → 이 창의 지도. '가구'에서 가구를 누르면 상자가 되어 끌어 옮기고 모서리로 크기를 바꿈,
///   '바닥'에서 끌어 사각형을 그려 바닥을 넓히거나 막음
/// · 테마 중 '가구 맞추기'(현실 위에 가구 상자) → 산책·탐험 중 이 창을 열면 가상 세계를 잠시 걷고 현실 위에 가구 상자를 보여 줌.
///   상자를 손으로 집어 끌어도 옮겨지고(지도와 같은 편집), '완료'를 누르면 고친 가구로 세계가 다시 나타남
/// 고친 것은 바로 저장 (원본은 그대로 — '처음 상태로'). 팸 길찾기·오를 면·가상 세계가 모두 고친 모습(WalkStore.load)을 씀
@MainActor @Observable
final class SpaceEditModel {
    enum Mode: String, CaseIterable, Identifiable { case furniture = "가구", floor = "바닥"; var id: String { rawValue } }
    typealias V2 = SIMD2<Float>

    let id: String
    var name = ""
    var source = ""
    private(set) var base: SpaceEdit.Grid?
    private(set) var doors: [SpaceEdit.Wall] = []
    private(set) var edits = SpaceEdits()
    /// 상자를 뺀 편집을 얹은 칸 (그리기 — 걸을 칸·벽·남은 스캔 가구)
    private(set) var shown: SpaceEdit.Grid?
    private(set) var image: CGImage?
    var sel: Int? { didSet { if sel != oldValue { refreshOverlap(); syncWorld() } } }
    private(set) var overlap = false
    var mode: Mode = .furniture { didSet { if mode != oldValue { sel = nil } } }
    var floorAdd = true
    private(set) var undoStack: [SpaceEdits] = []
    private(set) var note: String? = "공간을 읽는 중…"
    /// 원본에서 걸을 수 있는 곳을 둘러싼 사각형 (지도를 꽉 차게 보일 때 — 넓혀도 지도가 튀지 않게 원본 기준)
    private(set) var lo = V2(0, 0)
    private(set) var hi = V2(1, 1)
    /// 끄는 중 (끄는 동안은 저장·겹침 계산을 미룸)
    private(set) var dragging = false
    @ObservationIgnored private var shownKey: SpaceEdits?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var finished = false

    init(id: String) { self.id = id }

    var box: SpaceEdits.Box? { sel.flatMap { $0 >= 0 && $0 < edits.adds.count ? edits.adds[$0] : nil } }
    var boxes: [SpaceEdits.Box] { edits.adds }

    /// 산책·탐험 중인 같은 공간의 가상 세계 (있으면 그 안에도 상자를 보여 줌)
    var world: WalkWorld? {
        guard let w = AppModel.shared.session?.walkWorld, w.spaceId == id else { return nil }
        return w
    }

    func load() async {
        let sid = id
        let r = await Task.detached(priority: .userInitiated) { () -> (WalkMap, SpaceEdits)? in
            guard let r = WalkStore.loadRaw(sid) else { return nil }
            return (r.0, WalkStore.edits(sid))
        }.value
        guard let r else { note = "이 공간을 읽지 못했어요"; return }
        name = r.0.name
        source = r.0.source
        base = r.0.editGrid
        doors = r.0.doors.map { SpaceEdit.Wall(a: $0.a, b: $0.b, n: $0.n) }
        edits = r.1
        if let g = base {
            var a = V2(.greatestFiniteMagnitude, .greatestFiniteMagnitude), b = -a
            for j in stride(from: 0, to: g.H, by: 2) { for i in stride(from: 0, to: g.W, by: 2) where g.walk[j * g.W + i] != 0 {
                let c = g.center(i, j); a = simd_min(a, c); b = simd_max(b, c)
            } }
            if a.x > b.x { a = g.lo; b = g.hi }
            lo = a; hi = b
        }
        note = nil
        rebuildShown()
        if let d = ScreenDemo.edit { d(self) }
        syncWorld()
    }

    // MARK: 고치기

    private func push() {
        undoStack.append(edits)
        if undoStack.count > 80 { undoStack.removeFirst() }
    }

    /// 편집 한 번 (되돌리기에 남김)
    func change(_ f: (inout SpaceEdits) -> Void) {
        var e = edits
        f(&e)
        guard e != edits else { return }
        push()
        edits = e
        changed()
    }

    private func changed() {
        if let s = sel, s >= edits.adds.count { sel = nil }
        rebuildShown()
        refreshOverlap()
        scheduleSave()
        syncWorld()
    }

    private func rebuildShown() {
        guard let b = base else { return }
        let key = SpaceEdits(adds: [], erases: edits.erases, floor: edits.floor)
        guard key != shownKey || shown == nil else { return }
        shownKey = key
        let g = SpaceEdit.apply(key, to: b)
        shown = g
        image = Self.render(g)
    }

    private func refreshOverlap() {
        guard !dragging, let i = sel, let b = base else { overlap = false; return }
        overlap = SpaceEdit.overlaps(i, edits: edits, base: b)
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        edits = last
        changed()
    }

    func reset() {
        guard !edits.isEmpty else { return }
        push()
        sel = nil
        edits = SpaceEdits()
        changed()
    }

    /// 지도(또는 공간)에서 누름: 가구 모드면 누른 가구를 고름 (스캔 가구는 상자로 바꿈). 빈 곳이면 고른 것을 놓음
    func tap(at p: V2) {
        guard mode == .furniture, let b = base else { return }
        guard let pk = SpaceEdit.pick(at: p, edits: edits, base: b) else { sel = nil; return }
        if case .box(let i) = pk { sel = i; return }
        var e = edits
        guard let i = SpaceEdit.adopt(pk, into: &e, cell: b.furnCell) else { return }
        push()
        edits = e
        sel = i
        changed()
    }

    /// 새 가구 (60 × 40cm, 높이 40cm) — 보이는 곳 가운데에서 가장 가까운 걸을 수 있는 자리
    func addBox(near p: V2) {
        guard let g = shown else { return }
        var at = p
        if !g.walkable(at) {
            var best: (V2, Float)?
            for j in stride(from: 0, to: g.H, by: 2) { for i in stride(from: 0, to: g.W, by: 2) where g.walk[j * g.W + i] != 0 {
                let c = g.center(i, j), d = simd_distance(c, p)
                if best == nil || d < best!.1 { best = (c, d) }
            } }
            if let b = best { at = b.0 }
        }
        change { $0.adds.append(.init(cx: Self.snap(at.x), cz: Self.snap(at.y), w: 0.6, d: 0.4, h: 0.4)) }
        sel = edits.adds.count - 1
        settle()
    }

    func deleteSel() {
        guard let i = sel, i < edits.adds.count else { return }
        sel = nil
        change { $0.adds.remove(at: i) }
    }

    func rotateSel() {
        guard let i = sel else { return }
        change { e in
            guard i < e.adds.count else { return }
            let w = e.adds[i].w
            e.adds[i].w = e.adds[i].d
            e.adds[i].d = w
        }
        settle()
    }

    /// 폭·깊이·높이·올려 둔 높이 고치기 (폭·깊이 5cm, 높이 10cm 단위 — 가구 칸 높이가 10cm 라 그대로 보이게)
    func resize(dw: Float = 0, dd: Float = 0, dh: Float = 0, dy: Float = 0) {
        guard let i = sel else { return }
        change { e in
            guard i < e.adds.count else { return }
            var b = e.adds[i]
            b.w = max(0.1, min(6, Self.snap(b.w + dw)))
            b.d = max(0.1, min(6, Self.snap(b.d + dd)))
            b.h = max(0.1, min(2.5, Self.snap(b.h + dh, 0.1)))
            b.y = max(0, min(2.2, Self.snap(b.y + dy, 0.1)))
            e.adds[i] = b
        }
    }

    // MARK: 끌기 (지도·공간 안 손)

    func beginDrag() {
        guard !dragging else { return }
        push()
        dragging = true
    }

    /// 끄는 동안 상자 자리·크기 (되돌리기는 끌기 시작 때 한 번만)
    func setBox(_ i: Int, _ b: SpaceEdits.Box) {
        guard i >= 0, i < edits.adds.count, edits.adds[i] != b else { return }
        edits.adds[i] = b
        syncWorld()
    }

    func endDrag(moved: Bool) {
        guard dragging else { return }
        dragging = false
        if !moved, let last = undoStack.last, last == edits { undoStack.removeLast() }
        if moved { settle() } else { refreshOverlap() }
    }

    /// 옮긴 뒤: 아래에 가구가 있으면 그 위에 얹음(밑면 = 받침 윗면), 없으면 바닥 — 어나더 스페이스 가구 맞추기처럼
    private func settle() {
        guard let i = sel, let b = base, i < edits.adds.count else { changed(); return }
        let y = SpaceEdit.restHeight(for: i, edits: edits, base: b)
        if abs(edits.adds[i].y - y) > 0.005 { edits.adds[i].y = y }
        changed()
    }

    func addFloor(_ a: V2, _ b: V2) {
        let r = SpaceEdits.Rect(V2(Self.snap(a.x), Self.snap(a.y)), V2(Self.snap(b.x), Self.snap(b.y)))
        guard r.w >= 0.1, r.d >= 0.1 else { return }
        let add = floorAdd
        change { $0.floor.append(.init(r: r, add: add)) }
    }

    static func snap(_ x: Float, _ step: Float = 0.05) -> Float { (x / step).rounded() * step }

    // MARK: 저장 · 공간 안

    private func scheduleSave() {
        saveTask?.cancel()
        let e = edits, sid = id
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await Self.write(sid, e)
            _ = self
        }
    }

    /// 고친 것을 저장하고 목록(넓이·가구 있음)을 새로
    private static func write(_ sid: String, _ e: SpaceEdits) async {
        let r = await Task.detached(priority: .utility) { () -> (Float, Bool)? in
            WalkStore.saveEdits(sid, e)
            guard let m = WalkStore.load(sid)?.0 else { return nil }
            return (m.area, !m.furn.isEmpty)
        }.value
        if let r { WalkStore.shared.refresh(sid, area: r.0, furniture: r.1) }
    }

    /// 창을 닫음 ('완료'): 바로 저장하고, 산책·탐험 중이면 고친 가구로 세계를 다시 보여 줌
    func finish() {
        guard !finished else { return }
        finished = true
        saveTask?.cancel()
        let e = edits, sid = id
        let w = world
        if SpaceEditLive.model === self { SpaceEditLive.model = nil }
        Task {
            await Self.write(sid, e)
            guard let w else { return }
            let m = await Task.detached(priority: .userInitiated) { WalkStore.load(sid)?.0 }.value
            w.endEdit(m)
        }
    }

    func syncWorld() {
        guard !finished, let w = world, let g = shown else { return }
        SpaceEditLive.model = self
        w.showEdit(edits, scan: g, sel: sel, overlap: overlap && !dragging)
    }

    /// 지도에 그릴 지금 자리 (산책·탐험 중이면 나와 팸) — 평면 좌표
    func liveMarks() -> (me: (V2, V2)?, pets: [V2]) {
        guard let w = world else { return (nil, []) }
        return w.editMarks()
    }

    // MARK: 그림

    /// 걸을 칸(푸른 회색)·스캔 가구(높이에 따라 밝은 베이지 → 짙은 갈색) — 칸 하나가 점 하나
    static func render(_ g: SpaceEdit.Grid) -> CGImage? {
        let W = g.W, H = g.H
        guard W > 0, H > 0 else { return nil }
        var px = [UInt8](repeating: 0, count: W * H * 4)
        for j in 0..<H { for i in 0..<W {
            let o = (j * W + i) * 4
            let top = g.furnTop(g.center(i, j))
            if top >= SpaceEdit.minFurn {
                let t = min(1, top / 1.6)
                px[o] = UInt8(214 - 70 * t); px[o + 1] = UInt8(200 - 78 * t); px[o + 2] = UInt8(178 - 82 * t); px[o + 3] = 255
            } else if g.walk[j * W + i] != 0 {
                px[o] = 66; px[o + 1] = 86; px[o + 2] = 96; px[o + 3] = 255
            }
        } }
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return px.withUnsafeMutableBytes { buf -> CGImage? in
            guard let ctx = CGContext(data: buf.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return ctx.makeImage()
        }
    }
}

/// 지금 열린 편집 (공간 안에서 상자를 손으로 끌 때 PlaySession 이 찾음)
@MainActor enum SpaceEditLive {
    static weak var model: SpaceEditModel?
}

/// 편집 창 (WindowGroup "spaceEdit" — 공간 id)
struct SpaceEditView: View {
    let spaceId: String
    @State private var m: SpaceEditModel
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var zoom: CGFloat = 1
    @State private var zoomBase: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var drag: Drag?
    @State private var floorA: SIMD2<Float>?
    @State private var floorB: SIMD2<Float>?
    @State private var askReset = false
    @State private var askDelete = false
    typealias V2 = SIMD2<Float>

    enum Drag {
        case corner(Int, Int, SpaceEdits.Box)       // 상자 번호, 모서리, 끌기 전 상자
        case move(Int, SpaceEdits.Box, V2)          // 상자 번호, 끌기 전 상자, 누른 곳(평면)
        case pan(CGSize)
        case floor
    }

    init(spaceId: String) {
        self.spaceId = spaceId
        _m = State(initialValue: SpaceEditModel(id: spaceId))
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                topBar
                GeometryReader { geo in mapArea(geo.size) }
                    .background(Color.black.opacity(0.28))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding([.horizontal, .bottom], 18)
            }
            Divider()
            panel.frame(width: 340)
        }
        .task { await m.load() }
        .onDisappear { m.finish() }
        .confirmationDialog("손으로 고친 것을 모두 지우고 처음 상태로 돌릴까요?", isPresented: $askReset, titleVisibility: .visible) {
            Button("처음 상태로", role: .destructive) { m.reset() }
            Button("취소", role: .cancel) {}
        }
    }

    // MARK: 위 줄

    private var topBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(m.name.isEmpty ? "공간 편집" : m.name).font(.title2.weight(.bold)).lineLimit(1)
                Text(m.source == "scan" ? "직접 스캔한 공간" : (m.source.isEmpty ? " " : "어나더 스페이스에서 가져온 공간"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Picker("편집", selection: $m.mode) {
                ForEach(SpaceEditModel.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 220)
        }
        .padding(.horizontal, 26)
        .frame(height: 84)
    }

    // MARK: 지도

    private struct Xf {
        let s: CGFloat, o: CGPoint, lo: SIMD2<Float>
        func screen(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: o.x + s * CGFloat(p.x - lo.x), y: o.y + s * CGFloat(p.y - lo.y)) }
        func plane(_ q: CGPoint) -> SIMD2<Float> { SIMD2<Float>(lo.x + Float((q.x - o.x) / s), lo.y + Float((q.y - o.y) / s)) }
        func rect(_ b: SpaceEdits.Box) -> CGRect {
            let a = screen(SIMD2<Float>(b.cx - b.w / 2, b.cz - b.d / 2)), c = screen(SIMD2<Float>(b.cx + b.w / 2, b.cz + b.d / 2))
            return CGRect(x: min(a.x, c.x), y: min(a.y, c.y), width: abs(c.x - a.x), height: abs(c.y - a.y))
        }
    }

    /// 걸을 수 있는 곳이 화면에 꽉 차게 (원본 칸 기준 — 넓혀도 지도가 튀지 않게)
    private func xf(_ size: CGSize) -> Xf? {
        guard m.base != nil, size.width > 10, size.height > 10 else { return nil }
        let lo = m.lo - 0.6, hi = m.hi + 0.6
        let w = hi - lo
        let base = min(size.width / CGFloat(w.x), size.height / CGFloat(w.y))
        let s = base * zoom
        let o = CGPoint(x: size.width / 2 + pan.width - s * CGFloat(w.x) / 2, y: size.height / 2 + pan.height - s * CGFloat(w.y) / 2)
        return Xf(s: s, o: o, lo: lo)
    }

    @ViewBuilder
    private func mapArea(_ size: CGSize) -> some View {
        if let X = xf(size), let g = m.shown {
            ZStack(alignment: .bottomTrailing) {
                Canvas { ctx, _ in draw(ctx, X, g) }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in dragChanged(v, X) }.onEnded { v in dragEnded(v, X) })
                    .simultaneousGesture(MagnifyGesture().onChanged { v in zoom = min(8, max(0.5, zoomBase * v.magnification)) }.onEnded { _ in zoomBase = zoom })
                // 산책·탐험 중: 나와 팸 자리 (0.5초마다)
                if m.world != nil {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        Canvas { ctx, _ in drawLive(ctx, X) }.allowsHitTesting(false)
                    }
                }
                HStack(spacing: 10) {
                    Button { setZoom(zoom / 1.4) } label: { Image(systemName: "minus.magnifyingglass") }
                    Button { setZoom(1); pan = .zero } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                    Button { setZoom(zoom * 1.4) } label: { Image(systemName: "plus.magnifyingglass") }
                }
                .buttonBorderShape(.circle)
                .padding(14)
            }
        } else {
            VStack(spacing: 12) {
                if m.note == "공간을 읽는 중…" { ProgressView() }
                Text(m.note ?? "").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func setZoom(_ z: CGFloat) { zoom = min(8, max(0.5, z)); zoomBase = zoom }

    private func draw(_ ctx: GraphicsContext, _ X: Xf, _ g: SpaceEdit.Grid) {
        // 칸 그림 (걸을 곳·스캔 가구)
        if let img = m.image {
            let a = X.screen(g.lo), b = X.screen(g.hi)
            ctx.draw(Image(decorative: img, scale: 1).interpolation(.none), in: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y))
        }
        // 벽·문
        var walls = Path()
        for w in g.walls { walls.move(to: X.screen(w.a)); walls.addLine(to: X.screen(w.b)) }
        ctx.stroke(walls, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        var doors = Path()
        for d in m.doors { doors.move(to: X.screen(d.a)); doors.addLine(to: X.screen(d.b)) }
        ctx.stroke(doors, with: .color(Color(red: 0.95, green: 0.78, blue: 0.4)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        // 손으로 놓은 가구 상자 (위에 올린 것은 나중에)
        let order = m.boxes.indices.sorted { m.boxes[$0].y < m.boxes[$1].y }
        for i in order {
            let b = m.boxes[i]
            let r = X.rect(b)
            let isSel = m.sel == i && m.mode == .furniture
            let col: Color = isSel ? (m.overlap ? Color(red: 1, green: 0.32, blue: 0.28) : Color(red: 1, green: 0.62, blue: 0.2)) : Color(red: 0.98, green: 0.84, blue: 0.36)
            let shape = Path(roundedRect: r, cornerRadius: 3)
            ctx.fill(shape, with: .color(col.opacity(isSel ? 0.62 : 0.45)))
            ctx.stroke(shape, with: .color(col), lineWidth: isSel ? 2.5 : 1.5)
            if r.width > 44 && r.height > 22 {
                let t = b.y > 0.02 ? "\(Int((b.top * 100).rounded()))cm ↑" : "\(Int((b.h * 100).rounded()))cm"
                ctx.draw(Text(t).font(.system(size: 13, weight: .semibold)).foregroundColor(.black.opacity(0.75)), at: CGPoint(x: r.midX, y: r.midY))
            }
        }
        // 고른 상자 모서리 (끌어 크기)
        if m.mode == .furniture, let i = m.sel, i < m.boxes.count {
            let r = X.rect(m.boxes[i])
            for c in [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)] {
                let dot = Path(ellipseIn: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))
                ctx.fill(dot, with: .color(.white))
                ctx.stroke(dot, with: .color(.orange), lineWidth: 2)
            }
        }
        // 그리는 중인 바닥 사각형
        if let a = floorA, let b = floorB {
            let p = X.screen(a), q = X.screen(b)
            let r = CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(q.x - p.x), height: abs(q.y - p.y))
            let col: Color = m.floorAdd ? Color(red: 0.4, green: 0.85, blue: 0.55) : Color(red: 1, green: 0.35, blue: 0.3)
            ctx.fill(Path(r), with: .color(col.opacity(0.3)))
            ctx.stroke(Path(r), with: .color(col), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            let mw = abs(b.x - a.x), md = abs(b.y - a.y)
            ctx.draw(Text(String(format: "%.1f × %.1fm", mw, md)).font(.system(size: 13, weight: .semibold)).foregroundColor(.white), at: CGPoint(x: r.midX, y: r.minY - 12))
        }
    }

    private func drawLive(_ ctx: GraphicsContext, _ X: Xf) {
        let mk = m.liveMarks()
        for p in mk.pets {
            let c = X.screen(p)
            let dot = Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14))
            ctx.fill(dot, with: .color(Color(red: 1, green: 0.55, blue: 0.75)))
            ctx.stroke(dot, with: .color(.white), lineWidth: 1.5)
        }
        if let me = mk.me {
            let c = X.screen(me.0), f = X.screen(me.0 + me.1 * 0.35)
            var a = Path(); a.move(to: c); a.addLine(to: f)
            ctx.stroke(a, with: .color(.cyan), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            let dot = Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16))
            ctx.fill(dot, with: .color(.cyan))
            ctx.stroke(dot, with: .color(.white), lineWidth: 2)
        }
    }

    // MARK: 끌기

    private func cornerHit(_ q: CGPoint, _ X: Xf) -> Int? {
        guard m.mode == .furniture, let i = m.sel, i < m.boxes.count else { return nil }
        let r = X.rect(m.boxes[i])
        let cs = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        var best: (Int, CGFloat)?
        for (k, c) in cs.enumerated() {
            let d = hypot(c.x - q.x, c.y - q.y)
            if d < 22 && (best == nil || d < best!.1) { best = (k, d) }
        }
        return best?.0
    }

    private func boxHit(_ p: V2) -> Int? {
        var bi: Int?
        for i in m.boxes.indices where m.boxes[i].contains(p) {
            if let b = bi, m.boxes[i].top < m.boxes[b].top { continue }
            bi = i
        }
        return bi
    }

    private func dragChanged(_ v: DragGesture.Value, _ X: Xf) {
        if drag == nil {
            let p0 = X.plane(v.startLocation)
            if m.mode == .floor {
                drag = .floor
                floorA = p0
            } else if let k = cornerHit(v.startLocation, X), let i = m.sel {
                drag = .corner(i, k, m.boxes[i])
                m.beginDrag()
            } else if let i = boxHit(p0) {
                m.sel = i
                drag = .move(i, m.boxes[i], p0)
                m.beginDrag()
            } else {
                drag = .pan(pan)
            }
        }
        let p = X.plane(v.location)
        switch drag {
        case .floor:
            floorB = p
        case .corner(let i, let k, let b0):
            // 마주 보는 모서리는 그대로, 끄는 모서리만 (5cm 단위, 10cm 보다 작아지지 않게)
            let xs = [b0.cx - b0.w / 2, b0.cx + b0.w / 2], zs = [b0.cz - b0.d / 2, b0.cz + b0.d / 2]
            let fx = (k == 1 || k == 2) ? xs[0] : xs[1], fz = (k >= 2) ? zs[0] : zs[1]
            var px = SpaceEditModel.snap(p.x), pz = SpaceEditModel.snap(p.y)
            if abs(px - fx) < 0.1 { px = fx + ((k == 1 || k == 2) ? 0.1 : -0.1) }
            if abs(pz - fz) < 0.1 { pz = fz + (k >= 2 ? 0.1 : -0.1) }
            var b = b0
            b.cx = (px + fx) / 2; b.cz = (pz + fz) / 2
            b.w = min(6, abs(px - fx)); b.d = min(6, abs(pz - fz))
            m.setBox(i, b)
        case .move(let i, let b0, let p0):
            var b = b0
            // 상자 가장자리가 5cm 줄에 맞게
            b.cx = SpaceEditModel.snap(b0.cx - b0.w / 2 + (p.x - p0.x)) + b0.w / 2
            b.cz = SpaceEditModel.snap(b0.cz - b0.d / 2 + (p.y - p0.y)) + b0.d / 2
            m.setBox(i, b)
        case .pan(let p0):
            pan = CGSize(width: p0.width + v.translation.width, height: p0.height + v.translation.height)
        case nil:
            break
        }
    }

    private func dragEnded(_ v: DragGesture.Value, _ X: Xf) {
        let moved = hypot(v.translation.width, v.translation.height) > 6
        switch drag {
        case .floor:
            if let a = floorA, moved { m.addFloor(a, X.plane(v.location)) }
            floorA = nil; floorB = nil
        case .corner:
            m.endDrag(moved: moved)
        case .move:
            m.endDrag(moved: moved)
        case .pan:
            if !moved { m.tap(at: X.plane(v.location)) }
        case nil:
            break
        }
        drag = nil
    }

    // MARK: 오른쪽 판

    private var panel: some View {
        VStack(alignment: .leading, spacing: 16) {
            if m.world != nil {
                Label("산책·탐험 중인 공간이에요. 가상 세계를 잠시 걷고 현실 위에 가구 상자를 보여 줘요. 상자를 손으로 집어 끌어도 옮겨져요.", systemImage: "sparkles")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    .padding(12).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            }
            if m.mode == .furniture { furniturePanel } else { floorPanel }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button { m.undo() } label: { Label("되돌리기", systemImage: "arrow.uturn.backward") }
                    .disabled(m.undoStack.isEmpty)
                Spacer(minLength: 0)
                Button(role: .destructive) { askReset = true } label: { Label("처음 상태로", systemImage: "arrow.counterclockwise") }
                    .disabled(m.edits.isEmpty)
            }
            Text(m.world != nil ? "바꾸면 바로 저장돼요. '완료'를 누르면 고친 가구로 세계가 다시 나타나요." : "바꾸면 바로 저장돼요. 다음 산책·탐험부터 팸이 고친 대로 다니고 올라요.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button { dismissWindow() } label: { Text("완료").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
        }
        .padding(22)
    }

    @ViewBuilder
    private var furniturePanel: some View {
        if let i = m.sel, let b = m.box {
            HStack {
                Label(b.y > 0.02 ? "올려 둔 가구" : "가구", systemImage: "cube.transparent").font(.title3.weight(.semibold))
                Spacer()
                if askDelete {
                    Button("지우기", role: .destructive) { askDelete = false; m.deleteSel() }
                    Button("아니요") { askDelete = false }
                } else {
                    Button(role: .destructive) { askDelete = true } label: { Image(systemName: "trash") }.buttonBorderShape(.circle)
                }
            }
            if m.overlap {
                Label("벽이나 다른 가구와 겹쳐요", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.medium)).foregroundStyle(Color(red: 1, green: 0.45, blue: 0.4))
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                sizeRow("폭", b.w) { m.resize(dw: $0 * 0.05) }
                sizeRow("깊이", b.d) { m.resize(dd: $0 * 0.05) }
                sizeRow("높이", b.h) { m.resize(dh: $0 * 0.1) }
                sizeRow("밑면", b.y, zero: "바닥") { m.resize(dy: $0 * 0.1) }
            }
            .id(i)
            HStack {
                Button { m.rotateSel() } label: { Label("90° 돌리기", systemImage: "rotate.right") }
                Spacer()
                Button { m.sel = nil } label: { Label("다 됐어요", systemImage: "checkmark") }
            }
            Text("지도에서 상자를 끌면 옮겨지고, 모서리 점을 끌면 크기가 바뀌어요. 다른 가구 위로 옮기면 그 위에 얹혀요.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            Label("가구", systemImage: "cube.transparent").font(.title3.weight(.semibold))
            Text("지도에서 가구를 누르면 상자가 되어 옮기고 크기를 바꿀 수 있어요. 누른 곳과 같은 높이로 이어진 면이 한 상자가 돼요.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button { m.addBox(near: centerPlane()) } label: { Label("새 가구 놓기", systemImage: "plus.square") }
            VStack(alignment: .leading, spacing: 6) {
                legend(Color(red: 0.26, green: 0.34, blue: 0.38), "팸이 다닐 수 있는 바닥")
                legend(Color(red: 0.8, green: 0.74, blue: 0.64), "스캔한 가구 (짙을수록 높아요)")
                legend(Color(red: 0.98, green: 0.84, blue: 0.36), "손으로 놓은 가구")
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var floorPanel: some View {
        Label("바닥", systemImage: "square.dashed").font(.title3.weight(.semibold))
        Picker("바닥", selection: $m.floorAdd) {
            Text("넓히기").tag(true)
            Text("막기").tag(false)
        }
        .pickerStyle(.segmented)
        Text(m.floorAdd ? "지도에서 끌어 사각형을 그리면 그 안이 팸이 다닐 수 있는 바닥이 돼요. 스캔이 놓친 곳을 채울 때 써요."
                        : "지도에서 끌어 사각형을 그리면 그 안은 팸이 가지 않아요. 베란다처럼 스캔에 잘못 들어온 곳을 막을 때 써요.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("가장자리에는 벽이 새로 서요.").font(.footnote).foregroundStyle(.secondary)
        if !m.edits.floor.isEmpty {
            LabeledContent("고친 바닥", value: "\(m.edits.floor.count)곳")
        }
    }

    private func sizeRow(_ name: String, _ v: Float, zero: String? = nil, _ change: @escaping (Float) -> Void) -> some View {
        GridRow {
            Text(name).frame(width: 44, alignment: .leading)
            Button { change(-1) } label: { Image(systemName: "minus") }.buttonBorderShape(.circle)
            Text(v < 0.005 && zero != nil ? zero! : "\(Int((v * 100).rounded()))cm").monospacedDigit().frame(width: 74)
            Button { change(1) } label: { Image(systemName: "plus") }.buttonBorderShape(.circle)
        }
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 16, height: 12)
            Text(t).font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// 지도 가운데 (평면) — 새 가구 자리
    private func centerPlane() -> V2 { (m.lo + m.hi) / 2 }
}
