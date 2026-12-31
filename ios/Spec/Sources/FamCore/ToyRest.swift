import Foundation
import simd

/// 0.14.88 장난감의 '가만히 있음' (형선님 12/31 4번 '아무도 안 건드렸는데 자기들끼리 미끄러짐 — 처음부터 있던 증상').
///
/// 0.13.55 부터의 규칙은 '멈추면 재움, 그런데 이러이러하면 깨움' 이라 깨우는 셈이 하나라도 틀리면 다시 움직였음:
/// · 받침 검사는 바닥 면(어림)과 다른 물건만 봐, 소파·탁자·러그처럼 스캔 그물 위에 놓인 것은 늘 '받침 없음' → 재우자마자 깨기를 끝없이 되풀이
/// · 팸 입이 안 닿는 구석이라고 보면 1.2초마다(네 번 뒤엔 30초마다) 멈춘 것을 밀어 굴림
/// · 기대어 선 것은 넘어뜨리기를 끝없이 되풀이
///
/// 이제 뒤집음: **누가 건드린 때(까닭과 시각)를 장난감이 들고 있고, 건드린 힘이 다하면 반드시 잠. 잠든 것은 건드리거나 받치던 것이 정말 빠졌을 때만 깸.**
/// 계산만 여기 둠 (물리·부딪힘은 앱) — 자동 검사가 같은 셈을 봄.
struct ToyRest: Sendable {
    /// 마지막으로 움직이게 한 것
    enum Cause: String, Sendable {
        case start = "꺼내 놓음", hand = "손", pet = "팸", body = "내 몸", fly = "날아감"
        case support = "받치던 것이 빠짐", tip = "선 채라 넘어뜨림", corner = "구석에서 굴려 냄", place = "자리 맞춤"
        /// 누가 건드린 것 (움직여도 되는 까닭)
        var touched: Bool { self == .start || self == .hand || self == .pet || self == .body || self == .fly }
    }
    enum Act: Equatable, Sendable { case none, drag(Float), sleep }

    private(set) var cause: Cause = .start
    private(set) var causeAt: Double = -1e9
    /// 받치던 것을 누가(손·팸) 치웠으면 떨어지는 것도 저절로가 아님
    private(set) var led = true
    private(set) var tips = 0
    private(set) var cornered = false
    private(set) var wakes = 0                 // 건드리지 않았는데 깬 수 (기록에 씀)
    /// 방 면이 없어졌다고 깨웠는데 떨어지지 않은 수 (가구 가장자리에 걸친 것은 가운데 밑이 비어 보임) — 두 번이면 건드릴 때까지 다시 안 깨움
    private(set) var falseLost = 0
    private var lostY: Float?
    private var last: SIMD3<Float>?            // 바로 앞 화면 자리
    private var lastT = 0.0
    private(set) var peak: Float = 0           // 이번에 가장 빨랐던 수평 빠르기
    /// 이번에 한 번이라도 느려졌는지 (던진 공이 8초 넘게 튀고 구르는 것을 '저절로'로 세지 않게)
    private(set) var calm = false
    private var slowT: Double = -1
    private var from = SIMD3<Float>(0, 0, 0), fromT: Double = -1

    init() {}

    static let stillFor = 0.8                  // 이만큼 동안
    static let stillMove: Float = 0.008        // 이만큼도 못 갔으면 멈춘 것 — 순간 빠르기로 보면 그물이 바뀌며 떠는 것이 영영 안 잠
    static let coast = 5.0                     // 건드린 힘으로 굴러가도 되는 시간 (공은 구름 저항으로 그 전에 멈춤)
    static let maxTips = 2

    /// 움직이게 하는 모든 곳이 부름
    mutating func wake(_ c: Cause, t: Double, led l: Bool = false) {
        if !c.touched && c != .tip && c != .corner { wakes += 1 }
        // 내 몸에 튕김·원반 날기·넘어뜨리기·굴려 내기는 건드린 것에 이어지는 움직임 — 앞선 까닭을 그대로 둠 (끝나는 시각도 늘지 않음)
        if c == .body || c == .fly { fromT = -1; return }
        if c == .tip { tips += 1; fromT = -1; return }
        if c == .corner { cornered = true; fromT = -1; return }
        cause = c; causeAt = t; led = c.touched || l
        tips = 0; cornered = false; peak = 0; fromT = -1; calm = false; slowT = -1; falseLost = 0; lostY = nil
    }

