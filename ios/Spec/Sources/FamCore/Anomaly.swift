import Foundation
import simd

/// 0.14.11 이상 동작 감시 (비전 앱 PlaySession 이 화면마다 팸마다 한 줄씩 넣음 — 계산만 여기 두어 자동 검사가 같은 함수를 검사함).
///
/// 까닭: 문제를 영상·말로만 전하면 무엇이 언제 왜 그랬는지 찾기 어렵고 비쌈. 앱이 스스로 재어 짧은 글로 남기면
/// 그 글만 보내 주면 됨 (설정 › 시험 › 이상 동작 기록 보내기).
///
/// 재는 것 (모두 '그런 상태가 이어진 한 번'을 1로 셈 — 같은 일이 계속되면 한 번):
/// · 팸끼리 겹침: 두 몸(바닥 위 캡슐 + 높이 띠)이 3cm 넘게 0.4초 넘게 겹침. 안긴 팸·높이가 다른 팸도 봄 (서로 놀이·젖 먹이기는 뺌)
/// · 물건에 묻힘: 정의서 물건 조각에 몸이 3cm 넘게 0.6초 넘게 들어감 (앱이 1초에 5번 잼)
/// · 뜸·가라앉음: 디딘 면(바닥·방석·가구 면)보다 3cm 넘게 뜨거나 묻힌 채 0.6초 넘게 (뛰는 중·안김·캣휠·해먹은 뺌).
/// · 발·몸통이 디딘 면 속 (0.14.36): 바닥보다 솟은 면(방석·잠자리 둘레·스크래처·화장실·계단 칸·오르는 면) 속으로 발바닥·몸통 밑이 2.5cm 넘게 0.2초 넘게
///   (뛰는 중·높은 곳 포함, 안김·실려 감만 뺌) — 몸 자리 높이만 보는 '뜸·가라앉음'이 못 보는 '몸은 맞는데 뒷다리만 방석 속'
/// · 발 없이 미끄러짐: 걸음 동작 없이 몸이 바닥을 따라 12cm 넘게 나감 (뛰기·안김·실려 감은 뺌) — 끝날 때 모두 간 거리로 남김
/// · 문 물건 (0.14.51): 문 물건이 입에서 1.5cm 넘게 떨어진 채 0.5초 넘게, 또는 48초 넘게 물고 있음 (Hold.maxSec 에 내려놓아야 함)
/// · 장난감 저절로 움직임 (0.14.88): 손·팸이 건드리지 않았는데 3cm 넘게 옮겨짐 (ToyRest.swift 의 ToyWatch)
/// · 짧은 동작 되풀이: 같은 동작(자세가 아닌 것)을 30초에 10번 넘게 새로 시작, 또는 같은 일·단계 바뀜을 60초에 8번 넘게
/// · 멈춤: 걸음 동작인데 6초 넘게 10cm 도 못 감(제자리 걸음), 제자리 돌기가 5초 넘게 30° 도 못 돎 또는 8초 넘게 돎,
///   쉬는 일이 아닌데 같은 일·단계로 45초 넘게 5cm 도 안 움직임
final class AnomalyWatch {
    enum Kind: Int, CaseIterable, Sendable {
        case overlap, object, float, slide, loop, stuck, sink, hold, toy
        var title: String { ["팸끼리 겹침", "물건에 묻힘", "뜸·가라앉음", "발 없이 미끄러짐", "짧은 동작 되풀이", "멈춤·제자리 걸음", "발·몸통이 디딘 면 속", "문 물건", "장난감 저절로 움직임"][rawValue] }
        var key: String { ["overlap", "object", "float", "slide", "loop", "stuck", "sink", "hold", "toy"][rawValue] }
    }

