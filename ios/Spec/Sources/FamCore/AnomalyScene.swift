import Foundation
import simd

/// 0.14.25 이상 장면 기록 — 이상 동작(AnomalyWatch)이 생긴 순간의 앞 4초·뒤 3초를 팸마다 0.25초 간격으로 남김.
///
/// 까닭: 0.14.11~0.14.24 기록은 '무슨 일이 몇 초' 한 줄이라, 좁은 데서 걷다 서다 되풀이·누울 때 묻힘·어울릴 때 미끄러짐·잠깐 겹침은
/// 왜 그랬는지(곁에 무엇이 있었고, 어디로 가려 했고, 발은 어디 디뎠는지) 알 수 없어 고치지 못했음 (형선님 12월 18일 '그렇게 진행해').
/// 이제 그 순간의 둘레(물건 이름·거리·묻힌 깊이, 벽까지 거리, 디딘 발 자리와 바닥 높이, 하던 일·목표·막힌 까닭, 곁의 팸)를 글로 남기고,
/// 같은 방·배치를 시뮬레이션에서 다시 돌릴 수 있게 '@replay' 한 줄(ReplayCase, JSON)을 함께 씀 — ios/SimTests/replays 에 넣으면
/// 시험(testReplays)이 그 자리에서 몇 번 다시 돌려 같은 일이 생기는지 셈.
///
/// 크기: 한 번 함께하는 동안 장면은 12개까지, 같은 종류·같은 팸은 90초에 한 번, 장면 하나는 160줄까지 (기록 파일은 AnomalyLog 가 자름)
final class SceneRecorder {
    static let pre = 4.0, post = 3.0, step = 0.25
    static let maxScenes = 12, sameGap = 90.0, maxLines = 160
    static let nearPet: Float = 1.0              // 이 거리 안의 팸은 장면에 함께 넣음

    /// 곁의 물건·벽 하나
    struct Near: Sendable, Equatable {
        var what: String                // 물건 이름 (벽은 "벽")
        var d: Float                    // 몸 가운데에서 거리 (m)
        var pen: Float? = nil           // 몸이 들어간 깊이 (뒤 3초 동안만 잼, 안 쟀으면 nil)
        var ok = false                  // 지금 닿아도 되는 물건 (쓰는 중)
        init(what: String, d: Float, pen: Float? = nil, ok: Bool = false) { self.what = what; self.d = d; self.pen = pen; self.ok = ok }
    }

    /// 팸 하나의 한 순간
    struct Frame: Sendable {
        var t: Double
        var id: String
        var name: String
        var act: String
        var phase: Int
        var clip: String
        var posture: String
        var gait: String?
        var pos: SIMD3<Float>
        var yaw: Float
        var floor: Float?               // 몸 아래 바닥 높이
        var support: Float?             // 디딘 면 (감시와 같은 값)
        var footY: SIMD2<Float>? = nil  // 앞·뒷발 자리의 디딜 면 높이
        var planted: [SIMD3<Float>?] = []   // 디딘 발 세계 자리 (앞왼 앞오 뒤왼 뒤오, 안 디뎠으면 nil)
        var goal: SIMD2<Float>? = nil   // 가려는 곳
        var goalWhat = ""               // 목표 (물건·팸·자리)
        var why = ""                    // 막힌 까닭·최근 까닭 글
        var near: [Near] = []
        var lying = false
        init(t: Double, id: String, name: String, act: String, phase: Int, clip: String, posture: String, gait: String?,
             pos: SIMD3<Float>, yaw: Float, floor: Float?, support: Float?) {
            self.t = t; self.id = id; self.name = name; self.act = act; self.phase = phase; self.clip = clip; self.posture = posture
            self.gait = gait; self.pos = pos; self.yaw = yaw; self.floor = floor; self.support = support
        }
    }

