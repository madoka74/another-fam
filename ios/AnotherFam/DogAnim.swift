import Foundation
import simd

/// 움직임 이어 붙이기: 몸 전체 동작(자세·걸음·한 번 하는 동작) + 머리 겹치기 동작 + 늘 얹는 것(숨·눈 깜빡임·꼬리·귀·바라보기·소리 맞춘 입)
/// 자세(posture) 사이는 구워 둔 이음 동작('sit>down' 등)으로 넘어가고, 없으면 부드럽게 섞음
@MainActor
final class DogAnimator {
    let D: DogData
    var age: Double = 400 { didSet { regrow() } }
    /// 성별 크기 (0.14.13): 수컷 1, 암컷은 품종의 수컷·암컷 몸무게 차이만큼 작음 (`Breed.sizeMul`). 나이 크기 g 에 곱함
    var sizeMul: Float = 1 { didSet { if sizeMul != oldValue { regrow() } } }
    private func regrow() {
        var gr = Growth.at(Float(age), D.kind, look: D.look)
        gr.g *= sizeMul
        growth = gr
        stage = Stage.of(age, D.kind)
    }
    private(set) var growth = Growth.at(400)
    private(set) var stage: Stage = .adult

    // 몸 동작
    private var cur: Clip
    private var curT: Float = 0
    private var from: Pose?
    private var fade: Float = 1, fadeDur: Float = 0.25
    private var queue: [String] = []
    private(set) var posture = "stand"            // 지금(또는 가고 있는) 자세
    private(set) var gait: String?
    private var oneShot = false
    private var after: String?                    // 한 번 하는 동작이 끝난 뒤의 자세
    var rate: Float = 1
    // 머리 겹치기
    private var ov: Clip?
    private var ovT: Float = 0, ovW: Float = 0
    private var ovHold = false
    // 늘 얹는 것
    var wagBoost: Float = 1                       // 기분 (0 안 흔듦 ~ 2 신남)
    // 고양이 꼬리 (0.12.0): 강아지처럼 흔들지 않음 — 반가우면 꼬리를 하늘로 세우고(끝은 살짝 갈고리), 사냥감을 노리거나 언짢으면 천천히 좌우로 휘젓고,
    // 편히 있을 땐 끝만 가끔 까딱. Dog 가 정함 (0 ~ 1)
    var tailUp: Float = 0
    var swish: Float = 0
    private var tailUpS: Float = 0, swishS: Float = 0, swishPh: Float = 0
    var look: SIMD3<Float>?                       // 바라볼 곳 (개 기준, 성견 단위)
    var lookOn: Float = 1
    private var lookYP = SIMD2<Float>(0, 0)
    var asleep = false
    var breathRate: Float = 0.38                  // 초당 숨 (쉬는 개 20~30회/분)
    private var breathPh: Float = 0, wagPh: Float = 0, noisePh: Float = Float.random(in: 0...10, using: &Rng.g)
    private var blinkT: Float = 2, blink: Float = 0
    private var voice: [Float] = []
    private var voiceT: Float = -1, voiceRate: Float = 1
    private var earV = SIMD2<Float>(0, 0), earX = SIMD2<Float>(0, 0)
    private var earA: [Float] = [0, 0], earW: [Float] = [0, 0]        // 코카 귀마다 따로 흔들림 (0.13.58)
    /// 몸이 도는 빠르기 (라디안/초, + 가 왼쪽) — Dog 가 매 화면 넣음
    var turnRate: Float = 0
    private var lift: Float = 0
    /// 이번 화면에 지나간 동작 속 사건 (발 디딤·핥기 등)
    private(set) var events: [String] = []
    private(set) var pose = Pose()
    /// 몸 동작만 섞은 자세 (겹치기·바라보기 얹기 전) — 다음 동작으로 섞는 시작점
    private var bodyPose = Pose()
    /// 같은 화면 안에서 걸음을 멈췄다가 바로 같은 걸음을 다시 시키면(멈춤 ↔ 제자리 돌기 번갈아) 처음부터 다시 틀지 않고 이어 감
    /// 0.13.58: 화면 하나가 아니라 0.4초 동안 남김 (걸음이 섞이는 동안에도 다리 동작은 제 박자로 흘러감) — 멈춤·제자리 돌기·걷기가
    /// 몇 화면 사이에 번갈아 바뀌면 바뀔 때마다 섞기가 처음(0)부터 다시 시작돼, 다리가 섞기 시작 자세에 붙은 채 한 발을 아주 느리게 드는
    /// '랙 걸린 듯한' 걸음이 몇 걸음 이어졌음 (쿠션으로 돌아서 갈 때 등)
    private var gaitStash: (gait: String, clip: Clip, t: Float, from: Pose?, fade: Float, fadeDur: Float, age: Float, fs: Float, fp: Float)?

    init(_ d: DogData) {
        D = d
        cur = d.clips["stand"] ?? Clip(name: "stand", n: 1, loop: true, speed: 0, events: [], mask: false, tag: "pose", off: 0)
    }