    /// 팸 하나의 이 화면 상태
    struct Sample: Sendable {
        var id: String
        var name: String
        var act: String                 // 하는 일 (예: "scratch(snuffle)")
        var phase: Int
        var clip: String                // 지금 동작 이름
        var posture: String             // 자세 (자세로 돌아가는 것은 '되풀이'로 세지 않음)
        var gait: String?               // 걸음 동작 (없으면 nil)
        var pos: SIMD3<Float>
        var yaw: Float
        var g: Float                    // 몸 크기 (성견 = 1)
        var lying = false
        /// 몸 캡슐을 넓게 잡는 자세 (앱이 몸 막기에 쓰는 것과 같게 — Dog.capsule: 옆으로·배 보이고·웅크려 누움). nil 이면 lying
        var wide: Bool? = nil
        var held = false                // 사람이 안고 있음
        var touchOK = false             // 다른 팸과 몸을 맞대는 일 (맞붙어 놀기·젖 먹이기)
        var airborne = false            // 뛰는 중·떨어지는 중 (발 없이 움직이고 면에서 떠도 됨)
        var carried = false             // 다른 것이 옮김 (캣휠 바닥·해먹·사람 손)
        var support: Float? = nil       // 디딘 면 높이 (모르면 nil — 뜸은 안 봄)
        var objPen: Float? = nil        // 이번에 잰 물건 묻힘 깊이 (안 쟀으면 nil)
        var objPart = ""                // 0.14.34 가장 깊이 든 곳: "" 몸 · "앞발" · "뒷발" (형선님 12/21 3번: 장난감 상자에 앞발)
        /// 0.14.36 발바닥·몸통 밑이 그 바로 밑 면(바닥·방석·잠자리 둘레·계단 칸·오르는 면) 속으로 든 가장 깊은 깊이 (안 쟀으면 nil).
        /// 뛰는 중·높은 곳에서도 잼 — 몸 자리 높이(support)만 보던 '뜸·가라앉음'은 몸 높이를 얹는 셈과 같은 셈이라, 몸은 맞는데 뒷다리만
        /// 방석에 묻힌 것(형선님 12/21 4번)을 못 봤음
        var sink: Float? = nil
        var sinkPart = ""               // "앞발" · "뒷발" · "몸통"
        var restful = false             // 쉬거나 기다리는 일 (오래 그대로여도 멈춤이 아님)
        var treadmill = false           // 발은 걷는데 몸은 제자리인 게 맞음 (캣휠 달리기)
        /// 사람이 이끄는 일 (쓰다듬기·당기기·내민 손·간식 재주·안기·깃털 사냥) — 사람 손짓마다 동작이 바뀌는 게 맞아 '되풀이'로 세지 않음 (0.14.12)
        var userLed = false

        /// 0.14.51 입에 문 물건 (이름, 문 시간, 입에서 떨어진 거리) — 모든 줄에 함께 적음
        var item = "", itemSec: Double = 0, itemGap: Float = 0
        var itemText: String { item.isEmpty ? "" : "문 것 \(item) \(Int(itemSec))초 입에서 \(Int(itemGap * 100 + 0.5))cm" }

        init(id: String, name: String, act: String, phase: Int, clip: String, posture: String, gait: String?,
             pos: SIMD3<Float>, yaw: Float, g: Float) {
            self.id = id; self.name = name; self.act = act; self.phase = phase; self.clip = clip; self.posture = posture
            self.gait = gait; self.pos = pos; self.yaw = yaw; self.g = g
        }
        var ctx: String { "\(act) \(phase) · \(gait ?? clip)" + (item.isEmpty ? "" : " · " + itemText) }
        /// 몸 캡슐 (Dog.capsule 과 같은 값): 엉덩이 끝 · 머리 앞 · 반폭
        var capsule: (SIMD2<Float>, SIMD2<Float>, Float) {
            let c = SIMD2<Float>(pos.x, pos.z), f = SIMD2<Float>(sin(yaw), cos(yaw))
            return (c - f * (0.15 * g), c + f * (0.19 * g), ((wide ?? lying) ? 0.09 : 0.06) * g)
        }
        var top: Float { pos.y + (lying ? 0.17 : 0.28) * g }
    }