    private struct Pending {
        var n: Int
        var title: String
        var ids: [String]               // 장면에 넣은 팸 (이상에 든 팸 먼저)
        var focus: Set<String>          // 이상에 든 팸
        var t0: Double                  // 이상이 잡힌 때
        var tEnd: Double
        var events: [String]
        var frames: [String: [Frame]]
        var replay: String?
    }

    private var ring: [String: [Frame]] = [:]
    private var pending: [Pending] = []
    private var lastBy: [String: Double] = [:]
    private(set) var made = 0
    private var lastPush: Double = -9

    init() {}

    /// 다음 표본을 받을 때인지 (0.25초마다)
    func due(_ t: Double) -> Bool { t - lastPush >= SceneRecorder.step - 1e-6 }

    /// 지금 장면을 만드는 중인 팸 (뒤 3초 동안 물건 묻힘 깊이를 하나하나 잼)
    var watching: Set<String> { Set(pending.flatMap { $0.ids }) }

    /// 그 팸의 가장 오래된 표본 (지금부터 4초 앞 — 다시 돌릴 자리에 씀)
    func oldest(_ id: String) -> Frame? { ring[id]?.first }

    /// 표본 한 묶음 (모든 팸). 반환: 이번에 끝난 장면들 (줄 묶음)
    func push(_ fs: [Frame], t: Double) -> [[String]] {
        lastPush = t
        for f in fs {
            var r = ring[f.id] ?? []
            r.append(f)
            r.removeAll { t - $0.t > SceneRecorder.pre + 1e-6 }
            ring[f.id] = r
        }
        for k in pending.indices {
            for f in fs where pending[k].ids.contains(f.id) { pending[k].frames[f.id, default: []].append(f) }
        }
        var out: [[String]] = []
        while let k = pending.firstIndex(where: { t >= $0.tEnd }) {
            out.append(render(pending[k]))
            pending.remove(at: k)
        }
        return out
    }