    // MARK: 지시
    var moving: Bool { gait != nil }
    /// 자세가 자리 잡았는지 (이음 동작·한 번 하는 동작이 끝남)
    var settled: Bool { queue.isEmpty && !oneShot && gait == nil && cur.name == posture && fade >= 1 }
    var dip: Float = 0                                // 고개를 더 숙이는 양 (라디안, + 가 아래)
    /// 0.14.56 몸 낮추기 (0 = 동작 그대로, 1 = 줍기 동작의 가장 낮은 때만큼): 목·머리만으로는 입이 먹을 것까지 내려가지 못할 때 앞가슴을 낮추고
    /// 목을 앞으로 뻗음. Dog 가 실제 입 높이를 보며 모자란 만큼만 둠
    var crouch: Float = 0
    static let crouchMax: Float = 1.8
    private lazy var lowPose: Pose? = D.clips["pick_up"].map { D.sample($0, min(0.36, $0.dur * 0.5)) }
    /// 0.14.36 턱을 더 벌리는 양 (라디안, 바라는 값 — 0.1초 남짓에 따라감). Dog 가 무는 물건 두께만큼 둠 (형선님 12/21 7번)
    var jawOpen: Float = 0
    private var jawNow: Float = 0
    var busy: Bool { oneShot || inTransition }
    /// 붙들어 둔 되풀이 동작(hold) 중 — 언제든 멈춰도 되는 것
    var holding: Bool { oneShot && ((cur.loop && !inTransition) || pendingHold != nil) }
    /// 붙들 동작에 들어가는 이음 동작(예: 서기>greet_jump — 뒷발로 일어서기)이 끝나면 틀 동작 (0.13.72)
    private var pendingHold: Clip?
    /// 자세를 바꾸는 이음 동작(앉았다 일어서기 등)이 아직 끝나지 않음.
    /// 0.10.6 까지: 마지막 이음 동작은 대기열에서 빠진 채 재생돼 '바쁘지 않음'으로 보였음 → 다리가 굽은 채 걸음·제자리 돌기·다른 동작이
    /// 그 위에 끼어들어, 다리를 구부린 채 빙글빙글 돌거나 누운 자세에서 걸음으로 몸이 휙 뒤집혔음
    var inTransition: Bool { !queue.isEmpty || (cur.tag == "trans" && curT < cur.dur) }
    var current: String { cur.name }
    /// 뛰거나 들린 동작 (땅에 맞추지 않는 동작) — 0.14.6 발 고정도 이때는 끔
    var airborne: Bool {
        cur.tag == "jump" || cur.name == "hop" || cur.name == "pounce" || cur.name == "greet_jump" || cur.name == "startle" || cur.name == "held" || cur.name.hasPrefix("held_")
    }
    /// 지금 걸음의 빠르기 (m/s, 실제 크기)
    /// 0.13.59: 섞는 동안 빠르기는 '바꾸기 전 빠르기 → 새 걸음 빠르기'로 이어짐. 전엔 0 → 새 걸음 빠르기라 걸음을 바꿀 때마다(걷기↔빠른 걸음,
    /// 왼쪽↔오른쪽 제자리 돌기) 몸이 0.2초 남짓 거의 멈췄다가 다시 나가, 돌다가·걷다가 갑자기 아주 느려지는 '랙 걸린 듯한' 움직임이 자주 나왔음
    private var fromSpeed: Float = 0, fromPivot: Float = 0
    /// 0.13.61: 다리 길이 비율(legY)까지 곱함 — 디딘 발이 한 걸음에 쓸고 가는 길은 다리 길이에 비례하는데(어린 팸은 몸에 비해 다리가 짧음 0.5~0.97),
    /// 몸 크기(g)만 곱해 어린 팸일수록 몸이 발보다 빨리 나가 미끄러졌음(빠를수록 눈에 띔)
    var speed: Float { gait != nil ? fromSpeed + (cur.speed * rate * growth.g * growth.legY - fromSpeed) * min(1, fade) : 0 }
    /// 실제로 몸이 바닥을 나간 빠르기 (Dog 가 매 화면 넣음) — 걸음 동작 박자를 여기에 맞춤
    var groundSpeed: Float = -1
    /// 0.13.96: 발밑 바닥이 움직이는 곳(캣휠) — 걸음 박자를 바닥 빠르기에 그대로 묶음 (0.3~1.5배 한계 없음, 바닥이 서면 발도 섬)
    var beltLock = false
    private var stepK: Float = 1
    /// 그 걸음의 제 빠르기 (m/s, 실제 크기 — 섞는 중 아님)
    /// 동작 한 번 길이 (초, 지금 빠르기로)
    func clipDur(_ n: String) -> Float { (D.clips[n]?.dur ?? 1) / max(0.1, rate) }
    func gaitSpeed(_ n: String) -> Float { (D.clips[n]?.speed ?? 0) * rate * growth.g }
    /// 제자리 돌기 걸음(pivot_l·r)이 디딘 발을 땅에 붙인 채 도는 빠르기 (라디안/초) — tools/dog_anim.py PIVOT_W 와 같은 값 (0.13.45)
    static let pivotW: Float = 3.2     // 0.13.81: 2.0 → 3.2 (제자리 잔걸음 머뭇거림)
    /// 지금 제자리 돌기 걸음을 하는 중이면 그 도는 빠르기 (섞이는 동안은 그만큼만), 아니면 nil
    /// 제자리 돌기에서 걷기로 막 바꾼 동안 남은 도는 빠르기 (섞는 동안 줄어듦) — 걸으며 마저 돌 때 갑자기 느려지지 않게
    var pivotCarry: Float { gait != nil && !(gait!.hasPrefix("pivot")) ? fromPivot * (1 - min(1, fade)) : 0 }
    var pivotRate: Float? { (gait?.hasPrefix("pivot") ?? false) ? fromPivot + (DogAnimator.pivotW * rate - fromPivot) * min(1, fade) : nil }
    /// 같은 화면에서 방금 멈춘(곧 되살릴) 제자리 돌기 걸음의 도는 빠르기 (0.13.75) — 할 일 코드가 매 화면 stopMoving() 뒤 face() 를 부르면,
    /// face 가 빠르기를 읽는 순간엔 걸음이 꺼져 있어 0 으로 읽고 몸은 안 돈 채 걸음만 되살아나 제자리에서 발만 굴렀음
    var stashedPivotRate: Float? {
        guard gait == nil, let st = gaitStash, st.age <= 0, st.gait.hasPrefix("pivot") else { return nil }
        return st.fp + (DogAnimator.pivotW * rate - st.fp) * min(1, st.fade)
    }

    private func start(_ c: Clip, fade f: Float) {
        // 0.12.1: 섞기 시작점은 '몸 동작만의 자세'(머리 겹치기·바라보기·숨·꼬리 흔들기를 얹기 전).
        // 예전엔 얹은 뒤의 자세(pose)에서 시작해, 동작이 자주 다시 시작되면(간식 따라 제자리 돌기 걸음 ↔ 멈춤이 한 화면에 번갈아)
        // 바라보기 각도가 화면마다 겹겹이 쌓이고 각도 한도마저 그만큼 늘어 머리가 몸은 가만둔 채 빙글빙글 돌았음 (영상의 원인)
        from = bodyPose
        fade = f <= 0 ? 1 : 0
        fadeDur = max(0.01, f)
        cur = c
        curT = 0
        fromSpeed = 0; fromPivot = 0
    }

    /// 자세 바꾸기. 이음 동작 길을 찾아 차례로
    func setPosture(_ p: String) {
        guard D.clips[p] != nil else { return }
        if let ok = allowClip, !ok(p) { return }
        pendingHold = nil
        gaitStash = nil
        if gait != nil { gait = nil }
        if p == posture && (cur.name == p || inTransition) && !oneShot { return }
        let src = oneShot ? (after ?? posture) : posture
        oneShot = false
        queue = path(src, p)
        posture = p
        if queue.isEmpty { start(D.clips[p]!, fade: 0.45) } else { next() }
    }