    struct Event: Sendable {
        var kind: Kind
        var pet: String
        var line: String
    }

    // 기준값 (자동 검사와 앱이 함께 씀)
    static let overlapDepth: Float = 0.03, overlapHold = 0.4
    static let objDepth: Float = 0.03, objHold = 0.6
    static let floatGap: Float = 0.03, floatHold = 0.6
    static let sinkDepth: Float = 0.025, sinkHold = 0.2
    static let slideMin: Float = 0.12
    static let holdGapMax: Float = 0.015, holdGapSec = 0.5, holdLong = Hold.maxSec + 3
    static let loopClipN = 10, loopClipWin = 30.0, loopKeyN = 8, loopKeyWin = 60.0
    static let walkStuck = 6.0, pivotStuck = 5.0, pivotLong = 8.0, actStuck = 45.0

    private struct Ep {
        var kind: Kind
        var who: String                 // 남길 이름 (겹침은 "깨몽·도카")
        var start: Double
        var lastTrue: Double
        var maxV: Float = 0
        var ctx: String
        var note = ""
    }
    private struct Track {
        var lastPos: SIMD3<Float>
        var lastYaw: Float
        var lastT: Double
        var key = ""                    // 일:단계
        var keySince: Double
        var keyPos: SIMD3<Float>
        var clip = ""
        var trans: [(t: Double, k: String)] = []
        var clipStarts: [(t: Double, c: String)] = []
        var slideDist: Float = 0, slideAt: Double = 0, slideOffAt: Double = 0, slideCtx = ""
        var floatSince: Double?, holdSince: Double?, sinkSince: Double?, objSince: Double?, objOn = false, objV: Float = 0, objPart = ""
        var walkSince: Double?, walkFrom = SIMD3<Float>(0, 0, 0)
        var pivotSince: Double?, pivotTurn: Float = 0
        var ledUntil: Double = -1       // 사람이 이끄는 일이 끝나고 3초까지는 되풀이를 세지 않음
    }

    private var tracks: [String: Track] = [:]
    private var pairSince: [String: Double] = [:]
    private var open: [String: Ep] = [:]        // 진행 중인 일 (열쇠: 종류|이름)
    private(set) var counts: [Kind: Int] = [:]
    private(set) var byPet: [String: [Kind: Int]] = [:]
    private(set) var worst: [Kind: Float] = [:]
    private(set) var seconds: Double = 0
    private var closedDur: [Kind: Double] = [:]
    private var firstT: Double?
    /// 0.14.25 이번 화면에 새로 시작된 일 (기록 줄과 따로 — 장면 기록 SceneRecorder 가 이 순간의 앞뒤를 남기려고 씀).
    /// 겹침·묻힘·뜸은 기록 줄이 끝날 때만 나와, 끝난 순간만으론 시작 앞을 볼 수 없었음
    private(set) var begun: [Event] = []

    init() {}

    var total: Int { counts.values.reduce(0, +) }

    /// 한 화면 (t = 앱 시각 초). 반환: 새로 생긴·끝난 일의 글
    func feed(_ ss: [Sample], t: Double) -> [Event] {
        var out: [Event] = []
        begun = []
        if firstT == nil { firstT = t }
        seconds = t - (firstT ?? t)
        for s in ss { pet(s, t, &out) }
        pairs(ss, t, &out)
        // 끝난 일 닫기 (조건이 한동안 안 보이면)
        for (k, e) in open where t - e.lastTrue > (e.kind == .loop ? 20 : 0.6) {
            open[k] = nil
            closedDur[e.kind, default: 0] += e.lastTrue - e.start
            if e.kind == .overlap || e.kind == .object || e.kind == .float || e.kind == .sink {
                out.append(Event(kind: e.kind, pet: e.who, line: endLine(e)))
            } else if e.kind == .stuck || e.kind == .loop || e.kind == .hold {
                if e.lastTrue - e.start > (e.kind == .hold ? 1 : 5) { out.append(Event(kind: e.kind, pet: e.who, line: "\(e.who) · \(e.kind.title) 끝 (\(Int(e.lastTrue - e.start + 0.5))초 이어짐)")) }
            }
        }
        return out
    }

