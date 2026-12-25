import SwiftUI
import RealityKit
import AVFoundation
import simd

/// 팸 하나의 3D 몸 (0.14.60): 그물·털·움직임. 팸마다 하나만 두고 무대 사이를 옮겨 다님
@MainActor
final class DogBody {
    let id: String, model: String
    let anim: DogAnimator, skin: DogSkin
    /// 자세를 잡고 나면 이어 둘 동작 (자는 모습)
    var holdNext: String?
    /// 지금 어떤 일의 자세로 놓여 있는지
    fileprivate(set) var posed: Doing?
    fileprivate(set) weak var stage: DogStage?
    fileprivate var toning = false

    fileprivate init(id: String, model: String, anim: DogAnimator, skin: DogSkin) {
        self.id = id; self.model = model; self.anim = anim; self.skin = skin
    }
}

/// 팸들 몸을 미리 지어 두는 곳 (0.14.60, 형선님 12/26 '밀고 나서 1초 뒤에 페이지가 나타나').
/// 전: 무대 셋이 저마다 종별로 몸을 따로 지었고(여섯 종이면 많게는 18벌), 넘기는 그 순간 메인 스레드에서 지어 화면이 멈췄음.
/// 이제 팸마다 하나만, 앱을 켠 뒤 뒤에서 가까운 팸부터 지어 둠 → 넘길 때는 붙이기만 함
@MainActor @Observable
final class DogBodies {
    static let shared = DogBodies()
    /// 다 지은 몸 (팸 id)
    private(set) var ready: [String: DogBody] = [:]
    @ObservationIgnored private var want: [(pet: PetState, doing: Doing)] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    /// 넘기는 동안에는 새 몸 짓기를 쉼
    @ObservationIgnored var hold = false

    /// 지어 둘 팸들 (앞의 것부터). 없어진 팸·종이 바뀐 팸의 몸은 버림
    func order(_ list: [(pet: PetState, doing: Doing)]) {
        want = list
        for (id, b) in ready where !list.contains(where: { $0.pet.id == id && $0.pet.breed.model == b.model }) {
            b.stage?.drop()
            ready[id] = nil
        }
        guard task == nil, want.contains(where: { ready[$0.pet.id] == nil }) else { return }
        task = Task {
            var failed: Set<String> = []
            while let w = want.first(where: { ready[$0.pet.id] == nil && !failed.contains($0.pet.id) }) {
                while hold { try? await Task.sleep(nanoseconds: 60_000_000) }
                let t0 = PagerProbe.now
                if let b = await DogBodies.make(w.pet, w.doing) {
                    if want.contains(where: { $0.pet.id == b.id && $0.pet.breed.model == b.model }) { ready[b.id] = b }
                    PagerProbe.span("ready \(w.pet.name)", t0)
                } else { failed.insert(w.pet.id) }
            }
            task = nil
        }
    }

    private static func make(_ p: PetState, _ doing: Doing) async -> DogBody? {
        guard let d = await DogData.later(p.breed) else { return nil }
        let a = DogAnimator(d)
        let (hold, job) = DogStage.settle(a, p, doing)
        guard let sk = await DogSkin.make(d, clean: p.clean, thin: Growth.old(Float(p.age()), p.breed.kind), age: p.age(), pose: job) else { return nil }
        let b = DogBody(id: p.id, model: p.breed.model, anim: a, skin: sk)
        b.holdNext = hold; b.posed = doing
        sk.rest()
        return b
    }
}

/// 폰에서 보는 지금의 팸: 비전 앱과 같은 그물·털·움직임 코드(DogSkin·DogAnimator)로 그려, 손가락으로 돌려 봄.
/// 무엇을 하고 있는지(Doing)에 맞는 자세·작은 동작을 되풀이함. 보기만 하는 화면 — 여기서 상태를 바꾸지 않음
@MainActor
final class DogStage {
    let root = Entity()
    private let dog = Entity()
    private let cam = PerspectiveCamera()
    private var body: DogBody?
    private var anim: DogAnimator? { body?.anim }
    var sub: EventSubscription?
    private(set) var ready = false

    // 보는 방향 (손가락으로 바꿈)
    private var yaw: Float = 0.55
    private var pitch: Float = 0.28
    private var zoom: Float = 1
    private var yaw0: Float = 0.55, pitch0: Float = 0.28, zoom0: Float = 1
    private var camPos = SIMD3<Float>(0, 0.3, 1)

    private var pet = PetState()
    private var doing: Doing = .calm
    private var nextAt: Float = 2
    private var t: Float = 0