    private func next() {
        guard !queue.isEmpty else {
            if let c = D.clips[posture] { start(c, fade: 0.2) }
            return
        }
        var name = queue.removeFirst()
        if stage == .senior {                                     // 노견은 힘겹게 일어나고 천천히 엎드림
            if name == "down>stand" { name = "senior_rise" }
            if name == "stand>down" { name = "senior_down" }
        }
        if let c = D.clips[name] { start(c, fade: 0.15) } else { next() }
    }

    private func path(_ a: String, _ b: String) -> [String] {
        if a == b { return [] }
        var prev: [String: String] = [a: ""]
        var open = [a]
        while !open.isEmpty {
            let x = open.removeFirst()
            if x == b { break }
            for k in D.clips.keys where k.hasPrefix(x + ">") {
                let y = String(k.dropFirst(x.count + 1))
                if prev[y] == nil { prev[y] = x; open.append(y) }
            }
        }
        guard prev[b] != nil else { return [] }
        var out: [String] = []
        var y = b
        while let x = prev[y], !x.isEmpty { out.insert(x + ">" + y, at: 0); y = x }
        return out
    }

    /// 걷기·뛰기 (nil 이면 멈춤). 서 있는 자세(갓난 강아지는 엎드린 자세)에서만
    func setGait(_ g: String?) {
        if g == gait { return }
        let sp0 = speed, pv0 = pivotRate ?? 0
        if let g, let st = gaitStash, st.gait == g, queue.isEmpty, !oneShot {
            // 조금 전(0.4초 안)에 멈추거나 바꾼 걸음을 다시 — 멈추기 전 걸음을 그 박자 그대로 이어 감 (다리가 첫 장에 얼어붙은 채 몸만 돌던 것)
            // 같은 화면이면 그대로, 시간이 조금 지났으면 지금 자세에서 짧게(0.1초) 섞어 들어감
            gait = g; cur = st.clip; curT = st.t
            // 0.13.67: 같은 화면 되살리기면 섞던 빠르기의 출발값도 그대로 — 전엔 멈춤(빠르기 0)을 출발값으로 덮어, 매 화면 멈췄다 되살리는 곳
            // (간식 이끌기 등)에선 제자리 돌기 빠르기가 섞이는 내내 0 근처에서 다시 시작해 도는 둥 마는 둥 발만 굴렀음
            if st.age <= 0 { from = st.from; fade = st.fade; fadeDur = st.fadeDur; fromSpeed = st.fs; fromPivot = st.fp }
            else { from = bodyPose; fade = max(0, min(st.fade, 1) - 0.15); fadeDur = 0.1; fromSpeed = sp0; fromPivot = pv0 }
            gaitStash = nil
            return
        }
        pendingHold = nil
        if let old = gait, cur.tag == "loco" || cur.name == old {
            gaitStash = (old, cur, curT, from, fade, fadeDur, 0, fromSpeed, fromPivot)
        } else { gaitStash = nil }
        gait = g
        oneShot = false
        queue.removeAll()
        if let g, let c = D.clips[g] {
            let ph = cur.tag == "loco" ? curT / max(0.01, cur.dur) : 0
            start(c, fade: 0.22)
            curT = ph * c.dur
            fromSpeed = sp0; fromPivot = pv0
        } else if let c = D.clips[posture] {
            start(c, fade: 0.25)
        }
    }

    /// 한 번 하는 동작. then = 끝난 뒤 자세 (없으면 지금 자세로 돌아감)
    /// 0.14.0 동작을 틀어도 되는지 (Dog 가 정함 — 발이 뻗는 만큼 물건·벽에 닿으면 안 틈). 안 되면 한 번 하는 동작은 끝난 뒤 자세로 바로 감
    var canPlay: ((String) -> Bool)?
    /// 0.14.31 이 팸의 나이·몸 꼴로 틀어도 되는 동작·자세인지 (Dog 가 정함 — FamCore Behave: 닥스훈트·어린 팸은 뒷발로 서는 동작을 하지 않음).
    /// 안 되면 그 동작·자세는 틀지 않음 (어느 코드 길로 불러도)
    var allowClip: ((String) -> Bool)?
    func play(_ name: String, then: String? = nil, fade f: Float = 0.2) {
        guard let c = D.clips[name] else { return }
        if let ok = allowClip, !ok(name) { if let t = then, t != posture, ok(t) { setPosture(t) }; return }
        if let ok = canPlay, !ok(name) { if let t = then, t != posture { setPosture(t) }; return }
        pendingHold = nil
        gaitStash = nil
        gait = nil
        queue.removeAll()
        oneShot = true
        after = then
        start(c, fade: f)
        once = true
    }

    /// play 로 튼 동작은 되풀이 동작이어도 한 바퀴만 (0.7.0: 땅 파기·냄새 맡기·제자리 돌기 등 되풀이 동작을 play 로 틀면 끝나지 않아
    /// '자는 중'인데 계속 바닥을 긁는 소리를 내며 멈춰 있었음). 붙들어 두는 것은 hold
    private var once = false

    /// 되풀이 동작을 자세처럼 유지 (먹기·핥기 등). stop 으로 끝냄
    func hold(_ name: String) {
        guard let c = D.clips[name], cur.name != name, pendingHold?.name != name else { return }
        if let ok = allowClip, !ok(name) { return }
        if let ok = canPlay, !ok(name) { return }
        let src = oneShot ? (after ?? posture) : posture
        let fromPosture = !oneShot && queue.isEmpty
        gaitStash = nil
        gait = nil
        queue.removeAll()
        oneShot = true
        after = nil
        once = false
        // 0.13.72: 자세가 크게 다른 동작(서서 → 뒷발로 서서 반기기)은 이음 동작이 있으면 그것부터 — 전엔 0.3초 섞기로 몸이 83° 일어서며
        // 뒷다리가 바닥을 뚫었다 튀어 '프레임 단위로 끊기듯' 일어섰음
        if let intro = D.clips[src + ">" + name], fromPosture {
            pendingHold = c
            start(intro, fade: 0.15)
        } else {
            pendingHold = nil
            start(c, fade: 0.3)
        }
    }