    /// 그 종류의 일이 이어진 시간 합 (초, 지금 진행 중인 것 포함) — 화면 없는 시뮬레이션이 '한 번이지만 오래 이어짐'을 잡으려고 씀
    func duration(_ k: Kind) -> Double {
        (closedDur[k] ?? 0) + open.values.filter { $0.kind == k }.reduce(0) { $0 + ($1.lastTrue - $1.start) }
    }

    /// 지금 진행 중인 일 (요약에 씀)
    var openLines: [String] { open.values.sorted { $0.start < $1.start }.map { "\($0.who) · \($0.kind.title) · \($0.ctx)\($0.note.isEmpty ? "" : " · " + $0.note)" } }

    /// 요약 몇 줄
    func summary() -> [String] {
        var l: [String] = []
        let m = Int(seconds / 60), s = Int(seconds) % 60
        l.append("잰 시간 \(m)분 \(s)초 · 이상 \(total)번")
        for k in Kind.allCases {
            let n = counts[k] ?? 0
            guard n > 0 else { continue }
            let who = byPet.compactMap { e -> String? in
                let c = e.value[k] ?? 0
                return c > 0 ? "\(e.key) \(c)" : nil
            }.sorted().joined(separator: ", ")
            var w = ""
            if let v = worst[k] {
                w = k == .slide || k == .overlap || k == .object || k == .float || k == .sink || k == .hold || k == .toy ? " · 가장 큰 것 \(Int(v * 100 + 0.5))cm" : " · 가장 긴 것 \(Int(v + 0.5))초"
            }
            l.append("- \(k.title) \(n)번 (\(who))\(w)")
        }
        for o in openLines { l.append("- 지금도: \(o)") }
        return l
    }

    // MARK: 팸 하나

