import Foundation
import SwiftUI
import RealityKit
import ARKit
import simd
import QuartzCore

/// 함께하는 공간 (현실이 보이는 섞인 몰입 공간): 공간 인식 + 팸들(입양한 팸 모두, 0.11.0) + 물건 + 손
/// 가족(Family: 팸들 + 살림)은 여는 동안 여기서만 고치고, 0.5초마다 메인 창에 알림·15초마다 저장
@MainActor @Observable
final class PlaySession {
    @ObservationIgnored let root = Entity()
    @ObservationIgnored let room = Room()
    @ObservationIgnored var dogs: [Dog] = []
    @ObservationIgnored var props: [Prop] = []
    @ObservationIgnored var fam = Family()
    /// 가족 살림 (포인트·보관함·꺼내 둔 물건·똥·패드)
    var home: Household {
        get { fam.home }
        set { fam.home = newValue }
    }
    @ObservationIgnored var now: Double = 0
    @ObservationIgnored var hour: Double = 12
    @ObservationIgnored var userPos = SIMD3<Float>(0, 1.4, 0)
    @ObservationIgnored var userFwd = SIMD3<Float>(0, 0, -1)
    @ObservationIgnored var updateSub: EventSubscription?
    @ObservationIgnored private var headOK = false

    // 화면에 보이는 것
    var cardOn = false
    var toastText: String?
    var shown = Family()
    var cardPid = ""                    // 카드에 보이는 팸 (탭한 팸)
    var walkPid: String?                // 산책 중인 팸 (줄을 맨 팸)
    /// 줄이 다 풀리는 길이 (0.13.8) · 지금 다 풀려 팽팽한지 · 마지막으로 손으로 홱 당긴 때 · 줄 손잡이 자리(지금 좌표, 없으면 nil)
    let leashMax: Float = 2.6
    @ObservationIgnored var leashTaut = false
    @ObservationIgnored var leashJerkAt: Double = -9
    @ObservationIgnored var leashTip: SIMD3<Float>?
    var walking: Bool { walkPid != nil }
    /// 탐험 중인 고양이 (0.13.40 — 온실 정원, 줄 없음)
    var explorePid: String?
    var exploreNote: String?
    /// 가상 세계에 데려간 팸 (산책 또는 탐험) — 이 팸만 보이고 움직임
    var outPid: String? { walkPid ?? explorePid }
    var loading = true
    var canRehome = false                // 지난 자리를 못 찾을 때: '여기에 새로 자리 잡기' 단추
    var holding = false                 // 안고 있는 동안: 손이 강아지를 가리지 않게

    @ObservationIgnored private var card: Entity?
    @ObservationIgnored private var toastE: Entity?
    @ObservationIgnored private var toastGoal: (at: SIMD3<Float>, look: SIMD3<Float>)?
    @ObservationIgnored var userLook = SIMD3<Float>(0, 0, -1)          // 머리가 보는 쪽 (위아래 포함)
    /// 사람이 걷는 빠르기 (0.14.85 — 팸이 걸으며 앞을 볼 때 씀). 고개만 움직인 것은 0
    @ObservationIgnored private(set) var userVel = SIMD2<Float>(0, 0)
    @ObservationIgnored private var userVelRaw = SIMD2<Float>(0, 0)
    @ObservationIgnored private var userVelAt = SIMD2<Float>(9e9, 9e9)
    private func trackUser(_ dt: Float) {
        let u = SIMD2<Float>(userPos.x, userPos.z)
        defer { userVelAt = u }
        guard dt > 1e-4, simd_distance(u, userVelAt) < 0.3 else { userVelRaw = .zero; userVel = .zero; return }
        userVelRaw += ((u - userVelAt) / dt - userVelRaw) * min(1, 3 * dt)
        let l = simd_length(userVelRaw)
        userVel = userMode == 0 && l > 0.2 ? userVelRaw * min(1, 1.5 / l) : .zero
    }
    /// 내 몸이 차지한 바닥 (0.12.8): 캡슐(선분 + 반지름) 몇 개 — updateBody
    @ObservationIgnored private(set) var userCaps: [(a: SIMD2<Float>, b: SIMD2<Float>, r: Float)] = []
    /// 0 서 있음 · 1 의자·소파에 앉음 · 2 바닥에 앉음 (그 자세가 4초 넘게 이어져야 바뀜)
    @ObservationIgnored private(set) var userMode = 0
    @ObservationIgnored private(set) var userModeAt: Double = 0       // 지금 자세가 된 때
    @ObservationIgnored private var bodyYaw: Float = 0
    @ObservationIgnored private var hipXZ = SIMD2<Float>(0, 0)
    @ObservationIgnored private var shiftT: Float = 0
    @ObservationIgnored private var modeCand = 0
    @ObservationIgnored private var modeCandT: Float = 0
    @ObservationIgnored private var bodyInit = false
    @ObservationIgnored private var cardUntil: Double = 0
    @ObservationIgnored private var toastUntil: Double = 0
    @ObservationIgnored private var publishAt: Double = 0
    @ObservationIgnored private var saveAt: Double = 0
    /// 0.14.45 자리 잡은 곳들 (FamCore Places — 곳마다 집 고정점·물건 고정점·자리·꺼내 둔 물건 한 벌). homeId 는 이번에 쓰는 곳
    @ObservationIgnored private var places = FamPlaces()
    @ObservationIgnored private var placeM: [UUID: simd_float4x4] = [:]          // 지금 보이는(추적되는) 곳들의 집 고정점
    @ObservationIgnored private var placeFirst: [UUID: Double] = [:]
    @ObservationIgnored private var placeMoved: [UUID: Double] = [:]
    @ObservationIgnored private var mergeAt: Double = 0
    @ObservationIgnored private var homeId: UUID?
    @ObservationIgnored private var homeM: simd_float4x4?
    @ObservationIgnored private var homeWaitUntil: Double = 0
    @ObservationIgnored private var homeNew = false
    // 0.10.0 자리: 고정점은 처음 알려 준 자리 그대로가 아니라, 비전프로가 방을 다시 알아보며 고쳐 주는 자리를 끝까지 따라감
    @ObservationIgnored private var homeApplied: simd_float4x4?           // 지금 물건들이 놓인 기준이 된 집 고정점
    @ObservationIgnored private var homeFirstAt: Double = 0
    @ObservationIgnored private var homeMovedAt: Double = 0
    @ObservationIgnored private var propAnchor: [String: UUID] = [:]      // 바닥 물건(담요·그릇·방석·패드·계단)마다 자기 고정점
    @ObservationIgnored private var anchorM: [UUID: simd_float4x4] = [:]
    @ObservationIgnored private var anchorApplied: [UUID: simd_float4x4] = [:]
    @ObservationIgnored private var adding = 0
    @ObservationIgnored private var beatAt: Double = 0
    @ObservationIgnored private var tools = ToolWork()
    @ObservationIgnored let ear = VoiceEar()                    // 사람 목소리 (말로 부르기·시키기)
    @ObservationIgnored private var homeLost = false             // 아는 곳의 집 고정점이 하나도 기기에 없음 → 기다리지 않고 '새로 자리 잡기'를 보여 줌
    @ObservationIgnored private var spawned = false { didSet { if spawned && !oldValue { spawnedAt = CACurrentMediaTime() } } }
    @ObservationIgnored private var spawnedAt: Double = 0
    /// 고정점 고침을 따를지 (0.13.60): 켠 뒤 25초 안(저장한 자리를 집 고정점 어림으로 처음 놓은 뒤 방을 알아보며 고침이 오는 동안)엔 1.5cm·0.7° 넘으면 따름.
    /// 그 뒤엔 30cm·14° 넘는 큰 고침(추적을 잃었다 다시 찾음)만 따르고, 작은 고침은 '지금 고정점 어림'으로 받아들이기만 함 — 그 뒤의 팸·장난감·물건은
    /// 실제 방(스캔 그물·가구 면)에 맞춰 놓여 있으므로, 고정점 어림이 고쳐졌다고 옮기면 오히려 실제 방에서 어긋남.
    /// 0.13.55~59 는 1.5cm(0.13.59 는 5cm) 넘는 고침마다 팸·장난감을 통째로 옮겨: 고개를 돌릴 때 물건이 살짝 따라왔고(어지러움),
    /// 집 고정점에서 먼 팸은 0.7~2.3° 회전 고침에도 수~십수 cm 옮겨져 소파·탁자 위에서 갑자기 면 밖으로 밀려 떨어졌음(가구에 묻히거나 공중에 뜸)
    private func follows(_ d: simd_float4x4) -> Bool? {
        if CACurrentMediaTime() - spawnedAt < 25 { return PlaySession.moved(d, 0.015) ? true : nil }
        return PlaySession.moved(d, 0.3)
    }
    @ObservationIgnored private var makingHome = false
    @ObservationIgnored private var liveVerSeen = -1
    @ObservationIgnored private var held: [Prop?] = [nil, nil]
    /// 손에 든 장난감 바구니 안의 장난감과 바구니 기준 자리 (0.13.86): 바구니를 들면 함께 들림.
    /// 0.13.85 까지는 바구니만 손을 따라가고(물리 없이 옮겨져) 안의 장난감은 바닥이 뚫린 듯 그 자리에 떨어져 남았음
    @ObservationIgnored private var boxLoad: [Int: [(p: Prop, rel: simd_float4x4)]] = [:]
    @ObservationIgnored private var wasGrab = [false, false]
    @ObservationIgnored private var openN = [0, 0]
    @ObservationIgnored private var grabStart: [(at: Double, pos: SIMD3<Float>)] = [(0, .zero), (0, .zero)]
    @ObservationIgnored private var lastGrabAt: Double = 0
    @ObservationIgnored private var palmGap: Float = 1
    @ObservationIgnored private var clapAt: Double = 0
    @ObservationIgnored private var lastUser = SIMD3<Float>(0, 0, 0)
    @ObservationIgnored private var leash: Entity?                  // 산책 줄 묶음 (줄 마디·고리·걸쇠)
    // 산책 줄 (0.12.10): 점 24개를 이은 실제 줄처럼 (무게로 처지고 몸·바닥에 걸림)
    @ObservationIgnored private var rope: [SIMD3<Float>] = []
    @ObservationIgnored private var ropeOld: [SIMD3<Float>] = []
    @ObservationIgnored private var ropeLen: Float = 0
    @ObservationIgnored private var ropeSlackT: Float = 0
    @ObservationIgnored private var ropeLastD: Float = 0
    @ObservationIgnored private var ringPh: Float = .pi                // 고리 자리: 이름표(목 앞 아래)에서 잰 목걸이 둘레 각
    @ObservationIgnored private var ropeHand: SIMD3<Float>?
    @ObservationIgnored private var handleQ = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
    @ObservationIgnored private var handleE: Entity?
    @ObservationIgnored private var handleBtn: Entity?
    @ObservationIgnored private var leashHand: Int?
    @ObservationIgnored private var leashSwap: Float = 0
    @ObservationIgnored private var leashLost: Float = 0
    @ObservationIgnored private var ropeSegs: [ModelEntity] = []
    @ObservationIgnored private var ringE: ModelEntity?
    @ObservationIgnored private var hookE: ModelEntity?
    @ObservationIgnored private var foamBalls: [String: [ModelEntity]] = [:]
    @ObservationIgnored private var ended = false
    @ObservationIgnored private var hourAt: Double = -99
    @ObservationIgnored private var startAt: Double = 0
    @ObservationIgnored private var lastFloor: Float = -999
    @ObservationIgnored private var begun = false
    @ObservationIgnored private var lastHeard: (pid: String, at: Double)?

    // MARK: 팸 찾기
    func idx(_ pid: String) -> Int? { fam.pets.firstIndex { $0.id == pid } }
    /// 이 팸 몫으로 보이는 상태 (공용 살림 + 이 팸 물건) — 읽기용
    func view(_ pid: String) -> PetState? { fam.pet(pid).map { fam.view($0) } }
    func dog(_ pid: String) -> Dog? { dogs.first { $0.pid == pid } }
    func petKey(_ pid: String) -> String { fam.pet(pid)?.key ?? "" }
    /// 카드에 보이는 팸 (없으면 첫 팸)
    var cardPet: PetState? { fam.pet(cardPid) ?? fam.pets.first }
    /// 이 팸의 물건 (그릇·잠자리 등 따로 쓰는 것)
    func own(_ item: String, _ pid: String) -> Prop? { prop(Own.key(item, petKey(pid))) }
    /// 이 팸의 잠자리 (방석이 먼저, 없으면 담요·쿠션 매트)
    func bed(_ pid: String) -> Prop? {
        let pk = petKey(pid)
        return props.first { $0.owner == pk && $0.base == "bed" } ?? props.first { $0.owner == pk && $0.base == "blanket" }
    }
    /// 물건 주인 팸
    func ownerPet(_ p: Prop) -> PetState? { p.owner.flatMap { fam.petByKey($0) } }

    // MARK: 시작·끝
    func start() async {
        let model = AppModel.shared
        var f = model.family
        guard !f.pets.isEmpty else { return }
        AnomalyLog.shared.pending(f.catchUp(sitter: SitterBox.pending(f)), section: AnomalyLog.care)      // 0.14.32 펫시터 부탁도 그 때에 맞춰
        let t = Date().timeIntervalSince1970
        for i in f.pets.indices { f.pets[i].together = true; f.pets[i].lastSim = t; f.pets[i].poopDue = false }
        f.open = false                                       // 0.14.73: 이제부터는 함께 있음(together)이 알림을 멈춤
        fam = f
        shown = f
        cardPid = f.current?.id ?? ""
        begun = true
        model.session = self
        SoundBank.shared.preload()
        root.addChild(room.root)
        root.components.set(PhysicsSimulationComponent())      // 물리 기준을 공간 하나로 (중력 9.8m/s²)
        room.onAnchor = { [weak self] a, removed in self?.anchor(a, removed) }
        // 0.14.45: 자리 잡은 곳들. 어느 곳인지는 고정점이 보일 때 정함 (pickHome). 0.14.43 까지의 집 하나는 첫 장소로 옮겨 읽음
        places = PlaceStore.load(bag: placeBag(), layout: home.layout)
        PlaceStore.save(places)
        // 함께 있는 동안은 아이폰 알림을 멈추게 알림 (폰은 이 표시가 있는 동안 알림을 예약하지 않음)
        Store.save(family: fam, force: true)
        beatAt = CACurrentMediaTime() + 1200
        now = CACurrentMediaTime()
        if let note = await room.start() { toast(note) }
        ear.onWord = { [weak self] w, mixed in self?.heardWord(w, mixed: mixed) }
        mergeMisheard()
        hintWords()
        startEar()
        now = CACurrentMediaTime()
        startAt = now
        homeWaitUntil = now + 15
        // 지난 자리(공간 고정점)는 절대 저절로 바꾸지 않음. 찾을 때까지 기다리고, 15초가 지나면 '여기에 새로 자리 잡기'를 보여 줌.
        // (0.4~0.7: 몇 초 안에 못 찾으면 시선 앞에 새 자리를 만들어, 같은 자리에서 다시 켜도 점점 옆으로 밀리고 가구 밑에도 생겼음.
        //  0.6 의 allAnchors 확인은 방을 다시 알아보기 전엔 빈 목록이라 '없어짐'으로 잘못 판단해 매번 새 자리를 만들었음)
        if !places.list.isEmpty {
            let known = Set(places.list.map { $0.id })
            Task {
                // 방을 알아본 뒤(목록이 비어 있지 않음)에도 아는 곳이 하나도 없을 때만 '없어짐'
                guard let ids = await room.savedAnchorIds(), !ids.isEmpty, ids.isDisjoint(with: known) else { return }
                homeLost = true
            }
        }
        for p in fam.pets { makeBody(p) }
    }

    /// 팸 종류에 맞는 몸 (강아지·고양이 — 같은 Dog 엔진에 종류별 모델·행동, 0.12.0. 새 종류는 Kind 와 여기 한 갈래를 더함)
    @discardableResult
    private func makeBody(_ p: PetState) -> Bool {
        switch p.breed.kind {
        case .dog, .cat:
            guard let d = Dog(self, pid: p.id) else { toast("팸 모델을 읽지 못했어요"); return false }
            d.entity.isEnabled = false
            root.addChild(d.entity)
            dogs.append(d)
            return true
        }
    }

    /// 마이크 켜기 (0.12.2): 켜지 못하면 이유를 알리고 5초 뒤 다시 (허락 안 됨은 다시 묻지 않음)
    @ObservationIgnored private var earRetry = 0
    private func startEar() {
        Task {
            guard !ended, VoiceEar.enabled else { return }
            if let why = await ear.start() {
                // 0.13.26: 다시 켜 볼 수 있는 실패(시작 직후 오디오가 아직 준비 안 됨 등 — 대개 5초 뒤 켜짐)는 알리지 않고, 허락 안 됨이거나
                // 1분(12번) 넘게 못 켰을 때만 한 번 (함께하기를 시작하면 이 안내가 공간 안내와 연달아 떴음)
                let retry = why.contains("다시 켜")
                if !retry || earRetry == 11 { toast(retry ? "마이크를 켜지 못했어요 · 설정 › 목소리에서 확인" : why) }
                guard retry, earRetry < 12, !ended else { return }
                earRetry += 1
                try? await Task.sleep(for: .seconds(5))
                startEar()
            } else { earRetry = 0 }
        }
    }

    /// 설정의 '말 알아듣기'를 바꾸면 바로 켜고 끔 (0.12.1 까지는 다음에 함께하기를 열 때까지 그대로였음)
    func setVoice(_ on: Bool) {
        if on { earRetry = 0; startEar() } else { ear.stop() }
    }

    /// 말 알아듣기에 미리 알려 줄 말: 재주 말·모든 팸 이름·배운 말
    private func hintWords() {
        var ws = Dog.cueWords
        for p in fam.pets { ws.append(p.name); ws += Array(p.words.keys) }
        ear.hint(ws)
        ear.names = fam.pets.map { $0.name.lowercased().replacingOccurrences(of: " ", with: "") }
        var vocab = Dog.cueWords
        for p in fam.pets { for (w, m) in p.words where (m.values.max() ?? 0) >= 0.5 && !vocab.contains(w) { vocab.append(w) } }
        ear.vocab = vocab
    }

    /// 0.13.1: 인식기가 잘못 적은 채로 배운 말을 재주 말로 합침 ('기억' → '기어'): 재주 말과 자모 하나만 다른 같은 글자 수의 말
    func mergeMisheard() {
        for i in fam.pets.indices {
            var p = fam.pets[i]
            var changed = false
            for (w, m) in p.words where !Dog.cueWords.contains(w) {
                let c = VoiceEar.snap(w, Dog.cueWords)
                guard c != w else { continue }
                var into = p.words[c] ?? [:]
                for (k, v) in m { into[k] = max(into[k] ?? 0, v) }
                p.words[c] = into
                p.words[w] = nil
                changed = true
            }
            if changed { fam.pets[i] = p }
        }
    }

    /// 들은 말 → 팸에게 (0.12.1 원칙 — 설명서 '말로 부르기'와 같음):
    /// ① 이름이 들어 있으면 그 팸 (이름과 말을 붙여 말해도 나눔). 이름을 부른 뒤 5초 안에 한 말도 그 팸에게
    /// ② 이름이 없으면 내가 바라보는 팸(시선 20° 안·5m 안)이 그 말을 알면 그 팸
    /// ③ 그 밖엔 그 말을 아는 팸 모두
    /// 0.11.0~0.12.0: 이름+말을 붙여 적으면 말이 사라졌고, 자는 팸은 이름을 불러도 깨지 않았음
    /// 사람이 지금 말하는 중 (팸이 짖음을 참음)
    var userSpeaking: Bool { ear.speaking }

    /// 들은 말 기록 (0.13.69): 재주와 말을 짝지을 때 팸이 직접 받은 말뿐 아니라 이 기록도 봄 (다른 팸 이름을 불러 한 말은 그 팸 것만)
    @ObservationIgnored private(set) var heardLog: [(w: String, t: Double, to: String?)] = []
    private func heardWord(_ w: String, mixed: Bool) {
        // 앱 소리(짖음 등)와 섞여 들린 말은, 이름·재주 말·팸이 이미 아는 말이 아니면 버림 (0.12.7 — 짖는 소리 때문에 엉뚱한 말을 배웠음)
        if mixed {
            let named = fam.pets.contains { p in let n = p.name.lowercased().replacingOccurrences(of: " ", with: ""); return n.count >= 2 && (w.contains(n) || VoiceEar.callsName(w, n)) }
            if !named && !Dog.cueWords.contains(w) && !Recall.isCall(w) && !dogs.contains(where: { $0.knows(w) }) {
                noteVoice("'\(w)' · 앱 소리와 섞여 들려 버림 (이름·재주 말·아는 말이 아님)")
                return
            }
        }
        // 0.14.7: '이리와'(이름을 붙였든 아니든)는 재주 말이 아니라 부르기 — 한 팸이 듣고 확률로 옴 (callWord)
        if Recall.isCall(w) && callWord(w) { return }
        for p in fam.pets {
            let n = p.name.lowercased().replacingOccurrences(of: " ", with: "")
            let exact = w.contains(n)
            guard n.count >= 2 && (exact || VoiceEar.callsName(w, n)), let d = dog(p.id) else { continue }
            lastHeard = (p.id, now)
            logHeard(w, to: p.id)
            let h = d.hear(exact ? w : n)
            noteVoice("'\(w)'\(mixed ? "(소리 섞임)" : "") · 이름 → \(p.name): \(Dog.heardText(h))")
            return
        }
        var to: [Dog] = []
        var how = "모두"
        if let l = lastHeard, now - l.at < 5, let d = dog(l.pid) { to = [d]; lastHeard = (l.pid, now); how = "방금 부른 팸" }
        else if let d = gazedDog(), d.knows(w) { to = [d]; how = "바라본 팸" }
        else { to = dogs.filter { $0.entity.isEnabled } }
        // 0.12.3: 들은 말·한 재주 알림은 띄우지 않음 (마이크가 잘 듣는지는 설정 › 목소리의 '마이크'·'최근 들은 말'에서 봄)
        logHeard(w, to: to.count == 1 && lastHeard?.pid == to[0].pid ? to[0].pid : nil)
        var res: [String] = []
        for d in to {
            let h = d.hear(w)
            res.append("\(fam.pet(d.pid)?.name ?? "?") \(Dog.heardText(h))")
        }
        noteVoice("'\(w)'\(mixed ? "(소리 섞임)" : "") · \(how) → " + res.joined(separator: ", "))
    }
    /// 0.14.7 '이리와' 부르기: 이름을 부른 팸 → 방금(5초) 이름을 부른 팸 → 화면 가운데에 가장 가까운 팸, 하나만 들음.
    /// 방금(3.5초) 곁을 한 번 두드렸으면 툭툭 부르기로 (그 자리로). 손에 간식을 들고 재주를 가르치는 중인 팸엔 재주 말로 넘김 (false).
    /// 0.14.6 까지는 늘 재주 말로 넘겨, '이리와'를 배우지 않은 팸은 말만으로는 아무 반응이 없었음 (영상)
    @ObservationIgnored private var callAt: (pid: String, t: Double, named: Bool)?
    private func callWord(_ w: String) -> Bool {
        var target: Dog?
        var named = false
        for p in fam.pets {
            let n = p.name.lowercased().replacingOccurrences(of: " ", with: "")
            if n.count >= 2 && (w.contains(n) || VoiceEar.callsName(w, n)), let d = dog(p.id) { target = d; named = true; break }
        }
        if target == nil, let l = lastHeard, now - l.at < 5, let d = dog(l.pid) { target = d }
        if target == nil { target = centerDog() }
        guard let d = target else { return false }
        if d.holdingTreatNear { return false }
        lastHeard = (d.pid, now)
        logHeard(w, to: d.pid)
        noteVoice("'\(w)' · 부르기 → \(fam.pet(d.pid)?.name ?? "?")\(named ? " (이름)" : "") — 결과는 아래 '이리와' 줄")
        callAt = (d.pid, now, named)
        if let last = pats.last, now - last.t < 3.5, now > patNext {
            pats.removeAll()
            patNext = now + 3
            callAt = nil
            patSummon(d, at: last.p, named: named)
            return true
        }
        d.recall(named: named)
        return true
    }
    /// 화면(머리가 보는 쪽) 가운데에 가장 가까운 팸 (10m 안)
    private func centerDog() -> Dog? {
        var best: (Dog, Float)?
        for d in dogs where d.entity.isEnabled {
            let v = d.headWorld - userPos
            let l = simd_length(v)
            guard l > 0.05, l < 10 else { continue }
            let a = acos(max(-1, min(1, simd_dot(v / l, userLook))))
            if best == nil || a < best!.1 { best = (d, a) }
        }
        return best?.0
    }
    private func logHeard(_ w: String, to: String?) {
        heardLog.append((w, now, to))
        heardLog.removeAll { now - $0.t > 20 }
    }

    // MARK: 내 몸 (0.12.8 → 0.13.12 몸 어림 하나로)
    /// 비전프로는 몸·다리를 알아보지 못하고 스캔 그물에도 사람은 들어오지 않으므로, 뒤에서 늘 '대략의 내 몸'을 하나 가지고 있음.
    /// 정확할 필요는 없지만, 몸이 없는 것처럼 팸·장난감이 뚫고 지나가거나 다리 위에 놓은 팸이 바닥까지 떨어지지 않게:
    /// · 키: 서 있을 때 눈높이로 잼 (눈 ≈ 키의 93.5%) — 자세 판정(섬·의자·바닥)과 다리 길이·굵기를 키에 맞춤 (전엔 모두 고정값)
    /// · 자세: 섬(눈이 선 눈높이 83% 위) · 의자/소파 · 바닥에 앉음(64% 아래). 앉는 건 4초, 일어서는 건 0.5초 이어질 때
    /// · 의자·소파의 앉은 높이: 엉덩이 아래 스캔 면(소파·의자는 스캔됨)에서 잼 — 못 찾으면 눈높이로 어림
    /// · 몸 방향(다리가 뻗은 쪽): 앉는 순간의 방향에서 시작해 바로잡음 —
    ///   내가 몸 위에 팸을 내려놓은 자리(그쪽이 다리). 고개만 돌릴 땐 그대로
    ///   시작 방향(0.13.14): 앉기 시작한 순간의 '선 몸 방향' — 서서 앉으면 다리는 서 있던 몸 앞쪽으로 놓임. 0.13.13 까지는 앉음이 확정된 4초 뒤의
    ///   고개 방향을 써서, 그 사이 팸을 보고 있으면 다리가 팸 쪽으로 잡혔음
    /// · 엉덩이 자리: 숙이거나 손을 뻗어 머리가 움직여도 그대로, 자리를 옮겨 앉으면(머리가 45cm 넘게 2초) 다시 잡음
    /// 이 몸 하나를 길찾기(비켜 감)·장난감 튕김·무릎 자리·내려놓기(다리 위에 앉음)에 함께 씀
    @ObservationIgnored private var eyeStand: Float = 1.58
    @ObservationIgnored private var seatProbe: Float?
    @ObservationIgnored private var seatProbeAt: Double = 0
    /// 엉덩이 자리(머리 아래, 몸 뒤쪽 5~25cm) 둘레에 스캔된 앉는 면(바닥 위 28~85cm)이 있고, 그 면에서 눈까지가 앉은 눈높이 −30cm ~ +20cm 이면 그 높이
    private func seatUnder(_ head: SIMD2<Float>, _ hy: Float, _ fy: Float, eye: Float, sitEye: Float) -> Float? {
        let f = SIMD2<Float>(sin(hy), cos(hy)), sd = SIMD2<Float>(f.y, -f.x)
        var best: Float?
        // (자리마다 뒤·옆 거리 — 한 줄에 다 셈하면 느린 맥에서 컴파일러가 시간을 넘김, 0.14.51)
        let spots: [SIMD2<Float>] = [SIMD2<Float>(-0.05, 0), SIMD2<Float>(-0.18, 0), SIMD2<Float>(-0.12, 0.12), SIMD2<Float>(-0.12, -0.12), SIMD2<Float>(0.08, 0)]
        for o in spots {
            let q: SIMD2<Float> = head + f * o.x + sd * o.y
            guard let y = surfaceBelow(SIMD3<Float>(q.x, fy, q.y), from: fy + eye - 0.25, roomOnly: true) else { continue }
            let h = y - fy, up = eye - h
            if h > 0.28 && h < 0.85 && up > sitEye - 0.30 && up < sitEye + 0.20 { best = max(best ?? y, y) }
        }
        return best
    }
    @ObservationIgnored private var seatY: Float?
    @ObservationIgnored private var seatSeenAt: Double = 0
    @ObservationIgnored private var seatSeen = false
    @ObservationIgnored private var sitYaw: Float = 0
    @ObservationIgnored private var seatEye: Float = 1
    @ObservationIgnored private var hipStart = SIMD2<Float>(0, 0)       // 앉을 때 처음 어림한 엉덩이
    /// 키에 맞춘 몸 크기 (키 170cm = 1)
    private var bodyK: Float { min(1.15, max(0.8, eyeStand / 0.935 / 1.70)) }
    private func updateBody(_ dt: Float) {
        guard let fy = room.floorY else { userCaps = []; return }
        let eye = userPos.y - fy
        let head = SIMD2<Float>(userPos.x, userPos.z)
        let hy = atan2(userFwd.x, userFwd.z)
        // 0.13.33 자세 판단: 눈높이만으로 (앉는 면 스캔 없이). 0.13.32 는 의자를 '스캔된 앉는 면'으로 확인했는데, 앉아 있는 동안엔
        // 몸이 의자를 가려 앉는 면이 스캔되지 않아(낮은 의자 32cm) '선 자세'가 되어 무릎 위 팸이 바닥으로 떨어졌음.
        // 키: 선 눈높이 E (처음 1.58m, 서 있는 모습을 보면 그 사람 값으로 — 올라갈 땐 빠르게, 내려갈 땐 조금 천천히).
        // 앉은 눈높이(앉은 면 위) S = E × 0.5 — 잰 값: 178cm 눈 158 → 바닥에 앉아 80 (0.506), 164cm 눈 144 → 70 (0.486).
        //   바닥 = 눈 S 둘레, 의자(앉는 면 28~55cm) = S + 앉는 면, 섬 = E. 띠 경계는 그 사이 가운데, 오가는 경계엔 여유(히스테리시스)를 둠.
        //   178cm: 섬 ≥ 1.46 · 의자 0.95~1.46 (32cm 의자 1.12, 47cm 1.27) · 바닥 ≤ 0.95 (80)
        //   164cm: 섬 ≥ 1.35 · 의자 0.88~1.35 (32cm 1.02, 47cm 1.17) · 바닥 ≤ 0.88 (70)
        let S = eyeStand * 0.5
        let standLine = (S + 0.55 + eyeStand) / 2
        let floorLine = S + 0.14
        if userMode == 0 && bodyInit && eye > standLine && eye < 2.1 {
            let r: Float = eye > eyeStand ? 0.8 : 0.15
            eyeStand += (eye - eyeStand) * min(1, r * dt)
        }
        var raw: Int
        switch userMode {
        case 0: raw = eye > standLine - 0.03 ? 0 : (eye < floorLine ? 2 : 1)
        case 1: raw = eye > standLine + 0.03 ? 0 : (eye < S + 0.02 ? 2 : 1)              // 의자에서 숙여도 바닥이 되지 않게
        default: raw = eye > standLine + 0.03 ? 0 : (eye > S + 0.26 ? 1 : 2)            // 바닥에서 몸을 세워도 의자가 되지 않게
        }
        // 0.13.55: 눈높이로 '바닥'이어도 엉덩이 밑에 앉는 면(28~85cm)이 보이면 의자 — 스툴에 앉아 팸을 집으려 숙이거나 낮게 앉으면
        // 눈높이만으론 바닥 앉기로 바뀌어, 무릎에 올린 팸이 '바닥에 앉은 무릎 높이'(17cm)에 자리 잡았음 (0.5초마다 확인)
        if raw == 2 {
            if now > seatSeenAt { seatSeenAt = now + 0.5; seatSeen = seatUnder(head, hy, fy, eye: eye, sitEye: S) != nil }
            if seatSeen { raw = 1 }
        }
        if raw == modeCand { modeCandT += dt } else {
            if modeCand == 0 && raw != 0 { sitYaw = bodyYaw }         // 앉기 시작한 순간의 선 몸 방향
            modeCand = raw; modeCandT = 0
        }
        // 일어서기 0.3초, 앉기 0.8초 (예전 4초 — 앉고 곧바로 팸을 올리면 아직 '선 몸'이었음)
        let need: Float = raw == 0 ? 0.3 : 0.8
        if !bodyInit || (modeCand != userMode && modeCandT > need) {
            let fromStand = bodyInit && userMode == 0 && modeCand != 0
            userMode = bodyInit ? modeCand : raw
            userModeAt = now
            bodyYaw = fromStand ? sitYaw : hy
            // 엉덩이(앉음)·몸 가운데(섬): 눈은 몸보다 앞이고 내려다볼수록 더 앞 — 앉은 사진에서 엉덩이 어림이 실제보다 30cm 가까이 앞에 있었음
            let down = max(0, min(1, -userLook.y))
            hipXZ = head - SIMD2<Float>(sin(bodyYaw), cos(bodyYaw)) * (0.10 + 0.14 * down)
            hipStart = hipXZ
            shiftT = 0
            bodyInit = true
            seatY = userMode == 1 ? (seatUnder(head, hy, fy, eye: eye, sitEye: eyeStand * 0.5) ?? fy + max(0.25, min(0.65, eye - eyeStand * 0.5))) : nil
            seatEye = eye
        }
        if userMode == 0 {
            // 선 몸 (0.13.14): 비전프로(눈)는 목·몸 가운데보다 앞에 있고, 내려다볼수록 더 앞으로 나감 — 0.13.13 까지는 머리 바로 아래(4cm 뒤)를
            // 몸 가운데로 잡아, 내려다보면 몸 어림이 실제 발보다 20cm 남짓 앞에 생겨 빈 곳에서 장난감이 튕겼음 (선 사진으로 확인)
            bodyYaw += max(-4 * dt, min(4 * dt, Q.adiff(hy, bodyYaw)))
            let down = max(0, min(1, -userLook.y))
            hipXZ = head - SIMD2<Float>(sin(bodyYaw), cos(bodyYaw)) * (0.10 + 0.14 * down)
        } else {
            // 0.13.19 — 앉은 사진들에서 엉덩이(넓은 타원)·무릎(옆으로 긴 선)·다리(앞으로 긴 선)가 모두 실제보다 30~50cm 앞에 있던 원인:
            // ① 앉음이 확정되는 순간(앉고 4초 뒤) 머리 자리로 엉덩이를 잡는데, 그때 팸·다리를 보느라 몸을 숙이고 있으면 머리가 엉덩이보다 한참 앞
            // ② 숙여서 머리가 45cm 넘게 2초 앞에 있으면 '자리를 옮겨 앉음'으로 보고 숙인 머리 자리로 엉덩이를 다시 잡았음
            // → 앉아 있는 동안 머리가 가장 뒤로 간 자리(똑바로 앉으면 머리가 엉덩이 바로 위, 눈은 6cm 앞)로 엉덩이를 계속 뒤로 바로잡고,
            //   '옮겨 앉음'은 머리 높이가 앉은 눈높이 그대로(숙이면 낮아짐)인 채 45cm 넘게 움직였을 때만
            let fwd = SIMD2<Float>(sin(bodyYaw), cos(bodyYaw))
            // 0.13.31: 엉덩이 = 앉아 있는 동안 머리 자리의 느린 평균(5초) — 숙이고(앞) 기대고(뒤) 둘러보는 머리 움직임이 엉덩이 둘레에서
            // 오가므로 평균은 엉덩이 바로 위에 모임. 0.13.19~0.13.30 은 '머리가 가장 뒤로 간 자리'로 엉덩이를 뒤로만 바로잡아,
            // 바닥에 앉아 뒤로 기대거나 손을 짚으면 엉덩이를 실제보다 한참 뒤(몸 안쪽)로 잡았음 → 허벅지에 올린 팸이 떨어졌음
            hipXZ += (head - fwd * 0.05 - hipXZ) * min(1, dt / 5)
            // 몸 방향도 앉아 있는 동안 보는 쪽의 느린 평균(8초)으로 (앉으며 몸을 돌려도 따라옴). 내가 팸을 몸 위에 놓아 잰 자리가 있으면 아래에서 그쪽으로
            // 0.13.45: 앉은 뒤엔 머리 방향을 따라 몸 방향을 돌리지 않음 — 옆의 팸을 보느라 고개를 돌리면 다리 어림이 같이 돌아가 무릎 위가 '몸 밖'이 됐음.
            // 몸 방향은 앉을 때 정하고, 옮겨 앉기(shiftT)·놓아 본 자리(bodySpots)로만 바뀜
            if eye > seatEye { seatEye += (eye - seatEye) * min(1, 2 * dt) }
            if simd_distance(head, hipXZ) > 0.55 && eye > seatEye - 0.06 { shiftT += dt } else { shiftT = max(0, shiftT - 2 * dt) }
            if shiftT > 2 { bodyYaw = hy; hipXZ = head - SIMD2<Float>(sin(hy), cos(hy)) * 0.06; hipStart = hipXZ; shiftT = 0; seatY = nil; bodySpots.removeAll() }
            // 의자·소파 앉은 높이: 무릎 쪽(엉덩이 앞 25cm) 아래 스캔 면, 0.3~0.6m 일 때만.
            // 0.13.26: 엉덩이 바로 아래를 봐서, 소파에 기대 엉덩이 어림이 뒤로 가면 등받이 위(0.7~0.8m)를 앉은 면으로 잡았음 →
            // 무릎이 소파보다 한참 높은 공중이 되어 고양이가 허공으로 뛰어오르고, 소파에 앉아 내려놓은 팸이 머물지 못했음
            if userMode == 1 && seatY == nil {
                let c = hipXZ + fwd * 0.25
                if let y = surfaceBelow(SIMD3<Float>(c.x, fy, c.y), from: min(userPos.y - 0.35, fy + 0.65), roomOnly: true), y - fy > 0.3, y - fy < 0.6 { seatY = y }
            }
            // 몸 방향 바로잡기: 내가 몸 위에 팸을 내려놓은 자리 (손으로 잰 것 — 그쪽이 다리).
            // (0.13.12 의 '무릎께에 둔 두 손'은 곁의 팸을 두 손으로 쓰다듬어도 그쪽으로 다리를 돌릴 수 있어 뺌 — 0.12.7 에 겪은 것과 같은 문제)
            if let b = bodySpots.last(where: { $0.mode == userMode && $0.measured }) {
                let v = SIMD2<Float>(b.p.x, b.p.z) - hipXZ
                if simd_length(v) > 0.15 { bodyYaw += max(-3 * dt, min(3 * dt, Q.adiff(atan2(v.x, v.y), bodyYaw))) }
            }
        }
        let k = bodyK
        let f = SIMD2<Float>(sin(bodyYaw), cos(bodyYaw)), sd = SIMD2<Float>(f.y, -f.x), h = hipXZ
        switch userMode {
        case 0: userCaps = [(h - f * 0.03 * k, h + f * 0.06 * k, 0.15 * k)]                                   // 선 몸·발 (발끝이 조금 앞)
        case 1: userCaps = [(h - f * 0.05 * k, h + f * 0.05 * k, 0.22 * k), (h + f * 0.25 * k, h + f * 0.52 * k, 0.17 * k)]  // 의자: 엉덩이·종아리와 발
        default:
            let reach = 0.78 * k                                                                                  // 뻗은 다리·책상다리를 함께 덮는 어림 (발끝 약 94cm)
            userCaps = [(h - f * 0.06 * k, h + f * 0.06 * k, 0.22 * k),                                          // 바닥: 엉덩이
                        (h + f * 0.12 * k, h + f * reach, 0.16 * k),                                              //   앞으로 둔 두 다리
                        (h + (f * 0.30 - sd * 0.16) * k, h + (f * 0.30 + sd * 0.16) * k, 0.13 * k)]             //   책상다리·세운 무릎 (옆으로 약 29cm)
        }
    }

    /// 앉아 있는 내 무릎 (0.13.6): 바닥(책상다리·다리 뻗음)이나 의자·소파에 5초 넘게 앉아 있으면 허벅지 위 자리 — 고양이가 올라와 쉼.
    /// 높이: 바닥에 앉으면 허벅지 윗면 약 15cm, 의자면 앉은 면(스캔) + 허벅지 두께, 못 찾으면 눈높이로 어림
    var lapPerch: Perch? {
        guard userMode != 0, now - userModeAt > 5, let fy = room.floorY else { return nil }
        let f = SIMD2<Float>(sin(bodyYaw), cos(bodyYaw)), sd = SIMD2<Float>(f.y, -f.x)
        let c = hipXZ + f * (userMode == 2 ? 0.30 : 0.20) * bodyK
        guard userMode == 2 || seatY != nil, let y = bodyTop(c) else { return nil }
        // 무릎 아래에 실제 면(바닥·소파 방석)이 35cm 안에 있어야 — 없으면 허공이라 뛰어오르지 않음
        guard let below = surfaceBelow(SIMD3<Float>(c.x, y, c.y), from: y - 0.03, roomOnly: true), y - below < 0.35 else { return nil }
        return Perch(center: SIMD3<Float>(c.x, y, c.y), ax: SIMD3<Float>(sd.x, 0, sd.y), az: SIMD3<Float>(f.x, 0, f.y), half: SIMD2<Float>(0.15, 0.12), lap: true)
    }
    /// 무릎 자리(lapPerch)가 없는 까닭 — 로그용 (0.14.10: 툭툭 영상에서 한 번도 '→ 무릎으로'가 없어 까닭을 남김). nil 이면 무릎 자리 있음
    var lapWhyNot: String? {
        guard userMode != 0 else { return "선 자세로 봄" }
        guard now - userModeAt > 5 else { return "앉은 지 5초 안" }
        guard room.floorY != nil else { return "바닥 모름" }
        if userMode == 1 && seatY == nil { return "앉은 면 높이 모름" }
        let f = SIMD2<Float>(sin(bodyYaw), cos(bodyYaw))
        let c = hipXZ + f * (userMode == 2 ? 0.30 : 0.20) * bodyK
        guard let y = bodyTop(c) else { return "무릎 높이 모름" }
        guard let below = surfaceBelow(SIMD3<Float>(c.x, y, c.y), from: y - 0.03, roomOnly: true), y - below < 0.35 else { return "무릎 밑 면 없음" }
        return nil
    }

    /// 산책·탐험 세계가 보이는 동안: 현실 면(소파·스툴)이 그 자리 가상 사물의 윗면 높이와 맞을 때만 (0.13.44) — 저장한 가구 높이와
    /// 다르면 팸이 가상 사물 속(윗면 아래)에 파묻혀 보였음. 가상 선반은 늘 됨
    /// 방에 놓은 반려동물 계단의 두 칸 (0.13.83) — 팸이 한 칸씩 밟고 소파·침대로 오르내림. 가상 세계가 다 보이는 동안(VR)엔 방 물건이 안 보이니 없음.
    /// [아랫칸, 윗칸] 순서로 계단마다 둘씩. 윗칸 뒤 끝(stairBack)을 소파 쪽에 붙여 두어야 그 소파로 이어짐
    var stairPerches: [Perch] {
        guard walkWorld?.hidesReal != true else { return [] }
        var out: [Perch] = []
        for p in props where p.base == "steps" && p.heldBy == nil && p.entity.isEnabled {
            var ax = p.entity.convert(direction: SIMD3<Float>(1, 0, 0), to: nil); ax.y = 0
            var az = p.entity.convert(direction: SIMD3<Float>(0, 0, 1), to: nil); az.y = 0
            guard simd_length(ax) > 1e-3, simd_length(az) > 1e-3 else { continue }
            ax = simd_normalize(ax); az = simd_normalize(az)
            let w = { (l: SIMD3<Float>) in p.entity.convert(position: l, to: nil) }
            let front = w(SIMD3<Float>(0, 0, 0.25)), back = w(SIMD3<Float>(0, 0.28, -0.25))
            // 0.13.90: 칸은 정의서(Specs steps decks — 검사가 네 발로 서는지·오르내리는지 봄) 그대로
            for dk in Specs.of("steps")?.decks ?? [] {
                out.append(Perch(center: w(SIMD3<Float>(dk.c.x, dk.y, dk.c.y)), ax: ax, az: az, half: dk.half, prop: true, stair: dk.stair, stairFront: front, stairBack: back))
            }
        }
        return out
    }

    /// 방에 놓은 물건의 오를 면 (0.13.83): 계단 두 칸 + 캣타워 발판·둥지. 방 물건이라 스캔 면 확인(roomOnly)엔 없으니 이것으로 따로 봄
    var propPerches: [Perch] {
        guard walkWorld?.hidesReal != true else { return [] }
        var out = stairPerches
        // 창가 해먹 (0.13.84): 천 윗면 44cm — 창(1.3m 안) 가까이 두면 창가 자리
        for p in props where p.base == "hammock" && p.heldBy == nil && p.entity.isEnabled {
            var ax = p.entity.convert(direction: SIMD3<Float>(1, 0, 0), to: nil); ax.y = 0
            var az = p.entity.convert(direction: SIMD3<Float>(0, 0, 1), to: nil); az.y = 0
            guard simd_length(ax) > 1e-3, simd_length(az) > 1e-3 else { continue }
            // 0.13.86: 처진 천 가운데 (누웠을 때 처짐) — 가운데 둘레에만 눕게 (천 가장자리는 높아 미끄러져 들어옴)
            for dk in Specs.of("hammock")?.decks ?? [] {
                let c = p.entity.convert(position: SIMD3<Float>(dk.c.x, dk.y, dk.c.y), to: nil)
                let win = room.windows.values.contains { simd_distance(SIMD2<Float>($0.x, $0.z), SIMD2<Float>(c.x, c.z)) < 1.3 }
                out.append(Perch(center: c, ax: simd_normalize(ax), az: simd_normalize(az), half: dk.half, window: win, prop: true))
            }
        }
        for p in props where p.base == "cattower" && p.heldBy == nil && p.entity.isEnabled {
            var ax = p.entity.convert(direction: SIMD3<Float>(1, 0, 0), to: nil); ax.y = 0
            var az = p.entity.convert(direction: SIMD3<Float>(0, 0, 1), to: nil); az.y = 0
            guard simd_length(ax) > 1e-3, simd_length(az) > 1e-3 else { continue }
            ax = simd_normalize(ax); az = simd_normalize(az)
            for d in Specs.of("cattower")?.decks ?? [] {
                let c = p.entity.convert(position: SIMD3<Float>(d.c.x, d.y, d.c.y), to: nil)
                out.append(Perch(center: c, ax: ax, az: az, half: d.half, prop: true))
            }
        }
        return out
    }

    func perchFitsWorld(_ pc: Perch) -> Bool {
        guard !pc.shelf, !pc.lap, let w = walkWorld, w.hidesReal, let f = w.fit, let m = w.map, let fy = room.floorY else { return true }
        // 0.13.45: 가운데 한 점만 보던 것을 → 가운데와 네 귀(8cm 안쪽) 모두 저장한 가구 높이와 7cm 안이어야 (스캔 면이 저장 가구보다 넓으면 걸친 쪽에 묻히거나 떴음)
        let ix = max(0, pc.half.x - 0.08), iz = max(0, pc.half.y - 0.08)
        for (a, b) in [(Float(0), Float(0)), (1, 1), (1, -1), (-1, 1), (-1, -1)] {
            let q = pc.center + pc.ax * (a * ix) + pc.az * (b * iz)
            let sp = f.toSaved(q)
            if abs(fy + w.furnTop(m.plane(SIMD2<Float>(sp.x, sp.z))) - pc.center.y) >= 0.07 { return false }
        }
        return true
    }

    /// 내가 앉아 있는 소파·의자 면(스캔한 앉는 면)과 그 위 내 곁 자리 (0.13.30): 엉덩이 옆 45~60cm, 면 가장자리에서 8cm 안쪽,
    /// 다른 팸이 이미 있는 자리는 빼고 from(팸)에 가까운 쪽. 의자처럼 곁에 자리가 없으면 nil
    func seatBeside(_ from: SIMD2<Float>) -> (Perch, SIMD3<Float>)? {
        guard userMode == 1, now - userModeAt > 3 else { return nil }
        let f = SIMD2<Float>(sin(bodyYaw), cos(bodyYaw)), sd = SIMD2<Float>(f.y, -f.x)
        for pc in room.perches.values where !pc.shelf && perchFitsWorld(pc) && pc.center.y - (room.floorY ?? 0) < 0.62 {      // 앉는 높이의 면만 (0.13.55: 높은 면도 오를 곳이 됨)
            let d = SIMD3<Float>(hipXZ.x, pc.center.y, hipXZ.y) - pc.center
            guard abs(simd_dot(d, pc.ax)) < pc.half.x + 0.25, abs(simd_dot(d, pc.az)) < pc.half.y + 0.25 else { continue }
            var best: SIMD3<Float>?
            for sg: Float in [1, -1] {
                for off: Float in [0.45, 0.60] {
                    let c2 = hipXZ + sd * (sg * off) + f * 0.05
                    let c = SIMD3<Float>(c2.x, pc.center.y, c2.y)
                    let l = c - pc.center
                    guard abs(simd_dot(l, pc.ax)) < pc.half.x - 0.08, abs(simd_dot(l, pc.az)) < pc.half.y - 0.08 else { continue }
                    if dogs.contains(where: { simd_distance($0.pos, c) < 0.3 }) { continue }
                    if best == nil || simd_distance(c2, from) < simd_distance(SIMD2<Float>(best!.x, best!.z), from) { best = c }
                    break
                }
            }
            if let b = best { return (pc, b) }
        }
        return nil
    }

    /// 앉은 내 몸(다리·무릎) 윗면 높이 — 몸 어림에서: 바닥에 앉으면 뻗은 다리 허벅지 16cm → 발목 10cm, 책상다리 무릎 14cm
    /// (단면이 둥글어 가장자리는 낮게, 키에 맞춤), 의자·소파면 엉덩이 앞 5~45cm·옆 ±17cm 허벅지 위
    func bodyTop(_ p: SIMD2<Float>) -> Float? {
        // 0.13.45: 몸 어림 둘레가 좁아(바닥: 다리 줄에서 16cm·의자: 옆 ±17cm) 앉은 채 무릎께에 놓아도 자주 바닥으로 떨어졌음.
        // 몸 방향·엉덩이 자리는 머리로 어림한 값이라 몇십 cm 틀릴 수 있음 → 사용자가 정한 대로 '허벅지 둘레 30cm 남짓'을 넉넉한 한 영역으로:
        //   바닥에 앉음: 엉덩이에서 55cm 안(등 뒤 15cm 넘게는 빼고) — 가운데 17cm, 가장자리로 갈수록 11cm 까지 (허벅지 15~20cm, 무릎·종아리 쪽 낮게)
        //   의자·소파: 엉덩이 앞 −5~50cm, 옆 ±30cm — 앉은 면 + 12cm (앉은 면을 못 찾으면 눈높이로 어림)
        // 이 둘레 밖은 몸이 아님 (아래 면까지 떨어짐). 키에 맞춤 (178cm = 1)
        guard userMode != 0, now - userModeAt > 1.5, let fy = room.floorY else { return nil }
        let k = bodyK
        let f = SIMD2<Float>(sin(bodyYaw), cos(bodyYaw)), sd = SIMD2<Float>(f.y, -f.x)
        let d = p - hipXZ
        let along = simd_dot(d, f), side = simd_dot(d, sd)
        if userMode == 2 {
            let r = simd_length(d)
            guard r < 0.55 * k, along > -0.15 * k else { return nil }
            let x = r / (0.55 * k)
            return fy + (0.17 - 0.06 * x * x) * k
        }
        guard along > -0.05 * k, along < 0.50 * k, abs(side) < 0.30 * k else { return nil }
        if let s = seatY { return s + 0.12 * k }
        return fy + min(0.70, max(0.35, userPos.y - fy - 0.70 * k))
    }

    /// 내 몸에 내려놓은 자리 (0.13.11): 비전프로 스캔 그물에는 사람 몸이 들어오지 않아(그래서 다리 위에 놓아도 뚫고 떨어지고 다리를 그냥 지나감),
    /// 다리 모양을 머리로 어림하지 않고 '내가 실제로 팸을 내려놓은 자리'만 씀 — 손으로 잰 자리·높이라 틀리지 않음.
    /// 같은 자세로 같은 자리에 앉아 있는 동안(엉덩이 자리는 자리를 옮겨 앉을 때만 바뀜 — 고개를 숙이거나 몸을 기울여도 그대로) 그 자리는 내 몸:
    /// 팸이 그 위에 머물고, 뛰어내린 뒤엔 다른 팸이 그 자리를 지나가지 않고 비켜 감
    struct BodySpot { let p: SIMD3<Float>; let hip: SIMD2<Float>; let mode: Int; var measured = true; var head = SIMD3<Float>(0, 0, 0) }
    @ObservationIgnored private(set) var bodySpots: [BodySpot] = []
    /// 앉은 채 내 둘레(머리에서 가로 90cm 안)에, 스캔된 면(바닥·가구)보다 5~50cm 위에 살며시 놓았으면 내 몸 위로 봄
    /// measured: 손으로 내려놓아 잰 자리(몸 방향 바로잡기에도 씀) / 거짓이면 몸 어림 위에 떨어져 앉은 자리
    func placeOnBody(_ p: SIMD3<Float>, measured: Bool = true) -> Bool {
        guard userMode != 0, now - userModeAt > 1.5, let fy = room.floorY else { return false }
        // 0.13.25: 허벅지 위만 — 엉덩이(시선·머리 높이로 어림한 자리)에서 40cm 안, 엉덩이 뒤로는 10cm 까지, 앉은 면 위 3~35cm.
        // 그 밖은 예전처럼 아래 면까지 떨어짐 (0.13.24 까지는 머리에서 90cm 안·아래 면 위 90cm 안이면 어디든 공중에 머물러,
        // 앉은 채 그냥 내려놓아도 매번 떠 있었음)
        // 0.13.26: 몸통(엉덩이 둘레 원, 반지름 22cm)의 앞 끝에서 40cm 안(옆도 같음, 등 뒤 쪽은 빼고), 높이는 바로 아래 면(바닥·소파 방석)보다
        // 5~45cm 위면 놓은 높이 그대로. 0.13.25 는 '엉덩이에서 40cm'라 몸통 반지름만큼 좁았고, 앉은 면을 엉덩이 바로 아래 스캔으로 잡아
        // 소파에 기대면 등받이 높이가 앉은 면이 되어 소파에선 아예 머물지 못했음
        // 0.13.31: 높이는 앉은 면 기준 — 스툴·소파 가장자리 너머로 나온 무릎 아래는 바닥이라, '아래 면에서 45cm 안'이면 스툴에 앉아
        // 무릎에 올린 팸이 늘 떨어졌음. 앉은 면(바닥에 앉으면 바닥) 위 55cm 안, 눈보다 20cm 아래, 바로 아래 면보다 5cm 위
        let fwd = SIMD2<Float>(sin(bodyYaw), cos(bodyYaw))
        let v = SIMD2<Float>(p.x, p.z) - hipXZ
        // 몸통 반지름 13cm·허벅지(몸통 앞에서 무릎까지) 33cm — 키 178cm 기준, 키에 비례 (0.13.33: 잰 허벅지 약 30cm. 예전 62~70cm 는 너무 멀리까지)
        let k = eyeStand / 1.58
        // 0.13.44: 떨어지다 허벅지(bodyTop)에 닿은 자리(measured=false)는 bodyTop 이 이미 몸 모양으로 정한 자리라 그대로 씀
        if measured {
            guard simd_length(v) < (0.13 + 0.33) * k + 0.05, simd_dot(v, fwd) > -0.25 else { return false }
            let seat = userMode == 1 ? (seatY ?? max(fy + 0.40, userPos.y - 0.80)) : fy
            guard p.y < seat + 0.55, p.y < userPos.y - 0.20 else { return false }
            let h = p.y - (surfaceBelow(p, from: p.y + 0.06) ?? fy)
            guard h > 0.05 else { return false }
        } else {
            guard let bt = bodyTop(SIMD2<Float>(p.x, p.z)), abs(bt - p.y) < 0.05 else { return false }
        }
        bodySpots.removeAll { simd_distance($0.p, p) < 0.15 }
        bodySpots.append(BodySpot(p: p, hip: hipXZ, mode: userMode, measured: measured, head: userPos))
        if bodySpots.count > 4 { bodySpots.removeFirst() }
        return true
    }
    /// 놓았을 때와 같은 자세·같은 자리에 앉아 있는지. 0.13.26: 머리가 위아래·좌우로 움직이는 것(쓰다듬기·둘러보기·숙이기)으론 안 바뀜 —
    /// 자세(서기·의자·바닥)와 엉덩이 자리(옮겨 앉을 때만 바뀜)가 그대로면 그대로, 머리 높이가 45cm 넘게 달라지면(일어나는 중 등) 바뀐 것.
    /// (0.13.18 은 머리가 30cm 넘게 움직이면 내려오게 해, 무릎 위 팸을 쓰다듬으려 숙이기만 해도 떨어졌음)
    nonisolated static func sameSeat(_ mode: Int, _ hip: SIMD2<Float>, _ head: SIMD3<Float>, _ b: BodySpot) -> Bool {
        mode == b.mode && simd_distance(hip, b.hip) < 0.35 && head.y - b.head.y < 0.25 && b.head.y - head.y < 0.45
            && simd_distance(SIMD2<Float>(head.x, head.z), SIMD2<Float>(b.head.x, b.head.z)) < 0.65      // 앉은 채 끌어 옮기면(0.13.33)      // 일어나기 시작해 머리가 25cm 넘게 오르면 바뀐 것. 엉덩이는 옮겨 앉을 때 한 번에 55cm 넘게 바뀜
    }
    func bodyStill(_ p: SIMD3<Float>) -> Bool {
        guard let b = bodySpots.first(where: { simd_distance($0.p, p) < 0.2 }) else { return false }
        return PlaySession.sameSeat(userMode, hipXZ, userPos, b)
    }

    /// 선분 a–b 에서 p 까지 거리와 가장 가까운 점
    nonisolated static func segNear(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> (Float, SIMD2<Float>) {
        let ab = b - a, l2 = simd_dot(ab, ab)
        let t = l2 < 1e-8 ? 0 : max(0, min(1, simd_dot(p - a, ab) / l2))
        let q = a + ab * t
        return (simd_distance(p, q), q)
    }
    /// 반지름 r 인 점이 내 몸 안으로 들어간 깊이 (+ 면 겹침)
    func userDepth(_ p: SIMD2<Float>, _ r: Float) -> Float {
        var d: Float = -1
        for c in userCaps { d = max(d, c.r + r - PlaySession.segNear(p, c.a, c.b).0) }
        return d
    }
    /// 점을 내 몸 밖(여유 r)으로 — 가장 가까운 바깥, side 쪽으로
    func outsideUser(_ p: SIMD2<Float>, _ r: Float, side: SIMD2<Float>) -> SIMD2<Float> {
        var q = p
        for _ in 0..<3 {
            var moved = false
            for c in userCaps {
                let (dd, near) = PlaySession.segNear(q, c.a, c.b)
                guard dd < c.r + r else { continue }
                var n = q - near
                if simd_length(n) < 1e-3 { n = side - near }
                if simd_length(n) < 1e-3 { n = SIMD2<Float>(1, 0) }
                q = near + simd_normalize(n) * (c.r + r + 0.01)
                moved = true
            }
            if !moved { break }
        }
        return q
    }

    /// 내가 바라보는 팸: 머리 방향에서 20° 안, 5m 안에서 가장 가운데
    private func gazedDog() -> Dog? {
        var best: (Dog, Float)?
        for d in dogs where d.entity.isEnabled {
            let v = d.headWorld - userPos
            let l = simd_length(v)
            guard l > 0.05, l < 5 else { continue }
            let a = acos(max(-1, min(1, simd_dot(v / l, userLook))))
            if a < 0.35 && (best == nil || a < best!.1) { best = (d, a) }
        }
        return best?.0
    }

    /// 함께하는 중에 입양: 바로 공간에 나옴 (입양 키트 물그릇·담요와 함께)
    func adopted(_ pid: String) {
        guard let p = fam.pet(pid), dog(pid) == nil, makeBody(p) else { return }
        hintWords()
        guard spawned, let fy = room.floorY, let d = dog(pid) else { return }
        let before = props.count
        for k in home.placed where Own.pet(k) == p.key && prop(k) == nil { placeNew(k) }
        var at = SIMD3<Float>(userPos.x + userFwd.x * 0.9, fy, userPos.z + userFwd.z * 0.9)
        if let b = bed(pid) { at = SIMD3<Float>(b.pos.x, fy, b.pos.z) }
        d.place(at: at, yaw: atan2(userPos.x - at.x, userPos.z - at.z))
        // 0.13.24: 산책 테마 중 입양하면 새 팸·입양 키트도 다른 팸처럼 숨김 (산책이 끝나면 함께 나타남)
        d.entity.isEnabled = !hiddenForWalk
        if hiddenForWalk { for q in props[before...] { q.entity.isEnabled = false; q.showExtras(false) } }
        d.arrive()
        saveLayout()
    }

    func stop() {
        guard !ended else { return }
        ended = true
        AnomalyLog.shared.finish()
        ear.stop()
        room.stop()
        // 시작하지 못한 공간(팸 없음)은 저장하지 않음 — 빈 자리표 팸이 가족에 끼어들지 않게 (0.10.15)
        if begun {
            // 꺼내 두고 쓰지 않은 일회용 건강 관리 물건은 보관함으로 (0.13.9) — 손에 드는 것이라 자리표에 남지 않아, 넣지 않고 앱을 닫으면
            // 산 것이 사라지기 때문 (자동으로 넣는 까닭). 0.13.99: 계속 쓰는 것(발톱깎이 등)은 꺼낼 때 줄지 않으니 더하지 않음 (전엔 하나 더 생겼음)
            for p in props where Prop.careItems.contains(p.item) && !p.used && Catalog.item(p.item)?.permanent != true { home.inv[p.item] = home.count(p.item) + 1 }
            saveLayout()
            let t = Date().timeIntervalSince1970
            for i in fam.pets.indices { fam.pets[i].lastSim = t; fam.pets[i].together = false }
            AppModel.shared.family = fam
            Store.saveFinal(family: fam)
        }
        if AppModel.shared.session === self { AppModel.shared.session = nil }
        AppModel.shared.playClosed()
    }

    func attachCard(_ e: Entity) {
        card = e
        e.isEnabled = false
        root.addChild(e)
    }


    func attachToast(_ e: Entity) {
        toastE = e
        e.isEnabled = false
        root.addChild(e)
    }


    /// 눈에서 판(가운데·네 모서리)까지 가는 길에 처음 부딪히는 것까지의 거리 (판·강아지는 빼고). 없으면 아주 큰 값
    private func freeDist(eye: SIMD3<Float>, center: SIMD3<Float>, halfW: Float, halfH: Float, skip: [Entity]) -> Float {
        guard let sc = root.scene else { return .infinity }
        let fwd = simd_normalize(center - eye)
        var r = simd_cross(SIMD3<Float>(0, 1, 0), fwd)
        r = simd_length(r) > 1e-3 ? simd_normalize(r) : SIMD3<Float>(1, 0, 0)
        let up = simd_cross(fwd, r)
        var best = Float.infinity
        for (sx, sy) in [(Float(0), Float(0)), (1, 1), (-1, 1), (1, -1), (-1, -1)] {
            let p = center + r * (halfW * sx) + up * (halfH * sy)
            let len = simd_distance(eye, p)
            for h in sc.raycast(from: eye, to: eye + (p - eye) / len * (len + 0.05), query: .all, mask: .all, relativeTo: nil) {
                if skip.contains(where: { under(h.entity, $0) }) { continue }
                if [card, toastE].contains(where: { $0 != nil && under(h.entity, $0!) }) { continue }
                if dogs.contains(where: { under(h.entity, $0.entity) }) { continue }
                if props.contains(where: { $0.heldBy != nil && under(h.entity, $0.entity) }) { continue }
                // 판 쪽 거리로 바꿔 셈 (모서리 길은 가운데보다 김)
                best = min(best, h.distance * simd_distance(eye, center) / len)
            }
        }
        return best
    }

    /// 이 자리 바로 아래로 처음 닿는 면의 높이 — 스캔한 가구(소파·탁자 등)·바닥·바닥에 놓은 것 (강아지·장난감·카드는 뺌)
    func surfaceBelow(_ p: SIMD3<Float>, from top: Float, roomOnly: Bool = false) -> Float? {
        guard let sc = root.scene else { return nil }
        let fy = room.floorY ?? p.y
        let a = SIMD3<Float>(p.x, top, p.z), b = SIMD3<Float>(p.x, fy - 0.05, p.z)
        var best: Float?
        // 0.13.45: 가상 공간이 다 보이는 동안(VR)엔 보이는 가구 = 저장한 가구라, 디딜 면도 저장한 가구 기둥으로 (지금 스캔 그물은 안 씀).
        // 전엔 지금 스캔 그물로 높이를 재, 저장 때와 조금만 달라도(맞추기 오차·옮긴 가구) 팸이 보이는 가상 가구 속에 묻히거나 허공에 떴음.
        // AR(현실이 보임)은 그대로 지금 스캔. 방에 놓은 물건(침대·화장실 등)은 둘 다 그대로 맞음
        let saved = walkWorld?.savedSurface(p, floor: fy)
        if let v = saved, v <= top { best = v }
        // 0.13.46: VR 에선 방에 놓은 물건(스크래처·잠자리 등)이 안 보이므로 디딜 면도 저장한 가구뿐 (보이지 않는 스크래처 자리를 오르내렸음)
        if saved != nil { return best }
        for h in sc.raycast(from: a, to: b, query: .all, mask: .all, relativeTo: nil) {
            if saved != nil && under(h.entity, room.root) { continue }
            // 0.13.83: 계단은 충돌 상자가 통짜(28cm)라 아랫칸 위에서도 윗칸 높이에 닿았음 → 칸 높이 그대로
            if !roomOnly, let st = props.first(where: { $0.base == "steps" && $0.heldBy == nil && under(h.entity, $0.entity) }) {
                if let t = st.top(at: h.position) { best = max(best ?? -999, st.entity.convert(position: SIMD3<Float>(0, t, 0), to: nil).y) }
                continue
            }
            if dogs.contains(where: { under(h.entity, $0.entity) }) { continue }
            if [card, toastE].contains(where: { $0 != nil && under(h.entity, $0!) }) { continue }
            // 손에 든 것은 빼고 (0.9: 패드를 들고 방석 위를 지나가면 강아지가 패드 위로 옮겨졌다 돌아왔음)
            if props.contains(where: { ($0.kind != .fixed || roomOnly || $0.heldBy != nil) && under(h.entity, $0.entity) }) { continue }
            // 0.13.60: 위를 보는 면만 디딜 면으로 — 스캔 그물의 세로 면(싱크대 앞판·걸어 둔 옷·소파 옆면)은 삼각형이 조금씩 기울어 있어
            // 곧게 내려가는 줄에도 맞는데, 그 점을 디딜 면으로 삼아 떨어지다 공중(가구 앞)에 멈춰 떠 있다가 몇 번에 나눠 내려왔음
            if abs(h.normal.y) < 0.7 { continue }
            best = max(best ?? -999, h.position.y)
        }
        return best
    }

    private func under(_ e: Entity, _ a: Entity) -> Bool {
        var x: Entity? = e
        while let y = x { if y === a { return true }; x = y.parent }
        return false
    }

    /// 안내 한 줄 (0.13.26): 한 번에 하나만, 읽을 수 있는 만큼(글자 수에 맞춰 3~6초) 보여 줌. 떠 있는 동안 온 다른 안내는 줄 세워 뒤에 —
    /// 예전엔 새 안내가 떠 있던 것을 바로 덮어써, 함께하기를 시작하면 두 개가 연달아 떴다 사라져 읽을 수 없었음
    @ObservationIgnored private var toastQ: [String] = []
    @ObservationIgnored private var toastMain = false            // 지금 떠 있는 것이 안내(toast)인지 (아니면 잠깐 상태 note)
    func toast(_ s: String) {
        let t = CACurrentMediaTime()
        // 0.13.65: 새 알림이 오면 앞 알림을 바로 내리고 새 것을 띄움 (전엔 앞 알림이 저절로 사라질 때까지 줄 세워 기다렸음)
        if toastText == s && t < toastUntil { return }
        toastQ.removeAll()
        showToast(s, t)
    }
    private func showToast(_ s: String, _ t: Double) {
        toastText = s
        toastMain = true
        toastUntil = t + Double(min(6, max(3, 1.5 + 0.09 * Float(s.count))))
    }

    func prop(_ id: String) -> Prop? { props.first { $0.id == id } }
    /// 바탕 종류로 찾기 (담요 자리에 쿠션 매트를 깔았어도 잠자리로 — 0.10.7)
    func propBase(_ b: String) -> Prop? { props.first { $0.id == b } ?? props.first { $0.base == b } }

    // MARK: 집 자리 (방에 고정한 기준점 — 물건 자리를 다음에도 그대로)
    // 0.10.0 진짜 원인: 비전프로는 다시 켠 직후 고정점을 '아직 방을 다 알아보기 전의 어림 자리'로 먼저 알려 주고,
    // 방을 알아볼수록(둘러볼수록) 고친 자리를 계속 다시 알려 줌. 0.9 까지는 처음 온 자리에 한 번 놓고 고친 자리는 무시했고,
    // 저장할 때는 고친 자리를 기준으로 셈 → 어긋남이 저장에 그대로 들어가 켤 때마다 쌓이고(점점 한쪽으로), 시작한 곳·시선에 따라 달라졌음.
    // 이제: 고정점이 움직이면 그 차이만큼 물건·강아지를 함께 옮기고, 자리가 멈춘 뒤에 보여 주며, 바닥 물건은 저마다 자기 고정점에 붙임
    private func anchor(_ a: WorldAnchor, _ removed: Bool) {
        if removed { anchorM[a.id] = nil; placeM[a.id] = nil; return }
        let pinned = propAnchor.values.contains(a.id)
        if a.id == homeId || places.has(a.id) {
            guard a.isTracked else { placeM[a.id] = nil; return }
            let m = a.originFromAnchorTransform
            let t = CACurrentMediaTime()
            if let o = placeM[a.id] { if PlaySession.moved(m * o.inverse, 0.01) { placeMoved[a.id] = t } }
            else { placeFirst[a.id] = t; placeMoved[a.id] = t }
            placeM[a.id] = m
            if !spawned { pickHome() }
            else if a.id == homeId { homeM = m; followHome() }
        } else if pinned {
            guard a.isTracked else {
                // 0.14.30: 물건 고정점 소식은 왔지만 '추적 안 됨' — 이 때문에 못 찾은 것인지 가리려고 한 번 기록
                if !untrackedNoted.contains(a.id), let k = propAnchor.first(where: { $0.value == a.id })?.key {
                    untrackedNoted.insert(a.id)
                    AnomalyLog.shared.note(AnomalyLog.place, "\(prop(k).map(placeName) ?? k) 고정점 소식 옴 · 추적 안 됨 (켠 지 \(Int(now - startAt))초)")
                }
                return
            }
            anchorM[a.id] = a.originFromAnchorTransform
            if spawned, let k = propAnchor.first(where: { $0.value == a.id })?.key, let p = prop(k) { followAnchor(p, a.id) }
        } else if places.ownsPin(a.id) {
            // 0.14.45: 다른 곳(또는 아직 어느 곳인지 정하기 전)의 물건 고정점 — 지우지 않고 자리만 받아 둠
            if a.isTracked { anchorM[a.id] = a.originFromAnchorTransform }
        } else if WalkStore.shared.pinIds.contains(a.id) || pendingPins.contains(a.id) {
            // 직접 스캔한 산책 공간의 고정점 (0.13.0) — 지우지 않고 자리만 받아 둠
            if a.isTracked { walkAnchorM[a.id] = a.originFromAnchorTransform }
        } else if adding == 0 && !makingHome {
            Task { await room.removeAnchor(a.id) }          // 지난번에 쓰고 버린 고정점 정리
        }
    }

    /// 변환이 문턱보다 크게 움직였는지 (자리 mm 단위 떨림은 무시)
    private static func moved(_ d: simd_float4x4, _ lim: Float = 0.004) -> Bool {
        let t = SIMD3<Float>(d.columns.3.x, d.columns.3.y, d.columns.3.z)
        let yaw = abs(atan2(d.columns.2.x, d.columns.2.z))
        return simd_length(t) > lim || yaw > lim * 0.8
    }

    private static func yawOf(_ m: simd_float4x4) -> Float { atan2(m.columns.2.x, m.columns.2.z) }

    private static func pose(_ p: SIMD3<Float>, yaw: Float) -> simd_float4x4 {
        var m = simd_float4x4(Q.ry(yaw))
        m.columns.3 = SIMD4<Float>(p.x, p.y, p.z, 1)
        return m
    }

    /// 집 고정점이 고쳐짐: 그만큼 강아지·장난감·치울 것·(자기 고정점이 아직 없는) 바닥 물건을 함께 옮김
    private func followHome() {
        guard let m = homeM else { return }
        guard let a = homeApplied else { homeApplied = m; return }
        let d = m * a.inverse
        // 0.13.55: 1.5cm·0.7° 안의 고침은 무시 — 고개를 빨리 돌릴 때 고정점이 mm 단위로 왔다 갔다 하는 것을 그대로 따라 옮겨,
        // 쿠션·장난감·팸이 좌우로 흔들려 울렁거렸음 (실제로 어긋난 것은 그보다 크므로 그때만 옮김)
        guard let f = follows(d) else { return }
        homeApplied = m
        guard f else { return }
        let dy = PlaySession.yawOf(d)
        let fy = room.floorY
        let pinned = Set(props.filter { pinnedNow($0) }.map { $0.uid })
        let big = PlaySession.moved(d, 0.3)
        for p in props where p.heldBy == nil && !p.inMouth {
            if p.kind == .fixed, let id = propAnchor[p.id], anchorM[id] != nil { continue }
            if p.kind == .fixed, case .neighbor(_)? = placeSrc[p.id] { continue }      // 0.14.30: 곁 물건 기준으로 놓인 것은 그 물건을 따라감
            // 0.14.88: 제 고정점이 있는 바닥 물건은 안 움직이는데 장난감만 집 고정점을 따라 옮겨져, 켠 뒤 25초 동안 장난감들이 한꺼번에 미끄러졌음.
            // 고정점을 찾은 바닥 물건이 있으면 작은 고침엔 그대로, 큰 고침(30cm)은 바구니·쿠션 위의 것은 그 물건과 함께(carryToys), 나머지는 집과 함께
            if Prop.stillOn, p.kind == .toy || p.kind == .tool, !pinned.isEmpty {
                if !big { continue }
                if p.resting, p.restOn.on.contains(where: { pinned.contains($0.id) }) { continue }
            }
            let w = d * SIMD4<Float>(p.pos.x, p.pos.y, p.pos.z, 1)
            var q = SIMD3<Float>(w.x, w.y, w.z)
            if let fy, p.kind != .toy && p.kind != .tool { q.y = fy }
            if p.kind == .toy { p.setVelocity(.zero) }
            p.entity.setPosition(q, relativeTo: nil)
            p.entity.setOrientation(Q.ry(dy) * p.entity.orientation(relativeTo: nil), relativeTo: nil)
        }
        for g in dogs { g.shift(d) }
        settleFixed()
        if Prop.stillOn { rebaseToys() }
    }

    /// 바닥 물건 하나를 자기 고정점 자리로 (강아지가 그 위에 있었으면 같이)
    private func followAnchor(_ p: Prop, _ id: UUID) {
        guard p.heldBy == nil, let m = anchorM[id] else { return }
        if let ap = anchorApplied[id] {
            guard let f = follows(m * ap.inverse) else { return }
            anchorApplied[id] = m
            guard f else { return }
        }
        let first = anchorApplied[id] == nil
        anchorApplied[id] = m
        let fy = room.floorY ?? m.columns.3.y
        if first, spawned {
            let d = simd_distance(SIMD2<Float>(p.pos.x, p.pos.z), SIMD2<Float>(m.columns.3.x, m.columns.3.z))
            if d > 0.05 { AnomalyLog.shared.note(AnomalyLog.place, String(format: "%@ 고정점을 늦게(켠 지 %.0f초) 찾음 → 집 기준 자리에서 %.0fcm 옮김", placeName(p), now - startAt, d * 100)) }
        }
        placeSrc[p.id] = .anchor
        let before = PlaySession.pose(p.pos, yaw: PlaySession.yawOf(p.entity.transformMatrix(relativeTo: nil)))
        let on = dogs.filter { $0.entity.isEnabled && $0.isOn(p) }
        let at = SIMD3<Float>(m.columns.3.x, fy, m.columns.3.z)
        p.entity.setPosition(at, relativeTo: nil)
        p.entity.setOrientation(Q.ry(PlaySession.yawOf(m)), relativeTo: nil)
        settleFixed()
        carryToys(on: p, PlaySession.pose(p.pos, yaw: PlaySession.yawOf(m)) * before.inverse)
        for d in on { d.shift(PlaySession.pose(p.pos, yaw: PlaySession.yawOf(m)) * before.inverse) }
        // 0.14.30: 이 물건을 기준으로 예비 자리에 놓인 (제 고정점을 아직 못 찾은) 바닥 물건도 이 물건의 고친 자리를 따라감
        let refPose = PlaySession.placePose(m)
        for q in props where q.kind == .fixed && q.heldBy == nil && placeSrc[q.id] == .neighbor(p.id) {
            guard let rel = savedRel(q.id), rel.ref == p.id else { continue }
            let w = ItemPlace.world(rel.r, from: refPose)
            q.entity.setPosition(SIMD3<Float>(w.x, fy, w.z), relativeTo: nil)
            q.entity.setOrientation(Q.ry(w.yaw), relativeTo: nil)
        }
        // 이 바닥 물건을 기준으로 저장된 장난감: 켠 직후 아직 집 기준(틀릴 수 있음)으로 놓여 있으면 바닥 물건 기준 자리로
        if now < relPendingUntil {
            for (tid, ref) in relPending where ref == p.id {
                relPending[tid] = nil
                guard let t = prop(tid), t.heldBy == nil, !t.inMouth, let w = relWorld(tid) else { continue }
                if Prop.stillOn { rouse(t, .place); toyWatch.rebase() }
                t.setVelocity(.zero)
                t.entity.setPosition(SIMD3<Float>(w.0.x, max(w.0.y, fy) + 0.03, w.0.z), relativeTo: nil)
                t.entity.setOrientation(Q.ry(w.1), relativeTo: nil)
            }
        }
    }

    /// 0.14.27 물건 자리 기록용 이름 (그 팸 것이면 팸 이름도)
    func placeName(_ p: Prop) -> String { (Catalog.item(p.item)?.name ?? p.base) + (ownerPet(p).map { "(\($0.name))" } ?? "") }
    @ObservationIgnored private var placeNotes: [String] = []
    /// 가운데가 낮은 가구(바닥 위 4~25cm 면) 속이 아닌지 — 탁자 밑처럼 위가 높게 빈 곳은 괜찮음
    private func clearCenter(_ q: SIMD2<Float>) -> Bool {
        guard let fy = room.floorY else { return true }
        if let top = surfaceBelow(SIMD3<Float>(q.x, fy, q.y), from: fy + 0.25, roomOnly: true), top > fy + 0.04 { return false }
        return true
    }

    /// 바닥 물건을 지금 자리에 고정 (꺼내거나 옮겨 놓았을 때). 예전 고정점은 지움
    private func pinProp(_ p: Prop) {
        guard p.kind == .fixed, spawned else { return }
        placeSrc[p.id] = .fresh                // 0.14.30: 사람이 놓은(옮긴) 자리 · 고정점 없던 물건을 고정한 자리 — 저장해도 되는 자리
        let m = PlaySession.pose(SIMD3<Float>(p.pos.x, room.floorY ?? p.pos.y, p.pos.z), yaw: PlaySession.yawOf(p.entity.transformMatrix(relativeTo: nil)))
        let key = p.id
        let old = propAnchor[key]
        // 0.13.55: 예전 고정점은 바로 떼어 냄 — 새 고정점이 만들어지는 동안(비동기) 예전 고정점 소식이 오면 물건을 예전 자리로 끌어가,
        // 패드를 놓으면 놓은 곳이 아니라 '정해진 자리'처럼 옛 자리 근처로 옮겨지곤 했음
        if let o = old { propAnchor[key] = nil; anchorM[o] = nil; anchorApplied[o] = nil }
        // 0.14.11: 새 고정점이 만들어지는 동안(비동기) 또 옮겨 놓으면, 먼저 시작한 것이 나중에 끝나 앞 자리 고정점이 남을 수 있었음 —
        // 그러면 다음에 켜거나 고정점이 조금 고쳐질 때 패드가 앞서 놓았던 자리로 감. 가장 나중에 부른 것만 붙임
        pinGen[key, default: 0] += 1
        let gen = pinGen[key]!
        adding += 1
        let name = (Catalog.item(p.item)?.name ?? p.base) + (ownerPet(p).map { "(\($0.name))" } ?? "")
        Task {
            // 0.14.27: 예전 고정점을 먼저 지우고 새로 만듦 — 전엔 새 고정점이 만들어진 뒤에만 예전 것을 지워, 새로 만들기를 실패하면 예전 것이 기기에
            // 남은 채(쓰지도 않음) 물건은 고정점 없이 남았음
            if let o = old { await room.removeAnchor(o) }
            var got: UUID?
            var why: String?
            for k in 0..<3 {
                let r = await room.addAnchorWhy(m)
                got = r.id; why = r.why
                if got != nil || pinGen[key] != gen { break }
                if k < 2 { try? await Task.sleep(nanoseconds: 2_000_000_000) }      // 공간 추적이 잠깐 멈춘 때 등 — 2초 뒤 다시
            }
            adding -= 1
            guard let id = got else {
                if pinGen[key] == gen {
                    AnomalyLog.shared.note(AnomalyLog.place, "\(name) 고정점 못 만듦 (세 번) · \(why ?? "?") — 다음에 켤 때 집 기준 저장 자리에 놓임")
                    unanchored.insert(key)
                }
                return
            }
            guard prop(key) != nil, pinGen[key] == gen else { await room.removeAnchor(id); return }
            propAnchor[key] = id
            anchorM[id] = m
            anchorApplied[id] = m
            unanchored.remove(key)
            savePins()
        }
    }
    /// 0.14.27 고정점을 못 만든 바닥 물건 (함께하는 동안 30초마다 다시 해 봄)
    @ObservationIgnored private var unanchored: Set<String> = []
    @ObservationIgnored private var repinAt: Double = 0
    private func retryPins() {
        guard spawned, now > repinAt, !unanchored.isEmpty, adding == 0 else { return }
        repinAt = now + 30
        for k in unanchored { if let p = prop(k), p.heldBy == nil { pinProp(p) } else { unanchored.remove(k) } }
    }

    @ObservationIgnored private var pinGen: [String: Int] = [:]

    // MARK: 0.14.30 바닥 물건 자리의 출처 (FamCore ItemPlace — 형선님 12/20 4번 '나갔다 들어오면 일부 물건 자리가 바뀜')
    /// 바닥 물건마다 이번에 놓인 자리가 어디서 왔는지. 예비 자리(곁 물건 기준·집 기준)에 놓인 채 아무도 안 옮긴 물건은 저장 값을 그대로 둠
    @ObservationIgnored private var placeSrc: [String: ItemPlace.Source] = [:]
    @ObservationIgnored private var untrackedNoted: Set<UUID> = []
    /// 바닥 물건 자리 (세계 x·z·방향)
    private func placePose(_ p: Prop) -> ItemPlace.Pose {
        ItemPlace.Pose(p.pos.x, p.pos.z, PlaySession.yawOf(p.entity.transformMatrix(relativeTo: nil)))
    }
    private static func placePose(_ m: simd_float4x4) -> ItemPlace.Pose { ItemPlace.Pose(m.columns.3.x, m.columns.3.z, yawOf(m)) }
    /// 제 고정점을 찾은 바닥 물건들의 지금 자리 (곁 물건 기준 자리의 기준이 됨)
    private func foundFixed() -> [String: ItemPlace.Pose] {
        var out: [String: ItemPlace.Pose] = [:]
        for q in props where q.kind == .fixed && q.heldBy == nil {
            if let aid = propAnchor[q.id], let m = anchorM[aid] { out[q.id] = PlaySession.placePose(m) }
        }
        return out
    }
    /// 저장된 '곁 바닥 물건 기준' 자리 (기준 물건 열쇠, 그 기준 자리)
    private func savedRel(_ id: String) -> (ref: String, r: ItemPlace.Pose)? {
        guard let k = home.layout.keys.first(where: { $0.hasPrefix("_rel:" + id + "|") }), let l = home.layout[k], l.count >= 4 else { return nil }
        return (String(k.dropFirst(("_rel:" + id + "|").count)), ItemPlace.Pose(l[0], l[2], l[3]))
    }

    private func unpinProp(_ key: String) {
        guard let id = propAnchor[key] else { return }
        propAnchor[key] = nil
        anchorM[id] = nil
        anchorApplied[id] = nil
        savePins()
        Task { await room.removeAnchor(id) }
    }

    private func savePins() { savePlace() }

    // MARK: 0.14.45 장소마다 배치 (규칙은 FamCore Places)
    private func placeBag() -> FamPlaces.Bag {
        FamPlaces.Bag(placed: home.placed, poops: home.poops, poopBy: home.poopBy, pets: fam.pets.map { $0.key })
    }
    private func applyBag(_ b: FamPlaces.Bag) {
        var h = home
        h.placed = b.placed
        h.poops = b.poops
        h.poopBy = b.poopBy
        home = h
    }
    /// 지금 있는 곳의 기록 저장 (물건을 다 놓은 뒤에만 — 그 전엔 가족 살림이 아직 다른 곳 것일 수 있음)
    private func savePlace() {
        guard spawned, let h = homeId, places.now == h else { return }
        places.update(h, pins: propAnchor, layout: home.layout, placeBag(), t: Date().timeIntervalSince1970)
        PlaceStore.save(places)
    }
    /// 사람이 이 물건을 놓거나 치움 (갈라진 곳을 합칠 때 어느 쪽 자리를 쓸지)
    private func touchPlace(_ key: String) {
        guard let h = homeId else { return }
        places.touched(h, key, t: Date().timeIntervalSince1970)
    }
    /// 고정점이 보이는 곳 가운데 이번에 쓸 곳
    private func pickHome() {
        guard !spawned, !makingHome, !homeNew, let h = places.choose(Set(placeM.keys)), let m = placeM[h] else { return }
        homeId = h
        homeM = m
        homeFirstAt = placeFirst[h] ?? CACurrentMediaTime()
        homeMovedAt = placeMoved[h] ?? homeFirstAt
        propAnchor = places.place(h)?.pins ?? [:]
        canRehome = false
    }
    /// 물건을 놓기 직전: 이 곳의 꺼내 둔 물건·자리·똥을 가족 살림에 넣음
    private func enterPlace() {
        guard let h = homeId, places.has(h) else { return }
        let last = places.now
        applyBag(places.enter(h, placeBag(), owned: { home.has($0) }, t: Date().timeIntervalSince1970))
        propAnchor = places.place(h)?.pins ?? [:]
        home.layout = places.place(h)?.layout ?? [:]
        var which = "지난번과 같은 곳"
        if homeNew { which = "새로 자리 잡은 곳" } else if last != h { which = "지난번과 다른, 전에 와 본 곳" }
        placeLines.append("기억한 장소 \(places.list.count)곳 · 이번엔 \(which) · 꺼내 둔 물건 \(home.placed.count)개")
        if last != h { PlaceStore.save(places); Store.save(family: fam, force: true) }
    }
    /// 기록 '물건 자리' 칸에 남길 줄 (기록은 물건을 다 놓은 뒤에 시작하므로 모아 두었다가)
    @ObservationIgnored private var placeLines: [String] = []
    private func notePlaces() {
        for l in placeLines { AnomalyLog.shared.note(AnomalyLog.place, l) }
        placeLines = []
    }
    private func placeSettled(_ id: UUID, _ hold: Double) -> Bool { placeM[id] != nil && now - (placeMoved[id] ?? now) > hold }

    /// 두 곳의 집 고정점이 함께 보이면 같은 곳이 둘로 갈라진 것(잠깐 못 찾은 사이 새로 자리 잡음) → 먼저 만든 쪽으로 합침
    @discardableResult
    private func mergeSeen(_ hold: Double) -> Bool {
        guard let h = homeId, places.has(h), placeSettled(h, hold),
              let o = placeM.keys.first(where: { $0 != h && places.has($0) && placeSettled($0, hold) }),
              let om = placeM[o], let hm = (spawned ? homeApplied : nil) ?? homeM else { return false }
        if spawned { saveLayout() }
        let spots: [UUID: FamPlaces.Spot] = [h: .init(pose: PlaySession.placePose(hm), y: hm.columns.3.y), o: .init(pose: PlaySession.placePose(om), y: om.columns.3.y)]
        guard let r = places.merge(h, o, spots: spots, placeBag(), t: Date().timeIntervalSince1970) else { return false }
        let moved = r.newer == h ? r.keys.subtracting(r.fromNewer) : r.fromNewer       // 지금 곳이 아닌 쪽 자리를 쓰게 된 물건
        if r.keep != h {
            homeId = r.keep
            homeM = om
            homeFirstAt = placeFirst[o] ?? now
            homeMovedAt = placeMoved[o] ?? now
            if spawned { homeApplied = om }
        }
        homeNew = false
        propAnchor = places.place(r.keep)?.pins ?? [:]
        home.layout = places.place(r.keep)?.layout ?? [:]
        if places.now == r.keep { applyBag(r.bag) }
        for d in r.drop {
            anchorM[d] = nil; anchorApplied[d] = nil; placeM[d] = nil
            Task { await room.removeAnchor(d) }
        }
        PlaceStore.save(places)
        placeLines.append("같은 곳이 둘로 갈라져 있어 합침 · 다른 쪽 자리로 간 물건 \(moved.count)개 · 남은 장소 \(places.list.count)곳")
        if spawned { putMerged(moved); notePlaces() }
        Store.save(family: fam, force: true)
        return true
    }

    /// 함께하는 중에 합쳤을 때: 다른 쪽 자리를 쓰게 된 물건만 옮김 (장난감은 있는 자리 그대로, 옮기는 물건 위의 팸은 함께)
    private func putMerged(_ moved: Set<String>) {
        guard let fy = room.floorY else { return }
        for p in props where moved.contains(p.id) && !home.placed.contains(p.id) { removeProp(p) }
        // 제 고정점을 찾은 것부터 (나머지는 그 곁 물건 기준으로)
        let ids = home.placed.filter { moved.contains($0) }
        let found = ids.filter { k in propAnchor[k].flatMap { anchorM[$0] } != nil }
        var repin: [Prop] = []
        for id in found + ids.filter({ !found.contains($0) }) {
            let here = prop(id)
            let p = here ?? Prop(id)
            if here != nil && p.kind != .fixed { continue }
            let pin = propAnchor[id].flatMap { anchorM[$0] }
            let saved = home.layout[id].flatMap { toWorld($0) }.map { ItemPlace.Pose($0.0.x, $0.0.z, $0.1) }
            let rel = p.kind == .fixed ? savedRel(id) : nil
            guard let got = ItemPlace.resolve(anchor: pin.map { PlaySession.placePose($0) }, rel: rel, found: foundFixed(), home: saved) else {
                if here == nil { placeNew(id) }
                continue
            }
            let at = SIMD3<Float>(got.0.x, fy, got.0.z)
            if here == nil {
                add(p, at: p.kind == .fixed ? at : at + SIMD3<Float>(0, 0.05, 0), yaw: got.0.yaw)
                fillFromState(p)
            } else {
                let before = PlaySession.pose(p.pos, yaw: PlaySession.yawOf(p.entity.transformMatrix(relativeTo: nil)))
                let on = dogs.filter { $0.entity.isEnabled && $0.isOn(p) }
                p.entity.setPosition(at, relativeTo: nil)
                p.entity.setOrientation(Q.ry(got.0.yaw), relativeTo: nil)
                if Prop.stillOn {
                    if p.kind == .fixed { carryToys(on: p, PlaySession.pose(p.pos, yaw: got.0.yaw) * before.inverse) } else { rouse(p, .place); toyWatch.rebase() }
                }
                for d in on { d.shift(PlaySession.pose(at, yaw: got.0.yaw) * before.inverse) }
            }
            guard p.kind == .fixed else { continue }
            if let aid = propAnchor[id] {
                placeSrc[id] = got.1
                if let m = anchorM[aid] { anchorApplied[aid] = m }
            } else { placeSrc[id] = .fresh; repin.append(p) }
        }
        for p in props.filter({ $0.id == "poop" }) { removeProp(p) }
        spawnPoops(base: homeM.map { SIMD3<Float>($0.columns.3.x, fy, $0.columns.3.z) } ?? userPos)
        settleFixed()
        for p in repin { pinProp(p) }
        if !moved.isEmpty { toast("전에 맞춰 둔 자리를 찾아 그 자리로 되돌렸어요") }
        saveLayout()
        publish()
    }

    /// 1초마다: 뒤늦게 다른 곳의 고정점이 보이는지. 손에 들고 있거나 산책·탐험·스캔 중엔 미룸
    private func mergeTick() {
        guard placeM.count > 1, now > mergeAt else { return }
        mergeAt = now + 1
        guard spawned, !makingHome, adding == 0, outPid == nil, !hiddenForWalk, scan == nil, scoops.isEmpty,
              !props.contains(where: { $0.heldBy != nil || $0.inMouth }) else { return }
        mergeSeen(3)
    }

    private func makeHome() {
        guard !makingHome, let fy = room.floorY, headOK else { return }
        makingHome = true
        canRehome = false
        let f = userFwd
        // 내 앞 1.1m 근처, 둘레 35cm 가 빈 바닥이면서 위가 트인(탁자·가구 밑이 아닌) 자리
        let want = SIMD2<Float>(userPos.x + f.x * 1.1, userPos.z + f.z * 1.1)
        let q = clearSpot(near: want, half: 0.35, within: 1.4) ?? want
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4<Float>(q.x, fy, q.y, 1)
        Task {
            let id = await room.addAnchor(m)
            makingHome = false
            guard !ended else { return }
            // 0.14.45: 만드는 사이 전에 있던 곳을 찾았으면 새로 잡지 않고 그 곳으로
            pickHome()
            if homeM != nil {
                if let id { await room.removeAnchor(id) }
                return
            }
            // 고정점을 못 만들면 아무것도 바꾸지 않고 다시 누르게 함 (공간 인식을 허락하지 않은 때와 맨 처음은 저장 없이 그냥 놓음)
            if id == nil && room.sensingOK && !places.list.isEmpty {
                toast("자리를 잡지 못했어요 · 잠시 뒤 다시 눌러 주세요")
                return
            }
            let t = CACurrentMediaTime()
            homeId = id
            if let id {
                applyBag(places.make(id, placeBag(), t: Date().timeIntervalSince1970))
                placeM[id] = m; placeFirst[id] = t; placeMoved[id] = t
                PlaceStore.save(places)
                Store.save(family: fam, force: true)
            }
            // 물건은 이 자리에 새로 놓음. 다른 곳의 자리와 고정점은 places 에 그대로 남아 있음
            propAnchor = [:]
            home.layout = [:]
            homeM = m
            homeApplied = nil
            homeFirstAt = t
            homeMovedAt = t
            homeNew = true
        }
    }

    /// 사람이 고른 새 자리 (지난 자리를 찾지 못했을 때만)
    func rehome() {
        guard homeM == nil, !makingHome else { return }
        makeHome()
    }

    /// 바닥에 물건을 둘 만한 자리: 길찾기 칸이 비어 있고, 가운데·네 모서리 위로 1.5m 안에 가구가 없음(탁자·소파 밑 아님)
    func clearSpot(near want: SIMD2<Float>, half: Float, within: Float, also: ((SIMD2<Float>) -> Bool)? = nil) -> SIMD2<Float>? {
        guard let fy = room.floorY else { return nil }
        func clear(_ q: SIMD2<Float>) -> Bool {
            if let f = also, !f(q) { return false }
            if !(room.nav.open || room.nav.walkable(q.x, q.y)) { return false }
            for (dx, dz) in [(Float(0), Float(0)), (half, half), (-half, half), (half, -half), (-half, -half)] {
                let p = SIMD3<Float>(q.x + dx, fy, q.y + dz)
                if !(room.nav.open || room.nav.walkable(p.x, p.z)) { return false }
                if let top = surfaceBelow(p, from: fy + 1.5, roomOnly: true), top > fy + 0.04 { return false }
            }
            return true
        }
        if clear(want) { return want }
        // 같은 거리라면 나와 가까운 쪽부터 (0.9 까지 늘 +x 쪽부터 찾아 자리가 한쪽으로 치우쳤음)
        let me = SIMD2<Float>(userPos.x, userPos.z)
        var r: Float = 0.12
        while r <= within {
            let n = max(8, Int(2 * Float.pi * r / 0.12))
            var cands: [SIMD2<Float>] = []
            for i in 0..<n {
                let a = Float(i) / Float(n) * 2 * .pi
                cands.append(want + SIMD2<Float>(cos(a), sin(a)) * r)
            }
            cands.sort { simd_distance($0, me) < simd_distance($1, me) }
            for q in cands where clear(q) { return q }
            r += 0.12
        }
        return nil
    }

    /// 볼일·자국 금지 물건 (0.14.65): 볼일 보는 곳(패드·화장실)만 빼고 모든 바닥 살림. 산책·탐험으로 숨긴 동안에도 셈 (돌아오면 그 자리에 있으므로)
    private func messBan(_ p: Prop) -> Bool { p.kind == .fixed && !Catalog.pottyPlaces.contains(p.base) }
    /// 바닥 살림이 차지하는 네모 (놓인 방향대로, 그린 모양 크기 그대로)
    private func messArea(_ p: Prop) -> Mess.Area {
        let b = p.entity.visualBounds(relativeTo: p.entity)
        let m = p.entity.transformMatrix(relativeTo: nil)
        let c = m * SIMD4<Float>((b.min.x + b.max.x) / 2, 0, (b.min.z + b.max.z) / 2, 1)
        return Mess.Area(c: SIMD2<Float>(c.x, c.z), yaw: PlaySession.yawOf(m), h: SIMD2<Float>(max(0, b.max.x - b.min.x), max(0, b.max.z - b.min.z)) / 2)
    }
    private func messAreas() -> [Mess.Area] { props.filter { $0.heldBy == nil && messBan($0) }.map { messArea($0) } }

    /// 여기에 볼일을 봐도 되는지 (0.13.91): 쉬는 곳·먹는 곳 둘레 margin 밖이어야 — 쿠션·하우스 위에 쌌음
    /// (자리 고르기가 한 화면에 수백 번 물으므로 살림 네모는 화면마다 한 번만 잼)
    func pottyOK(_ q: SIMD2<Float>, margin: Float) -> Bool {
        if messAreasAt != now { messAreasAt = now; messAreasNow = messAreas() }
        return Mess.clear(q, r: margin, messAreasNow)
    }
    @ObservationIgnored private var messAreasAt: Double = -1
    @ObservationIgnored private var messAreasNow: [Mess.Area] = []

    /// 자국을 놓을 자리 (0.14.65 — 모든 길이 여기를 지남): 쉬는 곳·먹는 곳 위면 가장 가까운 빈 바닥. keep = 이미 정해진 자리라 괜찮으면 그대로
    func messPlace(_ id: String, _ want: SIMD2<Float>, keep: Bool, except me: Prop? = nil) -> SIMD2<Float> {
        let nav = room.nav
        return Mess.place(want, r: Mess.radius(id), rest: messAreas(), avoid: pottyAreas(), others: messSpots(except: me), keep: keep,
                          walk: { q in nav.open || nav.walkable(q.x, q.y) }, open: { q in self.openAbove(q) })
    }
    private func pottyAreas() -> [Mess.Area] { props.filter { $0.heldBy == nil && Catalog.pottyPlaces.contains($0.base) }.map { messArea($0) } }
    private func messSpots(except me: Prop?) -> [SIMD2<Float>] { props.filter { $0.kind == .mess && $0 !== me }.map { SIMD2<Float>($0.pos.x, $0.pos.z) } }
    /// 이 바닥 위 1.5m 안이 트였는지 (탁자·가구 밑이 아님)
    private func openAbove(_ q: SIMD2<Float>) -> Bool {
        guard let fy = room.floorY else { return true }
        for (dx, dz) in [(Float(0), Float(0)), (0.06, 0.06), (-0.06, 0.06), (0.06, -0.06), (-0.06, -0.06)] {
            if let top = surfaceBelow(SIMD3<Float>(q.x + dx, fy, q.y + dz), from: fy + 1.5, roomOnly: true), top > fy + 0.04 { return false }
        }
        return true
    }
    /// 살림이 있는 구역 안인지 (0.14.81 — 팸이 바닥에 실수할 자리를 고를 때. 화면마다 한 번만 잰 네모로)
    func nearHome(_ q: SIMD2<Float>) -> Bool {
        if messAreasAt != now { messAreasAt = now; messAreasNow = messAreas() }
        return Mess.inHome(q, messAreasNow)
    }

    /// 0.14.81: 켤 때(와 멈췄다 돌아온 뒤) 남아 있던 똥을 방을 알아본 20초 뒤 한 번 봄 — 걸어서 닿지 않거나 살림 구역 밖이면 치울 수 있는 자리로.
    /// 저장 자리는 집 고정점 하나에서 잰 것이라 켤 때마다 조금씩 어긋날 수 있었고, 벽 너머·복도 끝에 놓여도 다시 보는 곳이 없어 며칠씩 남았음
    @ObservationIgnored private var messRescueAt: Double?
    private func rescueMess() {
        guard let t = messRescueAt, now > t, spawned, outPid == nil, !hiddenForWalk else { return }
        let nav = room.nav
        guard nav.ready, !nav.open, !nav.savedOnly else { messRescueAt = now + 20; return }
        messRescueAt = nil
        let poops = props.filter { p in p.id == "poop" && p.heldBy == nil && !scoops.contains(where: { $0.poop === p }) }
        guard !poops.isEmpty else { return }
        // 사람·팸이 있는 데서 걸어서 닿는 칸 (물건·사람 둘레는 빼고 방만)
        let ex = nav.extra, bd = nav.body
        nav.extra = []; nav.body = []
        var region = Set<Int>()
        for q in [SIMD2<Float>(userPos.x, userPos.z)] + dogs.filter({ $0.entity.isEnabled }).map({ SIMD2<Float>($0.pos.x, $0.pos.z) }) {
            if let c = nav.nearest(q.x, q.y, r: 6), !region.contains(c) { region.formUnion(nav.flood(from: q)) }
        }
        let cells = poops.map { p in nav.nearest(p.pos.x, p.pos.z, r: 3).map { region.contains($0) } ?? false }
        nav.extra = ex; nav.body = bd
        guard region.count > 400 else { messRescueAt = now + 20; return }              // 바닥을 2.5㎡ 도 못 알아봄 → 더 기다림
        let rest = messAreas(), pots = pottyAreas()
        var moved = false
        for (i, p) in poops.enumerated() {
            let c = SIMD2<Float>(p.pos.x, p.pos.z)
            let far = (rest + pots).map { $0.dist(c) }.min() ?? 0
            guard let q = Mess.rescue(c, r: Mess.radius(p.id), items: rest + pots, rest: rest, avoid: pots, others: messSpots(except: p),
                                      reach: { q in nav.index(q.x, q.y).map { region.contains($0) } ?? false }, near: { _ in cells[i] },
                                      open: { q in self.openAbove(q) }) else {
                if !cells[i] || far >= Mess.homeR { noteCare("똥 자리 · \(fam.pet(p.messBy)?.name ?? "?") 것이 치우기 어려운 곳(\(cells[i] ? "닿음" : "걸어서 못 감") · 살림에서 \(Int(far * 100))cm)인데 옮길 바닥을 못 찾음") }
                continue
            }
            noteCare("똥 자리 · \(fam.pet(p.messBy)?.name ?? "?") 것이 치우기 어려운 곳(\(cells[i] ? "닿음" : "걸어서 못 감") · 살림에서 \(Int(far * 100))cm) → 살림 곁으로 \(Int((simd_distance(c, q) * 100).rounded()))cm 옮김")
            p.entity.setPosition(SIMD3<Float>(q.x, restY(p, q.x, q.y), q.y), relativeTo: nil)
            moved = true
        }
        if moved { messSig = []; saveLayout() }
    }

    /// 0.14.78: 똥의 수를 공간에 보이는 똥과 맞춤 — 2초 넘게 다르면 보이는 쪽으로 고치고 기록에 남김 (규칙은 FamCore Mess.settle)
    @ObservationIgnored private var poopOffAt: Double?
    private func settlePoops() {
        guard spawned, simClock == nil else { return }
        let shown = props.filter { p in p.id == "poop" && !scoops.contains(where: { $0.poop === p }) }.map(\.messBy)
        guard let r = Mess.settle(count: home.poops, by: home.poopBy, shown: shown) else { poopOffAt = nil; return }
        guard let t = poopOffAt else { poopOffAt = now; return }
        guard now - t > 2 else { return }
        poopOffAt = nil
        noteCare("똥 수가 안 맞아 고침 · 저장 \(home.poops) → 보이는 것 \(r.count)")
        var h = home
        h.poops = r.count
        h.poopBy = r.by
        home = h
        saveLayout()
        Store.save(family: fam, force: true)
    }

    /// 놓인 자국이 쉬는 곳·먹는 곳 위가 되지 않게 (0.14.65): 살림이나 자국의 자리가 달라진 화면마다 다시 봄 — 사람이 잠자리를 똥 위에 놓음,
    /// 팸이 잠자리를 끌어 옮김, 고정점을 늦게 찾거나 집 자리가 고쳐져 살림이 옮겨짐, 새 살림이 생김, 장소를 바꿈. 어느 길이든 결과로 걸림
    @ObservationIgnored private var messSig: [SIMD4<Float>] = []
    private func keepMessOff() {
        guard props.contains(where: { $0.kind == .mess }) else { return }
        var sig: [SIMD4<Float>] = []
        for p in props where p.heldBy == nil && (p.kind == .mess || messBan(p)) {
            let m = p.entity.transformMatrix(relativeTo: nil)
            sig.append(SIMD4<Float>(m.columns.3.x, m.columns.3.z, m.columns.2.x, m.columns.2.z))
        }
        if sig == messSig { return }
        messSig = sig
        let rest = messAreas()
        var moved = false
        for p in props.filter({ $0.kind == .mess }) where p.heldBy == nil {
            if scoops.contains(where: { $0.poop === p }) { continue }                       // 봉투로 들어가는 중
            let c = SIMD2<Float>(p.pos.x, p.pos.z)
            if Mess.clear(c, r: Mess.radius(p.id), rest) { continue }
            // 닦는 중인 웅덩이는 손을 따라 조금 끌림 — 다 닦거나 손을 뗀 뒤 봄
            if p.id == "pee", props.contains(where: { $0.id == "padsheet" && $0.heldBy != nil && simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), c) < 0.25 }) { messSig = []; continue }
            let q = messPlace(p.id, c, keep: true, except: p)
            noteMess(p.id, "놓인 뒤 살림이 그 위로 옴", c, q)
            p.entity.setPosition(SIMD3<Float>(q.x, restY(p, q.x, q.y), q.y), relativeTo: nil)
            moved = true
        }
        if moved { messSig = []; saveLayout() }
    }
    /// 자국 자리를 옮겼으면 어느 길이었는지 기록 (돌봄·배변 칸)
    private func noteMess(_ id: String, _ why: String, _ a: SIMD2<Float>, _ b: SIMD2<Float>) {
        guard simd_distance(a, b) > 0.005 else { return }
        let on = props.first { $0.heldBy == nil && messBan($0) && messArea($0).dist(a) < Mess.radius(id) }
        noteCare("\(id == "poop" ? "똥" : "오줌") 자리 · \(why) → \(on.map { placeName($0) + " 위라 " } ?? "")\(Int((simd_distance(a, b) * 100).rounded()))cm 옮김")
    }

    /// 볼일 봐도 되는 가장 가까운 바닥 (0.14.1): c 에서 8cm 씩 넓혀 가며, 쉬는 곳·먹는 곳 둘레 밖이고 걸을 수 있는 자리
    func pottySpot(near c: SIMD2<Float>, margin: Float, maxR: Float = 1.5) -> SIMD2<Float>? {
        func ok(_ q: SIMD2<Float>) -> Bool {
            return pottyOK(q, margin: margin) && (room.nav.open || room.nav.walkable(q.x, q.y))
        }
        if ok(c) { return c }
        var r: Float = 0.08
        while r <= maxR {
            let n = max(8, Int(2 * Float.pi * r / 0.08))
            for i in 0..<n {
                let a = Float(i) / Float(n) * 2 * .pi
                let q = c + SIMD2<Float>(cos(a), sin(a)) * r
                if ok(q) { return q }
            }
            r += 0.08
        }
        return nil
    }

    /// 0.14.66 좁은 틈용 비켜 갈 원: 물건 여유를 모든 팸 같은 14cm 대신 그 팸 몸 폭에 맞춤 (Dog.travelCore 가 보통 여유로 길이 없을 때만 씀)
    @ObservationIgnored private var navItems: [Placed] = []
    @ObservationIgnored private var navOther: [(c: SIMD2<Float>, r: Float)] = []
    func navTight(_ pad: Float) -> [(c: SIMD2<Float>, r: Float)] {
        return navOther + navItems.flatMap { Fit.navCircles($0, pad: pad) }
    }

    private func note(_ s: String) {
        if toastMain && toastText != nil && now < toastUntil { return }       // 안내가 떠 있으면 가리지 않음
        toastMain = false
        if toastText != s { toastText = s }
        toastUntil = now + 1
    }

    /// 시작 순서: 머리 자리 → 바닥(바닥 면을 알아볼 때까지, 8초 넘으면 어림) → 집 자리(아는 곳을 기다림, 처음이면 새로) → 놓기
    private func stepStart() {
        guard headOK else { return }
        // 시작 안내는 한 가지 말로 (0.13.16: '바닥을 찾는 중' → '지난번 자리를 찾는 중' → '지난 자리를 맞추는 중'이 1~2초씩 바뀌며 떠
        // 무엇인지 읽을 수도 없었음). 1.5초 안에 끝나면 아무것도 띄우지 않음. 지난 자리를 못 찾아 내가 정해야 할 때만 따로 알림
        guard room.floorY != nil, room.floorFromPlane || now - startAt > 8 || !room.sensingOK else { startNote(); return }
        if homeM == nil {
            guard !makingHome else { return }
            if !places.list.isEmpty {
                // 아는 곳: 찾을 때까지 기다림 (저절로 새로 잡지 않음)
                if homeLost || now > homeWaitUntil {
                    canRehome = true
                    note("맞춰 둔 자리를 찾고 있어요 · 주변을 천천히 둘러봐 주세요\n처음 온 곳이면 새로 자리를 잡아 주세요. 다른 곳의 배치는 그대로 남아요")
                } else { startNote() }
                return
            }
            if !(room.nav.ready || now - startAt > 12) { startNote(); return }
            makeHome()
            return
        }
        // 지난 자리: 비전프로가 방을 다시 알아보며 고정점을 고치는 동안은 기다림 (1.5초 동안 1cm 넘게 안 움직이면, 길어도 10초)
        if !homeNew && !(now - homeMovedAt > 1.5 || now - homeFirstAt > 10) { startNote(); return }
        if !homeNew { while mergeSeen(1.5) {} }          // 0.14.45: 같은 곳이 둘로 갈라져 있으면 놓기 전에 합침
        spawnAll()
    }
    private func startNote() { if now - startAt > 1.5 { note("공간을 알아보는 중 · 주변을 천천히 둘러봐 주세요") } }

    private func toWorld(_ l: [Float]) -> (SIMD3<Float>, Float)? {
        guard let m = homeM, l.count >= 4, !homeNew else { return nil }
        let w = m * SIMD4<Float>(l[0], l[1], l[2], 1)
        let hy = atan2(m.columns.2.x, m.columns.2.z)
        return (SIMD3<Float>(w.x, w.y, w.z), l[3] + hy)
    }

    /// 장난감 자리를 '가장 가까운, 제 고정점을 찾은 바닥 물건' 기준으로도 저장 (0.13.52).
    /// 장난감은 집 고정점 하나에만 기대 저장돼, 다시 켰을 때 그 하나가 조금만 틀어져도(돌아감은 멀수록 커짐) 다른 방까지 엉뚱한 곳에 놓였음 —
    /// 저마다 고정점을 가진 바닥 물건(그릇·잠자리·화장실 등)은 제자리인데 장난감만 흩어졌던 까닭. 임시 집인 동안에도 이것은 저장함
    private func relLayout() -> [String: [Float]] {
        var out: [String: [Float]] = [:]
        let refs = props.filter { $0.kind == .fixed && $0.heldBy == nil && (propAnchor[$0.id].flatMap { anchorM[$0] } != nil) }
        guard !refs.isEmpty else { return out }
        for p in props where (p.kind == .toy || PlaySession.keepOut.contains(p.item)) && p.heldBy == nil && !p.inMouth {
            guard let r = refs.min(by: { simd_distance($0.pos, p.pos) < simd_distance($1.pos, p.pos) }) else { continue }
            let rm = PlaySession.pose(r.pos, yaw: PlaySession.yawOf(r.entity.transformMatrix(relativeTo: nil)))
            let l = rm.inverse * SIMD4<Float>(p.pos.x, p.pos.y, p.pos.z, 1)
            let f = p.entity.orientation(relativeTo: nil).act(SIMD3<Float>(0, 0, 1))
            out["_rel:" + p.id + "|" + r.id] = [l.x, l.y, l.z, atan2(f.x, f.z) - PlaySession.yawOf(rm)]
        }
        // 0.14.30: 바닥 물건도 가장 가까운 (제 고정점을 찾은) 다른 바닥 물건 기준 자리를 저장 — 다음에 제 고정점을 못 찾으면 이 자리로 (ItemPlace).
        // 예비 자리에 놓인 채 아무도 안 옮긴 물건은 새로 쓰지 않고 예전 값을 그대로 (saveLayout 이 옮겨 담음)
        let found = foundFixed()
        for p in props where p.kind == .fixed && p.heldBy == nil {
            if ItemPlace.keepsSaved(placeSrc[p.id] ?? .anchor, touched: false) { continue }
            let me = placePose(p)
            guard let r = ItemPlace.nearestRef(p.id, at: me, refs: found), let rp = found[r] else { continue }
            let l = ItemPlace.relative(me, to: rp)
            out["_rel:" + p.id + "|" + r] = [l.x, 0, l.z, l.yaw]
        }
        return out
    }
    /// 0.14.30: 예비 자리에 놓인 채 아무도 안 옮긴 바닥 물건의 예전 저장 값들 (집 기준 자리와 곁 물건 기준 자리) — 저장할 때 그대로 옮겨 담음
    private func keptLayout() -> [String: [Float]] {
        var out: [String: [Float]] = [:]
        for p in props where p.kind == .fixed && ItemPlace.keepsSaved(placeSrc[p.id] ?? .anchor, touched: false) {
            for (k, v) in home.layout where k == p.id || k.hasPrefix("_rel:" + p.id + "|") { out[k] = v }
        }
        return out
    }
    /// 저장된 '바닥 물건 기준' 장난감 자리 → 지금 세계 자리 (그 바닥 물건이 제 고정점을 찾았을 때만)
    private func relWorld(_ id: String) -> (SIMD3<Float>, Float, String)? {
        guard let k = home.layout.keys.first(where: { $0.hasPrefix("_rel:" + id + "|") }), let l = home.layout[k], l.count >= 4 else { return nil }
        let ref = String(k.dropFirst(("_rel:" + id + "|").count))
        guard let aid = propAnchor[ref], let m = anchorM[aid] else { return nil }
        let fy = room.floorY ?? m.columns.3.y
        let rm = PlaySession.pose(SIMD3<Float>(m.columns.3.x, fy, m.columns.3.z), yaw: PlaySession.yawOf(m))
        let w = rm * SIMD4<Float>(l[0], l[1], l[2], 1)
        return (SIMD3<Float>(w.x, w.y, w.z), l[3] + PlaySession.yawOf(rm), ref)
    }
    /// 다시 켠 뒤, 기준 바닥 물건의 고정점을 늦게 찾으면 그때 옮길 장난감 (켠 뒤 40초 안, 아무도 건드리지 않은 것만)
    @ObservationIgnored private var relPending: [String: String] = [:]
    @ObservationIgnored private var relPendingUntil: Double = 0

    private func saveLayout() {
        guard spawned else { return }
        let rel = relLayout()
        let kept = keptLayout()
        guard let m = homeApplied ?? homeM else { return }
        let inv = m.inverse
        let hy = atan2(m.columns.2.x, m.columns.2.z)
        var lay: [String: [Float]] = [:]
        for p in props where p.kind == .fixed || p.kind == .toy || PlaySession.keepOut.contains(p.item) {
            let w = p.pos
            let l = inv * SIMD4<Float>(w.x, w.y, w.z, 1)
            let f = p.entity.orientation(relativeTo: nil).act(SIMD3<Float>(0, 0, 1))
            lay[p.id] = [l.x, l.y, l.z, atan2(f.x, f.z) - hy]
        }
        for d in dogs where d.entity.isEnabled {
            let l = inv * SIMD4<Float>(d.pos.x, d.pos.y, d.pos.z, 1)
            lay["_dog:" + petKey(d.pid)] = [l.x, 0, l.z, d.yaw - hy]
        }
        // 똥의 기준은 물건이 지금 놓인 자리 (고정점 어림이 함께하는 동안 조금 바뀌어도 물건은 그대로 있으므로)
        var poopRefs: [String: ItemPlace.Pose] = [:]
        for k in foundFixed().keys { if let q = prop(k) { poopRefs[k] = placePose(q) } }
        for (i, p) in props.filter({ $0.id == "poop" }).prefix(6).enumerated() {
            let w = p.pos
            let l = inv * SIMD4<Float>(w.x, w.y, w.z, 1)
            lay["_poop\(i)"] = [l.x, l.y, l.z, 0]
            // 0.14.81: 가장 가까운 (제 고정점을 찾은) 바닥 물건 기준 자리도 — 집 고정점 하나로 잰 자리는 켤 때마다 어긋나고, 어긋난 자리가 다시
            // 저장돼 점점 멀어질 수 있음 (바닥 물건은 0.14.30 에 고쳤는데 똥은 빠져 있었음)
            let me = ItemPlace.Pose(w.x, w.z, 0)
            if let r = ItemPlace.nearestRef("_poop\(i)", at: me, refs: poopRefs), let rp = poopRefs[r] {
                let k = ItemPlace.relative(me, to: rp)
                lay["_rel:_poop\(i)|" + r] = [k.x, 0, k.z, 0]
            }
        }
        for (k, v) in rel { lay[k] = v }
        // 0.14.30: 예비 자리에 놓인 채 아무도 안 옮긴 바닥 물건은 예전 저장 값 그대로 — 틀린 예비 자리가 저장으로 굳어 '나갔다 들어오면
        // 바뀐 그 자리'에 놓이던 것 (12/19 캣타워·계단)
        for (k, v) in kept { lay[k] = v }
        home.layout = lay
        savePlace()
    }

    /// 꺼내 둔 물건·팸들을 제자리에
    private func spawnAll() {
        guard let fy = room.floorY, homeM != nil else { return }
        enterPlace()
        spawned = true
        lastFloor = fy
        let f = userFwd, side = SIMD3<Float>(-f.z, 0, f.x)
        let base = homeM.map { SIMD3<Float>($0.columns.3.x, fy, $0.columns.3.z) } ?? (userPos + f * 1.1)
        // 처음 놓을 때: 첫 잠자리는 집 자리에, 나머지(다른 팸 잠자리 포함)는 그 둘레의 빈 바닥에 하나씩
        let ring: [(Float, Float)] = [(0.5, 0), (-0.5, 0), (0.5, 0.45), (-0.5, 0.45), (0, 0.55), (0.9, 0), (-0.9, 0), (0.9, 0.5), (-0.9, 0.5), (0, 1.0)]
        var k = 0
        var bedAtBase = false
        homeApplied = homeM
        var repin: [Prop] = []
        for id in home.placed {
            let p = Prop(id)
            var at = SIMD3<Float>(0, 0, 0), yaw: Float = 0
            if p.kind == .fixed, let aid = propAnchor[id], let m = anchorM[aid] {
                // 자기 고정점을 이미 찾음: 그 자리 그대로
                at = SIMD3<Float>(m.columns.3.x, fy, m.columns.3.z); yaw = PlaySession.yawOf(m)
                anchorApplied[aid] = m
                placeSrc[id] = .anchor
            } else if p.kind == .fixed, let rel = savedRel(id),
                      let got = ItemPlace.resolve(anchor: nil, rel: rel, found: foundFixed(), home: nil) {
                // 0.14.30: 제 고정점을 아직 못 찾은 바닥 물건 → 곁의 (제 고정점을 찾은) 바닥 물건 기준 저장 자리. 집 고정점 하나로 잰 자리는
                // 다시 켤 때 집 고정점이 조금만 돌아가도 멀리 있는 물건이 1m 넘게 어긋났음 (12/19 캣타워 103cm·계단 148cm)
                at = SIMD3<Float>(got.0.x, fy, got.0.z); yaw = got.0.yaw
                if propAnchor[id] == nil {
                    placeSrc[id] = .fresh                       // 고정점이 아예 없는 물건: 이 자리에 새로 고정 (아래 repin)
                    placeNotes.append("\(placeName(p)) 제 고정점 없음 → \(prop(rel.ref).map(placeName) ?? rel.ref) 기준 저장 자리")
                    repin.append(p)
                } else {
                    placeSrc[id] = got.1
                    placeNotes.append("\(placeName(p)) 제 고정점 기다림 → \(prop(rel.ref).map(placeName) ?? rel.ref) 기준 저장 자리 (저장 값은 그대로 둠)")
                }
            } else if p.kind == .toy || PlaySession.keepOut.contains(p.item), let w = relWorld(id) {
                at = w.0; yaw = w.1
                at.y = max(at.y, fy) + 0.03
            } else if let l = home.layout[id], let w = toWorld(l) {
                if p.kind == .toy || PlaySession.keepOut.contains(p.item), let k = home.layout.keys.first(where: { $0.hasPrefix("_rel:" + id + "|") }) {
                    relPending[id] = String(k.dropFirst(("_rel:" + id + "|").count)); relPendingUntil = now + 40
                }
                at = w.0; yaw = w.1
                if p.kind == .fixed {
                    at.y = fy
                    placeSrc[id] = propAnchor[id] == nil ? .fresh : .home
                    if propAnchor[id] != nil { placeNotes.append("\(placeName(p)) 제 고정점 기다림 → 집 기준 저장 자리 (곁 물건 기준 자리 없음 · 저장 값은 그대로 둠)") }
                    // 자기 고정점이 없는 물건: 집 기준 저장 자리 그대로 (가운데가 실제 가구·벽 속일 때만 가까운 빈 바닥으로) 놓고 새로 고정.
                    // 0.14.27 (형선님 5번 '새로 놓거나 옮긴 물건이 들어갈 때마다 크게 움직임'): 전엔 가운데·네 모서리(±18cm)가 모두 빈 바닥이어야
                    // 그 자리에 두고 아니면 80cm 안의 다른 빈 바닥으로 옮겼음 — 벽·가구·다른 물건 곁에 바짝 붙여 둔 물건은 고정점이 없으면
                    // 켤 때마다 옮겨졌고, 옮긴 자리가 다시 저장돼 켤 때마다 더 멀어졌음 (켠 직후엔 방을 덜 알아봐 빈 바닥 판정도 흔들림).
                    // 제 고정점을 이미 가진 물건은 이 길을 타지 않아 그대로였음
                    if propAnchor[id] == nil {
                        var moved: Float = 0
                        if !clearCenter(SIMD2<Float>(at.x, at.z)), let q = clearSpot(near: SIMD2<Float>(at.x, at.z), half: 0.05, within: 0.5) {
                            moved = simd_distance(q, SIMD2<Float>(at.x, at.z)); at.x = q.x; at.z = q.y
                        }
                        placeNotes.append("\(placeName(p)) 제 고정점 없음 → 저장 자리" + (moved > 0.01 ? String(format: " (가구 속이라 %.0fcm 옮김)", moved * 100) : " 그대로"))
                        repin.append(p)
                    }
                } else {
                    at.y = max(at.y, fy) + 0.03
                    if let q = clearSpot(near: SIMD2<Float>(at.x, at.z), half: 0.05, within: 0.6) { at.x = q.x; at.z = q.y }
                }
            }
            else if (p.base == "blanket" || p.base == "bed") && !bedAtBase {
                bedAtBase = true
                at = base
                yaw = atan2(-f.x, -f.z)
            } else {
                at = base + side * 0.5
                while k < ring.count {
                    let c: SIMD3<Float> = base + side * ring[k].0 - f * ring[k].1
                    k += 1
                    // 위가 트인 빈 바닥만 (탁자·가구 밑에 생겨 보이지도 잡히지도 않았음) · 이미 놓인 물건과 겹치지 않게
                    if let q = clearSpot(near: SIMD2<Float>(c.x, c.z), half: 0.18, within: 0.3), !occupied(q, r: 0.3) { at = SIMD3<Float>(q.x, fy, q.y); break }
                }
                at.y = fy + (p.kind == .fixed ? 0 : 0.05)
            }
            if p.kind == .fixed && placeSrc[id] == nil { placeSrc[id] = .fresh }
            add(p, at: at, yaw: yaw)
            fillFromState(p)
            if p.kind == .fixed && propAnchor[id] == nil && !repin.contains(where: { $0 === p }) { repin.append(p) }
        }
        spawnPoops(base: base)
        // 팸들: 저마다 자기 잠자리에서 (잠자리가 없으면 지난 자리, 그것도 없으면 집 자리 둘레에 몸이 겹치지 않게)
        for (n, d) in dogs.enumerated() {
            let pk = petKey(d.pid)
            var at = base + side * (Float(n) - Float(dogs.count - 1) / 2) * 0.45
            var yaw = atan2(-f.x, -f.z)
            if let b = bed(d.pid) { at = b.pos }
            else if let l = home.layout["_dog:" + pk], let w = toWorld(l) { at = w.0; yaw = w.1 }
            at.y = fy
            d.place(at: at, yaw: yaw)
            d.entity.isEnabled = true
            d.arrive()
        }
        settleFixed()
        loading = false
        spawned = true
        AnomalyLog.shared.begin(watch, pets: fam.pets.map { "\($0.name)(\($0.breed.name))" }, now: CACurrentMediaTime())
        // 0.14.27 물건 자리: 켤 때 바닥 물건마다 제 고정점을 찾았는지 (형선님 5번)
        let fixedNow = props.filter { $0.kind == .fixed }
        let found = fixedNow.filter { q in propAnchor[q.id].flatMap { anchorM[$0] } != nil }.count
        let waiting = fixedNow.filter { q in propAnchor[q.id] != nil && propAnchor[q.id].flatMap { anchorM[$0] } == nil }.map { placeName($0) }
        AnomalyLog.shared.note(AnomalyLog.place, "켤 때 바닥 물건 \(fixedNow.count)개 · 제 고정점 찾음 \(found) · 아직 못 찾음 \(waiting.count)" + (waiting.isEmpty ? "" : " (" + waiting.joined(separator: ", ") + ")") + " · 고정점 없음 \(placeNotes.count)")
        notePlaces()
        for l in placeNotes { AnomalyLog.shared.note(AnomalyLog.place, l) }
        placeNotes = []
        let waitIds = fixedNow.compactMap { q -> (String, UUID)? in
            guard let aid = propAnchor[q.id], anchorM[aid] == nil else { return nil }
            return (placeName(q), aid)
        }
        Task {
            if let ids = await room.savedAnchorIds() {
                AnomalyLog.shared.note(AnomalyLog.place, "기기에 저장된 이 앱 고정점 \(ids.count)개 (집·물건·산책 공간 모두)")
                // 0.14.30: 못 찾은 물건의 고정점이 기기에 남아 있는지 (남아 있는데 소식이 안 오는지 · 기기에서 사라졌는지)
                for (n, aid) in waitIds { AnomalyLog.shared.note(AnomalyLog.place, "\(n) 고정점 " + (ids.contains(aid) ? "기기에 있음 (아직 찾았다는 소식 없음)" : "기기에 없음 (지워짐)")) }
            }
        }
        for p in repin { pinProp(p) }
        if homeNew { toast("새 자리에 놓았어요") }
        saveLayout()
    }

    private func spawnPoops(base: SIMD3<Float>) {
        guard let fy = room.floorY else { return }
        // 치우지 않은 똥: 저장된 자리 그대로. 자리가 없는 것(앱을 끈 동안 생긴 것)은 잠자리 곁의 위가 트인 빈 바닥에 한 번 정해 저장
        // (0.7.0 까지: 켤 때마다 '내 앞 1.4m' 둘레 아무 곳에 새로 놓아 매번 자리가 바뀌고 가구 밑에도 생겼음)
        let found = foundFixed()
        messRescueAt = now + 20
        for i in 0..<min(6, home.poops) {
            // 0.14.81: 곁 물건 기준 자리가 먼저
            if let rel = savedRel("_poop\(i)"), let got = ItemPlace.resolve(anchor: nil, rel: rel, found: found, home: nil) {
                addMessProp("poop", at: SIMD3<Float>(got.0.x, fy, got.0.z), why: "저장된 자리로 되살림"); continue
            }
            if let l = home.layout["_poop\(i)"], let w = toWorld(l) { addMessProp("poop", at: SIMD3<Float>(w.0.x, fy, w.0.z), why: "저장된 자리로 되살림"); continue }
            let c = propBase("bed")?.pos ?? propBase("blanket")?.pos ?? base
            let a = Float(i) * 2.1 + 0.7
            // 0.14.65: 방 가구만 보고 놓아 둔 살림은 안 봐, 곁의 다른 팸 잠자리·담요·그릇 위가 되기도 했음 → 자리는 addMessProp 한 곳에서 정함
            addMessProp("poop", at: SIMD3<Float>(c.x + cos(a) * 0.55, fy, c.z + sin(a) * 0.55), keep: false, why: "앱을 끈 동안")
        }
        // 똥마다 누구 것인지 (0.13.55): 생긴 차례대로
        let poopProps = props.filter { $0.id == "poop" }
        for (i, q) in poopProps.enumerated() where i < home.poopBy.count { q.messBy = home.poopBy[i] }
        // 0.14.78: 들어왔을 때 치울 것이 있는지·어디인지 기록 ('치울 것' 알림과 견줄 수 있게)
        let things = messAreas() + pottyAreas()
        let where_ = poopProps.map { q -> String in
            let c = SIMD2<Float>(q.pos.x, q.pos.z)
            let off: Float = things.map { $0.dist(c) }.min() ?? 0
            return String(format: "%@ 내게서 %.1fm·살림에서 %.1fm", fam.pet(q.messBy)?.name ?? "?", simd_distance(c, SIMD2<Float>(userPos.x, userPos.z)), off)
        }
        AnomalyLog.shared.pending(["들어왔을 때 바닥 똥 \(poopProps.count)개" + (where_.isEmpty ? "" : " (" + where_.joined(separator: ", ") + ")")], section: AnomalyLog.care)
    }

    /// 그릇의 사료·물, 패드 쓴 횟수를 저장된 값으로
    private func fillFromState(_ p: Prop) {
        if p.base == "bowl_food", let o = ownerPet(p) { p.fill = o.foodBowl }
        if p.base == "bowl_water", let o = ownerPet(p) { p.fill = o.waterBowl }
        if p.base == "pad" { p.fill = 1 - Float(min(3, home.padUses)) / 3; p.setTears(home.padTears) }
        if p.base == "litterbox" { p.fill = Float(min(PlaySession.litterPer, home.litterUses)) / Float(PlaySession.litterPer) }
        if p.base == "fountain" { p.fill = home.fountain }                  // 0.13.84: 흐르는 물그릇·숨긴 간식은 다시 켜도 그대로
        if p.base == "snuffle" { p.restoreHidden(at: home.snuffleAt, items: home.snuffleOf, count: home.snuffle) }
        if p.base == "treatball" { p.restoreHidden(at: [], items: home.treatballOf, count: home.treatball) }
    }

    /// 바닥 25cm 안에 가구(스캔 면)가 없는 가장 가까운 자리 (가운데·네 모서리). 못 찾으면 그대로
    /// 0.14.11: 모서리는 물건의 실제 바닥 크기(가로·세로 따로)를 놓은 방향대로 돌린 자리, 가장자리 안쪽 85% — 전엔 긴 쪽 반을 가로세로 모두에 쓰고
    /// 방향도 안 돌려(세계 축 정사각형) 패드 바깥 10~20cm 를 봤고, 벽 밑 스캔 그물이 조금 솟은 곳에 걸리면 나와 가까운 쪽으로 최대 1.5m 옮겼음
    /// ('패드를 놓으면 근처 정해진 자리로 감'). 이제 가운데가 비어 있고 가장자리만 걸리면 그만큼만(크기 반 + 10cm 안) 비키고,
    /// 가운데가 가구 위일 때만 1m 까지 찾음. 못 찾으면 놓은 자리 그대로
    private func lowClear(_ want: SIMD2<Float>, half h: SIMD2<Float>, yaw: Float) -> SIMD2<Float> {
        guard let fy = room.floorY else { return want }
        let c = cos(yaw), sn = sin(yaw)
        let ax = SIMD2<Float>(c, -sn) * (h.x * 0.85), az = SIMD2<Float>(sn, c) * (h.y * 0.85)
        func hit(_ q: SIMD2<Float>) -> Bool {
            if let t = surfaceBelow(SIMD3<Float>(q.x, fy, q.y), from: fy + 0.25, roomOnly: true), t > fy + 0.04 { return true }
            return false
        }
        func ok(_ q: SIMD2<Float>) -> Bool {
            for o in [SIMD2<Float>(0, 0), ax + az, ax - az, -ax + az, -ax - az] where hit(q + o) { return false }
            return true
        }
        if ok(want) { return want }
        let far: Float = hit(want) ? 1.0 : max(h.x, h.y) + 0.10
        let me = SIMD2<Float>(userPos.x, userPos.z)
        var r: Float = 0.04
        while r <= far {
            let n = max(8, Int(2 * Float.pi * r / 0.06))
            let cands: [SIMD2<Float>] = (0..<n).map { (k: Int) -> SIMD2<Float> in
                let an: Float = Float(k) / Float(n) * 2 * .pi
                return want + SIMD2<Float>(cos(an), sin(an)) * r
            }
                .sorted { simd_distance($0, me) < simd_distance($1, me) }
            if let q = cands.first(where: ok) { return q }
            r += 0.04
        }
        return want
    }

    /// 휴지통(반지름 약 10cm)을 둘 빈 바닥: 놓은 자리에서 15cm 씩 넓혀 가며 (0.13.55)
    private func binSpot(near c: SIMD2<Float>) -> SIMD2<Float> {
        func ok(_ q: SIMD2<Float>) -> Bool {
            if !room.nav.open && room.nav.ready && !room.nav.walkable(q.x, q.y) { return false }
            for p in props where p.heldBy == nil {
                let r: Float = p.kind == .fixed ? 0.30 : 0.15
                if simd_distance(SIMD2<Float>(p.pos.x, p.pos.z), q) < r { return false }
            }
            for d in dogs where d.entity.isEnabled {
                if simd_distance(SIMD2<Float>(d.pos.x, d.pos.z), q) < 0.14 + 0.2 * d.size { return false }
            }
            for u in userCaps { if PlaySession.segNear(q, u.a, u.b).0 < u.r + 0.12 { return false } }
            return true
        }
        if ok(c) { return c }
        for ring in 1...6 {
            let r = Float(ring) * 0.15
            for k in 0..<12 {
                let a = Float(k) / 12 * 2 * .pi
                let q = c + SIMD2<Float>(cos(a), sin(a)) * r
                if ok(q) { return q }
            }
        }
        return c
    }

    /// 0.14.93 못 걷는 갓난 새끼 위에 놓으면 물건을 새끼에 안 닿는 가장 가까운 바닥으로 (새끼는 비킬 수 없음. 걷는 팸은 스스로 비켜섬 — Dog.stepAside)
    private func clearOfBabies(_ p: Prop) {
        // 새끼가 들어가 자는 잠자리·깔개는 그대로 (막는 조각이 없거나 안을 쓰는 물건)
        guard Dog.stepAsideOn, let p0 = p.placed, !p0.spec.blocks.isEmpty, !p0.spec.useInside else { return }
        func hit(_ q: SIMD2<Float>) -> Bool { var pl = p0; pl.o = q; return dogs.contains { $0.babyUnder(pl) } }
        guard hit(p0.o) else { return }
        for d in stride(from: Float(0.06), through: 0.9, by: 0.06) {
            for k in 0..<16 {
                let a = Float(k) * .pi / 8, q = p0.o + SIMD2<Float>(cos(a), sin(a)) * d
                if hit(q) || !(room.nav.open || !room.nav.ready || room.nav.walkable(q.x, q.y)) { continue }
                p.entity.setPosition(SIMD3<Float>(q.x, p.pos.y, q.y), relativeTo: nil)
                simLog?.append("갓난 새끼 곁으로 물건 비킴 \(Int(d * 100))cm")
                return
            }
        }
    }

    private func occupied(_ q: SIMD2<Float>, r: Float) -> Bool {
        props.contains { $0.kind == .fixed && simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), q) < r }
    }

    /// 새로 생긴 바닥 물건(입양 키트 등)을 내 앞 빈 바닥에 놓고 고정
    private func placeNew(_ key: String) {
        guard let fy = room.floorY else { return }
        let p = Prop(key)
        let f = userFwd
        let want = SIMD2<Float>(userPos.x + f.x * 0.9, userPos.z + f.z * 0.9)
        var q = clearSpot(near: want, half: 0.22, within: 1.2) ?? want
        if occupied(q, r: 0.3), let q2 = clearSpot(near: q + SIMD2<Float>(-f.z, f.x) * 0.5, half: 0.22, within: 1.0) { q = q2 }
        add(p, at: SIMD3<Float>(q.x, fy, q.y), yaw: atan2(-f.x, -f.z))
        fillFromState(p)
        if p.kind == .fixed { settleFixed(); pinProp(p) }
    }

    /// 바닥에 놓는 것의 높이: 아래에 깔린 담요·패드·방석이 있으면 그 위 (0.4.0: 담요 위에 놓인 그릇·똥이 담요에 묻혔음)
    private func restY(_ p: Prop, _ x: Float, _ z: Float) -> Float {
        let fy = room.floorY ?? p.pos.y
        var y = fy
        for q in props where q !== p && q.kind == .fixed && q.heldBy == nil {
            if let t = q.top(at: SIMD3<Float>(x, fy, z)) { y = max(y, q.pos.y + t) }
        }
        return y
    }

    /// 납작한 살림을 내려놓을 높이: 몸 네 귀·가운데 아래 실제 바닥 중 가장 높은 곳 (바닥 높이보다 2cm 넘게는 안 올림 — 가구 밑 그물 제외)
    private func flatY(_ p: Prop) -> Float {
        let fy = room.floorY ?? p.pos.y
        let h = p.restHalf
        var y = fy
        for (sx, sz) in [(Float(0), Float(0)), (1, 1), (1, -1), (-1, 1), (-1, -1), (1, 0), (-1, 0), (0, 1), (0, -1)] {
            let w = p.entity.convert(position: SIMD3<Float>(sx * h.x * 0.9, 0, sz * h.z * 0.9), to: nil)
            if let f = surfaceBelow(SIMD3<Float>(w.x, fy, w.z), from: fy + 0.04, roomOnly: true), f < fy + 0.025 { y = max(y, f) }
        }
        return y + (["pad", "blanket", "cushion", "snuffle"].contains(p.base) ? 0.002 : 0)
    }
    /// 바닥에 놓인 것들을 차례로 내려앉힘 (깔개 먼저, 그 위에 그릇·패드·치울 것)
    private func settleFixed() {
        let flat: Set<String> = ["blanket", "pad", "bed", "litterbox", "scratcher", "steps", "snuffle", "house", "cattower", "fountain", "toybox", "tunnel", "hammock", "catwheel"]
        let list = props.filter { ($0.kind == .fixed || $0.kind == .mess) && $0.heldBy == nil }
        var dy: [String: Float] = [:]
        for p in list.filter({ flat.contains($0.base) }) + list.filter({ !flat.contains($0.base) }) {
            let q = p.pos
            // 0.13.94: 깔개·패드 같은 납작한 것은 놓인 자리 실제 바닥(스캔 그물) 가장 높은 곳에 — 바닥 높이 하나(floorY)로 깔면 그물이 조금 높은
            // 구석·벽 둘레에서 바닥 그물이 패드를 가려 대각선으로 잘려 보였음
            let y = flat.contains(p.base) ? flatY(p) : restY(p, q.x, q.z)
            if abs(q.y - y) > 0.0005 { p.entity.setPosition(SIMD3<Float>(q.x, y, q.z), relativeTo: nil); dy[p.uid] = y - q.y }
        }
        liftToys(dy)
    }

    private func add(_ p: Prop, at: SIMD3<Float>, yaw: Float) {
        if let o = ownerPet(p) { p.setName(o.name) }
        var at = at
        // 0.13.58: 바닥에 놓는 물건은 그 자리 바닥 면 높이에 (방마다 다른 1~3cm — 뜨거나 묻히면 고개를 움직일 때 미끄러져 보임)
        if let fy = room.floorY, abs(at.y - fy) < 0.03, let fl = room.floorAt(at.x, at.z) { at.y += fl - fy }
        p.entity.position = at
        p.entity.orientation = Q.ry(yaw)
        root.addChild(p.entity)
        p.rest.wake(.start, t: now)
        p.droppedAt = now
        props.append(p)
        p.started()
    }

    func removeProp(_ p: Prop) {
        for i in 0..<2 where held[i] === p { held[i] = nil }
        p.entity.removeFromParent()
        p.removeExtras()
        props.removeAll { $0 === p }
    }

    // MARK: 보관함에서 꺼내기·넣기
    /// 손에 쥐고 쓰는 것 (0.10.0: 사료 봉지·물병·새 패드·배변 봉투도 실제처럼 손에 들고 씀)
    /// 0.13.98 손바닥으로 바닥·자리 두드리기: 손바닥을 아래로 한 손이 빠르게 내려와 바로 밑 면(바닥·소파·스툴, 5cm 안)에 닿으면 한 번.
    /// 2.5초 안에 같은 곳(25cm)을 두 번 두드리거나, 두드리고 3초 안팎에 '이리와'라고 하면 → 가장 잘 따르는 가까운 팸 하나가 그 자리로 옴
    @ObservationIgnored private var pats: [(p: SIMD3<Float>, t: Double)] = []
    @ObservationIgnored private var patAt2: [Double] = [0, 0]
    @ObservationIgnored private var patNext: Double = 0
    private func patWatch() {
        guard room.handsOK, now > patNext, walkWorld?.hidesReal != true else { return }
        for i in 0..<2 {
            let h = room.hands[i]
            guard h.seen, !h.fist, !h.pinch, h.palmN.y < -0.45, h.vel.y < -0.3, now - patAt2[i] > 0.25, !props.contains(where: { $0.heldBy == i }) else { continue }
            guard let below = surfaceBelow(h.palm + SIMD3<Float>(0, 0.02, 0), from: h.palm.y + 0.02, roomOnly: true), h.palm.y - below < 0.05 else { continue }
            patAt2[i] = now
            pats.append((SIMD3<Float>(h.palm.x, below, h.palm.z), now))
        }
        pats.removeAll { now - $0.t > 3.5 }
        guard let last = pats.last else { return }
        let twice = pats.filter { simd_distance($0.p, last.p) < 0.25 }.count >= 2
        // 0.14.7: 방금 '이리와'로 부른 팸이 있으면 한 번만 두드려도 그 팸에게 툭툭 부르기 (두드린 뒤 부른 건 callWord 가 맡음)
        var called: (d: Dog, named: Bool)?
        if let c = callAt, abs(c.t - last.t) < 3.5, let d = dog(c.pid) { called = (d, c.named) }
        guard twice || called != nil else { return }
        pats.removeAll()
        patNext = now + 3
        callAt = nil
        if let c = called { patSummon(c.d, at: last.p, named: c.named); return }
        // 부르지 않고 두 번 두드림: 방금 이름을 부른 팸, 아니면 가장 잘 따르는 가까운 팸부터 — 모른 척하면 다음 팸 (0.13.98)
        if let l = lastHeard, now - l.at < 5, let d = dog(l.pid), d.entity.isEnabled { patSummon(d, at: last.p, named: false); return }
        let cands = dogs.filter { $0.entity.isEnabled && simd_distance($0.pos, last.p) < 6 }
            .sorted { a, b in a.bondNow / (1 + simd_distance(a.pos, last.p)) > b.bondNow / (1 + simd_distance(b.pos, last.p)) }
        for d in cands where patSummon(d, at: last.p, named: false) != .ignore { return }
    }
    /// 두드린 자리로 부름. 0.13.99: 두드린 곳이 바닥인지는 그 자리 바닥 높이로 (전엔 방 전체 바닥 높이와 견줘, 바닥에 앉아 곁 바닥을 두드려도
    /// '자리 위'로 보고 내 무릎으로 오르려다 그만뒀음)
    @discardableResult
    private func patSummon(_ d: Dog, at p: SIMD3<Float>, named: Bool) -> Recall.Result {
        let fl = room.floorAt(p.x, p.z) ?? room.floorY ?? p.y
        return d.patCall(at: p, onFloor: p.y - fl < 0.06, named: named)
    }

    /// 손에 드는 놀잇감이지만 꺼내 둔 채로 남는 것 (0.13.98: 레이저 포인터도 — 전엔 낚싯대만 넣어, 앱을 다시 켜면 레이저 포인터만 보관함에 들어가 있었음)
    static let keepOut: Set<String> = ["wand", "laser"]
    static let handTools: Set<String> = ["bottle", "brush", "treat", "dental", "shampoo", "foodbag", "jug", "padsheet", "bag", "litterbag", "wand", "laser"]

    /// 반환: 안 될 때 까닭. id = 보관함 열쇠 (공용 물건 이름 · 따로 쓰는 물건은 '물건:팸')
    func takeOut(_ id: String) -> String? {
        guard spawned, let fy = room.floorY else { return "공간을 알아보는 중이에요" }
        let f = userFwd
        var key = id
        var foodId = ""
        let item = Own.item(id)
        // 보관함의 사료 = 사료 봉지, 패드 = 손에 든 새 패드 한 장, 배변 봉투 = 손에 든 봉투 한 장
        if Catalog.item(item)?.cat == .food && !Catalog.isTreat(item) && !Catalog.isFormula(item) { foodId = item; key = "foodbag" }
        if item == "pad" { key = "padsheet" }
        // 고양이 모래 = 모래 봉지 (화장실 위에서 기울여 부음 — 0.12.0)
        if item == "litter" {
            if prop("litterbag") != nil { return nil }
            guard home.count("litter") > 0 else { return "고양이 모래가 없어요" }
            key = "litterbag"
        }
        let kindProbe = Prop(key)
        // 0.13.24: 산책 테마 동안엔 집 물건(바닥 물건·장난감)을 꺼내 둘 수 없음 — 예전엔 꺼내면 가상 환경 한가운데 현실 자리에 그대로 보였음
        // (테마가 켜질 때 한 번만 숨겨서, 그 뒤에 생긴 것은 숨겨지지 않았음). 손에 드는 것(간식·봉투·건강 관리)은 산책 중에도 씀
        if hiddenForWalk && (kindProbe.kind == .fixed || kindProbe.kind == .toy || PlaySession.keepOut.contains(item)) { return "산책 중엔 꺼내 둘 수 없어요 — 산책을 마친 뒤에 꺼내 주세요" }
        if key == "foodbag" {
            // 0.14.12: 사료는 한 봉지씩 — 다른 사료를 꺼내면 손에 있던 봉지는 넣고(남은 끼는 그대로) 새 봉지를 꺼냄.
            // 전엔 꺼내 둔 봉지의 이름표만 바꿔, 한 봉지에서 여러 사료가 나왔음
            if let b = prop("foodbag") {
                if foodId.isEmpty || b.foodId == foodId { return nil }
                if b.heldBy != nil { sfx("foodbag", .deny, on: b.entity); return nil }      // 손에 든 봉지는 그대로 (놓은 뒤 바꿈)
                sfx("foodbag", .putAway, at: b.pos)
                removeProp(b)
            }
            if foodId.isEmpty {
                let age = cardPet?.age() ?? 60
                foodId = Catalog.foodFor(age, cardPet?.breed.kind ?? .dog).first(where: { !Catalog.isFormula($0) && home.count($0) > 0 }) ?? ""
            }
            guard !foodId.isEmpty, home.openCan(foodId, per: Catalog.perCan(foodId)) else { return "맞는 사료가 없어요" }
            kindProbe.foodId = foodId
        } else if key == "litterbag" {
            // 붓는 동안 한 포를 씀 (pourLitter)
        } else if key == "padsheet" || key == "bag" {
            guard home.use(item) else { return item == "bag" ? "배변 봉투가 없어요" : "패드가 없어요" }
        } else if kindProbe.kind == .fixed || kindProbe.kind == .toy || PlaySession.keepOut.contains(item) {
            // 낚싯대(0.13.26): 손에 드는 것이지만 장난감 — 다른 장난감처럼 꺼내 둔 채로 남음 (예전엔 앱을 다시 켜면 보관함에 들어가 있었음)
            if home.placed.contains(id) { return "이미 꺼내 두었어요" }
            home.placed.append(id)
            touchPlace(id)
        } else if Catalog.isTreat(item) {
            guard home.use(item) else { return "남은 것이 없어요" }
        } else if Prop.careItems.contains(item) {
            // 건강 관리 (0.13.9 → 0.13.10): 하나 꺼냄 — 손에 들고 필요한 팸에게 직접 씀 (누구에게 쓸지는 대는 팸으로 정해짐). 쓰지 않고 넣으면 보관함으로
            if props.contains(where: { $0.id == key }) { return "이미 꺼내 두었어요" }
            // 0.13.84: 한 번 사면 계속 쓰는 것(발톱깎이)은 줄지 않음
            if Catalog.item(item)?.permanent == true { guard home.has(item) else { return "없어요" } }
            else if Catalog.useKind(item) == .can { guard home.openCan(item, per: Catalog.perCan(item)) else { return "남은 것이 없어요" } }      // 0.14.12 한 통: 쓸 때마다 줄어듦
            else { guard home.use(item) else { return "남은 것이 없어요" } }
        } else if props.contains(where: { $0.id == key }) { return "이미 꺼내 두었어요" }
        else if Catalog.useKind(item) == .can {
            // 0.14.12 한 통(샴푸): 뜯은 통이 비었으면 새 통을 뜯어 꺼냄
            guard home.openCan(item, per: Catalog.perCan(item)) else { return "남은 것이 없어요" }
        }
        // 손에 쥘 것은 오른손 앞 아래에 (0.5.0: 바로 앞 가슴 높이라 강아지 위 카드와 겹쳐 보였음)
        // 손이 보이면 그 손 바로 위에 띄워 잡기 쉽게 (0.9: 작은 간식을 공중에서 잡기 어려웠음)
        // 0.13.44: 손이 보이면 손바닥 바로 위에 띄웠는데, 꺼내기 버튼을 누른 손은 보관함 판 앞(눈높이·가까이)에 있어 패드처럼 큰 것이
        // 얼굴 앞 높이·코앞에 나왔음 → 늘 '팔을 편하게 뻗어 집는 자리'에: 눈 아래 55cm(배~가슴 높이), 앞 45cm + 물건 크기만큼, 오른쪽 18cm
        let rt = SIMD3<Float>(-f.z, 0, f.x)
        var at = userPos + f * (0.45 + kindProbe.radius) + rt * 0.18
        at.y = max(fy + 0.3, userPos.y - 0.55)
        if kindProbe.kind == .fixed {
            let want = SIMD2<Float>(userPos.x + f.x * 0.8, userPos.z + f.z * 0.8)
            var q = clearSpot(near: want, half: 0.22, within: 1.0) ?? want
            if occupied(q, r: 0.25), let q2 = clearSpot(near: q + SIMD2<Float>(-f.z, f.x) * 0.4, half: 0.22, within: 1.0) { q = q2 }
            at = SIMD3<Float>(q.x, fy, q.y)
        }
        add(kindProbe, at: at, yaw: atan2(-f.x, -f.z))
        if kindProbe.kind == .fixed { clearOfBabies(kindProbe); settleFixed(); pinProp(kindProbe) }
        if kindProbe.kind == .tool { kindProbe.setMode(.kinematic) }       // 손에 쥘 것은 집을 때까지 내 앞에 떠 있음
        fillFromState(kindProbe)
        itemSound(kindProbe.item, at: kindProbe.pos)
        saveLayout()
        publish()
        return nil
    }

    /// 0.13.99 꺼내고 넣을 때 물건다운 소리 (글 알림 대신) — 어떤 소리인지는 Catalog.handleSound 한 곳에서
    func itemSound(_ id: String, at q: SIMD3<Float>) {
        let (name, gain) = Catalog.handleSound(id)
        let e = Entity()
        e.position = q
        root.addChild(e)
        SoundBank.shared.play(name, on: e, gain: gain)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { e.removeFromParent() }
    }

    /// 0.14.12 물건 소리 (어느 때 어떤 소리인지는 Catalog.sound 한 곳에서 — 글 알림 대신)
    func sfx(_ id: String, _ w: Catalog.SoundAt, on e: Entity) {
        let (n, g) = Catalog.sound(id, w)
        SoundBank.shared.play(n, on: e, gain: g)
    }
    func sfx(_ id: String, _ w: Catalog.SoundAt, at q: SIMD3<Float>) {
        let e = Entity()
        e.position = q
        root.addChild(e)
        sfx(id, w, on: e)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { e.removeFromParent() }
    }
    /// 0.14.13 한 통 남은 번 표시: 사료 봉지·샴푸·귀 세정제·칫솔(치약)에 한 통 크기와 남은 번을 그대로 보임 (Prop.showCan).
    /// 쓰는 곳(붓기·바르기·양치·귀 닦기)이 여럿이라 매 틱 맞춤 — 바뀐 것이 없으면 Prop 안에서 바로 돌아감
    private func canMeters() {
        for p in props where Prop.canItems.contains(p.item) {
            if let ck = canKey(p) { p.showCan(left: home.left(ck), of: Catalog.perCan(ck)) } else { p.showCan(left: 0, of: 0) }
        }
    }
    /// 한 통 물건의 보관함 열쇠 (사료 봉지는 든 사료, 그 밖엔 물건 이름) — 한 통이 아니면 nil
    func canKey(_ p: Prop) -> String? {
        let k = p.id == "foodbag" ? p.foodId : p.item
        return !k.isEmpty && Catalog.useKind(k) == .can ? k : nil
    }
    /// 0.14.12 (4): 카드의 밥·물 단추를 쓸 수 없는 때 — 산책·탐험 중인 그 팸, 또는 가상 세계(산책 테마·탐험)라 집 그릇을 꺼낼 수 없을 때
    func feedBlocked(_ pid: String) -> Bool {
        guard outPid != nil else { return false }
        return pid == outPid || virtualOut
    }
    /// 가상 세계(산책 테마·탐험)에 나가 있음 — 집 물건(바닥 물건·장난감)을 꺼낼 수 없음
    var virtualOut: Bool { (walkPid != nil && walkPlace != .real) || explorePid != nil }

    func putBack(_ id: String) {
        guard spawned else { return }                // 0.14.45: 어느 곳인지 정하기 전엔 다른 곳의 물건을 치우게 될 수 있음
        let item = Own.item(id)
        var keys = [id]
        if Catalog.item(item)?.cat == .food && !Catalog.isTreat(item) { keys = ["foodbag"] }
        if item == "pad" { keys = ["pad", "padsheet"] }
        if item == "bag" { keys = ["bag"] }
        if item == "litter" { keys = ["litterbag"] }
        for p in props.filter({ keys.contains($0.id) }) {
            sfx(p.item, .putAway, at: p.pos)
            // 0.14.12: 한 통(사료·샴푸·치약·귀 세정제)은 꺼낼 때 줄지 않으므로 넣어도 돌려받지 않음 — 뜯은 통에 남은 번은 그대로 (다음에 이어 씀)
            if Catalog.isTreat(p.id) || (p.id == "padsheet" && !p.used) || (p.id == "bag" && !p.used) || (Prop.careItems.contains(p.item) && !p.used && Catalog.useKind(p.item) != .can && Catalog.item(p.item)?.permanent != true) {
                let inv = p.id == "padsheet" ? "pad" : p.item
                home.inv[inv] = home.count(inv) + 1
            }
            removeProp(p)
        }
        if keys.contains("pad") || Catalog.placeable.contains(item) {
            home.placed.removeAll { $0 == id }
            touchPlace(id)
            unpinProp(id)
        }
        if item == "pad" { home.padUses = 0 }
        saveLayout()
        publish()
    }

    func isOut(_ id: String) -> Bool { props.contains { $0.id == id } }

    /// 산책: 그 팸에게 줄을 맴 (한 번에 한 팸) — 0.11.0
    func setWalking(_ pid: String, _ on: Bool) {
        walkPid = on ? pid : (walkPid == pid ? nil : walkPid)
        if walkPid == nil { leash?.isEnabled = false; leashTip = nil; leashTaut = false }
        // 줄을 매면 자고 있어도 깨어 일어나 산책을 시작함 (0.13.8 — 전엔 자는 팸은 그대로 자고 줄만 늘어났음)
        if on, let d = dog(pid) { d.leashOn() }
    }

    // MARK: 가상 산책·산책 공간 (0.13.0)
    var walkPlace: WalkPlace = .real
    var walkNote: String?
    var scan: WalkScan?
    /// 가상 산책 중 더블탭 받는 상자 (어나더 스페이스와 같음): 머리를 둘러싼 상자의 여섯 면 — 어디를 보고 집어도 탭이 들어옴 (팸·물건이 더 가까우면 그쪽이 먼저)
    @ObservationIgnored private var tapCatcher: Entity?
    @ObservationIgnored private var walkTapAt: Double = -9
    func walkTap() {
        if now - walkTapAt <= 0.45 { walkTapAt = -9; walkWorld?.doubleTapped() } else { walkTapAt = now }
    }
    @ObservationIgnored var walkWorld: WalkWorld?
    @ObservationIgnored var walkAnchorM: [UUID: simd_float4x4] = [:]
    @ObservationIgnored private var pendingPins: Set<UUID> = []
    @ObservationIgnored private(set) var hiddenForWalk = false

    /// 산책 시작 (장소 고르기). 반환: 알릴 말 (시작 못 하면)
    func startWalk(_ pid: String, place: WalkPlace) -> String? {
        guard explorePid == nil else { return "고양이 탐험 중엔 산책할 수 없어요" }
        if place != .real {
            guard scan == nil else { return "공간 스캔을 먼저 마쳐 주세요" }
            guard let sid = WalkStore.shared.selected, WalkStore.shared.list.contains(where: { $0.id == sid }) else {
                return "산책 공간이 없어요 · 설정 › 산책 및 탐험 공간에서 스캔해 주세요"
            }
            walkWorld?.remove()
            let w = WalkWorld(place: place, spaceId: sid, session: self)
            root.addChild(w.root)
            walkWorld = w
            w.start()
        }
        walkPlace = place
        setWalking(pid, true)
        return nil
    }

    /// 코카가 패드를 물어뜯음 (0.13.8): 깔린 패드는 못 쓰게 됨(가득 찬 것처럼) — 새 패드로 갈아야 함
    /// 0.13.91: 뜯긴 패드는 '못 씀'(padTears)으로만 — 남은 번 수(padUses)와 얼룩은 그대로. 0.13.90 까지는 남은 번 수를 0·얼룩을 가득으로 바꿔
    /// 갓 간 패드도 '3번 다 썼어요'로 보였음(패드를 눌러도·상태 문구도). 뜯는 순간 곁에 있으면 알 수 있게 알림
    func tearPad(_ pid: String) {
        home.padTears += 1                                 // 0.13.55: 물어뜯은 자국이 갈 때까지 쌓임
        for p in props where p.base == "pad" { p.setTears(home.padTears) }
        saveLayout()
    }
    /// 잠자리를 헤집음 (0.13.97): 앞발로 긁고 물어 흔든 만큼 잠자리가 밀리고 돌아감 (손으로 다시 놓으면 됨). 전엔 글로만 알려
    /// 무엇이 달라졌는지 알 수 없었음
    func messBed(_ p: Prop, from q: SIMD3<Float>) {
        guard ["bed", "blanket", "cushion"].contains(p.base), p.heldBy == nil else { return }
        var d = SIMD2<Float>(p.pos.x - q.x, p.pos.z - q.z)
        d = simd_length(d) > 1e-3 ? simd_normalize(d) : SIMD2<Float>(1, 0)
        let shift = d * Float.random(in: 0.07...0.13, using: &Rng.g)
        let np = SIMD3<Float>(p.pos.x + shift.x, p.pos.y, p.pos.z + shift.y)
        if room.nav.ready && !room.nav.open && !room.nav.walkable(np.x, np.z) { return }
        let turn = Float.random(in: 0.25...0.45, using: &Rng.g) * (Bool.random(using: &Rng.g) ? 1 : -1)
        p.entity.setPosition(np, relativeTo: nil)
        p.entity.setOrientation(simd_quatf(angle: turn, axis: SIMD3<Float>(0, 1, 0)) * p.entity.orientation(relativeTo: nil), relativeTo: nil)
        settleFixed()
        saveLayout()
    }

    /// 산책 중 장소 바꾸기 (0.13.8): 산책은 그대로(줄도 맨 채) — 가상이면 나오는 연출 뒤에 새 장소로 들어가는 연출
    @ObservationIgnored private var nextPlace: WalkPlace?
    func switchWalk(to pl: WalkPlace) -> String? {
        guard let pid = walkPid, pl != walkPlace || walkWorld?.phase == .leaving else { return nil }
        if pl != .real {
            guard scan == nil else { return "공간 스캔을 먼저 마쳐 주세요" }
            guard let sid = WalkStore.shared.selected, WalkStore.shared.list.contains(where: { $0.id == sid }) else {
                return "산책 공간이 없어요 · 설정 › 산책 및 탐험 공간에서 스캔해 주세요"
            }
        }
        // 가상 → 가상: 현실을 거치지 않고 곧바로 바뀜 (0.13.9)
        if let w = walkWorld, pl != .real, w.morph(to: pl) {
            walkPlace = pl
            walkNote = nil
            return nil
        }
        if let w = walkWorld, w.phase != .done {
            nextPlace = pl
            walkPlace = pl
            w.leave()
            return nil
        }
        return startWalk(pid, place: pl)
    }

    /// 고양이 탐험 시작 (0.13.40): 저장한 산책 공간 전체가 온실 정원 하나 — 산책 세계(WalkWorld)를 그대로 씀
    func startExplore(_ pid: String) -> String? {
        guard walkPid == nil else { return "산책 중엔 탐험할 수 없어요" }
        guard explorePid == nil else { return nil }
        guard scan == nil else { return "공간 스캔을 먼저 마쳐 주세요" }
        guard let sid = WalkStore.shared.selected, WalkStore.shared.list.contains(where: { $0.id == sid }) else {
            return "탐험할 공간이 없어요 · 설정 › 산책 및 탐험 공간에서 스캔해 주세요"
        }
        guard let d = dog(pid) else { return "먼저 '팸들과 함께하기'를 눌러 주세요" }
        walkWorld?.remove()
        let w = WalkWorld(place: .greenhouse, spaceId: sid, session: self)
        root.addChild(w.root)
        walkWorld = w
        w.start()
        explorePid = pid
        d.exploreBegin()
        return nil
    }

    /// 탐험 끝: 나오는 연출 뒤에 끝남 (가상 선반 위에 있으면 먼저 뛰어내림)
    func endExplore() {
        if let p = explorePid { dog(p)?.exploreLeaving() }
        if let w = walkWorld, w.phase != .done { w.leave(); return }
        finishWalk()
    }

    /// 산책 끝: 가상 산책이면 나오는 연출 뒤에 끝남
    func endWalk() {
        nextPlace = nil
        if let w = walkWorld, w.phase != .done { w.leave(); return }
        finishWalk()
    }

    private func finishWalk() {
        walkWorld?.remove()
        walkWorld = nil
        room.nav.mask = nil; room.nav.savedOnly = false; room.nav.liveBlock.removeAll()
        walkPlace = .real
        walkNote = nil
        exploreNote = nil
        if let p = walkPid { setWalking(p, false) }
        if let p = explorePid { explorePid = nil; dog(p)?.exploreLeaving() }
        applyWalkHide()
    }

    private func walkWorldTick(_ dt: Float) {
        let catching = walkWorld.map { $0.phase == .on || $0.phase == .entering } ?? false
        if catching && tapCatcher == nil {
            let e = Entity()
            let half: Float = 4, th: Float = 0.05
            var shapes: [ShapeResource] = []
            for ax in 0..<3 { for sg: Float in [-1, 1] {
                var size = SIMD3<Float>(repeating: half * 2); size[ax] = th
                var off = SIMD3<Float>(repeating: 0); off[ax] = sg * half
                shapes.append(ShapeResource.generateBox(size: size).offsetBy(translation: off))
            } }
            e.components.set(CollisionComponent(shapes: shapes))
            e.components.set(InputTargetComponent())
            e.components.set(WalkTapTag())
            root.addChild(e)
            tapCatcher = e
        }
        tapCatcher?.isEnabled = catching
        if catching { tapCatcher?.position = userPos }
        guard let w = walkWorld else { return }
        // 줄을 풀었으면(다른 곳에서 산책을 끝냄) 가상도 나감
        if let e = explorePid, dog(e) == nil { explorePid = nil }
        if walkPid == nil && explorePid == nil && w.phase != .leaving && w.phase != .done { w.leave() }
        w.tick(dt)
        room.nav.mask = w.navMask
        room.nav.savedOnly = w.hidesReal && w.navMask != nil
        // 지금 스캔으로 찾은 현실 사물 (0.13.61). 0.13.80: 칸 수가 같아도 바뀌었으면 넣음 (전엔 칸 수만 비교)
        if liveVerSeen != w.liveVer { liveVerSeen = w.liveVer; room.nav.liveBlock = w.liveBlock }
        let wn = w.note ?? w.wxNote
        if explorePid != nil { if exploreNote != wn { exploreNote = wn } } else if walkNote != wn { walkNote = wn }
        if w.phase == .done {
            if let np = nextPlace, let pid = walkPid {
                // 장소 바꾸기: 지금 세계만 걷고 산책은 이어서 새 장소로
                nextPlace = nil
                walkWorld?.remove()
                walkWorld = nil
                room.nav.mask = nil; room.nav.savedOnly = false; room.nav.liveBlock.removeAll()
                walkNote = nil
                walkPlace = .real
                if np != .real { _ = startWalk(pid, place: np) }
            } else { finishWalk() }
        }
        applyWalkHide()
    }

    /// 가상 환경이 다 보이는 동안: 다른 팸·집 물건(방석·그릇·장난감·패드)은 숨김 (고정점은 그대로 — 끝나면 그대로 다시 보임)
    private func applyWalkHide() {
        let hide = walkWorld?.hidesReal ?? false
        guard hide != hiddenForWalk else { return }
        hiddenForWalk = hide
        for d in dogs where d.pid != outPid { d.entity.isEnabled = !hide }
        for p in props { p.entity.isEnabled = !hide; p.showExtras(!hide) }
    }

    // MARK: 산책 공간 스캔
    func startScan() {
        guard scan == nil else { return }
        if walkPid != nil { endWalk() }
        if explorePid != nil { endExplore() }
        let sc = WalkScan()
        for a in room.meshAnchors { sc.keeper.ingest(MeshCopy(a)) }
        room.onMesh = { [weak sc] a in sc?.keeper.ingest(MeshCopy(a)) }
        root.addChild(sc.overlay)
        scan = sc
    }

    func cancelScan() {
        room.onMesh = nil
        scan?.overlay.removeFromParent()
        scan = nil
    }

    private func scanTick() {
        guard let sc = scan, !sc.building else { return }
        if now > sc.pathAt { sc.pathAt = now + 0.5; sc.path.append(SIMD2<Float>(userPos.x, userPos.z)) }
        guard now > sc.overlayAt, !sc.computing else { return }
        sc.overlayAt = now + 2
        sc.computing = true
        let tris = sc.keeper.all
        let fy = room.floorY ?? (userPos.y - 1.5)
        Task {
            let r = await Task.detached(priority: .utility) { WalkScan.cells(tris, floorY: fy) }.value
            sc.computing = false
            sc.show(r.floor, walls: r.wall, floorY: fy)
        }
    }

    /// 스캔 마침: 공간으로 만들어 저장 + 공간 고정점 둘 (다음에 바로 맞추게)
    func finishScan(_ name: String) {
        guard let sc = scan, !sc.building else { return }
        guard let fy = room.floorY else { sc.result = "아직 바닥을 찾지 못했어요 — 바닥을 내려다보며 조금 더 걸어 주세요"; return }
        sc.building = true
        room.onMesh = nil
        let tris = sc.keeper.all, path = sc.path + [SIMD2<Float>(userPos.x, userPos.z)]
        Task {
            let r = await Task.detached(priority: .userInitiated) { WalkStore.build(tris: tris, path: path, floorY: fy, name: name) }.value
            guard let r else {
                sc.building = false
                sc.result = "바닥이 너무 작아요 · 바닥을 더 보며 걸어 주세요"
                room.onMesh = { [weak sc] a in sc?.keeper.ingest(MeshCopy(a)) }
                return
            }
            var m = r.0
            let (lo, hi) = m.bounds
            let c0 = m.flat((lo + hi) / 2), c1 = m.flat((lo + hi) / 2 + SIMD2<Float>(1.5, 0))
            adding += 1
            var pins: [WalkMap.Pin] = []
            for c in [c0, c1] {
                var t = matrix_identity_float4x4
                t.columns.3 = SIMD4<Float>(c.x, fy, c.y, 1)
                if let id = await room.addAnchor(t) {
                    pendingPins.insert(id)
                    walkAnchorM[id] = t
                    pins.append(WalkMap.Pin(id: id, m: [t.columns.0.x, t.columns.0.y, t.columns.0.z, t.columns.0.w,
                                                         t.columns.1.x, t.columns.1.y, t.columns.1.z, t.columns.1.w,
                                                         t.columns.2.x, t.columns.2.y, t.columns.2.z, t.columns.2.w,
                                                         t.columns.3.x, t.columns.3.y, t.columns.3.z, t.columns.3.w]))
                }
            }
            adding -= 1
            m.pins = pins
            let ok = await WalkStore.shared.add(m, kind: r.1)
            sc.overlay.removeFromParent()
            scan = nil
            AppModel.shared.notice = ok ? String(format: "산책 공간 '%@' 저장 — 걸을 수 있는 곳 %.1fm²", name, m.area) : "산책 공간을 저장하지 못했어요"
        }
    }

    /// 산책 공간 지우기 (직접 스캔한 공간이면 그 고정점도)
    func deleteWalkSpace(_ id: String) {
        if let e = WalkStore.shared.list.first(where: { $0.id == id }) {
            for p in e.pins ?? [] { Task { await room.removeAnchor(p) } }
        }
        WalkStore.shared.delete(id)
    }

    // MARK: 치울 것
    func addMess(_ id: String, at: SIMD3<Float>, by pid: String = "") {
        if id == "poop" {
            var h = home
            h.poops = min(6, h.poops + 1)
            if !pid.isEmpty { h.poopBy.append(pid) }
            if h.poopBy.count > h.poops { h.poopBy.removeFirst(h.poopBy.count - h.poops) }
            home = h
        }
        addMessProp(id, at: at, why: "팸이 직접")
        if id == "poop", let q = props.last(where: { $0.id == "poop" }) { q.messBy = pid }
        if id == "poop" { saveLayout() }
    }

    /// 자국을 만드는 단 하나의 곳 — 자리는 언제나 messPlace 가 정함 (검사 MessTests 가 다른 곳에서 만드는지 봄)
    private func addMessProp(_ id: String, at: SIMD3<Float>, keep: Bool = true, why: String) {
        let want = SIMD2<Float>(at.x, at.z), ok = messPlace(id, want, keep: keep)
        if keep { noteMess(id, why, want, ok) }
        let p = Prop(id)
        var q = SIMD3<Float>(ok.x, at.y, ok.y)
        q.y = room.floorY ?? at.y
        add(p, at: q, yaw: Float.random(in: 0...6, using: &Rng.g))
        q.y = restY(p, q.x, q.z)
        p.entity.setPosition(q, relativeTo: nil)
    }

    func padFull(_ pad: Prop) { }      // 0.13.98: 다 쓴 패드는 얼룩 셋·모서리 점 셋으로 보임 — 알림 없음

    // MARK: 누르기 (멀리서 바라보고 집기)
    /// 강아지를 바라보고 집기 → 메뉴 카드.
    /// 쓰다듬기·안기처럼 손이 강아지에 닿아 생긴 탭은 무시 (0.4.0: 만질 때마다 카드가 떴음 — 손가락이 몸에 닿는 것도 시스템이 탭으로 보냄)
    func tapDog(_ e: Entity, at w: SIMD3<Float>? = nil) {
        guard now - lastGrabAt > 0.7, let d = dogs.first(where: { under(e, $0.entity) }) else { return }
        if d.holding { return }
        // 손가락이 실제로 닿은 자리에서 온 탭(쓰다듬기)만 거름. 바라보고 집은 탭은 손이 강아지 곁에 있어도 받음
        // (0.9 까지: 손이 강아지 몸 30cm 안에만 있어도 탭을 버려서, 가까이 있으면 카드가 절대 안 떴음)
        // 탭이 '바라보고 엄지·검지를 모아 집은 것'인지 '손가락으로 직접 닿은 것(쓰다듬기)'인지 손 모양으로 가림 (0.10.7):
        // 시스템은 손가락이 강아지 몸에 닿았다 떨어지는 것도 탭으로 보내서, 쓰다듬는 동안 카드가 자꾸 떴음.
        // 집기 탭은 탭 직전 0.5초 안에 엄지·검지가 모여 있음 — 손 위치는 상관없어 가까이 있어도 카드가 뜸.
        // 다만 강아지 털을 직접 집은 것(집은 자리가 탭 자리)은 쓰다듬기로 봄
        // 0.10.9: 쓰다듬는 손은 손가락이 오므려져 엄지·검지가 붙는 때가 많아 '집기'로 잘못 읽혀 0.10.7 의 거르기를 통과했음 →
        // 손가락·손바닥이 강아지 몸에 닿아 있거나 막 떨어진 뒤(1초)엔 탭을 받지 않음. 손이 몸에 닿지 않은 채 바라보고 집으면
        // 손이 강아지 바로 옆에 있어도 카드가 뜸 (0.9 처럼 '손이 30cm 안이면 무시'가 아님)
        // 0.10.15: 그래도 쓰다듬다 카드가 떴음 — 닿음 판정(머리 공·몸통 기둥)이 엉덩이·꼬리·다리·귀는 덮지 못했고, 아기 땐 몸이 작아
        // 판정 거리도 함께 줄었으며, 탭 자리는 엄지·검지 사이(집은 자리)만 비교해 가운뎃손가락·손바닥으로 쓰다듬으면 통과했음.
        // → ① 손(손바닥·손가락)이 강아지 몸 상자(관절 전체 + 털 + 3cm) 안에 들어왔던 뒤 0.8초는 탭을 받지 않음
        //   ② 탭 자리에 어느 손가락·손바닥이든 닿아 있으면 직접 만진 것. 바라보고 집는 손은 보통 몸 곁(무릎·허리)에 있어 그대로 뜸
        // 0.14.27 (형선님 '곁에 다른 팸이 있으면 보고 있는 팸을 탭해도 메뉴가 안 뜸'): 규칙은 FamCore TapGate 하나로 (자동 검사 TapGateTests).
        // '손이 팸 몸 상자 안에 들어왔던 뒤 0.8초'를 어느 팸이든 셌던 것을 탭한 그 팸만으로 — 내 곁 팸 몸 상자에 손이 있어도 다른 팸의 탭은 받음
        var gi = TapGate.Input()
        gi.touchingTapped = d.touching
        gi.sinceTouchTapped = now - d.lastTouchAt
        gi.sinceHandNearTapped = now - (handNearAt[d.pid] ?? -99)
        gi.sinceHandNearOther = now - (handNearAt.filter { $0.key != d.pid }.values.max() ?? -99)
        gi.fingerOnTapPoint = w.map { touchedDirectly($0) } ?? false
        gi.sinceHandSeen = now - handSeenAt
        gi.sincePinch = now - pinchAt
        gi.pinchToTap = w.map { simd_distance(pinchGrip, $0) } ?? 1
        let verdict = TapGate.decide(gi)
        let tn = fam.pet(d.pid)?.name ?? "?"
        if verdict != .open {
            noteTap("\(tn) 탭 안 받음 · \(TapGate.why(verdict))" + (gi.sinceHandNearOther < 0.8 ? " (곁 다른 팸에 손 닿음)" : ""))
            return
        }
        noteTap("\(tn) 탭 → 메뉴" + (gi.sinceHandNearOther < 0.8 ? " (곁 다른 팸에 손 닿아 있었음 — 전엔 여기서 안 떴음)" : ""))
        if !cardOn && AppModel.shared.mainOpen { AppModel.shared.closeMain?() }     // 메뉴는 늘 하나만
        // 다른 팸을 탭하면 카드를 그 팸 것으로 바꿈 (같은 팸이면 닫기)
        if cardOn && cardPid != d.pid { cardGoal = nil; cardPid = d.pid } else { cardPid = d.pid; cardOn.toggle() }
        cardUntil = now + 15
        ringInfo = nil
    }

    @ObservationIgnored private var handSeenAt: Double = -9
    /// 손(손바닥·손가락)이 팸 몸 상자 안에 있었던 마지막 때 — 팸마다 (0.14.27, 전엔 모든 팸 하나로 셌음)
    @ObservationIgnored private var handNearAt: [String: Double] = [:]
    /// 탭 기록 (탭을 받았는지·왜 안 받았는지) — 이상 동작 기록 '들은 말·재주' 칸에 (손짓도 시킴이라 함께). 같은 글은 2초에 한 번
    @ObservationIgnored private var tapNoteAt: [String: Double] = [:]
    private func noteTap(_ t: String) {
        guard now - (tapNoteAt[t] ?? -9) > 2 else { return }
        tapNoteAt[t] = now
        noteVoice("탭: " + t)
    }
    @ObservationIgnored private var pinchAt: Double = -9
    @ObservationIgnored private var pinchGrip = SIMD3<Float>(0, -9, 0)

    /// 탭 자리에 손가락·손바닥이 닿아 있음 = 직접 만진 것
    private func touchedDirectly(_ w: SIMD3<Float>) -> Bool {
        for h in room.hands where h.seen {
            if simd_distance(h.index, w) < 0.06 || simd_distance(h.thumb, w) < 0.06 || simd_distance(h.middle, w) < 0.06 || simd_distance(h.palm, w) < 0.08 { return true }
        }
        return false
    }

    /// 카드의 고리를 보고 집음: 그 욕구의 지금 상태와 앞으로 (아이폰·메인 메뉴와 같은 글)
    var ringInfo: String?
    func showRing(_ key: String) {
        cardUntil = now + 15
        guard let p = view(cardPid) else { return }
        let t = NeedInfo.text(p, key)
        ringInfo = ringInfo == t ? nil : t
    }

    // MARK: 강아지 메뉴 (강아지를 누르면 뜨는 카드의 단추)
    func closeCard() { cardOn = false }

    /// 밥 주기 (카드의 팸): 젖먹이는 젖병, 그 뒤로는 그 팸 밥그릇과 사료 봉지를 손 앞에 꺼내 줌 → 봉지를 들고 그릇 위에서 기울이면 사료가 쏟아짐 (0.10.0)
    func feed() {
        cardUntil = now + 12
        guard let pet = view(cardPid) else { return }
        let pk = pet.key
        let age = pet.age()
        let kd = pet.breed.kind
        // 꺼내 둔 사료 봉지는 먼저 넣음 (0.13.9 — 젖 떼는 시기에 사료를 다 부어 봉지가 빈 뒤 다시 누르면 봉지는 그대로 두고
        // 젖병이 나오고, 또 누르면 젖병이 들어가는 식으로 엇갈렸음)
        if isOut("foodbag") { putBack("foodbag"); return }           // 0.13.99: 글 대신 소리 (itemSound)
        if age < Catalog.weanAge && !(age >= 21 && pet.has("bowl_food") && Catalog.foodFor(age, kd).contains(where: { !Catalog.isFormula($0) && pet.count($0) > 0 })) {
            guard pet.has("bottle"), pet.count(Catalog.formula(kd)) > 0 || pet.bottle > 0.01 else { AppModel.shared.showMain(tab: 2, note: "\(pet.name) 젖병과 분유가 필요해요"); return }
            let k = Own.key("bottle", pk)
            // 꺼낸 젖병은 다시 누르면 넣음 — 사료 봉지·물병과 같게 (0.12.0 까지: 꺼내 둔 젖병에도 계속 '집어 대 주세요'만 떴음)
            if isOut(k) { putBack(k); return }
            if let why = takeOut(k) { toast(why); return }
            return
        }
        // 사료로 바꾸는데 젖병이 나와 있으면 함께 넣음
        if isOut(Own.key("bottle", pk)) { putBack(Own.key("bottle", pk)) }
        guard pet.has("bowl_food") else { AppModel.shared.showMain(tab: 2, note: "\(pet.name) 밥그릇이 필요해요"); return }
        let bk = Own.key("bowl_food", pk)
        if let b = prop(bk), b.fill > 0.95 { SoundBank.shared.play("clink", on: b.entity, gain: -16); return }      // 가득 찬 그릇이 달그락 (글 없음)
        guard Catalog.foodFor(age, kd).contains(where: { !Catalog.isFormula($0) && pet.count($0) > 0 }) else { AppModel.shared.showMain(tab: 2, note: "\(pet.name)에게 맞는 사료가 없어요"); return }
        if !isOut(bk), let why = takeOut(bk) { toast(why); return }
        if !isOut("foodbag"), let why = takeOut("foodbag") { toast(why); return }
    }

    func giveWater() {
        cardUntil = now + 12
        guard let pet = view(cardPid) else { return }
        if pet.age() < 21 { toast("아직 젖만 먹어요"); return }
        if isOut("jug") { putBack("jug"); return }
        let bk = Own.key("bowl_water", pet.key)
        guard pet.has("bowl_water") else { AppModel.shared.showMain(tab: 2, note: "\(pet.name) 물그릇이 필요해요"); return }
        if let b = prop(bk), b.fill > 0.95 { SoundBank.shared.play("clink", on: b.entity, gain: -16); return }
        if !isOut(bk), let why = takeOut(bk) { toast(why); return }
        if !isOut("jug"), let why = takeOut("jug") { toast(why); return }
    }

    func tapProp(_ e: Entity, at w: SIMD3<Float>? = nil) {
        guard now - lastGrabAt > 0.7 else { return }
        if let w, touchedDirectly(w) { return }
        var x: Entity? = e
        var uid = ""
        while let c = x { if let t = c.components[PropTag.self] { uid = t.id; break }; x = c.parent }
        guard let p = props.first(where: { $0.uid == uid }) else { return }
        useProp(p)
    }

    /// 바라보고 집기: 그릇·치울 것·패드는 어떻게 하는지 알려 줌 (바로 사라지거나 차지 않음 — 0.10.0, 그릇도 도구를 저절로 꺼내지 않음 — 0.10.2)
    private func useProp(_ p: Prop) {
        let o = ownerPet(p)
        let nm = o.map { $0.name + " " } ?? ""
        let baby = (o?.age() ?? 99) < 21
        switch p.base {
        // 그릇 탭: 봉지·물병을 저절로 꺼내지 않고 하는 법만 알려 줌 (0.10.2 요청 — 도구는 보관함에서 꺼냄)
        // 0.13.98: 양·쓴 횟수는 물건 모양(사료 더미·물 높이·패드 얼룩과 모서리 점·모래 덩어리)으로 보이므로 탭해도 알림을 띄우지 않음 —
        // 모양으로 알 수 없는 것(아직 젖만 먹음 · 채울 것이 하나도 없음)만 짧게. 0.14.12: 그때 '안 됨' 소리도 함께 (상점 안내는 소리로 전할 수 없어 글은 남김)
        case "bowl_food":
            if baby { sfx(p.item, .deny, on: p.entity); toast("\(nm)아직 젖만 먹어요") }
            else if p.fill < 0.95 && !isOut("foodbag") && !Catalog.foodFor(o?.age() ?? 60, o?.breed.kind ?? .dog).contains(where: { !Catalog.isFormula($0) && home.count($0) > 0 }) { sfx(p.item, .deny, on: p.entity); toast("사료가 없어요 · 상점에서 살 수 있어요") }
        case "bowl_water":
            if baby { sfx(p.item, .deny, on: p.entity); toast("\(nm)아직 젖만 먹어요") }
        case "pad":
            if (home.padTears > 0 || p.padUsed >= 3) && home.count("pad") == 0 && !isOut("padsheet") { sfx(p.item, .deny, on: p.entity); toast("새 패드가 없어요 · 상점에서 살 수 있어요") }
        case "litterbox":
            if home.litterUses == 0 && home.count("litter") == 0 && !isOut("litterbag") { sfx(p.item, .deny, on: p.entity); toast("고양이 모래가 없어요 · 상점에서 살 수 있어요") }
        case "poop": if home.count("bag") == 0 && !isOut("bag") { sfx(p.item, .deny, on: p.entity); toast("배변 봉투가 없어요 · 상점에서 살 수 있어요") }
        case "pee": if home.count("pad") == 0 && !isOut("padsheet") { sfx(p.item, .deny, on: p.entity); toast("닦을 패드가 없어요 · 상점에서 살 수 있어요") }
        default: break
        }
        publish()
    }

    // MARK: 매 화면
    private var laters: [(at: Double, run: () -> Void)] = []
    /// dt 초 뒤(이 장면의 시계)에 한 번 — 장면이 끝나면 함께 사라짐
    func later(_ dt: Double, _ f: @escaping () -> Void) { laters.append((now + dt, f)) }
    func tick(_ dt0: Float) {
        guard !ended, begun else { return }
        let paceT0 = CACurrentMediaTime()
        defer {
            if simClock == nil, spawned {
                AnomalyLog.shared.frame(gap: dt0, work: CACurrentMediaTime() - paceT0, pets: dogs.count, near: dogs.map { simd_distance($0.pos, userPos) }.min() ?? 0,
                                        eye: userPos.y - (room.floorY ?? 0))
            }
        }
        let dt = min(0.1, dt0)
        if simClock == nil { awayCatchUp(); sitterPoll() }
        now = simClock ?? CACurrentMediaTime()
        Prop.clock = now
        // 0.14.35: 팸이 '조금 뒤에' 할 일은 이 시계로 — 벽시계(asyncAfter)로 미루면 장면이 끝난 뒤에도 불려 앱이 멈출 수 있고(unowned s), 시뮬레이션 결과도 매번 달라짐
        if !laters.isEmpty {
            let due = laters.filter { $0.at <= now }
            laters.removeAll { $0.at <= now }
            for l in due { l.run() }
        }
        if simClock != nil { hour = 14 }
        else if now - hourAt > 20 {
            hourAt = now
            let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
            hour = Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60
        }
        room.tick(now: now, dt: dt)
        ear.tick(now: now)
        ear.refreshStatus()
        if let h = room.head() {
            userPos = simd_make_float3(h.columns.3)
            var f = -simd_make_float3(h.columns.2)
            if simd_length(f) > 0.05 { userLook = simd_normalize(f) }
            f.y = 0
            if simd_length(f) > 0.05 { userFwd = simd_normalize(f) }
            if !headOK { headOK = true; lastUser = userPos }
            updateBody(dt)
        }
        if !spawned { stepStart() }
        showCard()
        guard spawned else { return }
        canMeters()
        // 바닥 높이가 바뀌면(더 정확한 바닥 면을 알아봄) 놓아 둔 것들도 따라 내려앉힘
        if let fy = room.floorY, abs(fy - lastFloor) > 0.004 {
            lastFloor = fy
            settleFixed()
        }
        // 그릇·계단은 길찾기에서 비켜 감
        var ex: [(c: SIMD2<Float>, r: Float)] = []
        var dirt: [(c: SIMD2<Float>, r: Float)] = []
        navItems = []
        for p in props where p.heldBy == nil {
            // 길찾기에선 그릇 둘레 + 강아지 몸 반폭만큼 비켜 감 (0.10.3: 0.09 라 몸이 그릇을 걸치고 지나갔음 — 몸은 Dog.clearBody 가 마저 밀어냄)
            if p.id == "poop" { dirt.append((SIMD2<Float>(p.pos.x, p.pos.z), 0.07)); continue }
            guard p.kind != .toy && p.kind != .tool && !p.inMouth, !["bed", "litterbox"].contains(p.base), let pl = p.placed else { continue }
            // 0.13.90: 모든 바닥 물건은 정의서 조각을 몸 반폭 + 걸음 여유만큼 넓힌 원들로 (Fit.navCircles — 자동 검사가 이 원 밖을 걷는 몸이
            // 물건에 묻히지 않는지 봄). 입구가 있는 물건(하우스·터널)은 바깥 둘레 전체 — 드나들기는 입구 길로만.
            // 0.13.96: 그릇·물그릇도 다른 물건과 같은 여유 — 전엔 '머리가 위로 넘어간다'며 3cm 만 둬, 길이 그릇 바로 곁(몸 반폭보다 가까이)을
            // 지나 몸이 그릇을 걸치고 지나갔음. 먹으러 갈 땐 travel 이 목표가 든 원을 목표까지 줄여 그릇 앞에 섬
            ex.append(contentsOf: Fit.navCircles(pl, pad: Fit.navPad))
            navItems.append(pl)
        }
        // 내 몸 (0.12.8 다시 씀): 스캔 그물에 사람은 안 잡히므로 몸 캡슐(updateBody)을 길찾기에서 비켜 갈 원으로 (뿌리 자리 + 5cm)
        var bodyCircles: [(c: SIMD2<Float>, r: Float)] = []
        for c in userCaps {
            let len = simd_distance(c.a, c.b)
            let n = max(1, Int(ceil(len / 0.1)))
            for k in 0...n { bodyCircles.append((c.a + (c.b - c.a) * (Float(k) / Float(n)), c.r + 0.05)) }
        }
        // 내가 팸을 내려놓았던 내 몸 자리 (0.13.11): 자세·자리가 그대로인 동안 길찾기에서 비켜 갈 원으로 (지금 그 위에 있는 팸 자리는 빼고)
        bodySpots.removeAll { !PlaySession.sameSeat(userMode, hipXZ, userPos, $0) }
        let onBody = dogs.compactMap { $0.bodyPerch }
        for b in bodySpots where !onBody.contains(where: { simd_distance($0, b.p) < 0.2 }) {
            bodyCircles.append((SIMD2<Float>(b.p.x, b.p.z), 0.18))
        }
        room.nav.body = bodyCircles
        // 굴러오는 장난감이 내 몸(앉으면 다리 포함)을 뚫지 않게: 몸 캡슐 안으로 '들어오는 중'인 것만 튕겨 냄 (물리 상자는 두지 않음 —
        // 0.10.1: 아래로 쏘는 면 찾기에 상자가 잡혀 내려놓은 물건이 그 위에 떴음). 0.12.7 까지는 서 있을 때 몸통만 튕겼음
        if let fy = room.floorY, !userCaps.isEmpty {
            for p in props where p.kind == .toy && p.heldBy == nil && !p.inMouth {
                let q = p.pos
                guard q.y < fy + (userMode == 0 ? userPos.y - fy - 0.2 : 0.35) else { continue }
                let q2 = SIMD2<Float>(q.x, q.z)
                for c in userCaps {
                    let (dd, near) = PlaySession.segNear(q2, c.a, c.b)
                    guard dd < c.r + 0.03, dd > 1e-3 else { continue }
                    let n = (q2 - near) / dd, v = p.velocity, vn = v.x * n.x + v.z * n.y
                    if vn < -0.05 {
                        let out = SIMD2<Float>(v.x, v.z) - n * (1.35 * vn)
                        p.setVelocity(SIMD3<Float>(out.x, v.y, out.y), by: .body)
                    } else if vn < 0.25 && dd < c.r && userMode != 0 && !p.resting && (!Prop.stillOn || now - p.rest.causeAt < 3) {
                        // 0.13.58: 서 있을 땐 멈춘 장난감을 밀지 않음 — 선 몸 둘레는 머리 위치로 어림해, 몸을 숙여 보거나 곁을 지나기만 해도
                        // 바닥 장난감이 혼자 밀려났음(장난감이 제멋대로 움직임). 앉아 있을 때 다리 위에 놓인 것만 굴러 내려옴
                        // 내 몸(앉은 다리 등) 자리에 멈춰 있는 장난감은 다리에서 굴러 떨어지듯 바깥으로 (0.12.9: 다리 둘레에 놓인 장난감을
                        // 팸이 줍지 못하고 다가가기만 끝없이 되풀이했음 — 실제로도 다리 위에 놓인 장난감은 굴러 내려옴)
                        // 0.14.88: 막 놓거나 굴러온 3초 동안만 — 다리 둘레는 어림이라, 곁에 놓아 둔 것이 뒤늦게 깨면 또 밀려났음
                        p.setVelocity(SIMD3<Float>(n.x * 0.35, v.y, n.y * 0.35), by: .body)
                    }
                    break
                }
            }
        }
        // 가상 산책 안쪽 블랭키씨·그 팸 몸은 비켜 감 (0.13.6)
        room.nav.extra = ex + dirt + (walkWorld?.blankyBodies ?? [])
        navOther = dirt + (walkWorld?.blankyBodies ?? [])
        // 가림 그물: 강아지를 안고 있을 때만 끔 (안은 강아지는 늘 내 앞이라 가릴 것이 없고, 내 몸 스캔 면에 잘리지 않게).
        // 0.10.3 까지는 강아지가 75cm 안이거나 만지기만 해도 방 전체의 가림을 꺼서, 소파에 앉아 곁에 강아지가 있으면
        // 소파·가구 뒤의 그릇·패드·강아지까지 모두 가구를 뚫고 보였음. 속의 눈·혀가 보이던 진짜 원인(눈앞 잘림)은 0.10.1 에서 고침
        if !dogs.isEmpty {
            // 가상 산책 중엔 끔: 현실 벽 가림 그물이 가상 하늘·풍경을 지워 현실 벽이 보이게 됨 (가구 자리는 가상 사물이 덮음)
            // 0.13.78: 메인 메뉴 창이 열려 있는 동안에도 끔 — 창은 시스템이 시선 정면 몇 걸음 앞에 세우는데(앱이 거리를 정하는 API 없음),
            // 그 사이에 있는 현실 가구·벽의 가림 그물이 창을 가구 모양대로 잘라 먹었음(창이 가구 뒤에 있는 것처럼 가려짐)
            let off = dogs.contains { $0.holding } || (walkWorld?.hidesReal ?? false) || AppModel.shared.mainOpen
            if room.occlusion == off { room.occlusion = !off }
        }
        live(dt)
        hands(dt)
        toolsWork(dt)
        if now > beatAt {
            // 함께 있다는 표시를 20분마다 다시 올림 (아이폰은 이 표시가 2시간 넘게 안 오면 다시 알림을 울림)
            beatAt = now + 1200
            let t = Date().timeIntervalSince1970
            for i in fam.pets.indices { fam.pets[i].lastSim = t }
            Store.save(family: fam, force: true)
        }
        for p in props where p.base == "treatball" && p.hiddenTreats > 0 && p.entity.isEnabled { p.settleTreats() }      // 0.14.36 공 안 간식은 늘 아래쪽
        trackUser(dt)
        if !simStill { for d in dogs where !(hiddenForWalk && d.pid != outPid) { d.tick(dt) } }
        anomalyTick()
        pack(dt)
        let hold = dogs.contains { $0.holding }
        if hold != holding { holding = hold }
        walk(dt)
        walkWorldTick(dt)
        scanTick()
        foamShow(dt)
        // 물리로 굴러간 것이 바닥 밑·너무 멀리 가면 내 앞으로
        if let fy = room.floorY {
            for p in props where (p.kind == .toy || p.kind == .tool) && p.heldBy == nil && !p.inMouth {
                let q = p.pos
                // 0.14.88: 가만히 있는 것은 내가 멀리 갔다고 옮기지 않음 (전엔 다른 방으로 9m 넘게 가면 장난감이 내 앞에 나타났음)
                if q.y < fy - 0.4 || (simd_distance(q, userPos) > 9 && !(Prop.stillOn && p.resting)) {
                    if Prop.stillOn { rouse(p, .place); toyWatch.rebase() }      // 1/1: 되돌려 놓은 것을 '저절로 9m 움직임'으로 적던 것
                    p.setVelocity(.zero)
                    let q = outsideUser(SIMD2<Float>(userPos.x + userFwd.x * 0.6, userPos.z + userFwd.z * 0.6), 0.06, side: SIMD2<Float>(userPos.x + userFwd.x, userPos.z + userFwd.z))
                    p.entity.setPosition(SIMD3<Float>(q.x, fy + 0.2, q.y), relativeTo: nil)          // 내 다리 위가 아닌 곳 (0.12.8)
                }
            }
        }
        keepMessOff()
        rescueMess()
        settlePoops()
        if now > publishAt { publish() }
        if now > saveAt { saveAt = now + 15; saveLayout(); Store.save(family: fam) }
        retryPins()
        mergeTick()
    }

    /// 강아지 메뉴 카드: 강아지 위에서 나를 봄. 강아지가 아직 없으면(준비 중) 내 앞에
    @ObservationIgnored private var cardGoal: (at: SIMD3<Float>, k: Float, from: SIMD3<Float>)?

    /// 카드 자리: 뜰 때 한 번 정하고 그대로 둠 (0.7.0 까지 매 화면 강아지 머리를 따라가 강아지가 움직이면 같이 흔들려 어지러웠음).
    /// 강아지가 50cm 넘게 옮겨 가거나 내가 60cm 넘게 움직였을 때만 새 자리로 부드럽게 옮김
    private func showCard() {
        if cardOn && now >= cardUntil { cardOn = false }
        if toastText != nil && now >= toastUntil {
            if !toastQ.isEmpty { showToast(toastQ.removeFirst(), CACurrentMediaTime()) } else { toastText = nil; toastMain = false }
        }
        if let c = card {
            if c.isEnabled != cardOn { c.isEnabled = cardOn }
            if cardOn { follow(c, goal: &cardGoal, minD: 0.6, start: nil) } else { cardGoal = nil }
        }
        showToast()
    }

    /// 판(카드·메뉴판)을 정한 자리로: 뜰 때 한 번 정하고 그대로, 강아지가 50cm 넘게 옮겨 가거나 내가 60cm 넘게 움직였을 때만 부드럽게 옮김
    private func follow(_ c: Entity, goal: inout (at: SIMD3<Float>, k: Float, from: SIMD3<Float>)?, minD: Float, start: SIMD3<Float>?) {
        // 0.13.45: 팸이 움직이면 판도 따라가(50cm 넘게) 누르려는 순간 자리가 바뀌고, 팸 몸이 시선을 가렸다 말았다 하면 가까이·멀리 튀며 깜빡였음 →
        // 판은 뜰 때 자리 그대로. 내가 60cm 넘게 걸어가 멀어졌을 때만 새 자리로 (팸이 움직이는 건 판 자리에 영향 없음)
        if let g = goal {
            if simd_distance(g.from, userPos) > 0.6 { let want = cardSpot(c, minD: minD); goal = (want.at, want.k, userPos) }
        } else {
            let want = cardSpot(c, minD: minD)
            goal = (want.at, want.k, userPos)
            c.position = start ?? want.at                   // 메뉴판은 카드가 있던 자리에서 제자리로 부드럽게
            c.scale = SIMD3<Float>(repeating: want.k)
        }
        guard let g = goal else { return }
        let a = min(1, Float(1.0 / 60.0) * 5)
        c.position += (g.at - c.position) * a
        let k = c.scale.x + (g.k - c.scale.x) * a
        c.scale = SIMD3<Float>(repeating: k)
        c.look(at: c.position - (g.from - c.position), from: c.position, relativeTo: nil)
    }

    /// 판이 있을 곳: 강아지 몸 위(머리처럼 흔들리는 곳이 아닌 서 있는 자리 기준), 나를 향해 조금 앞. 앞을 가리는 것이 있으면 그보다 가까이.
    /// 0.10.15: 강아지가 바로 곁이면 너무 가까이 떴음 → 나와 수평으로 minD 보다 가깝지 않게(카드 0.6m, 메뉴판 0.85m).
    /// 판이 크면(메뉴판) 아래가 바닥에 묻히지 않게 올리고, 눈높이보다 높지 않게
    private func cardSpot(_ c: Entity, minD: Float) -> (at: SIMD3<Float>, k: Float) {
        var at = userPos + userFwd * 0.9 - SIMD3<Float>(0, 0.15, 0)
        var k = min(1.8, max(0.8, simd_distance(userPos, at) * 0.85))
        if let d = dog(cardPid) ?? dogs.first, d.entity.isEnabled {
            let g = d.entity.scale.x
            at = SIMD3<Float>(d.pos.x, d.pos.y + 0.36 * g, d.pos.z)
            k = min(1.8, max(0.8, simd_distance(userPos, at) * 0.85))
            at.y += 0.12 + 0.17 * k
            let v = userPos - at
            let l = simd_length(v)
            if l > 0.01 { at += v / l * min(0.15, l * 0.3) }
        }
        // 나와의 수평 거리
        var h = SIMD2<Float>(at.x - userPos.x, at.z - userPos.z)
        if simd_length(h) < minD {
            if simd_length(h) < 0.05 { h = SIMD2<Float>(userFwd.x, userFwd.z) }
            h = simd_normalize(h) * minD
            at.x = userPos.x + h.x; at.z = userPos.z + h.y
        }
        let b = c.visualBounds(relativeTo: c).extents
        k = min(1.8, max(0.8, simd_distance(userPos, at) * 0.85))
        if let fy = room.floorY {
            let half = b.y * k / 2
            at.y = max(at.y, fy + 0.12 + half)
            at.y = min(at.y, max(fy + 0.12 + half, userPos.y - 0.05))
        }
        let d0 = simd_distance(userPos, at)
        if d0 > 0.3 {
            let fr = freeDist(eye: userPos, center: at, halfW: b.x * k / 2, halfH: b.y * k / 2, skip: [c])
            if fr < d0 {
                let nd = max(0.4, fr - 0.06)
                at = userPos + (at - userPos) * (nd / d0)
                k *= nd / d0
            }
        }
        return (at, k)
    }

    /// 안내(가득 찼어요·봉지를 기울여 주세요 등): 보는 쪽 정면에서 조금 아래(약 15°), 0.8m — 시선 한가운데를 가리지 않으면서
    /// 뜨자마자 보이게. 0.10.14 까지는 카드 자리(강아지 위)에 떠서, 강아지가 옆에 있으면 시야 오른편 비스듬히 떠 잘 안 보였음.
    /// 고개를 크게(20° 넘게) 돌릴 때만 따라옴 (계속 따라다니면 어지러움)
    private func showToast() {
        guard let e = toastE else { return }
        let on = toastText != nil || (loading && canRehome)
        if e.isEnabled != on { e.isEnabled = on }
        guard on else { toastGoal = nil; return }
        let pitch: Float = 0.26
        let lk = userLook
        // 보는 쪽에서 15° 아래
        let upP = SIMD3<Float>(0, 1, 0) - lk * lk.y
        let dir = simd_length(upP) > 0.05 ? simd_normalize(lk * cos(pitch) - simd_normalize(upP) * sin(pitch)) : lk
        var want = userPos + dir * 0.8
        if let fy = room.floorY { want.y = max(want.y, fy + 0.2) }
        if let g = toastGoal {
            if simd_dot(g.look, lk) < cos(Float(0.35)) || simd_distance(g.at, want) > 0.45 { toastGoal = (want, lk) }
        } else {
            toastGoal = (want, lk)
            e.position = want
        }
        guard let g = toastGoal else { return }
        e.position += (g.at - e.position) * min(1, Float(1.0 / 60.0) * 6)
        e.look(at: e.position - (userPos - e.position), from: e.position, relativeTo: nil)
    }

    private func publish() {
        publishAt = now + 0.5
        let t = Date().timeIntervalSince1970
        for i in fam.pets.indices { fam.pets[i].lastSim = t }
        if shown != fam { shown = fam; AppModel.shared.family = fam }
    }

    /// 여는 동안의 시간 흐름 (욕구는 현실 시간으로, 포인트는 쓴 시간으로 — 팸 수만큼 더 쌓임, 0.11.0)
    /// 이미 알린 '챙길 때' (팸 → 종류)
    @ObservationIgnored private var careSeen: [String: Set<String>] = [:]
    /// 0.14.11: 공간을 연 채 기기를 벗거나 앱이 멈춘 동안 흐른 시간 따라잡기. 화면마다 시간은 0.1초까지만 세어(live), 멈춘 동안은 통째로
    /// 빠졌고, 돌아왔을 때(wake)도 공간이 열려 있으면 따라잡지 않아 — 반나절 뒤에 봐도 밥·물·화장실이 그대로였음(타샤 물 0).
    /// 이제 벽시계로 30초 넘게 비면 그 사이를 안 켠 동안과 같은 계산(Family.catchUp)으로 채우고, 그릇·패드·화장실·똥을 그 값에 맞춤
    @ObservationIgnored private var liveWall: Double = 0
    private func awayCatchUp() {
        let wall = Date().timeIntervalSince1970
        defer { liveWall = wall }
        guard liveWall > 0, spawned, wall - liveWall > 30 else { return }
        for i in fam.pets.indices { fam.pets[i].lastSim = liveWall }
        let poopsBefore = home.poops
        for l in fam.catchUp(wall, sitter: SitterBox.pending(fam)) { AnomalyLog.shared.note(AnomalyLog.care, l) }
        let here = UIApplication.shared.applicationState == .active          // 0.14.78: 뒤에서 잠깐 깨어난 것이면 함께 있는 것이 아님 (돌아오면 AppModel.wake 가 켬)
        for i in fam.pets.indices { fam.pets[i].together = here }
        for p in props where ["bowl_food", "bowl_water", "pad", "litterbox", "fountain"].contains(p.base) { fillFromState(p) }
        if home.poops > poopsBefore, let fy = room.floorY {
            let c = propBase("bed")?.pos ?? propBase("blanket")?.pos ?? userPos
            for i in poopsBefore..<min(6, home.poops) {
                let a = Float(i) * 2.1 + 0.7
                addMessProp("poop", at: SIMD3<Float>(c.x + cos(a) * 0.55, fy, c.z + sin(a) * 0.55), keep: false, why: "멈춘 동안")
                if i < home.poopBy.count, let m = props.last(where: { $0.id == "poop" }) { m.messBy = home.poopBy[i] }
            }
            saveLayout()
            messRescueAt = now + 20
        }
        Store.save(family: fam)
        SitterBox.clear(fam)
        publish()
        AnomalyLog.shared.add("멈췄던 \(Int((wall - liveWall) / 60))분을 따라잡음")
    }

    /// 0.14.32 펫시터: 공간을 연 동안 아이폰에서 온 부탁 (함께하는 중엔 폰 단추가 막히지만, 폰이 '함께 있음' 소식을 받기 전 짧은 틈에 올 수 있음).
    /// 10초마다 키-값 저장소를 보고, 반영하지 않은 부탁이 있으면 바로 반영 — 패드·화장실 모습을 새것으로, 알림과 소리
    @ObservationIgnored private var sitterAt: Double = 0
    private func sitterPoll() {
        let w = Date().timeIntervalSince1970
        guard w - sitterAt > 10 else { return }
        sitterAt = w
        let new = SitterBox.pending(fam)
        guard !new.isEmpty else { SitterBox.clear(Store.family); return }      // 저장된 것 기준으로만 지움
        for r in new {
            let line = Sitter.apply(r, to: &fam)
            AnomalyLog.shared.note(AnomalyLog.care, line)
            let s = Sitter.service(r.service)
            toast(line.contains("못 함") ? line.replacingOccurrences(of: "펫시터 · ", with: "펫시터가 ") : (s?.done ?? line))
            for p in props where p.base == "pad" || p.base == "litterbox" {
                fillFromState(p)
                if s?.needs == p.base { SoundBank.shared.play(p.base == "pad" ? "rustle" : "kibble", on: p.entity, gain: -12) }
            }
        }
        Store.save(family: fam, force: true)
        SitterBox.clear(fam)
        publish()
    }

    private func live(_ dt: Float) {
        let h = dt / 3600
        func c(_ v: Float) -> Float { min(1, max(0, v)) }
        for i in fam.pets.indices {
            var pet = fam.pets[i]
            let st = pet.stage
            let kd = pet.breed.kind
            let d = st.decay(kd)
            let sleeping = pet.asleep
            let k: Float = sleeping ? 0.45 : 1
            let a = dog(pet.id)?.act
            let active: Float = (a == .zoom || a == .fetch || a == .tug || a == .social || a == .heel) ? (a == .heel ? 2 : 6) : 1
            // 건강 관리 (0.13.8): 함께하는 동안에도 같은 규칙 — 때를 놓치면 병이 날 수 있고, 앓으면 덜 먹고 쉽게 지치고 건강이 떨어짐
            let ag = pet.age()
            let before = pet.ill
            Care.risk(&pet, ag: ag, h: h, month: Calendar.current.component(.month, from: Date()))
            _ = before                                                       // 앓기 시작하면 건강 고리에 빨간 점 (PetNote.badge)
            let fx = Care.effect(pet, ag: ag)
            // 챙길 때가 되면 건강 고리에 주황 점 (PetNote.badge) — 따로 알림 창을 띄우지 않음 (0.13.9)
            pet.food = c(pet.food - d.food * h * k * fx.hunger)
            pet.water = c(pet.water - d.water * h * k * (active > 1 ? 2 : 1))
            pet.potty = c(pet.potty - d.potty * h * k)
            if st.rawValue < Stage.social.rawValue { pet.potty = 1 }      // 0.14.27: 생후 3주 전 아기는 혼자 볼일을 보지 않음 (Sim catchUp 과 같게)
            pet.energy = min(fx.energyCap, c(pet.energy + (sleeping ? 0.22 : -st.awakeDrain(kd) * active * fx.drain) * h))
            if !sleeping { pet.fun = c(pet.fun - d.fun * h); pet.love = c(pet.love - d.love * h * 0.5) }
            pet.clean = c(pet.clean - (PetState.cleanDecay(kd) + fx.messy) * h)          // 0.13.85: 안 켠 동안과 같은 빠르기
            if pet.food < 0.08 || (pet.water < 0.08 && d.water > 0) { pet.health = max(0.25, pet.health - 0.02 * h) }
            else if fx.healthLoss > 0 { pet.health = max(fx.floor, pet.health - fx.healthLoss * h) }
            else { pet.health = min(1, pet.health + 0.012 * h * fx.recover) }
            fam.pets[i] = pet
        }
        // 포인트: 함께한 시간 12초에 1P (Sim.secPerPoint) × 팸 수 배율
        home.usedSec += Double(dt)
        // 0.13.55: 포인트 배율 — 팸 수 그대로 곱하던 것을 한 마리 1 · 두 마리 1.3 · 세 마리 이상 1.5 로.
        // 0.13.99: 산책·탐험은 한 마리만 나가므로 한 마리 배율
        let out = walking || explorePid != nil
        // 0.14.0: 두 마리 1.6 · 세 마리 이상 2.0 (사용자 정함 — 1.3·1.5 로는 하루 35분에 두 마리부터 살림이 모자랐음)
        let mult: Double = out ? 1 : (fam.pets.count >= 3 ? 2.0 : (fam.pets.count == 2 ? 1.6 : 1))
        home.pointFrac += Double(dt) / Sim.secPerPoint * mult
        if home.pointFrac >= 1 { let n = Int(home.pointFrac); home.points += n; home.pointFrac -= Double(n) }
    }

    // MARK: 손으로 집기·던지기·손뼉
    private func handFrame(_ h: HandState) -> simd_float4x4 {
        let z = h.fingers
        var y = h.palmN - z * simd_dot(h.palmN, z)
        y = simd_length(y) > 1e-4 ? simd_normalize(y) : SIMD3<Float>(0, 1, 0)
        let x = simd_cross(y, z)
        return simd_float4x4(SIMD4<Float>(x, 0), SIMD4<Float>(y, 0), SIMD4<Float>(z, 0), SIMD4<Float>(h.grip, 1))
    }

    private func hands(_ dt: Float) {
        let hs = room.hands
        for h in hs where h.seen {
            handSeenAt = now
            if h.pinch { pinchAt = now; pinchGrip = h.grip }
            for d in dogs where [h.palm, h.index, h.middle, h.thumb].contains(where: { d.nearBody($0, pad: 0.03) }) { handNearAt[d.pid] = now }
        }
        for i in 0..<2 {
            let h = hs[i]
            let grab = h.seen && (h.pinch || h.fist)
            if let p = held[i] {
                // 0.13.66: 던지는 순간 손 추적이 끊기면(빠른 손) 0.3초 동안 마지막 자리에 장난감이 멈춰 있다가 빠르기 0 으로 그 자리에 떨어졌음 —
                // 빠르게 움직이던 손의 추적이 끊기면 바로 그 빠르기로 놓음(던짐)
                if h.seen && p.kind == .toy && now - h.lastT > 0.06 && simd_length(h.vel) > 1.1 { release(i, p, h); continue }
                if !h.seen {
                    if now - h.lastT > 0.25 { release(i, p, h) }
                    continue
                }
                if !grab { openN[i] += 1 } else { openN[i] = 0 }
                if openN[i] >= 2 { release(i, p, h); continue }
                let m = handFrame(h) * p.grabRel.matrix
                p.entity.setTransformMatrix(m, relativeTo: nil)
                if let load = boxLoad[i] { for t in load where t.p.heldBy == nil && !t.p.inMouth { t.p.entity.setTransformMatrix(m * t.rel, relativeTo: nil) } }
                if p.id == "shampoo" { shampooTouch(p) }
            } else if grab && !wasGrab[i] {
                // 쥔 자리가 물건 겉에 닿을 만큼 가까울 때만 잡힘 (멀리서는 안 잡힘).
                // 바닥에 놓아 둔 것(담요·그릇…)은 엄지·검지로 집을 때만, 강아지를 만지는 손·강아지가 올라가 있는 잠자리는 안 잡힘
                // (0.1.x: 둘레 원으로 재서 담요 위 강아지를 쓰다듬는 손에 담요가 딸려 옴)
                let petting = dogs.contains { $0.touching }
                var best: Prop?
                var bd: Float = 9
                for p in props where p.kind != .mess && p.heldBy == nil && !p.inMouth {
                    // 작은 것(간식·덴탈 껌·공)은 손이 조금 빗나가도 잡히게 (0.9: 공중에 뜬 간식을 잡기 어려웠음)
                    var lim: Float = p.small ? 0.055 : 0.035
                    var gp = h.fist ? h.palm : h.grip
                    if p.kind == .fixed {
                        if !h.pinch || petting { continue }
                        if dogs.contains(where: { $0.entity.isEnabled && $0.isOn(p) }) { continue }
                        gp = h.grip
                        lim = 0.02
                    } else if petting { lim = 0.015 }
                    let d = p.grabDist(gp)
                    if d < lim && d < bd { bd = d; best = p }
                }
                // 0.13.93: 바구니 안으로 손을 넣어 장난감 곁에서 집으면 그 장난감 (바구니 테두리를 집으면 바구니째). 전엔 바구니 안이 바구니와의
                // 거리 0 으로 재져 늘 바구니가 통째로 들렸음
                if let bx = best, bx.base == "toybox" {
                    let l = bx.entity.convert(position: h.grip, from: nil)
                    if abs(l.x) < 0.18 && abs(l.z) < 0.13 && l.y > 0 && l.y < 0.22 {
                        var bt: Prop?, btd: Float = 9
                        for t in props where t.kind == .toy && t.heldBy == nil && !t.inMouth && inBox(t) {
                            let d = t.grabDist(h.grip)
                            if d < 0.06 && d < btd { btd = d; bt = t }
                        }
                        if let t = bt { best = t }
                    }
                }
                if let p = best {
                    if p.inMouth { continue }
                    held[i] = p
                    p.heldBy = i
                    if p.kind == .toy { for d in dogs where d.entity.isEnabled { d.toyLifted(p) } }      // 0.13.67: 드는 순간 근처 팸이 눈여겨봄
                    openN[i] = 0
                    p.setMode(.kinematic)
                    let pm = p.entity.transformMatrix(relativeTo: nil)
                    p.grabRel = Transform(matrix: handFrame(h).inverse * pm)
                    if p.base == "toybox" {
                        var load: [(p: Prop, rel: simd_float4x4)] = []
                        for t in props where t.kind == .toy && t.heldBy == nil && !t.inMouth {
                            let l = p.entity.convert(position: t.pos, from: nil)
                            guard abs(l.x) < 0.19 && abs(l.z) < 0.14 && l.y > -0.02 && l.y < 0.25 else { continue }
                            t.setMode(.kinematic)
                            load.append((t, pm.inverse * t.entity.transformMatrix(relativeTo: nil)))
                        }
                        boxLoad[i] = load
                    }
                    grabStart[i] = (now, p.pos)
                    lastGrabAt = now
                    // 삑삑이를 손으로 쥐면 삑 — 강아지가 듣고 돌아봄·달려옴 (0.10.3)
                    if p.base == "squeak" { SoundBank.shared.play("squeak", on: p.entity, gain: -8); chaser(for: p)?.heardSqueak(p) }
                }
            }
            wasGrab[i] = grab
        }
        // 손뼉
        if hs[0].seen && hs[1].seen {
            let gap = simd_distance(hs[0].palm, hs[1].palm)
            let closing = (palmGap - gap) / max(dt, 1e-3)
            if gap < 0.09 && closing > 0.9 && now - clapAt > 1.2 && held[0] == nil && held[1] == nil {
                clapAt = now
                for d in dogs { d.heard(true) }
            }
            palmGap = gap
        } else { palmGap = 1 }
    }

    private func release(_ i: Int, _ p: Prop, _ h: HandState) {
        held[i] = nil
        p.heldBy = nil
        lastGrabAt = now
        let fy = room.floorY ?? p.pos.y
        let load = boxLoad.removeValue(forKey: i) ?? []
        // 바구니를 내려놓으면 안의 장난감도 바구니 안 제자리에 (내려놓은 뒤 물리로 가라앉음)
        defer {
            let bm = p.entity.transformMatrix(relativeTo: nil)
            for t in load where t.p.heldBy == nil && !t.p.inMouth {
                t.p.entity.setTransformMatrix(bm * t.rel, relativeTo: nil)
                t.p.resting = false
                t.p.setMode(.dynamic)
                t.p.setVelocity(SIMD3<Float>(0, -0.01, 0), by: .hand)
            }
        }
        if p.kind == .fixed {
            // 바닥에 반듯하게 내려놓음. 거의 안 옮기고 바로 놓았으면 누른 것으로
            let moved = simd_distance(p.pos, grabStart[i].pos)
            let f = p.entity.orientation(relativeTo: nil).act(SIMD3<Float>(0, 0, 1))
            p.entity.setOrientation(Q.ry(atan2(f.x, f.z)), relativeTo: nil)
            if moved < 0.03 && now - grabStart[i].at < 0.6 {
                p.entity.setPosition(SIMD3<Float>(grabStart[i].pos.x, fy, grabStart[i].pos.z), relativeTo: nil)
                settleFixed()
                lastGrabAt = 0
                useProp(p)
                lastGrabAt = now
            } else {
                // 0.13.24: 소파·침대 같은 가구 위에서 놓으면 그 자리 바닥(가구 속)에 박혔음 → 낮은 곳(바닥 25cm 안)에 가구가 없는 가장 가까운 바닥으로.
                // 탁자 밑처럼 아래가 비어 있는 곳은 놓은 자리 그대로
                let ex = p.entity.visualBounds(relativeTo: p.entity).extents
                let hx = max(0.05, min(0.35, ex.x / 2)), hz = max(0.05, min(0.35, ex.z / 2))
                let q = lowClear(SIMD2<Float>(p.pos.x, p.pos.z), half: SIMD2<Float>(hx, hz), yaw: atan2(f.x, f.z))
                p.entity.setPosition(SIMD3<Float>(q.x, fy, q.y), relativeTo: nil)
                clearOfBabies(p)
                p.droppedAt = now
                settleFixed()
                SoundBank.shared.play("thump", on: p.entity, gain: -22)
                touchPlace(p.id)
                AnomalyLog.shared.note(AnomalyLog.place, String(format: "%@ 옮겨 놓음 (%.0fcm) → 새 고정점", placeName(p), moved * 100))
                pinProp(p)                   // 옮겨 놓은 자리에 새로 고정 (다음에도 그 자리 그대로)
                saveLayout()
                Store.save(family: fam)
            }
            return
        }
        p.showStream(nil, nil, water: false)
        // 노즈워크 매트 (0.13.83): 매트 위(높이 60cm 안)에서 간식을 놓으면 술 사이로 숨음 — 팸이 냄새로 찾아 먹음
        if Catalog.isTreat(p.item), let mat = props.first(where: { m in
            guard m.base == "snuffle", m.heldBy == nil, let t = m.top(at: p.pos) else { return false }
            return p.pos.y - (m.pos.y + t) < 0.6
        }), mat.hiddenTreats < 12 {
            mat.hideTreat(at: p.pos, item: p.item)      // 0.13.86: 놓은 자리 곁 방울 위에 숨음 (팸은 냄새로 그 자리를 찾아 감)
            syncHidden(mat)
            for d in dogs { d.smellNow() }             // 0.13.91: 숨기는 바스락 소리·냄새를 곧바로 맡음
            SoundBank.shared.play("rustle", on: mat.entity, gain: -18)
            vanish(p)
            _ = mat
            publish()
            return
        }
        // 간식 굴리는 공 (0.13.84): 공 바로 위(옆 12cm·위 40cm 안)에서 간식을 놓으면 공 안으로 들어감 (6개까지)
        if Catalog.isTreat(p.item), let ball = props.first(where: { b in
            b.base == "treatball" && b.heldBy == nil && !b.inMouth
                && simd_distance(SIMD2<Float>(b.pos.x, b.pos.z), SIMD2<Float>(p.pos.x, p.pos.z)) < 0.12 && p.pos.y - b.pos.y < 0.4
        }), ball.hiddenTreats < 6 {
            ball.hideTreat(at: ball.pos, item: p.item)
            for d in dogs { d.smellNow() }
            syncHidden(ball)
            SoundBank.shared.play("kibble", on: ball.entity, gain: -18)
            vanish(p)
            _ = ball
            publish()
            return
        }
        // 다 쓴 건강 관리 물건 (0.13.9): 주사기·물티슈는 쓴 봉투처럼 휴지통으로, 청진기·칫솔은 보관함으로 돌아가며 사라짐
        // 0.13.99 넣기는 손으로 (꺼내기와 같게): 다시 쓰는 도구(발톱깎이 등)는 놓으면 그 자리에 놓임 — 보관함에서 '넣기'. 다 써서 없어지는
        // 소모품(주사기·물티슈·약·치약 짠 것·검진 일회용 도구)만 쓴 봉투처럼 휴지통으로 (빈 껍데기를 넣어 둘 까닭이 없음)
        if Prop.careItems.contains(p.item) && p.used && Catalog.item(p.item)?.permanent != true {
            discard(p)
            publish()
            return
        }
        // 0.14.12 한 통 (사료 봉지·샴푸·치약·귀 세정제): 다 쓴 통은 놓으면 휴지통으로. 남았으면 아래에서 바닥으로 떨어져 그대로 (넣기 전까지 여러 팸에게 이어 씀)
        if let ck = canKey(p), home.left(ck) == 0 {
            p.showStream(nil, nil, water: false)
            discard(p)
            publish()
            return
        }
        // 0.14.12 다 부은 모래 봉지도 빈 봉투처럼 휴지통으로 (전엔 다 부으면 손에서 그냥 사라졌음)
        if p.id == "litterbag" && p.used {
            discard(p)
            publish()
            return
        }
        if p.id == "padsheet" || p.id == "bag" {
            if p.used {
                // 닦은 패드·채운 봉투는 놓으면 그 아래에 작은 휴지통이 나타나 그 안으로 버려짐 (0.12.8: 예전엔 그냥 사라졌음)
                discard(p)
                publish()
                return
            }
            if p.id == "padsheet" && p.pos.y - fy < 0.3 { layPad(p); return }
        }
        p.setMode(.dynamic)
        var v = h.seen ? h.vel : SIMD3<Float>(0, 0, 0)
        let sp = simd_length(v)
        if sp > 7 { v *= 7 / sp }
        if p.item == "frisbee" {
            // 원반 (0.13.10): 손목을 튕겨 던지듯 원반 면 둘레로만 빠르게 돎 (예전엔 공처럼 아무렇게나 굴러 바로 떨어졌음) — 날기는 frisbeeFly
            let n = p.entity.convert(direction: SIMD3<Float>(0, 1, 0), to: nil)
            p.setVelocity(v, spin: n * (n.y >= 0 ? 1 : -1) * 16 * min(1, sp / 1.5), by: .hand)
        } else {
            p.setVelocity(v, spin: SIMD3<Float>(Float.random(in: -3...3, using: &Rng.g), Float.random(in: -3...3, using: &Rng.g), Float.random(in: -3...3, using: &Rng.g)) * min(1, sp), by: .hand)
        }
        p.thrownAt = now
        p.releasePos = p.pos
        p.dropWatch = 1                  // 0.14.12: 바닥에 닿으면 떨어지는 소리 (dropSounds)
        p.chaseSent = sp > 1.1
        // 0.13.67 장난감 시나리오 다시: 전엔 놓는 순간 '가장 하고 싶어 하는 한 팸'을 골라 무조건 맡겼는데, 그 팸이 하필 공을 든 손을 보며
        // 엉덩이를 들고 조르던 팸이라 그 자세가 안 풀려 움직이지 못했고, 나머지는 아예 반응하지 않았음.
        // 이제: 던지는 순간엔 그 장난감을 눈여겨보던 팸만 (종·나이·기운에 따라) 바로 쫓아가고, 떨어져 멈추면 그 둘레 팸들이 저마다 확률로 반응
        if p.kind == .toy && p.item != "wand" {
            p.landPending = true
            p.throwSpeed = sp
            for d in dogs where d.entity.isEnabled { d.toyLaunched(p, thrown: sp > 1.1) }
        }
    }

    // MARK: 손에 든 도구 (0.10.0) — 봉지·물병을 그릇 위에서 기울여 붓기, 패드로 오줌 닦기, 봉투로 똥 줍기
    /// 0.14.12: 놓은 물건이 떨어져 바닥(가구 위)에 닿는 순간 소리 — 아래로 떨어지던 것이 멈추거나 튀어 오르면 닿은 것 (한 번만)
    private func dropSounds() {
        for p in props where p.dropWatch > 0 {
            if p.heldBy != nil || p.inMouth { p.dropWatch = 0; continue }
            let vy = p.velocity.y
            if p.dropWatch == 1 {
                if vy < -0.6 { p.dropWatch = 2 } else if now - p.thrownAt > 3 { p.dropWatch = 0 }
                continue
            }
            if vy > -0.1 { p.dropWatch = 0; sfx(p.item, .drop, on: p.entity) }
        }
    }

    private func toolsWork(_ dt: Float) {
        let fy = room.floorY ?? 0
        for p in props where p.heldBy != nil {
            switch p.id {
            case "foodbag", "jug": pour(p, dt)
            case "padsheet": wipe(p, dt, fy)
            case "bag": scoop(p)
            case "litterbag": pourLitter(p, dt)
            default: if Prop.careItems.contains(p.item) { careWork(p, dt) }
            }
        }
        dropSounds()
        animateChores(dt)
        animateHeals(dt)
        // 낚싯대: 끝에 달린 깃털이 줄에 매달려 흔들림 (손에 들었든 바닥에 놓였든)
        for p in props where p.item == "wand" { p.swingWand(dt, floor: fy) }
        // 흐르는 물그릇 (0.13.84): 꼭지 물이 일렁이고 졸졸 소리 (물이 있을 때, 2m 안이면 들림)
        for p in props where p.base == "fountain" {
            p.animateFlow(now)
            home.fountain = p.fill
            if p.fill > 0.05 && now > fountainSoundAt && simd_distance(p.pos, userPos) < 2.5 {
                fountainSoundAt = now + Double.random(in: 1.6...2.2, using: &Rng.g)
                SoundBank.shared.play(SoundBank.shared.has("trickle") ? "trickle" : "pour", on: p.entity, gain: -30, speed: Double.random(in: 0.92...1.06, using: &Rng.g))
            }
        }
        // 창가 해먹 (0.13.86): 누가 누워 있으면 천이 깊게 처지고, 올라타는 순간 출렁임
        for p in props where p.base == "cattower" && p.entity.isEnabled { p.animatePom(dt: dt) }
        for p in props where p.base == "catwheel" && p.entity.isEnabled {
            // 0.14.27 (형선님 7번 '캣휠에 아무것도 없는데 혼자 계속 돎'): 바퀴를 '굴리는 중'(wheelDriven) 표시는 타던 고양이가 캣휠 일을 끝낼 때만 껐음.
            // 그런데 탄 채 손에 든 간식·장난감·부르기 등으로 다른 일로 넘어가는 몇 곳은 목표를 먼저 바꾼 뒤 일을 바꿔(begin), 끄는 곳을 지나쳐 —
            // 표시가 켜진 채 남은 바퀴는 줄지 않는 마지막 빠르기로 끝없이 돌았음. 이제 화면마다 실제로 타는 팸이 없으면 끔 (그 뒤 천천히 멈춤)
            if p.wheelDriven && !dogs.contains(where: { $0.ridesWheel(p) }) {
                p.wheelDriven = false
                simLog?.append("캣휠: 타는 팸 없이 굴리는 중 표시가 남아 있어 끔")
            }
            if abs(p.wheelW) > 0.05 && !dogs.contains(where: { $0.ridesWheel(p) }) {
                simWheelFree += Double(dt); simWheelRun += Double(dt); simWheelFreeMax = max(simWheelFreeMax, simWheelRun)
            } else { simWheelRun = 0 }
            p.animateWheel(dt: dt)
        }
        for p in props where p.base == "hammock" {
            let c = p.entity.convert(position: SIMD3<Float>(0, Prop.hammockBed, 0), to: nil)
            // 해먹 위에 올라 있는 팸 (올라 있는 면 가운데가 이 해먹 둘레, 또는 몸이 천 위에 있음)
            let on = dogs.first { d in
                guard d.entity.isEnabled else { return false }
                if let q = d.perchedAt, simd_distance(SIMD2<Float>(q.x, q.z), SIMD2<Float>(c.x, c.z)) < 0.2, abs(q.y - c.y) < 0.08 { return true }
                return simd_distance(SIMD2<Float>(d.pos.x, d.pos.z), SIMD2<Float>(c.x, c.z)) < 0.16 && abs(d.pos.y - c.y) < 0.06
            }
            // 0.13.94: 올라 있는 팸의 몸 아래 끝(누우면 배가 2cm 남짓 내려옴 + 털)까지 천이 처져 몸을 받침 — 전엔 처짐이 정해진 값(8.5cm)이라
            // 털이 긴 고양이가 누우면 배·털이 천 밑으로 비쳐 나왔음(아래에서 보면 몸이 천을 뚫은 것처럼)
            var sag: Float?
            if let d = on {
                let lying = ["side", "belly", "curl", "down", "rest", "sleep", "loaf", "sit"].contains(d.anim.posture)
                let fur: Float = (d.cat ? 0.05 : 0.035) * d.anim.growth.coatBody * d.size
                // 0.14.5: 이 해먹에 올라 있으면(perchedAt) 0.14.1 부터 몸·털을 천 전체 넓이에서 디딘 높이(pos.y)로 눌러 받치므로, 몸 아래 끝은
                // pos.y — 털·배 길이만큼 더 깊게 처지면(위 부호 고침으로 이제 실제로 처짐) 몸과 천 사이가 떠 보임. 그 밖(몸만 천 위)은 전처럼
                let pressed = d.perchedAt.map { simd_distance(SIMD2<Float>($0.x, $0.z), SIMD2<Float>(c.x, c.z)) < 0.2 && abs($0.y - c.y) < 0.08 } ?? false
                let bottomW = pressed ? d.pos.y - 0.004 : d.pos.y - (lying ? 0.022 * d.size : 0.004) - fur
                let bottomL = p.entity.convert(position: SIMD3<Float>(d.pos.x, bottomW, d.pos.z), from: nil).y
                // 0.13.98: 천은 가운데가 가장 깊고 가장자리로 갈수록 얕아, 가운데만 몸 아래 끝에 맞추면 몸 둘레(누운 몸 길이·폭의 70%)에서는
                // 천이 몸보다 위에 있어 배·털이 천 밑으로 비쳐 나왔음(고친 뒤에도 되풀이된 까닭). 이제 몸 둘레 여러 점 중 천이 가장 얕은 곳까지
                // 몸 아래 끝에 닿게 처짐을 정함 — 천이 몸을 감싸 받침
                let f = SIMD3<Float>(d.fwd.x, 0, d.fwd.z), sd = SIMD3<Float>(-d.fwd.z, 0, d.fwd.x)
                let hl: Float = (lying ? 0.16 : 0.12) * d.size * 0.7, hw: Float = 0.09 * d.size * 0.7
                var dMin: Float = 1
                for k in 0..<8 {
                    let a = Float(k) * .pi / 4
                    let w = d.pos + f * (cos(a) * hl) + sd * (sin(a) * hw)
                    let l = p.entity.convert(position: w, from: nil)
                    dMin = min(dMin, Specs.slingDepth(l.x / Specs.slingHalf.x, l.z / Specs.slingHalf.y))
                }
                let need = (Prop.hammockTop - (bottomL - 0.004)) / max(0.35, dMin)
                sag = max(Prop.hammockSagFull, min(0.2, need))
                if pressed {
                    // 0.14.8: 해먹에 올라 있으면(털이 디딘 높이로 눌림) 몸 테두리(몸 길이·폭 끝 + 털 반)에서 천이 몸 바로 아래에 닿을 만큼만 처지게.
                    // 전엔 처짐을 늘 SagFull(8.5cm) 넘게 두어, 디딘 높이(hammockBed = 가장 깊은 곳보다 5.3cm 위)보다 천 가운데가 3cm 남짓 낮아
                    // 몸이 천 위에 떠 보였음 (사진: 해먹 위 타샤). 테두리에서 천이 몸보다 높아지지 않으니 0.14.5 의 '천 뚫고 보임'은 다시 생기지 않음
                    let fz = fur * 0.5
                    let hlP: Float = (lying ? 0.16 : 0.12) * d.size + fz, hwP: Float = 0.09 * d.size + fz
                    var pMin: Float = 1
                    for k in 0..<8 {
                        let a = Float(k) * .pi / 4
                        let l = p.entity.convert(position: d.pos + f * (cos(a) * hlP) + sd * (sin(a) * hwP), from: nil)
                        pMin = min(pMin, Specs.slingDepth(l.x / Specs.slingHalf.x, l.z / Specs.slingHalf.y))
                    }
                    let bodyL = p.entity.convert(position: SIMD3<Float>(d.pos.x, d.pos.y - 0.003, d.pos.z), from: nil).y
                    // 전보다 깊어지지는 않게 (비스듬히 누워 테두리가 천 귀퉁이에 걸리면 전 값 그대로)
                    sag = min(sag ?? 0.2, max(Prop.hammockSagEmpty, (Prop.hammockTop - bodyL) / max(0.35, pMin)))
                }
            }
            p.animateHammock(loaded: on != nil, dt: dt, sag: sag)
        }
        laserWork(dt)
        patWatch()
        frisbeeFly(dt, fy)
        // 0.13.42: '던짐'을 놓는 순간 손 빠르기(1.1m/s)로만 가려, 손을 놓을 때 손이 느려지면(손 추적 빠르기는 부드럽게 따라옴)
        // 멀리 날아간 원반·공에도 '곁에 내려놓음'(2.5m 안만 봄)으로 쳐서 팸들이 거의 반응하지 않았음 → 놓은 뒤 2.5초 안에
        // 실제로 90cm 넘게 날아가거나 굴러가면 그때 던진 것으로 알림
        // 0.13.55: 멈춘 장난감 재우기 (Prop.resting) — 0.8초 넘게 거의 안 움직이면 물리를 멈추고, 손에 들거나 팸이 건드리면 깸
        // 0.14.88: 위의 규칙(멈추면 재우고 이러저러하면 깨움)은 깨우는 셈이 조금만 틀려도 다시 움직였음 → restToys 로 바꿈 (아래는 견줌용)
        if Prop.stillOn { restToys(dt) }
        else if let fy = room.floorY {
            for p in props where p.kind == .toy && p.item != "wand" {
                if p.heldBy != nil { p.rest.wake(.hand, t: now) } else if p.inMouth { p.rest.wake(.pet, t: now) }
                if p.heldBy != nil || p.inMouth { p.resting = false; p.stillT = 0; continue }
                if p.resting {
                    // 0.13.94: 받치던 것이 비키면(밑에 깔렸던 고리·로프를 팸이 물어 감) 재운 채 공중에 떠 있었음 — 밑이 비었으면 깨워 떨어지게
                    if !supported(p, fy) { p.resting = false; p.stillT = 0; p.setMode(.dynamic); p.setVelocity(SIMD3<Float>(0, -0.05, 0), by: .support); continue }
                    // 0.13.75: 예전에 선 채 재워진 것도 깨워 넘어뜨림 (한 번 보고 다시는 안 봄)
                    if !p.tipChecked { p.tipChecked = true; if !inBox(p), let d = p.unstableTip() { p.resting = false; p.stillT = 0; tipOver(p, d) } }
                    continue
                }
                // 0.14.11: 바닥에서 구르는 공은 구름 저항으로 멈춤 (Prop.rollDrag) — 공이 바닥(그 자리 바닥 높이 + 반지름 + 1.5cm) 위에 있을 때만
                if ["ball", "ball_mini", "squeak_ball"].contains(p.item), p.pos.y - max(fy, room.floorAt(p.pos.x, p.pos.z) ?? fy) < p.restHalf.y + 0.015 {
                    p.rollDrag(dt, decel: 0.8)
                }
                let v = p.velocity
                if simd_length(v) < 0.03 && p.pos.y < fy + 0.6 && now - p.thrownAt > 1.5 {
                    p.stillT += dt
                    // 0.13.75: 길쭉한 것·납작한 것이 세워진 채 멈췄으면 재우지 않고 넘어뜨림 (고리·로프가 선 채 서 있었음)
                    // 바구니 안에 쌓인 것은 서로 기대 비스듬해도 그대로 (0.13.93 — 넘어뜨리기가 서로를 건드려 끝없이 꿈틀거렸음)
                    if p.stillT > 0.3, !inBox(p), let d = p.unstableTip() { p.stillT = 0; tipOver(p, d); continue }
                    if p.stillT > 0.8 { p.setVelocity(.zero); p.setMode(.kinematic); p.resting = true; p.tipChecked = true }
                } else { p.stillT = 0 }
            }
        }
        for p in props where p.kind == .toy && p.heldBy == nil && !p.inMouth && !p.chaseSent && now - p.thrownAt < 2.5 {
            let d = SIMD2<Float>(p.pos.x - p.releasePos.x, p.pos.z - p.releasePos.z)
            if simd_length(d) > 0.9 {
                p.chaseSent = true
                for dg in dogs where dg.entity.isEnabled { dg.toyLaunched(p, thrown: true) }
            }
        }
        if !Prop.stillOn { freeStuckToys() }
        // 0.13.67: 놓은 장난감이 바닥에 멈추면(또는 4초) 그 둘레 팸에게 알림
        if let fy = room.floorY {
            for p in props where p.kind == .toy && p.landPending {
                if p.heldBy != nil || p.inMouth { p.landPending = false; continue }
                let settled = now - p.thrownAt > 0.25 && simd_length(p.velocity) < 0.5 && p.pos.y < fy + 0.3
                if settled || now - p.thrownAt > 4 {
                    p.landPending = false
                    for dg in dogs where dg.entity.isEnabled { dg.toyLanded(p, thrown: p.chaseSent) }
                }
            }
        }
    }

    /// 세워진 채 멈춘 장난감을 넘어뜨림 (0.13.75): 선 쪽 끝을 d(수평) 쪽으로 기울이는 회전 + 살짝 밂
    private func tipOver(_ p: Prop, _ d: SIMD3<Float>) {
        p.setMode(.dynamic)
        let axis = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), d))
        p.setVelocity(d * 0.12, spin: axis * 4, by: .tip)
    }

    /// 팸이 닿을 수 없는 곳(구석·가구 틈·벽 밑)에 멈춘 장난감은 가장 가까운 갈 수 있는 바닥 쪽으로 살짝 굴러 나옴 (0.13.72).
    /// 전엔 구석에 멈춘 공에 팸이 가서 서성이다 포기했음 — 장난감은 늘 어떤 팸이든 입이 닿는 곳에 놓이게
    @ObservationIgnored private var stuckToyAt: Double = 0
    @ObservationIgnored private var stuckTries: [String: (n: Int, until: Double)] = [:]
    /// 재운 장난감 밑이 받쳐져 있는지: 바닥(그 자리 실제 바닥 높이) 가까이거나, 밑에 다른 물건(장난감·살림)이 있음
    func supported(_ p: Prop, _ fy: Float) -> Bool {
        let hh = p.restHalf
        let bottom = p.pos.y - min(hh.x, min(hh.y, hh.z))
        let floor = max(fy, room.floorAt(p.pos.x, p.pos.z) ?? fy)
        if bottom < floor + 0.02 { return true }
        let q = SIMD2<Float>(p.pos.x, p.pos.z)
        for o in props where o !== p && o.heldBy == nil && !o.inMouth && o.entity.isEnabled && o.kind != .mess {
            if o.kind == .fixed { if let t = o.top(at: p.pos), o.pos.y + t > bottom - 0.03 { return true }; continue }
            let oh = o.restHalf
            let r = max(oh.x, oh.z) + max(hh.x, hh.z) * 0.6
            if simd_distance(q, SIMD2<Float>(o.pos.x, o.pos.z)) < r && o.pos.y + max(oh.x, max(oh.y, oh.z)) > bottom - 0.02 && o.pos.y < p.pos.y { return true }
        }
        return false
    }
    /// 장난감 바구니 안에 든 장난감인지 (바구니 안쪽 · 벽 높이 아래)
    func inBox(_ p: Prop) -> Bool {
        for b in props where b.base == "toybox" && b.heldBy == nil && b.entity.isEnabled {
            let l = b.entity.convert(position: p.pos, from: nil)
            if abs(l.x) < 0.20 && abs(l.z) < 0.15 && l.y > -0.02 && l.y < 0.20 { return true }
        }
        return false
    }
    private func freeStuckToys() {
        guard now > stuckToyAt, let fy = room.floorY else { return }
        stuckToyAt = now + 0.7
        let nav = room.nav
        guard nav.ready, !nav.open, !hiddenForWalk else { return }
        for p in props where p.kind == .toy && p.heldBy == nil && !p.inMouth && p.entity.isEnabled {
            guard p.pos.y < fy + 0.12, simd_length(p.velocity) < 0.15, now - p.thrownAt > 1 else { continue }
            if let t = stuckTries[p.uid], now < t.until { continue }
            if inBox(p) { continue }                    // 바구니 안은 놓아 둔 곳 (팸은 바구니에서 꺼내 감 — toyboxStep)
            if reachable(p, fy) { stuckTries[p.uid] = nil; continue }
            let n = (stuckTries[p.uid]?.n ?? 0) + 1
            stuckTries[p.uid] = (n, n >= 4 ? now + 30 : now + 1.2)
            guard let d = wayOut(p) else { continue }
            let v = min(0.9, 0.35 + 1.6 * d.l)
            p.setVelocity(SIMD3<Float>(d.dir.x * v, 0.4, d.dir.y * v), by: .corner)
        }
    }

    /// 지금 있는 팸 가운데 누구든 이 장난감에 입이 닿는 몸 자리가 있는지
    private func reachable(_ p: Prop, _ fy: Float) -> Bool {
            let nav = room.nav
            // 0.13.93: 입이 닿는 곳인지는 정의서 공통 단계 '입 대기'(Fit.mouthStand)로 — 지금 있는 팸 중 누구든 장난감에 입이 닿는 몸 자리가 있으면 됨.
            // 0.13.90 까지는 길찾기 칸(살림 둘레 여유 원 포함)으로 봐, 0.13.90 에서 원이 넓어지자 바구니 안·캣타워·계단 곁 장난감이 모두
            // '닿지 않는 곳'이 되어 1.2초마다 위로 튕겨 굴러 나왔음 (바구니 안에서 끝없이 꿈틀·튐, 살림 곁 장난감이 저절로 움직임)
            let tq = SIMD2<Float>(p.pos.x, p.pos.z)
            let items = props.filter { $0.heldBy == nil && !$0.inMouth && $0.kind != .toy && $0.kind != .tool && $0.entity.isEnabled }.compactMap { $0.placed }
            let exSaved = nav.extra
            nav.extra = []
            var ok = false
            for d in dogs where d.entity.isEnabled {
                if Fit.mouthStand(d.petBody, at: tq, items: items, from: tq, footY: fy, ok: { c in nav.walkable(c.x, c.y, body: false) }) != nil { ok = true; break }
            }
            nav.extra = exSaved
            return ok
    }
    /// 가장 가까운 갈 수 있는 바닥 쪽 (방향, 거리)
    private func wayOut(_ p: Prop) -> (dir: SIMD2<Float>, l: Float)? {
        guard let c = room.nav.nearest(p.pos.x, p.pos.z, r: 10) else { return nil }
        let q = room.nav.center(c), d = SIMD2<Float>(q.x - p.pos.x, q.y - p.pos.z), l = simd_length(d)
        return l > 0.02 ? (d / l, l) : nil
    }

    // MARK: 0.14.88 장난감은 건드려야만 움직임 (FamCore ToyRest — 까닭과 예전 고침들이 놓친 것은 그 파일 머리말·WORKLOG 0.14.88)
    @ObservationIgnored let toyWatch = ToyWatch()
    @ObservationIgnored private var baseAt: Double = 0
    @ObservationIgnored private var baseN = 0

    /// 손·입에 있지 않은 장난감과 바닥에 놓인 손 도구 (낚싯대·빗·봉지 — 전엔 재우지 않아 늘 물리에 맡겨져 있었음)
    private func loose(_ p: Prop) -> Bool { (p.kind == .toy || p.kind == .tool) && p.heldBy == nil && !p.inMouth && p.entity.isEnabled }
    /// 제 고정점을 찾은 바닥 물건
    private func pinnedNow(_ p: Prop) -> Bool { p.kind == .fixed && p.heldBy == nil && propAnchor[p.id].flatMap { anchorM[$0] } != nil }

    private func rouse(_ p: Prop, _ c: ToyRest.Cause, led: Bool = false) {
        p.rest.wake(c, t: now, led: led)
        p.resting = false
        p.setMode(.dynamic)
    }

    private func restToys(_ dt: Float) {
        guard let fy = room.floorY else { return }
        let inHandBox = Set(boxLoad.values.flatMap { $0.map { $0.p.uid } })
        let measure = now > baseAt
        if measure { baseAt = now + 0.2; baseN += 1 }
        for (k, p) in props.enumerated() where p.kind == .toy || p.kind == .tool {
            if p.heldBy != nil || p.inMouth || inHandBox.contains(p.uid) {
                p.rest.wake(p.inMouth ? .pet : .hand, t: now); p.resting = false; p.fallV = nil; p.hangN = 0; continue
            }
            guard p.entity.isEnabled else { continue }
            if p.resting { if measure { checkBase(p, room: (baseN + k) % 5 == 0) }; continue }
            if p.fallV != nil { fallByHand(p, dt); continue }
            guard p.dynamicNow else { continue }                 // 꺼내서 집기를 기다리며 떠 있는 손 도구
            let v = p.velocity
            if ["ball", "ball_mini", "squeak_ball"].contains(p.item), p.pos.y - max(fy, room.floorAt(p.pos.x, p.pos.z) ?? fy) < p.restHalf.y + 0.015 {
                p.rollDrag(dt, decel: 0.8)
            }
            // 던지거나 팸이 찬 것이 닿지 않는 구석으로 굴러들면, 아직 구르는 동안 한 번만 트인 쪽으로 (멈춘 뒤에 다시 움직이지 않게)
            if p.kind == .toy, p.rest.mayCorner(speed: simd_length(SIMD2<Float>(v.x, v.z))), p.pos.y < fy + 0.12, abs(v.y) < 0.2,
               room.nav.ready, !room.nav.open, !hiddenForWalk, !inBox(p) {
                if !reachable(p, fy), let d = wayOut(p) {
                    let sp = min(0.9, 0.35 + 1.6 * d.l)
                    p.setVelocity(SIMD3<Float>(d.dir.x * sp, 0.15, d.dir.y * sp), by: .corner)
                    continue
                }
                p.rest.wake(.corner, t: now)                     // 닿는 곳 — 이번엔 더 안 봄
            }
            if p.rest.mayTip(now), !inBox(p), let d = p.unstableTip() { tipOver(p, d); continue }
            switch p.rest.step(pos: p.pos, v: v, t: now) {
            case .none: break
            case .drag(let a): p.rollDrag(dt, decel: a)
            case .sleep:
                let under = supporters(p), gap = under.isEmpty ? roomGap(p) : nil
                let hh = p.restHalf
                // 0.14.94: 받침이 눈으로 확인될 때까지 재우지 않음 (시간이 얼마나 지났든). 밑이 비었는데 안 떨어지면 물리가 밀려 있는 것 → 앱이 직접 떨어뜨림
                if under.isEmpty, let d = dropBelow(p), d > 0.04 {
                    if measure { p.hangN += 1 }
                    if p.hangN >= 4 { p.hangN = 0; p.fallV = 0; p.setVelocity(.zero); p.setMode(.kinematic) }
                    break
                }
                p.hangN = 0
                guard p.rest.maySleep(inAir: under.isEmpty && (gap ?? 9) > max(hh.x, max(hh.y, hh.z)) + 0.04, t: now) else { break }
                p.setVelocity(.zero); p.setMode(.kinematic); p.resting = true
                var b = ToyBase()
                b.on = under.map { (id: $0.uid, at: $0.pos) }
                b.gap = gap
                p.restOn = b
                p.rest.slept(y: p.pos.y)
            }
        }
    }

    /// 장난감 밑 끝에서 그 밑 어떤 것(방·물건·팸·손)까지 틈. 밑면 아홉 자리 가운데 가장 가까운 것 — 가장자리만 걸쳐도 받쳐진 것. 밑에 아무것도 안 보이면 nil
    private func dropBelow(_ p: Prop) -> Float? {
        guard let sc = root.scene else { return nil }
        let c = p.pos, h = p.worldHalf, bottom = c.y - h.y
        let to = min(room.floorY ?? bottom, bottom) - 0.1
        var best: Float?
        for i in -1...1 { for j in -1...1 {
            let x = c.x + Float(i) * h.x * 0.85, z = c.z + Float(j) * h.z * 0.85
            for r in sc.raycast(from: SIMD3<Float>(x, c.y + 0.02, z), to: SIMD3<Float>(x, to, z), query: .all, mask: .all, relativeTo: nil) where !under(r.entity, p.entity) {
                best = max(best ?? -999, r.position.y)
            }
        } }
        return best.map { max(0, bottom - $0) }
    }

    /// 물리가 밀려 공중에 멎은 것을 앱 시계로 떨어뜨림. 닿으면 다시 물리에 맡김
    private func fallByHand(_ p: Prop, _ dt: Float) {
        guard let v0 = p.fallV else { return }
        let d = dropBelow(p) ?? 0, v = v0 + 9.8 * dt, dy = min(v * dt, d)
        if dy > 0 { p.entity.setPosition(p.pos - SIMD3<Float>(0, dy, 0), relativeTo: nil) }
        if d - dy > 0.002 { p.fallV = v; return }
        p.fallV = nil
        p.setMode(.dynamic)
        p.entity.components.set(PhysicsMotionComponent())
    }

    /// 자는 장난감: 받치던 것이 정말 달라졌을 때만 깨움
    private func checkBase(_ p: Prop, room look: Bool) {
        let gone = p.restOn.lost { u in
            guard let o = props.first(where: { $0.uid == u }), o.heldBy == nil, !o.inMouth, o.entity.isEnabled else { return nil }
            return o.pos
        }
        var led = false
        if let id = gone {
            led = true
            if let o = props.first(where: { $0.uid == id }), o.heldBy == nil, !o.inMouth {
                led = o.kind != .fixed && o.rest.led && now - o.rest.causeAt < 8
            }
        } else {
            guard look, p.rest.mayRoomWake, p.restOn.roomLost(roomGap(p)) else { return }
        }
        if gone == nil { p.rest.roomWake(y: p.pos.y, t: now); p.resting = false; p.setMode(.dynamic) } else { rouse(p, .support, led: led) }
        p.entity.components.set(PhysicsMotionComponent(linearVelocity: SIMD3<Float>(0, -0.05, 0)))
    }

    /// 장난감 밑에 닿아 있을 만한 물건들 (넉넉하게 — 하나라도 달라지면 한 번 깨워 물리로 다시 앉힘)
    private func supporters(_ p: Prop) -> [Prop] {
        let hh = p.restHalf, q = SIMD2<Float>(p.pos.x, p.pos.z)
        let bottom = p.pos.y - min(hh.x, min(hh.y, hh.z))
        var out: [Prop] = []
        for o in props where o !== p && o.heldBy == nil && !o.inMouth && o.entity.isEnabled && o.kind != .mess {
            if o.kind == .fixed {
                // 그 물건 둘레 상자 안이면 (위·속·칸 어디든 — 캣타워 발판·바구니 안처럼 top 이 모르는 곳도)
                let l = o.entity.convert(position: p.pos, from: nil), h = o.restHalf
                if abs(l.x) < h.x + 0.03, abs(l.z) < h.z + 0.03, l.y > -0.02, l.y < 2 * h.y + 0.08 { out.append(o) }
                continue
            }
            let oh = o.restHalf
            let r = max(oh.x, oh.z) + max(hh.x, hh.z) * 0.6
            let top = o.pos.y + max(oh.x, max(oh.y, oh.z))
            if simd_distance(q, SIMD2<Float>(o.pos.x, o.pos.z)) < r, top > bottom - 0.02, o.pos.y < p.pos.y - 0.005 { out.append(o) }
        }
        return out
    }
    /// 장난감 가운데에서 그 밑 방 면(바닥·스캔한 가구)까지
    private func roomGap(_ p: Prop) -> Float? {
        surfaceBelow(p.pos, from: p.pos.y + 0.02, roomOnly: true).map { p.pos.y - $0 }
    }
    /// 물건 자리를 맞춘 뒤, 자는 장난감들이 적어 둔 받침 자리를 지금 자리로
    private func rebaseToys() {
        toyWatch.rebase()
        var at: [String: SIMD3<Float>] = [:]
        for q in props { at[q.uid] = q.pos }
        for p in props where p.resting { for i in p.restOn.on.indices { if let q = at[p.restOn.on[i].id] { p.restOn.on[i].at = q } } }
    }

    /// 바닥 높이를 고쳐 바닥 물건이 오르내리면(settleFixed), 그 위에서 자는 장난감도 그만큼 같이 (쌓인 것은 아래 것부터 차례로)
    private func liftToys(_ dy: [String: Float]) {
        guard Prop.stillOn, !dy.isEmpty else { return }
        var up = dy
        for p in props.filter({ loose($0) && $0.resting }).sorted(by: { $0.pos.y < $1.pos.y }) {
            guard let u = p.restOn.on.compactMap({ up[$0.id] }).max(by: { abs($0) < abs($1) }) else { continue }
            p.entity.setPosition(p.pos + SIMD3<Float>(0, u, 0), relativeTo: nil)
            up[p.uid] = u
        }
        rebaseToys()
    }
    /// 바닥 물건이 제 고정점을 따라 옮겨지면 그 위(바구니 안·쿠션 위)에서 자는 장난감도 같이
    private func carryToys(on o: Prop, _ d: simd_float4x4) {
        guard Prop.stillOn else { return }
        for p in props where loose(p) && p.resting && p.restOn.on.contains(where: { $0.id == o.uid }) {
            p.entity.setTransformMatrix(d * p.entity.transformMatrix(relativeTo: nil), relativeTo: nil)
        }
        rebaseToys()
    }

    private func toyWatchTick() {
        guard spawned, !hiddenForWalk else { return }
        let inHandBox = Set(boxLoad.values.flatMap { $0.map { $0.p.uid } })
        var ss: [ToyWatch.Sample] = []
        for p in props where (p.kind == .toy || p.kind == .tool) && p.entity.isEnabled {
            var s = ToyWatch.Sample(id: p.uid, name: Catalog.item(p.item)?.name ?? p.item, pos: p.pos)
            s.free = p.heldBy == nil && !p.inMouth && !inHandBox.contains(p.uid)
            s.alone = p.resting || p.rest.alone(now)
            if s.alone {
                let ago = now - p.rest.causeAt
                s.why = (p.resting ? "자던 중" : "깨어 있음") + " · 마지막 까닭 " + p.rest.cause.rawValue + (ago < 36000 ? " \(Int(ago))초 전" : "")
                if p.rest.wakes > 0 { s.why += " · 저절로 깸 \(p.rest.wakes)번" }
            }
            ss.append(s)
        }
        for e in toyWatch.feed(ss, t: now) {
            var l = e.line
            let near = dogs.filter { $0.entity.isEnabled }.min { simd_distance($0.pos, e.at) < simd_distance($1.pos, e.at) }
            if let d = near { l += " · 가까운 팸 \(fam.pet(d.pid)?.name ?? "") \(Int(simd_distance(d.pos, e.at) * 100))cm" }
            watch.note(.toy, who: e.name, v: e.d)
            AnomalyLog.shared.add(l)
            simLog?.append(l)
        }
    }

    /// 원반 날기 (0.13.10): 공 물리만 써서 아무리 살살 던져도 바로 바닥에 떨어졌음.
    /// 빠르게 도는 원반은 기울어진 채 버팀(자이로) — 면을 천천히 수평 쪽으로 세우고, 앞으로 나아가는 빠르기의 제곱에 비례해 위로 들림
    /// (2.5m/s 쯤에서 무게와 비슷 → 천천히 내려앉으며 미끄러지듯 날아감). 공기 저항으로 조금씩 느려지고, 느려지면(1m/s 아래) 그냥 떨어짐
    private func frisbeeFly(_ dt: Float, _ fy: Float) {
        for p in props where p.item == "frisbee" && p.heldBy == nil && !p.inMouth && now - p.thrownAt < 5 {
            guard p.pos.y > fy + 0.05 else { continue }
            var v = p.velocity
            let hs = simd_length(SIMD2<Float>(v.x, v.z))
            guard hs > 1.0 else { continue }
            let up = p.entity.convert(direction: SIMD3<Float>(0, 1, 0), to: nil)
            let flat = abs(up.y)                                         // 면이 수평일수록 잘 들림
            let lift = min(10.5, 1.55 * hs * hs) * flat
            v.y += lift * dt
            if v.y > 1.2 { v.y = 1.2 }
            let k = max(0, 1 - 0.22 * dt)
            v.x *= k; v.z *= k
            // 면을 수평 쪽으로 (기운 쪽으로 살짝 휘어 나감) + 면 둘레로 계속 돎
            let n = up.y >= 0 ? up : -up
            let fix = simd_quatf(from: n, to: simd_normalize(n + (SIMD3<Float>(0, 1, 0) - n) * min(1, 1.5 * dt)))
            p.entity.setOrientation(fix * p.entity.orientation(relativeTo: nil), relativeTo: nil)
            v.x += n.x * 1.2 * dt; v.z += n.z * 1.2 * dt
            p.setVelocity(v, spin: SIMD3<Float>(0, 14, 0), by: .fly)
        }
    }

    // MARK: 고양이 살림 (0.12.0)
    /// 모래 한 포 = 화장실 8번
    static let litterPer = Catalog.litterPer

    /// 손에 든 낚싯대 깃털 (세계 자리·빠르기) — 고양이가 노림. 레이저 포인터를 들고 있으면 비친 빨간 점 (0.13.84)
    func wandTip() -> (tip: SIMD3<Float>, speed: Float)? {
        if let w = props.first(where: { $0.item == "wand" && $0.heldBy != nil }) { return (w.tip, simd_length(w.tipV)) }
        if laserOn, let d = laserDot { return (d.position(relativeTo: nil), laserSpeed) }
        return nil
    }
    /// 깃털·빨간 점이 움직이는 빠르기 (세계, m/s) — 고양이가 갈 자리를 앞질러 봄 (0.13.96)
    func wandVel() -> SIMD3<Float> {
        if let w = props.first(where: { $0.item == "wand" && $0.heldBy != nil }) { return w.tipV }
        return laserOn ? laserVel : .zero
    }
    /// 빨간 점이 처음 비친 때 (갑자기 나타난 점에 눈이 감 — 0.13.96)
    @ObservationIgnored private(set) var laserOnAt: Double = 0
    @ObservationIgnored private var fountainSoundAt: Double = 0
    // MARK: 레이저 포인터 (0.13.84)
    /// 손에 든 포인터 앞(-z)으로 곧게 비춰 처음 닿는 면(바닥·가구·벽)에 빨간 점. 팸·손에 든 것은 지나감
    @ObservationIgnored private(set) var laserDot: ModelEntity?
    @ObservationIgnored private(set) var laserOn = false
    @ObservationIgnored private(set) var laserSpeed: Float = 0
    @ObservationIgnored private(set) var laserVel = SIMD3<Float>(0, 0, 0)
    @ObservationIgnored private var laserPrev = SIMD3<Float>(0, 0, 0)
    /// 마지막으로 점이 있던 자리·때 (포인터를 내려놓은 뒤 고양이가 그 둘레를 찾아봄)
    @ObservationIgnored private(set) var laserLast: (p: SIMD3<Float>, at: Double)?
    private func laserWork(_ dt: Float) {
        guard let l = props.first(where: { $0.item == "laser" && $0.heldBy != nil }), let sc = root.scene else {
            if laserOn, let d = laserDot { laserLast = (d.position(relativeTo: nil), now) }
            laserOn = false; laserDot?.isEnabled = false
            return
        }
        let a = l.entity.convert(position: l.careTip, to: nil)
        let dir = l.entity.convert(direction: SIMD3<Float>(0, 0, -1), to: nil)
        var hit: (p: SIMD3<Float>, n: SIMD3<Float>)?
        for h in sc.raycast(origin: a, direction: simd_normalize(dir), length: 6, query: .all, mask: .all, relativeTo: nil) {
            if dogs.contains(where: { under(h.entity, $0.entity) }) { continue }
            if props.contains(where: { $0.heldBy != nil && under(h.entity, $0.entity) }) { continue }
            if [card, toastE].contains(where: { $0 != nil && under(h.entity, $0!) }) { continue }
            hit = (h.position, h.normal); break
        }
        if laserDot == nil {
            let d = ModelEntity(mesh: .generateSphere(radius: 0.006), materials: [UnlitMaterial(color: UIColor(red: 1, green: 0.08, blue: 0.05, alpha: 1))])
            root.addChild(d)
            laserDot = d
        }
        guard let h = hit, let d = laserDot else { laserOn = false; laserDot?.isEnabled = false; return }
        let p = h.p + h.n * 0.003
        if !laserOn { laserPrev = p; laserVel = .zero; laserSpeed = 0; laserOnAt = now }
        // 0.13.96: 빠르기는 0.3초 남짓으로 고르게 (전엔 0.8 섞기라 한 화면 튐에 크게 흔들려, 바로 옆에서 살살 움직여도 '멈춘 점'으로 보고 반응하지 않았음)
        let v = dt > 1e-4 ? (p - laserPrev) / dt : SIMD3<Float>(0, 0, 0)
        let k = min(1, dt / 0.25)
        laserVel += (v - laserVel) * k
        laserSpeed = simd_length(laserVel)
        laserPrev = p
        d.setPosition(p, relativeTo: nil)
        d.isEnabled = true
        laserOn = true
    }

    /// 숨긴 간식(노즈워크 매트·간식 굴리는 공)을 살림 기록에 맞춤 (0.13.86 — 자리·종류까지)
    func syncHidden(_ p: Prop) {
        if p.base == "snuffle" { home.snuffle = p.hiddenTreats; home.snuffleAt = p.hiddenFlat; home.snuffleOf = p.hideItems }
        if p.base == "treatball" { home.treatball = p.hiddenTreats; home.treatballOf = p.hideItems }
    }

    /// 고양이가 모래 화장실을 한 번 씀
    func useLitter(_ box: Prop) {
        home.litterUses = max(0, home.litterUses - 1)
        fillFromState(box)
        for i in fam.pets.indices { fam.pets[i].litterUses = home.litterUses }
        // 0.13.99: 더러워진 모래는 덩어리로 보임 — 알림 없음
        publish()
    }

    /// 모래 봉지를 모래 화장실 위에서 기울이면 새 모래로 바뀜 (한 포를 다 부으면 8번)
    private func pourLitter(_ p: Prop, _ dt: Float) {
        guard !p.used else { return }                          // 0.14.12: 다 부은 봉지 — 놓으면 휴지통으로
        let up = p.entity.convert(direction: SIMD3<Float>(0, 1, 0), to: nil)
        let tilt = acos(min(1, max(-1, up.y)))
        let mouth = p.entity.convert(position: p.spout, to: nil)
        guard tilt > 1.13, p.spoutSideDown, let box = props.first(where: { $0.base == "litterbox" && $0.heldBy == nil }) else {
            p.showStream(nil, nil, water: false); tools.litterT = 0; return
        }
        // 떨어지는 자리(포물선)가 화장실 안이어야 (0.12.8)
        let v0 = up * 0.28
        let land = Prop.arc(mouth, v0, toY: box.pos.y + 0.045).at
        let l = box.entity.convert(position: land, from: nil)
        let h = mouth.y - box.pos.y
        guard abs(l.x) < 0.2 && abs(l.z) < 0.15 && h > 0.05 && h < 0.7 else { p.showStream(nil, nil, water: false); tools.litterT = 0; return }
        guard home.count("litter") > 0 else {
            p.showStream(nil, nil, water: false)
            if now > tools.denyAt { tools.denyAt = now + 1.5; sfx("litter", .deny, on: p.entity) }       // 0.14.12: 글 대신 '안 됨' 소리
            return
        }
        p.showStream(mouth, land, water: false, litter: true, v0: v0, dt: dt)
        if now > tools.soundAt { tools.soundAt = now + 0.55; SoundBank.shared.play("kibble", on: box.entity, gain: -14) }
        tools.litterT += dt
        if tools.litterT > 1.6 {
            tools.litterT = 0
            guard home.use("litter") else { return }
            home.litterUses = PlaySession.litterPer
            for i in fam.pets.indices { fam.pets[i].litterUses = home.litterUses }
            fillFromState(box)
            p.showStream(nil, nil, water: false)
            p.used = true                                       // 0.14.12: 빈 봉지는 손에 남고, 놓으면 휴지통으로 (전엔 손에서 그냥 사라짐)
            sfx("litter", .done, on: box.entity)
            saveLayout()
            publish()
        }
    }

    private func pour(_ p: Prop, _ dt: Float) {
        let water = p.id == "jug"
        let up = p.entity.convert(direction: SIMD3<Float>(0, 1, 0), to: nil)
        let tilt = acos(min(1, max(-1, up.y)))
        let mouth = p.entity.convert(position: p.spout, to: nil)
        var bowl: Prop?
        // 입구가 아래로 기울고(물병 60°·봉지 65° 넘게) 떨어지는 자리에 그릇이 있을 때만 쏟아짐 (0.12.8: 입구에서 기운 쪽으로 나가
        // 포물선으로 떨어짐 — 많이 기울일수록 세게). 팸이 여럿이면 그릇도 여럿 — 떨어지는 자리의 그 그릇에 (0.11.0)
        let lo: Float = water ? 1.05 : 1.13
        let v0 = up * (water ? 0.30 + 0.30 * min(1, max(0, (tilt - lo) / 1.2)) : 0.26)
        var land = mouth
        if tilt > lo && p.spoutSideDown {
            for b in props where (b.base == (water ? "bowl_water" : "bowl_food") || (water && b.base == "fountain")) && b.heldBy == nil {
                let lp = Prop.arc(mouth, v0, toY: b.pos.y + b.contentY).at
                let dxz = simd_distance(SIMD2<Float>(lp.x, lp.z), SIMD2<Float>(b.pos.x, b.pos.z))
                let h = mouth.y - b.pos.y
                if dxz < (b.base == "fountain" ? 0.095 : 0.065) && h > 0.03 && h < 0.7 { bowl = b; land = lp; break }
            }
        }
        // 0.14.33 (형선님 12/21 8번): 가득 찼다는 소리가 난 뒤엔 봉지·물병을 다시 들어 기울일 때까지 붓지 않음 — 전엔 기울인 채면 팸이 먹는 만큼
        // 계속 다시 채워져 한 끼가 더 나갔음
        guard let b = bowl, b.fill < 0.999, !tools.fullTold else {
            p.showStream(nil, nil, water: water)
            if bowl == nil { tools.fullTold = false; tools.pourDenied = false }
            else if let b = bowl, b.fill >= 0.999 { tools.fullTold = true }      // 이미 가득한 그릇에 기울여도 같게 (먹는 동안 다시 붓지 않음)
            return
        }
        let oi = ownerPet(b).flatMap { idx($0.id) }
        if water {
            b.fill = min(1, b.fill + dt * (b.base == "fountain" ? 0.25 : 0.42))
            if b.base == "fountain" { home.fountain = b.fill }
            else if let i = oi { fam.pets[i].waterBowl = b.fill }
        } else {
            let kd = oi.map { fam.pets[$0].breed.kind } ?? .dog
            // 0.13.55: 봉지 사료가 그 그릇 주인 종류에 맞지 않으면(강아지 사료를 고양이 그릇에) 붓지 않음 — 그 팸 사료 봉지를 따로 꺼내야 함.
            // 0.14.12: 글 대신 '안 됨' 소리 (기울이기를 멈췄다 다시 기울이면 또). 0.14.33: 붓는 동안 늘 봄 (전엔 손에 남은 한 끼가 있으면 건너뜀)
            let fid = p.foodId
            if !fid.isEmpty, let kinds = Catalog.item(fid)?.kinds, !kinds.contains(kd) {
                p.showStream(nil, nil, water: false)
                if !tools.pourDenied { tools.pourDenied = true; sfx("foodbag", .deny, on: p.entity) }
                return
            }
            // 0.14.12 한 봉지: 이 봉지에 든 사료만, 봉지에 남은 끼만큼 — 다 비면 '안 됨' 소리, 놓으면 휴지통 (새 봉지는 다시 꺼냄)
            guard !fid.isEmpty, home.left(fid) > 0 else {
                p.showStream(nil, nil, water: false)
                if !tools.pourDenied { tools.pourDenied = true; sfx("foodbag", .deny, on: p.entity) }
                return
            }
            if let i = oi { fam.pets[i].foodKind = fid }
            // 0.14.33 한 끼 = 빈 그릇 하나 가득: 부은 만큼 그 봉지의 지금 한 끼에 쌓고, 다 차면 한 끼를 씀 (반만 부은 나머지는 봉지에 남음)
            let add = min(1 - b.fill, dt * 0.5)
            b.fill += add
            home.pour(fid, add)
            if let i = oi { fam.pets[i].foodBowl = b.fill }
        }
        p.showStream(mouth, land, water: water, v0: v0, dt: dt)
        if now > tools.soundAt {
            tools.soundAt = now + (water ? 1.1 : 0.55)
            SoundBank.shared.play(water ? "pour" : "kibble", on: b.entity, gain: water ? -12 : -10)
        }
        if b.fill >= 0.999 && !tools.fullTold { tools.fullTold = true; SoundBank.shared.play("clink", on: b.entity, gain: -14) }
        if let o = ownerPet(b) { dog(o.id)?.foodComing(b) }          // 그 그릇 주인 팸만 와서 기다림
    }

    /// 손에 든 새 패드를 오줌 위에 대고 문지르면 닦임 (0.12.8: 닦는 동안 패드가 손안에서 구겨지고 아래부터 노랗게 젖으며,
    /// 오줌 웅덩이는 문지르는 쪽으로 번지듯 줄어듦)
    private func wipe(_ p: Prop, _ dt: Float, _ fy: Float) {
        guard !p.used, let i = p.heldBy else { return }
        if tools.wipeOf != p.uid { tools.wipeOf = p.uid; tools.wipeT = 0 }
        let c = SIMD2<Float>(p.pos.x, p.pos.z)
        guard let pee = props.first(where: { $0.id == "pee" && simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), c) < 0.13 }), p.pos.y - fy < 0.08 else {
            if tools.wipeT > 0 { p.wiping(tools.wipeT / 1.3, ph: 0) }
            return
        }
        let hv = room.hands[i].vel
        if simd_length(hv) > 0.05 {
            tools.wipeT += dt
            // 웅덩이가 문지르는 쪽으로 조금씩 끌려가며 줄어듦
            let m = SIMD3<Float>(hv.x, 0, hv.z) * (dt * 0.08)
            pee.entity.setPosition(pee.pos + m, relativeTo: nil)
        }
        p.wiping(tools.wipeT / 1.3, ph: Float(now) * 9)
        pee.fill = max(0, 1 - tools.wipeT / 1.3)
        if now > tools.soundAt { tools.soundAt = now + 0.45; SoundBank.shared.play("brush", on: p.entity, gain: -16) }
        if tools.wipeT > 1.3 {
            tools.wipeT = 0
            removeProp(pee)
            p.used = true
            // 0.13.55: 바닥 똥을 치워도 팸 몸이 깨끗해지지는 않음 (예전: 모든 팸 청결 +2%)
            SoundBank.shared.play("rustle", on: p.entity, gain: -16)
            publish()
        }
    }

    /// 손에 든 배변 봉투를 똥에 대면 주워 담음 — 똥이 바닥에서 봉투 속으로 들어가고(0.45초) 봉투가 불룩해지며 입구가 묶임 (0.12.8:
    /// 예전엔 똥이 그 자리에서 사라졌음). 봉투를 놓으면 휴지통으로 버림
    private func scoop(_ p: Prop) {
        guard !p.used, !scoops.contains(where: { $0.bag === p }) else { return }
        // 봉투 아래쪽(손이 쥔 위가 아니라 똥에 닿는 쪽)이 똥에 닿으면
        let low = p.entity.convert(position: SIMD3<Float>(0, -0.07, 0), to: nil)
        guard let poop = props.first(where: { q in q.id == "poop" && min(q.grabDist(low), q.grabDist(p.pos)) < 0.055 && !scoops.contains(where: { $0.poop === q }) }) else { return }
        var h = home
        h.poops = max(0, h.poops - 1)
        if let k = h.poopBy.firstIndex(of: poop.messBy) { h.poopBy.remove(at: k) } else if !h.poopBy.isEmpty { h.poopBy.removeFirst() }
        if h.poopBy.count > h.poops { h.poopBy.removeFirst(h.poopBy.count - h.poops) }
        home = h
        // 0.13.55: 바닥 똥을 치워도 팸 몸이 깨끗해지지는 않음 (예전: 모든 팸 청결 +2%)
        scoops.append((poop, p, 0, poop.pos))
        SoundBank.shared.play("rustle", on: p.entity, gain: -12)
    }

    // MARK: 건강 관리 (0.13.9) — 보관함에서 그 팸 몫으로 꺼낸 것을 손에 들고 그 팸에게 직접 씀
    /// 주사·청진기는 몸에 대고 잠깐, 물티슈는 몸에·칫솔은 입에 대고 문지르고, 약은 입에 대면 받아먹음.
    /// 다 쓰면 팸 둘레에 초록 십자가 피어오르고(건강이 좋아짐) 건강 고리가 오름. 그 물건이 필요 없는 팸(때가 아님·종류가 다름)에겐 아무 일도 없음
    /// 0.14.12 (5): 거품 샴푸는 병이 팸 몸(털 겉)에 닿을 때 그 한 팸에게만 — 전엔 손에 든 병이 머리에서 30cm 남짓 안에 들어온 팸이면
    /// 누구든(병을 옮기는 길에 스친 곁 팸까지) 거품이 나고 한 번씩 줄었음 (형선: 도카에게 썼는데 곁의 타샤에게도 발림 — 앱 문제).
    /// 같은 팸에 대고 있는 동안은 한 번만, 몸에서 뗐다가 다시 대야 다음 팸에게. 통이 비었으면 '안 됨' 소리
    @ObservationIgnored private var shampooAt: String?
    private func shampooTouch(_ p: Prop) {
        let touching = dogs.filter { $0.entity.isEnabled && $0.nearBody(p.pos, pad: 0) }
        guard let d = touching.min(by: { simd_distance(p.pos, $0.pos) < simd_distance(p.pos, $1.pos) }) else { shampooAt = nil; return }
        guard shampooAt != d.pid else { return }
        shampooAt = d.pid
        if d.foam > 0 { return }                         // 이미 거품 — 손으로 문지르면 됨
        guard home.useOpen("shampoo") else { sfx("shampoo", .deny, on: p.entity); return }
        d.foam = 1
        sfx("shampoo", .apply, on: p.entity)
        publish()
    }

    /// 건강 관리 물건을 팸에게 씀. 0.14.12 쓰임 갈래 (Catalog.useKind):
    /// 비소모품(발톱깎이) = 넣기 전까지 그대로, 여러 팸에게 이어 씀 · 한 통(치약·귀 세정제) = 통에 남은 번만큼 여러 팸에게 이어 씀 ·
    /// 패키지(물티슈·주사기·검진 도구) = 한 번 쓰면 끝(놓으면 휴지통) · 남는 것 없는 패키지(약) = 먹이면 사라짐.
    /// 안 될 때(필요 없는 팸·빈 통)는 글 대신 '안 됨' 소리 한 번 (같은 팸에 대고 있는 동안은 한 번만)
    private func careWork(_ p: Prop, _ dt: Float) {
        guard !p.used, let hi = p.heldBy else { return }
        let use = Catalog.useKind(p.item)
        let tip = p.entity.convert(position: p.careTip, to: nil)
        let mouth = Prop.careMouth.contains(p.item)
        let atHead = mouth || p.item == "earclean"            // 귀 세정제는 머리(귀)에 (0.13.84)
        let near = dogs.first { d in
            d.entity.isEnabled && (atHead ? simd_distance(tip, d.headWorld) < 0.10 * d.entity.scale.x + 0.05 : d.nearBody(tip, pad: 0.03))
        }
        if tools.careOf != p.uid { tools.careOf = p.uid; tools.careT = 0 }
        guard let d = near, let st = fam.pets.first(where: { $0.id == d.pid }) else { tools.careTold = ""; return }
        let k = p.uid + "|" + st.id
        if tools.careOn != st.id { tools.careOn = st.id; tools.careT = 0 }          // 다른 팸으로 옮기면 처음부터
        guard Care.needs(p.item, st), use != .can || home.left(p.item) > 0 else {
            // 필요 없는 팸·빈 통: 물건은 그대로 두고 '안 됨' 소리 한 번 (0.14.12 — 전엔 까닭을 글로 띄웠음). 떼었다 다시 대면 또
            if tools.careTold != k && now > tools.denyAt { tools.careTold = k; tools.denyAt = now + 1.2; sfx(p.item, .deny, on: p.entity) }
            return
        }
        let rub = p.item == "wipes" || p.item == "toothpaste" || p.item == "earclean"
        if rub {
            guard simd_length(room.hands[hi].vel) > 0.05 else { return }
            if now > tools.soundAt { tools.soundAt = now + 0.45; SoundBank.shared.play(p.item == "earclean" ? (SoundBank.shared.has("lather") ? "lather" : "brush") : "brush", on: p.entity, gain: -16) }
        }
        // 발톱깎이: 대고 있는 동안 똑똑 (0.13.84)
        if p.item == "nailclip" && now > tools.soundAt { tools.soundAt = now + 0.5; SoundBank.shared.play("clink", on: p.entity, gain: -20, speed: 1.6) }
        tools.careT += dt
        let need: Float = mouth && !rub ? 0.25 : (rub ? 1.2 : (p.item == "checkup" ? 1.5 : 0.7))
        guard tools.careT >= need else { return }
        tools.careT = 0
        switch use {
        case .durable: break                               // 발톱깎이: 그대로 다음 팸에게
        case .can: guard home.useOpen(p.item) else { return }       // 치약·귀 세정제: 통에서 한 번
        case .pack, .packGone: p.used = true
        }
        d.cared(p.item)
        careFX(d, kind: p.item == "wipes" || p.item == "earclean" ? 2 : (p.item == "toothpaste" ? 1 : 0))
        if use == .can { sfx(p.item, .apply, on: p.entity) }
        if mouth && !rub { removeProp(p) }                 // 약은 받아먹음
        publish()
    }

    /// 건강이 좋아짐: 팸 등 위로 작은 초록 십자 여럿이 피어올라 사라짐 (1.4초) + 맑은 소리
    @ObservationIgnored private var heals: [(e: Entity, t: Float)] = []
    private func healFX(_ d: Dog) { careFX(d) }
    /// 물건을 쓴 보람이 보이게 (0.13.55): 건강 = 초록 십자(등 위), 이·입 = 흰 반짝임(머리 둘레), 청결 = 하늘색 거품 방울(등 위)
    func careFX(_ d: Dog, kind: Int = 0) {
        let k = d.entity.scale.x
        let c = (kind == 1 ? d.headWorld : d.entity.convert(position: d.skin.T[J.spine], to: nil)) + SIMD3<Float>(0, 0.05 * k, 0)
        let g = Entity()
        g.position = c
        let m = UnlitMaterial(color: kind == 1 ? UIColor(white: 1, alpha: 1) : (kind == 2 ? UIColor(red: 0.6, green: 0.85, blue: 1, alpha: 1) : UIColor(red: 0.35, green: 0.92, blue: 0.55, alpha: 1)))
        for i in 0..<6 {
            let a = Float(i) / 6 * 2 * .pi + Float.random(in: -0.3...0.3, using: &Rng.g)
            let x = Entity()
            x.position = SIMD3<Float>(cos(a) * 0.09 * k, Float.random(in: 0...0.04, using: &Rng.g), sin(a) * 0.09 * k)
            if kind == 2 { x.addChild(ModelEntity(mesh: .generateSphere(radius: 0.007), materials: [m])) }
            else {
                x.addChild(ModelEntity(mesh: .generateBox(width: 0.016, height: 0.005, depth: 0.005), materials: [m]))
                x.addChild(ModelEntity(mesh: .generateBox(width: 0.005, height: 0.016, depth: 0.005), materials: [m]))
                if kind == 1 { x.orientation = simd_quatf(angle: .pi / 4, axis: SIMD3<Float>(0, 0, 1)) }
            }
            x.components.set(BillboardComponent())
            g.addChild(x)
        }
        root.addChild(g)
        heals.append((g, 0))
        SoundBank.shared.play("chime", on: d.entity, gain: -14)
    }

    /// 다 쓴 청진기·칫솔: 작아지며 사라짐 (보관함으로)
    private func vanish(_ p: Prop) {
        let m = p.entity.transformMatrix(relativeTo: nil)
        removeProp(p)
        let e = p.entity
        e.components.remove(PhysicsBodyComponent.self)
        e.components.remove(PhysicsMotionComponent.self)
        e.components.remove(CollisionComponent.self)
        e.components.remove(InputTargetComponent.self)
        let g = Entity()
        root.addChild(g)
        g.addChild(e)
        e.setTransformMatrix(m, relativeTo: nil)
        heals.append((g, -1))                              // t < 0: 작아지며 사라지는 것
    }

    private func animateHeals(_ dt: Float) {
        for k in heals.indices.reversed() {
            var h = heals[k]
            if h.t < 0 {
                h.t -= dt
                let u = min(1, -(h.t + 1) / 0.35)
                h.e.children.first?.scale = SIMD3<Float>(repeating: max(0.001, 1 - u))
                if u >= 1 { h.e.removeFromParent(); heals.remove(at: k) } else { heals[k] = h }
                continue
            }
            h.t += dt
            let u = h.t / 1.4
            for (i, x) in h.e.children.enumerated() {
                x.position.y += dt * (0.09 + 0.02 * Float(i % 3))
                x.scale = SIMD3<Float>(repeating: max(0.001, min(1, h.t / 0.2) * (1 - max(0, u - 0.6) / 0.4)))
            }
            if u >= 1 { h.e.removeFromParent(); heals.remove(at: k) } else { heals[k] = h }
        }
    }

    // MARK: 줍고 버리는 모습 (0.12.8)
    @ObservationIgnored private var scoops: [(poop: Prop, bag: Prop, t: Float, from: SIMD3<Float>)] = []
    @ObservationIgnored private var bins: [(bin: Entity, lid: Entity, item: Entity, from: SIMD3<Float>, rot: simd_quatf, t: Float, thud: Bool, k: Float)] = []

    private func animateChores(_ dt: Float) {
        for k in scoops.indices.reversed() {
            var sc = scoops[k]
            sc.t += dt
            let bottom = sc.bag.entity.convert(position: SIMD3<Float>(0, -0.068, 0), to: nil)
            let u = Q.ss(min(1, sc.t / 0.45))
            var q = sc.from + (bottom - sc.from) * u
            q.y += 0.035 * sin(.pi * u)
            sc.poop.entity.setPosition(q, relativeTo: nil)
            sc.poop.entity.setScale(SIMD3<Float>(repeating: 1 - 0.35 * u), relativeTo: nil)
            if sc.t >= 0.45 || !props.contains(where: { $0 === sc.bag }) {
                removeProp(sc.poop)
                sc.bag.used = true
                scoops.remove(at: k)
                saveLayout()
                publish()
            } else { scoops[k] = sc }
        }
        for k in bins.indices.reversed() {
            var b = bins[k]
            b.t += dt
            let t = b.t
            // 휴지통이 나타나며 뚜껑이 열림
            let pop = Q.ss(min(1, t / 0.22)) * (1 - Q.ss(max(0, (t - 1.25) / 0.25)))
            b.bin.scale = SIMD3<Float>(repeating: max(0.001, pop))
            let open = Q.ss(min(1, max(0, (t - 0.08) / 0.25))) * (1 - Q.ss(max(0, (t - 0.72) / 0.2)))
            b.lid.orientation = simd_quatf(angle: -1.45 * open, axis: SIMD3<Float>(1, 0, 0))
            // 물건: 휴지통 위로 → 안으로 떨어짐
            let top = b.bin.position(relativeTo: nil) + SIMD3<Float>(0, 0.30, 0)
            let inside = b.bin.position(relativeTo: nil) + SIMD3<Float>(0, 0.07, 0)
            if t < 0.40 {
                let u = Q.ss(max(0, (t - 0.04) / 0.36))
                // 0.13.55: 휴지통보다 큰 것(다 쓴 패드)은 올라가며 접히듯 작아져 들어감 (전엔 새 패드와 겹친 채 그냥 바뀌었음)
                if b.k < 0.999 { b.item.setScale(SIMD3<Float>(repeating: 1 - (1 - b.k) * u), relativeTo: nil) }
                b.item.setPosition(b.from + (top - b.from) * u, relativeTo: nil)
                b.item.setOrientation(simd_slerp(b.rot, simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), u), relativeTo: nil)
            } else if t < 0.62 {
                let u = (t - 0.40) / 0.22
                b.item.setPosition(top + (inside - top) * (u * u), relativeTo: nil)
                b.item.setScale(SIMD3<Float>(repeating: b.k * (1 - 0.3 * u)), relativeTo: nil)
            } else if b.item.isEnabled { b.item.isEnabled = false; SoundBank.shared.play("rustle", on: b.bin, gain: -18) }
            if t > 0.92 && !b.thud { b.thud = true; SoundBank.shared.play("thump", on: b.bin, gain: -20) }      // 뚜껑 닫힘
            if t > 1.5 {
                b.bin.removeFromParent()
                b.item.removeFromParent()
                bins.remove(at: k)
            } else { bins[k] = b }
        }
    }

    /// 쓴 봉투·패드를 버림: 놓은 자리 아래 바닥(내 몸 밖)에 작은 페달 휴지통이 생겨 뚜껑이 열리고, 물건이 그 안으로 들어간 뒤 닫히고 사라짐
    private func discard(_ p: Prop) {
        let from = p.pos, rot = p.entity.orientation(relativeTo: nil)
        removeProp(p)
        discardEntity(p, from: from, rot: rot)
    }
    private func discardEntity(_ p: Prop, from: SIMD3<Float>, rot: simd_quatf) {
        let fy = room.floorY ?? from.y - 0.5
        let e = p.entity
        e.components.remove(PhysicsBodyComponent.self)
        e.components.remove(PhysicsMotionComponent.self)
        e.components.remove(CollisionComponent.self)
        e.components.remove(InputTargetComponent.self)
        root.addChild(e)
        e.setPosition(from, relativeTo: nil)
        var at = SIMD2<Float>(from.x, from.z)
        let toMe = SIMD2<Float>(userPos.x, userPos.z) - at
        if simd_length(toMe) < 0.25 { at -= simd_normalize(toMe + SIMD2<Float>(1e-4, 0)) * (0.25 - simd_length(toMe)) }
        at = outsideUser(at, 0.10, side: at - SIMD2<Float>(userFwd.x, userFwd.z) * 0.01)
        // 0.13.55: 휴지통 자리는 다른 물건·팸·내 몸과 겹치지 않는 빈 바닥으로 (놓은 자리에서 가까운 곳부터 둘레를 찾음) —
        // 전엔 놓은 자리 그대로라 잠자리·그릇·팸 몸 속에 휴지통이 생기곤 했음
        at = binSpot(near: at)
        let (bin, lid) = PlaySession.makeBin()
        bin.position = SIMD3<Float>(at.x, fy, at.y)
        bin.orientation = simd_quatf(angle: atan2(userPos.x - at.x, userPos.z - at.y), axis: SIMD3<Float>(0, 1, 0))     // 페달이 나를 보게
        bin.scale = SIMD3<Float>(repeating: 0.001)
        root.addChild(bin)
        let ext = e.visualBounds(relativeTo: e).extents
        let big = max(ext.x, ext.z)
        bins.append((bin, lid, e, from, rot, 0, false, big > 0.16 ? 0.16 / big : 1))
        SoundBank.shared.play("rustle", on: e, gain: -14)
    }

    /// 작은 페달 휴지통 (높이 20cm): 몸통 + 뒤쪽 경첩에 달린 뚜껑 + 앞 페달
    private static func makeBin() -> (Entity, Entity) {
        let root = Entity()
        var bm = PhysicallyBasedMaterial()
        bm.baseColor = .init(tint: UIColor(red: 0.90, green: 0.90, blue: 0.88, alpha: 1))
        bm.roughness = .init(floatLiteral: 0.35)
        bm.clearcoat = .init(scale: 0.4)
        bm.faceCulling = .none
        let body = ModelEntity(mesh: Geo.lathe([(0, 0), (0.070, 0), (0.078, 0.006), (0.084, 0.188), (0.087, 0.196)], seg: 32) ?? .generateBox(size: 0.1), materials: [bm])
        root.addChild(body)
        let inner = ModelEntity(mesh: Geo.lathe([(0.083, 0.192), (0.077, 0.012), (0, 0.012)], seg: 32) ?? .generateBox(size: 0.01),
                                materials: [Geo.mat(SIMD3<Float>(0.22, 0.22, 0.24), rough: 0.6)])       // 안쪽 검은 봉투
        root.addChild(inner)
        let hinge = Entity()
        hinge.position = SIMD3<Float>(0, 0.197, -0.087)
        root.addChild(hinge)
        let lid = ModelEntity(mesh: Geo.lathe([(0, 0.012), (0.060, 0.010), (0.088, 0.003), (0.090, -0.002), (0, -0.002)], seg: 32) ?? .generateBox(size: 0.1), materials: [bm])
        lid.position = SIMD3<Float>(0, 0, 0.087)
        hinge.addChild(lid)
        let pedal = ModelEntity(mesh: .generateBox(width: 0.05, height: 0.012, depth: 0.03, cornerRadius: 0.004), materials: [Geo.mat(SIMD3<Float>(0.35, 0.35, 0.37), rough: 0.5)])
        pedal.position = SIMD3<Float>(0, 0.012, 0.092)
        root.addChild(pedal)
        return (root, hinge)
    }

    /// 손에 든 새 패드를 바닥 가까이에서 놓음 → 그 자리에 깔림 (깔려 있던 패드는 걷어 냄)
    private func layPad(_ sheet: Prop) {
        let fy = room.floorY ?? sheet.pos.y
        let at = SIMD3<Float>(sheet.pos.x, fy, sheet.pos.z)
        let yaw = PlaySession.yawOf(sheet.entity.transformMatrix(relativeTo: nil))
        removeProp(sheet)
        let old = prop("pad")
        let oldAt = old?.pos ?? at, oldRot = old?.entity.orientation(relativeTo: nil) ?? simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        if old == nil { home.placed.append("pad") } else { removeProp(old!) }
        let pad = Prop("pad")
        add(pad, at: at, yaw: yaw)
        // 0.13.55: 다 쓴 패드는 접히듯 작아지며 휴지통에 버려짐 (새 패드를 놓은 뒤라 휴지통은 새 패드를 비켜 생김)
        if let o = old { discardEntity(o, from: oldAt, rot: oldRot) }
        pad.fill = 0
        home.padUses = 3
        home.padTears = 0
        home.padLaidAt = Date().timeIntervalSince1970
        settleFixed()
        touchPlace("pad")
        pinProp(pad)
        SoundBank.shared.play("rustle", on: pad.entity, gain: -12)
        saveLayout()
        Store.save(family: fam)
        publish()
    }

    @ObservationIgnored private var tellAt: Double = 0
    private func tell(_ t: String) {
        guard now > tellAt else { return }
        tellAt = now + 4
        toast(t)
    }

    // MARK: 함께 사는 팸들 (0.11.0)
    @ObservationIgnored private var packAt: Double = 0
    @ObservationIgnored private var claims: [String: (pid: String, until: Double)] = [:]

    /// 손에 든 간식·장난감, 던진 장난감은 한 팸만 맡음 (여럿이 한 곳으로 몰려 몸이 겹치지 않게).
    /// 맡은 팸이 계속 붙들고 있는 동안(1초마다 다시 맡음)은 다른 팸은 지켜봄
    func claim(_ p: Prop, _ pid: String) -> Bool {
        if let c = claims[p.uid], c.pid != pid, c.until > now, dog(c.pid)?.entity.isEnabled == true { return false }
        claims[p.uid] = (pid, now + 1.0)
        return true
    }

    // MARK: 이상 동작 감시 (0.14.11 — FamCore/Anomaly.swift · AnomalyLog.swift)
    /// 팸끼리 겹침·물건에 묻힘·뜸·발 없이 미끄러짐·짧은 동작 되풀이·멈춤을 화면마다 재어 짧은 글로 남김 (테스트 모드와 상관없이 늘)
    @ObservationIgnored let watch = AnomalyWatch()
    /// 화면 없는 시뮬레이션 (0.14.11, ios/SimTests): 정해 준 시계 · 이상 동작 글을 모아 둘 곳. 앱에선 늘 nil
    @ObservationIgnored var simClock: Double?
    @ObservationIgnored private var simStill = false
    @ObservationIgnored var simLog: [String]?
    /// 0.14.25 이상 장면 기록 (FamCore/AnomalyScene.swift) — 이상이 잡힌 순간 앞 4초·뒤 3초
    @ObservationIgnored let scenes = SceneRecorder()
    /// 화면 없는 시뮬레이션: 끝난 장면 글을 모아 둘 곳 (앱에선 nil)
    @ObservationIgnored var simScenes: [String]?
    /// 0.14.23 알아듣고도 하지 않은 재주 (Dog.cmdCheck) — 이상 동작 기록에 한 줄
    func noteTrickMiss(_ line: String) {
        AnomalyLog.shared.add(line)
        AnomalyLog.shared.note(AnomalyLog.voice, line)
        simLog?.append(line)
    }
    /// 0.14.27 돌봄·배변 기록 (젖병 한 번·볼일 한 번마다 한 줄) — 이상 동작 기록 파일의 '돌봄·배변' 칸
    func noteCare(_ line: String) {
        AnomalyLog.shared.note(AnomalyLog.care, line)
        simLog?.append("돌봄 " + line)
    }
    /// 0.14.27 들은 말·재주 기록 (형선님 2번 — 0.14.26 기록엔 말·재주 줄이 없어 무엇을 못 알아들었는지 볼 수 없었음)
    func noteVoice(_ line: String) {
        AnomalyLog.shared.note(AnomalyLog.voice, line)
        simLog?.append("말 " + line)
    }
    /// 화면 없는 시뮬레이션: 팸이 장난감을 물어 내 앞에 내려놓은 수 (앱에서도 세기만 하고 쓰지 않음)
    @ObservationIgnored var simFetched = 0
    /// 0.14.27 시뮬레이션: 아무도 타지 않은 캣휠이 도는 시간 (초) — 천천히 멈추는 몇 초만 있어야 함
    @ObservationIgnored var simWheelFree: Double = 0
    @ObservationIgnored var simWheelFreeMax: Double = 0
    @ObservationIgnored private var simWheelRun: Double = 0
    @ObservationIgnored private var watchMeasureAt: Double = 0
    private func anomalyTick() {
        let measure = now > watchMeasureAt
        if measure { watchMeasureAt = now + 0.2 }
        let on = dogs.filter { $0.entity.isEnabled && !(hiddenForWalk && $0.pid != outPid) }
        let smp = on.map { $0.watchSample(measure: measure) }
        let ev = watch.feed(smp, t: now)
        // 0.14.25 이상 장면 기록: 0.25초마다 모든 팸 한 줄씩 (앞 4초를 늘 들고 있음) — 끝난 장면은 기록 파일에
        if scenes.due(now) {
            let wch = scenes.watching
            var fs: [SceneRecorder.Frame] = []
            for (k, d) in on.enumerated() { fs.append(d.sceneFrame(smp[k], t: now, detail: wch.contains(d.pid))) }
            for sc in scenes.push(fs, t: now) {
                AnomalyLog.shared.addScene(sc)
                simScenes?.append(contentsOf: sc)
            }
        }
        let idsOf = { (who: String) -> [String] in
            let names = who.split(separator: "·").map { String($0) }
            return on.filter { d in names.contains(self.fam.pet(d.pid)?.name ?? "\u{0}") }.map { $0.pid }
        }
        // 새로 시작된 일(겹침·묻힘·뜸·되풀이·멈춤)과 미끄러짐(끝나야 거리를 앎)은 장면을 엶, 끝난 줄은 열린 장면에 더하기만
        for e in watch.begun + ev.filter({ $0.kind == .slide }) {
            let ids = idsOf(e.pet)
            if !ids.isEmpty { scenes.trigger(kind: e.kind.key, title: e.kind.title, ids: ids, line: e.line, t: now) { self.sceneReplay(e.kind.key, focus: ids) } }
        }
        for e in ev {
            AnomalyLog.shared.add(e.line)
            simLog?.append(e.line)
            // 그 일에 든 팸마다: 0.14.13 바로 앞 까닭 글(길 못 찾음·멈춤 등)을 기록 다음 줄에 — 기록만으로 어느 검사에서 그랬는지 보게
            for d in on where e.pet.split(separator: "·").contains(where: { String($0) == fam.pet(d.pid)?.name }) {
                if let w = d.recentWhy() { AnomalyLog.shared.add("  ↳ \(fam.pet(d.pid)?.name ?? "") 앞서: \(w)") }
                // 0.14.84 미끄러짐은 무엇이 몸을 옮겼는지도 (장면은 마지막 8개만 남아 없을 때가 많음)
                if e.kind == .slide, let w = d.movedLately(5) { AnomalyLog.shared.add("  ↳ \(fam.pet(d.pid)?.name ?? "") 5초 동안 \(w)cm") }
                d.dbg("이상: \(e.kind.title)")
            }
            if e.kind != .slide && !watch.begun.contains(where: { $0.kind == e.kind && $0.pet == e.pet }) {
                let ids = idsOf(e.pet)
                if !ids.isEmpty { scenes.trigger(kind: e.kind.key, title: e.kind.title, ids: ids, line: e.line, t: now, canOpen: false) { nil } }
            }
        }
        toyWatchTick()
        AnomalyLog.shared.tick(now: now)
    }

    /// 0.14.25 이상 장면을 시뮬레이션에서 다시 돌릴 자리 (JSON 한 줄): 팸(종·나이·4초 앞 자리·하던 일·목표), 둘레 2.5m 물건, 둘레 길찾기 칸
    private func sceneReplay(_ kind: String, focus: [String]) -> String? {
        guard let fy = room.floorY else { return nil }
        let fd = dogs.filter { focus.contains($0.pid) }
        guard !fd.isEmpty else { return nil }
        var cx: Float = 0, cz: Float = 0
        for d in fd { cx += d.pos.x; cz += d.pos.z }
        cx /= Float(fd.count); cz /= Float(fd.count)
        let c = SIMD2<Float>(cx, cz)
        var pets: [ReplayCase.Pet] = []
        for d in dogs where d.entity.isEnabled {
            guard let p = fam.pet(d.pid) else { continue }
            let f0 = scenes.oldest(d.pid)
            let at = f0?.pos ?? d.pos
            guard focus.contains(d.pid) || simd_distance(SIMD2<Float>(at.x, at.z), c) < 2.5 else { continue }
            pets.append(ReplayCase.Pet(species: p.species, name: p.name, male: p.male, age: d.age, p: [at.x, at.y, at.z], yaw: f0?.yaw ?? d.yaw,
                                       act: f0?.act ?? "idle", phase: f0?.phase ?? 0, goal: f0?.goal.map { [$0.x, $0.y] }, focus: focus.contains(d.pid)))
        }
        var items: [ReplayCase.Item] = []
        for p in props where p.heldBy == nil && !p.inMouth && p.kind != .tool {
            let w = p.pos
            guard simd_distance(SIMD2<Float>(w.x, w.z), c) < 2.5 else { continue }
            var y: Float = 0
            if let pl = p.placed { y = atan2(pl.az.x, pl.az.y) } else { y = PlaySession.yawOf(p.entity.transformMatrix(relativeTo: nil)) }
            items.append(ReplayCase.Item(id: p.item, p: [w.x, w.y, w.z], yaw: y))
        }
        var nav: ReplayCase.Nav?
        let g = room.nav
        if g.ready && !g.open && !g.savedOnly, let c0 = g.index(cx, cz) {
            let r = 20
            let i0 = max(0, c0 % NavGrid.n - r), j0 = max(0, c0 / NavGrid.n - r)
            let w = min(NavGrid.n, c0 % NavGrid.n + r + 1) - i0, h = min(NavGrid.n, c0 / NavGrid.n + r + 1) - j0
            let rows = ReplayCase.navRows(i0: i0, j0: j0, w: w, h: h) { i, j -> Character in
                let k = j * NavGrid.n + i
                if g.seen[k] == 0 { return "_" }
                return g.block[k] > 0 ? "#" : "."
            }
            nav = ReplayCase.Nav(ox: g.ox, oz: g.oz, cell: NavGrid.cell, n: NavGrid.n, i0: i0, j0: j0, rows: rows)
        }
        let rc = ReplayCase(kind: kind, floorY: fy, pets: pets, props: items, nav: nav, user: [userPos.x, userPos.y, userPos.z])
        return rc.json()
    }

    // 0.14.13: 테스트 모드(머리 위 글) 없앰 — 설정에서 옵션을 지움. 이상 동작 기록이 그 몫을 함

    /// 던지거나 삑 소리를 낸 장난감을 쫓을 팸: 놀 수 있는 팸 가운데 가장 놀고 싶고 가까운 팸
    func chaser(for p: Prop) -> Dog? {
        let ok = dogs.filter { $0.entity.isEnabled && $0.canPlay }
        guard let d = ok.max(by: { $0.playScore(p) < $1.playScore(p) }) else { return dogs.first }
        claims[p.uid] = (d.pid, now + 1.5)
        return d
    }

    func relate(_ a: String, _ b: String, _ dv: Float) {
        fam.rel[Family.pair(a, b)] = max(-1, min(1, fam.relation(a, b) + dv))
    }

    /// 몇 초마다 가까이 있는 두 팸을 골라 어울리게 함 (사이·기운·기분·나이·크기에 맞게 — Dog.chooseSocial)
    private func pack(_ dt: Float) {
        guard dogs.count > 1, spawned, now > packAt else { return }
        packAt = now + Double.random(in: 3...6, using: &Rng.g)
        claims = claims.filter { $0.value.until > now }
        let free = dogs.filter { $0.entity.isEnabled && $0.socialReady }
        guard free.count >= 2 else { return }
        var best: (Dog, Dog, Float)?
        for i in 0..<free.count {
            for j in (i + 1)..<free.count {
                let d = simd_distance(free[i].pos, free[j].pos)
                if d < 3.5 && (best == nil || d < best!.2) { best = (free[i], free[j], d) }
            }
        }
        guard let pair = best, Float.random(in: 0...1, using: &Rng.g) < 0.5 else { return }
        let a = pair.0.eagerness >= pair.1.eagerness ? pair.0 : pair.1
        let b = a === pair.0 ? pair.1 : pair.0
        let kind = Dog.chooseSocial(a, b, rel: fam.relation(a.pid, b.pid))
        guard a.socialRoom(with: b, kind) else { return }          // 0.14.64 마주 설 자리가 없으면 다음 기회에
        a.startSocial(with: b, kind, lead: true)
        b.startSocial(with: a, kind, lead: false)
    }

    // MARK: 산책·거품
    private func walk(_ dt: Float) {
        let moved = simd_distance(SIMD2<Float>(userPos.x, userPos.z), SIMD2<Float>(lastUser.x, lastUser.z))
        lastUser = userPos
        guard let wp = walkPid, let d = dog(wp), d.entity.isEnabled, let i = idx(wp) else { leash?.isEnabled = false; rope = []; ropeHand = nil; leashHand = nil; return }
        if moved < 0.2 {
            fam.pets[i].walkM += moved
            fam.pets[i].fun = min(1, fam.pets[i].fun + moved * 0.01)
            fam.pets[i].energy = max(0, fam.pets[i].energy - moved * 0.0008)
            fam.pets[i].bond = min(1, fam.pets[i].bond + moved * 0.0004)
        }
        leashStep(d, dt)
    }

    /// 산책 줄 (0.12.10): 목걸이 고리 ↔ 내 손(없으면 허리께).
    /// · 고리: 목걸이 둘레에서 줄이 끌리는 쪽으로 미끄러져 감 (실제 목걸이가 당기는 쪽으로 돌아가듯). 이름표 둘레(목 앞 아래 ±55°)는 비켜 목 뒤로 돌아감
    /// · 줄: 점 24개를 이은 줄 — 무게로 처지고, 머리·몸·목·바닥에 걸려 몸을 뚫지 않음
    /// · 길이: 멀어지면 손잡이에서 풀려 팽팽, 가까워지면 그만큼 남아 늘어짐 → 곧바로(0.1초 뒤, 0.2초 남짓에) 손잡이 태엽이 감아 들여 다시 거의 팽팽 (자동 줄 3m)
    private func leashStep(_ d: Dog, _ dt: Float) {
        let n = 24
        // 손잡이 (0.13.0): 자동 줄 손잡이를 쥔 손 — 주먹 안을 가로지르는 손잡이 막대, 그 앞(손가락 쪽)에 줄이 감긴 통, 통 앞 끝에서 줄이 나옴.
        // 손 틀: W = 손목 → 손바닥(앞), N = 손바닥 면 방향, L = 손마디 줄. 손이 안 보이면 허리께에서 팸 쪽을 향해 듦
        var hp = userPos - SIMD3<Float>(0, 0.55, 0) + simd_normalize(SIMD3<Float>(userFwd.x, 0, userFwd.z) + SIMD3<Float>(0, 0, 1e-4)) * 0.15
        var W = d.neckWorld - hp; W = simd_length(W) > 1e-3 ? simd_normalize(W) : SIMD3<Float>(0, 0, -1)
        var N = simd_cross(SIMD3<Float>(0, 1, 0), W); N = simd_length(N) > 1e-3 ? simd_normalize(N) : SIMD3<Float>(1, 0, 0)
        // 줄을 쥔 손 (0.13.2): 오른손·왼손 어느 쪽이든, 중간에 바꿔 쥐어도 따라감.
        // 지금 쥔 손을 그대로 두고, 다른 손이 주먹을 쥔 채 0.4초 넘게 있고 지금 손은 펴져 있거나 안 보이면 그 손으로 옮김.
        // 간식을 든 손은 줄 손으로 고르지 않음
        let hs = room.hands
        let treatHand = Set(props.compactMap { $0.heldBy })
        func usable(_ i: Int) -> Bool { i < hs.count && hs[i].seen && !treatHand.contains(i) }
        if let c = leashHand, !usable(c) { leashLost += dt; if leashLost > 1.5 { leashHand = nil } } else { leashLost = 0 }
        if let c = leashHand, usable(c) {
            if let o = hs.indices.first(where: { $0 != c && usable($0) && hs[$0].fist }), !hs[c].fist {
                leashSwap += dt
                if leashSwap > 0.4 { leashHand = o; leashSwap = 0 }
            } else { leashSwap = 0 }
        } else if let o = hs.indices.first(where: { usable($0) && hs[$0].fist }) ?? hs.indices.first(where: { usable($0) && hs[$0].right }) ?? hs.indices.first(where: { usable($0) }) {
            leashHand = o; leashSwap = 0
        }
        var thumbSide: Float = 1
        var holdLast = false
        if let li = leashHand, !usable(li), let o = ropeHand { hp = o; holdLast = true }      // 쥔 손이 잠깐 안 보이면 그 자리에 둠
        if let li = leashHand, usable(li) {
            let h = hs[li]
            hp = h.palm
            let w = h.palm - h.wrist
            if simd_length(w) > 0.02 { W = simd_normalize(w) }
            let nn = h.palmN - W * simd_dot(h.palmN, W)
            if simd_length(nn) > 0.05 { N = simd_normalize(nn) }
        }
        // 세 축의 감김 순서 (어느 손이든 같은 계산): x × y = z 여야 회전 행렬이 됨 → L = N × W, N = W × L.
        // 0.12.12 는 L = W × N 이라 축 하나가 뒤집힌 '거울 행렬'이었고, 그것을 회전으로 바꾸며 손잡이가 제멋대로 돌았음 (0.13.1)
        var L = simd_cross(N, W); L = simd_length(L) > 1e-3 ? simd_normalize(L) : SIMD3<Float>(0, 1, 0)
        N = simd_normalize(simd_cross(W, L))
        // 엄지 쪽 (왼손·오른손에 따라 반대) — 멈춤 단추를 엄지 아래에
        if let li = leashHand, usable(li) { thumbSide = simd_dot(hs[li].thumb - hs[li].palm, L) >= 0 ? 1 : -1 }
        let hq = holdLast ? handleQ : simd_quatf(simd_float3x3(L, N, W))
        // 손이 보였다 안 보였다 할 때 손잡이·줄 끝이 순간이동하지 않게
        if let o = ropeHand, simd_distance(o, hp) < 1.2 {
            hp = o + (hp - o) * min(1, dt * 14)
            handleQ = simd_slerp(handleQ, hq, min(1, dt * 12))
        } else { handleQ = hq }
        ropeHand = hp
        let hb = hp + handleQ.act(SIMD3<Float>(0, 0.025, 0.118))                 // 줄이 나오는 곳: 통 앞 끝
        leashTip = hb
        if leash == nil {
            let g = Entity()
            root.addChild(g)
            let cyl = MeshResource.generateCylinder(height: 1, radius: 1)
            let rm = Geo.fabric("rope", SIMD3<Float>(0.75, 0.25, 0.22))
            for _ in 0..<(n - 1) { let e = ModelEntity(mesh: cyl, materials: [rm]); g.addChild(e); ropeSegs.append(e) }
            let metal = Geo.mat(SIMD3<Float>(0.80, 0.80, 0.82), rough: 0.22, metal: 1)
            let r = ModelEntity(mesh: Geo.lathe(Prop.ringProfile(R: 1, r: 0.17), seg: 20) ?? cyl, materials: [metal])
            let k = ModelEntity(mesh: cyl, materials: [metal])
            g.addChild(r); g.addChild(k)
            ringE = r; hookE = k
            // 손잡이: 줄 통(빨간 플라스틱 원반) + 주먹 속 손잡이 막대(검은 고무) + 둘을 잇는 위아래 다리 + 엄지 멈춤 단추
            let hd = Entity()
            let plastic = Geo.mat(SIMD3<Float>(0.72, 0.20, 0.18), rough: 0.35, metal: 0)
            let rubber = Geo.mat(SIMD3<Float>(0.13, 0.13, 0.14), rough: 0.8, metal: 0)
            let reel = ModelEntity(mesh: .generateCylinder(height: 0.032, radius: 0.042), materials: [plastic])
            reel.position = SIMD3<Float>(0, 0.025, 0.075)
            let rim = ModelEntity(mesh: .generateCylinder(height: 0.034, radius: 0.012), materials: [rubber])     // 줄 나오는 주둥이
            rim.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
            rim.scale = SIMD3<Float>(0.8, 0.6, 0.8)
            rim.position = SIMD3<Float>(0, 0.025, 0.110)
            let grip = ModelEntity(mesh: .generateCylinder(height: 0.105, radius: 0.013), materials: [rubber])
            grip.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1))
            grip.position = SIMD3<Float>(0, 0.025, 0.004)
            hd.addChild(reel); hd.addChild(rim); hd.addChild(grip)
            for sx: Float in [-1, 1] {
                let leg = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.012, 0.024, 0.05), cornerRadius: 0.005), materials: [plastic])
                leg.position = SIMD3<Float>(0.046 * sx, 0.025, 0.026)
                hd.addChild(leg)
            }
            let btn = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.014, 0.012, 0.022), cornerRadius: 0.004), materials: [rubber])
            btn.position = SIMD3<Float>(0.040, 0.025, 0.052)
            hd.addChild(btn)
            handleBtn = btn
            g.addChild(hd)
            handleE = hd
            leash = g
        }
        handleBtn?.position.x = 0.040 * thumbSide
        handleE?.setPosition(hp, relativeTo: nil)
        handleE?.setOrientation(handleQ, relativeTo: nil)
        guard let le = leash else { return }
        le.isEnabled = true
        // 고리 자리: 이름표 쪽(θ=90°)에서 잰 각 ringPh ∈ [55°, 305°] — 이 범위 안에서만 움직여 이름표를 지나치지 않음 (돌 때는 목 뒤로)
        let tagTh = Float.pi / 2, keep: Float = 55 * .pi / 180
        var want = d.collarAngle(toward: rope.count == n ? rope[3] : hb) - tagTh
        want = want.truncatingRemainder(dividingBy: 2 * .pi); if want < 0 { want += 2 * .pi }
        want = min(2 * .pi - keep, max(keep, want))
        ringPh = rope.count == n ? ringPh + (want - ringPh) * min(1, dt * 4) : want
        let th = tagTh + ringPh
        let base = d.collarPoint(th), tan = d.collarTangent(th)
        let gs = 0.6 + 0.4 * min(1, d.size)                     // 쇠붙이 크기 (아기는 조금 작게)
        let ringR = 0.0065 * gs, hookL = 0.026 * gs
        var u = (rope.count == n ? rope[2] : hb) - base
        let ul = simd_length(u); u = ul > 1e-4 ? u / ul : SIMD3<Float>(0, 1, 0)
        let tip = base + u * (2 * ringR)
        let a = tip + u * hookL                                   // 줄이 시작하는 곳 (고리 → 걸쇠 끝)
        let dist = simd_distance(a, hb)
        // 처음 · 크게 튐(순간이동): 살짝 처진 모양으로 새로
        if rope.count != n || simd_distance(rope[0], a) > 0.5 || simd_distance(rope[n - 1], hb) > 0.8 {
            ropeLen = dist * 1.03
            rope = (0..<n).map { i -> SIMD3<Float> in
                let t = Float(i) / Float(n - 1)
                return a + (hb - a) * t - SIMD3<Float>(0, 0.4 * t * (1 - t) * dist * 0.25, 0)
            }
            ropeOld = rope; ropeSlackT = 0; ropeLastD = dist
        }
        // 길이: 멀어지면 팽팽 / 가까워지면 늘어진 만큼 곧바로 감아 들임
        // 0.13.8: 줄은 leashMax(2.6m)까지만 풀림 — 거기서 멈춰 팽팽해지고, 그보다 멀어지면 팸이 끌려옴(Dog.leashPull).
        // 0.13.7 까지는 한도 없이 거리만큼 계속 풀려, 멀리서 자는 팸까지 늘어진 줄이 끝없이 이어졌음
        leashTaut = dist >= leashMax - 0.03
        // 손을 팸 반대쪽으로 홱 당김(팽팽할 때 손이 초당 0.7m 넘게 멀어짐): 팸이 곧바로 따라옴
        let away = (dist - ropeLastD) / max(dt, 1e-3)
        if leashTaut && away > 0.7 { leashJerkAt = now }
        ropeLastD = dist
        if dist >= ropeLen { ropeLen = min(dist, leashMax); ropeSlackT = 0 }
        else {
            ropeLen = min(ropeLen, leashMax)
            ropeSlackT += dt
            let tight = dist * 1.015
            // 손잡이 태엽이 감아 들임: 늘어지면 0.05초 뒤부터 남은 길이를 0.15초 남짓에, 초당 3m 까지 (자동 줄처럼 거의 바로)
            if ropeSlackT > 0.05 && ropeLen > tight {
                let step = min((ropeLen - tight) * min(1, dt / 0.15), 3.0 * dt)
                ropeLen -= step
            }
        }
        let seg = ropeLen / Float(n - 1)
        let h = min(dt, 1.0 / 45)
        let blk = d.ropeBlockers()
        let fy = (room.floorY ?? d.pos.y) + 0.004
        let gv = SIMD3<Float>(0, -9.8 * h * h, 0)
        for i in 1..<(n - 1) {
            let v = (rope[i] - ropeOld[i]) * 0.985
            ropeOld[i] = rope[i]
            rope[i] += v + gv
        }
        rope[0] = a; rope[n - 1] = hb
        func collide(_ last: Bool) {
            for i in 1..<(n - 1) {
                var p = rope[i]
                for b in blk {
                    let c = SIMD3<Float>(b.x, b.y, b.z), dv = p - c, l = simd_length(dv), r = b.w + 0.005
                    if l < r { p = l > 1e-5 ? c + dv / l * r : c + SIMD3<Float>(0, r, 0) }
                }
                if p.y < fy {
                    p.y = fy
                    // 바닥에 닿은 줄은 미끄러지지 않고 놓임 (마찰)
                    if last { ropeOld[i].y = p.y; ropeOld[i].x += (p.x - ropeOld[i].x) * 0.7; ropeOld[i].z += (p.z - ropeOld[i].z) * 0.7 }
                }
                rope[i] = p
            }
        }
        for it in 0..<24 {
            let fwd = it % 2 == 0
            for k in 0..<(n - 1) {
                let i = fwd ? k : n - 2 - k
                let dv = rope[i + 1] - rope[i], l = simd_length(dv)
                if l < 1e-6 { continue }
                let w0: Float = i == 0 ? 0 : 1, w1: Float = i + 1 == n - 1 ? 0 : 1
                if w0 + w1 == 0 { continue }
                let c = dv * ((l - seg) / l) / (w0 + w1)
                rope[i] += c * w0; rope[i + 1] -= c * w1
            }
            // 양 끝에서 잰 거리 묶음 (줄이 무게로 늘어나 보이지 않게 — 팽팽할 땐 곧게)
            for i in 1..<(n - 1) {
                let m0 = Float(i) * seg, m1 = Float(n - 1 - i) * seg
                var dv = rope[i] - a, l = simd_length(dv)
                if l > m0 { rope[i] = a + dv * (m0 / l) }
                dv = rope[i] - hb; l = simd_length(dv)
                if l > m1 { rope[i] = hb + dv * (m1 / l) }
            }
            if it % 4 == 3 { collide(it == 23) }
        }
        // 그리기: 마디마다 원기둥 (꼰 줄: 말티즈 지름 7.6mm · 코카 8.8mm · 아기 6mm쯤) + 고리(D링) + 걸쇠
        let rr: Float = 0.0018 + 0.0005 * min(1.6, d.size)          // 자동 줄 끈 (지름 4.6~5.6mm)
        for i in 0..<(n - 1) {
            let p0 = rope[i], p1 = rope[i + 1], dv = p1 - p0, l = max(5e-4, simd_length(dv))
            let e = ropeSegs[i]
            e.setPosition((p0 + p1) / 2, relativeTo: nil)
            e.setOrientation(simd_quatf(from: SIMD3<Float>(0, 1, 0), to: dv / l), relativeTo: nil)
            e.setScale(SIMD3<Float>(rr, l * 1.12, rr), relativeTo: nil)
        }
        if let r = ringE {
            var nr = simd_cross(tan, u); let nl = simd_length(nr)
            nr = nl > 1e-4 ? nr / nl : SIMD3<Float>(0, 1, 0)
            r.setPosition(base + u * ringR, relativeTo: nil)
            r.setOrientation(simd_quatf(from: SIMD3<Float>(0, 1, 0), to: nr), relativeTo: nil)
            r.setScale(SIMD3<Float>(repeating: ringR), relativeTo: nil)
        }
        if let k = hookE {
            k.setPosition((tip + a) / 2, relativeTo: nil)
            k.setOrientation(simd_quatf(from: SIMD3<Float>(0, 1, 0), to: u), relativeTo: nil)
            k.setScale(SIMD3<Float>(0.0032 * gs, hookL, 0.0032 * gs), relativeTo: nil)
        }
    }

    /// 거품 (0.13.81): 전엔 등 위 한 줄에 작은 공 14개를 몸 기준 제자리에 붙여(눕거나 고개를 돌려도 그대로) 거품이 줄어드는 것만 보였음 →
    /// 등·옆구리·목·정수리에 몽글몽글 덩어리(26개)를 뼈(엉덩이·등·가슴·목·머리)에 붙여 자세를 따라가게 하고, 문지르는 동안엔 덩어리가 출렁이며
    /// 손이 닿은 자리에서 비눗방울이 피어올라 터짐. 거품이 줄면 손이 닿은 쪽 덩어리부터 사라짐
    @ObservationIgnored private var suds: [(e: ModelEntity, t: Float, v: SIMD3<Float>)] = []
    @ObservationIgnored private var sudsAt: [String: Double] = [:]
    private static let foamSpots: [(j: Int, o: SIMD3<Float>, r: Float)] = {
        var out: [(j: Int, o: SIMD3<Float>, r: Float)] = []
        // 몸통: 엉덩이·등·가슴 뼈마다 등 위 + 양 옆구리 위쪽
        for (j, z) in [(J.root, Float(-0.03)), (J.spine, Float(-0.01)), (J.spine, Float(0.035)), (J.chest, Float(0.0)), (J.chest, Float(0.03))] {
            out.append((j, SIMD3<Float>(0, 0.052, z), 0.022))
            out.append((j, SIMD3<Float>(0.036, 0.038, z + 0.012), 0.017))
            out.append((j, SIMD3<Float>(-0.036, 0.038, z - 0.008), 0.017))
            out.append((j, SIMD3<Float>(0.05, 0.012, z), 0.013))
            out.append((j, SIMD3<Float>(-0.05, 0.012, z), 0.013))
        }
        out.append((J.neck, SIMD3<Float>(0, 0.04, 0.0), 0.017))
        out.append((J.head, SIMD3<Float>(0, 0.045, -0.005), 0.016))
        return out
    }()
    private func foamShow(_ dt: Float) {
        for d in dogs {
            var balls = foamBalls[d.pid] ?? []
            if d.foam > 0 && balls.isEmpty {
                let m = PhysicallyBasedMaterial.foam
                for (i, sp) in Self.foamSpots.enumerated() {
                    let e = ModelEntity(mesh: .generateSphere(radius: sp.r * (0.85 + 0.3 * Float((i * 7) % 5) / 4)), materials: [m])
                    d.entity.addChild(e)
                    balls.append(e)
                }
                foamBalls[d.pid] = balls
            }
            guard !balls.isEmpty else { continue }
            let rubbing = now - d.foamRubAt < 0.25
            let t = Float(now)
            // 손이 닿은 자리 (몸 기준) — 거품이 줄면 그 둘레부터 사라짐
            let hand = d.touchPointW.map { d.entity.convert(position: $0, from: nil) }
            var order = Array(balls.indices)
            if let h = hand { order.sort { simd_distance(balls[$0].position, h) > simd_distance(balls[$1].position, h) } }
            let keep = Int((d.foam * Float(balls.count)).rounded(.up))
            for (rank, i) in order.enumerated() {
                let e = balls[i], sp = Self.foamSpots[i]
                let on = d.foam > 0 && rank < keep
                if e.isEnabled != on { e.isEnabled = on }
                guard on else { continue }
                let R = d.skin.R[sp.j], T = d.skin.T[sp.j], S = d.skin.S[sp.j]
                e.position = T + R * (S * sp.o)
                let w: Float = rubbing ? 1 + 0.18 * sin(t * 17 + Float(i) * 1.9) : 1 + 0.03 * sin(t * 2 + Float(i))
                e.scale = SIMD3<Float>(w, 2 - w, w)
            }
            // 문지르는 손 둘레로 비눗방울
            if rubbing, let p = d.touchPointW, now > sudsAt[d.pid, default: 0], suds.count < 40 {
                sudsAt[d.pid] = now + 0.07
                let k = d.entity.scale.x
                let b = ModelEntity(mesh: .generateSphere(radius: Float.random(in: 0.004...0.009, using: &Rng.g) * max(0.6, k)), materials: [PhysicallyBasedMaterial.bubble])
                b.position = p + SIMD3<Float>(Float.random(in: -0.03...0.03, using: &Rng.g), Float.random(in: 0...0.02, using: &Rng.g), Float.random(in: -0.03...0.03, using: &Rng.g))
                root.addChild(b)
                suds.append((b, 0, SIMD3<Float>(Float.random(in: -0.04...0.04, using: &Rng.g), Float.random(in: 0.08...0.16, using: &Rng.g), Float.random(in: -0.04...0.04, using: &Rng.g))))
            }
        }
        for k in suds.indices.reversed() {
            var s = suds[k]
            s.t += dt
            let life: Float = 0.9
            if s.t > life { s.e.removeFromParent(); suds.remove(at: k); continue }
            s.e.position += s.v * dt
            s.v *= 0.985
            // 끝에서 살짝 부풀었다 톡 터짐
            let u = s.t / life
            let sc: Float = u < 0.85 ? 1 + 0.25 * u : max(0.01, 1.3 * (1 - (u - 0.85) / 0.15))
            s.e.scale = SIMD3<Float>(repeating: sc)
            suds[k] = s
        }
        // 거품이 다 없어진 팸은 덩어리를 치움
        for d in dogs where d.foam <= 0 {
            if let b = foamBalls[d.pid], !b.isEmpty, b.allSatisfy({ !$0.isEnabled }) { for e in b { e.removeFromParent() }; foamBalls[d.pid] = [] }
        }
    }
}

extension PhysicallyBasedMaterial {
    /// 샴푸 거품: 하얗고 부드럽게 빛을 받는 덩어리 (0.13.81 — 전엔 빛을 안 받는 흰 공이라 납작한 원판처럼 보였음)
    @MainActor static let foam: PhysicallyBasedMaterial = {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(white: 0.98, alpha: 1))
        m.roughness = .init(floatLiteral: 0.55)
        m.metallic = .init(floatLiteral: 0)
        return m
    }()
    /// 비눗방울: 거의 투명한 무지갯빛 막
    @MainActor static let bubble: PhysicallyBasedMaterial = {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: 0.85, green: 0.93, blue: 1, alpha: 1))
        m.roughness = .init(floatLiteral: 0.05)
        m.metallic = .init(floatLiteral: 0.2)
        m.blending = .transparent(opacity: .init(floatLiteral: 0.35))
        return m
    }()
}

// MARK: 화면 없는 시뮬레이션 (0.14.11)
// ios/SimTests 가 비전프로 시뮬레이터에서 진짜 팸 엔진(Dog·Prop·길찾기·물리 면)을 그대로 돌려 이상 동작 수를 셈.
// 공간 인식·손·마이크·저장 없이: 바닥 높이 0, 가구 스캔 없음(열린 바닥), 시계는 시험이 정한 대로. 앱은 이 함수들을 부르지 않음
extension PlaySession {
    /// 팸 가족으로 시작해 곧바로 내놓음 (집 자리 = 내 앞 1.2m). 몸을 못 만들면 false
    func simBegin(_ f: Family, t0: Double = 1000) -> Bool {
        Store.frozen = true
        simClock = t0
        simLog = []
        simScenes = []
        now = t0
        hour = 14
        fam = f
        shown = f
        begun = true
        root.addChild(room.root)
        root.components.set(PhysicsSimulationComponent())
        room.simFloor(0)
        startAt = now
        homeWaitUntil = now
        userPos = SIMD3<Float>(0, 1.55, 0)
        userFwd = SIMD3<Float>(0, 0, -1)
        userLook = userFwd
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4<Float>(0, 0, -1.2, 1)
        homeM = m
        for p in fam.pets { guard makeBody(p) else { return false } }
        spawnAll()
        return spawned
    }
    /// 0.14.25 이상 장면 다시 돌리기 (ios/SimTests/replays): 장면의 팸(종·성별·나이)으로 가족을 꾸려 시작하고, 둘레 물건과 길찾기 칸을
    /// 기기에서 남긴 그대로 놓고, 팸을 이상 4초 앞 자리·방향에 세움 (걷던 팸은 같은 목표로). 바닥은 0 으로 옮김
    func simBeginReplay(_ rc: ReplayCase, t0: Double = 1000) -> Bool {
        let wall = Date().timeIntervalSince1970
        var f = Family()
        var ids: [String] = []
        for rp in rc.pets {
            var p = PetState()
            p.id = Rng.uid()
            p.species = rp.species
            p.name = rp.name
            p.male = rp.male
            p.born = wall - rp.age / max(0.01, Breeds.of(rp.species).rate) * 86400
            p.lastSim = wall
            p.bond = 0.6; p.love = 0.8; p.energy = 0.9; p.fun = 0.5; p.food = 0.7; p.water = 0.8; p.potty = 0.9
            p.together = true
            f.pets.append(p)
            ids.append(p.id)
        }
        f.active = f.pets.first?.id ?? ""
        guard !f.pets.isEmpty, simBegin(f, t0: t0) else { return false }
        let dy = rc.floorY
        if let v = rc.nav { _ = room.nav.simPatch(v) }
        for it in rc.props where it.p.count == 3 {
            simAdd(it.id, at: SIMD3<Float>(it.p[0], it.p[1] - dy, it.p[2]), yaw: it.yaw)
        }
        for (k, rp) in rc.pets.enumerated() where rp.p.count == 3 && k < ids.count {
            guard let d = dogs.first(where: { $0.pid == ids[k] }) else { continue }
            var goal: SIMD2<Float>?
            if let g = rp.goal, g.count == 2 { goal = SIMD2<Float>(g[0], g[1]) }
            d.simPlace(SIMD3<Float>(rp.p[0], rp.p[1] - dy, rp.p[2]), yaw: rp.yaw, act: rp.act, goal: goal)
        }
        if let u = rc.user, u.count == 3 { userPos = SIMD3<Float>(u[0], u[1] - dy, u[2]) }
        return true
    }

    /// 물건 하나를 그 자리에 놓음 (보관함에서 꺼내 놓은 것과 같게)
    @discardableResult
    func simAdd(_ id: String, at: SIMD3<Float>, yaw: Float) -> Prop {
        let p = Prop(id)
        add(p, at: at, yaw: yaw)
        return p
    }
    /// 바닥 물건을 손에 들고 옮기는 것처럼 (손 추적이 없어 held 칸은 비움) · 바닥에 내려놓음 (release 와 같게)
    func simPut(_ p: Prop, at w: SIMD3<Float>) { add(p, at: w, yaw: 0); simCarry(p, at: w) }
    func simCarry(_ p: Prop, at w: SIMD3<Float>) { p.heldBy = 0; p.entity.setPosition(w, relativeTo: nil) }
    func simSetDown(_ p: Prop, at q: SIMD2<Float>) {
        p.heldBy = nil
        p.entity.setPosition(SIMD3<Float>(q.x, room.floorY ?? 0, q.y), relativeTo: nil)
        clearOfBabies(p)
        p.droppedAt = now
        settleFixed()
    }
    /// 간식 하나를 매트에 숨김 (매트 위에서 손으로 놓은 것과 같게 — 팸이 곧바로 냄새를 맡음)
    func simHide(_ mat: Prop, item: String, at w: SIMD3<Float>) {
        mat.hideTreat(at: w, item: item)
        syncHidden(mat)
        for d in dogs { d.smellNow() }
    }
    /// 앱을 다시 켰을 때처럼 매트에 저장된 간식을 되살림 (냄새 알림 없음 — 0.14.9 '다시 켜니 간식은 그대로, 팸은 반응 없음')
    func simRestore(_ mat: Prop, spots: [Float], items: [String]) {
        mat.restoreHidden(at: spots, items: items, count: items.count)
        syncHidden(mat)
    }
    /// 장난감을 손에 든 것처럼 (손으로 집을 때와 같게: 손에 붙들림 · 둘레 팸이 눈여겨봄). 손 추적이 없어 held 칸은 비워 둠
    func simLift(_ p: Prop, at w: SIMD3<Float>) {
        p.heldBy = 0
        p.setMode(.kinematic)
        p.entity.setPosition(w, relativeTo: nil)
        for d in dogs where d.entity.isEnabled { d.toyLifted(p) }
    }
    /// 든 장난감을 던짐 (release 의 장난감 던지기 길과 같게 — 날아간 거리로 쫓기 알림, 멈추면 떨어진 곳 둘레 팸이 반응)
    func simThrow(_ p: Prop, vel v: SIMD3<Float>) {
        p.heldBy = nil
        lastGrabAt = now
        p.setMode(.dynamic)
        let sp = simd_length(v)
        p.setVelocity(v, spin: SIMD3<Float>(Float.random(in: -3...3, using: &Rng.g), Float.random(in: -3...3, using: &Rng.g), Float.random(in: -3...3, using: &Rng.g)) * min(1, sp), by: .hand)
        p.thrownAt = now
        p.releasePos = p.pos
        p.chaseSent = sp > 1.1
        p.landPending = true
        p.throwSpeed = sp
        for d in dogs where d.entity.isEnabled { d.toyLaunched(p, thrown: sp > 1.1) }
    }
    /// 시험: 팸을 멈춰 두고 멀리 치움 (장난감만 봄)
    func simPetsAway() {
        simStill = true
        for (k, d) in dogs.enumerated() { d.entity.position = SIMD3<Float>(6.2, 0, -2 + Float(k) * 0.7) }
    }
    /// 시험: 이 장난감을 팸 입이 안 닿는 구석(트인 바닥에서 12~60cm)에 놓음. skip: 앞의 몇 자리는 건너뜀
    func simCorner(_ p: Prop, skip: Int) -> Bool {
        var n = 0
        let c = room.nav
        for j in stride(from: Float(-1.6), through: 1.6, by: 0.12) {
            for i in stride(from: Float(-1.6), through: 1.6, by: 0.12) {
                let at = SIMD3<Float>(homeCenter.x + i, 0.05, homeCenter.z + j)
                guard c.index(at.x, at.z) != nil else { continue }
                if props.contains(where: { $0 !== p && simd_distance(SIMD2<Float>($0.pos.x, $0.pos.z), SIMD2<Float>(at.x, at.z)) < 0.2 }) { continue }
                p.entity.position = at
                guard let d = wayOut(p), d.l > 0.12, d.l < 0.6, !reachable(p, 0) else { continue }
                n += 1
                if n > skip { return true }
            }
        }
        return false
    }
    private var homeCenter: SIMD3<Float> {
        let f = props.filter { $0.kind == .fixed }
        return f.reduce(SIMD3<Float>(0, 0, 0)) { $0 + $1.pos } / Float(max(1, f.count))
    }
    /// 시험: 바닥 물건들이 제 고정점을 찾은 것처럼
    func simPinAll() {
        for p in props where p.kind == .fixed {
            let id = UUID()
            propAnchor[p.id] = id
            anchorM[id] = PlaySession.pose(p.pos, yaw: PlaySession.yawOf(p.entity.transformMatrix(relativeTo: nil)))
            anchorApplied[id] = anchorM[id]
        }
    }
    /// 시험: 집 고정점이 조금 고쳐짐 (켠 직후처럼)
    func simHomeFix(_ d: SIMD3<Float>, yaw: Float) {
        guard let m = homeM else { return }
        spawnedAt = CACurrentMediaTime()
        homeM = PlaySession.pose(d, yaw: yaw) * m
        followHome()
    }
    /// 한 화면 (시계를 dt 만큼 나아가게 하고 tick)
    /// 0.14.85 시험용: 사람이 그 자리에 서 있는 것처럼 (선 몸 둘레)
    func simStand(at q: SIMD2<Float>, facing f: SIMD2<Float>) {
        userPos = SIMD3<Float>(q.x, 1.55, q.y)
        userCaps = [(q - f * 0.03, q + f * 0.06, 0.15)]
    }
    func simStep(_ dt: Float) {
        simClock = (simClock ?? 0) + Double(dt)
        tick(dt)
    }
    func simEnd() {
        ended = true
        root.removeFromParent()
        Store.frozen = false
    }
}