    func stop() {
        guard oneShot else { return }
        gaitStash = nil
        oneShot = false
        let held = pendingHold?.name ?? cur.name
        pendingHold = nil
        if let a = after { posture = a }
        // 0.13.72: 붙든 동작에서 자세로 돌아가는 이음 동작이 있으면 그것으로 (뒷발로 섰다가 앞발 내리기)
        if D.clips[held + ">" + posture] != nil, cur.name == held {
            queue = [held + ">" + posture]
            next()
            return
        }
        if let c = D.clips[posture] { start(c, fade: 0.3) }
    }

    /// 머리 동작 겹치기 (hold: 되풀이 유지)
    func overlay(_ name: String?, hold: Bool = false) {
        guard let name, let c = D.clips[name], c.mask else { ovHold = false; return }
        if ov?.name == name && ovHold && hold { return }
        ov = c; ovT = 0; ovHold = hold
    }
    var overlayName: String? { (ovHold || (ov != nil && ovT < (ov?.dur ?? 0))) ? ov?.name : nil }

    /// 목소리에 맞춰 입 벌리기
    func speak(_ env: [Float], rate r: Float) {
        voice = env; voiceT = 0; voiceRate = r
    }

    // MARK: 매 화면
    private func fire(_ c: Clip, _ t0: Float, _ t1: Float) {
        for e in c.events {
            if c.loop && t1 >= c.dur {
                if e.t >= t0 || e.t < t1 - c.dur { events.append(e.name) }
            } else if e.t >= t0 && e.t < t1 { events.append(e.name) }
        }
    }

    func tick(_ dt: Float) -> SkinJob {
        events.removeAll(keepingCapacity: true)
        let d = dt * rate
        if var st = gaitStash {
            st.age += dt; st.t += d
            if st.t >= st.clip.dur { st.t -= st.clip.dur }
            gaitStash = st.age > 0.4 ? nil : st
        }
        // 몸
        // 0.13.61: 걸음 동작 박자를 실제로 나간 빠르기에 맞춤 (0.5~1.5배) — 막히거나 목표 바로 앞이라 몸이 덜 나가면 발도 천천히(제자리 헛걸음·
        // 발보다 몸이 느린 것 없앰), 다른 까닭(비켜 감·밀림)으로 더 나가면 발도 빨리(스케이트 없앰)
        var dc = d
        if gait != nil, cur.tag == "loco", abs(cur.speed) > 0.01, groundSpeed >= 0 {
            let exp = abs(speed)                         // 지금 내야 할 빠르기 (섞는 중이면 섞인 만큼)
            // 0.13.66: 아래쪽 한계 0.5 → 0.3 — 몸이 거의 안 나가는데(막힘·느린 꺾기) 발은 절반 박자로 계속 디뎌 '제자리 발 동동'으로 보였음
            if beltLock {
                // 캣휠: 디딘 발이 바퀴 바닥과 같은 빠르기로 뒤로 감 — 바퀴가 느리면 발도 느리게, 서면 발도 섬
                stepK = exp < 0.01 ? 0 : max(0, min(2.5, groundSpeed / exp))
            } else {
                let k = exp < 0.03 ? 1 : max(0.3, min(1.5, groundSpeed / exp))
                stepK += (k - stepK) * min(1, dt * 8)
            }
            dc = d * stepK
        } else { stepK = 1 }
        let t0 = curT
        curT += dc
        fire(cur, t0, curT)
        if cur.loop && !(once && oneShot) { if curT >= cur.dur { curT -= cur.dur } }
        else if curT >= cur.dur {
            once = false
            curT = cur.dur
            if let h = pendingHold, queue.isEmpty { pendingHold = nil; start(h, fade: 0.08) }
            else if !queue.isEmpty || cur.tag == "trans" { next() }
            else if oneShot {
                oneShot = false
                if let a = after { posture = a }
                if let c = D.clips[posture] { start(c, fade: 0.25) }
            }
        }
        var p = D.sample(cur, curT)
        if fade < 1, let f = from {
            fade = min(1, fade + dt / fadeDur)
            p = Pose.mix(f, p, Q.ss(fade))
        }
        bodyPose = p
        let base = p
        // 머리 겹치기
        if let o = ov {
            ovT += d
            let live = ovHold || ovT < o.dur
            ovW += ((live ? 1 : 0) - ovW) * min(1, dt * 9)
            if live || ovW > 0.01 {
                fire(o, ovT - d, ovT)
                let tt = o.loop ? ovT.truncatingRemainder(dividingBy: o.dur) : min(ovT, o.dur)
                let q = D.sample(o, tt)
                for j in [J.neck, J.head, J.jaw, J.earL, J.earR] {
                    p.q[j] = Q.nlerp(p.q[j], p.q[j] * q.q[j], ovW)
                }
                p.lid = max(p.lid, q.lid * ovW)
                p.tongue = max(p.tongue, q.tongue * ovW)
            } else if !live { ov = nil }
        }
        extras(&p, dt)
        guardHead(&p, base: base, dt)
        guardBody(&p, dt)
        // 0.14.56 몸 낮추기 더하기 (먹기·마시기·냄새 맡기 — 모든 종 한 규칙). 귀·꼬리·턱은 하던 동작 그대로
        if crouch > 1e-3, let lo = lowPose {
            p.root += (lo.root - p.root) * crouch
            for j in 0..<J.count where j < J.jaw || j >= J.FL0 { p.q[j] = Q.nlerp(p.q[j], lo.q[j], crouch) }
        }
        // 고개 숙이기 더하기 (먹기·물기에서 입을 그릇·물건 높이에 맞춤 — Dog 가 조절)
        if abs(dip) > 1e-3 {
            p.q[J.neck] = p.q[J.neck] * Q.rx(dip * 0.55)
            p.q[J.head] = p.q[J.head] * Q.rx(dip * 0.45)
        }
        jawNow += (jawOpen - jawNow) * min(1, dt * 12)
        if jawNow > 1e-3 { p.q[J.jaw] = p.q[J.jaw] * Q.rx(jawNow) }
        sitLean(&p, dt)
        // 땅에 맞춤 (뛰는 동작은 그대로) — 0.14.32: 꼬리는 맞춤에서 빠지고, 바닥 밑으로 가면 바닥을 따라 눕힘 (DogData.tailRest)
        let (R, T, S) = D.fkAll(p, growth)
        if !airborne {
            // 0.14.37 (형선님 12/22 4번 '닥스가 앉기·눕기·걷기 말고 다른 걸 할 때 약간 공중에 뜸 — 근본적으로'): 선 자세에서 네 발이 몸을 받치고
            // 있으면(발이 몸통보다 낮음) 몸 높이는 발바닥·몸통으로만 정함. 전엔 머리·턱 점도 같이 봐, 먹기·줍기·킁킁처럼 고개를 숙이는(Dog 의 dip
            // 더하기) 동안 다리가 짧은 종(닥스·아기)의 머리·턱이 바닥 밑으로 가면 그만큼 몸 전체를 들어 올려 네 발이 떴음(줍기 1.9~2.6cm,
            // 입을 갈라 벌린 턱이 더 내려가 더 잦아질 뻔). 이제 머리가 바닥 밑이면 몸 대신 목을 그만큼 들어 머리를 바닥 위에 둠.
            // 누운 자세·구르기(발이 몸통보다 위)는 전처럼 몸·머리 모두로 (등·머리가 바닥에 얹힘)
            var lp = D.lowestParts(R, T, S)
            let standingNow = (posture == "stand" || posture == "newborn") && lp.paw <= lp.trunk + 0.01
            var want: Float
            if standingNow {
                want = -min(lp.paw, lp.trunk)
                var it = 0
                while it < 3, lp.headV >= 0, -(lp.head + want) > 0.002 {        // 머리 점이 바닥 밑으로 들어간 깊이 (성견 단위)
                    let deficit = -(lp.head + want)
                    let hp = D.pos[lp.headV] - D.restAll[J.neck]
                    let arm = max(0.03, (hp.z * hp.z + hp.y * hp.y).squareRoot())
                    p.q[J.neck] = p.q[J.neck] * Q.rx(-min(0.6, deficit / arm * 1.15))
                    let f = D.fkAll(p, growth)
                    lp = D.lowestParts(f.R, f.T, f.S)
                    it += 1
                }
            } else {
                want = -min(lp.paw, min(lp.trunk, lp.head))
            }
            lift += (want - lift) * min(1, dt * 14)
        }
        restPaws(&p, dt)
        D.tailRest(&p, growth, lift: lift)
        pose = p
        var job = SkinJob()
        job.pose = p
        job.growth = growth
        job.lift = lift
        job.eyeOpen = Float(min(1, max(0, (age - 10) / 4)))
        return job
    }