    private func pet(_ s: Sample, _ t: Double, _ out: inout [Event]) {
        let key = "\(s.act):\(s.phase)"
        var tr = tracks[s.id] ?? Track(lastPos: s.pos, lastYaw: s.yaw, lastT: t, key: key, keySince: t, keyPos: s.pos, clip: s.clip)
        let dt = max(0, min(0.25, t - tr.lastT))
        let d2 = simd_distance(SIMD2<Float>(s.pos.x, s.pos.z), SIMD2<Float>(tr.lastPos.x, tr.lastPos.z))
        let dy = abs(s.pos.y - tr.lastPos.y)
        let free = !s.held && !s.airborne && !s.carried

        // 발 없이 미끄러짐: 걸음 없이 바닥을 따라 (위아래로 거의 안 움직이며) 나감 — 끝날 때 모두 간 거리로
        if dt > 1e-4 {
            let v = d2 / Float(dt), vy = dy / Float(dt)
            if free && s.gait == nil && v > 0.08 && v < 2.5 && vy < 0.25 {
                if tr.slideDist == 0 { tr.slideAt = t; tr.slideCtx = s.ctx }
                tr.slideDist += d2
                tr.slideOffAt = t
            } else if tr.slideDist > 0 && t - tr.slideOffAt > 0.3 {
                if tr.slideDist > AnomalyWatch.slideMin {
                    count(.slide, s.name, v: tr.slideDist, len: nil)
                    out.append(Event(kind: .slide, pet: s.name, line: "\(s.name) · 발 없이 미끄러짐 \(cm(tr.slideDist)) (\(sec(tr.slideOffAt - tr.slideAt))) · \(tr.slideCtx)"))
                }
                tr.slideDist = 0
            }
        }

        // 뜸·가라앉음
        if free, let sy = s.support, abs(s.pos.y - sy) > AnomalyWatch.floatGap {
            if tr.floatSince == nil { tr.floatSince = t }
            if t - tr.floatSince! >= AnomalyWatch.floatHold {
                let off = s.pos.y - sy
                mark(.float, s.name, t: t, v: abs(off), ctx: s.ctx, note: off > 0 ? "뜸" : "가라앉음", &out)
            }
        } else { tr.floatSince = nil }
        // 0.14.36 발·몸통이 디딘 면 속으로 (뛰는 중 포함 — 짧게 지나가도 보이므로 0.2초)
        if !s.held && !s.carried, let d = s.sink, d > AnomalyWatch.sinkDepth {
            if tr.sinkSince == nil { tr.sinkSince = t }
            if t - tr.sinkSince! >= AnomalyWatch.sinkHold { mark(.sink, s.name, t: t, v: d, ctx: s.ctx, note: s.sinkPart, &out) }
        } else { tr.sinkSince = nil }

        // 물건에 묻힘 (앱이 띄엄띄엄 잼 — 안 잰 화면은 지난 값 그대로)
        if let p = s.objPen { tr.objOn = free && p > AnomalyWatch.objDepth; tr.objV = p; if tr.objOn { tr.objPart = s.objPart } }
        if tr.objOn && free {
            if tr.objSince == nil { tr.objSince = t }
            if t - tr.objSince! >= AnomalyWatch.objHold { mark(.object, s.name, t: t, v: tr.objV, ctx: s.ctx, note: tr.objPart, &out) }
        } else { tr.objSince = nil }

        // 되풀이: 사람이 이끄는 동안(과 끝나고 3초)은 세지 않음 — 0.14.11 로그의 pet_head·pet_chin·pet_sit_lean·tug·hunt 되풀이는 모두 사람이 쓰다듬거나 흔든 것
        if s.userLed { tr.ledUntil = t + 3 }
        let led = t <= tr.ledUntil
        if led { tr.trans.removeAll(); tr.clipStarts.removeAll() }
        // 문 물건: 입에서 떨어져 있음 / 너무 오래 (사람이 안고 있어도 봄)
        if !s.item.isEmpty && s.itemGap > AnomalyWatch.holdGapMax {
            if tr.holdSince == nil { tr.holdSince = t }
            if t - tr.holdSince! >= AnomalyWatch.holdGapSec { mark(.hold, s.name, t: t, v: s.itemGap, ctx: s.ctx, note: "입에서 떨어짐", &out, startLine: true) }
        } else { tr.holdSince = nil }
        if !s.item.isEmpty && s.itemSec > AnomalyWatch.holdLong { mark(.hold, s.name, t: t, v: s.itemGap, ctx: s.ctx, note: "너무 오래 물고 있음", &out, startLine: true) }
        // 되풀이 ① 같은 일·단계 바뀜
        if key != tr.key {
            // 0.14.48: 먹기·마시기의 숙임(2) ↔ 고개 들고 씹기(3)는 한 끼 동안 원래 되풀이하는 것 — 이상으로 세지 않음 (타샤·깨몽 'eat 2→eat 3 8번/60초')
            let chew = (s.act == "eat" || s.act == "drink") && [s.act + ":2", s.act + ":3"].contains(tr.key) && (s.phase == 2 || s.phase == 3)
            if !led && !chew { tr.trans.append((t: t, k: tr.key + "→" + key)) }
            tr.key = key; tr.keySince = t; tr.keyPos = s.pos
        }
        tr.trans.removeAll { t - $0.t > AnomalyWatch.loopKeyWin }
        if let last = tr.trans.last {
            let n = tr.trans.filter { $0.k == last.k }.count
            if n >= AnomalyWatch.loopKeyN {
                mark(.loop, s.name, t: t, v: Float(n), ctx: s.ctx, note: "\(last.k.replacingOccurrences(of: ":", with: " ")) \(n)번/\(Int(AnomalyWatch.loopKeyWin))초", &out, startLine: true)
            }
        }
        // 되풀이 ② 같은 동작을 자꾸 새로 시작 (걸음·자세는 뺌)
        if s.clip != tr.clip {
            if s.gait == nil && s.clip != s.posture && !led { tr.clipStarts.append((t: t, c: s.clip)) }
            tr.clip = s.clip
        }
        tr.clipStarts.removeAll { t - $0.t > AnomalyWatch.loopClipWin }
        if let last = tr.clipStarts.last {
            let n = tr.clipStarts.filter { $0.c == last.c }.count
            if n >= AnomalyWatch.loopClipN {
                mark(.loop, s.name, t: t, v: Float(n), ctx: s.ctx, note: "동작 \(last.c) \(n)번/\(Int(AnomalyWatch.loopClipWin))초", &out, startLine: true)
            }
        }

        // 멈춤 ① 제자리 걸음
        if let gt = s.gait, !gt.hasPrefix("pivot"), !s.treadmill, free {
            if tr.walkSince == nil || simd_distance(s.pos, tr.walkFrom) > 0.10 { tr.walkSince = t; tr.walkFrom = s.pos }
            if t - tr.walkSince! > AnomalyWatch.walkStuck {
                mark(.stuck, s.name, t: t, v: Float(t - tr.walkSince!), ctx: s.ctx, note: "제자리 걸음", &out, startLine: true)
            }
        } else { tr.walkSince = nil }
        // 멈춤 ② 제자리 돌기
        if let gt = s.gait, gt.hasPrefix("pivot"), free {
            if tr.pivotSince == nil { tr.pivotSince = t; tr.pivotTurn = 0 }
            var dyaw = s.yaw - tr.lastYaw
            while dyaw > .pi { dyaw -= 2 * .pi }
            while dyaw < -.pi { dyaw += 2 * .pi }
            tr.pivotTurn += abs(dyaw)
            let long = t - tr.pivotSince!
            if (long > AnomalyWatch.pivotStuck && tr.pivotTurn < 0.52) || long > AnomalyWatch.pivotLong {
                mark(.stuck, s.name, t: t, v: Float(long), ctx: s.ctx, note: tr.pivotTurn < 0.52 ? "돌기 동작인데 안 돎" : "제자리 돌기 \(Int(tr.pivotTurn * 57.3))°", &out, startLine: true)
            }
        } else { tr.pivotSince = nil }
        // 멈춤 ③ 같은 일·단계로 오래 그대로
        if !s.restful && free && t - tr.keySince > AnomalyWatch.actStuck && simd_distance(s.pos, tr.keyPos) < 0.05 {
            mark(.stuck, s.name, t: t, v: Float(t - tr.keySince), ctx: s.ctx, note: "같은 일 \(Int(t - tr.keySince))초", &out, startLine: true)
        } else if simd_distance(s.pos, tr.keyPos) >= 0.05 { tr.keyPos = s.pos; tr.keySince = t }

        tr.lastPos = s.pos; tr.lastYaw = s.yaw; tr.lastT = t
        tracks[s.id] = tr
    }