    /// 방 면이 없어져 깨움
    mutating func roomWake(y: Float, t: Double) { let n = falseLost; wake(.support, t: t); falseLost = n; lostY = y }
    /// 잠들 때: 방금 깨운 것이 헛것이었는지
    mutating func slept(y: Float) { if let l = lostY { falseLost = l - y < 0.03 ? falseLost + 1 : 0; lostY = nil } }
    var mayRoomWake: Bool { falseLost < 2 }

    /// 깨어 있는(물리가 움직이는) 장난감의 한 화면
    mutating func step(pos: SIMD3<Float>, v: SIMD3<Float>, t: Double) -> Act {
        let sp = simd_length(SIMD2<Float>(v.x, v.z))
        peak = max(peak, sp)
        if sp < 0.15 && abs(v.y) < 0.15 { if slowT < 0 { slowT = t }; if t - slowT > 0.3 { calm = true } } else { slowT = -1 }
        // 물리가 멈춰 있는 동안(빠르기는 그대로인데 자리가 한 치도 안 바뀜)은 가만히 있은 시간으로 세지 않음 — 튀어 오른 공이 공중에서 굳던 까닭
        if let l = last, l == pos, simd_length(v) >= 0.3, fromT >= 0 { fromT += max(0, t - lastT) }
        last = pos; lastT = t
        if fromT < 0 || simd_distance(pos, from) > ToyRest.stillMove { from = pos; fromT = t }
        // 물리가 잠깐 밀리면(화면이 버벅임) 던진 공·막 받침을 잃은 것도 자리가 그대로임 — 빠르기가 남아 있으면 멈춘 것이 아님 (4초가 지나면 떨림으로 봄)
        if t - fromT >= ToyRest.stillFor && (simd_length(v) < 0.3 || t - fromT > 4) { return .sleep }
        // 힘이 다했는데 아직 기어감 (기운 그물 위에서 밀림): 점점 세게 붙잡음 — 떨어지는 중은 그대로
        let over = t - causeAt - ToyRest.coast
        if over > 0 && abs(v.y) < 0.3 { return .drag(0.8 + Float(min(over, 10)) * 0.8) }
        return .none
    }

    /// 밑에 받치는 것이 안 보이면(공중) 3초까지는 재우지 않고 떨어지기를 기다림
    func maySleep(inAir: Bool, t: Double) -> Bool { !inAir || t - fromT >= 3 }

    /// 선 채 멈췄을 때 넘어뜨려도 되는지 (기대어 선 것은 두 번 해 보고 그대로 둠)
    func mayTip(_ t: Double) -> Bool { tips < ToyRest.maxTips && fromT >= 0 && t - fromT > 0.3 }

    /// 던지거나 팸이 찬 것이 닿지 않는 구석으로 굴러 들어가 막 느려진 순간인지 — 아직 구르는 동안 한 번만 돌려보냄 (멈춘 것은 다시 움직이지 않음)
    func mayCorner(speed: Float) -> Bool {
        !cornered && (cause == .hand || cause == .pet) && peak > 0.4 && speed < 0.3 && speed > 0.05
    }

    /// 저절로 움직인 것으로 셀지: 건드린 것이 아닌 까닭이거나, 한 번 느려진 뒤 건드린 지 오래됨
    func alone(_ t: Double) -> Bool { !led || (calm && t - causeAt > ToyRest.coast + 3) }
}

/// 잠든 장난감을 받치는 것: 잠들 때 무엇이 어디에 있었는지 적어 두고 **그것이 달라졌을 때만** 깨움.
/// (전엔 화면마다 '받침이 있나'를 처음부터 다시 셈해, 셈과 실제가 1~2cm 만 달라도 늘 '없음'이었음)
struct ToyBase: Sendable {
    /// 받치던 물건 (열쇠, 잠들 때 자리)
    var on: [(id: String, at: SIMD3<Float>)] = []
    /// 방 면(바닥·스캔 가구)까지 틈 — 받치던 물건이 없을 때만 씀
    var gap: Float?
    var lostN = 0