    /// 0.14.40b 엎드린 발을 바닥에 (형선님 12/23 383 '닥스가 그냥 앉아/엎드려 있는데 앞뒤가 뜸'): 엎드림·쉬기·스플롯 동작은 다 큰 몸에 맞춰
    /// 접은 발끝을 바닥 근처에 두는데, 어린 몸은 몸통이 다리보다 크게 자라 있어(아기 비율) 몸통을 바닥에 얹으면 접은 발이 바닥 위 1~2cm 에 떴음
    /// (닥스 45일 앞발 1.7cm — 털이 짧아 그대로 보임). 엎드려 가만있을 때 바닥 위 4cm 안에 뜬 발은 다리를 펴 바닥에 닿게 (FootLock 두 마디 IK)
    private var pawDrop = [Float](repeating: 0, count: 4)
    private static let lyingPostures: Set<String> = ["down", "rest", "sploot", "sit"]

    /// 0.14.40c 어린 몸 앉기 (형선님 12/23 387 폰 카드 스크린샷 — 닥스가 앞발을 든 채 앉아 있고 비전도 같음): 앉기 동작은 다 큰 몸 비율로 몸을
    /// 세우는데(닥스 24°), 어린 몸은 몸통에 비해 다리가 짧아 엉덩이를 바닥에 두면 곧게 편 앞발이 닿지 못하고 바닥 위에 떴음
    /// (닥스 21일 4.2cm·30일 3.7cm·60일 2.2cm·90일 1.4cm, 샴·벵갈 21일 2.4~2.8cm·45일 0.6~1.0cm, 페르시안 21일 1.5cm). 다리를 이미 다 펴
    /// 발을 끌어내릴 수 없으니, 앉은 채 앞발이 뜨면 몸을 엉덩이 둘레로 앞으로 숙여(가슴을 낮춰) 앞발이 바닥에 닿게 — 실제 다리 짧은 강아지가 앉는 모습.
    /// 다 큰 몸은 원래 닿아 있어 0°. 종마다 따로 적은 값 없음 (tools/sitlean 셈과 같음: 닥스 30일 11.6°, 90일 4.6°)
    private var sitTilt: Float = 0, sitWant: Float = 0, sitAcc: Float = 1
    private func sitLean(_ p: inout Pose, _ dt: Float) {
        let on = !airborne && !inTransition && !oneShot && posture == "sit" && cur.name == "sit"
        sitAcc += dt
        if on && sitAcc > 0.5 {
            sitAcc = 0
            var q = p, tot: Float = 0
            for _ in 0..<4 {
                let (R, T, S) = D.fkAll(q, growth)
                let lp = D.lowestParts(R, T, S)
                let fit = -min(lp.paw, min(lp.trunk, lp.head))
                var h: Float = 9, pz: Float = 0
                for k in 0..<2 {
                    let j = J.paws[k]
                    let pw = T[j] + R[j] * (D.pawFront * S[j])
                    if pw.y + fit < h { h = pw.y + fit; pz = pw.z }
                }
                if h < 0.002 { break }
                let dist = max(0.03, abs(pz - T[J.HL0].z))
                let d = atan2(h, dist) * 1.05
                tot += d
                q.q[J.root] = q.q[J.root] * Q.rx(d)
            }
            sitWant = min(0.35, tot)
        } else if !on { sitWant = 0; sitAcc = 1 }
        sitTilt += (sitWant - sitTilt) * min(1, dt * 5)
        if sitTilt > 1e-4 { p.q[J.root] = p.q[J.root] * Q.rx(sitTilt) }
    }
    private func restPaws(_ p: inout Pose, _ dt: Float) {
        // 0.14.40c 앉기도 (닥스 앉기 뒷발이 바닥 위 1~2cm). 자세 동작 그 자체일 때만 — 앉은 채 발을 드는 동작(세수·긁기·손)은 건드리지 않음
        // 0.15.1 엎드려 자기(sleep_rest)도: 쉬기와 같은 몸인데 이름이 달라 빠져, 자는 동안만 발이 바닥에서 떠 있었음
        // (붙드는 동작 hold 라 oneShot 이 켜져 있음)
        let napping: Bool = posture == "rest" && cur.name == "sleep_rest"
        let settledDown: Bool = !oneShot && cur.name == posture && DogAnimator.lyingPostures.contains(posture)
        let on = !airborne && !inTransition && (settledDown || napping)
        if !on && pawDrop.allSatisfy({ abs($0) < 1e-4 }) { return }
        let (R, T, S) = D.fkAll(p, growth)
        var offs = [SIMD3<Float>](repeating: .zero, count: 4), tips = offs
        for (k, j) in J.paws.enumerated() {
            let pw = T[j] + R[j] * ((k < 2 ? D.pawFront : D.pawHind) * S[j])
            tips[k] = pw - T[j]
            // 0.14.49 뼈 한 점이 아니라 발에서 가장 낮은 살(발가락 밑·손목 뒤)로 — 떠 있으면 내리고, 바닥 밑이면(몸 비율이 다른 어린 몸) 올림
            let h = D.footLow(k, R, T, S) + lift
            let want: Float = on && abs(h) > 0.0015 && abs(h) < 0.04 ? -h : 0
            pawDrop[k] += (want - pawDrop[k]) * min(1, dt * 6)
            offs[k] = SIMD3<Float>(0, pawDrop[k], 0)
        }
        if offs.allSatisfy({ simd_length($0) < 1e-5 }) { return }
        _ = FootLock.solve(&p.q, parent: D.parent, T: T, starts: [J.FL0, J.FR0, J.HL0, J.HR0], offs: offs, tips: tips)
    }