    /// 이상이 잡힘: 장면을 열면 true (열린 장면에 같은 팸이 있으면 그 장면에 일만 더함)
    /// - ids: 이상에 든 팸, kind: 종류 열쇠, line: 기록 한 줄, replay: 다시 돌릴 자리 (JSON 한 줄, 장면을 열 때만 부름)
    /// - canOpen: false 면 열린 장면에 일만 더하고 새 장면은 열지 않음 (겹침이 끝났다는 줄 등)
    @discardableResult
    func trigger(kind: String, title: String, ids: [String], line: String, t: Double, canOpen: Bool = true, replay: () -> String?) -> Bool {
        if let k = pending.firstIndex(where: { !$0.focus.isDisjoint(with: ids) }) {
            if pending[k].events.count < 8 { pending[k].events.append(String(format: "%+.1f초 ", t - pending[k].t0) + line) }
            return false
        }
        guard canOpen else { return false }
        let key = kind + "|" + ids.sorted().joined(separator: "·")
        if let last = lastBy[key], t - last < SceneRecorder.sameGap { return false }
        guard made < SceneRecorder.maxScenes else { return false }
        lastBy[key] = t
        made += 1
        // 곁의 팸: 이상에 든 팸에서 1m 안 (가까운 차례로 셋까지)
        let lastOf = { (id: String) -> Frame? in self.ring[id]?.last }
        var others: [(String, Float)] = []
        for (id, r) in ring where !ids.contains(id) {
            guard let f = r.last, t - f.t < 1 else { continue }
            let d = ids.compactMap { lastOf($0) }.map { simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), SIMD2<Float>(f.pos.x, f.pos.z)) }.min() ?? 9
            if d < SceneRecorder.nearPet { others.append((id, d)) }
        }
        others.sort { $0.1 < $1.1 }
        let all = ids + others.prefix(3).map { $0.0 }
        var fr: [String: [Frame]] = [:]
        for id in all { fr[id] = ring[id] ?? [] }
        pending.append(Pending(n: made, title: title, ids: all, focus: Set(ids), t0: t, tEnd: t + SceneRecorder.post,
                               events: [line], frames: fr, replay: replay()))
        return true
    }

    // MARK: 글

    private func render(_ p: Pending) -> [String] {
        var l: [String] = []
        let names = p.ids.compactMap { p.frames[$0]?.last?.name }
        l.append("### 장면 \(p.n) · \(p.title) · \(names.joined(separator: ", ")) · 앞 \(Int(SceneRecorder.pre))초 ~ 뒤 \(Int(SceneRecorder.post))초 (0초 = 이상이 잡힌 때)")
        for e in p.events { l.append("일: " + e) }
        for id in p.ids {
            guard let fs = p.frames[id], let last = fs.last else { continue }
            l.append("\(last.name)\(p.focus.contains(id) ? "" : " (곁)"):")
            var prev: Frame?
            var same = 0
            for f in fs {
                if let q = prev, SceneRecorder.similar(q, f) { same += 1; continue }
                if same > 0 { l.append("   … \(same)번 같음 (\(String(format: "%.2f", SceneRecorder.step * Double(same)))초)"); same = 0 }
                l.append(" " + SceneRecorder.line(f, t0: p.t0))
                prev = f
            }
            if same > 0 { l.append("   … \(same)번 같음 (\(String(format: "%.2f", SceneRecorder.step * Double(same)))초)") }
        }
        if let r = p.replay { l.append(ReplayCase.mark + r) }
        if l.count > SceneRecorder.maxLines {
            let tail = l.last ?? ""
            l = Array(l.prefix(SceneRecorder.maxLines - 2)) + ["   … (줄이 많아 자름)", tail]
        }
        return l
    }

    /// 앞 표본과 거의 같아 줄을 아낄 만한지 (자리 1cm·방향 3° 안, 하는 일·동작·까닭 같음)
    static func similar(_ a: Frame, _ b: Frame) -> Bool {
        a.act == b.act && a.phase == b.phase && a.clip == b.clip && a.gait == b.gait && a.why == b.why && a.goalWhat == b.goalWhat
            && simd_distance(a.pos, b.pos) < 0.01 && abs(angle(a.yaw - b.yaw)) < 0.05
            && maxPen(a) < 0.02 && maxPen(b) < 0.02
    }

    static func maxPen(_ f: Frame) -> Float {
        var m: Float = 0
        for n in f.near { if let p = n.pen { m = max(m, p) } }
        return m
    }

    static func angle(_ a: Float) -> Float {
        var d = a
        while d > .pi { d -= 2 * .pi }
        while d < -.pi { d += 2 * .pi }
        return d
    }

    /// 표본 한 줄: 시각 · 자리·방향 · 일 단계 · 동작 · 자세 · 디딘 면·바닥·앞뒤 발 높이 · 디딘 발 · 목표 · 까닭 · 곁
    static func line(_ f: Frame, t0: Double) -> String {
        func c(_ v: Float) -> String { "\(Int((v * 100).rounded()))" }
        var s = String(format: "%+.2f ", f.t - t0)
        s += "(\(c(f.pos.x)),\(c(f.pos.y)),\(c(f.pos.z)))cm \(Int((angle(f.yaw) * 57.2958).rounded()))° "
        s += "\(f.act) \(f.phase) · \(f.gait ?? f.clip)\(f.gait == nil ? "" : "(\(f.clip))") · 자세 \(f.posture)"
        if let su = f.support { s += " · 면 \(c(su - f.pos.y))" }
        if let fl = f.floor, abs(fl - (f.support ?? fl)) > 0.005 { s += " 바닥 \(c(fl - f.pos.y))" }
        if let fy = f.footY { s += " 앞발 \(c(fy.x - f.pos.y)) 뒷발 \(c(fy.y - f.pos.y))" }
        if !f.planted.isEmpty {
            let pl = f.planted.map { p -> String in
                guard let p = p else { return "-" }
                // 몸 기준 (앞+ 왼+) cm
                let fw = SIMD2<Float>(sin(f.yaw), cos(f.yaw)), sd = SIMD2<Float>(fw.y, -fw.x)
                let d = SIMD2<Float>(p.x - f.pos.x, p.z - f.pos.z)
                return "\(c(simd_dot(d, fw)))/\(c(-simd_dot(d, sd)))/\(c(p.y - f.pos.y))"
            }
            s += " · 발[\(pl.joined(separator: " "))]"
        }
        if let g = f.goal {
            let d = simd_distance(g, SIMD2<Float>(f.pos.x, f.pos.z))
            s += " · 목표 \(f.goalWhat.isEmpty ? "자리" : f.goalWhat) \(c(d))cm"
        } else if !f.goalWhat.isEmpty { s += " · 목표 \(f.goalWhat)" }
        if !f.why.isEmpty { s += " · 까닭 \(f.why)" }
        if !f.near.isEmpty {
            var parts: [String] = []
            for n in f.near.prefix(5) {
                var one = n.what + " " + c(n.d)
                if let pn = n.pen, pn > 0.005 { one += " 묻힘" + c(pn) }
                if n.ok { one += "(씀)" }
                parts.append(one)
            }
            s += " · 곁 " + parts.joined(separator: ", ")
        }
        return s
    }
}