    private var cat: Bool { pet.breed.kind == .cat }
    /// 이 무대가 맡은 팸 (아직 몸을 못 지었어도)
    private(set) var petID = ""
    private var baby: Bool { pet.age() < 21 }

    /// 몸을 내려놓음 (다른 무대가 가져가거나 팸이 없어짐)
    func drop() {
        guard let b = body else { return }
        if live { b.posed = nil }                              // 움직이던 채 내려온 몸은 다음에 보이기 전에 자세를 다시 잡음
        b.skin.entity.removeFromParent()
        b.skin.rest()
        b.stage = nil
        body = nil
    }

    private func attach(_ b: DogBody) {
        guard body !== b else { return }
        drop()
        b.stage?.drop()
        body = b
        b.stage = self
        dog.addChild(b.skin.entity)
        nextAt = t + 2.5
        dog.scale = SIMD3<Float>(repeating: b.anim.growth.g)
        placeCamera()
        air()
    }

    func setup() {
        guard !ready else { return }
        ready = true
        root.addChild(dog)
        // 깔개 (그림자가 떨어질 바닥)
        var mm = PhysicallyBasedMaterial()
        mm.baseColor = .init(tint: UIColor(red: 0.50, green: 0.43, blue: 0.37, alpha: 1))
        mm.roughness = .init(floatLiteral: 1)
        let mat = ModelEntity(mesh: .generateBox(width: 0.62, height: 0.012, depth: 0.62, cornerRadius: 0.006), materials: [mm])
        mat.position = SIMD3<Float>(0, -0.006, 0)
        root.addChild(mat)
        // 빛: 앞 왼쪽 위에서 (그림자 있음) — 둘레 빛은 RealityView 기본값
        let sun = DirectionalLight()
        sun.light.intensity = 1400
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 3, depthBias: 2)
        sun.look(at: SIMD3<Float>(0, 0, 0), from: SIMD3<Float>(0.7, 1.6, 0.9), relativeTo: nil)
        root.addChild(sun)
        cam.camera.fieldOfViewInDegrees = 34
        root.addChild(cam)
        placeCamera()
    }

    /// 이 팸을 맡음: 지어 둔 몸을 붙이고(없으면 다 지어진 뒤 다시 불림), 하는 일이 달라졌으면 자세를 새로 잡음
    func show(_ p: PetState, _ d: Doing) {
        pet = p
        petID = p.id
        doing = d
        guard let b = DogBodies.shared.ready[p.id] else { drop(); return }
        attach(b)
        b.anim.sizeMul = p.breed.sizeMul(male: p.male)        // 0.14.13 암컷은 조금 작게
        b.anim.age = p.age()
        let old = Growth.old(Float(p.age()), p.breed.kind)
        if b.posed != d {
            b.posed = d
            if live {
                b.holdNext = DogStage.begin(b.anim, p, d)
                nextAt = t + 2.5
            } else {
                // 옆 팸: 보이기 전에 자세를 다 잡아 둠
                still(b)
            }
        }
        b.skin.setEyeAge(old, age: p.age())
        // 털 빛깔이 바뀔 때: 무늬를 뒤에서 먼저 만들고 입힘
        if !b.toning, b.skin.toneChanges(clean: p.clean, thin: old, age: p.age()) {
            b.toning = true
            Task {
                await DogSkin.warm(b.skin.data, clean: p.clean, thin: old, age: p.age())
                b.skin.setTone(clean: p.clean, thin: old, age: p.age())
                b.toning = false
            }
        }
    }

    /// 옆 팸으로 물러남: 하던 동작을 마치고 그 일의 자세로 가만히 (다음에 밀려 들어올 때 이 모습)
    private func still(_ b: DogBody) {
        let t0 = PagerProbe.now
        let (hold, job) = DogStage.settle(b.anim, pet, doing)
        b.holdNext = hold; b.posed = doing
        b.skin.update(job)
        air()
        PagerProbe.span("still", t0)
    }

    // MARK: 손가락
    func drag(_ dx: CGFloat, _ dy: CGFloat) {
        yaw = yaw0 - Float(dx) * 0.011
        pitch = min(1.25, max(0.03, pitch0 + Float(dy) * 0.008))
    }
    func dragEnd() { yaw0 = yaw; pitch0 = pitch }
    func pinch(_ m: CGFloat) { zoom = min(2.2, max(0.6, zoom0 / Float(m))) }
    func pinchEnd() { zoom0 = zoom }

    private func placeCamera() {
        let g = anim?.growth.g ?? 1
        let size: Float = 0.30 + 0.70 * g                      // 강아지가 작으면 가까이
        let dist: Float = 1.05 * size * zoom
        let target = SIMD3<Float>(0, 0.13 * g, 0)
        let p = SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * dist + target
        camPos = p
        cam.look(at: target, from: p, relativeTo: nil)
    }

    // MARK: 하고 있는 일에 맞는 자세
    /// 자세를 잡고 다 잡힐 때까지 셈만 앞당김 → 멈춰 있어도 되는 모습 (옆 페이지·처음 짓는 몸)
    static func settle(_ a: DogAnimator, _ pet: PetState, _ doing: Doing) -> (hold: String?, job: SkinJob) {
        var hold = begin(a, pet, doing)
        a.asleep = doing == .sleeping && hold == nil
        var job = a.tick(0.05)
        for i in 0..<120 {
            if let h = hold, a.settled { a.hold(h); hold = nil; a.asleep = doing == .sleeping }
            job = a.tick(0.05)
            if i > 30, hold == nil, a.asleep || job.pose.lid < 0.05 { break }          // 눈을 깜빡이는 가운데서 멈추지 않게
        }
        return (hold, job)
    }

    /// 자세 시작. 돌려주는 것: 다 잡은 뒤 이어 둘 동작
    private static func begin(_ a: DogAnimator, _ pet: PetState, _ doing: Doing) -> String? {
        let cat = pet.breed.kind == .cat
        var holdNext: String?
        a.sizeMul = pet.breed.sizeMul(male: pet.male)
        a.age = pet.age()
        a.overlay(nil)
        a.stop()
        if pet.age() < 21 {
            a.setPosture("newborn")
            if doing == .sleeping { holdNext = "nb_sleep" }
            return holdNext
        }
        switch doing {
        case .sleeping:
            // 자는 자세 (0.13.8): 늘 웅크린 자세 하나였던 것을, 비전 앱처럼 웅크리기·옆으로 눕기·엎드려 턱 괴기(고양이는 식빵도) 중에서
            // 팸마다·시간마다 바뀌게 (한 잠 동안은 같은 자세). 늙으면 옆으로 눕기를 더 자주
            let senior = Stage.of(pet.age(), pet.breed.kind) == .senior
            let opts: [(String, String)] = cat ? [("curl", "sleep_curl"), ("side", "sleep_side"), ("rest", "sleep_rest"), ("loaf", "sleep_loaf")]
                                               : [("curl", "sleep_curl"), ("side", "sleep_side"), ("rest", "sleep_rest")]
            let h = Int(Date().timeIntervalSince1970 / 5400) &+ pet.id.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
            let pick = senior && h % 2 == 0 ? ("side", "sleep_side") : opts[h % opts.count]
            a.setPosture(pick.0)
            holdNext = pick.1
        case .bored: a.setPosture(cat ? "loaf" : "rest")
        case .potty, .together, .happy: a.setPosture("stand")
        default: a.setPosture("sit")
        }
        return holdNext
    }

    /// 톡 건드림: 지금 상태에 맞게 짧게 반응하고 소리를 냄 (자면 귀만 쫑긋, 배고프면 낑낑, 기분 좋으면 갸웃·꼬리)
    func poke() {
        guard let a = anim, !a.busy else { return }
        let age = pet.age()
        nextAt = t + 5
        if baby {
            if doing != .sleeping { a.play("nb_squirm", then: "newborn") }
            PhoneSound.shared.play(cat ? "cat/mew" : "mewl", age: age, gain: 0.7)
            return
        }
        if cat {
            // 고양이: 자면 귀만, 배고프면 야옹, 심심하면 엉덩이 씰룩, 기분 좋으면 천천히 눈 깜빡이며 골골
            switch doing {
            case .sleeping: a.overlay("ear_perk")
            case .hungry, .thirsty, .lonely: a.overlay("meow"); PhoneSound.shared.play("cat/meow", age: age, gain: 0.8)
            case .bored: a.setPosture("stand"); a.play("bow_wiggle", then: "stand"); PhoneSound.shared.play("cat/chirp", age: age, gain: 0.7)
            default: a.overlay("blink_slow"); pokeAt = t; PhoneSound.shared.play(Bool.random() ? "cat/purr" : "cat/trill", age: age, gain: 0.7)
            }
            return
        }
        switch doing {
        case .sleeping:
            a.overlay("ear_perk")
            PhoneSound.shared.play("sigh", age: age, gain: 0.6)
        case .hungry, .thirsty, .lonely:
            a.overlay("whine")
            PhoneSound.shared.play(Bool.random() ? "whine" : "whimper", age: age, gain: 0.8)
        case .bored:
            a.setPosture("stand")
            a.play("bow_wiggle", then: "stand")
            PhoneSound.shared.play(age < 56 ? "yip" : "bark", age: age, gain: 0.8)
        default:
            a.overlay(Bool.random() ? "tilt_lr" : "ear_perk")
            pokeAt = t
            PhoneSound.shared.play(age < 56 ? "yip" : (Bool.random() ? "woof" : "sniff"), age: age, gain: 0.7)
        }
    }
    private var pokeAt: Float = -9

    /// 몇 초마다 그 상태다운 작은 동작 하나
    private func fidget() {
        guard let a = anim, !a.busy else { return }
        if baby {
            if doing == .sleeping { return }
            a.play(doing == .hungry || Bool.random() ? "nb_root" : "nb_squirm", then: "newborn")
            return
        }
        let r = Int.random(in: 0..<6)
        if cat {
            switch doing {
            case .sleeping: break
            case .hungry, .thirsty: if r < 3 { a.overlay("meow") } else { a.overlay("lick_lips") }
            case .potty: a.play("sniff_ground", then: "stand")
            case .lonely: if r < 3 { a.overlay("look_up") } else { a.overlay("meow") }
            case .bored: if r < 2 { a.overlay("yawn") } else if r < 4 { a.overlay("blink_slow") } else { a.overlay(Bool.random() ? "look_l" : "look_r") }
            default:
                switch r {
                case 0: a.setPosture(["sit", "loaf", "down"].randomElement() ?? "sit")
                case 1: if a.posture == "sit" { a.play("groom_face", then: "sit") } else { a.overlay("yawn") }
                case 2: a.overlay("blink_slow")
                case 3: a.overlay(Bool.random() ? "look_l" : "look_r")
                case 4: a.overlay("ear_perk")
                default: a.overlay(Bool.random() ? "tilt_l" : "tilt_r")
                }
            }
            return
        }
        switch doing {
        case .sleeping: break
        case .hungry:
            if r < 2 { a.overlay("whine") } else if r < 4, a.posture == "sit" { a.play("paw_at", then: "sit") } else { a.overlay("lick_lips") }
        case .thirsty:
            if r < 3 { a.overlay("lick_lips") } else { a.overlay("pant", hold: true) }
        case .potty:
            if r < 3 { a.play("sniff_ground", then: "stand") } else { a.play(Bool.random() ? "spin_l" : "spin_r", then: "stand") }
        case .lonely:
            if r < 2 { a.overlay("whine") } else if r < 4 { a.overlay("look_up") } else { a.overlay(Bool.random() ? "tilt_l" : "tilt_r") }
        case .bored:
            if r < 2 { a.overlay("yawn") } else if r < 4 { a.overlay("blink_slow") } else { a.overlay(Bool.random() ? "look_l" : "look_r") }
        case .happy, .together:
            switch r {
            case 0: a.setPosture(a.posture == "stand" ? "sit" : "stand")
            case 1: if a.posture == "stand" { a.play("shake") } else { a.overlay("tilt_lr") }
            case 2: if a.posture == "stand" { a.play("stretch_front") } else { a.overlay("ear_perk") }
            case 3: a.overlay("tilt_lr")
            case 4: a.overlay("pant", hold: true)
            default: a.overlay("ear_perk")
            }
        case .calm:
            switch r {
            case 0: a.setPosture(["sit", "down", "rest", "sploot"].randomElement() ?? "sit")
            case 1: a.overlay("yawn")
            case 2: a.overlay(Bool.random() ? "look_l" : "look_r")
            case 3: if a.posture == "sit" { a.play(Bool.random() ? "scratch_l" : "scratch_r", then: "sit") } else { a.overlay("blink_slow") }
            case 4: a.overlay("ear_perk")
            default: a.overlay(Bool.random() ? "tilt_l" : "tilt_r")
            }
        }
    }

    /// 화면에 보이는 페이지인지. 0.14.30 (형선님 1번 '켜자마자 폰이 뜨거움'): 옆 페이지는 넘기지 않는 동안 아예 그리지도 셈하지도 않음
    private(set) var focused = true
    /// 가운데 페이지인지 (0.14.60): 움직임·털 셈은 가운데 팸만. 넘기는 동안 옆 팸은 자세를 잡은 채 그대로 미끄러져 들어오고, 가운데에 서면 이어 움직임
    private(set) var live = true
    func focus(_ f: Bool, live l: Bool) {
        if live != l { live = l; skinAcc = 1; moved = !l || moved }
        guard focused != f else { return }
        focused = f
        if f { waking = true } else if moved, let b = body { moved = false; still(b) }
        root.isEnabled = f || airing > 0
    }
    private var moved = false                            // 가운데에 있다가 물러났는지 (숨을 때 자세를 다시 잡음)
    private var waking = false                           // 재기용: 켠 뒤 첫 그림까지
    /// 옆 팸을 새로 붙이면 화면 밖에서 몇 번 미리 그려 둠 (그림 그리는 쪽 준비를 넘기기 전에 끝내 둠) → 끝나면 끔
    private var airing = 0
    private func air() {
        guard !focused else { return }
        airing = 12
        root.isEnabled = true
    }
    /// 털 다시 셈하기 간격 (0.14.30): 몸 움직임은 화면마다 셈하되 털(점 수 × 18겹)은 1/30초마다 — 화면마다(60번) 셈해 한 코어가 쉬지 못했음.
    /// 카메라(손가락으로 돌려 보기)는 화면마다 그대로라 돌려 볼 때 부드러움
    private var skinAcc: Float = 1
    private static let skinEvery: Float = 1.0 / 30

    func tick(_ dt0: Float) {
        if airing > 0 {
            airing -= 1
            if airing == 0, !focused { root.isEnabled = false; body?.skin.rest() }
        }
        guard focused, let b = body else { return }
        if waking { waking = false; PagerProbe.mark("wake \(pet.name)") }
        guard live else { return }
        let probe0 = PagerProbe.now
        defer { PagerProbe.span("tick", probe0) }
        let a = b.anim
        let dt = min(0.1, dt0)
        t += dt
        let g = a.growth.g
        if let h = b.holdNext, a.settled { a.hold(h); b.holdNext = nil }
        if t > nextAt {
            nextAt = t + Float.random(in: 4...9)
            fidget()
        }
        let sleeping = doing == .sleeping
        a.asleep = sleeping && b.holdNext == nil
        a.wagBoost = sleeping ? 0 : (0.3 + 1.1 * pet.mood + (doing == .together ? 0.7 : 0) + (t - pokeAt < 3 ? 0.9 : 0))
        a.tailUp = cat && !sleeping && (doing == .happy || doing == .together || t - pokeAt < 3) ? 1 : 0
        a.breathRate = 0.38
        // 깨어 있으면 가끔 나(카메라)를 봄
        a.look = (sleeping || baby) ? nil : camPos / max(0.2, g)
        a.lookOn = sleeping ? 0 : 1
        let job = a.tick(dt)
        skinAcc += dt
        if skinAcc >= DogStage.skinEvery {
            skinAcc = 0
            b.skin.update(job)
        }
        dog.scale = SIMD3<Float>(repeating: g)
        placeCamera()
    }
}