    /// 늘 얹는 것: 숨·깜빡임·꼬리·귀·바라보기·입·작은 흔들림
    /// 목·머리 안전장치 (0.10.6): 몸 동작 + 머리 겹치기 + 바라보기 + 목소리가 한꺼번에 더해져도
    /// ① 목·머리가 몸 동작에 든 각도(또는 목 0.9·머리 0.8 라디안)보다 더 꺾이지 않고
    /// ② 초당 7 라디안보다 빠르게 돌지 않게 (몸 털기·머리 털기·재채기처럼 원래 빠른 동작은 그대로)
    private var prevNeck = Q.id, prevHead = Q.id, prevOK = false
    private func guardHead(_ p: inout Pose, base: Pose, _ dt: Float) {
        func ang(_ q: simd_quatf) -> Float { 2 * acos(min(1, abs(q.real))) }
        func cap(_ q: simd_quatf, _ m: Float) -> simd_quatf {
            let a = ang(q)
            guard a > m, a > 1e-4 else { return q }
            return Q.nlerp(Q.id, q, m / a)
        }
        p.q[J.neck] = cap(p.q[J.neck], max(0.9, ang(base.q[J.neck]) + 0.05))
        p.q[J.head] = cap(p.q[J.head], max(0.8, ang(base.q[J.head]) + 0.05))
        // 0.10.14: 털기·머리 털기·재채기도 예외 없이 — 초당 8번 머리 털기가 화면 그리는 빠르기와 맞물려 머리가 빙글빙글 도는 것처럼
        // 보였음 (동작 자체도 초당 3.5~4번으로 낮춤). 이 한도 안이면 어떤 동작이 겹쳐도 그렇게 보이지 않음
        if prevOK && dt > 0 {
            let lim: Float = 7 * dt
            for (j, prev) in [(J.neck, prevNeck), (J.head, prevHead)] {
                let d = ang(prev.inverse * p.q[j])
                if d > lim { p.q[j] = Q.nlerp(prev, p.q[j], lim / d) }
            }
        }
        prevNeck = p.q[J.neck]; prevHead = p.q[J.head]; prevOK = true
    }

    /// 몸통 안전장치 (0.10.7): 몸·허리·가슴이 초당 6 라디안보다 빠르게 돌지 않게.
    /// 동작 156개 가운데 이보다 빠른 것은 구르기·제자리 돌기·덮치기·뒤돌기뿐(그대로 둠, 털기는 0.10.14 부터 한도 안) —
    /// 그 밖에 이보다 빠르면 서로 다른 자세 사이를 갑자기 섞은 것(누운 자세 → 걸음 등)이라 천천히 이어 줌
    private var prevBody = [simd_quatf](repeating: Q.id, count: 3), prevBodyOK = false
    private func guardBody(_ p: inout Pose, _ dt: Float) {
        let n = cur.name
        let fast = n == "roll_over" || n.hasPrefix("spin") || n == "pounce" || n.hasPrefix("turn_") || n == "tumble" || n == "startle" || cur.tag == "jump" || n.hasPrefix("held")
        let js = [J.root, J.spine, J.chest]
        if prevBodyOK && !fast && dt > 0 {
            let lim: Float = 6 * dt
            for (k, j) in js.enumerated() {
                let q = prevBody[k].inverse * p.q[j]
                let d = 2 * acos(min(1, abs(q.real)))
                if d > lim { p.q[j] = Q.nlerp(prevBody[k], p.q[j], lim / d) }
            }
        }
        for (k, j) in js.enumerated() { prevBody[k] = p.q[j] }
        prevBodyOK = true
    }

    /// 고양이 꼬리: 세우기(반가움) · 휘젓기(노림·언짢음) · 끝 까딱(편함). 서 있거나 걸을 때만 세움 (누운 자세에서 세우면 바닥·몸을 뚫음)
    private func catTail(_ p: inout Pose, _ dt: Float, old: Float) {
        let upright = (posture == "stand" && !inTransition) || gait != nil
        let wantUp = asleep || !upright ? 0 : min(1, tailUp) * (1 - 0.4 * old)
        tailUpS += (wantUp - tailUpS) * min(1, dt * 3)
        if tailUpS > 0.005 {
            let u = tailUpS
            p.q[J.tail1] = p.q[J.tail1] * Q.rx(1.45 * u)
            p.q[J.tail2] = p.q[J.tail2] * Q.rx(0.25 * u)
            p.q[J.tail3] = p.q[J.tail3] * Q.rx(-0.15 * u)
            p.q[J.tail4] = p.q[J.tail4] * Q.rx(-0.55 * u)          // 끝은 앞으로 살짝 굽음 (물음표 꼬리)
        }
        let wantS = asleep ? 0 : min(1, swish)
        swishS += (wantS - swishS) * min(1, dt * 2.5)
        // 휘젓기는 초당 0.8번 (큰 각도라 느리게 — 빠른 흔들기는 화면에서 도는 것처럼 보임), 편할 땐 끝만 0.35번
        let f: Float = swishS > 0.05 ? 0.8 : 0.35
        swishPh += dt * f * 2 * .pi
        let calm: Float = asleep ? 0 : 0.12
        let amp = max(calm, swishS)
        let wk: [Float] = swishS > 0.05 ? [0.10, 0.22, 0.30, 0.38] : [0, 0, 0.25, 0.5]
        for (k, j) in [J.tail1, J.tail2, J.tail3, J.tail4].enumerated() {
            let w: Float = amp * wk[k] * sin(swishPh - Float(k) * 0.6)
            p.q[j] = p.q[j] * Q.ry(w)
        }
    }