    // MARK: 팸끼리

    private func pairs(_ ss: [Sample], _ t: Double, _ out: inout [Event]) {
        guard ss.count > 1 else { return }
        for i in 0..<(ss.count - 1) {
            for j in (i + 1)..<ss.count {
                let a = ss[i], b = ss[j]
                let pk = a.id < b.id ? a.id + "|" + b.id : b.id + "|" + a.id
                let d = AnomalyWatch.depth(a, b)
                if !a.touchOK && !b.touchOK && !(a.held && b.held) && d > AnomalyWatch.overlapDepth {
                    if pairSince[pk] == nil { pairSince[pk] = t }
                    if t - pairSince[pk]! >= AnomalyWatch.overlapHold {
                        let dh = Int((abs(a.pos.y - b.pos.y) * 100).rounded())
                        let ctx = "\(a.name) \(a.held ? "안김" : a.ctx) / \(b.name) \(b.held ? "안김" : b.ctx)\(dh >= 5 ? " · 높이 차 \(dh)cm" : "")"
                        mark(.overlap, a.name + "·" + b.name, t: t, v: d, ctx: ctx, note: "", &out, pets: [a.name, b.name])
                    }
                } else { pairSince[pk] = nil }
            }
        }
    }

    /// 두 몸이 겹친 깊이 (m, 0 = 안 겹침): 바닥 위 캡슐이 겹친 깊이 — 높이 띠가 3cm 넘게 겹칠 때만
    static func depth(_ a: Sample, _ b: Sample) -> Float {
        let ov = min(a.top, b.top) - max(a.pos.y, b.pos.y)
        guard ov > 0.03 else { return 0 }
        let ca = a.capsule, cb = b.capsule
        return max(0, ca.2 + cb.2 - segDist(ca.0, ca.1, cb.0, cb.1))
    }