    static let moved: Float = 0.03             // 받치던 물건이 이만큼 옮겨지면
    static let drop: Float = 0.06              // 방 면이 이만큼 내려가면 (세 번 이어서)

    /// 받치던 물건 가운데 하나라도 없어지거나 옮겨졌는지. now: 그 물건의 지금 자리 (손·입에 있거나 없어졌으면 nil)
    func lost(_ now: (String) -> SIMD3<Float>?) -> String? {
        for o in on {
            guard let p = now(o.id) else { return o.id }
            if simd_distance(p, o.at) > ToyBase.moved { return o.id }
        }
        return nil
    }

    /// 방 면 틈을 다시 잼 (1초마다). 세 번 이어서 크게 벌어졌으면 참 — 스캔이 잠깐 비거나 떨리는 것은 넘어감
    mutating func roomLost(_ g: Float?) -> Bool {
        guard on.isEmpty else { return false }
        // 잠들 때 마침 그물이 비어 있었으면(새 조각으로 바뀌는 순간) 밑의 바닥까지를 틈으로 적어, 나중에 가구가 없어져도 모르고 떠 있었음 → 더 가까운 면이 보이면 그것으로
        guard let g0 = gap else { gap = g; return false }
        if let g, g - g0 < ToyBase.drop { gap = min(g0, g); lostN = 0; return false }
        lostN += 1
        return lostN >= 3
    }
}

/// 저절로 움직인 장난감 감시 (이상 동작 기록): 0.14.86 까지 감시는 팸만 봐, 이 증상은 기록에 한 번도 남지 않았음.
final class ToyWatch {
    struct Sample: Sendable {
        var id: String, name: String
        var pos: SIMD3<Float>
        var free = true                        // 손·입·들린 바구니에 있지 않음
        var alone = false                      // ToyRest.alone (잠든 것은 늘 참)
        var why = ""                           // 마지막 까닭과 그 뒤 흐른 시간
    }
    static let minMove: Float = 0.03           // 이만큼 넘게 옮겨지면 한 번
    static let endStill = 1.0                  // 이만큼 가만하면 끝난 것

    private struct Track { var last: SIMD3<Float>; var from: SIMD3<Float>; var at: Double = 0; var moveAt: Double = -1; var path: Float = 0; var why = "" }
    private var tracks: [String: Track] = [:]
    init() {}

    /// 자리를 통째로 맞춘 뒤 (장난감이 저절로 간 것이 아님)
    func rebase() { tracks = [:] }

    /// 반환: 끝난 움직임 (이름, 옮겨진 거리, 지금 자리, 글)
    func feed(_ ss: [Sample], t: Double) -> [(name: String, d: Float, at: SIMD3<Float>, line: String)] {
        var out: [(name: String, d: Float, at: SIMD3<Float>, line: String)] = []
        for s in ss {
            var tr = tracks[s.id] ?? Track(last: s.pos, from: s.pos)
            let step = simd_distance(SIMD2<Float>(s.pos.x, s.pos.z), SIMD2<Float>(tr.last.x, tr.last.z))
            if !s.free || !s.alone {
                tr = Track(last: s.pos, from: s.pos)
            } else {
                // 떨림(한 화면 0.1mm 아래)은 세지 않되, 아주 천천히 기는 것은 출발 자리에서의 거리로 잡음
                let far = simd_distance(SIMD2<Float>(s.pos.x, s.pos.z), SIMD2<Float>(tr.from.x, tr.from.z))
                if step > 1e-4 {
                    if tr.moveAt < 0 { tr.at = t; tr.why = s.why }
                    tr.moveAt = t; tr.path += step
                }
                if tr.moveAt >= 0, t - tr.moveAt > ToyWatch.endStill || t - tr.at > 20 {
                    if far > ToyWatch.minMove {
                        out.append((s.name, far, s.pos, "\(s.name) · 장난감 저절로 움직임 \(Int(far * 100 + 0.5))cm (\(String(format: "%.1f", tr.moveAt - tr.at))초) · \(tr.why) · 높이 \(Int((s.pos.y * 100).rounded()))cm"))
                        tr.from = s.pos
                    }
                    tr.moveAt = -1; tr.path = 0
                }
                tr.last = s.pos
            }
            tracks[s.id] = tr
        }
        return out
    }
}