    private func extras(_ p: inout Pose, _ dt: Float) {
        // 숨 (잠들면 느리고 깊게)
        let br = asleep ? breathRate * 0.55 : breathRate
        breathPh += dt * br * 2 * .pi
        let b = sin(breathPh)
        p.sq = b * (asleep ? 1.0 : 0.55)
        p.belly = sin(breathPh - 0.9) * (asleep ? 1.0 : 0.55)          // 0.14.87 가슴이 먼저, 배가 뒤따라 부풂
        p.q[J.chest] = p.q[J.chest] * Q.rx(-0.012 * b)
        // 눈 깜빡임
        if !asleep {
            blinkT -= dt
            if blinkT <= 0 { blinkT = Float.random(in: 1.8...6.5, using: &Rng.g); blink = 0.16 }
            if blink > 0 { blink -= dt; p.lid = max(p.lid, sin(.pi * (1 - blink / 0.16))) }
        } else { p.lid = 1 }
        // 꼬리: 나이 자세(갓난 강아지는 곧게) + 흔들기
        let a = Float(age)
        let cat = D.kind == .cat
        let young = Q.interp(a, [0, 21, 90], [1, 0.6, 0])
        if young > 0 {
            // 고양이 꼬리는 원래 아래로 내려 있어 조금만 (강아지처럼 많이 내리면 바닥을 뚫음)
            p.q[J.tail1] = p.q[J.tail1] * Q.rx((cat ? -0.25 : -0.9) * young)
            for j in [J.tail2, J.tail3, J.tail4] { p.q[j] = p.q[j] * Q.rx((cat ? -0.1 : -0.35) * young) }
        }
        // 나이 듦: 고개·꼬리가 처지고 몸이 조금 낮아지고 눈꺼풀이 무거움 (노견이 젊은 개와 똑같아 보였음)
        let old = Growth.old(a, D.kind)
        if old > 0.01 {
            p.q[J.neck] = p.q[J.neck] * Q.rx(0.16 * old)
            p.q[J.head] = p.q[J.head] * Q.rx(0.06 * old)
            p.q[J.tail1] = p.q[J.tail1] * Q.rx(-0.5 * old)
            p.q[J.spine] = p.q[J.spine] * Q.rx(-0.04 * old)
            p.root.y -= 0.006 * old
            if !asleep { p.lid = max(p.lid, 0.22 * old) }
        }
        if cat { catTail(&p, dt, old: old) }
        let amp = cat ? 0 : min(1.4, p.wag * wagBoost) * (a < 14 ? 0 : (a < 21 ? 0.4 : 1)) * (1 - 0.45 * old)
        if amp > 0.02 && !asleep {
            wagPh += dt * (3.2 + 2.6 * min(1.2, amp)) * 2 * .pi
            let x = SIMD3<Float>(1, 0, 0)
            let wk: [Float] = [0.42, 0.22, 0.18, 0.14]
            for (k, j) in [J.tail1, J.tail2, J.tail3, J.tail4].enumerated() {
                let nextRest: SIMD3<Float> = j == J.tail4 ? SIMD3<Float>(0, -0.006, 0.038) : D.rest[j + 1] - D.rest[j]
                let dir = p.q[j].act(simd_normalize(nextRest))
                var ax = simd_cross(dir, x)
                let l = simd_length(ax)
                if l < 1e-4 { continue }
                ax /= l
                let ph: Float = wagPh - Float(k) * 0.55
                let w: Float = amp * wk[k] * sin(ph)
                p.q[j] = simd_quatf(angle: w, axis: ax) * p.q[j]
            }
            // 엉덩이도 살짝 — 0.13.77: 뿌리(몸 전체)를 돌리던 것을 엉덩이만(뿌리 + 등 반대로): 뿌리 돌림은 머리까지 통째로 초당 6번 흔들어,
            // 늘 꼬리를 세게 흔드는 코카(wagBoost 0.8~)는 서 있거나 앉아 있을 때 몸·머리가 쉬지 않고 떨려 정신없어 보였음.
            // 앉거나 엎드려 엉덩이가 바닥에 닿아 있으면 안 흔듦. 세기는 꼬리 흔들기 세기의 절반 쪽으로(코카 몸이 커 같은 각도도 크게 보임)
            let seated = posture == "sit" || posture == "down" || posture == "rest" || posture == "beg" || posture == "sploot"
            if !seated {
                let hip: Float = 0.02 * min(1, amp * 0.7) * sin(wagPh + 2.6)
                p.q[J.root] = p.q[J.root] * Q.ry(hip)
                p.q[J.spine] = Q.ry(-hip) * p.q[J.spine]
            }
        }
        // 바라보기 (목·머리에 나눠)
        // 0.10.6: 쓰다듬는 손처럼 바라볼 곳이 머리에 거의 붙어 있으면 방향(atan2)이 손 떨림마다 좌우·앞뒤로 뒤집혀
        // 목이 무섭게 빠르게 휙휙 돌았음 → 가까울수록·등 뒤일수록 덜 보고(부드럽게 0으로), 고개 돌리는 빠르기에 한도.
        // 옆으로·배를 보이고 누운 자세는 머리가 바닥에 있어 바라보지 않음
        var want = SIMD2<Float>(0, 0)
        let lying = cur.name.hasPrefix("belly") || cur.name.hasPrefix("side") || cur.name.hasPrefix("sleep") || cur.name == "pet_side" || cur.name == "curl"
        if let t = look, lookOn > 0, !asleep, !lying {
            let h = D.rest[J.head] + SIMD3<Float>(0, p.root.y, 0)
            let d = t - h
            let hz = max(1e-3, (d.x * d.x + d.z * d.z).squareRoot())
            let rawYaw = atan2(d.x, d.z)
            let nearW = Q.ss(max(0, min(1, (simd_length(d) - 0.12) / 0.18)))       // 12cm 안: 안 봄, 30cm 밖: 다 봄
            let backW = Q.ss(max(0, min(1, (2.3 - abs(rawYaw)) / 0.8)))            // 등 뒤(130° 넘음): 안 봄
            let w = lookOn * nearW * backW
            let yaw: Float = max(-1.2, min(1.2, rawYaw))
            let pit: Float = max(-0.75, min(0.6, -atan2(d.y, hz)))
            want = SIMD2<Float>(yaw * w, pit * w)
        }
        let step = (want - lookYP) * min(1, dt * 6)
        let maxStep = 3.0 * dt                                                        // 고개 돌리기 초당 3 라디안까지
        lookYP += simd_clamp(step, SIMD2<Float>(repeating: -maxStep), SIMD2<Float>(repeating: maxStep))
        if abs(lookYP.x) > 0.005 || abs(lookYP.y) > 0.005 {
            p.q[J.neck] = p.q[J.neck] * Q.ry(lookYP.x * 0.45) * Q.rx(lookYP.y * 0.45)
            p.q[J.head] = p.q[J.head] * Q.ry(lookYP.x * 0.55) * Q.rx(lookYP.y * 0.55)
        }
        // 가만있지 않는 작은 움직임 (깨어 있을 때)
        if !asleep {
            noisePh += dt
            let n1: Float = sin(noisePh * 0.7) * sin(noisePh * 0.23 + 1.3)
            let n2: Float = sin(noisePh * 0.51 + 2) * sin(noisePh * 0.17)
            p.q[J.head] = p.q[J.head] * Q.ry(0.035 * n1) * Q.rx(0.02 * n2)
            p.q[J.spine] = p.q[J.spine] * Q.ry(0.01 * n2)
        }
        // 귀: 머리 움직임에 뒤따라 출렁임
        let hv = SIMD2<Float>(lookYP.x, p.q[J.head].vector.z * 2)
        let acc: SIMD2<Float> = (hv - earX) / max(dt, 1e-3)
        earX = hv
        let push: SIMD2<Float> = acc * (-0.02) - earV * 9
        earV += push * dt
        earV = simd_clamp(earV, SIMD2<Float>(repeating: -0.5), SIMD2<Float>(repeating: 0.5))
        if D.look == "cocker" {
            // 0.13.58 코카 귀 (크고 무거운 늘어진 귀): 동작이 정한 귀 돌림은 40% 만 (귀가 길이 따라 휘게 바꾼 뒤로 같은 돌림이 훨씬 크게 보여
            // 양쪽이 늘 바깥으로 90° 가깝게 휘었음) + 귀마다 따로 흔들리는 무게추(왼·오른 고유 진동이 달라 같이도·따로도 움직임).
            // 고개를 돌리면 도는 쪽 귀는 안쪽으로·반대쪽은 바깥으로 처지고, 위아래로 흔들면 둘 다 살짝 펄럭 — 바깥으로는 25°, 안으로는 15° 까지
            for j in [J.earL, J.earR] { p.q[j] = simd_slerp(simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), p.q[j], 0.4) }
            let yawRate = acc.x, nod = acc.y
            for k in 0..<2 {
                let side: Float = k == 0 ? 1 : -1
                let w0: Float = k == 0 ? 7.2 : 8.6                                   // 귀마다 다른 고유 진동 (라디안/초)
                // 몸을 돌리거나 고개를 돌리면 원심력으로 바깥 귀는 벌어지고 안쪽 귀는 몸에 붙음, 걸음마다 아래위로 출렁(빠를수록 크게)
                let turn = max(-3, min(3, turnRate)) * 0.1 + yawRate * 0.012
                let stepB: Float = gait == nil ? 0 : min(1, speed / max(0.05, growth.g)) * 0.09 * abs(sin(curT / max(0.05, cur.dur) * 2 * .pi + Float(k) * 0.9))
                let drive = -turn * side + abs(nod) * 0.006 + stepB + 0.03 * sin(noisePh * (k == 0 ? 0.53 : 0.71) + Float(k) * 2)
                earA[k] += earW[k] * dt
                earW[k] += (drive * w0 * w0 - earA[k] * w0 * w0 - earW[k] * 2 * 0.35 * w0) * dt
                earA[k] = max(-0.26, min(0.44, earA[k]))
                let j = k == 0 ? J.earL : J.earR
                p.q[j] = p.q[j] * Q.rz(side * earA[k]) * Q.rx(earA[k] * 0.25 * side)
            }
        } else {
            // 고양이 귀는 서 있어 출렁이지 않음 — 아주 조금만
            let ek: Float = cat ? 0.12 : 1
            let flap: Float = abs(earV.y) * 0.4 * ek
            let outL: Float = (max(0, earV.x) * 0.8) * ek + flap
            let outR: Float = (min(0, earV.x) * 0.8) * ek - flap
            let back: Float = earV.x * 0.3 * ek
            p.q[J.earL] = p.q[J.earL] * Q.rz(outL) * Q.rx(back)
            p.q[J.earR] = p.q[J.earR] * Q.rz(outR) * Q.rx(-back)
        }
        // 0.13.64: 강아지는 빨리 달릴 때(종종걸음·뛰기) 입을 살짝 벌리고 헐떡이듯 — 늘 다물고 달렸음
        if !cat, let gn = gait, gn == "run" || gn == "trot" || gn == "gallop", voiceT < 0 {
            let k: Float = gn == "trot" ? 0.6 : 1
            p.q[J.jaw] = p.q[J.jaw] * Q.rx(k * (0.14 + 0.05 * sin(noisePh * 9)))
        }
        // 소리에 맞춘 입
        if voiceT >= 0 {
            let i = Int(voiceT * 60 * voiceRate)
            if i < voice.count {
                let e = voice[i]
                // 0.13.64: 입을 더 크게 (24° → 짖을 땐 32° 남짓) — 털에 가려 입을 벌리는지 거의 안 보였음
                p.q[J.jaw] = p.q[J.jaw] * Q.rx(0.7 * min(1, e * 1.5).squareRoot())      // 0.14.36: 0.56 → 0.7 (하품 0.85 에 가깝게 — 형선님 12/21 7번)
                p.q[J.head] = p.q[J.head] * Q.rx(-0.06 * e)
                voiceT += dt
            } else { voiceT = -1 }
        }
    }
}