    static func segDist(_ a0: SIMD2<Float>, _ a1: SIMD2<Float>, _ b0: SIMD2<Float>, _ b1: SIMD2<Float>) -> Float {
        func pt(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
            let ab = b - a
            let u = max(0, min(1, simd_dot(p - a, ab) / max(1e-6, simd_dot(ab, ab))))
            return simd_distance(p, a + ab * u)
        }
        func cross(_ u: SIMD2<Float>, _ v: SIMD2<Float>) -> Float { u.x * v.y - u.y * v.x }
        let r = a1 - a0, sv = b1 - b0, den = cross(r, sv)
        if abs(den) > 1e-8 {
            let p = cross(b0 - a0, sv) / den, q = cross(b0 - a0, r) / den
            if p >= 0 && p <= 1 && q >= 0 && q <= 1 { return 0 }
        }
        return min(pt(a0, b0, b1), pt(a1, b0, b1), pt(b0, a0, a1), pt(b1, a0, a1))
    }

    // MARK: 세기·글

    /// 팸이 아닌 것의 이상 (0.14.88 장난감 저절로 움직임 — ToyWatch 가 잰 것을 수에 넣음)
    func note(_ k: Kind, who: String, v: Float) { count(k, who, v: v, len: nil) }

    private func mark(_ k: Kind, _ who: String, t: Double, v: Float, ctx: String, note: String, _ out: inout [Event],
                      startLine: Bool = false, pets: [String]? = nil) {
        let ek = "\(k.rawValue)|\(who)"
        if var e = open[ek] {
            e.lastTrue = t
            e.maxV = max(e.maxV, v)
            if k == .stuck || k == .loop { worst[k] = max(worst[k] ?? 0, Float(t - e.start)) }
            open[ek] = e
            return
        }
        open[ek] = Ep(kind: k, who: who, start: t, lastTrue: t, maxV: v, ctx: ctx, note: note)
        begun.append(Event(kind: k, pet: who, line: "\(who) · \(k.title) 시작\(note.isEmpty ? "" : " · " + note) · \(ctx)"))
        for p in pets ?? [who] { byPet[p, default: [:]][k, default: 0] += 1 }
        counts[k, default: 0] += 1
        if k != .stuck && k != .loop { worst[k] = max(worst[k] ?? 0, v) }
        if startLine { out.append(Event(kind: k, pet: who, line: "\(who) · \(k.title) · \(note) · \(ctx)")) }
    }

    private func count(_ k: Kind, _ who: String, v: Float, len: Double?) {
        counts[k, default: 0] += 1
        byPet[who, default: [:]][k, default: 0] += 1
        worst[k] = max(worst[k] ?? 0, v)
    }

    private func endLine(_ e: Ep) -> String {
        "\(e.who) · \(e.kind.title)\(e.note.isEmpty ? "" : "(" + e.note + ")") 최대 \(cm(e.maxV)) (\(sec(e.lastTrue - e.start + (e.kind == .overlap ? AnomalyWatch.overlapHold : AnomalyWatch.floatHold)))) · \(e.ctx)"
    }
    private func cm(_ v: Float) -> String { "\(Int(v * 100 + 0.5))cm" }
    private func sec(_ v: Double) -> String { String(format: "%.1f초", v) }
}