/// 이상 장면을 시뮬레이션에서 다시 돌릴 자리 (장면 기록 끝의 '@replay {JSON}' 한 줄).
/// 좌표는 기기 세계 좌표 그대로, 바닥 높이 floorY 를 함께 둠 — 시험이 바닥을 0 으로 옮겨 씀
struct ReplayCase: Codable, Sendable, Equatable {
    static let mark = "@replay "
    var v = 1
    var kind: String                    // 이상 종류 열쇠 (overlap, object, float, slide, loop, stuck)
    var floorY: Float
    var pets: [Pet]
    var props: [Item]
    var nav: Nav?                       // 둘레 길찾기 칸 (공간 인식이 없으면 nil — 열린 바닥)
    var user: [Float]?                  // 사람 자리 x, y, z

    struct Pet: Codable, Sendable, Equatable {
        var species: String
        var name: String
        var male: Bool
        var age: Double                 // 그 종의 나이 (날)
        var p: [Float]                  // 4초 앞 자리 x, y, z
        var yaw: Float
        var act: String
        var phase: Int
        var goal: [Float]?              // 4초 앞 목표 x, z
        var focus: Bool                 // 이상에 든 팸
    }
    struct Item: Codable, Sendable, Equatable {
        var id: String                  // 물건 종류 (Catalog id)
        var p: [Float]
        var yaw: Float
    }
    /// 길찾기 칸 조각: rows[j] 의 i 번째 글자 = 칸 (i0+i, j0+j). '.' 다닐 수 있는 바닥 · '#' 막힘(가구·벽) · '_' 아직 안 본 곳
    struct Nav: Codable, Sendable, Equatable {
        var ox: Float
        var oz: Float
        var cell: Float
        var n: Int
        var i0: Int
        var j0: Int
        var rows: [String]
    }

    func json() -> String? {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        guard let d = try? e.encode(self) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// 글 안의 '@replay ' 줄을 모두 읽음 (앞에 시각·다른 글이 붙어 있어도 됨)
    static func parse(_ text: String) -> [ReplayCase] {
        var out: [ReplayCase] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let r = raw.range(of: mark) else { continue }
            let js = raw[r.upperBound...].trimmingCharacters(in: .whitespaces)
            if let d = js.data(using: .utf8), let c = try? JSONDecoder().decode(ReplayCase.self, from: d) { out.append(c) }
        }
        return out
    }

    /// 칸 문자열 만들기 (cellAt(i, j) → '.', '#', '_')
    static func navRows(i0: Int, j0: Int, w: Int, h: Int, _ cellAt: (Int, Int) -> Character) -> [String] {
        (0..<h).map { j in String((0..<w).map { i in cellAt(i0 + i, j0 + j) }) }
    }
}