/// 폰에서 내는 강아지 소리 (비전 앱과 같은 녹음: Sounds 폴더). 무음 스위치를 따름
@MainActor
final class PhoneSound {
    static let shared = PhoneSound()
    private var groups: [String: [URL]] = [:]
    private var players: [AVAudioPlayer] = []
    private var loaded = false

    private func load() {
        guard !loaded else { return }
        loaded = true
        var use: Set<String>?
        if let u = Bundle.main.url(forResource: "index", withExtension: "txt", subdirectory: "Sounds"), let t = try? String(contentsOf: u, encoding: .utf8) {
            let n = t.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !n.isEmpty { use = Set(n) }
        }
        for u in Bundle.main.urls(forResourcesWithExtension: "wav", subdirectory: "Sounds") ?? [] where use?.contains(u.deletingPathExtension().lastPathComponent) ?? true {
            var base = u.deletingPathExtension().lastPathComponent
            while let l = base.last, l.isNumber { base.removeLast() }
            groups[base, default: []].append(u)
        }
        // 고양이 소리 (0.12.0): Sounds/cat 폴더 — 'cat/이름' 으로 (강아지 소리와 이름이 겹치지 않게). 폴더의 소리는 모두 씀
        for u in Bundle.main.urls(forResourcesWithExtension: "wav", subdirectory: "Sounds/cat") ?? [] {
            var base = u.deletingPathExtension().lastPathComponent
            while let l = base.last, l.isNumber { base.removeLast() }
            groups["cat/" + base, default: []].append(u)
        }
    }

    func play(_ base: String, age: Double, gain: Float = 1) {
        load()
        var name = base
        if age < 90, groups[base + "_pup"] != nil { name = base + "_pup" }
        else if age >= 3650, groups[base + "_old"] != nil { name = base + "_old" }
        guard let u = (groups[name] ?? groups[base])?.randomElement(), let p = try? AVAudioPlayer(contentsOf: u) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        p.volume = gain
        p.play()
        players.removeAll { !$0.isPlaying }
        players.append(p)
    }
}
